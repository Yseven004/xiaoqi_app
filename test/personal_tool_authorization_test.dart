import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xiaoqi_app/config/release.dart';
import 'package:xiaoqi_app/features/capabilities/data/capability_cloud_sync.dart';
import 'package:xiaoqi_app/features/capabilities/presentation/agent_capability_actions.dart';

const _custom = {
  'id': 'known',
  'name': '读书会',
  'url': 'https://reader.example.test/mcp',
  'auth_mode': 'oauth',
  'status': 'needs_login',
  'revision': 1,
  'has_connected': false,
};

class _ChatSetup {
  final launches = <String>[];
  final calls = <String>[];
  String? result;
  String? problem;
  bool active = true;

  Future<void> open(
    WidgetTester tester,
    Map<String, dynamic> target,
    Map<String, dynamic> Function(http.Request request) respond,
  ) async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({
      'xiaoqi.capabilities.device_token.v1': 'fixture',
      'xiaoqi.auth.method.v1': 'email',
      'xiaoqi.auth.email.v1': 'reader@example.test',
    });
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const links = MethodChannel('com.llfbandit.app_links/events');
    const launcher = MethodChannel('plugins.flutter.io/url_launcher');
    messenger.setMockMethodCallHandler(links, (_) async => null);
    messenger.setMockMethodCallHandler(launcher, (call) async {
      launches.add((call.arguments as Map)['url'] as String);
      return true;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(links, null);
      messenger.setMockMethodCallHandler(launcher, null);
    });
    final mock = MockClient((request) async {
      final path = request.url.path;
      if (path != '/health') calls.add(path);
      final data = path == '/health'
          ? {
              'release_id': releaseId,
              'api_contract_version': apiContractVersion,
              'capability_market_v2': true,
            }
          : respond(request);
      return http.Response(
        jsonEncode(data),
        200,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
    });
    addTearDown(mock.close);
    final cloud = CapabilityCloudSync.forTesting(mock);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (c) => TextButton(
              onPressed: () async {
                try {
                  final ready = await showAgentCapabilityMcpSetup(
                    c,
                    target,
                    cloud: cloud,
                    stillActive: () => active,
                  );
                  result = ready?.id ?? 'cancelled';
                } on StateError catch (error) {
                  problem = error.message;
                }
              },
              child: const Text('start'),
            ),
          ),
        ),
      ),
    );
    await _tap(tester, 'start');
  }
}

Future<void> _tap(WidgetTester tester, String label) async {
  await tester.ensureVisible(find.text(label));
  await tester.tap(find.text(label));
  await tester.pumpAndSettle();
}

void main() {
  for (final (scenario, target, records) in [
    ('removed', _custom, []),
    (
      'different endpoint',
      _custom,
      [
        {..._custom, 'url': 'https://other.example/mcp'},
      ],
    ),
    ('different catalog', {..._custom, 'catalog_id': 'docs'}, [_custom]),
    (
      'disabled',
      _custom,
      [
        {..._custom, 'enabled': false},
      ],
    ),
    (
      'ambiguous URL',
      {'url': _custom['url']},
      [
        _custom,
        {..._custom, 'id': 'second'},
      ],
    ),
    ('malformed private id', {..._custom, 'catalog_id': 'pi-private-api'}, []),
    (
      'secret in URL',
      {..._custom, 'url': 'https://reader.example.test/mcp?token=fixture'},
      [],
    ),
  ]) {
    testWidgets('Chat rejects $scenario before authorization', (tester) async {
      final setup = _ChatSetup();
      await setup.open(tester, target, (_) => {'items': records});
      expect(setup.problem, isNotEmpty);
      expect(setup.result, isNull);
      expect(setup.launches, isEmpty);
      expect(setup.calls, everyElement('/v1/mcp/connections'));
    });
  }

  testWidgets('Chat ignores verification after task context changes', (
    tester,
  ) async {
    final setup = _ChatSetup();
    await setup.open(tester, _custom, (_) {
      setup.active = false;
      return {
        'items': [
          {..._custom, 'status': 'ready', 'tool_count': 2},
        ],
      };
    });
    expect(setup.result, 'cancelled');
    expect(setup.calls, ['/v1/mcp/connections']);
    expect(setup.launches, isEmpty);
  });

  testWidgets('A fresh URL is probed once and can be cancelled before saving', (
    tester,
  ) async {
    final setup = _ChatSetup();
    final requests = <Map>[];
    final url = _custom['url'] as String;
    await setup.open(tester, {'url': url}, (request) {
      if (request.url.path == '/v1/mcp/connection-tests') {
        requests.add(jsonDecode(request.body) as Map);
        return {'status': 'needs_login', 'auth_mode': 'bearer'};
      }
      return {'items': []};
    });
    expect(requests.single['url'], url);
    expect(requests.single.containsKey('bearer_token'), isFalse);
    expect(
      tester.widget<TextField>(find.byType(TextField)).obscureText,
      isTrue,
    );
    expect(setup.launches, isEmpty);
    await _tap(tester, '取消');
    expect(setup.calls, ['/v1/mcp/connections', '/v1/mcp/connection-tests']);
    expect(setup.result, 'cancelled');
  });

  for (final (docs, empty) in [(true, false), (false, false), (true, true)]) {
    testWidgets(
      'Chat confirms OAuth and verifies tools, catalog=$docs empty=$empty',
      (tester) async {
        final setup = _ChatSetup();
        final item = {
          ..._custom,
          if (docs) ...{
            'name': '云文档',
            'catalog_id': 'docs',
            'url': 'https://docs.example/mcp',
          },
        };
        await setup.open(
          tester,
          item,
          (request) => switch (request.url.path) {
            '/v1/mcp/catalog' => {
              'items': [
                {...item, 'id': 'docs', 'status': 'verified'},
              ],
            },
            '/v1/mcp/connections' => {
              'items': [
                {
                  ...item,
                  if (setup.launches.isNotEmpty) ...{
                    'revision': 2,
                    'status': 'ready',
                    'tool_count': 1,
                    'has_bearer_token': true,
                  },
                },
              ],
            },
            '/v1/mcp/installations/known/login' => {
              'auth_url': 'https://login.example.test/authorize',
            },
            '/v1/mcp/connections/known/tools' => {
              'tools': [
                if (!empty) {'name': 'list_books'},
              ],
            },
            _ => {},
          },
        );
        expect(setup.launches, isEmpty);
        expect(find.byType(TextField), findsNothing);
        await _tap(tester, '登录授权');
        expect(setup.launches, ['https://login.example.test/authorize']);
        expect(setup.result, isNull);
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pumpAndSettle();
        expect(setup.calls.last, '/v1/mcp/connections/known/tools');
        if (empty) {
          expect(setup.result, isNull);
          expect(find.textContaining('没有可用工具'), findsOneWidget);
          await _tap(tester, '取消');
          expect(setup.result, 'cancelled');
        } else {
          expect(setup.result, 'known');
        }
      },
    );
  }

  for (final mixed in [true, false]) {
    testWidgets('Chat verifies token at fixed endpoint, Docs=$mixed', (
      tester,
    ) async {
      final setup = _ChatSetup();
      final item = {
        ..._custom,
        'auth_mode': mixed ? 'oauth' : 'bearer',
        if (mixed) ...{
          'catalog_id': 'mixed-docs',
          'name': 'Docs MCP',
          'url': 'https://mixed.example/mcp',
          'auth_methods': ['oauth', 'bearer'],
        },
      };
      final ready = {
        ...item,
        'revision': 2,
        'auth_mode': 'bearer',
        'has_bearer_token': true,
        'status': 'ready',
        'tool_count': 1,
      };
      final submissions = <Map>[];
      await setup.open(tester, item, (request) {
        switch (request.url.path) {
          case '/v1/mcp/catalog':
            return {
              'items': [
                {...item, 'id': item['catalog_id'], 'status': 'verified'},
              ],
            };
          case '/v1/mcp/connection-tests':
            submissions.add(jsonDecode(request.body) as Map);
            return {'status': 'preview', 'tool_count': 1};
          case '/v1/mcp/connections':
            if (request.method == 'POST') {
              submissions.add(jsonDecode(request.body) as Map);
              return {'connection': ready};
            }
            return {
              'items': [submissions.isEmpty ? item : ready],
            };
          case '/v1/mcp/connections/known/test':
            return {'connection_id': 'known', 'tool_count': 1};
          case '/v1/mcp/connections/known/tools':
            return {
              'tools': [
                {'name': 'list_books'},
              ],
            };
          default:
            return {};
        }
      });
      if (mixed) {
        expect(find.text('用 Docs 账号授权'), findsOneWidget);
        await _tap(tester, '使用访问令牌');
      }
      expect(setup.launches, isEmpty);
      expect(submissions, isEmpty);
      final field = find.byType(TextField);
      expect(tester.widget<TextField>(field).obscureText, isTrue);
      await tester.enterText(field, 'fixture');
      await _tap(tester, '验证并连接');
      expect(submissions, hasLength(2));
      expect(submissions.last['id'], 'known');
      for (final submission in submissions) {
        expect(submission['url'], item['url']);
        expect(submission['bearer_token'], 'fixture');
      }
      expect(setup.calls.last, '/v1/mcp/connections/known/tools');
      expect(setup.result, 'known');
      expect(setup.launches, isEmpty);
    });
  }

  for (final change in [false, true]) {
    testWidgets(
      'Private API login checks the original target, changed=$change',
      (tester) async {
        final setup = _ChatSetup();
        final id = 'pi-api-${'1' * 64}';
        final item = {
          'name': 'club.example',
          'url': 'https://club.example/api/excerpts',
          'id': id,
          'catalog_id': 'pi-private-api',
          'auth_mode': 'oauth',
          'status': 'needs_login',
        };
        await setup.open(tester, item, (request) {
          return request.url.path.endsWith('/login')
              ? {'auth_url': 'https://club.example/authorize'}
              : {
                  'connection': {
                    ...item,
                    if (setup.launches.isNotEmpty) ...{
                      'status': 'ready',
                      'tool_count': 1,
                      if (change) 'url': 'https://other.example/api/excerpts',
                    },
                  },
                };
        });
        await _tap(tester, '登录授权');
        expect(setup.launches, ['https://club.example/authorize']);
        expect(setup.result, isNull);
        await _tap(tester, '检查连接');
        expect(setup.calls, [
          '/v1/mcp/connections/$id/test',
          '/v1/mcp/installations/$id/login',
          '/v1/mcp/connections/$id/test',
        ]);
        if (change) {
          expect(setup.result, isNull);
          await _tap(tester, '取消');
          expect(setup.result, 'cancelled');
        } else {
          expect(setup.result, id);
        }
      },
    );
  }
  testWidgets(
    'An exact request is visible before submission and can be declined',
    (tester) async {
      final body = '测' * 850;
      bool? result;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (c) => TextButton(
                onPressed: () async {
                  result = await showAgentCapabilityApproval(c, {
                    'approval_hash': 'binding',
                    'description': body,
                    'source': 'POST https://club.example/api/excerpts',
                    'action_label': '确认提交',
                  });
                },
                child: const Text('start'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('start'));
      await tester.pumpAndSettle();
      expect(find.text(body), findsOneWidget);
      expect(result, isNull);
      await tester.ensureVisible(find.text('暂不'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('暂不'));
      await tester.pumpAndSettle();
      expect(result, isFalse);
    },
  );
}
