import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:xiaoqi_app/pages/note_management_page.dart';
import 'package:xiaoqi_app/services/database_service.dart';
import 'package:xiaoqi_app/services/note_list_preferences.dart';
import 'package:xiaoqi_app/widgets/add_chat_note_sheet.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  final service = DatabaseService();
  late Database db;
  late int first, second;
  int? target;
  int? savedIn;

  Future<int> notebook(
    String title,
    int day, {
    int? task,
    bool pinned = false,
  }) async {
    final created = '2026-12-0${day}T12:00:00';
    final updated = '2026-12-0${9 - day}T12:00:00';
    final id = await db.insert('notebooks', {
      'name': title,
      'created_at': created,
      'updated_at': updated,
      'task_id': task,
      'is_pinned': pinned ? 1 : 0,
    });
    await db.insert('notes', {
      'title': '$title的笔记',
      'notebook_id': id,
      'created_at': created,
      'updated_at': updated,
      'is_pinned': pinned ? 1 : 0,
    });
    return id;
  }

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    target = savedIn = null;
    db = await databaseFactoryFfiNoIsolate.openDatabase(inMemoryDatabasePath);
    service.useDatabaseForTesting(db);
    await service.createForTesting(db);
    first = await notebook('数学', 1);
    second = await notebook('化学', 2);
    await notebook('置顶本', 3, pinned: true);
  });

  tearDown(() async {
    service.useDatabaseForTesting(null);
    await db.close();
  });

  Future<void> waitFor(WidgetTester t, Finder finder) async {
    for (
      var attempt = 0;
      attempt < 100 && finder.evaluate().isEmpty;
      attempt++
    ) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await t.pump(const Duration(milliseconds: 16));
    }
    expect(finder, findsWidgets);
    await t.pumpAndSettle();
  }

  Future<void> tap(WidgetTester t, Finder finder) async {
    await t.tap(finder);
    await t.pumpAndSettle();
  }

  Future<void> panel(
    WidgetTester t, {
    bool picking = false,
    bool expanded = false,
    int? initial,
    int? task,
    ValueChanged<NoteListPreferences>? onPreferencesLoaded,
    Completer<int?>? editor,
  }) async {
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AddChatNoteSheet(
            key: UniqueKey(),
            taskId: task,
            expanded: expanded,
            onPreferencesLoaded: onPreferencesLoaded,
            choosingTarget: picking,
            initialNotebookId: initial,
            onOpenNote: (note) async =>
                editor == null ? note.notebookId : await editor.future,
            onCreateNote: ({int? notebookId, int? taskId, int? bookId}) async {
              target = notebookId;
              return savedIn;
            },
            onNoteActions: (_, _) async {},
          ),
        ),
      ),
    );
    await waitFor(t, find.byTooltip(picking ? '新建笔记并记入' : '写笔记'));
  }

  testWidgets('管理页新建及编辑成功后选中对应笔记本，取消保留当前本', (t) async {
    await panel(t, initial: first);
    await tap(t, find.text(' 笔记本'));
    await waitFor(t, find.text('数学'));
    await tap(t, find.text('新建'));
    await waitFor(t, find.text('新建笔记本'));
    await t.enterText(find.byType(TextField), '地理');
    await tap(t, find.text('保存'));
    await waitFor(t, find.widgetWithText(ListTile, '地理'));
    await t.pageBack();
    await t.pumpAndSettle();
    await waitFor(t, find.byTooltip('写笔记'));
    expect(find.text('地理'), findsOneWidget);
    await tap(t, find.byTooltip('写笔记'));
    await waitFor(t, find.byTooltip('写笔记'));
    final books = await t.runAsync(() => service.queryNotebooks());
    expect(target, books!.singleWhere((b) => b.name == '地理').id);

    await panel(t);
    expect(find.text('地理'), findsOneWidget);
    await tap(t, find.text(' 笔记本'));
    await waitFor(t, find.widgetWithText(ListTile, '地理'));
    // Creating a notebook moves the older entry beyond the first tablet page.
    await t.scrollUntilVisible(
      find.text('化学'),
      180,
      scrollable: find.descendant(
        of: find.byType(ListView),
        matching: find.byType(Scrollable),
      ),
    );
    await t.pumpAndSettle();
    await t.longPress(find.text('化学'));
    await t.pumpAndSettle();
    await tap(t, find.text('编辑'));
    await waitFor(t, find.text('编辑笔记本'));
    await t.enterText(find.byType(TextField), '有机化学');
    await tap(t, find.text('保存'));
    await waitFor(t, find.widgetWithText(ListTile, '有机化学'));
    await tap(t, find.text('新建'));
    await waitFor(t, find.text('新建笔记本'));
    await tap(t, find.byTooltip('关闭'));
    await waitFor(t, find.widgetWithText(ListTile, '有机化学'));
    await t.pageBack();
    await t.pumpAndSettle();
    await waitFor(t, find.byTooltip('写笔记'));
    expect(find.text('有机化学'), findsOneWidget);
    expect(find.text('化学的笔记'), findsOneWidget);
    expect(find.text('数学的笔记'), findsNothing);
  });

  testWidgets('展开后长按封面编辑成功，收起重开仍指向该本', (t) async {
    final loaded = <NoteListPreferences>[];
    await panel(
      t,
      initial: first,
      expanded: true,
      onPreferencesLoaded: loaded.add,
    );
    await t.longPress(find.text('化学'));
    await t.pumpAndSettle();
    await tap(t, find.text('编辑'));
    await waitFor(t, find.text('编辑笔记本'));
    await t.enterText(find.byType(TextField), '化学实验');
    await tap(t, find.text('保存'));
    await waitFor(t, find.text('化学的笔记'));
    expect(find.text('数学的笔记'), findsNothing);
    expect(loaded, hasLength(1));
    expect(loaded.single.notebook, second);
    await panel(
      t,
      picking: true,
      initial: first,
      onPreferencesLoaded: loaded.add,
    );
    expect(loaded, hasLength(1));
    await panel(t);
    expect(find.text('化学实验'), findsOneWidget);
    await tap(t, find.byTooltip('写笔记'));
    await waitFor(t, find.byTooltip('写笔记'));
    expect(target, second);
  });

  testWidgets(
    'reopen viewed notebook, isolate picker, and explicitly write to default from All',
    (t) async {
      await panel(t);
      await tap(t, find.text('数学的笔记'));
      await waitFor(t, find.text('数学'));
      await panel(t);
      expect(find.text('化学的笔记'), findsNothing);
      await tap(t, find.byTooltip('写笔记'));
      await waitFor(t, find.byTooltip('写笔记'));
      expect(target, first);
      await panel(t, picking: true, initial: second);
      expect(find.text('化学的笔记'), findsOneWidget);
      await tap(t, find.text('化学的笔记'));
      await panel(t);
      expect(find.text('数学的笔记'), findsOneWidget);
      await tap(t, find.text('数学'));
      await tap(t, find.text('全部笔记'));
      await panel(t);
      expect(find.text('化学的笔记'), findsOneWidget);
      savedIn = second;
      await tap(t, find.byTooltip('写笔记'));
      await waitFor(t, find.byTooltip('写笔记'));
      expect(target, 1);
      await panel(t);
      expect(find.text('化学的笔记'), findsOneWidget);
      expect(find.text('数学的笔记'), findsNothing);
    },
  );

  testWidgets('remember the open notebook before the editor returns', (
    t,
  ) async {
    final editor = Completer<int?>();
    await panel(t, editor: editor);
    await tap(t, find.text('化学的笔记'));
    expect(editor.isCompleted, isFalse);
    await panel(t);
    expect(find.text('化学的笔记'), findsOneWidget);
    expect(find.text('数学的笔记'), findsNothing);
    editor.complete(second);
    await t.pumpAndSettle();
  });

  testWidgets(
    'explicit All uses the task default and never the global fallback',
    (t) async {
      final fixture = (await t.runAsync(() async {
        final scope = await DatabaseService.currentPrivateNoteScope();
        final task = await db.insert('learning_tasks', {
          'scope': scope,
          'title': '物理',
        });
        final active = await notebook('力学', 4, task: task);
        final pinned = await notebook('光学', 5, task: task, pinned: true);
        return (task: task, active: active, pinned: pinned);
      }))!;
      final loaded = <NoteListPreferences>[];
      await panel(t, task: fixture.task, onPreferencesLoaded: loaded.add);
      expect(loaded.single.taskId, fixture.task);
      expect(loaded.single.bookId, isNull);
      await tap(t, find.text('全部笔记'));
      await tap(t, find.text('光学'));
      await panel(t, task: fixture.task);
      expect(find.text('力学的笔记'), findsNothing);
      await tap(t, find.text('光学'));
      await tap(t, find.text('全部笔记'));
      await tap(t, find.byTooltip('写笔记'));
      await waitFor(t, find.byTooltip('写笔记'));
      expect(target, fixture.active);
      await t.runAsync(() async {
        await db.insert('notebook_targets', {
          'scope': await DatabaseService.currentPrivateNoteScope(),
          'task_id': fixture.task,
          'conversation': '',
          'notebook_id': fixture.pinned,
        });
      });
      await panel(t, task: fixture.task);
      await tap(t, find.byTooltip('写笔记'));
      await waitFor(t, find.byTooltip('写笔记'));
      expect(target, fixture.pinned);
      await panel(t);
      expect(find.text('全部笔记'), findsOneWidget);
    },
  );

  testWidgets(
    'lost notebook requires a new choice, cancel never creates a note',
    (t) async {
      await panel(t);
      await tap(t, find.text('全部笔记'));
      await tap(t, find.text('化学'));
      await t.runAsync(() => service.setNotebooksArchived([second], true));
      await panel(t);
      expect(find.text('重新选择笔记本'), findsOneWidget);
      await tap(t, find.byTooltip('写笔记'));
      await waitFor(t, find.text('原笔记本不可用，请重新选择'));
      await tap(t, find.byType(CloseButton));
      await waitFor(t, find.byTooltip('写笔记'));
      expect(target, isNull);
      await tap(t, find.byTooltip('写笔记'));
      await waitFor(t, find.text('原笔记本不可用，请重新选择'));
      await tap(t, find.text('数学'));
      await waitFor(t, find.byTooltip('写笔记'));
      expect(target, first);
    },
  );

  for (final expanded in [false, true]) {
    testWidgets(
      'one creation row toggles independently and keeps pins (expanded=$expanded)',
      (t) async {
        t.view.devicePixelRatio = 1;
        t.view.physicalSize = const Size(360, 804);
        addTearDown(t.view.reset);
        await panel(t, expanded: expanded);
        void before(String a, String b) => expect(
          t.getTopLeft(find.text(a)).dy,
          lessThan(t.getTopLeft(find.text(b)).dy),
        );
        var current = NoteListOrder.updated;
        Future<void> toggle({required bool books}) async {
          await tap(t, find.byTooltip(books ? '排序' : '笔记排序'));
          final rows = find.byType(PopupMenuItem<NoteListOrder>);
          expect(rows, findsNWidgets(3));
          final item = find.descendant(of: rows, matching: find.text('创建时间'));
          expect(item, findsOneWidget);
          if (current.byCreation) {
            expect(
              find.descendant(of: rows, matching: find.text(current.direction)),
              findsOneWidget,
            );
          }
          await tap(t, item);
          expect(rows, findsNothing);
        }

        for (final newest in [true, false, true]) {
          final next = newest ? NoteListOrder.newest : NoteListOrder.oldest;
          final a = newest ? '化学' : '数学';
          final b = newest ? '数学' : '化学';
          await toggle(books: false);
          before('置顶本的笔记', '$a的笔记');
          before('$a的笔记', '$b的笔记');
          final prefs = await t.runAsync(() => NoteListPreferences.load());
          expect(prefs!.notes, next);
          expect(prefs.books, current);
          await tap(t, find.text(expanded ? '全部' : ' 笔记本'));
          await waitFor(t, find.widgetWithText(ListTile, '置顶本'));
          await toggle(books: true);
          await waitFor(t, find.widgetWithText(ListTile, '置顶本'));
          before('置顶本', '默认笔记本');
          before(a, b);
          await t.pageBack();
          await t.pumpAndSettle();
          await waitFor(t, find.byTooltip('写笔记'));
          await panel(t, expanded: expanded);
          before('$a的笔记', '$b的笔记');
          final restored = await t.runAsync(() => NoteListPreferences.load());
          expect(restored!.books, next);
          expect(restored.notes, next);
          current = next;
        }
        await tap(t, find.byTooltip('笔记排序'));
        await t.binding.handlePopRoute();
        await t.pumpAndSettle();
        before('化学的笔记', '数学的笔记');
        await tap(t, find.byTooltip('笔记排序'));
        await tap(t, find.text('最近编辑'));
        before('数学的笔记', '化学的笔记');
        final restored = await t.runAsync(() => NoteListPreferences.load());
        expect(restored!.books, NoteListOrder.newest);
        expect(restored.notes, NoteListOrder.updated);
      },
    );
  }

  testWidgets('the list menu no longer offers manual references', (t) async {
    await t.pumpWidget(const MaterialApp(home: NoteManagementPage()));
    await waitFor(t, find.byTooltip('笔记操作'));
    await tap(t, find.byTooltip('笔记操作').first);
    expect(find.text('来源与引用'), findsNothing);
    expect(find.text('移动到其他笔记本'), findsOneWidget);
    expect(find.text('移入回收站'), findsOneWidget);
  });

  test(
    'browser preferences do not cross task, book, or account boundaries',
    () async {
      final task = (await NoteListPreferences.load(taskId: 7))!;
      final saving = task.select(second);
      expect((await NoteListPreferences.load(taskId: 7))!.notebook, second);
      await saving;
      expect((await NoteListPreferences.load(taskId: 8))!.notebook, isNull);
      final book = (await NoteListPreferences.load(bookId: 7))!;
      expect(book.bookId, 7);
      expect(book.taskId, isNull);
      expect(book.notebook, isNull);
      expect((await NoteListPreferences.load())!.notebook, isNull);
      FlutterSecureStorage.setMockInitialValues({
        'xiaoqi.auth.method.v1': 'email',
        'xiaoqi.capabilities.device_token.v1': 'fixture-only',
        'xiaoqi.auth.email.v1': 'second@test.invalid',
      });
      expect((await NoteListPreferences.load(taskId: 7))!.notebook, isNull);
      expect(await db.query('notebook_targets'), isEmpty);
      expect(await db.query('note_capture_targets'), isEmpty);
    },
  );
}
