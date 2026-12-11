import 'dart:convert';

import 'skill_market.dart' show normalizeSkillPresentation;
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart' as crypto;
import 'package:cryptography/cryptography.dart';
import 'package:genkit_mcp/genkit_mcp.dart';
import 'package:http/http.dart' as http;
import 'package:uuid/uuid.dart';

import 'store.dart';
import 'package_dependencies.dart';
import 'capability_keywords.dart';
import 'tool_access_policy.dart';
import 'isolated_mcp_spec.dart';
import 'trusted_mcp_read_profiles.dart';
import 'user_action_authorization.dart';

const mcpToolRequestTimeout = Duration(seconds: 60);
const mcpOAuthCallbackPath = '/v1/mcp/oauth/callback';
const mcpStandardOAuthCallbackPath = '/oauth/callback';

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
    required this.status,
    this.repository,
    this.authorizeUrl,
    this.tokenUrl,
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
  });

  final String id;
  final String name;
  final String description;
  final Uri? url;
  final String version;
  final String runtime;
  final String authMode;
  final String status;
  final String? repository;
  final Uri? authorizeUrl;
  final Uri? tokenUrl;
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
        authMode: raw['auth_mode']?.toString() ?? 'none',
        status: raw['status']?.toString() ?? 'verified',
        repository: raw['repository']?.toString(),
        authorizeUrl: Uri.tryParse(raw['authorize_url']?.toString() ?? ''),
        tokenUrl: Uri.tryParse(raw['token_url']?.toString() ?? ''),
        clientId: raw['client_id']?.toString(),
        clientSecret: raw['client_secret']?.toString(),
        oauthRedirectPath: oauthRedirectPath,
        scopes: (raw['scopes'] as List? ?? const [])
            .map((value) => value.toString())
            .where((value) => value.isNotEmpty)
            .toList(growable: false),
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
}

/// Tenant-scoped remote MCP connection storage and transport setup.
/// Credentials are encrypted at rest using the server's existing secret.
class McpConnectionService {
  McpConnectionService(
    this.store, {
    String? pepper,
    String? publicHost,
    this.discoverTools,
  }) : _pepper =
           pepper ?? Platform.environment['CAPABILITY_AUTH_CODE_PEPPER'] ?? '',
       _publicHost = publicHost ?? Platform.environment['XIAOQI_PUBLIC_HOST'];

  final CloudStore store;
  final String _pepper;
  final String? _publicHost;
  final Future<List<Map<String, dynamic>>> Function(McpConnectionCredentials)?
  discoverTools;
  static const _uuid = Uuid();
  static final _cipher = AesGcm.with256bits();
  static final _githubRepositories = McpCatalogEntry(
    id: 'github-repositories-readonly',
    name: 'GitHub MCP',
    description: '搜索仓库及读取文件、分支和提交。需要在连接设置填写 GitHub 访问令牌。',
    url: Uri.parse('https://api.githubcopilot.com/mcp/x/repos/readonly'),
    version: '2026-11-30',
    runtime: 'remote_https',
    authMode: 'bearer',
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
            (version) => version['id'] == isolated.versionId && PackageDependencies.available(store, tenantId, version),
          );
    }
    final document = store.get(_key(tenantId, connection.id));
    if (document == null) return false;
    final value = document.value;
    return value['enabled'] != false &&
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
            value['enabled'] != false &&
            value['deleted_at'] == null &&
            value['status'] == 'ready'
        ? _authorizationRevision(value)
        : null;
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
              'credential': encrypted == null
                  ? null
                  : {
                      for (final key in const [
                        'version',
                        'nonce',
                        'ciphertext',
                        'mac',
                      ])
                        key: encrypted[key],
                    },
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
              .where((entry) => entry.id != _githubRepositories.id),
        );
      }
    } on FormatException {
      /* Keep the shipped entries when local config is absent. */
    }
    return entries;
  }

  List<Map<String, Object?>> list(String tenantId) => store
      .list('mcp/$tenantId/', limit: 100)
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
    final connection = await _read(tenantId, _safeId(id), allowUnready: true);
    final entry = catalog()
        .where((item) => item.id == connection.catalogId)
        .firstOrNull;
    if (entry == null ||
        !entry.requiresLogin ||
        entry.authorizeUrl == null ||
        entry.clientId == null) {
      throw StateError('该工具暂未提供网页登录');
    }
    final authorizeUrl = entry.authorizeUrl!;
    final clientId = entry.clientId!;
    _requireCredentialEncryption();
    final redirectUri = _oauthRedirectUri(entry.oauthRedirectPath).toString();
    final state = _uuid.v4();
    final verifier = base64Url
        .encode(List<int>.generate(32, (_) => Random.secure().nextInt(256)))
        .replaceAll('=', '');
    final challenge = base64Url
        .encode(crypto.sha256.convert(utf8.encode(verifier)).bytes)
        .replaceAll('=', '');
    store.put('mcp-oauth/$tenantId/$state', {
      'connection_id': connection.id,
      'catalog_id': entry.id,
      'verifier': verifier,
      'redirect_uri': redirectUri,
      'authorization_revision': connection.authorizationRevision,
      'created_at': DateTime.now().toUtc().toIso8601String(),
    }, null);
    final query = <String, String>{
      ...authorizeUrl.queryParameters,
      'response_type': 'code',
      'client_id': clientId,
      'redirect_uri': redirectUri,
      'state': state,
      'code_challenge': challenge,
      'code_challenge_method': 'S256',
      if (entry.scopes.isNotEmpty) 'scope': entry.scopes.join(' '),
    };
    return {
      'auth_url': authorizeUrl.replace(queryParameters: query).toString(),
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
    final key = _key(tenantId, id);
    final previous = store.get(key);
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
    if (suppliedToken == null &&
        previous?.value['encrypted_bearer_token'] != null &&
        priorEndpoint != url) {
      throw const FormatException('服务器地址已改变，请重新填写访问令牌');
    }
    final encrypted = suppliedToken == null || suppliedToken.isEmpty
        ? previous?.value['encrypted_bearer_token']
        : await _encrypt(suppliedToken);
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
      'url': url.toString(),
      if (encrypted != null) 'encrypted_bearer_token': encrypted,
      'created_at': previous?.value['created_at'] ?? now,
      'updated_at': now,
    };
    if (priorEndpoint != url || suppliedToken != null) {
      value.remove('tool_count');
      value.remove('tools');
      value.remove('error');
      if (presentation != null || previous?.value['status'] != null) {
        value['status'] = 'connecting';
      }
    }
    final saved = store.writeTransaction(() {
      final saved = store.put(key, value, previous?.revision);
      if (priorEndpoint != url || suppliedToken != null) {
        store.delete(_toolsKey(tenantId, id));
      }
      return saved;
    });
    return _public(saved);
  }

  bool delete(String tenantId, String id) {
    final key = _key(tenantId, _safeId(id));
    return store.writeTransaction(() {
      final previous = store.get(key);
      if (previous == null) return false;
      for (final pending in store.list('mcp-oauth/$tenantId/', limit: 1000)) {
        if (pending.$2.value['connection_id']?.toString() == id) {
          store.delete(pending.$1, expectedRevision: pending.$2.revision);
        }
      }
      store.delete(_toolsKey(tenantId, id));
      return store.delete(key, expectedRevision: previous.revision);
    });
  }

  Future<Map<String, Object?>> test(String tenantId, String id) async {
    final connection = await _read(tenantId, _safeId(id), allowUnready: true);
    late final List<Map<String, dynamic>> tools;
    try {
      tools = await _discoverTools(connection);
      _requireDiscoveredTools(tools);
    } on Object {
      await _setStatus(
        tenantId,
        connection.id,
        'failed',
        error: 'MCP 连接测试失败，请检查地址、访问令牌和服务状态',
        authorizationRevision: connection.authorizationRevision,
      );
      throw StateError('MCP 连接测试失败，请检查地址、访问令牌和服务状态');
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

  Future<Map<String, Object?>> testDraft(
    String tenantId,
    Map<String, dynamic> input,
  ) async {
    final name = input['name']?.toString().trim() ?? '';
    if (name.isEmpty || name.length > 80) {
      throw const FormatException('连接名称需为 1–80 个字符');
    }
    final url = parseRemoteUrl(input['url']?.toString() ?? '');
    var token = _validatedToken(input['bearer_token']);
    if (input['id'] != null) {
      final previous = await _read(
        tenantId,
        _safeId(input['id']),
        allowUnready: true,
      );
      if (token == null && previous.bearerToken != null) {
        if (url != previous.url) {
          throw const FormatException('服务器地址已改变，请重新填写访问令牌后测试');
        }
        token = previous.bearerToken;
      }
    }
    try {
      final tools = await _discoverTools(
        McpConnectionCredentials(
          id: 'preview-${_uuid.v4()}',
          name: name,
          url: url,
          bearerToken: token,
        ),
      );
      return {
        'name': name,
        'saved': false,
        'tool_count': tools.length,
        'tools': _toolPresentation(tools),
      };
    } on Object {
      // Transport errors can contain credentials; never echo them to clients.
      throw StateError('MCP 连接测试失败，请检查地址、访问令牌和服务状态');
    }
  }

  Future<String> oauthCallback(Map<String, String> query) async {
    final state = query['state']?.trim() ?? '';
    final code = query['code']?.trim() ?? '';
    final oauthError = query['error']?.trim();
    if (state.isEmpty) return _oauthPage('登录失败', '缺少授权状态，请重新开始登录。');
    final pending = store
        .list('mcp-oauth/', limit: 1000)
        .where((item) => item.$1.endsWith('/$state'))
        .firstOrNull;
    if (pending == null) return _oauthPage('登录已过期', '请回到小栖重新点击“登录”。');
    final parts = pending.$1.split('/');
    final tenantId = parts.length >= 3 ? parts[1] : '';
    final pendingValue = pending.$2.value;
    store.delete(pending.$1, expectedRevision: pending.$2.revision);
    final connectionId = pendingValue['connection_id']?.toString() ?? '';
    if (tenantId.isEmpty || connectionId.isEmpty || code.isEmpty) {
      return _oauthPage(
        '登录未完成',
        oauthError == null || oauthError.isEmpty
            ? '授权被取消，请回到小栖重试。'
            : '授权未完成，请回到小栖重试。',
      );
    }
    final redirectUri = pendingValue['redirect_uri'];
    if (redirectUri is! String || redirectUri.isEmpty) {
      return _oauthPage('登录已过期', '请回到小栖重新点击“登录”。');
    }
    final entry = catalog()
        .where((item) => item.id == pendingValue['catalog_id'])
        .firstOrNull;
    if (entry?.tokenUrl == null || entry?.clientId == null) {
      return _oauthPage('登录暂不可用', '该工具的登录配置不完整，请稍后重试。');
    }
    final key = _key(tenantId, connectionId);
    bool matchesLogin(StoredDocument? document) =>
        document != null &&
        document.value['catalog_id'] == entry!.id &&
        document.value['enabled'] != false &&
        document.value['url'] == entry.url.toString() &&
        _authorizationRevision(document.value) ==
            pendingValue['authorization_revision'];
    if (!matchesLogin(store.get(key))) {
      return _oauthPage('连接已变化', '请重新授权当前连接。');
    }
    late final http.Response tokenResponse;
    try {
      tokenResponse = await http
          .post(
            entry!.tokenUrl!,
            headers: const {'Accept': 'application/json'},
            body: {
              'grant_type': 'authorization_code',
              'code': code,
              'client_id': entry.clientId!,
              if (entry.clientSecret != null)
                'client_secret': entry.clientSecret!,
              'redirect_uri': redirectUri,
              'code_verifier': pendingValue['verifier']?.toString() ?? '',
            },
          )
          .timeout(const Duration(seconds: 20));
    } on Object {
      return _oauthPage('登录失败', '服务商暂时无法响应，请回到小栖重试。');
    }
    if (tokenResponse.statusCode < 200 || tokenResponse.statusCode >= 300) {
      return _oauthPage('登录失败', '服务商没有接受这次授权，请重新登录。');
    }
    Object? tokenBody;
    try {
      tokenBody = jsonDecode(tokenResponse.body);
    } on FormatException {
      return _oauthPage('登录失败', '服务商返回的数据无法识别，请回到小栖重试。');
    }
    final accessToken = tokenBody is Map
        ? tokenBody['access_token']?.toString()
        : null;
    if (accessToken == null || accessToken.isEmpty) {
      return _oauthPage('登录失败', '服务商没有返回有效授权，请重新登录。');
    }
    final document = store.get(key);
    if (document == null) return _oauthPage('连接器不存在', '请回到小栖重新安装。');
    if (!matchesLogin(document)) {
      return _oauthPage('连接已变化', '请回到小栖重新授权当前连接。');
    }
    final value = Map<String, dynamic>.from(document.value)
      ..['encrypted_bearer_token'] = await _encrypt(accessToken)
      ..['status'] = 'connecting'
      ..['error'] = null
      ..remove('tool_count')
      ..remove('tools')
      ..['updated_at'] = DateTime.now().toUtc().toIso8601String();
    store.writeTransaction(() {
      store.put(key, value, document.revision);
      store.delete(_toolsKey(tenantId, connectionId));
    });
    try {
      final tools = await _discoverTools(
        await _read(tenantId, connectionId, allowUnready: true),
      );
      _requireDiscoveredTools(tools);
      await _setStatus(
        tenantId,
        connectionId,
        'ready',
        tools: tools,
        authorizationRevision: _authorizationRevision(value),
      );
      return _oauthPage('登录成功', '已回到小栖，你可以关闭此页面。');
    } on Object catch (error) {
      await _setStatus(
        tenantId,
        connectionId,
        'failed',
        error: _safeError(error),
        authorizationRevision: _authorizationRevision(value),
      );
      return _oauthPage('连接失败', '登录成功，但工具暂时无法连接。请回到小栖重试。');
    }
  }

  Future<List<Map<String, dynamic>>> _discoverTools(
    McpConnectionCredentials connection,
  ) async {
    late final List<Map<String, dynamic>> tools;
    if (discoverTools != null) {
      tools = await discoverTools!(connection);
    } else {
      final client = await connect(connection);
      try {
        await client.ready().timeout(const Duration(seconds: 20));
        tools = await listAllMcpTools(
          (cursor) => client.listTools(cursor: cursor),
        );
      } finally {
        await client.close();
      }
    }
    return tools;
  }

  static void _requireDiscoveredTools(List<Map<String, dynamic>> tools) {
    if (tools.isEmpty) throw StateError('连接后没有发现可用的 MCP 工具');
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
      ..['status'] = status
      ..['updated_at'] = DateTime.now().toUtc().toIso8601String();
    final toolKey = _toolsKey(tenantId, id);
    final presentation = tools == null ? null : _toolPresentation(tools);
    if (status == 'ready' && presentation != null) {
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

  static String _safeError(Object error) =>
      error is StateError && error.message == '连接后没有发现可用的 MCP 工具'
      ? error.message
      : 'MCP 连接失败，请检查服务器地址、访问令牌和服务状态';

  Uri _oauthRedirectUri(String path) {
    final host = _publicHost?.trim() ?? '';
    if (host.isEmpty) throw StateError('服务端没有配置 OAuth 回调地址');
    final base = Uri.parse(host.contains('://') ? host : 'https://$host');
    if (base.host.isEmpty || !const {'http', 'https'}.contains(base.scheme)) {
      throw StateError('服务端 OAuth 回调地址无效');
    }
    return Uri(
      scheme: base.scheme,
      host: base.host,
      port: base.hasPort ? base.port : null,
      path: path,
    );
  }

  static String _oauthPage(String title, String message) =>
      '<!doctype html><meta charset="utf-8"><title>$title</title>'
      '<style>body{font-family:system-ui;padding:32px;color:#20242b}main{max-width:520px;margin:auto}a{display:inline-block;margin-top:16px}</style>'
      '<main><h1>$title</h1><p>$message</p>'
      '<a href="xiaoqi://mcp/oauth?status=complete">返回小栖</a></main>';

  Future<GenkitMcpClient> connect(
    McpConnectionCredentials connection, {
    McpNotificationHandler? notificationHandler,
  }) async {
    await _checkPublicEndpoint(connection.url);
    final client = createMcpClient(
      McpClientOptions(
        name: 'xiaoqi-${connection.id}',
        serverName: connection.name,
        notificationHandler: notificationHandler,
        mcpServer: connection.serverConfig(),
      ),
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
      if (value == null || value['deleted_at'] != null) {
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
          (value) => value['enabled'] != false && value['deleted_at'] == null,
        )
        .toList();
    final endpointCounts = <Object?, int>{};
    for (final value in ownConnections) {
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
  }) async {
    final document = store.get(_key(tenantId, id));
    if (document == null) throw StateError('MCP 连接器不存在，请刷新后重新选择');
    if (document.value['enabled'] == false ||
        document.value['deleted_at'] != null ||
        (!allowUnready &&
            document.value['status'] != null &&
            document.value['status'] != 'ready')) {
      throw StateError('MCP 连接器已停用或尚未就绪，请刷新连接状态');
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
      if (address.isLoopback ||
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
      'keywords': value['keywords'] ?? const <String>[],
      'icon': value['icon'] ?? const {'icon_asset': 'mcp', 'icon_data': ''},
      if (value['presentation'] != null) 'presentation': value['presentation'],
      if (value['catalog_id'] != null) 'catalog_id': value['catalog_id'],
      if (value['version'] != null) 'version': value['version'],
      'status': status,
      'auth_mode': value['auth_mode'] ?? 'none',
      if (value['tool_count'] != null) 'tool_count': value['tool_count'],
      if (status == 'ready' && value['tools'] != null) 'tools': value['tools'],
      if (error != null) 'error': error,
      'created_at': value['created_at'],
      'updated_at': value['updated_at'],
    };
  }
}
