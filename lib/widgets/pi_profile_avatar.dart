import 'package:flutter/material.dart';

import '../services/pi_profile_store.dart';

class PiProfileAvatar extends StatelessWidget {
  const PiProfileAvatar({
    super.key,
    required this.profile,
    required this.size,
    this.borderRadius,
    this.outlined = false,
  });

  final PiProfile profile;
  final double size;
  final BorderRadius? borderRadius;
  final bool outlined;

  @override
  Widget build(BuildContext context) {
    final radius = borderRadius ?? BorderRadius.circular(size / 2);
    final bytes = profile.avatarBytes;
    final fallback = Image.asset(
      'assets/images/pi_default_avatar.png',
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
        child: outlined
            ? DecoratedBox(
                position: DecorationPosition.foreground,
                decoration: BoxDecoration(
                  borderRadius: radius,
                  border: Border.all(color: const Color(0xFFA0A9B2)),
                ),
                child: avatar,
              )
            : avatar,
      ),
    );
  }
}
