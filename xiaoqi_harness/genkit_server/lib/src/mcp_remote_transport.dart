import 'package:genkit_mcp/genkit_mcp.dart';
import 'package:http/http.dart' as http;
import 'package:mcp_dart/mcp_dart.dart' show OAuthBearerChallengeParameters;

/// mcp_dart 2.4.2 constructs one http.Client per Streamable HTTP transport.
/// Genkit creates that transport in its constructor, enable and restart.
/// Keep the SDK's HTTP/SSE handling, session, cancellation and notifications.
GenkitMcpClient createRemoteMcpClient(
  McpClientOptions options, {
  required http.Client Function() httpClient,
  void Function(McpAuthDenied?)? onAuthResponse,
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
  http.Client scoped() =>
      McpOriginClient(endpoint, httpClient(), onAuthResponse);
  return http.runWithClient(() => _RemoteMcpClient(options, scoped), scoped);
}

/// The SDK normalizes HTTP errors, so capture the challenge on the actual
/// MCP POST. Do not infer the auth method from an unrelated GET or an error
/// string, and never retain the raw header.
final class McpAuthDenied implements Exception {
  factory McpAuthDenied(int status, String challenge) {
    final parsed = OAuthBearerChallengeParameters.fromHeader(challenge);
    // A malformed OAuth hint must not be reinterpreted as a request for a PAT.
    final mentionsMetadata = RegExp(
      r'\bresource_metadata\s*=',
      caseSensitive: false,
    ).hasMatch(challenge);
    return McpAuthDenied._(
      status,
      parsed != null,
      parsed?.resourceMetadata?.toString() ?? (mentionsMetadata ? '' : null),
      parsed?.scope,
    );
  }
  const McpAuthDenied._(
    this.status,
    this.bearer,
    this.resourceMetadata,
    this.scope,
  );
  final int status;
  final bool bearer;
  final String? resourceMetadata;
  final String? scope;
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
  McpOriginClient(this._endpoint, this._delegate, [this._onAuthResponse]);

  final Uri _endpoint;
  final http.Client _delegate;
  final void Function(McpAuthDenied?)? _onAuthResponse;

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
    if (request.method == 'POST' && _onAuthResponse != null) {
      final status = response.statusCode;
      _onAuthResponse(
        status == 401 || status == 403
            ? McpAuthDenied(status, response.headers['www-authenticate'] ?? '')
            : null,
      );
    }
    if (response.statusCode >= 300 && response.statusCode < 400) {
      await response.stream.listen(null).cancel();
      throw http.ClientException('MCP 服务返回了重定向，请确认服务地址');
    }
    if (response.statusCode >= 400) {
      // mcp_dart includes the response body in initialization errors. A
      // provider might echo a credential there. Preserve only the status.
      await response.stream.listen(null).cancel();
      return http.StreamedResponse(const Stream.empty(), response.statusCode);
    }
    return response;
  }

  @override
  void close() => _delegate.close();
}
