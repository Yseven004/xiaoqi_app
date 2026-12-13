part of 'database_service.dart';

const piCoverNames = ['阅读', '观星', '探索', '飞行', '音乐', '绘画'];
final _piTopics = [
  RegExp('阅读|文学|诗|书|小说|语文|写作|历史'),
  RegExp('天文|宇宙|星|物理|太空|航天|夜空'),
  RegExp('探索|观察|科学|研究|自然|地理|植物|生物|实验|考察'),
  RegExp('旅行|旅游|飞行|航空|环球|游记|出行'),
  RegExp('音乐|乐理|乐器|钢琴|吉他|演奏|声乐|唱歌'),
  RegExp('绘画|素描|画|艺术|设计|美术|色彩|摄影'),
];
int matchPiCover(String title, [List<int> counts = const []]) {
  final match = _piTopics.indexWhere((pattern) => pattern.hasMatch(title));
  if (match >= 0) return match;
  return counts.isEmpty ? 0 : counts.indexOf(counts.reduce(min));
}

Future<String> _taskName(DatabaseExecutor tx, String scope, int taskId) async {
  final rows = await tx.rawQuery(
    '''SELECT t.title FROM learning_tasks t
    LEFT JOIN learning_task_management m ON m.task_id=t.id
    WHERE t.id=? AND t.scope=? AND COALESCE(m.removed,0)=0''',
    [taskId, scope],
  );
  if (rows.isEmpty) throw StateError('任务不可用，请重新选择');
  return rows.single['title'] as String;
}

Future<void> _rememberNotebook(
  DatabaseExecutor tx,
  String scope,
  int taskId,
  int id, {
  String conversation = '',
}) async {
  await tx.insert('notebook_targets', {
    'scope': scope,
    'task_id': taskId,
    'conversation': conversation,
    'notebook_id': id,
  }, conflictAlgorithm: ConflictAlgorithm.replace);
}

Future<List<Notebook>> _taskBooks(
  DatabaseExecutor tx,
  String scope,
  int taskId,
) async {
  final rows = await tx.rawQuery(
    '''SELECT b.* FROM notebooks b
    LEFT JOIN notebook_targets p ON p.scope=? AND p.task_id=b.task_id
      AND p.conversation='' AND p.notebook_id=b.id
    WHERE b.task_id=? AND b.is_deleted=0 AND b.is_archived=0
      AND NOT EXISTS (SELECT 1 FROM conversation_note_notebooks c WHERE c.notebook_id=b.id AND c.scope!=?)
    ORDER BY p.notebook_id IS NULL,b.updated_at DESC,b.id DESC''',
    [scope, taskId, scope],
  );
  return rows.map(Notebook.fromMap).toList();
}

Future<int> _ensureTaskBook(
  DatabaseExecutor tx,
  String scope,
  int taskId,
  int? chosen,
) async {
  final title = await _taskName(tx, scope, taskId);
  final books = await _taskBooks(tx, scope, taskId);
  if (chosen != null) {
    if (!books.any((book) => book.id == chosen)) {
      throw StateError('笔记本已移出当前任务，请重新选择');
    }
    return chosen;
  }
  if (books.isNotEmpty) return books.first.id!;
  final counts = List.filled(piCoverNames.length, 0);
  for (final row in await tx.rawQuery(
    """SELECT cover_index,COUNT(*) AS total FROM notebooks b
    WHERE is_deleted=0 AND cover_path='' AND NOT EXISTS(
    SELECT 1 FROM conversation_note_notebooks c WHERE c.notebook_id=b.id AND c.scope!=?) GROUP BY cover_index""",
    [scope],
  )) {
    final i = row['cover_index'] as int;
    if (i >= 0 && i < counts.length) counts[i] = row['total'] as int;
  }
  final now = DateTime.now().toIso8601String();
  final id = await tx.insert('notebooks', {
    'name': title,
    'task_id': taskId,
    'cover_index': matchPiCover(title, counts),
    'created_at': now,
    'updated_at': now,
  });
  await tx.insert('conversation_note_notebooks', {
    'scope': scope,
    'purpose': 'task:$taskId',
    'notebook_id': id,
  });
  return id;
}

extension TaskNotebooks on DatabaseService {
  // Prefer images, then local videos. Never open an editor per visible row.
  Future<Map<int, ({String path, bool video})>> notePreviewMedia(
    Iterable<int> noteIds,
  ) async {
    final ids = noteIds.toSet().toList();
    if (ids.isEmpty) return {};
    final db = await database;
    final scope = await DatabaseService.visibleNoteScope();
    final previews = <int, ({String path, bool video})>{};
    for (var start = 0; start < ids.length; start += 400) {
      final batch = ids.sublist(start, min(start + 400, ids.length));
      final rows = await db.rawQuery(
        """SELECT n.id, a.relative_path AS preview, a.kind FROM notes n
        JOIN note_attachments a ON a.id=(SELECT p.id FROM note_attachments p
          WHERE p.note_id=n.id AND p.kind IN ('image','video')
          ORDER BY p.kind='image' DESC,p.position,p.id LIMIT 1)
        WHERE n.id IN (${List.filled(batch.length, '?').join(',')})
        AND n.is_deleted=0 AND ${DatabaseService.visibleNote('n')} AND ${DatabaseService.activeNotebook('n')}""",
        [...batch, scope],
      );
      for (final row in rows) {
        if (row['preview'] case final String path) {
          previews[row['id'] as int] = (
            path: path,
            video: row['kind'] == 'video',
          );
        }
      }
    }
    return previews;
  }

  Future<int?> lastTaskNotebook(int taskId) =>
      editorTransaction((tx, scope) async {
        if (scope == null) throw StateError('账号已切换');
        await _taskName(tx, scope, taskId);
        final rows = await tx.rawQuery(
          """SELECT b.id FROM notebook_targets p JOIN notebooks b
    ON p.notebook_id=b.id AND b.task_id=p.task_id WHERE p.task_id=? AND p.scope=?
    AND p.conversation='' AND b.is_archived=0 AND b.is_deleted=0""",
          [taskId, scope],
        );
        return rows.firstOrNull?['id'] as int?;
      });

  Future<void> moveNotes(Iterable<int> ids, int target) =>
      editorTransaction((tx, scope) async {
        for (final id in ids.toSet()) {
          await _moveNoteToNotebook(tx, id, target, scope);
        }
      });

  Future<Notebook> saveTaskNotebook({
    int? id,
    required String name,
    required int? taskId,
    int? preset,
    Uint8List? image,
  }) async {
    final title = name.trim();
    if (title.isEmpty) throw ArgumentError('请输入笔记本名称');
    final revision = CapabilityCloudSync.instance.emailSessionRevision.value;
    String? oldPath;
    final saved = await _withNotebookCover(
      image,
      (path) => editorTransaction((tx, scope) async {
        if (scope == null ||
            revision !=
                CapabilityCloudSync.instance.emailSessionRevision.value) {
          throw StateError('账号已切换');
        }
        if (taskId != null) await _taskName(tx, scope, taskId);
        final now = DateTime.now().toIso8601String();
        final values = <String, Object?>{
          'name': title,
          'task_id': taskId,
          'updated_at': now,
          'cover_index': ?preset,
          if (path != null || preset != null) 'cover_path': path ?? '',
        };
        final int result;
        if (id == null) {
          result = await tx.insert('notebooks', {...values, 'created_at': now});
        } else {
          final rows = await tx.rawQuery(
            '''SELECT b.* FROM notebooks b WHERE b.id=? AND b.is_deleted=0 AND b.is_default=0
        AND NOT EXISTS(SELECT 1 FROM conversation_note_notebooks c WHERE c.notebook_id=b.id AND c.scope!=?)''',
            [id, scope],
          );
          if (rows.isEmpty) throw StateError('笔记本不可用');
          final old = Notebook.fromMap(rows.single);
          if (old.taskId != taskId) {
            values['book_id'] = null;
            await tx.delete(
              'notebook_targets',
              where: "notebook_id=? AND conversation=''",
              whereArgs: [id],
            );
            await tx.update(
              'conversation_note_notebooks',
              {'purpose': taskId == null ? 'unlinked' : 'task:$taskId'},
              where: 'notebook_id=? AND scope=?',
              whereArgs: [id, scope],
            );
          }
          if (values.containsKey('cover_path') && old.coverPath.isNotEmpty) {
            oldPath = old.coverPath;
          }
          await tx.update('notebooks', values, where: 'id=?', whereArgs: [id]);
          result = id;
        }
        if (taskId != null || id == null) {
          await tx.insert('conversation_note_notebooks', {
            'scope': scope,
            'purpose': taskId == null ? 'unlinked' : 'task:$taskId',
            'notebook_id': result,
          }, conflictAlgorithm: ConflictAlgorithm.ignore);
        }
        return Notebook.fromMap(
          (await tx.query(
            'notebooks',
            where: 'id=?',
            whereArgs: [result],
          )).single,
        );
      }),
    );
    if (oldPath != null && oldPath != saved.coverPath) {
      await _deleteCoverFile(oldPath!, allowLegacy: false);
    }
    return saved;
  }
}
