import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_quill/flutter_quill.dart' as quill;
import 'package:flutter_quill/quill_delta.dart';

import '../../models/note_editor_document.dart';
import '../../widgets/note_editor_host.dart';
import 'note_layout.dart';
import 'note_paper.dart';

/// The painted region and the pen resolver use the same calculated points.
/// Keys are scoped to a single editor (including a historical preview).
class NoteFigureAnchors {
  final _figures = <String, ({GlobalKey key, Map data})>{};
  Map<String, Rect> regions(RenderBox paper) {
    final result = <String, Rect>{};
    for (final (i, figure) in _figures.values.indexed) {
      final box = figure.key.currentContext?.findRenderObject();
      if (box is! RenderBox || !box.attached || !box.hasSize) continue;
      final origin = paper.globalToLocal(box.localToGlobal(Offset.zero));
      result['figure/$i'] = origin & box.size;
      for (final label in _labels(figure.data)) {
        final rect = figureTarget(figure.data, box.size, label);
        if (rect != null) result['figure/$i/$label'] = rect.shift(origin);
      }
    }
    return result;
  }

  GlobalKey register(Map data) {
    final id = data['blockId'] as String;
    final key = _figures[id]?.key ?? GlobalKey();
    _figures[id] = (key: key, data: data);
    return key;
  }

  List<Rect> bounds(RenderBox canvas) {
    final rects = <Rect>[];
    for (final figure in _figures.values) {
      final box = figure.key.currentContext?.findRenderObject();
      if (box is! RenderBox || !box.attached || !box.hasSize) continue;
      rects.add(canvas.globalToLocal(box.localToGlobal(Offset.zero)) & box.size);
    }
    return rects;
  }

  Rect? locate(Map mark, RenderBox canvas) {
    final figure = _figures[mark['blockId']];
    final box = figure?.key.currentContext?.findRenderObject();
    if (figure == null || box is! RenderBox || !box.attached || !box.hasSize) return null;
    final rect = figureTarget(figure.data, box.size, mark['circle']);
    if (rect == null) return null;
    final origin = canvas.globalToLocal(box.localToGlobal(Offset.zero));
    return rect.shift(origin);
  }
}

class NoteFigureBuilder extends quill.EmbedBuilder {
  const NoteFigureBuilder(this.host, this.paper, this.anchors);
  final NoteEditorBlockHost host;
  final NotePaper paper;
  final NoteFigureAnchors? anchors;
  @override
  String get key => noteFigureKey;
  @override
  Widget build(BuildContext context, quill.EmbedContext embedContext) {
    final raw = embedContext.node.value.data;
    final data = (raw is String ? jsonDecode(raw) : raw) as Map;
    if (embedContext.inline) return Text(data['text'] as String? ?? '图解');
    final id = data['blockId'];
    final figure = NoteFigure(
      data: data,
      anchor: anchors?.register(data),
      marks: paper.marks.where((m) => m['blockId'] == id).toList(),
    );
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: noteEditorGutter(context), vertical: 6),
      child: NoteEditorEmbeddedTapRegion(
        child: Semantics(
          button: !host.readOnly,
          label: figureDescription(data),
          onTapHint: host.readOnly ? null : '修改图解',
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: host.readOnly
                ? null
                : () async {
                    host.onLeaveInput?.call();
                    final updated = await showModalBottomSheet<Map>(
                      context: context,
                      isScrollControlled: true,
                      useSafeArea: true,
                      builder: (context) => _EditFigure(data: data),
                    );
                    if (updated == null || !context.mounted) return;
                    final controller = embedContext.controller;
                    final node = embedContext.node;
                    if (controller.readOnly ||
                        node.parent == null ||
                        !identical(controller.queryNode(node.documentOffset), node)) {
                      return;
                    }
                    final change = Delta()
                      ..retain(node.documentOffset)
                      ..insert(noteFigureOp(updated)['insert'])
                      ..delete(1);
                    final old = controller.ignoreFocusOnTextChange;
                    controller.ignoreFocusOnTextChange = true;
                    try {
                      controller.compose(
                        change,
                        controller.selection,
                        quill.ChangeSource.local,
                      );
                    } finally {
                      controller.ignoreFocusOnTextChange = old;
                    }
                  },
            child: figure,
          ),
        ),
      ),
    );
  }
}

class NoteFigure extends StatelessWidget {
  const NoteFigure({super.key, required this.data, this.anchor, this.marks = const []});
  final Map data;
  final Key? anchor;
  final List<Map> marks;

  @override
  Widget build(BuildContext context) {
    final lily = data['figure'] == 'lily';
    final curve = data['figure'] == 'quadratic';
    final text = data['text'] as String?;
    final aspect = lily
        ? 1.86
        : curve
        ? 1.83
        : diagramAspect(data);
    final above = data['caption_position'] == 'above';
    final side = switch (data['caption_alignment']) {
      'left' => Alignment.centerLeft,
      'right' => Alignment.centerRight,
      _ => Alignment.center,
    };
    final caption = text == null || text.isEmpty
        ? null
        : Padding(
            padding: const EdgeInsets.only(top: 4, bottom: 3),
            child: Align(
              alignment: side,
              child: Text(
                text,
                textAlign: side == Alignment.center
                    ? TextAlign.center
                    : side == Alignment.centerRight
                    ? TextAlign.right
                    : TextAlign.left,
                style: const TextStyle(
                  color: Color(0xff555e68),
                  fontFamily: 'LXGWWenKai',
                  fontSize: 14,
                ),
              ),
            ),
          );
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (above && caption != null) caption,
        ConstrainedBox(
          constraints: BoxConstraints(maxWidth: curve ? 520 : 620),
          child: AspectRatio(
            key: anchor,
            aspectRatio: aspect,
            child: CustomPaint(
              foregroundPainter: _FigurePainter(data, marks),
              child: lily
                  ? LayoutBuilder(
                      builder: (context, limits) {
                        final rect = _flowerRect(limits.biggest);
                        return Stack(
                          children: [
                            Positioned.fromRect(
                              rect: rect,
                              child: ClipRect(
                                child: OverflowBox(
                                  alignment: Alignment.topCenter,
                                  maxHeight: rect.width,
                                  minHeight: rect.width,
                                  child: Image.asset(
                                    'assets/images/study_flower.webp',
                                    fit: BoxFit.fill,
                                    excludeFromSemantics: true,
                                    width: rect.width,
                                    height: rect.width,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        );
                      },
                    )
                  : const SizedBox.expand(),
            ),
          ),
        ),
        if (!above && caption != null) caption,
      ],
    );
  }
}

// Upper illustration only, from the 1254 px square teaching asset.
Rect _flowerRect(Size s) => Rect.fromCenter(
  center: s.center(Offset.zero),
  width: s.width * .765,
  height: s.width * .765 * .61,
);
const _flowerPoints = [
  Offset(329, 166),
  Offset(456, 263),
  Offset(512, 402),
  Offset(620, 138),
  Offset(618, 340),
  Offset(685, 535),
  Offset(649, 584),
];
Offset _flowerAnchor(Rect rect, int i) =>
    rect.topLeft + _flowerPoints[i] * (rect.width / 1254);

// Heights grow with node count and text. The painter, tap targets and
// generated pen marks all use these same coordinates.
List<String> _labels(Map data) => [
  ...(data['labels'] as List? ?? []).cast<String>(),
  ...(data['routes'] as List? ?? []).cast<String>(),
];
double _longest(Map data) => (data['labels'] as List)
    .cast<String>()
    .map((s) => s.runes.fold<double>(0, (n, c) => n + (c < 128 ? 0.56 : 1)))
    .reduce(math.max);
int _flowColumns(int count, Map data) => count <= 2
    ? count
    : _longest(data) > 8 || count == 4
    ? 2
    : 3;

// Leave one line per operation for long paths such as a recycling flow.
double _forkHeight(List routes) {
  final lines = routes
      .cast<String>()
      .map((route) {
        final segments = route.split('→').map((part) => part.trim()).toList();
        if (segments.length > 1 && segments.length <= 5) {
          return segments.fold<int>(
            0,
            (total, part) => total + (part.length * routes.length / 14).ceil(),
          );
        }
        return (route.length * routes.length / 14).ceil();
      })
      .reduce(math.max);
  final gaps = routes.cast<String>().map((r) => '→'.allMatches(r).length).reduce(math.max);
  return math.max(.17, lines * .06 + gaps * .024 + .035);
}

double diagramAspect(Map data) {
  final labels = (data['labels'] as List).cast<String>();
  final n = labels.length;
  final crowded = _longest(data) > 10;
  if (data['routes'] case final List routes) {
    return 1 / (n * (crowded ? .19 : .15) + .19 + _forkHeight(routes));
  }
  if (data['figure'] == 'branches') {
    return 1 /
        (math.max(.31, (n - 1) * (crowded ? 0.19 : .144)) +
            (labels.first.length > 12 ? 0.24 : .06));
  }
  if (data['figure'] == 'cycle') {
    return crowded
        ? 0.96
        : n > 5
        ? 1.38
        : 1.62;
  }
  final rows = (n / _flowColumns(n, data)).ceil();
  return 1 / (rows * (crowded ? 0.28 : .195) + .1);
}

List<Rect> diagramNodes(Map data, Size size) {
  final n = (data['labels'] as List).length;
  final w = size.width, h = size.height;
  if (data['routes'] case final List routes) {
    final box = h * _forkHeight(routes) * diagramAspect(data);
    final step = (h - box) / (n + 1.23);
    return [
      for (int i = 0; i < n; i++)
        Rect.fromCenter(
          center: Offset(w * .5, (i + .45) * step),
          width: w * .58,
          height: step * .64,
        ),
      for (int i = 0; i < routes.length; i++)
        Rect.fromCenter(
          center: Offset(
            w * (.06 + .88 * (i + .5) / routes.length),
            (n + .32) * step + box / 2,
          ),
          width: w * .82 / routes.length,
          height: box,
        ),
    ];
  }
  if (data['figure'] == 'cycle') {
    // A regular ellipse would make nodes overlap at seven or eight labels.
    const points = [
      Offset(.5, .15),
      Offset(.85, .15),
      Offset(.85, .5),
      Offset(.85, .85),
      Offset(.5, .85),
      Offset(.15, .85),
      Offset(.15, .5),
      Offset(.15, .15),
    ];
    final order = switch (n) {
      2 => [6, 2],
      3 => [0, 3, 5],
      4 => [7, 1, 3, 5],
      5 => [0, 2, 3, 5, 6],
      6 => [7, 0, 1, 3, 4, 5],
      7 => [7, 0, 1, 2, 3, 4, 5],
      _ => [7, 0, 1, 2, 3, 4, 5, 6],
    };
    return [
      for (final i in order)
        Rect.fromCenter(
          center: Offset(w * points[i].dx, h * points[i].dy),
          width: w * .278,
          height: h * .25,
        ),
    ];
  }
  if (data['figure'] == 'branches') {
    return [
      Rect.fromCenter(center: Offset(w * .165, h * .5), width: w * .31, height: h * .52),
      for (int i = 1; i < n; i++)
        Rect.fromCenter(
          center: Offset(w * .697, h * (i - .5) / (n - 1)),
          width: w * .55,
          height: h * .84 / (n - 1),
        ),
    ];
  }
  final cols = _flowColumns(n, data);
  final rows = (n / cols).ceil();
  return [
    for (int i = 0; i < n; i++)
      Rect.fromCenter(
        center: Offset(
          ((i ~/ cols).isEven ? i % cols + .5 : cols - (i % cols) - .5) * w / cols,
          (i ~/ cols + .5) * h / rows,
        ),
        width: w * .78 / cols,
        height: h * .715 / rows,
      ),
  ];
}

/// Route labels through the clear gutter. Connecting the box centres with
/// diagonals clips the outer connectors behind other rows once a tree grows.
Iterable<(Offset, Offset)> diagramBranches(List<Rect> boxes) sync* {
  if (boxes.length < 2) return;
  final from = boxes.first.centerRight;
  final x = (from.dx + boxes[1].left) / 2;
  yield (from, Offset(x, from.dy));
  if (boxes.length > 2) yield (Offset(x, boxes[1].center.dy), Offset(x, boxes.last.center.dy));
  for (final label in boxes.skip(1)) {
    yield (Offset(x, label.center.dy), label.centerLeft);
  }
}

Rect? figureTarget(Map data, Size size, Object? label) {
  final i = _labels(data).indexOf(label as String? ?? '');
  if (i < 0) return null;
  if (data['figure'] == 'lily') {
    if (i >= _flowerPoints.length) return null;
    final rect = _flowerRect(size);
    final factor = rect.width / 1254;
    // A leader points to the outer wall of the ovary. A ring around the
    // ovary needs to enclose the whole chamber, whereas one ovule is tiny.
    final center = i == 5
        ? rect.topLeft + const Offset(618, 545) * factor
        : _flowerAnchor(rect, i);
    return Rect.fromCenter(
      center: center,
      width: [156, 136, 100, 166, 94, 210, 62][i] * factor,
      height: [150, 180, 114, 100, 160, 260, 60][i] * factor,
    );
  }
  return diagramNodes(data, size)[i].inflate(3);
}

/// Compute the visible domain from the geometry, including both x intercepts.
/// The same transform positions the path, tick marks and editable labels.
class QuadraticPlot {
  QuadraticPlot(List<num> abc, this.size)
    : a = abc[0].toDouble(),
      area = Rect.fromLTRB(17, 21, size.width - 21, size.height - 22) {
    final vertex = quadraticVertex(abc);
    x = vertex.x;
    y = vertex.y;
    roots = quadraticIntercepts(abc);
    final distance = roots.isEmpty ? 0.0 : (x - roots.first).abs();
    final dx = math.max(2.5, math.max(x.abs() * .68, distance * 1.42));
    dy = math.max(3.0, math.max(y.abs() * .6, a.abs() * dx * dx));
    x1 = math.min(x - dx, -dx * .35);
    x2 = math.max(x + dx, dx * .35);
    y1 = math.min(y - (a > 0 ? .28 : 1.05) * dy, -dy * .27);
    y2 = math.max(y + (a > 0 ? 1.05 : .28) * dy, dy * .27);
  }
  final Size size;
  final double a;
  final Rect area;
  double get font => (size.width * .043).clamp(13.0, 18.0);
  String get label => '(${formatPlotNumber(x)}, ${formatPlotNumber(y)})';

  /// Keep the coordinate on the empty side of the curve. A translated vertex
  /// can sit only a few pixels from either axis, so a fixed offset is unsafe.
  Rect get labelBounds {
    final p = project(x, y), origin = project(0, 0);
    final direction = a > 0 ? 1 : -1;
    final nominal = p.dy + direction * font * 1.03;
    final nearAxis = (nominal - origin.dy).abs() < font * 1.28;
    final top = nearAxis ? origin.dy + direction * font * 1.57 : nominal;
    final cy = top
        .clamp(font * .72, math.max(font * .72, size.height - font * .72))
        .toDouble();
    final gap = font * .85;
    final target = font * (label.length * .58 + .26).clamp(3.25, 6.8);
    final roomRight = (origin.dx > p.dx ? origin.dx - gap : size.width) - p.dx - gap * 1.5;
    final roomLeft = p.dx - (origin.dx < p.dx ? origin.dx + gap : 0.0) - gap * 1.5;
    final preferRight = p.dx >= origin.dx;
    final right = (preferRight ? roomRight : roomLeft) >= target
        ? preferRight
        : roomRight >= roomLeft;
    final w = math.min(target, math.max(font * 2.4, right ? roomRight : roomLeft));
    final cx = p.dx + (right ? 1 : -1) * (gap + w / 2);
    return Rect.fromCenter(center: Offset(cx, cy), width: w, height: font * 1.3);
  }

  late final double x, y, dy, x1, x2, y1, y2;
  late final List<double> roots;
  Offset project(double u, double v) => Offset(
    area.left + area.width * (u - x1) / (x2 - x1),
    area.bottom - area.height * (v - y1) / (y2 - y1),
  );
}

class _FigurePainter extends CustomPainter {
  _FigurePainter(this.data, this.marks);
  final Map data;
  final List<Map> marks;
  static const ink = Color(0xff25282a);
  static const blue = Color(0xff214b91);
  static const red = Color(0xffbb3831);
  @override
  bool shouldRepaint(_FigurePainter old) => old.data != data || old.marks != marks;
  void _text(
    Canvas c,
    String text,
    Offset center,
    double font, {
    double width = 200,
    double height = 60,
    Color color = ink,
    bool strong = false,
  }) {
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          fontFamily: 'LXGWWenKai',
          fontSize: font,
          color: color,
          height: 1.18,
          fontWeight: strong ? FontWeight.w700 : FontWeight.w500,
        ),
      ),
      textAlign: TextAlign.center,
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: width);
    final scale = math.min(
      1.0,
      math.min(width / math.max(1, painter.width), height / math.max(1, painter.height)),
    );
    c.save();
    c.translate(center.dx, center.dy);
    c.scale(scale);
    painter.paint(c, Offset(-painter.width / 2, -painter.height / 2));
    c.restore();
    painter.dispose();
  }

  void _arrow(Canvas canvas, Offset p, Offset q, Paint paint) {
    canvas.drawLine(p, q, paint);
    final a = (q - p).direction;
    final len = math.max(5.0, paint.strokeWidth * 4.5);
    canvas.drawLine(q, q - Offset.fromDirection(a - .52, len), paint);
    canvas.drawLine(q, q - Offset.fromDirection(a + .52, len), paint);
  }

  @override
  void paint(Canvas canvas, Size s) {
    final w = s.width, h = s.height;
    final font = (w * .049).clamp(13.0, 22.0);
    final line = Paint()
      ..strokeWidth = (w * .0034).clamp(1.0, 1.8)
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke
      ..color = ink;
    if (data['figure'] == 'quadratic') {
      _graph(canvas, s, line);
    } else if (data['figure'] == 'lily') {
      final labels = data['labels'] as List;
      final rect = _flowerRect(s);
      for (int i = 0; i < math.min(labels.length, 7); i++) {
        final left = i < 3;
        final y = h * [.16, .49, .81, .09, .375, .745, .924][i];
        final target = _flowerAnchor(rect, i);
        final p = Offset(w * (left ? 0.168 : .832), y);
        final elbow = Offset(w * (left ? 0.24 : .76), y);
        canvas.drawPath(
          Path()
            ..moveTo(p.dx, p.dy)
            ..lineTo(elbow.dx, y)
            ..lineTo(target.dx, target.dy),
          line,
        );
        canvas.drawCircle(target, w * .005, Paint()..color = ink);
        _text(
          canvas,
          labels[i],
          Offset(w * (left ? 0.078 : .92), y),
          font,
          width: w * .155,
          height: h * .155,
          strong: true,
        );
      }
    } else {
      final rects = diagramNodes(data, s);
      final labels = _labels(data);
      final shared = (data['labels'] as List).length;
      final fork = shared < rects.length;
      final cycle = data['figure'] == 'cycle';
      final branch = data['figure'] == 'branches';
      line.color = const Color(0xff39725c);
      line.strokeWidth = (w * .0048).clamp(1.5, 2.1);
      Offset edge(Rect r, Offset to) {
        final d = to - r.center;
        return r.center + d * (.5 / math.max(d.dx.abs() / r.width, d.dy.abs() / r.height));
      }

      if (fork) {
        final split = rects[shared - 1].bottomCenter;
        final join = Offset(w * .5, h * .94);
        for (final branch in rects.skip(shared)) {
          _arrow(canvas, split, branch.topCenter, line);
          if (cycle) canvas.drawLine(branch.bottomCenter, join, line);
        }
        if (cycle) {
          final elbow = Offset(w * .022, rects.first.center.dy);
          canvas.drawPath(
            Path()
              ..moveTo(join.dx, join.dy)
              ..lineTo(elbow.dx, join.dy)
              ..lineTo(elbow.dx, elbow.dy),
            line,
          );
          _arrow(canvas, elbow, rects.first.centerLeft, line);
        }
      }
      if (branch) {
        for (final (p, q) in diagramBranches(rects)) {
          canvas.drawLine(p, q, line);
        }
      }
      for (int i = 1; !branch && i < (fork ? shared : rects.length + (cycle ? 1 : 0)); i++) {
        final a = rects[i - 1], b = rects[i % rects.length];
        final p = edge(a, b.center), q = edge(b, a.center);
        if (cycle && rects.length == 2) {
          final shift = Offset(0, (i == 1 ? -1 : 1) * a.height * .26);
          _arrow(canvas, p + shift, q + shift, line);
        } else {
          _arrow(canvas, p, q, line);
        }
      }
      for (int i = 0; i < rects.length; i++) {
        final r = rects[i];
        final shape = RRect.fromRectAndRadius(r, Radius.circular(r.height * .24));
        canvas.drawRRect(
          shape,
          Paint()
            ..color = const [
              Color(0xffebf4df),
              Color(0xffe1eff9),
              Color(0xfffff1cc),
              Color(0xfffae7e4),
            ][i % 4],
        );
        canvas.drawRRect(
          shape,
          Paint()
            ..color = line.color
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1,
        );
        final label = labels[i];
        final parts = label.split('→').map((part) => part.trim()).toList();
        if (fork &&
            i >= shared &&
            parts.length > 1 &&
            parts.length <= 5 &&
            parts.every((s) => s.isNotEmpty)) {
          final slot = (r.height - 4) / parts.length;
          final gap = math.min(slot * .35, font * .63);
          for (final (j, part) in parts.indexed) {
            final y = r.top + 2 + (j + .5) * slot;
            _text(
              canvas,
              part,
              Offset(r.center.dx, y),
              font,
              width: r.width - 7,
              height: slot - gap,
              strong: true,
            );
            if (j + 1 < parts.length) {
              final center = Offset(r.center.dx, y + slot / 2);
              canvas.drawPath(
                Path()
                  ..moveTo(center.dx - gap * .3, center.dy - gap * .19)
                  ..lineTo(center.dx, center.dy + gap * .12)
                  ..lineTo(center.dx + gap * .3, center.dy - gap * .19),
                line,
              );
            }
          }
        } else {
          _text(
            canvas,
            label,
            r.center,
            font,
            width: r.width - 7,
            height: r.height - 7,
            strong: true,
          );
        }
      }
    }
    for (final m in marks) {
      final rect = figureTarget(data, s, m['circle']);
      if (rect != null) {
        canvas.drawOval(
          rect,
          line
            ..color = Color(m['color'])
            ..strokeWidth = 2.7,
        );
      }
    }
  }

  void _graph(Canvas canvas, Size s, Paint line) {
    final coefficients = (data['coefficients'] as List).cast<num>();
    final plot = QuadraticPlot(coefficients, s);
    final QuadraticPlot(:a, :x, :y, :area, :dy, :project) = plot;
    const fmt = formatPlotNumber;
    final o = project(0, 0), p = project(x, y);
    final font = plot.font;
    line.color = const Color(0xff313841);
    _arrow(canvas, Offset(area.left, o.dy), Offset(area.right, o.dy), line);
    _arrow(canvas, Offset(o.dx, area.bottom), Offset(o.dx, area.top), line);
    _text(canvas, 'x', Offset(s.width - 8, o.dy), font);
    _text(canvas, 'y', Offset(o.dx, 7), font);
    _text(canvas, '0', o + Offset(x > 0 ? -7 : 7, y > 0 ? 9 : -9), font * .8);
    if ((p.dx - o.dx).abs() > font * 2.1 && (p.dy - o.dy).abs() > font * .92) {
      line.color = const Color(0xff8598bd);
      for (double u = math.min(p.dx, o.dx); u < math.max(p.dx, o.dx); u += 7) {
        canvas.drawLine(Offset(u, p.dy), Offset(u + 3, p.dy), line);
      }
      line.color = const Color(0xff313841);
      canvas.drawLine(Offset(p.dx, o.dy - 3), Offset(p.dx, o.dy + 3), line);
      _text(canvas, fmt(x), Offset(p.dx + 10, o.dy + (y > 0 ? 10 : -10)), font * .82);
      _text(canvas, fmt(y), Offset(o.dx + (x > 0 ? -13 : 13), p.dy), font * .82);
    }
    canvas.save();
    canvas.clipRect(area);
    line.color = const Color(0xff8598bd);
    for (double v = area.top; v < area.bottom; v += 7) {
      canvas.drawLine(Offset(p.dx, v), Offset(p.dx, v + 3), line);
    }
    line.color = blue;
    line.strokeWidth = 2.1;
    final span = math.sqrt(dy / a.abs() * 1.5);
    final path = Path();
    for (int i = 0; i <= 160; i++) {
      final t = span * (i / 80 - 1);
      final q = project(x + t, y + a * t * t);
      if (i == 0) {
        path.moveTo(q.dx, q.dy);
      } else {
        path.lineTo(q.dx, q.dy);
      }
    }
    canvas.drawPath(path, line);
    canvas.restore();
    if (plot.roots.length == 2) {
      for (final root in plot.roots) {
        final q = project(root, 0);
        canvas.drawCircle(q, 2.9, Paint()..color = blue);
        // Do not print rounded values as exact roots or collide with the
        // origin, the symmetry line or the other intercept on narrow screens.
        if ((root * 100 - (root * 100).round()).abs() < 1e-7 &&
            (q.dx - p.dx).abs() > font * 1.65 &&
            (q.dx - o.dx).abs() > font * 1.25) {
          final dir = root < x ? -1 : 1;
          _text(
            canvas,
            fmt(root),
            q + Offset(dir * font * .68, a > 0 ? font * .78 : -font * .78),
            font * .83,
            width: font * 2.65,
            height: font * 1.2,
            color: blue,
          );
        }
      }
    }
    canvas.drawCircle(p, 3.6, Paint()..color = red);
    final label = plot.labelBounds;
    _text(
      canvas,
      plot.label,
      label.center,
      font,
      color: red,
      strong: true,
      width: label.width,
      height: label.height,
    );
    final axis = Offset(
      (p.dx - o.dx).abs() < font * 3 && a > 0 ? p.dx + font * 2.8 : p.dx,
      (a > 0 ? area.top : area.bottom) + (a > 0 ? -9 : 10),
    );
    _text(canvas, 'x = ${fmt(x)}', axis, font * .9, color: blue, width: font * 5);
  }
}

class _EditFigure extends StatefulWidget {
  const _EditFigure({required this.data});
  final Map data;
  @override
  State<_EditFigure> createState() => _EditFigureState();
}

class _EditFigureState extends State<_EditFigure> {
  late final caption = TextEditingController(text: widget.data['text']);
  late String position = widget.data['caption_position'] ?? 'below';
  late String alignment = widget.data['caption_alignment'] ?? 'center';
  late final quadratic = widget.data['figure'] == 'quadratic';
  late final fields = [
    for (final v in (quadratic ? widget.data['coefficients'] as List : _labels(widget.data)))
      TextEditingController(text: v.toString()),
  ];
  String? error;
  @override
  void dispose() {
    caption.dispose();
    for (final f in fields) {
      f.dispose();
    }
    super.dispose();
  }

  void _apply() {
    final values = [for (final f in fields) f.text.trim()];
    final abc = values.map(double.tryParse).toList();
    if (values.any((v) => v.isEmpty) ||
        quadratic &&
            (abc.any((n) => n == null || !n.isFinite || n.abs() > 10000) ||
                abc.first!.abs() < .001)) {
      setState(() => error = quadratic ? '请检查三个系数，a 不能为零' : '请补齐标注');
      return;
    }
    Navigator.pop(context, {
      ...widget.data,
      'text': caption.text,
      'caption_position': position,
      'caption_alignment': alignment,
      if (quadratic)
        'coefficients': abc
      else ...{
        'labels': values.take(widget.data['labels'].length as int).toList(),
        if (widget.data['routes'] != null)
          'routes': values.skip(widget.data['labels'].length as int).toList(),
      },
    });
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
    child: ListView(
      shrinkWrap: true,
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
      children: [
        Row(
          children: [
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('取消')),
            const Expanded(
              child: Text(
                '编辑图解',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
              ),
            ),
            TextButton(onPressed: _apply, child: const Text('完成')),
          ],
        ),
        TextField(
          controller: caption,
          maxLength: 160,
          decoration: const InputDecoration(labelText: '图注', counterText: ''),
        ),
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final item in const [('above', '图上方'), ('below', '图下方')])
                  TextButton(
                    onPressed: () => setState(() => position = item.$1),
                    style: TextButton.styleFrom(
                      foregroundColor: position == item.$1
                          ? const Color(0xff096af0)
                          : Colors.black87,
                    ),
                    child: Text(item.$2),
                  ),
              ],
            ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final item in const [
                  ('left', '图注左对齐', Icons.format_align_left),
                  ('center', '图注居中', Icons.format_align_center),
                  ('right', '图注右对齐', Icons.format_align_right),
                ])
                  IconButton(
                    tooltip: item.$2,
                    icon: Icon(item.$3, size: 20),
                    color: alignment == item.$1 ? const Color(0xff096af0) : Colors.black87,
                    onPressed: () => setState(() => alignment = item.$1),
                  ),
              ],
            ),
          ],
        ),
        if (quadratic)
          const Padding(padding: EdgeInsets.only(top: 14), child: Text('y = ax² + bx + c')),
        for (int i = 0; i < fields.length; i++)
          TextField(
            controller: fields[i],
            maxLength: quadratic
                ? 16
                : widget.data['figure'] == 'lily'
                ? 6
                : 32,
            keyboardType: quadratic
                ? const TextInputType.numberWithOptions(signed: true, decimal: true)
                : TextInputType.text,
            decoration: InputDecoration(
              labelText: quadratic
                  ? 'abc'[i]
                  : i < (widget.data['labels'].length as int)
                  ? '标注 ${i + 1}'
                  : '分支 ${i + 1 - (widget.data['labels'].length as int)}',
              counterText: '',
            ),
          ),
        if (error != null) Text(error!, style: const TextStyle(color: noteEditorDanger)),
      ],
    ),
  );
}
