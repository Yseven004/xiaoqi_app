import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:xiaoqi_app/models/note_editor_document.dart';
import 'package:xiaoqi_app/pages/note_management_page.dart';
import 'package:xiaoqi_app/services/database_service.dart';
import 'package:xiaoqi_app/services/note_editor_backend.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  final service = DatabaseService();
  late Database db;
  const stamp = '2026-12-08T00:00:00';

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    service.useDatabaseForTesting(db);
    await service.createForTesting(db);
  });

  tearDown(() async {
    service.useDatabaseForTesting(null);
    await db.close();
  });

  Future<int> seed({String title = '', String body = '', String delta = ''}) =>
      db.insert('notes', {
        'title': title,
        'content': body,
        'content_delta': delta,
        'created_at': stamp,
        'updated_at': stamp,
      });

  test(
    'flush and close an editor with only whitespace without inserting',
    () async {
      final editor = await NoteEditorSession.openEditor();
      await editor.saveDraft(
        editSeq: 1,
        title: '\u3000\u200B',
        delta: [
          {
            'insert': '\u200B\n',
            'attributes': {'align': 'center'},
          },
        ],
      );
      final receipt = await editor.flush(throughSeq: 1);
      await editor.close();
      expect(receipt.note.id, isNull);
      expect(await db.query('notes'), isEmpty);
      expect(await db.query('note_editor_drafts'), isEmpty);

      final withBody = await NoteEditorSession.openEditor();
      final saved = await withBody.saveDraft(
        editSeq: 1,
        title: '',
        delta: [
          {'insert': '正文内容\n'},
        ],
      );
      await withBody.close();
      expect(saved.note.id, isNotNull);
      expect((await service.queryAllNotes()).single.title, isEmpty);
      expect(noteListText(saved.note), (title: '正文内容', preview: ''));
    },
  );

  test(
    'exclude standalone blank rows from counts and keep related notes',
    () async {
      final blank = await seed(
        body: '\t\u3000',
        delta: jsonEncode([
          {
            'insert': '\n',
            'attributes': {'header': 1},
          },
        ]),
      );
      final body = await seed(delta: '[{"insert":"日记正文\\n"}]');
      final embedded = await seed(
        delta: r'[{"insert":{"image":"photo.png"}},{"insert":"\n"}]',
      );
      final attachment = await seed();
      await db.insert('note_attachments', {
        'note_id': attachment,
        'name': '附件.pdf',
        'relative_path': 'note_attachments/a.pdf',
        'created_at': stamp,
      });
      final child = await seed();
      await db.insert('note_child_pages', {
        'child_id': child,
        'parent_id': body,
      });
      final linked = await seed();
      await service.addNoteRelation(noteId: body, relatedNoteId: linked);
      final repairable = await seed(delta: 'legacy-malformed-delta');

      final visible = await service.queryAllNotes();
      expect(
        visible.map((note) => note.id),
        unorderedEquals([
          body,
          embedded,
          attachment,
          child,
          linked,
          repairable,
        ]),
      );
      expect(
        noteListText(visible.singleWhere((note) => note.id == body)).title,
        '日记正文',
      );
      expect(
        noteListText(visible.singleWhere((note) => note.id == embedded)).title,
        '[图片]',
      );
      expect((await service.queryNotebooks()).single.noteCount, 6);
      expect((await service.getNotebookById(1))!.noteCount, 6);
      expect(await service.getNoteById(blank), isNotNull);
    },
  );

  testWidgets('notes show untitled body once and leave out blank rows', (
    tester,
  ) async {
    await tester.runAsync(() async {
      await seed();
      await seed(body: '正文第一行\n正文第二行');
      await seed(title: '保留标题', body: '标题下的摘要');
      await tester.pumpWidget(const MaterialApp(home: NoteManagementPage()));
    });
    final body = find.text('正文第一行 正文第二行');
    for (var i = 0; i < 50 && body.evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 15)),
      );
      await tester.pump();
    }
    expect(body, findsOneWidget);
    expect(find.text('保留标题'), findsOneWidget);
    expect(find.text('标题下的摘要'), findsOneWidget);
    expect(find.text('未命名笔记'), findsNothing);
  });
}
