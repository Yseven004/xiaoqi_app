import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart' as platform;

/// A Flutter engine opens at most one authenticated account's files.
class AccountStorage {
  AccountStorage._(this.accountId);

  final String? accountId;
  static AccountStorage? _active;
  static String? _openedId;
  static final Object _zoneKey = Object();
  static bool _testRoots = false;
  static bool _configured = false;

  static void select(String? accountId) {
    _configured = true;
    if (accountId == null) {
      _active = null;
      return;
    }
    if (!RegExp(r'^[a-f0-9]{32}$').hasMatch(accountId)) {
      throw const FormatException('账号标识无效');
    }
    if (_openedId != null && _openedId != accountId) {
      throw StateError('请关闭并重新打开 π 后切换账号');
    }
    _openedId = accountId;
    if (_active?.accountId != accountId) _active = AccountStorage._(accountId);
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
    return Directory(p.join(base.path, name)).create(recursive: true);
  }

  static final _fixture = AccountStorage._(null);

  @visibleForTesting
  static void allowFixtureStorage() => _testRoots = true;
}
