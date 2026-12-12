import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../../../widgets/app_toast.dart';
import '../../../widgets/composer_action_capsule.dart';
import '../data/capability_models.dart';
import '../data/capability_cloud_sync.dart';
import '../data/capability_store.dart';
import '../data/note_visualization_selection.dart';
import 'composer_quick_action.dart';
import 'skill_presentation.dart';

/// Capability pickers anchored to the actual chat input.
class SkillsPluginsComposerControls extends StatefulWidget {
  const SkillsPluginsComposerControls({
    required this.isReadingSpace,
    required this.onCapabilitySelected,
    required this.onDrawingSelected,
    required this.onSaveReviewDraft,
    required this.onReviseReviewDraft,
    required this.onDismissReviewDraft,
    required this.onDeleteReviewDraft,
    this.onRequestLogin,
    required this.isSignedIn,
    required this.onOpenMenu,
    required this.onOpenMarket,
    required this.composer,
    this.editorTapRegionGroup,
    this.dismissMenu = false,
    this.reviewDraft,
    this.leadingControl,
    this.trailingControl,
    super.key,
  });

  final bool isReadingSpace;
  final ValueChanged<Map<String, Object?>> onCapabilitySelected;
  final VoidCallback onDrawingSelected;
  final CapabilityDraft? reviewDraft;
  final Future<void> Function(CapabilityDraft draft) onSaveReviewDraft;
  final Future<void> Function(CapabilityDraft draft) onReviseReviewDraft;
  final VoidCallback onDismissReviewDraft;
  final Future<void> Function(CapabilityDraft draft) onDeleteReviewDraft;
  final Future<bool> Function()? onRequestLogin;
  final bool isSignedIn;
  final VoidCallback onOpenMenu;
  final VoidCallback onOpenMarket;
  final Widget composer;
  final Object? editorTapRegionGroup;
  final bool dismissMenu;
  final Widget? leadingControl;
  final Widget? trailingControl;

  @override
  State<SkillsPluginsComposerControls> createState() =>
      _SkillsPluginsComposerControlsState();
}

enum _ComposerMenu { capabilities, mcp }

class _SkillsPluginsComposerControlsState
    extends State<SkillsPluginsComposerControls> {
  final _cloud = CapabilityCloudSync.instance;
  final _store = CapabilityStore.instance;
  final _menuPortal = OverlayPortalController();
  _ComposerMenu? _menu;
  List<CapabilityRecord> _records = const [];
  List<McpConnectionRecord> _mcpConnections = const [];
  bool _savingDraft = false;
  bool _deletingDraft = false;
  bool _loadingMcp = false;
  int _mcpRequest = 0;
  int _recordsRequest = 0;
  int _localRecordsRead = 0;
  late final StreamSubscription<void> _recordsChanges;
  bool _loadingRecords = false;
  bool _recordsFailed = false;
  bool _hasLoadedRecords = false;
  String? _mcpLoadError;

  @override
  void initState() {
    super.initState();
    _cloud.emailSessionRevision.addListener(_onSessionChanged);
    _recordsChanges = _store.recordsChanges.listen(
      (_) => unawaited(_readLocalRecords()),
    );
    unawaited(_refresh());
  }

  @override
  void didUpdateWidget(covariant SkillsPluginsComposerControls oldWidget) {
    super.didUpdateWidget(oldWidget);
    final leftReadingSpace = !widget.isReadingSpace && oldWidget.isReadingSpace;
    if (leftReadingSpace || (widget.dismissMenu && !oldWidget.dismissMenu)) {
      _menu = null;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _menu == null && _menuPortal.isShowing) {
          _menuPortal.hide();
        }
      });
    }
    if ((!widget.isSignedIn && oldWidget.isSignedIn) || leftReadingSpace) {
      _discardRecords();
      _mcpRequest++;
      _mcpConnections = const [];
      _mcpLoadError = null;
      _loadingMcp = false;
    }
    if (widget.isReadingSpace &&
        (!oldWidget.isReadingSpace ||
            (widget.isSignedIn && !oldWidget.isSignedIn))) {
      unawaited(_refresh());
    }
    if (widget.isSignedIn &&
        !oldWidget.isSignedIn &&
        _menu == _ComposerMenu.mcp) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && widget.isSignedIn && _menu == _ComposerMenu.mcp) {
          unawaited(_refreshMcpConnections());
        }
      });
    }
  }

  @override
  void dispose() {
    _cloud.emailSessionRevision.removeListener(_onSessionChanged);
    unawaited(_recordsChanges.cancel());
    super.dispose();
  }

  void _onSessionChanged() {
    _mcpRequest++;
    setState(() {
      _discardRecords();
      _mcpConnections = const [];
      _loadingMcp = false;
      _mcpLoadError = null;
    });
    unawaited(_refresh());
  }

  void _discardRecords() {
    _recordsRequest++;
    _records = const [];
    _loadingRecords = false;
    _recordsFailed = false;
    _hasLoadedRecords = false;
  }

  Future<bool> _readLocalRecords() async {
    if (!mounted || !widget.isReadingSpace) return false;
    final request = _recordsRequest;
    final read = ++_localRecordsRead;
    try {
      final owner = await _cloud.capabilityOwnerEmail;
      final records = owner == null
          ? const <CapabilityRecord>[]
          : await _store.listForOwner(owner);
      if (!mounted || request != _recordsRequest) return false;
      if (read == _localRecordsRead) {
        setState(() {
          _records = records;
          if (records.isNotEmpty || owner == null) _recordsFailed = false;
        });
      }
      return owner != null;
    } catch (_) {
      if (mounted &&
          request == _recordsRequest &&
          read == _localRecordsRead &&
          _records.isEmpty) {
        setState(() => _recordsFailed = true);
      }
      return false;
    }
  }

  Future<void> _refresh() async {
    if (!mounted || !widget.isReadingSpace || _loadingRecords) return;
    final request = _recordsRequest;
    setState(() => _loadingRecords = true);
    try {
      if (!await _readLocalRecords() ||
          !mounted ||
          request != _recordsRequest) {
        return;
      }
      await _cloud.refreshCapabilityRecords();
      if (!mounted || request != _recordsRequest) return;
      setState(() {
        _hasLoadedRecords = true;
        _recordsFailed = false;
      });
    } catch (_) {
      if (mounted &&
          request == _recordsRequest &&
          !_hasLoadedRecords &&
          _records.isEmpty) {
        setState(() => _recordsFailed = true);
      }
    } finally {
      if (mounted && request == _recordsRequest) {
        setState(() => _loadingRecords = false);
      }
    }
  }

  void _selectCreateSkill() {
    _closeMenu();
    widget.onCapabilitySelected({
      'type': 'builtin_skill',
      'id': ComposerQuickAction.createSkill.id,
      'name': ComposerQuickAction.createSkill.label,
    });
  }

  void _selectRecord(CapabilityRecord record) {
    _closeMenu();
    widget.onCapabilitySelected({
      'type': record.kind.name,
      'id': record.id,
      'name': record.name,
      'display_name': record.displayName,
      'description': record.description,
      'version_id': record.currentVersion?.id,
    });
  }

  Future<void> _selectVisualization() async {
    _closeMenu();
    try {
      final selection = await noteVisualizationSelection();
      if (mounted) widget.onCapabilitySelected(selection);
    } on StateError catch (error) {
      if (mounted) AppToast.show(context, error.message.toString());
    }
  }

  void _closeMenu() {
    if (_menu == null) return;
    _menuPortal.hide();
    setState(() => _menu = null);
  }

  void _openMenu(_ComposerMenu menu) {
    if (!widget.isReadingSpace) return;
    widget.onOpenMenu();
    setState(() => _menu = menu);
    _menuPortal.show();
    if (menu == _ComposerMenu.mcp) {
      if (widget.isSignedIn) unawaited(_refreshMcpConnections());
    } else {
      unawaited(_refresh());
    }
  }

  Future<void> _refreshMcpConnections() async {
    final request = ++_mcpRequest;
    setState(() {
      _loadingMcp = true;
      _mcpLoadError = null;
    });
    try {
      final items = await _cloud.listMcpConnections();
      if (!mounted || request != _mcpRequest) return;
      setState(() {
        _mcpConnections = items;
        _loadingMcp = false;
      });
    } catch (error) {
      if (!mounted || request != _mcpRequest) return;
      setState(() {
        _mcpLoadError = error.toString();
        _loadingMcp = false;
      });
    }
  }

  void _selectMcp(McpConnectionRecord connection) {
    if (!connection.isReady) {
      _showStatus(
        connection.needsLogin ? '打开插件详情，在连接设置中完成授权' : '打开插件详情，检查连接状态',
      );
      return;
    }
    _closeMenu();
    widget.onCapabilitySelected({
      'type': 'mcp',
      'id': connection.id,
      'name': connection.name,
      'url': connection.url,
      'has_bearer_token': connection.hasBearerToken,
      if (connection.catalogId != null) 'catalog_id': connection.catalogId,
      if (connection.version != null) 'version': connection.version,
    });
  }

  List<Widget> _mcpRows() {
    if (!widget.isSignedIn) {
      final signIn = widget.onRequestLogin;
      return [
        if (signIn == null)
          const _MenuStatus('登录后可使用 MCP 连接器')
        else
          TextButton(
            onPressed: () => unawaited(signIn()),
            child: const Text('登录后可使用 MCP 连接器'),
          ),
      ];
    }

    final enabled = _mcpConnections.where((item) => item.enabled);
    final ready = enabled.where((item) => item.isReady);
    final needsAttention = enabled.where((item) => !item.isReady);
    return [
      if (_mcpLoadError != null)
        ListTile(
          title: const Text('连接器列表读取失败'),
          subtitle: Text(
            _mcpLoadError!,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          trailing: IconButton(
            tooltip: '重试',
            onPressed: _refreshMcpConnections,
            icon: const Icon(Icons.refresh),
          ),
        )
      else if (_loadingMcp && _mcpConnections.isEmpty)
        const _MenuStatus('正在读取连接器…')
      else if (_mcpConnections.isEmpty)
        const _MenuStatus('还没有安装 MCP 连接器')
      else if (enabled.isEmpty)
        const _MenuStatus('暂无已启用的 MCP 连接器'),
      if (ready.isNotEmpty) ...[
        const _GroupLabel('已连接'),
        ...ready.map(_connectionRow),
      ],
      if (needsAttention.isNotEmpty) ...[
        if (ready.isNotEmpty) const Divider(height: 1),
        const _GroupLabel('需要处理'),
        ...needsAttention.map(_connectionRow),
      ],
    ];
  }

  Widget _connectionRow(McpConnectionRecord connection) => _featureRow(
    SkillPresentationIcon(
      marketConnectionPresentation(connection),
      size: 19,
      defaultAsset: 'mcp',
    ),
    connection.name,
    switch (connection.status) {
      McpInstallationState.ready =>
        Uri.tryParse(connection.url)?.host ?? connection.url,
      McpInstallationState.needsLogin => '待授权',
      McpInstallationState.installing => '安装中',
      McpInstallationState.connecting => '连接中',
      McpInstallationState.failed => '连接失败',
      McpInstallationState.unsupported => '暂不支持',
    },
    () => _selectMcp(connection),
  );

  void _showStatus(String message) => AppToast.show(context, message);

  Widget _icon(String name, {double size = 19}) => SvgPicture.asset(
    'assets/icons/capabilities/$name.svg',
    width: size,
    height: size,
    colorFilter: const ColorFilter.mode(Color(0xFF202124), BlendMode.srcIn),
  );

  Widget _pill({
    required String label,
    required String icon,
    required bool expanded,
    required VoidCallback? onTap,
  }) => ComposerActionCapsule(
    label: label,
    iconAsset: 'assets/icons/capabilities/$icon.svg',
    expanded: expanded,
    onTap: onTap,
  );

  Widget _featureRow(
    Widget icon,
    String title,
    String description,
    VoidCallback onTap, {
    Color titleColor = const Color(0xFF202124),
  }) => Semantics(
    button: true,
    label: description.isEmpty ? title : '$title，$description',
    onTap: onTap,
    excludeSemantics: true,
    child: InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          child: Row(
            children: [
              SizedBox.square(dimension: 19, child: Center(child: icon)),
              const SizedBox(width: 10),
              Expanded(
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final name = Text(
                      title,
                      style: TextStyle(
                        color: titleColor,
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    );
                    if (description.isEmpty) return name;
                    final inline =
                        constraints.maxWidth > 300 &&
                        MediaQuery.textScalerOf(context).scale(14) < 19;
                    final detail = Text(
                      description,
                      style: const TextStyle(
                        color: Color(0xFF62666D),
                        fontSize: 13,
                      ),
                    );
                    return inline
                        ? Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Flexible(child: name),
                              const SizedBox(width: 8),
                              Expanded(flex: 3, child: detail),
                            ],
                          )
                        : Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [name, detail],
                          );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );

  Widget _quickAction(
    ComposerQuickAction action,
    String description,
    VoidCallback onTap,
  ) => action.withLabelInk(
    (ink) => _featureRow(
      action.buildIcon(),
      action.label,
      description,
      onTap,
      titleColor: ink,
    ),
    background: Colors.white,
  );

  Widget _recordRow(CapabilityRecord record) => _featureRow(
    SkillPresentationIcon(
      marketRecordPresentation(record),
      size: 19,
      defaultAsset: record.kind.name,
    ),
    record.displayName,
    record.description,
    () => _selectRecord(record),
  );

  List<Widget> _capabilityRows() {
    final available = _records.where(
      (record) =>
          record.enabled && record.syncState == CapabilitySyncState.synced,
    );
    final skills = available.where(
      (record) => record.kind == CapabilityKind.skill,
    );
    final plugins = available.where(
      (record) => record.kind == CapabilityKind.plugin,
    );
    return [
      const _GroupLabel('快捷功能'),
      _quickAction(
        ComposerQuickAction.createSkill,
        '根据描述生成技能',
        _selectCreateSkill,
      ),
      _quickAction(
        ComposerQuickAction.visualize,
        '把文字做成图解',
        _selectVisualization,
      ),
      _quickAction(ComposerQuickAction.drawing, '打开画板', () {
        _closeMenu();
        widget.onDrawingSelected();
      }),
      const Divider(height: 1),
      if (skills.isNotEmpty) ...[
        const _GroupLabel('技能'),
        ...skills.map(_recordRow),
      ],
      if (plugins.isNotEmpty) ...[
        if (skills.isNotEmpty) const Divider(height: 1),
        const _GroupLabel('插件'),
        ...plugins.map(_recordRow),
      ],
      if (_recordsFailed && !_loadingRecords)
        TextButton(onPressed: _refresh, child: const Text('读取已安装能力失败，重试'))
      else if (available.isEmpty)
        _MenuStatus(
          _loadingRecords
              ? '正在读取已安装的能力…'
              : _records.isEmpty
              ? '还没有安装技能或插件'
              : '暂无可用的技能或插件',
        ),
    ];
  }

  Widget _buildMenuOverlay(BuildContext context, OverlayChildLayoutInfo info) {
    final menu = _menu;
    if (menu == null) return const SizedBox.shrink();
    final anchor = MatrixUtils.transformRect(
      info.childPaintTransform,
      Offset.zero & info.childSize,
    );
    final viewportLimit = (info.overlaySize.height * .6)
        .clamp(180.0, 520.0)
        .toDouble();
    final bottom = anchor.top - 8;
    final view = View.of(context);
    final height = math.min(
      viewportLimit,
      bottom - view.viewPadding.top / view.devicePixelRatio - 10,
    );
    if (height <= 0 || anchor.isEmpty) return const SizedBox.shrink();

    final isMcp = menu == _ComposerMenu.mcp;
    final rows = isMcp ? _mcpRows() : _capabilityRows();
    final header = Padding(
      padding: const EdgeInsetsDirectional.only(start: 16, end: 4),
      child: Row(
        children: [
          _icon(isMcp ? 'mcp_connector' : 'skill_plugin_capsule'),
          const SizedBox(width: 10),
          Expanded(
            child: Semantics(
              header: true,
              child: Text(
                isMcp ? 'MCP 连接器' : '技能 / 插件',
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
          IconButton(
            tooltip: '关闭菜单',
            constraints: const BoxConstraints.tightFor(width: 48, height: 48),
            onPressed: _closeMenu,
            icon: SvgPicture.asset(
              'assets/icons/note_format/close.svg',
              width: 14,
              height: 14,
            ),
          ),
        ],
      ),
    );
    final add = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Divider(height: 1),
        InkWell(
          onTap: () {
            _closeMenu();
            widget.onOpenMarket();
          },
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
              child: Row(
                children: [
                  SvgPicture.asset(
                    'assets/icons/extension_market/detail/plus.svg',
                    width: 19,
                    height: 19,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      isMcp ? '添加连接器' : '添加技能 / 插件',
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ),
                  Transform.rotate(
                    angle: -math.pi / 2,
                    child: SvgPicture.asset(
                      'assets/icons/extension_market/detail/caret-down.svg',
                      width: 12,
                      height: 12,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
    final useCompactScroll =
        height < 112 + MediaQuery.textScalerOf(context).scale(15) - 15;
    final list = ListView(
      primary: false,
      shrinkWrap: true,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      children: useCompactScroll ? [header, ...rows, add] : rows,
    );
    return Positioned(
      left: anchor.left,
      bottom: info.overlaySize.height - bottom,
      width: anchor.width,
      height: height,
      child: Align(
        alignment: Alignment.bottomCenter,
        child: TapRegion(
          groupId: widget.editorTapRegionGroup,
          onTapOutside: (_) => _closeMenu(),
          child: Material(
            key: const ValueKey('home-composer-capability-panel'),
            color: Colors.white,
            elevation: 4,
            shadowColor: const Color(0x24202124),
            surfaceTintColor: Colors.transparent,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(22),
              side: const BorderSide(color: Color(0xFFE6E7E9)),
            ),
            clipBehavior: Clip.antiAlias,
            child: useCompactScroll
                ? list
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      header,
                      Flexible(child: list),
                      add,
                    ],
                  ),
          ),
        ),
      ),
    );
  }

  Widget _draftReviewPanel(CapabilityDraft draft) => Container(
    margin: const EdgeInsets.only(bottom: 8),
    padding: const EdgeInsets.fromLTRB(16, 12, 14, 10),
    decoration: BoxDecoration(
      color: Colors.white,
      border: Border.all(color: const Color(0xFFE0E0E0)),
      borderRadius: BorderRadius.circular(22),
      boxShadow: const [
        BoxShadow(
          color: Color(0x0A000000),
          blurRadius: 15,
          offset: Offset(0, 4),
        ),
      ],
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            _icon('auto_stories', size: 20),
            const SizedBox(width: 9),
            const Expanded(
              child: Text(
                '技能预览与试用结果',
                style: TextStyle(color: Color(0xFF555555), fontSize: 14),
              ),
            ),
            IconButton(
              tooltip: '稍后处理',
              onPressed: widget.onDismissReviewDraft,
              icon: const Icon(Icons.close, size: 19, color: Color(0xFF777777)),
              constraints: const BoxConstraints.tightFor(width: 40, height: 40),
              padding: EdgeInsets.zero,
            ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(1, 0, 1, 8),
          child: Text(
            draft.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: Color(0xFF202124),
              fontSize: 16,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
        if (draft.description.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(
              draft.description,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Color(0xFF777777), fontSize: 13),
            ),
          ),
        const Text(
          '试用回复已显示在对话中。检查后保存，或补充建议再生成一版。',
          style: TextStyle(color: Color(0xFF777777), fontSize: 13),
        ),
        const SizedBox(height: 7),
        Row(
          children: [
            OutlinedButton(
              onPressed: _savingDraft || _deletingDraft
                  ? null
                  : () async {
                      setState(() => _savingDraft = true);
                      try {
                        await widget.onSaveReviewDraft(draft);
                        if (mounted) _showStatus('技能已保存到本机');
                        await _refresh();
                      } catch (error) {
                        if (mounted) _showStatus('保存失败：$error');
                      } finally {
                        if (mounted) setState(() => _savingDraft = false);
                      }
                    },
              style: OutlinedButton.styleFrom(
                foregroundColor: const Color(0xFF303134),
                side: const BorderSide(color: Color(0xFFD5D5D5)),
                minimumSize: const Size(100, 42),
              ),
              child: const Text('直接保存'),
            ),
            const SizedBox(width: 9),
            TextButton(
              onPressed: _savingDraft || _deletingDraft
                  ? null
                  : () async => widget.onReviseReviewDraft(draft),
              style: TextButton.styleFrom(
                foregroundColor: const Color(0xFF303134),
                minimumSize: const Size(120, 42),
              ),
              child: const Text('修改后再看'),
            ),
          ],
        ),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: _savingDraft || _deletingDraft
                ? null
                : () async {
                    setState(() => _deletingDraft = true);
                    try {
                      await widget.onDeleteReviewDraft(draft);
                      if (mounted) _showStatus('未保存内容已丢弃');
                      await _refresh();
                    } catch (error) {
                      if (mounted) _showStatus('删除失败：$error');
                    } finally {
                      if (mounted) setState(() => _deletingDraft = false);
                    }
                  },
            icon: const Icon(Icons.delete_outline, size: 18),
            label: const Text('不保存'),
            style: TextButton.styleFrom(
              foregroundColor: const Color(0xFFB3261E),
              minimumSize: const Size(100, 40),
            ),
          ),
        ),
      ],
    ),
  );

  Widget _trigger(_ComposerMenu menu, String label, String icon) => _pill(
    label: label,
    icon: icon,
    expanded: _menu == menu,
    onTap: widget.isReadingSpace ? () => _openMenu(menu) : null,
  );

  @override
  Widget build(BuildContext context) => PopScope<void>(
    canPop: _menu == null,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop) _closeMenu();
    },
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (widget.isReadingSpace && widget.reviewDraft != null)
          _draftReviewPanel(widget.reviewDraft!),
        Offstage(
          offstage: _menu != null,
          child: ExcludeFocus(
            excluding: _menu != null,
            child: LayoutBuilder(
              builder: (context, constraints) {
                const gap = 8.0;
                final buttonConstraints = BoxConstraints(
                  maxWidth: math.max(1.0, (constraints.maxWidth - gap) / 2),
                );
                final controls = SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    spacing: gap,
                    children: [
                      if (widget.leadingControl != null) widget.leadingControl!,
                      ConstrainedBox(
                        constraints: buttonConstraints,
                        child: _trigger(
                          _ComposerMenu.capabilities,
                          '技能 / 插件',
                          'skill_plugin_capsule',
                        ),
                      ),
                      ConstrainedBox(
                        constraints: buttonConstraints,
                        child: _trigger(
                          _ComposerMenu.mcp,
                          'MCP 连接器',
                          'mcp_connector',
                        ),
                      ),
                    ],
                  ),
                );
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Expanded(child: controls),
                    if (widget.trailingControl != null) ...[
                      TickerMode(
                        enabled: _menu == null,
                        child: widget.trailingControl!,
                      ),
                      SizedBox(
                        width: (constraints.maxWidth * .13 - 32).clamp(0, 88),
                      ),
                    ],
                  ],
                );
              },
            ),
          ),
        ),
        OverlayPortal.overlayChildLayoutBuilder(
          controller: _menuPortal,
          overlayChildBuilder: _buildMenuOverlay,
          child: widget.composer,
        ),
      ],
    ),
  );
}

class _GroupLabel extends StatelessWidget {
  const _GroupLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(8, 9, 8, 3),
    child: Semantics(
      header: true,
      child: Text(
        text,
        style: const TextStyle(color: Color(0xFF62666D), fontSize: 12),
      ),
    ),
  );
}

class _MenuStatus extends StatelessWidget {
  const _MenuStatus(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(8, 15, 8, 16),
    child: Text(
      text,
      style: const TextStyle(color: Color(0xFF62666D), fontSize: 14),
    ),
  );
}
