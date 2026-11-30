import 'dart:async';

import 'package:app_links/app_links.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:yaml/yaml.dart';

import '../config/book_flow_theme.dart';
import '../features/capabilities/data/capability_cloud_sync.dart';
import '../features/capabilities/data/capability_models.dart';
import '../features/capabilities/data/capability_store.dart';
import '../features/capabilities/presentation/market_ui.dart';
import '../features/capabilities/presentation/market_search.dart';
import '../features/capabilities/presentation/market_skill_editor.dart';
import '../features/capabilities/presentation/skill_presentation.dart';
import '../services/reading_companion_preferences.dart';
import '../widgets/app_toast.dart';
import '../widgets/online_book_search_setting.dart';
import '../widgets/xiaoqi_switch_tile.dart';

part 'extension_market_details.dart';
part 'extension_market_forms.dart';

enum ExtensionKind { skill, plugin, mcp }

Future<ExtensionCreationResult?> showExtensionCreation(
  BuildContext context, {
  CapabilityDraft? draft,
  CapabilityRecord? record,
  CapabilityKind kind = CapabilityKind.skill,
  CapabilityCloudSync? cloud,
}) async {
  if (record != null) {
    try {
      final owner = await (cloud ?? CapabilityCloudSync.instance).signedInEmail;
      final saved = (await CapabilityStore.instance.authoringDrafts(owner))
          .where(
            (d) =>
                d.kind == record.kind &&
                (d.targetCapabilityId == record.id || d.id == record.id),
          )
          .firstOrNull;
      draft = CapabilityDraft.fromRecord(record, savedDraft: saved);
    } catch (error) {
      if (context.mounted) {
        AppToast.show(
          context,
          error is FormatException ? error.message : '编辑数据读取失败：$error',
        );
      }
      return null;
    }
  }
  if (!context.mounted) return null;
  final type = draft?.kind ?? record?.kind ?? kind;
  return showDialog<ExtensionCreationResult>(
    context: context,
    barrierDismissible: false,
    barrierColor: marketBarrier,
    builder: (_) => _ExtensionCreationDialog(
      draft: draft,
      record: record,
      kind: type,
      cloud: cloud,
    ),
  );
}

class _ExtensionCreationDialog extends StatefulWidget {
  const _ExtensionCreationDialog({
    this.draft,
    this.record,
    required this.kind,
    this.cloud,
  });
  final CapabilityDraft? draft;
  final CapabilityRecord? record;
  final CapabilityKind kind;
  final CapabilityCloudSync? cloud;
  @override
  State<_ExtensionCreationDialog> createState() =>
      _ExtensionCreationDialogState();
}

class _ExtensionCreationDialogState extends State<_ExtensionCreationDialog> {
  final _importController = MarketImportController();
  final _importEditor = MarketSkillEditorController();
  final _mcpEditor = MarketSkillEditorController();
  late bool _mcp = widget.draft?.creationMode == 'mcp';
  late bool _importConfigured =
      !_mcp && (widget.draft != null || widget.record != null);
  late bool _mcpConfigured = _mcp;
  bool _canAdvance() => !(_importConfigured && _mcpConfigured);
  @override
  Widget build(BuildContext context) => IndexedStack(
    index: _mcp ? 1 : 0,
    children: [
      MarketSkillEditor(
        key: const ValueKey('import-editor'),
        controller: _importEditor,
        otherEditor: _mcpEditor,
        active: !_mcp,
        cloud: widget.cloud,
        canAdvance: _canAdvance,
        onConfigurationChanged: (value) => _importConfigured = value,
        draft: widget.draft?.creationMode == 'mcp' ? null : widget.draft,
        record: widget.draft?.creationMode == 'mcp' ? null : widget.record,
        kind: widget.kind,
        importKind: widget.kind,
        onSelectSource: (mcp) => setState(() => _mcp = mcp),
        importController: _importController,
        contentBuilder: (ctx, onDraft, onBusy) => _PackageImportDialog(
          skill: widget.kind == CapabilityKind.skill,
          upload: true,
          forEditor: true,
          onDraft: onDraft,
          onBusy: onBusy,
          controller: _importController,
          cloud: widget.cloud,
          initialDraft: widget.draft?.creationMode == 'mcp'
              ? null
              : widget.draft,
        ),
      ),
      MarketSkillEditor(
        key: const ValueKey('mcp-editor'),
        controller: _mcpEditor,
        otherEditor: _importEditor,
        active: _mcp,
        cloud: widget.cloud,
        canAdvance: _canAdvance,
        onConfigurationChanged: (value) => _mcpConfigured = value,
        mcpOnly: true,
        record: widget.draft?.creationMode == 'mcp' ? widget.record : null,
        draft: widget.draft?.creationMode == 'mcp' ? widget.draft : null,
        kind: CapabilityKind.plugin,
        importKind: widget.kind,
        onSelectSource: (mcp) => setState(() => _mcp = mcp),
      ),
    ],
  );
}

Future<CapabilityDraft?> showSkillContentImport(
  BuildContext context, {
  CapabilityKind kind = CapabilityKind.skill,
}) async {
  var mcp = false;
  final result = await showDialog<Object?>(
    context: context,
    requestFocus: false,
    barrierDismissible: false,
    barrierColor: marketBarrier,
    builder: (dialogContext) => Theme(
      data: marketTheme(context),
      child: StatefulBuilder(
        builder: (_, update) => AnimatedSwitcher(
          duration: MediaQuery.disableAnimationsOf(dialogContext)
              ? Duration.zero
              : const Duration(milliseconds: 220),
          switchInCurve: Curves.easeOutCubic,
          switchOutCurve: Curves.easeInCubic,
          transitionBuilder: (child, animation) => FadeTransition(
            opacity: animation,
            child: ScaleTransition(
              scale: Tween<double>(begin: 0.985, end: 1).animate(animation),
              child: child,
            ),
          ),
          layoutBuilder: (current, previous) => Stack(
            fit: StackFit.expand,
            alignment: Alignment.center,
            children: [
              for (final child in previous)
                IgnorePointer(child: ExcludeSemantics(child: child)),
              if (current != null) current,
            ],
          ),
          child: mcp
              ? const _McpConnectionDialog(
                  key: ValueKey('mcp'),
                  forEditor: true,
                )
              : _PackageImportDialog(
                  key: const ValueKey('package'),
                  skill: kind == CapabilityKind.skill,
                  upload: true,
                  forEditor: true,
                  onMcp: () {
                    FocusManager.instance.primaryFocus?.unfocus();
                    update(() => mcp = true);
                  },
                ),
        ),
      ),
    ),
  );
  return result is CapabilityDraft ? result : null;
}

Future<McpConnectionRecord?> showAgentMcpConnectionSettings(
  BuildContext context, {
  required CapabilityCloudSync cloud,
  required String name,
  required String url,
  required bool Function() stillActive,
  McpConnectionRecord? connection,
}) => showDialog<McpConnectionRecord>(
  context: context,
  requestFocus: false,
  barrierDismissible: false,
  barrierColor: marketBarrier,
  builder: (_) => Theme(
    data: marketTheme(context),
    child: _McpConnectionDialog(
      cloud: cloud,
      connection: connection,
      initialName: name,
      initialUrl: url,
      stillActive: stillActive,
      forAgentSetup: true,
    ),
  ),
);

class ExtensionChatRequest {
  const ExtensionChatRequest(this.selection, {this.prompt = ''});
  final Map<String, Object?> selection;
  final String prompt;
}

class _MarketEntry {
  const _MarketEntry({
    required this.id,
    required this.name,
    required this.description,
    required this.kind,
    this.author = '',
    this.url,
    this.record,
    this.catalog,
    this.connection,
    this.examples = const [],
    this.category = '效率工具',
    this.aliases = const [],
    this.keywords = const [],
    this.capabilities = const [],
    this.publication,
    this.builtIn = false,
  });
  final String id, name, description, author, category;
  final ExtensionKind kind;
  final String? url;
  final CapabilityRecord? record;
  final McpCatalogEntry? catalog;
  final McpConnectionRecord? connection;
  final List<String> examples;
  final List<String> aliases, keywords, capabilities;
  final Map<String, dynamic>? publication;
  final bool builtIn;
  String get defaultIcon => switch (kind) {
    ExtensionKind.skill => 'file-text',
    ExtensionKind.plugin => 'extension',
    ExtensionKind.mcp => 'mcp',
  };
  Map<String, dynamic> get presentation => kind == ExtensionKind.mcp
      ? connection?.icon ?? const {'icon_asset': 'mcp', 'icon_data': ''}
      : publication?['presentation'] is Map
      ? Map<String, dynamic>.from(publication!['presentation'] as Map)
      : record?.presentation ?? const {};
  MarketSearchDocument get searchDocument => MarketSearchDocument(
    name: name,
    description: description,
    author: author,
    aliases: aliases,
    keywords: keywords,
    capabilities: capabilities,
  );
  bool get installed => record != null || connection != null;
  bool get usesBearerToken =>
      (connection?.authMode ?? catalog?.authMode) == 'bearer';
  bool get connectionReady =>
      connection?.isReady == true &&
      (!usesBearerToken ||
          (connection!.hasBearerToken && (connection!.toolCount ?? 0) > 0));
  // Capability records currently come from manual import/creation. Market
  // installations are catalog-backed MCP connections, not package imports.
  static bool isPersonalRecord(CapabilityRecord record) =>
      record.origin != 'market';
  static bool isPersonalConnection(McpConnectionRecord connection) =>
      connection.catalogId == null;

  bool get personal =>
      (record != null && isPersonalRecord(record!)) ||
      (connection != null && isPersonalConnection(connection!));
  bool get editable => publication == null && record?.origin == 'local';
  String get developer => author.isEmpty ? '未提供' : author;
  String get version =>
      record?.currentVersion?.number.toString() ??
      connection?.version ??
      catalog?.version ??
      '未提供';
  String get asset {
    if (kind == ExtensionKind.mcp)
      return 'assets/icons/capabilities/mcp_connector.svg';
    final identity = name.toLowerCase();
    for (final brand in const [
      'github',
      'notion',
      'supabase',
      'figma',
      'slack',
      'canva',
      'linear',
      'airtable',
      'vercel',
      'dropbox',
      'todoist',
      'shopify',
    ]) {
      if (identity.contains(brand)) return '$marketAssets$brand.svg';
    }
    if (identity.contains('google drive'))
      return '${marketAssets}googledrive.svg';
    return '${marketAssets}detail/${kind == ExtensionKind.skill ? 'file-text' : 'plugs'}.svg';
  }

  factory _MarketEntry.fromRecord(CapabilityRecord record) {
    final sourceUrl = record.source['source_url']?.toString();
    final uri = Uri.tryParse(sourceUrl ?? '');
    Map metadata = const {};
    try {
      final match = RegExp(
        r'^---\s*\r?\n([\s\S]*?)\r?\n---(?:\r?\n|$)',
      ).firstMatch(record.currentVersion?.content ?? '');
      if (match != null) {
        final parsed = loadYaml(match.group(1)!);
        if (parsed is Map) metadata = parsed;
      }
    } catch (_) {
      /* Keep malformed user documents readable without inventing metadata. */
    }
    final extra = metadata['metadata'];
    final rawAuthor =
        record.source['author']?.toString() ??
        metadata['author']?.toString() ??
        (extra is Map ? extra['author']?.toString() : null) ??
        (uri?.host == 'github.com' && uri!.pathSegments.isNotEmpty
            ? uri.pathSegments.first
            : record.origin == 'local'
            ? '你'
            : '');
    return _MarketEntry(
      id: record.id,
      name: record.displayName,
      description: record.description,
      kind: record.kind == CapabilityKind.skill
          ? ExtensionKind.skill
          : ExtensionKind.plugin,
      author:
          record.source['official'] == true ||
              rawAuthor == '小七官方' ||
              rawAuthor == '小七'
          ? marketOfficialDeveloper
          : rawAuthor,
      url: sourceUrl,
      record: record,
      aliases: marketSearchTerms([
        ...marketSearchTerms(record.source['aliases']),
        ...marketSearchTerms(metadata['aliases']),
        if (extra is Map) ...marketSearchTerms(extra['aliases']),
      ]),
      capabilities: [
        for (final component
            in record.currentVersion?.components ??
                const <Map<String, dynamic>>[])
          for (final field in [
            'name',
            'description',
            'type',
            'mcp_server_name',
          ])
            if (component[field]?.toString().trim().isNotEmpty == true)
              component[field].toString(),
      ],
      keywords: record.keywordsEdited
          ? const []
          : marketSearchTerms([
              ...marketSearchTerms(
                record.keywords ??
                    (metadata.containsKey('keywords')
                        ? metadata['keywords']
                        : extra is Map && extra.containsKey('keywords')
                        ? extra['keywords']
                        : record.source['keywords']),
              ),
              ...marketSearchTerms(metadata['tags']),
              if (extra is Map) ...marketSearchTerms(extra['tags']),
              ...marketSearchTerms(record.source['tags']),
            ]),
      examples:
          (metadata['examples'] is List
                  ? metadata['examples'] as List
                  : const [])
              .whereType<String>()
              .where((value) => value.trim().isNotEmpty)
              .toList(),
      category: record.kind == CapabilityKind.skill
          ? '技能'
          : record.origin == 'github'
          ? '公开导入'
          : '个人插件',
    );
  }
  factory _MarketEntry.fromPublication(
    Map<String, dynamic> publication,
    List<CapabilityRecord> records,
  ) {
    final presentation = publication['presentation'] as Map? ?? const {};
    final record = records
        .where(
          (r) =>
              !r.isDeleted &&
              (r.source['publication_id'] == publication['id'] ||
                  publication['is_owner'] == true &&
                      r.id == publication['capability_id']),
        )
        .firstOrNull;
    return _MarketEntry(
      id: publication['id'].toString(),
      name: presentation['title']?.toString() ?? publication['name'].toString(),
      description: publication['description']?.toString() ?? '',
      kind: publication['kind'] == 'plugin'
          ? ExtensionKind.plugin
          : ExtensionKind.skill,
      author: publication['author']?.toString() ?? '未提供',
      record: record,
      publication: publication,
      category: publication['kind'] == 'plugin' ? '插件' : '技能',
    );
  }

  factory _MarketEntry.fromMcp(
    McpCatalogEntry? catalog,
    McpConnectionRecord? connection, {
    bool publicListing = false,
  }) => _MarketEntry(
    id: connection?.id ?? catalog!.id,
    name: publicListing ? catalog!.name : connection?.name ?? catalog!.name,
    description:
        catalog?.description ?? Uri.tryParse(connection?.url ?? '')?.host ?? '',
    kind: ExtensionKind.mcp,
    catalog: catalog,
    connection: connection,
    author: catalog == null
        ? '你'
        : Uri.tryParse(catalog.repository ?? '')?.pathSegments.firstOrNull ??
              '',
    url: connection?.url ?? catalog?.repository,
    category: 'MCP 服务',
    keywords: catalog?.keywords ?? const [],
  );
}

class ExtensionMarketPage extends StatefulWidget {
  const ExtensionMarketPage({
    this.initialKind = ExtensionKind.plugin,
    this.cloud,
    super.key,
  });
  final ExtensionKind initialKind;
  final CapabilityCloudSync? cloud;
  @override
  State<ExtensionMarketPage> createState() => _ExtensionMarketPageState();
}

class _ExtensionMarketPageState extends State<ExtensionMarketPage> {
  final _search = TextEditingController();
  final _searchFocus = FocusNode(debugLabel: 'extension market search');
  final _companionPreferences = ReadingCompanionPreferences.instance;
  final _pendingCompanionEnabled = ValueNotifier<bool?>(null);
  late final _companionSettingChanges = Listenable.merge([
    _companionPreferences.enabled,
    _pendingCompanionEnabled,
  ]);
  late final _cloud = widget.cloud ?? CapabilityCloudSync.instance;
  List<CapabilityRecord> _records = [];
  List<McpConnectionRecord> _connections = [];
  List<McpCatalogEntry> _catalog = [];
  List<Map<String, dynamic>> _publishedSkills = [];
  List<CapabilityDraft> _authoringDrafts = [];
  bool _loadingSkills = true;
  String? _skillsError;
  bool _loadingCatalog = true;
  String? _catalogError;
  Timer? _searchDebounce;
  TextEditingValue _lastSearchValue = TextEditingValue.empty;
  String _searchQuery = '';
  final Set<String> _busyIds = {};
  late ExtensionKind _kind;
  int _tab = 0;
  bool _loading = true, _loadingMcp = true;
  Object? _recordsError, _mcpError;
  String? _listTitle;
  int _recordsRequest = 0,
      _mcpRequest = 0,
      _catalogRequest = 0,
      _skillsRequest = 0;
  bool _recordsLoaded = false,
      _mcpLoaded = false,
      _catalogLoaded = false,
      _skillsLoaded = false;
  StreamSubscription<Uri>? _links;
  StreamSubscription<void>? _draftChanges;
  @override
  void initState() {
    super.initState();
    _kind = widget.initialKind == ExtensionKind.skill
        ? ExtensionKind.skill
        : ExtensionKind.plugin;
    if (widget.initialKind == ExtensionKind.mcp) {
      _listTitle = '连接管理';
    }
    _search.addListener(_searchChanged);
    _draftChanges = CapabilityStore.instance.draftChanges.listen((_) {
      unawaited(_reloadDrafts());
    });
    _links = AppLinks().uriLinkStream.listen((uri) {
      if (uri.toString().contains('mcp') && uri.toString().contains('oauth')) {
        _cloud.invalidateMarketCache('connections');
        unawaited(_reloadMcp());
      }
    }, onError: (_) {});
    // Submit the market's loading frame before starting storage and sync work.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(_companionPreferences.load());
      unawaited(_reload());
      if (_kind == ExtensionKind.plugin) {
        if (_mcpRequest == 0) unawaited(_reloadMcp());
        unawaited(_reloadCatalog());
      }
      unawaited(_reloadSkills());
    });
  }

  void _searchChanged() {
    final value = _search.value;
    if (value.text == _lastSearchValue.text &&
        value.composing == _lastSearchValue.composing)
      return;
    _lastSearchValue = value;
    _searchDebounce?.cancel();
    final query = value.text.trim();
    setState(() {
      if (query.isEmpty) _searchQuery = '';
    });
    if (query.isEmpty ||
        value.composing.isValid && !value.composing.isCollapsed)
      return;
    if (query == _searchQuery) return;
    _searchDebounce = Timer(const Duration(milliseconds: 300), () {
      if (mounted) setState(() => _searchQuery = query);
    });
  }

  bool get _searchPending =>
      _search.text.trim().isNotEmpty &&
      (_search.text.trim() != _searchQuery ||
          _search.value.composing.isValid &&
              !_search.value.composing.isCollapsed);
  @override
  void dispose() {
    _draftChanges?.cancel();
    _links?.cancel();
    _searchDebounce?.cancel();
    _search.removeListener(_searchChanged);
    _search.dispose();
    _searchFocus.dispose();
    _pendingCompanionEnabled.dispose();
    super.dispose();
  }

  Future<void> _reloadDrafts() async {
    final owner = await _cloud.signedInEmail;
    final drafts = await CapabilityStore.instance.authoringDrafts(owner);
    final currentOwner = await _cloud.signedInEmail;
    if (mounted && owner == currentOwner) {
      setState(() => _authoringDrafts = drafts);
    }
  }

  Future<void> _reload({bool localOnly = false}) async {
    final request = ++_recordsRequest;
    if (mounted)
      setState(() {
        _loading = !_recordsLoaded && _records.isEmpty;
        _recordsError = null;
      });
    try {
      final store = CapabilityStore.instance;
      await store.retireLegacyDrafts(
        accountEmail: await _cloud.signedInEmail ?? '',
      );
      final local = await store.list();
      final drafts = await store.authoringDrafts(await _cloud.signedInEmail);
      if (!mounted || request != _recordsRequest) return;
      setState(() {
        _records = local;
        _authoringDrafts = drafts;
        if (local.isNotEmpty || localOnly) _loading = false;
      });
      if (localOnly) return;
      await _cloud.refreshCapabilityRecords();
      if (!mounted || request != _recordsRequest) return;
      final current = await CapabilityStore.instance.list();
      final currentDrafts = await store.authoringDrafts(
        await _cloud.signedInEmail,
      );
      if (mounted && request == _recordsRequest)
        setState(() {
          _records = current;
          _authoringDrafts = currentDrafts;
        });
    } catch (error) {
      if (mounted && request == _recordsRequest)
        setState(() => _recordsError = error);
    } finally {
      if (mounted && request == _recordsRequest)
        setState(() {
          _loading = false;
          _recordsLoaded = true;
        });
    }
  }

  Future<void> _reloadMcp() async {
    final request = ++_mcpRequest;
    if (mounted)
      setState(() {
        _loadingMcp = !_mcpLoaded && _connections.isEmpty;
        _mcpError = null;
      });
    try {
      final connections = await _cloud.listMcpConnections();
      if (mounted && request == _mcpRequest)
        setState(() {
          _connections = connections;
        });
    } catch (error) {
      if (mounted && request == _mcpRequest) setState(() => _mcpError = error);
    } finally {
      if (mounted && request == _mcpRequest)
        setState(() {
          _loadingMcp = false;
          _mcpLoaded = true;
        });
    }
  }

  Future<void> _reloadCatalog() async {
    final request = ++_catalogRequest;
    if (mounted)
      setState(() {
        _loadingCatalog = !_catalogLoaded && _catalog.isEmpty;
        _catalogError = null;
      });
    try {
      final catalog = await _cloud.listMcpCatalog();
      if (mounted && request == _catalogRequest)
        setState(() => _catalog = catalog);
    } catch (error) {
      if (mounted && request == _catalogRequest)
        setState(() => _catalogError = '公开目录暂未更新：$error');
    } finally {
      if (mounted && request == _catalogRequest)
        setState(() {
          _loadingCatalog = false;
          _catalogLoaded = true;
        });
    }
  }

  Iterable<CapabilityRecord> get _recordsForKind => _records.where(
    (record) =>
        !record.isDeleted &&
        (record.kind == CapabilityKind.skill) == (_kind == ExtensionKind.skill),
  );
  Iterable<McpConnectionRecord> get _connectionsForKind =>
      _kind == ExtensionKind.skill ? const [] : _connections;

  List<_MarketEntry> get _entries => [
    ..._recordsForKind.map(_MarketEntry.fromRecord),
    ..._connectionsForKind.map(
      (c) => _MarketEntry.fromMcp(
        _catalog.where((entry) => entry.id == c.catalogId).firstOrNull,
        c,
      ),
    ),
  ];
  int get _installedCount =>
      _recordsForKind.where((r) => !_MarketEntry.isPersonalRecord(r)).length +
      _connectionsForKind
          .where((c) => !_MarketEntry.isPersonalConnection(c))
          .length;
  List<_MarketEntry> get _installed =>
      _entries.where((entry) => !entry.personal).toList();
  List<_MarketEntry> get _personalEntries =>
      _entries.where((entry) => entry.personal).toList();
  List<_MarketEntry> get _publicEntries => _kind == ExtensionKind.skill
      ? _publishedSkills
            .where((p) => p['kind'] != 'plugin')
            .map((p) => _MarketEntry.fromPublication(p, _records))
            .toList()
      : [
          ..._publishedSkills
              .where((p) => p['kind'] == 'plugin')
              .map((p) => _MarketEntry.fromPublication(p, _records)),
          ..._catalog.map(
            (entry) => _MarketEntry.fromMcp(
              entry,
              _connections.where((c) => c.catalogId == entry.id).firstOrNull,
              publicListing: true,
            ),
          ),
        ];

  Future<void> _reloadSkills() async {
    final request = ++_skillsRequest;
    if (mounted)
      setState(() {
        _loadingSkills = !_skillsLoaded && _publishedSkills.isEmpty;
        _skillsError = null;
      });
    try {
      final items = await _cloud.skillMarket();
      if (mounted && request == _skillsRequest)
        setState(() => _publishedSkills = items);
    } catch (error) {
      if (mounted && request == _skillsRequest)
        setState(() => _skillsError = '公开作品暂未更新：$error');
    } finally {
      if (mounted && request == _skillsRequest)
        setState(() {
          _loadingSkills = false;
          _skillsLoaded = true;
        });
    }
  }

  List<_MarketEntry> _matching(Iterable<_MarketEntry> entries) {
    if (_searchPending) return const [];
    if (_searchQuery.isEmpty) return entries.toList();
    final matches = <(_MarketEntry, int)>[];
    for (final entry in entries) {
      final score = entry.searchDocument.score(_searchQuery);
      if (score != null) matches.add((entry, score));
    }
    matches.sort((a, b) {
      final byScore = b.$2.compareTo(a.$2);
      if (byScore != 0) return byScore;
      final byName = a.$1.name.compareTo(b.$1.name);
      return byName != 0 ? byName : a.$1.id.compareTo(b.$1.id);
    });
    return matches.map((match) => match.$1).toList();
  }

  void _showList(String title) => setState(() {
    FocusManager.instance.primaryFocus?.unfocus();
    _listTitle = title;
    _search.clear();
  });
  Future<void> _import({
    String? url,
    bool upload = false,
    CapabilityRecord? update,
  }) async {
    FocusManager.instance.primaryFocus?.unfocus();
    final result = await showDialog<Object?>(
      context: context,
      requestFocus: false,
      barrierDismissible: false,
      barrierColor: marketBarrier,
      builder: (_) => Theme(
        data: marketTheme(context),
        child: _PackageImportDialog(
          url: url,
          upload: upload,
          skill: _kind == ExtensionKind.skill,
          update: update,
        ),
      ),
    );
    if (!mounted) return;
    if (result is CapabilityDraft) await _edit(draft: result);
    if (result == 'mcp') await _mcpForm();
    if (mounted) await _reload(localOnly: true);
  }

  Future<void> _edit({CapabilityDraft? draft, CapabilityRecord? record}) async {
    if (record != null && record.origin != 'local') {
      AppToast.show(context, '只有本人创建的作品可以编辑');
      return;
    }
    final kind =
        draft?.kind ??
        record?.kind ??
        (_kind == ExtensionKind.skill
            ? CapabilityKind.skill
            : CapabilityKind.plugin);
    final result = await showExtensionCreation(
      context,
      cloud: _cloud,
      draft: draft,
      record: record,
      kind: kind,
    );
    if (mounted) await _reload(localOnly: true);
    if (mounted && result == ExtensionCreationResult.published) {
      await _reloadSkills();
    }
  }

  void _chat(_MarketEntry? entry, [String prompt = '']) {
    Map<String, Object?> selected;
    if (entry == null) {
      selected = {'type': 'action', 'id': 'create-skill', 'name': '创建技能'};
    } else if (entry.builtIn) {
      selected = {'type': 'builtin_skill', 'id': entry.id, 'name': entry.name};
    } else if (entry.kind == ExtensionKind.mcp) {
      final c = entry.connection;
      if (c == null || !entry.connectionReady) {
        AppToast.show(context, '请先完成授权并连接服务器');
        return;
      }
      selected = {
        'type': 'mcp',
        'id': c.id,
        'name': c.name,
        'url': c.url,
        'has_bearer_token': c.hasBearerToken,
        if (c.catalogId != null) 'catalog_id': c.catalogId,
        if (c.version != null) 'version': c.version,
      };
    } else {
      final r = entry.record;
      if (r == null || !r.enabled) {
        AppToast.show(context, '请先安装并启用此扩展');
        return;
      }
      if (r.syncState != CapabilitySyncState.synced) {
        AppToast.show(context, '技能尚未同步到服务器，请联网同步后重试');
        return;
      }
      selected = {
        'type': r.kind.name,
        'id': r.id,
        'name': r.name,
        'display_name': r.displayName,
        'version_id': r.currentVersionId,
      };
    }
    Navigator.pop(context, ExtensionChatRequest(selected, prompt: prompt));
  }

  Future<void> _mcpForm([McpConnectionRecord? connection]) async {
    FocusManager.instance.primaryFocus?.unfocus();
    if (connection != null &&
        connection.catalogId != null &&
        connection.authMode == 'bearer') {
      final revision = _cloud.emailSessionRevision.value;
      bool stillActive() =>
          mounted && _cloud.emailSessionRevision.value == revision;
      await showAgentMcpConnectionSettings(
        context,
        cloud: _cloud,
        name: connection.name,
        url: connection.url,
        connection: connection,
        stillActive: stillActive,
      );
      if (stillActive()) await _reloadMcp();
      return;
    }
    await showDialog<bool>(
      context: context,
      requestFocus: false,
      barrierDismissible: false,
      barrierColor: marketBarrier,
      builder: (_) => Theme(
        data: marketTheme(context),
        child: _McpConnectionDialog(connection: connection),
      ),
    );
    if (mounted) await _reloadMcp();
  }

  Future<bool> _confirm(String title, String body, String action) async =>
      await showDialog<bool>(
        context: context,
        barrierColor: marketBarrier,
        builder: (ctx) => MarketDialog(
          title: title,
          children: [Text(body, style: const TextStyle(height: 1.65))],
          actions: [
            marketDialogButton('取消', () => Navigator.pop(ctx, false)),
            marketDialogButton(
              action,
              () => Navigator.pop(ctx, true),
              primary: true,
            ),
          ],
        ),
      ) ==
      true;
  Future<void> _install(_MarketEntry entry) async {
    if (_busyIds.contains(entry.id)) return;
    setState(() => _busyIds.add(entry.id));
    try {
      await _installEntry(entry);
    } finally {
      if (mounted) setState(() => _busyIds.remove(entry.id));
    }
  }

  Future<void> _retryCapabilitySync(CapabilityRecord record) async {
    if (_busyIds.contains(record.id)) return;
    final session = _cloud.emailSessionRevision.value;
    setState(() => _busyIds.add(record.id));
    try {
      final owner = await _cloud.capabilityOwnerEmail;
      if (!mounted || session != _cloud.emailSessionRevision.value) return;
      if (owner == null || owner != record.localOwnerEmail) {
        AppToast.show(context, '请登录此扩展所属的账号后重试');
        return;
      }
      try {
        await _cloud.syncCapabilityRecord(record.id);
      } catch (_) {
        // A background upload may have already updated this record.
      }
      final current = await CapabilityStore.instance.find(record.id);
      if (!mounted || session != _cloud.emailSessionRevision.value) return;
      await _reload(localOnly: true);
      if (!mounted || session != _cloud.emailSessionRevision.value) return;
      final status = switch (current?.syncState) {
        CapabilitySyncState.synced
            when current?.isDeleted == false && current?.enabled == true =>
          '同步完成，可在对话中使用',
        CapabilitySyncState.synced when current?.isDeleted == false => '同步完成',
        CapabilitySyncState.conflict => '此扩展有同步冲突，本机版本已保留',
        _ => '同步未完成，本机版本已保留，请联网后重试',
      };
      AppToast.show(context, status);
    } catch (_) {
      if (mounted && session == _cloud.emailSessionRevision.value) {
        AppToast.show(context, '暂时无法同步，本机版本已保留，请重试');
      }
    } finally {
      if (mounted) setState(() => _busyIds.remove(record.id));
    }
  }

  Future<void> _installEntry(_MarketEntry entry) async {
    if (entry.publication != null) {
      try {
        await _cloud.installMarketSkill(
          entry.id,
          (entry.publication!['publication_revision'] as num).toInt(),
        );
        await _reload();
        if (mounted) AppToast.show(context, '技能已安装');
      } catch (error) {
        if (mounted) AppToast.show(context, '安装未完成：$error');
      }
      return;
    }
    if (entry.catalog == null) {
      await _import(url: entry.url);
      return;
    }
    if (entry.catalog!.status == McpInstallationState.unsupported) {
      AppToast.show(context, entry.catalog!.reason ?? '暂不支持此服务');
      return;
    }
    if (!await _confirm(
      '安装 ${entry.name}',
      '连接后，小七可在你的任务中调用其中的工具。需要访问外部数据时仍按任务确认。',
      '安装插件',
    ))
      return;
    try {
      await _cloud.installMcp(entry.catalog!.id);
      await _reloadMcp();
      if (mounted) AppToast.show(context, '已安装，请在详情查看连接状态');
    } catch (error) {
      if (mounted) AppToast.show(context, '安装失败：$error');
    }
  }

  Future<void> _remove(_MarketEntry entry) async {
    if (_busyIds.contains(entry.id)) return;
    if (!await _confirm(
      '移除 ${entry.name}？',
      '移除后，小七将不再使用这项扩展。你可以稍后重新添加。',
      '移除',
    ))
      return;
    try {
      if (mounted) setState(() => _busyIds.add(entry.id));
      if (entry.connection != null) {
        await _cloud.deleteMcpConnection(entry.connection!.id);
        if (mounted)
          setState(
            () => _connections = _connections
                .where((c) => c.id != entry.connection!.id)
                .toList(),
          );
        await _reloadMcp();
      } else if (entry.record!.isServerInstallation) {
        await _cloud.manageInstallation(entry.record!, uninstall: true);
      } else {
        await CapabilityStore.instance.markDeleted(entry.record!.id);
        if (mounted) await _reload(localOnly: true);
        if (await _cloud.hasEmailSession) await _cloud.syncCapabilityRecords();
      }
      if (mounted) {
        await _reload(localOnly: true);
        if (mounted) AppToast.show(context, '已移除');
      }
    } catch (error) {
      if (mounted) {
        await _reload(localOnly: true);
        if (mounted) AppToast.show(context, '移除未完成：$error');
      }
    } finally {
      if (mounted) setState(() => _busyIds.remove(entry.id));
    }
  }

  Future<void> _login(_MarketEntry entry) async {
    if (entry.usesBearerToken) {
      await _mcpForm(entry.connection);
      return;
    }
    try {
      final uri = await _cloud.startMcpLogin(entry.connection!.id);
      if (uri == null ||
          !await launchUrl(uri, mode: LaunchMode.externalApplication))
        throw StateError('无法打开授权页面');
      if (mounted) AppToast.show(context, '请在浏览器完成授权后返回小七');
    } catch (error) {
      if (mounted) AppToast.show(context, '授权失败：$error');
    }
  }

  Future<void> _reconnect(_MarketEntry entry) async {
    try {
      await _cloud.reconnectMcp(entry.connection!.id);
      await _reloadMcp();
    } catch (error) {
      if (mounted) AppToast.show(context, '连接失败：$error');
    }
  }

  Future<void> _open(_MarketEntry entry) async {
    _searchFocus.unfocus(disposition: UnfocusDisposition.scope);
    if (entry.publication != null) {
      try {
        final detail = await _cloud.skillMarketDetail(entry.id);
        if (!mounted) return;
        entry = _MarketEntry.fromPublication(detail, _records);
      } catch (error) {
        if (mounted) AppToast.show(context, '详情读取失败：$error');
        return;
      }
    }
    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (detailContext) => _MarketDetailPage(
          entry: entry,
          onInstall: _install,
          onRemove: _remove,
          onEdit: entry.editable
              ? (current) => _edit(record: current.record)
              : null,
          onManage: (current) => current.connection != null
              ? _mcpForm(current.connection)
              : _manage(current),
          onLogin: _login,
          onReconnect: _reconnect,
          refresh: () async {
            if (entry.kind == ExtensionKind.mcp)
              await _reloadMcp();
            else
              await _reload();
            if (!mounted) return null;
            if (entry.publication != null) {
              final detail = await _cloud.skillMarketDetail(entry.id);
              return _MarketEntry.fromPublication(detail, _records);
            }
            return [..._entries, ..._publicEntries]
                .where(
                  (e) =>
                      e.id == entry.id ||
                      entry.catalog != null &&
                          e.catalog?.id == entry.catalog!.id ||
                      entry.url != null &&
                          (e.url == entry.url ||
                              e.record?.source['requested_url'] == entry.url),
                )
                .firstOrNull;
          },
          onChat: (updated, prompt) {
            Navigator.pop(detailContext);
            _chat(updated, prompt);
          },
        ),
      ),
    );
  }

  Future<void> _manage(_MarketEntry entry) async {
    final record = entry.record!;
    final publicationId =
        record.publicationId ?? record.source['publication_id']?.toString();
    final isCurated =
        record.source['curated_capability_id'] is String ||
        _publishedSkills.any(
          (publication) =>
              publication['id'] == publicationId &&
              publication['curated_capability_id'] is String,
        );
    await showDialog<void>(
      context: context,
      barrierColor: marketBarrier,
      builder: (ctx) => MarketDialog(
        title: '管理 ${entry.name}',
        children: [
          Text(entry.description, style: const TextStyle(height: 1.65)),
          const SizedBox(height: 18),
          Text('版本 ${entry.version} · ${record.enabled ? '已启用' : '已停用'}'),
          for (final component
              in (record.compatibility['components'] as List? ?? [])
                  .whereType<Map>())
            if (component['type'] == 'mcp' && component['url'] is String)
              marketDialogButton('连接设置：${component['name']}', () {
                Navigator.pop(ctx);
                unawaited(_connectPluginDependency(component));
              }, icon: 'mcp'),
          if (record.isServerInstallation)
            marketDialogButton('检查更新', () {
              Navigator.pop(ctx);
              unawaited(
                isCurated
                    ? _checkOfficialPackageUpdate(entry)
                    : _import(
                        update: record,
                        upload: record.origin == 'upload',
                      ),
              );
            }, icon: 'link'),
          if (isCurated)
            marketDialogButton('管理版本', () {
              Navigator.pop(ctx);
              unawaited(_chooseOfficialPackageVersion(record));
            }, icon: 'history'),
        ],
        actions: [
          marketDialogButton(
            '卸载${entry.kind == ExtensionKind.skill ? '技能' : '插件'}',
            () {
              Navigator.pop(ctx);
              unawaited(_remove(entry));
            },
            icon: 'trash-danger',
          ),
          marketDialogButton(record.enabled ? '停用' : '启用', () async {
            try {
              await _cloud.manageInstallation(record, enabled: !record.enabled);
              if (ctx.mounted) Navigator.pop(ctx);
              await _reload();
            } catch (error) {
              if (ctx.mounted) AppToast.show(ctx, '修改失败：$error');
            }
          }),
          marketDialogButton('完成', () => Navigator.pop(ctx), primary: true),
        ],
      ),
    );
  }

  Future<void> _checkOfficialPackageUpdate(_MarketEntry entry) async {
    final record = entry.record!;
    if (_busyIds.contains(entry.id)) return;
    setState(() => _busyIds.add(entry.id));
    try {
      final publicationId =
          record.publicationId ?? record.source['publication_id']?.toString();
      if (publicationId == null || publicationId.isEmpty) {
        throw StateError('官方能力包缺少发布记录，未修改当前安装');
      }
      final publication = await _cloud.checkOfficialMarketUpdate(publicationId);
      final latestVersion = publication['current_version_id']?.toString() ?? '';
      if (latestVersion.isEmpty || latestVersion == record.currentVersionId) {
        if (mounted) AppToast.show(context, '当前已是官方最新版本');
        return;
      }
      final versions = (publication['versions'] as List? ?? const [])
          .whereType<Map>()
          .toList();
      final version = versions
          .where((item) => item['id'] == latestVersion)
          .firstOrNull;
      final label =
          version?['version_label']?.toString() ??
          '版本 ${version?['number'] ?? ''}';
      if (!mounted ||
          !await _confirm(
            '更新 ${entry.name}',
            '已找到官方 $label。安装后只影响新工作；正在进行的工作继续使用原版本，旧版本也会保留，可随时切回。',
            '安装更新',
          )) {
        return;
      }
      await _cloud.installMarketSkill(
        publicationId,
        (publication['publication_revision'] as num).toInt(),
      );
      await _reload();
      if (mounted) AppToast.show(context, '$label 已安装');
    } catch (error) {
      if (mounted) AppToast.show(context, '检查更新失败：$error');
    } finally {
      if (mounted) setState(() => _busyIds.remove(entry.id));
    }
  }

  Future<void> _chooseOfficialPackageVersion(CapabilityRecord record) async {
    final selected = await showDialog<String>(
      context: context,
      barrierColor: marketBarrier,
      builder: (ctx) => MarketDialog(
        title: '管理 ${record.displayName} 的版本',
        children: [
          const Text(
            '切换后只改变新工作默认使用的版本；正在进行的工作继续使用已绑定版本。',
            style: TextStyle(height: 1.6),
          ),
          const SizedBox(height: 12),
          for (final version in record.versions.reversed)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(version.versionLabel ?? '版本 ${version.number}'),
              subtitle: Text(
                version.id == record.currentVersionId ? '当前默认版本' : '已安装，可切换',
              ),
              trailing: TextButton(
                onPressed: version.id == record.currentVersionId
                    ? null
                    : () => Navigator.pop(ctx, version.id),
                child: Text(
                  version.id == record.currentVersionId ? '当前' : '切换',
                ),
              ),
            ),
        ],
        actions: [marketDialogButton('完成', () => Navigator.pop(ctx))],
      ),
    );
    if (selected == null || !mounted) return;
    final version = record.versions
        .where((item) => item.id == selected)
        .firstOrNull;
    final label = version?.versionLabel ?? '版本 ${version?.number ?? ''}';
    if (!await _confirm(
      '切换到 $label？',
      '只有新工作会默认使用该版本。历史记录、用户数据和正在进行的工作不会改动。',
      '切换版本',
    )) {
      return;
    }
    try {
      await _cloud.setInstalledCapabilityVersion(record, selected);
      await _reload();
      if (mounted) AppToast.show(context, '新工作将使用 $label');
    } catch (error) {
      if (mounted) AppToast.show(context, '切换版本失败：$error');
    }
  }

  Future<void> _connectPluginDependency(Map component) async {
    try {
      final url = component['url'].toString();
      final connections = await _cloud.listMcpConnections();
      if (!mounted) return;
      final existing = connections
          .where((c) => c.url == url && c.catalogId == null)
          .firstOrNull;
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        barrierColor: marketBarrier,
        builder: (_) => Theme(
          data: marketTheme(context),
          child: _McpConnectionDialog(
            connection: existing,
            initialUrl: url,
            initialName: component['name']?.toString(),
          ),
        ),
      );
      if (mounted) await _reloadMcp();
    } catch (error) {
      if (mounted) AppToast.show(context, '连接设置未完成：$error');
    }
  }

  PopupMenuItem<String> _menuItem(String value, String label, String icon) =>
      PopupMenuItem(
        value: value,
        height: 48,
        child: Row(
          children: [
            marketIcon(icon),
            const SizedBox(width: 12),
            Flexible(child: Text(label)),
          ],
        ),
      );
  Widget _addMenu() => Theme(
    data: marketTheme(context).copyWith(
      splashFactory: NoSplash.splashFactory,
      splashColor: Colors.transparent,
      highlightColor: Colors.transparent,
    ),
    child: _kind != ExtensionKind.skill
        ? TextButton(
            onPressed: () => unawaited(_edit()),
            style: TextButton.styleFrom(
              padding: EdgeInsets.zero,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            child: _addButtonFace(),
          )
        : PopupMenuButton<String>(
            position: PopupMenuPosition.under,
            offset: const Offset(0, 8),
            tooltip: '添加$_label',
            color: Colors.white,
            surfaceTintColor: Colors.transparent,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(20),
            ),
            onSelected: (action) {
              switch (action) {
                case 'chat':
                  _chat(null);
                case 'editor':
                  unawaited(_edit());
              }
            },
            itemBuilder: (_) => [
              _menuItem('chat', '通过聊天创建', 'chat'),
              _menuItem('editor', '使用编辑器创建', 'pencil'),
            ],
            child: _addButtonFace(),
          ),
  );
  Widget _addButtonFace() => ConstrainedBox(
    constraints: const BoxConstraints(minHeight: 48),
    child: Stack(
      alignment: Alignment.center,
      children: [
        Positioned.fill(
          child: SvgPicture.asset(
            'assets/icons/extensions/market_add_button.svg',
            fit: BoxFit.fill,
            excludeFromSemantics: true,
          ),
        ),
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: 17, vertical: 14),
          child: Text(
            '添加',
            style: TextStyle(color: Colors.white, fontSize: 15),
          ),
        ),
      ],
    ),
  );
  String get _label => _kind == ExtensionKind.skill ? '技能' : '插件';
  Widget _row(_MarketEntry entry) => ConstrainedBox(
    constraints: const BoxConstraints(minHeight: 81),
    child: Row(
      children: [
        Expanded(
          child: InkWell(
            onTap: () => _open(entry),
            borderRadius: BorderRadius.circular(10),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: Row(
                children: [
                  SkillPresentationIcon(
                    entry.presentation,
                    size: 40,
                    defaultAsset: entry.defaultIcon,
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          entry.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        const SizedBox(height: 5),
                        Text(
                          entry.usesBearerToken && entry.connection != null
                              ? '${entry.connectionReady ? '已连接' : '需要访问令牌'} · ${entry.description}'
                              : entry.description,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 14,
                            color: marketMuted,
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
        if (entry.record case final record?
            when entry.personal &&
                !record.isServerInstallation &&
                record.localOwnerEmail != null &&
                (record.syncState == CapabilitySyncState.pending ||
                    record.syncState == CapabilitySyncState.failed))
          TextButton(
            onPressed: _busyIds.contains(record.id)
                ? null
                : () => unawaited(_retryCapabilitySync(record)),
            child: Text(_busyIds.contains(record.id) ? '同步中…' : '重试同步'),
          ),
        if (!entry.builtIn && !entry.installed)
          marketIconButton(
            'plus-light',
            '添加 ${entry.name}',
            _busyIds.contains(entry.id) ? null : () => _install(entry),
          )
        else if (!entry.builtIn)
          PopupMenuButton<String>(
            position: PopupMenuPosition.under,
            offset: const Offset(0, 8),
            tooltip: '管理 ${entry.name}',
            icon: marketIcon('dots', size: 25),
            color: Colors.white,
            surfaceTintColor: Colors.transparent,
            onSelected: (action) {
              switch (action) {
                case 'detail':
                  unawaited(_open(entry));
                case 'edit':
                  unawaited(_edit(record: entry.record));
                case 'settings':
                  unawaited(_mcpForm(entry.connection));
                case 'remove':
                  unawaited(_remove(entry));
              }
            },
            itemBuilder: (_) => [
              _menuItem('detail', '查看详情', 'info'),
              if (entry.editable)
                _menuItem(
                  'edit',
                  entry.kind == ExtensionKind.plugin ? '编辑插件' : '编辑技能',
                  'edit',
                ),
              if (entry.connection != null)
                 _menuItem(
                   'settings',
                   entry.usesBearerToken && !entry.connectionReady
                       ? '设置访问令牌'
                       : '连接设置',
                   'gear',
                 ),
              _menuItem(
                'remove',
                entry.connection == null ? '移除' : '移除连接',
                'trash-danger',
              ),
            ],
          ),
      ],
    ),
  );
  Widget _list(List<_MarketEntry> entries) =>
      MarketList(children: entries.map(_row).toList());

  Widget _emptyTile() => SkillPresentationIcon(
    const {},
    size: 52,
    defaultAsset: _kind == ExtensionKind.plugin ? 'extension' : 'file-text',
  );

  Widget _noMatch() => marketEmpty(
    '没有找到相关内容',
    '试试更短的名称或用途关键词。',
    action: _searchQuery.isNotEmpty ? '清除搜索' : null,
    onAction: _clearSearch,
  );

  void _clearSearch() {
    _searchFocus.unfocus(disposition: UnfocusDisposition.scope);
    _search.clear();
  }

  List<_MarketEntry> get _mcpEntries =>
      _matching(_entries.where((e) => e.kind == ExtensionKind.mcp));

  bool get _showMyPlugins =>
      _kind == ExtensionKind.plugin && _tab == 2 && _listTitle == null;

  static const _builtInSkills = [
    _MarketEntry(
      id: 'create-skill',
      name: 'Create Skill',
      description: '把对话里的工作做法保存为可复用的私人技能。',
      kind: ExtensionKind.skill,
      author: '小栖',
      category: '内置技能',
      aliases: ['创建技能', '生成技能'],
      examples: ['把刚才整理讲义的方式做成技能。'],
      builtIn: true,
    ),
    _MarketEntry(
      id: 'find-skills',
      name: 'Find Skills',
      description: '查找能完成任务的技能、插件和 MCP。',
      kind: ExtensionKind.skill,
      author: '小栖',
      category: '内置技能',
      aliases: ['查找能力', '查找技能', '找技能', '搜索插件', '查找 MCP'],
      examples: ['找一个能读取 Zotero 资料库的能力。'],
      builtIn: true,
    ),
    _MarketEntry(
      id: 'skill-installer',
      name: 'Skill Installer',
      description: '安装技能和插件，管理本人安装的能力。',
      kind: ExtensionKind.skill,
      author: '小栖',
      category: '内置技能',
      aliases: ['安装与管理', '安装技能', '安装插件', '管理技能', '管理插件'],
      examples: ['查看我已安装的技能。'],
      builtIn: true,
    ),
  ];

  static const _companionSearchDocument = MarketSearchDocument(
    name: '沉浸伴读',
    description: '在阅读空间看原文、做注释和选段问答',
    author: '',
    keywords: ['内置插件', '读书', 'AI'],
  );

  String get _tabSubtitle => switch (_tab) {
    1 => '管理从市场安装的$_label',
    2 when _showMyPlugins => '管理内置插件和个人插件',
    2 => '你自己导入或创建的$_label',
    _ =>
      _kind == ExtensionKind.plugin ? '连接你的工具，让小七与你协同工作' : '用于扩展小七能力的说明与工作方法',
  };

  Widget _tabContent() {
    if (_searchPending) return marketSkeleton();
    return switch (_tab) {
      1 => _installedContent(),
      2 when _showMyPlugins => _myPluginsContent(),
      2 => _personalContent(),
      _ => _publicContent(),
    };
  }

  Widget _installedContent() {
    if (_loading || _kind == ExtensionKind.plugin && _loadingMcp) {
      return marketSkeleton();
    }
    final entries = _matching(_installed);
    if (entries.isEmpty) {
      if (_searchQuery.isNotEmpty) return _noMatch();
      return marketEmptyState(
        leading: _emptyTile(),
        title: '还没有安装$_label',
        message: '从市场安装的$_label会出现在这里。',
      );
    }
    return _list(entries);
  }

  Future<void> _setCompanionEnabled(bool enabled) async {
    if (_pendingCompanionEnabled.value != null) return;
    _searchFocus.unfocus();
    _pendingCompanionEnabled.value = enabled;
    try {
      await _companionPreferences.setEnabled(enabled);
    } catch (_) {
      if (mounted) AppToast.show(context, '伴读设置保存失败，请重试');
    } finally {
      if (mounted) _pendingCompanionEnabled.value = null;
    }
  }

  Widget _builtInCompanionSetting() => ListenableBuilder(
    listenable: _companionSettingChanges,
    builder: (context, _) => XiaoqiSwitchTile(
      title: _companionSearchDocument.name,
      subtitle: _companionSearchDocument.description,
      iconAsset: BookFlowTheme.companionIconAsset,
      value:
          _pendingCompanionEnabled.value ?? _companionPreferences.enabled.value,
      onChanged: _pendingCompanionEnabled.value == null
          ? _setCompanionEnabled
          : null,
    ),
  );

  Widget _groupHeading(String label) => Semantics(
    header: true,
    child: Padding(
      padding: const EdgeInsets.only(top: 14, bottom: 6),
      child: Text(
        label,
        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
      ),
    ),
  );

  Widget _myPluginsContent() {
    final searching = _searchQuery.isNotEmpty;
    final showCompanion = _companionSearchDocument.score(_searchQuery) != null;
    final showBookSearch =
        const MarketSearchDocument(
          name: '网上找书',
          description: '查找并导入电子书',
          author: '',
          keywords: ['搜索', '内置插件', '电子书'],
        ).score(_searchQuery) !=
        null;
    final entries = _matching(_personalEntries);
    final drafts = _matchingDrafts;
    final loading = _loading || _loadingMcp;
    final hasPersonalResults = entries.isNotEmpty || drafts.isNotEmpty;
    final showPersonal = !searching || hasPersonalResults || loading;
    if (!showCompanion && !showBookSearch && !showPersonal) return _noMatch();

    bool requiresLogin(Object? error) =>
        error is StateError && error.message == '请先登录个人账号';
    final needsLogin = requiresLogin(_recordsError) || requiresLogin(_mcpError);
    final refreshFailed =
        _recordsError != null && !requiresLogin(_recordsError) ||
        _mcpError != null && !requiresLogin(_mcpError);
    final personalStatus = refreshFailed
        ? marketError('个人插件暂未更新，请重试。', () {
            unawaited(_reload());
            unawaited(_reloadMcp());
          })
        : null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (showCompanion || showBookSearch) ...[
          _groupHeading('内置插件'),
          if (showCompanion) _builtInCompanionSetting(),
          if (showBookSearch) const OnlineBookSearchSetting(),
          if (showPersonal) const Divider(height: 18, color: marketLine),
        ],
        if (showPersonal) ...[
          _groupHeading('我的插件'),
          ?personalStatus,
          if (hasPersonalResults) ...[
            if (entries.isNotEmpty) _list(entries),
            if (drafts.isNotEmpty) _draftList(),
          ] else if (loading)
            marketSkeleton()
          else if (!refreshFailed)
            marketEmptyState(
              leading: _emptyTile(),
              title: needsLogin ? '登录后查看个人插件' : '还没有个人插件',
              message: needsLogin
                  ? '登录个人账号后，可同步你导入或创建的插件。'
                  : '点击右上角「添加」，导入或创建插件。',
              padding: const EdgeInsets.only(top: 16, bottom: 24),
            ),
        ],
      ],
    );
  }

  Widget _personalContent() {
    final builtIns = _matching(_builtInSkills);
    final entries = _matching(_personalEntries);
    final drafts = _matchingDrafts;
    final hasPersonalResults = entries.isNotEmpty || drafts.isNotEmpty;
    final showPersonal = _searchQuery.isEmpty || hasPersonalResults || _loading;
    if (builtIns.isEmpty && !showPersonal) {
      return _noMatch();
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (builtIns.isNotEmpty) ...[
          _groupHeading('内置技能'),
          _list(builtIns),
          if (showPersonal) const Divider(height: 18, color: marketLine),
        ],
        if (showPersonal) ...[
          _groupHeading('我的技能'),
          if (_loading)
            marketSkeleton()
          else if (hasPersonalResults) ...[
            if (entries.isNotEmpty) _list(entries),
            if (drafts.isNotEmpty) _draftList(),
          ] else
            marketEmptyState(
              leading: _emptyTile(),
              title: '还没有个人技能',
              message: '导入已有技能，或从空白新建一个。个人技能只在你自己的账号下生效。',
              padding: const EdgeInsets.only(top: 16, bottom: 24),
            ),
        ],
      ],
    );
  }

  Widget _publicContent() {
    final entries = _matching(_publicEntries);
    final showCatalog = _kind == ExtensionKind.plugin;
    final builtIns = showCatalog
        ? const <_MarketEntry>[]
        : _matching(_builtInSkills);
    final catalogError = showCatalog ? _catalogError : null;
    final waiting =
        entries.isEmpty && (_loadingSkills || showCatalog && _loadingCatalog);
    if (waiting && builtIns.isEmpty) {
      return marketSkeleton();
    }
    if (builtIns.isNotEmpty ||
        entries.isNotEmpty ||
        _skillsError != null ||
        catalogError != null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (builtIns.isNotEmpty) ...[
            _groupHeading('内置技能'),
            _list(builtIns),
            if (entries.isNotEmpty) const Divider(height: 18, color: marketLine),
          ],
          if (_skillsError case final error?) marketError(error, _reloadSkills),
          if (catalogError != null) marketError(catalogError, _reloadCatalog),
          if (entries.isNotEmpty) _list(entries),
          if (waiting) marketSkeleton(),
        ],
      );
    }
    if (_searchQuery.isNotEmpty) return _noMatch();
    return marketEmptyState(
      leading: _emptyTile(),
      title: '市场里还没有$_label',
      message: '有新的公开作品时会出现在这里。',
    );
  }

  List<CapabilityDraft> get _matchingDrafts => _authoringDrafts
      .where(
        (d) =>
            d.kind ==
            (_kind == ExtensionKind.skill
                ? CapabilityKind.skill
                : CapabilityKind.plugin),
      )
      .where(
        (d) =>
            _searchQuery.isEmpty ||
            '${d.presentation['title'] ?? d.name} ${d.description}'
                .toLowerCase()
                .contains(_searchQuery.toLowerCase()),
      )
      .toList();

  Future<void> _deleteDraft(CapabilityDraft draft) async {
    if (_busyIds.contains(draft.id)) return;
    if (!await _confirm('删除草稿？', '仅删除这份未发布的编辑内容，公开作品和已安装插件会保留。', '删除草稿'))
      return;
    try {
      if (mounted) setState(() => _busyIds.add(draft.id));
      await CapabilityStore.instance.deleteAuthoringDraft(draft);
      await _reload(localOnly: true);
      if (mounted) AppToast.show(context, '草稿已删除');
      if (draft.cloudOwnerEmail != null && await _cloud.hasEmailSession) {
        try {
          await _cloud.syncDraftDeletion(draft);
        } catch (_) {
          if (mounted) AppToast.show(context, '本机草稿已删除，云端删除待同步');
        }
      }
    } catch (error) {
      if (mounted) AppToast.show(context, '删除未完成：$error');
    } finally {
      if (mounted) setState(() => _busyIds.remove(draft.id));
    }
  }

  Widget _draftList() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      if (_matchingDrafts.isNotEmpty) marketSection('${_label}草稿'),
      for (final draft in _matchingDrafts)
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: SkillPresentationIcon(
            draft.presentation,
            size: 44,
            defaultAsset: draft.creationMode == 'mcp'
                ? 'mcp'
                : draft.kind == CapabilityKind.plugin
                ? 'extension'
                : 'file-text',
          ),
          title: Text(
            (draft.presentation['title']?.toString().trim().isNotEmpty == true
                    ? draft.presentation['title']
                    : draft.name.isNotEmpty
                    ? draft.name
                    : '未命名$_label')
                .toString(),
          ),
          subtitle: Text(switch (draft.syncIssue) {
            DraftSyncIssue.conflict => '本机已保存 · 同步待处理',
            DraftSyncIssue.deleted => '本机已保存 · 云端已删除',
            DraftSyncIssue.network => '本机已保存 · 等待同步',
            DraftSyncIssue.none =>
              draft.lastSyncedHash == skillDraftFingerprint(draft)
                  ? '草稿 · 已同步 · 点击继续编辑'
                  : '草稿 · 本机已保存 · 点击继续编辑',
          }),
          trailing: marketIconButton(
            'trash-danger',
            '删除草稿',
            () => _deleteDraft(draft),
          ),
          onTap: () => _edit(draft: draft),
        ),
    ],
  );

  Widget _searchField() => TextField(
    controller: _search,
    focusNode: _searchFocus,
    autofocus: false,
    onTapOutside: (_) =>
        _searchFocus.unfocus(disposition: UnfocusDisposition.scope),
    decoration: InputDecoration(
      hintText: _listTitle != null
          ? '搜索$_label'
          : switch (_tab) {
              1 => '搜索已安装$_label',
              2 when _showMyPlugins => '搜索插件',
              2 => '搜索我的$_label',
              _ => '搜索名称或用途',
            },
      prefixIcon: Padding(
        padding: const EdgeInsets.all(10),
        child: marketIcon('search-light'),
      ),
      suffixIcon: _search.text.isEmpty
          ? null
          : IconButton(
              tooltip: '清除搜索',
              onPressed: _clearSearch,
              icon: marketIcon('close', size: 17),
            ),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: Color(0xFFE0E0E0)),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: Color(0xFF888888), width: 2),
      ),
    ),
  );

  double get _segmentScale => (MediaQuery.textScalerOf(context).scale(17) / 17)
      .clamp(1.0, double.infinity)
      .toDouble();

  Widget _segmentedSwitch({
    required List<String> labels,
    required int selectedIndex,
    required ValueChanged<int> onSelected,
    required double width,
  }) => SizedBox(
    width: width * _segmentScale,
    height: 48 * _segmentScale,
    child: Stack(
      fit: StackFit.expand,
      children: [
        SvgPicture.asset(
          'assets/icons/extensions/market_segment_track.svg',
          fit: BoxFit.fill,
          excludeFromSemantics: true,
        ),
        // Keep one loaded asset; selection changes only its layout position.
        Align(
          alignment: selectedIndex == 0
              ? Alignment.centerLeft
              : Alignment.centerRight,
          child: FractionallySizedBox(
            widthFactor: .5,
            heightFactor: 1,
            child: SvgPicture.asset(
              'assets/icons/extensions/market_segment_selected.svg',
              fit: BoxFit.fill,
              excludeFromSemantics: true,
            ),
          ),
        ),
        Row(
          children: [
            for (var index = 0; index < labels.length; index++)
              Expanded(
                child: Semantics(
                  selected: selectedIndex == index,
                  child: TextButton(
                    onPressed: () => onSelected(index),
                    style:
                        TextButton.styleFrom(
                          minimumSize: Size.zero,
                          padding: EdgeInsets.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          foregroundColor: selectedIndex == index
                              ? marketInk
                              : marketMuted,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                          textStyle: TextStyle(
                            fontSize: 17,
                            fontFamilyFallback: const ['NotoSansCJKSC'],
                            fontWeight: selectedIndex == index
                                ? FontWeight.w500
                                : FontWeight.w400,
                          ),
                          animationDuration: Duration.zero,
                          splashFactory: NoSplash.splashFactory,
                        ).copyWith(
                          overlayColor: WidgetStateProperty.resolveWith(
                            (states) => states.contains(WidgetState.pressed)
                                ? Colors.transparent
                                : null,
                          ),
                        ),
                    child: Center(child: Text(labels[index])),
                  ),
                ),
              ),
          ],
        ),
      ],
    ),
  );

  Widget _kindSwitch() => _segmentedSwitch(
    labels: const ['插件', '技能'],
    selectedIndex: _kind == ExtensionKind.plugin ? 0 : 1,
    width: 180,
    onSelected: (index) {
      final kind = index == 0 ? ExtensionKind.plugin : ExtensionKind.skill;
      if (_kind == kind) return;
      FocusManager.instance.primaryFocus?.unfocus();
      setState(() {
        _kind = kind;
        _search.clear();
      });
      if (kind == ExtensionKind.plugin) {
        if (!_mcpLoaded) unawaited(_reloadMcp());
        if (!_catalogLoaded) unawaited(_reloadCatalog());
      }
    },
  );

  static const _tabLabels = ['市场', '已安装', '我的'];

  // Only one category exists today; the row stays here so more can join it.
  Widget _categoryStrip() => Align(
    alignment: Alignment.centerLeft,
    child: Container(
      height: 31,
      padding: const EdgeInsets.symmetric(horizontal: 13),
      decoration: BoxDecoration(
        color: marketInk,
        borderRadius: BorderRadius.circular(15.5),
      ),
      child: const Center(
        widthFactor: 1,
        child: Text(
          '全部',
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w500,
            color: Colors.white,
            height: 1,
          ),
        ),
      ),
    ),
  );

  Widget _scopeTabs() => Container(
    decoration: const BoxDecoration(
      border: Border(bottom: BorderSide(color: marketLine)),
    ),
    child: SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      clipBehavior: Clip.none,
      child: Row(
        children: [
          for (var index = 0; index < _tabLabels.length; index++)
            _scopeTab(index, _tabLabels[index]),
        ],
      ),
    ),
  );

  Widget _scopeTab(int index, String label) {
    final selected = _tab == index;
    final count = index == 1 ? _installedCount : 0;
    return Semantics(
      selected: selected,
      button: true,
      // No ink: switching scope is a tab move, not a button press.
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          if (_tab == index) return;
          FocusManager.instance.primaryFocus?.unfocus();
          setState(() => _tab = index);
        },
        child: Padding(
          padding: const EdgeInsets.only(right: 26, top: 10),
          child: Stack(
            clipBehavior: Clip.none,
            alignment: Alignment.bottomCenter,
            children: [
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      label,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: selected
                            ? FontWeight.w600
                            : FontWeight.w400,
                        color: selected ? marketInk : marketMuted,
                      ),
                    ),
                    if (count > 0) ...[
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 5,
                          vertical: 1,
                        ),
                        decoration: BoxDecoration(
                          color: selected ? marketInk : marketSoft,
                          borderRadius: BorderRadius.circular(5),
                        ),
                        child: Text(
                          '$count',
                          style: TextStyle(
                            fontSize: 11,
                            height: 1.3,
                            fontWeight: FontWeight.w600,
                            color: selected ? Colors.white : marketMuted,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              Positioned(
                left: 0,
                right: 0,
                bottom: -1,
                child: Container(
                  height: 2,
                  decoration: BoxDecoration(
                    color: selected ? marketInk : Colors.transparent,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _settingsButton() => IconButton(
    tooltip: '管理连接',
    constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
    style: ButtonStyle(
      splashFactory: NoSplash.splashFactory,
      overlayColor: WidgetStateProperty.resolveWith(
        (states) =>
            states.contains(WidgetState.pressed) ? Colors.transparent : null,
      ),
    ),
    onPressed: () => _showList('连接管理'),
    icon: marketIcon('gear'),
  );

  Widget _topBar() {
    // The gear used to live in the visibility row; the scope tabs replaced that
    // row, so connection management stays reachable from the top bar.
    final showGear = _kind == ExtensionKind.plugin;
    final addWidth = MediaQuery.textScalerOf(context).scale(15) * 2 + 34;
    final actions = Row(
      mainAxisSize: MainAxisSize.min,
      children: [if (showGear) _settingsButton(), _addMenu()],
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final actionsWidth = addWidth + (showGear ? 48 : 0);
        final centeredSwitchWidth =
            constraints.maxWidth - (actionsWidth + 8) * 2;
        final switchWidth = 180 * _segmentScale;
        final barHeight = 56 * _segmentScale;
        if (centeredSwitchWidth < switchWidth) {
          return SizedBox(
            height: barHeight * 2,
            child: Column(
              children: [
                SizedBox(
                  height: barHeight,
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: actions,
                  ),
                ),
                SizedBox(
                  height: barHeight,
                  child: Center(child: _kindSwitch()),
                ),
              ],
            ),
          );
        }
        return SizedBox(
          height: barHeight,
          child: Stack(
            alignment: Alignment.center,
            children: [
              Center(child: _kindSwitch()),
              Align(alignment: Alignment.centerRight, child: actions),
            ],
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) => Theme(
    data: marketTheme(context),
    child: PopScope(
      canPop: _listTitle == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop)
          setState(() {
            _listTitle = null;
            _search.clear();
          });
      },
      child: MarketFrame(
        children: [
          if (_listTitle == '连接管理')
            Stack(
              alignment: Alignment.center,
              children: [
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 100, vertical: 10),
                  child: Text(
                    '连接管理',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 22, fontWeight: FontWeight.w600),
                  ),
                ),
                Align(alignment: Alignment.centerRight, child: _addMenu()),
              ],
            )
          else
            _topBar(),
          if (_listTitle == '连接管理')
            const Padding(
              padding: EdgeInsets.only(top: 30, bottom: 24),
              child: Text(
                '查看和管理已连接的 MCP 服务器。',
                style: TextStyle(
                  fontSize: 17,
                  color: marketMuted,
                  height: 1.55,
                ),
              ),
            )
          else
            marketHeading(_label, subtitle: _tabSubtitle),
          if (_listTitle == null) ...[
            _scopeTabs(),
            const SizedBox(height: 18),
          ],
          _searchField(),
          if (_listTitle == null && _tab == 0) ...[
            const SizedBox(height: 12),
            _categoryStrip(),
          ],
          if (!_showMyPlugins && _recordsError != null)
            marketError('安装列表暂未更新：$_recordsError', _reload),
          if (!_showMyPlugins &&
              _kind == ExtensionKind.plugin &&
              _mcpError != null)
            marketError('连接列表暂未更新：$_mcpError', _reloadMcp),
          if (_listTitle != null) ...[
            const SizedBox(height: 24),
            marketButton('添加连接', () => _edit(), icon: 'plus'),
            if (_loadingMcp)
              marketSkeleton()
            else if (_mcpEntries.isEmpty)
              marketEmptyState(title: '还没有连接', message: '添加 MCP 服务器后会显示在这里。')
            else
              _list(_mcpEntries),
          ] else ...[
            const SizedBox(height: 10),
            _tabContent(),
          ],
        ],
      ),
    ),
  );
}
