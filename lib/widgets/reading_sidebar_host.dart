import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import 'reading_space_sidebar.dart';

/// The composer must not lose its selection on a tentative sidebar drag.
/// TapRegion reports down even when a recognizer later wins a drag.
void dismissComposerOnOutsideTap(PointerDownEvent down, FocusNode focus) {
  void track(PointerEvent event) {
    final moved = (event.position - down.position).distance > kTouchSlop;
    if (moved || event is PointerCancelEvent || event is PointerUpEvent) {
      GestureBinding.instance.pointerRouter.removeRoute(down.pointer, track);
      if (!moved && event is PointerUpEvent && focus.hasFocus) {
        focus.unfocus();
      }
    }
  }

  GestureBinding.instance.pointerRouter.addRoute(down.pointer, track);
}

/// Keeps the existing canvas mounted while revealing a second, slower plane.
class ReadingSidebarHost extends StatefulWidget {
  const ReadingSidebarHost({
    super.key,
    required this.child,
    required this.dragEnabled,
    required this.onOpen,
    required this.sidebarBuilder,
  });

  final Widget child;
  final bool dragEnabled;
  final VoidCallback onOpen;
  final ReadingSpaceSidebar Function(Key key, VoidCallback onDismiss)
  sidebarBuilder;

  @override
  ReadingSidebarHostState createState() => ReadingSidebarHostState();
}

class ReadingSidebarHostState extends State<ReadingSidebarHost>
    with SingleTickerProviderStateMixin {
  final _sidebar = GlobalKey<ReadingSpaceSidebarState>();
  late final _progress = AnimationController(vsync: this);
  bool _visible = false;
  bool _committed = false;
  bool _navigating = false;
  bool _dragging = false;
  bool _innerDrag = false;
  double _distance = 0;

  bool get active => _visible;

  @override
  void dispose() {
    _progress.dispose();
    super.dispose();
  }

  void open() => _settle(true);

  void close({VoidCallback? afterClose, bool immediate = false}) =>
      _settle(false, afterClose: afterClose, immediate: immediate);

  Future<void> _settle(
    bool opening, {
    VoidCallback? afterClose,
    bool immediate = false,
  }) async {
    if (_navigating || (!opening && !_visible)) return;
    _dragging = false;
    if (afterClose != null) setState(() => _navigating = true);
    if (opening && !_committed) {
      setState(() {
        _visible = true;
        _committed = true;
      });
      widget.onOpen();
    }
    final target = opening ? 1.0 : 0.0;
    final remaining = (target - _progress.value).abs();
    if (immediate ||
        MediaQuery.disableAnimationsOf(context) ||
        remaining == 0) {
      _progress.value = target;
    } else {
      try {
        await _progress
            .animateTo(
              target,
              duration: Duration(
                milliseconds: ((opening ? 420 : 320) * remaining).round(),
              ),
              curve: opening
                  ? const Cubic(.22, .07, .22, 1)
                  : const Cubic(.32, .035, .25, 1),
            )
            .orCancel;
      } on TickerCanceled {
        // The next drag takes over from exactly the current frame.
        return;
      }
    }
    if (!mounted || opening) return;
    setState(() {
      _committed = false;
      _visible = false;
      _navigating = false;
    });
    afterClose?.call();
  }

  void _start(DragStartDetails details, double availableWidth) {
    final insets = MediaQuery.systemGestureInsetsOf(context);
    final x = details.localPosition.dx;
    if (x < insets.left ||
        x > availableWidth - insets.right ||
        _navigating ||
        (!_visible && !widget.dragEnabled)) {
      return;
    }
    _dragging = true;
    _distance = 0;
    _innerDrag = _sidebar.currentState?.hasInnerPage ?? false;
    if (!_innerDrag) _progress.stop();
  }

  void _update(DragUpdateDetails details, double width) {
    if (!_dragging) return;
    final dx = details.primaryDelta!;
    _distance += dx;
    if (_innerDrag) return;
    if (!_visible) {
      if (_distance <= 0) return;
      setState(() => _visible = true);
    }
    _progress.value += dx / width;
  }

  void _end(DragEndDetails details) {
    if (!_dragging) return;
    _dragging = false;
    final speed = details.primaryVelocity ?? 0;
    final fling = speed.abs() >= 500;
    if (_innerDrag) {
      if (fling ? speed < 0 : _distance < -56) {
        _sidebar.currentState?.exitInnerPage();
      }
      return;
    }
    if (!_visible) return;
    _settle(fling ? speed > 0 : _progress.value >= .5);
  }

  void _cancel() {
    if (!_dragging) return;
    _dragging = false;
    if (!_innerDrag) _settle(_committed);
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: _buildLayers);

  Widget _buildLayers(BuildContext context, BoxConstraints constraints) {
    final width = math.min(constraints.maxWidth * .82, 390.0);
    final enabled = _visible || widget.dragEnabled;
    final reduced = MediaQuery.disableAnimationsOf(context);
    return Listener(
      // An accepted drag can receive an end callback on a platform cancel.
      onPointerCancel: (_) => _cancel(),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        dragStartBehavior: DragStartBehavior.down,
        onHorizontalDragStart: enabled
            ? (details) => _start(details, constraints.maxWidth)
            : null,
        onHorizontalDragUpdate: enabled
            ? (details) => _update(details, width)
            : null,
        onHorizontalDragEnd: enabled ? _end : null,
        onHorizontalDragCancel: enabled ? _cancel : null,
        child: ColoredBox(
          color: ReadingSpaceSidebar.background,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (_visible)
                Positioned(
                  top: 0,
                  left: 0,
                  bottom: 0,
                  width: width,
                  child: _buildMenu(width, reduced),
                ),
              _buildCanvas(width, reduced),
              if (_visible)
                AnimatedBuilder(
                  animation: _progress,
                  // Keep the accessibility target inside the visible strip.
                  builder: (context, child) => Positioned.fill(
                    left: width * _progress.value,
                    child: child!,
                  ),
                  child: Semantics(
                    label: '关闭侧边栏',
                    button: true,
                    child: GestureDetector(
                      onTap: close,
                      behavior: HitTestBehavior.opaque,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildMenu(double width, bool reduced) {
    return AnimatedBuilder(
      animation: _progress,
      child: IgnorePointer(
        ignoring: !_committed || _navigating,
        child: RepaintBoundary(child: widget.sidebarBuilder(_sidebar, close)),
      ),
      builder: (context, sidebar) {
        final behind = reduced ? 0.0 : 1 - _progress.value;
        return Transform.translate(
          offset: Offset(-width * .10 * behind, 0),
          child: Transform.scale(scale: 1 - .056 * behind, child: sidebar),
        );
      },
    );
  }

  Widget _buildCanvas(double width, bool reduced) {
    const paper = Color(0xFFFEFEFE);
    return AnimatedBuilder(
      // Both siblings are conditional. Preserve the canvas when they appear.
      key: const ValueKey('reading-sidebar-canvas'),
      animation: _progress,
      child: IgnorePointer(
        ignoring: _visible,
        child: ExcludeFocus(
          excluding: _committed,
          child: ExcludeSemantics(
            excluding: _visible,
            child: RepaintBoundary(child: widget.child),
          ),
        ),
      ),
      builder: (context, canvas) {
        final p = _progress.value;
        // Lift peaks midway. Both resting surfaces stay pixel-aligned.
        final lift = reduced || p == 1 ? 0.0 : math.sin(math.pi * p);
        final scale = 1 - .009 * lift;
        final radius = BorderRadius.horizontal(
          left: Radius.circular(27.0 * (1 - math.pow(1 - p, 2.4))),
        );
        return Transform(
          alignment: Alignment.centerLeft,
          transform: Matrix4.identity()
            ..translateByDouble(width * p, 0, 0, 1)
            ..scaleByDouble(scale, scale, 1, 1)
            ..setEntry(3, 0, lift * .000012),
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: radius,
              color: paper,
              boxShadow: p == 0
                  ? null
                  : [
                      BoxShadow(
                        color: const Color(
                          0xFF292521,
                        ).withValues(alpha: .12 * p + .05 * lift),
                        offset: Offset(-3 * p, 3 * p),
                        blurRadius: 18 * p + 10 * lift,
                      ),
                    ],
            ),
            child: ClipRRect(
              borderRadius: radius,
              clipBehavior: p == 0 ? Clip.none : Clip.antiAlias,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  canvas!,
                  if (_visible)
                    ColoredBox(color: paper.withValues(alpha: .67 * p)),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
