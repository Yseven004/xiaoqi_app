import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:genkit/genkit.dart' show CancellationToken;
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';
import 'package:xiaoqi_genkit_server/src/agent_runtime.dart';
import 'package:xiaoqi_genkit_server/src/agent_skill_authoring.dart';
import 'package:xiaoqi_genkit_server/src/api.dart';
import 'package:xiaoqi_genkit_server/src/capability_import_service.dart';
import 'package:xiaoqi_genkit_server/src/release.dart';
import 'package:xiaoqi_genkit_server/src/selected_skills.dart';
import 'package:xiaoqi_genkit_server/src/skill_market.dart';
import 'package:xiaoqi_genkit_server/src/store.dart';

class _NoModel implements XiaoqiAgentRuntime {
  @override
  Future<String> run({
    required String tenantId,
    required String taskId,
    required Map<String, dynamic> request,
    required void Function(String) onDelta,
    required CancellationToken cancellation,
    void Function()? onImageGenerationStarted,
  }) async => throw StateError('Market operations must not invoke a model');
}

void main() {
  late Directory directory;
  late CloudStore store;
  late XiaoqiApi api;
  const content =
      '---\nname: "paper-reader"\ndescription: "Read supplied papers"\n---\nExplain evidence and limitations.\n';
  setUp(() {
    directory = Directory.systemTemp.createTempSync('xiaoqi-skill-market-');
    store = CloudStore(root: directory.path);
    api = XiaoqiApi(
      store,
      _NoModel(),
      officialCatalogRefresher: (_) async => {'updated_count': 0},
    );
    for (final tenant in ['alice', 'bob']) {
      store.put('device/${sha256.convert(utf8.encode(tenant))}', {
        'tenant_id': tenant,
        'device_id': '$tenant-device',
        'auth_method': 'email',
        'account_email': 'owner@example.com',
        'revoked_at': null,
      }, null);
    }
  });
  tearDown(() {
    store.close();
    directory.deleteSync(recursive: true);
  });
  Future<(int, Map<String, dynamic>)> call(
    String method,
    String path, {
    String tenant = 'alice',
    Object? body,
  }) async {
    final response = await api.router.call(
      Request(
        method,
        Uri.parse('http://localhost$path'),
        headers: {
          'authorization': 'Bearer $tenant',
          'x-xiaoqi-contract': apiContractVersion,
          if (body != null) 'content-type': 'application/json',
        },
        body: body == null ? null : jsonEncode(body),
      ),
    );
    return (
      response.statusCode,
      Map<String, dynamic>.from(
        jsonDecode(await response.readAsString()) as Map,
      ),
    );
  }

  Map<String, dynamic> record({String title = '论文精读'}) => {
    'id': 'skill-a',
    'kind': 'skill',
    'name': 'paper-reader',
    'description': 'Read supplied papers',
    'current_version_id': 'version-a',
    'versions': [
      {
        'id': 'version-a',
        'number': 1,
        'content': content,
        'content_hash': sha256.convert(utf8.encode(content)).toString(),
        'files': <String, String>{},
      },
    ],
    'presentation': {
      'title': title,
      'introduction': '说明研究方法和证据。',
      'icon_asset': 'research',
      'images': [],
    },
  };

  test(
    'author submission limits the visible intro and keeps skill instructions',
    () async {
      const longDescription =
          'Use when the reader asks to compare experimental evidence in supplied papers.';
      const skill =
          '---\nname: paper-reader\ndescription: $longDescription\n---\nExplain the evidence.\n';
      final digest = sha256.convert(utf8.encode(skill)).toString();
      final authored = record()..['description'] = longDescription;
      final version = (authored['versions'] as List).single as Map;
      version['content'] = skill;
      version['content_hash'] = digest;
      final presentation = authored['presentation'] as Map;
      const introduction = '\n用途说明。\n\n适用场景。\n';
      presentation['introduction'] = introduction;
      final overlong = List.filled(25, '👩🏽‍🔬').join();
      presentation['short_description'] = overlong;
      final pending = await call(
        'PUT',
        '/v1/drafts',
        body: {
          'expected_revision': 0,
          'draft': {
            'id': 'intro-draft',
            'content': skill,
            'presentation': presentation,
          },
        },
      );
      expect(pending.$1, 200);
      expect(
        pending.$2['draft']['presentation']['short_description'],
        overlong,
      );
      expect(pending.$2['draft']['presentation']['introduction'], introduction);

      Future<(int, Map<String, dynamic>)> submit() => call(
        'POST',
        '/v1/capabilities/sync',
        body: {'record': authored, 'expected_revision': 0},
      );
      final invalid = await submit();
      expect(invalid.$1, 400);
      expect(jsonEncode(invalid.$2), contains('简介最多 24 个字符'));
      expect(store.get('cap/alice/skill-a'), isNull);
      final artifact = store.taskBlobFile(
        'tenants/alice/capabilities/skill-a/versions/version-a-$digest.zip',
      );
      expect(artifact.existsSync(), isFalse);

      final prefix = List.filled(22, '👩🏽‍🔬').join();
      presentation['short_description'] = '$prefix\n\t读';
      final accepted = await submit();
      expect(accepted.$1, 200, reason: '${accepted.$2}');
      expect(
        accepted.$2['record']['presentation']['short_description'],
        '$prefix 读',
      );
      expect(
        accepted.$2['record']['presentation']['introduction'],
        introduction,
      );
      expect(accepted.$2['record']['description'], longDescription);
      expect(
        utf8.decode(
          store.getImmutable(
            'tenants/alice/capabilities/skill-a/versions/version-a-$digest.zip',
          )['SKILL.md']!,
        ),
        skill,
      );
    },
  );

  test('unlisted links snapshot saved content without publishing it', () async {
    final original = record()..['origin'] = 'local';
    final saved = store.put('cap/alice/skill-a', original, null);
    final request = {'id': 'skill-a', 'kind': 'skill'};
    final first = await call('POST', '/v1/capability-shares', body: request);
    expect(first.$1, 201);
    final id = first.$2['id'] as String;
    expect(
      (await call('POST', '/v1/capability-shares', body: request)).$2['id'],
      id,
    );
    expect(
      (await call(
        'POST',
        '/v1/capability-shares',
        tenant: 'bob',
        body: request,
      )).$1,
      400,
    );
    store.put(
      'cap/alice/skill-a',
      record(title: '新版')..['origin'] = 'local',
      saved.revision,
    );
    final link = await api.router.call(
      Request('GET', Uri.parse('http://localhost/c/personal/skill/$id')),
    );
    expect(link.statusCode, 200);
    expect(
      await link.readAsString(),
      contains('xiaoqi://capability/personal/skill/$id'),
    );
    final response = await api.router.call(
      Request('GET', Uri.parse('http://localhost/v1/capability-shares/$id')),
    );
    expect(response.headers['cache-control'], 'no-store');
    final snapshot = jsonDecode(await response.readAsString()) as Map;
    expect(snapshot['shared_view'], isTrue);
    expect(snapshot['name'], '论文精读');
    expect(snapshot['skill_content'], content);
    expect(snapshot, isNot(contains('capability_id')));
    expect(
      (await call('GET', '/v1/skill-market', tenant: 'bob')).$2['items'],
      isEmpty,
    );
    store.delete('cap/alice/skill-a');
    expect((await call('GET', '/v1/capability-shares/$id')).$1, 404);
  });

  test(
    'a saved local plugin draft shares only filtered source and revokes on deletion',
    () async {
      const route = '/v1/capability-shares/drafts';
      final request = {
        'id': 'draft-local',
        'kind': 'plugin',
        'snapshot': {
          'name': 'paper-bundle',
          'description': 'Read papers',
          'content': '{"connection_token":"do-not-share"}',
          'presentation': {
            'title': '读书工具包',
            'short_description': '精读论文',
            'display_source': 'https://private.invalid',
            'project_url': 'https://example.com/?token=do-not-share',
          },
          'skill_sources': {
            'skills/paper-reader/SKILL.md': content,
            'skills/paper-reader/references/secret.txt': 'do-not-share',
            '../SKILL.md': 'do-not-share',
          },
        },
      };
      final first = await call('POST', route, body: request);
      expect(first.$1, 201);
      final link = first.$2['id'] as String;
      expect((await call('POST', route, body: request)).$2['id'], link);
      final view = await call(
        'GET',
        '/v1/capability-shares/$link',
        tenant: 'bob',
      );
      expect(view.$1, 200);
      expect(view.$2['shared_view'], isTrue);
      expect(view.$2['name'], '读书工具包');
      expect((view.$2['skills'] as List).single['skill_content'], content);
      expect(jsonEncode(view.$2), isNot(contains('do-not-share')));
      expect(jsonEncode(view.$2), isNot(contains('private.invalid')));
      expect((await call('GET', '/v1/drafts')).$2['items'], isEmpty);
      expect((await call('GET', '/v1/skill-market')).$2['items'], isEmpty);
      expect(
        (await call('DELETE', '/v1/drafts/draft-local', tenant: 'bob')).$1,
        200,
      );
      expect((await call('GET', '/v1/capability-shares/$link')).$1, 200);
      expect((await call('DELETE', '/v1/drafts/draft-local')).$1, 200);
      expect((await call('GET', '/v1/capability-shares/$link')).$1, 404);
      expect((await call('POST', route, body: request)).$1, 400);
    },
  );

  test(
    'a synced skill draft shares only the owner’s requested revision',
    () async {
      const id = 'draft-synced';
      const route = '/v1/capability-shares/drafts';
      final stored = await call(
        'PUT',
        '/v1/drafts',
        body: {
          'expected_revision': 0,
          'draft': {
            'id': id,
            'kind': 'skill',
            'name': 'paper-reader',
            'description': 'Original model matching description',
            'content': content,
            'presentation': {'title': '精读论文', 'short_description': '梳理论文证据'},
          },
        },
      );
      expect(stored.$1, 200);
      final revision = stored.$2['cloud_revision'];
      final request = {
        'id': id,
        'kind': 'skill',
        'expected_revision': revision,
      };
      expect((await call('POST', route, tenant: 'bob', body: request)).$1, 409);
      expect(
        (await call(
          'POST',
          route,
          body: {...request, 'expected_revision': 0},
        )).$1,
        409,
      );
      final shared = await call('POST', route, body: request);
      expect(shared.$1, 201);
      final read = await api.router.call(
        Request(
          'GET',
          Uri.parse('http://localhost/v1/capability-shares/${shared.$2['id']}'),
        ),
      );
      final result = jsonDecode(await read.readAsString()) as Map;
      expect(result['name'], '精读论文');
      expect(result['description'], '梳理论文证据');
      expect(result['skill_content'], content);
    },
  );

  test(
    'installed document lookup uses the requested version and tenant',
    () async {
      final artifactKey = 'tenants/alice/capabilities/paper/old.zip';
      store.putImmutable(artifactKey, {'SKILL.md': utf8.encode(content)});
      store.put('cap/alice/skill-a', {
        ...record(),
        'origin': 'github',
        'versions': [
          {'id': 'v-old', 'artifact_key': artifactKey},
          {'id': 'version-a', 'content': 'New text'},
        ],
      }, null);
      final route = '/v1/capabilities/skill-a/skill-documents';
      expect(
        (await call('GET', '$route?version_id=v-old')).$2['skill_content'],
        content,
      );
      expect((await call('GET', route)).$2['skill_content'], 'New text');
      expect(
        (await call('GET', '$route?version_id=v-old', tenant: 'bob')).$1,
        404,
      );
      expect((await call('GET', '$route?version_id=none')).$1, 404);
    },
  );

  test(
    'public link reads only curated records and keeps MCP credentials private',
    () async {
      for (final (tenant, id) in [
        ('_official-curated', 'curated'),
        ('alice', 'historical'),
      ]) {
        store.put('skill-market/$id', {
          'id': id,
          'capability_id': 'skill-a',
          'owner_tenant': tenant,
          'record': record(),
        }, null);
      }
      final curated = await api.router.call(
        Request(
          'GET',
          Uri.parse(
            'http://localhost/v1/capability-shares/market/skill/curated',
          ),
        ),
      );
      expect(curated.statusCode, 200);
      expect(
        (jsonDecode(await curated.readAsString()) as Map)['skill_content'],
        content,
      );
      expect(
        (await call('GET', '/v1/capability-shares/market/skill/historical')).$1,
        404,
      );
      final catalog = await call(
        'GET',
        '/v1/capability-shares/market/mcp/github-repositories-readonly',
      );
      expect(catalog.$1, 200);
      expect(catalog.$2, isNot(contains('url')));

      store.put('mcp/alice/mcp-one', {
        'id': 'mcp-one',
        'name': '个人资料库',
        'url': 'https://private.invalid/mcp',
        'encrypted_bearer_token': {'secret': 'credential'},
        'presentation': {
          'display_source': 'https://private.invalid',
          'short_description': '读资料',
        },
        'tools': [
          {'name': 'private-tool'},
        ],
      }, null);
      final share = await call(
        'POST',
        '/v1/capability-shares',
        body: {'kind': 'mcp', 'id': 'mcp-one'},
      );
      expect(share.$1, 201);
      final view = await call(
        'GET',
        '/v1/capability-shares/${share.$2['id']}',
        tenant: 'bob',
      );
      expect(view.$1, 200);
      expect(view.$2['description'], '读资料');
      for (final private in [
        'private.invalid',
        'credential',
        'private-tool',
        'display_source',
      ]) {
        expect(jsonEncode(view.$2), isNot(contains(private)));
      }
    },
  );

  Map<String, dynamic> pluginRecord() {
    final manifest = jsonEncode({
      r'$schema': 'https://agent-plugins.org/schemas/1.0.0/plugin.schema.json',
      'name': 'paper-bundle',
      'version': '1.0.0',
      'description': 'A reading plugin',
    });
    final files = {
      'plugin.json': base64Encode(utf8.encode(manifest)),
      'skills/paper-reader/SKILL.md': base64Encode(utf8.encode(content)),
    };
    return {
      'id': 'plugin-a',
      'kind': 'plugin',
      'name': 'paper-bundle',
      'description': 'A reading plugin',
      'current_version_id': 'plugin-version-a',
      'versions': [
        {
          'id': 'plugin-version-a',
          'number': 1,
          'content': manifest,
          'files': files,
          'content_hash': sha256
              .convert(utf8.encode(jsonEncode(files)))
              .toString(),
        },
      ],
      'presentation': {
        'title': '阅读工具包',
        'icon_asset': 'extension',
        'images': [],
      },
    };
  }

  Map<String, dynamic> taskFile(String tenant, String id, List<int> bytes) {
    final key = 'tenants/$tenant/tasks/create-task/artifacts/$id';
    store.putTaskBlob(key, bytes);
    return {
      'id': id,
      'object_key': key,
      'size': bytes.length,
      'sha256': sha256.convert(bytes).toString(),
    };
  }

  Map<String, dynamic> saveTaskSkill({
    String operation = 'create-operation',
    String displayName = '论文精读',
    bool enabled = true,
    Map<String, String> files = const {'SKILL.md': 'skill-file'},
  }) => AgentSkillAuthoring(store).save(
    tenantId: 'alice',
    taskId: 'create-task',
    operationId: operation,
    displayName: displayName,
    description: '梳理论文证据',
    promptExample: '帮我精读这篇论文。',
    files: files,
    enabled: enabled,
  );

  test(
    'private creation preserves real files and replays the same receipt',
    () async {
      const binary = [0, 255, 1, 128];
      final skill = taskFile('alice', 'skill-file', utf8.encode(content));
      final sample = taskFile('alice', 'sample-file', binary);
      store.put('task/alice/create-task', {
        'status': 'running',
        'artifacts': [skill, sample],
      }, null);
      const files = {
        'SKILL.md': 'skill-file',
        'assets/sample.bin': 'sample-file',
      };
      final receipt = saveTaskSkill(files: files);
      final id = receipt['id'] as String;
      expect(receipt, containsPair('status', 'enabled'));
      expect(receipt, containsPair('task_id', 'create-task'));
      expect(
        receipt['artifact_ids'],
        unorderedEquals(['skill-file', 'sample-file']),
      );
      final (status, task) = await call('GET', '/v1/agent/tasks/create-task');
      expect(status, 200);
      expect(task['created_skill'], receipt);
      expect(
        (await call('GET', '/v1/agent/tasks/create-task', tenant: 'bob')).$1,
        404,
      );
      expect(
        (await call('GET', '/v1/capabilities', tenant: 'bob')).$2['items'],
        isEmpty,
      );

      // Simulate the gap between installation and the task receipt write. A
      // later retry recovers the original IDs even without the staging files.
      final originalTask = store.get('task/alice/create-task')!;
      store.put('task/alice/create-task', {
        'status': 'running',
      }, originalTask.revision);
      store.deleteTaskBlob(skill['object_key'] as String);
      store.deleteTaskBlob(sample['object_key'] as String);
      expect(saveTaskSkill(files: files), receipt);
      expect(store.get('cap/alice/$id')!.revision, 1);
      expect(store.list('cap/alice/'), hasLength(1));
      final selection = SelectedSkills(store, 'alice', [], discover: true);
      final bound = selection.entries.values.single;
      expect(bound['version_id'], receipt['version_id']);
      expect(selection.files(bound)['assets/sample.bin'], binary);
      expect(
        () => saveTaskSkill(files: files, displayName: '其他技能'),
        throwsStateError,
      );
      expect(store.list('skill-market/'), isEmpty);
    },
  );

  test(
    'missing, foreign and mismatched task file references cannot install a skill',
    () {
      final foreign = taskFile('bob', 'skill-file', utf8.encode(content));
      final missingRef = taskFile(
        'alice',
        'linked-file',
        utf8.encode('$content\n[参考](references/missing.md)'),
      );
      final corrupt = taskFile('alice', 'corrupt-file', utf8.encode(content))
        ..['sha256'] = 'invalid-hash';
      store.put('task/alice/create-task', {
        'status': 'running',
        'artifacts': [foreign, missingRef, corrupt],
      }, null);
      expect(() => saveTaskSkill(), throwsFormatException);
      expect(
        () => saveTaskSkill(files: {'SKILL.md': 'linked-file'}),
        throwsFormatException,
      );
      expect(
        () => saveTaskSkill(files: {'SKILL.md': 'corrupt-file'}),
        throwsStateError,
      );
      expect(store.list('cap/alice/'), isEmpty);
      expect(
        store.get('task/alice/create-task')!.value['created_skill'],
        isNull,
      );
    },
  );

  test('created skill with an unmet requirement remains out of discovery', () {
    final skill = taskFile('alice', 'skill-file', utf8.encode(content));
    store.put('task/alice/create-task', {
      'status': 'running',
      'artifacts': [skill],
    }, null);
    final receipt = saveTaskSkill(enabled: false);
    expect(receipt, containsPair('status', 'saved_disabled'));
    expect(SelectedSkills(store, 'alice', [], discover: true).entries, isEmpty);
  });

  test(
    'previously published plugin installs an isolated snapshot with real components',
    () async {
      final saved = await call(
        'POST',
        '/v1/capabilities/sync',
        body: {'record': pluginRecord(), 'expected_revision': 0},
      );
      expect(saved.$1, 200, reason: '${saved.$2}');
      expect(saved.$2['record']['versions'][0]['components'], hasLength(1));
      expect(
        saved.$2['record']['versions'][0]['files'].keys,
        contains('plugin.json'),
      );
      final historical = SkillMarket(store).publish('alice', 'plugin-a', 1, 0);
      final published = await call(
        'GET',
        '/v1/skill-market/${historical.value['id']}',
      );
      expect(published.$1, 200, reason: '${published.$2}');
      expect(published.$2['publication']['kind'], 'plugin');
      final publicId = published.$2['publication']['id'];
      final installed = await call(
        'POST',
        '/v1/skill-market/$publicId/install',
        tenant: 'bob',
        body: {'publication_revision': 1},
      );
      expect(installed.$1, 200, reason: '${installed.$2}');
      final record = installed.$2['record'] as Map;
      expect(record['kind'], 'plugin');
      expect(record['origin'], 'market');
      expect(record['versions'][0]['components'][0]['name'], 'paper-reader');
      expect(
        (await call(
          'POST',
          '/v1/capabilities/sync',
          tenant: 'bob',
          body: {
            'record': record,
            'expected_revision': record['cloud_revision'],
          },
        )).$1,
        400,
      );
      expect(
        (await call(
          'POST',
          '/v1/skill-market/plugin-a/publish',
          tenant: 'bob',
          body: {'expected_revision': 1, 'published_revision': 0},
        )).$1,
        403,
      );
    },
  );

  test(
    'previously published pure MCP plugin installs without sharing account connections',
    () async {
      final plugin = pluginRecord();
      final version = plugin['versions'][0] as Map;
      final files = version['files'] as Map;
      files.remove('skills/paper-reader/SKILL.md');
      files['.mcp.json'] = base64Encode(
        utf8.encode(
          jsonEncode({
            'mcpServers': {
              'remote': {'type': 'http', 'url': 'https://example.com/mcp'},
            },
          }),
        ),
      );
      version.remove('content_hash');
      plugin['presentation']['image_layout'] = 'grid';
      final saved = await call(
        'POST',
        '/v1/capabilities/sync',
        body: {'record': plugin, 'expected_revision': 0},
      );
      expect(saved.$1, 200, reason: '${saved.$2}');
      final historical = SkillMarket(store).publish('alice', 'plugin-a', 1, 0);
      final publicId = historical.value['id'];
      final installed = await call(
        'POST',
        '/v1/skill-market/$publicId/install',
        tenant: 'bob',
        body: {'publication_revision': 1},
      );
      expect(installed.$1, 200, reason: '${installed.$2}');
      expect(installed.$2['record']['presentation']['image_layout'], 'grid');
      expect(
        installed.$2['record']['versions'][0]['components'][0]['type'],
        'mcp',
      );
      expect(store.list('mcp/bob/'), isEmpty);
    },
  );

  for (final url in [
    'https://example.com/mcp?token=private',
    'https://user:private@example.com/mcp',
  ]) {
    test(
      'publication refuses credentials inside MCP URL: ${url.contains('?') ? 'query' : 'user-info'}',
      () async {
        final plugin = pluginRecord();
        final version = plugin['versions'][0] as Map;
        (version['files'] as Map)['.mcp.json'] = base64Encode(
          utf8.encode(
            jsonEncode({
              'mcpServers': {
                'remote': {'url': url},
              },
            }),
          ),
        );
        version.remove('content_hash');
        expect(
          (await call(
            'POST',
            '/v1/capabilities/sync',
            body: {'record': plugin, 'expected_revision': 0},
          )).$1,
          200,
        );
        expect(
          () => SkillMarket(store).publish('alice', 'plugin-a', 1, 0),
          throwsFormatException,
        );
        expect(store.list('skill-market/'), isEmpty);
      },
    );
  }

  test(
    'checked plugin imports return the complete selected package as a draft only',
    () {
      final value = pluginRecord();
      final files = (value['versions'][0]['files'] as Map).map(
        (key, value) => MapEntry('bundle/$key', base64Decode(value.toString())),
      );
      store.putImmutable('inspection/plugin.zip', {
        ...files,
        'outside.txt': utf8.encode('private'),
      });
      store.put('import/alice/plugin-check', {
        'artifact_key': 'inspection/plugin.zip',
        'expires_at': DateTime.now()
            .add(const Duration(hours: 1))
            .toIso8601String(),
        'candidates': [
          {
            'id': 'plugin-candidate',
            'kind': 'plugin',
            'status': 'supported',
            'root': 'bundle',
            'name': 'paper-bundle',
            'description': 'A reading plugin',
          },
        ],
      }, null);
      final draft = CapabilityImportService(
        store,
      ).skillDraft('alice', 'plugin-check', 'plugin-candidate');
      expect(draft['kind'], 'plugin');
      expect(
        (draft['files'] as Map).keys,
        containsAll(['plugin.json', 'skills/paper-reader/SKILL.md']),
      );
      expect((draft['files'] as Map).containsKey('outside.txt'), isFalse);
      expect(store.list('cap/alice/'), isEmpty);
    },
  );

  test(
    'public plugin publication refuses embedded connection credentials',
    () async {
      final plugin = pluginRecord();
      final version = plugin['versions'][0] as Map;
      (version['files'] as Map)['.mcp.json'] = base64Encode(
        utf8.encode(
          jsonEncode({
            'mcpServers': {
              'remote': {
                'url': 'https://example.com/mcp',
                'headers': {'Authorization': 'Bearer test-only-secret'},
              },
            },
          }),
        ),
      );
      version['content_hash'] = '';
      final saved = await call(
        'POST',
        '/v1/capabilities/sync',
        body: {'record': plugin, 'expected_revision': 0},
      );
      expect(saved.$1, 200, reason: '${saved.$2}');
      expect(
        () => SkillMarket(store).publish('alice', 'plugin-a', 1, 0),
        throwsFormatException,
      );
      expect(store.list('skill-market/'), isEmpty);
      expect(store.get('cap/alice/plugin-a'), isNotNull);
    },
  );

  test(
    'MCP endpoint accepts a checked custom icon larger than the old text-only body limit',
    () async {
      final svg =
          '<svg xmlns="http://www.w3.org/2000/svg"><desc>${'a' * 20000}</desc><path d="M0 0h10v10z"/></svg>';
      final saved = await call(
        'POST',
        '/v1/mcp/connections',
        body: {
          'name': 'My MCP',
          'url': 'https://example.com/mcp',
          'icon': {
            'icon_asset': 'mcp',
            'icon_data':
                'data:image/svg+xml;base64,${base64Encode(utf8.encode(svg))}',
          },
        },
      );
      expect(saved.$1, 201, reason: '${saved.$2}');
      expect(saved.$2['connection']['icon']['icon_asset'], 'mcp');
      expect(
        saved.$2['connection']['icon']['icon_data'],
        contains('data:image/svg+xml;base64,'),
      );
    },
  );

  test('malformed plugin files cannot create an authored record', () async {
    final plugin = pluginRecord();
    (plugin['versions'][0]['files'] as Map)['../escape.txt'] = base64Encode([
      1,
    ]);
    final saved = await call(
      'POST',
      '/v1/capabilities/sync',
      body: {'record': plugin, 'expected_revision': 0},
    );
    expect(saved.$1, 400);
    expect(store.get('cap/alice/plugin-a'), isNull);
  });

  test(
    'official package version switch changes only the installed default',
    () async {
      store.putImmutable('test/official-v1.zip', {
        'SKILL.md': utf8.encode('version one'),
      });
      store.putImmutable('test/official-v2.zip', {
        'SKILL.md': utf8.encode('version two'),
      });
      store.put('skill-market/official-publication', {
        'id': 'official-publication',
        'owner_tenant': '_official-curated',
        'capability_id': 'study-notes-studio',
      }, null);
      store.put('cap/alice/market-official-publication', {
        'id': 'market-official-publication',
        'kind': 'skill',
        'name': 'study-notes-studio',
        'description': 'Official package',
        'origin': 'market',
        'enabled': false,
        'show_in_menu': false,
        'curated_capability_id': 'study-notes-studio',
        'source': {
          'publication_id': 'official-publication',
          'curated_capability_id': 'study-notes-studio',
        },
        'current_version_id': 'version-two',
        'versions': [
          {
            'id': 'version-one',
            'number': 1,
            'artifact_key': 'test/official-v1.zip',
            'content_hash': 'a' * 64,
            'market_display': {
              'name': 'study-notes-studio',
              'description': 'First installed introduction',
              'presentation': {'title': 'Version one'},
            },
          },
          {
            'id': 'version-two',
            'number': 2,
            'artifact_key': 'test/official-v2.zip',
            'content_hash': 'b' * 64,
            'market_display': {
              'name': 'study-notes-studio',
              'description': 'Second installed introduction',
              'presentation': {'title': 'Version two'},
            },
            'capability_release': {
              'id': 'study-notes-studio',
              'capabilities': ['learning_notes.append'],
            },
          },
        ],
        'capability_release': {
          'id': 'study-notes-studio',
          'capabilities': ['learning_notes.append'],
        },
      }, null);

      final (status, value) = await call(
        'POST',
        '/v1/capabilities/market-official-publication/version',
        body: {'expected_revision': 1, 'version_id': 'version-one'},
      );
      expect(status, 200, reason: '$value');
      final saved = value['record'] as Map;
      expect(saved['current_version_id'], 'version-one');
      expect(saved['description'], 'First installed introduction');
      expect((saved['presentation'] as Map)['title'], 'Version one');
      expect(saved['enabled'], isFalse);
      expect(saved['show_in_menu'], isFalse);
      expect(saved['cloud_revision'], 2);
      expect(
        (saved['source'] as Map).containsKey('capability_release'),
        isFalse,
      );
      expect(saved['capability_release'], isNull);
      expect(
        (saved['versions'] as List).map((version) => version['id']),
        containsAll(['version-one', 'version-two']),
      );
      final (restoreStatus, restored) = await call(
        'POST',
        '/v1/capabilities/market-official-publication/version',
        body: {'expected_revision': 2, 'version_id': 'version-two'},
      );
      expect(restoreStatus, 200, reason: '$restored');
      expect(
        (restored['record'] as Map)['description'],
        'Second installed introduction',
      );
      expect(
        (restored['record']['presentation'] as Map)['title'],
        'Version two',
      );
      expect(
        ((restored['record'] as Map)['source']
            as Map)['capability_release']['capabilities'],
        ['learning_notes.append'],
      );
      expect(
        (await call(
          'POST',
          '/v1/capabilities/market-official-publication/version',
          body: {'expected_revision': 1, 'version_id': 'version-two'},
        )).$1,
        409,
      );
    },
  );

  test(
    'author release endpoint stays private and existing market snapshots stay installable',
    () async {
      final (saveStatus, saved) = await call(
        'POST',
        '/v1/capabilities/sync',
        body: {'record': record(), 'expected_revision': 0},
      );
      expect(saveStatus, 200, reason: '$saved');
      expect((saved['record'] as Map).containsKey('owner_tenant'), isFalse);
      final (publishStatus, _) = await call(
        'POST',
        '/v1/skill-market/skill-a/publish',
        body: {'expected_revision': 1, 'published_revision': 0},
      );
      expect(publishStatus, 403);
      expect(store.list('skill-market/'), isEmpty);
      final historical = SkillMarket(store).publish('alice', 'skill-a', 1, 0);
      final id = historical.value['id'];
      final historicalListing = await call('GET', '/v1/skill-market/$id');
      expect(historicalListing.$2['publication']['is_owner'], isTrue);
      expect(
        (await call('GET', '/v1/skill-market', tenant: 'bob')).$2['items'],
        hasLength(1),
      );
      expect(
        (await call(
          'GET',
          '/v1/skill-market/$id',
          tenant: 'bob',
        )).$2['publication']['is_owner'],
        isFalse,
      );

      expect(
        (await call(
          'POST',
          '/v1/capabilities/sync',
          body: {
            'record': record(title: '未发布的修改'),
            'expected_revision': 1,
          },
        )).$1,
        200,
      );
      expect(
        (await call(
          'GET',
          '/v1/skill-market/$id',
          tenant: 'bob',
        )).$2['publication']['presentation']['title'],
        '论文精读',
      );
      expect(
        (await call(
          'POST',
          '/v1/skill-market/skill-a/publish',
          tenant: 'bob',
          body: {'expected_revision': 2, 'published_revision': 1},
        )).$1,
        403,
      );

      final (installStatus, installed) = await call(
        'POST',
        '/v1/skill-market/$id/install',
        tenant: 'bob',
        body: {'publication_revision': 1},
      );
      expect(installStatus, 200, reason: '$installed');
      final installedRecord = Map<String, dynamic>.from(
        installed['record'] as Map,
      );
      expect(installedRecord['origin'], 'market');
      expect(installedRecord['presentation']['title'], '论文精读');
      installedRecord['origin'] = 'local';
      expect(
        (await call(
          'POST',
          '/v1/capabilities/sync',
          tenant: 'bob',
          body: {'record': installedRecord, 'expected_revision': 1},
        )).$1,
        400,
      );
      expect(
        (await call(
          'POST',
          '/v1/skill-market/market-$id/publish',
          tenant: 'bob',
          body: {'expected_revision': 1, 'published_revision': 0},
        )).$1,
        403,
      );
      expect(
        (await call(
          'POST',
          '/v1/skill-market/skill-a/publish',
          body: {'expected_revision': 2, 'published_revision': 0},
        )).$1,
        403,
      );
      expect(
        (await call(
          'GET',
          '/v1/skill-market/$id',
        )).$2['publication']['presentation']['title'],
        '论文精读',
      );
      expect(
        (await call(
          'POST',
          '/v1/skill-market/skill-a/publish',
          body: {'expected_revision': 2, 'published_revision': 1},
        )).$1,
        403,
      );
      expect(
        (await call(
          'GET',
          '/v1/skill-market/$id',
        )).$2['publication']['presentation']['title'],
        '论文精读',
      );
      expect(
        store.get('cap/bob/market-$id')!.value['presentation']['title'],
        '论文精读',
      );
    },
  );

  test(
    'draft presentation persists privately and stale revisions cannot overwrite it',
    () async {
      final draft = {
        'id': 'draft-a',
        'authoring_version': 1,
        'kind': 'skill',
        'content': content,
        'presentation': {'title': '私人草稿', 'icon_asset': 'book', 'images': []},
      };
      expect(
        (await call(
          'PUT',
          '/v1/drafts',
          body: {'draft': draft, 'expected_revision': 0},
        )).$1,
        200,
      );
      final own = (await call('GET', '/v1/drafts')).$2['items'] as List;
      expect(own.single['authoring_version'], 1);
      expect(own.single['presentation']['title'], '私人草稿');
      expect(
        (await call('GET', '/v1/drafts', tenant: 'bob')).$2['items'],
        isEmpty,
      );
      expect(
        (await call('GET', '/v1/skill-market', tenant: 'bob')).$2['items'],
        isEmpty,
      );
      expect(
        (await call(
          'PUT',
          '/v1/drafts',
          body: {
            'draft': {...draft, 'content': 'overwritten'},
            'expected_revision': 0,
          },
        )).$1,
        409,
      );
      expect(store.get('draft/alice/draft-a')!.value['content'], content);
      expect(
        () => normalizeSkillPresentation({'icon_asset': '../../private'}),
        throwsFormatException,
      );
      expect(
        () => normalizeSkillPresentation({
          'icon_data':
              'data:image/svg+xml;base64,${base64Encode(utf8.encode('<svg><script>alert(1)</script></svg>'))}',
        }),
        throwsFormatException,
      );
      expect(
        () => normalizeSkillPresentation({
          'images': [
            {'data': 'https://private.example/image'},
          ],
        }),
        throwsFormatException,
      );
    },
  );

  test(
    'checked imports export only the selected skill subtree without installing',
    () {
      store.putImmutable('inspection/checked.zip', {
        'skills/paper/SKILL.md': utf8.encode(content),
        'skills/paper/references/notes.md': utf8.encode('Evidence'),
        'private.txt': utf8.encode('not part of selected skill'),
      });
      store.put('import/alice/check-a', {
        'artifact_key': 'inspection/checked.zip',
        'expires_at': DateTime.now()
            .add(const Duration(hours: 1))
            .toIso8601String(),
        'candidates': [
          {
            'id': 'candidate-a',
            'kind': 'skill',
            'status': 'supported',
            'root': 'skills/paper',
            'name': 'paper-reader',
            'description': 'Read supplied papers',
          },
        ],
      }, null);
      final imports = CapabilityImportService(store);
      final draft = imports.skillDraft('alice', 'check-a', 'candidate-a');
      expect(draft['content'], content);
      expect((draft['files'] as Map).keys, ['references/notes.md']);
      expect(store.list('cap/alice/'), isEmpty);
      expect(
        () => imports.skillDraft('bob', 'check-a', 'candidate-a'),
        throwsFormatException,
      );
      expect(
        () => imports.skillDraft('alice', 'check-a', 'other-candidate'),
        throwsFormatException,
      );
    },
  );
}
