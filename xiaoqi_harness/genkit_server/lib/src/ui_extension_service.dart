import 'dart:collection';
import 'dart:io';

import 'skill_market.dart';
import 'capability_installation_state.dart';
import 'store.dart';
import 'package_dependencies.dart';
import 'ui_extension_manifest.dart';

/// Permissions belong to the tenant's installation. Only this service
/// writes grants. Archive identity and content hash bind a grant to its bytes.
class UiExtensionService {
  UiExtensionService(this.store);
  final CloudStore store;
  final _cache = LinkedHashMap<String, List<Map<String, dynamic>>>();

  static String _key(String tenant, String id) {
    if (!RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$').hasMatch(id)) {
      throw const FormatException('能力标识无效');
    }
    return 'cap/$tenant/$id';
  }

  static bool _eligible(Map record, OfficialPackageRetirements retired) =>
      record['kind'] == 'plugin' &&
      record['deleted_at'] == null &&
      record['enabled'] != false &&
      !retired.isRetiredInstallation(record);

  static Map? _version(Map record) {
    final versions = record['versions'];
    if (versions is! List) return null;
    return versions.whereType<Map>()
        .where((v) => v['id'] == record['current_version_id'])
        .firstOrNull;
  }

  static bool _authorized(Map record, Map version) {
    final grants = record[uiInstallationGrantsKey];
    final grant = grants is Map ? grants[version['id']] : null;
    return grant is Map &&
        version['content_hash'] is String &&
        grant['hash'] == version['content_hash'] &&
        grant['artifact'] == version['artifact_key'];
  }

  List<Map<String, dynamic>> _entries(Map version) {
    final components = version['components'];
    if (version['ui_manifest_checked'] == true &&
        (components is! List ||
            !components.whereType<Map>().any((c) => c['type'] == 'ui'))) {
      return [];
    }
    final key = version['artifact_key'];
    if (key is! String || key.isEmpty || version['content_hash'] is! String)
      return [];
    if (!store.taskBlobFile(key).existsSync()) return [];
    final cached = _cache.remove(key);
    if (cached != null) {
      _cache[key] = cached;
      return cached;
    }
    final files = store.getImmutable(
      key,
      select: (p) => p == UiExtensionManifest.filename,
    );
    final entries = UiExtensionManifest.parse(
      files[UiExtensionManifest.filename],
      (path) => store.getImmutable(key, select: (p) => p == path)[path],
    );
    if (_cache.length >= 128) _cache.remove(_cache.keys.first);
    _cache[key] = entries;
    return entries;
  }

  List<Map<String, dynamic>> list(String tenant) {
    final result = <Map<String, dynamic>>[];
    final retired = OfficialPackageRetirements(store);
    String? after;
    while (true) {
      final page = store.list('cap/$tenant/', limit: 100, afterKey: after);
      for (final (_, doc) in page) {
        final record = doc.value;
        if (!_eligible(record, retired)) continue;
        final version = _version(record);
        if (version == null || !PackageDependencies.available(store, tenant, version)) continue;
        try {
          final granted = _authorized(record, version);
          for (final entry in _entries(version)) {
            result.add({
              for (final field in entry.entries)
                if (granted || field.key != 'web_html') field.key: field.value,
              'capability_id': record['id'],
              'version_id': version['id'],
              'authorized': granted,
              'cloud_revision': doc.revision,
            });
          }
        } on FormatException {
          // Isolate malformed or unsupported legacy packages.
        } on FileSystemException {
          // An unavailable archive cannot contribute UI.
        }
      }
      if (page.length < 100) break;
      after = page.last.$1;
    }
    return result;
  }

  StoredDocument setGrant(
    String tenant,
    String id,
    String versionId,
    bool allow,
    int revision,
  ) {
    final key = _key(tenant, id);
    final doc = store.get(key);
    if (doc == null ||
        !_eligible(doc.value, OfficialPackageRetirements(store))) {
      throw StateError('插件已停用、卸载或下架');
    }
    if (doc.revision != revision ||
        doc.value['current_version_id'] != versionId) {
      throw RevisionConflict(key);
    }
    final version = _version(doc.value);
    if (version == null || allow && (!PackageDependencies.available(store, tenant, version) || _entries(version).isEmpty))
      throw StateError('UI 扩展已不可用');
    final previousGrants = doc.value[uiInstallationGrantsKey];
    final grants = previousGrants is Map<String, dynamic>
        ? Map<String, dynamic>.of(previousGrants)
        : <String, dynamic>{};
    if (allow) {
      if (_authorized(doc.value, version)) return doc;
      grants[versionId] = {
        'artifact': version['artifact_key'],
        'hash': version['content_hash'],
      };
    } else {
      if (!grants.containsKey(versionId)) return doc;
      grants.remove(versionId);
    }
    return store.put(key, {
      ...doc.value,
      uiInstallationGrantsKey: grants,
      'cloud_revision': doc.revision + 1,
      'updated_at': DateTime.now().toUtc().toIso8601String(),
    }, doc.revision);
  }

  Map<String, dynamic> authorizeAction(String tenant, Map request) {
    final id = request['capability_id'], versionId = request['version_id'];
    final extensionId = request['extension_id'], action = request['action'];
    if (id is! String ||
        versionId is! String ||
        extensionId is! String ||
        action is! String) {
      throw const FormatException('UI 操作标识无效');
    }
    final doc = store.get(_key(tenant, id));
    if (doc != null &&
        _eligible(doc.value, OfficialPackageRetirements(store)) &&
        doc.value['current_version_id'] == versionId) {
      final version = _version(doc.value);
      if (version != null && _authorized(doc.value, version) && PackageDependencies.available(store, tenant, version)) {
        final entry = _entries(version)
            .where(
              (e) => e['extension_id'] == extensionId && e['action'] == action,
            )
            .firstOrNull;
        if (entry != null) return Map.of(entry);
      }
    }
    throw StateError('此版本的界面操作未获授权或已失效');
  }
}
