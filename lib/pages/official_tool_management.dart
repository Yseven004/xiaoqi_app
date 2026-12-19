part of 'extension_market_page.dart';

class OfficialToolManagementPage extends StatefulWidget {
  const OfficialToolManagementPage({super.key, required this.cloud});
  final CapabilityCloudSync cloud;

  @override
  State<OfficialToolManagementPage> createState() =>
      _OfficialToolManagementPageState();
}

class _OfficialToolManagementPageState
    extends State<OfficialToolManagementPage> {
  late final _cloud = widget.cloud;
  late final int _session;
  bool _loading = true;
  String? _error, _failed;
  (String, bool)? _saving;

  @override
  void initState() {
    super.initState();
    _session = _cloud.emailSessionRevision.value;
    _cloud.emailSessionRevision.addListener(_leave);
    unawaited(_load());
  }

  void _leave() {
    if (!mounted) return;
    final route = ModalRoute.of(context);
    if (route != null && route.isActive) {
      Navigator.of(context).removeRoute(route);
    }
  }

  @override
  void dispose() {
    _cloud.emailSessionRevision.removeListener(_leave);
    super.dispose();
  }

  bool get _current => mounted && _session == _cloud.emailSessionRevision.value;

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
      _failed = null;
    });
    try {
      if (!await _cloud.isBetaOwner || !_current) {
        if (mounted) _leave();
        return;
      }
      await _cloud.loadBuiltinSkillSettings();
      if (_current && _cloud.officialRevision == null) {
        _error = '当前服务暂不支持工具管理';
      }
    } catch (_) {
      _error = '暂时无法读取工具列表';
    } finally {
      if (_current) setState(() => _loading = false);
    }
  }

  Future<void> _save(String id, bool enabled) async {
    if (!_current || _saving != null) return;
    setState(() {
      _saving = (id, enabled);
      _failed = null;
    });
    try {
      await _cloud.setOfficialToolEnabled(id, enabled);
    } catch (_) {
      if (!_current) return;
      // A timeout can occur after the server committed. Reconcile without replay.
      try {
        await _cloud.loadBuiltinSkillSettings();
        if (_cloud.officialRevision == null) {
          _error = '当前服务暂不支持工具管理';
        } else if (_cloud.officialTools.value[id] != enabled) {
          _failed = id;
        }
      } catch (_) {
        _error = '未能确认保存结果，请重新读取';
      }
    } finally {
      if (_current) setState(() => _saving = null);
    }
  }

  Widget _row(_MarketEntry item, Map<String, bool> configured) {
    final id = item.id;
    final saving = _saving?.$1 == id;
    final value = saving ? _saving!.$2 : configured[id]!;
    final parent = builtinAgentCatalog[id]?.parentId;
    final blocked = parent != null && !_cloud.toolAvailable(parent);
    final feedback = saving
        ? '正在保存…'
        : _failed == id
        ? '未能保存，请重试'
        : blocked
        ? '请先启用${builtinAgentCatalog[parent]!.name}'
        : null;
    final tablet = isLearningTablet(context);
    return ConstrainedBox(
      key: ValueKey('manage-$id'),
      constraints: BoxConstraints(minHeight: tablet ? 60 : 54),
      child: Row(
        children: [
          SkillPresentationIcon(item.presentation, size: tablet ? 34 : 29),
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                marketToolName(
                  item.name,
                  TextStyle(fontSize: tablet ? 16 : 15, color: piPageInk),
                  disabled: !value || blocked,
                ),
                if (feedback != null)
                  Semantics(
                    liveRegion: true,
                    child: Text(
                      feedback,
                      style: TextStyle(
                        fontSize: 12,
                        color: _failed == id ? piPageRed : settingsMuted,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          MarketRowSwitch(
            name: item.name,
            value: value && !blocked,
            onChanged: _saving != null || blocked
                ? null
                : (next) => _save(id, next),
          ),
        ],
      ),
    );
  }

  Widget _group(
    String title,
    Iterable<_MarketEntry> items,
    Map<String, bool> configured,
  ) => SettingsGroup(
    title: title,
    children: [
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 15),
        child: MarketCatalogGrid(
          children: [for (final item in items) _row(item, configured)],
        ),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) => PiPressTheme(
    child: Scaffold(
      backgroundColor: settingsGround,
      appBar: settingsBar(context, '工具管理'),
      body: ValueListenableBuilder(
        valueListenable: _cloud.officialTools,
        builder: (context, values, _) => SettingsBody(
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 1, 16, 21),
              child: Text(
                '设置对所有账号生效。停用后，用户和 π 都无法使用该工具。',
                style: TextStyle(
                  fontSize: 13,
                  color: settingsMuted,
                  height: 1.5,
                ),
              ),
            ),
            if (_loading)
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 16),
                child: PiListSkeleton(groups: 2),
              )
            else if (_error != null || values.isEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 100),
                child: Column(
                  children: [
                    Text(
                      _error ?? '暂无可管理的工具',
                      style: const TextStyle(color: settingsMuted),
                    ),
                    TextButton(onPressed: _load, child: const Text('重新读取')),
                  ],
                ),
              )
            else ...[
              _group('内置插件', [
                for (final item in _builtinPlugins) item.entry,
                _offlineSpeechEntry,
              ], values),
              _group('内置技能', [
                for (final item in _builtinSkills) item.entry,
                _builtinById[noteVisualizationSkillId]!.entry,
              ], values),
            ],
          ],
        ),
      ),
    ),
  );
}
