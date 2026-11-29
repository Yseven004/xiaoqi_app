import 'package:flutter/material.dart';

ColorScheme monochromeSurfaceScheme(bool dark) =>
    ColorScheme.fromSeed(
      seedColor: const Color(0xFF3D3D3D),
      brightness: dark ? Brightness.dark : Brightness.light,
      dynamicSchemeVariant: DynamicSchemeVariant.monochrome,
    ).copyWith(
      surface: dark ? const Color(0xFF191B1E) : Colors.white,
      surfaceContainerLow: dark
          ? const Color(0xFF232527)
          : const Color(0xFFF7F7F8),
      onSurface: dark ? const Color(0xFFF2F2F2) : const Color(0xFF24272C),
      onSurfaceVariant: dark
          ? const Color(0xFFBFBFBF)
          : const Color(0xFF555B62),
      outlineVariant: dark ? const Color(0xFF494949) : const Color(0xFFE0E0E0),
    );

ThemeData agentSurfaceTheme(BuildContext context, {Brightness? brightness}) {
  final base = Theme.of(context);
  final colors = monochromeSurfaceScheme(
    (brightness ?? base.brightness) == Brightness.dark,
  );
  return base.copyWith(
    brightness: colors.brightness,
    colorScheme: colors.copyWith(
      primary: colors.onSurface,
      onPrimary: colors.surface,
      error: colors.onSurface,
      onError: colors.surface,
    ),
    textTheme: base.textTheme.apply(
      bodyColor: colors.onSurface,
      displayColor: colors.onSurface,
    ),
    iconTheme: base.iconTheme.copyWith(color: colors.onSurface),
    textSelectionTheme: TextSelectionThemeData(
      cursorColor: colors.onSurface,
      selectionColor: colors.onSurface.withValues(alpha: .22),
      selectionHandleColor: colors.onSurface,
    ),
  );
}
