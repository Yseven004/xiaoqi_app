import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import 'pi_login_style.dart';
import 'pi_press_theme.dart';

/// Opens a paper-note form over the frozen illustrated login world.
Future<bool> showPiLoginForm(
  BuildContext context, {
  required String name,
  required WidgetBuilder builder,
}) async {
  final reduced = MediaQuery.disableAnimationsOf(context);
  final route = RawDialogRoute<bool>(
    settings: RouteSettings(name: name),
    barrierDismissible: false,
    barrierColor: Colors.transparent,
    transitionDuration: reduced
        ? Duration.zero
        : const Duration(milliseconds: 210),
    pageBuilder: (context, _, _) {
      final child = builder(context);
      return PiPressTheme(
        child: Stack(
          fit: StackFit.expand,
          children: [
            BackdropFilter(
              filter: ui.ImageFilter.blur(sigmaX: 7, sigmaY: 7),
              child: const ColoredBox(color: Color(0xB8FFFDF8)),
            ),
            child,
          ],
        ),
      );
    },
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

/// Shared paper-note shell for the invite and email dialogs.
class PiLoginForm extends StatelessWidget {
  const PiLoginForm({
    required this.title,
    required this.detail,
    required this.fields,
    required this.action,
    required this.onSubmit,
    required this.busy,
    super.key,
    this.kicker = '',
    this.doodleAsset = 'assets/login/pi_login_note_default.svg',
  });

  final String title;
  final String detail;
  final String action;
  final String kicker;
  final String doodleAsset;
  final List<Widget> fields;
  final VoidCallback? onSubmit;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final content = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => FocusManager.instance.primaryFocus?.unfocus(),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(25, 24, 25, 19),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (kicker.isNotEmpty) ...[
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 15,
                              height: 1.4,
                              color: PiLoginPalette.blue,
                              transform: Matrix4.rotationZ(-.14),
                            ),
                            const SizedBox(width: 7),
                            Flexible(
                              child: Text(
                                kicker.toUpperCase(),
                                style: PiLoginText.kicker,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 5),
                      ],
                      Semantics(
                        header: true,
                        child: Text(title, style: PiLoginText.noteTitle),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                ExcludeSemantics(
                  child: SvgPicture.asset(
                    doodleAsset,
                    width: 64,
                    height: 56,
                    fit: BoxFit.contain,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 7),
            Text(detail, style: PiLoginText.detail),
            ...fields,
            const SizedBox(height: 21),
            PiLoginPrimaryButton(
              label: action,
              busy: busy,
              onPressed: onSubmit,
            ),
            const SizedBox(height: 2),
            PiLoginCancelButton(
              busy: busy,
              onPressed: () => Navigator.of(context).pop(false),
            ),
          ],
        ),
      ),
    );

    final note = Stack(
      clipBehavior: Clip.none,
      children: [
        Container(
          margin: const EdgeInsets.only(top: 15),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(28),
            border: Border.all(color: PiLoginPalette.ink, width: 1.6),
            boxShadow: const [
              BoxShadow(
                color: Color(0x3D3A2816),
                blurRadius: 48,
                offset: Offset(0, 22),
              ),
              BoxShadow(
                color: Color(0x26171414),
                blurRadius: 1,
                offset: Offset(0, 2),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(26.4),
            child: Material(
              color: PiLoginPalette.card,
              child: content,
            ),
          ),
        ),
        const Positioned(
          top: 0,
          left: 0,
          right: 0,
          child: Center(child: PiLoginTape()),
        ),
      ],
    );

    return PopScope(
      canPop: !busy,
      child: SafeArea(
        child: Dialog(
          backgroundColor: Colors.transparent,
          elevation: 0,
          insetAnimationDuration: Duration.zero,
          insetPadding: const EdgeInsets.symmetric(
            horizontal: 18,
            vertical: 16,
          ),
          constraints: const BoxConstraints(maxWidth: 342),
          child: note,
        ),
      ),
    );
  }
}
