import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gpt_markdown/gpt_markdown.dart';
import 'package:xiaoqi_app/pages/home_page.dart' show ReplyComposerButton;
import 'package:xiaoqi_app/widgets/reply_markdown_theme.dart';
import 'package:xiaoqi_app/widgets/reply_table.dart';

void main() {
  testWidgets(
    'one 48dp control pauses, continues and sends without consuming a tap',
    (tester) async {
      final actions = <String>[];
      final capture = GlobalKey();
      const preview = bool.fromEnvironment('CAPTURE_PI_REPLY');
      if (preview) {
        for (final font in {
          'NotoSerifCJKSC': 'assets/fonts/NotoSerifCJKsc-Regular.otf',
          'MaterialIcons': 'fonts/MaterialIcons-Regular.otf',
          'PiPreview': 'assets/fonts/NotoSansCJKsc-Regular.otf',
        }.entries) {
          await (FontLoader(
            font.key,
          )..addFont(rootBundle.load(font.value))).load();
        }
      }
      for (final mode in ['暂停回复', '继续回复', '发送追问', '继续回复']) {
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(fontFamily: preview ? 'PiPreview' : null),
            home: Scaffold(
              body: RepaintBoundary(
                key: capture,
                child: ColoredBox(
                  color: Colors.white,
                  child: SizedBox(
                    width: 390,
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          if (preview)
                            Builder(
                              builder: (context) => GptMarkdown(
                                '一周阅读计划\n\n| 日期 | 阅读任务 | 用时 |\n|---|---|---|\n| 周一 | 读第一章，标出最想讨论的一段。 | 40 分钟 |\n| 周二 | 整理昨天的笔记。 | 30 分钟 |',
                                style: replyBodyStyle(context),
                                tableBuilder: buildReplyTable,
                                styleSheet: replyMarkdownStyle,
                              ),
                            ),
                          ReplyComposerButton(
                            canSend: mode == '发送追问',
                            isGenerating: mode == '暂停回复',
                            onSend: () => actions.add('发送追问'),
                            sendLabel: '发送追问',
                            onStop: () => actions.add('暂停回复'),
                            onContinue: () => actions.add('继续回复'),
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
        expect(find.byType(ReplyComposerButton), findsOneWidget);
        expect(
          tester.getSize(find.byType(ReplyComposerButton)),
          const Size.square(48),
        );
        expect(find.bySemanticsLabel(mode), findsOneWidget);
        await tester.tap(find.byType(ReplyComposerButton));
        expect(actions.last, mode);
        if (preview && mode == '继续回复') {
          await tester.pumpAndSettle();
          final box =
              capture.currentContext!.findRenderObject()!
                  as RenderRepaintBoundary;
          await tester.runAsync(() async {
            final image = await box.toImage(pixelRatio: 2);
            final data = await image.toByteData(format: ui.ImageByteFormat.png);
            final dir = Directory('.codex-artifacts/pi-agent-reply')
              ..createSync(recursive: true);
            File(
              '${dir.path}/table-390dp.png',
            ).writeAsBytesSync(data!.buffer.asUint8List());
            image.dispose();
          });
        }
      }
      expect(actions, ['暂停回复', '继续回复', '发送追问', '继续回复']);
      expect(tester.takeException(), isNull);
    },
  );
}
