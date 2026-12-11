import 'dart:convert';

import 'skill_market.dart';
import 'store.dart';

/// A package prerequisite identifies a publisher or a specific local
/// installation. A self-declared package ID by itself confers no authority.
class PackageDependencies {
  static const filename = 'xiaoqi-capability.json';
  static final _id = RegExp(r'^[a-z0-9][a-z0-9-]{0,63}$');
  static final _installationId = RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$');
  static final _version = RegExp(
    r'^(0|[1-9][0-9]{0,8})\.(0|[1-9][0-9]{0,8})\.(0|[1-9][0-9]{0,8})$',
  );
  static final _hash = RegExp(r'^[a-f0-9]{64}$');

  static bool _matches(RegExp pattern, Object? value) =>
      value is String && pattern.hasMatch(value);

  static bool _validPin(Map dep) {
    if (dep.keys.any(
          (k) => !const {
            'id',
            'version',
            'source',
            'sha256',
            'installation_id',
          }.contains(k),
        ) ||
        !_matches(_id, dep['id']) ||
        !_matches(_version, dep['version']))
      return false;
    if (dep['source'] == 'installation') {
      return _matches(_installationId, dep['installation_id']) &&
          _matches(_hash, dep['sha256']);
    }
    if (dep.containsKey('installation_id')) return false;
    if (dep['source'] == 'official')
      return !dep.containsKey('sha256') || _matches(_hash, dep['sha256']);
    return _matches(_hash, dep['source']) && _matches(_hash, dep['sha256']);
  }

  /// Derived from the version's immutable files, never copied from the client.
  static Map<String, dynamic> snapshot(List<int>? bytes) {
    if (bytes == null) return {};
    if (bytes.length > 64 * 1024) throw const FormatException('能力清单过大');
    final manifest = jsonDecode(utf8.decode(bytes));
    if (manifest is! Map) throw const FormatException('能力清单格式无效');
    final id = manifest['id'], version = manifest['version'];
    final declared = manifest.containsKey('package_dependencies');
    if (!_matches(_id, id) || !_matches(_version, version)) {
      if (!declared) return {};
      throw const FormatException('声明包间依赖需要稳定的包 ID 和准确版本');
    }
    final deps = declared ? manifest['package_dependencies'] : const [];
    if (deps is! List || deps.length > 16)
      throw const FormatException('包间依赖必须是列表，最多 16 项');
    final identities = <String>{};
    for (final dep in deps) {
      if (dep is! Map ||
          !_validPin(dep) ||
          dep['id'] == id ||
          !identities.add(
            '${dep['source']}/${dep['installation_id']}/${dep['id']}',
          )) {
        throw const FormatException('包依赖的来源、标识、版本或摘要无效，或含自引用或重复项');
      }
    }
    return {
      'package_id': id,
      'package_version': version,
      if (deps.isNotEmpty) 'package_dependencies': deps,
    };
  }

  static Map? _installation(CloudStore store, String tenant, Map dep) {
    if (dep['source'] == 'installation') {
      final id = dep['installation_id'];
      final record = store.get('cap/$tenant/$id')?.value;
      return record != null &&
              record['id'] == id &&
              const {'upload', 'github', 'local'}.contains(record['origin'])
          ? record
          : null;
    }
    final official = dep['source'] == 'official';
    final pubId = official
        ? SkillMarket.publicationId('_official-curated', dep['id'])
        : dep['source'];
    final publication = store.get('skill-market/$pubId')?.value;
    final owner = publication?['owner_tenant'],
        original = publication?['capability_id'];
    if (owner is! String ||
        original is! String ||
        pubId != SkillMarket.publicationId(owner, original) ||
        official && (owner != '_official-curated' || original != dep['id']))
      return null;
    if (owner == tenant) {
      final own = store.get('cap/$tenant/$original')?.value;
      final published = publication?['record'];
      return own != null &&
              own['id'] == original &&
              own['owner_tenant'] == tenant &&
              published is Map &&
              published['current_version_id'] == own['current_version_id']
          ? own
          : null;
    }
    final id = 'market-$pubId';
    final installed = store.get('cap/$tenant/$id')?.value;
    final source = installed?['source'];
    return installed != null &&
            installed['id'] == id &&
            installed['origin'] == 'market' &&
            source is Map &&
            source['publication_id'] == pubId
        ? installed
        : null;
  }

  static bool available(CloudStore store, String tenant, Map version) =>
      _check(store, tenant, version);

  /// Only top-level pins are public. No other account's data is returned.
  static List<Map<String, dynamic>> statuses(
    CloudStore store,
    String tenant,
    Map version,
  ) {
    final rows = <Map<String, dynamic>>[];
    _check(store, tenant, version, rows: rows);
    return rows;
  }

  static bool _check(
    CloudStore store,
    String tenant,
    Map version, {
    List<Map<String, dynamic>>? rows,
  }) {
    if (!version.containsKey('package_dependencies')) return true;
    final verified = <(Object?, Object?)>{};
    final active = <Object?>{};
    final retired = OfficialPackageRetirements(store);
    var lookups = 0;

    String resolve(Object? dep) {
      if (dep is! Map ||
          !_validPin(dep) ||
          ++lookups > 64 ||
          active.length >= 16)
        return 'unavailable';
      final record = _installation(store, tenant, dep);
      if (record == null || record['deleted_at'] != null) return 'install';
      if (retired.isRetiredInstallation(record) ||
          !const {'skill', 'plugin'}.contains(record['kind']))
        return 'unavailable';
      if (record['enabled'] == false) return 'enable';
      final versions = record['versions'];
      final target = versions is List
          ? versions
                .whereType<Map>()
                .where((v) => v['id'] == record['current_version_id'])
                .firstOrNull
          : null;
      if (target == null) return 'unavailable';
      Map metadata = target;
      if (!target.containsKey('package_id')) {
        // Older official records carry registry metadata. For a private pin,
        // read only its manifest when resolving that specific older version.
        if (dep['source'] == 'official' &&
            target['capability_release'] is Map) {
          final release = target['capability_release'] as Map;
          metadata = {
            'package_id': release['id'],
            'package_version': release['version'],
          };
        } else {
          final artifact = target['artifact_key'];
          if (artifact is! String) return 'unavailable';
          try {
            final files = store.getImmutable(
              artifact,
              select: (p) => p == filename,
            );
            metadata = snapshot(files[filename]);
          } on Object {
            return 'unavailable';
          }
        }
      }
      if (metadata['package_id'] != dep['id'] ||
          metadata['package_version'] != dep['version'] ||
          dep.containsKey('sha256') && dep['sha256'] != target['content_hash'])
        return 'switch_version';
      final key = (record['id'], target['id']);
      if (verified.contains(key)) return 'ready';
      if (!active.add(record['id'])) return 'prerequisites';
      final children = metadata.containsKey('package_dependencies')
          ? metadata['package_dependencies']
          : const [];
      final ok =
          children is List &&
          children.length <= 16 &&
          children.every((child) => resolve(child) == 'ready');
      active.remove(record['id']);
      if (ok) verified.add(key);
      return ok ? 'ready' : 'prerequisites';
    }

    final deps = version['package_dependencies'];
    if (deps is! List || deps.length > 16) return false;
    var ready = true;
    for (final dep in deps) {
      final status = resolve(dep);
      if (status != 'ready') {
        ready = false;
        if (rows == null) break;
      }
      rows?.add({
        if (dep is Map)
          for (final key in [
            'source',
            'id',
            'version',
            'installation_id',
            'sha256',
          ])
            if (dep[key] is String) key: dep[key],
        'status': status,
      });
    }
    return ready;
  }
}
