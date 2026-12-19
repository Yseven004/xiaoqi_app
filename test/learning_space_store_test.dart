import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:xiaoqi_app/features/ai_study_annotation/data/ai_conversation_history.dart';
import 'package:xiaoqi_app/models/agent_material_evidence.dart';
import 'package:xiaoqi_app/services/database_service.dart';
import 'package:xiaoqi_app/services/learning_space_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  const pathProvider = MethodChannel('plugins.flutter.io/path_provider');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final database = DatabaseService();
  late Database db;
  late Directory root;

  void signIn(String email) => FlutterSecureStorage.setMockInitialValues({
    'xiaoqi.auth.method.v1': 'email',
    'xiaoqi.auth.email.v1': email,
    'xiaoqi.capabilities.device_token.v1': 'synthetic',
  });

  setUp(() async {
    signIn('alice@example.test');
    SharedPreferences.setMockInitialValues({});
    root = await Directory.systemTemp.createTemp('xiaoqi_learning_space_');
    messenger.setMockMethodCallHandler(pathProvider, (_) async => root.path);
    db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    database.useDatabaseForTesting(db);
    await database.createForTesting(db);
  });

  tearDown(() async {
    database.useDatabaseForTesting(null);
    messenger.setMockMethodCallHandler(pathProvider, null);
    FlutterSecureStorage.setMockInitialValues({});
    await db.close();
    await root.delete(recursive: true);
  });

  Future<int> addBook() => db.insert('books', {
    'canonical_key': 'same-book',
    'title': '学习 Flutter',
    'created_at': '2026-12-02',
    'updated_at': '2026-12-02',
  });

  for (final multiAccount in [false, true]) {
    test('v44 → v45 只回填唯一且有效的任务，多个账号=$multiAccount', () async {
      // Use the v44 notebook shape, including rows with explicit mappings.
      await db.execute('DROP TABLE notebooks');
      await db.execute('''CREATE TABLE notebooks (
        id INTEGER PRIMARY KEY, book_id INTEGER, is_default INTEGER,
        is_deleted INTEGER DEFAULT 0, is_archived INTEGER DEFAULT 0)''');
      await db.execute('''INSERT INTO notebooks(id,book_id,is_default) VALUES
        (1,10,0),(2,20,0),(3,30,1),(4,40,0),(5,50,0),(6,60,0)''');
      await db.execute(
        '''INSERT INTO learning_tasks(id,scope,title,book_id) VALUES
        (11,'alice','匹配',10),(22,'alice','移除',20),(33,'alice','默认',30),
        (44,'alice','指定',40),(55,'alice','保留',50)''',
      );
      if (multiAccount) {
        await db.execute(
          "INSERT INTO learning_tasks(scope,title,book_id) VALUES ('bob','另一账号',10)",
        );
      }
      await db.insert('learning_task_management', {
        'task_id': 22,
        'removed': 1,
      });
      await db.execute('''INSERT INTO conversation_note_notebooks VALUES
        ('alice','task:33',4),('alice','conversation:other',5)''');

      await database.migrateForTesting(db, 44, 45);
      final rows = await db.query('notebooks', orderBy: 'id');
      expect(rows.map((row) => row['task_id']), [
        multiAccount ? null : 11,
        null,
        null,
        33,
        null,
        null,
      ]);
      // Reopening must not override a later explicit unlink.
      await db.execute('UPDATE notebooks SET task_id=NULL WHERE id=1');
      await database.migrateForTesting(db, 44, 45);
      expect(
        (await db.query('notebooks', where: 'id=1')).single['task_id'],
        isNull,
      );
    });
  }

  test(
    'task management is durable, account scoped, and preserves materials',
    () async {
      final store = await LearningSpaceStore.open();
      final first = await store.createTask('旧主题');
      final second = await store.createTask('新主题');
      final base = await store.saveKnowledgeBase(
        title: '保留资料',
        description: '',
        taskId: first.id,
      );
      final bookId = await addBook();
      expect(await store.setReadingTask(bookId), isTrue);
      final reading = (await store.tasks()).singleWhere(
        (task) => task.bookId == bookId,
      );

      await store.setTasksPinned([first.id, reading.id], true);
      final reopened = await LearningSpaceStore.open();
      expect((await reopened.tasks()).map((task) => task.id), [
        reading.id,
        first.id,
        second.id,
      ]);
      await reopened.setTasksPinned([first.id], false);
      expect((await reopened.tasks()).last.id, first.id);

      signIn('bob@example.test');
      final other = await LearningSpaceStore.open();
      await other.removeTasks([first.id, reading.id]);
      await other.setTasksPinned([second.id], true);
      expect(await other.tasks(), isEmpty);
      expect(
        await other.taskMembership(first.id),
        LearningTaskMembership.absent,
      );
      await expectLater(store.removeTasks([first.id]), throwsStateError);

      signIn('alice@example.test');
      expect(await store.ownsTask(first.id), isTrue);
      await store.removeTasks([first.id, reading.id]);
      await store.removeTasks([reading.id]);
      await store.setTasksPinned([first.id], true);
      final directory = await store.taskDirectory();
      expect(directory.tasks.single.id, second.id);
      expect(directory.tasks.single.isPinned, isFalse);
      expect(directory.removedIds, {first.id, reading.id});
      expect(
        await store.taskMembership(first.id),
        LearningTaskMembership.removed,
      );
      expect(await store.ownsTask(first.id), isFalse);
      expect(
        await store.taskMembership(reading.id, bookId: bookId),
        LearningTaskMembership.removed,
      );
      expect(
        await store.taskMembership(reading.id, bookId: bookId + 1),
        LearningTaskMembership.absent,
      );
      expect(
        await store.taskMembership(first.id, bookId: bookId),
        LearningTaskMembership.absent,
      );
      expect((await store.knowledgeBases()).single.id, base);
      expect(
        await db.query('books', where: 'id = ?', whereArgs: [bookId]),
        hasLength(1),
      );
      await expectLater(store.associateTask(first.id, base), throwsStateError);

      expect(await store.setReadingTask(bookId), isTrue);
      final restored = (await store.tasks()).singleWhere(
        (task) => task.bookId == bookId,
      );
      expect(restored.id, reading.id);
      expect(restored.isPinned, isFalse);
      expect(await store.setReadingTask(bookId), isFalse);
    },
  );

  test(
    'WeChat return remains scoped and replay matching uses file contents',
    () async {
      final store = await LearningSpaceStore.open();
      final baseId = await store.saveKnowledgeBase(
        title: '微信资料',
        description: '',
      );
      final ticket = await store.beginWechatImport(baseId);
      expect(await store.pendingWechatReturn(), (
        baseId: baseId,
        token: ticket,
      ));

      final original = await File(
        p.join(root.path, 'original.txt'),
      ).writeAsString('第一份');
      final replay = await original.copy(p.join(root.path, 'copied.txt'));
      final other = await File(
        p.join(root.path, 'other.txt'),
      ).writeAsString('不同内容');
      await store.rememberWechatReturn([original]);
      expect(await store.isRepeatWechatReturn([replay]), isTrue);
      expect(await store.isRepeatWechatReturn([other]), isFalse);

      signIn('bob@example.test');
      final otherAccount = await LearningSpaceStore.open();
      expect(await otherAccount.pendingWechatReturn(), (
        baseId: null,
        token: ticket,
      ));
      expect(await otherAccount.isRepeatWechatReturn([replay]), isFalse);
      await otherAccount.clearWechatImport(ticket);
      expect(await otherAccount.pendingWechatReturn(), isNull);
    },
  );

  test(
    'dedup shares the original and base deletion preserves saved citations',
    () async {
      final store = await LearningSpaceStore.open();
      final topic = await store.createTask('理解动画控制器');
      final first = await store.saveKnowledgeBase(
        taskId: topic.id,
        title: '动画资料',
        description: '',
      );
      final second = await store.saveKnowledgeBase(
        title: '参考资料',
        description: '',
      );
      final fixture = await File(
        p.join(root.path, 'original.md'),
      ).writeAsString('动画时长和曲线');

      expect(await store.importFile(first, fixture, '动画.md'), isTrue);
      expect(await store.importFile(first, fixture, '复制.md'), isFalse);
      expect(await store.importFile(second, fixture, '另一份名称.md'), isTrue);
      final material = (await store.materials()).single;
      expect((await store.materials(taskId: topic.id)).single.id, material.id);
      expect((await store.materials(baseId: second)).single.id, material.id);
      expect((await store.knowledgeBases()).map((base) => base.materialCount), [
        1,
        1,
      ]);

      final history = AiConversationHistoryService();
      final question = AiConversationMessage(
        id: 'topic-question',
        text: '动画时长在哪里？',
        isUser: true,
        createdAt: DateTime(2026, 12, 2),
      );
      final citation = AgentMaterialEvidence(
        id: 'animation-citation',
        materialId: 'learning-${material.id}',
        title: material.title,
        page: 1,
      );
      final record = AiConversationRecord.empty(learningTaskId: topic.id)
          .copyWith(nodes: [question])
          .appendAnswerVersion(
            question.id,
            AiConversationMessage(
              text: '资料正文有时长和曲线。',
              isUser: false,
              createdAt: DateTime(2026, 12, 2, 0, 1),
              materialEvidence: [citation],
            ),
          );
      await history.save(record);

      await store.unlinkMaterial(first, material.id);
      expect(await store.materials(taskId: topic.id), isEmpty);
      expect((await store.materials(baseId: second)).single.id, material.id);
      expect(await File(material.location).readAsString(), '动画时长和曲线');

      await store.associateMaterials(first, [material.id]);
      await store.deleteKnowledgeBase(first);
      expect((await store.tasks()).single.knowledgeBaseId, isNull);
      expect((await store.knowledgeBases()).single.id, second);
      expect((await store.materials(baseId: second)).single.id, material.id);
      expect((await store.material(material.id))?.location, material.location);
      expect(await File(material.location).readAsString(), '动画时长和曲线');
      expect((await store.materials(linkedOnly: true)).single.id, material.id);
      await store.unlinkMaterial(second, material.id);
      expect(await store.materials(linkedOnly: true), isEmpty);
      expect((await store.materials()).single.id, material.id);

      final saved = (await AiConversationHistoryService().get(record.id))!;
      expect(saved.learningTaskId, topic.id);
      expect(saved.messages.first.text, question.text);
      expect(
        saved.messages.last.materialEvidence.single.toJson(),
        citation.toJson(),
      );
    },
  );

  test(
    'book references stay separate from explicit reading tasks and chat ownership',
    () async {
      final store = await LearningSpaceStore.open();
      final bookId = await addBook();
      final first = await store.createTask('主题一');
      final second = await store.createTask('主题二');
      final base = await store.saveKnowledgeBase(
        taskId: first.id,
        title: '共同参考',
        description: '',
      );
      await store.associateTask(second.id, base);
      await store.associateMaterials(base, [-bookId]);
      expect(
        (await store.tasks()).every((task) => task.bookId == null),
        isTrue,
      );
      expect((await store.materials(taskId: first.id)).single.bookId, bookId);
      expect((await store.materials(taskId: second.id)).single.bookId, bookId);

      expect(await store.setReadingTask(bookId), isTrue);
      expect(await store.setReadingTask(bookId), isFalse);
      final reading = (await store.tasks())
          .where((task) => task.bookId == bookId)
          .single;
      expect([first.id, second.id], isNot(contains(reading.id)));

      final history = AiConversationHistoryService();
      final records = <AiConversationRecord>[];
      for (final taskId in [first.id, second.id, null]) {
        final date = DateTime(2026, 12, 2);
        final chat = AiConversationRecord(
          id: 'companion-${taskId ?? 'direct'}',
          title: '伴读讨论',
          createdAt: date,
          updatedAt: date,
          bookId: bookId,
          learningTaskId: taskId,
          readingCompanion: true,
          companionSourceId: 9,
          messages: [
            AiConversationMessage(
              text: '这段怎么理解？',
              isUser: true,
              createdAt: date,
            ),
          ],
        );
        await history.save(chat);
        records.add(chat);
      }
      final loaded = await AiConversationHistoryService().list(
        bookId: bookId,
        companionMode: true,
      );
      expect(
        loaded.map((chat) => chat.id),
        unorderedEquals(records.map((chat) => chat.id)),
      );
      expect(
        {for (final chat in loaded) chat.id: chat.learningTaskId},
        {for (final chat in records) chat.id: chat.learningTaskId},
      );
      expect(loaded.every((chat) => chat.companionSourceId == 9), isTrue);
      expect(records.last.toJson().containsKey('learning_task_id'), isFalse);
    },
  );

  test(
    'another account cannot access or associate private task and material IDs',
    () async {
      final alice = await LearningSpaceStore.open();
      final book = await addBook();
      final task = await alice.createTask('Alice 的任务');
      final base = await alice.saveKnowledgeBase(
        taskId: task.id,
        title: 'Alice 的库',
        description: '',
      );
      final uri = Uri.parse('https://example.test/private');
      await alice.importMaterial(
        base,
        alice.linkIdentity(uri),
        LearningMaterial(id: 0, kind: 'link', title: '资料', location: '$uri'),
      );
      final material = (await alice.materials(baseId: base)).single;
      expect(await alice.setReadingTask(book), isTrue);

      signIn('bob@example.test');
      await expectLater(alice.tasks(), throwsStateError);
      final bob = await LearningSpaceStore.open();
      expect(await bob.tasks(), isEmpty);
      expect(await bob.knowledgeBases(), isEmpty);
      expect(await bob.materials(taskId: task.id), isEmpty);
      expect(await bob.materials(baseId: base), isEmpty);
      expect(await bob.material(material.id), isNull);
      await expectLater(bob.deleteKnowledgeBase(base), throwsStateError);
      final bobBase = await bob.saveKnowledgeBase(
        title: 'Bob 的库',
        description: '',
      );
      await expectLater(bob.associateTask(task.id, bobBase), throwsStateError);
      await expectLater(
        bob.associateMaterials(bobBase, [material.id]),
        throwsStateError,
      );
      expect(await bob.setReadingTask(book), isTrue);

      signIn('alice@example.test');
      expect((await alice.materials(baseId: base)).single.id, material.id);
      expect(await alice.setReadingTask(book), isFalse);
    },
  );
}
