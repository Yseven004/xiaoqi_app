import 'dart:convert';

import 'package:characters/characters.dart';
import 'package:crypto/crypto.dart';
import 'package:pi_resources/skill_reference.dart';
import 'package:yaml/yaml.dart';

import 'skill_market.dart';
import 'store.dart';

class CapabilityShares {
  CapabilityShares(this.store);

  final CloudStore store;

  static final _id = RegExp(r'^[A-Za-z0-9_-]{1,120}$');
  static final _recordId = RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$');
  static final _token = RegExp(r'^cs-[A-Za-z0-9_-]{32}$');
  static final _skillPath = RegExp(r'^(?:[A-Za-z0-9_-][A-Za-z0-9._-]*/)+SKILL\.md$');
  static final _skillName = RegExp(r'^[a-z0-9]+(?:-[a-z0-9]+)*$');
  static final _frontMatter = RegExp(r'^---\s*\r?\n([\s\S]*?)\r?\n---(?:\r?\n|$)');
  static const _maxSnapshot = 2 * 1024 * 1024;
  static const scopes = {'builtin', 'market', 'personal'};
  static const kinds = {'plugin', 'skill', 'mcp'};

  static bool validLink(String scope, String kind, String id) =>
      scopes.contains(scope) &&
      kinds.contains(kind) &&
      (scope == 'personal' ? _token : _id).hasMatch(id);

  String create(String tenant, String kind, String id, String token) {
    if (!kinds.contains(kind) || !_recordId.hasMatch(id) || !_token.hasMatch(token)) {
      throw const FormatException('条目标识无效');
    }
    final collection = kind == 'mcp' ? 'mcp' : 'cap';
    final key = '$collection/$tenant/$id';
    final indexKey = 'capability-share-index/$tenant/$kind/$id';
    return store.writeTransaction(() {
      final entry = store.get(key);
      if (entry == null || !isShareable(entry.value, kind)) {
        throw const FormatException('请先保存自己的条目');
      }
      final index = store.get(indexKey);
      final previousId = index?.value['id'];
      final createdAt = entry.value['created_at'];
      final presentation = entry.value['presentation'];
      final introduction = presentation is Map ? presentation['introduction'] : null;
      if (index?.value['revision'] == entry.revision &&
          index?.value['entry_created_at'] == createdAt &&
          (introduction is! String || introduction.isEmpty ||
              index?.value['includes_introduction'] == true) &&
          previousId is String) {
        return previousId;
      }
      final snapshot = _snapshot(entry.value, kind);
      if (utf8.encode(jsonEncode(snapshot)).length > _maxSnapshot) {
        throw const FormatException('条目内容过长，无法生成分享链接');
      }
      store.put('capability-share/$token', {
        'entry_key': key,
        'entry_created_at': createdAt,
        'snapshot': snapshot,
      }, null);
      store.put(indexKey, {
        'id': token,
        'entry_created_at': createdAt,
        'includes_introduction': true,
        'revision': entry.revision,
      }, index?.revision);
      return token;
    });
  }

  String createDraft(String tenant, Map input, String token) {
    final kind = input['kind'];
    final id = input['id'];
    if (kind is! String ||
        !const {'plugin', 'skill'}.contains(kind) ||
        id is! String ||
        !_recordId.hasMatch(id) ||
        !_token.hasMatch(token)) {
      throw const FormatException('草稿标识无效');
    }
    final key = 'draft/$tenant/$id';
    return store.writeTransaction(() {
      final saved = store.get(key);
      if (saved?.value['deleted_at'] != null) {
        throw const FormatException('草稿已经删除');
      }
      final raw = input['snapshot'];
      final Map draft;
      final bool serverOwned;
      if (raw is Map) {
        draft = raw;
        serverOwned = false;
      } else {
        if (saved == null ||
            input['expected_revision'] != saved.revision ||
            (saved.value['kind'] ?? 'skill') != kind) {
          throw RevisionConflict(key);
        }
        draft = saved.value;
        serverOwned = true;
      }
      final clean = _draftPresentation(draft);
      final rawName = draft['name'];
      final name = rawName is String && rawName.trim().isNotEmpty
          ? rawName
          : clean['title'];
      if (name is! String || name.trim().isEmpty || name.length > 128) {
        throw const FormatException('请填写草稿名称后分享');
      }
      final snapshot = _snapshot({
        'name': name.trim(),
        'description': clean['short_description'] ?? _draftDescription(draft['description']),
        'presentation': clean,
      }, kind, documents: _draftDocuments(draft, kind, serverOwned: serverOwned));
      final serialized = utf8.encode(jsonEncode(snapshot));
      if (serialized.length > _maxSnapshot) {
        throw const FormatException('草稿内容过长，无法生成分享链接');
      }
      final index = 'capability-draft-share-index/$tenant/$kind/$id/${sha256.convert(serialized)}';
      final previousId = store.get(index)?.value['id'];
      if (previousId is String) return previousId;
      store.put('capability-share/$token', {
        'entry_key': key,
        'source': 'draft',
        'snapshot': snapshot,
      }, null);
      store.put(index, {'id': token}, null);
      return token;
    });
  }

  static Map<String, dynamic> _draftPresentation(Map draft) {
    final raw = draft['presentation'];
    if (raw is! Map) return const {};
    final fields = <String, dynamic>{};
    for (final key in const [
      'title', 'icon_asset', 'icon_data', 'display_developer', 'display_version',
      'short_description', 'introduction', 'project_label',
    ]) {
      if (!raw.containsKey(key)) continue;
      final value = raw[key];
      if (value is! String) throw const FormatException('草稿展示资料格式无效');
      fields[key] = value;
    }
    return normalizeSkillPresentation({
      ...fields,
      if (raw.containsKey('examples')) 'examples': raw['examples'],
      if (_projectUrl(raw['project_url']) case final String url)
        'project_url': url,
    });
  }

  static String? _projectUrl(Object? raw) {
    final uri = raw is String ? Uri.tryParse(raw) : null;
    if (uri == null ||
        !const {'https', 'http'}.contains(uri.scheme) ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment) {
      return null;
    }
    return uri.toString();
  }

  static String _draftDescription(Object? value) => value is String && value.length <= 2048
      ? value.trim().characters.take(24).toString()
      : '';

  static Map<String, dynamic> _draftDocuments(Map draft, String kind, {required bool serverOwned}) {
    if (kind == 'skill') {
      final source = draft['content'];
      if (source == null || source == '') return const {};
      if (source is! String || _skillHeader(source) == null) {
        throw const FormatException('请先补齐 SKILL.md 中的 name、description 和正文');
      }
      return {'skill_content': displaySkillText(source)};
    }
    final files = draft[serverOwned ? 'files' : 'skill_sources'];
    if (files is! Map) return const {};
    final paths = files.keys.whereType<String>()
        .where((path) => path.length <= 240 && _skillPath.hasMatch(path))
        .toList()..sort();
    if (paths.length > 100) throw const FormatException('一次最多分享 100 个包含的技能');
    final skills = <Map<String, String>>[];
    for (final path in paths) {
      final raw = files[path];
      if (raw is! String || raw.length > _maxSnapshot * 2) continue;
      final String source;
      try {
        source = serverOwned ? utf8.decode(base64Decode(raw)) : raw;
      } on FormatException {
        continue;
      }
      final info = _skillHeader(source);
      if (info == null) continue;
      skills.add({'id': path, 'name': displaySkillText(info.$1), 'description': displaySkillText(info.$2), 'skill_content': displaySkillText(source)});
    }
    return skills.isEmpty ? const {} : {'skills': skills};
  }

  static (String, String)? _skillHeader(String source) {
    if (source.length > _maxSnapshot) return null;
    final match = _frontMatter.firstMatch(source);
    if (match == null || source.substring(match.end).trim().isEmpty ||
        match.group(1)!.length > 16 * 1024) return null;
    final Object? header;
    try {
      header = loadYaml(match.group(1)!);
    } on YamlException {
      return null;
    }
    if (header is! Map) return null;
    final name = header['name'];
    final description = header['description'];
    if (name is! String || name.length > 64 || !_skillName.hasMatch(name) ||
        description is! String || description.trim().isEmpty || description.length > 1024) {
      return null;
    }
    return (name, description.trim());
  }

  Map<String, dynamic>? read(String token) {
    if (!_token.hasMatch(token)) return null;
    final saved = store.get('capability-share/$token')?.value;
    if (saved == null) return null;
    final snapshot = (saved['snapshot'] as Map).cast<String, dynamic>();
    final presentation = snapshot['presentation'];
    if (presentation is Map && _projectUrl(presentation['project_url']) == null) {
      presentation.remove('project_url');
    }
    final entry = store.get(saved['entry_key'] as String);
    if (saved['source'] == 'draft') {
      return entry?.value['deleted_at'] == null ? snapshot : null;
    }
    if (entry == null ||
        (saved.containsKey('entry_created_at') &&
            saved['entry_created_at'] != entry.value['created_at']) ||
        !isShareable(entry.value, snapshot['kind'] as String)) {
      return null;
    }
    return snapshot;
  }

  static bool isShareable(Map entry, String kind) => kind == 'mcp'
      ? entry['catalog_id'] == null
      : entry['kind'] == kind &&
            entry['deleted_at'] == null &&
            entry['current_version_id'] is String &&
            entry['origin'] != 'market';

  Map<String, dynamic> _snapshot(Map entry, String kind, {Map<String, dynamic>? documents}) {
    final raw = entry['presentation'];
    final presentation = raw is Map ? raw : const {};
    final icon = entry['icon'];
    final iconFields = kind == 'mcp' && icon is Map ? icon : presentation;
    final name = presentation['title']?.toString().trim();
    final description = presentation['short_description'];
    return {
      'kind': kind,
      'name': name == null || name.isEmpty ? entry['name'] : name,
      'description': description ?? (kind == 'mcp' ? '' : entry['description']),
      'author': presentation['display_developer'] ?? '',
      'shared_view': true,
      'presentation': {
        if (presentation['introduction'] case final String text when text.isNotEmpty)
          'introduction': normalizeSkillIntroduction(text),
        for (final key in const ['icon_asset', 'icon_data'])
          if (iconFields[key] is String) key: iconFields[key],
        for (final key in [
          'display_developer',
          'display_version',
          'short_description',
          'examples',
          if (kind != 'mcp') 'project_label',
        ])
          if (presentation.containsKey(key)) key: presentation[key],
        if (kind != 'mcp')
          if (_projectUrl(presentation['project_url']) case final String url)
            'project_url': url,
      },
      if (kind != 'mcp') ...(documents ?? capabilitySkillDocuments(store, entry)),
    };
  }
}
