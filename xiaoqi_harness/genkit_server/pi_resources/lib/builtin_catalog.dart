import 'memory.dart';

/// Stable wire IDs. User-visible names and aliases never authorize a call.
const superNotesId = 'conversation-notes';
const superNotesName = '超级笔记';
const notesDetailId = 'conversation-notes-skill';
const notesDetailName = '对话笔记';
const noteVisualizationSkillId = 'note-visualize';
const noteVisualizationDisplayName = '创建可视化';
const createSkillId = 'create-skill';
const createSkillDisplayName = '创建工具';
const findSkillsId = 'find-skills';
const findSkillsName = 'Find Skills';
const skillInstallerId = 'skill-installer';
const skillInstallerName = 'Skill Installer';
const memoryName = '记忆管理';

class BuiltinIdentity {
  const BuiltinIdentity(
    this.name, {
    this.aliases = const [],
    this.plugin = false,
    this.parentId,
  });

  final String name;
  final List<String> aliases;
  final bool plugin;
  final String? parentId;

  String get discoveryName => [
    name,
    if (plugin) '内置插件',
    if (parentId != null) '属于${builtinAgentCatalog[parentId]!.name}插件',
  ].join('，');
}

/// Only skills available to the ordinary Agent. Host actions such as context
/// compression and dedicated workflows do not acquire a skill binding here.
const builtinAgentCatalog = <String, BuiltinIdentity>{
  memorySkill: BuiltinIdentity(memoryName, aliases: ['记忆系统']),
  noteVisualizationSkillId: BuiltinIdentity(
    noteVisualizationDisplayName,
    parentId: superNotesId,
  ),
  superNotesId: BuiltinIdentity(
    superNotesName,
    aliases: ['笔记插件', notesDetailName],
    plugin: true,
  ),
  createSkillId: BuiltinIdentity(
    createSkillDisplayName,
    aliases: ['创建技能', '创建插件', 'Create Skill'],
    plugin: true,
  ),
  findSkillsId: BuiltinIdentity(findSkillsName, aliases: ['查找技能', '查找能力']),
  skillInstallerId: BuiltinIdentity(
    skillInstallerName,
    aliases: ['安装技能', '安装插件'],
  ),
};

/// This alias belongs to the built-in detail page only. Do not apply it to
/// private packages, connector IDs, or their component IDs.
String builtinExecutionId(String id) => id == notesDetailId ? superNotesId : id;

const defaultMenuTools = {
  'builtin:$createSkillId',
  'builtin:$noteVisualizationSkillId',
  'builtin:$superNotesId',
};

String componentDisplayName(Map component, String fallback) {
  for (final value in [component['display_name'], component['name']]) {
    if (value is String && value.trim().isNotEmpty) return value;
  }
  return fallback;
}

String capabilityDisplayName(String name, Object? presentation) {
  final title = presentation is Map ? presentation['title'] : null;
  return title is String && title.trim().isNotEmpty ? title : name;
}
