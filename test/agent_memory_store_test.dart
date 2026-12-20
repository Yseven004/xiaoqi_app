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
    expect(await store.settings(), (capture: true, recall: false));
    await store.configure(capture: false);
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

  test(
    'one document is scoped, versioned and counts visible characters',
    () async {
      final first = await store.saveDocument('😀' * 1999 + 'e\u0301', 0);
      expect(first.length, 2000);
      await expectLater(
        store.saveDocument('${first.text}字', 1),
        throwsFormatException,
      );
      expect((await store.document()).text, first.text);
      await expectLater(
        store.saveDocument('改写', 0),
        throwsA(isA<MemoryChanged>()),
      );
      expect(
        (await AgentMemoryStore(db, 'other', check).document()).text,
        isEmpty,
      );
    },
  );
  test(
    'legacy rows retain scopes and a user move resolves only matching topics',
    () async {
      await store.capture(scope, 'l1', '记住用中文回答');
      final doc = await store.document();
      expect(doc.text, '用中文回答');
      final next = await store.saveDocument('用中文回答\n用英文回答', doc.revision);
      final task = await store.changeLine(
        next.revision,
        1,
        scope: scope.projectKey,
      );
      final moved = await store.changeLine(task.revision, 1, scope: 'account');
      expect(moved.text, '用英文回答');
      expect((await store.document()).lines.single['scope'], 'account');
    },
  );
  test(
    'memory operations distinguish permission, replay, private references and deletion',
    () async {
      await store.configure(capture: true);
      Future<Map> run(
        String tool,
        String msg,
        String text,
        Map args, {
        bool approved = false,
      }) => store.memoryOperation(
        tool: tool,
        input: args,
        userText: text,
        scope: scope,
        messageId: msg,
        operationId: 'op-$msg',
        active: () => true,
        approved: approved,
      );
      const update = {
        'quote': '学经济学时，术语附上英文',
        'scope': 'task',
        'action': 'add',
      };
      final saved = await run('update_memory', 'm1', update['quote']!, update);
      expect(saved['status'], 'saved');
      expect(await run('update_memory', 'm1', update['quote']!, update), saved);
      expect(await store.hasMatch(scope, '机会成本'), isFalse);
      expect(
        (await run('recall_memory', 'm2', '机会成本', {}))['status'],
        'denied',
      );
      await store.configure(recall: true);
      expect(await store.hasMatch(scope, '机会成本'), isTrue);
      expect(
        await store.hasMatch(
          const AgentMemoryScope('another', project: 'beta'),
          '机会成本',
        ),
        isFalse,
      );
      final got = await run('recall_memory', 'm2', '机会成本', {'query': '术语'});
      expect(jsonEncode(got), isNot(contains('英文')));
      expect((await store.excerpts(scope, '机会成本', got)).single, contains('术语'));
      final target = {
        'revision': got['revision'],
        'ref': got['matches'][0]['ref'],
      };
      expect(
        (await run(
          'forget_memory',
          'm3',
          '这次不用',
          target,
          approved: true,
        ))['status'],
        'temporary',
      );
      expect(
        (await run(
          'forget_memory',
          'm4',
          '请忘掉术语偏好',
          target,
          approved: true,
        ))['status'],
        'deleted',
      );
      expect((await store.document()).text, isEmpty);
      await run('update_memory', 'm1', update['quote']!, update);
      expect((await store.document()).text, isEmpty);
    },
  );
  test(
    'edits after unchanged lines keep scope, references, and private context',
    () async {
      final source = await store.saveDocument('称呼我为阿明\n专用格式\n喜欢阅读', 0);
      final scoped = await store.changeLine(
        source.revision,
        1,
        scope: scope.projectKey,
      );
      final changed = await store.saveDocument(
        '称呼我为阿明\n任务专用格式\n喜欢阅读',
        scoped.revision,
      );
      expect(changed.lines[1]['scope'], scope.projectKey);
      expect(changed.lines[1]['ref'], scoped.lines[1]['ref']);
      expect(changed.lines.last, scoped.lines.last);
      final split = await store.saveDocument(
        '称呼我为阿明\n任务专用\n格式\n喜欢阅读',
        changed.revision,
      );
      expect(split.lines[1]['scope'], scope.projectKey);
      expect(split.lines[2]['scope'], scope.projectKey);
      await expectLater(
        store.saveDocument('被覆盖', changed.revision),
        throwsA(isA<MemoryChanged>()),
      );
    },
  );

  test(
    'parallel memory lookups bind each result but share one privacy limit',
    () async {
      await store.configure(recall: true);
      await store.saveDocument('数学复习\n练习作文\n背诵古诗\n历史专题', 0);
      final doc = await store.document();
      final channel = MemoryDeviceChannel(store, scope, '我的记忆');
      final parts = <Map>[];
      for (final line in doc.lines) {
        final ref = 'tool-${parts.length}';
        final result = {
          'revision': doc.revision,
          'matches': [
            {'ref': line['ref']},
          ],
        };
        channel.bind(ref, result);
        parts.add({
          'toolResponse': {
            'name': 'recall_memory',
            'ref': ref,
            'output': result,
          },
        });
      }
      Future<List> sent(List<Map> items) async {
        final request = http.Request(
          'POST',
          Uri.parse('https://pi.example/v1/agent/chat'),
        );
        await channel.attach(request, {
          'resume': {'respond': items},
        }, false);
        final header = request.headers['x-pi-memory'];
        return header == null
            ? []
            : jsonDecode(utf8.decode(base64Url.decode(header))) as List;
      }

      final first = doc.lines.first;
      expect(
        channel.owns({'ref': first['ref'], 'revision': doc.revision}),
        isTrue,
      );
      expect(
        (await sent([parts.first])).single,
        "${first['ref']} ${first['content']}",
      );
      expect(await sent([parts.first, parts.last]), hasLength(2));
      expect(await sent(parts), hasLength(3));
      expect(
        await sent([
          {
            'toolResponse': {
              'name': 'recall_memory',
              'ref': 'tool-0',
              'output': {},
            },
          },
        ]),
        isEmpty,
      );
      channel.bind('later', {'revision': doc.revision + 1, 'matches': []});
      expect(await sent(parts), isEmpty);
      expect(
        channel.owns({'ref': first['ref'], 'revision': doc.revision}),
        isFalse,
      );
    },
  );

  test(
    'match header, single scoped response, grapheme-safe cap, revocation',
    () async {
      await store.configure(recall: true);
      await store.saveDocument('我叫小青\t${'👩‍💻' * 90}', 0);
      const text = '你记得我的名字吗';
      final channel = MemoryDeviceChannel(store, scope, text);
      final endpoint = Uri.parse('https://pi.example/v1/agent/chat');
      final sent = <Map<String, String>>[];
      var enabled = true;
      final client = AgentMemoryHttpClient(
        MockClient((req) async {
          sent.add({...req.headers});
          return http.Response('{}', 200);
        }),
        endpoint,
        'new',
        () async => [],
        check,
        channel: channel,
        supportsTools: () => enabled,
      );
      addTearDown(client.close);
      Future<void> send(Map data) async {
        await client.post(endpoint, body: jsonEncode({'data': data}));
      }

      final first = {
        'message': {
          'role': 'user',
          'metadata': {
            'xiaoqi_agent_turn': {'user_message_id': 'new'},
          },
        },
      };
      await send(first);
      expect(sent.last['x-pi-memory-match'], '1');
      expect(sent.last['x-pi-memory'], isNull);
      final result = await store.memoryOperation(
        tool: 'recall_memory',
        input: {'query': '名字'},
        userText: text,
        scope: scope,
        messageId: 'new',
        operationId: 'r1',
        active: () => true,
      );
      channel.bind('r1', result);
      Map resume(String ref) => {
        'resume': {
          'respond': [
            {
              'toolResponse': {
                'ref': ref,
                'name': 'recall_memory',
                'output': result,
              },
            },
          ],
        },
      };
      await send(resume('r2'));
      expect(sent.last['x-pi-memory'], isNull);
      await send(resume('r1'));
      final excerpt =
          (jsonDecode(utf8.decode(base64Url.decode(sent.last['x-pi-memory']!)))
                      as List)
                  .single
              as String;
      expect(excerpt.length, lessThanOrEqualTo(160));
      expect(excerpt, endsWith('👩‍💻'));
      expect(excerpt, isNot(contains('\t')));
      await store.configure(recall: false);
      await send(resume('r1'));
      expect(sent.last['x-pi-memory'], isNull);
      await store.configure(recall: true);
      enabled = false;
      await send(first);
      expect(sent.last.keys.where((k) => k.startsWith('x-pi-memory')), isEmpty);
    },
  );

  test(
    'migration is atomic, repeatable and keeps oversized originals intact',
    () async {
      for (var i = 0; i < 15; i++) {
        await db.insert('agent_memories', {
          'owner': 'a',
          'scope': 'project:work:sealed',
          'topic': 'source-$i',
          'kind': 'semantic',
          'content': '$i${'字' * 145}',
          'origin': 'manual',
          'source_chat': 'chat-one',
          'source_message': 'legacy-$i',
          'created_at': i,
          'updated_at': i,
        });
      }
      await db.execute(
        "CREATE TRIGGER guard BEFORE DELETE ON agent_memories BEGIN SELECT RAISE(ABORT, 'forced'); END",
      );
      await expectLater(store.document(), throwsA(isA<DatabaseException>()));
      expect(await db.query('agent_memory_documents'), isEmpty);
      expect(await db.query('agent_memories'), hasLength(15));
      await db.execute('DROP TRIGGER guard');
      final migrated = await store.document();
      expect(migrated.length, greaterThan(2000));
      expect(migrated.lines, hasLength(15));
      expect((await store.document()).text, migrated.text);
      expect(await db.query('agent_memories'), isEmpty);
      await store.configure(recall: true);
      expect(await store.hasMatch(scope, '我的记忆'), isFalse);
      final shortened = await store.saveDocument(
        migrated.lines.first['content'],
        migrated.revision,
      );
      expect(shortened.lines.single['scope'], 'project:work:sealed');
      await store.clear();
      expect((await store.document()).text, isEmpty);
    },
  );

  test(
    'replayed writes, expired targets, and automatic updates preserve manual text',
    () async {
      await store.configure(recall: true, capture: true);
      final manual = await store.saveDocument('用中文回答', 0);
      final target = manual.lines.single['ref'];
      Future<String> run(
        String action,
        String text,
        String id, {
        bool approved = false,
      }) async {
        final receipt = await store.memoryOperation(
          tool: 'update_memory',
          input: {
            'ref': target,
            'revision': manual.revision,
            'scope': 'account',
            'quote': text,
            'action': action,
          },
          userText: text,
          scope: scope,
          messageId: id,
          operationId: 'op-$id',
          active: () => true,
          approved: approved,
        );
        return receipt['status'];
      }

      expect(await run('correct', '我喜欢用英语回答', 'a'), 'protected');
      expect(await run('correct', '这次请改成英文回答', 'b'), 'temporary');
      expect(await run('correct', '请记住用英文回答', 'c'), 'saved');
      expect(
        (await store.memoryReceipt(
          scope.chat,
          'c',
          'op-c',
          'update_memory',
        ))?['status'],
        'saved',
      );
      expect((await store.document()).text, '用英文回答');
      expect(await run('correct', '请记住用日语回答', 'd'), 'changed');
      final changed = await store.document();
      await store.changeLine(
        changed.revision,
        0,
        changeExpiry: true,
        until: now.add(const Duration(hours: 1)),
      );
      now = now.add(const Duration(hours: 2));
      expect((await store.document()).text, isEmpty);
      await run('correct', '请记住用英文回答', 'c');
      expect((await store.document()).text, isEmpty);
    },
  );

  test(
    'fresh memory accepts an automatic write without granting remote recall',
    () async {
      Future<Map> update(String text) => store.memoryOperation(
        tool: 'update_memory',
        input: {'quote': text, 'scope': 'account', 'action': 'add'},
        userText: text,
        scope: scope,
        messageId: text,
        operationId: text,
        active: () => true,
      );
      expect(await store.settings(), (capture: true, recall: false));
      expect((await update('我喜欢简短的回答'))['status'], 'saved');
      expect((await store.document()).text, contains('我喜欢简短的回答'));
      await store.configure(capture: false);
      expect((await update('我习惯使用中文'))['status'], 'denied');
      expect((await store.document()).text, isNot(contains('我习惯使用中文')));
    },
  );
  test(
    'automatic headings group different subjects and never enter recall',
    () async {
      await store.configure(capture: true, recall: true);
      for (final text in ['我叫阿青', '我习惯用中文回答']) {
        final saved = await store.memoryOperation(
          tool: 'update_memory',
          input: {'quote': text, 'scope': 'account', 'action': 'add'},
          userText: text,
          scope: scope,
          messageId: text,
          operationId: text,
          active: () => true,
        );
        expect(saved['status'], 'saved');
      }
      final doc = await store.document();
      expect(doc.text, '关于我\n我叫阿青\n\n交流偏好\n我习惯用中文回答');
      final read = await store.memoryOperation(
        tool: 'recall_memory',
        input: {'query': '我的记忆'},
        userText: '我的记忆',
        scope: scope,
        messageId: 'read',
        operationId: 'read',
        active: () => true,
      );
      expect(read['matches'], hasLength(2));
      final mine = await store.saveDocument(
        doc.text.replaceFirst('关于我', '我的介绍'),
        doc.revision,
      );
      expect(mine.text, startsWith('我的介绍'));
    },
  );

  test(
    'legacy database respects explicit off and defaults only missing accounts to on',
    () async {
      await db.execute('DROP TABLE agent_memory_settings');
      await db.execute(
        'CREATE TABLE agent_memory_settings (owner TEXT PRIMARY KEY, capture INTEGER NOT NULL DEFAULT 0, recall INTEGER NOT NULL DEFAULT 0)',
      );
      await db.insert('agent_memory_settings', {'owner': 'a', 'capture': 0});
      await ensureAgentMemoryTables(db);
      expect(await store.settings(), (capture: false, recall: false));
      final other = AgentMemoryStore(db, 'b', check);
      expect(await other.settings(), (capture: true, recall: false));
      await other.configure(recall: true);
      expect(await other.settings(), (capture: true, recall: true));
      expect(await store.settings(), (capture: false, recall: false));
    },
  );

  testWidgets(
    'memory options are private, editor accepts taps throughout and limit retains draft',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 720);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      await tester.pumpWidget(MaterialApp(home: AgentMemoryPage(store: store)));
      Future<void> settle() async {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 75)),
        );
        await tester.pumpAndSettle();
      }

      await settle();
      final more = find.byTooltip('记忆选项');
      final field = find.byType(TextField);
      expect(find.text('自动更新记忆'), findsNothing);
      expect(tester.widget<TextField>(field).controller!.text, isEmpty);
      await tester.tap(more);
      await tester.pumpAndSettle();
      expect(find.text('自动更新记忆'), findsOneWidget);
      await tester.tap(find.text('在远程对话中使用'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('取消'));
      await settle();
      expect(await tester.runAsync(store.settings), (
        capture: true,
        recall: false,
      ));
      await tester.tap(more);
      await tester.pumpAndSettle();
      await tester.tap(find.text('自动更新记忆'));
      await settle();
      expect(await tester.runAsync(store.settings), (
        capture: false,
        recall: false,
      ));
      await tester.tap(more);
      await tester.pumpAndSettle();
      await tester.tap(find.text('在远程对话中使用'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('允许'));
      await settle();
      expect(await tester.runAsync(store.settings), (
        capture: false,
        recall: true,
      ));
      await tester.tapAt(tester.getBottomRight(field) - const Offset(20, 36));
      await tester.pumpAndSettle();
      expect(find.text('完成'), findsOneWidget);
      tester.view.viewInsets = const FakeViewPadding(bottom: 230);
      await tester.pump();
      tester.view.resetViewInsets();
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(field).focusNode!.hasFocus, isFalse);
      await tester.enterText(field, '文' * 2001);
      await tester.pump();
      expect(find.textContaining('超出 1 字'), findsOneWidget);
      await tester.tap(find.text('完成'));
      await settle();
      expect((await tester.runAsync(store.document))!.text, isEmpty);
      expect(tester.widget<TextField>(field).controller!.text.length, 2001);
      await tester.pumpWidget(const SizedBox());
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
    await tester.pump();
    await tester.tap(find.text('完成'));
    await settle();
    expect(find.text('我叫阿青'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '');
    await tester.pump();
    await tester.tap(find.text('完成'));
    await settle();
    expect(find.text('0 / 2,000'), findsOneWidget);
    expect((await tester.runAsync(store.document))!.text, isEmpty);
  });
}
