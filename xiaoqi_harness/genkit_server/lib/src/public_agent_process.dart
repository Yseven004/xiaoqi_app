import 'dart:async';

/// Correlates runtime evidence with the invocation enclosing it, including
/// concurrent calls of the same tool. Never serialized to the client.
const publicProcessInvocation = #xiaoqiPublicProcessInvocation;

String publicToolName(String raw) => switch (raw.split('/').last) {
  'web_search' => 'web_search',
  'browser_action' => 'browser_action',
  'capture_webpage' => 'capture_webpage',
  'resolve_intent' => 'resolve_intent',
  'web_fetch' => 'web_fetch',
  'find_book_material' => 'find_book_material',
  'inspect_book_source' => 'inspect_book_source',
  'execute_python' => 'execute_python',
  'execute_shell' => 'execute_shell',
  'execute_skill_script' => 'execute_skill_script',
  'use_skill' => 'use_skill',
  'search_plugin_commands' => 'search_plugin_commands',
  'run_plugin_command' => 'run_plugin_command',
  'run_plugin_agent' ||
  'read_plugin_agent_resource' ||
  'plugin_hook' => raw.split('/').last,
  'read_plugin_command_resource' => 'read_plugin_command_resource',
  'set_task_deliverables' => 'task_plan',
  'read_skill_resource' => 'read_skill_resource',
  'read_task_material' => 'read_task_material',
  'use_app_action' => 'use_app_action',
  'manage_notes' => 'manage_notes',
  'set_notebook_cover' => 'set_notebook_cover',
  'list_task_files' => 'list_task_files',
  'read_task_text_file' => 'read_task_text_file',
  'write_task_text_file' => 'write_task_text_file',
  'edit_task_text_file' => 'edit_task_text_file',
  'search_task_text' => 'search_task_text',
  'ask_user' => 'ask_user',
  'get_task_status' => 'get_task_status',
  'prepare_task_dependencies' => 'prepare_task_dependencies',
  'save_private_skill' => 'save_private_skill',
  'personal_tool' => 'personal_tool',
  'search_capability_market' => 'search_capability_market',
  'inspect_github_capability' => 'inspect_github_capability',
  'manage_personal_capability' => 'manage_personal_capability',
  'connect_capability_mcp' => 'connect_capability_mcp',
  'read_mcp_resource' => 'read_mcp_resource',
  'generate_image' => 'generate_image',
  'mcp_connection' => 'mcp_connection',
  _ when raw.startsWith('mcp_') || raw.startsWith('MCP') => 'mcp_tool',
  _ => 'tool',
};

String publicToolLabel(String tool) => switch (tool) {
  'web_search' => '联网搜索',
  'browser_action' => '浏览器操作',
  'capture_webpage' => '截取网页',
  'resolve_intent' => '核对你的意思',
  'web_fetch' => '阅读网页',
  'find_book_material' => '网上找书',
  'inspect_book_source' => '核对书籍来源',
  'execute_python' => '代码执行',
  'execute_shell' => '命令执行',
  'execute_skill_script' => '技能脚本',
  'use_skill' => '读取技能',
  'search_plugin_commands' => '检索插件命令',
  'run_plugin_command' => '读取插件命令',
  'run_plugin_agent' => '运行插件助手',
  'read_plugin_agent_resource' => '读取插件资料',
  'plugin_hook' => '执行插件操作',
  'read_plugin_command_resource' => '读取插件资料',
  'task_plan' => '核对交付要求',
  'read_skill_resource' => '读取技能资料',
  'read_task_material' => '读取附件',
  'use_app_action' => '应用操作',
  'manage_notes' => '整理笔记',
  'set_notebook_cover' => '设置笔记本封面',
  'list_task_files' => '查看任务文件',
  'read_task_text_file' => '读取任务文件',
  'write_task_text_file' => '写入任务文件',
  'edit_task_text_file' => '修改任务文件',
  'search_task_text' => '检索任务文本',
  'ask_user' => '提出问题',
  'get_task_status' => '查询任务状态',
  'prepare_task_dependencies' => '准备任务依赖',
  'save_private_skill' => '保存个人技能',
  'personal_tool' => '创建与使用个人工具',
  'search_capability_market' => '查找市场能力',
  'inspect_github_capability' => '检查 GitHub 扩展',
  'manage_personal_capability' => '管理个人扩展',
  'connect_capability_mcp' => '配置 MCP 连接',
  'read_mcp_resource' => '读取 MCP 文件',
  'generate_image' => '图片生成',
  'mcp_tool' => 'MCP 工具',
  'mcp_connection' => 'MCP 连接器',
  _ => '工具调用',
};

bool isPrivateProcessRow(Map row) =>
    row['kind'] == 'reasoning' ||
    row['type'] == 'reasoning_update' ||
    row['source'] == 'model_reasoning';

// Labels are supplied by the host catalog, never by raw model/tool arguments.
String? _label(Object? value) {
  if (value is! String) return null;
  final label = value.trim();
  if (label.isEmpty ||
      label.length > 140 ||
      RegExp(
        r'[\x00-\x1f\x7f<>]|https?://|[A-Za-z]:[\\/]|(?:^|\s)/(?:workspace|opt|home)/',
        caseSensitive: false,
      ).hasMatch(label))
    return null;
  return label;
}

/// The only projection of runtime events allowed into the chat's custom state.
class PublicAgentProcess {
  PublicAgentProcess(this.turnId, {Iterable<Map> restored = const []}) {
    for (final previous in restored) {
      if (isPrivateProcessRow(previous) ||
          !const ['event', 'commentary'].contains(previous['kind']) ||
          previous['step_id'] is! String ||
          previous['sequence'] is! int)
        continue;
      final row = <String, dynamic>{
        for (final key in const [
          'step_id',
          'public_message_id',
          'sequence',
          'kind',
          'type',
          'status',
          'text',
          'tool',
          'capability_kind',
          'capability_name',
          'capability_id',
          'version_id',
          'component_id',
          'source',
          'tool_name',
          'tool_ref',
          'source_count',
        ])
          if (previous[key] != null) key: previous[key],
      };
      final ref = row['tool_ref'];
      if (ref is String) _byToolRef[ref] = _rows.length;
      _rows.add(row);
      final sequence = row['sequence'] as int;
      if (sequence > _sequence) _sequence = sequence;
    }
  }
  final String turnId;
  final _rows = <Map<String, dynamic>>[];
  final _invocations = <Object, int>{};
  final _unscoped = <String, int>{};
  final _byToolRef = <String, int>{};
  var _sequence = 0;

  List<Map<String, dynamic>> get rows =>
      _rows.map((row) => Map<String, dynamic>.from(row)).toList();

  Map<String, dynamic>? add(Map<String, Object?> event) {
    final type = event['type']?.toString() ?? '';
    if (isPrivateProcessRow(event)) return null;
    if (type == 'public_commentary') {
      final text = event['text'];
      if (text is! String || text.trim().isEmpty) return null;
      return _insert({
        'kind': 'commentary',
        if (_label(event['public_message_id']) case final String id)
          'public_message_id': id,
        'type': type,
        'status': 'completed',
        'text': text,
      });
    }
    var tool = publicToolName(event['tool']?.toString() ?? '');
    if (type.startsWith('mcp_connection')) tool = 'mcp_connection';
    if (type == 'reading_material') tool = 'read_task_material';
    if (type == 'image_generation_started') tool = 'generate_image';
    final status = switch (type) {
      'tool_requested' ||
      'tool_started' ||
      'mcp_tool_started' ||
      'mcp_connection_started' ||
      'reading_material' ||
      'image_generation_started' => 'running',
      'tool_succeeded' ||
      'mcp_tool_succeeded' ||
      'mcp_connection_ready' => 'completed',
      'tool_failed' || 'mcp_tool_failed' => 'failed',
      'tool_cancelled' => 'stopped',
      'tool_skipped' => 'skipped',
      'tool_returned' =>
        const {
              'running',
              'completed',
              'waiting',
              'failed',
              'skipped',
              'stopped',
              'incomplete',
            }.contains(event['status'])
            ? event['status']!.toString()
            : 'incomplete',
      'network_permission_required' ||
      'mcp_tool_approval_required' ||
      'permission_required' => 'waiting',
      'extension_execution_unverified' => 'incomplete',
      _ => null,
    };
    if (status == null) return null;
    final invocation = Zone.current[publicProcessInvocation];
    final unscopedKey =
        '$tool:${event['capability_id'] ?? event['connection_id'] ?? event['connection_name'] ?? ''}';
    var index = invocation == null
        ? _unscoped[unscopedKey]
        : _invocations[invocation];
    final ref = _label(event['tool_ref']);
    if (ref != null) index ??= _byToolRef[ref];
    if (event['source'] == 'host_preload' && event['capability_id'] != null) {
      final previous = _rows.indexWhere(
        (row) =>
            row['source'] == 'host_preload' &&
            row['capability_id'] == event['capability_id'] &&
            row['component_id'] == event['component_id'] &&
            row['version_id'] == event['version_id'] &&
            row['status'] == 'completed',
      );
      if (previous >= 0) return null;
    }
    // A new unscoped start after a terminal result is a new invocation.
    if (index != null &&
        invocation == null &&
        status == 'running' &&
        !_active(_rows[index]))
      index = null;
    if (index == null) {
      index = _rows.length;
      _insert({'kind': 'event', 'tool': tool});
    }
    if (invocation == null) {
      _unscoped[unscopedKey] = index;
    } else {
      _invocations[invocation] = index;
    }
    if (ref != null) _byToolRef[ref] = index;
    final previous = _rows[index];
    // Runtime failure/skip evidence beats the generic "tool returned" hook.
    if (type == 'tool_returned' && !_active(previous)) return null;
    final count = event['source_count'];
    final sourceCount = count is num && count.isFinite && count >= 0
        ? count.toInt()
        : null;
    // Middleware knows the alias, while the executor knows the bound plugin
    // or MCP identity. A generic return must not downgrade either one.
    if (tool == 'tool' && previous['tool'] != null)
      tool = previous['tool'] as String;
    final name =
        previous['capability_name'] ??
        _label(event['capability_name'] ?? event['connection_name']);
    final toolName = _label(event['tool_name']) ?? previous['tool_name'];
    final capabilityKind = switch (tool) {
      'use_skill' || 'read_skill_resource' || 'execute_skill_script' => 'skill',
      'mcp_tool' || 'mcp_connection' || 'read_mcp_resource' => 'mcp',
      'run_plugin_command' ||
      'run_plugin_agent' ||
      'read_plugin_command_resource' ||
      'read_plugin_agent_resource' ||
      'plugin_hook' => 'plugin',
      _ => previous['capability_kind'] ?? 'tool',
    };
    final label = publicToolLabel(tool);
    final text = switch (status) {
      'running' => '正在$label',
      'waiting' when tool == 'ask_user' => '等你回答',
      'waiting' => '需要授权',
      'completed' when tool == 'web_search' && sourceCount != null =>
        '搜索到 $sourceCount 个网页',
      'completed' => '已完成$label',
      'failed' => '$label未完成',
      'skipped' => '已跳过$label',
      'stopped' => '$label已停止',
      _ => '$label未完成',
    };
    final row = <String, dynamic>{
      ...previous,
      'tool': tool,
      'capability_kind': capabilityKind,
      if (name != null) 'capability_name': name,
      if (toolName != null) 'tool_name': toolName,
      for (final field in [
        'capability_id',
        'version_id',
        'component_id',
        'tool_ref',
      ])
        if (_label(event[field]) case final String value) field: value,
      if (const ['host_preload', 'model_tool'].contains(event['source']))
        'source': event['source'],
      'type': switch (status) {
        'completed' => 'tool_succeeded',
        'failed' => 'tool_failed',
        'skipped' => 'tool_skipped',
        'stopped' => 'tool_cancelled',
        _ => 'tool_started',
      },
      'status': status,
      'text': text,
      if (sourceCount != null) 'source_count': sourceCount,
    };
    _rows[index] = row;
    return row;
  }

  void finish(String status) {
    if (status == 'waiting') return;
    for (var index = 0; index < _rows.length; index++) {
      final row = _rows[index];
      if (!_active(row)) continue;
      final stopped = status == 'stopped';
      _rows[index] = {
        ...row,
        'status': stopped ? 'stopped' : 'incomplete',
        'text':
            '${publicToolLabel(row['tool']?.toString() ?? '')}${stopped ? '已停止' : '未完成'}',
      };
    }
  }

  /// An official resume response acknowledges an interrupt without invoking
  /// its tool a second time. Settle only a row actually present in history.
  void acknowledgeResponses(Iterable<String> refs) {
    for (final ref in refs) {
      final index = _byToolRef[ref];
      if (index == null || _rows[index]['status'] != 'waiting') continue;
      _rows[index] = {
        ..._rows[index],
        'status': 'completed',
        'type': 'tool_succeeded',
        'text': _rows[index]['tool'] == 'ask_user' ? '已回答' : '已确认',
      };
    }
  }

  bool _active(Map<String, dynamic> row) =>
      row['status'] == null ||
      row['status'] == 'running' ||
      row['status'] == 'waiting';

  Map<String, dynamic> _insert(Map<String, dynamic> fields) {
    final sequence = ++_sequence;
    final row = <String, dynamic>{
      'step_id': '$turnId:$sequence',
      'sequence': sequence,
      ...fields,
    };
    _rows.add(row);
    return row;
  }
}
