import 'package:pi_resources/builtin_catalog.dart';

import 'store.dart';

/// One installation-wide policy. Account preferences and grants stay separate.
class OfficialTools {
  const OfficialTools(this.store);

  final CloudStore store;
  static const _key = 'settings/official-tools';

  bool enabled(String id) =>
      officialToolEnabled(store.get(_key)?.value ?? const {}, id);

  Map<String, dynamic> read() {
    final current = store.get(_key);
    return {
      'official_tools': {
        for (final entry in officialToolDefaults.entries)
          entry.key: current?.value[entry.key] ?? entry.value,
      },
      'official_revision': current?.revision ?? 0,
    };
  }

  void setEnabled(String id, bool enabled, int revision) {
    if (!officialToolDefaults.containsKey(id) || revision < 0) {
      throw const FormatException('官方工具或版本无效');
    }
    final current = store.get(_key);
    if ((current?.revision ?? 0) != revision) throw RevisionConflict(_key);
    if ((current?.value[id] ?? officialToolDefaults[id]) == enabled) return;
    store.put(_key, {...?current?.value, id: enabled}, current?.revision);
  }
}
