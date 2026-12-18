import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:xiaoqi_app/features/ai_study_annotation/data/ai_conversation_history.dart';
import 'package:xiaoqi_app/features/capabilities/presentation/capability_tag_text_controller.dart';
import 'package:xiaoqi_app/features/scheduled_tasks/schedule_page.dart';
import 'package:xiaoqi_app/features/scheduled_tasks/scheduled_tasks.dart';
import 'package:xiaoqi_app/pages/home_page.dart';
import 'package:xiaoqi_app/services/account_preferences.dart' as account;
import 'package:xiaoqi_app/services/account_storage.dart';
import 'package:xiaoqi_app/services/database_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const paths = MethodChannel('plugins.flutter.io/path_provider');
  const links = MethodChannel('com.llfbandit.app_links/events');
  late DatabaseService dbService;
  late Database db;
  late Directory root;
  ScheduledTasks? pageStore;
  const previous = '前一期报告';
  late File file;
  final conversation = AiConversationRecord.empty();
  const heading = '如何写出清楚的结论';
  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    root = await Directory.systemTemp.createTemp('pi-schedule-follow-');
    messenger.setMockMethodCallHandler(paths, (_) async => root.path);
    messenger.setMockMethodCallHandler(links, (_) async => null);
    AccountStorage.select('0123456789abcdef0123456789abcdef');
    dbService = DatabaseService();
    db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    dbService.useDatabaseForTesting(db);
    await dbService.createForTesting(db);
    final store = (await ScheduledTasks.open())!;
    await store.db.insert('reports', {
      'task': 'daily',
      'due': DateTime.utc(2026, 12, 14).millisecondsSinceEpoch,
      'title': '每日阅读简报',
      'content': '# $heading\n\n用一句话写下重点。',
      'success': 1,
    });
    await store.db.insert('reports', {
      'task': 'daily',
      'due': DateTime.utc(2026, 12, 13).millisecondsSinceEpoch,
      'title': '每日阅读简报',
      'content': '# $previous\n\n昨日安排。',
      'success': 1,
      'conversation': conversation.id,
    });
    await AiConversationHistoryService.instance.saveTransactional(
      conversation.copyWith(
        title: '上次的讨论',
        messages: [
          for (final user in [true, false])
            AiConversationMessage(
              text: user ? '上次的问题' : '上次的回答',
              isUser: user,
              createdAt: DateTime.now(),
            ),
        ],
      ),
    );
    file = await File('${root.path}/draft.txt').writeAsString('draft');
    final prefs = await account.SharedPreferences.getInstance();
    await prefs.setString(
      'home-chat-draft-attachments:${conversation.id}',
      jsonEncode([
        {'id': 'draft', 'path': file.path},
      ]),
    );
    await store.db.close();
    store.dispose();
  });
  tearDown(() async {
    await pageStore?.db.close();
    dbService.useDatabaseForTesting(null);
    await db.close();
    AccountStorage.select(null);
    FlutterSecureStorage.setMockInitialValues({});
    messenger.setMockMethodCallHandler(paths, null);
    messenger.setMockMethodCallHandler(links, null);
    await root.delete(recursive: true);
  });

  testWidgets('报告首问、续问和返回，保护聊天草稿并忽略失效附件', (tester) async {
    await tester.binding.setSurfaceSize(const Size(800, 1280));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    Future<void> settle() async {
      for (int i = 0; i < 12; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 16)),
        );
        await tester.pump(const Duration(milliseconds: 80));
      }
      expect(tester.takeException(), isNull);
    }

    Future<void> tap(Finder target) async {
      await tester.ensureVisible(target);
      await tester.tap(target);
      await settle();
    }

    // Sending now awaits the history transaction before closing the report.
    // The real SQLite/file work completes outside the widget test clock.
    Future<void> sendAndWaitForChat() async {
      await tap(find.byTooltip('发送追问'));
      for (var i = 0; i < 8 && find.text('报告详情').evaluate().isNotEmpty; i++) {
        await settle();
      }
      expect(find.text('报告详情'), findsNothing);
    }

    await tester.pumpWidget(const MaterialApp(home: HomePage()));
    await settle();
    await tap(find.bySemanticsLabel('打开侧边栏').first);
    await tap(find.text('定时任务'));
    final store = tester
        .widget<ScheduledTasksPage>(find.byType(ScheduledTasksPage))
        .store;
    pageStore = store;
    await tap(find.text(heading));
    final question = find.byWidgetPredicate(
      (w) => w is TextField && w.decoration?.hintText == '追问这期结果',
    );
    const first = '能用读书笔记举个例子吗？';
    await tester.enterText(question, first);
    await settle();
    expect(find.text('报告详情'), findsOneWidget);
    expect(store.recent.first.conversation, isNull);
    // Synthetic local session. Flutter's test HTTP client blocks all network
    // traffic. Only local routing, the question and the reference are tested.
    FlutterSecureStorage.setMockInitialValues({
      'xiaoqi.auth.method.v1': 'email',
      'xiaoqi.auth.email.v1': 'reader@example.test',
      'xiaoqi.capabilities.device_token.v1': 'synthetic',
    });
    await sendAndWaitForChat();
    final link = tester.widget<ScheduleReportLink>(
      find.byType(ScheduleReportLink),
    );
    expect(link.store, store);
    expect(store.linkedReport(link.conversation)?.reportTitle, heading);
    expect(store.questionDraft(store.recent.first), isEmpty);
    Future<void> checkHistory(String expected) async {
      // File writes were queued in the widget test zone. Pump that zone
      // while waiting for the history service to finish persisting them.
      AiConversationRecord? record;
      final read = AiConversationHistoryService.instance
          .get(link.conversation)
          .then((value) => record = value);
      for (int i = 0; i < 8 && record == null; i++) {
        await settle();
      }
      expect(record?.latestUserMessage?.text, expected);
      await read;
    }

    await checkHistory(first);
    final composer = find.byWidgetPredicate(
      (w) => w is TextField && w.controller is CapabilityTagTextController,
    );
    const draft = '这句还没有发';
    await tester.enterText(composer, draft);
    await settle();
    await tap(find.text(heading));
    const second = '给我另一个例子';
    await tester.enterText(question, second);
    await tap(find.byTooltip('发送追问'));
    expect(find.text('报告详情'), findsOneWidget);
    expect(tester.widget<TextField>(question).controller!.text, second);
    expect(store.questionDraft(store.recent.first), second);
    await tester.pageBack();
    await settle();
    expect(tester.widget<TextField>(composer).controller!.text, draft);
    await tap(find.text(heading));
    expect(tester.widget<TextField>(question).controller!.text, second);
    await tap(find.byTooltip('报告操作'));
    await tap(find.text('删除本期报告'));
    await tap(find.text('删除'));
    expect(find.text(heading), findsNothing);
    expect(store.linkedReport(link.conversation), isNull);
    expect(tester.widget<TextField>(composer).controller!.text, draft);
    await checkHistory(first);

    // An existing report keeps its own history. Ignore stale file paths only.
    await tap(find.bySemanticsLabel('打开侧边栏').first);
    await tap(find.text('定时任务'));
    await tap(find.text(previous));
    await tester.enterText(question, second);
    await tap(find.byTooltip('发送追问'));
    expect(find.text('报告详情'), findsOneWidget);
    expect(store.questionDraft(store.recent.single), second);
    await tester.runAsync(() => file.delete());
    await sendAndWaitForChat();
    expect(
      tester
          .widget<ScheduleReportLink>(find.byType(ScheduleReportLink))
          .conversation,
      conversation.id,
    );
    expect(find.text('上次的问题'), findsOneWidget);
    expect(store.questionDraft(store.recent.single), isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
    // Drain the final chat draft while the widget clock still runs. Windows
    // keeps the account directory locked while the file is being flushed.
    var saved = false;
    unawaited(
      account.SharedPreferences.getInstance().then((prefs) async {
        await prefs.reload();
        saved = true;
      }),
    );
    for (var attempt = 0; attempt < 10 && !saved; attempt++) {
      await settle();
    }
    expect(saved, isTrue);
  });
}
