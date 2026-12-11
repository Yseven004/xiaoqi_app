import 'dart:convert';
import 'package:genkit/genkit.dart';
import 'package:genkit/experimental.dart';
import 'package:test/test.dart';
import 'package:xiaoqi_genkit_server/src/device_memory_context.dart';

void main() {
  test(
    'official Agent uses memory for inference and keeps the saved chat clean',
    () async {
      final ai = Genkit(isDevEnv: false, promptDir: null);
      const marker = '测试用记忆标记';
      late ModelRequest observed;
      final model = ai.defineModel(
        name: 'device_memory_fixture',
        fn: (request, _) async {
          observed = request;
          return ModelResponse(
            message: Message(
              role: Role.model,
              content: [TextPart(text: '已回答')],
            ),
            finishReason: FinishReason.stop,
            request: GenerateRequest(messages: request.messages),
          );
        },
      );
      final plugin = ai.defineGenerateMiddleware<void>(
        name: 'test_device_memory',
        create: (_, _) => DeviceMemoryContext([marker]),
      );
      final agent = ai.defineAgent(
        name: 'memory_fixture_agent',
        store: InMemorySessionStore(),
        model: model,
        use: [plugin()],
      );
      final result = await agent.chat().send(text: '请回答');
      expect(jsonEncode(observed.toJson()), contains(marker));
      final saved = await agent.getSnapshot(snapshotId: result.snapshotId);
      expect(saved, isNotNull);
      expect(jsonEncode(saved!.raw.toJson()), isNot(contains(marker)));
      expect(result.text, '已回答');
    },
  );
  test('bounded memory reaches only current user inference copy', () {
    String encoded(Object value) =>
        base64UrlEncode(utf8.encode(jsonEncode(value)));
    final items = readDeviceMemory(encoded(['我喜欢用中文回答']));
    expect(items, ['我喜欢用中文回答']);
    for (final data in [
      null,
      '!bad',
      encoded(['a', 'b', 'c', 'd']),
      encoded(['a' * 161]),
      encoded(['a\nb']),
      encoded({'a': 1}),
    ]) {
      expect(readDeviceMemory(data), isEmpty);
    }
    final request = ModelRequest(
      messages: [
        Message(
          role: Role.system,
          content: [TextPart(text: 'system')],
        ),
        Message(
          role: Role.user,
          content: [TextPart(text: 'old')],
        ),
        Message(
          role: Role.user,
          content: [TextPart(text: 'new')],
        ),
      ],
    );
    final original = jsonEncode(request.toJson());
    final inference = DeviceMemoryContext(items).forInference(request);
    expect(jsonEncode(request.toJson()), original);
    expect(
      jsonEncode(inference.messages.take(2).map((m) => m.toJson()).toList()),
      isNot(contains(items.single)),
    );
    expect(inference.messages.last.content.first.text, contains(items.single));
    expect(inference.messages.last.content.last.text, 'new');
  });
}
