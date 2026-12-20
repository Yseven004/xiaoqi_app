import 'package:flutter_test/flutter_test.dart';
import 'package:genkit/experimental.dart';
import 'package:genkit/genkit.dart';
import 'package:xiaoqi_app/services/agent_interrupts.dart';
import 'package:xiaoqi_app/services/ai_service.dart' show AiException;

ToolRequestPart _note(String? ref, {String action = 'search'}) =>
    ToolRequestPart(
      toolRequest: ToolRequest(name: 'manage_notes', ref: ref, input: {}),
      metadata: {
        'interrupt': {
          'type': 'note_device_operation',
          'operation': {'action': action},
        },
      },
    );

void main() {
  test('两次同名笔记查询收齐回执后，从同一个 Genkit 会话继续', () async {
    final ai = Genkit(isDevEnv: false);
    addTearDown(ai.shutdown);
    final received = <String?>[];
    ai.defineModel(
      name: 'notesProbe',
      fn: (request, _) async {
        final last = request.messages.last;
        if (last.role == Role.tool) {
          received.addAll(last.content.map((part) => part.toolResponse!.ref));
          return ModelResponse(
            finishReason: FinishReason.stop,
            message: Message(
              role: Role.model,
              content: [TextPart(text: 'done')],
            ),
          );
        }
        return ModelResponse(
          finishReason: FinishReason.stop,
          message: Message(
            role: Role.model,
            content: [
              for (final ref in ['a', 'b'])
                ToolRequestPart(
                  toolRequest: ToolRequest(
                    name: 'manage_notes',
                    ref: ref,
                    input: {'action': 'search'},
                  ),
                ),
            ],
          ),
        );
      },
    );
    final notes = ai.defineTool(
      name: 'manage_notes',
      description: '查询测试笔记',
      inputSchema: .map(.string(), .dynamicSchema()),
      fn: (input, _) async =>
          .interrupt({'type': 'note_device_operation', 'operation': input}),
    );
    final agent = ai.defineAgent(
      name: 'noteAgent',
      model: modelRef('notesProbe'),
      tools: [notes],
      store: InMemorySessionStore(),
    );
    final chat = agent.chat();
    final first = await chat.send(text: '查找两篇笔记');
    expect(first.interrupts, hasLength(2));
    final replies = await collectAgentReplies(
      first.toolRequests,
      collector: AgentReplyCollector(),
      isCurrent: () => true,
      handle: (interrupt, input) async {
        expect(input['operation']['action'], 'search');
        return interrupt.respond({'ok': true, 'found': interrupt.ref});
      },
    );
    expect(replies!.restart, isEmpty);
    final turn = chat.resumeStream(respond: replies.respond);
    await turn.stream.drain<void>();
    final done = await turn.response;
    expect(done.text, 'done');
    expect(received, ['a', 'b']);
    expect(done.sessionId, first.sessionId);
    // Resume the earlier snapshot with different synthetic results. Do not
    // re-run the first branch's device actions or replace its continuation.
    expect(first.snapshotId, isNotNull);
    final fork = await agent.loadChat(snapshotId: first.snapshotId!);
    final second = await fork.resume(
      respond: [
        for (final interrupt in first.interrupts)
          interrupt.respond({'status': 'cancelled'}),
      ],
    );
    expect(second.text, 'done');
    expect(second.snapshotId, isNot(done.snapshotId));
    expect(chat.snapshotId, done.snapshotId);
    expect(received, ['a', 'b', 'a', 'b']);
  });

  test('按顺序确认每次写入，跳过一项不等于批准其余项，忽略已完成工具', () async {
    final order = <String>[];
    final replies = await collectAgentReplies(
      [
        _note('a', action: 'append'),
        ToolRequestPart(
          toolRequest: ToolRequest(name: 'done', ref: 'old', input: {}),
          metadata: {'pendingOutput': true},
        ),
        _note('b', action: 'create'),
      ],
      collector: AgentReplyCollector(),
      isCurrent: () => true,
      handle: (interrupt, input) async {
        final action = input['operation']['action'];
        order.add('start $action');
        await Future<void>.delayed(Duration.zero);
        order.add('finish $action');
        return interrupt.respond({
          'status': action == 'append' ? 'skipped' : 'saved',
        });
      },
    );
    expect(order, [
      'start append',
      'finish append',
      'start create',
      'finish create',
    ]);
    expect(replies!.respond.map((p) => p.toolResponse.output['status']), [
      'skipped',
      'saved',
    ]);
  });

  test('同轮读取笔记和权限请求各自保留 respond、restart 和请求编号', () async {
    final replies = await collectAgentReplies(
      [
        _note('r'),
        ToolRequestPart(
          toolRequest: ToolRequest(
            name: 'protected',
            ref: 'approval',
            input: {},
          ),
          metadata: {
            'interrupt': {
              'type': 'mcp_tool_approval',
              'approval_hash': 'action',
            },
          },
        ),
      ],
      collector: AgentReplyCollector(),
      isCurrent: () => true,
      handle: (interrupt, input) async => interrupt.name == 'manage_notes'
          ? interrupt.respond({'status': 'cancelled'})
          : interrupt.restart({'approved': false, 'approval_hash': 'action'}),
    );
    expect(replies!.respond.single.toolResponse.ref, 'r');
    expect(replies.respond.single.toolResponse.output['status'], 'cancelled');
    expect(replies.restart.single.toolRequest.ref, 'approval');
    expect(replies.restart.single.metadata!['resumed']['approved'], false);
  });

  test('账号切换、退出会话或取消后不继续操作，不发送部分结果', () async {
    for (final cancel in [true, false]) {
      var active = true;
      var calls = 0;
      final replies = await collectAgentReplies(
        [_note('a'), _note('b')],
        collector: AgentReplyCollector(),
        isCurrent: () => active,
        handle: (interrupt, _) async {
          calls++;
          if (cancel) return null;
          active = false;
          return interrupt.respond({'ok': true});
        },
      );
      expect(calls, 1);
      expect(replies, isNull);
    }
  });

  test('缺失或重复的编号在执行第一项前拦截，不接受错配回执', () async {
    for (final ref in ['a', '', null]) {
      var ran = false;
      await expectLater(
        collectAgentReplies(
          [_note('a'), _note(ref)],
          collector: AgentReplyCollector(),
          isCurrent: () => true,
          handle: (interrupt, _) async {
            ran = true;
            return interrupt.respond({});
          },
        ),
        throwsA(isA<AiException>()),
      );
      expect(ran, isFalse);
    }
    await expectLater(
      collectAgentReplies(
        [_note('a')],
        collector: AgentReplyCollector(),
        isCurrent: () => true,
        handle: (_, _) async => AgentInterrupt(_note('b')).respond({}),
      ),
      throwsA(isA<AiException>()),
    );
  });

  test('同批后面的请求无效时，前面的笔记也不会提前写入', () async {
    for (final invalid in [
      _note('b', action: 'set_cover'),
      ToolRequestPart(
        toolRequest: ToolRequest(name: 'ask_user', ref: 'b', input: {}),
        metadata: {
          'interrupt': {
            'type': 'user_questions',
            'questions': [
              {'id': 'missing'},
            ],
          },
        },
      ),
      ToolRequestPart(
        toolRequest: ToolRequest(name: 'protected', ref: 'b', input: {}),
        metadata: {
          'interrupt': {'type': 'mcp_tool_approval'},
        },
      ),
    ]) {
      var calls = 0;
      await expectLater(
        collectAgentReplies(
          [_note('a', action: 'append'), invalid],
          collector: AgentReplyCollector(),
          isCurrent: () => true,
          handle: (interrupt, _) async {
            calls++;
            return interrupt.respond({'status': 'saved'});
          },
        ),
        throwsA(isA<AiException>()),
      );
      expect(calls, 0);
    }
  });

  test('相同编号也不能换参数或把一种确认用在另一项上', () async {
    ToolRequestPart approval(String target) => ToolRequestPart(
      toolRequest: ToolRequest(
        name: 'protected',
        ref: 'p',
        input: {'target': target},
      ),
      metadata: {
        'interrupt': {'type': 'mcp_tool_approval', 'approval_hash': 'bound'},
      },
    );
    for (final target in ['other', 'original']) {
      await expectLater(
        collectAgentReplies(
          [approval('original')],
          collector: AgentReplyCollector(),
          isCurrent: () => true,
          handle: (_, _) async => AgentInterrupt(approval(target)).restart({
            'approved': true,
            'approval_hash': 'bound',
            if (target == 'original') 'refresh': true,
          }),
        ),
        throwsA(isA<AiException>()),
      );
    }
  });
}
