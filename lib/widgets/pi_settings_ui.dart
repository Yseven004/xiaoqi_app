import 'package:flutter/material.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'pi_page.dart';
import 'pi_press_theme.dart';

const settingsGround = Color(0xfff7f7f8);
const settingsMuted = Color(0xff676a70);
const settingsEdge = Color(0xffe2e3e6);

AppBar settingsBar(
  BuildContext context,
  String title, {
  List<Widget>? actions,
}) {
  final tablet = PiPageLayout(context).tablet;
  return AppBar(
    centerTitle: true,
    backgroundColor: settingsGround,
    foregroundColor: piPageInk,
    surfaceTintColor: Colors.transparent,
    elevation: 0,
    scrolledUnderElevation: 0,
    titleSpacing: 0,
    leadingWidth: 62,
    toolbarHeight: tablet ? 64 : 58,
    leading: Navigator.canPop(context)
        ? Center(
            child: IconButton(
              tooltip: MaterialLocalizations.of(context).backButtonTooltip,
              style: PiPressTheme.buttonStyle(),
              onPressed: () => Navigator.maybePop(context),
              padding: EdgeInsets.zero,
              icon: CircleAvatar(
                radius: tablet ? 18 : 17,
                backgroundColor: const Color(0xffededee),
                child: const Icon(
                  PhosphorIconsRegular.caretLeft,
                  size: 19,
                  color: piPageInk,
                ),
              ),
            ),
          )
        : null,
    title: Text(
      title,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: tablet ? 18 : 17,
        fontWeight: FontWeight.w500,
        color: piPageInk,
      ),
    ),
    actions: actions == null ? null : [...actions, const SizedBox(width: 7)],
  );
}

class SettingsBody extends StatelessWidget {
  const SettingsBody({super.key, required this.children});
  final List<Widget> children;
  @override
  Widget build(BuildContext context) {
    final l = PiPageLayout(context);
    return SafeArea(
      top: false,
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 800),
          child: ListView(
            padding: EdgeInsets.fromLTRB(l.gutter, 8, l.gutter, 30),
            children: children,
          ),
        ),
      ),
    );
  }
}

class SettingsGroup extends StatelessWidget {
  const SettingsGroup({
    super.key,
    this.title,
    this.trailing,
    required this.children,
  });
  final String? title;
  final Widget? trailing;
  final List<Widget> children;
  @override
  Widget build(BuildContext context) {
    final l = PiPageLayout(context);
    final inset = l.tablet ? 19.0 : 16.0;
    return Padding(
      padding: EdgeInsets.only(bottom: l.tablet ? 28 : 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (title != null)
            Padding(
              padding: EdgeInsets.fromLTRB(inset, 0, inset, 9),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      title!,
                      style: l.type(l.tablet ? 14 : 13, color: settingsMuted),
                    ),
                  ),
                  ?trailing,
                ],
              ),
            ),
          Material(
            color: Colors.white,
            borderRadius: BorderRadius.circular(17),
            clipBehavior: Clip.antiAlias,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: children,
            ),
          ),
        ],
      ),
    );
  }
}

class SettingsRow extends StatelessWidget {
  const SettingsRow({
    super.key,
    required this.title,
    this.icon,
    this.leading,
    this.detail,
    this.value,
    this.onTap,
    this.arrow = true,
    this.profile = false,
  });
  final String title;
  final IconData? icon;
  final Widget? leading;
  final String? detail, value;
  final VoidCallback? onTap;
  final bool arrow, profile;
  @override
  Widget build(BuildContext context) {
    final l = PiPageLayout(context);
    final inset = l.tablet ? 19.0 : 16.0;
    final narrow =
        MediaQuery.sizeOf(context).width < 360 ||
        MediaQuery.textScalerOf(context).scale(16) > 20;
    final extra = value == null
        ? null
        : Text(
            value!,
            softWrap: true,
            style: l.type(l.body - 1, color: settingsMuted),
          );
    return MergeSemantics(
      child: InkWell(
        onTap: onTap,
        overlayColor: const WidgetStatePropertyAll(Colors.transparent),
        splashFactory: NoSplash.splashFactory,
        child: Container(
          constraints: BoxConstraints(
            minHeight: profile ? (l.tablet ? 76 : 71) : (l.tablet ? 56 : 54),
          ),
          padding: EdgeInsets.symmetric(
            horizontal: inset,
            vertical: detail == null ? 9 : 12,
          ),
          child: Row(
            children: [
              if (leading != null || icon != null) ...[
                leading ??
                    Icon(icon, color: piPageInk, size: l.tablet ? 22 : 21),
                SizedBox(width: l.tablet ? 15 : 13),
              ],
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: profile ? 1 : 2,
                      overflow: TextOverflow.ellipsis,
                      style: l
                          .type(profile ? l.rowTitle + 1 : l.rowTitle)
                          .copyWith(
                            fontWeight: profile
                                ? FontWeight.w500
                                : FontWeight.w400,
                          ),
                    ),
                    if (detail != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(
                          detail!,
                          style: l.type(
                            l.tablet ? 14 : 13,
                            color: settingsMuted,
                          ),
                        ),
                      ),
                    if (narrow && extra != null) extra,
                  ],
                ),
              ),
              if (!narrow && extra != null) ...[
                const SizedBox(width: 8),
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth:
                        MediaQuery.sizeOf(context).width.clamp(0, 800) * .43,
                  ),
                  child: extra,
                ),
              ],
              if (onTap != null && arrow) ...[
                const SizedBox(width: 10),
                const Icon(
                  PhosphorIconsRegular.caretRight,
                  size: 17,
                  color: Color(0xffa2a5ab),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class SettingsValue extends StatelessWidget {
  const SettingsValue(this.label, this.value, {super.key});
  final String label, value;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 16),
    constraints: const BoxConstraints(minHeight: 52),
    child: Row(
      children: [
        Expanded(
          flex: 2,
          child: Text(
            label,
            style: const TextStyle(color: settingsMuted, fontSize: 15),
          ),
        ),
        const SizedBox(width: 8),
        Flexible(
          flex: 3,
          fit: FlexFit.tight,
          child: Text(
            value,
            textAlign: TextAlign.end,
            style: const TextStyle(color: piPageInk, fontSize: 16),
          ),
        ),
      ],
    ),
  );
}
