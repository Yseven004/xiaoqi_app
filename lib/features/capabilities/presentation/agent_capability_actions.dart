import 'dart:async';

import 'package:app_links/app_links.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../pages/extension_market_page.dart';
import '../../../widgets/pi_press_theme.dart';
import '../data/capability_cloud_sync.dart';
import '../data/capability_models.dart';
import 'market_ui.dart';

Future<bool?> showAgentCapabilityApproval(
  BuildContext context,
  Map<String, dynamic> interrupt,
) async {
  if (_text(interrupt['approval_hash']).isEmpty) return null;
  final title = _text(interrupt['title'], '确认本次操作');
  final description = _text(interrupt['description']);
  final source = _text(interrupt['source']);
  final action = _text(interrupt['action_label'], '确认');
  final details = interrupt['details'];
  final visibleDetails = details is Map
      ? _approvalDetails(details)
      : <String>[];
  return showDialog<bool>(
    context: context,
    requestFocus: false,
    barrierDismissible: false,
    barrierColor: marketBarrier,
    builder: (dialogContext) => Theme(
      data: PiPressTheme.data(marketTheme(context)),
      child: MarketDialog(
        title: title,
        actions: [
          marketDialogButton('暂不', () => Navigator.pop(dialogContext, false)),
          marketDialogButton(
            action,
            () => Navigator.pop(dialogContext, true),
            primary: true,
          ),
        ],
        children: [
          if (description.isNotEmpty) Text(description),
          if (source.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                '来源  $source',
                style: const TextStyle(color: marketMuted),
              ),
            ),
          for (final detail in visibleDetails)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(detail, style: const TextStyle(color: marketMuted)),
            ),
        ],
      ),
    ),
  );
}

List<String> _approvalDetails(Map details) {
  final version = _text(details['version']);
  final previous = _text(details['current_version']);
  final status = _text(details['status']);
  final warnings = details['warnings'];
  final components = details['components'];
  return [
    if (previous.isNotEmpty) '当前版本  $previous',
    if (version.isNotEmpty) '目标版本  $version',
    if (status.isNotEmpty) '可用性  $status',
    if (details['auth_mode'] == 'oauth') '需要在服务商页面登录授权。',
    if (warnings is List)
      for (final warning in warnings.whereType<String>().take(8))
        _text(warning),
    if (components is List)
      for (final component in components.whereType<Map>().take(8))
        if (component['status'] == 'partial' ||
            component['status'] == 'unsupported')
          '${_text(component['name'], '组件')}  ${component['status'] == 'partial' ? '需要配置' : '暂不支持'}'
              '${component['issues'] is List ? (component['issues'] as List).whereType<String>().take(3).map((issue) => '\n${_text(issue)}').join() : ''}',
  ];
}

String _text(Object? raw, [String fallback = '']) {
  final text = _value(raw);
  if (text.isEmpty) return fallback;
  return text.length <= 1000 ? text : '${text.substring(0, 1000)}…';
}

String _value(Object? raw) => raw is String ? raw.trim() : '';

Uri? _https(String value) {
  final uri = Uri.tryParse(value);
  return uri != null &&
          uri.scheme == 'https' &&
          uri.host.isNotEmpty &&
          uri.userInfo.isEmpty &&
          !uri.hasFragment
      ? uri
      : null;
}

bool _ready(McpConnectionRecord? record) =>
    record != null &&
    record.enabled &&
    record.isReady &&
    (record.authMode != 'bearer' || record.hasBearerToken) &&
    (record.toolCount ?? 0) > 0;

Future<List<McpConnectionRecord>> _freshConnections(CapabilityCloudSync cloud) {
  cloud.invalidateMarketCache('connections');
  return cloud.listMcpConnections();
}

Future<McpConnectionRecord?> showAgentCapabilityMcpSetup(
  BuildContext context,
  Map<String, dynamic> connection, {
  CapabilityCloudSync? cloud,
  bool Function()? stillActive,
}) async {
  final sync = cloud ?? CapabilityCloudSync.instance;
  final revision = sync.emailSessionRevision.value;
  bool isCurrent() =>
      context.mounted &&
      sync.emailSessionRevision.value == revision &&
      (stillActive?.call() ?? true);
  if (!isCurrent()) return null;

  final id = _value(connection['id']);
  final catalogId = _value(connection['catalog_id']);
  final endpoint = _value(connection['url']);
  final name = _text(connection['name'], 'MCP 服务器');
  try {
    final records = catalogId == 'pi-private-api' && id.startsWith('pi-api-')
        ? [
            McpConnectionRecord.fromJson(
              (await sync.testMcpConnection(id))['connection'],
            ),
          ]
        : await _freshConnections(sync);
    if (!isCurrent() || !context.mounted) return null;
    final matches = records.where(
      (record) => id.isNotEmpty
          ? record.id == id
          : catalogId.isNotEmpty && record.catalogId == catalogId,
    );
    final existing = matches.firstOrNull;
    if (existing?.enabled == false) {
      throw StateError('连接已停用，请先到插件市场启用');
    }
    if (matches.length > 1 ||
        (id.isNotEmpty && existing == null) ||
        (existing != null &&
            ((catalogId.isNotEmpty && existing.catalogId != catalogId) ||
                (endpoint.isNotEmpty &&
                    _https(existing.url) != _https(endpoint))))) {
      throw StateError('连接已变化，请返回任务重新选择');
    }
    if (catalogId == 'pi-private-api' &&
        (existing == null ||
            existing.catalogId != catalogId ||
            _https(existing.url) != _https(endpoint) ||
            !id.startsWith('pi-api-'))) {
      throw StateError('授权目标已变化，请返回任务重新确认');
    }
    if (_ready(existing)) return existing;

    final officialCatalogId = existing?.catalogId ?? catalogId;
    final authMode = officialCatalogId == 'github-repositories-readonly'
        ? 'oauth'
        : existing?.authMode ?? _text(connection['auth_mode']);
    if (officialCatalogId.isNotEmpty &&
        (authMode == 'oauth' || authMode.isEmpty || authMode == 'none')) {
      final result = await showDialog<McpConnectionRecord>(
        context: context,
        requestFocus: false,
        barrierDismissible: false,
        barrierColor: marketBarrier,
        builder: (_) => Theme(
          data: PiPressTheme.data(marketTheme(context)),
          child: _AgentCatalogSetup(
            cloud: sync,
            name: existing?.name ?? name,
            catalogId: officialCatalogId,
            endpoint: _https(existing?.url ?? endpoint),
            connection: existing,
            oauth: authMode == 'oauth',
            isCurrent: isCurrent,
          ),
        ),
      );
      return isCurrent() ? result : null;
    }

    final uri = _https(existing?.url ?? endpoint);
    if (uri == null) {
      throw StateError('缺少有效的 MCP 服务器地址');
    }
    final saved = await showAgentMcpConnectionSettings(
      context,
      cloud: sync,
      name: existing?.name ?? name,
      url: uri.toString(),
      connection: existing,
      stillActive: isCurrent,
    );
    if (saved == null || !isCurrent()) return null;
    if (saved.id.isEmpty ||
        !_ready(saved) ||
        _https(saved.url) != uri ||
        (existing != null && saved.id != existing.id)) {
      throw StateError('连接尚未就绪，请检查连接设置后重试');
    }
    return saved;
  } on StateError {
    if (isCurrent()) rethrow;
    return null;
  } catch (_) {
    if (isCurrent()) throw StateError('连接检查未完成，请重试');
    return null;
  }
}

class _AgentCatalogSetup extends StatefulWidget {
  const _AgentCatalogSetup({
    required this.cloud,
    required this.name,
    required this.catalogId,
    required this.endpoint,
    required this.oauth,
    required this.isCurrent,
    this.connection,
  });

  final CapabilityCloudSync cloud;
  final String name, catalogId;
  final Uri? endpoint;
  final bool oauth;
  final bool Function() isCurrent;
  final McpConnectionRecord? connection;

  @override
  State<_AgentCatalogSetup> createState() => _AgentCatalogSetupState();
}

class _AgentCatalogSetupState extends State<_AgentCatalogSetup>
    with WidgetsBindingObserver {
  late McpConnectionRecord? _connection = widget.connection;
  bool _busy = false, _awaitingLogin = false, _checkQueued = false;
  String? _status;
  StreamSubscription<Uri>? _links;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _links = AppLinks().uriLinkStream.listen((uri) {
      if (uri.scheme == 'xiaoqi' && uri.host == 'mcp' && uri.path == '/oauth') {
        _authorizationReturned();
      }
    }, onError: (_) {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _authorizationReturned();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_links?.cancel());
    super.dispose();
  }

  bool get _active => mounted && widget.isCurrent();

  void _authorizationReturned() {
    if (!_awaitingLogin || !_active) return;
    if (_busy) {
      _checkQueued = true;
    } else {
      unawaited(_check());
    }
  }

  Future<void> _verify() async {
    final known = _connection;
    if (known == null || !_active) return;
    final records = widget.catalogId == 'pi-private-api'
        ? [
            McpConnectionRecord.fromJson(
              (await widget.cloud.testMcpConnection(known.id))['connection'],
            ),
          ]
        : await _freshConnections(widget.cloud);
    final checked = records
        .where(
          (record) =>
              record.id == known.id &&
              record.catalogId == widget.catalogId &&
              _https(record.url) == _https(known.url),
        )
        .firstOrNull;
    if (!mounted || !widget.isCurrent()) return;
    if (_ready(checked)) {
      Navigator.pop(context, checked);
      return;
    }
    setState(() {
      _status = checked?.needsLogin == true
          ? '授权尚未完成。请在浏览器确认后返回。'
          : '连接尚未就绪。请检查连接后重试。';
    });
  }

  Future<void> _check() async {
    if (_busy || !_active) return;
    setState(() => _busy = true);
    try {
      await _verify();
    } catch (_) {
      if (_active) setState(() => _status = '连接检查未完成，请重试');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _connect() async {
    if (_busy || !_active) return;
    setState(() {
      _busy = true;
      _status = null;
    });
    try {
      final known =
          _connection ?? await widget.cloud.installMcp(widget.catalogId);
      final endpoint = _https(known.url);
      if (!_active) return;
      if (known.id.isEmpty ||
          known.catalogId != widget.catalogId ||
          endpoint == null ||
          (widget.endpoint != null && widget.endpoint != endpoint)) {
        setState(() => _status = '连接已变化，请返回任务重新选择');
        return;
      }
      _connection = known;
      if (_ready(known)) {
        await _verify();
      } else if (known.authMode == 'oauth' ||
          known.catalogId == 'github-repositories-readonly') {
        final authorization = await widget.cloud.startMcpLogin(known.id);
        if (!_active) return;
        if (authorization == null || _https(authorization.toString()) == null) {
          setState(() => _status = '授权页面不可用，请重试');
          return;
        }
        _awaitingLogin = true;
        if (!await launchUrl(
          authorization,
          mode: LaunchMode.externalApplication,
        )) {
          _awaitingLogin = false;
          if (_active) setState(() => _status = '无法打开授权页面，请重试');
          return;
        }
        if (_active) setState(() => _status = '在浏览器完成授权后返回 π。');
      } else {
        await widget.cloud.testMcpConnection(known.id);
        await _verify();
      }
    } catch (_) {
      if (_active) setState(() => _status = '无法连接服务器，请重试');
    } finally {
      if (mounted) setState(() => _busy = false);
      if (_checkQueued) {
        _checkQueued = false;
        _authorizationReturned();
      }
    }
  }

  @override
  Widget build(BuildContext context) => MarketDialog(
    title: '连接 ${widget.name}',
    canClose: !_busy,
    leadingAction: _awaitingLogin
        ? marketDialogButton('检查连接', _busy ? null : _check)
        : null,
    actions: [
      marketDialogButton('取消', _busy ? null : () => Navigator.pop(context)),
      marketDialogButton(
        _busy
            ? '正在检查…'
            : widget.oauth
            ? '登录授权'
            : '连接',
        _busy ? null : _connect,
        primary: true,
      ),
    ],
    children: [
      Text(
        widget.catalogId == 'pi-private-api'
            ? '登录后回到 π 核对要发送的内容。随时可以告诉 π「断开这个工具的连接」。'
            : widget.oauth
            ? '打开服务商页面授权。连接就绪后继续原任务。'
            : '核对连接是否可用，连接就绪后继续原任务。',
      ),
      if (_status != null)
        Padding(
          padding: const EdgeInsets.only(top: 10),
          child: Semantics(
            liveRegion: true,
            child: Text(_status!, style: const TextStyle(color: marketMuted)),
          ),
        ),
    ],
  );
}
