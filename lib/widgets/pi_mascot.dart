import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'pi_activity.dart';

/// The footprint stays fixed while props and wisps change size.
class PiMascot extends StatefulWidget {
  const PiMascot({
    super.key,
    this.homeWidth,
    this.activity = const PiActivity(),
    this.quiet = false,
    this.turn,
    this.onInteract,
  });

  final double? homeWidth;
  final PiActivity activity;
  final bool quiet;
  final Object? turn;
  final VoidCallback? onInteract;

  @override
  State<PiMascot> createState() => _PiMascotState();
}

class _PiMascotState extends State<PiMascot> with WidgetsBindingObserver {
  static const _homePoses = [
    PiPose.read,
    PiPose.idea,
    PiPose.flash,
    PiPose.listen,
    PiPose.infinite,
    PiPose.sleep,
    PiPose.tired,
    PiPose.type,
    PiPose.stroke,
    PiPose.stack,
    PiPose.happy,
    PiPose.magic,
    PiPose.experiment,
    PiPose.cloud,
  ];
  static const _restPoses = [
    PiPose.read,
    PiPose.sleep,
    PiPose.tired,
    PiPose.idea,
  ];
  static const _replies = [
    PiPose.happy,
    PiPose.love,
    PiPose.surprise,
    PiPose.wink,
    PiPose.wave,
    PiPose.peek,
    PiPose.flash,
  ];
  final _random = math.Random();
  late PiPose _pose;
  late bool _resumed;
  bool _reduce = false;
  bool _enabled = false;
  int _rests = 0;
  PiPose? _lastIdle;
  String? _lastHit;
  Timer? _stillResponse;

  bool get _home => widget.homeWidth != null;
  PiPose get _base => widget.activity.pose ?? PiPose.idle;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final state = WidgetsBinding.instance.lifecycleState;
    _resumed = state == null || state == AppLifecycleState.resumed;
    _pose = widget.activity.pose ?? (_home ? PiPose.happy : PiPose.idle);
    _lastHit = widget.activity.foundStep;
    _resetRest();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _enabled =
        TickerMode.valuesOf(context).enabled &&
        (ModalRoute.isCurrentOf(context) ?? true);
    _reduce = MediaQuery.disableAnimationsOf(context);
    if (!_enabled || _reduce) {
      _stillResponse?.cancel();
      _pose = _base;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final resumed = state == AppLifecycleState.resumed;
    if (resumed == _resumed) return;
    setState(() {
      _resumed = resumed;
      _stillResponse?.cancel();
      _pose = _base;
    });
  }

  @override
  void didUpdateWidget(PiMascot oldWidget) {
    super.didUpdateWidget(oldWidget);
    final next = widget.activity;
    final previous = oldWidget.activity;
    final changedTurn = widget.turn != oldWidget.turn;
    final newHit = next.foundStep != null && next.foundStep != _lastHit;
    if (changedTurn || newHit) _lastHit = next.foundStep;
    if (changedTurn || (next.interrupted && !previous.interrupted)) {
      _pose = _base;
      _stillResponse?.cancel();
    } else if (newHit && _enabled && _resumed) {
      _pose = PiPose.found;
      _resetStill();
    } else if (next.pose != previous.pose && _pose != PiPose.found) {
      _pose = _base;
      _stillResponse?.cancel();
      _resetRest();
    } else if (widget.quiet && !oldWidget.quiet && _base == PiPose.idle) {
      _pose = PiPose.idle;
    }
  }

  void _resetRest() {
    _rests = _home ? 1 + _random.nextInt(2) : 2 + _random.nextInt(2);
  }

  PiPose _choose(List<PiPose> options, PiPose? avoid) {
    final choices = options.where((p) => p != avoid && p != _pose).toList();
    return choices[_random.nextInt(choices.length)];
  }

  void _resetStill() {
    _stillResponse?.cancel();
    if (_reduce) {
      _stillResponse = Timer(const Duration(milliseconds: 1400), () {
        setState(() => _pose = _base);
      });
    }
  }

  void _respond({bool longPress = false}) {
    widget.onInteract?.call();
    final response = _pose.response;
    setState(() {
      _pose = longPress
          ? (_home && !_reduce && _base == PiPose.idle
                ? PiPose.cloud
                : PiPose.love)
          : response ?? _choose(_replies, _base);
      _resetRest();
      _resetStill();
    });
  }

  void _onLoop() {
    if (_pose != _base) {
      setState(() => _pose = _base);
      return;
    }
    if (_base != PiPose.idle || widget.quiet || --_rests > 0) return;
    _resetRest();
    setState(() {
      _pose = _choose(_home ? _homePoses : _restPoses, _lastIdle);
      _lastIdle = _pose;
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _stillResponse?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final width = widget.homeWidth ?? 36.0;
    final height = _home ? math.max(48.0, width * 1.5) : 56.0;
    final area = _home ? width * 768 / 286 : 64.0;
    final child = SizedBox(
      width: area,
      height: height,
      child: Stack(
        alignment: Alignment.bottomCenter,
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(
            child: IgnorePointer(
              child: RepaintBoundary(
                child: _PiPlayer(
                  pose: _pose,
                  width: width,
                  playing: _resumed && _enabled,
                  still: _reduce || (widget.quiet && _pose == PiPose.idle),
                  pauseAtRest: !_home && _pose == PiPose.idle,
                  onLoop: _onLoop,
                ),
              ),
            ),
          ),
          if (_home && (_pose == PiPose.happy || _pose == PiPose.idle))
            Positioned(
              right: area / 2 - width * .57,
              bottom: width * .91,
              child: Image.asset(
                'assets/pi/star.png',
                width: width * .24,
                height: width * .24,
                excludeFromSemantics: true,
              ),
            ),
          Semantics(
            label: '和 π 打招呼',
            button: true,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: _respond,
              onLongPress: () => _respond(longPress: true),
              child: SizedBox(
                width: _pose == PiPose.cloud
                    ? area
                    : math.max(48.0, width * 1.35),
                height: height,
              ),
            ),
          ),
        ],
      ),
    );
    if (_home || _reduce) return child;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeOutCubic,
      builder: (_, t, child) => Opacity(
        opacity: t,
        child: Transform.translate(
          offset: Offset(0, -10 * (1 - t)),
          child: Transform.scale(
            scale: 1 + .24 * (1 - t),
            alignment: Alignment.bottomCenter,
            child: child,
          ),
        ),
      ),
      child: child,
    );
  }
}

/// A fresh codec starts each reaction at its first frame, even after an
/// interrupted play. Keep the outgoing frame until its replacement is ready.
class _PiPlayer extends StatefulWidget {
  const _PiPlayer({
    required this.pose,
    required this.width,
    required this.playing,
    required this.still,
    required this.pauseAtRest,
    required this.onLoop,
  });

  final PiPose pose;
  final double width;
  final bool playing;
  final bool still;
  final bool pauseAtRest;
  final VoidCallback onLoop;

  @override
  State<_PiPlayer> createState() => _PiPlayerState();
}

class _PiPlayerState extends State<_PiPlayer> {
  ui.Codec? _codec;
  ui.Image? _image;
  bool _cloud = false;
  Timer? _timer;
  int _generation = 0;
  late AssetBundle _bundle;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _bundle = DefaultAssetBundle.of(context);
    _start();
  }

  @override
  void didUpdateWidget(_PiPlayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.pose != widget.pose ||
        oldWidget.still != widget.still ||
        oldWidget.playing != widget.playing) {
      _start();
    }
  }

  void _stop() {
    _generation++;
    _timer?.cancel();
    _codec?.dispose();
    _codec = null;
  }

  void _start() {
    _stop();
    if (widget.playing) unawaited(_load(widget.pose, _generation));
  }

  Future<void> _load(PiPose pose, int generation) async {
    try {
      final data = await _bundle.load(
        widget.still ? pose.stillAsset : pose.asset,
      );
      if (generation != _generation) return;
      final codec = await ui.instantiateImageCodec(
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
      );
      if (generation != _generation) {
        codec.dispose();
        return;
      }
      _codec = codec;
      await _frame(pose, generation, 0);
    } catch (_) {
      _fallback(pose, generation);
    }
  }

  void _fallback(PiPose pose, int generation) {
    if (generation != _generation) return;
    _stop();
    if (pose != PiPose.idle) unawaited(_load(PiPose.idle, _generation));
  }

  Future<void> _frame(PiPose pose, int generation, int index) async {
    final clock = Stopwatch()..start();
    try {
      final codec = _codec!;
      final frame = await codec.getNextFrame();
      if (generation != _generation) {
        frame.image.dispose();
        return;
      }
      setState(() {
        _image?.dispose();
        _image = frame.image;
        _cloud = pose == PiPose.cloud;
      });
      if (widget.still || pose != widget.pose || codec.frameCount == 1) {
        _stop();
        return;
      }
      final next = (index + 1) % codec.frameCount;
      final delay = next == 0 && widget.pauseAtRest
          ? const Duration(seconds: 7)
          : frame.duration - clock.elapsed;
      _timer = Timer(delay.isNegative ? Duration.zero : delay, () {
        if (next == 0) widget.onLoop();
        if (generation == _generation) {
          unawaited(_frame(pose, generation, next));
        }
      });
    } catch (_) {
      _fallback(pose, generation);
    }
  }

  @override
  void dispose() {
    _stop();
    _image?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final unit = widget.width / (_cloud ? 286 : 216);
    return Stack(
      alignment: Alignment.bottomCenter,
      clipBehavior: Clip.none,
      children: [
        Positioned(
          bottom: 3 - unit * (_cloud ? 76 : 66),
          width: unit * (_cloud ? 768 : 384),
          height: unit * (_cloud ? 432 : 384),
          child: RawImage(image: _image, fit: BoxFit.fill),
        ),
      ],
    );
  }
}
