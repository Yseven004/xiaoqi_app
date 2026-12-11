import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:genkit/experimental_client.dart' as client;
import 'package:genkit/genkit.dart' show Message, Role, TextPart;
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:xiaoqi_app/pages/agent_memory_page.dart';
import 'package:xiaoqi_app/services/agent_memory_http.dart';
import 'package:xiaoqi_app/services/agent_memory_schema.dart';
import 'package:xiaoqi_app/services/agent_memory_store.dart';

void main() {
  late Database db;
  late AgentMemoryStore store;
  var active = true;
  var now = DateTime.utc(2026, 1);
  const scope = AgentMemoryScope('chat-one', project: 'alpha');
  void check() {
    if (!active) throw StateError('signed out');
  }

  setUp(() async {
    active = true;
    now = DateTime.utc(2026, 1);
    sqfliteFfiInit();
    db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    await ensureAgentMemoryTables(db);
    store = AgentMemoryStore(db, 'a', check, clock: () => now);
  });
  tearDown(() => db.close());

  test('consent, corrections, tombstones, sensitivity and expiry', () async {
    expect(await store.settings(), (capture: false, recall: false));
    expect(await store.capture(scope, 'm1', '我叫阿青'), isFalse);
    expect(await store.capture(scope, 'm2', '请记住我叫阿青'), isTrue);
    expect(await store.recall(scope, '我的名字是什么'), isEmpty);
    await store.configure(capture: true, recall: true);
    for (final input in [
      '请记住我的密码是 abc',
      '“我叫阿青”',
      '举例：我偏好分步说明',
      '我喜欢用中文回答\n原文',
      '我喜欢天文。我的电话是 123456789',
      '我喜欢打针',
      '如果我叫阿青',
      '你知道我叫谁？',
    ]) {
      expect(await store.capture(scope, input, input), isFalse);
    }
    expect(await store.capture(scope, 'm3', '我喜欢用中文回答'), isTrue);
    expect(await store.capture(scope, 'm3', '我喜欢用中文回答'), isFalse);
    final before = (await store.entries()).firstWhere(
      (e) => e.topic == 'profile:language',
    );
    await store.save(
      '我喜欢用英文回答',
      AgentMemoryKind.profile,
      existing: before,
      expires: now.add(const Duration(days: 2)),
    );
    expect(
      store.save('旧值', AgentMemoryKind.profile, existing: before),
      throwsStateError,
    );
    expect(await store.capture(scope, 'm4', '我喜欢用中文回答'), isFalse);
    expect(await store.recall(scope, '讲个笑话'), ['我喜欢用英文回答']);
    now = now.add(const Duration(days: 3));
    expect(await store.recall(scope, '讲个笑话'), isEmpty);
    final name = (await store.entries()).single;
    await store.forget(name);
    expect(await store.capture(scope, 'm2', '请记住我叫阿青'), isFalse);
    expect(await store.recall(scope, '我的名字'), isEmpty);
    await store.save('手动保存的事实', AgentMemoryKind.semantic);
    await store.clear();
    expect(await store.entries(), isEmpty);
  });

  test('memory retrieval selects scoped fixture IDs', () async {
    await store.configure(recall: true);
    const sameProject = AgentMemoryScope('chat-two', project: 'alpha');
    const otherProject = AgentMemoryScope('chat-three', project: 'beta');
    await store.capture(scope, 'a', '请记住本项目：海棠标本装在蓝盒');
    await store.capture(scope, 'b', '请记住本次对话：海棠标本周末拍摄');
    await store.capture(otherProject, 'c', '请记住本项目：海棠标本装在红盒');
    final expected = (await store.entries())
        .singleWhere((e) => e.row['source_message'] == 'a')
        .id
        .toString();
    final result = [
      for (final e in await store.recallEntries(sameProject, '海棠标本在哪里'))
        e.id.toString(),
    ];
    expect(result, [expected]);
    expect(await store.recall(scope, '海棠标本'), hasLength(2));
    expect(await store.recall(otherProject, '海棠标本'), ['海棠标本装在红盒']);
    expect(await store.recall(scope, '明天北京天气'), isEmpty);
    final other = AgentMemoryStore(db, 'b', check);
    await other.configure(recall: true);
    expect(await other.recall(scope, '海棠标本'), isEmpty);
    final foreign = (await store.entries()).first;
    await expectLater(other.forget(foreign), throwsStateError);
    await expectLater(
      other.save('修改', AgentMemoryKind.semantic, existing: foreign),
      throwsStateError,
    );
    await store.configure(recall: false);
    expect(await store.recall(scope, '海棠标本'), isEmpty);
    active = false;
    expect(store.recall(scope, '海棠标本'), throwsStateError);
    final path = Platform.environment['PI_AGENT_EVAL_JSONL'];
    if (path != null && path.isNotEmpty) {
      await File(path).writeAsString(
        '${jsonEncode({
          'case_id': 'local-memory-project',
          'reference': {
            'memory_ids': [expected],
          },
          'output': {'memory_ids': result},
        })}\n',
        mode: FileMode.append,
        flush: true,
      );
    }
  });

  test(
    'capture survives reopening, respects changed topics and project progress',
    () async {
      final dir = await Directory.systemTemp.createTemp('pi-agent-memory-test');
      addTearDown(() => dir.delete(recursive: true));
      final path = '${dir.path}/account.db';
      Future<Database> open() => databaseFactoryFfi.openDatabase(
        path,
        options: OpenDatabaseOptions(onOpen: ensureAgentMemoryTables),
      );
      final writer = await open();
      final source = AgentMemoryStore(writer, 'account', check);
      await source.configure(capture: true, recall: true);
      await source.capture(scope, 'n1', '我偏好简短回答');
      await source.capture(scope, 'n2', '我偏好详细说明');
      await source.capture(scope, 'n3', '本项目使用 Flutter');
      await source.capture(scope, 'n4', '本项目已完成单元测试');
      await writer.close();
      final reader = await open();
      addTearDown(reader.close);
      final memory = AgentMemoryStore(reader, 'account', check);
      expect(await memory.settings(), (capture: true, recall: true));
      final preferences = (await memory.entries()).singleWhere(
        (e) => e.kind == AgentMemoryKind.profile,
      );
      expect(preferences.content, '我偏好详细说明');
      expect(
        (await memory.entries())
            .singleWhere((e) => e.kind == AgentMemoryKind.episodic)
            .scope,
        scope.projectKey,
      );
      expect(await memory.recall(scope, 'Flutter'), contains('使用 Flutter'));
      await memory.save(
        '海棠果实为红色',
        AgentMemoryKind.semantic,
        existing: preferences,
      );
      expect(await memory.recall(scope, '请讲个笑话'), isEmpty);
    },
  );

  test(
    'official Genkit sends live consent only with matching fresh user messages',
    () async {
      final url = Uri.parse('http://localhost/v1/agent/chat');
      final seen = <String?>[];
      final transport = AgentMemoryHttpClient(
        MockClient((request) async {
          seen.add(request.headers['x-pi-memory']);
          return http.Response('{}', 400);
        }),
        url,
        'm2',
        () => store.recall(scope, '海棠标本'),
        check,
      );
      final agent = client.remoteAgent(
        url: url.toString(),
        httpClient: transport,
      );
      addTearDown(agent.close);
      await store.configure(recall: true);
      await store.capture(scope, 'm1', '请记住本项目：海棠标本装在蓝盒');
      Future<void> send(String id) async {
        final turn = agent.chat().sendStream(
          message: Message(
            role: Role.user,
            content: [TextPart(text: '海棠标本在哪里')],
            metadata: {
              'xiaoqi_agent_turn': {'user_message_id': id},
            },
          ),
        );
        final finished = expectLater(turn.response, throwsA(anything));
        try {
          await turn.stream.drain<void>();
        } on Object {
          /* mock server rejects request */
        }
        await finished;
      }

      await send('m2');
      expect(jsonDecode(utf8.decode(base64Url.decode(seen.last!))), [
        '海棠标本装在蓝盒',
      ]);
      await send('wrong-id');
      expect(seen.last, isNull);
      await expectLater(agent.getSnapshot(snapshotId: 's'), throwsA(anything));
      expect(seen.last, isNull);
      await store.forget((await store.entries()).single);
      await send('m2');
      expect(seen.last, isNull);
      active = false;
      final count = seen.length;
      await send('m2');
      expect(seen.length, count);
    },
  );

  testWidgets('management edits a saved memory and forgets it', (tester) async {
    await tester.runAsync(() => store.save('我叫小青', AgentMemoryKind.profile));
    await tester.pumpWidget(MaterialApp(home: AgentMemoryPage(store: store)));
    Future<void> settle() async {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 70)),
      );
      await tester.pumpAndSettle();
    }

    await settle();
    await tester.tap(find.text('我叫小青'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '我叫阿青');
    await tester.tap(find.text('保存'));
    await settle();
    expect(find.text('我叫阿青'), findsOneWidget);
    await tester.tap(find.byTooltip('忘记这条记忆'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('忘记'));
    await settle();
    expect(find.text('还没有保存的记忆'), findsOneWidget);
  });
}
