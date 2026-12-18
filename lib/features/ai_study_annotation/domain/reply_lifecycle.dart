import '../data/ai_conversation_history.dart';
import 'ai_chat_process.dart';

/// Persisting a new task or a question draft refreshes the full selected
/// branch. Until a replacement is ready, the active stream owns the space
/// immediately after that user message. Never delete the old version.
List<AiConversationMessage> replyDisplayPath(
  List<AiConversationMessage> path, {
  String? replacingParent,
}) {
  if (path.length < 2) return path;
  final answer = path.last;
  final question = path[path.length - 2];
  if (answer.isUser ||
      !question.isUser ||
      answer.parentMessageId != question.id) {
    return path;
  }
  final pendingReplacement =
      question.agentTaskPending &&
      question.agentTaskId != null &&
      question.agentTaskId != answer.agentTaskId &&
      !answer.isIncomplete &&
      question.agentReplyNotice.isEmpty;
  if (question.id != replacingParent && !pendingReplacement) return path;
  return path.sublist(0, path.length - 1);
}

/// Genkit also interrupts for local reads, device memory and tool handoffs.
/// The client that actually opens a question or consent UI owns its label.
bool isTransientAgentWait(String? status, String? step) =>
    status == 'waiting' || status == 'waiting_for_user' || step == '等你回答';

/// Only the tip of the selected branch owns the composer. An older unfinished
/// turn (including an unselected sibling) must never take it back.
AiConversationMessage? currentReplyTask(AiConversationRecord record) {
  final path = record.messages;
  final question = path.reversed
      .where((m) => m.isUser && !m.isDeletedMarker)
      .firstOrNull;
  if (question == null ||
      question.agentTaskId == null ||
      question.agentClarification?['status'] == 'cancelled') {
    return null;
  }
  for (final m in path.reversed) {
    if (m.id == question.id) break;
    if (m.isDeletedMarker || m.isUser || m.isIncomplete) continue;
    if (m.parentMessageId == question.id &&
        (!question.agentTaskPending || m.agentTaskId == question.agentTaskId) &&
        m.hasAssistantContent) {
      return null;
    }
  }
  return question;
}

/// A Genkit snapshot can also contain artifacts from older turns. Filter both
/// the envelope and its files before merging the task's own delivery events.
List<Map<String, Object?>> replyArtifacts(
  String taskId,
  Iterable<Map?> envelopes, {
  Iterable<Map<String, Object?>> delivered = const [],
  int? imageOffset,
}) {
  final files = <Map<String, Object?>>[];
  for (final metadata in envelopes) {
    if (metadata?['task_id'] != taskId) continue;
    if (metadata?['artifacts'] case final List artifacts) {
      files.addAll(artifacts.whereType<Map>().map(Map<String, Object?>.from));
    }
  }
  return placeReplyImages(
    distinctTaskArtifacts([
      for (final item in files.followedBy(delivered))
        if (item['task_id'] == null || item['task_id'] == taskId)
          {...item, 'task_id': taskId},
    ]),
    imageOffset,
  );
}

List<Map<String, Object?>> distinctTaskArtifacts(
  Iterable<Map<String, Object?>> items,
) {
  final ids = <(Object?, String)>{};
  return [
    for (final item in items)
      if (item['internal'] != true &&
          (item['id'] is! String ||
              ids.add((item['task_id'], item['id'] as String))))
        item,
  ];
}

List<Map<String, Object?>> placeReplyImages(
  Iterable<Map<String, Object?>> items,
  int? offset,
) => [
  for (final item in items)
    if (item['media_type']?.toString().startsWith('image/') == true &&
        offset != null)
      {...item, 'image_offset': item['image_offset'] ?? offset}
    else
      item,
];

/// A partial result is final for this attempt. Keep it visible without
/// turning it into a successful delivery or a resumable pause.
String replyProcessStatus(String? status, {bool incomplete = false}) =>
    switch (status) {
      'waiting_for_user' ||
      'awaiting_network_permission' ||
      'blocked' ||
      'failed' => status!,
      'partially_completed' || 'incomplete' => 'incomplete',
      _ => incomplete ? 'incomplete' : 'completed',
    };

bool hasReplyOutput(AiConversationMessage message) =>
    !message.isUser &&
    !message.isDeletedMarker &&
    (visibleChatAssistantText(message.text).trim().isNotEmpty ||
        message.outputArtifacts.isNotEmpty ||
        message.agentResultCards.isNotEmpty ||
        message.hasA2uiReadingSources ||
        message.bookSearchId != null ||
        message.capabilityMetadata != null);

bool showReplyActions(
  AiConversationMessage message, {
  required bool generating,
}) =>
    !generating &&
    !awaitingPauseConfirmation(message) &&
    hasReplyOutput(message);

bool hasReplyFollowUp(AiConversationMessage message) =>
    message.agentProcessDetails.any((d) => d['kind'] == 'follow_up');

bool awaitingPauseConfirmation(AiConversationMessage? message) =>
    message?.isIncomplete == true &&
    const {'pausing', 'checking'}.contains(message?.agentProcessStatus);

bool isSettledReplyStatus(String? status) => const {
  'paused',
  'failed',
  'cancelled',
  'completed',
  'succeeded',
  'partially_completed',
}.contains(status);

/// One in-flight pause per question. Pressing stop again while resume waits
/// withdraws that intent without another HTTP request. No action is replayed
/// on a different account, branch, or a later visit to the conversation.
class ReplyPauseIntent {
  ReplyPauseIntent(this.conversationId, this.revision, this.generation);

  final String conversationId;
  final int revision;
  final int generation;
  bool _resume = false;
  bool _settled = false;
  void Function()? _send;

  bool get resuming => _resume && !_settled;

  void resume() {
    if (!_settled && _send == null) _resume = true;
  }

  void hold() => _resume = false;

  void abandon() {
    _settled = true;
    _send = null;
  }

  void followUp(void Function() send) {
    if (_settled) return;
    _resume = false;
    _send ??= send;
  }

  void settle({
    required bool current,
    required bool paused,
    required bool completed,
    required void Function() onResume,
  }) {
    if (_settled) return;
    _settled = true;
    if (!current) return;
    if (_send != null && (paused || completed)) {
      _send!();
    } else if (_resume && paused) {
      onResume();
    }
  }
}

int nextReplyInstructionSequence(List<dynamic> receipts) =>
    receipts.whereType<Map>().fold<int>(0, (last, entry) {
      final seq = entry['sequence'];
      return seq is int && seq > last ? seq : last;
    }) +
    1;

/// One POST at a time for the same turn. A repeated tap shares its receipt,
/// while a distinct edit waits for the preceding sequence to be acknowledged.
class ReplyInstructionQueue {
  final _pending = <(String, int, bool, String), Future<bool>>{};
  bool get busy => _pending.isNotEmpty;

  Future<bool> submit({
    required String taskId,
    required int generation,
    required bool manual,
    required String text,
    required Future<bool> Function() send,
  }) {
    final key = (taskId, generation, manual, text);
    final pending = _pending[key];
    if (pending != null) return pending;
    final previous = _pending.entries
        .where((e) => e.key.$1 == taskId && e.key.$2 == generation)
        .lastOrNull
        ?.value;
    Future<bool> deliver() async {
      try {
        if (previous != null && !await previous) return false;
        return await send();
      } finally {
        _pending.remove(key);
      }
    }

    return _pending[key] = Future.microtask(deliver);
  }
}

/// Fresh task IDs are unique. A resumed or reattached turn needs a read:
/// legacy servers discard the checkpoint on a second cancel.
Future<String?> requestReplyPause({
  required bool resuming,
  bool fresh = false,
  required Future<Map<String, dynamic>?> Function() read,
  required Future<String?> Function(String? snapshotId) pause,
  required bool Function() sameAccount,
  Duration retryDelay = const Duration(milliseconds: 90),
}) async {
  if (fresh && !resuming && sameAccount()) return pause(null);
  for (var attempt = 0; attempt <= 8 && sameAccount(); attempt++) {
    final task = await read();
    if (!sameAccount()) return null;
    final status = task?['status'] as String?;
    if (status == 'running' || status == 'queued') {
      return pause(task?['agent_snapshot_id'] as String?);
    }
    if (status != null && !(resuming && status == 'paused')) return status;
    if (attempt < 8) {
      await Future<void>.delayed(retryDelay * (attempt + 1).clamp(1, 4));
    }
  }
  return null;
}

/// Evolve the hint and the unfinished reply together. A network failure must
/// not be recorded as a confirmed pause, or as successful completion.
AiConversationRecord withReplyStatus(
  AiConversationRecord record,
  String questionId,
  String notice, {
  String? processStatus,
  String? snapshotId,
}) {
  final question = record.nodeById(questionId);
  if (question == null || question.isDeletedMarker) return record;
  final tip = record.messages.lastOrNull;
  final updateTip =
      tip != null &&
      !tip.isUser &&
      !tip.isDeletedMarker &&
      tip.isIncomplete &&
      tip.parentMessageId == questionId &&
      ((processStatus != null && tip.agentProcessStatus != processStatus) ||
          (snapshotId != null && tip.agentSnapshotId != snapshotId));
  if (!updateTip && question.agentReplyNotice == notice) return record;
  return record.copyWith(
    nodes: [
      for (final node in record.nodes)
        if (node.id == questionId)
          node.copyWith(agentReplyNotice: notice)
        else if (updateTip && node.id == tip.id)
          node.copyWith(
            agentProcessStatus: processStatus,
            agentSnapshotId: snapshotId,
            agentProcessDetails: processStatus == null
                ? null
                : settleChatProcessDetails(
                    node.agentProcessDetails,
                    status: processStatus,
                  ),
          )
        else
          node,
    ],
  );
}

/// Never branch behind an intervening question that has no snapshot.
AiConversationMessage? replyAnchor(
  List<AiConversationMessage> path,
  String id,
) {
  final index = path.indexWhere((m) => m.id == id);
  for (int i = index - 1; i >= 0; i--) {
    final previous = path[i];
    if (previous.isDeletedMarker) continue;
    if (previous.isUser) return null;
    return previous;
  }
  return null;
}

String? compressibleSnapshot(List<AiConversationMessage> path) {
  final answer = path.lastOrNull;
  if (answer == null ||
      answer.isDeletedMarker ||
      answer.isUser ||
      answer.isIncomplete ||
      (answer.agentSnapshotId ?? '').isEmpty ||
      !const {
        null,
        'completed',
        'succeeded',
      }.contains(answer.agentProcessStatus)) {
    return null;
  }
  if (!path.any(
    (m) =>
        m.id != answer.id && !m.isUser && !m.isIncomplete && hasReplyOutput(m),
  )) {
    return null;
  }
  return answer.agentSnapshotId;
}
