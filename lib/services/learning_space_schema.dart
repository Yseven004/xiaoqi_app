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
      description TEXT NOT NULL DEFAULT '',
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

// Keep older databases readable by clients that do not display the summary.
Future<void> ensureLearningTaskDescription(DatabaseExecutor db) async {
  final columns = await db.rawQuery('PRAGMA table_info(learning_tasks)');
  if (columns.isNotEmpty && !columns.any((c) => c['name'] == 'description')) {
    await db.execute(
      "ALTER TABLE learning_tasks ADD COLUMN description TEXT NOT NULL DEFAULT ''",
    );
  }
}

Future<void> ensureLearningTaskManagementTable(DatabaseExecutor db) =>
    db.execute('''
      CREATE TABLE IF NOT EXISTS learning_task_management (
        task_id INTEGER PRIMARY KEY,
        pinned_at INTEGER,
        removed INTEGER NOT NULL DEFAULT 0
      )
    ''');

Future<void> upgradeTaskLibrary(DatabaseExecutor db) async {
  await ensureLearningTaskManagementTable(db);
  await db.execute('''CREATE TABLE IF NOT EXISTS learning_categories (
    id INTEGER PRIMARY KEY AUTOINCREMENT, scope TEXT NOT NULL,
    name TEXT NOT NULL COLLATE NOCASE, UNIQUE(scope,name))''');
  // The schema can be ahead of user_version after switching app builds.
  final columns = await db.rawQuery(
    'PRAGMA table_info(learning_knowledge_bases)',
  );
  if (!columns.any((column) => column['name'] == 'category_id')) {
    await db.execute(
      'ALTER TABLE learning_knowledge_bases ADD COLUMN category_id INTEGER',
    );
  }
  if (!columns.any((column) => column['name'] == 'artwork')) {
    await db.execute(
      'ALTER TABLE learning_knowledge_bases ADD COLUMN artwork TEXT',
    );
  }
  final notebooks = await db.rawQuery('PRAGMA table_info(notebooks)');
  final hasTaskId = notebooks.any((column) => column['name'] == 'task_id');
  if (!hasTaskId) {
    await db.execute('ALTER TABLE notebooks ADD COLUMN task_id INTEGER');
  }
  await db.execute(
    'CREATE INDEX IF NOT EXISTS idx_notebooks_task ON notebooks(task_id,is_deleted,is_archived)',
  );
  await db.execute(
    '''CREATE TABLE IF NOT EXISTS notebook_targets (
    scope TEXT NOT NULL, task_id INTEGER NOT NULL, conversation TEXT NOT NULL,
    notebook_id INTEGER NOT NULL, PRIMARY KEY(scope, task_id, conversation))''',
  );
  // Backfill only when introducing task_id. Even NULL can be an explicit choice.
  if (hasTaskId) return;

  // Never infer ownership from a note's subject, book title, or book references.
  await db.execute("""
    UPDATE notebooks SET task_id = (
      SELECT t.id FROM learning_tasks t
      LEFT JOIN learning_task_management m ON m.task_id=t.id
      JOIN conversation_note_notebooks c ON c.scope=t.scope
        AND c.purpose='task:' || t.id AND c.notebook_id=notebooks.id
      WHERE COALESCE(m.removed,0)=0)
    WHERE is_default=0
  """);
  // Android SQLite before 3.39 rejects HAVING without GROUP BY, even on
  // an empty database. Keep the uniqueness check inside the scalar result.
  await db.execute('''UPDATE notebooks SET task_id=(
    SELECT CASE WHEN COUNT(*)=1 THEN MIN(t.id) END FROM learning_tasks t
    LEFT JOIN learning_task_management m ON m.task_id=t.id
    WHERE t.book_id=notebooks.book_id AND COALESCE(m.removed,0)=0)
    WHERE is_default=0 AND book_id IS NOT NULL AND task_id IS NULL
    AND NOT EXISTS (SELECT 1 FROM conversation_note_notebooks c WHERE c.notebook_id=notebooks.id)
    AND (SELECT COUNT(DISTINCT scope) FROM learning_tasks)=1
  ''');
  await db.execute(
    """INSERT OR IGNORE INTO conversation_note_notebooks(scope,purpose,notebook_id)
    SELECT t.scope,'task:'||t.id,b.id FROM notebooks b JOIN learning_tasks t ON t.id=b.task_id""",
  );
}
