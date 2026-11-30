import '../features/ai_study_annotation/domain/ai_chat_web_source.dart';

/// The same public fields back live rendering and persisted replies.
abstract interface class AgentReplyMetadata {
  List<Map<String, Object?>> get agentProcessDetails;
  List<AiChatWebSource> get agentWebSources;
  List<AgentMaterialEvidence> get materialEvidence;
}

/// A server-issued reference to a document used in one assistant reply.
/// Targets are resolved from the current account and never from a model-supplied path.
final class AgentMaterialEvidence {
  const AgentMaterialEvidence({
    required this.id,
    required this.materialId,
    required this.title,
    this.version,
    this.page,
    this.chapterId,
    this.locator = '',
  });
  final String id, materialId, title, locator;
  final String? version, chapterId;
  final int? page;

  String get url => 'pi-source:$id';
  String get label => [
    title,
    if (locator.isNotEmpty) locator else if (page != null) '第 $page 页',
  ].join(' · ');
  Map<String, Object?> toJson() => {
    'id': id,
    'material_id': materialId,
    'title': title,
    if (version != null) 'source_version': version,
    if (page != null) 'page': page,
    if (chapterId != null) 'chapter_id': chapterId,
    if (locator.isNotEmpty) 'locator': locator,
  };

  static List<AgentMaterialEvidence> fromPayload(Object? input) {
    if (input is! List) return const [];
    final references = <String, AgentMaterialEvidence>{};
    for (final item in input.whereType<Map>()) {
      final id = item['id'],
          materialId = item['material_id'],
          title = item['title'];
      if (id is! String ||
          !RegExp(r'^[a-zA-Z0-9._-]{1,160}$').hasMatch(id) ||
          materialId is! String ||
          materialId.isEmpty ||
          title is! String ||
          title.trim().isEmpty)
        continue;
      final version = item['source_version'],
          page = item['page'],
          chapterId = item['chapter_id'],
          locator = item['locator'];
      if (page != null && (page is! int || page < 1 || chapterId != null))
        continue;
      references[id] = AgentMaterialEvidence(
        id: id,
        materialId: materialId,
        title: title,
        version: version is String ? version : null,
        page: page as int?,
        chapterId: chapterId is String ? chapterId : null,
        locator: locator is String ? locator : '',
      );
    }
    return references.values.toList(growable: false);
  }
}
