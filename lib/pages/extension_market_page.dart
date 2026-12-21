import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' as ui show ImmutableBuffer, ImageDescriptor;

import 'package:app_links/app_links.dart';
import 'package:pi_resources/context_compression.dart';
import 'package:pi_resources/memory.dart';
import 'package:pi_resources/app_actions.dart';
import 'package:pi_resources/note_actions.dart';
import 'package:pi_resources/note_study_skill.dart';
import 'package:pi_resources/note_templates.dart' show NoteTemplate;
import 'package:pi_resources/skill_reference.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:url_launcher/url_launcher.dart';
import 'package:yaml/yaml.dart';

import '../widgets/pi_settings_ui.dart';
import '../widgets/pi_page.dart';
import '../features/capabilities/data/capability_cloud_sync.dart';
import '../features/capabilities/data/capability_models.dart';
import '../features/capabilities/data/capability_store.dart';
import '../features/capabilities/presentation/market_authoring_ui.dart';
import '../features/capabilities/presentation/market_ui.dart';
import '../widgets/learning_controls.dart';
import '../widgets/horizontal_fade_text.dart';
import '../widgets/learning_glyph.dart';
import '../features/capabilities/presentation/market_search.dart';
import '../features/capabilities/presentation/market_skill_editor.dart';
import '../features/capabilities/presentation/skill_presentation.dart';
import '../services/online_book_search.dart';
import '../services/reading_companion_preferences.dart';
import '../services/offline_speech_plugin.dart';
import '../services/speech_recognition_service.dart';
import '../widgets/app_toast.dart';
import '../widgets/pi_press_theme.dart';
import '../widgets/pi_mascot.dart';
import '../widgets/pi_activity.dart';
import 'agent_platform_page.dart';

part 'extension_market_details.dart';
part 'extension_market_contents.dart';
part 'extension_market_dialogs.dart';
part 'extension_market_connect.dart';
part 'extension_market_auth_ui.dart';
part 'extension_market_edit.dart';
part 'extension_market_publish.dart';
part 'extension_market_reviews.dart';
part 'extension_market_ui_permissions.dart';
part 'extension_market_skill_document.dart';
part 'extension_market_skill_files.dart';
part 'extension_market_forms.dart';
part 'extension_market_builtins.dart';
part 'official_tool_management.dart';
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

bool _matchesSavedVersion(CapabilityDraft draft, CapabilityRecord record) {
  final version = record.currentVersion;
  if (version == null ||
      draft.kind != record.kind ||
      draft.syncIssue != DraftSyncIssue.none ||
      draft.content != version.content ||
      !mapEquals(draft.files, version.files)) {
    return false;
  }
  final metadata = draft.copyWith(content: '', files: const {});
  return skillDraftFingerprint(metadata) ==
      skillDraftFingerprint(
        metadata.copyWith(
          name: record.name,
          description: record.description,
          presentation: record.presentation,
        ),
      );
}

enum ExtensionNativeAction {
  drawing,
  notes,
  library,
  voiceInput,
  readingExample,
}

class ExtensionChatRequest {
  const ExtensionChatRequest(
    this.selection, {
    this.prompt = '',
    this.nativeAction,
    this.startNewChat = false,
  });
  final Map<String, Object?> selection;
  final String prompt;
  final ExtensionNativeAction? nativeAction;
  final bool startNewChat;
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
    this.appearance = const {},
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
  final Map<String, dynamic> appearance;
  String get appearanceId =>
      '${builtIn ? 'builtin' : record?.origin ?? 'connection'}:${kind.name}:${record?.id ?? id}';

  _MarketEntry styled(Map<String, dynamic>? changes) {
    if (changes == null || changes.isEmpty) return this;
    return _MarketEntry(
      id: id,
      kind: kind,
      author: author,
      url: url,
      projectLabel: projectLabel,
      displayVersion: displayVersion,
      artworkCatalogId: artworkCatalogId,
      name: _marketField(changes['title']) ?? name,
      description: _marketField(changes['short_description']) ?? description,
      introduction: introduction,
      record: record,
      draft: draft,
      catalog: catalog,
      connection: connection,
      examples: examples,
      category: category,
      aliases: [...aliases, name],
      keywords: keywords,
      capabilities: capabilities,
      publication: publication,
      builtIn: builtIn,
      appearance: changes,
    );
  }

  String get defaultIcon => switch (kind) {
    ExtensionKind.skill => 'file-text',
    ExtensionKind.plugin when draft?.creationMode == 'mcp' => 'mcp',
    ExtensionKind.plugin => 'extension',
    ExtensionKind.mcp => 'mcp',
  };
  Map<String, dynamic> get presentation => {
    ..._originalPresentation,
    ...appearance,
  };
  Map<String, dynamic> get _originalPresentation {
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
  String get menuKey => builtIn
      ? 'builtin:$id'
      : connection != null
      ? 'mcp:${connection!.id}'
      : 'cap:${record!.id}';

  bool get installed => record != null || connection?.hasConnected == true;
  bool get awaitingSync =>
      record != null && record!.syncState != CapabilitySyncState.synced;
  bool get hasNewerDraft =>
      draft != null &&
      record != null &&
      draft!.updatedAt.isAfter(record!.updatedAt);
  String? get accountConnector => catalog?.id ?? connection?.catalogId;

  bool get needsMcpConnection =>
      kind == ExtensionKind.mcp &&
      catalog?.status != McpInstallationState.unsupported &&
      !connectionReady &&
      connection?.enabled != false;
  bool get connectionReady => connection?.isUsable == true;
  static bool isPersonalRecord(CapabilityRecord record) =>
      record.origin != 'market';
  static bool isPersonalConnection(McpConnectionRecord connection) =>
      connection.catalogId == null;

  bool get personal =>
      (record != null && isPersonalRecord(record!)) ||
      (connection != null && isPersonalConnection(connection!));
  bool get editable => publication == null && record?.origin == 'local';
  String get removalLabel => connection != null && (personal || !installed)
      ? '移除连接'
      : editable
      ? '删除'
      : '卸载';
  String? get detailIntroduction {
    final published = record == null ? publication : null;
    if (appearance.containsKey('introduction'))
      return _marketField(appearance['introduction']);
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
      final original = _marketField(raw);
      if (original == null) continue;
      final content = _marketField(
        marketTaskCopy(original)?.introduction ?? original,
      );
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
      description: marketIntro(
        draft.description,
        shortDescription: draft.presentation['short_description'],
      ),
      introduction: draft.description,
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
      description: marketRecordIntro(record),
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
          : marketIntro(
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
      description: marketMcpIntro(connection, catalog),
      kind: ExtensionKind.mcp,
      catalog: catalog,
      connection: connection,
      author: isGithub
          ? 'GitHub'
          : _marketField(data['display_developer']) ??
                Uri.tryParse(
                  catalog?.repository ?? '',
                )?.pathSegments.firstOrNull ??
                (catalog == null
                    ? Uri.tryParse(connection?.url ?? '')?.host ?? ''
                    : ''),
      url: catalog?.repository ?? _marketField(data['project_url']),
      displayVersion: _marketField(data['display_version']),
      projectLabel: isGithub
          ? 'GitHub MCP Server'
          : _marketField(data['project_label']),
      examples: isGithub ? _githubExamples : _marketExamples(data['examples']),
      introduction: isGithub
          ? '把课程仓库的地址和要解决的问题发给 π。这个连接只读访问已获授权的内容，不能代你提交作业。\n\n'
                '先在下方核对工具清单。例如，有文件读取权限时，可以请 π 从项目说明里整理实验步骤。有提交记录读取权限时，可以按日期回顾小组改动。'
          : null,
      category: 'MCP 连接器',
      aliases: const ['MCP', 'MCP连接器', '连接器'],
      keywords: catalog?.keywords ?? const [],
    );
  }
}

String? _marketField(Object? value) {
  final text = value is String ? value.trim() : '';
  return text.isEmpty ? null : text;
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
    this.resumedLogin,
    super.key,
  });
  final ExtensionKind initialKind;
  final bool initialOfficial;
  final bool initialInstalled;
  final bool canReturnToComposer;
  final CapabilityCloudSync? cloud;
  final CapabilityShareLink? shareLink;
  final PendingMcpLogin? resumedLogin;
  @override
  State<ExtensionMarketPage> createState() => _ExtensionMarketPageState();
}

class _ExtensionMarketPageState extends State<ExtensionMarketPage> {
  final _search = TextEditingController();
  final _searchFocus = FocusNode(debugLabel: 'extension market search');
  late final _cloud = widget.cloud ?? CapabilityCloudSync.instance;
  final _offlineSpeech = OfflineSpeechPlugin.instance;
  List<CapabilityRecord> _records = [];
  Map<String, Map<String, dynamic>> _appearance = {};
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
  final _scroll = ScrollController();
  _MarketGroup? _fullGroup;
  double _overviewScroll = 0;
  String _overviewQuery = '';
  ExtensionKind? _refreshingKind;
  int _refreshRequest = 0;
  double _refreshTurns = 0;
  ({ExtensionKind kind, String label, Color color})? _refreshNotice;
  Timer? _refreshNoticeTimer;
  final Map<ExtensionKind, Set<String>> _publishedIds = {};
  Set<String>? _catalogIds;
  bool _loading = true, _loadingMcp = true;
  bool _builtinSettingsFailed = false;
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
    if (widget.initialOfficial ||
        widget.initialInstalled ||
        widget.initialKind == ExtensionKind.mcp) {
      _scope = _MarketScope.mine;
    }
    _search.addListener(_searchChanged);
    _cloud.emailSessionRevision.addListener(_marketAccountChanged);
    _cloud.menuOverrides.addListener(_preferencesChanged);
    _cloud.builtinSkillSettings.addListener(_preferencesChanged);
    _cloud.officialTools.addListener(_preferencesChanged);
    if (_offlineSpeech.supported) {
      _offlineSpeech.addListener(_preferencesChanged);
      unawaited(_offlineSpeech.load());
    }
    _draftChanges = CapabilityStore.instance.draftChanges.listen((_) {
      unawaited(_reloadDrafts());
    });
    _links = AppLinks().uriLinkStream.listen((uri) {
      if (isMarketMcpReturn(uri)) {
        _cloud.invalidateMarketCache('connections');
        unawaited(_reloadMcp());
      }
    }, onError: (_) {});
    // Submit the market's loading frame before starting storage and sync work.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(_reload());
      unawaited(_loadBuiltinSettings());
      if (_kind == ExtensionKind.plugin) {
        if (_mcpRequest == 0 && widget.resumedLogin == null) {
          unawaited(_reloadMcp());
        }
        unawaited(_reloadCatalog());
      }
      unawaited(_reloadSkills());
      if (widget.resumedLogin case final login?
          when login.session == _cloud.emailSessionRevision.value) {
        unawaited(_connect(resumedLogin: login));
      } else if (widget.shareLink case final link?) {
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
    _cloud.menuOverrides.removeListener(_preferencesChanged);
    _cloud.builtinSkillSettings.removeListener(_preferencesChanged);
    _cloud.officialTools.removeListener(_preferencesChanged);
    _offlineSpeech.removeListener(_preferencesChanged);
    _draftChanges?.cancel();
    _links?.cancel();
    _searchDebounce?.cancel();
    _refreshNoticeTimer?.cancel();
    _search.removeListener(_searchChanged);
    _search.dispose();
    _scroll.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  void _preferencesChanged() {
    if (mounted) setState(() {});
  }

  void _marketAccountChanged() {
    if (!mounted) return;
    _refreshNoticeTimer?.cancel();
    setState(() {
      _records = [];
      _busyIds.clear();
      _appearance = {};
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
    unawaited(_loadBuiltinSettings());
    unawaited(_reloadMcp());
    unawaited(_reloadCatalog());
    unawaited(_reloadSkills());
  }

  Future<void> _loadBuiltinSettings() async {
    final session = _cloud.emailSessionRevision.value;
    try {
      if (await _cloud.hasEmailSession &&
          mounted &&
          session == _cloud.emailSessionRevision.value) {
        await _cloud.loadBuiltinSkillSettings();
      }
      if (mounted && session == _cloud.emailSessionRevision.value) {
        setState(() => _builtinSettingsFailed = false);
      }
    } catch (_) {
      if (mounted && session == _cloud.emailSessionRevision.value) {
        setState(() => _builtinSettingsFailed = true);
      }
    }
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
        _loading =
            !_recordsLoaded && !_records.any((record) => !record.isDeleted);
        _recordsError = null;
      });
    try {
      final store = CapabilityStore.instance;
      final owner = await _cloud.capabilityOwnerEmail;
      Future<List<CapabilityRecord>> recordsForOwner() async =>
          (await store.list(includeDeleted: true))
              .where(
                (record) =>
                    !record.isRetired &&
                    record.localOwnerEmail == owner &&
                    (owner != null || record.origin == 'local'),
              )
              .toList();
      await store.retireLegacyDrafts(accountEmail: owner ?? '');
      final local = await recordsForOwner();
      final drafts = await store.authoringDrafts(owner);
      final appearance = await store.marketAppearance(owner);
      if (!mounted || request != _recordsRequest) return;
      setState(() {
        _records = local;
        _appearance = appearance;
        _authoringDrafts = drafts;
        if (localOnly || local.any((record) => !record.isDeleted)) {
          _loading = false;
        }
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
        record.source['curated_capability_id'] != 'conversation-notes' &&
        (record.kind == CapabilityKind.skill) == (_kind == ExtensionKind.skill),
  );
  Iterable<McpConnectionRecord> get _connectionsForKind =>
      _kind == ExtensionKind.skill ? const [] : _connections;

  List<_MarketEntry> get _entries => [
    ..._recordsForKind.map(_MarketEntry.fromRecord),
    ..._connectionsForKind
        .where((c) => c.hasConnected)
        .map(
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
    final removedWorks = {
      for (final record in _records)
        if (record.origin == 'local' && record.isDeleted) record.id: record,
    };
    final drafts = _authoringDrafts
        .where((draft) {
          if ((draft.kind == CapabilityKind.skill) !=
              (_kind == ExtensionKind.skill)) {
            return false;
          }
          final removed = removedWorks[draft.targetCapabilityId ?? draft.id];
          return removed == null || !_matchesSavedVersion(draft, removed);
        })
        .toList(growable: false);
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
              .where(
                (p) =>
                    p['kind'] == 'plugin' &&
                    p['curated_capability_id'] != 'conversation-notes',
              )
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
      if (plugin) {
        _cloud.invalidateMarketCache('catalog');
        _cloud.invalidateMarketCache('connections');
      }
      final publications = _reloadSkills();
      final connections = plugin ? _reloadMcp() : Future<void>.value();
      final catalog = plugin ? _reloadCatalog() : Future<int?>.value(0);
      final publicationCounts = await publications;
      final catalogCount = await catalog;
      await connections;
      if (!mounted ||
          _cloud.emailSessionRevision.value != session ||
          _kind != kind)
        return;
      if (publicationCounts == null ||
          catalogCount == null ||
          (plugin && _mcpError != null)) {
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

  List<_MarketEntry> _matching(Iterable<_MarketEntry> source) {
    final entries = _scope == _MarketScope.mine
        ? source.map((item) => item.styled(_appearance[item.appearanceId]))
        : source;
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

  Future<void> _addTool() async {
    final choice = await _marketDialog<_AddTool>(
      context,
      (_) => ValueListenableBuilder(
        valueListenable: _cloud.builtinSkillSettings,
        builder: (context, settings, _) => _addMenu(
          context,
          canCreate: settings?[createSkillId] != false,
          showCreate: _cloud.toolAvailable(createSkillId),
        ),
      ),
    );
    if (!mounted || choice == null) return;
    switch (choice) {
      case _AddTool.connect:
        await _connect();
      case _AddTool.importTool:
        await _import();
      case _AddTool.create:
        await _startBuiltinChat(context, _builtinById['create-skill']!, _cloud);
    }
  }

  Future<void> _connect({
    String? catalogId,
    BuildContext? detailContext,
    McpConnectionRecord? existing,
    PendingMcpLogin? resumedLogin,
  }) async {
    final session = _cloud.emailSessionRevision.value;
    final key = catalogId ?? existing?.catalogId ?? existing?.id;
    if (key != null) {
      if (_busyIds.contains(key)) return;
      setState(() {
        _busyIds.add(key);
        _installErrors.remove(key);
      });
    }
    final result = await _marketDialog<_ConnectionResult>(
      context,
      (_) => _ConnectDialog(
        cloud: _cloud,
        catalogId: catalogId,
        existing: existing,
        catalog: _catalog,
        resumedLogin: resumedLogin,
        onAttemptFinished: (id, problem) {
          if (!mounted || session != _cloud.emailSessionRevision.value) return;
          setState(() {
            if (problem != null) {
              _installErrors[id] = problem;
            } else {
              _installErrors.remove(id);
            }
          });
        },
      ),
    );
    if (!mounted || session != _cloud.emailSessionRevision.value) return;
    _cloud.invalidateMarketCache('connections');
    await _reloadMcp();
    if (!mounted || session != _cloud.emailSessionRevision.value) return;
    if (key != null) setState(() => _busyIds.remove(key));
    if (result == null) return;
    final connected = _connections.where((c) => c.id == result.id).firstOrNull;
    if (connected == null || !connected.isUsable) {
      AppToast.show(context, '连接状态已变化，请重新检查。');
      return;
    }
    if (detailContext != null) {
      if (!detailContext.mounted ||
          ModalRoute.isCurrentOf(detailContext) != true)
        return;
      Navigator.pop(detailContext);
    }
    if (result.prompt case final prompt?) {
      _chat(_MarketEntry.fromMcp(null, connected), prompt);
      return;
    }
    _clearSearch();
    setState(() {
      _scope = _MarketScope.mine;
      _officialSelected = false;
      _kind = ExtensionKind.plugin;
    });
    _showGroup(
      connected.catalogId == null
          ? _MarketGroup.personal
          : _MarketGroup.installed,
    );
    _search.text = connected.name;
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
        data: PiPressTheme.data(marketTheme(context)),
        child: _PackageImportDialog(
          cloud: _cloud,
          url: url,
          upload: upload,
          skill: update?.kind == CapabilityKind.skill,
          update: update,
        ),
      ),
    );
    if (!mounted) return;
    if (result is CapabilityDraft) await _edit(draft: result);
    if (result is CapabilityShareLink) {
      await _openSharedCapability(result);
      return;
    }
    if (mounted) await _reload(localOnly: true);
    if (!mounted || result is! String || update != null) return;
    final installed = _records.where((r) => r.id == result).firstOrNull;
    if (installed == null) return;
    _clearSearch();
    setState(() {
      _scope = _MarketScope.mine;
      _officialSelected = false;
      _kind = installed.kind == CapabilityKind.skill
          ? ExtensionKind.skill
          : ExtensionKind.plugin;
    });
    await _open(_MarketEntry.fromRecord(installed));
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

  String _installKey(_MarketEntry entry) =>
      entry.catalog?.id ?? entry.connection?.catalogId ?? entry.id;

  CapabilitySyncFailure? _syncIssue(_MarketEntry entry) {
    if (!entry.awaitingSync) return null;
    final record = entry.record!;
    return switch (record.syncState) {
      CapabilitySyncState.conflict => const CapabilitySyncFailure(
        '云端版本已变化',
        canRetry: false,
      ),
      _ =>
        _syncAttemptFailures[(record.id, record.currentVersionId)] ??
            record.syncFailure ??
            _draftIssue(entry.draft),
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
      if (!_cloud.toolAvailable(offlineSpeechId)) return;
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
        if (!mounted || session != _cloud.emailSessionRevision.value) return;
        setState(() {
          _installErrors.remove(_installKey(entry));
          _connections = _connections
              .where((c) => c.id != entry.connection!.id)
              .toList();
        });
        await _reloadMcp();
      } else if (entry.record!.isServerInstallation ||
          entry.record!.cloudRevision > 0) {
        await _cloud.manageInstallation(entry.record!, uninstall: true);
      } else {
        await CapabilityStore.instance.markDeleted(
          entry.record!.id,
          ownerEmail: entry.record!.localOwnerEmail,
        );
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
    await _openEntry(entry);
    if (mounted) await _reload(localOnly: true);
  }

  Future<void> _openEntry(_MarketEntry entry) async {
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
      entry: entry.publication == null
          ? (entry.appearance.isEmpty
                ? entry
                : entry.record != null
                ? _MarketEntry.fromRecord(entry.record!, draft: entry.draft)
                : _MarketEntry.fromMcp(entry.catalog, entry.connection))
          : null,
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
          listenable: Listenable.merge([_offlineSpeech, _cloud.officialTools]),
          builder: (context, _) {
            if (!_cloud.toolAvailable(offlineSpeechId)) {
              return _UnifiedDetailPage(
                entry: _offlineSpeechEntry,
                disabled: true,
              );
            }
            final installed = _offlineSpeech.installed;
            final enabled = _offlineSpeech.enabled;
            final busy = _offlineSpeech.installing || _offlineSpeech.changing;
            final showEnabledStatus = enabled && !widget.canReturnToComposer;
            return _UnifiedDetailPage(
              entry: _offlineSpeechEntry,
              modules: const [
                ('离线语音识别引擎', '由应用内置的 sherpa-onnx 在本机处理录音。'),
                ('中文语音模型', '首次联网下载 Zipformer 模型，在这台设备上启用后可离线使用。'),
                ('语音转文字', '允许使用麦克风后，按住说出课堂问题，核对文字再发送。'),
              ],
              editableCloud: _cloud,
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
        .where(
          (r) =>
              r.id == entry.id &&
              r.localOwnerEmail == entry.record?.localOwnerEmail &&
              !r.isDeleted,
        )
        .firstOrNull;
    if (record == null) return null;
    return _MarketEntry.fromRecord(
      record,
      draft: record.origin == 'local'
          ? _draftForRecord(record, _authoringDrafts)
          : null,
    );
  }

  Future<void> _pushDetailRoute(Route<void> route) async {
    final navigator = Navigator.of(context);
    final market = ModalRoute.of(context);
    final session = _cloud.emailSessionRevision;
    // Tool and document pages can be stacked above the account's detail.
    void closeDetails() {
      if (route.isActive && market != null && market.isActive) {
        navigator.popUntil((current) => current == market);
      }
    }

    session.addListener(closeDetails);
    try {
      await navigator.push(route);
    } finally {
      session.removeListener(closeDetails);
    }
  }

  Future<void> _pushDetails({
    _MarketEntry? entry,
    Future<_MarketEntry> Function()? loadEntry,
    bool readOnly = false,
  }) async {
    await _pushDetailRoute(
      _privateDetailRoute(
        context,
        session: _cloud.emailSessionRevision,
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
            onManage: (current) =>
                _connectEntry(current, detailContext: detailContext),
            onEnable: _enableLegacy,
            onSetVisible: _setVisible,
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
          ) ||
          !active()) {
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
      final session = _cloud.emailSessionRevision.value;
      bool active() => mounted && session == _cloud.emailSessionRevision.value;
      final url = component['url'].toString();
      if (validateMcpServerUrl(url) != null) {
        AppToast.show(context, '请检查插件提供的 MCP 服务地址。');
        return;
      }
      final endpoint = Uri.parse(url);
      final connections = await _cloud.listMcpConnections();
      if (!mounted || !active()) return;
      final matches = connections.where((c) => Uri.tryParse(c.url) == endpoint);
      if (matches.length > 1) {
        AppToast.show(context, '该地址有多个连接，请到「我的」选择需要设置的连接。');
        return;
      }
      final existing = matches.firstOrNull;
      await showMcpAuthorization(
        context,
        cloud: _cloud,
        existing: existing,
        catalogId: existing?.catalogId,
        endpoint: endpoint,
        name: _marketField(component['name']) ?? endpoint.host,
        isCurrent: active,
      );
      if (active()) await _reloadMcp();
    } catch (_) {
      if (mounted) AppToast.show(context, '连接设置未完成，请检查服务地址后重试。');
    }
  }

  bool get _phone => !isLearningTablet(context);
  double get _sectionSize => _phone ? LearningPhone.section : 19;
  String get _label => _kind == ExtensionKind.skill ? '技能' : '插件';

  bool _isOffline(_MarketEntry entry) =>
      entry.id == OfflineSpeechPlugin.id &&
      entry.artworkCatalogId == OfflineSpeechPlugin.id;

  Widget _marketSwitch(_MarketEntry entry) {
    final busy = _busyIds.contains(entry.id);
    if (_isOffline(entry)) {
      return MarketRowSwitch(
        name: entry.name,
        value: _offlineSpeech.enabled,
        onChanged: busy || _offlineSpeech.changing
            ? null
            : (value) async {
                await _offlineSpeech.setEnabled(value);
                if (_offlineSpeech.error case final error? when mounted) {
                  AppToast.show(context, error);
                }
              },
      );
    }
    if (entry.builtIn &&
        _builtinById[entry.id]?.action != _BuiltinAction.chat) {
      return MarketRowSwitch.alwaysOn(name: entry.name);
    }
    if (_builtinSettingsFailed) {
      return marketRowButton('重试', _loadBuiltinSettings);
    }
    final settings = _cloud.builtinSkillSettings.value;
    final overrides = _cloud.menuOverrides.value;
    if (settings == null || overrides == null) {
      return const SizedBox(width: 48, height: 48);
    }
    if (entry.builtIn && !settings.containsKey(entry.id)) {
      return Text(
        '暂不支持',
        style: TextStyle(
          color: marketMuted,
          fontSize: _phone ? LearningPhone.caption : 13,
        ),
      );
    }
    // Only a legacy runtime disablement needs an explicit restore action.
    if ((entry.builtIn && settings[entry.id] == false) ||
        entry.record?.enabled == false ||
        entry.connection?.enabled == false) {
      return marketRowButton('启用', busy ? null : () => _enableLegacy(entry));
    }
    return MarketRowSwitch(
      name: entry.name,
      menuOnly: true,
      value: toolMenuVisible(entry.menuKey, overrides),
      onChanged: busy ? null : (value) => _setVisible(entry, value),
    );
  }

  Future<void> _setVisible(_MarketEntry entry, bool visible) async {
    if (_busyIds.contains(entry.id)) return;
    final session = _cloud.emailSessionRevision.value;
    setState(() => _busyIds.add(entry.id));
    try {
      await _cloud.setToolVisible(entry.menuKey, visible);
      if (mounted &&
          session == _cloud.emailSessionRevision.value &&
          !_cloud.syncsToolMenu) {
        AppToast.show(context, '当前服务暂不支持同步，已仅在本机保存');
      }
    } catch (_) {
      if (mounted && session == _cloud.emailSessionRevision.value) {
        AppToast.show(context, '工具显示设置未保存，请重试');
      }
    } finally {
      if (mounted && session == _cloud.emailSessionRevision.value) {
        setState(() => _busyIds.remove(entry.id));
      }
    }
  }

  Future<void> _enableLegacy(_MarketEntry entry) async {
    if (_busyIds.contains(entry.id)) return;
    final session = _cloud.emailSessionRevision.value;
    setState(() => _busyIds.add(entry.id));
    try {
      if (entry.builtIn) {
        await _cloud.setBuiltinSkillEnabled(entry.id, true);
        if (_cloud.builtinSkillSettings.value?[entry.id] != true) {
          throw StateError('未启用');
        }
      } else if (entry.connection case final connection?) {
        await _cloud.setMcpEnabled(connection, true);
        if (mounted && session == _cloud.emailSessionRevision.value) {
          await _reloadMcp();
        }
      } else if (entry.record case final record?) {
        await _cloud.manageInstallation(record, enabled: true);
        if (mounted && session == _cloud.emailSessionRevision.value) {
          await _reload();
        }
      }
    } catch (_) {
      if (mounted && session == _cloud.emailSessionRevision.value) {
        AppToast.show(context, '未能启用，请稍后重试');
      }
    } finally {
      if (mounted && session == _cloud.emailSessionRevision.value) {
        setState(() => _busyIds.remove(entry.id));
      }
    }
  }

  Future<void> _connectEntry(
    _MarketEntry entry, {
    BuildContext? detailContext,
  }) => _connect(
    catalogId: entry.accountConnector,
    existing: entry.connection,
    detailContext: detailContext,
  );

  Widget _mcpAction(
    _MarketEntry entry, {
    required bool busy,
    required bool failed,
  }) {
    final c = entry.connection;
    final state = switch (c?.status ?? entry.catalog?.status) {
      _ when c?.enabled == false => _McpAction.disabled,
      McpInstallationState.unsupported => _McpAction.unsupported,
      _ when busy => _McpAction.connecting,
      _ when entry.connectionReady => _McpAction.connected,
      McpInstallationState.installing ||
      McpInstallationState.connecting when !failed => _McpAction.connecting,
      _ when entry.installed => _McpAction.reconnect,
      McpInstallationState.failed => _McpAction.retry,
      _ when failed => _McpAction.retry,
      _ => _McpAction.connect,
    };
    return _McpRowButton(
      state: state,
      onPressed: busy || _busyIds.contains(entry.id)
          ? null
          : switch (state) {
              _McpAction.connecting || _McpAction.unsupported => null,
              _McpAction.connected || _McpAction.disabled => () => _open(entry),
              _ => () => _connectEntry(entry),
            },
    );
  }

  Widget _installAction(
    _MarketEntry entry, {
    required bool busy,
    String? error,
  }) {
    final offline = _isOffline(entry);
    final installed = offline ? _offlineSpeech.installed : entry.installed;
    if (installed && !busy && error == null) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Text(
          '已安装',
          style: TextStyle(
            color: marketMuted,
            fontSize: _phone ? LearningPhone.caption : 13,
          ),
        ),
      );
    }
    return marketRowButton(
      busy
          ? '安装中'
          : error == null
          ? '安装'
          : '重试',
      busy ? null : () => _install(entry, confirm: error == null),
      busy: busy,
    );
  }

  Widget _row(_MarketEntry entry, {required bool inMarket}) {
    final offline = _isOffline(entry);
    final disabled =
        (entry.builtIn || offline) && !_cloud.toolAvailable(entry.id);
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
    if (disabled) {
      action = MarketRowSwitch.disabled(name: entry.name);
    } else if (draftOnly || editPending) {
      action = marketRowButton(
        '编辑',
        busy ? null : () => _edit(draft: draft, record: record),
      );
    } else if (pending) {
      action = marketRowButton(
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
        busy: busy,
      );
    } else if (entry.kind == ExtensionKind.mcp) {
      action = !inMarket && entry.connectionReady
          ? _marketSwitch(entry)
          : _mcpAction(entry, busy: busy, failed: error != null);
    } else if (entry.builtIn ||
        (offline && _offlineSpeech.installed) ||
        (!inMarket && record != null)) {
      action = _marketSwitch(entry);
    } else {
      action = inMarket
          ? _installAction(entry, busy: busy, error: error)
          : IconButton(
              tooltip: '查看 ${entry.name} 详情',
              onPressed: () => _open(entry),
              icon: Icon(Icons.chevron_right, size: _phone ? 18 : 20),
            );
    }
    final problem = busy || entry.kind == ExtensionKind.mcp
        ? null
        : issue?.message ??
              error ??
              (draftOnly ? _draftIssue(draft)?.message : null);
    return MarketCatalogRow(
      name: entry.name,
      disabled: disabled,
      description: entry.description,
      icon: Builder(
        builder: (context) => SkillPresentationIcon(
          entry.presentation,
          size: MarketCatalogLayout.of(context).iconSize,
          defaultAsset: entry.defaultIcon,
        ),
      ),
      action: action,
      onTap: draftOnly ? () => _edit(draft: draft) : () => _open(entry),
      onLongPress: draftOnly && !busy ? () => _showDraftActions(draft) : null,
      actionFeedback: !disabled && !inMarket && problem != null
          ? Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: _rowError(problem, inline: true),
            )
          : null,
      footer:
          !disabled &&
              inMarket &&
              error != null &&
              entry.kind != ExtensionKind.mcp
          ? _rowError(error)
          : null,
    );
  }

  Widget _rowError(String text, {bool inline = false}) => Semantics(
    liveRegion: true,
    child: Text(
      text,
      textAlign: inline ? TextAlign.end : TextAlign.start,
      maxLines: inline ? 2 : null,
      overflow: inline ? TextOverflow.ellipsis : null,
      style: const TextStyle(fontSize: 12, color: Color(0xFFB3261E)),
    ),
  );

  Widget _list(List<_MarketEntry> entries, {required bool inMarket}) =>
      MarketCatalogGrid(
        children: [
          for (final entry in entries)
            KeyedSubtree(
              key: entry.draft != null && entry.record == null
                  ? ValueKey(('draft', entry.id))
                  : ValueKey(entry.id),
              child: _row(entry, inMarket: inMarket),
            ),
        ],
      );

  Widget _skeleton() => Semantics(
    label: '正在加载',
    child: ExcludeSemantics(
      child: MarketCatalogGrid(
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

  String _groupTitle(_MarketGroup group) => switch (group) {
    _MarketGroup.personal => '我的$_label',
    _MarketGroup.installed => '已安装',
    _MarketGroup.builtin => '内置$_label',
    _MarketGroup.agent => AgentSystemComponents.title,
  };

  void _showGroup(_MarketGroup? group) {
    _searchFocus.unfocus(disposition: UnfocusDisposition.scope);
    if (group != null) {
      _overviewScroll = _scroll.hasClients ? _scroll.offset : 0;
      _overviewQuery = _search.text;
    }
    if (_scroll.hasClients) _scroll.jumpTo(0);
    setState(() => _fullGroup = group);
    if (group == null) {
      _search.text = _overviewQuery;
      _searchDebounce?.cancel();
      _searchQuery = _overviewQuery.trim();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _scroll.hasClients && _fullGroup == null) {
          _scroll.jumpTo(
            _overviewScroll.clamp(0, _scroll.position.maxScrollExtent),
          );
        }
      });
    }
  }

  List<_MarketEntry> _groupEntries(_MarketGroup group) => _matching(
    switch (group) {
      _MarketGroup.personal => _personalEntries,
      _MarketGroup.installed => _installed,
      _MarketGroup.builtin => [
        for (final item
            in _kind == ExtensionKind.plugin ? _builtinPlugins : _builtinSkills)
          item.entry,
        if (_kind == ExtensionKind.skill)
          _builtinById[noteVisualizationSkillId]!.entry,
        if (_kind == ExtensionKind.plugin && _offlineSpeech.supported)
          _offlineSpeechEntry,
      ],
      _MarketGroup.agent => const <_MarketEntry>[],
    },
  );

  Widget _previewGroup(
    _MarketGroup group, {
    required bool more,
    required double headerHeight,
    required Widget contents,
  }) {
    final targetHeight = math.max(headerHeight, kMinInteractiveDimension);
    final header = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Container(
            height: headerHeight,
            alignment: AlignmentDirectional.centerStart,
            child: Text(
              _groupTitle(group),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: _sectionSize,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ),
        if (more)
          TextButton(
            style: PiPressTheme.buttonStyle(
              TextButton.styleFrom(
                minimumSize: Size(64, targetHeight),
                padding: EdgeInsets.only(bottom: targetHeight - headerHeight),
                foregroundColor: marketMuted,
              ),
            ),
            onPressed: () => _showGroup(group),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '查看全部',
                  style: TextStyle(fontSize: _phone ? LearningPhone.label : 15),
                ),
                Icon(Icons.chevron_right_rounded, size: _phone ? 16 : 18),
              ],
            ),
          ),
      ],
    );
    // Only the visible heading reserves space. Hit-test the list first so a
    // switch, link or row always owns its taps, including at its upper edge.
    return Stack(
      children: [
        header,
        Padding(
          padding: EdgeInsets.only(top: headerHeight),
          child: contents,
        ),
      ],
    );
  }

  Widget _emptyLibrary({bool market = false, double height = 0}) =>
      ConstrainedBox(
        constraints: BoxConstraints(minHeight: math.max(0, height)),
        child: Center(
          child: marketEmptyState(
            compact: _phone,
            leading: PiMascot(
              homeWidth: _phone ? (market ? 70 : 76) : (market ? 82 : 90),
              activity: PiActivity(pose: market ? PiPose.peek : PiPose.box),
            ),
            title: market ? '市场里还没有$_label' : '还没有$_label',
            message: market ? '有新的公开作品时会出现在这里。' : '去市场安装，或点右上角「添加」导入或创建。',
            padding: _phone
                ? const EdgeInsets.only(top: 26, bottom: 40)
                : const EdgeInsets.only(top: 24, bottom: 64),
          ),
        ),
      );

  Widget _mineOverview(int columns, double height) {
    final groups = _officialSelected
        ? [
            _MarketGroup.builtin,
            if (_kind == ExtensionKind.plugin) _MarketGroup.agent,
          ]
        : [_MarketGroup.personal, _MarketGroup.installed];
    final entries = {for (final group in groups) group: _groupEntries(group)};
    final counts = {
      for (final group in groups)
        group: group == _MarketGroup.agent
            ? AgentSystemComponents.count(_searchQuery)
            : entries[group]!.length,
    };
    if (counts.values.every((value) => value == 0)) {
      if (!_officialSelected) {
        if (_loading || _kind == ExtensionKind.plugin && _loadingMcp) {
          return _skeleton();
        }
        final failure =
            _recordsError ?? (_kind == ExtensionKind.plugin ? _mcpError : null);
        if (failure != null) {
          if (failure is StateError && failure.message == '请先登录个人账号') {
            return marketEmptyState(
              compact: _phone,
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
      }
      if (_searchQuery.isNotEmpty) return _noMatch();
    }
    groups.removeWhere((g) => counts[g] == 0);
    if (groups.isEmpty) return _emptyLibrary(height: height);
    final scaler = MediaQuery.textScalerOf(context);
    final layout = MarketCatalogLayout.resolve(context);
    final groupGap = _phone ? 6.0 : 16.0;
    final header = math.max(
      _phone ? 26.0 : kMinInteractiveDimension,
      scaler.scale(_sectionSize) * 1.5 + (_phone ? 0 : 12),
    );
    final row =
        math.max(
          layout.rowHeight,
          23.0 +
              scaler.scale(layout.titleSize) * 1.5 +
              scaler.scale(layout.caption) * 1.3,
        ) +
        1;
    final capacities = {
      for (final group in groups)
        group: math.max(1, (counts[group]! / columns).ceil()),
    };
    final available = height - groupGap * (groups.length - 1) - 8;
    final rows = math.max(
      groups.length,
      ((available - header * groups.length) / row).floor(),
    );
    // Reserve one whole row for each section, then share unused space.
    final limits = {for (final group in groups) group: 1};
    var remaining = rows - groups.length;
    while (remaining > 0) {
      final previous = remaining;
      for (final group in groups) {
        if (remaining > 0 && limits[group]! < capacities[group]!) {
          limits[group] = limits[group]! + 1;
          remaining--;
        }
      }
      if (remaining == previous) break;
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final group in groups) ...[
          if (group != groups.first) SizedBox(height: groupGap),
          _previewGroup(
            group,
            more: counts[group]! > limits[group]! * columns,
            headerHeight: header,
            contents: group == _MarketGroup.agent
                ? AgentSystemComponents(
                    query: _searchQuery,
                    cloud: _cloud,
                    limit: limits[group]! * columns,
                  )
                : _list(
                    entries[group]!.take(limits[group]! * columns).toList(),
                    inMarket: _officialSelected,
                  ),
          ),
        ],
      ],
    );
  }

  Widget _contentSliver(BuildContext context, double contentWidth) {
    Widget box(Widget child) => SliverToBoxAdapter(child: child);
    if (_searchPending) return box(_skeleton());
    final columns = MarketCatalogLayout.usesTwoColumns(context, contentWidth)
        ? 2
        : 1;
    final group = _fullGroup;
    if (_scope == _MarketScope.mine && group == null) {
      return SliverLayoutBuilder(
        builder: (context, constraints) => box(
          _mineOverview(
            columns,
            constraints.viewportMainAxisExtent -
                constraints.precedingScrollExtent,
          ),
        ),
      );
    }
    if (group == _MarketGroup.agent) {
      return box(
        AgentSystemComponents.matchesSearch(_searchQuery)
            ? AgentSystemComponents(query: _searchQuery, cloud: _cloud)
            : _noMatch(),
      );
    }
    final entries = group == null
        ? _matching(_publicEntries)
        : _groupEntries(group);
    if (entries.isEmpty) {
      return box(
        group == null
            ? _emptyPublicContent()
            : _searchQuery.isNotEmpty
            ? _noMatch()
            : _emptyLibrary(),
      );
    }
    return SliverList.builder(
      itemCount: (entries.length / columns).ceil(),
      itemBuilder: (context, index) => _list(
        entries.sublist(
          index * columns,
          math.min((index + 1) * columns, entries.length),
        ),
        inMarket: group == null || group == _MarketGroup.builtin,
      ),
    );
  }

  Widget _emptyPublicContent() {
    final plugin = _kind == ExtensionKind.plugin;
    final publicEntries = _publicEntries;
    final failed = _skillsError != null || plugin && _catalogError != null;
    final loading = _loadingSkills || plugin && _loadingCatalog;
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
    return _emptyLibrary(market: true);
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
      if (draft.cloudOwnerEmail != null &&
          await _cloud.hasEmailSession &&
          active()) {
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

  Future<void> _showDraftActions(CapabilityDraft draft) async {
    _searchFocus.unfocus(disposition: UnfocusDisposition.scope);
    final session = _cloud.emailSessionRevision.value;
    final remove = await showDialog<bool>(
      context: context,
      requestFocus: false,
      barrierColor: marketBarrier,
      builder: (context) => MarketDialog(
        title: '更多操作',
        actions: [
          marketDialogButton('复制链接', () => Navigator.pop(context, false)),
          marketDialogButton('删除草稿', () => Navigator.pop(context, true)),
        ],
        children: const [],
      ),
    );
    if (!mounted || session != _cloud.emailSessionRevision.value) return;
    if (remove == true) {
      await _deleteDraft(draft);
    } else if (remove == false) {
      try {
        await _copyDraftLink(draft);
      } catch (_) {
        if (mounted) AppToast.show(context, '复制链接失败，请重试');
      }
    }
  }

  Future<void> _copyDraftLink(CapabilityDraft draft) async {
    final url = await _cloud.shareCapabilityDraft(draft);
    if (!mounted) return;
    await Clipboard.setData(ClipboardData(text: url.toString()));
    if (mounted) AppToast.show(context, '已复制链接');
  }

  Widget _searchField() => _phone
      ? LearningSearch(
          controller: _search,
          focusNode: _searchFocus,
          hint: _fullGroup == _MarketGroup.agent ? '搜索组件' : '搜索$_label',
          outlined: true,
          expandClearTarget: true,
          onClear: _clearSearch,
        )
      : TextField(
          controller: _search,
          focusNode: _searchFocus,
          autofocus: false,
          onTapOutside: (_) =>
              _searchFocus.unfocus(disposition: UnfocusDisposition.scope),
          decoration: InputDecoration(
            hintText: _fullGroup == _MarketGroup.agent ? '搜索组件' : '搜索$_label',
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
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 14,
              vertical: 12,
            ),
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
    height: _phone ? 36 : 48,
    expandTapTarget: _phone,
    fontSize: _phone ? LearningPhone.body : 17,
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
            padding: EdgeInsets.only(right: _phone ? 6 : 24),
            child: _scopeTab(scope),
          ),
      ],
    ),
  );

  Widget _scopeTab(_MarketScope scope) {
    final selected = _scope == scope;
    final labelWidth = 2 * MediaQuery.textScalerOf(context).scale(17);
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
          if (scope == _MarketScope.mine) unawaited(_loadBuiltinSettings());
        },
        child: ConstrainedBox(
          constraints: BoxConstraints(
            minWidth: _phone
                ? math.max(kMinInteractiveDimension, labelWidth + 14)
                : 0,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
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
                    fontSize: _phone ? 17 : _sectionSize,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                    color: selected ? marketInk : marketMuted,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _categoryStrip(double width) {
    final inMarket = _scope == _MarketScope.market;
    final secondary = _officialSelected;
    final notice = _refreshNotice;
    const helpLabel = '在工具弹窗显示';
    final scaler = MediaQuery.textScalerOf(context);
    // Keep both filters readable when system text is enlarged. Allow for
    // the two chips' padding, their gap, and the trailing help icon.
    final filtersWidth = 6 * scaler.scale(LearningPhone.label) + 48 + 6;
    final helpWidth = helpLabel.length * scaler.scale(12) + 4 + 13;
    final compactHelp = _phone && filtersWidth + 8 + helpWidth > width;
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
                        if (inMarket)
                          _category('新品推荐', true, false)
                        else ...[
                          _category('个人', !secondary, false),
                          const SizedBox(width: 6),
                          _category('官方内置', secondary, true),
                        ],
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
        if (!inMarket && _phone) const SizedBox(width: 8),
        if (!inMarket)
          Tooltip(
            textStyle: _phone
                ? const TextStyle(
                    fontSize: LearningPhone.caption,
                    color: Colors.white,
                  )
                : null,
            constraints: _phone ? const BoxConstraints(maxWidth: 276) : null,
            padding: _phone
                ? const EdgeInsets.symmetric(horizontal: 12, vertical: 7)
                : null,
            triggerMode: TooltipTriggerMode.tap,
            showDuration: const Duration(seconds: 4),
            message: '关闭显示开关后，工具会从快捷菜单、工具搜索和相关扩展界面隐藏。\nπ 仍可使用已授权的工具。',
            child: SizedBox(
              height: 48,
              width: compactHelp ? kMinInteractiveDimension : null,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (!compactHelp) ...[
                    const Text(
                      helpLabel,
                      style: TextStyle(fontSize: 12, color: marketMuted),
                    ),
                    const SizedBox(width: 4),
                  ],
                  Icon(
                    Icons.info_outline_rounded,
                    semanticLabel: compactHelp ? helpLabel : null,
                    size: compactHelp
                        ? 18
                        : _phone
                        ? 13
                        : 15,
                    color: marketMuted,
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
              child: Icon(Icons.refresh_rounded, size: _phone ? 18 : 24),
            ),
          ),
      ],
    );
  }

  Widget _category(String label, bool selected, bool secondary) => Semantics(
    selected: selected,
    child: TextButton(
      style: PiPressTheme.buttonStyle(
        TextButton.styleFrom(
          foregroundColor: selected ? marketInk : marketMuted,
          backgroundColor: selected
              ? const Color(0xFFF0F0F0)
              : Colors.transparent,
          minimumSize: const Size(0, 30),
          tapTargetSize: MaterialTapTargetSize.padded,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          shape: const StadiumBorder(),
        ),
      ),
      onPressed: () {
        _searchFocus.unfocus(disposition: UnfocusDisposition.scope);
        if (_scope == _MarketScope.mine) {
          setState(() => _officialSelected = secondary);
        }
      },
      child: Text(
        label,
        style: TextStyle(
          fontSize: _phone ? LearningPhone.label : 14,
          fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
        ),
      ),
    ),
  );

  Widget _phoneHeader(double width) {
    final group = _fullGroup;
    final scale = marketSegmentScale(context);
    final scaler = MediaQuery.textScalerOf(context);
    const segmentWidth = 124.0;
    const spacing = 6.0;
    final requiredWidth =
        LearningPhone.leading +
        2 * scaler.scale(LearningPhone.title) +
        2 * spacing +
        segmentWidth * scale +
        28 +
        2 * scaler.scale(LearningPhone.caption) +
        LearningPhone.gutter;
    final wrap = group == null && (width < requiredWidth || scale > 1.12);
    return Column(
      children: [
        SizedBox(
          height: math.max(
            LearningPhone.toolbar,
            scaler.scale(LearningPhone.title) * 1.5 + 6,
          ),
          child: NavigationToolbar(
            middleSpacing: spacing,
            leading: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                LearningBack(
                  onPressed: group == null ? null : () => _showGroup(null),
                ),
                Flexible(
                  child: Text(
                    group == null ? '市场' : _groupTitle(group),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: LearningPhone.title,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
            middle: group == null && !wrap ? _kindSwitch(segmentWidth) : null,
            trailing: group == null
                ? Padding(
                    padding: const EdgeInsets.only(right: LearningPhone.gutter),
                    child: LearningAction('添加', _addTool),
                  )
                : null,
          ),
        ),
        if (wrap) _kindSwitch(134),
      ],
    );
  }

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
                '市场',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 21, fontWeight: FontWeight.w700),
              ),
            ),
          ],
        ),
      );
      final add = FilledButton(
        style: PiPressTheme.buttonStyle(
          FilledButton.styleFrom(
            backgroundColor: const Color(0xFF151515),
            foregroundColor: Colors.white,
            minimumSize: Size(wide ? 78 : 64, 40),
            padding: const EdgeInsets.symmetric(horizontal: 14),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
            ),
          ),
        ),
        onPressed: _addTool,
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
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              ListTile(
                title: const Text('添加连接'),
                trailing: const Icon(Icons.add),
                onTap: () => _connect(),
              ),
              if (_loadingMcp)
                _skeleton()
              else if (_mcpError != null)
                ListTile(
                  title: const Text('暂时无法读取当前账号的连接'),
                  trailing: TextButton(
                    onPressed: _reloadMcp,
                    child: const Text('重试'),
                  ),
                )
              else if (!_connections.any((c) => c.hasConnected))
                const ListTile(title: Text('当前账号没有 MCP 连接'))
              else
                _list([
                  for (final entry in _entries)
                    if (entry.connection != null) entry,
                ], inMarket: false),
            ],
          ),
        ),
      );
    }
    return PopScope<ExtensionChatRequest>(
      canPop: _fullGroup == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _fullGroup != null) _showGroup(null);
      },
      child: Theme(
        data: PiPressTheme.data(marketTheme(context)),
        child: MarketInputFocusScope(
          child: Scaffold(
            body: SafeArea(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1040),
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final inset = _phone
                          ? LearningPhone.gutter
                          : (constraints.maxWidth <= 600 ? 20.0 : 32.0);
                      return CustomScrollView(
                        controller: _scroll,
                        slivers: [
                          if (_phone)
                            SliverToBoxAdapter(
                              child: _phoneHeader(constraints.maxWidth),
                            ),
                          SliverPadding(
                            padding: EdgeInsets.fromLTRB(
                              inset,
                              _phone ? 0 : 14,
                              inset,
                              _phone ? 0 : 10,
                            ),
                            sliver: SliverToBoxAdapter(
                              child: Column(
                                children: [
                                  if (_fullGroup case final group? when !_phone)
                                    Row(
                                      children: [
                                        marketIconButton(
                                          'back',
                                          '返回',
                                          () => _showGroup(null),
                                        ),
                                        Expanded(
                                          child: Text(
                                            _groupTitle(group),
                                            style: const TextStyle(
                                              fontSize: 21,
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                        ),
                                      ],
                                    )
                                  else if (_fullGroup == null) ...[
                                    if (!_phone) ...[
                                      _topBar(),
                                      const SizedBox(height: 8),
                                    ],
                                    _scopeTabs(),
                                  ],
                                  SizedBox(height: _phone ? 4 : 12),
                                  _searchField(),
                                  if (_fullGroup == null) ...[
                                    if (!_phone) const SizedBox(height: 8),
                                    _categoryStrip(
                                      constraints.maxWidth - 2 * inset,
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ),
                          SliverPadding(
                            padding: EdgeInsets.fromLTRB(inset, 0, inset, 12),
                            sliver: _contentSliver(
                              context,
                              constraints.maxWidth - 2 * inset,
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

enum _McpAction {
  connect('连接'),
  connecting('连接中…'),
  retry('重试'),
  reconnect('重新连接'),
  connected('已连接'),
  disabled('已停用'),
  unsupported('暂不支持');

  const _McpAction(this.label);
  final String label;
}

class _McpRowButton extends StatelessWidget {
  const _McpRowButton({required this.state, this.onPressed});
  final _McpAction state;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final phone = !isLearningTablet(context);
    final (background, foreground) = switch (state) {
      _McpAction.connect => (Colors.white, marketInk),
      _McpAction.connected => (
        const Color(0xFFE8F8ED),
        const Color(0xFF197444),
      ),
      _McpAction.retry || _McpAction.reconnect => (
        const Color(0xFFFFF0ED),
        const Color(0xFFAD3B2E),
      ),
      _ => (const Color(0xFFF4F4F5), const Color(0xFF626267)),
    };
    return Semantics(
      liveRegion: true,
      child: TextButton(
        style: PiPressTheme.localStyle(
          context,
          TextButton.styleFrom(
            minimumSize: phone
                ? const Size(52, LearningPhone.actionHeight)
                : const Size(76, 32),
            padding: phone
                ? const EdgeInsets.symmetric(horizontal: 12, vertical: 3)
                : const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            tapTargetSize: MaterialTapTargetSize.padded,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(
                phone ? LearningPhone.actionRadius : 9,
              ),
            ),
            side: state == _McpAction.connect
                ? const BorderSide(color: Color(0xFFA3A3A4))
                : BorderSide.none,
            foregroundColor: foreground,
            backgroundColor: background,
            disabledForegroundColor: foreground,
            disabledBackgroundColor: background,
          ),
        ),
        onPressed: onPressed,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (state == _McpAction.connected) ...[
              const DecoratedBox(
                decoration: BoxDecoration(
                  color: Color(0xFF20AB60),
                  shape: BoxShape.circle,
                ),
                child: SizedBox.square(dimension: 7),
              ),
              const SizedBox(width: 6),
            ] else if (state == _McpAction.retry) ...[
              const Icon(Icons.refresh_rounded, size: 16),
              const SizedBox(width: 4),
            ],
            Flexible(
              child: Text(
                state.label,
                style: TextStyle(fontSize: phone ? LearningPhone.caption : 13),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

enum _MarketGroup { personal, installed, builtin, agent }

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
  Widget build(BuildContext context) {
    final layout = MarketCatalogLayout.of(context);
    return Container(
      height: layout.rowHeight,
      decoration: const BoxDecoration(border: MarketCatalogRow.divider),
      child: Row(
        children: [
          block(layout.iconSize, width: layout.iconSize),
          SizedBox(width: layout.iconGap),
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
}
