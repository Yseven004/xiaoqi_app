import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:gpt_markdown/gpt_markdown.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:pdfrx/pdfrx.dart' show Pdfrx, PdfViewer;
import 'package:xiaoqi_app/models/chat_annotation.dart';
import 'package:xiaoqi_app/pages/task_file_viewer.dart';
import 'package:xiaoqi_app/services/conversation_file_lookup.dart';
import 'package:xiaoqi_app/services/note_editor_visual_artifact.dart';
import 'package:xiaoqi_app/services/task_file_document.dart';
import 'package:xiaoqi_app/services/task_markdown_pdf.dart';
import 'package:xiaoqi_app/widgets/agent_reply_markdown.dart';
import 'package:xiaoqi_app/widgets/chat_annotation_controls.dart';
import 'package:xiaoqi_app/widgets/task_artifact_links.dart';
import 'package:xiaoqi_app/widgets/task_html_view.dart';
import 'package:xiaoqi_app/widgets/conversation_note_visual.dart';
import 'package:xiaoqi_app/widgets/reply_table.dart';

const _file = {
  'name': '清单.md',
  'id': 'first',
  'task_id': 'task',
  'media_type': 'text/markdown',
};
const _source = '# 行前清单\n\n- 背包\n- 地图';
const _link = '前往 [行前清单](pi-artifact:first) 查看。';

Uint8List _archive(Map<String, String> data) {
  final zip = Archive();
  data.forEach(
    (path, value) => zip.addFile(ArchiveFile.bytes(path, utf8.encode(value))),
  );
  return Uint8List.fromList(ZipEncoder().encode(zip));
}

Widget _viewer({
  SaveTaskFile? save,
  ApplyFileComments? apply,
  Future<Uint8List> Function()? load,
  TaskFile file = _file,
}) => MaterialApp(
  home: Builder(
    builder: (context) => Scaffold(
      body: TextButton(
        onPressed: () => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => TaskFileViewer(
              file: file,
              fileRef: 'file_same_turn',
              messageId: 'reply',
              load: load ?? () async => utf8.encode(_source),
              save: save ?? (name, bytes, hash) async => true,
              isCurrent: () => true,
              annotations: const [],
              applyComments: apply ?? (old, comments) async {},
              guard: (child) => child,
            ),
          ),
        ),
        child: const Text('打开文件'),
      ),
    ),
  ),
);

Future<void> _open(WidgetTester tester, Widget widget) async {
  await tester.pumpWidget(widget);
  await tester.tap(find.text('打开文件'));
  await tester.pumpAndSettle();
}

Future<void> _menu(WidgetTester tester, String action) async {
  await tester.tap(find.byTooltip('文件操作'));
  await tester.pumpAndSettle();
  await tester.tap(find.text(action));
  await tester.pumpAndSettle();
}

void main() {
  const icon =
      '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 128 128" role="img" aria-label="书摘"><rect width="120" height="120" fill="blue"/><text x="20" y="35">?</text></svg>';
  for (final mime in ['text/plain', 'image/svg+xml']) {
    testWidgets('历史和新 SVG 默认看图，能切换代码 $mime', (tester) async {
      await _open(
        tester,
        _viewer(
          file: {..._file, 'name': 'icon.SVG', 'media_type': mime},
          load: () async => utf8.encode(icon),
        ),
      );
      expect(
        find.byWidgetPredicate(
          (w) => w is SvgPicture && w.semanticsLabel == 'icon.SVG',
        ),
        findsOneWidget,
      );
      expect(find.byType(SvgPicture), findsWidgets);
      await _menu(tester, '查看代码');
      await _menu(tester, '返回预览');
      expect(
        find.byWidgetPredicate(
          (w) => w is SvgPicture && w.semanticsLabel == 'icon.SVG',
        ),
        findsOneWidget,
      );
    });
  }
  test('有固定画布尺寸的历史图标可预览，注释和下载原件不变', () {
    const original =
        '<?xml version="1.0"?>\n'
        '<svg width="512px" height="512"><!-- 文字 -->'
        '<text x="56" y="80">?</text></svg>';
    final doc = TaskDocument.read((
      ext: 'svg',
      type: 'text/plain',
      bytes: utf8.encode(original),
    ));
    expect(doc.source, original);
    expect(doc.svg, contains('viewBox="0 0 512 512"'));
    expect(doc.svg, contains('>?</text>'));
  });

  test('不渲染主动内容、外部引用、伪装和源码', () {
    expect(taskRasterImage({'media_type': 'image/png'}), isTrue);
    expect(taskRasterImage({'media_type': 'image/svg+xml'}), isFalse);
    expect(
      taskRasterImage({'name': 'icon.SVG', 'media_type': 'image/png'}),
      isFalse,
    );
    expect(taskSvgWork({'name': 'icon.svg', 'role': 'source'}), isFalse);
    for (final item in [
      '<script/>',
      '<image href="https://example.com"/>',
      '<path onclick="go()"/>',
      '<use href="#x"/>',
    ]) {
      final source = icon.replaceFirst('<rect', '$item<rect');
      final doc = TaskDocument.read((
        ext: 'svg',
        type: 'text/plain',
        bytes: utf8.encode(source),
      ));
      expect(doc.svg, isNull);
      expect(doc.source, source);
    }
  });
  const html = '<!DOCTYPE html><html><body>竖版关系图</body></html>';
  const chart = {
    'schemaVersion': 1,
    'title': '关系图',
    'summary': '亲属关系摘要',
    'interactiveHtml': html,
  };
  testWidgets('改名的可视化 JSON 打开交互内容，下载和查看原文保留原始文件', (tester) async {
    const file = {
      'name': 'visualization-portrait.json',
      'media_type': 'application/json',
    };
    expect(isChatVisualization(file), isTrue);
    final source = jsonEncode(chart);
    final bytes = utf8.encode(source);
    Uint8List? saved;
    await _open(
      tester,
      _viewer(
        file: file,
        load: () async => bytes,
        save: (name, data, hash) async {
          saved = data;
          return true;
        },
      ),
    );
    final view = tester.widget<TaskHtmlView>(find.byType(TaskHtmlView));
    expect(view.source, html);
    expect(view.interactive, isTrue);
    expect(find.text(source), findsNothing);
    await _menu(tester, '查看代码');
    expect(find.text(source), findsOneWidget);
    await _menu(tester, '返回预览');
    await _menu(tester, '下载原文件');
    expect(saved, same(bytes));
  });

  testWidgets('普通 JSON、源码与不支持的版本不执行 HTML', (tester) async {
    for (final payload in [
      {'interactiveHtml': html},
      {...chart, 'schemaVersion': 2},
      chart,
    ]) {
      final source = jsonEncode(payload);
      await _open(
        tester,
        _viewer(
          file: {
            'name': 'data.json',
            if (identical(payload, chart)) 'role': 'source',
          },
          load: () async => utf8.encode(source),
        ),
      );
      expect(find.byType(TaskHtmlView), findsNothing);
      expect(find.text(source), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('其他名字的静态可视化按内容预览，拒绝未校验的 SVG', (tester) async {
    String encode(String svg) =>
        jsonEncode({...chart, 'interactiveHtml': null, 'previewSvg': svg});
    final source = encode(
      '<svg viewBox="0 0 16 16"><rect width="16" height="16"/></svg>',
    );
    await _open(
      tester,
      _viewer(
        file: const {'name': 'view.JSON'},
        load: () async => utf8.encode(source),
      ),
    );
    expect(find.byType(TaskVisualizationView), findsOneWidget);
    expect(find.text(source), findsNothing);
    expect(
      NoteVisualArtifact.tryPreview(
        utf8.encode(encode('<svg viewBox="0 0 16 16"><script/></svg>')),
      ),
      isNull,
    );
  });

  test('缩略图及详情共用同版本，账号切换、超额和失败不复用旧下载', () async {
    final a = utf8.encode('abc');
    final b = utf8.encode('xyz');
    final hash = verifiedTaskFileHash(a, null);
    final other = verifiedTaskFileHash(b, null);
    final cache = TaskPreviewCache(maxBytes: 3);
    final first = Completer<Uint8List>();
    var calls = 0;
    Future<Uint8List> fetch() async {
      calls++;
      return a;
    }

    final thumbnail = cache.load('t', 'id', hash, () => first.future);
    final viewer = cache.load('t', 'id', hash, fetch);
    expect(identical(viewer, thumbnail), isTrue);
    first.complete(a);
    await viewer;
    expect(await cache.load('t', 'id', hash, fetch), same(a));
    expect(calls, 0);
    await expectLater(
      cache.load('t', 'id', other, fetch),
      throwsFormatException,
    );
    expect(await cache.load('t', 'id', other, () async => b), same(b));
    await cache.load('t', 'id', hash, fetch);
    expect(calls, 2);
    await cache.load('another', 'id', hash, fetch);
    expect(calls, 3);
    cache.clear();
    final slow = Completer<Uint8List>();
    final old = cache.load('t', 'id', hash, () => slow.future);
    cache.clear();
    slow.complete(a);
    await old;
    await cache.load('t', 'id', hash, fetch);
    expect(calls, 4);
    await cache.load('t', 'id', null, fetch);
    await cache.load('t', 'id', null, fetch);
    expect(calls, 6);
  });

  testWidgets('等待可见，网页重开与源码切换不再次下载，原件不包含恢复按钮', (tester) async {
    final bytes = Completer<Uint8List>();
    var reads = 0;
    const source = '<dialog open>今日安排</dialog>';
    Uint8List? saved;
    await _open(
      tester,
      _viewer(
        file: const {'name': '问卷.html', 'media_type': 'text/html'},
        load: () {
          reads++;
          return bytes.future;
        },
        save: (_, data, _) async {
          saved = data;
          return true;
        },
      ),
    );
    expect(find.text('正在打开文件…'), findsOneWidget);
    bytes.complete(utf8.encode(source));
    await tester.pumpAndSettle();
    await _menu(tester, '重新加载');
    await _menu(tester, '查看代码');
    expect(find.text(source), findsOneWidget);
    await _menu(tester, '返回预览');
    await _menu(tester, '下载原文件');
    expect(utf8.decode(saved!), source);
    expect(reads, 1);
    expect(
      sandboxedTaskHtml('x', source, recoverEmpty: true),
      contains('重新打开网页'),
    );
    expect(
      sandboxedTaskHtml('x', source, interactive: false, recoverEmpty: true),
      isNot(contains('重新打开网页')),
    );
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets(
    'PDF tap marks the page before typing and keyboard does not refit the page',
    (tester) async {
      final oldCache = Pdfrx.cacheDirectoryPath;
      Pdfrx.cacheDirectoryPath = Directory.systemTemp.path;
      addTearDown(() => Pdfrx.cacheDirectoryPath = oldCache);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(420, 740);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetViewInsets);
      final file = pw.Document()
        ..addPage(pw.Page(build: (_) => pw.Text('First principles')));
      final bytes = (await tester.runAsync(file.save))!;
      List<ChatAnnotation>? sent;
      await _open(
        tester,
        _viewer(
          file: const {'name': '课堂笔记.pdf', 'media_type': 'application/pdf'},
          load: () async => bytes,
          apply: (_, items) async => sent = items,
        ),
      );
      final viewer = find.byType(PdfViewer);
      final controller = tester.widget<PdfViewer>(viewer).controller!;
      for (var n = 0; n < 150 && find.text('1 / 1').evaluate().isEmpty; n++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 12)),
        );
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(controller.isReady, isTrue);
      expect(find.text('1 / 1'), findsOneWidget);
      await tester.pumpAndSettle();
      final rect = tester.getRect(viewer);
      final zoom = controller.currentZoom;
      await _menu(tester, '注释');
      expect(
        tester.getRect(viewer),
        rect,
        reason: 'entering annotation must not resize the PDF',
      );
      final tap = rect.center + const Offset(48, 0);
      await tester.tapAt(tap);
      await tester.pump();
      final pin = find.byType(ChatAnnotationPin);
      final field = find.byType(ChatAnnotationInput);
      expect(pin, findsOneWidget);
      expect(field, findsOneWidget);
      expect(tester.testTextInput.isVisible, isFalse);
      expect(
        tester.getTopLeft(pin) + ChatAnnotationPin.textAnchor,
        within(distance: .6, from: tap),
      );
      await tester.tap(find.byType(EditableText));
      await tester.pump();
      await tester.enterText(find.byType(EditableText), '换个例子');
      for (final inset in [120.0, 320.0, 230.0, 0.0]) {
        tester.view.viewInsets = FakeViewPadding(bottom: inset);
        await tester.pump();
        await tester.pump();
        expect(tester.getRect(viewer), rect);
        expect(controller.currentZoom, closeTo(zoom, .001));
        expect(
          tester.getTopLeft(pin) + ChatAnnotationPin.textAnchor,
          within(distance: .6, from: tap),
        );
        expect(tester.getBottomLeft(field).dy, lessThanOrEqualTo(740 - inset));
        expect(tester.getRect(field).contains(tap), isFalse);
        expect(find.text('换个例子'), findsOneWidget);
      }
      await tester.tap(find.byTooltip('加入待发送注释'));
      await tester.pumpAndSettle();
      expect(pin, findsOneWidget);
      expect(field, findsNothing);
      expect(
        tester.getTopLeft(pin) + ChatAnnotationPin.textAnchor,
        within(distance: .6, from: tap),
      );
      await tester.tap(pin);
      await tester.pumpAndSettle();
      expect(find.text('换个例子'), findsOneWidget);
      expect(tester.testTextInput.isVisible, isFalse);
      await tester.enterText(find.byType(EditableText), '换成生活中的例子');
      await tester.tap(find.byTooltip('加入待发送注释'));
      await tester.pumpAndSettle();
      expect(pin, findsOneWidget);
      await tester.tapAt(tap + const Offset(-64, 128));
      await tester.pumpAndSettle();
      expect(pin, findsNWidgets(2));
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(field, findsNothing);
      expect(pin, findsOneWidget);
      await tester.tap(find.text('完成'));
      await tester.pumpAndSettle();
      expect(sent!.single.comment, '换成生活中的例子');
      expect(sent!.single.fileLocation, '第 1 页');
      expect(sent!.single.sourceHash, verifiedTaskFileHash(bytes, null));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('点另一处或直接完成时只保留写过的文件注释', (tester) async {
    List<ChatAnnotation>? saved;
    await _open(tester, _viewer(apply: (_, items) async => saved = items));
    await _menu(tester, '注释');
    final first = tester.getCenter(find.text('行前清单', findRichText: true));
    final second = tester.getCenter(find.text('地图', findRichText: true));
    await tester.tapAt(second);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(EditableText), '离线地图');
    await tester.tapAt(first);
    await tester.pumpAndSettle();
    expect(find.byType(ChatAnnotationPin), findsNWidgets(2));
    expect(find.byType(ChatAnnotationInput), findsOneWidget);
    expect(tester.testTextInput.isVisible, isFalse);
    expect(saved, isNull);
    await tester.enterText(find.byType(EditableText), '加上日期');
    await tester.tap(find.text('完成'));
    await tester.pumpAndSettle();
    expect(find.text('打开文件'), findsOneWidget);
    expect(saved!.map((item) => item.comment), ['离线地图', '加上日期']);
    expect(saved!.first.y, greaterThan(saved!.last.y));
  });

  test('only design presentations with an embedded cover get a preview', () {
    const file = {'name': '计划.pptx', 'size': 3500};
    expect(showPresentationCover(file, '做份汇报 PPT'), isFalse);
    expect(showPresentationCover(file, '预览封面设计'), isTrue);
    expect(showPresentationCover(file, '预览封面设计，只要文件'), isFalse);
    expect(
      showPresentationCover({...file, 'size': 9000000}, '预览封面设计'),
      isFalse,
    );
    expect(
      presentationThumbnail(
        _archive({
          'ppt/presentation.xml': '<ppt/>',
          'ppt/media/image1.png': 'random',
        }),
      ),
      isNull,
    );
    expect(
      presentationThumbnail(
        _archive({
          'ppt/presentation.xml': '<ppt/>',
          'docProps/thumbnail.jpeg': 'cover',
        }),
      ),
      utf8.encode('cover'),
    );
  });
  test(
    'links bind only a unique file from this answer and ignore examples',
    () {
      final second = {..._file, 'id': 'second'};
      final files = [_file, second];
      expect(linkedTaskFile(files, 'pi-artifact:second'), same(second));
      expect(linkedTaskFile(files, 'sandbox:/mnt/data/清单.md'), isNull);
      expect(linkedTaskFile(files, 'https://example.org/清单.md'), isNull);
      expect(linkedTaskFile(files, 'pi-artifact:../../first'), isNull);
      expect(
        linkedTaskFile([
          {..._file, 'internal': true},
        ], 'pi-artifact:first'),
        isNull,
      );
      expect(inlineTaskFiles(_link, files), {_file});
      expect(inlineTaskFiles('~~~\n$_link\n~~~', files), isEmpty);
      expect(taskFileTitle(_file), '清单');
    },
  );

  testWidgets(
    'same-message Markdown references open as a single inline label',
    (tester) async {
      TaskFile? selected;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TaskArtifactLinks(
              files: const [_file],
              onOpen: (value) => selected = value,
              child: GptMarkdown(
                _link,
                inlineLinkBuilder: (link) =>
                    agentSourceSpan(link, const [], const []),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(TaskFileLink), findsOneWidget);
      await tester.tap(find.byType(TaskFileLink));
      expect(selected, same(_file));
    },
  );

  testWidgets('table links in a reply keep the same target in full screen', (
    tester,
  ) async {
    TaskFile? selected;
    String? opened;
    const text =
        '|文件|来源|\n|---|---|\n|[行前清单](pi-artifact:first)|[查看地图](https://example.org/map)|';
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TaskArtifactLinks(
            files: const [_file],
            onOpen: (value) => selected = value,
            child: GptMarkdown(
              text,
              tableBuilder: buildReplyTable,
              onLinkTap: (url, _) => opened = url,
              inlineLinkBuilder: (link) =>
                  agentSourceSpan(link, const [], const []),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(inlineTaskFiles(text, const [_file]), {_file});
    for (var i = 0; i < 2; i++) {
      if (i > 0) {
        selected = null;
        opened = null;
        await tester.tap(find.byTooltip('放大表格'));
        await tester.pumpAndSettle();
      }
      expect(find.byType(TaskFileLink), findsOneWidget);
      await tester.tap(find.byType(TaskFileLink));
      expect(selected, same(_file));
      final target = find.text('查看地图', findRichText: true);
      await tester.tapAt(tester.getTopLeft(target) + const Offset(8, 12));
      await tester.pumpAndSettle();
      expect(opened, 'https://example.org/map');
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets(
    'HTML fallback keeps source, fullscreen, annotation and original actions',
    (tester) async {
      const source = '<h1>山谷</h1><p>路线一</p><script>hidden()</script>';
      Uint8List? downloaded;
      await _open(
        tester,
        _viewer(
          file: const {'name': '地图.html', 'media_type': 'text/html'},
          load: () async => utf8.encode(source),
          save: (name, bytes, hash) async {
            downloaded = bytes;
            return true;
          },
        ),
      );
      expect(find.textContaining('本设备仅支持静态文字预览'), findsOneWidget);
      expect(find.textContaining('hidden()'), findsNothing);
      await tester.tap(find.byTooltip('文件操作'));
      await tester.pumpAndSettle();
      for (final label in ['全屏', '注释', '查看代码', '复制代码', '下载原文件']) {
        expect(find.text(label), findsOneWidget);
      }
      await tester.tap(find.text('全屏'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('退出全屏'));
      await tester.pumpAndSettle();
      await _menu(tester, '查看代码');
      expect(find.text(source), findsOneWidget);
      await _menu(tester, '下载原文件');
      expect(utf8.decode(downloaded!), source);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  test('version checks prevent substituting stale or empty files', () {
    final bytes = utf8.encode(_source);
    final hash = verifiedTaskFileHash(bytes, null);
    expect(verifiedTaskFileHash(bytes, hash), hash);
    expect(
      () => verifiedTaskFileHash(utf8.encode('另一版'), hash),
      throwsFormatException,
    );
    expect(
      () => verifiedTaskFileHash(Uint8List(0), null),
      throwsFormatException,
    );
    expect(
      ConversationFile.resultId('a', 'm', 't', 'f'),
      isNot(ConversationFile.resultId('b', 'm', 't', 'f')),
    );
  });

  test(
    'CSV respects escaped delimiters, multiline values and real positions',
    () {
      final doc = TaskDocument.read((
        ext: 'csv',
        type: '',
        bytes: utf8.encode('日期,"A,B",,价格\r\n1,"两\n行",,20'),
      ));
      expect(doc.parts.map((p) => p.anchor), [
        'A1',
        'B1',
        'D1',
        'A2',
        'B2',
        'D2',
      ]);
      expect(doc.parts[1].text, 'A,B');
      expect(doc.parts[4].text, '两\n行');
      final sheet = TaskSheet.group(doc.parts).single;
      expect(sheet.rows.first, ['', 'A', 'B', 'D']);
      expect(sheet.anchor(2, 3), 'D2');
    },
  );

  test('spreadsheet anchors use worksheet relationship and cell reference', () {
    final bytes = _archive({
      'xl/workbook.xml':
          '<workbook xmlns:r="r"><sheets><sheet name="预算" r:id="s"/></sheets></workbook>',
      'xl/_rels/workbook.xml.rels':
          '<Relationships><Relationship Id="s" Target="worksheets/sheet8.xml"/></Relationships>',
      'xl/worksheets/sheet8.xml':
          '<worksheet><row><c r="B7" t="s"><v>0</v></c><c r="AC8"><f>1+1</f><v>2</v></c></row></worksheet>',
      'xl/sharedStrings.xml': '<sst><si><t>单价</t></si></sst>',
    });
    final doc = TaskDocument.read((ext: 'xlsx', type: '', bytes: bytes));
    expect(doc.parts, [
      (anchor: '预算!B7', text: '单价'),
      (anchor: '预算!AC8', text: '2'),
    ]);
    expect(doc.notice, contains('原值'));
    final unsafe = TaskDocument.read((
      ext: 'xlsx',
      type: '',
      bytes: _archive({'../external.xml': 'invalid'}),
    ));
    expect(unsafe.parts, isEmpty);
    expect(unsafe.notice, contains('下载原件'));
  });

  test('slide text follows the declared slide order instead of sorting names', () {
    final bytes = _archive({
      'ppt/presentation.xml':
          '<presentation xmlns:r="r"><sldId r:id="b"/><sldId r:id="a"/></presentation>',
      'ppt/_rels/presentation.xml.rels':
          '<Relationships><Relationship Id="a" Target="slides/slide1.xml"/><Relationship Id="b" Target="slides/slide2.xml"/></Relationships>',
      'ppt/slides/slide2.xml': '<slide><p><t>第一张</t></p></slide>',
      'ppt/slides/slide1.xml': '<slide><p><t>第二张</t></p></slide>',
    });
    final doc = TaskDocument.read((ext: 'pptx', type: '', bytes: bytes));
    expect(doc.parts.map((value) => value.text), ['第一张', '第二张']);
    expect(doc.notice, contains('仅预览文字'));
  });

  test(
    'HTML does not inherit host origin, native bridge or network access',
    () {
      const source = '<h1>路线</h1><script>secret()</script><p>山谷</p>';
      final page = sandboxedTaskHtml('作品"', source);
      expect(page, contains("connect-src 'none'"));
      expect(page, contains('sandbox="allow-scripts"'));
      expect(page, isNot(contains('allow-same-origin')));
      expect(page, isNot(contains('<script>')));
      final thumbnail = sandboxedTaskHtml('作品', source, interactive: false);
      expect(thumbnail, contains("script-src 'none'"));
      expect(
        TaskDocument.htmlSummary(source).last.text,
        isNot(contains('secret')),
      );
      expect(taskMarkdownImage('file:///private/file.png'), isNull);
      expect(taskMarkdownImage('https://example.org/logo.png'), isNull);
    },
  );

  test(
    'Markdown PDF retains the final table row, Chinese text and links',
    () async {
      final goods = List.generate(65, (index) => '|背包|$index|\n').join();
      final source =
          '# 装备\n\n|物品|数量|\n|---|---|\n$goods'
          '\n[查看地图](https://example.org/map)\n\n![示例](https://example.org/a.png)';
      final rows = taskMarkdownRows(source);
      expect(rows.first.heading, 1);
      expect(rows[1].tableHeader, isTrue);
      expect(
        rows.where((row) => row.cells.length == 2).last.cells.last.single.text,
        '64',
      );
      expect(
        rows
            .expand((r) => r.cells)
            .expand((c) => c)
            .any((r) => r.url?.path == '/map'),
        isTrue,
      );
      final font = ByteData.sublistView(
        await File('assets/fonts/LXGWWenKai-Regular.ttf').readAsBytes(),
      );
      final bytes = await taskMarkdownPdf((
        source: source,
        title: '出行',
        font: font,
      ));
      expect(ascii.decode(bytes.take(5).toList()), '%PDF-');
      final pdf = latin1.decode(bytes);
      expect(RegExp(r'/Type\s*/Page\b').allMatches(pdf).length, greaterThan(1));
      expect(pdf.contains('/URI(https://example.org/map)'), isTrue);
    },
  );

  testWidgets(
    'Markdown has a dual save menu and downloads exactly what it opened',
    (tester) async {
      final source = utf8.encode(_source);
      var loads = 0;
      Uint8List? saved;
      await _open(
        tester,
        _viewer(
          load: () async {
            loads++;
            return source;
          },
          save: (name, bytes, hash) async {
            expect(name, '清单.md');
            expect(hash, verifiedTaskFileHash(bytes, null));
            saved = bytes;
            return true;
          },
        ),
      );
      await tester.tap(find.byTooltip('文件操作'));
      await tester.pumpAndSettle();
      expect(find.text('保存为 PDF'), findsOneWidget);
      await tester.tap(find.text('查看原文'));
      await tester.pumpAndSettle();
      expect(find.text(_source), findsOneWidget);
      await _menu(tester, '下载 Markdown 原文件');
      expect(loads, 1);
      expect(saved, same(source));
      expect(find.text('已保存 清单.md'), findsOneWidget);
    },
  );

  testWidgets('a failed load can retry, a failed save cannot claim success', (
    tester,
  ) async {
    var count = 0;
    await _open(
      tester,
      _viewer(
        load: () async {
          if (++count == 1) throw StateError('任务不存在');
          return utf8.encode(_source);
        },
        save: (_, _, _) async => throw const FileSystemException(),
      ),
    );
    expect(find.textContaining('找不到'), findsOneWidget);
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    await _menu(tester, '下载 Markdown 原文件');
    expect(find.textContaining('保存失败'), findsOneWidget);
    expect(find.textContaining('已保存'), findsNothing);
  });

  testWidgets(
    'cell comments keep the physical CSV column through empty fields',
    (tester) async {
      List<ChatAnnotation>? applied;
      await _open(
        tester,
        _viewer(
          file: const {'name': '清单.csv', 'media_type': 'text/csv'},
          load: () async => utf8.encode('日期,,,单价\n周一,,,80'),
          apply: (old, comments) async => applied = comments,
        ),
      );
      expect(find.byType(ReplyTable), findsOneWidget);
      await _menu(tester, '注释');
      await tester.tapAt(tester.getCenter(find.text('80')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(EditableText), '改成 60');
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('加入待发送注释'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('完成'));
      await tester.pumpAndSettle();
      expect(applied!.single.fileLocation, 'D2');
      expect(applied!.single.quote, contains('80'));
    },
  );

  testWidgets('cancelling the native file picker does not mark a file saved', (
    tester,
  ) async {
    await _open(tester, _viewer(save: (_, _, _) async => false));
    await _menu(tester, '下载 Markdown 原文件');
    expect(find.textContaining('已保存'), findsNothing);
    expect(find.textContaining('保存失败'), findsNothing);
  });

  testWidgets(
    'comments survive a failed draft save and only leave on completion',
    (tester) async {
      var attempts = 0;
      List<ChatAnnotation>? applied;
      await _open(
        tester,
        _viewer(
          apply: (old, values) async {
            if (++attempts == 1) throw StateError('failed');
            applied = values;
          },
        ),
      );
      await _menu(tester, '注释');
      await tester.tapAt(
        tester.getCenter(find.text('行前清单', findRichText: true)),
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(EditableText), '增加雨衣');
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('加入待发送注释'));
      await tester.pumpAndSettle();
      expect(find.byType(ChatAnnotationPin), findsOneWidget);
      await tester.tap(find.text('完成'));
      await tester.pumpAndSettle();
      expect(find.textContaining('草稿未保存'), findsOneWidget);
      await tester.tap(find.text('完成'));
      await tester.pumpAndSettle();
      expect(find.text('打开文件'), findsOneWidget);
      final item = ChatAnnotation.fromJson(applied!.single.toJson());
      expect(item.fileRef, 'file_same_turn');
      expect(item.comment, '增加雨衣');
      expect(item.quote, contains('行前清单'));
      expect(item.sourceHash, verifiedTaskFileHash(utf8.encode(_source), null));
      expect(
        chatAnnotationGroupText(item, [item], {}),
        contains('file_same_turn'),
      );
    },
  );
}
