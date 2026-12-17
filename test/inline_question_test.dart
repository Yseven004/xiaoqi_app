import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xiaoqi_app/config/release.dart';
import 'package:xiaoqi_app/features/ai_study_annotation/data/ai_conversation_history.dart';
import 'package:xiaoqi_app/features/ai_study_annotation/domain/inline_question.dart';
import 'package:xiaoqi_app/features/capabilities/data/capability_cloud_sync.dart';
import 'package:xiaoqi_app/widgets/inline_question_panel.dart';

InlineQuestion _create({bool single = false}) => InlineQuestion.receive(
  {
    'id': 'question-group',
    'questions': [
      {
        'id': 'duration',
        'question': '每天训练多久？',
        'options': ['20 分钟', '30 分钟'],
        'option_details': ['轻松的开始', '周末可以延长'],
        'recommended_index': 0,
      },
      if (!single)
        {
          'id': 'week',
          'question': '每周哪几天？',
          'selection_mode': 'multiple',
          'options': ['周二', '周日'],
        },
    ],
  },
  taskId: 't',
  parentId: 'p',
  prefix: '先准备好运动鞋。',
)!;

InlineQuestion _stored(AiConversationMessage message) {
  final entry = (message.agentClarification!['submissions'] as List).single;
  return InlineQuestion.read(entry as Map)!;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'question origin survives persistence and editing without changing legacy messages',
    () {
      final message = AiConversationMessage(
        text: 'π 问「请选择」\n我的回答是「整理笔记」',
        isUser: true,
        isQuestionAnswer: true,
        createdAt: DateTime.now(),
      );
      final stored = message.toJson();
      final restored = AiConversationMessage.fromJson(
        jsonDecode(jsonEncode(stored)),
      );
      expect(restored.copyWith(text: '修改后的回答').isQuestionAnswer, isTrue);
      stored.remove('is_question_answer');
      final ordinary = AiConversationMessage.fromJson(stored);
      expect(ordinary.isQuestionAnswer, isFalse);
      expect(ordinary.toJson(), isNot(contains('is_question_answer')));
    },
  );

  test('only panel answers mark steering as question_answer', () async {
    FlutterSecureStorage.setMockInitialValues({
      'xiaoqi.capabilities.device_token.v1': 'test-token',
      'xiaoqi.auth.method.v1': 'email',
      'xiaoqi.auth.email.v1': 'owner@example.com',
    });
    final requests = <Map>[];
    final cloud = CapabilityCloudSync.forTesting(
      MockClient((request) async {
        if (request.url.path == '/health') {
          return http.Response(
            jsonEncode({
              'release_id': releaseId,
              'api_contract_version': apiContractVersion,
            }),
            200,
          );
        }
        expect(request.url.path, endsWith('/agent/tasks/t/instructions'));
        requests.add(jsonDecode(utf8.decode(request.bodyBytes)) as Map);
        return http.Response('{}', 200);
      }),
    );
    for (final panel in [true, false]) {
      expect(
        await cloud.sendAgentTaskSteering(
          taskId: 't',
          messageId: panel ? 'answer' : 'manual',
          sequence: panel ? 1 : 2,
          content: '整理笔记',
          questionAnswer: panel,
        ),
        isTrue,
      );
    }
    expect(requests, hasLength(2));
    expect(requests.first['intent_mode'], 'question_answer');
    expect(requests.last.containsKey('intent_mode'), isFalse);
  });

  testWidgets(
    'failed dispatch leaves the same choices and editor available for retry',
    (tester) async {
      final group = _create(single: true);
      final submissions = <Map<String, Object?>>[];
      var pending = false;
      late StateSetter update;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) {
                update = setState;
                return IgnorePointer(
                  ignoring: pending,
                  child: InlineQuestionPanel(
                    initial: group,
                    onAction: (action, data) {
                      if (action != 'question_submit') return;
                      submissions.add(data);
                      setState(() => pending = true);
                    },
                  ),
                );
              },
            ),
          ),
        ),
      );
      await tester.tap(find.text('20 分钟'));
      await tester.enterText(find.byType(TextField), '周末多十分钟');
      await tester.tap(find.text('发送'));
      await tester.pumpAndSettle();
      expect(submissions, hasLength(1));
      final position = tester.getCenter(find.text('发送'));
      await tester.tapAt(position);
      await tester.pumpAndSettle();
      expect(submissions, hasLength(1));
      update(() => pending = false);
      await tester.pumpAndSettle();
      expect(find.text('周末多十分钟'), findsOneWidget);
      expect(
        tester.widget<TextField>(find.byType(TextField)).focusNode!.hasFocus,
        isFalse,
      );
      await tester.tap(find.text('发送'));
      await tester.pumpAndSettle();
      expect(submissions, hasLength(2));
      expect(submissions.last, submissions.first);
      expect((submissions.last['draft'] as Map)['duration'], {
        'selected_options': ['20 分钟'],
        'custom_text': '周末多十分钟',
      });
    },
  );

  test(
    'a typed answer must match the question, not an unsent draft or ambiguous number',
    () {
      final group = _create().update(
        draft: {
          'week': {'skipped': true},
        },
      );
      expect(group.needsAttention, isTrue);
      expect(group.matchSentText('做 40 个'), isNull);
      expect(group.matchSentText('别做 40 分钟'), isNull);
      expect(group.matchSentText('每天 40 分钟？'), isNull);
      final answer = group.matchSentText('每天 40 分钟')!;
      expect(answer.needsAttention, isFalse);
      expect(answer.complete, isFalse);
      expect(answer.submissionText, isEmpty);
      final remaining = answer.update(
        index: 1,
        draft: {
          'week': {
            'selected_options': ['周二', '周日'],
          },
        },
      );
      expect(remaining.submissionText, 'π 问「每周哪几天？」\n我的回答是「周二、周日」');
      final restored = InlineQuestion.read(
        jsonDecode(jsonEncode(remaining.toJson())) as Map,
      )!;
      expect(restored.index, 1);
      expect(restored.draft, remaining.draft);
      expect(restored.answers, remaining.answers);
      expect(restored.offset, remaining.offset);
    },
  );

  test(
    'draft updates during turnEnd keep the reply, and answering one branch leaves its sibling intact',
    () async {
      SharedPreferences.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      final history = AiConversationHistoryService(preferences: preferences);
      final now = DateTime(2026);
      final parent = AiConversationMessage(
        id: 'p',
        isUser: true,
        text: '帮我安排训练',
        createdAt: now,
        agentTaskId: 't',
      );
      final record = AiConversationRecord.empty().copyWith(nodes: [parent]);
      await history.saveTransactional(record);
      final group = _create();
      await history.saveInlineQuestion(record.id, group);
      final snapshot = (await history.get(record.id))!;
      final draft = group.update(
        index: 1,
        draft: {
          'week': {'custom_text': '周三腿部训练'},
          'duration': {'skipped': true},
        },
      );
      final answer = snapshot.appendAnswerVersion(
        'p',
        AiConversationMessage(
          id: 'a',
          isUser: false,
          text: '先准备好运动鞋。',
          createdAt: now,
          agentTaskId: 't',
          agentClarification: {
            'submissions': [group.toJson()],
          },
        ),
      );
      final withSibling = answer.appendAnswerVersion(
        'p',
        AiConversationMessage(
          id: 'b',
          isUser: false,
          text: '新的训练计划',
          createdAt: now,
          agentTaskId: 'new',
        ),
      );
      await Future.wait([
        history.saveInlineQuestion(record.id, draft),
        history.saveTransactional(withSibling),
      ]);
      final reload = AiConversationHistoryService(preferences: preferences);
      final restored = (await reload.get(record.id))!;
      expect(restored.messages.last.id, 'b');
      expect(restored.nodeById('b')!.agentClarification, isNull);
      expect(_stored(restored.nodeById('a')!).draft, draft.draft);
      expect(_stored(restored.nodeById('a')!).index, 1);
      expect(_stored(restored.nodeById('p')!).draft, draft.draft);
      final accepted = draft.update(
        answers: draft.pendingAnswers,
        draft: {
          'duration': {'skipped': true},
        },
      );
      await reload.saveInlineQuestion(record.id, accepted);
      final saved = (await reload.get(record.id))!;
      expect(_stored(saved.nodeById('a')!).needsAttention, isFalse);
      expect(saved.nodeById('b')!.agentClarification, isNull);
      expect(saved.messages.last.id, 'b');
    },
  );

  testWidgets('collapsed prompt shows only titles and opens only from 回答问题', (
    tester,
  ) async {
    final group = _create(single: true);
    int opened = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: InlineQuestionPrompt(group: group, onOpen: () => opened++),
        ),
      ),
    );
    expect(find.text('轻松的开始'), findsNothing);
    expect(find.text('20 分钟'), findsNothing);
    await tester.tap(find.text('每天训练多久？'));
    expect(opened, 0);
    await tester.tap(find.text('回答问题'));
    expect(opened, 1);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: InlineQuestionPanel(initial: group, onAction: (_, _) {}),
        ),
      ),
    );
    expect(find.text('上一题'), findsNothing);
    expect(find.text('下一题'), findsNothing);
    expect(find.text('问题'), findsOneWidget);
    expect(
      tester.widget<TextField>(find.byType(TextField)).focusNode!.hasFocus,
      isFalse,
    );
  });

  testWidgets(
    'multi-select and draft restore on a narrow device with large text',
    (tester) async {
      final group = _create().update(
        index: 1,
        draft: {
          'week': {
            'custom_text': '上肢',
            'selected_options': ['周日'],
          },
        },
      );
      final actions = <Map<String, Object?>>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MediaQuery(
              data: const MediaQueryData(textScaler: TextScaler.linear(1.8)),
              child: SizedBox(
                width: 296,
                height: 315,
                child: InlineQuestionPanel(
                  initial: group,
                  onAction: (name, value) => actions.add(value),
                ),
              ),
            ),
          ),
        ),
      );
      expect(find.text('上肢'), findsOneWidget);
      await tester.ensureVisible(find.text('周二'));
      await tester.tap(find.text('周二'));
      await tester.pumpAndSettle();
      expect(actions.last['current_index'], 1);
      expect((actions.last['draft'] as Map)['week'], {
        'custom_text': '上肢',
        'selected_options': ['周日', '周二'],
      });
      expect(tester.takeException(), isNull);
    },
  );
}
