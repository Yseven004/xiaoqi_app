import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:pi_resources/builtin_catalog.dart';
import 'package:pi_resources/capability_selection.dart';
import 'package:pi_resources/note_templates.dart';

export 'package:pi_resources/builtin_catalog.dart';
export 'package:pi_resources/capability_selection.dart';

bool toolMenuVisible(String key, Set<String> overrides) =>
    defaultMenuTools.contains(key) != overrides.contains(key);

const superNotesIntro = '让 π 整理图文笔记，标出重点，配上图解，保存后还能继续编辑。';

Map<String,dynamic> superNotesSelection([NoteTemplate? template]) => {
  'type':'builtin_skill','id':superNotesId,'name':template?.tag??superNotesName,
  if(template!=null)...{'note_template':template.name,'template_version':NoteTemplate.version},
};

const superNotePrompts=[
  '帮我做一页《花的结构与传粉》笔记，配一张百合花结构图。标题用绿色，重点标黄，用红笔圈出花药。',
  '我把 y = x² − 4x + 3 的顶点写成了（−2，−1）。帮我做成错题笔记，画图标出正确顶点，讲清楚我错在哪。',
  '用康奈尔笔记整理第一次工业革命，左栏写自测题，右栏写对应要点，底部用一句话总结。',
];
const findSkillsIntro = '说出想完成的任务，让 π 帮你寻找合适的技能、插件或连接器。';
const skillInstallerIntro = '在聊天中安装、更新和管理自己的技能与插件。';

/// Resolve only built-in identities. A personal package can use the same
/// visible name or ID without inheriting a built-in binding.
BuiltinIdentity? builtinSelectionIdentity(Map<String, Object?>? selection) {
  if (selection?['type'] != 'builtin_skill' &&
      !isBuiltinSkillCreator(selection)) {
    return null;
  }
  final id = selection?['id'];
  return id is String ? builtinAgentCatalog[builtinExecutionId(id)] : null;
}

bool isBuiltinSkillCreator(Map<String, Object?>? selection) =>
    selection?['id'] == createSkillId &&
    (selection?['type'] == 'builtin_skill' || selection?['type'] == 'action');

Map<String, Object?>? selectedSkillWorkflow(Map<String, Object?>? selection) =>
    selectedAction(selection, 'revise-skill') ??
    selectedTools(selection).where(isBuiltinSkillCreator).firstOrNull;

String composerCapabilityScope(
  Map<String, Object?>? selection, {
  required bool explicit,
  required String whenUnselected,
}) {
  if (!explicit || selection == null || selection['type'] == 'source') {
    return whenUnselected;
  }
  return followUpSelection(selection) != null || selection['type'] == 'action'
      ? 'replace'
      : 'clear';
}

// SkillMarket assigns publication IDs from the publisher tenant and package ID.
final _retiredOfficialPublicationIds = {
  for (final id in retiredOfficialPackageIds)
    sha256.convert(utf8.encode('_official-curated/$id')).toString(),
};

bool isRetiredOfficialPublication(Object? id) =>
    _retiredOfficialPublicationIds.contains(id);

bool _isRetiredInstallationId(Object? id) =>
    id is String &&
    id.startsWith('market-') &&
    isRetiredOfficialPublication(id.substring('market-'.length));

bool isRetiredCapabilityTag(Map<String, Object?> tag) =>
    (tag['type'] == 'action' &&
        !const {
          createSkillId,
          'revise-skill',
          noteVisualizationSkillId,
          'drawing',
          'drawing-board',
        }.contains(tag['id'])) ||
    (tag['type'] == 'skill' || tag['type'] == 'plugin') &&
        _isRetiredInstallationId(tag['id']);

enum CapabilityKind { skill, plugin }

enum CapabilitySyncState { pending, synced, conflict, failed }

class CapabilitySyncFailure {
  const CapabilitySyncFailure(this.message, {required this.canRetry});

  final String message;
  final bool canRetry;

  static CapabilitySyncFailure? fromJson(Object? value) => switch (value) {
    {'message': final String message, 'can_retry': final bool canRetry}
        when message.isNotEmpty =>
      CapabilitySyncFailure(message, canRetry: canRetry),
    _ => null,
  };

  Map<String, Object> toJson() => {'message': message, 'can_retry': canRetry};
}

class CapabilityShareLink {
  const CapabilityShareLink._(this.scope, this.kind, this.id);

  final String scope, kind, id;

  static CapabilityShareLink? parse(Uri uri) {
    final paths = uri.pathSegments;
    final List<String> parts;
    if (uri.scheme == 'xiaoqi' && uri.host == 'capability') {
      parts = paths;
    } else if (const {'http', 'https'}.contains(uri.scheme) &&
        paths.firstOrNull == 'c') {
      parts = paths.skip(1).toList();
    } else {
      return null;
    }
    if (parts.length != 3 ||
        !const {'builtin', 'market', 'personal'}.contains(parts[0]) ||
        !const {'skill', 'plugin', 'mcp'}.contains(parts[1]) ||
        !RegExp(r'^[A-Za-z0-9_-]{1,120}$').hasMatch(parts[2])) {
      return null;
    }
    return CapabilityShareLink._(parts[0], parts[1], parts[2]);
  }
}

enum McpInstallationState {
  installing,
  needsLogin,
  connecting,
  ready,
  failed,
  unsupported,
}

/// The catalog describes choices. A saved connection's auth_mode describes
/// the credential it actually uses. Older hosts advertise only one method.
Set<String> mcpAuthMethods(Map raw) {
  final methods = raw['auth_methods'];
  return {
    for (final method in methods is List ? methods : [raw['auth_mode']])
      if (method == 'oauth' || method == 'bearer' || method == 'none')
        method as String,
  };
}

class McpCatalogEntry {
  const McpCatalogEntry({
    required this.id,
    required this.name,
    required this.description,
    required this.version,
    required this.runtime,
    required this.authMode,
    required this.status,
    this.repository,
    this.url,
    this.authMethods = const {},
    this.iconAsset = 'assets/icons/capabilities/mcp_connector.svg',
    this.package,
    this.packageVersion,
    this.reason,
    this.keywords = const [],
  });

  final String id;
  final String name;
  final String description;
  final String version;
  final String runtime;
  final String authMode;
  final McpInstallationState status;
  final String? repository;
  final String? url;
  final Set<String> authMethods;
  final String iconAsset;
  final String? package;
  final String? packageVersion;
  final String? reason;
  final List<String> keywords;

  bool get requiresLogin =>
      authMethods.contains('oauth') || authMode == 'oauth';

  factory McpCatalogEntry.fromJson(Object? raw) {
    if (raw is! Map) throw const FormatException('MCP 工具清单格式无效');
    return McpCatalogEntry(
      id: raw['id']?.toString() ?? '',
      name: raw['name']?.toString() ?? '',
      description: raw['description']?.toString() ?? '',
      version: raw['version']?.toString() ?? '',
      runtime: raw['runtime']?.toString() ?? 'remote_https',
      authMode: raw['auth_mode']?.toString() ?? 'none',
      status: _mcpState(raw['status']),
      repository: raw['repository']?.toString(),
      url: raw['url']?.toString(),
      authMethods: mcpAuthMethods(raw),
      iconAsset:
          raw['icon_asset']?.toString() ??
          'assets/icons/capabilities/mcp_connector.svg',
      package: raw['package']?.toString(),
      packageVersion: raw['package_version']?.toString(),
      reason: raw['reason']?.toString(),
      keywords: raw['keywords'] is List
          ? (raw['keywords'] as List).whereType<String>().toList()
          : const [],
    );
  }
}

class McpConnectionRecord {
  const McpConnectionRecord({
    required this.id,
    required this.name,
    required this.url,
    required this.hasBearerToken,
    this.previouslyConnected = false,
    this.catalogId,
    this.version,
    this.status = McpInstallationState.ready,
    this.authMode = 'none',
    this.enabled = true,
    this.revision,
    this.attemptId,
    this.toolCount,
    this.error,
    this.icon = const {'icon_asset': 'mcp', 'icon_data': ''},
    this.presentation = const {},
    this.tools = const [],
  });

  final String id;
  final String name;
  final String url;
  final bool hasBearerToken;
  final bool previouslyConnected;
  final bool enabled;
  final int? revision;
  final String? attemptId;
  final String? catalogId;
  final String? version;
  final McpInstallationState status;
  final String authMode;
  final int? toolCount;
  final String? error;
  final Map<String, dynamic> icon;
  final Map<String, dynamic> presentation;
  final List<Map<String, dynamic>> tools;

  bool get isReady => status == McpInstallationState.ready;
  bool get needsLogin => status == McpInstallationState.needsLogin;
  bool get hasVerifiedTools =>
      isReady &&
      (toolCount ?? tools.length) > 0 &&
      (authMode != 'bearer' || hasBearerToken);
  bool get isUsable => enabled && hasVerifiedTools;
  bool get hasConnected => previouslyConnected || hasVerifiedTools;

  factory McpConnectionRecord.fromJson(Object? raw) {
    if (raw is! Map) throw const FormatException('MCP 连接器格式无效');
    return McpConnectionRecord(
      id: raw['id']?.toString() ?? '',
      name: raw['name']?.toString() ?? '',
      url: raw['url']?.toString() ?? '',
      hasBearerToken: raw['has_bearer_token'] == true,
      previouslyConnected: raw['has_connected'] == true,
      enabled: raw['enabled'] != false,
      revision: raw['revision'] as int?,
      attemptId: raw['oauth_attempt_id'] as String?,
      catalogId: raw['catalog_id']?.toString(),
      version: raw['version']?.toString(),
      status: _mcpState(raw['status'], fallback: McpInstallationState.failed),
      authMode: raw['auth_mode']?.toString() ?? 'none',
      toolCount: (raw['tool_count'] as num?)?.toInt(),
      error: raw['error']?.toString(),
      icon: raw['icon'] is Map
          ? Map<String, dynamic>.from(raw['icon'] as Map)
          : const {'icon_asset': 'mcp', 'icon_data': ''},
      presentation: raw['presentation'] is Map
          ? Map<String, dynamic>.from(raw['presentation'] as Map)
          : const {},
      tools: (raw['tools'] as List? ?? const [])
          .whereType<Map>()
          .map((entry) => Map<String, dynamic>.from(entry))
          .toList(growable: false),
    );
  }
}

McpInstallationState _mcpState(
  Object? value, {
  McpInstallationState fallback = McpInstallationState.ready,
}) => switch (value?.toString()) {
  'ready' => McpInstallationState.ready,
  'installing' => McpInstallationState.installing,
  'needs_login' => McpInstallationState.needsLogin,
  'connecting' => McpInstallationState.connecting,
  'failed' => McpInstallationState.failed,
  'unsupported' => McpInstallationState.unsupported,
  _ => fallback,
};

class CapabilityVersion {
  const CapabilityVersion({
    required this.id,
    required this.number,
    required this.content,
    required this.contentHash,
    required this.createdAt,
    this.parentVersionId,
    this.versionLabel,
    this.capabilityRelease,
    this.files = const {},
    this.components = const [],
  });

  final String id;
  final int number;
  final String content;
  final String contentHash;
  final DateTime createdAt;
  final String? parentVersionId;
  final String? versionLabel;
  final Map<String, dynamic>? capabilityRelease;
  final Map<String, String> files;
  final List<Map<String, dynamic>> components;

  Map<String, Object?> toJson() => {
    'id': id,
    'number': number,
    'content': content,
    'content_hash': contentHash,
    'created_at': createdAt.toIso8601String(),
    'parent_version_id': parentVersionId,
    if (versionLabel != null) 'version_label': versionLabel,
    if (capabilityRelease != null) 'capability_release': capabilityRelease,
    'files': files,
    if (components.isNotEmpty) 'components': components,
  };

  factory CapabilityVersion.fromJson(Object? raw) {
    if (raw is! Map) throw const FormatException('技能版本格式无效');
    return CapabilityVersion(
      id: raw['id']?.toString() ?? '',
      number: (raw['number'] as num?)?.toInt() ?? 1,
      content: raw['content']?.toString() ?? '',
      contentHash: raw['content_hash']?.toString() ?? '',
      createdAt:
          DateTime.tryParse(raw['created_at']?.toString() ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0),
      parentVersionId: raw['parent_version_id']?.toString(),
      versionLabel: raw['version_label']?.toString(),
      capabilityRelease: raw['capability_release'] is Map
          ? Map<String, dynamic>.from(raw['capability_release'] as Map)
          : null,
      files: raw['files'] is Map
          ? (raw['files'] as Map).map(
              (key, value) => MapEntry(key.toString(), value.toString()),
            )
          : const {},
      components: raw['components'] is List
          ? (raw['components'] as List)
                .whereType<Map>()
                .map((value) => Map<String, dynamic>.from(value))
                .toList(growable: false)
          : const [],
    );
  }
}

class CapabilityRecord {
  const CapabilityRecord({
    required this.id,
    required this.kind,
    required this.name,
    required this.description,
    required this.versions,
    required this.currentVersionId,
    required this.createdAt,
    required this.updatedAt,
    this.showInMenu = true,
    this.syncState = CapabilitySyncState.pending,
    this.syncFailure,
    this.deletedAt,
    this.cloudRevision = 0,
    this.origin = 'local',
    this.enabled = true,
    this.source = const {},
    this.compatibility = const {},
    this.packageRequirements = const [],
    this.keywords,
    this.keywordsEdited = false,
    this.presentation = const {},
    this.publicationId,
    this.publishedRevision = 0,
    this.localOwnerEmail,
  });

  final String id;
  final CapabilityKind kind;
  final String name;
  final String description;
  final List<CapabilityVersion> versions;
  final String currentVersionId;
  final DateTime createdAt;
  final DateTime updatedAt;
  final bool showInMenu;
  final CapabilitySyncState syncState;
  final CapabilitySyncFailure? syncFailure;
  final DateTime? deletedAt;
  final int cloudRevision;
  final String origin;
  final bool enabled;
  final Map<String, dynamic> source;
  final Map<String, dynamic> compatibility;
  final List<Map<String, dynamic>> packageRequirements;
  final List<String>? keywords;
  final bool keywordsEdited;
  final Map<String, dynamic> presentation;
  final String? publicationId;
  final int publishedRevision;
  final String? localOwnerEmail;
  String get displayName => capabilityDisplayName(name, presentation);

  bool get isDeleted => deletedAt != null;
  bool get isRetired => switch (origin) {
    'market' =>
      isRetiredOfficialPublication(source['publication_id']) ||
          isRetiredOfficialPublication(publicationId) ||
          retiredOfficialPackageIds.contains(source['curated_capability_id']) ||
          _isRetiredInstallationId(id),
    'github' =>
      source['source_url']?.toString().toLowerCase() ==
              'https://github.com/yseven004/xiaoqi-capabilities' &&
          retiredOfficialPackageIds.contains(
            source['root']?.toString().split('/').first,
          ),
    _ => false,
  };
  bool get isServerInstallation =>
      const {'github', 'upload', 'market'}.contains(origin);
  CapabilityVersion? get currentVersion {
    for (final version in versions.reversed) {
      if (version.id == currentVersionId) return version;
    }
    return versions.isEmpty ? null : versions.last;
  }

  CapabilityRecord copyWith({
    String? name,
    String? description,
    List<CapabilityVersion>? versions,
    List<Map<String, dynamic>>? packageRequirements,
    String? currentVersionId,
    DateTime? updatedAt,
    bool? showInMenu,
    CapabilitySyncState? syncState,
    CapabilitySyncFailure? syncFailure,
    DateTime? deletedAt,
    bool clearDeletedAt = false,
    int? cloudRevision,
    bool? enabled,
    Map<String, dynamic>? presentation,
    String? publicationId,
    int? publishedRevision,
    String? localOwnerEmail,
  }) => CapabilityRecord(
    id: id,
    kind: kind,
    name: name ?? this.name,
    description: description ?? this.description,
    versions: versions ?? this.versions,
    currentVersionId: currentVersionId ?? this.currentVersionId,
    createdAt: createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
    showInMenu: showInMenu ?? this.showInMenu,
    syncState: syncState ?? this.syncState,
    syncFailure: (syncState ?? this.syncState) == CapabilitySyncState.failed
        ? syncFailure ?? this.syncFailure
        : null,
    deletedAt: clearDeletedAt ? null : deletedAt ?? this.deletedAt,
    cloudRevision: cloudRevision ?? this.cloudRevision,
    origin: origin,
    enabled: enabled ?? this.enabled,
    source: source,
    compatibility: compatibility,
    packageRequirements: packageRequirements ?? this.packageRequirements,
    keywords: keywords,
    keywordsEdited: keywordsEdited,
    presentation: presentation ?? this.presentation,
    publicationId: publicationId ?? this.publicationId,
    publishedRevision: publishedRevision ?? this.publishedRevision,
    localOwnerEmail: localOwnerEmail ?? this.localOwnerEmail,
  );

  Map<String, Object?> toJson({bool includeLocalMetadata = false}) => {
    'schema_version': 1,
    'id': id,
    'kind': kind.name,
    'name': name,
    'description': description,
    'versions': versions.map((version) => version.toJson()).toList(),
    'current_version_id': currentVersionId,
    'created_at': createdAt.toIso8601String(),
    'updated_at': updatedAt.toIso8601String(),
    'show_in_menu': showInMenu,
    'sync_state': syncState.name,
    if (includeLocalMetadata && syncFailure != null)
      'local_sync_failure': syncFailure!.toJson(),
    'deleted_at': deletedAt?.toIso8601String(),
    'cloud_revision': cloudRevision,
    'origin': origin,
    'enabled': enabled,
    'source': source,
    'compatibility': compatibility,
    if (includeLocalMetadata && packageRequirements.isNotEmpty)
      'package_requirements': packageRequirements,
    if (keywords != null) 'keywords': keywords,
    if (keywordsEdited) 'keywords_edited': true,
    'presentation': presentation,
    if (publicationId != null) 'publication_id': publicationId,
    'published_revision': publishedRevision,
    if (includeLocalMetadata && localOwnerEmail != null)
      'local_owner_email': localOwnerEmail,
  };

  factory CapabilityRecord.fromJson(Object? raw) {
    if (raw is! Map) throw const FormatException('技能记录格式无效');
    final versions = raw['versions'] is List
        ? (raw['versions'] as List)
              .map(CapabilityVersion.fromJson)
              .toList(growable: false)
        : const <CapabilityVersion>[];
    return CapabilityRecord(
      id: raw['id']?.toString() ?? '',
      kind: CapabilityKind.values.firstWhere(
        (value) => value.name == raw['kind'],
        orElse: () => CapabilityKind.skill,
      ),
      name: raw['name']?.toString() ?? '',
      description: raw['description']?.toString() ?? '',
      versions: versions,
      currentVersionId: raw['current_version_id']?.toString() ?? '',
      createdAt:
          DateTime.tryParse(raw['created_at']?.toString() ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0),
      updatedAt:
          DateTime.tryParse(raw['updated_at']?.toString() ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0),
      showInMenu: raw['show_in_menu'] != false,
      syncState: CapabilitySyncState.values.firstWhere(
        (value) => value.name == raw['sync_state'],
        orElse: () => CapabilitySyncState.pending,
      ),
      syncFailure: raw['sync_state'] == 'failed'
          ? CapabilitySyncFailure.fromJson(raw['local_sync_failure'])
          : null,
      deletedAt: DateTime.tryParse(raw['deleted_at']?.toString() ?? ''),
      cloudRevision: (raw['cloud_revision'] as num?)?.toInt() ?? 0,
      origin: raw['origin']?.toString() ?? 'local',
      enabled: raw['enabled'] != false,
      source: {
        if (raw['source'] case final Map source)
          ...Map<String, dynamic>.from(source),
        if (raw['origin'] == 'market' &&
            retiredOfficialPackageIds.contains(raw['curated_capability_id']))
          'curated_capability_id': raw['curated_capability_id'],
      },
      compatibility: raw['compatibility'] is Map
          ? Map<String, dynamic>.from(raw['compatibility'] as Map)
          : const {},
      packageRequirements: raw['package_requirements'] is List
          ? (raw['package_requirements'] as List)
                .whereType<Map>()
                .map((row) => Map<String, dynamic>.from(row))
                .toList(growable: false)
          : const [],
      keywords: raw['keywords'] is List
          ? (raw['keywords'] as List).whereType<String>().toList()
          : null,
      keywordsEdited: raw['keywords_edited'] == true,
      presentation: raw['presentation'] is Map
          ? Map<String, dynamic>.from(raw['presentation'] as Map)
          : const {},
      publicationId: raw['publication_id']?.toString(),
      publishedRevision: (raw['published_revision'] as num?)?.toInt() ?? 0,
      localOwnerEmail: raw['local_owner_email']?.toString(),
    );
  }
}

enum DraftSyncIssue { none, network, conflict, deleted }

class CapabilityDraft {
  factory CapabilityDraft.fromRecord(
    CapabilityRecord record, {
    CapabilityDraft? savedDraft,
  }) {
    if (record.origin != 'local') {
      throw const FormatException('只有本人创建的作品可以编辑');
    }
    final version = record.currentVersion;
    if (version == null || version.content.trim().isEmpty) {
      throw const FormatException('当前版本内容不完整，请先同步后再编辑');
    }
    return CapabilityDraft(
      id: savedDraft?.id ?? record.id,
      kind: record.kind,
      name: record.name,
      description: record.description,
      content: version.content,
      files: version.files,
      presentation: record.presentation,
      targetCapabilityId: record.id,
      updatedAt: record.updatedAt,
      cloudOwnerEmail: record.localOwnerEmail ?? savedDraft?.cloudOwnerEmail,
      cloudRevision: savedDraft?.cloudRevision ?? 0,
      lastSyncedHash: savedDraft?.lastSyncedHash,
      creationMode: savedDraft?.creationMode ?? 'import',
      importSource: savedDraft?.importSource ?? const {},
    );
  }

  const CapabilityDraft({
    required this.id,
    required this.name,
    required this.description,
    required this.content,
    required this.updatedAt,
    this.kind = CapabilityKind.skill,
    this.previousContent,
    this.userSuggestion = '',
    this.files = const {},
    this.cloudRevision = 0,
    this.cloudOwnerEmail,
    this.targetCapabilityId,
    this.presentation = const {},
    this.lastSyncedHash,
    this.creationMode = 'import',
    this.importSource = const {},
    this.syncIssue = DraftSyncIssue.none,
  });

  final String id;
  final CapabilityKind kind;
  final String name;
  final String description;
  final String content;
  final String? previousContent;
  final String userSuggestion;
  final DateTime updatedAt;
  final Map<String, String> files;
  final int cloudRevision;
  final String? cloudOwnerEmail;
  final String? targetCapabilityId;
  final Map<String, dynamic> presentation;
  final String? lastSyncedHash;

  /// Local editor identity; never part of the server authoring contract.
  final String creationMode;
  final Map<String, dynamic> importSource;
  final DraftSyncIssue syncIssue;

  CapabilityDraft copyWith({
    String? name,
    String? description,
    String? content,
    String? previousContent,
    String? userSuggestion,
    DateTime? updatedAt,
    Map<String, String>? files,
    int? cloudRevision,
    String? cloudOwnerEmail,
    String? targetCapabilityId,
    Map<String, dynamic>? presentation,
    String? lastSyncedHash,
    String? creationMode,
    Map<String, dynamic>? importSource,
    DraftSyncIssue? syncIssue,
  }) => CapabilityDraft(
    id: id,
    kind: kind,
    name: name ?? this.name,
    description: description ?? this.description,
    content: content ?? this.content,
    previousContent: previousContent ?? this.previousContent,
    userSuggestion: userSuggestion ?? this.userSuggestion,
    updatedAt: updatedAt ?? this.updatedAt,
    files: files ?? this.files,
    cloudRevision: cloudRevision ?? this.cloudRevision,
    cloudOwnerEmail: cloudOwnerEmail ?? this.cloudOwnerEmail,
    targetCapabilityId: targetCapabilityId ?? this.targetCapabilityId,
    presentation: presentation ?? this.presentation,
    lastSyncedHash: lastSyncedHash ?? this.lastSyncedHash,
    creationMode: creationMode ?? this.creationMode,
    importSource: importSource ?? this.importSource,
    syncIssue: syncIssue ?? this.syncIssue,
  );

  Map<String, Object?> toJson({bool includeLocalMetadata = true}) => {
    'authoring_version': 1,
    'id': id,
    'kind': kind.name,
    'name': name,
    'description': description,
    'content': content,
    'previous_content': previousContent,
    'user_suggestion': userSuggestion,
    'updated_at': updatedAt.toIso8601String(),
    'files': files,
    'presentation': presentation,
    'cloud_revision': cloudRevision,
    if (targetCapabilityId != null) 'target_capability_id': targetCapabilityId,
    if (includeLocalMetadata && cloudOwnerEmail != null)
      'cloud_owner_email': cloudOwnerEmail,
    if (includeLocalMetadata && lastSyncedHash != null)
      'last_synced_hash': lastSyncedHash,
    if (includeLocalMetadata) 'creation_mode': creationMode,
    if (includeLocalMetadata) 'import_source': importSource,
    if (includeLocalMetadata) 'sync_issue': syncIssue.name,
  };

  factory CapabilityDraft.fromJson(Object? raw) {
    if (raw is! Map) throw const FormatException('草稿格式无效');
    return CapabilityDraft(
      id: raw['id']?.toString() ?? '',
      kind: CapabilityKind.values.firstWhere(
        (value) => value.name == raw['kind'],
        orElse: () => CapabilityKind.skill,
      ),
      name: raw['name']?.toString() ?? '',
      description: raw['description']?.toString() ?? '',
      content: raw['content']?.toString() ?? '',
      previousContent: raw['previous_content']?.toString(),
      userSuggestion: raw['user_suggestion']?.toString() ?? '',
      updatedAt:
          DateTime.tryParse(raw['updated_at']?.toString() ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0),
      files: raw['files'] is Map
          ? (raw['files'] as Map).map(
              (key, value) => MapEntry(key.toString(), value.toString()),
            )
          : const {},
      cloudRevision: (raw['cloud_revision'] as num?)?.toInt() ?? 0,
      cloudOwnerEmail: raw['cloud_owner_email']?.toString(),
      lastSyncedHash: raw['last_synced_hash']?.toString(),
      creationMode: raw['creation_mode'] == 'mcp' ? 'mcp' : 'import',
      importSource: raw['import_source'] is Map
          ? Map<String, dynamic>.from(raw['import_source'])
          : const {},
      syncIssue: DraftSyncIssue.values.firstWhere(
        (issue) => issue.name == raw['sync_issue'],
        orElse: () => DraftSyncIssue.none,
      ),
      targetCapabilityId: raw['target_capability_id']?.toString(),
      presentation: raw['presentation'] is Map
          ? Map<String, dynamic>.from(raw['presentation'] as Map)
          : const {},
    );
  }
}
