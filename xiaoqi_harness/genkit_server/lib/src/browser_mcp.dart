import 'dart:convert';

import 'package:genkit/genkit.dart';

import 'package:genkit_mcp/genkit_mcp.dart';
import 'sandbox_mcp_transport.dart';
import 'code_execution_service.dart';
import 'tool_execution.dart';

/// WebService checks DNS before submission. The per-execution proxy repeats
/// destination and IP checks on redirects and on every allowed resource host.
Future<Uri> browserTarget(
  String raw,
  Future<Uri> Function(String) validateUrl,
) async {
  final url = Uri.tryParse(raw);
  if (url == null ||
      !{'https', 'http'}.contains(url.scheme) ||
      raw.length > 2048 ||
      !RegExp(
        r'^(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,63}$',
      ).hasMatch(url.host) ||
      url.hasPort ||
      url.userInfo.isNotEmpty ||
      raw.contains('\\') ||
      url.queryParameters.keys.any(
        RegExp(
          r'^(?:.*token|auth|session|signature|password|api[_-]?key|secret)$',
          caseSensitive: false,
        ).hasMatch,
      ) ||
      url.fragment.contains('=')) {
    throw const FormatException('请提供不含登录信息的公开网页链接。');
  }
  return validateUrl(url.toString());
}

List<String> browserDomains(String host) => <String>{
  host,
  if (host.startsWith('www.') && host.split('.').length > 2)
    host.substring(4)
  else if (host.split('.').length == 2)
    'www.$host',
  if (host == 'pinterest.com' || host.endsWith('.pinterest.com')) ...[
    'www.pinterest.com',
    'i.pinimg.com',
    's.pinimg.com',
  ],
}.toList();

const browserActions = {
  'open': 'browser_navigate',
  'read': 'browser_snapshot',
  'click': 'browser_click',
  'hover': 'browser_hover',
  'select': 'browser_select_option',
  'type': 'browser_type',
  'key': 'browser_press_key',
  'wait': 'browser_wait_for',
  'back': 'browser_navigate_back',
  'tabs': 'browser_tabs',
  'screenshot': 'browser_take_screenshot',
};

Map<String, dynamic> browserArguments(Map<String, dynamic> input) {
  final action = input['action'];
  final ref = input['ref']?.toString() ?? '';
  final text = input['text']?.toString().trim() ?? '';
  if (ref.isNotEmpty && !RegExp(r'^e\d+$').hasMatch(ref) ||
      const {'click', 'hover', 'type', 'select'}.contains(action) &&
          ref.isEmpty) {
    throw const FormatException('请先读取当前页面，使用其中的控件编号。');
  }
  if (const {'type', 'select'}.contains(action) &&
      (text.isEmpty ||
          text.length > 120 ||
          RegExp(
            r'[\r\n@]|密码|验证码|password|token|secret|(?:\d[ -]?){8}',
            caseSensitive: false,
          ).hasMatch(text))) {
    throw const FormatException('请只提供公开的搜索词或选项，不能填写私人信息。');
  }
  final mode = input['mode'] ?? 'viewport';
  final section = input['section']?.toString().trim() ?? '';
  if (action == 'screenshot' &&
      (!const {'full', 'viewport', 'section'}.contains(mode) ||
          (mode == 'full' && (ref.isNotEmpty || section.isNotEmpty)) ||
          (section.isNotEmpty && ref.isNotEmpty) ||
          section.length > 120 ||
          (mode == 'section' && ref.isEmpty && section.isEmpty))) {
    throw const FormatException('请用一段唯一的可见文字或控件编号指定截图区域。');
  }
  return switch (action) {
    'open' => {'url': input['url']},
    'read' => {if (ref.isNotEmpty) 'target': ref},
    'back' => {},
    'click' || 'hover' => {'target': ref},
    'type' => {'target': ref, 'text': text},
    'select' => {
      'target': ref,
      'values': [text],
    },
    'key'
        when const {
          'PageDown',
          'PageUp',
          'Home',
          'End',
          'Escape',
        }.contains(input['key']) =>
      {'key': input['key']},
    'wait' => {'time': 2},
    'tabs' => {
      'action': input['index'] == null ? 'list' : 'select',
      if (input['index'] != null) 'index': input['index'],
    },
    'screenshot' => {
      'type': 'png',
      'scale': 'css',
      if (mode == 'full') 'fullPage': true,
      if (ref.isNotEmpty) 'target': ref,
      if (section.isNotEmpty) 'target': 'getByText(${jsonEncode(section)})',
    },
    _ => throw const FormatException('请选择浏览、查看或截图操作。'),
  };
}

/// One privileged built-in connection per Agent run. Browser state never
/// becomes a user MCP connection, a file input or a persisted login.
class BrowserMcpSession {
  BrowserMcpSession(
    this.executor,
    this.cancellation,
    this.tenantId,
    this.taskId,
  );
  final DockerCodeExecutionService executor;
  final CancellationToken cancellation;
  final String tenantId, taskId;
  SandboxMcpTransport? _transport;
  GenkitMcpClient? _client;
  String? _domain;
  Object? _revision;
  Set<String> _tools = const {};
  bool _busy = false;

  Future<void> close() async {
    final client = _client;
    final transport = _transport;
    _client = null;
    _transport = null;
    _domain = null;
    _tools = const {};
    try {
      await client?.close();
    } finally {
      if (transport != null)
        await executor.finishMcp(tenantId, taskId, transport);
    }
  }

  Future<void> _connect(
    Uri target,
    void Function() check,
    Object? revision,
  ) async {
    if (_domain == target.host && _client != null && revision == _revision)
      return;
    await close();
    check();
    final transport = _transport = await executor.connectMcp(
      tenantId: tenantId,
      taskId: taskId,
      command: const [],
      environment: const {},
      files: const {},
      materials: const [],
      browserDomains: browserDomains(target.host),
      beforeStart: check,
      cancellation: cancellation,
    );
    final client = _client = createMcpClient(
      McpClientOptions(
        name: 'pi-browser',
        serverName: 'Playwright',
        mcpServer: McpServerConfig(
          transport: transport,
          timeout: const Duration(seconds: 35),
        ),
      ),
    );
    await client.ready().timeout(const Duration(seconds: 20));
    final catalog = await client.listTools();
    _tools = (catalog['tools'] as List)
        .whereType<Map>()
        .map((t) => t['name'])
        .whereType<String>()
        .toSet();
    _domain = target.host;
    _revision = revision;
  }

  Future<Map<String, dynamic>> run({
    required ToolExecution owner,
    required Future<Uri> Function(String) validateUrl,
    required void Function() check,
    required Map<String, dynamic> input,
    String? invocation,
  }) async {
    check();
    if (owner.taskId != taskId || owner.tenantId != tenantId)
      throw StateError('浏览器不属于当前任务。');
    if (_busy) return {'ok': false, 'message': '请等当前页面操作结束再继续。'};
    _busy = true;
    try {
      final action = input['action'];
      final arguments = browserArguments(input);
      final url = input['url']?.toString().trim() ?? '';
      if (action == 'open' && url.isEmpty ||
          url.isNotEmpty && !const {'open', 'screenshot'}.contains(action)) {
        throw const FormatException('请先用公开网页链接打开页面，再根据页面内容操作。');
      }
      final target = url.isEmpty ? null : await browserTarget(url, validateUrl);
      final revision = owner.store
          .get(owner.key)
          ?.value['network_policy_revision'];
      Future<Map<String, dynamic>> call(
        String name,
        Map<String, dynamic> args,
      ) {
        check();
        return owner.workspace(
          slot: 'browser_action:$name',
          originalInvocation: invocation,
          arguments: {...args, if (target != null) 'url': target.toString()},
          invoke: (operation) async {
            if (name == 'browser_navigate')
              await _connect(target!, check, revision);
            check();
            if (_client == null ||
                _revision != revision ||
                !_tools.contains(name)) {
              return {'ok': false, 'message': '当前没有可操作的页面，请重新打开目标网页并读取最新内容。'};
            }
            final shot = name == 'browser_take_screenshot';
            final file =
                'web-${ToolExecution.digest(operation).substring(0, 16)}.png';
            final raw = await _client!.callTool(
              name: name,
              arguments: {...args, if (shot) 'filename': file},
            );
            check();
            final data =
                jsonDecode((raw['content'] as List).single['text'] as String)
                    as Map<String, dynamic>;
            if (data['error'] != null || raw['isError'] == true) {
              return {
                'ok': false,
                'message': switch (data['error']) {
                  'restricted' => '这个页面需要登录或验证，无法查看受限内容。',
                  'unsafe' => '只能浏览公开内容，无法代填隐私信息、提交或更改网站数据。',
                  'blocked' => '页面超出了当前允许访问的范围。',
                  'blank' => '页面没有显示可用的内容。',
                  'timeout' => '网页响应超时，操作结果尚未确认。',
                  'target_missing' => '找不到对应位置，请先重新查看页面。',
                  'too_large' => '页面或图片过大，可以改截首屏或局部。',
                  _ => '网页未能正常显示，操作结果尚未确认。',
                },
              };
            }
            if (!shot)
              return {
                'ok': true,
                'source': data['source'],
                'untrusted_page': data['view'],
              };
            if (data['file'] != file) throw StateError('未收到对应的截图。');
            await executor.snapshotMcp(tenantId, taskId, _transport!);
            check();
            final files =
                (owner.store.get(owner.key)?.value['artifacts'] as List? ??
                        const [])
                    .whereType<Map>()
                    .where(
                      (a) =>
                          a['name'] == file && a['media_type'] == 'image/png',
                    );
            if (files.length != 1)
              return {'ok': false, 'message': '没有取得可发送的截图。'};
            return {
              'ok': true,
              'source': data['source'],
              'artifact_id': files.single['id'],
              'name': file,
              'media_type': 'image/png',
              if (data['partial'] == true) 'notice': '部分网页资源受限，截图可能不完整。',
            };
          },
        );
      }

      if (target != null) {
        final opened = await call('browser_navigate', {
          'url': target.toString(),
        });
        if (action == 'open' || opened['ok'] != true) return opened;
      }
      return await call(browserActions[action]!, arguments);
    } finally {
      _busy = false;
    }
  }
}
