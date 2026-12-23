import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'pi_press_theme.dart';

/// The palette of the hand-drawn login world. The illustration is the only
/// raster asset; the controls and notes stay native and use system fonts.
abstract final class PiLoginPalette {
  static const ink = Color(0xFF24211D);
  static const paper = Color(0xFFFDFDFB);
  static const card = Color(0xFFFFFDF8);
  static const button = Color(0xFF171614);
  static const blue = Color(0xFF4E6F91);
  static const secondary = Color(0xFF625C53);
  static const hint = Color(0xFF766F65);
  static const butter = Color(0xFFF7DE9B);
  static const coral = Color(0xFFE9897C);
  static const error = Color(0xFFB54B40);
}

abstract final class PiLoginText {
  static const noteTitle = TextStyle(
    color: PiLoginPalette.ink,
    fontSize: 25.5,
    height: 1.25,
    fontWeight: FontWeight.w700,
    letterSpacing: .2,
  );
  static const kicker = TextStyle(
    color: PiLoginPalette.blue,
    fontSize: 10.5,
    height: 1.2,
    fontWeight: FontWeight.w600,
    letterSpacing: 1.7,
  );
  static const detail = TextStyle(
    color: PiLoginPalette.secondary,
    fontSize: 13.5,
    height: 1.65,
    letterSpacing: .05,
  );
  static const label = TextStyle(
    color: Color(0xD124211D),
    fontSize: 13,
    height: 1.2,
    fontWeight: FontWeight.w500,
    letterSpacing: .2,
  );
  static const input = TextStyle(
    color: PiLoginPalette.ink,
    fontSize: 15.5,
    height: 1.2,
  );
  static const hint = TextStyle(
    color: PiLoginPalette.hint,
    fontSize: 15.5,
    height: 1.2,
  );
  static const fieldSide = TextStyle(
    color: PiLoginPalette.secondary,
    fontSize: 12,
    height: 1.2,
  );
  static const secondaryAction = TextStyle(
    color: PiLoginPalette.secondary,
    fontSize: 14,
    height: 1.2,
  );
  static const terms = TextStyle(
    color: Color(0xB824211D),
    fontSize: 11.5,
    height: 1.5,
    letterSpacing: .05,
  );
  static const error = TextStyle(
    color: PiLoginPalette.error,
    fontSize: 11.5,
    height: 1.5,
    letterSpacing: .05,
  );
  static const otpDigit = TextStyle(
    color: PiLoginPalette.ink,
    fontSize: 22,
    height: 1,
    fontWeight: FontWeight.w500,
  );
}

/// A short piece of striped washi tape that pins the paper notes in place.
class PiLoginTape extends StatelessWidget {
  const PiLoginTape({super.key, this.width = 92, this.height = 27});

  final double width;
  final double height;

  @override
  Widget build(BuildContext context) {
    return Transform.rotate(
      angle: -2.6 * math.pi / 180,
      child: CustomPaint(
        size: Size(width, height),
        painter: _TapePainter(),
      ),
    );
  }
}

class _TapePainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final shape = Path()
      ..moveTo(4, 3)
      ..lineTo(size.width - 4, 2)
      ..lineTo(size.width - 8, size.height - 1)
      ..lineTo(7, size.height - 2)
      ..close();
    canvas.drawShadow(shape, const Color(0x28000000), 2, false);
    canvas.save();
    canvas.clipPath(shape);
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = const Color(0xFFF6C7CE),
    );
    final stripe = Paint()..color = const Color(0xFFFCE8EB);
    for (double x = -size.height; x < size.width + size.height; x += 12) {
      final band = Path()
        ..moveTo(x, 0)
        ..lineTo(x + 5.5, 0)
        ..lineTo(x + 5.5 - size.height * .8, size.height)
        ..lineTo(x - size.height * .8, size.height)
        ..close();
      canvas.drawPath(band, stripe);
    }
    canvas.drawLine(
      Offset(8, 6),
      Offset(size.width - 9, 5),
      Paint()
        ..color = Colors.white.withValues(alpha: .34)
        ..strokeWidth = 1.4,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _TapePainter oldDelegate) => false;
}

class PiLoginPrimaryButton extends StatelessWidget {
  const PiLoginPrimaryButton({
    required this.label,
    required this.onPressed,
    super.key,
    this.height = 54,
    this.fontSize = 17,
    this.busy = false,
    this.focusNode,
  });

  final String label;
  final VoidCallback? onPressed;
  final double height;
  final double fontSize;
  final bool busy;
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) {
    final style = FilledButton.styleFrom(
      backgroundColor: PiLoginPalette.button,
      foregroundColor: const Color(0xFFFFFDF8),
      disabledBackgroundColor: const Color(0xFF8E8A83),
      disabledForegroundColor: const Color(0xFFFFFDF8),
      shape: const StadiumBorder(),
      padding: const EdgeInsets.symmetric(horizontal: 24),
      minimumSize: Size.fromHeight(height),
      elevation: 0,
      textStyle: TextStyle(
        fontSize: fontSize,
        fontWeight: FontWeight.w600,
        letterSpacing: 1.0,
        height: 1.2,
      ),
    );
    return SizedBox(
      width: double.infinity,
      child: FilledButton(
        focusNode: focusNode,
        style: PiPressTheme.localStyle(context, style),
        onPressed: busy ? null : onPressed,
        child: Text(label, textAlign: TextAlign.center),
      ),
    );
  }
}

class PiLoginCancelButton extends StatelessWidget {
  const PiLoginCancelButton({
    required this.onPressed,
    super.key,
    this.label = '取消',
    this.busy = false,
  });

  final VoidCallback? onPressed;
  final String label;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final style = TextButton.styleFrom(
      foregroundColor: PiLoginPalette.secondary,
      minimumSize: const Size.fromHeight(48),
      padding: EdgeInsets.zero,
      textStyle: PiLoginText.secondaryAction,
      shape: const StadiumBorder(),
    );
    return SizedBox(
      width: double.infinity,
      child: TextButton(
        style: PiPressTheme.localStyle(context, style),
        onPressed: busy ? null : onPressed,
        child: Text(label),
      ),
    );
  }
}

/// A compact underlined text action (for example "修改" next to a field label).
class PiLoginTextAction extends StatelessWidget {
  const PiLoginTextAction({
    required this.label,
    required this.onPressed,
    super.key,
    this.color,
  });

  final String label;
  final VoidCallback? onPressed;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final style = TextButton.styleFrom(
      foregroundColor: color ?? PiLoginPalette.secondary,
      minimumSize: const Size(48, 36),
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
      tapTargetSize: MaterialTapTargetSize.padded,
      textStyle: PiLoginText.fieldSide,
      shape: const StadiumBorder(),
    );
    return TextButton(
      style: PiPressTheme.localStyle(context, style),
      onPressed: onPressed,
      child: Text(label),
    );
  }
}

/// The small outlined pill used for "重新发送 39s".
class PiLoginPillButton extends StatelessWidget {
  const PiLoginPillButton({
    required this.label,
    required this.onPressed,
    super.key,
  });

  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null;
    final style = OutlinedButton.styleFrom(
      foregroundColor: enabled
          ? PiLoginPalette.ink
          : const Color(0xA624211D),
      side: BorderSide(
        color: Color(enabled ? 0x5524211D : 0x3024211D),
      ),
      minimumSize: const Size(0, 34),
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
      tapTargetSize: MaterialTapTargetSize.padded,
      shape: const StadiumBorder(),
      textStyle: const TextStyle(
        fontSize: 11.5,
        height: 1.2,
        fontWeight: FontWeight.w500,
        letterSpacing: .1,
      ),
    );
    return OutlinedButton(
      style: PiPressTheme.localStyle(context, style),
      onPressed: onPressed,
      child: Text(label),
    );
  }
}

class PiLoginFieldLabel extends StatelessWidget {
  const PiLoginFieldLabel({
    required this.label,
    super.key,
    this.trailing,
  });

  final String label;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(child: Text(label, style: PiLoginText.label)),
        ?trailing,
      ],
    );
  }
}

class PiLoginNoteField extends StatelessWidget {
  const PiLoginNoteField({
    required this.label,
    required this.controller,
    required this.focusNode,
    required this.hint,
    super.key,
    this.prefix,
    this.trailingLabel,
    this.keyboardType,
    this.textInputAction,
    this.autofillHints,
    this.onChanged,
    this.onSubmitted,
    this.readOnly = false,
    this.textCapitalization = TextCapitalization.none,
    this.autocorrect = true,
    this.enableSuggestions = true,
    this.hasError = false,
    this.fieldKey,
  });

  final String label;
  final TextEditingController controller;
  final FocusNode focusNode;
  final String hint;
  final Widget? prefix;
  final Widget? trailingLabel;
  final TextInputType? keyboardType;
  final TextInputAction? textInputAction;
  final Iterable<String>? autofillHints;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final bool readOnly;
  final TextCapitalization textCapitalization;
  final bool autocorrect;
  final bool enableSuggestions;
  final bool hasError;
  final Key? fieldKey;

  @override
  Widget build(BuildContext context) {
    final textScaler = MediaQuery.textScalerOf(context);
    final fieldHeight = math.max(54.0, textScaler.scale(15.5) * 1.45 + 22);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PiLoginFieldLabel(label: label, trailing: trailingLabel),
        const SizedBox(height: 7),
        ListenableBuilder(
          listenable: focusNode,
          builder: (context, _) {
            final focused = focusNode.hasFocus;
            return Container(
              height: fieldHeight,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              decoration: BoxDecoration(
                color: const Color(0xFFFFFEFB),
                borderRadius: BorderRadius.circular(15),
                border: Border.all(
                  color: hasError
                      ? PiLoginPalette.error
                      : const Color(0xDB24211D),
                  width: 1.5,
                ),
                boxShadow: [
                  if (focused)
                    BoxShadow(
                      color: PiLoginPalette.butter.withValues(alpha: .82),
                      spreadRadius: 4,
                      blurRadius: 0,
                    )
                  else
                    const BoxShadow(
                      color: Color(0x0D24211D),
                      offset: Offset(0, 2),
                      blurRadius: 0,
                    ),
                ],
              ),
              child: Row(
                children: [
                  if (prefix != null) ...[
                    Opacity(opacity: .72, child: prefix!),
                    const SizedBox(width: 9),
                  ],
                  Expanded(
                    child: TextField(
                      key: fieldKey,
                      controller: controller,
                      focusNode: focusNode,
                      readOnly: readOnly,
                      keyboardType: keyboardType,
                      textInputAction: textInputAction,
                      autofillHints: autofillHints,
                      onChanged: onChanged,
                      onSubmitted: onSubmitted,
                      textCapitalization: textCapitalization,
                      autocorrect: autocorrect,
                      enableSuggestions: enableSuggestions,
                      style: PiLoginText.input,
                      cursorColor: PiLoginPalette.ink,
                      cursorWidth: 1.6,
                      onTapOutside: (_) => focusNode.unfocus(),
                      decoration: InputDecoration.collapsed(
                        hintText: hint,
                        hintStyle: PiLoginText.hint,
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ],
    );
  }
}

/// Six visible digit cells backed by one real text field, so paste, autofill
/// and keyboard input keep working while the visual matches the note design.
class PiLoginOtpField extends StatelessWidget {
  const PiLoginOtpField({
    required this.controller,
    required this.focusNode,
    super.key,
    this.label = '邮箱验证码',
    this.trailing,
    this.onSubmitted,
    this.onChanged,
    this.readOnly = false,
    this.hasError = false,
    this.fieldKey,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final String label;
  final Widget? trailing;
  final ValueChanged<String>? onSubmitted;
  final ValueChanged<String>? onChanged;
  final bool readOnly;
  final bool hasError;
  final Key? fieldKey;

  @override
  Widget build(BuildContext context) {
    final textScaler = MediaQuery.textScalerOf(context);
    final height = math.max(54.0, textScaler.scale(22) * 1.3 + 24);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PiLoginFieldLabel(label: label, trailing: trailing),
        const SizedBox(height: 7),
        ListenableBuilder(
          listenable: focusNode,
          builder: (context, _) {
            final focused = focusNode.hasFocus;
            return ValueListenableBuilder<TextEditingValue>(
              valueListenable: controller,
              builder: (context, value, _) {
                final text = value.text;
                final activeIndex = focused
                    ? (text.isEmpty ? 0 : math.min(text.length, 5))
                    : -1;
                return Semantics(
                  label: '邮箱验证码',
                  child: SizedBox(
                    height: height,
                    child: Stack(
                      children: [
                        Row(
                          children: [
                            for (var i = 0; i < 6; i++) ...[
                              if (i > 0) const SizedBox(width: 7),
                              Expanded(
                                child: _OtpCell(
                                  character: i < text.length ? text[i] : null,
                                  active: i == activeIndex,
                                  hasError: hasError,
                                  caret: i == activeIndex,
                                ),
                              ),
                            ],
                          ],
                        ),
                        Positioned.fill(
                          child: Opacity(
                            opacity: 0,
                            child: TextField(
                              key: fieldKey,
                              controller: controller,
                              focusNode: focusNode,
                              readOnly: readOnly,
                              keyboardType: TextInputType.number,
                              textInputAction: TextInputAction.done,
                              autofillHints: const [AutofillHints.oneTimeCode],
                              onChanged: onChanged,
                              onSubmitted: onSubmitted,
                              showCursor: false,
                              style: const TextStyle(fontSize: 16),
                              decoration: const InputDecoration.collapsed(
                                hintText: null,
                              ),
                              inputFormatters: [
                                FilteringTextInputFormatter.digitsOnly,
                                LengthLimitingTextInputFormatter(6),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            );
          },
        ),
      ],
    );
  }
}

class _OtpCell extends StatelessWidget {
  const _OtpCell({
    required this.character,
    required this.active,
    required this.hasError,
    required this.caret,
  });

  final String? character;
  final bool active;
  final bool hasError;
  final bool caret;

  @override
  Widget build(BuildContext context) {
    return ExcludeSemantics(
      child: Container(
        height: 54,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: const Color(0xFFFFFEFB),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: hasError
                ? PiLoginPalette.error
                : const Color(0xDB24211D),
            width: 1.5,
          ),
          boxShadow: [
            if (active)
              BoxShadow(
                color: PiLoginPalette.butter.withValues(alpha: .82),
                spreadRadius: 4,
                blurRadius: 0,
              )
            else
              const BoxShadow(
                color: Color(0x0D24211D),
                offset: Offset(0, 2),
                blurRadius: 0,
              ),
          ],
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 5),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (character != null)
                  Text(character!, style: PiLoginText.otpDigit),
                if (caret)
                  Container(
                    width: 1.5,
                    height: 22,
                    margin: const EdgeInsets.only(left: 2),
                    color: PiLoginPalette.ink,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class PiLoginMessage extends StatelessWidget {
  const PiLoginMessage({
    required this.message,
    required this.isError,
    super.key,
  });

  final String message;
  final bool isError;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      liveRegion: true,
      child: Text(
        message,
        style: isError
            ? PiLoginText.error
            : const TextStyle(
                color: PiLoginPalette.secondary,
                fontSize: 11.5,
                height: 1.6,
              ),
      ),
    );
  }
}
