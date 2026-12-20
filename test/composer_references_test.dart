import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as image;
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:xiaoqi_app/features/ai_study_annotation/data/ai_conversation_history.dart';
import 'package:xiaoqi_app/config/release.dart';
import 'package:xiaoqi_app/features/capabilities/data/capability_cloud_sync.dart';
import 'package:xiaoqi_app/features/capabilities/presentation/capability_tag_text_controller.dart';
import 'package:xiaoqi_app/models/chat_annotation.dart';
import 'package:xiaoqi_app/models/home_chat_attachment.dart';
import 'package:xiaoqi_app/models/note.dart';
import 'package:xiaoqi_app/models/note_attachment.dart';
import 'package:xiaoqi_app/services/book_library_service.dart';
import 'package:xiaoqi_app/services/composer_references.dart';
import 'package:xiaoqi_app/services/conversation_file_lookup.dart';
import 'package:xiaoqi_app/services/database_service.dart';
import 'package:xiaoqi_app/services/learning_space_store.dart';
import 'package:xiaoqi_app/services/note_video_frames.dart';
import 'package:xiaoqi_app/services/reading_task_materials.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  const provider = MethodChannel('plugins.flutter.io/path_provider');
  const frames = MethodChannel('pi/note_video_frames');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final database = DatabaseService();
  late Database db;
  late Directory root;
  late LearningSpaceStore store;
  late int book, first, second;
  void signIn(String email) => FlutterSecureStorage.setMockInitialValues({
    'xiaoqi.auth.method.v1': 'email',
    'xiaoqi.auth.email.v1': email,
    'xiaoqi.capabilities.device_token.v1': 'synthetic',
  });
  Map<String, Object?> label(String kind, int id, String name, [int? parent]) =>
      {
        'type': 'source',
        'source_kind': kind,
        'source_id': id,
        'id': '$kind:$id',
        'name': name,
        'scope': store.scope,
        'parent_id': ?parent,
      };
  Future<int> addNote(int notebook, String title, String content) =>
      database.insertNote(
        Note(
          notebookId: notebook,
          type: 'text',
          title: title,
          content: content,
          privateAccountScope: store.scope,
          createdAt: '2026-12-13',
          updatedAt: '2026-12-13',
        ),
      );
  Future<ComposerReferences> resolve(List<Map<String, Object?>> labels) =>
      ComposerReferences.resolve(store, labels, () => true);

  setUp(() async {
    signIn('reader@example.test');
    SharedPreferences.setMockInitialValues({});
    root = await Directory.systemTemp.createTemp('pi-reference-test-');
    messenger.setMockMethodCallHandler(provider, (_) async => root.path);
    db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    database.useDatabaseForTesting(db);
    await database.createForTesting(db);
    store = await LearningSpaceStore.open();
    book = await database.createNotebook(name: '工作手记');
    first = await addNote(book, '周报', '本周计划');
    second = await addNote(book, '开会', '会议记录');
  });
  tearDown(() async {
    database.useDatabaseForTesting(null);
    messenger.setMockMethodCallHandler(provider, null);
    messenger.setMockMethodCallHandler(frames, null);
    FlutterSecureStorage.setMockInitialValues({});
    await db.close();
    await root.delete(recursive: true);
  });

  test('发送纯技能和混合标签后只保留资料', () {
    final c = CapabilityTagTextController();
    addTearDown(c.dispose);
    c.insertCapability({'type': 'skill', 'id': 'create-skill', 'name': '创建工具'});
    c.clearSentMessage(keepSources: true);
    expect(c.text, isEmpty);
    expect(c.messageMetadata(), isNull);
    c.insertCapability(label('notebook', book, '书摘'));
    c.insertCapability({'type': 'mcp', 'id': 'drive', 'name': '云盘'});
    c.clearSentMessage(keepSources: true);
    expect(c.messageMetadata()?['type'], 'source');
    expect(c.messageMetadata()?['name'], '书摘');
  });

  test('只发显式标签时先问用途，补充正文后按保留的标签解析资料', () async {
    final controller = CapabilityTagTextController();
    addTearDown(controller.dispose);
    controller.insertCapability(label('notebook', book, '不'));
    final tag = controller.messageMetadata();
    final selection = AiConversationMessage(
      text: controller.messageText,
      isUser: true,
      createdAt: DateTime.now(),
      capabilityTagOrigin: 'explicit',
      capabilityMetadata: tag,
    );
    expect(selection.isSelectionOnly, isTrue);
    expect(CapabilityTagTextController.submittedLabels('', tag), ['不']);
    expect(
      selection.copyWith(capabilityTagOrigin: 'inherited').isSelectionOnly,
      isFalse,
    );
    expect(selection.copyWith(readingPassage: '摘录').isSelectionOnly, isFalse);
    expect(
      selection
          .copyWith(annotations: const [ChatAnnotation(id: 'a')])
          .isSelectionOnly,
      isFalse,
    );
    expect(
      selection
          .copyWith(
            attachments: const [
              HomeChatAttachment(
                id: 'f',
                name: 'a.txt',
                path: '',
                mimeType: 'text/plain',
                byteLength: 1,
                source: 'file',
              ),
            ],
          )
          .isSelectionOnly,
      isFalse,
    );
    controller.setMessage('总结一下', tag);
    final next = selection.copyWith(
      text: controller.messageText,
      capabilityMetadata: controller.messageMetadata(),
    );
    expect(next.isSelectionOnly, isFalse);
    final refs = await resolve(
      CapabilityTagTextController.sources(next.capabilityMetadata),
    );
    expect(refs.notes, isNotEmpty);
    controller.setMessage('', null, isExplicit: false);
    expect(controller.messageMetadata(), isNull);
  });

  test('资料、技能和连接器在编辑和恢复时保留位置，执行时仅留下工具', () {
    final c = CapabilityTagTextController();
    addTearDown(c.dispose);
    c.setMessage('根据修改', null);
    c.selection = const TextSelection.collapsed(offset: 2);
    c.insertCapability(label('notebook', book, '工作手记'));
    const skill = {
      'type': 'skill',
      'name': '润色',
      'id': 'polish',
      'version_id': 'v1',
    };
    expect(
      CapabilityTagTextController.toolsOnly(c.messageText, c.messageMetadata()),
      isNull,
    );
    c.insertCapability(skill);
    c.insertCapability(label('note', first, '周报', book));
    c.insertCapability({'type': 'mcp', 'id': 'drive', 'name': '云盘'});
    final metadata = c.messageMetadata()!;
    final snapshot = c.snapshot();
    final text = c.text;
    expect(
      CapabilityTagTextController.submittedLabels(c.messageText, metadata),
      ['工作手记', '润色', '周报', '云盘'],
    );
    c.setMessage(
      '根据修改',
      jsonDecode(jsonEncode(metadata)) as Map<String, dynamic>,
    );
    expect(c.text, text);
    expect(c.messageMetadata(), metadata);
    final tools = CapabilityTagTextController.executionMetadata(metadata);
    expect(tools['selected_capabilities'], [skill]);
    expect(tools['selected_mcp_connections'], hasLength(1));
    expect(jsonEncode(tools), isNot(contains('source')));
    expect(jsonEncode(tools), isNot(contains(store.scope)));
    c.clearCapabilities();
    expect(c.text, '根据修改');
    c.restore(snapshot);
    expect(c.text, text);
    c.insertCapability(label('notebook', book, '工作手记'));
    expect(
      CapabilityTagTextController.sources(c.messageMetadata()),
      hasLength(2),
    );
    c.insertCapability({
      'type': 'builtin_skill',
      'id': 'create-skill',
      'name': '创建技能',
    });
    expect(
      CapabilityTagTextController.sources(c.messageMetadata()),
      hasLength(2),
    );
  });

  test('目录过滤空白，整本和单篇去重，范围变动或取消时拒绝读取', () async {
    final single = label('note', first, '周报', book);
    final whole = label('notebook', book, '工作手记');
    final privateBook = await database.createNotebook(name: '其他');
    await addNote(privateBook, '其他', '未选择');
    expect(
      (await database.noteDirectory()).where((n) => n.notebook == book),
      hasLength(2),
    );
    final one = await resolve([single]);
    expect(one.noteMaterials.single['text'], contains('本周计划'));
    expect(one.noteMaterials.single['text'], isNot(contains('会议记录')));
    final all = await resolve([single, whole]);
    expect(all.notes, hasLength(2));
    expect(all.noteMaterials.single['text'], contains('会议记录'));
    expect(all.noteMaterials.single['text'], isNot(contains('未选择')));
    await expectLater(
      ComposerReferences.resolve(store, [whole], () => false),
      throwsFormatException,
    );
    await db.update(
      'notes',
      {'notebook_id': privateBook},
      where: 'id=?',
      whereArgs: [first],
    );
    await expectLater(resolve([single]), throwsFormatException);
    await expectLater(one.notes.single.verify(), throwsFormatException);
    await db.update(
      'notes',
      {'is_deleted': 1},
      where: 'id=?',
      whereArgs: [second],
    );
    await expectLater(resolve([whole]), throwsFormatException);
    signIn('other@example.test');
    await expectLater(resolve([whole]), throwsStateError);
    store = await LearningSpaceStore.open();
    await expectLater(resolve([whole]), throwsFormatException);
  });

  test('单份资料只认原来关联的知识库，解绑后不会读取同名资料', () async {
    final base = await store.saveKnowledgeBase(
      title: '资料一',
      description: '周报资料',
    );
    final other = await store.saveKnowledgeBase(title: '资料二', description: '');
    final file = await File(p.join(root.path, 'a.txt')).writeAsString('内容');
    for (final id in [base, other]) {
      await store.importMaterial(
        id,
        'fixture',
        LearningMaterial(id: 0, kind: 'file', title: '示例', location: file.path),
      );
    }
    final entries = await store.materialDirectory();
    expect(entries.map((e) => e.base), containsAll([base, other]));
    final id = entries.first.id;
    final item = label('material', id, '示例', base);
    expect(
      (await resolve([label('base', base, '资料一'), item])).knowledge,
      hasLength(1),
    );
    await store.unlinkMaterial(base, id);
    await expectLater(resolve([item]), throwsFormatException);
    expect(
      (await resolve([label('base', other, '资料二')])).knowledge,
      hasLength(1),
    );
  });

  test('按时间点查询只枚举画面，未请求时不解码，失效后不能读取', () async {
    final video = await File(
      p.join(root.path, 'note_attachments', 'video.mp4'),
    ).create(recursive: true);
    await video.writeAsString('private raw bytes');
    final file = NoteAttachment(
      name: '演示.mp4',
      relativePath: 'note_attachments/video.mp4',
      kind: 'video',
      position: 0,
      createdAt: '2026-12-13',
    );
    await db.insert('note_attachments', file.toMap(forNoteId: first));
    await db.insert(
      'note_attachments',
      NoteAttachment(
        name: '已移除.jpg',
        relativePath: 'note_attachments/gone.jpg',
        kind: 'image',
        position: 1,
        isInline: true,
        createdAt: '2026-12-13',
      ).toMap(forNoteId: first),
    );
    final reference = await resolve([label('note', first, '周报', book)]);
    expect(reference.notes.single.attachments, hasLength(1));
    expect(
      jsonEncode(reference.noteMaterials.toList()),
      isNot(contains('note_attachments')),
    );
    final calls = <MethodCall>[];
    final sample = image.encodeJpg(image.Image(width: 8, height: 8));
    final uploads = <List<int>>[];
    final cloud = CapabilityCloudSync.forTesting(
      MockClient((request) async {
        if (request.url.path == '/health') {
          return http.Response(
            jsonEncode({
              'release_id': releaseId,
              'api_contract_version': apiContractVersion,
            }),
            200,
          );
        }
        if (request.url.path == '/v1/attachments') {
          uploads.add(request.bodyBytes);
        }
        return http.Response(
          jsonEncode({
            'id': 'remote-sample',
            'status': 'ready',
            'phase': 'ready',
            'ready': true,
            'coverage': 'full',
            'page_count': 1,
            'completed_pages': [1],
            'selected_pages': [1],
          }),
          200,
        );
      }),
    );
    messenger.setMockMethodCallHandler(frames, (call) async {
      calls.add(call);
      if (call.method == 'duration') return 70000;
      if (call.arguments['ms'] != 65000) return Uint8List.fromList([1, 2, 3]);
      return sample;
    });
    final reading = ReadingTaskMaterials();
    addTearDown(reading.dispose);
    final authorization = (await cloud
        .authenticatedHeaders())['Authorization']!;
    ConversationFileLookup newLookup(String task) => ConversationFileLookup(
      currentId: 'fixture',
      taskId: task,
      history: AiConversationHistoryService(),
      books: BookLibraryService(),
      reading: reading,
      authorization: authorization,
      cloud: cloud,
      mime: (_) => 'image/jpeg',
      isCurrent: () => true,
      pick: () async => [],
      notes: reference.notes,
    );
    final lookup = newLookup('turn');
    final page = await lookup.handle({
      'action': 'library',
      'query': '演示.mp4 01:05',
    });
    expect(page['ok'], true, reason: page.toString());
    final row = (page['files'] as List).single as Map;
    expect(row['name'], endsWith('01:05.jpg'));
    expect(jsonEncode(page), isNot(contains('note_attachments')));
    expect(row['material_id'], matches(RegExp(r'^file_[a-f0-9]{32}$')));
    expect(calls.map((c) => c.method), ['duration']);
    expect(NoteVideoFrames.times(70000, null), hasLength(12));
    expect(NoteVideoFrames.times(70000, 70000), isEmpty);
    expect(uploads, isEmpty);
    for (var i = 0; i < 2; i++) {
      final result = await lookup.handle({
        'action': 'read',
        'material_id': row['material_id'],
      });
      expect(
        result['attachment_id'],
        'remote-sample',
        reason: result.toString(),
      );
    }
    expect(uploads.single, sample);
    expect(calls.last.arguments['ms'], 65000);
    final read = {'action': 'read', 'material_id': row['material_id']};
    final recovered = await newLookup('turn').handle(read);
    expect(recovered['attachment_id'], 'remote-sample');
    expect(calls.last.arguments['ms'], 65000);
    final unrelated = await newLookup('another-branch').handle(read);
    expect(unrelated['ok'], false);
    expect(
      uploads.every((bytes) => base64Encode(bytes) == base64Encode(sample)),
      true,
    );
    expect(
      root.listSync().where((f) => p.basename(f.path).startsWith('pi-note-')),
      isEmpty,
    );
    await expectLater(NoteVideoFrames.jpeg(video, 500), throwsFormatException);
    await db.update(
      'notes',
      {'is_deleted': 1},
      where: 'id=?',
      whereArgs: [first],
    );
    final denied = await lookup.handle({
      'action': 'read',
      'material_id': row['material_id'],
    });
    expect(denied['ok'], false);
    expect(calls.map((c) => c.method), [
      'duration',
      'frame',
      'duration',
      'frame',
      'frame',
    ]);
    expect(await video.readAsString(), 'private raw bytes');
  });
}
