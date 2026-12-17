import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:genkit/genkit.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:xiaoqi_genkit_server/src/agent_runtime.dart';
import 'package:xiaoqi_genkit_server/src/agent_turn_observation.dart';
import 'package:xiaoqi_genkit_server/src/image_service.dart';
import 'package:xiaoqi_genkit_server/src/store.dart';

/// Runs the actual locked Genkit tool loop against a local model fixture.
Future<void> main(List<String> args) async {
  final scenario = args.single;
  final dir = Directory.systemTemp.createTempSync('pi-stream-');
  final store = CloudStore(root: dir.path);
  const key = 'task/personal/stream';
  store.put(key, {
    'task_id': 'stream',
    'status': 'running',
    'artifacts': [],
  }, null);
  final firstText = Completer<void>();
  final order = <String>[];
  var latest = 0;
  final images = ImageService(
    store,
    apiKey: 'fixture',
    client: MockClient((request) async {
      order.add('image_submitted');
      await firstText.future.timeout(const Duration(seconds: 10));
      return http.Response('{"data":[{"b64_json":"iVBORw=="}]}', 200);
    }),
  );
  final observation = AgentTurnObservation(
    taskId: 'stream',
    sessionId: 'isolated',
    requestId: 'local',
    onModel: (_) {
      if (scenario != 'steer-burst' || latest != 1) return;
      final task = store.get(key)!;
      final entries = task.value['steering_instructions'] as List;
      // The classifier has returned its stale clarification, but control
      // has not yet passed back to the steering middleware.
      if (entries.first['status'] != 'applying') return;
      store.put(key, {
        ...task.value,
        'steering_instructions': [
          ...entries,
          for (final i in [2, 3])
            {
              'message_id': 'change-$i',
              'content': i == 2 ? '说明原因' : '最后改为每天 20 分钟',
              'sequence': i,
              'status': 'received',
            },
        ],
      }, task.revision);
      latest = 3;
    },
    checkTool: (_) {},
    checkRoute: (_) {},
    checkAuthority: () {},
    latestSteeringSequence: () => latest,
  );
  final prompt = switch (scenario) {
    'image' => '解释第一性原理并配图',
    'preference' => '题目：要生成图片吗？选项一：生成图片。回答：不要。',
    _ => '请先写计划，问一下阅读时间',
  };
  final events = <Map<String, Object?>>[];
  final streamed = StringBuffer();
  try {
    final result = await observation.run(
      () => GenkitXiaoqiAgentRuntime(store, images).runAgentTurn(
        tenantId: 'personal',
        taskId: 'stream',
        request: {
          'model_id': 'deepseek-flash',
          'current_turn_text': prompt,
          'inline_questions': scenario != 'legacy',
          'inline_artifacts': true,
          if (scenario == 'suffix') 'text_continuation_of': 'stopped',
          if (scenario == 'preference') 'intent_mode': 'question_answer',
        },
        messages: [
          Message(
            role: Role.user,
            content: [TextPart(text: prompt)],
          ),
        ],
        onProcessEvent: (event) {
          events.add(event);
          if (event['type'] == 'tool_succeeded' &&
              event['tool'] == 'generate_image') {
            order.add('image_ready');
          }
        },
        onChunk: (chunk) {
          for (final part in chunk.modelChunk?.content ?? const <Part>[]) {
            if (!part.isText) continue;
            streamed.write(part.text);
            if (firstText.isCompleted) continue;
            firstText.complete();
            order.add('first_text');
            if (scenario.startsWith('steer')) {
              final task = store.get(key)!;
              store.put(key, {
                ...task.value,
                'steering_instructions': [
                  {
                    'message_id': 'change',
                    if (scenario == 'steer-preference')
                      'intent_mode': 'question_answer',
                    'content': '改为每天 40 分钟',
                    'sequence': 1,
                    'status': 'received',
                  },
                ],
              }, task.revision);
              latest = 1;
              final base = Uri.parse(
                Platform.environment['DEEPSEEK_BASE_URL']!,
              );
              unawaited(http.get(base.resolve('/steered')));
            }
          }
        },
        cancellation: CancellationController().token,
      ),
    );
    final summary = {
      'finish': result.finishReason?.value,
      'stream': streamed.toString(),
      'text': result.text,
      'order': order,
      'events': events,
      'receipts': store.get(key)!.value['steering_instructions'],
    };
    stdout.writeln('STREAM_RESULT:' + jsonEncode(summary));
  } finally {
    store.close();
    dir.deleteSync(recursive: true);
  }
}
