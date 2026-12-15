import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';

/// Each scene has a readable resting pose, a short action, then a longer hold.
enum PiScene { setClock, reconnect, paperJam }

class PiPixelScene extends StatefulWidget {
  const PiPixelScene(this.scene, {super.key});
  final PiScene scene;
  @override
  State<PiPixelScene> createState() => _PiPixelSceneState();
}

class _PiPixelSceneState extends State<PiPixelScene>
    with WidgetsBindingObserver {
  Timer? _timer;
  int _frame = 0;
  bool _enabled = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _enabled =
        TickerMode.valuesOf(context).enabled &&
        !MediaQuery.disableAnimationsOf(context) &&
        !MediaQuery.accessibleNavigationOf(context);
    _run(WidgetsBinding.instance.lifecycleState);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) => _run(state);
  void _run(AppLifecycleState? state) {
    _timer?.cancel();
    if (!_enabled || (state != null && state != AppLifecycleState.resumed)) {
      return;
    }
    // Only invalidate when the pixel pose changes. No continuous vsync loop.
    const holds = [1200, 160, 170, 270, 140, 720, 210];
    void advance() {
      setState(() => _frame = (_frame + 1) % holds.length);
      _timer = Timer(Duration(milliseconds: holds[_frame]), advance);
    }

    _timer = Timer(Duration(milliseconds: holds[_frame]), advance);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final width = switch (widget.scene) {
      PiScene.reconnect => 280.0,
      PiScene.setClock => 320.0,
      PiScene.paperJam => 320.0,
    };
    return RepaintBoundary(
      child: CustomPaint(
        size: Size(width, width * .72),
        painter: _Pixels(widget.scene, _enabled ? _frame : 0),
      ),
    );
  }
}

/// Integer grid with stepped silhouettes. Hands, props, feet and eyes move
/// independently so contact points remain fixed during a reach or a pull.
class _Pixels extends CustomPainter {
  const _Pixels(this.scene, this.frame);
  final PiScene scene;
  final int frame;
  static const ink = Color(0xff211e1e),
      cream = Color(0xfffff9f0),
      blue = Color(0xff8ac5e8),
      light = Color(0xffcae6f4),
      gold = Color(0xffffd05d),
      shadow = Color(0xffc7c3bf),
      white = Colors.white;

  @override
  bool shouldRepaint(_Pixels old) => old.frame != frame || old.scene != scene;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 100);
    if (scene == PiScene.reconnect) {
      canvas.translate(-8, -6);
      canvas.scale(1.16);
    }
    final brush = Paint()..isAntiAlias = false;
    void rect(int x, int y, int w, int h, Color color) {
      canvas.drawRect(
        Rect.fromLTWH(x.toDouble(), y.toDouble(), w.toDouble(), h.toDouble()),
        brush..color = color,
      );
    }

    void box(int x, int y, int w, int h, Color color, [int edge = 2]) {
      rect(x + 1, y, w - 2, h, ink);
      rect(x, y + 1, w, h - 2, ink);
      rect(x + edge, y + edge, w - edge * 2, h - edge * 2, color);
    }

    void oval(int x, int y, int rx, int ry, Color color) {
      for (int i = -ry; i <= ry; i++) {
        final r = (rx * math.sqrt(1 - i * i / ((ry + .2) * (ry + .2)))).round();
        rect(x - r, y + i, 2 * r + 1, 1, color);
      }
    }

    void disc(int x, int y, int r, Color color) {
      oval(x, y, r, r, ink);
      oval(x, y, r - 2, r - 2, color);
    }

    void line(int x, int y, int u, int v, Color color, [int w = 2]) {
      final n = math.max(1, math.max((x - u).abs(), (y - v).abs()));
      for (int i = 0; i <= n; i++) {
        rect(
          x + ((u - x) * i / n).round(),
          y + ((v - y) * i / n).round(),
          w,
          w,
          color,
        );
      }
    }

    final effort = const [0, -1, 2, 4, 2, 0, 0][frame];
    final blink = frame == 6;
    final strain = frame == 3;
    final done = frame == 5;
    void mascot(int x, int ground, {int lean = 0, int look = 0}) {
      oval(x, ground, 23, 1, shadow);
      // Follow the original π silhouette from the flat crown over the
      // shoulder to the foot and back up to the shallow central arch.
      // Each pair is (half-width, row). The feet share the body outline.
      const steps = [
        (4, 0),
        (5, 1),
        (6, 2),
        (7, 4),
        (14, 9),
        (16, 10),
        (17, 12),
        (19, 13),
        (21, 17),
        (23, 19),
        (24, 21),
        (26, 23),
        (25, 31),
        (23, 33),
        (20, 35),
        (19, 37),
        (17, 39),
        (15, 41),
        (7, 42),
        (6, 41),
        (0, 39),
      ];
      final top = ground - 43 + (effort / 2).round();
      // Move each step as a unit so a lean cannot introduce diagonal spikes.
      List<Offset> sideOutline(int side) {
        final points = <Offset>[];
        var previous = (x + lean).toDouble();
        for (final (radius, row) in steps) {
          final dy = top + ((ground - 1 - top) * row / 42).roundToDouble();
          points.add(Offset(previous, dy));
          previous =
              x + side * radius + (lean * (42 - row) / 42).roundToDouble();
          points.add(Offset(previous, dy));
        }
        return points;
      }

      final body = Path()
        ..addPolygon([...sideOutline(1), ...sideOutline(-1).reversed], true);
      canvas.drawPath(body, brush..color = cream);
      canvas.drawPath(
        body,
        Paint()
          ..isAntiAlias = false
          ..color = ink
          ..style = PaintingStyle.stroke
          ..strokeJoin = StrokeJoin.round
          ..strokeWidth = 2,
      );

      final cx = x + look + (lean * .5).round();
      // Keep the eyes clear of the raised hand during the strongest pull.
      final cy = scene == PiScene.paperJam
          ? top + 18 - math.max<int>(0, effort)
          : top + 19;
      final eyes = Paint()..color = ink;
      for (final side in [-1, 1]) {
        final ex = cx + side * 6;
        if (blink) {
          rect(ex - 2, cy, 5, 2, ink);
        } else if (strain && scene != PiScene.setClock) {
          line(ex + side * 2, cy - 2, ex - side * 2, cy, ink);
          line(ex - side * 2, cy, ex + side * 2, cy + 2, ink);
        } else if (done && scene == PiScene.setClock) {
          line(ex - 2, cy, ex, cy - 2, ink);
          line(ex, cy - 2, ex + 2, cy, ink);
        } else {
          canvas.drawRRect(
            RRect.fromRectAndRadius(
              Rect.fromCenter(
                center: Offset(ex.toDouble(), cy.toDouble()),
                width: 3.2,
                height: 6.6,
              ),
              const Radius.circular(1.6),
            ),
            eyes,
          );
        }
      }
    }

    switch (scene) {
      case PiScene.setClock:
        final hand = const [0, 4, 12, 18, 13, 2, 0][frame];
        mascot(30, 65, lean: 2 + effort, look: 2);
        disc(17, 51, 5, cream);
        final hx = 49 + hand, hy = 41 - hand;
        oval(74, 66, 22, 1, shadow);
        for (final side in [-1, 1]) {
          box(71 + side * 13, 59, 8, 8, blue);
          disc(74 + side * 15, 31, 7, gold);
        }
        box(71, 25, 6, 6, blue, 1);
        box(68, 21, 13, 6, gold, 1);
        for (int i = 0; i < 3; i++) {
          rect(70 + 3 * i + (frame == 3 ? 1 : 0), 22, 1, 4, white);
        }
        disc(74, 46, 19, blue);
        oval(74, 46, 15, 15, ink);
        oval(74, 46, 14, 14, white);
        for (final side in [-1, 1]) {
          rect(74 + side * 12, 45, 1, 3, ink);
          rect(73, 46 + side * 12, 3, 1, ink);
        }
        line(73, 45, 65, 45, ink, 3);
        line(73, 45, 73 + (strain ? 3 : 0), 36, ink, 3);
        // The hand winds the clock in front of the bell.
        if (hand >= 12) {
          line(45, 34, hx - 1, hy - 3, ink, 7);
          line(47, 36, hx + 1, hy - 1, cream, 3);
        }
        disc(hx + 2, hy, 5, cream);
        if (strain || frame == 4 || done) {
          line(80, 14, 81, 9, gold);
          line(85, 16, 88, 12, gold);
          line(89, 20, 93, 18, gold);
        }
      case PiScene.reconnect:
        mascot(50, 63);
        final d = const [7, 9, 5, 1, 4, 10, 8][frame];
        for (final side in [-1, 1]) {
          final x = 50 + side * (d + 14), y = 49 + effort;
          for (final w in [7, 3]) {
            final c = w == 7 ? ink : blue;
            line(
              x - w ~/ 2,
              y - w ~/ 2,
              50 + side * 29 - w ~/ 2,
              60 - w ~/ 2,
              c,
              w,
            );
            line(
              50 + side * 29 - w ~/ 2,
              60 - w ~/ 2,
              50 + side * 35 - w ~/ 2,
              56 - w ~/ 2,
              c,
              w,
            );
          }
          disc(x, y, 6, cream);
        }
        for (final y in [47, 51]) {
          box(49 - d, y + effort, 5, 3, gold, 1);
        }
        box(39 - d, 44 + effort, 11, 11, light);
        box(50 + d, 44 + effort, 12, 11, blue);
        for (final col in [53, 57]) {
          rect(col + d, 47 + effort, 2, 5, ink);
        }
        if (strain || frame == 4) {
          for (final x in [44, 54]) {
            line(x, 59, x + 2, 61, gold);
            line(x + 2, 61, x - 1, 65, gold);
          }
        }
      case PiScene.paperJam:
        mascot(72, 63, lean: effort * 2 - 4, look: -2);
        oval(25, 64, 23, 1, shadow);
        box(8, 58, 8, 6, blue);
        box(35, 58, 8, 6, blue);
        box(10, 27, 30, 12, blue);
        box(13, 15 + effort, 24, 21, white);
        box(3, 32, 45, 29, light);
        rect(5, 37, 41, 2, white);
        disc(40, 39, 3, gold);
        rect(13, 44, 31, 11, ink);
        final end = 55 + effort * 2;
        for (int x = 15; x < end; x++) {
          final sag = (math.sin(math.pi * (x - 15) / (end - 15)) * (6 - effort))
              .round();
          rect(x, 45 + sag, 1, 11, ink);
          rect(x, 47 + sag, 1, 7, white);
        }
        disc(end, 46, 4, cream);
        disc(end + 3, 54, 4, cream);
        if (strain || frame == 4) {
          line(86, 16, 90, 10, ink, 5);
          line(87, 16, 91, 10, blue, 3);
        }
    }
  }
}
