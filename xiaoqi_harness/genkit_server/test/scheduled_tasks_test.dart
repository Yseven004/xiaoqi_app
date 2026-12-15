import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:genkit/genkit.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';
import 'package:xiaoqi_genkit_server/src/agent_runtime.dart';
import 'package:xiaoqi_genkit_server/src/api.dart';
import 'package:xiaoqi_genkit_server/src/builtin_capability_skills.dart';
import 'package:xiaoqi_genkit_server/src/image_service.dart';
import 'package:xiaoqi_genkit_server/src/personal_tool_service.dart';
import 'package:xiaoqi_genkit_server/src/release.dart';
import 'package:xiaoqi_genkit_server/src/scheduled_agent.dart';
import 'package:xiaoqi_genkit_server/src/scheduled_artifacts.dart';
import 'package:xiaoqi_genkit_server/src/scheduled_tasks.dart';
import 'package:xiaoqi_genkit_server/src/store.dart';
import 'support/mcp_runtime_fixture.dart' show FixtureMcpConnections;

class _Agent extends ScheduledAgent {
  _Agent(super.store, {super.scheduledProgram});
  final effects = <String>[];
  final reports = <List<String>>[];
  Completer<void>? entered, release;
  bool uncertain = false;
  ScheduleMap? mcp;
  ScheduleMap? modelInput;
  @override
  Future<void> validateAction(String tenant, ScheduleMap action) async {
    if (action['binding'] != 'trusted') throw const FormatException();
  }

  @override
  Future<String> generate(
    String tenant,
    String account,
    ScheduleMap job,
    List<String> sources,
    int due,
    CancellationToken token,
    ScheduledArtifacts artifacts,
    void Function() check,
  ) async {
    reports.add(sources);
    entered?.complete();
    if (release != null) await release!.future;
    token.throwIfCancelled();
    check();
    if (mcp case final data?) modelInput = artifacts.normalize(data);
    return 'PRIVATE-REPORT-BODY';
  }

  @override
  Future<void> perform(
    String tenant,
    ScheduleMap action,
    String identity,
    String report,
    void Function() check,
  ) async {
    check();
    effects.add(identity);
    if (uncertain) throw const SocketException('unknown');
  }
}

void main() {
  late Directory dir;
  late CloudStore store;
  late ScheduledTaskService service;
  late _Agent agent;
  late DateTime now;
  late bool active;
  final due = DateTime.utc(2026, 12, 14, 1).millisecondsSinceEpoch;
  const grant = {'id': 'a1234567890123456789012345678901', 'revision': 1};
  const base = {
    ...grant,
    'reasoning': 'high',
    'instruction': '整理笔记',
    'rule': {
      'day': '2026-12-14',
      'minute': 540,
      'weekday': 1,
      'repeat': 'daily',
      'zone': 480,
    },
    'sources': ['读书笔记'],
  };
  const ext = {
    ...base,
    'action': {
      'connection': 'approved',
      'label': '发送到读书会',
      'tool': 'send',
      'binding': 'trusted',
      'arguments': {'target': 'reading', 'content': '{{报告}}'},
    },
  };
  Future<Response> call(
    String op,
    Map body, {
    String tenant = 't1',
    String? account = 'a1',
  }) => service.handle(
    Request(
      'POST',
      Uri.parse('http://localhost/v1/scheduled-tasks/$op'),
      body: jsonEncode(body),
    ),
    op,
    tenant: tenant,
    account: account,
    deviceKey: 'session',
  );
  Future<ScheduleMap> success(String op, Map body) async {
    final r = await call(op, body);
    final payload = jsonDecode(await r.readAsString());
    expect(r.statusCode, 200, reason: payload.toString());
    return payload;
  }

  setUp(() {
    now = DateTime.utc(2026, 12, 14);
    active = true;
    dir = Directory.systemTemp.createTempSync('pi-schedule-test-');
    store = CloudStore(root: dir.path);
    agent = _Agent(store);
    service = ScheduledTaskService(
      store,
      sessionActive: (_, _, _) => active,
      agent: agent,
      clock: () => now,
    );
  });
  tearDown(() {
    store.close();
    dir.deleteSync(recursive: true);
  });

  const calculation = {
    'action': 'create',
    'name': '求两倍',
    'description': '输入 n 返回两倍',
    'key': 'times_two',
    'source': 'def run(data):\n    return data["n"] * 2',
    'input': {'n': 6},
    'expected': 12,
  };
  Future<Object?> timesTwo(String source, ScheduleMap input) async =>
      (input['n'] as int) * 2;
  Future<String> installInternal() async {
    final result = await PersonalToolService(
      store,
      't1',
      'install',
      timesTwo,
      () {},
    ).apply(calculation, save: true);
    expect(result['status'], 'created');
    return result['id'] as String;
  }

  test(
    'personal MCP is hidden and blocked for unavailable runner, disabled add-on or an unsigned wrapper',
    () async {
      final id = await installInternal();
      final spec = {...base, 'skill_id': id};
      now = DateTime.utc(2026, 12, 14, 1);
      if (!InternalMcp.scheduledAvailable) {
        expect((await success('options', {}))['skills'], isEmpty);
        expect((await call('save', spec)).statusCode, 422);
        final blocked = await call('run', {...spec, 'due': due, 'sources': []});
        expect(blocked.statusCode, 422);
        expect(await blocked.readAsString(), contains('暂不支持定时运行'));
        expect(agent.reports, isEmpty);
      }
      agent = _Agent(store, scheduledProgram: timesTwo);
      service = ScheduledTaskService(
        store,
        sessionActive: (_, _, _) => true,
        agent: agent,
        clock: () => now,
      );
      expect((await success('options', {}))['skills'].single['id'], id);
      final settings = BuiltinSkillPreferences(store, 't1', 'a1');
      settings.setEnabled('create-skill', false);
      expect((await success('options', {}))['skills'], isEmpty);
      final disabled = await call('run', {...spec, 'due': due, 'sources': []});
      expect(disabled.statusCode, 422);
      expect(await disabled.readAsString(), contains('已停用'));
      expect(agent.reports, isEmpty);
      settings.setEnabled('create-skill', true);
      final doc = store.get('cap/t1/$id')!;
      store.put(
        'cap/t1/$id',
        {...doc.value}..remove('internal_mcp'),
        doc.revision,
      );
      expect((await success('options', {}))['skills'], isEmpty);
      expect(
        (await call('run', {...spec, 'due': due, 'sources': []})).statusCode,
        422,
      );
      expect(agent.reports, isEmpty);
      expect(store.list('schedule/'), isEmpty);
    },
  );

  test(
    'cloud action rechecks account permission before running personal MCP',
    () async {
      final id = await installInternal();
      agent = _Agent(store, scheduledProgram: timesTwo);
      service = ScheduledTaskService(
        store,
        sessionActive: (_, _, _) => true,
        agent: agent,
        clock: () => now,
      );
      await success('save', {...ext, 'sources': [], 'skill_id': id});
      BuiltinSkillPreferences(
        store,
        't1',
        'a1',
      ).setEnabled('create-skill', false);
      now = DateTime.utc(2026, 12, 14, 1);
      await service.tick();
      expect(agent.effects, isEmpty);
      expect(agent.reports, isEmpty);
      final status = await success('status', {...grant, 'after': 0});
      expect(status['events'].single['success'], isFalse);
      expect(status['events'].single['message'], contains('已停用'));
    },
  );

  test(
    'Genkit calls only the bound internal MCP; skipped calls fail closed, no cloud results',
    () async {
      final id = await installInternal();
      final model = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => model.close(force: true));
      var invoke = true, forge = false;
      final requests = <Map>[], calls = <Map>[];
      model.listen((request) async {
        final data = jsonDecode(await utf8.decoder.bind(request).join()) as Map;
        requests.add(data);
        final streaming = data['stream'] == true;
        final useTool =
            invoke &&
            !(data['messages'] as List).any((m) => m['role'] == 'tool');
        final message = {
          'role': 'assistant',
          if (useTool)
            'tool_calls': [
              {
                'index': 0,
                'id': 'compute-1',
                'type': 'function',
                'function': {
                  'name': 'personal_tool',
                  'arguments': jsonEncode({
                    if (forge) 'id': 'other-id',
                    if (forge) 'action': 'create',
                    'input': {'n': 421},
                  }),
                },
              },
            ]
          else
            'content': '本期私有答案',
        };
        final response = jsonEncode({
          'id': 'response',
          'model': 'deepseek-flash',
          'object': streaming ? 'chat.completion.chunk' : 'chat.completion',
          'created': 1,
          'choices': [
            {
              'index': 0,
              'finish_reason': useTool ? 'tool_calls' : 'stop',
              if (streaming) 'delta': message else 'message': message,
            },
          ],
        });
        request.response.headers.contentType = streaming
            ? ContentType('text', 'event-stream', charset: 'utf-8')
            : ContentType.json;
        request.response.write(
          streaming ? 'data: $response\n\ndata: [DONE]\n\n' : response,
        );
        await request.response.close();
      });
      service = ScheduledTaskService(
        store,
        sessionActive: (_, _, _) => true,
        clock: () => now,
        agent: ScheduledAgent(
          store,
          environment: {
            'DEEPSEEK_API_KEY': 'unit-test-only',
            'DEEPSEEK_BASE_URL': 'http://127.0.0.1:${model.port}/v1',
          },
          scheduledProgram: (source, input) async {
            calls.add({'source': source, 'input': input});
            if (calls.length == 1) {
              final version = store
                  .get('cap/t1/$id')!
                  .value['current_version_id'];
              await PersonalToolService(
                store,
                't1',
                'edit',
                (_, input) async => (input['n'] as int) * 3,
                () {},
              ).apply({
                ...calculation,
                'action': 'update',
                'id': id,
                'version_id': version,
                'source': 'def run(data):\n    return data["n"] * 3',
                'expected': 18,
              }, save: true);
            }
            return (input['n'] as int) * (source.endsWith('3') ? 3 : 2);
          },
        ),
      );
      now = DateTime.utc(2026, 12, 14, 1);
      final query = {
        ...base,
        'sources': [],
        'instruction': '求 421 的两倍',
        'skill_id': id,
        'due': due,
      };
      final output = await success('run', query);
      expect(output['content'], '本期私有答案');
      expect(requests, hasLength(2));
      expect(
        requests.first['tools'].single['function']['name'],
        'personal_tool',
      );
      expect(
        jsonEncode(requests.first),
        isNot(contains('使用 personal_tool 的 find')),
      );
      expect(jsonEncode(requests.last['messages']), contains('842'));
      expect(calls.single, {
        'source': calculation['source'],
        'input': {'n': 421},
      });
      now = now.add(const Duration(days: 1));
      await success('run', {...query, 'due': now.millisecondsSinceEpoch});
      expect(jsonEncode(requests.last['messages']), contains('1263'));
      expect(calls.last['source'], endsWith('3'));
      forge = true;
      now = now.add(const Duration(days: 1));
      final invalid = await call('run', {
        ...query,
        'due': now.millisecondsSinceEpoch,
      });
      expect(invalid.statusCode, isNot(200));
      expect(calls, hasLength(2));
      forge = false;
      invoke = false;
      now = now.add(const Duration(days: 1));
      final skipped = await call('run', {
        ...query,
        'due': now.millisecondsSinceEpoch,
      });
      expect(skipped.statusCode, 422);
      expect(await skipped.readAsString(), contains('未成功调用'));
      expect(calls, hasLength(2));
      expect(store.list('task/'), isEmpty);
      expect(store.list('schedule/'), isEmpty);
      expect(
        jsonEncode(store.list('').map((e) => e.$2.value).toList()),
        isNot(contains('本期私有答案')),
      );
    },
  );

  test(
    'API route requires the current contract and device, isolates same-tenant account sources',
    () async {
      final api = XiaoqiApi(
        store,
        GenkitXiaoqiAgentRuntime(store, ImageService(store, apiKey: '')),
      );
      String key(String token) =>
          'device/${sha256.convert(utf8.encode(token))}';
      for (final token in ['one', 'two']) {
        store.put(key(token), {
          'tenant_id': 'personal',
          'device_id': token,
          'auth_method': 'email',
          'account_email': '$token@example.test',
          'revoked_at': null,
        }, null);
      }
      Future<Response> post(
        String action,
        Map body, {
        String token = 'one',
        bool contract = true,
      }) => api.router.call(
        Request(
          'POST',
          Uri.parse('http://localhost/v1/scheduled-tasks/$action'),
          headers: {
            'content-type': 'application/json',
            'authorization': 'Bearer $token',
            if (contract) 'x-xiaoqi-contract': apiContractVersion,
          },
          body: jsonEncode(body),
        ),
      );
      try {
        expect((await post('save', base, contract: false)).statusCode, 426);
        expect((await post('save', base, token: 'unknown')).statusCode, 401);
        expect((await post('save', base)).statusCode, 200);
        final payload = {
          ...grant,
          'materials': ['本次授权的笔记'],
        };
        expect((await post('sync', payload, token: 'two')).statusCode, 403);
        final r = await post('sync', payload);
        expect(r.statusCode, 200);
        expect(r.headers['cache-control'], 'no-store');
        expect(
          (await post('revoke', {...grant, 'revision': 2})).statusCode,
          200,
        );
        expect(store.list('schedule/source/'), isEmpty);
        final doc = store.get(key('one'))!;
        store.put(key('one'), {...doc.value, 'revoked_at': 42}, doc.revision);
        expect((await post('save', {...base, 'revision': 3})).statusCode, 401);
      } finally {
        await api.close();
      }
    },
  );

  test(
    'the real Genkit agent uses one transient turn and the selected model setting',
    () async {
      final model = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => model.close(force: true));
      final requests = <Map>[];
      model.listen((request) async {
        final json = jsonDecode(await utf8.decoder.bind(request).join()) as Map;
        requests.add(json);
        final streaming = json['stream'] == true;
        final response = jsonEncode({
          'id': 'test-response',
          'object': streaming ? 'chat.completion.chunk' : 'chat.completion',
          'model': 'deepseek-flash',
          'created': 1,
          'choices': [
            {
              'index': 0,
              'finish_reason': 'stop',
              if (streaming)
                'delta': {'role': 'assistant', 'content': '握手成功'}
              else
                'message': {'role': 'assistant', 'content': '握手成功'},
            },
          ],
        });
        request.response.headers.contentType = streaming
            ? ContentType('text', 'event-stream', charset: 'utf-8')
            : ContentType.json;
        request.response.write(
          streaming ? 'data: $response\n\ndata: [DONE]\n\n' : response,
        );
        await request.response.close();
      });
      service = ScheduledTaskService(
        store,
        sessionActive: (_, _, _) => true,
        clock: () => now,
        agent: ScheduledAgent(
          store,
          environment: {
            'DEEPSEEK_API_KEY': 'unit-test-only',
            'DEEPSEEK_BASE_URL': 'http://127.0.0.1:${model.port}/v1',
          },
        ),
      );
      now = DateTime.utc(2026, 12, 14, 1);
      final result = await success('run', {...base, 'sources': [], 'due': due});
      expect(result['content'], '握手成功');
      expect(requests.single['reasoning_effort'], 'high');
      expect(jsonEncode(requests.single['messages']), contains('整理笔记'));
      expect(store.list(''), isEmpty);
      for (final id in ['v1', 'v2']) {
        store.putImmutable('packages/$id', {
          'SKILL.md': utf8.encode(
            '---\nname: digest\ndescription: weekly digest\n---\nSELECTED-$id',
          ),
        });
      }
      const key = 'cap/t1/digest';
      for (final id in ['v1', 'v2', 'v1']) {
        store.put(key, {
          'id': 'digest',
          'kind': 'skill',
          'enabled': true,
          'name': '阅读摘要',
          'description': 'weekly digest',
          'current_version_id': id,
          'versions': [
            for (final v in ['v1', 'v2'])
              {'id': v, 'artifact_key': 'packages/$v'},
          ],
        }, store.get(key)?.revision);
        now = now.add(const Duration(days: 1));
        await success('run', {
          ...base,
          'sources': [],
          'due': now.millisecondsSinceEpoch,
          'skill_id': 'digest',
        });
        final messages = jsonEncode(requests.last['messages']);
        expect(messages, contains('SELECTED-$id'));
        expect(
          messages,
          isNot(contains(id == 'v1' ? 'SELECTED-v2' : 'SELECTED-v1')),
        );
      }
      final enabled = store.get(key)!;
      store.put(key, {...enabled.value, 'enabled': false}, enabled.revision);
      now = now.add(const Duration(days: 1));
      expect(
        (await call('run', {
          ...base,
          'sources': [],
          'due': now.millisecondsSinceEpoch,
          'skill_id': 'digest',
        })).statusCode,
        isNot(200),
      );
      expect(requests.length, 4);
      expect(store.list('task/'), isEmpty);
    },
  );
  test(
    'real MCP call preserves approved target and journals only the receipt',
    () async {
      final rpc = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => rpc.close(force: true));
      final calls = <Map>[];
      final connections = FixtureMcpConnections(
        store,
        rpc.port,
        userAuthorized: true,
        generatedContent: true,
      );
      final schema = connections
          .catalog()
          .first
          .userActions['make_card']!
          .inputSchema;
      var changed = false;
      rpc.listen((request) async {
        if (request.method != 'POST') {
          request.response.statusCode = 405;
          await request.response.close();
          return;
        }
        final payload = jsonDecode(await utf8.decoder.bind(request).join());
        if (payload['id'] == null) {
          request.response.statusCode = 202;
          await request.response.close();
          return;
        }
        if (payload['method'] == 'tools/call')
          calls.add(payload['params']['arguments'] as Map);
        final result = switch (payload['method']) {
          'initialize' => {
            'protocolVersion': '2025-11-25',
            'capabilities': {'tools': {}},
            'serverInfo': {'name': 'fixture', 'version': '1'},
          },
          'tools/list' => {
            'tools': [
              {
                'name': 'make_card',
                'description': 'fixture',
                'inputSchema': {
                  ...schema,
                  if (changed) 'description': 'modified',
                },
              },
            ],
          },
          'tools/call' => {
            'content': [
              {'type': 'text', 'text': 'CONFIDENTIAL-UPSTREAM'},
            ],
          },
          'ping' => <String, dynamic>{},
          _ => null,
        };
        request.response.headers.contentType = ContentType.json;
        request.response.write(
          jsonEncode({
            'jsonrpc': '2.0',
            'id': payload['id'],
            if (result == null)
              'error': {'code': -32601, 'message': 'Method not found'}
            else
              'result': result,
          }),
        );
        await request.response.close();
      });
      store.put('mcp/t1/library', {
        'id': 'library',
        'name': 'Library',
        'status': 'ready',
        'url': 'https://example.com/mcp',
        'catalog_id': 'fixture',
      }, null);
      await connections.test('t1', 'library');
      final real = ScheduledAgent(store, connections: connections);
      final options = await real.options('t1', account: 'a1');
      final selected = options['actions'].single as ScheduleMap;
      final action = {
        ...selected,
        'arguments': {'destination': 'club', 'content': '{{报告}}'},
      };
      await real.validateAction('t1', action);
      await expectLater(
        real.validateAction('t1', {
          ...selected,
          'arguments': {'destination': '{{报告}}', 'content': 'hello'},
        }),
        throwsFormatException,
      );
      await real.perform('t1', action, 'slot', 'PRIVATE-BODY', () {});
      await real.perform('t1', action, 'slot', 'PRIVATE-BODY', () {});
      expect(calls.single, {'destination': 'club', 'content': 'PRIVATE-BODY'});
      final stored = jsonEncode(
        store.list('task/').map((e) => e.$2.value).toList(),
      );
      expect(stored, isNot(contains('PRIVATE-BODY')));
      expect(stored, isNot(contains('CONFIDENTIAL-UPSTREAM')));
      changed = true;
      await expectLater(
        real.perform('t1', action, 'changed', 'PRIVATE-BODY', () {}),
        throwsFormatException,
      );
      expect(calls.length, 1);
    },
  );
  test('an invalid replacement stops the old authorized target', () async {
    await success('save', {...ext, 'sources': []});
    final invalid = await call('save', {
      ...ext,
      'revision': 2,
      'sources': [],
      'action': {'binding': 'changed'},
    });
    expect(invalid.statusCode, 400);
    now = DateTime.utc(2026, 12, 14, 1);
    await service.tick();
    expect(agent.effects, isEmpty);
    expect((await call('save', {...ext, 'sources': []})).statusCode, 409);
    await success('save', {...ext, 'revision': 2, 'sources': []});
  });
  test('a device-requested report creates no server documents', () async {
    await service.tick();
    expect(agent.reports, isEmpty);
    now = DateTime.utc(2026, 12, 14, 1);
    final data = await success('run', {...base, 'sources': [], 'due': due});
    expect(data['content'], 'PRIVATE-REPORT-BODY');
    expect(store.list(''), isEmpty);
    expect(
      (await call('run', {
        ...base,
        'sources': [],
        'due': due,
      }, account: null)).statusCode,
      401,
    );
    expect(
      (await call('run', {...base, 'sources': [], 'due': due - 10})).statusCode,
      400,
    );
  });

  test(
    'direct image delivery requires the exact grant, claims once and leaves no image or prompt',
    () async {
      final image = base64Encode([137, 80, 78, 71, 1, 2, 3]);
      var calls = 0;
      final provider = ImageService(
        store,
        apiKey: 'test-only',
        client: MockClient((req) async {
          calls++;
          expect(jsonDecode(req.body)['prompt'], '小猫看海');
          return http.Response(
            jsonEncode({
              'data': [
                {'b64_json': image},
              ],
            }),
            200,
          );
        }),
      );
      service = ScheduledTaskService(
        store,
        sessionActive: (_, _, _) => true,
        agent: ScheduledAgent(store, images: provider),
        clock: () => now,
      );
      final spec = {
        ...base,
        'generate_image': true,
        'instruction': '小猫看海',
        'sources': [],
      };
      expect((await call('run', {...spec, 'due': due})).statusCode, 400);
      await success('save', spec);
      now = DateTime.utc(2026, 12, 14, 1);
      await service.tick();
      expect(calls, 0);
      expect(
        (await call('run', {
          ...spec,
          'instruction': '改成小狗',
          'due': due,
        })).statusCode,
        403,
      );
      expect(
        (await call('run', {...spec, 'due': due}, account: 'other')).statusCode,
        403,
      );
      final payload = await success('run', {...spec, 'due': due});
      expect(payload['artifacts'].single['data'], image);
      expect(payload['artifacts'].single['media_type'], 'image/png');
      expect((await call('run', {...spec, 'due': due})).statusCode, 409);
      expect(store.list('task/'), isEmpty);
      final stored = jsonEncode(store.list('').map((e) => e.$2.value).toList());
      expect(stored, isNot(contains('小猫看海')));
      expect(stored, isNot(contains(image)));
      expect(
        dir
            .listSync(recursive: true)
            .whereType<File>()
            .any((f) => f.path.contains('artifacts')),
        isFalse,
      );
      final forbidden = {...spec, 'instruction': '不要生成图片', 'revision': 2};
      await success('save', forbidden);
      expect((await call('run', {...forbidden, 'due': due})).statusCode, 422);
      await success('revoke', {...grant, 'revision': 3});
      expect((await call('run', {...forbidden, 'due': due})).statusCode, 403);
      expect(
        (await call('save', {
          ...spec,
          'revision': 4,
          'action': ext['action'],
        })).statusCode,
        400,
      );
      expect(calls, 1);
    },
  );

  test(
    'MCP binary and structured copies travel with the response only',
    () async {
      final payload = base64Encode(
        utf8.encode('ATTACHMENT-NEVER-SENT-TO-MODEL'),
      );
      final image = {'mimeType': 'image/png', 'data': payload, 'type': 'image'};
      agent.mcp = {
        'content': [
          image,
          {'type': 'text', 'text': jsonEncode(image)},
          {
            'type': 'resource',
            'resource': {'uri': 'file:///notes.txt', 'text': '本期文本'},
          },
          {
            'type': 'resource',
            'resource': {'mimeType': 'application/pdf', 'blob': payload},
          },
          {
            'type': 'resource_link',
            'uri': 'https://invalid.test/private?a=secret',
          },
        ],
        'structuredContent': {'image': image, 'count': 1},
      };
      now = DateTime.utc(2026, 12, 14, 1);
      final data = await success('run', {...base, 'sources': [], 'due': due});
      final files = data['artifacts'] as List;
      expect(files.length, 3);
      expect(files[0]['data'], payload);
      expect(utf8.decode(base64Decode(files[1]['data'])), '本期文本');
      expect(files[2]['media_type'], 'application/pdf');
      final input = jsonEncode(agent.modelInput);
      expect(input, isNot(contains(payload)));
      expect(input, isNot(contains('a=secret')));
      expect(input, contains('本期文本'));
      expect(store.list(''), isEmpty);
      expect(
        dir
            .listSync(recursive: true)
            .whereType<File>()
            .any((f) => f.path.contains('artifacts')),
        isFalse,
      );
      agent.mcp = {
        'content': [
          {
            'type': 'image',
            'data': 'a' * (12 * 1024 * 1024),
            'mimeType': 'image/png',
          },
        ],
      };
      final result = await call('run', {...base, 'sources': [], 'due': due});
      expect(result.statusCode, 422);
      expect(await result.readAsString(), contains('8 MB'));
      expect(store.list(''), isEmpty);
    },
  );

  test(
    'the same account cannot start concurrent generations or receive after logout',
    () async {
      agent.entered = Completer<void>();
      agent.release = Completer<void>();
      now = DateTime.utc(2026, 12, 14, 1);
      final body = {...base, 'sources': [], 'due': due};
      final first = call('run', body);
      await agent.entered!.future;
      expect((await call('run', body)).statusCode, 429);
      active = false;
      agent.release!.complete();
      expect((await first).statusCode, 403);
      expect(agent.reports.length, 1);
      expect(store.list(''), isEmpty);
    },
  );

  test(
    'source grant bound to owner and intended task; revoke deletes copy and rejects stale upload',
    () async {
      await success('save', base);
      now = DateTime.utc(2026, 12, 14, 1);
      final waiting = await call('run', {...base, 'due': due});
      expect(waiting.statusCode, 409);
      expect(jsonDecode(await waiting.readAsString())['waiting'], isTrue);
      final sync = {
        ...grant,
        'materials': ['SOURCE'],
      };
      expect((await call('sync', sync, tenant: 't2')).statusCode, 403);
      expect((await call('sync', sync, account: 'a2')).statusCode, 403);
      final stamp = await success('sync', sync);
      expect(
        (await call('run', {
          ...base,
          'due': due,
          'instruction': 'changed',
        })).statusCode,
        403,
      );
      now = DateTime.utc(2026, 12, 14, 5);
      final reply = await success('run', {...base, 'due': due});
      expect(reply['synced'], stamp['synced']);
      expect(agent.reports.single, ['SOURCE']);
      expect(
        jsonEncode(store.list('').map((e) => e.$2.value).toList()),
        isNot(contains('PRIVATE-REPORT-BODY')),
      );
      await success('revoke', {...grant, 'revision': 2});
      expect(store.list('schedule/source/'), isEmpty);
      expect((await call('save', base)).statusCode, 409);
      expect((await call('sync', sync)).statusCode, 403);
      expect((await call('run', {...base, 'due': due})).statusCode, 403);
    },
  );

  test(
    'external actions wait for first sync and only host receipts are stored',
    () async {
      await success('save', ext);
      now = DateTime.utc(2026, 12, 14, 1);
      await service.tick();
      expect(agent.effects, isEmpty);
      expect(
        (await success('status', {...grant, 'after': 0}))['status'],
        '等待首次同步',
      );
      await success('sync', {
        ...grant,
        'materials': ['source'],
      });
      await Future.wait([service.tick(), service.tick()]);
      await service.tick();
      expect(agent.effects.length, 1);
      final status = await success('status', {...grant, 'after': 0});
      expect(status['events'].single['success'], isTrue);
      expect(
        jsonEncode(store.list('').map((e) => e.$2.value).toList()),
        isNot(contains('PRIVATE-REPORT-BODY')),
      );
      expect(
        (await success('status', {...grant, 'after': due}))['events'],
        isEmpty,
      );
      expect((await call('run', {...ext, 'due': due})).statusCode, 400);
    },
  );

  test(
    'one scan drains due tasks across owners and pages exactly once',
    () async {
      for (var i = 0; i < 33; i++) {
        final result = await call('save', {
          ...ext,
          'id': i.toRadixString(16).padLeft(32, '0'),
          'sources': [],
        }, account: 'reader-${i % 6}');
        expect(result.statusCode, 200);
      }
      now = DateTime.utc(2026, 12, 14, 1);
      await service.tick();
      expect(agent.effects.toSet(), hasLength(33));
      await service.tick();
      expect(agent.effects, hasLength(33));
    },
  );

  test('a queued action cannot restore a revoked grant', () async {
    agent.entered = Completer<void>();
    agent.release = Completer<void>();
    const second = 'b1234567890123456789012345678901';
    for (final id in [grant['id'], second]) {
      await success('save', {...ext, 'id': id, 'sources': []});
    }
    now = DateTime.utc(2026, 12, 14, 1);
    final run = service.tick();
    await agent.entered!.future;
    await success('revoke', {'id': second, 'revision': 2});
    agent.release!.complete();
    await run;
    expect(agent.effects, hasLength(1));
    expect(agent.reports, hasLength(1));
    expect(store.list('schedule/active/'), hasLength(1));
  });

  test(
    'revoking an in-flight generation prevents the external action',
    () async {
      agent.entered = Completer<void>();
      agent.release = Completer<void>();
      await success('save', {...ext, 'sources': []});
      now = DateTime.utc(2026, 12, 14, 1);
      final run = service.tick();
      await agent.entered!.future;
      await success('revoke', {...grant, 'revision': 2});
      agent.release!.complete();
      await run;
      expect(agent.effects, isEmpty);
      expect(store.list('schedule/active/'), isEmpty);
    },
  );

  test(
    'an unknown result is not re-sent, even after restarting the worker',
    () async {
      agent.uncertain = true;
      await success('save', {...ext, 'sources': []});
      now = DateTime.utc(2026, 12, 14, 1);
      await service.tick();
      service = ScheduledTaskService(
        store,
        sessionActive: (_, _, _) => active,
        agent: agent,
        clock: () => now,
      );
      await service.tick();
      expect(agent.effects.length, 1);
      final data = await success('status', {...grant, 'after': 0});
      expect(data['events'].single['success'], isFalse);
      active = false;
      now = DateTime.utc(2026, 12, 15, 1);
      await service.tick();
      expect(agent.effects.length, 1);
      expect((await call('status', {...grant, 'after': 0})).statusCode, 401);
    },
  );

  test('malformed data and untrusted action bindings are refused', () async {
    expect(
      (await call('save', {
        ...ext,
        'action': {'binding': 'forged'},
      })).statusCode,
      400,
    );
    expect((await call('save', {...ext, 'id': '../someone'})).statusCode, 400);
    expect((await call('save', {...ext, 'rule': {}})).statusCode, 400);
    expect(store.list(''), isEmpty);
  });
}
