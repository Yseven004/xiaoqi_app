import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:test/test.dart';
import 'package:xiaoqi_genkit_server/src/agent_runtime.dart';
import 'package:xiaoqi_genkit_server/src/package_dependencies.dart';
import 'package:xiaoqi_genkit_server/src/agent_skill_authoring.dart';
import 'package:xiaoqi_genkit_server/src/capability_import_service.dart';
import 'package:xiaoqi_genkit_server/src/ui_extension_service.dart';
import 'package:xiaoqi_genkit_server/src/official_catalog.dart';
import 'package:xiaoqi_genkit_server/src/plugin_dependencies.dart';
import 'package:xiaoqi_genkit_server/src/plugin_commands.dart';
import 'package:xiaoqi_genkit_server/src/selected_skills.dart';
import 'package:xiaoqi_genkit_server/src/skill_market.dart';
import 'package:xiaoqi_genkit_server/src/store.dart';

Map<String, dynamic> _release(
  String id,
  String version, {
  List<String> capabilities = const [],
}) => {
  'id': id,
  'version': version,
  'type': 'skill',
  'display_name': '测试能力',
  'description': '用于能力包目录测试。',
  'host_api': 1,
  'required_tools': ['read_skill_resource'],
  'runtime': <String, dynamic>{},
  'capabilities': capabilities,
  'mcp': null,
  'source_commit': 'a' * 40,
  'asset_sha256': 'b' * 64,
  'asset_url':
      'https://github.com/Yseven004/xiaoqi-capabilities/releases/download/$id-v$version/$id.zip',
};

Map<String, List<int>> _packageFiles(
  String id,
  String version, {
  String content = '测试内容',
  List<String> capabilities = const [],
}) {
  final release = _release(id, version, capabilities: capabilities);
  final manifest = {
    for (final key in [
      'id',
      'version',
      'type',
      'display_name',
      'description',
      'host_api',
      'required_tools',
      'runtime',
      'capabilities',
      'mcp',
    ])
      key: release[key],
  };
  return {
    'PROVENANCE.json': utf8.encode(
      jsonEncode({
        'author': '测试维护者',
        'copyright': '测试材料',
        'license': 'MIT',
        'version': version,
        'original': true,
        'repository': 'https://github.com/Yseven004/xiaoqi-capabilities',
        'adaptation': '仅用于自动化测试。',
        'limitations': '无。',
      }),
    ),
    'LICENSE.md': utf8.encode('MIT'),
    'xiaoqi-capability.json': utf8.encode(jsonEncode(manifest)),
    'SKILL.md': utf8.encode(
      '---\nname: test-capability\ndescription: 用于能力包测试。\n---\n$content\n',
    ),
  };
}

void main() {
  late Directory directory;
  late CloudStore store;
  setUp(() {
    directory = Directory.systemTemp.createTempSync('official-catalog-');
    store = CloudStore(root: directory.path);
  });
  tearDown(() {
    store.close();
    directory.deleteSync(recursive: true);
  });

  test(
    'registry dependencies gate skill, UI action and package MCP on every use',
    () async {
      final market = SkillMarket(store);
      final service = UiExtensionService(store);
      const core = 'test-pack-core', consumer = 'test-pack-ui';
      const dep = {'source': 'official', 'id': core, 'version': '1.0.0'};
      void publishCore(String version, {List<Map> dependencies = const []}) {
        final files = _packageFiles(core, version);
        final manifest =
            jsonDecode(utf8.decode(files[PackageDependencies.filename]!))
                as Map;
        if (dependencies.isNotEmpty)
          manifest['package_dependencies'] = dependencies;
        files[PackageDependencies.filename] = utf8.encode(jsonEncode(manifest));
        installOfficialPackage(
          store,
          packageId: core,
          files: files,
          release: _release(core, version),
        );
      }

      StoredDocument installCore(String tenant) {
        final publication = market.curatedPublication(
          SkillMarket.publicationId('_official-curated', core),
        )!;
        return market.install(
          tenant,
          publication.value['id'],
          publication.revision,
        );
      }

      final files = <String, List<int>>{
        'commands/inspect.md': utf8.encode('Inspect the selected source.'),
        '.claude-plugin/plugin.json': utf8.encode(
          jsonEncode({'name': consumer}),
        ),
        'skills/$consumer/SKILL.md': utf8.encode(
          '---\nname: $consumer\ndescription: Read the selection.\n---\nRead the selection.',
        ),
        '.mcp.json': utf8.encode(
          jsonEncode({
            'mcpServers': {
              'docs': {'url': 'https://example.org/mcp'},
            },
          }),
        ),
        PackageDependencies.filename: utf8.encode(
          jsonEncode({
            'id': consumer,
            'version': '1.0.0',
            'host_api': 1,
            'developer': 'Test',
            'package_dependencies': [dep],
            'ui': {
              'schema_version': 1,
              'permissions': ['reader.selection'],
              'extensions': [
                {
                  'id': 'annotate',
                  'slot': 'reader.toolbar',
                  'renderer': 'native',
                  'component': 'reader.annotation.toolbar',
                  'component_version': 1,
                  'title': 'Annotate',
                  'action': 'reader.annotate',
                },
              ],
            },
          }),
        ),
      };
      final zip = Archive();
      for (final e in files.entries)
        zip.addFile(ArchiveFile(e.key, e.value.length, e.value));
      final importer = CapabilityImportService(store);
      final inspection = await importer.inspectUpload(
        'alice',
        'consumer.zip',
        ZipEncoder().encode(zip),
      );
      final candidate = (inspection['candidates'] as List).single;
      expect(candidate['kind'], 'plugin');
      final installed = await importer.install(
        'alice',
        inspection['id'],
        candidate['id'],
      );
      final id = installed.value['id'],
          versionId = installed.value['current_version_id'];
      final selection = [
        {'id': id, 'version_id': versionId},
      ];
      final request = {
        'capability_id': id,
        'version_id': versionId,
        'extension_id': 'annotate',
        'action': 'reader.annotate',
      };
      bool discovered() => SelectedSkills(
        store,
        'alice',
        [],
        discover: true,
      ).entries.values.any((e) => e['parent_id'] == id);
      expect(discovered(), isFalse);
      expect(service.list('alice'), isEmpty);
      expect(
        () =>
            service.setGrant('alice', id, versionId, true, installed.revision),
        throwsStateError,
      );
      publishCore('1.0.0');
      final bob = installCore('bob');
      store.put('cap/alice/shadow', {
        ...bob.value,
        'id': 'shadow',
        'origin': 'upload',
      }, null);
      expect(discovered(), isFalse);
      final ownCore = installCore('alice');
      expect(discovered(), isTrue);
      expect(service.list('alice').single['authorized'], isFalse);
      service.setGrant('alice', id, versionId, true, installed.revision);
      expect(
        service.authorizeAction('alice', request)['slot'],
        'reader.toolbar',
      );
      final bound = SelectedSkills(store, 'alice', selection);
      final alias = bound.entries.keys.single;
      final commands = SelectedPluginCommands(store, 'alice', selection);
      final commandAlias = commands.entries.keys.single;
      expect(commands.files(commandAlias), isNotEmpty);
      store.put('mcp/alice/docs', {
        'id': 'docs',
        'url': 'https://example.org/mcp',
        'enabled': true,
      }, null);
      final mcp = PluginDependencies.resolve(store, 'alice', selection);
      expect(mcp.connectionIds, contains('docs'));
      final key = 'cap/alice/${ownCore.value['id']}';
      void change(Map<String, Object?> fields) {
        final row = store.get(key)!;
        store.put(key, {...row.value, ...fields}, row.revision);
      }

      for (final changeTo in [
        {'enabled': false},
        {'deleted_at': '2026-01-01'},
        {'origin': 'upload'},
      ]) {
        change(changeTo);
        expect(discovered(), isFalse);
        expect(() => bound.resolve({'skill_id': alias}), throwsStateError);
        expect(() => commands.files(commandAlias), throwsStateError);
        expect(service.list('alice'), isEmpty);
        expect(
          () => service.authorizeAction('alice', request),
          throwsStateError,
        );
        expect(mcp.hasCurrentParent(store, 'alice', 'docs'), isFalse);
        expect(
          PluginDependencies.resolve(store, 'alice', selection).connectionIds,
          isEmpty,
        );
        change({'enabled': true, 'deleted_at': null, 'origin': 'market'});
      }
      publishCore('2.0.0');
      installCore('alice');
      expect(discovered(), isFalse);
      expect(() => service.authorizeAction('alice', request), throwsStateError);
      change({'current_version_id': ownCore.value['current_version_id']});
      expect(discovered(), isTrue);
      expect(
        service.authorizeAction('alice', request)['action'],
        'reader.annotate',
      );
    },
  );

  test(
    'private ZIP packages resolve only the pinned installation in the same account',
    () async {
      final importer = CapabilityImportService(store);
      Future<StoredDocument> upload(
        String tenant,
        String packageId,
        String body, {
        List<Map> dependencies = const [],
      }) async {
        final files = {
          'SKILL.md': utf8.encode(
            '---\nname: $packageId\ndescription: Test a private skill.\n---\n$body',
          ),
          PackageDependencies.filename: utf8.encode(
            jsonEncode({
              'id': packageId,
              'version': '1.2.0',
              if (dependencies.isNotEmpty) 'package_dependencies': dependencies,
            }),
          ),
        };
        final zip = Archive();
        for (final e in files.entries)
          zip.addFile(ArchiveFile(e.key, e.value.length, e.value));
        final inspection = await importer.inspectUpload(
          tenant,
          '$packageId.zip',
          ZipEncoder().encode(zip),
        );
        return importer.install(
          tenant,
          inspection['id'],
          (inspection['candidates'] as List).single['id'],
        );
      }

      final base = await upload('alice', 'private-core', 'First revision.');
      final pin = {
        'id': 'private-core',
        'version': '1.2.0',
        'source': 'installation',
        'installation_id': base.value['id'],
        'sha256': (base.value['versions'] as List).single['content_hash'],
      };
      final app = await upload(
        'alice',
        'private-consumer',
        'Read with the core.',
        dependencies: [pin],
      );
      final version = (app.value['versions'] as List).single;
      String status(String tenant) =>
          PackageDependencies.statuses(store, tenant, version).single['status'];
      expect(status('alice'), 'ready');
      final selection = [
        {'id': app.value['id'], 'version_id': version['id']},
      ];
      expect(SelectedSkills(store, 'alice', selection).entries, hasLength(1));
      final shadow = await upload(
        'bob',
        'private-core',
        'Different content, same ID and semantic version.',
      );
      expect(shadow.value['id'], isNot(base.value['id']));
      await upload(
        'bob',
        'private-consumer',
        'Read with the core.',
        dependencies: [pin],
      );
      expect(status('bob'), 'install');
      final key = 'cap/alice/${base.value['id']}';
      store.put(key, {...base.value, 'enabled': false}, base.revision);
      expect(status('alice'), 'enable');
      expect(() => SelectedSkills(store, 'alice', selection), throwsStateError);
      expect(
        () => PackageDependencies.snapshot(
          utf8.encode(
            jsonEncode({
              'id': 'private-consumer',
              'version': '1.2.0',
              'package_dependencies': [
                {...pin}..remove('sha256'),
              ],
            }),
          ),
        ),
        throwsFormatException,
      );
      final old = store.get(key)!;
      store.put(key, {
        ...old.value,
        'enabled': true,
        'versions': [
          for (final v in old.value['versions'])
            Map.of(v as Map)
              ..remove('package_id')
              ..remove('package_version'),
        ],
      }, old.revision);
      expect(
        status('alice'),
        'ready',
        reason: 'Existing private installs read only their immutable manifest',
      );
    },
  );

  test(
    'pinning checks user publication identity, hash, cycles and exact versions',
    () {
      final market = SkillMarket(store);
      const tenant = 'alice', author = 'publisher', authorId = 'package-draft';
      final record = normalizeAuthoredSkill(store, author, {
        'id': authorId,
        'name': 'foundation',
        'description': 'A foundation.',
        'current_version_id': 'v1',
        'presentation': {'title': 'Foundation'},
        'versions': [
          {
            'id': 'v1',
            'content':
                '---\nname: foundation\ndescription: Read a book.\n---\nRead a book.',
            'files': {
              PackageDependencies.filename: base64Encode(
                utf8.encode(
                  jsonEncode({'id': 'foundation', 'version': '1.1.0'}),
                ),
              ),
            },
          },
        ],
      });
      final doc = store.put('cap/$author/$authorId', {
        ...record,
        'owner_tenant': author,
      }, null);
      final publication = market.publish(author, authorId, doc.revision, 0);
      final target = market.install(
        tenant,
        publication.value['id'],
        publication.revision,
      );
      final targetVersion = (target.value['versions'] as List).single;
      final pin = {
        'source': publication.value['id'],
        'id': 'foundation',
        'version': '1.1.0',
        'sha256': targetVersion['content_hash'],
      };
      Map prerequisite(List deps, {String id = 'consumer'}) =>
          PackageDependencies.snapshot(
            utf8.encode(
              jsonEncode({
                'id': id,
                'version': '1.0.0',
                'package_dependencies': deps,
              }),
            ),
          );
      expect(
        PackageDependencies.available(store, tenant, prerequisite([pin])),
        isTrue,
      );
      expect(
        PackageDependencies.available(store, author, prerequisite([pin])),
        isTrue,
      );
      expect(
        PackageDependencies.available(store, 'other', prerequisite([pin])),
        isFalse,
      );
      for (final incorrect in [
        {'id': 'other'},
        {'sha256': 'a' * 64},
        {'source': 'c' * 64},
        {'version': '1.1.1'},
      ]) {
        expect(
          PackageDependencies.available(
            store,
            tenant,
            prerequisite([
              {...pin, ...incorrect},
            ]),
          ),
          isFalse,
        );
      }
      expect(
        () => prerequisite([
          {...pin, 'version': '^1.0'},
        ]),
        throwsFormatException,
      );
      expect(
        () => prerequisite([pin], id: 'foundation'),
        throwsFormatException,
      );
      expect(() => prerequisite([pin, pin]), throwsFormatException);
      expect(
        () => prerequisite([
          {...pin}..remove('sha256'),
        ]),
        throwsFormatException,
      );
      const a = {'source': 'official', 'id': 'cycle-aa', 'version': '1.0.0'};
      const b = {'source': 'official', 'id': 'cycle-bb', 'version': '1.0.0'};
      for (final (id, edge) in [('cycle-aa', b), ('cycle-bb', a)]) {
        final files = _packageFiles(id, '1.0.0');
        final manifest =
            jsonDecode(utf8.decode(files[PackageDependencies.filename]!))
                as Map;
        manifest['package_dependencies'] = [edge];
        files[PackageDependencies.filename] = utf8.encode(jsonEncode(manifest));
        installOfficialPackage(
          store,
          packageId: id,
          files: files,
          release: _release(id, '1.0.0'),
        );
        final pubId = SkillMarket.publicationId('_official-curated', id);
        market.install(
          tenant,
          pubId,
          market.curatedPublication(pubId)!.revision,
        );
      }
      expect(
        PackageDependencies.available(store, tenant, prerequisite([a])),
        isFalse,
      );
      expect(PackageDependencies.available(store, tenant, {}), isTrue);
    },
  );

  test('retired releases in a cached publisher index are ignored', () {
    final catalog = {
      'schema_version': 1,
      'repository': 'Yseven004/xiaoqi-capabilities',
      'packages': [_release('study-notes-studio', '1.0.0')],
    };
    final rows = readOfficialCatalog(store, catalog);
    expect(rows, isEmpty);
    expect(readOfficialCatalog(store, {...catalog, 'packages': []}), isEmpty);
    expect(
      () => readOfficialCatalog(store, {
        ...catalog,
        'packages': [_release('../invalid', '1.0.0')],
      }),
      throwsFormatException,
    );
  });

  test('public notes plugin installs both skills from its pinned release', () {
    const id = 'conversation-notes';
    final release = _release(id, '1.0.0', capabilities: ['notes.manage'])
      ..['type'] = 'plugin'
      ..['required_tools'] = ['manage_notes', 'write_task_text_file'];
    final catalog = {
      'schema_version': 1,
      'repository': 'Yseven004/xiaoqi-capabilities',
      'packages': [release],
    };
    expect(readOfficialCatalog(store, catalog), [release]);

    final files = _packageFiles(id, '1.0.0')..remove('SKILL.md');
    files['xiaoqi-capability.json'] = utf8.encode(jsonEncode(release));
    files['plugin.json'] = utf8.encode(
      jsonEncode({
        r'$schema':
            'https://agent-plugins.org/schemas/1.0.0/plugin.schema.json',
        'name': id,
      }),
    );
    for (final skill in [id, 'note-visualize']) {
      files['skills/$skill/SKILL.md'] = utf8.encode(
        '---\nname: $skill\ndescription: 用于测试。\n---\n测试内容\n',
      );
    }
    installOfficialPackage(
      store,
      packageId: id,
      files: files,
      release: release,
    );

    final market = SkillMarket(store);
    final publication = market.publications.single;
    final listing = market.listing(publication, 'alice');
    expect(listing['kind'], 'plugin');
    expect(listing['curated_capability_id'], id);
    expect(SelectedSkills(store, 'alice', [], discover: true).entries, isEmpty);
    final installed = market.install(
      'alice',
      listing['id'] as String,
      publication.revision,
    );
    expect(SelectedSkills(store, 'alice', [], discover: true).entries, isEmpty);
    final pinned = SelectedSkills(store, 'alice', [], discover: true, workBindings: [
      {
        'id': installed.value['id'],
        'version_id': installed.value['current_version_id'],
      },
    ]);
    expect(pinned.hasCapabilityClaim('notes.manage', pinned.entries.keys), isTrue);
    store.put('cap/alice/same-name', {
      ...installed.value,
      'id': 'same-name',
      'origin': 'upload',
      'source': {},
      'curated_capability_id': null,
    }, null);
    final current = SelectedSkills(store, 'alice', [], discover: true);
    expect(current.entries.values.map((entry) => entry['parent_id']).toSet(), {'same-name'});
    expect(current.hasCapabilityClaim('notes.manage', current.entries.keys), isFalse);
    final selected = SelectedSkills(store, 'alice', [
      {
        'id': installed.value['id'],
        'version_id': installed.value['current_version_id'],
      },
    ]);
    expect(
      selected.entries.values.map((entry) => entry['name']),
      unorderedEquals([id, 'note-visualize']),
    );
    expect(
      selected.hasCapabilityClaim('notes.manage', selected.entries.keys),
      isTrue,
    );
  });

  test(
    'retirement filters official identity and preserves exact old bindings',
    () {
      final market = SkillMarket(store);
      const slug = 'study-notes-studio';
      final publicId = SkillMarket.publicationId('_official-curated', slug);
      final retiredId = 'market-$publicId';
      final selection = {'id': retiredId, 'version_id': 'v1'};
      final installed = {
        'id': retiredId,
        'name': slug,
        'kind': 'skill',
        'enabled': true,
        'origin': 'market',
        'source': {'publication_id': publicId},
        'current_version_id': 'v1',
        'versions': [
          {'id': 'v1', 'artifact_key': 'probe/official'},
        ],
      };
      store.putImmutable('probe/official', _packageFiles(slug, '1.0.0'));
      store.put('cap/alice/$retiredId', installed, null);
      store.put('cap/alice/private-copy', {
        ...installed,
        'id': 'private-copy',
        'origin': 'local',
      }, null);
      final request = {
        'selected_capabilities': [selection],
      };
      expect(
        () => market.applyRetirement('alice', request),
        throwsFormatException,
      );
      final inherited = <String, dynamic>{...request};
      market.applyRetirement('alice', inherited, dropInheritedSelections: true);
      expect(inherited['selected_capabilities'], isEmpty);
      final task = {
        'selection_binding': jsonEncode([selection]),
      };
      market.applyRetirement('alice', request, task: task);
      expect(request['selected_capabilities'], [selection]);
      expect(
        () => market.applyRetirement('alice', {
          'selected_capabilities': [
            {...selection, 'version_id': 'v2'},
          ],
        }, task: task),
        throwsFormatException,
      );
      final newTurn = SelectedSkills(store, 'alice', [], discover: true);
      expect(newTurn.entries.values.map((entry) => entry['parent_id']), [
        'private-copy',
      ]);
      final resumed = SelectedSkills(
        store,
        'alice',
        request['selected_capabilities'],
      );
      expect(
        resumed.files(resumed.entries.values.single)['SKILL.md'],
        isNotEmpty,
      );
      expect(store.get('cap/alice/$retiredId')!.revision, 1);
      expect(
        () => installOfficialPackage(
          store,
          packageId: slug,
          files: _packageFiles(slug, '1.0.0'),
          release: _release(slug, '1.0.0'),
        ),
        throwsFormatException,
      );
    },
  );

  test('retired official identities survive incomplete installation caches', () {
    final retired = OfficialPackageRetirements(store);
    const slug = 'learning-notes-manager';
    final publication = SkillMarket.publicationId('_official-curated', slug);
    for (final source in [
      {'id': 'market-$publication'},
      {'curated_capability_id': slug},
      {'source': {'curated_capability_id': slug}},
      {'source': {'publication_id': publication}},
    ]) {
      expect(retired.isRetiredInstallation({...source, 'origin': 'market'}), isTrue);
      expect(retired.isRetiredInstallation({...source, 'origin': 'local'}), isFalse);
    }
    expect(retired.isRetiredInstallation({
      'origin': 'market',
      'name': slug,
      'source': {'publication_id': SkillMarket.publicationId('alice', slug)},
    }), isFalse);
  });

  test('verified package release is installed as a curated version', () {
    final release = _release('test-study-tools', '1.0.0');
    final files = _packageFiles('test-study-tools', '1.0.0');
    final change = installOfficialPackage(
      store,
      packageId: 'test-study-tools',
      files: files,
      release: release,
    );
    expect(change['updated'], isTrue);
    final publicId = SkillMarket.publicationId(
      '_official-curated',
      'test-study-tools',
    );
    final publication = store.get('skill-market/$publicId')!;
    expect(publication.value['owner_tenant'], '_official-curated');
    expect(
      SkillMarket(store).listing(publication, 'alice')['curated_capability_id'],
      'test-study-tools',
    );
    expect(
      (publication.value['record'] as Map)['current_version_id'],
      startsWith('release-1.0.0-'),
    );
    expect(
      installOfficialPackage(
        store,
        packageId: 'test-study-tools',
        files: files,
        release: release,
      )['updated'],
      isFalse,
    );
    expect(store.get('skill-market/$publicId')!.revision, publication.revision);
    final installed = SkillMarket(
      store,
    ).install('alice', publicId, publication.revision);
    expect(installed.value['curated_capability_id'], 'test-study-tools');
    final selected = SelectedSkills(store, 'alice', [
      {
        'id': installed.value['id'],
        'version_id': installed.value['current_version_id'],
      },
    ]);
    expect(
      utf8.decode(selected.files(selected.entries.values.single)['SKILL.md']!),
      contains('测试内容'),
    );
  });

  test(
    'official and uploaded UI-only packages share grants and native slots',
    () async {
      const id = 'reader-controls';
      final release = _release(id, '1.0.0')..['type'] = 'plugin';
      final files = _packageFiles(id, '1.0.0')..remove('SKILL.md');
      files['plugin.json'] = utf8.encode(
        jsonEncode({
          r'$schema':
              'https://agent-plugins.org/schemas/1.0.0/plugin.schema.json',
          'name': id,
        }),
      );
      final manifest = {
        ...release,
        'developer': 'Example',
        'ui': {
          'schema_version': 1,
          'permissions': ['reader.annotations', 'reader.selection'],
          'extensions': [
            for (final slot in ['toolbar', 'overlay', 'sidebar'])
              {
                'id': slot,
                'slot': 'reader.$slot',
                'renderer': 'native',
                'component': 'reader.annotation.$slot',
                'component_version': 1,
                'title': slot,
                if (slot != 'overlay') 'action': 'reader.annotate',
              },
          ],
        },
      };
      for (final unsupported in [
        {
          'required_tools': ['unavailable_host_tool'],
        },
        {
          'dependencies': ['another-ui-runtime'],
        },
        {
          'runtime': {'requires_native_code': true},
        },
        {
          'ui': {
            'schema_version': 1,
            'permissions': ['workspace.panel'],
            'extensions': [
              {
                'id': 'blocked',
                'slot': 'reader.overlay',
                'renderer': 'schema',
                'component': 'host.card',
                'component_version': 1,
                'title': 'Overlay',
                'action': 'workspace.open',
              },
            ],
          },
        },
      ]) {
        files['xiaoqi-capability.json'] = utf8.encode(
          jsonEncode({...manifest, ...unsupported}),
        );
        expect(
          CapabilityImportService.discover(files, '').single['status'],
          'unsupported',
        );
      }
      files['xiaoqi-capability.json'] = utf8.encode(jsonEncode(manifest));
      installOfficialPackage(
        store,
        packageId: id,
        files: files,
        release: release,
      );
      final service = UiExtensionService(store);
      final market = SkillMarket(store);
      final publication = market.publications.single;
      expect(service.list('alice'), isEmpty);
      final official = market.install(
        'alice',
        publication.value['id'],
        publication.revision,
      );
      final importer = CapabilityImportService(store);
      final zip = Archive();
      for (final e in files.entries) {
        zip.addFile(ArchiveFile(e.key, e.value.length, e.value));
      }
      final upload = await importer.inspectUpload(
        'bob',
        'reader.zip',
        ZipEncoder().encode(zip),
      );
      final candidate = (upload['candidates'] as List).single;
      final personal = await importer.install(
        'bob',
        upload['id'],
        candidate['id'],
      );
      for (final (tenant, installed) in [
        ('alice', official),
        ('bob', personal),
      ]) {
        final rows = service.list(tenant);
        expect(
          rows.map((r) => r['slot']),
          unorderedEquals([
            'reader.toolbar',
            'reader.overlay',
            'reader.sidebar',
          ]),
        );
        expect(rows.every((r) => r['authorized'] == false), true);
        expect(
          SelectedSkills(store, tenant, [], discover: true).entries,
          isEmpty,
        );
        service.setGrant(
          tenant,
          installed.value['id'],
          installed.value['current_version_id'],
          true,
          installed.revision,
        );
        final request = {
          'capability_id': installed.value['id'],
          'version_id': installed.value['current_version_id'],
          'extension_id': 'toolbar',
          'action': 'reader.annotate',
        };
        expect(
          service.authorizeAction(tenant, request)['component'],
          'reader.annotation.toolbar',
        );
        expect(
          () => service.authorizeAction(tenant, {
            ...request,
            'extension_id': 'overlay',
          }),
          throwsStateError,
        );
      }
    },
  );

  test(
    'new registry identity, immutable versions and persistent withdrawals',
    () {
      const id = 'independent-skill';
      final first = _release(id, '1.0.0');
      final catalog = {
        'schema_version': 1,
        'repository': 'Yseven004/xiaoqi-capabilities',
        'packages': [first],
      };
      final row = readOfficialCatalog(store, catalog).single;
      final files = _packageFiles(id, '1.0.0');
      installOfficialPackage(store, packageId: id, files: files, release: row);
      final market = SkillMarket(store);
      final publication = market.publications.single;
      final publicId = publication.value['id'] as String;
      final installation = market.install(
        'alice',
        publicId,
        publication.revision,
      );
      final installedId = installation.value['id'];
      final binding = {
        'id': installedId,
        'version_id': installation.value['current_version_id'],
      };
      expect(
        () => installOfficialPackage(
          store,
          packageId: id,
          files: _packageFiles(id, '1.0.0', content: '不同内容'),
          release: first,
        ),
        throwsFormatException,
      );
      installOfficialPackage(
        store,
        packageId: id,
        files: _packageFiles(id, '2.0.0'),
        release: _release(id, '2.0.0'),
      );
      expect(
        () => installOfficialPackage(
          store,
          packageId: id,
          files: files,
          release: first,
        ),
        throwsFormatException,
      );
      final latest = market.publications.single;
      expect(latest.value['capability_release']['version'], '2.0.0');
      expect(readOfficialCatalog(store, {...catalog, 'packages': []}), isEmpty);
      expect(market.publications.single.revision, latest.revision);
      expect(
        () => readOfficialCatalog(store, {
          ...catalog,
          'repository': 'other/repo',
          'retired_package_ids': [id],
        }),
        throwsFormatException,
      );
      expect(market.publicationFor('alice', publicId), isNotNull);
      expect(
        readOfficialCatalog(store, {
          ...catalog,
          'retired_package_ids': [id],
        }),
        isEmpty,
      );
      expect(readOfficialCatalog(store, catalog), isEmpty);
      expect(market.publications, isEmpty);
      expect(market.publicationFor('alice', publicId), isNull);
      expect(market.curatedPublication(publicId), isNull);
      expect(
        () => market.install('bob', publicId, latest.revision),
        throwsFormatException,
      );
      expect(
        () => installOfficialPackage(
          store,
          packageId: id,
          files: files,
          release: first,
        ),
        throwsFormatException,
      );
      expect(
        SelectedSkills(store, 'alice', [], discover: true).entries,
        isEmpty,
      );
      final request = {
        'selected_capabilities': [binding],
      };
      expect(
        () => market.applyRetirement('alice', request),
        throwsFormatException,
      );
      market.applyRetirement(
        'alice',
        request,
        task: {
          'selection_binding': jsonEncode([binding]),
        },
      );
      final resumed = SelectedSkills(store, 'alice', [binding]);
      expect(
        resumed.files(resumed.entries.values.single)['SKILL.md'],
        files['SKILL.md'],
      );
      expect(
        store.get('cap/alice/$installedId')!.revision,
        installation.revision,
      );
      final reopened = CloudStore(root: directory.path);
      try {
        expect(SkillMarket(reopened).publications, isEmpty);
      } finally {
        reopened.close();
      }
    },
  );

  test('official remote MCP plugin requires a matching tenant connection', () {
    const id = 'new-remote-connector';
    const url = 'https://example.org/mcp';
    final release = _release(id, '1.0.0')..['type'] = 'plugin';
    final files = _packageFiles(id, '1.0.0')..remove('SKILL.md');
    files['xiaoqi-capability.json'] = utf8.encode(jsonEncode(release));
    void configure(Map definition, {bool unsupported = false}) {
      files['.codex-plugin/plugin.json'] = utf8.encode(
        jsonEncode({
          'name': id,
          'mcpServers': {'search': definition},
          if (unsupported) 'extensions': {},
        }),
      );
    }

    void publish() => installOfficialPackage(
      store,
      packageId: id,
      files: files,
      release: release,
    );
    for (final config in [
      {'url': 'https://localhost/mcp'},
      {
        'url': url,
        'headers': {'Authorization': 'embedded'},
      },
      {'command': 'invalid command', 'url': url},
    ]) {
      configure(config);
      expect(publish, throwsFormatException);
    }
    configure({'url': url}, unsupported: true);
    expect(publish, throwsFormatException);
    configure({'url': url, 'type': 'http'});
    publish();
    final market = SkillMarket(store);
    final row = market.publications.single;
    final installed = market.install('alice', row.value['id'], row.revision);
    final binding = [
      {
        'id': installed.value['id'],
        'version_id': installed.value['current_version_id'],
      },
    ];
    expect(installed.value['compatibility']['components'].single['url'], url);
    store.put('mcp/bob/bobs', {'id': 'bobs', 'url': url}, null);
    final missing = PluginDependencies.resolve(store, 'alice', binding);
    expect(missing.connectionIds, isEmpty);
    expect(missing.unavailable, isNotEmpty);
    store.put('mcp/alice/owned', {'id': 'owned', 'url': url}, null);
    expect(PluginDependencies.resolve(store, 'alice', binding).connectionIds, {
      'owned',
    });
  });

  test('official releases expose and validate the separate market intro', () {
    const id = 'test-study-tools';
    const version = '1.0.0';
    final release = _release(id, version);
    final files = _packageFiles(id, version);
    final manifest =
        jsonDecode(utf8.decode(files['xiaoqi-capability.json']!)) as Map;
    void setIntro(String intro) {
      manifest['short_description'] = intro;
      files['xiaoqi-capability.json'] = utf8.encode(jsonEncode(manifest));
    }

    Map<String, dynamic> publish() => installOfficialPackage(
      store,
      packageId: id,
      files: files,
      release: release,
    );
    setIntro(List.filled(25, '读').join());
    expect(publish, throwsFormatException);
    expect(SkillMarket(store).publications, isEmpty);

    setIntro('梳理  \n阅读笔记');
    publish();
    final market = SkillMarket(store);
    final publication = market.publications.single;
    expect(market.listing(publication, 'alice')['description'], '梳理 阅读笔记');
    final detail = market.listing(publication, 'alice', detail: true);
    expect(detail['presentation']['short_description'], '梳理 阅读笔记');
    expect(detail['description'], manifest['description']);
    final installed = market.install(
      'alice',
      publication.value['id'] as String,
      publication.revision,
    );
    expect(installed.value['description'], manifest['description']);
  });

  test('ordinary publication cannot impersonate curated source', () {
    store.putImmutable('test/package.zip', {'SKILL.md': utf8.encode('test')});
    store.put('cap/alice/test', {
      'id': 'test',
      'kind': 'skill',
      'origin': 'local',
      'owner_tenant': 'alice',
      'description': 'Test',
      'name': 'test',
      'current_version_id': 'v1',
      'source': {'official': true, 'curated_by': '第七世界'},
      'curated_by': '第七世界',
      'provenance': {'author': 'forged'},
      'presentation': {'title': 'Test'},
      'versions': [
        {'id': 'v1', 'artifact_key': 'test/package.zip'},
      ],
    }, null);
    final market = SkillMarket(store);
    final publication = market.publish('alice', 'test', 1, 0);
    final forged = SelectedSkills(store, 'alice', [
      {'id': 'test', 'version_id': 'v1'},
    ]);
    expect(forged.permitsGeneratedCode(forged.entries.keys), isFalse);
    expect((publication.value['record'] as Map)['curated_by'], isNull);
    expect(market.listing(publication, 'bob')['curated_by'], isNull);
    expect(market.listing(publication, 'bob')['curated_capability_id'], isNull);
    final installed = market.install('bob', publication.value['id'], 1);
    expect((installed.value['source'] as Map)['curated_by'], isNull);
    expect((installed.value['source'] as Map)['official'], isNull);
    expect(installed.value['curated_capability_id'], isNull);
  });

  test(
    'market upgrades keep prior package versions and installation choices',
    () {
      final first = <String, dynamic>{
        'id': 'published-skill',
        'kind': 'skill',
        'name': 'Published skill',
        'description': 'Example',
        'origin': 'market',
        'enabled': true,
        'show_in_menu': true,
        'current_version_id': 'version-a',
        'versions': [
          {
            'id': 'version-a',
            'number': 1,
            'artifact_key': 'package-v1.zip',
            'content_hash': 'a' * 64,
          },
        ],
      };
      final firstVersion = Map<String, dynamic>.from(
        (first['versions'] as List).first as Map,
      );
      store.put('skill-market/publication', {
        'id': 'publication',
        'owner_tenant': 'alice',
        'capability_id': 'published-skill',
        'author': 'alice',
        'record': first,
      }, null);
      final market = SkillMarket(store);
      final installed = market.install('bob', 'publication', 1);
      final custom = Map<String, dynamic>.from(installed.value)
        ..['enabled'] = false
        ..['show_in_menu'] = false;
      final saved = store.put(
        'cap/bob/market-publication',
        custom,
        installed.revision,
      );

      final secondVersion = {
        ...firstVersion,
        'id': 'version-b',
        'number': 2,
        'artifact_key': 'package-v2.zip',
      };
      final second = {
        ...first,
        'current_version_id': 'version-b',
        'versions': [firstVersion, secondVersion],
      };
      final updatedPublication = store.put('skill-market/publication', {
        'id': 'publication',
        'owner_tenant': 'alice',
        'capability_id': 'published-skill',
        'author': 'alice',
        'record': second,
      }, 1);
      final upgraded = market.install(
        'bob',
        'publication',
        updatedPublication.revision,
      );

      expect(upgraded.value['current_version_id'], 'version-b');
      expect(
        (upgraded.value['versions'] as List).map((v) => v['id']),
        containsAll(['version-a', 'version-b']),
      );
      expect(upgraded.value['enabled'], isFalse);
      expect(upgraded.value['show_in_menu'], isFalse);
      expect(upgraded.revision, saved.revision + 1);
    },
  );

  test(
    'an independently released package adds a version without auto-updating users',
    () {
      installOfficialPackage(
        store,
        packageId: 'test-study-tools',
        files: _packageFiles('test-study-tools', '1.0.0'),
        release: _release('test-study-tools', '1.0.0'),
      );
      final id = SkillMarket.publicationId(
        '_official-curated',
        'test-study-tools',
      );
      final firstPublication = store.get('skill-market/$id')!;
      final market = SkillMarket(store);
      final installed = market.install('alice', id, firstPublication.revision);
      final disabled = store.put('cap/alice/market-$id', {
        ...installed.value,
        'enabled': false,
        'show_in_menu': false,
      }, installed.revision);

      final metadata = _release('test-study-tools', '1.0.1');
      final files = _packageFiles(
        'test-study-tools',
        '1.0.1',
        content: '新版本内容',
      );
      installOfficialPackage(
        store,
        packageId: 'test-study-tools',
        files: files,
        release: metadata,
      );

      final afterPublish = store.get('skill-market/$id')!;
      expect(afterPublish.revision, firstPublication.revision + 1);
      expect((afterPublish.value['record'] as Map)['versions'], hasLength(2));
      expect(
        store.get('cap/alice/market-$id')!.value['current_version_id'],
        installed.value['current_version_id'],
      );
      final updated = market.install('alice', id, afterPublish.revision);
      expect(updated.value['current_version_id'], startsWith('release-1.0.1-'));
      expect(
        (updated.value['versions'] as List).map((version) => version['id']),
        contains(installed.value['current_version_id']),
      );
      expect(updated.value['enabled'], isFalse);
      expect(updated.value['show_in_menu'], isFalse);
      expect(updated.revision, disabled.revision + 1);

      final futurePackage = 'future-study-capability';
      final futureFiles = _packageFiles(futurePackage, '1.0.0');
      final futureMetadata = _release(futurePackage, '1.0.0');
      installOfficialPackage(
        store,
        packageId: futurePackage,
        files: futureFiles,
        release: futureMetadata,
      );
      final futureId = SkillMarket.publicationId(
        '_official-curated',
        futurePackage,
      );
      expect(
        store.get('skill-market/$futureId')!.value['capability_id'],
        futurePackage,
      );
    },
  );

  test('host claims belong to a trusted package version and are immutable', () {
    final firstRelease = _release(
      'future-capability',
      '1.0.0',
      capabilities: ['learning_notes.append'],
    );
    final firstFiles = _packageFiles(
      'future-capability',
      '1.0.0',
      content: '旧版说明',
      capabilities: ['learning_notes.append'],
    );
    installOfficialPackage(
      store,
      packageId: 'future-capability',
      files: firstFiles,
      release: firstRelease,
    );
    final publicationId = SkillMarket.publicationId(
      '_official-curated',
      'future-capability',
    );
    var publication = store.get('skill-market/$publicationId')!;
    var installed = SkillMarket(
      store,
    ).install('alice', publicationId, publication.revision);
    final oldVersion = installed.value['current_version_id'] as String;
    final oldWork = SelectedSkills(store, 'alice', [
      {'id': installed.value['id'], 'version_id': oldVersion},
    ]);
    expect(
      oldWork.hasCapabilityClaim('learning_notes.append', oldWork.entries.keys),
      isTrue,
    );

    installOfficialPackage(
      store,
      packageId: 'future-capability',
      files: _packageFiles('future-capability', '1.1.0', content: '新版说明'),
      release: _release('future-capability', '1.1.0'),
    );
    publication = store.get('skill-market/$publicationId')!;
    installed = SkillMarket(
      store,
    ).install('alice', publicationId, publication.revision);
    final newVersion = installed.value['current_version_id'] as String;
    final newWork = SelectedSkills(store, 'alice', [
      {'id': installed.value['id'], 'version_id': newVersion},
    ]);
    expect(
      newWork.hasCapabilityClaim('learning_notes.append', newWork.entries.keys),
      isFalse,
    );
    expect(
      oldWork.hasCapabilityClaim('learning_notes.append', oldWork.entries.keys),
      isTrue,
    );

    final revision = store.get('skill-market/$publicationId')!.revision;
    expect(
      () => installOfficialPackage(
        store,
        packageId: 'future-capability',
        files: _packageFiles(
          'future-capability',
          '1.1.0',
          content: '新版说明',
          capabilities: ['learning_notes.append'],
        ),
        release: _release(
          'future-capability',
          '1.1.0',
          capabilities: ['learning_notes.append'],
        ),
      ),
      throwsFormatException,
    );
    expect(store.get('skill-market/$publicationId')!.revision, revision);
    // A live selection must not keep host write access after a withdrawal.
    OfficialPackageRetirements.remember(store, {'future-capability'});
    expect(
      oldWork.hasCapabilityClaim(
        'learning_notes.append',
        oldWork.explicitIds,
        explicitOnly: true,
      ),
      isFalse,
    );
    expect(oldWork.files(oldWork.entries.values.single)['SKILL.md'], isNotEmpty);
  });

  test('documentation access keeps exact resource names with spaces', () {
    const path = 'assets/templates/Cross-modal disentanglement - 2.html';
    expect(GenkitXiaoqiAgentRuntime.safeSkillResourcePath(path), path);
  });

  test('documentation access still refuses traversal and root scripts', () {
    for (final path in [
      '../SKILL.md',
      '/etc/passwd',
      'handbook/../SKILL.md',
      'scripts/extract.py',
      'extract.py',
      'C:\\private\\SKILL.md',
      'handbook//rules.md',
      './UPSTREAM-SKILL.md',
    ]) {
      expect(
        () => GenkitXiaoqiAgentRuntime.safeSkillResourcePath(path),
        throwsFormatException,
      );
    }
  });
}
