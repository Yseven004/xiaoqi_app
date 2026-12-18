import 'dart:ui' as ui;

import 'package:flutter/material.dart';

/// Keeps the current sky and the original focus scope behind both login flows.
Future<bool> showPiLoginForm(
  BuildContext context, {
  required String name,
  required WidgetBuilder builder,
}) async {
  final reduced = MediaQuery.disableAnimationsOf(context);
  final route = RawDialogRoute<bool>(
    settings: RouteSettings(name: name),
    barrierDismissible: false,
    barrierColor: const Color(0x38203e62),
    transitionDuration: reduced
        ? Duration.zero
        : const Duration(milliseconds: 210),
    pageBuilder: (context, _, _) => builder(context),
    transitionBuilder: (context, animation, _, child) {
      if (reduced) return child;
      final progress = animation.drive(CurveTween(curve: Curves.easeOutCubic));
      return FadeTransition(
        opacity: progress,
        child: SlideTransition(
          position: Tween(
            begin: const Offset(0, .012),
            end: Offset.zero,
          ).animate(progress),
          child: child,
        ),
      );
    },
  );
  final result = await Navigator.of(context, rootNavigator: true).push(route);
  await route.completed;
  return result == true;
}

class PiLoginForm extends StatelessWidget {
  const PiLoginForm({
    required this.title,
    required this.detail,
    required this.fields,
    required this.action,
    required this.onSubmit,
    required this.busy,
    super.key,
  });

  final String title, detail, action;
  final List<Widget> fields;
  final VoidCallback? onSubmit;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    const ink = Color(0xff102e53);
    const tint = Color(0xff164a80);
    const small = TextStyle(
      color: Color(0xff435d74),
      height: 1.55,
      fontSize: 14,
    );
    final highContrast = MediaQuery.highContrastOf(context);
    final theme = Theme.of(context);
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(14),
      borderSide: BorderSide(
        color: highContrast ? ink : const Color(0x5544627d),
      ),
    );
    final controlsTheme = theme.copyWith(
      textSelectionTheme: const TextSelectionThemeData(
        cursorColor: tint,
        selectionHandleColor: tint,
        selectionColor: Color(0x33164a80),
      ),
      inputDecorationTheme: InputDecorationThemeData(
        filled: true,
        fillColor: const Color(0xd9ffffff),
        border: border,
        enabledBorder: border,
        focusedBorder: border.copyWith(
          borderSide: const BorderSide(color: tint, width: 1.6),
        ),
        floatingLabelStyle: const TextStyle(color: ink),
        labelStyle: small,
        hintStyle: small,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 16,
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: tint,
          minimumSize: const Size(64, 48),
        ),
      ),
    );
    final actions = OverflowBar(
      spacing: 12,
      overflowSpacing: 6,
      alignment: MainAxisAlignment.end,
      overflowAlignment: OverflowBarAlignment.end,
      children: [
        TextButton(
          onPressed: busy ? null : () => Navigator.of(context).pop(false),
          child: const Text('取消'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            minimumSize: const Size(108, 48),
            backgroundColor: ink,
            foregroundColor: Colors.white,
            padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 12),
          ),
          onPressed: onSubmit,
          child: Text(action, textAlign: TextAlign.center),
        ),
      ],
    );
    final content = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => FocusManager.instance.primaryFocus?.unfocus(),
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              header: true,
              child: Text(
                title,
                style: const TextStyle(
                  color: ink,
                  fontSize: 22,
                  height: 1.36,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            const SizedBox(height: 7),
            Text(detail, style: small),
            const SizedBox(height: 23),
            ...fields,
            const SizedBox(height: 20),
            actions,
          ],
        ),
      ),
    );
    return PopScope(
      canPop: !busy,
      child: SafeArea(
        child: Dialog(
          backgroundColor: Colors.transparent,
          elevation: 0,
          constraints: const BoxConstraints(maxWidth: 406),
          insetPadding: const EdgeInsets.symmetric(
            horizontal: 18,
            vertical: 16,
          ),
          insetAnimationDuration: Duration.zero,
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(27),
              boxShadow: const [
                BoxShadow(
                  color: Color(0x29274367),
                  blurRadius: 32,
                  offset: Offset(0, 12),
                ),
              ],
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(27),
              child: BackdropFilter(
                enabled: !highContrast,
                filter: ui.ImageFilter.blur(sigmaX: 16, sigmaY: 16),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: highContrast
                        ? Colors.white
                        : const Color(0xe8f7fbff),
                    borderRadius: BorderRadius.circular(27),
                    border: Border.all(color: Colors.white),
                  ),
                  child: Theme(data: controlsTheme, child: content),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
