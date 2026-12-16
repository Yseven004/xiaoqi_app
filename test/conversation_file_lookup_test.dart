import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xiaoqi_app/features/ai_study_annotation/data/ai_conversation_history.dart';
import 'package:xiaoqi_app/models/home_chat_attachment.dart';
import 'package:xiaoqi_app/models/chat_annotation.dart';
import 'package:xiaoqi_app/services/book_library_service.dart';
import 'package:xiaoqi_app/services/conversation_file_lookup.dart';
import 'package:xiaoqi_app/services/learning_space_store.dart';
import 'package:xiaoqi_app/services/reading_task_materials.dart';

final class _PickedFile extends PlatformFile {
  @override
  String get name => '选中的讲义.pdf';

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw StateError('Listing files must not read paths or contents');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final now = DateTime(2026, 12, 12);
  const upload = HomeChatAttachment(
    id: 'upload',
    name: '预算.pdf',
    path: '/account/secret.pdf',
    mimeType: 'application/pdf',
    byteLength: 42,
    source: 'file',
  );
  final question = AiConversationMessage(
    id: 'user',
    text: 'private question',
    isUser: true,
    createdAt: now,
    attachments: const [
      upload,
      HomeChatAttachment(
        id: 'explanation',
        name: 'private.png',
        path: '/account/secret.png',
        mimeType: 'image/png',
        byteLength: 42,
        source: HomeChatAttachment.annotationExplanationSource,
      ),
    ],
  );
  AiConversationMessage answer(String id) => AiConversationMessage(
    id: id,
    text: '沉浸伴读',
    parentMessageId: 'user',
    isUser: false,
    createdAt: now,
    outputArtifacts: [
      {'task_id': id, 'id': 'chart', 'name': 'visualization.json'},
      {
        'task_id': id,
        'id': 'private',
        'name': 'internal.txt',
        'internal': true,
      },
    ],
  );
  AiConversationRecord record(String id, String selected) =>
      AiConversationRecord(
        id: id,
        title: '学习记录',
        createdAt: now,
        updatedAt: now,
        messages: const [],
        nodes: [question, answer('old'), answer('new')],
        selectedChildren: {'user': selected},
      );

  test('file comments stay tied to the originating branch and version', () {
    final note = ChatAnnotation(
      id: 'comment',
      messageId: 'old',
      fileRef: ConversationFile.resultId('here', 'old', 'old', 'chart'),
      sourceHash: 'original',
    );
    expect(
      ConversationFile.canSendAnnotations(record('here', 'old'), [note]),
      isTrue,
    );
    expect(
      ConversationFile.canSendAnnotations(record('here', 'new'), [note]),
      isFalse,
    );
    expect(
      ConversationFile.canSendAnnotations(record('other', 'old'), [note]),
      isFalse,
    );
    expect(ConversationFile.canSendAnnotations(null, [note]), isFalse);
    final changed = record('here', 'old');
    changed.nodeById('old')!.outputArtifacts.first['sha256'] = 'different';
    expect(ConversationFile.canSendAnnotations(changed, [note]), isFalse);
  });

  test(
    'only selected versions and user-visible files have stable, distinct handles',
    () {
      List<ConversationFile> find(String selected, [String query = '']) =>
          ConversationFile.matches(
            currentId: 'here',
            conversations: [record('here', selected), record('other', 'new')],
            materials: const [
              LearningMaterial(
                id: 1,
                kind: 'file',
                title: '资料.pdf',
                location: '/private/source',
              ),
              LearningMaterial(
                id: 2,
                kind: 'file',
                title: '移除.pdf',
                location: '/deleted',
                unavailable: true,
              ),
            ],
            query: query,
          ).toList();
      final results = find('new');
      expect(results, hasLength(5));
      expect(results.map((f) => f.id).toSet(), hasLength(5));
      expect(results.first.artifact?['task_id'], 'new');
      expect(find('old').first.id, isNot(results.first.id));
      expect(find('new', '沉浸伴读').map((e) => e.id), [
        results[0].id,
        results[2].id,
      ]);
      expect(find('new', '资料.pdf').single.source, '资料库');
      final json = jsonEncode(results.map((e) => e.metadata).toList());
      for (final text in [
        'secret',
        '/private',
        'internal.txt',
        'private question',
        '移除',
      ]) {
        expect(json, isNot(contains(text)));
      }
    },
  );

  test('device selection only lists the selected metadata once', () async {
    var picks = 0;
    var active = true;
    final reading = ReadingTaskMaterials();
    addTearDown(reading.dispose);
    final session = ConversationFileLookup(
      currentId: 'here',
      taskId: 'turn',
      history: AiConversationHistoryService(),
      books: BookLibraryService(),
      reading: reading,
      mime: (_) => null,
      isCurrent: () => active,
      authorization: 'test',
      pick: () async {
        picks++;
        return [_PickedFile()];
      },
    );
    final result = await session.handle({'action': 'device'});
    final entry = (result['files'] as List).single as Map;
    expect(entry.keys, unorderedEquals(['material_id', 'name', 'source']));
    expect(entry['name'], '选中的讲义.pdf');
    expect(await session.handle({'action': 'device'}), result);
    expect(picks, 1);
    active = false;
    final read = await session.handle({
      'action': 'read',
      'material_id': entry['material_id'],
    });
    expect(read['ok'], false);
    expect(read.containsKey('attachment_id'), false);
  });

  test(
    'device access requires a picker, cancellation is respected for the whole turn',
    () async {
      var active = true;
      var prompts = 0;
      final reading = ReadingTaskMaterials();
      addTearDown(reading.dispose);
      final session = ConversationFileLookup(
        currentId: 'here',
        taskId: 'turn',
        history: AiConversationHistoryService(),
        books: BookLibraryService(),
        reading: reading,
        mime: (_) => null,
        isCurrent: () => active,
        authorization: 'test',
        pick: () async {
          prompts++;
          return const [];
        },
      );
      expect(prompts, 0);
      for (var i = 0; i < 2; i++) {
        final result = await session.handle({'action': 'device'});
        expect(result['status'], 'cancelled');
        expect(result['files'], isEmpty);
      }
      expect(prompts, 1);
      active = false;
      expect((await session.handle({'action': 'device'}))['ok'], false);
      expect(prompts, 1);
    },
  );
}
