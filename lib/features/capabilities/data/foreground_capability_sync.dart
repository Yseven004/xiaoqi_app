import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show debugPrint, kDebugMode;
import 'package:http/http.dart' as http;

import 'capability_cloud_sync.dart';

/// One foreground visit owns one retry timer. A late response must never
/// restart the timer or show an error in a different account.
class ForegroundCapabilitySync {
  ForegroundCapabilitySync(this._cloud, {required this.onFailure}) {
    _cloud.emailSessionRevision.addListener(pause);
  }

  final CapabilityCloudSync _cloud;
  final void Function(String message) onFailure;
  static const _delays = [2, 6, 15, 30, 60, 120];
  Timer? _retry;
  Object? _visit;
  bool _disposed = false;

  void resume() {
    if (_disposed || _visit != null) return;
    final visit = _visit = Object();
    unawaited(_sync(visit, 0));
  }

  void pause() {
    _visit = null;
    _retry?.cancel();
    _retry = null;
  }

  void dispose() {
    _disposed = true;
    _cloud.emailSessionRevision.removeListener(pause);
    pause();
  }

  Future<void> _sync(Object visit, int attempt) async {
    try {
      if (!await _cloud.hasEmailSession || _visit != visit) return;
      await _cloud.syncNow();
      if (kDebugMode && _visit == visit) {
        debugPrint('[PiSync] sync complete after $attempt retries');
      }
    } catch (error) {
      if (_visit != visit) return;
      if (kDebugMode) debugPrint('[PiSync] sync error ${error.runtimeType}');
      // Beta sync reads installations and drains idempotent, account-scoped
      // DELETEs. Legacy sync can publish drafts and must not be replayed.
      if (!_cloud.keepsLearningDataLocally || !_transient(error)) {
        onFailure(_failureMessage(error));
        return;
      }
      if (attempt == 1) {
        onFailure('暂时连不上云端，本机内容已保留，π 会自动重试');
      }
      final seconds = _delays[attempt.clamp(0, _delays.length - 1)];
      var delay = Duration(seconds: seconds);
      if (error is CapabilityCloudResponseError) {
        final minimum =
            error.retryAfter ??
            (error.status == 429 ? const Duration(minutes: 1) : Duration.zero);
        if (minimum > delay) delay = minimum;
      }
      _retry = Timer(delay, () => unawaited(_sync(visit, attempt + 1)));
    }
  }

  static bool _transient(Object error) => switch (error) {
    TimeoutException() || SocketException() || http.ClientException() => true,
    CapabilityCloudResponseError(:final status) => const {
      408,
      429,
      500,
      502,
      503,
      504,
      520,
      521,
      522,
      523,
      524,
      530,
    }.contains(status),
    _ => false,
  };

  static String _failureMessage(Object error) => switch (error) {
    CapabilityCloudResponseError(status: 401) => '登录已失效，请重新登录 π。本机内容已保留',
    CapabilityCloudResponseError(status: 403) => '当前账号没有同步权限，本机内容已保留',
    CapabilityCloudResponseError(:final status) =>
      '云同步未完成（HTTP $status），本机内容已保留',
    StateError(:final message) when message.contains('不匹配') =>
      '当前版本与服务端不兼容，请更新 π。本机内容已保留',
    _ => '云同步未完成，本机内容已保留，请稍后重试',
  };
}
