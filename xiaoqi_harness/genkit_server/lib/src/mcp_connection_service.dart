import 'dart:async';
import 'dart:convert';

import 'skill_market.dart' show normalizeSkillPresentation;
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart' as crypto;
import 'package:cryptography/cryptography.dart';
import 'package:genkit_mcp/genkit_mcp.dart';
import 'package:mcp_dart/mcp_dart.dart'
    show
        OAuthProtectedResourceMetadataDocument,
        OAuthAuthorizationServerMetadataDocument;

import 'package:http/io_client.dart' show IOClient;
import 'package:uuid/uuid.dart';

import 'store.dart';
import 'package_dependencies.dart';
import 'capability_keywords.dart';
import 'capability_review.dart' show CapabilityReview;
import 'capability_presentation_generator.dart';
import 'tool_access_policy.dart';
import 'isolated_mcp_spec.dart';
import 'mcp_remote_transport.dart';
import 'trusted_mcp_read_profiles.dart';
import 'user_action_authorization.dart';

part 'mcp_oauth_discovery.dart';
part 'personal_api_grant.dart';

const mcpToolRequestTimeout = Duration(seconds: 60);
const mcpOAuthCallbackPath = '/v1/mcp/oauth/callback';
const mcpStandardOAuthCallbackPath = '/oauth/callback';
const mcpOAuthClientMetadataPath = '/v1/mcp/oauth/client.json';

/// Only fixed, credential-free messages cross the MCP API boundary.
final class McpConnectionError extends StateError {
  McpConnectionError(this.code, super.message);
  final String code;

  factory McpConnectionError.failed() =>
      McpConnectionError('connection_failed', '无法连接 MCP 服务，请检查服务地址或稍后重试。');

  factory McpConnectionError.oauthUnavailable() =>
      McpConnectionError('oauth_unavailable', '该服务的账号授权暂不可用，请检查连接配置。');

  factory McpConnectionError.registrationRequired() => McpConnectionError(
    'oauth_registration_required',
    '此服务需要先为 π 注册登录应用，请联系管理员。',
  );
}

Future<List<Map<String, dynamic>>> listAllMcpTools(
  Future<Map<String, dynamic>> Function(String? cursor) readPage,
) async {
  for (var attempt = 0; attempt < 2; attempt++) {
    try {
      return await _readMcpToolPages(readPage);
    } on _McpCatalogChanged {
      if (attempt == 1) throw StateError('MCP 工具目录分页不稳定，请重新读取目录');
    }
  }
  throw StateError('MCP 工具目录读取失败');
}

class _McpCatalogChanged implements Exception {}

Future<List<Map<String, dynamic>>> _readMcpToolPages(
  Future<Map<String, dynamic>> Function(String? cursor) readPage,
) async {
  final tools = <Map<String, dynamic>>[];
  final seen = <String>{};
  final names = <String>{};
  var catalogBytes = 0;
  String? cursor;
  for (var pageNumber = 0; pageNumber < 100; pageNumber++) {
    Map<String, dynamic> page;
    try {
      page = await readPage(cursor).timeout(const Duration(seconds: 20));
    } on Object {
      if (cursor != null) throw _McpCatalogChanged();
      rethrow;
    }
    final rawTools = page['tools'];
    if (rawTools is! List) throw const FormatException('MCP 工具目录 tools 必须为数组');
    final pageTools = <Map<String, dynamic>>[];
    for (final raw in rawTools) {
      if (raw is! Map ||
          raw['name'] is! String ||
          raw['inputSchema'] is! Map ||
          (raw['name'] as String).trim().isEmpty ||
          raw['name'] != (raw['name'] as String).trim()) {
        throw const FormatException('MCP 工具目录包含无效工具定义');
      }
      if (!names.add(raw['name'] as String)) throw _McpCatalogChanged();
      pageTools.add(Map<String, dynamic>.from(raw));
    }
    catalogBytes += utf8.encode(jsonEncode(pageTools)).length;
    if (catalogBytes > 16 * 1024 * 1024) {
      throw StateError('MCP 工具目录超过服务端 16 MB 资源预算');
    }
    tools.addAll(pageTools);
    final next = page['nextCursor'];
    if (next != null && next is! String)
      throw const FormatException('MCP 分页标记必须为字符串');
    cursor = next as String?;
    if (cursor == null || cursor.isEmpty) return tools;
    if (!seen.add(cursor)) throw _McpCatalogChanged();
  }
  throw StateError('MCP 工具目录分页超过限制');
}

class McpTaskSelection {
  final connections = <McpConnectionCredentials>[];
  final unavailable = <Map<String, String>>[];
}

class McpConnectionCredentials {
  const McpConnectionCredentials({
    required this.id,
    required this.name,
    required this.url,
    required this.bearerToken,
    this.catalogId,
    this.isolated,
    this.authorizationRevision,
  });

  final String id;
  final String name;
  final Uri url;
  final String? bearerToken;
  final String? catalogId;
  final IsolatedMcpSpec? isolated;
  final String? authorizationRevision;

  void checkRemoteData(Object? value, {bool catalog = false}) {
    if (catalog || bearerToken?.isNotEmpty == true) {
      CapabilityReview.checkCredentials(
        value,
        bearerToken: bearerToken,
        onlyCurrentToken: !catalog,
      );
    }
  }

  Future<List<Map<String, dynamic>>> checkedDirectory(
    GenkitMcpClient client,
  ) async {
    final tools = await listAllMcpTools(
      (cursor) => client.listTools(cursor: cursor),
    );
    checkRemoteData(tools, catalog: true);
    return tools;
  }

  McpServerConfig serverConfig() => McpServerConfig(
    url: url,
    headers: bearerToken == null
        ? null
        : {'Authorization': 'Bearer $bearerToken'},
    timeout: mcpToolRequestTimeout,
  );
}

class McpCatalogEntry {
  const McpCatalogEntry({
    required this.id,
    required this.name,
    required this.description,
    required this.url,
    required this.version,
    required this.runtime,
    required this.authMode,
    List<String>? authMethods,
    required this.status,
    this.repository,
    this.authorizeUrl,
    this.tokenUrl,
    this.oauthIssuer,
    this.registrationUrl,
    this.requireIssuer = false,
    this.sendResource = true,
    this.requiresClientSecret = false,
    this.clientId,
    this.clientSecret,
    this.oauthRedirectPath = mcpOAuthCallbackPath,
    this.scopes = const [],
    this.package,
    this.packageVersion,
    this.reason,
    this.keywords = const [],
    this.toolEffects = const {},
    this.userActions = const {},
  }) : _authMethods = authMethods;

  final String id;
  final String name;
  final String description;
  final Uri? url;
  final String version;
  final String runtime;
  final String authMode;
  final List<String>? _authMethods;
  bool get usesDiscovery =>
      !requiresClientSecret &&
      clientId == null &&
      authorizeUrl == null &&
      tokenUrl == null &&
      clientSecret == null;
  List<String> get authMethods {
    final methods = _authMethods ?? [authMode];
    if (!methods.contains('bearer') || usesDiscovery) return methods;
    // Mixed entries must not lead users into a known incomplete sign-in.
    if (clientId?.trim().isNotEmpty != true ||
        authorizeUrl == null ||
        tokenUrl == null ||
        (requiresClientSecret && clientSecret?.trim().isNotEmpty != true)) {
      return const ['bearer'];
    }
    return methods;
  }

  final String status;
  final String? repository;
  final Uri? authorizeUrl;
  final Uri? tokenUrl;
  final Uri? oauthIssuer, registrationUrl;
  final bool requireIssuer, sendResource, requiresClientSecret;
  final String? clientId;
  final String? clientSecret;
  final String oauthRedirectPath;
  final List<String> scopes;
  final String? package;
  final String? packageVersion;
  final String? reason;
  final List<String> keywords;
  final Map<String, ToolEffect> toolEffects;
  final Map<String, UserActionRule> userActions;

  bool get requiresLogin => authMode == 'oauth';
  bool get requiresBearer => authMode == 'bearer';

  static McpCatalogEntry? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id']?.toString().trim() ?? '';
    final name = raw['name']?.toString().trim() ?? '';
    final description = raw['description']?.toString().trim() ?? '';
    final runtime = raw['runtime']?.toString() ?? 'remote_https';
    final rawUrl = raw['url']?.toString().trim() ?? '';
    final package = raw['package']?.toString().trim();
    final oauthRedirectPath =
        raw['oauth_redirect_path']?.toString() ?? mcpOAuthCallbackPath;
    if (id.isEmpty || name.isEmpty || description.isEmpty) {
      return null;
    }
    if (oauthRedirectPath != mcpOAuthCallbackPath &&
        oauthRedirectPath != mcpStandardOAuthCallbackPath) {
      return null;
    }
    try {
      final remoteUrl = runtime == 'remote_https'
          ? McpConnectionService.parseRemoteUrl(rawUrl)
          : null;
      if (runtime == 'remote_https' && remoteUrl == null) return null;
      final methods = raw['auth_methods'];
      if (methods != null &&
          (methods is! List ||
              methods.isEmpty ||
              !methods.every(const {'oauth', 'bearer', 'none'}.contains))) {
        return null;
      }
      final mode = raw['auth_mode']?.toString() ?? methods?.first ?? 'none';
      if (!const {'oauth', 'bearer', 'none'}.contains(mode)) return null;
      final authMethods = <String>{mode, ...?methods?.cast<String>()};
      if (authMethods.length > 1 && authMethods.contains('none')) return null;
      final scopes = raw['scopes'] ?? const [];
      if (scopes is! List || scopes.any((s) => s is! String)) return null;
      if ((runtime == 'sandbox_npm' || runtime == 'sandbox_pypi') &&
          (package == null || package.isEmpty)) {
        return null;
      }
      return McpCatalogEntry(
        id: id,
        name: name,
        description: description,
        url: remoteUrl,
        version: raw['version']?.toString() ?? '1.0.0',
        runtime: runtime,
        authMode: mode,
        authMethods: authMethods.toList(growable: false),
        status: raw['status']?.toString() ?? 'verified',
        repository: raw['repository']?.toString(),
        authorizeUrl: raw['authorize_url'] == null
            ? null
            : McpConnectionService.parseRemoteUrl(
                raw['authorize_url'].toString(),
              ),
        tokenUrl: raw['token_url'] == null
            ? null
            : McpConnectionService.parseRemoteUrl(raw['token_url'].toString()),
        oauthIssuer: raw['oauth_issuer'] == null
            ? null
            : McpConnectionService.parseRemoteUrl(
                raw['oauth_issuer'].toString(),
              ),
        registrationUrl: raw['registration_url'] == null
            ? null
            : McpConnectionService.parseRemoteUrl(
                raw['registration_url'].toString(),
              ),
        requireIssuer: raw['require_issuer'] == true,
        requiresClientSecret: raw['requires_client_secret'] == true,
        clientId: raw['client_id']?.toString(),
        clientSecret: raw['client_secret']?.toString(),
        oauthRedirectPath: oauthRedirectPath,
        scopes: _McpOAuthDiscovery.checkedScopes(scopes.cast<String>()),
        package: package,
        packageVersion: raw['package_version']?.toString(),
        reason: raw['reason']?.toString(),
        keywords: parseCapabilityKeywords(raw['keywords'] ?? const []),
        toolEffects: {
          for (final entry
              in (raw['tool_effects'] is Map
                      ? raw['tool_effects'] as Map
                      : const {})
                  .entries)
            entry.key.toString(): ToolEffect.parse(entry.value),
        },
        userActions: {
          for (final entry
              in (raw['user_actions'] is Map
                      ? raw['user_actions'] as Map
                      : const {})
                  .entries)
            if (UserActionRule.fromJson(entry.value) case final rule?)
              entry.key.toString(): rule,
        },
      );
    } on FormatException {
      return null;
    }
  }

  Map<String, Object?> toPublic() => {
    'id': id,
    'name': name,
    'description': description,
    'keywords': keywords,
    'version': version,
    'runtime': runtime,
    if (package != null) 'package': package,
    if (packageVersion != null) 'package_version': packageVersion,
    'auth_mode': authMode,
    'status': status,
    if (repository != null) 'repository': repository,
    if (reason != null) 'reason': reason,
  };

  // Only signed-in clients resolving a connection need the endpoint and
  // configured methods. Public share links use the presentation above.
  Map<String, Object?> toCatalog() => {
    ...toPublic(),
    'auth_methods': authMethods,
    if (url != null) 'url': url.toString(),
  };
}

/// Tenant-scoped remote MCP connection storage and transport setup.
/// Credentials are encrypted at rest using the server's existing secret.
class McpConnectionService {
  McpConnectionService(
    this.store, {
    String? pepper,
    String? publicHost,
    this.discoverTools,
    String? githubClientId,
    String? githubClientSecret,
    McpOAuthTransport? oauthTransport,
  }) : _githubClientId =
           (githubClientId ??
                   Platform.environment['XIAOQI_GITHUB_MCP_CLIENT_ID'] ??
                   '')
               .trim(),
       _githubClientSecret =
           (githubClientSecret ??
                   Platform.environment['XIAOQI_GITHUB_MCP_CLIENT_SECRET'] ??
                   '')
               .trim(),
       _oauthTransport = oauthTransport ?? _McpOAuthDiscovery.request,
       _pepper =
           pepper ?? Platform.environment['CAPABILITY_AUTH_CODE_PEPPER'] ?? '',
       _publicHost = publicHost ?? Platform.environment['XIAOQI_PUBLIC_HOST'];

  final CloudStore store;
  final String _pepper;
  final McpOAuthTransport _oauthTransport;
  static final _refreshing = Expando<Map<String, Future<void>>>();
  final String? _publicHost;
  final Future<List<Map<String, dynamic>>> Function(McpConnectionCredentials)?
  discoverTools;
  static const _uuid = Uuid();
  static final _cipher = AesGcm.with256bits();
  // Ignore the retired built-in on older accounts without deleting custom connections.
  static const _retiredCatalogId = 'feishu';
  final String _githubClientId, _githubClientSecret;
  static const _githubId = 'github-repositories-readonly';
  static final _githubToken = Uri.https(
    'github.com',
    '/login/oauth/access_token',
  );
  late final _githubRepositories = McpCatalogEntry(
    id: _githubId,
    name: 'GitHub MCP',
    description: '登录 GitHub，查看仓库文件、分支和提交记录。',
    url: Uri.parse('https://api.githubcopilot.com/mcp/x/repos/readonly'),
    version: '2026-11-30',
    runtime: 'remote_https',
    // The first-party GitHub entry always uses the account authorization flow.
    authMode: 'oauth',
    requiresClientSecret: true,
    sendResource: false,
    authorizeUrl: Uri.https('github.com', '/login/oauth/authorize'),
    tokenUrl: _githubToken,
    clientId: _githubClientId.isEmpty ? null : _githubClientId,
    clientSecret: _githubClientSecret.isEmpty ? null : _githubClientSecret,
    status: 'verified',
    repository: 'https://github.com/github/github-mcp-server',
    keywords: const ['GitHub', 'repository', '仓库', '代码'],
    toolEffects: const {
      'get_file_contents': ToolEffect.read,
      'list_branches': ToolEffect.read,
      'list_commits': ToolEffect.read,
      'search_repositories': ToolEffect.read,
      'search_code': ToolEffect.read,
    },
  );

  McpCatalogEntry? _policyEntry(McpConnectionCredentials connection) =>
      catalog()
          .where(
            (entry) =>
                entry.id == connection.catalogId &&
                entry.status == 'verified' &&
                entry.url == connection.url,
          )
          .firstOrNull;

  bool _hasPublicReadProfile(McpConnectionCredentials connection) =>
      connection.catalogId == null &&
      connection.bearerToken == null &&
      TrustedMcpReadProfiles.matchesEndpoint(connection.url);

  UserActionRule? userActionFor(
    McpConnectionCredentials connection,
    String tool,
    Object? inputSchema,
  ) {
    final rule = _policyEntry(connection)?.userActions[tool];
    return rule != null && rule.matchesSchema(inputSchema) ? rule : null;
  }

  ToolEffect effectFor(
    McpConnectionCredentials connection,
    String tool, {
    Object? inputSchema,
    Map<String, dynamic>? arguments,
  }) {
    final entry = _policyEntry(connection);
    if (entry == null &&
        _hasPublicReadProfile(connection) &&
        TrustedMcpReadProfiles.permits(tool, inputSchema, arguments))
      return ToolEffect.read;
    final effect = entry?.toolEffects[tool] ?? ToolEffect.unknown;
    // A remote server cannot claim our isolated task workspace as its own.
    return effect == ToolEffect.workspace ? ToolEffect.unknown : effect;
  }

  Map<String, dynamic> authorizationBinding(
    McpConnectionCredentials connection,
  ) => {
    'url': connection.url.toString(),
    'revision': connection.authorizationRevision,
    'catalog_id': _policyEntry(connection)?.id,
    'policy_version': _policyEntry(connection)?.version,
    'tool_effects': {
      for (final entry
          in _policyEntry(connection)?.toolEffects.entries ??
              const <MapEntry<String, ToolEffect>>[])
        entry.key: entry.value.name,
    },
    'user_action_rules': {
      for (final entry
          in _policyEntry(connection)?.userActions.entries ??
              const <MapEntry<String, UserActionRule>>[])
        entry.key: entry.value.fingerprint,
    },
    if (_hasPublicReadProfile(connection)) ...{
      'read_profile_id': TrustedMcpReadProfiles.id,
      'read_profile_version': TrustedMcpReadProfiles.version,
    },
    if (connection.isolated != null)
      'capability_version': connection.isolated!.versionId,
  };

  bool isCurrent(String tenantId, McpConnectionCredentials connection) {
    final isolated = connection.isolated;
    if (isolated != null) {
      if (isolated.capabilityId == null || isolated.versionId == null)
        return false;
      final record = store.get('cap/$tenantId/${isolated.capabilityId}')?.value;
      return record != null &&
          record['enabled'] != false &&
          record['deleted_at'] == null &&
          (record['versions'] as List? ?? const []).whereType<Map>().any(
            (version) =>
                version['id'] == isolated.versionId &&
                PackageDependencies.available(store, tenantId, version),
          );
    }
    final document = store.get(_key(tenantId, connection.id));
    if (document == null) return false;
    final value = document.value;
    return value['catalog_id'] != _retiredCatalogId &&
        value['enabled'] != false &&
        value['deleted_at'] == null &&
        (value['status'] == null || value['status'] == 'ready') &&
        value['url'] == connection.url.toString() &&
        value['catalog_id'] == connection.catalogId &&
        connection.authorizationRevision != null &&
        connection.authorizationRevision == _authorizationRevision(value);
  }

  String? currentAuthorizationRevision(String tenantId, String id) {
    final value = store.get(_key(tenantId, _safeId(id)))?.value;
    return value != null &&
            value['catalog_id'] != _retiredCatalogId &&
            value['enabled'] != false &&
            value['deleted_at'] == null &&
            value['status'] == 'ready'
        ? _authorizationRevision(value)
        : null;
  }

  // A deleted and recreated connection can have the same database revision.
  // Compare its activation and account as well inside the final transaction.
  void _checkCurrentSnapshot(String key, StoredDocument? previous) {
    final now = store.get(key);
    if (now?.revision != previous?.revision ||
        (now != null &&
            previous != null &&
            _authorizationRevision(now.value) !=
                _authorizationRevision(previous.value))) {
      throw RevisionConflict(key);
    }
  }

  String _authorizationRevision(Map<String, dynamic> value) {
    final endpoint = _endpointRevision(value);
    final activation = value['activation_id'];
    return activation == null
        ? endpoint
        : crypto.sha256
              .convert(utf8.encode('$endpoint/$activation'))
              .toString();
  }

  String _endpointRevision(Map<String, dynamic> value) {
    final encrypted = value['encrypted_bearer_token'] as Map?;
    // Health checks and presentation changes are not authorization changes.
    // Only values that select the endpoint/account enter this fingerprint.
    return crypto.sha256
        .convert(
          utf8.encode(
            jsonEncode({
              'url': value['url'],
              'catalog_id': value['catalog_id'],
              'credential':
                  value['oauth_grant_id'] ??
                  (encrypted == null
                      ? null
                      : {
                          for (final key in const [
                            'version',
                            'nonce',
                            'ciphertext',
                            'mac',
                          ])
                            key: encrypted[key],
                        }),
            }),
          ),
        )
        .toString();
  }

  List<McpCatalogEntry> catalog() {
    final entries = <McpCatalogEntry>[_githubRepositories];
    final raw = Platform.environment['XIAOQI_MCP_CATALOG_JSON'] ?? '[]';
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        entries.addAll(
          decoded
              .map(McpCatalogEntry.fromJson)
              .whereType<McpCatalogEntry>()
              .where(
                (entry) =>
                    entry.id != _githubRepositories.id &&
                    entry.id != _retiredCatalogId,
              ),
        );
      }
    } on FormatException {
      /* Keep the shipped entries when local config is absent. */
    }
    return entries;
  }

  McpCatalogEntry? _catalogPolicy(Uri url, Object? catalogId) {
    final entry = catalog()
        .where(
          (entry) =>
              catalogId == null ? entry.url == url : entry.id == catalogId,
        )
        .firstOrNull;
    if (catalogId != null && entry?.url != url) {
      throw const FormatException('市场连接的服务器地址由目录维护');
    }
    return entry;
  }

  List<Map<String, Object?>> list(String tenantId) => store
      .list('mcp/$tenantId/', limit: 100)
      .where((entry) => entry.$2.value['catalog_id'] != _retiredCatalogId)
      .map((entry) => _public(entry.$2))
      .toList(growable: false);

  Map<String, Object?> setEnabled(
    String tenantId,
    String id, {
    required bool enabled,
    required int expectedRevision,
  }) {
    final key = _key(tenantId, _safeId(id));
    return store.writeTransaction(() {
      final previous = store.get(key);
      if (previous == null || previous.value['deleted_at'] != null) {
        throw StateError('MCP 连接器不存在');
      }
      if (previous.revision != expectedRevision) throw RevisionConflict(key);
      if ((previous.value['enabled'] != false) == enabled) {
        return _public(previous);
      }
      return _public(
        store.put(key, {
          ...previous.value,
          'enabled': enabled,
          'activation_id': _uuid.v4(),
          'updated_at': DateTime.now().toUtc().toIso8601String(),
        }, expectedRevision),
      );
    });
  }

  Future<Map<String, Object?>> install(
    String tenantId,
    String catalogId,
  ) async {
    final entry = catalog().where((item) => item.id == catalogId).firstOrNull;
    if (entry == null) throw const FormatException('该 MCP 工具暂未支持');
    if (entry.status != 'verified') {
      throw const FormatException('该 MCP 工具尚未通过可用性验证');
    }
    if (entry.runtime != 'remote_https') {
      throw const FormatException('该 MCP 工具需要沙箱运行，当前版本暂未开放');
    }
    final remoteUrl = entry.url;
    if (remoteUrl == null) {
      throw const FormatException('该 MCP 工具缺少远程服务地址');
    }
    final existing = store
        .list('mcp/$tenantId/', limit: 100)
        .map((item) => item.$2)
        .where((item) => item.value['catalog_id'] == entry.id)
        .firstOrNull;
    if (existing != null) return _public(existing);
    final id = _uuid.v4();
    final now = DateTime.now().toUtc().toIso8601String();
    final value = <String, dynamic>{
      'id': id,
      'catalog_id': entry.id,
      'activation_id': _uuid.v4(),
      'name': entry.name,
      'keywords': entry.keywords,
      'url': remoteUrl.toString(),
      'version': entry.version,
      'runtime': entry.runtime,
      'auth_mode': entry.authMode,
      'status': entry.requiresLogin || entry.requiresBearer
          ? 'needs_login'
          : 'connecting',
      'created_at': now,
      'updated_at': now,
    };
    final installed = store.put(_key(tenantId, id), value, null);
    if (!entry.requiresLogin && !entry.requiresBearer) {
      final authorizationRevision = _authorizationRevision(value);
      late final List<Map<String, dynamic>> result;
      try {
        result = await _discoverTools(
          McpConnectionCredentials(
            id: id,
            name: entry.name,
            url: remoteUrl,
            bearerToken: null,
            catalogId: entry.id,
          ),
        );
        _requireDiscoveredTools(result);
      } on Object catch (error) {
        return _setStatus(
          tenantId,
          id,
          'failed',
          error: _safeError(error),
          authorizationRevision: authorizationRevision,
        );
      }
      return _setStatus(
        tenantId,
        id,
        'ready',
        tools: result,
        authorizationRevision: authorizationRevision,
      );
    }
    return _public(installed);
  }

  Future<Map<String, Object?>> startLogin(String tenantId, String id) async {
    final personal = PersonalApiGrant.isId(id);
    final key = personal
        ? PersonalApiGrant.key(tenantId, id)
        : _key(tenantId, id);
    final connection = await _read(
      tenantId,
      _safeId(id),
      privateApi: personal,
      allowUnready: true,
      renew: false,
    );
    var entry = personal
        ? null
        : _catalogPolicy(connection.url, connection.catalogId);
    if (entry != null &&
        (entry.status != 'verified' || !entry.authMethods.contains('oauth'))) {
      throw McpConnectionError.oauthUnavailable();
    }
    if (entry?.id == _githubId &&
        (connection.catalogId != _githubId ||
            _githubClientId.isEmpty ||
            _githubClientSecret.isEmpty)) {
      throw McpConnectionError.oauthUnavailable();
    }
    final saved = store.get(key)?.value;
    final dynamicLogin =
        entry?.usesDiscovery ?? (saved?['auth_mode'] == 'oauth');
    final redirect = _oauthRedirectUri(
      entry?.oauthRedirectPath ?? mcpOAuthCallbackPath,
    );
    if (dynamicLogin) {
      _requireCredentialEncryption();
      entry = await _McpOAuthDiscovery.resolve(
        store,
        connection.url,
        redirect,
        _oauthTransport,
        policy: entry,
        privateApi: personal,
        resourceMetadata: entry == null
            ? (saved?['resource_metadata'] as String?)
            : null,
        challengeScopes: entry == null && !personal
            ? (saved?['challenge_scopes'] as List?)?.cast<String>() ?? const []
            : const [],
      );
    }
    if (entry == null ||
        !entry.authMethods.contains('oauth') ||
        entry.authorizeUrl == null ||
        entry.tokenUrl == null ||
        entry.clientId?.trim().isNotEmpty != true ||
        (entry.requiresClientSecret &&
            entry.clientSecret?.trim().isNotEmpty != true) ||
        (entry.requireIssuer && entry.oauthIssuer == null)) {
      throw McpConnectionError.registrationRequired();
    }
    final authorizeUrl = entry.authorizeUrl!;
    final tokenUrl = entry.tokenUrl;
    final clientId = entry.clientId!;
    final scopes = _McpOAuthDiscovery.checkedScopes(entry.scopes);
    final sendResource = entry.sendResource;
    final loginEntry = entry;
    _requireCredentialEncryption();
    final redirectUri = redirect.toString();
    final state = _uuid.v4();
    // Public correlation only. Never persist OAuth state in Flutter or
    // accept the attempt id as proof of authorization.
    final attemptId = personal ? null : _uuid.v4();
    final verifier = base64Url
        .encode(List<int>.generate(32, (_) => Random.secure().nextInt(256)))
        .replaceAll('=', '');
    final challenge = base64Url
        .encode(crypto.sha256.convert(utf8.encode(verifier)).bytes)
        .replaceAll('=', '');
    final revision = store.writeTransaction(() {
      final current = store.get(key);
      if (current == null ||
          current.value['enabled'] == false ||
          _authorizationRevision(current.value) !=
              connection.authorizationRevision) {
        throw StateError('连接已变化，请重新开始授权');
      }
      _clearPending(tenantId, id);
      store.put('mcp-oauth-state/$state', {'tenant': tenantId}, null);
      store.put('mcp-oauth/$tenantId/$state', {
        'connection_id': connection.id,
        if (attemptId != null) 'oauth_attempt_id': attemptId,
        if (scopes.isNotEmpty) 'requested_scope': scopes.join(' '),
        if (personal) 'private_api': true,
        'catalog_id': connection.catalogId,
        'client_id': clientId,
        'token_url': tokenUrl.toString(),
        if (dynamicLogin) 'resource': connection.url.toString(),
        if (!dynamicLogin && sendResource) 'send_resource': true,
        if (!dynamicLogin) 'oauth_catalog_id': loginEntry.id,
        if (loginEntry.oauthIssuer != null)
          'issuer': loginEntry.oauthIssuer.toString(),
        if (loginEntry.requireIssuer) 'require_issuer': true,
        'verifier': verifier,
        'redirect_uri': redirectUri,
        'authorization_revision': connection.authorizationRevision,
        'created_at': DateTime.now().toUtc().toIso8601String(),
      }, null);
      return current.revision;
    });
    final query = <String, String>{
      ...authorizeUrl.queryParameters,
      'response_type': 'code',
      'client_id': clientId,
      'redirect_uri': redirectUri,
      'state': state,
      'code_challenge': challenge,
      'code_challenge_method': 'S256',
      if (sendResource) 'resource': connection.url.toString(),
      if (scopes.isNotEmpty) 'scope': scopes.join(' '),
    };
    return {
      'auth_url': authorizeUrl.replace(queryParameters: query).toString(),
      if (attemptId != null) 'oauth_attempt_id': attemptId,
      'revision': revision,
    };
  }

  Future<Map<String, Object?>> reconnect(String tenantId, String id) async {
    final connection = await _read(tenantId, _safeId(id), allowUnready: true);
    try {
      final tools = await _discoverTools(connection);
      _requireDiscoveredTools(tools);
      return await _setStatus(
        tenantId,
        connection.id,
        'ready',
        tools: tools,
        authorizationRevision: connection.authorizationRevision,
      );
    } on Object catch (error) {
      return await _setStatus(
        tenantId,
        connection.id,
        'failed',
        error: _safeError(error),
        authorizationRevision: connection.authorizationRevision,
      );
    }
  }

  Future<Map<String, Object?>> save(
    String tenantId,
    Map<String, dynamic> input,
  ) async {
    final name = input['name']?.toString().trim() ?? '';
    if (name.isEmpty || name.length > 80) {
      throw const FormatException('连接名称需为 1–80 个字符');
    }
    final url = parseRemoteUrl(input['url']?.toString() ?? '');
    final id = input['id']?.toString().trim().isNotEmpty == true
        ? _safeId(input['id'])
        : _uuid.v4();
    if (PersonalApiGrant.isId(id)) throw const FormatException('请使用新的连接编号');
    final key = _key(tenantId, id);
    final previous = store.get(key);
    if (input.containsKey('revision') &&
        (previous == null || input['revision'] != previous.revision)) {
      throw RevisionConflict(key);
    }
    final priorEndpoint = Uri.tryParse(
      previous?.value['url']?.toString() ?? '',
    );
    if (previous?.value['catalog_id'] != null && priorEndpoint != url) {
      throw const FormatException('市场连接的服务器地址由目录维护');
    }
    final keywords = input.containsKey('keywords')
        ? parseCapabilityKeywords(input['keywords'])
        : previous?.value['keywords'] ?? const <String>[];
    if (previous?.value['catalog_id'] != null &&
        (input.containsKey('icon') || input.containsKey('presentation'))) {
      throw const FormatException('市场连接的展示资料由发布者维护');
    }
    final rawIcon =
        input['icon'] ?? previous?.value['icon'] ?? const {'icon_asset': 'mcp'};
    if (rawIcon is! Map) throw const FormatException('连接图标格式无效');
    final checkedIcon = normalizeSkillPresentation({
      'icon_asset': rawIcon['icon_asset'] ?? 'mcp',
      'icon_data': rawIcon['icon_data'] ?? '',
    });
    final Map? presentation;
    if (input.containsKey('presentation')) {
      final rawForm = input['presentation'];
      final form = normalizeSkillPresentation(rawForm);
      final previousForm = previous?.value['presentation'];
      presentation = {
        for (final field in const [
          'short_description',
          'display_developer',
          'display_version',
          'display_source',
          'project_url',
          'project_label',
          'examples',
        ])
          if (form.containsKey(field)) field: form[field],
        if (rawForm is Map && rawForm.containsKey('introduction'))
          'introduction': form['introduction']
        else if (previousForm is Map &&
            previousForm.containsKey('introduction'))
          'introduction': previousForm['introduction'],
      };
    } else {
      presentation = previous?.value['presentation'] as Map?;
    }
    final suppliedToken = _validatedToken(input['bearer_token']);
    final catalogId = previous?.value['catalog_id'] as String?;
    final policy = _catalogPolicy(url, catalogId);
    if (input['auth_mode'] == 'bearer' &&
        suppliedToken == null &&
        previous?.value['encrypted_bearer_token'] == null) {
      throw const FormatException('请先填写访问令牌');
    }
    if (suppliedToken != null &&
        policy != null &&
        !policy.authMethods.contains('bearer')) {
      throw const FormatException('该连接器不支持个人访问令牌');
    }
    if (input['auth_mode'] == 'oauth' &&
        policy != null &&
        !policy.authMethods.contains('oauth')) {
      throw const FormatException('该连接器不支持账号授权');
    }
    if (previous?.value['enabled'] == false && suppliedToken != null) {
      throw StateError('连接器已停用，请先启用');
    }
    if (suppliedToken == null &&
        previous?.value['encrypted_bearer_token'] != null &&
        priorEndpoint != url) {
      throw const FormatException('服务器地址已改变，请重新填写访问令牌');
    }
    final encrypted = suppliedToken == null || suppliedToken.isEmpty
        ? previous?.value['encrypted_bearer_token']
        : await _encrypt(suppliedToken);
    List<Map<String, dynamic>>? verified;
    if (suppliedToken != null &&
        (previous != null ||
            policy != null ||
            input['auth_mode'] == 'bearer')) {
      _checkCurrentSnapshot(key, previous);
      try {
        verified = await _discoverTools(
          McpConnectionCredentials(
            id: id,
            name: name,
            url: url,
            catalogId: catalogId,
            bearerToken: suppliedToken,
          ),
        );
        _requireDiscoveredTools(verified);
      } on Object catch (error) {
        // Verify replacements before removing a working grant or its directory.
        throw _connectionFailure(error);
      }
    }
    final now = DateTime.now().toUtc().toIso8601String();
    final value = <String, dynamic>{
      ...?previous?.value,
      if (previous == null) 'activation_id': _uuid.v4(),
      'id': id,
      'name': name,
      'keywords': keywords,
      'icon': {
        'icon_asset': checkedIcon['icon_asset'],
        'icon_data': checkedIcon['icon_data'],
      },
      if (presentation != null) 'presentation': presentation,
      if (input.containsKey('presentation')) 'auto_presentation': false,
      'url': url.toString(),
      if (encrypted != null) 'encrypted_bearer_token': encrypted,
      'created_at': previous?.value['created_at'] ?? now,
      'updated_at': now,
    };
    if (priorEndpoint != url) {
      value.remove('has_connected');
    } else if (previous != null && _hasConnected(previous.value)) {
      value['has_connected'] = true;
    }
    if (priorEndpoint != url || suppliedToken != null) {
      _clearGrant(value);
      value.remove('resource_metadata');
      value.remove('challenge_scopes');
      if (suppliedToken != null) {
        value['auth_mode'] = 'bearer';
      } else if (catalogId == null) {
        value['auth_mode'] = 'none';
      }
      value.remove('tool_count');
      value.remove('tools');
      value.remove('error');
      if (input['auth_mode'] == 'none' ||
          verified != null ||
          presentation != null ||
          previous?.value['status'] != null) {
        value['status'] = 'connecting';
      }
    }
    if (previous?.value['catalog_id'] == null &&
        input['auth_mode'] == 'oauth' &&
        suppliedToken == null &&
        encrypted == null) {
      value['auth_mode'] = 'oauth';
      value['status'] = 'needs_login';
      value.remove('resource_metadata');
      value.remove('challenge_scopes');
      if (input['resource_metadata'] case final String metadata) {
        value['resource_metadata'] = _McpOAuthDiscovery.checkedMetadataUrl(
          url,
          metadata,
        ).toString();
      }
      if (input['oauth_hint'] case final String hint) {
        value['challenge_scopes'] = await _readChallenge(
          hint,
          tenantId,
          url,
          value['resource_metadata'] as String?,
        );
      }
    }
    final saved = store.writeTransaction(() {
      _checkCurrentSnapshot(key, previous);
      final saved = store.put(key, value, previous?.revision);
      if (priorEndpoint != url ||
          suppliedToken != null ||
          (input['auth_mode'] == 'oauth' && encrypted == null)) {
        _clearPending(tenantId, id);
        store.delete(_toolsKey(tenantId, id));
      }
      return saved;
    });
    if (verified != null) {
      return _setStatus(
        tenantId,
        id,
        'ready',
        tools: verified,
        authorizationRevision: _authorizationRevision(value),
      );
    }
    return _public(saved);
  }

  void _clearPending(String tenant, String id) {
    String? cursor;
    final now = DateTime.now().toUtc();
    while (true) {
      final page = store.list(
        'mcp-oauth/$tenant/',
        afterKey: cursor,
        limit: 128,
      );
      for (final (key, doc) in page) {
        final created = DateTime.tryParse(
          doc.value['created_at']?.toString() ?? '',
        );
        if (doc.value['connection_id'] == id ||
            created == null ||
            now.difference(created) > const Duration(minutes: 10)) {
          store.delete(key, expectedRevision: doc.revision);
          store.delete('mcp-oauth-state/${key.split('/').last}');
        }
      }
      if (page.length < 128) break;
      cursor = page.last.$1;
    }
  }

  bool cancelLogin(String tenant, String id, String state) {
    _safeId(id);
    if (!RegExp(r'^[A-Za-z0-9_-]{1,128}$').hasMatch(state)) {
      throw const FormatException('无效的授权状态');
    }
    return store.writeTransaction(() {
      final path = 'mcp-oauth/$tenant/$state';
      final pending = store.get(path);
      if (pending == null || pending.value['connection_id'] != id) return false;
      store.delete(path, expectedRevision: pending.revision);
      store.delete('mcp-oauth-state/$state');
      return true;
    });
  }

  bool delete(String tenantId, String id) {
    final key = _key(tenantId, _safeId(id));
    return store.writeTransaction(() {
      final previous = store.get(key);
      if (previous == null) return false;
      _clearPending(tenantId, id);
      store.delete(_toolsKey(tenantId, id));
      return store.delete(key, expectedRevision: previous.revision);
    });
  }

  Future<Map<String, Object?>> test(String tenantId, String id) async {
    if (PersonalApiGrant.isId(id)) {
      final doc = store.get(PersonalApiGrant.key(tenantId, id));
      if (doc == null) throw StateError('工具已变化，请重新确认');
      return {'connection': PersonalApiGrant.publicStatus(doc)};
    }
    final connection = await _read(tenantId, _safeId(id), allowUnready: true);
    late final List<Map<String, dynamic>> tools;
    try {
      tools = await _discoverTools(connection);
      _requireDiscoveredTools(tools);
    } on Object catch (error) {
      final failure =
          error is McpAuthDenied &&
              error.status == 401 &&
              connection.bearerToken == null &&
              connection.catalogId == null &&
              (store.get(_key(tenantId, id))?.value['auth_mode'] ?? 'none') ==
                  'none'
          ? McpConnectionError('auth_required', '该服务现在需要授权，请重新连接。')
          : _connectionFailure(error);
      await _setStatus(
        tenantId,
        connection.id,
        'failed',
        error: failure.message,
        authorizationRevision: connection.authorizationRevision,
      );
      throw failure;
    }
    await _setStatus(
      tenantId,
      connection.id,
      'ready',
      tools: tools,
      authorizationRevision: connection.authorizationRevision,
    );
    return {
      'connection_id': connection.id,
      'name': connection.name,
      'tool_count': tools.length,
      'tools': _toolPresentation(tools),
    };
  }

  static String? _validatedToken(Object? raw) {
    if (raw == null) return null;
    if (raw is! String ||
        raw.length > 4096 ||
        RegExp(r'[\r\n]').hasMatch(raw)) {
      throw const FormatException('访问令牌格式无效');
    }
    return raw.trim().isEmpty ? null : raw.trim();
  }

  // Preserve only the scope requested by the MCP challenge across preview
  // and save. A client cannot add scopes or move the hint to another account.
  Future<String> _sealChallenge(
    String tenant,
    Uri url,
    String? metadata,
    String scope,
  ) async {
    final scopes = _McpOAuthDiscovery.checkedScopes(scope.split(RegExp(r' +')));
    final sealed = await _encrypt(
      jsonEncode({
        'challenge': [tenant, url.toString(), metadata],
        'scopes': scopes,
        'expires': DateTime.now()
            .add(const Duration(minutes: 10))
            .millisecondsSinceEpoch,
      }),
    );
    return base64Url.encode(utf8.encode(jsonEncode(sealed)));
  }

  Future<List<String>> _readChallenge(
    String hint,
    String tenant,
    Uri url,
    String? metadata,
  ) async {
    try {
      if (hint.length > 16384) throw const FormatException();
      final envelope = jsonDecode(utf8.decode(base64Url.decode(hint))) as Map;
      final data = jsonDecode(await _decrypt(envelope)) as Map;
      if (jsonEncode(data['challenge']) ==
              jsonEncode([tenant, url.toString(), metadata]) &&
          (data['expires'] as int) > DateTime.now().millisecondsSinceEpoch) {
        return _McpOAuthDiscovery.checkedScopes(
          (data['scopes'] as List).cast<String>(),
        );
      }
    } on Object {
      // Invalid and expired hints have the same safe recovery.
    }
    throw const FormatException('授权请求已失效，请重新检查连接。');
  }

  Future<Map<String, Object?>> testDraft(
    String tenantId,
    Map<String, dynamic> input,
  ) async {
    final name = input['name']?.toString().trim() ?? '';
    if (name.isEmpty || name.length > 80) {
      throw const FormatException('连接名称需为 1–80 个字符');
    }
    final url = parseRemoteUrl(input['url']?.toString() ?? '');
    final suppliedToken = _validatedToken(input['bearer_token']);
    var token = suppliedToken;
    String? catalogId;
    if (input['id'] != null) {
      final id = _safeId(input['id']);
      final previous = store.get(_key(tenantId, id));
      if (previous == null ||
          previous.value['enabled'] == false ||
          previous.value['deleted_at'] != null) {
        throw StateError('连接器不存在或已停用，请刷新后重试');
      }
      catalogId = previous.value['catalog_id'] as String?;
      if (url.toString() != previous.value['url'] &&
          (catalogId != null ||
              (token == null &&
                  previous.value['encrypted_bearer_token'] != null))) {
        throw const FormatException('服务器地址已改变，请重新填写访问令牌后测试');
      }
      // A new PAT must not refresh or decrypt the previous account's grant.
      if (token == null && url.toString() == previous.value['url']) {
        final current = await _read(tenantId, id, allowUnready: true);
        if (url != current.url) throw StateError('连接已变化，请重新验证');
        token = current.bearerToken;
      }
    }
    final entry = _catalogPolicy(url, catalogId);
    if (suppliedToken != null &&
        entry != null &&
        !entry.authMethods.contains('bearer')) {
      throw const FormatException('该连接器不支持个人访问令牌');
    }
    Map<String, Object?> login(
      String mode, {
      String? resourceMetadata,
      String? oauthHint,
    }) => {
      'name': name,
      'saved': false,
      'status': 'needs_login',
      'auth_mode': mode,
      'auth_methods': entry?.authMethods ?? [mode],
      if (entry != null) 'catalog_id': entry.id,
      if (resourceMetadata != null) 'resource_metadata': resourceMetadata,
      if (oauthHint != null) 'oauth_hint': oauthHint,
    };
    if (token == null && entry != null && entry.authMode != 'none') {
      return login(entry.authMode);
    }
    try {
      String? upstream;
      final tools = await _discoverTools(
        McpConnectionCredentials(
          id: 'preview-${_uuid.v4()}',
          name: name,
          url: url,
          bearerToken: token,
        ),
        onName: (text) => upstream = text,
      );
      return {
        if (upstream != null) 'server_name': upstream,
        'name': name,
        'saved': false,
        'status': tools.isEmpty ? 'unavailable' : 'preview',
        'tool_count': tools.length,
        'tools': _toolPresentation(tools),
      };
    } on Object catch (error) {
      if (token != null || error is! McpAuthDenied || error.status != 401) {
        throw _connectionFailure(error);
      }
      if (entry != null) throw McpConnectionError.oauthUnavailable();
      try {
        await _McpOAuthDiscovery.metadata(
          url,
          _oauthTransport,
          resourceMetadata: error.resourceMetadata,
        );
        final scope = error.scope?.trim();
        return login(
          'oauth',
          resourceMetadata: error.resourceMetadata,
          oauthHint: scope == null || scope.isEmpty
              ? null
              : await _sealChallenge(
                  tenantId,
                  url,
                  error.resourceMetadata,
                  scope,
                ),
        );
      } on McpMetadataNotFound {
        if (error.bearer && error.resourceMetadata == null) {
          return login('bearer');
        }
        throw McpConnectionError.oauthUnavailable();
      } on McpConnectionError {
        rethrow;
      } on FormatException {
        // Broken/unsupported OAuth discovery is not evidence of PAT support.
        throw McpConnectionError.oauthUnavailable();
      } on Object {
        throw McpConnectionError.failed();
      }
    }
  }

  Future<String> oauthCallback(Map<String, String> query) async {
    final state = query['state']?.trim() ?? '';
    if (!RegExp(r'^[A-Za-z0-9_-]{1,128}$').hasMatch(state)) {
      return _oauthPage('登录失败', '缺少授权状态，请重新开始登录。');
    }
    final index = 'mcp-oauth-state/$state';
    final tenant = store.get(index)?.value['tenant'];
    // A callback initiated by the previous release has no state index.
    final path = tenant is String
        ? 'mcp-oauth/$tenant/$state'
        : store
              .list('mcp-oauth/', limit: 1000)
              .where((item) => item.$1.endsWith('/$state'))
              .firstOrNull
              ?.$1;
    final pending = path == null ? null : store.get(path);
    if (pending == null || path == null || pending.value['exchanging'] == true)
      return _oauthPage('登录已过期', '请回到 π 重新点击“登录”。');
    final tenantId = path.split('/')[1];
    // Claim the one-time state before the first await, but keep the pending
    // record cancellable until the verified credentials are committed.
    final claimed = store.put(path, {
      ...pending.value,
      'exchanging': true,
    }, pending.revision);
    bool stillPending() => store.get(path)?.revision == claimed.revision;
    try {
      return await _finishLogin(tenantId, pending.value, query, stillPending);
    } finally {
      store.writeTransaction(() {
        if (stillPending()) {
          store.delete(path, expectedRevision: claimed.revision);
          store.delete(index);
        }
      });
    }
  }

  Future<String> _finishLogin(
    String tenantId,
    Map<String, dynamic> pendingValue,
    Map<String, String> query,
    bool Function() stillPending,
  ) async {
    final code = query['code']?.trim() ?? '';
    final oauthError = query['error']?.trim();
    if (pendingValue['catalog_id'] == _retiredCatalogId) {
      return _oauthPage('连接器已下架', '请返回 π 选择其他连接器。');
    }
    final connectionId = pendingValue['connection_id']?.toString() ?? '';
    if (tenantId.isEmpty ||
        connectionId.isEmpty ||
        code.isEmpty ||
        oauthError?.isNotEmpty == true) {
      final cancelled =
          oauthError == 'access_denied' ||
          (code.isEmpty && oauthError?.isNotEmpty != true);
      return _oauthPage(
        '登录未完成',
        cancelled ? '授权被取消，请回到 π 重试。' : '授权未完成，请回到 π 重试。',
        status: cancelled ? 'cancelled' : 'failed',
      );
    }
    final redirectUri = pendingValue['redirect_uri'];
    if (redirectUri is! String || redirectUri.isEmpty) {
      return _oauthPage('登录已过期', '请回到 π 重新点击“登录”。');
    }
    final created = DateTime.tryParse(
      pendingValue['created_at']?.toString() ?? '',
    );
    if (created == null ||
        DateTime.now().toUtc().difference(created) >
            const Duration(minutes: 10)) {
      return _oauthPage('登录已过期', '请重新授权。');
    }
    final dynamicLogin = pendingValue['resource'] is String;
    final sendResource = dynamicLogin || pendingValue['send_resource'] == true;
    if ((pendingValue['require_issuer'] == true && query['iss'] == null) ||
        (query['iss'] != null &&
            pendingValue['issuer'] != null &&
            query['iss'] != pendingValue['issuer'])) {
      return _oauthPage('登录失败', '授权服务与本次登录不匹配，请重新授权。');
    }
    final entry = dynamicLogin
        ? McpCatalogEntry(
            id: pendingValue['catalog_id'] as String? ?? 'custom',
            name: '',
            description: '',
            url: parseRemoteUrl(pendingValue['resource'] as String),
            version: '1',
            runtime: 'remote_https',
            authMode: 'oauth',
            status: 'verified',
            clientId: pendingValue['client_id'] as String,
            tokenUrl: parseRemoteUrl(pendingValue['token_url'] as String),
          )
        : catalog()
              .where(
                (item) =>
                    item.id ==
                    (pendingValue['oauth_catalog_id'] ??
                        pendingValue['catalog_id']),
              )
              .firstOrNull;
    if (entry == null || entry.tokenUrl == null || entry.clientId == null) {
      return _oauthPage('登录暂不可用', '该工具的登录配置不完整，请稍后重试。');
    }
    final github = entry.id == _githubId;
    if ((!dynamicLogin &&
            (entry.status != 'verified' ||
                !entry.authMethods.contains('oauth') ||
                (entry.requiresClientSecret &&
                    entry.clientSecret?.trim().isNotEmpty != true) ||
                (pendingValue['issuer'] != null &&
                    pendingValue['issuer'] !=
                        entry.oauthIssuer?.toString()))) ||
        (github &&
            (dynamicLogin ||
                entry.clientSecret == null ||
                entry.clientId != pendingValue['client_id'] ||
                entry.tokenUrl != _githubToken)) ||
        (pendingValue['client_id'] != null &&
            pendingValue['client_id'] != entry.clientId) ||
        (pendingValue['token_url'] != null &&
            pendingValue['token_url'] != entry.tokenUrl.toString())) {
      return _oauthPage('登录配置已变化', '请重新授权。');
    }
    final personal = pendingValue['private_api'] == true;
    final key = personal
        ? PersonalApiGrant.key(tenantId, connectionId)
        : _key(tenantId, connectionId);
    bool matchesLogin(StoredDocument? document) =>
        stillPending() &&
        document != null &&
        document.value['catalog_id'] == pendingValue['catalog_id'] &&
        document.value['enabled'] != false &&
        document.value['url'] == entry.url.toString() &&
        _authorizationRevision(document.value) ==
            pendingValue['authorization_revision'];
    if (!matchesLogin(store.get(key))) {
      return _oauthPage('连接已变化', '请重新授权当前连接。');
    }
    late final Map<String, dynamic> tokenBody;
    try {
      final form = <String, String>{
        'grant_type': 'authorization_code',
        'code': code,
        'client_id': entry.clientId!,
        if (entry.clientSecret != null) 'client_secret': entry.clientSecret!,
        if (sendResource) 'resource': entry.url.toString(),
        'redirect_uri': redirectUri,
        'code_verifier': pendingValue['verifier'] as String,
      };
      tokenBody = await _oauthTransport(entry.tokenUrl!, form: form);
    } on Object {
      return _oauthPage('登录失败', '服务商未完成授权，请回到 π 重试。');
    }
    final accessToken = tokenBody['access_token'] is String
        ? tokenBody['access_token'] as String
        : null;
    if (accessToken == null ||
        accessToken.trim().isEmpty ||
        accessToken.length > 16384 ||
        accessToken.contains(RegExp(r'[\r\n]')) ||
        (tokenBody['token_type']?.toString().toLowerCase() ?? 'bearer') !=
            'bearer') {
      return _oauthPage('登录失败', '服务商没有返回有效授权，请重新登录。');
    }
    final document = store.get(key);
    if (document == null) return _oauthPage('连接器不存在', '请回到 π 重新安装。');
    if (!matchesLogin(document)) {
      return _oauthPage('连接已变化', '请回到 π 重新授权当前连接。');
    }
    final value = Map<String, dynamic>.from(document.value)
      ..['encrypted_bearer_token'] = await _encrypt(accessToken)
      ..['auth_mode'] = 'oauth'
      ..['status'] = 'connecting'
      ..['error'] = null
      ..remove('tool_count')
      ..remove('tools')
      ..['updated_at'] = DateTime.now().toUtc().toIso8601String();
    if (!personal) value['has_connected'] = _hasConnected(document.value);
    _clearGrant(value);
    value['oauth_grant_id'] = _uuid.v4();
    if (!personal && pendingValue['oauth_attempt_id'] is String) {
      value['oauth_attempt_id'] = pendingValue['oauth_attempt_id'];
    }
    await _storeGrant(
      value,
      tokenBody,
      clientId: entry.clientId!,
      tokenUrl: entry.tokenUrl!,
      resource: entry.url!,
      registered: !dynamicLogin,
      sendResource: sendResource,
      requestedScope: pendingValue['requested_scope'] as String?,
    );
    // Never probe a personal REST action. For MCP, finish discovery before
    // replacing an existing account, including when switching away from PAT.
    List<Map<String, dynamic>>? tools;
    if (!personal) {
      if (!matchesLogin(store.get(key))) {
        return _oauthPage('连接已变化', '请重新授权当前连接。');
      }
      try {
        tools = await _discoverTools(
          McpConnectionCredentials(
            id: connectionId,
            name: value['name'] as String,
            url: entry.url!,
            bearerToken: accessToken,
            catalogId: value['catalog_id'] as String?,
          ),
        );
        _requireDiscoveredTools(tools);
      } on Object catch (error) {
        final failure = _connectionFailure(error);
        if (_hasConnected(document.value) ||
            document.value['status'] == 'ready' ||
            failure.code == 'invalid_token' ||
            failure.code == 'insufficient_scope') {
          return _oauthPage('连接失败', '新授权未能读取工具，原有连接未更改。');
        }
        // First authorization succeeded, but tools/list may have timed out.
        // Keep the encrypted grant so a retry can verify it without login.
        value['status'] = 'failed';
        value['error'] = failure.message;
      }
    }
    if (store.get(key)?.revision != document.revision ||
        !matchesLogin(store.get(key))) {
      return _oauthPage('连接已变化', '请重新授权当前连接。');
    }
    store.writeTransaction(() {
      if (personal) {
        value['status'] = 'ready';
        value['tool_count'] = 1;
      }
      store.put(key, value, document.revision);
      final state = query['state']!.trim();
      store.delete('mcp-oauth/$tenantId/$state');
      store.delete('mcp-oauth-state/$state');
      if (!personal) store.delete(_toolsKey(tenantId, connectionId));
    });
    if (personal)
      return _oauthPage('登录成功', '请回到 π 确认本次操作。', status: 'complete');
    if (value['status'] == 'failed') {
      return _oauthPage('暂时无法读取工具', '授权已完成。请返回 π 重试检查连接。');
    }
    try {
      await _setStatus(
        tenantId,
        connectionId,
        'ready',
        tools: tools!,
        authorizationRevision: _authorizationRevision(value),
      );
      return _oauthPage('登录成功', '连接已就绪，可以返回 π 使用。', status: 'complete');
    } on RevisionConflict {
      return _oauthPage('连接已变化', '请回到 π 刷新连接状态。');
    }
  }

  Future<List<Map<String, dynamic>>> _discoverTools(
    McpConnectionCredentials connection, {
    void Function(String name)? onName,
  }) async {
    if (discoverTools != null) {
      final tools = await discoverTools!(connection);
      connection.checkRemoteData(tools, catalog: true);
      return tools;
    }
    McpAuthDenied? denied;
    GenkitMcpClient? client;
    try {
      client = await connect(
        connection,
        onAuthResponse: (error) => denied = error,
      );
      await client.ready().timeout(const Duration(seconds: 20));
      final name = client.serverName.trim();
      connection.checkRemoteData(name, catalog: true);
      if (name.isNotEmpty &&
          name.length <= 80 &&
          !name.startsWith('xiaoqi-') &&
          !RegExp(r'[\x00-\x1f<>]').hasMatch(name))
        onName?.call(name);
      return await connection.checkedDirectory(client);
    } on Object {
      if (denied != null) throw denied!;
      rethrow;
    } finally {
      await client?.close();
    }
  }

  static void _requireDiscoveredTools(List<Map<String, dynamic>> tools) {
    if (tools.isEmpty)
      throw McpConnectionError('no_tools', '连接后没有发现可用的 MCP 工具');
  }

  static List<Map<String, Object?>> _toolPresentation(
    List<Map<String, dynamic>> tools,
  ) => [
    for (final tool in tools)
      {
        'name': tool['name']?.toString() ?? '',
        'description': tool['description']?.toString() ?? '',
        if (tool['inputSchema'] is Map) 'inputSchema': tool['inputSchema'],
      },
  ];

  static String _toolsKey(String tenantId, String id) =>
      'mcp-tools/$tenantId/$id';

  List<Map<String, Object?>> storedTools(
    String tenantId,
    String id, {
    String? toolName,
  }) {
    final record = store.get(_key(tenantId, _safeId(id)))?.value;
    if (record == null) throw StateError('MCP 连接器不存在');
    if (record['status'] != 'ready') return const [];
    final catalog = store.get(_toolsKey(tenantId, id))?.value;
    if (catalog?['authorization_revision'] != _endpointRevision(record)) {
      return const [];
    }
    final items = (catalog?['items'] as List? ?? const []).whereType<Map>();
    if (toolName != null) {
      final item = items.where((item) => item['name'] == toolName).firstOrNull;
      return item == null ? const [] : [Map<String, Object?>.from(item)];
    }
    return items.map(_toolSummary).toList(growable: false);
  }

  static Map<String, Object?> _toolSummary(Map tool) => {
    'name': tool['name'],
    'description': String.fromCharCodes(
      (tool['description'] as String).runes.take(256),
    ),
  };

  Future<Map<String, Object?>> _setStatus(
    String tenantId,
    String id,
    String status, {
    List<Map<String, dynamic>>? tools,
    String? error,
    String? authorizationRevision,
  }) async {
    final key = _key(tenantId, id);
    final previous = store.get(key);
    if (previous == null) throw StateError('MCP 连接器不存在，请刷新后重新选择');
    if (authorizationRevision != null &&
        authorizationRevision != _authorizationRevision(previous.value)) {
      throw StateError('MCP 连接授权已变化，请重新检查');
    }
    final value = Map<String, dynamic>.from(previous.value)
      ..['has_connected'] = _hasConnected(previous.value)
      ..['status'] = status
      ..['updated_at'] = DateTime.now().toUtc().toIso8601String();
    final toolKey = _toolsKey(tenantId, id);
    final presentation = tools == null ? null : _toolPresentation(tools);
    if (status == 'ready' && presentation != null) {
      if (discoverTools == null &&
          value['catalog_id'] == null &&
          (value['presentation'] == null ||
              value['auto_presentation'] == true)) {
        final generated = await CapabilityPresentationGenerator().generate(
          kind: 'mcp',
          title: value['name'] as String,
          facts: presentation,
        );
        if (generated.isNotEmpty) {
          value['presentation'] = generated;
          value['auto_presentation'] = true;
        } else if (value['auto_presentation'] == true) {
          value.remove('presentation');
        }
      }
      if (presentation.isNotEmpty) value['has_connected'] = true;
      value['tool_count'] = presentation.length;
      value['tools'] = presentation
          .where((tool) => (tool['name'] as String).length <= 128)
          .take(5)
          .map(_toolSummary)
          .toList(growable: false);
    } else if (status != 'ready') {
      value.remove('tool_count');
      value.remove('tools');
    }
    if (error != null) {
      value['error'] = error;
    } else {
      value.remove('error');
    }
    final saved = store.writeTransaction(() {
      _checkCurrentSnapshot(key, previous);
      final saved = store.put(key, value, previous.revision);
      if (status == 'ready' && presentation != null) {
        store.put(toolKey, {
          'authorization_revision': _endpointRevision(value),
          'items': presentation,
        }, store.get(toolKey)?.revision);
      } else if (status != 'ready') {
        store.delete(toolKey);
      }
      return saved;
    });
    return _public(saved);
  }

  static McpConnectionError _connectionFailure(Object error) => switch (error) {
    McpConnectionError() => error,
    McpAuthDenied(status: 401) => McpConnectionError(
      'invalid_token',
      '令牌无效或已过期，请更换后重试。',
    ),
    McpAuthDenied(status: 403) => McpConnectionError(
      'insufficient_scope',
      '当前授权没有访问该服务的权限。',
    ),
    _ => McpConnectionError.failed(),
  };

  static String _safeError(Object error) => _connectionFailure(error).message;

  Map<String, Object> oauthClientMetadata() => {
    'client_id': _oauthRedirectUri(mcpOAuthClientMetadataPath).toString(),
    'client_name': 'π',
    'client_uri': _oauthRedirectUri('/').toString(),
    'redirect_uris': [
      _oauthRedirectUri(mcpOAuthCallbackPath).toString(),
      _oauthRedirectUri(mcpStandardOAuthCallbackPath).toString(),
    ],
    'grant_types': ['authorization_code', 'refresh_token'],
    'response_types': ['code'],
    'token_endpoint_auth_method': 'none',
  };

  Uri _oauthRedirectUri(String path) {
    final host = _publicHost?.trim() ?? '';
    final base = Uri.tryParse(host.contains('://') ? host : 'https://$host');
    if (base == null ||
        base.host.isEmpty ||
        base.scheme != 'https' ||
        base.userInfo.isNotEmpty ||
        base.hasQuery ||
        base.hasFragment ||
        (base.path.isNotEmpty && base.path != '/') ||
        base.port < 1 ||
        base.port > 65535) {
      throw McpConnectionError.oauthUnavailable();
    }
    return Uri(
      scheme: base.scheme,
      host: base.host,
      port: base.hasPort ? base.port : null,
      path: path,
    );
  }

  static String _oauthPage(
    String title,
    String message, {
    String status = 'failed',
  }) {
    // A return only asks the app to recheck its pending login. Never forward
    // query parameters or launch the app on an invalid or replayed callback.
    final link = 'xiaoqi://mcp/oauth?status=$status';
    final redirect = status == 'complete'
        ? '<meta http-equiv="refresh" content="0;url=$link">'
        : '';
    return '<!doctype html><html lang="zh-CN"><head><meta charset="utf-8">'
        '<meta name="viewport" content="width=device-width,initial-scale=1">'
        '$redirect<title>$title</title>'
        '<style>body{font-family:system-ui;padding:32px 12px;color:#20242b}'
        'main{max-width:520px;margin:auto}p{line-height:1.6}'
        'a{display:inline-block;margin-top:16px;padding:14px 28px;'
        'border-radius:12px;background:#171717;color:white;text-decoration:none}</style>'
        '</head><body><main><h1>$title</h1><p>$message</p>'
        '<a href="$link">返回 π</a></main></body></html>';
  }

  Future<GenkitMcpClient> connect(
    McpConnectionCredentials connection, {
    McpNotificationHandler? notificationHandler,
    void Function(McpAuthDenied?)? onAuthResponse,
  }) async {
    final endpoint = parseRemoteUrl(connection.url.toString());
    await _checkPublicEndpoint(endpoint);
    final client = createRemoteMcpClient(
      McpClientOptions(
        name: 'xiaoqi-${connection.id}',
        serverName: connection.id.startsWith('preview-')
            ? null
            : connection.name,
        notificationHandler: notificationHandler,
        mcpServer: connection.serverConfig(),
      ),
      httpClient: () => IOClient(publicClient(endpoint)),
      onAuthResponse: onAuthResponse,
    );
    try {
      await client.ready().timeout(const Duration(seconds: 20));
      return client;
    } on Object {
      await client.close();
      rethrow;
    }
  }

  Future<List<McpConnectionCredentials>> selected(
    String tenantId,
    Object? rawIds,
  ) async {
    if (rawIds == null) return const [];
    if (rawIds is! List) {
      throw const FormatException('一次最多选择 8 个 MCP 连接器');
    }
    final ids = rawIds
        .map((raw) => _safeId(raw is Map ? raw['id'] : raw))
        .toSet();
    if (ids.length > 8) throw const FormatException('一次最多选择 8 个 MCP 连接器');
    final result = <McpConnectionCredentials>[];
    for (final id in ids) {
      result.add(await _read(tenantId, id));
    }
    return result;
  }

  /// A broken component must not prevent the other selected components loading.
  /// Invalid request structure remains an error; per-connection failures contain
  /// only safe recovery information, never decrypted credentials or exceptions.
  Future<McpTaskSelection> selectedForTask(
    String tenantId,
    Object? rawIds,
  ) async {
    if (rawIds != null && rawIds is! List) {
      throw const FormatException('一次最多选择 8 个 MCP 连接器');
    }
    final ids = (rawIds as List? ?? const [])
        .map((raw) => _safeId(raw is Map ? raw['id'] : raw))
        .toSet();
    if (ids.length > 8) throw const FormatException('一次最多选择 8 个 MCP 连接器');
    final result = McpTaskSelection();
    for (final id in ids) {
      final value = store.get(_key(tenantId, id))?.value;
      String? reason;
      if (value == null ||
          value['deleted_at'] != null ||
          value['catalog_id'] == _retiredCatalogId) {
        reason = '连接器不存在，请刷新后重新选择';
      } else if (value['enabled'] == false) {
        reason = '连接器已停用，请在 MCP 连接器中启用';
      } else if (value['status'] != null && value['status'] != 'ready') {
        reason = '连接器尚未就绪，请在 MCP 连接器中检查连接状态';
      } else {
        try {
          result.connections.add(await _read(tenantId, id));
          continue;
        } on Object {
          reason = '连接配置或凭据不可用，请在 MCP 连接器中重新保存并检查连接';
        }
      }
      result.unavailable.add({
        'id': id,
        'name': value?['name']?.toString() ?? 'MCP 连接器',
        'message': reason,
      });
    }
    return result;
  }

  Future<List<McpConnectionCredentials>> discoverable(
    String tenantId, {
    Iterable<String> excludedIds = const [],
  }) async {
    final result = <McpConnectionCredentials>[];
    final ownConnections = store
        .list('mcp/$tenantId/', limit: 500)
        .map((entry) => entry.$2.value)
        .where(
          (value) =>
              value['catalog_id'] != _retiredCatalogId &&
              value['enabled'] != false &&
              value['deleted_at'] == null,
        )
        .toList();
    final endpointCounts = <Object?, int>{};
    for (final value in ownConnections) {
      // A cancelled setup is not another account. Keep disambiguation for
      // previously connected accounts, even while one of them is offline.
      if (value['status'] != null &&
          value['status'] != 'ready' &&
          !_hasConnected(value))
        continue;
      final key = value['url'];
      endpointCounts.update(key, (count) => count + 1, ifAbsent: () => 1);
    }
    for (final value in ownConnections) {
      final id = value['id']?.toString() ?? '';
      if (endpointCounts[value['url']] != 1 ||
          excludedIds.contains(id) ||
          (value['status'] != null && value['status'] != 'ready'))
        continue;
      try {
        result.add(await _read(tenantId, _safeId(id)));
      } on Object {
        continue;
      }
      if (result.length == 8) break;
    }
    return result;
  }

  Future<McpConnectionCredentials> _read(
    String tenantId,
    String id, {
    bool allowUnready = false,
    bool renew = true,
    bool privateApi = false,
  }) async {
    final key = privateApi
        ? PersonalApiGrant.key(tenantId, id)
        : _key(tenantId, id);
    final document = store.get(key);
    if (document == null || document.value['catalog_id'] == _retiredCatalogId) {
      throw StateError('MCP 连接器不存在，请刷新后重新选择');
    }
    if (document.value['enabled'] == false ||
        document.value['deleted_at'] != null ||
        (!allowUnready &&
            document.value['status'] != null &&
            document.value['status'] != 'ready')) {
      throw StateError('MCP 连接器已停用或尚未就绪，请刷新连接状态');
    }
    final expires = document.value['oauth_expires_at'] as int?;
    if (renew &&
        expires != null &&
        expires <= DateTime.now().millisecondsSinceEpoch) {
      final pending = _refreshing[store] ??= <String, Future<void>>{};
      final operation = pending.putIfAbsent(
        key,
        () => _refresh(tenantId, id, document, key),
      );
      try {
        await operation;
      } finally {
        if (identical(pending[key], operation)) pending.remove(key);
      }
      final current = store.get(key);
      if (current == null ||
          _authorizationRevision(current.value) !=
              _authorizationRevision(document.value)) {
        throw StateError('授权已变化，请重新登录');
      }
      return _read(
        tenantId,
        id,
        allowUnready: allowUnready,
        renew: false,
        privateApi: privateApi,
      );
    }
    final encrypted = document.value['encrypted_bearer_token'];
    final token = encrypted is Map ? await _decrypt(encrypted) : null;
    return McpConnectionCredentials(
      id: id,
      name: document.value['name']?.toString() ?? 'MCP 连接器',
      url: parseRemoteUrl(document.value['url']?.toString() ?? ''),
      bearerToken: token,
      catalogId: document.value['catalog_id']?.toString(),
      authorizationRevision: _authorizationRevision(document.value),
    );
  }

  static void _clearGrant(Map<String, dynamic> value) {
    value.remove('oauth_grant_id');
    value.remove('oauth_attempt_id');
    value.remove('encrypted_oauth_refresh');
    value.remove('oauth_expires_at');
  }

  Future<void> _storeGrant(
    Map<String, dynamic> value,
    Map token, {
    required String clientId,
    required Uri tokenUrl,
    required Uri resource,
    required bool registered,
    required bool sendResource,
    String? requestedScope,
    Map? prior,
  }) async {
    final seconds = int.tryParse(token['expires_in']?.toString() ?? '');
    value.remove('oauth_expires_at');
    if (seconds == null || seconds <= 0) {
      if (prior != null) throw const FormatException('登录有效期不明');
      return;
    }
    final lifetime = seconds > 120 ? seconds - 60 : seconds;
    value['oauth_expires_at'] =
        DateTime.now().millisecondsSinceEpoch + lifetime * 1000;
    final refresh = token['refresh_token'] ?? prior?['refresh_token'];
    if (refresh is! String || refresh.isEmpty || refresh.length > 16384) return;
    value['encrypted_oauth_refresh'] = await _encrypt(
      jsonEncode({
        'refresh_token': refresh,
        'resource': resource.toString(),
        'client_id': clientId,
        'token_url': tokenUrl.toString(),
        if (registered) 'registered': true,
        if (sendResource) 'send_resource': true,
        'scope': token['scope'] ?? prior?['scope'] ?? requestedScope,
      }),
    );
  }

  // Scope order is immaterial. A refresh must never silently switch scope.
  static bool _sameScopes(Object? previous, Object? returned) {
    if (returned == null) return true;
    if (returned is! String || previous is! String) return false;
    final before = previous.split(' ').where((s) => s.isNotEmpty).toSet();
    final after = returned.split(' ').where((s) => s.isNotEmpty).toSet();
    return before.length == after.length && before.containsAll(after);
  }

  Future<void> _refresh(
    String tenantId,
    String id,
    StoredDocument snapshot,
    String key,
  ) async {
    final grant = snapshot.value['oauth_grant_id'];
    bool valid(StoredDocument? d) =>
        d != null &&
        d.value['enabled'] != false &&
        d.value['deleted_at'] == null &&
        d.value['oauth_grant_id'] == grant &&
        _authorizationRevision(d.value) ==
            _authorizationRevision(snapshot.value);
    try {
      final encrypted = snapshot.value['encrypted_oauth_refresh'];
      if (encrypted is! Map || grant == null) throw StateError('请重新授权');
      final config = jsonDecode(await _decrypt(encrypted)) as Map;
      if (config['resource'] != snapshot.value['url'] || !valid(store.get(key)))
        throw StateError('服务已变化');
      final endpoint = parseRemoteUrl(config['token_url'] as String);
      final catalogId = snapshot.value['catalog_id'];
      final registered = config['registered'] == true || catalogId == _githubId;
      final sendResource = !registered || config['send_resource'] == true;
      String? secret;
      if (registered) {
        final entry = _catalogPolicy(
          parseRemoteUrl(config['resource'] as String),
          catalogId,
        );
        if (entry == null ||
            entry.status != 'verified' ||
            !entry.authMethods.contains('oauth') ||
            endpoint != entry.tokenUrl ||
            config['client_id'] != entry.clientId ||
            (entry.requiresClientSecret &&
                entry.clientSecret?.trim().isNotEmpty != true)) {
          throw StateError('授权配置已变化');
        }
        secret = entry.clientSecret;
      }
      final token = await _oauthTransport(
        endpoint,
        form: {
          'client_id': config['client_id'] as String,
          'grant_type': 'refresh_token',
          'refresh_token': config['refresh_token'] as String,
          if (secret != null) 'client_secret': secret,
          if (sendResource) 'resource': config['resource'] as String,
        },
      );
      final access = token['access_token'];
      if (access is! String ||
          access.trim().isEmpty ||
          access.length > 16384 ||
          access.contains(RegExp(r'[\r\n]')) ||
          (token['token_type']?.toString().toLowerCase() ?? 'bearer') !=
              'bearer' ||
          !_sameScopes(config['scope'], token['scope'])) {
        throw StateError('请重新核对授权');
      }
      final patch = <String, dynamic>{
        'encrypted_bearer_token': await _encrypt(access),
      };
      await _storeGrant(
        patch,
        token,
        clientId: config['client_id'] as String,
        tokenUrl: endpoint,
        resource: Uri.parse(config['resource']),
        registered: registered,
        sendResource: sendResource,
        prior: config,
      );
      final current = store.get(key);
      if (!valid(current)) throw StateError('授权已撤销');
      store.put(key, {...current!.value, ...patch}, current.revision);
    } on Object catch (error) {
      final current = store.get(key);
      if (error is TimeoutException ||
          error is IOException ||
          (error is McpConnectionError && error.code == 'connection_failed')) {
        // An unavailable token endpoint says nothing about the grant. Leave
        // expiry in place so the next check must refresh before using it.
        final failure = McpConnectionError.failed();
        if (valid(current) && key == _key(tenantId, id)) {
          await _setStatus(
            tenantId,
            id,
            'failed',
            error: failure.message,
            authorizationRevision: _authorizationRevision(snapshot.value),
          );
        }
        throw failure;
      }
      if (valid(current)) {
        final value =
            {
                ...current!.value,
                'has_connected': _hasConnected(current.value),
                'status': 'needs_login',
                'error': '授权已过期，请重新登录。',
              }
              ..remove('encrypted_bearer_token')
              ..remove('tools')
              ..remove('tool_count');
        _clearGrant(value);
        store.writeTransaction(() {
          store.put(key, value, current.revision);
          if (key == _key(tenantId, id)) store.delete(_toolsKey(tenantId, id));
        });
      }
      throw McpConnectionError('invalid_token', '账号授权已失效，请重新授权。');
    }
  }

  void _requireCredentialEncryption() {
    if (_pepper.length < 32) {
      throw StateError('服务器凭据加密密钥未配置，请联系管理员修复服务端配置');
    }
  }

  Future<Map<String, Object?>> _encrypt(String value) async {
    _requireCredentialEncryption();
    final nonce = await _cipher.newNonce();
    final box = await _cipher.encrypt(
      utf8.encode(value),
      secretKey: SecretKey(_encryptionKey()),
      nonce: nonce,
    );
    return {
      'version': 1,
      'nonce': base64Encode(box.nonce),
      'ciphertext': base64Encode(box.cipherText),
      'mac': base64Encode(box.mac.bytes),
    };
  }

  Future<String> _decrypt(Map encrypted) async {
    if (_pepper.length < 32 || encrypted['version'] != 1) {
      throw StateError('MCP 凭据无法解密，请重新保存该连接器');
    }
    try {
      final bytes = await _cipher.decrypt(
        SecretBox(
          base64Decode(encrypted['ciphertext'].toString()),
          nonce: base64Decode(encrypted['nonce'].toString()),
          mac: Mac(base64Decode(encrypted['mac'].toString())),
        ),
        secretKey: SecretKey(_encryptionKey()),
      );
      return utf8.decode(bytes);
    } on Object {
      throw StateError('MCP 凭据校验失败，请重新保存该连接器');
    }
  }

  List<int> _encryptionKey() => crypto.Hmac(
    crypto.sha256,
    utf8.encode(_pepper),
  ).convert(utf8.encode('xiaoqi:mcp-credentials:v1')).bytes;

  static HttpClient publicClient(Uri endpoint) =>
      _McpOAuthDiscovery.publicClient(endpoint);

  static Uri parseRemoteUrl(String raw) {
    final uri = Uri.tryParse(raw.trim());
    if (uri == null ||
        uri.scheme != 'https' ||
        !uri.hasAuthority ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasFragment ||
        uri.hasQuery ||
        (uri.hasPort && uri.port != 443) ||
        InternetAddress.tryParse(uri.host) != null ||
        uri.host.toLowerCase() == 'localhost' ||
        uri.host.toLowerCase().endsWith('.localhost') ||
        uri.host.toLowerCase().endsWith('.local') ||
        uri.host.toLowerCase().endsWith('.internal')) {
      throw const FormatException(
        '请输入 HTTPS 远程 MCP 地址；暂不支持本机地址、IP 地址或带账号信息的链接',
      );
    }
    return uri;
  }

  static Future<void> _checkPublicEndpoint(Uri uri) async {
    final addresses = await InternetAddress.lookup(
      uri.host,
    ).timeout(const Duration(seconds: 5));
    if (addresses.isEmpty || addresses.any((address) => !_isPublic(address))) {
      throw const FormatException('MCP 地址解析到了内网或保留 IP，出于安全原因已拒绝连接');
    }
  }

  static bool _isPublic(InternetAddress address) {
    final bytes = address.rawAddress;
    if (address.type == InternetAddressType.IPv4 && bytes.length == 4) {
      final a = bytes[0], b = bytes[1];
      if (a == 0 ||
          a == 10 ||
          a == 127 ||
          a >= 224 ||
          (a == 169 && b == 254) ||
          (a == 172 && b >= 16 && b <= 31) ||
          (a == 192 && (b == 168 || b == 0 || b == 2)) ||
          (a == 100 && b >= 64 && b <= 127) ||
          (a == 198 && (b == 18 || b == 19 || b == 51)) ||
          (a == 203 && b == 0 && bytes[2] == 113)) {
        return false;
      }
      return true;
    }
    if (address.type == InternetAddressType.IPv6 && bytes.length == 16) {
      final isMappedIpv4 =
          bytes.take(10).every((byte) => byte == 0) &&
          bytes[10] == 255 &&
          bytes[11] == 255;
      if (isMappedIpv4) {
        return _isPublic(InternetAddress.fromRawAddress(bytes.sublist(12)));
      }
      // Restrict outbound calls to global unicast, excluding documentation,
      // transition and translation ranges, including NAT64 and 6to4.
      if ((bytes[0] & 0xe0) != 0x20 ||
          (bytes[0] == 0x20 && bytes[1] == 2) ||
          (bytes[0] == 0x20 &&
              bytes[1] == 1 &&
              (bytes[2] < 2 || (bytes[2] == 13 && bytes[3] == 184))) ||
          address.isLoopback ||
          address.isLinkLocal ||
          address.isMulticast ||
          bytes[0] == 0xfc ||
          bytes[0] == 0xfd) {
        return false;
      }
      return true;
    }
    return false;
  }

  static String _safeId(Object? value) {
    final id = value?.toString() ?? '';
    if (!RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$').hasMatch(id)) {
      throw const FormatException('MCP 连接器编号无效');
    }
    return id;
  }

  static String _key(String tenantId, String id) => 'mcp/$tenantId/$id';

  // Display history belongs to this connection, never to the catalog entry.
  // Preserve successful legacy records before a refresh clears the tool list.
  static bool _hasConnected(Map<String, dynamic> value) =>
      value['has_connected'] == true ||
      (value['status'] == 'ready' &&
          ((value['tool_count'] as num?) ??
                  (value['tools'] as List?)?.length ??
                  0) >
              0);

  static Map<String, Object?> _public(StoredDocument document) {
    final value = document.value;
    var status = value['status'] ?? 'ready';
    var error = value['error'];
    try {
      parseRemoteUrl(value['url']?.toString() ?? '');
    } on FormatException {
      status = 'unsupported';
      error = '连接地址已失效，请从推荐目录重新安装';
    }
    return {
      'id': value['id'],
      'enabled': value['enabled'] != false,
      'revision': document.revision,
      'name': value['name'],
      'url': value['url'],
      'has_bearer_token': value['encrypted_bearer_token'] != null,
      if (value['oauth_attempt_id'] != null)
        'oauth_attempt_id': value['oauth_attempt_id'],
      'has_connected': _hasConnected(value),
      'keywords': value['keywords'] ?? const <String>[],
      'icon': value['icon'] ?? const {'icon_asset': 'mcp', 'icon_data': ''},
      if (value['presentation'] != null) 'presentation': value['presentation'],
      if (value['catalog_id'] != null) 'catalog_id': value['catalog_id'],
      if (value['version'] != null) 'version': value['version'],
      'status': status,
      'auth_mode':
          value['auth_mode'] ??
          (value['catalog_id'] == _githubId ? 'oauth' : 'none'),
      if (value['tool_count'] != null) 'tool_count': value['tool_count'],
      if (status == 'ready' && value['tools'] != null) 'tools': value['tools'],
      if (error != null) 'error': error,
      'created_at': value['created_at'],
      'updated_at': value['updated_at'],
    };
  }
}
