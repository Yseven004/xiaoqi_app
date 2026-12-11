import 'dart:convert';

import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html;
import 'capability_host_contract.dart';

/// Declarative capabilities understood by UI host API 1. The manifest never
/// selects a Dart class, arbitrary native action or network resource.
class UiExtensionManifest {
  static const filename = 'xiaoqi-capability.json';
  static const slots = {
    'chat.message',
    'chat.action',
    'reader.toolbar',
    'reader.overlay',
    'reader.sidebar',
    'workspace.panel',
    'task.status',
  };
  static const _components = {
    'reader.annotation.toolbar': ('native', {'reader.toolbar'}),
    'reader.annotation.overlay': ('native', {'reader.overlay'}),
    'reader.annotation.sidebar': ('native', {'reader.sidebar'}),
    'host.card': ('schema', slots),
    'host.action': ('native', {'chat.action', 'workspace.panel'}),
    'web.view': ('web', {'workspace.panel'}),
  };
  static const _permissions = {
    'reader.selection',
    'reader.annotations',
    'workspace.panel',
    'chat.compose',
  };
  static final _id = RegExp(r'^[a-z0-9][a-z0-9._-]{0,63}$');
  static final _resource = RegExp(
    r'^(?:[A-Za-z0-9_-][A-Za-z0-9._-]*/)*[A-Za-z0-9_-][A-Za-z0-9._-]*\.html$',
  );

  static List<Map<String, dynamic>> parse(
    List<int>? bytes,
    List<int>? Function(String path) resource,
  ) {
    if (bytes == null) return const [];
    if (bytes.length > 64 * 1024) throw const FormatException('UI 清单过大');
    final manifest = jsonDecode(utf8.decode(bytes));
    if (manifest is! Map) throw const FormatException('能力清单格式无效');
    if (!manifest.containsKey('ui')) return const [];
    // Version 1 resolves executable/MCP dependencies through the existing
    // plugin package format. It has no installer for arbitrary UI runtimes.
    const fields = {
      'id',
      'version',
      'type',
      'developer',
      'display_name',
      'short_description',
      'description',
      'host_api',
      'required_tools',
      'runtime',
      'capabilities',
      'package_dependencies',
      'mcp',
      'ui',
      'source_commit',
      'asset_url',
      'asset_sha256',
    };
    bool supportedNames(String key, Set<String> supported) {
      if (!manifest.containsKey(key)) return true;
      final values = manifest[key];
      return values is List &&
          values.every(supported.contains) &&
          values.toSet().length == values.length;
    }

    if (manifest.keys.any((k) => !fields.contains(k)) ||
        manifest.containsKey('runtime') &&
            (manifest['runtime'] is! Map ||
                (manifest['runtime'] as Map).isNotEmpty) ||
        manifest['mcp'] != null ||
        !supportedNames('required_tools', capabilityHostTools) ||
        !supportedNames('capabilities', capabilityHostClaims)) {
      throw const FormatException('UI 清单含未支持的字段或宿主依赖，请使用插件依赖声明');
    }
    final ui = manifest['ui'];
    if (ui is! Map ||
        ui['schema_version'] != 1 ||
        manifest['host_api'] != 1 ||
        !const {null, 'plugin'}.contains(manifest['type']) ||
        ui.keys.any(
          (k) => !const {
            'schema_version',
            'extensions',
            'permissions',
          }.contains(k),
        )) {
      throw const FormatException('UI 清单或宿主版本不兼容');
    }
    if (manifest['id'] is! String ||
        !_id.hasMatch(manifest['id']) ||
        manifest['version'] is! String ||
        !RegExp(
          r'^(0|[1-9][0-9]{0,8})\.(0|[1-9][0-9]{0,8})\.(0|[1-9][0-9]{0,8})$',
        ).hasMatch(manifest['version'])) {
      throw const FormatException('UI 插件标识或版本无效');
    }
    final developer = _label(manifest['developer'], 100);
    final permissions = ui['permissions'];
    final entries = ui['extensions'];
    if (permissions is! List ||
        permissions.length > _permissions.length ||
        permissions.any((v) => !_permissions.contains(v)) ||
        permissions.toSet().length != permissions.length ||
        entries is! List ||
        entries.isEmpty ||
        entries.length > 16) {
      throw const FormatException('UI 扩展列表或权限无效');
    }
    final ids = <String>{};
    final result = <Map<String, dynamic>>[];
    var htmlSize = 0;
    for (final row in entries) {
      if (row is! Map ||
          row.keys.any(
            (k) => !const {
              'id',
              'slot',
              'renderer',
              'component',
              'component_version',
              'title',
              'text',
              'action',
              'resource',
            }.contains(k),
          ))
        throw const FormatException('UI 扩展字段无效');
      final id = row['id'], slot = row['slot'], component = row['component'];
      final spec = _components[component];
      if (id is! String ||
          !_id.hasMatch(id) ||
          !ids.add(id) ||
          spec == null ||
          spec.$1 != row['renderer'] ||
          !spec.$2.contains(slot) ||
          row['component_version'] != 1) {
        throw const FormatException('UI 扩展标识、插槽或组件版本不兼容');
      }
      final action = row['action'];
      if (slot == 'reader.overlay' && action != null) {
        throw const FormatException('阅读覆盖层只支持展示，操作请放在工具栏或侧栏');
      }
      if (action != null &&
          !(action == 'reader.annotate' &&
              const {
                'reader.annotation.toolbar',
                'reader.annotation.sidebar',
              }.contains(component) &&
              permissions.contains('reader.selection')) &&
          !(action == 'workspace.open' &&
              const {
                'host.card',
                'host.action',
                'web.view',
              }.contains(component) &&
              permissions.contains('workspace.panel')) &&
          !(action == 'chat.select' &&
              slot == 'chat.action' &&
              const {'host.card', 'host.action'}.contains(component) &&
              permissions.contains('chat.compose'))) {
        throw const FormatException('UI 操作或所需权限无效');
      }
      if ((component == 'reader.annotation.overlay' ||
                  component == 'reader.annotation.sidebar') &&
              !permissions.contains('reader.annotations') ||
          component == 'host.action' && action == null ||
          component == 'reader.annotation.toolbar' &&
              action != 'reader.annotate') {
        throw const FormatException('组件缺少所需操作或权限');
      }
      String? safeHtml;
      if (component == 'web.view') {
        final path = row['resource'];
        if (path is! String || path.length > 180 || !_resource.hasMatch(path)) {
          throw const FormatException('Web 面板须使用包内 HTML 资源');
        }
        final content = resource(path);
        if (content == null ||
            content.length > 32 * 1024 ||
            (htmlSize += content.length) > 64 * 1024) {
          throw const FormatException('Web 面板资源缺失或超出大小限制');
        }
        safeHtml = _safeHtml(content, action: action as String?);
      } else if (row.containsKey('resource')) {
        throw const FormatException('仅 Web 面板支持资源字段');
      }
      result.add({
        'extension_id': id,
        'slot': slot,
        'renderer': spec.$1,
        'component': component,
        'component_version': 1,
        'title': _label(row['title'], 80),
        if (row.containsKey('text')) 'text': _label(row['text'], 1200),
        if (action != null) 'action': action,
        if (safeHtml != null) 'web_html': safeHtml,
        'permissions': permissions.cast<String>(),
        'plugin_id': manifest['id'],
        'plugin_version': manifest['version'],
        'developer': developer,
      });
    }
    return result;
  }

  static String _label(Object? value, int limit) {
    if (value is! String ||
        value.trim().isEmpty ||
        value.length > limit ||
        RegExp(
          r'[\x00-\x08\x0B\x0C\x0E-\x1F\x7F\u202A-\u202E\u2066-\u2069]',
        ).hasMatch(value)) {
      throw const FormatException('UI 文本无效或过长');
    }
    return value.trim();
  }

  static String _safeHtml(List<int> bytes, {String? action}) {
    const tags = {
      'p',
      'br',
      'hr',
      'h1',
      'h2',
      'h3',
      'h4',
      'ul',
      'ol',
      'li',
      'strong',
      'em',
      'b',
      'i',
      'pre',
      'code',
      'span',
      'div',
      'section',
      'article',
      'table',
      'thead',
      'tbody',
      'tr',
      'th',
      'td',
      'blockquote',
      'details',
      'summary',
      'label',
      'button',
      'input',
    };
    final source = html.parse(utf8.decode(bytes)).body!;
    final out = StringBuffer();
    var nodes = 0;
    void append(dom.Node node, int depth) {
      if (++nodes > 2000 || depth > 32)
        throw const FormatException('Web 面板结构过于复杂');
      if (node is dom.Text) {
        out.write(const HtmlEscape().convert(node.data));
      } else if (node is dom.Element && tags.contains(node.localName)) {
        final tag = node.localName;
        if (tag == 'input') {
          if (node.attributes['type'] == 'checkbox') {
            out.write(
              node.attributes.containsKey('checked')
                  ? '<input type="checkbox" checked>'
                  : '<input type="checkbox">',
            );
          }
          return;
        }
        if (tag == 'button') {
          final canOpen =
              action == 'workspace.open' &&
              node.attributes['data-pi-action'] == action;
          out.write(
            canOpen
                ? '<button type="button" data-pi-action="workspace.open">'
                : '<button type="button" disabled>',
          );
        } else {
          out.write('<$tag>');
        }
        for (final child in node.nodes) {
          append(child, depth + 1);
        }
        if (tag != 'hr' && tag != 'br') out.write('</$tag>');
      }
    }

    for (final child in source.nodes) {
      append(child, 0);
    }
    return out.toString();
  }
}
