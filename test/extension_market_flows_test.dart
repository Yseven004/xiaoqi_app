import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xiaoqi_app/config/release.dart';
import 'package:xiaoqi_app/features/capabilities/data/capability_cloud_sync.dart';
import 'package:xiaoqi_app/features/capabilities/data/capability_models.dart';
import 'package:xiaoqi_app/features/capabilities/data/capability_store.dart';
import 'package:xiaoqi_app/features/capabilities/presentation/market_ui.dart';
import 'package:xiaoqi_app/features/capabilities/presentation/skill_presentation.dart';
import 'package:xiaoqi_app/pages/extension_market_page.dart';
import 'package:xiaoqi_app/widgets/learning_controls.dart';
import 'package:xiaoqi_app/widgets/horizontal_fade_text.dart';
import 'package:xiaoqi_app/widgets/pi_activity.dart';
import 'package:xiaoqi_app/widgets/pi_mascot.dart';

const _skill = {
  'kind': 'skill',
  'id': 'review',
  'name': '书摘复习卡',
  'description': '用书摘复习',
  'cloud_revision': 1,
  'current_version_id': 'v1',
  'versions': [
    {'id': 'v1', 'content': '# 复习卡'},
  ],
  'presentation': {
    'examples': ['选一句话做一道题。'],
    'introduction': '写下一个问题。',
  },
};

Future<void> _open(
  WidgetTester tester, {
  Map<String, dynamic>? Function(http.Request request)? respond,
  ValueChanged<ExtensionChatRequest?>? returned,
  Size size = const Size(740, 960),
  Uri? coldReturn,
  Map<String, dynamic>? pendingLogin,
  String? pendingAttemptId,
  List<String>? launchedUrls,
}) async {
  SharedPreferences.setMockInitialValues({});
  FlutterSecureStorage.setMockInitialValues({
    'xiaoqi.capabilities.device_token.v1': 'test-token',
    'xiaoqi.auth.method.v1': 'email',
    'xiaoqi.auth.email.v1': 'reader@example.test',
  });
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(
    const MethodChannel('com.llfbandit.app_links/events'),
    (_) async => null,
  );
  if (launchedUrls != null) {
    const launchChannel = MethodChannel('plugins.flutter.io/url_launcher');
    messenger.setMockMethodCallHandler(launchChannel, (call) async {
      launchedUrls.add((call.arguments as Map)['url'] as String);
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(launchChannel, null));
  }
  final mock = MockClient((request) async {
    final value =
        respond?.call(request) ??
        switch (request.url.path) {
          '/health' => {
            'release_id': releaseId,
            'api_contract_version': apiContractVersion,
            'capability_market_v2': true,
            'capability_retained_versions': true,
            'capability_mcp_visibility': true,
          },
          '/v1/capabilities' => {
            'items': [_skill],
          },
          '/v1/builtin-skill-settings' => {
            'settings': {'create-skill': true},
          },
          _ => {'items': []},
        };
    return http.Response(
      jsonEncode(value),
      value['_status'] as int? ?? 200,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );
  });
  addTearDown(mock.close);
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  final cloud = CapabilityCloudSync.forTesting(mock);
  if (pendingLogin != null) {
    await CapabilityStore.instance.rememberMcpLogin(
      'reader@example.test',
      McpConnectionRecord.fromJson(pendingLogin),
      attemptId: pendingAttemptId,
    );
  }
  final page = coldReturn == null
      ? ExtensionMarketPage(cloud: cloud)
      : (await marketForMcpReturn(coldReturn, cloud: cloud))!;
  final app = MaterialApp(
    debugShowCheckedModeBanner: false,
    home: Scaffold(
      body: Builder(
        builder: (context) => TextButton(
          onPressed: () async {
            final value = await Navigator.of(context)
                .push<ExtensionChatRequest>(
                  MaterialPageRoute(builder: (_) => page),
                );
            returned?.call(value);
          },
          child: const Text('打开市场'),
        ),
      ),
    ),
  );
  await tester.pumpWidget(app);
  await tester.tap(find.text('打开市场'));
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void main() {
  const catalog = {
    'id': 'docs',
    'name': '云文档',
    'description': '搜索并阅读已授权的文档。',
    'status': 'verified',
    'auth_mode': 'oauth',
  };
  const pending = {
    'name': '云文档',
    'auth_mode': 'oauth',
    'catalog_id': 'docs',
    'id': 'pending',
    'status': 'needs_login',
    'url': 'https://service.example/mcp',
    'revision': 1,
  };

  testWidgets('手机市场复用知识库控件并保持单列，平板保留双列和原尺寸', (tester) async {
    await _open(tester, size: const Size(390, 900));
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await _tap(tester, find.text('我的'));
    await _tap(tester, find.text('官方内置'));
    final title = find.text('市场').first;
    final first = find.text('超级笔记');
    final second = find.text('超级阅读插件');
    for (final (width, scale, icon, name, paired) in [
      (320.0, 1.0, 32.0, 14.0, false),
      (360.0, 1.0, 32.0, 14.0, false),
      (412.0, 1.0, 32.0, 14.0, false),
      (360.0, 1.35, 32.0, 14.0, false),
      (600.0, 1.0, 40.0, 15.0, true),
      (800.0, 1.0, 40.0, 15.0, true),
    ]) {
      tester.view.physicalSize = Size(width, 1100);
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      await tester.pumpAndSettle();
      final phone = width < 600;
      expect(tester.takeException(), isNull);
      expect(
        find.byType(LearningAction),
        phone ? findsOneWidget : findsNothing,
      );
      expect(
        find.byType(LearningSearch),
        phone ? findsOneWidget : findsNothing,
      );
      expect(tester.widget<Text>(title).style!.fontSize, phone ? 18 : 21);
      expect(tester.widget<Text>(first).style!.fontSize, name);
      for (final tab in [find.text('市场').last, find.text('我的')]) {
        expect(tester.widget<Text>(tab).style!.fontSize, phone ? 17 : 19);
      }
      expect(
        tester
            .renderObject<RenderParagraph>(find.text('插件'))
            .text
            .style!
            .fontSize,
        phone ? 14 : 17,
      );
      expect(
        tester.getSize(find.byType(SkillPresentationIcon).first),
        Size.square(icon),
      );
      expect(tester.getCenter(first).dy == tester.getCenter(second).dy, paired);
      if (phone) {
        expect(tester.getTopLeft(title).dx, 48);
        final segment = tester.getRect(find.text('插件'));
        if (scale == 1) {
          expect(segment.center.dy, closeTo(tester.getCenter(title).dy, 2));
          expect(segment.left, greaterThan(tester.getTopRight(title).dx));
          expect(
            segment.right,
            lessThan(tester.getTopLeft(find.text('添加')).dx),
          );
        } else {
          expect(segment.top, greaterThan(tester.getBottomLeft(title).dy));
        }
        expect(
          tester.getSize(find.byType(MarketRowSwitch).first).height,
          greaterThanOrEqualTo(48),
        );
      }
    }
    tester.view.physicalSize = const Size(390, 900);
    await tester.pumpAndSettle();
    await _tap(tester, find.text('技能'));
    expect(
      tester.getCenter(find.text('Find Skills')).dy,
      lessThan(tester.getCenter(find.text('Skill Installer')).dy),
    );
    expect(
      tester.getSize(find.byType(SkillPresentationIcon).first),
      const Size.square(32),
    );
    await tester.enterText(find.byType(TextField), 'Installer');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(find.text('Find Skills'), findsNothing);
    await _tap(tester, find.byTooltip('清除搜索'));
    expect(find.text('Find Skills'), findsOneWidget);
  });

  testWidgets(
    'legacy catalog and ready installations omit only the retired built-in',
    (tester) async {
      await _open(
        tester,
        respond: (req) => switch (req.url.path) {
          '/v1/mcp/catalog' => {
            'items': [
              {...catalog, 'id': 'feishu', 'name': '飞书'},
              catalog,
            ],
          },
          '/v1/mcp/connections' => {
            'items': [
              {
                ...pending,
                'name': '飞书',
                'catalog_id': 'feishu',
                'status': 'ready',
                'tool_count': 1,
                'has_connected': true,
              },
              {
                ...pending,
                'id': 'custom',
                'name': '自建飞书',
                'catalog_id': null,
                'status': 'ready',
                'tool_count': 1,
                'has_connected': true,
              },
            ],
          },
          _ => null,
        },
      );
      expect(find.text('飞书'), findsNothing);
      expect(find.text('云文档'), findsOneWidget);
      await _tap(tester, find.text('我的'));
      expect(find.text('飞书'), findsNothing);
      expect(find.text('自建飞书'), findsOneWidget);
    },
  );

  testWidgets(
    'two-column market shows only the connect action for fresh and unfinished MCPs',
    (tester) async {
      await _open(
        tester,
        size: const Size(800, 1280),
        respond: (request) => switch (request.url.path) {
          '/v1/mcp/catalog' => {
            'items': [
              {
                ...catalog,
                'id': 'github-repositories-readonly',
                'name': 'GitHub MCP',
              },
              catalog,
            ],
          },
          '/v1/mcp/connections' => {
            'items': [pending],
          },
          _ => null,
        },
      );
      expect(
        tester.getCenter(find.text('GitHub MCP')).dy,
        tester.getCenter(find.text('云文档')).dy,
      );
      expect(find.text('连接'), findsNWidgets(2));
      for (final status in ['待连接', '未连接', '待授权']) {
        expect(find.textContaining(status), findsNothing);
      }
      await _tap(tester, find.text('我的'));
      expect(find.text('还没有插件'), findsOneWidget);
      expect(find.text('云文档'), findsNothing);
    },
  );

  testWidgets('first login failure can retry without adding a personal row', (
    tester,
  ) async {
    var saved = false;
    var attempts = 0;
    await _open(
      tester,
      respond: (req) {
        switch (req.url.path) {
          case '/v1/mcp/catalog':
            return {
              'items': [catalog],
            };
          case '/v1/mcp/connections':
            return {
              'items': [if (saved) pending],
            };
          case '/v1/mcp/installations':
            saved = true;
            return {'connection': pending};
          case '/v1/mcp/installations/pending/login':
            attempts++;
            return {};
          default:
            return null;
        }
      },
    );
    await _tap(tester, find.text('连接'));
    expect(find.textContaining('未取得有效的授权页面'), findsOneWidget);
    await _tap(tester, find.text('取消'));
    expect(find.text('待连接'), findsNothing);
    expect(find.text('重试'), findsOneWidget);
    await _tap(tester, find.text('重试'));
    expect(attempts, 2);
    await _tap(tester, find.text('取消'));
    await _tap(tester, find.text('我的'));
    expect(find.text('云文档'), findsNothing);
    expect(find.text('还没有插件'), findsOneWidget);
    expect(
      tester.widget<PiMascot>(find.byType(PiMascot)).activity.pose,
      PiPose.box,
    );
  });

  testWidgets(
    'a broken connection remains manageable until uninstall, never after a new failed attempt',
    (tester) async {
      var deleted = false;
      var reinstalled = false;
      await _open(
        tester,
        respond: (req) {
          switch (req.url.path) {
            case '/v1/mcp/catalog':
              return {
                'items': [catalog],
              };
            case '/v1/mcp/connections':
              return {
                'items': [
                  if (!deleted)
                    {...pending, 'status': 'failed', 'has_connected': true},
                  if (reinstalled) {...pending, 'id': 'new'},
                ],
              };
            case '/v1/mcp/connections/pending':
              expect(req.method, 'DELETE');
              deleted = true;
              return {'ok': true};
            case '/v1/mcp/installations':
              reinstalled = true;
              return {
                'connection': {...pending, 'id': 'new'},
              };
            default:
              return null;
          }
        },
      );
      expect(find.text('重新连接'), findsOneWidget);
      await _tap(tester, find.text('我的'));
      expect(find.text('重新连接'), findsOneWidget);
      expect(find.text('搜索并阅读已授权的文档。'), findsOneWidget);
      await _tap(tester, find.text('云文档'));
      await _tap(tester, find.byTooltip('更多操作'));
      await _tap(tester, find.text('卸载'));
      await _tap(tester, find.text('卸载'));
      expect(deleted, isTrue);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('云文档'), findsNothing);
      await _tap(tester, find.text('市场').last);
      await _tap(tester, find.text('连接'));
      await _tap(tester, find.text('取消'));
      await _tap(tester, find.text('我的'));
      expect(reinstalled, isTrue);
      expect(find.text('还没有插件'), findsOneWidget);
      expect(find.text('云文档'), findsNothing);
    },
  );

  test('signing out during a contract check stops an MCP uninstall', () async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({
      'xiaoqi.capabilities.device_token.v1': 'test-token',
      'xiaoqi.auth.method.v1': 'email',
      'xiaoqi.auth.email.v1': 'reader@example.test',
    });
    final checking = Completer<void>();
    final release = Completer<void>();
    final deleted = <String>[];
    final client = MockClient((request) async {
      if (request.method == 'DELETE') deleted.add(request.url.path);
      if (request.url.path == '/health') {
        checking.complete();
        await release.future;
      }
      return http.Response(
        jsonEncode({
          'release_id': releaseId,
          'api_contract_version': apiContractVersion,
        }),
        200,
        headers: {'content-type': 'application/json'},
      );
    });
    addTearDown(client.close);
    final cloud = CapabilityCloudSync.forTesting(client);
    final result = expectLater(
      cloud.deleteMcpConnection('pending'),
      throwsStateError,
    );
    await checking.future;
    await cloud.signOut();
    release.complete();
    await result;
    expect(deleted, ['/v1/auth/session']);
  });

  test(
    'a delayed legacy read cannot restore success after uninstall',
    () async {
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({
        'xiaoqi.capabilities.device_token.v1': 'test-token',
        'xiaoqi.auth.method.v1': 'email',
        'xiaoqi.auth.email.v1': 'reader@example.test',
      });
      final started = Completer<void>();
      final release = Completer<void>();
      var reinstalled = false;
      final client = MockClient((request) async {
        http.Response json(Map value) => http.Response(
          jsonEncode(value),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
        if (request.url.path == '/health') {
          return json({
            'release_id': releaseId,
            'api_contract_version': apiContractVersion,
          });
        }
        if (request.method == 'DELETE') return json({'ok': true});
        if (!started.isCompleted) {
          started.complete();
          await release.future;
          return json({
            'items': [
              {...pending, 'status': 'ready', 'tool_count': 2},
            ],
          });
        }
        return json({
          'items': [if (reinstalled) pending],
        });
      });
      addTearDown(client.close);
      final cloud = CapabilityCloudSync.forTesting(client);
      final oldRead = cloud.listMcpConnections();
      await started.future;
      await cloud.deleteMcpConnection('pending');
      expect(await cloud.listMcpConnections(), isEmpty);
      release.complete();
      expect(await oldRead, isEmpty);
      reinstalled = true;
      cloud.invalidateMarketCache('connections');
      expect((await cloud.listMcpConnections()).single.hasConnected, isFalse);
    },
  );

  test(
    'legacy success evidence is scoped to owner and connection instance',
    () async {
      SharedPreferences.setMockInitialValues({});
      final store = CapabilityStore.instance;
      final first = {
        ...pending,
        'status': 'ready',
        'tool_count': 1,
        'created_at': 'a',
      };
      final failed = {...pending, 'status': 'failed', 'created_at': 'a'};
      Future<McpConnectionRecord> read(String owner, Map item) async =>
          (await store.legacyMcpConnections(owner, [item])).single;
      expect((await read('a', first)).isUsable, isTrue);
      expect((await read('a', failed)).hasConnected, isTrue);
      expect(
        (await read('a', {...failed, 'has_connected': false})).hasConnected,
        isFalse,
      );
      await read('a', first);
      expect((await read('b', failed)).hasConnected, isFalse);
      expect(
        (await read('a', {...failed, 'created_at': 'b'})).hasConnected,
        isFalse,
      );
      await read('a', first);
      await store.legacyMcpConnections('a', []);
      expect((await read('a', failed)).hasConnected, isFalse);
    },
  );

  testWidgets(
    'MCP visibility changes keep connection, credentials and market status intact',
    (tester) async {
      final writes = <Map>[];
      final overrides = <String>{};
      await _open(
        tester,
        respond: (req) {
          if (req.method != 'GET') {
            expect(req.url.path, '/v1/builtin-skill-settings');
            final body = jsonDecode(req.body) as Map;
            writes.add(body);
            if (body['visible'] == false) {
              overrides.remove(body['menu_item']);
            } else {
              overrides.add(body['menu_item'] as String);
            }
          }
          return switch (req.url.path) {
            '/v1/mcp/catalog' => {
              'items': [catalog],
            },
            '/v1/mcp/connections' => {
              'items': [
                {...pending, 'status': 'ready', 'tool_count': 1},
              ],
            },
            '/v1/builtin-skill-settings' => {
              'settings': {},
              'menu_overrides': overrides.toList(),
            },
            _ => null,
          };
        },
      );
      expect(find.text('已连接'), findsOneWidget);
      await _tap(tester, find.text('我的'));
      final toggle = find.bySemanticsLabel('在工具弹窗显示云文档');
      await _tap(tester, toggle);
      expect(writes, [
        {'menu_item': 'mcp:pending', 'visible': true},
      ]);
      expect(find.text('云文档'), findsOneWidget);
      await _tap(tester, find.text('市场').last);
      await _tap(tester, find.text('已连接'));
      await _tap(tester, find.byTooltip('更多操作'));
      expect(find.text('停用'), findsNothing);
      await _tap(tester, find.text('从工具弹窗隐藏'));
      expect(writes.last, {'menu_item': 'mcp:pending', 'visible': false});
      expect(overrides, isEmpty);
    },
  );

  testWidgets('手机和平板的长示例独立横滑，点击仍带入完整原文', (tester) async {
    final long = List.filled(8, '摘出这一章的重点并说明每个观点的依据。').join();
    ExtensionChatRequest? request;
    await _open(
      tester,
      size: const Size(360, 800),
      returned: (value) => request = value,
      respond: (req) => req.url.path == '/v1/capabilities'
          ? {
              'items': [
                {
                  ..._skill,
                  'presentation': {
                    'examples': [long, '第二条示例', '第三条示例'],
                  },
                },
              ],
            }
          : null,
    );
    await _tap(tester, find.text('我的'));
    await _tap(tester, find.text('技能'));
    await _tap(tester, find.text('书摘复习卡'));
    for (final width in [360.0, 800.0]) {
      tester.view.physicalSize = Size(width, 1100);
      await tester.pumpAndSettle();
      expect(find.byType(HorizontalFadeText), findsNWidgets(3));
      final text = find.text(long);
      expect(tester.widget<Text>(text).maxLines, 1);
      final first = find.byType(HorizontalFadeText).first;
      final second = find.text('第二条示例');
      final top = tester.getTopLeft(text);
      final next = tester.getTopLeft(second);
      await tester.drag(first, const Offset(-140, 0));
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(text).dx, lessThan(top.dx));
      expect(tester.getTopLeft(text).dy, top.dy);
      expect(tester.getTopLeft(second), next);
      expect(request, isNull);
      await tester.drag(first, const Offset(2400, 0));
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(text).dx, closeTo(top.dx, 0.1));
    }
    await tester.tap(find.byType(HorizontalFadeText).first);
    await tester.pumpAndSettle();
    expect(request?.prompt, long);
  });

  testWidgets(
    'the add menu leaves space for three actions on tablet and phone',
    (tester) async {
      await _open(tester);
      void checkButton(String label) {
        final ink = tester.widget<InkWell>(
          find
              .ancestor(of: find.text(label), matching: find.byType(InkWell))
              .first,
        );
        expect(
          ink.overlayColor!.resolve({WidgetState.pressed}),
          Colors.transparent,
        );
        expect(
          ink.overlayColor!.resolve({WidgetState.hovered}),
          Colors.transparent,
        );
        expect(
          ink.overlayColor!.resolve({WidgetState.focused})?.a,
          greaterThan(0),
        );
        expect(ink.splashFactory, NoSplash.splashFactory);
      }

      checkButton('添加');
      await _tap(tester, find.text('添加'));
      final dialogTheme = Theme.of(tester.element(find.text('导入插件或技能')));
      expect(dialogTheme.splashFactory, NoSplash.splashFactory);
      expect(dialogTheme.highlightColor, Colors.transparent);
      Finder panel() => find
          .descendant(of: find.byType(Dialog), matching: find.byType(Stack))
          .first;
      for (final (width, height, dialogWidth) in [
        (800.0, 1280.0, 488.0),
        (360.0, 720.0, 300.0),
      ]) {
        tester.view.physicalSize = Size(width, height);
        await tester.pumpAndSettle();
        expect(tester.getSize(panel()).width, dialogWidth);
        final phone = width < 600;
        expect(
          tester.getSize(panel()).height,
          phone ? inInclusiveRange(208, 260) : greaterThanOrEqualTo(328),
        );
        expect(tester.getCenter(panel()), Offset(width / 2, height / 2));
        const labels = ['接入 MCP 连接器', '导入插件或技能', '让 π 帮我创建'];
        expect(
          tester.widget<Text>(find.text('添加工具')).textAlign,
          TextAlign.start,
        );
        for (final label in labels) {
          final tile = tester.widget<ListTile>(
            find.widgetWithText(ListTile, label),
          );
          final icon = tester.getSize(find.byWidget(tile.leading!));
          expect(icon, Size.square(phone ? 26 : 44));
          expect((tile.title! as Text).style?.fontSize, phone ? 15 : 18);
          expect((tile.trailing! as Icon).size, phone ? 18 : 22);
        }
        final options = labels
            .map(
              (label) => tester.getRect(find.widgetWithText(ListTile, label)),
            )
            .toList();
        expect(options[0].height, greaterThanOrEqualTo(phone ? 54 : 92));
        expect(
          options[1].center.dy - options[0].center.dy,
          closeTo(options[2].center.dy - options[1].center.dy, 0.1),
        );
      }
      tester.view.physicalSize = const Size(800, 1280);
      await tester.pumpAndSettle();
      await _tap(tester, find.text('导入插件或技能'));
      expect(tester.getSize(panel()).width, 432);
      checkButton('选择文件');
      checkButton('粘贴链接');
    },
  );
  testWidgets(
    'detail and editor retain cloud examples and left-aligned adjacent metadata',
    (tester) async {
      await _open(tester, size: const Size(800, 1280));
      await _tap(tester, find.text('我的'));
      await _tap(tester, find.text('官方内置'));
      await _tap(tester, find.text('MarkItDown'));
      final clouds = find.byKey(
        const ValueKey('capability-example-cloud-motion'),
      );
      void checkLayout(String button, String title) {
        expect(find.text('操作示例'), findsOneWidget);
        expect(
          tester.getCenter(find.text(title)).dx,
          closeTo(tester.view.physicalSize.width / 2, 0.5),
        );
        expect(
          tester.getSize(find.widgetWithText(FilledButton, button)).height,
          48,
        );
        expect(
          (tester.widget<Image>(clouds).image as AssetImage).assetName,
          'assets/images/market_example_clouds.webp',
        );
        for (final (label, value) in [
          ('开发者', find.text('Microsoft')),
          ('版本', find.text('MarkItDown 0.1.9')),
          ('链接', find.byIcon(Icons.language)),
        ]) {
          final dx =
              tester.getTopLeft(value).dx -
              tester.getTopRight(find.text(label)).dx;
          expect(dx, closeTo(12, 0.5));
        }
      }

      checkLayout('选择文件', '插件详情');
      expect(TickerMode.valuesOf(tester.element(clouds)).enabled, isTrue);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pumpAndSettle();
      expect(TickerMode.valuesOf(tester.element(clouds)).enabled, isFalse);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(TickerMode.valuesOf(tester.element(clouds)).enabled, isTrue);
      await _tap(tester, find.byTooltip('更多操作'));
      await _tap(tester, find.text('编辑'));
      checkLayout('保存修改', '编辑插件');
      tester.view.physicalSize = const Size(360, 720);
      await tester.pumpAndSettle();
      checkLayout('保存修改', '编辑插件');
      await _tap(tester, find.byTooltip('编辑示例 1'));
      expect(find.byType(TextField), findsOneWidget);
      await _tap(tester, find.text('取消'));
      checkLayout('选择文件', '插件详情');
    },
  );
  testWidgets(
    'detail menu is compact on phones, retains 48 dp targets and keyboard focus',
    (tester) async {
      await _open(tester, size: const Size(768, 1024));
      await _tap(tester, find.text('我的'));
      await _tap(tester, find.text('技能'));
      await _tap(tester, find.text('书摘复习卡'));
      for (final size in [const Size(768, 1024), const Size(360, 720)]) {
        tester.view.physicalSize = size;
        await tester.pumpAndSettle();
        final trigger = find.byTooltip('更多操作');
        final button = find
            .ancestor(of: trigger, matching: find.byType(IconButton))
            .first;
        final style = tester.widget<IconButton>(button).style!;
        expect(tester.getSize(button), const Size.square(48));
        expect(style.splashFactory, NoSplash.splashFactory);
        for (final state in [WidgetState.pressed, WidgetState.hovered]) {
          expect(style.overlayColor!.resolve({state}), Colors.transparent);
        }
        expect(
          style.overlayColor!.resolve({WidgetState.focused})!.a,
          greaterThan(0),
        );
        await _tap(tester, trigger);
        final edit = find.text('编辑');
        final row = find.ancestor(
          of: edit,
          matching: find.byWidgetPredicate((widget) => widget is PopupMenuItem),
        );
        final phone = size.width < 600;
        expect(tester.getSize(row), Size(phone ? 128 : 176, 48));
        final actual = tester
            .renderObject<RenderParagraph>(edit)
            .text
            .style!
            .fontSize;
        expect(
          actual,
          phone
              ? 13
              : Theme.of(tester.element(edit)).textTheme.labelLarge!.fontSize,
        );
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
      }
    },
  );
  testWidgets('paused plugins keep their listings but expose no action', (
    tester,
  ) async {
    await _open(tester);
    await _tap(tester, find.text('我的'));
    await _tap(tester, find.text('官方内置'));
    for (final name in ['网上找书', 'ISBN 扫描器']) {
      final row = find
          .ancestor(
            of: find.text(name),
            matching: find.byType(MarketCatalogRow),
          )
          .first;
      final toggle = tester.widget<MarketRowSwitch>(
        find.descendant(of: row, matching: find.byType(MarketRowSwitch)),
      );
      expect(toggle.onChanged, isNull);
      expect(toggle.value, isFalse);
      expect(
        find.descendant(of: row, matching: find.text('停用')),
        findsOneWidget,
      );
      await _tap(tester, find.text(name));
      expect(find.text('停用'), findsOneWidget);
      expect(find.text('操作示例'), findsNothing);
      expect(find.text('去知识库扫描'), findsNothing);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
    }
  });

  testWidgets('details respect system scaling and keep the tablet layout', (
    tester,
  ) async {
    await _open(
      tester,
      respond: (request) => request.url.path == '/v1/builtin-skill-settings'
          ? {
              'settings': {'create-skill': true},
              'official_tools': {...officialToolDefaults, isbnScannerId: true},
              'official_revision': 1,
            }
          : null,
    );
    await _tap(tester, find.text('我的'));
    await _tap(tester, find.text('官方内置'));
    await _tap(tester, find.text('ISBN 扫描器'));
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    for (final width in [360.0, 680.0, 800.0]) {
      tester.view.physicalSize = Size(width, 1280);
      for (final scale in [1.0, 1.2]) {
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        await tester.pumpAndSettle();
        for (final (label, phoneSize, tabletSize) in [
          ('插件详情', 16.0, 20.0),
          ('ISBN 扫描器', 16.0, 22.0),
          ('扫一扫书背的条码', 11.5, 14.0),
          ('操作示例', 14.0, 19.0),
          ('给家里的纸质书建目录时', 12.0, 15.0),
          ('整理书架时', 12.5, 15.0),
          ('去知识库扫描', 13.0, 17.0),
        ]) {
          final sp = width < 600 ? phoneSize : tabletSize;
          final paragraph = tester.renderObject<RenderParagraph>(
            find.textContaining(label),
          );
          expect(paragraph.text.style!.fontSize, sp, reason: label);
          expect(
            paragraph.textScaler.scale(sp),
            closeTo(sp * scale, 0.01),
            reason: label,
          );
        }
      }
    }
  });
  testWidgets('context compression is a shortcut without a chat action', (
    tester,
  ) async {
    ExtensionChatRequest? result;
    await _open(
      tester,
      returned: (value) => result = value,
      respond: (request) => request.url.path == '/v1/builtin-skill-settings'
          ? {
              'settings': {'context-compression': true},
            }
          : null,
    );
    await _tap(tester, find.text('我的'));
    await _tap(tester, find.text('官方内置'));
    await _tap(tester, find.text('技能'));
    await tester.enterText(find.byType(TextField), '压缩上下文');
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();
    await _tap(tester, find.widgetWithText(InkWell, '上下文压缩').last);
    expect(find.textContaining('快捷操作'), findsWidgets);
    expect(find.text('compress_context'), findsNothing);
    expect(find.text('在聊天中使用'), findsNothing);
    expect(result, isNull);
  });
  testWidgets(
    'memory skill displays all tools and sends its built-in identity',
    (tester) async {
      ExtensionChatRequest? result;
      await _open(
        tester,
        returned: (value) => result = value,
        respond: (request) => request.url.path == '/v1/builtin-skill-settings'
            ? {
                'settings': {'memory-management': true},
              }
            : null,
      );
      await _tap(tester, find.text('我的'));
      await _tap(tester, find.text('官方内置'));
      await _tap(tester, find.text('技能'));
      await tester.enterText(find.byType(TextField), '记忆管理');
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
      await _tap(tester, find.widgetWithText(InkWell, '记忆管理').last);
      for (final tool in ['recall_memory', 'update_memory', 'forget_memory']) {
        expect(find.text(tool), findsOneWidget);
      }
      await _tap(tester, find.text('update_memory'));
      expect(find.textContaining('quote'), findsWidgets);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      const prompt = '我有哪些交流偏好？';
      await _tap(tester, find.text(prompt));
      expect(result?.prompt, prompt);
      expect(result?.selection['type'], 'builtin_skill');
      expect(result?.selection['id'], 'memory-management');
    },
  );

  testWidgets(
    'a restored Super Notes example sends its exact prompt and built-in identity',
    (tester) async {
      ExtensionChatRequest? result;
      await _open(
        tester,
        returned: (value) => result = value,
        respond: (request) => request.url.path == '/v1/builtin-skill-settings'
            ? {
                'settings': {'conversation-notes': true},
              }
            : null,
      );
      await _tap(tester, find.text('我的'));
      await _tap(tester, find.text('官方内置'));
      await _tap(tester, find.text('超级笔记'));
      const prompt = '帮我列一份两天一夜的露营清单，按用途分类，存成笔记。';
      expect(find.text('在聊天中使用'), findsOneWidget);
      final pill = find
          .ancestor(of: find.text(prompt), matching: find.byType(InkWell))
          .first;
      expect(tester.widget<InkWell>(pill).customBorder, isA<StadiumBorder>());
      await _tap(tester, find.text(prompt));
      expect(result?.prompt, prompt);
      expect(result?.selection['type'], 'builtin_skill');
      expect(result?.selection['id'], 'conversation-notes');
    },
  );

  testWidgets(
    'empty personal library shows π, full group can return, search reaches collapsed items',
    (tester) async {
      await _open(tester, size: const Size(390, 745));
      expect(find.text('官方内置'), findsNothing);
      await _tap(tester, find.text('我的'));
      expect(find.text('个人'), findsOneWidget);
      expect(find.text('我的插件'), findsNothing);
      expect(find.text('已安装'), findsNothing);
      expect(find.byType(PiMascot), findsOneWidget);
      expect(find.text('查看全部'), findsNothing);
      await _tap(tester, find.text('官方内置'));
      expect(find.text('超级笔记'), findsOneWidget);
      expect(find.text('Agent 系统组件'), findsOneWidget);
      expect(find.text('查看全部'), findsNWidgets(2));
      await _tap(tester, find.text('查看全部').first);
      expect(find.text('Agent 系统组件'), findsNothing);
      expect(find.text('内置插件'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Agent 系统组件'), findsOneWidget);
      await tester.enterText(find.byType(TextField), '审核');
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
      expect(find.text('安全审核'), findsOneWidget);
      await _tap(tester, find.text('安全审核'));
      expect(find.text('π 的安全审核'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(ExtensionMarketPage), findsOneWidget);
      await _tap(tester, find.byTooltip('清除搜索'));
      await _tap(tester, find.text('技能'));
      expect(find.text('Find Skills'), findsOneWidget);
      expect(find.text('创建技能'), findsNothing);
    },
  );
  for (final personal in [false, true]) {
    for (final installed in [false, true]) {
      testWidgets(
        'personal=$personal and installed=$installed only show populated groups',
        (tester) async {
          await _open(
            tester,
            respond: (request) => request.url.path != '/v1/capabilities'
                ? null
                : {
                    'items': [
                      if (personal) {..._skill, 'origin': 'github'},
                      if (installed)
                        {
                          ..._skill,
                          'id': 'market-id',
                          'name': '来自市场',
                          'origin': 'market',
                        },
                    ],
                  },
          );
          await _tap(tester, find.text('技能'));
          await _tap(tester, find.text('我的'));
          expect(find.text('我的技能'), personal ? findsOneWidget : findsNothing);
          expect(find.text('已安装'), installed ? findsOneWidget : findsNothing);
          expect(
            find.byType(PiMascot),
            personal || installed ? findsNothing : findsOneWidget,
          );
          if (personal && installed) {
            expect(
              tester.getTopLeft(find.text('我的技能')).dy,
              lessThan(tester.getTopLeft(find.text('已安装')).dy),
            );
          }
        },
      );
    }
  }

  testWidgets(
    'repository resolution waits for the selected host and never posts source as a service',
    (tester) async {
      final requests = <Map>[];
      const endpoint = 'https://tools.example.test/mcp';
      const repo = 'https://github.com/example/tool';
      await _open(
        tester,
        respond: (request) {
          if (request.url.path != '/v1/mcp/connection-tests') return null;
          final body = jsonDecode(request.body) as Map;
          requests.add(body);
          if (body.containsKey('repository_url')) {
            return {
              'remotes': [if (body['repository_url'] == repo) endpoint],
            };
          }
          return {'status': 'needs_login', 'auth_mode': 'bearer'};
        },
      );
      await _tap(tester, find.text('添加'));
      await _tap(tester, find.text('接入 MCP 连接器'));
      await tester.enterText(
        find.byType(TextField).last,
        'https://github.com/example/source',
      );
      await _tap(tester, find.text('继续'));
      expect(find.textContaining('仓库没有声明'), findsOneWidget);
      expect(find.text('此服务需要访问令牌'), findsNothing);
      await tester.enterText(find.byType(TextField).last, repo);
      await _tap(tester, find.text('继续'));
      expect(requests.last, {'repository_url': repo});
      expect(requests, hasLength(2));
      await _tap(tester, find.text(endpoint));
      expect(requests.last['url'], endpoint);
      expect(requests.last.containsKey('bearer_token'), isFalse);
      expect(find.text('访问令牌'), findsOneWidget);
    },
  );

  const github = {
    'id': 'github-repositories-readonly',
    'name': 'GitHub MCP',
    'status': 'verified',
    'url': 'https://api.githubcopilot.com/mcp/x/repos/readonly',
    'auth_mode': 'oauth',
    'auth_methods': ['oauth'],
  };

  for (final source in ['market', 'repository', 'endpoint']) {
    testWidgets(
      'GitHub starts sign-in directly from $source, even for an older draft',
      (tester) async {
        final launched = <String>[];
        final writes = <String>[];
        await _open(
          tester,
          launchedUrls: launched,
          respond: (req) {
            if (req.method != 'GET') writes.add(req.url.path);
            return switch (req.url.path) {
              '/v1/mcp/catalog' => {
                'items': [
                  {
                    ...github,
                    'auth_methods': source == 'market'
                        ? ['oauth']
                        : ['oauth', 'bearer'],
                  },
                ],
              },
              '/v1/mcp/connections' => {
                'items': [
                  {
                    ...pending,
                    'name': github['name'],
                    'catalog_id': github['id'],
                    'url': github['url'],
                    'auth_mode': 'bearer',
                  },
                ],
              },
              '/v1/mcp/installations/pending/login' => {
                'auth_url':
                    'https://github.com/login/oauth/authorize?state=test',
              },
              _ => null,
            };
          },
        );
        if (source == 'market') {
          await _tap(tester, find.text('连接'));
        } else {
          await _tap(tester, find.text('添加'));
          await _tap(tester, find.text('接入 MCP 连接器'));
          await tester.enterText(
            find.byType(TextField).last,
            source == 'repository'
                ? 'https://github.com/github/github-mcp-server.git'
                : github['url'] as String,
          );
          await _tap(tester, find.text('继续'));
        }
        expect(launched, [
          'https://github.com/login/oauth/authorize?state=test',
        ]);
        expect(writes, ['/v1/mcp/installations/pending/login']);
        expect(find.textContaining('令牌'), findsNothing);
        expect(find.text('重新打开授权页'), findsOneWidget);
        await _tap(tester, find.text('取消'));
        await _tap(tester, find.text('我的'));
        expect(find.text('还没有插件'), findsOneWidget);
      },
    );
  }

  for (final (entry, status, message, explanation) in [
    (
      {
        'id': github['id'],
        'name': github['name'],
        'auth_mode': 'oauth',
        'status': 'verified',
      },
      503,
      'GitHub 登录尚未配置',
      'GitHub 账号授权暂未开放，请稍后重试。',
    ),
    (catalog, 400, '授权服务暂不可用', 'π 服务暂时无法获取授权链接，无需重新登录 π。'),
  ]) {
    testWidgets(
      'legacy login failure for ${entry['name']} precedes browser launch',
      (tester) async {
        final launched = <String>[];
        await _open(
          tester,
          launchedUrls: launched,
          size: const Size(360, 720),
          respond: (req) => switch (req.url.path) {
            '/v1/mcp/catalog' => {
              'items': [entry],
            },
            '/v1/mcp/installations' => {
              'connection': {
                ...pending,
                'name': entry['name'],
                'catalog_id': entry['id'],
                'url': entry['id'] == 'docs'
                    ? 'https://docs.example/mcp'
                    : github['url'],
              },
            },
            '/v1/mcp/installations/pending/login' => {
              '_status': status,
              'error': {'message': message},
            },
            _ => null,
          },
        );
        await _tap(tester, find.text('连接'));
        expect(launched, isEmpty);
        expect(find.text(explanation), findsOneWidget);
        expect(find.text('未能打开授权页，请稍后重试。'), findsNothing);
        expect(find.text('使用个人访问令牌'), findsNothing);
        await _tap(tester, find.text('知道了'));
        await _tap(tester, find.text('我的'));
        expect(find.text('还没有插件'), findsOneWidget);
      },
    );
  }

  const mixed = {
    'id': 'mixed-docs',
    'name': 'Docs MCP',
    'status': 'verified',
    'url': 'https://mixed.example/mcp',
    'auth_mode': 'oauth',
    'auth_methods': ['oauth', 'bearer'],
  };
  for (final fromMarket in [true, false]) {
    testWidgets('Docs uses the same verified PAT path, market=$fromMarket', (
      tester,
    ) async {
      final calls = <String>[];
      var installed = false, saved = false;
      Map<String, dynamic> connection() => {
        ...mixed,
        'catalog_id': mixed['id'],
        'id': 'mixed-1',
        'revision': saved ? 5 : 4,
        'status': saved ? 'ready' : 'needs_login',
        'auth_mode': saved ? 'bearer' : 'oauth',
        'has_bearer_token': saved,
        'tool_count': saved ? 1 : 0,
      };
      await _open(
        tester,
        size: fromMarket ? const Size(740, 960) : const Size(360, 720),
        respond: (req) {
          switch (req.url.path) {
            case '/v1/mcp/catalog':
              return {
                'items': [mixed],
              };
            case '/v1/mcp/installations':
              installed = true;
              return {'connection': connection()};
            case '/v1/mcp/installations/mixed-1/login':
              calls.add('login');
              return {
                '_status': 503,
                'error': {
                  'code': 'oauth_unavailable',
                  'message': 'private details',
                },
              };
            case '/v1/mcp/connection-tests':
              final body = jsonDecode(req.body) as Map;
              expect(body['id'], 'mixed-1');
              expect(body['url'], mixed['url']);
              calls.add('test');
              if (body['bearer_token'] == 'wrong') {
                return {
                  '_status': 400,
                  'error': {
                    'code': 'invalid_token',
                    'message': 'private details',
                  },
                };
              }
              expect(body['bearer_token'], 'valid-fixture');
              return {'status': 'preview', 'tool_count': 1};
            case '/v1/mcp/connections':
              if (req.method == 'GET') {
                return {
                  'items': [if (installed) connection()],
                };
              }
              final body = jsonDecode(req.body) as Map;
              expect(body['id'], 'mixed-1');
              expect(body['revision'], 4);
              expect(body['url'], mixed['url']);
              expect(body['bearer_token'], 'valid-fixture');
              expect(body['auth_mode'], 'bearer');
              saved = true;
              calls.add('save');
              return {'connection': connection()};
            case '/v1/mcp/connections/mixed-1/tools':
              calls.add('tools');
              return {
                'tools': [
                  {'name': 'list_commits'},
                ],
              };
          }
          return null;
        },
      );
      if (fromMarket) {
        await _tap(tester, find.text('连接'));
      } else {
        await _tap(tester, find.text('添加'));
        await _tap(tester, find.text('接入 MCP 连接器'));
        await tester.enterText(
          find.byType(TextField).last,
          mixed['url'] as String,
        );
        await _tap(tester, find.text('继续'));
      }
      expect(calls, isEmpty);
      expect(find.text('用 Docs 账号授权'), findsOneWidget);
      if (fromMarket) {
        await _tap(tester, find.text('用 Docs 账号授权'));
        expect(find.text('账号授权暂不可用'), findsOneWidget);
        expect(find.textContaining('登录 π'), findsNothing);
      }
      await _tap(tester, find.text('使用访问令牌'));
      expect(find.text('mixed.example'), findsOneWidget);
      expect(find.text('如何获取令牌'), findsNothing);
      final field = find.byType(TextField).last;
      expect(tester.widget<TextField>(field).obscureText, isTrue);
      await tester.enterText(field, 'wrong');
      await _tap(tester, find.text('验证并连接'));
      expect(saved, isFalse);
      expect(find.text('令牌无效或已过期，请更换后重试'), findsOneWidget);
      expect(find.text('重新验证'), findsOneWidget);
      expect(find.textContaining('private details'), findsNothing);
      await tester.enterText(field, 'valid-fixture');
      await tester.pumpAndSettle();
      await _tap(tester, find.text('验证并连接'));
      expect(calls, [if (fromMarket) 'login', 'test', 'test', 'save', 'tools']);
      expect(find.text('已连接Docs MCP'), findsOneWidget);
      expect(find.text('更换连接方式'), findsOneWidget);
      expect(find.textContaining('valid-fixture'), findsNothing);
      await _tap(tester, find.text('查看已安装'));
      expect(find.bySemanticsLabel('在工具弹窗显示Docs MCP'), findsOneWidget);
    });
  }

  testWidgets(
    'Document service configuration errors never ask for a new π login or PAT',
    (tester) async {
      await _open(
        tester,
        respond: (req) => switch (req.url.path) {
          '/v1/mcp/catalog' => {
            'items': [catalog],
          },
          '/v1/mcp/installations' => {'connection': pending},
          '/v1/mcp/installations/pending/login' => {
            '_status': 400,
            'error': {'code': 'invalid_redirect_uri'},
          },
          _ => null,
        },
      );
      await _tap(tester, find.text('连接'));
      expect(find.text('云文档授权暂不可用'), findsOneWidget);
      expect(find.text('云文档未接受 π 的授权回调地址，需要更新连接配置。'), findsOneWidget);
      expect(find.textContaining('令牌'), findsNothing);
      await _tap(tester, find.text('知道了'));
      await _tap(tester, find.text('我的'));
      expect(find.text('还没有插件'), findsOneWidget);
    },
  );

  testWidgets(
    'refused authorization offers a new attempt and explicit cancel binds only its own state',
    (tester) async {
      final launched = <String>[];
      final cancelled = <Map>[];
      var logins = 0;
      await _open(
        tester,
        launchedUrls: launched,
        respond: (req) {
          switch (req.url.path) {
            case '/v1/mcp/catalog':
              return {
                'items': [catalog],
              };
            case '/v1/mcp/connections':
              return {
                'items': [pending],
              };
            case '/v1/mcp/installations/pending/login':
              logins++;
              return {
                'oauth_attempt_id': 'login-$logins',
                'auth_url':
                    'https://login.example.test/authorize?state=attempt-$logins',
              };
            case '/v1/mcp/installations/pending/login/cancel':
              cancelled.add(jsonDecode(req.body) as Map);
              return {'cancelled': true};
          }
          return null;
        },
      );
      await _tap(tester, find.text('连接'));
      await _tap(tester, find.text('重新打开授权页'));
      expect(launched, hasLength(2));
      expect(launched.first, launched.last);
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        'com.llfbandit.app_links/events',
        const StandardMethodCodec().encodeSuccessEnvelope(
          'xiaoqi://mcp/oauth?status=cancelled',
        ),
        (_) {},
      );
      await tester.pumpAndSettle();
      expect(find.text('已取消授权'), findsOneWidget);
      expect(find.text('云文档还没有加入「我的」。'), findsOneWidget);
      await _tap(tester, find.text('重新授权'));
      expect(logins, 2);
      final store = CapabilityStore.instance;
      const owner = 'reader@example.test';
      await store.clearMcpLogin(owner, 'pending', attemptId: 'login-1');
      expect((await store.pendingMcpLogin(owner))?.attemptId, 'login-2');
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(cancelled, [
        {'state': 'attempt-2'},
      ]);
      expect(
        await CapabilityStore.instance.pendingMcpLogin('reader@example.test'),
        isNull,
      );
      await _tap(tester, find.text('我的'));
      expect(find.text('还没有插件'), findsOneWidget);
    },
  );

  testWidgets(
    'failed or unknown discovery does not ask for credentials or save',
    (tester) async {
      var attempt = 0;
      await _open(
        tester,
        respond: (req) {
          if (req.url.path == '/v1/mcp/connections' && req.method == 'POST') {
            fail('unexpected save');
          }
          if (req.url.path != '/v1/mcp/connection-tests') return null;
          return switch (++attempt) {
            1 => {
              '_status': 502,
              'error': {'code': 'connection_failed'},
            },
            2 => {'status': 'needs_login', 'auth_mode': 'unknown'},
            _ => {'status': 'unavailable', 'tool_count': 0},
          };
        },
      );
      await _tap(tester, find.text('添加'));
      await _tap(tester, find.text('接入 MCP 连接器'));
      await tester.enterText(
        find.byType(TextField).last,
        'https://unknown.example/mcp',
      );
      for (final label in ['暂时无法连接该服务', '暂时无法识别授权方式', '还没有可用工具']) {
        await _tap(tester, find.text('继续'));
        expect(find.textContaining(label), findsOneWidget);
        expect(find.textContaining('令牌'), findsNothing);
        expect(find.textContaining('登录 π'), findsNothing);
      }
    },
  );

  for (final catalogId in ['github-repositories-readonly', 'docs']) {
    testWidgets('market opens the declared account flow for $catalogId', (
      tester,
    ) async {
      final launched = <String>[];
      final name = catalogId == 'docs' ? '云文档' : 'GitHub MCP';
      final catalog = {
        'id': catalogId,
        'name': name,
        'status': 'verified',
        'auth_mode': 'oauth',
        'auth_methods': ['oauth', if (catalogId != 'docs') 'bearer'],
      };
      await _open(
        tester,
        launchedUrls: launched,
        respond: (req) => switch (req.url.path) {
          '/v1/mcp/catalog' => {
            'items': [catalog],
          },
          '/v1/mcp/installations' => {
            'connection': {
              ...catalog,
              'id': 'known',
              'catalog_id': catalogId,
              'url': 'https://service.example/mcp',
              'status': 'needs_login',
            },
          },
          '/v1/mcp/installations/known/login' => {
            'auth_url': 'https://login.example.test/authorize',
          },
          _ => null,
        },
      );
      expect(find.text('新品推荐'), findsOneWidget);
      expect(tester.widget<Text>(find.text('新品推荐')).style!.fontSize, 14);
      if (catalogId == 'docs') {
        await _tap(tester, find.text('连接'));
      } else {
        await _tap(tester, find.text(name));
        await _tap(tester, find.text('连接$name'));
      }
      expect(launched, ['https://login.example.test/authorize']);
      expect(find.text('重新打开授权页'), findsOneWidget);
      expect(find.textContaining('令牌'), findsNothing);
      await _tap(tester, find.text('取消'));
    });
  }

  testWidgets(
    'add offers a single creation path and rejects unsafe links before checking',
    (tester) async {
      ExtensionChatRequest? value;
      await _open(tester, returned: (request) => value = request);
      await _tap(tester, find.text('添加'));
      await _tap(tester, find.text('导入插件或技能'));
      expect(find.text('选择文件'), findsOneWidget);
      await _tap(tester, find.text('粘贴链接'));
      await tester.enterText(
        find.byType(TextField).last,
        'http://github.com/vendor/apple',
      );
      await _tap(tester, find.text('继续'));
      expect(find.textContaining('填写公开 GitHub'), findsOneWidget);
      await _tap(tester, find.byTooltip('关闭'));
      await _tap(tester, find.text('添加'));
      await _tap(tester, find.text('接入 MCP 连接器'));
      expect(find.text('连接云文档'), findsNothing);
      expect(find.text('粘贴 MCP 服务地址或 GitHub 仓库链接'), findsOneWidget);
      await tester.enterText(
        find.byType(TextField).last,
        'https://example.test/mcp?query=1',
      );
      await _tap(tester, find.text('继续'));
      expect(find.textContaining('去掉网址中的参数'), findsOneWidget);
      expect(find.text('访问令牌'), findsNothing);
      await _tap(tester, find.byTooltip('关闭'));
      await _tap(tester, find.text('添加'));
      await _tap(tester, find.text('让 π 帮我创建'));
      expect(value?.selection['id'], 'create-skill');
      expect(value?.startNewChat, isTrue);
      expect(value?.prompt, isEmpty);
    },
  );
  testWidgets(
    'one focused detail field at a time, private settings remain local and can be reset',
    (tester) async {
      await _open(tester);
      await _tap(tester, find.text('我的'));
      await _tap(tester, find.text('官方内置'));
      await _tap(tester, find.text('超级笔记'));
      await _tap(tester, find.byTooltip('更多操作'));
      await _tap(tester, find.text('编辑'));
      expect(find.text('更换图标'), findsOneWidget);
      expect(find.byTooltip('编辑开发者'), findsNothing);
      await _tap(tester, find.byTooltip('编辑名称'));
      await tester.enterText(find.byType(TextField), '我的摘录');
      await _tap(tester, find.byTooltip('编辑简介'));
      expect(find.byType(TextField), findsOneWidget);
      expect(find.text('我的摘录'), findsOneWidget);
      await tester.enterText(find.byType(TextField), '整理我的摘录');
      await _tap(tester, find.text('保存修改'));
      expect(find.text('我的摘录'), findsOneWidget);
      expect(find.text('超级笔记'), findsOneWidget);
      final store = CapabilityStore.instance;
      expect(await store.marketAppearance('someone@example.test'), isEmpty);
      final saved = await store.marketAppearance('reader@example.test');
      expect(saved.values.single.keys.toSet(), {'title', 'short_description'});
      await _tap(tester, find.byTooltip('更多操作'));
      await _tap(tester, find.text('编辑'));
      await _tap(tester, find.text('恢复默认'));
      await _tap(tester, find.text('保存修改'));
      expect(find.text('我的摘录'), findsNothing);
      expect(await store.marketAppearance('reader@example.test'), isEmpty);
    },
  );
  testWidgets(
    'link inspection detects a skill from the plugin tab and waits before installing',
    (tester) async {
      final calls = <Map>[];
      await _open(
        tester,
        respond: (request) {
          switch (request.url.path) {
            case '/v1/capabilities/imports':
              calls.add(jsonDecode(request.body) as Map);
              return {'id': 'check'};
            case '/v1/capabilities/import-jobs/check':
              return {
                'status': 'completed',
                'inspection': {
                  'id': 'inspected',
                  'candidates': [
                    {
                      'kind': 'skill',
                      'id': 'A',
                      'name': '专注学习',
                      'status': 'supported',
                      'presentation': {
                        'display_developer': '例子作者',
                        'short_description': '按科目分组',
                        'introduction': '根据课程表整理复习内容',
                      },
                      'permissions': ['读取已选课程表'],
                    },
                  ],
                },
              };
            case '/v1/capabilities/install':
              calls.add(jsonDecode(request.body) as Map);
              return {'id': 'install'};
            case '/v1/capabilities/import-jobs/install':
              return {
                'status': 'completed',
                'record': {
                  ..._skill,
                  'id': 'test-upload',
                  'name': '专注学习',
                  'origin': 'github',
                },
              };
          }
          return null;
        },
      );
      await _tap(tester, find.text('添加'));
      await _tap(tester, find.text('导入插件或技能'));
      await _tap(tester, find.text('粘贴链接'));
      await tester.enterText(
        find.byType(TextField).last,
        'https://github.com/author/sample',
      );
      await _tap(tester, find.text('继续'));
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(calls, [
        {'url': 'https://github.com/author/sample'},
      ]);
      expect(find.text('例子作者 · 技能'), findsOneWidget);
      expect(find.text('读取已选课程表'), findsOneWidget);
      await _tap(tester, find.text('查看详情'));
      expect(find.text('根据课程表整理复习内容'), findsOneWidget);
      await _tap(tester, find.text('添加到我的技能'));
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(calls.last, {'inspection_id': 'inspected', 'candidate_id': 'A'});
      expect(find.text('技能详情'), findsOneWidget);
      expect(find.text('在聊天中使用'), findsOneWidget);
    },
  );

  testWidgets(
    'custom connection verifies actual tools and sends selected connection to composer',
    (tester) async {
      var saved = false, checked = false;
      final addresses = <String>[];
      ExtensionChatRequest? result;
      const service = {
        'id': 'test-id',
        'url': 'https://reader.example.test/mcp',
        'name': '读书会',
        'presentation': {
          'examples': ['给我列出可以访问的读书会项目。'],
        },
        'status': 'ready',
        'tool_count': 1,
        'enabled': true,
      };
      await _open(
        tester,
        returned: (value) => result = value,
        respond: (request) {
          switch (request.url.path) {
            case '/v1/mcp/connection-tests':
              addresses.add((jsonDecode(request.body) as Map)['url'] as String);
              return {
                'server_name': '读书会',
                'tool_count': 1,
                'presentation': {
                  'examples': ['预览时的临时示例'],
                },
              };
            case '/v1/mcp/connections':
              if (request.method == 'POST') {
                final data = jsonDecode(request.body) as Map;
                addresses.add(data['url'] as String);
                expect(data['name'], '读书会');
                expect(data.containsKey('presentation'), isFalse);
                expect(data['bearer_token'], isNull);
                expect(data['auth_mode'], 'none');
                saved = true;
                return {
                  'connection': {
                    ...service,
                    'status': 'connecting',
                    'tool_count': 0,
                  },
                };
              }
              return {
                'items': [if (checked) service],
              };
            case '/v1/mcp/connections/test-id/test':
              expect(saved, isTrue);
              checked = true;
              return {'connection_id': 'test-id', 'tool_count': 1};
            case '/v1/mcp/connections/test-id/tools':
              return {
                'tools': [
                  {'name': 'list_projects'},
                ],
              };
          }
          return null;
        },
      );
      await _tap(tester, find.text('添加'));
      await _tap(tester, find.text('接入 MCP 连接器'));
      expect(find.text('粘贴 MCP 服务地址或 GitHub 仓库链接'), findsOneWidget);
      await tester.enterText(
        find.byType(TextField).last,
        'https://READER.Example.TEST:443/mcp',
      );
      await _tap(tester, find.text('继续'));
      expect(addresses, [service['url'], service['url']]);
      expect(find.text('已连接读书会'), findsOneWidget);
      expect(find.text('查看我的插件'), findsOneWidget);
      expect(result, isNull);
      await _tap(tester, find.text('带入聊天'));
      expect(result?.selection['type'], 'mcp');
      expect(result?.selection['id'], 'test-id');
      expect(result?.prompt, '给我列出可以访问的读书会项目。');
    },
  );

  testWidgets(
    'official skill saves only one modified prompt, not defaults, and restores it',
    (tester) async {
      await _open(tester);
      await _tap(tester, find.text('我的'));
      await _tap(tester, find.text('官方内置'));
      await _tap(tester, find.text('技能'));
      await _tap(tester, find.text('Find Skills'));
      await _tap(tester, find.byTooltip('更多操作'));
      await _tap(tester, find.text('编辑'));
      await _tap(tester, find.byTooltip('编辑示例 2'));
      await tester.enterText(find.byType(TextField), '帮我查找能整理讲义的工具。');
      await _tap(tester, find.text('保存修改'));
      final store = CapabilityStore.instance;
      expect(
        (await store.marketAppearance('reader@example.test')).values.single,
        {
          'example_overrides': {'1': '帮我查找能整理讲义的工具。'},
        },
      );
      expect(find.textContaining('能整理讲义的工具'), findsOneWidget);
      await _tap(tester, find.byTooltip('更多操作'));
      await _tap(tester, find.text('编辑'));
      await _tap(tester, find.text('恢复默认'));
      await _tap(tester, find.text('保存修改'));
      expect(await store.marketAppearance('reader@example.test'), isEmpty);
      expect(find.textContaining('能整理讲义的工具'), findsNothing);
    },
  );

  testWidgets(
    'Document service requires a real tool directory and filters prompts by authorized tools',
    (tester) async {
      var visible = false;
      const docs = {
        'id': 'docs',
        'name': '云文档',
        'status': 'verified',
        'auth_mode': 'oauth',
      };
      const connection = {
        'id': 'connected',
        'catalog_id': 'docs',
        'name': '云文档',
        'url': 'https://docs.example.test/mcp',
        'auth_mode': 'oauth',
        'status': 'ready',
        'tool_count': 1,
      };
      await _open(
        tester,
        respond: (request) => switch (request.url.path) {
          '/v1/mcp/catalog' => {
            'items': [docs],
          },
          '/v1/mcp/connections' => {
            'items': [connection],
          },
          '/v1/mcp/connections/connected/test' => {
            'connection_id': 'connected',
            'tool_count': 1,
          },
          '/v1/mcp/connections/connected/tools' => {
            'tools': [
              if (visible) {'name': 'search-doc'},
            ],
          },
          _ => null,
        },
      );
      await _tap(tester, find.text('我的'));
      await _tap(tester, find.text('云文档'));
      await _tap(tester, find.byTooltip('更多操作'));
      await _tap(tester, find.text('连接设置'));
      expect(find.text('带入聊天'), findsNothing);
      expect(find.textContaining('还没有可用工具'), findsOneWidget);
      visible = true;
      await _tap(tester, find.text('检查连接'));
      expect(find.text('查看已安装'), findsOneWidget);
      expect(find.text('带入聊天'), findsOneWidget);
      expect(find.textContaining('搜索标题中有「读书会」'), findsOneWidget);
      await _tap(tester, find.text('查看已安装'));
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
      expect(find.text('已安装'), findsOneWidget);
      expect(find.text('我的插件'), findsNothing);
    },
  );

  testWidgets(
    'Document service checks a saved directory live and allows reauthorization without relaying OAuth data',
    (tester) async {
      final launched = <String>[];
      var revision = 7, checks = 0;
      var working = false;
      await _open(
        tester,
        launchedUrls: launched,
        respond: (request) {
          switch (request.url.path) {
            case '/v1/mcp/connections':
              return {
                'items': [
                  {
                    'id': 'connected',
                    'name': '云文档',
                    'catalog_id': 'docs',
                    'url': 'https://docs.example.test/mcp',
                    'auth_mode': 'oauth',
                    'status': 'ready',
                    'revision': revision,
                    'oauth_attempt_id': working ? 'my-login' : 'other-login',
                    'tool_count': 1,
                  },
                ],
              };
            case '/v1/mcp/connections/connected/test':
              checks++;
              return {
                'connection_id': 'connected',
                'tool_count': working ? 1 : 0,
              };
            case '/v1/mcp/installations/connected/login':
              // Another tool check can advance the revision before login.
              revision++;
              return {
                'auth_url': 'https://login.example.test/authorize',
                'revision': revision,
                'oauth_attempt_id': 'my-login',
              };
            case '/v1/mcp/connections/connected/tools':
              return {
                'tools': [
                  {'name': 'search-doc'},
                ],
              };
          }
          return null;
        },
      );
      await _tap(tester, find.text('我的'));
      await _tap(tester, find.text('云文档'));
      await _tap(tester, find.byTooltip('更多操作'));
      await _tap(tester, find.text('连接设置'));
      expect(checks, 1);
      expect(find.text('带入聊天'), findsNothing);
      await _tap(tester, find.text('重新授权'));
      expect(launched, ['https://login.example.test/authorize']);
      final store = CapabilityStore.instance;
      expect(await store.pendingMcpLogin('reader@example.test'), (
        id: 'connected',
        revision: 8,
        attemptId: 'my-login',
      ));
      expect(await store.pendingMcpLogin('other@example.test'), isNull);
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        'com.llfbandit.app_links/events',
        const StandardMethodCodec().encodeSuccessEnvelope(
          'xiaoqi://mcp/oauth?status=success&id=other',
        ),
        (_) {},
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('尚未收到新的授权'), findsOneWidget);
      expect(find.text('带入聊天'), findsNothing);
      revision++;
      await _tap(tester, find.text('检查连接'));
      expect(find.textContaining('尚未收到新的授权'), findsOneWidget);
      expect(find.text('带入聊天'), findsNothing);
      working = true;
      revision++;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(find.text('已连接云文档'), findsOneWidget);
      expect(await store.pendingMcpLogin('reader@example.test'), isNull);
      expect(find.text('重新授权'), findsOneWidget);
      expect(checks, 1);
    },
  );

  testWidgets(
    'a failed bearer connection retries stored credentials before asking for a replacement',
    (tester) async {
      var checks = 0;
      await _open(
        tester,
        respond: (request) {
          switch (request.url.path) {
            case '/v1/mcp/connections':
              expect(request.method, 'GET');
              return {
                'items': [
                  {
                    'id': 'books',
                    'name': '书目',
                    'url': 'https://books.example.test/mcp',
                    'auth_mode': 'bearer',
                    'has_bearer_token': true,
                    'has_connected': true,
                    'status': checks < 2 ? 'failed' : 'ready',
                    'tool_count': checks < 2 ? 0 : 1,
                  },
                ],
              };
            case '/v1/mcp/connections/books/test':
              if (++checks == 1) {
                return {
                  '_status': 502,
                  'error': {'code': 'connection_failed'},
                };
              }
              return {'connection_id': 'books', 'tool_count': 1};
            case '/v1/mcp/connections/books/tools':
              return {
                'tools': [
                  {'name': 'read'},
                ],
              };
            case '/v1/mcp/connection-tests':
              fail(
                'stored bearer tokens must not be sent for anonymous discovery',
              );
          }
          return null;
        },
      );
      await _tap(tester, find.text('我的'));
      await _tap(tester, find.text('重新连接'));
      expect(checks, 1);
      expect(find.textContaining('暂时无法连接该服务'), findsOneWidget);
      expect(find.text('使用访问令牌'), findsOneWidget);
      await _tap(tester, find.text('检查连接'));
      expect(checks, 2);
      expect(find.text('已连接书目'), findsOneWidget);
    },
  );

  for (final needsLogin in [true, false]) {
    testWidgets(
      'a public service requiring auth rechecks once, OAuth=$needsLogin',
      (tester) async {
        const url = 'https://club.example.test/mcp';
        const current = {
          'id': 'club',
          'name': '书社',
          'url': url,
          'auth_mode': 'none',
          'has_connected': true,
          'status': 'failed',
        };
        final operations = <String>[];
        final launched = <String>[];
        await _open(
          tester,
          launchedUrls: launched,
          respond: (request) {
            switch (request.url.path) {
              case '/v1/mcp/connections':
                if (request.method == 'GET') {
                  return {
                    'items': [
                      {...current, 'revision': operations.isEmpty ? 1 : 2},
                    ],
                  };
                }
                final body = jsonDecode(request.body) as Map;
                expect(body['id'], current['id']);
                expect(body['revision'], 2);
                expect(body['url'], url);
                expect(body['auth_mode'], 'oauth');
                expect(body['bearer_token'], isNull);
                operations.add('save');
                return {
                  'connection': {
                    ...current,
                    'auth_mode': 'oauth',
                    'status': 'needs_login',
                    'revision': 3,
                  },
                };
              case '/v1/mcp/connections/club/test':
                operations.add('test');
                return {
                  '_status': 502,
                  'error': {'code': 'auth_required'},
                };
              case '/v1/mcp/connection-tests':
                final body = jsonDecode(request.body) as Map;
                expect(body['url'], url);
                expect(body['bearer_token'], isNull);
                operations.add('preview');
                if (!needsLogin) return {'status': 'preview', 'tool_count': 1};
                return {'status': 'needs_login', 'auth_mode': 'oauth'};
              case '/v1/mcp/installations/club/login':
                operations.add('login');
                return {'auth_url': 'https://login.example.test/authorize'};
            }
            return null;
          },
        );
        await _tap(tester, find.text('我的'));
        await _tap(tester, find.text('重新连接'));
        expect(operations, [
          'test',
          'preview',
          if (needsLogin) ...['save', 'login'],
        ]);
        expect(launched, needsLogin ? hasLength(1) : isEmpty);
        expect(find.text('带入聊天'), findsNothing);
        if (!needsLogin) expect(find.text('检查连接'), findsOneWidget);
        await _tap(tester, find.text('取消'));
      },
    );
  }

  for (final dual in [true, false]) {
    testWidgets(
      'registration required only offers a declared token fallback, dual=$dual',
      (tester) async {
        const url = 'https://books.example.test/mcp';
        const draft = {
          'id': 'books',
          'name': '书目',
          'url': url,
          'auth_mode': 'oauth',
          'status': 'needs_login',
          'revision': 5,
        };
        final saves = <Map>[];
        await _open(
          tester,
          respond: (request) {
            switch (request.url.path) {
              case '/v1/mcp/connection-tests':
                return {
                  'name': '书目',
                  'status': 'needs_login',
                  'auth_methods': ['oauth', if (dual) 'bearer'],
                  'oauth_hint': 'signed-fixture',
                };
              case '/v1/mcp/connections':
                if (request.method != 'POST') {
                  return {
                    'items': [if (dual) draft],
                  };
                }
                saves.add(jsonDecode(request.body) as Map);
                return {
                  'connection': {...draft, 'revision': 6},
                };
              case '/v1/mcp/installations/books/login':
                return {
                  '_status': 503,
                  'error': {
                    'code': 'oauth_registration_required',
                    'message': 'private details',
                  },
                };
            }
            return null;
          },
        );
        await _tap(tester, find.text('添加'));
        await _tap(tester, find.text('接入 MCP 连接器'));
        await tester.enterText(find.byType(TextField).last, url);
        await _tap(tester, find.text('继续'));
        if (dual) await _tap(tester, find.text('用 书目 账号授权'));
        expect(saves.single['id'], dual ? 'books' : null);
        expect(saves.single['revision'], dual ? 5 : null);
        expect(saves.single['auth_mode'], 'oauth');
        expect(saves.single['oauth_hint'], 'signed-fixture');
        expect(saves.single['bearer_token'], isNull);
        expect(find.text('此服务需要先为 π 注册登录应用，请联系管理员。'), findsOneWidget);
        expect(find.textContaining('private details'), findsNothing);
        if (dual) {
          await _tap(tester, find.text('使用访问令牌'));
          expect(find.text('验证并连接'), findsOneWidget);
          expect(find.text('books.example.test'), findsOneWidget);
        } else {
          expect(find.textContaining('令牌'), findsNothing);
          expect(find.text('知道了'), findsOneWidget);
        }
      },
    );
  }

  for (final dual in [true, false]) {
    testWidgets(
      'cold return keeps the catalog methods for an OAuth record, dual=$dual',
      (tester) async {
        const service = {
          'id': 'books',
          'name': '书目',
          'url': 'https://books.example.test/mcp',
          'catalog_id': 'lib',
          'auth_mode': 'oauth',
          'status': 'ready',
          'has_bearer_token': true,
          'revision': 2,
          'tool_count': 1,
        };
        await _open(
          tester,
          pendingLogin: {...service, 'revision': 1},
          coldReturn: Uri.parse('xiaoqi://mcp/oauth?status=complete'),
          respond: (request) => switch (request.url.path) {
            '/v1/mcp/catalog' => {
              'items': [
                {
                  ...service,
                  'id': 'lib',
                  'status': 'verified',
                  'auth_methods': [if (dual) 'oauth', 'bearer'],
                },
              ],
            },
            '/v1/mcp/connections' => {
              'items': [service],
            },
            '/v1/mcp/connections/books/tools' => {
              'tools': [
                {'name': 'read'},
              ],
            },
            _ => null,
          },
        );
        expect(find.text('已连接书目'), findsOneWidget);
        expect(find.text('重新授权'), findsNothing);
        if (dual) await _tap(tester, find.text('更换连接方式'));
        await _tap(tester, find.text('使用访问令牌'));
        expect(find.text('验证并连接'), findsOneWidget);
      },
    );
  }

  testWidgets(
    'custom connection requesting OAuth opens login and cancel clears account hint',
    (tester) async {
      final launched = <String>[];
      Map? submitted;
      await _open(
        tester,
        launchedUrls: launched,
        respond: (request) {
          switch (request.url.path) {
            case '/v1/mcp/connection-tests':
              return {'status': 'needs_login', 'auth_mode': 'oauth'};
            case '/v1/mcp/connections':
              if (request.method != 'POST') return {'items': []};
              submitted = jsonDecode(request.body) as Map;
              return {
                'connection': {
                  'id': 'custom-auth',
                  'name': '读书会',
                  'revision': 1,
                  'url': 'https://reader.example.test/mcp',
                  'auth_mode': 'oauth',
                  'status': 'needs_login',
                },
              };
            case '/v1/mcp/installations/custom-auth/login':
              return {'auth_url': 'https://login.example.test/authorize'};
          }
          return null;
        },
      );
      await _tap(tester, find.text('添加'));
      await _tap(tester, find.text('接入 MCP 连接器'));
      expect(find.text('粘贴 MCP 服务地址或 GitHub 仓库链接'), findsOneWidget);
      await tester.enterText(
        find.byType(TextField).last,
        'https://READER.example.TEST:443/mcp',
      );
      await _tap(tester, find.text('继续'));
      expect(submitted?['url'], 'https://reader.example.test/mcp');
      expect(submitted?['auth_mode'], 'oauth');
      expect(submitted?['bearer_token'], isNull);
      expect(launched, ['https://login.example.test/authorize']);
      expect(find.text('请在读书会完成授权'), findsOneWidget);
      final store = CapabilityStore.instance;
      expect(await store.pendingMcpLogin('reader@example.test'), (
        id: 'custom-auth',
        revision: 1,
        attemptId: null,
      ));
      await _tap(tester, find.text('取消'));
      expect(await store.pendingMcpLogin('reader@example.test'), isNull);
      expect(find.text('带入聊天'), findsNothing);
    },
  );

  testWidgets(
    'retrying a custom OAuth URL uses its one pending draft and can leave an older host',
    (tester) async {
      const url = 'https://reader.example.test/mcp';
      final launched = <String>[];
      var saves = 0;
      await _open(
        tester,
        launchedUrls: launched,
        respond: (req) {
          switch (req.url.path) {
            case '/v1/mcp/connection-tests':
              return {'status': 'needs_login', 'auth_mode': 'oauth'};
            case '/v1/mcp/connections':
              if (req.method == 'POST') saves++;
              return {
                'items': [
                  {
                    'id': 'draft',
                    'url': url,
                    'auth_mode': 'oauth',
                    'name': '自定义',
                    'status': 'needs_login',
                    'revision': 5,
                  },
                  {
                    'id': 'other',
                    'url': url,
                    'auth_mode': 'oauth',
                    'name': '已保存',
                    'status': 'needs_login',
                    'has_connected': true,
                  },
                ],
              };
            case '/v1/mcp/installations/draft/login':
              return {
                'auth_url':
                    'https://reader.example.test/authorize?state=fixture',
              };
            case '/v1/mcp/installations/draft/login/cancel':
              return {'_status': 404};
          }
          return null;
        },
      );
      await _tap(tester, find.text('添加'));
      await _tap(tester, find.text('接入 MCP 连接器'));
      await tester.enterText(find.byType(TextField).last, url);
      await _tap(tester, find.text('继续'));
      expect(launched, hasLength(1));
      expect(saves, 0);
      expect(find.text('请在自定义完成授权'), findsOneWidget);
      await _tap(tester, find.text('取消'));
      expect(find.text('请在自定义完成授权'), findsNothing);
      expect(
        await CapabilityStore.instance.pendingMcpLogin('reader@example.test'),
        isNull,
      );
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'cold OAuth return uses account-local target and server tools, ignoring link identity',
    (tester) async {
      const service = {
        'id': 'intended',
        'name': '读书会',
        'auth_mode': 'oauth',
        'url': 'https://reader.example.test/mcp',
        'revision': 4,
        'status': 'ready',
        'tool_count': 1,
      };
      ExtensionChatRequest? result;
      final tools = <String>[];
      await _open(
        tester,
        pendingLogin: {...service, 'status': 'needs_login', 'revision': 3},
        coldReturn: Uri.parse('xiaoqi://mcp/oauth?id=other&status=success'),
        returned: (value) => result = value,
        respond: (request) {
          if (request.url.path == '/v1/mcp/connections') {
            return {
              'items': [
                {...service, 'id': 'other', 'name': '其他'},
                service,
              ],
            };
          }
          if (request.url.path.endsWith('/tools')) {
            tools.add(request.url.path);
            return {
              'tools': [
                {'name': 'list_projects'},
              ],
            };
          }
          return null;
        },
      );
      expect(find.text('已连接读书会'), findsOneWidget);
      expect(tools, ['/v1/mcp/connections/intended/tools']);
      expect(
        await CapabilityStore.instance.pendingMcpLogin('reader@example.test'),
        isNull,
      );
      expect(isMarketMcpReturn(Uri.parse('https://mcp/oauth')), isFalse);
      expect(isMarketMcpReturn(Uri.parse('xiaoqi://mcp/oauth/fake')), isFalse);
      await _tap(tester, find.text('带入聊天'));
      expect(result?.selection['id'], 'intended');
    },
  );

  testWidgets(
    'cold OAuth return requires this attempt even if the connection revision advanced',
    (tester) async {
      const service = {
        'id': 'shared',
        'name': '书目',
        'auth_mode': 'oauth',
        'url': 'https://books.example.test/mcp',
        'status': 'ready',
        'tool_count': 1,
      };
      var revision = 4;
      String? confirmed;
      var reads = 0;
      await _open(
        tester,
        pendingLogin: {...service, 'revision': 3, 'oauth_attempt_id': 'old'},
        pendingAttemptId: 'local',
        coldReturn: Uri.parse(
          'xiaoqi://mcp/oauth?status=success&oauth_attempt_id=local',
        ),
        respond: (request) {
          switch (request.url.path) {
            case '/v1/mcp/connections':
              return {
                'items': [
                  {
                    ...service,
                    'revision': revision,
                    'oauth_attempt_id': ?confirmed,
                  },
                ],
              };
            case '/v1/mcp/connections/shared/tools':
              reads++;
              return {
                'tools': [
                  {'name': 'search'},
                ],
              };
          }
          return null;
        },
      );
      expect(find.textContaining('尚未收到新的授权'), findsOneWidget);
      confirmed = 'other';
      revision++;
      await _tap(tester, find.text('检查连接'));
      expect(find.textContaining('尚未收到新的授权'), findsOneWidget);
      expect(find.text('带入聊天'), findsNothing);
      expect(reads, 0);
      confirmed = 'local';
      revision++;
      await _tap(tester, find.text('检查连接'));
      expect(find.text('已连接书目'), findsOneWidget);
      expect(reads, 1);
      expect(
        await CapabilityStore.instance.pendingMcpLogin('reader@example.test'),
        isNull,
      );
    },
  );

  testWidgets(
    'failed discovery after authorization retries the saved connection without another login',
    (tester) async {
      const service = {
        'id': 'retry',
        'name': '读书会',
        'auth_mode': 'oauth',
        'oauth_attempt_id': 'retry-login',
        'url': 'https://reader.example.test/mcp',
      };
      var checked = false;
      final launched = <String>[];
      await _open(
        tester,
        pendingLogin: {...service, 'status': 'needs_login', 'revision': 1},
        pendingAttemptId: 'retry-login',
        coldReturn: Uri.parse('xiaoqi://mcp/oauth?status=complete'),
        launchedUrls: launched,
        respond: (request) {
          switch (request.url.path) {
            case '/v1/mcp/connections':
              return {
                'items': [
                  {
                    ...service,
                    'revision': checked ? 3 : 2,
                    'status': checked ? 'ready' : 'failed',
                    'tool_count': checked ? 1 : 0,
                  },
                ],
              };
            case '/v1/mcp/connections/retry/test':
              checked = true;
              return {'connection_id': 'retry', 'tool_count': 1};
            case '/v1/mcp/connections/retry/tools':
              return {
                'tools': [
                  {'name': 'list_projects'},
                ],
              };
          }
          return null;
        },
      );
      expect(find.textContaining('暂时无法获取工具'), findsOneWidget);
      expect(find.text('带入聊天'), findsNothing);
      await _tap(tester, find.text('检查连接'));
      expect(find.text('已连接读书会'), findsOneWidget);
      expect(launched, isEmpty);
    },
  );

  testWidgets('浏览器操作隐藏后仍能从市场带入聊天，不需要连接 MCP', (tester) async {
    ExtensionChatRequest? returned;
    final writes = <String>[];
    await _open(
      tester,
      returned: (value) => returned = value,
      respond: (request) {
        if (request.method != 'GET') writes.add(request.url.path);
        if (request.url.path == '/v1/builtin-skill-settings') {
          return {
            'settings': {browserOperationId: true},
          };
        }
        return null;
      },
    );
    await _tap(tester, find.text('我的'));
    await _tap(tester, find.text('官方内置'));
    await _tap(tester, find.text('技能'));
    await tester.enterText(find.byType(TextField), '网页截图');
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();
    expect(find.text('浏览器操作'), findsOneWidget);
    expect(
      marketCatalogIconPath(browserOperationId),
      'assets/icons/extension_market/catalog/web-screenshot.svg',
    );
    final toggle = find.bySemanticsLabel('在工具弹窗显示浏览器操作');
    await _tap(tester, toggle);
    expect(
      await CapabilityStore.instance.menuOverrides('reader@example.test'),
      {'builtin:$browserOperationId'},
    );
    await _tap(tester, toggle);
    expect(
      await CapabilityStore.instance.menuOverrides('reader@example.test'),
      isEmpty,
    );
    await _tap(tester, find.text('浏览器操作'));
    expect(find.text('已停用'), findsNothing);
    await _tap(tester, find.text('在聊天中使用'));
    expect(returned?.selection['id'], browserOperationId);
    expect(writes, isEmpty);
  });

  testWidgets(
    'hiding a builtin leaves add and chat actions enabled on an older service',
    (tester) async {
      final writes = <String>[];
      ExtensionChatRequest? returned;
      await _open(
        tester,
        returned: (value) => returned = value,
        respond: (request) {
          if (request.method != 'GET') writes.add(request.url.path);
          return null;
        },
      );
      await _tap(tester, find.text('我的'));
      await _tap(tester, find.text('官方内置'));
      await _tap(tester, find.bySemanticsLabel('在工具弹窗显示创建工具'));
      expect(
        await CapabilityStore.instance.menuOverrides('reader@example.test'),
        {'builtin:create-skill'},
      );
      await _tap(tester, find.text('添加'));
      expect(
        tester
            .widget<ListTile>(find.widgetWithText(ListTile, '让 π 帮我创建'))
            .enabled,
        isTrue,
      );
      await _tap(tester, find.byTooltip('关闭'));
      await _tap(tester, find.text('创建工具'));
      expect(find.text('已停用'), findsNothing);
      await _tap(tester, find.text('在聊天中使用'));
      expect(returned?.selection['id'], 'create-skill');
      expect(writes, isEmpty);
    },
  );

  testWidgets(
    'older service never receives unsupported built-in notes request',
    (tester) async {
      ExtensionChatRequest? returned;
      await _open(tester, returned: (value) => returned = value);
      await _tap(tester, find.text('我的'));
      await _tap(tester, find.text('官方内置'));
      await _tap(tester, find.text('超级笔记'));
      expect(find.text('当前服务暂不支持'), findsOneWidget);
      expect(find.text('在聊天中使用'), findsNothing);
      expect(returned, isNull);
    },
  );

  testWidgets(
    'imported work requires private authorship proof and manual review',
    (tester) async {
      final calls = <Map>[];
      await _open(
        tester,
        respond: (request) {
          if (request.url.path == '/v1/capabilities') {
            return {
              'items': [
                {..._skill, 'origin': 'github'},
              ],
            };
          }
          if (!request.url.path.endsWith('/skill-market/review/publish')) {
            return null;
          }
          calls.add(jsonDecode(request.body) as Map);
          if (calls.last['preview'] == true) {
            return {
              'preview': {
                'name': '书摘复习卡',
                'author': '本人',
                'description': '通用复习',
              },
              'digest': 'preview-id',
            };
          }
          return {'status': 'pending_review'};
        },
      );
      await _tap(tester, find.text('我的'));
      await _tap(tester, find.text('技能'));
      await _tap(tester, find.text('书摘复习卡'));
      await _tap(tester, find.byTooltip('更多操作'));
      await _tap(tester, find.text('发布到市场'));
      await _tap(tester, find.text('提交审核'));
      expect(find.textContaining('500 字内'), findsOneWidget);
      expect(calls, [
        {'preview': true},
      ]);
      await tester.enterText(
        find.byKey(const ValueKey('authorship-proof')),
        '本人原创课程项目',
      );
      await _tap(tester, find.text('提交审核'));
      expect(calls.last, {
        'confirm_original': true,
        'digest': 'preview-id',
        'authorship_proof': '本人原创课程项目',
      });
      expect(find.text('已提交审核'), findsOneWidget);
    },
  );

  testWidgets('reopening a rejected submission preserves the private version', (
    tester,
  ) async {
    await _open(
      tester,
      respond: (request) {
        if (!request.url.path.endsWith('/skill-market/review/publish')) {
          return null;
        }
        expect(jsonDecode(request.body), {'preview': true});
        return {
          'status': 'rejected',
          'digest': 'denied',
          'preview': {'name': '书摘复习卡'},
        };
      },
    );
    await _tap(tester, find.text('我的'));
    await _tap(tester, find.text('技能'));
    await _tap(tester, find.text('书摘复习卡'));
    await _tap(tester, find.byTooltip('更多操作'));
    await _tap(tester, find.text('发布到市场'));
    expect(find.text('审核未通过'), findsOneWidget);
    expect(find.text('提交审核'), findsNothing);
    expect(find.textContaining('仍为个人使用'), findsOneWidget);
  });

  testWidgets('publish requires explicit submit bound to preview digest', (
    tester,
  ) async {
    final requests = <Map>[];
    await _open(
      tester,
      respond: (request) {
        if (!request.url.path.endsWith('/skill-market/review/publish')) {
          return null;
        }
        requests.add(jsonDecode(request.body) as Map);
        return requests.last['preview'] == true
            ? {
                'preview': {
                  'name': '书摘复习卡',
                  'author': '本人',
                  'description': '通用复习',
                  'permissions': ['读取选中的书摘'],
                  'files': {'SKILL.md': '公开内容'},
                },
                'digest': 'checked',
              }
            : {'status': 'pending_review'};
      },
    );
    await _tap(tester, find.text('我的'));
    await _tap(tester, find.text('技能'));
    await _tap(tester, find.text('书摘复习卡'));
    await _tap(tester, find.byTooltip('更多操作'));
    await _tap(tester, find.text('发布到市场'));
    expect(requests, [
      {'preview': true},
    ]);
    await _tap(tester, find.text('预览公开内容'));
    expect(find.text('读取选中的书摘'), findsOneWidget);
    expect(requests, hasLength(1));
    await _tap(tester, find.text('提交审核'));
    expect(requests.last, {'digest': 'checked', 'confirm_original': true});
    expect(find.text('已提交审核'), findsOneWidget);
    expect(find.text('已发布到市场'), findsNothing);
  });
}
