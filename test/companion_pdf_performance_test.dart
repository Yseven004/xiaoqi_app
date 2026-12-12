import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdf/pdf.dart' as pdf;
import 'package:pdfrx/pdfrx.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xiaoqi_app/models/book_library_item.dart';
import 'package:xiaoqi_app/services/book_library_service.dart';
import 'package:xiaoqi_app/widgets/reading_companion.dart';
import 'package:xiaoqi_app/models/book_source.dart';
import 'package:xiaoqi_app/models/reader_pagination.dart';
import 'package:xiaoqi_app/services/companion_pdf_reflow.dart';
import 'package:xiaoqi_app/widgets/reflow_document_pager.dart';

// Opt in with PDF_BENCH=1. PDF_BENCH_FILE selects a local file instead of
// fixtures. Keep time assertions out of CI and never log the book or its path.
void main() {
  final env = Platform.environment;
  final live = env['PDF_BENCH_UI'] == '1';
  if (live) {
    LiveTestWidgetsFlutterBinding().framePolicy =
        LiveTestWidgetsFlutterBindingFramePolicy.onlyPumps;
  }
  final path = env['PDF_BENCH_FILE'];
  final repetitions = int.tryParse(env['PDF_BENCH_RUNS'] ?? '') ?? 3;
  final pixelRatio = double.tryParse(env['PDF_BENCH_DPR'] ?? '') ?? 1.0;
  final cases = path == null
      ? {'text': 496, 'mixed': 200, 'scan': 60}
      : {'local': 0};
  for (final entry in cases.entries) {
    testWidgets(
      'complete PDF conversion and pagination ${entry.key}',
      (tester) async {
        final previous = Pdfrx.cacheDirectoryPath;
        final temp = (await tester.runAsync(() async {
          final loader = FontLoader('NotoSerifCJKSC')
            ..addFont(
              rootBundle.load('assets/fonts/NotoSerifCJKsc-Regular.otf'),
            );
          await loader.load();
          return Directory.systemTemp.createTemp('reflow-benchmark-');
        }))!;
        addTearDown(() async {
          Pdfrx.cacheDirectoryPath = previous;
          await temp.delete(recursive: true);
          await tester.binding.setSurfaceSize(null);
        });
        tester.view.devicePixelRatio = pixelRatio;
        tester.view.physicalSize = const Size(800, 1280) * pixelRatio;
        addTearDown(tester.view.reset);
        await tester.binding.setSurfaceSize(const Size(800, 1280));
        Pdfrx.cacheDirectoryPath = temp.path;
        final file = File('${temp.path}/sample.pdf');
        if (path == null) {
          await tester.runAsync(() => _fixture(file, entry.key, entry.value));
        } else {
          await tester.runAsync(() => File(path).copy(file.path));
        }
        var total = 0;
        for (var run = 1; run <= repetitions; run++) {
          final source = BookSourceRecord.fromMap({
            'id': run,
            'book_id': 1,
            'file_path': file.path,
          });
          if (live) {
            final ms = await _readerTime(tester, source, entry.value);
            debugPrint('PDF UI ${entry.key} #$run total=${ms}ms');
            total += ms;
            continue;
          }
          final clock = Stopwatch()..start();
          final book = (await tester.runAsync(
            () => CompanionPdfReflow(source).prepareBook(),
          ))!;
          final parsed = clock.elapsedMilliseconds;
          var ready = false;
          ReaderPaginationProgress? progress;
          final chapter = book.document.chapters.single;
          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: ReflowDocumentPager(
                  sourceId: 'bench',
                  document: book.document,
                  initialChapterId: chapter.id,
                  initialAnchor: FlowReaderAnchor(
                    sourceId: 'bench',
                    chapterId: chapter.id,
                    blockId: chapter.blocks.last.id,
                    characterOffset: chapter.blocks.last.text.isEmpty
                        ? 0
                        : chapter.blocks.last.text.length - 1,
                  ),
                  mode: ReaderPaginationMode.horizontal,
                  verticalPadding: const EdgeInsets.fromLTRB(32, 96, 32, 56),
                  pdfLayoutCache: book.layoutCache,
                  textStyleBuilder: (s) => s.copyWith(
                    fontFamily: 'NotoSerifCJKSC',
                    fontSize: (s.fontSize ?? 17) + 3,
                  ),
                  blockBuilder: (_, slice, _) => Text(slice.text),
                  onLayoutReady: (value) => ready = value,
                  onProgressChanged: (value) => progress = value,
                ),
              ),
            ),
          );
          while (!ready && clock.elapsedMilliseconds - parsed < 60000) {
            await tester.runAsync(() => Future<void>.delayed(Duration.zero));
            await tester.pump(const Duration(milliseconds: 16));
          }
          clock.stop();
          await tester.pump();
          expect(ready, isTrue);
          expect(progress?.screenPageCount, greaterThan(0));
          expect(progress?.currentScreenPage, progress?.screenPageCount);
          expect(book.pages.values.every((p) => p.canRead), isTrue);
          if (path == null) {
            expect(book.pages.length, entry.value);
            if (entry.key != 'scan') {
              expect(
                book.pages.values.every((p) => p.text.contains('旅行')),
                isTrue,
              );
            }
          }
          final ms = clock.elapsedMilliseconds;
          total += ms;
          debugPrint(
            'PDF ${entry.key} #$run pages=${book.pages.length} '
            'images=${book.document.assets.length} screens=${progress?.screenPageCount} '
            'parse=${parsed}ms layout=${ms - parsed}ms total=${ms}ms',
          );
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.runAsync(() async {
            for (var i = 0; i < 100 && !await book.layoutCache.exists(); i++) {
              await Future<void>.delayed(const Duration(milliseconds: 10));
            }
          });
        }
        debugPrint('PDF ${entry.key} mean=${total / repetitions}ms');
      },
      skip: env['PDF_BENCH'] != '1',
      timeout: const Timeout(Duration(minutes: 10)),
    );
  }
}

class _Library extends BookLibraryService {
  _Library(this.source);
  final BookSourceRecord source;

  @override
  Future<BookLibraryItem?> getBookLibraryItem(int bookId) async => null;

  @override
  Future<List<BookSourceRecord>> listSourcesForBook(int bookId) async => [
    source,
  ];
}

Future<int> _readerTime(
  WidgetTester tester,
  BookSourceRecord source,
  int pages,
) async {
  SharedPreferences.setMockInitialValues({
    'reading-companion.turn': 'horizontal',
  });
  final reply = ValueNotifier('');
  addTearDown(reply.dispose);
  final ebook = find.text('电子书');
  final button = find.ancestor(of: ebook, matching: find.byType(InkWell)).first;
  final clock = Stopwatch()..start();
  await tester.pumpWidget(
    MaterialApp(
      home: ReadingCompanion(
        bookId: 1,
        library: _Library(source),
        messages: const [],
        streamingReply: reply,
        composerBuilder: (history) => history,
        onPassageOpened: (_) {},
      ),
    ),
  );
  Element? segment;
  while (true) {
    if (segment?.mounted != true && ebook.evaluate().isNotEmpty) {
      segment = tester.element(button);
    }
    if (segment?.mounted == true &&
        (segment!.widget as InkWell).onTap != null) {
      break;
    }
    if (clock.elapsed > const Duration(minutes: 2)) fail('Reader timed out');
    await tester.pump(const Duration(milliseconds: 16));
  }
  clock.stop();
  if (pages > 1) {
    await tester.tap(find.text('进度'));
    await tester.pump();
    final slider = tester.widget<Slider>(find.byType(Slider));
    slider.onChanged!(pages.toDouble());
    slider.onChangeEnd!(pages.toDouble());
    await tester.pumpAndSettle();
  }
  await tester.tap(ebook);
  await tester.pumpAndSettle();
  final pager = tester.widget<ReflowDocumentPager>(
    find.byType(ReflowDocumentPager),
  );
  expect(pager.mode, ReaderPaginationMode.horizontal);
  if (pages != 0) {
    expect(pager.document.originalPageCount, pages);
    expect(pager.initialAnchor?.blockId, startsWith('pdf-page-$pages-'));
  }
  expect(pager.document.chapters.single.blocks, isNotEmpty);
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(milliseconds: 150));
  return clock.elapsedMilliseconds;
}

Future<void> _fixture(File file, String kind, int count) async {
  final doc = pdf.PdfDocument();
  final font = pdf.PdfTtfFont(
    doc,
    await rootBundle.load('assets/fonts/LXGWWenKai-Regular.ttf'),
  );
  const line = '种子的旅行从山谷开始，风吹过树林，把成熟的种子送到更远的地方。';
  for (var i = 1; i <= count; i++) {
    final page = pdf.PdfPage(
      doc,
      pageFormat: const pdf.PdfPageFormat(600, 840),
    );
    final g = page.getGraphics();
    if (kind == 'scan') {
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder)..drawColor(Colors.white, BlendMode.src);
      final text = TextPainter(
        text: TextSpan(
          text: '第 $i 页\n${('$line\n') * 27}',
          style: const TextStyle(
            fontFamily: 'NotoSerifCJKSC',
            color: Colors.black,
            fontSize: 30,
            height: 1.8,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: 1100);
      text.paint(canvas, const Offset(60, 60));
      text.dispose();
      final picture = recorder.endRecording();
      final bitmap = await picture.toImage(1200, 1680);
      picture.dispose();
      final bytes = await bitmap.toByteData(format: ui.ImageByteFormat.png);
      bitmap.dispose();
      g.drawImage(
        pdf.PdfImage.file(doc, bytes: bytes!.buffer.asUint8List()),
        0,
        0,
        600,
        840,
      );
      continue;
    }
    g.drawString(font, 20, '第 $i 节 种子的旅行', 170, 787);
    final figure = kind == 'mixed' && i % 4 == 0;
    for (var row = 0; row < (figure ? 18 : 27); row++) {
      g.drawString(font, 15, line, row % 3 == 0 ? 75 : 45, 750.0 - 26 * row);
    }
    if (figure) {
      g
        ..drawRect(100, 100, 400, 160)
        ..strokePath()
        ..drawLine(100, 100, 500, 260)
        ..strokePath()
        ..drawString(font, 14, '图 $i 旅行路线', 220, 72);
    }
  }
  await file.writeAsBytes(await doc.save());
}
