import 'capability_cloud_sync.dart';
import 'capability_models.dart';

Future<Map<String, Object?>> noteVisualizationSelection({
  CapabilityCloudSync? cloud,
}) async {
  final sync = cloud ?? CapabilityCloudSync.instance;
  final revision = sync.emailSessionRevision.value;
  final owner = await sync.capabilityOwnerEmail;
  if (owner == null) throw StateError('请登录后使用创建可视化');
  if (revision != sync.emailSessionRevision.value) {
    throw StateError('账号已切换，请重新选择');
  }
  await sync.requireBuiltinSkillEnabled(
    noteVisualizationSkillId,
    noteVisualizationDisplayName,
  );
  return const {
    'type': 'builtin_skill',
    'id': noteVisualizationSkillId,
    'name': noteVisualizationDisplayName,
  };
}
