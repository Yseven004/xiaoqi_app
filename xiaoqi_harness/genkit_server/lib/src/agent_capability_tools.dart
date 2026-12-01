import 'dart:convert';

import 'package:genkit/genkit.dart';
import 'package:schemantic/schemantic.dart';

import 'agent_capability_catalog.dart';
import 'agent_capability_operations.dart';
import 'agent_skill_authoring.dart';
import 'capability_installation_state.dart';
import 'execution_limits.dart';
import 'mcp_connection_service.dart';
import 'store.dart';
import 'tool_execution.dart';

typedef AuthorizeCapabilityIntent =
    Future<bool> Function(String action, String? target, String description);

class AgentCapabilityTools {
  AgentCapabilityTools({
    required this.operations,
    required this.execution,
    required this.cancellation,
    required this.authorizeOriginal,
    required this.networkAllowed,
    required this.isEnabled,
    required this.scriptsAvailable,
    required this.onEvent,
  });

  final AgentCapabilityOperations operations;
  final ToolExecution Function() execution;
  final CancellationToken cancellation;
  final AuthorizeCapabilityIntent authorizeOriginal;
  final bool Function() networkAllowed;
  final bool Function(String toolName) isEnabled;
  final bool scriptsAvailable;
  final void Function(Map<String, Object?>) onEvent;

  static const skillByTool = {
    'save_private_skill': 'create-skill',
    'search_capability_market': 'find-skills',
    'inspect_github_capability': 'find-skills',
    'manage_personal_capability': 'skill-installer',
    'connect_capability_mcp': 'skill-installer',
  };

  void register(Genkit ai) {
    _define(
      ai,
      'save_private_skill',
      '只在用户明确要求创建可复用个人技能时调用。先用任务文件工具生成并核查 SKILL.md 和所需资源；这里用实际 artifact_id 私人保存。仅要草稿、预览或讨论时不要调用。返回持久保存及启用回执。',
      const {
        'display_name': {'type': 'string', 'maxLength': 128},
        'description': {'type': 'string', 'maxLength': 280},
        'prompt_example': {'type': 'string', 'maxLength': 500},
        'files': {
          'type': 'object',
          'description': '技能包相对路径 → 当前任务文件的真实 artifact_id。必须包含 SKILL.md。',
          'maxProperties': 128,
          'additionalProperties': {'type': 'string'},
        },
        'requires_setup': {
          'type': 'boolean',
          'description': '依赖、运行环境或账号连接尚未验明可用时填 true，保存但不启用。',
        },
      },
      const ['display_name', 'description', 'prompt_example', 'files'],
      _save,
    );
    _define(
      ai,
      'search_capability_market',
      '确实缺少任务能力，或用户明确想找扩展时，查询π 市场里的技能、插件和 MCP。query 只传 1–6 个简短公开关键词，不得传资料、对话、账号或凭据。仅搜索，不安装。没有合适条目且允许联网时再用 web_search 找公开 GitHub 候选。',
      const {
        'query': {'type': 'string', 'minLength': 1, 'maxLength': 160},
        'kind': {
          'type': 'string',
          'enum': ['all', 'skill', 'plugin', 'mcp'],
        },
      },
      const ['query'],
      (input, context) => _read(
        'search_capability_market',
        input,
        context,
        () async => {
          'candidates': searchCapabilityMarket(
            operations.store,
            operations.mcp,
            operations.tenant,
            query: input['query'] as String,
            kind: input['kind']?.toString() ?? 'all',
          ),
        },
      ),
    );
    _define(
      ai,
      'inspect_github_capability',
      '读取用户明确给出或公开搜索找到的 GitHub 仓库/目录链接。返回固定 commit、可安装候选与运行兼容性。不安装，检查通过不证明技能已运行。',
      const {
        'url': {'type': 'string', 'minLength': 1, 'maxLength': 1000},
      },
      const ['url'],
      (input, context) =>
          _read('inspect_github_capability', input, context, () async {
            _requireNetwork();
            return operations.inspectGithub(
              input['url'] as String,
              cancellation: cancellation,
            );
          }),
    );
    _define(
      ai,
      'manage_personal_capability',
      '查询、安装、启用、停用、检查更新、更新或卸载本人的技能和插件。list 先用 query 查重名和修订。安装使用实际市场条目及修订，或 GitHub 检查中的 inspection_id 和 candidate_id。更新先用 check_update 取得同源候选。推荐的安装、关键变化或无可核验明确指令时由宿主确认。MCP 用独立连接工具。',
      const {
        'action': {
          'type': 'string',
          'enum': [
            'list',
            'install',
            'enable',
            'disable',
            'check_update',
            'update',
            'uninstall',
          ],
        },
        'query': {'type': 'string', 'maxLength': 128},
        'id': {'type': 'string', 'description': '本人目录的 ID'},
        'expected_revision': {'type': 'integer', 'minimum': 1},
        'publication_id': {'type': 'string'},
        'publication_revision': {'type': 'integer', 'minimum': 1},
        'inspection_id': {'type': 'string'},
        'candidate_id': {'type': 'string'},
      },
      const ['action'],
      _manage,
    );
    _define(
      ai,
      'connect_capability_mcp',
      '用户要求接入或任务缺少已确认的远程 MCP 时调用。用市场 catalog_id、用户提供或已有明确来源的 HTTPS 服务地址，或选定本人连接 connection_id。多个工作区返回候选供选择，登录和密钥只由宿主表单处理。仅连接就绪且实际发现工具后才能使用。',
      const {
        'catalog_id': {'type': 'string'},
        'url': {'type': 'string', 'maxLength': 1000},
        'connection_id': {'type': 'string'},
      },
      const [],
      _connect,
    );
  }

  void _define(
    Genkit ai,
    String name,
    String description,
    Map<String, Object?> properties,
    List<String> required,
    Future<ToolResult<String>> Function(Map<String, dynamic>, ToolFnArg) run,
  ) {
    ai.defineTool<Map<String, dynamic>, String>(
      name: name,
      description: description,
      inputSchema: SchemanticType.from<Map<String, dynamic>>(
        jsonSchema: {
          'type': 'object',
          'properties': properties,
          'required': required,
          'additionalProperties': false,
        },
        parse: (value) => Map<String, dynamic>.from(value as Map),
      ),
      fn: (input, context) async {
        try {
          cancellation.throwIfCancelled();
          if (!isEnabled(name)) throw StateError('对应的内置技能已停用');
          execution().check('read');
          if (context.context?['xiaoqi_plugin_agent_read_only'] == true ||
              context.context?['xiaoqi_plugin_agent_invocation'] != null) {
            throw StateError('账号扩展操作限于用户的主任务');
          }
          return await run(input, context);
        } on ExecutionBudgetExceeded {
          rethrow;
        } on Object catch (error) {
          cancellation.throwIfCancelled();
          onEvent({'type': 'tool_failed', 'tool': name});
          return _reply({
            'ok': false,
            'error': switch (error) {
              FormatException() => error.message,
              StateError() => error.message,
              RevisionConflict() => '版本已变化，请重新查询；原安装和权限已保留。',
              _ => '扩展操作尚未核实，请查询实际状态后再重试。',
            },
          });
        }
      },
    );
  }

  Future<ToolResult<String>> _read(
    String name,
    Map<String, dynamic> input,
    ToolFnArg context,
    Future<Map<String, dynamic>> Function() read,
  ) async {
    onEvent({'type': 'tool_started', 'tool': name});
    final result = await execution().query(
      slot: name,
      originalInvocation: context.toolRequest?.toolRequest.ref,
      arguments: input,
      invoke: (_) => read(),
    );
    cancellation.throwIfCancelled();
    onEvent({'type': 'tool_succeeded', 'tool': name});
    return _reply(result);
  }

  Future<ToolResult<String>> _save(
    Map<String, dynamic> input,
    ToolFnArg _,
  ) async {
    const tool = 'save_private_skill';
    final owner = execution();
    if (!await authorizeOriginal(
      'create',
      null,
      'The user explicitly requests creating and privately saving a reusable personal skill. '
          'In the Create Skill entry, explicitly asking to create this skill counts. '
          'Do not authorize a draft, review, design discussion, or a request about how to create skills.',
    )) {
      return _reply({
        'status': 'draft_only',
        'message': '本轮没有可核实的私人创建指令，保留任务草稿。',
      });
    }
    final files = (input['files'] as Map).cast<String, String>();
    final enabled =
        input['requires_setup'] != true &&
        (scriptsAvailable ||
            !files.keys.any((name) => name.startsWith('scripts/')));
    final result = await owner.capability(
      slot: _slot(tool, input),
      arguments: input,
      invoke: (operationId) async {
        cancellation.throwIfCancelled();
        owner.check('workspace');
        final receipt = AgentSkillAuthoring(operations.store).save(
          tenantId: owner.tenantId,
          taskId: owner.taskId,
          operationId: operationId,
          displayName: input['display_name'] as String,
          description: input['description'] as String,
          promptExample: input['prompt_example'] as String,
          files: files,
          enabled: enabled,
        );
        return {
          ...receipt,
          if (receipt['status'] == 'enabled')
            'task_binding': {
              'id': receipt['id'],
              'version_id': receipt['version_id'],
              'type': 'skill',
              'name': receipt['display_name'],
            },
        };
      },
    );
    onEvent({'type': 'tool_succeeded', 'tool': tool});
    return _reply({...result}..remove('task_binding'));
  }

  Future<ToolResult<String>> _manage(
    Map<String, dynamic> input,
    ToolFnArg context,
  ) async {
    const tool = 'manage_personal_capability';
    final action = input['action'];
    if (action == 'list') {
      return _read(
        tool,
        input,
        context,
        () async => {
          'items': operations.listPersonal(input['query']?.toString() ?? ''),
        },
      );
    }
    final slot = _slot(tool, input);
    final replay = _recorded(slot);
    if (replay != null) return _resumeResult(replay, context);
    final update = action == 'update' || action == 'check_update';
    final installed = action == 'install'
        ? null
        : operations.owned(input['id']);
    if (action == 'check_update') {
      return _read(tool, input, context, () {
        if (const {'github', 'market'}.contains(installed!.value['origin'])) {
          _requireNetwork();
        }
        return operations.checkUpdate(installed, cancellation: cancellation);
      });
    }
    final current = installed == null
        ? null
        : personalCapabilitySummary(installed);
    if (installed != null && input['expected_revision'] != installed.revision) {
      throw RevisionConflict(input['id'].toString());
    }
    if (action == 'install' || action == 'update') {
      final market = input['publication_id'] != null;
      final candidate = market
          ? operations.market(
              input['publication_id'],
              input['publication_revision'],
            )
          : operations.github(input['inspection_id'], input['candidate_id']);
      if (!market) _requireNetwork();
      if (installed != null &&
          !operations.matchesSource(installed, candidate)) {
        throw const FormatException('更新必须使用同一来源和目录，已保留原安装');
      }
      final oldSource = installed?.value['source'] as Map?;
      if (update &&
          (market
              ? candidate['version_id'] == (current?['version_id'])
              : candidate['commit'] == oldSource?['commit'])) {
        return _reply({'status': 'up_to_date', 'record': current});
      }
      final isPartial = candidate['status'] == 'partial';
      final title = candidate['name'].toString();
      final target = update
          ? current!['name'].toString()
          : market
          ? title
          : candidate['requested_url'].toString();
      final unambiguous = update
          ? operations.hasUniquePersonalName(target)
          : market
          ? operations.hasUniqueMarketName(candidate)
          : candidate['candidate_count'] == 1;
      final decision = await _approve(
        context,
        tool: tool,
        action: action.toString(),
        arguments: input,
        title: title,
        description: candidate['description']?.toString() ?? '',
        source: market ? 'π 市场' : candidate['source_url'].toString(),
        label: update ? '更新' : '安装',
        target: target,
        mustConfirm:
            isPartial ||
            !unambiguous ||
            (update &&
                AgentCapabilityOperations.updateNeedsApproval(
                  installed!,
                  candidate,
                )),
        details: {
          'version': candidate['version_id'] ?? candidate['commit'],
          if (isPartial) 'status': '部分支持',
          if (candidate['warnings'] != null) 'warnings': candidate['warnings'],
          if (candidate['components'] != null)
            'components': candidate['components'],
          if (candidate['release'] != null) 'release': candidate['release'],
          if (update) 'current_version': current?['version_id'],
        },
      );
      if (decision != null) return decision;
      final receipt = await _run(tool, slot, input, (operationId) async {
        final job = operations.importJobs.start(
          operations.tenant,
          install: true,
          parent: cancellation,
          operationId: operationId,
          work: (token) async => {
            'installation': await operations.install(
              candidate,
              update: installed,
              cancellation: token,
            ),
          },
        );
        final result = await job.result;
        cancellation.throwIfCancelled();
        return _jobReceipt(result);
      });
      return _resumeResult(receipt, context);
    }
    final label = switch (action) {
      'enable' => '启用',
      'disable' => '停用',
      'uninstall' => '卸载',
      _ => throw const FormatException('未知扩展操作'),
    };
    final decision = await _approve(
      context,
      tool: tool,
      action: action.toString(),
      arguments: input,
      title: current!['name'].toString(),
      description: current['description']?.toString() ?? '',
      source: '我的${current['kind'] == 'plugin' ? '插件' : '技能'}',
      label: label,
      target: current['name'].toString(),
      mustConfirm: !operations.hasUniquePersonalName(
        current['name'].toString(),
      ),
      details: {'version': current['version_id']},
    );
    if (decision != null) return decision;
    final receipt = await _run(tool, slot, input, (_) async {
      final saved = CapabilityInstallationState(operations.store).change(
        operations.tenant,
        current['id'] as String,
        installed!.revision,
        enabled: action == 'uninstall' ? null : action == 'enable',
        uninstall: action == 'uninstall',
      );
      return AgentCapabilityOperations.capabilityResult(saved, switch (action) {
        'enable' => 'enabled',
        'disable' => 'disabled',
        _ => 'uninstalled',
      });
    });
    return _resumeResult(receipt, context);
  }

  Future<ToolResult<String>> _connect(
    Map<String, dynamic> input,
    ToolFnArg context,
  ) async {
    const tool = 'connect_capability_mcp';
    _requireNetwork();
    final slot = _slot(tool, input);
    final activationSlot = '$slot:activate';
    final active = _recorded(activationSlot);
    if (active != null) return _resumeResult(active, context);
    final resumed = context.resumed;
    if (resumed is Map && resumed['setup_cancelled'] == true) {
      return _reply({'status': 'cancelled', 'message': '连接设置已取消，可继续当前能完成的部分。'});
    }
    String? catalogId;
    Uri? url;
    Map<String, Object?>? connection;
    if (input['connection_id'] != null) {
      connection = operations.mcpConnection(input['connection_id']);
    } else if (input['catalog_id'] != null) {
      catalogId = AgentCapabilityOperations.id(input['catalog_id']);
    } else if (input['url'] is String) {
      url = McpConnectionService.parseRemoteUrl(input['url'] as String);
    } else {
      throw const FormatException('请提供准确的市场条目、HTTPS 地址或本人连接 ID');
    }
    final catalog = catalogId == null
        ? null
        : operations.mcp
              .catalog()
              .where(
                (entry) =>
                    entry.id == catalogId &&
                    entry.status == 'verified' &&
                    entry.runtime == 'remote_https',
              )
              .firstOrNull;
    if (catalogId != null && catalog == null) {
      throw const FormatException('这个连接器未在当前市场验证可用');
    }
    final matches = operations.matchingMcp(catalogId: catalogId, url: url);
    if (connection == null && matches.length > 1) {
      return _reply({'status': 'select_connection', 'connections': matches});
    }
    connection ??= matches.firstOrNull;
    final target =
        (catalog?.name ?? url?.toString() ?? connection?['name']) as String;
    final alreadyReady = AgentCapabilityOperations.mcpReady(connection);
    final decision = await _approve(
      context,
      tool: tool,
      action: 'connect',
      arguments: input,
      title: target,
      description: catalog?.description ?? '把这个 MCP 连接用于当前任务。',
      source: (catalog?.url ?? url ?? connection?['url']).toString(),
      label: '连接',
      target: target,
      // A ready connector can be reused for a matching explicit user request.
      mustConfirm: !alreadyReady,
      details: {
        'auth_mode':
            catalog?.authMode ??
            (url == null ? (connection?['auth_mode']) : null),
      },
    );
    if (decision != null) return decision;
    if (resumed is Map && resumed['connection_id'] != null) {
      final chosen = operations.mcpConnection(resumed['connection_id']);
      if (input['connection_id'] != null &&
              input['connection_id'] != chosen['id'] ||
          catalogId != null && catalogId != chosen['catalog_id'] ||
          url != null && url.toString() != chosen['url']) {
        throw const FormatException('回跳连接与原候选不匹配');
      }
      connection = chosen;
    }
    if (connection == null && catalogId != null) {
      final installation = await _run(
        tool,
        slot,
        input,
        (_) async => {
          'connection': await operations.mcp.install(
            operations.tenant,
            catalogId!,
          ),
        },
      );
      connection = operations.mcpConnection(
        (installation['connection'] as Map)['id'],
      );
    }
    if (!AgentCapabilityOperations.mcpReady(connection)) {
      return ToolResult.interrupt({
        'type': 'capability_mcp_setup',
        'connection':
            connection ??
            {'name': target, 'url': url.toString(), 'status': 'needs_setup'},
      });
    }
    final connectionId = connection!['id'] as String;
    final selection = await operations.mcp.selectedForTask(operations.tenant, [
      connectionId,
    ]);
    if (selection.connections.isEmpty) {
      throw const FormatException('连接尚未就绪，请检查账号授权或启用状态');
    }
    final receipt = await _run(
      tool,
      activationSlot,
      input,
      (_) async => {
        'status': 'ready',
        'connection': connection,
        'task_binding': {
          'type': 'mcp',
          'id': connectionId,
          'authorization_revision':
              selection.connections.single.authorizationRevision,
        },
      },
    );
    return _resumeResult(receipt, context);
  }

  Future<ToolResult<String>?> _approve(
    ToolFnArg context, {
    required String tool,
    required String action,
    required Map<String, dynamic> arguments,
    required String title,
    required String description,
    required String source,
    required String label,
    required String target,
    required Map<String, dynamic> details,
    bool mustConfirm = false,
  }) async {
    final owner = execution();
    final scope = ToolExecution.digest([
      owner.requestIdentity,
      tool,
      action,
      arguments,
    ]);
    final hash = ToolExecution.digest([scope, source, target, details]);
    final resumed = context.resumed;
    if (resumed is Map &&
        resumed['approved'] is bool &&
        resumed['approval_hash'] == hash) {
      owner.recordAuthorization(
        actionHash: hash,
        scopeHash: scope,
        approved: resumed['approved'] == true,
      );
    }
    final allowed = owner.authorization(actionHash: hash, scopeHash: scope);
    if (allowed == false) return _reply({'status': 'declined'});
    if (allowed == true ||
        !mustConfirm &&
            await authorizeOriginal(
              action,
              target,
              'The user directly requests executing this exact account operation ($label). '
              'Extract the exact target that appears in the user message. Do not infer a target from the action tool or other sources.',
            )) {
      return null;
    }
    return ToolResult.interrupt({
      'type': 'capability_approval',
      'title': title,
      'description': description,
      'source': source,
      'action_label': label,
      'approval_hash': hash,
      'details': details,
    });
  }

  Future<Map<String, dynamic>> _run(
    String name,
    String slot,
    Map<String, dynamic> input,
    Future<Map<String, dynamic>> Function(String) action,
  ) async {
    onEvent({'type': 'tool_started', 'tool': name});
    final result = await execution().capability(
      slot: slot,
      arguments: input,
      invoke: action,
    );
    onEvent({
      'type': result['ok'] == false ? 'tool_failed' : 'tool_succeeded',
      'tool': name,
    });
    return result;
  }

  Map<String, dynamic>? _recorded(String slot) {
    final owner = execution();
    final task = owner.store.get(owner.key)?.value;
    final operations = task?['scope_operations'] as Map?;
    final id = owner.operationIdentity('capability', slot);
    final operation = operations?[id];
    final result = operation is Map ? operation['result'] : null;
    if (operation is! Map) return null;
    if (operation['status'] == 'succeeded' && result is Map)
      return Map<String, dynamic>.from(result);
    final job = owner.store.get('import-job/${owner.tenantId}/$id')?.value;
    if (job?['status'] != 'completed' || job?['installation'] is! Map)
      return null;
    return owner.reconcileCapabilityImport(id, _jobReceipt(job!));
  }

  static Map<String, dynamic> _jobReceipt(Map<String, dynamic> job) => {
    if (job['status'] == 'completed')
      ...Map<String, dynamic>.from(job['installation'] as Map)
    else ...{
      'ok': false,
      'status': job['status'],
      'message': job['message'],
    },
    'job_id': job['id'],
  };

  ToolResult<String> _resumeResult(
    Map<String, dynamic> result,
    ToolFnArg context,
  ) {
    final resumed = context.resumed;
    final binding = result['task_binding'];
    final refreshed =
        resumed is Map &&
        resumed['refresh'] == true &&
        !resumed.containsKey('connection_id');
    if (binding is Map &&
        binding['type'] == 'mcp' &&
        operations.mcp.currentAuthorizationRevision(
              operations.tenant,
              binding['id'] as String,
            ) !=
            binding['authorization_revision']) {
      return _reply({
        'status': 'connection_changed',
        'message': '连接授权已变化，请重新选择并检查。',
      });
    }
    if (binding is Map && !refreshed) {
      return ToolResult.interrupt({
        'type': 'capability_refresh',
        'status': result['status'],
      });
    }
    return _reply({...result}..remove('task_binding'));
  }

  static String _slot(String name, Map<String, dynamic> input) =>
      '$name:${ToolExecution.digest(input)}';

  static ToolResult<String> _reply(Map<String, dynamic> result) =>
      ToolResult.response(jsonEncode(result));

  void _requireNetwork() {
    if (!networkAllowed()) throw StateError('用户已要求离线处理，此操作需要联网');
  }
}
