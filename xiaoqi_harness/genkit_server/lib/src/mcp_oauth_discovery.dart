part of 'mcp_connection_service.dart';

typedef McpOAuthTransport =
    Future<Map<String, dynamic>> Function(
      Uri uri, {
      Map<String, Object?>? registration,
      Map<String, String>? form,
      bool probeBearer,
    });

/// Keep OAuth metadata, registration and code exchange off the app. Restrict
/// custom issuers to their resource origin. Feishu's three origins are pinned.
final class _McpOAuthDiscovery {
  static const feishu = 'https://mcp.feishu.cn/mcp';

  static Future<Map<String, dynamic>> request(
    Uri uri, {
    Map<String, Object?>? registration,
    Map<String, String>? form,
    bool probeBearer = false,
  }) async {
    final client = publicClient(uri);
    return _dispatch(client, uri, registration, form, probeBearer);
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
    bool probeBearer,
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
      if (probeBearer) {
        final methods =
            res.headers[HttpHeaders.wwwAuthenticateHeader] ?? const <String>[];
        return {
          'bearer':
              res.statusCode == 401 &&
              methods.any(
                (method) => method.toLowerCase().startsWith('bearer'),
              ),
        };
      }
      if (res.statusCode < 200 || res.statusCode >= 300)
        throw const FormatException('授权服务暂不可用');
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
      return json;
    } finally {
      client.close(force: true);
    }
  }

  static Future<Map<String, dynamic>> metadata(
    Uri resource,
    McpOAuthTransport send,
  ) async {
    final official = resource.toString() == feishu;
    final suffix = resource.path == '/' ? '' : resource.path;
    const base = '/.well-known/oauth-protected-resource';
    Map<String, dynamic>? protected;
    for (final path in {'$base$suffix', base}) {
      try {
        protected = await send(resource.replace(path: path));
        break;
      } on FormatException {
        continue;
      }
    }
    if (protected == null || protected['resource'] != resource.toString()) {
      throw const FormatException('未找到匹配的授权服务');
    }
    final issuers = protected['authorization_servers'];
    if (issuers is! List || issuers.isEmpty || issuers.first is! String)
      throw const FormatException('缺少授权服务');
    final issuer = McpConnectionService.parseRemoteUrl(issuers.first as String);
    if (official
        ? issuer.toString() != 'https://accounts.feishu.cn/mcp'
        : issuer.origin != resource.origin) {
      throw const FormatException('授权服务来源未获信任');
    }
    final info = await send(
      issuer.replace(
        path:
            '/.well-known/oauth-authorization-server${issuer.path == '/' ? '' : issuer.path}',
      ),
    );
    if (info['issuer'] != issuer.toString() ||
        !(info['code_challenge_methods_supported'] is List &&
            (info['code_challenge_methods_supported'] as List).contains(
              'S256',
            ))) {
      throw const FormatException('未找到支持安全登录的授权服务');
    }
    for (final key in [
      'authorization_endpoint',
      'token_endpoint',
      'registration_endpoint',
    ]) {
      final u = McpConnectionService.parseRemoteUrl(
        info[key]?.toString() ?? '',
      );
      if (official && key == 'registration_endpoint') {
        if (u.toString() != 'https://open.feishu.cn/open-apis/app/v1/dcr')
          throw const FormatException('注册服务来源不匹配');
      } else if (u.origin != issuer.origin) {
        throw const FormatException('授权服务来源不匹配');
      }
    }
    return info;
  }

  static Future<McpCatalogEntry> resolve(
    CloudStore store,
    Uri resource,
    String redirect,
    McpOAuthTransport send,
  ) async {
    final info = await metadata(resource, send);
    final supportsRefresh =
        (info['grant_types_supported'] as List?)?.contains('refresh_token') ==
        true;
    final key =
        'mcp-client/${crypto.sha256.convert(utf8.encode(jsonEncode([resource.toString(), info['issuer'], info['registration_endpoint'], redirect, supportsRefresh])))}';
    String? id = store.get(key)?.value['client_id'] as String?;
    if (id == null) {
      final response = await send(
        Uri.parse(info['registration_endpoint'] as String),
        registration: {
          'client_name': 'π',
          'redirect_uris': [redirect],
          'token_endpoint_auth_method': 'none',
          'grant_types': [
            'authorization_code',
            if (supportsRefresh) 'refresh_token',
          ],
          'response_types': ['code'],
        },
      );
      id = response['client_id'] as String?;
      if (id == null ||
          id.isEmpty ||
          id.length > 512 ||
          response['client_secret'] != null)
        throw const FormatException('服务暂不支持自动注册，请使用现有连接方式');
      try {
        store.put(key, {'client_id': id}, null);
      } on RevisionConflict {
        id = store.get(key)!.value['client_id'] as String;
      }
    }
    return McpCatalogEntry(
      id: resource.toString() == feishu ? 'feishu' : 'custom',
      name: resource.host,
      description: '',
      url: resource,
      version: '1',
      runtime: 'remote_https',
      authMode: 'oauth',
      status: 'verified',
      authorizeUrl: Uri.parse(info['authorization_endpoint'] as String),
      tokenUrl: Uri.parse(info['token_endpoint'] as String),
      clientId: id,
    );
  }
}
