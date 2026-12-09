import 'dart:async';
import 'dart:ui' show PathMetric;

import 'package:flutter/material.dart';

import 'pi_login_strokes.dart';

class PiLoginIntro extends StatefulWidget {
  const PiLoginIntro({required this.scale, required this.paused, super.key});

  final double scale;
  final bool paused;

  @override
  State<PiLoginIntro> createState() => _PiLoginIntroState();
}

class _PiLoginIntroState extends State<PiLoginIntro>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  static const _phrases = ['读懂一本书', '追问一个为什么', '把灵感写下来', '把想象变成作品'];
  static const _typingIntervals = [116, 178, 108, 148, 206, 120, 171];
  static const _eraseIntervals = [58, 46, 73];

  late final AnimationController _writing = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1820),
  )..addStatusListener(_writingStatus);
  Timer? _timer;
  int _phrase = 0;
  int _typed = 0;
  bool _erasing = false;
  bool _reduceMotion = false;
  bool _visible = true;

  @override
  void initState() {
    super.initState();
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    _visible = lifecycle == null || lifecycle == AppLifecycleState.resumed;
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduceMotion = MediaQuery.disableAnimationsOf(context);
    _updateAnimation();
  }

  @override
  void didUpdateWidget(PiLoginIntro oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.paused != widget.paused) _updateAnimation();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _visible = state == AppLifecycleState.resumed;
    _updateAnimation();
  }

  bool get _canAnimate => _visible && !widget.paused && !_reduceMotion;

  void _updateAnimation() {
    if (_reduceMotion) {
      _timer?.cancel();
      _timer = null;
      _writing.value = 1;
    } else if (!_canAnimate) {
      _timer?.cancel();
      _timer = null;
      _writing.stop();
    } else if (!_writing.isCompleted) {
      if (!_writing.isAnimating) _writing.forward();
    } else {
      _scheduleTyping();
    }
  }

  void _writingStatus(AnimationStatus status) {
    if (status != AnimationStatus.completed) return;
    _scheduleTyping();
  }

  void _scheduleTyping() {
    if (!_canAnimate || _timer != null) return;
    final delay = _erasing
        ? _eraseIntervals[_typed % _eraseIntervals.length]
        : _typed == _phrases[_phrase].length
        ? 1750
        : _typed == 0
        ? 210
        : _typingIntervals[(_typed + _phrase * 2) % _typingIntervals.length];
    _timer = Timer(Duration(milliseconds: delay), () {
      _timer = null;
      if (!_canAnimate) return;
      setState(() {
        if (_typed == _phrases[_phrase].length) _erasing = true;
        if (_erasing) {
          _typed--;
          if (_typed == 0) {
            _phrase = (_phrase + 1) % _phrases.length;
            _erasing = false;
          }
        } else {
          _typed++;
        }
      });
      _scheduleTyping();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    _writing.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final width = (widget.scale * .46).clamp(202.0, 386.0);
    final subtitleSize = (widget.scale * .0265).clamp(14.0, 22.0);
    const phraseStyle = TextStyle(
      color: Color(0xff315979),
      fontWeight: FontWeight.w600,
      decoration: TextDecoration.underline,
      decorationColor: Color(0xff527ca1),
    );
    return Column(
      children: [
        Semantics(
          header: true,
          label: '从一个问题开始',
          child: SizedBox(
            width: width,
            height: width * .158,
            child: CustomPaint(painter: _HandwrittenTitle(_writing)),
          ),
        ),
        SizedBox(height: (widget.scale * .034).clamp(17.0, 29.0)),
        Semantics(
          label: '和 π 一起读懂一本书，追问一个为什么，把灵感写下来，把想象变成作品',
          excludeSemantics: true,
          child: AnimatedBuilder(
            animation: _writing,
            builder: (context, child) =>
                Opacity(opacity: _writing.isCompleted ? 1 : 0, child: child),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text.rich(
                TextSpan(
                  children: [
                    const TextSpan(text: '和 π 一起 '),
                    TextSpan(
                      text: _reduceMotion
                          ? _phrases.first
                          : _phrases[_phrase].substring(0, _typed),
                      style: phraseStyle,
                    ),
                    if (!_reduceMotion)
                      const TextSpan(
                        text: '│',
                        style: TextStyle(color: Color(0xff527ca1)),
                      ),
                    if (!_reduceMotion)
                      TextSpan(
                        text: '　' * (7 - _typed),
                        style: const TextStyle(color: Colors.transparent),
                      ),
                  ],
                ),
                maxLines: 1,
                style: TextStyle(
                  color: const Color(0xff293c52),
                  fontSize: subtitleSize,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _HandwrittenTitle extends CustomPainter {
  _HandwrittenTitle(this.progress) : super(repaint: progress);

  final Animation<double> progress;
  static const _inkWidth = 7210.0;
  static const _inkHeight = 910.0;
  static final _strokes = _buildStrokes();

  static List<({PathMetric metric, double start, double duration})>
  _buildStrokes() {
    final strokes = <({PathMetric metric, double start, double duration})>[];
    var elapsed = 0.0;
    for (final (letter, paths) in titleStrokes.indexed) {
      for (final points in paths) {
        final offsets = [
          for (var i = 0; i < points.length; i += 2)
            Offset(letter * 1035 + points[i], 796 - points[i + 1]),
        ];
        final path = Path()..moveTo(offsets.first.dx, offsets.first.dy);
        for (var i = 1; i < offsets.length - 1; i++) {
          final lead = offsets[i];
          final end = (lead + offsets[i + 1]) / 2;
          path.quadraticBezierTo(lead.dx, lead.dy, end.dx, end.dy);
        }
        path.lineTo(offsets.last.dx, offsets.last.dy);
        final metric = path.computeMetrics().first;
        final duration = 26 + .105 * metric.length;
        strokes.add((metric: metric, start: elapsed, duration: duration));
        elapsed += duration + 7;
      }
      elapsed += 35;
    }
    return strokes;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final endTime = _strokes.last.start + _strokes.last.duration;
    final clock = progress.value * endTime;
    final paint = Paint()
      ..color = const Color(0xff344750)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 33
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final scale = size.width / _inkWidth;
    canvas.save();
    canvas.translate(0, (size.height - _inkHeight * scale) / 2);
    canvas.scale(scale);
    for (final stroke in _strokes) {
      if (clock <= stroke.start) break;
      final fraction = ((clock - stroke.start) / stroke.duration).clamp(
        0.0,
        1.0,
      );
      final writing = Curves.easeInOutSine.transform(fraction);
      canvas.drawPath(
        stroke.metric.extractPath(0, stroke.metric.length * writing),
        paint,
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_HandwrittenTitle oldDelegate) =>
      oldDelegate.progress != progress;
}
