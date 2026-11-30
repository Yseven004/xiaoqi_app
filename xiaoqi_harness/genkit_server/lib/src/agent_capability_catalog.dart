import 'mcp_connection_service.dart';
import 'skill_market.dart';
import 'store.dart';

List<Map<String, dynamic>> searchCapabilityMarket(
  CloudStore store,
  McpConnectionService mcp,
  String tenant, {
  required String query,
  String kind = 'all',
}) {
  final words = query.toLowerCase().trim().split(RegExp(r'[\s,，、]+'));
  if (words.length > 6 || words.any((word) => word.length > 48)) {
    throw const FormatException('市场搜索请使用不超过六个简短的公开关键词');
  }
  int score(String title, Iterable<Object?> fields) {
    final name = title.toLowerCase();
    final text = fields.join(' ').toLowerCase();
    return words.where((word) => word.isNotEmpty).fold(0, (score, word) {
      return score +
          (name.contains(word)
              ? 3
              : text.contains(word)
              ? 1
              : 0);
    });
  }

  final results = <(int, Map<String, dynamic>)>[];
  for (final (_, doc) in store.list('skill-market/', limit: 200)) {
    final record = doc.value['record'];
    if (record is! Map ||
        !const {'skill', 'plugin'}.contains(record['kind']) ||
        (kind != 'all' && kind != record['kind'])) {
      continue;
    }
    final presentation = record['presentation'] as Map?;
    final name = presentation?['title']?.toString().trim() ?? '';
    final title = name.isEmpty ? record['name'].toString() : name;
    final relevance = score(title, [
      record['name'],
      record['description'],
      ...?record['keywords'] as List?,
    ]);
    if (relevance == 0) continue;
    results.add((relevance, marketCapabilityCandidate(store, tenant, doc)));
  }
  if (kind == 'mcp' || kind == 'all') {
    for (final entry in mcp.catalog()) {
      if (entry.status != 'verified' || entry.runtime != 'remote_https') {
        continue;
      }
      final relevance = score(entry.name, [
        entry.id,
        entry.description,
        ...entry.keywords,
      ]);
      if (relevance == 0) continue;
      results.add((
        relevance,
        {
          'kind': 'mcp',
          'source': 'market',
          'catalog_id': entry.id,
          'name': entry.name,
          'description': entry.description,
          'version': entry.version,
          'requires_login': entry.requiresLogin,
        },
      ));
    }
  }
  results.sort((a, b) => b.$1.compareTo(a.$1));
  return [for (final (_, result) in results.take(8)) result];
}

Map<String, dynamic> marketCapabilityCandidate(
  CloudStore store,
  String tenant,
  StoredDocument doc,
) {
  final listing = SkillMarket(store).listing(doc, tenant, detail: true);
  final presentation = listing['presentation'] as Map?;
  final name = presentation?['title']?.toString().trim() ?? '';
  return {
    'kind': listing['kind'],
    'source': 'market',
    'publication_id': listing['id'],
    'publication_revision': listing['publication_revision'],
    'version_id': listing['current_version_id'],
    'name': name.isEmpty ? listing['name'] : name,
    'description': listing['description'],
    'author': listing['author'],
    if (listing['capability_release'] is Map)
      'release': listing['capability_release'],
  };
}

Map<String, dynamic> personalCapabilitySummary(StoredDocument doc) {
  final value = doc.value;
  final title = (value['presentation'] as Map?)?['title']?.toString().trim();
  return {
    'id': value['id'],
    'name': title?.isNotEmpty == true ? title : value['name'],
    'slug': value['name'],
    'description': value['description'],
    'kind': value['kind'],
    'origin': value['origin'],
    'version_id': value['current_version_id'],
    'revision': doc.revision,
    'enabled': value['enabled'] != false && value['deleted_at'] == null,
    'deleted': value['deleted_at'] != null,
    if (value['compatibility'] is Map) 'compatibility': value['compatibility'],
  };
}
