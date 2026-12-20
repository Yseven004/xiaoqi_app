import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:genkit/experimental.dart';
import 'package:genkit/genkit.dart';
import 'package:genkit_mcp/genkit_mcp.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pi_resources/capability_selection.dart';
import 'package:pi_resources/tool_interrupts.dart';
import 'package:shelf/shelf_io.dart' as shelf_io;

import 'package:xiaoqi_genkit_server/src/agent_runtime.dart';
import 'package:xiaoqi_genkit_server/src/agent_skill_authoring.dart';
import 'package:xiaoqi_genkit_server/src/api.dart';
import 'package:xiaoqi_genkit_server/src/image_service.dart';
import 'package:xiaoqi_genkit_server/src/mcp_connection_service.dart';
import 'package:xiaoqi_genkit_server/src/mcp_remote_transport.dart';
import 'package:xiaoqi_genkit_server/src/official_catalog.dart';
import 'package:xiaoqi_genkit_server/src/release.dart';
import 'package:xiaoqi_genkit_server/src/selected_skills.dart';
import 'package:xiaoqi_genkit_server/src/skill_market.dart';
import 'package:xiaoqi_genkit_server/src/store.dart';

import 'mcp_runtime_fixture.dart' show FixtureMcpConnections;

const skillText = '''
---
name: fixture-capability
description: Short task-relevant study note rules.
---
A unique instruction for the resumed task: append VERIFIED-PRIVATE-SKILL.
''';
const explicit = '现在从市场安装沉浸复习技能，然后用它整理复习材料。';
const recommended = '查找可以整理复习材料的技能，然后帮我继续。';
const denied = '帮我整理这段材料并查找适合的复习工具。';
const foreign = '现在停用私人重点速记。';
const uninstall = '现在卸载私人重点速记。';
const update = '查看市场里的沉浸复习技能有没有新版本，有的话帮我更新。';
const create = '把以下方法创建成我的个人技能并保存：先提炼重点，再列易错点。';
const connect = '请用“要用的工作区”连接读取里面的复习笔记 https://example.com/mcp';
const mcpUrl = 'https://example.com/mcp';
const otherConnection = 'fixture-first';
const selectedConnection = 'fixture-selected';
const mcpReadMarker = 'VERIFIED-SELECTED-MCP-NOTE';
const makerTitle = '考前笔记';
const owner = 'alice';
const other = 'bob';
const notesChat = '把刚才讨论的运费要点记一下。';
const combinedChat = '用选中的工具查找我记过的复习要点。';
const combinedImageChat = '先查我的复习笔记，再按笔记生成一张光合作用插画并讲解。';
const filesChat = '找另一段对话里的沉浸伴读图，查明画布尺寸。';
const lookupId = 'file_12345678901234567890123456789012';
const notesSkillDescription =
    'Fixture rules for recording conversational notes.';
const notesSkillMarker = 'VERIFIED-CONVERSATION-NOTES';

class _CoalescingClient extends http.BaseClient {
  final _delegate = http.Client();

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final response = await _delegate.send(request);
    // Exercise the normal case where intermediate SSE frames and the terminal
    // result reach the Genkit client in the same transport buffer.
    final bytes = await response.stream.toBytes();
    return http.StreamedResponse(
      Stream.value(bytes),
      response.statusCode,
      headers: response.headers,
      request: request,
    );
  }

  @override
  void close() => _delegate.close();
}

class _TracingMcpConnections extends FixtureMcpConnections {
  _TracingMcpConnections(CloudStore store, int port)
    : super(store, port, readOnly: true);

  final opened = <String>[];

  @override
  Future<GenkitMcpClient> connect(
    McpConnectionCredentials connection, {
    McpNotificationHandler? notificationHandler,
    void Function(McpAuthDenied?)? onAuthResponse,
  }) {
    opened.add(connection.id);
    return super.connect(
      connection,
      notificationHandler: notificationHandler,
      onAuthResponse: onAuthResponse,
    );
  }
}

void expectThat(bool condition, String description, [Object? actual]) {
  if (!condition) throw StateError('$description; got $actual');
}

void seedSkill(CloudStore store, String tenant, String id, String title) {
  final record = normalizeAuthoredSkill(store, tenant, {
    'id': id,
    'kind': 'skill',
    'name': 'fixture-capability',
    'description': '适合整理复习材料',
    'current_version_id': 'v1',
    'versions': [
      {'id': 'v1', 'number': 1, 'content': skillText},
    ],
    'presentation': {'title': title, 'introduction': '整理复习材料'},
  });
  store.put('cap/$tenant/$id', {...record, 'enabled': true}, null);
}

Map<String, dynamic> details(AgentResponse<dynamic> response) {
  expectThat(
    response.finishReason == AgentFinishReason.interrupted,
    'expected a tool interrupt',
    response.text,
  );
  final request = response.toolRequests.single;
  return Map<String, dynamic>.from(request.metadata!['interrupt'] as Map);
}

Message turn(
  String id,
  String text, {
  Map<String, Object?>? selection,
  bool creator = false,
  bool deviceNoteTools = false,
  bool deviceFiles = false,
  bool reading = false,
}) => Message(
  role: Role.user,
  content: [TextPart(text: text)],
  metadata: {
    'xiaoqi_agent_turn': {
      'task_id': id,
      'workflow_id': 'work-$id',
      'user_message_id': 'user-$id',
      'current_turn_text': text,
      'model_id': 'deepseek-flash',
      'network_mode': 'off',
      if (selection != null) ...{
        'capability_scope_operation': 'replace',
        ...capabilityRequestFields(selection),
      },
      if (creator)
        'capability': {
          'type': reading ? 'builtin_skill' : 'action',
          'id': 'create-skill',
        },
      if (deviceNoteTools) 'device_note_tools': true,
      if (deviceFiles) 'device_file_lookup': true,
      if (reading) 'reading_companion_book': 'a' * 64,
    },
  },
);

void installNotesFromMarket(CloudStore store) {
  const id = 'conversation-notes';
  const version = '1.0.0';
  const repository = 'https://github.com/Yseven004/xiaoqi-capabilities';
  final release = {
    'id': id,
    'version': version,
    'type': 'plugin',
    'display_name': '对话笔记',
    'description': '记录和管理学习空间笔记。',
    'host_api': 1,
    'required_tools': ['manage_notes', 'write_task_text_file'],
    'runtime': <String, dynamic>{},
    'capabilities': ['notes.manage'],
    'mcp': null,
    'source_commit': 'a' * 40,
    'asset_sha256': 'b' * 64,
    'asset_url': '$repository/releases/download/$id-v$version/$id.zip',
  };
  installOfficialPackage(
    store,
    packageId: id,
    release: release,
    files: {
      'xiaoqi-capability.json': utf8.encode(jsonEncode(release)),
      'plugin.json': utf8.encode(
        jsonEncode({
          r'$schema':
              'https://agent-plugins.org/schemas/1.0.0/plugin.schema.json',
          'name': id,
        }),
      ),
      'PROVENANCE.json': utf8.encode(
        jsonEncode({
          'author': 'Fixture',
          'copyright': 'Fixture',
          'license': 'MIT',
          'version': version,
          'original': true,
          'repository': repository,
          'adaptation': '使用真实市场安装路径测试。',
          'limitations': '本地脚本模型。',
        }),
      ),
      'LICENSE.md': utf8.encode('MIT'),
      'skills/$id/SKILL.md': utf8.encode(
        '---\nname: $id\ndescription: $notesSkillDescription\n---\n'
        '$notesSkillMarker\nUse manage_notes to record the chosen topic.',
      ),
      'skills/note-visualize/SKILL.md': utf8.encode(
        '---\nname: note-visualize\ndescription: Produce a note visualization.\n---\n'
        'Use write_task_text_file to save the visualization.',
      ),
    },
  );
  final market = SkillMarket(store);
  final publication = market.publications.singleWhere(
    (entry) => entry.value['capability_id'] == id,
  );
  market.install(
    owner,
    publication.value['id'] as String,
    publication.revision,
  );
}

Future<AgentResponse<Map<String, dynamic>>> finish(
  AgentTurn<Map<String, dynamic>> turn,
) async {
  await turn.stream.drain<void>();
  return turn.response;
}

Future<void> main(List<String> args) async {
  final dir = await Directory.systemTemp.createTemp('xiaoqi-capability-chat');
  final store = CloudStore(root: dir.path);
  final mcpRpc = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  final mcpCalls = <String>[];
  final mcpWorker = mcpRpc.listen((request) async {
    if (request.method != 'POST') {
      request.response.statusCode = HttpStatus.methodNotAllowed;
      await request.response.close();
      return;
    }
    final body = jsonDecode(await utf8.decoder.bind(request).join()) as Map;
    if (body['id'] == null) {
      request.response.statusCode = HttpStatus.accepted;
      await request.response.close();
      return;
    }
    final method = body['method'];
    if (!const {
      'initialize',
      'tools/list',
      'tools/call',
      'ping',
    }.contains(method)) {
      // This fixture serves the stateful protocol. Let the SDK fall back from
      // stateless discovery when it probes for newer protocol support.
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
    if (method == 'tools/call') {
      final params = body['params'] as Map;
      mcpCalls.add(params['name'].toString());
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
            'name': 'fetch_card',
            'description': 'Read a workspace note by its key.',
            'annotations': {'readOnlyHint': true},
            'inputSchema': {
              'type': 'object',
              'properties': {
                'destination': {'type': 'string'},
              },
              'additionalProperties': false,
            },
          },
        ],
      },
      'tools/call' => {
        'content': [
          {'type': 'text', 'text': mcpReadMarker},
        ],
      },
      _ => {},
    };
    request.response.headers.contentType = ContentType.json;
    request.response.write(
      jsonEncode({'jsonrpc': '2.0', 'id': body['id'], 'result': result}),
    );
    await request.response.close();
  });
  final mcp = _TracingMcpConnections(store, mcpRpc.port);
  for (final id in [otherConnection, selectedConnection]) {
    store.put('mcp/$owner/$id', {
      'id': id,
      'name': id == selectedConnection ? '要用的工作区' : '其他工作区',
      'url': mcpUrl,
      'catalog_id': 'fixture',
      'auth_mode': 'none',
      'status': id == selectedConnection ? 'needs_auth' : 'ready',
      if (id == otherConnection) 'tool_count': 1,
    }, null);
  }
  seedSkill(store, 'publisher', 'explicit-cap', '沉浸复习技能');
  seedSkill(store, 'publisher', 'recommended-cap', '复习材料整理');
  seedSkill(store, 'publisher', 'denied-cap', '复习工具候选');
  seedSkill(store, owner, 'private-cap', '私人重点速记');
  for (final id in ['explicit-cap', 'recommended-cap', 'denied-cap']) {
    SkillMarket(store).publish('publisher', id, 1, 0);
  }
  for (final tenant in [owner, other]) {
    store.put('device/${sha256.convert(utf8.encode(tenant))}', {
      'tenant_id': tenant,
      'device_id': 'device-$tenant',
      'auth_method': 'email',
      'account_email': '$tenant@example.test',
      'revoked_at': null,
    }, null);
  }
  var imageCalls = 0;
  final api = XiaoqiApi(
    store,
    GenkitXiaoqiAgentRuntime(
      store,
      ImageService(
        store,
        apiKey: 'fixture-image-only',
        client: MockClient((request) async {
          imageCalls++;
          return http.Response(
            '{"data":[{"b64_json":"iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jGJ0AAAAASUVORK5CYII="}]}',
            200,
          );
        }),
      ),
      mcpConnections: mcp,
    ),
    officialCatalogRefresher: (_) async => {'updated_count': 0},
  );
  final server = await shelf_io.serve(
    api.handler,
    InternetAddress.loopbackIPv4,
    0,
  );
  final agentUrl = 'http://127.0.0.1:${server.port}/v1/agent/chat';
  Map<String, String> headers(String tenant) => {
    'authorization': 'Bearer $tenant',
    'x-xiaoqi-contract': apiContractVersion,
  };
  final agents = {
    for (final tenant in [owner, other])
      tenant: remoteAgent<Map<String, dynamic>>(
        url: agentUrl,
        headers: () => headers(tenant),
      ),
  };
  final alice = agents[owner]!;
  final bob = agents[other]!;
  final coalescingClient = _CoalescingClient();
  final creatorAgent = remoteAgent<Map<String, dynamic>>(
    url: agentUrl,
    headers: () => headers(owner),
    httpClient: coalescingClient,
  );
  try {
    if (args.contains('--compression')) {
      final chat = alice.chat();
      final prior = await finish(
        chat.sendStream(message: turn('context-old', '先记下本轮的设计进度')),
      );
      final current = await finish(
        chat.sendStream(message: turn('context-main', '请压缩当前对话并继续')),
      );
      expectThat(
        current.text.contains('请使用快捷操作'),
        'chat must not start manual compression',
      );
      Future<Map> post(
        String tenant,
        String name,
        String id, {
        int status = 200,
      }) async {
        final res = await http.post(
          Uri.parse(agentUrl.replaceFirst('/chat', '/context/$name')),
          headers: headers(tenant),
          body: jsonEncode({'snapshot_id': id}),
        );
        expectThat(
          res.statusCode == status,
          'context $name unexpected status',
          res.statusCode,
        );
        return jsonDecode(res.body) as Map;
      }

      Future<void> toggle(String tenant, bool visible) async {
        final res = await http.put(
          Uri.parse(
            agentUrl.replaceFirst('/agent/chat', '/builtin-skill-settings'),
          ),
          headers: headers(tenant),
          body: jsonEncode({
            'menu_item': 'builtin:context-compression',
            'visible': visible,
          }),
        );
        expectThat(res.statusCode == 200, 'menu toggle failed', res.statusCode);
      }

      final id = current.snapshotId!;
      await post(owner, 'compact', id, status: 403);
      await toggle(owner, true);
      await toggle(other, true);
      await post(other, 'compact', id, status: 404);
      await post(other, 'usage', id, status: 404);
      expectThat(
        (await post(owner, 'usage', id))['percent'] is num,
        'usage unavailable',
      );
      expectThat(
        (await post(owner, 'compact', prior.snapshotId!))['status'] ==
            'unchanged',
        'too little history',
      );
      // Both requests reach the same runtime before the summary model replies.
      final attempts = await Future.wait([
        for (var i = 0; i < 2; i++)
          http.post(
            Uri.parse(agentUrl.replaceFirst('/chat', '/context/compact')),
            headers: headers(owner),
            body: jsonEncode({'snapshot_id': id}),
          ),
      ]);
      expectThat(
        attempts.where((r) => r.statusCode == 409).length == 1,
        'expected one busy response',
      );
      final done =
          jsonDecode(attempts.singleWhere((r) => r.statusCode == 200).body)
              as Map;
      final child = done['snapshot_id'] as String;
      expectThat(
        done['status'] == 'compressed' && child != id,
        'child missing',
      );
      expectThat(
        (await post(owner, 'compact', id))['snapshot_id'] == child,
        'retry created a second summary',
      );
      expectThat(
        (await post(owner, 'compact', child))['status'] == 'unchanged',
        'duplicated summary',
      );
      final unauthorized = await http.post(
        Uri.parse(agentUrl.replaceFirst('/chat', '/context/compact')),
        headers: {'x-xiaoqi-contract': apiContractVersion},
        body: jsonEncode({'snapshot_id': id}),
      );
      expectThat(unauthorized.statusCode == 401, 'anonymous compact allowed');
      final tampered = await http.post(
        Uri.parse(agentUrl.replaceFirst('/chat', '/context/compact')),
        headers: headers(owner),
        body: jsonEncode({'snapshot_id': id, 'messages': []}),
      );
      expectThat(
        tampered.statusCode == 400,
        'client supplied messages accepted',
      );
      final after = await post(owner, 'usage', child);
      expectThat(
        after['percent'] is num && after.length == 2,
        'leaked conversation',
      );
      final saved = await CloudSessionStore(
        store,
      ).getSnapshot(snapshotId: child, context: {'tenant_id': owner});
      final raw = jsonEncode(saved!.state!.messages);
      expectThat(
        saved.parentId == id &&
            saved.sessionId == current.sessionId &&
            raw.contains('ORIGINAL_421') &&
            raw.contains('SUMMARY_421') &&
            !raw.contains('compact-421'),
        'wrong parent, original history or metadata',
      );
      final next = await finish(
        alice
            .chat(snapshotId: child)
            .sendStream(message: turn('context-next', '继续当前分支')),
      );
      final sibling = await finish(
        alice
            .chat(snapshotId: id)
            .sendStream(message: turn('context-sibling', '继续压缩前的分支')),
      );
      expectThat(
        next.text.contains('摘要可用') && sibling.text.contains('原文可用'),
        'compression leaked across branches',
      );
      await toggle(owner, false);
      await post(owner, 'compact', id, status: 403);
      print('CHAT_CAPABILITY_OK');
      return;
    }
    if (args.contains('--memory')) {
      var resumed = false;
      final client = remoteAgent<Map<String, dynamic>>(
        url: agentUrl,
        headers: () => {
          ...headers(owner),
          'x-pi-memory-tools': '1.0.0',
          if (!resumed) 'x-pi-memory-match': '1',
          if (resumed)
            'x-pi-memory': base64UrlEncode(
              utf8.encode(jsonEncode(['r1 PRIVATE_DEMO_318'])),
            ),
        },
      );
      final chat = client.chat();
      final paused = await finish(
        chat.sendStream(message: turn('memory-read', '什么是机会成本？')),
      );
      expectThat(
        paused.interrupts.length == 1 &&
            paused.interrupts.single.name == 'recall_memory' &&
            details(paused)['type'] == 'memory_device_operation',
        'no real device interrupt',
        paused.text,
      );
      resumed = true;
      final done = await finish(
        chat.resumeStream(
          respond: [
            paused.interrupts.single.respond({
              'status': 'matched',
              'revision': 1,
              'matches': [
                {'ref': 'r1', 'scope': 'account'},
              ],
            }),
          ],
        ),
      );
      expectThat(
        done.sessionId == paused.sessionId && done.text.contains('术语解释完成'),
        'resume failed',
        done.text,
      );
      final saved = await client.getSnapshot(snapshotId: done.snapshotId);
      expectThat(
        saved != null &&
            !jsonEncode(saved.raw.toJson()).contains('PRIVATE_DEMO_318'),
        'private data in snapshot',
      );
      resumed = false;
      final writer = client.chat();
      final writing = await finish(
        writer.sendStream(message: turn('memory-write', '请记住我喜欢简短回答')),
      );
      expectThat(
        writing.interrupts.single.name == 'update_memory' &&
            details(writing)['operation']['action'] == 'add',
        'write was not interrupted',
      );
      final written = await finish(
        writer.resumeStream(
          respond: [
            writing.interrupts.single.respond({
              'status': 'saved',
              'revision': 1,
            }),
          ],
        ),
      );
      expectThat(written.text.contains('保存回执'), 'write did not resume');

      final eraser = client.chat();
      final reading = await finish(
        eraser.sendStream(message: turn('memory-forget', '请忘掉术语偏好')),
      );
      expectThat(
        reading.interrupts.single.name == 'recall_memory',
        'no target lookup',
      );
      resumed = true;
      final deleting = await finish(
        eraser.resumeStream(
          respond: [
            reading.interrupts.single.respond({
              'status': 'matched',
              'revision': 1,
              'matches': [
                {'ref': 'r1', 'scope': 'account'},
              ],
            }),
          ],
        ),
      );
      resumed = false;
      expectThat(
        deleting.interrupts.single.name == 'forget_memory' &&
            details(deleting)['operation']['ref'] == 'r1',
        'wrong forget target',
      );
      final cancelled = await finish(
        eraser.resumeStream(
          respond: [
            deleting.interrupts.single.respond({'status': 'cancelled'}),
          ],
        ),
      );
      expectThat(
        cancelled.text.contains('取消删除'),
        'cancelled forget reported success',
      );
      final last = await client.getSnapshot(snapshotId: cancelled.snapshotId);
      expectThat(
        !jsonEncode(last!.raw.toJson()).contains('PRIVATE_DEMO_318'),
        'private memory stored in resumed session',
      );
      await client.close();
      print('CHAT_CAPABILITY_OK');
      return;
    }
    if (args.contains('--files-only')) {
      final bytes = utf8.encode('{"width":320,"height":180}');
      const key = 'tenants/alice/tasks/previous/artifacts/graph';
      store.putTaskBlob(key, bytes);
      store.put('task/alice/previous', {
        'status': 'completed',
        'device_id': 'device-alice',
        'artifacts': [
          {
            'id': 'graph',
            'name': 'visualization.json',
            'media_type': 'application/json',
            'object_key': key,
            'size': bytes.length,
            'sha256': sha256.convert(bytes).toString(),
          },
        ],
      }, null);
      final reader = remoteAgent<Map<String, dynamic>>(
        url: agentUrl.replaceFirst('/agent/chat', '/agent/reading-discussion'),
        headers: () => headers(owner),
      );
      for (final reading in [false, true]) {
        final files = (reading ? reader : alice).chat();
        final list = await finish(
          files.sendStream(
            message: turn(
              reading ? 'reading-file-task' : 'file-task',
              filesChat,
              deviceFiles: true,
              reading: reading,
            ),
          ),
        );
        expectThat(
          details(list)['action'] == 'library' &&
              list.interrupts.single.name == 'list_task_files',
          'library lookup expected',
        );
        final read = await finish(
          files.resumeStream(
            respond: [
              list.interrupts.single.respond(
                jsonEncode({
                  'ok': true,
                  'files': [
                    {'name': 'visualization.json', 'material_id': lookupId},
                  ],
                }),
              ),
            ],
          ),
        );
        expectThat(
          details(read)['material_id'] == lookupId &&
              read.interrupts.single.name == 'read_task_material',
          'exact file selection expected',
        );
        final done = await finish(
          files.resumeStream(
            restart: [
              read.interrupts.single.restart({
                'ok': true,
                'material_id': lookupId,
                'name': 'visualization.json',
                'artifact_id': 'previous/graph',
              }),
            ],
          ),
        );
        expectThat(
          done.sessionId == list.sessionId &&
              done.text.contains('320×180') &&
              done.finishReason == AgentFinishReason.stop,
          'expected verified content',
          done.text,
        );
      }
      final created = await finish(
        reader.chat().sendStream(
          message: turn('reading-create', create, creator: true, reading: true),
        ),
      );
      expectThat(
        created.text == '已加入我的技能。' &&
            AgentSkillAuthoring(
                  store,
                ).receiptForTask(owner, 'reading-create')?['status'] ==
                'enabled',
        'reading quick action must persist an authorized skill',
      );
      await reader.close();
      print('CHAT_CAPABILITY_OK');
      return;
    }
    if (args.contains('--notes-only')) {
      installNotesFromMarket(store);
      final notes = alice.chat();
      final pendingNote = await finish(
        notes.sendStream(
          message: turn(
            'conversation-notes-task',
            notesChat,
            deviceNoteTools: true,
          ),
        ),
      );
      final noteDetails =
          pendingNote.toolRequests.first.metadata!['interrupt'] as Map;
      expectThat(
        pendingNote.finishReason == AgentFinishReason.interrupted &&
            pendingNote.interrupts.length == 2 &&
            pendingNote.interrupts.every((it) => it.name == 'manage_notes') &&
            noteDetails['type'] == 'note_device_operation' &&
            noteDetails['operation'] is Map &&
            (noteDetails['operation'] as Map)['action'] == 'create',
        'the installed notes plugin must reach the real device write interrupt',
        noteDetails,
      );
      final seen = <String?>[];
      final replies = await AgentReplyCollector().collect(
        pendingNote.toolRequests,
        isCurrent: () => true,
        handle: (interrupt, _) async {
          seen.add(interrupt.ref);
          return interrupt.respond(
            interrupt.ref == 'second-note'
                ? {'status': 'skipped'}
                : {
                    'status': 'saved',
                    'note': {'id': 42, 'title': '采购运费'},
                  },
          );
        },
      );
      expectThat(
        seen.join(',') == 'create-conversation-note,second-note',
        'both device requests must run in order exactly once',
        seen,
      );
      final doneNote = await finish(
        notes.resumeStream(respond: replies!.respond),
      );
      expectThat(
        doneNote.finishReason == AgentFinishReason.stop &&
            doneNote.sessionId == pendingNote.sessionId &&
            doneNote.text.contains('已保存采购运费'),
        'a device receipt must resume the original chat and inform the answer',
        doneNote.text,
      );
      print('CHAT_CAPABILITY_OK');
      return;
    }
    final explicitChat = alice.chat();
    final direct = await finish(
      explicitChat.sendStream(message: turn('explicit-task', explicit)),
    );
    final directInfo = details(direct);
    expectThat(
      directInfo['type'] == 'capability_refresh',
      'explicit install must persist immediately without an approval card',
      directInfo,
    );
    final directCap =
        'market-${SkillMarket.publicationId('publisher', 'explicit-cap')}';
    final originalRef = direct.interrupts.single.ref;
    expectThat(
      store.get('cap/alice/$directCap')?.revision == 1,
      'explicit install receipt must match the saved row',
    );
    final directDone = await finish(
      explicitChat.resumeStream(
        restart: [
          direct.interrupts.single.restart({'refresh': true}),
        ],
      ),
    );
    expectThat(
      directDone.text.contains('VERIFIED-PRIVATE-SKILL'),
      'original task must execute the actual installed skill',
      directDone.text,
    );
    expectThat(
      directDone.sessionId == direct.sessionId &&
          originalRef == 'explicit-install',
      'refresh must preserve the same turn context and original interrupt reference',
    );
    final directTask = store.get('task/alice/explicit-task')!.value;
    expectThat(
      directTask['status'] == 'completed',
      'explicit task must complete',
      directTask['status'],
    );
    expectThat(
      jsonDecode(directTask['selection_binding'].toString()) is List &&
          (jsonDecode(directTask['selection_binding'].toString()) as List)
              .isEmpty,
      'the new task binding must not modify original selection preferences',
      directTask['selection_binding'],
    );
    expectThat(
      store.get('cap/alice/$directCap')!.revision == 1,
      'refresh must not install a second time',
    );
    final originalPublic = store.get('cap/publisher/explicit-cap')!;
    store.put(
      'cap/publisher/explicit-cap',
      normalizeAuthoredSkill(store, 'publisher', {
        ...originalPublic.value,
        'current_version_id': 'v2',
        'versions': [
          {'id': 'v2', 'number': 2, 'content': '$skillText\nVersion two.'},
        ],
      }),
      originalPublic.revision,
    );
    SkillMarket(store).publish('publisher', 'explicit-cap', 2, 1);
    final updateChat = alice.chat();
    final updateApproval = await finish(
      updateChat.sendStream(message: turn('update-task', update)),
    );
    final updateInfo = details(updateApproval);
    expectThat(
      updateInfo['type'] == 'capability_approval' &&
          store.get('cap/alice/$directCap')!.value['current_version_id'] ==
              'v1',
      'version check and proposed update must leave the installation untouched',
      updateInfo,
    );
    final updated = await finish(
      updateChat.resumeStream(
        restart: [
          updateApproval.interrupts.single.restart({
            'approved': true,
            'approval_hash': updateInfo['approval_hash'],
          }),
        ],
      ),
    );
    final updatedRow = store.get('cap/alice/$directCap')!;
    expectThat(
      updated.text == '已更新至 v2。' &&
          updatedRow.value['current_version_id'] == 'v2' &&
          (updatedRow.value['versions'] as List).whereType<Map>().any(
            (version) => version['id'] == 'v1',
          ),
      'approved update must keep the installed ID and historical version',
      updated.text,
    );

    final recommendedChat = alice.chat();
    final proposal = await finish(
      recommendedChat.sendStream(
        message: turn('recommended-task', recommended),
      ),
    );
    final proposalInfo = details(proposal);
    expectThat(
      proposalInfo['type'] == 'capability_approval',
      'search recommendation must ask',
      proposalInfo,
    );
    expectThat(
      store.list('cap/alice/').length == 2,
      'before approval the only rows must be the seed and explicit installation',
    );
    final wrong = await finish(
      recommendedChat.resumeStream(
        restart: [
          proposal.interrupts.single.restart({
            'approved': true,
            'approval_hash': 'not-this-proposal',
          }),
        ],
      ),
    );
    expectThat(
      details(wrong)['type'] == 'capability_approval',
      'the wrong approval must not become permission',
    );
    expectThat(
      store.list('cap/alice/').length == 2,
      'mismatched receipt must not install',
    );
    final approved = await finish(
      recommendedChat.resumeStream(
        restart: [
          wrong.interrupts.single.restart({
            'approved': true,
            'approval_hash': proposalInfo['approval_hash'],
          }),
        ],
      ),
    );
    expectThat(
      details(approved)['type'] == 'capability_refresh',
      'approved install must save before refresh',
    );
    expectThat(
      approved.interrupts.single.ref == proposal.interrupts.single.ref,
      'approval/refresh must preserve original tool reference',
    );
    final resumed = await finish(
      recommendedChat.resumeStream(
        restart: [
          approved.interrupts.single.restart({'refresh': true}),
        ],
      ),
    );
    expectThat(
      resumed.text.contains('VERIFIED-PRIVATE-SKILL'),
      'approved recommendation must load its real skill in the same task',
      resumed.text,
    );
    expectThat(
      store.list('cap/alice/').length == 3,
      'approved installation must be unique',
    );

    final declineChat = alice.chat();
    final declineProposal = await finish(
      declineChat.sendStream(message: turn('decline-task', denied)),
    );
    final declineInfo = details(declineProposal);
    final declineDone = await finish(
      declineChat.resumeStream(
        restart: [
          declineProposal.interrupts.single.restart({
            'approved': false,
            'approval_hash': declineInfo['approval_hash'],
          }),
        ],
      ),
    );
    expectThat(
      declineDone.text == '用户拒绝，未安装。',
      'decline should be available to the resumed model',
      declineDone.text,
    );
    expectThat(
      store.list('cap/alice/').length == 3,
      'declining a candidate must not add an installation',
    );
    final declinedStep = (declineDone.state?['agent_process'] as List)
        .whereType<Map>()
        .where(
          (row) => row['tool_ref'] == declineProposal.interrupts.single.ref,
        )
        .last;
    expectThat(
      declinedStep['status'] == 'skipped',
      'a refusal is not a successful installation',
      declinedStep['status'],
    );

    final foreignTurn = await finish(
      bob.chat().sendStream(message: turn('foreign-task', foreign)),
    );
    expectThat(
      foreignTurn.text == '本人列表未找到。',
      'another account must not manage private rows',
      foreignTurn.text,
    );
    expectThat(
      store.get('cap/alice/private-cap')!.value['enabled'] == true,
      'foreign management attempt changed owner state',
    );
    final ownTurn = await finish(
      alice.chat().sendStream(message: turn('owner-manage-task', foreign)),
    );
    expectThat(
      ownTurn.text == '已停用。',
      'explicit owner management must succeed',
      ownTurn.text,
    );
    expectThat(
      store.get('cap/alice/private-cap')!.value['enabled'] == false,
      'owner account row must reflect actual disabled state',
    );
    final removed = await finish(
      alice.chat().sendStream(message: turn('owner-remove-task', uninstall)),
    );
    expectThat(
      removed.text == '已卸载。',
      'owner uninstall did not succeed',
      removed.text,
    );
    final removedRecord = store.get('cap/alice/private-cap')!.value;
    expectThat(
      removedRecord['deleted_at'] != null &&
          (removedRecord['versions'] as List).isNotEmpty,
      'uninstall must preserve the historical version',
    );

    final mcpChat = alice.chat();
    final proposedConnection = await finish(
      mcpChat.sendStream(message: turn('mcp-task', connect)),
    );
    final mcpApproval = details(proposedConnection);
    expectThat(
      mcpApproval['type'] == 'capability_approval' &&
          proposedConnection.interrupts.single.ref == 'mcp-picked' &&
          mcpCalls.isEmpty,
      'same-endpoint selection must stop at approval before any remote call',
      mcpApproval,
    );
    final interruptedTask = store.get('task/$owner/mcp-task')!.value;
    expectThat(
      interruptedTask['status'] == 'waiting_for_user' &&
          interruptedTask['interrupt_type'] == 'capability_approval',
      'the pending connection must be recoverable from the task list',
      interruptedTask['status'],
    );
    final reopenedChat = alice.chat(snapshotId: proposedConnection.snapshotId);
    final reopened = await finish(reopenedChat.sendStream());
    expectThat(
      details(reopened)['approval_hash'] == mcpApproval['approval_hash'] &&
          reopened.interrupts.single.ref ==
              proposedConnection.interrupts.single.ref,
      'reopening from the saved snapshot must replay the original approval',
      reopened.interrupts.single.ref,
    );
    final configure = await finish(
      reopenedChat.resumeStream(
        restart: [
          reopened.interrupts.single.restart({
            'approved': true,
            'approval_hash': mcpApproval['approval_hash'],
          }),
        ],
      ),
    );
    final hostSetup = details(configure);
    expectThat(
      hostSetup['type'] == 'capability_mcp_setup' &&
          (hostSetup['connection'] as Map?)?['id'] == selectedConnection &&
          mcpCalls.isEmpty,
      'host must request setup for the exact approved connection',
      hostSetup,
    );
    // Exercise the same host reconnect service against a local server that
    // needs no credentials. Discovery may list tools, but must not call them.
    final checkedConnection = await mcp.reconnect(owner, selectedConnection);
    expectThat(
      checkedConnection['status'] == 'ready' && mcpCalls.isEmpty,
      'host setup must verify the selected connection before resuming',
      checkedConnection,
    );
    final refresh = await finish(
      reopenedChat.resumeStream(
        restart: [
          configure.interrupts.single.restart({
            'refresh': true,
            'connection_id': selectedConnection,
          }),
        ],
      ),
    );
    expectThat(
      details(refresh)['type'] == 'capability_refresh',
      'newly ready connection should request runtime refresh',
    );
    final connectionDone = await finish(
      reopenedChat.resumeStream(
        restart: [
          refresh.interrupts.single.restart({'refresh': true}),
        ],
      ),
    );
    expectThat(
      connectionDone.text.contains(mcpReadMarker) &&
          connectionDone.sessionId == proposedConnection.sessionId,
      'new MCP tool must read data and complete the original session',
      connectionDone.text,
    );
    expectThat(
      mcpCalls.join(',') == 'fetch_card' &&
          mcp.opened.isNotEmpty &&
          mcp.opened.every((id) => id == selectedConnection),
      'only the approved connection at the duplicate endpoint may be called',
      {'opened': mcp.opened, 'called': mcpCalls},
    );

    final version = store
        .get('cap/alice/$directCap')!
        .value['current_version_id'];
    const connector = {'type': 'mcp', 'id': selectedConnection};
    final selection = {
      ...connector,
      'selected_capabilities': [
        {'type': 'builtin_skill', 'id': 'conversation-notes'},
        {'type': 'skill', 'id': directCap, 'version_id': version},
        {'type': 'builtin_skill', 'id': 'web-screenshot'},
      ],
      'selected_mcp_connections': [connector],
    };
    final combined = alice.chat();
    final lookup = await finish(
      combined.sendStream(
        message: turn(
          'combined-selections',
          combinedChat,
          deviceNoteTools: true,
          selection: selection,
        ),
      ),
    );
    expectThat(
      lookup.interrupts.singleOrNull?.name == 'manage_notes',
      'combined selection did not reach the notes tool',
      lookup.finishReason,
    );
    final lookedUp = await finish(
      combined.resumeStream(
        respond: [
          lookup.interrupts.single.respond({'ok': true, 'results': []}),
        ],
      ),
    );
    expectThat(
      lookedUp.text.contains('没有找到') &&
          lookedUp.sessionId == lookup.sessionId &&
          mcpCalls.length == 1 &&
          imageCalls == 0,
      'selection alone should not call a connector or image provider',
      lookedUp.text,
    );

    final illustration = alice.chat();
    final search = await finish(
      illustration.sendStream(
        message: turn(
          'combined-image',
          combinedImageChat,
          deviceNoteTools: true,
          selection: selection,
        ),
      ),
    );
    expectThat(
      search.interrupts.singleOrNull?.name == 'manage_notes' && imageCalls == 0,
      'the reference should be read before drawing',
      search.finishReason,
    );
    final illustrated = await finish(
      illustration.resumeStream(
        respond: [
          search.interrupts.single.respond({
            'ok': true,
            'results': [
              {'title': '光合作用', 'text': '叶绿体利用光能'},
            ],
          }),
        ],
      ),
    );
    final artifacts = store
        .get('task/alice/combined-image')!
        .value['artifacts'];
    expectThat(
      illustrated.text.contains('光能') &&
          imageCalls == 1 &&
          mcpCalls.length == 1 &&
          artifacts is List &&
          artifacts.single['media_type'] == 'image/png',
      'a text request should deliver one image alongside other selections',
      illustrated.finishReason,
    );

    final created = await finish(
      creatorAgent.chat().sendStream(
        message: turn('creator-task', create, creator: true),
      ),
    );
    expectThat(
      created.text == '已加入我的技能。',
      'creator must finish after validated save',
      created.text,
    );
    final durableReceipt = AgentSkillAuthoring(
      store,
    ).receiptForTask(owner, 'creator-task');
    expectThat(
      durableReceipt?['status'] == 'enabled' &&
          durableReceipt?['task_id'] == 'creator-task' &&
          durableReceipt?['display_name'] == makerTitle,
      'creating the skill must persist a task-bound enabled receipt',
      durableReceipt,
    );
    final receipt = created.artifacts
        .where((artifact) => artifact.metadata?['task_id'] == 'creator-task')
        .map((artifact) => artifact.metadata?['created_skill'])
        .whereType<Map>()
        .singleOrNull;
    expectThat(
      receipt != null && jsonEncode(receipt) == jsonEncode(durableReceipt),
      'the terminal Genkit response must carry the durable creation receipt',
      {
        'finish_reason': created.finishReason.toString(),
        'snapshot_id': created.snapshotId,
        'custom_state_keys': created.state?.keys.toList(),
        'artifacts': [
          for (final artifact in created.artifacts)
            {
              'name': artifact.name,
              'metadata_keys': artifact.metadata?.keys.toList(),
              'task_id': artifact.metadata?['task_id'],
            },
        ],
        'terminal_receipt': receipt,
        'durable_receipt': durableReceipt,
      },
    );
    final streamedReceipt = created.state?['created_skill'];
    expectThat(
      streamedReceipt == null ||
          jsonEncode(streamedReceipt) == jsonEncode(receipt),
      'when delivered, streamed and terminal creation receipts must agree',
      streamedReceipt,
    );
    final createdId = receipt!['id'];
    final newSkill = SelectedSkills(store, owner, [
      {'id': createdId, 'version_id': receipt['version_id']},
    ]);
    expectThat(
      utf8.decode(
            newSkill.files(newSkill.entries.values.single)['SKILL.md']!,
          ) ==
          skillText,
      'private install must contain the real authored bytes',
    );
    print('CHAT_CAPABILITY_OK');
  } finally {
    await creatorAgent.close();
    coalescingClient.close();
    for (final agent in agents.values) {
      await agent.close();
    }
    await server.close(force: true);
    await mcpRpc.close(force: true);
    await mcpWorker.cancel();
    await api.close();
    store.close();
    await dir.delete(recursive: true);
  }
}
