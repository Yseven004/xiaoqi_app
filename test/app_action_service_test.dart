import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:xiaoqi_app/widgets/conversation_note_action.dart';
import 'package:xiaoqi_app/features/capabilities/data/capability_models.dart';
import 'package:xiaoqi_app/features/study_notes/note_paper.dart';
import 'package:pi_resources/note_templates.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pi_resources/app_actions.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:xiaoqi_app/features/app_actions/app_action_service.dart';
import 'package:xiaoqi_app/features/ai_study_annotation/data/ai_conversation_history.dart';
import 'package:xiaoqi_app/features/capabilities/data/capability_cloud_sync.dart';
import 'package:xiaoqi_app/features/scheduled_tasks/scheduled_tasks.dart';
import 'package:xiaoqi_app/services/book_library_service.dart';
import 'package:xiaoqi_app/models/reader_pagination.dart';

import 'package:xiaoqi_app/services/companion_annotation_store.dart';
import 'package:xiaoqi_app/services/reader_pagination_preferences.dart';
import 'package:xiaoqi_app/services/book_learning_preferences.dart';
import 'package:xiaoqi_app/models/book_library_query.dart';
import 'package:xiaoqi_app/services/database_service.dart';
import 'package:xiaoqi_app/services/learning_space_store.dart';
import 'package:xiaoqi_app/services/note_editor_backend.dart';
import 'package:xiaoqi_app/services/reading_companion_preferences.dart';

import 'support/isolated_device_flow.dart';

const _run = String.fromEnvironment('PI_APP_RUN');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  final store = DatabaseService();
  late BookLibraryService books;
  late Database db;
  late AiConversationHistoryService history;
  late ScheduledTasks schedules;
  late LearningSpaceStore learning;
  late AppActionService device;
  late ConfirmAppAction approval;
  late bool active, enabled;
  final shared = <int>[];
  final busy = <String>{};
  bool? shareResult;
  late List<String> dialogs, pages;
  var serial = 0;
  void account(String email) => FlutterSecureStorage.setMockInitialValues({
    'xiaoqi.auth.method.v1': 'email',
    'xiaoqi.capabilities.device_token.v1': 'fixture-only',
    'xiaoqi.auth.email.v1': email,
  });

  AppActionService bound({int? task, AiConversationMessage? previous}) => AppActionService(
    active: () => active,
    enabled: (_) => enabled,
    conversationId: 'current',
    previousAnswer: previous,
    learningTaskId: task,
    confirm: (title, detail) async {
      dialogs.add('$title $detail');
      return approval(title, detail);
    },
    present: (p, i) async {
      pages.add(p.name);
      return true;
    },
    history: history,
    books: books,
    cloud: CapabilityCloudSync.instance,
    schedules: schedules,
    deleteChat: (item) => history.delete([item.id]),
    isChatBusy: (item) => busy.contains(item.id),
    shareNotePdf: (id, revision) async {
      expect((await store.getNoteById(id))!.updatedAt, revision);
      shared.add(id);
      return shareResult;
    },
  );
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    account('genkit-annotation-fixture@invalid.local');
    db = await databaseFactoryFfiNoIsolate.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(singleInstance: false),
    );
    store.useDatabaseForTesting(db);
    await store.createForTesting(db);
    learning = await LearningSpaceStore.open();
    books = BookLibraryService();
    history = AiConversationHistoryService();
    schedules = ScheduledTasks(
      db: await databaseFactoryFfiNoIsolate.openDatabase(
        inMemoryDatabasePath,
        options: OpenDatabaseOptions(singleInstance: false),
      ),
      automatic: false,
      clock: () => DateTime.utc(2026, 1, 1),
      checkActive: () {},
      request: (_, _) async =>
          throw StateError('No real schedules or external actions in these tests'),
    );
    await schedules.initialize();
    enabled = active = true;
    shared.clear();
    busy.clear();
    shareResult = true;
    dialogs = [];
    pages = [];
    approval = (_, _) async => false;
    device = bound();
  });
  tearDown(() async {
    schedules.dispose();
    await schedules.db.close();
    store.useDatabaseForTesting(null);
    await db.close();
  });

  final exercised = <AppAction>{};
  if (const bool.fromEnvironment('PI_CHECK_ACTION_COVERAGE')) {
    // Only for an unfiltered run of both device suites.
    tearDownAll(() {
      final expected = AppAction.values.where(
        (a) =>
            !(a.area == AppArea.extensions ||
                (a.area == AppArea.preferences &&
                    a != AppAction.settings &&
                    a != AppAction.modelLevel)),
      );
      expect(exercised, unorderedEquals(expected));
    });
  }
  Future<Map<String, dynamic>> run(
    AppAction action, [
    Map args = const {},
    String? ref,
  ]) async {
    final result = await device.execute(
      AppCommand.parse({'area': action.area.name, 'action': action.name, 'args': args}),
      operationId: ref ?? 'fixture/${++serial}',
    );
    exercised.add(action);
    return result;
  }

  Future<int> book(String title) => db.insert('books', {
    'canonical_key': title,
    'title': title,
    'created_at': '2026-12-02',
    'updated_at': '2026-12-02',
  });
  Future<int> material(int bookId) async {
    final root = await Directory.systemTemp.createTemp('pi-book-source-');
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (_) async => root.path);
    addTearDown(() async {
      messenger.setMockMethodCallHandler(channel, null);
      await root.delete(recursive: true);
    });
    final file = await File('${root.path}/private_fixture.pdf').writeAsString('fixture');
    return db.insert('book_sources', {
      'book_id': bookId,
      'content_hash': 'a' * 64,
      'display_name': '练习.pdf',
      'file_path': file.path,
      'format': 'pdf',
      'created_at': '2026-12-02',
      'updated_at': '2026-12-02',
    });
  }

  Future<int> note([String title = '二次函数']) async {
    final scope = await DatabaseService.currentPrivateNoteScope();
    final saved = await ConversationNotesService().run(
      {
        'action': 'create',
        'title': title,
        'operation_id': 'lesson-${++serial}',
        'blocks': [
          {'kind': 'paragraph', 'text': '配方求顶点。求顶点后验算。'},
        ],
      },
      conversationId: 'current',
      expectedAccountScope: scope!,
      explicitRequest: true,
    );
    return saved['note']['id'] as int;
  }

  Future<void> retitle(int id, String title) async {
    final session = await NoteEditorSession.openEditor(noteId: id);
    await session.saveDraft(
      editSeq: 1,
      title: title,
      delta: session.delta,
      paperJson: session.note.paperJson,
    );
  }

  test('摘录来自设备上的当前回答，原样保存且跨任务、停用、歧义时拒绝', () async {
    final id = await note();
    final task = await learning.createTask('物理');
    const quote = '光　沿直线传播，  不能省去条件。';
    final last = AiConversationMessage(
      text: '前句\n$quote\n末句。末句。',
      isUser: false,
      id: 'prior',
      createdAt: DateTime.now(),
    );
    Future<Map> capture(String text) => run(AppAction.captureQuote, {'quote': text, 'id': id});
    expect((await capture(quote))['ok'], false);
    device = bound(previous: last, task: task.id);
    expect((await capture(quote))['ok'], false);
    device = bound(previous: last);
    enabled = false;
    expect((await capture(quote))['ok'], false);
    enabled = true;
    expect((await capture('末句'))['ok'], false);
    expect((await capture('光沿直线传播'))['ok'], false);
    expect((await run(AppAction.excerptDefault))['note'], isNull);
    expect((await capture(quote))['ok'], true);
    expect((await run(AppAction.excerptDefault))['note']['id'], id);
    expect((await run(AppAction.captureQuote, {'quote': quote}))['alreadyCaptured'], true);
    final source = (await store.queryChatNoteSources(id)).single;
    expect(source.sourceText, quote);
    expect(source.messageId, 'prior');
    expect((await store.getNoteById(id))!.content.split(quote), hasLength(2));
    device = bound(task: task.id);
    expect((await run(AppAction.excerptDefault))['note'], isNull);
    expect(dialogs, isEmpty);
  });
  test('资料库视图、封面、横幅使用同一个偏好和存储层', () async {
    await BookLearningPreferences().saveViewMode(BookLibraryViewMode.learningList);
    expect((await run(AppAction.libraryView))['mode'], 'learningList');
    expect((await run(AppAction.setLibraryView, {'mode': 'grid'}))['ok'], true);
    expect((await BookLearningPreferences().load()).viewMode, BookLibraryViewMode.grid);
    final id = await learning.saveKnowledgeBase(title: '摄影', description: '练习资料');
    expect((await run(AppAction.baseArt, {'id': id}))['style'], '雪山');
    expect((await run(AppAction.changeBaseArt, {'id': id, 'style': '蕨叶'}))['ok'], true);
    expect((await run(AppAction.frameBanner, {'id': id, 'zoom': 1.5, 'x': .2}))['ok'], true);
    final base = (await learning.knowledgeBases()).single;
    expect(base.description, '练习资料');
    expect(base.art.index, 3);
    expect(base.art.banner.values, [.2, 0.0, 1.5]);
    expect(dialogs, isEmpty);
    await learning.saveKnowledgeBase(
      id: id,
      title: '摄影',
      description: '练习资料',
      coverPath: 'local.png',
    );
    expect(
      (await run(AppAction.changeBaseArt, {'id': id, 'style': '雕塑'}))['status'],
      'cancelled',
    );
    expect((await learning.knowledgeBases()).single.coverPath, 'local.png');
    expect(dialogs, hasLength(1));
  });
  test('选中原文只能评论一次。拒绝歧义、版本冲突和在确认时改变的对象', () async {
    final id = await note();
    final args = {
      'id': id,
      'revision': (await store.getNoteById(id))!.updatedAt,
      'quote': '配方求顶点',
      'body': '检查 a 的符号',
    };
    expect((await run(AppAction.commentNote, {...args, 'quote': '顶点'}))['ok'], false);
    expect((await run(AppAction.commentNote, {...args, 'revision': 'obsolete'}))['ok'], false);
    final result = await run(AppAction.commentNote, args, 'same-request');
    expect(result['ok'], isTrue, reason: '$result');
    expect((await run(AppAction.commentNote, args, 'same-request'))['replayed'], true);
    expect(dialogs, isEmpty);
    final read = (await run(AppAction.noteComments, {'id': id}))['items'].single;
    expect(read['quote'], '配方求顶点');
    expect(read['commentId'], result['commentId']);
    final update = {'id': id, 'commentId': read['commentId'], 'revision': read['revision']};
    expect((await run(AppAction.deleteNoteComment, update))['status'], 'cancelled');
    approval = (_, _) async {
      await store.updateComment(id, read['commentId'], '手动更新');
      return true;
    };
    expect((await run(AppAction.editNoteComment, {...update, 'body': '不应写入'}))['ok'], false);
    final fresh = (await store.listComments(id)).single;
    expect(fresh['body'], '手动更新');
    update['revision'] = fresh['updated_at'];
    approval = (_, _) async => true;
    expect((await run(AppAction.editNoteComment, {...update, 'body': '补充定义'}))['ok'], true);
    final edited = (await store.listComments(id)).single;
    expect(edited['body'], '补充定义');
    expect(
      (await run(AppAction.deleteNoteComment, {
        ...update,
        'revision': edited['updated_at'],
      }))['ok'],
      true,
    );
    expect(await store.listComments(id), isEmpty);
    expect((await store.getNoteById(id))!.content, contains('配方求顶点。求顶点后验算。'));
  });
  test('PDF 分享逐次确认、检查版本、未发送不报送达，已完成回执不会再打开分享页', () async {
    final id = await note();
    final args = {'id': id};
    expect((await run(AppAction.shareNotePdf, args))['status'], 'cancelled');
    approval = (_, _) async {
      await retitle(id, '已改名');
      return true;
    };
    expect((await run(AppAction.shareNotePdf, args))['status'], 'stale');
    expect(shared, isEmpty);
    approval = (_, _) async => true;
    shareResult = null;
    expect((await run(AppAction.shareNotePdf, args))['status'], 'cancelled');
    shareResult = false;
    expect((await run(AppAction.shareNotePdf, args))['ok'], false);
    shareResult = true;
    final done = await run(AppAction.shareNotePdf, args, 'once');
    expect(done['status'], 'opened');
    expect(done['message'], contains('无法确认'));
    expect((await run(AppAction.shareNotePdf, args, 'once'))['replayed'], true);
    expect(shared, [id, id, id]);
    expect(dialogs, hasLength(5));
  });
  test('笔记关联、历史预览、回收及彻底删除，共享现有存储并禁止操作已删除正文', () async {
    final a = await note(), b = await note('解析几何');
    final target = {'id': a};
    await run(AppAction.relateNotes, {...target, 'otherId': b, 'enabled': true});
    expect((await run(AppAction.noteRelations, target))['items'].single['id'], b);
    expect((await run(AppAction.noteRelations, {'id': b}))['items'].single['direction'], 'in');
    expect((await run(AppAction.noteAttachments, target))['items'], isEmpty);
    await retitle(a, '练习题');
    final version = (await run(AppAction.noteVersions, target))['items'].first['versionId'];
    final old = await run(AppAction.readNoteVersion, {...target, 'versionId': version});
    expect(old['title'], '二次函数');
    expect(old['text'], contains('配方求顶点'));
    expect((await store.getNoteById(a))!.title, '练习题');
    final chosen = {...target, 'versionId': version};
    expect((await run(AppAction.restoreNoteVersion, chosen))['status'], 'cancelled');
    expect((await store.getNoteById(a))!.title, '练习题');
    approval = (_, _) async => true;
    expect((await run(AppAction.restoreNoteVersion, chosen))['ok'], true);
    final recovered = (await store.getNoteById(a))!;
    expect(recovered.title, '二次函数');
    expect((await run(AppAction.pinNote, {...target, 'enabled': true}))['ok'], true);
    final entries =
        (await run(AppAction.listNotes, {'id': recovered.notebookId}))['items'] as List;
    expect(entries.singleWhere((r) => r['id'] == a)['pinned'], true);
    expect((await run(AppAction.purgeNote, target))['ok'], false);
    approval = (_, _) async => true;
    expect((await run(AppAction.trashNote, target))['ok'], true);
    expect((await run(AppAction.noteComments, target))['ok'], false);
    expect((await run(AppAction.shareNotePdf, target))['ok'], false);
    expect(shared, isEmpty);
    expect((await run(AppAction.restoreNote, target))['ok'], true);
    expect((await run(AppAction.trashNote, target))['ok'], true);
    approval = (_, _) async => false;
    expect((await run(AppAction.purgeNote, target))['status'], 'cancelled');
    expect(await store.queryDeletedNotes(), hasLength(1));
    expect((await run(AppAction.trashedNotes))['items'].single['id'], a);
    approval = (_, _) async => true;
    expect((await run(AppAction.purgeNote, target))['ok'], true);
    expect(await store.queryDeletedNotes(), isEmpty);
    expect(await store.getNoteById(b), isNotNull);
  });
  test('π 查报告保留未读状态，用户亲自打开才标已读', () async {
    await schedules.db.insert('reports', {
      'task': 'fixture',
      'due': 17,
      'title': '学习',
      'content': '# 复习\n今天的内容',
      'success': 1,
    });
    final reply = await run(AppAction.readReport, {'key': 'fixture', 'due': 17});
    expect(reply['text'], '今天的内容');
    expect((await schedules.db.query('reports')).single['announced'], 0);
    final report = (await schedules.history()).single;
    expect(report.read, isFalse);
    await schedules.read(report);
    expect((await schedules.history()).single.read, isTrue);
    expect((await run(AppAction.reports))['items'], hasLength(1));
    const target = {'key': 'fixture', 'due': 17};
    expect((await run(AppAction.deleteReport, target))['status'], 'cancelled');
    expect(await schedules.history(), hasLength(1));
    approval = (_, _) async {
      await schedules.db.update('reports', {'content': '# 复习\n今天的内容又有修改'});
      return true;
    };
    expect((await run(AppAction.deleteReport, target))['status'], 'stale');
    expect(await schedules.history(), hasLength(1));
    approval = (_, _) async => true;
    expect((await run(AppAction.deleteReport, target))['ok'], true);
    expect(await schedules.history(), isEmpty);
  });
  test('手动建任务，π 置顶和关联分类，可回到页面继续编辑', () async {
    final created = await learning.createTask('期末物理');
    expect((await run(AppAction.listTasks, {'query': '物理'}))['items'], hasLength(1));
    expect((await run(AppAction.pinTask, {'id': created.id, 'enabled': true}))['ok'], true);
    final group = await run(AppAction.createBaseCategory, {'title': '科学'});
    final saved = await run(AppAction.createBase, {
      'title': '实验笔记',
      'taskId': created.id,
      'categoryId': group['id'],
    });
    final item = (await learning.tasks()).single;
    expect(item.isPinned, true);
    expect(item.knowledgeBaseId, saved['id']);
    expect((await learning.knowledgeBases()).single.categoryId, group['id']);
    await learning.saveKnowledgeBase(id: saved['id'], title: '物理实验', description: '手动调整');
    expect((await run(AppAction.listBases))['items'].single['title'], '物理实验');
    expect(dialogs, isEmpty);
  });
  test('资料按授权范围关联，越界不会部分写入，撤关联保留原资料', () async {
    final from = await learning.saveKnowledgeBase(title: '源资料', description: '');
    await learning.importMaterial(
      from,
      'fixture',
      const LearningMaterial(
        id: 0,
        kind: 'link',
        title: '光的反射',
        location: 'https://example.test/reflection',
        readableText: '不应在列表中返回的原文',
      ),
    );
    final id = (await run(AppAction.createTask, {'title': '实验课'}))['id'];
    final dest = (await run(AppAction.createBase, {'title': '预习'}))['id'];
    final c = (await run(AppAction.createBaseCategory, {'title': '理科'}))['id'];
    await run(AppAction.renameBaseCategory, {'id': c, 'title': '自然科学'});
    expect((await run(AppAction.baseCategories))['items'].single['title'], '自然科学');
    expect(
      (await run(AppAction.editBase, {'id': dest, 'categoryId': c, 'title': '预习资料'}))['ok'],
      true,
    );
    expect((await run(AppAction.linkTask, {'id': id, 'baseId': dest}))['ok'], true);
    final row = (await run(AppAction.materials, {'baseId': from}))['items'].single;
    expect(row['title'], '光的反射');
    expect(row.keys, unorderedEquals(['id', 'kind', 'title', 'available']));
    final m = row['id'];
    expect(
      (await run(AppAction.linkMaterials, {
        'baseId': dest,
        'ids': [m, 9001],
      }))['ok'],
      false,
    );
    expect(await learning.materials(baseId: dest), isEmpty);
    expect(
      (await run(AppAction.linkMaterials, {
        'baseId': dest,
        'ids': [m],
      }))['ok'],
      true,
    );
    expect((await run(AppAction.materials, {'taskId': id}))['items'].single['id'], m);
    expect((await run(AppAction.linkTask, {'id': id, 'baseId': from}))['status'], 'cancelled');
    expect((await learning.tasks()).single.knowledgeBaseId, dest);
    approval = (_, _) async => true;
    expect((await run(AppAction.deleteBaseCategory, {'id': c}))['ok'], true);
    expect(
      (await learning.knowledgeBases()).firstWhere((e) => e.id == dest).categoryId,
      isNull,
    );
    expect((await run(AppAction.unlinkMaterial, {'baseId': dest, 'id': m}))['ok'], true);
    expect(await learning.materials(baseId: dest), isEmpty);
    expect((await learning.materials(baseId: from)).single.id, m);
    expect((await run(AppAction.deleteBase, {'id': dest}))['ok'], true);
    expect((await learning.tasks()).single.knowledgeBaseId, isNull);
  });
  test('重放只返回原回执，错配编号拒绝，账号间不复用回执', () async {
    const fields = {'title': '阅读'};
    final x = await run(AppAction.createTask, fields, 'a/1');
    expect(x['ok'], true);
    expect((await run(AppAction.createTask, fields, 'a/1'))['replayed'], true);
    expect((await run(AppAction.createTask, {'title': '改写'}, 'a/1'))['status'], 'stale');
    expect(await learning.tasks(), hasLength(1));
    account('another@test.invalid');
    expect((await run(AppAction.listTasks))['items'], isEmpty);
    final other = await run(AppAction.createTask, fields, 'a/1');
    expect(other['id'], isNot(x['id']));
    expect((await run(AppAction.removeTask, {'id': x['id']}))['ok'], false);
    expect(dialogs, isEmpty);
  });
  test('危险操作并发送达、拒绝、确认时切账号或权限失效都不写入', () async {
    final base = await learning.saveKnowledgeBase(title: '语文', description: '课文');
    final gate = Completer<bool>(), shown = Completer<void>();
    approval = (_, _) async {
      shown.complete();
      return gate.future;
    };
    final request = run(AppAction.deleteBase, {'id': base}, 'b/1');
    await shown.future;
    expect((await run(AppAction.deleteBase, {'id': base}, 'b/1'))['status'], 'unknown');
    gate.complete(false);
    expect((await request)['status'], 'cancelled');
    expect((await run(AppAction.deleteBase, {'id': base}, 'b/1'))['status'], 'cancelled');
    expect(dialogs, hasLength(1));
    approval = (_, _) async {
      active = false;
      return true;
    };
    expect((await run(AppAction.deleteBase, {'id': base}))['ok'], false);
    active = true;
    approval = (_, _) async {
      await learning.saveKnowledgeBase(id: base, title: '已变化', description: '课文');
      return true;
    };
    expect((await run(AppAction.deleteBase, {'id': base}))['status'], 'stale');
    expect(await learning.knowledgeBases(), hasLength(1));
    approval = (_, _) async => true;
    final done = await run(AppAction.deleteBase, {'id': base}, 'b/4');
    expect(done['ok'], true);
    expect((await run(AppAction.deleteBase, {'id': base}, 'b/4'))['replayed'], true);
    expect(await learning.knowledgeBases(), isEmpty);
  });
  test('书架和阅读页使用相同的实际设置、书籍和分类，越界整批拒绝', () async {
    final id = await book('天工开物');
    final category = await run(AppAction.createBookCategory, {'title': '科技史'});
    expect(
      (await run(AppAction.categorizeBook, {
        'id': id,
        'enabled': true,
        'categoryId': category['id'],
      }))['ok'],
      true,
    );
    await run(AppAction.pinBook, {'id': id, 'enabled': true});
    final stored = (await books.getBookLibraryItem(id))!;
    expect(stored.isPinned, true);
    expect(stored.categories.map((e) => e.name), contains('科技史'));
    expect(dialogs, isEmpty);
    expect((await run(AppAction.deleteBook, {'id': id}))['status'], 'cancelled');
    expect(await books.getBook(id), isNotNull);
    await run(AppAction.changeReader, {
      'font': 1.2,
      'line': 1.15,
      'margin': 0.04,
      'ebookTurn': 'paper',
    });
    expect(ReaderDisplay.read(await SharedPreferences.getInstance())['font'], 1.2);
    expect(
      (await run(AppAction.changeReader, {'line': 2.0, 'font': 0.8}))['status'],
      'invalid',
    );
    final read = await run(AppAction.readerSettings);
    expect(read['font'], 1.2);
    expect(read['line'], 1.15);
    expect(read['ebookTurn'], 'paper');
    enabled = false;
    expect((await run(AppAction.changeReader, {'font': 1.0}))['ok'], false);
    expect((await run(AppAction.openPage, {'page': 'drawing'}))['ok'], false);
    expect(pages, isEmpty);
  });
  test('阅读位置与手动记录一致，换书源或失效不外泄。只为新开连续翻译确认', () async {
    final id = await book('古典文学'), other = await book('现当代文学');
    final source = await material(id);
    const positions = ReaderPaginationPreferences();
    final target = {'bookId': id, 'sourceId': source};
    final prefs = await SharedPreferences.getInstance();
    final choice = ReaderTranslation(id, source);
    expect((await run(AppAction.readingPosition, target))['located'], false);
    await positions.saveAnchor(
      bookId: id,
      anchor: PdfReaderAnchor(
        sourceId: source.toString(),
        pageNumber: 8,
        blockId: 'private_fixture',
      ),
      recordRecent: true,
    );
    expect((await run(AppAction.recentReading))['items'].single['sourceId'], source);
    final location = await run(AppAction.readingPosition, target);
    expect(location['pageNumber'], 8);
    expect(location['translation'], false);
    expect(jsonEncode(location), isNot(contains('private_fixture')));
    expect((await run(AppAction.readingPosition, {...target, 'bookId': other}))['ok'], false);
    final on = {...target, 'enabled': true};
    expect((await run(AppAction.translateReading, on))['status'], 'cancelled');
    expect(dialogs.single, contains(ReaderTranslation.disclosure));
    expect(choice.enabled(prefs), false);
    approval = (_, _) async => true;
    expect((await run(AppAction.translateReading, on))['translation'], true);
    expect(choice.enabled(prefs), true);
    expect(
      (await run(AppAction.translateReading, {...target, 'enabled': false}))['translation'],
      false,
    );
    expect(dialogs, hasLength(2));
    expect(choice.enabled(prefs), false);
    await db.delete('book_sources', where: 'id=?', whereArgs: [source]);
    expect((await run(AppAction.recentReading))['items'], isEmpty);
    expect((await run(AppAction.translateReading, on))['ok'], false);
  });

  testWidgets('亮度按阅读页范围保存，支持恢复跟随系统', (t) async {
    expect(ReaderDisplay.supportsBrightness, true);
    expect((await run(AppAction.changeReader, {'brightness': .25}))['ok'], true);
    expect((await run(AppAction.readerSettings))['brightness'], .25);
    expect(
      () => AppCommand.parse({
        'area': 'reading',
        'action': 'changeReader',
        'args': {'brightness': 0},
      }),
      throwsFormatException,
    );
    expect((await run(AppAction.changeReader, {'brightness': 'system'}))['ok'], true);
    expect((await run(AppAction.readerSettings))['brightness'], 'system');
  });

  test('书籍分类、资料复用、移动及移除只影响本人选择的关联', () async {
    final id = await book('讲义'), copy = await book('复习'), moved = await book('归纳');
    final source = await material(id);
    final target = {'id': id};
    final selected = {'bookId': id, 'id': source};
    final category = (await run(AppAction.createBookCategory, {'title': '课程'}))['id'];
    expect(
      (await run(AppAction.renameBookCategory, {'id': category, 'title': '必修'}))['ok'],
      true,
    );
    expect(
      (await run(AppAction.bookCategories, {'query': '必修'}))['items'].single['id'],
      category,
    );
    expect((await run(AppAction.listBooks, {'query': '讲义'}))['items'].single['id'], id);
    expect((await run(AppAction.renameSource, {...selected, 'title': '例题.pdf'}))['ok'], true);
    expect((await run(AppAction.primarySource, selected))['ok'], true);
    final row = (await run(AppAction.sources, target))['items'].single;
    expect(row['title'], '例题.pdf');
    expect(row['primary'], true);
    expect(jsonEncode(row), isNot(contains('private_fixture')));
    expect(
      (await run(AppAction.moveSource, {...selected, 'targetId': moved}))['status'],
      'cancelled',
    );
    expect((await books.listSourcesForBook(moved)), isEmpty);
    approval = (_, _) async => true;
    expect((await run(AppAction.readingSpace, {...target, 'enabled': true}))['ok'], true);
    expect((await run(AppAction.startReadingTask, target))['taskId'], isNotNull);
    expect(
      (await run(AppAction.bookDescription, {...target, 'description': '解题思路'}))['ok'],
      true,
    );
    expect((await books.getBook(id))!.description, '解题思路');
    expect((await run(AppAction.reuseSource, {...selected, 'targetId': copy}))['ok'], true);
    final other = (await books.listSourcesForBook(copy)).single;
    expect(other.contentHash, (await books.listSourcesForBook(id)).single.contentHash);
    expect((await run(AppAction.moveSource, {...selected, 'targetId': moved}))['ok'], true);
    expect(await books.listSourcesForBook(id), isEmpty);
    expect((await books.listSourcesForBook(moved)).single.id, source);
    expect((await run(AppAction.unlinkSource, selected))['ok'], false);
    expect((await run(AppAction.unlinkSource, {'bookId': copy, 'id': other.id}))['ok'], true);
    expect(await books.listSourcesForBook(copy), isEmpty);
    expect(await books.listSourcesForBook(moved), hasLength(1));
    expect((await run(AppAction.deleteBookCategory, {'id': category}))['ok'], true);
    expect((await run(AppAction.bookCategories, {'query': '必修'}))['items'], isEmpty);
  });
  test('伴读批注沿用选段与版本校验。取消、跨书及过期修改不生效', () async {
    final id = await book('物理课本');
    final source = await material(id);
    const annotations = CompanionAnnotationStore();
    final scope = await annotations.accountScope();
    final before = await annotations.save(
      scope: scope,
      selection: CompanionAnnotationSelection(
        bookId: id,
        sourceId: source,
        sourceVersion: 'a' * 64,
        quote: '反射定律',
        locator: '第 2 页',
        anchor: PdfReaderAnchor(sourceId: source.toString(), pageNumber: 2),
        startOffset: 1,
        endOffset: 5,
      ),
      text: '入射角',
      images: const [],
      audio: const [],
    );
    final target = {'bookId': id, 'key': before.id};
    expect(
      (await run(AppAction.annotations, {
        'bookId': id,
        'query': '入射角',
      }))['items'].single['key'],
      before.id,
    );
    final read = await run(AppAction.readAnnotation, target);
    expect(read['quote'], '反射定律');
    final change = {...target, 'body': '反射角等于入射角', 'revision': read['revision']};
    expect((await run(AppAction.editAnnotation, change))['status'], 'cancelled');
    expect((await annotations.list(scope, id)).single.text, '入射角');
    approval = (_, _) async => true;
    final other = await book('化学');
    expect((await run(AppAction.editAnnotation, {...change, 'bookId': other}))['ok'], false);
    expect((await run(AppAction.editAnnotation, change))['ok'], true);
    expect((await run(AppAction.editAnnotation, change))['ok'], false);
    final revised = (await annotations.list(scope, id)).single;
    expect(revised.selection.quote, before.selection.quote);
    expect(revised.text, change['body']);
    expect((await run(AppAction.removeAnnotation, target))['ok'], true);
    expect(await annotations.list(scope, id), isEmpty);
    expect((await run(AppAction.companion, {'enabled': false}))['ok'], true);
    expect((await run(AppAction.readerSettings))['companion'], false);
  });
  test('任务笔记本、回收站与恢复共用业务服务，确认后工具停用不会删除', () async {
    final task = await learning.createTask('数学');
    final book = await run(AppAction.newNotebook, {'taskId': task.id, 'title': '练习题'});
    final id = book['id'] as int;
    expect((await store.getNotebookById(id))!.taskId, task.id);
    await run(AppAction.renameNotebook, {'id': id, 'title': '代数复习'});
    await run(AppAction.pinNotebook, {'id': id, 'enabled': true});
    expect((await store.getNotebookById(id))!.isPinned, true);
    expect(dialogs, isEmpty);
    approval = (_, _) async {
      enabled = false;
      return true;
    };
    expect((await run(AppAction.trashNotebook, {'id': id}))['ok'], false);
    expect(await store.getNotebookById(id), isNotNull);
    enabled = true;
    approval = (_, _) async => true;
    expect((await run(AppAction.trashNotebook, {'id': id}))['ok'], true);
    expect(
      (await run(AppAction.listNotebooks, {'state': 'trash'}))['items'].single['title'],
      '代数复习',
    );
    await run(AppAction.restoreNotebook, {'id': id});
    expect((await store.getNotebookById(id))!.isActive, true);
    final target = {'id': id};
    expect((await run(AppAction.homeNotebook, {...target, 'enabled': true}))['ok'], true);
    expect((await store.getNotebookById(id))!.showsOnHome, true);
    expect((await run(AppAction.archiveNotebook, {...target, 'enabled': true}))['ok'], true);
    expect(
      (await run(AppAction.listNotebooks, {'state': 'archived'}))['items'].single['id'],
      id,
    );
    expect((await run(AppAction.pinNotebook, {...target, 'enabled': true}))['ok'], false);
    expect((await run(AppAction.archiveNotebook, {...target, 'enabled': false}))['ok'], true);
    expect((await run(AppAction.purgeNotebook, target))['ok'], false);
    await run(AppAction.trashNotebook, target);
    approval = (_, _) async => false;
    expect((await run(AppAction.purgeNotebook, target))['status'], 'cancelled');
    expect((await run(AppAction.listNotebooks, {'state': 'trash'}))['items'], hasLength(1));
    approval = (_, _) async => true;
    expect((await run(AppAction.purgeNotebook, target))['ok'], true);
    expect((await run(AppAction.listNotebooks, {'state': 'trash'}))['items'], isEmpty);
  });
  test('每个页面均通过现有页面回调打开一次，禁用的入口无法打开', () async {
    for (final page in AppPage.values) {
      final args = {
        'page': page.name,
        if (const {AppPage.reading, AppPage.knowledge, AppPage.editNote}.contains(page))
          'id': 1,
      };
      final ref = 'page/${page.name}';
      expect((await run(AppAction.openPage, args, ref))['status'], 'opened');
      expect((await run(AppAction.openPage, args, ref))['replayed'], true);
    }
    expect(pages, AppPage.values.map((e) => e.name).toList());
    pages.clear();
    enabled = false;
    for (final page in AppPage.values.where((p) => p.owners.isNotEmpty)) {
      final args = {
        'page': page.name,
        if (const {AppPage.reading, AppPage.editNote}.contains(page)) 'id': 1,
      };
      expect((await run(AppAction.openPage, args))['ok'], false);
    }
    expect(pages, isEmpty);
  });
  test('对话标题、置顶、禁止删当前对话，保护凭据，系统分享仅打开页面', () async {
    final record = AiConversationRecord.empty().copyWith(title: '测试');
    await history.saveTransactional(record);
    await run(AppAction.renameChat, {'key': record.id, 'title': '历史课'});
    await run(AppAction.pinChat, {'key': record.id, 'enabled': true});
    expect((await history.get(record.id))!.title, '历史课');
    expect((await history.get(record.id))!.isPinned, true);
    expect((await run(AppAction.deleteChat, {'key': 'current'}))['ok'], false);
    busy.add(record.id);
    expect((await run(AppAction.deleteChat, {'key': record.id}))['ok'], false);
    expect(await history.get(record.id), isNotNull);
    expect(dialogs, isEmpty);
    expect((await run(AppAction.openPage, {'page': 'share'}))['status'], 'opened');
    expect(pages, ['share']);
    busy.clear();
    final b = await book('史记');
    final ref = {'key': record.id, 'bookId': b};
    expect((await run(AppAction.linkChatBook, {...ref, 'enabled': true}))['ok'], true);
    expect((await run(AppAction.listChats))['items'].single['bookId'], b);
    approval = (_, _) async => true;
    expect((await run(AppAction.linkChatBook, {...ref, 'enabled': false}))['ok'], true);
    expect((await history.get(record.id))!.bookId, isNull);
    expect((await run(AppAction.settings)).keys, isNot(contains('token')));
    await run(AppAction.modelLevel, {'level': 'max'});
    expect((await run(AppAction.settings))['level'], 'max');
  });
  test('计划仅验证隔离数据库，未授权不创建，模拟时钟不触发调度', () async {
    const args = {
      'time': '18:30',
      'repeat': 'weekly',
      'weekday': 5,
      'instruction': '复习本周英语单词',
    };
    expect((await run(AppAction.createPlan, args))['status'], 'cancelled');
    expect(schedules.tasks, isEmpty);
    approval = (_, _) async => true;
    final created = await run(AppAction.createPlan, args);
    expect(created['ok'], true);
    expect(schedules.tasks.single.rule.label, '每周五 18:30');
    final key = created['key'];
    expect((await run(AppAction.editPlan, {'key': key, 'time': '26:00'}))['ok'], false);
    await run(AppAction.editPlan, {'key': key, 'time': '19:00'});
    expect(schedules.tasks.single.rule.label, '每周五 19:00');
    expect((await run(AppAction.listPlans))['items'], hasLength(1));
    expect((await run(AppAction.enablePlan, {'key': key, 'enabled': false}))['ok'], true);
    expect(schedules.tasks.single.enabled, false);
    approval = (_, _) async => false;
    expect(
      (await run(AppAction.enablePlan, {'key': key, 'enabled': true}))['status'],
      'cancelled',
    );
    expect(schedules.tasks.single.enabled, false);
    approval = (_, _) async => true;
    await run(AppAction.cancelPlan, {'key': key});
    expect(schedules.tasks.where((t) => !t.cancelled), isEmpty);
  });

  if (_run.isNotEmpty) {
    testWidgets('真实 Agent 新建笔记、取消分享、手动改名后继续排版', (tester) async {
      expect(RegExp(r'^[a-zA-Z0-9_-]+$').hasMatch(_run), true);
      await tester.pumpWidget(const MaterialApp(home: Scaffold(body: SizedBox())));
      final context = tester.element(find.byType(Scaffold));
      final dir = Directory('build/super_notes_lab/$_run/notes');
      if (dir.existsSync()) fail('Use a fresh directory');
      dir.createSync(recursive: true);
      final complete = await tester.runAsync(() async {
        final flow = IsolatedDeviceFlow();
        int? noteId;
        Future<List<String>> verify(String label, String text, Set<String> allowed) async {
          void record(String key, Object obj) => File(
            '${dir.path}/$label-$key.json',
          ).writeAsStringSync(const JsonEncoder.withIndent('  ').convert(obj), flush: true);
          Map input = {
            'message': text,
            'device_fixture': true,
            'reasoning_level': 'low',
            ...capabilityRequestFields(superNotesSelection(null)),
          };
          record('request', input);
          final seen = <String>[];
          for (int i = 0; i < 10; i++) {
            final result = await flow.call(input);
            record('$i', result);
            final parts = result['device_requests'];
            if (parts is! List || parts.isEmpty) {
              expect(result['task_status'], 'completed');
              return seen;
            }
            final replies = <String, dynamic>{};
            for (final p in parts) {
              final data = p['input'] as Map;
              final operation = data['operation'] as Map;
              final action = operation['action'] as String;
              final ref = '${result["task_id"]}/${p["ref"]}';
              expect(allowed, contains(action));
              seen.add(action);
              if (p['name'] == appActionTool) {
                expect(data['type'], appActionInterrupt);
                expect(data['version'], appActionsVersion);
                final c = AppCommand.parse(operation);
                if (c.action.effect == AppEffect.read) {
                  final receipt = await device.execute(c, operationId: ref);
                  expect(receipt['ok'], true, reason: receipt.toString());
                  replies[p['ref']] = receipt;
                  continue;
                }
                expect(c.action, AppAction.shareNotePdf);
                expect(noteId, isNotNull);
                expect(operation['args']['id'], noteId);
                final receipt = await device.execute(c, operationId: ref);
                expect(receipt['status'], 'cancelled');
                expect(receipt['started'], false);
                expect(receipt['stage'], 'confirmation');
                expect(receipt['message'], contains('未打开系统分享页'));
                expect((await device.execute(c, operationId: ref))['status'], 'cancelled');
                replies[p['ref']] = receipt;
              } else {
                expect(p['name'], 'manage_notes');
                expect(data['type'], 'note_device_operation');
                expect(requestsNoteEdit(text), true);
                if (!context.mounted) fail('lost test device');
                final receipt = await runConversationNoteAction(
                  context: context,
                  interrupt: data,
                  cloud: CapabilityCloudSync.instance,
                  authorization: 'fixture-only',
                  conversationId: result['workflow_id'],
                  operationId: ref,
                  learningTaskId: null,
                  userText: text,
                  isCurrent: () => active,
                  chatAttachments: const [],
                ).timeout(const Duration(seconds: 12));
                if (action == 'create' || action == 'format') {
                  expect(receipt['status'], 'saved', reason: '$receipt');
                  noteId ??= receipt['note']['id'] as int;
                  expect(receipt['note']['id'], noteId);
                }
                replies[p['ref']] = receipt;
              }
            }
            record('$i-receipts', replies);
            input = {...result['resume_input'] as Map, 'device_replies': replies};
          }
          fail('Agent did not finish');
        }

        final first = await verify(
          'save',
          '新建一篇题为「电路初探」的笔记，写入“串联电路各处电流相等。”，保存后请把这篇笔记分享成 PDF。',
          {'notebooks', 'search', 'create', 'read', 'shareNotePdf'},
        );
        expect(first.where((s) => s == 'create' || s == 'shareNotePdf'), [
          'create',
          'shareNotePdf',
        ]);
        expect(dialogs, hasLength(1));
        expect(dialogs.single, contains('PDF'));
        expect(shared, isEmpty);
        expect((await db.query('notes')), hasLength(1));
        final before = await NoteEditorSession.openEditor(noteId: noteId!);
        expect(before.note.title, '电路初探');
        expect(before.note.content, contains('串联电路各处电流相等'));
        await retitle(noteId!, '电学实验小结');
        final second = await verify('edit', '把《电学实验小结》这篇笔记的标题改成蓝色，再把正文的“电流相等”标黄，不改原文。', {
          'notebooks',
          'search',
          'read',
          'format',
        });
        expect(second, containsAllInOrder(['read', 'format']));
        final after = await NoteEditorSession.openEditor(noteId: noteId!);
        expect(after.note.title, '电学实验小结');
        expect(after.note.content, before.note.content);
        expect(NotePaper.decode(after.note.paperJson).titleColor, notePalette['blue']);
        expect(
          after.delta.any(
            (op) => op['insert'] == '电流相等' && op['attributes']?['background'] != null,
          ),
          true,
        );
        expect(dialogs, hasLength(1));
        expect(shared, isEmpty);
        expect((await db.query('notes')), hasLength(1));

        // A user has already annotated several chapters. The model may inspect
        // the authorized excerpts, but must not copy the adjacent chapter.
        final bookId = await book('植物观察手册');
        final sourceId = await material(bookId);
        const annotations = CompanionAnnotationStore();
        final owner = await annotations.accountScope();
        Future<void> add(int page, String chapter, String original, String comment) async {
          await annotations.save(
            scope: owner,
            selection: CompanionAnnotationSelection(
              bookId: bookId,
              sourceId: sourceId,
              sourceVersion: 'a' * 64,
              quote: original,
              locator: '$chapter 第 $page 页',
              anchor: PdfReaderAnchor(sourceId: sourceId.toString(), pageNumber: page),
              startOffset: 0,
              endOffset: original.length,
            ),
            text: comment,
            images: const [],
            audio: const [],
          );
        }

        await add(5, '第二章', '叶脉分布规律', '观察叶序');
        await add(21, '第三章', '花药产生花粉', '雄蕊的花药负责产生花粉');
        await add(24, '第三章', '柱头接收花粉', '雌蕊的柱头接收花粉');
        final target = await run(AppAction.newNotebook, {'title': '生物复习'});
        noteId = null;
        final actions = await verify(
          'collect',
          '请在书架里找《植物观察手册》，只把第三章的两条批注整理成一篇题为《花的观察》的图文笔记，做一张对照表，存进我已有的「生物复习」笔记本。',
          {
            'listBooks',
            'annotations',
            'readAnnotation',
            'listNotebooks',
            'notebooks',
            'search',
            'create',
            'read',
            'sources',
            'listNotes',
          },
        );
        expect(actions, containsAllInOrder(['annotations', 'create']));
        expect(actions.where((a) => a == 'create'), hasLength(1));
        final collected = await NoteEditorSession.openEditor(noteId: noteId!);
        expect(collected.note.notebookId, target['id']);
        expect(collected.note.content, contains('花药'));
        expect(collected.note.content, contains('柱头'));
        expect(collected.note.content, isNot(contains('叶序')));
        NoteEditorTable tableOf(NoteEditorSession session) {
          final cell = session.delta
              .where((o) => o['insert'] is Map)
              .map((o) => noteEmbed(o['insert'] as Map))
              .firstWhere((e) => e.key == 'pi_note_table');
          return NoteEditorTable.decode(cell.value);
        }

        final table = tableOf(collected);
        expect(table.rows.length, greaterThanOrEqualTo(3));
        final format = await verify(
          'cell',
          '请在「生物复习」笔记本的《花的观察》笔记里，把第一张表格第 2 行第 1 列整格标黄（第一行是表头）。只改这一格的背景，文字不动。',
          {'listNotebooks', 'notebooks', 'search', 'listNotes', 'read', 'format'},
        );
        expect(format, containsAllInOrder(['read', 'format']));
        final updated = await NoteEditorSession.openEditor(noteId: noteId!);
        final styled = tableOf(updated);
        expect(styled.rows, table.rows);
        expect(styled.formats.keys.single, (row: 1, column: 0));
        expect(styled.formats.values.single['background'], '#ffed92');
        expect(updated.note.content, collected.note.content);
        expect(dialogs, hasLength(1));
        return true;
      });
      expect(complete, true);
    }, timeout: const Timeout(Duration(minutes: 8)));

    test('真实 Agent 业务 Flow、回执及数据库核对', () async {
      expect(RegExp(r'^[a-zA-Z0-9_-]+$').hasMatch(_run), true);
      final out = Directory('build/super_notes_lab/$_run');
      if (Directory('${out.path}/pin').existsSync()) fail('Use a fresh directory');
      out.createSync(recursive: true);
      final task = await learning.createTask('唐诗精读');
      final number = await book('中国文学史');
      final flow = IsolatedDeviceFlow();
      Future<void> verify(
        String id,
        String text,
        Set<AppAction> allow,
        AppAction expected,
      ) async {
        final dir = Directory('${out.path}/$id')..createSync();
        final seen = <AppAction>[];
        Map input = {'message': text, 'device_fixture': true, 'reasoning_level': 'low'};
        for (int i = 0; i < 8; i++) {
          final result = await flow.call(input);
          File('${dir.path}/$i.json').writeAsStringSync(jsonEncode(result));
          final parts = result['device_requests'];
          if (parts is! List || parts.isEmpty) {
            expect(result['task_status'], 'completed', reason: id);
            expect(seen, contains(expected), reason: id);
            return;
          }
          final receipts = <String, dynamic>{};
          for (final p in parts) {
            expect(p['name'], appActionTool);
            final data = p['input'] as Map;
            expect(data['type'], appActionInterrupt);
            expect(data['version'], appActionsVersion);
            final c = AppCommand.parse(data['operation']);
            expect(allow, contains(c.action), reason: id);
            seen.add(c.action);
            final response = await device.execute(
              c,
              operationId: '${result["task_id"]}/${p["ref"]}',
            );
            receipts[p['ref']] = response;
            expect(
              response['status'],
              c.action == AppAction.removeTask ? 'cancelled' : 'completed',
            );
          }
          File('${dir.path}/$i-replies.json').writeAsStringSync(jsonEncode(receipts));
          input = {...result['resume_input'] as Map, 'device_replies': receipts};
        }
        fail('$id did not finish');
      }

      await verify('pin', '帮我把应用里名叫「唐诗精读」的学习任务置顶。', {
        AppAction.listTasks,
        AppAction.pinTask,
      }, AppAction.pinTask);
      expect((await learning.tasks()).single.isPinned, true);
      await verify('reader', '请把 π 伴读阅读器的字号倍率调到 1.25，打开夜间模式。', {
        AppAction.changeReader,
        AppAction.readerSettings,
      }, AppAction.changeReader);
      expect((await run(AppAction.readerSettings))['font'], 1.25);
      expect((await run(AppAction.readerSettings))['dark'], true);
      await verify('organize', '在我的书架新建「人文」图书分类，把书架上的《中国文学史》放进去。', {
        AppAction.listBooks,
        AppAction.bookCategories,
        AppAction.createBookCategory,
        AppAction.categorizeBook,
      }, AppAction.categorizeBook);
      expect(
        (await books.getBookLibraryItem(number))!.categories.map((c) => c.name),
        contains('人文'),
      );
      expect(dialogs, isEmpty);
      await verify('cancel', '移除「唐诗精读」学习任务，保留其中笔记。', {
        AppAction.listTasks,
        AppAction.removeTask,
      }, AppAction.removeTask);
      expect(dialogs, hasLength(1));
      expect((await learning.tasks()).single.id, task.id);
    }, timeout: const Timeout(Duration(minutes: 10)));
  }
}
