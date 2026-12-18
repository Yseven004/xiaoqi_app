import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';

/// A flat menu trigger. The surrounding toolbar owns separators and spacing.
class ComposerActionCapsule extends StatelessWidget {
  const ComposerActionCapsule({
    required this.label,
    this.iconAsset,
    this.art,
    this.compactHome = false,
    this.icon,
    required this.expanded,
    this.onTap,
    super.key,
  }) : assert((icon == null) != (iconAsset == null));

  final String label;
  final Widget? art;
  final bool compactHome;
  final String? iconAsset;
  final IconData? icon;
  final bool expanded;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final ink = Theme.of(context).colorScheme.onSurface;
    final width = MediaQuery.sizeOf(context).width;
    final compact = width < 480;
    final tight = compactHome || width < 365;
    final scale = compactHome ? .9 : 1.0;
    return Semantics(
      button: true,
      enabled: onTap != null,
      expanded: expanded,
      label: label,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(10),
          child: ExcludeSemantics(
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48, minWidth: 48),
              child: Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: tight
                      ? 2
                      : compact
                      ? 4
                      : 9,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (art case final artwork?)
                      SizedBox.square(
                        dimension: tight ? 20 : 24,
                        child: artwork,
                      )
                    else if (icon != null)
                      Icon(icon, size: tight ? 16 * scale : 19, color: ink)
                    else
                      SvgPicture.asset(
                        iconAsset!,
                        width: 19,
                        height: 19,
                        colorFilter: ColorFilter.mode(ink, BlendMode.srcIn),
                      ),
                    SizedBox(
                      width: tight
                          ? 3
                          : compact
                          ? 4
                          : 7,
                    ),
                    Flexible(
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: ink,
                          fontSize: 14 * scale,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                    SizedBox(
                      width: tight
                          ? 2
                          : compact
                          ? 3
                          : 6,
                    ),
                    Icon(
                      PhosphorIconsRegular.caretDown,
                      size: tight ? 11 * scale : 13,
                      color: ink.withValues(alpha: .68),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
