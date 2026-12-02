import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xiaoqi_app/features/ai_study_annotation/data/ai_conversation_history.dart';
import 'package:xiaoqi_app/models/book_library_item.dart';
import 'package:xiaoqi_app/models/book_library_query.dart';
import 'package:xiaoqi_app/models/book_recognition.dart';
import 'package:xiaoqi_app/services/book_library_service.dart';
import 'package:xiaoqi_app/services/reading_task_context.dart';
import 'package:xiaoqi_app/widgets/reading_space_sidebar.dart';

void main() {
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
      await tester.enterText(find.byType(TextField), '窗外');
      await tester.pumpAndSettle();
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
