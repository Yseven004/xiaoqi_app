import 'capability_cloud_sync.dart';
import 'capability_models.dart';
import 'capability_store.dart';

Future<Map<String, Object?>> noteVisualizationSelection({
  bool onlyComponent = true,
}) async {
  final cloud = CapabilityCloudSync.instance;
  final revision = cloud.emailSessionRevision.value;
  final owner = await cloud.capabilityOwnerEmail;
  if (owner == null) throw StateError('请登录后使用创建可视化');
  final records = await CapabilityStore.instance.listForOwner(owner);
  if (revision != cloud.emailSessionRevision.value) {
    throw StateError('账号已切换，请重新选择');
  }
  for (final record in records) {
    if (!record.enabled ||
        record.syncState != CapabilitySyncState.synced ||
        record.kind != CapabilityKind.plugin ||
        record.origin != 'market' ||
        record.source['curated_capability_id'] != 'conversation-notes') {
      continue;
    }
    final version = record.currentVersion;
    final component = version?.components
        .where((item) => item['root'] == 'skills/note-visualize')
        .firstOrNull;
    if (component?['id'] is String) {
      return {
        'type': 'plugin',
        'id': record.id,
        'version_id': version!.id,
        if (onlyComponent) 'component_id': component!['id'],
        'name': '创建可视化',
      };
    }
  }
  throw StateError('请在插件市场安装并启用笔记插件');
}
