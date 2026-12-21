import 'dart:math' as math;
import 'dart:ui';
import 'package:flutter_painter/flutter_painter.dart';
import '../capabilities/data/capability_cloud_sync.dart';

import 'paper_shapes.dart';

enum PaperNib { pen, ball, pencil, marker, shape }

enum PaperLine { solid, dashed, dotted }

enum PaperEnd { none, dot, arrow }

/// Extra fields travel with an ordinary freeStyle drawable, so another
/// consumer of flutter_painter can still draw the underlying path.
class PaperStroke extends FreeStyleDrawable {
  PaperStroke({
    required super.path,
    required super.strokeWidth,
    required super.color,
    super.hidden,
    this.nib = PaperNib.ball,
    this.line = PaperLine.solid,
    this.head = PaperEnd.none,
    this.tail = PaperEnd.none,
    this.filled = false,
    this.group,
    this.shape,
    String? id,
  }) : id = id ?? CapabilityCloudSync.newTaskId();
  final String id;
  final String? group;
  final PaperNib nib;
  final PaperShape? shape;
  final PaperLine line;
  final PaperEnd head, tail;
  final bool filled;
  late final Rect bounds = inkBounds(path).inflate(strokeWidth / 2);

  factory PaperStroke.from(FreeStyleDrawable source, [Map data = const {}]) {
    T? get<T extends Enum>(List<T> values, String key) =>
        values.where((i) => i.name == data[key]).firstOrNull;
    if (source is PaperStroke && data.isEmpty) return source;
    return PaperStroke(
      path: source.path,
      strokeWidth: source.strokeWidth,
      color: source.color,
      hidden: source.hidden,
      id: data['id'] as String?,
      group: data['group'] as String?,
      nib: get(PaperNib.values, 'nib') ?? PaperNib.ball,
      shape: get(PaperShape.values, 'shape'),
      line: get(PaperLine.values, 'line') ?? PaperLine.solid,
      head: get(PaperEnd.values, 'head') ?? PaperEnd.none,
      tail: get(PaperEnd.values, 'tail') ?? PaperEnd.none,
      filled: data['filled'] == true,
    );
  }

  Map<String, Object?> get metadata => {
    'id': id,
    if (group != null) 'group': group,
    'nib': nib.name,
    if (shape != null) 'shape': shape!.name,
    'line': line.name,
    'head': head.name,
    'tail': tail.name,
    if (filled) 'filled': true,
  };

  @override
  PaperStroke copyWith({
    bool? hidden,
    List<Offset>? path,
    Color? color,
    double? strokeWidth,
    String? group,
    bool ungroup = false,
    PaperLine? line,
    PaperEnd? head,
    PaperEnd? tail,
    bool? filled,
  }) => PaperStroke(
    path: path ?? this.path,
    color: color ?? this.color,
    hidden: hidden ?? this.hidden,
    strokeWidth: strokeWidth ?? this.strokeWidth,
    id: id,
    group: ungroup ? null : group ?? this.group,
    nib: nib,
    shape: shape,
    line: line ?? this.line,
    head: head ?? this.head,
    tail: tail ?? this.tail,
    filled: filled ?? this.filled,
  );

  FreeStyleDrawable get base =>
      FreeStyleDrawable(path: path, hidden: hidden, strokeWidth: strokeWidth, color: color);

  void _end(Canvas c, Paint p, PaperEnd end, Offset tip, Offset from) {
    if (end == PaperEnd.dot) {
      c.drawCircle(tip, strokeWidth * 1.4, Paint()..color = p.color);
    } else if (end == PaperEnd.arrow && tip != from) {
      final v = tip - from;
      final len = math.min(
        math.max(12.0, strokeWidth * 4),
        math.max(6.0, bounds.longestSide * .34),
      );
      final wing = Path();
      for (final a in [-.52, .52]) {
        final d = Offset.fromDirection(v.direction + a, len);
        wing.moveTo(tip.dx, tip.dy);
        wing.lineTo(tip.dx - d.dx, tip.dy - d.dy);
      }
      c.drawPath(wing, p);
    }
  }

  @override
  void draw(Canvas canvas, Size size) {
    if (hidden) return;
    final ink = paint;
    if (nib == PaperNib.pencil) ink.color = color.withValues(alpha: color.a * .66);
    if (path.length == 1 || bounds.longestSide <= strokeWidth + .01) {
      canvas.drawCircle(path.first, strokeWidth / 2, Paint()..color = ink.color);
      return;
    }
    if (nib == PaperNib.marker) ink.strokeCap = StrokeCap.square;
    final curve = Path()..addPolygon(path, false);
    if (filled && path.length >= 3) {
      canvas.drawPath(curve, Paint()..color = color.withValues(alpha: .17 * color.a));
    }
    if (line != PaperLine.solid) {
      final dashed = line == PaperLine.dashed;
      final dash = dashed ? strokeWidth * 3.6 : .01,
          space = strokeWidth * (dashed ? 2.6 : 2.1);
      for (final metric in curve.computeMetrics()) {
        for (double t = 0; t < metric.length; t += dash + space) {
          if (dashed) {
            canvas.drawPath(metric.extractPath(t, math.min(t + dash, metric.length)), ink);
          } else {
            final point = metric.getTangentForOffset(t)?.position;
            if (point != null) {
              canvas.drawCircle(point, strokeWidth / 2, Paint()..color = ink.color);
            }
          }
        }
      }
    } else if (nib == PaperNib.pen && shape == null && path.length >= 3) {
      // Slightly heavier down strokes and a tapered lift, independent of
      // hardware pressure support.
      for (var i = 1; i < path.length; i++) {
        final d = path[i] - path[i - 1];
        final pressure = .82 + .32 * math.sin(d.direction + .55).abs();
        ink.strokeWidth = strokeWidth * pressure * (i == path.length - 1 ? 0.72 : 1.0);
        canvas.drawLine(path[i - 1], path[i], ink);
      }
    } else {
      canvas.drawPath(curve, ink);
    }
    _end(canvas, ink, head, path.first, path[1]);
    _end(canvas, ink, tail, path.last, path[path.length - 2]);
  }
}

Future<Map<String, Object?>> encodePaperInk(List<Drawable> drawables) async {
  final encoded = await DrawableJsonCodec().encode(
    drawables.map((v) => v is PaperStroke ? v.base : v),
  );
  final entries = encoded['drawables'] as List;
  for (int i = 0; i < drawables.length; i++) {
    final stroke = drawables[i];
    if (stroke is PaperStroke) (entries[i] as Map)['piInk'] = stroke.metadata;
  }
  return encoded;
}

Future<List<Drawable>> decodePaperInk(Map<String, Object?> document) async {
  final strokes = await DrawableJsonCodec().decode(document);
  final entries = document['drawables'] as List;
  return [
    for (int i = 0; i < strokes.length; i++)
      if (strokes[i] is FreeStyleDrawable && entries[i]['piInk'] is Map)
        PaperStroke.from(strokes[i] as FreeStyleDrawable, entries[i]['piInk'] as Map)
      else
        strokes[i],
  ];
}

bool _hit(Offset a, Offset b, Offset start, Offset end, double r) {
  if (!Rect.fromPoints(a, b).inflate(r).overlaps(Rect.fromPoints(start, end).inflate(.001))) {
    return false;
  }
  double cross(Offset u, Offset v, Offset p) =>
      (v.dx - u.dx) * (p.dy - u.dy) - (v.dy - u.dy) * (p.dx - u.dx);
  return distanceToSegment(a, start, end) <= r ||
      distanceToSegment(b, start, end) <= r ||
      distanceToSegment(start, a, b) <= r ||
      distanceToSegment(end, a, b) <= r ||
      (cross(a, b, start) * cross(a, b, end) < 0 &&
          cross(start, end, a) * cross(start, end, b) < 0);
}

/// Returns null when unaffected. Resample only hit segments so fast swipes
/// cut even two-point lines, with the two remaining fragments independently
/// editable. An arrow survives only on its original endpoint.
List<PaperStroke>? erasePaperInk(
  FreeStyleDrawable source,
  Offset start,
  Offset end,
  double width, {
  required bool whole,
}) {
  if (source.hidden) return null;
  final ink = PaperStroke.from(source);
  final r = (source.strokeWidth + width) / 2;
  if (!ink.bounds.overlaps(Rect.fromPoints(start, end).inflate(width / 2))) return null;
  var prev = source.path.first;
  var changed = false;
  final fragments = <List<Offset>>[];
  var part = <Offset>[];
  void visit(Offset p) {
    if (distanceToSegment(p, start, end) <= r) {
      changed = true;
      if (part.isNotEmpty) fragments.add(part);
      part = [];
    } else if (part.isEmpty || part.last != p) {
      part.add(p);
    }
  }

  for (final p in source.path) {
    if (_hit(prev, p, start, end, r)) {
      if (whole) return [];
      final steps = ((p - prev).distance / math.max(1, r * .35)).ceil().clamp(1, 4096);
      for (int i = 1; i <= steps; i++) {
        visit(Offset.lerp(prev, p, i / steps)!);
      }
    } else {
      visit(p);
    }
    prev = p;
  }
  if (!changed) return null;
  if (part.isNotEmpty) fragments.add(part);
  return [
    for (int i = 0; i < fragments.length; i++)
      PaperStroke(
        path: fragments[i],
        strokeWidth: ink.strokeWidth,
        color: ink.color,
        nib: ink.nib,
        group: ink.group,
        id: i == 0 ? ink.id : null,
        line: ink.line,
        head: fragments[i].first == source.path.first ? ink.head : PaperEnd.none,
        tail: fragments[i].last == source.path.last ? ink.tail : PaperEnd.none,
      ),
  ];
}
