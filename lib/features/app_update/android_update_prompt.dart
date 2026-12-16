import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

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
  http.Client? _client;
  File? _verified;
  String? _error;
  int _percent = 0;
  bool _working = false;
  bool _cancelled = false;
  bool _installing = false;

  Future<void> _install() async {
    if (_working) return;
    final release = widget.release;
    setState(() {
      _working = true;
      _cancelled = false;
      _error = null;
      _percent = 0;
    });
    try {
      if (_verified == null) {
        final client = _client = http.Client();
        try {
          final file = await downloadAndroidRelease(release, client, (
            progress,
          ) {
            final percent = (progress * 100).floor();
            if (mounted && percent != _percent) {
              setState(() => _percent = percent);
            }
          });
          if (!mounted || _cancelled) {
            await file.delete();
            return;
          }
          _verified = file;
        } finally {
          client.close();
          _client = null;
        }
      }
      if (!mounted ||
          _cancelled ||
          WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
        return;
      }
      setState(() => _installing = true);
      await installAndroidRelease(release);
      if (mounted) Navigator.of(context).pop();
    } on PlatformException catch (error) {
      if (error.code == 'invalid_apk') await _clearFile();
      if (mounted) setState(() => _error = error.message ?? '安装未完成，可重试。');
    } catch (error) {
      if (!_cancelled && mounted) {
        setState(
          () => _error = error is FormatException
              ? error.message
              : '下载中断，请检查网络后重试。',
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _working = false;
          _installing = false;
        });
        if (_cancelled) Navigator.of(context).pop();
      }
    }
  }

  Future<void> _clearFile() async {
    final file = _verified;
    _verified = null;
    try {
      if (file != null && await file.exists()) await file.delete();
    } on FileSystemException {
      // Android may already have evicted the cached package.
    }
  }

  @override
  void dispose() {
    _client?.close();
    unawaited(_clearFile());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final release = widget.release;
    return PopScope(
      canPop: !_working,
      child: AlertDialog(
        title: const Text('π 有新版本'),
        scrollable: true,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('版本 ${release.version}'),
            if (release.notes.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(release.notes),
            ],
            if (_working) ...[
              const SizedBox(height: 16),
              Text(
                _installing
                    ? '请在系统界面确认安装'
                    : (_percent == 100 ? '正在校验安装包' : '正在下载 $_percent%'),
              ),
              if (!_installing) LinearProgressIndicator(value: _percent / 100),
            ],
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: _installing
                ? null
                : () {
                    if (_working) {
                      _cancelled = true;
                      _client?.close();
                    } else {
                      Navigator.of(context).pop();
                    }
                  },
            child: Text(_working && !_installing ? '取消下载' : '稍后'),
          ),
          FilledButton(
            onPressed: _working ? null : _install,
            child: Text(
              _verified != null ? '安装更新' : (_error == null ? '下载并安装' : '重新下载'),
            ),
          ),
        ],
      ),
    );
  }
}
