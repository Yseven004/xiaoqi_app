import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart' as platform;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:xiaoqi_app/features/ai_study_annotation/data/ai_conversation_history.dart';
import 'package:xiaoqi_app/services/account_preferences.dart';
import 'package:xiaoqi_app/services/account_storage.dart';
import 'package:xiaoqi_app/services/database_service.dart';
import 'package:xiaoqi_app/services/home_chat_model_preferences.dart';
import 'package:xiaoqi_app/services/reading_companion_preferences.dart';

const _a = '0123456789abcdef0123456789abcdef';
const _b = 'fedcba9876543210fedcba9876543210';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const paths = MethodChannel('plugins.flutter.io/path_provider');
  late Directory root;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('pi-login-scope-');
    messenger.setMockMethodCallHandler(paths, (_) async => root.path);
    platform.SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    AccountStorage.select(_a);
  });

  tearDown(() async {
    AccountStorage.select(null);
    await AccountStorage.settled;
    messenger.setMockMethodCallHandler(paths, null);
    await root.delete(recursive: true);
  });

  Future<void> switchTo(String id) async {
    AccountStorage.select(null);
    expect(() => AccountStorage.current, throwsStateError);
    await AccountStorage.settled;
    AccountStorage.select(id);
  }

  test('A → 退出 → B → 退出 → A，保留原资料并隔离连接、缓存、偏好和延迟回调', () async {
    final original = AccountStorage.current;
    final service = DatabaseService();
    final db = await service.database;
    final history = AiConversationHistoryService.instance;
    final preferences = await SharedPreferences.getInstance();
    final reading = ReadingCompanionPreferences.instance;
    final chat = HomeChatModelPreferences.instance;
    final record = AiConversationRecord.empty().copyWith(
      title: '我的初稿',
      messages: [
        AiConversationMessage(
          text: '第一段',
          isUser: true,
          createdAt: DateTime.now(),
        ),
      ],
    );
    await db.execute('CREATE TABLE login_check (label TEXT)');
    await db.insert('login_check', {'label': 'A'});
    await history.saveTransactional(record);
    await preferences.setString('draft', 'a');
    await reading.setEnabled(false);
    await chat.saveDefault(
      const HomeChatModelSelection(reasoningLevel: HomeChatReasoningLevel.max),
    );
    final unblock = Completer<void>();
    final lateRead = AccountStorage.runScoped(() async {
      await unblock.future;
      return DatabaseService().database;
    });
    expect(() => AccountStorage.select(_b), throwsStateError);
    expect(() => AccountStorage.select('../'), throwsFormatException);
    expect(AccountStorage.current, same(original));
    final pendingList = expectLater(
      history.list(allBooks: true),
      throwsStateError,
    );
    final pendingRecord = expectLater(history.get(record.id), throwsStateError);
    await switchTo(_b);
    await pendingList;
    await pendingRecord;
    expect(db.isOpen, isFalse);
    final rejected = expectLater(lateRead, throwsStateError);
    unblock.complete();
    await rejected;
    expect(() => preferences.getString('draft'), throwsStateError);
    await expectLater(service.database, throwsStateError);
    await expectLater(history.list(allBooks: true), throwsStateError);
    await expectLater(reading.setEnabled(false), throwsStateError);
    final other = await DatabaseService().database;
    expect(other.path, isNot(db.path));
    expect(
      await other.rawQuery(
        "SELECT name FROM sqlite_master WHERE name='login_check'",
      ),
      isEmpty,
    );
    expect(
      await AiConversationHistoryService.instance.list(allBooks: true),
      isEmpty,
    );
    expect((await SharedPreferences.getInstance()).getString('draft'), isNull);
    await (await SharedPreferences.getInstance()).setString('draft', 'b');
    await ReadingCompanionPreferences.instance.load();
    await HomeChatModelPreferences.instance.load();
    expect(ReadingCompanionPreferences.instance.enabled.value, isTrue);
    expect(
      HomeChatModelPreferences.instance.defaultSelection.value.reasoningLevel,
      HomeChatReasoningLevel.high,
    );
    await switchTo(_a);
    expect(AccountStorage.current, isNot(same(original)));
    expect(other.isOpen, isFalse);
    expect(() => original.checkActive(), throwsStateError);
    await expectLater(service.database, throwsStateError);
    final restored = await DatabaseService().database;
    expect(restored.path, db.path);
    expect((await restored.query('login_check')).single['label'], 'A');
    expect(
      (await AiConversationHistoryService.instance.get(record.id))!.title,
      '我的初稿',
    );
    expect((await SharedPreferences.getInstance()).getString('draft'), 'a');
    await ReadingCompanionPreferences.instance.load();
    await HomeChatModelPreferences.instance.load();
    expect(ReadingCompanionPreferences.instance.enabled.value, isFalse);
    expect(
      HomeChatModelPreferences.instance.defaultSelection.value.reasoningLevel,
      HomeChatReasoningLevel.max,
    );
  });

  test('退出时尚未完成的数据库打开请求不能接管下次登录', () async {
    final gate = Completer<String>();
    messenger.setMockMethodCallHandler(paths, (_) => gate.future);
    final pending = DatabaseService().database;
    final denied = expectLater(pending, throwsStateError);
    AccountStorage.select(null);
    gate.complete(root.path);
    await denied;
    await AccountStorage.settled;
    messenger.setMockMethodCallHandler(paths, (_) async => root.path);
    AccountStorage.select(_a);
    final service = DatabaseService();
    final handles = await Future.wait([service.database, service.database]);
    expect(handles.first, same(handles.last));
    expect(handles.first.isOpen, isTrue);
  });
}
