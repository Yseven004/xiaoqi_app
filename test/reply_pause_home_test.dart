import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:xiaoqi_app/config/release.dart';
import 'package:xiaoqi_app/features/ai_study_annotation/data/ai_conversation_history.dart';
import 'package:xiaoqi_app/features/capabilities/data/capability_cloud_sync.dart';
import 'package:xiaoqi_app/pages/home_page.dart';
import 'package:xiaoqi_app/services/database_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  final service = DatabaseService();
  late Database db;
  late Directory root;
  const provider = MethodChannel('plugins.flutter.io/path_provider');
  const links = MethodChannel('com.llfbandit.app_links/events');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final confirm = Completer<void>();
  final pauses = <Uri>[];
  final instructions = <Map<String, dynamic>>[];
  final firstInstruction = Completer<void>();
  const task = '/agent/tasks/pause-fixture';
  var status = 'running';
  const title = '检查暂停和追问';
  final history = AiConversationHistoryService.instance;

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({
      'xiaoqi.capabilities.device_token.v1': 'fixture',
      'xiaoqi.auth.method.v1': 'email',
      'xiaoqi.auth.email.v1': 'fixture@invalid.local',
    });
    SharedPreferences.setMockInitialValues({});
    http.runWithClient(
      () => CapabilityCloudSync.instance,
      () => MockClient((request) async {
        final path = request.url.path.replaceFirst(RegExp(r'^/v1/'), '/');
        http.Response reply(Map<String, Object?> data) =>
            http.Response.bytes(utf8.encode(jsonEncode(data)), 200);
        if (path == '/health') {
          return reply({'api_contract_version': apiContractVersion});
        }
        if (path == '$task/cancel') {
          pauses.add(request.url);
          await confirm.future;
          status = 'paused';
          return reply({'status': status, 'cancel_requested': true});
        }
        if (path == '$task/instructions') {
          instructions.add(
            jsonDecode(utf8.decode(request.bodyBytes)) as Map<String, dynamic>,
          );
          if (instructions.length == 1) await firstInstruction.future;
          return reply({'status': 'received'});
        }
        if (path == '$task/events') {
          return reply({
            'status': status,
            'events': [
              if (request.url.queryParameters['after'] == '-1')
                {'type': 'assistant_delta', 'text': '已经写出的正文', 'seq': 0},
            ],
          });
        }
        if (path == task) {
          return reply({
            'task_id': 'pause-fixture',
            'status': status,
            'remote_agent_turn': true,
            'inline_questions': [
              {
                'id': 'preference',
                'questions': [
                  {
                    'id': 'subject',
                    'question': '想先听哪个例子？',
                    'options': ['用长选项测试回放'],
                  },
                ],
              },
            ],
            'agent_snapshot_id': 'snapshot-1',
            if (status == 'paused') 'result': '已经写出的正文迟到的文字',
          });
        }
        return reply({});
      }),
    );
    root = await Directory.systemTemp.createTemp('pi-pause-');
    messenger.setMockMethodCallHandler(provider, (_) async => root.path);
    messenger.setMockMethodCallHandler(links, (_) async => null);
    db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    service.useDatabaseForTesting(db);
    await service.createForTesting(db);
    final now = DateTime.now();
    await history.save(
      AiConversationRecord(
        id: 'pause-home',
        title: title,
        createdAt: now,
        updatedAt: now,
        messages: [
          AiConversationMessage(
            id: 'question',
            text: '介绍一下第一性原理',
            isUser: true,
            createdAt: now,
            agentTaskPending: true,
            agentTaskId: 'pause-fixture',
          ),
          // Re-enter a retry after the new task ID was saved but before a
          // replacement version has been appended.
          AiConversationMessage(
            id: 'old-answer',
            isUser: false,
            agentTaskId: 'old-task',
            text: '原答案在重试中不应出现',
            agentProcessStatus: 'completed',
            createdAt: now,
          ),
        ],
      ),
    );
  });

  tearDown(() async {
    service.useDatabaseForTesting(null);
    await db.close();
    messenger.setMockMethodCallHandler(provider, null);
    messenger.setMockMethodCallHandler(links, null);
    await root.delete(recursive: true);
  });

  testWidgets('主界面连续追问和暂停连点不重发，慢确认期间正文不再移动', (tester) async {
    Future<void> frames() async {
      for (var i = 0; i < 9; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 18)),
        );
        await tester.pump(const Duration(milliseconds: 80));
      }
      expect(tester.takeException(), isNull);
    }

    await tester.binding.setSurfaceSize(const Size(420, 930));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(const MaterialApp(home: HomePage()));
    await frames();
    await tester.tap(find.bySemanticsLabel('打开侧边栏').first);
    await frames();
    await tester.tap(find.text(title).first);
    await frames();
    await frames();
    expect(
      find.textContaining('原答案在重试中不应出现', findRichText: true),
      findsNothing,
    );
    expect(find.textContaining('已经写出的正文', findRichText: true), findsWidgets);
    expect(find.text('想先听哪个例子？'), findsOneWidget);
    expect(find.text('用长选项测试回放'), findsNothing);
    expect(find.byTooltip('收起问题'), findsNothing);
    final button = find.byType(ReplyComposerButton).hitTestable();
    expect(find.bySemanticsLabel('暂停回复'), findsOneWidget);
    final field = find.byType(EditableText).hitTestable().last;
    for (final text in ['说简单点', '说简单点', '再举个例子']) {
      await tester.enterText(field, text);
      await tester.pump();
      await tester.tap(button);
      await tester.pump();
    }
    expect(instructions, hasLength(1));
    firstInstruction.complete();
    await frames();
    expect(instructions.map((item) => item['content']), ['说简单点', '再举个例子']);
    expect(instructions.map((item) => item['sequence']), [1, 2]);
    for (var tap = 0; tap < 11; tap++) {
      await tester.tap(button);
      await tester.pump();
      expect(
        find.bySemanticsLabel(tap.isEven ? '继续回复' : '暂停回复'),
        findsOneWidget,
        reason: 'tap $tap',
      );
    }
    await frames();
    expect(pauses, hasLength(1));
    expect(pauses.single.queryParameters, {
      'pause_only': 'true',
      'snapshot_id': 'snapshot-1',
    });
    expect(find.bySemanticsLabel('继续回复'), findsOneWidget);
    confirm.complete();
    await frames();
    await frames();
    expect(find.bySemanticsLabel('继续回复'), findsOneWidget);
    expect(pauses, hasLength(1));
    final saved = await tester.runAsync(() => history.get('pause-home'));
    expect(saved!.messages.last.text, '已经写出的正文');
    expect(
      saved.selectAnswerVersion('old-answer').messages.last.text,
      '原答案在重试中不应出现',
    );
    expect(saved.messages.last.agentProcessStatus, 'stopped');
    expect(saved.messages.last.isIncomplete, isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
    await frames();
  });
}
