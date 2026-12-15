part of 'mcp_connection_service.dart';

/// OAuth credentials for one specific private tool. Never enumerate these
/// in MCP discovery or treat a REST endpoint as an MCP server.
extension PersonalApiGrant on McpConnectionService {
  static String idFor(String tool) =>
      'pi-api-${crypto.sha256.convert(utf8.encode(tool))}';
  static bool isId(String id) => RegExp(r'^pi-api-[a-f0-9]{64}$').hasMatch(id);
  static String key(String tenant, String id) => 'personal-api/$tenant/$id';

  static Map<String, Object?> publicStatus(StoredDocument doc) => {
    ...McpConnectionService._public(doc),
    'catalog_id': 'pi-private-api',
  };

  static void revoke(CloudStore store, String tenant, String tool) {
    final id = idFor(tool);
    final path = key(tenant, id);
    final current = store.get(path);
    if (current != null) store.delete(path, expectedRevision: current.revision);
  }

  Map<String, Object?> preparePersonalApi(
    String tenant,
    String tool,
    Uri resource,
    String binding,
  ) {
    final id = idFor(tool);
    final path = key(tenant, id);
    final current = store.get(path);
    if (current != null &&
        current.value['binding'] == binding &&
        current.value['url'] == resource.toString()) {
      return publicStatus(current);
    }
    final now = DateTime.now().toUtc().toIso8601String();
    return publicStatus(
      store.put(path, {
        'id': id,
        'name': resource.host,
        'url': resource.toString(),
        'binding': binding,
        'activation_id': McpConnectionService._uuid.v4(),
        'created_at': now,
        'updated_at': now,
        'auth_mode': 'oauth',
        'status': 'needs_login',
        'enabled': true,
      }, current?.revision),
    );
  }

  Future<McpConnectionCredentials> personalCredentials(
    String tenant,
    String tool,
    String binding,
  ) async {
    final conn = await _read(tenant, idFor(tool), privateApi: true);
    if (conn.bearerToken == null ||
        !personalGrantCurrent(tenant, conn, binding)) {
      throw StateError('授权已变化，请核对后重试');
    }
    return conn;
  }

  bool personalGrantCurrent(
    String tenant,
    McpConnectionCredentials conn,
    String binding,
  ) {
    final value = store.get(key(tenant, conn.id))?.value;
    return value != null &&
        value['binding'] == binding &&
        value['status'] == 'ready' &&
        value['url'] == conn.url.toString() &&
        _authorizationRevision(value) == conn.authorizationRevision;
  }
}
