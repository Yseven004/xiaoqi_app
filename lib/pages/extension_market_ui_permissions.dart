part of 'extension_market_page.dart';

class _MarketUiPermissions extends StatefulWidget {
  const _MarketUiPermissions({
    required this.cloud,
    required this.record,
    required this.onChanged,
  });

  final CapabilityCloudSync cloud;
  final CapabilityRecord record;
  final Future<void> Function() onChanged;

  @override
  State<_MarketUiPermissions> createState() => _MarketUiPermissionsState();
}

class _MarketUiPermissionsState extends State<_MarketUiPermissions> {
  late final _session = widget.cloud.emailSessionRevision.value;
  late Future<List<Map<String, dynamic>>> _items = _read();
  bool _saving = false;

  Future<List<Map<String, dynamic>>> _read() async {
    if (_session != widget.cloud.emailSessionRevision.value) return [];
    final id = widget.record.id;
    final version = widget.record.currentVersionId;
    final rows = await widget.cloud.listUiExtensions();
    return rows
        .where(
          (row) => row['capability_id'] == id && row['version_id'] == version,
        )
        .toList();
  }

  @override
  void initState() {
    super.initState();
    widget.cloud.uiExtensionsRevision.addListener(_refresh);
  }

  @override
  void didUpdateWidget(covariant _MarketUiPermissions oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.record.currentVersionId != widget.record.currentVersionId ||
        oldWidget.record.id != widget.record.id) {
      _items = _read();
    }
  }

  @override
  void dispose() {
    widget.cloud.uiExtensionsRevision.removeListener(_refresh);
    super.dispose();
  }

  void _refresh() {
    final items = _read();
    // FutureBuilder attaches on the next frame and displays any read error.
    items.ignore();
    setState(() {
      _items = items;
    });
  }

  Future<void> _save(int revision, bool authorized) async {
    if (_saving || _session != widget.cloud.emailSessionRevision.value) return;
    setState(() => _saving = true);
    try {
      await widget.cloud.setUiExtensionGrant(
        widget.record,
        expectedRevision: revision,
        authorized: authorized,
      );
      if (mounted) await widget.onChanged();
    } catch (error) {
      if (mounted && _session == widget.cloud.emailSessionRevision.value) {
        AppToast.show(context, '权限未保存：$error');
        _refresh();
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(
    BuildContext context,
  ) => FutureBuilder<List<Map<String, dynamic>>>(
    future: _items,
    builder: (context, snapshot) {
      if (snapshot.connectionState != ConnectionState.done) {
        return const SizedBox.shrink();
      }
      if (snapshot.hasError) {
        return TextButton(
          onPressed: _refresh,
          child: const Text('界面权限读取失败，重试'),
        );
      }
      final rows = snapshot.data ?? [];
      if (rows.isEmpty) return const SizedBox.shrink();
      final first = rows.first;
      final revision = first['cloud_revision'];
      final authorized = first['authorized'];
      if (revision is! int ||
          authorized is! bool ||
          rows.any(
            (row) =>
                row['cloud_revision'] != revision ||
                row['authorized'] != authorized ||
                row['permissions'] is! List ||
                !(row['permissions'] as List).every((p) => p is String),
          )) {
        return const _DetailSection('界面权限', Text('当前版本的权限资料不完整，暂时无法授权。'));
      }
      final permissions = <String>{
        for (final row in rows) ...(row['permissions'] as List).cast<String>(),
      };
      final version =
          first['plugin_version'] ??
          widget.record.currentVersion?.versionLabel ??
          widget.record.currentVersionId;
      final developer = first['developer']?.toString() ?? '';
      return _DetailSection(
        '界面权限',
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              [if (developer.isNotEmpty) developer, '版本 $version'].join(' · '),
            ),
            for (final permission in permissions)
              Text(switch (permission) {
                'reader.selection' => '读取你主动选中的文字',
                'reader.annotations' => '在阅读器中使用批注',
                'workspace.panel' => '在工作台显示插件面板',
                'chat.compose' => '在聊天输入框选择此插件，由你确认发送',
                _ => permission,
              }),
            TextButton(
              onPressed: _saving ? null : () => _save(revision, !authorized),
              child: Text(authorized ? '撤销此版本的界面授权' : '允许此版本使用界面权限'),
            ),
          ],
        ),
      );
    },
  );
}
