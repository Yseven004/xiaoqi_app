import 'dart:math' as math;
import 'dart:ui' show SemanticsRole;
import 'package:flutter/material.dart';
import '../../widgets/learning_glyph.dart';
import '../../widgets/pi_press_theme.dart';

const scheduleInk = Color(0xff101012);
const scheduleSecondary = Color(0xff505056);
const scheduleBlue = Color(0xff1474ff);
const scheduleRed = Color(0xffcf222b);
const scheduleLine = Color(0xffe6e7ea);

/// The tablet drawings use a 768-wide canvas. Text retains system scaling.
class ScheduleLayout {
  ScheduleLayout(BuildContext context)
    : fontFamily = Theme.of(context).textTheme.bodyMedium?.fontFamily,
      tablet = MediaQuery.sizeOf(context).shortestSide >= 600;
  final String? fontFamily;
  final bool tablet;
  double get gutter => tablet ? 32 : 18;
  double get body => tablet ? 17 : 15;
  double get caption => tablet ? 15 : 13;
  double get title => tablet ? 25 : 20;
  double get section => tablet ? 21 : 18;
  double get rowTitle => tablet ? 19 : 16;
  double get gap => tablet ? 20 : 14;
  double get menuFont => tablet ? 16 : 15;
  double get menuInset => tablet ? 17 : 14;
  TextStyle type(double size, {bool bold = false, Color color = scheduleInk}) =>
      TextStyle(
        fontFamily: fontFamily,
        fontSize: size,
        color: color,
        fontWeight: bold ? FontWeight.w700 : FontWeight.w400,
        height: 1.35,
      );
  TextStyle get secondary => type(caption, color: scheduleSecondary);
  TextStyle get heading => type(section, bold: true);
  TextStyle get normal => type(body);
  TextStyle get strong => type(body, bold: true);
}

AppBar scheduleHeader(
  BuildContext context,
  String title, {
  List<Widget> actions = const [],
}) {
  final l = ScheduleLayout(context);
  final inset =
      math.max(0.0, (MediaQuery.sizeOf(context).width - 980) / 2) + l.gutter;
  return AppBar(
    title: Text(title, style: l.type(l.title, bold: true)),
    centerTitle: false,
    toolbarHeight: l.tablet ? 74 : 58,
    titleSpacing: l.tablet ? 10 : 4,
    leadingWidth: inset + 36,
    leading: Padding(
      padding: EdgeInsets.only(left: inset - 12),
      child: IconButton(
        tooltip: MaterialLocalizations.of(context).backButtonTooltip,
        onPressed: () => Navigator.maybePop(context),
        icon: LearningGlyph(
          Mark.back,
          size: l.tablet ? 23 : 20,
          color: scheduleInk,
        ),
      ),
    ),
    backgroundColor: Colors.white,
    surfaceTintColor: Colors.transparent,
    elevation: 0,
    scrolledUnderElevation: 0,
    actions: [
      ...actions,
      SizedBox(width: inset),
    ],
  );
}

class ScheduleSearch extends StatelessWidget {
  const ScheduleSearch({
    super.key,
    required this.controller,
    required this.focus,
    required this.hint,
    required this.changed,
    this.filled = true,
  });
  final TextEditingController controller;
  final FocusNode focus;
  final String hint;
  final VoidCallback changed;
  final bool filled;
  @override
  Widget build(BuildContext context) {
    final l = ScheduleLayout(context);
    OutlineInputBorder border(Color c) => OutlineInputBorder(
      borderRadius: BorderRadius.circular(l.tablet ? 13 : 11),
      borderSide: BorderSide(color: c),
    );
    return TextField(
      controller: controller,
      focusNode: focus,
      textInputAction: TextInputAction.search,
      onTapOutside: (_) => focus.unfocus(),
      onChanged: (_) => changed(),
      style: l.normal,
      cursorColor: scheduleBlue,
      decoration: InputDecoration(
        hintText: hint,
        hintStyle: l.type(l.body, color: const Color(0xff5b5d62)),
        prefixIconConstraints: BoxConstraints(
          minWidth: l.tablet ? 53 : 44,
          minHeight: l.tablet ? 48 : 44,
        ),
        prefixIcon: Center(
          widthFactor: 1,
          heightFactor: 1,
          child: LearningGlyph(
            Mark.search,
            size: l.tablet ? 20 : 17,
            color: scheduleInk,
          ),
        ),
        suffixIcon: controller.text.isEmpty
            ? null
            : IconButton(
                tooltip: '清除搜索',
                icon: LearningGlyph(Mark.close, size: l.tablet ? 17 : 14),
                onPressed: () {
                  focus.unfocus();
                  controller.clear();
                  changed();
                },
              ),
        contentPadding: EdgeInsets.symmetric(
          vertical: l.tablet ? 12 : 11,
          horizontal: 12,
        ),
        isDense: true,
        filled: true,
        fillColor: filled ? const Color(0xfff7f8fa) : const Color(0x30ffffff),
        enabledBorder: border(const Color(0xffcfd2d9)),
        focusedBorder: border(scheduleBlue),
      ),
    );
  }
}

class ScheduleButton extends StatelessWidget {
  const ScheduleButton(
    this.label,
    this.onTap, {
    super.key,
    this.secondary = false,
    this.plain = false,
    this.danger = false,
    this.add = false,
  });
  final String label;
  final VoidCallback? onTap;
  final bool secondary, danger, add, plain;
  @override
  Widget build(BuildContext context) {
    final l = ScheduleLayout(context);
    return FilledButton(
      style: PiPressTheme.buttonStyle(
        FilledButton.styleFrom(
          backgroundColor: danger
              ? const Color(0xffffe7ea)
              : secondary
              ? plain
                    ? const Color(0xfff2f2f3)
                    : const Color(0x50ffffff)
              : Colors.black,
          foregroundColor: danger
              ? scheduleRed
              : secondary
              ? scheduleInk
              : Colors.white,
          disabledBackgroundColor: const Color(0xffb5b6b9),
          disabledForegroundColor: Colors.white,
          textStyle: TextStyle(
            fontFamily: l.fontFamily,
            fontSize: l.body,
            fontWeight: secondary ? FontWeight.w500 : FontWeight.w600,
          ),
          minimumSize: Size(
            l.tablet ? (add ? 106 : 100) : 78,
            l.tablet ? 44 : 40,
          ),
          padding: EdgeInsets.symmetric(
            horizontal: l.tablet ? 17 : 12,
            vertical: 7,
          ),
          side: secondary
              ? const BorderSide(color: Colors.white, width: 1.5)
              : null,
          shape: add
              ? RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(l.tablet ? 12 : 10),
                )
              : const StadiumBorder(),
        ),
        0,
      ),
      onPressed: onTap,
      child: add
          ? Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                LearningGlyph(
                  Mark.plus,
                  size: l.tablet ? 18 : 15,
                  color: Colors.white,
                ),
                SizedBox(width: l.tablet ? 11 : 6),
                Text(label, style: TextStyle(fontFamily: l.fontFamily)),
              ],
            )
          : Text(
              label,
              textAlign: TextAlign.center,
              style: TextStyle(fontFamily: l.fontFamily),
            ),
    );
  }
}

/// The small tip points to the trailing toolbar control, outside the menu's
/// content rectangle so that it does not reduce a row's touch target.
class _MenuShape extends RoundedRectangleBorder {
  const _MenuShape({required this.tip, required this.above})
    : super(
        borderRadius: const BorderRadius.all(Radius.circular(15)),
        side: const BorderSide(color: Color(0xffdcdde1), width: .8),
      );
  final double tip;
  final bool above;
  @override
  Path getOuterPath(Rect rect, {TextDirection? textDirection}) {
    final p = super.getOuterPath(rect, textDirection: textDirection);
    if (rect.width < 80) return p;
    final x = rect.right - tip;
    final base = above ? rect.bottom - 1 : rect.top + 1;
    final point = above ? rect.bottom + 8 : rect.top - 8;
    return Path.combine(
      PathOperation.union,
      p,
      Path()
        ..moveTo(x - 11, base)
        ..lineTo(x - 1, point)
        ..lineTo(x + 1, point)
        ..lineTo(x + 11, base)
        ..close(),
    );
  }

  @override
  void paint(Canvas c, Rect rect, {TextDirection? textDirection}) =>
      c.drawPath(getOuterPath(rect), side.toPaint());
}

/// As in the chat attachment menu, the complete card fades and scales
/// around the pressed control. PopupMenuItem retains keyboard activation.
Future<T?> _openCard<T>(
  BuildContext anchor, {
  required double width,
  required List<PopupMenuEntry<T>> items,
  bool pointed = false,
}) {
  FocusManager.instance.primaryFocus?.unfocus();
  final nav = Navigator.of(anchor);
  final localizations = MaterialLocalizations.of(anchor);
  final reduced = MediaQuery.disableAnimationsOf(anchor);
  return showGeneralDialog<T>(
    context: anchor,
    useRootNavigator: false,
    barrierDismissible: true,
    barrierLabel: localizations.modalBarrierDismissLabel,
    barrierColor: Colors.transparent,
    transitionDuration: reduced
        ? Duration.zero
        : const Duration(milliseconds: 150),
    transitionBuilder: (_, _, _, child) => child,
    pageBuilder: (ctx, animation, _) => LayoutBuilder(
      builder: (ctx, viewport) {
        if (!anchor.mounted) return const SizedBox.shrink();
        final box = anchor.findRenderObject();
        final overlay = nav.overlay?.context.findRenderObject();
        if (box is! RenderBox ||
            overlay is! RenderBox ||
            !box.attached ||
            !box.hasSize) {
          return const SizedBox.shrink();
        }
        final rect = MatrixUtils.transformRect(
          box.getTransformTo(overlay),
          Offset.zero & box.size,
        );
        final safe = MediaQuery.paddingOf(ctx);
        const edge = 10.0;
        final w = math.min(
          width,
          math.max(0.0, viewport.maxWidth - safe.horizontal - 2 * edge),
        );
        final left = (rect.right - w)
            .clamp(
              safe.left + edge,
              math.max(
                safe.left + edge,
                viewport.maxWidth - safe.right - edge - w,
              ),
            )
            .toDouble();
        final bottom = viewport.maxHeight - safe.bottom - edge;
        final gap = pointed ? 4.0 : 0.0;
        final below = bottom - rect.bottom - gap;
        final above = rect.top - gap - safe.top - edge;
        final height = items.fold<double>(12, (sum, item) => sum + item.height);
        final flipped = below < height && above > below;
        final available = math.max(0.0, flipped ? above : below);
        final tip = (left + w - rect.center.dx)
            .clamp(21.0, math.max(21.0, w - 21))
            .toDouble();
        final shape = pointed
            ? _MenuShape(tip: tip, above: flipped)
            : RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
                side: const BorderSide(color: Color(0xffdcdee2)),
              );
        return Stack(
          children: [
            Positioned(
              left: left,
              width: w,
              top: flipped ? null : rect.bottom + gap,
              bottom: flipped ? viewport.maxHeight - rect.top + gap : null,
              child: ConstrainedBox(
                constraints: BoxConstraints(maxHeight: available),
                child: FadeTransition(
                  opacity: animation,
                  child: ScaleTransition(
                    alignment: flipped
                        ? Alignment.bottomRight
                        : Alignment.topRight,
                    scale: Tween<double>(begin: .92, end: 1).animate(
                      animation.drive(CurveTween(curve: Curves.easeOutCubic)),
                    ),
                    child: Semantics(
                      role: SemanticsRole.menu,
                      scopesRoute: true,
                      namesRoute: true,
                      explicitChildNodes: true,
                      label: localizations.popupMenuLabel,
                      child: PiPressTheme(
                        child: Material(
                          color: Colors.white,
                          shadowColor: const Color(0x48000000),
                          surfaceTintColor: Colors.transparent,
                          elevation: 9,
                          shape: shape,
                          clipBehavior: Clip.antiAlias,
                          child: SingleChildScrollView(
                            primary: false,
                            padding: const EdgeInsets.symmetric(vertical: 6),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: items,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    ),
  );
}

class ScheduleMenu<T> extends StatelessWidget {
  const ScheduleMenu({
    super.key,
    required this.tooltip,
    required this.items,
    required this.onSelected,
    this.filter = false,
    this.active = false,
    this.enabled = true,
  });
  final String tooltip;
  final bool filter, active, enabled;
  final List<PopupMenuEntry<T>> items;
  final ValueChanged<T> onSelected;
  @override
  Widget build(BuildContext context) {
    final l = ScheduleLayout(context);
    final width = l.tablet
        ? (filter ? 206.0 : 218.0)
        : (filter ? 180.0 : 198.0);
    return IconButton(
      style: PiPressTheme.buttonStyle(),
      tooltip: tooltip,
      padding: EdgeInsets.zero,
      icon: LearningGlyph(
        filter ? Mark.sort : Mark.more,
        size: filter ? (l.tablet ? 31 : 25) : (l.tablet ? 23 : 20),
        color: active ? scheduleBlue : scheduleInk,
      ),
      onPressed: enabled
          ? () async {
              final value = await _openCard(
                context,
                width: width,
                items: items,
                pointed: true,
              );
              if (value != null && context.mounted) onSelected(value);
            }
          : null,
    );
  }
}

PopupMenuItem<T> scheduleItem<T>(
  BuildContext context,
  T value,
  String label, {
  Widget? icon,
  bool selected = false,
  bool danger = false,
  bool divider = false,
}) {
  final l = ScheduleLayout(context);
  return PopupMenuItem<T>(
    padding: EdgeInsets.symmetric(horizontal: l.menuInset - 5),
    height: 48,
    value: value,
    child: Container(
      constraints: const BoxConstraints(minHeight: 48),
      decoration: divider
          ? const BoxDecoration(
              border: Border(top: BorderSide(color: scheduleLine)),
            )
          : null,
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 6),
      child: Row(
        children: [
          if (icon != null) ...[icon, SizedBox(width: l.tablet ? 11 : 9)],
          Expanded(
            child: Text(
              label,
              style: l.type(
                l.menuFont,
                color: danger ? scheduleRed : scheduleInk,
              ),
            ),
          ),
          if (selected) ...[
            const SizedBox(width: 8),
            LearningGlyph(Mark.check, size: l.menuFont, color: scheduleInk),
          ],
        ],
      ),
    ),
  );
}

PopupMenuItem<T> scheduleMenuTitle<T>(BuildContext context, String title) {
  final l = ScheduleLayout(context);
  return PopupMenuItem<T>(
    enabled: false,
    height: l.tablet ? 32 : 29,
    padding: EdgeInsets.symmetric(horizontal: l.menuInset),
    child: Text(title, style: l.type(l.menuFont - 2, color: scheduleSecondary)),
  );
}

Future<T?> scheduleDropdown<T>(
  BuildContext anchor,
  Map<T, String> options,
  T? selected, {
  Widget Function(T)? icon,
}) {
  final l = ScheduleLayout(anchor);
  final width = icon == null
      ? (l.tablet ? 158.0 : 144.0)
      : (l.tablet ? 198.0 : 180.0);
  return _openCard(
    anchor,
    width: width,
    items: [
      for (final e in options.entries)
        scheduleItem(
          anchor,
          e.key,
          e.value,
          icon: icon?.call(e.key),
          selected: selected == e.key,
          divider: e.key != options.keys.first,
        ),
    ],
  );
}
