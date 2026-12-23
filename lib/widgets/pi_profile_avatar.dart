import 'package:flutter/material.dart';

import '../services/pi_profile_store.dart';
import 'media_outline.dart';

class PiProfileAvatar extends StatelessWidget {
  const PiProfileAvatar({super.key, required this.profile, required this.size});

  final PiProfile profile;
  final double size;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(size / 2);
    final bytes = profile.avatarBytes;
    final fallback = Image.asset(
      'assets/images/pi_default_avatar.webp',
      fit: BoxFit.cover,
    );
    final avatar = ClipRRect(
      borderRadius: radius,
      child: bytes == null
          ? fallback
          : Image.memory(
              bytes,
              fit: BoxFit.cover,
              errorBuilder: (context, error, stack) => fallback,
            ),
    );
    return ExcludeSemantics(
      child: SizedBox.square(
        dimension: size,
        child: DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: BoxDecoration(borderRadius: radius, border: mediaOutline),
          child: avatar,
        ),
      ),
    );
  }
}
