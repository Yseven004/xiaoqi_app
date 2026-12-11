import 'package:genkit/experimental.dart';
import 'package:genkit/genkit.dart';
import 'package:test/test.dart';
import 'package:xiaoqi_genkit_server/src/agent_context_budget.dart';
import 'package:xiaoqi_genkit_server/src/model_limits.dart';
import 'package:xiaoqi_genkit_server/src/official_context_compression.dart';

ModelRequest input(String text, {int reserve = 8192}) => ModelRequest(
  messages: [
    Message(
      role: Role.user,
      content: [TextPart(text: text)],
    ),
  ],
  config: {'maxTokens': reserve},
);

void main() {
  late AgentContextBudget budget;
  late List<Map<String, Object?>> reports;
  late int calls;
  int? usage;
  Future<ModelResponse> call(
    ModelRequest request, {
    CancellationToken? cancel,
  }) => budget.model(request, ActionFnArg(cancel: cancel), (actual, _) async {
    calls++;
    expect(actual, same(request));
    return ModelResponse(
      finishReason: FinishReason.stop,
      usage: usage == null ? null : GenerationUsage(inputTokens: usage),
    );
  });

  setUp(() {
    reports = [];
    budget = AgentContextBudget(
      ModelLimits.siliconFlowBookSearchModel,
      report: reports.add,
    );
    calls = 0;
    usage = null;
  });

  test('applies the selected route and the requested output reserve', () async {
    final near = input('语' * 24571);
    await call(near);
    await expectLater(
      call(input('语' * 24572)),
      throwsA(isA<ModelContextLimitExceeded>()),
    );
    await call(input('语' * 24572, reserve: 4096));
    budget = AgentContextBudget(ModelLimits.deepSeekModelId);
    expect(budget.compressionThreshold(near), 80000);
    await call(input('语' * 24572));
    expect(calls, 3);
  });

  test(
    'reserves resolved tool schemas and system instructions with history',
    () async {
      final request = input('小问题');
      request.tools = [
        ToolDefinition(
          name: 'read',
          description: '资料工具',
          inputSchema: {
            'enum': ['语' * 13000],
          },
        ),
      ];
      request.messages = [
        Message(
          role: Role.system,
          content: [TextPart(text: '语' * 13000)],
        ),
        ...request.messages,
      ];
      expect(budget.compressionThreshold(request), lessThan(12000));
      await expectLater(
        call(request),
        throwsA(isA<ModelContextLimitExceeded>()),
      );
      expect(calls, 0);
    },
  );

  test(
    'image transport bytes and snapshot metadata are excluded, tool results count',
    () async {
      final image = 'data:image/png;base64,' + ('A' * 200000);
      final request = ModelRequest(
        messages: [
          Message(
            role: Role.user,
            metadata: {'query': '旧' * 40000},
            content: [
              MediaPart(
                media: Media(url: image, contentType: 'image/png'),
              ),
              TextPart(text: '看图'),
            ],
          ),
        ],
      );
      await call(request);
      expect(
        reports.single['estimated_input_tokens'],
        inInclusiveRange(1024, 1040),
      );
      request.messages = [
        ...request.messages,
        Message(
          role: Role.tool,
          content: [
            ToolResponsePart(
              toolResponse: ToolResponse(
                name: 'read',
                ref: '1',
                output: '语' * 24576,
              ),
            ),
          ],
        ),
      ];
      await expectLater(
        call(request),
        throwsA(isA<ModelContextLimitExceeded>()),
      );
      expect(calls, 1);
    },
  );

  test(
    'provider observations calibrate this route, missing usage stays unknown',
    () async {
      final request = input('x' * 200);
      usage = 420;
      await call(request);
      expect(reports.first['provider_input_tokens'], 420);
      usage = null;
      await call(request);
      expect(reports.last['estimated_input_tokens'], 420);
      expect(reports.last.containsKey('provider_input_tokens'), isFalse);
      expect(reports.last.toString(), isNot(contains('xxxxxxxx')));
      final cancel = CancellationController()..cancel();
      await expectLater(call(request, cancel: cancel.token), throwsA(anything));
      expect(calls, 2);
    },
  );

  test(
    'a single oversized user input stops before summary and stays intact',
    () {
      final request = input('语' * 25000);
      expect(
        () => budget.compressionThreshold(request),
        throwsA(isA<ModelContextLimitExceeded>()),
      );
      expect(request.messages.single.content.single.text, hasLength(25000));
    },
  );

  test(
    'failed official summary uses its bounded fallback and retains the transcript',
    () async {
      var summaries = 0;
      final compression = OfficialContextCompression(
        summarize: (_, _) async {
          summaries++;
          throw StateError('summary unavailable');
        },
      );
      final request = input('保留问题');
      request.messages = [
        for (var i = 0; i < 20; i++)
          Message(
            role: i.isEven ? Role.user : Role.model,
            content: [TextPart(text: '历史' * 2500)],
          ),
        ...request.messages,
      ];
      final result = await compression.compress(
        request.messages,
        maxInputTokens: budget.compressionThreshold(request),
      );
      expect(summaries, 1);
      expect(result.history.last.content.single.text, '保留问题');
      expect(
        result.history
            .expand((m) => m.content)
            .where((p) => p.text == '历史' * 2500),
        hasLength(20),
      );
      expect(result.messages.last.content.single.text, '保留问题');
      request.messages = result.messages;
      await call(request);
      expect(calls, 1);
    },
  );

  test(
    'official Agent stream and response return the usable context error',
    () async {
      final ai = Genkit(isDevEnv: false, promptDir: null);
      final model = ai.defineModel(
        name: 'budget_fixture',
        fn: (_, _) async {
          calls++;
          throw StateError(
            'context_length_exceeded (private provider details)',
          );
        },
      );
      final agent = ai.defineAgent(
        name: 'budget_test_agent',
        model: model,
        use: [budget.register(ai, 'guard')],
      );
      for (final size in [25000, 30]) {
        final turn = agent.chat().sendStream(text: '语' * size);
        final failsSafely = throwsA(
          isA<AgentError>()
              .having(
                (e) => e.message,
                'message',
                contains(ModelContextLimitExceeded.guidance),
              )
              .having(
                (e) => e.message,
                'sanitized message',
                isNot(contains('private provider details')),
              ),
        );
        await Future.wait([
          expectLater(turn.response, failsSafely),
          expectLater(turn.stream.drain<void>(), failsSafely),
        ]);
      }
      expect(calls, 1);
    },
  );
}
