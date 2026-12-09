import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart' as native;

import 'account_storage.dart';

/// Stores each preference in its account directory, including offline drafts.
/// The small files participate in the same directory swap as the database.
class SharedPreferences implements native.SharedPreferences {
  SharedPreferences._(this.scope, this.directory);
  final AccountStorage scope;
  final Directory directory;
  final _values = <String, Object>{};
  Future<void> _writes = Future.value();
  static AccountStorage? _owner;
  static Future<SharedPreferences>? _loading;

  static Future<native.SharedPreferences> getInstance() async {
    final scope = AccountStorage.current;
    if (scope.accountId == null) return native.SharedPreferences.getInstance();
    if (!identical(_owner, scope)) {
      _owner = scope;
      _loading = null;
    }
    return _loading ??= _open(scope).onError((Object e, StackTrace st) {
      if (identical(scope, _owner)) _loading = null;
      Error.throwWithStackTrace(e, st);
    });
  }

  static Future<SharedPreferences> _open(AccountStorage scope) async {
    final prefs = SharedPreferences._(
      scope,
      await scope.directory('preferences'),
    );
    await prefs.reload();
    return prefs;
  }

  static String filename(String key) =>
      '${sha256.convert(utf8.encode(key))}.json';

  @override
  Future<void> reload() async {
    await _writes;
    final values = <String, Object>{};
    await for (final entry in directory.list(followLinks: false)) {
      if (entry is! File || p.extension(entry.path) != '.json') continue;
      final item = jsonDecode(await entry.readAsString()) as Map;
      final key = item['key'] as String;
      if (p.basename(entry.path) != filename(key)) {
        throw const FormatException('本地偏好文件校验失败');
      }
      final value = item['value'];
      values[key] = value is List
          ? value.cast<String>().toList()
          : value as Object;
    }
    scope.checkActive();
    _values
      ..clear()
      ..addAll(values);
  }

  @override
  Set<String> getKeys() {
    scope.checkActive();
    return _values.keys.toSet();
  }

  @override
  Object? get(String key) {
    scope.checkActive();
    return _values[key];
  }

  @override
  bool? getBool(String key) => get(key) as bool?;
  @override
  int? getInt(String key) => get(key) as int?;
  @override
  double? getDouble(String key) => (get(key) as num?)?.toDouble();
  @override
  String? getString(String key) => get(key) as String?;
  @override
  List<String>? getStringList(String key) =>
      (get(key) as List<String>?)?.toList();
  @override
  bool containsKey(String key) => get(key) != null;

  Future<bool> _set(String key, Object? value) async {
    final result = _writes.then((_) async {
      scope.checkActive();
      final target = File(p.join(directory.path, filename(key)));
      if (value == null) {
        if (await target.exists()) await target.delete();
        _values.remove(key);
      } else {
        final temporary = File('${target.path}.writing');
        await temporary.writeAsString(
          jsonEncode({'key': key, 'value': value}),
          flush: true,
        );
        scope.checkActive();
        await temporary.rename(target.path);
        _values[key] = value;
      }
    });
    _writes = result.then<void>((_) {}, onError: (Object _) {});
    await result;
    return true;
  }

  @override
  Future<bool> setBool(String key, bool value) => _set(key, value);
  @override
  Future<bool> setInt(String key, int value) => _set(key, value);
  @override
  Future<bool> setDouble(String key, double value) => _set(key, value);
  @override
  Future<bool> setString(String key, String value) => _set(key, value);
  @override
  Future<bool> setStringList(String key, List<String> value) =>
      _set(key, value.toList());
  @override
  Future<bool> remove(String key) => _set(key, null);
  @override
  Future<bool> clear() async {
    for (final key in getKeys()) {
      await remove(key);
    }
    return true;
  }

  @override
  Future<bool> commit() async {
    await _writes;
    return true;
  }
}
