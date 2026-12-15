import 'dart:convert';
import 'dart:io';

import 'package:genkit_mcp/genkit_mcp.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';
import 'package:xiaoqi_genkit_server/src/mcp_connection_service.dart';
import 'package:xiaoqi_genkit_server/src/mcp_remote_transport.dart';

final _endpoint = Uri.parse('https://tools.example.test/mcp');

class _Probe extends http.BaseClient {
  _Probe({this.redirect});

  final Uri? redirect;
  final methods = <String>[];
  final requests = <http.BaseRequest>[];
  bool closed = false;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (closed) throw StateError('unexpected request after close');
    requests.add(request);
    final body = await request.finalize().bytesToString();
    if (redirect != null) {
      return http.StreamedResponse(
        const Stream.empty(),
        307,
        headers: {'location': redirect.toString()},
      );
    }
    if (request.method != 'POST' || body.isEmpty) {
      return http.StreamedResponse(const Stream.empty(), 405);
    }
    final message = jsonDecode(body) as Map;
    final method = message['method'] as String;
    methods.add(method);
    if (message['id'] == null) {
      return http.StreamedResponse(const Stream.empty(), 202);
    }
    final result = switch (method) {
      'initialize' => {
        'protocolVersion': '2025-11-25',
        'capabilities': {'tools': {}},
        'serverInfo': {'name': 'fixture', 'version': '1'},
      },
      'tools/list' => {
        'tools': [
          {
            'name': 'read',
            'inputSchema': {'type': 'object'},
          },
        ],
      },
      'tools/call' => {
        'content': [
          {'type': 'text', 'text': 'ok'},
        ],
      },
      _ => null,
    };
    final json = jsonEncode({
      'jsonrpc': '2.0',
      'id': message['id'],
      if (result != null)
        'result': result
      else
        'error': {'code': -32601, 'message': 'Method not found'},
    });
    return http.StreamedResponse(
      Stream.value(utf8.encode(json)),
      200,
      headers: {'content-type': 'application/json'},
    );
  }

  @override
  void close() => closed = true;
}

McpClientOptions _options(Uri endpoint) => McpClientOptions(
  name: 'fixture',
  mcpServer: McpServerConfig(
    url: endpoint,
    headers: {'Authorization': 'Bearer fixture'},
    timeout: const Duration(seconds: 3),
  ),
);

void main() {
  test(
    'the SDK reports the actual MCP POST challenge without leaking or confusing SSE responses',
    () async {
      McpAuthDenied? denied;
      final sdk = createRemoteMcpClient(
        _options(_endpoint),
        onAuthResponse: (value) => denied = value,
        httpClient: () => MockClient(
          (request) async => http.Response(
            '',
            401,
            headers: {
              'www-authenticate': request.method == 'POST'
                  ? 'Basic realm="legacy", scope="ignored", '
                        'Bearer realm="fixture", scope="files:read profile", '
                        'resource_metadata="https://tools.example.test/auth"'
                  : 'Basic',
            },
          ),
        ),
      );
      addTearDown(sdk.close);
      await expectLater(sdk.ready(), throwsA(anything));
      expect(denied?.status, 401);
      expect(denied?.bearer, isTrue);
      expect(denied?.resourceMetadata, 'https://tools.example.test/auth');
      expect(denied?.scope, 'files:read profile');
    },
  );

  test(
    'transport strips credential echoes from errors before SDK logging',
    () async {
      final client = McpOriginClient(
        _endpoint,
        MockClient(
          (request) async => http.Response('rejected private-token', 403),
        ),
      );
      addTearDown(client.close);
      final response = await client.post(_endpoint);
      expect(response.statusCode, 403);
      expect(response.body, isEmpty);
    },
  );

  test(
    'Genkit binds the entire transport lifecycle to the scoped client',
    () => http.runWithClient(() async {
      final clients = <_Probe>[];
      final sdk = createRemoteMcpClient(
        _options(_endpoint),
        httpClient: () {
          final probe = _Probe();
          clients.add(probe);
          return probe;
        },
      );
      addTearDown(sdk.close);
      await sdk.ready();
      for (var round = 0; round < 3; round++) {
        if (round == 1) await sdk.restart();
        if (round == 2) {
          await sdk.disable();
          await sdk.enable();
        }
        expect(clients, hasLength(round + 1));
        final tools = await sdk.listTools();
        expect((tools['tools'] as List).single['name'], 'read');
        final result = await sdk.callTool(name: 'read');
        expect((result['content'] as List).single['text'], 'ok');
        expect(
          clients.last.methods,
          containsAllInOrder([
            'server/discover',
            'initialize',
            'notifications/initialized',
            'tools/list',
            'tools/call',
          ]),
        );
        expect(
          clients.last.requests.map((request) => request.method),
          contains('GET'),
          reason: 'initialized starts the SDK SSE request',
        );
        expect(
          clients.last.requests.every(
            (request) =>
                request.url == _endpoint &&
                request.headers['authorization'] == 'Bearer fixture' &&
                !request.followRedirects &&
                request is http.AbortableRequest,
          ),
          isTrue,
        );
      }
      await sdk.close();
      expect(clients.every((client) => client.closed), isTrue);
    }, () => throw StateError('unscoped HTTP transport')),
  );

  test(
    'redirected SDK initialization cannot switch the authorized service',
    () => http.runWithClient(() async {
      final probe = _Probe(redirect: Uri.parse('https://two.example.test/'));
      final sdk = createRemoteMcpClient(
        _options(_endpoint),
        httpClient: () => probe,
      );
      addTearDown(sdk.close);
      await expectLater(sdk.ready(), throwsA(anything));
      expect(probe.requests, isNotEmpty);
      expect(
        probe.requests.every(
          (request) => request.url == _endpoint && !request.followRedirects,
        ),
        isTrue,
      );
      expect(probe.closed, isTrue);
    }, () => throw StateError('unscoped HTTP transport')),
  );

  test(
    'separate Genkit connections never share a client or origin',
    () => http.runWithClient(() async {
      await Future.wait([
        for (final uri in [
          _endpoint,
          Uri.parse('https://two.example.test/mcp'),
        ])
          () async {
            final probe = _Probe();
            final sdk = createRemoteMcpClient(
              _options(uri),
              httpClient: () => probe,
            );
            try {
              await sdk.ready();
              await sdk.listTools();
              expect(
                probe.requests.every((request) => request.url == uri),
                isTrue,
              );
            } finally {
              await sdk.close();
            }
          }(),
      ]);
    }, () => throw StateError('unscoped HTTP transport')),
  );

  test(
    'every request rejects foreign origins, embedded identities and Host overrides',
    () async {
      final probe = _Probe();
      final client = McpOriginClient(_endpoint, probe);
      addTearDown(client.close);
      for (final target in [
        'https://two.example.test/mcp',
        'http://tools.example.test/mcp',
        'https://tools.example.test:8443/mcp',
        'https://guest@tools.example.test/mcp',
        'https://tools.example.test/mcp#fragment',
      ]) {
        await expectLater(
          client.get(Uri.parse(target)),
          throwsA(isA<http.ClientException>()),
        );
      }
      await expectLater(
        client.get(_endpoint, headers: {'Host': 'two.example.test'}),
        throwsA(isA<http.ClientException>()),
      );
      expect(probe.requests, isEmpty);
    },
  );

  test('redirects are always refused, including SSE and teardown', () async {
    for (final target in [
      _endpoint.replace(path: '/login'),
      Uri.parse('https://two.example.test/redirect'),
    ]) {
      final probe = _Probe(redirect: target);
      final client = McpOriginClient(_endpoint, probe);
      for (final method in ['GET', 'POST', 'DELETE']) {
        final request = http.AbortableRequest(method, _endpoint);
        await expectLater(
          client.send(request),
          throwsA(isA<http.ClientException>()),
        );
        expect(probe.requests.last, same(request));
        expect(request.followRedirects, isFalse);
      }
      expect(probe.requests, hasLength(3));
      client.close();
    }
  });

  test(
    'the socket factory rejects proxies and other origins before DNS',
    () async {
      final io = _IoProbe();
      final client = HttpOverrides.runZoned(
        () => McpConnectionService.publicClient(_endpoint),
        createHttpClient: (_) => io,
      );
      expect(client, same(io));
      expect(io.proxy(_endpoint), 'DIRECT');
      await expectLater(
        io.factory(_endpoint, 'proxy.example.test', 443),
        throwsFormatException,
      );
      await expectLater(
        io.factory(Uri.parse('https://two.example.test/'), null, null),
        throwsFormatException,
      );
      expect(
        () => McpConnectionService.publicClient(Uri.parse('http://localhost/')),
        throwsFormatException,
      );
    },
  );
}

class _IoProbe implements HttpClient {
  late String Function(Uri) proxy;
  late Future<ConnectionTask<Socket>> Function(Uri, String?, int?) factory;

  @override
  set findProxy(String Function(Uri)? callback) => proxy = callback!;

  @override
  set connectionFactory(
    Future<ConnectionTask<Socket>> Function(Uri, String?, int?)? callback,
  ) => factory = callback!;

  @override
  set connectionTimeout(Duration? timeout) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
