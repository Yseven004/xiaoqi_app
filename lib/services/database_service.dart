import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart'
    show MissingPluginException, PlatformException;
import 'package:flutter_quill/quill_delta.dart';
import 'package:sqflite/sqflite.dart';
import 'package:path/path.dart' as p;
import 'account_paths.dart';
import 'account_storage.dart';
import 'agent_memory_schema.dart';
import '../features/capabilities/data/capability_cloud_sync.dart';
import '../models/chat_note_capture.dart';
import '../models/note_attachment.dart';
import '../models/note.dart';
import '../models/learning_note_delta.dart';
import '../models/notebook.dart';
import '../models/user.dart';
import 'companion_annotation_sync_schema.dart';
import 'learning_space_schema.dart';
import '../models/note_editor_document.dart';
import '../features/study_notes/note_layout.dart';
import '../features/study_notes/note_canvas_ops.dart';
import 'package:pi_resources/note_canvas.dart';
import '../features/study_notes/note_paper.dart';
import '../features/study_notes/selection_layout.dart';

part 'conversation_notes_store.dart';
part 'note_editor_store.dart';
part 'task_notebooks.dart';
part 'note_excerpts.dart';

class NoteBodyVersion {
  const NoteBodyVersion({required this.id, required this.updatedAt});

  final int id;
  final String updatedAt;
}

class DatabaseService {
  DatabaseService._internal(this._scope);

  factory DatabaseService() {
    final scope = AccountStorage.current;
    return scope.resource(
      () => DatabaseService._internal(scope),
      onExit: (service) => service._close(),
    );
  }

  final AccountStorage _scope;
  Database? _database;
  Future<Database>? _opening;
  static const String _dbName = 'xiaoqi.db';
  static const int _dbVersion = 48;
  static const int homeNotebookLimit = 7;
  static const int pinnedNotebookLimit = 10;
  static const Duration deletedNotebookRetention = Duration(days: 30);

  Future<Database> get database async {
    _scope.checkActive();
    if (_database != null) return _database!;
    final opening = _opening ??= _initDatabase();
    try {
      final db = await opening;
      _scope.checkActive();
      return _database = db;
    } finally {
      if (identical(opening, _opening)) _opening = null;
    }
  }

  Future<void> _close() async {
    final current = _database;
    _database = null;
    final opening = _opening;
    _opening = null;
    Database? db;
    try {
      db = current ?? await opening;
    } catch (_) {
      // A cancelled open has no handle to close. The caller gets the error.
      return;
    }
    if (db != null && db.isOpen) await db.close();
  }

  Future<Database> _initDatabase() async {
    final dbDir = await _scope.directory('documents');
    _scope.checkActive();
    return openAccountDatabase(p.join(dbDir.path, _dbName));
  }

  Future<Database> openAccountDatabase(String path) => openDatabase(
    path,
    version: _dbVersion,
    onCreate: _onCreate,
    onUpgrade: _onUpgrade,
    onOpen: (db) async {
      await ensureLearningTaskManagementTable(db);
      await ensureAgentMemoryTables(db);
    },
  );

  Future<void> _onCreate(Database db, int version) async {
    debugPrint('[XiaoQi] DB: 创建数据库 v$version');
    await db.execute('''
      CREATE TABLE notebooks (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL,
        book_id INTEGER,
        is_default INTEGER NOT NULL DEFAULT 0,
        category TEXT NOT NULL DEFAULT '默认分类',
        description TEXT NOT NULL DEFAULT '',
        cover_index INTEGER NOT NULL DEFAULT 0,
        cover_path TEXT NOT NULL DEFAULT '',
        home_slot INTEGER,
        is_pinned INTEGER NOT NULL DEFAULT 0,
        pinned_at TEXT,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        deleted_at TEXT,
        deleted_home_slot INTEGER,
        deleted_was_pinned INTEGER NOT NULL DEFAULT 0,
        deleted_pinned_at TEXT,
        is_archived INTEGER NOT NULL DEFAULT 0,
        is_deleted INTEGER NOT NULL DEFAULT 0
      )
    ''');
    final now = DateTime.now().toIso8601String();
    await db.insert('notebooks', {
      'name': '默认笔记本',
      'is_default': 1,
      'category': '随手记录',
      'description': '',
      'cover_index': 0,
      'cover_path': '',
      'home_slot': 0,
      'is_pinned': 0,
      'pinned_at': null,
      'created_at': now,
      'updated_at': now,
      'deleted_at': null,
      'deleted_home_slot': null,
      'deleted_was_pinned': 0,
      'deleted_pinned_at': null,
      'is_archived': 0,
      'is_deleted': 0,
    });
    await db.execute('''
      CREATE TABLE notes (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        notebook_id INTEGER NOT NULL DEFAULT 1,
        type TEXT NOT NULL DEFAULT 'text',
        title TEXT NOT NULL DEFAULT '',
        content TEXT NOT NULL DEFAULT '',
        content_delta TEXT NOT NULL DEFAULT '',
        paper_json TEXT NOT NULL DEFAULT '',
        source_type TEXT NOT NULL DEFAULT 'text_note',
        photo_path TEXT NOT NULL DEFAULT '',
        original_photo_path TEXT NOT NULL DEFAULT '',
        pdf_path TEXT NOT NULL DEFAULT '',
        book_name TEXT NOT NULL DEFAULT '',
        book_page TEXT NOT NULL DEFAULT '',
        book_id INTEGER,
        capture_page_id INTEGER,
        parent_note_id INTEGER,
        annotations_json TEXT,
        page_group_id TEXT,
        page_group_index INTEGER,
        is_double_page INTEGER NOT NULL DEFAULT 0,
        source_photo_path TEXT NOT NULL DEFAULT '',
        capture_batch_id TEXT,
        group_id TEXT,
        group_index INTEGER,
        captured_at TEXT,
        capture_sequence INTEGER,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        is_pinned INTEGER NOT NULL DEFAULT 0,
        pinned_at TEXT,
        is_deleted INTEGER NOT NULL DEFAULT 0,
        private_account_scope TEXT NOT NULL DEFAULT ''
      )
    ''');

    await db.execute('''
      CREATE INDEX idx_notes_type_deleted_created
      ON notes(type, is_deleted, created_at)
    ''');
    await db.execute('''
      CREATE INDEX idx_notes_notebook_updated
      ON notes(notebook_id, is_deleted, updated_at)
    ''');
    await db.execute('''
      CREATE INDEX idx_notes_page_group
      ON notes(page_group_id, page_group_index)
    ''');
    await db.execute(
      '''CREATE INDEX idx_notes_capture_order
      ON notes(capture_batch_id, capture_sequence, captured_at, group_index, id)''',
    );
    await db.execute('''
      CREATE INDEX idx_notes_book_pinned_updated
      ON notes(book_id, is_deleted, is_pinned, pinned_at, updated_at)
    ''');
    await _createChatNoteSourceTable(db);
    await _createNoteExcerptTables(db);
    await _createActionReceipts(db);
    await _createLearningNoteTables(db);
    await _createNoteAttachmentTable(db);
    await _createNoteBodyVersions(db);
    await _createNoteEditorTables(db);
    await _createConversationNotesTables(db);
    await _createNoteRelationTables(db);
    await db.execute(
      'ALTER TABLE note_book_references ADD COLUMN is_manual INTEGER NOT NULL DEFAULT 0',
    );
    await _createNotebookBookIndexes(db);

    await _createBookRecognitionTables(db);
    await _createBookSourceTables(db);
    await _createCompanionTables(db);
    await _createCompanionAnnotationTable(db);
    await _createCompanionNoteSnapshots(db);
    await createCompanionAnnotationSyncTables(db);
    await _createBookSourceRevisionTables(db);
    await _createBookLearningTables(db);
    await _createCaptureSourceLinkTables(db);

    await db.execute('''
      CREATE TABLE ai_usage (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        note_id INTEGER NOT NULL,
        used_at TEXT NOT NULL,
        FOREIGN KEY (note_id) REFERENCES notes(id)
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS user (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        nickname TEXT NOT NULL DEFAULT '同学',
        created_at TEXT NOT NULL
      )
    ''');
    await createLearningSpaceTables(db);
    await upgradeTaskLibrary(db);
    debugPrint('[XiaoQi] DB: 创建数据库完成，已建立复合索引、ai_usage表和user表');
  }

  Future<void> _onUpgrade(Database db, int oldVersion, int newVersion) async {
    debugPrint('[XiaoQi] DB: 升级数据库 v$oldVersion → v$newVersion');

    if (oldVersion < 2) {
      try {
        await db.execute(
          "ALTER TABLE notes ADD COLUMN photo_path TEXT NOT NULL DEFAULT ''",
        );
        await db.execute(
          "ALTER TABLE notes ADD COLUMN book_name TEXT NOT NULL DEFAULT ''",
        );
        await db.execute(
          "ALTER TABLE notes ADD COLUMN book_page TEXT NOT NULL DEFAULT ''",
        );
        await db.execute('ALTER TABLE notes ADD COLUMN parent_note_id INTEGER');
        debugPrint('[XiaoQi] DB: v1→v2 迁移完成');
      } catch (e) {
        debugPrint('[XiaoQi] DB: 迁移失败: $e');
        rethrow;
      }
    }

    if (oldVersion < 3) {
      try {
        await db.execute('''
          CREATE TABLE ai_usage (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            note_id INTEGER NOT NULL,
            used_at TEXT NOT NULL,
            FOREIGN KEY (note_id) REFERENCES notes(id)
          )
        ''');
        debugPrint('[XiaoQi] DB: v2→v3 迁移完成（新增ai_usage表）');
      } catch (e) {
        debugPrint('[XiaoQi] DB: v2→v3 迁移失败: $e');
        rethrow;
      }
    }

    if (oldVersion < 4) {
      try {
        await db.execute("ALTER TABLE notes ADD COLUMN annotations_json TEXT");
        debugPrint('[XiaoQi] DB: v3→v4 迁移完成（新增annotations_json列）');
      } catch (e) {
        debugPrint('[XiaoQi] DB: v3→v4 迁移失败: $e');
        rethrow;
      }
    }

    if (oldVersion < 5) {
      try {
        await db.execute('''
          CREATE TABLE IF NOT EXISTS user (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            nickname TEXT NOT NULL DEFAULT '同学',
            created_at TEXT NOT NULL
          )
        ''');
        debugPrint('[XiaoQi] DB: v4→v5 迁移完成（新增user表）');
      } catch (e) {
        debugPrint('[XiaoQi] DB: v4→v5 迁移失败: $e');
        rethrow;
      }
    }

    if (oldVersion < 6) {
      try {
        try {
          await db.execute(
            "ALTER TABLE notes ADD COLUMN annotations_json TEXT",
          );
          debugPrint('[XiaoQi] DB: v5→v6 防御性添加 annotations_json 列成功');
        } catch (_) {
          // 列已存在，忽略
        }
        debugPrint('[XiaoQi] DB: v5→v6 迁移完成');
      } catch (e) {
        debugPrint('[XiaoQi] DB: v5→v6 迁移失败: $e');
        rethrow;
      }
    }

    if (oldVersion < 7) {
      try {
        await db.execute(
          "ALTER TABLE notes ADD COLUMN pdf_path TEXT NOT NULL DEFAULT ''",
        );
        debugPrint('[XiaoQi] DB: v6→v7 迁移完成（新增 pdf_path 列）');
      } catch (e) {
        debugPrint('[XiaoQi] DB: v6→v7 迁移失败: $e');
        rethrow;
      }
    }

    if (oldVersion < 8) {
      try {
        await db.execute(
          "ALTER TABLE notes ADD COLUMN original_photo_path TEXT NOT NULL DEFAULT ''",
        );
        await db.execute(
          "UPDATE notes SET original_photo_path = photo_path WHERE original_photo_path = ''",
        );
        debugPrint('[XiaoQi] DB: v7->v8 migration complete');
      } catch (e) {
        debugPrint('[XiaoQi] DB: v7->v8 migration failed: $e');
        rethrow;
      }
    }

    if (oldVersion < 9) {
      try {
        await db.execute('ALTER TABLE notes ADD COLUMN page_group_id TEXT');
        await db.execute(
          'ALTER TABLE notes ADD COLUMN page_group_index INTEGER',
        );
        await db.execute(
          'ALTER TABLE notes ADD COLUMN is_double_page INTEGER NOT NULL DEFAULT 0',
        );
        await db.execute(
          "ALTER TABLE notes ADD COLUMN source_photo_path TEXT NOT NULL DEFAULT ''",
        );
        await db.execute('''
          CREATE INDEX IF NOT EXISTS idx_notes_page_group
          ON notes(page_group_id, page_group_index)
        ''');
        debugPrint(
          '[XiaoQi] DB: v8->v9 double-page metadata migration complete',
        );
      } catch (e) {
        debugPrint('[XiaoQi] DB: v8->v9 migration failed: $e');
        rethrow;
      }
    }

    if (oldVersion < 10) {
      for (final sql in const [
        'ALTER TABLE notes ADD COLUMN capture_batch_id TEXT',
        'ALTER TABLE notes ADD COLUMN group_id TEXT',
        'ALTER TABLE notes ADD COLUMN group_index INTEGER',
        'ALTER TABLE notes ADD COLUMN captured_at TEXT',
        'ALTER TABLE notes ADD COLUMN capture_sequence INTEGER',
      ]) {
        try {
          await db.execute(sql);
        } catch (_) {}
      }
      await db.execute(
        'UPDATE notes SET group_id = page_group_id WHERE group_id IS NULL',
      );
      await db.execute(
        'UPDATE notes SET group_index = page_group_index WHERE group_index IS NULL',
      );
      await db.execute(
        'UPDATE notes SET captured_at = created_at WHERE captured_at IS NULL',
      );
      await db.execute(
        'UPDATE notes SET capture_sequence = id WHERE capture_sequence IS NULL',
      );
      await db.execute(
        '''CREATE INDEX IF NOT EXISTS idx_notes_capture_order
        ON notes(capture_batch_id, capture_sequence, captured_at, group_index, id)''',
      );
    }

    if (oldVersion < 11) {
      await db.execute('''
        CREATE TABLE IF NOT EXISTS notebooks (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          name TEXT NOT NULL,
          category TEXT NOT NULL DEFAULT '默认分类',
          description TEXT NOT NULL DEFAULT '',
          cover_index INTEGER NOT NULL DEFAULT 0,
          cover_path TEXT NOT NULL DEFAULT '',
          home_slot INTEGER,
          is_pinned INTEGER NOT NULL DEFAULT 0,
          pinned_at TEXT,
          created_at TEXT NOT NULL,
          updated_at TEXT NOT NULL,
          deleted_at TEXT,
          deleted_home_slot INTEGER,
          deleted_was_pinned INTEGER NOT NULL DEFAULT 0,
          deleted_pinned_at TEXT,
          is_archived INTEGER NOT NULL DEFAULT 0,
          is_deleted INTEGER NOT NULL DEFAULT 0
        )
      ''');
      final rows = await db.query(
        'notebooks',
        columns: ['id'],
        where: 'is_deleted = 0',
        orderBy: 'id ASC',
        limit: 1,
      );
      final now = DateTime.now().toIso8601String();
      final defaultNotebookId = rows.isNotEmpty
          ? rows.first['id'] as int
          : await db.insert('notebooks', {
              'name': '默认笔记本',
              'category': '随手记录',
              'description': '',
              'cover_index': 0,
              'cover_path': '',
              'home_slot': 0,
              'is_pinned': 0,
              'pinned_at': null,
              'created_at': now,
              'updated_at': now,
              'deleted_at': null,
              'deleted_home_slot': null,
              'deleted_was_pinned': 0,
              'deleted_pinned_at': null,
              'is_archived': 0,
              'is_deleted': 0,
            });
      for (final sql in const [
        'ALTER TABLE notes ADD COLUMN notebook_id INTEGER',
        "ALTER TABLE notes ADD COLUMN content_delta TEXT NOT NULL DEFAULT ''",
        "ALTER TABLE notes ADD COLUMN source_type TEXT NOT NULL DEFAULT 'text_note'",
      ]) {
        try {
          await db.execute(sql);
        } catch (_) {}
      }
      await db.update('notes', {
        'notebook_id': defaultNotebookId,
      }, where: 'notebook_id IS NULL');
      await db.execute('''
        CREATE INDEX IF NOT EXISTS idx_notes_notebook_updated
        ON notes(notebook_id, is_deleted, updated_at)
      ''');
    }

    if (oldVersion < 12) {
      for (final sql in const [
        "ALTER TABLE notebooks ADD COLUMN description TEXT NOT NULL DEFAULT ''",
        'ALTER TABLE notebooks ADD COLUMN home_slot INTEGER',
        'ALTER TABLE notebooks ADD COLUMN is_pinned INTEGER NOT NULL DEFAULT 0',
        'ALTER TABLE notebooks ADD COLUMN pinned_at TEXT',
        'ALTER TABLE notebooks ADD COLUMN deleted_at TEXT',
      ]) {
        try {
          await db.execute(sql);
        } catch (_) {}
      }
      final activeRows = await db.query(
        'notebooks',
        columns: ['id'],
        where: 'is_deleted = 0 AND is_archived = 0',
        orderBy: 'updated_at DESC, id ASC',
        limit: 7,
      );
      for (var index = 0; index < activeRows.length; index++) {
        await db.update(
          'notebooks',
          {'home_slot': index},
          where: 'id = ? AND home_slot IS NULL',
          whereArgs: [activeRows[index]['id']],
        );
      }
    }

    if (oldVersion < 13) {
      for (final sql in const [
        "ALTER TABLE notebooks ADD COLUMN cover_path TEXT NOT NULL DEFAULT ''",
        'ALTER TABLE notebooks ADD COLUMN deleted_home_slot INTEGER',
        'ALTER TABLE notebooks ADD COLUMN deleted_was_pinned INTEGER NOT NULL DEFAULT 0',
        'ALTER TABLE notebooks ADD COLUMN deleted_pinned_at TEXT',
      ]) {
        try {
          await db.execute(sql);
        } catch (_) {
          // Defensive for databases created from intermediate development builds.
        }
      }
      await _compactHomeSlots(db);
    }

    if (oldVersion < 14) {
      for (final sql in const [
        'ALTER TABLE notes ADD COLUMN book_id INTEGER',
        'ALTER TABLE notes ADD COLUMN capture_page_id INTEGER',
      ]) {
        try {
          await db.execute(sql);
        } catch (_) {
          // Defensive for intermediate development databases.
        }
      }
      await _createBookRecognitionTables(db);
    }

    if (oldVersion < 15) {
      await _createBookLearningTables(db);
    }

    if (oldVersion < 16) {
      for (final sql in const [
        'ALTER TABLE notes ADD COLUMN is_pinned INTEGER NOT NULL DEFAULT 0',
        'ALTER TABLE notes ADD COLUMN pinned_at TEXT',
      ]) {
        try {
          await db.execute(sql);
        } catch (_) {
          // Defensive for intermediate development databases.
        }
      }
      await db.execute('''
        CREATE INDEX IF NOT EXISTS idx_notes_book_pinned_updated
        ON notes(book_id, is_deleted, is_pinned, pinned_at, updated_at)
      ''');
    }

    if (oldVersion < 17) {
      for (final sql in const [
        "ALTER TABLE books ADD COLUMN cover_type TEXT NOT NULL DEFAULT 'auto'",
        "ALTER TABLE books ADD COLUMN cover_template TEXT NOT NULL DEFAULT 'mist'",
      ]) {
        try {
          await db.execute(sql);
        } catch (_) {
          // Defensive for development databases that already contain a field.
        }
      }
    }

    if (oldVersion < 18) {
      for (final sql in const [
        "ALTER TABLE books ADD COLUMN description TEXT NOT NULL DEFAULT ''",
        "ALTER TABLE books ADD COLUMN toc_json TEXT NOT NULL DEFAULT '[]'",
        "ALTER TABLE books ADD COLUMN external_links_json TEXT NOT NULL DEFAULT '[]'",
        "ALTER TABLE books ADD COLUMN metadata_sources_json TEXT NOT NULL DEFAULT '[]'",
        "ALTER TABLE books ADD COLUMN metadata_updated_at TEXT NOT NULL DEFAULT ''",
      ]) {
        try {
          await db.execute(sql);
        } catch (_) {
          // Defensive for development databases built from an intermediate
          // metadata-plugin branch.
        }
      }
    }

    if (oldVersion < 19) {
      try {
        await db.execute(
          "ALTER TABLE capture_batches ADD COLUMN reader_collection_id TEXT NOT NULL DEFAULT ''",
        );
      } catch (_) {
        // Development databases may already contain the column.
      }
      await db.execute('''
        UPDATE capture_batches
        SET reader_collection_id = id
        WHERE reader_collection_id IS NULL OR reader_collection_id = ''
      ''');
      await db.execute('''
        CREATE INDEX IF NOT EXISTS idx_capture_batches_reader_collection
        ON capture_batches(reader_collection_id, updated_at)
      ''');
      debugPrint('[XiaoQi] DB: v18→v19 书页阅读集合迁移完成');
    }

    if (oldVersion < 21 && newVersion >= 21) {
      await _createBookSourceTables(db);
      debugPrint('[XiaoQi] DB: v20→v21 电子书来源表迁移完成');
    }

    if (oldVersion < 22 && newVersion >= 22) {
      for (final sql in const [
        "ALTER TABLE book_sources ADD COLUMN catalog_status TEXT NOT NULL DEFAULT 'not_started'",
        "ALTER TABLE book_sources ADD COLUMN catalog_source_kind TEXT NOT NULL DEFAULT ''",
        "ALTER TABLE book_sources ADD COLUMN catalog_json TEXT NOT NULL DEFAULT '[]'",
        "ALTER TABLE book_sources ADD COLUMN catalog_updated_at TEXT NOT NULL DEFAULT ''",
      ]) {
        try {
          await db.execute(sql);
        } catch (_) {
          // Development databases may already contain the catalog columns.
        }
      }
      await _createBookSourceTables(db);
      debugPrint('[XiaoQi] DB: v21→v22 PDF 目录字段迁移完成');
    }

    if (oldVersion < 23 && newVersion >= 23) {
      try {
        await db.execute(
          'ALTER TABLE book_sources ADD COLUMN catalog_parser_version INTEGER NOT NULL DEFAULT 0',
        );
      } catch (_) {
        // Development databases may already contain the parser version.
      }
      debugPrint('[XiaoQi] DB: v22→v23 PDF 目录解析器版本迁移完成');
    }

    if (oldVersion < 24 && newVersion >= 24) {
      for (final sql in const [
        "ALTER TABLE book_sources ADD COLUMN catalog_run_id TEXT NOT NULL DEFAULT ''",
        "ALTER TABLE book_source_catalog_revisions ADD COLUMN run_id TEXT NOT NULL DEFAULT ''",
        "ALTER TABLE book_source_catalog_revisions ADD COLUMN content_hash TEXT NOT NULL DEFAULT ''",
        "ALTER TABLE book_source_catalog_revisions ADD COLUMN parser_version INTEGER NOT NULL DEFAULT 0",
      ]) {
        try {
          await db.execute(sql);
        } catch (_) {
          // Existing development databases may already contain these fields.
        }
      }
      debugPrint('[XiaoQi] DB: v23→v24 PDF 目录任务版本与来源字段迁移完成');
    }

    if (oldVersion < 25 && newVersion >= 25) {
      try {
        await db.execute(
          "ALTER TABLE book_sources ADD COLUMN format TEXT NOT NULL DEFAULT 'pdf'",
        );
      } catch (_) {
        // Development databases may already contain the format column.
      }
      debugPrint('[XiaoQi] DB: v24→v25 书籍来源格式字段迁移完成');
    }

    if (oldVersion < 26 && newVersion >= 26) {
      try {
        await db.execute(
          "ALTER TABLE book_sources ADD COLUMN is_primary INTEGER NOT NULL DEFAULT 0",
        );
      } catch (_) {
        // Development databases may already contain the primary-source flag.
      }
      debugPrint('[XiaoQi] DB: v25→v26 当前正文来源字段迁移完成');
    }

    if (oldVersion < 27 && newVersion >= 27) {
      for (final sql in const [
        "ALTER TABLE book_sources ADD COLUMN origin_uri TEXT NOT NULL DEFAULT ''",
        "ALTER TABLE book_sources ADD COLUMN canonical_uri TEXT NOT NULL DEFAULT ''",
        "ALTER TABLE book_sources ADD COLUMN captured_at TEXT NOT NULL DEFAULT ''",
        "ALTER TABLE book_sources ADD COLUMN package_manifest_path TEXT NOT NULL DEFAULT ''",
        "ALTER TABLE book_sources ADD COLUMN source_version_id TEXT NOT NULL DEFAULT ''",
        "ALTER TABLE book_sources ADD COLUMN document_parser_version INTEGER NOT NULL DEFAULT 0",
      ]) {
        try {
          await db.execute(sql);
        } catch (_) {
          // Development databases may already contain these optional fields.
        }
      }
      debugPrint('[XiaoQi] DB: v26→v27 网页资料来源字段迁移完成');
    }

    if (oldVersion < 28 && newVersion >= 28) {
      for (final sql in const [
        "ALTER TABLE capture_pages ADD COLUMN input_kind TEXT NOT NULL DEFAULT 'legacy_unknown'",
        "ALTER TABLE capture_pages ADD COLUMN placement_json TEXT NOT NULL DEFAULT ''",
        "ALTER TABLE capture_source_links ADD COLUMN replaces_link_id INTEGER",
      ]) {
        try {
          await db.execute(sql);
        } catch (_) {
          // Existing development databases may already contain the field.
        }
      }
      await _createCaptureSourceLinkTables(db);
      debugPrint('[XiaoQi] DB: v27→v28 图片识别文本来源关联字段迁移完成');
    }

    if (oldVersion < 29 && newVersion >= 29) {
      await _createBookSourceRevisionTables(db);
      debugPrint('[XiaoQi] DB: v28→v29 电子资料编辑版本迁移完成');
    }

    if (oldVersion < 30 && newVersion >= 30) {
      try {
        await db.execute(
          'ALTER TABLE books ADD COLUMN is_in_reading_space INTEGER NOT NULL DEFAULT 1',
        );
      } catch (_) {
        // Some development databases may already contain the field.
      }
      debugPrint('[XiaoQi] DB: v29→v30 书籍在读空间归属迁移完成');
    }

    if (oldVersion < 31 && newVersion >= 31) {
      await _createChatNoteSourceTable(db);
      debugPrint('[XiaoQi] DB: v30→v31 聊天笔记来源快照迁移完成');
    }

    if (oldVersion < 32 && newVersion >= 32) {
      await _createNoteAttachmentTable(db);
      debugPrint('[XiaoQi] DB: v31→v32 笔记附件迁移完成');
    }

    if (oldVersion < 33 && newVersion >= 33) {
      for (final sql in const [
        "ALTER TABLE books ADD COLUMN deleted_at TEXT",
        "ALTER TABLE books ADD COLUMN is_deleted INTEGER NOT NULL DEFAULT 0",
      ]) {
        try {
          await db.execute(sql);
        } catch (_) {}
      }
      await _createNoteRelationTables(db);
      await db.execute('''
        INSERT OR IGNORE INTO note_book_references
          (note_id, book_id, book_name, book_page, is_primary, created_at)
        SELECT id, book_id, book_name, book_page, 1, COALESCE(created_at, '')
        FROM notes
        WHERE book_id IS NOT NULL
      ''');
      debugPrint('[XiaoQi] DB: v32→v33 笔记引用与回收批次迁移完成');
    }
    if (oldVersion < 34 && newVersion >= 34) {
      await db.execute('ALTER TABLE notebooks ADD COLUMN book_id INTEGER');
      await db.execute(
        'ALTER TABLE notebooks ADD COLUMN is_default INTEGER NOT NULL DEFAULT 0',
      );
      await db.execute(
        'ALTER TABLE note_book_references ADD COLUMN is_manual INTEGER NOT NULL DEFAULT 0',
      );
      await db.execute(
        'UPDATE note_book_references SET is_manual = 1 WHERE is_primary = 0',
      );
      await db.execute('''UPDATE notebooks SET is_default = 1 WHERE id = (
        SELECT id FROM notebooks WHERE is_deleted = 0 AND is_archived = 0
        ORDER BY CASE WHEN name = '默认笔记本' THEN 0 ELSE 1 END, id LIMIT 1
      )''');
      await _createNotebookBookIndexes(db);
      await _defaultNotebookId(db);
    }
    if (oldVersion < 35 && newVersion >= 35) {
      await _createLearningNoteTables(db);
    }
    if (oldVersion < 36 && newVersion >= 36) {
      await _createCompanionTables(db);
    }
    if (oldVersion < 37 && newVersion >= 37) {
      await _createCompanionAnnotationTable(db);
    }
    if (oldVersion < 38 && newVersion >= 38) {
      await db.execute(
        "ALTER TABLE notes ADD COLUMN private_account_scope TEXT NOT NULL DEFAULT ''",
      );
      await _createCompanionNoteSnapshots(db);
      await createCompanionAnnotationSyncTables(db);
    }
    if (oldVersion < 39 && newVersion >= 39) {
      await createLearningSpaceTables(db);
    }
    if (oldVersion < 41 && newVersion >= 41) {
      await _createNoteBodyVersions(db);
    }
    if (oldVersion < 43 && newVersion >= 43) await _createNoteEditorTables(db);
    if (oldVersion < 44 && newVersion >= 44) {
      await _createConversationNotesTables(db);
    }
    if (oldVersion < 45 && newVersion >= 45) await upgradeTaskLibrary(db);
    if (oldVersion < 46 && newVersion >= 46) {
      for (final table in ['notes', 'note_body_versions']) {
        final columns = await db.rawQuery('PRAGMA table_info($table)');
        if (columns.isNotEmpty && !columns.any((c) => c['name'] == 'paper_json')) {
          await db.execute("ALTER TABLE $table ADD COLUMN paper_json TEXT NOT NULL DEFAULT ''");
        }
      }
    }
    if (oldVersion < 48 && newVersion >= 48) await _createActionReceipts(db);
    if (oldVersion < 47 && newVersion >= 47) {
      await _createNoteExcerptTables(db);
    }
    if (oldVersion < 42 && newVersion >= 42) {
      final columns = await db.rawQuery('PRAGMA table_info(note_attachments)');
      if (!columns.any((column) => column['name'] == 'is_inline')) {
        await db.execute(
          'ALTER TABLE note_attachments ADD COLUMN is_inline INTEGER NOT NULL DEFAULT 0',
        );
      }
    }
  }

  static Future<void> _createActionReceipts(DatabaseExecutor db) =>
      db.execute('''CREATE TABLE IF NOT EXISTS app_action_receipts(
          scope TEXT NOT NULL, operation_id TEXT NOT NULL, digest TEXT NOT NULL,
          result TEXT, PRIMARY KEY(scope,operation_id))''');

  static Future<void> _createCompanionNoteSnapshots(DatabaseExecutor db) =>
      db.execute('''
        CREATE TABLE IF NOT EXISTS companion_annotation_note_snapshots (
          note_id INTEGER PRIMARY KEY,
          scope TEXT NOT NULL,
          annotation_id TEXT NOT NULL,
          revision TEXT NOT NULL,
          book_id INTEGER NOT NULL,
          source_id INTEGER NOT NULL,
          selection TEXT NOT NULL,
          UNIQUE(scope, annotation_id, revision)
        )
      ''');

  static Future<String?> currentPrivateNoteScope() async {
    final id = AccountStorage.current.accountId;
    if (id != null) return sha256.convert(utf8.encode(id)).toString();
    final cloud = CapabilityCloudSync.instance;
    try {
      final revision = cloud.emailSessionRevision.value;
      final hasSession = await cloud.hasEmailSession;
      final email = hasSession
          ? (await cloud.signedInAccountId)?.trim().toLowerCase()
          : null;
      if (revision != cloud.emailSessionRevision.value) return null;
      if (!hasSession) return 'local';
      if (email == null || email.isEmpty) return null;
      return sha256.convert(utf8.encode(email)).toString();
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  static String activeNotebook(String alias) =>
      "($alias.notebook_id IS NULL OR EXISTS (SELECT 1 FROM notebooks active_nb WHERE active_nb.id=$alias.notebook_id AND active_nb.is_deleted=0 AND active_nb.is_archived=0))";

  static String visibleNote(String alias) =>
      """COALESCE(NULLIF($alias.private_account_scope, ''),
      (SELECT owner.scope FROM conversation_note_notebooks owner
        WHERE owner.notebook_id=$alias.notebook_id),'') IN ('', ?)""";

  static Future<String> visibleNoteScope() async =>
      await currentPrivateNoteScope() ?? '-';

  Future<String> _requireVisibleNote(
    DatabaseExecutor executor,
    int noteId,
    String? scope,
  ) async {
    final rows = await executor.query(
      'notes',
      columns: ['private_account_scope'],
      where: 'id = ? AND ${visibleNote('notes')}',
      whereArgs: [noteId, scope ?? '-'],
    );
    if (rows.isEmpty) throw StateError('笔记在当前账号不可用');
    return rows.single['private_account_scope'] as String;
  }

  Future<({int noteId, bool created})> saveCompanionAnnotationSnapshot({
    required String scope,
    required String annotationId,
    required String revision,
    required int bookId,
    required int sourceId,
    required Map<String, Object?> selection,
    required Note note,
    required List<NoteAttachment> attachments,
  }) async {
    if (scope != await currentPrivateNoteScope()) throw StateError('账号已切换');
    final db = await database;
    return db.transaction((txn) async {
      final existing = await txn.rawQuery(
        '''SELECT n.id, n.is_deleted, ${activeNotebook('n')} AS available FROM companion_annotation_note_snapshots s
        JOIN notes n ON n.id = s.note_id
        WHERE s.scope = ? AND s.annotation_id = ? AND s.revision = ?''',
        [scope, annotationId, revision],
      );
      if (existing.isNotEmpty) {
        final row = existing.single;
        if (row['available'] != 1) throw StateError('原笔记本已归档或删除');
        final id = row['id'] as int;
        if (row['is_deleted'] == 1) {
          await txn.update(
            'notes',
            {'is_deleted': 0, 'updated_at': note.updatedAt},
            where: 'id = ?',
            whereArgs: [id],
          );
          await txn.delete(
            'note_recycle_items',
            where: 'note_id = ?',
            whereArgs: [id],
          );
        }
        return (noteId: id, created: false);
      }

      final book = await txn.query(
        'books',
        columns: ['title'],
        where: 'id = ? AND is_deleted = 0',
        whereArgs: [bookId],
      );
      final map = {
        ...note.toMap(),
        'private_account_scope': scope,
        'notebook_id': book.isEmpty
            ? await _defaultNotebookId(txn)
            : await _bookNotebookId(txn, bookId),
        'book_id': book.isEmpty ? null : bookId,
        'book_name': book.isEmpty ? note.bookName : book.single['title'],
      };
      final noteId = await txn.insert('notes', map);
      final sources = await txn.query(
        'book_sources',
        columns: ['content_hash'],
        where: 'id = ? AND book_id = ?',
        whereArgs: [sourceId, bookId],
        limit: 1,
      );
      final sourceHash = sources.firstOrNull?['content_hash'] as String?;
      await txn.insert('companion_annotation_note_snapshots', {
        'note_id': noteId,
        'scope': scope,
        'annotation_id': annotationId,
        'revision': revision,
        'book_id': bookId,
        'source_id': sourceId,
        'selection': jsonEncode({
          ...selection,
          if (sourceHash != null && sourceHash.isNotEmpty)
            'source_content_hash': sourceHash,
        }),
      });
      for (final attachment in attachments) {
        await txn.insert(
          'note_attachments',
          attachment.toMap(forNoteId: noteId),
        );
      }
      await _syncNoteRelations(txn, noteId, map);
      await _touchNotebook(txn, map['notebook_id'] as int?, note.updatedAt);
      return (noteId: noteId, created: true);
    });
  }

  Future<Map<String, Object?>?> queryCompanionAnnotationSnapshot(
    int noteId,
  ) async {
    final db = await database;
    final scope = await visibleNoteScope();
    final rows = await db.query(
      'companion_annotation_note_snapshots',
      where: 'note_id = ? AND scope = ?',
      whereArgs: [noteId, scope],
      limit: 1,
    );
    return rows.singleOrNull;
  }

  Future<int?> existingCompanionAnnotationSnapshotId({
    required String scope,
    required String annotationId,
    required String revision,
  }) async {
    if (scope != await currentPrivateNoteScope()) throw StateError('账号已切换');
    final db = await database;
    final rows = await db.rawQuery(
      '''SELECT s.note_id FROM companion_annotation_note_snapshots s
      JOIN notes n ON n.id = s.note_id
      WHERE s.scope = ? AND s.annotation_id = ? AND s.revision = ?
      AND n.private_account_scope = s.scope AND n.is_deleted = 0 AND ${activeNotebook('n')}''',
      [scope, annotationId, revision],
    );
    return rows.singleOrNull?['note_id'] as int?;
  }

  Future<void> detachPrivateNotesForDeletedBooks(
    DatabaseExecutor txn,
    List<int> bookIds,
  ) async {
    final marks = List.filled(bookIds.length, '?').join(',');
    final rows = await txn.rawQuery(
      '''SELECT n.* , b.book_id AS notebook_book_id
      FROM notes n LEFT JOIN notebooks b ON b.id = n.notebook_id
      WHERE n.private_account_scope != '' AND (
        n.book_id IN ($marks) OR b.book_id IN ($marks)
      )''',
      [...bookIds, ...bookIds],
    );
    for (final row in rows) {
      final noteId = row['id'] as int;
      final detachBook = bookIds.contains(row['book_id']);
      final notebookId = bookIds.contains(row['notebook_book_id'])
          ? await _defaultNotebookId(txn)
          : row['notebook_id'];
      await txn.update(
        'notes',
        {'notebook_id': notebookId, if (detachBook) 'book_id': null},
        where: 'id = ?',
        whereArgs: [noteId],
      );
      await txn.delete(
        'note_book_references',
        where: 'note_id = ? AND book_id IN ($marks)',
        whereArgs: [noteId, ...bookIds],
      );
      await txn.update(
        'note_source_snapshots',
        {'is_primary': 0},
        where: 'note_id = ? AND book_id IN ($marks)',
        whereArgs: [noteId, ...bookIds],
      );
    }
  }

  static Future<void> _createCompanionAnnotationTable(
    DatabaseExecutor db,
  ) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS companion_annotations (
        id TEXT PRIMARY KEY,
        scope TEXT NOT NULL,
        book_id INTEGER NOT NULL,
        source_id INTEGER NOT NULL,
        selection_key TEXT NOT NULL,
        revision TEXT NOT NULL,
        updated_at INTEGER NOT NULL,
        is_deleted INTEGER NOT NULL DEFAULT 0,
        body TEXT NOT NULL
      )
    ''');
    await db.execute('''
      CREATE UNIQUE INDEX IF NOT EXISTS companion_annotation_active_selection
      ON companion_annotations(scope, book_id, source_id, selection_key)
      WHERE is_deleted = 0
    ''');
  }

  static Future<void> _createCompanionTables(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS companion_translations (
        cache_key TEXT PRIMARY KEY,
        source_id INTEGER NOT NULL,
        body TEXT NOT NULL,
        saved_at INTEGER NOT NULL
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS companion_ink (
        source_id INTEGER NOT NULL,
        location TEXT NOT NULL,
        drawing TEXT NOT NULL,
        PRIMARY KEY(source_id, location)
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS companion_note_sources (
        note_id INTEGER PRIMARY KEY,
        source_id INTEGER NOT NULL,
        locator TEXT NOT NULL
      )
    ''');
  }

  static Future<void> _createLearningNoteTables(DatabaseExecutor db) async {
    await db.execute(
      'CREATE TABLE IF NOT EXISTS learning_note_topics (scope TEXT NOT NULL, topic_id TEXT NOT NULL, note_id INTEGER NOT NULL, PRIMARY KEY(scope, topic_id))',
    );
    await db.execute(
      'CREATE TABLE IF NOT EXISTS learning_note_queue (scope TEXT NOT NULL, receipt_id TEXT NOT NULL, payload TEXT NOT NULL, status TEXT NOT NULL DEFAULT \'pending\', error TEXT, note_id INTEGER, applied_at TEXT, PRIMARY KEY(scope, receipt_id))',
    );
  }

  static Future<void> _createNotebookBookIndexes(DatabaseExecutor db) async {
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_notebooks_book ON notebooks(book_id, is_deleted, is_archived)',
    );
    await db.execute(
      'CREATE UNIQUE INDEX IF NOT EXISTS idx_notebooks_default ON notebooks(is_default) WHERE is_default = 1 AND is_deleted = 0',
    );
  }

  static Future<void> _createNoteAttachmentTable(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS note_attachments (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        note_id INTEGER NOT NULL,
        name TEXT NOT NULL,
        relative_path TEXT NOT NULL,
        kind TEXT NOT NULL DEFAULT 'file',
        mime_type TEXT,
        is_inline INTEGER NOT NULL DEFAULT 0,
        position INTEGER NOT NULL DEFAULT 0,
        created_at TEXT NOT NULL
      )
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_note_attachments_note_order
      ON note_attachments(note_id, position, id)
    ''');
  }

  static Future<void> _createNoteBodyVersions(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS note_body_versions (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        note_id INTEGER NOT NULL,
        title TEXT NOT NULL,
        content TEXT NOT NULL,
        content_delta TEXT NOT NULL,
        paper_json TEXT NOT NULL DEFAULT '',
        updated_at TEXT NOT NULL
      )
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_note_body_versions_note
      ON note_body_versions(note_id, id DESC)
    ''');
    await db.execute('''
      CREATE TRIGGER IF NOT EXISTS delete_note_body_versions
      AFTER DELETE ON notes
      FOR EACH ROW
      BEGIN
        DELETE FROM note_body_versions WHERE note_id = OLD.id;
      END
    ''');
  }

  static Future<void> _createChatNoteSourceTable(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS note_chat_sources (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        note_id INTEGER NOT NULL,
        conversation_id TEXT NOT NULL,
        message_id TEXT NOT NULL,
        capture_kind TEXT NOT NULL,
        source_text TEXT NOT NULL,
        captured_at TEXT NOT NULL
      )
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_note_chat_sources_note
      ON note_chat_sources(note_id, captured_at)
    ''');
  }

  static Future<void> _createNoteRelationTables(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS note_relations (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        note_id INTEGER NOT NULL,
        related_note_id INTEGER NOT NULL,
        relation_type TEXT NOT NULL DEFAULT 'body_link',
        created_at TEXT NOT NULL,
        UNIQUE(note_id, related_note_id, relation_type)
      )
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_note_relations_target
      ON note_relations(related_note_id, created_at)
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS note_book_references (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        note_id INTEGER NOT NULL,
        book_id INTEGER NOT NULL,
        book_name TEXT NOT NULL DEFAULT '',
        book_page TEXT NOT NULL DEFAULT '',
        is_primary INTEGER NOT NULL DEFAULT 0,
        created_at TEXT NOT NULL,
        UNIQUE(note_id, book_id)
      )
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_note_book_references_book
      ON note_book_references(book_id, note_id)
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS note_source_snapshots (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        note_id INTEGER NOT NULL,
        book_id INTEGER,
        book_name TEXT NOT NULL DEFAULT '',
        book_page TEXT NOT NULL DEFAULT '',
        capture_page_id INTEGER,
        created_at TEXT NOT NULL,
        is_primary INTEGER NOT NULL DEFAULT 1
      )
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_note_source_snapshots_note
      ON note_source_snapshots(note_id, is_primary, created_at)
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS note_recycle_batches (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        deleted_at TEXT NOT NULL,
        expires_at TEXT NOT NULL
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS note_recycle_items (
        batch_id INTEGER NOT NULL,
        note_id INTEGER NOT NULL,
        book_id INTEGER,
        reason TEXT NOT NULL DEFAULT 'manual',
        PRIMARY KEY(batch_id, note_id)
      )
    ''');
  }

  static Future<void> _createBookSourceRevisionTables(
    DatabaseExecutor db,
  ) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS book_source_document_revisions (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        source_id INTEGER NOT NULL,
        base_content_hash TEXT NOT NULL,
        document_hash TEXT NOT NULL,
        document_json TEXT NOT NULL,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        is_active INTEGER NOT NULL DEFAULT 1,
        UNIQUE(source_id, document_hash)
      )
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_book_source_revisions_active
      ON book_source_document_revisions(source_id, is_active, updated_at)
    ''');
  }

  static Future<void> _createCaptureSourceLinkTables(
    DatabaseExecutor db,
  ) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS capture_source_links (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        capture_page_id INTEGER NOT NULL,
        target_source_id INTEGER NOT NULL,
        target_source_version_id TEXT NOT NULL DEFAULT '',
        anchor_kind TEXT NOT NULL,
        anchor_json TEXT NOT NULL DEFAULT '{}',
        anchor_key TEXT NOT NULL,
        mode TEXT NOT NULL,
        created_by TEXT NOT NULL DEFAULT 'user_confirmed',
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        detached_at TEXT,
        detach_reason TEXT NOT NULL DEFAULT '',
        replaces_link_id INTEGER,
        FOREIGN KEY (capture_page_id) REFERENCES capture_pages(id),
        FOREIGN KEY (target_source_id) REFERENCES book_sources(id)
      )
    ''');
    await db.execute('''
      CREATE UNIQUE INDEX IF NOT EXISTS idx_capture_source_links_page_active
      ON capture_source_links(capture_page_id)
      WHERE detached_at IS NULL
    ''');
    await db.execute('''
      CREATE UNIQUE INDEX IF NOT EXISTS idx_capture_source_links_target_active
      ON capture_source_links(target_source_id, anchor_key)
      WHERE detached_at IS NULL
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_capture_source_links_source_active
      ON capture_source_links(target_source_id, detached_at, updated_at)
    ''');
  }

  static Future<void> _createBookSourceTables(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS book_sources (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        book_id INTEGER NOT NULL,
        kind TEXT NOT NULL DEFAULT 'book_file',
        format TEXT NOT NULL DEFAULT 'pdf',
        is_primary INTEGER NOT NULL DEFAULT 0,
        display_name TEXT NOT NULL,
        file_path TEXT NOT NULL,
        file_size INTEGER NOT NULL DEFAULT 0,
        content_hash TEXT NOT NULL,
        origin_uri TEXT NOT NULL DEFAULT '',
        canonical_uri TEXT NOT NULL DEFAULT '',
        captured_at TEXT NOT NULL DEFAULT '',
        package_manifest_path TEXT NOT NULL DEFAULT '',
        source_version_id TEXT NOT NULL DEFAULT '',
        document_parser_version INTEGER NOT NULL DEFAULT 0,
        status TEXT NOT NULL DEFAULT 'ready',
        catalog_status TEXT NOT NULL DEFAULT 'not_started',
        catalog_source_kind TEXT NOT NULL DEFAULT '',
        catalog_json TEXT NOT NULL DEFAULT '[]',
        catalog_updated_at TEXT NOT NULL DEFAULT '',
        catalog_parser_version INTEGER NOT NULL DEFAULT 0,
        catalog_run_id TEXT NOT NULL DEFAULT '',
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        UNIQUE(book_id, content_hash),
        FOREIGN KEY (book_id) REFERENCES books(id)
      )
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_book_sources_book_updated
      ON book_sources(book_id, updated_at)
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS book_source_catalog_revisions (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        source_id INTEGER NOT NULL,
        revision_kind TEXT NOT NULL,
        entries_json TEXT NOT NULL DEFAULT '[]',
        run_id TEXT NOT NULL DEFAULT '',
        content_hash TEXT NOT NULL DEFAULT '',
        parser_version INTEGER NOT NULL DEFAULT 0,
        created_at TEXT NOT NULL,
        FOREIGN KEY (source_id) REFERENCES book_sources(id)
      )
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_book_source_catalog_revisions_source
      ON book_source_catalog_revisions(source_id, created_at)
    ''');
  }

  static Future<void> _createBookRecognitionTables(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS books (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        canonical_key TEXT NOT NULL UNIQUE,
        title TEXT NOT NULL,
        authors TEXT NOT NULL DEFAULT '',
        publisher TEXT NOT NULL DEFAULT '',
        edition TEXT NOT NULL DEFAULT '',
        published_date TEXT NOT NULL DEFAULT '',
        description TEXT NOT NULL DEFAULT '',
        toc_json TEXT NOT NULL DEFAULT '[]',
        external_links_json TEXT NOT NULL DEFAULT '[]',
        metadata_sources_json TEXT NOT NULL DEFAULT '[]',
        metadata_updated_at TEXT NOT NULL DEFAULT '',
        isbn_10 TEXT NOT NULL DEFAULT '',
        isbn_13 TEXT NOT NULL DEFAULT '',
        cover_url TEXT NOT NULL DEFAULT '',
        cover_path TEXT NOT NULL DEFAULT '',
        cover_type TEXT NOT NULL DEFAULT 'auto',
        cover_template TEXT NOT NULL DEFAULT 'mist',
        source TEXT NOT NULL DEFAULT 'mock',
        source_id TEXT NOT NULL DEFAULT '',
        is_custom INTEGER NOT NULL DEFAULT 0,
        is_pinned INTEGER NOT NULL DEFAULT 0,
        is_in_reading_space INTEGER NOT NULL DEFAULT 1,
        pinned_at TEXT,
        last_studied_at TEXT,
        deleted_at TEXT,
        is_deleted INTEGER NOT NULL DEFAULT 0,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS capture_batches (
        id TEXT PRIMARY KEY,
        status TEXT NOT NULL DEFAULT 'captured',
        selected_book_id INTEGER,
        recognition_confidence TEXT NOT NULL DEFAULT 'unknown',
        reader_collection_id TEXT NOT NULL DEFAULT '',
        error_message TEXT,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS capture_pages (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        batch_id TEXT NOT NULL,
        page_order INTEGER NOT NULL,
        original_path TEXT NOT NULL,
        processed_path TEXT NOT NULL DEFAULT '',
        ocr_json TEXT,
        edited_text TEXT NOT NULL DEFAULT '',
        printed_page TEXT NOT NULL DEFAULT '',
        page_number_source TEXT NOT NULL DEFAULT 'unknown',
        status TEXT NOT NULL DEFAULT 'captured',
        input_kind TEXT NOT NULL DEFAULT 'legacy_unknown',
        placement_json TEXT NOT NULL DEFAULT '',
        error_message TEXT,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        UNIQUE(batch_id, page_order)
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS book_recognition_history (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        book_id INTEGER NOT NULL UNIQUE,
        confirmed_count INTEGER NOT NULL DEFAULT 0,
        corrected_count INTEGER NOT NULL DEFAULT 0,
        last_confirmed_at TEXT NOT NULL,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      )
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_capture_pages_batch_order
      ON capture_pages(batch_id, page_order)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_capture_batches_reader_collection
      ON capture_batches(reader_collection_id, updated_at)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_book_history_recent
      ON book_recognition_history(last_confirmed_at DESC)
    ''');
  }

  static Future<void> _createBookLearningTables(DatabaseExecutor db) async {
    for (final sql in const [
      'ALTER TABLE books ADD COLUMN is_pinned INTEGER NOT NULL DEFAULT 0',
      'ALTER TABLE books ADD COLUMN pinned_at TEXT',
      'ALTER TABLE books ADD COLUMN last_studied_at TEXT',
    ]) {
      try {
        await db.execute(sql);
      } catch (_) {
        // A newly-created database already has the column and development
        // builds can contain a partial v15 migration.
      }
    }

    await db.execute('''
      CREATE TABLE IF NOT EXISTS book_study_activity (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        book_id INTEGER NOT NULL,
        activity_date TEXT NOT NULL,
        last_active_at TEXT NOT NULL,
        action_count INTEGER NOT NULL DEFAULT 1,
        UNIQUE(book_id, activity_date)
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS book_categories (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL,
        normalized_name TEXT NOT NULL UNIQUE,
        is_system INTEGER NOT NULL DEFAULT 0,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS book_category_links (
        book_id INTEGER NOT NULL,
        category_id INTEGER NOT NULL,
        created_at TEXT NOT NULL,
        PRIMARY KEY(book_id, category_id)
      )
    ''');

    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_notes_book_updated
      ON notes(book_id, is_deleted, updated_at)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_books_pinned_studied
      ON books(is_pinned, last_studied_at, created_at)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_book_activity_date
      ON book_study_activity(book_id, activity_date)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_book_category_category
      ON book_category_links(category_id, book_id)
    ''');

    final now = DateTime.now().toIso8601String();
    for (final category in const [
      '文学',
      '哲学',
      '心灵成长',
      '历史',
      '社会科学',
      '经济管理',
      '语文',
      '数学',
      '英语',
      '物理',
      '化学',
      '生物',
      '计算机',
      '其他',
    ]) {
      await db.insert('book_categories', {
        'name': category,
        'normalized_name': category.toLowerCase(),
        'is_system': 1,
        'created_at': now,
        'updated_at': now,
      }, conflictAlgorithm: ConflictAlgorithm.ignore);
    }
  }

  @visibleForTesting
  Future<void> migrateForTesting(Database db, int oldVersion, int newVersion) {
    return _onUpgrade(db, oldVersion, newVersion);
  }

  @visibleForTesting
  void useDatabaseForTesting(Database? db) {
    _database = db;
  }

  @visibleForTesting
  Future<void> createForTesting(Database db) => _onCreate(db, _dbVersion);

  // ========================
  // 通用插入
  // ========================

  Future<int> _defaultNotebookId(DatabaseExecutor executor) async {
    final rows = await executor.query(
      'notebooks',
      columns: ['id'],
      where: 'is_default = 1 AND is_deleted = 0 AND is_archived = 0',
      orderBy: 'id ASC',
      limit: 1,
    );
    if (rows.isNotEmpty) return rows.first['id'] as int;
    final now = DateTime.now().toIso8601String();
    return executor.insert('notebooks', {
      'name': '默认笔记本',
      'is_default': 1,
      'category': '随手记录',
      'description': '',
      'cover_index': 0,
      'cover_path': '',
      'home_slot': 0,
      'is_pinned': 0,
      'pinned_at': null,
      'created_at': now,
      'updated_at': now,
      'deleted_at': null,
      'deleted_home_slot': null,
      'deleted_was_pinned': 0,
      'deleted_pinned_at': null,
      'is_archived': 0,
      'is_deleted': 0,
    });
  }

  Future<Map<String, dynamic>> _noteMap(
    DatabaseExecutor executor,
    Note note,
  ) async {
    final map = note.toMap();
    map['notebook_id'] ??= note.bookId != null
        ? await _bookNotebookId(executor, note.bookId!)
        : await _defaultNotebookId(executor);
    if (note.id == null) await _applyNotebookBook(executor, map);
    return map;
  }

  Future<int> _bookNotebookId(DatabaseExecutor txn, int bookId) async {
    final book = await txn.query(
      'books',
      columns: ['title'],
      where: 'id = ? AND is_deleted = 0',
      whereArgs: [bookId],
      limit: 1,
    );
    if (book.isEmpty) throw StateError('关联书籍已删除');
    final scope = await currentPrivateNoteScope();
    if (scope != null) {
      final tasks = await txn.rawQuery(
        """SELECT t.id FROM learning_tasks t
        LEFT JOIN learning_task_management m ON m.task_id=t.id
        WHERE t.scope=? AND t.book_id=? AND COALESCE(m.removed,0)=0""",
        [scope, bookId],
      );
      if (tasks.length == 1) {
        final taskId = tasks.single['id'] as int;
        final id = await _ensureTaskBook(txn, scope, taskId, null);
        await _rememberNotebook(txn, scope, taskId, id);
        return id;
      }
    }
    final rows = await txn.query(
      'notebooks',
      columns: ['id'],
      where:
          """book_id = ? AND is_deleted = 0 AND is_archived = 0 AND task_id IS NULL
        AND NOT EXISTS (SELECT 1 FROM conversation_note_notebooks c WHERE c.notebook_id=notebooks.id AND c.scope!=?)""",
      whereArgs: [bookId, scope ?? '-'],
      orderBy: 'id',
      limit: 1,
    );
    if (rows.isNotEmpty) return rows.first['id'] as int;
    final now = DateTime.now().toIso8601String();
    return txn.insert('notebooks', {
      'name': book.first['title'],
      'book_id': bookId,
      'cover_index': 0,
      'created_at': now,
      'updated_at': now,
    });
  }

  Future<void> _applyNotebookBook(
    DatabaseExecutor txn,
    Map<String, dynamic> map,
  ) async {
    final rows = await txn.query(
      'notebooks',
      where: 'id = ? AND is_deleted = 0 AND is_archived = 0',
      whereArgs: [map['notebook_id']],
      limit: 1,
    );
    if (rows.isEmpty) throw StateError('目标笔记本不可用');
    final bookId = rows.first['book_id'] as int?;
    final previousBookId = map['book_id'];
    if (previousBookId != null ||
        bookId == null ||
        rows.first['task_id'] != null) {
      return;
    }
    map['book_id'] = bookId;
    final books = await txn.query(
      'books',
      columns: ['title'],
      where: 'id=? AND is_deleted=0',
      whereArgs: [bookId],
      limit: 1,
    );
    if (books.isEmpty) throw StateError('关联书籍已删除');
    map['book_name'] = books.first['title'];
  }

  Future<void> _touchNotebook(
    DatabaseExecutor executor,
    int? notebookId,
    String updatedAt,
  ) async {
    if (notebookId == null) return;
    await executor.update(
      'notebooks',
      {'updated_at': updatedAt},
      where: 'id = ? AND is_deleted = 0',
      whereArgs: [notebookId],
    );
  }

  Future<void> _requireNotebookOwner(
    DatabaseExecutor tx,
    Iterable<int> ids,
  ) async {
    final scope = await visibleNoteScope();
    if (ids.isEmpty) return;
    final other = await tx.rawQuery(
      """SELECT 1 FROM conversation_note_notebooks
      WHERE scope!=? AND notebook_id IN (${List.filled(ids.length, '?').join(',')}) LIMIT 1""",
      [scope, ...ids],
    );
    if (other.isNotEmpty) throw StateError('笔记本在当前账号不可用');
  }

  Future<void> _protectDefaultNotebook(
    DatabaseExecutor txn,
    Iterable<int> ids,
  ) async {
    final values = ids.toSet().toList();
    if (values.isEmpty) return;
    await _requireNotebookOwner(txn, values);
    final placeholders = List.filled(values.length, '?').join(',');
    final rows = await txn.query(
      'notebooks',
      columns: ['id'],
      where: 'id IN ($placeholders) AND is_default = 1',
      whereArgs: values,
      limit: 1,
    );
    if (rows.isNotEmpty) throw StateError('全局默认笔记本不能归档或删除');
  }

  List<int> _noteIdsFromDelta(String encodedDelta) {
    if (encodedDelta.trim().isEmpty) return const [];
    try {
      final decoded = jsonDecode(encodedDelta);
      if (decoded is! List) return const [];
      final ids = <int>{};
      for (final operation in decoded) {
        if (operation is! Map) continue;
        final attributes = operation['attributes'];
        if (attributes is! Map) continue;
        final link = attributes['link']?.toString() ?? '';
        final match = RegExp(r'^note://(\d+)$').firstMatch(link.trim());
        final id = int.tryParse(match?.group(1) ?? '');
        if (id != null && id > 0) ids.add(id);
      }
      return ids.toList(growable: false);
    } catch (_) {
      return const [];
    }
  }

  Future<void> _syncNoteRelations(
    DatabaseExecutor txn,
    int noteId,
    Map<String, dynamic> map,
  ) async {
    await txn.delete(
      'note_relations',
      where: 'note_id = ?',
      whereArgs: [noteId],
    );
    final now = DateTime.now().toIso8601String();
    final linkedIds = _noteIdsFromDelta(
      map['content_delta'] as String? ?? '',
    ).where((id) => id != noteId).toSet();
    for (final relatedId in linkedIds) {
      await txn.insert('note_relations', {
        'note_id': noteId,
        'related_note_id': relatedId,
        'relation_type': 'body_link',
        'created_at': now,
      }, conflictAlgorithm: ConflictAlgorithm.ignore);
    }

    final bookId = map['book_id'] as int?;
    final otherBooks = bookId == null ? '' : ' AND book_id != ?';
    final otherBookArgs = [noteId, ?bookId];
    await txn.delete(
      'note_book_references',
      where: 'note_id = ? AND is_primary = 1 AND is_manual = 0$otherBooks',
      whereArgs: otherBookArgs,
    );
    await txn.update(
      'note_book_references',
      {'is_primary': 0},
      where: 'note_id = ?',
      whereArgs: [noteId],
    );
    await txn.update(
      'note_source_snapshots',
      {'is_primary': 0},
      where: 'note_id = ?$otherBooks',
      whereArgs: otherBookArgs,
    );
    if (bookId == null) return;
    await txn.insert('note_book_references', {
      'note_id': noteId,
      'book_id': bookId,
      'book_name': map['book_name'] as String? ?? '',
      'book_page': map['book_page'] as String? ?? '',
      'is_primary': 1,
      'created_at': now,
    }, conflictAlgorithm: ConflictAlgorithm.ignore);
    await txn.update(
      'note_book_references',
      {
        'book_name': map['book_name'] as String? ?? '',
        'book_page': map['book_page'] as String? ?? '',
        'is_primary': 1,
      },
      where: 'note_id = ? AND book_id = ?',
      whereArgs: [noteId, bookId],
    );
    await txn.delete(
      'note_source_snapshots',
      where: 'note_id = ? AND is_primary = 1',
      whereArgs: [noteId],
    );
    int? sourcePageId = map['capture_page_id'] as int?;
    if (sourcePageId != null) {
      final pages = await txn.rawQuery(
        '''SELECT p.id FROM capture_pages p
        INNER JOIN capture_batches b ON b.id = p.batch_id
        WHERE p.id = ? AND b.selected_book_id = ? LIMIT 1''',
        [sourcePageId, bookId],
      );
      if (pages.isEmpty) sourcePageId = null;
    }
    await txn.insert('note_source_snapshots', {
      'note_id': noteId,
      'book_id': bookId,
      'book_name': map['book_name'] as String? ?? '',
      'book_page': map['book_page'] as String? ?? '',
      'capture_page_id': sourcePageId,
      'created_at': now,
      'is_primary': 1,
    });
  }

  Future<int> insertNote(
    Note note, {
    ({int sourceId, Map<String, Object?> locator})? companionSource,
  }) async {
    try {
      final db = await database;
      final id = await db.transaction((txn) async {
        final map = await _noteMap(txn, note);
        final insertedId = await txn.insert(
          'notes',
          map,
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
        await _syncNoteRelations(txn, insertedId, map);
        if (companionSource != null) {
          await txn.insert('companion_note_sources', {
            'note_id': insertedId,
            'source_id': companionSource.sourceId,
            'locator': jsonEncode(companionSource.locator),
          });
        }
        await _touchNotebook(txn, map['notebook_id'] as int?, note.updatedAt);
        return insertedId;
      });
      debugPrint('[XiaoQi] DB: 插入笔记 id=$id, type=${note.type}');
      return id;
    } catch (e) {
      debugPrint('[XiaoQi] DB: 插入笔记失败: $e');
      rethrow;
    }
  }

  Future<int> saveNoteWithChatSource(
    Note note,
    ChatNoteSourceRecord source,
  ) async {
    if (note.type != 'text') {
      throw ArgumentError('聊天摘录只能保存到文字笔记');
    }
    final db = await database;
    return db.transaction((txn) async {
      final map = await _noteMap(txn, note);
      final int noteId;
      if (note.id == null) {
        noteId = await txn.insert('notes', map);
      } else {
        final updateMap = Map<String, dynamic>.from(map)..remove('id');
        final changed = await txn.update(
          'notes',
          updateMap,
          where: 'id = ? AND is_deleted = 0',
          whereArgs: [note.id],
        );
        if (changed != 1) throw StateError('目标笔记不存在或已删除');
        noteId = note.id!;
      }
      await txn.insert('note_chat_sources', source.toMap(noteId));
      await _syncNoteRelations(txn, noteId, map);
      await _touchNotebook(txn, map['notebook_id'] as int?, note.updatedAt);
      return noteId;
    });
  }

  Future<List<Map<String, dynamic>>> learningNoteTopics(String scope) async {
    final db = await database;
    return db.rawQuery(
      'SELECT t.topic_id AS id, n.title FROM learning_note_topics t JOIN notes n ON n.id=t.note_id WHERE t.scope=? AND n.is_deleted=0 AND ${activeNotebook('n')} ORDER BY n.updated_at DESC LIMIT 100',
      [scope],
    );
  }

  Future<void> enqueueLearningNotes(
    String scope,
    List<Map<String, dynamic>> updates,
  ) async {
    final db = await database;
    await db.transaction((txn) async {
      for (final update in updates) {
        final delta = LearningNoteDelta.fromJson(update);
        final payload = jsonEncode(update);
        await txn.insert('learning_note_queue', {
          'scope': scope,
          'receipt_id': delta.receiptId,
          'payload': payload,
          'status': 'pending',
        }, conflictAlgorithm: ConflictAlgorithm.ignore);
        // A redelivery retries this exact failed write, never the whole account.
        await txn.update(
          'learning_note_queue',
          {'status': 'pending', 'error': null},
          where: 'scope=? AND receipt_id=? AND status=? AND payload=?',
          whereArgs: [scope, delta.receiptId, 'error', payload],
        );
      }
    });
  }

  Future<List<({int noteId, String title, String conversationId})>>
  applyLearningNotes(
    String scope, {
    required Set<String> receiptIds,
    bool Function()? shouldContinue,
    Set<String>? enabledConversations,
  }) async {
    if (receiptIds.isEmpty) return [];
    final db = await database;
    final pending = await db.query(
      'learning_note_queue',
      where: 'scope=? AND status=? '
          'AND receipt_id IN (${receiptIds.map((_) => '?').join(',')})',
      whereArgs: [scope, 'pending', ...receiptIds],
    );
    final saved = <({int noteId, String title, String conversationId})>[];
    for (final row in pending) {
      if (shouldContinue?.call() == false) break;
      try {
        final result = await db.transaction((txn) async {
          final fresh = await txn.query(
            'learning_note_queue',
            where: 'scope=? AND receipt_id=? AND status=?',
            whereArgs: [scope, row['receipt_id'], 'pending'],
          );
          if (fresh.isEmpty) return null;
          final payload = Map<String, dynamic>.from(
            jsonDecode(fresh.single['payload'] as String) as Map,
          );
          final delta = LearningNoteDelta.fromJson(payload);
          if (enabledConversations != null &&
              !enabledConversations.contains(payload['conversation_id'])) {
            return null;
          }
          final links = await txn.query(
            'learning_note_topics',
            where: 'scope=? AND topic_id=?',
            whereArgs: [scope, delta.topicId],
          );
          final oldId = links.isEmpty ? null : links.single['note_id'] as int;
          final rows = oldId == null
              ? <Map<String, Object?>>[]
              : await txn.query(
                  'notes',
                  where: 'id=? AND ${activeNotebook('notes')}',
                  whereArgs: [oldId],
                );
          if (shouldContinue?.call() == false) return null;
          if (oldId != null &&
              (rows.isEmpty || rows.single['is_deleted'] != 0)) {
            await txn.update(
              'learning_note_queue',
              {'status': 'deleted', 'error': '目标笔记已删除或归档，本次未追加'},
              where: 'scope=? AND receipt_id=?',
              whereArgs: [scope, delta.receiptId],
            );
            return null;
          }
          final now = DateTime.now().toIso8601String();
          final old = rows.isEmpty
              ? null
              : Note.fromMap(Map<String, dynamic>.from(rows.single));
          final content = delta.append(
            content: old?.content ?? '',
            delta: old?.contentDelta ?? '',
            existing: old != null,
          );
          final int noteId;
          if (old == null) {
            final note = Note(
              type: 'text',
              title: delta.title,
              content: content.content,
              contentDelta: content.delta,
              createdAt: now,
              updatedAt: now,
            );
            final map = await _noteMap(txn, note);
            noteId = await txn.insert('notes', map);
            await _syncNoteRelations(txn, noteId, map);
            await _touchNotebook(txn, map['notebook_id'] as int?, now);
            await txn.insert('learning_note_topics', {
              'scope': scope,
              'topic_id': delta.topicId,
              'note_id': noteId,
            });
          } else {
            noteId = old.id!;
            await txn.update(
              'notes',
              {
                'content': content.content,
                'content_delta': content.delta,
                'updated_at': now,
              },
              where: 'id=? AND is_deleted=0',
              whereArgs: [noteId],
            );
            await _touchNotebook(txn, old.notebookId, now);
          }
          await txn.insert(
            'note_chat_sources',
            ChatNoteSourceRecord(
              conversationId: payload['conversation_id'] as String,
              messageId: payload['message_id'] as String,
              captureKind: 'learning_note',
              sourceText: payload['source_text'] as String,
              capturedAt: now,
            ).toMap(noteId),
          );
          await txn.update(
            'learning_note_queue',
            {
              'status': 'applied',
              'note_id': noteId,
              'error': null,
              'applied_at': now,
            },
            where: 'scope=? AND receipt_id=?',
            whereArgs: [scope, delta.receiptId],
          );
          return (
            noteId: noteId,
            title: old?.title ?? delta.title,
            conversationId: payload['conversation_id'] as String,
          );
        });
        if (result != null) saved.add(result);
      } on Object catch (error) {
        await db.update(
          'learning_note_queue',
          {
            'status': 'error',
            'error': error is FormatException
                ? error.message
                : '本次整理未保存，原聊天和笔记已保留',
          },
          where: 'scope=? AND receipt_id=?',
          whereArgs: [scope, row['receipt_id']],
        );
      }
    }
    return saved;
  }

  Future<String?> learningNoteError(String scope, Set<String> receiptIds) async {
    if (receiptIds.isEmpty) return null;
    final db = await database;
    final rows = await db.query(
      'learning_note_queue',
      columns: ['error'],
      where: 'scope=? AND status IN (?,?) '
          'AND receipt_id IN (${receiptIds.map((_) => '?').join(',')})',
      whereArgs: [scope, 'error', 'deleted', ...receiptIds],
      limit: 1,
    );
    return rows.isEmpty ? null : rows.single['error'] as String? ?? '笔记未保存';
  }

  Future<(Note, List<NoteAttachment>)> saveNoteEditorSnapshot(
    Note note, {
    ChatNoteSourceRecord? source,
    List<NoteAttachment> newAttachments = const [],
    Set<String> inlineAttachmentPaths = const {},
    int? autoNotebookBookId,
    int? supplementalBookId,
    String supplementalBookName = '',
    String? learningNotesBaseline,
  }) async {
    final db = await database;
    final scope = await currentPrivateNoteScope();
    return db.transaction(
      (txn) => _writeEditorSnapshot(
        txn,
        scope,
        note,
        source: source,
        newAttachments: newAttachments,
        inlineAttachmentPaths: inlineAttachmentPaths,
        autoNotebookBookId: autoNotebookBookId,
        supplementalBookId: supplementalBookId,
        supplementalBookName: supplementalBookName,
        learningNotesBaseline: learningNotesBaseline,
      ),
    );
  }

  Future<(Note, List<NoteAttachment>)> _writeEditorSnapshot(
    Transaction txn,
    String? scope,
    Note note, {
    ChatNoteSourceRecord? source,
    List<NoteAttachment> newAttachments = const [],
    Set<String> inlineAttachmentPaths = const {},
    int? autoNotebookBookId,
    int? supplementalBookId,
    String supplementalBookName = '',
    String? learningNotesBaseline,
    bool archive = true,
    List<NoteAnnotationEdit> annotationEdits = const [],
  }) async {
    final existingId = note.id;
    final current = existingId == null
        ? null
        : await _editorHistoryNote(txn, existingId, scope);
    if (note.privateAccountScope.isNotEmpty &&
        note.privateAccountScope != scope) {
      throw StateError('笔记在当前账号不可用');
    }
    final map = note.toMap();
    if (note.id != null &&
        learningNotesBaseline != null &&
        learningNotesBaseline.isNotEmpty) {
      final additions = await txn.query(
        'learning_note_queue',
        columns: ['payload'],
        where: 'note_id=? AND status=? AND applied_at>?',
        whereArgs: [note.id, 'applied', learningNotesBaseline],
        orderBy: 'applied_at, receipt_id',
      );
      for (final row in additions) {
        final addition = LearningNoteDelta.fromJson(
          Map<String, dynamic>.from(
            jsonDecode(row['payload'] as String) as Map,
          ),
        );
        final merged = addition.append(
          content: map['content'] as String,
          delta: map['content_delta'] as String,
          existing: true,
        );
        map['content'] = merged.content;
        map['content_delta'] = merged.delta;
      }
    }
    map['notebook_id'] ??= autoNotebookBookId != null
        ? await _bookNotebookId(txn, autoNotebookBookId)
        : await _defaultNotebookId(txn);
    if (note.id == null) {
      if (autoNotebookBookId != null && map['book_id'] == null) {
        final source = await txn.query(
          'books',
          columns: ['title'],
          where: 'id=? AND is_deleted=0',
          whereArgs: [autoNotebookBookId],
        );
        if (source.isEmpty) throw StateError('关联书籍已删除');
        map['book_id'] = autoNotebookBookId;
        map['book_name'] = source.single['title'];
      }
      await _applyNotebookBook(txn, map);
      final owners = await txn.query(
        'conversation_note_notebooks',
        columns: ['scope'],
        where: 'notebook_id=?',
        whereArgs: [map['notebook_id']],
      );
      if (owners.isNotEmpty) {
        if (owners.single['scope'] != scope) throw StateError('目标笔记本不可用');
        map['private_account_scope'] = scope;
      }
    }
    final int noteId;
    if (current == null) {
      noteId = await txn.insert('notes', map);
    } else {
      if (current.title != map['title'] ||
          current.content != map['content'] ||
          current.paperJson != map['paper_json'] ||
          current.contentDelta != map['content_delta']) {
        if (archive) await _archiveNoteBody(txn, current);
        await _moveNoteComments(
          txn,
          current,
          Note.fromMap(map),
          localEdits: annotationEdits,
        );
        await _checkGenerationTargets(
          txn,
          current.id!,
          map['content_delta'] as String,
        );
      }
      final updateMap = Map<String, dynamic>.from(map)..remove('id');
      final changed = await txn.update(
        'notes',
        updateMap,
        where: 'id = ? AND is_deleted = 0',
        whereArgs: [note.id],
      );
      if (changed != 1) throw StateError('目标笔记不存在或已删除');
      noteId = note.id!;
    }
    if (source != null) {
      await txn.insert('note_chat_sources', source.toMap(noteId));
    }
    for (final path in inlineAttachmentPaths) {
      await txn.update(
        'note_attachments',
        {'is_inline': 1},
        where: 'note_id = ? AND relative_path = ? AND is_inline = 0',
        whereArgs: [noteId, path],
      );
    }
    final savedAttachments = <NoteAttachment>[];
    for (final attachment in newAttachments) {
      final attachmentId = await txn.insert(
        'note_attachments',
        attachment.toMap(forNoteId: noteId),
      );
      savedAttachments.add(
        attachment.copyWith(id: attachmentId, noteId: noteId),
      );
    }
    await _syncNoteRelations(txn, noteId, map);
    if (supplementalBookId != null && supplementalBookId != map['book_id']) {
      final notebook = await txn.query(
        'notebooks',
        columns: ['is_default'],
        where: 'id = ?',
        whereArgs: [map['notebook_id']],
      );
      if (notebook.first['is_default'] != 1) {
        await _addManualBookReference(
          txn,
          noteId,
          supplementalBookId,
          supplementalBookName,
        );
      }
    }
    await _touchNotebook(txn, map['notebook_id'] as int?, note.updatedAt);
    return (Note.fromMap({...map, 'id': noteId}), savedAttachments);
  }

  Future<List<NoteBodyVersion>> queryNoteBodyVersions(int noteId) async {
    final db = await database;
    final scope = await currentPrivateNoteScope();
    return db.transaction((txn) async {
      await _editorHistoryNote(txn, noteId, scope);
      final rows = await txn.query(
        'note_body_versions',
        columns: ['id', 'updated_at'],
        where: 'note_id = ?',
        whereArgs: [noteId],
        orderBy: 'id DESC',
      );
      return rows
          .map(
            (row) => NoteBodyVersion(
              id: row['id'] as int,
              updatedAt: row['updated_at'] as String,
            ),
          )
          .toList(growable: false);
    });
  }

  Future<Note> previewNoteBodyVersion(int noteId, int versionId) async {
    final db = await database;
    final scope = await currentPrivateNoteScope();
    return db.transaction((txn) async {
      final current = await _editorHistoryNote(txn, noteId, scope);
      return _readHistoricalBody(txn, current, versionId);
    });
  }

  Future<Note> restoreNoteBodyVersion(
    int noteId,
    int versionId, {
    required String currentUpdatedAt,
  }) async {
    final revisions = CapabilityCloudSync.instance.emailSessionRevision;
    final revision = revisions.value;
    final db = await database;
    final scope = await currentPrivateNoteScope();
    return db.transaction((txn) async {
      if (revisions.value != revision) throw StateError('账号已切换');
      final current = await _editorHistoryNote(txn, noteId, scope);
      if (current.updatedAt != currentUpdatedAt) {
        throw StateError('笔记已更新，请重新打开版本历史');
      }
      final body = await _readHistoricalBody(txn, current, versionId);
      final restored = body.copyWith(
        updatedAt: DateTime.now().toIso8601String(),
      );
      await _archiveNoteBody(txn, current);
      await txn.update(
        'notes',
        _editableNoteBody(restored),
        where: 'id = ?',
        whereArgs: [noteId],
      );
      await _syncNoteRelations(txn, noteId, restored.toMap());
      await _moveNoteComments(txn, current, restored);
      await _invalidateNoteGenerations(txn, noteId);
      await _touchNotebook(txn, restored.notebookId, restored.updatedAt);
      if (revisions.value != revision) throw StateError('账号已切换');
      return restored;
    });
  }

  Future<Note> _readHistoricalBody(
    DatabaseExecutor db,
    Note current,
    int versionId,
  ) async {
    final rows = await db.query(
      'note_body_versions',
      where: 'id = ? AND note_id = ?',
      whereArgs: [versionId, current.id],
    );
    if (rows.isEmpty) throw StateError('历史版本已不存在');
    final body = rows.single;
    return current.copyWith(
      title: body['title'] as String,
      content: body['content'] as String,
      contentDelta: body['content_delta'] as String,
      paperJson: body['paper_json'] as String? ?? '',
      updatedAt: body['updated_at'] as String,
    );
  }

  Future<Note> _editorHistoryNote(
    DatabaseExecutor db,
    int noteId,
    String? scope,
  ) async {
    final rows = await db.query(
      'notes',
      where:
          'id = ? AND is_deleted = 0 AND ${activeNotebook('notes')} AND ${visibleNote('notes')}',
      whereArgs: [noteId, scope ?? '-'],
    );
    if (rows.isEmpty) throw StateError('笔记在当前账号不可用');
    return Note.fromMap(rows.single);
  }

  Map<String, Object?> _editableNoteBody(Note note) => {
    'title': note.title,
    'content': note.content,
    'content_delta': note.contentDelta,
    'paper_json': note.paperJson,
    'updated_at': note.updatedAt,
  };

  Future<void> _archiveNoteBody(DatabaseExecutor db, Note current) async {
    await db.insert('note_body_versions', {
      'note_id': current.id!,
      ..._editableNoteBody(current),
    });
  }

  Future<Map<int, List<NoteAttachment>>> referenceAttachments(Iterable<int> ids) async {
    final db = await database;
    final scope = await visibleNoteScope();
    final selected = ids.toList();
    final result = <int, List<NoteAttachment>>{};
    for (var i = 0; i < selected.length; i += 400) {
      final batch = selected.skip(i).take(400);
      final rows = await db.rawQuery('''
        SELECT a.* FROM note_attachments a JOIN notes n ON n.id=a.note_id
        WHERE n.id IN (${batch.map((_) => '?').join(',')}) AND n.is_deleted=0
        AND ${activeNotebook('n')} AND ${visibleNote('n')}
        ORDER BY a.position, a.id
      ''', [...batch, scope]);
      for (final row in rows) {
        final item = NoteAttachment.fromMap(row);
        (result[item.noteId!] ??= []).add(item);
      }
    }
    return result;
  }

  Future<List<NoteAttachment>> queryNoteAttachments(int noteId) async {
    final db = await database;
    final rows = await db.rawQuery(
      '''SELECT a.* FROM note_attachments a JOIN notes n ON n.id = a.note_id
      WHERE a.note_id = ? AND ${visibleNote('n')} ORDER BY a.position, a.id''',
      [noteId, await visibleNoteScope()],
    );
    return rows.map(NoteAttachment.fromMap).toList(growable: false);
  }

  Future<bool> deleteNoteAttachment(int attachmentId) => editorTransaction((
    tx,
    scope,
  ) async {
    final rows = await tx.query(
      'note_attachments',
      where: 'id=?',
      whereArgs: [attachmentId],
    );
    if (rows.isEmpty) return false;
    final resource = NoteAttachment.fromMap(rows.single);
    final note = await _editorHistoryNote(tx, resource.noteId!, scope);
    final bodies = await tx.query(
      'note_body_versions',
      columns: ['content_delta'],
      where: 'note_id=?',
      whereArgs: [note.id],
    );
    for (final delta in [
      note.contentDelta,
      ...bodies.map((r) => r['content_delta'] as String),
    ]) {
      try {
        for (final op in noteOperations(delta)) {
          if (op['insert'] case final Map insert) {
            final data = noteEmbed(insert).value;
            if (data is Map && data['relativePath'] == resource.relativePath) {
              return false;
            }
          }
        }
      } on FormatException {
        return false;
      }
    }
    return await tx.delete(
          'note_attachments',
          where: 'id=?',
          whereArgs: [attachmentId],
        ) ==
        1;
  });

  Future<int> insertNoteWithCopiedChatSources(
    Note note, {
    required int sourceNoteId,
    List<NoteAttachment> copiedAttachments = const [],
  }) async {
    final db = await database;
    final scope = await currentPrivateNoteScope();
    return db.transaction((txn) async {
      final owner = await _requireVisibleNote(txn, sourceNoteId, scope);
      final map = await _noteMap(txn, note);
      if (owner.isNotEmpty) map['private_account_scope'] = owner;
      final noteId = await txn.insert('notes', map);
      final sources = await txn.query(
        'note_chat_sources',
        where: 'note_id = ?',
        whereArgs: [sourceNoteId],
      );
      for (final source in sources) {
        final copy = Map<String, Object?>.from(source)
          ..remove('id')
          ..['note_id'] = noteId;
        await txn.insert('note_chat_sources', copy);
      }
      for (final attachment in copiedAttachments) {
        await txn.insert(
          'note_attachments',
          attachment.toMap(forNoteId: noteId),
        );
      }
      await _syncNoteRelations(txn, noteId, map);
      await _touchNotebook(txn, map['notebook_id'] as int?, note.updatedAt);
      return noteId;
    });
  }

  Future<List<ChatNoteSourceRecord>> queryChatNoteSources(int noteId) async {
    final db = await database;
    final rows = await db.query(
      'note_chat_sources',
      where:
          'note_id = ? AND note_id IN (SELECT id FROM notes WHERE ${visibleNote('notes')})',
      whereArgs: [noteId, await visibleNoteScope()],
      orderBy: 'captured_at ASC, id ASC',
    );
    return rows
        .map((row) => ChatNoteSourceRecord.fromMap(row))
        .toList(growable: false);
  }

  // ========================
  // 照片笔记专用插入
  // ========================

  Future<int> insertPhotoNote(Note note) async {
    if (note.type != 'photo') {
      throw ArgumentError('insertPhotoNote 只接受 type=photo 的笔记');
    }
    if (note.photoPath.isEmpty) {
      throw ArgumentError('photo_path 不能为空，请提供图片路径');
    }

    try {
      final db = await database;
      final id = await db.transaction((txn) async {
        final map = await _noteMap(txn, note);
        final insertedId = await txn.insert(
          'notes',
          map,
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
        await _syncNoteRelations(txn, insertedId, map);
        await _touchNotebook(txn, map['notebook_id'] as int?, note.updatedAt);
        return insertedId;
      });
      debugPrint('[XiaoQi] DB: 插入照片笔记 id=$id, photoPath=${note.photoPath}');
      return id;
    } catch (e) {
      debugPrint('[XiaoQi] DB: 插入照片笔记失败: $e');
      rethrow;
    }
  }

  // ========================
  // 查询照片笔记列表
  // ========================

  Future<List<Note>> queryPhotoNotes() async {
    try {
      final db = await database;
      final List<Map<String, dynamic>> maps = await db.query(
        'notes',
        where: 'type = ? AND is_deleted = ?',
        whereArgs: ['photo', 0],
        orderBy:
            'COALESCE(capture_sequence, 2147483647) ASC, COALESCE(captured_at, created_at) ASC, COALESCE(group_index, page_group_index, 2147483647) ASC, id ASC',
      );
      debugPrint('[XiaoQi] DB: 查询照片笔记 ${maps.length} 条');
      return maps.map((map) => Note.fromMap(map)).toList();
    } catch (e) {
      debugPrint('[XiaoQi] DB: 查询照片笔记失败: $e');
      rethrow;
    }
  }

  // ========================
  // 查询所有未删除笔记
  // ========================

  Future<Map<int, int?>> _blankStandaloneNotes(
    DatabaseExecutor db,
    String scope, {
    int? notebookId,
  }) async {
    // Only inspect possible empty rows. Parse their Delta in Dart so embeds,
    // malformed legacy documents and formatting-only paragraphs are distinct.
    final rows = await db.rawQuery(
      '''
      SELECT n.id, n.notebook_id, n.content_delta, n.paper_json FROM notes n
      WHERE ${visibleNote('n')} AND n.is_deleted = 0
        AND n.type = 'text' AND n.source_type = 'text_note'
        AND trim(n.title, ?) = '' AND trim(n.content, ?) = ''
        ${notebookId == null ? '' : 'AND n.notebook_id = ?'}
        AND n.book_id IS NULL AND n.capture_page_id IS NULL AND n.parent_note_id IS NULL
        AND n.book_name = '' AND n.book_page = '' AND n.pdf_path = ''
        AND n.photo_path = '' AND n.original_photo_path = '' AND n.source_photo_path = ''
        AND COALESCE(n.annotations_json, '') = ''
        AND NOT EXISTS (SELECT 1 FROM note_attachments a WHERE a.note_id = n.id AND a.is_inline = 0)
        AND NOT EXISTS (SELECT 1 FROM note_comments c WHERE c.note_id = n.id)
        AND NOT EXISTS (SELECT 1 FROM note_chat_sources s WHERE s.note_id = n.id)
        AND NOT EXISTS (SELECT 1 FROM note_book_references b WHERE b.note_id = n.id)
        AND NOT EXISTS (SELECT 1 FROM note_generations g WHERE g.note_id = n.id)
        AND NOT EXISTS (SELECT 1 FROM note_relations r WHERE r.note_id = n.id OR r.related_note_id = n.id)
        AND NOT EXISTS (SELECT 1 FROM note_child_pages p WHERE p.child_id = n.id OR p.parent_id = n.id)
    ''',
      [scope, noteBlankCharacters, noteBlankCharacters, ?notebookId],
    );
    final empty = <int, int?>{};
    for (final row in rows) {
      try {
        if (!noteHasBody(noteOperations(row['content_delta'] as String)) &&
            !NotePaper.decode(row['paper_json'] as String).hasInk) {
          empty[row['id'] as int] = row['notebook_id'] as int?;
        }
      } on FormatException {
        // A note with an unreadable document still needs to be reachable.
      } on TypeError {
        // Older paper JSON can decode but have invalid ink or marks fields.
      }
    }
    return empty;
  }

  /// Opening the reference picker should not load rich bodies or attachments.
  Future<List<({int notebook, int id, String title})>> noteDirectory() async {
    final db = await database;
    final scope = await visibleNoteScope();
    return db.transaction((txn) async {
      final blank = await _blankStandaloneNotes(txn, scope);
      final rows = await txn.rawQuery('''
        SELECT n.id, n.notebook_id, n.title, substr(n.content, 1, 64) AS excerpt
        FROM notes n WHERE n.is_deleted=0 AND n.notebook_id IS NOT NULL
        AND ${activeNotebook('n')} AND ${visibleNote('n')}
        ORDER BY n.is_pinned DESC, n.pinned_at DESC, n.updated_at DESC, n.id DESC
      ''', [scope]);
      return [
        for (final row in rows)
          if (!blank.containsKey(row['id']))
            (notebook: row['notebook_id'] as int, id: row['id'] as int,
             title: referenceNoteTitle(row['title'] as String? ?? '', row['excerpt'] as String? ?? '')),
      ];
    });
  }

  static String referenceNoteTitle(String title, String content) {
    if (title.trim().isNotEmpty) return title.trim();
    final first = content.replaceAll('\uFFFC', '').trim().split('\n').first;
    return first.isEmpty ? '未命名笔记' : String.fromCharCodes(first.runes.take(32));
  }

  Future<List<Note>> queryAllNotes({
    String search = '',
    int? notebookId,
    int? bookId,
    int? taskId,
    bool archived = false,
  }) async {
    try {
      final db = await database;
      final where = <String>['is_deleted = 0', visibleNote('notes')];
      final scope = await visibleNoteScope();
      final args = <Object?>[scope];
      if (archived || taskId != null) {
        where.add(
          """EXISTS(SELECT 1 FROM notebooks nb
          WHERE nb.id=notes.notebook_id AND nb.is_deleted=0 AND nb.is_archived=?
          AND NOT EXISTS(SELECT 1 FROM conversation_note_notebooks cn WHERE cn.notebook_id=nb.id AND cn.scope!=?)
          ${taskId == null ? '' : 'AND nb.task_id=? AND EXISTS(SELECT 1 FROM learning_tasks t LEFT JOIN learning_task_management m ON m.task_id=t.id WHERE t.id=nb.task_id AND t.scope=? AND COALESCE(m.removed,0)=0)'})""",
        );
        args.addAll([
          archived ? 1 : 0,
          scope,
          if (taskId != null) ...[taskId, scope],
        ]);
      } else {
        where.add(activeNotebook('notes'));
      }
      if (notebookId != null) {
        where.add('notebook_id = ?');
        args.add(notebookId);
      }
      if (bookId != null) {
        where.add('''(
          book_id = ? OR id IN (
            SELECT note_id FROM note_book_references WHERE book_id = ?
          )
        )''');
        args.addAll([bookId, bookId]);
      }
      final normalizedSearch = search.trim();
      if (normalizedSearch.isNotEmpty) {
        where.add('(title LIKE ? OR content LIKE ? OR book_name LIKE ?)');
        final like = '%$normalizedSearch%';
        args.addAll([like, like, like]);
      }
      return await db.transaction((txn) async {
        final blankNotes = await _blankStandaloneNotes(
          txn,
          scope,
          notebookId: notebookId,
        );
        final maps = await txn.query(
          'notes',
          where: where.join(' AND '),
          whereArgs: args,
          orderBy: 'is_pinned DESC, pinned_at DESC, updated_at DESC, id DESC',
        );
        final notes = maps
            .where((row) => !blankNotes.containsKey(row['id']))
            .map(Note.fromMap)
            .toList();
        debugPrint('[XiaoQi] DB: 查询全部笔记 ${notes.length} 条');
        return notes;
      });
    } catch (e) {
      debugPrint('[XiaoQi] DB: 查询全部笔记失败: $e');
      rethrow;
    }
  }

  static const _notebookNotDeleted =
      '(notebook_id IS NULL OR EXISTS(SELECT 1 FROM notebooks b WHERE b.id=notes.notebook_id AND b.is_deleted=0))';

  Future<List<Note>> queryDeletedNotes({int? taskId}) async {
    final db = await database;
    final maps = await db.query(
      'notes',
      where:
          """is_deleted=1 AND ${visibleNote('notes')}
      AND $_notebookNotDeleted
      ${taskId == null ? '' : 'AND notebook_id IN (SELECT id FROM notebooks WHERE task_id=?)'}""",
      whereArgs: [await visibleNoteScope(), ?taskId],
      orderBy: 'updated_at DESC, id DESC',
    );
    return maps.map(Note.fromMap).toList(growable: false);
  }

  Future<List<Note>> queryLinkedNotes(int noteId) async {
    final db = await database;
    final maps = await db.rawQuery(
      '''
      SELECT notes.*
      FROM notes
      INNER JOIN note_relations
        ON note_relations.related_note_id = notes.id
      WHERE note_relations.note_id = ? AND ${activeNotebook('notes')} AND ${visibleNote('notes')}
      ORDER BY notes.is_deleted ASC, notes.updated_at DESC, notes.id DESC
    ''',
      [noteId, await visibleNoteScope()],
    );
    return maps.map(Note.fromMap).toList(growable: false);
  }

  Future<List<Note>> queryBacklinks(int noteId) async {
    final db = await database;
    final maps = await db.rawQuery(
      '''
      SELECT notes.*
      FROM notes
      INNER JOIN note_relations
        ON note_relations.note_id = notes.id
      WHERE note_relations.related_note_id = ? AND ${activeNotebook('notes')} AND ${visibleNote('notes')}
      ORDER BY notes.is_deleted ASC, notes.updated_at DESC, notes.id DESC
    ''',
      [noteId, await visibleNoteScope()],
    );
    return maps.map(Note.fromMap).toList(growable: false);
  }

  Future<void> addNoteRelation({
    required int noteId,
    required int relatedNoteId,
  }) async {
    if (noteId == relatedNoteId) return;
    final db = await database;
    await db.insert('note_relations', {
      'note_id': noteId,
      'related_note_id': relatedNoteId,
      'relation_type': 'body_link',
      'created_at': DateTime.now().toIso8601String(),
    }, conflictAlgorithm: ConflictAlgorithm.ignore);
  }

  Future<void> removeNoteRelation({
    required int noteId,
    required int relatedNoteId,
  }) async {
    final db = await database;
    await db.delete(
      'note_relations',
      where: 'note_id = ? AND related_note_id = ?',
      whereArgs: [noteId, relatedNoteId],
    );
  }

  Future<List<Map<String, Object?>>> queryNoteBookReferences(int noteId) async {
    final db = await database;
    return db.query(
      'note_book_references',
      where:
          'note_id = ? AND note_id IN (SELECT id FROM notes WHERE ${visibleNote('notes')})',
      whereArgs: [noteId, await visibleNoteScope()],
      orderBy: 'is_primary DESC, created_at ASC, id ASC',
    );
  }

  Future<void> addNoteBookReference({
    required int noteId,
    required int bookId,
    required String bookName,
    String bookPage = '',
  }) async {
    final db = await database;
    await db.transaction(
      (txn) => _addManualBookReference(txn, noteId, bookId, bookName, bookPage),
    );
  }

  Future<void> _addManualBookReference(
    DatabaseExecutor db,
    int noteId,
    int bookId,
    String bookName, [
    String bookPage = '',
  ]) async {
    await db.insert('note_book_references', {
      'note_id': noteId,
      'book_id': bookId,
      'book_name': bookName,
      'book_page': bookPage,
      'is_primary': 0,
      'is_manual': 1,
      'created_at': DateTime.now().toIso8601String(),
    }, conflictAlgorithm: ConflictAlgorithm.ignore);
    await db.update(
      'note_book_references',
      {'is_manual': 1},
      where: 'note_id = ? AND book_id = ?',
      whereArgs: [noteId, bookId],
    );
  }

  Future<void> setNotePinned(int noteId, bool pinned) async {
    final db = await database;
    await db.update(
      'notes',
      {
        'is_pinned': pinned ? 1 : 0,
        'pinned_at': pinned ? DateTime.now().toIso8601String() : null,
        'updated_at': DateTime.now().toIso8601String(),
      },
      where:
          'id = ? AND is_deleted = 0 AND ${activeNotebook('notes')} AND ${visibleNote('notes')}',
      whereArgs: [noteId, await visibleNoteScope()],
    );
  }

  Future<void> restoreNotes(Iterable<int> noteIds) async {
    await _setNotesRecycled(noteIds, deleted: false);
  }

  Future<void> permanentlyDeleteNotes(Iterable<int> noteIds) async {
    final ids = noteIds.toSet().toList(growable: false);
    if (ids.isEmpty) return;
    final placeholders = List.filled(ids.length, '?').join(',');
    await editorTransaction((txn, scope) async {
      final allowed = await txn.query(
        'notes',
        columns: ['id'],
        where:
            'id IN ($placeholders) AND is_deleted=1 AND $_notebookNotDeleted AND ${visibleNote('notes')}',
        whereArgs: [...ids, scope ?? '-'],
      );
      if (allowed.isEmpty) return;
      final allowedIds = allowed.map((item) => item['id']).toList();
      final allowedPlaceholders = List.filled(allowedIds.length, '?').join(',');
      for (final table in const [
        'note_recycle_items',
        'note_relations',
        'note_book_references',
        'note_source_snapshots',
        'note_attachments',
        'note_chat_sources',
        'companion_note_sources',
        'companion_annotation_note_snapshots',
        'ai_usage',
      ]) {
        await txn.delete(
          table,
          where: 'note_id IN ($allowedPlaceholders)',
          whereArgs: allowedIds,
        );
      }
      await txn.delete(
        'notes',
        where: 'id IN ($allowedPlaceholders)',
        whereArgs: allowedIds,
      );
    });
  }

  /// 首页使用的最近笔记，按最后更新时间倒序返回。
  Future<List<Note>> queryRecentNotes({int limit = 3}) async {
    final db = await database;
    final maps = await db.query(
      'notes',
      where:
          'is_deleted = 0 AND ${activeNotebook('notes')} AND ${visibleNote('notes')}',
      whereArgs: [await visibleNoteScope()],
      orderBy: 'updated_at DESC, id DESC',
      limit: limit,
    );
    return maps.map(Note.fromMap).toList(growable: false);
  }

  Future<List<Note>> queryNotesForChatCapture({
    int? preferredBookId,
    int? notebookId,
  }) async {
    final db = await database;
    final where = <String>[
      'is_deleted = 0',
      activeNotebook('notes'),
      visibleNote('notes'),
      "type = 'text'",
      "pdf_path = ''",
      "photo_path = ''",
      "source_photo_path = ''",
    ];
    final args = <Object?>[await visibleNoteScope()];
    if (notebookId != null) {
      where.add('notebook_id = ?');
      args.add(notebookId);
    }
    final orderBy = preferredBookId == null
        ? 'updated_at DESC, id DESC'
        : 'CASE WHEN book_id = ? THEN 0 ELSE 1 END, updated_at DESC, id DESC';
    if (preferredBookId != null) args.add(preferredBookId);
    final rows = await db.rawQuery(
      'SELECT * FROM notes WHERE ${where.join(' AND ')} '
      'ORDER BY $orderBy',
      args,
    );
    return rows.map(Note.fromMap).toList(growable: false);
  }

  // ========================
  // 笔记本与目录
  // ========================

  Future<List<Notebook>> queryNotebooks({
    String status = 'active',
    String query = '',
    String category = 'all',
    String sort = 'updated',
    int? taskId,
    int? bookId,
  }) async {
    final db = await database;
    final scope = await visibleNoteScope();
    final where = <String>[
      '''NOT EXISTS (
        SELECT 1 FROM conversation_note_notebooks cn
        WHERE cn.notebook_id = b.id AND cn.scope != ?
      )''',
    ];
    final args = <Object?>[scope, scope];
    if (taskId != null) {
      where.add(
        'b.task_id=? AND EXISTS (SELECT 1 FROM learning_tasks t LEFT JOIN learning_task_management m ON m.task_id=t.id WHERE t.id=b.task_id AND t.scope=? AND COALESCE(m.removed,0)=0)',
      );
      args.addAll([taskId, scope]);
    }
    if (bookId != null) {
      where.add('''b.is_default = 0 AND (b.book_id = ? OR EXISTS (
        SELECT 1 FROM notes linked_note
        WHERE linked_note.notebook_id = b.id AND linked_note.is_deleted = 0
          AND ${visibleNote('linked_note')}
          AND (linked_note.book_id = ? OR EXISTS (
            SELECT 1 FROM note_book_references linked_book
            WHERE linked_book.note_id = linked_note.id AND linked_book.book_id = ?
          ))
      ))''');
      args.addAll([bookId, scope, bookId, bookId]);
    }

    switch (status) {
      case 'home':
        where.add('b.is_deleted = 0 AND b.is_archived = 0');
        where.add('b.home_slot IS NOT NULL');
        break;
      case 'archived':
        where.add('b.is_deleted = 0 AND b.is_archived = 1');
        break;
      case 'deleted':
        where.add('b.is_deleted = 1');
        break;
      case 'active':
      default:
        where.add('b.is_deleted = 0 AND b.is_archived = 0');
        break;
    }

    if (category != 'all') {
      where.add('b.category = ?');
      args.add(category);
    }
    final normalizedQuery = query.trim();
    if (normalizedQuery.isNotEmpty) {
      where.add('(b.name LIKE ? OR b.category LIKE ? OR b.description LIKE ?)');
      final like = '%$normalizedQuery%';
      args.addAll([like, like, like]);
    }

    final orderBy = switch (sort) {
      'created' => 'b.created_at DESC, b.id DESC',
      'name' => 'b.name COLLATE NOCASE ASC, b.id ASC',
      _ when status == 'home' =>
        'b.home_slot ASC, b.is_pinned DESC, b.updated_at DESC',
      _ => 'b.is_pinned DESC, b.pinned_at DESC, b.updated_at DESC, b.id DESC',
    };

    return db.transaction((txn) async {
      final blankNotes = await _blankStandaloneNotes(txn, scope);
      final counts = <int, int>{};
      for (final notebookId in blankNotes.values.whereType<int>()) {
        counts.update(notebookId, (count) => count + 1, ifAbsent: () => 1);
      }
      final maps = await txn.rawQuery('''
      SELECT b.*, COUNT(n.id) AS note_count
      FROM notebooks b
      LEFT JOIN notes n
        ON n.notebook_id = b.id ${status == 'deleted' ? '' : 'AND n.is_deleted = 0'} AND ${visibleNote('n')}
      WHERE ${where.join(' AND ')}
      GROUP BY b.id
      ORDER BY $orderBy
      ''', args);
      return maps
          .map(
            (row) => Notebook.fromMap({
              ...row,
              'note_count':
                  (row['note_count'] as int) - (counts[row['id']] ?? 0),
            }),
          )
          .toList(growable: false);
    });
  }

  Future<List<Notebook>> queryHomeNotebooks() {
    return queryNotebooks(status: 'home', sort: 'updated');
  }

  Future<Notebook?> getNotebookById(int id) async {
    final db = await database;
    final scope = await visibleNoteScope();
    return db.transaction((txn) async {
      final blankNotes = await _blankStandaloneNotes(
        txn,
        scope,
        notebookId: id,
      );
      final maps = await txn.rawQuery(
        '''
      SELECT b.*, COUNT(n.id) AS note_count
      FROM notebooks b
      LEFT JOIN notes n
        ON n.notebook_id = b.id AND n.is_deleted = 0 AND ${visibleNote('n')}
      WHERE b.id = ? AND b.is_deleted = 0
      AND NOT EXISTS (
        SELECT 1 FROM conversation_note_notebooks cn
        WHERE cn.notebook_id = b.id AND cn.scope != ?
      )
      GROUP BY b.id
      LIMIT 1
      ''',
        [scope, id, scope],
      );
      if (maps.isEmpty) return null;
      final row = maps.single;
      return Notebook.fromMap({
        ...row,
        'note_count': (row['note_count'] as int) - blankNotes.length,
      });
    });
  }

  Future<int> createNotebook({
    required String name,
    String category = '默认分类',
    String description = '',
    int coverIndex = 0,
    String coverPath = '',
    int? homeSlot,
    int? bookId,
  }) async {
    final trimmedName = name.trim();
    if (trimmedName.isEmpty) {
      throw ArgumentError.value(name, 'name', '笔记本名称不能为空');
    }
    final now = DateTime.now().toIso8601String();
    final db = await database;
    return db.transaction((txn) async {
      if (bookId != null) {
        final books = await txn.query(
          'books',
          columns: ['id'],
          where: 'id = ? AND is_deleted = 0',
          whereArgs: [bookId],
        );
        if (books.isEmpty) throw StateError('关联书籍已删除');
      }
      final resolvedHomeSlot = homeSlot == null
          ? null
          : await _firstFreeHomeSlot(txn);
      if (homeSlot != null && resolvedHomeSlot == null) {
        throw StateError('首页最多展示 $homeNotebookLimit 本笔记本');
      }
      return txn.insert('notebooks', {
        'name': trimmedName,
        'book_id': bookId,
        'category': category.trim().isEmpty ? '默认分类' : category.trim(),
        'description': description.trim(),
        'cover_index': coverIndex,
        'cover_path': coverPath,
        'home_slot': resolvedHomeSlot,
        'is_pinned': 0,
        'pinned_at': null,
        'created_at': now,
        'updated_at': now,
        'deleted_at': null,
        'deleted_home_slot': null,
        'deleted_was_pinned': 0,
        'deleted_pinned_at': null,
        'is_archived': 0,
        'is_deleted': 0,
      });
    });
  }

  Future<Notebook> setNotebookCover({
    required int notebookId,
    required Uint8List imageBytes,
    String? name,
  }) => _saveNotebookIdentity(notebookId, name: name, coverImage: imageBytes);

  Future<Notebook> editNotebookIdentity({
    required int notebookId,
    required String name,
    int? presetCoverIndex,
  }) => _saveNotebookIdentity(
    notebookId,
    name: name,
    presetCoverIndex: presetCoverIndex,
  );

  Future<Notebook> _saveNotebookIdentity(
    int notebookId, {
    String? name,
    int? presetCoverIndex,
    Uint8List? coverImage,
    Future<void> Function(Transaction tx, String scope, Notebook updated)? onSave,
  }) async {
    final cleanName = name?.trim();
    if (cleanName != null && cleanName.isEmpty) {
      throw ArgumentError('笔记本名称不能为空');
    }
    final sessionRevision = CapabilityCloudSync.instance.emailSessionRevision;
    final expectedRevision = sessionRevision.value;
    final scope = await visibleNoteScope();
    final db = await database;
    String? replacedPath;
    final updated = await _withNotebookCover(coverImage, (newPath) {
      return db.transaction((txn) async {
        final rows = await txn.query(
          'notebooks',
          where: '''
            id = ? AND is_deleted = 0 AND NOT EXISTS (
              SELECT 1 FROM conversation_note_notebooks AS task
              WHERE task.notebook_id = notebooks.id AND task.scope != ?
            )
          ''',
          whereArgs: [notebookId, scope],
          limit: 1,
        );
        if (rows.isEmpty || sessionRevision.value != expectedRevision) {
          throw StateError('笔记本不可用');
        }
        final current = Notebook.fromMap(rows.single);
        final coverPath =
            newPath ?? (presetCoverIndex == null ? current.coverPath : '');
        final updated = current.copyWith(
          name: cleanName,
          coverPath: coverPath,
          coverIndex: presetCoverIndex,
          updatedAt: DateTime.now().toIso8601String(),
        );
        await txn.update(
          'notebooks',
          {
            'name': updated.name,
            'cover_path': updated.coverPath,
            'cover_index': updated.coverIndex,
            'updated_at': updated.updatedAt,
          },
          where: 'id = ?',
          whereArgs: [notebookId],
        );
        if (updated.coverPath != current.coverPath) {
          replacedPath = current.coverPath;
        }
        await onSave?.call(txn, scope, updated);
        if (sessionRevision.value != expectedRevision) throw StateError('账号已切换');
        return updated;
      });
    });
    if (replacedPath case final path?) {
      await _deleteCoverFile(path, allowLegacy: false);
    }
    return updated;
  }

  Future<T> _withNotebookCover<T>(
    Uint8List? image,
    Future<T> Function(String? path) save,
  ) async {
    if (image == null) return save(null);
    if (image.isEmpty || image.length > 16 * 1024 * 1024) {
      throw const FormatException('封面图片须小于 16 MB');
    }
    final buffer = await ui.ImmutableBuffer.fromUint8List(image);
    try {
      final descriptor = await ui.ImageDescriptor.encoded(buffer);
      try {
        if (descriptor.width * descriptor.height > 40000000) {
          throw const FormatException('封面图片尺寸过大');
        }
        final wider = descriptor.width >= descriptor.height;
        final codec = await descriptor.instantiateCodec(
          targetWidth: wider && descriptor.width > 128 ? 128 : null,
          targetHeight: !wider && descriptor.height > 128 ? 128 : null,
        );
        try {
          final frame = await codec.getNextFrame();
          frame.image.dispose();
        } finally {
          codec.dispose();
        }
      } finally {
        descriptor.dispose();
      }
    } finally {
      buffer.dispose();
    }
    final documents = await getApplicationDocumentsDirectory();
    final directory = Directory(p.join(documents.path, 'notebook_covers'));
    await directory.create(recursive: true);
    final nonce = Random.secure().nextInt(1 << 30);
    final name = '${DateTime.now().microsecondsSinceEpoch}_$nonce';
    final file = File(p.join(directory.path, name));
    await file.create(exclusive: true);
    try {
      await file.writeAsBytes(image, flush: true);
      return await save(file.path);
    } catch (_) {
      await _deleteCoverFile(file.path, allowLegacy: false);
      rethrow;
    }
  }

  Future<int> updateNotebook(Notebook notebook) async {
    if (notebook.id == null) {
      throw ArgumentError('更新笔记本时 id 不能为 null');
    }
    if (notebook.name.trim().isEmpty) {
      throw ArgumentError('笔记本名称不能为空');
    }
    final db = await database;
    final map =
        notebook
            .copyWith(
              name: notebook.name.trim(),
              updatedAt: DateTime.now().toIso8601String(),
            )
            .toMap()
          ..remove('task_id')
          ..remove('book_id')
          ..remove('is_default');
    return db.update(
      'notebooks',
      map,
      where: 'id = ? AND is_deleted = 0',
      whereArgs: [notebook.id],
    );
  }

  Future<int?> firstFreeHomeSlot({int? excludingNotebookId}) async {
    final db = await database;
    final rows = await db.query(
      'notebooks',
      columns: ['home_slot'],
      where:
          'is_deleted = 0 AND is_archived = 0 AND home_slot IS NOT NULL'
          '${excludingNotebookId == null ? '' : ' AND id != ?'}',
      whereArgs: excludingNotebookId == null ? null : [excludingNotebookId],
    );
    final used = rows.map((row) => row['home_slot']).whereType<int>().toSet();
    for (var slot = 0; slot < homeNotebookLimit; slot++) {
      if (!used.contains(slot)) return slot;
    }
    return null;
  }

  Future<void> setNotebookHomeSlot(int notebookId, int? slot) async {
    final db = await database;
    await db.transaction((txn) async {
      final current = await txn.query(
        'notebooks',
        columns: ['home_slot'],
        where: 'id = ? AND is_deleted = 0 AND is_archived = 0',
        whereArgs: [notebookId],
        limit: 1,
      );
      if (current.isEmpty) throw StateError('笔记本不可用');
      final oldSlot = current.first['home_slot'] as int?;
      if (slot != null && oldSlot == null) {
        final count =
            Sqflite.firstIntValue(
              await txn.rawQuery('''SELECT COUNT(*) FROM notebooks
                WHERE is_deleted = 0 AND is_archived = 0
                  AND home_slot IS NOT NULL'''),
            ) ??
            0;
        if (count >= homeNotebookLimit) throw StateError('首页书架已满');
      }
      final now = DateTime.now().toIso8601String();
      await txn.update(
        'notebooks',
        {
          'home_slot': slot == null
              ? null
              : oldSlot ?? await _firstFreeHomeSlot(txn),
          'updated_at': now,
        },
        where: 'id = ?',
        whereArgs: [notebookId],
      );
      await _compactHomeSlots(txn);
    });
  }

  Future<void> setNotebookPinned(int notebookId, bool pinned) async {
    final db = await database;
    await db.transaction((txn) async {
      if (pinned) {
        final rows = await txn.query(
          'notebooks',
          columns: ['is_pinned'],
          where: 'id = ? AND is_deleted = 0 AND is_archived = 0',
          whereArgs: [notebookId],
          limit: 1,
        );
        if (rows.isEmpty) throw StateError('笔记本不可用');
        if ((rows.first['is_pinned'] as int? ?? 0) == 0) {
          final count =
              Sqflite.firstIntValue(
                await txn.rawQuery('''SELECT COUNT(*) FROM notebooks
                  WHERE is_deleted = 0 AND is_archived = 0
                    AND is_pinned = 1'''),
              ) ??
              0;
          if (count >= pinnedNotebookLimit) throw StateError('书房置顶已达上限');
        }
      }
      final now = DateTime.now().toIso8601String();
      await txn.update(
        'notebooks',
        {
          'is_pinned': pinned ? 1 : 0,
          'pinned_at': pinned ? now : null,
          'updated_at': now,
        },
        where: 'id = ? AND is_deleted = 0',
        whereArgs: [notebookId],
      );
    });
  }

  Future<void> setNotebookArchived(int notebookId, bool archived) async {
    final db = await database;
    await db.transaction((txn) async {
      if (archived) await _protectDefaultNotebook(txn, [notebookId]);
      if (!archived) {
        final target = await txn.query(
          'notebooks',
          columns: ['is_pinned'],
          where: 'id = ? AND is_deleted = 0 AND is_archived = 1',
          whereArgs: [notebookId],
          limit: 1,
        );
        if (target.isNotEmpty &&
            (target.first['is_pinned'] as int? ?? 0) == 1) {
          final pinnedCount =
              Sqflite.firstIntValue(
                await txn.rawQuery('''SELECT COUNT(*) FROM notebooks
                  WHERE is_deleted = 0 AND is_archived = 0
                    AND is_pinned = 1'''),
              ) ??
              0;
          if (pinnedCount >= pinnedNotebookLimit) {
            throw StateError('书房置顶已达上限');
          }
        }
      }
      final now = DateTime.now().toIso8601String();
      await txn.update(
        'notebooks',
        {'is_archived': archived ? 1 : 0, 'home_slot': null, 'updated_at': now},
        where: 'id = ? AND is_deleted = 0',
        whereArgs: [notebookId],
      );
      await _compactHomeSlots(txn);
    });
  }

  Future<void> restoreNotebook(int notebookId) async {
    final db = await database;
    final now = DateTime.now().toIso8601String();
    await db.update(
      'notebooks',
      {
        'is_deleted': 0,
        'deleted_at': null,
        'deleted_home_slot': null,
        'deleted_was_pinned': 0,
        'deleted_pinned_at': null,
        'home_slot': null,
        'is_pinned': 0,
        'pinned_at': null,

        'updated_at': now,
      },
      where: 'id = ?',
      whereArgs: [notebookId],
    );
  }

  Future<List<Note>> queryNotesByNotebook(int notebookId) async {
    final db = await database;
    final maps = await db.query(
      'notes',
      where:
          'notebook_id = ? AND is_deleted = 0 AND ${activeNotebook('notes')} AND ${visibleNote('notes')}',
      whereArgs: [notebookId, await visibleNoteScope()],
      orderBy: 'updated_at DESC, id DESC',
    );
    return maps.map(Note.fromMap).toList(growable: false);
  }

  Future<Note> moveNoteToNotebook(
    int noteId,
    int notebookId, {
    int? writingTaskId,
  }) => editorTransaction((txn, scope) async {
    final note = await _moveNoteToNotebook(txn, noteId, notebookId, scope);
    if (writingTaskId != null &&
        scope != null &&
        (await _taskBooks(
          txn,
          scope,
          writingTaskId,
        )).any((b) => b.id == notebookId)) {
      await _rememberNotebook(txn, scope, writingTaskId, notebookId);
    }
    return note;
  });

  Future<Note> _moveNoteToNotebook(
    Transaction txn,
    int noteId,
    int notebookId,
    String? scope,
  ) async {
    await _requireVisibleNote(txn, noteId, scope);
    final owner = await txn.query(
      'conversation_note_notebooks',
      columns: ['scope'],
      where: 'notebook_id = ? AND scope != ?',
      whereArgs: [notebookId, scope ?? '-'],
    );
    if (owner.isNotEmpty) throw StateError('目标笔记本不可用');
    final existing = await txn.query(
      'notes',
      where: 'id = ? AND is_deleted = 0 AND ${activeNotebook('notes')}',
      whereArgs: [noteId],
      limit: 1,
    );
    if (existing.isEmpty) throw StateError('笔记不存在或已删除');
    final now = DateTime.now().toIso8601String();
    final map = Map<String, dynamic>.from(existing.first)
      ..['notebook_id'] = notebookId
      ..['updated_at'] = now;
    if ((await txn.query(
      'notebooks',
      columns: ['id'],
      where: 'id=? AND is_deleted=0 AND is_archived=0',
      whereArgs: [notebookId],
    )).isEmpty) {
      throw StateError('目标笔记本不可用');
    }
    final changed = await txn.update(
      'notes',
      map,
      where: 'id = ? AND is_deleted = 0',
      whereArgs: [noteId],
    );
    if (changed != 1) throw StateError('笔记不存在或已删除');
    // Moving a note keeps its source and all manually linked references.
    await _touchNotebook(txn, notebookId, now);
    await _touchNotebook(txn, existing.first['notebook_id'] as int?, now);
    return Note.fromMap(map);
  }

  Future<void> deleteNotebook(int notebookId) async {
    final db = await database;
    await db.transaction((txn) async {
      await _protectDefaultNotebook(txn, [notebookId]);
      final rows = await txn.query(
        'notebooks',
        columns: ['home_slot', 'is_pinned', 'pinned_at'],
        where: 'id = ? AND is_deleted = 0',
        whereArgs: [notebookId],
        limit: 1,
      );
      if (rows.isEmpty) return;
      final row = rows.first;
      final now = DateTime.now().toIso8601String();
      await txn.update(
        'notebooks',
        {
          'is_deleted': 1,
          'deleted_at': now,
          'deleted_home_slot': row['home_slot'],
          'deleted_was_pinned': row['is_pinned'],
          'deleted_pinned_at': row['pinned_at'],
          'home_slot': null,
          'is_pinned': 0,
          'pinned_at': null,
          'updated_at': now,
        },
        where: 'id = ?',
        whereArgs: [notebookId],
      );
      await _compactHomeSlots(txn);
    });
  }

  Future<void> replaceHomeNotebook({
    required int incomingNotebookId,
    required int displacedNotebookId,
  }) async {
    if (incomingNotebookId == displacedNotebookId) return;
    final db = await database;
    await db.transaction((txn) async {
      final displaced = await txn.query(
        'notebooks',
        columns: ['home_slot'],
        where:
            'id = ? AND is_deleted = 0 AND is_archived = 0 '
            'AND home_slot IS NOT NULL',
        whereArgs: [displacedNotebookId],
        limit: 1,
      );
      final incoming = await txn.query(
        'notebooks',
        columns: ['id'],
        where: 'id = ? AND is_deleted = 0 AND is_archived = 0',
        whereArgs: [incomingNotebookId],
        limit: 1,
      );
      if (displaced.isEmpty || incoming.isEmpty) {
        throw StateError('替换的笔记本不可用');
      }
      final slot = displaced.first['home_slot'] as int;
      final now = DateTime.now().toIso8601String();
      await txn.update(
        'notebooks',
        {'home_slot': null, 'updated_at': now},
        where: 'id = ?',
        whereArgs: [displacedNotebookId],
      );
      await txn.update(
        'notebooks',
        {'home_slot': slot, 'updated_at': now},
        where: 'id = ?',
        whereArgs: [incomingNotebookId],
      );
      await _compactHomeSlots(txn);
    });
  }

  Future<bool> undoDeleteNotebook(int notebookId) async {
    final db = await database;
    return db.transaction((txn) async {
      final rows = await txn.query(
        'notebooks',
        where: 'id = ? AND is_deleted = 1',
        whereArgs: [notebookId],
        limit: 1,
      );
      if (rows.isEmpty) return false;
      final row = rows.first;
      final homeRows = await txn.query(
        'notebooks',
        columns: ['id', 'home_slot'],
        where: 'is_deleted = 0 AND is_archived = 0 AND home_slot IS NOT NULL',
        orderBy: 'home_slot ASC, id ASC',
      );
      final preferred = row['deleted_home_slot'] as int?;
      int? restoredSlot;
      if (preferred != null && homeRows.length < homeNotebookLimit) {
        restoredSlot = preferred.clamp(0, homeRows.length);
        for (final homeRow in homeRows.reversed) {
          final slot = homeRow['home_slot'] as int;
          if (slot < restoredSlot) continue;
          await txn.update(
            'notebooks',
            {'home_slot': slot + 1},
            where: 'id = ?',
            whereArgs: [homeRow['id']],
          );
        }
      }
      final pinnedCount =
          Sqflite.firstIntValue(
            await txn.rawQuery('''SELECT COUNT(*) FROM notebooks
              WHERE is_deleted = 0 AND is_archived = 0 AND is_pinned = 1'''),
          ) ??
          0;
      final restorePin =
          (row['deleted_was_pinned'] as int? ?? 0) == 1 &&
          pinnedCount < pinnedNotebookLimit;
      final now = DateTime.now().toIso8601String();
      await txn.update(
        'notebooks',
        {
          'is_deleted': 0,
          'deleted_at': null,
          'deleted_home_slot': null,
          'deleted_was_pinned': 0,
          'deleted_pinned_at': null,
          'home_slot': restoredSlot,
          'is_pinned': restorePin ? 1 : 0,
          'pinned_at': restorePin
              ? (row['deleted_pinned_at'] as String? ?? now)
              : null,

          'updated_at': now,
        },
        where: 'id = ?',
        whereArgs: [notebookId],
      );
      await _compactHomeSlots(txn);
      return true;
    });
  }

  Future<void> permanentlyDeleteNotebook(int notebookId) async {
    await _protectDefaultNotebook(await database, [notebookId]);
    final db = await database;
    final scope = await visibleNoteScope();
    String coverPath = '';
    await db.transaction((txn) async {
      final rows = await txn.query(
        'notebooks',
        columns: ['cover_path'],
        where: 'id = ? AND is_deleted=1',
        whereArgs: [notebookId],
        limit: 1,
      );
      if (rows.isEmpty) throw StateError('只能彻底删除回收站里的笔记本');
      coverPath = rows.first['cover_path'] as String? ?? '';
      final foreign = await txn.query(
        'notes',
        columns: ['id'],
        where: 'notebook_id = ? AND private_account_scope NOT IN (\'\', ?)',
        whereArgs: [notebookId, scope],
        limit: 1,
      );
      if (foreign.isNotEmpty) {
        await txn.update(
          'notes',
          {'notebook_id': await _defaultNotebookId(txn)},
          where: 'notebook_id = ? AND private_account_scope NOT IN (\'\', ?)',
          whereArgs: [notebookId, scope],
        );
      }
      await txn.delete(
        'companion_annotation_note_snapshots',
        where: 'note_id IN (SELECT id FROM notes WHERE notebook_id = ?)',
        whereArgs: [notebookId],
      );
      await txn.delete(
        'ai_usage',
        where: 'note_id IN (SELECT id FROM notes WHERE notebook_id = ?)',
        whereArgs: [notebookId],
      );
      await txn.delete(
        'notes',
        where: 'notebook_id = ?',
        whereArgs: [notebookId],
      );
      await txn.delete('notebooks', where: 'id = ?', whereArgs: [notebookId]);
      await _compactHomeSlots(txn);
    });
    await _deleteCoverFile(coverPath);
  }

  Future<int> purgeExpiredDeletedNotebooks({DateTime? now}) async {
    final cutoff = (now ?? DateTime.now())
        .subtract(deletedNotebookRetention)
        .toIso8601String();
    final db = await database;
    final rows = await db.query(
      'notebooks',
      columns: ['id'],
      where: """is_deleted=1 AND deleted_at IS NOT NULL AND deleted_at<=?
      AND NOT EXISTS(SELECT 1 FROM conversation_note_notebooks c WHERE c.notebook_id=notebooks.id AND c.scope!=?)""",
      whereArgs: [cutoff, await visibleNoteScope()],
    );
    for (final row in rows) {
      await permanentlyDeleteNotebook(row['id'] as int);
    }
    return rows.length;
  }

  Future<void> setNotebooksPinned(List<int> notebookIds, bool pinned) async {
    if (notebookIds.isEmpty) return;
    final db = await database;
    await db.transaction((txn) async {
      await _requireNotebookOwner(txn, notebookIds);
      final placeholders = List.filled(notebookIds.length, '?').join(',');
      final targets = await txn.query(
        'notebooks',
        columns: ['id', 'is_pinned'],
        where: 'id IN ($placeholders) AND is_deleted = 0 AND is_archived = 0',
        whereArgs: notebookIds,
      );
      if (pinned) {
        final incoming = targets
            .where((row) => (row['is_pinned'] as int? ?? 0) == 0)
            .length;
        final current =
            Sqflite.firstIntValue(
              await txn.rawQuery('''SELECT COUNT(*) FROM notebooks
                WHERE is_deleted = 0 AND is_archived = 0 AND is_pinned = 1'''),
            ) ??
            0;
        if (current + incoming > pinnedNotebookLimit) {
          throw StateError('书房置顶已达上限');
        }
      }
      final now = DateTime.now().toIso8601String();
      await txn.update(
        'notebooks',
        {
          'is_pinned': pinned ? 1 : 0,
          'pinned_at': pinned ? now : null,
          'updated_at': now,
        },
        where: 'id IN ($placeholders)',
        whereArgs: notebookIds,
      );
    });
  }

  Future<void> setNotebooksHome(List<int> notebookIds, bool show) async {
    if (notebookIds.isEmpty) return;
    final db = await database;
    await db.transaction((txn) async {
      final placeholders = List.filled(notebookIds.length, '?').join(',');
      if (!show) {
        await txn.update(
          'notebooks',
          {'home_slot': null, 'updated_at': DateTime.now().toIso8601String()},
          where: 'id IN ($placeholders)',
          whereArgs: notebookIds,
        );
        await _compactHomeSlots(txn);
        return;
      }
      final targets = await txn.query(
        'notebooks',
        columns: ['id', 'home_slot'],
        where: 'id IN ($placeholders) AND is_deleted = 0 AND is_archived = 0',
        whereArgs: notebookIds,
        orderBy: 'id ASC',
      );
      final incoming = targets
          .where((row) => row['home_slot'] == null)
          .toList(growable: false);
      final currentCount =
          Sqflite.firstIntValue(
            await txn.rawQuery('''SELECT COUNT(*) FROM notebooks
              WHERE is_deleted = 0 AND is_archived = 0
                AND home_slot IS NOT NULL'''),
          ) ??
          0;
      if (currentCount + incoming.length > homeNotebookLimit) {
        throw StateError('首页剩余位置不足');
      }
      final now = DateTime.now().toIso8601String();
      for (var index = 0; index < incoming.length; index++) {
        await txn.update(
          'notebooks',
          {'home_slot': currentCount + index, 'updated_at': now},
          where: 'id = ?',
          whereArgs: [incoming[index]['id']],
        );
      }
      await _compactHomeSlots(txn);
    });
  }

  Future<void> setNotebooksArchived(
    List<int> notebookIds,
    bool archived,
  ) async {
    if (notebookIds.isEmpty) return;
    final db = await database;
    await db.transaction((txn) async {
      if (archived) {
        await _protectDefaultNotebook(txn, notebookIds);
      } else {
        await _requireNotebookOwner(txn, notebookIds);
      }
      final placeholders = List.filled(notebookIds.length, '?').join(',');
      if (!archived) {
        final returningPinned =
            Sqflite.firstIntValue(
              await txn.rawQuery('''SELECT COUNT(*) FROM notebooks
                  WHERE id IN ($placeholders) AND is_deleted = 0
                    AND is_archived = 1 AND is_pinned = 1''', notebookIds),
            ) ??
            0;
        final pinnedCount =
            Sqflite.firstIntValue(
              await txn.rawQuery('''SELECT COUNT(*) FROM notebooks
                WHERE is_deleted = 0 AND is_archived = 0
                  AND is_pinned = 1'''),
            ) ??
            0;
        if (pinnedCount + returningPinned > pinnedNotebookLimit) {
          throw StateError('书房置顶已达上限');
        }
      }
      await txn.update(
        'notebooks',
        {
          'is_archived': archived ? 1 : 0,
          'home_slot': null,
          'updated_at': DateTime.now().toIso8601String(),
        },
        where: 'id IN ($placeholders) AND is_deleted = 0',
        whereArgs: notebookIds,
      );
      await _compactHomeSlots(txn);
    });
  }

  Future<void> deleteNotebooks(List<int> notebookIds) async {
    if (notebookIds.isEmpty) return;
    final db = await database;
    await db.transaction((txn) => trashNotebooksIn(txn, notebookIds));
  }

  Future<void> trashNotebooksIn(Transaction txn, List<int> notebookIds) async {
    await _protectDefaultNotebook(txn, notebookIds);
    final now = DateTime.now().toIso8601String();
    for (final notebookId in notebookIds) {
      final rows = await txn.query(
        'notebooks',
        columns: ['home_slot', 'is_pinned', 'pinned_at'],
        where: 'id = ? AND is_deleted = 0',
        whereArgs: [notebookId],
        limit: 1,
      );
      if (rows.isEmpty) continue;
      final row = rows.first;
      await txn.update(
        'notebooks',
        {
          'is_deleted': 1,
          'deleted_at': now,
          'deleted_home_slot': row['home_slot'],
          'deleted_was_pinned': row['is_pinned'],
          'deleted_pinned_at': row['pinned_at'],
          'home_slot': null,
          'is_pinned': 0,
          'pinned_at': null,
          'updated_at': now,
        },
        where: 'id = ?',
        whereArgs: [notebookId],
      );
    }
    await _compactHomeSlots(txn);
  }

  Future<void> restoreNotebooks(List<int> notebookIds) async {
    if (notebookIds.isEmpty) return;
    final db = await database;
    final placeholders = List.filled(notebookIds.length, '?').join(',');
    await db.transaction((tx) async {
      await _requireNotebookOwner(tx, notebookIds);
      await tx.update(
        'notebooks',
        {
          'is_deleted': 0,
          'deleted_at': null,
          'deleted_home_slot': null,
          'deleted_was_pinned': 0,
          'deleted_pinned_at': null,
          'home_slot': null,
          'is_pinned': 0,
          'pinned_at': null,

          'updated_at': DateTime.now().toIso8601String(),
        },
        where: 'id IN ($placeholders) AND is_deleted=1',
        whereArgs: notebookIds,
      );
    });
  }

  Future<void> permanentlyDeleteNotebooks(List<int> notebookIds) async {
    for (final id in notebookIds) {
      await permanentlyDeleteNotebook(id);
    }
  }

  Future<int?> _firstFreeHomeSlot(DatabaseExecutor executor) async {
    final rows = await executor.query(
      'notebooks',
      columns: ['home_slot'],
      where: 'is_deleted = 0 AND is_archived = 0 AND home_slot IS NOT NULL',
    );
    final used = rows.map((row) => row['home_slot']).whereType<int>().toSet();
    for (var slot = 0; slot < homeNotebookLimit; slot++) {
      if (!used.contains(slot)) return slot;
    }
    return null;
  }

  Future<void> _compactHomeSlots(DatabaseExecutor executor) async {
    final rows = await executor.query(
      'notebooks',
      columns: ['id', 'home_slot'],
      where: 'is_deleted = 0 AND is_archived = 0 AND home_slot IS NOT NULL',
      orderBy: 'home_slot ASC, id ASC',
    );
    for (var index = 0; index < rows.length; index++) {
      if (rows[index]['home_slot'] == index) continue;
      await executor.update(
        'notebooks',
        {'home_slot': index},
        where: 'id = ?',
        whereArgs: [rows[index]['id']],
      );
    }
  }

  Future<void> _deleteCoverFile(String path, {bool allowLegacy = true}) async {
    if (path.trim().isEmpty) return;
    try {
      final documents = await getApplicationDocumentsDirectory();
      final target = p.normalize(File(path).absolute.path);
      final notebookRoot = p.absolute(documents.path, 'notebook_covers');
      final legacyRoot = p.absolute(documents.path, 'book_covers');
      if (p.dirname(target) != notebookRoot &&
          (!allowLegacy || !p.isWithin(legacyRoot, target))) {
        return;
      }
      final file = File(target);
      if (await file.exists()) await file.delete();
    } catch (error) {
      debugPrint('[XiaoQi] DB: 删除封面文件失败: $error');
    }
  }

  // ========================
  // 按 ID 查询单条
  // ========================

  Future<Note?> getNoteById(int id) async {
    try {
      final db = await database;
      final List<Map<String, dynamic>> maps = await db.query(
        'notes',
        where:
            'id = ? AND ${activeNotebook('notes')} AND ${visibleNote('notes')}',
        whereArgs: [id, await visibleNoteScope()],
        limit: 1,
      );
      if (maps.isEmpty) {
        debugPrint('[XiaoQi] DB: 笔记 id=$id 不存在');
        return null;
      }
      debugPrint('[XiaoQi] DB: 查询笔记 id=$id');
      return Note.fromMap(maps.first);
    } catch (e) {
      debugPrint('[XiaoQi] DB: 查询笔记失败: $e');
      rethrow;
    }
  }

  Future<List<int>> insertNotesBatch(List<Note> notes) async {
    if (notes.isEmpty) return const [];
    final db = await database;
    final ids = <int>[];
    await db.transaction((txn) async {
      final touchedNotebooks = <int>{};
      var latestUpdatedAt = '';
      for (final note in notes) {
        final map = await _noteMap(txn, note);
        final id = await txn.insert(
          'notes',
          map,
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
        ids.add(id);
        await _syncNoteRelations(txn, id, map);
        final notebookId = map['notebook_id'] as int?;
        if (notebookId != null) touchedNotebooks.add(notebookId);
        if (note.updatedAt.compareTo(latestUpdatedAt) > 0) {
          latestUpdatedAt = note.updatedAt;
        }
      }
      for (final notebookId in touchedNotebooks) {
        await _touchNotebook(txn, notebookId, latestUpdatedAt);
      }
    });
    return ids;
  }

  /// Persists OCR pages without creating duplicates when a save was completed
  /// in the database but the app closed before the batch status was updated.
  /// The capture page is the stable source identity for this operation.
  Future<List<Note>> upsertNotesByCapturePage(List<Note> notes) async {
    if (notes.isEmpty) return const [];
    final db = await database;
    final persisted = <Note>[];
    await db.transaction((txn) async {
      final touchedNotebooks = <int>{};
      var latestUpdatedAt = '';
      for (final note in notes) {
        int? existingId;
        if (note.capturePageId != null) {
          final rows = await txn.query(
            'notes',
            columns: ['id'],
            where: 'capture_page_id = ? AND is_deleted = 0',
            whereArgs: [note.capturePageId],
            limit: 1,
          );
          existingId = rows.isEmpty ? null : rows.first['id'] as int?;
        }
        if (existingId == null &&
            note.captureBatchId?.isNotEmpty == true &&
            note.captureSequence != null) {
          final rows = await txn.query(
            'notes',
            columns: ['id'],
            where:
                'capture_batch_id = ? AND capture_sequence = ? AND is_deleted = 0',
            whereArgs: [note.captureBatchId, note.captureSequence],
            limit: 1,
          );
          existingId = rows.isEmpty ? null : rows.first['id'] as int?;
        }
        var value = note;
        if (existingId != null) {
          final rows = await txn.query(
            'notes',
            where: 'id = ?',
            whereArgs: [existingId],
            limit: 1,
          );
          final existing = Note.fromMap(rows.first);
          // Capture retries keep a user's later notebook move and unlink.
          value = note.copyWith(
            id: existingId,
            notebookId: existing.notebookId,
            bookId: existing.bookId,
            bookName: existing.bookName,
            clearBookAssociation: existing.bookId == null,
          );
        }
        final map = await _noteMap(txn, value);
        map.remove('id');
        late final int id;
        if (existingId == null) {
          id = await txn.insert('notes', map);
        } else {
          await txn.update(
            'notes',
            map,
            where: 'id = ?',
            whereArgs: [existingId],
          );
          id = existingId;
        }
        await _syncNoteRelations(txn, id, map);
        persisted.add(Note.fromMap({...map, 'id': id}));
        final notebookId = map['notebook_id'] as int?;
        if (notebookId != null) touchedNotebooks.add(notebookId);
        if (value.updatedAt.compareTo(latestUpdatedAt) > 0) {
          latestUpdatedAt = value.updatedAt;
        }
      }
      for (final notebookId in touchedNotebooks) {
        await _touchNotebook(txn, notebookId, latestUpdatedAt);
      }
    });
    return persisted;
  }

  Future<List<Note>> queryDoublePageGroup(String pageGroupId) async {
    final db = await database;
    final maps = await db.query(
      'notes',
      where:
          '(group_id = ? OR page_group_id = ?) AND is_double_page = 1 AND is_deleted = 0',
      whereArgs: [pageGroupId, pageGroupId],
      orderBy: 'COALESCE(group_index, page_group_index) ASC, id ASC',
    );
    return maps.map(Note.fromMap).toList(growable: false);
  }

  Future<List<Note>> queryCaptureBatch(String batchId) async {
    final db = await database;
    final maps = await db.query(
      'notes',
      where: 'capture_batch_id = ? AND is_deleted = 0',
      whereArgs: [batchId],
      orderBy:
          'capture_sequence ASC, COALESCE(captured_at, created_at) ASC, COALESCE(group_index, page_group_index, 2147483647) ASC, id ASC',
    );
    return maps.map(Note.fromMap).toList(growable: false);
  }

  /// Reads all saved pages belonging to one logical reader collection. Each
  /// scan remains a separate capture batch/source fragment in the database.
  Future<List<Note>> queryReaderCollection(String collectionId) async {
    final db = await database;
    final maps = await db.rawQuery(
      '''SELECT notes.*
         FROM notes
         INNER JOIN capture_batches
           ON capture_batches.id = notes.capture_batch_id
         WHERE capture_batches.reader_collection_id = ?
           AND notes.is_deleted = 0
         ORDER BY notes.capture_sequence ASC,
           COALESCE(notes.captured_at, notes.created_at) ASC,
           notes.id ASC''',
      [collectionId],
    );
    return maps.map(Note.fromMap).toList(growable: false);
  }

  Future<List<Note>> queryReaderCollectionForBatch(String batchId) async {
    final db = await database;
    final maps = await db.rawQuery(
      '''SELECT notes.*
         FROM notes
         INNER JOIN capture_batches
           ON capture_batches.id = notes.capture_batch_id
         WHERE capture_batches.reader_collection_id = (
             SELECT reader_collection_id FROM capture_batches
             WHERE id = ? LIMIT 1
           )
           AND notes.is_deleted = 0
         ORDER BY notes.capture_sequence ASC,
           COALESCE(notes.captured_at, notes.created_at) ASC,
           notes.id ASC''',
      [batchId],
    );
    return maps.map(Note.fromMap).toList(growable: false);
  }

  // ========================
  // 当天 AI 生成计数
  // ========================

  Future<int> getTodayAiCount() async {
    try {
      final db = await database;
      final now = DateTime.now();
      final today =
          '${now.year}-'
          '${now.month.toString().padLeft(2, '0')}-'
          '${now.day.toString().padLeft(2, '0')}';
      final List<Map<String, dynamic>> result = await db.rawQuery(
        'SELECT COUNT(*) as cnt FROM notes '
        'WHERE type = ? AND created_at LIKE ? AND is_deleted = ?',
        ['ai_generated', '$today%', 0],
      );
      final count = Sqflite.firstIntValue(result) ?? 0;
      debugPrint('[XiaoQi] DB: 今日AI生成笔记数 = $count');
      return count;
    } catch (e) {
      debugPrint('[XiaoQi] DB: 查询AI计数失败: $e');
      rethrow;
    }
  }

  // ========================
  // 更新笔记
  // ========================

  Future<int> update(Note note) async {
    if (note.id == null) {
      throw ArgumentError('更新笔记时 id 不能为 null');
    }

    try {
      final db = await database;
      final scope = await currentPrivateNoteScope();
      final count = await db.transaction((txn) async {
        await _requireVisibleNote(txn, note.id!, scope);
        final before = await txn.query(
          'notes',
          columns: ['notebook_id'],
          where: 'id = ?',
          whereArgs: [note.id],
          limit: 1,
        );
        final map = await _noteMap(txn, note);
        final changed = await txn.update(
          'notes',
          map,
          where: 'id = ?',
          whereArgs: [note.id],
        );
        await _syncNoteRelations(txn, note.id!, map);
        await _touchNotebook(txn, map['notebook_id'] as int?, note.updatedAt);
        if (before.isNotEmpty) {
          await _touchNotebook(
            txn,
            before.first['notebook_id'] as int?,
            note.updatedAt,
          );
        }
        return changed;
      });
      debugPrint('[XiaoQi] DB: 更新笔记 id=${note.id}, 影响行数=$count');
      return count;
    } catch (e) {
      debugPrint('[XiaoQi] DB: 更新笔记失败: $e');
      rethrow;
    }
  }

  // ========================
  // 软删除
  // ========================

  Future<int> softDelete(int id, {String? expectedRevision}) =>
      _setNotesRecycled([id], deleted: true, expectedRevision: expectedRevision);

  Future<int> softDeleteNotes(Iterable<int> noteIds) =>
      _setNotesRecycled(noteIds, deleted: true);

  Future<int> _setNotesRecycled(
    Iterable<int> noteIds, {
    required bool deleted,
    String? expectedRevision,
  }) async {
    final ids = noteIds.toSet().toList(growable: false);
    if (ids.isEmpty) return 0;
    return editorTransaction((txn, scope) async {
      final now = DateTime.now();
      final stamp = now.toIso8601String();
      final batchId = deleted
          ? await txn.insert('note_recycle_batches', {
              'deleted_at': stamp,
              'expires_at': now.add(deletedNotebookRetention).toIso8601String(),
            })
          : null;
      // Keep one transaction for the entire selection, even on SQLite builds
      // with a small bound-parameter limit. Stale or hidden IDs abort it.
      for (var start = 0; start < ids.length; start += 400) {
        final chunk = ids.sublist(start, min(start + 400, ids.length));
        final placeholders = List.filled(chunk.length, '?').join(',');
        final changed = await txn.update(
          'notes',
          {'is_deleted': deleted ? 1 : 0, 'updated_at': stamp},
          where:
              '''id IN ($placeholders) AND is_deleted=?
            AND ${visibleNote('notes')}
            AND ${deleted ? activeNotebook('notes') : _notebookNotDeleted}
            ${expectedRevision == null ? '' : 'AND updated_at=?'}''',
          whereArgs: [...chunk, deleted ? 0 : 1, scope ?? '-', ?expectedRevision],
        );
        if (changed != chunk.length) {
          if (expectedRevision != null) {
            throw StateError('笔记已被修改，请重新载入');
          }
          throw StateError('笔记已变更，请刷新后重试');
        }
        // A previous book deletion must never restore a later manual deletion.
        await txn.delete(
          'note_recycle_items',
          where: 'note_id IN ($placeholders)',
          whereArgs: chunk,
        );
        if (batchId != null) {
          await txn.rawInsert(
            '''INSERT INTO note_recycle_items(batch_id, note_id, book_id, reason)
              SELECT ?, id, book_id, 'manual' FROM notes WHERE id IN ($placeholders)''',
            [batchId, ...chunk],
          );
        }
        await txn.update(
          'notebooks',
          {'updated_at': stamp},
          where: '''is_deleted=0 AND id IN
            (SELECT notebook_id FROM notes WHERE id IN ($placeholders))''',
          whereArgs: chunk,
        );
      }
      return ids.length;
    });
  }

  // ========================
  // AI 使用次数追踪
  // ========================

  Future<void> insertAiUsage(int noteId) async {
    try {
      final db = await database;
      final now = DateTime.now().toIso8601String();
      await db.insert('ai_usage', {'note_id': noteId, 'used_at': now});
      debugPrint('[XiaoQi] DB: 记录AI使用 note_id=$noteId');
    } catch (e) {
      debugPrint('[XiaoQi] DB: 记录AI使用失败: $e');
      rethrow;
    }
  }

  Future<int> getTodayAiUsageCount() async {
    try {
      final db = await database;
      final now = DateTime.now();
      final today =
          '${now.year}-'
          '${now.month.toString().padLeft(2, '0')}-'
          '${now.day.toString().padLeft(2, '0')}';
      final List<Map<String, dynamic>> result = await db.rawQuery(
        'SELECT COUNT(*) as cnt FROM ai_usage WHERE used_at LIKE ?',
        ['$today%'],
      );
      final count = Sqflite.firstIntValue(result) ?? 0;
      debugPrint('[XiaoQi] DB: 今日AI使用次数 = $count');
      return count;
    } catch (e) {
      debugPrint('[XiaoQi] DB: 查询AI使用次数失败: $e');
      rethrow;
    }
  }

  // ========================
  // User CRUD
  // ========================

  Future<User?> getUser() async {
    try {
      final db = await database;
      final results = await db.query('user', limit: 1);
      if (results.isEmpty) {
        debugPrint('[XiaoQi] DB: 用户不存在');
        return null;
      }
      return User.fromMap(results.first);
    } catch (e) {
      debugPrint('[XiaoQi] DB: 查询用户失败: $e');
      rethrow;
    }
  }

  Future<void> upsertUser(String nickname) async {
    try {
      final db = await database;
      final existing = await getUser();
      if (existing != null) {
        await db.update(
          'user',
          {
            'nickname': nickname,
            'created_at': DateTime.now().toIso8601String(),
          },
          where: 'id = ?',
          whereArgs: [existing.id],
        );
        debugPrint('[XiaoQi] DB: 更新用户 id=${existing.id}, nickname=$nickname');
      } else {
        await db.insert('user', User(nickname: nickname).toMap());
        debugPrint('[XiaoQi] DB: 插入用户 nickname=$nickname');
      }
    } catch (e) {
      debugPrint('[XiaoQi] DB: 保存用户失败: $e');
      rethrow;
    }
  }
}
