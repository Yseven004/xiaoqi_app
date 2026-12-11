/// Device retrieval contributes bounded pointers. Only the authorized material
/// reader verifies and returns content and produces citable source receipts.
typedef LocalKnowledgePointer = ({int? page, String? chapter});

List<LocalKnowledgePointer> localKnowledgeCandidates(
  Map<String, dynamic> material,
  String? Function(String id) currentVersion,
) {
  final hint = material['local_knowledge'];
  final id = material['id'];
  if (hint is! Map || id is! String || hint['candidates'] is! List) return [];
  final version = hint['version'];
  if (version is! String ||
      !RegExp(r'^[a-f0-9]{64}$').hasMatch(version) ||
      version != currentVersion(id))
    return [];
  final result = <LocalKnowledgePointer>[];
  for (final candidate in (hint['candidates'] as List).take(3)) {
    if (candidate is! Map) continue;
    final page = candidate['page'], chapter = candidate['chapter_id'];
    if (page is int && page >= 1 && page <= 1000000 && chapter == null) {
      result.add((page: page, chapter: null));
    } else if (page == null &&
        material['reading_book_id'] is String &&
        chapter is String &&
        chapter.isNotEmpty &&
        chapter.length <= 256 &&
        !chapter.contains(RegExp(r'[\x00-\x1f]'))) {
      result.add((page: null, chapter: chapter));
    }
  }
  return result;
}
