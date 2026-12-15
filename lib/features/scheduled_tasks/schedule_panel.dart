import 'dart:ui' show ImageFilter;
import 'package:flutter/cupertino.dart' show CupertinoPicker;
import 'package:flutter/material.dart';
import '../../widgets/learning_glyph.dart';
import 'schedule_controls.dart';

/// Retain the material, clip and backdrop across all steps of the editor.
class ScheduleSurface extends StatelessWidget {
  const ScheduleSurface({super.key, required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) {
    final l = ScheduleLayout(context);
    final width = MediaQuery.sizeOf(context).width;
    final constrained =
        MediaQuery.sizeOf(context).height -
            MediaQuery.viewInsetsOf(context).bottom <
        470;
    final pad = l.tablet ? 23.0 : 15.0;
    final height = constrained
        ? 6.0
        : l.tablet
        ? 18.0
        : 12.0;
    final radius = BorderRadius.circular(l.tablet ? 27 : 22);
    final reduced = MediaQuery.disableAnimationsOf(context);
    return Dialog(
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      insetPadding: EdgeInsets.symmetric(
        horizontal: 16,
        vertical: constrained ? 6 : 20,
      ),
      shape: RoundedRectangleBorder(borderRadius: radius),
      clipBehavior: Clip.antiAlias,
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
        child: Container(
          width: l.tablet ? (width * .69).clamp(444.0, 544.0) : 410,
          decoration: BoxDecoration(
            gradient: const RadialGradient(
              center: Alignment(.02, -.03),
              radius: .79,
              colors: [
                Color(0xfaffffff),
                Color(0xf5f4f5f7),
                Color(0xefdfe0e3),
                Color(0xf6cbccd0),
              ],
              stops: [0, .4, .74, 1],
            ),
            borderRadius: radius,
          ),
          foregroundDecoration: BoxDecoration(
            borderRadius: radius,
            border: Border.all(color: Colors.white, width: 1.6),
          ),
          child: CustomPaint(
            painter: _GlassEdge(radius),
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                pad,
                height,
                pad,
                constrained
                    ? 6
                    : l.tablet
                    ? 22
                    : 14,
              ),

              child: reduced
                  ? child
                  : AnimatedSize(
                      duration: const Duration(milliseconds: 200),
                      curve: Curves.easeOutCubic,
                      child: AnimatedSwitcher(
                        duration: const Duration(milliseconds: 165),
                        reverseDuration: const Duration(milliseconds: 100),
                        switchInCurve: Curves.easeOut,
                        switchOutCurve: Curves.easeIn,
                        layoutBuilder: transitionLayers,
                        child: child,
                      ),
                    ),
            ),
          ),
        ),
      ),
    );
  }

  // Only the incoming pane sets the card height. Keep outgoing elements
  // mounted until the fade ends without starting another load or accepting taps.
  static Widget transitionLayers(Widget? current, List<Widget> previous) =>
      Stack(
        alignment: Alignment.center,
        children: [
          for (final pane in [...previous, ?current])
            Positioned(
              key: pane.key,
              left: pane == current ? null : 0,
              right: pane == current ? null : 0,
              top: pane == current ? null : 0,
              bottom: pane == current ? null : 0,
              child: ExcludeFocus(
                excluding: pane != current,
                child: ExcludeSemantics(
                  excluding: pane != current,
                  child: IgnorePointer(ignoring: pane != current, child: pane),
                ),
              ),
            ),
        ],
      );
}

/// Every step shares one dialog surface. Only its middle section scrolls.
class SchedulePanel extends StatelessWidget {
  const SchedulePanel({
    super.key,
    required this.title,
    required this.content,
    required this.actions,
    required this.close,
    this.back,
    this.compact = false,
  });
  final String title;
  final Widget content;
  final List<Widget> actions;
  final VoidCallback? back, close;
  final bool compact;
  @override
  Widget build(BuildContext context) {
    final l = ScheduleLayout(context);

    return LayoutBuilder(
      builder: (_, bounds) {
        final constrained = bounds.maxHeight < 390;
        final height = constrained
            ? 6.0
            : l.tablet
            ? 18.0
            : 12.0;
        final controls = Wrap(
          alignment: WrapAlignment.end,
          runSpacing: 4,
          spacing: l.tablet ? 16 : 10,
          children: actions,
        );
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                if (back != null)
                  IconButton(
                    tooltip: '返回',
                    onPressed: back,
                    icon: LearningGlyph(
                      Mark.back,
                      size: l.tablet ? 21 : 19,
                      color: scheduleInk,
                    ),
                  ),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(left: 5),
                    child: Text(title, style: l.type(l.title, bold: true)),
                  ),
                ),
                IconButton(
                  tooltip: '关闭',
                  onPressed: close,
                  icon: LearningGlyph(
                    Mark.close,
                    size: l.tablet ? 17 : 15,
                    color: scheduleInk,
                  ),
                ),
              ],
            ),
            SizedBox(height: height),
            Flexible(
              child: SingleChildScrollView(
                key: ValueKey(title),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    content,
                    if (constrained) ...[const SizedBox(height: 10), controls],
                  ],
                ),
              ),
            ),
            if (!constrained) ...[
              SizedBox(
                height: compact
                    ? l.tablet
                          ? 30
                          : 18
                    : height + 4,
              ),
              controls,
            ],
          ],
        );
      },
    );
  }
}

class _GlassEdge extends CustomPainter {
  const _GlassEdge(this.radius);
  final BorderRadius radius;
  @override
  void paint(Canvas canvas, Size size) {
    final bounds = radius.toRRect(Offset.zero & size);
    final area = Offset.zero & size;
    canvas.drawRRect(
      bounds,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color(0x68ffffff),
            Color(0x05ffffff),
            Color(0x45ffffff),
            Color(0x08ffffff),
            Color(0x62ffffff),
          ],
          stops: [.04, .22, .46, .7, .95],
        ).createShader(area),
    );
    canvas.drawRRect(
      bounds,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 6
        ..color = const Color(0xeeffffff)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4),
    );
    canvas.drawRRect(
      bounds.deflate(7),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 15
        ..color = const Color(0x38ffffff)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 13),
    );
  }

  @override
  bool shouldRepaint(_GlassEdge oldDelegate) => oldDelegate.radius != radius;
}

class ScheduleGroup extends StatelessWidget {
  const ScheduleGroup(this.children, {super.key});
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => Container(
    decoration: BoxDecoration(
      color: const Color(0x57ffffff),
      borderRadius: BorderRadius.circular(16),
      border: Border.all(color: Colors.white, width: 1.5),
    ),
    child: Column(
      children: [
        for (var i = 0; i < children.length; i++) ...[
          if (i > 0)
            const Divider(
              height: 1.4,
              thickness: 1.4,
              indent: 14,
              endIndent: 14,
              color: Colors.white,
            ),
          children[i],
        ],
      ],
    ),
  );
}

class ScheduleField extends StatelessWidget {
  const ScheduleField(
    this.label,
    this.value, {
    super.key,
    this.tap,
    this.forward = false,
    this.expanded = false,
    this.remove,
  });
  final String label, value;
  final ValueChanged<BuildContext>? tap;
  final VoidCallback? remove;
  final bool forward, expanded;
  @override
  Widget build(BuildContext context) {
    final l = ScheduleLayout(context);
    final pad = l.tablet ? 17.0 : 13.0;
    return InkWell(
      onTap: tap == null
          ? null
          : () {
              FocusManager.instance.primaryFocus?.unfocus();
              tap!(context);
            },
      borderRadius: BorderRadius.circular(15),
      child: Container(
        constraints: BoxConstraints(minHeight: 48),
        padding: EdgeInsets.symmetric(
          horizontal: pad,
          vertical: remove == null ? 9 : 1,
        ),
        child: LayoutBuilder(
          builder: (_, bounds) => Row(
            children: [
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: bounds.maxWidth * (value.isEmpty ? 0.8 : 0.43),
                ),
                child: Text(label, style: l.strong),
              ),
              const SizedBox(width: 10),
              Expanded(
                flex: 2,
                child: Text(
                  value,
                  textAlign: TextAlign.end,
                  maxLines: tap == null ? null : 2,
                  overflow: tap == null ? null : TextOverflow.ellipsis,
                  style: l.normal,
                ),
              ),
              if (remove != null)
                IconButton(
                  tooltip: '移除$label',
                  onPressed: remove,
                  icon: const LearningGlyph(Mark.close),
                )
              else if (tap != null) ...[
                SizedBox(width: l.tablet ? 17 : 10),
                RotatedBox(
                  quarterTurns: expanded ? 2 : 0,
                  child: LearningGlyph(
                    forward ? Mark.right : Mark.down,
                    size: l.tablet ? 17 : 14,
                    color: scheduleInk,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class ScheduleTimeWheel extends StatefulWidget {
  const ScheduleTimeWheel({
    super.key,
    required this.minute,
    required this.onChanged,
  });
  final int minute;
  final ValueChanged<int> onChanged;
  @override
  State<ScheduleTimeWheel> createState() => _TimeState();
}

class _TimeState extends State<ScheduleTimeWheel> {
  late final hour = FixedExtentScrollController(
    initialItem: widget.minute ~/ 60,
  );
  late final minute = FixedExtentScrollController(
    initialItem: widget.minute % 60,
  );
  @override
  void dispose() {
    hour.dispose();
    minute.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = ScheduleLayout(context);
    final extent =
        MediaQuery.textScalerOf(context).scale(l.rowTitle) * 1.35 + 16;
    Widget wheel(bool hours) {
      final value = hours ? widget.minute ~/ 60 : widget.minute % 60;
      final controller = hours ? hour : minute;
      return Expanded(
        child: Semantics(
          label: hours ? '小时' : '分钟',
          child: CupertinoPicker(
            scrollController: controller,
            selectionOverlay: null,
            itemExtent: extent,
            looping: true,
            diameterRatio: 8,
            squeeze: 1,
            // Both wheels may still be moving during the same frame.
            onSelectedItemChanged: (value) {
              final h = hours ? value : hour.selectedItem % 24;
              final m = hours ? minute.selectedItem % 60 : value;
              widget.onChanged(h * 60 + m);
            },
            children: [
              for (var i = 0; i < (hours ? 24 : 60); i++)
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () {
                    final count = hours ? 24 : 60;
                    final diff = (i - value + count) % count;
                    final step = diff > count ~/ 2 ? diff - count : diff;
                    controller.animateToItem(
                      controller.selectedItem + step,
                      duration: const Duration(milliseconds: 160),
                      curve: Curves.easeOut,
                    );
                  },
                  child: Center(
                    child: Text(
                      i.toString().padLeft(2, '0'),
                      style: l.type(
                        l.rowTitle,
                        bold: i == value,
                        color: i == value ? scheduleInk : scheduleSecondary,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      );
    }

    return Center(
      child: SizedBox(
        width: l.tablet ? 260 : 218,
        height: extent * 3,
        child: Stack(
          alignment: Alignment.center,
          children: [
            Container(
              height: extent - 3,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(32),
                color: const Color(0xffdedfe3),
                border: Border.all(color: Colors.white),
              ),
            ),
            Row(
              children: [
                wheel(true),
                Text(':', style: l.type(l.rowTitle, bold: true)),
                wheel(false),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
