import 'dart:async';
import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xiaoqi_app/config/release.dart';
import 'package:xiaoqi_app/features/capabilities/data/capability_cloud_sync.dart';
import 'package:xiaoqi_app/features/capabilities/data/capability_store.dart';
import 'package:xiaoqi_app/pages/extension_market_page.dart';
import 'package:xiaoqi_app/features/capabilities/presentation/market_skill_editor.dart';
import 'package:xiaoqi_app/features/capabilities/presentation/market_ui.dart';
import 'package:xiaoqi_app/features/capabilities/presentation/skill_presentation.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('com.llfbandit.app_links/events'),
          (_) async => null,
        );
  });

  setUp(() {
    TestWidgetsFlutterBinding.ensureInitialized()
        .platformDispatcher
        .accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(
      disableAnimations: true,
    );
  });

  tearDown(() {
    TestWidgetsFlutterBinding.ensureInitialized().platformDispatcher
        .clearAccessibilityFeaturesTestValue();
  });

  test(
    'checked skill package keeps its actual name, content and binary attachment',
    () {
      const document =
          '---\nname: test-skill\ndescription: test description\n---\n\nActual instructions';
      final package = Archive()
        ..addFile(ArchiveFile.bytes('bundle/SKILL.md', utf8.encode(document)))
        ..addFile(ArchiveFile.bytes('bundle/assets/data.bin', [0, 255, 7]));
      final draft = skillDraftFromUpload(
        fileName: 'skill.zip',
        bytes: ZipEncoder().encode(package),
        root: 'bundle',
        policy: {
          'max_files': 128,
          'max_file_bytes': 2097152,
          'max_expanded_bytes': 10485760,
        },
      );
      expect(draft.name, 'test-skill');
      expect(draft.content, document);
      expect(base64Decode(draft.files['assets/data.bin']!), [0, 255, 7]);
      expect(draft.files.containsKey('SKILL.md'), isFalse);
    },
  );

  test('checked skill reader refuses traversal before creating a draft', () {
    final package = Archive()
      ..addFile(ArchiveFile.bytes('../SKILL.md', [1, 2, 3]));
    expect(
      () => skillDraftFromUpload(
        fileName: 'skill.zip',
        bytes: ZipEncoder().encode(package),
        root: '',
        policy: {
          'max_files': 128,
          'max_file_bytes': 2097152,
          'max_expanded_bytes': 10485760,
        },
      ),
      throwsFormatException,
    );
  });

  testWidgets(
    'V2 groups MCP under plugins without seeded marketplace entries',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(834, 1194));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(const MaterialApp(home: ExtensionMarketPage()));
      await tester.pump();
      expect(find.text('插件'), findsWidgets);
      expect(find.text('MCP'), findsNothing);
      expect(find.text('Scientific Agent Skills'), findsNothing);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      await tester.tap(find.text('技能'));
      await tester.tap(find.text('我的'));
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
      await tester.enterText(find.byType(TextField), 'not-found');
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('文献综述'), findsNothing);
      expect(find.byType(CircularProgressIndicator), findsNothing);
    },
  );

  testWidgets('official directory lists system components inline and retains details', (tester) async {
    await tester.binding.setSurfaceSize(const Size(760, 960));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(const MaterialApp(home: ExtensionMarketPage(initialOfficial: true)));
    await tester.pumpAndSettle();
    for (final component in const [
      'capabilities', 'ui', 'context', 'memory',
      'knowledge', 'state', 'security', 'observability',
    ]) {
      final row = find.byKey(ValueKey('agent-component-$component'));
      final toggle = find.descendant(of: row, matching: find.byType(Switch));
      expect(row, findsOneWidget);
      final switchWidget = tester.widget<Switch>(toggle);
      expect(switchWidget.value, isTrue);
      expect(switchWidget.onChanged, isNull);
    }
    final left = tester.getTopLeft(find.text('能力运行时'));
    final right = tester.getTopLeft(find.text('界面扩展'));
    expect(left.dx, lessThan(right.dx));
    expect(left.dy, right.dy);
    await tester.enterText(find.byType(TextField), 'Capability Runtime');
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('能力运行时'), findsOneWidget);
    expect(find.text('界面扩展'), findsNothing);
    await tester.tap(find.text('能力运行时'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('管理 MCP 连接'));
    await tester.pumpAndSettle();
    expect(find.text('MCP 连接'), findsOneWidget);
    expect(find.text('添加连接'), findsOneWidget);
  });

  testWidgets('MCP listings remain available when publications fail', (
    tester,
  ) async {
    FlutterSecureStorage.setMockInitialValues({
      'xiaoqi.capabilities.device_token.v1': 'test-token',
      'xiaoqi.auth.method.v1': 'email',
      'xiaoqi.auth.email.v1': 'reader@example.com',
    });
    final publications = Completer<http.Response>();
    final client = MockClient((request) async {
      final path = request.url.path;
      if (path.endsWith('/skill-market')) return publications.future;
      final body = switch (path.split('/').last) {
        'health' => {
          'release_id': releaseId,
          'api_contract_version': apiContractVersion,
        },
        'catalog' => {
          'items': [
            {'id': 'reading', 'name': '书目查询', 'status': 'ready'},
          ],
        },
        _ => {'items': []},
      };
      return http.Response(
        jsonEncode(body),
        200,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
    });
    addTearDown(client.close);
    await tester.pumpWidget(
      MaterialApp(
        home: ExtensionMarketPage(
          cloud: CapabilityCloudSync.forTesting(client),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final connector = find.text('书目查询');
    expect(connector, findsOneWidget);

    publications.complete(http.Response('{"error":"unavailable"}', 503));
    await tester.pumpAndSettle();
    expect(find.byTooltip('刷新'), findsOneWidget);
    expect(connector, findsOneWidget);

    await tester.enterText(find.byType(TextField), '书目');
    await tester.pump(const Duration(milliseconds: 300));
    expect(connector, findsOneWidget);
  });

  testWidgets(
    'market refresh counts only new stable IDs and keeps cached rows on failure',
    (tester) async {
      FlutterSecureStorage.setMockInitialValues({
        'xiaoqi.capabilities.device_token.v1': 'test-token',
        'xiaoqi.auth.method.v1': 'email',
        'xiaoqi.auth.email.v1': 'reader@example.com',
      });
      var refresh = 0;
      final respondToRefresh = Completer<void>();
      final client = MockClient((request) async {
        final path = request.url.path;
        if (path.endsWith('/skill-market')) {
          refresh++;
          if (refresh == 2) await respondToRefresh.future;
          if (refresh == 3)
            return http.Response('{"error":"unavailable"}', 503);
          return http.Response(
            jsonEncode({
              'items': [
                {
                  'id': 'same',
                  'kind': 'skill',
                  'name': '读书摘录',
                  'publication_revision': refresh,
                },
                if (refresh > 1) {'id': 'new', 'kind': 'skill', 'name': '读书周报'},
              ],
            }),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }
        return http.Response(
          jsonEncode(
            path == '/health'
                ? {
                    'release_id': releaseId,
                    'api_contract_version': apiContractVersion,
                  }
                : {'items': []},
          ),
          200,
        );
      });
      addTearDown(client.close);
      await tester.pumpWidget(
        MaterialApp(
          home: ExtensionMarketPage(
            initialKind: ExtensionKind.skill,
            cloud: CapabilityCloudSync.forTesting(client),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('读书摘录'), findsOneWidget);
      expect(find.textContaining('发现'), findsNothing);
      final refreshButton = find.byWidgetPredicate(
        (widget) => widget is IconButton && widget.tooltip == '刷新',
      );
      final refreshPosition = tester.getCenter(refreshButton);
      await tester.tap(refreshButton);
      await tester.pumpAndSettle();
      expect(find.text('正在刷新'), findsOneWidget);
      expect(tester.getCenter(refreshButton), refreshPosition);
      await tester.pump(const Duration(milliseconds: 1700));
      expect(find.text('正在刷新'), findsNothing);
      expect(tester.widget<IconButton>(refreshButton).onPressed, isNull);
      respondToRefresh.complete();
      await tester.pumpAndSettle();
      expect(find.text('发现 1 个新技能'), findsOneWidget);
      expect(find.text('读书周报'), findsOneWidget);
      expect(tester.getCenter(refreshButton), refreshPosition);
      await tester.pump(const Duration(milliseconds: 1700));
      expect(find.textContaining('发现'), findsNothing);

      await tester.tap(find.byTooltip('刷新'));
      await tester.pumpAndSettle();
      expect(find.text('刷新失败'), findsOneWidget);
      expect(find.text('读书周报'), findsOneWidget);
      expect(tester.getCenter(refreshButton), refreshPosition);
      await tester.pump(const Duration(milliseconds: 1700));
      expect(find.text('刷新失败'), findsNothing);
    },
  );

  testWidgets('failed MCP install retries the existing connection', (
    tester,
  ) async {
    FlutterSecureStorage.setMockInitialValues({
      'xiaoqi.capabilities.device_token.v1': 'test-token',
      'xiaoqi.auth.method.v1': 'email',
      'xiaoqi.auth.email.v1': 'reader@example.com',
    });
    var installs = 0;
    var reconnects = 0;
    Map<String, Object?> connection() => {
      'id': 'library-connection',
      'name': '资料检索 MCP',
      'url': 'https://library.example.test/mcp',
      'catalog_id': 'library-catalog',
      'status': reconnects > 0 ? 'ready' : 'failed',
    };
    final client = MockClient((request) async {
      final body = switch (request.url.path) {
        '/health' => {
          'release_id': releaseId,
          'api_contract_version': apiContractVersion,
        },
        '/v1/mcp/catalog' => {
          'items': [
            {'id': 'library-catalog', 'name': '资料检索 MCP', 'status': 'verified'},
          ],
        },
        '/v1/mcp/connections' => {
          'items': [if (installs > 0) connection()],
        },
        '/v1/mcp/installations' => {
          'connection': (++installs, connection()).$2,
        },
        '/v1/mcp/installations/library-connection/reconnect' => {
          'connection': (++reconnects, connection()).$2,
        },
        _ => {'items': []},
      };
      return http.Response(
        jsonEncode(body),
        200,
        headers: {'content-type': 'application/json'},
      );
    });
    addTearDown(client.close);
    await tester.pumpWidget(
      MaterialApp(
        home: ExtensionMarketPage(
          cloud: CapabilityCloudSync.forTesting(client),
        ),
      ),
    );
    await tester.pumpAndSettle();
    Finder inRow(String label) => find.descendant(
      of: find.byKey(
        ValueKey(installs == 0 ? 'library-catalog' : 'library-connection'),
      ),
      matching: find.text(label),
    );
    await tester.tap(inRow('安装'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('安装插件'));
    await tester.pumpAndSettle();
    expect(installs, 1);
    expect(inRow('已安装'), findsNothing);
    expect(inRow('连接失败，请检查网络后重试。'), findsOneWidget);
    await tester.tap(inRow('重试'));
    await tester.pumpAndSettle();
    expect(installs, 1);
    expect(reconnects, 1);
    expect(inRow('已安装'), findsOneWidget);
  });

  testWidgets(
    'market bearer MCP becomes usable after host settings and tool discovery',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(834, 1194));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      FlutterSecureStorage.setMockInitialValues({
        'xiaoqi.capabilities.device_token.v1': 'test-token',
        'xiaoqi.auth.method.v1': 'email',
        'xiaoqi.auth.email.v1': 'reader@example.com',
      });
      const endpoint = 'https://api.githubcopilot.com/mcp/x/repos/readonly';
      const token = 'fixture-personal-token';
      var installed = false;
      var saved = false;
      var ready = false;
      Map<String, Object?> connection() => {
        'id': 'github-connection',
        'name': 'GitHub MCP',
        'url': endpoint,
        'catalog_id': 'github',
        'auth_mode': 'bearer',
        'status': ready ? 'ready' : 'needs_login',
        'has_bearer_token': saved,
        'tool_count': ready ? 1 : 0,
      };
      final client = MockClient((request) async {
        final path = request.url.path;
        final Object body;
        if (path == '/health') {
          body = {
            'release_id': releaseId,
            'api_contract_version': apiContractVersion,
          };
        } else if (path.endsWith('/mcp/catalog')) {
          body = {
            'items': [
              {
                'id': 'github',
                'name': 'GitHub MCP',
                'description': '查询仓库和读取文件。',
                'auth_mode': 'bearer',
                'status': 'verified',
              },
            ],
          };
        } else if (path.endsWith('/mcp/installations')) {
          installed = true;
          body = {'connection': connection()};
        } else if (path.endsWith('/mcp/connections/github-connection/test')) {
          expect(saved, isTrue);
          ready = true;
          body = {'connection_id': 'github-connection', 'tool_count': 1};
        } else if (path.endsWith('/mcp/connections') &&
            request.method == 'POST') {
          final data = jsonDecode(request.body) as Map;
          expect(data['id'], 'github-connection');
          expect(data['url'], endpoint);
          expect(data['bearer_token'], token);
          saved = true;
          body = {'connection': connection()};
        } else if (path.endsWith('/mcp/connections')) {
          body = {
            'items': installed ? [connection()] : [],
          };
        } else {
          body = {'items': []};
        }
        return http.Response(
          jsonEncode(body),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      });
      addTearDown(client.close);
      await tester.pumpWidget(
        MaterialApp(
          home: ExtensionMarketPage(
            cloud: CapabilityCloudSync.forTesting(client),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('GitHub MCP'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('安装').last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      await tester.tap(find.text('安装插件').last);
      await tester.pumpAndSettle();
      expect(installed, isTrue);
      expect(find.text('在聊天中使用'), findsNothing);
      await tester.tap(find.text('设置访问令牌'));
      await tester.pumpAndSettle();
      final address = tester.widget<TextField>(
        find.widgetWithText(TextField, endpoint),
      );
      expect(address.readOnly, isTrue);
      final tokenField = find.byWidgetPredicate(
        (widget) => widget is TextField && widget.obscureText,
      );
      expect(tester.widget<TextField>(tokenField).obscureText, isTrue);
      await tester.enterText(tokenField, token);
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(ready, isTrue);
      expect(find.text('在聊天中使用'), findsOneWidget);
      expect(find.text(token), findsNothing);
    },
  );

  testWidgets(
    'MCP switch preserves the installation and refreshes the detail action',
    (tester) async {
      FlutterSecureStorage.setMockInitialValues({
        'xiaoqi.capabilities.device_token.v1': 'test-token',
        'xiaoqi.auth.method.v1': 'email',
        'xiaoqi.auth.email.v1': 'reader@example.com',
      });
      var enabled = true;
      var revision = 1;
      final writes = <Object?>[];
      Map<String, Object?> connection() => {
        'id': 'connection-a',
        'catalog_id': 'papers',
        'name': '论文索引',
        'url': 'https://example.org/mcp',
        'status': 'ready',
        'enabled': enabled,
        'revision': revision,
      };
      final client = MockClient((request) async {
        final path = request.url.path;
        final Object body;
        if (path == '/health') {
          body = {
            'api_contract_version': apiContractVersion,
            'capability_mcp_visibility': true,
            'capability_market_v2': true,
          };
        } else if (path == '/v1/mcp/connections/connection-a/visibility') {
          expect(request.method, 'PATCH');
          final data = jsonDecode(request.body) as Map;
          writes.add(data);
          enabled = data['enabled'] as bool;
          revision++;
          body = {'connection': connection()};
        } else if (path == '/v1/mcp/connections') {
          body = {
            'items': [connection()],
          };
        } else {
          body = {'items': []};
        }
        return http.Response(
          jsonEncode(body),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      });
      addTearDown(client.close);
      await tester.pumpWidget(
        MaterialApp(
          home: ExtensionMarketPage(
            cloud: CapabilityCloudSync.forTesting(client),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('我的'));
      await tester.pumpAndSettle();
      final toggle = find.descendant(
        of: find.byKey(const ValueKey('connection-a')),
        matching: find.byType(Switch),
      );
      expect(tester.widget<Switch>(toggle).value, isTrue);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(tester.widget<Switch>(toggle).value, isFalse);
      await tester.tap(find.text('论文索引'));
      await tester.pumpAndSettle();
      expect(find.text('在聊天中使用'), findsNothing);
      await tester.tap(find.text('启用'));
      await tester.pumpAndSettle();
      expect(find.text('在聊天中使用'), findsOneWidget);
      expect(writes, [
        {'enabled': false, 'expected_revision': 1},
        {'enabled': true, 'expected_revision': 2},
      ]);
    },
  );

  testWidgets(
    'accounts can install and authorize the same plugin independently',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(830, 1200));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      void signIn(String owner) => FlutterSecureStorage.setMockInitialValues({
        'xiaoqi.capabilities.device_token.v1': owner,
        'xiaoqi.auth.method.v1': 'email',
        'xiaoqi.auth.email.v1': owner,
      });
      const firstOwner = 'first@example.com',
          secondOwner = 'reader@example.com';
      SharedPreferences.setMockInitialValues({
        'xiaoqi_capabilities_v1': jsonEncode([
          {
            'id': 'offline',
            'kind': 'skill',
            'origin': 'local',
            'sync_state': 'pending',
            'name': '未同步的草稿',
            'local_owner_email': firstOwner,
          },
          {
            'id': 'legacy-unassigned',
            'kind': 'skill',
            'origin': 'local',
            'sync_state': 'pending',
            'name': '待确认归属的草稿',
          },
        ]),
      });
      var granted = false;
      var revision = 3;
      final writes = <Map>[];
      final client = MockClient((request) async {
        final path = request.url.path;
        expect(path, isNot('/v1/capabilities/sync'));
        final Object body;
        if (path == '/health') {
          body = {
            'api_contract_version': apiContractVersion,
            'ui_extensions_v1': true,
            'capability_market_v2': true,
          };
        } else if (path == '/v1/capabilities' ||
            path == '/v1/skill-market/reader/install') {
          final first =
              request.headers['authorization'] == 'Bearer $firstOwner';
          final record = {
            'id': 'reader-install',
            'kind': 'plugin',
            'origin': 'market',
            'name': first ? '甲的旧版笔记' : '选段笔记',
            'source': {
              'curated_capability_id': 'reader',
              'publication_id': 'reader',
            },
            'current_version_id': 'reader-v1',
            'cloud_revision': first ? 12 : revision,
            'versions': [
              {'id': 'reader-v1', 'number': 1},
            ],
          };
          body = path.endsWith('/install')
              ? {'record': record}
              : {
                  'items': [record],
                };
        } else if (path == '/v1/ui-extensions') {
          body = {
            'items': [
              {
                'capability_id': 'reader-install',
                'version_id': 'reader-v1',
                'permissions': ['reader.selection', 'workspace.panel'],
                'developer': '研发组',
                'plugin_version': '1.2.0',
                'cloud_revision': revision,
                'authorized': granted,
              },
              {
                'capability_id': 'another-install',
                'version_id': 'another-version',
                'permissions': ['reader.annotations'],
                'authorized': true,
              },
            ],
          };
        } else if (path == '/v1/capabilities/reader-install/ui-grant') {
          expect(request.method, 'PUT');
          expect(request.headers['authorization'], 'Bearer $secondOwner');
          final data = jsonDecode(request.body) as Map;
          writes.add(data);
          granted = data['authorized'] as bool;
          revision++;
          body = {'ok': true, 'cloud_revision': revision};
        } else {
          body = {'items': []};
        }
        return http.Response(
          jsonEncode(body),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      });
      addTearDown(client.close);
      signIn(firstOwner);
      final firstCloud = CapabilityCloudSync.forTesting(client);
      await firstCloud.installMarketSkill('reader', 1);
      signIn(secondOwner);
      final cloud = CapabilityCloudSync.forTesting(client);
      await cloud.installMarketSkill('reader', 2);
      await cloud.syncCapabilityRecords();
      await tester.pumpWidget(
        MaterialApp(home: ExtensionMarketPage(cloud: cloud)),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('我的'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('选段笔记'));
      await tester.pumpAndSettle();
      expect(find.text('研发组 · 版本 1.2.0'), findsOneWidget);
      expect(find.text('读取你主动选中的文字'), findsOneWidget);
      expect(find.text('在工作台显示插件面板'), findsOneWidget);
      expect(find.text('在阅读器中使用批注'), findsNothing);
      expect(writes, isEmpty);
      await tester.tap(find.text('允许此版本使用界面权限'));
      await tester.pumpAndSettle();
      expect(cloud.uiExtensionsRevision.value, 2);
      await tester.tap(find.text('撤销此版本的界面授权'));
      await tester.pumpAndSettle();
      expect(find.text('允许此版本使用界面权限'), findsOneWidget);
      expect(writes, [
        {'version_id': 'reader-v1', 'expected_revision': 3, 'authorized': true},
        {
          'version_id': 'reader-v1',
          'expected_revision': 4,
          'authorized': false,
        },
      ]);
      final store = CapabilityStore.instance;
      expect(
        (await store.findForOwner('reader-install', firstOwner))!.cloudRevision,
        12,
      );
      expect(
        (await store.findForOwner(
          'reader-install',
          secondOwner,
        ))!.cloudRevision,
        5,
      );
      expect(
        (await store.findForOwner('offline', firstOwner))!.syncState.name,
        'pending',
      );
      expect(await store.findForOwner('offline', secondOwner), isNull);
      expect(
        (await store.findForOwner('legacy-unassigned', null))!.syncState.name,
        'pending',
      );
      expect(await store.findForOwner('legacy-unassigned', secondOwner), isNull);
    },
  );

  testWidgets(
    'installed details verify exact package pins and recover after an offline read',
    (tester) async {
      const owner = 'reader@example.com';
      FlutterSecureStorage.setMockInitialValues({
        'xiaoqi.capabilities.device_token.v1': 'token',
        'xiaoqi.auth.method.v1': 'email',
        'xiaoqi.auth.email.v1': owner,
      });
      final record = {
        'id': 'consumer',
        'kind': 'plugin',
        'origin': 'market',
        'name': '读书札记',
        'source': {'publication_id': 'consumer-publication'},
        'current_version_id': 'current',
        'cloud_revision': 5,
        'versions': [
          {'id': 'current', 'number': 1},
        ],
      };
      SharedPreferences.setMockInitialValues({
        'xiaoqi_capabilities_v1': jsonEncode([
          {...record, 'local_owner_email': owner, 'sync_state': 'synced'},
        ]),
      });
      final requirements = [
        for (final status in [
          'ready',
          'install',
          'enable',
          'switch_version',
          'prerequisites',
        ])
          {
            'id': 'base-$status',
            'version': '1.2.0',
            'source': 'official',
            'status': status,
          },
      ];
      var checks = 0;
      final client = MockClient((request) async {
        final body = switch (request.url.path) {
          '/health' => {
            'api_contract_version': apiContractVersion,
            'capability_market_v2': true,
          },
          '/v1/capabilities' => {
            'items': [
              {...record, 'package_requirements': requirements},
            ],
          },
          '/v1/capabilities/consumer' => {
            'record': {...record, 'package_requirements': requirements},
          },
          _ => {'items': []},
        };
        final offline =
            request.url.path == '/v1/capabilities/consumer' && ++checks == 1;
        return http.Response(
          jsonEncode(body),
          offline ? 503 : 200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      });
      addTearDown(client.close);
      await tester.pumpWidget(
        MaterialApp(
          home: ExtensionMarketPage(
            cloud: CapabilityCloudSync.forTesting(client),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('我的'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('读书札记'));
      await tester.pumpAndSettle();
      expect(find.text('所需能力包'), findsOneWidget);
      expect(find.text('已满足'), findsNothing);
      await tester.ensureVisible(find.text('重新核对'));
      await tester.tap(find.text('重新核对'));
      await tester.pumpAndSettle();
      expect(checks, 2);
      for (final row in requirements) {
        expect(find.text('${row['id']} · 1.2.0'), findsOneWidget);
      }
      for (final status in [
        '已满足',
        '请先安装指定来源和版本的能力包',
        '请在「我的」中启用此包',
        '请在此包的「版本管理」中切换至指定版本',
        '请打开此包详情，处理它所需的能力包',
      ]) {
        expect(find.text(status), findsOneWidget);
      }
    },
  );

  for (final supportsHistory in [true, false]) {
    testWidgets(
      'market installation checks its publication and gates history on host support ($supportsHistory)',
      (tester) async {
        FlutterSecureStorage.setMockInitialValues({
          'xiaoqi.capabilities.device_token.v1': 'test-token',
          'xiaoqi.auth.method.v1': 'email',
          'xiaoqi.auth.email.v1': 'reader@example.com',
        });
        const name = '论文提纲';
        SharedPreferences.setMockInitialValues({
          'xiaoqi_capabilities_v1': jsonEncode([
            {
              'id': 'other-install',
              'name': '另一账号的私有插件',
              'kind': 'plugin',
              'origin': 'market',
              'local_owner_email': 'other@example.com',
              'sync_state': 'synced',
            },
          ]),
        });
        const installation = 'market-paper';
        String current = 'v1';
        var revision = 4;
        final installs = <Object?>[];
        final switches = <Object?>[];
        final versions = [
          for (var i = 1; i <= 2; i++)
            {'id': 'v$i', 'number': i, 'version_label': '1.$i'},
        ];
        Map<String, Object?> installed() => {
          'id': installation,
          'name': name,
          'kind': 'plugin',
          'origin': 'market',
          'source': {'publication_id': 'paper'},
          'compatibility': {
            'components': [
              {'type': 'mcp', 'name': '论文索引', 'url': 'https://example.org/mcp'},
            ],
          },
          'current_version_id': current,
          'versions': revision == 4 ? [versions.first] : versions,
          'cloud_revision': revision,
        };
        final client = MockClient((request) async {
          Object? body;
          switch (request.url.path) {
            case '/health':
              body = {
                'api_contract_version': apiContractVersion,
                if (supportsHistory) 'capability_retained_versions': true,
              };
            case '/v1/capabilities':
              body = {
                'items': [installed()],
              };
            case '/v1/skill-market/paper':
              body = {
                'publication': {
                  'id': 'paper',
                  'kind': 'plugin',
                  'publication_revision': 7,
                  'current_version_id': 'v2',
                  'versions': versions,
                },
              };
            case '/v1/skill-market/paper/install':
              installs.add(jsonDecode(request.body));
              current = 'v2';
              revision++;
              body = {'record': installed()};
            case '/v1/capabilities/$installation/version':
              switches.add(jsonDecode(request.body));
              current = 'v1';
              revision++;
              body = {'record': installed()};
            default:
              body = {'items': []};
          }
          return http.Response(
            jsonEncode(body),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        });
        addTearDown(client.close);
        await tester.pumpWidget(
          MaterialApp(
            home: ExtensionMarketPage(
              cloud: CapabilityCloudSync.forTesting(client),
            ),
          ),
        );
        await tester.pumpAndSettle();
        Future<void> tap(Finder finder) async {
          await tester.tap(finder);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 500));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 500));
        }

        final more = find.byTooltip('更多操作');
        await tap(find.text('我的'));
        expect(find.text('另一账号的私有插件'), findsNothing);
        await tap(find.text(name));
        await tap(more);
        expect(find.text('连接设置 · 论文索引'), findsOneWidget);
        expect(find.text('版本管理'), findsNothing);
        await tap(find.text('检查更新'));
        await tap(find.text('取消'));
        expect(installs, isEmpty);
        await tap(more);
        await tap(find.text('检查更新'));
        await tap(find.text('安装更新'));
        expect(installs, [
          {'publication_revision': 7, 'expected_revision': 4},
        ]);
        await tap(more);
        if (!supportsHistory) {
          expect(find.text('版本管理'), findsNothing);
          return;
        }
        await tap(find.text('版本管理'));
        expect(find.text('当前默认版本'), findsOneWidget);
        await tap(find.text('切换'));
        await tap(find.text('切换版本'));
        expect(switches, [
          {'version_id': 'v1', 'expected_revision': 5},
        ]);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('recommended and official rows share the same tablet layout', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(800, 1280));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    FlutterSecureStorage.setMockInitialValues({
      'xiaoqi.capabilities.device_token.v1': 'test-token',
      'xiaoqi.auth.method.v1': 'email',
      'xiaoqi.auth.email.v1': 'reader@example.com',
    });
    final client = MockClient(
      (request) async => http.Response(
        jsonEncode(switch (request.url.path) {
          '/health' => {
            'release_id': releaseId,
            'api_contract_version': apiContractVersion,
          },
          '/v1/skill-market' => {
            'items': [
              {
                'id': 'notes-catalog',
                'name': '笔记插件',
                'description': '在对话中整理和续写笔记。',
                'kind': 'plugin',
                'curated_capability_id': 'conversation-notes',
              },
            ],
          },
          '/v1/capabilities' => {
            'items': [
              {
                'id': 'notes-installed',
                'name': '笔记插件',
                'kind': 'plugin',
                'origin': 'market',
                'sync_state': 'synced',
                'source': {'publication_id': 'notes-catalog'},
              },
            ],
          },
          '/v1/mcp/catalog' => {
            'items': [
              {'id': 'github-repositories-readonly', 'name': 'GitHub MCP'},
            ],
          },
          _ => {'items': []},
        }),
        200,
        headers: {'content-type': 'application/json; charset=utf-8'},
      ),
    );
    addTearDown(client.close);
    await tester.pumpWidget(
      MaterialApp(
        home: ExtensionMarketPage(
          cloud: CapabilityCloudSync.forTesting(client),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final offline = find.byKey(const ValueKey('offline-speech-input'));
    final notes = find.byKey(const ValueKey('notes-catalog'));
    final github = find.byKey(const ValueKey('github-repositories-readonly'));
    expect(offline, findsNothing);
    final notesTitle = tester.getTopLeft(find.text('笔记插件'));
    final githubTitle = tester.getTopLeft(find.text('GitHub MCP'));
    expect(notesTitle.dy, closeTo(githubTitle.dy, 0.5));
    expect(notesTitle.dx, lessThan(githubTitle.dx));
    final notesAction = find.descendant(of: notes, matching: find.text('已安装'));
    final githubAction = find.descendant(
      of: github,
      matching: find.byType(OutlinedButton),
    );
    expect(
      tester.getCenter(notesAction).dy,
      closeTo(tester.getCenter(githubAction).dy, 0.5),
    );
    expect(tester.getRect(notes).bottom, tester.getRect(github).bottom);
    void checkCompactRow(Finder row, String name, String intro, Finder action) {
      final icon = find.descendant(
        of: row,
        matching: find.byType(SkillPresentationIcon),
      );
      final titleRect = tester.getRect(find.text(name));
      final introRect = tester.getRect(find.text(intro));
      final textCenter = (titleRect.top + introRect.bottom) / 2;
      expect(introRect.left, closeTo(titleRect.left, .5));
      expect(introRect.top - titleRect.bottom, closeTo(3, .5));
      expect(tester.getCenter(icon).dy, closeTo(textCenter, .5));
      expect(tester.getCenter(action).dy, closeTo(textCenter, .5));
      expect(tester.getSize(icon), const Size.square(40));
    }

    checkCompactRow(notes, '笔记插件', '在对话中整理和续写笔记。', notesAction);
    checkCompactRow(github, 'GitHub MCP', '搜索仓库，读取文件、分支和提交。', githubAction);
    final recommendedRowHeight = tester.getSize(github).height;
    await tester.tap(find.text('官方内置'));
    await tester.pumpAndSettle();
    final companion = find.byKey(const ValueKey('reading-companion'));
    final toggle = find.descendant(
      of: companion,
      matching: find.byType(Switch),
    );
    checkCompactRow(companion, '沉浸伴读', '阅读时批注或提问。', toggle);
    final install = find.descendant(
      of: offline,
      matching: find.byType(OutlinedButton),
    );
    checkCompactRow(offline, '离线语音输入', '在设备上把中文语音转成文字。', install);
    final speechArtwork = find.descendant(
      of: offline,
      matching: find.byType(Image),
    );
    expect(tester.getSize(speechArtwork), const Size.square(40));
    expect(tester.getSize(companion).height, recommendedRowHeight);
    expect(tester.getTopLeft(find.text('沉浸伴读')).dx, notesTitle.dx);
    expect(tester.getTopLeft(find.text('网上找书')).dx, githubTitle.dx);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the official tab has searchable, read-only blue switches', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(420, 910));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(const MaterialApp(home: ExtensionMarketPage()));
    await tester.pumpAndSettle();
    expect(find.text('沉浸伴读'), findsNothing);
    await tester.tap(find.text('我的'));
    await tester.pumpAndSettle();
    expect(find.text('已安装'), findsOneWidget);
    expect(find.text('我的插件'), findsOneWidget);
    expect(find.text('沉浸伴读'), findsNothing);
    await tester.tap(find.text('市场'));
    await tester.pump();
    await tester.tap(find.text('官方内置'));
    await tester.pumpAndSettle();
    final companion = tester.getTopLeft(find.text('沉浸伴读'));
    final books = tester.getTopLeft(find.text('网上找书'));
    expect(companion.dy, lessThan(books.dy));
    expect(companion.dx, books.dx);
    expect(find.text('阅读时批注或提问。'), findsOneWidget);
    final summary = tester.widget<Text>(find.text('按书名或 ISBN 找书。'));
    expect(summary.maxLines, 1);
    expect(summary.softWrap, isFalse);

    final toggle = find.descendant(
      of: find.byKey(const ValueKey('reading-companion')),
      matching: find.byType(Switch),
    );
    expect(tester.widget<Switch>(toggle).value, isTrue);
    expect(tester.widget<Switch>(toggle).onChanged, isNull);
    expect(
      tester.widget<Switch>(toggle).trackColor!.resolve({
        WidgetState.disabled,
        WidgetState.selected,
      }),
      const Color(0xFF839BC0),
    );
    expect(find.text('MarkItDown'), findsOneWidget);

    final search = find.byType(TextField);
    await tester.enterText(search, 'AI 伴读');
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('沉浸伴读'), findsOneWidget);
    expect(find.text('网上找书'), findsNothing);
    await tester.enterText(search, '找不到的插件');
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('沉浸伴读'), findsNothing);
    expect(find.text('没有找到相关内容'), findsOneWidget);

    await tester.tap(find.byTooltip('清除搜索'));
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('reading-companion')),
        matching: find.image(
          AssetImage(marketCatalogIconPath('reading-companion')!),
        ),
      ),
      findsOneWidget,
    );
    await tester.tap(find.text('沉浸伴读'));
    await tester.pumpAndSettle();
    expect(find.text('插件详情'), findsOneWidget);
    expect(find.text('第七世界'), findsOneWidget);
    expect(
      find.image(AssetImage(marketCatalogIconPath('reading-companion')!)),
      findsOneWidget,
    );
  });

  testWidgets(
    'personal tablet grid replaces unavailable switches with recovery actions',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(760, 960));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      const owner = 'reader@example.com';
      final longName = List.filled(8, 'science-content-').join();
      final longSummary = List.filled(12, '将资料写成简明提纲').join();
      FlutterSecureStorage.setMockInitialValues({
        'xiaoqi.capabilities.device_token.v1': 'token',
        'xiaoqi.auth.method.v1': 'email',
        'xiaoqi.auth.email.v1': owner,
      });
      Map<String, Object> record(
        String id,
        String name, {
        String? failure,
        bool retry = false,
      }) => {
        'id': id,
        'name': name,
        'kind': 'skill',
        'description': '用于查阅资料整理阅读记录并为同伴提供内容摘要和问题',
        'local_owner_email': owner,
        'updated_at': '2026-12-10T10:15:00Z',
        'sync_state': failure == null ? 'synced' : 'failed',
        if (failure != null)
          'local_sync_failure': {'message': failure, 'can_retry': retry},
      };
      Map<String, Object> draft(String id, String name, {String? target}) => {
        'id': id,
        'name': name,
        'kind': 'skill',
        'description': target == null ? longSummary : '将资料写成简明提纲',
        'content': '技能说明',
        'cloud_owner_email': owner,
        'updated_at': '2026-12-10T10:00:00Z',
        if (target != null) 'target_capability_id': target,
      };
      SharedPreferences.setMockInitialValues({
        'xiaoqi_capabilities_v1': jsonEncode([
          record('available', '读书摘要'),
          record('invalid', '科普网页', failure: '资源路径不受支持'),
          record('offline', '会议纪要', failure: '连接超时', retry: true),
        ]),
        'xiaoqi_skill_authoring_${sha256.convert(utf8.encode(owner))}':
            jsonEncode({
              'linked-draft': draft('linked-draft', '科普网页', target: 'invalid'),
              'standalone-draft': draft('standalone-draft', longName),
            }),
      });
      final client = MockClient(
        (request) async => http.Response(
          jsonEncode(
            request.url.path == '/health'
                ? {
                    'api_contract_version': apiContractVersion,
                    'capability_market_v2': true,
                  }
                : {'items': []},
          ),
          200,
        ),
      );
      addTearDown(client.close);
      await tester.pumpWidget(
        MaterialApp(
          home: ExtensionMarketPage(
            initialKind: ExtensionKind.skill,
            initialInstalled: true,
            cloud: CapabilityCloudSync.forTesting(client),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('我的技能'));
      await tester.pumpAndSettle();

      expect(find.text('科普网页'), findsOneWidget);
      expect(find.byType(Switch), findsOneWidget);
      final edit = find.widgetWithText(OutlinedButton, '编辑');
      expect(edit, findsOneWidget);
      expect(find.text('草稿'), findsNothing);
      for (final value in [longName, longSummary]) {
        final text = find.text(value);
        final widget = tester.widget<Text>(text);
        expect(widget.maxLines, 1);
        expect(widget.overflow, TextOverflow.ellipsis);
        expect(
          tester.getRect(text).right,
          lessThanOrEqualTo(tester.getRect(edit).left - MarketCatalogRow.actionGap),
        );
      }
      expect(
        tester.getTopLeft(find.text('读书摘要')).dx,
        tester.getTopLeft(find.text('会议纪要')).dx,
      );
      expect(
        tester.getTopLeft(find.text('科普网页')).dx,
        tester.getTopLeft(find.text(longName)).dx,
      );
      expect(
        tester.getTopLeft(find.text('读书摘要')).dx,
        lessThan(tester.getTopLeft(find.text('科普网页')).dx),
      );

      for (final (label, failure) in [('查看问题', '资源路径不受支持'), ('重试', '连接超时')]) {
        final action = find.widgetWithText(OutlinedButton, label);
        expect(
          tester.getTopLeft(find.text(failure)).dy,
          greaterThanOrEqualTo(tester.getBottomLeft(action).dy),
        );
      }
      await tester.longPress(find.text(longName));
      await tester.pumpAndSettle();
      expect(find.text('复制链接'), findsOneWidget);
      expect(find.text('删除草稿'), findsOneWidget);
      await tester.tap(find.byTooltip('关闭').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('科普网页'));
      await tester.pumpAndSettle();
      expect(find.text('在聊天中使用'), findsNothing);
      expect(find.text('查看问题'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('the built-in editor opens notes without listing market skills', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(834, 1194));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final navigatorKey = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(navigatorKey: navigatorKey, home: const SizedBox()),
    );
    final request = navigatorKey.currentState!.push<ExtensionChatRequest>(
      MaterialPageRoute(builder: (_) => const ExtensionMarketPage()),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('官方内置'));
    await tester.pumpAndSettle();
    final editor = find.text('笔记编辑器');
    await tester.ensureVisible(editor);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('notes')),
        matching: find.image(AssetImage(marketCatalogIconPath('notes')!)),
      ),
      findsOneWidget,
    );
    await tester.tap(editor);
    await tester.pumpAndSettle();
    expect(find.text('整理读书笔记'), findsNothing);
    expect(find.text('创建可视化'), findsNothing);
    expect(find.text('打开笔记'), findsOneWidget);
    expect(
      find.image(AssetImage(marketCatalogIconPath('notes')!)),
      findsOneWidget,
    );
    await tester.tap(find.text('打开笔记'));
    await tester.pumpAndSettle();
    expect(navigatorKey.currentState!.canPop(), isFalse);
    expect((await request)?.nativeAction, ExtensionNativeAction.notes);
  });

  testWidgets(
    'official plugins remain usable with large text in a narrow window',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(320, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(2)),
            child: child!,
          ),
          home: const ExtensionMarketPage(),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('官方内置'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('沉浸伴读'));
      await tester.pumpAndSettle();
      final companionSwitch = find.descendant(
        of: find.byKey(const ValueKey('reading-companion')),
        matching: find.byType(Switch),
      );
      await tester.ensureVisible(companionSwitch);
      expect(tester.getSize(companionSwitch).height, greaterThanOrEqualTo(48));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('new skill opens directly with file and GitHub import', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(834, 1194));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    ExtensionChatRequest? request;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                request = await Navigator.push<ExtensionChatRequest>(
                  context,
                  MaterialPageRoute(
                    builder: (_) => const ExtensionMarketPage(
                      initialKind: ExtensionKind.skill,
                    ),
                  ),
                );
              },
              child: const Text('打开市场'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开市场'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('添加'));
    await tester.pumpAndSettle();
    expect(find.text('新建技能'), findsOneWidget);
    expect(find.text('上传技能文件'), findsOneWidget);
    expect(find.text('从 GitHub 导入'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('market-authoring-GitHub 链接')),
      findsOneWidget,
    );
    expect(find.text('在聊天中创建'), findsNothing);
    expect(find.text('从空白开始'), findsNothing);
    expect(request, isNull);
  });

  testWidgets(
    'built-in skills open from the official tab and keep the chat selection',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(834, 1194));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      FlutterSecureStorage.setMockInitialValues({
        'xiaoqi.capabilities.device_token.v1': 'test-token',
        'xiaoqi.auth.method.v1': 'email',
        'xiaoqi.auth.email.v1': 'reader@example.com',
      });
      final client = MockClient(
        (request) async => http.Response(
          jsonEncode(switch (request.url.path.split('/').last) {
            'health' => {
              'release_id': releaseId,
              'api_contract_version': apiContractVersion,
            },
            'builtin-skill-settings' => {
              'settings': {'find-skills': true},
            },
            _ => {'items': []},
          }),
          200,
        ),
      );
      addTearDown(client.close);
      final cloud = CapabilityCloudSync.forTesting(client);
      ExtensionChatRequest? request;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () async {
                  request = await Navigator.push<ExtensionChatRequest>(
                    context,
                    MaterialPageRoute(
                      builder: (_) => ExtensionMarketPage(
                        initialKind: ExtensionKind.skill,
                        cloud: cloud,
                      ),
                    ),
                  );
                },
                child: const Text('打开市场'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('打开市场'));
      await tester.pumpAndSettle();
      const names = ['创建技能', 'Find Skills', 'Skill Installer'];
      for (final name in names) {
        expect(find.text(name), findsNothing);
        expect(find.byTooltip('添加 $name'), findsNothing);
        expect(find.byTooltip('管理 $name'), findsNothing);
      }
      await tester.tap(find.text('我的'));
      await tester.pumpAndSettle();
      expect(find.text('我的技能'), findsOneWidget);
      expect(find.text('Find Skills'), findsNothing);
      await tester.tap(find.text('市场'));
      await tester.pump();
      await tester.tap(find.text('官方内置'));
      await tester.pumpAndSettle();
      for (final name in names) {
        expect(find.text(name), findsOneWidget);
      }
      await tester.enterText(find.byType(TextField), '查找能力');
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Find Skills'), findsOneWidget);
      expect(find.text('创建技能'), findsNothing);
      expect(find.text('Skill Installer'), findsNothing);
      await tester.tap(find.text('Find Skills'));
      await tester.pumpAndSettle();
      expect(find.text('使用示例'), findsOneWidget);
      expect(find.text('在聊天中使用'), findsOneWidget);
      expect(find.byTooltip('更多操作'), findsOneWidget);
      expect(find.text('添加技能'), findsNothing);
      await tester.tap(find.text('在聊天中使用'));
      await tester.pumpAndSettle();
      expect(request?.selection, {
        'type': 'builtin_skill',
        'id': 'find-skills',
        'name': 'Find Skills',
      });
      expect(request?.prompt, isEmpty);
    },
  );

  testWidgets('invalid GitHub URL stays on the authoring page', (tester) async {
    await tester.binding.setSurfaceSize(const Size(834, 1194));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      const MaterialApp(
        home: ExtensionMarketPage(initialKind: ExtensionKind.skill),
      ),
    );
    await tester.pump();
    await tester.tap(find.text('添加'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byWidgetPredicate(
        (widget) =>
            widget is TextField &&
            widget.decoration?.hintText == 'https://github.com/...',
      ),
      'invalid',
    );
    await tester.pump();
    await tester.ensureVisible(find.text('读取内容'));
    await tester.tap(find.text('读取内容'));
    await tester.pumpAndSettle();
    expect(find.textContaining('填写公开 GitHub'), findsOneWidget);
    expect(find.text('下一步'), findsNothing);
    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();
    expect(find.text('有未保存修改'), findsOneWidget);
    await tester.tap(find.byTooltip('关闭').last);
    await tester.pumpAndSettle();
    expect(find.text('读取内容'), findsNothing);
  });
}
