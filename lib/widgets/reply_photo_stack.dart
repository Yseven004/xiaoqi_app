import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Keep the disclosure stationary while the photos move horizontally.
class ReplyPhotoStack extends StatefulWidget {
  const ReplyPhotoStack({
    super.key,
    required this.count,
    required this.itemBuilder,
  });
  final int count;
  final IndexedWidgetBuilder itemBuilder;

  @override
  State<ReplyPhotoStack> createState() => _ReplyPhotoStackState();
}

class _ReplyPhotoStackState extends State<ReplyPhotoStack>
    with SingleTickerProviderStateMixin {
  late final _motion = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 280),
  );
  final _scroll = ScrollController(keepScrollOffset: false);
  bool _expanded = false;

  void _toggle() {
    if (_scroll.hasClients) _scroll.jumpTo(0);
    setState(() => _expanded = !_expanded);
    if (MediaQuery.disableAnimationsOf(context)) {
      _motion.value = _expanded ? 1 : 0;
    } else if (_expanded) {
      _motion.forward();
    } else {
      _motion.reverse();
    }
  }

  @override
  void dispose() {
    _motion.dispose();
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final width = math.min(284.0, math.max(56.0, box.maxWidth - 92));
      final height = width * 1.22;
      final cards = [
        for (var index = 0; index < widget.count; index++)
          SizedBox(
            width: width,
            height: height,
            child: Center(child: widget.itemBuilder(context, index)),
          ),
      ];
      return Row(
        children: [
          SizedBox(
            width: math.min(72, box.maxWidth * .28),
            child: TextButton(
              style: TextButton.styleFrom(
                padding: EdgeInsets.zero,
                foregroundColor: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
              onPressed: _toggle,
              child: Text(_expanded ? '收起' : '展开 ${widget.count}'),
            ),
          ),
          Expanded(
            child: AnimatedBuilder(
              animation: _motion,
              builder: (context, _) {
                final t = Curves.easeOutCubic.transform(_motion.value);
                final spread = (width + 10) * t;
                final last = t == 0
                    ? math.min(2, widget.count - 1)
                    : widget.count - 1;
                double x(int i) => math.min(2, i) * 9 * (1 - t) + i * spread;
                final strip = SizedBox(
                  width: width + x(last),
                  height: height,
                  child: Stack(
                    children: [
                      for (var i = last; i >= 0; i--)
                        Positioned(
                          key: ValueKey(i),
                          left: x(i),
                          top: 0,
                          child: Transform.scale(
                            scale: 1 - .065 * math.min(2, i) * (1 - t),
                            alignment: Alignment.centerRight,
                            child: cards[i],
                          ),
                        ),
                    ],
                  ),
                );
                return SingleChildScrollView(
                  controller: _scroll,
                  scrollDirection: Axis.horizontal,
                  physics: _expanded
                      ? null
                      : const NeverScrollableScrollPhysics(),
                  child: _expanded
                      ? strip
                      : Semantics(
                          button: true,
                          label: '展开 ${widget.count} 张图片',
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: _toggle,
                            // A hold must neither open the stack nor select the paragraph.
                            onLongPress: () {},
                            child: ExcludeSemantics(
                              child: IgnorePointer(child: strip),
                            ),
                          ),
                        ),
                );
              },
            ),
          ),
        ],
      );
    },
  );
}
