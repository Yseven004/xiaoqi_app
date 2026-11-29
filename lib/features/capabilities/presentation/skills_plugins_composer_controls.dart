import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../../../widgets/app_toast.dart';
import '../../../widgets/composer_action_capsule.dart';
import '../data/capability_models.dart';
import '../data/capability_cloud_sync.dart';
import '../data/capability_store.dart';
import 'skill_presentation.dart';

/// Compact, inline capability picker anchored above the chat composer.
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
    this.reviewDraft,
    this.leadingControl,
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
  final Widget? leadingControl;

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
  final _menuTapRegionGroup = Object();
  final _stripKey = GlobalKey();
  final _menuButtonsKey = GlobalKey();
  final _capabilitiesKey = GlobalKey();
  final _mcpKey = GlobalKey();
  _ComposerMenu? _menu;
  List<CapabilityRecord> _records = const [];
  List<McpConnectionRecord> _mcpConnections = const [];
  bool _savingDraft = false;
  bool _deletingDraft = false;
  bool _loadingMcp = false;
  int _menuRequest = 0;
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
    if (leftReadingSpace) {
      _menuRequest++;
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
          if (records.isNotEmpty) _recordsFailed = false;
        });
      }
      return owner != null;
    } catch (_) {
      return false;
    }
  }

  Future<void> _refresh() async {
    final request = _recordsRequest;
    if (!await _readLocalRecords() ||
        !mounted ||
        request != _recordsRequest ||
        _loadingRecords) {
      return;
    }
    _loadingRecords = true;
    try {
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
        _loadingRecords = false;
      }
    }
  }

  void _selectAction(String id, String label) {
    _closeMenu();
    widget.onCapabilitySelected({'type': 'action', 'id': id, 'name': label});
  }

  String? _recordStatus(CapabilityRecord record) {
    if (!record.enabled) return '已停用';
    if (record.syncState == CapabilitySyncState.conflict) return '同步冲突';
    if (record.syncState != CapabilitySyncState.synced) return '尚未同步';
    return null;
  }

  void _selectRecord(CapabilityRecord record) {
    final status = _recordStatus(record);
    if (status != null) {
      _showStatus(switch (status) {
        '已停用' => '请到扩展市场的已安装列表启用此扩展',
        '同步冲突' => '此扩展有同步冲突，当前版本暂不可用',
        _ => '此扩展尚未同步，请联网同步后重试',
      });
      return;
    }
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

  void _closeMenu() {
    _menuRequest++;
    if (_menu == null) return;
    _menuPortal.hide();
    setState(() => _menu = null);
  }

  Future<void> _toggleMenu(_ComposerMenu menu) async {
    if (!widget.isReadingSpace) return;
    if (_menu == menu) {
      _closeMenu();
      return;
    }
    widget.onOpenMenu();
    if (_menu != null) _closeMenu();
    final request = ++_menuRequest;
    if (menu == _ComposerMenu.mcp && !widget.isSignedIn) {
      final signedIn = await widget.onRequestLogin?.call() ?? false;
      if (!mounted || request != _menuRequest) return;
      if (!signedIn) {
        _showStatus('登录后即可使用已保存的 MCP 连接器');
        return;
      }
    }
    final buttons = _menuButtonsKey.currentContext;
    if (buttons != null) {
      await Scrollable.ensureVisible(
        buttons,
        alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
      );
    }
    if (!mounted || request != _menuRequest || !widget.isReadingSpace) return;
    setState(() => _menu = menu);
    _menuPortal.show();
    if (menu == _ComposerMenu.mcp) {
      unawaited(_refreshMcpConnections());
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
        connection.needsLogin ? '请到扩展市场的连接管理完成授权' : '请到扩展市场的连接管理检查连接状态',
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

  Widget _mcpMenuContents() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    mainAxisSize: MainAxisSize.min,
    children: [
      const Padding(
        padding: EdgeInsets.fromLTRB(8, 4, 8, 8),
        child: Text(
          '本轮使用 MCP',
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
        ),
      ),
      if (_mcpLoadError != null)
        ListTile(
          dense: true,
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
        const Padding(padding: EdgeInsets.all(8), child: Text('正在读取连接器…'))
      else if (_mcpConnections.isEmpty)
        const Padding(
          padding: EdgeInsets.fromLTRB(8, 8, 8, 12),
          child: Text(
            '还没有连接器。先到扩展市场的 MCP 页添加一个远程服务。',
            style: TextStyle(color: Color(0xFF6F7784), height: 1.4),
          ),
        )
      else
        for (final connection in _mcpConnections)
          _featureRow(
            'mcp_connector',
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
            leading: SkillPresentationIcon(
              connection.icon,
              size: 22,
              defaultAsset: 'mcp',
            ),
          ),
    ],
  );

  void _showStatus(String message) => AppToast.show(context, message);

  Widget _icon(String name, {double size = 20}) => SvgPicture.asset(
    'assets/icons/capabilities/$name.svg',
    width: size,
    height: size,
    colorFilter: name == 'web_search'
        ? null
        : const ColorFilter.mode(Color(0xFF202124), BlendMode.srcIn),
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
    String icon,
    String title,
    String description,
    VoidCallback onTap, {
    Widget? leading,
  }) => Semantics(
    button: true,
    label: '$title，$description',
    child: Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
          child: Row(
            children: [
              SizedBox(
                width: 24,
                child: Center(child: leading ?? _icon(icon, size: 22)),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        color: Color(0xFF111111),
                        fontSize: 16,
                        height: 1.2,
                      ),
                    ),
                    if (description.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        description,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Color(0xFF647086),
                          fontSize: 13,
                          height: 1.25,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );

  Widget _recordRow(CapabilityRecord record) => _featureRow(
    'skill_plugin_capsule',
    record.displayName,
    _recordStatus(record) ?? '',
    () => _selectRecord(record),
    leading: record.kind == CapabilityKind.plugin
        ? SkillPresentationIcon(
            record.presentation,
            size: 22,
            defaultAsset: 'extension',
          )
        : null,
  );

  BoxDecoration _panelDecoration() => BoxDecoration(
    color: Colors.white,
    border: Border.all(color: const Color(0xFFE0E0E0)),
    borderRadius: BorderRadius.circular(22),
    boxShadow: const [
      BoxShadow(color: Color(0x0A000000), blurRadius: 15, offset: Offset(0, 4)),
    ],
  );

  Widget _menuPanel() {
    final skills = _records.where(
      (record) => record.kind == CapabilityKind.skill,
    );
    final plugins = _records.where(
      (record) => record.kind == CapabilityKind.plugin,
    );
    final hasSavedCapabilities = skills.isNotEmpty || plugins.isNotEmpty;
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 17, 10, 12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _featureRow(
            'skill_plugin_capsule',
            '创建技能',
            '根据描述生成有趣的技能',
            () => _selectAction('create-skill', '创建技能'),
          ),
          _featureRow(
            'image',
            '创建图像',
            '可视化呈现任何内容',
            () => _selectAction('create-image', '创建图像'),
          ),
          _featureRow('brush', '绘图', '用绘图更直观地表达想法', () {
            _closeMenu();
            widget.onDrawingSelected();
          }),
          if (hasSavedCapabilities) ...[
            const Divider(height: 18, color: Color(0xFFE2E4E8)),
            if (skills.isNotEmpty) ...[
              const _GroupLabel('技能', emphasized: true),
              for (final record in skills) _recordRow(record),
            ],
            if (plugins.isNotEmpty) ...[
              const _GroupLabel('插件'),
              for (final record in plugins) _recordRow(record),
            ],
          ],
          if (_recordsFailed)
            TextButton(onPressed: _refresh, child: const Text('读取已安装能力失败，重试')),
        ],
      ),
    );
  }

  Rect? _anchorRect(
    GlobalKey key,
    RenderBox strip,
    OverlayChildLayoutInfo info,
  ) {
    final box = key.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return null;
    final inStrip = MatrixUtils.transformRect(
      box.getTransformTo(strip),
      Offset.zero & box.size,
    );
    return MatrixUtils.transformRect(info.childPaintTransform, inStrip);
  }

  Widget _buildMenuOverlay(BuildContext context, OverlayChildLayoutInfo info) {
    final menu = _menu;
    final strip = _stripKey.currentContext?.findRenderObject();
    if (menu == null || strip is! RenderBox || !strip.attached) {
      return const SizedBox.shrink();
    }
    final skills = _anchorRect(_capabilitiesKey, strip, info);
    final mcp = _anchorRect(_mcpKey, strip, info);
    final target = menu == _ComposerMenu.mcp ? mcp : skills;
    if (target == null) return const SizedBox.shrink();

    final safe = MediaQuery.paddingOf(context);
    final usableLeft = safe.left + 16;
    final usableRight = info.overlaySize.width - safe.right - 16;
    final center = target.center.dx;
    double centeredWidth(double x) =>
        2 * math.min(x - usableLeft, usableRight - x);
    final width = math.min(
      (info.overlaySize.width * .4).clamp(210.0, 240.0).toDouble(),
      math.min(
        centeredWidth(skills?.center.dx ?? center),
        centeredWidth(mcp?.center.dx ?? center),
      ),
    );
    const gap = 8.0;
    final bottom = target.top - gap;
    final height = math.min(460.0, bottom - safe.top - 8);
    if (width <= 0 || height <= 0) return const SizedBox.shrink();
    return Positioned(
      left: center - width / 2,
      bottom: info.overlaySize.height - bottom,
      width: width,
      height: height,
      child: Align(
        alignment: Alignment.bottomCenter,
        child: TapRegion(
          groupId: _menuTapRegionGroup,
          child: Material(
            color: Colors.transparent,
            child: Container(
              decoration: _panelDecoration(),
              clipBehavior: Clip.antiAlias,
              child: SingleChildScrollView(
                child: menu == _ComposerMenu.mcp
                    ? Padding(
                        padding: const EdgeInsets.all(10),
                        child: _mcpMenuContents(),
                      )
                    : _menuPanel(),
              ),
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
                        if (mounted) _showStatus('技能已保存');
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

  Widget _trigger(
    _ComposerMenu menu,
    GlobalKey key,
    String label,
    String icon,
  ) {
    return SizedBox(
      key: key,
      child: TapRegion(
        groupId: _menuTapRegionGroup,
        onTapOutside: (_) => _closeMenu(),
        child: _pill(
          label: label,
          icon: icon,
          expanded: _menu == menu,
          onTap: widget.isReadingSpace
              ? () => unawaited(_toggleMenu(menu))
              : null,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return PopScope<void>(
      canPop: _menu == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _menu != null) _closeMenu();
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (widget.isReadingSpace && widget.reviewDraft != null)
            _draftReviewPanel(widget.reviewDraft!),
          OverlayPortal.overlayChildLayoutBuilder(
            controller: _menuPortal,
            overlayChildBuilder: _buildMenuOverlay,
            child: SizedBox(
              key: _stripKey,
              width: double.infinity,
              child: LayoutBuilder(
                builder: (context, constraints) {
                  // Both menu anchors occupy the same visible scroll segment.
                  const gap = 8.0;
                  final buttonConstraints = BoxConstraints(
                    maxWidth: math.max(1.0, (constraints.maxWidth - gap) / 2),
                  );
                  return NotificationListener<ScrollStartNotification>(
                    onNotification: (event) {
                      if (event.dragDetails != null && _menu != null) {
                        _closeMenu();
                      }
                      return false;
                    },
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          if (widget.leadingControl != null) ...[
                            widget.leadingControl!,
                            const SizedBox(width: gap),
                          ],
                          Row(
                            key: _menuButtonsKey,
                            mainAxisSize: MainAxisSize.min,
                            spacing: gap,
                            children: [
                              ConstrainedBox(
                                constraints: buttonConstraints,
                                child: _trigger(
                                  _ComposerMenu.capabilities,
                                  _capabilitiesKey,
                                  '技能 / 插件',
                                  'skill_plugin_capsule',
                                ),
                              ),
                              ConstrainedBox(
                                constraints: buttonConstraints,
                                child: _trigger(
                                  _ComposerMenu.mcp,
                                  _mcpKey,
                                  'MCP 连接器',
                                  'mcp_connector',
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _GroupLabel extends StatelessWidget {
  const _GroupLabel(this.text, {this.emphasized = false});

  final String text;
  final bool emphasized;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(9, 12, 9, 3),
    child: Text(
      text,
      style: TextStyle(
        color: const Color(0xFF727982),
        fontSize: emphasized ? 15 : 13,
      ),
    ),
  );
}
