part of 'extension_market_page.dart';

const _githubCatalogId = 'github-repositories-readonly';

String? _officialConnector(Uri uri) {
  if (uri.hasPort && uri.port != 443) return null;
  final path = uri.path.replaceFirst(RegExp(r'/$'), '');
  if ((uri.host == 'github.com' &&
          path.toLowerCase().replaceFirst(RegExp(r'\.git$'), '') ==
              '/github/github-mcp-server') ||
      (uri.host == 'api.githubcopilot.com' &&
          path == '/mcp/x/repos/readonly')) {
    return _githubCatalogId;
  }
  return null;
}

const _githubExamples = [
  "我刚学 Python，读一下 TheAlgorithms/Python 的项目说明，告诉我怎么找排序的例题。",
  "帮我看看 flutter/flutter 最近 5 次提交，用初学者能懂的话讲讲改了什么。",
  "我要学二分查找，帮我在 TheAlgorithms/Python 里找到对应的示例文件。",
];

// Exact read actions only. A substring like "search" also occurs in write operations.
(String, String)? _studyReadTool(String name) => switch (name
    .toLowerCase()
    .replaceAll('-', '_')) {
  'search_doc' ||
  'search_docs' ||
  'search_documents' => ('按关键词查找已获授权的文档', '帮我搜索标题中有「读书会」的文档，列出相关结果。'),
  'list_calendars' ||
  'list_calendar' => ('列出可以查看的日历', '帮我列出可以查看的日历，我想找上课和考试安排。'),
  'list_projects' || 'list_project' => ('列出有权查看的项目', '我在找小组作业，帮我按名称列出能查看的项目。'),
  _ => null,
};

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
  if (catalogId == _githubCatalogId) {
    final examples = [
      if (names.contains('get_file_contents')) _githubExamples[0],
      if (names.contains('list_commits')) _githubExamples[1],
      if (names.contains('search_code')) _githubExamples[2],
    ];
    if (names.contains('search_repositories') && examples.length < 3) {
      examples.add('帮我找介绍排序算法的 Python 教学仓库，先列出项目名称。');
    }
    if (names.contains('list_branches') && examples.length < 3) {
      examples.add('帮我列出这个课程仓库的分支，我想找本周实验用的版本。');
    }
    if (examples.isNotEmpty) return examples;
  }
  final examples = <String>{
    for (final name in names)
      if (_studyReadTool(name) case final read?) read.$2,
  };
  if (examples.isEmpty) examples.add('我在准备下周的课堂展示，能用这个工具做什么？请举个例子。');
  return examples.take(3).toList();
}

typedef _ConnectionResult = ({String id, String? prompt});
typedef PendingMcpLogin = ({
  String id,
  int? revision,
  String? attemptId,
  String owner,
  int session,
  String? status,
});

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
        attemptId: login.attemptId,
        owner: owner,
        session: session,
        status: uri.queryParameters['status'],
      ),
    );
  } catch (_) {
    return null;
  }
}

/// The Agent already confirmed this endpoint. Only a live, matching tool
/// directory can resume the request, and no browser result can change it.
Future<McpConnectionRecord?> showMcpAuthorization(
  BuildContext context, {
  required CapabilityCloudSync cloud,
  required String name,
  required Uri? endpoint,
  required String? catalogId,
  required McpConnectionRecord? existing,
  required bool Function() isCurrent,
}) async {
  if (!isCurrent() ||
      (endpoint == null && existing == null && catalogId == null)) {
    return null;
  }
  final session = cloud.emailSessionRevision.value;
  final result = await _marketDialog<McpConnectionRecord>(
    context,
    (_) => _ConnectDialog(
      cloud: cloud,
      existing: existing,
      catalogId: catalogId,
      fixedEndpoint: endpoint,
      fixedName: name,
      isCurrent: isCurrent,
    ),
  );
  return isCurrent() && session == cloud.emailSessionRevision.value
      ? result
      : null;
}

enum _AuthStep {
  address,
  checking,
  choose,
  token,
  login,
  waiting,
  unavailable,
  cancelled,
  failed,
  ready,
}

class _ConnectDialog extends StatefulWidget {
  const _ConnectDialog({
    required this.cloud,
    this.catalogId,
    this.catalog = const [],
    this.existing,
    this.fixedEndpoint,
    this.fixedName,
    this.isCurrent,
    this.resumedLogin,
    this.onAttemptFinished,
  });
  final CapabilityCloudSync cloud;
  final List<McpCatalogEntry> catalog;
  final String? catalogId;
  final McpConnectionRecord? existing;
  final PendingMcpLogin? resumedLogin;
  final Uri? fixedEndpoint;
  final String? fixedName;
  final bool Function()? isCurrent;
  final void Function(String id, String? problem)? onAttemptFinished;
  @override
  State<_ConnectDialog> createState() => _ConnectDialogState();
}

class _ConnectDialogState extends State<_ConnectDialog>
    with WidgetsBindingObserver {
  final _url = TextEditingController(), _token = TextEditingController();
  CapabilityCloudSync get _cloud => widget.cloud;
  late final int _session;
  late _AuthStep _step;
  String? _catalogId;
  McpCatalogEntry? _entry;
  List<String> _remotes = const [];
  Set<String> _methods = const {};
  String? _problem, _resourceMetadata, _oauthHint, _serviceName;
  McpConnectionRecord? _pending;
  PendingMcpLogin? _loginHint;
  Uri? _authorization;
  String? _returnStatus;
  bool _busy = false, _checkQueued = false;
  List<String> _examples = const [];
  int _selected = 0;
  StreamSubscription<Uri>? _links;

  bool get _fromAgent => widget.isCurrent != null;
  bool get _active =>
      mounted &&
      _session == _cloud.emailSessionRevision.value &&
      (widget.isCurrent?.call() ?? true);
  String get _host => Uri.tryParse(_url.text.trim())?.host ?? '';
  String get _name =>
      _entry?.name ??
      _pending?.name ??
      widget.fixedName ??
      _serviceName ??
      (_host.isEmpty ? '服务' : _host);
  String get _provider =>
      _name.replaceFirst(RegExp(r'\s+MCP$', caseSensitive: false), '');
  String get _title =>
      '连接${RegExp(r'^[A-Za-z0-9]').hasMatch(_name) ? ' ' : ''}$_name';
  bool get _multi => _methods.contains('bearer') && _methods.contains('oauth');
  bool get _github =>
      _catalogId == _githubCatalogId && _host == 'api.githubcopilot.com';
  String? get _icon => marketCatalogIconPath(_catalogId);

  @override
  void initState() {
    super.initState();
    _session = _cloud.emailSessionRevision.value;
    _pending = widget.existing;
    _catalogId = widget.catalogId ?? _pending?.catalogId;
    _entry = widget.catalog.where((e) => e.id == _catalogId).firstOrNull;
    _url.text = widget.fixedEndpoint?.toString() ?? _pending?.url ?? '';
    _loginHint = widget.resumedLogin;
    _returnStatus = _loginHint?.status;
    _step = _loginHint != null
        ? _AuthStep.waiting
        : _catalogId != null || _pending != null || _fromAgent
        ? _AuthStep.checking
        : _AuthStep.address;
    if (_step != _AuthStep.address) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_active) unawaited(_run(_loginHint == null ? _begin : _verify));
      });
    }
    _cloud.emailSessionRevision.addListener(_accountChanged);
    WidgetsBinding.instance.addObserver(this);
    _links = AppLinks().uriLinkStream.listen((uri) {
      if (isMarketMcpReturn(uri)) {
        _authorizationReturned(uri.queryParameters['status']);
      }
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

  void _authorizationReturned([String? status]) {
    if (!_active || _loginHint == null) return;
    if (status != null) _returnStatus = status;
    if (_busy) {
      _checkQueued = true;
    } else {
      unawaited(_run(_verify));
    }
  }

  void _clearLogin() {
    final login = _loginHint;
    _loginHint = null;
    _returnStatus = null;
    _authorization = null;
    _checkQueued = false;
    if (login != null) {
      CapabilityStore.instance
          .clearMcpLogin(login.owner, login.id, attemptId: login.attemptId)
          .ignore();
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

  void _close() {
    if (_busy) return;
    final login = _loginHint;
    final state = _authorization?.queryParameters['state'];
    if (!_active || login == null || state == null || state.isEmpty) {
      _clearLogin();
      Navigator.pop(context);
      return;
    }
    unawaited(
      _run(() async {
        // Old hosts do not support cancellation. A lost response must not
        // trap the user or be presented as a confirmed revocation.
        var confirmed = false;
        try {
          confirmed = await _cloud.cancelMcpLogin(login.id, state);
        } catch (_) {
          // The caller still gets a fresh connection list when we close.
        }
        if (!mounted || !_active) return;
        _clearLogin();
        if (!confirmed) {
          AppToast.show(context, '未能确认取消结果，请关闭浏览器授权页并检查连接状态。');
        }
        Navigator.pop(context);
      }),
    );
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
      if (_active) _problem = error.message;
    } catch (error) {
      if (_active) _handleError(error);
    } finally {
      if (_active) {
        setState(() => _busy = false);
        final key = _catalogId ?? _pending?.id;
        if (key != null) widget.onAttemptFinished?.call(key, _problem);
        if (_checkQueued) {
          _checkQueued = false;
          _authorizationReturned();
        }
      } else if (mounted && ModalRoute.isCurrentOf(context) == true) {
        Navigator.pop(context);
      }
    }
  }

  void _handleError(Object error) {
    final response = error is CapabilityCloudResponseError ? error : null;
    // Older hosts returned a human-readable reason only. Never copy raw
    // response bodies, provider errors or credential values into the dialog.
    final code = response?.code;
    final legacyLogin = _step == _AuthStep.login && code == null;
    final githubNotConfigured =
        legacyLogin && _github && response?.message == 'GitHub 登录尚未配置';
    final legacyUnavailable =
        legacyLogin &&
        response?.status == 400 &&
        response?.message == '授权服务暂不可用';
    if (code == 'oauth_unavailable' ||
        code == 'oauth_registration_required' ||
        code == 'invalid_redirect_uri' ||
        githubNotConfigured ||
        legacyUnavailable) {
      _step = _AuthStep.unavailable;
      _problem = switch (code) {
        'oauth_registration_required' => '此服务需要先为 π 注册登录应用，请联系管理员。',
        'invalid_redirect_uri' => '$_provider未接受 π 的授权回调地址，需要更新连接配置。',
        _
            when githubNotConfigured ||
                (_github && code == 'oauth_unavailable') =>
          'GitHub 账号授权暂未开放，请稍后重试。',
        _ when legacyUnavailable => 'π 服务暂时无法获取授权链接，无需重新登录 π。',
        _ when _multi => '你可以改用访问令牌连接。',
        _ => '连接配置有误，无需重新登录 π。',
      };
      return;
    }
    _problem = switch (code) {
      _ when response?.message == '服务器凭据加密密钥未配置，请联系管理员修复服务端配置' =>
        'π 服务端尚未配置凭据加密，请联系管理员。',
      'invalid_token'
          when _step == _AuthStep.token || _pending?.authMode == 'bearer' =>
        '令牌无效或已过期，请更换后重试',
      'invalid_token' => '账号授权已失效，请重新授权。',
      'insufficient_scope' => '权限不足，请检查授权范围后重试。',
      'no_tools' => '当前账号还没有可用工具，请检查授权范围。',
      'service_maintenance' => '服务更新中，请稍后重试。',
      'connection_failed' => '暂时无法连接该服务，请检查地址和服务状态后重试。',
      _
          when response?.status == 401 ||
              (error is StateError && error.message == '请先登录个人账号') =>
        '请先登录 π 后再连接。',
      _ when response?.status == 409 => '连接已变化，请返回后重新选择。',
      _ when _step == _AuthStep.address && _host == 'github.com' =>
        '无法读取公开仓库，请检查链接，或直接粘贴 MCP 服务地址。',
      _ when _step == _AuthStep.login => '暂时无法获取授权链接，请稍后重试。',
      _ when _step == _AuthStep.token => '暂时无法验证令牌，请检查网络后重试。',
      _ => '暂时无法核实连接，请检查网络后重试。',
    };
  }

  Future<void> _loadEntry(String id) async {
    if (_entry?.id == id) return;
    final catalog = widget.catalog.isEmpty
        ? await _cloud.listMcpCatalog()
        : widget.catalog;
    if (_active) _entry = catalog.where((entry) => entry.id == id).firstOrNull;
  }

  void _bind(McpConnectionRecord connection) {
    final endpoint = Uri.tryParse(connection.url);
    final expected =
        widget.fixedEndpoint ??
        (_pending == null ? null : Uri.tryParse(_pending!.url));
    final catalogUrl = _entry?.url;
    if (connection.id.isEmpty ||
        validateMcpServerUrl(connection.url) != null ||
        (expected != null && expected != endpoint) ||
        (catalogUrl != null && Uri.tryParse(catalogUrl) != endpoint) ||
        (_pending != null &&
            (_pending!.id != connection.id ||
                _pending!.catalogId != connection.catalogId)) ||
        (_catalogId != null && _catalogId != connection.catalogId)) {
      throw const FormatException('连接信息已变化，请返回后重新选择服务。');
    }
    if (!connection.enabled) throw const FormatException('此插件已停用，请先在「我的」中启用。');
    _pending = connection;
    _catalogId = connection.catalogId;
    _url.text = connection.url;
    // Saved auth_mode describes one grant. Preserve all choices explicitly
    // offered by the catalog or by the current custom endpoint's preview.
    if (_catalogId == _githubCatalogId) {
      // Old drafts can still describe a token or offer both methods.
      _methods = const {'oauth'};
    } else if (_entry != null || _methods.isEmpty) {
      _methods = _entry?.authMethods ?? {connection.authMode};
    }
  }

  Future<void> _begin() async {
    _step = _AuthStep.checking;
    final id = _catalogId;
    if (id != null) {
      await _loadEntry(id);
      if (!_active) return;
      final known =
          _pending ??
          (await _cloud.listMcpConnections())
              .where((c) => c.catalogId == id)
              .firstOrNull;
      if (!_active) return;
      final connection = known ?? await _cloud.installMcp(id);
      if (!_active) return;
      _bind(connection);
    } else if (_pending case final current?) {
      _bind(current);
    } else {
      await _submit();
      return;
    }
    final connection = _pending!;
    if (connection.isUsable ||
        _methods.contains('none') ||
        (connection.status == McpInstallationState.failed &&
            connection.hasBearerToken)) {
      await _testExisting();
    } else {
      await _chooseMethod();
    }
  }

  Future<void> _chooseMethod() async {
    if (_multi || (_fromAgent && _methods.contains('oauth'))) {
      _step = _AuthStep.choose;
    } else if (_methods.contains('oauth')) {
      await _login();
    } else if (_methods.contains('bearer')) {
      _step = _AuthStep.token;
    } else {
      throw const FormatException('暂时无法识别授权方式，请向服务方确认。');
    }
  }

  Future<void> _submit() async {
    final raw = _url.text.trim();
    if (validateMcpServerUrl(raw) != null) {
      throw const FormatException('请填写服务方提供的 HTTPS 地址，去掉网址中的参数和凭据。');
    }
    final uri = Uri.parse(raw);
    final text = uri.toString();
    if (!_fromAgent && _pending == null) {
      _catalogId =
          _officialConnector(uri) ??
          widget.catalog
              .where((item) => Uri.tryParse(item.url ?? '') == uri)
              .firstOrNull
              ?.id;
      if (_catalogId != null) {
        _entry = widget.catalog.where((e) => e.id == _catalogId).firstOrNull;
        await _begin();
        return;
      }
      if (uri.host == 'github.com') {
        final remotes = await _cloud.resolveMcpRepository(text);
        if (!_active) return;
        if (remotes.isEmpty) {
          throw const FormatException('仓库没有声明可连接的远程 MCP 服务。请向开发者获取服务地址。');
        }
        _remotes = remotes;
        return;
      }
    }
    final draft = await _cloud.testMcpConnectionDraft(
      name: uri.host,
      url: text,
    );
    if (!_active) return;
    _serviceName =
        _marketField(draft['server_name']) ?? _marketField(draft['name']);
    if (draft['status'] == 'needs_login') {
      final catalogId = _marketField(draft['catalog_id']);
      if (catalogId != null && _pending == null) {
        // An endpoint supplied by a task is immutable. Only upgrade it to
        // a market connection when its canonical address matches exactly.
        final catalog = await _cloud.listMcpCatalog();
        if (!_active) return;
        _entry = catalog
            .where((item) => item.id == catalogId && item.url == text)
            .firstOrNull;
        if (_entry == null) throw const FormatException('连接信息已变化，请返回后重新选择服务。');
        _catalogId = catalogId;
        await _begin();
        return;
      }
      _methods = mcpAuthMethods(draft);
      _resourceMetadata = _marketField(draft['resource_metadata']);
      _oauthHint = _marketField(draft['oauth_hint']);
      // A cancelled custom OAuth attempt already owns a server-side draft.
      // Never replace a working account or guess between several matches.
      if (!_fromAgent && _pending == null && _methods.contains('oauth')) {
        final drafts = (await _cloud.listMcpConnections()).where(
          (c) =>
              c.catalogId == null &&
              c.enabled &&
              !c.hasConnected &&
              c.authMode == 'oauth' &&
              Uri.tryParse(c.url) == uri,
        );
        if (!_active) return;
        if (drafts.length == 1) {
          final existing = drafts.single;
          _bind(existing);
          if (existing.status == McpInstallationState.failed &&
              existing.hasBearerToken) {
            await _testExisting();
            return;
          }
        }
      }
      await _chooseMethod();
      return;
    }
    _requireTools(draft);
    if (_pending != null) {
      // An anonymous retest and discovery disagree. Let the user retry once
      // the service settles rather than resaving or recursing into /test.
      throw const FormatException('服务的授权要求已变化，请重新检查连接。');
    }
    await _save();
    if (_active) await _testExisting();
  }

  void _requireTools(Map<String, dynamic> data) {
    final count =
        (data['tool_count'] as num?)?.toInt() ??
        (data['tools'] as List?)?.length ??
        0;
    if (count <= 0 ||
        !const {null, 'preview', 'ready'}.contains(data['status'])) {
      throw const FormatException('当前账号还没有可用工具，请检查授权范围。');
    }
  }

  Future<void> _save({String? token, bool oauth = false}) async {
    final target = Uri.parse(_url.text.trim());
    final previous = _pending;
    final saved = await _cloud.saveMcpConnection(
      id: previous?.id,
      revision: previous?.revision,
      name: previous?.name ?? _name,
      url: target.toString(),
      authMode: oauth
          ? 'oauth'
          : token != null
          ? 'bearer'
          : 'none',
      bearerToken: token,
      resourceMetadata: oauth ? _resourceMetadata : null,
      oauthHint: oauth ? _oauthHint : null,
    );
    if (!_active) return;
    if (Uri.tryParse(saved.url) != target || saved.catalogId != _catalogId) {
      throw const FormatException('连接信息已变化，请返回后重新检查。');
    }
    _bind(saved);
    _oauthHint = null;
    _token.clear();
  }

  Future<void> _verifyToken() async {
    final token = _token.text.trim();
    if (!_methods.contains('bearer') || token.isEmpty) {
      throw const FormatException('请填写服务方提供的访问令牌。');
    }
    final draft = await _cloud.testMcpConnectionDraft(
      id: _pending?.id,
      name: _name,
      url: Uri.parse(_url.text.trim()).toString(),
      bearerToken: token,
    );
    if (!_active) return;
    if (draft['status'] == 'needs_login') {
      throw const FormatException('令牌无效或已过期，请更换后重试');
    }
    _requireTools(draft);
    _serviceName = _marketField(draft['server_name']) ?? _serviceName;
    await _save(token: token);
    if (!_active) return;
    _step = _AuthStep.checking;
    if (_pending!.isUsable && _pending!.authMode == 'bearer') {
      await _verify();
    } else {
      await _testExisting();
    }
  }

  Future<void> _login() async {
    _step = _AuthStep.login;
    _token.clear();
    final previous = _pending;
    // Upgrade an anonymous record in place. A fresh discovery hint may also
    // update an unfinished draft, but must never replace an existing grant.
    if (previous == null ||
        (previous.catalogId == null &&
            !previous.hasBearerToken &&
            (previous.authMode == 'none' ||
                (!previous.hasConnected && _oauthHint != null)))) {
      await _save(oauth: true);
    }
    if (!_active) return;
    final pending = _pending!;
    final owner = await _cloud.capabilityOwnerEmail;
    if (!_active) return;
    if (owner == null) throw const FormatException('请先登录个人账号。');
    final attempt = await _cloud.beginMcpLogin(pending.id);
    final uri = attempt.uri;
    final revision = attempt.revision ?? pending.revision;
    if (!_active) return;
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty) {
      throw const FormatException('未取得有效的授权页面，请重试。');
    }
    await CapabilityStore.instance.rememberMcpLogin(
      owner,
      pending,
      revision: revision,
      attemptId: attempt.attemptId,
    );
    if (!_active) {
      CapabilityStore.instance
          .clearMcpLogin(owner, pending.id, attemptId: attempt.attemptId)
          .ignore();
      return;
    }
    _loginHint = (
      owner: owner,
      id: pending.id,
      revision: revision,
      attemptId: attempt.attemptId,
      session: _session,
      status: null,
    );
    _authorization = uri;
    setState(() {
      _step = _AuthStep.waiting;
      _examples = const [];
      _selected = 0;
    });
    await _openAuthorization();
  }

  Future<void> _openAuthorization() async {
    final uri = _authorization;
    if (uri == null) return _login();
    try {
      if (await launchUrl(uri, mode: LaunchMode.externalApplication)) return;
    } catch (_) {
      // Keep the same state/PKCE attempt available for another browser launch.
    }
    throw const FormatException('无法打开授权页，请重试。');
  }

  Future<void> _testExisting() async {
    final target = _pending;
    if (target == null) return;
    _step = _AuthStep.checking;
    late final Map<String, dynamic> result;
    try {
      result = await _cloud.testMcpConnection(target.id);
    } on CapabilityCloudResponseError catch (error) {
      // A failed live check updates the saved status and revision. Use that
      // version when the user repairs the credential from this same dialog.
      final rediscover =
          error.code == 'auth_required' &&
          target.catalogId == null &&
          target.authMode == 'none' &&
          !target.hasBearerToken;
      if (_active &&
          const {
            'auth_required',
            'invalid_token',
            'insufficient_scope',
            'connection_failed',
            'no_tools',
          }.contains(error.code)) {
        final current = (await _cloud.listMcpConnections())
            .where((c) => c.id == target.id)
            .firstOrNull;
        if (!_active) return;
        if (current != null &&
            (current.status == McpInstallationState.failed ||
                current.needsLogin)) {
          _bind(current);
          if (rediscover &&
              current.authMode == 'none' &&
              !current.hasBearerToken &&
              current.revision != null) {
            await _submit();
            return;
          }
        }
      }
      rethrow;
    }
    if (!_active) return;
    if (result['connection_id'] != target.id) {
      throw const FormatException('连接信息已变化，请返回后重新选择服务。');
    }
    _requireTools(result);
    await _verify();
  }

  Future<void> _verify() async {
    final hint = _loginHint;
    final id = hint?.id ?? _pending?.id;
    if (id == null) return;
    _cloud.invalidateMarketCache('connections');
    final connection = (await _cloud.listMcpConnections())
        .where((c) => c.id == id)
        .firstOrNull;
    if (!_active) return;
    if (connection == null) {
      throw const FormatException('找不到原来的授权连接，请返回后重新选择服务。');
    }
    if (_pending == null && connection.catalogId != null) {
      await _loadEntry(connection.catalogId!);
      if (!_active) return;
    }
    _bind(connection);
    if (hint != null) {
      final advanced =
          hint.revision == null || (connection.revision ?? 0) > hint.revision!;
      // Renaming or authorizing from another device can advance the revision.
      // Only the trusted server can confirm this attempt. Older hosts omit
      // both IDs and still require a newer OAuth grant and live tools.
      if (!advanced ||
          hint.attemptId != connection.attemptId ||
          connection.authMode != 'oauth' ||
          connection.needsLogin) {
        if (_returnStatus == 'cancelled' || _returnStatus == 'failed') {
          _step = _returnStatus == 'cancelled'
              ? _AuthStep.cancelled
              : _AuthStep.failed;
          _clearLogin();
          if (_step == _AuthStep.failed) _problem = '授权未完成，请重新授权。';
          return;
        }
        throw const FormatException('尚未收到新的授权，请完成授权或重试。');
      }
      if (connection.status == McpInstallationState.failed) {
        _clearLogin();
        _step = _AuthStep.checking;
        throw const FormatException('暂时无法获取工具，请重试检查连接。');
      }
    }
    if (!connection.isReady) {
      throw const FormatException('服务尚未连接，请检查地址和授权后重试。');
    }
    final tools = await _cloud.readMcpTools(connection.id);
    if (!_active) return;
    if (tools.isEmpty || !connection.isUsable) {
      _clearLogin();
      _step = _AuthStep.checking;
      throw const FormatException('当前账号还没有可用工具，请检查授权范围。');
    }
    _clearLogin();
    if (_fromAgent && mounted) {
      Navigator.pop(context, connection);
      return;
    }
    _step = _AuthStep.ready;
    _examples = _connectionExamples(connection, tools);
  }

  void _changeUrl(String _) {
    _token.clear();
    setState(() {
      _step = _AuthStep.address;
      _remotes = const [];
      _methods = const {};
      _catalogId = null;
      _entry = null;
      _serviceName = null;
      _resourceMetadata = null;
      _oauthHint = null;
      _pending = null;
      _problem = null;
    });
  }

  void _go(_AuthStep step) {
    FocusManager.instance.primaryFocus?.unfocus();
    _token.clear();
    setState(() {
      _step = step;
      _problem = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final canReturn =
        _multi ||
        (!_fromAgent && widget.existing == null && widget.catalogId == null);
    const personalToken = '使用访问令牌';
    switch (_step) {
      case _AuthStep.address:
        if (_remotes.isNotEmpty) {
          return _AuthPanel(
            title: '确认服务地址',
            iconAsset: null,
            busy: _busy,
            onClose: _close,
            subtitle: '请确认你信任该仓库提供的服务，再选择地址继续。',
            problem: _problem,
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
                onPressed: _busy ? null : () => _changeUrl(''),
                child: const Text('返回'),
              ),
            ],
          );
        }
        return _AuthPanel(
          title: '接入 MCP 连接器',
          iconAsset: null,
          busy: _busy,
          onClose: _close,
          subtitle: '粘贴 MCP 服务地址或 GitHub 仓库链接',
          secondary: '取消',
          onSecondary: _close,
          primary: _busy ? '正在检查' : '继续',
          onPrimary: () => _run(_submit),
          children: [
            _AuthInput(
              controller: _url,
              busy: _busy,
              onChanged: _changeUrl,
              error: _problem,
            ),
          ],
        );
      case _AuthStep.choose:
        return _AuthPanel(
          title: _title,
          iconAsset: _icon,
          busy: _busy,
          onClose: _close,
          subtitle: _fromAgent ? _url.text : null,
          problem: _problem,
          children: [
            _AuthOption(
              art: _AuthArt.browser,
              title: _multi ? '用 $_provider 账号授权' : '登录授权',
              subtitle: '前往 $_provider 确认访问权限',
              onTap: _busy ? null : () => _run(_login),
            ),
            if (_multi)
              _AuthOption(
                art: _AuthArt.key,
                title: personalToken,
                subtitle: '填写服务方提供的访问令牌',
                onTap: _busy ? null : () => _go(_AuthStep.token),
              ),
          ],
        );
      case _AuthStep.token:
        return _AuthPanel(
          title: personalToken,
          iconAsset: _icon,
          busy: _busy,
          onClose: _close,
          subtitle: _fromAgent ? _url.text : _host,
          secondary: canReturn ? '返回' : '取消',
          onSecondary: !canReturn
              ? _close
              : _multi
              ? () => _go(_AuthStep.choose)
              : () => _changeUrl(''),
          primary: _busy
              ? '正在验证'
              : _problem == null
              ? '验证并连接'
              : '重新验证',
          onPrimary: () => _run(_verifyToken),
          children: [
            _AuthInput(
              controller: _token,
              token: true,
              error: _problem,
              busy: _busy,
              onChanged: (_) {
                if (_problem != null) setState(() => _problem = null);
              },
            ),
          ],
        );
      case _AuthStep.unavailable:
        return _AuthPanel(
          title: _title,
          iconAsset: _icon,
          busy: _busy,
          onClose: _close,
          secondary: _multi ? '取消' : null,
          onSecondary: _close,
          primary: _multi ? personalToken : '知道了',
          onPrimary: _multi ? () => _go(_AuthStep.token) : _close,
          children: [
            _AuthOption(
              art: _multi ? _AuthArt.browser : _AuthArt.warning,
              title: _multi ? '账号授权暂不可用' : '$_provider授权暂不可用',
              subtitle: _problem!,
            ),
          ],
        );
      case _AuthStep.waiting:
        return _AuthPanel(
          title: _title,
          iconAsset: _icon,
          busy: _busy,
          onClose: _close,
          secondary: '取消',
          onSecondary: _close,
          problem: _problem,
          primary: _busy ? '正在检查' : '检查连接',
          onPrimary: () => _run(_verify),
          children: [
            _AuthOption(
              art: _AuthArt.waiting,
              title: '请在$_provider完成授权',
              subtitle: '授权后返回 π，自动检查可用工具',
              link: '重新打开授权页',
              onLink: _busy ? null : () => _run(_openAuthorization),
            ),
          ],
        );
      case _AuthStep.cancelled:
      case _AuthStep.failed:
        final cancelled = _step == _AuthStep.cancelled;
        final useToken = !_multi && _methods.contains('bearer');
        return _AuthPanel(
          title: _title,
          iconAsset: _icon,
          busy: _busy,
          onClose: _close,
          secondary: '关闭',
          onSecondary: _close,
          primary: useToken ? personalToken : '重新授权',
          onPrimary: useToken ? () => _go(_AuthStep.token) : () => _run(_login),
          children: [
            _AuthOption(
              art: cancelled ? _AuthArt.waiting : _AuthArt.warning,
              title: cancelled ? '已取消授权' : '授权未完成',
              subtitle: _pending?.hasConnected == true
                  ? '原连接仍保留在「我的」。'
                  : '$_provider还没有加入「我的」。',
            ),
            if (_multi)
              TextButton(
                onPressed: _busy ? null : () => _go(_AuthStep.token),
                child: Text(personalToken),
              ),
          ],
        );
      case _AuthStep.login:
      case _AuthStep.checking:
        final checking = _step == _AuthStep.checking && _pending != null;
        return _AuthPanel(
          title: _title,
          iconAsset: _icon,
          busy: _busy,
          onClose: _close,
          subtitle: _problem == null
              ? (_step == _AuthStep.login ? '正在打开授权页' : '正在检查连接和可用工具')
              : null,
          problem: _problem,
          secondary: '取消',
          onSecondary: _close,
          primary: checking ? '检查连接' : '重试',
          onPrimary: () => _run(
            checking
                ? _testExisting
                : _step == _AuthStep.login
                ? _login
                : _begin,
          ),
          children: [
            if (!_busy && checking && _methods.contains('oauth'))
              TextButton(
                onPressed: () => _run(_login),
                child: const Text('重新授权'),
              ),
            if (!_busy && _methods.contains('bearer'))
              TextButton(
                onPressed: () => _go(_AuthStep.token),
                child: Text(personalToken),
              ),
          ],
        );
      case _AuthStep.ready:
        return _success(personalToken);
    }
  }

  Widget _success(String personalToken) {
    final c = _pending!;
    final phone = !isLearningTablet(context);
    return _ToolDialog(
      compact: phone,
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
        compact: phone,
      ),
      children: [
        RadioGroup<int>(
          groupValue: _selected,
          onChanged: (i) {
            if (i != null) setState(() => _selected = i);
          },
          child: Column(
            children: [
              for (final (i, prompt) in _examples.indexed)
                RadioListTile<int>(
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    prompt,
                    style: TextStyle(
                      fontSize: phone ? LearningPhone.label : 15,
                      height: 1.5,
                    ),
                  ),
                  value: i,
                ),
            ],
          ),
        ),
        if (_multi)
          TextButton(
            onPressed: _busy ? null : () => _go(_AuthStep.choose),
            child: const Text('更换连接方式'),
          )
        else if (_methods.contains('oauth'))
          TextButton(
            onPressed: _busy ? null : () => _run(_login),
            child: const Text('重新授权'),
          )
        else if (_methods.contains('bearer'))
          TextButton(
            onPressed: _busy ? null : () => _go(_AuthStep.token),
            child: Text(c.authMode == 'bearer' ? '更换令牌' : personalToken),
          ),
      ],
    );
  }
}
