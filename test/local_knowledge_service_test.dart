import 'dart:convert';
import 'dart:io';
import 'dart:async';
import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:xiaoqi_app/models/note.dart';
import 'package:xiaoqi_app/services/database_service.dart';
import 'package:xiaoqi_app/services/learning_space_store.dart';
import 'package:xiaoqi_app/services/local_knowledge_encoder.dart';
import 'package:xiaoqi_app/services/local_knowledge_service.dart';
import 'package:xiaoqi_app/features/capabilities/data/capability_cloud_sync.dart';
import 'package:xiaoqi_app/pages/local_knowledge_search_page.dart';
import 'package:xiaoqi_app/models/reader_pagination.dart';

class _PendingSearch extends Fake implements LocalKnowledgeService {
  final pending = Completer<KnowledgeResults>();
  final source = const KnowledgeSource(
    'material:1',
    '旧资料',
    'link',
    text: '旧正文',
  );
  late final hit = KnowledgeHit(source, 'owner', 'v', 1, {
    'body': '旧正文',
    'label': '网页快照',
    'start': 0,
    'ordinal': 0,
  });
  @override
  Future<KnowledgeResults> search(
    String text, {
    int? taskId,
    Set<int>? allowedMaterials,
    Map<int, Set<String>>? allowedBookVersions,
    bool Function()? cancelled,
    int limit = 12,
  }) => pending.future;
  @override
  Future<KnowledgeSource?> resolve(KnowledgeHit hit) async => source;
  @override
  Future<String?> originalSection(KnowledgeHit hit) async => source.text;
}

List<int> _epub(String body) {
  final archive = Archive();
  final files = {
    'META-INF/container.xml':
        '<container><rootfiles><rootfile full-path="book.opf"/></rootfiles></container>',
    'book.opf':
        '<package><metadata><title>合成</title></metadata><manifest><item id="fruit" href="fruit.xhtml" media-type="application/xhtml+xml"/></manifest><spine><itemref idref="fruit"/></spine></package>',
    'fruit.xhtml': '<html><body><h1>果树</h1><p>$body</p></body></html>',
  };
  files.forEach(
    (name, text) => archive.addFile(ArchiveFile.bytes(name, utf8.encode(text))),
  );
  return ZipEncoder().encode(archive);
}

List<int> _pdf() {
  const text = 'BT /F1 12 Tf 40 180 Td (seasonal apple harvest) Tj ET';
  final objects = [
    '<< /Type /Catalog /Pages 2 0 R >>',
    '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
    '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 240] /Resources << /Font << /F1 4 0 R >> >> /Contents 5 0 R >>',
    '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>',
    '<< /Length ${text.length} >>\nstream\n$text\nendstream',
  ];
  final out = StringBuffer('%PDF-1.4\n');
  final offsets = <int>[];
  for (final (i, object) in objects.indexed) {
    offsets.add(out.length);
    out.write('${i + 1} 0 obj\n$object\nendobj\n');
  }
  final start = out.length;
  out.write('xref\n0 6\n0000000000 65535 f \n');
  for (final offset in offsets) {
    out.write('${offset.toString().padLeft(10, '0')} 00000 n \n');
  }
  out.write('trailer\n<< /Size 6 /Root 1 0 R >>\nstartxref\n$start\n%%EOF\n');
  return ascii.encode(out.toString());
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  for (final switchWhilePending in [true, false]) {
    testWidgets(
      'account change clears ${switchWhilePending ? 'late results' : 'open original'}',
      (tester) async {
        final fake = _PendingSearch();
        final revision =
            CapabilityCloudSync.instance.emailSessionRevision
                as ValueNotifier<int>;
        await tester.pumpWidget(
          MaterialApp(home: LocalKnowledgeSearchPage(service: fake)),
        );
        await tester.enterText(find.byType(TextField), '旧问题');
        await tester.tap(find.byTooltip('检索'));
        await tester.pump();
        if (switchWhilePending) revision.value++;
        fake.pending.complete((hits: [fake.hit], unavailable: 0));
        await tester.pumpAndSettle();
        if (!switchWhilePending) {
          await tester.tap(find.text('旧资料'));
          await tester.pumpAndSettle();
          expect(find.byType(SelectableText), findsOneWidget);
          revision.value++;
          await tester.pumpAndSettle();
          expect(find.byType(SelectableText), findsNothing);
          expect(find.text('账号已切换，请重新检索。'), findsOneWidget);
        }
        expect(find.text('旧资料'), findsNothing);
        expect(find.text('旧问题'), findsNothing);
      },
    );
  }

  const passages = {
    'clinic': '医生给病人开药治疗疾病。',
    'finance': '银行吸收储户存款，并向企业发放贷款。',
    'fruit': '果园里种植的苹果秋天成熟，采摘后口味酸甜，含有维生素。',
    'phone': '苹果公司推出新款智能手机，升级了处理器和摄像头。',
    'train': '旅客可以在铁路车站买票，搭乘高铁前往上海。',
    'space': '火箭将航天器送入轨道，宇航员前往空间站。',
  };
  test(
    'actual bundled model retrieves Chinese paraphrases, disambiguates and abstains',
    () async {
      final model = await LocalKnowledgeEncoder.load();
      const queries = {
        '大夫为患者开处方': 'clinic',
        '去哪里存钱借钱': 'finance',
        '苹果树结的水果味道如何': 'fruit',
        '苹果手机拍照的硬件升级': 'phone',
        '坐火车出行要怎么买票': 'train',
        '天文学家研究的黑洞是否可以蒸发': null,
        '怎样编织羊毛围巾': null,
      };
      final predictions = <String, String?>{};
      for (final entry in queries.entries) {
        final query = KnowledgeQuery(model, entry.key);
        final ranked = <(String, double)>[];
        for (final (id, body) in passages.entries.map(
          (v) => (v.key, v.value),
        )) {
          final score = query.score(body, model.encode(body));
          if (score != null) ranked.add((id, score));
        }
        ranked.sort((a, b) => b.$2.compareTo(a.$2));
        predictions[entry.key] = ranked.firstOrNull?.$1;
      }
      expect(
        LocalKnowledgeEncoder.terms(
          queries.keys.first,
        ).intersection(LocalKnowledgeEncoder.terms(passages['clinic']!)),
        isEmpty,
      );
      expect(predictions, queries);
    },
  );

  test(
    'task membership, account, content replacement, deletion and source resolution',
    () async {
      void login(String email) => FlutterSecureStorage.setMockInitialValues({
        'xiaoqi.auth.method.v1': 'email',
        'xiaoqi.auth.email.v1': email,
        'xiaoqi.capabilities.device_token.v1': 'synthetic',
      });
      login('alice@example.test');
      SharedPreferences.setMockInitialValues({});
      final db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
      final database = DatabaseService()..useDatabaseForTesting(db);
      final root = await Directory.systemTemp.createTemp('pi-knowledge-test-');
      const provider = MethodChannel('plugins.flutter.io/path_provider');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(provider, (_) async => root.path);
      addTearDown(() => messenger.setMockMethodCallHandler(provider, null));
      addTearDown(() async {
        database.useDatabaseForTesting(null);
        await db.close();
        await root.delete(recursive: true);
        FlutterSecureStorage.setMockInitialValues({});
      });
      await database.createForTesting(db);
      final store = await LearningSpaceStore.open();
      final task = await store.createTask('合成任务');
      final base = await store.saveKnowledgeBase(
        title: '合成资料',
        description: '',
        taskId: task.id,
      );
      final f = await File(
        '${root.path}/chapter.txt',
      ).writeAsString(passages['clinic']!);
      await store.importMaterial(
        base,
        'file_fixture',
        LearningMaterial(id: 0, kind: 'file', title: '资料 A', location: f.path),
      );
      final material = (await store.materials(taskId: task.id)).single;
      final note = await database.insertNote(
        Note(
          type: 'text',
          title: '记录 B',
          content: passages['phone']!,
          privateAccountScope: store.scope,
          createdAt: '2026-01-01',
          updatedAt: '2026-01-01',
        ),
      );
      final service = LocalKnowledgeService(store);
      final result = await service.search('大夫为患者开处方', taskId: task.id);
      expect(result.unavailable, 0);
      final hit = result.hits.first;
      expect(hit.source.materialId, material.id);
      expect(await service.originalSection(hit), contains('病人'));
      final report = Platform.environment['PI_AGENT_EVAL_JSONL'];
      if (report != null && report.isNotEmpty) {
        await File(report).writeAsString(
          '${jsonEncode({
            'reference': {
              'retrieved_ids': ['material:${material.id}'],
            },
            'output': {'retrieved_ids': result.hits.map((v) => v.source.key).toSet().toList()},
          })}\n',
          mode: FileMode.append,
        );
      }
      expect(
        (await service.search(
          '智能手机处理器',
          taskId: task.id,
        )).hits.where((v) => v.source.noteId != null),
        isEmpty,
      );
      final notes = (await service.search('智能手机处理器')).hits;
      expect(notes.first.source.noteId, note);
      expect(
        (await service.search(
          '大夫为患者开处方',
          taskId: task.id,
          allowedMaterials: <int>{},
        )).hits,
        isEmpty,
      );
      expect(
        (await service.search('大夫为患者开处方', cancelled: () => true)).hits,
        isEmpty,
      );
      await f.writeAsString(passages['space']!);
      expect(await service.resolve(hit), isNull);
      expect((await service.search('大夫为患者开处方', taskId: task.id)).hits, isEmpty);
      await store.unlinkMaterial(base, material.id);
      expect((await service.search('航天器', taskId: task.id)).hits, isEmpty);
      final bytes = _epub(passages['fruit']!);
      final version = sha256.convert(bytes).toString();
      final bookFile = await File('${root.path}/book.epub').writeAsBytes(bytes);
      final book = await db.insert('books', {
        'canonical_key': 'fixture',
        'title': '合成书',
        'created_at': '2026',
        'updated_at': '2026',
      });
      await db.insert('book_sources', {
        'book_id': book,
        'display_name': '样本.epub',
        'format': 'epub',
        'file_path': bookFile.path,
        'file_size': bytes.length,
        'content_hash': version,
        'status': 'ready',
        'created_at': '2026',
        'updated_at': '2026',
      });
      await store.associateMaterials(base, [-book]);
      final bookMaterial = (await store.materials(taskId: task.id)).single;
      final foundBook = (await service.search(
        '苹果树结的水果味道如何',
        taskId: task.id,
        allowedBookVersions: {
          bookMaterial.id: {version},
        },
      )).hits.first;
      expect(foundBook.chapter, 'epub:fruit');
      expect((foundBook.anchor as FlowReaderAnchor).chapterId, 'epub:fruit');
      expect(await service.originalSection(foundBook), contains('秋天成熟'));
      var current = true;
      final pendingHandles = service.rankAgentMaterials(
        '',
        [
          (bookMaterial.id, <String, Object?>{'id': 'authorized-book'}),
        ],
        taskId: task.id,
        isCurrent: () => current,
      );
      current = false;
      expect(await pendingHandles, isEmpty);
      final handles = await service.rankAgentMaterials(
        '苹果树结的水果味道如何',
        [
          (
            bookMaterial.id,
            <String, Object?>{
              'id': 'authorized-book',
              'reading_book_id': 'remote-book',
              'source_version': version,
            },
          ),
        ],
        taskId: task.id,
        isCurrent: () => true,
      );
      expect(handles.single['local_knowledge'], {
        'version': version,
        'candidates': [
          {'chapter_id': 'epub:fruit'},
        ],
      });
      expect(jsonEncode(handles), isNot(contains('果园')));
      await store.unlinkMaterial(base, bookMaterial.id);
      expect(await service.resolve(foundBook), isNull);
      await store.associateMaterials(base, [bookMaterial.id]);
      expect(
        (await service.search(
          '苹果树',
          taskId: task.id,
          allowedBookVersions: {
            bookMaterial.id: {'stale'},
          },
        )).hits,
        isEmpty,
      );
      await db.update(
        'books',
        {'is_deleted': 1},
        where: 'id=?',
        whereArgs: [book],
      );
      expect(await service.resolve(foundBook), isNull);
      expect(
        await db.query(
          'local_knowledge_passages_v1',
          where: 'source=?',
          whereArgs: [foundBook.source.key],
        ),
        isEmpty,
      );
      final pdf = await File('${root.path}/book.pdf').writeAsBytes(_pdf());
      await store.importMaterial(
        base,
        'pdf_fixture',
        LearningMaterial(id: 0, kind: 'file', title: 'PDF', location: pdf.path),
      );
      final pdfHits = await service.search(
        'seasonal apple harvest',
        taskId: task.id,
      );
      expect(pdfHits.unavailable, 0);
      expect((pdfHits.hits.first.anchor as PdfReaderAnchor).pageNumber, 1);
      final benchmark = Platform.environment['PI_KNOWLEDGE_BENCHMARK_JSON'];
      if (benchmark != null && benchmark.isNotEmpty) {
        final body = List.generate(
          400,
          (i) => '$i ${passages.values.join(' ')}',
        ).join('\n');
        await store.importMaterial(
          base,
          'benchmark',
          LearningMaterial(
            id: 0,
            kind: 'link',
            title: '本机压测样本',
            location: 'https://example.test/fixture',
            readableText: body,
          ),
        );
        final fixture = (await store.materials(
          taskId: task.id,
        )).singleWhere((m) => m.title == '本机压测样本');
        final samples = <int>[];
        for (var i = 0; i < 2; i++) {
          final clock = Stopwatch()..start();
          final found = await service.search(
            '苹果手机',
            taskId: task.id,
            allowedMaterials: {fixture.id},
          );
          samples.add(clock.elapsedMilliseconds);
          expect(found.hits, isNotEmpty);
        }
        final chunks =
            (await db.rawQuery(
                  'SELECT count(*) AS n FROM local_knowledge_passages_v1 WHERE scope=? AND source=?',
                  [store.scope, 'material:${fixture.id}'],
                )).single['n']
                as int;
        await File(benchmark).writeAsString(
          jsonEncode({
            'characters': body.length,
            'chunks': chunks,
            'cold_ms': samples.first,
            'warm_ms': samples.last,
          }),
        );
      }
      await db.update(
        'notes',
        {'is_deleted': 1},
        where: 'id = ?',
        whereArgs: [note],
      );
      expect(await service.resolve(notes.first), isNull);
      expect(
        (await db.query(
          'local_knowledge_passages_v1',
          where: 'source=?',
          whereArgs: ['note:$note'],
        )),
        isEmpty,
      );
      login('bob@example.test');
      await expectLater(service.search('航天器'), throwsStateError);
      expect(await (await LocalKnowledgeService.open()).resolve(hit), isNull);
    },
  );
}
