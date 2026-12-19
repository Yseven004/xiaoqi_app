import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import '../../../services/account_preferences.dart';
import '../../../services/account_storage.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'capability_models.dart';

String skillDraftFingerprint(CapabilityDraft draft) {
  Object? sorted(Object? value) {
    if (value is Map) {
      return {
        for (final key in value.keys.map((k) => k.toString()).toList()..sort())
          key: sorted(value[key]),
      };
    }
    if (value is List) return value.map(sorted).toList();
    return value;
  }

  final json = draft.toJson(includeLocalMetadata: false)
    ..remove('cloud_revision')
    ..remove('updated_at');
  // Match the server's presentation defaults before comparing content.
  final presentation = draft.presentation;
  json['presentation'] = {
    'image_layout': presentation['image_layout'] ?? 'horizontal',
    'title': presentation['title']?.toString().trim() ?? '',
    'introduction': presentation['introduction']?.toString() ?? '',
    'icon_asset': presentation['icon_asset'] ?? 'research',
    'icon_data': presentation['icon_data'] ?? '',
    for (final field in const [
      'short_description',
      'display_developer',
      'display_version',
      'display_source',
      'project_url',
      'project_label',
    ])
      if (presentation.containsKey(field))
        field: presentation[field]?.toString().trim() ?? '',
    if (presentation['examples'] case final List examples)
      'examples': examples
          .whereType<String>()
          .map((value) => value.trim())
          .toList(),
    'images': [
      for (final image
          in (presentation['images'] as List? ?? []).whereType<Map>())
        {
          'data': image['data'] ?? '',
          'caption': (image['caption']?.toString() ?? '').substring(
            0,
            (image['caption']?.toString() ?? '').length.clamp(0, 200),
          ),
        },
    ],
  };
  return sha256.convert(utf8.encode(jsonEncode(sorted(json)))).toString();
}

class CapabilityStore {
  CapabilityStore._();
  static final CapabilityStore instance = CapabilityStore._();

  static const _recordsKey = 'xiaoqi_capabilities_v1';
  static const _draftsKey = 'xiaoqi_capability_drafts_v1';
  static const _draftDeletionQueueKey = 'xiaoqi_capability_draft_deletions_v1';
  static const _deletedDraftIdsKey = 'xiaoqi_capability_deleted_draft_ids_v1';
  final Random _random = Random.secure();
  Future<void>? _storeWrites;
  Future<T> _writeStore<T>(Future<T> Function() action) async =>
      AccountStorage.runScoped(() => _queueWrite(action));

  Future<T> _queueWrite<T>(Future<T> Function() action) {
    final active = _storeWrites;
    final result = active == null
        ? Future<T>.sync(action)
        : active.then((_) => action());
    final tail = result.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    _storeWrites = tail;
    unawaited(
      tail.then((_) {
        if (identical(_storeWrites, tail)) _storeWrites = null;
      }),
    );
    return result;
  }

  // Cache of account-scoped, persisted skill drafts.
  final Map<String, CapabilityDraft> _skillPreviews = {};
  final _draftChanges = StreamController<void>.broadcast();
  Stream<void> get draftChanges => _draftChanges.stream;
  final _recordsChanges = StreamController<void>.broadcast();
  Stream<void> get recordsChanges => _recordsChanges.stream;

  // A browser login can outlive the Flutter process. Never persist its URL,
  // state, code or tokens. The server remains the authority on authorization.
  String _loginKey(String owner) =>
      'pi.mcp.login.v1.${sha256.convert(utf8.encode(owner.trim().toLowerCase()))}';

  // Servers predating has_connected clear the tool count on failure. Remember
  // only previously verified instances, never a grant, token or raw endpoint.
  Future<List<McpConnectionRecord>> legacyMcpConnections(
    String owner,
    List<Object?> items,
  ) => _writeStore(() async {
    final prefs = await SharedPreferences.getInstance();
    final key = 'pi.mcp.verified.v1.${sha256.convert(utf8.encode(owner))}';
    final previous = prefs.getStringList(key)?.toSet() ?? <String>{};
    final current = <String>{};
    final records = <McpConnectionRecord>[];
    for (final raw in items) {
      if (raw is! Map) throw const FormatException('MCP 连接器格式无效');
      final identity = jsonEncode([raw['id'], raw['created_at'], raw['url']]);
      final fingerprint = sha256.convert(utf8.encode(identity)).toString();
      final connection = McpConnectionRecord.fromJson(
        !raw.containsKey('has_connected') && previous.contains(fingerprint)
            ? {...raw, 'has_connected': true}
            : raw,
      );
      if (connection.hasConnected) current.add(fingerprint);
      records.add(connection);
    }
    if (previous.length != current.length || !previous.containsAll(current)) {
      await prefs.setStringList(key, current.toList());
    }
    return records;
  });

  Future<void> rememberMcpLogin(
    String owner,
    McpConnectionRecord connection, {
    int? revision,
    String? attemptId,
  }) => _writeStore(() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = await prefs.setString(
      _loginKey(owner),
      jsonEncode({
        'id': connection.id,
        'revision': revision ?? connection.revision,
        'oauth_attempt_id': ?attemptId,
        'started': DateTime.now().millisecondsSinceEpoch,
      }),
    );
    if (!saved) throw StateError('无法记录待授权的连接。');
  });

  Future<({String id, int? revision, String? attemptId})?> pendingMcpLogin(
    String owner,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    final key = _loginKey(owner);
    final raw = prefs.getString(key);
    if (raw == null) return null;
    try {
      final data = jsonDecode(raw);
      if (data case {'id': final String id, 'started': final int started}) {
        final elapsed = DateTime.now().millisecondsSinceEpoch - started;
        final attemptId = data['oauth_attempt_id'];
        if (elapsed >= 0 &&
            elapsed < const Duration(minutes: 10).inMilliseconds &&
            id.isNotEmpty &&
            (attemptId == null ||
                (attemptId is String && attemptId.trim().isNotEmpty)) &&
            (data['revision'] == null || data['revision'] is int)) {
          return (
            id: id,
            revision: data['revision'] as int?,
            attemptId: attemptId as String?,
          );
        }
      }
    } on FormatException {
      // Ignore a damaged local hint.
    }
    if (prefs.getString(key) == raw) await prefs.remove(key);
    return null;
  }

  Future<void> clearMcpLogin(String owner, String id, {String? attemptId}) =>
      _writeStore(() async {
        final login = await pendingMcpLogin(owner);
        if (login != null && login.id == id && login.attemptId == attemptId) {
          final prefs = await SharedPreferences.getInstance();
          await prefs.remove(_loginKey(owner));
        }
      });

  // Local labels and examples never enter a package, share link or publication.
  String _appearanceKey(String owner) =>
      'pi.market.appearance.v1.${sha256.convert(utf8.encode(owner.trim().toLowerCase()))}';

  String _toolMenuKey(String owner) =>
      'pi.tool-menu.overrides.v1.${sha256.convert(utf8.encode(owner))}';

  Future<Set<String>> menuOverrides(String owner) async {
    final prefs = await SharedPreferences.getInstance();
    final key = _toolMenuKey(owner);
    final saved = prefs.getStringList(key);
    if (saved != null) return saved.toSet();
    final legacy = prefs.getStringList(
      key.replaceFirst('.overrides.', '.hidden.'),
    );
    return defaultMenuTools.intersection(legacy?.toSet() ?? <String>{});
  }

  Future<void> cacheMenuOverrides(String owner, Set<String> overrides) =>
      _writeStore(() async {
        final prefs = await SharedPreferences.getInstance();
        final key = _toolMenuKey(owner);
        final saved = await prefs.setStringList(key, overrides.toList());
        if (!saved) throw StateError('未能保存工具显示设置');
      });

  static const _officialToolsKey = 'pi.official-tools.v1';

  Future<Map<String, bool>?> cachedOfficialTools() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_officialToolsKey);
    if (raw == null) return null;
    final saved = jsonDecode(raw);
    if (saved is! Map) return null;
    return {
      for (final id in officialToolDefaults.keys)
        if (saved[id] case final bool enabled) id: enabled,
    };
  }

  Future<void> cacheOfficialTools(Map<String, bool> values) =>
      _writeStore(() async {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(_officialToolsKey, jsonEncode(values));
      });

  Future<Map<String, Map<String, dynamic>>> marketAppearance(
    String? owner,
  ) async {
    if (owner == null || owner.isEmpty) return const {};
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_appearanceKey(owner));
    if (raw == null) return const {};
    try {
      final data = jsonDecode(raw);
      if (data is! Map) return const {};
      return {
        for (final key in data.keys.whereType<String>())
          if (data[key] case final Map value)
            key: Map<String, dynamic>.from(value),
      };
    } on FormatException {
      return const {};
    }
  }

  Future<void> saveMarketAppearance(
    String owner,
    String id,
    Map<String, dynamic> changes,
  ) => _writeStore(() async {
    if (owner.isEmpty) throw StateError('请先登录个人账号');
    final existing = {...await marketAppearance(owner)};
    if (changes.isEmpty) {
      existing.remove(id);
    } else {
      existing[id] = changes;
    }
    final prefs = await SharedPreferences.getInstance();
    if (!await prefs.setString(_appearanceKey(owner), jsonEncode(existing))) {
      throw StateError('本机未保存修改');
    }
  });

  Future<List<CapabilityRecord>> list({bool includeDeleted = false}) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_recordsKey);
    if (raw == null || raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      final records = decoded
          .map(CapabilityRecord.fromJson)
          .where((record) => includeDeleted || !record.isDeleted)
          .toList(growable: false);
      return records;
    } catch (_) {
      return const [];
    }
  }

  Future<List<CapabilityRecord>> listedCapabilities() async => (await list())
      .where((record) => !record.isRetired)
      .toList(growable: false);

  Future<List<CapabilityRecord>> visibleInMenu() async =>
      (await listedCapabilities())
          .where((record) => record.showInMenu)
          .toList(growable: false);

  Future<List<CapabilityRecord>> listForOwner(String email) async =>
      (await listedCapabilities())
          .where((record) => record.localOwnerEmail == email)
          .toList(growable: false);

  String _authoringKey(String? account) =>
      'xiaoqi_skill_authoring_${sha256.convert(utf8.encode(account ?? ""))}';

  Future<List<CapabilityDraft>> authoringDrafts(String? account) async {
    final prefs = await SharedPreferences.getInstance();
    final deleted = await deletedDraftIds();
    return _decodeDrafts(
      prefs.getString(_authoringKey(account)),
    ).values.where((draft) => !deleted.contains(draft.id)).toList();
  }

  Future<void> saveAuthoringDraft(CapabilityDraft draft) =>
      _writeStore(() => _saveAuthoringDraft(draft));

  Future<CapabilityDraft> applySyncedAuthoringDraft(
    CapabilityDraft sent,
    CapabilityDraft remote,
  ) => _writeStore(() async {
    if (sent.id != remote.id ||
        sent.kind != remote.kind ||
        sent.cloudOwnerEmail != remote.cloudOwnerEmail) {
      throw StateError('草稿同步身份不一致，已保留本机内容');
    }
    final prefs = await SharedPreferences.getInstance();
    final current = _decodeDrafts(
      prefs.getString(_authoringKey(sent.cloudOwnerEmail)),
    )[sent.id];
    if (current == null || current.cloudRevision > remote.cloudRevision) {
      return current ?? sent;
    }
    final currentHash = skillDraftFingerprint(current);
    final sentHash = skillDraftFingerprint(sent);
    final remoteHash = skillDraftFingerprint(remote);
    if (currentHash != sentHash &&
        remoteHash != sentHash &&
        remoteHash != currentHash) {
      final conflict = current.copyWith(syncIssue: DraftSyncIssue.conflict);
      await _saveAuthoringDraft(conflict);
      return conflict;
    }
    final merged = currentHash == sentHash
        ? remote.copyWith(
            creationMode: current.creationMode,
            importSource: current.importSource,
          )
        : current.copyWith(
            cloudRevision: remote.cloudRevision,
            lastSyncedHash: remote.lastSyncedHash,
          );
    final saved = merged.copyWith(syncIssue: DraftSyncIssue.none);
    await _saveAuthoringDraft(saved);
    return saved;
  });

  Future<void> markDraftSyncIssue(
    CapabilityDraft draft,
    DraftSyncIssue issue,
  ) => _writeStore(() async {
    final current = (await authoringDrafts(
      draft.cloudOwnerEmail,
    )).where((item) => item.id == draft.id).firstOrNull;
    if (current != null) {
      await _saveAuthoringDraft(current.copyWith(syncIssue: issue));
    }
  });

  Future<void> _saveAuthoringDraft(CapabilityDraft draft) async {
    final prefs = await SharedPreferences.getInstance();
    final key = _authoringKey(draft.cloudOwnerEmail);
    final drafts = _decodeDrafts(prefs.getString(key));
    if (drafts[draft.id] != null && drafts[draft.id]!.kind != draft.kind) {
      throw StateError('不能用其他类型覆盖此草稿，原内容已保留');
    }
    final current = drafts[draft.id];
    if (current != null && current.cloudRevision > draft.cloudRevision) {
      final unseenCloudChange =
          current.lastSyncedHash == skillDraftFingerprint(current) &&
          skillDraftFingerprint(draft) != skillDraftFingerprint(current) &&
          draft.lastSyncedHash != current.lastSyncedHash;
      draft = draft.copyWith(
        cloudRevision: current.cloudRevision,
        lastSyncedHash: unseenCloudChange
            ? draft.lastSyncedHash
            : current.lastSyncedHash,
        syncIssue: unseenCloudChange
            ? DraftSyncIssue.conflict
            : draft.syncIssue,
      );
    }
    drafts[draft.id] = draft;
    if (!await prefs.setString(
      key,
      jsonEncode(drafts.map((id, value) => MapEntry(id, value.toJson()))),
    )) {
      throw StateError('草稿保存失败，当前编辑内容仍保留');
    }
    _skillPreviews[draft.id] = draft;
    _draftChanges.add(null);
  }

  Future<List<CapabilityDraft>> skillPreviews({String? accountEmail}) async {
    for (final draft in await authoringDrafts(accountEmail)) {
      _skillPreviews[draft.id] = draft;
    }
    return _skillPreviews.values
        .where(
          (d) =>
              d.cloudOwnerEmail == accountEmail &&
              d.kind == CapabilityKind.skill,
        )
        .toList();
  }

  Future<List<CapabilityDraft>> legacyDrafts() async {
    final prefs = await SharedPreferences.getInstance();
    return _decodeDrafts(
      prefs.getString(_draftsKey),
    ).values.toList(growable: false);
  }

  String newDraftId() => _newId('draft');

  Future<CapabilityRecord?> find(String id) async {
    return (await list(
      includeDeleted: true,
    )).where((r) => r.id == id).singleOrNull;
  }

  Future<CapabilityRecord?> findForOwner(String id, String? ownerEmail) async {
    return (await list(
      includeDeleted: true,
    )).where((r) => r.id == id && r.localOwnerEmail == ownerEmail).firstOrNull;
  }

  Future<CapabilityDraft?> skillPreview(
    String id, {
    String? accountEmail,
  }) async {
    if (await isDraftDeleted(id)) return null;
    await skillPreviews(accountEmail: accountEmail);
    final draft = _skillPreviews[id];
    return draft?.cloudOwnerEmail == accountEmail &&
            draft?.kind == CapabilityKind.skill
        ? draft
        : null;
  }

  Future<void> stageSkillPreview(CapabilityDraft draft) async {
    if (await isDraftDeleted(draft.id)) return;
    await saveAuthoringDraft(draft);
  }

  void discardSkillPreview(String id) {
    final draft = _skillPreviews.remove(id);
    if (draft != null) unawaited(_removeAuthoringDraft(draft));
  }

  Future<void> _removeAuthoringDraft(CapabilityDraft draft) =>
      _writeStore(() async {
        final prefs = await SharedPreferences.getInstance();
        final key = _authoringKey(draft.cloudOwnerEmail);
        final drafts = _decodeDrafts(prefs.getString(key))..remove(draft.id);
        await prefs.setString(
          key,
          jsonEncode(drafts.map((id, value) => MapEntry(id, value.toJson()))),
        );
      });

  Future<void> deleteAuthoringDraft(CapabilityDraft draft) async {
    final owner = draft.cloudOwnerEmail;
    if (owner != null && owner.isNotEmpty) {
      await queueDraftDeletion(
        id: draft.id,
        cloudRevision: draft.cloudRevision,
        accountEmail: owner,
      );
    }
    await _removeAuthoringDraft(draft);
    await clearDraftMcpToken(draft);
    _skillPreviews.remove(draft.id);
    _draftChanges.add(null);
  }

  String _draftTokenKey(CapabilityDraft draft) =>
      'xiaoqi.draft-mcp.${sha256.convert(utf8.encode('${draft.cloudOwnerEmail ?? ""}/${draft.id}'))}';

  Future<String?> draftMcpToken(
    CapabilityDraft draft, {
    required String url,
  }) async {
    final raw = await const FlutterSecureStorage().read(
      key: _draftTokenKey(draft),
    );
    if (raw == null) return null;
    try {
      final value = jsonDecode(raw);
      return value is Map && value['url'] == url
          ? value['token']?.toString()
          : null;
    } on FormatException {
      return null;
    }
  }

  Future<void> saveDraftMcpToken(
    CapabilityDraft draft,
    String token, {
    required String url,
  }) => const FlutterSecureStorage().write(
    key: _draftTokenKey(draft),
    value: jsonEncode({'url': url, 'token': token}),
  );

  Future<void> clearDraftMcpToken(CapabilityDraft draft) =>
      const FlutterSecureStorage().delete(key: _draftTokenKey(draft));

  Future<void> _discardLegacyDraft(String id) async {
    final prefs = await SharedPreferences.getInstance();
    final drafts = _decodeDrafts(prefs.getString(_draftsKey))..remove(id);
    final saved = drafts.isEmpty
        ? await prefs.remove(_draftsKey)
        : await prefs.setString(
            _draftsKey,
            jsonEncode(
              drafts.map((key, value) => MapEntry(key, value.toJson())),
            ),
          );
    if (!saved) throw StateError('未保存内容清理失败，请重试');
  }

  void clearSkillPreviews() => _skillPreviews.clear();

  Future<void> retireLegacyDrafts({required String accountEmail}) async {
    for (final draft in await legacyDrafts()) {
      await queueDraftDeletion(
        id: draft.id,
        cloudRevision: draft.cloudRevision,
        accountEmail: draft.cloudOwnerEmail ?? accountEmail,
      );
    }
  }

  Future<Set<String>> deletedDraftIds() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_deletedDraftIdsKey);
    if (raw == null || raw.isEmpty) return <String>{};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return <String>{};
      return decoded.map((item) => item.toString()).toSet();
    } catch (_) {
      return <String>{};
    }
  }

  Future<bool> isDraftDeleted(String id) async =>
      (await deletedDraftIds()).contains(id);

  Future<List<Map<String, Object?>>> pendingDraftDeletions() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_draftDeletionQueueKey);
    if (raw == null || raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return decoded
          .whereType<Map>()
          .map((item) => Map<String, Object?>.from(item))
          .toList(growable: false);
    } catch (_) {
      return const [];
    }
  }

  Future<void> queueDraftDeletion({
    required String id,
    required int cloudRevision,
    required String accountEmail,
  }) => _writeStore(() async {
    final prefs = await SharedPreferences.getInstance();
    final email = accountEmail.trim().toLowerCase();
    final queue = (await pendingDraftDeletions())
        .where(
          (item) =>
              item['id']?.toString() != id ||
              item['account_email']?.toString() != email,
        )
        .toList();
    queue.add({
      'id': id,
      'account_email': email,
      'cloud_revision': cloudRevision,
    });
    if (!await prefs.setString(_draftDeletionQueueKey, jsonEncode(queue))) {
      throw StateError('旧草稿删除请求保存失败，请重试');
    }
    final deletedIds = await deletedDraftIds();
    deletedIds.add(id);
    if (!await prefs.setString(
      _deletedDraftIdsKey,
      jsonEncode(deletedIds.toList()),
    )) {
      throw StateError('旧草稿删除状态保存失败，请重试');
    }
    await _discardLegacyDraft(id);
  });

  Future<void> rememberRemoteDraftDeletion(String id, {String? accountEmail}) =>
      _writeStore(() async {
        final prefs = await SharedPreferences.getInstance();
        final deletedIds = await deletedDraftIds();
        deletedIds.add(id);
        await prefs.setString(
          _deletedDraftIdsKey,
          jsonEncode(deletedIds.toList()),
        );
        if (accountEmail != null) {
          final queue = (await pendingDraftDeletions())
              .where((item) => item['id']?.toString() != id)
              .toList();
          await prefs.setString(_draftDeletionQueueKey, jsonEncode(queue));
        }
        await _discardLegacyDraft(id);
      });

  Future<void> completeDraftDeletion(String id, String accountEmail) =>
      _writeStore(() async {
        final prefs = await SharedPreferences.getInstance();
        final email = accountEmail.trim().toLowerCase();
        final queue = (await pendingDraftDeletions())
            .where(
              (item) =>
                  item['id']?.toString() != id ||
                  item['account_email']?.toString() != email,
            )
            .toList();
        await prefs.setString(_draftDeletionQueueKey, jsonEncode(queue));
      });

  /// Applies the response for the uploaded version. A null response represents
  /// a conflict. Keep edits made while the upload was running.
  Future<void> applyCapabilitySyncResult(
    CapabilityRecord submitted, {
    CapabilityRecord? synced,
    CapabilitySyncFailure? failure,
  }) {
    if (synced != null &&
        (synced.id != submitted.id ||
            synced.cloudRevision <= submitted.cloudRevision)) {
      throw StateError('扩展同步结果与本机记录不一致');
    }
    return _update(submitted.id, submitted.localOwnerEmail, (current) {
      if (current.cloudRevision != submitted.cloudRevision ||
          (submitted.localOwnerEmail != null &&
              current.localOwnerEmail != submitted.localOwnerEmail)) {
        return current;
      }
      final edited =
          current.updatedAt != submitted.updatedAt ||
          current.currentVersionId != submitted.currentVersionId ||
          current.deletedAt != submitted.deletedAt;
      if (synced == null) {
        if (edited || current.syncState == CapabilitySyncState.synced) {
          return current;
        }
        return current.copyWith(
          syncState: failure == null
              ? CapabilitySyncState.conflict
              : CapabilitySyncState.failed,
          syncFailure: failure,
        );
      }
      if (edited) return current.copyWith(cloudRevision: synced.cloudRevision);
      return synced.copyWith(
        syncState: CapabilitySyncState.synced,
        localOwnerEmail: current.localOwnerEmail,
      );
    });
  }

  Future<void> applyRemote(CapabilityRecord record) => _writeStore(() async {
    final records = (await list(includeDeleted: true)).toList();
    var index = records.indexWhere(
      (item) =>
          item.id == record.id &&
          item.localOwnerEmail == record.localOwnerEmail,
    );
    if (index < 0 && record.localOwnerEmail == null) {
      // Legacy callers submitted a single cached record without owner metadata.
      final matches = records.indexed.where((p) => p.$2.id == record.id);
      if (matches.length > 1) throw StateError('请先确认扩展所属账号');
      index = matches.firstOrNull?.$1 ?? -1;
    }
    final previousOwner = index < 0 ? null : records[index].localOwnerEmail;
    if (index >= 0 && records[index].cloudRevision > record.cloudRevision) {
      return;
    }
    final normalized = record.copyWith(
      syncState: CapabilitySyncState.synced,
      localOwnerEmail: record.localOwnerEmail ?? previousOwner,
    );
    if (index < 0) {
      records.add(normalized);
    } else {
      records[index] = normalized;
    }
    await _saveRecords(records);
  });

  Future<void> mergeRefreshedRecords(
    List<CapabilityRecord> refreshed, {
    required String? ownerEmail,
  }) => _writeStore(() async {
    final records = {
      for (final record in await list(includeDeleted: true))
        (record.localOwnerEmail, record.id): record,
    };
    var changed = false;
    for (final remote in refreshed) {
      final key = (ownerEmail, remote.id);
      final local = records[key];
      if (local == null ||
          (local.syncState == CapabilitySyncState.synced &&
              remote.cloudRevision > local.cloudRevision)) {
        records[key] = remote.copyWith(
          syncState: CapabilitySyncState.synced,
          localOwnerEmail: ownerEmail,
        );
        changed = true;
      } else if (local.syncState == CapabilitySyncState.synced &&
          local.cloudRevision == remote.cloudRevision &&
          local.currentVersionId == remote.currentVersionId &&
          (local.packageRequirements.isNotEmpty ||
              remote.packageRequirements.isNotEmpty) &&
          jsonEncode(local.packageRequirements) !=
              jsonEncode(remote.packageRequirements)) {
        // A prerequisite may change without advancing the dependent installation.
        records[key] = local.copyWith(
          packageRequirements: remote.packageRequirements,
        );
        changed = true;
      }
    }
    if (changed) await _saveRecords(records.values);
  });

  Future<CapabilityRecord> commitDraft(
    CapabilityDraft draft, {
    String? existingId,
    bool? showInMenu,
    bool preserveSyncedVersion = false,
  }) => _writeStore(() async {
    final records = (await list(includeDeleted: true)).toList();
    final now = DateTime.now();
    final email = draft.cloudOwnerEmail?.trim().toLowerCase();
    final owner = (email?.isNotEmpty ?? false) ? email : null;
    final existingIndex = records.indexWhere(
      (record) =>
          record.id == (existingId ?? draft.id) &&
          record.localOwnerEmail == owner,
    );
    final previous = existingIndex < 0 ? null : records[existingIndex];
    if (existingId != null &&
        previous == null &&
        records.any((record) => record.id == existingId)) {
      throw StateError('请切换到扩展所属账号后保存');
    }
    if (previous?.isServerInstallation == true) {
      throw StateError('已安装的第三方扩展不能覆盖为作者作品');
    }
    final previousVersion = previous?.currentVersion;
    final packageHashInput = draft.kind == CapabilityKind.plugin
        ? utf8.encode(
            jsonEncode({
              for (final path in draft.files.keys.toList()..sort())
                path: draft.files[path],
            }),
          )
        : draft.files.isEmpty
        ? utf8.encode(draft.content)
        : utf8.encode(
            jsonEncode({
              for (final path in [...draft.files.keys, 'SKILL.md']..sort())
                path: path == 'SKILL.md'
                    ? base64.encode(utf8.encode(draft.content))
                    : draft.files[path],
            }),
          );
    final digest = sha256.convert(packageHashInput).toString();
    final version = CapabilityVersion(
      id: _newId('version'),
      number: (previous?.versions.length ?? 0) + 1,
      content: draft.content,
      contentHash: digest,
      createdAt: now,
      parentVersionId: previousVersion?.id,
      files: draft.files,
    );
    final unchanged = previousVersion?.contentHash == digest;
    final next = CapabilityRecord(
      id: previous?.id ?? draft.id,
      kind: draft.kind,
      name: draft.name.trim(),
      description: draft.description.trim(),
      versions: unchanged
          ? previous!.versions
          : [...?previous?.versions, version],
      currentVersionId: unchanged ? previousVersion!.id : version.id,
      createdAt: previous?.createdAt ?? now,
      updatedAt: now,
      showInMenu: showInMenu ?? previous?.showInMenu ?? true,
      syncState: CapabilitySyncState.pending,
      deletedAt: null,
      cloudRevision: previous?.cloudRevision ?? 0,
      enabled: previous?.enabled ?? true,
      presentation: draft.presentation,
      keywords: previous?.keywords,
      keywordsEdited: previous?.keywordsEdited ?? false,
      publicationId: previous?.publicationId,
      publishedRevision: previous?.publishedRevision ?? 0,
      localOwnerEmail: owner,
    );
    if (preserveSyncedVersion &&
        previous?.syncState == CapabilitySyncState.synced &&
        previous?.isDeleted == false) {
      return next;
    }
    final nextRecords = [...records];
    if (existingIndex < 0) {
      nextRecords.add(next);
    } else {
      nextRecords[existingIndex] = next;
    }
    await _saveRecords(nextRecords);
    return next;
  });

  Future<void> setMenuVisibility(
    String id,
    bool visible, {
    String? ownerEmail,
  }) async {
    await _update(
      id,
      ownerEmail,
      (record) => record.copyWith(
        showInMenu: visible,
        updatedAt: DateTime.now(),
        syncState: CapabilitySyncState.pending,
      ),
    );
  }

  Future<void> markDeleted(String id, {String? ownerEmail}) async {
    final now = DateTime.now();
    await _update(
      id,
      ownerEmail,
      (record) => record.copyWith(
        deletedAt: now,
        updatedAt: now,
        syncState: CapabilitySyncState.pending,
      ),
    );
  }

  Future<void> _update(
    String id,
    String? ownerEmail,
    CapabilityRecord Function(CapabilityRecord) transform,
  ) => _writeStore(() async {
    final records = (await list(includeDeleted: true)).toList();
    final index = records.indexWhere(
      (record) => record.id == id && record.localOwnerEmail == ownerEmail,
    );
    if (index < 0) return;
    final previous = records[index];
    final changed = transform(previous);
    if (identical(changed, previous)) return;
    records[index] = changed;
    await _saveRecords(records);
  });

  Future<void> _saveRecords(Iterable<CapabilityRecord> records) async {
    final prefs = await SharedPreferences.getInstance();
    final saved = await prefs.setString(
      _recordsKey,
      jsonEncode([
        for (final record in records) record.toJson(includeLocalMetadata: true),
      ]),
    );
    if (!saved) throw StateError('扩展记录保存失败，本机内容仍保留');
    _recordsChanges.add(null);
  }

  Map<String, CapabilityDraft> _decodeDrafts(String? raw) {
    if (raw == null || raw.isEmpty) return {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return {};
      return decoded.map(
        (key, value) =>
            MapEntry(key.toString(), CapabilityDraft.fromJson(value)),
      );
    } catch (_) {
      return {};
    }
  }

  String _newId(String prefix) {
    final stamp = DateTime.now().microsecondsSinceEpoch.toRadixString(36);
    final salt = _random.nextInt(1 << 32).toRadixString(36);
    return '$prefix-$stamp-$salt';
  }
}
