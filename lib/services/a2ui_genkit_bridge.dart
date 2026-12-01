import 'package:a2ui_core/a2ui_core.dart' as a2ui;
import 'package:genkit/client.dart' as genkit;
import 'package:genkit/experimental_client.dart' as agent;

import '../models/agent_result_card.dart';

const agentResultComponentNames = {'Text', 'Row', 'Column', 'Card', 'Divider'};

const a2uiMimeType = 'application/a2ui+json';

/// The task result can be published before Genkit commits its terminal snapshot.
Future<agent.AgentSnapshot<State>?> readCompletedAgentSnapshot<State>(
  Future<agent.AgentSnapshot<State>?> Function() read, {
  required bool Function() isCurrent,
}) async {
  for (final delay in const [
    Duration.zero,
    Duration(milliseconds: 250),
    Duration(milliseconds: 500),
  ]) {
    if (delay != Duration.zero) await Future<void>.delayed(delay);
    if (!isCurrent()) return null;
    try {
      final snapshot = await read();
      if (!isCurrent()) return null;
      if (snapshot?.status == agent.SnapshotStatus.completed) return snapshot;
    } on Exception {
      // A temporary lookup failure must not replace the complete reply.
    }
  }
  return null;
}

Map<String, Object?>? answeredAgentQuestionFromSnapshot(
  List<genkit.Message> messages,
  String ref,
) {
  final request = messages.lastIndexWhere(
    (message) =>
        message.role == genkit.Role.model &&
        message.content.any((part) {
          final tool = part.toolRequest;
          return tool?.name == 'ask_user' && tool?.ref == ref;
        }),
  );
  if (request < 0) return null;
  for (final message in messages.skip(request + 1)) {
    if (message.role != genkit.Role.tool) continue;
    for (final part in message.content) {
      final tool = part.toolResponse;
      final output = tool?.output;
      if (tool?.name == 'ask_user' && tool?.ref == ref && output is Map) {
        final answers = output['answers'];
        if (answers is Map) return Map<String, Object?>.from(answers);
      }
    }
  }
  return null;
}

/// Reads A2UI messages emitted by genkit_a2ui 0.5.0.
/// Older persisted messages using `envelopes` remain readable.
Iterable<Map<String, dynamic>> a2uiMessagesFrom(
  List<genkit.Part>? parts,
) sync* {
  for (final part in parts ?? const <genkit.Part>[]) {
    if (part.metadata?['mimeType'] != a2uiMimeType) continue;
    final data = part.data;
    final messages = data?['messages'] ?? data?['envelopes'];
    if (messages is! List) continue;
    for (final message in messages.whereType<Map>()) {
      yield Map<String, dynamic>.from(message);
    }
  }
}

/// Takes display data from the official ordered model message parts. The
/// execution checkpoint and pending form state remain with the Agent.
List<AgentResultCardData> agentResultCardsFromParts(List<genkit.Part>? parts) {
  if (parts == null) return const [];
  final textLength = parts
      .map((part) => part.text ?? '')
      .join()
      .trimRight()
      .length;
  final surfaces = <String, AgentResultCardData>{};
  final renderable = <String>{};
  var offset = 0;
  for (final part in parts) {
    offset += part.text?.length ?? 0;
    for (final envelope in a2uiMessagesFrom([part])) {
      final id = _surfaceId(envelope);
      if (id == null) continue;
      if (envelope.containsKey('createSurface')) {
        surfaces[id] = AgentResultCardData(
          surfaceId: id,
          textAfter: (textLength - offset).clamp(0, textLength).toInt(),
          envelopes: [envelope],
        );
        renderable.remove(id);
      } else if (envelope.containsKey('deleteSurface')) {
        surfaces.remove(id);
        renderable.remove(id);
      } else if (surfaces[id] case final surface?) {
        if (envelope['updateComponents'] case final Map update) {
          final components = update['components'];
          if (components is! List ||
              !components.every(
                (node) =>
                    node is Map &&
                    agentResultComponentNames.contains(node['component']),
              )) {
            surfaces.remove(id);
            renderable.remove(id);
            continue;
          }
          if (components.any((node) => (node as Map)['id'] == 'root')) {
            renderable.add(id);
          }
        }
        surface.envelopes.add(envelope);
      }
    }
  }
  return List.unmodifiable([
    for (final surface in surfaces.values)
      if (renderable.contains(surface.surfaceId))
        AgentResultCardData(
          surfaceId: surface.surfaceId,
          textAfter: surface.textAfter,
          envelopes: List.unmodifiable(surface.envelopes),
        ),
  ]);
}

bool a2uiEnvelopeHasInteractiveComponent(Map<String, dynamic> envelope) {
  final update = envelope['updateComponents'];
  if (update is! Map || update['components'] is! List) return false;
  return (update['components'] as List).whereType<Map>().any(
    (component) => const {
      'Button',
      'TextField',
      'CheckBox',
    }.contains(component['component']),
  );
}

/// Projects a pending legacy card from the last turn in its Genkit snapshot.
/// Actions from older turns are already answered and must never be offered again.
({Map<String, dynamic> turn, List<Map<String, dynamic>> envelopes})?
pendingA2uiFromSnapshot(List<genkit.Message> messages, String taskId) {
  final lastUser = messages.lastIndexWhere(
    (message) => message.role == genkit.Role.user,
  );
  if (lastUser < 0) return null;
  final turn = messages[lastUser].metadata?['xiaoqi_agent_turn'];
  if (turn is! Map || turn['task_id'] != taskId) return null;
  final modelParts = messages
      .skip(lastUser + 1)
      .where((message) => message.role == genkit.Role.model)
      .expand((message) => message.content)
      .toList(growable: false);
  if (modelParts.any(
    (part) => part.isToolRequest && part.metadata?['interrupt'] != null,
  )) {
    return null;
  }
  final currentEnvelopes = a2uiMessagesFrom(modelParts).toList(growable: false);
  final activeSurfaces = currentEnvelopes
      .where(a2uiEnvelopeHasInteractiveComponent)
      .map(_surfaceId)
      .nonNulls
      .toSet();
  if (activeSurfaces.isEmpty) return null;

  // An update may reuse a surface created during an earlier step of this task.
  // Genkit retains the action data after the API removes older turn metadata.
  var firstUser = lastUser;
  for (var index = lastUser - 1; index >= 0; index--) {
    if (messages[index].role != genkit.Role.user) continue;
    final followsCard = messages[firstUser].content.any(
      (part) => part.isData && part.metadata?['mimeType'] == a2uiMimeType,
    );
    if (!followsCard) break;
    firstUser = index;
  }
  final priorMessages = firstUser == lastUser
      ? const <genkit.Message>[]
      : messages.sublist(firstUser + 1, lastUser);
  final priorParts = priorMessages
      .where((message) => message.role == genkit.Role.model)
      .expand((message) => message.content)
      .toList(growable: false);
  return (
    turn: Map<String, dynamic>.from(turn),
    envelopes: [
      ...a2uiMessagesFrom(
        priorParts,
      ).where((message) => activeSurfaces.contains(_surfaceId(message))),
      ...currentEnvelopes.where(
        (message) => activeSurfaces.contains(_surfaceId(message)),
      ),
    ],
  );
}

String? _surfaceId(Map<String, dynamic> envelope) {
  try {
    return switch (a2ui.AgentToRendererMessage.fromJson(envelope)) {
      a2ui.CreateSurfaceMessage(:final surfaceId) ||
      a2ui.UpdateComponentsMessage(:final surfaceId) ||
      a2ui.UpdateDataModelMessage(:final surfaceId) ||
      a2ui.DeleteSurfaceMessage(:final surfaceId) => surfaceId,
      _ => null,
    };
  } on a2ui.A2uiValidationError {
    return null;
  }
}

/// Adapts an official A2UI renderer action to the Genkit A2UI data part.
({genkit.Message message, Map<String, dynamic> action}) a2uiActionToMessage(
  a2ui.A2uiRendererAction action,
) {
  final envelope = a2ui.ActionMessage(
    version: a2ui.A2uiProtocolVersion.v0_9.jsonValue,
    action: action,
  );
  final payload = a2ui.RendererToAgentMessagePayload.of(envelope).toJson();
  return (
    message: genkit.Message(
      role: genkit.Role.user,
      content: [
        genkit.DataPart(data: payload, metadata: {'mimeType': a2uiMimeType}),
      ],
    ),
    action: action.toJson(),
  );
}
