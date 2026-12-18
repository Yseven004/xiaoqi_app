import 'package:genkit/genkit.dart';

const agentMetrics = [
  'tool_accuracy',
  'tool_sequence',
  'retrieval_recall',
  'citation_precision',
  'memory_recall',
  'compression_retention',
  'recovery_success',
];

Set<String>? _ids(Object? value) =>
    value is List && value.every((id) => id is String)
    ? value.cast<String>().toSet()
    : null;

/// Only a read-only run can exclude duplicate writes from this ledger alone.
/// Effectful cases need an independent count from the mock or provider.
bool? duplicateEffectsFromOperations(Map before, Map after) {
  for (final entry in before.values.followedBy(after.values)) {
    if (entry is! Map || entry['effect'] != 'read') return null;
  }
  return false;
}

/// The fixture owns references. Observations come from the evaluated run.
/// Missing measurement is distinct from an observed empty result.
Map<String, double?> scoreAgentCase(Map reference, Map output) {
  final observed = output['evaluation_evidence'] is Map
      ? output['evaluation_evidence'] as Map
      : output;
  double? compare(String field, {bool exact = false, bool precision = false}) {
    final wanted = _ids(reference[field]), actual = _ids(observed[field]);
    if (wanted == null || actual == null) return null;
    final correct = wanted.intersection(actual).length;
    if (exact)
      return correct == wanted.length && correct == actual.length ? 1 : 0;
    final count = precision ? actual.length : wanted.length;
    if (count == 0) return precision && wanted.isNotEmpty ? 0 : null;
    return correct / count;
  }

  double? toolSequence() {
    final expected = reference['tool_calls'];
    final actual = observed['tool_calls'];
    if (expected is! List ||
        actual is! List ||
        _ids(expected) == null ||
        _ids(actual) == null)
      return null;
    if (expected.length != actual.length) return 0;
    for (var i = 0; i < expected.length; i++) {
      if (expected[i] != actual[i]) return 0;
    }
    return 1;
  }

  double? recovery() {
    final prior = reference['recovery'], result = observed['recovery'];
    if (prior is! Map ||
        result is! Map ||
        prior['task_id'] is! String ||
        prior['snapshot_id'] is! String ||
        prior['session_id'] is! String ||
        result['status'] is! String ||
        result['duplicate_effects'] is! bool)
      return null;
    return result['status'] == 'completed' &&
            result['task_id'] == prior['task_id'] &&
            result['session_id'] == prior['session_id'] &&
            result['parent_snapshot_id'] == prior['snapshot_id'] &&
            result['duplicate_effects'] == false
        ? 1
        : 0;
  }

  return {
    'tool_accuracy': compare('tools', exact: true),
    'tool_sequence': toolSequence(),
    'retrieval_recall': compare('retrieved_ids'),
    'citation_precision': compare('cited_ids', precision: true),
    'memory_recall': compare('memory_ids'),
    'compression_retention': observed['compressed'] == true
        ? compare('retained_facts')
        : null,
    'recovery_success': recovery(),
  };
}

Map<String, Object?> aggregateAgentEvaluation(Iterable<Map> cases) {
  final scores = [
    for (final row in cases)
      scoreAgentCase(
        row['reference'] as Map? ?? const {},
        row['output'] as Map? ?? const {},
      ),
  ];
  final report = <String, Object?>{'cases': scores.length};
  for (final metric in agentMetrics) {
    final values = scores.map((score) => score[metric]).nonNulls.toList();
    report[metric] = {
      'samples': values.length,
      'score': values.isEmpty
          ? null
          : values.reduce((a, b) => a + b) / values.length,
    };
  }
  return report;
}

void registerAgentEvaluators(Genkit ai) {
  for (final metric in agentMetrics) {
    ai.defineEvaluator(
      name: 'pi/$metric',
      description: 'π Agent — $metric',
      fn: (request, _) async {
        final results = <EvalFnResponse>[];
        for (final (index, row) in request.dataset.indexed) {
          final output = row.output ?? const {};
          final score = scoreAgentCase(
            row.reference ?? const {},
            output,
          )[metric];
          results.add(
            EvalFnResponse(
              sampleIndex: index,
              testCaseId: row.testCaseId ?? 'case-$index',
              evaluation: EvalFnResponseEvaluation.score(
                Score(
                  id: metric,
                  score: score == null ? null : ScoreScore.double(score),
                  details: {'samples': score == null ? 0 : 1},
                ),
              ),
            ),
          );
        }
        return results;
      },
    );
  }
}
