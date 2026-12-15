import 'package:flutter/material.dart';
import 'package:xiaoqi_app/features/capabilities/data/capability_cloud_sync.dart';
import 'package:xiaoqi_app/features/capabilities/presentation/composer_quick_action.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xiaoqi_app/features/capabilities/presentation/skills_plugins_composer_controls.dart';
import 'package:xiaoqi_app/widgets/composer_action_capsule.dart';
import 'package:xiaoqi_app/widgets/home_composer_menu.dart';
import 'package:xiaoqi_app/widgets/home_chat_attachment_action_panel.dart';

void main() {
  testWidgets('capability menus sit above the composer and keep add visible', (
    tester,
  ) async {
    FlutterSecureStorage.setMockInitialValues({});
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 720);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    const composerKey = ValueKey('test-composer');
    final editorGroup = Object();
    var marketOpens = 0;
    var editorTaps = 0;
    var toolTaps = 0;
    Map<String, Object?>? selected;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.bottomCenter,
            child: SizedBox(
              width: 280,
              child: SkillsPluginsComposerControls(
                isReadingSpace: true,
                isSignedIn: false,
                onOpenMenu: () {},
                onOpenMarket: () => marketOpens++,
                onCapabilitySelected: (value) => selected = value,
                onDrawingSelected: () {},
                onSaveReviewDraft: (_) async {},
                onReviseReviewDraft: (_) async {},
                onDismissReviewDraft: () {},
                onDeleteReviewDraft: (_) async {},
                taskMenuBuilder: (host, _) => ComposerMenuPanel(
                  host: host,
                  title: '学习任务',
                  groups: const [],
                  emptyArt: 'read',
                ),
                onRequestLogin: () async => false,
                editorTapRegionGroup: editorGroup,
                composer: SizedBox(
                  key: composerKey,
                  height: 72,
                  child: Row(
                    children: [
                      TapRegion(
                        groupId: editorGroup,
                        child: TextButton(
                          onPressed: () => editorTaps++,
                          child: const Text('编辑草稿'),
                        ),
                      ),
                      TextButton(
                        onPressed: () => toolTaps++,
                        child: const Text('输入框操作'),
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

    Finder trigger(String label) => find.byWidgetPredicate(
      (widget) => widget is ComposerActionCapsule && widget.label == label,
    );
    final panel = find.byKey(const ValueKey('home-composer-capability-panel'));
    final composer = find.byKey(composerKey);
    final close = find.byTooltip('关闭菜单');

    void expectPanelAboveComposer() {
      final bounds = tester.getRect(panel);
      final composerBounds = tester.getRect(composer);
      expect(bounds.left, closeTo(composerBounds.left, .1));
      expect(bounds.width, closeTo(composerBounds.width, .1));
      expect(bounds.bottom, closeTo(composerBounds.top - 8, .1));
    }

    final skills = trigger('工具');
    final sources = trigger('资料');
    await tester.ensureVisible(skills);
    await tester.tap(skills);
    await tester.pumpAndSettle();
    expectPanelAboveComposer();
    expect(skills.hitTestable(), findsNothing);
    expect(sources.hitTestable(), findsNothing);
    expect(find.text('快捷操作'), findsOneWidget);
    expect(tester.getTopLeft(panel).dy, greaterThanOrEqualTo(360));
    expect(find.text('创建技能'), findsNothing);
    final settings =
        CapabilityCloudSync.instance.builtinSkillSettings
            as ValueNotifier<Map<String, bool>?>;
    final prior = settings.value;
    addTearDown(() => settings.value = prior);
    settings.value = {'create-skill': false};
    await tester.pumpAndSettle();
    final disabled = find.text('已停用');
    final description = find.text(ComposerQuickAction.createSkill.summary);
    expect(disabled, findsOneWidget);
    expect(
      tester.getTopLeft(disabled).dx,
      greaterThan(tester.getTopRight(description).dx),
    );
    expect(
      tester.getCenter(disabled).dy,
      closeTo(tester.getCenter(description).dy, 1),
    );
    expect(tester.widget<Text>(disabled).style?.color, const Color(0xFFC63732));
    expect(
      tester.widget<Text>(find.text('创建工具')).style!.color!.a,
      lessThan(.6),
    );
    await tester.tap(find.text('创建工具'));
    await tester.pumpAndSettle();
    expect(selected, isNull);
    settings.value = prior;
    await tester.pumpAndSettle();
    expect(disabled, findsNothing);
    await tester.tap(find.text('创建工具'));
    await tester.pumpAndSettle();
    expect(selected, {
      'type': 'builtin_skill',
      'id': 'create-skill',
      'name': '创建工具',
    });
    await tester.tap(skills);
    await tester.pumpAndSettle();

    await tester.tap(find.text('编辑草稿'));
    await tester.pumpAndSettle();
    expect(editorTaps, 1);
    expect(panel, findsOneWidget);
    await tester.tap(find.text('输入框操作'));
    await tester.pumpAndSettle();
    expect(toolTaps, 1);
    expect(panel, findsNothing);

    await tester.ensureVisible(skills);
    await tester.tap(skills);
    await tester.pumpAndSettle();
    tester.view.physicalSize = const Size(320, 530);
    await tester.pumpAndSettle();
    final addCapabilities = find.text('添加工具');
    final initialAddBounds = tester.getRect(addCapabilities);
    final initialCloseBounds = tester.getRect(close);
    final scroll = find.descendant(
      of: panel,
      matching: find.byType(Scrollable),
    );
    final position = tester.state<ScrollableState>(scroll).position;
    expect(position.maxScrollExtent, greaterThan(0));
    await tester.drag(scroll, const Offset(0, -110));
    await tester.pumpAndSettle();
    expect(position.pixels, greaterThan(0));
    expect(tester.getRect(addCapabilities), initialAddBounds);
    expect(tester.getRect(close), initialCloseBounds);
    expectPanelAboveComposer();
    await tester.tap(close);
    await tester.pumpAndSettle();
    expect(panel, findsNothing);

    tester.view.physicalSize = const Size(320, 720);
    await tester.pumpAndSettle();
    await tester.tap(trigger('学习任务'));
    await tester.pumpAndSettle();
    expectPanelAboveComposer();
    expect(find.text('还没有学习任务'), findsOneWidget);
    expect(find.image(const AssetImage('assets/pi/read.png')), findsOneWidget);
    await tester.tap(close);
    await tester.pumpAndSettle();
    await tester.tap(skills);
    await tester.pumpAndSettle();
    await tester.drag(scroll, const Offset(0, -250));
    await tester.pumpAndSettle();
    expect(find.text('登录后可使用连接器').hitTestable(), findsOneWidget);
    await tester.tap(addCapabilities);
    await tester.pumpAndSettle();
    expect(marketOpens, 1);
    expect(panel, findsNothing);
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
