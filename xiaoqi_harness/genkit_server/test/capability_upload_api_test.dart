import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:genkit/genkit.dart' show CancellationToken;
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';
import 'package:xiaoqi_genkit_server/src/agent_runtime.dart';
import 'package:xiaoqi_genkit_server/src/api.dart';
import 'package:xiaoqi_genkit_server/src/capability_import_service.dart';
import 'package:xiaoqi_genkit_server/src/release.dart';
import 'package:xiaoqi_genkit_server/src/store.dart';

import 'support/agent_capability_chat_api_fixture.dart' show installNotesFromMarket;

class _UnusedRuntime implements XiaoqiAgentRuntime {
  @override
  Future<String> run({
    required String tenantId,
    required String taskId,
    required Map<String, dynamic> request,
    required void Function(String) onDelta,
    required CancellationToken cancellation,
    void Function()? onImageGenerationStarted,
  }) async => throw UnimplementedError();
}

void main() {
  late Directory root;
  late CloudStore store;
  late XiaoqiApi api;
  const token = 'upload-test-token';
  const content =
      '---\nname: upload-test\ndescription: Read supplied input\n---\nExplain the input.\n';
  setUp(() {
    root = Directory.systemTemp.createTempSync('xiaoqi-upload-api-');
    store = CloudStore(root: root.path);
    api = XiaoqiApi(store, _UnusedRuntime());
    store.put('device/${sha256.convert(utf8.encode(token))}', {
      'tenant_id': 'alice',
      'device_id': 'upload-test',
      'auth_method': 'email',
      'account_email': 'owner@example.com',
      'revoked_at': null,
    }, null);
  });
  tearDown(() {
    store.close();
    root.deleteSync(recursive: true);
  });
  Future<Response> call(
    String method,
    String path, {
    Object? body,
    bool auth = true,
    String deviceToken = token,
  }) => api.router.call(
    Request(
      method,
      Uri.parse('http://localhost$path'),
      headers: {
        'x-xiaoqi-contract': apiContractVersion,
        if (auth) 'authorization': 'Bearer $deviceToken',
        if (body != null) 'content-type': 'application/json',
      },
      body: body == null ? null : jsonEncode(body),
    ),
  );
  Future<Map<String, dynamic>> finish(String id) async {
    for (var i = 0; i < 100; i++) {
      final response = await call('GET', '/v1/capabilities/import-jobs/$id');
      final result =
          jsonDecode(await response.readAsString()) as Map<String, dynamic>;
      if (result['status'] != 'running') return result;
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    fail('import job did not finish');
  }

  test(
    'menu changes follow the account without disabling or revising tools',
    () async {
      const path = '/v1/builtin-skill-settings';
      for (final (key, tenant, email) in [
        ('tablet', 'alice', 'owner@example.com'),
        ('other', 'alice', 'other@example.com'),
        ('foreign', 'bob', 'owner@example.com'),
      ]) {
        store.put('device/${sha256.convert(utf8.encode(key))}', {
          'tenant_id': tenant,
          'device_id': key,
          'auth_method': 'email',
          'account_email': email,
        }, null);
      }
      final cap = store.put('cap/alice/demo', {
        'id': 'demo',
        'kind': 'plugin',
        'enabled': true,
        'versions': [],
      }, null);
      final mcp = store.put('mcp/alice/demo', {
        'id': 'demo',
        'enabled': true,
        'status': 'ready',
        'tool_count': 1,
        'activation_id': 'unchanged',
      }, null);
      Future<List> read(String device) async {
        final response = await call('GET', path, deviceToken: device);
        expect(response.statusCode, 200);
        final result = jsonDecode(await response.readAsString());
        expect(result['settings']['conversation-notes'], isTrue);
        expect(result['settings']['note-visualize'], isTrue);
        expect(result['settings']['context-compression'], isTrue);
        return result['menu_overrides'] as List;
      }

      Future<void> change(String device, String item, bool visible) async {
        final response = await call(
          'PUT',
          path,
          deviceToken: device,
          body: {'menu_item': item, 'visible': visible},
        );
        expect(response.statusCode, 200);
      }

      expect(await read('tablet'), isEmpty);
      await change(token, 'builtin:context-compression', true);
      expect(await read('tablet'), ['builtin:context-compression']);
      expect(await read('other'), isEmpty);
      expect(await read('foreign'), isEmpty);
      await change('tablet', 'builtin:context-compression', false);
      expect(await read(token), isEmpty);
      await change(token, 'builtin:conversation-notes', false);
      await change('tablet', 'cap:demo', true);
      await change(token, 'mcp:demo', true);
      await change(token, 'mcp:demo', true);
      expect(await read('tablet'), [
        'builtin:conversation-notes',
        'cap:demo',
        'mcp:demo',
      ]);
      expect(await read('other'), isEmpty);
      expect(await read('foreign'), isEmpty);
      expect(store.get('cap/alice/demo')!.revision, cap.revision);
      expect(store.get('mcp/alice/demo')!.revision, mcp.revision);
      expect(store.get('mcp/alice/demo')!.value['activation_id'], 'unchanged');
      for (final body in [
        {
          'menu_item': 'builtin:conversation-notes',
          'visible': true,
          'enabled': false,
        },
        {'menu_item': 'mcp:../demo', 'visible': true},
        {'menu_item': 'mcp:../demo', 'visible': false},
        {'menu_item': 'unknown:demo', 'visible': false},
        {'menu_item': 'builtin:invalid', 'visible': false},
        {'menu_item': 'cap:nonexistent', 'visible': true},
        {'menu_item': 'builtin:invalid', 'visible': true},
      ]) {
        expect((await call('PUT', path, body: body)).statusCode, 400);
      }
      expect(
        (await call(
          'PUT',
          path,
          deviceToken: 'foreign',
          body: {'menu_item': 'cap:demo', 'visible': true},
        )).statusCode,
        400,
      );
      expect((await call('GET', path, auth: false)).statusCode, 401);
      await change('tablet', 'builtin:conversation-notes', true);
      expect(await read(token), ['cap:demo', 'mcp:demo']);
      expect(
        (await call(
          'DELETE',
          '/v1/capabilities/demo?expected_revision=${cap.revision}',
        )).statusCode,
        200,
      );
      expect(await read(token), ['mcp:demo']);
      expect(
        (await call('DELETE', '/v1/mcp/connections/demo')).statusCode,
        200,
      );
      expect(await read('tablet'), isEmpty);
      expect(store.list('tool-menu/'), isEmpty);
    },
  );

  test(
    'the built-in notes switch inherits and follows legacy visibility and uninstall',
    () async {
      const settings = '/v1/builtin-skill-settings';
      Future<Map> preferences([bool? enabled]) async {
        final response = enabled == null
            ? await call('GET', settings)
            : await call('PUT', settings, body: {
                'id': 'conversation-notes',
                'enabled': enabled,
              });
        expect(response.statusCode, 200);
        return jsonDecode(await response.readAsString())['settings'] as Map;
      }

      expect((await preferences())['conversation-notes'], isTrue);
      installNotesFromMarket(store);
      final (key, installation) = store.list('cap/alice/').single;
      final path = '/v1/capabilities/${installation.value['id']}';
      // A previous server recorded this choice before the built-in existed.
      store.put(key, {...installation.value, 'enabled': false}, installation.revision);
      final disabled = await preferences();
      expect(disabled['conversation-notes'], isFalse);
      expect(disabled['note-visualize'], isFalse);
      expect((await preferences(true))['note-visualize'], isTrue);
      for (final enabled in [false, true]) {
        final change = await call('PATCH', '$path/visibility', body: {
          'expected_revision': store.get(key)!.revision,
          'enabled': enabled,
        });
        expect(change.statusCode, 200);
        expect((await preferences())['conversation-notes'], enabled);
      }
      final removed = await call('DELETE', '$path?expected_revision=${store.get(key)!.revision}');
      expect(removed.statusCode, 200);
      expect((await preferences())['conversation-notes'], isFalse);
      expect((await preferences(true))['conversation-notes'], isTrue);
      expect(store.get(key)!.value['deleted_at'], isNotNull);
    },
  );

  test(
    'plugin keywords save, clear, isolate tenants and reject stale revisions',
    () async {
      final original = store.put('cap/alice/plugin-a', {
        'id': 'plugin-a',
        'kind': 'plugin',
        'name': 'Reader',
        'origin': 'upload',
        'versions': [],
        'enabled': true,
      }, null);
      final saved = await call(
        'PATCH',
        '/v1/capabilities/plugin-a/visibility',
        body: {
          'expected_revision': original.revision,
          'keywords': [' 文献阅读 ', '文献阅读', 'PDF提取'],
        },
      );
      expect(saved.statusCode, 200);
      final value = jsonDecode(await saved.readAsString()) as Map;
      expect(value['record']['keywords'], ['文献阅读', 'PDF提取']);
      expect(value['record']['keywords_edited'], isTrue);
      expect(value['record']['enabled'], isTrue);
      expect(
        (await call(
          'PATCH',
          '/v1/capabilities/plugin-a/visibility',
          body: {
            'expected_revision': original.revision,
            'keywords': ['overwritten'],
          },
        )).statusCode,
        409,
      );
      expect(
        (await call(
          'PATCH',
          '/v1/capabilities/plugin-a/visibility',
          body: {
            'expected_revision': value['cloud_revision'],
            'keywords': [42],
          },
        )).statusCode,
        400,
      );
      store.put('cap/bob/other-plugin', {
        'kind': 'plugin',
        'keywords': ['private'],
      }, null);
      expect(
        (await call(
          'PATCH',
          '/v1/capabilities/other-plugin/visibility',
          body: {'expected_revision': 1, 'keywords': []},
        )).statusCode,
        404,
      );
      final cleared = await call(
        'PATCH',
        '/v1/capabilities/plugin-a/visibility',
        body: {'expected_revision': value['cloud_revision'], 'keywords': []},
      );
      expect(cleared.statusCode, 200);
      expect(store.get('cap/alice/plugin-a')!.value['keywords'], isEmpty);
    },
  );

  test(
    'existing plugin derives keywords from its immutable manifest',
    () async {
      store.putImmutable('tests/plugin-package.zip', {
        '.claude-plugin/plugin.json': utf8.encode(
          '{"keywords":["论文总结","论文总结"]}',
        ),
      });
      store.put('cap/alice/existing-plugin', {
        'id': 'existing-plugin',
        'kind': 'plugin',
        'origin': 'upload',
        'current_version_id': 'v1',
        'versions': [
          {'id': 'v1', 'artifact_key': 'tests/plugin-package.zip'},
        ],
      }, null);
      final response = await call('GET', '/v1/capabilities');
      expect(response.statusCode, 200);
      final body = jsonDecode(await response.readAsString()) as Map;
      expect((body['items'] as List).single['keywords'], ['论文总结']);
      expect(
        store.get('cap/alice/existing-plugin')!.value.containsKey('keywords'),
        isFalse,
      );
    },
  );

  test(
    'upload policy requires auth and returns actual admission limits',
    () async {
      expect(
        (await call(
          'GET',
          '/v1/capabilities/import-policy',
          auth: false,
        )).statusCode,
        401,
      );
      final response = await call('GET', '/v1/capabilities/import-policy');
      expect(response.statusCode, 200);
      final policy = jsonDecode(await response.readAsString());
      expect(
        policy['max_archive_bytes'],
        CapabilityImportService.maxArchiveBytes,
      );
      expect(
        policy['upload_extensions'],
        containsAll(['zip', 'skill', 'tgz', 'tar.gz', 'md']),
      );
    },
  );

  test(
    'upload inspection and install use real tenant-scoped jobs and reject sync bypass',
    () async {
      final accepted = await call(
        'POST',
        '/v1/capabilities/imports',
        body: {
          'file_name': 'SKILL.md',
          'archive_base64': base64Encode(utf8.encode(content)),
        },
      );
      expect(accepted.statusCode, 202);
      final job = await finish(jsonDecode(await accepted.readAsString())['id']);
      expect(job['status'], 'completed');
      final inspection = job['inspection'];
      expect(inspection['source_type'], 'upload');
      final startInstall = await call(
        'POST',
        '/v1/capabilities/install',
        body: {
          'inspection_id': inspection['id'],
          'candidate_id': inspection['candidates'][0]['id'],
        },
      );
      final installed = await finish(
        jsonDecode(await startInstall.readAsString())['id'],
      );
      expect(installed['status'], 'completed');
      final record = installed['record'];
      expect(record['origin'], 'upload');
      expect(record['source']['file_name'], 'SKILL.md');
      final blocked = await call(
        'POST',
        '/v1/capabilities/sync',
        body: {
          'record': {...record, 'origin': 'local'},
          'expected_revision': record['cloud_revision'],
        },
      );
      expect(blocked.statusCode, 400);
      expect(store.get('cap/alice/${record['id']}')!.value['origin'], 'upload');
    },
  );

  test('ambiguous sources and invalid Base64 do not create a job', () async {
    for (final body in [
      {
        'url': 'https://github.com/example/repo',
        'file_name': 'safe.zip',
        'archive_base64': 'YQ==',
      },
      {'file_name': 'safe.zip', 'archive_base64': 'invalid'},
      {'file_name': 'bad.exe', 'archive_base64': 'YQ=='},
    ]) {
      expect(
        (await call('POST', '/v1/capabilities/imports', body: body)).statusCode,
        400,
      );
    }
    expect(store.list('import-job/alice/'), isEmpty);
  });

  test(
    'imported skill drafts save with original file names and content',
    () async {
      const addedFiles = {
        'README.md': 'Original documentation',
        'CHANGELOG.md': 'Original version history',
        'LICENSE': 'Original license',
        'assets/PPT Template/示例 01.html': '<section>Template</section>',
      };
      final source = {'SKILL.md': content, ...addedFiles};
      final archive = Archive();
      for (final entry in source.entries) {
        archive.addFile(ArchiveFile.string(entry.key, entry.value));
      }
      final accepted = await call(
        'POST',
        '/v1/capabilities/imports',
        body: {
          'file_name': 'upload-test.zip',
          'archive_base64': base64Encode(ZipEncoder().encode(archive)),
        },
      );
      expect(accepted.statusCode, 202);
      final job = await finish(jsonDecode(await accepted.readAsString())['id']);
      expect(job['status'], 'completed');
      final inspection = job['inspection'];
      final candidate = (inspection['candidates'] as List).single;
      expect(candidate['status'], 'supported');
      final candidateId = candidate['id'];
      final opened = await call(
        'GET',
        '/v1/capabilities/imports/${inspection['id']}/draft?candidate=$candidateId',
      );
      final imported = jsonDecode(await opened.readAsString()) as Map;
      expect(opened.statusCode, 200, reason: '$imported');
      final draft = imported['draft'] as Map;
      final persisted = await call(
        'PUT',
        '/v1/drafts',
        body: {'expected_revision': 0, 'draft': draft},
      );
      expect(persisted.statusCode, 200);
      final savedDraft = jsonDecode(await persisted.readAsString())['draft'];
      final digest = sha256
          .convert(
            utf8.encode(
              jsonEncode({
                for (final path in source.keys.toList()..sort())
                  path: base64Encode(utf8.encode(source[path]!)),
              }),
            ),
          )
          .toString();
      final id = draft['id'];
      final submitted = await call(
        'POST',
        '/v1/capabilities/sync',
        body: {
          'expected_revision': 0,
          'record': {
            'id': id,
            'kind': 'skill',
            'name': savedDraft['name'],
            'description': savedDraft['description'],
            'current_version_id': 'v1',
            'versions': [
              {
                'id': 'v1',
                'content': savedDraft['content'],
                'content_hash': digest,
                'files': savedDraft['files'],
              },
            ],
          },
        },
      );
      final result = jsonDecode(await submitted.readAsString()) as Map;
      expect(submitted.statusCode, 200, reason: '$result');
      expect(result['record']['current_version_id'], 'v1');
      expect(
        store.getImmutable(
          'tenants/alice/capabilities/$id/versions/v1-$digest.zip',
        ),
        {
          for (final entry in source.entries)
            entry.key: utf8.encode(entry.value),
        },
      );
    },
  );

  test(
    'authored skills still reject unsafe and runtime package paths',
    () async {
      for (final path in [
        '../outside.txt',
        '.xiaoqi/config.json',
        CapabilityImportService.sourceExecutablesPath,
        'package.json',
      ]) {
        final response = await call(
          'POST',
          '/v1/capabilities/sync',
          body: {
            'expected_revision': 0,
            'record': {
              'id': 'upload-test',
              'kind': 'skill',
              'name': 'Upload test',
              'current_version_id': 'v1',
              'versions': [
                {
                  'id': 'v1',
                  'content': content,
                  'files': {path: base64Encode(utf8.encode('{}'))},
                },
              ],
            },
          },
        );
        expect(response.statusCode, 400, reason: path);
        if (!path.startsWith('../')) {
          final error = jsonDecode(await response.readAsString())['error'];
          expect(error['message'], contains(path));
        }
      }
      expect(store.list('cap/alice/'), isEmpty);
    },
  );

  test(
    'cancelled accepted upload retires its inspection without an installation',
    () async {
      final response = await call(
        'POST',
        '/v1/capabilities/imports',
        body: {
          'file_name': 'SKILL.md',
          'archive_base64': base64Encode(utf8.encode(content)),
        },
      );
      final id = jsonDecode(await response.readAsString())['id'];
      expect(
        (await call(
          'POST',
          '/v1/capabilities/import-jobs/$id/cancel',
        )).statusCode,
        200,
      );
      final job = await finish(id);
      expect(job['status'], 'cancelled');
      expect(store.list('import/alice/'), isEmpty);
      expect(store.list('cap/alice/'), isEmpty);
    },
  );

  test(
    'draft MCP tests are authenticated and reject local endpoints without storing anything',
    () async {
      expect(
        (await call(
          'POST',
          '/v1/mcp/connection-tests',
          auth: false,
          body: {},
        )).statusCode,
        401,
      );
      final response = await call(
        'POST',
        '/v1/mcp/connection-tests',
        body: {
          'name': 'Unsafe',
          'url': 'https://127.0.0.1/mcp',
          'bearer_token': 'temporary',
        },
      );
      expect(response.statusCode, 400);
      expect(store.list('mcp/'), isEmpty);
      expect(await response.readAsString(), isNot(contains('temporary')));
    },
  );

  test('repository lookup rejects credentials and invalid origins', () async {
    const path = '/v1/mcp/connection-tests';
    const source = {'repository_url': 'https://github.com/example/tools'};
    final guest = await call('POST', path, auth: false, body: source);
    expect(guest.statusCode, 401);
    for (final body in [
      {...source, 'bearer_token': 'private-fixture'},
      {...source, 'id': 'other-account'},
      {'repository_url': 'https://github.com.example/test/tool'},
      {'repository_url': 'https://github.com/example/tools?token=private-fixture'},
    ]) {
      final response = await call('POST', path, body: body);
      expect(response.statusCode, 400);
      expect(await response.readAsString(), isNot(contains('private-fixture')));
    }
    expect(store.list('mcp/'), isEmpty);
    expect(store.list('import/'), isEmpty);
  });

  test('bounded JSON reader stops consuming an oversized stream', () async {
    var consumed = 0;
    Stream<List<int>> body() async* {
      consumed++;
      yield List<int>.filled(17 * 1024, 32);
      consumed++;
      yield [0];
    }

    final response = await api.router.call(
      Request(
        'POST',
        Uri.parse('http://localhost/v1/mcp/connection-tests'),
        headers: {
          'x-xiaoqi-contract': apiContractVersion,
          'authorization': 'Bearer $token',
          'content-type': 'application/json',
        },
        body: body(),
      ),
    );
    expect(response.statusCode, 400);
    expect(consumed, 1);
  });
}
