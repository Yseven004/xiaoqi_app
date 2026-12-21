import 'dart:convert';
import 'dart:io';

import 'package:genkit/genkit.dart' show Genkit, ToolResult;
import 'package:pi_resources/builtin_catalog.dart';
import 'package:pi_resources/context_compression.dart';
import 'package:pi_resources/note_templates.dart';
import 'package:test/test.dart';
import 'package:xiaoqi_genkit_server/src/agent_capability_tools.dart';
import 'package:xiaoqi_genkit_server/src/builtin_capability_skills.dart';
import 'package:xiaoqi_genkit_server/src/note_device_tools.dart';
import 'package:xiaoqi_genkit_server/src/selected_skills.dart';
import 'package:xiaoqi_genkit_server/src/store.dart';
import 'package:xiaoqi_genkit_server/src/tool_menu_preferences.dart';

void main() {
  late Directory root;
  late CloudStore store;

  test('shared chat catalog matches execution, menu and tool owners', () {
    expect(
      builtinCapabilitySkills.keys,
      unorderedEquals(builtinAgentCatalog.keys),
    );
    expect(builtinAgentCatalog, isNot(contains(compressionSkill)));
    for (final binding in builtinAgentCatalog.entries) {
      final id = binding.key;
      final identity = binding.value;
      expect(builtinCapabilitySkills[id]?.name, identity.name, reason: id);
      expect(
        selectedBuiltinCapability({'type': 'builtin_skill', 'id': id}),
        id,
      );
      if (identity.parentId case final parent?) {
        expect(builtinAgentCatalog[parent]?.plugin, isTrue, reason: id);
        expect(builtinAgentCatalog[parent]?.parentId, isNull);
      }
    }
    for (final key in defaultMenuTools) {
      expect(builtinAgentCatalog, contains(key.substring('builtin:'.length)));
    }
    for (final tool in AgentCapabilityTools.skillByTool.entries) {
      expect(builtinAgentCatalog, contains(tool.value), reason: tool.key);
    }
    expect(
      selectedBuiltinCapability({'type': 'builtin_skill', 'id': notesDetailId}),
      superNotesId,
    );
    expect(
      selectedBuiltinCapability({'type': 'plugin', 'id': notesDetailId}),
      isNull,
    );
  });

  test(
    'built-ins validate each label, deduplicate aliases and ignore personal namesakes',
    () {
      final tools = [
        {'type': 'builtin_skill', 'id': superNotesId},
        {'type': 'builtin_skill', 'id': notesDetailId},
        {'type': 'plugin', 'id': browserOperationId, 'version_id': 'private'},
        {'type': 'builtin_skill', 'id': noteVisualizationSkillId},
      ];
      expect(
        selectedBuiltinCapabilities({'selected_capabilities': tools}),
        unorderedEquals([superNotesId, noteVisualizationSkillId]),
      );
      for (final index in [0, tools.length]) {
        final choices = [...tools]
          ..insert(index, {'type': 'builtin_skill', 'id': 'missing'});
        expect(
          () => selectedBuiltinCapabilities({
            ...tools.first,
            'selected_capabilities': choices,
          }),
          throwsFormatException,
        );
      }
    },
  );

  test('browser discovery does not depend on shortcut visibility', () async {
    final settings = BuiltinSkillPreferences(store, 'tenant-a', 'account-a');
    final menu = ToolMenuPreferences(store, 'tenant-a', 'account-a');
    const key = 'builtin:$browserOperationId';
    expect(defaultMenuTools, isNot(contains(key)));
    expect(browserOperationId, 'web-screenshot');
    expect(builtinAgentCatalog[browserOperationId]!.aliases, contains('网页截图'));
    expect(builtinAgentCatalog[browserOperationId]!.name, '浏览器操作');
    expect(
      AgentCapabilityTools.skillByTool['browser_action'],
      browserOperationId,
    );
    expect(
      AgentCapabilityTools.skillByTool,
      isNot(contains('capture_webpage')),
    );
    for (final show in [false, true, false]) {
      menu.setVisible(key, show);
      expect(menu.overrides.contains(key), show);
      expect(settings.enabled(browserOperationId), isTrue);
    }
    final staged = await stageBuiltinCapabilitySkills(
      root,
      enabledIds: builtinCapabilitySkills.keys.where(settings.enabled),
    );
    expect(
      await File('$staged/$browserOperationId/SKILL.md').readAsString(),
      contains('browser_action'),
    );
    settings.setEnabled(browserOperationId, false);
    menu.setVisible(key, true);
    expect(settings.enabled(browserOperationId), isFalse);
  });

  test('disabling notes after registration prevents cover requests', () async {
    final settings = BuiltinSkillPreferences(store, 'tenant-a', 'account-a');
    final ai = Genkit(isDevEnv: false, promptDir: null);
    registerNoteDeviceTools(
      ai,
      artifacts: const [
        {'task_id': 'turn', 'id': 'turn.image', 'media_type': 'image/png'},
      ],
      attachmentIds: const {},
      userText: '把这张图设为复习笔记本的封面',
      canManageNotes: () => settings.enabled('conversation-notes'),
      canSetNoteCover: () => settings.enabled('conversation-notes'),
    );
    final tool = (await ai.registry.lookupAction(.tool, setNotebookCoverTool))!;
    settings.setEnabled('conversation-notes', false);
    final result = await tool.run({
      'artifact_id': 'turn.image',
      'notebook': '复习',
    });
    final output = (result.result as ToolResult<Map<String, dynamic>>).output;
    expect(output['ok'], isFalse);
    expect(settings.enabled('note-visualize'), isFalse);
    expect(
      BuiltinSkillPreferences(
        store,
        'tenant-a',
        'account-b',
      ).enabled('conversation-notes'),
      isTrue,
    );
  });

  test(
    'discovery keeps stable IDs and includes client display names',
    () async {
      final staged = await stageBuiltinCapabilitySkills(root);
      for (final entry in builtinCapabilitySkills.entries) {
        final file = File('$staged/${entry.key}/SKILL.md');
        final header = (await file.readAsString()).split('---')[1];
        expect(header, contains('name: ${entry.key}\n'));
        final description = header.split('description: ').last;
        expect(description, contains('展示名为${entry.value.name}'));
        final trigger = description.split('。').first;
        expect(trigger, contains('时使用'), reason: entry.key);
        if (entry.key == findSkillsId) {
          expect(trigger, contains('找扩展'));
          expect(description, contains('不安装'));
        }
        if (entry.key == skillInstallerId) {
          expect(trigger, contains('安装或管理'));
          expect(description, contains('只找候选用 $findSkillsName'));
        }
        if (entry.key == superNotesId) {
          expect(trigger, contains('笔记本'));
          expect(description, isNot(contains(notesDetailName)));
          expect(description, isNot(contains('也称')));
          expect(description, contains('只要聊天草稿时不读写'));
        }
      }
    },
  );

  test('only the chosen note template is staged with its editable source and preview', ()async{
    for(final t in [null,...NoteTemplate.values]){
      final staged=await stageBuiltinCapabilitySkills(Directory('${root.path}/${t?.name??"free"}'),
        enabledIds:[superNotesId],editorTools:true,noteTemplate:t);
      final base='$staged/$superNotesId';
      final guide=File('$base/SKILL.md').readAsStringSync();
      for (final path in ['guides/学科排版.md','guides/绘图与批注.md','guides/色彩与字体.md',
          'cases/优秀案例.md','cases/错误与修正.md']) {
        expect(guide,contains(path));
        final chapter=File('$base/$path').readAsStringSync();
        expect(chapter.length,greaterThan(140));
        expect(guide, isNot(contains(chapter)));
      }
      if(t==null){
        expect(Directory('$base/examples').existsSync(),isFalse);
        expect(guide,contains('自由设计'));
      }else{
        final filename='$base/${t.examplePath}';
        expect(Directory('$base/examples').listSync(),hasLength(2));
        final example=jsonDecode(File('$filename.json').readAsStringSync());
        expect(example['blocks'],noteExamples[t]);
        expect(File('$filename.png').readAsBytesSync().take(4),[137,80,78,71]);
        expect(guide,contains('${t.examplePath}.json'));
        expect(guide,contains('${t.examplePath}.png'));
      }
    }
  });

  test('disabled built-ins are not staged for Genkit discovery', () async {
    final settings = BuiltinSkillPreferences(store, 'tenant-a', 'account-a');
    settings.setEnabled('find-skills', false);
    final staged = await stageBuiltinCapabilitySkills(
      root,
      enabledIds: builtinCapabilitySkills.keys.where(settings.enabled),
    );
    final skillNames = Directory(staged).listSync().whereType<Directory>().map(
      (folder) => folder.uri.pathSegments.where((part) => part.isNotEmpty).last,
    );
    expect(
      skillNames,
      unorderedEquals([
        'create-skill',
        'skill-installer',
        'web-screenshot',
        'conversation-notes',
        'note-visualize',
        'memory-management',
      ]),
    );
    expect(Directory('$staged/$compressionSkill').existsSync(), isFalse);
    expect(
      () => selectedBuiltinCapability({
        'type': 'builtin_skill',
        'id': compressionSkill,
      }),
      throwsFormatException,
    );
    settings.setEnabled('memory-management', false);
    settings.setEnabled(compressionSkill, false);
    final disabled = await stageBuiltinCapabilitySkills(
      Directory('${root.path}/next-turn'),
      enabledIds: builtinCapabilitySkills.keys.where(settings.enabled),
    );
    expect(Directory('$disabled/memory-management').existsSync(), isFalse);
    expect(Directory('$disabled/$compressionSkill').existsSync(), isFalse);
    expect(
      BuiltinSkillPreferences(
        store,
        'tenant-a',
        'account-b',
      ).enabled(compressionSkill),
      isTrue,
    );
    expect(
      () => selectedBuiltinCapability({
        'type': 'builtin_skill',
        'id': 'organize-reading-notes',
      }),
      throwsFormatException,
    );
  });

  setUp(() async {
    root = await Directory.systemTemp.createTemp('xiaoqi-selected-skills-');
    store = CloudStore(root: root.path);
    store.putImmutable('artifacts/older', {
      'skills/example/SKILL.md': utf8.encode('older exact version'),
    });
    store.putImmutable('artifacts/current', {
      'skills/example/SKILL.md': utf8.encode('current version'),
    });
    store.put('cap/tenant-a/example-skill', {
      'id': 'example-skill',
      'name': 'Example skill',
      'presentation': {'title': '研读助手'},
      'enabled': true,
      'origin': 'github',
      'current_version_id': 'v-current',
      'versions': [
        {
          'id': 'v-old',
          'artifact_key': 'artifacts/older',
          'components': [
            {
              'id': 'example-component',
              'root': 'skills/example',
              'name': 'Example component',
              'description': '',
            },
          ],
        },
        {
          'id': 'v-current',
          'artifact_key': 'artifacts/current',
          'components': [
            {
              'id': 'example-component',
              'root': 'skills/example',
              'name': 'Example component',
              'description': '',
            },
          ],
        },
      ],
    }, null);
  });

  tearDown(() async {
    store.close();
    await root.delete(recursive: true);
  });

  test(
    'hidden builtins remain discoverable and selected versions stay pinned',
    () async {
      final menu = ToolMenuPreferences(store, 'tenant-a', 'account-a');
      menu.setVisible('builtin:conversation-notes', false);
      menu.setVisible('cap:example-skill', false);
      final settings = BuiltinSkillPreferences(store, 'tenant-a', 'account-a');
      final staged = await stageBuiltinCapabilitySkills(
        root,
        enabledIds: builtinCapabilitySkills.keys.where(settings.enabled),
      );
      expect(File('$staged/conversation-notes/SKILL.md').existsSync(), isTrue);
      expect(settings.enabled('note-visualize'), isTrue);
      final selected = SelectedSkills(store, 'tenant-a', [
        {
          'id': 'example-skill',
          'component_id': 'example-component',
          'version_id': 'v-old',
        },
      ]);
      final alias = selected.entries.keys.single;
      final catalog = selected.document(
        selected.entries[alias]!,
        includeBody: false,
      );
      expect(catalog, contains('name: $alias'));
      expect(catalog, contains('研读助手'));
      expect(selected.reference(alias)['name'], 'Example component');
      final wholePackage = SelectedSkills(store, 'tenant-a', [
        {'id': 'example-skill', 'version_id': 'v-old'},
      ]);
      expect(wholePackage.reference(alias)['name'], '研读助手');
      expect(wholePackage.entries[alias]!['name'], 'Example component');
      expect(catalog, contains('Example skill'));
      expect(catalog, contains('Example component'));
      expect(catalog, isNot(contains('older exact version')));
      final binding = selected.resolve({
        'skill_id': alias,
        'version_id': 'v-old',
      });

      expect(binding['version_id'], 'v-old');
      expect(
        utf8.decode(selected.files(binding)['SKILL.md']!),
        'older exact version',
      );
    },
  );
}
