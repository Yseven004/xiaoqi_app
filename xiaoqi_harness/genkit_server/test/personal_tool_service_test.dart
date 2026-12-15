import 'dart:convert';
import 'dart:io';

import 'package:genkit/genkit.dart';
import 'package:xiaoqi_genkit_server/src/code_execution_service.dart';
import 'package:test/test.dart';
import 'package:xiaoqi_genkit_server/src/agent_capability_operations.dart';
import 'package:xiaoqi_genkit_server/src/agent_capability_tools.dart';
import 'package:xiaoqi_genkit_server/src/capability_import_jobs.dart';
import 'package:xiaoqi_genkit_server/src/capability_import_service.dart';
import 'package:xiaoqi_genkit_server/src/tool_execution.dart';
import 'package:xiaoqi_genkit_server/src/turn_contract.dart';
import 'package:xiaoqi_genkit_server/src/personal_tool_service.dart';
import 'package:xiaoqi_genkit_server/src/store.dart';
import 'package:xiaoqi_genkit_server/src/skill_market.dart';
import 'package:xiaoqi_genkit_server/src/capability_review.dart';
import 'package:xiaoqi_genkit_server/src/mcp_tool_result.dart';
import 'package:xiaoqi_genkit_server/src/mcp_connection_service.dart';
import 'package:xiaoqi_genkit_server/src/selected_skills.dart';

void main() {
  late Directory root;
  late CloudStore store;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('pi-workshop-');
    store = CloudStore(root: root.path);
  });
  tearDown(() async {
    store.close();
    await root.delete(recursive: true);
  });
  PersonalToolService service(
    String task, {
    String tenant = 'alice',
    Map<String, String> pinned = const {},
  }) => PersonalToolService(
    store,
    tenant,
    task,
    (source, input) async =>
        (input['n'] as int) * (source.endsWith('3') ? 3 : 2),
    () {},
    pinned: pinned,
  );
  const request = {
    'action': 'create',
    'name': '倍数',
    'description': '按给出的数字求倍数',
    'key': 'multiple',
    'source': 'def run(data):\n    return data["n"] * 2',
    'input': {'n': 3},
    'expected': 6,
    'examples': ['算出 3 的两倍'],
  };

  test(
    'scheduled internal MCP sends only the authorized calculation, no shared task output',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final secret = 'runner-test-' * 4;
      final received = <Map>[];
      server.listen((request) async {
        expect(request.uri.path, '/v1/scheduled-compute');
        expect(request.headers.value('authorization'), 'Bearer $secret');
        final data = jsonDecode(await utf8.decodeStream(request)) as Map;
        received.add(data);
        expect(data.keys.toSet(), {'code', 'task_id'});
        expect(data['task_id'], matches(RegExp(r'^[a-f0-9]{64}$')));
        expect(data['code'], startsWith('def run(data):'));
        request.response.write(
          jsonEncode({
            'ok': true,
            'stdout': jsonEncode({'value': 123}),
          }),
        );
        await request.response.close();
      });
      final cancel = CancellationController();
      final runner = InternalMcp.scheduled(
        store,
        'alice',
        'offline',
        cancel.token,
        () {},
        environment: {
          'SANDBOX_RUNNER_URL': 'http://127.0.0.1:${server.port}',
          'SANDBOX_RUNNER_TOKEN': secret,
        },
      );
      final result = await runner(request['source'] as String, {'n': 3});
      expect(result, 123);
      expect(store.list('task/'), isEmpty);
      expect(store.list('cap/'), isEmpty);
      expect(received, hasLength(1));
      cancel.cancel();
      await expectLater(
        runner(request['source'] as String, {'n': 3}),
        throwsA(anything),
      );
      expect(received, hasLength(1));
    },
  );

  test(
    'unpromoted programs expire even on direct use, explicit retention uses one copy',
    () async {
      final created = await service('t1').apply(request, save: false);
      final id = created['id'];
      final doc = store.get('private-tool/alice/$id')!;
      store.put('private-tool/alice/$id', {
        ...doc.value,
        'expires_at': '2020-01-01T00:00:00Z',
      }, doc.revision);
      final run = {
        'action': 'run',
        'id': id,
        'input': {'n': 4},
      };
      await expectLater(
        service('t2').apply(run, save: false),
        throwsStateError,
      );
      await service('t3').apply(request, save: false);
      await service('t4').apply(run, save: true);
      expect(store.list('private-tool/alice/'), isEmpty);
      expect(store.list('cap/alice/'), hasLength(1));
    },
  );

  test(
    'an in-flight authorized immutable version survives a concurrent upgrade',
    () async {
      final created = await service('start').apply(request, save: true);
      final id = created['id'] as String;
      final v = created['version_id'] as String;
      final bound = PersonalToolService(
        store,
        'alice',
        'first',
        (source, input) async {
          await service('second').apply({
            ...request,
            'action': 'update',
            'id': id,
            'version_id': v,
            'source': 'def run(data):\n    return data["n"] * 3',
            'expected': 9,
          }, save: true);
          return 6;
        },
        () {},
        pinned: {id: v},
      );
      final value = await bound.apply({
        'action': 'run',
        'id': id,
        'input': {'n': 3},
      }, save: false);
      expect(value['version_id'], v);
      expect(store.get('cap/alice/$id')!.value['current_version_id'], isNot(v));
    },
  );

  test(
    'Genkit MCP reaches Python via execution protocol with no network or task materials',
    () async {
      const task = 'count';
      store.put('task/alice/$task', {
        'task_id': task,
        'status': 'running',
        'events': [],
        'artifacts': [],
      }, null);
      final worker = File('${root.path}/worker.py');
      // The fixture accepts exactly the test program, never arbitrary code.
      final expected = base64Encode(
        utf8.encode(
          '''def run(data):
    return data["n"] * 2
import json,base64
print(json.dumps({'value': run(json.loads(base64.b64decode('eyJuIjozfQ==')))},allow_nan=False))''',
        ),
      );
      worker.writeAsStringSync('''
import sys,base64,json,subprocess
request=json.loads(sys.stdin.readline())
fixture=base64.b64decode('$expected')
if request["code"].encode()!=fixture or request["authorized_domains"] or request["materials"] or request["skill_files"] or "network_token" in request:
    sys.exit(1)
print(json.dumps({"type":"sandbox_started","sandbox_id":"test-python"}),flush=True)
result=subprocess.check_output([sys.executable,'-I','-S','-'],input=fixture,timeout=5)
print(json.dumps({"type":"result","ok":True,"stdout":result.decode(),"stderr":"","artifacts":[],"cleanup_pending":False}),flush=True)
''');
      final executor = DockerCodeExecutionService(
        store,
        workerPath: worker.path,
        pythonExecutable:
            Platform.environment['XIAOQI_TEST_PYTHON'] ??
            (Platform.isWindows ? 'python' : 'python3'),
      );
      final runner = InternalMcp.sandbox(
        executor,
        'alice',
        task,
        CancellationController().token,
        () {},
      );
      expect(await runner(request['source']! as String, {'n': 3}), 6);
      final owner = ToolExecution(
        store,
        'alice',
        task,
        TurnContract(mode: 'revise', imageLimit: 0),
        requestIdentity: 'workshop-test',
      )..bind();
      final ai = Genkit(isDevEnv: false, promptDir: null);
      addTearDown(ai.shutdown);
      var approved = false;
      AgentCapabilityTools(
        operations: AgentCapabilityOperations(
          store,
          'alice',
          McpConnectionService(store),
          importJobs: CapabilityImportJobs(
            store,
            CapabilityImportService(store),
          ),
        ),
        execution: () => owner,
        cancellation: CancellationController().token,
        authorizeOriginal: (action, name, reason) async => approved,
        networkAllowed: () => false,
        isEnabled: (_) => true,
        scriptsAvailable: true,
        codeExecutor: executor,
        pinnedVersions: const {},
        onEvent: (_) {},
      ).register(ai);
      final tool = (await ai.registry.lookupAction(.tool, 'personal_tool'))!;
      Future<Map> invoke(Map<String, dynamic> args) async {
        expect(await tool.inputSchema!.validate(args), isEmpty);
        return jsonDecode(
              ((await tool.run(args)).result as ToolResult<String>).output,
            )
            as Map;
      }

      const query = {'action': 'find', 'query': '倍数'};
      expect((await invoke(query))['tools'], isEmpty);
      final command = {...request, 'save': true};
      expect((await invoke(command))['status'], 'needs_confirmation');
      expect(store.list('cap/alice/'), isEmpty);
      approved = true;
      final result = await invoke(command);
      expect(result['value'], 6, reason: result.toString());
      expect(result['status'], 'created');
      expect(await invoke(command), result);
      expect((await invoke(query))['tools'], hasLength(1));
      final rerun = await invoke({
        'action': 'run',
        'id': result['id'],
        'input': {'n': 3},
      });
      expect(rerun['value'], 6, reason: rerun.toString());
      expect(store.list('cap/alice/'), hasLength(1));
    },
  );

  test(
    'real Genkit MCP discovery and dispatch, temporary reuse only counts distinct successful tasks',
    () async {
      final result = await service('t1').apply(request, save: false);
      expect(result['value'], 6);
      expect(result['status'], 'temporary');
      final id = result['id'];
      expect(service('t2', tenant: 'bob').search(''), isEmpty);
      expect(store.list('cap/alice/'), isEmpty);
      expect(
        (await service('t2').apply(request, save: false))['status'],
        'reuse',
      );
      final run = {
        'action': 'run',
        'id': id,
        'input': {'n': 7},
      };
      for (final t in ['t1', 't2', 't2']) {
        expect(
          (await service(t).apply(run, save: false))['status'],
          'temporary',
        );
      }
      final promoted = await service('t3').apply(run, save: false);
      expect(promoted['status'], 'promoted');
      expect(store.list('private-tool/alice/'), isEmpty);
      expect(store.list('cap/alice/'), hasLength(1));
      expect(
        SelectedSkills(store, 'alice', [], discover: true).entries,
        hasLength(1),
      );
      expect(store.list('skill-market/'), isEmpty);
      expect((await service('t4').apply(run, save: false))['value'], 14);
      await expectLater(
        service('t4', tenant: 'bob').apply(run, save: false),
        throwsStateError,
      );
    },
  );
  test('trial, old and failed runs cannot turn into long-term value', () async {
    final created = await service('trial').apply(request, save: false);
    final id = created['id'] as String;
    final args = {
      'action': 'run',
      'id': id,
      'input': {'n': 4},
    };
    final key = 'private-tool/alice/$id';
    expect(store.get(key)!.value['recent_successes'], isEmpty);
    await service('first').apply(args, save: false);
    await service('second').apply(args, save: false);
    expect(store.get(key)!.value['recent_successes'], hasLength(2));
    final failing = PersonalToolService(
      store,
      'alice',
      'bad',
      (_, _) async => null,
      () {},
    );
    await expectLater(failing.apply(args, save: false), throwsFormatException);
    expect(store.get(key)!.value['recent_successes'], isEmpty);
    final doc = store.get(key)!;
    store.put(key, {
      ...doc.value,
      'recent_successes': {
        'previous': '2020-01-01T00:00:00Z',
        'old': '2020-01-02T00:00:00Z',
      },
    }, doc.revision);
    expect(
      (await service('third').apply(args, save: false))['status'],
      'temporary',
    );
    expect(store.get(key)!.value['recent_successes'], hasLength(1));
    expect(store.list('cap/alice/'), isEmpty);
  });

  test(
    'late matches, approximate queries and similar permanent alternatives',
    () async {
      store.writeTransaction(() {
        for (var i = 0; i < 1000; i++) {
          final id = 'item-$i';
          store.put('cap/alice/$id', {
            'id': id,
            'internal_mcp': true,
            'name': '工具$i',
            'description': '常规操作',
            'versions': [
              {'icon': 'z' * 2048},
            ],
          }, null);
        }
      });
      final first = await service('trial').apply({
        ...request,
        'name': '阅读书摘统计',
        'description': '整理阅读书摘并计算条目数量',
      }, save: false);
      await service('real').apply({
        ...request,
        'key': 'reading_counter',
        'source': 'def run(data):\n    return 2 * data["n"]',
        'name': '阅读书摘统计器',
        'description': '整理阅读书摘并计算条目数量和字数',
      }, save: true);
      final search = service('lookup').search('阅读书摘统计器');
      expect(search.first['name'], '阅读书摘统计器');
      expect(search.first.containsKey('versions'), isFalse);
      expect(service('lookup').search('阅读书摘数量'), isNotEmpty);
      expect(service('lookup').search('工具999').first['id'], 'item-999');
      expect(service('lookup').search('工具').length, 24);
      for (final task in ['use1', 'use2', 'use3']) {
        final result = await service(task).apply({
          'action': 'run',
          'id': first['id'],
          'input': {'n': 5},
        }, save: false);
        expect(result['status'], 'temporary');
      }
    },
  );

  test(
    'a failed trial never replaces the working version and in-flight runs use their pinned version',
    () async {
      final created = await service('t1').apply(request, save: true);
      final id = created['id'] as String;
      final version = created['version_id'] as String;
      final update = {
        ...request,
        'action': 'update',
        'id': id,
        'version_id': version,
        'source': 'def run(data):\n    return data["n"] * 3',
      };
      await expectLater(
        service('t2').apply(update, save: true),
        throwsStateError,
      );
      expect(store.get('cap/alice/$id')!.value['current_version_id'], version);
      final changed = await service(
        't3',
      ).apply({...update, 'expected': 9}, save: true);
      expect(changed['previous_version_id'], version);
      final run = {
        'action': 'run',
        'id': id,
        'input': {'n': 7},
      };
      expect((await service('t4').apply(run, save: false))['value'], 21);
      expect(
        (await service(
          't1',
          pinned: {id: version},
        ).apply(run, save: false))['value'],
        14,
      );
      final current = store.get('cap/alice/$id')!;
      store.put('cap/alice/$id', {
        ...current.value,
        'enabled': false,
      }, current.revision);
      await expectLater(
        service('t5').apply(request, save: false),
        throwsStateError,
      );
      await expectLater(
        service('t1', pinned: {id: version}).apply(run, save: false),
        throwsStateError,
      );
    },
  );
  test(
    'review binds preview to version, sandbox code goes to review and contains no account grants',
    () async {
      final result = await service('t1').apply(request, save: true);
      final id = result['id'];
      final review = CapabilityReview(store);
      final preview = review.submit('alice', id, {'preview': true});
      final digest = preview['digest'];
      expect(
        () => review.submit('bob', id, {'preview': true}),
        throwsFormatException,
      );
      expect(
        () => review.submit('alice', id, {
          'digest': 'old',
          'confirm_original': true,
        }),
        throwsA(isA<RevisionConflict>()),
      );
      expect(
        review.submit('alice', id, {
          'digest': digest,
          'confirm_original': true,
        })['status'],
        'pending_review',
      );
      expect(store.list('skill-market/'), isEmpty);
      expect(review.pending(), hasLength(1));
      expect(
        review.decide(digest, {'decision': 'approve'})['status'],
        'published',
      );
      expect(review.pending(), isEmpty);
      final market = SkillMarket(store);
      final entry = market.publicationsFor('bob').single;
      final installed = market.install(
        'bob',
        entry.value['id'],
        entry.revision,
      );
      expect(installed.value['origin'], 'market');
      expect(
        (await service('b', tenant: 'bob').apply({
          'action': 'run',
          'id': installed.value['id'],
          'input': {'n': 5},
        }, save: false))['value'],
        10,
      );
    },
  );
  test(
    'market and review lists do not lose older pages or future private fields',
    () async {
      final result = await service('t1').apply(request, save: true);
      final id = result['id'];
      final doc = store.get('cap/alice/$id')!;
      final value = doc.value;
      value['future_private_field'] = 'user-only';
      value['versions'][0]['skill_description'] = 'user-only';
      store.put('cap/alice/$id', value, doc.revision);
      final review = CapabilityReview(store);
      final digest = review.submit('alice', id, {'preview': true})['digest'];
      store.writeTransaction(() {
        for (int i = 0; i < 520; i++) {
          store.put('market-review/!$i', {'status': 'rejected'}, null);
          store.put('skill-market/extra-$i', {'id': 'extra-$i'}, null);
        }
      });
      review.submit('alice', id, {'digest': digest, 'confirm_original': true});
      expect(review.pending().single['digest'], digest);
      review.decide(digest, {'decision': 'approve'});
      final market = SkillMarket(store);
      expect(market.publications.length, 521);
      final public = market.publications.singleWhere(
        (item) => item.value['record'] != null,
      );
      expect(jsonEncode(public.value), isNot(contains('user-only')));
    },
  );

  test(
    'review blocks credentials, unsafe names and disguised executable files',
    () {
      for (final files in <Map<String, List<int>>>[
        {'docs/../.env': []},
        {'folder/\u202efile.txt': []},
        {'private.key': []},
        {
          'sample.md': [0x7f, 0x45, 0x4c, 0x46, 0x00],
        },
        {'README.md': utf8.encode('client_secret=' + ('a' * 30))},
      ]) {
        expect(() => CapabilityReview.check(files), throwsFormatException);
      }
    },
  );
  test(
    'late skill match is found without changing explicit version bindings',
    () {
      store.putImmutable('fixture/basic', {
        'SKILL.md': utf8.encode('---\nname: a\ndescription: A\n---\nRun'),
      });
      store.writeTransaction(() {
        for (var i = 0; i < 530; i++) {
          final id = 'item-${i.toString().padLeft(4, '0')}';
          store.put('cap/alice/$id', {
            'id': id,
            'kind': 'skill',
            'name': i == 529 ? '阅读笔记归档器' : id,
            'enabled': true,
            'versions': [
              {'id': 'one', 'artifact_key': 'fixture/basic'},
            ],
            'current_version_id': 'one',
          }, null);
        }
      });
      final selected = SelectedSkills(
        store,
        'alice',
        [],
        discover: true,
        query: '用阅读笔记归档器整理',
      );
      expect(selected.entries.values.first['parent_id'], 'item-0529');
      expect(selected.entries, hasLength(128));
    },
  );
  test(
    'private file checks reject credentials without reflecting the value',
    () {
      expect(
        () => CapabilityReview.check({'a/.env': utf8.encode('test')}),
        throwsFormatException,
      );
      expect(
        () => CapabilityReview.check({
          'SKILL.md': utf8.encode('api_key=' + ('Z' * 36)),
        }),
        throwsFormatException,
      );
      expect(
        CapabilityReview.check({'SKILL.md': utf8.encode('整理当前已选摘录。')}),
        isEmpty,
      );
    },
  );
  test(
    'retired catalog entry stays unavailable without affecting custom connections',
    () async {
      final service = McpConnectionService(store);
      final ids = service.catalog().map((entry) => entry.id);
      expect(ids, contains('github-repositories-readonly'));
      expect(ids, isNot(contains('feishu')));
      await expectLater(
        service.install('alice', 'feishu'),
        throwsFormatException,
      );
      const custom = {
        'id': 'custom',
        'name': '飞书',
        'url': 'https://custom.example/mcp',
        'status': 'ready',
        'enabled': true,
      };
      store.put('mcp/alice/old', {
        ...custom,
        'id': 'old',
        'catalog_id': 'feishu',
      }, null);
      store.put('mcp/alice/custom', custom, null);
      expect(service.list('alice').single['id'], 'custom');
      expect((await service.discoverable('alice')).single.id, 'custom');
      expect(service.currentAuthorizationRevision('alice', 'old'), isNull);
      await expectLater(service.selected('alice', ['old']), throwsStateError);
      await expectLater(service.startLogin('alice', 'old'), throwsStateError);
      expect(service.list('bob'), isEmpty);
    },
  );
  test(
    'bound aggregate tool content and retain remainder as a tenant task artifact',
    () {
      store.put('task/alice/task', {'id': 'task'}, null);
      final result = McpToolResultAdapter(store, 'alice', 'task').normalize({
        'content': List.generate(
          64,
          (i) => {'type': 'text', 'text': '资料' * 2000},
        ),
      });
      expect(jsonEncode(result).length, lessThan(17500));
      expect(result['artifacts'], hasLength(1));
      expect(store.get('task/bob/task'), isNull);
    },
  );
}
