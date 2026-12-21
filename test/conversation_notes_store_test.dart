import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:xiaoqi_app/services/database_service.dart';
import 'package:xiaoqi_app/features/study_notes/note_canvas_ops.dart';
import 'package:xiaoqi_app/features/study_notes/note_paper.dart';
import 'package:xiaoqi_app/features/study_notes/paper_stroke.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  final database = DatabaseService();
  final notes = ConversationNotesService();
  late Database fixture;
  late Directory localDir;

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    localDir = Directory.systemTemp.createTempSync('conversation-notes-test-');
    fixture = await databaseFactoryFfi.openDatabase(
      '${localDir.path}/notes.db',
    );
    database.useDatabaseForTesting(fixture);
    await database.createForTesting(fixture);
  });

  tearDown(() async {
    database.useDatabaseForTesting(null);
    await fixture.close();
    localDir.deleteSync(recursive: true);
  });

  Future<Map<String, dynamic>> run(
    Map<String, dynamic> request, {
    String chat = 'chat-1',
    int? task,
    bool explicit = false,
    ConversationNoteConfirmation? confirmation,
    String account = 'local',
  }) => notes.run(
    request,
    conversationId: chat,
    expectedAccountScope: account,
    learningTaskId: task,
    explicitRequest: explicit,
    confirmation: confirmation,
  );

  test('revisioned edits retain structured blocks, exact second occurrence, styles and ink',() async{
    final saved=await run({'operation_id':'objects','action':'create','title':'河网','blocks':[
      {'kind':'paragraph','text':'支流汇入干流，支流不同于分流。'},
      {'kind':'sticky','text':'水系','color':'yellow'},
      {'kind':'sticker','text':'易错'},
      {'kind':'textbox','text':'看方向'},
      {'kind':'formula','text':'v=s/t'},
      {'kind':'divider','pattern':'dashed'},
      {'kind':'focus','text':'分水岭'},
    ]},explicit:true);
    final id=saved['note']['id'] as int;
    Future<Map> read()async=>(await run({'action':'read','note_id':id}))['note'] as Map;
    final first=await read();
    expect(first['elements'],hasLength(6));
    final format={'note_id':id,'operation_id':'fmt','action':'format','revision':first['revision'],
      'old_text':'支流','attributes':{'background':'yellow'}};
    await expectLater(run(format,explicit:true),throwsFormatException);
    await run({...format,'occurrence':2},explicit:true);
    final delta=jsonDecode((await database.getNoteById(id))!.contentDelta) as List;
    final hit=delta.indexWhere((op)=>op['insert']=='支流');
    expect(hit,greaterThan(0));
    expect(delta[hit]['attributes']['background'],isNotNull);
    expect(delta.first['insert'],startsWith('支流汇入'));
    final reposition={'note_id':id,'operation_id':'move1','action':'edit_element',
      'revision':(await read())['revision'],'element_index':0,
      'element_patch':{'width':.65,'color':'green','alignment':'right','gap':12},'before_offset':0};
    await run(reposition,explicit:true);
    final moved=await read();
    expect(moved['elements'].first['offset'],0);
    expect(moved['elements'].first['text'],'水系');
    expect(moved['elements'].first['alignment'],'right');
    expect(moved['elements'].first['width'],.65);
    expect(moved['elements'].first['gap'],12);
    expect(moved['elements'].last['text'],'分水岭');
    expect((await run(reposition,explicit:true))['replayed'],true);
    await expectLater(run({...reposition,'operation_id':'stale'},explicit:true),throwsStateError);
    final remove={'note_id':id,'operation_id':'remove','action':'edit_element','revision':moved['revision'],
      'element_index':0,'remove':true};
    await expectLater(run(remove,explicit:true),throwsA(isA<ConversationNoteConfirmationRequired>()));
    await run(remove,explicit:true,confirmation:ConversationNoteConfirmation.deny);
    expect((await read())['revision'],moved['revision']);
    await expectLater(run({...remove,'operation_id':'overwrite','remove':false,
      'element_patch':{'text':'更正'}},explicit:true),throwsA(isA<ConversationNoteConfirmationRequired>()));
    await run({...remove,'operation_id':'ok'},explicit:true,confirmation:ConversationNoteConfirmation.allow);
    expect((await read())['elements'],hasLength(5));
    Future<NotePaper> paper()async=>NotePaper.decode((await database.getNoteById(id))!.paperJson);
    final draw={'note_id':id,'operation_id':'draw1','action':'draw','revision':(await read())['revision'],
      'strokes':[
        {'shape':'arrow','points':[[22,120],[120,200]],'pattern':'dashed','color':'red'},
        {'shape':'ellipse','points':[[85,270],[220,360]],'filled':true,'pattern':'dotted'},
        {'nib':'marker','points':[[56,410],[135,410]]},
      ]};
    await run(draw,explicit:true);
    await run(draw,explicit:true);
    final before=(await describePageInk(await paper(),[]))['strokes'] as List;
    expect(before,hasLength(3));
    expect(before.first['tail'],'arrow');
    expect(before.first['pattern'],'dashed');
    expect(before[1]['pattern'],'dotted');
    expect(before[1]['filled'],true);
    final ids=[before[0]['id'],before[1]['id']];
    final change={'note_id':id,'operation_id':'change1','action':'edit_stroke','revision':(await read())['revision'],
      'stroke_ids':ids,'stroke_change':{'group':'join','layer':'front','dx':10,'dy':8,'scale':.9}};
    await run(change,explicit:true);
    final after=(await describePageInk(await paper(),[]))['strokes'] as List;
    expect(after[2]['group'],isNotNull);
    expect(after[2]['group'],after[1]['group']);
    expect(after[1]['bounds'],isNot(before[0]['bounds']));
    expect(after[0]['id'],before[2]['id']);
    final erase={'note_id':id,'operation_id':'erase','action':'edit_stroke','revision':(await read())['revision'],
      'stroke_ids':ids,'remove':true};
    await expectLater(run(erase,explicit:true),throwsA(isA<ConversationNoteConfirmationRequired>()));
    await run(erase,explicit:true,confirmation:ConversationNoteConfirmation.allow);
    final left=await decodePaperInk((await paper()).ink!);
    expect((left.single as PaperStroke).nib,PaperNib.marker);
    expect((await read())['elements'],hasLength(5));
  });

  test(
    'confirm before creating a task notebook, then reuse it and deduplicate delivery',
    () async {
      final task = await fixture.insert('learning_tasks', {
        'scope': 'local',
        'title': '采购练习',
      });
      const first = {
        'action': 'create',
        'operation_id': 'first',
        'title': '材料成本',
        'body': '# 估算\n先拆材料与工序',
      };
      await expectLater(
        run(first, task: task),
        throwsA(
          isA<ConversationNoteConfirmationRequired>().having(
            (error) => error.target['notebook_name'],
            'target',
            '采购练习',
          ),
        ),
      );
      expect(await fixture.query('notebooks'), hasLength(1));
      final saved = await run(
        first,
        task: task,
        confirmation: ConversationNoteConfirmation.allow,
      );
      final replay = await run(first, task: task);
      expect(replay['replayed'], isTrue);
      expect(replay['note'], saved['note']);

      final second = await run(
        {...first, 'operation_id': 'second', 'title': '人工成本'},
        task: task,
        confirmation: ConversationNoteConfirmation.allow,
      );
      expect(second['note']['notebook_id'], saved['note']['notebook_id']);
      expect(await fixture.query('notebooks'), hasLength(2));
      expect(await fixture.query('notes'), hasLength(2));
      final result = await run({'action': 'search', 'query': '材料'});
      expect((result['notes'] as List).first['id'], saved['note']['id']);
      expect(await run({'action': 'search', 'query': '%'}), {'notes': []});
    },
  );

  test(
    'new chat needs approval, correction keeps rich text, retries are safe',
    () async {
      final saved = await run({
        'action': 'create',
        'operation_id': 'create',
        'title': '采购成本',
        'body': '材料和工序一起算',
      }, confirmation: ConversationNoteConfirmation.allow);
      final id = saved['note']['id'] as int;
      await fixture.update(
        'notes',
        {
          'content_delta': jsonEncode([
            {
              'insert': '材料',
              'attributes': {'bold': true},
            },
            {'insert': '和工序'},
            {'insert': '一起算\n'},
          ]),
        },
        where: 'id = ?',
        whereArgs: [id],
      );
      final edit = {
        'action': 'replace',
        'operation_id': 'correct',
        'note_id': id,
        'old_text': '材料和工序',
        'new_text': '分开算材料和工序，',
      };
      await expectLater(
        run(edit, chat: 'chat-2'),
        throwsA(isA<ConversationNoteConfirmationRequired>()),
      );
      await run(
        edit,
        chat: 'chat-2',
        confirmation: ConversationNoteConfirmation.allow,
      );
      expect((await run(edit, chat: 'chat-2'))['replayed'], isTrue);
      final note = await database.getNoteById(id);
      expect(note!.content, '分开算材料和工序，一起算');
      expect((jsonDecode(note.contentDelta) as List).first, {
        'insert': '分开算材料和工序，',
        'attributes': {'bold': true},
      });
      expect(await fixture.query('note_body_versions'), hasLength(1));
      await expectLater(
        run({'action': 'read', 'note_id': id}, account: 'someone-else'),
        throwsStateError,
      );
    },
  );

  test(
    'skip applies to the current chat and explicit requests can reopen it',
    () async {
      const create = {
        'action': 'create',
        'operation_id': 'skip',
        'title': '采购运费',
        'topic': '采购运费',
      };
      expect(
        await run(create, confirmation: ConversationNoteConfirmation.skip),
        {'status': 'cancelled'},
      );
      final next = {...create, 'operation_id': 'next'};
      expect(await run(next), {'status': 'skipped'});
      await expectLater(
        run(next, chat: 'chat-2'),
        throwsA(isA<ConversationNoteConfirmationRequired>()),
      );
      await expectLater(
        run({...next, 'operation_id': 'explicit'}, explicit: true),
        throwsA(isA<ConversationNoteConfirmationRequired>()),
      );
      expect(await fixture.query('notes'), isEmpty);
    },
  );

  test(
    'merge archives only the confirmed source notes and keeps their tables',
    () async {
      Future<int> make(String title) async {
        final result = await run({
          'action': 'create',
          'operation_id': title,
          'title': title,
          'body': '已有笔记正文\n\n尾段',
        }, confirmation: ConversationNoteConfirmation.allow);
        return result['note']['id'] as int;
      }

      final first = await make('材料');
      final second = await make('工序');
      await make('其他');
      await run({
        'action': 'attach',
        'operation_id': 'add-table',
        'note_id': first,
        'after_text': '已有笔记正文',
        'table_rows': [
          ['种类', '单价'],
          ['棉', '42'],
        ],
      }, confirmation: ConversationNoteConfirmation.allow);
      final sourceBeforeMerge = (await database.getNoteById(
        first,
      ))!.contentDelta;
      expect(
        sourceBeforeMerge.indexOf('pi_note_table'),
        lessThan(sourceBeforeMerge.indexOf('尾段')),
      );
      final merge = {
        'action': 'merge',
        'operation_id': 'merge',
        'source_note_ids': [first, second],
        'title': '采购汇总',
        'body': '合并后的正文',
        'source_disposition': 'archive',
      };
      await expectLater(
        run(merge),
        throwsA(isA<ConversationNoteConfirmationRequired>()),
      );
      final result = await run(
        merge,
        confirmation: ConversationNoteConfirmation.allow,
      );
      final combinedId = result['note']['id'] as int;
      final combined = await database.getNoteById(combinedId);
      expect(combined!.contentDelta, contains('pi_note_table'));
      final archives = await database.queryNotebooks(status: 'archived');
      expect(archives.single.noteCount, 2);
      expect((await database.queryAllNotes()).map((note) => note.title), [
        '采购汇总',
        '其他',
      ]);
      expect(
        (await database.queryAllNotes(
          notebookId: archives.single.id,
          archived: true,
        )).map((note) => note.id),
        unorderedEquals([first, second]),
      );
      expect((await run(merge))['replayed'], isTrue);
    },
  );

  test(
    'private task notebooks and their notes do not cross accounts',
    () async {
      Future<String> signIn(String email) async {
        FlutterSecureStorage.setMockInitialValues({
          'xiaoqi.auth.method.v1': 'email',
          'xiaoqi.capabilities.device_token.v1': 'token-for-$email',
          'xiaoqi.auth.email.v1': email,
        });
        return (await DatabaseService.currentPrivateNoteScope())!;
      }

      final alice = await signIn('alice@example.com');
      final task = await fixture.insert('learning_tasks', {
        'scope': alice,
        'title': '私人项目',
      });
      final saved = await run(
        {
          'action': 'create',
          'operation_id': 'first',
          'title': '仅本人可读',
          'body': '私人笔记内容',
        },
        task: task,
        account: alice,
        confirmation: ConversationNoteConfirmation.allow,
      );
      final savedNote = saved['note'] as Map;
      final notebookId = savedNote['notebook_id'] as int;
      expect((await database.getNotebookById(notebookId))!.name, '私人项目');

      final bob = await signIn('bob@example.com');
      expect(await database.getNotebookById(notebookId), isNull);
      expect(await database.queryNotebooks(), hasLength(1));
      expect(await run({'action': 'search', 'query': '私人'}, account: bob), {
        'notes': [],
      });
      await expectLater(
        run({'action': 'read', 'note_id': savedNote['id']}, account: bob),
        throwsStateError,
      );
    },
  );
}
