import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../../widgets/pi_activity.dart';
import '../../widgets/pi_mascot.dart';
import 'schedule_controls.dart';

class ScheduleArt extends StatelessWidget {
  const ScheduleArt.clock(
    this.minute, {
    super.key,
    this.paused = false,
    this.large = false,
  }) : kind = 0;
  const ScheduleArt.report({super.key})
    : kind = 1,
      minute = 0,
      paused = false,
      large = false;
  const ScheduleArt.sleep({super.key})
    : kind = 2,
      minute = 540,
      paused = false,
      large = false;
  const ScheduleArt.addFile({super.key})
    : kind = 3,
      minute = 0,
      paused = false,
      large = false;
  final int minute, kind;
  final bool paused, large;
  @override
  Widget build(BuildContext context) {
    final wide = ScheduleLayout(context).tablet;
    if (kind == 2) {
      // The home mascot includes clear space on both sides of its frame.
      // Anchor its feet and the clock to the same baseline.
      const body = 146.0;
      return SizedBox(
        width: wide ? 230 : 164,
        height: wide ? 174 : 124,
        child: FittedBox(
          child: SizedBox(
            width: 232,
            height: 176,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                const Positioned(
                  left: 81 - body * 384 / 286,
                  bottom: 0,
                  child: ExcludeSemantics(
                    child: IgnorePointer(
                      child: PiMascot(
                        homeWidth: body,
                        activity: PiActivity(pose: PiPose.sleep),
                      ),
                    ),
                  ),
                ),
                Positioned(
                  right: 0,
                  bottom: 1,
                  child: CustomPaint(
                    size: const Size.square(85),
                    painter: _Art(this),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }
    final size = switch (kind) {
      0 => Size.square(large ? (wide ? 76 : 58) : (wide ? 54 : 40)),
      3 => Size.square(wide ? 68 : 56),
      _ => Size.square(wide ? 45 : 33),
    };
    return SizedBox.fromSize(
      size: size,
      child: CustomPaint(painter: _Art(this)),
    );
  }
}

class _Art extends CustomPainter {
  const _Art(this.art);
  final ScheduleArt art;
  @override
  bool shouldRepaint(_Art old) =>
      old.art.minute != art.minute ||
      old.art.paused != art.paused ||
      old.art.kind != art.kind;
  @override
  void paint(Canvas c, Size size) {
    const ink = Color(0xff211f20), cream = Color(0xfffff9ef);
    final blue = art.paused ? const Color(0xffbbbbbb) : const Color(0xff91c8ed);
    final gold = art.paused ? const Color(0xffdddddd) : const Color(0xffffce78);
    Paint line(double w) => Paint()
      ..style = PaintingStyle.stroke
      ..color = ink
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..strokeWidth = w * (art.kind == 2 ? 1 : .84);
    void shape(Path p, Color color, [double width = 1.25]) {
      c.drawPath(p, Paint()..color = color);
      c.drawPath(p, line(width));
    }

    if (art.kind == 3) {
      c.scale(size.width / 48);
      // A folded sheet peeks out of an open folder.
      shape(
        Path()
          ..moveTo(3, 36)
          ..lineTo(2, 12)
          ..quadraticBezierTo(2, 9, 5, 9)
          ..lineTo(14, 9)
          ..lineTo(18, 13)
          ..lineTo(38, 13)
          ..quadraticBezierTo(41, 13, 41, 16)
          ..lineTo(41, 37)
          ..close(),
        const Color(0xff659dc9),
      );
      c.save();
      c.translate(9, 7);
      c.rotate(-.12);
      shape(
        Path()
          ..moveTo(0, 24)
          ..lineTo(0, 2)
          ..quadraticBezierTo(0, 0, 2, 0)
          ..lineTo(19, 0)
          ..lineTo(25, 6)
          ..lineTo(25, 24)
          ..close(),
        cream,
      );
      shape(
        Path()
          ..moveTo(19, 0)
          ..lineTo(19, 6)
          ..lineTo(25, 6)
          ..close(),
        gold,
      );
      c.drawLine(const Offset(5, 7), const Offset(14, 7), line(1));
      c.drawLine(const Offset(5, 11), const Offset(19, 11), line(1));
      c.restore();
      shape(
        Path()
          ..moveTo(3, 36)
          ..lineTo(5, 23)
          ..quadraticBezierTo(5.5, 20, 9, 20)
          ..lineTo(42, 20)
          ..quadraticBezierTo(45, 20, 44.5, 23)
          ..lineTo(42, 36)
          ..quadraticBezierTo(41.5, 39, 38, 39)
          ..lineTo(6, 39)
          ..quadraticBezierTo(2.5, 39, 3, 36)
          ..close(),
        blue,
      );
      shape(
        Path()
          ..addOval(Rect.fromCircle(center: const Offset(38, 36), radius: 8)),
        gold,
      );
      c.drawLine(const Offset(34.5, 36), const Offset(41.5, 36), line(1.7));
      c.drawLine(const Offset(38, 32.5), const Offset(38, 39.5), line(1.7));
      return;
    }
    if (art.kind == 1) {
      c.scale(size.width / 32);
      shape(
        Path()
          ..moveTo(4, 6)
          ..lineTo(9, 1)
          ..lineTo(22, 1)
          ..lineTo(28, 7)
          ..lineTo(28, 29)
          ..quadraticBezierTo(28, 31, 26, 31)
          ..lineTo(6, 31)
          ..quadraticBezierTo(4, 31, 4, 29)
          ..close(),
        cream,
      );
      shape(
        Path()
          ..moveTo(22, 1)
          ..lineTo(22, 7)
          ..lineTo(28, 7)
          ..close(),
        gold,
      );
      for (int i = 0; i < 3; i++) {
        c.drawRect(
          Rect.fromLTWH(9 + i * 5, 15 - i * 3, 3.5, 5 + i * 3),
          Paint()..color = blue,
        );
      }
      c.drawLine(const Offset(9, 24), const Offset(23, 24), line(.8));
      c.drawLine(const Offset(9, 27), const Offset(16, 27), line(.8));
      return;
    }
    c.scale(size.width / 40);
    for (final side in [-1.0, 1.0]) {
      c.save();
      c.translate(20, 21);
      c.scale(side, 1);
      shape(
        Path()
          ..moveTo(7, 13)
          ..lineTo(10, 11)
          ..lineTo(13, 17)
          ..quadraticBezierTo(13, 20, 10, 18)
          ..close(),
        gold,
      );
      shape(
        Path()
          ..moveTo(5, -17)
          ..cubicTo(10, -25, 21, -16, 16, -10)
          ..close(),
        gold,
      );
      c.restore();
    }
    c.drawLine(const Offset(20, 3), const Offset(20, 6), line(2));
    c.drawLine(const Offset(19, 3), const Offset(21, 3), line(2));
    const mid = Offset(20, 21);
    shape(Path()..addOval(Rect.fromCircle(center: mid, radius: 16.7)), blue);
    shape(
      Path()..addOval(Rect.fromCircle(center: mid, radius: 14)),
      art.paused ? const Color(0xffeeeeee) : cream,
      1,
    );
    for (var i = 0; i < 12; i++) {
      final tick = Offset.fromDirection(i * math.pi / 6);
      c.drawLine(
        mid + tick * 12,
        mid + tick * 13,
        line(.6)..color = const Color(0xffb5aa9e),
      );
    }
    for (final (angle, length) in [
      (art.minute / 720, 9.0),
      (art.minute / 60, 11.7),
    ]) {
      c.drawLine(
        mid,
        mid + Offset.fromDirection((angle - .25) * 2 * math.pi, length),
        line(1.85),
      );
    }
    c.drawCircle(mid, 1.55, Paint()..color = ink);
  }
}
