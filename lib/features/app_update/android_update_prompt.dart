import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import '../../widgets/app_toast.dart';
import 'android_update.dart';

class AndroidUpdateNavigator extends NavigatorObserver {
  final top = ValueNotifier<Route<dynamic>?>(null);

  @override
  void didChangeTop(Route<dynamic> topRoute, Route<dynamic>? previousTopRoute) {
    top.value = topRoute;
  }
}

final androidUpdateNavigator = AndroidUpdateNavigator();

class AndroidUpdatePrompt extends StatefulWidget {
  const AndroidUpdatePrompt({
    required this.child,
    this.checkForRelease = checkAndroidUpdate,
    super.key,
  });
  final Widget child;
  final Future<AndroidUpdateCheck> Function(http.Client) checkForRelease;

  static Future<AndroidUpdateStatus> checkManually(BuildContext context) async {
    final updater = context
        .findAncestorStateOfType<_AndroidUpdatePromptState>();
    return updater == null
        ? AndroidUpdateStatus.unavailable
        : updater._checkManually(context);
  }

  @override
  State<AndroidUpdatePrompt> createState() => _AndroidUpdatePromptState();
}

class _AndroidUpdatePromptState extends State<AndroidUpdatePrompt>
    with WidgetsBindingObserver {
  DateTime? _checked;
  AndroidRelease? _pending;
  bool _checkRequested = true;
  bool _showing = false;
  int _manualGeneration = 0;
  int _manualChecks = 0;
  Future<AndroidUpdateCheck>? _checking;
  http.Client? _checkingClient;
  Timer? _whenIdle;

  @override
  void initState() {
    super.initState();
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    WidgetsBinding.instance.addObserver(this);
    androidUpdateNavigator.top.addListener(_schedule);
    FocusManager.instance.addListener(_schedule);
    _schedule();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _checkRequested = true;
      _schedule();
    }
  }

  void _schedule() {
    if (!_checkRequested && _pending == null) return;
    _whenIdle?.cancel();
    _whenIdle = Timer(const Duration(milliseconds: 500), _check);
  }

  bool get _available {
    final focus = FocusManager.instance.primaryFocus?.context;
    final route = androidUpdateNavigator.top.value;
    final name = route?.settings.name;
    return mounted &&
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed &&
        route is PageRoute &&
        name?.startsWith('/pi/auth/') != true &&
        name?.startsWith('/pi/product-messages') != true &&
        name != '/pi/account' &&
        name?.startsWith('/pi/account/') != true &&
        name != '/pi/settings' &&
        name?.startsWith('/pi/settings/') != true &&
        _manualChecks == 0 &&
        !_showing &&
        (focus == null ||
            focus.findAncestorWidgetOfExactType<EditableText>() == null);
  }

  Future<void> _check() async {
    if (!_available || _checking != null) return;
    if (androidUpdateBackgroundDownloadMarked() &&
        await androidUpdateBackgroundDownloadActive()) {
      return;
    }
    if (_pending == null) {
      if (!_checkRequested) return;
      _checkRequested = false;
      final now = DateTime.now();
      if (_checked != null &&
          now.difference(_checked!) < const Duration(minutes: 10)) {
        return;
      }
      _checked = now;
      final generation = _manualGeneration;
      final result = await _fetch();
      if (!mounted || generation != _manualGeneration) return;
      _pending = result.release;
    }
    final release = _pending;
    final context = androidUpdateNavigator.navigator?.overlay?.context;
    if (!_available || context == null || !context.mounted || release == null) {
      return;
    }
    _pending = null;
    await _showRelease(context, release);
  }

  Future<AndroidUpdateCheck> _fetch() => _checking ??= _runCheck();

  Future<AndroidUpdateCheck> _runCheck() async {
    final client = _checkingClient = http.Client();
    try {
      return await Future<AndroidUpdateCheck>.sync(
        () => widget.checkForRelease(client),
      ).timeout(const Duration(seconds: 20));
    } on Exception {
      return const AndroidUpdateCheck(AndroidUpdateStatus.unavailable);
    } finally {
      client.close();
      _checkingClient = null;
      _checking = null;
    }
  }

  Future<AndroidUpdateStatus> _checkManually(BuildContext context) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      return AndroidUpdateStatus.unavailable;
    }
    _manualGeneration++;
    _manualChecks++;
    _checked = DateTime.now();
    _checkRequested = false;
    _pending = null;
    try {
      final result = await _fetch();
      final release = result.release;
      if (mounted &&
          context.mounted &&
          ModalRoute.isCurrentOf(context) == true &&
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed &&
          release != null) {
        await _showRelease(context, release);
      }
      return result.status;
    } finally {
      _manualChecks--;
    }
  }

  Future<void> _showRelease(
    BuildContext context,
    AndroidRelease release,
  ) async {
    if (_showing) return;
    _showing = true;
    try {
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _ReleaseDialog(release: release),
      );
    } finally {
      _showing = false;
      _checked = DateTime.now();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    androidUpdateNavigator.top.removeListener(_schedule);
    FocusManager.instance.removeListener(_schedule);
    _whenIdle?.cancel();
    _checkingClient?.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class _ReleaseDialog extends StatefulWidget {
  const _ReleaseDialog({required this.release});
  final AndroidRelease release;

  @override
  State<_ReleaseDialog> createState() => _ReleaseDialogState();
}

class _ReleaseDialogState extends State<_ReleaseDialog> {
  String? _error;
  bool _working = false;

  Future<void> _install() async {
    if (_working) return;
    final release = widget.release;
    setState(() {
      _working = true;
      _error = null;
    });
    try {
      final network = await androidUpdateNetworkState();
      if (!mounted) return;
      if (network == null) {
        setState(() => _error = '暂时无法检查网络，请重试。');
        return;
      }
      if (!network.connected) {
        setState(() => _error = '网络不可用，请检查后重试。');
        return;
      }
      if (!network.unmetered) {
        final proceed = await showDialog<bool>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: const Text('使用移动网络下载？'),
            content: Text('本次约 ${_formatBytes(release.size)}，会消耗移动数据。'),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(false),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(dialogContext).pop(true),
                child: const Text('继续下载'),
              ),
            ],
          ),
        );
        if (!mounted || proceed != true) return;
      }
      final notificationsAllowed =
          await requestAndroidUpdateNotificationPermission();
      if (!mounted) return;
      if (!notificationsAllowed) {
        setState(
          () => _error = '请允许 π 发送通知后重试，用于显示后台下载进度。',
        );
        return;
      }
      await startAndroidUpdateBackgroundDownload(release);
      if (!mounted) return;
      AppToast.show(
        context,
        '已开始后台下载',
        duration: const Duration(milliseconds: 1500),
      );
      Navigator.of(context).pop();
    } on PlatformException catch (error) {
      if (mounted) {
        setState(() => _error = error.message ?? '无法开始后台下载，请重试。');
      }
    } on MissingPluginException {
      if (mounted) {
        setState(() => _error = '当前版本暂不支持后台下载。');
      }
    } catch (_) {
      if (mounted) {
        setState(() => _error = '无法开始后台下载，请重试。');
      }
    } finally {
      if (mounted) {
        setState(() => _working = false);
      }
    }
  }

  String _formatBytes(int bytes) {
    // Match the Android download notification, which uses decimal MB
    // (132,838,747 bytes -> 132MB, not MiB).
    if (bytes >= 1000 * 1000) {
      return '${bytes ~/ (1000 * 1000)}MB';
    }
    return '${(bytes / 1000).ceil()}KB';
  }

  List<String> _noteItems(String notes) {
    return notes
        .split(RegExp(r'\r?\n'))
        .map(
          (line) => line
              .trim()
              .replaceFirst(RegExp(r'^(?:[•·\-*]\s*)'), '')
              .trim(),
        )
        .where((line) => line.isNotEmpty)
        .toList();
  }

  @override
  Widget build(BuildContext context) {
    final release = widget.release;
    final notes = _noteItems(release.notes);
    final colorScheme = Theme.of(context).colorScheme;
    return PopScope(
      canPop: !_working,
      child: AlertDialog(
        title: const Text('检测到新版本'),
        scrollable: true,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${release.version} · ${_formatBytes(release.size)}',
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
            if (notes.isNotEmpty) ...[
              const SizedBox(height: 14),
              for (final note in notes)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(top: 7),
                        child: Container(
                          width: 4,
                          height: 4,
                          decoration: BoxDecoration(
                            color: colorScheme.onSurfaceVariant,
                            shape: BoxShape.circle,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(child: Text(note)),
                    ],
                  ),
                ),
            ],
            if (_working) ...[
              const SizedBox(height: 12),
              const Text('正在准备…'),
              const SizedBox(height: 8),
              const LinearProgressIndicator(),
            ],
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(_error!, style: TextStyle(color: colorScheme.error)),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: _working ? null : () => Navigator.of(context).pop(),
            child: const Text('稍后'),
          ),
          FilledButton(
            onPressed: _working ? null : _install,
            child: Text(_error == null ? '下载并安装' : '重试'),
          ),
        ],
      ),
    );
  }
}
