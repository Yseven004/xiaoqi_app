/// A read-only A2UI surface attached to one local assistant reply.
final class AgentResultCardData {
  const AgentResultCardData({
    required this.surfaceId,
    required this.textAfter,
    required this.envelopes,
  });

  final String surfaceId;

  /// Offset from the end of the reply, so prepended commentary can vary.
  final int textAfter;
  final List<Map<String, dynamic>> envelopes;

  AgentResultCardData withTextAfter(int value) => AgentResultCardData(
    surfaceId: surfaceId,
    textAfter: value,
    envelopes: envelopes,
  );

  Map<String, Object?> toJson() => {
    'surface_id': surfaceId,
    'text_after': textAfter,
    'envelopes': envelopes,
  };

  static List<AgentResultCardData> fromPayload(Object? payload) {
    if (payload is! List) return const [];
    final cards = <AgentResultCardData>[];
    for (final raw in payload.whereType<Map>()) {
      final id = raw['surface_id'];
      final textAfter = raw['text_after'];
      final envelopes = raw['envelopes'];
      if (id is! String ||
          id.isEmpty ||
          textAfter is! int ||
          textAfter < 0 ||
          envelopes is! List ||
          envelopes.isEmpty) {
        continue;
      }
      final messages = envelopes.whereType<Map<String, dynamic>>().toList();
      if (messages.isEmpty) continue;
      cards.add(
        AgentResultCardData(
          surfaceId: id,
          textAfter: textAfter,
          envelopes: List.unmodifiable(messages),
        ),
      );
    }
    return List.unmodifiable(cards);
  }
}
