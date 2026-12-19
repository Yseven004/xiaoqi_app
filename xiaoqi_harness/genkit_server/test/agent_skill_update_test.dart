import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:genkit/genkit.dart';
import 'package:shelf/shelf.dart' as shelf;
import 'package:test/test.dart';
import 'package:xiaoqi_genkit_server/src/agent_capability_operations.dart';
import 'package:xiaoqi_genkit_server/src/agent_capability_tools.dart';
import 'package:xiaoqi_genkit_server/src/agent_runtime.dart';
import 'package:xiaoqi_genkit_server/src/agent_skill_authoring.dart';
import 'package:xiaoqi_genkit_server/src/api.dart';
import 'package:xiaoqi_genkit_server/src/capability_import_jobs.dart';
import 'package:xiaoqi_genkit_server/src/capability_import_service.dart';
import 'package:xiaoqi_genkit_server/src/code_execution_service.dart';
import 'package:xiaoqi_genkit_server/src/mcp_connection_service.dart';
import 'package:xiaoqi_genkit_server/src/release.dart';
import 'package:xiaoqi_genkit_server/src/selected_skills.dart';
import 'package:xiaoqi_genkit_server/src/store.dart';
import 'package:xiaoqi_genkit_server/src/task_text_files.dart';
import 'package:xiaoqi_genkit_server/src/personal_icon.dart';
import 'package:xiaoqi_genkit_server/src/tool_execution.dart';
import 'package:xiaoqi_genkit_server/src/turn_contract.dart';

class _NoModel implements XiaoqiAgentRuntime {
  @override
  Future<String> run({
    required String tenantId,
    required String taskId,
    required Map<String, dynamic> request,
    required void Function(String) onDelta,
    required CancellationToken cancellation,
    void Function()? onImageGenerationStarted,
  }) async => throw StateError('Switching versions must not invoke a model');
}

void main() {
  late Directory directory;
  late CloudStore store;
  late AgentSkillAuthoring author;
  late Map<String, dynamic> original;
  late String id;
  const first =
      '---\nname: exam-cards\ndescription: Study cards\n---\nMake a card.';
  const next = '$first\nAdd a quiz. [参考](references/examples.md)';
  const examples = ['把生词做成卡片', '给每张卡片出一道题', '根据例子整理复习卡'];
  const paths = {'SKILL.md': 'body', 'references/examples.md': 'sample'};

  void prepare(String task, String source, {String status = 'running'}) {
    Map<String, dynamic> stage(String file, String text) {
      final bytes = utf8.encode(text);
      final key = 'tenants/alice/tasks/$task/artifacts/$file';
      store.putTaskBlob(key, bytes);
      return {
        'id': file,
        'object_key': key,
        'size': bytes.length,
        'sha256': sha256.convert(bytes).toString(),
      };
    }

    store.put('task/alice/$task', {
      'status': status,
      'artifacts': [stage('body', source), stage('sample', 'Example $task')],
    }, null);
  }

  setUp(() {
    directory = Directory.systemTemp.createTempSync('pi-skill-update-');
    store = CloudStore(root: directory.path);
    author = AgentSkillAuthoring(store);
    prepare('before', first);
    original = author.save(
      tenantId: 'alice',
      taskId: 'before',
      operationId: 'create',
      displayName: '复习卡',
      description: '整理复习卡',
      promptExample: '做张复习卡',
      files: paths,
    );
    id = original['id'] as String;
    prepare('after', next);
  });
  tearDown(() {
    store.close();
    directory.deleteSync(recursive: true);
  });

  StoredDocument saved() => store.get('cap/alice/$id')!;
  test(
    'owned icon accepts the exact SVG and undo checks the saved revision',
    () async {
      final owner = ToolExecution(
        store,
        'alice',
        'after',
        TurnContract(mode: 'revise', imageLimit: 0),
        requestIdentity: 'icon',
      )..bind();
      const svg =
          '<svg viewBox="0 0 128 128" xmlns="http://www.w3.org/2000/svg"><text x="12" y="24">?</text></svg>';
      final result = await TaskTextFiles(owner).write('icon-D.svg', svg);
      final artifact = result['artifact'];
      expect(artifact['media_type'], 'image/svg+xml');
      final originalVersion = saved().value['current_version_id'];
      PersonalIcon prepare(String artifactId) => PersonalIcon.prepare(
        owner,
        saved(),
        const [],
        undo: false,
        artifactId: artifactId,
      );
      expect(() => prepare('before/body'), throwsFormatException);
      final changed = prepare(artifact['id']);
      changed.save();
      expect(
        saved().value['presentation']['icon_data'],
        endsWith(base64Encode(utf8.encode(svg))),
      );
      expect(saved().value['current_version_id'], originalVersion);
      expect(changed.save, throwsA(isA<RevisionConflict>()));
      PersonalIcon.prepare(owner, saved(), const [], undo: true).save();
      expect(saved().value['presentation']['icon_data'], '');
      expect(
        () => PersonalIcon.prepare(owner, saved(), const [], undo: true),
        throwsFormatException,
      );
      final bad = await TaskTextFiles(
        owner,
      ).write('script.svg', '<svg><script/></svg>');
      expect(() => prepare(bad['artifact']['id']), throwsFormatException);
      expect(store.list('skill-market/'), isEmpty);
    },
  );
  Map<String, dynamic> update({
    String task = 'after',
    String version = 'agent-v1',
    bool enabled = true,
    int? revision,
    List<String> prompts = examples,
    Map<String, String> files = paths,
  }) => author.save(
    tenantId: 'alice',
    taskId: task,
    operationId: 'modify-$task',
    displayName: '复习卡与测验',
    description: '整理带测验的复习卡',
    promptExample: examples.first,
    files: files,
    examples: prompts,
    targetId: id,
    versionId: version,
    expectedRevision: revision,
    enabled: enabled,
  );

  test(
    'registered tool authorizes the original skill, replays once and restores through /version',
    () async {
      final pinned = SelectedSkills(store, 'alice', [], discover: true);
      final owner = ToolExecution(
        store,
        'alice',
        'after',
        TurnContract(mode: 'revise', imageLimit: 0),
        requestIdentity: 'update-turn',
      )..bind();
      var approved = false;
      final requests = <(String, String?)>[];
      final ai = Genkit(isDevEnv: false, promptDir: null);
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
        authorizeOriginal: (action, name, reason) async {
          requests.add((action, name));
          return approved;
        },
        networkAllowed: () => false,
        isEnabled: (_) => true,
        scriptsAvailable: false,
        codeExecutor: DockerCodeExecutionService(store),
        pinnedVersions: const {},
        onEvent: (_) {},
      ).register(ai);
      final tool = (await ai.registry.lookupAction(
        .tool,
        'save_private_skill',
      ))!;
      final args = <String, dynamic>{
        'target_id': id,
        'version_id': original['version_id'],
        'display_name': '复习卡与测验',
        'description': '整理带测验的复习卡',
        'prompt_example': examples.first,
        'examples': examples,
        'files': paths,
      };
      expect(await tool.inputSchema!.validate(args), isEmpty);
      Future<Map> invoke() async =>
          jsonDecode(
                ((await tool.run(args)).result as ToolResult<String>).output,
              )
              as Map;
      expect((await invoke())['status'], 'draft_only');
      expect(saved().revision, 1);
      approved = true;
      final result = await invoke();
      expect(result['status'], 'enabled', reason: '$result');
      expect(result['id'], id);
      expect(result['previous_version_id'], original['version_id']);
      expect(result['version_id'], isNot(original['version_id']));
      expect(await invoke(), result);
      expect(requests, [('update', '复习卡'), ('update', '复习卡')]);
      expect(saved().revision, 2);
      expect(saved().value['versions'], hasLength(2));
      expect(saved().value['presentation']['examples'], examples);
      expect(store.list('cap/alice/'), hasLength(1));
      expect(store.list('skill-market/'), isEmpty);
      final active = SelectedSkills(store, 'alice', [], discover: true);
      expect(
        utf8.decode(pinned.files(pinned.entries.values.single)['SKILL.md']!),
        first,
      );
      expect(
        utf8.decode(active.files(active.entries.values.single)['SKILL.md']!),
        next,
      );
      expect(
        utf8.decode(
          active.files(active.entries.values.single)['references/examples.md']!,
        ),
        'Example after',
      );
      store.put('device/${sha256.convert(utf8.encode('alice'))}', {
        'tenant_id': 'alice',
        'device_id': 'test-device',
        'auth_method': 'email',
        'account_email': 'owner@example.com',
        'revoked_at': null,
      }, null);
      final api = XiaoqiApi(
        store,
        _NoModel(),
        officialCatalogRefresher: (_) async => {'updated_count': 0},
      );
      final response = await api.router.call(
        shelf.Request(
          'POST',
          Uri.parse('http://localhost/v1/capabilities/$id/version'),
          headers: {
            'authorization': 'Bearer alice',
            'x-xiaoqi-contract': apiContractVersion,
            'content-type': 'application/json',
          },
          body: jsonEncode({
            'version_id': original['version_id'],
            'expected_revision': 2,
          }),
        ),
      );
      expect(response.statusCode, 200, reason: await response.readAsString());
      expect(saved().value['current_version_id'], original['version_id']);
      expect(saved().value['presentation']['title'], '复习卡');
      expect(saved().value['presentation']['examples'], ['做张复习卡']);
      expect(author.receiptForTask('alice', 'before'), original);
      expect(author.receiptForTask('alice', 'after'), result);
      expect(
        utf8.decode(active.files(active.entries.values.single)['SKILL.md']!),
        next,
      );
      expect(await invoke(), result);
      expect(saved().revision, 3);
    },
  );

  test(
    'a retry heals a missed task receipt without staging files or replacing history',
    () {
      final receipt = update();
      final task = store.get('task/alice/after')!;
      store.put('task/alice/after', {'status': 'running'}, task.revision);
      expect(update(revision: 1), receipt);
      expect(saved().revision, 2);
      expect(author.receiptForTask('alice', 'before'), original);
      expect(author.receiptForTask('alice', 'after'), receipt);
      expect(() => update(prompts: ['其他请求']), throwsA(isA<RevisionConflict>()));
      prepare('race', next);
      expect(() => update(task: 'race'), throwsA(isA<RevisionConflict>()));
      expect(saved().revision, 2);
    },
  );

  test(
    'updates fail closed on permission, identity, resource and setup changes',
    () {
      prepare(
        'access',
        first.replaceFirst('description:', 'allowed-tools: Bash\ndescription:'),
      );
      prepare('rename', first.replaceFirst('exam-cards', 'other'));
      prepare('paused', next, status: 'paused');
      expect(() => update(task: 'access'), throwsFormatException);
      expect(() => update(task: 'rename'), throwsFormatException);
      expect(() => update(task: 'paused'), throwsStateError);
      expect(() => update(enabled: false), throwsFormatException);
      expect(
        () => update(files: {...paths, 'scripts/start.py': 'sample'}),
        throwsFormatException,
      );
      expect(() => update(files: {'SKILL.md': 'body'}), throwsFormatException);
      expect(() => update(prompts: ['同一条', '同一条']), throwsFormatException);
      expect(() => update(revision: 2), throwsA(isA<RevisionConflict>()));
      expect(saved().revision, 1);
      expect(author.receiptForTask('alice', 'after'), isNull);
    },
  );

  test(
    'foreign, imported, deleted and disabled targets never gain permissions',
    () {
      final prior = saved().value;
      for (final change in [
        {'owner_tenant': 'bob'},
        {'origin': 'market'},
        {'origin': 'github'},
        {'deleted_at': 'deleted'},
        {'kind': 'plugin'},
        {'internal_mcp': true},
      ]) {
        store.put('cap/alice/$id', {...prior, ...change}, saved().revision);
        expect(update, throwsFormatException);
      }
      store.put('cap/alice/$id', {
        ...prior,
        'enabled': false,
      }, saved().revision);
      expect(update()['status'], 'saved_disabled');
      expect(saved().value['enabled'], false);
      expect(author.receiptForTask('bob', 'after'), isNull);
    },
  );
}
