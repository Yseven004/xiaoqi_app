import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_quill/flutter_quill.dart' as quill;
import 'package:flutter_test/flutter_test.dart';
import 'package:xiaoqi_app/features/study_notes/note_paper.dart';
import 'package:xiaoqi_app/services/note_editor_block_ops.dart';
import 'package:xiaoqi_app/widgets/note_editor_canvas.dart';
import 'package:xiaoqi_app/widgets/note_editor_host.dart';
import 'package:xiaoqi_app/widgets/note_editor_selection.dart';

class _TextHost extends Fake implements NoteEditorBlockHost {
  _TextHost(this.onLeaveInput);

  @override
  final VoidCallback onLeaveInput;
  @override
  bool get readOnly => false;
  @override
  ValueChanged<TextPosition>? get onInlineCaret => null;
  @override
  ValueNotifier<NoteMediaCaret?>? get mediaCaret => null;
}

Future<NoteEditorCanvas> _open(
  WidgetTester tester,
  List<Map<String, dynamic>> delta, {
  NotePaper paper = const NotePaper(),
  Size viewport = const Size(360, 680),
}) async {
  final document = quill.Document.fromJson(delta);
  final controller = NoteEditorController(
    document: document,
    selection: const TextSelection.collapsed(offset: 0),
  );
  final focus = FocusNode();
  final titleFocus = FocusNode();
  final title = TextEditingController();
  final scroll = ScrollController();
  final key = GlobalKey<quill.QuillEditorState>();
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = viewport;
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    focus.dispose();
    titleFocus.dispose();
    title.dispose();
    controller.dispose();
    scroll.dispose();
    tester.view.reset();
  });
  await tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: const [quill.FlutterQuillLocalizations.delegate],
      home: Scaffold(
        body: ListenableBuilder(
          listenable: controller,
          builder: (context, _) => NoteEditorCanvas(
            editorKey: key,
            paper: paper,
            controller: controller,
            focusNode: focus,
            pageScrollController: scroll,
            host: _TextHost(focus.unfocus),
            titleController: title,
            titleFocusNode: titleFocus,
            onBlank: focus.unfocus,
            contextMenuBuilder: (_, editor) => NoteEditorSelectionMenu(
              editor: editor,
              controller: controller,
              onCopy: () {},
              onLink: (_) {},
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return tester.widget(find.byType(NoteEditorCanvas));
}

void main() {
  for (final (viewport, count) in [
    (const Size(360, 680), 13),
    (const Size(800, 1280), 26),
  ]) {
    testWidgets('手写标题自动适配时不小于同页一级标题 $viewport', (t) async {
      final canvas = await _open(
        t,
        [
          {'insert': '一级标题'},
          {
            'insert': '\n',
            'attributes': {'header': 1},
          },
        ],
        paper: NotePaper.study(),
        viewport: viewport,
      );
      final h1 = t
          .widget<quill.QuillEditor>(find.byType(quill.QuillEditor))
          .config
          .customStyles!
          .h1!
          .style
          .fontSize!;
      final title = find.byType(TextField);
      final original = t.widget<TextField>(title).style!;
      canvas.titleController.text = '测' * count;
      await t.pumpAndSettle();
      final resized = t.widget<TextField>(title).style!;
      expect(resized.fontFamily, 'MaShanZheng');
      expect(resized.fontSize, greaterThanOrEqualTo(h1));
      expect(resized.fontSize, lessThanOrEqualTo(original.fontSize!));
      expect(canvas.titleController.text, '测' * count);
    });
  }

  testWidgets('含行内附件的待办勾选后，两侧彩色高亮一起变灰，取消后还原', (t) async {
    const ink = {'color': '#ae312e', 'background': '#ffed92'};
    final canvas = await _open(t, [
      {'insert': '前文', 'attributes': ink},
      noteProjectInlineAttachment({
        'insert': {
          'note_attachment':
              '{"kind":"file","relativePath":"a.pdf","name":"a.pdf"}',
        },
      }),
      {'insert': '后文', 'attributes': ink},
      {
        'insert': '\n',
        'attributes': {'list': 'unchecked'},
      },
    ]);
    List<TextStyle> styles() {
      final result = <TextStyle>[];
      for (final rich in t.widgetList<RichText>(find.byType(RichText))) {
        rich.text.visitChildren((span) {
          if (span is TextSpan && (span.text == '前文' || span.text == '后文')) {
            result.add(span.style!);
          }
          return true;
        });
      }
      return result;
    }

    final original = canvas.controller.document.toDelta().toJson();
    final normal = styles();
    expect(normal, hasLength(2));
    expect(find.text('a.pdf'), findsOneWidget);
    final check = find.byKey(const ValueKey('note-checklist-square'));
    await t.tap(check);
    await t.pumpAndSettle();
    final checked = styles();
    expect(checked, hasLength(2));
    for (final style in checked) {
      expect(style.color, noteEditorMuted);
      expect(style.backgroundColor, noteEditorBlockFill);
      expect(style.decoration!.contains(TextDecoration.lineThrough), isTrue);
    }
    await t.pump(const Duration(milliseconds: 350));
    await t.tap(check);
    await t.pumpAndSettle();
    expect(styles(), normal);
    expect(canvas.controller.document.toDelta().toJson(), original);
  });

  testWidgets('长引用折行保持对齐，点击首字可定位，手动缩进另计', (t) async {
    final text = '这一行引用很长，需要在屏幕边缘自动换行。' * 3;
    final canvas = await _open(t, [
      {'insert': '前文\n$text'},
      {
        'insert': '\n',
        'attributes': {'blockquote': true},
      },
      {'insert': '缩进'},
      {
        'insert': '\n',
        'attributes': {'blockquote': true, 'indent': 1},
      },
      {'insert': '后文\n'},
    ]);
    final render = canvas
        .editorKey!
        .currentState!
        .editableTextKey
        .currentState!
        .renderEditor;
    Rect caret(int i) => render.getLocalRectForCaret(TextPosition(offset: i));
    final indented = 3 + text.length + 1;
    final first = caret(3);
    final next = Iterable<int>.generate(
      text.length,
      (i) => i + 3,
    ).firstWhere((i) => caret(i).top > first.top + 1);
    expect(caret(next).left, closeTo(first.left, .1));
    expect(first.left - caret(0).left, closeTo(7.5, .1));
    expect(caret(indented).left - first.left, closeTo(16, .1));
    expect(caret(indented + 3).left, closeTo(caret(0).left, .1));
    for (final i in [next, 3]) {
      await t.tapAt(render.localToGlobal(caret(i).center));
      await t.pump(const Duration(milliseconds: 350));
      expect(canvas.controller.selection.extentOffset, i);
    }
  });

  testWidgets('引用行首退格只清除当前行的引用，键盘首行和输入法换行删除都保留文字', (t) async {
    final canvas = await _open(t, [
      {'insert': 'one'},
      {
        'insert': '\n',
        'attributes': {'blockquote': true},
      },
      {'insert': 'two'},
      {
        'insert': '\n',
        'attributes': {'blockquote': true},
      },
    ]);
    final c = canvas.controller;
    bool quoted(int i) => c.document
        .querySegmentLeafNode(i)
        .line!
        .style
        .containsKey('blockquote');
    canvas.focusNode.requestFocus();
    await t.pumpAndSettle();
    await t.sendKeyEvent(LogicalKeyboardKey.backspace);
    await t.pumpAndSettle();
    expect(quoted(0), isFalse);
    expect(quoted(4), isTrue);
    c.updateSelection(
      const TextSelection.collapsed(offset: 4),
      quill.ChangeSource.local,
    );
    c.replaceText(3, 1, '', const TextSelection.collapsed(offset: 3));
    await t.pumpAndSettle();
    expect(quoted(4), isFalse);
    expect(c.selection.extentOffset, 4);
    expect(c.document.toPlainText(), 'one\ntwo\n');
  });

  testWidgets('勾选彩色高亮待办只改变显示，后续行和光标不位移', (t) async {
    final canvas = await _open(t, [
      {'insert': 'first'},
      {
        'insert': '\n',
        'attributes': {'list': 'unchecked'},
      },
      {
        'insert': 'item',
        'attributes': {'color': '#ae312e', 'background': '#ffed92'},
      },
      {
        'insert': '\n',
        'attributes': {'list': 'unchecked'},
      },
      {'insert': 'last'},
      {
        'insert': '\n',
        'attributes': {'list': 'unchecked'},
      },
      {'insert': 'quote'},
      {
        'insert': '\n',
        'attributes': {'blockquote': true},
      },
      {'insert': 'body\n'},
    ]);
    final render = canvas
        .editorKey!
        .currentState!
        .editableTextKey
        .currentState!
        .renderEditor;
    Rect caret(int i) => render.getLocalRectForCaret(TextPosition(offset: i));
    final checks = find.byKey(const ValueKey('note-checklist-square'));
    final initial = [
      for (final i in [0, 6, 11, 16, 22]) caret(i),
    ];
    final ink = canvas.controller.document.collectStyle(6, 4).toJson();
    final config = t
        .widget<quill.QuillEditor>(find.byType(quill.QuillEditor))
        .config;
    expect(config.paintCursorAboveText, isTrue);
    expect(
      config.customStyles!.quote!.decoration!.border!.dimensions.horizontal,
      lessThan(2),
    );
    for (final i in [7, 17]) {
      await t.tapAt(render.localToGlobal(caret(i).center));
      await t.pump(const Duration(milliseconds: 350));
      expect(canvas.controller.selection.extentOffset, i);
    }
    await t.tap(checks.at(1));
    await t.pumpAndSettle();
    await t.pump(const Duration(milliseconds: 350));
    final text =
        t.widget<RichText>(find.text('item', findRichText: true)).text
            as TextSpan;
    final completed = text.children!.first.style!;
    expect(completed.color, noteEditorMuted);
    expect(completed.backgroundColor, noteEditorBlockFill);
    expect(completed.decoration!.contains(TextDecoration.lineThrough), isTrue);
    expect([
      for (final i in [0, 6, 11, 16, 22]) caret(i),
    ], initial);
    await t.tap(checks.at(1));
    await t.pumpAndSettle();
    await t.pump(const Duration(milliseconds: 350));
    expect(canvas.controller.document.collectStyle(6, 4).toJson(), ink);
  });

  testWidgets('正文与标题换行无额外间距，已有输入时点行尾远空白退焦', (t) async {
    final canvas = await _open(t, [
      {'insert': 'one\ntwo\ntitle'},
      {
        'insert': '\n',
        'attributes': {'header': 1},
      },
      {'insert': 'end\n'},
    ]);
    final render = canvas
        .editorKey!
        .currentState!
        .editableTextKey
        .currentState!
        .renderEditor;
    Rect caret(int i) => render.getLocalRectForCaret(TextPosition(offset: i));
    expect(
      caret(8).top - caret(4).top,
      closeTo(caret(4).top - caret(0).top, 1),
    );
    await t.tapAt(render.localToGlobal(caret(1).center));
    await t.pumpAndSettle();
    expect(canvas.focusNode.hasFocus, isTrue);
    await t.tapAt(render.localToGlobal(Offset(260, caret(1).center.dy)));
    await t.pumpAndSettle();
    await t.pump(const Duration(milliseconds: 350));
    expect(canvas.focusNode.hasFocus, isFalse);
    expect(canvas.controller.document.toPlainText(), 'one\ntwo\ntitle\nend\n');
  });

  testWidgets('长按后不松手直接下拉，首个选字保持不动，取消手势停止滚动', (t) async {
    final canvas = await _open(t, [
      {'insert': '一二三四五六七八九十\n' * 60},
    ]);
    final origin =
        t.getTopLeft(find.byType(quill.QuillEditor)) + const Offset(70, 11);
    final drag = await t.startGesture(origin);
    await t.pump(const Duration(milliseconds: 620));
    final start = canvas.controller.selection.start;
    await drag.moveTo(const Offset(120, 676));
    for (var i = 0; i < 8; ++i) {
      await t.pump(const Duration(milliseconds: 32));
    }
    final before = canvas.pageScrollController.offset;
    final end = canvas.controller.selection.end;
    for (var i = 0; i < 14; ++i) {
      await t.pump(const Duration(milliseconds: 32));
    }
    expect(canvas.controller.selection.start, start);
    expect(canvas.pageScrollController.offset, greaterThan(before + 24));
    expect(canvas.controller.selection.end, greaterThan(end));
    await drag.cancel();
    await t.pumpAndSettle();
    final stopped = canvas.pageScrollController.offset;
    await t.pump(const Duration(milliseconds: 400));
    expect(canvas.pageScrollController.offset, stopped);
  });

  testWidgets('键盘打开时长按保持输入，向下拖到边缘后停留仍持续选字', (t) async {
    final canvas = await _open(t, [
      {'insert': '一二三四五六七八九十\n' * 60},
    ]);
    final origin =
        t.getTopLeft(find.byType(quill.QuillEditor)) + const Offset(70, 11);
    await t.tapAt(origin);
    await t.pump();
    t.view.viewInsets = const FakeViewPadding(bottom: 230);
    await t.pumpAndSettle();
    await t.pump(const Duration(milliseconds: 350));
    await t.longPressAt(origin);
    await t.pumpAndSettle();
    expect(canvas.focusNode.hasPrimaryFocus, isTrue);
    expect(
      (canvas.controller as NoteEditorController).selectionWithoutIme,
      isFalse,
    );
    expect(find.text('链接'), findsOneWidget);
    expect(find.text('评论'), findsNothing);
    final handle = find.byKey(
      const ValueKey(('note-editor-handle', TextSelectionHandleType.right)),
    );
    final drag = await t.startGesture(
      t.getTopLeft(handle) + const Offset(27, 6),
    );
    await drag.moveBy(const Offset(0, 35));
    await t.pump();
    await drag.moveTo(const Offset(110, 448));
    for (var i = 0; i < 8; ++i) {
      await t.pump(const Duration(milliseconds: 32));
    }
    final first = canvas.controller.selection.end;
    final before = canvas.pageScrollController.offset;
    expect(first, greaterThan(100), reason: '拖动应先选中视口底部文字');
    for (var i = 0; i < 14; ++i) {
      await t.pump(const Duration(milliseconds: 32));
    }
    expect(canvas.pageScrollController.offset, greaterThan(before + 24));
    expect(canvas.controller.selection.end, greaterThan(first));
    await drag.up();
    await t.pumpAndSettle();
    final stopped = canvas.pageScrollController.offset;
    await t.pump(const Duration(milliseconds: 400));
    expect(canvas.pageScrollController.offset, stopped);
  });
}
