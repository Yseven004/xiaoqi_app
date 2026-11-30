import 'dart:io';

import 'package:path/path.dart' as p;

const builtinCapabilitySkills = <String, ({String name, String guide})>{
  'create-skill': (
    name: 'Create Skill',
    guide: '''
将用户明确要求复用的做法做成个人技能。先从当前请求、材料及实用例子提取目标、
触发条件、输入和交付物。信息够用就直接生成，仅在存在实质歧义时问一个具体问题。
使用 write_task_text_file 写好完整 SKILL.md，记录工具返回的 artifact_id。
YAML 须有英文连字符名称和清楚的 description，说明何时使用及何时不使用。
用主文件写关键步骤和可核查的完成标准。必要资源放 references、assets 或 scripts。
真实需要脚本才生成脚本，并验证运行要求。技能正文、文档和脚本不能授予权限。
按典型触发、相似但不应触发、缺少输入三种情况检查技能。工具或连接尚不可用时说明具体阻塞。
用 save_private_skill 将确切任务产物保存到个人技能。用户只要草稿时不调用保存，给出草稿文件。
收到已启用回执后只简短介绍技能。聊天宿主显示可点击的标签和启用状态。
''',
  ),
  'find-skills': (
    name: 'Find Skills',
    guide: '''
确认当前任务缺少什么能力。已有能力足够时直接使用。已有连接待登录时指向原连接。
缺少能力时调用 search_capability_market，给出少量公开搜索词，并核对实际用途和限制。
没有适用市场条目且用户允许联网时，用 web_search 搜索公开 GitHub 仓库。
用户给了 GitHub 链接可直接 inspect_github_capability。其他 GitHub 候选也先检查实际包及固定版本。
只找候选时给出来源、能做的事、尚需条件和其他可行候选。请用户选定差异明显的候选。
如果原任务需要安装，交给 Skill Installer 或 MCP 连接工具进行准确确认。查询不会安装或连接。
''',
  ),
  'skill-installer': (
    name: 'Skill Installer',
    guide: '''
为用户安装和管理私人技能或插件。候选可来自市场中的精确条目或已经检查的公开 GitHub 包。
从已检查结果获取 inspection_id、candidate_id 或市场 publication_id、publication_revision。
用 manage_personal_capability 查询本人安装或直接执行明确动作。重名或目标不明时请用户选择。
查看更新不改目前版本。GitHub 更新检查原来源，市场更新使用同一条发布记录的确切修订。
新来源、关键组件或要求改变时，由宿主展示更改并获得确认。个人记录才可启停、更新和卸载。
安装或启用成功后等待宿主把可用能力加入原任务。部分支持或待连接时据回执说明。
''',
  ),
};

const _builtinDescriptions = {
  'create-skill': 'Create Skill. 将用户的可重复流程创建为个人技能，或准备技能草稿。',
  'find-skills': 'Find Skills. 缺少能力或用户明确寻找技能、插件、MCP 时使用。',
  'skill-installer': 'Skill Installer. 安装、查询、启停、检查更新、更新或卸载个人技能和插件。',
};

String? selectedBuiltinCapability(Object? selection) {
  if (selection is! Map) return null;
  final id = selection['id'];
  if (id is! String) return null;
  if (selection['type'] == 'builtin_skill' &&
      builtinCapabilitySkills.containsKey(id)) {
    return id;
  }
  return selection['type'] == 'action' && id == 'create-skill' ? id : null;
}

Future<String> stageBuiltinCapabilitySkills(Directory workspace) async {
  final root = Directory(p.join(workspace.path, '.builtin-capabilities'));
  for (final entry in builtinCapabilitySkills.entries) {
    final directory = Directory(p.join(root.path, entry.key));
    await directory.create(recursive: true);
    await File(p.join(directory.path, 'SKILL.md')).writeAsString(
      '---\nname: ${entry.key}\ndescription: ${_builtinDescriptions[entry.key]}\n---\n'
      '# ${entry.value.name}\n${entry.value.guide}',
    );
  }
  return root.path;
}
