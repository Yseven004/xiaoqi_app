import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gpt_markdown/gpt_markdown.dart';
import 'package:xiaoqi_app/features/ai_study_annotation/domain/ai_chat_web_source.dart';
import 'package:xiaoqi_app/features/ai_study_annotation/domain/ai_chat_process.dart';
import 'package:xiaoqi_app/widgets/reply_stream.dart';
import 'package:xiaoqi_app/widgets/reply_table.dart';
import 'package:xiaoqi_app/widgets/reply_photo_stack.dart';

void main() {
  test(
    'resuming preserves deliberate repetitions and accepts full snapshots',
    () {
      expect(mergeChatAssistantContinuation('我想看', '看这张图'), '我想看看这张图');
      expect(mergeChatAssistantContinuation('第一段\n', '\n第二段'), '第一段\n\n第二段');
      expect(mergeChatAssistantContinuation('好😀', '😀结束'), '好😀😀结束');
      expect(mergeChatAssistantContinuation('第一段', '第一段，接下来'), '第一段，接下来');
      expect(mergeChatAssistantContinuation('读到第三章', '第三章，接着读'), '读到第三章，接着读');
    },
  );
  test(
    'message offsets reject duplicate, overlapping and out-of-order deltas',
    () {
      final deltas = ReplyDeltas();
      String send(String text, int offset, [String id = 'a']) =>
          deltas.accept(text, message: id, offset: offset, length: text.length);
      expect(send('😀', 2), '');
      expect(send('新文', 0), '新文😀');
      expect(send('文😀', 1), '');
      expect(send('😀字', 2), '字');
      expect(send('新文', 0, 'b'), '新文');
      deltas.clear();
      expect(send('新文', 0), '新文');
    },
  );

  test('graphemes are complete, links and unfinished table rows wait', () {
    const raw = 'a👩🏽‍💻bcd';
    expect(nextReplyFrame('', raw), 'a👩🏽‍💻');
    expect(streamingMarkdown('前[正文](https://example.com/a(b)'), '前');
    expect(
      streamingMarkdown('前[正文](https://example.com/a(b))'),
      '前[正文](https://example.com/a(b))',
    );
    expect(streamingMarkdown('看 `[片段`'), '看 `[片段`');
    const head = '| 天 | 计划 |\r\n|---|---|\r\n';
    expect(streamingMarkdown('${head}| 周一 | A'), head);
    expect(streamingMarkdown('${head}| 周一 | A |\n'), '${head}| 周一 | A |\n');
    expect(streamingMarkdown('A | B\n--- | ---\n1'), 'A | B\n--- | ---\n');
    expect(streamingMarkdown('```dart\n| a | [x'), '```dart\n| a | [x');
  });

  test(
    'reading a URL keeps the previously discovered icon and source order',
    () {
      const s = AiChatWebSource(
        title: 'a',
        url: 'https://example.org/',
        siteIcon: '/icon.png',
      );
      final items = AiChatWebSource.snapshot(
        [s],
        [
          {'url': 'https://example.org/new'},
          {'url': s.url, 'site_icon': ''},
        ],
      );
      expect(items.first.siteIcon, isEmpty);
      expect(items.last.siteIcon, s.siteIcon);
    },
  );

  testWidgets('wide table keeps header, copies complete rows and can expand', (
    tester,
  ) async {
    const header = '| 日期 | 阅读任务 | 备注 | 时长 | 地址 |\n|---|---|---|---|---|\n';
    final text =
        header +
        List.generate(
          21,
          (i) => '| 第$i天 | a\\|b | | `x|y` | 长地址说明 |',
        ).join('\n');
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') copied = call.arguments['text'];
        return null;
      },
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: SizedBox(
              width: 292,
              child: GptMarkdown(
                text,
                tableBuilder: buildReplyTable,
                animation: GptMarkdownAnimation.none,
                blockAnimation: GptMarkdownBlockAnimation.none,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('日期'), findsOneWidget);
    expect(find.text('第20天'), findsNothing);
    final x = tester.getTopLeft(find.text('日期')).dx;
    final expand = tester.getRect(find.text('展开全部 21 行'));
    expect(expand.top, greaterThan(tester.getBottomLeft(find.text('第0天')).dy));
    expect(expand.left, lessThanOrEqualTo(x));
    expect(
      tester.getCenter(find.byTooltip('复制全部表格')).dx,
      greaterThan(expand.right),
    );
    await tester.drag(find.text('阅读任务'), const Offset(-80, 0));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.text('日期')).dx, x);
    await tester.tap(find.byTooltip('复制全部表格'));
    await tester.pump();
    expect(copied!.split('\n'), hasLength(22));
    expect(copied, contains('第20天\ta|b\t\tx|y\t长地址说明'));
    await tester.tap(find.text('展开全部 21 行'));
    await tester.pumpAndSettle();
    expect(find.text('第20天'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'long report groups fold independently and preserve surrounding prose',
    (tester) async {
      final items = List.generate(30, (i) => '- item $i').join('\n');
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: FoldReplyLists(
                text: '说明\n\n$items\n\n尾注',
                builder: (s) => Text(s),
              ),
            ),
          ),
        ),
      );
      expect(find.textContaining('尾注'), findsOneWidget);
      expect(find.textContaining('item 29'), findsNothing);
      await tester.tap(find.text('展开全部 30 项'));
      await tester.pump();
      expect(find.textContaining('item 29'), findsOneWidget);
    },
  );

  testWidgets('a collapsed stack ignores holds and opens horizontally on tap', (
    tester,
  ) async {
    int? index;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 390,
            child: ReplyPhotoStack(
              count: 5,
              itemBuilder: (context, i) => InkWell(
                onTap: () => index = i,
                onLongPress: () => index = -1,
                child: SizedBox.expand(child: Text('photo$i')),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.longPressAt(tester.getCenter(find.text('photo0')));
    await tester.pumpAndSettle();
    expect(index, isNull);
    expect(find.text('展开 5'), findsOneWidget);
    await tester.tap(find.text('展开 5'));
    await tester.pumpAndSettle();
    expect(find.text('收起'), findsOneWidget);
    await tester.tap(find.text('photo0'));
    expect(index, 0);
    await tester.tap(find.text('收起'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
