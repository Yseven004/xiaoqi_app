import 'package:genkit_mcp/genkit_mcp.dart';
import 'package:http/http.dart' as http;

/// mcp_dart 2.4.2 constructs one http.Client per Streamable HTTP transport.
/// Genkit creates that transport in its constructor, enable and restart.
/// Keep the SDK's HTTP/SSE handling, session, cancellation and notifications.
GenkitMcpClient createRemoteMcpClient(
  McpClientOptions options, {
  required http.Client Function() httpClient,
}) {
  final server = options.mcpServer;
  final endpoint = server.url;
  if (endpoint == null ||
      endpoint.scheme != 'https' ||
      endpoint.host.isEmpty ||
      endpoint.userInfo.isNotEmpty ||
      server.command != null ||
      server.transport != null) {
    throw const FormatException('请提供有效的 HTTPS 远程 MCP 地址');
  }
  http.Client scoped() => McpOriginClient(endpoint, httpClient());
  return http.runWithClient(() => _RemoteMcpClient(options, scoped), scoped);
}

class _RemoteMcpClient extends GenkitMcpClient {
  _RemoteMcpClient(super.options, this._factory);

  final http.Client Function() _factory;

  @override
  Future<void> enable() => http.runWithClient(super.enable, _factory);

  @override
  Future<void> restart() => http.runWithClient(super.restart, _factory);
}

/// The delegate pins a vetted address on each new connection. Enforce the
/// origin on *every* request, including requests on a reused connection.
class McpOriginClient extends http.BaseClient {
  McpOriginClient(this._endpoint, this._delegate);

  final Uri _endpoint;
  final http.Client _delegate;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final uri = request.url;
    if (uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasFragment ||
        uri.origin != _endpoint.origin ||
        request.headers.keys.any((key) => key.toLowerCase() == 'host')) {
      throw http.ClientException('MCP 请求地址与授权服务不一致');
    }
    // Forward the original AbortableRequest, including its cancellation hook.
    request.followRedirects = false;
    final response = await _delegate.send(request);
    if (response.statusCode >= 300 && response.statusCode < 400) {
      await response.stream.listen(null).cancel();
      throw http.ClientException('MCP 服务返回了重定向，请确认服务地址');
    }
    return response;
  }

  @override
  void close() => _delegate.close();
}
