import 'mcp_connection_service.dart' show PersonalApiGrant;
import 'store.dart';

/// Private per-version consent, owned by the installation and wiped on uninstall.
const uiInstallationGrantsKey = '_ui_grants';

class CapabilityInstallationState {
  CapabilityInstallationState(this.store);

  final CloudStore store;

  StoredDocument change(
    String tenant,
    String id,
    int expectedRevision, {
    bool? enabled,
    bool? showInMenu,
    List<String>? keywords,
    String? updatedAt,
    bool uninstall = false,
  }) {
    final key = 'cap/$tenant/$id';
    final current = store.get(key);
    if (current == null ||
        (current.value['deleted_at'] != null && !uninstall)) {
      throw const FormatException('能力不存在');
    }
    if (current.revision != expectedRevision) throw RevisionConflict(key);
    final now = updatedAt ?? DateTime.now().toUtc().toIso8601String();
    if (current.value['internal_mcp'] == true &&
        (uninstall || enabled == false)) {
      PersonalApiGrant.revoke(store, tenant, id);
    }
    if (uninstall) {
      if (current.value['deleted_at'] != null) return current;
      return store.put(key, {
        for (final e in current.value.entries)
          if (e.key != uiInstallationGrantsKey) e.key: e.value,
        'deleted_at': now,
        'updated_at': now,
        'cloud_revision': current.revision + 1,
      }, current.revision);
    }
    if (keywords != null && current.value['kind'] != 'plugin') {
      throw const FormatException('技能关键词请在技能编辑器中修改');
    }
    return store.put(key, {
      ...current.value,
      'show_in_menu': showInMenu ?? current.value['show_in_menu'],
      'enabled': enabled ?? current.value['enabled'] ?? true,
      if (keywords != null) 'keywords': keywords,
      if (keywords != null) 'keywords_edited': true,
      'updated_at': now,
      'cloud_revision': current.revision + 1,
    }, current.revision);
  }
}
