import 'dart:convert';
import 'dart:io';

import 'package:genkit/genkit.dart' show Genkit, ToolResult;
import 'package:pi_resources/context_compression.dart';
import 'package:test/test.dart';
import 'package:xiaoqi_genkit_server/src/builtin_capability_skills.dart';
import 'package:xiaoqi_genkit_server/src/note_device_tools.dart';
import 'package:xiaoqi_genkit_server/src/selected_skills.dart';
import 'package:xiaoqi_genkit_server/src/store.dart';
import 'package:xiaoqi_genkit_server/src/tool_menu_preferences.dart';

void main() {
  late Directory root;
  late CloudStore store;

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
        expect(header, contains('description: ${entry.value.name}'));
      }
    },
  );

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
