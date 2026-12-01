/// Projects the latest version of each logical output without changing the
/// task's artifact journal. Older downloads remain addressable by artifact ID.
List<Map<String, dynamic>> latestTaskDeliveryArtifacts(Object? raw) {
  if (raw is! List) return const [];
  final delivered = <Map<String, dynamic>>[];
  final positions = <(String, String), int>{};
  for (final value in raw.whereType<Map>()) {
    final artifact = Map<String, dynamic>.from(value);
    final outputPath = artifact['sandbox_output_path'];
    final workspacePath = artifact['workspace_path'];
    final key = artifact['internal'] == true
        ? null
        : outputPath is String && outputPath.isNotEmpty
        ? (
            artifact['sandbox_output_scope']?.toString() ?? 'sandbox',
            outputPath,
          )
        : workspacePath is String && workspacePath.isNotEmpty
        ? ('text', workspacePath)
        : null;
    final previousIndex = positions[key];
    if (previousIndex == null) {
      if (key != null) positions[key] = delivered.length;
      delivered.add(artifact);
      continue;
    }
    final issuedAt = artifact['sandbox_output_issued_at'];
    final previousIssuedAt =
        delivered[previousIndex]['sandbox_output_issued_at'];
    if (issuedAt is num &&
        previousIssuedAt is num &&
        issuedAt < previousIssuedAt) {
      // A recovered earlier execution can arrive after a later file version.
      continue;
    }
    delivered[previousIndex] = artifact;
  }
  return delivered;
}
