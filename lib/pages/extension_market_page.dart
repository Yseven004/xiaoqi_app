import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:app_links/app_links.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:url_launcher/url_launcher.dart';
import 'package:yaml/yaml.dart';

import '../features/capabilities/data/capability_cloud_sync.dart';
import '../features/capabilities/data/capability_models.dart';
import '../features/capabilities/data/capability_store.dart';
import '../features/capabilities/presentation/market_authoring_ui.dart';
import '../features/capabilities/presentation/market_ui.dart';
import '../features/capabilities/presentation/market_search.dart';
import '../features/capabilities/presentation/market_skill_editor.dart';
import '../features/capabilities/presentation/skill_presentation.dart';
import '../services/online_book_search.dart';
import '../services/reading_companion_preferences.dart';
import '../services/offline_speech_plugin.dart';
import '../services/speech_recognition_service.dart';
import '../widgets/app_toast.dart';
import 'agent_platform_page.dart';

part 'extension_market_details.dart';
part 'extension_market_ui_permissions.dart';
part 'extension_market_skill_document.dart';
part 'extension_market_forms.dart';
part 'extension_market_builtins.dart';
part 'extension_market_markdown.dart';
part 'extension_market_offline_speech.dart';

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
      final owner =
          await (cloud ?? CapabilityCloudSync.instance).signedInAccountId;
      final saved = _draftForRecord(
        record,
        await CapabilityStore.instance.authoringDrafts(owner),
      );
      final contentUpdatedAt =
          record.currentVersion?.createdAt ?? record.updatedAt;
      draft = saved != null && saved.updatedAt.isAfter(contentUpdatedAt)
          ? saved
          : CapabilityDraft.fromRecord(record, savedDraft: saved);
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
  FocusManager.instance.primaryFocus?.unfocus();
  return Navigator.of(context).push(
    MaterialPageRoute<ExtensionCreationResult>(
      builder: (_) => _MarketAuthoringPage(
        draft: draft,
        record: record,
        kind: type,
        cloud: cloud,
      ),
    ),
  );
}

CapabilityDraft? _draftForRecord(
  CapabilityRecord record,
  Iterable<CapabilityDraft> drafts,
) {
  final owner = record.localOwnerEmail?.trim().toLowerCase();
  CapabilityDraft? newest;
  for (final draft in drafts) {
    if (draft.kind != record.kind ||
        (draft.targetCapabilityId ?? draft.id) != record.id ||
        draft.cloudOwnerEmail?.trim().toLowerCase() != owner) {
      continue;
    }
    if (newest == null || draft.updatedAt.isAfter(newest.updatedAt)) {
      newest = draft;
    }
  }
  return newest;
}

Future<McpConnectionRecord?> showAgentMcpConnectionSettings(
  BuildContext context, {
  required CapabilityCloudSync cloud,
  required String name,
  required String url,
  required bool Function() stillActive,
  McpConnectionRecord? connection,
}) => showMarketMcpConnection(
  context,
  cloud: cloud,
  connection: connection,
  initialName: name,
  initialUrl: url,
  stillActive: stillActive,
  forAgentSetup: true,
);

enum ExtensionNativeAction { drawing, notes, library, voiceInput }

class ExtensionChatRequest {
  const ExtensionChatRequest(
    this.selection, {
    this.prompt = '',
    this.nativeAction,
  });
  final Map<String, Object?> selection;
  final String prompt;
  final ExtensionNativeAction? nativeAction;
}

class _MarketEntry {
  const _MarketEntry({
    required this.id,
    required this.name,
    required this.description,
    required this.kind,
    this.author = '',
    this.url,
    this.projectLabel,
    this.displayVersion,
    this.artworkCatalogId,
    this.introduction,
    this.record,
    this.draft,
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
  final String? url,
      projectLabel,
      displayVersion,
      artworkCatalogId,
      introduction;
  final CapabilityRecord? record;
  final CapabilityDraft? draft;
  final McpCatalogEntry? catalog;
  final McpConnectionRecord? connection;
  final List<String> examples;
  final List<String> aliases, keywords, capabilities;
  final Map<String, dynamic>? publication;
  final bool builtIn;
  String get defaultIcon => switch (kind) {
    ExtensionKind.skill => 'file-text',
    ExtensionKind.plugin when draft?.creationMode == 'mcp' => 'mcp',
    ExtensionKind.plugin => 'extension',
    ExtensionKind.mcp => 'mcp',
  };
  Map<String, dynamic> get presentation {
    final publishedId = publication?['curated_capability_id']?.toString();
    if (record case final item?) {
      return marketRecordPresentation(item, fallbackCatalogId: publishedId);
    }
    if (draft case final item?) return item.presentation;
    if (connection case final item?) {
      return marketConnectionPresentation(
        item,
        catalogAsset: catalog?.iconAsset,
      );
    }
    return {
      if (publication?['presentation'] case final Map data)
        ...Map<String, dynamic>.from(data),
      'asset_path':
          ?(marketCatalogIconPath(
            artworkCatalogId ?? catalog?.id ?? publishedId,
          ) ??
          catalog?.iconAsset),
    };
  }

  MarketSearchDocument get searchDocument => MarketSearchDocument(
    name: name,
    description: {
      description,
      if (_marketField(record?.description) case final text?) text,
      if (_marketField(draft?.description) case final text?) text,
      if (_marketField(draft?.presentation['title'] ?? draft?.name)
          case final text?)
        text,
      if (_marketField(publication?['description']) case final text?) text,
      if (_marketField(catalog?.description) case final text?) text,
    }.join(' '),
    author: author,
    aliases: aliases,
    keywords: keywords,
    capabilities: capabilities,
  );
  bool get installed => record != null || connection != null;
  bool get awaitingSync =>
      record != null && record!.syncState != CapabilitySyncState.synced;
  bool get hasNewerDraft =>
      draft != null &&
      record != null &&
      draft!.updatedAt.isAfter(record!.updatedAt);
  bool get usesBearerToken =>
      (connection?.authMode ?? catalog?.authMode) == 'bearer';
  bool get connectionReady =>
      connection?.enabled == true &&
      connection?.isReady == true &&
      (!usesBearerToken ||
          (connection!.hasBearerToken && (connection!.toolCount ?? 0) > 0));
  static bool isPersonalRecord(CapabilityRecord record) =>
      record.origin != 'market';
  static bool isPersonalConnection(McpConnectionRecord connection) =>
      connection.catalogId == null;

  bool get personal =>
      (record != null && isPersonalRecord(record!)) ||
      (connection != null && isPersonalConnection(connection!));
  bool get editable => publication == null && record?.origin == 'local';
  String get removalLabel => connection != null && personal
      ? '移除连接'
      : editable
      ? '删除'
      : '卸载';
  String? get detailIntroduction {
    final published = record == null ? publication : null;
    final short = normalizeMarketSummary(description);
    final curated =
        record?.source['curated_capability_id'] ??
        published?['curated_capability_id'];
    for (final raw in [
      presentation['introduction'],
      introduction,
      record?.description,
      published?['description'],
      catalog?.description,
    ]) {
      final content = _marketField(raw);
      if (content != null && normalizeMarketSummary(content) != short) {
        // The catalog generates these blank lines between provenance fields.
        return curated is String
            ? content.replaceAll(RegExp(r'\r?\n(?:[ \t]*\r?\n)+'), '\n')
            : content;
      }
    }
    return null;
  }

  bool supportsVersionManagement(bool retainedVersions) {
    final installed = record;
    if (installed == null) return false;
    if (installed.source['curated_capability_id'] is String ||
        publication?['curated_capability_id'] is String)
      return true;
    return retainedVersions &&
        installed.cloudRevision > 0 &&
        installed.syncState == CapabilitySyncState.synced &&
        installed.versions.length > 1 &&
        (installed.isServerInstallation || installed.origin == 'local');
  }

  String get developer => author.isEmpty ? '未提供' : author;
  String get version =>
      displayVersion ??
      record?.currentVersion?.versionLabel ??
      record?.currentVersion?.number.toString() ??
      connection?.version ??
      catalog?.version ??
      '未提供';

  factory _MarketEntry.fromDraft(CapabilityDraft draft) {
    final isSkill = draft.kind == CapabilityKind.skill;
    return _MarketEntry(
      id: draft.id,
      name:
          _marketField(draft.presentation['title']) ??
          _marketField(draft.name) ??
          (isSkill ? '未命名技能' : '未命名插件'),
      description: _marketIntro(
        draft.description,
        shortDescription: draft.presentation['short_description'],
      ),
      kind: isSkill ? ExtensionKind.skill : ExtensionKind.plugin,
      draft: draft,
    );
  }

  factory _MarketEntry.fromRecord(
    CapabilityRecord record, {
    CapabilityDraft? draft,
  }) {
    final provenance = record.source['provenance'];
    final sourceUrl =
        _marketField(record.source['source_url']) ??
        (record.source['curated_capability_id'] is String && provenance is Map
            ? _marketField(provenance['repository'])
            : null);
    final display = record.presentation;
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
        _marketField(display['display_developer']) ??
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
      description: _marketIntro(
        record.description,
        shortDescription: display['short_description'],
        curatedId: record.source['curated_capability_id'],
      ),
      kind: record.kind == CapabilityKind.skill
          ? ExtensionKind.skill
          : ExtensionKind.plugin,
      author:
          record.source['official'] == true ||
              rawAuthor == '小七官方' ||
              rawAuthor == '小七'
          ? marketOfficialDeveloper
          : rawAuthor,
      url:
          _marketField(display['project_url']) ??
          (display.containsKey('project_url') ? null : sourceUrl),
      projectLabel: _marketField(display['project_label']),
      displayVersion: _marketField(display['display_version']),
      record: record,
      draft: draft,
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
          (display['examples'] is List
                  ? display['examples'] as List
                  : metadata['examples'] is List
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
    final provenance = publication['provenance'];
    final release = publication['capability_release'];
    final publicId = _marketField(publication['id']);
    final record = records
        .where(
          (r) =>
              !r.isDeleted &&
              r.kind.name == (publication['kind'] ?? 'skill') &&
              ((publicId != null &&
                      (r.publicationId == publicId ||
                          r.source['publication_id'] == publicId)) ||
                  publication['is_owner'] == true &&
                      r.id == publication['capability_id']),
        )
        .firstOrNull;
    final installed = record == null ? null : _MarketEntry.fromRecord(record);
    return _MarketEntry(
      id: publication['id'].toString(),
      name:
          installed?.name ??
          presentation['title']?.toString() ??
          publication['name'].toString(),
      description:
          record != null &&
              (_marketField(record.presentation['short_description']) != null ||
                  _marketField(record.description) != null)
          ? installed!.description
          : _marketIntro(
              publication['description']?.toString() ?? '',
              shortDescription: presentation['short_description'],
              curatedId: publication['curated_capability_id'],
            ),
      kind: switch (publication['kind']) {
        'plugin' => ExtensionKind.plugin,
        'mcp' => ExtensionKind.mcp,
        _ => ExtensionKind.skill,
      },
      author:
          installed?.author ??
          _marketField(presentation['display_developer']) ??
          publication['author']?.toString() ??
          '未提供',
      url: installed == null
          ? _marketField(presentation['project_url']) ??
                (!presentation.containsKey('project_url') && provenance is Map
                    ? _marketField(provenance['repository'])
                    : null)
          : installed.url,
      projectLabel: installed == null
          ? _marketField(presentation['project_label'])
          : installed.projectLabel,
      displayVersion: installed == null
          ? _marketField(presentation['display_version']) ??
                (release is Map ? _marketField(release['version']) : null)
          : installed.displayVersion,
      examples:
          installed?.examples ?? _marketExamples(presentation['examples']),
      record: record,
      publication: publication,
      category: publication['kind'] == 'plugin' ? '插件' : '技能',
    );
  }

  factory _MarketEntry.fromMcp(
    McpCatalogEntry? catalog,
    McpConnectionRecord? connection, {
    bool publicListing = false,
  }) {
    final data = connection?.presentation ?? const <String, dynamic>{};
    final catalogId = catalog?.id ?? connection?.catalogId;
    final isGithub = catalogId == 'github-repositories-readonly';
    return _MarketEntry(
      id: connection?.id ?? catalog!.id,
      name: publicListing ? catalog!.name : connection?.name ?? catalog!.name,
      description: _marketIntro(
        isGithub ? '搜索仓库，读取文件、分支和提交。' : catalog?.description ?? '',
        shortDescription: data['short_description'],
      ),
      kind: ExtensionKind.mcp,
      catalog: catalog,
      connection: connection,
      author: isGithub
          ? 'GitHub'
          : _marketField(data['display_developer']) ??
                Uri.tryParse(
                  catalog?.repository ?? '',
                )?.pathSegments.firstOrNull ??
                (catalog == null ? '你' : ''),
      url: catalog?.repository ?? _marketField(data['project_url']),
      displayVersion: _marketField(data['display_version']),
      projectLabel: isGithub
          ? 'GitHub MCP Server'
          : _marketField(data['project_label']),
      examples: isGithub
          ? const ['搜索阅读笔记相关仓库', '读取仓库的 README', '列出仓库的分支']
          : _marketExamples(data['examples']),
      introduction: isGithub
          ? '连接后可在聊天中搜索 GitHub 仓库，读取仓库文件，查看分支和提交记录。'
                '此连接使用只读工具。安装后，在连接设置填写 GitHub 访问令牌。'
                '可访问的仓库和工具以实际授权为准。'
          : null,
      category: 'MCP 服务',
      keywords: catalog?.keywords ?? const [],
    );
  }
}

String? _marketField(Object? value) {
  final text = value is String ? value.trim() : '';
  return text.isEmpty ? null : text;
}

String _marketIntro(
  String source, {
  Object? curatedId,
  Object? shortDescription,
}) {
  final supplied = normalizeMarketSummary(_marketField(shortDescription) ?? '');
  if (supplied.isNotEmpty && supplied.characters.length <= marketSummaryLimit)
    return supplied;
  if (curatedId == 'conversation-notes') return '在对话中整理和续写笔记。';
  final text = normalizeMarketSummary(source);
  if (text.isEmpty) return '暂未提供简介';
  if (text.characters.length <= marketSummaryLimit) return text;
  final end = RegExp(r'[。！？；，]|[.!?,;](?=\s|$)').firstMatch(text)?.start;
  if (end != null && end > 0) {
    final firstPhrase = text.substring(0, end).trimRight();
    if (firstPhrase.characters.length < marketSummaryLimit)
      return '$firstPhrase。';
  }
  return '查看详情了解用途';
}

List<String> _marketExamples(Object? value) => value is List
    ? value
          .whereType<String>()
          .map((text) => text.trim())
          .where((text) => text.isNotEmpty)
          .take(3)
          .toList()
    : const [];

class ExtensionMarketPage extends StatefulWidget {
  const ExtensionMarketPage({
    this.initialKind = ExtensionKind.plugin,
    this.initialOfficial = false,
    this.initialInstalled = false,
    this.canReturnToComposer = true,
    this.cloud,
    this.shareLink,
    super.key,
  });
  final ExtensionKind initialKind;
  final bool initialOfficial;
  final bool initialInstalled;
  final bool canReturnToComposer;
  final CapabilityCloudSync? cloud;
  final CapabilityShareLink? shareLink;
  @override
  State<ExtensionMarketPage> createState() => _ExtensionMarketPageState();
}

class _ExtensionMarketPageState extends State<ExtensionMarketPage> {
  final _search = TextEditingController();
  final _searchFocus = FocusNode(debugLabel: 'extension market search');
  late final _cloud = widget.cloud ?? CapabilityCloudSync.instance;
  final _offlineSpeech = OfflineSpeechPlugin.instance;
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
  final Set<String> _confirmingInstallIds = {};
  final Map<String, String> _installErrors = {};
  final Map<(String, String), CapabilitySyncFailure> _syncAttemptFailures = {};
  late ExtensionKind _kind;
  _MarketScope _scope = _MarketScope.market;
  late bool _officialSelected = widget.initialOfficial;
  bool _personalSelected = false;
  ExtensionKind? _refreshingKind;
  int _refreshRequest = 0;
  double _refreshTurns = 0;
  ({ExtensionKind kind, String label, Color color})? _refreshNotice;
  Timer? _refreshNoticeTimer;
  final Map<ExtensionKind, Set<String>> _publishedIds = {};
  Set<String>? _catalogIds;
  bool _loading = true, _loadingMcp = true;
  Object? _recordsError, _mcpError;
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
    if (widget.initialInstalled || widget.initialKind == ExtensionKind.mcp) {
      _scope = _MarketScope.mine;
    }
    _search.addListener(_searchChanged);
    _cloud.emailSessionRevision.addListener(_marketAccountChanged);
    if (_offlineSpeech.supported) {
      _offlineSpeech.addListener(_speechPluginChanged);
      unawaited(_offlineSpeech.load());
    }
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
      unawaited(_reload());
      if (_kind == ExtensionKind.plugin) {
        if (_mcpRequest == 0) unawaited(_reloadMcp());
        unawaited(_reloadCatalog());
      }
      unawaited(_reloadSkills());
      if (widget.shareLink case final link?) {
        unawaited(_openSharedCapability(link));
      }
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
    _cloud.emailSessionRevision.removeListener(_marketAccountChanged);
    _offlineSpeech.removeListener(_speechPluginChanged);
    _draftChanges?.cancel();
    _links?.cancel();
    _searchDebounce?.cancel();
    _refreshNoticeTimer?.cancel();
    _search.removeListener(_searchChanged);
    _search.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  void _speechPluginChanged() {
    if (mounted) setState(() {});
  }

  void _marketAccountChanged() {
    if (!mounted) return;
    _refreshNoticeTimer?.cancel();
    setState(() {
      _records = [];
      _connections = [];
      _catalog = [];
      _publishedSkills = [];
      _authoringDrafts = [];
      _recordsLoaded = _mcpLoaded = _catalogLoaded = _skillsLoaded = false;
      _publishedIds.clear();
      _catalogIds = null;
      _installErrors.clear();
      _syncAttemptFailures.clear();
      _refreshNotice = null;
      _refreshingKind = null;
      _refreshRequest++;
    });
    unawaited(_reload());
    unawaited(_reloadMcp());
    unawaited(_reloadCatalog());
    unawaited(_reloadSkills());
  }

  Future<void> _reloadDrafts() async {
    final owner = await _cloud.signedInAccountId;
    final drafts = await CapabilityStore.instance.authoringDrafts(owner);
    final currentOwner = await _cloud.signedInAccountId;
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
      final owner = await _cloud.capabilityOwnerEmail;
      Future<List<CapabilityRecord>> recordsForOwner() async => owner != null
          ? store.listForOwner(owner)
          : (await store.listedCapabilities())
                .where((r) => r.origin == 'local' && r.localOwnerEmail == null)
                .toList();
      await store.retireLegacyDrafts(accountEmail: owner ?? '');
      final local = await recordsForOwner();
      final drafts = await store.authoringDrafts(owner);
      if (!mounted || request != _recordsRequest) return;
      setState(() {
        _records = local;
        _authoringDrafts = drafts;
        if (local.isNotEmpty || localOnly) _loading = false;
      });
      if (localOnly) return;
      await _cloud.refreshCapabilityRecords();
      if (!mounted || request != _recordsRequest) return;
      final current = await recordsForOwner();
      final currentDrafts = await store.authoringDrafts(owner);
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

  Future<int?> _reloadCatalog() async {
    final request = ++_catalogRequest;
    if (mounted)
      setState(() {
        _loadingCatalog = !_catalogLoaded && _catalog.isEmpty;
        _catalogError = null;
      });
    try {
      final catalog = await _cloud.listMcpCatalog();
      if (!mounted || request != _catalogRequest) return null;
      final next = catalog.map((entry) => entry.id).toSet();
      final before = _catalogIds;
      setState(() {
        _catalog = catalog;
        _catalogIds = next;
      });
      return before == null ? 0 : next.difference(before).length;
    } catch (error) {
      if (mounted && request == _catalogRequest)
        setState(() => _catalogError = '公开目录暂未更新');
      return null;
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
  List<_MarketEntry> get _installed => [
    if (_kind == ExtensionKind.plugin &&
        _offlineSpeech.supported &&
        _offlineSpeech.installed)
      _offlineSpeechEntry,
    ..._entries.where((entry) => !entry.personal),
  ];
  List<_MarketEntry> get _personalEntries {
    final drafts = _authoringDrafts.where(
      (draft) =>
          (draft.kind == CapabilityKind.skill) ==
          (_kind == ExtensionKind.skill),
    );
    final linkedDrafts = <String>{};
    final entries = <_MarketEntry>[];
    for (final record in _recordsForKind.where(_MarketEntry.isPersonalRecord)) {
      final draft = record.origin == 'local'
          ? _draftForRecord(record, drafts)
          : null;
      if (draft != null) linkedDrafts.add(draft.id);
      entries.add(_MarketEntry.fromRecord(record, draft: draft));
    }
    return [
      ...entries,
      ..._entries.where((entry) => entry.connection != null && entry.personal),
      for (final draft in drafts)
        if (!linkedDrafts.contains(draft.id)) _MarketEntry.fromDraft(draft),
    ];
  }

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

  Future<Map<ExtensionKind, int>?> _reloadSkills() async {
    final request = ++_skillsRequest;
    if (mounted)
      setState(() {
        _loadingSkills = !_skillsLoaded && _publishedSkills.isEmpty;
        _skillsError = null;
      });
    try {
      final items = await _cloud.skillMarket();
      if (!mounted || request != _skillsRequest) return null;
      final next = <ExtensionKind, Set<String>>{
        ExtensionKind.plugin: {},
        ExtensionKind.skill: {},
      };
      for (final item in items) {
        final id = item['id'];
        if (id is! String || id.isEmpty) continue;
        next[item['kind'] == 'plugin'
                ? ExtensionKind.plugin
                : ExtensionKind.skill]!
            .add(id);
      }
      final counts = next.map(
        (kind, ids) => MapEntry(
          kind,
          _publishedIds[kind] == null
              ? 0
              : ids.difference(_publishedIds[kind]!).length,
        ),
      );
      setState(() {
        _publishedSkills = items;
        _publishedIds.addAll(next);
      });
      return counts;
    } catch (error) {
      if (mounted && request == _skillsRequest)
        setState(() => _skillsError = '公开作品暂未更新');
      return null;
    } finally {
      if (mounted && request == _skillsRequest)
        setState(() {
          _loadingSkills = false;
          _skillsLoaded = true;
        });
    }
  }

  void _showRefreshNotice(ExtensionKind kind, String label, Color color) {
    _refreshNoticeTimer?.cancel();
    setState(() => _refreshNotice = (kind: kind, label: label, color: color));
    _refreshNoticeTimer = Timer(const Duration(milliseconds: 1600), () {
      if (mounted) setState(() => _refreshNotice = null);
    });
  }

  Future<void> _refreshMarket() async {
    if (_refreshingKind != null) return;
    final request = ++_refreshRequest;
    final kind = _kind;
    final plugin = kind == ExtensionKind.plugin;
    final session = _cloud.emailSessionRevision.value;
    _searchFocus.unfocus(disposition: UnfocusDisposition.scope);
    setState(() {
      _refreshingKind = kind;
      if (!MediaQuery.disableAnimationsOf(context)) _refreshTurns += 1;
    });
    _showRefreshNotice(kind, '正在刷新', marketMuted);
    try {
      _cloud.invalidateMarketCache('publications');
      if (plugin) _cloud.invalidateMarketCache('catalog');
      final publications = _reloadSkills();
      final catalog = plugin ? _reloadCatalog() : Future<int?>.value(0);
      final publicationCounts = await publications;
      final catalogCount = await catalog;
      if (!mounted ||
          _cloud.emailSessionRevision.value != session ||
          _kind != kind)
        return;
      if (publicationCounts == null || catalogCount == null) {
        _showRefreshNotice(kind, '刷新失败', const Color(0xFFB3261E));
      } else {
        final count = (publicationCounts[kind] ?? 0) + catalogCount;
        if (count > 0) {
          _showRefreshNotice(
            kind,
            '发现 $count 个新$_label',
            const Color(0xFF1761C7),
          );
        } else {
          _refreshNoticeTimer?.cancel();
          setState(() => _refreshNotice = null);
        }
      }
    } finally {
      if (mounted && request == _refreshRequest) {
        setState(() => _refreshingKind = null);
      }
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
          cloud: _cloud,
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
    await showExtensionCreation(
      context,
      cloud: _cloud,
      draft: draft,
      record: record,
      kind: kind,
    );
    if (mounted) await _reload(localOnly: true);
    if (mounted && kind == CapabilityKind.plugin) await _reloadMcp();
  }

  void _chat(_MarketEntry entry, [String prompt = '']) {
    Map<String, Object?> selected;
    if (entry.builtIn) {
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
    await showMarketMcpConnection(
      context,
      cloud: _cloud,
      connection: connection,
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
  Future<bool> _confirmInstall(_MarketEntry entry) async {
    if (entry.catalog == null ||
        entry.catalog!.status == McpInstallationState.unsupported) {
      return true;
    }
    final key = _installKey(entry);
    if (!_confirmingInstallIds.add(key)) return false;
    try {
      return await _confirm(
        '安装 ${entry.name}',
        '连接后，π 可在你的任务中调用其中的工具。需要访问外部数据时仍按任务确认。',
        '安装插件',
      );
    } finally {
      _confirmingInstallIds.remove(key);
    }
  }

  Future<void> _install(_MarketEntry entry, {bool confirm = true}) async {
    final key = _installKey(entry);
    if (_busyIds.contains(key)) return;
    final session = _cloud.emailSessionRevision.value;
    if (confirm && !await _confirmInstall(entry)) return;
    if (!mounted ||
        _cloud.emailSessionRevision.value != session ||
        _busyIds.contains(key)) {
      return;
    }
    setState(() {
      _busyIds.add(key);
      _installErrors.remove(key);
    });
    try {
      await _installEntry(entry);
    } catch (error) {
      if (!mounted || _cloud.emailSessionRevision.value != session) return;
      final message = switch (error) {
        TimeoutException() => '安装超时，请重试。',
        StateError(message: '请先登录个人账号') => '请登录个人账号后重试。',
        FormatException(:final message) => message,
        _ => '安装失败，请检查网络后重试。',
      };
      setState(() => _installErrors[key] = message);
      if (ModalRoute.isCurrentOf(context) != true)
        AppToast.show(context, message);
    } finally {
      if (mounted) setState(() => _busyIds.remove(key));
    }
  }

  String _installKey(_MarketEntry entry) => entry.catalog?.id ?? entry.id;

  CapabilitySyncFailure? _syncIssue(_MarketEntry entry) {
    if (!entry.awaitingSync) return null;
    final record = entry.record!;
    return switch (record.syncState) {
      CapabilitySyncState.conflict => const CapabilitySyncFailure(
        '云端版本已变化',
        canRetry: false,
      ),
      _ => _syncAttemptFailures[(record.id, record.currentVersionId)] ??
          record.syncFailure ?? _draftIssue(entry.draft),
    };
  }

  CapabilitySyncFailure? _draftIssue(CapabilityDraft? draft) =>
      switch (draft?.syncIssue) {
        DraftSyncIssue.conflict => const CapabilitySyncFailure(
          '云端草稿已变化',
          canRetry: false,
        ),
        DraftSyncIssue.deleted => const CapabilitySyncFailure(
          '云端草稿已删除',
          canRetry: false,
        ),
        DraftSyncIssue.network => const CapabilitySyncFailure(
          '草稿尚未同步',
          canRetry: true,
        ),
        _ => null,
      };

  Future<void> _viewSyncIssue(
    _MarketEntry entry,
    CapabilitySyncFailure issue,
  ) async {
    final revision = _cloud.emailSessionRevision.value;
    final edit = await showDialog<bool>(
      context: context,
      requestFocus: false,
      barrierColor: marketBarrier,
      builder: (ctx) => MarketDialog(
        title: '同步未完成',
        children: [Text(issue.message)],
        actions: [
          marketDialogButton('关闭', () => Navigator.pop(ctx, false)),
          if (entry.editable)
            marketDialogButton(
              '继续编辑',
              () => Navigator.pop(ctx, true),
              primary: true,
            ),
        ],
      ),
    );
    if (edit == true &&
        mounted &&
        revision == _cloud.emailSessionRevision.value) {
      await _edit(record: entry.record);
    }
  }

  Future<void> _retryCapabilitySync(CapabilityRecord record) async {
    if (_busyIds.contains(record.id)) return;
    final session = _cloud.emailSessionRevision.value;
    final attemptKey = (record.id, record.currentVersionId);
    bool active() => mounted && session == _cloud.emailSessionRevision.value;
    setState(() {
      _busyIds.add(record.id);
      _syncAttemptFailures.remove(attemptKey);
    });
    try {
      final owner = await _cloud.capabilityOwnerEmail;
      if (!active()) return;
      if (owner == null || owner != record.localOwnerEmail) {
        setState(() {
          _syncAttemptFailures[attemptKey] = const CapabilitySyncFailure(
            '请登录此扩展所属的账号',
            canRetry: false,
          );
        });
        return;
      }
      await _cloud.syncCapabilityRecord(record.id);
      if (!active()) return;
      await _reload(localOnly: true);
      if (!active()) return;
      final current = _records
          .where((item) => item.id == record.id)
          .firstOrNull;
      if (current?.syncState == CapabilitySyncState.synced &&
          current?.isDeleted == false) {
        AppToast.show(context, '同步完成');
      }
    } catch (error) {
      if (!active()) return;
      await _reload(localOnly: true);
      if (!active()) return;
      setState(() {
        _syncAttemptFailures[attemptKey] =
            capabilitySyncFailureFor(error) ??
            switch (error) {
              StateError(:final message) => CapabilitySyncFailure(
                message.toString(),
                canRetry: false,
              ),
              _ => const CapabilitySyncFailure('同步未完成', canRetry: true),
            };
      });
    } finally {
      if (mounted) setState(() => _busyIds.remove(record.id));
    }
  }

  Future<void> _installEntry(_MarketEntry entry) async {
    final session = _cloud.emailSessionRevision.value;
    bool active() => mounted && session == _cloud.emailSessionRevision.value;
    if (_isOffline(entry)) {
      await _offlineSpeech.install();
      return;
    }
    if (entry.publication != null) {
      final revision = entry.publication!['publication_revision'];
      if (revision is! num) throw const FormatException('商品版本不可用');
      final installed = await _cloud.installMarketSkill(
        entry.id,
        revision.toInt(),
      );
      if (!active()) return;
      setState(
        () => _records = [
          ..._records.where((record) => record.id != installed.id),
          installed,
        ],
      );
      await _reload(localOnly: true);
      return;
    }
    if (entry.catalog == null) {
      await _import(url: entry.url);
      return;
    }
    final catalog = entry.catalog!;
    if (catalog.status == McpInstallationState.unsupported) {
      throw const FormatException('此插件暂不支持当前设备。');
    }
    final failedConnection = entry.connection;
    final installed = failedConnection?.status == McpInstallationState.failed
        ? await _cloud.reconnectMcp(failedConnection!.id)
        : await _cloud.installMcp(catalog.id);
    if (!active()) return;
    setState(
      () => _connections = [
        ..._connections.where((connection) => connection.id != installed.id),
        installed,
      ],
    );
    if (installed.status == McpInstallationState.failed) {
      throw const FormatException('连接失败，请检查网络后重试。');
    }
    await _reloadMcp();
  }

  Future<void> _remove(_MarketEntry entry) async {
    final session = _cloud.emailSessionRevision.value;
    final action = entry.removalLabel;
    if (_busyIds.contains(entry.id)) return;
    if (!await _confirm(
      '$action ${entry.name}？',
      entry.personal && entry.connection == null
          ? '删除后，π 将不再使用这项个人作品。'
          : '操作完成后，π 将不再使用这项扩展。你可以稍后重新添加。',
      action,
    )) {
      return;
    }
    if (!mounted || session != _cloud.emailSessionRevision.value) return;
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
      } else if (entry.record!.isServerInstallation ||
          entry.record!.cloudRevision > 0) {
        await _cloud.manageInstallation(entry.record!, uninstall: true);
      } else {
        await CapabilityStore.instance.markDeleted(entry.record!.id, ownerEmail: entry.record!.localOwnerEmail);
        if (mounted) await _reload(localOnly: true);
        if (await _cloud.hasEmailSession) await _cloud.syncCapabilityRecords();
      }
      if (mounted) {
        await _reload(localOnly: true);
        if (mounted) AppToast.show(context, '已$action');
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
      if (mounted) AppToast.show(context, '请在浏览器完成授权后返回 π');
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

  Future<void> _copyShareLink(_MarketEntry entry) async {
    final record = entry.record;
    final publicationId =
        entry.publication?['id']?.toString() ??
        record?.publicationId ??
        record?.source['publication_id']?.toString();
    final catalogId = entry.catalog?.id ?? entry.connection?.catalogId;
    final scope = entry.builtIn || _isOffline(entry)
        ? 'builtin'
        : publicationId != null || catalogId != null
        ? 'market'
        : 'personal';
    final id = scope == 'market'
        ? publicationId ?? catalogId!
        : record?.id ?? entry.id;
    final url = await _cloud.capabilityShareUrl(
      scope: scope,
      kind: entry.kind.name,
      id: id,
    );
    if (!mounted) return;
    await Clipboard.setData(ClipboardData(text: url.toString()));
    if (mounted) AppToast.show(context, '已复制链接');
  }

  Future<void> _openSharedCapability(CapabilityShareLink link) async {
    final kind = ExtensionKind.values.byName(link.kind);
    if (link.scope == 'builtin') {
      final entry =
          link.id == OfflineSpeechPlugin.id && kind == ExtensionKind.plugin
          ? _offlineSpeechEntry
          : _builtinById[link.id]?.entry;
      if (entry != null && entry.kind == kind) {
        await _open(entry);
      } else if (mounted) {
        AppToast.show(context, '这个扩展在当前版本不可用。');
      }
      return;
    }
    await _pushDetails(
      loadEntry: () async {
        if (link.scope == 'market') {
          if (await _cloud.hasEmailSession) {
            if (kind != ExtensionKind.mcp) {
              final detail = await _cloud.skillMarketDetail(link.id);
              if (detail['kind'] != link.kind) {
                throw const FormatException('链接项目类型不匹配');
              }
              return _MarketEntry.fromPublication(detail, _records);
            }
            final catalog = (await _cloud.listMcpCatalog())
                .where((item) => item.id == link.id)
                .firstOrNull;
            if (catalog != null) {
              final connections = await _cloud.listMcpConnections();
              return _MarketEntry.fromMcp(
                catalog,
                connections
                    .where((item) => item.catalogId == link.id)
                    .firstOrNull,
                publicListing: true,
              );
            }
          }
          final data = await _cloud.readSharedMarketCapability(
            kind.name,
            link.id,
          );
          if (kind == ExtensionKind.mcp) {
            return _MarketEntry.fromMcp(
              McpCatalogEntry.fromJson(data),
              null,
              publicListing: true,
            );
          }
          return _MarketEntry.fromPublication(data, _records);
        }
        final data = await _cloud.readSharedCapability(link.id);
        if (data['kind'] != link.kind) throw const FormatException('链接项目类型不匹配');
        return _MarketEntry.fromPublication({...data, 'id': link.id}, const []);
      },
      readOnly: link.scope == 'personal',
    );
  }

  Future<void> _open(_MarketEntry entry) async {
    _searchFocus.unfocus(disposition: UnfocusDisposition.scope);
    if ((entry.builtIn ? _builtinById[entry.id] : null) case final item?) {
      final request = await _pushBuiltinDetail(
        context,
        item,
        _cloud,
        onCopyLink: _copyShareLink,
      );
      if (request != null && mounted) Navigator.pop(context, request);
      return;
    }
    if (_isOffline(entry)) {
      await _openOfflineSpeech();
      return;
    }
    await _pushDetails(
      entry: entry.publication == null ? entry : null,
      loadEntry: entry.publication == null
          ? null
          : () async => _MarketEntry.fromPublication(
              await _cloud.skillMarketDetail(entry.id),
              _records,
            ),
    );
  }

  Future<void> _openOfflineSpeech() async {
    final request = await Navigator.of(context).push<ExtensionChatRequest>(
      MaterialPageRoute(
        builder: (_) => ListenableBuilder(
          listenable: _offlineSpeech,
          builder: (context, _) {
            final installed = _offlineSpeech.installed;
            final enabled = _offlineSpeech.enabled;
            final busy = _offlineSpeech.installing || _offlineSpeech.changing;
            final showEnabledStatus = enabled && !widget.canReturnToComposer;
            return _UnifiedDetailPage(
              entry: _offlineSpeechEntry,
              actionLabel: !installed
                  ? _offlineSpeech.error == null
                        ? '安装'
                        : '重试'
                  : showEnabledStatus
                  ? '已启用'
                  : enabled
                  ? '去语音输入'
                  : '启用',
              working: busy,
              onAction: !_offlineSpeech.supported || showEnabledStatus
                  ? null
                  : () async {
                      if (!installed) {
                        await _install(_offlineSpeechEntry);
                      } else if (!enabled) {
                        await _offlineSpeech.setEnabled(true);
                      } else {
                        Navigator.pop(
                          context,
                          const ExtensionChatRequest(
                            {},
                            nativeAction: ExtensionNativeAction.voiceInput,
                          ),
                        );
                      }
                      if (_offlineSpeech.error case final error?
                          when context.mounted) {
                        AppToast.show(context, error);
                      }
                    },
              menuActions: [
                _DetailMenuAction.copyLink(
                  () => _copyShareLink(_offlineSpeechEntry),
                ),
                if (installed)
                  _DetailMenuAction(
                    '卸载',
                    'trash-danger',
                    () => _uninstallOfflineSpeech(context),
                    destructive: true,
                  ),
              ],
            );
          },
        ),
      ),
    );
    if (request != null && mounted) Navigator.pop(context, request);
  }

  Future<void> _uninstallOfflineSpeech(BuildContext detailContext) async {
    final confirmed = await _confirm(
      '卸载离线语音输入？',
      '卸载会移除本机语音识别模型，已有录音和转写文字会保留。你可以重新安装。',
      '卸载',
    );
    if (!confirmed || !detailContext.mounted) return;
    await _offlineSpeech.uninstall(
      voiceInUse: () => SpeechRecognitionService.instance.hasVoiceWork,
    );
    if (!detailContext.mounted) return;
    final error = _offlineSpeech.error;
    if (error != null) {
      AppToast.show(detailContext, error);
    } else if (!_offlineSpeech.installed) {
      AppToast.show(detailContext, '已卸载');
    }
  }

  bool _isCurated(_MarketEntry entry) {
    final record = entry.record;
    final publicationId =
        record?.publicationId ?? record?.source['publication_id']?.toString();
    return record?.source['curated_capability_id'] is String ||
        _publishedSkills.any(
          (item) =>
              item['id'] == publicationId &&
              item['curated_capability_id'] is String,
        );
  }

  Future<_MarketEntry?> _freshDetail(_MarketEntry entry) async {
    if (entry.kind == ExtensionKind.mcp) {
      await _reloadMcp();
      final catalog = entry.catalog;
      if (catalog != null) {
        return _MarketEntry.fromMcp(
          catalog,
          _connections.where((c) => c.catalogId == catalog.id).firstOrNull,
          publicListing: entry.publication != null,
        );
      }
      final connection = _connections
          .where((c) => c.id == entry.id)
          .firstOrNull;
      return connection == null ? null : _MarketEntry.fromMcp(null, connection);
    }
    await _reload();
    if (!mounted) return null;
    if (entry.publication != null) {
      final detail = await _cloud.skillMarketDetail(entry.id);
      return _MarketEntry.fromPublication(detail, _records);
    }
    final record = _records
        .where((r) =>
            r.id == entry.id &&
            r.localOwnerEmail == entry.record?.localOwnerEmail &&
            !r.isDeleted)
        .firstOrNull;
    if (record == null) return null;
    return _MarketEntry.fromRecord(
      record,
      draft: record.origin == 'local'
          ? _draftForRecord(record, _authoringDrafts)
          : null,
    );
  }

  Future<void> _pushDetails({
    _MarketEntry? entry,
    Future<_MarketEntry> Function()? loadEntry,
    bool readOnly = false,
  }) async {
    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (detailContext) {
          Widget build(_MarketEntry item) => _MarketDetailPage(
            cloud: _cloud,
            entry: item,
            readOnly: readOnly,
            prepareInstall: _confirmInstall,
            onInstall: (current) => _install(current, confirm: false),
            onRemove: _remove,
            onEdit: item.editable
                ? (current) => _edit(record: current.record)
                : null,
            onManage: (current) => _mcpForm(current.connection),
            onEnable: (current) => _toggle(current, true),
            onLogin: _login,
            onReconnect: _reconnect,
            syncIssue: _syncIssue,
            onRetrySync: (current) => _retryCapabilitySync(current.record!),
            onViewSyncIssue: _viewSyncIssue,
            onCopyDraftLink: _copyDraftLink,
            onDeleteDraft: _deleteDraft,
            onCopyLink: readOnly ? null : _copyShareLink,
            onCheckUpdate: (current) => current.record?.origin == 'market'
                ? _checkMarketPackageUpdate(current)
                : _import(
                    update: current.record,
                    upload: current.record?.origin == 'upload',
                  ),
            onManageVersions: (current) =>
                _choosePackageVersion(current.record!),
            retainedVersions: () => _cloud.supportsRetainedVersions,
            onPluginConnection: _connectPluginDependency,
            availableConnections: () => _connections,
            readDocuments: _cloud.readInstalledCapabilityDocuments,
            readMcpTools: _cloud.readMcpTools,
            refresh: () => _freshDetail(item),
            onChat: (updated, prompt) {
              Navigator.pop(detailContext);
              _chat(updated, prompt);
            },
          );
          return entry != null
              ? build(entry)
              : _MarketDetailLoader(load: loadEntry!, builder: build);
        },
      ),
    );
  }

  Future<void> _checkMarketPackageUpdate(_MarketEntry entry) async {
    final record = entry.record!;
    final session = _cloud.emailSessionRevision.value;
    bool active() => mounted && session == _cloud.emailSessionRevision.value;
    if (_busyIds.contains(entry.id)) return;
    setState(() => _busyIds.add(entry.id));
    try {
      final publicationId =
          record.publicationId ?? record.source['publication_id']?.toString();
      if (publicationId == null || publicationId.isEmpty) {
        throw StateError('安装记录缺少市场来源，当前版本已保留');
      }
      final publication = _isCurated(entry)
          ? await _cloud.checkOfficialMarketUpdate(publicationId)
          : await _cloud.skillMarketDetail(publicationId);
      if (!active()) return;
      final latestVersion = publication['current_version_id']?.toString() ?? '';
      final revision = publication['publication_revision'];
      if (latestVersion.isEmpty || revision is! int || revision < 1) {
        throw const FormatException('市场版本信息不完整，当前版本已保留');
      }
      if (latestVersion == record.currentVersionId) {
        if (mounted) AppToast.show(context, '当前已是最新版本');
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
            '已找到 $label。新工作将使用新版本，正在进行的工作继续使用已绑定版本。',
            '安装更新',
          ) || !active()) {
        return;
      }
      await _cloud.installMarketSkill(
        publicationId,
        revision,
        expectedInstallation: record,
      );
      if (!active()) return;
      await _reload();
      if (active()) AppToast.show(context, '$label 已安装');
    } catch (error) {
      if (active()) AppToast.show(context, '检查更新失败：$error');
    } finally {
      if (mounted) setState(() => _busyIds.remove(entry.id));
    }
  }

  Future<void> _choosePackageVersion(CapabilityRecord record) async {
    final session = _cloud.emailSessionRevision.value;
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
    if (!mounted || session != _cloud.emailSessionRevision.value) return;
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
      await showMarketMcpConnection(
        context,
        cloud: _cloud,
        connection: existing,
        initialUrl: url,
        initialName: component['name']?.toString(),
      );
      if (mounted) await _reloadMcp();
    } catch (error) {
      if (mounted) AppToast.show(context, '连接设置未完成：$error');
    }
  }

  String get _label => _kind == ExtensionKind.skill ? '技能' : '插件';

  bool _isOffline(_MarketEntry entry) => identical(entry, _offlineSpeechEntry);

  Widget _marketSwitch(_MarketEntry entry) {
    final enabled =
        entry.builtIn ||
        (_isOffline(entry)
            ? _offlineSpeech.enabled
            : entry.connection?.enabled ?? entry.record?.enabled == true);
    final busy =
        _busyIds.contains(entry.id) ||
        (_isOffline(entry) && _offlineSpeech.changing);
    final busyOrReadOnly = busy || entry.builtIn;
    final toggle = Transform.scale(
      scale: .77,
      alignment: Alignment.centerRight,
      transformHitTests: false,
      child: Switch(
        value: enabled,
        onChanged: busyOrReadOnly ? null : (value) => _toggle(entry, value),
        thumbColor: const WidgetStatePropertyAll(Colors.white),
        trackColor: WidgetStatePropertyAll(
          enabled
              ? entry.builtIn
                    ? const Color(0xFF839BC0)
                    : const Color(0xFF217AFF)
              : const Color(0xFFD4D8DE),
        ),
        trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
        materialTapTargetSize: MaterialTapTargetSize.padded,
      ),
    );
    return entry.builtIn
        ? Semantics(
            label: '${entry.name}，已开启，不可关闭',
            enabled: false,
            toggled: true,
            excludeSemantics: true,
            child: toggle,
          )
        : Semantics(label: '启用${entry.name}', child: toggle);
  }

  Future<void> _toggle(_MarketEntry entry, bool enabled) async {
    if (_isOffline(entry)) {
      await _offlineSpeech.setEnabled(enabled);
      if (_offlineSpeech.error case final error? when mounted) {
        AppToast.show(context, error);
      }
      return;
    }
    if (_busyIds.contains(entry.id)) return;
    final session = _cloud.emailSessionRevision.value;
    setState(() => _busyIds.add(entry.id));
    try {
      if (entry.connection case final connection?) {
        try {
          await _cloud.setMcpEnabled(connection, enabled);
        } finally {
          if (mounted && session == _cloud.emailSessionRevision.value) {
            await _reloadMcp();
          }
        }
      } else if (entry.record case final record?) {
        await _cloud.manageInstallation(record, enabled: enabled);
        if (mounted && session == _cloud.emailSessionRevision.value) await _reload();
      }
    } catch (_) {
      if (mounted && session == _cloud.emailSessionRevision.value) {
        AppToast.show(context, '开关未保存，请确认当前状态后重试。');
      }
    } finally {
      if (mounted) setState(() => _busyIds.remove(entry.id));
    }
  }

  Widget _installAction(
    _MarketEntry entry, {
    required bool busy,
    String? error,
  }) {
    final offline = _isOffline(entry);
    final installed = offline ? _offlineSpeech.installed : entry.installed;
    if (installed && !busy && error == null) {
      return const Padding(
        padding: EdgeInsets.symmetric(horizontal: 8),
        child: Text('已安装', style: TextStyle(color: marketMuted, fontSize: 13)),
      );
    }
    return OutlinedButton(
      style: OutlinedButton.styleFrom(
        foregroundColor: marketInk,
        minimumSize: const Size(58, 36),
        tapTargetSize: MaterialTapTargetSize.padded,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        side: const BorderSide(color: Color(0xFF8E8E8E)),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
      onPressed: busy ? null : () => _install(entry, confirm: error == null),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (busy) ...[
            const SizedBox.square(
              dimension: 13,
              child: CircularProgressIndicator(
                strokeWidth: 1.5,
                valueColor: AlwaysStoppedAnimation<Color>(marketMuted),
              ),
            ),
            const SizedBox(width: 5),
          ],
          Text(
            busy
                ? '安装中'
                : error == null
                ? '安装'
                : '重试',
            style: const TextStyle(fontSize: 13),
          ),
        ],
      ),
    );
  }

  static const _summaryStyle = TextStyle(
    fontSize: 13,
    height: 1.3,
    color: marketMuted,
  );
  static const _entryIconSize = 40.0;
  static const _entryIconGap = 12.0;
  static const _entryTextInset = _entryIconSize + _entryIconGap;
  static const _entryActionGap = 8.0;

  Widget _syncAction(String label, VoidCallback? action) => marketButton(
    label,
    action,
    radius: 8,
    fontSize: 13,
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
  );

  Widget _row(
    _MarketEntry entry, {
    required bool inMarket,
    required double actionWidth,
    required double cellWidth,
  }) {
    final offline = _isOffline(entry);
    final busy =
        _busyIds.contains(_installKey(entry)) ||
        (offline && _offlineSpeech.installing);
    final error = busy
        ? null
        : offline
        ? (_offlineSpeech.installed ? null : _offlineSpeech.error)
        : _installErrors[_installKey(entry)] ??
              (inMarket &&
                      entry.connection?.status == McpInstallationState.failed
                  ? '连接失败，请检查网络后重试。'
                  : null);
    final record = entry.record;
    final draft = entry.draft;
    final draftOnly = draft != null && record == null;
    final pending = !inMarket && entry.awaitingSync;
    final issue = pending ? _syncIssue(entry) : null;
    final editPending = pending && entry.hasNewerDraft;
    final canRetry = issue?.canRetry != false;
    final Widget action;
    if (draftOnly || editPending) {
      final edit = _syncAction(
        '继续编辑',
        busy ? null : () => _edit(draft: draft, record: record),
      );
      action = draftOnly
          ? Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _DetailMenu(busy: busy, actions: _draftActions(draft)),
                Flexible(child: edit),
              ],
            )
          : edit;
    } else if (pending) {
      action = _syncAction(
        busy
            ? '同步中'
            : canRetry
            ? '重试'
            : '查看问题',
        busy
            ? null
            : canRetry
            ? () => _retryCapabilitySync(record!)
            : () => _viewSyncIssue(entry, issue!),
      );
    } else if (entry.builtIn ||
        (offline && _offlineSpeech.installed) ||
        (!inMarket &&
            (record != null ||
                (_cloud.supportsMcpVisibility &&
                    entry.connection?.revision != null &&
                    entry.connection?.isReady == true)))) {
      action = _marketSwitch(entry);
    } else {
      action = inMarket
          ? _installAction(entry, busy: busy, error: error)
          : IconButton(
              tooltip: '查看 ${entry.name} 详情',
              onPressed: () => _open(entry),
              icon: const Icon(Icons.chevron_right, size: 20),
            );
    }
    final problem = busy
        ? null
        : issue?.message ?? error ?? (draftOnly ? _draftIssue(draft)?.message : null);
    final connectionStatus = !inMarket && entry.connection != null
        ? (entry.connectionReady ? '已连接' : '待连接')
        : null;
    final wideAction = draftOnly || pending || !inMarket && problem != null;
    final trailingWidth = wideAction
        ? math.max(actionWidth, math.min(cellWidth * .45, 172.0))
        : actionWidth;
    final title = Text(
      entry.name,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
    );
    final summary = Text(
      entry.description,
      maxLines: 1,
      softWrap: false,
      overflow: TextOverflow.ellipsis,
      style: _summaryStyle,
    );
    final showProblemInline = !inMarket && problem != null;
    return Container(
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: Color(0xFFF0F0F0))),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 71),
            child: Row(
              children: [
                Expanded(
                  child: InkWell(
                    onTap: draftOnly
                        ? () => _edit(draft: draft)
                        : () => _open(entry),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      child: Row(
                        children: [
                          SkillPresentationIcon(
                            entry.presentation,
                            size: _entryIconSize,
                            defaultAsset: entry.defaultIcon,
                          ),
                          const SizedBox(width: _entryIconGap),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                title,
                                const SizedBox(height: 3),
                                if (inMarket)
                                  FittedBox(
                                    fit: BoxFit.scaleDown,
                                    alignment: Alignment.centerLeft,
                                    child: summary,
                                  )
                                else
                                  summary,
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: _entryActionGap),
                SizedBox(
                  width: trailingWidth,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      action,
                      if (connectionStatus != null)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Text(
                            connectionStatus,
                            style: const TextStyle(fontSize: 12, color: marketMuted),
                          ),
                        ),
                      if (showProblemInline)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Semantics(
                            liveRegion: true,
                            child: Text(
                              problem,
                              textAlign: TextAlign.end,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 12,
                                color: Color(0xFFB3261E),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          if (inMarket && (entry.connection != null || error != null))
            Padding(
              padding: const EdgeInsets.only(left: _entryTextInset, bottom: 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (entry.connection != null)
                    Text(
                      entry.connectionReady ? '已连接' : '待连接',
                      style: const TextStyle(fontSize: 12, color: marketMuted),
                    ),
                  if (inMarket && error != null)
                    Semantics(
                      liveRegion: true,
                      child: Text(
                        error,
                        style: const TextStyle(
                          fontSize: 12,
                          color: Color(0xFFB3261E),
                        ),
                      ),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _list(
    List<_MarketEntry> entries, {
    required bool inMarket,
  }) => LayoutBuilder(
    builder: (context, constraints) {
      const gap = 18.0;
      final scaler = MediaQuery.textScalerOf(context);
      double textWidth(String text, TextStyle style) =>
          TextPainter.computeWidth(
            text: TextSpan(
              text: text,
              style: DefaultTextStyle.of(context).style.merge(style),
            ),
            textDirection: Directionality.of(context),
            textScaler: scaler,
            maxLines: 1,
          );
      // Reserve the pending button width before installation changes the row.
      final actionWidth = math.max(60.0, textWidth('安装中', _summaryStyle) + 39);
      final widestSummary = entries.fold<double>(
        0,
        (widest, entry) =>
            math.max(widest, textWidth(entry.description, _summaryStyle)),
      );
      final minimumCellWidth =
          _entryTextInset + _entryActionGap + widestSummary + actionWidth;
      final twoColumns = MarketGrid.usesTwoColumns(
        context,
        constraints.maxWidth,
        inMarket
            ? math.max(MarketGrid.defaultMinTwoColumnWidth, 2 * minimumCellWidth + gap)
            : MarketGrid.defaultMinTwoColumnWidth,
      );
      final cellWidth = twoColumns
          ? (constraints.maxWidth - gap) / 2
          : constraints.maxWidth;
      final rows = [
        for (final entry in entries)
          KeyedSubtree(
            key: entry.draft != null && entry.record == null
                ? ValueKey(('draft', entry.id))
                : ValueKey(entry.id),
            child: _row(
              entry,
              inMarket: inMarket,
              actionWidth: actionWidth,
              cellWidth: cellWidth,
            ),
          ),
      ];
      if (!twoColumns) return Column(children: rows);
      return Table(
        columnWidths: {1: FixedColumnWidth(gap)},
        defaultVerticalAlignment: TableCellVerticalAlignment.intrinsicHeight,
        children: [
          for (var index = 0; index < rows.length; index += 2)
            TableRow(
              children: [
                rows[index],
                const SizedBox.shrink(),
                if (index + 1 < rows.length)
                  rows[index + 1]
                else
                  const SizedBox.shrink(),
              ],
            ),
        ],
      );
    },
  );

  Widget _skeleton() => Semantics(
    label: '正在加载',
    child: ExcludeSemantics(
      child: MarketGrid(
        children: List.generate(4, (_) => const _MarketRowSkeleton()),
      ),
    ),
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

  Widget _tabContent() {
    if (_searchPending) return _skeleton();
    if (_scope == _MarketScope.mine) return _ownedContent();
    if (_officialSelected) {
      final entries = _matching([
        for (final item
            in _kind == ExtensionKind.plugin ? _builtinPlugins : _builtinSkills)
          item.entry,
        if (_kind == ExtensionKind.plugin && _offlineSpeech.supported)
          _offlineSpeechEntry,
      ]);
      if (_kind == ExtensionKind.plugin &&
          AgentPlatformPage.matchesSearch(_searchQuery)) {
        return Column(children: [
          if (entries.isNotEmpty) _list(entries, inMarket: true),
          ListTile(
            title: const Text('Agent 系统组件'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
              builder: (_) => AgentPlatformPage(cloud: _cloud),
            )),
          ),
        ]);
      }
      return entries.isEmpty ? _noMatch() : _list(entries, inMarket: true);
    }
    return _publicContent();
  }

  Widget _ownedContent() {
    final installed = !_personalSelected;
    final entries = _matching(installed ? _installed : _personalEntries);
    final loading = _loading || _kind == ExtensionKind.plugin && _loadingMcp;
    if (entries.isNotEmpty) return _list(entries, inMarket: false);
    if (loading) return _skeleton();
    final failure =
        _recordsError ?? (_kind == ExtensionKind.plugin ? _mcpError : null);
    if (failure != null) {
      final requiresLogin =
          failure is StateError && failure.message == '请先登录个人账号';
      if (requiresLogin) {
        return marketEmptyState(
          title: '登录后查看$_label',
          message: '登录后可以查看已安装和自己创建的$_label。',
        );
      }
      return marketError('暂时无法加载$_label，请重试。', () async {
        _cloud.invalidateMarketCache('connections');
        await Future.wait([
          _reload(),
          if (_kind == ExtensionKind.plugin) _reloadMcp(),
        ]);
      });
    }
    if (_searchQuery.isNotEmpty) return _noMatch();
    return marketEmptyState(
      title: installed ? '还没有安装$_label' : '还没有个人$_label',
      message: installed ? '从市场安装的$_label会出现在这里。' : '点击右上角「添加」，导入或创建$_label。',
    );
  }

  Widget _publicContent() {
    final plugin = _kind == ExtensionKind.plugin;
    final publicEntries = _publicEntries;
    final entries = _matching(publicEntries);
    final failed = _skillsError != null || plugin && _catalogError != null;
    final loading = _loadingSkills || plugin && _loadingCatalog;
    if (entries.isNotEmpty) return _list(entries, inMarket: true);
    if (loading && publicEntries.isEmpty) return _skeleton();
    if (failed && publicEntries.isEmpty) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 24),
          const Icon(Icons.wifi_off, size: 24),
          marketEmpty(
            '暂时无法加载市场',
            '请检查网络后重试。',
            action: '重试',
            onAction: _refreshMarket,
          ),
        ],
      );
    }
    if (_searchQuery.isNotEmpty) return _noMatch();
    return marketEmptyState(title: '市场里还没有$_label', message: '有新的公开作品时会出现在这里。');
  }

  Future<void> _deleteDraft(CapabilityDraft draft) async {
    final session = _cloud.emailSessionRevision.value;
    bool active() => mounted && session == _cloud.emailSessionRevision.value;
    if (_busyIds.contains(draft.id)) return;
    if (!await _confirm('删除草稿？', '仅删除这份未发布的编辑内容，公开作品和已安装插件会保留。', '删除草稿'))
      return;
    if (!active() || _busyIds.contains(draft.id)) return;
    try {
      setState(() => _busyIds.add(draft.id));
      await CapabilityStore.instance.deleteAuthoringDraft(draft);
      if (!active()) return;
      await _reload(localOnly: true);
      if (!active()) return;
      AppToast.show(context, '草稿已删除');
      if (draft.cloudOwnerEmail != null && await _cloud.hasEmailSession && active()) {
        try {
          await _cloud.syncDraftDeletion(draft);
        } catch (_) {
          if (active()) AppToast.show(context, '本机草稿已删除，云端删除待同步');
        }
      }
    } catch (error) {
      if (active()) AppToast.show(context, '删除未完成：$error');
    } finally {
      if (mounted) setState(() => _busyIds.remove(draft.id));
    }
  }

  List<_DetailMenuAction> _draftActions(CapabilityDraft draft) => [
    _DetailMenuAction.copyLink(() => _copyDraftLink(draft)),
    _DetailMenuAction(
      '删除草稿',
      'trash-danger',
      () => _deleteDraft(draft),
      destructive: true,
    ),
  ];

  Future<void> _copyDraftLink(CapabilityDraft draft) async {
    final url = await _cloud.shareCapabilityDraft(draft);
    if (!mounted) return;
    await Clipboard.setData(ClipboardData(text: url.toString()));
    if (mounted) AppToast.show(context, '已复制链接');
  }

  Widget _searchField() => TextField(
    controller: _search,
    focusNode: _searchFocus,
    autofocus: false,
    onTapOutside: (_) =>
        _searchFocus.unfocus(disposition: UnfocusDisposition.scope),
    decoration: InputDecoration(
      hintText: '搜索$_label',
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

  Widget _kindSwitch(double width) => marketSegmentedSwitch(
    context,
    labels: const ['插件', '技能'],
    selectedIndex: _kind == ExtensionKind.plugin ? 0 : 1,
    width: width,
    onSelected: (index) {
      final kind = index == 0 ? ExtensionKind.plugin : ExtensionKind.skill;
      if (_kind == kind) return;
      _clearSearch();
      setState(() {
        _kind = kind;
        _refreshNotice = null;
      });
      if (kind == ExtensionKind.plugin) {
        if (!_mcpLoaded && _mcpRequest == 0) unawaited(_reloadMcp());
        if (!_catalogLoaded && _catalogRequest == 0)
          unawaited(_reloadCatalog());
      }
    },
  );

  Widget _scopeTabs() => Container(
    decoration: const BoxDecoration(
      border: Border(bottom: BorderSide(color: marketLine)),
    ),
    child: Row(
      children: [
        for (final scope in _MarketScope.values)
          Padding(
            padding: const EdgeInsets.only(right: 24),
            child: _scopeTab(scope),
          ),
      ],
    ),
  );

  Widget _scopeTab(_MarketScope scope) {
    final selected = _scope == scope;
    return Semantics(
      selected: selected,
      button: true,
      child: InkWell(
        splashFactory: NoSplash.splashFactory,
        highlightColor: Colors.transparent,
        splashColor: Colors.transparent,
        onTap: () {
          if (_scope == scope) return;
          _searchFocus.unfocus(disposition: UnfocusDisposition.scope);
          setState(() => _scope = scope);
        },
        child: Container(
          constraints: const BoxConstraints(minHeight: 48),
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(
                color: selected ? marketInk : Colors.transparent,
                width: 2,
              ),
            ),
          ),
          alignment: Alignment.center,
          child: Text(
            scope == _MarketScope.market ? '市场' : '我的',
            style: TextStyle(
              fontSize: 19,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
              color: selected ? marketInk : marketMuted,
            ),
          ),
        ),
      ),
    );
  }

  Widget _categoryStrip() {
    final inMarket = _scope == _MarketScope.market;
    final secondary = inMarket ? _officialSelected : _personalSelected;
    final notice = _refreshNotice;
    return Row(
      children: [
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) => Row(
              children: [
                Expanded(
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        _category(inMarket ? '新品推荐' : '已安装', !secondary, false),
                        const SizedBox(width: 6),
                        _category(
                          inMarket ? '官方内置' : '我的$_label',
                          secondary,
                          true,
                        ),
                      ],
                    ),
                  ),
                ),
                if (inMarket && notice != null && notice.kind == _kind)
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: constraints.maxWidth * .42,
                    ),
                    child: Semantics(
                      liveRegion: true,
                      child: Text(
                        notice.label,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.end,
                        style: TextStyle(fontSize: 12, color: notice.color),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        if (inMarket)
          IconButton(
            tooltip: '刷新',
            onPressed: _refreshingKind != null ? null : _refreshMarket,
            icon: AnimatedRotation(
              turns: _refreshTurns,
              duration: const Duration(milliseconds: 420),
              child: const Icon(Icons.refresh_rounded, size: 24),
            ),
          ),
      ],
    );
  }

  Widget _category(String label, bool selected, bool secondary) => Semantics(
    selected: selected,
    child: TextButton(
      style: TextButton.styleFrom(
        foregroundColor: selected ? marketInk : marketMuted,
        backgroundColor: selected
            ? const Color(0xFFF0F0F0)
            : Colors.transparent,
        minimumSize: const Size(0, 30),
        tapTargetSize: MaterialTapTargetSize.padded,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        shape: const StadiumBorder(),
      ),
      onPressed: () {
        _searchFocus.unfocus(disposition: UnfocusDisposition.scope);
        setState(() {
          if (_scope == _MarketScope.market) {
            _officialSelected = secondary;
          } else {
            _personalSelected = secondary;
          }
        });
      },
      child: Text(
        label,
        style: TextStyle(
          fontSize: 14,
          fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
        ),
      ),
    ),
  );

  Widget _topBar() => LayoutBuilder(
    builder: (context, constraints) {
      final wide = constraints.maxWidth >= 510;
      final title = Transform.translate(
        offset: const Offset(-10, 0),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              tooltip: '返回',
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints.tightFor(width: 48, height: 48),
              onPressed: () => Navigator.maybePop(context),
              icon: marketIcon('back', size: 22),
            ),
            const Flexible(
              child: Text(
                '插件与技能',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 21, fontWeight: FontWeight.w700),
              ),
            ),
          ],
        ),
      );
      final add = FilledButton(
        style: FilledButton.styleFrom(
          backgroundColor: const Color(0xFF151515),
          foregroundColor: Colors.white,
          minimumSize: Size(wide ? 78 : 64, 40),
          padding: const EdgeInsets.symmetric(horizontal: 14),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
        ),
        onPressed: () => _edit(),
        child: const Text('添加', style: TextStyle(fontSize: 16)),
      );
      if (wide) {
        return SizedBox(
          height: 52,
          child: Stack(
            alignment: Alignment.center,
            children: [
              Align(alignment: Alignment.centerLeft, child: title),
              _kindSwitch(148),
              Align(alignment: Alignment.centerRight, child: add),
            ],
          ),
        );
      }
      final narrow =
          constraints.maxWidth < 340 ||
          MediaQuery.textScalerOf(context).scale(21) > 27;
      if (narrow) {
        return Column(
          children: [
            Row(
              children: [
                Expanded(child: title),
                add,
              ],
            ),
            _kindSwitch(148),
          ],
        );
      }
      return Row(
        children: [
          Expanded(child: title),
          _kindSwitch(108),
          const SizedBox(width: 12),
          add,
        ],
      );
    },
  );

  @override
  Widget build(BuildContext context) {
    if (widget.initialInstalled && widget.initialKind == ExtensionKind.mcp) {
      // Personal connections and installed catalog connections share this view.
      return Scaffold(
        appBar: AppBar(title: const Text('MCP 连接')),
        body: SafeArea(child: ListView(padding: const EdgeInsets.all(16), children: [
          ListTile(title: const Text('添加连接'), trailing: const Icon(Icons.add),
            onTap: () => _mcpForm()),
          if (_loadingMcp) _skeleton()
          else if (_mcpError != null)
            ListTile(title: const Text('暂时无法读取当前账号的连接'), trailing: TextButton(onPressed: _reloadMcp, child: const Text('重试')))
          else if (_connections.isEmpty)
            const ListTile(title: Text('当前账号没有 MCP 连接'))
          else _list([for (final entry in _entries) if (entry.connection != null) entry], inMarket: false),
        ])),
      );
    }
    return Theme(
    data: marketTheme(context),
    child: MarketInputFocusScope(
      child: MarketFrame(
        children: [
          _topBar(),
          const SizedBox(height: 8),
          _scopeTabs(),
          const SizedBox(height: 12),
          _searchField(),
          const SizedBox(height: 8),
          _categoryStrip(),
          const SizedBox(height: 10),
          _tabContent(),
        ],
      ),
    ),
    );
  }
}

enum _MarketScope { market, mine }

class _MarketDetailLoader extends StatefulWidget {
  const _MarketDetailLoader({required this.load, required this.builder});

  final Future<_MarketEntry> Function() load;
  final Widget Function(_MarketEntry) builder;

  @override
  State<_MarketDetailLoader> createState() => _MarketDetailLoaderState();
}

class _MarketDetailLoaderState extends State<_MarketDetailLoader> {
  late Future<_MarketEntry> _entry = widget.load();

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: _entry,
    builder: (context, snapshot) {
      if (snapshot.connectionState == ConnectionState.done &&
          snapshot.hasData) {
        return widget.builder(snapshot.data!);
      }
      return Theme(
        data: marketTheme(context),
        child: MarketFrame(
          children: [
            Align(
              alignment: Alignment.centerLeft,
              child: IconButton(
                tooltip: '返回',
                onPressed: () => Navigator.maybePop(context),
                icon: marketIcon('back', size: 20),
              ),
            ),
            const SizedBox(height: 12),
            if (snapshot.connectionState == ConnectionState.done &&
                snapshot.hasError)
              marketEmpty(
                '暂时无法加载详情',
                '请检查网络后重试。',
                action: '重试',
                onAction: () => setState(() => _entry = widget.load()),
              )
            else
              const Column(
                children: [
                  _MarketRowSkeleton(),
                  SizedBox(height: 20),
                  _MarketRowSkeleton(),
                ],
              ),
          ],
        ),
      );
    },
  );
}

class _MarketRowSkeleton extends StatelessWidget {
  const _MarketRowSkeleton();

  static Widget block(double height, {double? width}) => Container(
    width: width,
    height: height,
    decoration: BoxDecoration(
      color: const Color(0xFFE5E5E5),
      borderRadius: BorderRadius.circular(height > 20 ? 9 : 4),
    ),
  );

  @override
  Widget build(BuildContext context) => Container(
    height: 70,
    decoration: const BoxDecoration(
      border: Border(bottom: BorderSide(color: Color(0xFFF0F0F0))),
    ),
    child: Row(
      children: [
        block(40, width: 40),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              FractionallySizedBox(widthFactor: .82, child: block(12)),
              const SizedBox(height: 6),
              FractionallySizedBox(widthFactor: .53, child: block(9)),
            ],
          ),
        ),
        const SizedBox(width: 16),
        block(24, width: 48),
      ],
    ),
  );
}
