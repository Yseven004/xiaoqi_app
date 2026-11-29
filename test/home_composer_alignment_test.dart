import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xiaoqi_app/models/home_chat_attachment.dart';
import 'package:xiaoqi_app/services/home_chat_attachment_preparer.dart';
import 'package:xiaoqi_app/widgets/composer_action_capsule.dart';
import 'package:xiaoqi_app/widgets/home_composer_attachment_tray.dart';

void main() {
  testWidgets('width caps do not spread the capability buttons apart', (
    tester,
  ) async {
    const first = Key('first');
    const second = Key('second');
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Row(
            spacing: 8,
            children: [
              for (final (key, label, icon) in [
                (first, '技能 / 插件', 'skill_plugin_capsule'),
                (second, 'MCP 连接器', 'mcp_connector'),
              ])
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 300),
                  child: ComposerActionCapsule(
                    key: key,
                    label: label,
                    iconAsset: 'assets/icons/capabilities/$icon.svg',
                    expanded: false,
                  ),
                ),
            ],
          ),
        ),
      ),
    );

    final firstRect = tester.getRect(find.byKey(first));
    final secondRect = tester.getRect(find.byKey(second));
    expect(firstRect.width, lessThan(220));
    expect(secondRect.width, lessThan(220));
    expect(secondRect.left - firstRect.right, closeTo(8, .1));
  });

  testWidgets('a single attachment starts at the left of the composer', (
    tester,
  ) async {
    const composer = Key('composer');
    const attachmentId = 'preview';
    final states = ValueNotifier<Map<String, AttachmentPreparationState>>({});
    addTearDown(states.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            key: composer,
            width: 560,
            child: Column(
              children: [
                HomeComposerAttachmentTray(
                  attachments: const [
                    HomeChatAttachment(
                      id: attachmentId,
                      name: '图片.png',
                      path: '',
                      mimeType: 'image/png',
                      byteLength: 0,
                      source: 'gallery',
                    ),
                  ],
                  preparationStates: states,
                  onPreviewImage: null,
                  onRemove: (_) {},
                  onRetry: (_) {},
                ),
              ],
            ),
          ),
        ),
      ),
    );

    final composerRect = tester.getRect(find.byKey(composer));
    final attachmentRect = tester.getRect(
      find.byKey(const ValueKey(attachmentId)),
    );
    expect(attachmentRect.left - composerRect.left, inInclusiveRange(0, 8));
  });
}
