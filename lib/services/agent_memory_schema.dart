import 'package:sqflite/sqflite.dart';

Future<void> ensureAgentMemoryTables(DatabaseExecutor db) async {
  await db.execute('''
    CREATE TABLE IF NOT EXISTS agent_memory_settings (
      owner TEXT PRIMARY KEY, capture INTEGER NOT NULL DEFAULT 0,
      recall INTEGER NOT NULL DEFAULT 0
    )
  ''');
  await db.execute('''
    CREATE TABLE IF NOT EXISTS agent_memories (
      id INTEGER PRIMARY KEY AUTOINCREMENT, owner TEXT NOT NULL,
      scope TEXT NOT NULL, topic TEXT NOT NULL, kind TEXT NOT NULL,
      content TEXT NOT NULL, origin TEXT NOT NULL,
      source_chat TEXT NOT NULL, source_message TEXT NOT NULL,
      created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL,
      expires_at INTEGER, accessed_at INTEGER, revision INTEGER NOT NULL DEFAULT 1,
      UNIQUE(owner, scope, topic)
    )
  ''');
  await db.execute('''
    CREATE TABLE IF NOT EXISTS agent_memory_sources (
      owner TEXT NOT NULL, fingerprint TEXT NOT NULL,
      PRIMARY KEY(owner, fingerprint)
    )
  ''');
}
