import 'store.dart';
import 'task_delivery_artifacts.dart';

final _safeTask = RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$');

bool ownsTaskFiles(Map task, String? account, Object? deviceId) =>
    (task['annotation_account'] == null ||
        task['annotation_account'] == account) &&
    (task['_request_account'] == null || task['_request_account'] == account) &&
    (task['annotation_account'] != null ||
        task['_request_account'] != null ||
        task['device_id'] == deviceId);

List<Map<String, dynamic>> validateArtifactReferences(
  CloudStore store,
  String tenantId,
  Object? references, {
  String? annotationAccount,
  Object? deviceId,
}) {
  if (references is! List) return const [];
  final result = <Map<String, dynamic>>[];
  final verified = <String, Map<String, Map<String, dynamic>>>{};
  for (final raw in references.whereType<Map>().take(20)) {
    final id = raw['id']?.toString() ?? '';
    final parts = id.split('/');
    if (parts.length != 2) continue;
    final taskId = parts.first;
    final byId = verified.putIfAbsent(
      taskId,
      () => {
        for (final file in _taskFiles(
          store,
          tenantId,
          taskId,
          annotationAccount,
          deviceId,
          latest: false,
        ))
          file['id'] as String: file,
      },
    );
    final trusted = byId[id];
    if (trusted != null) result.add(trusted);
  }
  return result;
}

Iterable<Map<String, dynamic>> _taskFiles(
  CloudStore store,
  String tenantId,
  String taskId,
  String? account,
  Object? deviceId, {
  required bool latest,
}) sync* {
  if (!_safeTask.hasMatch(taskId)) return;
  final task = store.get('task/$tenantId/$taskId')?.value;
  if (task == null || !ownsTaskFiles(task, account, deviceId)) return;
  final records = task['artifacts'];
  if (records is! List) return;
  final files = latest
      ? latestTaskDeliveryArtifacts(records).reversed
      : records.whereType<Map>();
  for (final raw in files) {
    if (raw['internal'] == true) continue;
    final id = raw['id']?.toString();
    final key = raw['object_key'];
    if (id == null ||
        key is! String ||
        !key.startsWith('tenants/$tenantId/tasks/$taskId/artifacts/'))
      continue;
    yield {
      ...Map<String, dynamic>.from(raw),
      'id': '$taskId/$id',
      'task_id': taskId,
    };
  }
}

/// Resolves only server-owned artifact records belonging to visible ancestor
/// tasks. Remote URLs and arbitrary client filesystem paths are never trusted.
List<Map<String, dynamic>> visibleTaskArtifacts(
  CloudStore store,
  String tenantId,
  Iterable<String> visibleTaskIds, {
  String? annotationAccount,
  Object? deviceId,
}) {
  final result = <String, Map<String, dynamic>>{};
  for (final taskId in visibleTaskIds.toSet().toList().reversed.take(40)) {
    for (final artifact in _taskFiles(
      store,
      tenantId,
      taskId,
      annotationAccount,
      deviceId,
      latest: true,
    )) {
      result[artifact['id'] as String] = artifact;
      if (result.length == 20) return result.values.toList();
    }
  }
  return result.values.toList();
}
