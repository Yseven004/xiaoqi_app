part of 'database_service.dart';

Future<void> _createNoteExcerptTables(DatabaseExecutor db) async {
  await db.execute('''CREATE TABLE IF NOT EXISTS note_capture_targets(
    scope TEXT NOT NULL, task_id INTEGER NOT NULL, note_id INTEGER NOT NULL,
    PRIMARY KEY(scope,task_id))''');
  await db.execute('''CREATE TABLE IF NOT EXISTS note_capture_receipts(
    operation TEXT PRIMARY KEY, resolved_key TEXT NOT NULL, note_id INTEGER NOT NULL, source_id INTEGER NOT NULL,
    revision TEXT NOT NULL, message_hash TEXT NOT NULL,
    selection_start INTEGER, selection_end INTEGER)''');
  await db.execute('''CREATE UNIQUE INDEX IF NOT EXISTS idx_receipts_resolved
    ON note_capture_receipts(resolved_key)''');
  await db.execute('''CREATE INDEX IF NOT EXISTS idx_receipts_note
    ON note_capture_receipts(note_id)''');
  await db.execute('''CREATE TRIGGER IF NOT EXISTS delete_note_capture_records
    AFTER DELETE ON notes BEGIN
      DELETE FROM note_capture_targets WHERE note_id=OLD.id;
      DELETE FROM note_capture_receipts WHERE note_id=OLD.id;
    END''');
}

class NoteExcerptUnavailable implements Exception {
  const NoteExcerptUnavailable();
}

class NoteExcerptReceipt {
  const NoteExcerptReceipt(this.operation, this.scope, this.note, this._before);
  final String operation, scope;
  final Note note;
  final Note? _before;
  bool get replayed => _before == null;
}

bool acceptsChatExcerpt(Note n) =>
    canOpenNoteEditor(n) &&
    n.pdfPath.isEmpty &&
    n.photoPath.isEmpty &&
    n.sourcePhotoPath.isEmpty;

extension ChatNoteExcerpts on DatabaseService {
  Future<void> _guardExcerpt(
    String scope,
    int? taskId,
    DatabaseExecutor tx,
    bool Function() allowed,
  ) async {
    if (taskId != null) {
      if (taskId <= 0) throw const NoteExcerptUnavailable();
      await _taskName(tx, scope, taskId);
    }
    if (scope != await DatabaseService.currentPrivateNoteScope() || !allowed()) {
      throw StateError('账号、对话或编辑权限已变化');
    }
  }

  Future<Note?> _excerptTarget(DatabaseExecutor tx, String scope, int? taskId, int id) async {
    final row = await tx.rawQuery(
      '''SELECT n.* FROM notes n
      JOIN notebooks b ON b.id=n.notebook_id
      WHERE n.id=? AND n.is_deleted=0 AND b.is_deleted=0 AND b.is_archived=0
      AND ${DatabaseService.visibleNote('n')}
      AND NOT EXISTS(SELECT 1 FROM conversation_note_notebooks c
          WHERE c.notebook_id=b.id AND c.scope!=?)
      AND (? IS NULL OR b.task_id=?)''',
      [id, scope, scope, taskId, taskId],
    );
    if (row.isEmpty) return null;
    final note = Note.fromMap(row.single);
    return acceptsChatExcerpt(note) ? note : null;
  }

  Future<Note?> defaultExcerptNote({required String scope, int? taskId}) async {
    final db = await database;
    return db.transaction((tx) async {
      await _guardExcerpt(scope, taskId, tx, () => true);
      final targets = await tx.query(
        'note_capture_targets',
        where: 'scope=? AND task_id=?',
        whereArgs: [scope, taskId ?? 0],
      );
      if (targets.isEmpty) return null;
      return _excerptTarget(tx, scope, taskId, targets.single['note_id'] as int);
    });
  }

  /// A single transaction owns the new note (when requested), the formatted
  /// change, its exact source, the receipt and the default. No clipboard or
  /// network transfer is involved, including during account transitions.
  Future<NoteExcerptReceipt> captureSelection({
    required ChatNoteCaptureRequest request,
    required String scope,
    required String messageHash,
    required bool Function() allowed,
    int? taskId,
    Note? target,
    int? createInNotebook,
    int? selectionStart,
    int? selectionEnd,
    bool originalOnly = false,
  }) async {
    if (request.kind != ChatNoteCaptureKind.selection ||
        request.text.isEmpty ||
        request.messageId.isEmpty ||
        request.conversationId.isEmpty ||
        messageHash.isEmpty ||
        target != null && target.id == null) {
      throw const FormatException('缺少选区或来源');
    }
    String dedupKey(int? note) => sha256
        .convert(
          utf8.encode(
            jsonEncode([
              scope,
              taskId,
              request.conversationId,
              request.messageId,
              messageHash,
              selectionStart,
              selectionEnd,
              request.text,
              note,
              if (note == null) createInNotebook,
            ]),
          ),
        )
        .toString();
    final key = dedupKey(target?.id);
    final db = await database;
    return db.transaction((tx) async {
      await _guardExcerpt(scope, taskId, tx, allowed);
      final previous = await tx.query(
        'note_capture_receipts',
        where: 'operation=? OR resolved_key=?',
        whereArgs: [key, key],
      );
      if (previous.isNotEmpty) {
        final note = await _excerptTarget(
          tx,
          scope,
          taskId,
          previous.single['note_id'] as int,
        );
        if (note == null) throw const NoteExcerptUnavailable();
        return NoteExcerptReceipt(key, scope, note, null);
      }
      final now = DateTime.now().toIso8601String();
      late Note base;
      if (target != null) {
        final live = await _excerptTarget(tx, scope, taskId, target.id!);
        if (live == null || live.notebookId != target.notebookId) {
          throw const NoteExcerptUnavailable();
        }
        if (live.updatedAt != target.updatedAt ||
            live.contentDelta != target.contentDelta ||
            live.paperJson != target.paperJson) {
          throw StateError('笔记已更新，请重试');
        }
        base = live;
      } else {
        final notebook = taskId != null
            ? await _ensureTaskBook(tx, scope, taskId, createInNotebook)
            : createInNotebook ?? await _defaultNotebookId(tx);
        final active = await tx.rawQuery(
          '''SELECT id FROM notebooks b WHERE b.id=?
          AND b.is_deleted=0 AND b.is_archived=0 AND NOT EXISTS
          (SELECT 1 FROM conversation_note_notebooks c WHERE c.notebook_id=b.id AND c.scope!=?)''',
          [notebook, scope],
        );
        if (active.isEmpty) throw const NoteExcerptUnavailable();
        base = Note(
          notebookId: notebook,
          privateAccountScope: scope,
          type: 'text',
          createdAt: now,
          updatedAt: now,
        );
      }
      final layout = placeSelection(
        noteOperations(base.contentDelta, base.content),
        NotePaper.decode(base.paperJson),
        request.text,
        originalOnly: originalOnly,
      );
      final saved = (await _writeEditorSnapshot(
        tx,
        scope,
        base.copyWith(
          content: noteSummaryText(layout.ops),
          contentDelta: jsonEncode(layout.ops),
          updatedAt: now,
        ),
      )).$1;
      final raw = await _excerptTarget(tx, scope, taskId, saved.id!);
      if (raw == null || layout.readBack(noteOperations(raw.contentDelta)) != request.text) {
        throw const FormatException('写入前后选区不一致，未保存');
      }
      final source = await tx.insert(
        'note_chat_sources',
        ChatNoteSourceRecord.fromRequest(request).toMap(saved.id!),
      );
      await tx.insert('note_capture_receipts', {
        'operation': key,
        'resolved_key': dedupKey(saved.id),
        'note_id': saved.id,
        'source_id': source,
        'revision': saved.updatedAt,
        'message_hash': messageHash,
        'selection_start': selectionStart,
        'selection_end': selectionEnd,
      });
      await tx.insert('note_capture_targets', {
        'scope': scope,
        'task_id': taskId ?? 0,
        'note_id': saved.id,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
      await _guardExcerpt(scope, taskId, tx, allowed);
      return NoteExcerptReceipt(key, scope, raw, base);
    });
  }

  Future<bool> undoExcerpt(
    NoteExcerptReceipt receipt, {
    required bool Function() allowed,
    int? taskId,
  }) async {
    final base = receipt._before;
    if (base == null) return false;
    final id = receipt.note.id!;
    final db = await database;
    return db.transaction((tx) async {
      await _guardExcerpt(receipt.scope, taskId, tx, allowed);
      final live = await _excerptTarget(tx, receipt.scope, taskId, id);
      final row = await tx.query(
        'note_capture_receipts',
        where: 'operation=? AND note_id=?',
        whereArgs: [receipt.operation, id],
      );
      // Never replace a later manual edit or another capture.
      if (row.isEmpty ||
          live == null ||
          live.updatedAt != row.single['revision'] ||
          live.contentDelta != receipt.note.contentDelta) {
        return false;
      }
      await _writeEditorSnapshot(
        tx,
        receipt.scope,
        live.copyWith(
          content: base.content,
          contentDelta: base.contentDelta,
          updatedAt: DateTime.now().toIso8601String(),
        ),
      );
      await tx.delete(
        'note_chat_sources',
        where: 'id=? AND note_id=?',
        whereArgs: [row.single['source_id'], id],
      );
      await tx.delete(
        'note_capture_receipts',
        where: 'operation=?',
        whereArgs: [receipt.operation],
      );
      await _guardExcerpt(receipt.scope, taskId, tx, allowed);
      return true;
    });
  }
}
