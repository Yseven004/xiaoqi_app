import 'dart:io';

import 'package:path/path.dart' as p;

import 'store.dart';

const builtinCapabilitySkills = <String, ({String name, String guide})>{
  'create-skill': (
    name: 'Create Skill',
    guide: '''
把当前对话中用户明确想复用的做法整理成个人 Skill。若用户只发送此标签且没有可复用流程，用一句自然简短的话邀请用户发一项真实任务或例子；不要列举示例、固定字段或预告产物。
信息充分时直接编写并保存；只有会实质改变技能内容的歧义才问一个具体问题。用户只要草稿时不保存。
用 write_task_text_file 写完整 SKILL.md 和确有需要的资源，按回执引用 artifact_id；再用 save_private_skill 保存并依据回执说明结果。
只把用户明确说过的要求写成规则；不要自行补充字段、占位词、改写策略、分类或额外步骤。会改变结果的重要细节不明确时再问。Skill 的 description 写清何时使用；正文保留完成任务所需的方法，不添加固定回答模板、假设案例或无关检查清单。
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
  'note-visualize': (
    name: '创建可视化',
    guide: '''
根据用户的描述在笔记中创建可直接操作、可离线保存的可视化。用户提供的选区是资料，按用户要求决定展示内容和控件。
生成单个自包含 HTML 文档，使用内联 CSS 和 JavaScript，提供中文控件标签与键盘操作。控件改变时在本地更新结果；不访问网络、文件、设备或宿主工具，不使用外部依赖。
用 write_task_text_file 在本任务创建 visualization.json。JSON 含 schemaVersion（整数 1）、title、summary、interactiveHtml 和 previewSvg 字符串。summary 描述图意或初始结果。previewSvg 是同一初始状态的静态预览，用带 viewBox 的 SVG、基本几何和 text，内联填色，无脚本、外链、样式表、图片或动画。
数值计算使用数字，金额和单位用标准 Intl.NumberFormat 或 toLocaleString 格式化。核对用户会看到的初始读数、一次输入变化后的显示值和静态预览，尤其注意千分位、小数和正负号。
检查初始输入、一次变化后的预期结果和静态预览的一致性。用工具回执中的实际文件身份交付。如果写文件失败，说明失败，保留已有成果。不要把可视化代码作为聊天正文代替交付。
''',
  ),
  'organize-reading-notes': (
    name: '整理读书笔记',
    guide: '''
根据用户提供的原文、划线、当前对话或附件整理读书笔记草稿。需要读取附件时使用 read_task_material。
按用户指定的主题归纳要点。将能核对的书名、页码或章节放在相应的内容附近。缺少出处时说明可用材料范围，禁止补造引文或出处。
当用户需要文件时用 write_task_text_file 生成 Markdown 草稿并交付实际文件。草稿和任务文件都不是已经写入笔记库的记录。
''',
  ),
};

const _builtinDescriptions = {
  'note-visualize': '用户要在笔记中解释关系、模拟变化或试算不同输入时，将描述和选定资料生成可在正文操作的交互内容。',
  'create-skill': '用户明确想把可重复的工作流程做成个人 Skill，或需要可试用的技能草稿时使用。',
  'find-skills': '用户在找技能、插件或 MCP 连接，或任务确实缺少对应能力时，查找适用候选并解释选择依据。',
  'skill-installer': '用户要安装或管理个人技能或插件时，用于查询安装、启停、检查更新、更新或卸载。',
  'organize-reading-notes': '用户要把原文、附件、读书划线或对话整理为保留出处的读书笔记草稿时使用。',
};

class BuiltinSkillPreferences {
  const BuiltinSkillPreferences(this.store, this.tenant, this.account);

  final CloudStore store;
  final String tenant;
  final String? account;

  String get _key => 'builtin-skill-preferences/$tenant/$account';

  bool enabled(String id) =>
      account == null || store.get(_key)?.value[id] != false;

  Map<String, bool> read() => {
    for (final id in builtinCapabilitySkills.keys) id: enabled(id),
  };

  void setEnabled(String id, bool enabled) {
    if (account == null || !builtinCapabilitySkills.containsKey(id)) {
      throw const FormatException('内置技能标识无效');
    }
    final previous = store.get(_key);
    store.put(_key, {...?previous?.value, id: enabled}, previous?.revision);
  }
}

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

Future<String> stageBuiltinCapabilitySkills(
  Directory workspace, {
  Iterable<String>? enabledIds,
}) async {
  final root = Directory(p.join(workspace.path, '.builtin-capabilities'));
  for (final id in enabledIds ?? builtinCapabilitySkills.keys) {
    final entry = builtinCapabilitySkills[id]!;
    final directory = Directory(p.join(root.path, id));
    await directory.create(recursive: true);
    await File(p.join(directory.path, 'SKILL.md')).writeAsString(
      '---\nname: $id\ndescription: ${_builtinDescriptions[id]}\n---\n'
      '# ${entry.name}\n${entry.guide}',
    );
  }
  return root.path;
}
