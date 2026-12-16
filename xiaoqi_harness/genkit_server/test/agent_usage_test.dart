import 'dart:convert';
import 'package:test/test.dart';
import 'package:xiaoqi_genkit_server/src/agent_usage.dart';

void main() {
  test(
    'filter before paging, split attempts, missing samples, distinct source devices',
    () {
      Map<String, dynamic> record(int i) {
        final a = beginUsage(
          {},
          'first',
          100,
          learningId: 1,
          title: '经济学',
          device: i.isEven ? 'a' : 'b',
        );
        final b = beginUsage(
          {...a, ...finishUsage(a, 'waiting_for_user', 120)},
          'resume',
          140,
        );
        return {
          ...b,
          ...finishUsage(b, 'completed', 180),
          'task_id': 'task-$i',
          'status': 'completed',
          'last_model_id': 'private-fixture',
          'context': {'model': 'private-fixture'},
          'calls': [
            {'id': 'a', 'at': 105, 'input': 50, 'output': 0},
            {'id': 'b', 'at': 148, 'input': 20},
            {'id': 'b', 'at': 148, 'input': 20},
          ],
        };
      }

      final data = List.generate(34, record);
      final first = usageSummary(data, {}, 200);
      expect(first['tasks'], 34);
      expect(first['options'], hasLength(2));
      expect(first['items'], hasLength(20));
      expect(first['totals']['count'], 68);
      expect(first['totals']['output_samples'], 34);
      expect(jsonEncode(first), isNot(contains('private-fixture')));
      final page = usageSummary(data, {'cursor': first['next']}, 200);
      expect(page['items'], hasLength(14));
      expect(page['totals'], first['totals']);
      expect(
        (page['items'] as List)
            .map((x) => x['key'])
            .toSet()
            .intersection(
              (first['items'] as List).map((x) => x['key']).toSet(),
            ),
        isEmpty,
      );
      final partial = usageSummary(data, {
        'learning': data.first['learning_key'],
        'from': '110',
        'until': '155',
      }, 200);
      expect(partial['tasks'], 17);
      expect(partial['states'], {'running': 17});
      expect(partial['totals']['duration_ms'], 17 * 25);
      expect(partial['totals']['waiting_ms'], 17 * 20);
      expect(partial['totals']['input'], 340);
      expect(partial['totals']['output'], isNull);
      expect(usageSummary(data, {'until': '100'}, 200)['tasks'], 0);
      final waiting = usageSummary(data, {'from': '130', 'until': '150'}, 200);
      expect(waiting['totals']['waiting_ms'], 34 * 10);
      expect(waiting['totals']['duration_ms'], 34 * 10);
      final failed = usageSummary(
        [
          {...data.first, 'status': 'failed', 'error_type': 'SocketException'},
        ],
        {},
        200,
      );
      expect(failed['items'].single['failure'], 'connection');
      expect(jsonEncode(failed), isNot(contains('SocketException')));
    },
  );
  test('unscoped historical aggregates never appear as per-day usage', () {
    final source = [
      {
        'task_id': 'old',
        'model_calls': 4,
        'input_tokens': 34,
        'started_at_ms': 1,
        'status': 'completed',
      },
    ];
    expect(usageSummary(source, {}, 60)['totals']['count'], 4);
    expect(usageSummary(source, {'from': '1'}, 60)['items'], isEmpty);
    expect(usageSummary(source, {'from': '1'}, 60)['missing'], 1);
  });
}
