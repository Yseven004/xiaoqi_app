part of 'extension_market_page.dart';

class _MarketDetailPage extends StatefulWidget {
  const _MarketDetailPage({
    required this.cloud,
    required this.entry,
    required this.onInstall,
    required this.onRemove,
    required this.onManage,
    required this.onEnable,
    required this.onSetVisible,
    required this.refresh,
    required this.retainedVersions,
    required this.onChat,
    required this.syncIssue,
    required this.onRetrySync,
    required this.onViewSyncIssue,
    required this.onCopyDraftLink,
    required this.onDeleteDraft,
    this.prepareInstall,
    this.onEdit,
    this.onCopyLink,
    this.onCheckUpdate,
    this.onManageVersions,
    this.onPluginConnection,
    this.availableConnections,
    this.readDocuments,
    this.readMcpTools,
    this.readOnly = false,
  });

  final _MarketEntry entry;
  final CapabilityCloudSync cloud;
  final Future<void> Function(_MarketEntry) onInstall,
      onRemove,
      onManage,
      onEnable;
  final Future<void> Function(_MarketEntry, bool) onSetVisible;
  final Future<void> Function(_MarketEntry)? onEdit,
      onCopyLink,
      onCheckUpdate,
      onManageVersions;
  final Future<void> Function(Map)? onPluginConnection;
  final List<McpConnectionRecord> Function()? availableConnections;
  final Future<Map<String, dynamic>> Function(String, {String? versionId})?
  readDocuments;
  final Future<List<Map<String, dynamic>>> Function(String, {String? toolName})?
  readMcpTools;
  final Future<_MarketEntry?> Function() refresh;
  final bool Function() retainedVersions;
  final void Function(_MarketEntry entry, String prompt) onChat;
  final CapabilitySyncFailure? Function(_MarketEntry) syncIssue;
  final Future<void> Function(_MarketEntry) onRetrySync;
  final Future<void> Function(_MarketEntry, CapabilitySyncFailure)
  onViewSyncIssue;
  final Future<void> Function(CapabilityDraft) onCopyDraftLink;
  final Future<void> Function(CapabilityDraft) onDeleteDraft;
  final Future<bool> Function(_MarketEntry)? prepareInstall;
  final bool readOnly;

  @override
  State<_MarketDetailPage> createState() => _MarketDetailPageState();
}

class _MarketDetailPageState extends State<_MarketDetailPage>
    with WidgetsBindingObserver {
  late _MarketEntry _entry = widget.entry;
  bool _busy = false;
  Future<Map<String, dynamic>>? _documents;
  Future<List<Map<String, dynamic>>>? _discoveredTools;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _documents = _readDocuments();
    _discoveredTools = _readMcpTools();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed &&
        !widget.readOnly &&
        _entry.connection != null &&
        !_busy) {
      unawaited(_perform((_) async {}));
    }
  }

  Future<void> _perform(Future<void> Function(_MarketEntry) operation) async {
    if (_busy || widget.readOnly) return;
    setState(() => _busy = true);
    try {
      await operation(_entry);
      if (!mounted) return;
      final next = await widget.refresh();
      if (!mounted) return;
      if (next == null) {
        Navigator.pop(context);
      } else {
        setState(() {
          final old = _entry.record?.currentVersion?.id;
          final wasAwaitingSync = _entry.awaitingSync;
          _entry = next;
          if (old != next.record?.currentVersion?.id ||
              wasAwaitingSync != next.awaitingSync) {
            _documents = _readDocuments();
          }
          _discoveredTools = _readMcpTools();
        });
      }
    } catch (_) {
      if (mounted) AppToast.show(context, '操作未完成，请重试');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _use([String prompt = '']) async {
    if (_busy) return;
    if (_entry.awaitingSync) {
      if (widget.onEdit case final edit? when _entry.hasNewerDraft) {
        await _perform(edit);
      } else if (widget.syncIssue(_entry) case final issue?
          when !issue.canRetry) {
        await _perform((entry) => widget.onViewSyncIssue(entry, issue));
      } else {
        await _perform(widget.onRetrySync);
      }
      return;
    }
    if (_entry.connection?.enabled == false ||
        _entry.record?.enabled == false) {
      await _perform(widget.onEnable);
      return;
    }
    if (_entry.needsMcpConnection) {
      await _perform(widget.onManage);
      return;
    }
    if (!_entry.installed && !_entry.builtIn && _entry.connection == null) {
      final prepare = widget.prepareInstall;
      if (prepare != null && !await prepare(_entry)) return;
      if (!mounted || _busy) return;
      await _perform(widget.onInstall);
      if (!mounted || (_entry.connection == null && !_entry.installed)) return;
      if (prompt.isEmpty) return;
    }
    if (_entry.connection != null && !_entry.connectionReady) return;
    widget.onChat(_entry, prompt);
  }

  String get _actionLabel => _entry.awaitingSync
      ? _entry.hasNewerDraft && widget.onEdit != null
            ? '继续编辑'
            : widget.syncIssue(_entry)?.canRetry == false
            ? '查看问题'
            : '重试'
      : _entry.needsMcpConnection
      ? (_entry.installed
            ? '重新连接'
            : _entry.connection?.status == McpInstallationState.failed
            ? '重试'
            : '连接${_entry.name}')
      : !_entry.installed && !_entry.builtIn && _entry.connection == null
      ? _entry.kind == ExtensionKind.mcp
            ? '连接${_entry.name}'
            : '安装'
      : _entry.connection?.enabled == false || _entry.record?.enabled == false
      ? '启用'
      : _entry.connection != null && !_entry.connectionReady
      ? '重新连接'
      : '在聊天中使用';

  String get _status => switch (_entry.connection?.status) {
    _ when _entry.connection?.enabled == false => '已停用',
    McpInstallationState.ready when _entry.connectionReady => '已连接',
    McpInstallationState.ready => '未连接',
    McpInstallationState.needsLogin
        when _entry.accountConnector == null &&
            _entry.connection?.authMode == 'bearer' =>
      '待配置',
    McpInstallationState.needsLogin => _entry.installed ? '授权失效' : '未连接',
    McpInstallationState.installing => '安装中',
    McpInstallationState.connecting => '连接中',
    McpInstallationState.failed => '连接失败',
    McpInstallationState.unsupported => '暂不支持',
    _ => '未连接',
  };

  List<_DetailMenuAction> _menuActions() {
    final copy = widget.onCopyLink;
    final edit = widget.onEdit;
    final check = widget.onCheckUpdate;
    final versions = widget.onManageVersions;
    final pluginConnection = widget.onPluginConnection;
    final hasConnection = _entry.connection != null;
    final draft = _entry.draft;
    final record = _entry.record;
    return [
      if (_entry.editable && edit != null && _entry.hasNewerDraft)
        _DetailMenuAction('继续编辑草稿', 'edit', () => _perform(edit)),
      if (hasConnection && _entry.installed && _entry.connection!.enabled)
        _DetailMenuAction('连接设置', 'gear', () => _perform(widget.onManage)),
      if (widget.cloud.menuOverrides.value case final overrides?
          when _entry.installed && _entry.connection?.enabled == true)
        _DetailMenuAction(
          !toolMenuVisible(_entry.menuKey, overrides) ? '在工具弹窗显示' : '从工具弹窗隐藏',
          !toolMenuVisible(_entry.menuKey, overrides) ? 'show' : 'hide',
          () async {
            await widget.onSetVisible(
              _entry,
              !toolMenuVisible(_entry.menuKey, overrides),
            );
            if (mounted) setState(() {});
          },
        ),
      if (_entry.record?.isServerInstallation == true && check != null)
        _DetailMenuAction('检查更新', 'refresh', () => _perform(check)),
      if (_entry.supportsVersionManagement(widget.retainedVersions()) &&
          versions != null)
        _DetailMenuAction('版本管理', 'history', () => _perform(versions)),
      if (_entry.installed && pluginConnection != null)
        for (final component in _detailMaps(
          _entry.record?.compatibility['components'],
        ))
          if (component['type'] == 'mcp' && component['url'] is String)
            _DetailMenuAction(
              '连接设置 · ${component['name'] ?? 'MCP'}',
              'gear',
              () => _perform((_) => pluginConnection(component)),
            ),
      if (copy != null && !_entry.awaitingSync)
        _DetailMenuAction.copyLink(() => copy(_entry)),
      if (record != null && _entry.personal && !_entry.awaitingSync)
        _DetailMenuAction(
          '发布到市场',
          'publish',
          () => _marketDialog<void>(
            context,
            (_) => _PublishDialog(cloud: widget.cloud, entry: _entry),
          ),
        ),
      if (draft != null &&
          (_entry.awaitingSync ||
              record == null ||
              !_matchesSavedVersion(draft, record))) ...[
        _DetailMenuAction(
          '复制草稿链接',
          'link',
          () => widget.onCopyDraftLink(draft),
        ),
        _DetailMenuAction(
          '删除草稿',
          'trash-danger',
          () => _perform((_) => widget.onDeleteDraft(draft)),
          destructive: true,
        ),
      ],
      if ((_entry.installed || hasConnection) &&
          !_entry.builtIn &&
          !(_entry.draft != null && _entry.awaitingSync))
        _DetailMenuAction(
          _entry.removalLabel,
          'trash-danger',
          () => _perform(widget.onRemove),
          destructive: true,
        ),
    ];
  }

  Future<Map<String, dynamic>>? _readDocuments() {
    final record = _entry.record;
    final version = record?.currentVersion;
    final read = widget.readDocuments;
    if (record == null ||
        read == null ||
        widget.readOnly ||
        _entry.awaitingSync) {
      return null;
    }
    if (record.kind == CapabilityKind.skill &&
        _detailText(version?.content).isNotEmpty) {
      return null;
    }
    if (record.kind == CapabilityKind.plugin &&
        (version?.files.keys.any((name) => name.endsWith('/SKILL.md')) ??
            false)) {
      return null;
    }
    final documents = read(record.id, versionId: version?.id);
    // A refresh can finish before the next frame attaches the FutureBuilder.
    documents.ignore();
    return documents;
  }

  Future<List<Map<String, dynamic>>>? _readMcpTools() {
    final read = widget.readMcpTools;
    if (read == null || widget.readOnly || !_entry.connectionReady) return null;
    final tools = read(_entry.connection!.id);
    tools.ignore();
    return tools;
  }

  Iterable<Map<String, dynamic>> _tools(
    List<Map<String, dynamic>> components,
  ) sync* {
    if (_entry.kind == ExtensionKind.mcp) {
      if (_entry.connectionReady) yield* _entry.connection!.tools;
      return;
    }
    final record = _entry.record;
    final direct = record == null
        ? _detailMaps(_entry.publication?['tools'])
        : components.where((part) => part['type'] == 'tool');
    yield* direct;
    final curated =
        record?.source['curated_capability_id'] ??
        _entry.publication?['curated_capability_id'];
    final release =
        record?.source['capability_release'] ??
        _entry.publication?['capability_release'];
    final requiredTools = release is Map ? release['required_tools'] : null;
    if (curated is String && requiredTools is List) {
      final seen = direct.map((tool) => tool['name']).toSet();
      for (final name in requiredTools.whereType<String>()) {
        if (seen.add(name)) {
          yield {'name': name, 'description': _declaredToolPurposes[name]};
        }
      }
    }
    if (record == null ||
        _entry.kind != ExtensionKind.plugin ||
        widget.readOnly) {
      return;
    }
    final dependencies = _detailMaps(record.compatibility['components']);
    final urls = {
      for (final dependency in dependencies)
        if (dependency['type'] == 'mcp' && dependency['url'] is String)
          dependency['url'],
    };
    if (urls.isEmpty) return;
    for (final connection
        in widget.availableConnections?.call() ??
            const <McpConnectionRecord>[]) {
      if (!connection.enabled ||
          !connection.isReady ||
          !urls.contains(connection.url)) {
        continue;
      }
      for (final tool in connection.tools) {
        yield {
          ...tool,
          'provider': connection.name,
          'connection_id': connection.id,
        };
      }
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<Map<String, dynamic>>(
    future: _documents,
    builder: (context, snapshot) => FutureBuilder<List<Map<String, dynamic>>>(
      future: _discoveredTools,
      builder: (context, tools) => _detail(
        docs: snapshot.connectionState == ConnectionState.done
            ? snapshot.data
            : null,
        reading:
            _documents != null &&
            snapshot.connectionState != ConnectionState.done,
        failed:
            snapshot.connectionState == ConnectionState.done &&
            snapshot.hasError,
        mcpTools:
            _entry.connectionReady &&
                tools.connectionState == ConnectionState.done
            ? tools.data
            : null,
      ),
    ),
  );

  Widget _detail({
    Map<String, dynamic>? docs,
    required bool reading,
    required bool failed,
    List<Map<String, dynamic>>? mcpTools,
  }) {
    final readOnly = widget.readOnly;
    final version = _entry.record?.currentVersion;
    final components = version?.components ?? const <Map<String, dynamic>>[];
    final isPlugin = _entry.kind == ExtensionKind.plugin;
    final isMcp = _entry.kind == ExtensionKind.mcp;
    final toolCount = mcpTools?.length ?? _entry.connection?.toolCount;
    final githubToolPreview =
        isMcp &&
        !_entry.connectionReady &&
        (_entry.catalog?.id ?? _entry.connection?.catalogId) ==
            'github-repositories-readonly';
    return _UnifiedDetailPage(
      entry: _entry,
      editableCloud: readOnly || !_entry.installed || _entry.awaitingSync
          ? null
          : widget.cloud,
      onSaved: (entry) => setState(() => _entry = entry),
      packageRequirements:
          !readOnly && _entry.record?.packageRequirements.isNotEmpty == true
          ? _PackageRequirements(
              key: ValueKey((
                _entry.record!.id,
                _entry.record!.currentVersionId,
                _entry.record!.localOwnerEmail,
              )),
              record: _entry.record!,
              cloud: widget.cloud,
            )
          : null,
      uiPermissions:
          !readOnly &&
              isPlugin &&
              _entry.record?.enabled == true &&
              _entry.record?.syncState == CapabilitySyncState.synced
          ? _MarketUiPermissions(
              cloud: widget.cloud,
              record: _entry.record!,
              onChanged: () => _perform((_) async {}),
            )
          : null,
      actionLabel: readOnly ? null : _actionLabel,
      onAction: readOnly ? null : _use,
      onExample:
          readOnly ||
              _busy ||
              _entry.awaitingSync ||
              _entry.connection?.enabled == false ||
              _entry.record?.enabled == false
          ? null
          : _use,
      menuActions: readOnly ? const [] : _menuActions(),
      status: readOnly
          ? null
          : _entry.awaitingSync
          ? widget.syncIssue(_entry)?.message ?? '尚未同步'
          : isMcp
          ? _status
          : null,
      connected: _entry.connectionReady,
      working: _busy && ModalRoute.isCurrentOf(context) == true,
      skills: isPlugin
          ? _detailPluginSkills(
              context,
              _entry,
              files: version?.files ?? const {},
              components: components,
              projectedSkills: docs?['skills'],
            )
          : const [],
      readingDocuments: reading,
      retryDocuments: failed
          ? () => setState(() => _documents = _readDocuments())
          : null,
      tools: [
        if (githubToolPreview)
          for (final (name, description) in _githubReadOnlyTools)
            _DetailRow.tool(context, {
              'name': name,
              'description': description,
            }, provider: _entry.name)
        else
          for (final tool in mcpTools ?? _tools(components))
            if (_detailText(tool['name']).isNotEmpty) _toolRow(tool),
      ],
      toolPreview: githubToolPreview,
      discoveredTools: mcpTools,
      toolNotice: isMcp && !readOnly
          ? (switch ((_entry.connectionReady, toolCount)) {
              (false, _) => '连接后可查看服务提供的工具',
              (true, final count?) when count > 0 =>
                '已发现 $count 个工具。测试连接可读取工具清单',
              (true, _) => '服务未提供工具',
            })
          : null,
      source: _entry.kind != ExtensionKind.skill
          ? null
          : (_detailText(version?.content).isNotEmpty
                ? version!.content
                : docs?['skill_content'] as String? ??
                      (_entry.record == null
                          ? (_entry.publication?['skill_content'] as String?)
                          : null)),
    );
  }

  _DetailRow _toolRow(Map<String, dynamic> tool) {
    final read = widget.readMcpTools;
    final id = _entry.connection?.id ?? tool['connection_id'] as String?;
    return _DetailRow.tool(
      context,
      tool,
      provider: _marketField(tool['provider']) ?? _entry.name,
      read: read == null || id == null || widget.readOnly
          ? null
          : () async => (await read(
              id,
              toolName: _detailText(tool['name']),
            )).firstOrNull,
    );
  }
}

// Display preview mirrors the verified repo read-only catalog configured in
// McpConnectionService. The connected account's discovery remains authoritative.
const _githubReadOnlyTools = [
  ('search_repositories', '搜索仓库'),
  ('get_file_contents', '读取文件'),
  ('list_branches', '列出分支'),
  ('list_commits', '列出提交'),
  ('search_code', '搜索代码'),
];

const _declaredToolPurposes = {
  'append_learning_notes': '新建学习笔记或向指定笔记续写',
  'manage_notes': '查找和管理学习空间笔记',
  'write_task_text_file': '写入本次任务的文本文件',
  'read_skill_resource': '读取技能包内的资源',
  'execute_skill_script': '执行技能包已授权的脚本',
  'set_task_deliverables': '登记本次任务的交付文件',
  'generate_image': '生成图片',
};

Iterable<Map<String, dynamic>> _detailMaps(Object? value) sync* {
  if (value is! List) return;
  for (final item in value) {
    if (item is Map<String, dynamic>) yield item;
  }
}

String _detailText(Object? input) => input is String ? input.trim() : '';

List<_DetailRow> _detailPluginSkills(
  BuildContext context,
  _MarketEntry plugin, {
  Map<String, String> files = const {},
  List<Map<String, dynamic>> components = const [],
  Object? projectedSkills,
}) {
  final installed = <Map<String, dynamic>>[];
  for (final file in files.entries) {
    if (!file.key.endsWith('/SKILL.md')) continue;
    try {
      final source = utf8.decode(base64Decode(file.value));
      final yaml = _skillHeader.firstMatch(source)?.group(1);
      Map? header;
      if (yaml != null) {
        try {
          final parsed = loadYaml(yaml);
          if (parsed is Map) header = parsed;
        } on YamlException {
          // The document reader can still show invalid front matter verbatim.
        }
      }
      final name = header is Map ? _detailText(header['name']) : '';
      final root = file.key.substring(0, file.key.length - '/SKILL.md'.length);
      final component = components
          .where((value) => value['root'] == root)
          .firstOrNull;
      final key = name.isNotEmpty ? name : root.split('/').last;
      installed.add({
        'id': key,
        'root': root,
        'name': component?['display_name'] ?? key,
        'description': header?['description'],
        'skill_content': source,
      });
    } on FormatException {
      continue;
    }
  }
  final skills = installed.isEmpty
      ? _detailMaps(
          projectedSkills ??
              (plugin.record == null ? (plugin.publication?['skills']) : null),
        )
      : installed;
  return [
    for (final skill in skills)
      if (_detailText(skill['name']).isNotEmpty ||
          _detailText(skill['id']).isNotEmpty)
        _nestedSkillRow(context, skill, plugin),
  ];
}

_DetailRow _nestedSkillRow(
  BuildContext context,
  Map<String, dynamic> data,
  _MarketEntry plugin,
) {
  final key = _detailText(data['id']).isEmpty
      ? _detailText(data['name'])
      : _detailText(data['id']);
  final name = _detailText(data['name']);
  final curatedId =
      plugin.record?.source['curated_capability_id'] ??
      plugin.publication?['curated_capability_id'];
  final knownSkill =
      marketComponentCatalogId(curatedId, _detailText(data['root'])) ??
      marketComponentCatalogId(curatedId, key) ??
      marketComponentCatalogId(curatedId, name);
  final asset = marketCatalogIconPath(knownSkill);
  final presentation = {'asset_path': ?asset};
  final title = switch (knownSkill) {
    'conversation-notes-skill' => '对话笔记',
    noteVisualizationSkillId => noteVisualizationDisplayName,
    _ => name.isEmpty ? key : name,
  };
  final source = data['skill_content'];
  return _DetailRow(
    name: title,
    description: knownSkill == noteVisualizationSkillId
        ? noteVisualizationSummary
        : _detailText(data['description']),
    icon: 'skill',
    presentation: presentation,
    onTap: () =>
        _openSkillSource(context, source: source is String ? source : null),
  );
}

final _skillHeader = RegExp(
  r'^\uFEFF?---[ \t]*\r?\n([\s\S]*?)\r?\n---[ \t]*(?:\r?\n|$)',
);

Object? _skillExamples(String? source) {
  if (source == null) return null;
  final header = _skillHeader.firstMatch(source)?.group(1);
  if (header == null) return null;
  try {
    final value = loadYaml(header);
    if (value is! Map) return null;
    final metadata = value['metadata'];
    return value['examples'] ?? (metadata is Map ? metadata['examples'] : null);
  } on YamlException {
    return null;
  }
}

class _DetailMenuAction {
  const _DetailMenuAction(
    this.label,
    this.icon,
    this.run, {
    this.destructive = false,
  });
  const _DetailMenuAction.copyLink(FutureOr<void> Function() run)
    : this('复制链接', 'link', run);
  final String label, icon;
  final FutureOr<void> Function() run;
  final bool destructive;
}

class _DetailMenu extends StatefulWidget {
  const _DetailMenu({required this.actions, this.busy = false});
  final List<_DetailMenuAction> actions;
  final bool busy;

  @override
  State<_DetailMenu> createState() => _DetailMenuState();
}

class _DetailMenuState extends State<_DetailMenu> {
  bool _running = false;

  Future<void> _select(_DetailMenuAction action) async {
    if (_running) return;
    setState(() => _running = true);
    try {
      await action.run();
    } catch (_) {
      if (mounted) AppToast.show(context, '${action.label}失败，请重试');
    } finally {
      if (mounted) setState(() => _running = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final phone = !isLearningTablet(context);
    final iconSize = phone ? 17.0 : 20.0;
    // Allow wider cards for longer actions and large accessibility text.
    final width = phone
        ? widget.actions
              .fold<double>(
                128,
                (width, action) => math.max(
                  width,
                  54 +
                      MediaQuery.textScalerOf(
                            context,
                          ).scale(LearningPhone.label) *
                          action.label.characters.length,
                ),
              )
              .clamp(
                128.0,
                MediaQuery.sizeOf(context).width.clamp(148.0, 300.0) - 20,
              )
              .toDouble()
        : 176.0;
    return PopupMenuButton<_DetailMenuAction>(
      position: PopupMenuPosition.under,
      tooltip: '更多操作',
      enabled: !widget.busy && !_running,
      color: Colors.white,
      surfaceTintColor: Colors.transparent,
      constraints: BoxConstraints.tightFor(width: width),
      menuPadding: phone ? EdgeInsets.zero : null,
      elevation: phone ? 2 : null,
      style: PiPressTheme.buttonStyle(),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(phone ? 12 : 18),
      ),
      icon: phone
          ? const LearningGlyph(Mark.more)
          : marketIcon('dots', size: 22),
      onSelected: _select,
      itemBuilder: (_) => [
        for (final (index, action) in widget.actions.indexed) ...[
          if (index > 0 && action.destructive)
            PopupMenuDivider(height: phone ? 1 : 9, color: marketLine),
          PopupMenuItem<_DetailMenuAction>(
            value: action,
            padding: phone ? const EdgeInsets.symmetric(horizontal: 14) : null,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Row(
                children: [
                  SizedBox.square(
                    dimension: iconSize,
                    child: switch (action.icon) {
                      'refresh' => Icon(Icons.refresh_rounded, size: iconSize),
                      'history' => Icon(Icons.history_rounded, size: iconSize),
                      'show' => Icon(Icons.visibility_outlined, size: iconSize),
                      'hide' => Icon(
                        Icons.visibility_off_outlined,
                        size: iconSize,
                      ),
                      'publish' => Icon(
                        Icons.ios_share_rounded,
                        size: iconSize,
                        color: _blue,
                      ),
                      _ => marketIcon(action.icon, size: iconSize),
                    },
                  ),
                  SizedBox(width: phone ? 9 : 12),
                  Flexible(
                    child: Text(
                      action.label,
                      style: TextStyle(
                        fontSize: phone ? LearningPhone.label : null,
                        color: action.destructive
                            ? const Color(0xFFB3261E)
                            : action.icon == 'publish'
                            ? _blue
                            : marketInk,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _DetailRow {
  const _DetailRow({
    required this.name,
    required this.icon,
    this.description = '',
    this.presentation = const {},
    this.onTap,
    this.monospace = false,
    this.disabled = false,
  });

  factory _DetailRow.tool(
    BuildContext context,
    Map<String, dynamic> tool, {
    String? provider,
    Future<Map<String, dynamic>?> Function()? read,
  }) => _DetailRow(
    name: _detailText(tool['name']),
    description: _detailText(tool['description']),
    icon: 'tool',
    monospace: true,
    onTap: () =>
        showExtensionToolDetails(context, tool, provider: provider, read: read),
  );

  final String name, description, icon;
  final Map<String, dynamic> presentation;
  final VoidCallback? onTap;
  final bool monospace, disabled;
}

const _detailGroupColor = Color(0xFFF1F2F4);

class _DetailSection extends StatelessWidget {
  const _DetailSection(this.label, this.child);
  final String label;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final phone = !isLearningTablet(context);
    return Padding(
      padding: EdgeInsets.only(bottom: phone ? 14 : 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            header: true,
            child: Text(
              label,
              style: TextStyle(
                fontSize: phone ? LearningPhone.body : 19,
                height: 1.3,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          SizedBox(height: phone ? 7 : 10),
          child,
        ],
      ),
    );
  }
}

class _DetailIntroduction extends StatefulWidget {
  const _DetailIntroduction(this.text);
  final String text;

  @override
  State<_DetailIntroduction> createState() => _DetailIntroductionState();
}

class _DetailIntroductionState extends State<_DetailIntroduction> {
  static const _previewLines = 3;

  bool _expanded = false;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final phone = !isLearningTablet(context);
      final style = phone
          ? const TextStyle(fontSize: 12.5, height: 1.5, color: marketInk)
          : const TextStyle(fontSize: 15, height: 1.35, color: marketInk);
      final painter = TextPainter(
        text: TextSpan(
          text: widget.text,
          style: DefaultTextStyle.of(context).style.merge(style),
        ),
        maxLines: _previewLines,
        ellipsis: '…',
        textScaler: MediaQuery.textScalerOf(context),
        textDirection: Directionality.of(context),
        locale: Localizations.maybeLocaleOf(context),
      )..layout(maxWidth: constraints.maxWidth);
      final canExpand = painter.didExceedMaxLines;
      painter.dispose();
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (_expanded || !canExpand)
            SelectableText(widget.text, style: style)
          else
            Text(
              widget.text,
              maxLines: _previewLines,
              overflow: TextOverflow.ellipsis,
              style: style,
            ),
          if (canExpand)
            Semantics(
              expanded: _expanded,
              child: TextButton.icon(
                style:
                    TextButton.styleFrom(
                      foregroundColor: marketMuted,
                      padding: const EdgeInsetsDirectional.only(end: 8),
                      minimumSize: Size(0, phone ? 30 : 44),
                      tapTargetSize: phone
                          ? MaterialTapTargetSize.shrinkWrap
                          : null,
                      splashFactory: NoSplash.splashFactory,
                    ).copyWith(
                      overlayColor: WidgetStateProperty.resolveWith(
                        (states) =>
                            states.contains(WidgetState.focused) &&
                                !states.contains(WidgetState.pressed)
                            ? marketSoft
                            : Colors.transparent,
                      ),
                    ),
                onPressed: () => setState(() => _expanded = !_expanded),
                iconAlignment: IconAlignment.end,
                icon: marketIcon(
                  _expanded ? 'caret-up' : 'caret-down',
                  size: 15,
                ),
                label: Text(
                  _expanded ? '收起介绍' : '显示更多',
                  style: phone
                      ? const TextStyle(fontSize: LearningPhone.caption)
                      : null,
                ),
              ),
            ),
        ],
      );
    },
  );
}

class _DetailList extends StatefulWidget {
  const _DetailList(this.rows);
  final List<_DetailRow> rows;

  @override
  State<_DetailList> createState() => _DetailListState();
}

class _DetailListState extends State<_DetailList> {
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  double get _icon => isLearningTablet(context) ? 38 : 28;
  double get _name => isLearningTablet(context) ? 15 : LearningPhone.label;
  double get _caption => isLearningTablet(context) ? 13 : 11.5;

  Widget _row(_DetailRow row) => InkWell(
    onTap: row.onTap,
    borderRadius: BorderRadius.circular(12),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
      child: Row(
        children: [
          SkillPresentationIcon(
            row.presentation,
            size: _icon,
            defaultAsset: row.icon,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                marketToolName(
                  row.name,
                  TextStyle(
                    fontWeight: FontWeight.w600,
                    fontSize: _name,
                    height: 1.3,
                    fontFamily: row.monospace ? 'monospace' : null,
                  ),
                  disabled: row.disabled,
                ),
                if (row.description.isNotEmpty)
                  Text(
                    row.description,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: _caption,
                      height: 1.3,
                      color: marketMuted,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final rows = widget.rows;
    final scaler = MediaQuery.textScalerOf(context);
    final rowHeight =
        (isLearningTablet(context) ? 12.0 : 11.0) +
        math.max(_icon, (scaler.scale(_name) + scaler.scale(_caption)) * 1.3);
    return Material(
      color: _detailGroupColor,
      clipBehavior: Clip.antiAlias,
      borderRadius: BorderRadius.circular(18),
      child: Padding(
        padding: const EdgeInsets.all(6),
        child: rows.length > 5
            ? SizedBox(
                height: 5 * rowHeight,
                child: Scrollbar(
                  controller: _scroll,
                  thumbVisibility: true,
                  child: ListView.builder(
                    primary: false,
                    controller: _scroll,
                    itemExtent: rowHeight,
                    itemCount: rows.length,
                    itemBuilder: (_, i) => _row(rows[i]),
                  ),
                ),
              )
            : Column(children: [for (final row in rows) _row(row)]),
      ),
    );
  }
}

Future<void> showExtensionToolDetails(
  BuildContext context,
  Map<String, dynamic> tool, {
  String? provider,
  Future<Map<String, dynamic>?> Function()? read,
}) {
  final details = read?.call();
  final theme = marketTheme(context);
  return Navigator.of(context).push<void>(
    MaterialPageRoute(
      builder: (_) => FutureBuilder<Map<String, dynamic>?>(
        future: details,
        builder: (_, snapshot) {
          final full = snapshot.data ?? tool;
          final schema = full['inputSchema'] ?? full['input_schema'];
          final properties = schema is Map ? schema['properties'] : null;
          final requiredFields = schema is Map && schema['required'] is List
              ? (schema['required'] as List).whereType<String>().toSet()
              : const <String>{};
          final description = _detailText(full['description']);
          return Theme(
            data: theme,
            child: Scaffold(
              appBar: _detailAppBar('工具详情'),
              body: SafeArea(
                top: false,
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 760),
                    child: ListView(
                      padding: const EdgeInsets.fromLTRB(20, 20, 20, 30),
                      children: [
                        Row(
                          children: [
                            const SkillPresentationIcon(
                              {},
                              size: 56,
                              defaultAsset: 'tool',
                            ),
                            const SizedBox(width: 14),
                            Expanded(
                              child: SelectableText(
                                _detailText(tool['name']),
                                style: const TextStyle(
                                  fontSize: 22,
                                  fontFamily: 'monospace',
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ],
                        ),
                        if (description.isNotEmpty) ...[
                          const SizedBox(height: 20),
                          _DetailSection('用途', SelectableText(description)),
                        ],
                        if (provider != null && provider.trim().isNotEmpty)
                          _DetailSection('所属能力', Text(provider)),
                        if (details != null &&
                            snapshot.connectionState != ConnectionState.done)
                          const _DetailSection(
                            '输入参数',
                            _SkillSourcePlaceholder(),
                          ),
                        if (snapshot.hasError)
                          const Text(
                            '暂时无法读取输入参数',
                            style: TextStyle(color: marketMuted),
                          ),
                        if (properties is Map && properties.isNotEmpty)
                          _DetailSection(
                            '输入参数',
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                for (final entry in properties.entries)
                                  if (entry.value is Map)
                                    Padding(
                                      padding: const EdgeInsets.only(
                                        bottom: 12,
                                      ),
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          SelectableText(
                                            [
                                              entry.key.toString(),
                                              if (entry.value['type']
                                                  case final String type)
                                                type,
                                              if (requiredFields.contains(
                                                entry.key,
                                              ))
                                                '必填',
                                            ].join(' · '),
                                            style: const TextStyle(
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                          if (_detailText(
                                            entry.value['description'],
                                          ).isNotEmpty)
                                            SelectableText(
                                              _detailText(
                                                entry.value['description'],
                                              ),
                                            ),
                                        ],
                                      ),
                                    ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    ),
  );
}

PreferredSizeWidget _detailAppBar(
  String label, {
  Widget? topAction,
  bool phone = false,
}) => AppBar(
  title: Text(
    label,
    style: TextStyle(fontSize: phone ? 16 : 20, fontWeight: FontWeight.w700),
  ),
  leading: phone
      ? const LearningBack()
      : Builder(
          builder: (context) =>
              marketIconButton('back', '返回', () => Navigator.maybePop(context)),
        ),
  centerTitle: true,
  toolbarHeight: 54,
  backgroundColor: Colors.white,
  surfaceTintColor: Colors.transparent,
  scrolledUnderElevation: 0,
  actions: [?topAction],
);

class _PackageRequirements extends StatefulWidget {
  const _PackageRequirements({
    super.key,
    required this.record,
    required this.cloud,
  });
  final CapabilityRecord record;
  final CapabilityCloudSync cloud;

  @override
  State<_PackageRequirements> createState() => _PackageRequirementsState();
}

class _PackageRequirementsState extends State<_PackageRequirements> {
  late final _session = widget.cloud.emailSessionRevision.value;
  late Future<List<Map<String, dynamic>>> _rows = _read();

  Future<List<Map<String, dynamic>>> _read() =>
      widget.cloud.readPackageRequirements(widget.record);

  @override
  void initState() {
    super.initState();
    widget.cloud.uiExtensionsRevision.addListener(_refresh);
  }

  @override
  void dispose() {
    widget.cloud.uiExtensionsRevision.removeListener(_refresh);
    super.dispose();
  }

  void _refresh() {
    final rows = _session == widget.cloud.emailSessionRevision.value
        ? _read()
        : Future.value(<Map<String, dynamic>>[]);
    rows.ignore();
    setState(() {
      _rows = rows;
    });
  }

  @override
  Widget build(BuildContext context) =>
      FutureBuilder<List<Map<String, dynamic>>>(
        future: _rows,
        builder: (context, snapshot) {
          if (_session != widget.cloud.emailSessionRevision.value) {
            return const SizedBox.shrink();
          }
          final fresh = snapshot.connectionState == ConnectionState.done
              ? snapshot.data
              : null;
          final rows = fresh ?? widget.record.packageRequirements;
          if (rows.isEmpty) return const SizedBox.shrink();
          return _DetailSection(
            '所需能力包',
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final row in rows)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SelectableText('${row['id']} · ${row['version']}'),
                        if (row['source'] == 'installation' &&
                            row['installation_id'] is String)
                          SelectableText('安装 ID · ${row['installation_id']}')
                        else if (row['source'] != 'official' &&
                            row['source'] is String)
                          SelectableText('发布 ID · ${row['source']}'),
                        if (row['sha256'] is String)
                          SelectableText('SHA-256 · ${row['sha256']}'),
                        Text(
                          fresh == null
                              ? (snapshot.hasError ? '暂未核实' : '正在核对')
                              : switch (row['status']) {
                                  'ready' => '已满足',
                                  'install' => '请先安装指定来源和版本的能力包',
                                  'enable' => '请在「我的」中启用此包',
                                  'switch_version' => '请在此包的「版本管理」中切换至指定版本',
                                  'prerequisites' => '请打开此包详情，处理它所需的能力包',
                                  _ => '当前来源不可用，请联系发布者',
                                },
                        ),
                      ],
                    ),
                  ),
                if (snapshot.hasError)
                  TextButton(onPressed: _refresh, child: const Text('重新核对')),
              ],
            ),
          );
        },
      );
}

class _UnifiedDetailPage extends StatefulWidget {
  const _UnifiedDetailPage({
    required this.entry,
    this.disabled = false,
    this.uiPermissions,
    this.editableCloud,
    this.onSaved,
    this.packageRequirements,
    this.actionLabel,
    this.onAction,
    this.onExample,
    this.skills = const [],
    this.tools = const [],
    this.toolPreview = false,
    this.discoveredTools,
    this.toolNotice,
    this.source,
    this.sourceAsset,
    this.projectLabel,
    this.version,
    this.menuActions = const [],
    this.pageTitle,
    this.topAction,
    this.working = false,
    this.status,
    this.connected = false,
    this.onDeveloper,
    this.readingDocuments = false,
    this.retryDocuments,
  });

  final _MarketEntry entry;
  final bool disabled;
  final Widget? packageRequirements;
  final CapabilityCloudSync? editableCloud;
  final ValueChanged<_MarketEntry>? onSaved;
  final String? actionLabel,
      status,
      source,
      sourceAsset,
      projectLabel,
      version,
      pageTitle,
      toolNotice;
  final VoidCallback? onAction;
  final VoidCallback? onDeveloper, retryDocuments;
  final void Function(String)? onExample;
  final List<_DetailRow> skills, tools;
  final List<Map<String, dynamic>>? discoveredTools;
  final List<_DetailMenuAction> menuActions;
  final Widget? topAction;
  final Widget? uiPermissions;
  final bool working, connected, readingDocuments, toolPreview;

  @override
  State<_UnifiedDetailPage> createState() => _UnifiedDetailPageState();
}

mixin _ExampleVisibility<T extends StatefulWidget> on State<T> {
  final _scroll = ScrollController();
  final _viewport = GlobalKey();
  final _examplesKey = GlobalKey();
  bool _examplesVisible = false;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_checkExamples);
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _checkExamples() {
    if (!mounted) return;
    final area = _viewport.currentContext?.findRenderObject();
    final examples = _examplesKey.currentContext?.findRenderObject();
    final visible =
        area is RenderBox &&
        examples is RenderBox &&
        area.hasSize &&
        examples.hasSize &&
        (area.localToGlobal(Offset.zero) & area.size).overlaps(
          examples.localToGlobal(Offset.zero) & examples.size,
        );
    if (visible != _examplesVisible) setState(() => _examplesVisible = visible);
  }
}

class _UnifiedDetailPageState extends State<_UnifiedDetailPage>
    with _ExampleVisibility<_UnifiedDetailPage> {
  Map<String, dynamic> _appearance = const {};
  _MarketEntry get _entry => widget.entry.styled(_appearance);

  Future<void> _loadAppearance() async {
    final cloud = widget.editableCloud;
    if (cloud == null || widget.entry.editable) return;
    final session = cloud.emailSessionRevision.value;
    final owner = await cloud.capabilityOwnerEmail;
    final data = await CapabilityStore.instance.marketAppearance(owner);
    if (mounted && session == cloud.emailSessionRevision.value) {
      setState(() => _appearance = data[widget.entry.appearanceId] ?? const {});
    }
  }

  Future<void> _editAppearance() async {
    final cloud = widget.editableCloud;
    if (cloud == null) return;
    final original = widget.entry;
    final edited = await Navigator.push<_MarketEntry>(
      context,
      MaterialPageRoute(
        builder: (_) => _EditMarketDetail(
          original: original,
          entry: _entry,
          cloud: cloud,
          examples: _exampleSlots,
          originalExamples: _examplesFor(original),
          version: widget.version,
          projectLabel: widget.projectLabel,
        ),
      ),
    );
    if (!mounted || edited == null) return;
    if (original.editable) {
      widget.onSaved?.call(edited);
    } else {
      setState(() => _appearance = edited.appearance);
    }
  }

  List<_DetailMenuAction> get _menu => [
    if (widget.editableCloud != null)
      _DetailMenuAction('编辑', 'edit', _editAppearance),
    ...widget.menuActions,
  ];
  bool get _mcp => _entry.kind == ExtensionKind.mcp;

  @override
  void initState() {
    super.initState();
    unawaited(_loadAppearance());
  }

  String get _title =>
      widget.pageTitle ??
      switch (_entry.kind) {
        ExtensionKind.plugin => '插件详情',
        ExtensionKind.mcp => 'MCP 详情',
        ExtensionKind.skill => '技能详情',
      };

  List<String> get _exampleSlots {
    final upstream = _examplesFor(widget.entry);
    final local = _appearance['example_overrides'] as Map?;
    if (local == null) return upstream;
    return [
      for (var i = 0; i < 3; i++)
        (local['$i'] as String?) ?? upstream.elementAtOrNull(i) ?? '',
    ];
  }

  List<String> get _examples =>
      _exampleSlots.where((example) => example.isNotEmpty).toList();

  List<String> _examplesFor(_MarketEntry entry) {
    if (entry.connectionReady) {
      final tools = widget.discoveredTools ?? entry.connection!.tools;
      if (tools.isEmpty) return const [];
      return _connectionExamples(entry.connection!, tools);
    }
    final authored = entry.presentation['examples'];
    if (authored is List) return _marketExamples(authored);
    if (entry.examples.isNotEmpty) return entry.examples;
    if (entry.kind == ExtensionKind.plugin &&
        (entry.record?.source['curated_capability_id'] ??
                entry.publication?['curated_capability_id']) ==
            'conversation-notes') {
      return _builtinById['conversation-notes']!.examples;
    }
    return _marketExamples(_skillExamples(widget.source));
  }

  Widget _identity(bool phone) {
    final description = _entry.description;
    return Row(
      children: [
        SkillPresentationIcon(
          _entry.presentation,
          size: phone ? 38 : 54,
          defaultAsset: _entry.kind.name,
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 3,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    _entry.name,
                    style: TextStyle(
                      fontSize: phone ? 16 : 22,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  if (widget.disabled) marketDisabledLabel,
                  if (widget.status case final status?)
                    DecoratedBox(
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: marketLine),
                      ),
                      child: Padding(
                        padding: EdgeInsets.symmetric(
                          horizontal: phone ? 6 : 8,
                          vertical: phone ? 2 : 4,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            DecoratedBox(
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: widget.connected
                                    ? const Color(0xFF20AB60)
                                    : marketMuted,
                              ),
                              child: const SizedBox.square(dimension: 7),
                            ),
                            const SizedBox(width: 5),
                            Text(
                              status,
                              style: TextStyle(
                                fontSize: phone ? 11 : 12,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
              if (description.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 3),
                  child: Text(
                    description,
                    style: TextStyle(
                      fontSize: phone ? 11.5 : 14,
                      color: marketMuted,
                      height: 1.4,
                    ),
                  ),
                ),
            ],
          ),
        ),
        if (_menu.isNotEmpty) _DetailMenu(actions: _menu, busy: widget.working),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    WidgetsBinding.instance.addPostFrameCallback((_) => _checkExamples());
    final phone = !isLearningTablet(context);
    final prompts = widget.disabled ? const <String>[] : _examples;
    final introduction = widget.disabled
        ? '该工具已由管理员停用，重新启用后即可使用。'
        : _entry.detailIntroduction;
    return Theme(
      data: PiPressTheme.data(marketTheme(context)),
      child: Scaffold(
        backgroundColor: Colors.white,
        appBar: _detailAppBar(
          _title,
          topAction: widget.topAction,
          phone: phone,
        ),
        body: SafeArea(
          top: false,
          bottom: widget.actionLabel == null,
          child: LayoutBuilder(
            builder: (context, bounds) {
              final side = bounds.maxWidth >= 600 ? 24.0 : 18.0;
              return SingleChildScrollView(
                key: _viewport,
                controller: _scroll,
                padding: EdgeInsets.fromLTRB(side, phone ? 6 : 13, side, 8),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 760),
                    child: SizedBox(
                      width: double.infinity,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _identity(phone),
                          SizedBox(height: phone ? 14 : 22),
                          ?widget.uiPermissions,
                          ?widget.packageRequirements,
                          if (prompts.isNotEmpty)
                            _DetailSection(
                              _exampleLabel(_entry),
                              _DetailExamples(
                                key: _examplesKey,
                                prompts: prompts,
                                onTap: widget.onExample,
                                visible: _examplesVisible,
                              ),
                            ),
                          if (introduction != null)
                            _DetailSection(
                              '详细介绍',
                              _DetailIntroduction(introduction),
                            ),
                          if (widget.skills.isNotEmpty)
                            _DetailSection('包含的技能', _DetailList(widget.skills)),
                          if (widget.readingDocuments &&
                              _entry.kind == ExtensionKind.plugin)
                            const _DetailSection(
                              '包含的技能',
                              _SkillSourcePlaceholder(),
                            ),
                          if (widget.tools.isNotEmpty)
                            _DetailSection(
                              widget.toolPreview
                                  ? '支持的工具'
                                  : _mcp
                                  ? '包含的工具'
                                  : '使用的工具',
                              widget.toolPreview
                                  ? Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.stretch,
                                      children: [
                                        Text(
                                          '连接后以实际授权的工具为准',
                                          style: TextStyle(
                                            color: marketMuted,
                                            fontSize: phone
                                                ? LearningPhone.caption
                                                : null,
                                          ),
                                        ),
                                        const SizedBox(height: 8),
                                        _DetailList(widget.tools),
                                      ],
                                    )
                                  : _DetailList(widget.tools),
                            )
                          else if (widget.toolNotice case final notice?)
                            _DetailSection(
                              '包含的工具',
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 5,
                                ),
                                child: Text(
                                  notice,
                                  style: const TextStyle(color: marketMuted),
                                ),
                              ),
                            ),
                          if ((widget.source?.trim().isNotEmpty ?? false) ||
                              widget.sourceAsset != null) ...[
                            _SkillSourcePreview(
                              source: widget.source,
                              asset: widget.sourceAsset,
                            ),
                            const SizedBox(height: 20),
                          ],
                          if (widget.readingDocuments &&
                              _entry.kind == ExtensionKind.skill)
                            const _DetailSection(
                              'SKILL.md',
                              _SkillSourcePlaceholder(),
                            ),
                          if (widget.retryDocuments case final retry?)
                            Align(
                              alignment: Alignment.centerLeft,
                              child: TextButton(
                                onPressed: retry,
                                child: const Text('原文暂时无法读取，重试'),
                              ),
                            ),
                          _DetailInformation(
                            entry: _entry,
                            originalName: widget.entry.name,
                            version: widget.version,
                            projectLabel: widget.projectLabel,
                            onDeveloper: widget.onDeveloper,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
        bottomNavigationBar: widget.actionLabel == null
            ? null
            : SafeArea(
                top: false,
                minimum: phone
                    ? const EdgeInsets.fromLTRB(18, 4, 18, 9)
                    : const EdgeInsets.fromLTRB(18, 5, 18, 14),
                child: Center(
                  heightFactor: 1,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 760),
                    child: SizedBox(
                      width: double.infinity,
                      child: FilledButton(
                        onPressed: widget.working ? null : widget.onAction,
                        style: PiPressTheme.buttonStyle(
                          FilledButton.styleFrom(
                            minimumSize: Size(48, phone ? 36 : 48),
                            padding: phone
                                ? const EdgeInsets.symmetric(
                                    horizontal: 16,
                                    vertical: 6,
                                  )
                                : null,
                            backgroundColor: Colors.black,
                            foregroundColor: Colors.white,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(
                                phone ? 10 : 13,
                              ),
                            ),
                            textStyle: TextStyle(
                              fontSize: phone ? LearningPhone.label : 17,
                              fontWeight: phone
                                  ? FontWeight.w600
                                  : FontWeight.w700,
                              fontFamily: 'NotoSansCJKSC',
                            ),
                          ),
                        ),
                        child: widget.working
                            ? Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const SizedBox.square(
                                    dimension: 15,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Text(
                                    widget.actionLabel == '安装' ? '安装中' : '处理中',
                                  ),
                                ],
                              )
                            : Text(widget.actionLabel!),
                      ),
                    ),
                  ),
                ),
              ),
      ),
    );
  }
}

class _DetailInformation extends StatelessWidget {
  const _DetailInformation({
    required this.entry,
    this.onDeveloper,
    this.developerEditor,
    this.version,
    this.projectLabel,
    this.originalName,
  });
  final _MarketEntry entry;
  final String? version, projectLabel, originalName;
  final VoidCallback? onDeveloper;
  final Widget? developerEditor;

  @override
  Widget build(BuildContext context) {
    final information = entry.presentation;
    final source = _detailText(information['display_source']);
    final developer = _detailText(information['display_developer']);
    final version = _detailText(information['display_version']);
    final website = _detailText(information['project_url']);
    final uri = Uri.tryParse(website.isNotEmpty ? website : entry.url ?? '');
    final label = _detailText(information['project_label']);
    final link =
        uri != null &&
            (uri.scheme == 'https' || uri.scheme == 'http') &&
            uri.host.isNotEmpty &&
            uri.userInfo.isEmpty
        ? uri
        : null;
    return _DetailSection(
      '信息',
      DefaultTextStyle.merge(
        style: TextStyle(fontSize: isLearningTablet(context) ? null : 12.5),
        child: Column(
          children: [
            if (entry.kind == ExtensionKind.mcp)
              _infoRow('类型', const Text('MCP 连接器')),
            if (originalName case final name? when name != entry.name)
              _infoRow('原名称', Text(name)),
            _infoRow(
              '开发者',
              developerEditor ??
                  InkWell(
                    onTap: onDeveloper,
                    child: Text(
                      developer.isEmpty ? entry.developer : developer,
                    ),
                  ),
            ),
            _infoRow(
              '版本',
              Text(version.isEmpty ? this.version ?? entry.version : version),
            ),
            if (source.isNotEmpty) _infoRow('导入来源', Text(source)),
            if (link != null)
              _infoRow(
                '链接',
                Align(
                  alignment: Alignment.centerLeft,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(4),
                    onTap: () => _openWebsite(context, link),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 3),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            Icons.language,
                            size: 18,
                            color: Color(0xFF005AC8),
                          ),
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              label.isNotEmpty
                                  ? label
                                  : projectLabel ??
                                        entry.projectLabel ??
                                        (link.host == 'github.com' &&
                                                link.pathSegments.length >= 2
                                            ? link.pathSegments[1]
                                            : link.host),
                              style: const TextStyle(color: Color(0xFF005AC8)),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _infoRow(String label, Widget value) => Padding(
    padding: const EdgeInsets.only(bottom: 7),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: EdgeInsets.only(top: value == developerEditor ? 10 : 0),
          child: Text(label, style: const TextStyle(color: marketMuted)),
        ),
        const SizedBox(width: 12),
        Flexible(child: value),
      ],
    ),
  );

  Future<void> _openWebsite(BuildContext context, Uri uri) async {
    try {
      if (await launchUrl(uri, mode: LaunchMode.externalApplication)) return;
    } catch (_) {}
    if (context.mounted) AppToast.show(context, '无法打开网站');
  }
}

String _exampleLabel(_MarketEntry entry) =>
    const {
      'notes',
      'drawing-board',
      'isbn-scanner',
      'markitdown',
      OfflineSpeechPlugin.id,
    }.contains(entry.artworkCatalogId)
    ? '操作示例'
    : '使用示例';

class _DetailExamples extends StatefulWidget {
  const _DetailExamples({
    super.key,
    required this.prompts,
    required this.onTap,
    required this.visible,
  }) : editors = null;

  const _DetailExamples.edit({
    super.key,
    required this.editors,
    required this.visible,
  }) : prompts = const [],
       onTap = null;

  final List<Widget>? editors;
  final List<String> prompts;
  final void Function(String)? onTap;
  final bool visible;

  @override
  State<_DetailExamples> createState() => _DetailExamplesState();
}

class _DetailExamplesState extends State<_DetailExamples>
    with WidgetsBindingObserver {
  static const _clouds = Image(
    key: ValueKey('capability-example-cloud-motion'),
    image: AssetImage('assets/images/market_example_clouds.webp'),
    fit: BoxFit.cover,
    excludeFromSemantics: true,
  );
  late bool _foreground;

  @override
  void initState() {
    super.initState();
    final binding = WidgetsBinding.instance;
    _foreground =
        binding.lifecycleState == null ||
        binding.lifecycleState == AppLifecycleState.resumed;
    binding.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final foreground = state == AppLifecycleState.resumed;
    if (foreground != _foreground) setState(() => _foreground = foreground);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Editing keeps the multiline form. Only the example text pans.
    final phone = widget.editors == null && !isLearningTablet(context);
    return ClipRRect(
      borderRadius: BorderRadius.circular(18),
      child: Stack(
        children: [
          Positioned.fill(
            child: ColoredBox(
              color: const Color(0xFFE0F1F9),
              child: RepaintBoundary(
                child: TickerMode(
                  enabled:
                      widget.visible &&
                      _foreground &&
                      !MediaQuery.disableAnimationsOf(context),
                  child: _clouds,
                ),
              ),
            ),
          ),
          Center(
            child: FractionallySizedBox(
              widthFactor: phone ? .95 : 818 / 1016,
              child: Padding(
                padding: EdgeInsets.symmetric(vertical: phone ? 7 : 16),
                child: Column(
                  children: [
                    for (
                      var i = 0;
                      i < (widget.editors?.length ?? widget.prompts.length);
                      i++
                    )
                      Material(
                        type: MaterialType.transparency,
                        child: InkWell(
                          customBorder: const StadiumBorder(),
                          onTap: widget.onTap == null
                              ? null
                              : () => widget.onTap!(widget.prompts[i]),
                          child: Padding(
                            padding: EdgeInsets.symmetric(
                              vertical: phone ? 6 : 5,
                            ),
                            child: Ink(
                              decoration: const ShapeDecoration(
                                color: Color(0x9EFFFFFF),
                                shape: StadiumBorder(
                                  side: BorderSide(color: Color(0xCFFFFFFF)),
                                ),
                              ),
                              child: ConstrainedBox(
                                constraints: BoxConstraints(
                                  minHeight: phone ? 28 : 38,
                                ),
                                child: Padding(
                                  padding: EdgeInsets.symmetric(
                                    horizontal: phone ? 10 : 15,
                                    vertical: phone ? 5 : 6,
                                  ),
                                  child:
                                      widget.editors?[i] ??
                                      Row(
                                        children: [
                                          Expanded(
                                            child: HorizontalFadeText(
                                              key: ValueKey(widget.prompts[i]),
                                              text: widget.prompts[i],
                                              style: TextStyle(
                                                fontSize: phone
                                                    ? LearningPhone.caption
                                                    : 15,
                                                fontWeight: FontWeight.w400,
                                                height: 1.35,
                                                color: Color(0xFF1E2C35),
                                              ),
                                            ),
                                          ),
                                          SizedBox(width: phone ? 6 : 10),
                                          marketIcon(
                                            'arrow-right',
                                            size: phone ? 14 : 18,
                                            color: const Color(0xFF253641),
                                          ),
                                        ],
                                      ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
