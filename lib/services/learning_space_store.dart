import 'dart:convert';
import 'package:flutter/foundation.dart' show ValueNotifier;
import 'dart:math' show Random;
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'account_paths.dart';
import 'account_preferences.dart';
import 'package:sqflite/sqflite.dart';

import '../models/book_recognition.dart';
import 'database_service.dart';
import 'learning_space_schema.dart';
import '../models/library_art.dart';

enum LearningTaskMembership { active, removed, absent }

class LearningTask {
  const LearningTask(
    this.id,
    this.title,
    this.bookId,
    this.knowledgeBaseId, {
    this.isPinned = false,
    this.description = '',
  });

  final int id;
  final String title;
  final int? bookId;
  final int? knowledgeBaseId;
  final bool isPinned;
  final String description;

  factory LearningTask.fromRow(Map<String, Object?> row) => LearningTask(
    row['id'] as int,
    row['title'] as String,
    row['book_id'] as int?,
    row['knowledge_base_id'] as int?,
    isPinned: row['pinned_at'] != null,
    description: row['description'] as String? ?? '',
  );
}

class KnowledgeBase {
  const KnowledgeBase({
    required this.id,
    required this.title,
    required this.description,
    required this.creatorName,
    required this.createdAt,
    required this.materialCount,
    this.coverPath,
    this.categoryId,
    this.art = const LibraryArt(1),
  });

  final int id;
  final String title;
  final String description;
  final String creatorName;
  final DateTime createdAt;
  final int materialCount;
  final int? categoryId;
  final LibraryArt art;
  final String? coverPath;

  factory KnowledgeBase.fromRow(Map<String, Object?> row) => KnowledgeBase(
    id: row['id'] as int,
    title: row['title'] as String,
    description: row['description'] as String,
    creatorName: row['creator_name'] as String,
    createdAt: DateTime.parse(row['created_at'] as String),
    materialCount: (row['material_count'] as int?) ?? 0,
    coverPath: row['cover_path'] as String?,
    categoryId: row['category_id'] as int?,
    art: LibraryArt.load(row['artwork'] as String?, row['title'] as String),
  );
}

class LearningMaterial {
  const LearningMaterial({
    required this.id,
    required this.kind,
    required this.title,
    required this.location,
    this.readableText,
    this.coverUrl,
    this.siteName,
    this.attachmentId,
    this.attachmentExpiresAt,
    this.preparationError,
    this.bookPreview,
    this.bookFile,
    this.unavailable = false,
  });

  final int id;
  final String kind;
  final String title;
  final String location;
  final String? readableText;
  final String? coverUrl;
  final String? siteName;
  final String? attachmentId;
  final DateTime? attachmentExpiresAt;
  final String? preparationError;
  final BookRecord? bookPreview;
  final String? bookFile;
  List<String> get bookAuthors => bookPreview?.authors ?? const [];
  final bool unavailable;
  int? get bookId => kind == 'book' ? int.tryParse(location) : null;
  bool get hasReadyAttachment =>
      attachmentId != null &&
      (attachmentExpiresAt?.isAfter(DateTime.now()) ?? false);

  factory LearningMaterial.fromRow(Map<String, Object?> row) =>
      LearningMaterial(
        id: row['id'] as int,
        kind: row['kind'] as String,
        title: row['title'] as String,
        location: row['location'] as String,
        readableText: row['readable_text'] as String?,
        coverUrl: row['cover_url'] as String?,
        siteName: row['site_name'] as String?,
        attachmentId: row['attachment_id'] as String?,
        attachmentExpiresAt: DateTime.tryParse(
          row['attachment_expires_at']?.toString() ?? '',
        ),
        preparationError: row['preparation_error'] as String?,
      );
}

class LearningSpaceStore {
  const LearningSpaceStore._(this._db, this.scope);

  static const _tasks = 'learning_tasks';
  static const _taskManagement = 'learning_task_management';
  static const _bases = 'learning_knowledge_bases';
  static const _materials = 'learning_materials';
  static const _links = 'learning_knowledge_materials';
  static const _pendingWechat = 'learning_space.pending_wechat_import';
  static const _lastWechatReturn = 'learning_space.last_wechat_return';

  static final directoryRevision = ValueNotifier<int>(0);
  Future<String> usageSource() async {
    await checkAccount();
    final prefs = await SharedPreferences.getInstance();
    final key = 'usage.learning-source.$scope';
    final existing = prefs.getString(key);
    if (existing != null) return existing;
    final random = Random.secure();
    final id = List.generate(
      16,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    await checkAccount();
    if (!await prefs.setString(key, id)) throw StateError('无法保存本机目录标识');
    await checkAccount();
    return id;
  }

  Future<Map<String, Object>> usageDirectory() async {
    final source = await usageSource();
    final d = await taskDirectory();
    return {
      'source': source,
      'active': {
        for (final item in d.tasks)
          if (item.title.trim().isNotEmpty && item.title.length <= 150)
            item.id.toString(): item.title,
      },
      'removed': d.removedIds.toList(),
    };
  }

  final Database _db;
  final String scope;

  static Future<LearningSpaceStore> open() async {
    final scope = await DatabaseService.currentPrivateNoteScope();
    if (scope == null) throw StateError('无法确认当前账号');
    final db = await DatabaseService().database;
    final store = LearningSpaceStore._(db, scope);
    await store.checkAccount();
    return store;
  }

  Future<void> checkAccount() async {
    if (await DatabaseService.currentPrivateNoteScope() != scope) {
      throw StateError('账号已经切换，请重新打开');
    }
  }

  Future<String> beginWechatImport(int baseId) async {
    await checkAccount();
    await _requireBase(_db, baseId);
    final token = DateTime.now().microsecondsSinceEpoch.toString();
    final preferences = await SharedPreferences.getInstance();
    if (!await preferences.setString(_pendingWechat, '$scope:$baseId:$token')) {
      throw StateError('未能保存微信导入位置');
    }
    return token;
  }

  Future<({int? baseId, String token})?> pendingWechatReturn() async {
    await checkAccount();
    final preferences = await SharedPreferences.getInstance();
    final fields = preferences.getString(_pendingWechat)?.split(':');
    if (fields == null || fields.length != 3) return null;
    final baseId = int.tryParse(fields[1]);
    final started = int.tryParse(fields[2]);
    if (baseId == null || started == null) return null;
    final age = DateTime.now().difference(
      DateTime.fromMicrosecondsSinceEpoch(started),
    );
    final valid =
        fields[0] == scope &&
        !age.isNegative &&
        age <= const Duration(minutes: 10);
    return (baseId: valid ? baseId : null, token: fields[2]);
  }

  Future<bool> isRepeatWechatReturn(Iterable<File> files) async {
    await checkAccount();
    final preferences = await SharedPreferences.getInstance();
    final fields = preferences.getString(_lastWechatReturn)?.split(':');
    if (fields == null || fields.length < 3 || fields[0] != scope) return false;
    final time = int.tryParse(fields[1]);
    if (time == null) return false;
    final age = DateTime.now().difference(
      DateTime.fromMicrosecondsSinceEpoch(time),
    );
    if (age.isNegative || age > const Duration(minutes: 1)) return false;
    return (await _wechatFingerprints(files)).join(':') ==
        fields.skip(2).join(':');
  }

  Future<void> rememberWechatReturn(Iterable<File> files) async {
    final fingerprints = await _wechatFingerprints(files);
    if (fingerprints.isEmpty) return;
    await checkAccount();
    final preferences = await SharedPreferences.getInstance();
    await preferences.setString(
      _lastWechatReturn,
      '$scope:${DateTime.now().microsecondsSinceEpoch}:${fingerprints.join(':')}',
    );
  }

  Future<List<String>> _wechatFingerprints(Iterable<File> files) async {
    final hashes = <String>[];
    for (final file in files) {
      hashes.add((await sha256.bind(file.openRead()).single).toString());
    }
    return hashes..sort();
  }

  Future<void> clearWechatImport([String? token]) async {
    final preferences = await SharedPreferences.getInstance();
    final fields = preferences.getString(_pendingWechat)?.split(':');
    if (fields != null &&
        fields.length == 3 &&
        (token == null ? fields[0] == scope : fields[2] == token)) {
      await preferences.remove(_pendingWechat);
    }
  }

  Future<bool> ownsTask(int id) async {
    return await taskMembership(id) == LearningTaskMembership.active;
  }

  Future<LearningTaskMembership> taskMembership(int id, {int? bookId}) async {
    await checkAccount();
    final rows = await _db.rawQuery(
      '''
      SELECT m.removed FROM $_tasks t
      LEFT JOIN $_taskManagement m ON m.task_id = t.id
      WHERE t.id = ? AND t.scope = ? ${bookId == null ? '' : 'AND t.book_id = ?'}
    ''',
      [id, scope, ?bookId],
    );
    await checkAccount();
    if (rows.isEmpty) return LearningTaskMembership.absent;
    return rows.single['removed'] == 1
        ? LearningTaskMembership.removed
        : LearningTaskMembership.active;
  }

  Future<List<LearningTask>> tasks() async => (await taskDirectory()).tasks;

  Future<({List<LearningTask> tasks, Set<int> removedIds})>
  taskDirectory() async {
    await checkAccount();
    final rows = await _db.rawQuery(
      '''
      SELECT t.*, m.pinned_at, m.removed FROM $_tasks t
      LEFT JOIN $_taskManagement m ON m.task_id = t.id
      WHERE t.scope = ?
      ORDER BY m.pinned_at DESC, t.id DESC
    ''',
      [scope],
    );
    await checkAccount();
    return (
      tasks: [
        for (final row in rows)
          if (row['removed'] != 1) LearningTask.fromRow(row),
      ],
      removedIds: {
        for (final row in rows)
          if (row['removed'] == 1) row['id'] as int,
      },
    );
  }

  Future<void> setTasksPinned(Iterable<int> ids, bool pinned) =>
      _updateTaskManagement(
        ids,
        pinnedAt: pinned ? DateTime.now().microsecondsSinceEpoch : null,
      );

  Future<({int books, int notes, String fingerprint})> removalImpact(
    Iterable<int> ids,
  ) async {
    await checkAccount();
    return _db.transaction(
      (tx) async => (await _impact(tx, ids.toSet())).summary,
    );
  }

  Future<
    ({List<int> books, ({int books, int notes, String fingerprint}) summary})
  >
  _impact(Transaction tx, Set<int> ids) async {
    final books = <int>[], identity = <int>[];
    var count = 0;
    for (final id in ids.toList()..sort()) {
      final rows = await tx.rawQuery(
        """
        SELECT t.id,b.id AS book,n.id AS note FROM learning_tasks t
        LEFT JOIN learning_task_management m ON m.task_id=t.id
        LEFT JOIN notebooks b ON b.task_id=t.id AND b.is_default=0 AND b.is_deleted=0
          AND NOT EXISTS(SELECT 1 FROM conversation_note_notebooks cn WHERE cn.notebook_id=b.id AND cn.scope!=?)
        LEFT JOIN notes n ON n.notebook_id=b.id AND n.is_deleted=0 AND n.private_account_scope IN ('',?)
        WHERE t.scope=? AND t.id=? AND COALESCE(m.removed,0)=0
        ORDER BY b.id,n.id""",
        [scope, scope, scope, id],
      );
      if (rows.isEmpty) continue;
      for (final row in rows) {
        final book = row['book'] as int?, note = row['note'] as int?;
        if (book != null && books.lastOrNull != book) books.add(book);
        if (note != null) count++;
        identity.addAll([id, book ?? 0, note ?? 0]);
      }
    }
    return (
      books: books,
      summary: (
        books: books.length,
        notes: count,
        fingerprint: sha256.convert(utf8.encode(identity.join(','))).toString(),
      ),
    );
  }

  Future<void> removeTasks(
    Iterable<int> ids, {
    bool trash = false,
    String? fingerprint,
  }) => _updateTaskManagement(
    ids,
    removed: true,
    trash: trash,
    fingerprint: fingerprint,
  );

  Future<void> _updateTaskManagement(
    Iterable<int> ids, {
    int? pinnedAt,
    bool removed = false,
    bool trash = false,
    String? fingerprint,
  }) async {
    await checkAccount();
    await _db.transaction((db) async {
      await checkAccount();
      if (removed) {
        final impact = await _impact(db, ids.toSet());
        if (fingerprint != null && impact.summary.fingerprint != fingerprint) {
          throw const TaskImpactChanged();
        }
        if (trash && impact.books.isNotEmpty) {
          await DatabaseService().trashNotebooksIn(db, impact.books);
        }
        for (final id in ids.toSet()) {
          if ((await db.rawQuery(
            'SELECT 1 FROM learning_tasks t LEFT JOIN learning_task_management m ON m.task_id=t.id WHERE t.id=? AND t.scope=? AND COALESCE(m.removed,0)=0',
            [id, scope],
          )).isEmpty) {
            continue;
          }
          await db.update(
            'notebooks',
            {'task_id': null, 'book_id': null},
            where: 'task_id=? AND is_default=0',
            whereArgs: [id],
          );
          await db.update(
            'conversation_note_notebooks',
            {'purpose': 'unlinked'},
            where: 'scope=? AND purpose=?',
            whereArgs: [scope, 'task:$id'],
          );
          await db.delete(
            'notebook_targets',
            where: 'scope=? AND task_id=?',
            whereArgs: [scope, id],
          );
        }
      }
      final batch = db.batch();
      for (final id in ids.toSet()) {
        batch.rawInsert(
          '''
          INSERT OR REPLACE INTO $_taskManagement (task_id, pinned_at, removed)
          SELECT t.id, ?, ? FROM $_tasks t
          LEFT JOIN $_taskManagement m ON m.task_id = t.id
          WHERE t.id = ? AND t.scope = ? AND COALESCE(m.removed, 0) = 0
        ''',
          [pinnedAt, removed ? 1 : 0, id, scope],
        );
      }
      await batch.commit(noResult: true);
      await checkAccount();
    });
    if(removed)directoryRevision.value++;
  }

  Future<LearningTask> createTask(
    String title, {
    String description = '',
  }) async {
    await checkAccount();
    final name = _name(title);
    final summary = description.trim();
    final id = await _db.transaction((db) async {
      // Older databases can stay open across an app update. Add the optional
      // column only when needed and commit it together with the new task.
      if (summary.isNotEmpty) await ensureLearningTaskDescription(db);
      await checkAccount();
      return db.insert(_tasks, {
        'scope': scope,
        'title': name,
        if (summary.isNotEmpty) 'description': summary,
      });
    });
    await checkAccount();
    return LearningTask(id, name, null, null, description: summary);
  }

  Future<bool> setReadingTask(int bookId) async {
    await checkAccount();
    return _db.transaction((db) async {
      await checkAccount();
      final book = await _book(db, bookId);
      final existing = await db.rawQuery(
        '''
        SELECT t.id, m.removed FROM $_tasks t
        LEFT JOIN $_taskManagement m ON m.task_id = t.id
        WHERE t.scope = ? AND t.book_id = ?
      ''',
        [scope, bookId],
      );
      if (existing.isNotEmpty) {
        if (existing.single['removed'] != 1) return false;
        await db.delete(
          _taskManagement,
          where: 'task_id = ?',
          whereArgs: [existing.single['id']],
        );
        await checkAccount();
        return true;
      }
      await db.insert(_tasks, {
        'scope': scope,
        'title': book['title'],
        'book_id': bookId,
      });
      await checkAccount();
      return true;
    });
  }

  Future<Map<int, String>> categories() async {
    await checkAccount();
    final rows = await _db.query(
      'learning_categories',
      where: 'scope=?',
      whereArgs: [scope],
      orderBy: 'id',
    );
    await checkAccount();
    return {for (final row in rows) row['id'] as int: row['name'] as String};
  }

  Future<int> saveCategory(String value, {int? id}) async {
    final name = _name(value);
    if (name == '全部' || name == '未分类' || name.length > 32) {
      throw ArgumentError('分类名不可用');
    }
    await checkAccount();
    return _db.transaction((tx) async {
      await checkAccount();
      if (id == null) {
        return tx.insert('learning_categories', {'scope': scope, 'name': name});
      }
      if (await tx.update(
            'learning_categories',
            {'name': name},
            where: 'scope=? AND id=?',
            whereArgs: [scope, id],
          ) !=
          1) {
        throw StateError('分类不存在');
      }
      return id;
    });
  }

  Future<void> deleteCategory(int id) async {
    await checkAccount();
    await _db.transaction((tx) async {
      await checkAccount();
      await tx.update(
        _bases,
        {'category_id': null},
        where: 'scope=? AND category_id=?',
        whereArgs: [scope, id],
      );
      await tx.delete(
        'learning_categories',
        where: 'scope=? AND id=?',
        whereArgs: [scope, id],
      );
    });
  }

  Future<void> saveBanner(KnowledgeBase base, Framing crop) async {
    await checkAccount();
    if (await _db.update(
          _bases,
          {'artwork': base.art.framed(crop, true).encode()},
          where:
              "scope=? AND id=? AND COALESCE(cover_path,'')=? AND (artwork IS NULL OR artwork=?)",
          whereArgs: [scope, base.id, base.coverPath ?? '', base.art.encode()],
        ) !=
        1) {
      throw StateError('封面已变化，请重试');
    }
  }

  Future<List<KnowledgeBase>> knowledgeBases() async {
    await checkAccount();
    final rows = await _db.rawQuery(
      '''
      SELECT b.*, (SELECT COUNT(*) FROM $_links l
        WHERE l.knowledge_base_id = b.id) AS material_count
      FROM $_bases b WHERE b.scope = ? ORDER BY b.id DESC
    ''',
      [scope],
    );
    await checkAccount();
    return rows.map(KnowledgeBase.fromRow).toList();
  }

  Future<int> saveKnowledgeBase({
    int? id,
    int? taskId,
    required String title,
    required String description,
    String? coverPath,
    LibraryArt? art,
    int? categoryId,
    bool updateCategory = false,
  }) async {
    await checkAccount();
    return _db.transaction((db) async {
      await checkAccount();
      if (categoryId != null &&
          (await db.query(
            'learning_categories',
            where: 'id=? AND scope=?',
            whereArgs: [categoryId, scope],
          )).isEmpty) {
        throw StateError('分类已删除');
      }
      final values = <String, Object?>{
        if (updateCategory || categoryId != null) 'category_id': categoryId,
        if (art != null || id == null)
          'artwork': (art ?? LibraryArt.match(title)).encode(),
        'title': _name(title),
        'description': description.trim(),
        if (coverPath != null || art != null) 'cover_path': coverPath,
      };
      if (id != null) {
        if (await db.update(
              _bases,
              values,
              where: 'id = ? AND scope = ?',
              whereArgs: [id, scope],
            ) !=
            1) {
          throw StateError('知识库已删除');
        }
        return id;
      }
      final created = await db.insert(_bases, {
        ...values,
        'scope': scope,
        'created_at': DateTime.now().toIso8601String(),
        'creator_name':
            (await db.query(
                  'user',
                  columns: ['nickname'],
                  limit: 1,
                )).firstOrNull?['nickname']
                as String? ??
            '我',
      });
      if (taskId != null) await _associateTask(db, taskId, created);
      return created;
    });
  }

  Future<void> associateTask(int taskId, int baseId) async {
    await checkAccount();
    await _db.transaction((db) async {
      await _requireBase(db, baseId);
      await _associateTask(db, taskId, baseId);
    });
  }

  Future<void> _associateTask(Transaction db, int taskId, int baseId) async {
    if (await db.update(
          _tasks,
          {'knowledge_base_id': baseId},
          where:
              '''
            id = ? AND scope = ? AND NOT EXISTS (
              SELECT 1 FROM $_taskManagement m
              WHERE m.task_id = $_tasks.id AND m.removed = 1
            )
          ''',
          whereArgs: [taskId, scope],
        ) !=
        1) {
      throw StateError('学习任务已不存在');
    }
  }

  Future<void> deleteKnowledgeBase(int id) async {
    await checkAccount();
    await _db.transaction((db) async {
      await _requireBase(db, id);
      await db.update(
        _tasks,
        {'knowledge_base_id': null},
        where: 'knowledge_base_id = ? AND scope = ?',
        whereArgs: [id, scope],
      );
      await db.delete(_links, where: 'knowledge_base_id = ?', whereArgs: [id]);
      await db.delete(
        _bases,
        where: 'id = ? AND scope = ?',
        whereArgs: [id, scope],
      );
    });
  }

  Future<List<({int base, int id, String kind, String title})>>
  materialDirectory() async {
    await checkAccount();
    final rows = await _db.rawQuery(
      '''
      SELECT b.id AS parent, m.id, m.kind, COALESCE(k.title, m.title) AS title
      FROM $_links l JOIN $_bases b ON b.id = l.knowledge_base_id
      JOIN $_materials m ON m.id = l.material_id AND m.scope = b.scope
      LEFT JOIN books k ON m.kind = 'book' AND k.id = m.location AND k.is_deleted = 0
      WHERE b.scope = ? AND (m.kind != 'book' OR k.id IS NOT NULL)
      ORDER BY m.id DESC
    ''',
      [scope],
    );
    await checkAccount();
    return [
      for (final r in rows)
        (
          base: r['parent'] as int,
          id: r['id'] as int,
          kind: r['kind'] as String,
          title: r['title'] as String,
        ),
    ];
  }

  Future<List<LearningMaterial>> materials({
    int? baseId,
    int? taskId,
    bool linkedOnly = false,
  }) async {
    await checkAccount();
    final rows = await _db.rawQuery(
      '''
      SELECT m.* FROM $_materials m WHERE m.scope = ?
        ${linkedOnly ? '''AND EXISTS (
          SELECT 1 FROM $_links l JOIN $_bases b ON b.id = l.knowledge_base_id
          WHERE l.material_id = m.id AND b.scope = m.scope
        )''' : ''}
        ${taskId == null ? '' : '''AND EXISTS (
          SELECT 1 FROM $_tasks t JOIN $_links l
          ON l.knowledge_base_id = t.knowledge_base_id
          WHERE t.scope = m.scope AND t.id = ? AND l.material_id = m.id
            AND NOT EXISTS (SELECT 1 FROM $_taskManagement d
              WHERE d.task_id = t.id AND d.removed = 1)
        )'''}
        ${baseId == null ? '' : '''AND EXISTS (
          SELECT 1 FROM $_links l WHERE l.knowledge_base_id = ? AND l.material_id = m.id
        )'''}
        ORDER BY m.id DESC
    ''',
      [scope, ?taskId, ?baseId],
    );
    final byBook = <int, LearningMaterial>{};
    final result = <LearningMaterial>[];
    for (final row in rows) {
      final material = LearningMaterial.fromRow(row);
      final bookId = material.bookId;
      if (bookId == null) {
        result.add(material);
      } else {
        byBook[bookId] = material;
      }
    }
    if (byBook.isNotEmpty || (baseId == null && taskId == null)) {
      // Read the current cover with the list. Older empty book covers can
      // preview the original file without rewriting the user's book record.
      final books = await _db.rawQuery('''
        SELECT b.id, b.title, b.authors, b.cover_type, b.cover_path,
               b.cover_url, b.cover_template,
               CASE WHEN b.cover_type = 'auto' AND b.cover_path = '' AND b.cover_url = ''
                 THEN (SELECT s.file_path FROM book_sources s WHERE s.book_id = b.id
                       ORDER BY s.is_primary DESC, s.updated_at DESC LIMIT 1)
               END AS book_file
        FROM books b WHERE b.is_deleted = 0 ORDER BY b.id DESC
      ''');
      for (final book in books) {
        final id = book['id'] as int;
        if ((baseId != null || taskId != null || linkedOnly) &&
            !byBook.containsKey(id)) {
          continue;
        }
        result.add(
          LearningMaterial(
            id: byBook.remove(id)?.id ?? -id,
            kind: 'book',
            title: book['title'] as String,
            location: '$id',
            bookPreview: BookRecord.fromMap(book),
            bookFile: book['book_file'] as String?,
          ),
        );
      }
    }
    if (baseId != null) {
      for (final item in byBook.values) {
        result.add(
          LearningMaterial(
            id: item.id,
            kind: item.kind,
            title: item.title,
            location: item.location,
            unavailable: true,
          ),
        );
      }
    }
    await checkAccount();
    return result;
  }

  Future<void> associateMaterials(int baseId, Iterable<int> ids) async {
    await checkAccount();
    await _db.transaction((db) async {
      await _requireBase(db, baseId);
      for (var id in ids.toSet()) {
        if (id < 0) {
          final book = await _book(db, -id);
          id = await _findOrStore(db, 'book:${-id}', {
            'kind': 'book',
            'title': book['title'],
            'location': '${-id}',
          });
        } else if ((await db.query(
          _materials,
          columns: ['id'],
          where: 'id = ? AND scope = ?',
          whereArgs: [id, scope],
        )).isEmpty) {
          throw StateError('资料已不存在');
        }
        await _associateMaterial(db, baseId, id);
      }
    });
  }

  Future<void> unlinkMaterial(int baseId, int id) async {
    await checkAccount();
    await _db.transaction((db) async {
      await _requireBase(db, baseId);
      await db.delete(
        _links,
        where: 'knowledge_base_id = ? AND material_id = ?',
        whereArgs: [baseId, id],
      );
    });
  }

  Future<LearningMaterial?> material(int id) async {
    await checkAccount();
    final rows = await _db.query(
      _materials,
      where: 'scope = ? AND id = ?',
      whereArgs: [scope, id],
    );
    await checkAccount();
    return rows.isEmpty ? null : LearningMaterial.fromRow(rows.single);
  }

  Future<bool> importMaterial(
    int baseId,
    String identity,
    LearningMaterial material,
  ) async {
    await checkAccount();
    return _db.transaction((db) async {
      await _requireBase(db, baseId);
      final id = await _findOrStore(db, identity, {
        'kind': material.kind,
        'title': material.title,
        'location': material.location,
        'readable_text': material.readableText,
        'site_name': material.siteName,
        'cover_url': material.coverUrl,
      });
      if (material.kind == 'link' &&
          material.readableText?.isNotEmpty == true) {
        final existing = (await db.query(
          _materials,
          columns: ['readable_text'],
          where: 'id = ? AND scope = ?',
          whereArgs: [id, scope],
        )).single;
        await db.update(
          _materials,
          {
            'title': material.title,
            'readable_text': material.readableText,
            'site_name': material.siteName,
            'cover_url': material.coverUrl,
            if (existing['readable_text'] != material.readableText) ...{
              'attachment_id': null,
              'attachment_expires_at': null,
              'preparation_error': null,
            },
          },
          where: 'id = ? AND scope = ?',
          whereArgs: [id, scope],
        );
      }
      return _associateMaterial(db, baseId, id);
    });
  }

  Future<bool> importFile(int baseId, File file, String name) async {
    await checkAccount();
    await _requireBase(_db, baseId);
    final stored = await keepFile(file, name);
    return importMaterial(
      baseId,
      'file:${p.basenameWithoutExtension(stored)}',
      LearningMaterial(id: 0, kind: 'file', title: name, location: stored),
    );
  }

  Future<void> saveMaterialPreparation(
    LearningMaterial material, {
    String? attachmentId,
    DateTime? expiresAt,
    String? error,
  }) async {
    await checkAccount();
    final readableText = material.readableText;
    await _db.update(
      _materials,
      {
        'attachment_id': attachmentId,
        'attachment_expires_at': expiresAt?.toIso8601String(),
        'preparation_error': error,
      },
      where:
          'id = ? AND scope = ? AND readable_text '
          '${readableText == null ? 'IS NULL' : '= ?'}',
      whereArgs: [material.id, scope, ?readableText],
    );
  }

  Future<String> keepFile(File source, String filename) async {
    await checkAccount();
    final root = await getApplicationDocumentsDirectory();
    final directory = Directory(p.join(root.path, 'learning_materials', scope));
    await directory.create(recursive: true);
    final staging = await directory.createTemp('import-');
    try {
      final copy = await source.copy(p.join(staging.path, 'original'));
      final hash = await sha256.bind(copy.openRead()).first;
      final extension = p.extension(filename).toLowerCase();
      final suffix = RegExp(r'^\.[a-z0-9]{1,12}$').hasMatch(extension)
          ? extension
          : '';
      final target = File(p.join(directory.path, '$hash$suffix'));
      await checkAccount();
      if (!await target.exists()) {
        try {
          await copy.rename(target.path);
        } on FileSystemException {
          if (!await target.exists()) rethrow;
        }
      }
      return target.path;
    } finally {
      await staging.delete(recursive: true);
    }
  }

  Future<File> linkSnapshot(LearningMaterial material) async {
    final text = material.readableText;
    if (material.kind != 'link' || text == null || text.isEmpty) {
      throw const FormatException('链接没有可查阅的正文');
    }
    await checkAccount();
    final root = await getApplicationDocumentsDirectory();
    final directory = Directory(p.join(root.path, 'learning_materials', scope));
    await directory.create(recursive: true);
    final staging = await directory.createTemp('source-');
    try {
      final snapshot = await File(
        p.join(staging.path, 'page.md'),
      ).writeAsString(text, flush: true);
      final path = await keepFile(snapshot, 'page.md');
      return File(path);
    } finally {
      await staging.delete(recursive: true);
    }
  }

  Future<File?> archivedLink(String version) async {
    if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(version)) return null;
    await checkAccount();
    final root = await getApplicationDocumentsDirectory();
    final file = File(
      p.join(root.path, 'learning_materials', scope, '$version.md'),
    );
    return await file.exists() ? file : null;
  }

  String linkIdentity(Uri uri) =>
      'link:${sha256.convert(utf8.encode(uri.toString()))}';

  Future<int> _findOrStore(
    Transaction db,
    String identity,
    Map<String, Object?> values,
  ) async {
    await db.insert(_materials, {
      ...values,
      'scope': scope,
      'identity': identity,
    }, conflictAlgorithm: ConflictAlgorithm.ignore);
    return (await db.query(
          _materials,
          columns: ['id'],
          where: 'scope = ? AND identity = ?',
          whereArgs: [scope, identity],
        )).single['id']
        as int;
  }

  Future<bool> _associateMaterial(Transaction db, int baseId, int id) async {
    final existing = await db.query(
      _links,
      columns: ['material_id'],
      where: 'knowledge_base_id = ? AND material_id = ?',
      whereArgs: [baseId, id],
    );
    if (existing.isNotEmpty) return false;
    await db.insert(_links, {'knowledge_base_id': baseId, 'material_id': id});
    return true;
  }

  Future<void> _requireBase(DatabaseExecutor db, int id) async {
    if ((await db.query(
      _bases,
      columns: ['id'],
      where: 'id = ? AND scope = ?',
      whereArgs: [id, scope],
    )).isEmpty) {
      throw StateError('知识库已删除');
    }
  }

  Future<Map<String, Object?>> _book(Transaction db, int id) async {
    final rows = await db.query(
      'books',
      columns: ['title'],
      where: 'id = ? AND is_deleted = 0',
      whereArgs: [id],
    );
    if (rows.isEmpty) throw StateError('书籍已移除');
    return rows.single;
  }

  String _name(String title) {
    final value = title.trim();
    if (value.isEmpty) throw const FormatException('请输入名称');
    return value;
  }
}

class TaskImpactChanged implements Exception {
  const TaskImpactChanged();
}
