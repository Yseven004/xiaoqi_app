import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../widgets/app_toast.dart';
import '../widgets/login_input_focus.dart';
import '../widgets/pi_login_form.dart';
import '../widgets/pi_login_home.dart';
import '../widgets/pi_login_style.dart';
import '../widgets/pi_press_theme.dart';

class PiLoginPage extends StatefulWidget {
  const PiLoginPage({
    required this.redeemInvite,
    required this.onAuthenticated,
    required this.openEmailRecovery,
    super.key,
  });

  final Future<void> Function(String code) redeemInvite;
  final FutureOr<void> Function() onAuthenticated;
  final Future<void> Function() openEmailRecovery;

  @override
  State<PiLoginPage> createState() => _PiLoginPageState();
}

class _PiLoginPageState extends State<PiLoginPage> {
  final _entryFocus = FocusNode(debugLabel: '邀请码入口');
  bool _presenting = false;
  bool _accepted = false;
  bool _termsError = false;

  @override
  void dispose() {
    _entryFocus.dispose();
    super.dispose();
  }

  void _setAccepted(bool value) {
    setState(() {
      _accepted = value;
      _termsError = false;
    });
  }

  bool _ensureAccepted() {
    if (_accepted) return true;
    setState(() => _termsError = true);
    return false;
  }

  Future<void> _openInvite() async {
    if (_presenting || !_ensureAccepted()) return;
    setState(() => _presenting = true);
    try {
      final authenticated = await showPiLoginForm(
        context,
        name: '/pi/auth/invite',
        builder: (_) => _InviteDialog(redeemInvite: widget.redeemInvite),
      );
      if (!mounted) return;
      if (authenticated) {
        await widget.onAuthenticated();
      } else if (FocusManager.instance.highlightMode ==
          FocusHighlightMode.traditional) {
        _entryFocus.requestFocus();
      }
    } finally {
      if (mounted) setState(() => _presenting = false);
    }
  }

  Future<void> _openEmailRecovery() async {
    if (_presenting || !_ensureAccepted()) return;
    setState(() => _presenting = true);
    try {
      await widget.openEmailRecovery();
    } finally {
      if (mounted) setState(() => _presenting = false);
    }
  }

  void _showAgreementPending(String title) {
    AppToast.show(
      context,
      '$title页面准备中，稍后开放',
      duration: const Duration(milliseconds: 1600),
    );
  }

  @override
  Widget build(BuildContext context) {
    return PiPressTheme(
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: const SystemUiOverlayStyle(
          statusBarColor: Colors.transparent,
          statusBarIconBrightness: Brightness.dark,
          statusBarBrightness: Brightness.light,
          systemNavigationBarColor: PiLoginPalette.paper,
          systemNavigationBarIconBrightness: Brightness.dark,
        ),
        child: Scaffold(
          backgroundColor: PiLoginPalette.paper,
          resizeToAvoidBottomInset: false,
          body: PiLoginHome(
            accepted: _accepted,
            onAcceptedChanged: _setAccepted,
            termsError: _termsError,
            onInvite: _openInvite,
            onEmail: _openEmailRecovery,
            onOpenTerms: () => _showAgreementPending('《用户协议》'),
            onOpenPrivacy: () => _showAgreementPending('《隐私政策》'),
            inviteFocus: _entryFocus,
          ),
        ),
      ),
    );
  }
}

class _InviteDialog extends StatefulWidget {
  const _InviteDialog({required this.redeemInvite});

  final Future<void> Function(String code) redeemInvite;

  @override
  State<_InviteDialog> createState() => _InviteDialogState();
}

class _InviteDialogState extends State<_InviteDialog>
    with WidgetsBindingObserver, LoginInputFocus<_InviteDialog> {
  final _code = TextEditingController();
  final _codeFocus = FocusNode();
  bool _submitting = false;
  String? _error;

  @override
  Iterable<(FocusNode, TextEditingController)> get loginFields => [
    (_codeFocus, _code),
  ];

  @override
  void dispose() {
    _codeFocus.dispose();
    _code.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_submitting) return;
    _codeFocus.unfocus();
    final code = _code.text.trim();
    if (code.isEmpty) {
      setState(() => _error = '请输入邀请码');
      return;
    }
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      await widget.redeemInvite(code);
      if (mounted) Navigator.of(context).pop(true);
    } on TimeoutException {
      if (!mounted) return;
      setState(() => _error = '连接超时，请重试');
    } on StateError catch (error) {
      if (!mounted) return;
      setState(() => _error = error.message.toString());
    } catch (_) {
      if (!mounted) return;
      setState(() => _error = '暂时无法连接，请检查网络后重试');
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) => PiLoginForm(
    title: '开通内测',
    kicker: 'Invite Only',
    doodleAsset: 'assets/login/pi_login_note_happy.svg',
    detail: '使用收到的一次性邀请码，开通 π 账号。',
    busy: _submitting,
    action: _submitting ? '正在开通…' : '进入 π',
    onSubmit: _submitting ? null : _submit,
    fields: [
      const SizedBox(height: 19),
      PiLoginNoteField(
        key: const ValueKey('pi-login-invite-field'),
        fieldKey: const ValueKey('pi-login-invite-code'),
        label: '邀请码',
        hint: '输入收到的邀请码',
        controller: _code,
        focusNode: _codeFocus,
        readOnly: _submitting,
        enableSuggestions: false,
        autocorrect: false,
        textCapitalization: TextCapitalization.characters,
        textInputAction: TextInputAction.done,
        onSubmitted: (_) => _submit(),
        onChanged: (_) {
          if (_error != null) setState(() => _error = null);
        },
        hasError: _error != null,
      ),
      if (_error != null) ...[
        const SizedBox(height: 9),
        PiLoginMessage(message: _error!, isError: true),
      ],
    ],
  );
}
