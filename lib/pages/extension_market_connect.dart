part of 'extension_market_page.dart';

const _githubCatalogId = 'github-repositories-readonly';

String? _officialConnector(Uri uri) {
  if (uri.hasPort && uri.port != 443) return null;
  final path = uri.path.replaceFirst(RegExp(r'/$'), '');
  if (uri.host == 'mcp.feishu.cn' && path == '/mcp') return 'feishu';
  if ((uri.host == 'github.com' &&
          path.toLowerCase().replaceFirst(RegExp(r'\.git$'), '') ==
              '/github/github-mcp-server') ||
      (uri.host == 'api.githubcopilot.com' &&
          path == '/mcp/x/repos/readonly')) {
    return _githubCatalogId;
  }
  return null;
}

const _feishuExamples = [
  "在飞书里找标题包含「项目周会」的最新一份文档，列出待办事项和负责人。",
  "帮我在飞书新建「读书会筹备」文档，分为选书、时间和分工三部分。",
  "对比飞书里最近两份项目周报，列出两周都还没解决的问题，附上文档链接。",
];
const _githubExamples = [
  "阅读 github/github-mcp-server 的 README，用三句话说明这个项目的用途。",
  "查看 flutter/flutter 最近 5 次提交，按主题归类，保留提交链接。",
  "看看 dart-lang/sdk 的顶层目录，告诉我编译器和运行时的代码分别在哪里。",
];

List<String> _connectionExamples(
  McpConnectionRecord connection,
  List<Map<String, dynamic>> tools,
) {
  final catalogId = connection.catalogId;
  if (catalogId == null && tools.isNotEmpty) {
    final generated = _marketExamples(connection.presentation['examples']);
    if (generated.isNotEmpty) return generated;
  }
  final names = tools
      .map((e) => e['name']?.toString().toLowerCase() ?? '')
      .toSet();
  if (catalogId == 'feishu') {
    final search = names.any(
      RegExp('search.{0,8}(doc|wiki)|(doc|wiki).{0,8}search').hasMatch,
    );
    final read = names.any(
      RegExp('fetch.doc|get.doc|read.doc|doc.{0,8}(read|get|fetch)').hasMatch,
    );
    final create = names.any(RegExp('create.doc|doc.{0,8}create').hasMatch);
    final examples = [
      if (search && read) _feishuExamples[0],
      if (create) _feishuExamples[1],
      if (search && read) _feishuExamples[2],
      if (search && !read) '请在飞书里搜索标题含「项目周会」的文档，列出匹配的标题。',
    ];
    if (examples.isNotEmpty) return examples;
  }
  if (catalogId == _githubCatalogId) {
    final examples = [
      if (names.contains('get_file_contents')) _githubExamples[0],
      if (names.contains('list_commits')) _githubExamples[1],
      if (names.contains('get_file_contents')) _githubExamples[2],
    ];
    if (examples.isNotEmpty) return examples;
  }
  final examples = <String>{};
  for (final tool in tools) {
    final name = tool['name']?.toString().toLowerCase() ?? '';
    if (name.contains('search') && name.contains('doc')) {
      examples.add('帮我搜索标题中有「读书会」的文档，列出相关结果。');
    }
    if (name.contains('list') && name.contains('calendar')) {
      examples.add('列出我可以查看的日历。');
    }
    if (name.contains('list') && name.contains('project')) {
      examples.add('列出我可以查看的项目，按名称排序。');
    }
  }
  if (examples.isEmpty) examples.add('介绍一下这个连接目前可以帮我做什么，并举一个例子。');
  return examples.take(3).toList();
}

typedef _ConnectionResult = ({String id, String? prompt});
typedef _PendingLogin = ({String id, int? revision, String owner, int session});

bool isMarketMcpReturn(Uri uri) =>
    uri.scheme == 'xiaoqi' && uri.host == 'mcp' && uri.path == '/oauth';

/// A deep link only requests a refresh. The intended connection comes from
/// this account's local pending login, never from a browser query parameter.
Future<ExtensionMarketPage?> marketForMcpReturn(
  Uri uri, {
  CapabilityCloudSync? cloud,
}) async {
  if (!isMarketMcpReturn(uri)) return null;
  final sync = cloud ?? CapabilityCloudSync.instance;
  final session = sync.emailSessionRevision.value;
  try {
    final owner = await sync.capabilityOwnerEmail;
    if (owner == null) return null;
    final login = await CapabilityStore.instance.pendingMcpLogin(owner);
    if (login == null || session != sync.emailSessionRevision.value) {
      return null;
    }
    return ExtensionMarketPage(
      initialInstalled: true,
      cloud: sync,
      resumedLogin: (
        id: login.id,
        revision: login.revision,
        owner: owner,
        session: session,
      ),
    );
  } catch (_) {
    return null;
  }
}

class _ConnectDialog extends StatefulWidget {
  const _ConnectDialog({
    required this.cloud,
    this.catalogId,
    this.existing,
    this.login = false,
    this.resumedLogin,
  });
  final CapabilityCloudSync cloud;
  final String? catalogId;
  final McpConnectionRecord? existing;
  final bool login;
  final _PendingLogin? resumedLogin;
  @override
  State<_ConnectDialog> createState() => _ConnectDialogState();
}

class _ConnectDialogState extends State<_ConnectDialog>
    with WidgetsBindingObserver {
  final _url = TextEditingController(), _token = TextEditingController();
  CapabilityCloudSync get _cloud => widget.cloud;
  late final int _session;
  String? _catalogId;
  List<String> _remotes = const [];
  bool _waiting = false, _busy = false, _needsToken = false;
  String? _problem;
  McpConnectionRecord? _pending;
  _PendingLogin? _loginHint;
  bool _checkQueued = false;
  List<String> _examples = const [];
  int _selected = 0;
  StreamSubscription<Uri>? _links;
  bool get _active => mounted && _session == _cloud.emailSessionRevision.value;

  @override
  void initState() {
    super.initState();
    _session = _cloud.emailSessionRevision.value;
    if (widget.existing case final connection?) {
      _pending = connection;
      _catalogId = widget.catalogId;
      _url.text = connection.url;
    }
    if (widget.resumedLogin case final login?) {
      _loginHint = login;
      _waiting = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_active) unawaited(_run(_verify));
      });
    } else if (widget.login) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_active) unawaited(_run(_login));
      });
    } else if (widget.catalogId != null) {
      _catalogId = widget.catalogId;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_active) unawaited(_run(_catalogLogin));
      });
    }
    _cloud.emailSessionRevision.addListener(_accountChanged);
    WidgetsBinding.instance.addObserver(this);
    _links = AppLinks().uriLinkStream.listen((uri) {
      if (isMarketMcpReturn(uri)) _authorizationReturned();
    }, onError: (_) {});
  }

  void _accountChanged() {
    if (mounted && ModalRoute.isCurrentOf(context) == true) {
      Navigator.pop(context);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _authorizationReturned();
  }

  void _authorizationReturned() {
    if (!_waiting || !_active || _loginHint == null) return;
    if (_busy) {
      _checkQueued = true;
    } else {
      unawaited(_run(_verify));
    }
  }

  void _clearLogin() {
    final login = _loginHint;
    _loginHint = null;
    _checkQueued = false;
    if (login != null) {
      CapabilityStore.instance.clearMcpLogin(login.owner, login.id).ignore();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _cloud.emailSessionRevision.removeListener(_accountChanged);
    _clearLogin();
    _links?.cancel();
    _url.dispose();
    _token.dispose();
    super.dispose();
  }

  void _back() {
    _clearLogin();
    _token.clear();
    Navigator.pop(context);
  }

  Future<void> _run(Future<void> Function() operation) async {
    if (_busy || !_active) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _busy = true;
      _problem = null;
    });
    try {
      await operation();
    } on FormatException catch (error) {
      if (_active) setState(() => _problem = error.message);
    } catch (error) {
      if (!_active) return;
      setState(() {
        _problem = error is StateError && error.message == 'GitHub 登录尚未配置'
            ? 'GitHub 登录暂未开放，请稍后重试。'
            : _waiting
            ? '暂时无法核实连接，请检查网络后重试。'
            : _catalogId != null
            ? '暂时无法连接，请确认已登录 π，稍后重试。'
            : Uri.tryParse(_url.text.trim())?.host == 'github.com'
            ? '无法读取公开仓库，请检查链接，或直接粘贴 MCP 服务地址。'
            : '连接失败，请核对地址、服务状态和授权方式后重试。';
      });
    } finally {
      if (_active) {
        setState(() => _busy = false);
        if (_checkQueued) {
          _checkQueued = false;
          _authorizationReturned();
        }
      }
    }
  }

  Future<void> _catalogLogin() async {
    final id = _catalogId!;
    final previous = (await _cloud.listMcpConnections())
        .where((c) => c.catalogId == id)
        .firstOrNull;
    if (!_active) return;
    final connection = previous ?? await _cloud.installMcp(id);
    if (!_active) return;
    if (connection.catalogId != id) throw const FormatException('连接信息已变化，请重试。');
    _pending = connection;
    if (!connection.enabled) {
      throw const FormatException('此插件已停用，请在「已安装」中先启用。');
    }
    if (connection.isReady &&
        (connection.authMode != 'bearer' || connection.hasBearerToken)) {
      // A saved directory can outlive the access token. Revalidate before
      // offering a first use or reporting the connection as ready.
      setState(() => _waiting = true);
      await _testExisting();
    } else {
      await _login();
    }
  }

  Future<void> _testExisting() async {
    final target = _pending;
    if (target == null) return;
    final result = await _cloud.testMcpConnection(target.id);
    if (result['connection_id'] != target.id ||
        ((result['tool_count'] as num?) ?? 0) <= 0) {
      throw const FormatException('当前账号还没有可用工具，请检查授权范围。');
    }
    if (_active) await _verify();
  }

  Future<void> _login() async {
    final pending = _pending;
    if (pending == null || !_active) return;
    final owner = await _cloud.capabilityOwnerEmail;
    if (!_active) return;
    if (owner == null) throw const FormatException('请先登录个人账号。');
    final uri = await _cloud.startMcpLogin(pending.id);
    if (!_active) return;
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty) {
      throw const FormatException('未取得有效的授权页面，请重试。');
    }
    await CapabilityStore.instance.rememberMcpLogin(owner, pending);
    if (!_active) {
      CapabilityStore.instance.clearMcpLogin(owner, pending.id).ignore();
      return;
    }
    _loginHint = (
      owner: owner,
      id: pending.id,
      revision: pending.revision,
      session: _session,
    );
    setState(() {
      _examples = const [];
      _selected = 0;
      _waiting = true;
    });
    try {
      if (await launchUrl(uri, mode: LaunchMode.externalApplication)) return;
    } catch (_) {
      // Keep the dialog available for a retry.
    }
    _clearLogin();
    throw const FormatException('无法打开授权页，请重新授权。');
  }

  Future<void> _submit() async {
    final raw = _url.text.trim();
    if (validateMcpServerUrl(raw) != null) {
      throw const FormatException('请填写服务方提供的 HTTPS 地址，去掉网址中的参数和凭据。');
    }
    final uri = Uri.parse(raw);
    final text = uri.toString();
    final official = _officialConnector(uri);
    if (official != null && widget.existing == null) {
      _catalogId = official;
      await _catalogLogin();
      return;
    }
    if (uri.host == 'github.com') {
      final remotes = await _cloud.resolveMcpRepository(text);
      if (!_active) return;
      if (remotes.isEmpty) {
        throw const FormatException('仓库没有声明可连接的远程 MCP 服务。请向开发者获取服务地址。');
      }
      setState(() => _remotes = remotes);
      return;
    }
    final token = _token.text.trim();
    if (_needsToken && token.isEmpty) {
      throw const FormatException('请填写服务方提供的访问令牌。');
    }
    final previous = Uri.tryParse(_pending?.url ?? '') == uri ? _pending : null;
    if (previous != null && token.isEmpty && previous.authMode == 'oauth') {
      await _login();
      return;
    }
    final draft = await _cloud.testMcpConnectionDraft(
      id: previous?.id,
      name: uri.host,
      url: text,
      bearerToken: token.isEmpty ? null : token,
    );
    if (!_active) return;
    final oauth =
        draft['status'] == 'needs_login' && draft['auth_mode'] == 'oauth';
    if (!oauth && draft['status'] == 'needs_login') {
      setState(() => _needsToken = true);
      if (token.isNotEmpty) throw const FormatException('未能验证访问令牌，请检查后重试。');
      return;
    }
    if (!oauth &&
        ((draft['tool_count'] as num?)?.toInt() ??
                (draft['tools'] as List?)?.length ??
                0) <=
            0) {
      throw const FormatException('服务未提供可用工具，请核对地址和权限。');
    }
    final name =
        previous?.name ??
        _marketField(draft['server_name']) ??
        _marketField(draft['name']) ??
        uri.host;
    final existingId = previous?.id ?? widget.existing?.id;
    final saved = await _cloud.saveMcpConnection(
      id: existingId,
      name: name,
      url: text,
      authMode: oauth ? 'oauth' : null,
      bearerToken: oauth || token.isEmpty ? null : token,
      // The first verified directory generates the description. Saving a
      // draft description here would mark it as a manual override.
    );
    if (!_active) return;
    _token.clear();
    if (saved.id.isEmpty ||
        Uri.tryParse(saved.url) != uri ||
        (existingId != null && existingId != saved.id)) {
      throw const FormatException('连接信息已变化，请返回后重新检查。');
    }
    _pending = saved;
    if (oauth) {
      await _login();
    } else {
      await _testExisting();
    }
  }

  Future<void> _verify() async {
    final target = _pending;
    final hint = _loginHint;
    final id = hint?.id ?? target?.id;
    if (id == null) return;
    _cloud.invalidateMarketCache('connections');
    final connection = (await _cloud.listMcpConnections())
        .where(
          (c) =>
              c.id == id &&
              (target == null ||
                  Uri.tryParse(c.url) == Uri.tryParse(target.url)),
        )
        .firstOrNull;
    if (!_active) return;
    if (hint != null) {
      if (connection == null || connection.authMode != 'oauth') {
        throw const FormatException('找不到原来的授权连接，请返回后重新选择服务。');
      }
      _pending = connection;
      if (hint.revision != null &&
          (connection.revision ?? 0) <= hint.revision!) {
        throw const FormatException('尚未收到新的授权，请完成授权或重试。');
      }
      if (connection.enabled &&
          connection.status == McpInstallationState.failed) {
        // Login may have completed while tool discovery was unavailable.
        // Retry discovery on the saved connection instead of polling a failed status.
        _clearLogin();
        throw const FormatException('暂时无法获取工具，请重试检查连接。');
      }
    }
    if (connection == null || !connection.enabled || !connection.isReady) {
      if (_waiting) throw const FormatException('授权尚未完成，请返回授权页或重新授权。');
      throw const FormatException('服务尚未连接，请检查地址和授权后重试。');
    }
    final tools = await _cloud.readMcpTools(connection.id);
    if (!_active) return;
    if (tools.isEmpty ||
        (connection.toolCount ?? connection.tools.length) <= 0) {
      if (hint != null) _clearLogin();
      throw const FormatException('当前账号还没有可用工具，请检查授权范围。');
    }
    _clearLogin();
    setState(() {
      _waiting = false;
      _pending = connection;
      _examples = _connectionExamples(connection, tools);
    });
  }

  void _changeUrl(String _) {
    _remotes = const [];
    _token.clear();
    setState(() {
      _needsToken = false;
      _pending = null;
      _problem = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_examples.isNotEmpty) {
      final c = _pending!;
      return _ToolDialog(
        title: '已连接${c.name}',
        subtitle: '选择一个示例带入聊天，可以修改后再发送。',
        busy: _busy,
        problem: _problem,
        actions: _dialogActions(
          c.catalogId == null ? '查看我的插件' : '查看已安装',
          _busy ? null : () => Navigator.pop(context, (id: c.id, prompt: null)),
          '带入聊天',
          _busy
              ? null
              : () => Navigator.pop(context, (
                  id: c.id,
                  prompt: _examples[_selected],
                )),
        ),
        children: [
          for (final (i, prompt) in _examples.indexed)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(
                prompt,
                style: const TextStyle(fontSize: 15, height: 1.5),
              ),
              leading: Icon(
                _selected == i
                    ? Icons.check_circle_rounded
                    : Icons.circle_outlined,
                color: _selected == i ? _blue : marketMuted,
              ),
              selected: _selected == i,
              onTap: () => setState(() => _selected = i),
            ),
          if (c.authMode == 'oauth')
            TextButton(
              onPressed: _busy ? null : () => _run(_login),
              child: const Text('重新授权'),
            ),
        ],
      );
    }
    if (_waiting) {
      return _ToolDialog(
        title: _loginHint == null ? '连接${_pending?.name ?? '服务'}' : '登录并授权',
        subtitle: _loginHint != null
            ? '在服务方页面完成授权，再返回 π。'
            : _busy
            ? '正在核实连接和权限。'
            : '可重试检查，也可以重新授权。',
        busy: _busy,
        problem: _problem,
        actions: _dialogActions(
          '取消',
          _busy ? null : _back,
          _busy ? '正在检查' : '检查连接',
          _busy
              ? null
              : () => _run(_loginHint == null ? _testExisting : _verify),
        ),
        children: [
          if (_pending != null)
            TextButton(
              onPressed: _busy ? null : () => _run(_login),
              child: const Text('重新授权'),
            ),
        ],
      );
    }
    if (_catalogId != null || widget.resumedLogin != null || widget.login) {
      return _ToolDialog(
        title: _catalogId == null
            ? '检查授权'
            : _catalogId == 'feishu'
            ? '连接飞书'
            : '连接 GitHub MCP',
        busy: _busy,
        problem: _problem,
        subtitle: _busy ? '正在检查账号和连接状态。' : null,
        actions: _dialogActions(
          '取消',
          _busy ? null : _back,
          '重试',
          _busy
              ? null
              : () => _run(
                  _catalogId != null
                      ? _catalogLogin
                      : widget.login
                      ? _login
                      : _verify,
                ),
        ),
        children: const [],
      );
    }
    if (_remotes.isNotEmpty) {
      return _ToolDialog(
        title: '确认服务地址',
        subtitle: '请确认你信任该仓库提供的服务，再选择地址继续。',
        busy: _busy,
        children: [
          for (final remote in _remotes)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(Uri.parse(remote).host),
              subtitle: Text(remote),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: _busy
                  ? null
                  : () {
                      _url.text = remote;
                      _changeUrl(remote);
                      _run(_submit);
                    },
            ),
          TextButton(
            onPressed: () => setState(() => _remotes = const []),
            child: const Text('返回'),
          ),
        ],
      );
    }

    return _ToolDialog(
      title: 'MCP连接器接入',
      subtitle: '粘贴 MCP 服务地址或 GitHub 仓库链接',
      problem: _problem,
      busy: _busy,
      actions: _dialogActions(
        '取消',
        _busy ? null : _back,
        _busy ? '正在检查' : '继续',
        _busy ? null : () => _run(_submit),
      ),
      children: [
        _linkInput(
          _url,
          hint: 'https://docs.example.com/mcp',
          label: '链接',
          enabled: !_busy,
          onChanged: _changeUrl,
          onClear: () {
            _url.clear();
            _changeUrl('');
          },
        ),
        if (_needsToken) ...[
          const SizedBox(height: 14),
          TextField(
            controller: _token,
            obscureText: true,
            enabled: !_busy,
            autocorrect: false,
            enableSuggestions: false,
            enableIMEPersonalizedLearning: false,
            decoration: const InputDecoration(labelText: '访问令牌'),
          ),
        ] else if (_problem != null &&
            Uri.tryParse(_url.text.trim())?.host != 'github.com')
          TextButton(
            onPressed: () => setState(() {
              _needsToken = true;
              _problem = null;
            }),
            child: const Text('此服务需要访问令牌'),
          ),
      ],
    );
  }
}
