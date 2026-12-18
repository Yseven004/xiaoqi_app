import 'dart:math' as math;

import 'package:flutter/material.dart';

/// A single line that can be swiped independently of its surrounding list.
class HorizontalFadeText extends StatefulWidget {
  const HorizontalFadeText({
    super.key,
    required this.text,
    required this.style,
  });

  final String text;
  final TextStyle style;

  @override
  State<HorizontalFadeText> createState() => _HorizontalFadeTextState();
}

class _HorizontalFadeTextState extends State<HorizontalFadeText> {
  final _controller = ScrollController(keepScrollOffset: false);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  // Read extents at paint time so the first frame and width changes fade
  // only the side(s) that actually have more text.
  Shader _fade(Rect bounds) {
    final position = _controller.position;
    final edge = math.min(.25, 14 / bounds.width);
    return LinearGradient(
      colors: [
        if (position.extentBefore > .5) Colors.transparent else Colors.white,
        Colors.white,
        Colors.white,
        if (position.extentAfter > .5) Colors.transparent else Colors.white,
      ],
      stops: [0, edge, 1 - edge, 1],
    ).createShader(bounds);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _controller,
    builder: (context, child) => ShaderMask(
      blendMode: BlendMode.dstIn,
      shaderCallback: _fade,
      child: child,
    ),
    child: SingleChildScrollView(
      controller: _controller,
      scrollDirection: Axis.horizontal,
      physics: const ClampingScrollPhysics(),
      child: Text(
        widget.text.replaceAll(RegExp(r'[\r\n]+'), ' '),
        maxLines: 1,
        softWrap: false,
        style: widget.style,
      ),
    ),
  );
}
