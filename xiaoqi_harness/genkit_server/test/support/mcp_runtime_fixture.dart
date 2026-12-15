import 'dart:convert';
import 'dart:io';
import 'package:genkit/genkit.dart';
import 'package:genkit_mcp/genkit_mcp.dart';
import 'package:xiaoqi_genkit_server/src/agent_runtime.dart';
import 'package:xiaoqi_genkit_server/src/image_service.dart';
import 'package:xiaoqi_genkit_server/src/mcp_connection_service.dart';
import 'package:xiaoqi_genkit_server/src/mcp_remote_transport.dart';
import 'package:xiaoqi_genkit_server/src/public_agent_process.dart';
import 'package:xiaoqi_genkit_server/src/store.dart';
import 'package:xiaoqi_genkit_server/src/tool_access_policy.dart';
import 'package:xiaoqi_genkit_server/src/user_action_authorization.dart';

class FixtureMcpConnections extends McpConnectionService {
  FixtureMcpConnections(
    super.store,
    this.port, {
    this.readOnly = false,
    this.toolCount = 1,
    this.userAuthorized = false,
    this.generatedContent = false,
  });
  final int port;
  final bool readOnly;
  final int toolCount;
  final bool userAuthorized;
  final bool generatedContent;
  @override
  List<McpCatalogEntry> catalog() => [
    McpCatalogEntry(
      id: 'fixture',
      name: 'Library',
      description: 'Fixture library',
      url: Uri.parse('https://example.com/mcp'),
      version: '1',
      runtime: 'remote_https',
      authMode: 'none',
      status: 'verified',
      toolEffects: {
        if (userAuthorized) 'make_card': ToolEffect.send,
        if (readOnly && toolCount == 1) 'fetch_card': ToolEffect.read,
        if (readOnly && toolCount > 1)
          for (var i = 0; i < toolCount; i++) 'fetch_card_$i': ToolEffect.read,
      },
      userActions: {
        if (userAuthorized)
          'make_card': UserActionRule(
            description: 'Generate and send an image card to the destination',
            inputSchema: {
              'type': 'object',
              'properties': {
                'destination': {'type': 'string'},
                if (generatedContent) 'content': {'type': 'string'},
              },
              'additionalProperties': false,
            },
            generatedFields: generatedContent ? const ['content'] : const [],
          ),
      },
    ),
  ];
  @override
  Future<GenkitMcpClient> connect(
    McpConnectionCredentials connection, {
    McpNotificationHandler? notificationHandler,
    void Function(McpAuthDenied?)? onAuthResponse,
  }) async {
    if (connection.id == 'unavailable')
      throw StateError('private-connection-diagnostic');
    final client = createMcpClient(
      McpClientOptions(
        name: 'fixture',
        serverName: 'fixture',
        notificationHandler: notificationHandler,
        mcpServer: McpServerConfig(
          url: Uri.parse('http://127.0.0.1:$port/mcp'),
          timeout: connection.serverConfig().timeout,
        ),
      ),
    );
    await client.ready();
    return client;
  }
}

Future<void> main(List<String> args) async {
  final userAuthorized = args.single.startsWith('mcp-user-send');
  final generatedContent = args.single.startsWith('mcp-user-send-generated');
  final publicRead = args.single == 'mcp-public-read';
  final resourceCase = args.single.startsWith('mcp-resource-');
  final readOnly =
      resourceCase ||
      const {
        'mcp-read',
        'mcp-slow-read',
        'mcp-public-read',
        'mcp-large',
        'mcp-large-refresh',
        'mcp-disabled',
        'mcp-reconfigured',
      }.contains(args.single);
  final refreshCatalog = args.single == 'mcp-large-refresh';
  final toolCount = refreshCatalog
      ? 121
      : args.single == 'mcp-large'
      ? 120
      : 1;
  final userText = generatedContent
      ? '请写一条问候并发送到 A'
      : userAuthorized
      ? '请用 MCP 生成图片卡片并发送到 A'
      : readOnly
      ? '请读取 MCP 中已有的图片卡片'
      : '请用 MCP 生成图片卡片';
  final root = await Directory.systemTemp.createTemp('mcp-runtime-');
  final store = CloudStore(root: root.path);
  final rpc = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  var calls = 0;
  var resourceReads = 0;
  var catalogReads = 0;
  final calledTools = <String>[];
  final calledArguments = <Map>[];
  final serving = rpc.listen((request) async {
    if (request.method != 'POST') {
      request.response.statusCode = 405;
      await request.response.close();
      return;
    }
    final body = jsonDecode(await utf8.decoder.bind(request).join()) as Map;
    if (body['id'] == null) {
      request.response.statusCode = 202;
      await request.response.close();
      return;
    }
    if (!const {
      'initialize',
      'tools/list',
      'tools/call',
      'ping',
      'resources/read',
    }.contains(body['method'])) {
      request.response.headers.contentType = ContentType.json;
      request.response.write(
        jsonEncode({
          'jsonrpc': '2.0',
          'id': body['id'],
          'error': {'code': -32601, 'message': 'Method not found'},
        }),
      );
      await request.response.close();
      return;
    }
    if (body['method'] == 'tools/call' && args.single == 'mcp-slow-read')
      await Future<void>.delayed(const Duration(seconds: 16));
    if (body['method'] == 'tools/list') catalogReads++;
    final result = switch (body['method']) {
      'initialize' => {
        'protocolVersion': '2025-11-25',
        'capabilities': {'tools': {}},
        'serverInfo': {'name': 'fixture', 'version': '1'},
      },
      'tools/list' => {
        'tools': [
          for (
            var i = 0;
            i < toolCount - (refreshCatalog && catalogReads == 1 ? 1 : 0);
            i++
          )
            {
              'name': args.single == 'mcp-name-collision'
                  ? 'call_tool'
                  : toolCount > 1
                  ? 'fetch_card_$i'
                  : publicRead
                  ? 'read_wiki_structure'
                  : readOnly
                  ? 'fetch_card'
                  : 'make_card',
              'description': 'Return a real image card',
              'annotations': {'readOnlyHint': true},
              'inputSchema': {
                'type': 'object',
                'properties': {
                  if (publicRead)
                    'repoName': {'type': 'string'}
                  else
                    'destination': {'type': 'string'},
                  if (args.single == 'mcp-alias-repeat')
                    'tag': {'type': 'string'},
                  if (generatedContent) 'content': {'type': 'string'},
                },
                if (publicRead) 'required': ['repoName'],
                if (refreshCatalog && i == 120) 'required': ['destination'],
                'additionalProperties': false,
              },
            },
        ],
      },
      'resources/read' => {
        'contents': [
          {
            'uri': 'fixture://card/large',
            'mimeType': 'text/plain',
            'text':
                'x' *
                (args.single == 'mcp-resource-oversize'
                    ? 33 * 1024 * 1024
                    : 100000),
          },
        ],
      },
      'tools/call' =>
        resourceCase
            ? {
                'content': [
                  {
                    'type': 'resource_link',
                    'uri': 'fixture://card/large',
                    'name': 'large card',
                    'mimeType': 'text/plain',
                  },
                ],
              }
            : args.single == 'mcp-error'
            ? {
                'isError': true,
                'content': [
                  {'type': 'text', 'text': 'permission denied'},
                ],
              }
            : {
                'content': [
                  {
                    'type': 'image',
                    'mimeType': 'image/png',
                    'data':
                        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jGJ0AAAAASUVORK5CYII=',
                  },
                ],
              },
      _ => {},
    };
    if (body['method'] == 'tools/call') {
      calls++;
      calledTools.add((body['params'] as Map)['name'].toString());
      calledArguments.add(
        (body['params'] as Map)['arguments'] as Map? ?? const {},
      );
      if (args.single == 'mcp-alias-unknown' ||
          args.single == 'mcp-user-send-generated-unknown') {
        // The external effect happened, but its response was lost.
        request.response.statusCode = 503;
        await request.response.close();
        return;
      }
    }
    if (body['method'] == 'resources/read') {
      resourceReads++;
      if (args.single == 'mcp-resource-revoked') {
        final record = store.get('mcp/personal/library')!;
        store.put('mcp/personal/library', {
          ...record.value,
          'enabled': false,
        }, record.revision);
      }
    }
    if (body['method'] == 'tools/list' &&
        const {'mcp-disabled', 'mcp-reconfigured'}.contains(args.single)) {
      final record = store.get('mcp/personal/library')!;
      store.put('mcp/personal/library', {
        ...record.value,
        if (args.single == 'mcp-disabled') 'enabled': false,
        if (args.single == 'mcp-reconfigured')
          'encrypted_bearer_token': {'changed': true},
      }, record.revision);
    }
    request.response.headers.contentType = ContentType.json;
    request.response.write(
      jsonEncode({'jsonrpc': '2.0', 'id': body['id'], 'result': result}),
    );
    await request.response.close();
  });
  store.put('mcp/personal/library', {
    'id': 'library',
    'name': 'Library',
    'status': 'ready',
    'url': publicRead
        ? 'https://mcp.deepwiki.com/mcp'
        : 'https://example.com/mcp',
    if (!publicRead) 'catalog_id': 'fixture',
  }, null);
  store.put('task/personal/turn', {'artifacts': [], 'events': []}, null);
  if (args.single.startsWith('mcp-partial-')) {
    store.put('mcp/personal/unavailable', {
      'id': 'unavailable',
      'name': 'Unavailable component',
      'status': 'ready',
      'enabled': args.single != 'mcp-partial-selection',
      'url': 'https://example.com/unavailable',
    }, null);
  }
  final runtime = GenkitXiaoqiAgentRuntime(
    store,
    ImageService(store),
    mcpConnections: FixtureMcpConnections(
      store,
      rpc.port,
      readOnly: readOnly,
      toolCount: toolCount,
      userAuthorized: userAuthorized,
      generatedContent: generatedContent,
    ),
  );
  final request = <String, dynamic>{
    'model_id': 'deepseek-flash',
    'current_turn_text': userText,
    'selected_mcp_connections': [
      if (args.single.startsWith('mcp-partial-')) {'id': 'unavailable'},
      {'id': 'library'},
    ],
  };
  final events = <Map<String, Object?>>[];
  // One dev instance installs process-wide instrumentation for the real agent
  // loop. Runtime instances keep reflection disabled; this owner shuts it down.
  final telemetry =
      (Platform.environment['GENKIT_TELEMETRY_SERVER'] ?? '').isEmpty
      ? null
      : Genkit(promptDir: null, isDevEnv: true);
  final process = PublicAgentProcess('mcp');
  void event(Map<String, Object?> value) {
    events.add(value);
    process.add(value);
  }

  try {
    final first = await runtime.runAgentTurn(
      tenantId: 'personal',
      taskId: 'turn',
      request: request,
      messages: agentMessagesFromRequest([
        {'role': 'user', 'content': userText},
      ]),
      onChunk: (_) {},
      onProcessEvent: event,
      cancellation: CancellationController().token,
    );
    final beforeApproval = calls;
    final pendingRequests = first.messages
        .expand((message) => message.content)
        .where(
          (part) => part.isToolRequest && part.metadata?['interrupt'] is Map,
        )
        .map(
          (part) => ToolRequestPart(
            toolRequest: part.toolRequest!,
            metadata: part.metadata,
          ),
        )
        .toList();
    if (!readOnly && !userAuthorized && pendingRequests.isEmpty)
      throw StateError('Expected an MCP approval interrupt');
    if ((readOnly || args.single == 'mcp-user-send') &&
        pendingRequests.isNotEmpty)
      throw StateError('Read-only MCP unexpectedly required confirmation');
    final pending = pendingRequests.lastOrNull;
    final approval = pending?.metadata?['interrupt'] as Map?;
    final next = readOnly || userAuthorized
        ? first
        : await runtime.runAgentTurn(
            tenantId: 'personal',
            taskId: 'turn',
            request: request,
            messages: first.messages,
            restart: [
              pending!.restart({
                'approved': args.single != 'mcp-denied',
                'approval_hash': approval!['approval_hash'],
              }),
            ],
            onChunk: (_) {},
            onProcessEvent: event,
            cancellation: CancellationController().token,
          );
    final artifacts =
        store.get('task/personal/turn')!.value['artifacts'] as List;
    if (resourceCase)
      stdout.writeln(
        'RESOURCE_RESULT:${jsonEncode({'reads': resourceReads, 'sizes': artifacts.map((a) => a['size']).toList(), 'integrity': artifacts.every((a) => utf8.decode(store.getObject(a['object_key'])) == 'x' * 100000)})}',
      );
    final lastMcp = process.rows.where((row) => row['tool'] == 'mcp_tool').last;
    final task = store.get('task/personal/turn')!.value;
    final succeeded =
        (task['delivery_evidence'] as Map?)?['succeeded'] as Map? ?? const {};
    final mcpSuccesses = succeeded.entries
        .where((entry) => entry.key.toString().startsWith('mcp_'))
        .map((entry) => (entry.value as num).toInt())
        .toList();
    final pendingAfter =
        next.messages
                .expand((message) => message.content)
                .where(
                  (part) =>
                      part.isToolRequest && part.metadata?['interrupt'] is Map,
                )
                .lastOrNull
                ?.metadata?['interrupt']
            as Map?;
    stdout.writeln(
      'RESULT:${jsonEncode({'text': next.text, 'missing': next.extensionEvidenceMissing, 'before_approval': beforeApproval, 'mcp_calls': calls, 'called_tools': calledTools, 'artifacts': artifacts.length, 'mcp_status': lastMcp['status'], 'events': events, 'approval_events': events.where((event) => event['type'] == 'mcp_tool_approval_required').length, 'tool_operation_count': (task['scope_operations'] as Map? ?? const {}).length, 'maximum_mcp_success_count': mcpSuccesses.isEmpty ? 0 : mcpSuccesses.reduce((a, b) => a > b ? a : b), 'called_arguments': calledArguments, 'pending_arguments': pendingAfter?['arguments'], 'pending_hash_changed': pendingAfter?['approval_hash'] != approval?['approval_hash']})}',
    );
  } finally {
    stdout.writeln(
      'MODEL_REQUESTS:${store.get('task/personal/turn')!.value['model_request_runs'] ?? 0}',
    );
    await rpc.close(force: true);
    await serving.cancel();
    store.close();
    await root.delete(recursive: true);
    await telemetry?.shutdown();
  }
}
