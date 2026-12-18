import 'package:flutter/widgets.dart';

/// Shared two-row layout for the main composer and focused reading chat.
enum ComposerLayout {
  phone(21.6, 102, EdgeInsets.fromLTRB(6, 7, 6, 4), 0),
  tablet(24, 112, EdgeInsets.all(8), 4);

  const ComposerLayout(
    this.radius,
    this.minHeight,
    this.padding,
    this.actionGap,
  );

  static const double tapSize = 48;
  final double radius;
  final double minHeight;
  final EdgeInsets padding;
  final double actionGap;
}
