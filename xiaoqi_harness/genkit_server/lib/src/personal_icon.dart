import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'artifact_context.dart';
import 'skill_market.dart';
import 'store.dart';
import 'tool_execution.dart';

/// The approval binds the exact bytes and the current installation revision.
/// Undo data stays outside synced/published capability records.
class PersonalIcon {
  PersonalIcon._(
    this.owner,
    this.id,
    this.revision,
    this.image,
    this.filename,
    this.undo,
  );
  final ToolExecution owner;
  final String id;
  final int revision;
  final String image;
  final String filename;
  final bool undo;
  String get fingerprint => ToolExecution.digest(image);

  static PersonalIcon prepare(
    ToolExecution owner,
    StoredDocument record,
    List<Map<String, dynamic>> recent, {
    required bool undo,
    String? artifactId,
  }) {
    owner.check('read');
    final cap = record.value;
    final tenant = owner.tenantId;
    final id = cap['id'] as String;
    if (cap['origin'] != 'local' ||
        cap['owner_tenant'] != tenant ||
        cap['deleted_at'] != null ||
        !{'skill', 'plugin'}.contains(cap['kind'])) {
      throw const FormatException('只能更改你自己创建的技能或插件图标。');
    }
    if (undo) {
      final old = owner.store.get('icon-undo/$tenant/$id')?.value;
      if (old == null ||
          old['revision'] != record.revision ||
          old['version'] != cap['current_version_id'] ||
          old['applied'] !=
              ToolExecution.digest(
                (cap['presentation'] as Map?)?['icon_data'],
              )) {
        throw const FormatException('没有可撤销的图标更换，或条目已再次修改。');
      }
      return PersonalIcon._(
        owner,
        id,
        record.revision,
        old['image'] as String,
        '上一个图标',
        true,
      );
    }
    if (artifactId == null || artifactId.isEmpty)
      throw const FormatException('请先选定一张原图。');
    final task = owner.store.get(owner.key)!.value;
    final files = validateArtifactReferences(
      owner.store,
      tenant,
      [
        if (!artifactId.contains('/'))
          {'id': '${owner.taskId}/$artifactId'}
        else
          ...recent.where((f) => f['id'] == artifactId),
      ],
      annotationAccount: task['annotation_account'] ?? task['_request_account'],
      deviceId: task['device_id'],
    );
    if (files.length != 1 ||
        files.single['role'] == 'source' ||
        files.single['kind'] == 'source') {
      throw const FormatException('请核对当前对话中选定的图标原件。');
    }
    final f = files.single;
    final name = f['name'].toString();
    final mime = name.toLowerCase().endsWith('.svg')
        ? 'image/svg+xml'
        : f['media_type'];
    if (!{
          'image/svg+xml',
          'image/png',
          'image/jpeg',
          'image/webp',
        }.contains(mime) ||
        (f['size'] as num? ?? 0) > 128 * 1024) {
      throw const FormatException('请选一张不超过 128 KB 的独立图标，不能直接使用对比页。');
    }
    final bytes = owner.store.getObject(f['object_key']);
    if (sha256.convert(bytes).toString() != f['sha256']) {
      throw const FormatException('这张图已变化，请重新选择。');
    }
    final data = 'data:$mime;base64,${base64Encode(bytes)}';
    normalizeSkillPresentation({'icon_data': data}, allowIncompleteDraft: true);
    return PersonalIcon._(owner, id, record.revision, data, name, false);
  }

  void save() {
    final store = owner.store;
    final key = 'cap/${owner.tenantId}/$id';
    final history = 'icon-undo/${owner.tenantId}/$id';
    store.writeTransaction(() {
      owner.check('capability');
      final doc = store.get(key);
      if (doc == null || doc.revision != revision) throw RevisionConflict(id);
      final old = doc.value['presentation'] as Map? ?? const {};
      final previous = old['icon_data'] ?? '';
      if (image == previous) return;
      final saved = store.put(key, {
        ...doc.value,
        'presentation': {...old, 'icon_data': image},
        'cloud_revision': revision + 1,
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      }, revision);
      final prior = store.get(history);
      if (undo) {
        if (prior == null || prior.value['revision'] != revision)
          throw RevisionConflict(id);
        store.delete(history, expectedRevision: prior.revision);
      } else {
        store.put(history, {
          'revision': saved.revision,
          'version': doc.value['current_version_id'],
          'applied': fingerprint,
          'image': previous,
        }, prior?.revision);
      }
      if (store.get(key)?.value['presentation']?['icon_data'] != image) {
        throw StateError('无法核对图标，已保留原图。');
      }
    });
  }
}
