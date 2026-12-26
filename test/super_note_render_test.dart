// The normal suite opens the four references on phone and tablet.
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:xiaoqi_app/features/capabilities/presentation/official_tool_scope.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_quill/flutter_quill.dart' as quill;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pi_resources/note_templates.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:xiaoqi_app/features/study_notes/note_layout.dart';

import 'package:xiaoqi_app/services/note_editor_backend.dart';
import 'package:xiaoqi_app/pages/note_editor_page.dart';
import 'package:xiaoqi_app/services/database_service.dart';
import 'package:xiaoqi_app/widgets/note_editor_bar.dart';
import 'package:xiaoqi_app/widgets/note_editor_canvas.dart';

const run = String.fromEnvironment('PI_NOTE_RENDER');
final capture = run.isNotEmpty && RegExp(r'^[a-zA-Z0-9_-]+$').hasMatch(run);
const paperKey = ValueKey('note-paper');
const pageKey = ValueKey('editor-viewport');
const windowKey = ValueKey('editor-window');
const lab = 'build/super_notes_lab';
const phone = Size(390, 844);
const tablet = Size(800, 1280);

Future<void> loadFonts() async {
  for (final pair in [
    ('LXGWWenKai', 'LXGWWenKai-Regular.ttf'),
    ('NotoSansCJKSC', 'NotoSansCJKsc-Regular.otf'),
    ('MaShanZheng', 'MaShanZheng-Regular.ttf'),
    ('Roboto', 'NotoSansCJKsc-Regular.otf'),
  ]) {
    await (FontLoader(pair.$1)..addFont(rootBundle.load('assets/fonts/${pair.$2}'))).load();
  }
  final files = jsonDecode(await rootBundle.loadString('FontManifest.json')) as List;
  for (final f in files.where(
    (f) => f['family'].toString().contains('Phosphor') ||
        f['family'].toString().startsWith('packages/flutter_math_fork/KaTeX_') ||
        f['family'] == 'MaterialIcons',
  )) {
    final loader = FontLoader(f['family']);
    for (final path in f['fonts']) {
      loader.addFont(rootBundle.load(path['asset']));
    }
    await loader.load();
  }
}

Future<void> writePng(WidgetTester tester, Key key, File target, {double ratio = 1}) async {
  final surface = tester.renderObject<RenderRepaintBoundary>(find.byKey(key));
  final success = await tester.runAsync(() async {
    final image = await surface.toImage(pixelRatio: ratio);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    target.parent.createSync(recursive: true);
    target.writeAsBytesSync(bytes!.buffer.asUint8List(), flush: true);
    return true;
  });
  expect(success, isTrue);
}

Future<void> openPage(
  WidgetTester tester,
  int? id,
  Size size, {
  ValueNotifier<Map<String, bool>>? tools,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData(useMaterial3: true, fontFamily: 'NotoSansCJKSC'),
      debugShowCheckedModeBanner: false,
      locale: const Locale('zh'),
      supportedLocales: const [Locale('zh')],
      localizationsDelegates: const [
        quill.FlutterQuillLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      builder: (_, child) => RepaintBoundary(
        key: windowKey,
        child: tools == null ? child : OfficialToolScope(notifier: tools, child: child!),
      ),
      home: RepaintBoundary(
        key: pageKey,
        child: NoteEditorPage(noteId: id),
      ),
    ),
  );
  for (int i = 0; i < 150 && find.byType(NoteEditorCanvas).evaluate().isEmpty; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    await tester.pump(const Duration(milliseconds: 16));
  }
  expect(find.byType(NoteEditorCanvas), findsOneWidget);
  await tester.pumpAndSettle();
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
  expect(find.byType(NoteEditorBottomBar), findsNothing);
  expect(
    find.byTooltip('完成编辑'),
    findsNothing,
    reason:
        'Opening a note must not start editing. Focus: ${FocusManager.instance.primaryFocus}',
  );
}

Future<void> unmount(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pumpAndSettle();
  tester.view.resetViewInsets();
  tester.view.resetPhysicalSize();
  tester.view.resetDevicePixelRatio();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final service = DatabaseService();
  late Database db;
  late String scope;
  late int reference;
  setUpAll(() async {
    sqfliteFfiInit();
    await loadFonts();
    FlutterSecureStorage.setMockInitialValues({
      'xiaoqi.auth.method.v1': 'email',
      'xiaoqi.capabilities.device_token.v1': 'fixture-only',
      'xiaoqi.auth.email.v1': 'genkit-annotation-fixture@invalid.local',
    });
    scope = (await DatabaseService.currentPrivateNoteScope())!;
  });
  setUp(() async {
    db = await databaseFactoryFfiNoIsolate.openDatabase(inMemoryDatabasePath);
    service.useDatabaseForTesting(db);
    await service.createForTesting(db);
    reference = 0;
  });
  tearDown(() async {
    service.useDatabaseForTesting(null);
    await db.close();
  });
  Future<int> example(NoteTemplate t) async {
    final result = await ConversationNotesService().run(
      {
        'action': 'create',
        'note_template': t.name,
        'blocks': noteExamples[t],
        'title': t.title,
        'operation_id': 'reference-${reference++}',
      },
      conversationId: 'test',
      expectedAccountScope: scope,
      explicitRequest: true,
    );
    return result['note']['id'] as int;
  }

  Future<void> render(WidgetTester tester, int id, String name) async {
    final checks = <String, dynamic>{};
    for (final size in [phone, tablet]) {
      await openPage(tester, id, size);
      final width = size.width.toInt();
      final paper = tester.getSize(find.byKey(paperKey));
      expect(paper.width, size.width);
      expect(paper.height, greaterThan(200));
      final editor = tester.widget<NoteEditorCanvas>(find.byType(NoteEditorCanvas));
      expect(editor.readOnly, isFalse);
      expect(editor.controller.document.length, greaterThan(2));
      final heading = tester
          .state<EditableTextState>(
            find.byWidgetPredicate(
              (e) => e is EditableText && e.controller == editor.titleController,
            ),
          )
          .renderEditable;
      final text = editor.titleController.text;
      final boxes = heading.getEndpointsForSelection(
        TextSelection(baseOffset: 0, extentOffset: text.length),
      );
      final gap = (boxes.last.point.dy - boxes.first.point.dy).abs();
      checks['titleLines$width'] = 1 + (gap / heading.preferredLineHeight).round();
      if (capture) {
        final base = '$lab/$run/rendered/$name-$width';
        await writePng(tester, pageKey, File('$base-viewport.png'));
        await writePng(
          tester,
          paperKey,
          File('$base.png'),
          ratio: 1.5,
        );
        debugPrint('PAGE $name $width ${paper.height.ceil()}');
      }
      final sc = editor.pageScrollController;
      sc.jumpTo(sc.position.maxScrollExtent);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await unmount(tester);
    }
    // Work on a fresh copy, never on the original evidence. Exercise Quill's
    // text mutation and each embedded element's structured edit independently.
    await tester.runAsync(() async {
      final session = await NoteEditorSession.openEditor(noteId: id);
      final paper = session.note.paperJson;
      final document = quill.Document.fromJson(session.delta);
      final before = document.toPlainText();
      document.insert(document.length - 1, '补充验证');
      final ops = document.toDelta().toJson();
      document.close();
      int tables = 0, figures = 0;
      for (final (i, op) in ops.indexed) {
        if (op['insert'] is! Map) continue;
        final embed = noteEmbed(op['insert'] as Map);
        if (embed.key == 'pi_note_table') {
          final t = NoteEditorTable.decode(embed.value);
          t.rows.last.last += '（自测）';
          ops[i] = t.toInsert();
          tables++;
        } else if (embed.key == noteFigureKey) {
          final figure = Map<String, dynamic>.from(embed.value as Map);
          figure['text'] = '${figure['text'] ?? ''}（图注自测）';
          ops[i] = noteFigureOp(figure);
          figures++;
        }
      }
      await session.saveDraft(
        editSeq: 1,
        title: session.note.title,
        delta: ops,
        paperJson: paper,
      );
      final reopened = await NoteEditorSession.openEditor(noteId: id);
      expect(reopened.note.paperJson, paper);
      expect(reopened.delta, ops);
      final edited = quill.Document.fromJson(reopened.delta);
      expect(edited.toPlainText(), '${before.substring(0, before.length - 1)}补充验证\n');
      edited.close();
      checks.addAll({'edited': true, 'tables': tables, 'figures': figures});
      if (capture) {
        File('$lab/$run/rendered/$name-edit.json').writeAsStringSync(jsonEncode(checks));
      }
    });
    expect(checks['edited'], isTrue);
  }

  for (final t in NoteTemplate.values) {
    testWidgets('reference ${t.label} fits both editors', (tester) async {
      final id = await tester.runAsync(() => example(t));
      await render(tester, id!, 'reference-${t.name}');
    });
  }
}
