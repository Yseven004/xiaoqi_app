part of 'database_service.dart';

Future<void> _createNoteEditorTables(DatabaseExecutor db) async {
  await db.execute('''CREATE TABLE IF NOT EXISTS note_editor_drafts (
    draft_key TEXT PRIMARY KEY, note_id INTEGER NOT NULL, ack_seq INTEGER NOT NULL,
    revision TEXT NOT NULL, digest TEXT NOT NULL)''');
  await db.execute(
    '''CREATE TABLE IF NOT EXISTS note_comments (
    id INTEGER PRIMARY KEY, note_id INTEGER NOT NULL, block_id TEXT NOT NULL, start INTEGER NOT NULL,
    end INTEGER NOT NULL, quote TEXT NOT NULL, prefix TEXT NOT NULL, suffix TEXT NOT NULL,
    body TEXT NOT NULL, detached INTEGER NOT NULL DEFAULT 0, updated_at TEXT NOT NULL)''',
  );
  await db.execute(
    'CREATE INDEX IF NOT EXISTS note_comments_note ON note_comments(note_id,id)',
  );
  await db.execute('''CREATE TABLE IF NOT EXISTS note_child_pages (
    child_id INTEGER PRIMARY KEY, parent_id INTEGER NOT NULL)''');
  await db.execute('''CREATE TABLE IF NOT EXISTS note_generations (
    operation_id TEXT PRIMARY KEY, note_id INTEGER NOT NULL, block_id TEXT NOT NULL,
    revision INTEGER NOT NULL, kind TEXT NOT NULL, status TEXT NOT NULL, prompt TEXT NOT NULL,
    account TEXT NOT NULL, error TEXT)''');
  await db.execute(
    'CREATE INDEX IF NOT EXISTS note_generations_note ON note_generations(note_id,block_id)',
  );
  await db.execute(
    '''CREATE TRIGGER IF NOT EXISTS delete_note_editor_records AFTER DELETE ON notes BEGIN
    DELETE FROM note_comments WHERE note_id=OLD.id;
    DELETE FROM note_editor_drafts WHERE note_id=OLD.id;
    DELETE FROM note_generations WHERE note_id=OLD.id;
    DELETE FROM note_child_pages WHERE child_id=OLD.id OR parent_id=OLD.id;
    END''',
  );
}

Future<void> _invalidateNoteGenerations(DatabaseExecutor tx, int id) =>
    tx.update(
      'note_generations',
      {'status': 'superseded'},
      where: "note_id=? AND status IN ('pending','running')",
      whereArgs: [id],
    );

Future<void> _moveNoteComments(
  DatabaseExecutor db,
  Note before,
  Note after, {
  List<NoteAnnotationEdit> localEdits = const [],
}) async {
  final comments = await db.query(
    'note_comments',
    where: 'note_id=?',
    whereArgs: [before.id],
  );
  if (comments.isEmpty) return;
  final oldText = noteSelectionText(
    noteOperations(before.contentDelta, before.content),
  );
  final text = noteSelectionText(
    noteOperations(after.contentDelta, after.content),
  );
  if (oldText == text) return;
  final localEdit = _verifiedAnnotationEdit(localEdits, oldText, text);
  var head = 0, tail = 0;
  while (head < text.length &&
      head < oldText.length &&
      text.codeUnitAt(head) == oldText.codeUnitAt(head)) {
    head++;
  }
  while (tail < text.length - head &&
      tail < oldText.length - head &&
      text.codeUnitAt(text.length - 1 - tail) ==
          oldText.codeUnitAt(oldText.length - 1 - tail)) {
    tail++;
  }
  for (final comment in comments) {
    final quote = comment['quote'] as String,
        oldStart = comment['start'] as int,
        oldEnd = comment['end'] as int;
    final attached = comment['detached'] == 0;
    if (localEdit != null && !attached) continue;
    if (localEdit != null &&
        oldStart >= 0 &&
        oldEnd <= oldText.length &&
        oldStart < oldEnd &&
        oldText.substring(oldStart, oldEnd) == quote) {
      if (_removedAnnotationText(localEdit.steps, oldStart, oldEnd)) {
        await db.delete(
          'note_comments',
          where: 'note_id=? AND id=?',
          whereArgs: [before.id, comment['id']],
        );
        continue;
      }
      final start = localEdit.composed.transformPosition(oldStart);
      final end = localEdit.composed.transformPosition(oldEnd, force: false);
      final usable =
          start < end &&
          end <= text.length &&
          !text.substring(start, end).contains('\uFFFC') &&
          text.substring(start, end).trim().isNotEmpty;
      await db.update(
        'note_comments',
        usable ? _anchor(text, start, end) : {'detached': 1},
        where: 'id=?',
        whereArgs: [comment['id']],
      );
      continue;
    }
    int? at;
    if (attached && oldEnd <= head) {
      at = oldStart;
    } else if (attached && oldStart >= oldText.length - tail) {
      at = oldStart + (text.length - oldText.length);
    } else {
      final matches = quote.allMatches(text);
      if (matches.isNotEmpty) {
        final first = matches.first.start;
        if (text.indexOf(quote, first + 1) == -1) {
          at = first;
        } else {
          final prefix = comment['prefix'] as String,
              suffix = comment['suffix'] as String;
          final candidates = matches
              .where(
                (m) =>
                    text.substring(0, m.start).endsWith(prefix) &&
                    text.startsWith(suffix, m.end),
              )
              .take(2)
              .toList();
          if (candidates.length == 1) at = candidates.single.start;
        }
      }
    }
    await db.update(
      'note_comments',
      at == null ? {'detached': 1} : _anchor(text, at, at + quote.length),
      where: 'id=?',
      whereArgs: [comment['id']],
    );
  }
}

/// A text-changing operation from the live editor, before layout or merging.
class NoteAnnotationEdit {
  const NoteAnnotationEdit(this.before, this.change);

  final String before;
  final Delta change;
}

({Delta composed, List<NoteAnnotationEdit> steps})? _verifiedAnnotationEdit(
  List<NoteAnnotationEdit> edits,
  String before,
  String after,
) {
  if (edits.isEmpty) return null;
  var document = Delta()..insert(before);
  var text = before;
  final steps = <NoteAnnotationEdit>[];
  for (final edit in edits) {
    // saveEditorChange has already validated concurrent writes. A supported
    // learning-note append leaves coordinates in the editor's prefix intact.
    if (!text.startsWith(edit.before)) return null;
    final priorText = text;
    document = document.compose(edit.change);
    text = noteSelectionText(document.toJson());
    if (priorText == text) continue;
    final reverted = steps.lastIndexWhere((step) => step.before == text);
    if (reverted >= 0) {
      steps.removeRange(reverted, steps.length);
    } else {
      steps.add(NoteAnnotationEdit(priorText, edit.change));
    }
  }
  if (text != after) return null;
  final composed = steps.fold(
    Delta(),
    (delta, step) => delta.compose(step.change),
  );
  return (composed: composed, steps: steps);
}

bool _removedAnnotationText(
  List<NoteAnnotationEdit> steps,
  int start,
  int end,
) {
  var previous = Delta();
  var priorStart = start;
  var priorEnd = end;
  for (final step in steps) {
    final change = step.change;
    final coverage = _annotationDeleteCoverage(change, start, end);
    if (coverage.length == end - start) {
      if (coverage.replaced) return false;
      // Quill emits an insertion then a deletion when replacing a selection.
      // A later insertion after an explicit deletion is a separate edit.
      return !_annotationDeleteCoverage(
        previous.compose(change),
        priorStart,
        priorEnd,
      ).replaced;
    }
    priorStart = start;
    priorEnd = end;
    previous = change;
    start = change.transformPosition(start);
    end = change.transformPosition(end, force: false);
    if (start >= end) return false;
  }
  return false;
}

({int length, bool replaced}) _annotationDeleteCoverage(
  Delta edit,
  int start,
  int end,
) {
  var offset = 0;
  var length = 0;
  var replaced = false;
  var precededByInsert = false;
  for (final op in edit.operations) {
    if (offset >= end) break;
    if (op.isInsert) {
      precededByInsert = true;
      continue;
    }
    final next = offset + op.length!;
    if (op.isDelete && next > start) {
      length += next.clamp(start, end) - offset.clamp(start, end);
      replaced |= precededByInsert;
    }
    precededByInsert = false;
    offset = next;
  }
  return (length: length, replaced: replaced);
}

Future<void> _checkGenerationTargets(
  DatabaseExecutor tx,
  int noteId,
  String delta,
) async {
  final rows = await tx.query(
    'note_generations',
    where: "note_id=? AND status='running'",
    whereArgs: [noteId],
  );
  if (rows.isEmpty) return;
  final ops = noteOperations(delta);
  for (final row in rows) {
    if (matchingGenerationBlock(
          ops,
          row['block_id'] as String,
          row['revision'] as int,
        ) <
        0) {
      await tx.update(
        'note_generations',
        {'status': 'superseded'},
        where: 'operation_id=?',
        whereArgs: [row['operation_id']],
      );
    }
  }
}

Map<String, Object?> _anchor(String text, int start, int end) => {
  'start': start,
  'end': end,
  'quote': text.substring(start, end),
  'detached': 0,
  'prefix': text.substring((start - 24).clamp(0, start), start),
  'suffix': text.substring(end, (end + 24).clamp(end, text.length)),
};

typedef EditorReceipt = ({Note note, int ackSeq});

extension NoteEditorStore on DatabaseService {
  Future<T> editorTransaction<T>(
    Future<T> Function(Transaction, String?) fn,
  ) async {
    final revisions = CapabilityCloudSync.instance.emailSessionRevision,
        revision = revisions.value;
    final scope = await DatabaseService.currentPrivateNoteScope();
    final db = await database;
    return db.transaction((tx) async {
      if (revisions.value != revision) throw StateError('账号已切换');
      final value = await fn(tx, scope);
      if (revisions.value != revision) throw StateError('账号已切换');
      return value;
    });
  }

  Future<Note> editorNote(DatabaseExecutor tx, int id, String? scope) async {
    final note = await _editorHistoryNote(tx, id, scope);
    if (!canOpenNoteEditor(note)) throw StateError('此笔记使用专用详情页');
    return note;
  }

  Future<EditorReceipt> saveEditorChange({
    required String draftKey,
    required int editSeq,
    required Note base,
    required String title,
    required String delta,
    String? paperJson,
    int? bookId,
    int? taskId,
    List<NoteAttachment> attachments = const [],
    List<NoteAnnotationEdit> annotationEdits = const [],
  }) {
    final ops = noteOperations(delta);
    final paper = paperJson ?? base.paperJson;
    final digest = sha256
        .convert(utf8.encode(jsonEncode([title, delta, if (paper.isNotEmpty) paper])))
        .toString();
    return editorTransaction((tx, scope) async {
      final receipts = await tx.query(
        'note_editor_drafts',
        where: 'draft_key=?',
        whereArgs: [draftKey],
      );
      final last = receipts.firstOrNull;
      final noteId = last?['note_id'] as int? ?? base.id;
      if (base.id != null && noteId != base.id) throw StateError('草稿身份已改变');
      final current = noteId == null
          ? null
          : await editorNote(tx, noteId, scope);
      if (last != null && editSeq <= (last['ack_seq'] as int)) {
        if (editSeq == last['ack_seq'] &&
            (digest != last['digest'] ||
                current!.updatedAt != last['revision'])) {
          throw StateError('保存序号已被使用或版本已改变');
        }
        return (note: current!, ackSeq: last['ack_seq'] as int);
      }
      if (editSeq < 1) throw ArgumentError.value(editSeq);
      final now = DateTime.now().toIso8601String();
      if (current == null &&
          !noteHasVisibleText(title) &&
          !noteHasBody(ops) &&
          attachments.isEmpty &&
          !NotePaper.decode(paper).hasInk) {
        return (note: base, ackSeq: editSeq);
      }
      if (current != null && current.paperJson != base.paperJson) {
        throw StateError('笔记的格式或批注已更新，请重新载入或另存草稿');
      }
      String? mergeSince;
      if (current != null &&
          (current.title != base.title ||
              current.contentDelta != base.contentDelta ||
              current.content != base.content)) {
        final rows = await tx.query(
          'learning_note_queue',
          columns: ['payload'],
          where: "note_id=? AND status='applied' AND applied_at>?",
          whereArgs: [noteId, base.updatedAt],
          orderBy: 'applied_at,receipt_id',
        );
        var check = (content: base.content, delta: base.contentDelta);
        final confirmed = await tx.query(
          'note_generations',
          columns: ['block_id', 'revision'],
          where: "note_id=? AND status='completed' AND account=?",
          whereArgs: [noteId, scope ?? '-'],
        );
        final baseline = noteOperations(base.contentDelta, base.content);
        final persisted = noteOperations(current.contentDelta, current.content);
        bool applied = false;
        for (final row in confirmed) {
          final block = row['block_id'] as String,
              revision = row['revision'] as int;
          final old = matchingGenerationBlock(baseline, block, revision);
          if (old < 0) continue;
          final replacement = persisted.where((op) {
            if (op['insert'] is! Map) return false;
            final data = noteEmbed(op['insert'] as Map).value;
            return data is Map &&
                data['blockId'] == block &&
                data['blockRevision'] == revision + 1;
          }).singleOrNull;
          if (replacement == null) continue;
          baseline[old] = replacement;
          final local = matchingGenerationBlock(ops, block, revision);
          if (local >= 0) {
            ops[local] = inheritNoteMediaLayout(ops[local], replacement);
          }
          applied = true;
        }
        if (applied) {
          check = (
            content: noteSummaryText(baseline),
            delta: jsonEncode(baseline),
          );
        }
        for (final row in rows) {
          final addition = LearningNoteDelta.fromJson(
            jsonDecode(row['payload'] as String) as Map<String, dynamic>,
          );
          check = addition.append(
            content: check.content,
            delta: check.delta,
            existing: true,
          );
        }
        if ((!applied && rows.isEmpty) ||
            current.title != base.title ||
            current.content != check.content ||
            current.contentDelta != check.delta) {
          throw StateError('笔记已被修改，请重新载入或另存草稿');
        }
        if (rows.isNotEmpty) mergeSince = base.updatedAt;
      }
      if (current == null && base.notebookId != null) {
        final rows = await tx.query(
          'notebooks',
          columns: ['id'],
          where: 'id=? AND is_deleted=0 AND is_archived=0',
          whereArgs: [base.notebookId],
        );
        if (rows.isEmpty) throw StateError('目标笔记本不可用');
      }
      final unchanged =
          current != null &&
          title == current.title &&
          paper == current.paperJson &&
          attachments.isEmpty &&
          jsonEncode(noteOperations(current.contentDelta, current.content)) ==
              jsonEncode(ops);
      final Note saved;
      if (unchanged) {
        saved = current;
      } else {
        int? target = base.notebookId;
        if (current == null && taskId != null) {
          if (scope == null) throw StateError('账号不可用');
          target = await _ensureTaskBook(tx, scope, taskId, target);
          await _rememberNotebook(tx, scope, taskId, target);
        }
        final note = (current ?? base).copyWith(
          notebookId: current?.notebookId ?? target,
          title: title,
          paperJson: paper,
          content: noteSummaryText(ops),
          contentDelta: jsonEncode(ops),
          updatedAt: now,
        );
        final archive =
            last == null ||
            last['revision'] != current?.updatedAt ||
            DateTime.now()
                    .difference(
                      DateTime.tryParse(current?.updatedAt ?? '') ??
                          DateTime(1970),
                    )
                    .inSeconds >=
                60;
        saved = (await _writeEditorSnapshot(
          tx,
          scope,
          note,
          newAttachments: attachments,
          autoNotebookBookId: bookId,
          learningNotesBaseline: mergeSince,
          archive: archive,
          annotationEdits: annotationEdits,
        )).$1;
      }
      await tx.insert('note_editor_drafts', {
        'draft_key': draftKey,
        'note_id': saved.id,
        'ack_seq': editSeq,
        'revision': saved.updatedAt,
        'digest': digest,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
      return (note: saved, ackSeq: editSeq);
    });
  }

  Future<List<Map<String, Object?>>> listComments(int noteId) =>
      editorTransaction((tx, scope) async {
        await editorNote(tx, noteId, scope);
        return tx.query(
          'note_comments',
          where: 'note_id=?',
          whereArgs: [noteId],
          orderBy: 'id',
        );
      });

  Future<int> addComment(
    int noteId, {
    required String baseRevision,
    required int start,
    required int end,
    required String quote,
    required String body,
    String blockId = '',
    NoteAttachment? audio,
    String? createdAt,
  }) => editorTransaction((tx, scope) async {
    final note = await editorNote(tx, noteId, scope);
    final text = noteSelectionText(
      noteOperations(note.contentDelta, note.content),
    );
    if (note.updatedAt != baseRevision ||
        start < 0 ||
        start >= end ||
        end > text.length ||
        text.substring(start, end) != quote) {
      throw StateError('选区已改变，请重新选择');
    }
    if (body.trim().isEmpty) throw ArgumentError('批注不能为空');
    if (audio != null) {
      if (audio.kind != 'audio' || !audio.isInline || audio.noteId != null) {
        throw ArgumentError('批注录音无效');
      }
      await tx.insert('note_attachments', audio.toMap(forNoteId: noteId));
    }
    return tx.insert('note_comments', {
      'note_id': noteId,
      'block_id': blockId,
      ..._anchor(text, start, end),
      'body': body.trim(),
      'updated_at': createdAt ?? DateTime.now().toIso8601String(),
    });
  });

  Future<void> updateComment(
    int noteId,
    int id,
    String body, {
    String? expectedUpdatedAt,
    bool requireMatch=false,
  }) async {
    if (body.trim().isEmpty) throw ArgumentError('批注不能为空');
    await editorTransaction((tx, scope) async {
      await editorNote(tx, noteId, scope);
      final changed = await tx.update(
        'note_comments',
        {'body': body.trim(), 'updated_at': DateTime.now().toIso8601String()},
        where: expectedUpdatedAt == null
            ? 'id=? AND note_id=?'
            : 'id=? AND note_id=? AND updated_at=?',
        whereArgs: [id, noteId, ?expectedUpdatedAt],
      );
      if (changed != 1 && (expectedUpdatedAt == null || requireMatch)) {
        throw StateError('批注不存在');
      }
    });
  }

  Future<void> removeComment(int noteId, int id,{String? expectedUpdatedAt}) =>
      editorTransaction((tx, scope) async {
        await editorNote(tx, noteId, scope);
        final removed=await tx.delete(
          'note_comments',
          where: expectedUpdatedAt==null?'id=? AND note_id=?':'id=? AND note_id=? AND updated_at=?',
          whereArgs: [id, noteId, ?expectedUpdatedAt],
        );
        if(expectedUpdatedAt!=null&&removed!=1)throw StateError('评论已变化，请重新读取。');
      });

  Future<({Note parent, Note target})> insertPageLink(
    int? parentId, {
    String? newDraftKey,
    int? notebookId,
    int? bookId,
    int? taskId,
    int ackSeq = 0,
    required String baseRevision,
    required int offset,
    int? targetId,
    String title = '未命名笔记',
  }) => editorTransaction((tx, scope) async {
    final Note parent;
    if (parentId == null) {
      if (newDraftKey == null || newDraftKey.isEmpty) {
        throw ArgumentError('缺少父笔记草稿身份');
      }
      if ((await tx.query(
        'note_editor_drafts',
        where: 'draft_key=?',
        whereArgs: [newDraftKey],
      )).isNotEmpty) {
        throw StateError('父草稿已保存，请重新打开');
      }
      if (taskId != null) {
        if (scope == null) throw StateError('账号不可用');
        notebookId = await _ensureTaskBook(tx, scope, taskId, notebookId);
        await _rememberNotebook(tx, scope, taskId, notebookId!);
      }
      if (notebookId != null &&
          (await tx.query(
            'notebooks',
            columns: ['id'],
            where: 'id=? AND is_deleted=0 AND is_archived=0',
            whereArgs: [notebookId],
          )).isEmpty) {
        throw StateError('目标笔记本不可用');
      }
      parent = (await _writeEditorSnapshot(
        tx,
        scope,
        Note(
          type: 'text',
          notebookId: notebookId,
          createdAt: baseRevision,
          updatedAt: baseRevision,
        ),
        autoNotebookBookId: bookId,
      )).$1;
    } else {
      parent = await editorNote(tx, parentId, scope);
    }
    if (parent.updatedAt != baseRevision) throw StateError('父笔记已改变');
    final ops = noteOperations(parent.contentDelta, parent.content);
    final now = DateTime.now().toIso8601String();
    final Note target;
    if (targetId != null) {
      if (targetId == parentId) throw ArgumentError('不能链接当前页面');
      target = await _editorHistoryNote(tx, targetId, scope);
      if (target.privateAccountScope != parent.privateAccountScope &&
          target.privateAccountScope.isNotEmpty) {
        throw StateError('不可引用其他范围的页面');
      }
    } else {
      target = (await _writeEditorSnapshot(
        tx,
        scope,
        Note(
          type: 'text',
          title: title,
          notebookId: parent.notebookId,
          privateAccountScope: parent.privateAccountScope,
          createdAt: now,
          updatedAt: now,
        ),
      )).$1;
      await tx.insert('note_child_pages', {
        'parent_id': parent.id,
        'child_id': target.id,
      });
    }
    final updated = insertNoteOp(ops, offset, {
      'insert': target.title.isEmpty ? '未命名笔记' : target.title,
      'attributes': {'link': 'note://${target.id}'},
    });
    final saved = (await _writeEditorSnapshot(
      tx,
      scope,
      parent.copyWith(
        contentDelta: jsonEncode(updated),
        content: noteSummaryText(updated),
        updatedAt: now,
      ),
    )).$1;
    if (parentId == null) {
      await tx.insert('note_editor_drafts', {
        'draft_key': newDraftKey,
        'note_id': saved.id,
        'ack_seq': ackSeq,
        'revision': saved.updatedAt,
        'digest': '',
      });
    }
    return (parent: saved, target: target);
  });

  Future<Note> commitGeneration(
    int noteId,
    String id,
    NoteAttachment resource,
    NoteOp replacement,
  ) => editorTransaction((tx, scope) async {
    final note = await editorNote(tx, noteId, scope);
    final rows = await tx.query(
      'note_generations',
      where: "operation_id=? AND note_id=? AND account=? AND status='running'",
      whereArgs: [id, noteId, scope ?? '-'],
    );
    if (rows.isEmpty) throw StateError('生成操作已失效');
    final op = rows.single;
    final ops = noteOperations(note.contentDelta, note.content);
    final i = matchingGenerationBlock(
      ops,
      op['block_id'] as String,
      op['revision'] as int,
    );
    if (i < 0) throw StateError('目标块已被移除或替换');
    final result = noteEmbed(replacement['insert'] as Map).value;
    if (result is! Map ||
        result['blockId'] != op['block_id'] ||
        result['blockRevision'] != (op['revision'] as int) + 1 ||
        result['relativePath'] != resource.relativePath) {
      throw StateError('生成成果和目标块不匹配');
    }
    ops[i] = inheritNoteMediaLayout(ops[i], replacement);
    await tx.update(
      'note_generations',
      {'status': 'completed'},
      where: 'operation_id=?',
      whereArgs: [id],
    );
    return (await _writeEditorSnapshot(
      tx,
      scope,
      note.copyWith(
        contentDelta: jsonEncode(ops),
        content: noteSummaryText(ops),
        updatedAt: DateTime.now().toIso8601String(),
      ),
      newAttachments: [resource],
    )).$1;
  });
}
