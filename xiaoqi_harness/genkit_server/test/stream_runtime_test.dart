import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

import 'support/compiled_runtime_fixture.dart';

void main() {
  for (final scenario in [
    'inline',
    'legacy',
    'steer',
    'steer-clarify',
    'steer-cancel',
    'steer-burst',
    'image',
    'suffix',
    'preference',
    'steer-preference',
  ]) {
    test('native Genkit stream / $scenario', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final steered = Completer<void>();
      var requests = 0;
      var classifications = 0;
      const clarification = '你想让我补充哪一点？';
      const prefix = '| 日期 | 页数 |\n|---|---|\n| 周一 | 10 |\n\n';
      const suffix = '周二接着读。';
      server.listen((request) async {
        final out = request.response;
        if (request.uri.path == '/steered') {
          steered.complete();
          await out.close();
          return;
        }
        final body = jsonDecode(await utf8.decoder.bind(request).join()) as Map;
        if (body['stream'] != true) {
          classifications++;
          final unclear =
              scenario == 'steer-clarify' ||
              scenario == 'steer-burst' && classifications == 1;
          out.headers.contentType = ContentType.json;
          out.write(
            jsonEncode({
              'id': 'classify',
              'choices': [
                {
                  'index': 0,
                  'message': {
                    'role': 'assistant',
                    'content': jsonEncode({
                      'mode': unclear
                          ? 'clarify'
                          : scenario == 'steer-cancel'
                          ? 'cancel'
                          : scenario == 'image'
                          ? 'create'
                          : 'answer',
                      'image_count': scenario == 'image' ? 1 : 0,
                      'answer_required': true,
                      'skill_ids': [],
                      'connection_ids': [],
                      'target_artifact_id': null,
                      'clarification': unclear ? clarification : null,
                    }),
                  },
                  'finish_reason': 'stop',
                },
              ],
            }),
          );
          await out.close();
          return;
        }
        requests++;
        out.headers.contentType = ContentType(
          'text',
          'event-stream',
          charset: 'utf-8',
        );
        out.bufferOutput = false;
        void send(Map delta, [String? reason]) {
          out.write(
            'data: ' +
                jsonEncode({
                  'id': 'test',
                  'choices': [
                    {'index': 0, 'delta': delta, 'finish_reason': reason},
                  ],
                }) +
                '\n\n',
          );
        }

        if (scenario == 'suffix' || scenario == 'preference') {
          expect(body['tools'] ?? const [], isEmpty);
          send({'content': suffix});
          send({}, 'stop');
        } else if (scenario != 'image' && requests == 1) {
          send({'content': prefix});
          if (scenario.startsWith('steer')) {
            await out.flush();
            await steered.future.timeout(const Duration(seconds: 10));
            send({'content': '过期文字'});
          }
          send({
            'tool_calls': [
              {
                'index': 0,
                'id': 'q1',
                'type': 'function',
                'function': {
                  'name': 'ask_user',
                  'arguments': jsonEncode({
                    'questions': [
                      {
                        'id': 'time',
                        'question': '每天读多久？',
                        'selection_mode': 'single',
                        'required': true,
                        'options': ['20 分钟', '40 分钟'],
                        if (scenario == 'inline') ...{
                          'option_details': ['轻松', '专注'],
                          'recommended_index': 1,
                        },
                      },
                    ],
                  }),
                },
              },
            ],
          });
          send({}, 'tool_calls');
        } else {
          if (scenario == 'steer-preference') {
            expect(body['tools'] ?? const [], isEmpty);
          }
          if (scenario == 'steer-burst') {
            final view = jsonEncode(body['messages']);
            expect(view, contains('最后改为每天 20 分钟'));
            expect(
              view.indexOf('改为每天 40 分钟'),
              lessThan(view.indexOf('最后改为每天 20 分钟')),
            );
          }
          if (scenario.startsWith('steer'))
            expect(jsonEncode(body['messages']), contains('改为每天 40 分钟'));
          send({'content': suffix});
          send({}, 'stop');
        }
        out.write('data: [DONE]\n\n');
        await out.close();
      });
      try {
        final process = await CompiledRuntimeFixture().run(
          'test/support/stream_runtime_fixture.dart',
          scenario,
          environment: {
            'DEEPSEEK_API_KEY': 'local-test',
            'DEEPSEEK_BASE_URL': 'http://127.0.0.1:${server.port}/v1',
            'XIAOQI_CAPTURE_TRACES': '0',
          },
        );
        expect(
          process.exitCode,
          0,
          reason: process.stdout.toString() + process.stderr.toString(),
        );
        final row = process.stdout
            .toString()
            .split('\n')
            .firstWhere((s) => s.startsWith('STREAM_RESULT:'));
        final result =
            jsonDecode(row.substring('STREAM_RESULT:'.length)) as Map;
        if (scenario == 'legacy') {
          expect(requests, 1);
          expect(result['finish'], 'interrupted');
          return;
        }
        expect(result['finish'], 'stop');
        if (scenario == 'suffix' || scenario == 'preference') {
          expect(result['order'], ['first_text']);
          expect(result['text'], suffix);
          expect(requests, 1);
          return;
        }
        if (scenario == 'image') {
          expect(result['order'], [
            'image_submitted',
            'first_text',
            'image_ready',
          ]);
          expect(result['text'], suffix);
          return;
        }
        final questions = (result['events'] as List).where(
          (event) => event['type'] == 'inline_questions',
        );
        if (scenario == 'inline') {
          final question = questions.single['questions'].single;
          expect(question['required'], false);
          expect(question['recommended_index'], 1);
          expect(question['option_details'], ['轻松', '专注']);
        } else {
          expect(questions, isEmpty);
          final receipts = result['receipts'] as List;
          expect(
            receipts.map((r) => r['sequence']),
            scenario == 'steer-burst' ? [1, 2, 3] : [1],
          );
          expect(receipts.map((r) => r['status']), everyElement('applied'));
        }
        if (scenario == 'steer-clarify' || scenario == 'steer-cancel') {
          final reply = scenario == 'steer-clarify'
              ? clarification
              : '已停止本轮操作。';
          expect(requests, 1);
          expect(result['stream'], prefix + reply);
          expect(result['text'], prefix + reply);
          return;
        }
        expect(requests, 2);
        expect(result['stream'], prefix + suffix);
        expect(result['text'], prefix + suffix);
      } finally {
        await server.close(force: true);
      }
    }, timeout: const Timeout(Duration(minutes: 2)));
  }
}
