import 'dart:math' as math;
import 'dart:ui';

enum PaperShape {
  auto('自动图形'),
  line('直线'),
  arrow('箭头'),
  elbow('折线'),
  curve('曲线'),
  rectangle('矩形'),
  ellipse('椭圆'),
  triangle('三角形');

  const PaperShape(this.label);
  final String label;
}

typedef FittedInk = ({PaperShape kind, List<Offset> points});

double distanceToSegment(Offset p, Offset a, Offset b) {
  final d = b - a, v = p - a;
  if (d.distanceSquared == 0) return v.distance;
  final t = ((v.dx * d.dx + v.dy * d.dy) / d.distanceSquared).clamp(0.0, 1.0);
  return (v - d * t).distance;
}

Rect inkBounds(Iterable<Offset> points) {
  final it = points.iterator;
  if (!it.moveNext()) return Rect.zero;
  double x = it.current.dx, y = it.current.dy, r = x, b = y;
  while (it.moveNext()) {
    final p = it.current;
    x = math.min(x, p.dx);
    y = math.min(y, p.dy);
    r = math.max(r, p.dx);
    b = math.max(b, p.dy);
  }
  return Rect.fromLTRB(x, y, r, b);
}

double _length(List<Offset> pts) {
  double sum = 0;
  for (int i = 1; i < pts.length; i++) {
    sum += (pts[i] - pts[i - 1]).distance;
  }
  return sum;
}

// Simplify at a scale set by the entire stroke. Keep the original in the
// painter's undo stack. A limit on corners bounds work for long scribbles.
List<Offset> _corners(List<Offset> p, double tolerance) {
  final indices = [0, p.length - 1];
  for (int i = 1; i < indices.length && indices.length < 18;) {
    final a = indices[i - 1], b = indices[i];
    var split = -1;
    double best = tolerance;
    for (int j = a + 1; j < b; j++) {
      final d = distanceToSegment(p[j], p[a], p[b]);
      if (d > best) {
        best = d;
        split = j;
      }
    }
    if (split < 0) {
      i++;
    } else {
      indices.insert(i, split);
    }
  }
  return [for (final i in indices) p[i]];
}

List<Offset> ovalPoints(Rect r) => [
  for (int k = 0; k <= 72; k++)
    r.center +
        Offset(
          math.cos(k * math.pi / 36) * r.width / 2,
          math.sin(k * math.pi / 36) * r.height / 2,
        ),
];

List<Offset> _curve(List<Offset> p) {
  if (p.length < 3) return p;
  final out = [p.first];
  for (int i = 1; i < p.length - 1; i++) {
    final a = out.last, b = p[i], c = i == p.length - 2 ? p.last : (p[i] + p[i + 1]) / 2;
    for (int j = 1; j <= 10; j++) {
      final t = j / 10;
      out.add(a * ((1 - t) * (1 - t)) + b * (2 * t * (1 - t)) + c * (t * t));
    }
  }
  return out;
}

List<Offset> _elbow(List<Offset> c) {
  if (c.length == 2) return [c.first, Offset(c.last.dx, c.first.dy), c.last];
  final result = [c.first];
  for (final v in c.skip(1)) {
    final d = v - result.last;
    result.add(
      d.dx.abs() > d.dy.abs() ? Offset(v.dx, result.last.dy) : Offset(result.last.dx, v.dy),
    );
  }
  return result;
}

/// Auto uses the full trajectory, including closure and direction changes.
/// Explicit geometric tools also support dragging a diagonal bounding box.
FittedInk? fitPaperShape(List<Offset> p, PaperShape requested, {bool hold = false}) {
  if (p.length < 2) return null;
  final a = p.first, b = p.last;
  final bounds = inkBounds(p);
  final extent = bounds.longestSide;
  if (extent < (hold ? 22 : 4)) return null;
  final chord = (b - a).distance, length = _length(p);
  final closed =
      chord < extent * .24 && length > extent * 1.75 && bounds.shortestSide > extent * .12;
  final corners = _corners(p, extent * .052);
  var shape = requested;
  List<Offset>? polygon;
  if (closed) {
    // The gesture may start in the middle of an edge. Join the two halves
    // before counting corners and also handle a slightly open final edge.
    polygon = [...corners];
    if ((polygon.last - polygon.first).distance < extent * .24) polygon.removeLast();
    if (polygon.length > 3 && distanceToSegment(a, polygon.last, polygon[1]) < extent * .07) {
      polygon.removeAt(0);
    }
  }
  if (shape == PaperShape.auto) {
    if (length > extent * 5.0 || corners.length >= 16) return null;
    if (closed) {
      if (polygon!.length == 3) {
        shape = PaperShape.triangle;
      } else if (polygon.length == 4 &&
          List.generate(4, (i) {
            final x = polygon![i] - polygon[(i + 1) % 4],
                y = polygon[(i + 2) % 4] - polygon[(i + 1) % 4];
            return (x.dx * y.dx + x.dy * y.dy).abs() < x.distance * y.distance * .42;
          }).every((x) => x)) {
        shape = PaperShape.rectangle;
      } else {
        // A closed scribble with a big interior excursion is not an oval.
        final residual =
            p
                .map((v) {
                  final d = v - bounds.center;
                  return (Offset(d.dx * 2 / bounds.width, d.dy * 2 / bounds.height).distance -
                          1)
                      .abs();
                })
                .reduce((u, v) => u + v) /
            p.length;
        if (residual > .21) return null;
        shape = PaperShape.ellipse;
      }
    } else if (chord > extent * .84 &&
        length < chord * 1.18 &&
        p.every((v) => distanceToSegment(v, a, b) < extent * .072)) {
      shape = PaperShape.line;
    } else {
      if (corners.length >= 4 && corners.length <= 6) {
        final tip = corners[1], main = tip - a;
        final head = corners.skip(2);
        final cross = head.map((v) => (v.dx - tip.dx) * main.dy - (v.dy - tip.dy) * main.dx);
        if (main.distance > extent * .72 &&
            head.every((v) => (v - tip).distance < extent * .53) &&
            cross.any((d) => d > extent * extent * .035) &&
            cross.any((d) => d < -extent * extent * .035)) {
          return (kind: PaperShape.arrow, points: [a, tip]);
        }
      }
      if (corners.length >= 3 &&
          corners.length <= 7 &&
          Iterable.generate(
            corners.length - 1,
            (i) => corners[i + 1] - corners[i],
          ).every((d) => math.min(d.dx.abs(), d.dy.abs()) < d.distance * .23)) {
        shape = PaperShape.elbow;
      } else if (!hold &&
          corners.length <= 10 &&
          length < extent * 2.7 &&
          chord > extent * .45) {
        shape = PaperShape.curve;
      } else {
        return null;
      }
    }
  }
  final r = closed ? bounds : Rect.fromPoints(a, b);
  List<Offset> points;
  switch (shape) {
    case PaperShape.line:
    case PaperShape.arrow:
      if (chord < 2) return null;
      points = [a, b];
    case PaperShape.elbow:
      points = _elbow(corners);
    case PaperShape.curve:
      points = _curve(_corners(p, extent * .02));
    case PaperShape.rectangle:
      if (r.shortestSide < 1) return null;
      points = [r.topLeft, r.topRight, r.bottomRight, r.bottomLeft, r.topLeft];
    case PaperShape.ellipse:
      if (r.shortestSide < 1) return null;
      points = ovalPoints(r);
    case PaperShape.triangle:
      if (r.shortestSide < 1) return null;
      points = polygon != null && polygon.length == 3
          ? [...polygon, polygon.first]
          : [r.topCenter, r.bottomRight, r.bottomLeft, r.topCenter];
    case PaperShape.auto:
      return null;
  }
  return (kind: shape, points: points);
}

List<Offset> adjustHeld(FittedInk fit, Offset held, Offset now) {
  final pts = fit.points;
  final origin = switch (fit.kind) {
    PaperShape.rectangle || PaperShape.triangle || PaperShape.ellipse => inkBounds(pts).center,
    _ => pts.first,
  };
  final from = held - origin, to = now - origin;
  if (from.distance < 1) return pts;
  final scale = (to.distance / from.distance).clamp(.08, 12.0);
  final angle = to.direction - from.direction;
  final cos = math.cos(angle) * scale, sin = math.sin(angle) * scale;
  return pts.map((p) {
    final d = p - origin;
    return origin + Offset(d.dx * cos - d.dy * sin, d.dx * sin + d.dy * cos);
  }).toList();
}
