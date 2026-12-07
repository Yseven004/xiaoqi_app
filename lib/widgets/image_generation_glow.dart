import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

/// The shared in-place glow for image and visualization generation.
class ImageGenerationGlow extends StatefulWidget {
  const ImageGenerationGlow({super.key});

  @override
  State<ImageGenerationGlow> createState() => _ImageGenerationGlowState();
}

class _ImageGenerationGlowState extends State<ImageGenerationGlow>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 10),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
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
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _controller,
    builder: (context, grid) {
      final phase = _controller.value * 2 * pi;
      final flowOpacity = 0.58 + sin(phase * 2) * 0.16;
      return Stack(
        fit: StackFit.expand,
        children: [
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  Color(0xFFDDEBFF),
                  Color(0xFFEEE5FF),
                  Color(0xFFDDF3EF),
                ],
                stops: [0, 0.52, 1],
              ),
            ),
          ),
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: RadialGradient(
                center: Alignment(
                  -0.32 + sin(phase) * 0.55,
                  -0.18 + cos(phase) * 0.4,
                ),
                radius: 1.05 + sin(phase * 2) * 0.1,
                colors: [
                  Color(0xFFAECFFF).withValues(alpha: flowOpacity),
                  const Color(0x00AECFFF),
                ],
                stops: const [0, 1],
              ),
            ),
          ),
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: RadialGradient(
                center: Alignment(
                  0.38 + sin(phase + 2 * pi / 3) * 0.5,
                  0.12 + cos(phase + 2 * pi / 3) * 0.42,
                ),
                radius: 1.12 + sin(phase * 2 + 2) * 0.1,
                colors: [
                  const Color(0xFFCDB9F7).withValues(alpha: flowOpacity),
                  const Color(0x00CDB9F7),
                ],
                stops: const [0, 1],
              ),
            ),
          ),
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: RadialGradient(
                center: Alignment(
                  0.02 + sin(phase + 4 * pi / 3) * 0.52,
                  0.5 + cos(phase + 4 * pi / 3) * 0.4,
                ),
                radius: 1.08 + sin(phase * 2 + 4) * 0.1,
                colors: [
                  const Color(0xFFAFE8E4).withValues(alpha: flowOpacity),
                  const Color(0x00AFE8E4),
                ],
                stops: const [0, 1],
              ),
            ),
          ),
          Positioned.fill(child: grid!),
        ],
      );
    },
    child: RepaintBoundary(
      child: SvgPicture.asset(
        'assets/images/image_generation_microgrid.svg',
        fit: BoxFit.fill,
      ),
    ),
  );
}
