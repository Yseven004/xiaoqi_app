import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_quill/flutter_quill.dart' as quill;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pi_resources/note_templates.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:xiaoqi_app/features/study_notes/note_layout.dart';
import 'package:xiaoqi_app/features/study_notes/note_paper.dart';
import 'package:xiaoqi_app/features/study_notes/selection_layout.dart';
import 'package:xiaoqi_app/models/chat_note_capture.dart';
import 'package:xiaoqi_app/models/note.dart';
import 'package:xiaoqi_app/services/database_service.dart';
import 'package:xiaoqi_app/services/note_editor_backend.dart';
import 'package:xiaoqi_app/widgets/chat_excerpt_action.dart';
import 'package:xiaoqi_app/widgets/chat_message_selection.dart';
import 'package:xiaoqi_app/widgets/note_write_feedback.dart';
import 'package:xiaoqi_app/features/ai_study_annotation/data/ai_conversation_history.dart';
import 'package:xiaoqi_app/features/capabilities/presentation/official_tool_scope.dart';
import 'super_note_render_test.dart' show writePng, windowKey, lab, loadFonts;
import 'package:xiaoqi_app/widgets/message_selection_action_card.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  setUpAll(loadFonts);
  final store = DatabaseService();
  late Database db;
  late String scope;
  late Directory dir;
  Future<String> account(String email) async {
    FlutterSecureStorage.setMockInitialValues({
      'xiaoqi.auth.method.v1': 'email',
      'xiaoqi.capabilities.device_token.v1': 'fixture-only',
      'xiaoqi.auth.email.v1': email,
    });
    return (await DatabaseService.currentPrivateNoteScope())!;
  }

  Future<void> open() async {
    db = await databaseFactoryFfiNoIsolate.openDatabase('${dir.path}/notes.db');
    store.useDatabaseForTesting(db);
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    scope = await account('a@test.invalid');
    dir = await Directory.systemTemp.createTemp('pi-excerpt-');
    await open();
    await store.createForTesting(db);
  });
  tearDown(() async {
    store.useDatabaseForTesting(null);
    await db.close();
    await dir.delete(recursive: true);
  });
  const quote =
      "  错字错字，「在」  \ny = (x − 2)² − 1 ，顶点 (2, −1) …\n\tprint('😺， é')\nhttps://example.com/?q=a&x=1\n只选了半";
  ChatNoteCaptureRequest request(String body, String chat) => ChatNoteCaptureRequest(
    conversationId: chat,
    messageId: 'm',
    kind: ChatNoteCaptureKind.selection,
    text: body,
    capturedAt: DateTime.now(),
  );
  Future<NoteExcerptReceipt> write(
    String text, {
    int? task,
    Note? to,
    String chat = 'one',
    bool Function()? ok,
  }) => store.captureSelection(
    request: request(text, chat),
    messageHash: 'h',
    scope: scope,
    taskId: task,
    target: to,
    allowed: ok ?? () => true,
    selectionStart: 4,
    selectionEnd: 4 + text.length,
  );
  Future<Note?> last([int? task]) => store.defaultExcerptNote(scope: scope, taskId: task);

  test(
    'ordinary chats share a default, tasks do not, survive restart, stale or disabled rolls back',
    () async {
      final a = await db.insert('learning_tasks', {'scope': scope, 'title': '历史'});
      final b = await db.insert('learning_tasks', {'scope': scope, 'title': '物理'});
      expect(await last(a), isNull);
      final n = (await write(quote)).note;
      final same = await write(quote, to: n);
      expect(same.replayed, isTrue);
      expect((await last())!.content, quote);
      final ta = (await write('甲', task: a)).note;
      final tb = (await write('乙', task: b)).note;
      await db.close();
      await open();
      expect((await last())!.id, n.id);
      expect((await last(a))!.id, ta.id);
      expect((await last(b))!.id, tb.id);
      final two = await write('乙任务的另一对话', task: b, chat: 'two', to: await last(b));
      final replay = await write('乙任务的另一对话', task: b, chat: 'two', to: tb);
      expect(replay.replayed, isTrue);
      expect((await last(b))!.content, '乙\n乙任务的另一对话');
      await expectLater(write('过时的选择', to: tb, task: b), throwsStateError);
      await expectLater(
        write('不能串写', to: ta, task: b),
        throwsA(isA<NoteExcerptUnavailable>()),
      );
      var checks = 0;
      await expectLater(
        write('未授权', to: two.note, task: b, ok: () => ++checks == 1),
        throwsStateError,
      );
      expect((await last(b))!.content, two.note.content);
      expect(await store.undoExcerpt(two, allowed: () => true, taskId: b), true);
      expect((await last(b))!.content, tb.content);
      final other = await write('普通聊天另一个会话', chat: 'ordinary2', to: await last());
      expect(other.note.id, n.id);
      final session = await NoteEditorSession.openEditor(noteId: n.id);
      final doc = quill.Document.fromJson(session.delta);
      expect(doc.toPlainText(), '$quote\n普通聊天另一个会话\n');
      doc.close();
      final src = await db.query('note_chat_sources', where: 'note_id=?', whereArgs: [n.id]);
      expect(src.first['source_text'], quote);
      expect(src.first['capture_kind'], 'selection');
      expect((await db.query('note_capture_receipts')).first['selection_start'], 4);
      await write('新编辑', to: other.note);
      expect(await store.undoExcerpt(other, allowed: () => true), false);
      await db.update('notes', {'is_deleted': 1}, where: 'id=?', whereArgs: [n.id]);
      expect(await last(), isNull);
      await expectLater(write('已删除', to: n), throwsA(isA<NoteExcerptUnavailable>()));
      final bob = await account('b@test.invalid');
      expect(await store.defaultExcerptNote(scope: bob), isNull);
      await expectLater(write('拒绝旧账号', task: a, to: ta), throwsStateError);
      await expectLater(store.defaultExcerptNote(scope: bob, taskId: a), throwsStateError);
    },
  );
  test('templates put only original spans in place after Quill round trip', () async {
    for (final template in [null, ...NoteTemplate.values]) {
      final sample = layoutNote({
        'note_template': template?.name,
        'blocks': noteExamples[template ?? NoteTemplate.grammar],
      });
      for (final text in [
        quote,
        '怎么做？\n先配方  再验算',
        '  123\n\n456\n',
        '错因：括号里符号取反。',
        '一、复习\n例题：2.0，！',
      ]) {
        final result = placeSelection(sample.ops, sample.paper, text);
        final doc = quill.Document.fromJson(result.ops);
        final reopened = noteOperations(jsonEncode(doc.toDelta().toJson()));
        expect(result.readBack(reopened), text, reason: template?.name);
        if (template == NoteTemplate.cornell) {
          final data = noteEmbed(reopened[result.start]['insert']);
          final cues = NoteEditorTable.decode(data.value);
          expect(cues.rows.last.first, text.startsWith('怎么做') ? '怎么做？\n' : '');
          expect(cues.rows.last.join(), text);
          expect(
            noteSummaryText(reopened).split('\n').last,
            noteSummaryText(sample.ops).split('\n').last,
          );
        }
        doc.close();
      }
    }
  });
  test(
    'multi-question cues, literal punctuation and duplicate phrases survive a real database write',
    () async {
      final created = await ConversationNotesService().run(
        {
          'operation_id': 'cue-selection',
          'action': 'create',
          'title': '错题摘录',
          'note_template': 'cornell',
          'blocks': noteExamples[NoteTemplate.cornell],
        },
        conversationId: 'one',
        expectedAccountScope: scope,
        explicitRequest: true,
      );
      final id = created['note']['id'] as int;
      final before = await NoteEditorSession.openEditor(noteId: id);
      const text = '半句  ，\n第一问？\n重复  ，重复\n第二问？\n第二答。\nhttps://example.org/?q=1\n';
      final receipt = await write(text, to: before.note);
      final after = await NoteEditorSession.openEditor(noteId: id);
      final table = after.delta.firstWhere((op) => op['insert'] is Map);
      final rows = NoteEditorTable.decode(noteEmbed(table['insert']).value).rows;
      expect(rows.skip(rows.length - 3).expand((r) => r).join(), text);
      expect(rows[rows.length - 3].first, '');
      expect(rows[rows.length - 2].first, '第一问？\n');
      expect(rows.last.first, '第二问？\n');
      expect(rows.last.last, '第二答。\nhttps://example.org/?q=1\n');
      expect((await db.query('note_chat_sources')).single['source_text'], text);
      expect(await store.undoExcerpt(receipt, allowed: () => true), isTrue);
      expect((await last())!.contentDelta, before.note.contentDelta);
    },
  );
  test(
    'link attributes only cover complete literal web addresses, never code or credentials',
    () {
      const source =
          '注意：https://example.com/a?x=1&y=2，保留标点。\n  https://example.com/b\nhttps://someone:password@example.org\n';
      final result = placeSelection(noteOperations(''), const NotePaper(), source);
      expect(result.readBack(result.ops), source);
      final rich = result.ops.where((op) => op['attributes']?['link'] != null).single;
      expect(rich['insert'], 'https://example.com/a?x=1&y=2');
      expect(rich['attributes']['link'], rich['insert']);
      final plain = placeSelection(
        noteOperations(''),
        const NotePaper(),
        source,
        originalOnly: true,
      );
      expect(plain.readBack(plain.ops), source);
      expect(plain.ops.any((op) => op.containsKey('attributes')), isFalse);
    },
  );
  test(
    'classifies by a label inside the related figure, preserving it and the next section',
    () {
      final plan = layoutNote({
        'note_template': 'diagram',
        'blocks': [
          {'kind': 'heading', 'text': '一、结构'},
          {'kind': 'figure', 'figure': 'lily'},
          {'kind': 'heading', 'text': '二、过程'},
          {'kind': 'paragraph', 'text': '后续过程'},
        ],
      });
      final result = placeSelection(plan.ops, plan.paper, '花丝托住花药');
      expect(noteSelectionText(result.ops), contains('\uFFFC\n花丝托住花药\n二、过程'));
      expect(
        result.ops.singleWhere((op) => op['insert'] is Map),
        plan.ops.singleWhere((op) => op['insert'] is Map),
      );
    },
  );
  test(
    'one mixed selection keeps evidence in source order and avoids the last list',
    () async {
      final sample = layoutNote({
        'note_template': 'diagram',
        'blocks': [
          {'kind': 'heading', 'text': '结构'},
          {'kind': 'figure', 'figure': 'lily'},
          {'kind': 'heading', 'text': '传粉与受精'},
          {'kind': 'paragraph', 'text': '花粉从花药散发，落到雌蕊柱头上的过程叫作传粉。'},
          {'kind': 'heading', 'text': '传粉方式'},
          {'kind': 'bullet', 'text': '自花传粉：花粉落到同一朵花的柱头上。'},
          {'kind': 'summary', 'text': '传粉是受精的前提。'},
        ],
      });
      const source = '花粉落到柱头上。\n\n花丝托住花药。\n\n观察记录，   请保留。\n坐标 (2, −1) 不能写反。';
      final value = placeSelection(sample.ops, sample.paper, source);
      final doc = quill.Document.fromJson(value.ops);
      final ops = noteOperations(jsonEncode(doc.toDelta().toJson()));
      expect(value.readBack(ops), source);
      expect(value.parts, hasLength(3));
      final text = noteSelectionText(ops);
      expect(text, contains('\uFFFC\n花丝托住花药。\n\n传粉与受精'));
      expect(text, contains('传粉。\n花粉落到柱头上。\n\n传粉方式'));
      expect(text, endsWith('观察记录，   请保留。\n坐标 (2, −1) 不能写反。\n传粉是受精的前提。\n'));
      expect(ops.where((op) => op['attributes']?['list'] == 'bullet'), hasLength(1));
      doc.close();
    },
  );
  test(
    'an explicit correction belongs beside the corresponding part of the worked example',
    () {
      final review = layoutNote({
        'note_template': 'review',
        'blocks': [
          {'kind': 'wrong', 'text': '原来把括号的符号看反了'},
          {'kind': 'step', 'text': '(x + 2)² = 0'},
          {'kind': 'correct', 'text': 'x = −2'},
          {'kind': 'paragraph', 'text': '验算：代入得 0。'},
        ],
      });
      const text = '订正：横坐标为 −2\n误答：横坐标为 2';
      final r = placeSelection(review.ops, review.paper, text);
      expect(r.readBack(r.ops), text);
      expect(
        noteSelectionText(r.ops),
        contains('看反了\n误答：横坐标为 2\n(x + 2)² = 0\n正　x = −2\n订正：横坐标为 −2\n验算'),
      );
    },
  );
  test('places a related passage before next section and keeps list style', () {
    final sample = layoutNote({
      'blocks': [
        {'kind': 'heading', 'text': '降水与径流'},
        {'kind': 'bullet', 'text': '下渗'},
        {'kind': 'heading', 'text': '水汽输送'},
        {'kind': 'paragraph', 'text': '海洋到陆地'},
      ],
    });
    final result = placeSelection(sample.ops, const NotePaper(), '地下径流，');
    final body = noteSelectionText(result.ops);
    expect(body, '降水与径流\n下渗\n地下径流，\n水汽输送\n海洋到陆地\n');
    expect(result.ops.where((op) => op['attributes']?['list'] == 'bullet'), hasLength(2));
  });
  for (final width in [320, 390, 800]) {
    testWidgets('select the rendered word, cancel and choose a different note at $width', (
      t,
    ) async {
      t.view.physicalSize = Size(width.toDouble(), width == 800 ? 1280 : 820);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final policy = ValueNotifier<Map<String, bool>>({});
      addTearDown(policy.dispose);
      for (final title in ['针灸复习', '错题摘录']) {
        await t.runAsync(
          () => ConversationNotesService().run(
            {
              'operation_id': title,
              'action': 'create',
              'title': title,
              'blocks': [
                {'kind': 'paragraph', 'text': '旧内容'},
              ],
            },
            conversationId: 'chat',
            expectedAccountScope: scope,
            explicitRequest: true,
          ),
        );
      }
      const word = 'mitosis';
      final message = AiConversationMessage(
        id: 'test-answer',
        text: '**$word**\nsecond',
        isUser: false,
        createdAt: DateTime.now(),
      );
      bool hasSelection = false;
      await t.pumpWidget(
        RepaintBoundary(
          key: windowKey,
          child: OfficialToolScope(
            notifier: policy,
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: ThemeData(fontFamily: 'NotoSansCJKSC'),
              home: Scaffold(
                body: Center(
                  child: ChatMessageSelection(
                    taskId: null,
                    conversationId: 'first',
                    message: message,
                    editEnabled: true,
                    onCopySelectedText: (_) async {},
                    onEditMessage: (_) {},
                    annotations: const [],
                    annotationNumbers: const {},
                    onAnnotate: (_, _) async {},
                    onSelectionAreaChanged: (_, active) {
                      hasSelection = active;
                    },
                    child: const Text(
                      word,
                      style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      Future<void> press(String name) async {
        await t.tap(find.text(name).last);
        await t.pumpAndSettle();
      }

      Future<void> select() async {
        await t.pumpAndSettle();
        final touch = await t.startGesture(t.getCenter(find.text(word)));
        await t.pump(const Duration(milliseconds: 650));
        expect(hasSelection, isTrue, reason: 'word selected on contact');
        await touch.up();
        await t.pumpAndSettle();
        expect(hasSelection, isTrue);
        expect(find.text('注释'), findsOneWidget);
        expect(find.text('复制'), findsOneWidget);
      }

      await select();
      await press('记笔记');
      expect(find.text('记入笔记'), findsOneWidget);
      expect(find.text('记笔记'), findsNothing);
      expect(find.text('注释'), findsNothing);
      await t.tap(find.byTooltip('搜索笔记'));
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField).last, '针灸');
      await t.pumpAndSettle();
      expect(hasSelection, isTrue);
      await t.tap(find.byTooltip('关闭搜索'));
      await t.pumpAndSettle();
      await t.tapAt(const Offset(15, 20));
      await t.pumpAndSettle();
      expect(hasSelection, isTrue);
      expect(await last(), isNull);
      await press('记笔记');
      await press('针灸复习');
      expect(hasSelection, isFalse);
      expect((await last())!.content, '旧内容\n$word');
      expect((await db.query('note_chat_sources')).single['source_text'], word);
      await t.pump(const Duration(seconds: 6));
      await t.pumpAndSettle();
      await select();
      final target = find.text('针灸复习');
      expect(target, findsOneWidget);
      final action = find.text('记笔记');
      expect(t.getCenter(action).dy, closeTo(t.getCenter(target).dy, 2));
      expect(t.getCenter(find.text('复制')).dx, lessThan(t.getCenter(action).dx));
      expect(t.getRect(target).right, lessThan(width));
      const shot = String.fromEnvironment('PI_NOTE_UI');
      if (shot.isNotEmpty) await writePng(t, windowKey, File('$lab/$shot/excerpt-$width.png'));
      await press('针灸复习');
      await press('错题摘录');
      expect((await last())!.title, '错题摘录');
      expect((await last())!.content, '旧内容\n$word');
      await t.pump(const Duration(seconds: 6));
      await t.pumpAndSettle();
      policy.value = {noteEditorId: false};
      await select();
      expect(find.text('记笔记'), findsNothing);
      await t.pumpWidget(const SizedBox.shrink());
    });
  }
  testWidgets('first pick, direct capture, cancel switch and undo stay in chat', (
    tester,
  ) async {
    await tester.runAsync(
      () => ConversationNotesService().run(
        {
          'operation_id': 'ex',
          'action': 'create',
          'title': '针灸复习',
          'blocks': [
            {'kind': 'paragraph', 'text': '旧内容'},
          ],
        },
        conversationId: 'chat',
        expectedAccountScope: scope,
        explicitRequest: true,
      ),
    );
    int complete = 0;
    String text = '摘录甲';
    final feedback = NoteWriteFeedback();
    addTearDown(feedback.dispose);
    var refreshes = 0;
    await tester.pumpWidget(
      MaterialApp(
        builder: (_, child) => NoteFeedbackScope(
          conversation: 'one',
          notifier: feedback,
          child: child!,
        ),
        home: Scaffold(
          appBar: AppBar(
            actions: [
              const NotebookStatusIcon(size: 22),
              NoteExcerptUndoButton(
                task: null,
                onUndone: () => refreshes++,
              ),
            ],
          ),
          body: Center(
            child: Builder(
              builder: (owner) => MessageSelectionActionCard(
                primaryLabel: '注释',
                primaryAsset: 'assets/icons/chat_annotations/comment.svg',
                onPrimaryAction: () {},
                onCopy: () {},
                noteAction: ChatExcerptAction(
                  taskId: null,
                  conversationId: 'one',
                  owner: () => owner,
                  onCaptured: () => complete++,
                  snapshot: () => (request: request(text, 'one'), start: 1, end: 4, hash: 'h'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('记笔记'));
    await tester.pumpAndSettle();
    expect(find.text('记入笔记'), findsOneWidget);
    await tester.tap(find.text('针灸复习'));
    await tester.pumpAndSettle();
    expect(complete, 1);
    expect((await last())!.content, '旧内容\n摘录甲');
    expect(find.byType(SnackBar), findsNothing);
    expect(find.byIcon(Icons.check_rounded), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
    expect(find.byIcon(Icons.check_rounded), findsNothing);
    final undo = tester.widget<IconButton>(
      find.widgetWithIcon(IconButton, Icons.undo_rounded),
    ).onPressed!;
    undo();
    undo();
    await tester.pumpAndSettle();
    expect(refreshes, 1);
    expect(find.byTooltip('撤销上次摘录'), findsNothing);
    expect((await last())!.content, '旧内容');
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(find.text('针灸复习'), findsOneWidget);
    await tester.tap(find.text('针灸复习'));
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(20, 10));
    await tester.pumpAndSettle();
    expect(complete, 1);
    text = '摘录乙';
    await tester.tap(find.text('记笔记'));
    await tester.pumpAndSettle();
    expect(complete, 2);
    expect((await last())!.content, '旧内容\n摘录乙');
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
  });
}
