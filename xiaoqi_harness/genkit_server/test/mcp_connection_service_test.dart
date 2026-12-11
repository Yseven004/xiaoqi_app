import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';
import 'package:xiaoqi_genkit_server/src/mcp_connection_service.dart';
import 'package:xiaoqi_genkit_server/src/store.dart';

class _OAuthConnections extends McpConnectionService {
  _OAuthConnections(super.store, String publicHost)
    : super(
        pepper: 'test-pepper-' * 4,
        publicHost: publicHost,
        discoverTools: (connection) async {
          expect(connection.bearerToken, 'test-access-token');
          return [
            {'name': 'read_test_data'},
          ];
        },
      );

  @override
  List<McpCatalogEntry> catalog() => [
    McpCatalogEntry(
      id: 'test-oauth',
      name: 'Test OAuth',
      description: 'Local OAuth exchange fixture',
      url: Uri.https('service.example', '/mcp'),
      version: '1',
      runtime: 'remote_https',
      authMode: 'oauth',
      status: 'verified',
      authorizeUrl: Uri.https('service.example', '/authorize'),
      tokenUrl: Uri.https('service.example', '/token'),
      clientId: 'test-client',
      oauthRedirectPath: mcpStandardOAuthCallbackPath,
    ),
  ];
}

void main() {
  late Directory root;
  late CloudStore store;
  late McpConnectionService service;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('xiaoqi-mcp-test-');
    store = CloudStore(root: root.path);
    service = McpConnectionService(store, pepper: 'test-pepper-' * 4);
  });

  tearDown(() async {
    store.close();
    await root.delete(recursive: true);
  });

  test(
    'disabling a connection revokes bindings across reactivation and preserves its configuration',
    () async {
      const tenant = 'tenant-a';
      final service = McpConnectionService(
        store,
        pepper: 'test-pepper-' * 4,
        discoverTools: (_) async => [
          {'name': 'read_item'},
        ],
      );
      final saved = await service.save(tenant, {
        'url': 'https://service.example/mcp',
        'name': 'Notes',
        'bearer_token': 'test-token',
      });
      final id = saved['id'] as String;
      await service.test(tenant, id);
      final current = service.list(tenant).single;
      final original = (await service.selected(tenant, [id])).single;
      expect(service.isCurrent(tenant, original), isTrue);
      final paused = service.setEnabled(
        tenant,
        id,
        enabled: false,
        expectedRevision: current['revision'] as int,
      );
      expect(paused['enabled'], isFalse);
      expect(paused['has_bearer_token'], isTrue);
      expect(service.isCurrent(tenant, original), isFalse);
      expect(service.currentAuthorizationRevision(tenant, id), isNull);
      expect(
        (await service.selectedForTask(tenant, [id])).connections,
        isEmpty,
      );
      expect(await service.discoverable(tenant), isEmpty);
      expect(
        () => service.setEnabled(
          tenant,
          id,
          enabled: true,
          expectedRevision: current['revision'] as int,
        ),
        throwsA(isA<RevisionConflict>()),
      );
      final resumed = service.setEnabled(
        tenant,
        id,
        enabled: true,
        expectedRevision: paused['revision'] as int,
      );
      expect(resumed['enabled'], isTrue);
      expect(service.isCurrent(tenant, original), isFalse);
      final fresh = (await service.selected(tenant, [id])).single;
      expect(service.isCurrent(tenant, fresh), isTrue);
      expect(fresh.bearerToken, original.bearerToken);
      expect(fresh.url, original.url);
      expect(service.storedTools(tenant, id).single['name'], 'read_item');
      expect(
        service.setEnabled(
          tenant,
          id,
          enabled: true,
          expectedRevision: resumed['revision'] as int,
        )['revision'],
        resumed['revision'],
      );
    },
  );

  test(
    'recreating a public connection at the same id cannot reuse a previous grant',
    () async {
      const tenant = 'tenant-a';
      final service = McpConnectionService(
        store,
        discoverTools: (_) async => [
          {'name': 'read_item'},
        ],
      );
      final input = {
        'id': 'public-tools',
        'url': 'https://service.example/mcp',
        'name': 'Read',
      };
      await service.save(tenant, input);
      await service.test(tenant, 'public-tools');
      final original = (await service.selected(tenant, [
        'public-tools',
      ])).single;
      service.delete(tenant, 'public-tools');
      await service.save(tenant, input);
      await service.test(tenant, 'public-tools');
      expect(service.isCurrent(tenant, original), isFalse);
    },
  );

  test(
    'a test finishing after a disable/enable cycle cannot republish stale tools',
    () async {
      final started = Completer<void>();
      final result = Completer<List<Map<String, dynamic>>>();
      final service = McpConnectionService(
        store,
        discoverTools: (_) {
          started.complete();
          return result.future;
        },
      );
      final saved = await service.save('alice', {
        'name': 'Notes',
        'url': 'https://service.example/mcp',
      });
      final id = saved['id'] as String;
      final pending = service.test('alice', id);
      await started.future;
      final paused = service.setEnabled(
        'alice',
        id,
        enabled: false,
        expectedRevision: saved['revision'] as int,
      );
      service.setEnabled(
        'alice',
        id,
        enabled: true,
        expectedRevision: paused['revision'] as int,
      );
      result.complete([
        {'name': 'stale_tool'},
      ]);
      await expectLater(pending, throwsStateError);
      expect(service.storedTools('alice', id), isEmpty);
    },
  );

  test(
    'OAuth exchanges the original callback URI and expires old attempts',
    () async {
      const tenant = 'tenant-a';
      final login = _OAuthConnections(store, 'app.example');
      final installed = await login.install(tenant, 'test-oauth');
      final id = installed['id'] as String;
      final started = await login.startLogin(tenant, id);
      final query = Uri.parse(started['auth_url'] as String).queryParameters;
      final state = query['state']!;
      const redirectUri = 'https://app.example/oauth/callback';
      expect(query['redirect_uri'], redirectUri);
      expect(query['code_challenge_method'], 'S256');
      final pending = store.get('mcp-oauth/$tenant/$state')!.value;
      store.put(
        'mcp-oauth/$tenant/legacy',
        {...pending}..remove('redirect_uri'),
        null,
      );

      // The original address must survive a deployment with a different host.
      final callback = _OAuthConnections(store, 'new-app.example');
      var tokenRequests = 0;
      await http.runWithClient(
        () async {
          expect(
            await callback.oauthCallback({
              'state': 'legacy',
              'code': 'legacy-code',
            }),
            contains('登录已过期'),
          );
          expect(tokenRequests, 0);
          expect(store.get('mcp-oauth/$tenant/legacy'), isNull);
          final result = await callback.oauthCallback({
            'state': state,
            'code': 'test-code',
          });
          expect(result, contains('登录成功'));
          expect(tokenRequests, 1);
          expect(callback.list(tenant).single['status'], 'ready');
          expect(callback.list(tenant).single['tool_count'], 1);
          expect(
            jsonEncode(callback.list(tenant)),
            isNot(contains('test-access-token')),
          );
          expect(
            await callback.oauthCallback({'state': state, 'code': 'test-code'}),
            contains('登录已过期'),
          );
          expect(tokenRequests, 1);
        },
        () => MockClient((request) async {
          tokenRequests++;
          expect(request.url, Uri.https('service.example', '/token'));
          expect(request.method, 'POST');
          final form = Uri.splitQueryString(request.body);
          expect(form['redirect_uri'], redirectUri);
          expect(form['code'], 'test-code');
          expect(form['code_verifier'], pending['verifier']);
          return http.Response('{"access_token":"test-access-token"}', 200);
        }),
      );
    },
  );

  test(
    'GitHub catalog stays unready until the exact connection has tools',
    () async {
      const tenant = 'tenant-a';
      var hasTools = true;
      var handshakes = 0;
      final service = McpConnectionService(
        store,
        pepper: 'test-pepper-' * 4,
        discoverTools: (connection) async {
          handshakes++;
          expect(connection.bearerToken, 'fixture-token');
          expect(connection.url.path, '/mcp/x/repos/readonly');
          return hasTools
              ? [
                  {'name': 'get_file_contents'},
                ]
              : [];
        },
      );
      final installed = await service.install(
        tenant,
        'github-repositories-readonly',
      );
      final id = installed['id'] as String;
      expect(installed['status'], 'needs_login');
      expect(installed['auth_mode'], 'bearer');
      expect(handshakes, 0);
      expect(
        (await service.selectedForTask(tenant, [id])).connections,
        isEmpty,
      );
      await service.save(tenant, {
        'id': id,
        'url': installed['url'],
        'name': installed['name'],
        'bearer_token': 'fixture-token',
      });
      final checked = await service.test(tenant, id);
      expect(checked['tool_count'], 1);
      expect(service.currentAuthorizationRevision(tenant, id), isNotNull);
      expect(service.currentAuthorizationRevision('tenant-b', id), isNull);
      expect(
        jsonEncode(service.list(tenant)),
        isNot(contains('fixture-token')),
      );

      hasTools = false;
      await expectLater(service.test(tenant, id), throwsStateError);
      expect(service.currentAuthorizationRevision(tenant, id), isNull);
      expect(service.list(tenant).single['tool_count'], isNull);
      expect(service.list(tenant).single['status'], 'failed');
    },
  );

  test(
    'task selection keeps healthy components and tenant-safe failure details',
    () async {
      final healthy = await service.save('tenant-a', {
        'name': 'Healthy',
        'url': 'https://example.com/mcp',
      });
      final disabled = await service.save('tenant-a', {
        'name': 'Disabled',
        'url': 'https://example.com/disabled',
        'enabled': false,
      });
      final disabledKey = 'mcp/tenant-a/${disabled['id']}';
      final disabledDocument = store.get(disabledKey)!;
      store.put(disabledKey, {
        ...disabledDocument.value,
        'enabled': false,
      }, disabledDocument.revision);
      final broken = await service.save('tenant-a', {
        'name': 'Broken',
        'url': 'https://example.com/broken',
        'bearer_token': 'never-expose-this',
      });
      final brokenKey = 'mcp/tenant-a/${broken['id']}';
      final document = store.get(brokenKey)!;
      store.put(brokenKey, {
        ...document.value,
        'encrypted_bearer_token': {
          'version': 99,
          'ciphertext': 'never-expose-this',
        },
      }, document.revision);
      final other = await service.save('tenant-b', {
        'name': 'Other private name',
        'url': 'https://example.com/other',
        'bearer_token': 'other-secret',
      });
      final selected = await service.selectedForTask('tenant-a', [
        disabled['id'],
        broken['id'],
        other['id'],
        healthy['id'],
        healthy['id'],
      ]);
      expect(selected.connections.map((c) => c.id), [healthy['id']]);
      expect(selected.unavailable, hasLength(3));
      expect(selected.unavailable[0]['message'], contains('已停用'));
      expect(selected.unavailable[1]['message'], contains('重新保存'));
      expect(selected.unavailable[2]['name'], 'MCP 连接器');
      final encoded = jsonEncode(selected.unavailable);
      expect(encoded, isNot(contains('never-expose-this')));
      expect(encoded, isNot(contains('Other private name')));
      expect(encoded, isNot(contains('other-secret')));
    },
  );

  test(
    'task selection rejects malformed requests without silently dropping IDs',
    () async {
      for (final request in [
        42,
        ['../escape'],
        List.generate(9, (i) => 'connection-$i'),
      ]) {
        await expectLater(
          service.selectedForTask('tenant-a', request),
          throwsFormatException,
        );
      }
    },
  );

  test(
    'stores bearer tokens encrypted and keeps records tenant-scoped',
    () async {
      final publicRecord = await service.save('tenant-a', {
        'name': 'GitHub',
        'url': 'https://api.githubcopilot.com/mcp/',
        'bearer_token': 'user-secret-token',
      });
      final id = publicRecord['id'] as String;
      final stored = store.get('mcp/tenant-a/$id')!.value;

      expect(jsonEncode(stored), isNot(contains('user-secret-token')));
      expect(publicRecord['has_bearer_token'], isTrue);
      expect(publicRecord.containsKey('bearer_token'), isFalse);
      expect(publicRecord.containsKey('encrypted_bearer_token'), isFalse);
      expect(
        (await service.selected('tenant-a', [id])).single.bearerToken,
        'user-secret-token',
      );
      await expectLater(
        service.selected('tenant-b', [id]),
        throwsA(isA<StateError>()),
      );
    },
  );

  test('updates connection settings without erasing its saved token', () async {
    final saved = await service.save('tenant-a', {
      'name': 'One',
      'url': 'https://example.com/mcp',
      'bearer_token': 'keep-this-token',
      'keywords': [' 论文总结 ', '论文总结', '文献阅读'],
    });
    final updated = await service.save('tenant-a', {
      'id': saved['id'],
      'name': 'Renamed',
      'url': 'https://example.com/mcp',
      'bearer_token': '',
    });

    expect(updated['name'], 'Renamed');
    expect(updated['keywords'], ['论文总结', '文献阅读']);
    final cleared = await service.save('tenant-a', {
      'id': saved['id'],
      'name': 'Renamed',
      'url': 'https://example.com/mcp',
      'keywords': <String>[],
    });
    expect(cleared['keywords'], isEmpty);
    expect(
      (await service.selected('tenant-a', [saved['id']])).single.bearerToken,
      'keep-this-token',
    );
  });

  test(
    'connection icons survive updates and reject executable or external content',
    () async {
      final saved = await service.save('icon-owner', {
        'name': 'My server',
        'url': 'https://example.com/mcp',
        'bearer_token': 'test-token',
        'icon': {'icon_asset': 'book', 'icon_data': ''},
      });
      final updated = await service.save('icon-owner', {
        'id': saved['id'],
        'name': 'Renamed',
        'url': 'https://example.com/mcp',
      });
      expect(updated['icon'], {'icon_asset': 'book', 'icon_data': ''});
      expect(updated['has_bearer_token'], isTrue);
      for (final data in [
        'https://example.com/icon.svg',
        'data:image/svg+xml;base64,${base64Encode(utf8.encode('<svg><script>alert(1)</script></svg>'))}',
      ]) {
        await expectLater(
          service.save('icon-owner', {
            'id': saved['id'],
            'name': 'Renamed',
            'url': 'https://example.com/mcp',
            'icon': {'icon_asset': 'mcp', 'icon_data': data},
          }),
          throwsFormatException,
        );
      }
      expect(service.list('icon-owner').single['icon'], updated['icon']);
    },
  );

  test('accepts public HTTPS endpoints and rejects unsafe URL forms', () {
    expect(
      McpConnectionService.parseRemoteUrl(
        'https://api.githubcopilot.com/mcp/',
      ).scheme,
      'https',
    );
    for (final url in [
      'http://example.com/mcp',
      'https://localhost/mcp',
      'https://127.0.0.1/mcp',
      'https://user:password@example.com/mcp',
      'https://example.com/mcp?token=secret',
    ]) {
      expect(
        () => McpConnectionService.parseRemoteUrl(url),
        throwsA(isA<FormatException>()),
        reason: 'should reject $url',
      );
    }
  });

  test(
    'draft test uses temporary credentials without storing a connection',
    () async {
      McpConnectionCredentials? seen;
      final preview = McpConnectionService(
        store,
        discoverTools: (connection) async {
          seen = connection;
          return [
            {'name': 'search', 'description': 'Search documents'},
          ];
        },
      );
      final result = await preview.testDraft('tenant-a', {
        'name': 'Draft',
        'url': 'https://example.com/mcp',
        'bearer_token': 'temporary-secret',
      });
      expect(seen!.bearerToken, 'temporary-secret');
      expect(result['saved'], isFalse);
      expect(result['tool_count'], 1);
      expect(jsonEncode(result), isNot(contains('temporary-secret')));
      expect(store.list('mcp/'), isEmpty);
    },
  );

  test(
    'saved view reads actual tools and clears them after endpoint edit',
    () async {
      final schema = {
        'type': 'object',
        'properties': {
          'query': {'type': 'string'},
        },
      };
      final connections = McpConnectionService(
        store,
        discoverTools: (_) async => [
          {
            'name': 'search',
            'description': 'Search documents',
            'inputSchema': schema,
          },
        ],
      );
      const introduction = '\n用途第一段。\n\n用途第二段。\n';
      final saved = await connections.save('tenant-a', {
        'name': 'Reading',
        'url': 'https://example.com/mcp',
        'presentation': {
          'short_description': '查资料',
          'display_developer': 'Reading Team',
          'introduction': introduction,
        },
      });
      final id = saved['id'] as String;
      expect(saved['status'], 'connecting');
      final tested = await connections.test('tenant-a', id);
      expect((tested['tools'] as List).single['inputSchema'], schema);
      final ready = connections.list('tenant-a').single;
      expect((ready['tools'] as List).single['name'], 'search');
      expect((ready['tools'] as List).single, isNot(contains('inputSchema')));
      expect(
        connections.storedTools('tenant-a', id).single,
        isNot(contains('inputSchema')),
      );
      expect(
        connections
            .storedTools('tenant-a', id, toolName: 'search')
            .single['inputSchema'],
        schema,
      );
      expect(() => connections.storedTools('tenant-b', id), throwsStateError);
      expect(
        (ready['presentation'] as Map)['display_developer'],
        'Reading Team',
      );
      expect((ready['presentation'] as Map)['introduction'], introduction);
      final edited = await connections.save('tenant-a', {
        'id': id,
        'name': 'New',
        'url': 'https://example.com/new',
        'presentation': {'short_description': '搜索资料'},
      });
      expect(edited['status'], 'connecting');
      expect((edited['presentation'] as Map)['introduction'], introduction);
      expect(edited, isNot(contains('tools')));
      expect(connections.storedTools('tenant-a', id), isEmpty);
      final cleared = await connections.save('tenant-a', {
        'id': id,
        'name': 'New',
        'url': 'https://example.com/new',
        'presentation': {'introduction': ''},
      });
      expect((cleared['presentation'] as Map)['introduction'], '');
    },
  );

  test(
    'draft edits keep stored credentials bound to the tenant and endpoint',
    () async {
      final saved = await service.save('tenant-a', {
        'name': 'Original',
        'url': 'https://example.com/mcp',
        'bearer_token': 'saved-secret',
      });
      final before = jsonEncode(
        store.get('mcp/tenant-a/${saved['id']}')!.value,
      );
      final preview = McpConnectionService(
        store,
        pepper: 'test-pepper-' * 4,
        discoverTools: (connection) async {
          expect(connection.bearerToken, 'saved-secret');
          return [];
        },
      );
      await preview.testDraft('tenant-a', {
        'id': saved['id'],
        'name': 'Unsaved name',
        'url': 'https://example.com/mcp',
      });
      await expectLater(
        preview.testDraft('tenant-a', {
          'id': saved['id'],
          'name': 'Different service on the same host',
          'url': 'https://example.com/new',
        }),
        throwsFormatException,
      );
      expect(
        jsonEncode(store.get('mcp/tenant-a/${saved['id']}')!.value),
        before,
      );
      await expectLater(
        preview.testDraft('tenant-b', {
          'id': saved['id'],
          'name': 'No access',
          'url': 'https://example.com/mcp',
        }),
        throwsStateError,
      );
      await expectLater(
        preview.testDraft('tenant-a', {
          'id': saved['id'],
          'name': 'Other host',
          'url': 'https://other.example/mcp',
        }),
        throwsFormatException,
      );
    },
  );

  test(
    'draft tests reject unsafe inputs and hide transport credentials in errors',
    () async {
      final preview = McpConnectionService(
        store,
        discoverTools: (_) async => throw Exception('Bearer private-value'),
      );
      for (final input in [
        {'name': '', 'url': 'https://example.com/mcp'},
        {'name': 'Bad', 'url': 'https://localhost/mcp'},
        {'name': 'Bad', 'url': 'https://127.0.0.1/mcp'},
        {
          'name': 'Bad',
          'url': 'https://example.com/mcp',
          'bearer_token': 'secret\r\nInjected: yes',
        },
      ]) {
        await expectLater(
          preview.testDraft('tenant-a', input),
          throwsFormatException,
        );
      }
      await expectLater(
        preview.testDraft('tenant-a', {
          'name': 'Good',
          'url': 'https://example.com/mcp',
        }),
        throwsA(
          isA<StateError>().having(
            (error) => error.message,
            'redacted error',
            isNot(contains('private-value')),
          ),
        ),
      );
      expect(store.list('mcp/'), isEmpty);
    },
  );

  test(
    'normalizes verified catalog entries without exposing OAuth secrets',
    () {
      final catalog = {
        'id': 'github',
        'name': 'GitHub',
        'description': 'Repository tools',
        'url': 'https://example.com/mcp',
        'version': '1.2.3',
        'auth_mode': 'oauth',
        'status': 'verified',
        'client_secret': 'do-not-return',
        'keywords': ['代码仓库'],
        'scopes': ['repo'],
      };
      final entry = McpCatalogEntry.fromJson(catalog);

      expect(entry, isNotNull);
      expect(entry!.requiresLogin, isTrue);
      expect(entry.oauthRedirectPath, mcpOAuthCallbackPath);
      final standard = McpCatalogEntry.fromJson({
        ...catalog,
        'oauth_redirect_path': mcpStandardOAuthCallbackPath,
      });
      expect(standard?.oauthRedirectPath, mcpStandardOAuthCallbackPath);
      expect(
        McpCatalogEntry.fromJson({
          ...catalog,
          'oauth_redirect_path': '/unexpected/callback',
        }),
        isNull,
      );
      expect(entry.toPublic(), {
        'id': 'github',
        'name': 'GitHub',
        'description': 'Repository tools',
        'keywords': ['代码仓库'],
        'version': '1.2.3',
        'runtime': 'remote_https',
        'auth_mode': 'oauth',
        'status': 'verified',
      });
      expect(entry.toPublic().containsKey('client_secret'), isFalse);
    },
  );
}
