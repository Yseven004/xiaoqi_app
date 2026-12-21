import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../features/capabilities/data/capability_cloud_sync.dart';
import '../features/capabilities/data/capability_models.dart'
    show noteEditorId, selectedTools, isInstalledSelection;
import '../features/capabilities/data/capability_store.dart';
import '../models/learning_note_delta.dart';
import 'database_service.dart';

/// Handle only the current task's authorized device-write receipts.
abstract final class LearningNotesService {
  static String _scope(String owner) =>
      sha256.convert(utf8.encode(owner)).toString();

  static Future<bool> selected(Map<String, Object?>? capability) async {
    if (capability == null) return false;
    final refs = selectedTools(capability).where(isInstalledSelection);
    final owner = await CapabilityCloudSync.instance.capabilityOwnerEmail;
    if (owner == null) return false;
    for (final item in refs) {
      final id = item['id'];
      if (id is! String) continue;
      final record = await CapabilityStore.instance.findForOwner(id, owner);
      if (record == null ||
          record.isRetired ||
          !record.enabled ||
          record.isDeleted ||
          record.origin != 'market') {
        continue;
      }
      final versionId = item['version_id'] ?? record.currentVersionId;
      final version = record.versions
          .where((v) => v.id == versionId)
          .firstOrNull;
      if (version == null) continue;
      final release =
          version.capabilityRelease ??
          (versionId == record.currentVersionId
              ? record.source['capability_release']
              : null);
      final curatedId = record.source['curated_capability_id'];
      if (curatedId is String &&
          curatedId.isNotEmpty &&
          release is Map &&
          release['id'] == curatedId &&
          release['capabilities'] is List &&
          (release['capabilities'] as List).contains('learning_notes.append')) {
        return true;
      }
    }
    return false;
  }

  static Future<List<Map<String, dynamic>>> topics(String owner) =>
      DatabaseService().learningNoteTopics(_scope(owner));

  static Future<({bool saved, String? error})?> accept(
    Object? raw, {
    required Map<String, Object?>? capability,
    required String conversationId,
    required String messageId,
    required String owner,
    required bool Function() isCurrent,
  }) async {
    if (raw is! List || raw.isEmpty || !isCurrent()) return null;
    try {
      final cloud = CapabilityCloudSync.instance;
      if (owner != await cloud.capabilityOwnerEmail ||
          !await selected(capability) ||
          !cloud.toolAvailable(noteEditorId) ||
          !isCurrent()) {
        return null;
      }
      if (raw.length > 3) throw const FormatException('笔记主题数量无效');
      final updates = <Map<String, dynamic>>[];
      final receipts = <String>{};
      for (final item in raw) {
        if (item is! Map ||
            item['conversation_id'] != conversationId ||
            item['message_id'] != messageId ||
            item['source_text'] is! String) {
          throw const FormatException('笔记来源不匹配，原笔记已保留');
        }
        final value = Map<String, dynamic>.from(item);
        receipts.add(LearningNoteDelta.fromJson(value).receiptId);
        updates.add(value);
      }
      final scope = _scope(owner);
      final database = DatabaseService();
      await database.enqueueLearningNotes(scope, updates);
      final saved = await database.applyLearningNotes(
        scope,
        enabledConversations: {conversationId},
        receiptIds: receipts,
        shouldContinue: () => isCurrent() && cloud.toolAvailable(noteEditorId),
      );
      if (!isCurrent()) return null;
      final error = await database.learningNoteError(scope, receipts);
      if (!isCurrent()) return null;
      if (error != null) return (saved: false, error: error);
      return saved.isEmpty ? null : (saved: true, error: null);
    } on Object {
      return (saved: false, error: '本次笔记未保存，原聊天和笔记已保留');
    }
  }
}
