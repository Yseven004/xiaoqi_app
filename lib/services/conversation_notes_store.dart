part of 'database_service.dart';

Future<void> _createConversationNotesTables(DatabaseExecutor db) async {
  await db.execute('''
    CREATE TABLE IF NOT EXISTS conversation_note_operations (
      scope TEXT NOT NULL,
      conversation_id TEXT NOT NULL,
      operation_id TEXT NOT NULL,
      digest TEXT NOT NULL,
      result TEXT NOT NULL,
      PRIMARY KEY (scope, conversation_id, operation_id)
    )
  ''');
  await db.execute('''
    CREATE TABLE IF NOT EXISTS conversation_note_permissions (
      scope TEXT NOT NULL,
      conversation_id TEXT NOT NULL,
      note_id INTEGER NOT NULL,
      PRIMARY KEY (scope, conversation_id, note_id)
    )
  ''');
  await db.execute('''
    CREATE TABLE IF NOT EXISTS conversation_note_skipped_topics (
      scope TEXT NOT NULL,
      conversation_id TEXT NOT NULL,
      topic TEXT NOT NULL,
      PRIMARY KEY (scope, conversation_id, topic)
    )
  ''');
  await db.execute('''
    CREATE TABLE IF NOT EXISTS conversation_note_notebooks (
      scope TEXT NOT NULL,
      purpose TEXT NOT NULL,
      notebook_id INTEGER PRIMARY KEY
    )
  ''');
  await db.execute('''
    CREATE INDEX IF NOT EXISTS idx_conversation_note_notebooks_scope_purpose
    ON conversation_note_notebooks (scope, purpose)
  ''');
}

enum ConversationNoteConfirmation { allow, deny, skip }

/// Constructed only by the native confirmation and artifact handlers.
class ConversationNoteMedia {
  const ConversationNoteMedia({required this.attachment, this.block});

  final NoteAttachment attachment;
  final NoteOp? block;
}

class ConversationNoteConfirmationRequired implements Exception {
  const ConversationNoteConfirmationRequired(this.action, this.target);

  final String action;
  final Map<String, Object?> target;
}

class ConversationNotesService {
  ConversationNotesService() : _db = DatabaseService();

  final DatabaseService _db;

  /// Use the same operation key as note edits. Check before downloading an
  /// image, then commit the receipt together with the notebook update. A
  /// concurrent duplicate rolls back the update and discards its staged file.
  Future<Map<String, dynamic>> setCover({
    required String conversationId,
    required String operationId,
    required String expectedAccountScope,
    required int notebookId,
    required String artifactTask,
    required String artifactId,
    required Future<Uint8List> Function() download,
    required bool Function() isCurrent,
  }) async {
    if ([
      conversationId,
      operationId,
      artifactTask,
      artifactId,
    ].any((s) => s.trim().isEmpty)) {
      throw const FormatException('笔记本封面缺少原始操作信息');
    }
    final digest = sha256
        .convert(
          utf8.encode(
            jsonEncode(['set_cover', notebookId, artifactTask, artifactId]),
          ),
        )
        .toString();
    void check(String? scope) {
      if (scope != expectedAccountScope || !isCurrent()) {
        throw StateError('封面操作已停止或账号已切换');
      }
    }

    Future<Map<String, dynamic>?> previous() =>
        _db.editorTransaction((tx, scope) {
          check(scope);
          return _operationResult(
            tx,
            expectedAccountScope,
            conversationId,
            operationId,
            digest,
          );
        });
    final saved = await previous();
    if (saved != null) return saved;
    final bytes = await download();
    check(await DatabaseService.currentPrivateNoteScope());
    late Map<String, dynamic> result;
    try {
      await _db._saveNotebookIdentity(
        notebookId,
        coverImage: bytes,
        onSave: (tx, scope, notebook) async {
          check(scope);
          result = {'ok': true, 'notebook': notebook.name, 'status': 'saved'};
          await _saveOperation(
            tx,
            scope,
            conversationId,
            operationId,
            digest,
            result,
          );
          check(scope);
        },
      );
    } on DatabaseException {
      final concurrent = await previous();
      if (concurrent == null) rethrow;
      return concurrent;
    }
    return result;
  }

  Future<Map<String, dynamic>> run(
    Map<String, dynamic> request, {
    required String conversationId,
    required String expectedAccountScope,
    int? learningTaskId,
    bool explicitRequest = false,
    bool pickedNotebook = false,
    ConversationNoteConfirmation? confirmation,
    Map<String, dynamic>? originalRequest,
    List<ConversationNoteMedia> attachments = const [],
    MeasuredInk? measuredInk,
    bool receiptOnly=false,
    Map<String,dynamic>? review,
  }) => _db.editorTransaction((tx, activeScope) async {
    if (activeScope == null || activeScope != expectedAccountScope) {
      throw StateError('账号已切换');
    }
    if (conversationId.trim().isEmpty) throw StateError('聊天身份不可用');

    final input = _ConversationNoteInput(request);
    final scope = activeScope;
    final action = input.string('action', limit: 24);
    switch (action) {
      case 'search':
        return _search(tx, scope, input);
      case 'notebooks':
        final notebooks = await _notebooks(tx, scope, learningTaskId);
        if (learningTaskId != null) {
          final destination = await _destination(
            tx,
            scope,
            null,
            learningTaskId,
            conversationId,
          );
          notebooks['task_notebook_id'] = destination.id;
          notebooks['task_title'] = destination.name;
        }
        return notebooks;
      case 'read':
        final note = await _activeNote(
          tx,
          scope,
          input.id('note_id'),
          editable: false,
        );
        return {'note': _describe(note, includeBody: true)};
      case 'check_topic':
        return {
          'skipped': await _wasSkipped(
            tx,
            scope,
            conversationId,
            input.topic(),
          ),
        };
    }
    if (!const {
      'authorize',
      'create',
      'append',
      'replace',
      'rename',
      'move',
      'merge',
      'attach',
      'format','draw','layout_media','edit_figure','edit_table',
      'edit_element','edit_stroke','layout_figure',
    }.contains(action)) {
      throw const FormatException('笔记操作不受支持');
    }

    final operationId = input.string('operation_id', limit: 200);
    final digest = sha256
        .convert(
          utf8.encode(jsonEncode([originalRequest ?? request, learningTaskId])),
        )
        .toString();
    final previous = await _operationResult(
      tx,
      scope,
      conversationId,
      operationId,
      digest,
    );
    if (previous != null) return previous;
    if(receiptOnly)return {'status':'not_started'};

    final result = await _write(
      tx,
      scope,
      conversationId,
      action,
      input,
      learningTaskId,
      explicitRequest,
      pickedNotebook || (originalRequest ?? request)['notebook_id'] != null,
      confirmation,
      attachments,
      measuredInk,
    );
    if(action=='create'&&review!=null&&result['status']=='saved')result['visual_review']=review;
    await _saveOperation(
      tx,
      scope,
      conversationId,
      operationId,
      digest,
      result,
    );
    return result;
  });

  Future<Map<String, dynamic>?> _operationResult(
    Transaction tx,
    String scope,
    String conversationId,
    String operationId,
    String digest,
  ) async {
    final previous = await tx.query(
      'conversation_note_operations',
      columns: ['digest', 'result'],
      where: 'scope = ? AND conversation_id = ? AND operation_id = ?',
      whereArgs: [scope, conversationId, operationId],
    );
    if (previous.isEmpty) return null;
    final saved = previous.single;
    if (saved['digest'] != digest) throw StateError('笔记操作标识已使用');
    return {
      ...jsonDecode(saved['result'] as String) as Map<String, dynamic>,
      'replayed': true,
    };
  }

  Future<void> _saveOperation(
    Transaction tx,
    String scope,
    String conversationId,
    String operationId,
    String digest,
    Map<String, dynamic> result,
  ) async {
    await tx.insert('conversation_note_operations', {
      'scope': scope,
      'conversation_id': conversationId,
      'operation_id': operationId,
      'digest': digest,
      'result': jsonEncode(result),
    });
  }

  Future<Map<String, dynamic>> _search(
    Transaction tx,
    String scope,
    _ConversationNoteInput input,
  ) async {
    final query = input.optionalString('query', limit: 240) ?? '';
    final needle = query
        .replaceAll(r'\', r'\\')
        .replaceAll('%', r'\%')
        .replaceAll('_', r'\_');
    final notebookId = input.optionalId('notebook_id');
    final rows = await tx.rawQuery(
      '''
      SELECT n.* FROM notes n
      JOIN notebooks b ON b.id = n.notebook_id
      WHERE ${DatabaseService.visibleNote('n')}
      AND n.is_deleted = 0 AND b.is_deleted = 0 AND b.is_archived = 0
      AND NOT EXISTS (
        SELECT 1 FROM conversation_note_notebooks cb
        WHERE cb.notebook_id = b.id AND cb.scope != ?
      )
      ${notebookId == null ? '' : 'AND b.id = ?'}
      AND (n.title LIKE ? ESCAPE '\\' OR n.content LIKE ? ESCAPE '\\'
           OR n.book_name LIKE ? ESCAPE '\\')
      ORDER BY CASE WHEN n.title LIKE ? ESCAPE '\\' THEN 0 ELSE 1 END,
               n.updated_at DESC, n.id DESC
      LIMIT 20
    ''',
      [
        scope,
        scope,
        ?notebookId,
        '%$needle%',
        '%$needle%',
        '%$needle%',
        '%$needle%',
      ],
    );
    return {
      'notes': [
        for (final note in rows.map(Note.fromMap))
          if (note.title.trim().isNotEmpty || note.content.trim().isNotEmpty)
            _describe(note),
      ],
    };
  }

  Future<Map<String, dynamic>> _notebooks(
    Transaction tx,
    String scope,
    int? taskId,
  ) async {
    if (taskId != null) {
      await _taskName(tx, scope, taskId);
      return {
        'notebooks': [
          for (final book in await _taskBooks(tx, scope, taskId))
            {'id': book.id, 'name': book.name, 'is_default': false},
        ],
      };
    }
    final rows = await tx.rawQuery(
      '''
      SELECT b.id, b.name, b.is_default FROM notebooks b
      WHERE b.is_deleted = 0 AND b.is_archived = 0
      AND NOT EXISTS (
        SELECT 1 FROM conversation_note_notebooks cb
        WHERE cb.notebook_id = b.id AND cb.scope != ?
      )
      ORDER BY b.is_default DESC, b.name COLLATE NOCASE, b.id
    ''',
      [scope],
    );
    return {
      'notebooks': [
        for (final row in rows) {...row, 'is_default': row['is_default'] == 1},
      ],
    };
  }

  Future<Map<String, dynamic>> _write(
    Transaction tx,
    String scope,
    String conversationId,
    String action,
    _ConversationNoteInput input,
    int? learningTaskId,
    bool explicitRequest,
    bool rememberChoice,
    ConversationNoteConfirmation? confirmation,
    List<ConversationNoteMedia> attachments,
    MeasuredInk? measuredInk,
  ) async {
    if (action == 'create' || action == 'merge') {
      final title = input.string('title', limit: 160);
      final destination = await _destination(
        tx,
        scope,
        input.optionalId('notebook_id'),
        learningTaskId,
        conversationId,
        resetChoice: rememberChoice && input.optionalId('notebook_id') == null,
      );
      final isMerge = action == 'merge';
      final sources = isMerge
          ? [
              for (final id in input.ids('source_note_ids'))
                await _activeNote(tx, scope, id),
            ]
          : const <Note>[];
      final topic = input.topic(fallback: title);
      if (!isMerge &&
          confirmation == null &&
          !explicitRequest &&
          await _wasSkipped(tx, scope, conversationId, topic)) {
        return {'status': 'skipped'};
      }
      final directCreate = explicitRequest && !isMerge &&
          (input.value['blocks']!=null || input.value['body']?.toString().trim().isNotEmpty==true) &&
          confirmation == null && destination.purpose != 'choose';
      if (!directCreate && confirmation != ConversationNoteConfirmation.allow) {
        if (confirmation == null) {
          throw ConversationNoteConfirmationRequired(action, {
            'title': title,
            'notebook_id': destination.id,
            'notebook_name': destination.name,
            if (destination.purpose == 'choose') 'choose_notebook': true,
            if (destination.id == null &&
                destination.purpose != null &&
                destination.purpose != 'choose')
              'creates_task_notebook': true,
            if (isMerge) 'sources': sources.map(_describe).toList(),
          });
        }
        if (confirmation == ConversationNoteConfirmation.skip && !isMerge) {
          await _skip(tx, scope, conversationId, topic);
        }
        return {'status': 'cancelled'};
      }
      final sourceDisposition = isMerge
          ? input.string('source_disposition', limit: 16)
          : 'keep';
      if (!const {'keep', 'archive'}.contains(sourceDisposition)) {
        throw const FormatException('请选择合并后原笔记的去向');
      }
      if (destination.purpose == 'choose') throw StateError('请重新选择笔记本');
      final notebookId = learningTaskId != null
          ? await _ensureTaskBook(tx, scope, learningTaskId, destination.id)
          : destination.id ?? await _db._defaultNotebookId(tx);
      if (learningTaskId != null) {
        await _rememberNotebook(tx, scope, learningTaskId, notebookId);
      }
      if (rememberChoice) {
        await _rememberNotebook(
          tx,
          scope,
          learningTaskId ?? 0,
          notebookId,
          conversation: conversationId,
        );
      }
      final composed = !isMerge && input.value['blocks'] != null
          ? layoutNote(input.value) : null;
      final content = composed?.ops ?? input.body(required: isMerge, includeTable: false);
      final retainedMedia = <NoteAttachment>[];
      if (isMerge) {
        await _preserveSourceMedia(tx, sources, content, retainedMedia);
      }
      _appendAttachments(content, attachments);
      final now = DateTime.now().toIso8601String();
      final saved = await _db._writeEditorSnapshot(
        tx,
        scope,
        Note(
          notebookId: notebookId,
          type: 'text',
          title: title,
          content: noteSummaryText(content),
          contentDelta: jsonEncode(content),
          paperJson: composed?.paper.encode() ?? '',
          sourceType: 'text_note',
          createdAt: now,
          updatedAt: now,
          privateAccountScope: scope,
        ),
        newAttachments: [
          ...retainedMedia,
          for (final item in attachments) item.attachment,
        ],
      );
      for (final source in sources) {
        await _copySourceReferences(tx, source.id!, saved.$1.id!);
      }
      if (isMerge && sourceDisposition == 'archive') {
        final archiveId = await _managedNotebook(
          tx,
          scope,
          'merged_archive',
          '已归档的原笔记',
          archive: true,
        );
        for (final note in sources) {
          await tx.update(
            'notes',
            {'notebook_id': archiveId, 'updated_at': now},
            where: 'id = ?',
            whereArgs: [note.id],
          );
          await _db._touchNotebook(tx, note.notebookId, now);
        }
        await _db._touchNotebook(tx, archiveId, now);
      }
      await _grant(tx, scope, conversationId, saved.$1.id!);
      return {'status':'saved','note':_describe(saved.$1),'notebook_name':destination.name};
    }

    final note = await _activeNote(
      tx,
      scope,
      input.id('note_id'),
      editable: action != 'rename' && action != 'move',
    );
    final expectedRevision = input.optionalString('revision', limit: 80);
    if (expectedRevision != null && expectedRevision != note.updatedAt) {
      throw StateError('笔记刚有更新，请重新查看后操作');
    }
    final elementEdit=const {'format','draw','layout_media','edit_figure','edit_table','edit_element','edit_stroke','layout_figure'}.contains(action);
    if(action=='edit_element'||action=='edit_stroke'||action=='draw'){
      checkNoteCanvas(input.value);
    }
    if (elementEdit && expectedRevision==null) {
      throw const FormatException('请先读取笔记并带上 revision，避免修改已变动的位置');
    }
    final authRequired = switch (action) {
      'authorize' || 'replace' || 'edit_table' || 'edit_figure' => true,
      'edit_element'||'edit_stroke'=>replacesNoteContent(input.value)||
        !explicitRequest&&!await _isGranted(tx,scope,conversationId,note.id!),
      // The action widget stages the authorized bytes only after this
      // preflight. Do not acknowledge an attachment before it exists.
      'attach' => input.value['table_rows']==null || !explicitRequest,
      'append'||'format'||'draw'||'layout_media'||'layout_figure' => !explicitRequest &&
         !await _isGranted(tx,scope,conversationId,note.id!),
      _ => !explicitRequest,
    };
    if ((authRequired && confirmation == null) ||
        confirmation == ConversationNoteConfirmation.deny ||
        confirmation == ConversationNoteConfirmation.skip) {
      final topic = input.topic(fallback: note.title);
      if (confirmation == null) {
        if (action != 'attach' &&
            !explicitRequest &&
            await _wasSkipped(tx, scope, conversationId, topic)) {
          return {'status': 'skipped'};
        }
        throw ConversationNoteConfirmationRequired(action, {
          'note_id': note.id,
          'title': noteListText(note).title,
          'notebook_id': note.notebookId,
        });
      }
      if (confirmation == ConversationNoteConfirmation.skip) {
        await _skip(tx, scope, conversationId, topic);
      }
      return {'status': 'cancelled'};
    }
    if (confirmation == ConversationNoteConfirmation.allow &&
        (action == 'authorize' || action == 'append' || action == 'replace')) {
      await _grant(tx, scope, conversationId, note.id!);
    }
    if (action == 'authorize') {
      return {'status': 'approved', 'note': _describe(note)};
    }

    final now = DateTime.now().toIso8601String();
    if (action == 'move') {
      final notebookId = input.id('notebook_id');
      return {
        'status': 'saved',
        'note': _describe(
          await _db._moveNoteToNotebook(tx, note.id!, notebookId, scope),
        ),
      };
    }
    final newTitle = action == 'rename'
        ? input.string('title', limit: 160)
        : note.title;
    if (action == 'rename' && !canOpenNoteEditor(note)) {
      await tx.update(
        'notes',
        {'title': newTitle, 'updated_at': now},
        where: 'id = ?',
        whereArgs: [note.id],
      );
      await _db._touchNotebook(tx, note.notebookId, now);
      return {
        'status': 'saved',
        'note': _describe(note.copyWith(title: newTitle, updatedAt: now)),
      };
    }
    final current = noteOperations(note.contentDelta, note.content);
    final List<NoteOp> updated;
    var paper=NotePaper.decode(note.paperJson);
    switch (action) {
      case 'edit_stroke':
      case 'draw' when input.value['strokes']!=null:
        updated=current;
        paper=await editPageInk(paper,input.value,measured:measuredInk);
      case 'format'||'draw'||'layout_media'||'edit_figure'||'edit_table'||'edit_element'||'layout_figure':
        final changed=updateNoteElement(current,paper,input.value);
        updated=changed.ops;
        paper=changed.paper;
      case 'append':
        final addition=input.value['blocks']==null?null:layoutNote(input.value,existing:paper);
        paper=addition?.paper??paper;
        updated = [
          ...current,
          ...?addition?.ops,
          if(addition==null)...input.body(required: true, includeTable: false),
        ];
      case 'replace':
        updated = _replaceText(
          current,
          input.exactText('old_text', limit: 4000, required: true),
          input.exactText('new_text', limit: 12000),
        );
      case 'attach':
        final tableRows = input.value['table_rows'];
        if (tableRows == null && attachments.isEmpty) {
          throw const FormatException('请选择要写入笔记的成品');
        }
        final addition = input.body(required: false);
        _appendAttachments(addition, attachments);
        final anchor = input.optionalString('after_text', limit: 1000);
        updated = anchor == null || anchor.isEmpty
            ? [...current, ...addition]
            : _insertAfterParagraph(current, addition, anchor);
      default:
        updated = current;
    }
    final saved = await _db._writeEditorSnapshot(
      tx,
      scope,
      note.copyWith(
        title: newTitle,
        paperJson:paper.encode(),
        content: action == 'rename' ? note.content : noteSummaryText(updated),
        contentDelta: action == 'rename'
            ? note.contentDelta
            : jsonEncode(updated),
        updatedAt: now,
      ),
      newAttachments: [
        if (action == 'attach')
          for (final item in attachments) item.attachment,
      ],
    );
    return {'status': 'saved', 'note': _describe(saved.$1)};
  }

  Future<Note> _activeNote(
    Transaction tx,
    String scope,
    int noteId, {
    bool editable = true,
  }) async {
    final note = editable
        ? await _db.editorNote(tx, noteId, scope)
        : await _db._editorHistoryNote(tx, noteId, scope);
    final notebooks = await tx.query(
      'notebooks',
      columns: ['is_deleted', 'is_archived'],
      where: 'id = ?',
      whereArgs: [note.notebookId],
    );
    if (notebooks.isEmpty ||
        notebooks.single['is_deleted'] == 1 ||
        notebooks.single['is_archived'] == 1) {
      throw StateError('笔记所在的笔记本已归档或删除');
    }
    return note;
  }

  Future<({int? id, String name, String? purpose})> _destination(
    Transaction tx,
    String scope,
    int? notebookId,
    int? taskId,
    String conversation, {
    bool resetChoice = false,
  }) async {
    final key = taskId ?? 0;
    final pinned = await tx.query(
      'notebook_targets',
      where: 'scope=? AND task_id=? AND conversation=?',
      whereArgs: [scope, key, conversation],
    );
    final explicit = notebookId != null;
    if (!resetChoice) notebookId ??= pinned.firstOrNull?['notebook_id'] as int?;
    if (taskId != null) {
      final title = await _taskName(tx, scope, taskId);
      final options = await _taskBooks(tx, scope, taskId);
      if (notebookId != null) {
        final found = options.where((b) => b.id == notebookId).firstOrNull;
        if (found != null) {
          return (id: found.id, name: found.name, purpose: null);
        }
        if (explicit) throw StateError('目标笔记本不在当前任务中，请重新选择');
        return (id: null, name: '原笔记本已不可用，请重新选择', purpose: 'choose');
      }
      if (options.isEmpty) {
        return (id: null, name: title, purpose: 'task:$taskId');
      }
      if (resetChoice) throw StateError('笔记本已变化，请重新选择');
      final last = await tx.query(
        'notebook_targets',
        where: "scope=? AND task_id=? AND conversation='' AND notebook_id=?",
        whereArgs: [scope, taskId, options.first.id],
      );
      if (options.length > 1 && last.isEmpty) {
        return (id: null, name: '请选择笔记本', purpose: 'choose');
      }
      return (id: options.first.id, name: options.first.name, purpose: null);
    }
    if (notebookId != null) {
      final rows = await tx.rawQuery(
        '''
        SELECT b.id, b.name FROM notebooks b
        WHERE b.id = ? AND b.is_deleted = 0 AND b.is_archived = 0
        AND NOT EXISTS (
          SELECT 1 FROM conversation_note_notebooks cb
          WHERE cb.notebook_id = b.id AND cb.scope != ?
        )
      ''',
        [notebookId, scope],
      );
      if (rows.isEmpty && !explicit) {
        return (id: null, name: '原笔记本已不可用，请重新选择', purpose: 'choose');
      }
      if (rows.isEmpty) throw StateError('目标笔记本不可用');
      return (
        id: notebookId,
        name: rows.single['name'] as String,
        purpose: null,
      );
    }
    final rows = await tx.query(
      'notebooks',
      columns: ['id', 'name'],
      where: 'is_default = 1 AND is_deleted = 0 AND is_archived = 0',
      orderBy: 'id',
      limit: 1,
    );
    return (
      id: rows.firstOrNull?['id'] as int?,
      name: rows.firstOrNull?['name'] as String? ?? '默认笔记本',
      purpose: null,
    );
  }

  Future<({int id, String name})?> _findManagedNotebook(
    Transaction tx,
    String scope,
    String purpose, {
    bool archive = false,
  }) async {
    final rows = await tx.rawQuery(
      '''
      SELECT b.id, b.name FROM conversation_note_notebooks cb
      JOIN notebooks b ON b.id = cb.notebook_id
      WHERE cb.scope = ? AND cb.purpose = ? AND b.is_deleted = 0 AND b.is_archived = ?
      ORDER BY b.id DESC LIMIT 1
    ''',
      [scope, purpose, archive ? 1 : 0],
    );
    if (rows.isEmpty) return null;
    return (id: rows.single['id'] as int, name: rows.single['name'] as String);
  }

  Future<int> _managedNotebook(
    Transaction tx,
    String scope,
    String purpose,
    String name, {
    bool archive = false,
  }) async {
    final found = await _findManagedNotebook(
      tx,
      scope,
      purpose,
      archive: archive,
    );
    if (found != null) return found.id;
    final now = DateTime.now().toIso8601String();
    final id = await tx.insert('notebooks', {
      'name': name,
      'is_archived': archive ? 1 : 0,
      'created_at': now,
      'updated_at': now,
    });
    await tx.insert('conversation_note_notebooks', {
      'scope': scope,
      'purpose': purpose,
      'notebook_id': id,
    });
    return id;
  }

  Future<void> _copySourceReferences(
    Transaction tx,
    int origin,
    int dest,
  ) async {
    for (final table in ['note_chat_sources', 'note_book_references']) {
      final rows = await tx.query(
        table,
        where: 'note_id = ?',
        whereArgs: [origin],
      );
      for (final row in rows) {
        final copy = Map<String, Object?>.from(row)
          ..remove('id')
          ..['note_id'] = dest;
        if (table == 'note_book_references') {
          copy['is_primary'] = 0;
          copy['is_manual'] = 1;
        }
        await tx.insert(
          table,
          copy,
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
      }
    }
  }

  Future<void> _preserveSourceMedia(
    Transaction tx,
    List<Note> sources,
    List<NoteOp> content,
    List<NoteAttachment> media,
  ) async {
    final seen = <String>{};
    for (final source in sources) {
      final rows = await tx.query(
        'note_attachments',
        where: 'note_id = ?',
        whereArgs: [source.id],
        orderBy: 'position, id',
      );
      final byPath = {
        for (final row in rows)
          row['relative_path'] as String: NoteAttachment.fromMap(row),
      };
      for (final op in noteOperations(source.contentDelta, source.content)) {
        if (op['insert'] case final Map insert) {
          final embed = noteEmbed(insert);
          if (embed.value case final Map data
              when data['relativePath'] is String) {
            final path = data['relativePath'] as String;
            final attachment = byPath[path];
            if (attachment == null) {
              throw StateError('原笔记的附件记录缺失，无法完整合并');
            }
            if (!seen.add(path)) continue;
            media.add(
              NoteAttachment(
                name: attachment.name,
                relativePath: attachment.relativePath,
                kind: attachment.kind,
                mimeType: attachment.mimeType,
                isInline: true,
                position: media.length,
                createdAt: attachment.createdAt,
              ),
            );
            content.addAll([
              op,
              {'insert': '\n'},
            ]);
          } else if (const {
            'pi_note_table',
            'pi_note_media_link',
            'pi_note_visualization',
            'image',
            'video',
            'audio',
          }.contains(embed.key)) {
            content.addAll([
              op,
              {'insert': '\n'},
            ]);
          }
        }
      }
      for (final attachment in byPath.values) {
        if (!seen.add(attachment.relativePath)) continue;
        media.add(
          NoteAttachment(
            name: attachment.name,
            relativePath: attachment.relativePath,
            kind: attachment.kind,
            mimeType: attachment.mimeType,
            isInline: attachment.isInline,
            position: media.length,
            createdAt: attachment.createdAt,
          ),
        );
      }
    }
  }

  static void _appendAttachments(
    List<NoteOp> content,
    List<ConversationNoteMedia> attachments,
  ) {
    for (final item in attachments) {
      final a = item.attachment;
      final block=item.block ?? {
              'insert': {
                'note_attachment': jsonEncode({
                  'name': a.name,
                  'kind': a.kind,
                  'relativePath': a.relativePath,
                  'mimeType': a.mimeType,
                  'blockId':CapabilityCloudSync.newTaskId(),
                }),
              },
            };
      content.add(const ['image','video','visualization'].contains(a.kind)
          ?withNoteMediaFields(block,{'mediaAlignment':'center'}):block);
      content.add({'insert': '\n'});
    }
  }

  static Future<bool> _isGranted(
    Transaction tx,
    String scope,
    String conversationId,
    int noteId,
  ) async => (await tx.query(
    'conversation_note_permissions',
    columns: ['note_id'],
    where: 'scope = ? AND conversation_id = ? AND note_id = ?',
    whereArgs: [scope, conversationId, noteId],
    limit: 1,
  )).isNotEmpty;

  static Future<void> _grant(
    Transaction tx,
    String scope,
    String conversationId,
    int noteId,
  ) async {
    await tx.insert('conversation_note_permissions', {
      'scope': scope,
      'conversation_id': conversationId,
      'note_id': noteId,
    }, conflictAlgorithm: ConflictAlgorithm.ignore);
  }

  static Future<bool> _wasSkipped(
    Transaction tx,
    String scope,
    String conversationId,
    String topic,
  ) async => (await tx.query(
    'conversation_note_skipped_topics',
    columns: ['topic'],
    where: 'scope = ? AND conversation_id = ? AND topic = ?',
    whereArgs: [scope, conversationId, topic],
    limit: 1,
  )).isNotEmpty;

  static Future<void> _skip(
    Transaction tx,
    String scope,
    String conversationId,
    String topic,
  ) async {
    if (topic.isEmpty) return;
    await tx.insert('conversation_note_skipped_topics', {
      'scope': scope,
      'conversation_id': conversationId,
      'topic': topic,
    }, conflictAlgorithm: ConflictAlgorithm.ignore);
  }

  static Map<String, Object?> _describe(Note note, {bool includeBody = false}) {
    final preview = noteListText(note).preview;
    final body = note.content;
    const maxBody = 32000;
    return {
      'id': note.id,
      'title': noteListText(note).title,
      'notebook_id': note.notebookId,
      'revision': note.updatedAt,
      'preview': preview.length <= 240 ? preview : preview.substring(0, 240),
      if (includeBody)
        'body': body.length <= maxBody ? body : body.substring(0, maxBody),
      if (includeBody && body.length > maxBody) 'body_truncated': true,
      if(includeBody && canOpenNoteEditor(note)) ...{
        'paper_width':NotePaper.decode(note.paperJson).width,
        'title_color':inkHex(NotePaper.decode(note.paperJson).titleColor),
        'template':NotePaper.decode(note.paperJson).template?.name,
        'elements':describeNoteElements(noteOperations(note.contentDelta,note.content)),
      },
    };
  }
}

class _ConversationNoteInput {
  const _ConversationNoteInput(this.value);

  final Map<String, dynamic> value;
  String? optionalString(String key, {required int limit}) {
    final item = value[key];
    if (item == null) return null;
    if (item is! String || item.length > limit || item.contains('\u0000')) {
      throw FormatException('笔记参数无效 · $key');
    }
    return item.trim();
  }

  String string(String key, {required int limit}) {
    final item = optionalString(key, limit: limit);
    if (item == null || item.isEmpty) throw FormatException('缺少笔记参数 · $key');
    return item;
  }

  String exactText(String key, {required int limit, bool required = false}) {
    final item = value[key];
    if (item == null && !required) return '';
    if (item is! String ||
        (required && item.trim().isEmpty) ||
        item.length > limit ||
        item.contains('\u0000')) {
      throw FormatException('笔记参数无效 · $key');
    }
    return item;
  }

  int? optionalId(String key) {
    final item = value[key];
    if (item == null) return null;
    if (item is! int || item < 1) throw FormatException('笔记标识无效 · $key');
    return item;
  }

  int id(String key) =>
      optionalId(key) ?? (throw FormatException('缺少笔记标识 · $key'));

  List<int> ids(String key) {
    final raw = value[key];
    if (raw is! List ||
        raw.length < 2 ||
        raw.length > 20 ||
        raw.any((item) => item is! int || item < 1) ||
        raw.toSet().length != raw.length) {
      throw const FormatException('请选择两篇以上不同的原笔记');
    }
    return raw.cast<int>();
  }

  String topic({String? fallback}) =>
      (optionalString('topic', limit: 160) ?? fallback ?? '')
          .toLowerCase()
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();

  List<NoteOp> body({required bool required, bool includeTable = true}) {
    final text = optionalString('body', limit: 24000) ?? '';
    if (required && text.isEmpty) throw const FormatException('笔记正文不能为空');
    final ops = <NoteOp>[];
    final lineFormat = RegExp(r'^(#{1,3} |[-*] |\d+\. )');
    for (final line in text.split('\n')) {
      final marker = lineFormat.firstMatch(line)?.group(0);
      if (line.isNotEmpty) {
        ops.add({
          'insert': marker == null ? line : line.substring(marker.length),
        });
      }
      ops.add({
        'insert': '\n',
        if (marker != null)
          'attributes': {
            if (marker.startsWith('#'))
              'header': marker.length - 1
            else
              'list': marker.endsWith('. ') ? 'ordered' : 'bullet',
          },
      });
    }
    final rows = includeTable ? value['table_rows'] : null;
    if (rows != null) {
      if (rows is! List ||
          rows.isEmpty ||
          rows.length > 50 ||
          rows.any(
            (r) =>
                r is! List ||
                r.isEmpty ||
                r.length > 20 ||
                r.any((c) => c is! String || c.length > 2000),
          )) {
        throw const FormatException('笔记表格无效');
      }
      ops.addAll([
        NoteEditorTable.decode(rows).toInsert(),
        {'insert': '\n'},
      ]);
    }
    return ops;
  }
}

/// Replace one exact phrase across text runs, keeping all surrounding formatting
/// and embeds. Multiple matches require clarification from the caller.
List<NoteOp> _replaceText(List<NoteOp> ops, String oldText, String newText) {
  if (oldText.contains('\n') ||
      newText.contains('\n') ||
      oldText.contains('\uFFFC')) {
    throw const FormatException('请选择一段不跨块的原文');
  }
  final text = noteSelectionText(ops);
  final start = text.indexOf(oldText);
  if (start < 0 || text.indexOf(oldText, start + 1) >= 0) {
    throw StateError('找不到唯一匹配的原句，请提供更准确的原文');
  }
  final end = start + oldText.length;
  final out = <NoteOp>[];
  var offset = 0;
  for (final op in ops) {
    final insert = op['insert'];
    final length = insert is String ? insert.length : 1;
    final stop = offset + length;
    if (insert is String && offset < end && stop > start) {
      if (offset <= start) {
        final before = insert.substring(0, start - offset);
        if (before.isNotEmpty) out.add({...op, 'insert': before});
        if (newText.isNotEmpty) out.add({...op, 'insert': newText});
      }
      if (stop > end) {
        out.add({...op, 'insert': insert.substring(end - offset)});
      }
    } else {
      out.add(op);
    }
    offset = stop;
  }
  return out;
}

List<NoteOp> _insertAfterParagraph(
  List<NoteOp> ops,
  List<NoteOp> addition,
  String anchor,
) {
  final text = noteSelectionText(ops);
  final start = text.indexOf(anchor);
  if (start < 0 || text.indexOf(anchor, start + 1) >= 0) {
    throw StateError('找不到唯一匹配的插入位置');
  }
  final newline = text.indexOf('\n', start + anchor.length - 1);
  final after = newline < 0 ? text.length : newline + 1;
  final result = <NoteOp>[];
  var offset = 0;
  for (final op in ops) {
    final insert = op['insert'];
    final end = offset + (insert is String ? insert.length : 1);
    if (after > offset && after <= end && insert is String) {
      final split = after - offset;
      result.add({...op, 'insert': insert.substring(0, split)});
      result.addAll(addition);
      if (split < insert.length) {
        result.add({...op, 'insert': insert.substring(split)});
      }
    } else {
      result.add(op);
    }
    offset = end;
  }
  return result;
}
