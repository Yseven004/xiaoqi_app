import 'package:flutter/material.dart';

import 'learning_controls.dart' show isLearningTablet;

/// Text and icons start at the content edge. Keep a generous tap height.
class ReplyContentAction extends StatelessWidget {
  const ReplyContentAction({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
  });

  final String label;
  final VoidCallback onPressed;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final tablet = isLearningTablet(context);
    final theme = Theme.of(context);
    return TextButton(
      onPressed: onPressed,
      style:
          TextButton.styleFrom(
            alignment: Alignment.centerLeft,
            padding: EdgeInsets.zero,
            minimumSize: const Size(40, 40),
            foregroundColor: theme.colorScheme.onSurface,
            textStyle: theme.textTheme.labelLarge?.copyWith(
              fontSize: tablet ? 14 : 13,
            ),
            splashFactory: NoSplash.splashFactory,
          ).copyWith(
            overlayColor: WidgetStateProperty.resolveWith(
              (states) => states.contains(WidgetState.pressed)
                  ? Colors.transparent
                  : null,
            ),
          ),
      child: icon == null
          ? Text(label)
          : Tooltip(
              message: label,
              child: Icon(icon, size: tablet ? 17 : 15),
            ),
    );
  }
}
