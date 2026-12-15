import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:genkit/genkit.dart';
import 'package:test/test.dart';
import 'package:xiaoqi_genkit_server/src/agent_capability_operations.dart';
import 'package:xiaoqi_genkit_server/src/agent_capability_tools.dart';
import 'package:xiaoqi_genkit_server/src/capability_import_jobs.dart';
import 'package:xiaoqi_genkit_server/src/capability_import_service.dart';
import 'package:xiaoqi_genkit_server/src/capability_installation_state.dart';
import 'package:xiaoqi_genkit_server/src/capability_review.dart';
import 'package:xiaoqi_genkit_server/src/skill_market.dart';
import 'package:xiaoqi_genkit_server/src/code_execution_service.dart';
import 'package:xiaoqi_genkit_server/src/mcp_connection_service.dart';
import 'package:xiaoqi_genkit_server/src/personal_api.dart';
import 'package:xiaoqi_genkit_server/src/personal_tool_service.dart';
import 'package:xiaoqi_genkit_server/src/store.dart';
import 'package:xiaoqi_genkit_server/src/tool_execution.dart';
import 'package:xiaoqi_genkit_server/src/turn_contract.dart';

const endpoint = 'https://club.example/api/excerpts';
const api = {'url': endpoint, 'method': 'POST', 'auth': 'oauth'};
const payload = {
  'group': 'books',
  'quotes': ['one', 'two', 'three'],
};

// Use real request framing and response parsing, directing only the test
// endpoint to the local fixture. Production DNS/TLS are exercised separately.
class _LocalClubClient implements HttpClient {
  _LocalClubClient(this._client, this.port);
  final HttpClient _client;
  final int port;
  @override
  Future<HttpClientRequest> openUrl(String method, Uri uri) {
    if (uri.toString() != endpoint || method != 'POST')
      fail('unexpected destination');
    return _client.openUrl(method, Uri.http('127.0.0.1:$port', uri.path));
  }

  @override
  void close({bool force = false}) => _client.close(force: force);
  @override
  dynamic noSuchMethod(Invocation call) {
    if (call.isSetter) return null;
    return super.noSuchMethod(call);
  }
}

const create = {
  'action': 'create',
  'name': '读书会摘录',
  'description': '把摘录提交给读书会',
  'key': 'book_club',
  'examples': ['把书摘发到指定读书会'],
  'api': api,
  'source': 'def run(data):\n    return data',
  'input': {
    'group': 'demo',
    'quotes': ['example'],
  },
  'expected': {
    'group': 'demo',
    'quotes': ['example'],
  },
};

// Exercise actual Genkit registration, tool calls and interrupts, replacing
// only the offline execution boundary. No arbitrary code is run by the test.
class _Worker implements DockerCodeExecutionService {
  @override
  dynamic noSuchMethod(Invocation call) {
    if (call.memberName != #execute) return super.noSuchMethod(call);
    expect(call.namedArguments[#authorizedDomains], isEmpty);
    final code = call.namedArguments[#code] as String;
    expect(code, startsWith(create['source'] as String));
    expect(code, isNot(contains('issued-access')));
    final b64 = code.split("b64decode('")[1].split("'")[0];
    return Future.value(
      jsonEncode({'value': jsonDecode(utf8.decode(base64Decode(b64)))}),
    );
  }
}

void main() {
  late CloudStore store;
  late McpConnectionService mcp;
  late Future<Map> Function(Map<String, dynamic>, [Map<String, dynamic>?])
  invoke;
  late List<String> sent;
  late bool offline, lost;
  late bool realHttp;
  late CancellationController cancel;
  setUp(() async {
    final dir = await Directory.systemTemp.createTemp('pi-api-');
    store = CloudStore(root: dir.path);
    addTearDown(() async {
      store.close();
      await dir.delete(recursive: true);
    });
    offline = false;
    realHttp = false;
    lost = false;
    sent = [];
    cancel = CancellationController();
    mcp = McpConnectionService(
      store,
      pepper: 'fixture-secret-' * 4,
      publicHost: 'app.example',
      discoverTools: (_) async => fail('must not discover an API with a POST'),
      oauthTransport: (uri, {registration, form, probeBearer = false}) async {
        const issuer = 'https://club.example';
        switch (uri.path) {
          case '/.well-known/oauth-protected-resource/api/excerpts':
            return {
              'resource': endpoint,
              'authorization_servers': [issuer],
            };
          case '/.well-known/oauth-authorization-server':
            return {
              'issuer': issuer,
              'code_challenge_methods_supported': ['S256'],
              'authorization_endpoint': '$issuer/authorize',
              'registration_endpoint': '$issuer/register',
              'token_endpoint': '$issuer/token',
            };
          case '/register':
            return {'client_id': 'application'};
          case '/token':
            expect(form?['resource'], endpoint);
            expect(form?['code_verifier'], isNotEmpty);
            return {'access_token': 'issued-access', 'expires_in': 3600};
        }
        throw const FormatException('Unexpected login request');
      },
    );
    store.put('task/alice/task', {
      'task_id': 'task',
      'status': 'running',
      'events': [],
      'artifacts': [],
    }, null);
    final owner = ToolExecution(
      store,
      'alice',
      'task',
      TurnContract(mode: 'revise', imageLimit: 0),
      requestIdentity: 'submit-excerpts',
    )..bind();
    final ai = Genkit(isDevEnv: false, promptDir: null);
    addTearDown(ai.shutdown);
    AgentCapabilityTools(
      operations: AgentCapabilityOperations(
        store,
        'alice',
        mcp,
        importJobs: CapabilityImportJobs(store, CapabilityImportService(store)),
      ),
      execution: () => owner,
      cancellation: cancel.token,
      authorizeOriginal: (a, b, c) async => true,
      networkAllowed: () => !offline,
      isEnabled: (_) => true,
      scriptsAvailable: true,
      codeExecutor: _Worker(),
      pinnedVersions: const {},
      onEvent: (_) {},
      sendPersonal: (request, credential, token, check) async {
        if (realHttp)
          return PersonalRequest.send(request, credential, token, check);
        check();
        expect(request.target.toString(), endpoint);
        expect(
          credential,
          request.api.auth == 'oauth' ? 'issued-access' : isNull,
        );
        sent.add(request.body);
        if (lost) throw const SocketException('unknown');
        return {
          'ok': true,
          'http_status': 201,
          'response': {'received': 3},
        };
      },
    ).register(ai);
    final action = (await ai.registry.lookupAction(.tool, 'personal_tool'))!;
    invoke = (args, [resumed]) async {
      expect(await action.inputSchema!.validate(args), isEmpty);
      final call = ToolRequestPart(
        toolRequest: ToolRequest(
          name: 'personal_tool',
          ref: 'call',
          input: args,
        ),
        metadata: {if (resumed != null) 'resumed': resumed},
      );
      final response = await runZoned(
        () => action.run(args),
        zoneValues: {ToolRequestPart: call},
      );
      final result = response.result as ToolResult;
      if (result is ToolInterruptResult) return result.data as Map;
      return jsonDecode(result.output) as Map;
    };
  });

  Future<String> login(Map setup) async {
    expect(setup['type'], 'capability_mcp_setup', reason: setup.toString());
    final id = setup['connection']['id'] as String;
    expect(mcp.list('alice'), isEmpty);
    expect((await mcp.selectedForTask('alice', [id])).connections, isEmpty);
    await expectLater(mcp.startLogin('bob', id), throwsStateError);
    final url = Uri.parse(
      (await mcp.startLogin('alice', id))['auth_url'] as String,
    );
    expect(url.queryParameters['code_challenge_method'], 'S256');
    final callback = {
      'state': url.queryParameters['state']!,
      'code': 'synthetic',
    };
    expect(await mcp.oauthCallback(callback), contains('登录成功'));
    expect(await mcp.oauthCallback(callback), contains('过期'));
    final status = await mcp.test('alice', id);
    expect((status['connection'] as Map)['status'], 'ready');
    expect(jsonEncode(status), isNot(contains('issued-access')));
    return id;
  }

  Map<String, dynamic> approval(Map event, {bool approved = true}) {
    expect(event['type'], 'capability_approval', reason: event.toString());
    return {'approved': approved, 'approval_hash': event['approval_hash']};
  }

  Future<Map<String, dynamic>> build({
    bool auth = true,
    bool save = false,
  }) async {
    final result = await invoke({
      ...create,
      'save': save,
      if (!auth) 'api': {...api, 'auth': 'none'},
    });
    expect(
      result['status'],
      save ? 'created' : 'temporary',
      reason: result.toString(),
    );
    expect(result['value']['sent'], false);
    expect(sent, isEmpty);
    return {'action': 'run', 'id': result['id'], 'input': payload};
  }

  test(
    'only one POST reaches the local club after approval and replay',
    () async {
      final club = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => club.close(force: true));
      final received = <Object?>[];
      club.listen((req) async {
        expect(req.method, 'POST');
        expect(req.uri.path, '/api/excerpts');
        expect(
          req.headers.value(HttpHeaders.authorizationHeader),
          'Bearer issued-access',
        );
        expect(req.headers.contentType?.mimeType, 'application/json');
        received.add(jsonDecode(await utf8.decodeStream(req)));
        req.response.statusCode = 201;
        req.response.headers.contentType = ContentType.json;
        req.response.write(jsonEncode({'received': 3}));
        await req.response.close();
      });
      final args = await build();
      await login(await invoke(args));
      final event = await invoke(args);
      expect(received, isEmpty);
      final http = HttpClient();
      realHttp = true;
      await HttpOverrides.runZoned(() async {
        final result = await invoke(args, approval(event));
        expect(result['value']?['http_status'], 201, reason: result.toString());
        expect(result['value']['response'], {'received': 3});
        expect(await invoke(args), result);
      }, createHttpClient: (_) => _LocalClubClient(http, club.port));
      expect(received, [payload]);
    },
  );

  for (final (code, body, status) in [
    (202, {'job': '123'}, 'accepted'),
    (200, {'success': false}, 'rejected'),
    (200, {'ok': false}, 'rejected'),
  ]) {
    test('HTTP $code $body is replayed without counting a success', () async {
      final club = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => club.close(force: true));
      var calls = 0;
      club.listen((req) async {
        calls++;
        await req.drain<void>();
        req.response.statusCode = code;
        req.response.headers.contentType = ContentType.json;
        req.response.write(jsonEncode(body));
        await req.response.close();
      });
      final args = await build(auth: false);
      final event = await invoke(args);
      final http = HttpClient();
      realHttp = true;
      await HttpOverrides.runZoned(() async {
        final result = await invoke(args, approval(event));
        expect(result['status'], status, reason: result.toString());
        expect(result['ok'], isFalse);
        expect(result['response'], body);
        expect(await invoke(args), result);
      }, createHttpClient: (_) => _LocalClubClient(http, club.port));
      expect(calls, 1);
      final tool = store.get('private-tool/alice/${args['id']}')!;
      expect(tool.value['recent_successes'], isEmpty);
    });
  }

  test(
    'trial, OAuth, preview, submit, resume and exact replay never send twice',
    () async {
      final args = await build();
      final id = await login(await invoke(args));
      final event = await invoke(args, {'refresh': true, 'connection_id': id});
      expect(
        event['description'],
        contains(jsonEncode(payload)),
        reason: event.toString(),
      );
      expect(event['source'], 'POST $endpoint');
      expect(sent, isEmpty);
      final result = await invoke(args, approval(event));
      expect(result['value']['response']['received'], 3);
      expect(await invoke(args), result);
      expect(sent, [jsonEncode(payload)]);
      expect(
        jsonEncode(store.get('task/alice/task')!.value),
        isNot(contains('issued-access')),
      );
      expect(
        (await invoke({
          'action': 'find',
          'query': '读书会',
        }))['tools'].first['input_fields'],
        ['group', 'quotes'],
      );
      expect(store.list('cap/alice/'), isEmpty);
    },
  );
  test(
    'a temporary tool can disconnect without being saved or deleted',
    () async {
      final args = await build();
      final id = await login(await invoke(args));
      final before = await invoke(args);
      final disconnect = {'action': 'disconnect', 'id': args['id']};
      final event = await invoke(disconnect);
      expect(event['action_label'], '断开连接');
      expect(
        (await invoke(disconnect, approval(event)))['status'],
        'disconnected',
      );
      await expectLater(mcp.test('alice', id), throwsStateError);
      expect(
        (await invoke(args, approval(before)))['type'],
        'capability_mcp_setup',
      );
      expect(store.list('private-tool/alice/'), hasLength(1));
      expect(sent, isEmpty);
    },
  );
  test(
    'revoked grant cannot be resumed and is hidden from other accounts',
    () async {
      final args = await build(save: true);
      final id = await login(await invoke(args));
      final event = await invoke(args);
      final tool = args['id'] as String;
      final doc = store.get('cap/alice/$tool')!;
      CapabilityInstallationState(
        store,
      ).change('alice', tool, doc.revision, enabled: false);
      expect((await invoke(args, approval(event)))['ok'], false);
      await expectLater(mcp.test('alice', id), throwsStateError);
      expect(sent, isEmpty);
    },
  );
  test(
    'changed body requires a new approval and a declined operation stays declined',
    () async {
      final args = await build(auth: false);
      final event = await invoke(args);
      final changed = await invoke({
        ...args,
        'input': {...payload, 'group': 'other'},
      }, approval(event));
      expect(changed['approval_hash'], isNot(event['approval_hash']));
      expect(
        (await invoke(args, approval(event, approved: false)))['status'],
        'declined',
      );
      expect((await invoke(args))['status'], 'declined');
      expect(sent, isEmpty);
    },
  );
  test(
    'unknown outcomes cannot be replayed even with reordered keys',
    () async {
      final args = await build(auth: false);
      lost = true;
      final event = await invoke(args);
      expect((await invoke(args, approval(event)))['ok'], false);
      lost = false;
      final value = await invoke({
        ...args,
        'input': {'quotes': payload['quotes'], 'group': 'books'},
      });
      expect(value['error'], contains('不能重复提交'), reason: value.toString());
      expect(sent, hasLength(1));
    },
  );
  test(
    'offline, cancelled login and noninteractive runs never dispatch',
    () async {
      final args = await build();
      offline = true;
      expect((await invoke(args))['ok'], false);
      offline = false;
      expect(
        (await invoke(args, {'setup_cancelled': true}))['status'],
        'cancelled',
      );
      final service = PersonalToolService(
        store,
        'alice',
        'offline',
        (_, data) async => data,
        () {},
      );
      await expectLater(service.apply(args, save: false), throwsStateError);
      expect(sent, isEmpty);
    },
  );
  test(
    'publishing a tool carries the reviewed API definition, not its grant',
    () async {
      final args = await build(save: true);
      await login(await invoke(args));
      final review = CapabilityReview(store);
      final id = args['id'] as String;
      final preview = review.submit('alice', id, {'preview': true});
      expect(preview['preview']['api'], api);
      expect(jsonEncode(preview), isNot(contains('issued-access')));
      final digest = preview['digest'] as String;
      expect(
        review.submit('alice', id, {
          'digest': digest,
          'confirm_original': true,
        })['status'],
        'pending_review',
      );
      review.decide(digest, {'decision': 'approve'});
      final market = SkillMarket(store);
      final pub = market.publicationsFor('bob').single;
      final copy = market.install('bob', pub.value['id'], pub.revision);
      expect(copy.value['tool_descriptor']['api'], api);
      expect(store.list('personal-api/bob/'), isEmpty);
      expect(mcp.list('bob'), isEmpty);
      expect(sent, isEmpty);
    },
  );

  test('endpoint, method, JSON output, secrets and preview boundaries', () {
    expect(
      PersonalRequest.decodeResponse(
        '{"authorization_servers":["https://club.example"]}',
      ),
      {
        'authorization_servers': ['https://club.example'],
      },
    );
    expect(
      () => PersonalRequest.decodeResponse(
        '{"authorization_servers":["issued-access"]}',
        bearerToken: 'issued-access',
      ),
      throwsFormatException,
    );
    for (final address in [
      'https://localhost/path',
      'http://club.example',
      'https://127.0.0.1',
      'https://user@club.example/',
      'https://club.example/path?key=value',
      'https://a.local/path',
      'https://club.example/%2fpath',
    ]) {
      expect(
        () => PersonalApi.parse({...api, 'url': address}),
        throwsFormatException,
      );
    }
    expect(
      () => PersonalApi.parse({...api, 'headers': {}}),
      throwsFormatException,
    );
    expect(
      () => PersonalApi.parse({...api, 'method': 'CONNECT'}),
      throwsFormatException,
    );
    final spec = PersonalApi.parse({...api, 'method': 'GET'});
    expect(spec.prepare({'q': 'a & b'}).target.queryParameters, {'q': 'a & b'});
    for (final body in [
      {'q': 'x' * 900},
      {
        'q': {'q': 'x'},
      },
      {'access_token': 'private'},
      {'q': '\u202e'},
    ]) {
      expect(() => spec.prepare(body), throwsFormatException);
    }
  });
}
