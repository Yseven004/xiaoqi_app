import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:pi_resources/builtin_catalog.dart';
import 'package:yaml/yaml.dart';

import 'builtin_capability_skills.dart';
import 'capability_import_service.dart';
import 'skill_market.dart';
import 'package_dependencies.dart';
import 'store.dart';

/// A turn-local allow-list. A model-provided ID can only address this list,
/// never another installation, tenant, or version.
class SelectedSkills {
  SelectedSkills(
    this.store,
    this.tenant,
    Object? selections, {
    bool discover = false,
    String query = '',
    bool allowUnavailable = false,
    Iterable<String> excludedIds = const [],
    List workBindings = const [],
  }) {
    selections ??= const [];
    if (selections is! List || selections.length > 16) {
      throw const FormatException('一次最多选择 16 个技能或插件');
    }
    final selectedParents = <String>{};
    for (final raw in selections) {
      if (raw is! Map) throw const FormatException('扩展引用格式无效');
      final id = _id(raw['id']);
      final versionId = _id(raw['version_id']);
      final componentId = raw['component_id'] == null
          ? null
          : _id(raw['component_id']);
      selectedParents.add(id);
      try {
        _select(id, versionId, componentId, allowUnavailable: allowUnavailable);
      } on Object {
        if (!allowUnavailable) rethrow;
        _unavailable(id, versionId: versionId);
      }
    }
    if (entries.length > 32)
      throw const FormatException('本次选择包含超过 32 个技能，请分次选择');
    explicitIds.addAll(entries.keys);
    if (discover) {
      final pinnedParents = selectedParents;
      final retired = OfficialPackageRetirements(store);
      for (final document in _candidates(store, tenant, query, workBindings)) {
        if (entries.length >= 128) break;
        final record = document.value;
        final id = record['id']?.toString() ?? '';
        final pinnedVersion = workBindings
            .whereType<Map>()
            .where((binding) => binding['id'] == id)
            .firstOrNull?['version_id'];
        if (record['enabled'] == false ||
            record['deleted_at'] != null ||
            (pinnedVersion == null &&
                BuiltinSkillPreferences.isLegacyNotes(record)) ||
            retired.isRetiredInstallation(record) ||
            excludedIds.contains(id) ||
            pinnedParents.contains(id) ||
            !const {'skill', 'plugin'}.contains(record['kind']))
          continue;
        try {
          final candidate = SelectedSkills(store, tenant, [
            {
              'id': id,
              'version_id': pinnedVersion ?? record['current_version_id'],
            },
          ]);
          for (final entry in candidate.entries.values) {
            if (entries.length >= 128) break;
            final index = candidate._index(entry);
            if (index.metadata['disable-model-invocation'] == true) continue;
            final alias = entry['id']!;
            entries.putIfAbsent(alias, () => entry);
            _indexes[alias] = index;
          }
        } on Object {
          // An invalid installed candidate cannot disable healthy capabilities.
          unavailableIds.add(id);
        }
      }
    }
  }

  // Rank lightweight summaries before reading any archive. Scan by cursor
  // so an exact match is discoverable even beyond the first page of installs.
  static Iterable<StoredDocument> _candidates(
    CloudStore store,
    String tenant,
    String query,
    List workBindings,
  ) sync* {
    final pinned = <String>{
      for (final binding in workBindings.whereType<Map>())
        if (binding['id'] is String) 'cap/$tenant/${binding['id']}',
    };
    final text = query.toLowerCase();
    final matches = <(int, int, String)>[];
    final fallback = <String>[];
    for (final (key, terms) in store.enabledCapabilityHints(tenant)) {
      if (pinned.contains(key)) continue;
      var score = 0;
      if (text.isNotEmpty) {
        for (final term in terms) {
          final word = term.toLowerCase().trim();
          if (word.length > score && text.contains(word)) score = word.length;
        }
      }
      if (score > 0) {
        matches.add((score, matches.length, key));
      } else {
        fallback.add(key);
      }
    }
    matches.sort(
      (a, b) => a.$1 == b.$1 ? a.$2.compareTo(b.$2) : b.$1.compareTo(a.$1),
    );
    for (final key
        in pinned.followedBy(matches.map((e) => e.$3)).followedBy(fallback)) {
      final doc = store.get(key);
      if (doc != null) yield doc;
    }
  }

  void _select(
    String id,
    String versionId,
    String? componentId, {
    required bool allowUnavailable,
  }) {
    final record = _record(id);
    final version = (record['versions'] as List)
        .whereType<Map>()
        .where((v) => v['id'] == versionId)
        .firstOrNull;
    if (version == null) throw StateError('扩展版本不存在，请刷新后重新选择');
    if (!PackageDependencies.available(store, tenant, version))
      throw StateError('包依赖未安装、未启用或版本不匹配');
    // Root skills keep their existing alias in persisted task checkpoints.
    final components =
        version['components'] is List &&
            (version['components'] as List).isNotEmpty &&
            (record['kind'] == 'plugin' ||
                const {'github', 'upload'}.contains(record['origin']))
        ? (version['components'] as List).whereType<Map>().toList()
        : <Map>[
            {
              'id': 'legacy',
              'root': '',
              'name': record['name'],
              'description': record['description'],
            },
          ];
    if (componentId != null && !components.any((c) => c['id'] == componentId)) {
      throw StateError('插件组件不存在或暂不支持');
    }
    final packageName = record['name'].toString();
    final title = capabilityDisplayName(packageName, record['presentation']);
    for (final component in components) {
      if (componentId != null && component['id'] != componentId) continue;
      if (component['type'] != null && component['type'] != 'skill') continue;
      final alias =
          'skill-${sha256.convert(utf8.encode('$id/$versionId/${component['id']}')).toString().substring(0, 24)}';
      final entry = {
        'id': alias,
        'parent_id': id,
        'version_id': versionId,
        'component_id': component['id'].toString(),
        'root': component['root'].toString(),
        'name': component['name']?.toString() ?? packageName,
        'package_name': packageName,
        'package_title': title,
        'display_name': componentId == null
            ? title
            : componentDisplayName(component, title),
        if (component['display_name'] case final String label
            when label.trim().isNotEmpty)
          'component_label': label,
        'description': component['description']?.toString() ?? '',
        'artifact_key': version['artifact_key'].toString(),
      };
      if (allowUnavailable) {
        try {
          _index(entry);
        } on Object {
          _unavailable(
            id,
            componentId: component['id'].toString(),
            versionId: versionId,
          );
          continue;
        }
      }
      entries[alias] = entry;
    }
  }

  final CloudStore store;
  final String tenant;
  final entries = <String, Map<String, String>>{};
  final explicitIds = <String>{};
  final unavailableIds = <String>[];
  final unavailableSelections = <Map<String, String>>[];
  final _packages = <String, Map<String, List<int>>>{};
  final _indexes = <String, ({Map metadata, List<String> paths})>{};
  static final _header = RegExp(r'^---\s*\r?\n([\s\S]*?)\r?\n---(?:\r?\n|$)');
  static final _script = RegExp(
    r'^scripts/.+\.(?:py|js|mjs|cjs|ts|mts|sh|bash)$',
  );

  bool hasCapabilityClaim(
    String capability,
    Iterable<String> aliases, {
    bool explicitOnly = false,
  }) {
    // A pinned archive remains readable. It cannot grant new device actions
    // once the publisher has withdrawn the package, even within a live turn.
    late final retired = OfficialPackageRetirements(store);
    for (final alias in aliases) {
      if (explicitOnly && !explicitIds.contains(alias)) continue;
      final entry = entries[alias];
      final parentId = entry?['parent_id'];
      if (parentId == null) continue;
      final record = store.get('cap/$tenant/$parentId')?.value;
      final curatedId = record?['curated_capability_id']?.toString();
      final source = record?['source'] as Map?;
      if (record == null ||
          record['enabled'] == false ||
          record['deleted_at'] != null ||
          record['origin'] != 'market' ||
          retired.isRetiredInstallation(record) ||
          curatedId == null ||
          curatedId.isEmpty ||
          source?['curated_capability_id'] != curatedId) {
        continue;
      }
      final version = (record['versions'] as List? ?? const [])
          .whereType<Map>()
          .where((item) => item['id'] == entry?['version_id'])
          .firstOrNull;
      if (version == null ||
          !PackageDependencies.available(store, tenant, version))
        continue;
      final release = version['capability_release'];
      final claims = release is Map && release['id'] == curatedId
          ? release['capabilities'] as List? ?? const []
          : const [];
      if (claims.contains(capability)) return true;
    }
    return false;
  }

  void _unavailable(String id, {String? componentId, String? versionId}) {
    final record = store.get('cap/$tenant/$id')?.value;
    unavailableSelections.add({
      'id': id,
      if (versionId != null) 'version_id': versionId,
      if (componentId != null) 'component_id': componentId,
      'name': capabilityDisplayName(
        record?['name']?.toString() ?? '所选扩展',
        record?['presentation'],
      ),
      'message': '所选扩展版本、组件或文件不可用，请刷新后重新选择',
    });
  }

  // SKILL.md is the authoritative source for disable-model-invocation.
  // Keep only the header and safe paths. In particular do not inflate or
  // retain scripts, binary assets and sibling components during discovery.
  ({Map metadata, List<String> paths}) _index(Map<String, String> entry) {
    _assertCurrent(entry);
    return _indexes.putIfAbsent(entry['id']!, () {
      final prefix = entry['root']!.isEmpty ? '' : '${entry['root']}/';
      final paths = <String>[];
      final files = store.getImmutable(
        entry['artifact_key']!,
        select: (path) {
          if (!path.startsWith(prefix)) return false;
          final relative = CapabilityImportService.safePath(
            path.substring(prefix.length),
          );
          if (relative == 'SKILL.md') return true;
          if (!relative.startsWith('.xiaoqi/') &&
              relative != CapabilityImportService.sourceExecutablesPath) {
            paths.add(relative);
          }
          return false;
        },
      );
      final content = utf8.decode(files['${prefix}SKILL.md'] ?? const []);
      final header = _header.firstMatch(content);
      final metadata = header == null ? null : loadYaml(header.group(1)!);
      if (metadata is! Map) throw const FormatException('技能缺少有效 YAML 信息');
      return (metadata: metadata, paths: paths..sort());
    });
  }

  Map metadata(Map<String, String> entry) => Map.from(_index(entry).metadata);

  bool hasScripts(Map<String, String> entry) =>
      _index(entry).paths.any(_script.hasMatch);

  /// Stage a description for Genkit's scan. The explicit preloader or the
  /// use_skill guard requests the body only after validating the binding.
  String document(Map<String, String> entry, {required bool includeBody}) {
    final bound = resolve({'skill_id': entry['id']});
    final alias = bound['id']!;
    // Match the package title shown by the composer as well as a component's
    // own name. Never use a client-provided label to resolve a binding.
    final names = {
      bound['package_title']!,
      bound['package_name']!,
      if (bound['component_label'] case final label?) label,
      bound['name']!,
    };
    final description = jsonEncode(
      "${bound['description']}（展示名为${bound['display_name']}，匹配名含${names.join('、')}）",
    );
    final catalog = '---\nname: $alias\ndescription: $description\n---\n';
    if (!includeBody) return catalog;
    final content = utf8.decode(resource(bound, 'SKILL.md') ?? const []);
    final header = _header.firstMatch(content);
    if (header == null) throw const FormatException('技能缺少 YAML 信息');
    final paths = _index(bound).paths;
    return '$catalog${content.substring(header.end)}\n\n技能内部 ID：$alias\n'
        '已安装资源：${paths.join('、')}\n'
        '使用 read_skill_resource 读取资料；使用 execute_skill_script 执行已安装脚本。';
  }

  List<int>? resource(Map entry, String path) {
    final bound = resolve({'skill_id': entry['id']});
    final relative = CapabilityImportService.safePath(path);
    final key = bound['root']!.isEmpty
        ? relative
        : '${bound['root']}/$relative';
    final artifact = bound['artifact_key']!;
    return (_packages[artifact] ??
        store.getImmutable(artifact, select: (path) => path == key))[key];
  }

  String namespace(Map<String, String> entry) {
    _assertCurrent(entry);
    const manifests = [
      'plugin.json',
      '.claude-plugin/plugin.json',
      '.codex-plugin/plugin.json',
    ];
    final key = entry['artifact_key']!;
    final package =
        _packages[key] ?? store.getImmutable(key, select: manifests.contains);
    for (final path in manifests) {
      final bytes = package[path];
      if (bytes == null) continue;
      final manifest = jsonDecode(utf8.decode(bytes));
      final name = manifest is Map ? manifest['name'] : null;
      if (name is! String || name.trim().isEmpty)
        throw const FormatException('插件名称空间声明无效');
      return name;
    }
    return _record(entry['parent_id']!)['name'].toString();
  }

  /// Curated identity is assigned by the trusted market installer.
  bool permitsGeneratedCode(Iterable<String> activeAliases) {
    for (final alias in activeAliases) {
      final entry = entries[alias];
      if (entry == null ||
          store
                  .get('cap/$tenant/${entry['parent_id']}')
                  ?.value['curated_capability_id'] !=
              'book-to-skill')
        continue;
      try {
        _assertCurrent(entry);
        return true;
      } on StateError {
        continue;
      }
    }
    return false;
  }

  Map<String, dynamic> reference(String alias) {
    final entry = resolve({'skill_id': alias});
    return {
      'id': entry['parent_id'],
      'version_id': entry['version_id'],
      'component_id': entry['component_id'],
      'name': entry['display_name'],
      'type': _record(entry['parent_id']!)['kind'],
    };
  }

  static String _id(Object? value) {
    final id = value?.toString() ?? '';
    if (!RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$').hasMatch(id)) {
      throw const FormatException('扩展 ID 或版本 ID 无效');
    }
    return id;
  }

  Map<String, dynamic> _record(String id) {
    final record = store.get('cap/$tenant/$id')?.value;
    if (record == null ||
        record['deleted_at'] != null ||
        record['enabled'] == false) {
      throw StateError('扩展不存在、已卸载或已停用');
    }
    return record;
  }

  Map<String, String> resolve(Map<String, dynamic> input) {
    final alias = input['skill_id']?.toString() ?? '';
    final entry =
        entries[alias] ??
        (alias.isEmpty && explicitIds.length == 1
            ? entries[explicitIds.single]
            : alias.isEmpty && entries.length == 1
            ? entries.values.single
            : null);
    if (entry == null) throw StateError('只能使用本次选中的技能，请使用目录中的技能 ID');
    _assertCurrent(entry);
    if (input['version_id'] != null &&
        input['version_id'] != entry['version_id']) {
      throw StateError('技能版本与本次绑定版本不一致');
    }
    return entry;
  }

  Map<String, List<int>> files(Map entry) {
    final bound = entries[entry['id']];
    if (bound == null) throw StateError('技能未获本次任务授权');
    _assertCurrent(bound);
    return CapabilityImportService.subtree(
      _packages.putIfAbsent(
        bound['artifact_key']!,
        () => store.getImmutable(bound['artifact_key']!),
      ),
      bound['root']!,
    );
  }

  /// Hook plugin-root paths refer to this same pinned installation, including
  /// shared plugin scripts; they never refer to the API host filesystem.
  Map<String, List<int>> hookFiles(Map entry) {
    final bound = resolve({'skill_id': entry['id']});
    return _packages.putIfAbsent(
      bound['artifact_key']!,
      () => store.getImmutable(bound['artifact_key']!),
    );
  }

  void _assertCurrent(Map<String, String> entry) {
    final record = _record(entry['parent_id']!);
    final version = (record['versions'] as List? ?? const [])
        .whereType<Map>()
        .where(
          (version) =>
              version['id'] == entry['version_id'] &&
              version['artifact_key'] == entry['artifact_key'],
        )
        .firstOrNull;
    if (version == null ||
        !PackageDependencies.available(store, tenant, version))
      throw StateError('本次绑定的技能版本或包依赖已失效，请重新选择');
    if (const {'github', 'upload'}.contains(record['origin']) &&
        !(version['components'] as List? ?? const []).whereType<Map>().any(
          (component) =>
              component['id'] == entry['component_id'] &&
              component['root'] == entry['root'] &&
              (component['type'] == null || component['type'] == 'skill') &&
              component['status'] != 'unsupported',
        )) {
      throw StateError('本次绑定的技能组件已移除或变更，请重新选择');
    }
  }
}
