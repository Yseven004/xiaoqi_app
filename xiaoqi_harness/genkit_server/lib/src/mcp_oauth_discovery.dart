part of 'mcp_connection_service.dart';

typedef McpOAuthTransport =
    Future<Map<String, dynamic>> Function(
      Uri uri, {
      Map<String, Object?>? registration,
      Map<String, String>? form,
    });

final class McpMetadataNotFound extends FormatException {
  const McpMetadataNotFound() : super('未找到匹配的授权服务');
}

/// Resolve public OAuth metadata without allowing redirects or disclosing
/// application credentials to a discovered endpoint.
final class _McpOAuthDiscovery {
  static Future<Map<String, dynamic>> request(
    Uri uri, {
    Map<String, Object?>? registration,
    Map<String, String>? form,
  }) async {
    final client = publicClient(uri);
    return _dispatch(client, uri, registration, form);
  }

  static HttpClient publicClient(Uri uri) {
    McpConnectionService.parseRemoteUrl(uri.toString());
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    client.findProxy = (_) => 'DIRECT';
    client.connectionFactory = (target, proxy, port) async {
      if (proxy != null || target.origin != uri.origin)
        throw const FormatException('无效的授权目标');
      final ips = await InternetAddress.lookup(
        target.host,
      ).timeout(const Duration(seconds: 5));
      if (ips.isEmpty || !ips.every(McpConnectionService._isPublic)) {
        throw const FormatException('授权地址不可用');
      }
      // A custom HttpClient connection factory owns the TLS handshake.
      // Pin the vetted address and still authenticate the original hostname.
      final address = ips.firstWhere(
        (ip) => ip.type == InternetAddressType.IPv4,
        orElse: () => ips.first,
      );
      final task = await Socket.startConnect(address, target.port);
      Socket? active;
      var cancelled = false;
      return ConnectionTask.fromSocket(
        task.socket.then((socket) async {
          active = socket;
          try {
            if (cancelled) throw const SocketException('登录已取消');
            final secured = await SecureSocket.secure(
              socket,
              host: target.host,
            );
            active = secured;
            if (cancelled) throw const SocketException('登录已取消');
            return secured;
          } on Object {
            active?.destroy();
            rethrow;
          }
        }),
        () {
          cancelled = true;
          task.cancel();
          active?.destroy();
        },
      );
    };
    return client;
  }

  static Future<Map<String, dynamic>> _dispatch(
    HttpClient client,
    Uri uri,
    Map<String, Object?>? registration,
    Map<String, String>? form,
  ) async {
    try {
      final req = await client
          .openUrl(registration == null && form == null ? 'GET' : 'POST', uri)
          .timeout(const Duration(seconds: 10));
      req.followRedirects = false;
      req.headers.set(HttpHeaders.acceptHeader, 'application/json');
      if (registration != null) {
        req.headers.contentType = ContentType.json;
        req.add(utf8.encode(jsonEncode(registration)));
      } else if (form != null) {
        req.headers.contentType = ContentType(
          'application',
          'x-www-form-urlencoded',
          charset: 'utf-8',
        );
        req.add(utf8.encode(Uri(queryParameters: form).query));
      }
      final res = await req.close().timeout(const Duration(seconds: 12));
      if (registration == null &&
          form == null &&
          (res.statusCode == 404 || res.statusCode == 405)) {
        throw const McpMetadataNotFound();
      }
      final failed = res.statusCode < 200 || res.statusCode >= 300;
      if (res.statusCode >= 500 ||
          res.statusCode == 408 ||
          res.statusCode == 429) {
        throw McpConnectionError.failed();
      }
      // Only DCR's allowlisted error code may leave this transport. Never
      // include a provider's body, error_description, or credentials.
      if (failed && (registration == null || res.statusCode != 400)) {
        throw const FormatException('授权服务暂不可用');
      }
      final bytes = <int>[];
      await res
          .forEach((chunk) {
            if (bytes.length + chunk.length > 65536)
              throw const FormatException('授权响应过长');
            bytes.addAll(chunk);
          })
          .timeout(const Duration(seconds: 10));
      final json = jsonDecode(utf8.decode(bytes));
      if (json is! Map<String, dynamic>) throw const FormatException('授权响应无效');
      if (failed && json['error'] != 'invalid_redirect_uri') {
        throw McpConnectionError.oauthUnavailable();
      }
      return json;
    } finally {
      client.close(force: true);
    }
  }

  static Uri checkedMetadataUrl(Uri resource, String address) {
    final uri = McpConnectionService.parseRemoteUrl(address);
    if (uri.origin != resource.origin) {
      throw const FormatException('授权服务来源未获信任');
    }
    return uri;
  }

  // mcp_dart 2.4.2 casts optional metadata lists lazily. Validate their
  // shape here so a malformed issuer cannot hide another usable issuer.
  static void _checkLists(Map<String, dynamic> raw, List<String> fields) {
    for (final key in fields) {
      final list = raw[key];
      if (list != null && (list is! List || list.any((v) => v is! String))) {
        throw const FormatException('授权元数据格式无效');
      }
    }
  }

  // The protected resource must identify its own address. An external issuer
  // must also identify the resource, unless paired in the trusted catalog.
  static Future<
    ({OAuthAuthorizationServerMetadataDocument server, List<String> scopes})
  >
  metadata(
    Uri resource,
    McpOAuthTransport send, {
    String? resourceMetadata,
    McpCatalogEntry? policy,
    bool privateApi = false,
  }) async {
    final suffix = resource.path == '/' ? '' : resource.path;
    const base = '/.well-known/oauth-protected-resource';
    final candidates = resourceMetadata == null
        ? {
            for (final path in {'$base$suffix', base})
              resource.replace(path: path),
          }
        : {checkedMetadataUrl(resource, resourceMetadata)};
    Map<String, dynamic>? raw;
    for (final uri in candidates) {
      try {
        raw = await send(uri);
        break;
      } on McpMetadataNotFound {
        continue;
      }
    }
    if (raw == null) throw const McpMetadataNotFound();
    if (raw['resource'] != resource.toString()) {
      throw const FormatException('未找到匹配的授权服务');
    }
    _checkLists(raw, const ['scopes_supported', 'bearer_methods_supported']);
    final protected = OAuthProtectedResourceMetadataDocument.fromJson(raw);
    final pinned = policy?.oauthIssuer;
    final issuers = protected.authorizationServers.toSet().where(
      (issuer) => pinned == null || issuer == pinned,
    );
    // Bound discovery work. Never try another provider once a registration
    // or code exchange has started.
    var needsRegistration = false;
    for (final issuer in issuers.take(3)) {
      try {
        McpConnectionService.parseRemoteUrl(issuer.toString());
        if (privateApi && issuer.origin != resource.origin) continue;
        final server = await _server(issuer, resource, policy, send);
        final scopes = privateApi
            ? const <String>[]
            : checkedScopes(protected.scopesSupported ?? const []);
        return (server: server, scopes: scopes);
      } on McpConnectionError catch (error) {
        if (error.code != 'oauth_registration_required') rethrow;
        needsRegistration = true;
      } on FormatException {
        continue;
      }
    }
    if (needsRegistration) throw McpConnectionError.registrationRequired();
    throw const FormatException('未找到支持安全登录的授权服务');
  }

  static List<String> checkedScopes(Iterable<String> values) {
    final scopes = values.toSet().toList(growable: false);
    if (scopes.join(' ').length > 1024 ||
        scopes.any(
          (s) => !RegExp(r'^[\x21\x23-\x5B\x5D-\x7E]+$').hasMatch(s),
        )) {
      throw const FormatException('授权范围无效');
    }
    return scopes;
  }

  static Future<OAuthAuthorizationServerMetadataDocument> _server(
    Uri issuer,
    Uri resource,
    McpCatalogEntry? policy,
    McpOAuthTransport send,
  ) async {
    final issuerPath = issuer.path == '/' ? '' : issuer.path;
    Map<String, dynamic>? raw;
    for (final path in {
      '/.well-known/oauth-authorization-server$issuerPath',
      '/.well-known/openid-configuration$issuerPath',
      '$issuerPath/.well-known/openid-configuration',
    }) {
      try {
        raw = await send(issuer.replace(path: path));
        break;
      } on McpMetadataNotFound {
        continue;
      }
    }
    if (raw == null || raw['issuer'] != issuer.toString()) {
      throw const FormatException('授权服务与声明不匹配');
    }
    final listed = raw['protected_resources'];
    final needsBinding =
        issuer.origin != resource.origin && policy?.oauthIssuer != issuer;
    if ((listed != null || needsBinding) &&
        (listed is! List || !listed.contains(resource.toString()))) {
      throw const FormatException('授权服务未确认该资源');
    }
    _checkLists(raw, const [
      'code_challenge_methods_supported',
      'token_endpoint_auth_methods_supported',
      'grant_types_supported',
      'response_types_supported',
      'protected_resources',
    ]);
    if (raw['authorization_response_iss_parameter_supported'] != null &&
        raw['authorization_response_iss_parameter_supported'] is! bool) {
      throw const FormatException('授权元数据格式无效');
    }
    final info = OAuthAuthorizationServerMetadataDocument.fromJson(raw);
    if (info.codeChallengeMethodsSupported?.contains('S256') != true ||
        (raw['grant_types_supported'] as List?)?.contains(
              'authorization_code',
            ) ==
            false ||
        (raw['response_types_supported'] as List?)?.contains('code') == false) {
      throw const FormatException('未找到支持安全登录的授权服务');
    }
    for (final endpoint in [info.authorizationEndpoint, info.tokenEndpoint]) {
      final uri = McpConnectionService.parseRemoteUrl(
        endpoint?.toString() ?? '',
      );
      if (uri.origin != issuer.origin) throw const FormatException('授权服务来源不匹配');
    }
    if (info.tokenEndpointAuthMethodsSupported?.contains('none') == false) {
      throw McpConnectionError.registrationRequired();
    }
    if (info.clientIdMetadataDocumentSupported != true) {
      final registration = info.registrationEndpoint;
      if (registration == null) throw McpConnectionError.registrationRequired();
      McpConnectionService.parseRemoteUrl(registration.toString());
      final trusted = policy?.registrationUrl;
      if (trusted != null
          ? trusted != registration
          : registration.origin != issuer.origin) {
        throw const FormatException('注册服务来源不匹配');
      }
    }
    return info;
  }

  static Future<McpCatalogEntry> resolve(
    CloudStore store,
    Uri resource,
    Uri redirect,
    McpOAuthTransport send, {
    String? resourceMetadata,
    McpCatalogEntry? policy,
    bool privateApi = false,
    List<String> challengeScopes = const [],
  }) async {
    final found = await metadata(
      resource,
      send,
      resourceMetadata: resourceMetadata,
      policy: policy,
      privateApi: privateApi,
    );
    final info = found.server;
    final configured = policy?.scopes ?? const <String>[];
    final scopes = challengeScopes.isNotEmpty
        ? challengeScopes
        : configured.isNotEmpty
        ? checkedScopes(configured)
        : found.scopes;
    final id = info.clientIdMetadataDocumentSupported == true
        ? redirect.replace(path: mcpOAuthClientMetadataPath).toString()
        : await _register(store, resource, redirect, send, info);
    return McpCatalogEntry(
      id: policy?.id ?? 'custom',
      name: resource.host,
      description: '',
      url: resource,
      version: '1',
      runtime: 'remote_https',
      authMode: 'oauth',
      oauthRedirectPath: redirect.path,
      status: 'verified',
      authorizeUrl: info.authorizationEndpoint,
      tokenUrl: info.tokenEndpoint,
      oauthIssuer: info.issuer,
      requireIssuer:
          policy?.requireIssuer == true ||
          info.authorizationResponseIssParameterSupported == true,
      scopes: scopes,
      clientId: id,
    );
  }

  static Future<String> _register(
    CloudStore store,
    Uri resource,
    Uri redirect,
    McpOAuthTransport send,
    OAuthAuthorizationServerMetadataDocument info,
  ) async {
    final grants = info.additionalFields['grant_types_supported'];
    final supportsRefresh = grants is List && grants.contains('refresh_token');
    final endpoint = info.registrationEndpoint!;
    final key =
        'mcp-client/${crypto.sha256.convert(utf8.encode(jsonEncode([resource.toString(), info.issuer.toString(), endpoint.toString(), redirect.toString(), supportsRefresh])))}';
    final existing = store.get(key)?.value['client_id'] as String?;
    if (existing != null) return existing;
    final response = await send(
      endpoint,
      registration: {
        'client_name': 'π',
        'client_uri': redirect.replace(path: '/').toString(),
        'redirect_uris': [redirect.toString()],
        'token_endpoint_auth_method': 'none',
        'grant_types': [
          'authorization_code',
          if (supportsRefresh) 'refresh_token',
        ],
        'response_types': ['code'],
      },
    );
    final redirects = response['redirect_uris'];
    if (response['error'] == 'invalid_redirect_uri' ||
        (redirects != null &&
            (redirects is! List || !redirects.contains(redirect.toString())))) {
      throw McpConnectionError(
        'invalid_redirect_uri',
        '服务商未接受 π 的授权回调地址，请检查连接配置。',
      );
    }
    final id = response['client_id'];
    final method = response['token_endpoint_auth_method'];
    final registeredGrants = response['grant_types'];
    if (response['error'] != null ||
        id is! String ||
        id.trim().isEmpty ||
        id.length > 512 ||
        response['client_secret'] != null ||
        (method != null && method != 'none') ||
        (registeredGrants != null &&
            (registeredGrants is! List ||
                !registeredGrants.contains('authorization_code')))) {
      throw McpConnectionError.registrationRequired();
    }
    try {
      store.put(key, {'client_id': id}, null);
      return id;
    } on RevisionConflict {
      return store.get(key)!.value['client_id'] as String;
    }
  }
}
