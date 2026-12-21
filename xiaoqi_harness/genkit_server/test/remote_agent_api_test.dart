import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:genkit/experimental.dart'
    show AgentFinishReason, AgentStreamChunk, Artifact;
import 'package:genkit/experimental_client.dart' show AgentApi, remoteAgent;
import 'package:genkit/genkit.dart'
    show
        CancellationToken,
        Message,
        ModelResponseChunk,
        PartExtension,
        ReasoningPart,
        Role,
        TextPart,
        ToolRequest,
        ToolRequestPart,
        ToolResponsePart;
import 'package:pi_resources/app_actions.dart';
import 'package:pi_resources/note_templates.dart';
import 'package:xiaoqi_genkit_server/src/note_visual_review.dart';
import 'package:shelf/shelf_io.dart' as shelf_io;
import 'package:test/test.dart';
import 'package:xiaoqi_genkit_server/src/agent_evaluation.dart';
import 'package:xiaoqi_genkit_server/src/agent_context_budget.dart';
import 'package:xiaoqi_genkit_server/src/agent_turn_observation.dart';
import 'package:xiaoqi_genkit_server/src/agent_runtime.dart';
import 'package:xiaoqi_genkit_server/src/api.dart';
import 'package:xiaoqi_genkit_server/src/official_tools.dart';
import 'package:xiaoqi_genkit_server/src/release.dart';
import 'package:xiaoqi_genkit_server/src/store.dart';
import 'package:xiaoqi_genkit_server/src/tool_execution.dart';
import 'package:xiaoqi_genkit_server/src/turn_contract.dart';

class _StreamingRuntime
    implements
        NotePageInspector,
        XiaoqiAgentRuntime,
        XiaoqiStreamingAgentRuntime,
        XiaoqiTaskNetworkController {
  _StreamingRuntime();
  int proofCalls=0;
  @override
  Future<Map<String,Object?>> inspectNotePage({
    required String tenantId,required String taskId,required String png,
    required CancellationToken cancellation,NoteTemplate? template,
    String? circle,String? part,bool partial=false,
  })async{
    proofCalls++;
    expect(template,NoteTemplate.diagram);
    expect(circle,'花药');
    return {'status':'checked','partial':partial};
  }

  bool interruptFirstTurn = false;
  Message? pendingFirstMessage;
  Message? pendingSecondMessage;
  var turnCount = 0;
  List<ToolRequestPart>? lastRestart;
  List<ToolResponsePart>? lastRespond;
  Map<String, dynamic>? lastRequest;
  List<Message>? lastMessages;
  List<String> lastDeviceMemory = [];
  Completer<void>? pauseBeforeReturn;
  void Function(String tenantId, String taskId)? beforeReturn;
  Completer<void>? turnStarted;
  final disabledNetworkTasks = <String>[];
  final disabledNetworkRevisions = <int>[];
  Completer<void>? networkDisableStarted;
  Completer<void>? finishNetworkDisable;
  final preparationEvents = <Map<String, Object?>>[];
  bool failAfterPreparation = false;
  Object? modelFailure;
  bool waitForCancellation = false;
  bool waitForUser = false;
  bool missingEvidence = false;
  CloudStore? effectStore;
  int imageSubmissions = 0;

  @override
  Future<void> disableTaskNetwork({
    required String tenantId,
    required String taskId,
    required int networkRevision,
  }) async {
    expect(tenantId, 'personal');
    disabledNetworkTasks.add(taskId);
    disabledNetworkRevisions.add(networkRevision);
    networkDisableStarted?.complete();
    await finishNetworkDisable?.future;
  }

  @override
  Future<String> run({
    required String tenantId,
    required String taskId,
    required Map<String, dynamic> request,
    required void Function(String text) onDelta,
    required CancellationToken cancellation,
    void Function()? onImageGenerationStarted,
  }) => throw UnsupportedError('The Genkit route should call runAgentTurn.');

  @override
  Future<XiaoqiAgentTurnResult> runAgentTurn({
    required String tenantId,
    required String taskId,
    required Map<String, dynamic> request,
    required List<Message> messages,
    List<Map<String, Object?>> priorMaterialEvidence = const [],
    List<String> deviceMemory = const [],
    List<ToolResponsePart>? respond,
    List<ToolRequestPart>? restart,
    bool continueAbortedTurn = false,
    required void Function(AgentStreamChunk chunk) onChunk,
    required void Function(Map<String, Object?> event) onProcessEvent,
    required CancellationToken cancellation,
    void Function()? onImageGenerationStarted,
  }) async {
    cancellation.throwIfCancelled();
    turnCount++;
    lastRestart = restart;
    lastRespond = respond;
    lastRequest = Map<String, dynamic>.from(request);
    lastMessages = List<Message>.of(messages);
    lastDeviceMemory = deviceMemory;
    if (effectStore != null) {
      final execution = ToolExecution(
        effectStore!,
        tenantId,
        taskId,
        TurnContract(mode: 'workflow', imageLimit: 0),
        requestIdentity: 'pause-question',
      )..bind();
      await execution.authorizedExternal(
        slot: '1',
        arguments: {'prompt': 'same illustration'},
        invoke: (_) async {
          imageSubmissions++;
          return {'artifact_id': 'original-image'};
        },
      );
    }

    if (pendingFirstMessage != null && turnCount == 1) {
      return XiaoqiAgentTurnResult(
        text: '',
        messages: [...messages, pendingFirstMessage!],
        finishReason: AgentFinishReason.interrupted,
      );
    }
    if (pendingSecondMessage != null && turnCount == 2) {
      return XiaoqiAgentTurnResult(
        text: '',
        messages: [...messages, pendingSecondMessage!],
        finishReason: AgentFinishReason.interrupted,
      );
    }
    if (interruptFirstTurn && restart == null) {
      final permissionRequest = ToolRequestPart(
        toolRequest: ToolRequest(
          ref: 'network-permission',
          name: 'request_network_permission',
          input: {
            'type': 'network_permission',
            'domains': ['example.com'],
            'purpose': 'Read public documentation',
          },
        ),
        metadata: {'interrupt': true},
      );
      onProcessEvent({'type': 'public_commentary', 'text': '我会先查阅文档。'});
      onProcessEvent({
        'type': 'permission_required',
        'tool': 'request_network_permission',
      });
      onChunk(
        AgentStreamChunk(
          modelChunk: ModelResponseChunk(
            role: Role.model,
            content: [permissionRequest],
          ),
        ),
      );
      return XiaoqiAgentTurnResult(
        text: '',
        messages: [
          ...messages,
          Message(role: Role.model, content: [permissionRequest]),
        ],
        finishReason: AgentFinishReason.interrupted,
      );
    }

    for (final event in preparationEvents) {
      onProcessEvent(event);
    }
    if (modelFailure case final error?) throw error;
    if (failAfterPreparation) throw StateError('private-runtime-failure');
    onProcessEvent({'type': 'tool_started', 'tool': 'execute_python'});
    onChunk(
      AgentStreamChunk(
        modelChunk: ModelResponseChunk(
          role: Role.model,
          content: [ReasoningPart(reasoning: '先核对计算结果。')],
        ),
      ),
    );
    onProcessEvent({'type': 'tool_succeeded', 'tool': 'execute_python'});
    onProcessEvent({'type': 'answer_started'});
    if (waitForUser) {
      const question = '请确认是否继续处理这份材料。';
      onChunk(
        AgentStreamChunk(
          modelChunk: ModelResponseChunk(
            role: Role.model,
            content: [TextPart(text: question)],
          ),
        ),
      );
      turnStarted?.complete();
      return XiaoqiAgentTurnResult(
        text: question,
        messages: [
          ...messages,
          Message(
            role: Role.model,
            content: [TextPart(text: question)],
          ),
        ],
        waitingForUser: true,
        pendingQuestion: question,
      );
    }
    onChunk(
      AgentStreamChunk(
        modelChunk: ModelResponseChunk(
          role: Role.model,
          content: [TextPart(text: '你好')],
        ),
      ),
    );
    turnStarted?.complete();
    if (waitForCancellation) {
      await cancellation.whenCancelled;
      cancellation.throwIfCancelled();
    }
    await pauseBeforeReturn?.future;
    beforeReturn?.call(tenantId, taskId);
    return XiaoqiAgentTurnResult(
      extensionEvidenceMissing: missingEvidence,
      text: '你好',
      messages: [
        ...messages,
        Message(
          role: Role.model,
          content: [
            ReasoningPart(reasoning: '先核对计算结果。'),
            TextPart(text: '你好'),
          ],
        ),
      ],
    );
  }
}

void main() {
  late Directory directory;
  late CloudStore store;
  late HttpServer server;
  late XiaoqiApi api;
  late _StreamingRuntime runtime;
  late AgentApi<Map<String, dynamic>> ownerAgent;
  late AgentApi<Map<String, dynamic>> otherTenantAgent;
  const ownerToken = 'streaming-owner-token';
  const otherTenantToken = 'streaming-other-tenant-token';

  void addDevice(
    String token,
    String tenantId,
    String deviceId, {
    String? account,
  }) {
    store.put('device/${sha256.convert(utf8.encode(token))}', {
      'tenant_id': tenantId,
      'device_id': deviceId,
      'auth_method': 'email',
      'account_email': '${account ?? deviceId}@example.com',
      'revoked_at': null,
    }, null);
  }

  setUp(() async {
    directory = Directory.systemTemp.createTempSync('xiaoqi-remote-agent-');
    store = CloudStore(root: directory.path);
    runtime = _StreamingRuntime();
    addDevice(ownerToken, 'personal', 'owner-device');
    addDevice(otherTenantToken, 'other-tenant', 'other-device');
    api = XiaoqiApi(store, runtime);
    server = await shelf_io.serve(api.handler, InternetAddress.loopbackIPv4, 0);
    ownerAgent = remoteAgent<Map<String, dynamic>>(
      url: 'http://127.0.0.1:${server.port}/v1/agent/chat',
      headers: () async => {
        'authorization': 'Bearer $ownerToken',
        'x-xiaoqi-contract': apiContractVersion,
      },
    );
    otherTenantAgent = remoteAgent<Map<String, dynamic>>(
      url: 'http://127.0.0.1:${server.port}/v1/agent/chat',
      headers: () async => {
        'authorization': 'Bearer $otherTenantToken',
        'x-xiaoqi-contract': apiContractVersion,
      },
    );
  });

  tearDown(() async {
    await ownerAgent.close();
    await otherTenantAgent.close();
    await server.close(force: true);
    await api.close();
    store.close();
    directory.deleteSync(recursive: true);
  });

  test('paused search cannot start a Genkit turn or create a task', () async {
    await expectLater(
      ownerAgent.chat().send(
        message: Message(
          role: Role.user,
          content: [TextPart(text: '找书')],
          metadata: {
            'xiaoqi_agent_turn': {
              'task_id': 'paused-search',
              'book_search_id': 'legacy-search',
              'model': 'test-model',
            },
          },
        ),
      ),
      throwsA(predicate((e) => e.toString().contains('网上找书已停用'))),
    );
    expect(runtime.lastRequest, isNull);
    expect(store.get('task/personal/paused-search'), isNull);
  });

  test(
    'built-in skill switches are validated and isolated by account',
    () async {
      const sameAccountToken = 'streaming-owner-second-device';
      const otherAccountToken = 'streaming-other-account-token';
      addDevice(sameAccountToken, 'personal', 'owner-device');
      addDevice(otherAccountToken, 'personal', 'another-user');
      final http = HttpClient();
      addTearDown(() => http.close(force: true));
      final uri = Uri.parse(
        'http://127.0.0.1:${server.port}/v1/builtin-skill-settings',
      );
      Future<(int, Map)> call(String token, [Map? body]) async {
        final request = await http.openUrl(body == null ? 'GET' : 'PUT', uri);
        request.headers
          ..set('authorization', 'Bearer $token')
          ..set('x-xiaoqi-contract', apiContractVersion)
          ..contentType = ContentType.json;
        if (body != null) request.write(jsonEncode(body));
        final response = await request.close();
        return (
          response.statusCode,
          jsonDecode(await utf8.decoder.bind(response).join()) as Map,
        );
      }

      final settings = (await call(ownerToken)).$2['settings'] as Map;
      expect(settings['find-skills'], isTrue);
      expect(settings['note-visualize'], isTrue);
      expect(settings['conversation-notes'], isTrue);
      expect(settings.containsKey('organize-reading-notes'), isFalse);
      expect(
        (await call(ownerToken, {'id': 'find-skills', 'enabled': false})).$1,
        200,
      );
      expect(
        (await call(sameAccountToken)).$2['settings']['find-skills'],
        isFalse,
      );
      expect(
        (await call(otherAccountToken)).$2['settings']['find-skills'],
        isTrue,
      );
      expect(
        (await call(otherTenantToken)).$2['settings']['find-skills'],
        isTrue,
      );
      expect(
        (await call(ownerToken, {
          'id': 'organize-reading-notes',
          'enabled': true,
        })).$1,
        400,
      );
      expect(
        (await call(ownerToken, {'id': 'find-skills', 'enabled': 'false'})).$1,
        400,
      );
      expect(
        (await call(ownerToken, {
          'id': 'find-skills',
          'enabled': true,
        })).$2['settings']['find-skills'],
        isTrue,
      );
    },
  );

  test(
    'only current file versions reach chat, snapshot and task summary',
    () async {
      const taskId = 'versioned-downloads';
      late String oldArtifactKey;
      runtime.beforeReturn = (tenant, task) {
        expect(task, taskId);
        final key = 'task/$tenant/$task';
        final record = store.get(key)!;
        final artifacts = <Map<String, dynamic>>[];
        void add(String id, {String? path, int? issuedAt, String? scope}) {
          final objectKey = 'tenants/$tenant/tasks/$task/artifacts/$id';
          final bytes = utf8.encode(id);
          store.putTaskBlob(objectKey, bytes);
          if (id == 'draft') oldArtifactKey = objectKey;
          artifacts.add({
            'id': id,
            'name': '研究笔记.docx',
            'media_type':
                'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
            'size': bytes.length,
            'sha256': sha256.convert(bytes).toString(),
            'object_key': objectKey,
            if (path != null) 'sandbox_output_path': path,
            if (issuedAt != null) 'sandbox_output_issued_at': issuedAt,
            if (scope != null) 'sandbox_output_scope': scope,
          });
        }

        add('draft', path: '研究笔记.docx', issuedAt: 20);
        add('final', path: '研究笔记.docx', issuedAt: 30);
        add('late-draft', path: '研究笔记.docx', issuedAt: 10);
        add('appendix', path: '附录/研究笔记.docx', issuedAt: 31);
        add('connector', path: '研究笔记.docx', scope: 'mcp:separate-lease');
        add('untracked-path');
        store.put(key, {
          ...record.value,
          'artifacts': artifacts,
        }, record.revision);
      };

      final turn = ownerAgent.chat().sendStream(
        message: Message(
          role: Role.user,
          content: [TextPart(text: '整理一份 Word 笔记')],
          metadata: {
            'xiaoqi_agent_turn': {'task_id': taskId, 'model': 'test-model'},
          },
        ),
      );
      final streamed = <Artifact>[];
      await for (final chunk in turn.stream) {
        if (chunk.artifact case final artifact?
            when artifact.metadata?['artifacts'] is List) {
          streamed.add(artifact);
        }
      }
      final response = await turn.response;
      final expected = ['final', 'appendix', 'connector', 'untracked-path'];
      void check(Object? raw) {
        final files = (raw as List).cast<Map>();
        expect(files.map((file) => file['id']), expected);
        for (final file in files) {
          expect(file.keys, isNot(contains('object_key')));
          expect(file.keys, isNot(contains('sandbox_output_path')));
          expect(file['task_id'], taskId);
        }
      }

      check(streamed.last.metadata!['artifacts']);
      check(response.artifacts.single.metadata!['artifacts']);
      final snapshot = await ownerAgent.getSnapshot(
        snapshotId: response.snapshotId!,
      );
      check(snapshot!.artifacts.single.metadata!['artifacts']);

      final http = HttpClient();
      addTearDown(() => http.close(force: true));
      Future<HttpClientResponse> get(String path, String token) async {
        final request = await http.getUrl(
          Uri.parse(
            'http://127.0.0.1:${server.port}/v1/agent/tasks/$taskId$path',
          ),
        );
        request.headers.set('authorization', 'Bearer $token');
        request.headers.set('x-xiaoqi-contract', apiContractVersion);
        return request.close();
      }

      final task = await get('', ownerToken);
      expect(task.statusCode, 200);
      check(
        (jsonDecode(await task.transform(utf8.decoder).join())
            as Map)['artifacts'],
      );
      final old = await get('/artifacts/draft', ownerToken);
      expect(old.statusCode, 200);
      expect(
        await old.expand((bytes) => bytes).toList(),
        store.getObject(oldArtifactKey),
      );
      final denied = await get('/artifacts/draft', otherTenantToken);
      expect(denied.statusCode, 404);
      await denied.drain<void>();
    },
  );

  test(
    'book revocation invalidates outstanding uploads before the first POST',
    () async {
      const header = 'x-xiaoqi-reading-authorization';
      final book = 'a' * 64;
      final bytes = utf8.encode('%PDF-1.4\n%%EOF\n');
      final version = sha256.convert(bytes).toString();
      final uri = Uri.parse(
        'http://127.0.0.1:${server.port}/v1/reading-books/$book/$version',
      );
      final http = HttpClient();
      addTearDown(() => http.close(force: true));
      Future<HttpClientResponse> send(
        String method, {
        String token = ownerToken,
        String? authorization,
        String binding = 'reading-review-device',
        String path = '',
        List<int>? original,
        Map<String, Object>? body,
      }) async {
        final request = await http.openUrl(method, Uri.parse('$uri$path'));
        request.headers
          ..set('authorization', 'Bearer $token')
          ..set('x-xiaoqi-contract', apiContractVersion)
          ..set('x-xiaoqi-reading-binding', binding);
        if (authorization != null) request.headers.set(header, authorization);
        if (original != null) {
          request.headers
            ..contentType = ContentType('application', 'pdf')
            ..set('x-xiaoqi-filename', 'fixture.pdf')
            ..set('x-xiaoqi-attachment-profile', 'reading-book-markitdown-v1');
          request.add(original);
        }
        if (body != null) {
          request.headers.contentType = ContentType.json;
          request.write(jsonEncode(body));
        }
        final response = await request.close();
        await response.drain<void>();
        return response;
      }

      final first = await send('GET');
      expect(first.statusCode, 404);
      final before = first.headers.value(header);
      expect(before, isNotNull);
      expect((await send('DELETE')).statusCode, 200);
      final second = await send('GET');
      expect(second.statusCode, 404);
      final after = second.headers.value(header);
      expect(after, isNotNull);
      expect(after, isNot(before));
      expect((await send('POST', authorization: before)).statusCode, 409);
      expect((await send('POST')).statusCode, 409);
      expect((await send('POST', authorization: after)).statusCode, 400);
      expect(
        (await send('PUT', authorization: before, path: '/binding')).statusCode,
        409,
      );
      expect(
        (await send('PUT', authorization: after, path: '/binding')).statusCode,
        404,
      );
      expect(
        (await send('GET', binding: 'other-device')).headers.value(header),
        before,
      );
      expect(
        (await send('GET', token: otherTenantToken)).headers.value(header),
        before,
      );

      expect(
        (await send('POST', authorization: after, original: bytes)).statusCode,
        202,
      );
      final firstBinding = await send('GET');
      expect(firstBinding.statusCode, 200);
      expect(
        firstBinding.headers.value('x-xiaoqi-reading-binding-active'),
        'true',
      );
      final secondBinding = await send('GET', binding: 'other-device');
      expect(secondBinding.statusCode, 200);
      expect(
        secondBinding.headers.value('x-xiaoqi-reading-binding-active'),
        'false',
      );
      const target = {'instance': 'reader', 'sequence': 1, 'page': 3};
      expect(
        (await send(
          'PUT',
          binding: 'other-device',
          path: '/target',
          body: target,
        )).statusCode,
        403,
      );
      expect(
        (await send(
          'PUT',
          authorization: before,
          binding: 'other-device',
          path: '/binding',
        )).statusCode,
        200,
      );
      expect(
        (await send(
          'PUT',
          binding: 'other-device',
          path: '/target',
          body: target,
        )).statusCode,
        200,
      );
      expect((await send('DELETE')).statusCode, 200);
      expect(
        (await send('POST', authorization: after, original: bytes)).statusCode,
        409,
      );
      expect(
        (await send('PUT', path: '/target', body: target)).statusCode,
        403,
      );
      expect((await send('GET', binding: 'other-device')).statusCode, 200);
      expect((await send('DELETE', binding: 'other-device')).statusCode, 200);
      expect((await send('GET')).statusCode, 404);
      expect(
        (await send(
          'PUT',
          authorization: before,
          binding: 'other-device',
          path: '/binding',
        )).statusCode,
        409,
      );
    },
  );

  test('reading discussion has a private book-scoped agent route', () async {
    const otherToken = 'reading-same-tenant-other-account';
    addDevice(otherToken, 'personal', 'different-reader');
    AgentApi<Map<String, dynamic>> discussion(String token) =>
        remoteAgent<Map<String, dynamic>>(
          url: 'http://127.0.0.1:${server.port}/v1/agent/reading-discussion',
          headers: () async => {
            'authorization': 'Bearer $token',
            'x-xiaoqi-contract': apiContractVersion,
          },
        );
    final reader = discussion(ownerToken);
    final otherReader = discussion(otherToken);
    addTearDown(reader.close);
    addTearDown(otherReader.close);
    final book = List.filled(64, 'a').join();
    final wrongBook = List.filled(64, 'b').join();
    Message request(String task, String bookKey) => Message(
      role: Role.user,
      content: [TextPart(text: '这一段怎么理解？')],
      metadata: {
        'xiaoqi_agent_turn': {
          'task_id': task,
          'workflow_id': 'private-reading-discussion',
          'user_message_id': '$task-message',
          'current_turn_text': '这一段怎么理解？',
          'reading_companion_book': bookKey,
          'materials': [
            {'id': 'user-notes', 'kind': 'document', 'text': '我的本地读书笔记。'},
          ],
        },
      },
    );

    final policy = OfficialTools(store);
    policy.setEnabled('reading-companion', false, 0);
    await expectLater(
      reader.chat().send(message: request('read-paused', book)),
      throwsA(predicate((e) => e.toString().contains('超级阅读插件已停用'))),
    );
    expect(runtime.lastRequest, isNull);
    expect(store.get('task/personal/read-paused'), isNull);
    policy.setEnabled(
      'reading-companion',
      true,
      policy.read()['official_revision'] as int,
    );
    final started = reader.chat().sendStream(
      message: request('read-first', book),
    );
    await started.stream.drain<void>();
    final readingResponse = await started.response;
    expect(readingResponse.text, '你好');
    expect(runtime.lastRequest?['_reading_discussion'], isTrue);
    expect(
      (runtime.lastRequest?['materials'] as List).single['id'],
      'user-notes',
    );
    final checkpoint =
        store.get('task/personal/read-first')?.value['agent_snapshot_id']
            as String;
    for (final (agent, task, scope) in [
      (ownerAgent, 'read-on-main', book),
      (otherReader, 'read-other-account', book),
      (reader, 'read-other-book', wrongBook),
    ]) {
      final rejected = agent
          .chat(snapshotId: checkpoint)
          .sendStream(message: request(task, scope));
      final drained = rejected.stream.drain<void>().catchError((Object _) {});
      await expectLater(rejected.response, throwsA(isA<Object>()));
      await drained;
    }
    expect(runtime.turnCount, 1);
    final ordinary = await ownerAgent.chat().send(
      message: request('read-ordinary-control', book),
    );
    expect(ordinary.sessionId, isNotNull);
    expect(readingResponse.sessionId, isNotNull);
    for (final (agent, session, task) in [
      (reader, ordinary.sessionId!, 'ordinary-session-on-reading'),
      (ownerAgent, readingResponse.sessionId!, 'reading-session-on-ordinary'),
    ]) {
      final rejected = agent
          .chat(sessionId: session)
          .sendStream(message: request(task, book));
      final drained = rejected.stream.drain<void>().catchError((Object _) {});
      await expectLater(rejected.response, throwsA(isA<Object>()));
      await drained;
    }
    expect(runtime.turnCount, 2);
    expect(
      (await ownerAgent
              .chat(sessionId: ordinary.sessionId)
              .send(message: request('ordinary-session-still-visible', book)))
          .text,
      '你好',
    );

    const workflow = 'private-reading-discussion';
    final http = HttpClient();
    addTearDown(() => http.close(force: true));
    Future<int> select({
      String token = ownerToken,
      String? scope,
      String discussion = workflow,
      String? snapshot,
    }) async {
      final request = await http.putUrl(
        Uri.parse(
          'http://127.0.0.1:${server.port}/v1/reading-discussions/'
          '${scope ?? book}/$discussion/selection',
        ),
      );
      request.headers
        ..set('authorization', 'Bearer $token')
        ..set('x-xiaoqi-contract', apiContractVersion)
        ..contentType = ContentType.json;
      request.write(jsonEncode({'snapshot_id': snapshot}));
      final response = await request.close();
      await response.drain<void>();
      return response.statusCode;
    }

    expect(store.list('reading_discussion_summary/'), isEmpty);
    expect(await select(token: otherToken, snapshot: checkpoint), 404);
    expect(await select(scope: wrongBook, snapshot: checkpoint), 404);
    expect(
      await select(discussion: 'other-workflow', snapshot: checkpoint),
      404,
    );
    expect(await select(snapshot: checkpoint), 200);
    String? selectedSnapshot() =>
        store.list('reading_discussion_summary/').single.$2.value['snapshot_id']
            as String?;
    expect(selectedSnapshot(), checkpoint);

    final completed = reader
        .chat(snapshotId: checkpoint)
        .sendStream(message: request('read-next', book));
    await completed.stream.drain<void>();
    final next = (await completed.response).snapshotId;
    expect(next, isNotNull);
    expect(selectedSnapshot(), checkpoint);
    expect(await select(snapshot: next), 200);
    expect(selectedSnapshot(), next);
    expect(await select(snapshot: checkpoint), 200);
    expect(selectedSnapshot(), checkpoint);
    expect(await select(), 200);
    expect(selectedSnapshot(), isNull);
  });

  test(
    'task companion accepts only that account’s marked book references',
    () async {
      final reader = remoteAgent<Map<String, dynamic>>(
        url: 'http://127.0.0.1:${server.port}/v1/agent/reading-discussion',
        headers: () async => {
          'authorization': 'Bearer $ownerToken',
          'x-xiaoqi-contract': apiContractVersion,
        },
      );
      addTearDown(reader.close);
      final activeBook = 'a' * 64;
      Future<(String, String)> register(
        String email,
        String bookKey,
        String label,
      ) async {
        final account = sha256.convert(utf8.encode(email)).toString();
        final bytes = utf8.encode('%PDF-1.4\n% $label\n%%EOF\n');
        final original = await File(
          '${directory.path}/$label.pdf',
        ).writeAsBytes(bytes);
        final version = sha256.convert(bytes).toString();
        final source = await store.progressiveBooks.ingest(
          tenant: readingBookOwner('personal', account),
          bookKey: bookKey,
          version: version,
          format: 'pdf',
          original: original,
        );
        return (source['id'] as String, version);
      }

      const owner = 'owner-device@example.com';
      final (active, version) = await register(owner, activeBook, 'active');
      final (wrongVersion, _) = await register(
        owner,
        activeBook,
        'version-two',
      );
      final (reference, _) = await register(owner, 'b' * 64, 'reference');
      final (foreign, _) = await register(
        'another@example.com',
        'c' * 64,
        'foreign',
      );
      Map<String, dynamic> source(
        String id,
        String alias, {
        bool marked = false,
      }) => {
        'id': alias,
        'reading_book_id': id,
        'kind': 'document',
        if (marked) 'knowledge_reference': true,
      };

      final materials = [
        source(active, 'active-book'),
        source(wrongVersion, 'other-edition'),
        source(reference, 'unmarked-reference'),
        source(reference, 'learning-7-reading-book-$reference', marked: true),
        source(reference, 'learning-8-reading-book-$active', marked: true),
        source(foreign, 'learning-9-reading-book-$foreign', marked: true),
      ];
      Future<({String snapshot, List<String> ids})> send(
        String task, {
        Object? learningTask,
        String? workflow,
        String? parent,
        List<Map<String, dynamic>>? turnMaterials,
      }) async {
        final response = await reader
            .chat(snapshotId: parent)
            .send(
              message: Message(
                role: Role.user,
                content: [TextPart(text: '请按资料回答。')],
                metadata: {
                  'xiaoqi_agent_turn': {
                    'task_id': task,
                    'workflow_id': workflow ?? task,
                    'user_message_id': '$task-message',
                    'reading_companion_book': activeBook,
                    'reading_companion_version': version,
                    if (learningTask != null) 'learning_task_id': learningTask,
                    'materials': turnMaterials ?? materials,
                  },
                },
              ),
            );
        expect(response.text, '你好');
        return (
          snapshot: response.snapshotId!,
          ids: (runtime.lastRequest!['materials'] as List)
              .map((item) => item['id'] as String)
              .toList(),
        );
      }

      final direct = await send('direct-book');
      expect(direct.ids, ['active-book']);
      expect((await send('invalid-task-hint', learningTask: '3')).ids, [
        'active-book',
      ]);
      final selected = await send(
        'selected-reference',
        workflow: 'direct-book',
        parent: direct.snapshot,
        turnMaterials: [
          materials.first,
          for (final m in materials.skip(2)) {...m, 'selected_reference': true},
        ],
      );
      expect(selected.ids, [
        'active-book',
        'learning-7-reading-book-$reference',
      ]);
      final inTask = await send(
        'task-book',
        workflow: 'direct-book',
        parent: direct.snapshot,
        learningTask: 3,
      );
      expect(inTask.ids, ['active-book', 'learning-7-reading-book-$reference']);
      final followUp = await send(
        'task-follow-up',
        workflow: 'direct-book',
        parent: inTask.snapshot,
        turnMaterials: [materials.first],
      );
      expect(followUp.ids, ['active-book']);
      final cleanBranch = await send(
        'clean-branch',
        workflow: 'direct-book',
        parent: direct.snapshot,
        turnMaterials: [materials.first],
      );
      expect(cleanBranch.ids, ['active-book']);

      final http = HttpClient();
      addTearDown(() => http.close(force: true));
      Future<List<String>> select(String snapshot) async {
        final request = await http.putUrl(
          Uri.parse(
            'http://127.0.0.1:${server.port}/v1/reading-discussions/$activeBook/direct-book/selection',
          ),
        );
        request.headers
          ..set('authorization', 'Bearer $ownerToken')
          ..set('x-xiaoqi-contract', apiContractVersion)
          ..contentType = ContentType.json;
        request.write(jsonEncode({'snapshot_id': snapshot}));
        final response = await request.close();
        await response.drain<void>();
        expect(response.statusCode, 200);
        final summary = store
            .list('reading_discussion_summary/')
            .single
            .$2
            .value;
        return (summary['turns'] as List)
            .map((turn) => (turn as Map)['snapshot_id'] as String)
            .toList();
      }

      expect(await select(direct.snapshot), [direct.snapshot]);
      expect(await select(selected.snapshot), [direct.snapshot]);
      expect(await select(inTask.snapshot), [direct.snapshot]);
      expect(await select(followUp.snapshot), [direct.snapshot]);
      expect(await select(cleanBranch.snapshot), [
        cleanBranch.snapshot,
        direct.snapshot,
      ]);
    },
  );

  test('reading source presentation only reaches the owning account', () async {
    const otherToken = 'reading-evidence-other-account';
    addDevice(otherToken, 'personal', 'different-reader');
    final account = sha256.convert(utf8.encode('owner-device@example.com'));
    final reference = {
      'source_version': 'a' * 64,
      'page': 21,
      'presentation': 'a2ui',
    };
    final evidenceEvent = {
      'type': 'reading_evidence',
      'references': [reference],
    };
    store.put('task/personal/reading-evidence', {
      'annotation_account': account.toString(),
      'status': 'completed',
      'reading_evidence': [reference],
      'events': [evidenceEvent],
    }, null);
    final client = HttpClient();
    addTearDown(() => client.close(force: true));
    Future<Map<String, dynamic>> read(
      String token, [
      String suffix = '',
    ]) async {
      final request = await client.getUrl(
        Uri.parse(
          'http://127.0.0.1:${server.port}/v1/agent/tasks/reading-evidence$suffix',
        ),
      );
      request.headers
        ..set('Authorization', 'Bearer $token')
        ..set('x-xiaoqi-contract', apiContractVersion);
      final response = await request.close();
      expect(response.statusCode, token == ownerToken ? 200 : 404);
      return jsonDecode(await utf8.decoder.bind(response).join())
          as Map<String, dynamic>;
    }

    expect((await read(ownerToken))['reading_evidence'], [reference]);
    expect((await read(otherToken))['reading_evidence'], isNull);
    expect((await read(ownerToken, '/events'))['events'], [evidenceEvent]);
    expect((await read(otherToken, '/events'))['events'], isNull);
  });

  test(
    'main agent scopes progressive books to an authenticated account',
    () async {
      const otherToken = 'reading-main-other-account';
      addDevice(otherToken, 'personal', 'different-reader');
      final other = remoteAgent<Map<String, dynamic>>(
        url: 'http://127.0.0.1:${server.port}/v1/agent/chat',
        headers: () async => {
          'authorization': 'Bearer $otherToken',
          'x-xiaoqi-contract': apiContractVersion,
        },
      );
      addTearDown(other.close);
      final original = File('${directory.path}/fixture.pdf');
      final bytes = utf8.encode('%PDF-1.4\n%%EOF\n');
      await original.writeAsBytes(bytes);
      final version = sha256.convert(bytes).toString();
      Future<(String, String)> register(String email, String bookKey) async {
        final account = sha256.convert(utf8.encode(email)).toString();
        final source = await store.progressiveBooks.ingest(
          tenant: readingBookOwner('personal', account),
          bookKey: bookKey,
          version: version,
          format: 'pdf',
          original: original,
        );
        return (account, source['id'] as String);
      }

      final (account, book) = await register(
        'owner-device@example.com',
        'a' * 64,
      );
      final (_, otherBook) = await register(
        'different-reader@example.com',
        'b' * 64,
      );
      Map<String, dynamic> source(String value) => {
        'id': 'reading-$value',
        'kind': 'document',
        'reading_book_id': value,
      };
      Message message(
        String task, [
        List<Map<String, dynamic>> materials = const [],
      ]) => Message(
        role: Role.user,
        content: [TextPart(text: '请核对书里的原句。')],
        metadata: {
          'xiaoqi_agent_turn': {
            'task_id': task,
            'workflow_id': 'main-reading-workflow',
            'user_message_id': '$task-message',
            'materials': materials,
          },
        },
      );

      final initial = await ownerAgent.chat().send(
        message: message('main-reading-origin'),
      );
      expect(initial.snapshotId, isNotNull);
      expect(
        store
            .get('task/personal/main-reading-origin')!
            .value['annotation_account'],
        isNull,
      );
      final unauthorized = await other.chat().send(
        message: message('foreign-reading-id', [source(book)]),
      );
      expect(unauthorized.text, '你好');
      expect(runtime.lastRequest?['materials'], isEmpty);
      expect(
        store
            .get('task/personal/foreign-reading-id')!
            .value['annotation_account'],
        isNull,
      );

      Future<void> rejects(
        AgentApi<Map<String, dynamic>> agent,
        String task, {
        String? session,
        String? snapshot,
        List<Map<String, dynamic>> materials = const [],
      }) async {
        final rejected = agent
            .chat(sessionId: session, snapshotId: snapshot)
            .sendStream(message: message(task, materials));
        final drained = rejected.stream.drain<void>().catchError((Object _) {});
        await expectLater(rejected.response, throwsA(isA<Object>()));
        await drained;
        expect(store.get('task/personal/$task'), isNull);
      }

      await rejects(
        other,
        'claim-foreign-reading-session',
        snapshot: initial.snapshotId,
        materials: [source(otherBook)],
      );

      final pinned = await ownerAgent
          .chat(snapshotId: initial.snapshotId)
          .send(
            message: message('main-reading-owned-book', [
              source(book),
              source(otherBook),
            ]),
          );
      expect(pinned.text, '你好');
      expect(runtime.lastRequest?['_reading_discussion'], isFalse);
      expect(runtime.lastRequest?['materials'], [source(book)]);
      expect(
        store
            .get('task/personal/main-reading-owned-book')!
            .value['annotation_account'],
        account,
      );
      await rejects(
        other,
        'foreign-reading-snapshot',
        snapshot: pinned.snapshotId,
      );
      await rejects(
        other,
        'foreign-reading-session',
        session: pinned.sessionId,
      );

      final followup = await ownerAgent
          .chat(snapshotId: pinned.snapshotId)
          .send(message: message('main-reading-followup'));
      expect(followup.text, '你好');
      expect(
        store
            .get('task/personal/main-reading-followup')!
            .value['annotation_account'],
        account,
      );
      expect(runtime.turnCount, 4);
    },
  );

  test(
    'annotation images follow their numbered groups and stay account and message scoped',
    () async {
      const otherToken = 'streaming-shared-tenant-other-account';
      addDevice(otherToken, 'personal', 'other-account');
      final other = remoteAgent<Map<String, dynamic>>(
        url: 'http://127.0.0.1:${server.port}/v1/agent/chat',
        headers: () async => {
          'authorization': 'Bearer $otherToken',
          'x-xiaoqi-contract': apiContractVersion,
        },
      );
      final http = HttpClient();
      addTearDown(() async {
        http.close(force: true);
        await other.close();
      });
      final base = 'http://127.0.0.1:${server.port}/v1';
      Future<HttpClientRequest> request(
        String verb,
        String path,
        String token,
      ) async {
        final result = await http.openUrl(verb, Uri.parse('$base/$path'));
        result.headers.set('authorization', 'Bearer $token');
        result.headers.set('x-xiaoqi-contract', apiContractVersion);
        return result;
      }

      List<int> tinyPng(int sentinel) => [
        137,
        80,
        78,
        71,
        13,
        10,
        26,
        10,
        sentinel,
      ];
      Future<String> upload(String message, List<int> bytes) async {
        final pending = await request(
          'POST',
          'annotation-images/$message',
          ownerToken,
        );
        pending.headers
          ..set('x-xiaoqi-filename', 'same-name.png')
          ..contentType = ContentType('image', 'png');
        pending.add(bytes);
        final response = await pending.close();
        final text = await response.transform(utf8.decoder).join();
        expect(response.statusCode, anyOf(200, 202), reason: text);
        return (jsonDecode(text) as Map)['id'] as String;
      }

      const messageId = 'annotated-question';
      const taskId = 'numbered-image-task';
      final firstBytes = tinyPng(1);
      final secondBytes = tinyPng(2);
      final first = await upload(messageId, firstBytes);
      final second = await upload(messageId, secondBytes);
      expect(first, isNot(second));

      Message grouped(String message, String task, [List<String>? media]) {
        final ids = media ?? [first, second];
        return Message(
          role: Role.user,
          content: [TextPart(text: '比较解释图')],
          metadata: {
            'xiaoqi_agent_turn': {
              'task_id': task,
              'workflow_id': 'numbered-image-conversation',
              'user_message_id': message,
              'current_turn_text': '比较解释图',
              'annotation_groups': [
                {
                  'id': 'annotation-1',
                  'number': 1,
                  'text': '甲',
                  'image_ids': [ids[0]],
                },
                {
                  'id': 'annotation-2',
                  'number': 2,
                  'text': '乙',
                  'image_ids': [ids[1]],
                },
              ],
            },
          },
        );
      }

      final turn = ownerAgent.chat().sendStream(
        message: grouped(messageId, taskId),
      );
      await turn.stream.drain<void>();
      final settled = await turn.response;
      expect(settled.text, '你好');
      final originalCheckpoint = store
          .get('task/personal/$taskId')!
          .value['agent_snapshot_id'];
      final parts = runtime.lastMessages!
          .lastWhere((item) => item.role == Role.user)
          .content;
      expect(parts.map((part) => part.isMedia ? part.media!.url : part.text), [
        '比较解释图',
        '[注释 1] 甲',
        'data:image/png;base64,${base64Encode(firstBytes)}',
        '[注释 2] 乙',
        'data:image/png;base64,${base64Encode(secondBytes)}',
      ]);
      final duplicate = ownerAgent.chat().sendStream(
        message: grouped(messageId, taskId),
      );
      await duplicate.stream.drain<void>();
      expect((await duplicate.response).text, '你好');
      expect(runtime.turnCount, 1);
      for (final (agent, id, wrongTask, media) in [
        (other, messageId, 'forged-account-image', <String>[first, second]),
        (other, messageId, taskId, <String>[first, second]),
        (
          ownerAgent,
          'other-message',
          'forged-message-image',
          <String>[first, second],
        ),
        (ownerAgent, messageId, taskId, <String>[second, first]),
      ]) {
        final rejected = agent.chat().sendStream(
          message: grouped(id, wrongTask, media),
        );
        await expectLater(rejected.response, throwsA(isA<Object>()));
      }
      expect(runtime.turnCount, 1);
      expect(
        store.get('task/personal/$taskId')!.value['agent_snapshot_id'],
        originalCheckpoint,
      );
      final publicRead = await (await request(
        'GET',
        'attachments/$first',
        ownerToken,
      )).close();
      expect(publicRead.statusCode, 404);
      await publicRead.drain<void>();
      final taskRead = await (await request(
        'GET',
        'agent/tasks/$taskId',
        otherToken,
      )).close();
      expect(taskRead.statusCode, 404);
      await taskRead.drain<void>();
      final privateSnapshot = await CloudSessionStore(store).getSnapshot(
        snapshotId: settled.snapshotId,
        context: {'tenant_id': 'personal', '_annotation_account': 'other'},
      );
      expect(privateSnapshot, isNull);

      const followupTask = 'numbered-image-followup';
      final followup = ownerAgent
          .chat(snapshotId: settled.snapshotId)
          .sendStream(
            message: Message(
              role: Role.user,
              content: [TextPart(text: '第一张图是什么颜色？')],
              metadata: {
                'xiaoqi_agent_turn': {
                  'task_id': followupTask,
                  'workflow_id': 'numbered-image-conversation',
                  'user_message_id': 'question-after-numbered-images',
                },
              },
            ),
          );
      await followup.stream.drain<void>();
      expect((await followup.response).text, '你好');
      for (final path in [
        'agent/tasks/$followupTask',
        'agent/tasks/$followupTask/events',
      ]) {
        final rejected = await (await request('GET', path, otherToken)).close();
        expect(rejected.statusCode, 404);
        await rejected.drain<void>();
      }
      final ownerRead = await (await request(
        'GET',
        'agent/tasks/$followupTask',
        ownerToken,
      )).close();
      expect(ownerRead.statusCode, 200);
      await ownerRead.drain<void>();
    },
  );

  test('share snapshot is public until its owner revokes it', () async {
    final http = HttpClient();
    try {
      final tooMany = await http.postUrl(
        Uri.parse('http://127.0.0.1:${server.port}/v1/chat-shares'),
      );
      tooMany.headers
        ..set(HttpHeaders.authorizationHeader, 'Bearer $ownerToken')
        ..set('x-xiaoqi-contract', apiContractVersion)
        ..contentType = ContentType.json;
      tooMany.write(
        jsonEncode({
          'rounds': [
            for (var index = 0; index < 51; index++)
              {'question': '问题 $index', 'answer': '回答 $index'},
          ],
        }),
      );
      final tooManyResponse = await tooMany.close();
      expect(tooManyResponse.statusCode, 400);
      expect(
        await tooManyResponse.transform(utf8.decoder).join(),
        contains('50 组问答'),
      );

      final create = await http.postUrl(
        Uri.parse('http://127.0.0.1:${server.port}/v1/chat-shares'),
      );
      create.headers
        ..set(HttpHeaders.authorizationHeader, 'Bearer $ownerToken')
        ..set('x-xiaoqi-contract', apiContractVersion)
        ..contentType = ContentType.json;
      create.write(
        jsonEncode({
          'conversation_id': 'conversation-share-test',
          'rounds': [
            {
              'question': '公开问题一<script>bad()</script>',
              'answer':
                  '公开回答一 **加粗**\n\n|项目|状态|\n|---|---|\n|阅读|完成|'
                  '\n\n<img src=x onerror=bad()> [钓鱼](javascript:bad) '
                  '![外部图片](https://example.com/private.png)',
              'sources': [
                {'title': '来源', 'url': 'https://example.com/article'},
              ],
            },
            {'question': '公开问题二', 'answer': '公开回答二'},
          ],
          'hidden_branch': '不能公开',
        }),
      );
      final createdResponse = await create.close();
      final created =
          jsonDecode(await createdResponse.transform(utf8.decoder).join())
              as Map<String, dynamic>;
      expect(createdResponse.statusCode, 201);

      final publicResponse = await (await http.getUrl(
        Uri.parse('http://127.0.0.1:${server.port}/s/${created['id']}'),
      )).close();
      final html = await publicResponse.transform(utf8.decoder).join();
      expect(publicResponse.statusCode, 200);
      expect(publicResponse.headers.value('cache-control'), 'no-store');
      expect(html, contains('公开问题一'));
      expect(html, contains('公开回答二'));
      expect(html, contains('分享的对话'));
      expect(html, contains('内容由 AI 生成，仅供参考'));
      expect(html, contains('<strong>加粗</strong>'));
      expect(html, contains('<th>项目</th>'));
      expect(html, contains('<td>完成</td>'));
      expect(html, contains('&lt;script&gt;'));
      expect(html, isNot(contains('<script')));
      expect(html, isNot(contains('<img')));
      expect(html, isNot(contains('href="javascript:')));
      expect(html, isNot(contains('private.png')));
      expect(html, contains('>来源</a>'));
      expect(html, isNot(contains('不能公开')));

      final oldCreate = await http.postUrl(
        Uri.parse('http://127.0.0.1:${server.port}/v1/chat-shares'),
      );
      oldCreate.headers
        ..set(HttpHeaders.authorizationHeader, 'Bearer $ownerToken')
        ..set('x-xiaoqi-contract', apiContractVersion)
        ..contentType = ContentType.json;
      oldCreate.write(jsonEncode({'question': '旧问题', 'answer': '旧回答'}));
      final oldCreated =
          jsonDecode(
                await (await oldCreate.close()).transform(utf8.decoder).join(),
              )
              as Map<String, dynamic>;
      expect(
        oldCreated['id'],
        matches(RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$')),
      );
      final associate = await http.postUrl(
        Uri.parse(
          'http://127.0.0.1:${server.port}/v1/chat-shares/${oldCreated['id']}/associate',
        ),
      );
      associate.headers
        ..set(HttpHeaders.authorizationHeader, 'Bearer $ownerToken')
        ..set('x-xiaoqi-contract', apiContractVersion)
        ..contentType = ContentType.json;
      associate.write(
        jsonEncode({'conversation_id': 'conversation-share-test'}),
      );
      expect((await associate.close()).statusCode, 200);

      final list = await http.getUrl(
        Uri.parse('http://127.0.0.1:${server.port}/v1/chat-shares'),
      );
      list.headers
        ..set(HttpHeaders.authorizationHeader, 'Bearer $ownerToken')
        ..set('x-xiaoqi-contract', apiContractVersion);
      final listedResponse = await list.close();
      final listed =
          jsonDecode(await listedResponse.transform(utf8.decoder).join())
              as Map<String, dynamic>;
      final listedItems = listed['items'] as List;
      expect(listedItems, hasLength(2));
      expect(
        listedItems.every(
          (item) => item['url'].toString().endsWith('/s/${item['id']}'),
        ),
        isTrue,
      );

      final revoke = await http.deleteUrl(
        Uri.parse(
          'http://127.0.0.1:${server.port}/v1/chat-shares?conversation_id=conversation-share-test',
        ),
      );
      revoke.headers
        ..set(HttpHeaders.authorizationHeader, 'Bearer $ownerToken')
        ..set('x-xiaoqi-contract', apiContractVersion);
      final revoked = await revoke.close();
      expect(revoked.statusCode, 200);
      expect(
        (jsonDecode(await revoked.transform(utf8.decoder).join())
            as Map<String, dynamic>)['revoked'],
        2,
      );

      final revokedResponse = await (await http.getUrl(
        Uri.parse('http://127.0.0.1:${server.port}/s/${created['id']}'),
      )).close();
      expect(revokedResponse.statusCode, 404);
    } finally {
      http.close(force: true);
    }
  });

  test(
    'recovers interrupted tasks on read without mutating startup data',
    () async {
      const taskId = 'interrupted-after-restart';
      final key = 'task/personal/$taskId';
      final seeded = store.put(key, {
        'remote_agent_turn': true,
        'status': 'pausing',
        'attempt': 2,
        'agent_snapshot_id': 'snapshot-before-restart',
      }, null);

      await server.close(force: true);
      server = await shelf_io.serve(
        XiaoqiApi(store, _StreamingRuntime()).handler,
        InternetAddress.loopbackIPv4,
        0,
      );
      expect(store.get(key)!.revision, seeded.revision);
      expect(store.get(key)!.value['status'], 'pausing');

      final http = HttpClient();
      try {
        final request = await http.getUrl(
          Uri.parse('http://127.0.0.1:${server.port}/v1/agent/tasks/$taskId'),
        );
        request.headers.set('authorization', 'Bearer $ownerToken');
        request.headers.set('x-xiaoqi-contract', apiContractVersion);
        final response = await request.close();
        final payload =
            jsonDecode(await response.transform(utf8.decoder).join())
                as Map<String, dynamic>;

        expect(response.statusCode, 200);
        expect(payload['status'], 'paused');
        expect(payload['remote_agent_turn'], isTrue);
        expect(payload['error_code'], isNull);
        expect(payload['agent_snapshot_id'], 'snapshot-before-restart');
        expect(store.get(key)!.value['status'], 'paused');
      } finally {
        http.close(force: true);
      }
    },
  );

  Message userMessage(String text, String taskId) => Message(
    role: Role.user,
    content: [TextPart(text: text)],
    metadata: {
      'xiaoqi_agent_turn': {'task_id': taskId, 'model': 'test-model'},
    },
  );

  test('diagnostics load the exact authorized snapshot after delivery cleanup', () async {
    const id = 'usage-joined-task';
    const other = 'another-user';
    addDevice(other, 'personal', 'other');
    await ownerAgent.chat().send(message: userMessage('折纸步骤', id));
    final doc = store.get('task/personal/$id')!;
    final expected = doc.value['result'];
    expect(expected, isNotNull);
    store.put('task/personal/$id', {
      ...doc.value,
      'delivery_removed_at': 100,
      'events': [],
    }..remove('result'), doc.revision);
    final http = HttpClient();
    addTearDown(() => http.close(force:true));
    Future<Map> query(String token, Map filters, [int status = 200]) async {
      final request = await http.postUrl(
        Uri.parse('http://127.0.0.1:${server.port}/v1/agent/usage'),
      );
      request.headers
        ..set('authorization', 'Bearer $token')
        ..set('x-xiaoqi-contract', apiContractVersion)
        ..contentType = ContentType.json;
      request.write(jsonEncode({'filters':filters}));
      final response = await request.close();
      expect(response.statusCode, status);
      return jsonDecode(await response.transform(utf8.decoder).join()) as Map;
    }
    final summary = await query(ownerToken, {});
    expect(summary['v'],3);
    expect(jsonEncode(summary), isNot(contains('折纸步骤')));
    final ref = summary['items'].single['key'];
    final detail = await query(ownerToken, {'detail':ref});
    expect(detail['question'],'折纸步骤');
    expect(detail['reply'],expected);
    expect(jsonEncode(detail),isNot(contains('test-model')));
    await query(other, {'detail':ref,'export':'1'},403);
    await query(ownerToken, {'scope':'all'},403);
    await query(otherTenantToken, {'detail':ref},403);
    expect(store.get('task/personal/$id')!.revision,doc.revision+1);
  });

  Future<Map<String, dynamic>> readTask(
    String taskId, {
    String token = ownerToken,
  }) async {
    final client = HttpClient();
    try {
      final request = await client.getUrl(
        Uri.parse('http://127.0.0.1:${server.port}/v1/agent/tasks/$taskId'),
      );
      request.headers.set('authorization', 'Bearer $token');
      request.headers.set('x-xiaoqi-contract', apiContractVersion);
      final response = await request.close();
      expect(response.statusCode, 200);
      return jsonDecode(await response.transform(utf8.decoder).join())
          as Map<String, dynamic>;
    } finally {
      client.close(force: true);
    }
  }

  test(
    'optional questions stream before completion, persist once and stay on their own turn',
    () async {
      const task = 'inline-questions';
      const group = {
        'type': 'inline_questions',
        'questions': [
          {
            'id': 'duration',
            'question': '每天读多久？',
            'selection_mode': 'single',
            'options': ['20 分钟', '40 分钟'],
            'option_details': ['轻松', '专注'],
            'recommended_index': 1,
            'required': false,
          },
        ],
      };
      runtime.preparationEvents.addAll([group, group]);
      runtime.pauseBeforeReturn = Completer<void>();
      final chat = ownerAgent.chat();
      final turn = chat.sendStream(
        message: Message(
          role: Role.user,
          content: [TextPart(text: '先写一周阅读计划')],
          metadata: {
            'xiaoqi_agent_turn': {'task_id': task, 'inline_questions': true},
          },
        ),
      );
      final seen = Completer<List>();
      final streamed = StringBuffer();
      Map? latest;
      Map? publicText;
      final reader = turn.stream.forEach((chunk) {
        streamed.write(chunk.text);
        if (chunk.text.isNotEmpty) publicText = chunk.raw.modelChunk?.custom;
        if (chunk.custom != null) latest = chunk.custom;
        if (latest?['process_status'] == 'completed') {
          expect(latest?['answer_text'], '你好');
        }
        final groups = latest?['inline_questions'];
        if (!seen.isCompleted && groups is List && groups.isNotEmpty) {
          seen.complete(groups);
        }
      });
      try {
        final groups = await seen.future.timeout(const Duration(seconds: 6));
        expect(groups.single['id'], isNotEmpty);
        expect(groups.single['questions'], group['questions']);
        final running = await readTask(task);
        expect(running['status'], 'running');
        expect(running['inline_questions'], groups);
      } finally {
        runtime.pauseBeforeReturn!.complete();
      }
      await reader;
      final response = await turn.response;
      expect(response.interrupts, isEmpty);
      expect(streamed.toString(), '你好');
      expect(response.text, '你好');
      expect(latest?['task_id'], task);
      expect(latest?['answer_text'], '你好');
      expect(publicText?['public_text_offset'], 0);
      expect(publicText?['public_text_length'], 2);
      final settled = await readTask(task);
      expect(settled['inline_questions'], latest?['inline_questions']);
      expect(settled['result'], response.text);
      expect(settled['status'], 'succeeded');
      final next = chat.sendStream(message: userMessage('继续', 'another-turn'));
      await for (final chunk in next.stream) {
        if (chunk.custom?['task_id'] == 'another-turn') {
          expect(chunk.custom?['inline_questions'], isEmpty);
        }
      }
      await next.response;
    },
  );

  test(
    'a lost snapshot only permits text continuation for a stopped read-only task on the source branch',
    () async {
      const key = 'task/personal/plain';
      final seed = store.put(key, {
        'task_id': 'plain',
        'tenant_id': 'personal',
        'device_id': 'owner-device',
        'remote_agent_turn': true,
        '_plain_text_input': true,
        'status': 'paused',
        'pause_reason': 'client_disconnected',
        'background_read_only': false,
        'turn_scope': {'mode': 'answer', 'image_limit': 0},
        'cancel_requested': true,
      }, null);
      final source = await readTask('plain');
      expect(source['text_continuation_safe'], true);
      expect(source['pause_reason'], 'client_disconnected');
      Message continuation(String id) => Message(
        role: Role.user,
        content: [TextPart(text: '原问题和已写的内容')],
        metadata: {
          'xiaoqi_agent_turn': {'task_id': id, 'text_continuation_of': 'plain'},
        },
      );
      final success = await ownerAgent.chat().send(
        message: continuation('new-plain'),
      );
      expect(runtime.lastRequest?['text_continuation_of'], 'plain');
      await expectLater(
        ownerAgent
            .chat(snapshotId: success.snapshotId)
            .send(message: continuation('wrong-branch')),
        throwsA(anything),
      );
      store.put(key, {
        ...seed.value,
        'scope_operations': {
          'image': {'effect': 'image', 'status': 'unknown'},
        },
      }, seed.revision);
      expect((await readTask('plain'))['text_continuation_safe'], isNull);
      await expectLater(
        ownerAgent.chat().send(message: continuation('unsafe')),
        throwsA(anything),
      );
      expect(runtime.turnCount, 1);
    },
  );

  test(
    'device memory is transient across authenticated snapshot branches',
    () async {
      const marker = '合成的海棠记忆';
      final memoryAgent = remoteAgent<Map<String, dynamic>>(
        url: 'http://127.0.0.1:${server.port}/v1/agent/chat',
        headers: () async => {
          'authorization': 'Bearer $ownerToken',
          'x-xiaoqi-contract': apiContractVersion,
          'x-pi-memory': base64UrlEncode(utf8.encode(jsonEncode([marker]))),
        },
      );
      addTearDown(memoryAgent.close);
      final first = await memoryAgent.chat().send(
        message: userMessage('在哪里', 'memory-first'),
      );
      expect(runtime.lastDeviceMemory, [marker]);
      expect(jsonEncode(runtime.lastRequest), isNot(contains(marker)));
      final snapshot = await ownerAgent.getSnapshot(
        snapshotId: first.snapshotId,
      );
      expect(snapshot, isNotNull);
      expect(jsonEncode(snapshot!.raw.toJson()), isNot(contains(marker)));
      await ownerAgent
          .chat(snapshotId: first.snapshotId)
          .send(message: userMessage('继续', 'memory-next'));
      expect(runtime.lastDeviceMemory, isEmpty);
      expect(
        jsonEncode(runtime.lastMessages!.map((m) => m.toJson()).toList()),
        isNot(contains(marker)),
      );
    },
  );

  test(
    'worker restarts authorized reads only and rejects an effect before dispatch',
    () async {
      final account = sha256
          .convert(utf8.encode('owner-device@example.com'))
          .toString();
      final device = 'device/${sha256.convert(utf8.encode(ownerToken))}';
      final parent = await ownerAgent.chat().send(
        message: userMessage('开始', 'root'),
      );
      void seed(String id, Map<String, dynamic> extra) {
        store.put('task/personal/$id', {
          'task_id': id,
          'tenant_id': 'personal',
          'device_id': 'owner-device',
          '_request_account': account,
          'remote_agent_turn': true,
          'status': 'running',
          'background_read_only': true,
          'agent_session_id': parent.sessionId,
          'agent_snapshot_id': 'missing-$id',
          '_recovery_parent': parent.snapshotId,
          '_recovery_device': device,
          '_recovery_reading': false,
          'attempt': 1,
          '_worker': 'dead-worker',
          '_worker_until': 0,
          ...extra,
        }, null);
        store.put('agent-replay/task/personal/$id', {
          'snapshot': 'missing-$id',
          'input': {'message': userMessage('合成问题', id).toJson()},
        }, null);
      }

      seed('read', {});
      seed('commit-window', {'status': 'completed'});
      seed('write', {'background_effectful': true});
      seed('unknown', {
        'scope_operations': {
          'op': {'status': 'unknown', 'effect': 'external'},
        },
      });
      seed('revoked', {'_recovery_device': 'device/no-longer-valid'});
      seed('removed-book', {
        '_recovery_books': {'source-no-longer-authorized': 'pinned-version'},
      });
      seed('stopped', {'status': 'pausing', 'cancel_requested': true});
      // These requests go through the installed Genkit Agent.action and SessionStore.
      // The fixture model requests a write during a run declared read-only.
      seed('upgrade', {});
      final calls = <String>[];
      runtime.beforeReturn = (_, id) {
        calls.add(id);
        final obs = AgentTurnObservation.current!;
        obs.checkRoute(true);
        obs.checkTool(
          id == 'upgrade' ? 'append_learning_notes' : 'read_task_material',
        );
        obs.onModel({
          'model_id': 'fixture',
          'provider_input_tokens': 3,
          'provider_output_tokens': 2,
        });
      };
      final restarted = XiaoqiApi(store, runtime);
      addTearDown(restarted.close);
      final until = DateTime.now().add(const Duration(seconds: 15));
      while (DateTime.now().isBefore(until) &&
          (store.get('task/personal/read')?.value['status'] != 'completed' ||
              !calls.contains('upgrade'))) {
        await Future<void>.delayed(const Duration(milliseconds: 40));
      }
      final read = store.get('task/personal/read')!.value;
      expect(read['status'], 'completed');
      final checkpoint = await CloudSessionStore(store).getSnapshot(
        snapshotId: read['agent_snapshot_id'] as String,
        context: {'tenant_id': 'personal', '_annotation_account': account},
      );
      expect(checkpoint!.parentId, parent.snapshotId);
      expect(checkpoint.sessionId, parent.sessionId);
      expect(read['observability']['input_tokens'], 3);
      expect(read['_recovery_input'], isNull);
      expect(store.get('agent-replay/task/personal/read'), isNull);
      for (final id in [
        'upgrade',
        'stopped',
        'revoked',
        'removed-book',
        'unknown',
        'write',
      ]) {
        expect(
          store.get('task/personal/$id')!.value['status'],
          'paused',
          reason: id,
        );
      }
      expect(calls, unorderedEquals(['commit-window', 'read', 'upgrade']));
      final continued = await ownerAgent
          .chat(snapshotId: 'missing-write')
          .send(
            message: Message(
              role: Role.user,
              content: [],
              metadata: {'xiaoqi_agent_resume': <String, dynamic>{}},
            ),
          );
      expect(continued.text, '你好');
      expect(store.get('task/personal/write')!.value['status'], 'completed');
      final evidence = Platform.environment['PI_AGENT_EVAL_JSONL'];
      if (evidence != null) {
        File(evidence).writeAsStringSync(
          '${jsonEncode({
            'reference': {
              'recovery': {'task_id': 'read', 'session_id': parent.sessionId, 'snapshot_id': parent.snapshotId},
            },
            'output': {
              'recovery': {'task_id': read['task_id'], 'session_id': checkpoint.sessionId, 'parent_snapshot_id': checkpoint.parentId, 'status': read['status'], 'duplicate_effects': duplicateEffectsFromOperations(const {}, read['scope_operations'] as Map? ?? const {})},
            },
          })}\n',
          mode: FileMode.append,
        );
      }
    },
  );

  test(
    'foreground heartbeat cannot restart a parked write and dashboard is account scoped',
    () async {
      const outsider = 'other-person-same-tenant';
      addDevice(outsider, 'personal', 'outsider');
      const id = 'visible-task';
      final key = 'task/personal/$id';
      final digest = sha256.convert(utf8.encode(ownerToken));
      store.put(key, {
        'tenant_id': 'personal',
        'task_id': id,
        'device_id': 'owner-device',
        '_request_account': sha256
            .convert(utf8.encode('owner-device@example.com'))
            .toString(),
        '_recovery_device': 'device/$digest',
        'remote_agent_turn': true,
        'status': 'running',
        'background_read_only': false,
        'observability': {
          'task_id': id,
          'request_id': 'r',
          'session_id': 's',
          'model_calls': 1,
          'started_at_ms': 0,
        },
      }, null);
      final http = HttpClient();
      addTearDown(() => http.close(force: true));
      Future<Map> call(String token, {String? state}) async {
        final request = await http.openUrl(
          state == null ? 'GET' : 'POST',
          Uri.parse(
            'http://127.0.0.1:${server.port}/v1/agent/${state == null ? 'observability' : 'tasks/$id/heartbeat'}',
          ),
        );
        request.headers
          ..set('authorization', 'Bearer $token')
          ..set('x-xiaoqi-contract', apiContractVersion);
        if (state != null) request.headers.set('x-pi-client-state', state);
        final response = await request.close();
        return jsonDecode(await response.transform(utf8.decoder).join()) as Map;
      }

      expect((await call(ownerToken, state: 'background'))['status'], 'paused');
      expect((await call(ownerToken, state: 'foreground'))['status'], 'paused');
      final visible = await call(ownerToken);
      expect(visible['tasks'], 1);
      expect(visible['estimated_cost_usd'], isNull);
      expect((visible['recent_tasks'] as List).single['task_id'], id);
      final denied = await call(outsider);
      expect(denied['recent_tasks'], isEmpty);
      expect(denied['tasks'], 0);
      expect(denied.toString(), isNot(contains(id)));

      Future<(int, String)> get(String path, [String? token]) async {
        final request = await http.getUrl(
          Uri.parse('http://127.0.0.1:${server.port}$path'),
        );
        if (token != null) {
          request.headers
            ..set('authorization', 'Bearer $token')
            ..set('x-xiaoqi-contract', apiContractVersion);
        }
        final response = await request.close();
        return (
          response.statusCode,
          await response.transform(utf8.decoder).join(),
        );
      }

      const usage = '/v1/agent/observability?view=usage';
      expect((await get(usage)).$1, isNot(200));
      final own = await get(usage, ownerToken);
      expect(own.$1, 200);
      expect(jsonDecode(own.$2)['tasks'], 1);
      expect(jsonDecode(own.$2)['items'].single['count'], 1);
      expect(own.$2, isNot(contains('model')));
      expect(jsonDecode((await get(usage, outsider)).$2)['tasks'], 0);
      expect((await get('/docs/')).$2, contains('Agent 系统组件'));
      final public = await get('/docs/tools');
      expect(public.$1, 200);
      expect(public.$2, contains('π 的工具调用机制'));
      expect(public.$2, isNot(contains(id)));
      expect((await get('/docs/not-an-article')).$1, 404);
    },
  );

  test(
    'revoked device stops an already executing read before it can publish a final result',
    () async {
      const id = 'revoked-during-read';
      runtime.turnStarted = Completer<void>();
      runtime.pauseBeforeReturn = Completer<void>();
      runtime.beforeReturn = (_, _) =>
          AgentTurnObservation.current!.checkRoute(true);
      final turn = ownerAgent.chat().send(message: userMessage('查资料', id));
      await runtime.turnStarted!.future;
      final deviceKey = 'device/${sha256.convert(utf8.encode(ownerToken))}';
      final existing = store.get(deviceKey)!;
      store.put(deviceKey, {
        ...existing.value,
        'revoked_at': 1,
      }, existing.revision);
      runtime.pauseBeforeReturn!.complete();
      try {
        await turn;
      } on Exception {
        /* An aborted HTTP stream may already have closed. */
      }
      final task = store.get('task/personal/$id')!.value;
      expect(task['status'], 'paused');
      expect(task['result'], isNull);
    },
  );

  Future<(int, Map)> readAgentPath(
    String path, {
    String token = ownerToken,
  }) async {
    final client = HttpClient();
    try {
      final request = await client.getUrl(
        Uri.parse('http://127.0.0.1:${server.port}/v1/agent/$path'),
      );
      request.headers.set('authorization', 'Bearer $token');
      request.headers.set('x-xiaoqi-contract', apiContractVersion);
      final response = await request.close();
      return (
        response.statusCode,
        jsonDecode(await utf8.decoder.bind(response).join()) as Map,
      );
    } finally {
      client.close(force: true);
    }
  }

  Message boundMessage(String id, {String text = '查一下目录'}) => Message(
    role: Role.user,
    content: [TextPart(text: text)],
    metadata: {
      'xiaoqi_agent_turn': {
        'workflow_id': 'book-chat',
        'task_id': id,
        'attempt_id': id,
        'user_message_id': 'catalog-message',
      },
    },
  );

  test('rejected attempts never create a second message lookup', () async {
    await ownerAgent.chat().send(message: boundMessage('locked'));
    final message = boundMessage('locked');
    final metadata = message.metadata!['xiaoqi_agent_turn'] as Map;
    metadata['user_message_id'] = 'wrong';
    await expectLater(
      ownerAgent.chat().send(message: message),
      throwsA(anything),
    );
    expect((await readAgentPath('message-task/book-chat/wrong')).$1, 404);
    metadata['user_message_id'] = 'catalog-message';
    metadata['attempt_id'] = 'changed';
    await expectLater(
      ownerAgent.chat().send(message: message),
      throwsA(anything),
    );
    expect(
      store.get('message-operation/personal/book-chat/catalog-message/changed'),
      isNull,
    );
    expect(runtime.turnCount, 1);
  });

  test(
    'partial delivery stays incomplete on first response and replay',
    () async {
      runtime.missingEvidence = true;
      final initial = await ownerAgent.chat().send(
        message: boundMessage('partial'),
      );
      final restored = await ownerAgent
          .chat(snapshotId: initial.snapshotId)
          .send();
      for (final turn in [initial, restored]) {
        expect(turn.text, '你好');
        expect(turn.state?['process_status'], 'incomplete');
        expect(
          turn.artifacts.any(
            (a) =>
                a.metadata?['task_id'] == 'partial' &&
                a.metadata?['task_status'] == 'partially_completed',
          ),
          isTrue,
        );
      }
      expect(runtime.turnCount, 1);
    },
  );

  test(
    'a repeated attempt and reconnect do not duplicate inference or history',
    () async {
      final first = await ownerAgent.chat().send(message: boundMessage('same'));
      final replay = await ownerAgent.chat(snapshotId: first.snapshotId).send();
      expect(replay.text, first.text);
      final snapshots = CloudSessionStore(store);
      Future<List> history(String id) async => (await snapshots.getSnapshot(
        snapshotId: id,
        context: {'tenant_id': 'personal'},
      ))!.state!.messages!.map((m) => m.toJson()).toList();
      expect(
        await history(replay.snapshotId!),
        await history(first.snapshotId!),
      );
      final duplicate = await ownerAgent.chat().send(
        message: boundMessage('same'),
      );
      expect(duplicate.text, first.text);
      expect(runtime.turnCount, 1);
      expect((await readTask('same'))['agent_snapshot_id'], first.snapshotId);
      await expectLater(
        ownerAgent.chat().send(message: boundMessage('same', text: '换了问题')),
        throwsA(anything),
      );
      expect(runtime.turnCount, 1);
      await ownerAgent.chat().send(message: boundMessage('new'));
      expect(runtime.turnCount, 2);
    },
  );

  test(
    'message lookup resolves one visible attempt and refuses ambiguous retries',
    () async {
      const path = 'message-task/book-chat/catalog-message';
      await ownerAgent.chat().send(message: boundMessage('first'));
      final first = await readAgentPath(path);
      expect(first.$1, 200);
      expect(first.$2['task_id'], 'first');
      await ownerAgent.chat().send(message: boundMessage('second'));
      expect((await readAgentPath(path)).$1, 409);
      store.put('message-operation/personal/old/chat', {
        'task_id': 'first',
      }, null);
      expect(
        (await readAgentPath('message-task/old/chat')).$2['task_id'],
        'first',
      );
    },
  );

  test(
    'same tenant ordinary chat protects task, binding and session from other accounts',
    () async {
      const foreign = 'same-tenant-other-user';
      addDevice(foreign, 'personal', 'foreign-user');
      final original = await ownerAgent.chat().send(
        message: boundMessage('private.1'),
      );
      expect((await readAgentPath('tasks/private.1', token: foreign)).$1, 404);
      expect(
        (await readAgentPath(
          'message-task/book-chat/catalog-message',
          token: foreign,
        )).$1,
        404,
      );
      final other = remoteAgent<Map<String, dynamic>>(
        url: 'http://127.0.0.1:${server.port}/v1/agent/chat',
        headers: () async => {
          'authorization': 'Bearer $foreign',
          'x-xiaoqi-contract': apiContractVersion,
        },
      );
      addTearDown(other.close);
      final retry = await ownerAgent.chat().send(
        message: boundMessage('private.1'),
      );
      expect(await other.getSnapshot(snapshotId: retry.snapshotId), isNull);
      await expectLater(
        other
            .chat(snapshotId: original.snapshotId)
            .send(message: userMessage('继续', 'alien')),
        throwsA(anything),
      );
      expect(runtime.turnCount, 1);
      expect(store.get('task/personal/alien'), isNull);
    },
  );

  test('stop pauses and restores the same task from its checkpoint', () async {
    runtime.waitForCancellation = true;
    runtime.effectStore = store;
    runtime.turnStarted = Completer<void>();
    const taskId = 'pause-resume-task';
    const bookMaterials = [
      {
        'id': 'book-source-markdown',
        'name': '示例书籍.md',
        'kind': 'document',
        'attachment_id': 'fixture-ready-book',
      },
    ];
    final initial = ownerAgent.chat().sendStream(
      message: Message(
        role: Role.user,
        content: [TextPart(text: 'explain and draw')],
        metadata: {
          'xiaoqi_agent_turn': {
            'task_id': taskId,
            'workflow_id': 'pause-conversation',
            'user_message_id': 'pause-question',
            'current_turn_text': 'explain and draw',
            'materials': bookMaterials,
            'model_id': 'deepseek-flash',
            'reasoning_level': 'max',
          },
        },
      ),
    );
    final response = initial.response.then<Object?>(
      (v) => v,
      onError: (Object e) => e,
    );
    final drained = initial.stream.drain<void>().then<Object?>(
      (_) => null,
      onError: (Object e) => e,
    );
    await runtime.turnStarted!.future.timeout(const Duration(seconds: 5));
    final task = store.get('task/personal/$taskId')!.value;
    final checkpoint = task['agent_snapshot_id'] as String;
    Future<String> pauseOnly(String expected) async {
      final client = HttpClient();
      try {
        final req = await client.postUrl(
          Uri.parse(
            'http://127.0.0.1:${server.port}/v1/agent/tasks/$taskId/cancel?pause_only=true&snapshot_id=$expected',
          ),
        );
        req.headers.set('authorization', 'Bearer $ownerToken');
        req.headers.set('x-xiaoqi-contract', apiContractVersion);
        final res = await req.close();
        expect(res.statusCode, 200);
        return jsonDecode(await utf8.decoder.bind(res).join())['status']
            as String;
      } finally {
        client.close(force: true);
      }
    }

    expect(await pauseOnly('stale-attempt'), 'running');
    final duplicate = ownerAgent.chat(snapshotId: checkpoint).sendStream();
    final duplicateResponse = duplicate.response.then<Object?>(
      (v) => v,
      onError: (Object e) => e,
    );
    await expectLater(duplicate.stream.drain<void>(), throwsA(anything));
    await duplicateResponse;
    expect(runtime.turnCount, 1);
    final http = HttpClient();
    try {
      final request = await http.postUrl(
        Uri.parse(
          'http://127.0.0.1:${server.port}/v1/agent/tasks/$taskId/cancel',
        ),
      );
      request.headers.set('authorization', 'Bearer $ownerToken');
      request.headers.set('x-xiaoqi-contract', apiContractVersion);
      final result = await request.close();
      expect(result.statusCode, 200);
      await result.drain<void>();
    } finally {
      http.close(force: true);
    }
    await Future.wait([response, drained]).timeout(const Duration(seconds: 5));
    expect(store.get('task/personal/$taskId')!.value['status'], 'paused');
    final pausedTask = await readTask(taskId);
    expect(pausedTask['pause_reason'], 'user_paused');
    expect(await pauseOnly(checkpoint), 'paused');
    expect(await pauseOnly(checkpoint), 'paused');
    expect(pausedTask['text_continuation_safe'], isNull);
    expect((await response as dynamic).finishReason, AgentFinishReason.aborted);
    final stoppedSnapshot = await ownerAgent.getSnapshot(
      snapshotId: checkpoint,
    );
    expect(stoppedSnapshot!.status!.value, 'aborted');
    expect(stoppedSnapshot.finishReason, AgentFinishReason.aborted);
    runtime.waitForCancellation = false;
    runtime.turnStarted = null;
    await expectLater(
      ownerAgent
          .chat(snapshotId: checkpoint)
          .send(
            message: Message(
              role: Role.user,
              content: const [],
              metadata: {
                'xiaoqi_agent_resume': const <String, dynamic>{},
                'xiaoqi_agent_turn': {'task_id': 'different-task'},
              },
            ),
          ),
      throwsA(anything),
    );
    expect(store.get('task/personal/different-task'), isNull);
    expect(runtime.turnCount, 1);
    final restored = ownerAgent
        .chat(snapshotId: checkpoint)
        .sendStream(
          message: Message(
            role: Role.user,
            content: const [],
            metadata: {
              'xiaoqi_agent_resume': const <String, dynamic>{},
              'xiaoqi_agent_turn': {
                'task_id': taskId,
                'workflow_id': 'pause-conversation',
                'user_message_id': 'pause-question',
                'current_turn_text': 'explain and draw',
                'materials': bookMaterials,
                'model_id': 'deepseek-flash',
                'reasoning_level': 'max',
              },
            },
          ),
        );
    await restored.stream.drain<void>();
    final restoredResponse = await restored.response;
    expect(restoredResponse.text, '你好');
    expect(runtime.turnCount, 2);
    expect(runtime.lastRequest!['task_id'], taskId);
    expect(runtime.lastRequest!['user_message_id'], 'pause-question');
    expect(runtime.lastRequest!['materials'], bookMaterials);
    expect(runtime.lastRequest!['model_id'], 'deepseek-flash');
    expect(runtime.lastRequest!['reasoning_level'], 'max');
    expect(runtime.imageSubmissions, 1);
    final completedRetry = ownerAgent.chat(snapshotId: checkpoint).sendStream();
    await completedRetry.stream.drain<void>();
    expect((await completedRetry.response).text, '你好');
    expect(runtime.turnCount, 2);
    expect(runtime.imageSubmissions, 1);

    final regenerated = ownerAgent
        .chat(snapshotId: restoredResponse.snapshotId)
        .sendStream(
          message: Message(
            role: Role.user,
            content: [TextPart(text: 'explain again')],
            metadata: {
              'xiaoqi_agent_turn': {
                'task_id': 'regenerated-reasoning-task',
                'workflow_id': 'pause-conversation',
                'user_message_id': 'regenerated-question',
                'model_id': 'deepseek-flash',
                'reasoning_level': 'max',
              },
            },
          ),
        );
    await regenerated.stream.drain<void>();
    expect((await regenerated.response).text, '你好');
    expect(runtime.lastRequest!['model_id'], 'deepseek-flash');
    expect(runtime.lastRequest!['reasoning_level'], 'max');
  });

  test(
    'replays a waiting question and its status artifact after reconnect',
    () async {
      runtime.waitForUser = true;
      const taskId = 'waiting-replay-task';
      final first = ownerAgent.chat().sendStream(
        message: userMessage('继续处理', taskId),
      );
      final firstArtifacts = <Artifact>[];
      await for (final chunk in first.stream) {
        if (chunk.artifact != null) firstArtifacts.add(chunk.artifact!);
      }
      final firstResponse = await first.response;
      expect(firstResponse.text, '请确认是否继续处理这份材料。');
      expect(firstResponse.finishReason, AgentFinishReason.stop);
      expect(
        store.get('task/personal/$taskId')!.value['status'],
        'waiting_for_user',
      );
      expect(
        firstArtifacts.any(
          (artifact) =>
              artifact.metadata?['pending_question'] == '请确认是否继续处理这份材料。' &&
              artifact.metadata?['task_status'] == 'waiting_for_user',
        ),
        isTrue,
      );

      final replay = ownerAgent
          .chat(snapshotId: firstResponse.snapshotId)
          .sendStream();
      final replayArtifacts = <Artifact>[];
      await for (final chunk in replay.stream) {
        if (chunk.artifact != null) replayArtifacts.add(chunk.artifact!);
      }
      final replayResponse = await replay.response;
      expect(replayResponse.text, '请确认是否继续处理这份材料。');
      expect(replayResponse.finishReason, AgentFinishReason.stop);
      expect(runtime.turnCount, 1);
      expect(
        replayArtifacts.any(
          (artifact) =>
              artifact.metadata?['pending_question'] == '请确认是否继续处理这份材料。',
        ),
        isTrue,
      );
    },
  );

  test(
    'ordinary followups preserve capabilities while removal and branches isolate scope',
    () async {
      Message scoped(
        String text,
        String task,
        String operation, {
        bool select = false,
      }) => Message(
        role: Role.user,
        content: [TextPart(text: text)],
        metadata: {
          'xiaoqi_agent_turn': {
            'task_id': task,
            'workflow_id': 'book',
            'capability_scope_operation': operation,
            'selected_capabilities': select
                ? [
                    {'id': 'notes', 'version_id': 'fixed-v1', 'type': 'plugin'},
                  ]
                : [],
            'selected_mcp_connections': select ? ['library'] : [],
          },
        },
      );
      final chat = ownerAgent.chat();
      final first = chat.sendStream(
        message: scoped('选能力', 'scope-first', 'replace', select: true),
      );
      await first.stream.drain<void>();
      final firstResult = await first.response;
      final followup = chat.sendStream(
        message: scoped('请用它整理', 'scope-next', 'inherit'),
      );
      await followup.stream.drain<void>();
      await followup.response;
      expect(runtime.lastRequest!['selected_capabilities'], [
        {'id': 'notes', 'version_id': 'fixed-v1', 'type': 'plugin'},
      ]);
      expect(runtime.lastRequest!['selected_mcp_connections'], ['library']);
      final clear = chat.sendStream(
        message: scoped('移除', 'scope-clear', 'clear'),
      );
      await clear.stream.drain<void>();
      await clear.response;
      expect(runtime.lastRequest!['selected_capabilities'], isEmpty);
      expect(
        runtime.lastRequest!['excluded_capability_ids'],
        contains('notes'),
      );
      final branch = ownerAgent.chat(snapshotId: firstResult.snapshotId);
      final branched = branch.sendStream(
        message: scoped('分支继续', 'scope-branch', 'inherit'),
      );
      await branched.stream.drain<void>();
      await branched.response;
      expect(runtime.lastRequest!['selected_mcp_connections'], ['library']);
    },
  );

  test(
    'updates one live status through MCP, skills, search and the final answer',
    () async {
      runtime.preparationEvents.addAll([
        {'type': 'mcp_connection_started', 'connection_name': '资料库'},
        {'type': 'mcp_tool_approval_required', 'connection_name': '资料库'},
        {
          'type': 'tool_started',
          'tool': 'MCP · 资料库 · lookup',
          'capability_name': '资料库',
        },
        {
          'type': 'tool_started',
          'tool': 'use_skill',
          'capability_name': '资料整理',
        },
        {'type': 'network_permission_required', 'tool': 'execute_skill_script'},
        {'type': 'tool_started', 'tool': 'web_search'},
        {'type': 'tool_succeeded', 'tool': 'web_search'},
        {'type': 'thinking_started'},
      ]);
      final turn = ownerAgent.chat().sendStream(
        message: userMessage('查找并整理资料', 'status-sequence'),
      );
      final titles = <String>[];
      await for (final chunk in turn.stream) {
        final state = chunk.custom;
        if (state != null) titles.add(state['current_step'] as String);
      }
      await turn.response;
      expect(
        titles,
        containsAllInOrder([
          '我在连接资料库',
          '需要授权',
          '我在使用资料库',
          '我在使用资料整理',
          '需要授权',
          '我在搜索资料',
          '我在思考',
          '我在运行代码',
          '我在写回复',
        ]),
      );
    },
  );

  test(
    'streams public process updates without raw reasoning and isolates snapshots',
    () async {
      final chat = ownerAgent.chat();
      final turn = chat.sendStream(
        message: userMessage('请计算 1 + 1', 'stream-task-1'),
      );
      final body = StringBuffer();
      final reasoning = StringBuffer();
      var sawToolStart = false;
      var sawToolSuccess = false;
      var sawAnswerStart = false;
      final phases = <String>[];
      await for (final chunk in turn.stream) {
        body.write(chunk.text);
        reasoning.write(chunk.reasoning);
        final custom = chunk.custom;
        if (custom != null) {
          phases.add(custom['process_phase'] as String);
          if (custom['answer_started'] == true) sawAnswerStart = true;
          final events = (custom['agent_process'] as List? ?? const [])
              .whereType<Map>()
              .toList();
          sawToolStart |= events.any(
            (event) => event['type'] == 'tool_started',
          );
          sawToolSuccess |= events.any(
            (event) => event['type'] == 'tool_succeeded',
          );
        }
      }
      final response = await turn.response;

      expect(body.toString(), '你好');
      expect(reasoning.toString(), isEmpty);
      expect(response.text, '你好');
      expect(response.sessionId, isNotEmpty);
      expect(response.snapshotId, isNotEmpty);
      expect(sawToolStart, isTrue);
      expect(sawToolSuccess, isTrue);
      expect(sawAnswerStart, isTrue);
      expect(phases, contains('executing'));
      expect(phases.last, 'answer');
      expect(
        await otherTenantAgent.getSnapshot(snapshotId: response.snapshotId),
        isNull,
      );

      final restored = await ownerAgent.loadChat(
        snapshotId: response.snapshotId,
      );
      expect(
        restored.messages
            .expand((message) => message.content)
            .where((part) => part.toJson().containsKey('reasoning')),
        isEmpty,
      );
      final nextTurn = restored.sendStream(
        message: userMessage('继续', 'stream-task-2'),
      );
      await nextTurn.stream.drain<void>();
      final nextResponse = await nextTurn.response;
      expect(nextResponse.text, '你好');
      expect(nextResponse.sessionId, response.sessionId);
      expect(nextResponse.snapshotId, isNot(response.snapshotId));
    },
  );

  test(
    'keeps the full public timeline and removes private event payloads',
    () async {
      for (var index = 0; index < 55; index++) {
        runtime.preparationEvents.addAll([
          {
            'type': 'tool_started',
            'tool': 'web_search',
            'script_path': '/workspace/private',
          },
          {
            'type': 'tool_succeeded',
            'tool': 'web_search',
            'source_count': 2,
            'result': 'private-result',
            'request': {'API_KEY': 'private-credential'},
          },
        ]);
      }
      runtime.preparationEvents.addAll([
        {
          'type': 'reasoning_update',
          'source': 'model_reasoning',
          'reasoning_id': 'call-1',
          'revision': 1,
          'status': 'completed',
          'text': '已找到原始采访，接下来核对成本案例。',
        },
        {
          'type': 'reasoning_update',
          'source': 'model_reasoning',
          'reasoning_id': 'call-2',
          'revision': 1,
          'status': 'completed',
          'text': 'API_KEY 是 VALUECHECK_999_XYZ。',
        },
      ]);
      final turn = ownerAgent.chat().sendStream(
        message: userMessage('查找资料', 'full-public-process'),
      );
      final observed = StringBuffer();
      await for (final chunk in turn.stream) {
        observed.write(jsonEncode(chunk.custom));
      }
      final response = await turn.response;
      final rows = (response.state!['agent_process'] as List)
          .whereType<Map>()
          .toList();
      expect(rows, hasLength(56));
      expect(rows.map((row) => row['step_id']).toSet(), hasLength(56));
      expect(rows.where((row) => row['kind'] == 'reasoning'), isEmpty);
      expect(observed.toString(), isNot(contains('已找到原始采访')));
      expect(rows.every((row) => row['status'] == 'completed'), isTrue);
      expect(response.state!['process_status'], 'completed');
      expect(observed.toString(), isNot(contains('private-')));
      expect(observed.toString(), isNot(contains('VALUECHECK_999_XYZ')));
      final stored = store.get('task/personal/full-public-process')!.value;
      expect(jsonEncode(stored['events']), isNot(contains('/workspace')));
      expect(jsonEncode(stored['events']), isNot(contains('private-')));
    },
  );

  for (final failure in [
    ModelContextLimitExceeded(),
    StateError('context_length_exceeded (private provider details)'),
  ]) {
    test(
      'remote context limit is actionable for ${failure.runtimeType}',
      () async {
        runtime.modelFailure = failure;
        const task = 'context-budget-rejection';
        final turn = ownerAgent.chat().sendStream(
          message: userMessage('保留原问题', task),
        );
        await expectLater(() async {
          await turn.stream.drain<void>();
          await turn.response;
        }(), throwsA(anything));
        final http = HttpClient();
        try {
          final request = await http.getUrl(
            Uri.parse('http://127.0.0.1:${server.port}/v1/agent/tasks/$task'),
          );
          request.headers.set('authorization', 'Bearer $ownerToken');
          request.headers.set('x-xiaoqi-contract', apiContractVersion);
          final response = await request.close();
          final payload =
              jsonDecode(await response.transform(utf8.decoder).join()) as Map;
          expect(response.statusCode, 200);
          expect(payload['status'], 'failed');
          expect(payload['error_code'], ModelContextLimitExceeded.code);
          expect(payload['error'], ModelContextLimitExceeded.guidance);
          expect(
            jsonEncode(payload),
            isNot(contains('private provider details')),
          );
          final checkpoint = payload['agent_snapshot_id'] as String;
          final snapshot = await ownerAgent.getSnapshot(snapshotId: checkpoint);
          expect(snapshot!.status?.value, 'failed');
          expect(
            snapshot.messages.any(
              (message) =>
                  message.role == Role.user &&
                  message.content.any((part) => part.text == '保留原问题'),
            ),
            isTrue,
          );
          runtime.modelFailure = null;
          final retry = ownerAgent.chat(snapshotId: checkpoint).sendStream();
          await retry.stream.drain<void>();
          expect((await retry.response).text, '你好');
          final completed = store.get('task/personal/$task')!.value;
          expect(completed['status'], 'completed');
          expect(completed.containsKey('error_code'), isFalse);
          expect(completed.containsKey('error'), isFalse);
        } finally {
          http.close(force: true);
        }
      },
    );
  }

  test(
    'failed turns settle pending tools before the stream reports failure',
    () async {
      runtime.failAfterPreparation = true;
      runtime.preparationEvents.add({
        'type': 'tool_started',
        'tool': 'web_search',
      });
      final turn = ownerAgent.chat().sendStream(
        message: userMessage('查找资料', 'failed-public-process'),
      );
      Map<String, dynamic>? finalState;
      await expectLater(() async {
        await for (final chunk in turn.stream) {
          if (chunk.custom != null) finalState = chunk.custom;
        }
        await turn.response;
      }(), throwsA(anything));
      expect(finalState!['process_status'], 'failed');
      final row = (finalState!['agent_process'] as List).single as Map;
      expect(row['status'], 'incomplete');
      expect(row['text'], isNot(startsWith('正在')));
      expect(jsonEncode(finalState), isNot(contains('private-')));
    },
  );

  test(
    'inherits turn metadata when an A2UI action message omits app metadata',
    () async {
      final chat = ownerAgent.chat();
      final first = chat.sendStream(
        message: userMessage('先展示一个选项', 'a2ui-metadata-task'),
      );
      await first.stream.drain<void>();
      final firstResponse = await first.response;

      final action = chat.sendStream(
        message: Message(
          role: Role.user,
          content: [TextPart(text: '用户点击了选项')],
        ),
      );
      await action.stream.drain<void>();
      final actionResponse = await action.response;

      expect(actionResponse.text, '你好');
      expect(actionResponse.sessionId, firstResponse.sessionId);
      expect(actionResponse.snapshotId, isNot(firstResponse.snapshotId));
    },
  );

  test(
    'preserves empty text on a multi-label turn instead of deriving a prompt',
    () async {
      final chat = ownerAgent.chat();
      final turn = chat.sendStream(
        message: Message(
          role: Role.user,
          content: [
            TextPart(text: '超级笔记'),
            TextPart(text: '浏览器操作'),
          ],
          metadata: {
            'xiaoqi_agent_turn': {
              'task_id': 'empty-selection-contract-task',
              'intent_mode': 'capability_only',
              'capability_scope_operation': 'replace',
              'capability': {
                'type': 'builtin_skill',
                'id': 'web-screenshot',
                'selected_capabilities': [
                  {'type': 'builtin_skill', 'id': 'conversation-notes'},
                  {'type': 'builtin_skill', 'id': 'web-screenshot'},
                ],
              },
              'current_turn_text': '',
            },
          },
        ),
      );
      await turn.stream.drain<void>();
      await turn.response;

      expect(runtime.lastRequest?['current_turn_text'], '');
    },
  );

  for (final parallel in [false, true]) {
    test(
      'new input branches from pending ask_user without answering it (parallel=$parallel)',
      () async {
        runtime.pendingFirstMessage = Message(
          role: Role.model,
          content: [
            ReasoningPart(
              reasoning: 'private reasoning to replay with real tool calls',
            ),
            TextPart(text: '需要确认范围。'),
            if (parallel)
              ToolRequestPart(
                toolRequest: ToolRequest(
                  name: 'read_task_material',
                  ref: 'material-1',
                  input: {},
                ),
                metadata: {
                  'pendingOutput': null,
                  'pendingMetadata': {'was_executed': true},
                },
              ),
            ToolRequestPart(
              toolRequest: ToolRequest(name: 'ask_user', ref: 'q1', input: {}),
              metadata: {
                'interrupt': {
                  'type': 'user_questions',
                  'questions': [
                    {'question': '要哪一章？'},
                  ],
                },
              },
            ),
          ],
        );
        final first = await ownerAgent.chat().send(
          message: userMessage('帮我阅读', 'branch-source'),
        );
        expect(first.finishReason, AgentFinishReason.interrupted);
        final branch = ownerAgent.chat(snapshotId: first.snapshotId);
        await branch.send(message: userMessage('改成解释这个词', 'branch-target'));
        final history = runtime.lastMessages!;
        expect(history.last.content.single.text, '改成解释这个词');
        expect(
          history
              .expand((m) => m.content)
              .where((p) => p.toolRequest?.name == 'ask_user'),
          isEmpty,
        );
        expect(
          history
              .expand((m) => m.content)
              .where((p) => p.toolResponse?.name == 'ask_user'),
          isEmpty,
        );
        expect(
          history.expand((m) => m.content).any((p) => p.text == '需要确认范围。'),
          isTrue,
        );
        expect(history.map((m) => m.role), [
          Role.user,
          Role.model,
          if (parallel) Role.tool,
          Role.user,
        ]);
        if (parallel) {
          expect(history[1].content.last.toolRequest?.ref, 'material-1');
          expect(history[2].content.single.toolResponse?.ref, 'material-1');
          expect(history[2].content.single.metadata?['was_executed'], true);
        }
        final original = ownerAgent.chat(snapshotId: first.snapshotId);
        await original.resume(
          respond: [
            first.interrupts.singleWhere((i) => i.name == 'ask_user').respond({
              'answer': '第一章',
            }),
          ],
        );
        expect(runtime.lastMessages!.last.content.last.toolRequest?.ref, 'q1');
        expect(
          runtime.lastMessages!.last.content.last.metadata?['interrupt'],
          isNotNull,
        );
      },
    );
  }

  test(
    'resume checks the entire batch before invoking any tool and remains recoverable',
    () async {
      final items = [
        for (final id in ['first', 'second'])
          ToolRequestPart(
            toolRequest: ToolRequest(
              name: 'mcp_mock',
              ref: id,
              input: {'id': id},
            ),
            metadata: {
              'interrupt': {'type': 'mcp_tool_approval', 'approval_hash': id},
            },
          ),
      ];
      runtime.pendingFirstMessage = Message(role: Role.model, content: items);
      final pending = await ownerAgent.chat().send(
        message: userMessage('确认操作', 'batch-guard'),
      );
      final first = pending.interrupts.first;
      final second = pending.interrupts.last;
      final yes = first.restart({'approved': true, 'approval_hash': 'first'});
      final no = second.restart({'approved': false, 'approval_hash': 'second'});
      // Legacy single reply, duplicate, wrong approval, wrong channel, and a
      // modified action must all fail before the first authorized action runs.
      for (final attempts in [
        [yes],
        [yes, yes],
        [yes, no, no],
        [
          yes,
          second.restart({'approved': true, 'approval_hash': 'first'}),
        ],
        [
          yes,
          ToolRequestPart(
            toolRequest: ToolRequest(
              name: 'mcp_mock',
              ref: 'second',
              input: {'id': 'changed'},
            ),
            metadata: no.metadata,
          ),
        ],
      ]) {
        await expectLater(
          ownerAgent
              .chat(snapshotId: pending.snapshotId)
              .resume(restart: attempts),
          throwsA(anything),
        );
        expect(runtime.turnCount, 1);
      }
      await expectLater(
        ownerAgent
            .chat(snapshotId: pending.snapshotId)
            .resume(restart: [yes], respond: [second.respond('bypass')]),
        throwsA(anything),
      );
      expect(runtime.turnCount, 1);
      expect(
        store.get('task/personal/batch-guard')!.value['agent_snapshot_id'],
        pending.snapshotId,
      );
      final done = await ownerAgent
          .chat(snapshotId: pending.snapshotId)
          .resume(restart: [yes, no]);
      expect(done.text, '你好');
      expect(runtime.turnCount, 2);
      expect(
        runtime.lastRestart!.map((p) => p.metadata!['resumed']['approved']),
        [true, false],
      );
    },
  );

  test(
    'reconnect and branch retain a device reply and an empty result without exposing either',
    () async {
      Message batch(bool second) => Message(
        role: Role.model,
        content: [
          ToolRequestPart(
            toolRequest: ToolRequest(
              name: 'manage_notes',
              ref: 'note',
              input: {},
            ),
            metadata: {
              'interrupt': {
                'type': 'note_device_operation',
                'operation': {'action': 'create'},
              },
            },
          ),
          for (final id in ['a', 'b'])
            ToolRequestPart(
              toolRequest: ToolRequest(
                name: 'mcp_mock',
                ref: id,
                input: {'id': id},
              ),
              metadata: {
                'interrupt': {
                  'type': 'mcp_tool_approval',
                  'approval_hash': second && id == 'a' ? 'again' : id,
                },
                if (second && id == 'b') 'pendingOutput': null,
              },
            ),
        ],
      );
      runtime.pendingFirstMessage = batch(false);
      runtime.pendingSecondMessage = batch(true);
      final chat = ownerAgent.chat();
      final first = await chat.send(
        message: userMessage('保存并确认', 'mixed-reconnect'),
      );
      final second = await chat.resume(
        respond: [
          first.interrupts.first.respond({'status': 'saved', 'note_id': 73}),
        ],
        restart: [
          for (final i in first.interrupts.skip(1))
            i.restart({'approved': true, 'approval_hash': i.ref}),
        ],
      );
      expect(second.interrupts.single.ref, 'a');
      expect(jsonEncode(second.message!.toJson()), isNot(contains('note_id')));
      final reopened = ownerAgent.chat(snapshotId: second.snapshotId);
      final waiting = await reopened.send();
      expect(waiting.interrupts.single.ref, 'a');
      expect(runtime.turnCount, 2);
      await expectLater(
        ownerAgent
            .chat(snapshotId: first.snapshotId)
            .resume(
              restart: [
                first.interrupts.last.restart({
                  'approved': true,
                  'approval_hash': 'b',
                }),
              ],
            ),
        throwsA(anything),
      );
      expect(runtime.turnCount, 2);
      final fork = ownerAgent.chat(snapshotId: second.snapshotId);
      await fork.send(message: userMessage('换个问题', 'mixed-branch'));
      final receipts = runtime.lastMessages!
          .where((m) => m.role == Role.tool)
          .single
          .content;
      expect(receipts.map((p) => p.toolResponse?.ref), ['note', 'b']);
      expect(receipts.first.toolResponse!.output['note_id'], 73);
      expect(receipts.last.toolResponse!.output, isNull);
      final done = await reopened.resume(
        restart: [
          waiting.interrupts.single.restart({
            'approved': false,
            'approval_hash': 'again',
          }),
        ],
      );
      expect(done.text, '你好');
      expect(runtime.lastRestart!.single.toolRequest.ref, 'a');
      expect(runtime.lastRespond, isNull);
      final calls = runtime.lastMessages!.last.content;
      expect(calls.first.metadata!['pendingOutput']['note_id'], 73);
      expect(calls.last.metadata!.containsKey('pendingOutput'), isTrue);
    },
  );

  test('note proof requires this device, an active authorized note call, bounded PNG, matching ref and remaining quota',()async{
    const taskId='proof-pending';
    const operation={'action':'create','title':'花','note_template':'diagram',
      'blocks':[{'kind':'figure','figure':'lily','circle':'花药'}]};
    runtime.pendingFirstMessage=Message(role:Role.model,content:[
      ToolRequestPart(toolRequest:ToolRequest(name:'manage_notes',ref:'proof',input:operation),
        metadata:{'interrupt':{'type':'note_device_operation','note_proof':1,'operation':operation}}),
    ]);
    final conversation=ownerAgent.chat();
    final first=await conversation.send(message:Message(role:Role.user,content:[TextPart(text:'做笔记，红圈画出花药')],
      metadata:{'xiaoqi_agent_turn':{'task_id':taskId,'device_note_tools':true,
        'note_editor_protocol':1,'note_canvas_protocol':1}}));
    expect(first.finishReason,AgentFinishReason.interrupted);
    expect(runtime.lastRequest!['note_canvas_protocol'],1);
    final image=base64Encode(File('pi_resources/note_examples/diagram-v1.png').readAsBytesSync());
    final client=HttpClient();
    addTearDown(()=>client.close(force:true));
    Future<int> post({String token=ownerToken,Map<String,dynamic> patch=const {}})async{
      final req=await client.postUrl(Uri.parse('http://127.0.0.1:${server.port}/v1/agent/tasks/$taskId/note-proof'));
      req.headers.set('authorization','Bearer $token');
      req.headers.set('x-xiaoqi-contract',apiContractVersion);
      req.headers.contentType=ContentType.json;
      req.add(utf8.encode(jsonEncode({'ref':'proof','png':image,...patch})));
      final response=await req.close();
      final payload=await utf8.decodeStream(response);
      expect(payload, isNot(contains(image.substring(0,50))));
      return response.statusCode;
    }
    addDevice('second','personal','second-device',account:'owner-device');
    expect(await post(token:otherTenantToken),403);
    expect(await post(token:'second'),403);
    expect(await post(patch:{'ref':'different'}),409);
    expect(await post(patch:{'prompt':'其他指令'}),400);
    expect(await post(patch:{'png':base64Encode([1,2])}),400);
    expect(runtime.proofCalls,0);
    expect(await post(),200);
    expect(await post(patch:{'partial':true}),200);
    expect(await post(),429);
    expect(runtime.proofCalls,2);
    expect(jsonEncode(store.get('task/personal/$taskId')!.value),isNot(contains(image.substring(0,30))));
    await conversation.resume(respond:[first.interrupts.single.respond({'status':'saved'})]);
    expect(await post(),403);
    expect(runtime.proofCalls,2);
  });

  test('app protocol claims a private session even with note tools off',()async{
    const operation={'area':'tasks','action':'pinTask','args':{'id':9,'enabled':true}};
    const taskId='app-private-resume';
    runtime.pendingFirstMessage=Message(role:Role.model,content:[
      ToolRequestPart(
        toolRequest:ToolRequest(name:appActionTool,ref:'pin',input:operation),
        metadata:{'interrupt':{'type':appActionInterrupt,'operation':operation,'version':appActionsVersion}},
      ),
    ]);
    final first=await ownerAgent.chat().send(message:Message(
      role:Role.user,content:[TextPart(text:'置顶英语任务')],
      metadata:{'xiaoqi_agent_turn':{'task_id':taskId,'app_tools_protocol':appActionsVersion}},
    ));
    const taskPath='task/personal/$taskId';
    expect(first.finishReason,AgentFinishReason.interrupted);
    expect(runtime.lastRequest!['app_tools_protocol'],appActionsVersion);
    expect(runtime.lastRequest!['device_note_tools'],isNot(true));
    final account=sha256.convert(utf8.encode('owner-device@example.com')).toString();
    expect(store.get(taskPath)!.value['annotation_account'],account);
    expect(CloudSessionStore(store).annotationSessionOwner('personal',first.sessionId!),account);
    const sharedTenantToken='same-tenant-other-app-account';
    addDevice(sharedTenantToken,'personal','same-tenant-another-user');
    final stranger=remoteAgent<Map<String,dynamic>>(
      url:'http://127.0.0.1:${server.port}/v1/agent/chat',
      headers:()async=>{'authorization':'Bearer $sharedTenantToken','x-xiaoqi-contract':apiContractVersion},
    );
    addTearDown(stranger.close);
    final reply=first.interrupts.single.respond({'status':'updated','id':9});
    for(final client in [otherTenantAgent,stranger]){
      await expectLater(client.chat(snapshotId:first.snapshotId).resume(respond:[reply]),throwsA(anything));
      await expectLater(client.chat(snapshotId:first.snapshotId).send(message:userMessage('换一个任务','stranger-branch')),throwsA(anything));
    }
    expect(runtime.turnCount,1);
    expect(store.get(taskPath)!.value['status'],'waiting_for_user');
    final result=await ownerAgent.chat(snapshotId:first.snapshotId).resume(respond:[reply]);
    expect(result.text,'你好');
    expect(runtime.lastRespond!.single.toolResponse.name,appActionTool);
    expect(runtime.lastRespond!.single.toolResponse.ref,'pin');
    expect(runtime.lastRespond!.single.toolResponse.output,{'status':'updated','id':9});
    expect(store.get(taskPath)!.value['status'],'completed');
    await expectLater(ownerAgent.chat(snapshotId:first.snapshotId).resume(respond:[reply]),throwsA(anything));
    expect(runtime.turnCount,2);
    final next=await ownerAgent.chat(snapshotId:result.snapshotId).send(message:userMessage('分支只读','app-branch'));
    expect(next.sessionId,result.sessionId);
    expect(store.get(taskPath)!.value['status'],'completed');
    expect(store.get('task/personal/app-branch')!.value['annotation_account'],account);
  });

  test('app and note replies stay correlated across a rejected partial batch',()async{
    const tasks={'area':'tasks','action':'listTasks','args':<String,dynamic>{}};
    const note={'action':'read','note_id':5};
    runtime.pendingFirstMessage=Message(role:Role.model,content:[
      ToolRequestPart(toolRequest:ToolRequest(name:appActionTool,ref:'list',input:tasks),
        metadata:{'interrupt':{'type':appActionInterrupt,'operation':tasks,'version':appActionsVersion}}),
      ToolRequestPart(toolRequest:ToolRequest(name:'manage_notes',ref:'read',input:note),
        metadata:{'interrupt':{'type':'note_device_operation','operation':note}}),
    ]);
    final first=await ownerAgent.chat().send(message:Message(
      role:Role.user,content:[TextPart(text:'核对任务与笔记')],
      metadata:{'xiaoqi_agent_turn':{'task_id':'app-mixed-refs','app_tools_protocol':appActionsVersion,
        'device_note_tools':true}},
    ));
    expect(first.interrupts,hasLength(2));
    final app=first.interrupts.first.respond({'status':'ok','items':[]});
    final cancelled=first.interrupts.last.respond({'status':'cancelled'});
    for(final batch in [[app],[cancelled, cancelled],[app,app,cancelled]]){
      await expectLater(ownerAgent.chat(snapshotId:first.snapshotId).resume(respond:batch),throwsA(anything));
      expect(runtime.turnCount,1);
    }
    await ownerAgent.chat(snapshotId:first.snapshotId).resume(respond:[app,cancelled]);
    expect(runtime.turnCount,2);
    expect(runtime.lastRespond!.map((r)=>r.toolResponse.ref),['list','read']);
    expect(runtime.lastRespond!.last.toolResponse.output,{'status':'cancelled'});
  });

  test(
    'a normal signed-in chat resumes a private device note operation',
    () async {
      const taskId = 'device-note-task';
      const otherAccount = 'device-note-other-account';
      addDevice(otherAccount, 'personal', 'device-note-other');
      runtime.pendingFirstMessage = Message(
        role: Role.model,
        content: [
          ToolRequestPart(
            toolRequest: ToolRequest(
              name: 'manage_notes',
              ref: 'note-request',
              input: {'action': 'append', 'note_id': 12},
            ),
            metadata: {
              'interrupt': {
                'type': 'note_device_operation',
                'operation': {'action': 'append', 'note_id': 12},
              },
            },
          ),
        ],
      );
      final chat = ownerAgent.chat();
      final first = await chat.send(
        message: Message(
          role: Role.user,
          content: [TextPart(text: '记一下采购运费')],
          metadata: {
            'xiaoqi_agent_turn': {
              'task_id': taskId,
              'device_note_tools': true,
              'current_turn_text': '记一下采购运费',
            },
          },
        ),
      );
      expect(first.finishReason, AgentFinishReason.interrupted);
      final account = sha256
          .convert(utf8.encode('owner-device@example.com'))
          .toString();
      final task = store.get('task/personal/$taskId')!.value;
      expect(task['status'], 'waiting_for_user');
      expect(task['annotation_account'], account);
      expect(
        CloudSessionStore(
          store,
        ).annotationSessionOwner('personal', first.sessionId!),
        account,
      );

      final other = remoteAgent<Map<String, dynamic>>(
        url: 'http://127.0.0.1:${server.port}/v1/agent/chat',
        headers: () async => {
          'authorization': 'Bearer $otherAccount',
          'x-xiaoqi-contract': apiContractVersion,
        },
      );
      addTearDown(other.close);
      await expectLater(
        other.chat(snapshotId: first.snapshotId).send(),
        throwsA(anything),
      );
      final resumed = await chat.resume(
        respond: [
          first.interrupts.single.respond({'status': 'saved', 'note_id': 12}),
        ],
      );
      expect(resumed.text, '你好');
      expect(store.get('task/personal/$taskId')!.value['status'], 'completed');
      expect(runtime.lastRespond!.single.toolResponse.ref, 'note-request');
      expect(runtime.lastRespond!.single.toolResponse.output, {
        'status': 'saved',
        'note_id': 12,
      });
    },
  );

  test(
    'device note opt-in can claim older chats only for the original account',
    () async {
      const otherToken = 'older-device-note-other';
      addDevice(otherToken, 'personal', 'older-device-note-other');
      final other = remoteAgent<Map<String, dynamic>>(
        url: 'http://127.0.0.1:${server.port}/v1/agent/chat',
        headers: () async => {
          'authorization': 'Bearer $otherToken',
          'x-xiaoqi-contract': apiContractVersion,
        },
      );
      addTearDown(other.close);
      final chat = ownerAgent.chat();
      final initial = await chat.send(
        message: userMessage('先聊采购成本', 'device-note-older-turn'),
      );
      final sessions = CloudSessionStore(store);
      expect(
        sessions.annotationSessionOwner('personal', initial.sessionId!),
        isNull,
      );
      Message optIn(String task) => Message(
        role: Role.user,
        content: [TextPart(text: '继续记采购成本')],
        metadata: {
          'xiaoqi_agent_turn': {'task_id': task, 'device_note_tools': true},
        },
      );
      await expectLater(
        other
            .chat(snapshotId: initial.snapshotId)
            .send(message: optIn('device-note-wrong-owner')),
        throwsA(anything),
      );
      expect(
        sessions.annotationSessionOwner('personal', initial.sessionId!),
        isNull,
      );
      await chat.send(message: optIn('device-note-correct-owner'));
      expect(
        sessions.annotationSessionOwner('personal', initial.sessionId!),
        isNotNull,
      );
    },
  );

  for (final type in [
    'mcp_tool_approval',
    'network_permission',
    'dependency_install_permission',
  ]) {
    test(
      'resume shows the same $type and device request before running either',
      () async {
        const taskId = 'reopen-permissions';
        const domains = ['example.com'];
        final network = type != 'mcp_tool_approval';
        runtime.pendingFirstMessage = Message(
          role: Role.model,
          content: [
            ToolRequestPart(
              toolRequest: ToolRequest(
                name: 'protected',
                ref: 'permission',
                input: {},
              ),
              metadata: {
                'interrupt': {
                  'type': type,
                  'approval_hash': 'first',
                  if (network) 'domains': domains,
                },
              },
            ),
            ToolRequestPart(
              toolRequest: ToolRequest(
                name: 'manage_notes',
                ref: 'note',
                input: {},
              ),
              metadata: {
                'interrupt': {
                  'type': 'note_device_operation',
                  'operation': {'action': 'search'},
                },
              },
            ),
          ],
        );
        final first = await ownerAgent.chat().send(
          message: userMessage('查找例题', taskId),
        );
        const key = 'task/personal/$taskId';
        final stored = store.get(key)!;
        expect(stored.value['status'], 'awaiting_network_permission');
        store.put(key, {
          ...stored.value,
          'status': 'paused',
          'cancel_requested': true,
        }, stored.revision);
        final chat = ownerAgent.chat(snapshotId: first.snapshotId);
        final pending = await chat.send(
          message: Message(
            role: Role.user,
            content: const [],
            metadata: {'xiaoqi_agent_resume': const <String, dynamic>{}},
          ),
        );
        expect(pending.finishReason, AgentFinishReason.interrupted);
        expect(pending.interrupts.map((i) => i.ref), ['permission', 'note']);
        expect(store.get(key)!.value['status'], 'awaiting_network_permission');
        expect(runtime.turnCount, 1);
        final finished = await chat.resume(
          respond: [
            pending.interrupts.last.respond({'status': 'empty'}),
          ],
          restart: [
            pending.interrupts.first.restart({
              'approved': false,
              'approval_hash': 'first',
              if (network) 'domains': domains,
            }),
          ],
        );
        expect(finished.text, '你好');
        expect(runtime.turnCount, 2);
        expect(
          runtime.lastRestart!.single.metadata!['resumed']['approved'],
          false,
        );
        expect(runtime.lastRespond!.single.toolResponse.ref, 'note');
      },
    );
  }

  test(
    'an explicitly reopened device action is still pending until answered',
    () async {
      const taskId = 'reopen-action';
      runtime.pendingFirstMessage = Message(
        role: Role.model,
        content: [
          ToolRequestPart(
            toolRequest: ToolRequest(
              name: 'manage_notes',
              ref: 'pending-note',
              input: {'action': 'append'},
            ),
            metadata: {
              'interrupt': {
                'type': 'note_device_operation',
                'operation': {'action': 'append'},
              },
            },
          ),
        ],
      );
      final first = await ownerAgent.chat().send(
        message: userMessage('记一下', taskId),
      );
      const key = 'task/personal/$taskId';
      final stored = store.get(key)!;
      store.put(key, {
        ...stored.value,
        'status': 'paused',
        'cancel_requested': true,
      }, stored.revision);
      await expectLater(
        ownerAgent.chat().send(message: userMessage('记一下', taskId)),
        throwsA(anything),
      );
      final chat = ownerAgent.chat(snapshotId: first.snapshotId);
      final pending = await chat.send(
        message: Message(
          role: Role.user,
          content: const [],
          metadata: {'xiaoqi_agent_resume': const <String, dynamic>{}},
        ),
      );
      expect(pending.finishReason, AgentFinishReason.interrupted);
      expect(store.get(key)!.value['status'], 'waiting_for_user');
      expect(runtime.turnCount, 1);
      final finished = await chat.resume(
        respond: [
          pending.interrupts.single.respond({'status': 'declined'}),
        ],
      );
      expect(finished.text, '你好');
      expect(runtime.turnCount, 2);
      expect(runtime.lastRespond!.single.toolResponse.ref, 'pending-note');
    },
  );

  test(
    'reopening a pending permission does not execute it and stale approvals stay inert',
    () async {
      runtime.interruptFirstTurn = true;
      final first = await ownerAgent.chat().send(
        message: userMessage('查文档', 'perm-retry'),
      );
      final reopened = ownerAgent.chat(snapshotId: first.snapshotId);
      final waiting = await reopened.send();
      expect(waiting.finishReason, AgentFinishReason.interrupted);
      expect(waiting.interrupts.single.input, first.interrupts.single.input);
      expect(runtime.turnCount, 1);
      final result = await reopened.resume(
        restart: [
          waiting.interrupts.single.restart({
            'authorized_network_domains': ['example.com'],
          }),
        ],
      );
      expect(result.text, '你好');
      expect(runtime.turnCount, 2);
      await expectLater(
        ownerAgent
            .chat(snapshotId: first.snapshotId)
            .resume(
              restart: [
                first.interrupts.single.restart({
                  'authorized_network_domains': ['example.com'],
                }),
              ],
            ),
        throwsA(anything),
      );
      expect(runtime.turnCount, 2);
    },
  );

  test('surfaces a permission interrupt and resumes through Genkit', () async {
    // The API keeps this same runtime instance from setUp.
    runtime.interruptFirstTurn = true;
    final chat = ownerAgent.chat();
    final turn = chat.sendStream(
      message: userMessage('读取 example.com', 'permission-task'),
    );
    await turn.stream.drain<void>();
    final interrupted = await turn.response;
    expect(interrupted.finishReason, AgentFinishReason.interrupted);
    expect(interrupted.interrupts, hasLength(1));
    expect((interrupted.interrupts.single.input as Map)['domains'], [
      'example.com',
    ]);

    final resumed = chat.resumeStream(
      restart: [
        interrupted.interrupts.single.restart({
          'authorized_network_domains': ['example.com'],
        }),
      ],
    );
    await resumed.stream.drain<void>();
    final completed = await resumed.response;
    expect(completed.text, '你好');
    final explanations = (completed.state!['agent_process'] as List)
        .whereType<Map>()
        .where((row) => row['kind'] == 'commentary');
    expect(explanations.single['text'], '我会先查阅文档。');
    expect(
      explanations.single['step_id'],
      (interrupted.state!['agent_process'] as List).first['step_id'],
    );
    expect(runtime.lastRestart, hasLength(1));
    expect(runtime.lastRestart!.single.metadata?['resumed'], {
      'authorized_network_domains': ['example.com'],
    });
  });

  test(
    'accepts ordered, idempotent steering while an agent task is running',
    () async {
      const taskId = 'steering-task';
      const messageId = 'steering-message-1';
      runtime.pauseBeforeReturn = Completer<void>();
      runtime.turnStarted = Completer<void>();
      final chat = ownerAgent.chat();
      final turn = chat.sendStream(message: userMessage('请整理这份资料', taskId));
      final streamDone = turn.stream.drain<void>();
      await runtime.turnStarted!.future;

      Future<(int, Map<String, dynamic>)> postInstruction(
        String content,
      ) async {
        final client = HttpClient();
        try {
          final request = await client.postUrl(
            Uri.parse(
              'http://127.0.0.1:${server.port}/v1/agent/tasks/$taskId/instructions',
            ),
          );
          request.headers
            ..contentType = ContentType.json
            ..set('x-xiaoqi-contract', apiContractVersion)
            ..set(HttpHeaders.authorizationHeader, 'Bearer $ownerToken');
          request.write(
            jsonEncode({
              'message_id': messageId,
              'sequence': 1,
              'content': content,
            }),
          );
          final response = await request.close();
          final body =
              (jsonDecode(await utf8.decoder.bind(response).join()) as Map)
                  .cast<String, dynamic>();
          return (response.statusCode, body);
        } finally {
          client.close(force: true);
        }
      }

      final accepted = await postInstruction('只整理标题和要点');
      expect(accepted.$1, 200);
      expect(accepted.$2['status'], 'received');

      final duplicate = await postInstruction('只整理标题和要点');
      expect(duplicate.$1, 200);
      expect(duplicate.$2['duplicate'], isTrue);

      final conflictingDuplicate = await postInstruction('改成另一条内容');
      expect(conflictingDuplicate.$1, 409);
      expect(
        conflictingDuplicate.$2['error']['code'],
        'steering_message_conflict',
      );

      runtime.pauseBeforeReturn!.complete();
      await streamDone;
      await turn.response;
      final retry = await postInstruction('只整理标题和要点');
      expect(retry.$1, 200);
      expect(retry.$2['duplicate'], isTrue);
      final receipt =
          ((await readTask(taskId))['steering_receipts'] as List).single;
      expect(receipt['message_id'], messageId);
      expect(receipt['status'], 'received');
      expect(receipt['content'], '只整理标题和要点');
      // A second device of the same account can read the task but not
      // the first device's private steering content.
      addDevice(
        'reader-token',
        'personal',
        'reader-device',
        account: 'owner-device',
      );
      final reader = await readTask(taskId, token: 'reader-token');
      expect(
        reader['steering_receipts'].single.containsKey('content'),
        isFalse,
      );
    },
  );

  test('removed network mode endpoint cannot grant script access', () async {
    final client = HttpClient();
    try {
      final request = await client.postUrl(
        Uri.parse(
          'http://127.0.0.1:${server.port}/v1/agent/tasks/old-task/network-mode',
        ),
      );
      request.headers
        ..contentType = ContentType.json
        ..set('x-xiaoqi-contract', apiContractVersion)
        ..set(HttpHeaders.authorizationHeader, 'Bearer $ownerToken');
      request.write(jsonEncode({'mode': 'on'}));
      final response = await request.close();
      await response.drain<void>();
      expect(response.statusCode, 404);
      expect(runtime.disabledNetworkTasks, isEmpty);
    } finally {
      client.close(force: true);
    }
  });

  test(
    'directs late steering to the next turn in the same conversation',
    () async {
      const taskId = 'completed-steering-task';
      final chat = ownerAgent.chat();
      final turn = chat.sendStream(message: userMessage('请总结这段资料', taskId));
      await turn.stream.drain<void>();
      final completed = await turn.response;
      expect(completed.text, '你好');

      final client = HttpClient();
      try {
        final request = await client.postUrl(
          Uri.parse(
            'http://127.0.0.1:${server.port}/v1/agent/tasks/$taskId/instructions',
          ),
        );
        request.headers
          ..contentType = ContentType.json
          ..set('x-xiaoqi-contract', apiContractVersion)
          ..set(HttpHeaders.authorizationHeader, 'Bearer $ownerToken');
        request.write(
          jsonEncode({
            'message_id': 'late-steering-message',
            'sequence': 1,
            'content': '补充说明第二点',
          }),
        );
        final response = await request.close();
        final body =
            (jsonDecode(await utf8.decoder.bind(response).join()) as Map)
                .cast<String, dynamic>();

        expect(response.statusCode, 409);
        final error = body['error'];
        expect(error is Map ? error['message'] : error, contains('下一条消息发送'));
        expect(error['code'], 'task_finished');
      } finally {
        client.close(force: true);
      }
    },
  );
}
