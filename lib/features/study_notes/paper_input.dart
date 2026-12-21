import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter_painter/flutter_painter.dart';
import '../capabilities/data/capability_cloud_sync.dart';

import 'paper_shapes.dart';
import 'paper_stroke.dart';
import 'paper_tools.dart';

/// Input for the board's transparent paper layer. The existing painter still
/// owns drawables, undo/redo and persistence. Transient gestures never enter
/// the persisted path unless they finish.
class PaperInput extends StatefulWidget {
  const PaperInput({
    super.key,
    required this.controller,
    required this.brush,
    required this.size,
  });
  final PainterController controller;
  final PaperBrush brush;
  final Size size;
  @override
  State<PaperInput> createState() => _PaperInputState();
}

enum _Drag { trace, move, resize }

class _PaperInputState extends State<PaperInput> {
  final _contacts = <int>{};
  final _points = <Offset>[];
  final _selected = <FreeStyleDrawable>{};
  _Drag _drag = _Drag.trace;
  int? _pen, _pan;
  bool _stylus = false, _started = false, _wasVisible = false, _erased = false;
  Timer? _hold;
  FittedInk? _snap;
  Offset? _heldAt;
  Offset _last = Offset.zero;
  Offset _movement = Offset.zero;
  double _zoom = 1;
  PaperBrush get _b => widget.brush;
  PainterController get _p => widget.controller;
  double get _scale =>
      widget.size.width / (context.findRenderObject() as RenderBox).size.width;
  Offset _toPaper(Offset screen) {
    final raw = screen * _scale;
    return Offset(raw.dx.clamp(0.0, widget.size.width), raw.dy.clamp(0.0, widget.size.height));
  }

  Rect get _selection => inkBounds(_selected.expand((s) => s.path)).inflate(7 * _scale);

  @override
  void initState() {
    super.initState();
    _b.addListener(_toolsChanged);
    _p.addListener(_checkSelection);
  }

  @override
  void dispose() {
    _b.removeListener(_toolsChanged);
    _p.removeListener(_checkSelection);
    _hold?.cancel();
    super.dispose();
  }

  void _toolsChanged() {
    if (_selected.isNotEmpty && _b.active != PaperTool.lasso) setState(_selected.clear);
  }

  bool _replacing = false;
  void _checkSelection() {
    if (!_replacing && _selected.isNotEmpty && !_selected.every(_p.value.drawables.contains)) {
      setState(_selected.clear);
    }
  }

  void _begin() {
    if (_started) return;
    _started = true;
    _b.start();
    if (_b.active == PaperTool.eraser) _erase(_points.first, _points.first);
  }

  void _down(PointerDownEvent e) {
    final stylus =
        e.kind == PointerDeviceKind.stylus || e.kind == PointerDeviceKind.invertedStylus;
    if (_pen != null && _stylus && !stylus) return;
    _contacts.add(e.pointer);
    if (_contacts.length > 1) {
      _cancel();
      _pan = e.pointer;
      return;
    }
    _stylus = stylus;
    _pen = e.pointer;
    _wasVisible = _b.visible;
    _last = _toPaper(e.localPosition);
    _points.add(_last);
    _drag = _Drag.trace;
    if (_b.active == PaperTool.lasso && _selected.isNotEmpty) {
      final r = _selection;
      if ((_last - r.bottomRight).distance <= 19 * _scale) {
        _drag = _Drag.resize;
      } else if (r.contains(_last)) {
        _drag = _Drag.move;
      } else {
        _selected.clear();
      }
    }
    if (stylus || _b.active == PaperTool.eraser || _b.active == PaperTool.lasso) _begin();
    setState(() {});
  }

  void _move(PointerMoveEvent e) {
    if (e.pointer == _pan) {
      final pos = Scrollable.maybeOf(context, axis: Axis.vertical)?.position;
      if (pos != null && pos.hasContentDimensions) {
        pos.jumpTo((pos.pixels - e.delta.dy).clamp(pos.minScrollExtent, pos.maxScrollExtent));
      }
      return;
    }
    if (e.pointer != _pen || _points.isEmpty) return;
    final next = _toPaper(e.localPosition);
    if (!_started && (next - _points.first).distance < _scale * 2.8) return;
    _begin();
    if (_drag != _Drag.trace) {
      final r = _selection;
      if (_drag == _Drag.move) {
        _movement = next - _points.first;
        _movement = Offset(
          _movement.dx.clamp(
            math.min(0.0, -r.left),
            math.max(0.0, widget.size.width - r.right),
          ),
          _movement.dy.clamp(
            math.min(0.0, -r.top),
            math.max(0.0, widget.size.height - r.bottom),
          ),
        );
      } else {
        final maxZoom = math.min(
          (widget.size.width - r.left) / r.width,
          (widget.size.height - r.top) / r.height,
        );
        _zoom = ((next - r.topLeft).distance / (r.bottomRight - r.topLeft).distance).clamp(
          .12,
          math.max(.12, maxZoom),
        );
      }
    } else if (_b.active == PaperTool.eraser) {
      _erase(_last, next);
    } else if (_snap == null) {
      if ((next - _points.last).distance < _scale * .55) return;
      _points.add(next);
      if (_b.active == PaperTool.pen &&
          _b.hold &&
          (_heldAt == null || (next - _heldAt!).distance > _scale * 3)) {
        _heldAt = next;
        _hold?.cancel();
        _hold = Timer(const Duration(milliseconds: 360), () {
          if (!mounted || _points.isEmpty || _pen == null) return;
          final candidate = fitPaperShape(_points, PaperShape.auto, hold: true);
          if (candidate != null) {
            setState(() {
              _heldAt = _last;
              _snap = candidate;
            });
          }
        });
      }
    }
    setState(() => _last = next);
  }

  void _erase(Offset a, Offset b) {
    final drawables = _p.value.drawables;
    for (int i = drawables.length - 1; i >= 0; i--) {
      final source = drawables[i];
      if (source is! FreeStyleDrawable) continue;
      final fragments = erasePaperInk(source, a, b, _b.width, whole: _b.whole);
      if (fragments == null) continue;
      if (_p.removeDrawable(source, newAction: !_erased)) {
        _erased = true;
        if (fragments.isNotEmpty) _p.insertDrawables(i, fragments, newAction: false);
      }
    }
  }

  void _reset() {
    _hold?.cancel();
    _heldAt = null;
    _snap = null;
    _movement = Offset.zero;
    _zoom = 1;
    _pen = null;
    _started = false;
    _erased = false;
    _points.clear();
  }

  void _cancel() {
    if (_erased && _p.canUndo) _p.undo();
    if (_started) _b.end();
    setState(_reset);
  }

  void _finish(PointerEvent e) {
    _contacts.remove(e.pointer);
    if (_contacts.isEmpty) _pan = null;
    if (e.pointer != _pen) return;
    if (e is PointerCancelEvent) {
      _cancel();
      return;
    }
    if (!_started) {
      _b.tap(_wasVisible);
    } else {
      _b.end();
      if (_b.active == PaperTool.lasso) {
        if (_drag == _Drag.trace) {
          _lasso();
        } else if (_movement != Offset.zero || _zoom != 1) {
          final r = _selection;
          _transform(
            (s) => s.copyWith(
              path: s.path.map((p) => _map(p, r)).toList(),
              strokeWidth: (s.strokeWidth * _zoom).clamp(.5, 96.0),
            ),
          );
        }
      } else if (_b.active != PaperTool.eraser) {
        final raw = _stroke();
        final fitted = _fit(finish: true);
        if (fitted != null) {
          final clean = _stroke(fitted);
          if (_snap != null || _b.active == PaperTool.shape && _b.shape == PaperShape.auto) {
            _p.addDrawables([raw]);
            _p.replaceDrawable(raw, clean);
          } else {
            _p.addDrawables([clean]);
          }
        } else {
          _p.addDrawables([raw]);
        }
      }
    }
    setState(_reset);
  }

  FittedInk? _fit({bool finish = false}) {
    final hold = _snap;
    if (hold != null) return (kind: hold.kind, points: adjustHeld(hold, _heldAt!, _last));
    if (_b.active == PaperTool.marker && _b.straight) {
      return fitPaperShape(_points, PaperShape.line);
    }
    if (_b.active == PaperTool.shape && (_b.shape != PaperShape.auto || finish)) {
      return fitPaperShape(_points, _b.shape);
    }
    return null;
  }

  PaperStroke _stroke([FittedInk? fit]) {
    final marker = _b.active == PaperTool.marker;
    final shape = _b.active == PaperTool.shape;
    final closed = const {
      PaperShape.triangle,
      PaperShape.ellipse,
      PaperShape.rectangle,
    }.contains(fit?.kind);
    return PaperStroke(
      path: fit?.points ?? List.of(_points),
      strokeWidth: _b.width,
      color: marker ? _b.color.withValues(alpha: .37) : _b.color,
      nib: marker
          ? PaperNib.marker
          : shape
          ? PaperNib.shape
          : _b.nib,
      shape: fit?.kind,
      line: shape && fit != null ? _b.line : PaperLine.solid,
      filled: shape && closed && _b.fill,
      head: shape && !closed && fit != null ? _b.head : PaperEnd.none,
      tail: fit?.kind == PaperShape.arrow
          ? PaperEnd.arrow
          : shape && !closed && fit != null
          ? _b.tail
          : PaperEnd.none,
    );
  }

  Offset _map(Offset p, Rect r) => r.topLeft + (p - r.topLeft) * _zoom + _movement;

  void _lasso() {
    if (_points.length < 3) return;
    final region = Path()..addPolygon(_points, true);
    final ink = _p.value.drawables.whereType<FreeStyleDrawable>();
    _selected.clear();
    for (final stroke in ink) {
      final box = inkBounds(stroke.path);
      if (region.contains(box.center) || stroke.path.every(region.contains)) {
        _selected.add(stroke);
      }
    }
    final groups = _selected.whereType<PaperStroke>().map((s) => s.group).nonNulls.toSet();
    if (groups.isNotEmpty) {
      _selected.addAll(ink.whereType<PaperStroke>().where((s) => groups.contains(s.group)));
    }
  }

  void _transform(PaperStroke? Function(PaperStroke) fn) {
    final result = <FreeStyleDrawable>{};
    var first = true;
    _replacing = true;
    try {
      for (final source in _selected) {
        final item = fn(PaperStroke.from(source));
        if (item == null) {
          _p.removeDrawable(source, newAction: first);
        } else {
          _p.replaceDrawable(source, item, newAction: first);
          result.add(item);
        }
        first = false;
      }
      setState(() {
        _selected
          ..clear()
          ..addAll(result);
      });
    } finally {
      _replacing = false;
    }
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final scale = widget.size.width / box.maxWidth;
      final ready = _started && _points.isNotEmpty;
      final r = _selected.isNotEmpty
          ? inkBounds(_selected.expand((s) => s.path)).inflate(7 * scale)
          : null;
      final selection = r == null
          ? null
          : Rect.fromPoints(_map(r.topLeft, r), _map(r.bottomRight, r));
      final grouped =
          _selected.isNotEmpty && _selected.every((s) => s is PaperStroke && s.group != null);
      final lasso = _b.active == PaperTool.lasso;
      final erase = _b.active == PaperTool.eraser;
      return Stack(
        fit: StackFit.expand,
        children: [
          Listener(
            behavior: HitTestBehavior.opaque,
            onPointerDown: _down,
            onPointerMove: _move,
            onPointerUp: _finish,
            onPointerCancel: _finish,
            child: RepaintBoundary(
              child: CustomPaint(
                painter: _PaperPreview(
                  scale,
                  stroke: ready && !lasso && !erase ? _stroke(_fit()) : null,
                  erase: ready && erase ? (_last, _b.width) : null,
                  lasso: ready && lasso && _drag == _Drag.trace ? List.of(_points) : null,
                  selection: selection,
                  moving: ready && r != null && _drag != _Drag.trace
                      ? [
                          for (final s in _selected)
                            s.copyWith(
                              path: s.path.map((p) => _map(p, r)).toList(),
                              strokeWidth: s.strokeWidth * _zoom,
                              color: const Color(0x990765ef),
                            ),
                        ]
                      : const [],
                ),
              ),
            ),
          ),
          if (selection != null && !ready)
            Positioned(
              left: (selection.center.dx / scale - 72).clamp(
                0,
                math.max(0.0, box.maxWidth - 144),
              ),
              top: math.max(0, selection.top / scale - 48),
              child: Material(
                color: Colors.white,
                elevation: 3,
                borderRadius: BorderRadius.circular(12),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_selected.length > 1 || grouped)
                      TextButton(
                        onPressed: () {
                          final id = CapabilityCloudSync.newTaskId();
                          _transform((s) => s.copyWith(ungroup: grouped, group: id));
                        },
                        child: Text(grouped ? '取消组合' : '组合'),
                      ),
                    IconButton(
                      tooltip: '删除选中笔迹',
                      icon: const Icon(Icons.delete_outline, size: 19),
                      onPressed: () => _transform((s) => null),
                    ),
                  ],
                ),
              ),
            ),
        ],
      );
    },
  );
}

class _PaperPreview extends CustomPainter {
  const _PaperPreview(
    this.scale, {
    required this.stroke,
    required this.erase,
    required this.lasso,
    required this.selection,
    required this.moving,
  });
  final double scale;
  final PaperStroke? stroke;
  final (Offset, double)? erase;
  final List<Offset>? lasso;
  final Rect? selection;
  final List<FreeStyleDrawable> moving;
  @override
  void paint(Canvas c, Size size) {
    c.save();
    c.scale(1 / scale);
    stroke?.draw(c, size * scale);
    for (final v in moving) {
      v.draw(c, size * scale);
    }
    final pen = Paint()
      ..strokeWidth = scale * 1.5
      ..style = PaintingStyle.stroke
      ..color = const Color(0xff176efa);
    if (erase case final eraser?) {
      c.drawCircle(eraser.$1, eraser.$2 / 2, pen..color = const Color(0x880b2840));
    }
    if (lasso != null && lasso!.isNotEmpty) {
      PaperStroke(
        path: lasso!,
        strokeWidth: 1.5 * scale,
        color: pen.color,
        line: PaperLine.dashed,
      ).draw(c, size * scale);
    }
    if (selection case final box?) {
      c.drawRect(box, pen);
      c.drawCircle(box.bottomRight, 7 * scale, pen..style = PaintingStyle.fill);
      c.drawCircle(box.bottomRight, 4 * scale, pen..color = Colors.white);
    }
    c.restore();
  }

  @override
  bool shouldRepaint(_PaperPreview oldDelegate) => true;
}
