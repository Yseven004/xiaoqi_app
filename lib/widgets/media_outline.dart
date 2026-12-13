import 'package:flutter/material.dart';

/// A one logical pixel edge painted over media, never into its file.
const mediaOutline = Border.fromBorderSide(
  BorderSide(color: Color(0xFFA0A9B2)),
);

/// Keep light images visible without changing the thumbnail's layout or bytes.
class OutlinedMedia extends StatelessWidget {
  const OutlinedMedia({super.key, required this.child, required this.radius});

  final Widget child;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final corners = BorderRadius.circular(radius);
    return DecoratedBox(
      position: DecorationPosition.foreground,
      decoration: BoxDecoration(borderRadius: corners, border: mediaOutline),
      child: ClipRRect(borderRadius: corners, child: child),
    );
  }
}
