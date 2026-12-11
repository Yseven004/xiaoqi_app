import 'package:flutter/material.dart';

import '../config/colors.dart';
import '../features/app_update/android_update.dart';
import '../features/app_update/android_update_prompt.dart';
import 'agent_platform_page.dart';

class PiSettingsPage extends StatefulWidget {
  const PiSettingsPage({super.key});

  static const routeName = '/pi/settings';

  @override
  State<PiSettingsPage> createState() => _PiSettingsPageState();
}

class _PiSettingsPageState extends State<PiSettingsPage> {
  late final _version = installedAndroidVersion();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      backgroundColor: AppColors.card,
      appBar: AppBar(
        backgroundColor: AppColors.card,
        surfaceTintColor: Colors.transparent,
        title: const Text('设置'),
      ),
      body: SafeArea(
        top: false,
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 600),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
              children: [
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Agent 系统组件'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const AgentPlatformPage(),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Text('关于 π', style: theme.textTheme.titleMedium),
                ),
                const Divider(height: 1),
                FutureBuilder<String?>(
                  future: _version,
                  builder: (context, snapshot) => ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 56),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        child: SizedBox(
                          width: double.infinity,
                          child: Wrap(
                            alignment: WrapAlignment.spaceBetween,
                            spacing: 12,
                            runSpacing: 4,
                            children: [
                              Text('当前版本', style: theme.textTheme.bodyLarge),
                              Text(
                                snapshot.connectionState != ConnectionState.done
                                    ? '—'
                                    : snapshot.data ?? '暂时无法读取',
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  color: AppColors.textSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                const Divider(height: 1),
                const PiCheckUpdateTile(),
                const Divider(height: 1),
              ],
            ),
          ),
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
    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: const Text('检查更新'),
      subtitle: status == null
          ? null
          : Semantics(liveRegion: true, child: Text(status)),
      trailing: const Icon(Icons.chevron_right, size: 20),
      onTap: _checking ? null : _check,
    );
  }
}
