import 'package:genkit/experimental_client.dart' show AgentInterrupt;
import 'package:genkit/genkit.dart' show Part, ToolRequestPart;
import 'package:pi_resources/tool_interrupts.dart';

import 'ai_service.dart' show AiException;

export 'package:pi_resources/tool_interrupts.dart' show AgentReplyCollector;

/// Keep protocol errors on the same user-visible path as other chat errors.
Future<AgentReplies?> collectAgentReplies(
  List<ToolRequestPart> requests, {
  required AgentReplyCollector collector,
  required bool Function() isCurrent,
  required Future<Part?> Function(AgentInterrupt interrupt, Map input) handle,
}) async {
  try {
    return await collector.collect(
      requests,
      isCurrent: isCurrent,
      handle: handle,
    );
  } on ToolBatchException catch (error) {
    throw AiException(error.message);
  }
}
