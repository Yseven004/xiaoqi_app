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
  });

  static const field = 'created_skill';
  static const savedStatus = '已加入我的技能。';

  final String taskId;
  final String id;
  final String versionId;
  final String displayName;
  final String description;
  final String promptExample;
  final Set<String> artifactIds;

  static CreatedSkillReceipt? fromPayload(Object? value, {String? taskId}) {
    if (value is! Map || value['status'] != 'enabled') return null;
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

  String get messageText => '$displayName$savedStatus\n$description';

  List<Map<String, Object?>> visibleArtifacts(
    List<Map<String, Object?>> artifacts,
  ) => [
    for (final artifact in artifacts)
      if (!artifactIds.contains(artifact['id'])) artifact,
  ];

  Map<String, Object?> toMessageMetadata() => {
    'type': 'skill',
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
      'status': 'enabled',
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
              'type': 'skill',
              'id': receipt.id,
              'display_name': receipt.displayName,
            },
            style: const TextStyle(fontSize: 16, height: 1.55),
            onTap: onUse,
          ),
        ),
        TextSpan(
          text: '${CreatedSkillReceipt.savedStatus}\n${receipt.description}',
        ),
      ],
    ),
  );
}
