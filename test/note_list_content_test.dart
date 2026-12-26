import 'dart:convert';

import 'package:flutter/material.dart';

import 'package:xiaoqi_app/features/capabilities/presentation/official_tool_scope.dart';
import 'package:flutter_quill/flutter_quill.dart'
    show FlutterQuillLocalizations, QuillEditor;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:xiaoqi_app/models/note_attachment.dart';
import 'package:xiaoqi_app/pages/note_editor_page.dart';
import 'package:xiaoqi_app/pages/note_management_page.dart';
import 'package:xiaoqi_app/services/database_service.dart';
import 'package:xiaoqi_app/services/note_editor_backend.dart';
import 'package:xiaoqi_app/services/note_list_preferences.dart';
import 'package:xiaoqi_app/widgets/learning_glyph.dart';
import 'package:xiaoqi_app/widgets/note_editor_canvas.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  final service = DatabaseService();
  late Database db;
  const stamp = '2026-12-08T00:00:00';

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    db = await databaseFactoryFfiNoIsolate.openDatabase(inMemoryDatabasePath);
    service.useDatabaseForTesting(db);
    await service.createForTesting(db);
  });

  tearDown(() async {
    service.useDatabaseForTesting(null);
    await db.close();
  });

  Future<int> seed({
    String title = '',
    String body = '',
    String delta = '',
    int? notebookId,
  }) => db.insert('notes', {
    'notebook_id': ?notebookId,
    'title': title,
    'content': body,
    'content_delta': delta,
    'created_at': stamp,
    'updated_at': stamp,
  });

  Future<void> waitFor(WidgetTester tester, Finder finder) async {
    for (var i = 0; i < 100 && finder.evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(finder, findsWidgets);
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  final titleField = find.byWidgetPredicate(
    (widget) => widget is TextField && widget.decoration?.hintText == '标题',
  );

  Future<void> openEditor(
    WidgetTester tester,
    int? id, {
    int? notebookId,
    NoteListPreferences? browser,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: const [FlutterQuillLocalizations.delegate],
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => NoteEditorPage(
                  noteId: id,
                  notebookId: notebookId,
                  browserPreferences: browser,
                ),
              ),
            ),
            child: const Text('打开笔记'),
          ),
        ),
      ),
    );
    await tap(tester, find.text('打开笔记'));
    await waitFor(tester, titleField);
  }

  Future<void> leaveEditor(WidgetTester tester) async {
    await tap(tester, find.byTooltip('返回笔记列表'));
    await waitFor(tester, find.text('打开笔记'));
    expect(titleField, findsNothing);
  }

  testWidgets('新稿首次保存与移动后无需退出编辑器就记住目标本，空稿不改变记忆', (tester) async {
    final prefs = (await tester.runAsync(() => NoteListPreferences.load()))!;
    final source = (await tester.runAsync(
      () => service.createNotebook(name: '物理'),
    ))!;
    final destination = (await tester.runAsync(
      () => service.createNotebook(name: '实验'),
    ))!;
    await prefs.select(null);
    await openEditor(tester, null, notebookId: source, browser: prefs);
    expect(prefs.notebook, 0);
    await tester.enterText(titleField, '加速度');
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(prefs.notebook, source);
    await tap(tester, find.byTooltip('更多'));
    await tap(tester, find.text('移动到笔记本'));
    await waitFor(tester, find.widgetWithText(ListTile, '实验'));
    await tap(tester, find.widgetWithText(ListTile, '实验'));
    await waitFor(tester, find.textContaining('   |   实验'));
    expect(prefs.notebook, destination);
    expect(titleField, findsOneWidget);
    expect(
      (await tester.runAsync(service.queryAllNotes))!.single.notebookId,
      destination,
    );
    await leaveEditor(tester);
  });

  testWidgets('直达已有任务笔记只更新对应任务的选本记忆', (tester) async {
    final data = (await tester.runAsync(() async {
      final task = await db.insert('learning_tasks', {
        'scope': await DatabaseService.currentPrivateNoteScope(),
        'title': '评估流程',
      });
      final notebook = await db.insert('notebooks', {
        'name': '阅读记录',
        'task_id': task,
        'created_at': stamp,
        'updated_at': stamp,
      });
      final id = await seed(title: '任务笔记', notebookId: notebook);
      return (task: task, notebook: notebook, id: id);
    }))!;
    final home = (await tester.runAsync(() => NoteListPreferences.load()))!;
    final scoped = (await tester.runAsync(
      () => NoteListPreferences.load(taskId: data.task),
    ))!;
    await home.select(null);
    await openEditor(tester, data.id);
    expect(scoped.notebook, data.notebook);
    expect(home.notebook, 0);
    await leaveEditor(tester);
  });

  testWidgets('标题保留前导空格，暂时清空可以接着写，清空退出能恢复最后一版', (tester) async {
    await openEditor(tester, null);
    const title = '  \u3000 得到的';
    await tester.enterText(titleField, title);
    await leaveEditor(tester);
    final saved = (await tester.runAsync(service.queryAllNotes))!.single;
    expect(saved.title, title);
    expect(noteListText(saved).title, '得到的');
    await openEditor(tester, saved.id);
    expect(tester.widget<TextField>(titleField).controller!.text, title);
    await tester.enterText(titleField, '');
    await tester.pump(const Duration(seconds: 1));
    expect((await tester.runAsync(service.queryAllNotes))!.single.title, title);
    await tester.enterText(titleField, '  再写一点');
    await leaveEditor(tester);
    expect((await tester.runAsync(service.queryAllNotes))!.single.title, '  再写一点');
    await openEditor(tester, saved.id);
    await tester.enterText(titleField, ' \u3000\u200B');
    await leaveEditor(tester);
    expect(await tester.runAsync(service.queryAllNotes), isEmpty);
    expect((await tester.runAsync(service.queryDeletedNotes))!.single.title, '  再写一点');
    await tester.runAsync(() => service.restoreNotes([saved.id!]));
    expect((await tester.runAsync(service.queryAllNotes))!.single.title, '  再写一点');
  });

  testWidgets('新稿只输入空格再退出不落库，正文有内容的笔记可以单独清空标题', (tester) async {
    await openEditor(tester, null);
    await tester.enterText(titleField, '　 ');
    await leaveEditor(tester);
    expect(await tester.runAsync(() => db.query('notes')), isEmpty);
    final id = await tester.runAsync(() => seed(title: '原题', body: '正文仍在'));
    await openEditor(tester, id);
    await tester.enterText(titleField, '');
    await leaveEditor(tester);
    final saved = (await tester.runAsync(service.queryAllNotes))!.single;
    expect(saved.title, isEmpty);
    expect(saved.content, contains('正文仍在'));
  });

  testWidgets('删除最后一个内嵌文件后退出，恢复保留文件记录和正文引用', (tester) async {
    const file = NoteAttachment(
      name: '复习资料.pdf',
      relativePath: 'note_attachments/editor_abc/resource.pdf',
      kind: 'file',
      isInline: true,
      position: 0,
      createdAt: stamp,
    );
    final delta = jsonEncode([
      attachmentBlock(file),
      {'insert': '\n'},
    ]);
    final id = (await tester.runAsync(() async {
      final noteId = await seed(delta: delta);
      await db.insert('note_attachments', file.toMap(forNoteId: noteId));
      return noteId;
    }))!;
    await openEditor(tester, id);
    final canvas = tester.widget<NoteEditorCanvas>(find.byType(NoteEditorCanvas));
    canvas.controller.replaceText(0, 1, '', const TextSelection.collapsed(offset: 0));
    await tester.pump(const Duration(seconds: 1));
    await leaveEditor(tester);
    await tester.runAsync(() async {
      expect(await service.queryAllNotes(), isEmpty);
      expect((await service.queryDeletedNotes()).single.id, id);
      await service.restoreNotes([id]);
      expect((await service.queryAllNotes()).single.contentDelta, delta);
      final files = await service.queryNoteAttachments(id);
      expect(files.single.relativePath, file.relativePath);
    });
  });

  testWidgets('新稿已自动保存再清空退出，不留下未命名笔记', (tester) async {
    await openEditor(tester, null);
    await tester.enterText(titleField, '暂存内容');
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    final saved = await tester.runAsync(service.queryAllNotes);
    expect(saved!.single.title, '暂存内容');
    await tester.enterText(titleField, '');
    await leaveEditor(tester);
    expect(await tester.runAsync(service.queryAllNotes), isEmpty);
    expect((await tester.runAsync(service.queryDeletedNotes))!.single.title, '暂存内容');
  });

  testWidgets('自动保存失败后清空退出，可回收最后成功保存的内容', (tester) async {
    final id = await tester.runAsync(() async {
      final noteId = await seed(title: '原内容');
      await db.execute(
        '''CREATE TRIGGER fail_editor_save BEFORE UPDATE OF title ON notes
        BEGIN SELECT RAISE(ABORT, 'injected failure'); END''',
      );
      return noteId;
    });
    await openEditor(tester, id);
    await tester.enterText(titleField, '保存会失败');
    await tester.pump(const Duration(seconds: 1));
    await waitFor(tester, find.text('重试'));
    await tester.runAsync(() => db.execute('DROP TRIGGER fail_editor_save'));
    await tester.enterText(titleField, '');
    await leaveEditor(tester);
    expect((await tester.runAsync(service.queryDeletedNotes))!.single.title, '原内容');
  });

  testWidgets('空稿冲突时允许重新载入，不提供不会产生副本的另存操作', (tester) async {
    final id = await tester.runAsync(() => seed(title: '原内容'));
    await openEditor(tester, id);
    await tester.enterText(titleField, '');
    await tester.runAsync(() => db.update(
      'notes',
      {'title': '另一窗口写入', 'updated_at': '2026-12-26T00:00:00'},
      where: 'id=?',
      whereArgs: [id],
    ));
    await tap(tester, find.byTooltip('返回笔记列表'));
    await waitFor(tester, find.text('重新载入'));
    expect(find.textContaining('另存'), findsNothing);
    await tap(tester, find.text('重新载入'));
    await waitFor(tester, find.text('另一窗口写入'));
    await leaveEditor(tester);
    expect((await tester.runAsync(service.queryAllNotes))!.single.title, '另一窗口写入');
    expect(await tester.runAsync(service.queryDeletedNotes), isEmpty);
  });

  test('清空时发现其他写入，保留较新的内容并回滚回收批次', () async {
    final id = await seed(title: '旧标题');
    final session = await NoteEditorSession.openEditor(noteId: id);
    await db.update(
      'notes',
      {'title': '刚补充的内容', 'updated_at': '2026-12-26T00:00:00'},
      where: 'id=?',
      whereArgs: [id],
    );
    await expectLater(session.recycleClearedDraft(), throwsStateError);
    await session.close();
    expect((await service.queryAllNotes()).single.title, '刚补充的内容');
    expect(await db.query('note_recycle_batches'), isEmpty);
  });

  void expectRed(String label) {
    final text = find.text(label).evaluate().single.widget as Text;
    expect(text.style?.color, Colors.red.shade800);
  }

  test(
    'recycle rolls back an entire stale batch and respects account boundaries',
    () async {
      final own = await seed(title: '自己的');
      final other = await seed(title: '另一账号');
      await db.update(
        'notes',
        {'private_account_scope': 'other-account'},
        where: 'id=?',
        whereArgs: [other],
      );
      await expectLater(
        service.softDeleteNotes([own, other]),
        throwsStateError,
      );
      expect((await db.query('notes', where: 'is_deleted=1')), isEmpty);
      expect(await db.query('note_recycle_batches'), isEmpty);
      expect(await db.query('note_recycle_items'), isEmpty);
      final ids = [own];
      final batch = db.batch();
      for (int i = 0; i < 400; i++) {
        batch.insert('notes', {
          'title': '第$i条',
          'created_at': stamp,
          'updated_at': stamp,
        });
      }
      ids.addAll((await batch.commit()).cast<int>());
      await expectLater(
        service.softDeleteNotes([...ids, -1]),
        throwsStateError,
      );
      expect(await service.queryDeletedNotes(), isEmpty);
      expect(await db.query('note_recycle_batches'), isEmpty);
      expect(await service.softDeleteNotes([...ids, own]), ids.length);
      expect(await db.query('note_recycle_batches'), hasLength(1));
      expect(await db.query('note_recycle_items'), hasLength(ids.length));
      await service.restoreNotes(ids);
      expect(await service.queryAllNotes(), hasLength(ids.length));
      expect(await db.query('note_recycle_items'), isEmpty);
      await service.permanentlyDeleteNotes([own]);
      expect(await service.getNoteById(own), isNotNull);
    },
  );

  testWidgets(
    'search plus notebook filter recycles only 8 matches out of 100',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(320, 720));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final book = (await tester.runAsync(() async {
        final book = await service.createNotebook(name: '摘录');
        final batch = db.batch();
        for (int i = 0; i < 100; i++) {
          batch.insert('notes', {
            'title': i < 9 ? '读书$i' : '无关$i',
            'notebook_id': i == 8 ? 1 : book,
            'created_at': stamp,
            'updated_at': stamp,
          });
        }
        await batch.commit();
        return book;
      }))!;
      await tester.pumpWidget(
        MaterialApp(home: NoteManagementPage(initialNotebookId: book)),
      );
      await waitFor(tester, find.text('无关99'));
      await tap(tester, find.byTooltip('搜索笔记'));
      await tester.enterText(find.byType(TextField), '读书');
      await tester.pumpAndSettle();
      await tap(tester, find.byTooltip('笔记操作').first);
      expect(find.text('编辑'), findsNothing);
      expectRed('移入回收站');
      await tap(tester, find.text('选择'));
      await waitFor(tester, find.text('已选 1'));
      expectRed('移入回收站');
      await tap(tester, find.text('全选'));
      expect(find.text('已选 8'), findsOneWidget);
      expectRed('清空');
      await tap(tester, find.text('清空'));
      expect(find.text('将搜索到的 8 条笔记移入回收站？'), findsOneWidget);
      final dialog = find.byType(AlertDialog);
      final actions = find.descendant(
        of: dialog,
        matching: find.byType(InkWell),
      );
      final buttons = tester.widgetList<InkWell>(actions);
      expect(buttons, hasLength(2));
      for (final button in buttons) {
        expect(button.splashFactory, NoSplash.splashFactory);
        expect(
          button.overlayColor?.resolve({WidgetState.pressed}),
          Colors.transparent,
        );
      }
      await tap(tester, find.descendant(of: dialog, matching: find.text('取消')));
      expect(find.text('已选 8'), findsOneWidget);
      expect(await tester.runAsync(service.queryDeletedNotes), isEmpty);
      await tap(tester, find.text('清空'));
      await tap(
        tester,
        find.descendant(of: dialog, matching: find.text('移入回收站')),
      );
      await waitFor(tester, find.text('没有找到笔记'));
      await tester.runAsync(() async {
        final deleted = await service.queryDeletedNotes();
        expect(
          deleted.map((n) => n.title),
          unorderedEquals(List.generate(8, (i) => '读书$i')),
        );
        final active = await service.queryAllNotes();
        expect(active, hasLength(92));
        expect(active.map((n) => n.title), contains('读书8'));
        await service.restoreNotes(deleted.map((n) => n.id!));
        expect(await service.queryAllNotes(), hasLength(100));
      });
    },
  );

  testWidgets(
    'partial selection recycles only checked notes and keeps notebook editing',
    (tester) async {
      await tester.runAsync(() async {
        final id = await service.createNotebook(name: '可编辑的本子');
        await seed(title: '保留', notebookId: id);
        await seed(title: '选中', notebookId: id);
      });
      await tester.pumpWidget(const MaterialApp(home: NoteManagementPage()));
      await waitFor(tester, find.text('选中'));
      await tester.longPress(find.text('选中'));
      await tester.pumpAndSettle();
      await tap(tester, find.text('选择'));
      await waitFor(tester, find.text('已选 1'));
      await tap(tester, find.text('移入回收站'));
      expect(find.text('将选中的 1 条笔记移入回收站？'), findsOneWidget);
      await tap(
        tester,
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('移入回收站'),
        ),
      );
      await waitFor(tester, find.byTooltip('笔记操作'));
      await tester.runAsync(() async {
        expect((await service.queryDeletedNotes()).single.title, '选中');
        expect((await service.queryAllNotes()).single.title, '保留');
      });
      await tester.longPress(find.text('可编辑的本子').first);
      await tester.pumpAndSettle();
      expect(find.text('编辑'), findsOneWidget);
      expectRed('移入回收站');
      await tap(tester, find.text('编辑'));
      await waitFor(tester, find.text('编辑笔记本'));
    },
  );

  testWidgets(
    'failed recycle keeps the selection for retry, then restores from trash',
    (tester) async {
      await tester.runAsync(() async {
        await seed(title: '甲');
        await seed(title: '乙');
        await db.execute(
          '''CREATE TRIGGER fail_recycle BEFORE INSERT ON note_recycle_items
          BEGIN SELECT RAISE(ABORT, 'injected failure'); END''',
        );
      });
      await tester.pumpWidget(const MaterialApp(home: NoteManagementPage()));
      await waitFor(tester, find.text('乙'));
      await tester.longPress(find.text('乙'));
      await tester.pumpAndSettle();
      await tap(tester, find.text('选择'));
      await waitFor(tester, find.text('已选 1'));
      await tap(tester, find.text('全选'));
      await tap(tester, find.text('清空'));
      await tap(tester, find.text('移入回收站'));
      await waitFor(tester, find.text('操作未完成，请重试'));
      expect(find.text('已选 2'), findsOneWidget);
      await tester.runAsync(() async {
        expect(await service.queryDeletedNotes(), isEmpty);
        await db.execute('DROP TRIGGER fail_recycle');
      });
      await tap(tester, find.text('清空'));
      await tap(tester, find.text('移入回收站'));
      await waitFor(tester, find.text('还没有笔记'));
      await tap(tester, find.text('全部'));
      await tap(tester, find.text('回收站'));
      await waitFor(tester, find.text('乙'));
      final row = find.ancestor(
        of: find.text('乙'),
        matching: find.byType(ListTile),
      );
      await tap(
        tester,
        find.descendant(
          of: row,
          matching: find.byType(PopupMenuButton<String>),
        ),
      );
      expectRed('彻底删除');
      await tap(tester, find.text('恢复'));
      await waitFor(tester, find.text('甲'));
      await tester.runAsync(() async {
        expect((await service.queryDeletedNotes()).single.title, '甲');
        expect((await service.queryAllNotes()).single.title, '乙');
      });
    },
  );

  for (final width in [320.0, 360.0, 800.0]) {
    testWidgets('笔记操作垂直居中，工具栏和空白媒体适配 $width dp', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width, 900);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final phone = width < 600;
      await tester.runAsync(() => seed(title: '示例笔记', body: '第一段'));
      await tester.pumpWidget(
        const MaterialApp(
          localizationsDelegates: [FlutterQuillLocalizations.delegate],
          home: NoteManagementPage(),
        ),
      );
      await waitFor(tester, find.text('示例笔记'));
      final more = find.descendant(
        of: find.byTooltip('笔记操作'),
        matching: find.byType(LearningGlyph),
      );
      final entry = find
          .ancestor(of: find.text('示例笔记'), matching: find.byType(InkWell))
          .first;
      expect(
        tester.getCenter(more).dy,
        closeTo(tester.getCenter(entry).dy, .5),
      );
      await tap(tester, find.text('示例笔记'));
      final title = find.byWidgetPredicate(
        (widget) => widget is TextField && widget.decoration?.hintText == '标题',
      );
      await waitFor(tester, title);
      final titleField = tester.widget<TextField>(title);
      expect(titleField.style?.fontSize, 26);
      expect(
        titleField.style?.fontSize,
        tester.widget<QuillEditor>(find.byType(QuillEditor).first)
            .config.customStyles?.h1?.style.fontSize,
      );
      expect(titleField.controller?.text, '示例笔记');
      expect(tester.getTopLeft(title).dx, closeTo(phone ? 18 : 44, .5));
      final back = find.byTooltip('返回笔记列表');
      expect(tester.getCenter(back).dx, closeTo(phone ? 30 : 56, .5));
      expect(tester.getSize(back), const Size.square(48));
      final add=find.bySemanticsLabel('添加');
      expect(add,findsNothing);
      Future<void> openAdd() async {
        final editor=find.byType(QuillEditor).first;
        await tester.pumpAndSettle();
        await tester.tapAt(Offset(tester.getTopLeft(title).dx+18,
            tester.getTopLeft(editor).dy+17));
        await tester.pumpAndSettle();
        tester.view.viewInsets=const FakeViewPadding(bottom:240);
        await tester.pumpAndSettle();
        expect(tester.getSize(add).width,48);
        expect(tester.getCenter(add).dx,tester.getCenter(find.byTooltip('更多')).dx);
        expect(tester.getCenter(find.bySemanticsLabel('绘图')).dx,tester.getCenter(back).dx);
        await tap(tester,add);
        tester.view.viewInsets=FakeViewPadding.zero;
        await tester.pumpAndSettle();
      }
      addTearDown(tester.view.resetViewInsets);
      await openAdd();
      await tap(tester,find.text('图片'));
      final media = find.byKey(const ValueKey('media-surface'));
      await waitFor(tester, media);
      expect(tester.getSize(media).height, phone ? 122 : 152);
      expect(
        tester.getTopLeft(media).dx,
        closeTo(tester.getTopLeft(title).dx, .5),
      );
      await tap(tester, find.text('添加图片'));
      expect(find.text('上传图像'), findsOneWidget);
      expect(find.text('从资料空间中选择'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('上传图像'), findsNothing);
      expect(find.text('添加图片'), findsOneWidget);
      await openAdd();
      await tap(tester, find.text('可视化'));
      expect(find.text('描述要生成的可视化内容'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    });
  }

  testWidgets(
    'disabled editor preserves rich viewing and export without a new note',
    (tester) async {
      final id = await tester.runAsync(
        () => seed(
          title: '保留的笔记',
          body: '原有内容',
          delta: jsonEncode([
            {'insert': '原有内容\n'},
          ]),
        ),
      );
      final policy = ValueNotifier({
        ...officialToolDefaults,
        noteEditorId: false,
      });
      await tester.pumpWidget(
        OfficialToolScope(
          notifier: policy,
          child: const MaterialApp(
            localizationsDelegates: [FlutterQuillLocalizations.delegate],
            home: NoteManagementPage(),
          ),
        ),
      );
      await waitFor(tester, find.text('保留的笔记'));
      expect(find.byTooltip('写笔记'), findsNothing);
      expect(find.byTooltip('笔记操作'), findsNothing);
      await tap(tester, find.text('保留的笔记'));
      await waitFor(tester, find.text('导出 PDF'));
      final title = find.descendant(
        of: find.byType(NoteEditorPage),
        matching: find.byType(TextField),
      );
      expect(tester.widget<TextField>(title.first).readOnly, isTrue);
      final canvas = find.byType(NoteEditorCanvas);
      expect(
        tester.widget<NoteEditorCanvas>(canvas).controller.readOnly,
        isTrue,
      );
      expect(
        tester
            .widget<NoteEditorCanvas>(canvas)
            .controller
            .document
            .toPlainText(),
        contains('原有内容'),
      );
      policy.value = officialToolDefaults;
      await tester.pumpAndSettle();
      expect(
        tester.widget<NoteEditorCanvas>(canvas).controller.readOnly,
        isFalse,
      );
      policy.value = {...officialToolDefaults, noteEditorId: false};
      await tester.pumpAndSettle();
      expect(find.text('导出 PDF'), findsOneWidget);
      final rows = await tester.runAsync(() => db.query('notes'));
      expect(rows!.single['id'], id);
      expect(rows.single['content'], '原有内容');
    },
  );

  testWidgets('tapping a text note still opens the editor', (tester) async {
    await tester.runAsync(() => seed(title: '可以编辑'));
    await tester.pumpWidget(
      const MaterialApp(
        localizationsDelegates: [FlutterQuillLocalizations.delegate],
        home: NoteManagementPage(),
      ),
    );
    await waitFor(tester, find.text('可以编辑'));
    await tap(tester, find.text('可以编辑'));
    await waitFor(tester, find.byType(NoteEditorPage));
  });

  test(
    'flush and close an editor with only whitespace without inserting',
    () async {
      final editor = await NoteEditorSession.openEditor();
      await editor.saveDraft(
        editSeq: 1,
        title: '\u3000\u200B',
        paperJson: '{"v":1,"titleColor":4282681343}',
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
    '旧空稿忽略历史内嵌文件，保留独立附件与格式损坏的笔记',
    () async {
      final empty = await seed();
      final pinned = await seed();
      await db.update('notes', {'is_pinned': 1}, where: 'id=?', whereArgs: [pinned]);
      final attached = await seed();
      final damaged = await seed();
      for (final id in [empty, attached]) {
        await db.insert('note_attachments', {
          'note_id': id,
          'name': '文档.pdf',
          'relative_path': 'note_attachments/$id.pdf',
          'is_inline': id == empty ? 1 : 0,
          'created_at': stamp,
        });
      }
      await db.update(
        'notes',
        {'paper_json': '{"v":1,"ink":"unknown"}'},
        where: 'id=?',
        whereArgs: [damaged],
      );
      final notes = await service.queryAllNotes();
      expect(notes.map((note) => note.id), unorderedEquals([attached, damaged]));
      expect((await service.queryNoteAttachments(empty)).single.isInline, isTrue);
      expect((await service.getNoteById(pinned))!.isPinned, isTrue);
      expect((await service.queryNotebooks()).single.noteCount, 2);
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
