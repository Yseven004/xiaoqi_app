import 'dart:async';
import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xiaoqi_app/config/release.dart';
import 'package:xiaoqi_app/features/capabilities/data/capability_cloud_sync.dart';
import 'package:xiaoqi_app/pages/extension_market_page.dart';
import 'package:xiaoqi_app/features/capabilities/presentation/market_skill_editor.dart';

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
      expect(find.textContaining('请先登录'), findsWidgets);
      expect(find.text('文献综述'), findsNothing);
      expect(find.byType(CircularProgressIndicator), findsNothing);
    },
  );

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
        home: ExtensionMarketPage(cloud: CapabilityCloudSync.forTesting(client)),
      ),
    );
    await tester.pumpAndSettle();
    final connector = find.text('书目查询');
    expect(connector, findsOneWidget);

    publications.complete(http.Response('{"error":"unavailable"}', 503));
    await tester.pumpAndSettle();
    expect(find.textContaining('公开作品暂未更新'), findsOneWidget);
    expect(connector, findsOneWidget);

    await tester.enterText(find.byType(TextField), '书目');
    await tester.pump(const Duration(milliseconds: 300));
    expect(connector, findsOneWidget);
  });

  testWidgets('market bearer MCP becomes usable after host settings and tool discovery', (
    tester,
  ) async {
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
      } else if (path.endsWith('/mcp/connections') && request.method == 'POST') {
        final data = jsonDecode(request.body) as Map;
        expect(data['id'], 'github-connection');
        expect(data['url'], endpoint);
        expect(data['bearer_token'], token);
        saved = true;
        body = {'connection': connection()};
      } else if (path.endsWith('/mcp/connections')) {
        body = {'items': installed ? [connection()] : []};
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
        home: ExtensionMarketPage(cloud: CapabilityCloudSync.forTesting(client)),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('GitHub MCP'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('安装插件'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('安装插件').last);
    await tester.pumpAndSettle();
    expect(installed, isTrue);
    expect(find.text('在聊天中试用'), findsNothing);
    await tester.tap(find.text('设置访问令牌'));
    await tester.pumpAndSettle();
    final address = tester.widget<TextField>(
      find.widgetWithText(TextField, endpoint),
    );
    expect(address.readOnly, isTrue);
    final tokenField = find.widgetWithText(TextField, '仅在服务器需要时填写');
    expect(tester.widget<TextField>(tokenField).obscureText, isTrue);
    await tester.enterText(tokenField, token);
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(ready, isTrue);
    expect(find.text('在聊天中试用'), findsOneWidget);
    expect(find.text(token), findsNothing);
  });

  testWidgets('companion is a searchable built-in setting under My plugins', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(834, 1194));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(const MaterialApp(home: ExtensionMarketPage()));
    await tester.pumpAndSettle();
    expect(find.text('内置插件'), findsNothing);
    expect(find.text('沉浸伴读'), findsNothing);
    expect(find.text('网上找书'), findsNothing);

    await tester.tap(find.text('已安装'));
    await tester.pumpAndSettle();
    expect(find.text('沉浸伴读'), findsNothing);
    expect(find.text('内置插件'), findsNothing);

    await tester.tap(find.text('我的'));
    await tester.pumpAndSettle();
    expect(find.text('内置插件'), findsOneWidget);
    expect(find.text('我的插件'), findsOneWidget);
    Finder builtinSwitch(String id) => find.descendant(
      of: find.byKey(ValueKey(id)),
      matching: find.byType(Switch),
    );
    final companionSwitch = builtinSwitch('reading-companion');
    expect(companionSwitch, findsOneWidget);
    expect(find.text('网上找书'), findsOneWidget);
    expect(find.text('登录后查看个人插件'), findsOneWidget);
    expect(find.text('还没有个人插件'), findsNothing);
    expect(find.textContaining('Bad state:'), findsNothing);
    bool isEnabled() => tester.widget<Switch>(companionSwitch).value;
    final wasEnabled = isEnabled();
    await tester.tap(companionSwitch);
    await tester.pumpAndSettle();
    expect(isEnabled(), !wasEnabled);
    expect(
      (await SharedPreferences.getInstance()).getBool(
        'reading-companion.enabled',
      ),
      !wasEnabled,
    );

    final search = find.byType(TextField);
    await tester.enterText(search, 'AI 伴读');
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('沉浸伴读'), findsOneWidget);
    expect(find.text('我的插件'), findsNothing);
    await tester.enterText(search, '找不到的插件');
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('沉浸伴读'), findsNothing);
    expect(find.text('没有找到相关内容'), findsOneWidget);

    await tester.tap(find.byTooltip('清除搜索'));
    await tester.pumpAndSettle();
    expect(find.text('我的插件'), findsOneWidget);
    await tester.tap(find.text('沉浸伴读'));
    await tester.pumpAndSettle();
    expect(find.text('插件详情'), findsOneWidget);
    final detailSwitch = find.byType(Switch);
    expect(tester.widget<Switch>(detailSwitch).value, !wasEnabled);
    await tester.tap(detailSwitch);
    await tester.pumpAndSettle();
    expect(tester.widget<Switch>(detailSwitch).value, wasEnabled);
  });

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
    await tester.tap(find.text('我的'));
    await tester.pumpAndSettle();
    final editor = find.text('笔记编辑器');
    await tester.ensureVisible(editor);
    await tester.tap(editor);
    await tester.pumpAndSettle();
    expect(find.text('整理读书笔记'), findsNothing);
    expect(find.text('创建可视化'), findsNothing);
    expect(find.text('打开笔记'), findsOneWidget);
    await tester.tap(find.text('打开笔记'));
    await tester.pumpAndSettle();
    expect(navigatorKey.currentState!.canPop(), isFalse);
    expect((await request)?.nativeAction, ExtensionNativeAction.notes);
  });

  testWidgets('My plugins remains usable with large text in a narrow window', (
    tester,
  ) async {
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
    await tester.tap(find.text('我的'));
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
  });

  testWidgets(
    'chat creation returns an ordinary new-chat request without sending',
    (tester) async {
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
      await tester.tap(find.text('通过聊天创建'));
      await tester.pumpAndSettle();
      expect(request?.selection['id'], 'create-skill');
      expect(request?.selection['type'], 'action');
      expect(request?.prompt, isEmpty);
    },
  );

  testWidgets(
    'built-in skills appear in My Skills and use the same chat selection',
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
      const names = ['Create Skill', 'Find Skills', 'Skill Installer'];
      for (final name in names) {
        expect(find.text(name), findsNothing);
        expect(find.byTooltip('添加 $name'), findsNothing);
        expect(find.byTooltip('管理 $name'), findsNothing);
      }
      expect(find.text('内置技能'), findsNothing);
      await tester.tap(find.text('已安装'));
      await tester.pumpAndSettle();
      expect(find.text('内置技能'), findsNothing);
      await tester.tap(find.text('我的'));
      await tester.pumpAndSettle();
      expect(find.text('内置技能'), findsOneWidget);
      expect(find.text('我的技能'), findsOneWidget);
      for (final name in names) {
        expect(find.text(name), findsOneWidget);
      }
      await tester.enterText(find.byType(TextField), '查找能力');
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Find Skills'), findsOneWidget);
      expect(find.text('Create Skill'), findsNothing);
      expect(find.text('Skill Installer'), findsNothing);
      await tester.tap(find.text('Find Skills'));
      await tester.pumpAndSettle();
      expect(find.text('适合这样用'), findsOneWidget);
      expect(find.text('在聊天中使用'), findsOneWidget);
      expect(find.byTooltip('更多 Find Skills 操作'), findsNothing);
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

  testWidgets('invalid GitHub URL stays in the dialog and can be cancelled', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: ExtensionMarketPage(initialKind: ExtensionKind.skill),
      ),
    );
    await tester.pump();
    await tester.tap(find.text('添加'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('使用编辑器创建'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('import-github-url')),
      'invalid',
    );
    await tester.pump();
    await tester.ensureVisible(find.text('读取内容'));
    await tester.tap(find.text('读取内容'));
    await tester.pumpAndSettle();
    expect(find.textContaining('填写公开 GitHub'), findsOneWidget);
    expect(find.text('下一步'), findsNothing);
    expect(find.text('重新读取'), findsOneWidget);
    await tester.tap(find.text('重新读取'));
    await tester.pumpAndSettle();
    expect(find.textContaining('填写公开 GitHub'), findsOneWidget);
    expect(find.text('下一步'), findsNothing);
    await tester.tap(find.byTooltip('关闭创建'));
    await tester.pumpAndSettle();
    expect(find.text('读取内容'), findsNothing);
  });
}
