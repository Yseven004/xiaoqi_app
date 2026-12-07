part of 'note_editor_annotation.dart';

class _Draft {
  _Draft({this.askPi = false});

  String text = '';
  bool askPi;
  File? audio;
  int seconds = 0;
  bool get hasContent => text.trim().isNotEmpty || audio != null;
}

class _Entry {
  const _Entry(
    this.id,
    this.anchor,
    this.message,
    this.updatedAt,
    this.detached,
  );

  factory _Entry.fromMap(Map<String, Object?> map) => _Entry(
    map['id'] as int,
    (
      start: map['start'] as int,
      end: map['end'] as int,
      quote: map['quote'] as String,
    ),
    _Message.decode(map['body'] as String),
    map['updated_at'] as String,
    map['detached'] == 1,
  );

  final int id;
  final _Anchor anchor;
  final _Message message;
  final String updatedAt;
  final bool detached;
}

class _Message {
  const _Message({
    required this.text,
    this.askPi = false,
    this.audio,
    this.seconds = 0,
    this.answer,
    this.error,
  });

  factory _Message.decode(String body) {
    if (!body.startsWith(_prefix)) return _Message(text: body);
    try {
      final json =
          jsonDecode(body.substring(_prefix.length)) as Map<String, dynamic>;
      return _Message(
        text: json['text'] as String,
        askPi: json['pi'] == true,
        audio: json['audio'] as String?,
        seconds: json['seconds'] as int? ?? 0,
        answer: json['answer'] as String?,
        error: json['error'] as String?,
      );
    } on FormatException {
      return _Message(text: body);
    } on TypeError {
      return _Message(text: body);
    }
  }

  static const _prefix = 'pi-note-comment-v1\n';
  final String text;
  final bool askPi;
  final String? audio;
  final int seconds;
  final String? answer;
  final String? error;

  String encode() {
    if (!askPi && audio == null && !text.startsWith(_prefix)) return text;
    final json = jsonEncode({
      'text': text,
      if (askPi) 'pi': true,
      if (audio != null) 'audio': audio,
      if (audio != null) 'seconds': seconds,
      if (answer != null) 'answer': answer,
      if (error != null) 'error': error,
    });
    return '$_prefix$json';
  }

  _Message reply(String? answer, {String? error}) => _Message(
    text: text,
    askPi: askPi,
    audio: audio,
    seconds: seconds,
    answer: answer,
    error: error,
  );
}

enum _CommentMenu { copy, recipient, close }

class _AnnotationCard extends StatelessWidget {
  const _AnnotationCard({super.key, required this.state, required this.anchor});

  final NoteEditorAnnotationState state;
  final _Anchor anchor;

  @override
  Widget build(BuildContext context) {
    final entries = state._entries
        .where((entry) => entry.anchor == anchor)
        .toList();
    final draft = state._drafts[anchor]!;
    final reply = entries.isNotEmpty;
    final pending = entries.any(
      (entry) => state._pending[entry.id] == entry.updatedAt,
    );
    final composer = _composer(draft, reply: reply, pending: pending);
    return Material(
      key: const ValueKey('note-comment-card-surface'),
      color: Colors.white,
      surfaceTintColor: Colors.transparent,
      elevation: 3,
      shadowColor: const Color(0x26000000),
      shape: RoundedRectangleBorder(
        side: const BorderSide(color: noteEditorDivider),
        borderRadius: BorderRadius.circular(16),
      ),
      clipBehavior: Clip.antiAlias,
      textStyle: const TextStyle(
        color: noteEditorInk,
        fontFamily: 'NotoSansCJKSC',
        fontSize: 14,
        height: 1.45,
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          if (!reply) {
            return SingleChildScrollView(primary: false, child: composer);
          }
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Flexible(child: _thread(entries)),
              ConstrainedBox(
                constraints: BoxConstraints(
                  // Keep the focused EditableText mounted as the keyboard
                  // shrinks the viewport. The composer gets the space first.
                  maxHeight: constraints.maxHeight < 110
                      ? constraints.maxHeight
                      : math.max(58, constraints.maxHeight * .55),
                ),
                child: SingleChildScrollView(primary: false, child: composer),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _composer(_Draft draft, {required bool reply, required bool pending}) {
    final recording = state._recording != null;
    final ready = !recording && !state._busy && !state._micBusy;
    final canSend = ready && !pending && draft.hasContent;
    final field = TextField(
      controller: state._input,
      focusNode: state._focus,
      selectionControls: noteEditorSelectionHandles,
      contextMenuBuilder: noteEditorFieldMenu,
      readOnly: state._busy,
      minLines: !reply && draft.audio == null ? 2 : 1,
      maxLines: 4,
      textInputAction: TextInputAction.newline,
      cursorColor: noteEditorInk,
      style: const TextStyle(color: noteEditorInk, fontSize: 15, height: 1.45),
      decoration: InputDecoration(
        hintText: !reply
            ? '写下评论或编辑建议'
            : draft.askPi && draft.audio == null
            ? '回复 π…'
            : '回复…',
        hintStyle: const TextStyle(color: noteEditorMuted, fontSize: 15),
        filled: false,
        isDense: true,
        border: InputBorder.none,
        contentPadding: const EdgeInsets.symmetric(vertical: 6),
      ),
      onTapOutside: (_) {}, // The card's backdrop owns dismissal.
    );
    final controls = recording
        ? _RecordingControls(state: state)
        : Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              NoteEditorPressable(
                label: '开始录音',
                onTap: ready ? (_) => state._toggleRecording() : null,
                child: const Icon(
                  PhosphorIconsRegular.microphone,
                  size: 20,
                  color: noteEditorInk,
                ),
              ),
              NoteEditorPressable(
                label: state._busy
                    ? '正在发送'
                    : draft.askPi && draft.audio == null
                    ? '发送给 π'
                    : '发送评论',
                onTap: canSend ? (_) => state._send() : null,
                child: CircleAvatar(
                  radius: 17,
                  backgroundColor: canSend
                      ? noteEditorInk
                      : const Color(0xFFB8BABF),
                  foregroundColor: Colors.white,
                  child: Icon(
                    state._busy
                        ? PhosphorIconsRegular.dotsThree
                        : PhosphorIconsRegular.arrowUp,
                    size: 19,
                  ),
                ),
              ),
            ],
          );
    final attachment = switch (draft.audio) {
      final file? => Align(
        alignment: AlignmentDirectional.centerStart,
        child: _RecordingChip(
          key: ValueKey(file.path),
          resolve: () async => file,
          seconds: draft.seconds,
          onRemove: state._removeRecording,
        ),
      ),
      null => null,
    };
    final error = state._error;
    if (reply) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 10),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ?attachment,
            DecoratedBox(
              key: const ValueKey('note-comment-reply-pill'),
              decoration: BoxDecoration(
                color: Colors.white,
                border: Border.all(color: noteEditorDivider),
                borderRadius: BorderRadius.circular(26),
              ),
              child: Padding(
                padding: const EdgeInsetsDirectional.only(start: 12, end: 2),
                child: recording
                    ? Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [field, controls],
                      )
                    : Row(
                        children: [
                          Expanded(child: field),
                          controls,
                        ],
                      ),
              ),
            ),
            if (error != null)
              Text(error, style: const TextStyle(color: noteEditorDanger)),
          ],
        ),
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 7),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ?attachment,
              field,
              if (error != null)
                Text(error, style: const TextStyle(color: noteEditorDanger)),
            ],
          ),
        ),
        const Divider(height: 1, color: noteEditorDivider),
        Padding(
          padding: const EdgeInsetsDirectional.only(start: 6, end: 2),
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Checkbox(
                    value: draft.askPi,
                    onChanged: !ready || draft.audio != null
                        ? null
                        : state._setAskPi,
                    semanticLabel: '发送给 π',
                    activeColor: noteEditorSelection,
                    checkColor: Colors.white,
                    side: const BorderSide(color: noteEditorFrameBorder),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(3),
                    ),
                  ),
                  const Flexible(child: Text('发送给 π')),
                ],
              ),
              controls,
            ],
          ),
        ),
      ],
    );
  }

  Widget _thread(List<_Entry> entries) => Stack(
    children: [
      SingleChildScrollView(
        key: const ValueKey('note-comment-thread'),
        primary: false,
        padding: const EdgeInsetsDirectional.fromSTEB(14, 14, 44, 2),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final entry in entries)
              _buildEntry(entry, entries.first.id, entry == entries.last),
          ],
        ),
      ),
      PositionedDirectional(
        top: 1,
        end: 4,
        child: NoteEditorPressable(
          label: '评论操作',
          persistent: true,
          onTap: (anchor) => _openMenu(anchor, entries),
          child: const Icon(
            PhosphorIconsRegular.dotsThree,
            size: 20,
            color: noteEditorInk,
          ),
        ),
      ),
    ],
  );

  Widget _buildEntry(_Entry entry, int threadId, bool last) {
    final message = entry.message;
    final pending = state._pending[entry.id] == entry.updatedAt;
    final error = message.error ?? '尚未收到回复';
    final time = _compactTime(entry.updatedAt);
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 0, 4, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _ThreadLine(
            leading: const Icon(PhosphorIconsRegular.user, size: 16),
            author: '你',
            time: time,
            connectsToReply: message.askPi,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (message.text.isNotEmpty) Text(message.text),
                if (message.audio case final path?)
                  _RecordingChip(
                    key: ValueKey(path),
                    resolve: () => state.widget.session.readAttachment(path),
                    seconds: message.seconds,
                  ),
              ],
            ),
          ),
          if (message.askPi) ...[
            _ThreadLine(
              leading: const Text(
                'π',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
              author: 'π',
              time: time,
              child: pending
                  ? const Text('处理中…', style: TextStyle(color: noteEditorMuted))
                  : message.answer != null
                  ? Text(message.answer!)
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          error,
                          style: const TextStyle(color: noteEditorDanger),
                        ),
                        if (last)
                          NoteEditorTextButton(
                            label: '重试',
                            onPressed: state._pending.isEmpty
                                ? () => state._retry(entry, threadId)
                                : null,
                          ),
                      ],
                    ),
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _openMenu(BuildContext anchor, List<_Entry> entries) async {
    final text = [
      for (final entry in entries) ...[
        if (entry.message.text.isNotEmpty) entry.message.text,
        ?entry.message.answer,
      ],
    ].join('\n');
    final draft = state._draft;
    final askPi = draft?.askPi ?? false;
    final action = await showNoteEditorPopover<_CommentMenu>(
      context: anchor,
      anchor: anchor,
      alignEnd: true,
      builder: (context) => NoteEditorMenuPanel(
        width: 160,
        children: [
          if (text.isNotEmpty)
            NoteEditorMenuItem(
              label: '复制内容',
              icon: PhosphorIconsRegular.copy,
              onTap: () => closeNoteEditorPopover(context, _CommentMenu.copy),
            ),
          NoteEditorMenuItem(
            label: askPi ? '回复为评论' : '回复给 π',
            icon: PhosphorIconsRegular.arrowBendUpLeft,
            enabled: draft?.audio == null && !state._busy,
            onTap: () =>
                closeNoteEditorPopover(context, _CommentMenu.recipient),
          ),
          NoteEditorMenuItem(
            label: '收起对话',
            icon: PhosphorIconsRegular.x,
            onTap: () => closeNoteEditorPopover(context, _CommentMenu.close),
          ),
        ],
      ),
    );
    if (!state._current) return;
    switch (action) {
      case _CommentMenu.copy:
        await Clipboard.setData(ClipboardData(text: text));
      case _CommentMenu.recipient:
        state._setAskPi(!askPi);
      case _CommentMenu.close:
        state.dismiss(closeCard: true);
      case null:
        break;
    }
  }

  static String? _compactTime(String time) {
    final recorded = DateTime.tryParse(time)?.toLocal();
    if (recorded == null) return null;
    if (DateTime.now().difference(recorded) < const Duration(minutes: 1)) {
      return '刚刚';
    }
    final hour = recorded.hour.toString().padLeft(2, '0');
    final minute = recorded.minute.toString().padLeft(2, '0');
    return '$hour:$minute';
  }
}

class _RecordingControls extends StatelessWidget {
  const _RecordingControls({required this.state});
  final NoteEditorAnnotationState state;

  @override
  Widget build(BuildContext context) {
    final minutes = state._clock.elapsed.inMinutes.toString().padLeft(2, '0');
    final seconds = (state._clock.elapsed.inSeconds % 60).toString().padLeft(
      2,
      '0',
    );
    const blue = Color(0xFF0863E8);
    return Material(
      color: const Color(0xFFEBF3FF),
      elevation: 1,
      shadowColor: const Color(0x10085FCE),
      borderRadius: BorderRadius.circular(24),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: Padding(
              padding: const EdgeInsetsDirectional.only(start: 12),
              child: Text(
                '录音中 $minutes:$seconds',
                style: const TextStyle(color: blue),
              ),
            ),
          ),
          NoteEditorPressable(
            label: '停止录音',
            onTap: state._micBusy ? null : (_) => state._toggleRecording(),
            child: const Icon(Icons.stop_rounded, color: blue, size: 20),
          ),
        ],
      ),
    );
  }
}

class _ThreadLine extends StatelessWidget {
  const _ThreadLine({
    required this.leading,
    required this.author,
    required this.child,
    this.time,
    this.connectsToReply = false,
  });

  final Widget leading;
  final String author;
  final String? time;
  final bool connectsToReply;
  final Widget child;

  @override
  Widget build(BuildContext context) => Stack(
    children: [
      if (connectsToReply)
        const PositionedDirectional(
          start: 13.5,
          top: 31,
          bottom: 4,
          child: SizedBox(
            width: 1,
            child: ColoredBox(color: noteEditorDivider),
          ),
        ),
      Padding(
        padding: EdgeInsets.only(bottom: connectsToReply ? 13 : 0),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            CircleAvatar(
              radius: 14,
              backgroundColor: noteEditorBlockFill,
              foregroundColor: noteEditorInk,
              child: leading,
            ),
            const SizedBox(width: 9),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        author,
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                      if (time case final caption?)
                        Text(
                          caption,
                          style: const TextStyle(
                            color: noteEditorMuted,
                            fontSize: 12,
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 2),
                  child,
                ],
              ),
            ),
          ],
        ),
      ),
    ],
  );
}

class _RecordingChip extends StatefulWidget {
  const _RecordingChip({
    super.key,
    required this.resolve,
    required this.seconds,
    this.onRemove,
  });

  final Future<File?> Function() resolve;
  final int seconds;
  final VoidCallback? onRemove;

  @override
  State<_RecordingChip> createState() => _RecordingChipState();
}

class _RecordingChipState extends State<_RecordingChip> {
  final _player = AudioPlayer();
  bool _working = false;
  bool _error = false;

  Future<void> _toggle() async {
    setState(() {
      _working = true;
      _error = false;
    });
    try {
      switch (_player.state) {
        case PlayerState.playing:
          await _player.pause();
        case PlayerState.paused:
          await _player.resume();
        case _:
          final file = await widget.resolve();
          if (!mounted) return;
          if (file == null || !await file.exists()) throw StateError('录音已不可用');
          if (mounted) await _player.play(DeviceFileSource(file.path));
      }
    } catch (_) {
      if (mounted) setState(() => _error = true);
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  @override
  void dispose() {
    unawaited(_player.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final minutes = widget.seconds ~/ 60;
    final seconds = (widget.seconds % 60).toString().padLeft(2, '0');
    final colors = Theme.of(context).colorScheme;
    return StreamBuilder<PlayerState>(
      stream: _player.onPlayerStateChanged,
      initialData: _player.state,
      builder: (context, snapshot) {
        final playing = snapshot.data == PlayerState.playing;
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Material(
              color: noteEditorMenuHighlight,
              borderRadius: BorderRadius.circular(24),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Tooltip(
                    message: playing ? '暂停录音' : '播放录音',
                    child: NoteEditorTextButton(
                      label: '$minutes:$seconds',
                      onPressed: _working ? null : _toggle,
                      icon: playing ? Icons.pause : Icons.play_arrow,
                    ),
                  ),
                  if (widget.onRemove != null)
                    NoteEditorPressable(
                      label: '移除录音',
                      onTap: (_) => widget.onRemove?.call(),
                      child: const Icon(Icons.close, size: 16),
                    ),
                ],
              ),
            ),
            if (_error) Text('录音暂时无法播放', style: TextStyle(color: colors.error)),
          ],
        );
      },
    );
  }
}

Rect _annotationHitBounds(Rect line) =>
    Rect.fromLTRB(line.left - 1, line.top, line.right + 1, line.bottom + 3);

class _AnnotationPainter extends CustomPainter {
  const _AnnotationPainter(
    this.marks,
    this.active,
    this.activeLines,
    this.open,
  );
  final List<_Mark> marks;
  final _Anchor? active;
  final List<Rect> activeLines;
  final ValueChanged<_Mark> open;

  @override
  void paint(Canvas canvas, Size size) {
    const dash = 2.5;
    const period = 5.0;
    final underlines = Path();
    final visible = Offset.zero & size;
    for (final mark in marks) {
      for (final line in mark.lines) {
        final y = line.bottom + 1.5;
        if (y < 0 || y >= size.height) continue;
        final left = math.max(line.left, visible.left);
        final right = math.min(line.right, visible.right);
        // Align the dash spacing across overlapping comments on one line.
        for (var x = (left / period).floor() * period; x < right; x += period) {
          final from = math.max(x, left);
          final to = math.min(x + dash, right);
          if (to <= from) continue;
          underlines
            ..moveTo(from, y)
            ..lineTo(to, y);
        }
      }
    }
    canvas.drawPath(
      underlines,
      Paint()
        ..color = const Color(0xFFA7A8AB)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1,
    );
    if (!marks.any((mark) => mark.anchor == active)) {
      final selection = Paint()..color = const Color(0x303B82F6);
      for (final line in activeLines) {
        canvas.drawRect(line, selection);
      }
    }
  }

  @override
  bool hitTest(Offset position) => false;

  @override
  SemanticsBuilderCallback get semanticsBuilder => (size) {
    final viewport = Offset.zero & size;
    return [
      for (final mark in marks)
        for (final line in mark.lines)
          if (_annotationHitBounds(line).overlaps(viewport))
            CustomPainterSemantics(
              rect: _annotationHitBounds(line).intersect(viewport),
              properties: SemanticsProperties(
                label: '查看「${mark.anchor.quote}」的评论',
                textDirection: TextDirection.ltr,
                button: true,
                onTap: () => open(mark),
              ),
            ),
    ];
  };

  @override
  bool shouldRepaint(_AnnotationPainter old) =>
      old.marks != marks ||
      old.active != active ||
      old.activeLines != activeLines;
}
