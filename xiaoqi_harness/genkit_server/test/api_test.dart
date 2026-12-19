import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:genkit/genkit.dart' show CancellationToken;
import 'package:shelf/shelf.dart';
import 'package:shelf/shelf_io.dart' as shelf_io;
import 'package:test/test.dart';
import 'package:xiaoqi_genkit_server/src/agent_runtime.dart';
import 'package:xiaoqi_genkit_server/src/api.dart';
import 'package:xiaoqi_genkit_server/src/book_search_plugin.dart';
import 'package:xiaoqi_genkit_server/src/book_search_service.dart';
import 'package:xiaoqi_genkit_server/src/code_execution_service.dart';
import 'package:xiaoqi_genkit_server/src/image_service.dart';
import 'package:xiaoqi_genkit_server/src/mcp_connection_service.dart';
import 'package:xiaoqi_genkit_server/src/official_tools.dart';
import 'package:xiaoqi_genkit_server/src/release.dart';
import 'package:xiaoqi_genkit_server/src/store.dart';

class _FakeRuntime implements XiaoqiAgentRuntime {
  void Function(String tenantId, String taskId)? beforeReturn;
  bool emitImageGenerationStarted = false;

  @override
  Future<String> run({
    required String tenantId,
    required String taskId,
    required Map<String, dynamic> request,
    required void Function(String) onDelta,
    required CancellationToken cancellation,
    void Function()? onImageGenerationStarted,
  }) async {
    cancellation.throwIfCancelled();
    onDelta('你好');
    if (emitImageGenerationStarted) onImageGenerationStarted?.call();
    beforeReturn?.call(tenantId, taskId);
    return '你好';
  }
}

class _NetworkRuntime implements XiaoqiAgentRuntime {
  _NetworkRuntime(this.store);

  final CloudStore store;
  var requested = false;
  List<String> authorizedDomains = const [];

  @override
  Future<String> run({
    required String tenantId,
    required String taskId,
    required Map<String, dynamic> request,
    required void Function(String) onDelta,
    required CancellationToken cancellation,
    void Function()? onImageGenerationStarted,
  }) async {
    cancellation.throwIfCancelled();
    if (!requested) {
      requested = true;
      throw const NetworkPermissionRequired(
        ['example.com'],
        '读取公开资料',
        approvalHash:
            'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
        scopeHash:
            'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb',
      );
    }
    final grant =
        store.get('task/$tenantId/$taskId')!.value['tool_authorizations']
            as Map;
    if (grant['aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa'] !=
        true) {
      throw StateError('exact authorization missing');
    }
    authorizedDomains = ['example.com'];
    onDelta('读取完成');
    return '读取完成';
  }
}

class _FailingRuntime implements XiaoqiAgentRuntime {
  _FailingRuntime(this.error);

  final Object error;

  @override
  Future<String> run({
    required String tenantId,
    required String taskId,
    required Map<String, dynamic> request,
    required void Function(String) onDelta,
    required CancellationToken cancellation,
    void Function()? onImageGenerationStarted,
  }) async {
    throw error;
  }
}

void main() {
  late Directory directory;
  late CloudStore store;
  late XiaoqiApi api;
  late _FakeRuntime runtime;
  late String token;

  setUp(() {
    directory = Directory.systemTemp.createTempSync('xiaoqi-api-test-');
    store = CloudStore(root: directory.path);
    runtime = _FakeRuntime();
    api = XiaoqiApi(store, runtime);
    token = 'test-owner-token';
    store.put('device/${sha256.convert(utf8.encode(token))}', {
      'tenant_id': 'personal',
      'device_id': 'device-test',
      'auth_method': 'email',
      'account_email': 'owner@example.com',
      'revoked_at': null,
    }, null);
  });
  tearDown(() {
    store.close();
    directory.deleteSync(recursive: true);
  });

  Future<Response> call(
    String method,
    String path, {
    Object? body,
    bool auth = true,
    String? deviceToken,
  }) => api.router.call(
    Request(
      method,
      Uri.parse('http://localhost$path'),
      headers: {
        'x-xiaoqi-contract': apiContractVersion,
        if (auth) 'authorization': 'Bearer ${deviceToken ?? token}',
        if (body != null) 'content-type': 'application/json',
      },
      body: body == null ? null : jsonEncode(body),
    ),
  );

  test('requires owner device authentication', () async {
    final response = await call('GET', '/v1/capabilities', auth: false);
    expect(response.statusCode, 401);
  });

  test('downloads original artifact bytes with ASCII and UTF-8 names', () async {
    const task = 'artifact-download';
    const mediaType =
        'application/vnd.openxmlformats-officedocument.wordprocessingml.document';
    const bytes = [80, 75, 3, 4, 255];
    const names = {
      'ascii': 'study-notes.docx',
      'unicode': "学习笔记 (1)' + 100%.docx",
    };
    final artifacts = <Map<String, Object>>[];
    for (final entry in names.entries) {
      final key = 'tenants/personal/tasks/$task/artifacts/${entry.key}';
      store.putTaskBlob(key, bytes);
      artifacts.add({
        'id': entry.key,
        'name': entry.value,
        'object_key': key,
        'media_type': mediaType,
        'size': bytes.length,
      });
    }
    final unowned = store.put('task/personal/$task', {
      'artifacts': artifacts,
    }, null);
    expect(
      (await call('GET', '/v1/agent/tasks/$task/artifacts/ascii')).statusCode,
      HttpStatus.notFound,
    );
    store.put('task/personal/$task', {
      'device_id': 'device-test',
      'artifacts': artifacts,
    }, unowned.revision);

    final server = await shelf_io.serve(
      api.handler,
      InternetAddress.loopbackIPv4,
      0,
    );
    final client = HttpClient();
    addTearDown(() async {
      client.close(force: true);
      await server.close(force: true);
    });

    for (final entry in names.entries) {
      final request = await client.getUrl(
        Uri.http(
          '127.0.0.1:${server.port}',
          '/v1/agent/tasks/$task/artifacts/${entry.key}',
        ),
      );
      request.headers
        ..set(HttpHeaders.authorizationHeader, 'Bearer $token')
        ..set('x-xiaoqi-contract', apiContractVersion);
      final response = await request.close().timeout(
        const Duration(seconds: 3),
      );
      expect(response.statusCode, HttpStatus.ok);
      expect(response.headers.contentType?.mimeType, mediaType);
      expect(response.contentLength, bytes.length);
      expect(await response.expand((chunk) => chunk).toList(), bytes);

      final disposition = response.headers.value('content-disposition')!;
      expect(
        disposition,
        matches(
          RegExp(
            r'^attachment; filename="[A-Za-z0-9 ._-]+\.docx"; filename\*=UTF-8\x27\x27',
          ),
        ),
      );
      final encoded = disposition.split("filename*=UTF-8''").last;
      expect(encoded, matches(RegExp(r'^[A-Za-z0-9_.%~-]+$')));
      expect(Uri.decodeComponent(encoded), entry.value);
      if (entry.key == 'ascii') {
        expect(disposition, contains('filename="study-notes.docx"'));
      } else {
        expect(encoded, endsWith('%20%281%29%27%20%2B%20100%25.docx'));
      }
    }
  });

  test(
    'both OAuth callback addresses handle expired state privately',
    () async {
      for (final path in [mcpOAuthCallbackPath, mcpStandardOAuthCallbackPath]) {
        final response = await api.handler(
          Request(
            'GET',
            Uri.parse('http://localhost$path?state=expired&code=fake'),
          ),
        );
        expect(response.statusCode, 200);
        expect(response.headers['cache-control'], 'no-store');
        expect(response.headers['referrer-policy'], 'no-referrer');
        expect(await response.readAsString(), contains('登录已过期'));
      }
    },
  );

  test(
    'book search HTTP routes authenticate, stop early and honor the switch',
    () async {
      OfficialTools(store).setEnabled('online-book-search', true, 0);
      const id = 'book-search-early-stop';
      const settings = '/v1/book-search-settings';
      const searches = '/v1/book-searches';
      const search = '$searches/$id';
      const resolve = '$search/candidates/hello-python/resolve';
      const startBody = {'id': id, 'query': 'Hello 算法'};
      const otherToken = 'test-other-device-token';
      store.put('device/${sha256.convert(utf8.encode(otherToken))}', {
        'tenant_id': 'personal',
        'device_id': 'other-device',
        'auth_method': 'email',
        'account_email': 'owner@example.com',
        'revoked_at': null,
      }, null);

      expect((await call('GET', settings, auth: false)).statusCode, 401);
      expect(
        (await call('POST', searches, auth: false, body: startBody)).statusCode,
        401,
      );
      expect((await call('POST', '$search/stop', auth: false)).statusCode, 401);
      expect(
        (await call('POST', resolve, auth: false, body: {})).statusCode,
        401,
      );
      final initial = await call('GET', settings);
      expect(initial.statusCode, 200);
      expect(jsonDecode(await initial.readAsString()), {'enabled': true});

      // Closing the window may reach the server before its start request.
      final stopped = await call('POST', '$search/stop');
      expect(stopped.statusCode, 200);
      final snapshot = jsonDecode(await stopped.readAsString());
      expect(snapshot, {
        'id': id,
        'query': '',
        'status': 'stopped',
        'revision': 1,
        'attemptsUsed': 0,
        'attemptsRemaining': 5,
        'candidates': [],
      });
      final delayed = await call('POST', searches, body: startBody);
      expect(delayed.statusCode, 200);
      expect(jsonDecode(await delayed.readAsString()), snapshot);
      final read = await call('GET', search);
      expect(read.statusCode, 200);
      expect(jsonDecode(await read.readAsString()), snapshot);
      expect(
        (await call('GET', search, deviceToken: otherToken)).statusCode,
        404,
      );
      expect((await call('POST', resolve, body: {})).statusCode, 409);

      final disabled = await call('PUT', settings, body: {'enabled': false});
      expect(disabled.statusCode, 200);
      expect(jsonDecode(await disabled.readAsString()), {'enabled': false});
      for (final response in [
        await call('POST', searches, body: startBody),
        await call('GET', search),
        await call('POST', resolve, body: {}),
      ]) {
        expect(response.statusCode, 403);
        expect(jsonDecode(await response.readAsString()), {
          'error': {'message': '网上找书已关闭'},
        });
      }
      expect((await call('POST', '$search/stop')).statusCode, 200);
    },
  );

  test(
    'only the owner can accept and download the verified alternate file',
    () async {
      OfficialTools(store).setEnabled('online-book-search', true, 0);
      const id = 'book-search-accept-0001';
      const candidate = 'alternate-edition';
      const path = '/v1/book-searches/$id/candidates/$candidate';
      final contents = List<int>.filled(256, 42);
      final sha = sha256.convert(contents).toString();
      final plugin = BookSearchPlugin(
        store,
        find: (_, _) => Stream.value(
          BookSearchCandidate(
            id: candidate,
            title: '测试书',
            author: '测试作者',
            edition: '第2版',
            format: 'epub',
            language: '简体中文',
            sourceName: '作者发布页',
            sourceUri: Uri.https('books.example', '/book'),
            downloadUri: Uri.https('books.example', '/book.epub'),
            alternateEdition: true,
          ),
        ),
        acquire: (_, _) async {
          final temp = directory.createTempSync('acquire-');
          return File('${temp.path}/test.epub')..writeAsBytesSync(contents);
        },
      );
      api = XiaoqiApi(
        store,
        GenkitXiaoqiAgentRuntime(
          store,
          ImageService(store),
          bookSearch: plugin,
        ),
      );
      const otherToken = 'unrelated-book-search-device';
      store.put('device/${sha256.convert(utf8.encode(otherToken))}', {
        'tenant_id': 'personal',
        'device_id': 'other-device',
        'auth_method': 'email',
        'account_email': 'owner@example.com',
        'revoked_at': null,
      }, null);
      expect(
        (await call(
          'POST',
          '/v1/book-searches',
          body: {'id': id, 'query': '《测试书》中文第3版 EPUB'},
        )).statusCode,
        200,
      );
      final snapshot = await plugin.searches.wait(
        owner: 'device/${sha256.convert(utf8.encode(token))}',
        id: id,
      );
      final row = (snapshot['candidates'] as List).single as Map;
      expect(row['verified'], isFalse);
      expect(row['downloadable'], isTrue);
      expect(row['importable'], isFalse);
      expect(row['confirmationReason'], contains('第3版'));
      expect(row.containsKey('fileSha256'), isFalse);
      final candidateToken = row['candidateToken'] as String;
      expect((await call('GET', '$path/file')).statusCode, 404);
      expect((await call('POST', '$path/resolve', body: {})).statusCode, 409);
      expect(
        (await call(
          'POST',
          '$path/resolve',
          body: {'acceptedCandidateToken': 'a' * 64},
        )).statusCode,
        409,
      );
      expect(
        (await call(
          'POST',
          '$path/resolve',
          deviceToken: otherToken,
          body: {'acceptedCandidateToken': candidateToken},
        )).statusCode,
        404,
      );

      final accepted = await call(
        'POST',
        '$path/resolve',
        body: {'acceptedCandidateToken': candidateToken},
      );
      expect(accepted.statusCode, 200);
      final resolved = jsonDecode(await accepted.readAsString()) as Map;
      expect(resolved['importable'], isTrue);
      expect(resolved['fileSha256'], sha);
      expect(resolved.containsKey('acceptedSha256'), isFalse);
      expect(resolved.containsKey('acceptedCandidateToken'), isFalse);
      expect(resolved['candidateToken'], candidateToken);
      expect(
        (await call('GET', '$path/file', deviceToken: otherToken)).statusCode,
        404,
      );
      final response = await call('GET', '$path/file');
      expect(response.statusCode, 200);
      expect(response.headers['x-book-sha256'], sha);
      expect(await response.read().expand((bytes) => bytes).toList(), contents);
      final after = plugin.searches.read(
        owner: 'device/${sha256.convert(utf8.encode(token))}',
        id: id,
      );
      expect((after['candidates'] as List).single['importable'], isFalse);
      expect(
        (await call('POST', '/v1/book-searches/$id/stop')).statusCode,
        200,
      );
      expect((await call('GET', '$path/file')).statusCode, 409);
    },
  );

  test(
    'MCP catalog is authenticated and returns only configured entries',
    () async {
      final unauthenticated = await call('GET', '/v1/mcp/catalog', auth: false);
      expect(unauthenticated.statusCode, 401);

      final response = await call('GET', '/v1/mcp/catalog');
      expect(response.statusCode, 200);
      final items = (jsonDecode(await response.readAsString())['items'] as List)
          .cast<Map>();
      final github = items.singleWhere(
        (entry) => entry['id'] == 'github-repositories-readonly',
      );
      expect(github['auth_mode'], 'oauth');
      expect(github['auth_methods'], ['oauth']);
      final githubPreview = await call(
        'POST',
        '/v1/mcp/connection-tests',
        body: {'name': github['name'], 'url': github['url']},
      );
      expect(
        jsonDecode(await githubPreview.readAsString())['auth_methods'],
        github['auth_methods'],
      );
      expect(
        github['url'],
        'https://api.githubcopilot.com/mcp/x/repos/readonly',
      );
      expect(github.containsKey('client_secret'), isFalse);
      expect(items.map((entry) => entry['id']), isNot(contains('feishu')));
    },
  );

  test(
    'public homepage is static, self-contained and separate from login',
    () async {
      final serve = api.handler;
      final first = await serve(
        Request('GET', Uri.parse('https://pi.example/')),
      );
      expect(first.statusCode, 200);
      expect(first.headers['content-type'], 'text/html; charset=utf-8');
      expect(first.headers['cache-control'], 'public, max-age=3600');
      expect(first.headers['referrer-policy'], 'no-referrer');
      expect(
        first.headers['content-security-policy'],
        contains("default-src 'none'"),
      );
      expect(
        first.headers['content-security-policy'],
        contains("frame-ancestors 'none'"),
      );
      expect(first.headers.containsKey('set-cookie'), isFalse);
      final page = await first.readAsString();
      expect(utf8.encode(page).length, lessThan(16 * 1024));
      expect(page, contains('π · AI 阅读与学习伙伴'));
      expect(page, contains('如何断开连接'));
      // The favicon declares the SVG namespace. It is not a network request.
      expect(
        page.replaceAll('http://www.w3.org/2000/svg', ''),
        isNot(
          contains(
            RegExp(
              r'<(?:script|form|iframe|img)\b|xiaoqi://|https?://',
              caseSensitive: false,
            ),
          ),
        ),
      );
      final other = await serve(
        Request(
          'GET',
          Uri.parse(
            'https://unknown.example/?code=unused-code&state=unused-state',
          ),
          headers: {
            'authorization': 'Bearer $token',
            'x-forwarded-host': 'other.example',
          },
        ),
      );
      expect(await other.readAsString(), page);
      final head = await serve(
        Request('HEAD', Uri.parse('https://pi.example/')),
      );
      expect(head.statusCode, 200);
      expect(await head.readAsString(), isEmpty);
      final private = await call('GET', '/v1/mcp/connections', auth: false);
      expect(private.statusCode, 401);
    },
  );

  test(
    'public MCP client metadata ignores the request host without a device session',
    () async {
      final response = await api.router.call(
        Request(
          'GET',
          Uri.parse(
            'https://untrusted.example.test$mcpOAuthClientMetadataPath',
          ),
          headers: {
            'host': 'untrusted.example.test',
            'x-forwarded-host': 'forwarded.example.test',
          },
        ),
      );
      expect(response.headers['content-type'], startsWith('application/json'));
      final body = await response.readAsString();
      expect(body, isNot(contains('untrusted.example.test')));
      expect(body, isNot(contains('forwarded.example.test')));
      expect(body, isNot(contains(token)));
      expect(body, isNot(contains('client_secret')));
      final json = jsonDecode(body) as Map;
      try {
        final configured = McpConnectionService(store).oauthClientMetadata();
        expect(response.statusCode, 200);
        expect(json, configured);
      } on McpConnectionError catch (error) {
        expect(error.code, 'oauth_unavailable');
        expect(response.statusCode, 503);
        expect(json['error']['code'], 'oauth_unavailable');
        expect(json.containsKey('client_id'), isFalse);
      }
    },
  );

  test(
    'MCP client metadata publishes only the configured HTTPS callbacks and public fields',
    () {
      const origin = 'https://pi.example.test:8443';
      final service = McpConnectionService(
        store,
        publicHost: '$origin/',
        githubClientId: 'private-registration',
        githubClientSecret: 'private-secret',
      );
      expect(service.oauthClientMetadata(), {
        'client_id': '$origin/v1/mcp/oauth/client.json',
        'client_name': 'π',
        'client_uri': '$origin/',
        'redirect_uris': [
          '$origin/v1/mcp/oauth/callback',
          '$origin/oauth/callback',
        ],
        'grant_types': ['authorization_code', 'refresh_token'],
        'response_types': ['code'],
        'token_endpoint_auth_method': 'none',
      });
      for (final host in ['', 'http://pi.example.test', '$origin/other']) {
        expect(
          McpConnectionService(store, publicHost: host).oauthClientMetadata,
          throwsA(
            isA<McpConnectionError>().having(
              (error) => error.code,
              'code',
              'oauth_unavailable',
            ),
          ),
        );
      }
    },
  );

  test(
    'both public OAuth callbacks keep unknown attempts private and never auto-open the app',
    () async {
      for (final path in [mcpOAuthCallbackPath, mcpStandardOAuthCallbackPath]) {
        final result = await call(
          'GET',
          '$path?state=unknown&code=private-code',
          auth: false,
        );
        expect(result.statusCode, 200);
        expect(result.headers['cache-control'], 'no-store');
        expect(result.headers['referrer-policy'], 'no-referrer');
        expect(
          result.headers['content-security-policy'],
          contains("frame-ancestors 'none'"),
        );
        final html = await result.readAsString();
        expect(html, isNot(contains('private-code')));
        expect(html, isNot(contains('http-equiv="refresh"')));
        expect(html, contains('返回 π'));
      }
    },
  );

  test(
    'MCP cancellation binds the authenticated account, connection and attempt',
    () async {
      const path = '/v1/mcp/installations/fixture/login/cancel';
      const body = {'state': 'attempt'};
      const record = 'mcp-oauth/personal/attempt';
      store.put(record, {'connection_id': 'fixture'}, null);
      store.put('mcp-oauth-state/attempt', {'tenant': 'personal'}, null);
      expect(
        (await call('POST', path, auth: false, body: body)).statusCode,
        401,
      );
      expect(
        (await call('POST', path, body: {'state': '../'})).statusCode,
        400,
      );
      expect(store.get(record), isNotNull);
      final result = await call('POST', path, body: body);
      expect(jsonDecode(await result.readAsString()), {'cancelled': true});
      expect(store.get(record), isNull);
      expect(store.get('mcp-oauth-state/attempt'), isNull);
      final repeated = await call('POST', path, body: body);
      expect(jsonDecode(await repeated.readAsString()), {'cancelled': false});
    },
  );

  test(
    'MCP failure adds a stable code to the compatible error envelope',
    () async {
      store.put('mcp/personal/no-login', {
        'id': 'no-login',
        'name': 'Public service',
        'url': 'https://public.example.test/mcp',
        'auth_mode': 'none',
      }, null);
      final response = await call(
        'POST',
        '/v1/mcp/installations/no-login/login',
      );
      expect(response.statusCode, 503);
      final error = jsonDecode(await response.readAsString())['error'];
      expect(error['message'], isNotEmpty);
      expect(error['code'], 'oauth_unavailable');
    },
  );

  test(
    'rejects missing contract and reports both versions before normal API use',
    () async {
      final response = await api.router.call(
        Request(
          'GET',
          Uri.parse('http://localhost/v1/capabilities'),
          headers: {'authorization': 'Bearer $token'},
        ),
      );
      expect(response.statusCode, 426);
      expect(await response.readAsString(), contains('接口版本'));
      final health = await call('GET', '/health');
      expect(
        jsonDecode(await health.readAsString())['api_contract_version'],
        apiContractVersion,
      );
    },
  );

  test('import job and inspection lookups are tenant-scoped', () async {
    store.put('import-job/other/private', {'status': 'completed'}, null);
    final response = await call('GET', '/v1/capabilities/import-jobs/private');
    expect(response.statusCode, 404);
    expect(
      (await call(
        'POST',
        '/v1/capabilities/import-jobs/private/cancel',
      )).statusCode,
      404,
    );
  });

  test(
    'capability switches reject nonboolean values before mutation',
    () async {
      for (final field in ['enabled', 'show_in_menu']) {
        final response = await call(
          'PATCH',
          '/v1/capabilities/example/visibility',
          body: {field: 'false', 'expected_revision': 1},
        );
        expect(response.statusCode, 400);
        expect(store.get('cap/personal/example'), isNull);
      }
    },
  );

  test('new tasks discard the removed network flag', () async {
    Future<void> createTask(String taskId, {String? networkMode}) async {
      final body = <String, Object?>{
        'task_id': taskId,
        'messages': [
          {'role': 'user', 'content': '你好'},
        ],
        'model_id': 'deepseek-flash',
        'reasoning_level': 'medium',
        'materials': [],
        if (networkMode != null) 'network_mode': networkMode,
      };
      final response = await call('POST', '/v1/agent/tasks', body: body);
      expect(response.statusCode, 202);
      expect(
        store.get('task/personal/$taskId')!.value.containsKey('network_mode'),
        isFalse,
      );
    }

    await createTask('task-network-default');
    await createTask('task-network-legacy', networkMode: 'auto');
    await createTask('task-network-legacy-on', networkMode: 'on');
  });

  test('requires owner device authentication for chat completions', () async {
    final response = await call(
      'POST',
      '/v1/chat/completions',
      body: {
        'messages': [
          {'role': 'user', 'content': 'hello'},
        ],
      },
      auth: false,
    );
    expect(response.statusCode, 401);
  });

  test(
    'preserves draft conflict behavior and task event stream format',
    () async {
      final saved = await call(
        'PUT',
        '/v1/drafts',
        body: {
          'draft': {'id': 'draft-1', 'content': 'hello'},
        },
      );
      expect(saved.statusCode, 200);
      final savedJson = jsonDecode(await saved.readAsString()) as Map;
      expect(savedJson['cloud_revision'], 1);

      final conflict = await call(
        'PUT',
        '/v1/drafts',
        body: {
          'draft': {'id': 'draft-1', 'content': 'stale'},
          'expected_revision': 4,
        },
      );
      expect(conflict.statusCode, 409);

      final created = await call(
        'POST',
        '/v1/agent/tasks',
        body: {
          'task_id': 'task-test',
          'messages': [
            {'role': 'user', 'content': 'hi'},
          ],
          'model_id': 'deepseek-flash',
          'reasoning_level': 'medium',
          'materials': [],
        },
      );
      expect(created.statusCode, 202);
      Map events = {};
      for (var i = 0; i < 40; i++) {
        final response = await call(
          'GET',
          '/v1/agent/tasks/task-test/events?after=-1',
        );
        events = jsonDecode(await response.readAsString()) as Map;
        if (events['status'] == 'succeeded') break;
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(events['status'], 'succeeded');
      final taskResponse = await call('GET', '/v1/agent/tasks/task-test');
      final task = jsonDecode(await taskResponse.readAsString()) as Map;
      expect(task['status'], 'succeeded');
      final entries = events['events'] as List;
      expect(
        entries.map((event) => event['type']),
        containsAll(['assistant_delta', 'completed']),
      );
    },
  );

  test('returns generated artifacts in the completed task event', () async {
    runtime.emitImageGenerationStarted = true;
    runtime.beforeReturn = (tenantId, taskId) {
      final key = 'task/$tenantId/$taskId';
      final current = store.get(key)!;
      store.put(key, {
        ...current.value,
        'artifacts': [
          {
            'id': 'image-1',
            'name': 'result.png',
            'media_type': 'image/png',
            'size': 3,
            'sha256': 'a' * 64,
            'object_key': 'private/path',
          },
        ],
      }, current.revision);
    };
    await call(
      'POST',
      '/v1/agent/tasks',
      body: {
        'task_id': 'task-image',
        'messages': [
          {'role': 'user', 'content': '生成一张图片'},
        ],
        'model_id': 'deepseek-flash',
        'reasoning_level': 'medium',
        'materials': [],
      },
    );

    Map events = {};
    for (var i = 0; i < 40; i++) {
      final response = await call(
        'GET',
        '/v1/agent/tasks/task-image/events?after=-1',
      );
      events = jsonDecode(await response.readAsString()) as Map;
      if (events['status'] == 'succeeded') break;
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    final completed = (events['events'] as List).cast<Map>().firstWhere(
      (event) => event['type'] == 'completed',
    );
    expect(
      (events['events'] as List).cast<Map>().map((event) => event['type']),
      contains('image_generation_started'),
    );
    final artifact = (completed['artifacts'] as List).single as Map;
    expect(artifact['id'], 'image-1');
    expect(artifact.containsKey('object_key'), isFalse);
  });

  test(
    'keeps text and marks an image-only miss as partially completed',
    () async {
      runtime.emitImageGenerationStarted = true;
      runtime.beforeReturn = (tenantId, taskId) {
        final key = 'task/$tenantId/$taskId';
        final task = store.get(key)!;
        store.put(key, {
          ...task.value,
          'turn_scope': {'mode': 'create', 'image_limit': 1},
        }, task.revision);
      };
      await call(
        'POST',
        '/v1/agent/tasks',
        body: {
          'task_id': 'task-image-partial',
          'messages': [
            {'role': 'user', 'content': '生成一张图片'},
          ],
          'model_id': 'deepseek-flash',
          'reasoning_level': 'medium',
          'materials': [],
        },
      );

      Map<String, dynamic> task = {};
      for (var i = 0; i < 40; i++) {
        final response = await call(
          'GET',
          '/v1/agent/tasks/task-image-partial',
        );
        task = Map<String, dynamic>.from(
          jsonDecode(await response.readAsString()) as Map,
        );
        if (task['status'] == 'partially_completed') break;
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(task['status'], 'partially_completed');
      expect(task['partial_reason'], 'requested_image_missing');
      expect(task['result'], contains('你好'));
      expect(task['result'], contains('图片未生成'));
    },
  );

  test(
    'explains Ark overdue balance for an automatically called image tool',
    () async {
      api = XiaoqiApi(
        store,
        _FailingRuntime(
          HttpException(
            'AgentError(INTERNAL): tool "generate_image" failed: '
            'HttpException: 生图服务返回错误 (403): The request failed because '
            'your account has an overdue balance. Request id: test-request-id',
          ),
        ),
      );
      await call(
        'POST',
        '/v1/agent/tasks',
        body: {
          'task_id': 'task-image-overdue',
          'messages': [
            {'role': 'user', 'content': '生成一张动漫风景图'},
          ],
          'model_id': 'deepseek-flash',
          'reasoning_level': 'medium',
          'materials': [],
        },
      );

      Map<String, dynamic> task = {};
      for (var i = 0; i < 40; i++) {
        final response = await call(
          'GET',
          '/v1/agent/tasks/task-image-overdue',
        );
        task = Map<String, dynamic>.from(
          jsonDecode(await response.readAsString()) as Map,
        );
        if (task['status'] == 'failed') break;
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }

      expect(task['status'], 'failed');
      expect(task['error_code'], 'ark_account_overdue');
      expect(task['error'], contains('欠款'));
      expect(task['error'], contains('Seedream'));
    },
  );

  test('resumes a task after the requested domain is authorized', () async {
    final networkRuntime = _NetworkRuntime(store);
    api = XiaoqiApi(store, networkRuntime);
    final created = await call(
      'POST',
      '/v1/agent/tasks',
      body: {
        'task_id': 'task-network',
        'messages': [
          {'role': 'user', 'content': '查找资料'},
        ],
        'model_id': 'deepseek-flash',
        'reasoning_level': 'medium',
        'materials': [],
      },
    );
    expect(created.statusCode, 202);

    Map events = {};
    for (var i = 0; i < 40; i++) {
      final response = await call(
        'GET',
        '/v1/agent/tasks/task-network/events?after=-1',
      );
      events = jsonDecode(await response.readAsString()) as Map;
      if (events['status'] == 'awaiting_network_permission') break;
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(events['status'], 'awaiting_network_permission');
    expect(
      (events['events'] as List).map((event) => event['type']),
      contains('network_permission_required'),
    );

    final missingHash = await call(
      'POST',
      '/v1/agent/tasks/task-network/authorize-network',
      body: {
        'domains': ['example.com'],
      },
    );
    expect(missingHash.statusCode, 400);
    final staleHash = await call(
      'POST',
      '/v1/agent/tasks/task-network/authorize-network',
      body: {
        'domains': ['example.com'],
        'approval_hash':
            'cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc',
      },
    );
    expect(staleHash.statusCode, 409);
    final permissionEvent = (events['events'] as List)
        .whereType<Map>()
        .lastWhere((event) => event['type'] == 'network_permission_required');
    final (taskKey, beforeQuota) = store
        .list('task/', limit: 10)
        .singleWhere((entry) => entry.$2.value['task_id'] == 'task-network');
    store.put(taskKey, {
      ...beforeQuota.value,
      'tool_authorizations': {
        for (var i = 0; i < 128; i++) 'proposal-$i': true,
      },
    }, beforeQuota.revision);
    final overQuota = await call(
      'POST',
      '/v1/agent/tasks/task-network/authorize-network',
      body: {
        'domains': ['example.com'],
        'approval_hash': permissionEvent['approval_hash'],
      },
    );
    expect(overQuota.statusCode, 429);
    expect(store.get(taskKey)!.value['status'], 'awaiting_network_permission');
    store.put(taskKey, beforeQuota.value, store.get(taskKey)!.revision);
    final authorized = await call(
      'POST',
      '/v1/agent/tasks/task-network/authorize-network',
      body: {
        'domains': ['example.com'],
        'approval_hash': permissionEvent['approval_hash'],
      },
    );
    expect(authorized.statusCode, 200);

    for (var i = 0; i < 40; i++) {
      final response = await call(
        'GET',
        '/v1/agent/tasks/task-network/events?after=-1',
      );
      events = jsonDecode(await response.readAsString()) as Map;
      if (events['status'] == 'completed') break;
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(events['status'], 'succeeded');
    expect(networkRuntime.authorizedDomains, ['example.com']);
  });
}
