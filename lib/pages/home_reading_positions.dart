part of 'home_page.dart';

extension _FollowCurrentReply on _HomePageState {
  void _forgetReadingPosition() {
    _readingPositions.navigation++;
    final record = _conversation;
    if (record == null) return;
    unawaited(
      _readingPositions.save(
        record.id,
        record.messages.map((m) => m.id).toList(),
        null,
      ),
    );
  }
}

extension _RetainReadingPosition on _ConversationMessagesState {
  List<String> get _path =>
      _messageSnapshot.map((message) => message.id).toList();

  List<String> get _latestRows {
    final latest = _messageSnapshot.lastOrNull;
    return [
      if (widget.isGenerating &&
          widget.continuingReplyId == null &&
          latest != null)
        'stream:${latest.isUser ? latest.id : latest.parentMessageId}',
      for (final row in _messageRows.reversed) row.message.id,
    ];
  }

  void _onReadingScroll(ScrollNotification notification) {
    if (notification is ScrollStartNotification &&
            notification.dragDetails != null ||
        notification is UserScrollNotification &&
            notification.direction != ScrollDirection.idle) {
      if (!_readingDrag) widget.readingPositions.navigation++;
      _readingDrag = true;
    }
    if (!_readingDrag || notification is! ScrollEndNotification) return;
    _readingDrag = false;
    final viewport = _messageViewportKey.currentContext?.findRenderObject();
    if (viewport is! RenderBox || !viewport.attached || !viewport.hasSize) {
      return;
    }
    final mark = notification.metrics.extentBefore <= 1
        ? null
        : ChatReadingMark.capture(
            latestFirst: _latestRows,
            anchors: _messageAnchorKeys,
            viewport: viewport,
          );
    unawaited(widget.readingPositions.save(widget.record.id, _path, mark));
  }

  void _resumeReadingWhenStreamArrives() {
    final epoch = _awaitingReadingStream;
    if (epoch == null) return;
    if (epoch != widget.readingPositions.navigation ||
        widget.targetMessageId != null ||
        _readingDrag) {
      _awaitingReadingStream = null;
      return;
    }
    if (widget.streamingReply.value.isEmpty && widget.isGenerating) return;
    _awaitingReadingStream = null;
    _scheduleReadingRestore();
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _scheduleReadingRestore() {
    final epoch = ++_annotationNavigationEpoch;
    final cache = widget.readingPositions;
    final navigation = cache.navigation;
    final account = _artifactSessionRevision.value;
    bool cancelled() =>
        !mounted ||
        epoch != _annotationNavigationEpoch ||
        cache != widget.readingPositions ||
        navigation != cache.navigation ||
        account != _artifactSessionRevision.value ||
        _readingDrag;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (cancelled() || !widget.scrollController.hasClients) return;
      final saved = await widget.readingPositions.read(widget.record.id, _path);
      if (saved == null || cancelled() || !widget.scrollController.hasClients) {
        return;
      }
      final parentId = saved.message.startsWith('stream:')
          ? saved.message.substring(7)
          : null;
      final answer = parentId == null
          ? null
          : _messageRows
                .where(
                  (row) =>
                      !row.message.isUser &&
                      row.message.parentMessageId == parentId,
                )
                .firstOrNull;
      if (parentId != null &&
          answer == null &&
          widget.streamingReply.value.isEmpty &&
          (widget.isGenerating ||
              widget.record.nodeById(parentId)?.agentTaskId != null)) {
        _awaitingReadingStream = navigation;
        return;
      }
      widget.onAnnotationNavigation();
      await saved.restore(
        latestFirst: _latestRows,
        anchors: _messageAnchorKeys,
        heights: _messageRowHeights,
        viewportKey: _messageViewportKey,
        controller: widget.scrollController,
        cancelled: cancelled,
        completedStreamId: answer?.message.id,
      );
    });
  }
}
