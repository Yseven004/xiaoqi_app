import 'dart:async';
import 'package:genkit/genkit.dart';
import 'package:test/test.dart';
import 'package:xiaoqi_genkit_server/src/agent_background.dart';
import 'package:xiaoqi_genkit_server/src/agent_context_budget.dart';
import 'package:xiaoqi_genkit_server/src/agent_evaluation.dart';
import 'package:xiaoqi_genkit_server/src/agent_turn_observation.dart';
import 'package:xiaoqi_genkit_server/src/model_limits.dart';

void main() {
  test(
    'reports only numeric usage, exact route tariffs and allowlisted metadata',
    () {
      final sample = addModelSample({}, {
        'model_id': 'm',
        'provider_input_tokens': 0,
      });
      expect(sample['input_tokens'], 0);
      expect(sample['usage_samples'], 0);
      expect(aggregateAgentUsage([sample])['output_tokens'], isNull);
      expect(aggregateAgentUsage([])['estimated_cost_usd'], isNull);
      final rates = {
        'm': {'input': 2, 'output': 4},
      };
      expect(estimateModelCost('m', 1000000, 500000, rates), 4);
      expect(estimateModelCost('m', null, 1, rates), isNull);
      expect(estimateModelCost('other', 1, 1, rates), isNull);
      final safe = AgentTurnObservation.record('tool_dispatch', 'task', {
        'tool_name': 'read_task_material',
        'visual_brief': 'private',
        'prompt': 'private',
        'input_fields': ['private'],
        'error': 'private',
        'error_type': 'private with spaces',
      });
      expect(safe.toString(), isNot(contains('private')));
    },
  );

  test('nested asynchronous agent inherits pre-dispatch authority', () async {
    final executed = <String>[];
    final guard = AgentContextBudget(ModelLimits.deepSeekModelId);
    Future<ToolResult> dispatch(String name) => guard.tool(
      ToolRequestPart(
        toolRequest: ToolRequest(name: name, input: {}),
      ),
      ActionFnArg(),
      (_, _) async {
        executed.add(name);
        return ToolResult.response('ok');
      },
    );
    await AgentTurnObservation(
      taskId: 'a',
      sessionId: 's',
      requestId: 'r',
      onModel: (_) {},
      checkRoute: (_) {},
      checkAuthority: () {},
      checkTool: (name) {
        if (!backgroundReadTools.contains(name))
          throw StateError('foreground required');
      },
    ).run(() async {
      await dispatch('delegate_to_reading_companion');
      await Future.microtask(() async {
        await dispatch('read_task_material');
        await expectLater(dispatch('edit_task_text_file'), throwsStateError);
      });
    });
    expect(executed, ['delegate_to_reading_companion', 'read_task_material']);
  });

  test('tool repetitions and order need independent evidence', () {
    const labels = {
      'tool_calls': ['read', 'check'],
    };
    for (final calls in [
      ['read', 'read', 'check'],
      ['check', 'read'],
    ]) {
      expect(scoreAgentCase(labels, {'tool_calls': calls})['tool_sequence'], 0);
    }
    expect(scoreAgentCase(labels, {})['tool_sequence'], isNull);
    expect(
      scoreAgentCase(labels, {
        'tool_calls': [null],
      })['tool_sequence'],
      isNull,
    );
  });

  test(
    'read-only recovery can exclude duplicates, other operations need receipts',
    () {
      const read = {
        'a': {'effect': 'read'},
      };
      const write = {
        'b': {'effect': 'external'},
      };
      expect(duplicateEffectsFromOperations({}, read), isFalse);
      expect(duplicateEffectsFromOperations(read, read), isFalse);
      expect(duplicateEffectsFromOperations(write, read), isNull);
      expect(duplicateEffectsFromOperations(read, write), isNull);
      expect(duplicateEffectsFromOperations({}, {'b': {}}), isNull);
    },
  );

  test(
    'evaluators report missing evidence separately and use independent labels',
    () async {
      final ai = Genkit(isDevEnv: false, promptDir: null);
      addTearDown(ai.shutdown);
      registerAgentEvaluators(ai);
      final reference = {
        'tools': ['a'],
        'tool_calls': ['a', 'extra'],
        'retrieved_ids': ['a', 'b'],
        'cited_ids': ['a'],
        'memory_ids': ['a', 'b'],
        'retained_facts': ['a', 'b'],
        'recovery': {
          'task_id': 't',
          'snapshot_id': 'before',
          'session_id': 's',
        },
      };
      final output = {
        'tools': ['a', 'extra'],
        'tool_calls': ['a', 'extra'],
        'retrieved_ids': ['a'],
        'cited_ids': ['b', 'a'],
        'memory_ids': <String>[],
        'compressed': true,
        'retained_facts': ['b'],
        'recovery': {
          'task_id': 't',
          'session_id': 's',
          'status': 'completed',
          'parent_snapshot_id': 'wrong',
          'duplicate_effects': false,
        },
      };
      final result = aggregateAgentEvaluation([
        {'reference': reference, 'output': output},
        {},
      ]);
      final expected = [0, 1, 0.5, 0.5, 0, 0.5, 0];
      for (final (index, metric) in agentMetrics.indexed) {
        final action = await ai.registry.lookupAction(.evaluator, 'pi/$metric');
        expect(action, isNotNull);
        final response = await action!.run(
          EvalRequest(
            evalRunId: 'isolated',
            dataset: [
              BaseDataPoint(
                testCaseId: 'fixture',
                reference: reference,
                output: {'evaluation_evidence': output},
              ),
            ],
          ),
        );
        final row = (response.result as List).single as EvalFnResponse;
        expect((row.toJson()['evaluation'] as Map)['score'], expected[index]);
        expect(result[metric], {'samples': 1, 'score': expected[index]});
        expect(aggregateAgentEvaluation([])[metric], {
          'samples': 0,
          'score': null,
        });
      }
    },
  );
}
