import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// Ambient for a single authenticated SDK turn, including delegated models.
class AgentTurnObservation {
  AgentTurnObservation({
    required this.taskId,
    required this.sessionId,
    required this.requestId,
    required this.onModel,
    required this.checkTool,
    required this.checkRoute,
    required this.checkAuthority,
    this.latestSteeringSequence,
    this.onStep,
  });

  final void Function(Map<String, dynamic>)? onStep;
  static void step(Map<String, dynamic> Function() build) {
    try {
      final callback = current?.onStep;
      if (callback != null) callback(build());
    } on Object {
      // Diagnostic projection must never interrupt or retry a business call.
    }
  }

  final String? taskId;
  final String sessionId, requestId;
  final void Function(Map<String, Object?>) onModel;
  final void Function(String) checkTool;
  final void Function(bool) checkRoute;
  final void Function() checkAuthority;
  // In-memory wakeup only. The accepted messages remain in the task journal.
  final int Function()? latestSteeringSequence;
  static final _key = Object();
  static AgentTurnObservation? get current =>
      Zone.current[_key] as AgentTurnObservation?;
  Future<T> run<T>(Future<T> Function() next) =>
      runZoned(next, zoneValues: {_key: this});

  // Only host-owned identifiers and measurements cross the log boundary.
  static Map<String, Object?> record(
    String event,
    String? taskId,
    Map<String, Object?> values,
  ) {
    final bound = current;
    return {
      'component': 'genkit_agent',
      'event': event,
      'timestamp': DateTime.now().toUtc().toIso8601String(),
      if (bound != null) 'request_id': bound.requestId,
      if (bound != null) 'session_id': bound.sessionId,
      if ((bound?.taskId ?? taskId) case final id?) 'task_id': id,
      for (final key in const [
        'model_id',
        'tool_name',
        'provider',
        'status',
        'error_type',
        'mode',
        'source',
      ])
        if (values[key] case final String id
            when RegExp(r'^[a-zA-Z0-9_./:-]{1,140}$').hasMatch(id))
          key: id,
      for (final key in const [
        'duration_ms',
        'estimated_input_tokens',
        'reserved_output_tokens',
        'provider_input_tokens',
        'provider_output_tokens',
        'estimated_cost_usd',
        'attempt',
        'skill_count',
        'image_count',
        'message_count',
        'requested',
        'agent_tool_available',
      ])
        if (values[key] is num || values[key] is bool) key: values[key],
    };
  }
}

/// Optional operator estimate in USD per million input/output tokens, per exact
/// model ID. No default rate; provider bills and cache discounts can differ.
Map<String, dynamic> _rates() {
  try {
    final rates = jsonDecode(
      Platform.environment['XIAOQI_MODEL_USD_PER_MILLION'] ?? '{}',
    );
    if (rates is Map<String, dynamic>) return rates;
  } on FormatException {}
  return const {};
}

final agentCostRates = _rates();

double? estimateModelCost(String model, num? input, num? output, Map rates) {
  final rate = rates[model];
  if (rate is! Map ||
      input == null ||
      output == null ||
      input < 0 ||
      output < 0)
    return null;
  final a = rate['input'], b = rate['output'];
  if (a is! num || b is! num || !a.isFinite || !b.isFinite || a < 0 || b < 0)
    return null;
  return (input * a + output * b) / 1000000;
}

Map<String, Object?> addModelSample(Map previous, Map sample) {
  final input = sample['provider_input_tokens'] as num?;
  final output = sample['provider_output_tokens'] as num?;
  final cost = sample['estimated_cost_usd'] as num?;
  return {
    ...Map<String, Object?>.from(previous),
    'model_calls': (previous['model_calls'] as int? ?? 0) + 1,
    'usage_samples':
        (previous['usage_samples'] as int? ?? 0) +
        (input != null && output != null ? 1 : 0),
    if (input != null)
      'input_tokens': (previous['input_tokens'] as num? ?? 0) + input,
    if (output != null)
      'output_tokens': (previous['output_tokens'] as num? ?? 0) + output,
    'cost_samples':
        (previous['cost_samples'] as int? ?? 0) + (cost == null ? 0 : 1),
    if (cost != null)
      'estimated_cost_usd':
          (previous['estimated_cost_usd'] as num? ?? 0) + cost,
    'last_model_id': sample['model_id'],
    if (previous['periods'] != null)
      'calls': [
        ...?previous['calls'] as List?,
        {
          'id': '${previous['request_id']}:${previous['model_calls'] ?? 0}',
          'at': DateTime.now().millisecondsSinceEpoch,
          if (input != null) 'input': input,
          if (output != null) 'output': output,
        },
      ],
  };
}

Map<String, Object?> aggregateAgentUsage(Iterable<Map> samples) {
  final totals = <String, num?>{
    'tasks': 0,
    'model_calls': 0,
    'usage_samples': 0,
    'input_tokens': null,
    'output_tokens': null,
    'estimated_cost_usd': null,
    'cost_samples': 0,
  };
  for (final sample in samples) {
    totals['tasks'] = totals['tasks']! + 1;
    for (final key in totals.keys.where((k) => k != 'tasks')) {
      if (sample[key] case final num n) totals[key] = (totals[key] ?? 0) + n;
    }
  }
  return totals;
}
