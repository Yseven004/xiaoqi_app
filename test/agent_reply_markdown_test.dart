import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/services.dart';
import 'package:xiaoqi_app/pages/home_page.dart' show savedAgentProcessSummary;
import 'package:xiaoqi_app/widgets/agent_question_summary.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gpt_markdown/gpt_markdown.dart';
import 'package:xiaoqi_app/features/ai_study_annotation/data/ai_conversation_history.dart';
import 'package:xiaoqi_app/features/ai_study_annotation/domain/ai_chat_web_source.dart';
import 'package:xiaoqi_app/features/capabilities/presentation/capability_inline_label.dart';
import 'package:xiaoqi_app/features/capabilities/presentation/skill_presentation.dart';
import 'package:xiaoqi_app/models/agent_material_evidence.dart';
import 'package:xiaoqi_app/widgets/agent_reply_markdown.dart';

void main() {
  testWidgets('compression replaces the runtime line with plain text only', (
    tester,
  ) async {
    final message = AiConversationMessage(
      text: '原回复',
      isUser: false,
      createdAt: DateTime(2026),
      agentProcessDurationMs: 18000,
      agentProcessStatus: 'completed',
      agentProcessSummary: '已完成',
    );
    for (final busy in [true, false]) {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: savedAgentProcessSummary(
              message,
              compressing: busy,
              compressed: !busy,
            ),
          ),
        ),
      );
      expect(find.byType(Text), findsOneWidget);
      expect(find.text(busy ? '正在压缩上下文' : '上下文已压缩'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.byType(SvgPicture), findsNothing);
    }
  });

  const explanation = '我会用站会整理核对阻塞。';
  const rows = <Map<String, Object?>>[
    {
      'step_id': '1',
      'kind': 'commentary',
      'public_message_id': 'p1',
      'text': explanation,
    },
    {
      'step_id': '2',
      'kind': 'event',
      'capability_id': 'demo',
      'capability_kind': 'skill',
      'capability_name': '站会整理',
      'text': '已加载站会整理',
    },
  ];
  test(
    'only authored text appears in the body and unmentioned tools stay in progress',
    () {
      expect(
        presentedAgentReply('$explanation\n\n最后一段', rows),
        '$explanation\n\n最后一段',
      );
      expect(presentedAgentReply('最后一段', rows), '最后一段');
      final toolOnly = presentedAgentReply('最后一段', rows.skip(1).toList());
      expect(toolOnly, '最后一段');
      expect(publicProcessRows(rows).map(processLine).last, contains('站会整理'));
      expect(toolOnly, isNot(contains('已加载')));
    },
  );
  testWidgets('only actual calls become inline capability labels', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: GptMarkdown(
            markAgentActivityMentions('$explanation 另有虚构技能。站会整理只是个名称。', rows),
            inlinePatterns: agentCapabilityPatterns(rows),
          ),
        ),
      ),
    );
    expect(find.byType(InstalledCapabilityInlineLabel), findsOneWidget);
  });
  testWidgets(
    'reply events resolve host skills without claiming versioned installations',
    (tester) async {
      const hostIds = [
        'create-skill',
        'find-skills',
        'skill-installer',
        'online-book-search',
      ];
      final events = [
        for (final id in [...hostIds, 'personal-copy'])
          <String, Object?>{
            'kind': 'event',
            'tool': 'use_skill',
            'capability_kind': 'skill',
            'capability_id': id == 'personal-copy' ? 'find-skills' : id,
            'capability_name': id,
            if (id == 'personal-copy') 'version_id': 'version-1',
            'text': '已加载技能',
          },
      ];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: GptMarkdown(
              publicProcessRows(events).map(processLine).join('\n\n'),
              inlinePatterns: agentCapabilityPatterns(events),
            ),
          ),
        ),
      );
      for (final id in hostIds) {
        final label = find.byWidgetPredicate(
          (w) =>
              w is InstalledCapabilityInlineLabel && w.selection['name'] == id,
        );
        final artwork = tester.widget<CapabilityArtwork>(
          find.descendant(of: label, matching: find.byType(CapabilityArtwork)),
        );
        expect(artwork.catalogId, id);
      }
      final personal = tester.widget<InstalledCapabilityInlineLabel>(
        find.byWidgetPredicate(
          (w) =>
              w is InstalledCapabilityInlineLabel &&
              w.selection['version_id'] == 'version-1',
        ),
      );
      expect(personal.selection['type'], 'skill');
    },
  );
  testWidgets(
    'opens the source beside its claim and ignores unknown file ids after reload',
    (tester) async {
      const file = AgentMaterialEvidence(
        id: 'f',
        materialId: 'doc',
        title: '站会转写',
        page: 2,
      );
      const web = AiChatWebSource(
        title: '版本说明',
        url: 'https://example.com:8443/docs',
      );
      final saved = AiConversationMessage(
        text:
            '阻塞。 [文件](pi-source:f)\n\n版本。 [官网](https://example.com:8443/docs)\n\n[源码](https://github.com/org/repo)\n\n[未知文件](pi-source:unknown)',
        isUser: false,
        createdAt: DateTime(2026),
        agentWebSources: [web],
        materialEvidence: [file],
      );
      final restored = AiConversationMessage.fromJson(saved.toJson());
      final urls = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: GptMarkdown(
              restored.text,
              inlineLinkBuilder: (link) => agentSourceSpan(
                link,
                restored.agentWebSources,
                restored.materialEvidence,
              ),
              onLinkTap: (url, _) => urls.add(url),
            ),
          ),
        ),
      );
      Future<void> tapText(String needle) async {
        final found = find
            .byWidgetPredicate(
              (w) => w is RichText && w.text.toPlainText().contains(needle),
            )
            .last;
        final render = tester.renderObject<RenderParagraph>(found);
        final offset = render.text
            .toPlainText(includeSemanticsLabels: false)
            .indexOf(needle);
        final target = render
            .getBoxesForSelection(
              TextSelection(baseOffset: offset, extentOffset: offset + 1),
            )
            .first;
        await tester.tapAt(render.localToGlobal(target.toRect().center));
      }

      await tapText('站会转写');
      await tapText('官网');
      final siteIcon = find.byWidgetPredicate((widget) {
        if (widget is! SvgPicture) return false;
        final loader = widget.bytesLoader;
        return loader is SvgAssetLoader &&
            loader.assetName == 'assets/icons/extension_market/github.svg';
      });
      expect(siteIcon, findsNothing);
      await tapText('源码');
      await tapText('未知文件');
      expect(urls, [
        'pi-source:f',
        'https://example.com:8443/docs',
        'https://github.com/org/repo',
      ]);
    },
  );
  test('book citations keep only their verified locator', () {
    const title = 'backup_埃隆·马斯克传 (作者和译者).pdf';
    expect(
      agentMaterialCitationLabel(
        const AgentMaterialEvidence(
          id: 'p',
          materialId: 'reading-book-edition',
          title: title,
          page: 277,
          locator: 'PDF 第 277 页',
        ),
        1,
      ),
      '第 277 页',
    );
    expect(
      agentMaterialCitationLabel(
        const AgentMaterialEvidence(
          id: 'c',
          materialId: 'reading-book-edition',
          title: title,
          chapterId: 'ch5',
          locator: '第 5 章',
        ),
        1,
      ),
      '第 5 章',
    );
    expect(
      linkKnownRepositories('候选是 `owner/book-to-skill`。', const [
        AiChatWebSource(
          title: 'Book to Skill',
          url: 'https://github.com/owner/book-to-skill.git',
        ),
      ]),
      '候选是 [owner/book-to-skill](https://github.com/owner/book-to-skill.git)。',
    );
  });
  testWidgets('compact status and submitted pairs fit a narrow reply', (
    tester,
  ) async {
    const capture = bool.fromEnvironment('CAPTURE_PI_REPLY');
    final captureKey = GlobalKey();
    await tester.binding.setSurfaceSize(const Size(390, 750));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    if (capture) {
      final icons = FontLoader('MaterialIcons')
        ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
      await icons.load();
      final loader = FontLoader('PiPreview')
        ..addFont(rootBundle.load('assets/fonts/NotoSansCJKsc-Regular.otf'));
      await loader.load();
    }
    final message = AiConversationMessage(
      text: '小林在等测试账号。',
      isUser: false,
      createdAt: DateTime(2026),
      agentProcessDetails: rows,
      agentProcessDurationMs: 18000,
      agentProcessStatus: 'completed',
      agentProcessExpanded: true,
    );
    final body = markAgentActivityMentions(explanation, rows);
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(fontFamily: capture ? 'PiPreview' : null),
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: RepaintBoundary(
              key: captureKey,
              child: ColoredBox(
                color: Colors.white,
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      savedAgentProcessSummary(message)!,
                      GptMarkdown(
                        body,
                        inlinePatterns: agentCapabilityPatterns(rows),
                      ),
                      const AgentQuestionSummary(
                        value: {
                          'questions': [
                            {'id': 'q1', 'question': '这份结果给谁看？'},
                            {'id': 'q2', 'question': '要保留日期吗？'},
                            {'id': 'q3', 'question': '有其他要求吗？'},
                          ],
                          'answers': {'q1': '项目组', 'q2': '保留', 'q3': '无'},
                        },
                      ),
                      GptMarkdown(
                        '小林在等测试账号。 [站会转写](pi-source:f)\n\n上线前需要升级到 2.4。 [版本说明](https://example.com:8443/docs)',
                        inlineLinkBuilder: (link) => agentSourceSpan(
                          link,
                          const [
                            AiChatWebSource(
                              title: '版本说明',
                              url: 'https://example.com:8443/docs',
                            ),
                          ],
                          const [
                            AgentMaterialEvidence(
                              id: 'f',
                              materialId: 'doc',
                              title: '站会转写',
                              page: 2,
                            ),
                          ],
                        ),
                        onLinkTap: (_, _) {},
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    Future<void> snapshot(String name) async {
      if (!capture) return;
      final boundary =
          captureKey.currentContext!.findRenderObject()!
              as RenderRepaintBoundary;
      await tester.runAsync(() async {
        final image = await boundary.toImage(pixelRatio: 2);
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        final directory = Directory('.codex-artifacts/pi-agent-reply')
          ..createSync(recursive: true);
        File(
          '${directory.path}/$name.png',
        ).writeAsBytesSync(bytes!.buffer.asUint8List());
        image.dispose();
      });
    }

    expect(find.text('用时 18 秒'), findsOneWidget);
    await snapshot('completed-390dp');
    final labels = find.byType(InstalledCapabilityInlineLabel);
    final before = labels.evaluate().length;
    await tester.tap(find.text('用时 18 秒'));
    await tester.pumpAndSettle();
    expect(labels, findsNWidgets(before + 1));
    await tester.binding.setSurfaceSize(const Size(292, 720));
    await tester.pumpAndSettle();
    expect(find.text('这份结果给谁看？'), findsOneWidget);
    await snapshot('completed-292dp');
    expect(tester.takeException(), isNull);
  });
}
