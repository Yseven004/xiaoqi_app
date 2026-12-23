import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import '../config/colors.dart';
import '../features/capabilities/data/capability_cloud_sync.dart';
import '../widgets/login_input_focus.dart';
import '../widgets/pi_login_form.dart';
import '../widgets/pi_login_style.dart';

class EmailLoginPage extends StatefulWidget {
  const EmailLoginPage({
    required this.onAuthenticated,
    this.binding = false,
    this.asDialog = false,
    this.cloud,
    super.key,
  });

  final VoidCallback onAuthenticated;
  final bool binding;
  final bool asDialog;
  final CapabilityCloudSync? cloud;

  @override
  State<EmailLoginPage> createState() => _EmailLoginPageState();
}

class _EmailLoginPageState extends State<EmailLoginPage>
    with WidgetsBindingObserver, LoginInputFocus<EmailLoginPage> {
  final _emailController = TextEditingController();
  final _codeController = TextEditingController();
  final _emailFocus = FocusNode();
  final _codeFocus = FocusNode();
  Timer? _cooldownTimer;
  int _cooldownSeconds = 0;
  bool _sendingCode = false;
  bool _loggingIn = false;
  String? _requestedEmail;
  String? _message;
  bool _messageIsError = false;

  @override
  Iterable<(FocusNode, TextEditingController)> get loginFields => [
    (_emailFocus, _emailController),
    (_codeFocus, _codeController),
  ];

  @override
  void dispose() {
    _cooldownTimer?.cancel();
    _emailFocus.dispose();
    _codeFocus.dispose();
    _emailController.dispose();
    _codeController.dispose();
    super.dispose();
  }

  String get _email => _emailController.text.trim().toLowerCase();
  bool get _busy => _sendingCode || _loggingIn;

  bool get _emailLooksValid {
    final email = _email;
    final at = email.indexOf('@');
    return at > 0 && email.indexOf('.', at) > at + 1 && !email.contains(' ');
  }

  Future<void> _sendCode() async {
    if (_busy || _cooldownSeconds > 0) return;
    FocusScope.of(context).unfocus();
    if (!_emailLooksValid) {
      setState(() {
        _message = '请输入有效的邮箱地址';
        _messageIsError = true;
      });
      return;
    }
    final email = _email;
    setState(() {
      _sendingCode = true;
      _message = null;
    });
    try {
      final cloud = widget.cloud ?? CapabilityCloudSync.instance;
      if (widget.binding) {
        await cloud.requestEmailBindingCode(email);
      } else {
        await cloud.requestEmailLoginCode(email);
      }
      if (!mounted) return;
      setState(() {
        _message = widget.binding ? '验证码已发送，请查收邮件' : '如果该邮箱已绑定 π 账号，验证码会发送到邮箱';
        _messageIsError = false;
        _cooldownSeconds = 60;
        _requestedEmail = email;
        _codeController.clear();
      });
      _cooldownTimer?.cancel();
      _cooldownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
        if (!mounted || _cooldownSeconds <= 1) {
          timer.cancel();
          if (mounted) setState(() => _cooldownSeconds = 0);
          return;
        }
        setState(() => _cooldownSeconds--);
      });
    } catch (error) {
      if (mounted) {
        setState(() {
          _message = _errorMessage(error);
          _messageIsError = true;
        });
      }
    } finally {
      if (mounted) setState(() => _sendingCode = false);
    }
  }

  void _onEmailChanged(String _) {
    if (_requestedEmail != null && _email != _requestedEmail) {
      setState(() {
        _requestedEmail = null;
        _codeController.clear();
        _message = null;
        _messageIsError = false;
      });
    }
  }

  void _editEmail() {
    if (_busy) return;
    setState(() {
      _requestedEmail = null;
      _codeController.clear();
      _message = null;
      _messageIsError = false;
    });
    _emailFocus.requestFocus();
  }

  Future<void> _signIn() async {
    if (_busy || _requestedEmail == null) return;
    FocusScope.of(context).unfocus();
    final code = _codeController.text.trim();
    if (!_emailLooksValid || !RegExp(r'^\d{6}$').hasMatch(code)) {
      setState(() {
        _message = '请检查邮箱地址和 6 位验证码';
        _messageIsError = true;
      });
      return;
    }
    final email = _email;
    setState(() {
      _loggingIn = true;
      _message = null;
    });
    try {
      final cloud = widget.cloud ?? CapabilityCloudSync.instance;
      if (widget.binding) {
        await cloud.bindVerifiedEmail(email: email, code: code);
      } else {
        await cloud.signInWithEmailCode(email: email, code: code);
      }
      if (mounted) widget.onAuthenticated();
    } catch (error) {
      if (mounted) {
        setState(() {
          _message = _errorMessage(error);
          _messageIsError = true;
        });
      }
    } finally {
      if (mounted) setState(() => _loggingIn = false);
    }
  }

  String _errorMessage(Object error) => switch (error) {
    TimeoutException() => '连接超时，请重试',
    StateError() => error.message.toString(),
    _ => '暂时无法连接，请检查网络后重试',
  };

  @override
  Widget build(BuildContext context) {
    final requested = _requestedEmail != null;
    final sendLabel = _sendingCode
        ? '正在发送…'
        : _cooldownSeconds > 0
        ? '重新发送 ${_cooldownSeconds}s'
        : '获取验证码';
    final resendLabel = _sendingCode
        ? '正在发送…'
        : _cooldownSeconds > 0
        ? '重新发送 ${_cooldownSeconds}s'
        : '重新发送';
    if (widget.asDialog) {
      return PiLoginForm(
        title: '用邮箱登录',
        kicker: 'Email Login',
        doodleAsset: requested
            ? 'assets/login/pi_login_note_curious.svg'
            : 'assets/login/pi_login_note_default.svg',
        detail: '用已绑定的邮箱验证身份，登录原来的 π 账号。',
        busy: _busy,
        action: requested
            ? (_loggingIn ? '正在验证…' : '登录原账号')
            : sendLabel,
        onSubmit: _busy || (!requested && _cooldownSeconds > 0)
            ? null
            : (requested ? _signIn : _sendCode),
        fields: [
          const SizedBox(height: 19),
          PiLoginNoteField(
            fieldKey: const ValueKey('pi-login-email-input'),
            label: '邮箱',
            hint: '输入邮箱地址',
            controller: _emailController,
            focusNode: _emailFocus,
            readOnly: _busy,
            keyboardType: TextInputType.emailAddress,
            textInputAction: requested
                ? TextInputAction.next
                : TextInputAction.done,
            onSubmitted: requested ? null : (_) => _sendCode(),
            autofillHints: const [AutofillHints.email],
            onChanged: _onEmailChanged,
            prefix: ExcludeSemantics(
              child: SvgPicture.asset(
                'assets/login/pi_login_envelope.svg',
                width: 17,
                height: 17,
              ),
            ),
            trailingLabel: requested
                ? PiLoginTextAction(
                    label: '修改',
                    onPressed: _busy ? null : _editEmail,
                  )
                : null,
            hasError: _messageIsError && !requested,
          ),
          if (requested) ...[
            const SizedBox(height: 14),
            PiLoginOtpField(
              fieldKey: const ValueKey('pi-login-code-input'),
              controller: _codeController,
              focusNode: _codeFocus,
              label: '邮箱验证码',
              trailing: PiLoginPillButton(
                label: resendLabel,
                onPressed: _busy || _cooldownSeconds > 0 ? null : _sendCode,
              ),
              onSubmitted: (_) => _signIn(),
              readOnly: _busy,
              hasError: _messageIsError,
            ),
          ],
          if (_message != null) ...[
            const SizedBox(height: 10),
            PiLoginMessage(message: _message!, isError: _messageIsError),
          ],
        ],
      );
    }
    final colors = Theme.of(context).colorScheme;
    final fields = <Widget>[
      TextField(
        controller: _emailController,
        focusNode: _emailFocus,
        readOnly: _busy,
        onTapOutside: (_) => _emailFocus.unfocus(),
        keyboardType: TextInputType.emailAddress,
        textInputAction: widget.asDialog && _requestedEmail == null
            ? TextInputAction.done
            : TextInputAction.next,
        onSubmitted: widget.asDialog && _requestedEmail == null
            ? (_) => _sendCode()
            : null,
        autofillHints: const [AutofillHints.email],
        decoration: InputDecoration(
          labelText: '邮箱',
          hintText: '输入邮箱地址',
          border: widget.asDialog ? null : const OutlineInputBorder(),
        ),
        onChanged: _onEmailChanged,
      ),
      if (!widget.asDialog || _requestedEmail != null) ...[
        const SizedBox(height: 10),
        Align(
          alignment: Alignment.centerRight,
          child: OutlinedButton(
            onPressed: _busy || _cooldownSeconds > 0 ? null : _sendCode,
            child: Text(sendLabel),
          ),
        ),
      ],
      if (_requestedEmail != null) ...[
        const SizedBox(height: 14),
        TextField(
          controller: _codeController,
          focusNode: _codeFocus,
          readOnly: _busy,
          onTapOutside: (_) => _codeFocus.unfocus(),
          keyboardType: TextInputType.number,
          textInputAction: TextInputAction.done,
          autofillHints: const [AutofillHints.oneTimeCode],
          maxLength: 6,
          onSubmitted: (_) => _signIn(),
          decoration: InputDecoration(
            labelText: '邮箱验证码',
            counterText: '',
            border: widget.asDialog ? null : const OutlineInputBorder(),
          ),
        ),
      ],
      if (_message != null) ...[
        const SizedBox(height: 12),
        Semantics(
          liveRegion: true,
          child: Text(
            _message!,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: _messageIsError ? colors.error : colors.onSurfaceVariant,
              fontSize: 13,
            ),
          ),
        ),
      ],
    ];
    return PopScope(
      canPop: !_busy,
      child: Scaffold(
        appBar: AppBar(),
        body: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => FocusScope.of(context).unfocus(),
          child: SafeArea(
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(28, 40, 28, 32),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 440),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const SizedBox(height: 32),
                      Text(
                        widget.binding ? '绑定邮箱' : '用邮箱登录',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: AppColors.textPrimary,
                          fontSize: 30,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        widget.binding
                            ? '支持 QQ 邮箱等常用邮箱。验证后，换机或退出登录时可以找回账号。'
                            : '用已绑定的邮箱验证身份，登录原来的 π 账号。',
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: AppColors.textSecondary),
                      ),
                      const SizedBox(height: 38),
                      ...fields,
                      if (_requestedEmail != null) ...[
                        const SizedBox(height: 22),
                        FilledButton(
                          onPressed: _busy ? null : _signIn,
                          style: FilledButton.styleFrom(
                            minimumSize: const Size.fromHeight(52),
                          ),
                          child: Text(
                            _loggingIn
                                ? '正在验证…'
                                : widget.binding
                                ? '验证并绑定'
                                : '登录原账号',
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
