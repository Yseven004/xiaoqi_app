import 'dart:async';
import 'dart:convert';
import 'dart:typed_data' show BytesBuilder;

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import '../../services/account_storage.dart';
import '../../services/database_service.dart';
import '../capabilities/data/capability_cloud_sync.dart';
import 'scheduled_task.dart';

typedef ScheduleRequest =
    Future<Map<String, dynamic>> Function(
      String action,
      Map<String, dynamic> body,
    );

class ScheduleException implements Exception {
  const ScheduleException(this.message, {this.retry = false});
  final String message;
  final bool retry;
  @override
  String toString() => message;
}

typedef _FileData = ({String mime, Uint8List bytes, String hash});

List<_FileData> _decodeFiles(List raw) {
  const maxBytes = 8 * 1024 * 1024;
  const invalid = ScheduleException('本期附件损坏或超过 8 MB，请缩小查询范围后重试');
  if (raw.length > 32) throw invalid;
  final files = <_FileData>[];
  var total = 0;
  for (final f in raw) {
    if (f is! Map ||
        f['size'] is! int ||
        f['data'] is! String ||
        f['media_type'] is! String ||
        f['sha256'] is! String) {
      throw invalid;
    }
    final size = f['size'] as int;
    final encoded = f['data'] as String;
    if (size <= 0 ||
        (total += size) > maxBytes ||
        encoded.length != (size + 2) ~/ 3 * 4) {
      throw invalid;
    }
    final mime = (f['media_type'] as String)
        .split(';')
        .first
        .trim()
        .toLowerCase();
    if (mime.length > 128) throw invalid;
    try {
      final bytes = base64Decode(encoded);
      if (bytes.length != size ||
          sha256.convert(bytes).toString() != f['sha256']) {
        throw invalid;
      }
      files.add((mime: mime, bytes: bytes, hash: f['sha256'] as String));
    } on FormatException {
      throw invalid;
    }
  }
  return files;
}

class _ScheduleApi {
  _ScheduleApi(this.scope);
  final AccountStorage scope;
  final client = http.Client();
  Future<Map<String, dynamic>> call(
    String action,
    Map<String, dynamic> body,
  ) async {
    final cloud = CapabilityCloudSync.instance;
    scope.checkActive();
    final headers = await cloud.authenticatedHeaders();
    scope.checkActive();
    if (await cloud.betaAccountId != scope.accountId) throw StateError('登录已失效');
    scope.checkActive();
    final response = await client
        .post(
          cloud.capabilityEndpoint('scheduled-tasks/$action'),
          headers: headers,
          body: jsonEncode(body),
        )
        .timeout(Duration(seconds: action == 'run' ? 155 : 35));
    scope.checkActive();
    if (response.statusCode == 404) {
      throw const ScheduleException('当前服务暂不支持定时任务，请稍后重试');
    }
    if (response.statusCode == 401) {
      throw const ScheduleException('授权已过期，请重新登录');
    }
    if (response.statusCode == 403) {
      throw const ScheduleException('任务权限已变化，请重新授权');
    }
    if (response.statusCode == 413) {
      throw const ScheduleException('资料太大，请精简后重试');
    }
    if (response.statusCode == 429 || response.statusCode == 503) {
      throw const ScheduleException('任务正在排队', retry: true);
    }
    final value = jsonDecode(utf8.decode(response.bodyBytes));
    if (value is! Map<String, dynamic>) throw const FormatException();
    if (response.statusCode != 200) {
      throw ScheduleException(
        value['message']?.toString() ?? '定时任务运行失败，请重试',
        retry: value['waiting'] == true,
      );
    }
    return value;
  }
}

/// This database is deliberately outside the exported learning database and
/// the account backup paths. Listings read only a short prefix for previews.
class ScheduledTasks extends ChangeNotifier {
  ScheduledTasks({
    required this.db,
    required this.request,
    required this.checkActive,
    this.closeClient,
    this.automatic = true,
    DateTime Function()? clock,
  }) : clock = clock ?? DateTime.now;
  final Database db;
  final ScheduleRequest request;
  final VoidCallback checkActive;
  final VoidCallback? closeClient;
  final bool automatic;
  final DateTime Function() clock;
  int get now => clock().millisecondsSinceEpoch;
  final unread = ValueNotifier(false);
  List<ScheduledTask> tasks = const [];
  Set<String> unseenTasks = const {};
  List<ScheduledResult> recent = const [];
  final status = <String, String>{};
  bool _disposed = false, _foreground = true, _running = false, _again = false;
  int _readEpoch = 0;
  Timer? _alarm;
  final _refreshAt = <String, int>{};
  final _sending = <String, Future<void>>{};
  // Lightweight references only. Report bodies remain in the account DB.
  final _linkedChats = <String, ScheduledResult>{};
  final _questions = <(String, int), String>{};

  ScheduledResult? linkedReport(String conversation) =>
      _linkedChats[conversation];
  String questionDraft(ScheduledResult r) =>
      _questions[(r.taskId, r.due)] ?? '';
  void keepQuestion(ScheduledResult r, String text) {
    if (_disposed) return;
    if (text.isEmpty) {
      _questions.remove((r.taskId, r.due));
    } else {
      _questions[(r.taskId, r.due)] = text;
    }
  }

  void _indexReport(ScheduledResult r, String conversation) {
    _linkedChats[conversation] = ScheduledResult(
      taskId: r.taskId,
      due: r.due,
      title: r.reportTitle,
      conversation: conversation,
      content: '',
      success: true,
      read: true,
    );
  }

  String? storageError;

  static Future<ScheduledTasks?> open() async {
    final scope = AccountStorage.current;
    if (scope.accountId == null) return null;
    final directory = await scope.directory('schedules');
    final db = await openDatabase(
      p.join(directory.path, 'schedules.db'),
      singleInstance: false,
    );
    final api = _ScheduleApi(scope);
    final instance = ScheduledTasks(
      db: db,
      request: api.call,
      checkActive: scope.checkActive,
      closeClient: api.client.close,
    );
    try {
      await instance.initialize();
      return instance;
    } catch (_) {
      instance.dispose();
      rethrow;
    }
  }

  Future<void> initialize() async {
    _check();
    await db.execute(
      'CREATE TABLE IF NOT EXISTS plans (id TEXT PRIMARY KEY, revision INTEGER NOT NULL, data TEXT NOT NULL, last_due INTEGER NOT NULL, pending TEXT, synced INTEGER, digest TEXT, updated INTEGER NOT NULL)',
    );
    // Android's CursorWindow cannot reliably return a multi-MB cell. Keep file
    // snapshots out of plan metadata and stream them in small ordered chunks.
    await db.execute(
      'CREATE TABLE IF NOT EXISTS plan_files (task TEXT NOT NULL,name TEXT NOT NULL,part INTEGER NOT NULL,bytes BLOB NOT NULL,PRIMARY KEY(task,name,part))',
    );
    await db.execute(
      'CREATE TABLE IF NOT EXISTS reports (task TEXT NOT NULL, due INTEGER NOT NULL, title TEXT NOT NULL, content TEXT NOT NULL, synced INTEGER, success INTEGER NOT NULL, seen INTEGER NOT NULL DEFAULT 0, announced INTEGER NOT NULL DEFAULT 0, conversation TEXT, PRIMARY KEY(task,due))',
    );
    await db.execute(
      'CREATE TABLE IF NOT EXISTS report_files (task TEXT NOT NULL,due INTEGER NOT NULL,idx INTEGER NOT NULL,part INTEGER NOT NULL,mime TEXT NOT NULL,size INTEGER NOT NULL,hash TEXT NOT NULL,bytes BLOB NOT NULL,PRIMARY KEY(task,due,idx,part))',
    );
    await db.execute(
      'CREATE TABLE IF NOT EXISTS report_notebooks (task TEXT NOT NULL,due INTEGER NOT NULL,notebook INTEGER NOT NULL,name TEXT NOT NULL,PRIMARY KEY(task,due,notebook))',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS reports_time ON reports(due DESC)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS reports_chat ON reports(conversation) WHERE conversation IS NOT NULL',
    );
    final links = await db.rawQuery(
      'SELECT $_summary FROM reports WHERE conversation IS NOT NULL AND success=1',
    );
    _check();
    for (final row in links) {
      _indexReport(ScheduledResult.fromRow(row), row['conversation'] as String);
    }
    await _refresh();
  }

  void _check() {
    if (_disposed) throw StateError('定时任务已关闭');
    checkActive();
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _questions.clear();
    _linkedChats.clear();
    _alarm?.cancel();
    closeClient?.call();
    unread.dispose();
    unawaited(db.close());
    super.dispose();
  }

  static const _summary =
      'task,due,title,synced,success,seen,conversation,'
      'substr(content,1,240) AS preview';
  ScheduledTask? byId(String id) => tasks.where((t) => t.id == id).firstOrNull;
  bool _current(ScheduledTask t) =>
      !_disposed && byId(t.id)?.revision == t.revision;

  Future<void> _refresh() async {
    final epoch = ++_readEpoch;
    _check();
    final rows = await db.query('plans', orderBy: 'updated DESC');
    final newest = await db.rawQuery(
      'SELECT $_summary FROM reports ORDER BY due DESC LIMIT 8',
    );
    final unseen = await db.query(
      'reports',
      columns: ['task'],
      distinct: true,
      where: 'seen=0',
    );
    final any = await db.query(
      'reports',
      columns: ['due'],
      where: 'announced=0',
      limit: 1,
    );
    if (_disposed || epoch != _readEpoch) return;
    _check();
    tasks = rows.map((r) => ScheduledTask.decode(r['data'] as String)).toList();
    for (final row in rows) {
      final id = row['id'] as String;
      if (row['pending'] == 'revoke') status[id] = '撤销待联网生效';
      if (row['pending'] == 'save') status.putIfAbsent(id, () => '等待联网确认');
    }
    unseenTasks = unseen.map((r) => r['task'] as String).toSet();
    recent = newest.map(ScheduledResult.fromRow).toList();
    unread.value = any.isNotEmpty;
    storageError = null;
    notifyListeners();
  }

  Future<List<ScheduledResult>> history([String? id, String query = '']) async {
    _check();
    final term = query.trim().toLowerCase();
    final conditions = [
      if (id != null) 'task=?',
      if (term.isNotEmpty)
        '(instr(lower(title),?)>0 OR instr(lower(content),?)>0)',
    ];
    final rows = await db.rawQuery(
      'SELECT $_summary FROM reports '
      '${conditions.isEmpty ? "" : "WHERE ${conditions.join(' AND ')}"} ORDER BY due DESC',
      [
        ?id,
        if (term.isNotEmpty) ...[term, term],
      ],
    );
    _check();
    return rows.map(ScheduledResult.fromRow).toList();
  }

  Future<void> acknowledge() async {
    if (_disposed || !unread.value) return;
    try {
      _check();
      await db.update('reports', {'announced': 1}, where: 'announced=0');
      if (!_disposed) await _refresh();
    } on Object {
      if (_disposed) return;
      storageError = '未读标记暂时无法保存，请稍后重试';
      notifyListeners();
    }
  }

  Future<ScheduledResult> read(ScheduledResult r,{bool markSeen=true}) async {
    _check();
    final args = [r.taskId, r.due];
    if(markSeen){
      await db.update(
        'reports',
        {'seen': 1, 'announced': 1},
        where: 'task=? AND due=?',
        whereArgs: args,
      );
    }
    final row = await db.query(
      'reports',
      where: 'task=? AND due=?',
      whereArgs: args,
    );
    final files = await db.query(
      'report_files',
      columns: ['idx', 'mime', 'size', 'hash'],
      where: 'task=? AND due=? AND part=0',
      whereArgs: args,
      orderBy: 'idx',
    );
    final books = await db.query(
      'report_notebooks',
      where: 'task=? AND due=?',
      whereArgs: args,
    );
    if(markSeen) await _refresh();
    _check();
    return ScheduledResult.fromRow(
      row.single,
      [
        for (final f in files)
          ScheduleAttachment(
            f['idx'] as int,
            f['mime'] as String,
            f['size'] as int,
            hash: f['hash'] as String,
          ),
      ],
      {for (final b in books) b['notebook'] as int: b['name'] as String},
    );
  }

  Future<Uint8List> attachmentBytes(
    ScheduledResult r,
    ScheduleAttachment file,
  ) async {
    _check();
    final rows = await db.query(
      'report_files',
      columns: ['hash', 'bytes'],
      where: 'task=? AND due=? AND idx=?',
      whereArgs: [r.taskId, r.due, file.index],
      orderBy: 'part',
    );
    _check();
    final builder = BytesBuilder(copy: false);
    for (final row in rows) {
      builder.add(row['bytes'] as List<int>);
    }
    final bytes = builder.takeBytes();
    if (rows.isEmpty ||
        bytes.length != file.size ||
        (file.hash != null && rows.first['hash'] != file.hash) ||
        sha256.convert(bytes).toString() != rows.first['hash']) {
      throw const ScheduleException('附件已损坏或不可用');
    }
    return bytes;
  }

  Future<void> attachConversation(
    ScheduledResult r,
    String conversation,
  ) async {
    _check();
    final updated = await db.update(
      'reports',
      {'conversation': conversation},
      where:
          'task=? AND due=? AND success=1 AND content=? AND '
          '${r.conversation == null ? "conversation IS NULL" : "conversation=?"}',
      whereArgs: [r.taskId, r.due, r.content, ?r.conversation],
    );
    _check();
    if (updated != 1) throw const ScheduleException('报告已变更，请重新打开');
    if (r.conversation != conversation) _linkedChats.remove(r.conversation);
    _indexReport(r, conversation);
    notifyListeners();
  }

  /// Keep the original task, last_due, source material and conversation intact.
  Future<void> deleteResult(ScheduledResult r) async {
    _check();
    final args = [r.taskId, r.due];
    await db.transaction((tx) async {
      _check();
      final deleted = await tx.delete(
        'reports',
        where: 'task=? AND due=? AND success=? AND content=?',
        whereArgs: [...args, r.success ? 1 : 0, r.content],
      );
      if (deleted != 1) throw const ScheduleException('记录已变更，请重新打开');
      for (final table in ['report_files', 'report_notebooks']) {
        await tx.delete(table, where: 'task=? AND due=?', whereArgs: args);
      }
      _check();
    });
    _check();
    _linkedChats.removeWhere(
      (_, entry) => entry.taskId == r.taskId && entry.due == r.due,
    );
    _questions.remove((r.taskId, r.due));
    recent = recent
        .where((item) => item.taskId != r.taskId || item.due != r.due)
        .toList();
    try {
      await _refresh();
    } on Object {
      if (!_disposed) {
        storageError = '记录已删除，列表暂时无法更新';
        notifyListeners();
      }
    }
  }

  /// Use the existing transient device-context transport. No report body
  /// becomes a user message or a persisted Agent snapshot.
  Future<List<String>> excerptsForConversation(
    String conversation,
    String question,
  ) async {
    if (!_linkedChats.containsKey(conversation)) return const [];
    _check();
    final matches = await db.query(
      'reports',
      columns: ['title', 'content'],
      where: 'conversation=?',
      whereArgs: [conversation],
      limit: 1,
    );
    _check();
    if (matches.isEmpty) return const [];
    final row = matches.single;
    final body = ('本机定时报告 · ${row['title']}  ${row['content']}')
        .replaceAll(RegExp(r'[\s\x00-\x1f]+'), ' ')
        .trim();
    final parts = <String>[];
    for (var i = 0; i < body.length;) {
      var end = i + 160;
      if (end > body.length) end = body.length;
      if (end < body.length && (body.codeUnitAt(end - 1) & 0xfc00) == 0xd800) {
        end--;
      }
      parts.add(body.substring(i, end));
      i = end;
    }
    if (parts.length <= 3) return parts;
    final words = RegExp(
      r'[\u4e00-\u9fff]|[A-Za-z0-9]+',
    ).allMatches(question).take(40).map((e) => e[0]!).toSet();
    final ranked =
        [
          for (var i = 1; i < parts.length; i++)
            (i, words.where((word) => parts[i].contains(word)).length),
        ]..sort(
          (a, b) => a.$2 == b.$2 ? a.$1.compareTo(b.$1) : b.$2.compareTo(a.$2),
        );
    final selected = ranked.take(2).map((e) => e.$1).toList()..sort();
    return [parts.first, for (final i in selected) parts[i]];
  }

  Future<void> save(ScheduledTask t) async {
    _check();
    if (t.instruction.trim().isEmpty) throw const ScheduleException('请填写任务说明');
    final replacingGrant = byId(t.id)?.registered == true;
    await db.transaction((tx) async {
      _check();
      final previous = await tx.query(
        'plans',
        where: 'id=?',
        whereArgs: [t.id],
      );
      final row = previous.firstOrNull;
      if (t.revision != (row?['revision'] as int? ?? 0) + 1) {
        throw const ScheduleException('任务有更新，请重新打开');
      }
      final old = row == null
          ? null
          : ScheduledTask.decode(row['data'] as String);
      final revoke = old?.registered == true || row?['pending'] != null;
      final retainedFiles = <String>{};
      for (final file in t.materials.where((item) => item.notebook == null)) {
        if (!retainedFiles.add(file.name)) {
          throw const ScheduleException('不能重复添加同名文件');
        }
        final text = file.text;
        if (text == null) continue;
        await tx.delete(
          'plan_files',
          where: 'task=? AND name=?',
          whereArgs: [t.id, file.name],
        );
        final bytes = utf8.encode(text);
        const size = 256 * 1024;
        for (var offset = 0; offset < bytes.length; offset += size) {
          await tx.insert('plan_files', {
            'task': t.id,
            'name': file.name,
            'part': offset ~/ size,
            'bytes': bytes.sublist(
              offset,
              (offset + size).clamp(0, bytes.length),
            ),
          });
        }
      }
      for (final material in old?.materials ?? const <ScheduleMaterial>[]) {
        if (material.notebook == null &&
            !retainedFiles.contains(material.name)) {
          await tx.delete(
            'plan_files',
            where: 'task=? AND name=?',
            whereArgs: [t.id, material.name],
          );
        }
      }
      final metadata = t.toMap();
      metadata['materials'] = [
        for (final material in t.materials)
          {'name': material.name, 'notebook': material.notebook},
      ];
      final data = {
        'id': t.id,
        'data': jsonEncode(metadata),
        'revision': t.revision,
        'updated': t.updated,
        'last_due': t.updated,
        'pending': t.registered
            ? 'save'
            : revoke
            ? 'revoke'
            : null,
      };
      _check();
      await tx.insert(
        'plans',
        data,
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    });
    status.remove(t.id);
    _refreshAt.remove(t.id);
    await _refresh();
    if (automatic && _current(t)) {
      // Revocation or a narrower grant never waits behind a long model call.
      // The server rejects stale revisions, including uploads already in flight.
      if (!t.registered || replacingGrant) unawaited(_sendPending(t));
      unawaited(tick());
    }
  }

  Future<void> _sendPending(ScheduledTask t) async {
    try {
      final row = await _row(t);
      if (row?['pending'] case final String operation) {
        await _apply(t, operation);
      }
    } catch (_) {
      /* Queued durably before any network call. */
    }
  }

  Future<Map<String, Object?>?> _row(ScheduledTask t) async {
    _check();
    final rows = await db.query(
      'plans',
      where: 'id=? AND revision=?',
      whereArgs: [t.id, t.revision],
    );
    return rows.firstOrNull;
  }

  Future<bool> _change(ScheduledTask t, Map<String, Object?> data) async {
    _check();
    return await db.update(
          'plans',
          data,
          where: 'id=? AND revision=?',
          whereArgs: [t.id, t.revision],
        ) ==
        1;
  }

  Future<void> _apply(ScheduledTask t, String op) {
    final key = '${t.id}/${t.revision}';
    return _sending.putIfAbsent(key, () async {
      try {
        if (!_current(t)) return;
        final response = await request(
          op,
          op == 'revoke' ? t.request : t.remote,
        );
        if (!_current(t)) return;
        final activated = response['effective'] as int?;
        await _change(t, {
          'pending': null,
          if (t.action != null && op == 'save' && activated != null)
            'last_due': activated,
        });
        status.remove(t.id);
      } finally {
        _sending.remove(key);
      }
    });
  }

  Future<void> _sync(ScheduledTask t, String? previous) async {
    final materials = <String>[];
    for (final m in t.materials) {
      if (!_current(t)) return;
      if (m.notebook case final id?) {
        final source = DatabaseService();
        final notebook = await source.getNotebookById(id);
        if (notebook == null || !notebook.isActive) {
          await save(
            t.changed(enabled: false, revokeMaterials: true, now: now),
          );
          return;
        }
        final notes = await source.queryNotesByNotebook(id);
        materials.add(
          jsonEncode([
            for (final note in notes)
              {'标题': note.title, '内容': note.content, '更新时间': note.updatedAt},
          ]),
        );
      } else {
        final chunks = await db.query(
          'plan_files',
          columns: ['bytes'],
          where: 'task=? AND name=?',
          whereArgs: [t.id, m.name],
          orderBy: 'part',
        );
        if (chunks.isEmpty) throw const ScheduleException('文件副本不可用，请重新选择');
        final bytes = BytesBuilder(copy: false);
        for (final chunk in chunks) {
          bytes.add(chunk['bytes'] as List<int>);
        }
        materials.add(utf8.decode(bytes.takeBytes()));
      }
    }
    if (!_current(t)) return;
    final digest = sha256
        .convert(utf8.encode(jsonEncode(materials)))
        .toString();
    if (digest != previous) {
      final reply = await request('sync', {
        ...t.request,
        'materials': materials,
      });
      if (_current(t)) {
        await _change(t, {'synced': reply['synced'], 'digest': digest});
      }
    }
    _refreshAt[t.id] = now + const Duration(minutes: 5).inMilliseconds;
  }

  void foreground(bool visible) {
    _foreground = visible;
    _alarm?.cancel();
    if (visible) unawaited(tick());
  }

  Future<void> tick() async {
    if (_disposed || !_foreground) return;
    if (_running) {
      _again = true;
      return;
    }
    _running = true;
    _alarm?.cancel();
    try {
      final rows = await db.query(
        'plans',
        orderBy: "CASE WHEN pending='revoke' THEN 0 ELSE 1 END, last_due",
      );
      for (final row in rows) {
        if (_disposed || !_foreground) return;
        _check();
        final t = ScheduledTask.decode(row['data'] as String);
        if (!_current(t)) continue;
        try {
          await _advance(t, row);
        } on ScheduleException catch (e) {
          final due = t.rule.latest(now);
          // Registration rejections are terminal for this occurrence. A
          // receipt poll is different: its external result may still arrive.
          if (!e.retry &&
              _current(t) &&
              t.enabled &&
              row['pending'] == 'save' &&
              due > (row['last_due'] as int)) {
            await _record(t, due, e.message, false, null);
          }
          if (_current(t)) status[t.id] = e.message;
        } on Object {
          if (_current(t)) {
            status[t.id] = row['pending'] == 'revoke' ? '撤销待联网生效' : '等待联网重试';
          }
        }
      }
      if (!_disposed) await _refresh();
    } on Object {
      if (!_disposed) {
        storageError = '暂时无法读取任务，请重新打开后重试';
        notifyListeners();
      }
    } finally {
      _running = false;
      if (automatic &&
          !_disposed &&
          _foreground &&
          (tasks.any((t) => t.enabled) || status.isNotEmpty)) {
        final delay = _again
            ? Duration.zero
            : Duration(milliseconds: 60000 - now % 60000);
        _again = false;
        _alarm = Timer(delay, () => unawaited(tick()));
      }
    }
  }

  Future<void> _advance(ScheduledTask t, Map<String, Object?> row) async {
    final due = t.rule.latest(now);
    if (t.enabled &&
        !t.cancelled &&
        (due > (row['last_due'] as int) || (_refreshAt[t.id] ?? 0) <= now)) {
      for (final book in t.materials.where((m) => m.notebook != null)) {
        _check();
        final notebook = await DatabaseService().getNotebookById(
          book.notebook!,
        );
        if (!_current(t)) return;
        if (notebook == null || !notebook.isActive) {
          await save(
            t.changed(enabled: false, revokeMaterials: true, now: now),
          );
          return;
        }
      }
    }
    if (row['pending'] case final String op) await _apply(t, op);
    if (!t.enabled || t.cancelled || !_current(t)) return;
    final last = row['pending'] == 'save' && t.action != null
        ? ((await _row(t))?['last_due'] as int?) ?? now
        : row['last_due'] as int;
    final shouldRun = due > last;
    final first = t.materials.isNotEmpty && row['synced'] == null;
    if (first) {
      status[t.id] = '等待首次同步';
      notifyListeners();
      await _sync(t, null);
    }
    if (!_current(t)) return;
    if (shouldRun && t.action == null) {
      status[t.id] = '正在生成';
      notifyListeners();
      try {
        await _generate(t, due);
      } on ScheduleException catch (e) {
        if (e.retry) rethrow;
        await _record(t, due, e.message, false, null);
      }
    } else if (t.action != null && shouldRun) {
      final reply = await request('status', {...t.request, 'after': last});
      for (final item in (reply['events'] as List).whereType<Map>()) {
        await _record(
          t,
          item['due'],
          item['message'],
          item['success'] == true,
          item['synced'],
        );
      }
      if (_current(t) && reply['status'] is String) {
        status[t.id] = reply['status'];
      }
    } else {
      status.remove(t.id);
    }
    if (t.rule.repeat == ScheduleRepeat.once &&
        shouldRun &&
        _current(t) &&
        (await _row(t))?['last_due'] == due) {
      // A completed one-off no longer needs a cloud copy of its inputs.
      await save(t.changed(enabled: false, now: now));
      return;
    }
    if (!first &&
        t.materials.any((m) => m.notebook != null) &&
        (_refreshAt[t.id] ?? 0) <= now &&
        _current(t)) {
      await _sync(t, row['digest'] as String?);
    }
  }

  final _regenerating = <String>{};

  bool canRegenerate(ScheduledResult r) {
    final t = byId(r.taskId);
    return t != null &&
        !t.cancelled &&
        !t.generateImage &&
        t.action == null &&
        t.rule.latest(r.due) == r.due &&
        r.due <= now &&
        (t.enabled || (t.reader == null && t.materials.isEmpty));
  }

  Future<ScheduledResult> regenerate(ScheduledResult r, int revision) async {
    _check();
    final t = byId(r.taskId);
    if (t == null || t.revision != revision || !canRegenerate(r)) {
      throw const ScheduleException('任务或授权已变化，请检查任务设置');
    }
    if (!_regenerating.add(t.id)) throw const ScheduleException('正在重新生成');
    try {
      final row = await _row(t);
      _check();
      if (row == null || row['pending'] != null || !_current(t)) {
        throw const ScheduleException('任务正在更新，请稍后重试');
      }
      for (final m in t.materials) {
        if (m.notebook != null &&
            (await DatabaseService().getNotebookById(m.notebook!))?.isActive !=
                true) {
          throw const ScheduleException('原笔记本已移除');
        }
      }
      _check();
      if (!_current(t)) throw const ScheduleException('任务已更新');
      await _generate(t, r.due, replace: r);
      final result = await read(r);
      if (result.conversation case final id?) {
        _indexReport(result, id);
        notifyListeners();
      }
      return result;
    } finally {
      _regenerating.remove(t.id);
    }
  }

  Future<void> _generate(
    ScheduledTask t,
    int due, {
    ScheduledResult? replace,
  }) async {
    final response = await request('run', {...t.remote, 'due': due});
    final content = response['content'] as String;
    if (content.trim().isEmpty) {
      throw const ScheduleException('本次没有收到内容，请重试');
    }
    final raw = response['artifacts'] as List? ?? const [];
    final files = raw.isEmpty
        ? const <_FileData>[]
        : await compute(_decodeFiles, raw);
    await _record(
      t,
      due,
      content,
      true,
      response['synced'] as int?,
      files: files,
      replace: replace,
    );
  }

  Future<void> _record(
    ScheduledTask t,
    int due,
    String content,
    bool success,
    int? synced, {
    List<_FileData> files = const [],
    ScheduledResult? replace,
  }) async {
    if (!_current(t)) {
      if (replace != null) throw const ScheduleException('任务已更新，未替换报告');
      return;
    }
    _check();
    await db.transaction((tx) async {
      _check();
      if (replace != null) {
        final updated = await tx.update(
          'reports',
          {
            'title': t.title,
            'content': content,
            'success': 1,
            'synced': synced,
            'seen': 1,
            'announced': 1,
          },
          where:
              'task=? AND due=? AND content=? AND EXISTS(SELECT 1 FROM plans WHERE id=? AND revision=?)',
          whereArgs: [t.id, due, replace.content, t.id, t.revision],
        );
        if (updated != 1) throw const ScheduleException('任务或报告已更新，未替换报告');
        for (final table in ['report_files', 'report_notebooks']) {
          await tx.delete(
            table,
            where: 'task=? AND due=?',
            whereArgs: [t.id, due],
          );
        }
      } else {
        final advanced = await tx.update(
          'plans',
          {'last_due': due},
          where: 'id=? AND revision=? AND last_due<?',
          whereArgs: [t.id, t.revision, due],
        );
        if (advanced == 0) return;
        await tx.insert('reports', {
          'task': t.id,
          'due': due,
          'title': t.title,
          'success': success ? 1 : 0,
          'content': content,
          'synced': synced,
        }, conflictAlgorithm: ConflictAlgorithm.ignore);
      }
      if (success && synced != null) {
        for (final book in t.materials.where((m) => m.notebook != null)) {
          await tx.insert('report_notebooks', {
            'task': t.id,
            'due': due,
            'notebook': book.notebook,
            'name': book.name,
          });
        }
      }
      const size = 256 * 1024;
      for (var i = 0; i < files.length; i++) {
        final file = files[i];
        for (var start = 0; start < file.bytes.length; start += size) {
          _check();
          await tx.insert('report_files', {
            'task': t.id,
            'due': due,
            'idx': i,
            'part': start ~/ size,
            'mime': file.mime,
            'size': file.bytes.length,
            'hash': file.hash,
            'bytes': Uint8List.sublistView(
              file.bytes,
              start,
              (start + size).clamp(0, file.bytes.length),
            ),
          });
        }
      }
    });
    if (replace == null) status.remove(t.id);
    await _refresh();
  }
}
