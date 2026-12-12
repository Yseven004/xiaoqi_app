import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:pdf/pdf.dart' as pdf;
import 'package:pdfrx/pdfrx.dart';
import 'package:xiaoqi_app/models/book_source.dart';
import 'package:xiaoqi_app/models/companion_source_range.dart';
import 'package:xiaoqi_app/plugins/document_recognition/fast_ocr_plugin.dart';
import 'package:xiaoqi_app/services/companion_pdf_reflow.dart';
import 'package:xiaoqi_app/services/pdf_native_document.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  late BookSourceRecord source;

  setUp(() async {
    final previous = Pdfrx.cacheDirectoryPath;
    directory = await Directory.systemTemp.createTemp('companion-whole-book-');
    Pdfrx.cacheDirectoryPath = directory.path;
    addTearDown(() async {
      await CompanionPdfReflow.pendingPreparations;
      Pdfrx.cacheDirectoryPath = previous;
      await directory.delete(recursive: true);
    });
    source = BookSourceRecord.fromMap({
      'id': 3,
      'book_id': 2,
      'file_path': '${directory.path}/source.pdf',
    });
  });

  test(
    'native reads wait for the worker and advance after a read fails',
    () async {
      final first = _PdfHandle();
      final second = _PdfHandle();
      final reading = readNativePdfDocument(
        first,
        (_) => throw StateError('Read failed'),
      );
      final failure = expectLater(reading, throwsStateError);
      final next = readNativePdfDocument(second, (handle) => handle);
      await Future<void>.delayed(Duration.zero);
      expect(first.entered, isTrue);
      expect(second.entered, isFalse);
      first.suspended.complete();
      await failure;
      second.suspended.complete();
      expect(await next, 1);
    },
  );

  test(
    'cold pages finish in book order, with links, full images and repairable cache',
    () async {
      final doc = pdf.PdfDocument();
      final font = pdf.PdfFont.helveticaBold(doc);
      const url = 'https://example.com/article';
      for (var i = 1; i <= 22; i++) {
        final page = pdf.PdfPage(doc);
        final graphics = page.getGraphics();
        if (i == 1 || i == 19) {
          if (i == 19) graphics.setFillColor(const pdf.PdfColor(1, 0, 0));
          graphics
            ..drawRect(0, 0, 600, 850)
            ..fillPath();
        } else {
          graphics.drawString(font, 15, 'Original page $i.', 20, 450);
          if (i == 2) {
            pdf.PdfAnnot(
              page,
              pdf.PdfAnnotUrlLink(
                rect: const pdf.PdfRect(18, 440, 200, 35),
                url: url,
              ),
            );
          }
        }
      }
      await File(source.filePath).writeAsBytes(await doc.save());
      final a = CompanionPdfReflow(source);
      final first = a.prepareBook();
      final second = CompanionPdfReflow(source).prepareBook();
      expect(second, same(first));
      final book = await first;
      expect(book.pages.keys, List.generate(22, (i) => i + 1));
      expect(
        book.document.chapters.single.blocks.map((b) => b.originalPageLabel),
        List.generate(22, (i) => '${i + 1}'),
      );
      expect(book.pages[2]!.links.single.target, url);
      final line = book.pages[2]!.lines.single;
      expect(line.linkRanges, isNotEmpty);
      expect(line.linkRanges.map((range) => range.target), everyElement(url));
      expect(
        line.linkRanges
            .map((range) => line.text.substring(range.start, range.end))
            .join(),
        'Originalpage2.',
      );
      expect(line.boldRanges, isNotEmpty);
      final original = await PdfDocument.openFile(source.filePath);
      try {
        final text = await original.pages[1].loadStructuredText();
        expect(
          line.pdfTextRuns.first.textHash,
          companionTextHash(text.fullText),
        );
        expect(
          line.pdfTextRuns.first.sourceStart,
          text.fullText.indexOf('Original'),
        );
      } finally {
        await original.dispose();
      }
      for (final i in [1, 19]) {
        final picture = book.pages[i]!.pictures.single;
        expect(picture.asset.bytes, isEmpty);
        final bytes = await File(picture.cachePath!).readAsBytes();
        final codec = await ui.instantiateImageCodec(bytes);
        final image = (await codec.getNextFrame()).image;
        try {
          final rgba = await image.toByteData(
            format: ui.ImageByteFormat.rawRgba,
          );
          final pixel =
              (image.height ~/ 2 * image.width + image.width ~/ 2) * 4;
          expect(rgba!.getUint8(pixel), i == 1 ? 0 : 255);
          expect(rgba.getUint8(pixel + 1), 0);
          expect(rgba.getUint8(pixel + 2), 0);
        } finally {
          image.dispose();
          codec.dispose();
        }
      }
      final folder = book.layoutCache.parent;
      final marker = File('${folder.path}/complete.json');
      expect(jsonDecode(await marker.readAsString()), {'pages': 22});
      for (var i = 1; i <= 22; i++) {
        expect(await File('${folder.path}/$i.json').exists(), isTrue);
      }
      final restored = await a.prepareBook(
        loadedPageCount: 22,
        allowsCopying: true,
      );
      expect(restored.pages[2]!.links.single.target, url);
      await File('${folder.path}/3.json').writeAsString('{');
      await File(book.pages[1]!.pictures.single.cachePath!).delete();
      final repaired = await a.prepareBook(
        loadedPageCount: 22,
        allowsCopying: true,
      );
      expect(repaired.pages[3]!.text, 'Original page 3.');
      expect(
        await File(repaired.pages[1]!.pictures.single.cachePath!).exists(),
        isTrue,
      );
      a.retainOpenedEbook(repaired);
      await expectLater(
        a.prepareBook(loadedPageCount: 22, allowsCopying: false),
        throwsA(isA<FormatException>()),
      );
    },
  );

  test(
    'a page without a text layer retains selectable table boundaries',
    () async {
      final doc = pdf.PdfDocument();
      final g = pdf.PdfPage(
        doc,
        pageFormat: const pdf.PdfPageFormat(600, 840),
      ).getGraphics();
      for (var i = 0; i <= 4; i++) {
        final x = 70.0 + 110 * i;
        final y = 400.0 + 40 * i;
        g
          ..drawLine(x, 400, x, 560)
          ..strokePath()
          ..drawLine(70, y, 510, y)
          ..strokePath();
      }
      await File(source.filePath).writeAsBytes(await doc.save());
      final book = await CompanionPdfReflow(source).prepareBook();
      final page = book.pages[1]!;
      expect(page.keepOriginal, isTrue);
      expect(page.pictures.single.bounds.width, 1);
      final table = page.selectablePictures.singleWhere(
        (picture) => picture.isTable,
      );
      expect(table.bounds.left, closeTo(70 / 600, .02));
      expect(table.bounds.right, closeTo(510 / 600, .02));
      expect(table.bounds.height, closeTo(160 / 840, .02));
    },
  );

  test(
    'a reader joins a queued import ahead of the remaining OCR pages',
    () async {
      final slow = pdf.PdfDocument();
      for (var page = 1; page <= 5; page++) {
        pdf.PdfPage(slow).getGraphics()
          ..drawRect(60, 460, 120, 10)
          ..fillPath();
      }
      await File(source.filePath).writeAsBytes(await slow.save());
      final small = pdf.PdfDocument();
      pdf.PdfPage(small).getGraphics().drawString(
        pdf.PdfFont.helvetica(small),
        14,
        'Read now.',
        30,
        450,
      );
      final path = '${directory.path}/recent.pdf';
      await File(path).writeAsBytes(await small.save());
      final recent = BookSourceRecord.fromMap({
        'id': 4,
        'book_id': 2,
        'file_path': path,
      });
      final started = Completer<void>();
      final resume = Completer<void>();
      final ocr = _PageOcr()
        ..available = true
        ..onStart = () {
          if (!started.isCompleted) started.complete();
          return resume.future;
        };
      final first = CompanionPdfReflow(source, ocr: ocr).prepareBook();
      try {
        await started.future;
        CompanionPdfReflow.prepareInBackground(recent);
        final reading = CompanionPdfReflow(
          recent,
        ).prepareBook(loadedPageCount: 1, allowsCopying: true);
        resume.complete();
        expect((await reading).pages[1]!.text, 'Read now.');
        expect(ocr.calls, lessThan(5));
      } finally {
        if (!resume.isCompleted) resume.complete();
      }
      expect((await first).pages.length, 5);
      expect(ocr.calls, 5, reason: 'Completed scans must survive the switch');
    },
  );

  test(
    'OCR failure leaves no completion marker and retry recognizes the whole scan once',
    () async {
      final doc = pdf.PdfDocument();
      pdf.PdfPage(doc).getGraphics()
        ..drawRect(60, 460, 120, 10)
        ..fillPath();
      pdf.PdfPage(doc).getGraphics().drawString(
        pdf.PdfFont.helvetica(doc),
        12,
        'Native.',
        30,
        500,
      );
      await File(source.filePath).writeAsBytes(await doc.save());
      final ocr = _PageOcr();
      final reflow = CompanionPdfReflow(source, ocr: ocr);
      await expectLater(
        reflow.prepareBook(),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('第 1 页'),
          ),
        ),
      );
      expect(ocr.calls, 1);
      expect(
        await directory
            .list(recursive: true)
            .any((file) => file.path.endsWith('complete.json')),
        isFalse,
      );
      expect(await File(ocr.path).exists(), isFalse);
      ocr.available = true;
      final book = await reflow.prepareBook();
      expect(ocr.calls, 2);
      expect(book.pages[1]!.lines.single.recognized, isTrue);
      expect(book.pages[2]!.text, 'Native.');
      expect(await File(ocr.path).exists(), isFalse);
      await reflow.prepareBook(loadedPageCount: 2, allowsCopying: true);
      expect(ocr.calls, 2);
      final folder = book.layoutCache.parent;
      final marker = File('${folder.path}/complete.json');
      await File(
        '${folder.path}/1.json',
      ).writeAsString('{"lines":[],"pictures":[]}');
      ocr.available = false;
      await expectLater(
        reflow.prepareBook(loadedPageCount: 2, allowsCopying: true),
        throwsA(isA<FormatException>()),
      );
      expect(ocr.calls, 3);
      expect(await marker.exists(), isFalse);
      ocr.available = true;
      expect((await reflow.prepareBook()).pages[1]!.text, 'Recognized.');
      expect(ocr.calls, 4);
      expect(await marker.exists(), isTrue);
    },
  );
}

class _PdfHandle implements PdfDocument {
  final suspended = Completer<void>();
  bool entered = false;

  @override
  Future<T> useNativeDocumentHandle<T>(FutureOr<T> Function(int) task) async {
    entered = true;
    await suspended.future;
    return task(1);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _PageOcr extends NativeFastOcrPlugin {
  int calls = 0;
  bool available = false;
  late String path;
  Future<void> Function()? onStart;

  @override
  Future<FastOcrResult> recognizePage(
    String imagePath, {
    List<String> languages = NativeFastOcrPlugin.defaultPageLanguages,
    String? jobId,
  }) async {
    calls++;
    await onStart?.call();
    path = imagePath;
    final bytes = await File(imagePath).readAsBytes();
    final codec = await ui.instantiateImageCodec(bytes);
    final image = (await codec.getNextFrame()).image;
    try {
      expect(image.height, 2400);
      if (!available) throw const FastOcrUnavailableException('unavailable');
      return FastOcrResult(
        fullText: 'Recognized.',
        imageWidth: image.width,
        imageHeight: image.height,
        elapsedMs: 0,
        lines: const [
          FastOcrLine(
            text: 'Recognized.',
            left: 150,
            top: 1030,
            right: 530,
            bottom: 1110,
            confidence: 0.97,
            angle: 0,
          ),
        ],
      );
    } finally {
      image.dispose();
      codec.dispose();
    }
  }
}
