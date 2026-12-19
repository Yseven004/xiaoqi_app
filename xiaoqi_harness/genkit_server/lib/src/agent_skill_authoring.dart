import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:yaml/yaml.dart';

import 'capability_import_service.dart';
import 'capability_review.dart';
import 'skill_market.dart';
import 'package_dependencies.dart';
import 'store.dart';
import 'tool_execution.dart';

const _maxCapabilityBytes = 2 * 1024 * 1024;

/// Saves one private skill for an authenticated task. The existing workspace
/// operation supplies the identity and the model supplies exact file references.
final class AgentSkillAuthoring {
  AgentSkillAuthoring(this.store);

  final CloudStore store;

  Map<String, dynamic> save({
    required String tenantId,
    required String taskId,
    required String operationId,
    required String displayName,
    required String description,
    required String promptExample,
    required Map<String, String> files,
    String? targetId,
    String? versionId,
    int? expectedRevision,
    List<String>? examples,
    bool enabled = true,
  }) {
    _safeId(tenantId, '账号');
    _safeId(taskId, '任务 ID');
    _safeId(operationId, '保存操作 ID');
    if ((targetId == null) != (versionId == null)) {
      throw const FormatException('更新技能须同时提供原技能 ID 和当前版本 ID');
    }
    if (targetId != null) {
      _safeId(targetId, '原技能 ID');
      _safeId(versionId, '当前版本 ID');
    }
    examples = examples?.map((example) => example.trim()).toList();
    if (examples != null &&
        (examples.isEmpty ||
            examples.length > 3 ||
            examples.toSet().length != examples.length ||
            examples.any(
              (example) => example.isEmpty || example.length > 500,
            ))) {
      throw const FormatException('请提供 1 至 3 条不同的真实示例，每条不超过 500 个字符');
    }
    displayName = displayName.trim();
    description = description.trim();
    promptExample = promptExample.trim();
    if (displayName.isEmpty ||
        displayName.length > 128 ||
        description.isEmpty ||
        description.length > 280 ||
        promptExample.isEmpty ||
        promptExample.length > 500) {
      throw const FormatException('请提供简短的技能名称、用途和试用示例');
    }
    if (files.length > 128 || !files.containsKey('SKILL.md')) {
      throw const FormatException('技能须包含 SKILL.md，最多 128 个文件');
    }

    final paths = <String>{};
    for (final MapEntry(:key, :value) in files.entries) {
      if (!paths.add(key.toLowerCase()) ||
          (key != 'SKILL.md' &&
              (_skillFilePath(key) != key || !key.contains('/')))) {
        throw const FormatException('技能包文件路径重复或无效');
      }
      _safeId(value, '任务文件 ID');
    }

    final taskKey = 'task/$tenantId/$taskId';
    final task = store.get(taskKey);
    if (task == null) throw StateError('保存技能的原任务不存在');
    final binding = sha256
        .convert(
          utf8.encode(
            _canonical({
              'operation': operationId,
              'display_name': displayName,
              'description': description,
              'prompt_example': promptExample,
              if (targetId != null) 'target_id': targetId,
              if (versionId != null) 'version_id': versionId,
              if (examples != null) 'examples': examples,
              'files': files,
              'enabled': enabled,
            }),
          ),
        )
        .toString();
    final id =
        targetId ?? 'skill-agent-${ToolExecution.digest([tenantId, taskId])}';
    final savedVersionId = targetId == null
        ? 'agent-v1'
        : 'agent-${ToolExecution.digest([tenantId, taskId, operationId])}';
    final capabilityKey = 'cap/$tenantId/$id';
    final receipt = <String, dynamic>{
      'task_id': taskId,
      'id': id,
      'version_id': savedVersionId,
      if (versionId != null) 'previous_version_id': versionId,
      'display_name': displayName,
      'description': description,
      'prompt_example': promptExample,
      if (examples != null) 'examples': examples,
      'artifact_ids': files.values.toSet().toList(),
      'status': enabled ? 'enabled' : 'saved_disabled',
    };

    void recordReceipt() {
      for (var attempt = 0; attempt < 8; attempt++) {
        final current = store.get(taskKey);
        if (current == null) throw StateError('保存技能的原任务不存在');
        if (current.value['_created_skill_binding'] == binding &&
            current.value['created_skill'] is Map)
          return;
        if (current.value['created_skill'] != null) {
          throw StateError('这次任务已有一个技能保存结果');
        }
        try {
          store.put(taskKey, {
            ...current.value,
            '_created_skill_binding': binding,
            'created_skill': receipt,
          }, current.revision);
          return;
        } on RevisionConflict {
          continue;
        }
      }
      throw StateError('技能已写入个人列表，尚未确认聊天回执，请重试同一操作');
    }

    final existing = store.get(capabilityKey);
    final previous = existing?.value;
    if (_matchesReceipt(previous, tenantId, savedVersionId, binding)) {
      recordReceipt();
      return receiptForTask(tenantId, taskId)!;
    }
    final history = (previous?['versions'] as List? ?? const []).cast<Map>();
    if (targetId != null) {
      if (previous == null ||
          previous['id'] != targetId ||
          previous['origin'] != 'local' ||
          previous['kind'] != 'skill' ||
          previous['owner_tenant'] != tenantId ||
          previous['internal_mcp'] == true ||
          previous['deleted_at'] != null) {
        throw const FormatException('只能修改当前账号自己创建的技能');
      }
      if (previous['current_version_id'] != versionId ||
          (expectedRevision != null &&
              expectedRevision != existing!.revision)) {
        throw RevisionConflict(capabilityKey);
      }
      if (history.length >= 100) throw const FormatException('技能版本数量已达上限');
    }
    if ((targetId == null && existing != null) ||
        history.any((entry) => entry['id'] == savedVersionId)) {
      throw StateError('这次任务的技能保存结果已存在，不能用不同内容覆盖');
    }
    if (task.value['created_skill'] != null) {
      throw StateError('这次任务已有一个技能保存结果');
    }
    if (task.value['cancel_requested'] == true ||
        const {
          'cancelled',
          'paused',
          'pausing',
        }.contains(task.value['status'])) {
      throw StateError('原任务已暂停或取消，技能未保存');
    }

    final bytes = <String, List<int>>{};
    final artifacts = (task.value['artifacts'] as List? ?? const [])
        .whereType<Map>();
    var total = 0;
    for (final MapEntry(:key, :value) in files.entries) {
      final artifact = artifacts
          .where((item) => item['id'] == value)
          .firstOrNull;
      final objectKey = artifact?['object_key'];
      final size = artifact?['size'];
      final hash = artifact?['sha256'];
      if (objectKey is! String ||
          !objectKey.startsWith('tenants/$tenantId/tasks/$taskId/artifacts/') ||
          size is! int ||
          size < 0 ||
          hash is! String) {
        throw const FormatException('技能文件必须引用当前任务的实际文件');
      }
      total += size;
      if (total > _maxCapabilityBytes)
        throw const FormatException('技能包超过 2 MB');
      try {
        if (store.taskBlobFile(objectKey).lengthSync() != size) {
          throw StateError('技能引用文件体积已变化');
        }
        final payload = store.getObject(objectKey);
        if (payload.length != size ||
            sha256.convert(payload).toString() != hash) {
          throw StateError('技能引用文件未通过校验');
        }
        bytes[key] = payload;
      } on FileSystemException {
        throw StateError('技能引用文件已不可用');
      }
    }
    final content = utf8.decode(bytes['SKILL.md']!);
    for (final link in RegExp(
      r'\]\((?:\./)?((?:scripts|references|assets)/[A-Za-z0-9._/-]+)(?:#[^\s)]*)?\)',
    ).allMatches(content)) {
      if (!bytes.containsKey(link.group(1))) {
        throw FormatException('SKILL.md 引用了技能包里不存在的文件：${link.group(1)}');
      }
    }
    CapabilityReview.check(
      bytes,
      display: {
        'title': displayName,
        'description': description,
        'prompt_example': promptExample,
        if (examples != null) 'examples': examples,
      },
    );
    final compatibility = CapabilityImportService.inspectSkill(bytes, '');
    if (compatibility['status'] == 'unsupported') {
      final issues = (compatibility['issues'] as List).join('，');
      throw FormatException('技能包校验未通过：$issues');
    }
    final compatible = enabled && compatibility['status'] == 'supported';
    if (targetId != null) {
      if (!compatible) {
        throw const FormatException('新版还需配置或检查，已保留原版本');
      }
      final active = history.where((entry) => entry['id'] == versionId);
      if (active.length != 1) throw const FormatException('当前技能版本无效');
      _checkUpdate(tenantId, targetId, active.single, bytes);
    }
    final ready = compatible && previous?['enabled'] != false;
    if (!ready) {
      receipt['status'] = 'saved_disabled';
      receipt['warnings'] = compatibility['warnings'];
    }
    final now = DateTime.now().toUtc().toIso8601String();
    final oldDisplay = Map<String, dynamic>.from(
      previous?['presentation'] as Map? ?? const {},
    );
    final number =
        history.fold<int>(0, (max, version) {
          final n = _asInt(version['number']) ?? 0;
          return n > max ? n : max;
        }) +
        1;
    final normalized = normalizeAuthoredSkill(store, tenantId, {
      'id': id,
      'kind': 'skill',
      'name': displayName,
      'description': description,
      'created_at': previous?['created_at'] ?? now,
      'updated_at': now,
      'show_in_menu': previous?['show_in_menu'],
      'current_version_id': savedVersionId,
      'versions': [
        {
          'id': savedVersionId,
          'number': number,
          'parent_version_id': versionId,
          'content': content,
          'created_at': now,
          'files': {
            for (final MapEntry(:key, :value) in bytes.entries)
              if (key != 'SKILL.md') key: base64Encode(value),
          },
        },
      ],
      'presentation': {
        'icon_asset': 'file-text',
        ...oldDisplay,
        'title': displayName,
        'introduction': description,
        'examples': examples ?? [promptExample],
      }..remove('short_description'),
    });
    if (previous != null) {
      // Keep the full original artifact, including its ancillary files. Only
      // normalize the new version because the history has no inline content.
      final next = (normalized['versions'] as List).single as Map;
      normalized['versions'] = [
        for (final entry in history)
          if (entry['id'] == versionId)
            {
              ...entry,
              'tool_display': oldDisplay,
              'skill_name': previous['name'],
              'skill_description': previous['description'],
            }
          else
            entry,
        {
          ...next,
          'tool_display': normalized['presentation'],
          'skill_name': normalized['name'],
          'skill_description': normalized['description'],
        },
      ];
    }
    final creation = previous?['_agent_creation'] as Map?;
    try {
      store.put(capabilityKey, {
        ...?previous,
        ...normalized,
        'cloud_revision': (existing?.revision ?? 0) + 1,
        'enabled': ready,
        '_agent_creation': {
          ...?creation,
          if (targetId == null)
            'binding': binding
          else
            'updates': {
              ...?creation?['updates'] as Map?,
              savedVersionId: binding,
            },
        },
      }, existing?.revision);
    } on RevisionConflict {
      final installed = store.get(capabilityKey)?.value;
      if (!_matchesReceipt(installed, tenantId, savedVersionId, binding))
        rethrow;
    }
    recordReceipt();
    return receiptForTask(tenantId, taskId)!;
  }

  void _checkUpdate(
    String tenantId,
    String id,
    Map current,
    Map<String, List<int>> files,
  ) {
    final key = current['artifact_key'];
    final prefix = 'tenants/$tenantId/capabilities/$id/versions/';
    if (key != '$prefix${current['id']}-${current['content_hash']}.zip') {
      throw const FormatException('原技能归档与当前版本不匹配');
    }
    final old = store.getImmutable(key as String);
    if (!old.containsKey('SKILL.md') ||
        !files.keys.toSet().containsAll(old.keys)) {
      throw const FormatException('请提供包含原有资源的完整技能包');
    }
    // A prose update cannot add an execution surface or silently change
    // permissions. Keep the identity, executable resources and dependencies.
    String declarations(Map<String, List<int>> package) {
      final content = utf8.decode(package['SKILL.md']!);
      final header = _skillHeader.firstMatch(content);
      final fields = header == null ? null : loadYaml(header.group(1)!);
      if (fields is! Map) throw const FormatException('技能声明无效');
      return _canonical(
        Map<String, dynamic>.from(fields)..remove('description'),
      );
    }

    if (declarations(old) != declarations(files)) {
      throw const FormatException('修改技能时须保留原标识和权限声明');
    }
    for (final MapEntry(:key, :value) in files.entries) {
      final original = old[key];
      if (original != null &&
          sha256.convert(original) == sha256.convert(value)) {
        continue;
      }
      if (key == PackageDependencies.filename ||
          CapabilityReview.check({key: value}).isNotEmpty) {
        throw const FormatException('新版涉及脚本、依赖或额外访问，已保留原版本');
      }
    }
  }

  static bool _matchesReceipt(
    Map? installed,
    String tenantId,
    Object? versionId,
    String binding,
  ) {
    final creation = installed?['_agent_creation'] as Map?;
    final bound = versionId == 'agent-v1'
        ? (creation?['binding'])
        : (creation?['updates'] as Map?)?[versionId];
    return installed?['owner_tenant'] == tenantId &&
        installed?['kind'] == 'skill' &&
        bound == binding &&
        (installed?['versions'] as List?)?.whereType<Map>().any(
              (version) => version['id'] == versionId,
            ) ==
            true;
  }

  // Older clients ignore plugin_enabled. Bind the receipt to the successful
  // host operation and immutable version, never to model-supplied prose.
  Map<String, dynamic>? _pluginReceipt(
    String tenantId,
    String taskId,
    Map? task,
  ) {
    final records = (task?['scope_operations'] as Map? ?? const {}).values
        .whereType<Map>()
        .where(
          (op) => op['effect'] == 'capability' && op['status'] == 'succeeded',
        )
        .map((op) => op['result'])
        .whereType<Map>()
        .where(
          (r) =>
              r['kind'] == 'personal_plugin' &&
              {'created', 'updated'}.contains(r['status']),
        )
        .toList();
    if (records.length != 1) return null;
    final row = records.single;
    final cap = store.get('cap/$tenantId/${row['id']}')?.value;
    if (cap == null ||
        cap['owner_tenant'] != tenantId ||
        cap['origin'] != 'local' ||
        cap['kind'] != 'plugin' ||
        cap['internal_mcp'] != true ||
        cap['deleted_at'] != null ||
        cap['enabled'] != true ||
        cap['current_version_id'] != row['version_id'])
      return null;
    final name = cap['name'];
    return {
      'task_id': taskId,
      'id': cap['id'],
      'version_id': row['version_id'],
      if (row['previous_version_id'] != null)
        'previous_version_id': row['previous_version_id'],
      'display_name': name,
      'description': cap['description'],
      'prompt_example': '用$name处理下面的内容。',
      'artifact_ids': <String>[],
      'status': 'plugin_enabled',
    };
  }

  Map<String, dynamic>? receiptForTask(String tenantId, String taskId) {
    final task = store.get('task/$tenantId/$taskId')?.value;
    final receipt = task?['created_skill'];
    if (receipt == null) return _pluginReceipt(tenantId, taskId, task);
    final binding = task?['_created_skill_binding'];
    if (receipt is! Map || receipt['task_id'] != taskId || binding is! String) {
      return null;
    }
    final installed = store
        .get('cap/$tenantId/${_safeId(receipt['id'], '能力 ID')}')
        ?.value;
    if (!_matchesReceipt(installed, tenantId, receipt['version_id'], binding)) {
      return null;
    }
    final active =
        installed?['enabled'] != false && installed?['deleted_at'] == null;
    return {
      ...Map<String, dynamic>.from(receipt),
      if (receipt['status'] == 'enabled' && !active) 'status': 'saved_disabled',
    };
  }
}

final _skillHeader = RegExp(r'^---\s*\r?\n([\s\S]*?)\r?\n---(?:\r?\n|$)');

String _safeId(Object? value, String label) {
  final id = value?.toString() ?? '';
  if (!RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$').hasMatch(id)) {
    throw FormatException('$label无效');
  }
  return id;
}

int? _asInt(Object? value) =>
    value is num ? value.toInt() : int.tryParse(value?.toString() ?? '');

String _canonical(Object? value) {
  if (value is Map) {
    final keys = value.keys.map((key) => key.toString()).toList()..sort();
    return '{${keys.map((key) => '${jsonEncode(key)}:${_canonical(value[key])}').join(',')}}';
  }
  if (value is List) return '[${value.map(_canonical).join(',')}]';
  return jsonEncode(value);
}

String _skillFilePath(String path) {
  if (path == PackageDependencies.filename) return path;
  path = path.replaceAll('\\', '/');
  final parts = path.split('/');
  if (path.startsWith('/') ||
      parts.any((part) => part.isEmpty || part == '.' || part == '..') ||
      !RegExp(r'^[A-Za-z0-9._/-]{1,240}$').hasMatch(path) ||
      !const {'scripts', 'references', 'assets'}.contains(parts.first)) {
    throw const FormatException('技能资源路径无效');
  }
  return path;
}

Map<String, dynamic> normalizeAuthoredSkill(
  CloudStore store,
  String tenant,
  Map raw, {
  Map<String, Map<String, List<int>>>? stagedArtifacts,
}) {
  final id = _safeId(raw['id'], '能力 ID');
  final name = raw['name']?.toString().trim() ?? '';
  final description = raw['description']?.toString().trim() ?? '';
  if (name.isEmpty || name.length > 128 || description.length > 2048)
    throw const FormatException('技能名称或用途说明不符合长度限制');
  final versions = raw['versions'];
  if (versions is! List || versions.length > 100)
    throw const FormatException('技能版本列表无效');
  final presentation = normalizeSkillPresentation(raw['presentation']);
  final normalized = <Map<String, dynamic>>[];
  for (final rawVersion in versions) {
    if (rawVersion is! Map) throw const FormatException('技能版本格式无效');
    final versionId = _safeId(rawVersion['id'], '版本 ID');
    final content = rawVersion['content']?.toString() ?? '';
    final contentBytes = utf8.encode(content);
    if (contentBytes.length > _maxCapabilityBytes)
      throw const FormatException('技能版本超过 2 MB');
    final fm = _skillHeader.firstMatch(content);
    if (fm == null)
      throw const FormatException('SKILL.md 必须以 YAML frontmatter 开始');
    final header = loadYaml(fm.group(1)!);
    final skillName = header is Map && header['name'] is String
        ? header['name'] as String
        : null;
    var skillDescription = header is Map && header['description'] is String
        ? (header['description'] as String).trim()
        : null;
    if (skillDescription != null &&
        skillDescription.length >= 2 &&
        ((skillDescription.startsWith('"') && skillDescription.endsWith('"')) ||
            (skillDescription.startsWith("'") &&
                skillDescription.endsWith("'")))) {
      skillDescription = skillDescription
          .substring(1, skillDescription.length - 1)
          .trim();
    }
    if (skillName == null ||
        skillName.length > 64 ||
        !RegExp(r'^[a-z0-9]+(?:-[a-z0-9]+)*$').hasMatch(skillName))
      throw const FormatException('技能 name 必须是 1-64 位小写字母、数字或连字符');
    if (skillDescription == null ||
        skillDescription.isEmpty ||
        skillDescription.length > 1024)
      throw const FormatException('SKILL.md 必须包含有效 description');
    if (content.substring(fm.end).trim().isEmpty)
      throw const FormatException('SKILL.md 必须包含 Markdown 技能指令');
    final files = <String, List<int>>{'SKILL.md': contentBytes};
    final extra = rawVersion['files'];
    if (extra is Map) {
      for (final entry in extra.entries) {
        final path = CapabilityImportService.authoredSkillResourcePath(
          entry.key.toString().replaceAll('\\', '/'),
        );
        if (files.containsKey(path)) {
          throw const FormatException('技能包包含重复文件路径');
        }
        try {
          files[path] = base64Decode(entry.value.toString());
        } on Object {
          throw const FormatException('技能资源编码无效');
        }
      }
    } else if (extra != null) {
      throw const FormatException('技能资源格式无效');
    }
    if (files.values.fold<int>(0, (sum, file) => sum + file.length) >
        _maxCapabilityBytes)
      throw const FormatException('技能包超过 2 MB');
    final digestInput = files.length == 1
        ? utf8.encode(content)
        : utf8.encode(
            _canonical({
              for (final path in files.keys) path: base64Encode(files[path]!),
            }),
          );
    final digest = sha256.convert(digestInput).toString();
    final suppliedHash = rawVersion['content_hash']?.toString() ?? '';
    if (suppliedHash.isNotEmpty && suppliedHash != digest)
      throw const FormatException('技能版本校验值不匹配');
    final artifactKey =
        'tenants/$tenant/capabilities/$id/versions/$versionId-$digest.zip';
    final dependencies = PackageDependencies.snapshot(
      files[PackageDependencies.filename],
    );
    if (stagedArtifacts == null) {
      store.putImmutable(artifactKey, files);
    } else {
      stagedArtifacts[artifactKey] = files;
    }
    normalized.add({
      'id': versionId,
      'number': _asInt(rawVersion['number']) ?? normalized.length + 1,
      'content_hash': digest,
      'created_at': rawVersion['created_at']?.toString() ?? '',
      'parent_version_id': rawVersion['parent_version_id'],
      'artifact_key': artifactKey,
      ...dependencies,
    });
  }
  final currentVersionId = versions.isEmpty
      ? ''
      : _safeId(raw['current_version_id'], '当前版本 ID');
  if (versions.isNotEmpty &&
      !normalized.any((version) => version['id'] == currentVersionId))
    throw const FormatException('当前版本不在技能版本列表中');
  return {
    'schema_version': 1,
    'id': id,
    'kind': 'skill',
    'name': name,
    'description': description,
    'versions': normalized,
    'current_version_id': currentVersionId,
    'created_at': raw['created_at']?.toString() ?? '',
    'updated_at': raw['updated_at']?.toString() ?? '',
    'show_in_menu': raw['show_in_menu'] != false,
    'deleted_at': raw['deleted_at'],
    'origin': 'local',
    'owner_tenant': tenant,
    'presentation': presentation,
  };
}
