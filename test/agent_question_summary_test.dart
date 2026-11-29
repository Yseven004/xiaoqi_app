import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xiaoqi_app/widgets/agent_question_summary.dart';

void main() {
  test('uses exact UTF-16 suffix anchors and drops replayed submissions', () {
    const body = '开头📖：先问，然后说：再问，结束。';
    final firstOffset = body.indexOf('，');
    final first = {
      'task_id': 't',
      'interrupt_ref': 'a',
      'offset': firstOffset,
      'prefix_tail': '📖：先问',
    };
    final second = {
      'task_id': 't',
      'interrupt_ref': 'b',
      'offset': firstOffset + 2,
      'prefix_tail': '再问',
    };
    final segments = splitAgentReplyAtQuestions(body, [first, second, first]);
    expect(
      segments.map(
        (segment) => switch (segment) {
          AgentReplyText(:final text) => text,
          AgentReplyQuestion(:final value) => value['interrupt_ref'],
        },
      ),
      ['开头📖：先问', 'a', '，然后说：再问', 'b', '，结束。'],
    );
  });

  test(
    'keeps legacy and rewritten anchors ordered and outside surrogate pairs',
    () {
      const body = '📖正文';
      final segments = splitAgentReplyAtQuestions(body, [
        {'task_id': 'legacy'},
        {'offset': 1},
        {'offset': 3, 'prefix_tail': '已被替换的内容'},
        {'offset': 99},
      ]);
      expect(segments.whereType<AgentReplyQuestion>(), hasLength(4));
      expect(segments.whereType<AgentReplyText>().single.text, body);
      expect(segments.last, isA<AgentReplyQuestion>());
    },
  );

  testWidgets(
    'expands the submitted options, free text and skipped question in order',
    (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: AgentQuestionSummary(
              value: {
                'questions': [
                  {'id': 'q1', 'question': '要保留哪些字段？'},
                  {'id': 'q2', 'question': '还有补充吗？'},
                ],
                'draft': {
                  'q1': {
                    'selected_options': ['日期', '作者'],
                    'custom_text': '没有作者时留空',
                  },
                },
              },
            ),
          ),
        ),
      );
      expect(find.text('要保留哪些字段？'), findsNothing);
      await tester.tap(find.text('已提交问答（2 题）'));
      await tester.pump();
      expect(find.text('日期、作者\n没有作者时留空'), findsOneWidget);
      expect(find.text('还有补充吗？'), findsOneWidget);
      expect(find.text('未回答'), findsOneWidget);
      await tester.tap(find.text('已提交问答（2 题）'));
      await tester.pump();
      expect(find.text('未回答'), findsNothing);
    },
  );
}
