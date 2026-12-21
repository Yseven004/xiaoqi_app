import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:genkit/genkit.dart' show CancellationToken;
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';
import 'package:xiaoqi_genkit_server/src/agent_runtime.dart';
import 'package:xiaoqi_genkit_server/src/agent_skill_authoring.dart';
import 'package:xiaoqi_genkit_server/src/api.dart';
import 'package:xiaoqi_genkit_server/src/capability_import_service.dart';
import 'package:xiaoqi_genkit_server/src/release.dart';
import 'package:xiaoqi_genkit_server/src/official_catalog.dart';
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

  test(
    'public submission uses the exact preview and never copies private metadata',
    () async {
      final original = record();
      (original['presentation'] as Map)['display_source'] =
          'private-file-name.txt';
      final sync = await call(
        'POST',
        '/v1/capabilities/sync',
        body: {'record': original, 'expected_revision': 0},
      );
      expect(sync.$1, 200, reason: jsonEncode(sync.$2));
      const url = '/v1/skill-market/skill-a/publish';
      final response = await call('POST', url, body: {'preview': true});
      expect(response.$1, 200, reason: jsonEncode(response.$2));
      final data = response.$2;
      expect(jsonEncode(data), isNot(contains('private-file-name')));
      expect(store.list('skill-market/'), isEmpty);
      expect(
        (await call('POST', url, tenant: 'bob', body: {'preview': true})).$1,
        400,
      );
      expect(
        (await call(
          'POST',
          url,
          body: {'digest': 'changed', 'confirm_original': true},
        )).$1,
        409,
      );
      expect((await call('GET', '/v1/market-reviews')).$1, 403);
      final submission = await call(
        'POST',
        url,
        body: {'digest': data['digest'], 'confirm_original': true},
      );
      expect(
        submission.$2['status'],
        'published',
        reason: jsonEncode(submission.$2),
      );
      final published = store.list('skill-market/').single.$2;
      expect(jsonEncode(published.value), isNot(contains('private-file-name')));
      expect(published.value['reviewed'], isTrue);
      final result = await call(
        'POST',
        '/v1/skill-market/${published.value['id']}/install',
        tenant: 'bob',
        body: {'publication_revision': published.revision},
      );
      expect(result.$1, 200, reason: jsonEncode(result.$2));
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
    'only installed version exposes its own filtered skill directory on demand',
    () async {
      const key = 'tenants/alice/capabilities/paper/review.zip';
      store.putImmutable(key, {
        'skills/one/SKILL.md': utf8.encode('$content\napi_key: do-not-copy'),
        'skills/one/guides/sample.md': utf8.encode('example\nAuthorization: Bearer never-copy\nabc'),
        'skills/one/examples/sample.json': utf8.encode('{"type":"cornell"}'),
        'skills/one/guides/auth.txt': utf8.encode('private'),
        'skills/one/assets/preview.png': [137,80,78,71],
        'skills/one/settings.json': utf8.encode('private'),
        'skills/two/guides/other.md': utf8.encode('private'),
        'skills/one/guides/.env': utf8.encode('private'),
      });
      store.put('cap/alice/plugin-a', {
        ...record(),'id':'plugin-a','kind':'plugin',
        'versions': [
          {'id':'version-a','artifact_key':key,'components':[
            {'type':'skill','id':'one','name':'One','root':'skills/one'},
          ]}
        ]
      }, null);
      const route = '/v1/capabilities/plugin-a/skill-documents';
      const query = '$route?version_id=version-a&directory=1';
      final public = (await call('GET',route)).$2;
      expect(jsonEncode(public), isNot(contains('do-not-copy')));
      expect(jsonEncode(public),isNot(contains('directory')));
      final listing = (await call('GET',query)).$2;
      final skill = (listing['skills'] as List).single as Map;
      expect(skill['reference_root'],'skills/one/');
      expect((skill['directory'] as Map).keys,unorderedEquals(['guides/sample.md','examples/sample.json','assets/preview.png']));
      expect(jsonEncode(listing), isNot(contains('never-copy')));
      const file = 'skills/one/guides/sample.md';
      final guide=await call('GET','$query&reference=$file');
      expect(guide.$1,200);
      expect(guide.$2['text'],'example\n[已隐藏]\nabc');
      expect((await call('GET','$query&reference=$file',tenant:'bob')).$1,404);
      expect((await call('GET','$route?reference=$file')).$1,404);
      for(final other in ['skills/two/guides/other.md','skills/one/guides/auth.txt','skills/one/settings.json','skills/one/guides/.env','skills/one/SKILL.md','skills/one/guides/../SKILL.md']){
        expect((await call('GET','$query&reference=$other')).$1,404);
      }
    },
  );

  test(
    'plugin detail projects only the selected version and safe component fields',
    () async {
      final artifact = 'tenants/alice/capabilities/study/skills.zip';
      store.putImmutable(artifact, {
        'skills/review/SKILL.md': utf8.encode(content),
      });
      store.put('cap/alice/plugin-a', {
        ...record(),
        'id': 'plugin-a',
        'kind': 'plugin',
        'versions': [
          {
            'id': 'connectors-only',
            'components': [
              {
                'type': 'mcp',
                'name': 'local',
                'command': 'do not expose',
                'env': {'TOKEN': 'private'},
              },
            ],
          },
          {
            'id': 'version-a',
            'artifact_key': artifact,
            'components': [
              {
                'type': 'skill',
                'id': 'review',
                'root': 'skills/review',
                'name': '复习',
                'has_scripts': true,
              },
              {
                'type': 'mcp',
                'name': 'course',
                'url': 'https://secret.invalid',
                'headers': {'Authorization': 'private'},
              },
              {'type': 'tool', 'name': 'search_notes', 'schema': 'private'},
              {
                'type': 'hook',
                'name': 'save',
                'status': 'unsupported',
                'command': 'private',
              },
              {'type': 'mcp', 'name': 'https://secret.invalid'},
              {'type': 'unknown', 'name': 'private'},
            ],
          },
        ],
      }, null);
      const route = '/v1/capabilities/plugin-a/skill-documents';
      final saved = store.get('cap/alice/plugin-a')!.value;
      store.put('skill-market/study', {
        'id': 'study',
        'capability_id': 'plugin-a',
        'owner_tenant': '_official-curated',
        'record': saved,
      }, null);
      final public = await call(
        'GET',
        '/v1/capability-shares/market/plugin/study',
      );
      expect(public.$1, 200);
      final (status, result) = await call('GET', route);
      expect(public.$2['market_components'], result['market_components']);
      expect(jsonEncode(public.$2), isNot(contains('secret.invalid')));
      expect(status, 200);
      expect(result['market_components'], [
        {'type': 'mcp', 'name': 'course', 'remote': true},
        {'type': 'tool', 'name': 'search_notes'},
        {'type': 'hook', 'name': 'save', 'status': 'unsupported'},
      ]);
      expect(result['skills'].single['skill_content'], content);
      expect(result['skills'].single['has_scripts'], isTrue);
      expect(jsonEncode(result), isNot(contains('private')));
      expect(jsonEncode(result), isNot(contains('secret.invalid')));
      final old = (await call('GET', '$route?version_id=connectors-only')).$2;
      expect(old['market_components'], [
        {'type': 'mcp', 'name': 'local', 'remote': false},
      ]);
      expect(old, isNot(contains('skills')));
      expect((await call('GET', route, tenant: 'bob')).$1, 404);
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

  test(
    'one host switches the UI and selected Skill together through the registry',
    () async {
      final source = Platform.environment['XIAOQI_UI_PACKAGE_FIXTURE'];
      const slug = 'reader-annotations';
      const skillPath = 'skills/reader-annotations/SKILL.md';
      final files = <String, List<int>>{};
      if (source == null) {
        files['plugin.json'] = utf8.encode(
          jsonEncode({
            r'$schema':
                'https://agent-plugins.org/schemas/1.0.0/plugin.schema.json',
            'name': slug,
            'version': '1.0.0',
          }),
        );
        files[skillPath] = utf8.encode(content);
        files['LICENSE'] = utf8.encode('MIT');
        files['PROVENANCE.json'] = utf8.encode(
          jsonEncode({
            'author': 'Fixture',
            'original': true,
            'adaptation': 'test',
            'limitations': 'test',
          }),
        );
        files['xiaoqi-capability.json'] = utf8.encode(
          jsonEncode({
            'id': slug,
            'version': '1.0.0',
            'type': 'plugin',
            'developer': 'Fixture',
            'display_name': '阅读批注',
            'description': '批注',
            'host_api': 1,
            'required_tools': [],
            'runtime': {},
            'capabilities': [],
            'mcp': null,
            'ui': {
              'schema_version': 1,
              'permissions': ['reader.selection', 'reader.annotations'],
              'extensions': [
                for (final slot in ['toolbar', 'overlay', 'sidebar'])
                  {
                    'id': slot,
                    'component': 'reader.annotation.$slot',
                    'slot': 'reader.$slot',
                    'renderer': 'native',
                    'component_version': 1,
                    'title': slot,
                    if (slot != 'overlay') 'action': 'reader.annotate',
                  },
              ],
            },
          }),
        );
      } else {
        final root = Directory(source).absolute;
        for (final file
            in root
                .listSync(recursive: true, followLinks: false)
                .whereType<File>()) {
          final name = file.path
              .substring(root.path.length + 1)
              .split(Platform.pathSeparator)
              .join('/');
          files[name] = file.readAsBytesSync();
        }
      }
      final descriptor =
          jsonDecode(utf8.decode(files['xiaoqi-capability.json']!)) as Map;
      final originalBody = utf8.decode(files[skillPath]!);
      final toolbar = (descriptor['ui']['extensions'] as List).singleWhere(
        (row) => row['slot'] == 'reader.toolbar',
      );
      final oldTitle = toolbar['title'] as String;
      final assets = <String, List<int>>{};
      late Map<String, dynamic> row;
      void stage() {
        final version = descriptor['version'];
        final url =
            'https://github.com/Yseven004/xiaoqi-capabilities/releases/download/$slug-v$version/$slug.zip';
        final archive = Archive();
        files['xiaoqi-capability.json'] = utf8.encode(jsonEncode(descriptor));
        for (final entry in files.entries) {
          archive.add(ArchiveFile.bytes('$slug/${entry.key}', entry.value));
        }
        final zip = ZipEncoder().encode(archive);
        assets[url] = zip;
        row = {
          for (final key in [
            'id',
            'version',
            'type',
            'host_api',
            'required_tools',
            'runtime',
            'capabilities',
            'mcp',
          ])
            key: descriptor[key],
          // Synthetic release metadata, scoped to this test's in-memory publisher.
          'source_commit': sha1.convert(zip).toString(),
          'asset_sha256': sha256.convert(zip).toString(),
          'asset_url': url,
        };
      }

      stage();
      api = XiaoqiApi(
        store,
        _NoModel(),
        officialCatalogRefresher: (store) => refreshOfficialCatalog(
          store,
          download:
              (
                uri, {
                required int maxBytes,
                required Set<String> allowedHosts,
              }) async {
                expect(allowedHosts, contains(uri.host));
                final bytes = uri.path.endsWith('/catalog.json')
                    ? utf8.encode(
                        jsonEncode({
                          'schema_version': 1,
                          'repository': 'Yseven004/xiaoqi-capabilities',
                          'packages': [row],
                        }),
                      )
                    : assets[uri.toString()]!;
                expect(bytes.length, lessThanOrEqualTo(maxBytes));
                return bytes;
              },
        ),
      );
      Future<Map> install({int? revision}) async {
        final listing = (await call(
          'GET',
          '/v1/skill-market',
        )).$2['items'].single;
        final response = await call(
          'POST',
          '/v1/skill-market/${listing['id']}/install',
          body: {
            'publication_revision': listing['publication_revision'],
            if (revision != null) 'expected_revision': revision,
          },
        );
        expect(response.$1, 200);
        return response.$2['record'] as Map;
      }

      Future<List> entries() async =>
          (await call('GET', '/v1/ui-extensions')).$2['items'] as List;
      final first = await install();
      final id = first['id'];
      Future<void> grant(Map record) async {
        expect(
          (await call(
            'PUT',
            '/v1/capabilities/$id/ui-grant',
            body: {
              'version_id': record['current_version_id'],
              'authorized': true,
              'expected_revision': record['cloud_revision'],
            },
          )).$1,
          200,
        );
      }

      Future<void> verify(
        String title,
        String body,
        String installedVersion,
      ) async {
        final ui = await entries();
        expect(
          ui.map((row) => row['slot']),
          unorderedEquals([
            'reader.toolbar',
            'reader.overlay',
            'reader.sidebar',
          ]),
        );
        expect(
          ui.every(
            (r) =>
                r['authorized'] == true && r['version_id'] == installedVersion,
          ),
          true,
        );
        expect(
          ui.singleWhere((e) => e['slot'] == 'reader.toolbar')['title'],
          title,
        );
        final skills = SelectedSkills(store, 'alice', [], discover: true);
        final skill = skills.entries.values.single;
        expect(skill['version_id'], installedVersion);
        expect(utf8.decode(skills.files(skill)['SKILL.md']!), body);
      }

      await grant(first);
      await verify(oldTitle, originalBody, first['current_version_id']);
      descriptor['version'] = '2.0.0';
      toolbar['title'] = '更新后的批注入口';
      final secondBody = '$originalBody\nUpdated fixture instruction.\n';
      files[skillPath] = utf8.encode(secondBody);
      final plugin = jsonDecode(utf8.decode(files['plugin.json']!)) as Map;
      plugin['version'] = '2.0.0';
      files['plugin.json'] = utf8.encode(jsonEncode(plugin));
      stage();
      // Index refresh publishes v2, while Alice's installation remains v1.
      await call('GET', '/v1/skill-market');
      await verify(oldTitle, originalBody, first['current_version_id']);
      final second = await install(revision: 2);
      expect((await entries()).every((r) => r['authorized'] == false), true);
      await grant(second);
      await verify(toolbar['title'], secondBody, second['current_version_id']);
      final reverted = await call(
        'POST',
        '/v1/capabilities/$id/version',
        body: {
          'version_id': first['current_version_id'],
          'expected_revision': 4,
        },
      );
      expect(reverted.$1, 200);
      await verify(oldTitle, originalBody, first['current_version_id']);
      expect(
        (await call('DELETE', '/v1/capabilities/$id?expected_revision=5')).$1,
        200,
      );
      expect(await entries(), isEmpty);
      expect(
        SelectedSkills(store, 'alice', [], discover: true).entries,
        isEmpty,
      );
    },
  );

  test('a chat contribution selects only the same installed Agent plugin', () async {
    final record = pluginRecord();
    final version = (record['versions'] as List).single as Map;
    final files = version['files'] as Map;
    version.remove('content_hash');
    final extension = {
      'id': 'choose', 'slot': 'chat.action', 'renderer': 'native',
      'component': 'host.action', 'component_version': 1,
      'title': '在聊天中使用', 'action': 'chat.select',
    };
    void manifest(List<String> permissions) {
      files['xiaoqi-capability.json'] = base64Encode(utf8.encode(jsonEncode({
        'id': 'paper-bundle', 'version': '1.0.0', 'developer': 'Example Studio',
        'host_api': 1,
        'ui': {'schema_version': 1, 'permissions': permissions, 'extensions': [extension]},
      })));
    }
    Future<int> install() async => (await call('POST', '/v1/capabilities/sync',
        body: {'record': record, 'expected_revision': 0})).$1;
    manifest([]);
    expect(await install(), 400);
    manifest(['chat.compose']);
    final skill = files.remove('skills/paper-reader/SKILL.md');
    expect(await install(), 400);
    files['skills/paper-reader/SKILL.md'] = skill;
    expect(await install(), 200);
    final row = (await call('GET', '/v1/ui-extensions')).$2['items'].single as Map;
    final binding = {
      for (final key in ['capability_id', 'version_id', 'extension_id', 'action']) key: row[key],
    };
    const dispatch = '/v1/ui-extensions/authorize-action';
    expect((await call('POST', dispatch, body: binding)).$1, 403);
    expect((await call('PUT', '/v1/capabilities/plugin-a/ui-grant', body: {
      'version_id': row['version_id'], 'expected_revision': 1, 'authorized': true,
    })).$1, 200);
    expect((await call('POST', dispatch, body: binding)).$1, 200);
    expect((await call('POST', dispatch, body: {...binding, 'capability_id': 'other'})).$1, 403);
    final selected = SelectedSkills(store, 'alice', [
      {'id': row['capability_id'], 'version_id': row['version_id']},
    ]);
    expect(utf8.decode(selected.files(selected.entries.values.single)['SKILL.md']!), content);
  });

  test(
    'private UI-only plugin grants follow tenant, immutable version and uninstall',
    () async {
      const collection = '/v1/ui-extensions';
      const grantRoute = '/v1/capabilities/plugin-a/ui-grant';
      const dispatch = '$collection/authorize-action';
      Map<String, dynamic> plugin(
        String version, {
        String slot = 'workspace.panel',
      }) {
        final record = pluginRecord();
        record['current_version_id'] = version;
        final v = record['versions'][0] as Map;
        v['id'] = version;
        v.remove('content_hash');
        final files = v['files'] as Map;
        files.remove('skills/paper-reader/SKILL.md');
        files['panel.html'] = base64Encode(
          utf8.encode(
            '<p class="heading">Hello<strong>π</strong></p><script>bad()</script>'
            '<img src="https://example.org/x"><a href="file:///x">x</a>'
            '<details><summary>Options</summary><label><input type="checkbox">Pin</label></details>'
            '<button onclick="bad()" data-pi-action="workspace.open">Open</button>'
            '<button data-pi-action="unknown">Other</button><input type="file">',
          ),
        );
        files['xiaoqi-capability.json'] = base64Encode(
          utf8.encode(
            jsonEncode({
              'id': 'paper-bundle',
              'developer': 'Alice',
              'version': '1.0.0',
              'host_api': 1,
              'ui': {
                'schema_version': 1,
                'permissions': ['workspace.panel'],
                'extensions': [
                  {
                    'id': 'panel',
                    'slot': slot,
                    'renderer': 'web',
                    'component': 'web.view',
                    'component_version': 1,
                    'title': 'Document',
                    'resource': 'panel.html',
                    'action': 'workspace.open',
                  },
                ],
              },
            }),
          ),
        );
        return record;
      }

      final action = {
        'capability_id': 'plugin-a',
        'version_id': 'first',
        'extension_id': 'panel',
        'action': 'workspace.open',
      };
      expect(
        (await call(
          'POST',
          '/v1/capabilities/sync',
          body: {
            'record': plugin('bad', slot: 'reader.toolbar'),
            'expected_revision': 0,
          },
        )).$1,
        400,
      );
      expect(
        (await call(
          'POST',
          '/v1/capabilities/sync',
          body: {'record': plugin('first'), 'expected_revision': 0},
        )).$1,
        200,
      );
      // A malformed legacy sibling must not remove healthy slots from the host.
      store.put('cap/alice/damaged-legacy', {
        'id': 'damaged-legacy',
        'kind': 'plugin',
        'versions': 'invalid',
        'current_version_id': 'broken',
      }, null);
      final initial = (await call('GET', collection)).$2['items'].single as Map;
      expect(initial['plugin_id'], 'paper-bundle');
      expect(initial['permissions'], ['workspace.panel']);
      expect(initial['authorized'], false);
      expect(initial.containsKey('web_html'), false);
      expect(
        (await call('GET', collection, tenant: 'bob')).$2['items'],
        isEmpty,
      );
      Future<int> grant(
        bool allow,
        int revision, [
        String tenant = 'alice',
      ]) async => (await call(
        'PUT',
        grantRoute,
        tenant: tenant,
        body: {
          'version_id': 'first',
          'expected_revision': revision,
          'authorized': allow,
        },
      )).$1;
      expect(await grant(true, 1, 'bob'), 403);
      expect((await call('POST', dispatch, body: action)).$1, 403);
      expect(await grant(true, 0), 409);
      expect(await grant(true, 1), 200);
      final allowed = (await call('GET', collection)).$2['items'].single;
      expect(
        allowed['web_html'],
        '<p>Hello<strong>π</strong></p>'
        '<details><summary>Options</summary><label><input type="checkbox">Pin</label></details>'
        '<button type="button" data-pi-action="workspace.open">Open</button>'
        '<button type="button" disabled>Other</button>',
      );
      expect((await call('POST', dispatch, body: action)).$1, 200);
      expect(
        (await call(
          'POST',
          dispatch,
          body: {...action, 'action': 'reader.annotate'},
        )).$1,
        403,
      );
      expect(
        (await call('POST', dispatch, body: action, tenant: 'bob')).$1,
        403,
      );
      expect(
        (await call(
          'POST',
          '/v1/capabilities/sync',
          body: {'record': plugin('second'), 'expected_revision': 2},
        )).$1,
        200,
      );
      expect((await call('POST', dispatch, body: action)).$1, 403);
      expect(
        (await call('GET', collection)).$2['items'].single['authorized'],
        false,
      );
      final rollback = await call(
        'POST',
        '/v1/capabilities/plugin-a/version',
        body: {'version_id': 'first', 'expected_revision': 3},
      );
      expect(rollback.$1, 200);
      expect((await call('POST', dispatch, body: action)).$1, 200);
      expect(await grant(false, 4), 200);
      expect((await call('POST', dispatch, body: action)).$1, 403);
      expect(await grant(true, 5), 200);
      expect(
        (await call(
          'DELETE',
          '/v1/capabilities/plugin-a?expected_revision=6',
        )).$1,
        200,
      );
      expect((await call('GET', collection)).$2['items'], isEmpty);
      expect((await call('POST', dispatch, body: action)).$1, 403);
      expect(
        (await call(
          'POST',
          '/v1/capabilities/sync',
          body: {'record': plugin('first'), 'expected_revision': 7},
        )).$1,
        200,
      );
      expect(
        (await call('GET', collection)).$2['items'].single['authorized'],
        false,
      );
    },
  );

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

  test(
    'MCP visibility uses the owning tenant and the observed revision',
    () async {
      final created = await call(
        'POST',
        '/v1/mcp/connections',
        body: {'name': 'Notes', 'url': 'https://example.com/mcp'},
      );
      final connection = created.$2['connection'] as Map;
      final path = '/v1/mcp/connections/${connection['id']}/visibility';
      final input = {
        'enabled': false,
        'expected_revision': connection['revision'],
      };
      expect(connection['enabled'], isTrue);
      expect((await call('PATCH', path, body: input, tenant: 'bob')).$1, 404);
      expect(
        (await call('PATCH', path, body: input, tenant: 'absent')).$1,
        401,
      );
      expect((await call('PATCH', path, body: {'enabled': false})).$1, 400);
      final changed = await call('PATCH', path, body: input);
      expect(changed.$1, 200);
      expect(changed.$2['connection']['enabled'], isFalse);
      expect((await call('PATCH', path, body: input)).$1, 409);
      final listed = await call('GET', '/v1/mcp/connections');
      expect(
        (listed.$2['items'] as List).single['revision'],
        changed.$2['connection']['revision'],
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
    'author updates retain immutable work versions and allow an account-local rollback',
    () async {
      final first = record();
      Future<(int, Map<String, dynamic>)> sync(Map value, int revision) => call(
        'POST',
        '/v1/capabilities/sync',
        body: {'record': value, 'expected_revision': revision},
      );
      expect((await sync(first, 0)).$1, 200);
      final next = record()..['current_version_id'] = 'version-b';
      final newer = Map<String, dynamic>.from(next['versions'][0] as Map)
        ..addAll({
          'id': 'version-b',
          'number': 2,
          'content': '$content\nAdd a follow-up.',
        })
        ..remove('content_hash');
      next['versions'] = [newer];
      expect((await sync(next, 1)).$1, 200);
      // A client holding partial history cannot rewrite an earlier bound ID.
      final replaced = {
        ...next,
        'versions': [
          {...newer, 'id': 'version-a'},
        ],
        'current_version_id': 'version-a',
      };
      expect((await sync(replaced, 2)).$1, 409);
      Future<(int, Map<String, dynamic>)> change(
        String who,
        int revision,
        String version,
      ) => call(
        'POST',
        '/v1/capabilities/skill-a/version',
        tenant: who,
        body: {'version_id': version, 'expected_revision': revision},
      );
      expect((await change('bob', 2, 'version-a')).$1, 404);
      expect((await change('alice', 1, 'version-a')).$1, 409);
      expect((await change('alice', 2, 'unknown')).$1, 404);
      final old = await change('alice', 2, 'version-a');
      expect(old.$1, 200, reason: '${old.$2}');
      expect(old.$2['record']['current_version_id'], 'version-a');
      expect(old.$2['record']['versions'], hasLength(2));
      expect((await change('alice', 3, 'version-b')).$1, 200);
    },
  );

  test(
    'uploaded versions restore their own provenance and keep old work readable',
    () async {
      final imports = CapabilityImportService(store);
      Future<StoredDocument> install(
        String name,
        String instructions, [
        StoredDocument? old,
      ]) async {
        final checked = await imports.inspectUpload(
          'alice',
          name,
          utf8.encode(instructions),
        );
        return imports.install(
          'alice',
          checked['id'],
          checked['candidates'][0]['id'],
          updateId: old?.value['id'],
          expectedRevision: old?.revision,
        );
      }

      final first = await install('first.md', content);
      final second = await install(
        'second.md',
        content.replaceAll('Read supplied papers', 'New method'),
        first,
      );
      final id = first.value['id'];
      final pinned = SelectedSkills(store, 'alice', [
        {'id': id, 'version_id': second.value['current_version_id']},
      ]);
      final changed = await call(
        'POST',
        '/v1/capabilities/$id/version',
        body: {
          'version_id': first.value['current_version_id'],
          'expected_revision': second.revision,
        },
      );
      expect(changed.$1, 200, reason: '${changed.$2}');
      expect(changed.$2['record']['source']['file_name'], 'first.md');
      expect(changed.$2['record']['description'], 'Read supplied papers');
      expect(
        changed.$2['record']['versions'][0],
        isNot(contains('import_snapshot')),
      );
      expect(
        utf8.decode(pinned.files(pinned.entries.values.single)['SKILL.md']!),
        contains('New method'),
      );
      // Legacy archive rows precede per-version snapshots. The selected digest
      // is still recoverable; an unknown original filename must stay absent.
      final current = store.get('cap/alice/$id')!;
      final legacy = store.put('cap/alice/$id', {
        ...current.value,
        'versions': [
          for (final raw in current.value['versions'])
            Map.of(raw as Map)..remove('import_snapshot'),
        ],
      }, current.revision);
      final restored = await call(
        'POST',
        '/v1/capabilities/$id/version',
        body: {
          'version_id': second.value['current_version_id'],
          'expected_revision': legacy.revision,
        },
      );
      expect(restored.$1, 200, reason: '${restored.$2}');
      expect(
        restored.$2['record']['source']['content_sha256'],
        second.value['source']['content_sha256'],
      );
      expect(restored.$2['record']['source'], isNot(contains('file_name')));
    },
  );

  test('a stale official install cannot revive a retired tool by switching versions', () async {
    const key = 'cap/alice/market-legacy';
    store.put(key, {
      'id': 'market-legacy',
      'origin': 'market',
      'source': {'curated_capability_id': 'learning-notes-manager'},
      'current_version_id': 'v2',
    }, null);
    final (status, _) = await call(
      'POST',
      '/v1/capabilities/market-legacy/version',
      body: {'expected_revision': 1, 'version_id': 'v1'},
    );
    expect(status, 410);
    expect(store.get(key)!.revision, 1);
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
        'capability_id': 'test-release-switch',
      }, null);
      store.put('cap/alice/market-official-publication', {
        'id': 'market-official-publication',
        'kind': 'skill',
        'name': 'test-release-switch',
        'description': 'Official package',
        'origin': 'market',
        'enabled': false,
        'show_in_menu': false,
        'curated_capability_id': 'test-release-switch',
        'source': {
          'publication_id': 'official-publication',
          'curated_capability_id': 'test-release-switch',
        },
        'current_version_id': 'version-two',
        'versions': [
          {
            'id': 'version-one',
            'number': 1,
            'artifact_key': 'test/official-v1.zip',
            'content_hash': 'a' * 64,
            'market_display': {
              'name': 'test-release-switch',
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
              'name': 'test-release-switch',
              'description': 'Second installed introduction',
              'presentation': {'title': 'Version two'},
            },
            'capability_release': {
              'id': 'test-release-switch',
              'capabilities': ['learning_notes.append'],
            },
          },
        ],
        'capability_release': {
          'id': 'test-release-switch',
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
    'installed package requirements follow the caller and pinned version',
    () async {
      final hash = sha256.convert(utf8.encode('foundation')).toString();
      final pin = {
        'id': 'foundation',
        'version': '1.0.0',
        'source': 'installation',
        'installation_id': 'base',
        'sha256': hash,
      };
      store.put('cap/alice/consumer', {
        'id': 'consumer',
        'kind': 'skill',
        'current_version_id': 'active',
        'versions': [
          {'id': 'past'},
          {
            'id': 'active',
            'package_dependencies': [pin],
          },
        ],
        'package_requirements': [
          {'status': 'forged'},
        ],
      }, null);
      Map<String, dynamic> base(String version, bool enabled) => {
        'id': 'base',
        'kind': 'skill',
        'origin': 'upload',
        'enabled': enabled,
        'current_version_id': 'active',
        'versions': [
          {
            'id': 'active',
            'package_id': 'foundation',
            'package_version': version,
            'content_hash': hash,
          },
        ],
      };
      store.put('cap/bob/base', base('1.0.0', true), null);
      Future<void> check(String status) async {
        final reading = await call('GET', '/v1/capabilities/consumer');
        expect(reading.$1, 200);
        expect(reading.$2['record']['package_requirements'], [
          {...pin, 'status': status},
        ]);
        final listing = await call('GET', '/v1/capabilities');
        final items = (listing.$2['items'] as List).whereType<Map>();
        expect(
          items.firstWhere(
            (r) => r['id'] == 'consumer',
          )['package_requirements'],
          reading.$2['record']['package_requirements'],
        );
      }

      expect(
        (await call('GET', '/v1/capabilities/consumer', tenant: 'bob')).$1,
        404,
      );
      await check('install');
      final installed = store.put('cap/alice/base', base('1.1.0', false), null);
      await check('enable');
      final enabled = store.put(
        'cap/alice/base',
        base('1.1.0', true),
        installed.revision,
      );
      await check('switch_version');
      store.put('cap/alice/base', base('1.0.0', true), enabled.revision);
      await check('ready');
      final plain = await call('GET', '/v1/capabilities/base');
      expect(plain.$2['record'], isNot(contains('package_requirements')));
    },
  );

  test('stale manual market update preserves a concurrent uninstall', () async {
    await call(
      'POST',
      '/v1/capabilities/sync',
      body: {'record': record(), 'expected_revision': 0},
    );
    final publication = SkillMarket(store).publish('alice', 'skill-a', 1, 0);
    final id = publication.value['id'];
    final path = '/v1/skill-market/$id/install';
    Future<(int, Map<String, dynamic>)> install(Map extras) => call(
      'POST',
      path,
      tenant: 'bob',
      body: {'publication_revision': publication.revision, ...extras},
    );
    final first = await install({});
    expect(first.$1, 200);
    final initial = first.$2['record']['cloud_revision'];
    expect((await install({'expected_revision': initial})).$1, 200);
    final removed = await call(
      'DELETE',
      '/v1/capabilities/market-$id?expected_revision=$initial',
      tenant: 'bob',
    );
    expect(removed.$1, 200);
    expect((await install({'expected_revision': initial})).$1, 409);
    expect((await install({'expected_revision': null})).$1, 400);
    expect(store.get('cap/bob/market-$id')!.value['deleted_at'], isNotNull);
  });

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
