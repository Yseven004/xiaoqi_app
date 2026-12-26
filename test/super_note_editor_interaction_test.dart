import 'dart:io';
import 'dart:convert';
import 'package:xiaoqi_app/features/study_notes/note_figure.dart';
import 'package:xiaoqi_app/features/study_notes/note_element.dart';
import 'package:xiaoqi_app/features/study_notes/paper_stroke.dart';

import 'package:xiaoqi_app/features/study_notes/note_print.dart';
import 'package:xiaoqi_app/services/note_editor_pdf.dart' show studyNotePdfBytes;
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/services.dart';
import 'package:flutter_quill/flutter_quill.dart' as quill;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pi_resources/note_templates.dart';
import 'package:pi_resources/builtin_catalog.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:xiaoqi_app/features/study_notes/note_paper.dart';
import 'package:xiaoqi_app/services/database_service.dart';
import 'package:xiaoqi_app/services/note_editor_backend.dart';
import 'package:xiaoqi_app/widgets/note_editor_bar.dart';
import 'package:xiaoqi_app/widgets/note_editor_canvas.dart';
import 'super_note_render_test.dart' hide main;

const shot = String.fromEnvironment('PI_NOTE_UI');

Future<void> snapshot(WidgetTester t, String state) async {
  if (shot.isEmpty) return;
  final w = t.view.physicalSize.width.round();
  await writePng(t, windowKey, File('$lab/$shot/$state-$w.png'));
}

Future<void> settle(WidgetTester t) async {
  await t.pump(const Duration(milliseconds: 80));
  await t.pumpAndSettle();
  await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
  await t.pumpAndSettle();
}

NoteEditorCanvas canvas(WidgetTester t) =>
    t.widget<NoteEditorCanvas>(find.byType(NoteEditorCanvas));
Finder label(String text) => const {'绘图', '清单', '格式', '添加'}.contains(text)
    ? find.bySemanticsLabel(text)
    : find.byTooltip(text);
void keyboard(WidgetTester t, [double height = 270]) {
  t.view.viewInsets = FakeViewPadding(bottom: height);
}

Future<void> press(WidgetTester t, Finder f) async {
  expect(f, findsOneWidget);
  await t.tap(f);
  await settle(t);
}

Future<void> bodyFocus(WidgetTester t, {bool select = false}) async {
  final rect = t.getRect(find.byType(quill.QuillEditor).first);
  final where = rect.topLeft + const Offset(80, 17);
  if (select) {
    await t.longPressAt(where);
  } else {
    await t.tapAt(where);
  }
  await settle(t);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final service = DatabaseService();
  late Database db;
  late String scope;
  late int id;
  setUpAll(() async {
    sqfliteFfiInit();
    await loadFonts();
  });
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({
      'xiaoqi.auth.method.v1': 'email',
      'xiaoqi.capabilities.device_token.v1': 'fixture-only',
      'xiaoqi.auth.email.v1': 'genkit-annotation-fixture@invalid.local',
    });
    scope = (await DatabaseService.currentPrivateNoteScope())!;
    db = await databaseFactoryFfiNoIsolate.openDatabase(inMemoryDatabasePath);
    service.useDatabaseForTesting(db);
    await service.createForTesting(db);
    final result = await ConversationNotesService().run(
      {
        'action': 'create',
        'title': '花的结构与传粉',
        'operation_id': 'ui-note',
        'blocks': [
          {'kind': 'paragraph', 'text': '花粉从花药落到柱头上，这个过程叫作传粉。'},
          for (final entry in noteExamples[NoteTemplate.diagram]!)
            {...entry, if (entry['figure'] == 'lily') 'circle': '花药'},
        ],
      },
      conversationId: 'ui-test',
      expectedAccountScope: scope,
      explicitRequest: true,
    );
    id = result['note']['id'] as int;
  });
  tearDown(() async {
    service.useDatabaseForTesting(null);
    await db.close();
  });
  testWidgets('整页长按选字后点空白，选区和工具栏同时退出', (t) async {
    await openPage(t, id, phone);
    await bodyFocus(t, select: true);
    final editor = canvas(t);
    final text = editor.controller.document.toPlainText();
    expect(editor.controller.selection.isCollapsed, isFalse);
    expect(find.byType(NoteEditorBottomBar), findsOneWidget);
    await t.tapAt(const Offset(160, 740));
    await settle(t);
    expect(editor.focusNode.hasFocus, isFalse);
    expect(editor.controller.selection.isCollapsed, isTrue);
    expect(find.byType(NoteEditorBottomBar), findsNothing);
    expect(find.byTooltip('完成编辑'), findsNothing);
    expect(find.text('复制'), findsNothing);
    expect(editor.controller.document.toPlainText(), text);
    await unmount(t);
  });

  testWidgets('普通笔记标题与 Aa 一级标题同字号，连续换行没有附加段距', (t) async {
    final saved = await t.runAsync(() async {
      final session = await NoteEditorSession.openEditor();
      final receipt = await session.saveDraft(
        editSeq: 1,
        title: '得到的',
        delta: [
          {'insert': '得到的'},
          {'insert': '\n', 'attributes': {'header': 1}},
          {'insert': '输出应该符合预期。\n选择合适的评估方法。'},
          {'insert': '\n', 'attributes': {'blockquote': true}},
          {'insert': '检查输入示例', 'attributes': {'color': '#ae312e', 'background': '#ffed92'}},
          {'insert': '\n', 'attributes': {'list': 'checked'}},
          {'insert': '补充测试用例', 'attributes': {'color': '#ae312e', 'background': '#ffed92'}},
          {'insert': '\n', 'attributes': {'list': 'unchecked'}},
        ],
      );
      await session.close();
      return receipt.note.id!;
    });
    await openPage(t, saved!, const Size(360, 804));
    final title = t.widget<TextField>(find.byType(TextField).first);
    final config = t.widget<quill.QuillEditor>(find.byType(quill.QuillEditor).first).config;
    final h1 = config.customStyles!.h1!;
    expect(title.style!.fontSize, 26);
    expect(title.style!.fontSize, h1.style.fontSize);
    expect(title.decoration!.hintStyle!.fontSize, h1.style.fontSize);
    expect(h1.verticalSpacing.top, 0);
    expect(h1.verticalSpacing.bottom, 0);
    expect(config.customStyles!.paragraph!.verticalSpacing.bottom, 0);
    final c = canvas(t);
    c.focusNode.requestFocus();
    c.controller.updateSelection(
      const TextSelection(baseOffset: 0, extentOffset: 3),
      quill.ChangeSource.local,
    );
    await settle(t);
    await press(t, find.text('Aa'));
    await unmount(t);
  });

  testWidgets('普通引用与竖条净距 6 dp，引用 14 sp，正文保持 16 sp', (t) async {
    const body = '哈哈哈哈';
    const quote = '给vvvv巴巴爸爸';
    const start = body.length + 2;
    const end = start + quote.length;
    final saved = await t.runAsync(() async {
      final session = await NoteEditorSession.openEditor();
      final receipt = await session.saveDraft(
        editSeq: 1,
        title: '　　　就好不不不',
        delta: [
          {'insert': '\n$body\n$quote'},
          {'insert': '\n', 'attributes': {'blockquote': true}},
        ],
      );
      await session.close();
      return receipt.note.id!;
    });
    await openPage(t, saved!, const Size(360, 468));
    final c = canvas(t);
    final render = c.editorKey!.currentState!.editableTextKey.currentState!.renderEditor;
    Rect caret(int offset) => render.getLocalRectForCaret(TextPosition(offset: offset));
    final styles = t.widget<quill.QuillEditor>(find.byType(quill.QuillEditor)).config.customStyles!;
    final bar = styles.quote!.decoration!.border!.dimensions.horizontal;
    expect(bar, 1.5);
    expect(caret(start).left - caret(1).left - bar, closeTo(6, .1));
    final bodyBox = t.getRect(find.text(body, findRichText: true));
    final quoteBox = t.getRect(find.text(quote, findRichText: true));
    expect(bodyBox.height, closeTo(16 * 1.55, 1));
    expect(quoteBox.height, closeTo(14 * 1.35, 1));
    expect(styles.paragraph!.style.fontSize, 16);
    expect(styles.quote!.style.fontSize, 14);
    await t.tapAt(render.localToGlobal(caret(end).center));
    await t.pump(const Duration(milliseconds: 100));
    expect(c.controller.selection.isCollapsed, isTrue);
    expect(c.controller.selection.extentOffset, end);
    await unmount(t);
  });

  testWidgets('带历史评论的高亮文字可直接落光标和编辑，重开仍保留原评论', (t) async {
    const quote = '寻找规律';
    final saved = await t.runAsync(() async {
      final session = await NoteEditorSession.openEditor();
      final receipt = await session.saveDraft(
        editSeq: 1,
        title: '评估方法',
        delta: [
          {'insert': quote, 'attributes': {'background': '#c5e4ff'}},
          {'insert': '，识别问题。\n'},
        ],
      );
      final note = receipt.note;
      await service.addComment(
        note.id!,
        baseRevision: note.updatedAt,
        start: 0,
        end: quote.length,
        quote: quote,
        body: '历史评论内容',
      );
      await session.close();
      return note.id!;
    });
    await openPage(t, saved!, const Size(360, 804));
    final c = canvas(t);
    final render = c.editorKey!.currentState!.editableTextKey.currentState!.renderEditor;
    const pos = TextPosition(offset: 2);
    await t.tapAt(render.localToGlobal(render.getLocalRectForCaret(pos).center));
    await t.pump(const Duration(milliseconds: 100));
    expect(c.focusNode.hasPrimaryFocus, isTrue);
    expect(c.controller.selection, const TextSelection.collapsed(offset: 2));
    expect(find.text('历史评论内容'), findsNothing);
    expect(find.text('问 π'), findsNothing);
    c.controller.replaceText(2, 0, '共同', const TextSelection.collapsed(offset: 4));
    await settle(t);
    await press(t, label('完成编辑'));
    await unmount(t);
    await openPage(t, saved, const Size(360, 804));
    expect(canvas(t).controller.document.toPlainText(), contains('寻找共同规律'));
    final history = await t.runAsync(() => service.listComments(saved));
    expect(history!.single['body'], '历史评论内容');
    await unmount(t);
  });

  testWidgets('Aa caret colour survives keyboard, Chinese composition, newline and reset', (
    t,
  ) async {
    await openPage(t, null, const Size(360, 804));
    await bodyFocus(t);
    keyboard(t);
    await settle(t);
    final controller = canvas(t).controller;
    final focus = canvas(t).focusNode;

    Future<void> showFormat() async {
      await press(t, find.text('Aa'));
      keyboard(t, 0);
      await settle(t);
      expect(focus.hasFocus, isTrue);
      expect(find.text('Aa'), findsNothing);
    }

    Future<void> resume() async {
      await press(t, label('关闭格式'));
      keyboard(t);
      await settle(t);
      expect(focus.hasFocus, isTrue);
    }

    Future<void> input(String body, {TextRange composing = TextRange.empty}) async {
      t.testTextInput.updateEditingValue(
        TextEditingValue(
          text: '$body\n',
          selection: TextSelection.collapsed(offset: body.length),
          composing: composing,
        ),
      );
      await settle(t);
      expect(controller.document.toPlainText(), '$body\n');
    }

    await showFormat();
    final format = find.byType(NoteEditorBottomBar);
    expect(t.getSize(format).height, inInclusiveRange(250, 285));
    final styles = ['一级标题', '二级标题', '三级标题', '正文', '引用'];
    final rows = [
      styles,
      ['粗体', '斜体', '下划线', '删除线', '行内代码'],
      ['无序列表', '清单', '有序列表', '增加缩进', '减少缩进'],
      ['左对齐', '居中', '右对齐', '高亮颜色', '文字颜色'],
    ];
    var lastRow = 0.0;
    for (final row in rows) {
      final centers = row.map((name) => t.getCenter(find.byTooltip(name))).toList();
      expect(centers.first.dy, greaterThan(lastRow));
      for (var i = 1; i < centers.length; i++) {
        expect(centers[i].dx, greaterThan(centers[i - 1].dx));
        expect(centers[i].dy, closeTo(centers.first.dy, 1));
      }
      lastRow = centers.first.dy;
    }
    await press(t, label('文字颜色'));
    await press(t, label('文字蓝'));
    expect(find.byTooltip('文字蓝'), findsNothing);
    expect(controller.document.toPlainText(), '\n');
    await press(t, label('高亮颜色'));
    await press(t, label('高亮黄'));
    await resume();
    // Mobile IMEs can report the same insertion point on resuming input.
    controller.updateSelection(controller.selection, quill.ChangeSource.local);
    await settle(t);
    await input('ni', composing: const TextRange(start: 0, end: 2));
    await input('你');
    await input('你好');
    await input('你好\n');
    await input('你好\n新');
    for (final index in [0, 1, 3]) {
      final attrs = controller.document.collectStyle(index, 1).attributes;
      expect(attrs['color']?.value, '#194790', reason: '字色 @ $index');
      expect(attrs['background']?.value, '#ffed92', reason: '高亮 @ $index');
    }
    await showFormat();
    await press(t, label('文字颜色'));
    await press(t, label('文字红'));
    await resume();
    await input('你好\n新字');
    expect(controller.document.collectStyle(3, 1).toJson(), containsPair('color', '#194790'));
    expect(controller.document.collectStyle(4, 1).toJson(), containsPair('color', '#ae312e'));
    await showFormat();
    await press(t, label('文字颜色'));
    await press(t, label('清除颜色'));
    await resume();
    await input('你好\n新字色');
    final end = controller.document.collectStyle(5, 1).attributes;
    expect(end.containsKey('color'), isFalse);
    expect(end['background']?.value, '#ffed92');

    // Returning to the middle of blue text must not restore its colour
    // after the user has explicitly cleared it.
    controller.updateSelection(
      const TextSelection.collapsed(offset: 1),
      quill.ChangeSource.local,
    );
    await settle(t);
    controller.replaceText(1, 0, '甲', const TextSelection.collapsed(offset: 2));
    await settle(t);
    final cleared = controller.document.collectStyle(1, 1).attributes;
    expect(cleared.containsKey('color'), isFalse);
    expect(cleared['background']?.value, '#ffed92');

    // Colouring a selection also sets the next insertion colour.
    controller.updateSelection(
      const TextSelection(baseOffset: 0, extentOffset: 1),
      quill.ChangeSource.local,
    );
    await settle(t);
    await showFormat();
    await press(t, label('文字颜色'));
    await press(t, label('文字绿'));
    await press(t, label('高亮颜色'));
    await press(t, label('清除颜色'));
    await resume();
    controller.updateSelection(
      const TextSelection.collapsed(offset: 2),
      quill.ChangeSource.local,
    );
    await settle(t);
    expect(controller.getSelectionStyle().attributes['color']?.value, '#185636');
    expect(controller.getSelectionStyle().attributes.containsKey('background'), isFalse);
    controller.replaceText(2, 0, 'pin', const TextSelection.collapsed(offset: 5));
    controller.replaceText(2, 3, '拼', const TextSelection.collapsed(offset: 3));
    controller.replaceText(3, 0, '\n\n乙', const TextSelection.collapsed(offset: 6));
    await settle(t);
    for (final offset in [0, 2, 5]) {
      final attrs = controller.document.collectStyle(offset, 1).attributes;
      expect(attrs['color']?.value, '#185636', reason: '字色 @ $offset');
      expect(attrs.containsKey('background'), isFalse, reason: '高亮 @ $offset');
    }
    final untouched = controller.document.collectStyle(6, 1).attributes;
    expect(untouched['color']?.value, '#194790');
    expect(untouched['background']?.value, '#ffed92');
    await press(t, label('完成编辑'));
    await unmount(t);
  });

  test('Aa input colours survive deletion and undo, scoped to one editor', () {
    NoteEditorController editor() {
      final controller = NoteEditorController(
        document: quill.Document.fromJson([
          {'insert': '原文', 'attributes': {'bold': true}},
          {'insert': '\n'},
        ]),
        selection: const TextSelection.collapsed(offset: 1),
      );
      addTearDown(controller.dispose);
      return controller;
    }

    final first = editor();
    first.chooseColor(quill.ColorAttribute('#ae312e'));
    first.chooseColor(quill.BackgroundAttribute('#ffed92'));
    expect(first.hasUndo, isFalse);
    first.replaceText(1, 0, '新', const TextSelection.collapsed(offset: 2));
    first.undo();
    expect(first.document.toPlainText(), '原文\n');
    first.redo();
    expect(first.document.toPlainText(), '原新文\n');
    first.replaceText(1, 1, '', const TextSelection.collapsed(offset: 1));
    first.updateSelection(const TextSelection.collapsed(offset: 2), quill.ChangeSource.local);
    first.replaceText(2, 0, '续写', const TextSelection.collapsed(offset: 4));
    expect(first.document.collectStyle(2, 2).toJson(), {
      'color': '#ae312e',
      'background': '#ffed92',
      'bold': true,
    });
    expect(first.document.collectStyle(0, 2).toJson(), {'bold': true});
    final next = editor();
    next.replaceText(1, 0, '新', const TextSelection.collapsed(offset: 2));
    expect(next.document.collectStyle(1, 1).toJson(), {'bold': true});
  });

  testWidgets('Aa palette dismisses before format and never refocuses an empty note', (t) async {
    await openPage(t, null, const Size(320, 620));
    await bodyFocus(t);
    keyboard(t);
    await settle(t);
    final focus = canvas(t).focusNode;
    await press(t, find.text('Aa'));
    keyboard(t, 0);
    await settle(t);
    for (final item in ['粗体', '文字颜色', '引用']) {
      expect(t.getRect(label(item)).right, lessThanOrEqualTo(320));
    }
    await press(t, label('文字颜色'));
    await press(t, label('高亮颜色'));
    expect(label('文字红'), findsNothing);
    expect(label('高亮黄'), findsOneWidget);
    await t.binding.handlePopRoute();
    await settle(t);
    expect(label('高亮黄'), findsNothing);
    expect(label('关闭格式'), findsOneWidget);
    await press(t, label('文字颜色'));
    await press(t, label('粗体'));
    expect(label('文字红'), findsNothing);
    expect(canvas(t).controller.getSelectionStyle().attributes['bold']?.value, true);
    await t.binding.handlePopRoute();
    await settle(t);
    expect(focus.hasFocus, isFalse);
    expect(find.byType(NoteEditorBottomBar), findsNothing);
    await bodyFocus(t);
    keyboard(t);
    await settle(t);
    keyboard(t, 0);
    await settle(t);
    expect(focus.hasFocus, isFalse);
    await unmount(t);
  });

  testWidgets('Aa stays reachable at large font sizes and closes on permission loss', (t) async {
    t.platformDispatcher.textScaleFactorTestValue = 1.6;
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    final policy = ValueNotifier<Map<String, bool>>({...officialToolDefaults, noteEditorId: true});
    addTearDown(policy.dispose);
    await openPage(t, id, const Size(320, 640), tools: policy);
    final controller = canvas(t).controller;
    final before = controller.document.toDelta().toJson();
    await bodyFocus(t);
    keyboard(t);
    await settle(t);
    await press(t, find.text('Aa'));
    keyboard(t, 0);
    await settle(t);
    await t.ensureVisible(label('引用'));
    await settle(t);
    expect(label('引用').hitTestable(), findsOneWidget);
    await t.ensureVisible(label('文字颜色'));
    await press(t, label('文字颜色'));
    expect(label('文字蓝').hitTestable(), findsOneWidget);
    expect(label('无序列表'), findsNothing);
    policy.value = {...policy.value, noteEditorId: false};
    await settle(t);
    expect(find.byType(NoteEditorBottomBar), findsNothing);
    expect(controller.readOnly, isTrue);
    expect(controller.document.toDelta().toJson(), before);
    await unmount(t);
  });

  for (final size in [phone, tablet]) {
    testWidgets('cancel recording leaves the note unchanged @ $size', (t) async {
      await openPage(t, id, size);
      final before = canvas(t).controller.document.toDelta().toJson();
      await bodyFocus(t);
      keyboard(t);
      await settle(t);
      await press(t, label('添加'));
      keyboard(t, 0);
      await settle(t);
      await press(t, find.text('录音'));
      expect(find.text('开始录音'), findsOneWidget);
      await press(t, find.text('取消'));
      expect(canvas(t).controller.document.toDelta().toJson(), before);
      await unmount(t);
    });

    testWidgets('saved elements stay read-only across a body edit and reopen @ $size', (t) async {
      final ink = await t.runAsync(
        () => encodePaperInk([
          PaperStroke(
            path: const [Offset(12, 64), Offset(183, 64)],
            color: Colors.red,
            strokeWidth: 3,
          ),
        ]),
      );
      final elements = [
        {'kind': 'sticky', 'text': '花药由花丝支撑', 'tone': 'green', 'ink': ink!},
        {'kind': 'sticker', 'text': '易错'},
        {'kind': 'textbox', 'text': '观察花粉'},
        {'kind': 'formula', 'text': 'x^2+1'},
        {'kind': 'divider', 'pattern': 'dotted'},
        {'kind': 'focus', 'text': '区分传粉和受精'},
      ];
      final savedId = await t.runAsync(() async {
        final session = await NoteEditorSession.openEditor();
        final saved = await session.saveDraft(
          editSeq: 1,
          title: '花的结构',
          delta: [
            {'insert': '观察记录\n'},
            for (final data in elements) ...[
              noteElementOp(data),
              {'insert': '\n'},
            ],
          ],
        );
        await session.close();
        return saved.note.id!;
      });
      await openPage(t, savedId!, size);
      final views = find.byType(NoteElementView);
      List<Map> displayed() => t.widgetList<NoteElementView>(views).map((v) => v.data).toList();
      expect(displayed(), elements);
      expect(find.text('花药由花丝支撑'), findsOneWidget);
      expect(find.text('易错'), findsOneWidget);
      expect(find.text('观察花粉'), findsOneWidget);
      expect(find.text('区分传粉和受精'), findsOneWidget);
      expect(
        find.ancestor(of: views, matching: find.byWidgetPredicate((w) => w is LongPressDraggable)),
        findsNothing,
      );
      await t.longPressAt(t.getCenter(views.first));
      await settle(t);
      expect(find.byType(BottomSheet), findsNothing);
      expect(find.byKey(const ValueKey('note-editor-selection-surface')), findsNothing);
      for (var i = 0; i < elements.length; i++) {
        final item = views.at(i);
        await t.ensureVisible(item);
        await settle(t);
        expect(t.getSize(item).height, greaterThan(0));
        await t.tapAt(t.getCenter(item));
        await settle(t);
        expect(find.byType(BottomSheet), findsNothing, reason: elements[i]['kind'] as String);
        expect(label('完成编辑'), findsNothing);
      }
      expect(displayed(), elements);

      canvas(t).pageScrollController.jumpTo(0);
      await settle(t);
      await bodyFocus(t);
      canvas(t).controller.replaceText(0, 0, '补充', const TextSelection.collapsed(offset: 2));
      await settle(t);
      await press(t, label('完成编辑'));
      await t.pump(const Duration(seconds: 2));
      await settle(t);
      await unmount(t);
      await openPage(t, savedId, size);
      expect(canvas(t).controller.document.toPlainText(), startsWith('补充观察记录'));
      expect(displayed(), elements);
      await unmount(t);
    });

    testWidgets(
      'title palette, undo and no focus reclaimed after closing an empty input @ $size',
      (t) async {
        await openPage(t, id, size);
        final title = find.byWidgetPredicate(
          (w) => w is TextField && w.controller == canvas(t).titleController,
        );
        await press(t, title);
        keyboard(t);
        await settle(t);
        expect(canvas(t).titleFocusNode.hasFocus, true);
        final old = canvas(t).paper.titleColor;
        await press(t, label('格式'));
        keyboard(t, 0);
        await settle(t);
        expect(find.byTooltip('高亮黄'), findsNothing);
        await press(t, label('标题蓝'));
        expect(canvas(t).paper.titleColor, 0xff194790);
        await press(t, label('撤销'));
        expect(canvas(t).paper.titleColor, old);
        await press(t, label('重做'));
        expect(canvas(t).paper.titleColor, 0xff194790);
        await press(t, label('完成编辑'));
        await unmount(t);
        await openPage(t, id, size);
        expect(canvas(t).paper.titleColor, 0xff194790);
        await press(t, title);
        keyboard(t);
        await settle(t);
        await t.enterText(title, '');
        keyboard(t, 0);
        await settle(t);
        await t.pump(const Duration(milliseconds: 350));
        expect(canvas(t).titleFocusNode.hasFocus, false);
        expect(find.byType(NoteEditorBottomBar), findsNothing);
        expect(canvas(t).controller.document.toPlainText(), contains('花粉从花药'));
        await unmount(t);
      },
    );
    testWidgets(
      'ink permission is rechecked while writing, reopen after retry keeps the stroke @ $size',
      (t) async {
        final policy = ValueNotifier<Map<String, bool>>({
          ...officialToolDefaults,
          drawingBoardId: false,
        });
        await openPage(t, id, size, tools: policy);
        await bodyFocus(t, select: true);
        expect(label('绘图'), findsNothing);
        expect(label('格式'), findsOneWidget);
        policy.value = {...policy.value, drawingBoardId: true};
        await settle(t);
        await press(t, label('绘图'));
        expect(find.byTooltip('画笔'), findsOneWidget);
        await t.runAsync(
          () => db.execute(
            "CREATE TEMP TRIGGER block_test_save BEFORE UPDATE ON notes BEGIN SELECT RAISE(ABORT, 'fixture full disk'); END",
          ),
        );
        final from = t.getTopLeft(find.byKey(paperKey)) + const Offset(80, 100);
        await t.timedDragFrom(from, const Offset(100, 55), const Duration(milliseconds: 450));
        await settle(t);
        policy.value = {...policy.value, drawingBoardId: false};
        await settle(t);
        await t.pump(const Duration(seconds: 2));
        await settle(t);
        expect(find.byTooltip('画笔'), findsNothing);
        expect(find.text('重试'), findsOneWidget);
        expect(canvas(t).controller.document.toPlainText(), contains('花粉从花药'));
        await t.runAsync(() => db.execute('DROP TRIGGER block_test_save'));
        await press(t, find.text('重试'));
        await settle(t);
        expect(find.text('重试'), findsNothing);
        await unmount(t);
        await openPage(t, id, size, tools: policy);
        expect(canvas(t).paper.ink, isNotNull);
        await unmount(t);
        policy.dispose();
      },
    );
    testWidgets('export uses the saved canvas, including offscreen figures and ink @ $size', (
      t,
    ) async {
      await openPage(t, id, size);
      await settle(t);
      final target = t.renderObject<NotePrintSurface>(find.byKey(paperKey));
      final figures = canvas(t).anchors!.bounds(target);
      expect(figures, hasLength(1));
      final result = await t.runAsync(() async {
        var n = 0;
        final bytes = await studyNotePdfBytes(
          '花的结构与传粉',
          (ratio) => target
              .pages(heightPerWidth: ratio, figures: figures, current: () => true)
              .map((p) {
                if (shot.isNotEmpty) {
                  File('$lab/$shot/print-${size.width.round()}-${++n}.png')
                    ..createSync(recursive: true)
                    ..writeAsBytesSync(p);
                }
                return p;
              }),
        );
        if (shot.isNotEmpty) {
          File('$lab/$shot/study-${size.width.round()}.pdf').writeAsBytesSync(bytes);
        }
        return bytes;
      });
      expect(result, isNotNull);
      expect(ascii.decode(result!.take(4).toList()), '%PDF');
      expect(result.length, greaterThan(10000));
      await unmount(t);
    });
    testWidgets(
      'red circle is a separate erasable stroke, not baked into the figure @ $size',
      (t) async {
        await openPage(t, id, size);
        await bodyFocus(t);
        keyboard(t);
        await settle(t);
        await press(t, label('绘图'));
        keyboard(t, 0);
        await settle(t);
        final widget = t.widget<NoteFigure>(find.byType(NoteFigure));
        final area = t.getRect(find.byKey(widget.anchor!));
        final target = figureTarget(widget.data, area.size, '花药')!.shift(area.topLeft);
        await snapshot(t, 'circle');
        await press(t, find.byTooltip('橡皮'));
        final tools = find.byKey(const ValueKey('drawing-eraser-popover'));
        expect(tools, findsNothing);
        expect(t.getRect(find.byKey(widget.anchor!)), area);
        await press(t, find.byTooltip('橡皮'));
        expect(tools, findsOneWidget);
        await t.tapAt(target.center);
        await settle(t);
        expect(tools, findsNothing);
        expect(t.getRect(find.byKey(widget.anchor!)), area);
        await t.timedDragFrom(
          target.centerLeft - const Offset(16, 0),
          Offset(target.width + 32, 0),
          const Duration(milliseconds: 500),
        );
        await settle(t);
        await snapshot(t, 'erased');
        expect(
          t.widget<NoteEditorNavigation>(find.byType(NoteEditorNavigation)).onUndo,
          isNotNull,
        );
        await press(t, label('撤销'));
        expect(
          t.widget<NoteEditorNavigation>(find.byType(NoteEditorNavigation)).onRedo,
          isNotNull,
        );
        await snapshot(t, 'circle-undo');
        await press(t, label('重做'));
        await press(t, label('完成编辑'));
        await t.pump(const Duration(seconds: 2));
        await settle(t);
        await unmount(t);
        final session = await t.runAsync(() => NoteEditorSession.openEditor(noteId: id));
        expect(session!.note.contentDelta, contains('lily'));
        final current = NotePaper.decode(session.note.paperJson);
        expect(current.marks, isEmpty);
        expect(current.hasInk, isFalse);
        await openPage(t, id, size);
        await snapshot(t, 'erased-reopen');
        final before = t.widget<NoteFigure>(find.byType(NoteFigure)).data;
        await press(t, find.byType(NoteFigure));
        await press(t, find.text('图上方'));
        await press(t, find.byTooltip('图注左对齐'));
        await press(t, find.text('完成'));
        await t.pump(const Duration(seconds: 2));
        await settle(t);
        await unmount(t);
        await openPage(t, id, size);
        final after = t.widget<NoteFigure>(find.byType(NoteFigure)).data;
        expect(after['caption_position'], 'above');
        expect(after['caption_alignment'], 'left');
        expect(after['labels'], before['labels']);
        expect(after['blockId'], before['blockId']);
        expect(after['text'], before['text']);
        expect(
          t.getRect(find.text(after['text'] as String)).bottom,
          lessThan(
            t.getRect(find.byKey(t.widget<NoteFigure>(find.byType(NoteFigure)).anchor!)).top,
          ),
        );
        await snapshot(t, 'moved-caption');
        await unmount(t);
      },
    );
    testWidgets('ink stays at its paper position while the page grows and shrinks @ $size', (
      t,
    ) async {
      await openPage(t, id, size);
      await settle(t);
      final surface = t.renderObject<NotePrintSurface>(find.byKey(paperKey));
      final figure = t.widget<NoteFigure>(find.byType(NoteFigure));
      final bounds = t.getRect(find.byKey(figure.anchor!));
      final initial = surface.size.height;
      final crop = bounds.shift(-surface.localToGlobal(Offset.zero));
      Future<List<int>> figurePixels() async {
        final bytes = await t.runAsync(() async {
          final bitmap = await surface.renderStrip(crop, 1);
          try {
            return (await bitmap.toByteData())!.buffer.asUint8List();
          } finally {
            bitmap.dispose();
          }
        });
        return bytes!;
      }

      final before = await figurePixels();
      final controller = canvas(t).controller;
      final start = controller.document.length - 1;
      final more = List.filled(18, '\n补充练习').join();
      controller.replaceText(start, 0, more, null);
      await settle(t);
      expect(surface.size.height, greaterThan(initial + 100));
      expect(t.getRect(find.byKey(figure.anchor!)), bounds);
      expect(
        listEquals(before, await figurePixels()),
        isTrue,
        reason: 'Adding content below an illustration moved its ink',
      );
      controller.replaceText(start, more.length, '', null);
      await settle(t);
      expect(
        listEquals(before, await figurePixels()),
        isTrue,
        reason: 'Shortening the page moved its ink',
      );
      await unmount(t);
    });
    testWidgets('two fingers scroll the page without adding a mark @ $size', (t) async {
      await openPage(t, id, size);
      await bodyFocus(t);
      keyboard(t);
      await settle(t);
      final editor = canvas(t);
      editor.controller.replaceText(
        editor.controller.document.length - 1,
        0,
        List.filled(40, '\n观察与记录').join(),
        null,
      );
      await settle(t);
      await press(t, label('绘图'));
      keyboard(t, 0);
      await settle(t);
      final scroll = editor.pageScrollController;
      scroll.jumpTo(0);
      await settle(t);
      final start = t.getTopLeft(find.byKey(paperKey)) + const Offset(80, 250);
      final a = await t.startGesture(start);
      final b = await t.startGesture(start + const Offset(90, 0));
      await t.pump();
      await a.moveBy(const Offset(0, -72));
      await b.moveBy(const Offset(0, -72));
      await t.pump();
      await a.up();
      await b.up();
      await settle(t);
      expect(scroll.offset, greaterThan(60));
      expect(t.widget<NoteEditorNavigation>(find.byType(NoteEditorNavigation)).onUndo, isNull);
      await press(t, label('完成编辑'));
      await t.pump(const Duration(seconds: 2));
      await settle(t);
      await unmount(t);
      final session = await t.runAsync(() => NoteEditorSession.openEditor(noteId: id));
      final paper = NotePaper.decode(session!.note.paperJson);
      // The original generated circle alone remains.
      expect(paper.ink?['drawables'] ?? paper.marks, hasLength(1));
    });
    testWidgets('cell Aa edits survive moving a row and reopening @ $size', (t) async {
      final result = await t.runAsync(
        () => ConversationNotesService().run(
          {
            'action': 'create',
            'title': '气象',
            'operation_id': 'ui-table',
            'blocks': [
              {
                'kind': 'table',
                'columns': ['现象', '备注'],
                'rows': [
                  ['雾', '能见度低'],
                  ['云', '高度不同'],
                ],
              },
            ],
          },
          conversationId: 'ui-test',
          expectedAccountScope: scope,
          explicitRequest: true,
        ),
      );
      final tableId = result!['note']['id'] as int;
      await openPage(t, tableId, size);
      final target = find.text('能见度低');
      await t.tapAt(t.getCenter(target));
      await settle(t);
      await t.tapAt(t.getCenter(target));
      keyboard(t);
      await settle(t);
      expect(label('完成编辑'), findsOneWidget);
      await press(t, find.text('Aa'));
      keyboard(t, 0);
      await settle(t);
      expect(find.byTooltip('有序列表'), findsNothing);
      for (final action in ['高亮黄', '居中', '文字红', '粗体']) {
        if (action == '高亮黄') await press(t, label('高亮颜色'));
        if (action == '文字红') await press(t, label('文字颜色'));
        await press(t, find.byTooltip(action));
      }
      await press(t, find.bySemanticsLabel('第 2 行操作'));
      await press(t, find.text('向下移动 1 行'));
      await press(t, label('返回笔记列表'));
      await unmount(t);
      await openPage(t, tableId, size);
      final ops = canvas(t).controller.document.toDelta().toJson();
      final table = NoteEditorTable.decode(noteEmbed(ops.first['insert'] as Map).value);
      expect(table.rows.last.last, '能见度低');
      expect(table.formats, {
        (row: 2, column: 1): {
          'align': 'center',
          'color': '#ae312e',
          'bold': true,
          'background': '#ffed92',
        },
      });
      await unmount(t);
    });

    testWidgets(
      'stationary CJK long press survives pointer noise and keyboard transition @ $size',
      (t) async {
        await openPage(t, id, size);
        await bodyFocus(t);
        keyboard(t);
        await settle(t);
        final where =
            t.getTopLeft(find.byType(quill.QuillEditor).first) + const Offset(84, 17);
        final pressHold = await t.startGesture(where);
        await t.pump(const Duration(milliseconds: 650));
        final selected = canvas(t).controller.selection;
        expect(selected.isCollapsed, false);
        await pressHold.moveBy(const Offset(1.5, 1));
        await t.pump(const Duration(milliseconds: 32));
        await pressHold.up();
        await settle(t);
        expect(canvas(t).controller.selection, selected);
        await press(t, find.text('Aa'));
        expect(t.getSize(find.byType(NoteEditorBottomBar)).height, lessThan(70));
        keyboard(t, 0);
        await settle(t);
        expect(t.getSize(find.byType(NoteEditorBottomBar)).height, greaterThan(150));
        expect(canvas(t).controller.selection, selected);
        await unmount(t);
      },
    );

    testWidgets('selection and four actions @ $size', (t) async {
      await openPage(t, id, size);
      await press(t, label('更多'));
      for (final item in ['版本历史', '分享 PDF', '移动到笔记本', '移入回收站']) {
        expect(find.text(item), findsOneWidget);
      }
      await snapshot(t, 'more');
      await t.tapAt(const Offset(10, 400));
      await settle(t);
      await bodyFocus(t, select: true);
      expect(canvas(t).controller.selection.isCollapsed, false);
      await snapshot(t, 'selection');
      const actions = ['剪切', '复制', '粘贴', '全选', '链接'];
      final bar = find.byKey(const ValueKey('note-editor-selection-surface'));
      expect(bar, findsOneWidget);
      expect(find.text('评论'), findsNothing);
      expect(find.bySemanticsLabel('评论'), findsNothing);
      for (final name in actions) {
        expect(find.descendant(of: bar, matching: find.text(name)), findsOneWidget);
      }
      final rect = t.getRect(bar);
      expect(rect.left, greaterThanOrEqualTo(7));
      expect(rect.right, lessThanOrEqualTo(size.width - 7));
      expect(rect.height, lessThanOrEqualTo(60));
      expect(rect.bottom, lessThan(size.height * .65));
      final bottom = find.byType(NoteEditorBottomBar);
      expect(bottom, findsOneWidget);
      expect(label('完成编辑'), findsOneWidget);
      final centers = [
        for (final name in ['绘图', '清单', '格式', '添加']) t.getCenter(label(name)),
      ];
      final start = t.getCenter(label('返回笔记列表')).dx;
      final end = t.getCenter(label('更多')).dx;
      for (final (i, p) in centers.indexed) {
        expect(p.dx, closeTo(start + (end - start) * i / 3, 1));
      }
      await press(t, find.text('Aa'));
      expect(find.byTooltip('有序列表'), findsOneWidget);
      expect(find.byTooltip('无序列表'), findsOneWidget);
      expect(find.text('Aa'), findsNothing);
      expect(find.byTooltip('高亮黄'), findsNothing);
      final bold = t.getRect(label('粗体'));
      final code = t.getRect(label('行内代码'));
      final inset = size == tablet ? 44.0 : 16.0;
      expect(bold.left, closeTo(inset, 1));
      expect(size.width - code.right, closeTo(inset, 1));
      expect(bold.height, size == tablet ? 60 : 48);
      await snapshot(t, 'format');
      final selection = canvas(t).controller.selection;
      await press(t, label('文字颜色'));
      await press(t, label('文字绿'));
      expect(canvas(t).controller.selection, selection);
      expect(canvas(t).controller.getSelectionStyle().attributes['color']?.value, '#185636');
      expect(
        canvas(t).controller.document.collectStyle(selection.end, 1).attributes['color']?.value,
        isNot('#185636'),
      );
      await press(t, label('高亮颜色'));
      await press(t, find.byTooltip('高亮黄'));
      expect(find.byTooltip('高亮黄'), findsNothing);
      expect(
        canvas(t).controller.document.toDelta().toJson().any(
          (op) => op['attributes']?['background'] == '#ffed92',
        ),
        true,
      );
      await press(t, label('关闭格式'));
      await press(t, label('添加'));
      const names = ['图片', '视频', '表格', '可视化', '录音', '文件'];
      expect(NoteEditorInsertAction.values.map((action) => action.label), names);
      for (final name in ['便签', '贴纸', '文本框', '公式', '分隔线', '重点框']) {
        expect(find.descendant(of: bottom, matching: find.text(name)), findsNothing);
      }
      final cols = size == tablet ? 6 : 3;
      final positions = <Offset>[];
      for (final (i, name) in names.indexed) {
        final text = find.descendant(of: bottom, matching: find.text(name));
        expect(text.hitTestable(), findsOneWidget);
        final position = t.getCenter(text);
        positions.add(position);
        expect(position.dy, closeTo(positions[(i ~/ cols) * cols].dy, 1));
        expect(position.dx, closeTo(positions[i % cols].dx, 1));
        if (i % cols != 0) expect(position.dx, greaterThan(positions[i - 1].dx));
        if (i >= cols) expect(position.dy, greaterThan(positions[i - cols].dy));
      }
      await snapshot(t, 'add');
      await press(t, label('完成编辑'));
      expect(label('完成编辑'), findsNothing);
      expect(label('撤销'), findsNothing);
      expect(label('重做'), findsNothing);
      expect(bottom, findsNothing);
      expect(find.byType(NoteEditorCanvas), findsOneWidget);
      await unmount(t);
      await openPage(t, id, size);
      expect(
        canvas(t).controller.document.collectStyle(selection.start, 1).attributes['color']?.value,
        '#185636',
      );
      expect(
        canvas(t).controller.document.toDelta().toJson().any(
          (op) => op['attributes']?['background'] == '#ffed92',
        ),
        true,
      );
      await unmount(t);
    });
    testWidgets('external keyboard can reach tools without raising the IME @ $size', (
      t,
    ) async {
      await openPage(t, id, size);
      await bodyFocus(t);
      Future<void> chord(LogicalKeyboardKey key) async {
        await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await t.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
        await t.sendKeyEvent(key);
        await t.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
        await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await settle(t);
      }

      expect(find.byType(NoteEditorBottomBar), findsNothing);
      await chord(LogicalKeyboardKey.digit3);
      expect(find.byTooltip('有序列表'), findsOneWidget);
      await chord(LogicalKeyboardKey.digit4);
      expect(find.text('图片'), findsOneWidget);
      await chord(LogicalKeyboardKey.enter);
      expect(find.byType(NoteEditorBottomBar), findsNothing);
      expect(canvas(t).focusNode.hasFocus, isFalse);
      await unmount(t);
    });
    testWidgets('keyboard, checklist, freehand, undo, redo, reopen @ $size', (t) async {
      await openPage(t, id, size);
      await bodyFocus(t);
      keyboard(t);
      await settle(t);
      expect(find.byType(NoteEditorBottomBar), findsOneWidget);
      await snapshot(t, 'keyboard');
      await press(t, label('清单'));
      expect(
        canvas(t).controller.document.toDelta().toJson().any(
          (op) => op['attributes']?['list'] == 'unchecked',
        ),
        true,
      );
      final originalTop = t.getTopLeft(find.byKey(paperKey));
      final originalFigure = t.getRect(find.byType(NoteFigure).first);
      final scrollOffset = canvas(t).pageScrollController.offset;
      await press(t, label('绘图'));
      keyboard(t, 0);
      await settle(t);
      final brush = find.byTooltip('画笔');
      expect(brush, findsOneWidget);
      expect(find.byTooltip('橡皮'), findsOneWidget);
      expect(find.byTooltip('完成涂鸦'), findsNothing);
      expect(t.getTopLeft(find.byKey(paperKey)), originalTop);
      expect(t.getRect(find.byType(NoteFigure).first), originalFigure);
      expect(canvas(t).pageScrollController.offset, scrollOffset);
      expect(t.getBottomLeft(brush).dy, greaterThan(originalTop.dy));
      await snapshot(t, 'draw-open');
      final picker = find.byTooltip('颜色与笔尖粗细');
      await press(t, picker);
      final palette = find.byKey(const ValueKey('drawing-color-popover'));
      expect(palette, findsOneWidget);
      expect(t.getTopLeft(find.byKey(paperKey)), originalTop);
      expect(t.getRect(find.byType(NoteFigure).first), originalFigure);
      await snapshot(t, 'draw-palette');
      await press(t, picker);
      final stroke = t.getTopLeft(find.byKey(paperKey)) + const Offset(105, 124);
      await t.timedDragFrom(stroke, const Offset(116, 36), const Duration(milliseconds: 500));
      await settle(t);
      expect(brush, findsNothing);
      await snapshot(t, 'draw');
      await t.pump(const Duration(milliseconds: 1300));
      await settle(t);
      expect(brush, findsOneWidget);
      expect(palette, findsNothing);
      expect(
        t.widget<NoteEditorNavigation>(find.byType(NoteEditorNavigation)).onUndo,
        isNotNull,
      );
      await press(t, label('撤销'));
      expect(
        t.widget<NoteEditorNavigation>(find.byType(NoteEditorNavigation)).onRedo,
        isNotNull,
      );
      await press(t, label('重做'));
      await press(t, label('完成编辑'));
      await t.pump(const Duration(seconds: 2));
      await settle(t);
      expect(find.byType(NoteEditorBottomBar), findsNothing);
      await unmount(t);
      final session = await t.runAsync(() => NoteEditorSession.openEditor(noteId: id));
      final initialInk = NotePaper.decode(session!.note.paperJson).ink;
      expect(initialInk, isNotNull);
      await openPage(t, id, size);
      await snapshot(t, 'reopen');
      final figure = find.byType(NoteFigure).first;
      final original = t.getTopLeft(figure).dy;
      await bodyFocus(t);
      final controller = canvas(t).controller;
      final extra = List.filled(5, '这段话用来让正文产生自然换行，检查原页批注是否跟着文字移动。').join();
      controller.replaceText(0, 0, extra, const TextSelection.collapsed(offset: 1));
      await settle(t);
      expect(t.getTopLeft(figure).dy, greaterThan(original + 24));
      await press(t, label('完成编辑'));
      await t.pump(const Duration(seconds: 2));
      await settle(t);
      await snapshot(t, 'wrapped');
      await unmount(t);
      final wrapped = await t.runAsync(() => NoteEditorSession.openEditor(noteId: id));
      expect(wrapped!.note.content, contains(extra));
      expect(NotePaper.decode(wrapped.note.paperJson).ink, initialInk);
      await openPage(t, id, size);
      await snapshot(t, 'wrapped-reopen');
      await unmount(t);
    });
  }
}
