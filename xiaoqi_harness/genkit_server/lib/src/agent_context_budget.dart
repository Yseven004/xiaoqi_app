import 'dart:convert';
import 'dart:math' as math;

import 'package:genkit/genkit.dart';

import 'model_limits.dart';
import 'agent_turn_observation.dart';
import 'usage_trace.dart';

class ModelContextLimitExceeded extends GenkitException {
  static const code = 'model_context_limit';
  static const guidance = '本轮内容超过模型可用的上下文。请将长消息分段发送，或缩小资料范围后重试。';

  ModelContextLimitExceeded()
    : super('$code: $guidance', status: StatusCode.invalidArgument);

  static bool matches(Object? error) {
    if (error is ModelContextLimitExceeded) return true;
    final text = error.toString().toLowerCase();
    return text.contains(code) ||
        text.contains('context_length_exceeded') ||
        text.contains('maximum context length') ||
        text.contains('context window exceeded');
  }

  static void check(Object? error) {
    if (matches(error)) throw ModelContextLimitExceeded();
  }
}

/// Request-local accounting for one model route. The provider owns tokenization.
/// Genkit supplies resolved tool definitions and maps provider usage to this hook.
class AgentContextBudget extends GenerateMiddleware {
  AgentContextBudget(this.modelId, {this.report})
    : limits = ModelLimits.forModel(modelId);

  final String modelId;
  final ModelLimits limits;
  final void Function(Map<String, Object?> values)? report;
  double _usageScale = 1;

  GenerateMiddlewareRef<void> register(Genkit ai, String name) =>
      ai.defineGenerateMiddleware<void>(name: name, create: (_, _) => this)();

  int _outputReserve(ModelRequest request) =>
      request.config?['maxTokens'] as int? ?? limits.maxOutputTokens;

  int _overhead(ModelRequest request) =>
      _textTokens(
        jsonEncode([
          for (final tool in request.tools ?? const <ToolDefinition>[])
            {
              'type': 'function',
              'function': {
                'name': tool.name,
                'description': tool.description,
                if (tool.inputSchema != null) 'parameters': tool.inputSchema,
              },
            },
          if (request.toolChoice case final choice?) choice.value,
          if (request.output case final output?) output.toJson(),
        ]),
      ) +
      (request.docs ?? const <DocumentData>[]).fold(
        0,
        (sum, doc) =>
            sum +
            _partTokens(doc.content) +
            _textTokens(jsonEncode(doc.metadata)),
      );

  // DeepSeek documents ~0.3 token per English character and ~0.6 per Chinese
  // character. Reserve more for mixed prose/code; use provider usage when present.
  // https://api-docs.deepseek.com/quick_start/token_usage/
  static int _textTokens(String text) {
    var halfTokens = 0;
    for (final rune in text.runes) {
      halfTokens += rune < 0x80
          ? 1
          : rune <= 0xffff
          ? 2
          : 4;
    }
    return (halfTokens + 1) ~/ 2;
  }

  static int _partTokens(Iterable<Part> parts) {
    var tokens = 0;
    for (final part in parts) {
      if (part.isMedia) {
        // Both routes serve the DeepSeek Flash family. Reserve its documented
        // per-image ceiling regardless of transport (data URI, file or URL).
        // https://api-docs.deepseek.com/guides/vision/
        tokens += 1024;
      } else if (part.isText) {
        tokens += _textTokens(part.text!);
      } else if (part.isReasoning) {
        tokens += _textTokens(part.reasoning!);
      } else {
        final content = Map.of(part.toJson())..remove('metadata');
        tokens += _textTokens(jsonEncode(content));
      }
    }
    return tokens;
  }

  static int estimateMessageTokens(Iterable<Message> messages) => messages.fold(
    0,
    (sum, message) => sum + 4 + _partTokens(message.content),
  );

  int compressionThreshold(ModelRequest request, {List<Message>? history}) {
    final available =
        ((limits.contextTokens - _outputReserve(request)) / _usageScale)
            .floor() -
        _overhead(request);
    if (available <= 0) throw ModelContextLimitExceeded();
    final messages = history ?? request.messages;
    if (messages.lastOrNull case final current?
        when current.role == Role.user) {
      if (estimateMessageTokens([current]) > available)
        throw ModelContextLimitExceeded();
    }
    // The official JS middleware estimates 3.5 characters per token. Request
    // stronger compaction if our mixed-language estimate exceeds the hard limit.
    final target = estimateMessageTokens(messages) > available
        ? math.max(1, available ~/ 4)
        : available;
    return math.min(80000, target);
  }

  @override
  Future<ToolResult> tool(
    ToolRequestPart request,
    ActionFnArg<void, dynamic, void> ctx,
    Future<ToolResult> Function(
      ToolRequestPart,
      ActionFnArg<void, dynamic, void>,
    )
    next,
  ) async {
    final t = request.toolRequest;
    AgentTurnObservation.current?.checkTool(t.name);
    final clock = Stopwatch()..start();
    try {
      final result = await next(request, ctx);
      AgentTurnObservation.step(() {
        final data = result is ToolInterruptResult ? result.data : null;
        final op = data is Map && data['operation'] is Map
            ? data['operation']
            : t.input;
        return {
          'kind': result is ToolInterruptResult ? 'wait' : 'tool',
          ...usageRequest(t.name, t.ref, op),
          'target': usageTarget(t.name, op),
          if (result is ToolResponseResult) ...usageResult(result.output),
          'ms': clock.elapsedMilliseconds,
        };
      });
      return result;
    } catch (error) {
      AgentTurnObservation.step(
        () => {
          'kind': 'tool',
          ...usageRequest(t.name, t.ref, t.input),
          'target': usageTarget(t.name, t.input),
          'fault': exceptionKind(error.runtimeType),
          'ms': clock.elapsedMilliseconds,
        },
      );
      rethrow;
    }
  }

  @override
  Future<ModelResponse> model(
    ModelRequest request,
    ActionFnArg<ModelResponseChunk, ModelRequest, void> context,
    Future<ModelResponse> Function(
      ModelRequest,
      ActionFnArg<ModelResponseChunk, ModelRequest, void>,
    )
    next,
  ) async {
    context.cancel?.throwIfCancelled();
    AgentTurnObservation.current?.checkAuthority();
    final rawEstimate =
        _overhead(request) + estimateMessageTokens(request.messages);
    final estimated = (rawEstimate * _usageScale).ceil();
    final reserved = _outputReserve(request);
    if (estimated + reserved > limits.contextTokens) {
      throw ModelContextLimitExceeded();
    }
    final ModelResponse response;
    final clock = Stopwatch()..start();
    try {
      response = await next(request, context);
    } catch (error) {
      AgentTurnObservation.step(
        () => modelEvidence(
          request,
          null,
          clock.elapsedMilliseconds,
          error: error,
        ),
      );
      report?.call({
        'model_id': modelId,
        'status': 'failed',
        'duration_ms': clock.elapsedMilliseconds,
        'error_type': error.runtimeType.toString(),
      });
      context.cancel?.throwIfCancelled();
      ModelContextLimitExceeded.check(error);
      rethrow;
    }
    AgentTurnObservation.step(
      () => modelEvidence(request, response, clock.elapsedMilliseconds),
    );
    final actual = response.usage?.inputTokens;
    if (actual != null && actual > 0 && rawEstimate > 0) {
      _usageScale = math.max(1.0, actual / rawEstimate);
    }
    report?.call({
      'model_id': modelId,
      'status': 'completed',
      'duration_ms': clock.elapsedMilliseconds,
      'estimated_input_tokens': estimated,
      'reserved_output_tokens': reserved,
      if (actual != null) 'provider_input_tokens': actual,
      if (response.usage?.outputTokens case final output?)
        'provider_output_tokens': output,
      if (estimateModelCost(
            modelId,
            actual,
            response.usage?.outputTokens,
            agentCostRates,
          )
          case final cost?)
        'estimated_cost_usd': cost,
    });
    return response;
  }
}
