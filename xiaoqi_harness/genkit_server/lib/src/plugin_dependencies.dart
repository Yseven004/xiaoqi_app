import 'dart:convert';
import 'dart:collection';
import 'package:crypto/crypto.dart';

import 'mcp_connection_service.dart';
import 'store.dart';
import 'package_dependencies.dart';
import 'isolated_mcp_spec.dart';

class PluginDependencies {
  final connectionIds = <String>{};
  final connectionParents = <String, Set<String>>{};
  final _parentVersions = <String, Set<(String, String)>>{};

  void _bindParent(String connectionId, Map selection) {
    final id = selection['id'].toString();
    connectionParents.putIfAbsent(connectionId, () => {}).add(id);
    _parentVersions.putIfAbsent(connectionId, () => {}).add((
      id,
      selection['version_id'].toString(),
    ));
  }

  bool hasCurrentParent(CloudStore store, String tenant, String connectionId) {
    final parents = _parentVersions[connectionId];
    if (parents == null) return true;
    return parents.any((binding) {
      final record = store.get('cap/$tenant/${binding.$1}')?.value;
      final versions = record?['versions'];
      if (record == null ||
          record['enabled'] == false ||
          record['deleted_at'] != null ||
          versions is! List)
        return false;
      return versions.whereType<Map>().any(
        (version) =>
            version['id'] == binding.$2 &&
            PackageDependencies.available(store, tenant, version),
      );
    });
  }

  final isolatedConnections = <McpConnectionCredentials>[];
  final messages = <String>[];
  final unavailable = <String>[];
  final failures = <Map<String, String>>[];

  static Map<String, dynamic> declarations(Map<String, List<int>> files) {
    final result = <String, dynamic>{};
    final pending = Queue<Object>.of([
      '.mcp.json',
      'mcp.json',
      'plugin.json',
      '.claude-plugin/plugin.json',
      '.codex-plugin/plugin.json',
    ]);
    final visited = <String>{};
    final loadedMaps = <String, Map<String, dynamic>>{};
    while (pending.isNotEmpty && visited.length < 16) {
      final declaration = pending.removeFirst();
      if (declaration is Map) {
        result.addAll(Map<String, dynamic>.from(declaration));
        continue;
      }
      if (declaration is! String) throw const FormatException('插件连接声明格式无效');
      final path = declaration.replaceFirst(RegExp(r'^\./'), '');
      if (path.startsWith('/') ||
          path.contains('\\') ||
          path.split('/').any((part) => part == '..' || part == '.')) {
        throw const FormatException('插件连接配置路径越界');
      }
      if (!visited.add(path)) {
        // Repeated file references still participate in override order, without
        // rereading files or recursively expanding a reference cycle.
        if (loadedMaps[path] != null) result.addAll(loadedMaps[path]!);
        continue;
      }
      if (!files.containsKey(path)) continue;
      final config = jsonDecode(utf8.decode(files[path]!));
      if (config is! Map) continue;
      final servers = config['mcpServers'] ?? config['servers'];
      if (servers is Map) {
        loadedMaps[path] = Map<String, dynamic>.from(servers);
        result.addAll(loadedMaps[path]!);
      } else if (servers is String) {
        pending.addFirst(servers);
      } else if (servers is List) {
        // Load in declaration order, including inline definitions. Queuing the
        // maps as well as paths preserves the source's last-definition wins.
        for (final entry in servers.reversed) {
          if (entry is! String && entry is! Map) {
            continue; // Invalid entries never become connections or hide siblings.
          }
          pending.addFirst(entry as Object);
        }
      } else if (!path.endsWith('plugin.json')) {
        final direct = <String, dynamic>{};
        for (final entry in config.entries) {
          if (entry.value is Map &&
              ((entry.value as Map)['url'] != null ||
                  (entry.value as Map)['command'] != null)) {
            direct[entry.key.toString()] = entry.value;
          }
        }
        loadedMaps[path] = direct;
        result.addAll(direct);
      }
    }
    return result;
  }

  /// Reads declarations only. Plugin files never supply account credentials.
  static PluginDependencies resolve(
    CloudStore store,
    String tenant,
    Object? selections, {
    Iterable<String> preferredConnectionIds = const [],
  }) {
    final result = PluginDependencies();
    for (final selection
        in (selections is List ? selections : const []).whereType<Map>()) {
      final record = store.get('cap/$tenant/${selection['id']}')?.value;
      if (record == null ||
          record['kind'] != 'plugin' ||
          record['enabled'] == false ||
          record['deleted_at'] != null)
        continue;
      void addUnavailable(String message, {String component = 'plugin'}) {
        result.unavailable.add(message);
        result.failures.add({
          'parent_id': selection['id'].toString(),
          'version_id': selection['version_id'].toString(),
          'component': component,
          'name': record['name']?.toString() ?? '插件',
          'message': message,
        });
      }

      final versions = record['versions'];
      final version = (versions is List ? versions : const [])
          .whereType<Map>()
          .where((v) => v['id'] == selection['version_id'])
          .firstOrNull;
      if (version == null) {
        result.messages.add('插件 ${record['name']} 的所选版本已失效，请重新选择');
        addUnavailable('插件所选版本已失效', component: 'version');
        continue;
      }
      if (!PackageDependencies.available(store, tenant, version)) {
        addUnavailable('包依赖未安装、未启用或版本不匹配', component: 'package_dependencies');
        continue;
      }
      Map<String, List<int>> files;
      Map<String, dynamic> definitions;
      try {
        files = store.getImmutable(version['artifact_key'].toString());
        definitions = declarations(files);
      } on Object {
        result.messages.add('插件 ${record['name']} 的文件或连接声明不可用，请重新安装或选择');
        addUnavailable('插件文件或连接声明不可用', component: 'files');
        continue;
      }
      for (final entry in definitions.entries) {
        final config = entry.value;
        if (config is Map &&
            config['command'] is String &&
            config['url'] == null) {
          try {
            final spec = IsolatedMcpSpec.resolve(
              config,
              files,
              capabilityId: selection['id'].toString(),
              versionId: selection['version_id'].toString(),
            );
            final id =
                'stdio-${sha256.convert(utf8.encode('${selection['id']}/${selection['version_id']}/${entry.key}')).toString().substring(0, 24)}';
            result.isolatedConnections.add(
              McpConnectionCredentials(
                id: id,
                name: '${record['name']} · ${entry.key}',
                url: Uri.parse('isolated://workspace/$id'),
                bearerToken: null,
                isolated: spec,
              ),
            );
            result._bindParent(id, selection);
            result.messages.add(
              '插件 ${record['name']} 的 ${entry.key} 将在任务隔离工作区运行，默认断网',
            );
          } on FormatException catch (error) {
            addUnavailable(
              '插件连接 ${entry.key}：${error.message}',
              component: entry.key,
            );
            result.messages.add('插件连接 ${entry.key}：${error.message}');
          }
          continue;
        }
        if (config is! Map ||
            config['url'] is! String ||
            config['command'] != null) {
          addUnavailable('插件连接 ${entry.key} 需要尚未支持的本地宿主', component: entry.key);
          result.messages.add(
            '插件 ${record['name']} 的 ${entry.key} 需要尚未支持的本地宿主',
          );
          continue;
        }
        Uri url;
        try {
          url = McpConnectionService.parseRemoteUrl(config['url'] as String);
        } on FormatException {
          addUnavailable('插件连接 ${entry.key} 尚未配置有效地址', component: entry.key);
          result.messages.add(
            '插件 ${record['name']} 的 ${entry.key} 需要先配置有效的远程连接',
          );
          continue;
        }
        final matching = store
            .list('mcp/$tenant/', limit: 500)
            .where(
              (item) =>
                  item.$2.value['url'] == url.toString() &&
                  item.$2.value['deleted_at'] == null &&
                  item.$2.value['enabled'] != false,
            )
            .toList();
        final preferred = matching
            .where(
              (item) => preferredConnectionIds.contains(item.$2.value['id']),
            )
            .toList();
        final choices = preferred.isNotEmpty ? preferred : matching;
        if (choices.length > 1) {
          addUnavailable(
            '插件连接 ${entry.key} 对应多个账号，请选择准确的 MCP 连接',
            component: entry.key,
          );
          continue;
        }
        final owned = choices.firstOrNull;
        if (owned == null) {
          addUnavailable('插件连接 ${entry.key} 尚未绑定账号连接', component: entry.key);
          result.messages.add(
            '插件 ${record['name']} 的 MCP 依赖 ${entry.key} 尚未连接，请先在 MCP 连接器中完成设置；不得假称该依赖已执行',
          );
        } else {
          result.connectionIds.add(owned.$2.value['id'].toString());
          result._bindParent(owned.$2.value['id'].toString(), selection);
          result.messages.add(
            '插件 ${record['name']} 的 ${entry.key} 已绑定账号连接，调用仍需通过权限检查',
          );
        }
      }
      final warnings = (record['compatibility'] is Map
          ? record['compatibility']['warnings']
          : null);
      if (warnings is List)
        result.messages.addAll(
          warnings
              .map((value) => value.toString())
              .where((value) => !value.startsWith('MCP ')),
        );
    }
    return result;
  }
}
