import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xiaoqi_app/config/release.dart';
import 'package:xiaoqi_app/features/capabilities/data/capability_cloud_sync.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xiaoqi_app/features/capabilities/presentation/skills_plugins_composer_controls.dart';
import 'package:xiaoqi_app/features/capabilities/presentation/capability_tag_text_controller.dart';
import 'package:xiaoqi_app/widgets/composer_action_capsule.dart';
import 'package:xiaoqi_app/widgets/home_composer_menu.dart';
import 'package:xiaoqi_app/widgets/home_chat_attachment_action_panel.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('工具状态只重试一次暂时性读取错误，不重放修改或跳过权限', () async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({
      'xiaoqi.capabilities.device_token.v1': 'test-token',
      'xiaoqi.auth.method.v1': 'email',
      'xiaoqi.auth.email.v1': 'reader@example.test',
    });
    addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));
    final statuses = [503, 200, 403, 503, 503, 503];
    final methods = <String>[];
    final cloud = CapabilityCloudSync.forTesting(
      MockClient((request) async {
        if (request.url.path == '/health') {
          return http.Response(
            jsonEncode({
              'release_id': releaseId,
              'api_contract_version': apiContractVersion,
            }),
            200,
          );
        }
        expect(request.url.path, '/v1/builtin-skill-settings');
        methods.add(request.method);
        final status = statuses.removeAt(0);
        return http.Response(
          jsonEncode({
            if (status == 200) 'settings': {'find-skills': true},
          }),
          status,
        );
      }),
    );
    Future<void> select() =>
        cloud.requireBuiltinSkillEnabled('find-skills', 'Find Skills');
    await select();
    expect(methods, ['GET', 'GET']);
    await expectLater(select(), throwsStateError);
    expect(methods.length, 3);
    await expectLater(
      cloud.setBuiltinSkillEnabled('find-skills', false),
      throwsStateError,
    );
    expect(methods, ['GET', 'GET', 'GET', 'PUT']);
    await expectLater(select(), throwsStateError);
    expect(methods, ['GET', 'GET', 'GET', 'PUT', 'GET', 'GET']);
  });

  testWidgets(
    'tools show only usable MCPs with market introductions and no status',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(800, 1280);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({
        'xiaoqi.capabilities.device_token.v1': 'test-token',
        'xiaoqi.auth.method.v1': 'email',
        'xiaoqi.auth.email.v1': 'reader@example.test',
      });
      var online = true;
      final client = MockClient((request) async {
        if (request.url.path == '/health') {
          return http.Response(
            jsonEncode({
              'release_id': releaseId,
              'api_contract_version': apiContractVersion,
              'capability_market_v2': true,
            }),
            200,
          );
        }
        if (request.url.path == '/v1/builtin-skill-settings') {
          return http.Response(
            jsonEncode({
              'settings': {'context-compression': true},
              'menu_overrides': ['mcp:git', 'builtin:context-compression'],
            }),
            200,
          );
        }
        final items = request.url.path == '/v1/mcp/connections'
            ? [
                {
                  'id': 'git',
                  'name': 'GitHub MCP',
                  'catalog_id': 'github-repositories-readonly',
                  'status': online ? 'ready' : 'failed',
                  'tool_count': 1,
                  'tools': [
                    {'description': '单个工具的说明'},
                  ],
                },
                {
                  'id': 'fs',
                  'name': '飞书',
                  'catalog_id': 'feishu',
                  'status': 'needs_login',
                  'has_connected': true,
                },
                {
                  'id': 'empty',
                  'name': '空工具',
                  'status': 'ready',
                  'tool_count': 0,
                },
                {
                  'id': 'stale',
                  'name': '过期工具',
                  'status': 'expired',
                  'tool_count': 1,
                },
                {
                  'id': 'off',
                  'name': '停用工具',
                  'status': 'ready',
                  'enabled': false,
                  'tool_count': 2,
                },
                {
                  'id': 'no-token',
                  'name': '缺少令牌',
                  'auth_mode': 'bearer',
                  'status': 'ready',
                  'tool_count': 1,
                },
              ]
            : [];
        return http.Response(
          jsonEncode({'items': items}),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      });
      addTearDown(client.close);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: SkillsPluginsComposerControls(
                cloud: CapabilityCloudSync.forTesting(client),
                isReadingSpace: true,
                isReadingDiscussion: true,
                isSignedIn: true,
                onOpenMenu: () {},
                onOpenMarket: () {},
                onCapabilitySelected: (_) {},
                onDrawingSelected: () {},
                onSaveReviewDraft: (_) async {},
                onReviseReviewDraft: (_) async {},
                onDismissReviewDraft: () {},
                onDeleteReviewDraft: (_) async {},
                composer: const SizedBox(height: 72, width: double.infinity),
              ),
            ),
          ),
        ),
      );
      final tools = find.byWidgetPredicate(
        (w) => w is ComposerActionCapsule && w.label == '工具',
      );
      await tester.tap(tools);
      await tester.pumpAndSettle();
      expect(find.text('连接器'), findsOneWidget);
      expect(find.text('上下文压缩'), findsNothing);
      expect(find.text('GitHub MCP'), findsOneWidget);
      expect(find.text('查看项目文件和提交记录，读懂最近的代码改动。'), findsOneWidget);
      for (final label in [
        '单个工具的说明',
        '待授权',
        '已连接',
        '重新连接',
        '飞书',
        '空工具',
        '过期工具',
        '停用工具',
        '缺少令牌',
      ]) {
        expect(find.text(label), findsNothing, reason: label);
      }
      await tester.tap(find.byTooltip('搜索工具'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'GitHub');
      await tester.pumpAndSettle();
      expect(find.text('GitHub MCP'), findsOneWidget);
      await tester.enterText(find.byType(TextField), '飞书');
      await tester.pumpAndSettle();
      expect(find.text('没有找到相关内容'), findsOneWidget);
      await tester.tap(find.byTooltip('关闭菜单'));
      await tester.pumpAndSettle();
      online = false;
      await tester.tap(tools);
      await tester.pumpAndSettle();
      expect(find.text('GitHub MCP'), findsNothing);
      expect(find.text('连接器'), findsNothing);
      expect(find.text('添加工具'), findsOneWidget);
    },
  );

  testWidgets(
    'menu visibility syncs without changing builtin selection or discovery',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(800, 1280);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({
        'xiaoqi.capabilities.device_token.v1': 'test-token',
        'xiaoqi.auth.method.v1': 'email',
        'xiaoqi.auth.email.v1': 'reader@example.test',
      });
      final overrides = <String>{};
      var reject = false;
      var compressions = 0;
      var usagePercent = 29.2;
      final client = MockClient((request) async {
        if (request.url.path.startsWith('/v1/agent/context/')) {
          expect(request.method, 'POST');
          expect(jsonDecode(request.body), {'snapshot_id': 'branch-one'});
          if (request.url.path.endsWith('/usage')) {
            return http.Response(
              jsonEncode({'status': 'usage', 'percent': usagePercent}),
              200,
            );
          }
          compressions++;
          return http.Response(
            '{"status":"compressed","snapshot_id":"branch-two"}',
            200,
          );
        }
        if (request.method != 'GET') {
          expect(request.method, 'PUT');
          expect(request.url.path, '/v1/builtin-skill-settings');
          if (reject) return http.Response('{}', 503);
          final body = jsonDecode(request.body) as Map;
          expect(body.keys, unorderedEquals(['menu_item', 'visible']));
          if (body['visible'] ==
              (body['menu_item'] == 'builtin:conversation-notes')) {
            overrides.remove(body['menu_item']);
          } else {
            overrides.add(body['menu_item'] as String);
          }
        }
        final data = switch (request.url.path) {
          '/health' => {
            'release_id': releaseId,
            'api_contract_version': apiContractVersion,
            'capability_market_v2': true,
          },
          '/v1/builtin-skill-settings' => {
            'settings': {
              for (final id in [
                'create-skill',
                'conversation-notes',
                'note-visualize',
                'find-skills',
                'memory-management',
                'context-compression',
                'skill-installer',
              ])
                id: true,
            },
            'menu_overrides': overrides.toList(),
          },
          '/v1/mcp/connections' => {
            'items': [
              {'id': 'demo', 'name': '飞书', 'status': 'ready', 'tool_count': 1},
            ],
          },
          '/v1/capabilities' => {
            'items': [
              {
                'id': 'demo',
                'name': '校对',
                'kind': 'skill',
                'cloud_revision': 1,
                'current_version_id': 'v1',
                'versions': [
                  {'id': 'v1', 'content': 'test'},
                ],
              },
            ],
          },
          _ => {'items': []},
        };
        return http.Response(
          jsonEncode(data),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      });
      addTearDown(client.close);
      final cloud = CapabilityCloudSync.forTesting(client);
      final second = CapabilityCloudSync.forTesting(client);
      Map<String, Object?>? selected;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: SkillsPluginsComposerControls(
                cloud: cloud,
                isReadingSpace: true,
                isSignedIn: true,
                onOpenMenu: () {},
                onOpenMarket: () {},
                contextSnapshot: 'branch-one',
                onCompressContext: () async {
                  expect(
                    await cloud.compressContext('branch-one'),
                    'branch-two',
                  );
                },
                onCapabilitySelected: (value) => selected = value,
                onDrawingSelected: () {},
                onSaveReviewDraft: (_) async {},
                onReviseReviewDraft: (_) async {},
                onDismissReviewDraft: () {},
                onDeleteReviewDraft: (_) async {},
                composer: const SizedBox(height: 72, width: double.infinity),
              ),
            ),
          ),
        ),
      );
      final tools = find.byWidgetPredicate(
        (w) => w is ComposerActionCapsule && w.label == '工具',
      );
      Future<void> tap(Finder finder) async {
        await tester.ensureVisible(finder);
        await tester.tap(finder);
        await tester.pumpAndSettle();
      }

      await tap(tools);
      List<String> menuLabels() => tester
          .widget<ComposerMenuPanel>(find.byType(ComposerMenuPanel))
          .groups
          .expand((g) => g.items.map((item) => item.title))
          .toList();
      expect(menuLabels(), ['创建工具', '创建可视化', '超级笔记', '绘图']);
      await tap(find.byTooltip('关闭菜单'));
      await second.loadBuiltinSkillSettings();
      for (final item in [
        'builtin:find-skills',
        'builtin:memory-management',
        'builtin:context-compression',
        'builtin:skill-installer',
        'cap:demo',
        'mcp:demo',
      ]) {
        await second.setToolVisible(item, true);
      }
      await tap(tools);
      expect(menuLabels(), [
        '创建工具',
        '创建可视化',
        '超级笔记',
        '上下文压缩',
        '绘图',
        'Find Skills',
        '记忆管理',
        'Skill Installer',
        '校对',
        '飞书',
      ]);
      expect(find.text('笔记编辑器'), findsNothing);
      // Verify the actual layout of each source, including rows below the fold.
      for (final phone in [true, false]) {
        tester.view.physicalSize = phone
            ? const Size(360, 804)
            : const Size(800, 1280);
        await tester.pumpAndSettle();
        final panel = find.byType(ComposerMenuPanel);
        final scrollable = find.descendant(
          of: panel,
          matching: find.byWidgetPredicate(
            (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
          ),
        );
        final items = tester
            .widget<ComposerMenuPanel>(panel)
            .groups
            .expand((g) => g.items);
        for (final item in items) {
          await tester.scrollUntilVisible(
            find.byWidget(item.art),
            90,
            scrollable: scrollable,
          );
          await tester.pumpAndSettle();
          final art = tester.getSize(find.byWidget(item.art));
          final title = tester.widget<Text>(find.text(item.title));
          if (phone) {
            expect(art, const Size.square(24), reason: item.title);
            expect(title.style?.fontSize, 13, reason: item.title);
            if (item.detail.isNotEmpty) {
              final name = tester.getRect(find.text(item.title));
              final detail = tester.getRect(
                find.descendant(
                  of: find.byKey(ValueKey(item.id)),
                  matching: find.text(item.detail),
                ),
              );
              expect(
                detail.left - name.right,
                closeTo(7, .1),
                reason: item.title,
              );
            }
            expect(
              tester.getSize(find.byKey(ValueKey(item.id))).height,
              40,
              reason: item.title,
            );
            if (item.title == '上下文压缩') {
              final ring = find.descendant(
                of: find.byWidget(item.art),
                matching: find.byType(CircularProgressIndicator),
              );
              expect(tester.getSize(ring), const Size.square(18));
              expect(
                tester.getCenter(ring),
                tester.getCenter(find.byWidget(item.art)),
              );
            }
          } else {
            expect(title.style?.fontSize, 15.5);
            if (item.title == '创建工具') expect(art, const Size.square(32));
            if (item.title == 'Find Skills') expect(art, const Size.square(30));
          }
        }
        await tester.drag(scrollable, const Offset(0, 1000));
        await tester.pumpAndSettle();
      }
      await tap(find.text('超级笔记'));
      expect(selected, {
        'type': 'builtin_skill',
        'id': 'conversation-notes',
        'name': '超级笔记',
      });
      await second.loadBuiltinSkillSettings();
      for (final item in [
        'builtin:conversation-notes',
        'builtin:find-skills',
        'builtin:memory-management',
        'builtin:context-compression',
        'cap:demo',
        'mcp:demo',
      ]) {
        await second.setToolVisible(item, false);
      }
      await tap(tools);
      expect(menuLabels(), ['创建工具', '创建可视化', '绘图', 'Skill Installer']);
      expect(find.text('创建可视化'), findsOneWidget);
      expect(find.text('Skill Installer'), findsOneWidget);
      await cloud.requireBuiltinSkillEnabled('conversation-notes', '超级笔记');
      expect((await cloud.listMcpConnections()).single.isUsable, isTrue);
      expect((await cloud.refreshCapabilityRecords()).single.enabled, isTrue);
      reject = true;
      await expectLater(
        cloud.setToolVisible('mcp:demo', true),
        throwsA(isA<StateError>()),
      );
      expect(cloud.menuOverrides.value, isNot(contains('mcp:demo')));
      reject = false;
      await tap(find.byTooltip('搜索工具'));
      await tester.enterText(find.byType(TextField), '超级笔记');
      await tester.pumpAndSettle();
      expect(find.text('没有找到相关内容'), findsOneWidget);
      await tap(find.byTooltip('关闭菜单'));
      await second.setToolVisible('builtin:find-skills', true);
      await tap(tools);
      await tap(find.text('Find Skills'));
      expect(selected, {
        'type': 'builtin_skill',
        'id': 'find-skills',
        'name': 'Find Skills',
      });
      await second.setToolVisible('builtin:context-compression', true);
      await tap(tools);
      expect(find.text('已用 29%'), findsOneWidget);
      expect(compressions, 0);
      await tap(find.text('上下文压缩'));
      expect(compressions, 1);
      expect(selected?['id'], 'find-skills');
      expect(find.byType(ComposerMenuPanel), findsNothing);

      usagePercent = .3;
      await tap(tools);
      expect(find.text('已用 <1%'), findsOneWidget);
      expect(find.text('占用达到 10% 后可压缩'), findsOneWidget);
      await tester.tap(find.text('上下文压缩'));
      await tester.pump();
      expect(compressions, 1);
      expect(find.byType(ComposerMenuPanel), findsOneWidget);
    },
  );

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
    final draft = CapabilityTagTextController()..text = '整理课堂要点';
    addTearDown(draft.dispose);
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
                onCapabilitySelected: (value) {
                  selected = value;
                  expect(draft.insertCapability(value), isTrue);
                },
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
    expect(find.text('已停用'), findsNothing);
    expect(find.text('创建工具'), findsNothing);
    expect(selected, isNull);
    settings.value = prior;
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('超级笔记'),
      80,
      scrollable: find.descendant(
        of: panel,
        matching: find.byWidgetPredicate(
          (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
        ),
      ),
    );
    await tester.ensureVisible(find.text('创建工具'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('创建工具'));
    await tester.pumpAndSettle();
    expect(selected, {
      'type': 'builtin_skill',
      'id': 'create-skill',
      'name': '创建工具',
    });
    expect(panel, findsNothing);
    await tester.tap(skills);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('超级笔记'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('超级笔记'));
    await tester.pumpAndSettle();
    expect(panel, findsNothing);
    expect(draft.messageText, '整理课堂要点');
    expect(
      CapabilityTagTextController.submittedLabels(
        draft.messageText,
        draft.messageMetadata(),
      ),
      ['创建工具', '超级笔记'],
    );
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
      matching: find.byWidgetPredicate(
        (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
      ),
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
    await tester.scrollUntilVisible(
      find.text('登录后可使用连接器'),
      100,
      scrollable: scroll,
    );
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
