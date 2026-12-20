import 'dart:convert';

import 'package:genkit/experimental.dart';
import 'package:genkit/genkit.dart';
import 'package:pi_resources/tool_interrupts.dart';
import 'package:test/test.dart';
import 'package:xiaoqi_genkit_server/src/agent_tool_protocol.dart';
import 'package:xiaoqi_genkit_server/src/public_agent_transport.dart';

ToolRequestPart call(
  String name,
  String ref, {
  Map<String, dynamic>? metadata,
}) => ToolRequestPart(
  toolRequest: ToolRequest(name: name, ref: ref, input: {'id': ref}),
  metadata: metadata,
);

void main() {
  for (final fixture in [
    ['note', 'note'],
    ['mcp', 'mcp'],
    ['note', 'mcp'],
    ['direct', 'note', 'mcp'],
    ['mcp', 'again'],
    ['note', 'again'],
    ['again', 'note', 'direct', 'mcp', 'declined', 'empty'],
    ['declined', 'again', 'again', 'skipped'],
  ]) {
    for (final rollback in [false, true]) {
      test(
        '${fixture.join(" + ")} keeps one result per operation (old server=$rollback)',
        () async {
          final ai = Genkit(isDevEnv: false);
          addTearDown(ai.shutdown);
          final prompts = <String>[];
          final effects = <String>[];
          final outputs = <String, Object?>{};
          var modelCalls = 0;
          final ids = [for (var i = 0; i < fixture.length; i++) 'r$i'];
          String kind(String id) => fixture[ids.indexOf(id)];
          String name(String item) => switch (item) {
            'note' || 'skipped' => 'manage_notes',
            'direct' => 'direct',
            _ => 'mcp_fixture',
          };
          ai.defineModel(
            name: 'fixture',
            fn: (req, _) async {
              modelCalls++;
              final last = req.messages.last;
              if (last.role == Role.tool) {
                expect(last.content.map((p) => p.toolResponse?.ref), ids);
                for (final part in last.content) {
                  final response = part.toolResponse!;
                  outputs[response.ref!] = response.output;
                }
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
                  content: [for (final id in ids) call(name(kind(id)), id)],
                ),
              );
            },
          );
          final names = fixture.map(name).toSet().toList();
          for (final tool in names) {
            ai.defineTool<Map<String, dynamic>, dynamic>(
              name: tool,
              description: 'Isolated test fixture',
              inputSchema: .map(.string(), .dynamicSchema()),
              fn: (input, ctx) async {
                final id = input['id'] as String;
                final action = kind(id);
                if (tool == 'manage_notes') {
                  return .interrupt({
                    'type': 'note_device_operation',
                    'operation': {'action': 'append', 'note_id': id},
                  });
                }
                if (tool != 'direct') {
                  final grant = ctx.resumed;
                  if (grant == null ||
                      (action == 'again' &&
                          grant['approval_hash'] != '$id/3')) {
                    final step = grant == null
                        ? 1
                        : grant['approval_hash'] == '$id/1'
                        ? 2
                        : 3;
                    return .interrupt({
                      'type': 'mcp_tool_approval',
                      'approval_hash': '$id/$step',
                    });
                  }
                  if (grant['approved'] != true) return .response('denied');
                }
                effects.add(id);
                return .response(action == 'empty' ? null : 'result-$id');
              },
            );
          }
          final guard = ai.defineGenerateMiddleware<void>(
            name: 'request_guard',
            create: (_, _) => ToolRequestGuard(),
          );
          final agent = ai.defineAgent(
            name: 'mixed',
            model: modelRef('fixture'),
            toolNames: names,
            use: [guard()],
          );
          var chat = agent.chat(state: SessionState(messages: const []));
          var result = await chat.send(text: 'synthetic');
          var history = chat.messages;
          var collector = AgentReplyCollector();
          var round = 0;
          while (result.finishReason == AgentFinishReason.interrupted) {
            expect(++round, lessThanOrEqualTo(3));
            final message = history.last;
            // The public path must withhold completed calls, including nulls.
            final public = rollback
                ? message
                : Message.fromJson(
                    publicAgentPayload(jsonDecode(jsonEncode(message.toJson())))
                        as Map<String, dynamic>,
                  );
            if (round > 1 && !rollback) {
              expect(
                messageToolCalls(public).map((p) => p.toolRequest.ref),
                ids.where((id) => kind(id) == 'again'),
              );
              expect(history.where((m) => m.role == Role.model), hasLength(1));
              // Discard all local state on a reconnect.
              collector = AgentReplyCollector();
            }
            final replies = await collector.collect(
              messageToolCalls(public),
              isCurrent: () => true,
              handle: (interrupt, data) async {
                final id = interrupt.ref!;
                prompts.add(id);
                if (interrupt.name == 'manage_notes') {
                  if (kind(id) == 'skipped')
                    return interrupt.respond('skipped');
                  effects.add(id);
                  return interrupt.respond('result-$id');
                }
                return interrupt.restart({
                  'approved': kind(id) != 'declined',
                  'approval_hash': data['approval_hash'],
                });
              },
            );
            final resume = AgentResume(
              respond: replies!.respond.isEmpty ? null : replies.respond,
              restart: replies.restart.isEmpty ? null : replies.restart,
            );
            if (!rollback) validateToolResume(message, resume);
            final turn = chat.resumeStream(
              respond: resume.respond,
              restart: resume.restart,
            );
            await turn.stream.drain<void>();
            result = await turn.response;
            history = rollback
                ? chat.messages
                : normalizeToolHistory(chat.messages, respond: resume.respond);
            if (!rollback &&
                result.finishReason == AgentFinishReason.interrupted) {
              final state = SessionState(messages: history);
              chat = agent.chat(
                state: SessionState.fromJson(
                  jsonDecode(jsonEncode(state.toJson()))
                      as Map<String, dynamic>,
                ),
              );
            }
          }
          expect(result.text, 'done', reason: result.finishMessage);
          expect(modelCalls, 2);
          for (final id in ids) {
            final action = kind(id);
            expect(
              prompts.where((p) => p == id),
              hasLength(
                action == 'direct'
                    ? 0
                    : action == 'again'
                    ? 3
                    : 1,
              ),
              reason: id,
            );
            expect(
              effects.where((p) => p == id),
              hasLength(const {'declined', 'skipped'}.contains(action) ? 0 : 1),
              reason: id,
            );
            expect(outputs[id], switch (action) {
              'empty' => null,
              'declined' => 'denied',
              'skipped' => 'skipped',
              _ => 'result-$id',
            });
          }
        },
      );
    }
  }

  test('network approvals cannot extend or replace the presented domains', () {
    for (final legacy in [true, false]) {
      final part = ToolRequestPart(
        toolRequest: ToolRequest(
          name: 'request_network_permission',
          ref: 'net',
          input: {
            'domains': ['example.com'],
          },
        ),
        metadata: {
          'interrupt': legacy
              ? true
              : {
                  'type': 'network_permission',
                  'approval_hash': 'hash',
                  'domains': ['example.com'],
                },
        },
      );
      final current = Message(role: Role.model, content: [part]);
      void answer(List<String> domains) => validateToolResume(
        current,
        AgentResume(
          restart: [
            AgentInterrupt(part).restart(
              legacy
                  ? {'authorized_network_domains': domains}
                  : {
                      'approved': true,
                      'approval_hash': 'hash',
                      'domains': domains,
                    },
            ),
          ],
        ),
      );
      answer(['example.com']);
      for (final invalid in [
        ['other.example'],
        ['example.com', 'other.example'],
        ['example.com', 'example.com'],
      ]) {
        expect(() => answer(invalid), throwsA(isA<ToolBatchException>()));
      }
    }
  });

  test(
    'a completed or unrelated request cannot be restarted by history lookup',
    () {
      final done = call(
        'action',
        'a',
        metadata: {
          'interrupt': {'type': 'mcp_tool_approval', 'approval_hash': 'first'},
          'pendingOutput': null,
        },
      );
      final pending = call(
        'action',
        'b',
        metadata: {
          'interrupt': {'type': 'mcp_tool_approval', 'approval_hash': 'second'},
        },
      );
      final current = Message(role: Role.model, content: [done, pending]);
      final correct = AgentInterrupt(
        pending,
      ).restart({'approved': false, 'approval_hash': 'second'});
      for (final resume in [
        AgentResume(),
        AgentResume(restart: [correct, correct]),
        AgentResume(
          restart: [
            correct,
            AgentInterrupt(
              done,
            ).restart({'approved': true, 'approval_hash': 'first'}),
          ],
        ),
        AgentResume(
          restart: [
            correct,
            AgentInterrupt(call('action', 'previous')).restart(),
          ],
        ),
        AgentResume(
          restart: [
            AgentInterrupt(
              pending,
            ).restart({'approved': true, 'approval_hash': 'first'}),
          ],
        ),
        AgentResume(
          restart: [
            AgentInterrupt(pending).restart({
              'approved': true,
              'approval_hash': 'second',
              'refresh': true,
            }),
          ],
        ),
        AgentResume(
          restart: [
            ToolRequestPart(
              toolRequest: pending.toolRequest,
              metadata: {...?correct.metadata, 'pendingOutput': 'forged'},
            ),
          ],
        ),
        AgentResume(respond: [AgentInterrupt(pending).respond('bypass')]),
        AgentResume(
          restart: [
            ToolRequestPart(
              toolRequest: ToolRequest(
                name: 'action',
                ref: 'b',
                input: {'id': 'changed'},
              ),
              metadata: correct.metadata,
            ),
          ],
        ),
      ]) {
        expect(
          () => validateToolResume(current, resume),
          throwsA(anyOf(isA<ToolBatchException>(), isA<GenkitException>())),
        );
      }
      validateToolResume(current, AgentResume(restart: [correct]));
    },
  );

  test('ambiguous model calls cannot execute the first tool', () async {
    final ai = Genkit(isDevEnv: false);
    addTearDown(ai.shutdown);
    var ran = 0;
    ai.defineTool<Map<String, dynamic>, String>(
      name: 'action',
      description: 'test only',
      inputSchema: .map(.string(), .dynamicSchema()),
      fn: (_, _) async {
        ran++;
        return .response('result');
      },
    );
    final guard = ai.defineGenerateMiddleware<void>(
      name: 'request_guard',
      create: (_, _) => ToolRequestGuard(),
    );
    final malformed = [
      [call('action', 'a'), call('action', 'a')],
      [call('action', 'a'), call('action', '')],
      [
        call(
          'action',
          'a',
          metadata: {
            'resumed': {'approved': true},
          },
        ),
      ],
      [
        call('action', 'a', metadata: {'pendingOutput': null}),
      ],
    ];
    for (var i = 0; i < malformed.length; i++) {
      ai.defineModel(
        name: 'malformed$i',
        fn: (_, _) async => ModelResponse(
          finishReason: FinishReason.stop,
          message: Message(role: Role.model, content: malformed[i]),
        ),
      );
      final agent = ai.defineAgent(
        name: 'invalid$i',
        model: modelRef('malformed$i'),
        toolNames: ['action'],
        use: [guard()],
        maxTurns: 2,
      );
      await expectLater(
        agent.chat().send(text: 'invalid'),
        throwsA(
          isA<AgentError>().having(
            (error) => error.toString(),
            'validation error',
            contains('工具请求'),
          ),
        ),
      );
      expect(ran, 0);
    }
  });
}
