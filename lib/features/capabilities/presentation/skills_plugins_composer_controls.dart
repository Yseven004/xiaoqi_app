import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:pi_resources/context_compression.dart';
import 'package:pi_resources/memory.dart';

import '../../../services/account_preferences.dart';
import '../../../widgets/app_toast.dart';
import '../../../widgets/composer_action_capsule.dart';
import '../../../widgets/home_composer_menu.dart';
import '../../../widgets/home_composer_sources.dart';
import '../../../widgets/learning_controls.dart' show isLearningTablet;
import '../../../widgets/pi_press_theme.dart';
import '../data/capability_models.dart';
import '../data/capability_cloud_sync.dart';
import '../data/capability_store.dart';
import '../data/note_visualization_selection.dart';
import 'composer_quick_action.dart';
import 'capability_tag_text_controller.dart';
import '../../study_notes/note_gallery.dart';
import 'market_authoring_ui.dart';
import 'skill_presentation.dart';

const manualCompressionMinimum = 10;
bool canCompressContext(double? percent) =>
    percent != null && percent.isFinite && percent >= manualCompressionMinimum;

/// Capability pickers anchored to the actual chat input.
class SkillsPluginsComposerControls extends StatefulWidget {
  const SkillsPluginsComposerControls({
    required this.isReadingSpace,
    this.isReadingDiscussion = false,
    this.compactHome = false,
    this.hideToolbar = false,
    this.contextSnapshot,
    this.contextBusy = false,
    this.onCompressContext,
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
    this.tagController,
    this.editorTapRegionGroup,
    this.dismissMenu = false,
    this.reviewDraft,
    this.taskTitle = '学习任务',
    this.taskArt,
    this.taskMenuBuilder,
    this.onSearchFocusChanged,
    this.trailingControl,
    this.onReturnToAddMenu,
    this.onCloseMenu,
    this.cloud,
    super.key,
  });

  final bool isReadingSpace;
  // Home and the reading companion both enable the shared workspace menu.
  final bool isReadingDiscussion;
  final bool compactHome;
  final bool hideToolbar;
  final bool contextBusy;
  final String? contextSnapshot;
  final VoidCallback? onCompressContext;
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
  final CapabilityTagTextController? tagController;
  final Object? editorTapRegionGroup;
  final bool dismissMenu;
  final String taskTitle;
  final Widget? taskArt;
  final Widget Function(ComposerMenuHost, VoidCallback)? taskMenuBuilder;
  final ValueChanged<bool>? onSearchFocusChanged;
  final Widget? trailingControl;

  /// With a parent add menu, keep the same portal but omit the home toolbar.
  final VoidCallback? onReturnToAddMenu;
  final VoidCallback? onCloseMenu;
  final CapabilityCloudSync? cloud;

  @override
  State<SkillsPluginsComposerControls> createState() =>
      _SkillsPluginsComposerControlsState();
}

enum _ComposerMenu { task, tools, sources, notes }

// Keep existing menu instances alive across a Flutter hot reload.
typedef SkillsPluginsComposerControlsState =
    _SkillsPluginsComposerControlsState;

class _SkillsPluginsComposerControlsState
    extends State<SkillsPluginsComposerControls> {
  late final _cloud = widget.cloud ?? CapabilityCloudSync.instance;
  final _store = CapabilityStore.instance;
  final _menuPortal = OverlayPortalController();
  _ComposerMenu? _menu;
  static const _historyKey = 'home.composer.recent';
  List<String> _recent = const [];
  bool _searchFocused = false;

  Future<void> _loadRecent() async {
    final revision = _cloud.emailSessionRevision.value;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (mounted && revision == _cloud.emailSessionRevision.value) {
        setState(() => _recent = prefs.getStringList(_historyKey) ?? const []);
      }
    } catch (_) {
      /* Keep the store ordering when preferences are unavailable. */
    }
  }

  Future<void> _recordUse(String id) async {
    final revision = _cloud.emailSessionRevision.value;
    _recent = [id, ..._recent.take(63)];
    try {
      final prefs = await SharedPreferences.getInstance();
      if (revision == _cloud.emailSessionRevision.value) {
        await prefs.setStringList(_historyKey, _recent);
      }
    } catch (_) {
      /* Ranking must not block selection. */
    }
  }

  List<CapabilityRecord> _records = const [];
  List<McpConnectionRecord> _mcpConnections = const [];
  Map<String, McpCatalogEntry> _mcpCatalog = const {};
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
    widget.tagController?.notePicker.addListener(_showNotes);
    widget.tagController?.addListener(_checkNotes);
    _cloud.officialTools.addListener(_checkNotes);
    _recordsChanges = _store.recordsChanges.listen(
      (_) => unawaited(_readLocalRecords()),
    );
    unawaited(_refresh());
  }

  @override
  void didUpdateWidget(covariant SkillsPluginsComposerControls oldWidget) {
    super.didUpdateWidget(oldWidget);
    if(widget.tagController!=oldWidget.tagController){
      oldWidget.tagController?.notePicker.removeListener(_showNotes);
      oldWidget.tagController?.removeListener(_checkNotes);
      widget.tagController?.notePicker.addListener(_showNotes);
      widget.tagController?.addListener(_checkNotes);
      _checkNotes();
    }
    final leftReadingSpace = !widget.isReadingSpace && oldWidget.isReadingSpace;
    if (leftReadingSpace || (widget.dismissMenu && !oldWidget.dismissMenu)) {
      _menu = null;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _menu == null && _menuPortal.isShowing) {
          _searchFocus(false);
          _menuPortal.hide();
          widget.onCloseMenu?.call();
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
        _menu == _ComposerMenu.tools) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && widget.isSignedIn && _menu == _ComposerMenu.tools) {
          unawaited(_refreshMcpConnections());
        }
      });
    }
  }

  @override
  void dispose() {
    widget.tagController?.notePicker.removeListener(_showNotes);
    widget.tagController?.removeListener(_checkNotes);
    _cloud.officialTools.removeListener(_checkNotes);
    _cloud.emailSessionRevision.removeListener(_onSessionChanged);
    unawaited(_recordsChanges.cancel());
    super.dispose();
  }

  void _onSessionChanged() {
    _mcpRequest++;
    _recent = const [];
    _closeMenu();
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

  Future<void> _selectBuiltin(String id, String name) async {
    final revision = _cloud.emailSessionRevision.value;
    _closeMenu();
    if (widget.isSignedIn) {
      try {
        await _cloud.requireBuiltinSkillEnabled(id, name);
      } on StateError catch (error) {
        if (mounted) AppToast.show(context, error.message.toString());
        return;
      }
      if (!mounted ||
          !widget.isSignedIn ||
          revision != _cloud.emailSessionRevision.value) {
        return;
      }
    }
    if (const {
      browserOperationId,
      findSkillsId,
      skillInstallerId,
      memorySkill,
    }.contains(id)) {
      unawaited(_recordUse('builtin:$id'));
    }
    widget.onCapabilitySelected({
      'type': 'builtin_skill',
      'id': id,
      'name': name,
    });
  }

  void _selectRecord(CapabilityRecord record) {
    unawaited(_recordUse(record.id));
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
      final selection = await noteVisualizationSelection(cloud: _cloud);
      if (mounted) widget.onCapabilitySelected(selection);
    } on StateError catch (error) {
      if (mounted) AppToast.show(context, error.message.toString());
    }
  }

  void showTools() => _openMenu(_ComposerMenu.tools);
  void showSources() => _openMenu(_ComposerMenu.sources);
  void dismiss() => _closeMenu();

  bool get _canChoose=>widget.isReadingSpace && !widget.dismissMenu &&
      _cloud.toolAvailable(superNotesId) && widget.tagController?.hasNoteTag==true;
  void _checkNotes(){
    if(_menu!=_ComposerMenu.notes || _canChoose)return;
    WidgetsBinding.instance.addPostFrameCallback((_){
      if(mounted && _menu==_ComposerMenu.notes && !_canChoose)_closeMenu();
    });
  }
  void _showNotes(){
    if(mounted && _canChoose)_openMenu(_ComposerMenu.notes);
  }
  void _closeMenu() {
    if (_menu == null) return;
    _searchFocus(false);
    _menuPortal.hide();
    setState(() => _menu = null);
    widget.onCloseMenu?.call();
  }

  void _openMenu(_ComposerMenu menu) {
    if (!mounted || !widget.isReadingSpace) return;
    widget.onOpenMenu();
    _usage = null;
    setState(() => _menu = menu);
    _menuPortal.show();
    if (menu != _ComposerMenu.task && menu!=_ComposerMenu.notes) unawaited(_loadRecent());
    if (menu == _ComposerMenu.tools) {
      if (widget.isSignedIn) {
        unawaited(_refreshMcpConnections());
        _cloud.loadBuiltinSkillSettings().ignore();
      }
      unawaited(_refresh());
    }
  }

  Future<void> _refreshMcpConnections() async {
    final request = ++_mcpRequest;
    setState(() {
      _mcpConnections = const [];
      _mcpCatalog = const {};
      _loadingMcp = true;
      _mcpLoadError = null;
    });
    try {
      _cloud.invalidateMarketCache('connections');
      final items = (await _cloud.listMcpConnections())
          .where((connection) => connection.isUsable)
          .toList(growable: false);
      if (!mounted || request != _mcpRequest) return;
      setState(() {
        _mcpConnections = items;
        _loadingMcp = false;
      });
      if (items.any(
        (c) =>
            c.catalogId != null &&
            !mcpMarketDescriptions.containsKey(c.catalogId),
      )) {
        final catalog = await _cloud.listMcpCatalog();
        if (mounted && request == _mcpRequest) {
          setState(
            () => _mcpCatalog = {for (final item in catalog) item.id: item},
          );
        }
      }
    } catch (error) {
      if (!mounted || request != _mcpRequest || !_loadingMcp) return;
      setState(() {
        _mcpLoadError = error.toString();
        _loadingMcp = false;
      });
    }
  }

  void _selectMcp(McpConnectionRecord connection) {
    if (!connection.isUsable || !_mcpConnections.contains(connection)) return;
    unawaited(_recordUse('mcp:${connection.id}'));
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

  void _showStatus(String message) => AppToast.show(context, message);

  Widget _icon(String name, {double size = 19}) => SvgPicture.asset(
    'assets/icons/capabilities/$name.svg',
    width: size,
    height: size,
    colorFilter: const ColorFilter.mode(Color(0xFF202124), BlendMode.srcIn),
  );

  void _searchFocus(bool focused) {
    if (_searchFocused == focused) return;
    _searchFocused = focused;
    widget.onSearchFocusChanged?.call(focused);
  }

  String? _usageId;
  Future<double>? _usage;
  double? _percent;
  bool _usageFailed = false;

  Future<void> _readUsage(Future<double> request) async {
    try {
      final percent = await request;
      if (mounted && identical(_usage, request)) {
        setState(() => _percent = percent);
      }
    } catch (_) {
      if (mounted && identical(_usage, request)) {
        setState(() => _usageFailed = true);
      }
    }
  }

  ComposerMenuItem _compressionAction({required bool compact}) {
    final id = widget.contextBusy ? null : widget.contextSnapshot;
    if (_usage == null || id != _usageId) {
      _usageId = id;
      _percent = null;
      _usageFailed = false;
      _usage = id == null ? null : _cloud.contextUsage(id);
      if (_usage case final request?) unawaited(_readUsage(request));
    }
    final percent = _percent;
    final enabled = id != null && canCompressContext(percent);
    final detail = switch (percent) {
      _ when widget.contextBusy => '回复结束后可压缩',
      _ when id == null => '暂无可压缩的历史',
      _ when _usageFailed => '暂时无法读取占用',
      null => '正在读取占用',
      _ when !enabled => '占用达到 $manualCompressionMinimum% 后可压缩',
      _ => compressionDescription,
    };
    Widget usage(bool icon) {
      final ink = Theme.of(context).colorScheme.onSurface;
      if (icon) {
        final ring = SizedBox.square(
          dimension: compact ? 18 : 22,
          child: CircularProgressIndicator(
            value: (percent ?? 0) / 100,
            color: ink.withValues(alpha: .82),
            backgroundColor: ink.withValues(alpha: .16),
            strokeWidth: compact ? 2.6 : 3.4,
            strokeCap: StrokeCap.round,
          ),
        );
        return compact ? Center(child: ring) : ring;
      }
      final value = percent == null
          ? '—'
          : percent > 0 && percent < 1
          ? '<1%'
          : '${percent < manualCompressionMinimum ? percent.floor() : percent.round()}%';
      return Text(
        '已用 $value',
        semanticsLabel: percent == null ? '占用暂不可用' : '上下文估算已用 $value',
        style: TextStyle(fontSize: 13, color: ink.withValues(alpha: .62)),
      );
    }

    return ComposerMenuItem(
      id: 'builtin:$compressionSkill',
      title: compressionName,
      keywords: '压缩上下文 精简对话 压缩对话',
      detail: detail,
      enabled: enabled,
      art: usage(true),
      trailing: usage(false),
      select: () {
        if (!enabled || widget.contextBusy || id != widget.contextSnapshot) {
          return;
        }
        _closeMenu();
        widget.onCompressContext?.call();
      },
    );
  }

  ComposerMenuItem _builtinSkill(String id, String name, String intro) =>
      ComposerMenuItem(
        id: 'builtin:$id',
        title: name,
        detail: intro,
        keywords: switch (id) {
          browserOperationId => '网页截图 网页截屏 网页浏览 Playwright',
          findSkillsId => '查找技能 搜索插件',
          memorySkill => '记忆系统 个人偏好 记住 遗忘',
          _ => '安装技能 管理插件',
        },
        art: CapabilityArtwork(catalogId: id, kind: 'skill', size: 30),
        select: () => _selectBuiltin(id, name),
      );

  ComposerMenuItem _record(CapabilityRecord record) => ComposerMenuItem(
    id: record.id,
    title: record.displayName,
    detail: marketRecordIntro(record),
    keywords: '${record.name} ${record.description}',
    art: CapabilityArtwork(
      presentation: marketRecordPresentation(record),
      kind: record.kind.name,
      size: 30,
    ),
    select: () => _selectRecord(record),
  );

  ComposerMenuItem _connection(McpConnectionRecord c) => ComposerMenuItem(
    id: 'mcp:${c.id}',
    title: c.name,
    keywords: 'MCP 连接器 ${c.catalogId ?? ""}',
    detail: marketMcpIntro(c, _mcpCatalog[c.catalogId]),
    art: CapabilityArtwork(
      presentation: marketConnectionPresentation(c),
      kind: 'mcp',
      size: 30,
    ),
    select: () => _selectMcp(c),
  );

  Widget _buildMenuOverlay(BuildContext context, OverlayChildLayoutInfo info) {
    final host = ComposerMenuHost(
      layout: info,
      style: isLearningTablet(context)
          ? ComposerMenuStyle.standard
          : switch (_menu) {
              _ComposerMenu.task => ComposerMenuStyle.phoneTasks,
              _ComposerMenu.tools || _ComposerMenu.notes => ComposerMenuStyle.phoneTools,
              _ => ComposerMenuStyle.standard,
            },
      close: _closeMenu,
      onSearchFocus: _searchFocus,
      editorGroup: widget.editorTapRegionGroup,
      back: widget.onReturnToAddMenu == null
          ? null
          : () {
              _closeMenu();
              widget.onReturnToAddMenu!();
            },
    );
    switch (_menu) {
      case null:
        return const SizedBox.shrink();
      case _ComposerMenu.task:
        return widget.taskMenuBuilder!(
          host,
          () => _openMenu(_ComposerMenu.task),
        );
      case _ComposerMenu.notes:
        final account=_cloud.emailSessionRevision.value;
        final composer=widget.tagController;
        return NoteGallery(host:host,current:composer?.noteTemplate,onChoose:(template){
          if(!mounted || _menu!=_ComposerMenu.notes)return;
          if(_canChoose && account==_cloud.emailSessionRevision.value &&
              identical(composer,widget.tagController)){
            composer?.chooseNoteTemplate(template);
          }
          _closeMenu();
        });
      case _ComposerMenu.sources:
        return HomeComposerSources(
          host: host,
          recent: _recent,
          onSelected: widget.onCapabilitySelected,
          remember: (id) => unawaited(_recordUse(id)),
          reopen: () => _openMenu(_ComposerMenu.sources),
        );
      case _ComposerMenu.tools:
        ComposerMenuItem quick(
          ComposerQuickAction action, [
          VoidCallback? select,
        ]) => ComposerMenuItem(
          id: action.id,
          title: action.label,
          detail: host.compact ? action.compactSummary : action.summary,
          keywords: host.compact ? action.summary : '',
          art: SizedBox.square(dimension: 32, child: action.buildIcon()),
          select: select ?? () => _selectBuiltin(action.id, action.label),
        );

        return ListenableBuilder(
          listenable: Listenable.merge([
            _cloud.builtinSkillSettings,
            _cloud.menuOverrides,
            _cloud.officialTools,
          ]),
          builder: (context, _) {
            final settings = _cloud.builtinSkillSettings.value;
            final overrides = _cloud.menuOverrides.value;
            bool shown(String key) => widget.isSignedIn
                ? overrides != null && toolMenuVisible(key, overrides)
                : defaultMenuTools.contains(key);
            bool builtin(String id) =>
                _cloud.toolAvailable(id) &&
                shown('builtin:$id') &&
                (settings == null || settings[id] == true);
            final available = _records.where(
              (r) =>
                  r.enabled &&
                  shown('cap:${r.id}') &&
                  r.syncState == CapabilitySyncState.synced &&
                  !(r.origin == 'market' &&
                      r.source['curated_capability_id'] == superNotesId),
            );
            final connections = _mcpConnections.where(
              (c) => shown('mcp:${c.id}'),
            );
            return ComposerMenuPanel(
              host: host,
              title: '快捷操作',
              groups: [
                ComposerMenuGroup('快捷操作', [
                  if (builtin(createSkillId))
                    quick(ComposerQuickAction.createSkill),
                  if (builtin(noteVisualizationSkillId) &&
                      settings?[superNotesId] != false)
                    quick(ComposerQuickAction.visualize, _selectVisualization),
                  if (builtin(superNotesId))
                    quick(ComposerQuickAction.superNotes),
                  if (widget.onCompressContext != null &&
                      !widget.isReadingDiscussion &&
                      settings?[compressionSkill] == true &&
                      builtin(compressionSkill))
                    _compressionAction(compact: host.compact),
                  if (_cloud.toolAvailable(drawingBoardId))
                    quick(ComposerQuickAction.drawing, () {
                      _closeMenu();
                      widget.onDrawingSelected();
                    }),
                ]),
                for (final kind in CapabilityKind.values)
                  ComposerMenuGroup(
                    kind == CapabilityKind.skill ? '技能' : '插件',
                    frequentMenuItems([
                      if (kind == CapabilityKind.skill && settings != null) ...[
                        if (builtin(browserOperationId))
                          _builtinSkill(
                            browserOperationId,
                            browserOperationName,
                            browserOperationIntro,
                          ),
                        if (builtin(findSkillsId))
                          _builtinSkill(
                            findSkillsId,
                            findSkillsName,
                            findSkillsIntro,
                          ),
                        if (builtin(memorySkill) && !widget.isReadingDiscussion)
                          _builtinSkill(
                            memorySkill,
                            memoryName,
                            memoryDescription,
                          ),
                        if (builtin(skillInstallerId))
                          _builtinSkill(
                            skillInstallerId,
                            skillInstallerName,
                            skillInstallerIntro,
                          ),
                      ],
                      ...available.where((r) => r.kind == kind).map(_record),
                    ], _recent),
                  ),
                if (connections.isNotEmpty)
                  ComposerMenuGroup(
                    '连接器',
                    frequentMenuItems(connections.map(_connection), _recent),
                  ),
              ],
              status: [
                if (_recordsFailed && !_loadingRecords)
                  TextButton(
                    style: PiPressTheme.buttonStyle(),
                    onPressed: _refresh,
                    child: const Text('读取工具失败，点击重试'),
                  ),
                if (_mcpLoadError != null && !_loadingMcp)
                  TextButton(
                    style: PiPressTheme.buttonStyle(),
                    onPressed: _refreshMcpConnections,
                    child: const Text('读取连接器失败，点击重试'),
                  ),
                if (!widget.isSignedIn && widget.onRequestLogin != null)
                  TextButton(
                    style: PiPressTheme.buttonStyle(),
                    onPressed: () {
                      _closeMenu();
                      unawaited(widget.onRequestLogin!());
                    },
                    child: const Text('登录后可使用连接器'),
                  ),
              ],
              footer: [
                ComposerMenuAction(
                  '添加工具',
                  PhosphorIconsRegular.plus,
                  () {
                    _closeMenu();
                    widget.onOpenMarket();
                  },
                  more: true,
                  compact: host.compact,
                ),
              ],
            );
          },
        );
    }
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

  Widget _trigger(_ComposerMenu menu, String label, IconData icon) =>
      ComposerActionCapsule(
        compactHome: widget.compactHome,
        label: label,
        icon: icon,
        art: menu == _ComposerMenu.task ? widget.taskArt : null,
        expanded: _menu == menu,
        onTap: widget.isReadingSpace ? () => _openMenu(menu) : null,
      );

  @override
  Widget build(BuildContext context) {
    final portal = OverlayPortal.overlayChildLayoutBuilder(
      controller: _menuPortal,
      overlayChildBuilder: _buildMenuOverlay,
      child: widget.composer,
    );
    if (widget.onReturnToAddMenu != null) {
      if (widget.reviewDraft == null) return portal;
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: SingleChildScrollView(
              child: _draftReviewPanel(widget.reviewDraft!),
            ),
          ),
          portal,
        ],
      );
    }
    final split = Container(
      width: 1,
      height: widget.compactHome ? 14.4 : 16,
      margin: EdgeInsets.symmetric(horizontal: widget.compactHome ? 2.7 : 3),
      color: Theme.of(context).dividerColor.withValues(alpha: .23),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (widget.isReadingSpace && widget.reviewDraft != null)
          _draftReviewPanel(widget.reviewDraft!),
        Visibility(
          visible: _menu == null && !widget.hideToolbar,
          maintainState: true,
          maintainAnimation: true,
          maintainSize: true,
          child: LayoutBuilder(
            builder: (context, box) {
              final narrow =
                  box.maxWidth < 420 ||
                  MediaQuery.textScalerOf(context).scale(14) > 16;
              final controls = Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (widget.taskMenuBuilder != null) ...[
                    ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: narrow && widget.trailingControl != null
                            ? (box.maxWidth -
                                      (MediaQuery.sizeOf(context).width < 365
                                          ? 208
                                          : 230))
                                  .clamp(80.0, 144.0)
                            : box.maxWidth * .39,
                      ),
                      child: _trigger(
                        _ComposerMenu.task,
                        widget.taskTitle,
                        PhosphorIconsRegular.bookOpen,
                      ),
                    ),
                    split,
                  ],
                  _trigger(
                    _ComposerMenu.tools,
                    '工具',
                    PhosphorIconsRegular.squaresFour,
                  ),
                  split,
                  _trigger(
                    _ComposerMenu.sources,
                    '资料',
                    PhosphorIconsRegular.folder,
                  ),
                ],
              );
              return Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    child: Padding(
                      padding: EdgeInsets.only(
                        bottom: widget.compactHome ? 0 : 8,
                      ),
                      child: SingleChildScrollView(
                        primary: false,
                        scrollDirection: Axis.horizontal,
                        child: controls,
                      ),
                    ),
                  ),
                  if (widget.trailingControl != null) ...[
                    TickerMode(
                      enabled: _menu == null,
                      child: widget.trailingControl!,
                    ),
                    if (!narrow)
                      SizedBox(width: (box.maxWidth * .13 - 32).clamp(0, 88)),
                  ],
                ],
              );
            },
          ),
        ),
        // Reserve the entire toolbar before giving the draft its scrollable area.
        Flexible(
          child: SingleChildScrollView(
            primary: false,
            reverse: true,
            child: portal,
          ),
        ),
      ],
    );
  }
}
