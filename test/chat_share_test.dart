import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xiaoqi_app/features/ai_study_annotation/data/ai_conversation_history.dart';
import 'package:xiaoqi_app/features/ai_study_annotation/data/chat_share.dart';
import 'package:xiaoqi_app/features/ai_study_annotation/domain/ai_chat_web_source.dart';
import 'package:xiaoqi_app/models/chat_annotation.dart';
import 'package:xiaoqi_app/models/home_chat_attachment.dart';
import 'package:xiaoqi_app/pages/chat_share_page.dart';
import 'package:xiaoqi_app/pages/chat_share_preview.dart';
import 'package:xiaoqi_app/widgets/chat_share_content.dart';
import 'package:xiaoqi_app/widgets/chat_share_image.dart';

const rounds = [
  ChatShareRound(messageId: 'a', question: '表格能复制吗？', answer: '可以，点表格上方的复制图标。'),
  ChatShareRound(
    messageId: 'b',
    question: '生成表格我看看',
    answer:
        'Markdown 表格长这样：\n\n|项目|状态|备注|\n|---|---|---|\n|第一项|已完成|3 月 2 日|\n|第二项|进行中|还差一半|\n|第三项|待开始|—|\n\n想换成你的内容，告诉我需要哪几列就行。',
  ),
];

class Links implements ChatShareLinks {
  @override
  String get conversationId => 'c';
  final published = <List<String>>[];
  @override
  Future<String> publish(List<ChatShareRound> selected) async {
    published.add(selected.map((r) => r.messageId).toList());
    return 'https://example.org/s/share-1';
  }
}

void main() {
  test(
    'tag-only prompts from the recording are shareable without private data',
    () {
      final now = DateTime(2026);
      AiConversationMessage prompt({
        Map<String, Object?>? tag,
        bool inherited = false,
        bool image = false,
        bool annotation = false,
      }) => AiConversationMessage(
        text: 'private runtime input',
        displayText: '',
        isUser: true,
        createdAt: now,
        capabilityMetadata: tag,
        capabilityTagOrigin: inherited ? 'inherited' : 'explicit',
        attachments: image
            ? const [
                HomeChatAttachment(
                  id: '1',
                  name: 'private.jpg',
                  path: '/private.jpg',
                  mimeType: 'image/jpeg',
                  byteLength: 3,
                  source: 'camera',
                ),
              ]
            : const [],
        annotations: annotation
            ? const [
                ChatAnnotation(
                  id: 'a',
                  quote: 'private quote',
                  comment: 'private comment',
                ),
              ]
            : const [],
      );
      const visualize = {
        'type': 'builtin_skill',
        'id': 'visualize',
        'name': '创建可视化',
        'composer_text_offset': 0,
      };
      const note = {
        'type': 'builtin_plugin',
        'id': 'notes',
        'display_name': '超级笔记',
        'name': 'private',
        'composer_text_offset': 0,
      };
      const source = {
        'type': 'source',
        'name': 'private notebook',
        'source_kind': 'notebook',
      };
      final questions = [
        prompt(tag: visualize),
        prompt(tag: note),
        prompt(tag: visualize, inherited: true),
        prompt(tag: source),
        prompt(image: true),
        prompt(annotation: true),
        prompt(
          tag: {
            ...note,
            'selected_capabilities': [note, visualize],
            'selected_sources': [source],
            'composer_tag_positions': [
              {'selection': 1, 'offset': 0},
              {'selection': 2, 'offset': 0},
              {'selection': 0, 'offset': 0},
            ],
          },
        ),
      ];
      final record = AiConversationRecord(
        id: 'capture',
        title: 'private',
        createdAt: now,
        updatedAt: now,
        messages: [
          for (final (i, question) in questions.indexed) ...[
            question,
            AiConversationMessage(
              id: 'a$i',
              text: 'reply $i',
              isUser: false,
              createdAt: now,
            ),
          ],
        ],
      );
      final output = ChatShareRound.fromConversation(record);
      expect(output.map((r) => r.messageId), [
        'a0',
        'a1',
        'a3',
        'a4',
        'a5',
        'a6',
      ]);
      expect(output.map((r) => r.question), [
        '创建可视化',
        '超级笔记',
        '资料',
        '图片',
        '1 条注释',
        '创建可视化、超级笔记',
      ]);
      expect(
        output.map((r) => r.toJson()).toString(),
        isNot(contains('private')),
      );
    },
  );

  test(
    'only complete question pairs from the selected branch, with public sources',
    () {
      final now = DateTime(2026);
      AiConversationMessage msg(
        String id,
        String? parent, {
        bool pending = false,
      }) => AiConversationMessage(
        id: id,
        parentMessageId: parent,
        text: id,
        isUser: id.startsWith('q'),
        createdAt: now,
        agentTaskPending: pending,
        agentProcessSummary: 'private trace',
        agentWebSources: const [
          AiChatWebSource(
            title: 'A',
            url: 'https://example.org',
            snippet: 'private snippet',
          ),
          AiChatWebSource(title: 'B', url: 'file:///private'),
        ],
      );
      final record = AiConversationRecord(
        id: 'c',
        title: 'private title',
        messages: const [],
        createdAt: now,
        updatedAt: now,
        nodes: [
          msg('question', null),
          msg('hidden', 'question'),
          msg('visible', 'question'),
          msg('q2', 'visible'),
          msg('waiting', 'q2', pending: true),
        ],
        selectedChildren: const {'question': 'visible'},
      );
      final output = ChatShareRound.fromConversation(record);
      expect(output.single.toJson(), {
        'question': 'question',
        'answer': 'visible',
        'sources': [
          {'title': 'A', 'url': 'https://example.org'},
        ],
      });
    },
  );

  test('share reuse requires the same conversation and visible snapshot', () {
    String key(List<ChatShareRound> selection) =>
        ChatShareLinks.cacheKey('chat', selection);
    final first = rounds.first;
    final continued = ChatShareRound(
      messageId: first.messageId,
      question: first.question,
      answer: '${first.answer}这是续写的内容。',
    );
    expect(key([first]), isNot(key([continued])));
    expect(key(rounds), key([...rounds]));
    expect(key(rounds), isNot(key(rounds.reversed.toList())));
    expect(key(rounds), isNot(ChatShareLinks.cacheKey('other', rounds)));
  });

  testWidgets('long preview keeps one table, all rounds and one footer', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 804);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final table = List.generate(170, (i) => '| item$i | done |').join('\n');
    await tester.pumpWidget(
      MaterialApp(
        home: ChatSharePreview(
          rounds: [
            rounds.first,
            ChatShareRound(
              messageId: 'long',
              question: 'q',
              answer: '| item | status |\n| --- | --- |\n$table',
              sources: const [
                AiChatWebSource(title: 'Example', url: 'https://example.org'),
              ],
            ),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(ChatShareImage), findsOneWidget);
    expect(find.byType(ChatShareContent), findsNWidgets(2));
    expect(find.text('item169'), findsOneWidget);
    expect(find.textContaining('Example'), findsOneWidget);
    expect(find.text('内容由 AI 生成，仅供参考'), findsOneWidget);
    expect(
      tester.getSize(find.byType(ChatShareImage)).height,
      greaterThan(4000),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('a single export paints the entire article before scrolling', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 804);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final paragraphs = [
      for (var i = 0; i < 40; i++) '第$i段。沿着河堤走到桥下，雨终于停了。灯光在水面上散开，远处的小船正慢慢靠岸。',
      '全文结束',
    ];
    await tester.pumpWidget(
      MaterialApp(
        home: ChatSharePreview(
          rounds: [
            ChatShareRound(
              messageId: 'article',
              question: '写一篇游记',
              answer: paragraphs.join('\n\n'),
            ),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
    final paper = find.byType(ChatShareImage);
    final bounds = tester.getRect(paper);
    final end = find.text('全文结束', findRichText: true);
    final last = tester.getRect(end).shift(-bounds.topLeft);
    expect(last.top, greaterThan(804));
    expect(find.byType(ChatShareContent), findsOneWidget);
    final context = tester.element(paper);
    await tester.runAsync(() async {
      final png = await ChatShareImage.capture(context);
      final codec = await ui.instantiateImageCodec(png);
      final image = (await codec.getNextFrame()).image;
      try {
        expect(codec.frameCount, 1);
        expect(image.height, (bounds.height * 2.5).ceil());
        final rgba = (await image.toByteData(
          format: ui.ImageByteFormat.rawRgba,
        ))!;
        bool hasInk(Rect area) {
          for (int y = (area.top * 2.5).ceil(); y < area.bottom * 2.5; y++) {
            for (int x = (area.left * 2.5).ceil(); x < area.right * 2.5; x++) {
              if (rgba.getUint8((y * image.width + x) * 4) < 120) return true;
            }
          }
          return false;
        }

        expect(hasInk(last), isTrue);
        // A blank or clipped band leaves an empty stretch in the article.
        for (double y = 150; y + 100 < last.top; y += 100) {
          expect(
            hasInk(Rect.fromLTWH(16, y, bounds.width - 32, 100)),
            isTrue,
            reason: 'Missing text at $y',
          );
        }
      } finally {
        image.dispose();
        codec.dispose();
      }
    });
    expect(tester.takeException(), isNull);
  });

  testWidgets('one PNG preserves pixels across bands and at the last row', (
    tester,
  ) async {
    await tester.pumpWidget(
      const Directionality(
        textDirection: TextDirection.ltr,
        child: SingleChildScrollView(
          child: Center(
            child: ChatShareImage(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ColoredBox(
                    color: Color(0xffff0000),
                    child: SizedBox(width: 80, height: 410),
                  ),
                  ColoredBox(
                    color: Color(0xff00ff00),
                    child: SizedBox(width: 80, height: 3560),
                  ),
                  ColoredBox(
                    color: Color(0xff0000ff),
                    child: SizedBox(width: 80, height: 30),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final context = tester.element(find.byType(ChatShareImage));
    await tester.runAsync(() async {
      final bytes = await ChatShareImage.capture(context);
      final codec = await ui.instantiateImageCodec(bytes);
      final image = (await codec.getNextFrame()).image;
      try {
        expect(codec.frameCount, 1);
        expect(image.width, 200);
        expect(image.height, 10000);
        final pixels = (await image.toByteData(
          format: ui.ImageByteFormat.rawRgba,
        ))!;
        int sample(int y) => pixels.getUint32((y * image.width + 10) * 4);
        expect(sample(0), 0xff0000ff);
        expect(sample(1024), 0xff0000ff);
        expect(sample(1025), 0x00ff00ff);
        expect(sample(8192), 0x00ff00ff);
        expect(sample(9999), 0x0000ffff);
      } finally {
        image.dispose();
        codec.dispose();
      }
    });
    expect(tester.takeException(), isNull);
  });

  for (final width in [360.0, 820.0]) {
    testWidgets(
      'select, preview, copy, system share and cancel without link management at $width',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = Size(width, width == 360 ? 804 : 1194);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final links = Links();
        final messenger = tester.binding.defaultBinaryMessenger;
        const channel = MethodChannel('dev.fluttercommunity.plus/share');
        MethodCall? shared;
        String? copied;
        messenger.setMockMethodCallHandler(channel, (call) async {
          shared = call;
          return '';
        });
        messenger.setMockMethodCallHandler(SystemChannels.platform, (
          call,
        ) async {
          if (call.method == 'Clipboard.setData') {
            copied = call.arguments['text'];
          }
          return null;
        });
        addTearDown(() {
          messenger.setMockMethodCallHandler(channel, null);
          messenger.setMockMethodCallHandler(SystemChannels.platform, null);
        });
        Future<void> tap(String text) async {
          await tester.tap(find.text(text));
          await tester.pumpAndSettle();
        }

        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (c) => Scaffold(
                body: TextButton(
                  onPressed: () => Navigator.push<void>(
                    c,
                    MaterialPageRoute(
                      builder: (_) => ChatSharePage(
                        rounds: rounds,
                        initialId: 'b',
                        links: links,
                      ),
                    ),
                  ),
                  child: const Text('进入'),
                ),
              ),
            ),
          ),
        );
        await tap('进入');
        expect(find.text('已选 1 组'), findsOneWidget);
        expect(find.text('第一项'), findsOneWidget);
        expect(find.byTooltip('放大表格'), findsNothing);
        await tap('全选');
        expect(find.text('已选 2 组'), findsOneWidget);
        await tap('全选');
        expect(find.text('已选 0 组'), findsOneWidget);
        await tap('复制链接');
        expect(links.published, isEmpty);
        await tester.tapAt(tester.getCenter(find.text('生成表格我看看')));
        await tester.pumpAndSettle();
        expect(find.text('已选 1 组'), findsOneWidget);
        await tap('生成图片');
        expect(find.byType(ChatShareContent), findsOneWidget);
        expect(find.text('图片预览'), findsOneWidget);
        expect(find.text('表格能复制吗？'), findsNothing);
        expect(find.text('第三项'), findsOneWidget);
        expect(find.text('保存图片'), findsOneWidget);
        expect(find.text('内容由 AI 生成，仅供参考'), findsOneWidget);
        expect(links.published, isEmpty);
        await tester.pageBack();
        await tester.pumpAndSettle();
        await tap('复制链接');
        expect(copied, 'https://example.org/s/share-1');
        expect(links.published.single, ['b']);
        await tap('全选');
        await tap('更多分享');
        expect(links.published.last, ['a', 'b']);
        expect(shared?.arguments['text'], copied);
        expect(find.byType(ExpansionTile), findsNothing);
        expect(find.textContaining('管理公开链接'), findsNothing);
        expect(find.byTooltip('撤销链接'), findsNothing);
        await tap('取消');
        expect(find.text('进入'), findsOneWidget);
        await tester.pump(const Duration(seconds: 2));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
    );
  }
}
