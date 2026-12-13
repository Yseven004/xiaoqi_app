import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as path;
import 'package:pdfrx/pdfrx.dart';
import 'package:sqflite/sqflite.dart';

import '../models/book_source.dart';
import '../models/note.dart';
import '../models/reader_pagination.dart';
import 'book_library_service.dart';
import 'database_service.dart';
import 'learning_space_store.dart';
import 'local_knowledge_encoder.dart';
import 'source_document_loader.dart';

class KnowledgeSource {
  const KnowledgeSource(
    this.key,
    this.title,
    this.format, {
    this.filePath,
    this.text,
    this.materialId,
    this.bookSource,
    this.noteId,
  });
  final String key, title, format;
  final String? filePath, text;
  final int? materialId, noteId;
  final BookSourceRecord? bookSource;

  Future<String> version() async => filePath == null
      ? sha256.convert(utf8.encode(text ?? '')).toString()
      : (await sha256.bind(File(filePath!).openRead()).first).toString();
}

class KnowledgeHit {
  const KnowledgeHit(
    this.source,
    this.scope,
    this.version,
    this.score,
    this.row, {
    this.taskId,
  });
  final KnowledgeSource source;
  final String scope, version;
  final int? taskId;
  final double score;
  final Map<String, Object?> row;
  String get excerpt => row['body'] as String;
  String get label => row['label'] as String;
  int? get page => row['page'] as int?;
  String? get chapter => row['chapter'] as String?;
  int get start => row['start'] as int;
  String get documentId => source.bookSource == null
      ? source.key
      : 'book:${source.bookSource!.bookId}';
  String get chunkId => '${source.key}:$version:${row['ordinal']}';
  ReaderAnchor get anchor => page == null
      ? FlowReaderAnchor(
          sourceId: source.key,
          chapterId: chapter ?? 'body',
          characterOffset: start,
        )
      : PdfReaderAnchor(
          sourceId: source.key,
          pageNumber: page!,
          characterOffset: start,
        );
}

typedef KnowledgeResults = ({List<KnowledgeHit> hits, int unavailable});
typedef _Section = ({String text, String label, int? page, String? chapter});

class LocalKnowledgeService {
  LocalKnowledgeService(this.store);
  final LearningSpaceStore store;
  static const _table = 'local_knowledge_passages_v1';

  static Future<LocalKnowledgeService> open() async =>
      LocalKnowledgeService(await LearningSpaceStore.open());

  /// Only existing authorized material handles enter the Agent. Local text and
  /// embedding vectors stay on the device.
  Future<List<Map<String, Object?>>> rankAgentMaterials(
    String query,
    List<(int, Map<String, Object?>)> materialHandles, {
    int? taskId,
    required bool Function() isCurrent,
  }) async {
    final ready = [
      for (final (id, material) in materialHandles) (id, {...material}),
    ];
    final ranks = <String, double>{};
    if (ready.isNotEmpty && query.trim().isNotEmpty && isCurrent()) {
      try {
        final allowedBookVersions = <int, Set<String>>{};
        for (final (id, material) in ready) {
          if (material['source_version'] case final String version) {
            (allowedBookVersions[id] ??= {}).add(version);
          }
        }
        final results = await search(
          query,
          taskId: taskId,
          allowedMaterials: ready.map((entry) => entry.$1).toSet(),
          allowedBookVersions: allowedBookVersions,
          cancelled: () => !isCurrent(),
        );
        for (final (materialId, material) in ready) {
          final hits = results.hits
              .where(
                (hit) =>
                    hit.source.materialId == materialId &&
                    (hit.source.bookSource == null ||
                        material['source_version'] == hit.version),
              )
              .toList();
          if (hits.isEmpty) continue;
          ranks[material['id'] as String] = hits.first.score;
          final candidates = <Map<String, Object?>>[];
          final seen = <(int?, String?)>{};
          for (final hit in hits) {
            final chapter =
                hit.source.format == 'epub' &&
                    material['reading_book_id'] != null
                ? hit.chapter
                : null;
            if (hit.page == null && chapter == null) continue;
            if (!seen.add((hit.page, chapter))) continue;
            candidates.add({'page': ?hit.page, 'chapter_id': ?chapter});
            if (candidates.length == 3) break;
          }
          if (candidates.isNotEmpty) {
            material['local_knowledge'] = {
              'version': hits.first.version,
              'candidates': candidates,
            };
          }
        }
      } on Object {
        await store.checkAccount();
        // Eligible remote materials still have their existing text index.
      }
    }
    if (!isCurrent()) return [];
    final materials = await store.materials(taskId: taskId);
    if (!isCurrent()) return [];
    final linked = {
      for (final material in materials)
        if (!material.unavailable) material.id,
    };
    final allowed = [
      for (final (id, material) in ready)
        if (linked.contains(id)) material,
    ];
    final order = {for (final (i, m) in allowed.indexed) m: i};
    allowed.sort((a, b) {
      final cmp = (ranks[b['id']] ?? -1).compareTo(ranks[a['id']] ?? -1);
      return cmp == 0 ? order[a]!.compareTo(order[b]!) : cmp;
    });
    return allowed;
  }

  Future<List<KnowledgeSource>> _sources({
    int? taskId,
    Set<int>? allowedMaterials,
    Map<int, Set<String>>? allowedBookVersions,
  }) async {
    final result = <KnowledgeSource>[];
    final library = BookLibraryService();
    for (final material in await store.materials(taskId: taskId)) {
      if (material.unavailable ||
          (allowedMaterials != null &&
              !allowedMaterials.contains(material.id))) {
        continue;
      }
      if (material.bookId case final bookId?) {
        for (final book in await library.listSourcesForBook(bookId)) {
          if (book.status == 'ready' &&
              (allowedBookVersions == null ||
                  allowedBookVersions[material.id]?.contains(
                        book.contentHash.toLowerCase(),
                      ) ==
                      true)) {
            result.add(
              KnowledgeSource(
                'book:${book.id}',
                material.title,
                book.format,
                materialId: material.id,
                filePath: book.filePath,
                bookSource: book,
              ),
            );
          }
        }
      } else if (material.kind == 'link') {
        result.add(
          KnowledgeSource(
            'material:${material.id}',
            material.title,
            'link',
            materialId: material.id,
            text: material.readableText,
          ),
        );
      } else {
        final ext = path.extension(material.location);
        result.add(
          KnowledgeSource(
            'material:${material.id}',
            material.title,
            normalizeBookSourceFormat(ext.isEmpty ? '' : ext.substring(1)),
            materialId: material.id,
            filePath: material.location,
          ),
        );
      }
    }
    if (taskId == null && allowedMaterials == null) {
      for (final note in await DatabaseService().queryAllNotes()) {
        if (note.id != null) result.add(noteSource(note));
      }
    }
    await store.checkAccount();
    return result;
  }

  static KnowledgeSource noteSource(Note note) {
    final title = note.title.trim().isEmpty ? '未命名笔记' : note.title.trim();
    return KnowledgeSource(
      'note:${note.id}',
      title,
      'note',
      text: [
        note.title,
        note.content,
      ].where((s) => s.trim().isNotEmpty).join('\n'),
      noteId: note.id,
    );
  }

  static Future<void> ensureSchema(Database db) async {
    await db.transaction((tx) async {
      await tx.execute('''CREATE TABLE IF NOT EXISTS $_table (
        scope TEXT NOT NULL, source TEXT NOT NULL, ordinal INTEGER NOT NULL,
        version TEXT NOT NULL, model TEXT NOT NULL, body TEXT NOT NULL, label TEXT NOT NULL,
        page INTEGER, chapter TEXT, start INTEGER NOT NULL, embedding BLOB NOT NULL,
        PRIMARY KEY (scope, source, ordinal))''');
      for (final (sourceTable, prefix, columns) in [
        ('notes', 'note', 'title,content,is_deleted,private_account_scope'),
        (
          'book_sources',
          'book',
          'book_id,file_path,content_hash,status,format',
        ),
        ('learning_materials', 'material', 'scope,kind,location,readable_text'),
      ]) {
        for (final event in ['DELETE', 'UPDATE']) {
          final triggerEvent = event == 'UPDATE' ? 'UPDATE OF $columns' : event;
          await tx.execute(
            '''CREATE TRIGGER IF NOT EXISTS knowledge_${sourceTable}_${event.toLowerCase()}
            AFTER $triggerEvent ON $sourceTable BEGIN
            DELETE FROM $_table WHERE source = '$prefix:' || OLD.id;
            END''',
          );
        }
      }
      await tx.execute('''CREATE TRIGGER IF NOT EXISTS knowledge_book_trashed
          AFTER UPDATE OF is_deleted ON books WHEN NEW.is_deleted != 0 BEGIN
          DELETE FROM $_table WHERE source IN
            (SELECT 'book:' || id FROM book_sources WHERE book_id=NEW.id);
          END''');
      await tx.execute('''CREATE TRIGGER IF NOT EXISTS knowledge_book_deleted
          AFTER DELETE ON books BEGIN
          DELETE FROM $_table WHERE source IN
            (SELECT 'book:' || id FROM book_sources WHERE book_id=OLD.id);
          END''');
    });
  }

  Future<KnowledgeResults> search(
    String text, {
    int? taskId,
    Set<int>? allowedMaterials,
    Map<int, Set<String>>? allowedBookVersions,
    bool Function()? cancelled,
    int limit = 12,
  }) async {
    final queryText = text.trim();
    if (queryText.isEmpty || limit <= 0) {
      return (hits: <KnowledgeHit>[], unavailable: 0);
    }
    final sources = await _sources(
      taskId: taskId,
      allowedMaterials: allowedMaterials,
      allowedBookVersions: allowedBookVersions,
    );
    final db = await DatabaseService().database;
    await ensureSchema(db);
    final model = await LocalKnowledgeEncoder.load();
    final query = KnowledgeQuery(model, queryText);
    final best = <KnowledgeHit>[];
    var unavailable = 0;
    for (final source in sources) {
      if (cancelled?.call() == true) {
        return (hits: <KnowledgeHit>[], unavailable: 0);
      }
      await store.checkAccount();
      try {
        final version = await source.version();
        final expected = source.bookSource?.contentHash.toLowerCase();
        if (expected != null && expected.isNotEmpty && version != expected) {
          unavailable++;
          continue;
        }
        final count = await _index(
          db,
          model,
          source,
          version,
          cancelled,
          taskId,
        );
        if (count == 0) {
          unavailable++;
          continue;
        }
        for (var offset = 0; offset < count; offset += 128) {
          if (cancelled?.call() == true) {
            return (hits: <KnowledgeHit>[], unavailable: 0);
          }
          final rows = await db.query(
            _table,
            where:
                'scope = ? AND source = ? AND model = ? AND version = ? AND ordinal >= ?',
            whereArgs: [
              store.scope,
              source.key,
              LocalKnowledgeEncoder.version,
              version,
              offset,
            ],
            orderBy: 'ordinal',
            limit: 128,
          );
          for (final row in rows) {
            final bytes = row['embedding'] as Uint8List;
            final vectors = Float32List.sublistView(Uint8List.fromList(bytes));
            final score = query.score(row['body'] as String, vectors);
            if (score == null ||
                (best.length == limit && best.last.score >= score)) {
              continue;
            }
            best.add(
              KnowledgeHit(
                source,
                store.scope,
                version,
                score,
                row,
                taskId: taskId,
              ),
            );
            best.sort((a, b) => b.score.compareTo(a.score));
            if (best.length > limit) best.removeLast();
          }
        }
      } on Object {
        await store.checkAccount();
        unavailable++;
      }
    }
    final current = {
      for (final s in await _sources(
        taskId: taskId,
        allowedMaterials: allowedMaterials,
        allowedBookVersions: allowedBookVersions,
      ))
        s.key: s,
    };
    final checked = <String, String?>{};
    for (final hit in best) {
      if (checked.containsKey(hit.source.key)) continue;
      try {
        checked[hit.source.key] = await current[hit.source.key]?.version();
      } on FileSystemException {
        checked[hit.source.key] = null;
      }
    }
    await store.checkAccount();
    if (cancelled?.call() == true) {
      return (hits: <KnowledgeHit>[], unavailable: 0);
    }
    return (
      hits: best
          .where((hit) => checked[hit.source.key] == hit.version)
          .toList(),
      unavailable: unavailable,
    );
  }

  Future<KnowledgeSource?> resolve(KnowledgeHit hit) async {
    if (store.scope != hit.scope) return null;
    final source = (await _sources(
      taskId: hit.taskId,
    )).where((s) => s.key == hit.source.key).firstOrNull;
    if (source == null || await source.version() != hit.version) return null;
    await store.checkAccount();
    return source;
  }

  Future<String?> originalSection(KnowledgeHit hit) async {
    final source = await resolve(hit);
    if (source == null) return null;
    final sections = await _sections(source);
    final section = sections
        .where((s) => s.page == hit.page && s.chapter == hit.chapter)
        .firstOrNull;
    if (section == null || !(section.text.startsWith(hit.excerpt, hit.start))) {
      return null;
    }
    await store.checkAccount();
    return section.text;
  }

  Future<int> _index(
    Database db,
    LocalKnowledgeEncoder model,
    KnowledgeSource source,
    String version,
    bool Function()? cancelled,
    int? taskId,
  ) async {
    final args = [
      store.scope,
      source.key,
      LocalKnowledgeEncoder.version,
      version,
    ];
    final count = Sqflite.firstIntValue(
      await db.rawQuery(
        'SELECT count(*) FROM $_table WHERE scope=? AND source=? AND model=? AND version=?',
        args,
      ),
    )!;
    if (count > 0) return count;
    // Parse before the transaction so other app writes can continue while reading a book.
    final sections = await _sections(source, cancelled: cancelled);
    final rows = <Map<String, Object?>>[];
    for (final section in sections) {
      for (var i = 0; i < section.text.length;) {
        if (cancelled?.call() == true) return 0;
        final end = math.min(i + 300, section.text.length);
        final body = section.text.substring(i, end);
        if (body.trim().isNotEmpty) {
          final vector = model.encode(body);
          rows.add({
            'scope': store.scope,
            'source': source.key,
            'ordinal': rows.length,
            'model': LocalKnowledgeEncoder.version,
            'version': version,
            'body': body,
            'label': section.label,
            'start': i,
            'chapter': section.chapter,
            'page': section.page,
            'embedding': Uint8List.view(vector.buffer),
          });
          if (rows.length % 12 == 0) await Future<void>.delayed(Duration.zero);
        }
        if (end == section.text.length) break;
        i = end - 48;
      }
    }
    if (cancelled?.call() == true || await source.version() != version) {
      return 0;
    }
    await store.checkAccount();
    return db.transaction((tx) async {
      // A source can be deleted or replaced while its document is being parsed.
      // Check the owning rows under the same lock that publishes the index.
      if (!await _stillCurrent(tx, source, taskId)) return 0;
      await tx.delete(
        _table,
        where: 'scope=? AND source=?',
        whereArgs: [store.scope, source.key],
      );
      for (var start = 0; start < rows.length; start += 128) {
        final batch = tx.batch();
        for (final row in rows.skip(start).take(128)) {
          batch.insert(_table, row);
        }
        await batch.commit(noResult: true);
      }
      return rows.length;
    });
  }

  Future<bool> _stillCurrent(
    Transaction tx,
    KnowledgeSource source,
    int? taskId,
  ) async {
    if (taskId != null) {
      final permitted = await tx.rawQuery(
        '''SELECT 1 FROM learning_tasks t
        JOIN learning_knowledge_materials l ON l.knowledge_base_id=t.knowledge_base_id
        JOIN learning_materials m ON m.id=l.material_id AND m.scope=t.scope
        WHERE t.scope=? AND t.id=? AND m.id=? AND NOT EXISTS
        (SELECT 1 FROM learning_task_management d WHERE d.task_id=t.id AND d.removed=1)''',
        [store.scope, taskId, source.materialId],
      );
      if (permitted.isEmpty) return false;
    }
    if (source.noteId case final id?) {
      final rows = await tx.query(
        'notes',
        where:
            'id=? AND is_deleted=0 AND ${DatabaseService.activeNotebook('notes')} AND ${DatabaseService.visibleNote('notes')}',
        whereArgs: [id, store.scope],
      );
      return rows.isNotEmpty &&
          noteSource(Note.fromMap(rows.single)).text == source.text;
    }
    if (source.bookSource case final book?) {
      return (await tx.rawQuery(
        '''SELECT 1 FROM book_sources s JOIN books b ON b.id=s.book_id
        WHERE s.id=? AND s.book_id=? AND s.file_path=? AND s.content_hash=? AND s.status='ready'
        AND b.is_deleted=0''',
        [book.id, book.bookId, source.filePath, book.contentHash],
      )).isNotEmpty;
    }
    final rows = await tx.query(
      'learning_materials',
      where: 'id=? AND scope=?',
      whereArgs: [source.materialId, store.scope],
    );
    if (rows.isEmpty) return false;
    return source.format == 'link'
        ? rows.single['readable_text'] == source.text
        : rows.single['location'] == source.filePath;
  }

  static Future<List<_Section>> _sections(
    KnowledgeSource source, {
    bool Function()? cancelled,
  }) async {
    if (source.filePath == null) {
      return [
        (
          text: source.text ?? '',
          label: source.noteId == null ? '网页快照' : '笔记正文',
          page: null,
          chapter: null,
        ),
      ];
    }
    final file = source.filePath!;
    if (source.format == 'pdf') {
      await pdfrxFlutterInitialize();
      final doc = await PdfDocument.openFile(
        file,
        passwordProvider: () async => null,
      );
      try {
        if (doc.permissions?.allowsCopying == false) return [];
        final pages = <_Section>[];
        for (final page in doc.pages) {
          if (cancelled?.call() == true) return [];
          final n = page.pageNumber;
          pages.add((
            text: (await page.loadText())?.fullText ?? '',
            label: '第 $n 页',
            page: n,
            chapter: null,
          ));
        }
        return pages;
      } finally {
        await doc.dispose();
      }
    }
    final format = source.format;
    return Isolate.run(() async {
      final document = await const SourceDocumentLoader().parseFile(
        file,
        format: format,
      );
      return [
        for (final chapter in document.chapters)
          (
            text: chapter.plainText,
            label: chapter.title.isEmpty
                ? '第 ${chapter.order + 1} 节'
                : chapter.title,
            page: null,
            chapter: chapter.id,
          ),
      ];
    });
  }
}
