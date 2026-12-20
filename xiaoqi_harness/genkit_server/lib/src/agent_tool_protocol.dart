import 'dart:convert';

import 'package:genkit/experimental.dart';
import 'package:genkit/genkit.dart';
import 'package:pi_resources/tool_interrupts.dart';

List<ToolRequestPart> messageToolCalls(Message message) => message.content
    .map((part) => part.toolRequestPart)
    .whereType<ToolRequestPart>()
    .toList();

Map<String, dynamic> mcpAppApproval(
  List<Message> messages, {
  required String callId,
  required String tool,
}) {
  final last = messages.lastOrNull;
  final request = last?.role == Role.model
      ? pendingToolRequests(messageToolCalls(last!)).singleOrNull
      : null;
  final prompt = request?.metadata?['interrupt'];
  if (request?.toolRequest.ref != 'app-$callId' ||
      prompt is! Map ||
      prompt['type'] != 'mcp_tool_approval' ||
      prompt['tool_name'] != tool) {
    throw StateError('无法核对当前面板操作的确认信息');
  }
  return Map<String, dynamic>.from(prompt);
}

/// Reject ambiguous provider IDs before Genkit's sequential _executeTools can
/// perform even the first effect. A model cannot mint a receipt or a grant.
final class ToolRequestGuard extends GenerateMiddleware {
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
    // A child exposes one confirmation at a time. Genkit still needs every
    // pending request on resume. Preserve unsent siblings as interrupts,
    // without entering their tool handlers or plugin hooks a second time.
    final meta = request.metadata;
    final decision = meta?['resumed'];
    if (ctx.context?['xiaoqi_plugin_agent_invocation'] != null &&
        decision is Map &&
        decision.isEmpty &&
        needsToolReply(meta)) {
      ctx.cancel?.throwIfCancelled();
      return ToolResult.interrupt(meta!['interrupt']);
    }
    return next(request, ctx);
  }

  @override
  Future<ModelResponse> model(
    ModelRequest request,
    ActionFnArg<ModelResponseChunk, ModelRequest, void> ctx,
    Future<ModelResponse> Function(
      ModelRequest,
      ActionFnArg<ModelResponseChunk, ModelRequest, void>,
    )
    next,
  ) async {
    final result = await next(request, ctx);
    final message = result.message;
    if (message != null) {
      final calls = messageToolCalls(message);
      checkToolRequestIds(calls);
      for (final call in calls) {
        final meta = call.metadata;
        if (meta != null &&
            const {
              'resumed',
              'interrupt',
              'resolvedInterrupt',
              'pendingOutput',
              'pendingContent',
              'pendingMetadata',
            }.any(meta.containsKey)) {
          throw const ToolBatchException('模型返回的工具请求包含无效的确认信息。');
        }
      }
    }
    return result;
  }
}

/// Validate only against the current snapshot's last request, before changing
/// task status or starting any tool. The SDK also validates the full history,
/// but resolves missing replies *after* it runs restarted tools.
void validateToolResume(Message? last, AgentResume resume) {
  if (last == null || last.role != Role.model) {
    throw const ToolBatchException('没有等待处理的工具请求。');
  }
  final pending = pendingToolRequests(messageToolCalls(last));
  if (pending.isEmpty) throw const ToolBatchException('工具操作已经结束。');
  final replies = <Part>[...?resume.respond, ...?resume.restart];
  if (replies.length != pending.length) {
    throw const ToolBatchException('工具答复数量与待处理的请求不一致，请从原会话继续。');
  }
  validateResumeAgainstHistory(resume, [last]);
  final remaining = {for (final part in pending) part.toolRequest.ref: part};
  for (final reply in replies) {
    final ref = reply.toolRequest?.ref ?? reply.toolResponse?.ref;
    final request = remaining.remove(ref);
    if (request == null) {
      throw const ToolBatchException('工具操作已完成或重复提交。');
    }
    // AgentInterrupt.respond sends one output and restart sends a decision.
    // No caller can inject a second result or override execution metadata.
    if (reply is ToolResponsePart &&
            (reply.toolResponse.content != null ||
                reply.metadata?.isNotEmpty == true ||
                reply.custom != null ||
                reply.data != null) ||
        reply is ToolRequestPart &&
            (reply.custom != null ||
                reply.data != null ||
                reply.metadata?.keys.any((k) => k != 'resumed') == true)) {
      throw const ToolBatchException('工具答复包含当前请求不支持的附加信息。');
    }
    checkToolReply(request, reply);
  }
}

/// Genkit 1.0.2 can append a replacement model message on a repeated restart.
/// Fold only adjacent copies of the same batch and keep all actual receipts
/// in the SDK's own message. No effect is rerun to reconstruct a tool result.
List<Message> normalizeToolHistory(
  List<Message> messages, {
  List<ToolResponsePart>? respond,
}) {
  String? pendingContent(Message message) {
    if (message.role != Role.model ||
        !message.content.any(
          (p) => p.isToolRequest && needsToolReply(p.metadata),
        ))
      return null;
    return jsonEncode([
      for (final part in message.content)
        Map<String, dynamic>.of(part.toJson())..remove('metadata'),
    ]);
  }

  final normalized = <Message>[];
  String? previous;
  var replaced = false;
  for (final message in messages) {
    final current = pendingContent(message);
    replaced = current != null && current == previous;
    if (replaced) {
      normalized.removeLast();
    }
    normalized.add(message);
    previous = current;
  }
  if (previous == null) return normalized;
  final last = normalized.last;
  final supplied = {
    if (replaced)
      for (final part in respond ?? const <ToolResponsePart>[])
        (part.toolResponse.name, part.toolResponse.ref): part,
  };
  Part retain(Part part) {
    final request = part.toolRequest;
    if (request == null || part.metadata?['interrupt'] == null) return part;
    final meta = Map<String, dynamic>.of(part.metadata!);
    final reply = supplied[(request.name, request.ref)];
    if (!hasToolResult(meta)) {
      if (reply == null) return part;
      // A restarted sibling paused before Genkit had merged respond.
      meta['pendingOutput'] = reply.toolResponse.output;
      if (reply.toolResponse.content != null) {
        meta['pendingContent'] = reply.toolResponse.content;
      }
      if (reply.metadata != null) meta['pendingMetadata'] = reply.metadata;
    }
    meta.remove('interrupt');
    meta['resolvedInterrupt'] = true;
    return ToolRequestPart(
      toolRequest: request,
      custom: part.custom,
      data: part.data,
      metadata: meta,
    );
  }

  normalized[normalized.length - 1] = Message(
    role: last.role,
    content: last.content.map(retain).toList(),
    metadata: last.metadata,
  );
  return normalized;
}
