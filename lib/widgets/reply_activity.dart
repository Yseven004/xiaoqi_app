import 'dart:math' as math;
import 'package:flutter/material.dart';

enum ReplyActivity {
  thinking(90),
  searching(75),
  reading(75),
  writing(75),
  tool(0),
  code(50);

  const ReplyActivity(this.frames);
  final int frames;
}

ReplyActivity? replyActivity(String phase, String text) {
  if (text.contains('处理任务')) return null;
  return switch (phase) {
    'searching' => ReplyActivity.searching,
    'reading_web' || 'reading_material' => ReplyActivity.reading,
    'writing_note' || 'generating_image' || 'answer' => ReplyActivity.writing,
    'using_tool' || 'using_skill' || 'using_mcp' => ReplyActivity.tool,
    'executing' => ReplyActivity.code,
    _ => switch (text) {
      '我在思考' || '正在思考' => ReplyActivity.thinking,
      '我在搜索资料' || '我在搜索网页' => ReplyActivity.searching,
      '我在阅读网页' || '我在查看附件' => ReplyActivity.reading,
      '我在整理笔记' || '我在画图' || '我在写回复' => ReplyActivity.writing,
      '我在调用技能' || '我在使用工具' => ReplyActivity.tool,
      '我在运行代码' => ReplyActivity.code,
      _ => null,
    },
  };
}

class ReplyActivityIcon extends StatefulWidget {
  const ReplyActivityIcon(this.activity, {super.key, required this.color});
  final ReplyActivity activity;
  final Color color;
  @override
  State<ReplyActivityIcon> createState() => _ReplyActivityIconState();
}

class _ReplyActivityIconState extends State<ReplyActivityIcon>
    with SingleTickerProviderStateMixin {
  late final _clock = AnimationController(vsync: this);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncClock();
  }

  @override
  void didUpdateWidget(ReplyActivityIcon oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.activity != oldWidget.activity) _syncClock();
  }

  void _syncClock() {
    _clock.reset();
    final frames = widget.activity.frames;
    if (frames > 0 && !MediaQuery.disableAnimationsOf(context)) {
      _clock.repeat(
        period: Duration(microseconds: (frames * 1000000 / 30).round()),
      );
    }
  }

  @override
  void dispose() {
    _clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: CustomPaint(
      size: const Size.square(16),
      painter: _ActivityPainter(
        widget.activity,
        widget.color,
        Theme.of(context).colorScheme.surface,
        _clock,
      ),
    ),
  );
}

// The approved icons share a 24-unit coordinate space and a 30 fps timeline.
// Sample it continuously at the device refresh rate, without rebuilding text.
class _ActivityPainter extends CustomPainter {
  _ActivityPainter(this.activity, this.ink, this.background, this.clock)
    : super(repaint: clock);
  final ReplyActivity activity;
  final Color ink, background;
  final Animation<double> clock;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 24, size.height / 24);
    final draw = switch (activity) {
      ReplyActivity.thinking => think,
      ReplyActivity.searching => search,
      ReplyActivity.reading => readPage,
      ReplyActivity.writing => write,
      ReplyActivity.tool => useTool,
      ReplyActivity.code => runCode,
    };
    draw(canvas, ink, clock.value * activity.frames);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_ActivityPainter old) =>
      old.activity != activity ||
      old.ink != ink ||
      old.background != background ||
      old.clock != clock;

  double bound(double x) => x.clamp(0.0, 1.0);
  double amt(double t, double begin, double end) =>
      bound((t - begin) / (end - begin));
  double ease(double t, double a, double b) {
    final q = amt(t, a, b);
    return q * q * (3 - 2 * q);
  }

  double window(double t, double a, double b, double c, double d) =>
      ease(t, a, b) - ease(t, c, d);

  void pivot(Canvas c, double x, double y, double a, {double scale = 1}) {
    c.translate(x, y);
    c.rotate(a * math.pi / 180);
    c.scale(scale);
    c.translate(-x, -y);
  }

  Paint pen(Color color, [double width = 1.85, double alpha = 1]) => Paint()
    ..color = color.withValues(alpha: bound(alpha))
    ..style = PaintingStyle.stroke
    ..strokeWidth = width
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round;

  static final vcloud = Path()
    ..moveTo(8.6, 19.7)
    ..lineTo(13.4, 19.7)
    ..lineTo(14, 20.6)
    ..quadraticBezierTo(14.4, 21.2, 15.2, 21.2)
    ..lineTo(16.6, 21.2)
    ..quadraticBezierTo(18, 21.2, 18.2, 19.8)
    ..lineTo(18.35, 18.7)
    ..arcToPoint(
      const Offset(18.4, 11.1),
      radius: const Radius.elliptical(3.95, 3.95),
      rotation: 0,
      largeArc: false,
      clockwise: false,
    )
    ..arcToPoint(
      const Offset(14.35, 7),
      radius: const Radius.elliptical(4.65, 4.65),
      rotation: 0,
      largeArc: false,
      clockwise: false,
    )
    ..arcToPoint(
      const Offset(7.34, 7),
      radius: const Radius.elliptical(3.53, 3.53),
      rotation: 0,
      largeArc: false,
      clockwise: false,
    )
    ..arcToPoint(
      const Offset(3.7, 11.1),
      radius: const Radius.elliptical(4.62, 4.62),
      rotation: 0,
      largeArc: false,
      clockwise: false,
    )
    ..arcToPoint(
      const Offset(3.95, 18.7),
      radius: const Radius.elliptical(3.95, 3.95),
      rotation: 0,
      largeArc: false,
      clockwise: false,
    )
    ..lineTo(4.15, 19.8)
    ..quadraticBezierTo(4.36, 21.2, 5.7, 21.2)
    ..lineTo(7, 21.2)
    ..quadraticBezierTo(7.8, 21.2, 8.15, 20.6)
    ..close();
  static final vhandle = Path()
    ..moveTo(16.38, 16.38)
    ..lineTo(21.26, 21.26);
  static final vglint = Path()
    ..moveTo(6.39, 9.38)
    ..arcToPoint(
      const Offset(9.6, 6.31),
      radius: const Radius.elliptical(4.33, 4.33),
      rotation: 0,
      largeArc: false,
      clockwise: true,
    );
  static final vleft = Path()
    ..moveTo(12, 6.32)
    ..cubicTo(9.4, 4.24, 5.32, 4.14, 2.51, 5.65)
    ..quadraticBezierTo(2, 5.93, 2, 6.58)
    ..lineTo(2, 18.1)
    ..quadraticBezierTo(2, 19.34, 3.13, 18.81)
    ..cubicTo(6.01, 17.54, 9.33, 17.74, 12, 19.56)
    ..close();
  static final vright = Path()
    ..moveTo(12, 6.32)
    ..cubicTo(14.6, 4.24, 18.68, 4.14, 21.49, 5.65)
    ..quadraticBezierTo(22, 5.93, 22, 6.58)
    ..lineTo(22, 18.1)
    ..quadraticBezierTo(22, 19.34, 20.87, 18.81)
    ..cubicTo(17.99, 17.54, 14.67, 17.74, 12, 19.56);
  static final vink = Path()
    ..moveTo(1.7, 20.35)
    ..cubicTo(4.35, 18, 5.32, 22.4, 8.4, 20.64);
  static final vpencil = Path()
    ..moveTo(8.4, 20.64)
    ..lineTo(9.27, 15.12)
    ..lineTo(17.57, 3.72)
    ..quadraticBezierTo(18.66, 2.21, 20.12, 3.25)
    ..lineTo(21.78, 4.49)
    ..quadraticBezierTo(23.2, 5.52, 22.09, 7.05)
    ..lineTo(13.82, 18.47)
    ..close()
    ..moveTo(9.27, 15.12)
    ..lineTo(13.82, 18.47)
    ..moveTo(15.7, 6.24)
    ..lineTo(20.22, 9.58);
  static final vwrench = Path()
    ..moveTo(15.96, 2.42)
    ..arcToPoint(
      const Offset(9.9, 9.82),
      radius: const Radius.elliptical(6.04, 6.04),
      rotation: 0,
      largeArc: false,
      clockwise: false,
    )
    ..lineTo(3.51, 16.18)
    ..arcToPoint(
      const Offset(7.9, 20.57),
      radius: const Radius.elliptical(3.1, 3.1),
      rotation: 0,
      largeArc: false,
      clockwise: false,
    )
    ..lineTo(14.27, 14.18)
    ..arcToPoint(
      const Offset(21.48, 6.39),
      radius: const Radius.elliptical(6.04, 6.04),
      rotation: 0,
      largeArc: false,
      clockwise: false,
    )
    ..lineTo(17.72, 10.07)
    ..lineTo(14.01, 6.38)
    ..lineTo(17.72, 2.67)
    ..quadraticBezierTo(16.81, 2.4, 15.96, 2.42)
    ..close();
  static final vprompt = Path()
    ..moveTo(6.38, 9.31)
    ..lineTo(9.43, 12.11)
    ..lineTo(6.38, 14.95);
  static final vcursor = Path()
    ..moveTo(12.71, 15.04)
    ..lineTo(17.47, 15.04);

  void think(Canvas c, Color color, double f) {
    final look = window(f, 21, 34, 63, 77);
    final blink = window(f, 12, 14, 15, 18);
    final nod = math.sin(look * math.pi / 2);
    c.save();
    c.translate(0, .42 * blink - .38 * nod);
    pivot(c, 11.05, 17, -4.4 * look);
    c.drawPath(vcloud, pen(color));
    for (final x in [8.45, 13.70]) {
      c.save();
      c.translate(x + 1.05 * look, 13.05 - 1.08 * look);
      c.scale(1 + .44 * blink, 1 - .77 * blink);
      c.drawLine(Offset(0, -.95), Offset(0, .95), pen(color, 2.05));
      c.restore();
    }
    c.restore();
    void ray(Offset origin, Offset end, double v) {
      final light = 1 - window(v, 2, 12, 35, 41);
      if (light < .003) return;
      final pop = window(v, 36, 40, 40, 48);
      final dir = end - origin;
      final start = origin + dir * ((1 - light) * .32 + pop * .19);
      c.drawLine(
        start,
        start + dir * (.04 + .96 * light + pop * .14),
        pen(color, 1.85, light),
      );
    }

    ray(Offset(18.05, 4.12), Offset(19.12, 2.16), f);
    ray(Offset(20.47, 6.2), Offset(22.28, 5.03), f - 4);
  }

  void search(Canvas c, Color color, double f) {
    final drift = window(f, 3, 16, 18, 34);
    final arc = window(f, 18, 34, 44, 65);
    final resolve = window(f, 33, 39, 42, 53);
    final dx = -1.77 * drift + 1.36 * arc;
    final dy =
        .73 * drift -
        .79 * arc -
        1.17 * math.sin(math.pi * ease(f, 18, 34)) +
        .84 * math.sin(math.pi * ease(f, 44, 65));
    final zoom = 1 - .087 * window(f, 4, 18, 44, 64) + .11 * resolve;
    c.save();
    c.translate(dx, dy);
    pivot(c, 10.5, 10.5, 4 * drift - 5.5 * arc + 2.3 * resolve, scale: zoom);
    c.drawPath(vhandle, pen(color, 2.5 / zoom));
    c.drawCircle(Offset(10.5, 10.5), 7.95, pen(color, 1.85 / zoom));
    pivot(c, 10.5, 10.5, -7 * drift + 18 * arc - 6 * resolve);
    c.drawPath(vglint, pen(color, 1.60 / zoom));
    c.restore();
  }

  void readPage(Canvas c, Color color, double f) {
    c.drawPath(vleft, pen(color));
    c.drawPath(vright, pen(color));
    final u = .35 * ease(f, 12, 47) + .65 * amt(f, 12, 47);
    if (u <= 0 || u >= 1) return;
    final angle = math.pi * u;
    final lift = math.sin(angle);
    final side = math.cos(angle);
    final bend = math.sin(2 * angle);
    final x = 12 + 10 * side;
    final y = 5.65 - 3.28 * lift;
    final bottom = y + 13.16;
    final leaf = Path()
      ..moveTo(12, 6.32)
      ..cubicTo(
        12 + 2.6 * side + 1.95 * lift,
        4.24 - 1.38 * lift,
        12 + 6.68 * side + 1.06 * lift,
        4.14 - 2.34 * lift,
        x - .51 * side,
        y,
      )
      ..quadraticBezierTo(x, y + .28, x, y + .93)
      ..cubicTo(
        x - 1.15 * lift + 1 * bend,
        y + 4.73,
        x - 1.33 * lift,
        y + 9.21,
        x,
        y + 12.45,
      )
      ..quadraticBezierTo(x, y + 13.69, x - 1.13 * side, bottom)
      ..cubicTo(
        12 + 5.99 * side + 1.3 * lift,
        17.54 - 2.66 * lift,
        12 + 2.67 * side + 1.48 * lift,
        17.74 - 1.35 * lift,
        12,
        19.56,
      )
      ..close();
    final fade = window(u, 0, .085, .915, 1);
    c.saveLayer(
      const Rect.fromLTRB(-1, -1, 25, 25),
      Paint()..color = Colors.white.withValues(alpha: fade),
    );
    c.drawPath(leaf, Paint()..color = background);
    c.drawPath(leaf, pen(color, 1.85 - .23 * lift));
    c.restore();
  }

  void write(Canvas c, Color color, double f) {
    // The nib follows the actual cubic. Retract only during the pen-up return.
    final pick = ease(f, 4, 22);
    final ink = (1 - pick) + ease(f, 26, 58);
    final lift = window(f, 3, 10, 15, 25);
    final opacity = 1 - window(f, 6, 16, 25, 30);
    const a = Offset(1.7, 20.35),
        b = Offset(4.35, 18),
        d = Offset(5.32, 22.4),
        e = Offset(8.4, 20.64);
    Offset p(Offset x, Offset y) => Offset.lerp(x, y, ink)!;
    final ab = p(a, b), bc = p(b, d), de = p(d, e);
    final abc = p(ab, bc), bcd = p(bc, de);
    final tip = p(abc, bcd);
    if (opacity > 0) {
      final trail = f < 26
          ? vink
          : (Path()
              ..moveTo(a.dx, a.dy)
              ..cubicTo(ab.dx, ab.dy, abc.dx, abc.dy, tip.dx, tip.dy));
      c.drawPath(trail, pen(color, 1.7, opacity));
    }
    final angle =
        (3.55 * lift +
        4 * math.sin(ink * math.pi * 2) * window(f, 26, 30, 51, 58) +
        2.8 * math.sin(ink * math.pi));
    c.save();
    c.translate(tip.dx - e.dx, tip.dy - e.dy - 1.6 * lift);
    pivot(c, e.dx, e.dy, angle);
    c.drawPath(vpencil, pen(color));
    c.restore();
  }

  void useTool(Canvas c, Color color, double f) {
    c.drawPath(vwrench, pen(color));
    c.drawCircle(Offset(5.91, 18.12), 1, Paint()..color = color);
  }

  void runCode(Canvas c, Color color, double f) {
    final shell = RRect.fromRectAndRadius(
      const Rect.fromLTWH(2.05, 4.1, 19.9, 15.8),
      const Radius.circular(3.5),
    );
    c.drawRRect(shell, pen(color));
    c.save();
    c.clipRect(const Rect.fromLTRB(4.2, 6.1, 19.8, 17.9));
    void prompt(double y, double alpha, double blink) {
      c.save();
      c.translate(0, y);
      c.drawPath(vprompt, pen(color, 1.85, alpha));
      if (blink > .01) c.drawPath(vcursor, pen(color, 1.85, alpha * blink));
      c.restore();
    }

    void bar(
      double y, [
      double length = 1,
      double indent = 0,
      double opacity = 1,
    ]) {
      if (length <= 0 || opacity <= 0) return;
      final ink = pen(color, 1.72, opacity);
      c.drawLine(
        Offset(6.38 + indent, y),
        Offset(6.38 + indent + length * (11.09 - indent), y),
        ink,
      );
    }

    if (f < 33) {
      final blink =
          1 - window(f, 18, 20, 20.8, 22) - window(f, 22.7, 24, 25, 27);
      prompt(0, 1, blink);
    } else if (f < 36) {
      final u = amt(f, 33, 35);
      final off = 5.78 * u * u * (3 - 2 * u);
      prompt(-off, 1 - ease(f, 34, 35.1), 1);
      bar(18.06 - off, amt(f, 33, 34.05));
      bar(22.71 - off, .33 * amt(f, 34, 35));
      bar(15.04 - off - 1.65 * ease(f, 34, 35), 1, 6.33, ease(f, 34, 35));
    } else if (f < 41) {
      final d = 4.68 * ease(f, 36.2, 39.3);
      bar(7.6 - d, 1, 6.33);
      bar(12.23 - d);
      bar(16.81 - d);
      bar(21.49 - d, amt(f, 38.6, 40.2));
    } else {
      final shift1 = 2.24 * ease(f, 40.4, 42.1);
      final shift2 = 9.15 * ease(f, 46.5, 50);
      final dy = shift1 + shift2;
      bar(7.56 - dy, 1, 0, 1 - ease(f, 40.5, 42));
      bar(12.15 - dy);
      bar(16.78 - dy);
      if (f >= 47) prompt(9.15 - shift2, ease(f, 46.8, 48.4), 1);
    }
    c.restore();
  }
}

class ReplyStatusHeader extends StatelessWidget {
  const ReplyStatusHeader({
    super.key,
    required this.text,
    this.animated = false,
    this.textOnly = false,
    this.phase = '',
    this.expanded,
  });

  final String text;
  final String phase;
  final bool animated;
  final bool textOnly;
  final bool? expanded;

  @override
  Widget build(BuildContext context) {
    final ink = Theme.of(context).colorScheme.onSurfaceVariant;
    final activity = animated && !textOnly ? replyActivity(phase, text) : null;
    final style = TextStyle(color: ink, fontSize: 14, height: 1.4);
    return ConstrainedBox(
      constraints: BoxConstraints(minHeight: expanded == null ? 34 : 44),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (activity != null) ...[
            ReplyActivityIcon(activity, color: ink),
            const SizedBox(width: 6),
          ],
          Flexible(
            child: animated && !MediaQuery.disableAnimationsOf(context)
                ? _ThinkingStatusText(text: text, style: style)
                : Text(
                    text,
                    style: style,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
          ),
          if (expanded != null)
            Icon(
              expanded! ? Icons.expand_more : Icons.chevron_right,
              size: 16,
              color: ink,
            ),
        ],
      ),
    );
  }
}

class _ThinkingStatusText extends StatefulWidget {
  const _ThinkingStatusText({required this.text, required this.style});

  final String text;
  final TextStyle style;

  @override
  State<_ThinkingStatusText> createState() => _ThinkingStatusTextState();
}

class _ThinkingStatusTextState extends State<_ThinkingStatusText>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 3),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.of(context).disableAnimations) {
      _controller.stop();
    } else if (!_controller.isAnimating) {
      _controller.repeat();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final em = MediaQuery.textScalerOf(
      context,
    ).scale(widget.style.fontSize ?? 14);
    final base = widget.style.color ?? const Color(0xFF777777);
    if (MediaQuery.of(context).disableAnimations) {
      return Text(
        widget.text,
        style: widget.style,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      );
    }
    final gleam = [
      for (var i = 0; i <= 12; i++)
        Color.lerp(base, Colors.white, .315 * (1 - math.cos(math.pi * i / 6)))!,
    ];
    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: _controller,
        child: Text(
          widget.text,
          style: widget.style.copyWith(color: Colors.white),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        builder: (context, child) => ShaderMask(
          blendMode: BlendMode.srcIn,
          shaderCallback: (bounds) {
            final width = math.max(1.0, bounds.width);
            final center =
                _controller.value * math.max(39.6 * em, width + 8.48 * em) -
                4.24 * em;
            final radius = 2.32 * em;
            return LinearGradient(
              begin: Alignment(2 * (center - radius) / width - 1, 0),
              end: Alignment(2 * (center + radius) / width - 1, 0),
              colors: gleam,
            ).createShader(bounds);
          },
          child: child,
        ),
      ),
    );
  }
}
