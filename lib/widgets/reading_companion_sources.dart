import '../models/agent_material_evidence.dart';
import '../models/reading_companion_evidence.dart';

({
  String markdown,
  List<AgentMaterialEvidence> materials,
  Map<String, ReadingCompanionEvidence> readingTargets,
})
companionReplyCitations(
  String markdown,
  List<AgentMaterialEvidence> materials,
  List<ReadingCompanionEvidence> evidence,
) {
  final citedLocations = <(String?, int?, String?)>{
    for (final material in materials)
      if (markdown.contains('](${material.url})') ||
          markdown.contains('<${material.url}>'))
        (material.version?.toLowerCase(), material.page, material.chapterId),
  };
  final supplemental = <AgentMaterialEvidence>[];
  final targets = <String, ReadingCompanionEvidence>{};
  for (final entry in evidence) {
    // Some replies only carry a source in the reading evidence payload.
    if (!entry.showsAsA2ui ||
        !citedLocations.add((
          entry.sourceVersion,
          entry.page,
          entry.chapterId ?? entry.href,
        ))) {
      continue;
    }
    final citation = AgentMaterialEvidence(
      id: 'companion-reading-${supplemental.length + 1}',
      materialId: 'reading-book-${entry.sourceVersion}',
      title: '原文',
      page: entry.page,
      chapterId: entry.chapterId,
      locator: entry.label,
    );
    supplemental.add(citation);
    targets[citation.url] = entry;
  }
  if (supplemental.isEmpty) {
    return (markdown: markdown, materials: materials, readingTargets: targets);
  }
  final links = supplemental
      .map((citation) => '[原文](${citation.url})')
      .join('　');
  final sourceLine = '出处 $links';
  return (
    markdown: markdown.trim().isEmpty
        ? sourceLine
        : '${markdown.trimRight()}\n\n$sourceLine',
    materials: [...materials, ...supplemental],
    readingTargets: targets,
  );
}
