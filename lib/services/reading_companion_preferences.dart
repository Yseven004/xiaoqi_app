import 'package:flutter/foundation.dart';
import 'account_preferences.dart';
import 'account_storage.dart';

class ReadingCompanionPreferences {
  ReadingCompanionPreferences._();

  static ReadingCompanionPreferences get instance =>
      AccountStorage.current.resource(ReadingCompanionPreferences._);
  final _owner = AccountStorage.current;
  static const _key = 'reading-companion.enabled';

  final _enabled = ValueNotifier<bool>(true);
  Future<void>? _loading;
  bool _loaded = false;

  ValueListenable<bool> get enabled => _enabled;

  Future<void> load() async {
    _owner.checkActive();
    if (_loaded) return;
    await (_loading ??= _load());
  }

  Future<void> _load() async {
    try {
      final preferences = await SharedPreferences.getInstance();
      final enabled = preferences.getBool(_key) ?? true;
      _loaded = true;
      _enabled.value = enabled;
    } catch (_) {
      // A later call can retry loading the preference.
    } finally {
      _loading = null;
    }
  }

  Future<void> setEnabled(bool enabled) async {
    await load();
    _owner.checkActive();
    final preferences = await SharedPreferences.getInstance();
    if (!await preferences.setBool(_key, enabled)) {
      throw StateError('伴读设置保存失败');
    }
    _enabled.value = enabled;
  }
}
