part of 'home_page.dart';

/// The previous turn ended while a follow-up was in flight. Keep the saved
/// editor identity until the new user message has actually been stored.
class _DeferredFollowUp {
  _DeferredFollowUp({
    required this.conversationId,
    required this.parent,
    required this.revision,
    required this.text,
    required this.draft,
    required this.capability,
  });

  final String conversationId;
  final String parent;
  final int revision;
  final String text;
  final TextEditingValue? draft;
  final String capability;
  final dispatched = Completer<bool>();

  void finish(bool persisted) {
    if (!dispatched.isCompleted) dispatched.complete(persisted);
  }
}

// Ordinary questions never own the interrupt completer. Their renderer lives
// across turnEnd, independently of a running tool or a real authorization.
class _InlineQuestions {
  _AgentClarification? panel;
  InlineQuestion? group;
  a2ui_core.Subscription? subscription;
  Timer? persist;
  String? visit;
  int? account;
  bool scheduled = false;
  // One automatic offer per newly received group. Never enqueue history.
  final pending = <(String, String)>{};
  final sending = <(String, String)>{};
}

extension _InlineQuestionActions on _HomePageState {
  void _releaseDeferredFollowUps() {
    for (final item in _lateAgentContinuations) {
      item.finish(false);
    }
    _lateAgentContinuations.clear();
  }

  _AgentClarification? _visibleQuestion(_AgentClarification? legacy) {
    if (legacy?.questionPanel == true || legacy?.waitingForOperation == true) {
      return legacy;
    }
    return _inline.panel ?? legacy;
  }

  // Only traverse the visible branch. A regenerated reply with the same
  // user message must not inherit the previous reply's pending choices.
  Iterable<InlineQuestion> _visibleInlineGroups(
    AiConversationRecord record,
  ) sync* {
    final seen = <(String, String)>{};
    for (final node in record.messages.reversed) {
      if (node.isDeletedMarker || node.isUser && node.agentTaskId == null) {
        continue;
      }
      for (final entry in _submittedQuestions(
        node.agentClarification,
      ).reversed) {
        final group = InlineQuestion.read(entry);
        if (group == null || !seen.add(group.key)) continue;
        if (node.isUser && node.agentTaskId != group.taskId) continue;
        if (group.parentId != (node.isUser ? node.id : node.parentMessageId)) {
          continue;
        }
        yield group;
      }
    }
  }

  void _restoreInlineQuestions(AiConversationRecord record) {
    _closeInlineQuestion();
    _inline.visit = record.id;
    _inline.account = CapabilityCloudSync.instance.emailSessionRevision.value;
    _inline.pending.clear();
  }

  void _scheduleInlineQuestion() {
    if (!mounted ||
        _inline.pending.isEmpty ||
        _inline.scheduled ||
        _inline.panel != null) {
      return;
    }
    _inline.scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _inline.scheduled = false;
      final record = _conversation;
      if (!mounted ||
          record == null ||
          _inline.visit != record.id ||
          _inline.account !=
              CapabilityCloudSync.instance.emailSessionRevision.value ||
          _inline.panel != null ||
          _editingQuestion != null ||
          _voicePanelVisible ||
          _instructions.busy ||
          _activeComposerFocus.hasFocus ||
          _sendLocked ||
          _readingCompanionOpen && !_companionChatOpen ||
          _agentClarification.value?.questionPanel == true ||
          _agentClarification.value?.waitingForOperation == true) {
        return;
      }
      final unanswered = _visibleInlineGroups(record)
          .where(
            (group) =>
                group.needsAttention && _inline.pending.contains(group.key),
          )
          .lastOrNull;
      if (unanswered != null) _openInlineQuestion(unanswered);
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  Future<void> _receiveInlineQuestions(
    String conversationId,
    String parentId,
    String taskId,
    List events, {
    String prefix = '',
    required bool offer,
  }) async {
    if (events.isEmpty) return;
    final account = CapabilityCloudSync.instance.emailSessionRevision.value;
    final stored = await _historyService.get(conversationId);
    if (!mounted ||
        account != CapabilityCloudSync.instance.emailSessionRevision.value ||
        stored == null ||
        stored.nodeById(parentId)?.agentTaskId != taskId) {
      return;
    }
    final saved = _submittedQuestions(
      stored.nodeById(parentId)?.agentClarification,
    );
    final seen = {
      for (final entry in saved)
        if (entry['task_id'] == taskId) entry['inline_id'],
    };
    for (final event in events.whereType<Map>()) {
      if (!seen.add(event['id'])) continue;
      final group = InlineQuestion.receive(
        event,
        taskId: taskId,
        parentId: parentId,
        prefix: prefix,
      );
      if (group == null) continue;
      if (_conversation?.id == conversationId &&
          (_inline.visit != conversationId || _inline.account != account)) {
        _restoreInlineQuestions(_conversation!);
      }
      if (offer && _conversation?.id == conversationId) {
        _inline.pending.add(group.key);
      }
      await _storeInlineQuestion(conversationId, group);
      if (!mounted ||
          account != CapabilityCloudSync.instance.emailSessionRevision.value) {
        return;
      }
      if (_conversation?.id == conversationId) _scheduleInlineQuestion();
    }
  }

  Future<void> _storeInlineQuestion(
    String conversationId,
    InlineQuestion group, {
    bool persistOnly = false,
  }) {
    final account = CapabilityCloudSync.instance.emailSessionRevision.value;
    final record = _conversation;
    if (!persistOnly &&
        mounted &&
        record != null &&
        record.id == conversationId) {
      final updated = record.withInlineQuestion(group);
      _conversation = updated;
      _messages
        ..clear()
        ..addAll(updated.messages);
      _refreshInlinePanel();
    }
    final previous = _agentQuestionDraftWrite;
    final pending = () async {
      await previous.catchError((Object _) {});
      if (account != CapabilityCloudSync.instance.emailSessionRevision.value) {
        return;
      }
      try {
        await _historyService.saveInlineQuestion(conversationId, group);
      } on Object {
        if (mounted &&
            _conversation?.id == conversationId &&
            account ==
                CapabilityCloudSync.instance.emailSessionRevision.value) {
          _showReplyError('问题暂时无法保存，当前填写的内容已保留');
        }
      }
    }();
    _agentQuestionDraftWrite = pending;
    return pending;
  }

  void _flushInlineDraft({bool persistOnly = false}) {
    final panel = _inline.panel;
    final group = _inline.group;
    if (_inline.persist == null || panel == null || group == null) return;
    _inline.persist?.cancel();
    _inline.persist = null;
    if (_inline.account ==
        CapabilityCloudSync.instance.emailSessionRevision.value) {
      unawaited(
        _storeInlineQuestion(
          panel.conversationId,
          group,
          persistOnly: persistOnly,
        ),
      );
    }
  }

  void _collapseInlineFromChat() {
    if (_inline.panel?.submitting != false) return;
    FocusManager.instance.primaryFocus?.unfocus();
    _closeInlineQuestion();
  }

  void _closeInlineQuestion({bool disposing = false}) {
    final panel = _inline.panel;
    if (panel == null) return;
    _flushInlineDraft(persistOnly: disposing);
    _inline.subscription?.unsubscribe();
    _inline.subscription = null;
    _inline.panel = null;
    _inline.group = null;
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _disposeAgentSurface(panel.processor),
    );
    if (!disposing) {
      if (_agentClarification.value?.questionPanel != true) {
        _unlockAgentQuestionLayout();
      }
      _refreshInlinePanel();
      _scheduleInlineQuestion();
    }
  }

  void _openInlineQuestion(InlineQuestion selected) {
    final record = _conversation;
    if (record == null ||
        !mounted ||
        _inline.sending.contains(selected.key) ||
        _inline.account !=
            CapabilityCloudSync.instance.emailSessionRevision.value ||
        _agentClarification.value?.questionPanel == true ||
        _agentClarification.value?.waitingForOperation == true) {
      return;
    }
    final current = _visibleInlineGroups(
      record,
    ).where((e) => e.key == selected.key).firstOrNull;
    if (current == null || current.complete) return;
    if (_inline.panel != null) _closeInlineQuestion();
    var index = current.index;
    if (current.answers.containsKey(current.questions[index]['id']) ||
        current.needsAttention &&
            (current.draft[current.questions[index]['id']]
                    as Map?)?['skipped'] ==
                true) {
      index = current.questions.indexWhere(
        (q) =>
            !current.answers.containsKey(q['id']) &&
            (!current.needsAttention ||
                (current.draft[q['id']] as Map?)?['skipped'] != true),
      );
    }
    final group = current.update(index: index);
    final processor =
        a2ui_core.MessageProcessor<a2ui_flutter.ComponentImplementation>(
          catalogs: [_agentClarificationCatalog],
          defaultVersion: a2ui_core.A2uiProtocolVersion.v0_9,
          validationConfig: a2ui_core.ValidationConfig.relaxed,
        );
    final surfaceId = _createAgentQuestionSurface(
      processor: processor,
      taskId: group.taskId,
      questions: group.questions,
      draft: group.draft,
      currentIndex: group.index,
      paused: false,
      inline: group,
    );
    _inline.group = group;
    _inline.pending.remove(group.key);
    _inline.panel = _AgentClarification(
      processor: processor,
      surfaceIds: [surfaceId],
      conversationId: record.id,
      messageId: group.parentId,
      generation: _requestGeneration,
      status: '问题',
      taskId: group.taskId,
      questionPanel: true,
    );
    _inline.subscription = processor.model.onAction.subscribe((event) {
      final panel = _inline.panel;
      final value = _inline.group;
      if (!mounted ||
          panel == null ||
          panel.submitting ||
          value == null ||
          !identical(panel.processor, processor) ||
          record.id != _conversation?.id ||
          _inline.account !=
              CapabilityCloudSync.instance.emailSessionRevision.value) {
        return;
      }
      final action = event.toJson();
      final data = action['context'];
      if (data is! Map ||
          data['draft'] is! Map ||
          data['current_index'] is! int) {
        return;
      }
      final next = value.update(
        draft: Map<String, Object?>.from(data['draft'] as Map),
        index: (data['current_index'] as int).clamp(
          0,
          value.questions.length - 1,
        ),
      );
      _inline.group = next;
      _inline.persist?.cancel();
      _inline.persist = Timer(
        const Duration(milliseconds: 300),
        _flushInlineDraft,
      );
      switch (action['name']) {
        case 'question_collapse':
          _closeInlineQuestion();
        case 'question_submit':
          unawaited(_submitInlineQuestion(record.id, next, panel));
      }
    });
    _lockAgentQuestionLayout();
    _refreshInlinePanel();
  }

  Future<void> _submitInlineQuestion(
    String conversationId,
    InlineQuestion group,
    _AgentClarification panel,
  ) async {
    final submission = group.submissionText;
    final text = submission.isEmpty
        ? ''
        : '已在面板作答。请按下面的选择直接接着回答，不要重建或描述提问界面。\n$submission';
    final account = _inline.account;
    if (text.isEmpty || !_inline.sending.add(group.key)) return;
    _inline.panel = panel.copyWith(submitting: true);
    _flushInlineDraft();
    _refreshInlinePanel();
    var sent = false;
    try {
      sent = await _sendQuestionFollowUp(
        text: text,
        conversationId: conversationId,
        parentMessageId: group.parentId,
        taskId: group.taskId,
      );
    } on Object {
      // Keep the same surface and all editor values on delivery failure.
    } finally {
      _inline.sending.remove(group.key);
    }
    if (account != CapabilityCloudSync.instance.emailSessionRevision.value) {
      return;
    }
    if (sent) {
      final accepted = group.pendingAnswers;
      final updated = group.update(
        draft: {...group.draft}
          ..removeWhere((key, _) => accepted.containsKey(key)),
        answers: {...group.answers, ...accepted},
      );
      await _storeInlineQuestion(conversationId, updated);
    }
    if (!mounted || _inline.group?.key != group.key) return;
    if (sent) {
      _closeInlineQuestion();
    } else {
      _inline.panel = panel;
      _refreshInlinePanel();
      _showReplyError('回答未发送，填写内容已保留，请重试');
    }
  }

  void _onQuestionFollowUpSent(String conversationId, String text) {
    final record = _conversation;
    if (!mounted ||
        record == null ||
        record.id != conversationId ||
        _inline.account !=
            CapabilityCloudSync.instance.emailSessionRevision.value) {
      return;
    }
    final matching = _visibleInlineGroups(record)
        .where((g) => g.needsAttention)
        .map((g) => g.matchSentText(text))
        .nonNulls
        .take(2)
        .toList();
    if (matching.length == 1) {
      final updated = matching.single;
      if (_inline.group?.key == updated.key) _closeInlineQuestion();
      unawaited(_storeInlineQuestion(conversationId, updated));
    }
    _scheduleInlineQuestion();
  }
}
