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
    if (details['auth_mode'] == 'oauth') '选择账号授权时，会打开服务商的登录页面。',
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

const _privateApi = 'pi-private-api';
final _privateId = RegExp(r'^pi-api-[a-f0-9]{64}$');
final _connectionId = RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$');

Uri _endpoint(String value) {
  final uri = _https(value);
  if (uri == null || uri.hasQuery || uri.port != 443) {
    throw StateError('缺少有效的 HTTPS 服务地址，请返回任务重新选择');
  }
  return uri;
}

void _checkTarget(
  McpConnectionRecord record, {
  required String id,
  required String catalogId,
  required Uri? endpoint,
}) {
  final actual = _endpoint(record.url);
  if (!_connectionId.hasMatch(record.id) ||
      _privateId.hasMatch(record.id) ||
      record.catalogId == _privateApi ||
      (id.isNotEmpty && record.id != id) ||
      (catalogId.isNotEmpty && record.catalogId != catalogId) ||
      (endpoint != null && actual != endpoint)) {
    throw StateError('连接已变化，请返回任务重新选择');
  }
}

// The agent checks tool_count on resume. A saved draft is never sufficient.
bool _ready(McpConnectionRecord record) =>
    record.isUsable && (record.toolCount ?? 0) > 0;

// Private REST authorizations have a separate store. Never send MCP
// discovery, installation or token requests to those endpoints.
Future<McpConnectionRecord> _privateStatus(
  CapabilityCloudSync cloud,
  String id,
  Uri endpoint,
) async {
  final result = await cloud.testMcpConnection(id);
  final record = McpConnectionRecord.fromJson(result['connection']);
  if (record.id != id ||
      record.catalogId != _privateApi ||
      record.authMode != 'oauth' ||
      _endpoint(record.url) != endpoint ||
      !record.enabled) {
    throw StateError('授权目标已变化，请返回任务重新确认');
  }
  return record;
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
  final url = _value(connection['url']);
  final name = _text(connection['name'], 'MCP 服务器');
  try {
    if (catalogId == _privateApi) {
      if (!_privateId.hasMatch(id)) {
        throw StateError('授权目标已变化，请返回任务重新确认');
      }
      final status = await _privateStatus(sync, id, _endpoint(url));
      if (!isCurrent() || !context.mounted) return null;
      if (_ready(status)) return status;
      final result = await showDialog<McpConnectionRecord>(
        context: context,
        requestFocus: false,
        barrierDismissible: false,
        barrierColor: marketBarrier,
        builder: (_) => Theme(
          data: PiPressTheme.data(marketTheme(context)),
          child: _PrivateApiLogin(
            cloud: sync,
            connection: status,
            isCurrent: isCurrent,
          ),
        ),
      );
      return isCurrent() ? result : null;
    }

    if ((id.isNotEmpty &&
            (!_connectionId.hasMatch(id) || _privateId.hasMatch(id))) ||
        (catalogId.isNotEmpty && !_connectionId.hasMatch(catalogId))) {
      throw StateError('连接编号无效，请返回任务重新选择');
    }
    final requested = url.isEmpty ? null : _endpoint(url);
    if (id.isEmpty && catalogId.isEmpty && requested == null) {
      throw StateError('缺少有效的 MCP 服务器地址');
    }
    sync.invalidateMarketCache('connections');
    final records = await sync.listMcpConnections();
    if (!isCurrent() || !context.mounted) return null;
    final matches = records.where((record) {
      if (id.isNotEmpty) return record.id == id;
      if (catalogId.isNotEmpty) return record.catalogId == catalogId;
      return _https(record.url) == requested;
    });
    final existing = matches.firstOrNull;
    if (matches.length > 1 || (id.isNotEmpty && existing == null)) {
      throw StateError('连接已变化，请返回任务重新选择');
    }
    if (existing != null) {
      _checkTarget(existing, id: id, catalogId: catalogId, endpoint: requested);
      if (!existing.enabled) {
        throw StateError('连接已停用，请先到插件市场启用');
      }
      if (_ready(existing)) return existing;
    }
    final endpoint = existing == null ? requested : _endpoint(existing.url);
    final catalog =
        existing?.catalogId ?? (catalogId.isEmpty ? null : catalogId);
    final saved = await showMcpAuthorization(
      context,
      cloud: sync,
      name: existing?.name ?? name,
      endpoint: endpoint,
      catalogId: catalog,
      existing: existing,
      isCurrent: isCurrent,
    );
    if (saved == null || !isCurrent()) return null;
    _checkTarget(
      saved,
      id: existing?.id ?? id,
      catalogId: catalog ?? '',
      endpoint: endpoint,
    );
    if (!_ready(saved) ||
        (existing != null && saved.catalogId != existing.catalogId)) {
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

class _PrivateApiLogin extends StatefulWidget {
  const _PrivateApiLogin({
    required this.cloud,
    required this.isCurrent,
    required this.connection,
  });

  final CapabilityCloudSync cloud;
  final bool Function() isCurrent;
  final McpConnectionRecord connection;

  @override
  State<_PrivateApiLogin> createState() => _PrivateApiLoginState();
}

class _PrivateApiLoginState extends State<_PrivateApiLogin>
    with WidgetsBindingObserver {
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
    final known = widget.connection;
    final checked = await _privateStatus(
      widget.cloud,
      known.id,
      _endpoint(known.url),
    );
    if (!mounted || !widget.isCurrent()) return;
    if (_ready(checked)) {
      Navigator.pop(context, checked);
      return;
    }
    setState(() {
      _status = checked.needsLogin ? '授权尚未完成。请在浏览器确认后返回。' : '连接尚未就绪。请检查连接后重试。';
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
      final authorization = await widget.cloud.startMcpLogin(
        widget.connection.id,
      );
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
    } catch (_) {
      _awaitingLogin = false;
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
    title: '连接 ${widget.connection.name}',
    canClose: !_busy,
    leadingAction: _awaitingLogin
        ? marketDialogButton('检查连接', _busy ? null : _check)
        : null,
    actions: [
      marketDialogButton('取消', _busy ? null : () => Navigator.pop(context)),
      marketDialogButton(
        _busy ? '正在检查…' : '登录授权',
        _busy ? null : _connect,
        primary: true,
      ),
    ],
    children: [
      const Text('登录后回到 π 核对要发送的内容。随时可以告诉 π「断开这个工具的连接」。'),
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
