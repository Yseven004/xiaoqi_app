import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../features/capabilities/presentation/official_tool_scope.dart';
import '../features/capabilities/presentation/skill_presentation.dart';
import '../services/database_service.dart';
import 'app_toast.dart';

enum NoteWritePhase { idle, writing, saved }

/// Local presentation only. A receipt belongs to the account, conversation
/// and operation that started it, even if a later request finishes first.
class NoteWriteFeedback extends ChangeNotifier {
  final _writes = <Object, String>{};
  int? _generation;
  String? _savedIn;
  Timer? _timer;
  ({String conversation, int? task, NoteExcerptReceipt receipt})? _undo;
  NoteExcerptReceipt? _undoing;

  NoteWritePhase phase(String? conversation) {
    if (conversation == null) return NoteWritePhase.idle;
    if (_writes.containsValue(conversation)) return NoteWritePhase.writing;
    return conversation == _savedIn
        ? NoteWritePhase.saved
        : NoteWritePhase.idle;
  }

  void beginAgent(int generation, String conversation) {
    if (_generation == generation) return;
    _writes.remove(_generation);
    _generation = generation;
    _begin(generation, conversation);
  }

  void finishAgent(int generation, {bool saved = false}) {
    if (_generation != generation) return;
    _generation = null;
    _finish(generation, saved);
  }

  void finishAgentExcerpt(int generation, Map<String, dynamic> result) {
    finishAgent(
      generation,
      saved:
          result['ok'] == true &&
          result['status'] == 'completed' &&
          result['replayed'] != true &&
          result['alreadyCaptured'] != true,
    );
  }

  void cancelAgent() {
    if (_generation case final generation?) finishAgent(generation);
  }

  Object beginExcerpt(String conversation) {
    final key = Object();
    _begin(key, conversation);
    return key;
  }

  void finishExcerpt(Object key, {NoteExcerptReceipt? receipt, int? task}) {
    final conversation = _writes[key];
    if (conversation == null) return;
    if (receipt != null && !receipt.replayed) {
      _undo = (conversation: conversation, task: task, receipt: receipt);
    }
    _finish(key, receipt != null && !receipt.replayed);
  }

  void _begin(Object key, String conversation) {
    _writes[key] = conversation;
    _clearCheck();
    notifyListeners();
  }

  void _clearCheck() {
    _timer?.cancel();
    _timer = null;
    _savedIn = null;
  }

  void _finish(Object key, bool saved) {
    final conversation = _writes.remove(key);
    if (conversation == null) return;
    if (saved && !_writes.containsValue(conversation)) {
      _clearCheck();
      _savedIn = conversation;
      _timer = Timer(const Duration(seconds: 1), () {
        _savedIn = null;
        notifyListeners();
      });
    }
    notifyListeners();
  }

  void reset() {
    _clear();
    notifyListeners();
  }

  void _consumeUndo() {
    _undo = null;
    _clearCheck();
    notifyListeners();
  }

  void _clear() {
    _clearCheck();
    _writes.clear();
    _generation = null;
    _undo = null;
  }

  @override
  void dispose() {
    _clear();
    super.dispose();
  }
}

class NoteFeedbackScope extends InheritedNotifier<NoteWriteFeedback> {
  const NoteFeedbackScope({
    required this.conversation,
    required super.notifier,
    required super.child,
    super.key,
  });

  final String? conversation;

  static NoteWriteFeedback? read(BuildContext context) =>
      context.getInheritedWidgetOfExactType<NoteFeedbackScope>()?.notifier;

  @override
  bool updateShouldNotify(NoteFeedbackScope oldWidget) =>
      conversation != oldWidget.conversation ||
      super.updateShouldNotify(oldWidget);
}

class NoteExcerptUndoButton extends StatelessWidget {
  const NoteExcerptUndoButton({
    required this.task,
    required this.onUndone,
    super.key,
  });
  final int? task;
  final VoidCallback onUndone;

  @override
  Widget build(BuildContext context) {
    final scope = context
        .dependOnInheritedWidgetOfExactType<NoteFeedbackScope>();
    final feedback = scope?.notifier;
    final undo = feedback?._undo;
    if (feedback == null ||
        undo == null ||
        undo.task != task ||
        undo.conversation != scope?.conversation ||
        !OfficialToolScope.allows(context, noteEditorId)) {
      return const SizedBox.shrink();
    }
    return IconButton(
      tooltip: '撤销上次摘录',
      icon: const Icon(Icons.undo_rounded, size: 21),
      onPressed: () async {
        bool allowed() =>
            context.mounted &&
            feedback._undo == undo &&
            OfficialToolScope.canUse(context, noteEditorId);
        if (!allowed() || identical(feedback._undoing, undo.receipt)) return;
        feedback._undoing = undo.receipt;
        var ok = false;
        try {
          ok = await DatabaseService().undoExcerpt(
            undo.receipt,
            allowed: allowed,
            taskId: task,
          );
        } catch (_) {
          // An intervening edit must not be overwritten.
        } finally {
          if (identical(feedback._undoing, undo.receipt)) {
            feedback._undoing = null;
          }
        }
        if (!context.mounted || !allowed()) return;
        feedback._consumeUndo();
        if (ok) {
          onUndone();
        } else {
          AppToast.show(context, '笔记已更改，未撤销');
        }
      },
    );
  }
}

class NotebookStatusIcon extends StatelessWidget {
  const NotebookStatusIcon({required this.size, super.key});
  final double size;

  @override
  Widget build(BuildContext context) {
    final scope = context
        .dependOnInheritedWidgetOfExactType<NoteFeedbackScope>();
    final phase =
        scope?.notifier?.phase(scope.conversation) ?? NoteWritePhase.idle;
    final book = CapabilityArtwork(
      catalogId: 'notes',
      kind: 'plugin',
      size: size,
    );
    final saved = phase == NoteWritePhase.saved;
    return Semantics(
      liveRegion: phase != NoteWritePhase.idle,
      label: switch (phase) {
        NoteWritePhase.idle => null,
        NoteWritePhase.writing => '正在记笔记',
        NoteWritePhase.saved => '已记入笔记',
      },
      child: SizedBox.square(
        dimension: size,
        child: Stack(
          clipBehavior: Clip.none,
          fit: StackFit.expand,
          children: [
            // Keep the asset mounted so the animation never starts with an
            // empty ring while the notebook image loads again.
            Offstage(offstage: saved, child: book),
            if (phase == NoteWritePhase.writing) const _WritingHalo(),
            if (saved)
              Icon(
                Icons.check_rounded,
                size: size,
                color: const Color(0xFF268154),
              ),
          ],
        ),
      ),
    );
  }
}

class _WritingHalo extends StatefulWidget {
  const _WritingHalo();

  @override
  State<_WritingHalo> createState() => _WritingHaloState();
}

class _WritingHaloState extends State<_WritingHalo>
    with SingleTickerProviderStateMixin {
  late final _rotation = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1420),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _rotation.stop();
    } else if (!_rotation.isAnimating) {
      _rotation.repeat();
    }
  }

  @override
  void dispose() {
    _rotation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      RepaintBoundary(child: CustomPaint(painter: _HaloPainter(_rotation)));
}

class _HaloPainter extends CustomPainter {
  _HaloPainter(this.rotation) : super(repaint: rotation);
  final Animation<double> rotation;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final radius = size.shortestSide * .64;
    final ring = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..shader = SweepGradient(
        transform: GradientRotation(rotation.value * 2 * math.pi),
        colors: const [
          Color(0x35F5AB31),
          Color(0x35F5AB31),
          Color(0xFFFFC443),
          Color(0xFFFF9C1A),
          Color(0x35F5AB31),
        ],
        stops: const [0, .25, .74, .93, 1],
      ).createShader(Offset.zero & size);
    canvas.drawCircle(
      center,
      radius,
      ring
        ..strokeWidth = 3
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2.5),
    );
    canvas.drawCircle(
      center,
      radius,
      ring
        ..maskFilter = null
        ..strokeWidth = 1.6,
    );
  }

  @override
  bool shouldRepaint(_HaloPainter oldDelegate) =>
      rotation != oldDelegate.rotation;
}
