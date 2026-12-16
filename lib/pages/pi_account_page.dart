import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';

import '../features/capabilities/data/capability_cloud_sync.dart';
import '../services/pi_profile_store.dart';
import '../widgets/pi_profile_avatar.dart';
import '../widgets/pi_settings_ui.dart';
import 'email_login_page.dart';
import 'pi_profile_editor_page.dart';

class PiProfileRow extends StatelessWidget {
  const PiProfileRow({super.key, required this.label, required this.onTap});
  final String label;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => ValueListenableBuilder<PiProfile>(
    valueListenable: PiProfileStore.instance,
    builder: (context, profile, _) => SettingsRow(
      profile: true,
      leading: PiProfileAvatar(profile: profile, size: 44),
      title: profile.displayName,
      value: label,
      onTap: onTap,
    ),
  );
}

class PiAccountPage extends StatefulWidget {
  const PiAccountPage({super.key, this.cloud});
  final CapabilityCloudSync? cloud;

  @override
  State<PiAccountPage> createState() => _PiAccountPageState();
}

class _PiAccountPageState extends State<PiAccountPage> {
  late final _cloud = widget.cloud ?? CapabilityCloudSync.instance;
  final _profiles = PiProfileStore.instance;
  late Future<String?> _email = _cloud.checkRecoveryEmail();
  @override
  void initState() {
    super.initState();
    _cloud.emailSessionRevision.addListener(_refresh);
  }

  void _refresh() {
    final check = _cloud.checkRecoveryEmail();
    setState(() {
      _email = check;
    });
  }

  Future<void> _showBoundEmail(String address) async {
    final refresh = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('已绑定找回邮箱'),
        content: Text('$address\n\n换机或退出登录后，选择「用邮箱找回账号」，用这个邮箱接收验证码即可登录原账号。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('重新检查'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('知道了'),
          ),
        ],
      ),
    );
    if (mounted && refresh == true) _refresh();
  }

  @override
  void dispose() {
    _cloud.emailSessionRevision.removeListener(_refresh);
    super.dispose();
  }

  Future<void> _editProfile() => Navigator.of(context).push<void>(
    MaterialPageRoute(
      settings: const RouteSettings(name: '/pi/account/edit'),
      builder: (_) => PiProfileEditorPage(profiles: _profiles),
    ),
  );

  Future<void> _bindEmail() async {
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        settings: const RouteSettings(name: '/pi/auth/email'),
        builder: (context) => EmailLoginPage(
          binding: true,
          cloud: _cloud,
          onAuthenticated: () => Navigator.pop(context, true),
        ),
      ),
    );
    if (changed == true && mounted) {
      setState(() {
        _email = _cloud.signedInEmail;
      });
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: settingsGround,
    appBar: settingsBar(context, '账号管理'),
    body: SettingsBody(
      children: [
        SettingsGroup(
          title: '个人资料',
          children: [PiProfileRow(label: '编辑资料', onTap: _editProfile)],
        ),
        SettingsGroup(
          title: '账号与安全',
          children: [
            FutureBuilder<String?>(
              future: _email,
              builder: (_, snapshot) {
                final loaded = snapshot.connectionState == ConnectionState.done;
                final email = loaded ? snapshot.data : null;
                if (loaded && snapshot.hasError) {
                  return SettingsRow(
                    icon: PhosphorIconsRegular.envelopeSimple,
                    title: '找回邮箱',
                    detail: '无法确认绑定状态',
                    value: '重试',
                    onTap: _refresh,
                  );
                }
                return SettingsRow(
                  icon: PhosphorIconsRegular.envelopeSimple,
                  title: '找回邮箱',
                  detail: !loaded ? null : email ?? '支持 QQ 邮箱，换机时可用来找回账号',
                  value: !loaded
                      ? '检查中'
                      : email == null
                      ? '绑定邮箱'
                      : '已绑定',
                  onTap: !loaded
                      ? null
                      : email == null
                      ? _bindEmail
                      : () => _showBoundEmail(email),
                );
              },
            ),
          ],
        ),
      ],
    ),
  );
}

class PiInvitationsPage extends StatefulWidget {
  const PiInvitationsPage({super.key});

  @override
  State<PiInvitationsPage> createState() => PiInvitationsPageState();
}

class PiInvitationsPageState extends State<PiInvitationsPage> {
  static const _pageSize = 50;
  final _cloud = CapabilityCloudSync.instance;
  final _invites = <Map<String, dynamic>>[];
  bool _hasMore = false;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_run(() => _load()));
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } catch (error) {
      if (mounted) {
        setState(() {
          _error = error is StateError
              ? error.message.toString()
              : '操作未完成，请检查网络后重试';
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _load({String? after}) async {
    final page = await _cloud.listBetaInvitations(after: after);
    if (!mounted) return;
    setState(() {
      if (after == null) _invites.clear();
      _invites.addAll(page);
      _hasMore = page.length == _pageSize;
    });
  }

  String _expiryLabel(Object? value) {
    if (value is! int) return '—';
    final time = DateTime.fromMillisecondsSinceEpoch(value * 1000);
    final labels = MaterialLocalizations.of(context);
    return '${labels.formatCompactDate(time)} ${labels.formatTimeOfDay(TimeOfDay.fromDateTime(time))}';
  }

  Future<void> _issue() async {
    final hours = await showDialog<int>(
      context: context,
      builder: (dialogContext) => SimpleDialog(
        title: const Text('邀请码有效期'),
        children: [
          for (final option in [
            (24, '1 天'),
            (72, '3 天'),
            (168, '7 天'),
            (720, '30 天'),
          ])
            SimpleDialogOption(
              onPressed: () => Navigator.pop(dialogContext, option.$1),
              child: Text(option.$2),
            ),
        ],
      ),
    );
    if (!mounted || hours == null) return;
    final invite = await _cloud.issueBetaInvitation(validHours: hours);
    final code = invite['code'];
    final id = invite['invite_id'];
    if (code is! String || code.isEmpty || id is! String || id.length < 8) {
      throw StateError('邀请码未生成');
    }
    if (!mounted) return;
    final number = id.substring(0, 8);
    final expiry = _expiryLabel(invite['expires_at']);
    final messenger = ScaffoldMessenger.of(context);
    var copying = false;
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        title: const Text('一次性邀请码'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SelectableText(code, style: const TextStyle(fontSize: 20)),
            const SizedBox(height: 12),
            Text('编号 $number · $expiry 到期'),
            const SizedBox(height: 6),
            const Text('邀请码只显示这一次。请私下发给受邀人，并记下编号。'),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('完成'),
          ),
          FilledButton(
            onPressed: () async {
              if (copying) return;
              copying = true;
              try {
                await Clipboard.setData(ClipboardData(text: code));
                if (!dialogContext.mounted ||
                    ModalRoute.isCurrentOf(dialogContext) != true) {
                  return;
                }
                Navigator.pop(dialogContext);
                if (messenger.mounted) {
                  messenger.showSnackBar(
                    const SnackBar(content: Text('已复制邀请码')),
                  );
                }
              } on PlatformException {
                if (dialogContext.mounted && messenger.mounted) {
                  messenger.showSnackBar(
                    const SnackBar(content: Text('复制失败，请长按选中邀请码')),
                  );
                }
              } finally {
                copying = false;
              }
            },
            child: const Text('复制邀请码'),
          ),
        ],
      ),
    );
    if (mounted) await _load();
  }

  Future<void> _revoke(Map<String, dynamic> invite) async {
    final id = invite['invite_id'] as String;
    final account = invite['account_id'];
    final tester = invite['status'] == 'redeemed' && account is String;
    final label = tester ? '收回内测资格' : '撤销邀请码';
    final agreed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(label),
        content: Text(
          tester
              ? '编号 ${id.substring(0, 8)} 对应的账号将失去内测资格，无法访问云端服务或重新登录。'
              : '编号 ${id.substring(0, 8)} 对应的邀请码将失效。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(label),
          ),
        ],
      ),
    );
    if (!mounted || agreed != true) return;
    if (tester) {
      await _cloud.revokeBetaTester(account);
    } else {
      await _cloud.revokeBetaInvite(id);
    }
    if (!mounted) return;
    setState(() => invite['status'] = 'revoked');
    await _load();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: settingsGround,
    appBar: settingsBar(
      context,
      '内测邀请管理',
      actions: [
        IconButton(
          onPressed: _busy ? null : () => _run(() => _load()),
          tooltip: '刷新',
          icon: const Icon(PhosphorIconsRegular.arrowClockwise),
        ),
      ],
    ),
    body: SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 730),
          child: ListView(
            padding: const EdgeInsets.all(24),
            children: [
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  const Text(
                    '邀请码',
                    style: TextStyle(color: settingsMuted, fontSize: 15),
                  ),
                  FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xff191919),
                      foregroundColor: Colors.white,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(11),
                      ),
                    ),
                    onPressed: _busy ? null : () => _run(_issue),
                    icon: const Icon(PhosphorIconsRegular.plus),
                    label: const Text('生成邀请码'),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              if (_busy || _error != null || _invites.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Semantics(
                    liveRegion: true,
                    child: Column(
                      children: [
                        if (!_busy && _error == null) ...[
                          const SizedBox(height: 98),
                          const Icon(
                            PhosphorIconsRegular.userPlus,
                            size: 36,
                            color: settingsMuted,
                          ),
                          const SizedBox(height: 16),
                        ],
                        Text(_busy ? '正在处理…' : _error ?? '还没有发放邀请码'),
                      ],
                    ),
                  ),
                ),
              if (_invites.isNotEmpty)
                SettingsGroup(
                  children: [
                    for (final invite in _invites) _inviteTile(invite),
                  ],
                ),
              if (_hasMore)
                TextButton(
                  onPressed: _busy
                      ? null
                      : () => _run(
                          () => _load(
                            after: _invites.last['invite_id'] as String,
                          ),
                        ),
                  child: const Text('加载更多'),
                ),
            ],
          ),
        ),
      ),
    ),
  );

  Widget _inviteTile(Map<String, dynamic> invite) {
    final id = invite['invite_id'] as String;
    final status = invite['status'];
    final account = invite['account_id'];
    final detail = switch (status) {
      'issued' => '待使用 · ${_expiryLabel(invite['expires_at'])} 到期',
      'redeemed' when account is String && account.length >= 8 =>
        '已开通 · 账号 ${account.substring(0, 8)}',
      'redeemed' => '已开通',
      'expired' => '已过期',
      'revoked' => '已撤销',
      _ => '状态未知',
    };
    return ListTile(
      title: Text('编号 ${id.substring(0, 8)}'),
      subtitle: Text(detail),
      trailing:
          status == 'issued' || (status == 'redeemed' && account is String)
          ? TextButton(
              onPressed: _busy ? null : () => _run(() => _revoke(invite)),
              child: Text(status == 'issued' ? '撤销' : '收回资格'),
            )
          : null,
    );
  }
}
