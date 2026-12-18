import 'dart:math' as math;
import 'dart:ui' show SemanticsRole;
import 'package:flutter/material.dart';
import 'learning_controls.dart';
import 'learning_glyph.dart';
import 'pi_press_theme.dart';

const piPageInk = Color(0xff151515);
const piPageSecondary = Color(0xff606065);
const piPageBlue = Color(0xff1474ff);
const piPageRed = Color(0xffcf222b);
const piPageLine = Color(0xffebebed);

/// Common metrics for white list and report pages. Text keeps system scaling.
class PiPageLayout {
  PiPageLayout(BuildContext context)
    : fontFamily = Theme.of(context).textTheme.bodyMedium?.fontFamily,
      tablet = isLearningTablet(context);
  final String? fontFamily;
  final bool tablet;
  double get gutter => tablet ? 32 : LearningPhone.gutter;
  double get body => tablet ? 16 : 15;
  double get caption => tablet ? 15 : LearningPhone.caption;
  double get title => tablet ? 21 : 20;
  double get section => tablet ? 19 : LearningPhone.section;
  double get rowTitle => tablet ? 17 : 16;
  double get gap => tablet ? 20 : 14;
  double get menuFont => tablet ? 16 : 15;
  double get menuIcon => tablet ? 24 : 22;
  double get menuInset => tablet ? 17 : 14;
  TextStyle type(double size, {bool bold = false, Color color = piPageInk}) =>
      TextStyle(
        fontFamily: fontFamily,
        fontSize: size,
        color: color,
        fontWeight: bold ? FontWeight.w700 : FontWeight.w400,
        height: 1.35,
      );
  TextStyle get secondary => type(caption, color: piPageSecondary);
  TextStyle get heading => type(section, bold: true);
  TextStyle get normal => type(body);
  TextStyle get strong => type(body, bold: true);
}

AppBar piPageHeader(
  BuildContext context,
  String title, {
  List<Widget> actions = const [],
  bool management = false,
}) {
  final l = PiPageLayout(context);
  final compact = management && !l.tablet;
  final inset =
      math.max(0.0, (MediaQuery.sizeOf(context).width - 980) / 2) + l.gutter;
  return AppBar(
    title: Text(
      title,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: l.type(compact ? LearningPhone.title : l.title, bold: true),
    ),
    centerTitle: false,
    toolbarHeight: compact ? LearningPhone.toolbar : (l.tablet ? 64 : 56),
    titleSpacing: l.tablet ? 2 : 0,
    leadingWidth: compact ? LearningPhone.leading : inset + 36,
    leading: compact
        ? const LearningBack()
        : Padding(
            padding: EdgeInsets.only(left: inset - 12),
            child: IconButton(
              tooltip: MaterialLocalizations.of(context).backButtonTooltip,
              onPressed: () => Navigator.maybePop(context),
              icon: LearningGlyph(
                Mark.back,
                size: l.tablet ? 22 : 20,
                color: piPageInk,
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

class PiPageSearch extends StatelessWidget {
  const PiPageSearch({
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
    final l = PiPageLayout(context);
    if (!l.tablet) {
      return LearningSearch(
        controller: controller,
        focusNode: focus,
        hint: hint,
        outlined: true,
        fillColor: filled ? Colors.white : const Color(0x30ffffff),
        textInputAction: TextInputAction.search,
        onChanged: (_) => changed(),
        onClear: () {
          focus.unfocus();
          controller.clear();
          changed();
        },
      );
    }
    OutlineInputBorder border(Color c) => OutlineInputBorder(
      borderRadius: BorderRadius.circular(11),
      borderSide: BorderSide(color: c),
    );
    return TextField(
      controller: controller,
      focusNode: focus,
      textInputAction: TextInputAction.search,
      onTapOutside: (_) => focus.unfocus(),
      onChanged: (_) => changed(),
      style: l.normal,
      cursorColor: piPageInk,
      decoration: InputDecoration(
        hintText: hint,
        hintStyle: l.type(l.body, color: const Color(0xff5b5d62)),
        prefixIconConstraints: BoxConstraints(minWidth: 53, minHeight: 48),
        prefixIcon: Center(
          widthFactor: 1,
          heightFactor: 1,
          child: LearningGlyph(Mark.search, size: 20, color: piPageInk),
        ),
        suffixIcon: controller.text.isEmpty
            ? null
            : IconButton(
                tooltip: '清除搜索',
                icon: LearningGlyph(Mark.close, size: 17),
                onPressed: () {
                  focus.unfocus();
                  controller.clear();
                  changed();
                },
              ),
        contentPadding: EdgeInsets.symmetric(vertical: 12, horizontal: 12),
        isDense: true,
        filled: true,
        fillColor: filled ? Colors.white : const Color(0x30ffffff),
        enabledBorder: border(const Color(0xffdedee0)),
        focusedBorder: border(const Color(0xffa8a8ab)),
      ),
    );
  }
}

class PiPageButton extends StatelessWidget {
  const PiPageButton(
    this.label,
    this.onTap, {
    super.key,
    this.secondary = false,
    this.plain = false,
    this.danger = false,
    this.add = false,
    this.large = false,
    this.outlined = false,
  });
  final String label;
  final VoidCallback? onTap;
  final bool secondary, danger, add, large, plain, outlined;
  @override
  Widget build(BuildContext context) {
    final l = PiPageLayout(context);
    if (add && !l.tablet) {
      return LearningAction(label, onTap, plus: true, large: large);
    }
    return FilledButton(
      style: PiPressTheme.buttonStyle(
        FilledButton.styleFrom(
          backgroundColor: outlined
              ? Colors.white
              : danger
              ? const Color(0xffffe7ea)
              : secondary
              ? plain
                    ? const Color(0xfff2f2f3)
                    : const Color(0x50ffffff)
              : piPageInk,
          foregroundColor: outlined
              ? piPageInk
              : danger
              ? piPageRed
              : secondary
              ? piPageInk
              : Colors.white,
          disabledBackgroundColor: const Color(0xffb5b6b9),
          disabledForegroundColor: Colors.white,
          textStyle: TextStyle(
            fontFamily: l.fontFamily,
            fontSize: l.body,
            fontWeight: secondary ? FontWeight.w500 : FontWeight.w600,
          ),
          minimumSize: Size(
            add ? 78 : (l.tablet ? 100 : 78),
            outlined ? 46 : 40,
          ),
          padding: EdgeInsets.symmetric(
            horizontal: l.tablet ? 17 : 12,
            vertical: 7,
          ),
          side: outlined
              ? const BorderSide(color: Color(0xffaaaab0))
              : secondary
              ? const BorderSide(color: Colors.white, width: 1.5)
              : null,
          shape: add || outlined
              ? RoundedRectangleBorder(borderRadius: BorderRadius.circular(10))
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
                const SizedBox(width: 7),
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

/// Measure only the short list of menu choices. Position after wrapping.
class _MenuPosition extends SingleChildLayoutDelegate {
  const _MenuPosition(this.anchor, this.safe, this.grouped);
  final Rect anchor;
  final EdgeInsets safe;
  final bool grouped;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    final r = safe.deflateRect(Offset.zero & constraints.biggest);
    final w = math.max(0.0, r.width);
    // Leave a stable checkmark column even when the selection changes.
    final minWidth = grouped
        ? (constraints.maxWidth * .325).clamp(184.0, 260.0)
        : 124.0;
    return BoxConstraints(
      minWidth: math.min(minWidth, w),
      maxWidth: w,
      maxHeight: math
          .max(anchor.top - r.top, r.bottom - anchor.bottom)
          .clamp(0.0, math.max(0.0, r.height)),
    );
  }

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final r = safe.deflateRect(Offset.zero & size);
    final below = r.bottom - anchor.bottom;
    final above = anchor.top - r.top;
    final y = childSize.height > below && above > below
        ? anchor.top - childSize.height
        : anchor.bottom;
    return Offset(
      (anchor.right - childSize.width).clamp(
        r.left,
        math.max(r.left, r.right - childSize.width),
      ),
      y.clamp(r.top, math.max(r.top, r.bottom - childSize.height)),
    );
  }

  @override
  bool shouldRelayout(_MenuPosition old) =>
      anchor != old.anchor || safe != old.safe || grouped != old.grouped;
}

Future<T?> _openCard<T>(
  BuildContext anchor, {
  required List<PopupMenuEntry<T>> items,
  bool grouped = false,
}) => showPiMenuCard<T>(
  anchor,
  grouped: grouped,
  builder: (_) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: items,
  ),
);

Future<T?> showPiMenuCard<T>(
  BuildContext anchor, {
  required WidgetBuilder builder,
  double? width,
  Rect? globalAnchor,
  bool alignLeft = false,
  bool grouped = false,
  bool capsule = false,
}) {
  final theme = Theme.of(anchor);
  final dark = width != null && theme.brightness == Brightness.dark;
  final radius = BorderRadius.circular(capsule ? 999 : 14);
  FocusManager.instance.primaryFocus?.unfocus();
  final nav = Navigator.of(anchor);
  final labels = MaterialLocalizations.of(anchor);
  final reduced = MediaQuery.disableAnimationsOf(anchor);
  return showGeneralDialog<T>(
    context: anchor,
    useRootNavigator: false,
    barrierDismissible: true,
    barrierLabel: labels.modalBarrierDismissLabel,
    barrierColor: Colors.transparent,
    transitionDuration: reduced
        ? Duration.zero
        : const Duration(milliseconds: 150),
    transitionBuilder: (_, animation, _, child) =>
        FadeTransition(opacity: animation, child: child),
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

        var rect = globalAnchor == null
            ? MatrixUtils.transformRect(
                box.getTransformTo(overlay),
                Offset.zero & box.size,
              )
            : Rect.fromPoints(
                overlay.globalToLocal(globalAnchor.topLeft),
                overlay.globalToLocal(globalAnchor.bottomRight),
              );
        if (alignLeft && width != null) {
          rect = Rect.fromLTWH(rect.left, rect.top, width, rect.height);
        }
        final safe = MediaQuery.paddingOf(ctx) + const EdgeInsets.all(10);
        return CustomSingleChildLayout(
          delegate: _MenuPosition(rect, safe, grouped),
          child: ScaleTransition(
            alignment: rect.center.dy > viewport.maxHeight / 2
                ? Alignment.bottomRight
                : Alignment.topRight,
            scale: Tween<double>(
              begin: .92,
              end: 1,
            ).animate(animation.drive(CurveTween(curve: Curves.easeOutCubic))),
            child: IntrinsicWidth(
              child: Semantics(
                role: SemanticsRole.menu,
                scopesRoute: true,
                namesRoute: true,
                explicitChildNodes: true,
                label: labels.popupMenuLabel,
                child: Theme(
                  data: theme,
                  child: PiPressTheme(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        borderRadius: radius,
                        boxShadow: const [
                          BoxShadow(
                            color: Color(0x15000000),
                            blurRadius: 16,
                            offset: Offset(0, 5),
                          ),
                          BoxShadow(
                            color: Color(0x08000000),
                            blurRadius: 4,
                            offset: Offset(0, 1),
                          ),
                        ],
                      ),
                      child: Material(
                        color: dark ? theme.colorScheme.surface : Colors.white,
                        surfaceTintColor: Colors.transparent,
                        shape: RoundedRectangleBorder(
                          borderRadius: radius,
                          side: BorderSide(
                            color: dark
                                ? theme.dividerColor
                                : const Color(0xffe2e2e4),
                          ),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: SingleChildScrollView(
                          primary: false,
                          padding: capsule
                              ? EdgeInsets.zero
                              : const EdgeInsets.symmetric(vertical: 6),
                          child: SizedBox(
                            width: width,
                            child: Builder(builder: builder),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    ),
  );
}

class PiPageMenu<T> extends StatelessWidget {
  const PiPageMenu({
    super.key,
    required this.tooltip,
    required this.items,
    required this.onSelected,
    this.filter = false,
    this.management = false,
    this.grouped = false,
    this.active = false,
    this.enabled = true,
  });
  final String tooltip;
  final bool filter, grouped, active, enabled, management;
  final List<PopupMenuEntry<T>> items;
  final ValueChanged<T> onSelected;
  @override
  Widget build(BuildContext context) {
    final l = PiPageLayout(context);
    final iconSize = switch ((l.tablet, management)) {
      (true, _) => filter ? 26.0 : 23.0,
      (false, true) => filter ? 20.0 : 14.0,
      (false, false) => filter ? 22.0 : 20.0,
    };
    return IconButton(
      style: PiPressTheme.buttonStyle(),
      constraints: const BoxConstraints(minHeight: 48, minWidth: 48),
      tooltip: tooltip,
      padding: EdgeInsets.zero,
      icon: LearningGlyph(
        filter ? Mark.sortDescending : Mark.more,
        size: iconSize,
        color: active ? piPageBlue : piPageInk,
      ),
      onPressed: enabled
          ? () async {
              final value = await _openCard(
                context,
                items: items,
                grouped: grouped,
              );
              if (value != null && context.mounted) onSelected(value);
            }
          : null,
    );
  }
}

const piMenuDivider = PopupMenuDivider(
  height: 12,
  thickness: 1,
  color: piPageLine,
  indent: 14,
  endIndent: 14,
);

PopupMenuItem<T> piMenuItem<T>(
  BuildContext context,
  T value,
  String label, {
  Mark? icon,
  bool selected = false,
  bool danger = false,
  bool divider = false,
}) {
  final l = PiPageLayout(context);
  return PopupMenuItem<T>(
    padding: EdgeInsets.symmetric(horizontal: l.menuInset - 5),
    height: 48,
    value: value,
    child: Container(
      constraints: const BoxConstraints(minHeight: 48),
      decoration: divider
          ? const BoxDecoration(
              border: Border(top: BorderSide(color: piPageLine)),
            )
          : null,
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 6),
      child: Row(
        children: [
          if (icon != null) ...[
            LearningGlyph(
              icon,
              size: l.menuIcon,
              color: danger ? piPageRed : piPageInk,
            ),
            SizedBox(width: l.tablet ? 11 : 9),
          ],
          Expanded(
            child: Text(
              label,
              style: l.type(l.menuFont, color: danger ? piPageRed : piPageInk),
            ),
          ),
          if (selected) ...[
            const SizedBox(width: 8),
            LearningGlyph(Mark.check, size: l.menuFont, color: piPageInk),
          ],
        ],
      ),
    ),
  );
}

PopupMenuItem<T> piMenuTitle<T>(BuildContext context, String title) {
  final l = PiPageLayout(context);
  return PopupMenuItem<T>(
    enabled: false,
    height: l.tablet ? 32 : 29,
    padding: EdgeInsets.symmetric(horizontal: l.menuInset),
    child: Text(title, style: l.type(l.menuFont - 2, color: piPageSecondary)),
  );
}

Future<T?> piDropdown<T>(
  BuildContext anchor,
  Map<T, String> options,
  T? selected, {
  Mark Function(T)? icon,
}) {
  return _openCard(
    anchor,
    items: [
      for (final e in options.entries)
        piMenuItem(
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

class PiPageBody extends StatelessWidget {
  const PiPageBody({super.key, required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => SafeArea(
    child: Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 980),
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: PiPageLayout(context).gutter,
          ),
          child: child,
        ),
      ),
    ),
  );
}

class PiSection extends StatelessWidget {
  const PiSection(
    this.title, {
    super.key,
    this.trailing,
    this.compactTop = false,
  });
  final String title;
  final Widget? trailing;
  final bool compactTop;
  @override
  Widget build(BuildContext context) {
    final l = PiPageLayout(context);
    return Container(
      margin: EdgeInsets.only(top: l.tablet ? 16 : (compactTop ? 4 : 10)),
      constraints: const BoxConstraints(minHeight: 48),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: piPageLine)),
      ),
      child: Row(
        children: [
          Expanded(child: Text(title, style: l.heading)),
          ?trailing,
        ],
      ),
    );
  }
}

class PiSearchRow extends StatelessWidget {
  const PiSearchRow({
    super.key,
    required this.search,
    required this.focus,
    required this.hint,
    required this.changed,
    required this.filter,
  });
  final TextEditingController search;
  final FocusNode focus;
  final String hint;
  final VoidCallback changed;
  final Widget filter;
  @override
  Widget build(BuildContext context) {
    final l = PiPageLayout(context);
    return Padding(
      padding: EdgeInsets.only(top: l.tablet ? 11 : 6),
      child: Row(
        children: [
          Expanded(
            child: PiPageSearch(
              controller: search,
              focus: focus,
              hint: hint,
              changed: changed,
            ),
          ),
          SizedBox(width: l.tablet ? 14 : 6),
          filter,
        ],
      ),
    );
  }
}

/// Keep primary and secondary lines on the same baseline across list types.
class PiListRow extends StatelessWidget {
  const PiListRow({
    super.key,
    required this.leading,
    required this.title,
    required this.subtitle,
    required this.trailing,
    required this.onTap,
    this.leadingBadge,
    this.status,
  });
  final Widget leading, trailing;
  final Widget? leadingBadge;
  final String title, subtitle;
  final String? status;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final l = PiPageLayout(context);
    return InkWell(
      onTap: onTap,
      child: Container(
        constraints: BoxConstraints(
          minHeight: l.tablet ? 78 : LearningPhone.rowHeight,
        ),
        decoration: const BoxDecoration(
          border: Border(bottom: BorderSide(color: piPageLine)),
        ),
        padding: EdgeInsets.symmetric(vertical: l.tablet ? 10 : 8),
        child: Row(
          children: [
            SizedBox.square(
              dimension: l.tablet ? 48 : LearningPhone.icon,
              child: Stack(
                clipBehavior: Clip.none,
                alignment: Alignment.center,
                children: [
                  leading,
                  if (leadingBadge != null)
                    Positioned(top: -5, right: -7, child: leadingBadge!),
                ],
              ),
            ),
            SizedBox(width: l.tablet ? 16 : LearningPhone.iconGap),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: l.type(
                      l.tablet ? l.rowTitle : LearningPhone.body,
                      bold: true,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text.rich(
                    TextSpan(
                      children: [
                        if (status != null) ...[
                          TextSpan(
                            text: status,
                            style: const TextStyle(color: piPageRed),
                          ),
                          const TextSpan(text: ' · '),
                        ],
                        TextSpan(text: subtitle),
                      ],
                    ),
                    style: l.secondary,
                    maxLines:
                        MediaQuery.textScalerOf(context).scale(l.caption) > 20
                        ? 3
                        : 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
            const SizedBox(width: 6),
            trailing,
          ],
        ),
      ),
    );
  }
}

/// Place in a SliverFillRemaining(hasScrollBody: false) or a scrollable.
class PiPageStateView extends StatelessWidget {
  const PiPageStateView({
    super.key,
    required this.title,
    this.art,
    this.description,
    this.action,
  });
  final String title;
  final Widget? art, description, action;
  @override
  Widget build(BuildContext context) {
    final l = PiPageLayout(context);
    final short = MediaQuery.sizeOf(context).height < 540;
    return Align(
      alignment: const Alignment(0, -.18),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 18),
        child: DefaultTextStyle(
          textAlign: TextAlign.center,
          style: l.type(l.body, color: piPageSecondary),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (art != null) ...[
                ExcludeSemantics(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      maxHeight: short
                          ? 112
                          : l.tablet
                          ? 232
                          : 156,
                    ),
                    child: FittedBox(fit: BoxFit.scaleDown, child: art),
                  ),
                ),
                SizedBox(
                  height: short
                      ? 16
                      : l.tablet
                      ? 40
                      : 26,
                ),
              ],
              Text(
                title,
                textAlign: TextAlign.center,
                style: l.type(l.title + 2, bold: true),
              ),
              if (description != null) ...[
                const SizedBox(height: 10),
                description!,
              ],
              if (action != null) ...[
                SizedBox(height: short ? 14 : 26),
                action!,
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Static placeholder. Keep out of the accessibility tree except for one label.
class PiListSkeleton extends StatelessWidget {
  const PiListSkeleton({super.key, this.groups = 1, this.search = false});
  final int groups;
  final bool search;
  @override
  Widget build(BuildContext context) {
    final l = PiPageLayout(context);
    Widget block(double height, {double? width, double radius = 9}) =>
        Container(
          height: height,
          width: width,
          decoration: BoxDecoration(
            color: const Color(0xffededef),
            borderRadius: BorderRadius.circular(radius),
          ),
        );
    return Semantics(
      label: '正在读取',
      liveRegion: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (search) ...[
            SizedBox(height: l.tablet ? 11 : 6),
            block(l.tablet ? 48 : LearningPhone.searchHeight),
          ],
          for (var section = 0; section < groups; section++) ...[
            if (groups > 1) ...[
              const SizedBox(height: 30),
              block(18, width: 94),
              const SizedBox(height: 14),
              const Divider(height: 1, color: piPageLine),
            ],
            for (var i = 0; i < 2; i++) ...[
              SizedBox(
                height: l.tablet ? 78 : LearningPhone.rowHeight,
                child: Row(
                  children: [
                    block(
                      l.tablet ? 40 : LearningPhone.icon,
                      width: l.tablet ? 40 : LearningPhone.icon,
                      radius: section == 0 ? 20 : 8,
                    ),
                    SizedBox(width: l.tablet ? 18 : LearningPhone.iconGap),
                    Expanded(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          FractionallySizedBox(
                            widthFactor: .36,
                            child: block(15),
                          ),
                          const SizedBox(height: 9),
                          FractionallySizedBox(
                            widthFactor: i == 0 ? .51 : .64,
                            child: block(13),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1, color: piPageLine),
            ],
          ],
        ],
      ),
    );
  }
}
