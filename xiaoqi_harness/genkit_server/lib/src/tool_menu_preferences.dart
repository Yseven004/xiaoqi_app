import 'package:pi_resources/builtin_catalog.dart';
import 'package:pi_resources/context_compression.dart';

import 'builtin_capability_skills.dart';
import 'store.dart';

export 'package:pi_resources/builtin_catalog.dart' show defaultMenuTools;

/// Presentation preferences only. Never consulted during Agent discovery.
class ToolMenuPreferences {
  const ToolMenuPreferences(this.store, this.tenant, this.account);

  final CloudStore store;
  final String tenant;
  final String account;

  String get _key => 'tool-menu/$tenant/$account';

  List<String> get overrides =>
      (store.get(_key)?.value['overrides'] as List?)?.cast<String>() ??
      const [];

  void setVisible(String item, bool visible) => store.writeTransaction(() {
    final parts = item.split(':');
    if (parts.length != 2 ||
        !RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$').hasMatch(parts.last)) {
      throw const FormatException('工具标识无效');
    }
    final kind = parts.first;
    final id = parts.last;
    if (kind == 'builtin') {
      if (id != compressionSkill && !builtinCapabilitySkills.containsKey(id)) {
        throw const FormatException('内置工具不存在');
      }
    } else if (kind != 'cap' && kind != 'mcp') {
      throw const FormatException('工具类型无效');
    } else if (visible) {
      // Uninstall clears the preference after deleting the tool in this transaction.
      final record = store.get('$kind/$tenant/$id')?.value;
      if (record == null || record['deleted_at'] != null) {
        throw const FormatException('工具不存在');
      }
    }
    final current = store.get(_key);
    final items = (current?.value['overrides'] as List? ?? const [])
        .cast<String>()
        .toSet();
    if (visible == defaultMenuTools.contains(item)) {
      if (!items.remove(item)) return;
      if (items.isEmpty) {
        store.delete(_key, expectedRevision: current!.revision);
        return;
      }
    } else {
      if (!items.add(item)) return;
      if (items.length > 512) throw const FormatException('自定义工具显示设置已达上限');
    }
    store.put(_key, {'overrides': items.toList()}, current?.revision);
  });
}
