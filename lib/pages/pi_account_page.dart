import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../config/colors.dart';
import '../features/capabilities/data/capability_cloud_sync.dart';
import '../services/account_backup.dart';
import '../services/pi_profile_store.dart';
import '../widgets/pi_profile_avatar.dart';
import 'email_login_page.dart';
import 'extension_market_page.dart' show MarketReviewPage;
import 'pi_profile_editor_page.dart';

class PiAccountPage extends StatefulWidget {
  const PiAccountPage({
    super.key,
    required this.onSignOut,
    required this.onRestoreQueued,
  });

  final VoidCallback onSignOut;
  final VoidCallback onRestoreQueued;

  @override
  State<PiAccountPage> createState() => _PiAccountPageState();
}

class _PiAccountPageState extends State<PiAccountPage> {
  final _cloud = CapabilityCloudSync.instance;
  final _profiles = PiProfileStore.instance;
  bool _busy = false;
  String? _feedback;
  late Future<String?> _email = _cloud.signedInEmail;
  late Future<bool> _owner = _cloud.isBetaOwner;

  @override
  void initState() {
    super.initState();
    unawaited(_profiles.refresh());
    _cloud.emailSessionRevision.addListener(_sessionChanged);
  }

  void _sessionChanged() {
    setState(() {
      _owner = _cloud.isBetaOwner;
      _email = _cloud.signedInEmail;
    });
  }

  @override
  void dispose() {
    _cloud.emailSessionRevision.removeListener(_sessionChanged);
    super.dispose();
  }

  Future<void> _editProfile() => Navigator.of(context).push<void>(
    MaterialPageRoute(
      settings: const RouteSettings(name: '/pi/account/edit'),
      builder: (_) => PiProfileEditorPage(profiles: _profiles),
    ),
  );

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _feedback = null;
    });
    try {
      await action();
    } catch (error) {
      if (mounted) {
        setState(() {
          _feedback = error.toString().replaceFirst('Bad state: ', '');
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _bindEmail() async {
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        settings: const RouteSettings(name: '/pi/auth/email'),
        builder: (context) => EmailLoginPage(
          binding: true,
          onAuthenticated: () => Navigator.pop(context, true),
        ),
      ),
    );
    if (changed == true && mounted) {
      setState(() => _email = _cloud.signedInEmail);
    }
  }

  Future<void> _openReviews() => Navigator.of(context).push<void>(
    MaterialPageRoute(
      settings: const RouteSettings(name: '/pi/account/market-reviews'),
      builder: (_) => MarketReviewPage(cloud: _cloud),
    ),
  );

  Future<void> _openInvites() => Navigator.of(context).push<void>(
    MaterialPageRoute(
      settings: const RouteSettings(name: '/pi/auth/invites'),
      builder: (_) => const _PiInvitationsPage(),
    ),
  );

  Future<void> _signOut() async {
    final email = await _email;
    if (!mounted) return;
    final agreed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('退出登录'),
        content: Text(
          email == null
              ? '这个账号还没绑定邮箱。退出后可能无法找回，建议先绑定。'
              : '退出后可用已绑定的邮箱重新登录。本机资料会保留。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('退出'),
          ),
        ],
      ),
    );
    if (agreed != true || !mounted) return;
    await _cloud.signOut();
    if (mounted) widget.onSignOut();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    const sectionDivider = Divider(
      height: 16,
      thickness: 1,
      color: AppColors.placeholder,
    );
    return PopScope(
      canPop: !_busy,
      child: Scaffold(
        backgroundColor: AppColors.card,
        appBar: AppBar(
          backgroundColor: AppColors.card,
          scrolledUnderElevation: 0,
          centerTitle: false,
          titleSpacing: 0,
          title: Text(
            '用户',
            style: theme.textTheme.titleLarge?.copyWith(
              fontSize: 20,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 720),
              child: ListTileTheme.merge(
                contentPadding: const EdgeInsetsDirectional.only(start: 6),
                horizontalTitleGap: 18,
                minLeadingWidth: 20,
                minVerticalPadding: 8,
                iconColor: colors.onSurface,
                child: IconTheme.merge(
                  data: const IconThemeData(size: 20),
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(16, 20, 16, 24),
                    children: [
                      ValueListenableBuilder<PiProfile>(
                        valueListenable: _profiles,
                        builder: (context, profile, _) => Padding(
                          padding: const EdgeInsets.only(bottom: 14),
                          child: Row(
                            children: [
                              PiProfileAvatar(profile: profile, size: 60),
                              const SizedBox(width: 14),
                              Expanded(
                                child: Text(
                                  profile.displayName,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.titleLarge?.copyWith(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 12),
                              OutlinedButton(
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: colors.onSurface,
                                  minimumSize: const Size(0, 28),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 5,
                                  ),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  textStyle: theme.textTheme.labelMedium,
                                ),
                                onPressed: _busy ? null : _editProfile,
                                child: const Text('编辑资料'),
                              ),
                            ],
                          ),
                        ),
                      ),
                      sectionDivider,
                      FutureBuilder<String?>(
                        future: _email,
                        builder: (context, snapshot) => ListTile(
                          leading: const Icon(Icons.mail_outline),
                          title: const Text('找回邮箱'),
                          subtitle: Text(snapshot.data ?? '绑定后可在换机时找回账号'),
                          trailing: snapshot.data != null
                              ? null
                              : const Text('绑定'),
                          onTap:
                              !_busy &&
                                  snapshot.connectionState ==
                                      ConnectionState.done &&
                                  snapshot.data == null
                              ? _bindEmail
                              : null,
                        ),
                      ),
                      ListTile(
                        leading: const Icon(Icons.file_upload_outlined),
                        title: const Text('导出备份'),
                        onTap: _busy
                            ? null
                            : () => _run(() async {
                                if (await AccountBackup.exportWithPicker() &&
                                    mounted) {
                                  setState(() => _feedback = '备份已导出');
                                }
                              }),
                      ),
                      ListTile(
                        leading: const Icon(Icons.file_download_outlined),
                        title: const Text('从备份恢复'),
                        subtitle: const Text('仅可恢复到没有学习资料的账号'),
                        onTap: _busy
                            ? null
                            : () => _run(() async {
                                if (await AccountBackup.restoreWithPicker() &&
                                    mounted) {
                                  widget.onRestoreQueued();
                                }
                              }),
                      ),
                      FutureBuilder<bool>(
                        future: _owner,
                        builder: (context, snapshot) =>
                            snapshot.connectionState == ConnectionState.done &&
                                snapshot.data == true
                            ? Column(
                                children: [
                                  ListTile(
                                    leading: const Icon(Icons.person_add_alt),
                                    title: const Text('内测邀请管理'),
                                    onTap: _busy ? null : _openInvites,
                                  ),
                                  ListTile(
                                    leading: const Icon(
                                      Icons.fact_check_outlined,
                                    ),
                                    title: const Text('市场作品复核'),
                                    onTap: _busy ? null : _openReviews,
                                  ),
                                ],
                              )
                            : const SizedBox.shrink(),
                      ),
                      sectionDivider,
                      ListTile(
                        iconColor: colors.error,
                        textColor: colors.error,
                        leading: const Icon(Icons.logout),
                        title: const Text('退出登录'),
                        onTap: _busy ? null : () => _run(_signOut),
                      ),
                      if (_busy || _feedback != null)
                        Padding(
                          padding: const EdgeInsets.all(16),
                          child: Semantics(
                            liveRegion: true,
                            child: Text(_busy ? '正在处理…' : _feedback!),
                          ),
                        ),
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

class _PiInvitationsPage extends StatefulWidget {
  const _PiInvitationsPage();

  @override
  State<_PiInvitationsPage> createState() => _PiInvitationsPageState();
}

class _PiInvitationsPageState extends State<_PiInvitationsPage> {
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
    appBar: AppBar(
      title: const Text('内测邀请管理'),
      actions: [
        IconButton(
          onPressed: _busy ? null : () => _run(() => _load()),
          tooltip: '刷新',
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
    body: SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 580),
          child: ListView(
            padding: const EdgeInsets.all(24),
            children: [
              Align(
                alignment: Alignment.centerLeft,
                child: FilledButton.icon(
                  onPressed: _busy ? null : () => _run(_issue),
                  icon: const Icon(Icons.person_add_alt),
                  label: const Text('生成邀请码'),
                ),
              ),
              const SizedBox(height: 12),
              if (_busy || _error != null || _invites.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Semantics(
                    liveRegion: true,
                    child: Text(_busy ? '正在处理…' : _error ?? '还没有发放邀请码。'),
                  ),
                ),
              for (final invite in _invites) _inviteTile(invite),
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
