import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart' as platform;

/// One login owns its file handles and caches, even when the same user returns.
class AccountStorage {
  AccountStorage._(this.accountId);

  final String? accountId;
  static AccountStorage? _active;
  final _resources = <Type, Object>{};
  final _onExit = <FutureOr<void> Function()>[];
  static Future<void> _closing = Future.value();

  /// Wait before re-opening a file that the previous login could still own.
  static Future<void> get settled => _closing;
  static final Object _zoneKey = Object();
  static bool _testRoots = false;
  static bool _configured = false;

  static void select(String? accountId) {
    _configured = true;
    if (accountId == null) {
      final previous = _active;
      _active = null;
      if (previous != null) {
        _closing =
            Future.wait([
              _closing,
              ...previous._onExit.reversed.map(
                (release) => Future<void>.sync(release),
              ),
            ]).then<void>(
              (_) {},
              onError: (Object error) {
                debugPrint('π 退出时未能释放本地资源 ${error.runtimeType}');
              },
            );
        previous._onExit.clear();
        previous._resources.clear();
      }
      return;
    }
    if (!RegExp(r'^[a-f0-9]{32}$').hasMatch(accountId)) {
      throw const FormatException('账号标识无效');
    }
    if (_active != null && _active!.accountId != accountId) {
      throw StateError('请先退出当前账号');
    }
    _active ??= AccountStorage._(accountId);
  }

  /// Session-owned services must not outlive their directory or subscriptions.
  T resource<T extends Object>(
    T Function() create, {
    FutureOr<void> Function(T value)? onExit,
  }) {
    checkActive();
    return _resources.putIfAbsent(T, () {
          final value = create();
          if (onExit != null) _onExit.add(() => onExit(value));
          return value;
        })
        as T;
  }

  static AccountStorage get current {
    final scope = Zone.current[_zoneKey] as AccountStorage? ?? _active;
    if (scope != null) {
      scope.checkActive();
      return scope;
    }
    if (_testRoots && !_configured) return _fixture;
    throw StateError('请先登录 π');
  }

  static T runScoped<T>(T Function() action) =>
      runZoned(action, zoneValues: {_zoneKey: current});

  void checkActive() {
    if (!identical(_active, this) &&
        !(_testRoots && !_configured && identical(this, _fixture))) {
      throw StateError('账号已经退出');
    }
  }

  Future<Directory> root() async {
    checkActive();
    final support = await platform.getApplicationSupportDirectory();
    checkActive();
    return Directory(p.join(support.path, 'pi_accounts', accountId!));
  }

  Future<Directory> directory(String name) async {
    if (accountId == null) {
      return name == 'documents'
          ? platform.getApplicationDocumentsDirectory()
          : platform.getApplicationSupportDirectory();
    }
    final base = await root();
    checkActive();
    final result = await Directory(
      p.join(base.path, name),
    ).create(recursive: true);
    checkActive();
    return result;
  }

  static final _fixture = AccountStorage._(null);

  @visibleForTesting
  static void allowFixtureStorage() => _testRoots = true;
}
