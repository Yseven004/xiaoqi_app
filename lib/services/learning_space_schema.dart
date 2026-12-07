import 'package:sqflite/sqflite.dart';

Future<void> createLearningSpaceTables(DatabaseExecutor db) async {
  await db.execute('''
    CREATE TABLE IF NOT EXISTS learning_knowledge_bases (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      scope TEXT NOT NULL,
      title TEXT NOT NULL,
      description TEXT NOT NULL DEFAULT '',
      creator_name TEXT NOT NULL,
      cover_path TEXT,
      created_at TEXT NOT NULL
    )
  ''');
  await db.execute('''
    CREATE TABLE IF NOT EXISTS learning_tasks (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      scope TEXT NOT NULL,
      title TEXT NOT NULL,
      book_id INTEGER,
      knowledge_base_id INTEGER,
      UNIQUE(scope, book_id)
    )
  ''');
  await db.execute('''
    CREATE TABLE IF NOT EXISTS learning_materials (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      scope TEXT NOT NULL,
      identity TEXT NOT NULL,
      kind TEXT NOT NULL,
      title TEXT NOT NULL,
      location TEXT NOT NULL,
      readable_text TEXT,
      cover_url TEXT,
      site_name TEXT,
      attachment_id TEXT,
      attachment_expires_at TEXT,
      preparation_error TEXT,
      UNIQUE(scope, identity)
    )
  ''');
  await db.execute('''
    CREATE TABLE IF NOT EXISTS learning_knowledge_materials (
      knowledge_base_id INTEGER NOT NULL,
      material_id INTEGER NOT NULL,
      PRIMARY KEY (knowledge_base_id, material_id)
    )
  ''');
  await ensureLearningTaskManagementTable(db);
}

Future<void> ensureLearningTaskManagementTable(DatabaseExecutor db) =>
    db.execute('''
      CREATE TABLE IF NOT EXISTS learning_task_management (
        task_id INTEGER PRIMARY KEY,
        pinned_at INTEGER,
        removed INTEGER NOT NULL DEFAULT 0
      )
    ''');
