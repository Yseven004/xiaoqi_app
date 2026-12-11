import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xiaoqi_app/features/ai_study_annotation/data/ai_conversation_history.dart';
import 'package:xiaoqi_app/models/book_library_item.dart';
import 'package:xiaoqi_app/models/book_library_query.dart';
import 'package:xiaoqi_app/models/book_recognition.dart';
import 'package:xiaoqi_app/services/book_library_service.dart';
import 'package:xiaoqi_app/services/pi_profile_store.dart';
import 'package:xiaoqi_app/services/reading_task_context.dart';
import 'package:xiaoqi_app/widgets/pi_profile_avatar.dart';
import 'package:xiaoqi_app/widgets/reading_space_sidebar.dart';

void main() {
  for (final companion in [false, true]) {
    testWidgets('sidebar footer is independent in companion=$companion', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      final navigator = GlobalKey<NavigatorState>();
      final history = AiConversationHistoryService(
        preferences: await SharedPreferences.getInstance(),
      );
      final unread = ValueNotifier(100);
      final profile = ValueNotifier(const PiProfile());
      addTearDown(unread.dispose);
      addTearDown(profile.dispose);
      var backgroundTaps = 0;
      final actions = <String>[];
      await tester.binding.setSurfaceSize(const Size(260, 540));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: navigator,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(2)),
            child: child!,
          ),
          home: Scaffold(
            body: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => backgroundTaps++,
              child: const SizedBox.expand(),
            ),
          ),
        ),
      );

      Future<void> open() async {
        navigator.currentState!.push<void>(
          RawDialogRoute<void>(
            barrierDismissible: true,
            barrierLabel: '关闭侧边栏',
            pageBuilder: (_, _, _) => Align(
              alignment: Alignment.centerLeft,
              child: SizedBox(
                width: 234,
                child: ReadingSpaceSidebar(
                  companionMode: companion,
                  historyService: history,
                  bookLibraryService: _Library(),
                  onNewConversation: () => actions.add('会话'),
                  onOpenBook: (_) {},
                  onOpenConversation: (_) {},
                  onOpenLibrary: () => actions.add('知识库'),
                  onOpenExtensionMarket: () => actions.add('市场'),
                  onOpenAccount: () => actions.add('用户'),
                  accountProfile: profile,
                  unreadProductMessageCount: unread,
                  onOpenProductMessages: () => actions.add('产品消息'),
                  onOpenSettings: () => actions.add('设置'),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      await open();
      expect(find.text('市场'), findsOneWidget);
      expect(find.text('知识库'), findsOneWidget);
      expect(find.byTooltip('π 账号'), findsNothing);
      final messages = find.byTooltip('产品消息，100 条未读');
      final settings = find.byTooltip('设置');
      final account = find.text('π 用户');
      final footer = find.byKey(const ValueKey('reading-space-account-bar'));
      expect(tester.getRect(footer), const Rect.fromLTWH(12, 456, 210, 66));
      expect(tester.getRect(footer).right - tester.getCenter(settings).dx, 26);
      final avatarFrame = tester.widget<DecoratedBox>(
        find.descendant(
          of: find.byType(PiProfileAvatar),
          matching: find.byType(DecoratedBox),
        ),
      );
      expect(
        (avatarFrame.decoration as BoxDecoration).border,
        const Border.fromBorderSide(BorderSide(color: Color(0xFFA0A9B2))),
      );
      final inkWells = tester.widgetList<InkWell>(
        find.descendant(of: footer, matching: find.byType(InkWell)),
      );
      expect(inkWells, hasLength(3));
      for (final ink in inkWells) {
        expect(ink.splashFactory, NoSplash.splashFactory);
        expect(
          ink.overlayColor?.resolve({WidgetState.pressed}),
          Colors.transparent,
        );
        expect(
          ink.overlayColor?.resolve({WidgetState.focused}),
          isNot(Colors.transparent),
        );
      }
      for (final action in [messages, settings, account]) {
        await tester.tap(action);
        await tester.pump();
      }
      expect(actions, ['产品消息', '设置', '用户']);
      expect(
        tester.getRect(messages).right,
        lessThanOrEqualTo(tester.getRect(settings).left),
      );
      final threeDigitBadge = find.descendant(
        of: messages,
        matching: find.text('100'),
      );
      expect(threeDigitBadge, findsOneWidget);
      final badgeBackground = find.ancestor(
        of: threeDigitBadge,
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is Container && widget.decoration is ShapeDecoration,
        ),
      );
      expect(
        tester.getRect(badgeBackground).right,
        lessThanOrEqualTo(tester.getRect(messages).right),
      );
      expect(tester.getSize(messages).width, greaterThanOrEqualTo(48));
      unread.value = 1;
      await tester.pumpAndSettle();
      expect(find.byTooltip('产品消息，1 条未读'), findsOneWidget);
      expect(find.text('1'), findsOneWidget);
      unread.value = 0;
      profile.value = const PiProfile(nickname: '这是用于验证侧边栏的超长昵称');
      await tester.pumpAndSettle();
      expect(find.byTooltip('产品消息'), findsOneWidget);
      expect(messages, findsNothing);
      expect(find.text('0'), findsNothing);
      expect(find.text('这是用于验证侧边栏的超长昵称'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.tapAt(const Offset(3, 448));
      await tester.pumpAndSettle();
      expect(find.byType(ReadingSpaceSidebar), findsOneWidget);
      await tester.tapAt(const Offset(253, 260));
      await tester.pumpAndSettle();
      expect(find.byType(ReadingSpaceSidebar), findsNothing);
      expect(backgroundTaps, 0);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('tablet account bar matches the approved insets', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.binding.setSurfaceSize(const Size(800, 1280));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final capture = GlobalKey();
    final previousShadows = debugDisableShadows;
    try {
      debugDisableShadows = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: RepaintBoundary(
              key: capture,
              child: Align(
                alignment: Alignment.centerLeft,
                child: SizedBox(
                  width: 390,
                  child: ReadingSpaceSidebar(
                    historyService: AiConversationHistoryService(),
                    bookLibraryService: _Library(),
                    onNewConversation: () {},
                    onOpenBook: (_) {},
                    onOpenConversation: (_) {},
                    onOpenLibrary: () {},
                    onOpenExtensionMarket: () {},
                    onOpenSettings: () {},
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    } finally {
      debugDisableShadows = previousShadows;
    }
    final footer = find.byKey(const ValueKey('reading-space-account-bar'));
    expect(tester.getRect(footer), const Rect.fromLTWH(19.5, 1196, 351, 66));
    expect(tester.getCenter(find.byTooltip('设置')), const Offset(344.5, 1229));
    final boundary =
        capture.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = boundary.toImageSync();
    addTearDown(image.dispose);
    final pixels = (await tester.runAsync(image.toByteData))!;
    final x = tester.getRect(footer).center.dx.floor();
    final bottom = tester.getRect(footer).bottom.floor();
    int redAt(int y) => pixels.getUint8((y * image.width + x) * 4);
    expect(redAt(bottom), lessThan(redAt(bottom + 4)));
    expect(redAt(bottom + 16), 255);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the conversation section follows the current reading task', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final history = AiConversationHistoryService(
      preferences: await SharedPreferences.getInstance(),
    );
    final date = DateTime(2026, 12, 1);
    for (final (id, title, bookId) in [
      ('book', '这本书的会话', 1),
      ('free', '未关联书籍的会话', null),
    ]) {
      await history.save(
        AiConversationRecord(
          id: id,
          title: title,
          bookId: bookId,
          createdAt: date,
          updatedAt: date,
          messages: [
            AiConversationMessage(isUser: true, text: '问题', createdAt: date),
          ],
        ),
      );
    }
    final currentBook = ValueNotifier<int?>(1);
    addTearDown(currentBook.dispose);
    await tester.binding.setSurfaceSize(const Size(390, 950));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ValueListenableBuilder(
            valueListenable: currentBook,
            builder: (context, bookId, _) => ReadingSpaceSidebar(
              currentBookId: bookId,
              historyService: history,
              bookLibraryService: _Library(),
              statusForConversation: (record) => record.id == 'book'
                  ? SidebarConversationStatus.waitingForAnswer
                  : null,
              onNewConversation: () {},
              onOpenBook: (_) {},
              onOpenConversation: (_) {},
              onOpenLibrary: () {},
              onOpenExtensionMarket: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('《测试书》'), findsOneWidget);
    expect(find.text('这本书的会话'), findsOneWidget);
    expect(find.text('待回答'), findsOneWidget);
    expect(find.text('独立会话'), findsNothing);
    expect(find.text('未关联书籍的会话'), findsNothing);
    currentBook.value = null;
    await tester.pumpAndSettle();
    expect(find.text('独立会话'), findsOneWidget);
    expect(find.text('未关联书籍的会话'), findsOneWidget);
    expect(find.text('这本书的会话'), findsNothing);
  });

  testWidgets(
    'book and independent titles show the live status on the same line',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final history = AiConversationHistoryService(
        preferences: await SharedPreferences.getInstance(),
      );
      final date = DateTime(2026, 11, 29);
      for (final (id, title, bookId) in [
        ('book', '书中的问题', 1),
        ('free', '一段很长的独立会话标题需要为状态留出位置', null),
      ]) {
        await history.save(
          AiConversationRecord(
            id: id,
            title: title,
            bookId: bookId,
            createdAt: date,
            updatedAt: date,
            messages: [
              AiConversationMessage(isUser: true, text: '你好', createdAt: date),
            ],
          ),
        );
      }
      final statuses = ValueNotifier({
        'book': SidebarConversationStatus.waitingForAnswer,
        'free': SidebarConversationStatus.running,
      });
      final loaded = <String>{};
      final activeConversation = ValueNotifier<String?>('book');
      addTearDown(activeConversation.dispose);
      addTearDown(statuses.dispose);
      await tester.binding.setSurfaceSize(const Size(320, 1000));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(2)),
            child: child!,
          ),
          home: Scaffold(
            body: ValueListenableBuilder<String?>(
              valueListenable: activeConversation,
              builder: (_, activeId, _) => ReadingSpaceSidebar(
                activeConversationId: activeId,
                historyService: history,
                bookLibraryService: _Library(),
                initiallyExpandedHistoryBookId: 1,
                statusChanges: statuses,
                statusForConversation: (record) => statuses.value[record.id],
                onStatusRecordsChanged: (records) =>
                    loaded.addAll(records.map((record) => record.id)),
                onNewConversation: () {},
                onOpenConversation: (_) {},
                onOpenBook: (_) {},
                onOpenLibrary: () {},
                onOpenExtensionMarket: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(loaded, {'book', 'free'});
      Finder rowShadow(String title) => find.descendant(
        of: find
            .ancestor(of: find.text(title), matching: find.byType(InkWell))
            .first,
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is DecoratedBox &&
              widget.decoration is BoxDecoration &&
              ((widget.decoration as BoxDecoration).boxShadow?.isNotEmpty ??
                  false),
        ),
      );
      const independentTitle = '一段很长的独立会话标题需要为状态留出位置';
      expect(rowShadow('书中的问题'), findsOneWidget);
      expect(rowShadow(independentTitle), findsNothing);
      activeConversation.value = 'free';
      await tester.pump();
      expect(rowShadow('书中的问题'), findsNothing);
      expect(rowShadow(independentTitle), findsOneWidget);
      Finder pillAround(String label) => find.ancestor(
        of: find.text(label),
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is DecoratedBox &&
              widget.decoration is ShapeDecoration &&
              (widget.decoration as ShapeDecoration).shape is StadiumBorder,
        ),
      );
      expect(pillAround('待回答'), findsOneWidget);
      expect(pillAround('进行中'), findsNothing);
      expect(
        tester.getCenter(find.text('待回答')).dy,
        closeTo(tester.getCenter(find.text('书中的问题')).dy, 1),
      );
      expect(tester.takeException(), isNull);

      statuses.value = {
        'book': SidebarConversationStatus.waitingForConfirmation,
        'free': SidebarConversationStatus.paused,
      };
      await tester.pump();
      expect(find.text('待确认'), findsOneWidget);
      expect(pillAround('待确认'), findsNothing);
      expect(find.text('已暂停'), findsOneWidget);
      expect(find.text('待回答'), findsNothing);
      statuses.value = {'free': SidebarConversationStatus.completed};
      await tester.pump();
      expect(find.text('已完成'), findsOneWidget);
      expect(find.text('待确认'), findsNothing);
      statuses.value = {};
      await tester.pump();
      expect(find.text('已完成'), findsNothing);
      expect(rowShadow(independentTitle), findsOneWidget);
      activeConversation.value = null;
      await tester.pump();
      expect(rowShadow(independentTitle), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'companion history dates follow use and excerpts fit one line at 200% text',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final history = AiConversationHistoryService(
        preferences: await SharedPreferences.getInstance(),
      );
      final excerpt = '窗外的原文\n第二行很长，需要在窄屏上省略结尾';
      final oldDate = DateTime(2025, 3, 8);
      final newerDate = DateTime(2025, 3, 9);
      final openDate = DateTime(2025, 3, 10);
      for (final fromPassage in [false, true]) {
        final sent = fromPassage ? oldDate : newerDate;
        await history.save(
          AiConversationRecord(
            id: fromPassage ? 'passage' : 'free',
            title: fromPassage ? '关于景物的提问' : '全书结构',
            bookId: 1,
            bookName: '测试书',
            readingCompanion: true,
            createdAt: sent,
            updatedAt: sent,
            companionOpenedAt: fromPassage ? openDate : null,
            messages: [
              AiConversationMessage(
                isUser: true,
                text: '怎么理解？',
                createdAt: sent,
                readingPassage: fromPassage
                    ? readingPassageMarkdown(
                        source: '测试书.epub',
                        locator: '章节一',
                        text: excerpt,
                      )
                    : null,
              ),
            ],
          ),
        );
      }
      await tester.binding.setSurfaceSize(const Size(320, 1000));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      AiConversationRecord? opened;
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(2)),
            child: child!,
          ),
          home: Scaffold(
            body: ReadingSpaceSidebar(
              companionMode: true,
              historyService: history,
              bookLibraryService: _Library(),
              onOpenConversation: (record) => opened = record,
              onOpenBook: (_) {},
              onOpenLibrary: () {},
              onNewConversation: () {},
              onOpenExtensionMarket: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel('展开测试书'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('对话记录'));
      await tester.pumpAndSettle();
      final quote = find.text(excerpt.replaceAll('\n', ' '));
      final title = find.text('关于景物的提问');
      final nextDate = find.text('2025年3月9日');
      expect(quote, findsOneWidget);
      expect(tester.widget<Text>(quote).maxLines, 1);
      expect(tester.widget<Text>(quote).overflow, TextOverflow.ellipsis);
      expect(
        tester.getTopLeft(title).dy,
        greaterThan(tester.getTopLeft(find.text('2025年3月10日')).dy),
      );
      expect(
        tester.getTopLeft(quote).dy,
        greaterThanOrEqualTo(tester.getBottomLeft(title).dy),
      );
      expect(
        tester.getTopLeft(nextDate).dy,
        greaterThan(tester.getTopLeft(quote).dy),
      );
      expect(
        tester.getTopLeft(find.text('全书结构')).dy,
        greaterThan(tester.getTopLeft(nextDate).dy),
      );
      expect(find.text('2025年3月8日'), findsNothing);
      expect(tester.takeException(), isNull);

      await tester.tap(find.bySemanticsLabel('搜索伴读历史'));
      await tester.pumpAndSettle();
      final search = find.byType(TextField);
      final field = tester.widget<TextField>(search);
      final focus = field.focusNode!;
      addTearDown(tester.view.resetViewInsets);
      expect(focus.hasFocus, isFalse);
      await tester.tap(search);
      tester.view.viewInsets = const FakeViewPadding(bottom: 230);
      await tester.pump();
      expect(focus.hasFocus, isTrue);
      tester.view.resetViewInsets();
      await tester.pumpAndSettle();
      expect(focus.hasFocus, isFalse);

      await tester.tap(search);
      await tester.pump();
      await tester.tapAt(const Offset(120, 190));
      await tester.pumpAndSettle();
      expect(focus.hasFocus, isFalse);

      await tester.enterText(search, '窗外');
      tester.view.viewInsets = const FakeViewPadding(bottom: 230);
      await tester.pump();
      tester.view.resetViewInsets();
      await tester.pumpAndSettle();
      expect(focus.hasFocus, isTrue);
      expect(field.controller!.text, '窗外');
      expect(title.hitTestable(), findsOneWidget);
      expect(quote.hitTestable(), findsOneWidget);
      expect(find.text('全书结构').hitTestable(), findsNothing);
      await tester.tap(title.hitTestable());
      expect(opened?.id, 'passage');
      expect(tester.takeException(), isNull);
    },
  );
}

class _Library extends BookLibraryService {
  @override
  Future<List<BookLibraryItem>> listBooks({
    BookLibraryQuery query = const BookLibraryQuery(),
  }) async => const [
    BookLibraryItem(
      book: BookRecord(id: 1, title: '测试书'),
      noteCount: 0,
      recognizedPageCount: 0,
      activeDaysInLast30Days: 0,
      isPinned: false,
      categories: [],
    ),
  ];
}
