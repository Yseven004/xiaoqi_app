import 'package:flutter/material.dart';

import 'capability_inline_label.dart';

/// A private, enabled skill that the host has already saved for this task.
class CreatedSkillReceipt {
  const CreatedSkillReceipt._({
    required this.taskId,
    required this.id,
    required this.versionId,
    required this.displayName,
    required this.description,
    required this.promptExample,
    required this.artifactIds,
    required this.previousVersion,
    required this.enabled,
    required this.plugin,
  });

  static const field = 'created_skill';

  final String taskId;
  final String id;
  final String versionId;
  final String displayName;
  final String description;
  final String promptExample;
  final Set<String> artifactIds;
  final String? previousVersion;
  final bool enabled;
  final bool plugin;
  String get kind => plugin ? 'plugin' : 'skill';
  String get section => plugin ? '插件' : '技能';

  static CreatedSkillReceipt? fromPayload(Object? value, {String? taskId}) {
    if (value is! Map ||
        !const {
          'enabled',
          'saved_disabled',
          'plugin_enabled',
        }.contains(value['status'])) {
      return null;
    }
    String? read(String key) => switch (value[key]) {
      final String text when text.trim().isNotEmpty => text.trim(),
      _ => null,
    };

    final payloadTaskId = read('task_id');
    final id = read('id');
    final versionId = read('version_id');
    final displayName = read('display_name');
    final description = read('description');
    final promptExample = read('prompt_example');
    if (payloadTaskId == null ||
        (taskId != null && payloadTaskId != taskId) ||
        id == null ||
        versionId == null ||
        displayName == null ||
        description == null ||
        promptExample == null) {
      return null;
    }
    return CreatedSkillReceipt._(
      taskId: payloadTaskId,
      id: id,
      versionId: versionId,
      displayName: displayName,
      description: description,
      promptExample: promptExample,
      previousVersion: read('previous_version_id'),
      enabled: value['status'] != 'saved_disabled',
      plugin: value['status'] == 'plugin_enabled',
      artifactIds: Set.unmodifiable([
        if (value['artifact_ids'] case final List ids)
          ...ids.whereType<String>(),
      ]),
    );
  }

  static CreatedSkillReceipt? fromTaskArtifactMetadata(
    Iterable<Object?> metadata, {
    required String taskId,
  }) {
    for (final artifact in metadata.whereType<Map>()) {
      if (artifact['task_id'] != taskId) continue;
      final receipt = fromPayload(artifact[field], taskId: taskId);
      if (receipt != null) return receipt;
    }
    return null;
  }

  String get usage {
    if (!enabled) return '已保存到「我的技能」，还没启用。可以在市场的「我的」里启用。';
    final status = previousVersion == null
        ? '已保存到「市场 → $section → 我的」。'
        : '已在「市场 → $section → 我的」中更新。';
    final example = editableExample;
    if (example.isEmpty) {
      return '$status\n下次点「$displayName」，再发来要处理的内容。';
    }
    return '$status\n下次可以说「$example」';
  }

  String get editableExample {
    final example = promptExample.trim();
    final technical = RegExp(
      r'[{}\[\]`]|[a-zA-Z]+_[a-zA-Z]+|[a-zA-Z]+\s*[:=]|JSON|参数|字段|https?://|<[^>]+>',
      caseSensitive: false,
    );
    return example.length > 85 || technical.hasMatch(example) ? '' : example;
  }

  String get messageText => '$displayName$usage';

  List<Map<String, Object?>> visibleArtifacts(
    List<Map<String, Object?>> artifacts,
  ) => [
    for (final artifact in artifacts)
      if (!artifactIds.contains(artifact['id'])) artifact,
  ];

  Map<String, Object?> toMessageMetadata() => {
    'type': kind,
    'id': id,
    'name': displayName,
    'version_id': versionId,
    field: {
      'task_id': taskId,
      'id': id,
      'version_id': versionId,
      'display_name': displayName,
      'description': description,
      'prompt_example': promptExample,
      'artifact_ids': artifactIds.toList(growable: false),
      if (previousVersion != null) 'previous_version_id': previousVersion,
      'status': plugin
          ? 'plugin_enabled'
          : enabled
          ? 'enabled'
          : 'saved_disabled',
    },
  };
}

class CreatedSkillReply extends StatelessWidget {
  const CreatedSkillReply({
    required this.receipt,
    required this.onUse,
    super.key,
  });

  final CreatedSkillReceipt receipt;
  final VoidCallback onUse;

  @override
  Widget build(BuildContext context) => Text.rich(
    TextSpan(
      style: const TextStyle(
        color: Color(0xFF303134),
        fontSize: 16,
        height: 1.55,
      ),
      children: [
        WidgetSpan(
          alignment: PlaceholderAlignment.baseline,
          baseline: TextBaseline.alphabetic,
          child: InstalledCapabilityInlineLabel(
            selection: {
              'type': receipt.kind,
              'id': receipt.id,
              'display_name': receipt.displayName,
            },
            style: const TextStyle(fontSize: 16, height: 1.55),
            onTap: onUse,
          ),
        ),
        TextSpan(text: receipt.usage),
      ],
    ),
  );
}
