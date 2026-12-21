import 'dart:async';

import 'package:flutter/material.dart';

import '../features/capabilities/presentation/official_tool_scope.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';

import '../features/app_update/android_update.dart';
import '../features/app_update/android_update_prompt.dart';
import '../features/capabilities/data/capability_cloud_sync.dart';
import '../features/capabilities/presentation/market_ui.dart';
import '../services/account_backup.dart';
import '../services/pi_profile_store.dart';
import '../widgets/pi_settings_ui.dart';
import 'agent_memory_page.dart';
import 'agent_usage_page.dart';
import 'extension_market_page.dart'
    show MarketReviewPage, OfficialToolManagementPage;
import 'pi_account_page.dart';

class PiSettingsPage extends StatefulWidget {
  const PiSettingsPage({
    super.key,
    required this.onSignOut,
    required this.onRestoreQueued,
  });
  final VoidCallback onSignOut, onRestoreQueued;

  static const routeName = '/pi/settings';

  @override
  State<PiSettingsPage> createState() => _PiSettingsPageState();
}

mixin _SettingsOperation<T extends StatefulWidget> on State<T> {
  bool _busy = false;
  String? _feedback;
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
}

class _PiSettingsPageState extends State<PiSettingsPage>
    with _SettingsOperation<PiSettingsPage> {
  final _cloud = CapabilityCloudSync.instance;
  late Future<bool> _owner = _cloud.isBetaOwner;

  @override
  void initState() {
    super.initState();
    unawaited(PiProfileStore.instance.refresh());
    _cloud.emailSessionRevision.addListener(_sessionChanged);
  }

  void _sessionChanged() {
    setState(() {
      _owner = _cloud.isBetaOwner;
    });
  }

  @override
  void dispose() {
    _cloud.emailSessionRevision.removeListener(_sessionChanged);
    super.dispose();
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
      builder: (_) => const PiInvitationsPage(),
    ),
  );

  Future<void> _signOut() async {
    final email = await _cloud.signedInEmail;
    if (!mounted) return;
    final agreed = await showDialog<bool>(
      context: context,
      builder: (context) => Dialog(
        backgroundColor: Colors.white,
        insetPadding: const EdgeInsets.all(20),
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 365),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(22),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  '退出登录',
                  style: TextStyle(fontSize: 19, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 12),
                Text(
                  email == null
                      ? '这个账号还没绑定邮箱。退出后可能无法找回，建议先绑定。'
                      : '退出后可用已绑定的邮箱重新登录。本机资料会保留。',
                  style: const TextStyle(
                    fontSize: 15,
                    height: 1.6,
                    color: Color(0xff50545a),
                  ),
                ),
                const SizedBox(height: 22),
                Row(
                  spacing: 12,
                  children: [
                    for (final cancel in [true, false])
                      Expanded(
                        child: FilledButton(
                          style: FilledButton.styleFrom(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 10,
                            ),
                            minimumSize: const Size(64, 48),
                            foregroundColor: cancel
                                ? const Color(0xff191919)
                                : Colors.white,
                            backgroundColor: cancel
                                ? const Color(0xfff4f5f6)
                                : const Color(0xffb52e24),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                          onPressed: () => Navigator.pop(context, !cancel),
                          child: Text(cancel ? '取消' : '退出'),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (agreed != true || !mounted) return;
    await _cloud.signOut();
    if (mounted) widget.onSignOut();
  }

  void _open(Widget page, String name) {
    if (_busy) return;
    Navigator.push<void>(
      context,
      MaterialPageRoute(
        settings: RouteSettings(name: name),
        builder: (_) => page,
      ),
    );
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_busy,
    child: Scaffold(
      backgroundColor: settingsGround,
      appBar: settingsBar(context, '设置'),
      body: IgnorePointer(
        ignoring: _busy,
        child: SettingsBody(
          children: [
            SettingsGroup(
              title: '账户',
              children: [
                PiProfileRow(
                  label: '账号管理',
                  onTap: () => _open(const PiAccountPage(), '/pi/account'),
                ),
                SettingsRow(
                  leading: SvgPicture.asset(
                    '${marketAssets}detail/data-management.svg',
                    width: 22,
                    height: 22,
                  ),
                  title: '数据管理',
                  onTap: () => _open(
                    PiDataPage(onRestoreQueued: widget.onRestoreQueued),
                    '/pi/settings/data',
                  ),
                ),
              ],
            ),
            SettingsGroup(
              title: '应用',
              children: [
                if (OfficialToolScope.allows(context, 'memory-management'))
                  SettingsRow(
                    leading: SvgPicture.asset(
                      '${marketAssets}detail/database.svg',
                      width: 22,
                      height: 22,
                    ),
                    title: '记忆系统',
                    onTap: () =>
                        _open(const AgentMemoryPage(), '/pi/settings/memory'),
                  ),
                SettingsRow(
                  icon: PhosphorIconsRegular.chartBar,
                  title: '使用统计',
                  onTap: () =>
                      _open(const AgentUsagePage(), '/pi/settings/usage'),
                ),
              ],
            ),
            FutureBuilder<bool>(
              future: _owner,
              builder: (context, snapshot) =>
                  snapshot.connectionState == ConnectionState.done &&
                      snapshot.data == true
                  ? SettingsGroup(
                      title: '管理',
                      children: [
                        SettingsRow(
                          icon: PhosphorIconsRegular.userPlus,
                          title: '内测邀请管理',
                          onTap: _openInvites,
                        ),
                        SettingsRow(
                          icon: PhosphorIconsRegular.clipboardText,
                          title: '市场作品复核',
                          onTap: _openReviews,
                        ),
                        SettingsRow(
                          icon: PhosphorIconsRegular.squaresFour,
                          title: '工具管理',
                          onTap: () => _open(
                            OfficialToolManagementPage(cloud: _cloud),
                            '/pi/settings/official-tools',
                          ),
                        ),
                      ],
                    )
                  : const SizedBox.shrink(),
            ),
            const SettingsGroup(title: '关于 π', children: [PiCheckUpdateTile()]),
            SettingsGroup(
              children: [
                SettingsRow(
                  icon: PhosphorIconsRegular.signOut,
                  title: '退出登录',
                  arrow: false,
                  onTap: () => _run(_signOut),
                ),
              ],
            ),
            if (_busy || _feedback != null)
              Semantics(
                liveRegion: true,
                child: Text(_busy ? '正在处理…' : _feedback!),
              ),
          ],
        ),
      ),
    ),
  );
}

class PiDataPage extends StatefulWidget {
  const PiDataPage({super.key,required this.onRestoreQueued});
  final VoidCallback onRestoreQueued;
  @override
  State<PiDataPage> createState() => _DataPageState();
}

class _DataPageState extends State<PiDataPage> {
  Future<void> _open(bool export) async {
    final restored = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        settings: RouteSettings(
          name: export
              ? '/pi/settings/data/export'
              : '/pi/settings/data/restore',
        ),
        builder: (_) => _BackupPage(export: export),
      ),
    );
    if (mounted && restored == true) widget.onRestoreQueued();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: settingsGround,
    appBar: settingsBar(context, '数据管理'),
    body: SettingsBody(
      children: [
        SettingsGroup(
          title: '备份与恢复',
          children: [
            SettingsRow(
              icon: PhosphorIconsRegular.uploadSimple,
              title: '导出备份',
              onTap: () => _open(true),
            ),
            SettingsRow(
              icon: PhosphorIconsRegular.downloadSimple,
              title: '从备份恢复',
              detail: '仅可恢复到没有学习资料的账号',
              onTap: () => _open(false),
            ),
          ],
        ),
      ],
    ),
  );
}

class _BackupPage extends StatefulWidget {
  const _BackupPage({required this.export});
  final bool export;
  @override
  State<_BackupPage> createState() => _BackupPageState();
}

class _BackupPageState extends State<_BackupPage>
    with _SettingsOperation<_BackupPage> {
  @override
  Widget build(BuildContext context) {
    final export = widget.export;
    return PopScope(
      canPop: !_busy,
      child: Scaffold(
        backgroundColor: settingsGround,
        appBar: settingsBar(context, export ? '导出备份' : '从备份恢复'),
        body: SettingsBody(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    export ? '保存备份文件' : '选择备份文件',
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    export
                        ? '将当前账号的学习资料导出为一份备份，保存在你选择的位置。'
                        : '仅可恢复到没有学习资料的账号。请先确认当前登录的账号。',
                    style: const TextStyle(color: settingsMuted, height: 1.65),
                  ),
                  const SizedBox(height: 24),
                  FilledButton.icon(
                    icon: const Icon(PhosphorIconsRegular.folder, size: 21),
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xff191919),
                      foregroundColor: Colors.white,
                      minimumSize: const Size(64, 48),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(11),
                      ),
                    ),
                    label: Text(export ? '选择保存位置' : '选择备份文件'),
                    onPressed: _busy
                        ? null
                        : () => _run(() async {
                            if (export) {
                              if (await AccountBackup.exportWithPicker() &&
                                  mounted) {
                                setState(() => _feedback = '备份已导出');
                              }
                            } else if (await AccountBackup.restoreWithPicker() &&
                                context.mounted) {
                              Navigator.pop(context, true);
                            }
                          }),
                  ),
                ],
              ),
            ),
            if (_busy || _feedback != null)
              Semantics(
                liveRegion: true,
                child: Text(_busy ? '正在处理…' : _feedback!),
              ),
          ],
        ),
      ),
    );
  }
}

class PiCheckUpdateTile extends StatefulWidget {
  const PiCheckUpdateTile({super.key});

  @override
  State<PiCheckUpdateTile> createState() => _PiCheckUpdateTileState();
}

class _PiCheckUpdateTileState extends State<PiCheckUpdateTile> {
  late final _version = installedAndroidVersion();
  bool _checking = false;
  AndroidUpdateStatus? _status;

  Future<void> _check() async {
    if (_checking) return;
    setState(() => _checking = true);
    final result = await AndroidUpdatePrompt.checkManually(context);
    if (!mounted) return;
    setState(() {
      _checking = false;
      _status = result;
    });
  }

  @override
  Widget build(BuildContext context) {
    final status = _checking
        ? '正在检查更新…'
        : switch (_status) {
            AndroidUpdateStatus.available => '发现新版本',
            AndroidUpdateStatus.latest => '已是最新版本',
            AndroidUpdateStatus.incompatible => '此设备无适用更新',
            AndroidUpdateStatus.unavailable => '暂时无法检查，请稍后重试',
            null => null,
          };
    return FutureBuilder<String?>(
      future: _version,
      builder: (_, v) => SettingsRow(
        icon: PhosphorIconsRegular.info,
        title: '检查更新',
        value: v.data,
        detail: status,
        onTap: _checking ? null : _check,
      ),
    );
  }
}
