import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:pi_resources/skill_reference.dart';
import 'package:characters/characters.dart';
import 'package:pi_resources/builtin_catalog.dart'
    show retiredOfficialPackageIds;

import 'beta_auth.dart';
import 'capability_review.dart';
import 'store.dart';
import 'capability_installation_state.dart';
import 'plugin_dependencies.dart';
import 'mcp_connection_service.dart';
import 'personal_tool_service.dart' show PersonalToolService;

const skillIconAssets = {
  'research',
  'file-text',
  'book',
  'code',
  'database',
  'presentation',
  'table',
  'folder',
  'chat',
  'plugs',
  'gear',
  'search',
  'mcp',
  'extension',
};

String normalizeSkillIntroduction(String value) {
  if (value.length > 20000) throw const FormatException('introduction 超过长度限制');
  return value;
}

/// Presentation is display data. Project URLs are never fetched by the server.
Map<String, dynamic> normalizeSkillPresentation(
  Object? raw, {
  bool allowIncompleteDraft = false,
}) {
  if (raw == null) return {};
  if (raw is! Map) throw const FormatException('展示资料格式无效');
  String text(String key, int limit) {
    final value = raw[key]?.toString().trim() ?? '';
    if (value.length > limit) throw FormatException('$key 超过长度限制');
    return value;
  }

  String image(Object? raw, {bool icon = false}) {
    final value = raw?.toString() ?? '';
    if (value.isEmpty) return '';
    final match = RegExp(
      r'^data:image/(png|jpeg|webp|svg\+xml);base64,([A-Za-z0-9+/=]+)$',
    ).firstMatch(value);
    if (match == null)
      throw const FormatException('请选择 PNG、JPEG、WebP 或安全 SVG 图片');
    final bytes = base64Decode(match.group(2)!);
    if (bytes.isEmpty || bytes.length > (icon ? 128 : 512) * 1024) {
      throw FormatException(icon ? '图标不能超过 128 KB' : '单张介绍图片不能超过 512 KB');
    }
    final type = match.group(1);
    bool starts(List<int> signature) =>
        bytes.length >= signature.length &&
        List.generate(
          signature.length,
          (i) => bytes[i] == signature[i],
        ).every((v) => v);
    if (type == 'png' && !starts([137, 80, 78, 71, 13, 10, 26, 10]) ||
        type == 'jpeg' && !starts([255, 216, 255]) ||
        type == 'webp' &&
            !(starts([82, 73, 70, 70]) &&
                bytes.length > 12 &&
                ascii.decode(bytes.sublist(8, 12)) == 'WEBP')) {
      throw const FormatException('图片内容与文件类型不一致');
    }
    if (type == 'svg+xml') {
      final svg = utf8.decode(bytes);
      if (!icon ||
          !RegExp(r'<svg\b').hasMatch(svg) ||
          RegExp(
            r'<!|<\?|\bon\w+\s*=|\bhref\s*=|\bstyle\s*=|url\s*\(',
            caseSensitive: false,
          ).hasMatch(svg) ||
          RegExp(r'<\s*/?\s*([\w:-]+)')
              .allMatches(svg)
              .any(
                (m) => !const {
                  'svg',
                  'g',
                  'path',
                  'rect',
                  'circle',
                  'ellipse',
                  'line',
                  'polyline',
                  'polygon',
                  'title',
                  'desc',
                  'text',
                  'tspan',
                }.contains(m.group(1)),
              )) {
        throw const FormatException('SVG 仅支持不含脚本、外链和嵌入图片的固定图形');
      }
    }
    return value;
  }

  final asset = raw['icon_asset']?.toString() ?? 'research';
  if (!skillIconAssets.contains(asset))
    throw const FormatException('图标不在可选图标库中');
  final gallery = raw['images'] ?? const [];
  if (gallery is! List || gallery.length > 6)
    throw const FormatException('介绍图片最多 6 张');
  final layout = raw['image_layout'] ?? 'horizontal';
  if (layout != 'horizontal' && layout != 'grid')
    throw const FormatException('介绍图片布局无效');
  if (raw['short_description'] != null && raw['short_description'] is! String) {
    throw const FormatException('简介必须填写文本');
  }
  final shortDescription = text(
    'short_description',
    allowIncompleteDraft ? 20000 : 2048,
  ).replaceAll(RegExp(r'\s+'), ' ');
  if (!allowIncompleteDraft && shortDescription.characters.length > 24) {
    throw const FormatException('简介最多 24 个字符');
  }
  final website = text('project_url', 2048);
  if (website.isNotEmpty) {
    final uri = Uri.tryParse(website);
    if (uri == null ||
        !const {'http', 'https'}.contains(uri.scheme) ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty) {
      throw const FormatException('请输入有效的项目网站地址');
    }
  }
  final examples = raw['examples'] ?? const [];
  if (examples is! List ||
      examples.length > 3 ||
      examples.any((value) => value is! String || value.length > 500)) {
    throw const FormatException('最多填写 3 条使用示例，每条不超过 500 个字符');
  }
  return {
    'image_layout': layout,
    'title': text('title', 128),
    'introduction': normalizeSkillIntroduction(
      raw['introduction']?.toString() ?? '',
    ),
    'icon_asset': asset,
    'icon_data': image(raw['icon_data'], icon: true),
    if (raw.containsKey('short_description'))
      'short_description': shortDescription,
    if (raw.containsKey('display_developer'))
      'display_developer': text('display_developer', 128),
    if (raw.containsKey('display_version'))
      'display_version': text('display_version', 128),
    if (raw.containsKey('display_source'))
      'display_source': text('display_source', 1024),
    if (raw.containsKey('project_label'))
      'project_label': text('project_label', 128),
    if (raw.containsKey('project_url')) 'project_url': website,
    if (raw.containsKey('examples'))
      'examples': examples.cast<String>().map((value) => value.trim()).toList(),
    'images': [
      for (final item in gallery)
        if (item is Map)
          {
            'data': image(item['data']),
            'caption': (item['caption']?.toString() ?? '').substring(
              0,
              (item['caption']?.toString() ?? '').length.clamp(0, 200),
            ),
          }
        else
          throw const FormatException('介绍图片格式无效'),
    ],
  };
}

Map<String, dynamic> capabilitySkillDocuments(
  CloudStore store,
  Map record, {
  String? versionId,
  bool installedDirectory = false,
  String? reference,
}) {
  final wanted = versionId ?? record['current_version_id'];
  final version = (record['versions'] as List? ?? const [])
      .whereType<Map>()
      .where((item) => item['id'] == wanted)
      .firstOrNull;
  if (version == null) return const {};
  final inline = record['kind']=='skill' && version['content'] is String &&
      (version['content'] as String).isNotEmpty ? displaySkillText(version['content'] as String) : null;
  if (inline != null && (!installedDirectory || version['artifact_key'] is! String)) {
    return reference==null ? {'skill_content': inline} : const {};
  }
  // Public detail, installed documents and read-only snapshots share this
  // allowlist. Never project URLs, credentials, execution config or parameters.
  final parts = (version['components'] as List? ?? const []).whereType<Map>();
  final summary = <Map<String, Object>>[];
  if (record['kind'] == 'plugin') {
    for (final part in parts) {
      final type = part['type'];
      if (type is! String ||
          !const {
            'mcp',
            'tool',
            'agent',
            'command',
            'hook',
            'ui',
          }.contains(type)) {
        continue;
      }
      final name = part['name'];
      if (name is! String ||
          name.isEmpty ||
          name.length > 128 ||
          name.contains(RegExp(r'[\\/:?&#=\x00-\x1f]')))
        continue;
      summary.add({
        'type': type,
        'name': name,
        if (type == 'mcp') 'remote': part['url'] is String,
        if (part['status'] == 'unsupported') 'status': 'unsupported',
      });
    }
  }
  final extra = <String, dynamic>{
    if (summary.isNotEmpty) 'market_components': summary,
    if (record['internal_mcp'] == true && record['kind'] == 'plugin')
      'internal_mcp': true,
  };
  final artifact = version['artifact_key'];
  if (artifact is! String) return extra;
  final components = parts
      .where(
        (item) =>
            (item['type'] == null || item['type'] == 'skill') &&
            item['status'] != 'unsupported',
      )
      .toList();
  String path(Map component) {
    final root = component['root']?.toString() ?? '';
    return root.isEmpty ? 'SKILL.md' : '$root/SKILL.md';
  }

  final paths = record['kind'] == 'skill'
      ? const {'SKILL.md'}
      : components.map(path).toSet();
  if (paths.isEmpty) return extra;
  // Only list names and lengths for an authenticated installation. A preview
  // decompresses one file, after checking the exact version and skill root.
  // Marketplace listings and shared snapshots never inherit private files.
  final directory=<String,Map<String,int>>{};
  if (reference!=null && !installedDirectory) return const {};
  final roots = paths.map((path)=>path.substring(0,path.length-'SKILL.md'.length))
      .where((root)=>root.isEmpty||canDisplaySkillReference('docs/${root}index.md'))
      .toList()..sort((a,b)=>b.length.compareTo(a.length));
  final files = store.getImmutable(artifact, includeFile: (file,size){
    if(paths.contains(file)) return reference==null;
    if(!installedDirectory || (reference!=null && file!=reference))return false;
    final root=roots.where(file.startsWith).firstOrNull;
    if(root==null)return false;
    final relative=file.substring(root.length);
    if(!canDisplaySkillReference(relative))return false;
    (directory[root]??={})[relative]=size;
    return reference!=null && size>=0 &&
        size<=(isSkillRaster(relative)?maxSkillImageBytes:maxSkillTextBytes);
  });
  if(reference!=null){
    final data=files[reference];
    if(data==null)return const {};
    if(isSkillRaster(reference))return {'image_base64':base64Encode(data)};
    final body=readSkillReferenceText(data);
    return body==null?const {}:{'text':body};
  }
  Map<String,Object> index(String skill){
    final root=skill.substring(0,skill.length-'SKILL.md'.length);
    if(directory[root]==null)return const {};
    return {'directory':directory[root]!, 'reference_root':root};
  }
  String? content(String path) {
    final bytes = files[path];
    if (bytes == null || bytes.isEmpty) return null;
    try {
      return displaySkillText(utf8.decode(bytes));
    } on FormatException {
      return null;
    }
  }

  if (record['kind'] == 'skill') {
    final source = inline ?? content('SKILL.md');
    return source == null ? const {} : {'skill_content': source, ...index('SKILL.md')};
  }
  return {
    ...extra,
    'skills': [
      for (final component in components)
        {
          'id': component['id'],
          'name': component['name'] is String ? displaySkillText(component['name'] as String) : null,
          'description': component['description'] is String ? displaySkillText(component['description'] as String) : null,
          ...index(path(component)),
          if (component['has_scripts'] == true) 'has_scripts': true,
          'skill_content': content(path(component)),
        },
    ],
  };
}

class OfficialPackageRetirements {
  OfficialPackageRetirements(CloudStore store)
    : packageIds = {
        ...retiredOfficialPackageIds,
        ...(store.get(_key)?.value['ids'] as List? ?? const []).cast<String>(),
      };

  static const _key = 'official-registry/retired';
  final Set<String> packageIds;
  late final publicationIds = {
    for (final id in packageIds)
      SkillMarket.publicationId('_official-curated', id),
  };

  static void remember(CloudStore store, Set<String> retiredIds) {
    if (retiredIds.difference(retiredOfficialPackageIds).isEmpty) return;
    store.writeTransaction(() {
      final current = store.get(_key);
      final saved = (current?.value['ids'] as List? ?? [])
          .cast<String>()
          .toSet();
      final additions = retiredIds
          .difference(retiredOfficialPackageIds)
          .difference(saved);
      if (additions.isEmpty) return;
      store.put(_key, {
        'ids': [...saved, ...additions]..sort(),
      }, current?.revision);
    });
  }

  bool isRetiredGithubPackage(Object? sourceUrl, Object? root) =>
      sourceUrl is String &&
      sourceUrl.toLowerCase() ==
          'https://github.com/yseven004/xiaoqi-capabilities' &&
      root is String &&
      packageIds.contains(root.split('/').first);

  bool isRetiredInstallation(Map record) {
    final source = record['source'];
    // Older cached installations may have only the stable installation ID
    // or the curated package ID. Never infer an identity from its title.
    final id = record['id'];
    return switch (record['origin']) {
      'market' =>
        (id is String &&
                id.startsWith('market-') &&
                publicationIds.contains(id.substring(7))) ||
            publicationIds.contains(record['publication_id']) ||
            packageIds.contains(record['curated_capability_id']) ||
            (source is Map &&
                (publicationIds.contains(source['publication_id']) ||
                    packageIds.contains(source['curated_capability_id']))),
      'github' when source is Map => isRetiredGithubPackage(
        source['source_url'],
        source['root'],
      ),
      _ => false,
    };
  }
}

class SkillMarket {
  SkillMarket(this.store);
  final CloudStore store;

  static String publicationId(String tenant, String capabilityId) =>
      sha256.convert(utf8.encode('$tenant/$capabilityId')).toString();

  /// Preserve a version already bound to this task. A new task can inherit
  /// conversation context, but the context cannot restore a retired choice.
  void applyRetirement(
    String tenant,
    Map request, {
    Map? task,
    bool dropInheritedSelections = false,
  }) {
    final retiredPackages = OfficialPackageRetirements(store);
    bool blocked(Object? selection) {
      if (selection is! Map || selection['id'] is! String) return false;
      final id = selection['id'] as String;
      final record = store.get('cap/$tenant/$id');
      final retired = record != null
          ? retiredPackages.isRetiredInstallation(record.value)
          : id.startsWith('market-') &&
                retiredPackages.publicationIds.contains(id.substring(7));
      if (!retired) return false;
      final binding = task?['selection_binding'];
      final stored = binding is String
          ? (jsonDecode(binding) as List? ?? const [])
          : const [];
      return !stored.whereType<Map>().any(
        (item) =>
            item['id'] == id &&
            item['version_id'] == selection['version_id'] &&
            item['component_id'] == selection['component_id'],
      );
    }

    final selections = request['selected_capabilities'];
    final tag = request['capability'];
    final blockedTag =
        tag is Map &&
        const {'skill', 'plugin'}.contains(tag['type']) &&
        !(selections is List &&
            selections.whereType<Map>().any(
              (item) => item['id'] == tag['id'] && !blocked(item),
            )) &&
        blocked(tag);
    if (selections is List && selections.any(blocked) || blockedTag) {
      if (!dropInheritedSelections) {
        throw const FormatException('所选官方扩展已下架，请移除标签后继续');
      }
      if (selections is List) {
        request['selected_capabilities'] = selections
            .where((item) => !blocked(item))
            .toList();
      }
      if (blockedTag) request.remove('capability');
    }
  }

  Iterable<StoredDocument> get publications sync* {
    final retired = OfficialPackageRetirements(store).publicationIds;
    String? cursor;
    while (true) {
      final page = store.list('skill-market/', afterKey: cursor, limit: 128);
      for (final (_, doc) in page) {
        if (!retired.contains(doc.value['id'])) yield doc;
      }
      if (page.length < 128) return;
      cursor = page.last.$1;
    }
  }

  Iterable<StoredDocument> publicationsFor(String tenant) {
    if (!BetaAuth.isAccountTenant(store, tenant)) return publications;
    return publications.where((doc) => _isBetaVisible(doc, tenant));
  }

  StoredDocument? publicationFor(String tenant, String id) {
    final doc = store.get('skill-market/$id');
    if (doc == null ||
        OfficialPackageRetirements(store).publicationIds.contains(id))
      return null;
    return !BetaAuth.isAccountTenant(store, tenant) ||
            _isBetaVisible(doc, tenant)
        ? doc
        : null;
  }

  StoredDocument? curatedPublication(String id) {
    if (OfficialPackageRetirements(store).publicationIds.contains(id))
      return null;
    final doc = store.get('skill-market/$id');
    return doc?.value['owner_tenant'] == '_official-curated' ? doc : null;
  }

  static bool _isBetaVisible(StoredDocument doc, String tenant) =>
      doc.value['owner_tenant'] == '_official-curated' ||
      doc.value['reviewed'] == true ||
      doc.value['owner_tenant'] == tenant;

  StoredDocument publish(
    String tenant,
    String id,
    int revision,
    int publishedRevision, {
    bool reviewed = false,
    bool verifiedAuthor = false,
  }) {
    final record = store.get('cap/$tenant/$id');
    if (record == null || record.value['deleted_at'] != null) {
      throw const FormatException('技能不存在');
    }
    if (record.revision != revision) throw const RevisionConflict('skill');
    final value = record.value;
    if (!const {'skill', 'plugin'}.contains(value['kind']) ||
        !(value['origin'] == 'local' && value['owner_tenant'] == tenant ||
            reviewed &&
                verifiedAuthor &&
                const {'github', 'upload'}.contains(value['origin']))) {
      throw const FormatException('只有作者可以发布自己创建的扩展');
    }
    final presentation = reviewed
        ? CapabilityReview.publicPresentation(value)
        : normalizeSkillPresentation(value['presentation']);
    if ((presentation['title']?.toString() ?? '').isEmpty ||
        (value['description']?.toString().trim() ?? '').isEmpty) {
      throw const FormatException('请填写展示名称和一句话简介');
    }
    final versionId = value['current_version_id'];
    final versions = (value['versions'] as List? ?? [])
        .whereType<Map>()
        .where((v) => v['id'] == versionId)
        .toList();
    if (versions.length != 1 || versions.single['artifact_key'] == null) {
      throw const FormatException('请先保存完整的技能内容');
    }
    // Verify the immutable package still exists before replacing a public snapshot.
    final package = store.getImmutable(
      versions.single['artifact_key'].toString(),
    );
    CapabilityReview.check(
      package,
      display: {
        'name': value['name'],
        'description': value['description'],
        'presentation': presentation,
      },
      strict: true,
    );
    if (value['kind'] == 'plugin') checkPluginCredentials(package);
    final publicId = publicationId(tenant, id);
    final key = 'skill-market/$publicId';
    final previous = store.get(key);
    if ((previous?.revision ?? 0) != publishedRevision) {
      final published = previous?.value['record'];
      if (published is Map &&
          published['current_version_id'] == versionId &&
          published['name'] == value['name'] &&
          published['description'] == value['description'] &&
          jsonEncode(published['presentation']) == jsonEncode(presentation)) {
        return previous!;
      }
      throw RevisionConflict(key);
    }
    // Only fields derived from the reviewed package belong to an installation.
    // Future private fields must stay private by default.
    final publicRecord = {
      if (value['internal_mcp'] == true)
        ...PersonalToolService.versionMetadata(package),
      for (final field in const [
        'schema_version',
        'id',
        'kind',
        'name',
        'description',
        'current_version_id',
        'created_at',
        'updated_at',
        'internal_mcp',
      ])
        if (value.containsKey(field)) field: value[field],
    };
    final publicVersion = {
      for (final field in const [
        'id',
        'number',
        'content_hash',
        'created_at',
        'artifact_key',
        'ui_manifest_checked',
        'components',
        'package_id',
        'package_version',
        'package_dependencies',
        'plugin_command_profile',
        'plugin_agent_profile',
        'plugin_hook_profile',
      ])
        if (versions.single.containsKey(field)) field: versions.single[field],
    };
    return store.writeTransaction(() {
      if (reviewed)
        CapabilityReview(store).rememberPublication(tenant, package);
      return store.put(key, {
        'id': publicId,
        'owner_tenant': tenant,
        'capability_id': id,
        if (reviewed) 'reviewed': true,
        'author':
            reviewed &&
                (presentation['display_developer']
                        ?.toString()
                        .trim()
                        .isNotEmpty ??
                    false)
            ? presentation['display_developer']
            : 'π 用户',
        'published_at': DateTime.now().toUtc().toIso8601String(),
        'record': {
          ...publicRecord,
          'versions': [publicVersion],
          'presentation': presentation,
        },
      }, previous?.revision);
    });
  }

  static void checkPluginCredentials(Map<String, List<int>> package) {
    // Connection credentials belong to each installer, never a public package.
    void check(Object? config, [String key = '']) {
      if (config is Map) {
        if (config['url'] is String && config['command'] == null) {
          McpConnectionService.parseRemoteUrl(config['url'] as String);
        }
        for (final entry in config.entries) {
          check(entry.value, entry.key.toString());
        }
      } else if (config is List) {
        for (final value in config) {
          check(value, key);
        }
      } else if (config is String &&
          RegExp(
            r'authorization|api[_-]?key|token|password|secret',
            caseSensitive: false,
          ).hasMatch(key)) {
        final literal = config
            .replaceAll(RegExp(r'\$\{[A-Za-z_][A-Za-z0-9_]*\}'), '')
            .replaceFirst(RegExp(r'^Bearer\s+', caseSensitive: false), '')
            .trim();
        if (literal.isNotEmpty)
          throw const FormatException('发布包不能包含连接凭据，请使用环境变量占位，由安装者单独配置');
      }
    }

    check(PluginDependencies.declarations(package));
  }

  Map<String, dynamic> listing(
    StoredDocument doc,
    String tenant, {
    bool detail = false,
  }) {
    final value = doc.value;
    if (OfficialPackageRetirements(
      store,
    ).publicationIds.contains(value['id'])) {
      throw const FormatException('此官方扩展已下架');
    }
    final record = Map<String, dynamic>.from(value['record'] as Map);
    final presentation = Map<String, dynamic>.from(
      record['presentation'] as Map,
    );
    final summary = presentation['short_description'];
    if (!detail) presentation.remove('images');
    Map<String, dynamic> documents = const {};
    if (detail) {
      try {
        documents = capabilitySkillDocuments(store, record);
      } on FormatException {
        // A missing or unreadable artifact should not hide the listing.
      } on FileSystemException {
        // The immutable artifact may have been removed after publication.
      }
    }
    return {
      'id': value['id'],
      'kind': record['kind'],
      'name': record['name'],
      'description': !detail && summary is String && summary.isNotEmpty
          ? summary
          : record['description'],
      'author': value['author'],
      if (value['curated_by'] != null) 'curated_by': value['curated_by'],
      if (value['owner_tenant'] == '_official-curated' &&
          value['capability_id'] is String)
        'curated_capability_id': value['capability_id'],
      if (value['provenance'] != null) 'provenance': value['provenance'],
      'is_owner': value['owner_tenant'] == tenant,
      'publication_revision': doc.revision,
      if (detail) 'current_version_id': record['current_version_id'],
      if (detail)
        'versions': [
          for (final raw in record['versions'] as List? ?? const [])
            if (raw is Map)
              {
                'id': raw['id'],
                'number': raw['number'],
                if (raw['package_id'] != null) ...{
                  'package_id': raw['package_id'],
                  'package_version': raw['package_version'],
                  'content_hash': raw['content_hash'],
                  if (raw.containsKey('package_dependencies'))
                    'package_dependencies': raw['package_dependencies'],
                },
                if (raw['version_label'] != null)
                  'version_label': raw['version_label'],
                'created_at': raw['created_at'],
              },
        ],
      if (detail && value['capability_release'] is Map)
        'capability_release': value['capability_release'],
      ...documents,
      'presentation': presentation,
      'published_at': value['published_at'],
      'capability_id': value['owner_tenant'] == tenant
          ? value['capability_id']
          : null,
    };
  }

  StoredDocument install(
    String tenant,
    String id,
    int revision, {
    int? expectedInstallationRevision,
  }) {
    final publication = publicationFor(tenant, id);
    if (publication == null) {
      throw const FormatException('技能未发布或已不可用');
    }
    if (publication.revision != revision)
      throw const RevisionConflict('publication');
    final value = publication.value;
    if (value['owner_tenant'] == tenant) {
      final key = 'cap/$tenant/${value['capability_id']}';
      final own = store.get(key);
      if (own == null) throw const FormatException('作者记录不存在，请从草稿恢复');
      if (expectedInstallationRevision != null &&
          expectedInstallationRevision != own.revision) {
        throw RevisionConflict(key);
      }
      if (own.value['deleted_at'] == null && own.value['enabled'] != false)
        return own;
      return store.put(key, {
        ...own.value,
        'deleted_at': null,
        'enabled': true,
        'show_in_menu': true,
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      }, own.revision);
    }
    final key = 'cap/$tenant/market-$id';
    final old = store.get(key);
    if (expectedInstallationRevision != null &&
        expectedInstallationRevision != old?.revision) {
      throw RevisionConflict(key);
    }
    if (old != null &&
        (old.value['origin'] != 'market' ||
            (old.value['source'] as Map?)?['publication_id'] != id)) {
      throw const FormatException('此安装标识已被其他作品使用，原内容保留');
    }
    final record = Map<String, dynamic>.from(value['record'] as Map)
      ..remove(uiInstallationGrantsKey)
      ..remove('owner_tenant');
    if (old != null &&
        old.value['deleted_at'] == null &&
        old.value['current_version_id'] == record['current_version_id'] &&
        (old.value['source'] as Map?)?['publication_revision'] == revision) {
      return old;
    }
    // Updates retain versions referenced by unfinished work and user settings.
    final versions = <String, Map>{};
    Map<String, Object?> displaySnapshot(Map data) => {
      for (final key in const [
        'name',
        'description',
        'presentation',
        'compatibility',
        'keywords',
      ])
        if (data.containsKey(key)) key: data[key],
    };
    for (final raw in [
      ...?old?.value['versions'] as List?,
      ...?record['versions'] as List?,
    ]) {
      if (raw is! Map || raw['id'] is! String) {
        throw const FormatException('扩展版本记录无效，原安装保留');
      }
      final previous = versions[raw['id']];
      if (previous != null && previous['artifact_key'] != raw['artifact_key']) {
        throw const FormatException('已发布版本的内容发生变化，原安装保留');
      }
      if (previous != null &&
          previous['capability_release'] is Map &&
          raw['capability_release'] is Map &&
          jsonEncode(previous['capability_release']) !=
              jsonEncode(raw['capability_release'])) {
        throw const FormatException('已发布版本的权限声明发生变化，原安装保留');
      }
      final versionId = raw['id'] as String;
      final display = switch (versionId) {
        _ when versionId == record['current_version_id'] => displaySnapshot(
          record,
        ),
        _ when previous?['market_display'] is Map =>
          previous!['market_display'],
        _ when raw['market_display'] is Map => raw['market_display'],
        _ when versionId == old?.value['current_version_id'] => displaySnapshot(
          old!.value,
        ),
        _ => null,
      };
      versions[versionId] = {
        ...raw,
        if (display != null) 'market_display': display,
      };
    }
    if (old?.value['internal_mcp'] == true &&
        old?.value['current_version_id'] != record['current_version_id']) {
      PersonalApiGrant.revoke(store, tenant, 'market-$id');
    }
    return store.put(key, {
      ...record,
      'versions': versions.values.toList(),
      'id': 'market-$id',
      'origin': 'market',
      if (old?.value['deleted_at'] == null &&
          old?.value[uiInstallationGrantsKey] is Map)
        uiInstallationGrantsKey: old!.value[uiInstallationGrantsKey],
      if (value['owner_tenant'] == '_official-curated' &&
          value['capability_id'] is String)
        'curated_capability_id': value['capability_id'],
      'deleted_at': null,
      'source': {
        'publication_id': id,
        if (value['owner_tenant'] == '_official-curated' &&
            value['capability_id'] is String)
          'curated_capability_id': value['capability_id'],
        'author': value['author'],
        if (value['curated_by'] != null) 'curated_by': value['curated_by'],
        if (value['provenance'] != null) 'provenance': value['provenance'],
        if (value['capability_release'] is Map)
          'capability_release': value['capability_release'],
        'publication_revision': revision,
      },
      'enabled': old?.value['enabled'] ?? true,
      if (old?.value['keywords_edited'] == true) ...{
        'keywords': old!.value['keywords'],
        'keywords_edited': true,
      },
      'show_in_menu': old?.value['show_in_menu'] ?? true,
      'updated_at': DateTime.now().toUtc().toIso8601String(),
    }, old?.revision);
  }
}
