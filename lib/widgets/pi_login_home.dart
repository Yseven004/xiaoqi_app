import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import 'pi_login_style.dart';
import 'pi_press_theme.dart';

const _worldAsset = 'assets/login/pi_login_world.webp';
const _tabletWorldAsset = 'assets/login/pi_login_tablet_world.webp';
const _landscapeWorldAsset = 'assets/login/pi_login_landscape_world.webp';
const _mailAsset = 'assets/login/pi_login_mail.svg';
const _cloudAsset = 'assets/login/pi_login_note_default.svg';
const _artPaper = Color(0xFFFEF5E6);
const _tabletArtWidth = 800.0;
const _tabletArtHeight = 1280.0;
const _landscapeArtWidth = 1280.0;
const _landscapeArtHeight = 800.0;
const _tabletButtonTop = 900.0;
const _landscapeButtonTop = 520.0;
const _termsErrorMessage = '请先阅读并同意《用户协议》和《隐私政策》';

/// Control measurements for the phone composition and its tablet scaling.
/// The phone metrics are unchanged from the approved 390 x 844 treatment.
/// Tablet and landscape metrics are the smaller single-beam treatment: the
/// tablet portrait canvas is 800 x 1280, and the landscape canvas is 1280 x 800.
class _LoginMetrics {
  const _LoginMetrics({
    required this.buttonHeight,
    required this.buttonFontSize,
    required this.buttonEmailGap,
    required this.emailIconSize,
    required this.emailLabelGap,
    required this.emailLabelFontSize,
    required this.termsGap,
    required this.termsFontSize,
    required this.errorFontSize,
    required this.checkboxVisual,
    required this.checkboxTarget,
    required this.termsLayoutGap,
    required this.termsVisualGap,
  });

  final double buttonHeight;
  final double buttonFontSize;
  final double buttonEmailGap;
  final double emailIconSize;
  final double emailLabelGap;
  final double emailLabelFontSize;
  final double termsGap;
  final double termsFontSize;
  final double errorFontSize;
  final double checkboxVisual;
  final double checkboxTarget;
  final double termsLayoutGap;
  final double termsVisualGap;

  static const phone = _LoginMetrics(
    buttonHeight: 52,
    buttonFontSize: 17,
    buttonEmailGap: 16,
    emailIconSize: 48,
    emailLabelGap: 7,
    emailLabelFontSize: 12,
    termsGap: 51,
    termsFontSize: 11.5,
    errorFontSize: 11.5,
    checkboxVisual: 15,
    checkboxTarget: 48,
    termsLayoutGap: 3,
    termsVisualGap: 7,
  );

  static _LoginMetrics tablet(double scale) => _LoginMetrics(
    buttonHeight: 60 * scale,
    buttonFontSize: 19.5 * scale,
    buttonEmailGap: 20 * scale,
    emailIconSize: 52 * scale,
    emailLabelGap: 8 * scale,
    emailLabelFontSize: 13.5 * scale,
    termsGap: 64.6 * scale,
    termsFontSize: 13.5 * scale,
    errorFontSize: 13.5 * scale,
    checkboxVisual: 18 * scale,
    checkboxTarget: 48,
    termsLayoutGap: 3 * scale,
    termsVisualGap: 7 * scale,
  );

  static _LoginMetrics landscape(double scale) => _LoginMetrics(
    buttonHeight: 60 * scale,
    buttonFontSize: 19.5 * scale,
    buttonEmailGap: 16 * scale,
    emailIconSize: 52 * scale,
    emailLabelGap: 8 * scale,
    emailLabelFontSize: 13.5 * scale,
    termsGap: 40 * scale,
    termsFontSize: 13.5 * scale,
    errorFontSize: 13.5 * scale,
    checkboxVisual: 18 * scale,
    checkboxTarget: 48,
    termsLayoutGap: 3 * scale,
    termsVisualGap: 7 * scale,
  );

  double get emailHeight =>
      emailIconSize + emailLabelGap + emailLabelFontSize * 1.2;
  double get termsRowHeight => math.max(checkboxTarget, 48.0);
  double get errorSlotHeight => errorFontSize * 1.5 + 3;
  double get groupHeight =>
      buttonHeight +
      buttonEmailGap +
      emailHeight +
      termsGap +
      termsRowHeight +
      errorSlotHeight;

  /// The visible circle's target gap; the sentence is shifted left so the
  /// layout box's extra hit padding does not inflate it.
  double get termsTextShift =>
      termsLayoutGap +
      (checkboxTarget - checkboxVisual) / 2 -
      termsVisualGap;

  /// Lift the validation line into the unused lower padding of the touch row.
  double get errorLift =>
      math.max(0, (termsRowHeight - termsFontSize * 1.5) / 2 - 4);

  double get buttonShadowScale => buttonHeight / 52;
}

/// The approved hand-drawn login world, with native controls on top.
///
/// Phones keep the full-picture composition, including small 320-wide phones,
/// and their established control sizes. Tablets use two full-screen canvases:
/// 800 x 1280 portrait, and a 1280 x 800 landscape composition that keeps the
/// portrait order of title, sheet, tools and controls without splitting into
/// panes. Very short windows fall back to a scrollable compact layout.
class PiLoginHome extends StatelessWidget {
  const PiLoginHome({
    required this.accepted,
    required this.onAcceptedChanged,
    required this.termsError,
    required this.onInvite,
    required this.onEmail,
    required this.onOpenTerms,
    required this.onOpenPrivacy,
    super.key,
    this.inviteFocus,
  });

  final bool accepted;
  final ValueChanged<bool> onAcceptedChanged;
  final bool termsError;
  final VoidCallback onInvite;
  final VoidCallback onEmail;
  final VoidCallback onOpenTerms;
  final VoidCallback onOpenPrivacy;
  final FocusNode? inviteFocus;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final height = constraints.maxHeight;
        final shortest = math.min(width, height);
        if (shortest >= 600) {
          final bottomInset = MediaQuery.paddingOf(context).bottom;
          if (width > height) {
            final artScale = math.min(
              width / _landscapeArtWidth,
              height / _landscapeArtHeight,
            );
            final controlScale = artScale.clamp(0.75, 1.35).toDouble();
            final metrics = _LoginMetrics.landscape(controlScale);
            final controls = _buildControls(metrics);
            final controlWidth = math.min(448 * controlScale, width - 64);
            final bottomPad = math.max(
              height - (_landscapeButtonTop * artScale + metrics.groupHeight),
              bottomInset + 16,
            );
            return _ArtCanvasLayout(
              asset: _landscapeWorldAsset,
              controls: controls,
              constraints: constraints,
              controlWidth: controlWidth,
              bottomPad: bottomPad,
            );
          }
          final artScale = math.min(
            width / _tabletArtWidth,
            height / _tabletArtHeight,
          );
          final controlScale = artScale.clamp(0.75, 1.35).toDouble();
          final metrics = _LoginMetrics.tablet(controlScale);
          final controls = _buildControls(metrics);
          final controlWidth = math.min(448 * controlScale, width - 64);
          final bottomPad = math.max(
            height - (_tabletButtonTop * artScale + metrics.groupHeight),
            bottomInset + 16,
          );
          return _ArtCanvasLayout(
            asset: _tabletWorldAsset,
            controls: controls,
            constraints: constraints,
            controlWidth: controlWidth,
            bottomPad: bottomPad,
          );
        }
        final metrics = _LoginMetrics.phone;
        final controls = _buildControls(metrics);
        final artScale = math.min(width / 390, height / 844);
        final posterFits =
            height > width &&
            height >= 572 * artScale + metrics.groupHeight;
        if (posterFits) {
          return _PosterLayout(
            controls: controls,
            constraints: constraints,
            metrics: metrics,
          );
        }
        return _CompactLayout(controls: controls);
      },
    );
  }

  Widget _buildControls(_LoginMetrics metrics) => _LoginControls(
    metrics: metrics,
    accepted: accepted,
    onAcceptedChanged: onAcceptedChanged,
    termsError: termsError,
    onInvite: onInvite,
    onEmail: onEmail,
    onOpenTerms: onOpenTerms,
    onOpenPrivacy: onOpenPrivacy,
    inviteFocus: inviteFocus,
  );
}

/// Phones: the complete illustration fills the screen and the real controls
/// sit in the gaps left for them. The art is never stretched or cropped.
class _PosterLayout extends StatelessWidget {
  const _PosterLayout({
    required this.controls,
    required this.constraints,
    required this.metrics,
  });

  final Widget controls;
  final BoxConstraints constraints;
  final _LoginMetrics metrics;

  @override
  Widget build(BuildContext context) {
    final width = constraints.maxWidth;
    final height = constraints.maxHeight;
    final artScale = math.min(width / 390, height / 844);
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    // The approved composition puts the invite button at y=572 on a
    // 390x844 canvas. Keep that point aligned to the scaled illustration.
    final bottomPad = math.max(
      height - (572 * artScale + metrics.groupHeight),
      bottomInset + 16,
    );
    final controlWidth = math.min(320.0, width - 64);
    return Stack(
      fit: StackFit.expand,
      children: [
        const ColoredBox(color: _artPaper),
        ExcludeSemantics(
          child: Image.asset(
            _worldAsset,
            fit: BoxFit.contain,
            alignment: Alignment.topCenter,
            filterQuality: FilterQuality.medium,
          ),
        ),
        Positioned.fill(
          child: SingleChildScrollView(
            physics: const ClampingScrollPhysics(),
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: height),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  Padding(
                    padding: EdgeInsets.fromLTRB(24, 0, 24, bottomPad),
                    child: Center(
                      child: SizedBox(width: controlWidth, child: controls),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// A tablet canvas: the single-beam illustration fills the screen, with the
/// native controls overlaid in its reserved bottom area. Portrait and
/// landscape use their own full-screen art, but the same reading order.
class _ArtCanvasLayout extends StatelessWidget {
  const _ArtCanvasLayout({
    required this.asset,
    required this.controls,
    required this.constraints,
    required this.controlWidth,
    required this.bottomPad,
  });

  final String asset;
  final Widget controls;
  final BoxConstraints constraints;
  final double controlWidth;
  final double bottomPad;

  @override
  Widget build(BuildContext context) {
    final height = constraints.maxHeight;
    return Stack(
      fit: StackFit.expand,
      children: [
        const ColoredBox(color: _artPaper),
        ExcludeSemantics(
          child: Image.asset(
            asset,
            fit: BoxFit.contain,
            alignment: Alignment.topCenter,
            filterQuality: FilterQuality.medium,
          ),
        ),
        Positioned.fill(
          child: SingleChildScrollView(
            physics: const ClampingScrollPhysics(),
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: height),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  Padding(
                    padding: EdgeInsets.fromLTRB(24, 0, 24, bottomPad),
                    child: Center(
                      child: SizedBox(width: controlWidth, child: controls),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Landscape and unusually short windows: keep the same controls reachable
/// with native scrolling and a calm, centred composition.
class _CompactLayout extends StatelessWidget {
  const _CompactLayout({required this.controls});

  final Widget controls;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: PiLoginPalette.paper,
      child: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final controlWidth = math.min(320.0, constraints.maxWidth - 64);
            return SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(24, 24, 24, 24),
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  minHeight: math.max(0, constraints.maxHeight - 48),
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    ExcludeSemantics(
                      child: SvgPicture.asset(
                        _cloudAsset,
                        width: 150,
                        height: 125,
                        fit: BoxFit.contain,
                      ),
                    ),
                    const SizedBox(height: 20),
                    SizedBox(width: controlWidth, child: controls),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _LoginControls extends StatelessWidget {
  const _LoginControls({
    required this.metrics,
    required this.accepted,
    required this.onAcceptedChanged,
    required this.termsError,
    required this.onInvite,
    required this.onEmail,
    required this.onOpenTerms,
    required this.onOpenPrivacy,
    this.inviteFocus,
  });

  final _LoginMetrics metrics;
  final bool accepted;
  final ValueChanged<bool> onAcceptedChanged;
  final bool termsError;
  final VoidCallback onInvite;
  final VoidCallback onEmail;
  final VoidCallback onOpenTerms;
  final VoidCallback onOpenPrivacy;
  final FocusNode? inviteFocus;

  @override
  Widget build(BuildContext context) {
    final errorStyle = PiLoginText.error.copyWith(
      fontSize: metrics.errorFontSize,
    );
    final shadowScale = metrics.buttonShadowScale;
    final column = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(metrics.buttonHeight / 2),
            boxShadow: [
              BoxShadow(
                color: const Color(0x241C1510),
                blurRadius: 18 * shadowScale,
                offset: Offset(0, 8 * shadowScale),
              ),
            ],
          ),
          child: PiLoginPrimaryButton(
            key: const ValueKey('pi-login-invite'),
            label: '输入邀请码',
            focusNode: inviteFocus,
            height: metrics.buttonHeight,
            fontSize: metrics.buttonFontSize,
            onPressed: onInvite,
          ),
        ),
        SizedBox(height: metrics.buttonEmailGap),
        Center(
          child: _EmailEntryButton(onPressed: onEmail, metrics: metrics),
        ),
        SizedBox(height: metrics.termsGap),
        _TermsAgreement(
          metrics: metrics,
          accepted: accepted,
          onAcceptedChanged: onAcceptedChanged,
          onOpenTerms: onOpenTerms,
          onOpenPrivacy: onOpenPrivacy,
        ),
        LayoutBuilder(
          builder: (context, constraints) {
            final painter = TextPainter(
              text: TextSpan(text: _termsErrorMessage, style: errorStyle),
              textDirection: Directionality.of(context),
              textScaler: MediaQuery.textScalerOf(context),
            )..layout(maxWidth: constraints.maxWidth);
            final slotHeight = painter.height + 3;
            painter.dispose();
            return SizedBox(
              height: slotHeight,
              child: termsError
                  ? Transform.translate(
                      offset: Offset(0, -metrics.errorLift),
                      child: Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Semantics(
                          liveRegion: true,
                          child: Text(
                            _termsErrorMessage,
                            textAlign: TextAlign.center,
                            style: errorStyle,
                          ),
                        ),
                      ),
                    )
                  : null,
            );
          },
        ),
      ],
    );
    return column;
  }
}

class _EmailEntryButton extends StatelessWidget {
  const _EmailEntryButton({required this.onPressed, required this.metrics});

  final VoidCallback onPressed;
  final _LoginMetrics metrics;

  @override
  Widget build(BuildContext context) {
    final style = TextButton.styleFrom(
      foregroundColor: const Color(0xBD24211D),
      padding: EdgeInsets.zero,
      minimumSize: Size(120, metrics.emailHeight),
      tapTargetSize: MaterialTapTargetSize.padded,
      shape: const StadiumBorder(),
    );
    return TextButton(
      key: const ValueKey('pi-login-email'),
      style: PiPressTheme.localStyle(context, style),
      onPressed: onPressed,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ExcludeSemantics(
            child: SvgPicture.asset(
              _mailAsset,
              width: metrics.emailIconSize,
              height: metrics.emailIconSize,
              fit: BoxFit.contain,
            ),
          ),
          SizedBox(height: metrics.emailLabelGap),
          Text(
            '用邮箱登录',
            style: TextStyle(
              color: const Color(0xBD24211D),
              fontSize: metrics.emailLabelFontSize,
              height: 1.2,
              letterSpacing: .3,
            ),
          ),
        ],
      ),
    );
  }
}

class _TermsAgreement extends StatelessWidget {
  const _TermsAgreement({
    required this.metrics,
    required this.accepted,
    required this.onAcceptedChanged,
    required this.onOpenTerms,
    required this.onOpenPrivacy,
  });

  final _LoginMetrics metrics;
  final bool accepted;
  final ValueChanged<bool> onAcceptedChanged;
  final VoidCallback onOpenTerms;
  final VoidCallback onOpenPrivacy;

  @override
  Widget build(BuildContext context) {
    final termsStyle = PiLoginText.terms.copyWith(
      fontSize: metrics.termsFontSize,
    );
    Widget shifted(Widget child) => Transform.translate(
      offset: Offset(-metrics.termsTextShift, 0),
      child: child,
    );

    return Center(
      child: Wrap(
        alignment: WrapAlignment.center,
        crossAxisAlignment: WrapCrossAlignment.center,
        runSpacing: 0,
        children: [
          _RoundCheckbox(
            metrics: metrics,
            controlKey: const ValueKey('pi-login-terms'),
            value: accepted,
            onChanged: onAcceptedChanged,
          ),
          SizedBox(width: metrics.termsLayoutGap),
          shifted(Text('我已阅读并同意', style: termsStyle)),
          shifted(
            _TermsLink(
              label: '《用户协议》',
              onTap: onOpenTerms,
              metrics: metrics,
            ),
          ),
          shifted(Text('和', style: termsStyle)),
          shifted(
            _TermsLink(
              label: '《隐私政策》',
              onTap: onOpenPrivacy,
              metrics: metrics,
            ),
          ),
        ],
      ),
    );
  }
}

class _RoundCheckbox extends StatelessWidget {
  const _RoundCheckbox({
    required this.metrics,
    required this.controlKey,
    required this.value,
    required this.onChanged,
  });

  final _LoginMetrics metrics;
  final Key controlKey;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      checked: value,
      label: '同意《用户协议》和《隐私政策》',
      onTap: () => onChanged(!value),
      child: ExcludeSemantics(
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            key: controlKey,
            customBorder: const CircleBorder(),
            onTap: () => onChanged(!value),
            child: SizedBox(
              width: metrics.checkboxTarget,
              height: metrics.checkboxTarget,
              child: Center(
                child: SizedBox(
                  width: metrics.checkboxVisual,
                  height: metrics.checkboxVisual,
                  child: CustomPaint(painter: _CheckCirclePainter(value)),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _CheckCirclePainter extends CustomPainter {
  const _CheckCirclePainter(this.checked);

  final bool checked;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final circle = Paint()
      ..color = checked ? PiLoginPalette.ink : const Color(0xB824211D)
      ..style = checked ? PaintingStyle.fill : PaintingStyle.stroke
      ..strokeWidth = 1.4;
    canvas.drawCircle(center, size.width / 2, circle);
    if (!checked) return;
    final check = Path()
      ..moveTo(size.width * .27, size.height * .52)
      ..lineTo(size.width * .45, size.height * .7)
      ..lineTo(size.width * .76, size.height * .32);
    canvas.drawPath(
      check,
      Paint()
        ..color = const Color(0xFFFFFDF8)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(covariant _CheckCirclePainter oldDelegate) =>
      oldDelegate.checked != checked;
}

class _TermsLink extends StatelessWidget {
  const _TermsLink({
    required this.label,
    required this.onTap,
    required this.metrics,
  });

  final String label;
  final VoidCallback onTap;
  final _LoginMetrics metrics;

  @override
  Widget build(BuildContext context) {
    final style = TextButton.styleFrom(
      foregroundColor: PiLoginPalette.ink,
      minimumSize: const Size(0, 48),
      padding: EdgeInsets.zero,
      tapTargetSize: MaterialTapTargetSize.padded,
      shape: const StadiumBorder(),
      textStyle: PiLoginText.terms.copyWith(
        color: PiLoginPalette.ink,
        fontSize: metrics.termsFontSize,
        fontWeight: FontWeight.w600,
        decoration: TextDecoration.none,
      ),
    );
    return TextButton(
      style: PiPressTheme.localStyle(context, style),
      onPressed: onTap,
      child: Text(label),
    );
  }
}
