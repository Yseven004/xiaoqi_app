import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../widgets/login_input_focus.dart';
import '../widgets/pi_login_intro.dart';
import '../widgets/pi_login_scene.dart';

class PiLoginPage extends StatefulWidget {
  const PiLoginPage({
    required this.redeemInvite,
    required this.onAuthenticated,
    required this.openEmailRecovery,
    super.key,
  });

  final Future<void> Function(String code) redeemInvite;
  final VoidCallback onAuthenticated;
  final Future<void> Function() openEmailRecovery;

  @override
  State<PiLoginPage> createState() => _PiLoginPageState();
}

class _PiLoginPageState extends State<PiLoginPage> {
  final _entryFocus = FocusNode(debugLabel: '邀请码入口');
  bool _pressed = false;
  bool _presenting = false;

  @override
  void dispose() {
    _entryFocus.dispose();
    super.dispose();
  }

  Future<void> _openInvite() async {
    if (_presenting) return;
    setState(() => _presenting = true);
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final route = RawDialogRoute<bool>(
      barrierDismissible: false,
      barrierColor: const Color(0x3b27313c),
      transitionDuration: reduceMotion
          ? Duration.zero
          : const Duration(milliseconds: 210),
      pageBuilder: (context, animation, secondaryAnimation) =>
          _InviteDialog(redeemInvite: widget.redeemInvite),
      transitionBuilder: (context, animation, secondaryAnimation, child) {
        if (reduceMotion) return child;
        return AnimatedBuilder(
          animation: animation,
          child: child,
          builder: (context, child) {
            final progress = Curves.easeOutCubic.transform(animation.value);
            return Opacity(
              opacity: progress,
              child: Transform.translate(
                offset: Offset(0, 8 * (1 - progress)),
                child: child,
              ),
            );
          },
        );
      },
    );
    final authenticated = await Navigator.of(
      context,
      rootNavigator: true,
    ).push(route);
    await route.completed;
    if (!mounted) return;
    if (authenticated == true) {
      widget.onAuthenticated();
    } else {
      setState(() => _presenting = false);
      _entryFocus.requestFocus();
    }
  }

  Future<void> _openEmailRecovery() async {
    if (_presenting) return;
    setState(() => _presenting = true);
    try {
      await widget.openEmailRecovery();
    } finally {
      if (mounted) setState(() => _presenting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.dark,
      child: Scaffold(
        backgroundColor: const Color(0xffe1edf7),
        resizeToAvoidBottomInset: false,
        body: Stack(
          fit: StackFit.expand,
          children: [
            const PiLoginScene(),
            SafeArea(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final scale = constraints.maxWidth.clamp(320.0, 834.0);
                  final iconSize = (scale * .13).clamp(58.0, 108.0);
                  return Center(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 20,
                        vertical: 24,
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          DecoratedBox(
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(
                                iconSize * .23,
                              ),
                              boxShadow: const [
                                BoxShadow(
                                  color: Color(0x29294176),
                                  offset: Offset(0, 5),
                                  blurRadius: 16,
                                ),
                              ],
                            ),
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(
                                iconSize * .23,
                              ),
                              child: Image.asset(
                                'assets/login/pi_login_icon.jpg',
                                fit: BoxFit.cover,
                                alignment: Alignment.centerRight,
                                width: iconSize,
                                height: iconSize,
                                cacheWidth: 360,
                                excludeFromSemantics: true,
                              ),
                            ),
                          ),
                          SizedBox(height: (scale * .039).clamp(18.0, 33.0)),
                          PiLoginIntro(scale: scale, paused: _presenting),
                          SizedBox(height: (scale * .065).clamp(31.0, 54.0)),
                          Listener(
                            onPointerDown: (_) =>
                                setState(() => _pressed = true),
                            onPointerUp: (_) =>
                                setState(() => _pressed = false),
                            onPointerCancel: (_) =>
                                setState(() => _pressed = false),
                            child: AnimatedScale(
                              scale: reduceMotion || !_pressed ? 1 : .97,
                              duration: reduceMotion
                                  ? Duration.zero
                                  : const Duration(milliseconds: 140),
                              curve: Curves.easeOutCubic,
                              child: OutlinedButton(
                                focusNode: _entryFocus,
                                onPressed: _openInvite,
                                style: OutlinedButton.styleFrom(
                                  minimumSize: Size(
                                    (scale * .362).clamp(158.0, 300.0),
                                    (scale * .07).clamp(48.0, 58.0),
                                  ),
                                  foregroundColor: const Color(0xff29343d),
                                  backgroundColor: const Color(0x94ffffff),
                                  side: const BorderSide(
                                    color: Color(0x99434b4e),
                                  ),
                                  textStyle: TextStyle(
                                    fontSize: (scale * .026).clamp(14.0, 22.0),
                                  ),
                                ),
                                child: const Text('输入邀请码'),
                              ),
                            ),
                          ),
                          const SizedBox(height: 5),
                          TextButton(
                            onPressed: _openEmailRecovery,
                            style: TextButton.styleFrom(
                              foregroundColor: const Color(0xff465663),
                            ),
                            child: const Text('用邮箱找回账号'),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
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
  Widget build(BuildContext context) => PopScope(
    canPop: !_submitting,
    child: SafeArea(
      child: Dialog(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        insetPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
        insetAnimationDuration: Duration.zero,
        shape: RoundedRectangleBorder(
          side: const BorderSide(color: Color(0xffe1e0dc)),
          borderRadius: BorderRadius.circular(23),
        ),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _codeFocus.unfocus,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 400),
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '开通内测',
                    style: Theme.of(context).textTheme.headlineSmall,
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    '使用你收到的一次性邀请码，开通自己的 π 账号。',
                    style: TextStyle(color: Color(0xff595b61)),
                  ),
                  const SizedBox(height: 20),
                  TextField(
                    controller: _code,
                    focusNode: _codeFocus,
                    onTapOutside: (_) => _codeFocus.unfocus(),
                    readOnly: _submitting,
                    enableSuggestions: false,
                    autocorrect: false,
                    textCapitalization: TextCapitalization.characters,
                    textInputAction: TextInputAction.done,
                    onSubmitted: (_) => _submit(),
                    onChanged: (_) {
                      if (_error != null) setState(() => _error = null);
                    },
                    decoration: InputDecoration(
                      labelText: '邀请码',
                      hintText: '输入收到的邀请码',
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(11),
                      ),
                      errorText: _error,
                      errorMaxLines: 3,
                    ),
                  ),
                  const SizedBox(height: 16),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      TextButton(
                        onPressed: _submitting
                            ? null
                            : () {
                                _codeFocus.unfocus();
                                Navigator.of(context).pop(false);
                              },
                        child: const Text('取消'),
                      ),
                      const SizedBox(width: 8),
                      FilledButton(
                        onPressed: _submitting ? null : _submit,
                        child: Text(_submitting ? '正在开通…' : '进入 π'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
}
