import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_quill/flutter_quill.dart' as quill;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';

import '../features/capabilities/data/capability_cloud_sync.dart';
import '../models/note_attachment.dart';
import '../services/ai_service.dart' show AiException;
import '../services/database_service.dart';
import '../services/note_editor_ai.dart';
import '../services/note_editor_backend.dart';
import '../services/speech_recognition_service.dart';
import 'companion_annotation_sheet.dart' show guardPrivateAnnotationContent;
import 'note_editor_host.dart';
import 'note_editor_selection.dart';

part 'note_editor_annotation_card.dart';

typedef _Anchor = ({int start, int end, String quote});
typedef _Mark = ({_Anchor anchor, int number, List<Rect> lines});

class NoteEditorAnnotation extends StatefulWidget {
  const NoteEditorAnnotation({
    super.key,
    required this.editorKey,
    required this.controller,
    required this.scrollController,
    required this.session,
    required this.flush,
    required this.child,
  });

  final GlobalKey<quill.QuillEditorState> editorKey;
  final quill.QuillController controller;
  final ScrollController scrollController;
  final NoteEditorSession session;
  final Future<bool> Function() flush;
  final Widget child;

  @override
  State<NoteEditorAnnotation> createState() => NoteEditorAnnotationState();
}

class NoteEditorAnnotationState extends State<NoteEditorAnnotation>
    with WidgetsBindingObserver {
  final _db = DatabaseService();
  final _surface = GlobalKey();
  final _card = GlobalKey();
  final _input = TextEditingController();
  final _focus = FocusNode();
  final _drafts = <_Anchor, _Draft>{};
  final _agents = <int, NoteEditingAgent>{};
  final _pending = <int, String>{};
  final _snapshots = <int, String?>{};
  final _mic = Object();
  final _clock = Stopwatch();
  final _revision = CapabilityCloudSync.instance.emailSessionRevision;
  late final int _openedRevision;

  List<_Entry> _entries = const [];
  List<_Mark> _marks = const [];
  List<Rect> _activeLines = const [];
  _Anchor? _active;
  SpeechRecognitionService? _speech;
  File? _recording;
  Timer? _ticker;
  String? _error;
  bool _busy = false;
  bool _micBusy = false;
  bool _scheduled = false;
  bool _lastKeyboard = false;
  int _load = 0;

  _Draft? get _draft => _drafts[_active];
  bool get _keyboard => View.of(context).viewInsets.bottom > 0;
  bool get _current => mounted && _openedRevision == _revision.value;

  @override
  void initState() {
    super.initState();
    _openedRevision = _revision.value;
    widget.controller.addListener(_scheduleGeometry);
    widget.scrollController.addListener(_scheduleGeometry);
    _revision.addListener(_accountChanged);
    _input.addListener(_inputChanged);
    WidgetsBinding.instance.addObserver(this);
    unawaited(reload());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _scheduleGeometry();
  }

  @override
  void didUpdateWidget(NoteEditorAnnotation oldWidget) {
    super.didUpdateWidget(oldWidget);
    final changedController = oldWidget.controller != widget.controller;
    if (changedController) {
      oldWidget.controller.removeListener(_scheduleGeometry);
      widget.controller.addListener(_scheduleGeometry);
    }
    if (oldWidget.session != widget.session) {
      _focus.unfocus();
      _releaseDrafts();
      _entries = const [];
      _marks = const [];
      _activeLines = const [];
      _active = null;
      _busy = false;
      _micBusy = false;
      _error = null;
      unawaited(reload());
    } else if (changedController) {
      dismiss();
      unawaited(reload());
    }
    if (oldWidget.scrollController != widget.scrollController) {
      oldWidget.scrollController.removeListener(_scheduleGeometry);
      widget.scrollController.addListener(_scheduleGeometry);
    }
    _scheduleGeometry();
  }

  @override
  void didChangeMetrics() => _scheduleGeometry();

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final file = _recording;
    if (state != AppLifecycleState.paused || file == null || _micBusy) return;
    _stopClock();
    setState(() {
      _recording = null;
      _error = '录音已中断，可重新录制';
    });
    unawaited(_cancelRecordingAndDiscard([file]));
  }

  void _accountChanged() {
    if (_current) return;
    _focus.unfocus();
    _releaseDrafts();
    setState(() {
      _active = null;
      _entries = const [];
      _marks = const [];
      _activeLines = const [];
    });
  }

  void _releaseDrafts() {
    _stopClock();
    final files = [
      ?_recording,
      for (final draft in _drafts.values) ?draft.audio,
    ];
    _recording = null;
    _drafts.clear();
    for (final agent in _agents.values) {
      agent.dispose();
    }
    _agents.clear();
    _pending.clear();
    _snapshots.clear();
    unawaited(_cancelRecordingAndDiscard(files));
  }

  Future<void> _cancelRecordingAndDiscard(List<File> files) async {
    try {
      await _speech?.cancelSession(_mic);
    } finally {
      for (final file in files) {
        await _discard(file);
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.controller.removeListener(_scheduleGeometry);
    widget.scrollController.removeListener(_scheduleGeometry);
    _revision.removeListener(_accountChanged);
    _releaseDrafts();
    _input.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> reload() async {
    if (!_current) return;
    final noteId = widget.session.note.id;
    final token = ++_load;
    List<_Entry> entries;
    try {
      entries = noteId == null
          ? const []
          : (await _db.listComments(noteId)).map(_Entry.fromMap).toList();
    } catch (_) {
      return;
    }
    if (!_current || token != _load || noteId != widget.session.note.id) return;
    final active = _active;
    final previous = _entries
        .where((entry) => entry.anchor == active)
        .firstOrNull;
    final current = previous == null
        ? null
        : entries.where((entry) => entry.id == previous.id).firstOrNull;
    final ids = entries.map((entry) => entry.id).toSet();
    for (final id in _agents.keys.where((id) => !ids.contains(id)).toList()) {
      _agents.remove(id)?.dispose();
    }
    setState(() {
      _entries = entries;
      _pending.removeWhere((id, _) => !ids.contains(id));
      _snapshots.removeWhere((id, _) => !ids.contains(id));
      if (previous != null && (current == null || current.detached)) {
        _focus.unfocus();
        _active = null;
        _activeLines = const [];
        _error = null;
      } else if (current != null && current.anchor != active) {
        final draft = _drafts.remove(active);
        if (draft != null) _drafts[current.anchor] = draft;
        _active = current.anchor;
        _activeLines = const [];
      }
    });
    _scheduleGeometry();
  }

  String get _documentText => noteSelectionText(
    widget.controller.document.toDelta().toJson().cast<NoteOp>(),
  );

  void openSelection(TextSelection selection) {
    if (!_current || !selection.isValid || selection.isCollapsed) return;
    final text = _documentText;
    if (selection.start < 0 || selection.end > text.length) return;
    final quote = text.substring(selection.start, selection.end);
    if (quote.trim().isEmpty || quote.contains('\uFFFC')) return;
    _open((
      start: selection.start,
      end: selection.end,
      quote: quote,
    ), edit: true);
  }

  /// Handled by the editor's own short-tap path so selection gestures keep
  /// using the same hit targets and recognition as the surrounding text.
  bool openMarkedTextAt(Offset globalPosition) {
    if (!_current || _marks.isEmpty) return false;
    final surface = _surface.currentContext?.findRenderObject();
    if (surface is! RenderBox || !surface.hasSize || !surface.attached) {
      return false;
    }
    final tap = surface.globalToLocal(globalPosition);
    if (!(Offset.zero & surface.size).contains(tap)) return false;
    final candidates = _marks.where(
      (mark) =>
          mark.lines.any((line) => _annotationHitBounds(line).contains(tap)),
    );
    if (candidates.isEmpty) return false;
    final text = _documentText;
    final marks = candidates.where((mark) {
      final anchor = mark.anchor;
      return anchor.end <= text.length &&
          text.substring(anchor.start, anchor.end) == anchor.quote;
    }).toList();
    if (marks.isEmpty) return false;
    if (_recording != null || _micBusy || _busy) return true;
    final line = marks.first.lines.firstWhere(
      (line) => _annotationHitBounds(line).contains(tap),
    );
    final overlay = Navigator.of(context).overlay?.context.findRenderObject();
    final origin = surface.localToGlobal(line.topLeft, ancestor: overlay);
    unawaited(_openMarks(origin & line.size, marks));
    return true;
  }

  void _open(_Anchor anchor, {required bool edit}) {
    if (!_current || _recording != null || _micBusy || _busy) return;
    if (_active == anchor && !edit) return;
    final editor = widget.editorKey.currentState;
    editor?.editableTextKey.currentState?.hideToolbar();
    editor?.widget.focusNode.unfocus();
    final controller = widget.controller;
    if (!controller.selection.isCollapsed) {
      final skipKeyboard = controller.skipRequestKeyboard;
      controller.skipRequestKeyboard = true;
      try {
        controller.updateSelection(
          TextSelection.collapsed(offset: controller.selection.extentOffset),
          quill.ChangeSource.local,
        );
      } finally {
        controller.skipRequestKeyboard = skipKeyboard;
      }
    }
    final draft = _drafts.putIfAbsent(anchor, () {
      final lastText = _entries
          .where(
            (entry) => entry.anchor == anchor && entry.message.audio == null,
          )
          .lastOrNull;
      return _Draft(askPi: lastText?.message.askPi ?? false);
    });
    setState(() {
      _active = anchor;
      _activeLines = const [];
      _error = null;
      _input.value = TextEditingValue(
        text: draft.text,
        selection: TextSelection.collapsed(offset: draft.text.length),
      );
    });
    _scheduleGeometry();
    if (edit) {
      _focus.requestFocus();
    } else {
      _focus.unfocus();
    }
  }

  bool dismiss({bool closeCard = false}) {
    if (_active == null) return false;
    if (_recording != null || _micBusy || _busy) return true;
    final shouldClose =
        closeCard || !_keyboard || !(_draft?.hasContent ?? false);
    _focus.unfocus();
    if (shouldClose) {
      setState(() {
        _active = null;
        _activeLines = const [];
        _error = null;
      });
    }
    return true;
  }

  void _inputChanged() {
    final draft = _draft;
    if (draft == null || draft.text == _input.text) return;
    setState(() => draft.text = _input.text);
  }

  void _setAskPi(bool? value) {
    if (_draft case final draft?) {
      setState(() => draft.askPi = value ?? false);
    }
  }

  void _scheduleGeometry() {
    if (_scheduled || !mounted) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (_current) _updateGeometry();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _updateGeometry() {
    final surface = _surface.currentContext?.findRenderObject();
    final editor = widget
        .editorKey
        .currentState
        ?.editableTextKey
        .currentState
        ?.renderEditor;
    if (surface is! RenderBox ||
        !surface.hasSize ||
        editor == null ||
        !editor.attached ||
        !editor.hasSize) {
      return;
    }
    final keyboard = _keyboard;
    if (_lastKeyboard && !keyboard && !(_draft?.hasContent ?? false)) {
      _focus.unfocus();
    }
    _lastKeyboard = keyboard;
    final text = _documentText;
    final anchors = <_Anchor>{
      for (final entry in _entries)
        if (!entry.detached) entry.anchor,
    };
    final visible = Offset.zero & surface.size;
    final marks = <_Mark>[];
    List<Rect> activeLines = const [];
    var number = 0;
    for (final anchor in {...anchors, ?_active}) {
      final stored = anchors.contains(anchor);
      if (stored) number++;
      if (anchor.start < 0 ||
          anchor.end > text.length ||
          anchor.end <= anchor.start ||
          text.substring(anchor.start, anchor.end) != anchor.quote) {
        continue;
      }
      final lines = _measure(editor, surface, anchor);
      if (anchor == _active) activeLines = lines;
      if (stored && lines.any((rect) => rect.inflate(24).overlaps(visible))) {
        marks.add((anchor: anchor, number: number, lines: lines));
      }
    }
    setState(() {
      _marks = marks;
      _activeLines = activeLines;
    });
    if (_focus.hasFocus && keyboard && activeLines.isNotEmpty) {
      final rect = activeLines.last;
      final card = _card.currentContext?.findRenderObject();
      final hasThread = _entries.any((entry) => entry.anchor == _active);
      final comfortableHeight = math.min(
        surface.size.height * .65,
        hasThread ? 220.0 : 146.0,
      );
      final cardHeight = math.max(
        comfortableHeight,
        card is RenderBox && card.hasSize ? card.size.height : 0.0,
      );
      final amount = math.min(
        rect.bottom +
            cardHeight +
            _AnnotationLayout.gap +
            _AnnotationLayout.margin -
            surface.size.height,
        rect.top - _AnnotationLayout.margin,
      );
      if (amount > 1) _scrollBy(amount);
    }
  }

  List<Rect> _measure(
    quill.RenderEditor editor,
    RenderBox surface,
    _Anchor anchor,
  ) {
    final result = <Rect>[];
    var offset = anchor.start;
    Offset local(Offset point) =>
        surface.globalToLocal(editor.localToGlobal(point));
    while (offset < anchor.end) {
      if (anchor.quote.codeUnitAt(offset - anchor.start) == 10) {
        offset++;
        continue;
      }
      try {
        final line = editor.getLineAtOffset(TextPosition(offset: offset));
        final end = math.min(anchor.end, line.end);
        if (end <= offset) {
          offset++;
          continue;
        }
        final points = editor.getEndpointsForSelection(
          TextSelection(baseOffset: offset, extentOffset: end),
        );
        final first = local(points.first.point);
        var last = local(points.last.point);
        if ((first.dy - last.dy).abs() > 2) {
          last = local(
            editor
                .getLocalRectForCaret(
                  TextPosition(offset: end, affinity: TextAffinity.upstream),
                )
                .bottomLeft,
          );
        }
        final top = local(
          editor.getLocalRectForCaret(TextPosition(offset: offset)).topLeft,
        ).dy;
        result.add(
          Rect.fromLTRB(
            math.min(first.dx, last.dx),
            top,
            math.max(first.dx, last.dx),
            math.max(top + 1, first.dy),
          ),
        );
        offset = end;
      } on StateError {
        break;
      } on RangeError {
        break;
      }
    }
    return result;
  }

  void _scrollBy(double delta) {
    final scroll = widget.scrollController;
    if (!scroll.hasClients || !scroll.position.hasContentDimensions) return;
    final position = scroll.position;
    final next = (position.pixels + delta).clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    if (next != position.pixels) scroll.jumpTo(next);
  }

  Future<void> _send() async {
    final anchor = _active;
    final draft = _draft;
    if (!_current ||
        anchor == null ||
        draft == null ||
        !draft.hasContent ||
        _busy ||
        _recording != null ||
        _micBusy) {
      return;
    }
    final text = draft.text.trim();
    final audio = draft.audio;
    final askPi = draft.askPi && audio == null;
    final duration = draft.seconds;
    final session = widget.session;
    bool sameSession() => _current && identical(widget.session, session);
    setState(() {
      _busy = true;
      _error = null;
    });
    NoteAttachment? staged;
    var committed = false;
    try {
      if (!await widget.flush()) throw StateError('笔记尚未保存，请重试');
      if (!sameSession()) return;
      // Saving can delete or move a thread even if duplicate text remains at
      // its previous offset. Refresh its identity before sending a reply.
      await reload();
      if (!sameSession() || _active != anchor) return;
      final noteId = session.note.id;
      if (noteId == null) throw StateError('请先保存笔记');
      if (audio != null) {
        staged = await stageEditorFile(
          audio,
          name: '录音.m4a',
          kind: 'audio',
          mimeType: 'audio/mp4',
        );
      }
      if (!sameSession() || _active != anchor) return;
      final message = _Message(
        text: text,
        askPi: askPi,
        audio: staged?.relativePath,
        seconds: duration,
      );
      final thread = _entries
          .where((entry) => entry.anchor == anchor)
          .firstOrNull;
      final createdAt = DateTime.now().toIso8601String();
      final id = await _db.addComment(
        noteId,
        baseRevision: session.baseRevision,
        start: anchor.start,
        end: anchor.end,
        quote: anchor.quote,
        body: message.encode(),
        audio: staged,
        createdAt: createdAt,
      );
      committed = true;
      if (!sameSession()) return;
      setState(() {
        draft.text = '';
        draft.audio = null;
        draft.seconds = 0;
        _input.clear();
        if (askPi) _pending[id] = createdAt;
      });
      _focus.unfocus();
      if (audio != null) unawaited(_discard(audio));
      await reload();
      if (askPi && sameSession() && _pending[id] == createdAt) {
        unawaited(
          _askPi(noteId, id, anchor, message, thread?.id ?? id, createdAt),
        );
      }
    } catch (error) {
      if (sameSession()) {
        setState(
          () => _error = error is StateError ? error.message : '评论未发送，请重试',
        );
      }
    } finally {
      if (!committed && staged != null) {
        try {
          await discardStagedEditorFile(staged);
        } on FileSystemException {
          // Retain the user's original draft and recording for retry.
        }
      }
      if (sameSession()) setState(() => _busy = false);
    }
  }

  Future<void> _askPi(
    int noteId,
    int id,
    _Anchor anchor,
    _Message message,
    int threadId,
    String expectedUpdatedAt, {
    bool retry = false,
  }) async {
    final agent = _agents.putIfAbsent(threadId, NoteEditingAgent.new);
    if (retry && _snapshots.containsKey(id)) agent.branchFrom(_snapshots[id]);
    _snapshots[id] = agent.snapshotId;
    _Message reply;
    try {
      final response = await agent.send(
        question: message.text,
        quote: anchor.quote,
        isCurrent: () =>
            _current &&
            widget.session.note.id == noteId &&
            _pending[id] == expectedUpdatedAt,
      );
      reply = message.reply(
        response.answer.isEmpty ? response.replacement : response.answer,
      );
    } catch (error) {
      reply = message.reply(
        null,
        error: error is AiException ? error.message : 'π 暂时没有回复，请重试',
      );
    }
    if (!_current ||
        widget.session.note.id != noteId ||
        _pending[id] != expectedUpdatedAt) {
      return;
    }
    try {
      await _db.updateComment(
        noteId,
        id,
        reply.encode(),
        expectedUpdatedAt: expectedUpdatedAt,
      );
    } catch (_) {
      if (_current) setState(() => _error = '回复保存失败，请重试');
    } finally {
      if (_current) {
        if (_pending[id] == expectedUpdatedAt) {
          setState(() => _pending.remove(id));
        }
        await reload();
      }
    }
  }

  void _retry(_Entry entry, int threadId) {
    final id = widget.session.note.id;
    if (!_current || id == null || _pending.isNotEmpty) return;
    setState(() {
      _pending[entry.id] = entry.updatedAt;
      _error = null;
    });
    unawaited(
      _askPi(
        id,
        entry.id,
        entry.anchor,
        entry.message,
        threadId,
        entry.updatedAt,
        retry: true,
      ),
    );
  }

  Future<void> _toggleRecording() async {
    final draft = _draft;
    if (!_current || draft == null || _busy || _micBusy) return;
    final speech = _speech ??= SpeechRecognitionService.instance;
    setState(() {
      _micBusy = true;
      _error = null;
    });
    var file = _recording;
    try {
      if (file != null) {
        _stopClock();
        final path = await speech.stopAudioFileRecording(_mic);
        speech.releaseSession(_mic);
        if (path != file.path || await file.length() == 0) {
          throw StateError('录音未保存，请重试');
        }
        if (!_current) {
          await _discard(file);
          return;
        }
        final previous = draft.audio;
        setState(() {
          _recording = null;
          draft.audio = file;
          draft.seconds = _clock.elapsed.inSeconds;
          draft.askPi = false;
        });
        if (previous != null) unawaited(_discard(previous));
        return;
      }
      if (!speech.acquireSession(_mic)) throw StateError('麦克风正在使用');
      await speech.initialize(owner: _mic);
      if (!_current) return;
      final parent = await getTemporaryDirectory();
      final directory = await parent.createTemp('pi-note-comment-');
      file = File(p.join(directory.path, 'recording.m4a'));
      if (!_current) {
        await _discard(file);
        return;
      }
      await speech.startAudioFileRecording(owner: _mic, path: file.path);
      if (!_current ||
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.paused) {
        await speech.cancelSession(_mic);
        await _discard(file);
        return;
      }
      setState(() => _recording = file);
      _clock
        ..reset()
        ..start();
      _ticker = Timer.periodic(const Duration(milliseconds: 250), (_) {
        if (_current && _recording != null) setState(() {});
      });
    } catch (error) {
      _stopClock();
      await speech.cancelSession(_mic);
      if (file != null) await _discard(file);
      if (_current) {
        setState(() {
          _recording = null;
          _error = error is StateError
              ? error.message
              : speech.messageForException(error);
        });
      }
    } finally {
      if (mounted) setState(() => _micBusy = false);
    }
  }

  void _stopClock() {
    _clock.stop();
    _ticker?.cancel();
    _ticker = null;
  }

  static Future<void> _discard(File file) async {
    try {
      if (await file.exists()) await file.delete();
      if (await file.parent.exists() && await file.parent.list().isEmpty) {
        await file.parent.delete();
      }
    } on FileSystemException {
      // The system can reclaim temporary recording storage.
    }
  }

  void _removeRecording() {
    final draft = _draft;
    final file = draft?.audio;
    if (draft == null || file == null || _busy) return;
    setState(() {
      draft.audio = null;
      draft.seconds = 0;
    });
    unawaited(_discard(file));
  }

  Future<void> _openMarks(Rect anchor, List<_Mark> marks) async {
    if (!_current) return;
    if (marks.length == 1) {
      _open(marks.single.anchor, edit: false);
      return;
    }
    final choice = await showNoteEditorPopoverAt<_Anchor>(
      context: context,
      anchor: anchor,
      builder: (menuContext) => guardPrivateAnnotationContent(
        _openedRevision,
        NoteEditorMenuPanel(
          children: [
            for (final mark in marks)
              NoteEditorMenuItem(
                label: '注释 ${mark.number} · ${_menuQuote(mark.anchor.quote)}',
                icon: PhosphorIconsRegular.chatCircle,
                onTap: () => closeNoteEditorPopover(menuContext, mark.anchor),
              ),
          ],
        ),
      ),
    );
    if (_current && choice != null) _open(choice, edit: false);
  }

  String _menuQuote(String quote) {
    final compact = quote.replaceAll(RegExp(r'\s+'), ' ').trim();
    final preview = compact.runes.take(41).toList();
    if (preview.length <= 40) return compact;
    return '${String.fromCharCodes(preview.take(40))}…';
  }

  @override
  Widget build(
    BuildContext context,
  ) => NotificationListener<SizeChangedLayoutNotification>(
    onNotification: (_) {
      _scheduleGeometry();
      return false;
    },
    child: LayoutBuilder(
      builder: (context, constraints) {
        final anchor = _activeLines.lastOrNull;
        final active = _active;
        final layout = anchor == null
            ? null
            : _AnnotationLayout(
                anchor: anchor,
                firstLineTop: _activeLines.first.top,
              );
        return Stack(
          key: _surface,
          fit: StackFit.expand,
          clipBehavior: Clip.hardEdge,
          children: [
            CustomPaint(
              painter: _AnnotationPainter(
                _marks,
                active,
                _activeLines,
                (mark) => _open(mark.anchor, edit: false),
              ),
            ),
            SizeChangedLayoutNotifier(child: widget.child),
            if (active != null && anchor != null)
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                excludeFromSemantics: true,
                onTapUp: (details) {
                  if (!openMarkedTextAt(details.globalPosition)) {
                    dismiss(closeCard: true);
                  }
                },
                onVerticalDragUpdate: (event) => _scrollBy(-event.delta.dy),
              ),
            if (active != null && layout != null && constraints.maxHeight > 0)
              CustomMultiChildLayout(
                delegate: layout,
                children: [
                  LayoutId(
                    id: _AnnotationPart.card,
                    child: SizeChangedLayoutNotifier(
                      child: _AnnotationCard(
                        key: _card,
                        state: this,
                        anchor: active,
                      ),
                    ),
                  ),
                  LayoutId(
                    id: _AnnotationPart.pointer,
                    child: IgnorePointer(
                      child: CustomPaint(
                        painter: _AnnotationPointer(
                          pointsDown: layout._band(constraints.maxHeight).above,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
          ],
        );
      },
    ),
  );
}

enum _AnnotationPart { card, pointer }

class _AnnotationLayout extends MultiChildLayoutDelegate {
  _AnnotationLayout({required this.anchor, required this.firstLineTop});

  static const margin = 10.0;
  static const gap = 9.0;
  static const _pointerSize = Size(14, 7);

  final Rect anchor;
  final double firstLineTop;

  ({double top, double height, bool above, bool anchored}) _band(
    double height,
  ) {
    final bottom = math.max(margin, height - margin);
    final belowTop = (anchor.bottom + gap).clamp(margin, bottom).toDouble();
    final aboveBottom = (firstLineTop - gap).clamp(margin, bottom).toDouble();
    final below = bottom - belowTop;
    final above = aboveBottom - margin;
    final usable = bottom - margin;
    // Prefer the space below the quote, and use its other side when it
    // provides a more readable card without covering the selected lines.
    if (math.max(below, above) < math.min(80.0, usable)) {
      return (top: margin, height: usable, above: false, anchored: false);
    }
    if (below >= math.min(160.0, usable) || below >= above) {
      return (top: belowTop, height: below, above: false, anchored: true);
    }
    return (top: margin, height: above, above: true, anchored: true);
  }

  @override
  void performLayout(Size size) {
    final band = _band(size.height);
    final width = math.min(400.0, math.max(0.0, size.width - 2 * margin));
    final card = layoutChild(
      _AnnotationPart.card,
      BoxConstraints.tightFor(
        width: width,
      ).copyWith(maxHeight: math.min(440.0, band.height)),
    );
    final left = (anchor.center.dx - card.width / 2)
        .clamp(margin, math.max(margin, size.width - card.width - margin))
        .toDouble();
    final top = band.above ? band.top + band.height - card.height : band.top;
    positionChild(_AnnotationPart.card, Offset(left, top));

    final pointerAnchor = band.above ? firstLineTop : anchor.bottom;
    final drawPointer =
        band.anchored &&
        card.width >= 48 &&
        card.height > 0 &&
        pointerAnchor >= 0 &&
        pointerAnchor <= size.height;
    layoutChild(
      _AnnotationPart.pointer,
      BoxConstraints.tight(drawPointer ? _pointerSize : Size.zero),
    );
    final center = anchor.center.dx
        .clamp(left + 24, math.max(left + 24, left + card.width - 24))
        .toDouble();
    final pointerTop = band.above
        ? top + card.height - 1
        : top - _pointerSize.height + 1;
    positionChild(
      _AnnotationPart.pointer,
      Offset(center - _pointerSize.width / 2, pointerTop),
    );
  }

  @override
  bool shouldRelayout(_AnnotationLayout oldDelegate) =>
      oldDelegate.anchor != anchor || oldDelegate.firstLineTop != firstLineTop;
}

class _AnnotationPointer extends CustomPainter {
  const _AnnotationPointer({required this.pointsDown});

  final bool pointsDown;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final baseY = pointsDown ? 0.0 : size.height;
    final tipY = pointsDown ? size.height : 0.0;
    final outline = Path()
      ..moveTo(0, baseY)
      ..lineTo(size.width / 2, tipY)
      ..lineTo(size.width, baseY);
    canvas.drawPath(outline, Paint()..color = Colors.white);
    canvas.drawPath(
      outline,
      Paint()
        ..color = noteEditorDivider
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1,
    );
  }

  @override
  bool shouldRepaint(_AnnotationPointer oldDelegate) =>
      oldDelegate.pointsDown != pointsDown;
}
