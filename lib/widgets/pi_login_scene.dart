import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

/// All light cues follow the same clock. Pause the sky while a login form or
/// another app covers it. Never use this clock to enable a login action.
class PiLoginScene extends StatefulWidget {
  const PiLoginScene({
    required this.paused,
    required this.inviteFocus,
    required this.onInvite,
    required this.onEmail,
    super.key,
  });

  final bool paused;
  final FocusNode inviteFocus;
  final VoidCallback onInvite;
  final VoidCallback onEmail;

  @override
  State<PiLoginScene> createState() => _PiLoginSceneState();
}

class _PiLoginSceneState extends State<PiLoginScene>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  final _motion = _SkyMotion();
  late final Ticker _ticker = createTicker(_tick);
  final List<ui.Image> _images = [];
  ui.FragmentShader? _shader;
  ui.Image? _icon;
  Duration _offset = Duration.zero;
  bool _started = false;
  bool _foreground = true;
  bool _reduce = false;
  bool _visible = true;
  int? _pointer;

  @override
  void initState() {
    super.initState();
    final binding = WidgetsBinding.instance;
    binding.addObserver(this);
    _foreground =
        binding.lifecycleState == null ||
        binding.lifecycleState == AppLifecycleState.resumed;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduce = MediaQuery.disableAnimationsOf(context);
    _visible = TickerMode.valuesOf(context).enabled;
    _sync();
  }

  @override
  void didUpdateWidget(PiLoginScene oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    _sync();
  }

  void _tick(Duration elapsed) => _motion.advance(_offset + elapsed);

  void _sync() {
    final play = _foreground && _visible && !widget.paused && !_reduce;
    if (play && !_started) {
      _started = true;
      unawaited(_load());
    }
    if (play && _shader != null) {
      if (!_ticker.isActive) _ticker.start();
    } else {
      _pointer = null;
      if (_ticker.isActive) {
        _offset = _motion.elapsed;
        _ticker.stop();
      }
      if (_reduce) {
        _offset = Duration.zero;
        _motion.reset();
      }
    }
  }

  Future<ui.Image> _decode(String file, {int? width}) async {
    final bytes = await rootBundle.load('assets/login/$file');
    final codec = await ui.instantiateImageCodec(
      bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes),
      targetWidth: width,
    );
    try {
      return (await codec.getNextFrame()).image;
    } finally {
      codec.dispose();
    }
  }

  Future<void> _load() async {
    ui.FragmentShader? shader;
    final images = <ui.Image>[];
    try {
      final program = await ui.FragmentProgram.fromAsset(
        'shaders/pi_login_sky.frag',
      );
      if (!mounted) return;
      shader = program.fragmentShader();
      for (final file in [
        'cloud_depth.webp',
        'cloud_mist.webp',
        'daylight.webp',
      ]) {
        final image = await _decode(file);
        images.add(image);
        if (!mounted) return;
        shader.setImageSampler(
          images.length - 1,
          image,
          filterQuality: FilterQuality.low,
        );
      }
      images.add(await _decode('pi_login_icon.jpg', width: 480));
      if (!mounted) return;
      setState(() {
        _images.addAll(images);
        _icon = images.last;
        _shader = shader;
      });
      images.clear();
      shader = null;
      _sync();
    } catch (error) {
      // The poster and native login controls are usable without GPU effects.
      debugPrint('π login scene unavailable: $error');
    } finally {
      shader?.dispose();
      for (final image in images) {
        image.dispose();
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _ticker.dispose();
    _motion.dispose();
    _shader?.dispose();
    for (final image in _images) {
      image.dispose();
    }
    super.dispose();
  }

  void _touch(PointerEvent event, Size size, {bool down = false}) {
    if (!_ticker.isActive) return;
    if (down && _pointer == null && event.buttons == 1) {
      _pointer = event.pointer;
    }
    if (_pointer != event.pointer) return;
    final p = event.localPosition;
    _motion.touch(
      Offset(p.dx * 390 / size.width, p.dy * 844 / size.height),
      down,
    );
  }

  void _release(PointerEvent event) {
    if (_pointer == event.pointer) _pointer = null;
  }

  Widget _poster(Size size) {
    // Use the same vertical crop as the shader, including on wider tablets.
    final crop = (.54 * size.height / math.max(1, size.width)).clamp(.47, 1.0);
    final height = size.height / crop;
    return ClipRect(
      child: OverflowBox(
        minHeight: height,
        maxHeight: height,
        alignment: const Alignment(0, 2 * 392 / 844 - 1),
        child: Image.asset('assets/login/cloud_opening.webp', fit: BoxFit.fill),
      ),
    );
  }

  Widget _sky(Size size) {
    final shader = _reduce ? null : _shader;
    return ExcludeSemantics(
      child: Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: (e) => _touch(e, size, down: true),
        onPointerMove: (e) => _touch(e, size),
        onPointerUp: _release,
        onPointerCancel: _release,
        child: RepaintBoundary(
          child: shader == null
              ? _poster(size)
              : CustomPaint(
                  painter: _CloudPainter(shader, _motion),
                  willChange: _ticker.isActive,
                ),
        ),
      ),
    );
  }

  Widget _appIcon(double side) {
    final icon = _reduce ? null : _icon;
    return Semantics(
      label: 'π',
      image: true,
      child: GestureDetector(
        onTap: icon == null ? null : _motion.wink,
        excludeFromSemantics: true,
        child: RepaintBoundary(
          child: Container(
            width: side,
            height: side,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(side * .23),
              boxShadow: const [
                BoxShadow(
                  color: Color(0x42205182),
                  offset: Offset(0, 8),
                  blurRadius: 15,
                ),
              ],
            ),
            clipBehavior: Clip.antiAlias,
            child: icon == null
                ? Image.asset(
                    'assets/login/pi_login_icon.jpg',
                    fit: BoxFit.cover,
                    alignment: Alignment.centerRight,
                    cacheWidth: 480,
                    excludeFromSemantics: true,
                  )
                : CustomPaint(painter: _CloudFace(_motion, icon)),
          ),
        ),
      ),
    );
  }

  Widget _controls(Size size) {
    final side = (size.shortestSide * .19).clamp(64.0, 96.0);
    final width = math.min(
      math.max(0.0, size.width - 40),
      (size.shortestSide * .64).clamp(244.0, 342.0),
    );
    final compact = size.height < 450;
    final bottom = compact ? 0.0 : (size.height * .058).clamp(28.0, 64.0);
    final group = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _appIcon(side),
        SizedBox(height: compact ? 17 : side * .46),
        _GlassInvite(
          width: width,
          focus: widget.inviteFocus,
          motion: _motion,
          onPressed: widget.onInvite,
        ),
        const SizedBox(height: 6),
        TextButton(
          onPressed: widget.onEmail,
          style: _buttonStyle(16.5, const Color(0xff164576)),
          child: const Text('用邮箱登录', textAlign: TextAlign.center),
        ),
      ],
    );
    return IgnorePointer(
      ignoring: widget.paused,
      child: AnimatedOpacity(
        opacity: widget.paused ? 0 : 1,
        duration: _reduce ? Duration.zero : const Duration(milliseconds: 160),
        curve: Curves.easeOut,
        child: SafeArea(
          minimum: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Center(
            child: SingleChildScrollView(
              hitTestBehavior: HitTestBehavior.deferToChild,
              padding: EdgeInsets.only(bottom: bottom),
              child: group,
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => Stack(
      fit: StackFit.expand,
      children: [_sky(constraints.biggest), _controls(constraints.biggest)],
    ),
  );
}

double _smooth(double from, double to, double x) {
  final v = ((x - from) / (to - from)).clamp(0.0, 1.0);
  return v * v * (3 - 2 * v);
}

double _pulse(double x, double a, double b, double c, double d) =>
    _smooth(a, b, x) * (1 - _smooth(c, d, x));

typedef _Touch = ({Offset at, double when, bool tap});

class _SkyMotion extends ChangeNotifier {
  Duration elapsed = Duration.zero;
  final touches = <_Touch>[];
  double _winkAt = -2;
  double get now => elapsed.inMicroseconds / Duration.microsecondsPerSecond;
  double get time => now % 20;
  double get sun {
    final t = time;
    final daylight =
        .96 * _pulse(t, 2.32, 6.93, 7.85, 11.97) +
        .74 * _pulse(t, 10.55, 14.55, 15.83, 19.7);
    var reveal = 0.0;
    for (final point in touches) {
      if ((point.at - const Offset(52, 120)).distance < 84) {
        reveal = math.max(reveal, _pulse(now - point.when, 0, .32, .6, 1.8));
      }
    }
    return daylight + (1 - daylight) * daylight * reveal * .74;
  }

  double get smile =>
      _pulse(time, 4.89, 5.61, 6.45, 7.21) +
      _pulse(time, 13.65, 14.21, 14.70, 15.28);
  double get closed {
    var blink = _pulse(now - _winkAt, .018, .105, .165, .32);
    for (final t in const [2.01, 4.16, 9.78, 10.06, 16.97, 19.21]) {
      blink = math.max(blink, _pulse(time - t, -.073, -.01, .04, .16));
    }
    return blink;
  }

  Offset get gaze {
    final a = time * math.pi / 10;
    var looking = Offset(1.15 * math.sin(a * 3) - .8, -1.45 * math.sin(2 * a));
    looking = Offset.lerp(
      looking,
      const Offset(-3.1, -1.65),
      _pulse(time, 4.04, 4.55, 7.03, 7.45) +
          _pulse(time, 12.6, 13.26, 15.24, 15.89),
    )!;
    if (touches.isNotEmpty) {
      final aim = touches.first.at - const Offset(195, 329);
      final direction = aim / math.sqrt(aim.distanceSquared + 2304);
      looking = Offset.lerp(
        looking,
        direction * 3.67,
        1 - _smooth(.18, .85, now - touches.first.when),
      )!;
    }
    return looking;
  }

  void advance(Duration position) {
    elapsed = position;
    touches.removeWhere((p) => now - p.when >= 2.65);
    notifyListeners();
  }

  void wink() => _winkAt = now;
  void touch(Offset at, bool tap) {
    if (!tap && touches.isNotEmpty) {
      final start = touches.first.at;
      final delta = at - start;
      if (delta.distance < 8) return;
      final count = (delta.distance / 28).ceil().clamp(1, 6);
      for (int i = 1; i < count; i++) {
        touches.insert(0, (
          at: start + delta * (i / count),
          when: now,
          tap: false,
        ));
      }
    }
    touches.insert(0, (at: at, when: now, tap: tap));
    if (touches.length > 6) touches.length = 6;
  }

  void reset() {
    elapsed = Duration.zero;
    touches.clear();
    _winkAt = -2;
  }
}

class _CloudPainter extends CustomPainter {
  _CloudPainter(this.shader, this.motion) : super(repaint: motion);
  final ui.FragmentShader shader;
  final _SkyMotion motion;

  @override
  void paint(Canvas canvas, Size size) {
    shader
      ..setFloat(0, size.width)
      ..setFloat(1, size.height)
      ..setFloat(2, motion.time)
      ..setFloat(3, motion.sun);
    for (int i = 0; i < 6; i++) {
      final base = 4 + i * 4;
      if (i >= motion.touches.length) {
        shader.setFloat(base + 3, 0);
        continue;
      }
      final touch = motion.touches[i];
      final age = motion.now - touch.when;
      final rise = 1 - math.exp(-age * 3.8);
      final spread = 17 + (touch.tap ? 61 : 33) * rise + age * 4;
      final strength =
          (touch.tap ? 1.16 : .53) *
          (1 - math.exp(-age * 16)) *
          (1 - _smooth(.37, 2.65, age)) *
          math.exp(-.18 * age);
      shader
        ..setFloat(base, touch.at.dx + age * 17)
        ..setFloat(base + 1, touch.at.dy - age * 6)
        ..setFloat(base + 2, spread)
        ..setFloat(base + 3, strength);
    }
    canvas.drawRect(Offset.zero & size, Paint()..shader = shader);
  }

  @override
  bool shouldRepaint(_CloudPainter oldDelegate) => oldDelegate.shader != shader;
}

// The watercolour artwork is drawn at the original right-hand crop. Only
// the two tiny brushstrokes move, so the paper and the tile never wobble.
class _CloudFace extends CustomPainter {
  _CloudFace(this.motion, this.icon) : super(repaint: motion);
  final _SkyMotion motion;
  final ui.Image icon;

  @override
  void paint(Canvas canvas, Size size) {
    final w = icon.width.toDouble(), h = icon.height.toDouble();
    final paint = Paint()..filterQuality = FilterQuality.low;
    final src = Rect.fromLTWH(w - h, 0, h, h);
    canvas.drawImageRect(icon, src, Offset.zero & size, paint);
    canvas.save();
    canvas.scale(size.width / 74);
    final gaze = motion.gaze;
    final smile = motion.smile;
    final close = motion.closed;
    const ink = Color(0xff5d596f);
    final pen = Paint()
      ..color = Color.lerp(ink, const Color(0xff988ba4), smile)!;
    for (final eye in const [Offset(37.8, 45.95), Offset(66.18, 43.61)]) {
      final paper = Rect.fromCenter(center: eye, width: 8.7, height: 11);
      canvas.drawImageRect(
        icon,
        Rect.fromLTWH(
          w - h + (paper.left - 9.5) * h / 74,
          paper.top * h / 74,
          paper.width * h / 74,
          paper.height * h / 74,
        ),
        paper,
        paint,
      );
      canvas.save();
      canvas.translate(
        eye.dx + gaze.dx * (1 - .63 * smile),
        eye.dy + gaze.dy - 1.1 * smile,
      );
      canvas.rotate(.19 * (1 - smile) * (1 - close));
      final rx = 2.56 + .41 * close;
      final ry = 4.35 - 3.54 * close;
      if (smile < 1) {
        canvas.drawOval(
          Rect.fromCenter(
            center: Offset.zero,
            width: 2 * rx,
            height: 2 * ry * (1 - smile),
          ),
          pen..style = PaintingStyle.fill,
        );
      }
      if (smile > 0) {
        final length = 4.61 * smile;
        canvas.drawPath(
          Path()
            ..moveTo(-length, smile)
            ..quadraticBezierTo(0, -2.75 * smile, length, smile),
          pen
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.92 * smile
            ..strokeCap = StrokeCap.round,
        );
      }
      canvas.restore();
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_CloudFace oldDelegate) => oldDelegate.icon != icon;
}

ButtonStyle _buttonStyle(double fontSize, Color ink) =>
    TextButton.styleFrom(
      minimumSize: const Size(48, 48),
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
      foregroundColor: ink,
      textStyle: TextStyle(
        fontSize: fontSize,
        fontFamily: 'NotoSansCJKSC',
        height: 1.37,
        letterSpacing: .22,
        fontWeight: FontWeight.w500,
      ),
      shape: const StadiumBorder(),
      splashFactory: NoSplash.splashFactory,
    ).copyWith(
      overlayColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.pressed)
            ? const Color(0x25ffffff)
            : Colors.transparent,
      ),
      side: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.focused)
            ? const BorderSide(color: Color(0xff24487c), width: 1.7)
            : BorderSide.none,
      ),
    );

class _GlassInvite extends StatelessWidget {
  const _GlassInvite({
    required this.width,
    required this.focus,
    required this.motion,
    required this.onPressed,
  });
  final double width;
  final FocusNode focus;
  final _SkyMotion motion;
  final VoidCallback onPressed;
  @override
  Widget build(BuildContext context) => CustomPaint(
    foregroundPainter: _GlassRim(motion),
    child: Container(
      width: width,
      constraints: const BoxConstraints(minHeight: 52),
      decoration: const ShapeDecoration(
        shape: StadiumBorder(),
        shadows: [
          BoxShadow(
            offset: Offset(0, 6),
            color: Color(0x1f215fa5),
            blurRadius: 15,
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(100),
        child: BackdropFilter(
          filter: ui.ImageFilter.blur(sigmaX: 5, sigmaY: 5),
          child: DecoratedBox(
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Color(0xafffffff),
                  Color(0x60f2faff),
                  Color(0x42edf6ff),
                  Color(0x49d7ecff),
                  Color(0x99ffffff),
                ],
                stops: [0, .13, .49, .83, 1],
              ),
            ),
            child: TextButton(
              focusNode: focus,
              onPressed: onPressed,
              style: _buttonStyle(17.3, const Color(0xff082d61)),
              child: const Text('输入邀请码', textAlign: TextAlign.center),
            ),
          ),
        ),
      ),
    ),
  );
}

class _GlassRim extends CustomPainter {
  _GlassRim(this.motion) : super(repaint: motion);
  final _SkyMotion motion;
  @override
  void paint(Canvas canvas, Size size) {
    final area = Offset.zero & size;
    final radius = size.height / 2;
    final shape = RRect.fromRectAndRadius(
      area.deflate(.66),
      Radius.circular(radius),
    );
    final edge = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.06
      ..shader = const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          Color(0xffffffff),
          Color(0xacffffff),
          Color(0xdcffffff),
          Color(0xffffffff),
        ],
      ).createShader(area);
    // A sliver of the sky is gathered by the inner bevel. Keep it strongest
    // on the two curved ends, well outside the text.
    canvas.save();
    canvas.clipRRect(shape);
    canvas.drawRRect(
      shape.deflate(1.15),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.1
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 1.8)
        ..shader = const LinearGradient(
          colors: [
            Color(0x96ffffff),
            Color(0x2affffff),
            Color(0x16ffffff),
            Color(0x3bffffff),
            Color(0x9dffffff),
          ],
          stops: [0, .11, .58, .91, 1],
        ).createShader(area),
    );
    canvas.restore();
    canvas.drawRRect(shape, edge);
    final light = motion.sun;
    if (light <= 0) return;
    final center = Offset(radius * .45, radius * .168);
    final glow = Paint()
      ..shader = ui.Gradient.radial(
        center,
        10,
        [
          const Color(0xfffff9ed).withValues(alpha: .93 * light),
          const Color(0xffffe4c8).withValues(alpha: .47 * light),
          const Color(0x00fff1e3),
        ],
        [0, .36, 1],
      );
    canvas.drawCircle(center, 10, glow);
    canvas.drawArc(
      Rect.fromLTWH(.68, .68, 2 * radius - 1.36, 2 * radius - 1.36),
      math.pi * 1.214,
      math.pi * .19,
      false,
      Paint()
        ..strokeWidth = 2.06
        ..strokeCap = StrokeCap.round
        ..style = PaintingStyle.stroke
        ..color = Colors.white.withValues(alpha: light),
    );
  }

  @override
  bool shouldRepaint(_GlassRim oldDelegate) => oldDelegate.motion != motion;
}
