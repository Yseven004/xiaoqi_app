import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../services/pi_profile_store.dart';

String piSalutation(int hour) => switch (hour) {
  >= 5 && < 11 => '早上好',
  >= 11 && < 14 => '中午好',
  >= 14 && < 18 => '下午好',
  >= 18 && < 23 => '晚上好',
  _ => '夜深了',
};

class PiGreeting extends StatefulWidget {
  const PiGreeting({super.key, this.profile, this.now = DateTime.now});

  final ValueListenable<PiProfile>? profile;
  final DateTime Function() now;

  @override
  State<PiGreeting> createState() => _PiGreetingState();
}

class _PiGreetingState extends State<PiGreeting> {
  // Keep Chinese characters upright even in a mixed-script display name.
  static final _nameRuns = RegExp(
    r'(\p{Script=Latin}[\p{Script=Latin}\p{M}]*)|[^\p{Script=Latin}]+',
    unicode: true,
  );

  late final AppLifecycleListener _lifecycle;
  late String _salutation;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _salutation = piSalutation(widget.now().hour);
    _lifecycle = AppLifecycleListener(
      onResume: _refresh,
      onInactive: () => _timer?.cancel(),
    );
    _refresh();
  }

  // Re-read wall time at minute boundaries so clock and zone changes are
  // picked up even if this screen stays open. Only rebuild on a greeting change.
  void _refresh() {
    final now = widget.now();
    final next = piSalutation(now.hour);
    if (_salutation != next) setState(() => _salutation = next);
    _timer?.cancel();
    _timer = Timer(
      Duration(milliseconds: 60000 - now.second * 1000 - now.millisecond),
      _refresh,
    );
  }

  @override
  void dispose() {
    _timer?.cancel();
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final profile = widget.profile;
    if (profile == null) return _title(const PiProfile());
    return ValueListenableBuilder<PiProfile>(
      valueListenable: profile,
      builder: (_, value, _) => _title(value),
    );
  }

  Widget _title(PiProfile profile) => LayoutBuilder(
    builder: (context, constraints) {
      final width = constraints.maxWidth;
      final size = (width * .061).clamp(28.0, 46.0);
      final latin = TextStyle(
        fontFamily: 'Tinos',
        fontStyle: FontStyle.italic,
        fontSize: size * 1.06,
        letterSpacing: 0,
      );
      final title = TextSpan(
        text: '$_salutation，',
        style: TextStyle(
          color: const Color(0xFF302B28),
          fontFamily: 'NotoSerifCJKSC',
          fontFamilyFallback: const ['NotoSansCJKSC'],
          fontWeight: FontWeight.w400,
          fontSize: size,
          // Half-width punctuation keeps the comma close to the name.
          fontFeatures: const [FontFeature('halt')],
          letterSpacing: size * .07,
          height: 1.15,
        ),
        children: [
          for (final run in _nameRuns.allMatches(profile.displayName))
            TextSpan(text: run[0], style: run[1] != null ? latin : null),
        ],
      );
      // Short names stay on one line. Give long names two balanced lines
      // before scaling so even a full-length CJK nickname stays readable.
      final painter = TextPainter(
        text: title,
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
      )..layout();
      final natural = painter.width;
      painter.dispose();
      final wrap = natural > width * 1.3;
      return FittedBox(
        fit: BoxFit.scaleDown,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: wrap ? natural * .56 : double.infinity,
          ),
          child: Text.rich(title, textAlign: TextAlign.center),
        ),
      );
    },
  );
}
