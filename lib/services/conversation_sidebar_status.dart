import 'package:shared_preferences/shared_preferences.dart' as platform;
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'account_preferences.dart';

import '../features/ai_study_annotation/data/ai_conversation_history.dart';
import '../features/capabilities/data/capability_cloud_sync.dart';
import 'a2ui_genkit_bridge.dart';

enum SidebarConversationStatus {
  running,
  pausing,
  waitingForAnswer,
  waitingForConfirmation,
  paused,
  completed,
}

class ConversationSidebarStatusStore extends ChangeNotifier {
  ConversationSidebarStatusStore({
    required this._accountOwner,
    required this._sessionRevision,
    required this._findTask,
    this._snapshotInteraction,
  }) {
    _sessionRevision.addListener(_resetSession);
  }

  static final instance = ConversationSidebarStatusStore(
    accountOwner: () => CapabilityCloudSync.instance.capabilityOwnerEmail,
    sessionRevision: CapabilityCloudSync.instance.emailSessionRevision,
    findTask: CapabilityCloudSync.instance.findTask,
    snapshotInteraction: (taskId, snapshotId) async {
      final snapshot = await CapabilityCloudSync.instance
          .createRemoteAgent()
          .getSnapshot(snapshotId: snapshotId);
      if (snapshot == null) return null;
      final last = snapshot.messages.lastOrNull;
      for (final part in last?.content ?? const []) {
        final interrupt = part.metadata?['interrupt'];
        if (part.isToolRequest && interrupt is Map) {
          return interrupt['type']?.toString();
        }
      }
      return pendingA2uiFromSnapshot(snapshot.messages, taskId) == null
          ? null
          : 'a2ui_action';
    },
  );

  final Future<String?> Function() _accountOwner;
  final ValueListenable<int> _sessionRevision;
  final Future<Map<String, dynamic>?> Function(String) _findTask;
  final Future<String?> Function(String, String)? _snapshotInteraction;
  final _remoteStatus =
      <String, ({String status, String? type, String? snapshot})>{};
  final _lookups = <String, Future<void>>{};
  final _presentedAnswers = <String, String>{};
  platform.SharedPreferences? _preferences;
  String? _prefix;
  Future<void>? _loading;
  bool _disposed = false;

  void _resetSession() {
    _prefix = null;
    _preferences = null;
    _loading = null;
    _lookups.clear();
    _remoteStatus.clear();
    _presentedAnswers.clear();
    notifyListeners();
  }

  Future<void> _load() => _loading ??= _loadAccount(_sessionRevision.value);

  Future<void> _loadAccount(int revision) async {
    try {
      final owner = await _accountOwner();
      if (owner == null || owner.isEmpty) return;
      final preferences = await SharedPreferences.getInstance();
      if (!_isCurrent(revision)) return;
      final scope = sha256.convert(utf8.encode(owner.trim().toLowerCase()));
      _prefix = 'xiaoqi.sidebar.status.v1.$scope';
      _preferences = preferences;
      notifyListeners();
    } on Object {
      // A failed local credential read can be retried on the next refresh.
    } finally {
      if (_isCurrent(revision) && _prefix == null) _loading = null;
    }
  }

  bool _isCurrent(int revision) =>
      !_disposed && revision == _sessionRevision.value;

  static String? _taskId(
    AiConversationMessage question,
    AiConversationMessage? answer,
  ) {
    final boundTask = question.agentTaskId;
    if (answer != null &&
        (boundTask == null || boundTask == answer.agentTaskId) &&
        _isDeliveredSkill(answer)) {
      // Older turns kept waiting_for_user after the generated skill was saved.
      // A new regeneration binds a different task to the same user message.
      return null;
    }
    if (boundTask != null) return boundTask;
    if (answer != null &&
        (answer.isIncomplete ||
            answer.agentProcessStatus == 'waiting_for_user')) {
      if (answer.agentTaskId != null) return answer.agentTaskId;
    }
    final clarification = question.agentClarification;
    if ((answer == null || answer.isIncomplete) &&
        const {
          'paused',
          'waiting_for_user',
          'submitting',
        }.contains(clarification?['status'])) {
      return clarification?['task_id']?.toString();
    }
    return null;
  }

  // AiConversationRecord.messages is the selected root-to-leaf path.
  static (AiConversationMessage?, AiConversationMessage?) _visibleTurn(
    AiConversationRecord record,
  ) {
    final path = record.messages;
    final question = path.where((node) => node.isUser).lastOrNull;
    final last = path.lastOrNull;
    final answer =
        last != null && !last.isUser && last.parentMessageId == question?.id
        ? last
        : null;
    return (question, answer);
  }

  /// Reads the selected branch synchronously. [refresh] verifies ownership of
  /// pending tasks through the authenticated task endpoint.
  SidebarConversationStatus? statusFor(AiConversationRecord record) {
    final (question, answer) = _visibleTurn(record);
    if (question == null || _prefix == null) return null;
    final taskId = _taskId(question, answer);
    if (taskId != null) {
      final details = _remoteStatus[taskId];
      final remote = details?.status;
      final clarification = question.agentClarification;
      final local = clarification != null && clarification['task_id'] == taskId
          ? clarification['status']
          : null;
      final tracked = _preferences?.getBool('$_prefix.task.$taskId') == true;
      if ((remote == null && !tracked) ||
          remote == 'missing' ||
          remote == 'cancelled' ||
          remote == 'failed' ||
          local == 'cancelled') {
        return null;
      }
      if (remote == 'paused' ||
          (local == 'paused' &&
              !const {'completed', 'succeeded', 'partially_completed'}.contains(remote))) {
        return SidebarConversationStatus.paused;
      }
      switch (remote) {
        case 'pausing':
          return SidebarConversationStatus.pausing;
        case 'queued':
        case 'running':
          return SidebarConversationStatus.running;
        case null:
        case 'waiting_for_user':
          if (local == 'submitting') return SidebarConversationStatus.running;
          if (local == 'waiting_for_user' ||
              details?.type == 'user_questions') {
            return SidebarConversationStatus.waitingForAnswer;
          }
          return remote == null
              ? null
              : SidebarConversationStatus.waitingForConfirmation;
        case 'awaiting_network_permission':
          return SidebarConversationStatus.waitingForConfirmation;
        case 'succeeded':
        case 'completed':
          if (details?.type == 'a2ui_action') {
            return SidebarConversationStatus.waitingForConfirmation;
          }
          if (tracked) {
            return SidebarConversationStatus.completed;
          }
      }
      return null;
    }
    if (answer == null || !_isSuccessfulAnswer(answer)) return null;
    return _preferences?.getBool(_receipt(record, answer)) == true
        ? SidebarConversationStatus.completed
        : null;
  }

  Future<void> refresh(Iterable<AiConversationRecord> records) async {
    final revision = _sessionRevision.value;
    await _load();
    if (_prefix == null || !_isCurrent(revision)) return;
    final ids = <String>{};
    for (final record in records) {
      final (question, answer) = _visibleTurn(record);
      if (question == null) continue;
      final id = _taskId(question, answer);
      if (id != null) ids.add(id);
    }
    final iterator = ids.iterator;
    while (iterator.moveNext() && _isCurrent(revision)) {
      final batch = [iterator.current];
      while (batch.length < 4 && iterator.moveNext()) {
        batch.add(iterator.current);
      }
      await Future.wait([
        for (final id in batch)
          _lookups.putIfAbsent(id, () => _refreshTask(id, revision)),
      ]);
    }
  }

  Future<void> _refreshTask(String id, int revision) async {
    final before = _remoteStatus[id];
    try {
      final task = await _findTask(id);
      if (!_isCurrent(revision) || _remoteStatus[id] != before) return;
      final status = task?['status']?.toString() ?? 'missing';
      String? type = task?['interrupt_type']?.toString();
      final snapshot = task?['agent_snapshot_id']?.toString();
      if (snapshot == null && before?.status == status) type ??= before?.type;
      if (type == null &&
          snapshot != null &&
          task?['remote_agent_turn'] == true &&
          const {
            'waiting_for_user',
            'succeeded',
            'completed',
          }.contains(status)) {
        if (before?.status == status && before?.snapshot == snapshot) {
          type = before?.type;
        } else {
          type = await _snapshotInteraction?.call(id, snapshot);
        }
      }
      if (!_isCurrent(revision) || _remoteStatus[id] != before) return;
      final next = (status: status, type: type, snapshot: snapshot);
      if (before != next) {
        _remoteStatus[id] = next;
        notifyListeners();
      }
    } on Object {
      // Keep the last confirmed status while the network is unavailable.
    } finally {
      if (_isCurrent(revision)) _lookups.remove(id);
    }
  }

  /// Accepts a confirmed state from the existing task stream or heartbeat.
  Future<void> noteTaskStatus(
    String taskId,
    String status, {
    String? interruptType,
  }) async {
    if (taskId.isEmpty || status.isEmpty) return;
    final revision = _sessionRevision.value;
    await _load();
    if (_prefix == null || !_isCurrent(revision)) return;
    final before = _remoteStatus[taskId];
    if (before?.status == status &&
        (interruptType == null || interruptType == before?.type)) {
      return;
    }
    _remoteStatus[taskId] = (
      status: status,
      type: interruptType,
      snapshot: null,
    );
    notifyListeners();
  }

  /// Marks an explicitly created or resumed task as eligible for an unread
  /// completion when the server finishes before a local answer is written.
  Future<void> trackTask(String taskId) async {
    if (taskId.isEmpty) return;
    await _storeMarker('task.$taskId', true);
  }

  static bool _isSuccessfulAnswer(AiConversationMessage answer) =>
      !answer.isUser &&
      !answer.isDeletedMarker &&
      !answer.isIncomplete &&
      (const {
            null,
            'completed',
            'succeeded',
          }.contains(answer.agentProcessStatus) ||
          _isDeliveredSkill(answer));

  static bool _isDeliveredSkill(AiConversationMessage answer) {
    if (answer.isUser ||
        answer.isDeletedMarker ||
        answer.isIncomplete ||
        !const {
          null,
          'completed',
          'succeeded',
          'waiting_for_user',
        }.contains(answer.agentProcessStatus)) {
      return false;
    }
    return switch (answer.capabilityMetadata) {
      {'type': 'draft', 'kind': 'skill', 'draft_id': final String id} ||
      {'type': 'skill', 'id': final String id} => id.trim().isNotEmpty,
      _ => false,
    };
  }

  String _answerKey(
    AiConversationRecord record,
    AiConversationMessage answer,
  ) => 'answer.${record.id}.${answer.id}.${answer.agentSnapshotId ?? ''}';

  String _receipt(AiConversationRecord record, AiConversationMessage answer) =>
      '$_prefix.${_answerKey(record, answer)}';

  Future<void> recordCompleted(
    AiConversationRecord record,
    AiConversationMessage answer,
  ) async {
    if (!_isSuccessfulAnswer(answer) || record.nodeById(answer.id) == null) {
      return;
    }
    final key = _answerKey(record, answer);
    await _storeMarker(
      key,
      _presentedAnswers[record.id] != key,
      onlyIfNew: true,
    );
  }

  Future<void> markSeen(
    AiConversationRecord record,
    AiConversationMessage answer,
  ) async {
    if (!_isSuccessfulAnswer(answer) ||
        _visibleTurn(record).$2?.id != answer.id) {
      return;
    }
    final key = _answerKey(record, answer);
    _presentedAnswers[record.id] = key;
    await _storeMarker(key, false, onlyIfTracked: true);
  }

  Future<void> _storeMarker(
    String suffix,
    bool value, {
    bool onlyIfNew = false,
    bool onlyIfTracked = false,
  }) async {
    final revision = _sessionRevision.value;
    await _load();
    final prefs = _preferences;
    if (prefs == null || !_isCurrent(revision)) return;
    final key = '$_prefix.$suffix';
    final previous = prefs.getBool(key);
    if (previous == value ||
        (onlyIfNew && previous != null) ||
        (onlyIfTracked && previous == null)) {
      return;
    }
    try {
      await prefs.setBool(key, value);
    } on Object {
      // A device storage failure must not interrupt the agent turn.
      return;
    }
    if (_isCurrent(revision)) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _sessionRevision.removeListener(_resetSession);
    super.dispose();
  }
}
