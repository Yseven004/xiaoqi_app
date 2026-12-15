import 'package:flutter/material.dart';

// Shared controls can opt in only when used inside this theme, including
// routes that combine PiPressTheme.data with another local theme.
class _PiPressScope extends ThemeExtension<_PiPressScope> {
  const _PiPressScope();

  @override
  _PiPressScope copyWith() => this;

  @override
  _PiPressScope lerp(_PiPressScope? other, double t) => this;
}

/// Removes transient pointer effects only inside the wrapped surface.
/// The control still owns its selected, disabled and keyboard focus states.
class PiPressTheme extends StatelessWidget {
  const PiPressTheme({super.key, required this.child});

  final Widget child;

  static ButtonStyle localStyle(BuildContext context, ButtonStyle style) =>
      Theme.of(context).extension<_PiPressScope>() == null
      ? style
      : buttonStyle(style);

  static bool _pointer(Set<WidgetState> states) =>
      states.contains(WidgetState.pressed) ||
      states.contains(WidgetState.hovered);

  static WidgetStateProperty<Color?> _overlay(
    WidgetStateProperty<Color?>? original,
  ) => WidgetStateProperty.resolveWith((states) {
    if (_pointer(states)) return Colors.transparent;
    return original?.resolve(states) ??
        (states.contains(WidgetState.focused) ? const Color(0x241268F3) : null);
  });

  /// A local styleFrom(foregroundColor: ...) supplies its own overlay, which
  /// takes precedence over the surrounding button theme. Wrap that style here.
  static ButtonStyle buttonStyle([
    ButtonStyle? original,
    double? restingElevation,
  ]) => (original ?? const ButtonStyle()).copyWith(
    splashFactory: NoSplash.splashFactory,
    overlayColor: _overlay(original?.overlayColor),
    elevation: original?.elevation == null && restingElevation == null
        ? null
        : WidgetStateProperty.resolveWith((states) {
            final rest = states.difference(const {
              WidgetState.pressed,
              WidgetState.hovered,
            });
            return original?.elevation?.resolve(rest) ??
                (states.contains(WidgetState.disabled)
                    ? null
                    : restingElevation);
          }),
  );

  static ThemeData data(ThemeData theme) {
    final date = theme.datePickerTheme;
    final time = theme.timePickerTheme;
    return theme.copyWith(
      extensions: [...theme.extensions.values, const _PiPressScope()],
      splashFactory: NoSplash.splashFactory,
      splashColor: Colors.transparent,
      highlightColor: Colors.transparent,
      hoverColor: Colors.transparent,
      textButtonTheme: TextButtonThemeData(
        style: buttonStyle(theme.textButtonTheme.style),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: buttonStyle(theme.filledButtonTheme.style, 0),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: buttonStyle(theme.outlinedButtonTheme.style),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: buttonStyle(
          theme.elevatedButtonTheme.style,
          theme.useMaterial3 ? 1 : 2,
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: buttonStyle(theme.iconButtonTheme.style),
      ),
      segmentedButtonTheme: theme.segmentedButtonTheme.copyWith(
        style: buttonStyle(theme.segmentedButtonTheme.style),
      ),
      switchTheme: theme.switchTheme.copyWith(
        overlayColor: _overlay(theme.switchTheme.overlayColor),
      ),
      radioTheme: theme.radioTheme.copyWith(
        overlayColor: _overlay(theme.radioTheme.overlayColor),
      ),
      checkboxTheme: theme.checkboxTheme.copyWith(
        overlayColor: _overlay(theme.checkboxTheme.overlayColor),
      ),
      tabBarTheme: theme.tabBarTheme.copyWith(
        splashFactory: NoSplash.splashFactory,
        overlayColor: _overlay(theme.tabBarTheme.overlayColor),
      ),
      datePickerTheme: date.copyWith(
        dayOverlayColor: _overlay(date.dayOverlayColor),
        yearOverlayColor: _overlay(date.yearOverlayColor),
        rangeSelectionOverlayColor: _overlay(date.rangeSelectionOverlayColor),
        cancelButtonStyle: buttonStyle(date.cancelButtonStyle),
        confirmButtonStyle: buttonStyle(date.confirmButtonStyle),
      ),
      timePickerTheme: time.copyWith(
        cancelButtonStyle: buttonStyle(time.cancelButtonStyle),
        confirmButtonStyle: buttonStyle(time.confirmButtonStyle),
      ),
    );
  }

  @override
  Widget build(BuildContext context) =>
      Theme(data: data(Theme.of(context)), child: child);
}
