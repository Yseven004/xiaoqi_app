import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:genkit/experimental.dart'
    show SessionSnapshot, SessionStore, SnapshotMutator, generateUuidV4;
import 'package:genkit/genkit.dart'
    show GenkitException, Message, Role, StatusCode;
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'companion_annotation_repository.dart';
import 'progressive_book_service.dart';

class StoredDocument {
  const StoredDocument(this.value, this.revision);

  final Map<String, dynamic> value;
  final int revision;
}

class RevisionConflict implements Exception {
  const RevisionConflict(this.key);
  final String key;
}

/// SQLite document and private file storage compatible with the existing
/// single-server `xiaoqi.sqlite3` volume.
class CloudStore {
  CloudStore({String? root})
    : root = Directory(
        root ??
            Platform.environment['XIAOQI_DATA_DIR'] ??
            p.join(Directory.current.path, '.xiaoqi-data'),
      ) {
    this.root.createSync(recursive: true);
    objects = Directory(p.join(this.root.path, 'objects'))
      ..createSync(recursive: true);
    database = File(p.join(this.root.path, 'xiaoqi.sqlite3'));
    _db = sqlite3.open(database.path);
    _db.execute('PRAGMA journal_mode=WAL');
    _db.execute('PRAGMA synchronous=FULL');
    _db.execute('PRAGMA busy_timeout=15000');
    _db.execute('PRAGMA secure_delete=ON');
    _db.execute(
      'CREATE TABLE IF NOT EXISTS documents ('
      'key TEXT PRIMARY KEY, document TEXT NOT NULL, revision INTEGER NOT NULL)',
    );
    _db.execute(
      'CREATE TABLE IF NOT EXISTS objects ('
      'key TEXT PRIMARY KEY, updated_at INTEGER NOT NULL)',
    );
  }

  final Directory root;
  late final Directory objects;
  late final File database;
  late final Database _db;
  bool _writingTransaction = false;
  late final companionAnnotations = CompanionAnnotationRepository(_db);
  late final progressiveBooks = ProgressiveBookService(this, _db);

  StoredDocument? get(String key) {
    final rows = _db.select(
      'SELECT document, revision FROM documents WHERE key=?',
      [key],
    );
    if (rows.isEmpty) return null;
    return StoredDocument(
      (jsonDecode(rows.first['document'] as String) as Map)
          .cast<String, dynamic>(),
      rows.first['revision'] as int,
    );
  }

  List<(String, StoredDocument)> list(
    String prefix, {
    int limit = 200,
    String? afterKey,
  }) {
    if (limit < 1) return const [];
    final comparison = afterKey == null ? 'key>=?' : 'key>?';
    final start = afterKey ?? prefix;
    final rows = _db.select(
      'SELECT key, document, revision FROM documents '
      'WHERE $comparison AND key<? ORDER BY key LIMIT ?',
      [start, '$prefix\uffff', limit],
    );
    return [
      for (final row in rows)
        (
          row['key'] as String,
          StoredDocument(
            (jsonDecode(row['document'] as String) as Map)
                .cast<String, dynamic>(),
            row['revision'] as int,
          ),
        ),
    ];
  }

  /// Return the search fields only. Installations can have large icons and
  /// many immutable versions, which do not belong in the discovery index.
  Iterable<(String, List<String>)> enabledCapabilityHints(String tenant) sync* {
    final prefix = 'cap/$tenant/';
    String? cursor;
    while (true) {
      final rows = _db.select(
        r"""
        SELECT key, json_extract(document,'$.name') AS name,
               json_extract(document,'$.presentation.title') AS title,
               CASE WHEN json_type(document,'$.keywords')='array'
                  THEN json_extract(document,'$.keywords') END AS keywords
        FROM documents WHERE key>? AND key<?
          AND json_extract(document,'$.deleted_at') IS NULL
          AND json_type(document,'$.enabled') IS NOT 'false'
          AND json_extract(document,'$.kind') IN ('skill','plugin')
        ORDER BY key LIMIT 128
      """,
        [cursor ?? prefix, '$prefix\uffff'],
      );
      for (final row in rows) {
        cursor = row['key'] as String;
        final keywords = row['keywords'];
        yield (
          cursor,
          <String>[
            if (row['name'] case String name) name,
            if (row['title'] case String title) title,
            if (keywords is String)
              ...(jsonDecode(keywords) as List).whereType<String>(),
          ],
        );
      }
      if (rows.length < 128) break;
    }
  }

  /// Include disabled and removed entries for duplicate protection. Never
  /// deserialize the program, full version history or icon merely to search.
  Iterable<(String, StoredDocument)> personalToolHints(String tenant) sync* {
    for (final prefix in ['private-tool/$tenant/', 'cap/$tenant/']) {
      String? after;
      while (true) {
        final rows = _db.select(
          r"""
          SELECT key, revision, json_object(
            'id',json_extract(document,'$.id'),
            'name',json_extract(document,'$.name'),
            'description',json_extract(document,'$.description'),
            'current_version_id',json_extract(document,'$.current_version_id'),
            'temporary',json_extract(document,'$.temporary'),
            'expires_at',json_extract(document,'$.expires_at'),
            'program_hash',json_extract(document,'$.program_hash'),
            'enabled',json_extract(document,'$.enabled'),
            'deleted_at',json_extract(document,'$.deleted_at'),
            'tool_descriptor',json_extract(document,'$.tool_descriptor')
          ) AS hint
          FROM documents WHERE key>? AND key<?
            AND (json_type(document,'$.temporary')='true'
                 OR json_type(document,'$.internal_mcp')='true')
          ORDER BY key LIMIT 128
        """,
          [after ?? prefix, '$prefix\uffff'],
        );
        for (final row in rows) {
          after = row['key'] as String;
          final hint =
              jsonDecode(row['hint'] as String) as Map<String, dynamic>;
          hint['enabled'] = hint['enabled'] != 0;
          hint['temporary'] = hint['temporary'] == 1;
          yield (after, StoredDocument(hint, row['revision'] as int));
        }
        if (rows.length < 128) break;
      }
    }
  }

  Iterable<String> get interruptedAgentTasks sync* {
    for (final row in _db.select(r"""
      SELECT key FROM documents WHERE key >= 'task/' AND key < 'task0'
       AND json_extract(document,'$._recovery_device') IS NOT NULL
       AND json_extract(document,'$.status') IN ('running','pausing')
      UNION SELECT substr(key,length('agent-replay/')+1)
        FROM documents WHERE key >= 'agent-replay/task/' AND key < 'agent-replay/task0'
    """)) {
      yield row['key'] as String;
    }
  }

  /// Select the metadata projection in SQLite so private task content is never
  /// copied into the account dashboard or its response.
  Iterable<Map<String, dynamic>> agentUsageRecords(
    String tenant,
    String? account,
    String? deviceId,
  ) sync* {
    final prefix = 'task/$tenant/';
    final rows = _db.select(
      r"""
      SELECT json_extract(document,'$.observability') AS metrics,
             json_extract(document,'$.status') AS status
        FROM documents WHERE key>=? AND key<?
         AND json_extract(document,'$.tenant_id')=?
         AND json_type(document,'$.observability')='object'
         AND (json_extract(document,'$.annotation_account') IS NULL OR json_extract(document,'$.annotation_account')=?)
         AND (json_extract(document,'$._request_account')=? OR
              (json_extract(document,'$._request_account') IS NULL AND json_extract(document,'$.device_id')=?))
    """,
      [prefix, '$prefix\uffff', tenant, account, account, deviceId],
    );
    for (final row in rows) {
      yield {
        ...jsonDecode(row['metrics'] as String) as Map<String, dynamic>,
        'status': row['status'],
      };
    }
  }

  /// Account-bound, metadata-only projection. Never read messages, tool inputs
  /// or attachment bodies to paginate usage. Anonymous legacy rows require
  /// the same device, even when the caller is an owner.
  Iterable<Map<String, dynamic>> diagnosticRecords(
    String tenant,
    String? account,
    String? device,
  ) sync* {
    final prefix = 'task/$tenant/';
    final rows = _db.select(
      r"""
      SELECT key, json_extract(document,'$.observability') AS metrics,
        json_extract(document,'$.status') AS status,
        json_extract(document,'$._usage_index') AS idx,
        json_extract(document,'$.created_at') AS created,
        json_extract(document,'$.task_id') AS id,
        json_extract(document,'$.agent_session_id') AS session,
        json_extract(document,'$.partial_reason') AS partial,
        json_extract(document,'$.remote_agent_turn') AS agent
      FROM documents WHERE key>=? AND key<?
        AND json_extract(document,'$.tenant_id')=?
        AND (json_extract(document,'$.annotation_account') IS NULL OR json_extract(document,'$.annotation_account')=?)
        AND (json_extract(document,'$._request_account')=? OR
             (json_extract(document,'$._request_account') IS NULL AND json_extract(document,'$.device_id')=?))
    """,
      [prefix, '$prefix\uffff', tenant, account, account, device],
    );
    for (final r in rows) {
      if (r['id'] is! String || r['key'] != '$prefix${r['id']}') continue;
      final metrics = r['metrics'] is String
          ? jsonDecode(r['metrics'] as String)
          : null;
      yield {
        if (metrics is Map) ...Map<String, dynamic>.from(metrics),
        'task_id': r['id'],
        'session_id': r['session'],
        'status': r['status'],
        if (r['idx'] != null) 'idx': jsonDecode(r['idx'] as String),
        if (r['created'] is num)
          'created_ms': (r['created'] as num).toInt() * 1000,
        if (r['partial'] != null) 'partial': r['partial'],
        'category': r['agent'] == 1 ? '对话任务' : '任务执行',
      };
    }
  }

  StoredDocument put(
    String key,
    Map<String, dynamic> value,
    int? expectedRevision,
  ) {
    try {
      return writeTransaction(() {
        final encoded = jsonEncode(value);
        if (expectedRevision == null) {
          _db.execute(
            'INSERT INTO documents(key, document, revision) VALUES(?, ?, 1)',
            [key, encoded],
          );
          return StoredDocument(value, 1);
        }
        final revision = expectedRevision + 1;
        _db.execute(
          'UPDATE documents SET document=?, revision=? WHERE key=? AND revision=?',
          [encoded, revision, key, expectedRevision],
        );
        if (_db.updatedRows != 1) throw RevisionConflict(key);
        return StoredDocument(value, revision);
      });
    } on SqliteException {
      throw RevisionConflict(key);
    }
  }

  /// Groups synchronous document reads and writes into one SQLite commit.
  T writeTransaction<T>(T Function() action) {
    if (_writingTransaction) return action();
    _db.execute('BEGIN IMMEDIATE');
    _writingTransaction = true;
    try {
      final result = action();
      _db.execute('COMMIT');
      return result;
    } catch (_) {
      try {
        _db.execute('ROLLBACK');
      } on SqliteException {
        // SQLite may already have rolled the transaction back.
      }
      rethrow;
    } finally {
      _writingTransaction = false;
    }
  }

  bool delete(String key, {int? expectedRevision}) {
    if (expectedRevision == null) {
      _db.execute('DELETE FROM documents WHERE key=?', [key]);
    } else {
      _db.execute('DELETE FROM documents WHERE key=? AND revision=?', [
        key,
        expectedRevision,
      ]);
    }
    return _db.updatedRows == 1;
  }

  void putImmutable(String key, Map<String, List<int>> files) {
    final archive = Archive();
    for (final entry in files.entries) {
      _safeKey(entry.key);
      archive.addFile(ArchiveFile(entry.key, entry.value.length, entry.value));
    }
    final bytes = ZipEncoder().encode(archive);
    _writeObject(key, bytes, immutable: true);
  }

  Map<String, List<int>> getImmutable(
    String key, {
    bool Function(String path)? select,
    bool Function(String path, int size)? includeFile,
  }) {
    final archive = ZipDecoder().decodeBytes(getObject(key));
    return {
      for (final file in archive.files)
        if (file.isFile && (select?.call(file.name) ?? true) &&
            (includeFile?.call(file.name, file.size) ?? true))
          _safeKey(file.name): List<int>.from(file.content as List<int>),
    };
  }

  void putTaskBlob(String key, List<int> bytes) =>
      _writeObject(key, bytes, immutable: false);

  Future<void> putTaskBlobFile(String key, File source) async {
    final destination = _objectFile(key);
    destination.parent.createSync(recursive: true);
    final temporary = File(
      p.join(
        destination.parent.path,
        '.tmp-${DateTime.now().microsecondsSinceEpoch}',
      ),
    );
    try {
      await source.copy(temporary.path);
      if (destination.existsSync()) await destination.delete();
      await temporary.rename(destination.path);
      _db.execute(
        'INSERT INTO objects(key, updated_at) VALUES(?, unixepoch()) '
        'ON CONFLICT(key) DO UPDATE SET updated_at=excluded.updated_at',
        [key],
      );
    } finally {
      temporary.deleteSyncSafe();
    }
  }

  File taskBlobFile(String key) => _objectFile(key);

  void deleteTaskBlob(String key) {
    _objectFile(key).deleteSyncSafe();
    _db.execute('DELETE FROM objects WHERE key=?', [key]);
  }

  List<int> getObject(String key) => _objectFile(key).readAsBytesSync();
  Stream<List<int>> readObjectChunks(String key) => _objectFile(key).openRead();

  void deleteImmutable(String key) {
    _objectFile(key).deleteSyncSafe();
    _db.execute('DELETE FROM objects WHERE key=?', [key]);
  }

  void deleteObjectsPrefix(String prefix) {
    final rows = _db.select('SELECT key FROM objects WHERE key>=? AND key<?', [
      prefix,
      '$prefix\uffff',
    ]);
    for (final row in rows) _objectFile(row['key'] as String).deleteSyncSafe();
    _db.execute('DELETE FROM objects WHERE key>=? AND key<?', [
      prefix,
      '$prefix\uffff',
    ]);
  }

  Map<String, int> summary() => {
    'documents':
        _db.select('SELECT COUNT(*) AS count FROM documents').first['count']
            as int,
    'objects':
        _db.select('SELECT COUNT(*) AS count FROM objects').first['count']
            as int,
    'object_files': objects
        .listSync(recursive: true, followLinks: false)
        .whereType<File>()
        .where((file) => !p.basename(file.path).startsWith('.tmp-'))
        .length,
  };

  bool checkpointWal() {
    final result = _db.select('PRAGMA wal_checkpoint(TRUNCATE)').first;
    return (result['busy'] as int? ?? 0) == 0;
  }

  void removeOrphanedTempFiles() {
    for (final entity in objects.listSync(
      recursive: true,
      followLinks: false,
    )) {
      if (entity is File && p.basename(entity.path).startsWith('.tmp-')) {
        entity.deleteSyncSafe();
      }
    }
  }

  void close() => _db.close();

  void _writeObject(String key, List<int> bytes, {required bool immutable}) {
    final destination = _objectFile(key);
    destination.parent.createSync(recursive: true);
    _db.execute(
      'INSERT INTO objects(key, updated_at) VALUES(?, unixepoch()) '
      'ON CONFLICT(key) DO UPDATE SET updated_at=excluded.updated_at',
      [key],
    );
    if (immutable && destination.existsSync()) return;
    final temporary = File(
      p.join(
        destination.parent.path,
        '.tmp-${DateTime.now().microsecondsSinceEpoch}',
      ),
    );
    try {
      temporary.writeAsBytesSync(bytes, flush: true);
      if (immutable && destination.existsSync()) return;
      if (destination.existsSync()) destination.deleteSync();
      temporary.renameSync(destination.path);
    } finally {
      temporary.deleteSyncSafe();
    }
  }

  File _objectFile(String key) =>
      File(p.joinAll([objects.path, ..._safeKey(key).split('/')]));

  static String _safeKey(String key) {
    final parts = key.split('/');
    if (key.isEmpty ||
        key.startsWith('/') ||
        key.contains('\\') ||
        parts.any(
          (part) =>
              part.isEmpty || part == '.' || part == '..' || part.contains(':'),
        )) {
      throw const FormatException('存储路径无效');
    }
    return key;
  }
}

/// Persists Genkit agent snapshots in the existing tenant-scoped SQLite store.
///
/// Every lookup requires the authenticated tenant in [context]. Snapshot ids
/// are indexed within that tenant, so a snapshot id from another account is
/// indistinguishable from a missing snapshot.
class CloudSessionStore implements SessionStore {
  CloudSessionStore(this._store);

  final CloudStore _store;

  void claimReadingSession(
    String tenant,
    String sessionId,
    String account,
    String book,
    String? sourceVersion,
    String workflow,
  ) {
    if (!_safeAgentId.hasMatch(sessionId)) {
      throw GenkitException('伴读会话不存在', status: StatusCode.notFound);
    }
    final key = 'genkit/reading-owner/$tenant/$sessionId';
    final existing = _store.get(key);
    if (existing == null) {
      if (annotationSessionOwner(tenant, sessionId) != null ||
          _store
              .list('genkit/session/$tenant/$sessionId/', limit: 1)
              .isNotEmpty) {
        throw GenkitException('伴读会话不存在', status: StatusCode.notFound);
      }
      _store.put(key, {
        'account': account,
        'book': book,
        'source_version': sourceVersion,
        'workflow': workflow,
      }, null);
    } else if (existing.value['account'] != account ||
        existing.value['book'] != book ||
        existing.value['source_version'] != sourceVersion ||
        existing.value['workflow'] != workflow) {
      throw GenkitException('伴读会话不属于这本书', status: StatusCode.notFound);
    }
  }

  bool readingSessionClaimed(String tenant, String sessionId) =>
      _store.get('genkit/reading-owner/$tenant/$sessionId') != null;

  bool ownsReadingSession(
    String tenant,
    String sessionId,
    String account,
    String book,
    String workflow,
  ) {
    final scope = _store.get('genkit/reading-owner/$tenant/$sessionId')?.value;
    return scope?['account'] == account &&
        scope?['book'] == book &&
        scope?['workflow'] == workflow;
  }

  String? annotationSessionOwner(String tenant, String sessionId) =>
      _store.get(_annotationOwnerKey(tenant, sessionId))?.value['account']
          as String?;

  void claimAnnotationSession(String tenant, String sessionId, String account) {
    final key = _annotationOwnerKey(tenant, sessionId);
    final existing = _store.get(key);
    if (existing == null) {
      _store.put(key, {'account': account}, null);
    } else if (existing.value['account'] != account) {
      throw StateError('会话不存在');
    }
  }

  bool _annotationSessionVisible(
    String tenant,
    String sessionId,
    Map<String, dynamic>? context,
  ) {
    final reading = _store
        .get('genkit/reading-owner/$tenant/$sessionId')
        ?.value;
    final isReading = context?['_reading_discussion'] == true;
    if (reading != null) {
      return isReading && reading['account'] == context?['_annotation_account'];
    }
    if (isReading) return false;
    final owner = annotationSessionOwner(tenant, sessionId);
    return owner == null || owner == context?['_annotation_account'];
  }

  // Older ordinary chats have no separate private-session claim. Consult the
  // server's authenticated task binding before exposing their history to a
  // client. Never infer an account from user-supplied message metadata.
  bool _visibleToCaller(
    String tenant,
    SessionSnapshot snapshot,
    Map<String, dynamic>? context,
  ) {
    if (context?['_authenticated_device_key'] == null) return true;
    final custom = snapshot.state?.custom;
    final replayedTask = custom is Map ? custom['task_id'] : null;
    for (final message
        in snapshot.state?.messages?.reversed ?? const <Message>[]) {
      if (message.role != Role.user) continue;
      final turn = message.metadata?['xiaoqi_agent_turn'];
      final id = turn is Map ? turn['task_id'] : null;
      if (id is! String || !_taskId.hasMatch(id)) continue;
      final task = _store.get('task/$tenant/$id')?.value;
      // A transport retry can return the same result in a fresh session.
      // The server sets custom.task_id without changing the original binding.
      if (task == null ||
          task['agent_session_id'] != snapshot.sessionId &&
              id != replayedTask) {
        continue;
      }
      final owner = task['_request_account'] ?? task['annotation_account'];
      if (owner != null && owner != context?['_annotation_account'])
        return false;
      if (owner == null &&
          task['device_id'] != null &&
          task['device_id'] != context?['device_id'])
        return false;
      return true;
    }
    return true;
  }

  @override
  Future<SessionSnapshot?> getSnapshot({
    String? snapshotId,
    String? sessionId,
    Map<String, dynamic>? context,
  }) async {
    final tenant = _tenant(context);
    final hasSnapshot = snapshotId != null && snapshotId.isNotEmpty;
    final hasSession = sessionId != null && sessionId.isNotEmpty;
    if (hasSnapshot == hasSession) {
      throw ArgumentError('Provide exactly one of snapshotId or sessionId.');
    }
    if (hasSnapshot) {
      final snapshot = _readSnapshot(tenant, snapshotId);
      final ownerSessionId = snapshot?.sessionId ?? snapshot?.state?.sessionId;
      if (ownerSessionId != null &&
          !_annotationSessionVisible(tenant, ownerSessionId, context))
        return null;
      if (snapshot != null && !_visibleToCaller(tenant, snapshot, context))
        return null;
      return snapshot;
    }

    if (!_annotationSessionVisible(tenant, sessionId!, context)) return null;
    final snapshots = _readSessionSnapshots(tenant, sessionId);
    if (snapshots.isEmpty) return null;
    final parentIds = snapshots.map((snapshot) => snapshot.parentId).toSet();
    final leaves = snapshots
        .where((snapshot) => !parentIds.contains(snapshot.snapshotId))
        .toList();
    if (leaves.isEmpty) {
      throw StateError('Agent session contains a cyclic snapshot history.');
    }
    // Genkit 1.0.2 inherits createdAt from the parent on each turn.
    // Only updatedAt distinguishes sibling branches in that case.
    int timestamp(SessionSnapshot s) =>
        (DateTime.tryParse(s.updatedAt ?? '') ?? DateTime.tryParse(s.createdAt))
            ?.microsecondsSinceEpoch ??
        0;
    final latest = leaves.reduce((a, b) => timestamp(a) > timestamp(b) ? a : b);
    if (!_visibleToCaller(tenant, latest, context)) {
      throw GenkitException('会话不存在', status: StatusCode.notFound);
    }
    return latest;
  }

  @override
  Future<String?> saveSnapshot(
    String? snapshotId,
    SnapshotMutator mutator, {
    Map<String, dynamic>? context,
  }) async {
    final tenant = _tenant(context);
    final requestedId = snapshotId?.trim();
    for (var attempt = 0; attempt < 10; attempt++) {
      final currentDocument = requestedId == null || requestedId.isEmpty
          ? null
          : _snapshotDocument(tenant, requestedId);
      final current = currentDocument == null
          ? null
          : SessionSnapshot.fromJson(currentDocument.value);
      final next = mutator(current);
      if (next == null) return null;

      final id = requestedId?.isNotEmpty == true
          ? requestedId!
          : (next.snapshotId.isNotEmpty ? next.snapshotId : _newSnapshotId());
      final ownerSessionId = next.sessionId ?? next.state?.sessionId;
      if (ownerSessionId == null || ownerSessionId.trim().isEmpty) {
        throw StateError('Genkit snapshot is missing its session id.');
      }
      if (!_annotationSessionVisible(tenant, ownerSessionId, context)) {
        throw StateError('会话不存在');
      }
      next
        ..snapshotId = id
        ..sessionId = ownerSessionId;

      final key = _sessionSnapshotKey(tenant, ownerSessionId, id);
      try {
        _writeSnapshotIndex(tenant, id, ownerSessionId);
        final stored = currentDocument ?? _store.get(key);
        _store.put(key, next.toJson(), stored?.revision);
        return id;
      } on RevisionConflict {
        if (attempt == 9) rethrow;
      }
    }
    throw StateError('Genkit snapshot update conflicted too many times.');
  }

  StoredDocument? _snapshotDocument(String tenant, String snapshotId) {
    if (!_safeAgentId.hasMatch(snapshotId)) return null;
    final index = _store.get(_snapshotIndexKey(tenant, snapshotId));
    final sessionId = index?.value['session_id']?.toString();
    if (sessionId == null || !_safeAgentId.hasMatch(sessionId)) return null;
    return _store.get(_sessionSnapshotKey(tenant, sessionId, snapshotId));
  }

  SessionSnapshot? _readSnapshot(String tenant, String snapshotId) {
    final document = _snapshotDocument(tenant, snapshotId);
    return document == null ? null : SessionSnapshot.fromJson(document.value);
  }

  /// Boot-time consistency check without exposing any session content.
  bool hasFinalTaskSnapshot(
    String tenant,
    String sessionId,
    String snapshotId,
  ) {
    final snapshot = _readSnapshot(tenant, snapshotId);
    return snapshot?.sessionId == sessionId &&
        snapshot?.state != null &&
        const {
          'completed',
          'aborted',
          'failed',
        }.contains(snapshot?.status?.value);
  }

  List<SessionSnapshot> _readSessionSnapshots(String tenant, String sessionId) {
    if (!_safeAgentId.hasMatch(sessionId)) return const [];
    final prefix = 'genkit/session/$tenant/$sessionId/';
    final snapshots = <SessionSnapshot>[];
    String? afterKey;
    while (true) {
      final page = _store.list(prefix, limit: 200, afterKey: afterKey);
      snapshots.addAll(
        page.map((entry) => SessionSnapshot.fromJson(entry.$2.value)),
      );
      if (page.length < 200) break;
      afterKey = page.last.$1;
    }
    return snapshots;
  }

  void _writeSnapshotIndex(String tenant, String snapshotId, String sessionId) {
    final key = _snapshotIndexKey(tenant, snapshotId);
    for (var attempt = 0; attempt < 10; attempt++) {
      final current = _store.get(key);
      if (current != null) {
        if (current.value['session_id'] == sessionId) return;
        throw StateError('Genkit snapshot id collision.');
      }
      try {
        _store.put(key, {'session_id': sessionId}, null);
        return;
      } on RevisionConflict {
        if (attempt == 9) rethrow;
      }
    }
  }

  static final _taskId = RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$');
  static final _safeAgentId = RegExp(r'^[A-Za-z0-9_-]{1,128}$');

  static String _tenant(Map<String, dynamic>? context) {
    final tenant = context?['tenant_id']?.toString().trim() ?? '';
    if (!_safeAgentId.hasMatch(tenant)) {
      throw StateError('Authenticated tenant is required for agent storage.');
    }
    return tenant;
  }

  static String _snapshotIndexKey(String tenant, String snapshotId) =>
      'genkit/snapshot/$tenant/$snapshotId';

  static String _annotationOwnerKey(String tenant, String sessionId) =>
      'genkit/annotation-owner/$tenant/$sessionId';

  static String _sessionSnapshotKey(
    String tenant,
    String sessionId,
    String snapshotId,
  ) => 'genkit/session/$tenant/$sessionId/$snapshotId';

  static String _newSnapshotId() => generateUuidV4();
}

extension on File {
  void deleteSyncSafe() {
    if (existsSync()) deleteSync();
  }
}
