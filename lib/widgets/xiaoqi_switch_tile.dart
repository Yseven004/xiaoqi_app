import 'package:flutter/material.dart';

class XiaoqiSwitchTile extends StatelessWidget {
  const XiaoqiSwitchTile({
    super.key,
    required this.title,
    required this.value,
    required this.onChanged,
    this.subtitle,
    this.leading,
    this.onRetry,
  });

  final String title;
  final String? subtitle;
  final Widget? leading;
  final bool? value;
  final ValueChanged<bool>? onChanged;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final currentValue = value;
    final toggle = onChanged;
    final description = subtitle;
    return MergeSemantics(
      child: Semantics(
        toggled: currentValue,
        child: ListTile(
          contentPadding: EdgeInsets.zero,
          minTileHeight: 64,
          internalAddSemanticForOnTap: onRetry != null,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          leading: leading,
          title: Text(
            title,
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w500),
          ),
          subtitle: description == null
              ? null
              : Text(
                  description,
                  style: const TextStyle(
                    fontSize: 14,
                    color: Color(0xFF6B6B6B),
                  ),
                ),
          trailing: _SwitchIndicator(value: currentValue),
          onTap:
              onRetry ??
              (toggle != null && currentValue != null
                  ? () => toggle(!currentValue)
                  : null),
        ),
      ),
    );
  }
}

class _SwitchIndicator extends StatelessWidget {
  const _SwitchIndicator({required this.value});

  final bool? value;

  @override
  Widget build(BuildContext context) {
    const width = 44.0;
    const height = 24.0;
    const inset = 2.0;
    const thumbSize = height - 2 * inset;
    const travel = width - 2 * inset - thumbSize;
    const trackRadius = BorderRadius.all(Radius.circular(height / 2));
    if (value == null) {
      return const SizedBox(
        width: width,
        height: height,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: Color(0xFFD5D8DE),
            borderRadius: trackRadius,
          ),
        ),
      );
    }
    final direction = Directionality.of(context) == TextDirection.ltr ? 1 : -1;

    return RepaintBoundary(
      child: SizedBox(
        width: width,
        height: height,
        child: TweenAnimationBuilder<double>(
          tween: Tween(end: value == true ? 1.0 : 0.0),
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 200),
          curve: Curves.easeOut,
          child: const DecoratedBox(
            decoration: BoxDecoration(
              color: Colors.white,
              shape: BoxShape.circle,
            ),
            child: SizedBox.square(dimension: thumbSize),
          ),
          builder: (context, progress, thumb) => DecoratedBox(
            decoration: BoxDecoration(
              color: Color.lerp(
                const Color(0xFF858784),
                const Color(0xFF247344),
                progress,
              ),
              borderRadius: trackRadius,
            ),
            child: Padding(
              padding: const EdgeInsets.all(inset),
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: Transform.translate(
                  offset: Offset(travel * progress * direction, 0),
                  child: thumb,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
