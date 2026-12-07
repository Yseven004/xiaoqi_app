import 'package:flutter/material.dart';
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
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(recorder, (_) async => null);
      addTearDown(() => messenger.setMockMethodCallHandler(recorder, null));
      await tester.binding.setSurfaceSize(viewport);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      addTearDown(tester.view.resetViewInsets);

      final setup = (await tester.runAsync(() async {
        final db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
        DatabaseService().useDatabaseForTesting(db);
        await DatabaseService().createForTesting(db);
        final store = await LearningSpaceStore.open();
        await store.saveKnowledgeBase(title: '动画资料', description: '');
        final bookId = await BookLibraryService().saveBook(
          BookRecord(title: '动画手册'),
        );
        await store.setReadingTask(bookId);
        await const ReaderPaginationPreferences().markRecent(
          bookId: bookId,
          sourceId: 42,
        );
        return (db: db, store: store);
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
      final addFromSidebar = find.descendant(
        of: sidebar,
        matching: find.bySemanticsLabel('新建学习任务'),
      );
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
      expect(
        tester.getCenter(readingTitle).dy - tester.getCenter(topicTitle).dy,
        closeTo(68, 1),
      );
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
        '知识库',
      );
      await tester.tap(knowledge);
      await _waitFor(tester, find.text('添加资料'));

      if (viewport.width >= 600) {
        await tester.binding.handlePopRoute();
        await _waitFor(tester, taskChip(taskTitle));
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
  String label,
) async {
  await _waitFor(tester, trigger);
  final drawerBounds = tester.getRect(drawer);
  final triggerBounds = tester.getRect(trigger);
  await tester.tap(trigger);
  final item = find.widgetWithText(PopupMenuItem<bool>, label);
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
  expect(bounds.top, greaterThanOrEqualTo(triggerBounds.bottom));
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
