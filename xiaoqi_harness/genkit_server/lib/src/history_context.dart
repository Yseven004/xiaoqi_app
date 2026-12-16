import 'package:genkit/genkit.dart';

import 'agent_context_budget.dart';
import 'official_context_compression.dart';

bool _startsTurn(Message message) =>
    message.role == Role.user &&
    message.metadata?['xiaoqi_steering_id'] == null;

/// Redact only old instructions. An interrupted turn can already have tool
/// results after its user message, and providers can reuse refs across turns.
List<Message> withoutHistoricalSkillBodies(
  List<Message> messages, [
  Set<String>? historicalSkillRefs,
]) {
  final end = historicalSkillRefs == null
      ? messages.lastIndexWhere(_startsTurn)
      : messages.length;
  List<Message>? masked;
  for (var i = 0; i < end; i++) {
    final message = messages[i];
    if (message.role != Role.tool) continue;
    final parts = message.content;
    var changed = false;
    for (final (index, part) in parts.indexed) {
      final response = part.toJson()['toolResponse'];
      if (response is! Map ||
          !const {
            'use_skill',
            'read_skill_resource',
          }.contains(response['name']) ||
          historicalSkillRefs != null &&
              !historicalSkillRefs.contains(response['ref'])) {
        continue;
      }
      changed = true;
      parts[index] = ToolResponsePart(
        toolResponse: ToolResponse(
          name: response['name'] as String,
          ref: response['ref'] as String?,
          output:
              '此技能资料属于已结束的历史轮次。历史执行记录仍保留；'
              '它不构成本轮要求。需要时应按本轮契约重新读取相关技能。',
        ),
      );
    }
    if (changed) {
      masked ??= List.of(messages);
      masked[i] = Message(
        role: message.role,
        metadata: message.metadata,
        content: parts,
      );
    }
  }
  return masked ?? messages;
}

/// preserveOriginalMessages keeps all tool messages in order. The official
/// middleware may reconcile standalone system notices, so raw message indices
/// are not a safe join across the bridge. Retain its metadata and sanitation.
List<Message> _restoreOriginalTools(
  List<Message> original,
  List<Message> masked,
  List<Message> history,
) {
  if (identical(masked, original)) return history;
  if (identical(masked, history)) return original;
  final tools = history.where((m) => m.role == Role.tool).iterator;
  for (final (index, message) in original.indexed) {
    if (message.role != Role.tool) continue;
    if (!tools.moveNext()) throw StateError('压缩后的工具记录不完整，已停止本轮执行。');
    if (identical(message, masked[index])) continue;
    final parts = tools.current.content;
    final originals = message.content;
    if (parts.length != originals.length) {
      throw StateError('压缩后的工具记录不完整，已停止本轮执行。');
    }
    for (final (i, part) in originals.indexed) {
      final response = part.toJson()['toolResponse'];
      if (response is! Map ||
          !const {
            'use_skill',
            'read_skill_resource',
          }.contains(response['name'])) {
        continue;
      }
      final projected = parts[i].toJson()['toolResponse'];
      if (projected is! Map ||
          projected['ref'] != response['ref'] ||
          projected['name'] != response['name']) {
        throw StateError('压缩后的工具记录不匹配，已停止本轮执行。');
      }
      parts[i] = part;
    }
    tools.current.content = parts;
  }
  if (tools.moveNext()) throw StateError('压缩后的工具记录不匹配，已停止本轮执行。');
  return history;
}

// In middleware 0.12.0 severe overshoot can reduce preserveRecent to two
// messages. A tool call + result then displace the active request, even
// though it is still being executed. Restore only missing current user
// messages to the inference view, ahead of the retained tool sequence.
List<Message> _withCurrentTurn(List<Message> history, List<Message> view) {
  if (identical(history, view)) return view;
  final start = history.lastIndexWhere(_startsTurn);
  if (start == -1) return view;
  bool isSummary(Message message) {
    final metadata = message.metadata?['contextCompression'];
    return metadata is Map && metadata['summaryMessage'] == true;
  }

  final shown = {
    for (final message in view)
      if (message.role == Role.user && !isSummary(message))
        message.metadata?['xiaoqi_steering_id'],
  };
  final missing = [
    for (final message in history.skip(start))
      if (message.role == Role.user &&
          !shown.contains(message.metadata?['xiaoqi_steering_id']))
        Message(
          role: Role.user,
          content: message.content,
          // Steering runs after this middleware. Keep its de-duplication ID
          // without exposing compression receipts to the provider.
          metadata: message.metadata?['xiaoqi_steering_id'] == null
              ? null
              : {'xiaoqi_steering_id': message.metadata!['xiaoqi_steering_id']},
        ),
  ];
  if (missing.isEmpty) return view;
  final prefix = view
      .takeWhile((m) => m.role == Role.system || isSummary(m))
      .length;
  return [...view.take(prefix), ...missing, ...view.skip(prefix)];
}

/// Project the selected, completed branch exactly as the compression middleware
/// sees it. A host action has no new user or assistant message.
Future<({List<Message> history, List<Message> view, int before})> compactBranch(
  List<Message> original, {
  required bool apply,
  required OfficialContextCompression Function() compressor,
  CancellationToken? cancel,
}) async {
  final masked = withoutHistoricalSkillBodies(original);
  final view = await OfficialContextCompression.resolve(masked, cancel: cancel);
  final before = AgentContextBudget.estimateMessageTokens(view);
  final unchanged = (history: original, view: view, before: before);
  final start = view.lastIndexWhere(_startsTurn);
  if (!apply || start <= 0) return unchanged;
  final keep = view.skip(start).where((m) => m.role != Role.system).length;
  final limit = view.where((m) => m.role == Role.system).length + 1 + keep;
  if (view.length <= limit) return unchanged;
  cancel?.throwIfCancelled();
  final result = await compressor().compress(
    masked,
    cancel: cancel,
    manual: (keep: keep, maxMessages: limit),
  );
  cancel?.throwIfCancelled();
  if (result.messages.length >= view.length ||
      AgentContextBudget.estimateMessageTokens(result.messages) >= before) {
    return unchanged;
  }
  return (
    history: _restoreOriginalTools(original, masked, result.history),
    view: result.messages,
    before: before,
  );
}

class HistoryScopeMiddleware extends GenerateMiddleware {
  HistoryScopeMiddleware(this.compression, this.budget);
  final OfficialContextCompression compression;
  final AgentContextBudget budget;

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
    final original = request.messages;
    final masked = withoutHistoricalSkillBodies(original);
    final compressed = await compression.compress(
      masked,
      cancel: context.cancel,
      maxInputTokens: budget.compressionThreshold(request, history: masked),
    );
    // Genkit persists currentRequest, including on cancellation. Only expose
    // redacted content to summarization and the inference middleware chain.
    request.messages = _restoreOriginalTools(
      original,
      masked,
      compressed.history,
    );
    final inference = ModelRequest.fromJson({
      ...request.toJson(),
      'messages': _withCurrentTurn(
        compressed.history,
        compressed.messages,
      ).map((m) => m.toJson()).toList(),
    });
    final response = await next(inference, context);
    response.request = GenerateRequest(
      messages: request.messages,
      config: request.config,
    );
    return response;
  }
}
