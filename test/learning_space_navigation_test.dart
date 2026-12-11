import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:receive_sharing_intent/receive_sharing_intent.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:xiaoqi_app/features/ai_study_annotation/data/ai_conversation_history.dart';
import 'package:xiaoqi_app/features/capabilities/data/capability_cloud_sync.dart';
import 'package:xiaoqi_app/models/book_recognition.dart';
import 'package:xiaoqi_app/pages/home_page.dart';
import 'package:xiaoqi_app/pages/learning_material_library_page.dart';
import 'package:xiaoqi_app/services/book_library_service.dart';
import 'package:xiaoqi_app/services/database_service.dart';
import 'package:xiaoqi_app/services/learning_space_store.dart';
import 'package:xiaoqi_app/services/reader_pagination_preferences.dart';
import 'package:xiaoqi_app/widgets/book_cover.dart';
import 'package:xiaoqi_app/widgets/reading_space_sidebar.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  testWidgets('sidebar scrolls both task groups inside a fixed region', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    await tester.binding.setSurfaceSize(const Size(360, 780));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final setup = (await tester.runAsync(() async {
      final db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
      DatabaseService().useDatabaseForTesting(db);
      await DatabaseService().createForTesting(db);
      final store = await LearningSpaceStore.open();
      final library = BookLibraryService();
      for (var index = 1; index <= 9; index++) {
        await store.createTask('主题 $index');
      }
      final oldTask = (await store.tasks()).last;
      final readingId = await library.saveBook(BookRecord(title: '阅读原书'));
      await store.setReadingTask(readingId);
      final history = AiConversationHistoryService();
      final record = AiConversationRecord.empty(learningTaskId: oldTask.id)
          .copyWith(
            title: '旧任务历史',
            nodes: [
              AiConversationMessage(
                text: '保留这条历史',
                isUser: true,
                createdAt: DateTime(2026, 12, 7),
              ),
            ],
          );
      await history.save(record);
      return (
        db: db,
        store: store,
        library: library,
        history: history,
        oldTask: oldTask,
        readingId: readingId,
        record: record,
      );
    }))!;
    addTearDown(() async {
      DatabaseService().useDatabaseForTesting(null);
      await setup.db.close();
    });
    AiConversationRecord? opened;
    final sidebarImage = GlobalKey();
    Widget sidebar(int account) => MaterialApp(
      home: RepaintBoundary(
        key: sidebarImage,
        child: Align(
          alignment: Alignment.centerLeft,
          child: SizedBox(
            width: 300,
            child: ReadingSpaceSidebar(
              key: ValueKey(account),
              onNewConversation: () {},
              onOpenBook: (_) {},
              onOpenConversation: (record) => opened = record,
              onOpenLibrary: () {},
              onOpenExtensionMarket: () {},
              onCreateLearningTask: () {},
              onOpenTaskKnowledge: (_) {},
              historyService: setup.history,
              bookLibraryService: setup.library,
            ),
          ),
        ),
      ),
    );
    await tester.pumpWidget(sidebar(0));
    final region = find.byKey(const ValueKey('sidebar-learning-tasks'));
    await _waitFor(tester, region);
    final inner = find.descendant(
      of: region,
      matching: find.byType(Scrollable),
    );
    final position = tester.state<ScrollableState>(inner).position;
    final more = find.byTooltip('多选学习任务');
    final plus = find.byTooltip('新建学习任务');
    final firstTaskMenu = find.byTooltip('主题 9的操作');
    final firstTaskArrow = find.bySemanticsLabel('展开主题 9');
    final header = find.text('学习任务');
    final independent = find.text('独立会话');
    final reading = find.text('阅读原书').hitTestable();
    Future<void> scrollTasksTo(Finder item, double dragDistance) async {
      for (var attempt = 0; attempt < 12 && !item.tryEvaluate(); attempt++) {
        await tester.drag(region, Offset(0, dragDistance));
        await tester.pumpAndSettle();
      }
      expect(item, findsOneWidget);
    }

    expect(tester.getCenter(more).dx, lessThan(tester.getCenter(plus).dx));
    expect(tester.getCenter(more).dx, tester.getCenter(firstTaskMenu).dx);
    final rightControlX = tester.getCenter(plus).dx;
    expect(rightControlX, tester.getCenter(firstTaskArrow).dx);
    expect(tester.getSize(region).height, lessThanOrEqualTo(360));
    expect(independent.hitTestable(), findsOneWidget);
    expect(reading, findsNothing);
    expect(position.maxScrollExtent, greaterThan(0));
    final headerTop = tester.getTopLeft(header).dy;
    final independentTop = tester.getTopLeft(independent).dy;
    await scrollTasksTo(reading, -115);
    expect(position.pixels, greaterThan(0));
    expect(tester.getTopLeft(header).dy, headerTop);
    expect(tester.getTopLeft(independent).dy, independentTop);

    final taskMenu = find.byTooltip('阅读原书的操作').hitTestable();
    expect(rightControlX, tester.getCenter(taskMenu).dx);
    final import = await _openDrawerTaskMenu(
      tester,
      find.byType(ReadingSpaceSidebar),
      taskMenu,
      '导入书籍',
      belowOnly: false,
    );
    expect(find.text('多选'), findsNothing);
    await tester.tap(import);
    await _waitFor(tester, find.text('本机导入'));
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    await tester.tap(more);
    await _waitFor(tester, find.text('已选 0 项'));
    final footer = find.byKey(const ValueKey('sidebar-task-selection-actions'));
    final footerBounds = tester.getRect(footer);
    final pinButton = find.widgetWithText(TextButton, '置顶');
    final deleteButton = find.widgetWithText(TextButton, '删除');
    expect(footerBounds.height, closeTo(38, 1));
    expect(footerBounds.top, tester.getRect(region).bottom);
    expect(tester.getTopLeft(find.text('已选 0 项')).dx, footerBounds.left + 9);
    expect(tester.getRect(pinButton).right, tester.getRect(deleteButton).left);
    expect(tester.getRect(deleteButton).right, footerBounds.right);
    expect(
      tester.getCenter(find.widgetWithText(TextButton, '取消')).dx,
      rightControlX,
    );
    expect(
      tester
          .widget<TextButton>(find.widgetWithText(TextButton, '删除'))
          .onPressed,
      isNull,
    );
    await scrollTasksTo(reading, -115);
    await tester.tap(reading);
    final oldest = find.text('主题 1').hitTestable();
    await scrollTasksTo(oldest, 115);
    await tester.tap(oldest);
    await _waitFor(tester, find.text('已选 2 项'));
    final selectedRow = find.byKey(ValueKey(setup.oldTask.id));
    final viewportBottom = tester.getRect(region).bottom;
    final rowBottom = tester.getRect(selectedRow).bottom;
    position.jumpTo(
      (position.pixels + rowBottom - viewportBottom - 16).clamp(
        0.0,
        position.maxScrollExtent,
      ),
    );
    await tester.pumpAndSettle();
    final boundary =
        sidebarImage.currentContext!.findRenderObject()!
            as RenderRepaintBoundary;
    final paintBounds = tester.getRect(region);
    final colors = await tester.runAsync(() async {
      final image = await boundary.toImage();
      try {
        final bytes = (await image.toByteData(
          format: ui.ImageByteFormat.rawRgba,
        ))!;
        int sample(double y) => bytes.getUint32(
          (y.floor() * image.width + paintBounds.center.dx.floor()) * 4,
        );
        return (
          row: sample(paintBounds.bottom - 4),
          footer: sample(paintBounds.bottom + 4),
        );
      } finally {
        image.dispose();
      }
    });
    expect(colors?.row, 0xF1F3F5FF);
    expect(colors?.footer, 0xFFFFFFFF);
    await tester.tap(pinButton);
    await _waitFor(tester, more);
    final pinned = (await tester.runAsync(setup.store.tasks))!;
    expect(
      pinned.where((task) => task.isPinned).map((task) => task.title),
      unorderedEquals(['主题 1', '阅读原书']),
    );

    position.jumpTo(0);
    await tester.pumpAndSettle();
    await tester.tap(more);
    await _waitFor(tester, find.text('已选 0 项'));
    await tester.binding.handlePopRoute();
    await _waitFor(tester, more);
    final topicMenu = find.byTooltip('主题 1的操作').hitTestable();
    final delete = await _openDrawerTaskMenu(
      tester,
      find.byType(ReadingSpaceSidebar),
      topicMenu,
      '删除',
    );
    final taskInk = find.descendant(
      of: selectedRow,
      matching: find.byType(Ink),
    );
    expect(tester.widget<Ink>(taskInk.first).decoration, isNull);
    await tester.tap(delete);
    await tester.pump();
    expect(find.byType(AlertDialog), findsNothing);
    final oldHistory = find.text('旧任务历史');
    await _waitFor(tester, oldHistory);
    await tester.ensureVisible(oldHistory);
    await tester.pumpAndSettle();
    await tester.tap(oldHistory.hitTestable());
    expect(opened?.id, setup.record.id);
    expect(opened?.learningTaskId, setup.oldTask.id);
    await tester.runAsync(
      () => setup.history.save(opened!.copyWith(title: '已修改的历史会话')),
    );
    final persisted = await tester.runAsync(
      () => setup.history.get(setup.record.id),
    );
    expect(persisted?.learningTaskId, setup.oldTask.id);
    expect(persisted?.messages.single.text, '保留这条历史');
    expect(
      await tester.runAsync(() => setup.library.getBook(setup.readingId)),
      isNotNull,
    );

    await tester.ensureVisible(more);
    await tester.pumpAndSettle();
    await tester.tap(more);
    await _waitFor(tester, find.text('已选 0 项'));
    await tester.tap(find.text('主题 9').hitTestable());
    await tester.tap(find.text('主题 8').hitTestable());
    await _waitFor(tester, find.text('已选 2 项'));
    await tester.tap(deleteButton);
    await tester.pump();
    expect(find.byType(AlertDialog), findsNothing);
    await _waitFor(tester, more);
    final remaining = (await tester.runAsync(setup.store.tasks))!;
    expect(remaining.map((task) => task.title), isNot(contains('主题 9')));
    expect(remaining.map((task) => task.title), isNot(contains('主题 8')));
    expect(tester.takeException(), isNull);

    FlutterSecureStorage.setMockInitialValues({
      'xiaoqi.capabilities.device_token.v1': 'other-account',
      'xiaoqi.auth.method.v1': 'email',
      'xiaoqi.auth.email.v1': 'other-reader@example.test',
    });
    await tester.pumpWidget(sidebar(1));
    await _waitFor(tester, find.text('还没有学习任务'));
    expect(find.text('已修改的历史会话'), findsNothing);
  });

  for (final viewport in [const Size(360, 780), const Size(800, 1280)]) {
    testWidgets('task editor and sidebar actions fit $viewport', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});
      final originalSharing = ReceiveSharingIntent.instance;
      ReceiveSharingIntent.setMockValues(
        initialMedia: const [],
        mediaStream: const Stream.empty(),
      );
      addTearDown(() => ReceiveSharingIntent.instance = originalSharing);
      const recorder = MethodChannel('com.llfbandit.record/messages');
      const appLinks = MethodChannel('com.llfbandit.app_links/events');
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(recorder, (_) async => null);
      addTearDown(() => messenger.setMockMethodCallHandler(recorder, null));
      messenger.setMockMethodCallHandler(appLinks, (_) async => null);
      addTearDown(() => messenger.setMockMethodCallHandler(appLinks, null));
      await tester.binding.setSurfaceSize(viewport);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      addTearDown(tester.view.resetViewInsets);

      final setup = (await tester.runAsync(() async {
        final db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
        DatabaseService().useDatabaseForTesting(db);
        await DatabaseService().createForTesting(db);
        final store = await LearningSpaceStore.open();
        await store.saveKnowledgeBase(title: '动画资料', description: '');
        final otherBase = await store.saveKnowledgeBase(
          title: '替换资料',
          description: '',
        );
        final bookId = await BookLibraryService().saveBook(
          BookRecord(title: '动画手册'),
        );
        await store.setReadingTask(bookId);
        if (viewport.width >= 600) {
          await BookLibraryService().saveBook(BookRecord(title: '待读书籍'));
        }
        await const ReaderPaginationPreferences().markRecent(
          bookId: bookId,
          sourceId: 42,
        );
        return (db: db, store: store, otherBase: otherBase);
      }))!;
      addTearDown(() async {
        DatabaseService().useDatabaseForTesting(null);
        await setup.db.close();
      });

      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: TextScaler.linear(viewport.width < 600 ? 1.5 : 1),
            ),
            child: child!,
          ),
          home: const HomePage(),
        ),
      );
      await tester.pumpAndSettle();

      const draft = '帮我理解动画控制器';
      const taskTitle = 'Flutter 动画入门';
      final composer = find.byType(TextField);
      Finder taskChip(String title) => find.byWidgetPredicate(
        (widget) =>
            widget is Semantics && widget.properties.label == '$title，切换学习任务',
      );
      final tasks = taskChip('学习任务');
      final taskSearch = find.widgetWithText(TextField, '搜索学习任务');
      final continueReading = find.text('继续阅读');
      await _waitFor(tester, continueReading.hitTestable());
      expect(
        tester.widget<BookCover>(find.byType(BookCover)).book.title,
        '动画手册',
      );
      await tester.enterText(composer, draft);
      tester.view.viewInsets = const FakeViewPadding(bottom: 240);
      await tester.pumpAndSettle();
      expect(continueReading.hitTestable(), findsNothing);
      tester.view.resetViewInsets();
      await tester.pumpAndSettle();
      expect(continueReading.hitTestable(), findsOneWidget);

      final spaceSwitcher = find.byWidgetPredicate(
        (widget) =>
            widget is Semantics && widget.properties.label == '切换空间，当前为学习空间',
      );
      await tester.tap(spaceSwitcher);
      final learningDescription = find.text('阅读、研究、整理知识');
      final creationDescription = find.text('构思、写作、打磨作品');
      final unavailable = find.text('暂未开放');
      await _waitFor(tester, unavailable);
      expect(learningDescription, findsOneWidget);
      expect(creationDescription, findsOneWidget);
      expect(
        tester.getTopLeft(unavailable).dx,
        greaterThan(tester.getTopRight(creationDescription).dx),
      );
      expect(tester.widget<TextField>(composer).focusNode?.hasFocus, isFalse);
      await tester.tap(unavailable);
      await tester.pumpAndSettle();
      expect(unavailable, findsNothing);
      expect(tester.widget<TextField>(composer).controller!.text, draft);

      await tester.tap(tasks);
      await _waitFor(tester, taskSearch);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(taskSearch, findsNothing);
      expect(tester.widget<TextField>(composer).controller!.text, draft);

      await tester.tap(tasks);
      final createFromComposer = find.text('新建学习任务');
      await _waitFor(tester, createFromComposer);
      await tester.tap(createFromComposer);
      final dialog = find.byType(Dialog);
      await _waitFor(tester, dialog);
      final editor = find.descendant(
        of: dialog,
        matching: find.byType(TextField),
      );
      final card = find.descendant(
        of: dialog,
        matching: find.byWidgetPredicate(
          (widget) => widget is Material && widget.type == MaterialType.card,
        ),
      );
      expect(tester.getRect(card).width, greaterThan(220));
      expect(tester.getRect(card).height, greaterThan(120));
      expect(tester.getRect(card).center.dx, closeTo(viewport.width / 2, 2));
      expect(tester.widget<TextField>(editor).focusNode?.hasFocus, isFalse);
      final greeting = find.text('你好，LUCKY', skipOffstage: false);
      final greetingPosition = tester.getTopLeft(greeting);
      await tester.showKeyboard(editor);
      tester.view.viewInsets = const FakeViewPadding(bottom: 240);
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(greeting), greetingPosition);
      tester.view.resetViewInsets();
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(editor).focusNode?.hasFocus, isFalse);

      await tester.enterText(editor, taskTitle);
      await tester.tap(find.descendant(of: dialog, matching: find.text('创建')));
      await _waitFor(tester, taskChip(taskTitle));
      expect(tester.widget<TextField>(composer).controller!.text, draft);
      expect(
        await AiConversationHistoryService.instance.list(allBooks: true),
        isEmpty,
      );
      await tester.tap(taskChip(taskTitle));
      final topic = find.widgetWithText(ListTile, taskTitle);
      final book = find.widgetWithText(ListTile, '动画手册');
      await _waitFor(tester, topic);
      await _waitFor(tester, book);
      expect(find.text('主题任务'), findsOneWidget);
      expect(find.text('阅读任务'), findsOneWidget);
      final topicTile = tester.widget<ListTile>(topic);
      final bookTile = tester.widget<ListTile>(book);
      expect(topicTile.selected, isTrue);
      expect(topicTile.leading, isNull);
      expect(topicTile.trailing, isNull);
      expect(bookTile.leading, isNull);
      expect(bookTile.trailing, isNull);
      expect(tester.getSize(topic).width, lessThanOrEqualTo(256));
      await tester.tap(topic);
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(composer).controller!.text, draft);

      final sidebar = find.byType(ReadingSpaceSidebar);
      await tester.tap(find.bySemanticsLabel('打开侧边栏'));
      final bell = find.descendant(
        of: sidebar,
        matching: find.byTooltip('产品消息'),
      );
      await _waitFor(tester, bell);
      await tester.tap(bell, warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(sidebar, findsOneWidget);
      expect(find.byTooltip('刷新产品消息'), findsNothing);
      expect(tester.widget<TextField>(composer).controller!.text, draft);

      final settings = find.descendant(
        of: sidebar,
        matching: find.byTooltip('设置'),
      );
      await tester.tap(settings);
      await _waitFor(tester, find.text('关于 π'));
      expect(sidebar, findsNothing);
      await tester.binding.handlePopRoute();
      await _waitFor(tester, taskChip(taskTitle));
      expect(tester.widget<TextField>(composer).controller!.text, draft);

      await tester.tap(find.bySemanticsLabel('打开侧边栏'));
      final addFromSidebar = find.descendant(
        of: sidebar,
        matching: find.byTooltip('新建学习任务'),
      );
      await _waitFor(tester, find.byTooltip('多选学习任务'));
      await _waitFor(tester, addFromSidebar);
      await tester.tap(addFromSidebar);
      await _waitFor(tester, dialog);
      expect(sidebar, findsNothing);
      await tester.tap(find.descendant(of: dialog, matching: find.text('取消')));
      await tester.pumpAndSettle();
      expect(taskChip(taskTitle), findsOneWidget);
      expect(tester.widget<TextField>(composer).controller!.text, draft);

      await tester.tap(find.bySemanticsLabel('打开侧边栏'));
      final taskMenu = find.byTooltip('$taskTitle的操作');
      await _waitFor(tester, taskMenu);
      final topicTitle = find.descendant(
        of: sidebar,
        matching: find.text(taskTitle),
      );
      final readingTitle = find.descendant(
        of: sidebar,
        matching: find.text('动画手册'),
      );
      final topicSection = find.descendant(
        of: sidebar,
        matching: find.text('主题任务'),
      );
      final readingSection = find.descendant(
        of: sidebar,
        matching: find.text('阅读任务'),
      );
      expect(
        tester.getCenter(topicSection).dy,
        lessThan(tester.getCenter(topicTitle).dy),
      );
      expect(
        tester.getCenter(topicTitle).dy,
        lessThan(tester.getCenter(readingSection).dy),
      );
      expect(
        tester.getCenter(readingSection).dy,
        lessThan(tester.getCenter(readingTitle).dy),
      );
      expect(find.bySemanticsLabel('展开动画手册'), findsNothing);
      await tester.tap(topicTitle);
      await _waitFor(tester, find.bySemanticsLabel('折叠$taskTitle'));
      await tester.tap(topicTitle);
      await _waitFor(tester, find.bySemanticsLabel('展开$taskTitle'));
      final associate = await _openDrawerTaskMenu(
        tester,
        sidebar,
        taskMenu,
        '关联知识库',
      );
      await tester.tap(associate);
      await _waitFor(tester, find.byType(LearningMaterialLibraryPage));
      expect(sidebar, findsNothing);
      final base = find.text('动画资料').hitTestable();
      await _waitFor(tester, base);
      await tester.tap(base);
      await _waitFor(tester, find.text('添加资料'));
      final saved = await tester.runAsync(setup.store.tasks);
      expect(
        saved!.singleWhere((task) => task.title == taskTitle).knowledgeBaseId,
        isNotNull,
      );
      expect(tester.takeException(), isNull);

      await tester.binding.handlePopRoute();
      await _waitFor(tester, taskChip(taskTitle));
      await tester.tap(find.bySemanticsLabel('打开侧边栏'));
      final knowledge = await _openDrawerTaskMenu(
        tester,
        sidebar,
        taskMenu,
        '切换知识库',
      );
      await tester.tap(knowledge);
      await _waitFor(tester, find.text('切换知识库'));
      final newBase = find.text('替换资料').hitTestable();
      await _waitFor(tester, newBase);
      await tester.tap(newBase);
      await _waitFor(tester, find.text('添加资料'));
      final switched = await tester.runAsync(setup.store.tasks);
      expect(
        switched!
            .singleWhere((task) => task.title == taskTitle)
            .knowledgeBaseId,
        setup.otherBase,
      );
      await tester.binding.handlePopRoute();
      await _waitFor(tester, taskChip(taskTitle));

      if (viewport.width >= 600) {
        await tester.tap(taskChip(taskTitle));
        await _waitFor(tester, createFromComposer);
        await tester.tap(createFromComposer);
        await _waitFor(tester, dialog);
        await tester.tap(
          find.descendant(of: dialog, matching: find.text('阅读任务')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('选择已有书籍'));
        final candidate = find.byWidgetPredicate(
          (widget) =>
              widget is ListTile &&
              widget.title is Text &&
              (widget.title as Text).data == '待读书籍',
        );
        await _waitFor(tester, candidate);
        final existing = find.widgetWithText(ListTile, '动画手册');
        expect(existing, findsNothing);
        await tester.tap(candidate);
        await tester.pumpAndSettle();
        await tester.tap(
          find.descendant(of: dialog, matching: find.text('创建')),
        );
        await _waitFor(tester, taskSearch.hitTestable());
        await _waitFor(tester, candidate.hitTestable());
        expect(taskChip(taskTitle), findsOneWidget);
        expect(find.text('阅读任务'), findsOneWidget);
        final records = await tester.runAsync(setup.store.tasks);
        expect(
          records!.where((item) => item.title == '待读书籍').single.bookId,
          isNotNull,
        );
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(tester.widget<TextField>(composer).controller!.text, draft);

        final revision =
            CapabilityCloudSync.instance.emailSessionRevision
                as ValueNotifier<int>;
        revision.value++;
        await _waitFor(tester, continueReading.hitTestable());
        expect(taskChip(taskTitle), findsOneWidget);

        FlutterSecureStorage.setMockInitialValues({
          'xiaoqi.capabilities.device_token.v1': 'account-change-test',
          'xiaoqi.auth.method.v1': 'email',
          'xiaoqi.auth.email.v1': 'new-reader@example.com',
        });
        revision.value++;
        await _waitFor(tester, tasks);
        expect(tester.widget<TextField>(composer).controller!.text, draft);
        final chooseAgain = find.text('任务不在当前账号，请重新选择学习任务或点「直接聊天」');
        await tester.pump(const Duration(seconds: 2));
        await tester.pumpAndSettle();
        expect(chooseAgain, findsNothing);
        final send = find.bySemanticsLabel('发送');
        await tester.tap(send);
        await _waitFor(tester, chooseAgain);
        expect(
          await AiConversationHistoryService.instance.list(allBooks: true),
          isEmpty,
        );

        await tester.tap(tasks);
        final independent = find.text('直接聊天');
        await _waitFor(tester, independent);
        await tester.tap(independent);
        await tester.pumpAndSettle();
        expect(tester.widget<TextField>(composer).controller!.text, draft);
        await tester.tap(send);
        AiConversationRecord? independentRecord;
        for (
          var attempt = 0;
          attempt < 100 && independentRecord == null;
          attempt++
        ) {
          await tester.pump(const Duration(milliseconds: 20));
          final records = await AiConversationHistoryService.instance.list(
            allBooks: true,
          );
          independentRecord = records
              .where(
                (record) => record.messages.any(
                  (message) => message.isUser && message.text == draft,
                ),
              )
              .firstOrNull;
          if (independentRecord == null) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 10)),
            );
          }
        }
        expect(independentRecord, isNotNull);
        expect(independentRecord!.learningTaskId, isNull);
      } else {
        await tester.tap(taskChip(taskTitle));
        await _waitFor(tester, topic);
        await tester.longPress(topic);
        final remove = find.widgetWithText(PopupMenuItem<bool>, '删除任务');
        await _waitFor(tester, remove);
        expect(find.byType(PopupMenuItem<bool>), findsOneWidget);
        await tester.binding.handlePopRoute();
        await _waitFor(tester, topic);
        await tester.longPress(topic);
        await _waitFor(tester, remove);
        await tester.tap(remove);
        await tester.pump();
        expect(find.byType(AlertDialog), findsNothing);
        await _waitFor(tester, tasks);
        expect(topic, findsNothing);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(tester.widget<TextField>(composer).controller!.text, draft);
      }

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    });
  }
}

Future<Finder> _openDrawerTaskMenu(
  WidgetTester tester,
  Finder drawer,
  Finder trigger,
  String label, {
  bool belowOnly = true,
}) async {
  await _waitFor(tester, trigger);
  final drawerBounds = tester.getRect(drawer);
  final triggerBounds = tester.getRect(trigger);
  await tester.tap(trigger);
  final item = find.byWidgetPredicate(
    (widget) =>
        widget is PopupMenuItem &&
        widget.child is Text &&
        (widget.child as Text).data == label,
  );
  await _waitFor(tester, item);
  final card = find
      .ancestor(
        of: item,
        matching: find.byWidgetPredicate(
          (widget) => widget is Material && widget.type == MaterialType.card,
        ),
      )
      .first;
  final bounds = tester.getRect(card);
  expect(bounds.left, greaterThanOrEqualTo(drawerBounds.left + 7));
  expect(bounds.right, lessThanOrEqualTo(drawerBounds.right - 7));
  if (belowOnly) {
    expect(bounds.top, greaterThanOrEqualTo(triggerBounds.bottom));
  }
  expect(bounds.left, lessThan(triggerBounds.center.dx));
  expect(bounds.right, greaterThan(triggerBounds.center.dx));
  expect(
    find.descendant(of: item, matching: find.byType(SvgPicture)),
    findsNothing,
  );
  expect(find.descendant(of: item, matching: find.byType(Icon)), findsNothing);
  return item;
}

Future<void> _waitFor(WidgetTester tester, Finder finder) async {
  for (var attempt = 0; attempt < 100 && !finder.tryEvaluate(); attempt++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 20));
  }
  expect(finder, findsOneWidget);
  await tester.pumpAndSettle();
}
