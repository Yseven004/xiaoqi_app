import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xiaoqi_app/features/capabilities/presentation/skills_plugins_composer_controls.dart';
import 'package:xiaoqi_app/widgets/composer_action_capsule.dart';
import 'package:xiaoqi_app/widgets/home_chat_attachment_action_panel.dart';

void main() {
  testWidgets('both menus stay centered at a shared width on a 320 dp screen', (
    tester,
  ) async {
    FlutterSecureStorage.setMockInitialValues({});
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 720);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.bottomCenter,
            child: SizedBox(
              width: 280,
              child: SkillsPluginsComposerControls(
                isReadingSpace: true,
                isSignedIn: true,
                onOpenMenu: () {},
                onCapabilitySelected: (_) {},
                onDrawingSelected: () {},
                onSaveReviewDraft: (_) async {},
                onReviseReviewDraft: (_) async {},
                onDismissReviewDraft: () {},
                onDeleteReviewDraft: (_) async {},
                leadingControl: const SizedBox(width: 120),
              ),
            ),
          ),
        ),
      ),
    );

    Finder trigger(String label) => find.byWidgetPredicate(
      (widget) => widget is ComposerActionCapsule && widget.label == label,
    );
    Rect menuContaining(String text) => tester.getRect(
      find.ancestor(
        of: find.text(text),
        matching: find.byType(SingleChildScrollView),
      ),
    );

    final skills = trigger('技能 / 插件');
    final mcp = trigger('MCP 连接器');
    await tester.tap(skills);
    await tester.pump();
    expect(find.text('正在读取已安装的能力…'), findsNothing);
    await tester.pumpAndSettle();
    final skillsMenu = menuContaining('创建技能');
    expect(skillsMenu.center.dx, closeTo(tester.getCenter(skills).dx, .1));
    expect(find.text('管理我的能力'), findsNothing);

    await tester.tap(mcp);
    await tester.pumpAndSettle();
    final mcpMenu = menuContaining('本轮使用 MCP');
    expect(mcpMenu.center.dx, closeTo(tester.getCenter(mcp).dx, .1));
    expect(mcpMenu.width, closeTo(skillsMenu.width, .1));
    expect(mcpMenu.right, lessThanOrEqualTo(304));
    expect(find.text('创建技能'), findsNothing);
    expect(find.text('管理连接器'), findsNothing);
    await tester.tap(skills);
    await tester.pump();
    expect(find.text('正在读取已安装的能力…'), findsNothing);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('the three attachment buttons keep file sources in a submenu', (
    tester,
  ) async {
    final selections = <int>[];
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 720);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.bottomCenter,
            child: HomeChatAttachmentActionPanel(onSelected: selections.add),
          ),
        ),
      ),
    );

    expect(find.text('拍照'), findsOneWidget);
    expect(find.text('相册'), findsOneWidget);
    expect(find.text('本地文件'), findsNothing);
    final fileCard = tester.getRect(
      find.ancestor(of: find.text('文件'), matching: find.byType(InkWell)),
    );
    await tester.tap(find.text('文件'));
    await tester.pumpAndSettle();
    expect(find.text('本地文件'), findsOneWidget);
    expect(find.text('微信文件'), findsOneWidget);
    expect(selections, isEmpty);
    final popup = tester.getRect(
      find.byWidgetPredicate(
        (widget) => widget is Material && widget.elevation == 4,
      ),
    );
    expect(popup.center.dx, closeTo(fileCard.center.dx, .1));
    expect(popup.bottom, closeTo(fileCard.top - 6, .1));
    expect(popup.right, lessThanOrEqualTo(312.1));

    await tester.tap(find.text('微信文件'));
    await tester.pumpAndSettle();
    expect(selections, [3]);
  });
}
