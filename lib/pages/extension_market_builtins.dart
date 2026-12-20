part of 'extension_market_page.dart';

enum _BuiltinAction { chat, read, find, scan, draw, convert, notes }

const _readMaterial = ('read_task_material', '读取本次任务的附件和可用材料');
const _writeDraft = ('write_task_text_file', '写出本次任务的 Markdown 草稿文件');
const _findBook = ('find_book_material', '按书名、作者、ISBN 或版次查找电子书');
const _inspectBook = ('inspect_book_source', '核对电子书来源、版本和文件入口');

class _BuiltinCapability {
  const _BuiltinCapability(
    this.id,
    this.name,
    this.description,
    this.category, {
    this.examples = const [],
    this.kind = ExtensionKind.skill,
    this.action = _BuiltinAction.chat,
    this.tools = const [],
    this.skills = const [],
    this.website,
    this.upstream,
    this.developer = marketOfficialDeveloper,
    this.sourceAsset,
    this.version,
    this.introduction,
  });

  final String id, name, description, category, developer;
  final String? website, upstream, version, sourceAsset, introduction;
  final ExtensionKind kind;
  final _BuiltinAction action;
  final List<String> examples, skills;
  final List<(String, String)> tools;

  List<String> get chatExamples => examples;

  String get switchId => builtinExecutionId(id);

  String? unavailableLabel(Map<String, bool>? settings) {
    if (action != _BuiltinAction.chat || settings == null) return null;
    if (settings[switchId] == null) return '当前服务暂不支持';
    final parentId = builtinAgentCatalog[switchId]?.parentId;
    if (parentId != null && settings[parentId] == false) {
      return '${builtinAgentCatalog[parentId]!.name}已停用';
    }
    return settings[switchId] == false ? '已停用' : null;
  }

  _MarketEntry get entry => _MarketEntry(
    id: id,
    name: name,
    description: description,
    kind: kind,
    category: category,
    author: developer,
    url: website,
    artworkCatalogId: id,
    examples: chatExamples,
    introduction: introduction,
    keywords: [category, ...chatExamples],
    aliases: switch (id) {
      'reading-companion' => const ['AI 伴读', '沉浸伴读'],
      superNotesId => const [
        '笔记插件',
        notesDetailName,
        noteVisualizationDisplayName,
      ],
      'drawing-board' => const ['绘图画板', '画板', '标注图片'],
      createSkillId => const ['Create Skill', '生成技能', '创建技能', '创建插件', '生成 MCP'],
      memorySkill => const ['记忆系统', '查阅记忆', '记住', '更新记忆', '遗忘记忆'],
      compressionSkill => const ['压缩上下文', '精简对话', '压缩对话'],
      browserOperationId => const ['网页截图', '网页截屏', '截图', 'Playwright'],
      findSkillsId => const ['查找能力', '查找技能', '搜索插件', '查找 MCP'],
      skillInstallerId => const ['安装技能', '安装插件', '管理技能', '管理插件'],
      'markitdown' => const ['Microsoft', '微软', 'MarkItDown'],
      _ => const [],
    },
    builtIn: true,
  );

  String get button => switch (action) {
    _BuiltinAction.chat => '在聊天中使用',
    _BuiltinAction.read => '打开知识库',
    _BuiltinAction.find => '去知识库找书',
    _BuiltinAction.scan => '去知识库扫描',
    _BuiltinAction.draw => '打开画板',
    _BuiltinAction.convert => '选择文件',
    _BuiltinAction.notes => '打开笔记',
  };
}

const _builtinPlugins = <_BuiltinCapability>[
  _BuiltinCapability(
    superNotesId,
    superNotesName,
    superNotesIntro,
    notesDetailName,
    examples: [
      '帮我记下一个读书方法。每读完一章，合上书，凭记忆写下三个要点。',
      '帮我列一份两天一夜的露营清单，按用途分类，存成笔记。',
      '帮我把几条关于「时间管理」的笔记合成一篇，先让我看看找到了哪些。',
    ],
    introduction:
        '聊天时，遇到想留下的内容，直接说一句「帮我记下来」。一句灵感可以原样记下，一段长对话也可以请 π 提炼重点，整理成提纲或清单。保存前，你可以修改标题，选择要存入的笔记本。\n\n'
        '1. 找到旧笔记，接着写\n忘了笔记的标题也没关系，告诉 π 你还记得的内容就行。例如「找到那份露营清单，帮我在照明用品里加上头灯和备用电池」。\n\n'
        '2. 整理零散的笔记\n读同一本书时，摘抄、感想和疑问可能分散在好几条笔记里。你可以让 π 把它们合成一篇读书笔记，按章节整理，再把还想深入了解的问题列在最后。\n\n'
        '3. 让笔记图文并茂\n聊天中生成的图片、表格和可视化图表，都可以让 π 插入笔记的指定位置。例如将每周的训练记录整理成表格，插在训练计划下面，方便日后查看。',
    kind: ExtensionKind.plugin,
    action: _BuiltinAction.chat,
    skills: [notesDetailId, noteVisualizationSkillId],
    tools: [('manage_notes', '查找、整理和保存笔记')],
  ),
  _BuiltinCapability(
    'reading-companion',
    '超级阅读插件',
    '支持批注、连续翻译和 AI 伴读的内置阅读器。',
    '阅读辅助',
    examples: [
      '用一个生活中的例子解释这段话。',
      '书里前面是怎么介绍这个概念的？请标出原文出处。',
      '根据我选的这段话出一道思考题，等我回答后再讲解。',
    ],
    introduction:
        '从知识库打开 EPUB 电子书或 PDF 文档，即可开始阅读。阅读器会自动保存阅读进度，下次打开时，随时接着读。\n\n'
        '1. 自定义阅读体验\n自由切换明暗主题、上下滑动和左右翻页。阅读 EPUB 或重排后的 PDF 时，还可以调整字号、行距、页面边距，体验仿真翻页，找到适合自己的阅读方式。\n\n'
        '2. 随手记录阅读心得\n遇到喜欢的段落，可以划线、添加批注，也可以通过图片和录音记录自己的想法。还支持将批注加入笔记库，方便日后整理和回顾。\n\n'
        '3. 轻松阅读外文书籍\n开启连续翻译，翻页时自动翻译新的内容。遇到需要仔细推敲的句子，可以随时切换回原文，进行对照阅读。\n\n'
        '4. AI 智能伴读\n阅读过程中遇到难以理解的内容，选中原文即可让 π 结合上下文进行讲解。你还可以围绕书中的观点展开讨论、查找相关章节，或回到原文核对出处。',
    kind: ExtensionKind.plugin,
    action: _BuiltinAction.read,
    tools: [_readMaterial],
  ),
  _BuiltinCapability(
    createSkillId,
    createSkillDisplayName,
    '告诉 π 你想做什么，把任何想法变成能反复使用的插件/技能以及MCP。',
    '工具创作',
    examples: [
      '做一个书摘复习工具。每条书摘生成一道问题，答案单独放在最后。',
      '帮我做一个读书会报名统计工具。先用示例数据试算人数，再告诉我接入报名表需要什么。',
      '我有一份图书借阅系统的接口说明。帮我创建一个仅供 π 使用的 MCP 服务，能查到期日就行。先告诉我需要提供什么。',
    ],
    introduction:
        '比如你每次做读书卡都要整理原文、写下感想、设计问题。把这套做法告诉 π，下次就能直接用。\n\n'
        '1. 先用已有的工具\nπ 会先找能完成任务的技能和插件。如果你只是想换一种输出格式，可以直接调整已有工具。\n\n'
        '2. 做出缺少的功能\n你可以让 π 把操作步骤整理成技能，或把几项功能做成插件。需要连接自己的服务时，π 还可以根据接口说明创建并运行仅供 π 使用的 MCP 服务。\n\n'
        '3. 试用、保存和修改\n通过检查后，先看工具用示例资料做出了什么。以后想调整，直接告诉 π。修改通过检查后自动生效，也可以撤销。',
    kind: ExtensionKind.plugin,
    action: _BuiltinAction.chat,
    tools: [_writeDraft, ('save_private_skill', '保存个人技能')],
  ),
  _BuiltinCapability(
    'notes',
    '笔记编辑器',
    '写图文笔记、整理批注，随时查看过去的版本。',
    '笔记管理',
    examples: [
      '把黑板上的解题照片插到例题下面，再补上自己的计算步骤。',
      '搜索「复利」，把相关笔记移到「经济学」笔记本。',
      '修改读书报告后，打开历史版本，找回初稿里的一段书评。',
    ],
    introduction:
        '点「打开笔记」，新建一页，或打开已有笔记继续编辑。和 π 一起整理的笔记，也可以在这里亲手修改。\n\n'
        '1. 把文字和图片排在一起\n写下课堂要点，在对应段落插入照片或示意图。可以调整图片大小和位置，让图解紧跟说明。\n\n'
        '2. 整理笔记和批注\n把同一门课的笔记放进一个笔记本，给书中的批注补上自己的理解。查找时，输入标题或正文里的关键词即可。\n\n'
        '3. 回看以前的内容\n修改了几轮之后，可以打开历史版本，查看原来是怎么写的。',
    kind: ExtensionKind.plugin,
    action: _BuiltinAction.notes,
  ),
  _BuiltinCapability(
    'online-book-search',
    '网上找书',
    '按书名、作者或 ISBN 找电子书，挑选合适的版本导入知识库。',
    '图书检索',
    examples: [
      '帮我找《Hello 算法》的中文版，我想读 Python 版的 PDF。',
      '找一找《Pro Git》中文第二版，有 EPUB 格式吗？',
      '我想学天文观测，帮我找一本适合初学者的中文电子书。',
    ],
    introduction:
        '想找一本书，可以从知识库打开「网上找书」，也可以直接告诉 π 你想读什么。\n\n'
        '1. 说出你知道的线索\n记得书名就直接搜。只记得作者或主题，也可以从这些线索开始找。手边有纸质书时，输入书背的 ISBN 能更准确地查找对应版本。\n\n'
        '2. 挑选想读的版本\n同一本书可能有不同译本或版次。你可以指定译者、语言或文件格式，再对照结果里的版本信息和来源做选择。\n\n'
        '3. 把电子书加入知识库\n找到可获取的 PDF 或 EPUB 后，点「下载并导入」。如果只找到书目信息，你仍可以查看来源，继续找其他版本。',
    kind: ExtensionKind.plugin,
    action: _BuiltinAction.find,
    version: '1.0.3',
    skills: ['online-book-search-workflow'],
    tools: [_findBook, _inspectBook],
  ),
  _BuiltinCapability(
    'isbn-scanner',
    'ISBN 扫描器',
    '扫一扫书背的条码，把纸质书的信息录入知识库。',
    '资料导入',
    examples: [
      '给家里的纸质书建目录时，扫描书背，核对书名后添加。',
      '书背条码被贴纸遮住时，翻到版权页，手动输入 ISBN。',
      '同一本书有好几个版本时，分别扫码，对照版权页核对出版社和版次。',
    ],
    introduction:
        '整理书架时，拿起一本书就能查到它的书目信息，省去逐项输入书名和作者的麻烦。\n\n'
        '1. 扫描书背条码\n将相机对准书背的 ISBN 条码。条码磨损或反光时，也可以手动输入 10 位或 13 位书号。\n\n'
        '2. 核对后再添加\n对照手中的书检查书名、作者和出版社等信息，确认后再加入知识库。扫码添加的是书目信息，电子版正文可另行导入。',
    kind: ExtensionKind.plugin,
    action: _BuiltinAction.scan,
  ),
  _BuiltinCapability(
    'drawing-board',
    '绘图',
    '随手画草图、标注图片，把想法画给 π 看。',
    '绘图和标注',
    examples: [
      '在平面图上画出书桌和窗户的位置，再问 π 怎样摆放书架。',
      '打开应用截图，圈出两个按钮，说明想把它们移到哪里。',
      '在空白画板上画出从地铁口到书店的路线，标上路口名称后保存。',
    ],
    introduction:
        '遇到很难用文字描述的位置或形状，可以先画下来，再把图带进对话。\n\n'
        '1. 从空白画板开始\n画出房间布局、路线或页面草图，用简单的线条说明各部分的位置。\n\n'
        '2. 直接在图片上标重点\n打开一张照片或截图，圈出需要讨论的区域。比如在一道几何题里，标出自己没看懂的辅助线。\n\n'
        '3. 保存或带入聊天\n画好后可以保存，也可以带着这张图继续提问，让 π 知道你指的是哪里。',
    kind: ExtensionKind.plugin,
    action: _BuiltinAction.draw,
  ),
  _BuiltinCapability(
    'markitdown',
    'MarkItDown',
    '把 PDF、Word、PowerPoint 和 Excel 文件转成 Markdown 文本。',
    '文档处理',
    examples: [
      '选择一份 PDF 课程讲义，转换后保存为 .md 文件，方便补充笔记。',
      '把一份 PowerPoint 课件转成文字，按页检查标题和要点。',
      '把 Excel 里的读书清单转成 Markdown，预览时核对书名和作者是否一一对应。',
    ],
    introduction:
        '需要摘录讲义或整理文档时，可以把其中能提取的文字转成方便编辑的 Markdown 文件。\n\n'
        '1. 选择文档\n从设备选择 PDF、DOCX、PPTX 或 XLSX 文件，上传后进行转换。适合处理有文字内容的讲义、报告和演示文稿。\n\n'
        '2. 预览并保存\n先检查标题、段落和表格的转换效果。长文档只预览开头，保存后可以查看完整结果。',
    kind: ExtensionKind.plugin,
    action: _BuiltinAction.convert,
    website: 'https://github.com/microsoft/markitdown',
    upstream: 'MarkItDown',
    developer: 'Microsoft',
    version: 'MarkItDown 0.1.9',
  ),
];

final _builtinSkills = <_BuiltinCapability>[
  _BuiltinCapability(
    browserOperationId,
    browserOperationName,
    browserOperationIntro,
    '网页浏览',
    examples: ['打开这个网站，展开课程目录。', '帮我找一下 Flutter 官网，截下首页。'],
    introduction:
        '直接告诉 π 要看哪个网页。π 可以在独立浏览器里点击、翻页、查看动态内容，也能截取首屏、整页或指定区域并附上来源。仅浏览公开内容，不代为登录或提交表单。',
    website: 'https://github.com/microsoft/playwright-mcp',
    upstream: 'Playwright MCP',
    tools: [('browser_action', '浏览、操作公开页面并截图')],
  ),
  _BuiltinCapability(
    findSkillsId,
    findSkillsName,
    findSkillsIntro,
    '扩展发现',
    examples: [
      '帮我找能整理 Zotero 文献的工具，列出各自需要的权限。',
      '我想把课程讲义转成 Markdown，看看现有工具里哪个合适。',
      '我想让 π 查项目的提交记录，帮我找合适的连接器，告诉我怎么授权。',
    ],
    introduction:
        '不知道要搜什么工具名时，直接描述想做的事就可以。\n\n'
        '1. 从任务出发查找\nπ 会先看已有工具和市场里的选项。如果还没找到合适的，你也可以允许 π 联网查找公开项目。\n\n'
        '2. 看懂各自的区别\nπ 会说明工具来自哪里、能做什么，以及是否需要登录或额外授权。只想比较时，可以先看结果，再决定装哪个。',
    website: 'https://www.skills.sh/vercel-labs/skills/find-skills',
    upstream: findSkillsName,
    developer: 'Vercel Labs（上游），第七世界（适配）',
    sourceAsset: 'assets/builtin_plugins/market_documents/find-skills.md',
    tools: [
      ('search_capability_market', '查找 π 市场的扩展'),
      ('web_search', '在允许联网时查找公开仓库'),
      ('inspect_github_capability', '核对公开仓库包的来源、版本和兼容性'),
    ],
  ),
  _BuiltinCapability(
    skillInstallerId,
    skillInstallerName,
    skillInstallerIntro,
    '扩展管理',
    examples: [
      '列出我装过的插件，把已停用的单独列出来。',
      '检查我的技能有没有新版本，先告诉我有哪些变化，暂时不要更新。',
      '帮我找出已停用的翻译技能，等我选好再启用。',
    ],
    introduction:
        '想知道自己装过哪些工具，或者想暂时停用其中一个，直接告诉 π。\n\n'
        '1. 查看安装状态\n查看已安装的插件和技能，了解哪些正在使用、哪些已经停用。也可以只检查更新，保留当前版本。\n\n'
        '2. 管理指定的工具\n说出工具名称和要做的操作，就可以安装、启用、停用、更新或卸载。出现重名时，先选定具体的工具。',
    sourceAsset: 'assets/builtin_plugins/market_documents/skill-installer.md',
    tools: [('manage_personal_capability', '查询和管理本人的扩展安装')],
  ),
  _BuiltinCapability(
    memorySkill,
    memoryName,
    memoryDescription,
    '个人偏好',
    version: memoryVersion,
    examples: const ['以后我学经济学时，术语第一次出现请附上英文。', '我有哪些交流偏好？', '请忘掉我之前设置的称呼。'],
    introduction:
        '在「用户 → 记忆系统」直接编辑整份记忆，也可以在聊天里请 π 更新。\n\n1. 按需查阅\n开启远程使用后，本机先判断是否有相关内容，确实需要时才按范围查阅。\n\n2. 自由编辑\n全篇最多 2,000 字。选中文字可调整适用范围和有效期。\n\n3. 保留控制权\n自动更新与远程使用分别控制。关闭技能不会清空本机文档。遗忘记忆不会删除聊天记录。',
    tools: [for (final e in memoryTools.entries) (e.key, e.value.summary)],
  ),
  _BuiltinCapability(
    compressionSkill,
    compressionName,
    compressionDescription,
    '对话管理',
    version: compressionVersion,
    introduction: compressionGuide,
  ),
];

const _builtinPluginSkills = <_BuiltinCapability>[
  _BuiltinCapability(
    'online-book-search-workflow',
    '找书流程',
    '按你的要求核对电子书的版本、来源和可用格式。',
    '图书检索',
    examples: [
      '查找《动手学深度学习》中文第二版，只看 PyTorch 版的 PDF。',
      '帮我核对《Pro Git》中文第二版的来源，看看有哪些电子书格式。',
      '帮我找《小王子》的法语原版，分清哪些是完整电子书，哪些只是试读。',
    ],
    introduction:
        '当你要找指定译本、版次或文件格式时，π 会用这项技能核对搜索结果。\n\n'
        '1. 逐项核对版本\n把你指定的作者、译者、语言和版次与来源页对照，避免把同名书或不同译本混在一起。\n\n'
        '2. 确认能拿到什么\n区分书目介绍、试读章节和完整电子书。只有其他版本可选时，先说明差别，由你决定是否接受。',
    action: _BuiltinAction.find,
    version: '1.0.3',
    sourceAsset:
        'assets/builtin_plugins/market_documents/online-book-search-workflow.md',
    tools: [_findBook, _inspectBook],
  ),
  _BuiltinCapability(
    notesDetailId,
    notesDetailName,
    '在聊天中查找、续写和合并笔记。',
    '笔记管理',
    examples: [
      '找出提到「间隔复习」的笔记，先把标题列给我。',
      '帮我记下周末采购清单，牛奶、燕麦和鸡蛋各买一份。',
      '找到我的「旅行清单」，在证件一栏补上护照和驾照。如果有重名笔记，先让我选。',
    ],
    introduction:
        '告诉 π 要记录什么、放到哪里。已有相同主题的笔记时，可以直接接着写。\n\n'
        '1. 找到要改的那一条\n用标题或正文关键词查找笔记。遇到相似的记录，可以先看标题再决定改哪条。\n\n'
        '2. 把新内容放对地方\n把一段话追加到已有笔记，或将几条相关记录合并。新建、首次续写或合并时，可先核对目标。',
    tools: [('manage_notes', '查找、整理和保存笔记')],
  ),
  _BuiltinCapability(
    noteVisualizationSkillId,
    noteVisualizationDisplayName,
    '把文字、步骤或数据整理成容易看懂的图。',
    '图解',
    examples: [
      '画一张水循环示意图，用箭头标出蒸发、凝结和降水。',
      '把一到三月读完的 2 本、5 本、3 本书画成柱状图。',
      '画一张流程图，展示图书从借出到归还的过程，标出到期前续借的分支。',
    ],
    introduction:
        '当一段文字里有很多关系、顺序或数字，可以让 π 画出来，先在聊天里查看，再决定是否放入笔记。\n\n'
        '1. 用图讲清关系\n梳理一个概念的组成，或把事情的先后顺序画成流程图。比如用一张图解释水从海洋到云层再落回地面的过程。\n\n'
        '2. 看过再调整\n可以让 π 改标签、补充说明或简化画面，确认后再把图放到笔记的指定段落。',
  ),
];

final _builtinById = {
  for (final item in [
    ..._builtinPlugins,
    ..._builtinSkills,
    ..._builtinPluginSkills,
  ])
    item.id: item,
};

Future<ExtensionChatRequest?> _pushBuiltinDetail(
  BuildContext context,
  _BuiltinCapability item,
  CapabilityCloudSync cloud, {
  Future<void> Function(_MarketEntry)? onCopyLink,
}) => Navigator.of(context).push(
  MaterialPageRoute<ExtensionChatRequest>(
    builder: (_) => ValueListenableBuilder(
      valueListenable: cloud.officialTools,
      builder: (_, _, _) =>
          _BuiltinDetailPage(item: item, cloud: cloud, onCopyLink: onCopyLink),
    ),
  ),
);

Future<void> _startBuiltinChat(
  BuildContext context,
  _BuiltinCapability item,
  CapabilityCloudSync cloud, [
  String prompt = '',
]) async {
  if (item.id == compressionSkill || !cloud.toolAvailable(item.id)) return;
  final skill = item.action != _BuiltinAction.chat
      ? null
      : _builtinById[item.switchId];
  if (skill != null && await cloud.hasEmailSession) {
    try {
      await cloud.requireBuiltinSkillEnabled(skill.id, skill.name);
    } on StateError catch (error) {
      if (context.mounted) AppToast.show(context, error.message.toString());
      return;
    }
  }
  if (!context.mounted || ModalRoute.isCurrentOf(context) != true) return;
  Navigator.pop(
    context,
    ExtensionChatRequest(
      skill == null
          ? const {}
          : {'type': 'builtin_skill', 'id': skill.id, 'name': skill.name},
      prompt: prompt,
      startNewChat: skill?.id == createSkillId,
    ),
  );
}

class _BuiltinDetailPage extends StatelessWidget {
  const _BuiltinDetailPage({
    required this.item,
    required this.cloud,
    required this.onCopyLink,
  });

  final _BuiltinCapability item;
  final CapabilityCloudSync cloud;
  final Future<void> Function(_MarketEntry)? onCopyLink;

  void _native(BuildContext context, ExtensionNativeAction action) {
    if (!cloud.toolAvailable(item.id) ||
        ModalRoute.isCurrentOf(context) != true) {
      return;
    }
    Navigator.pop(
      context,
      ExtensionChatRequest(const {}, nativeAction: action),
    );
  }

  Future<void> _use(BuildContext context, [String prompt = '']) async {
    if (!cloud.toolAvailable(item.id) ||
        ModalRoute.isCurrentOf(context) != true) {
      return;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    switch (item.action) {
      case _BuiltinAction.chat:
        await _startBuiltinChat(context, item, cloud, prompt);
      case _BuiltinAction.notes:
        _native(context, ExtensionNativeAction.notes);
      case _BuiltinAction.read:
        try {
          final companion = ReadingCompanionPreferences.instance;
          await companion.load();
          if (!companion.enabled.value) await companion.setEnabled(true);
        } catch (_) {
          if (context.mounted) AppToast.show(context, '暂时无法启用超级阅读插件，请重试。');
          return;
        }
        if (!context.mounted || ModalRoute.isCurrentOf(context) != true) return;
        if (prompt.isEmpty) {
          _native(context, ExtensionNativeAction.library);
        } else {
          Navigator.pop(
            context,
            ExtensionChatRequest(
              const {},
              nativeAction: ExtensionNativeAction.readingExample,
              prompt: prompt,
            ),
          );
        }
      case _BuiltinAction.find:
        try {
          final bookSearch = OnlineBookSearch.instance;
          if (await cloud.hasEmailSession && !await bookSearch.loadEnabled()) {
            if (!cloud.toolAvailable(item.id)) return;
            await bookSearch.setEnabled(true);
          }
        } catch (_) {
          if (OnlineBookSearch.instance.enabled.value == false) {
            if (context.mounted) AppToast.show(context, '暂时无法启用网上找书，请重试。');
            return;
          }
        }
        if (!context.mounted) return;
        if (prompt.isNotEmpty) {
          await _startBuiltinChat(context, item, cloud, prompt);
        } else {
          _native(context, ExtensionNativeAction.library);
        }
      case _BuiltinAction.scan:
        _native(context, ExtensionNativeAction.library);
      case _BuiltinAction.draw:
        _native(context, ExtensionNativeAction.drawing);
      case _BuiltinAction.convert:
        await Navigator.of(context).push<void>(
          MaterialPageRoute(
            builder: (_) => _MarkdownConversionPage(cloud: cloud),
          ),
        );
    }
  }

  Future<void> _follow(
    BuildContext context,
    Future<ExtensionChatRequest?> route,
  ) async {
    final request = await route;
    if (request != null && context.mounted) Navigator.pop(context, request);
  }

  @override
  Widget build(BuildContext context) {
    final entry = item.entry;
    if (!cloud.toolAvailable(item.id)) {
      return _UnifiedDetailPage(
        entry: entry,
        disabled: true,
        version: item.version ?? '随应用',
      );
    }
    final share = onCopyLink;
    final unavailable = item.unavailableLabel(cloud.builtinSkillSettings.value);
    final definitions = switch (item.id) {
      memorySkill => memoryTools,
      _ => null,
    };
    return _UnifiedDetailPage(
      entry: entry,
      editableCloud: cloud,
      actionLabel: item.id == compressionSkill
          ? null
          : unavailable ?? item.button,
      onAction: unavailable == null && item.id != compressionSkill
          ? () => _use(context)
          : null,
      onExample: unavailable != null || entry.examples.isEmpty
          ? null
          : (example) => _use(context, example),
      projectLabel: item.upstream,
      version: item.version ?? '随应用',
      source: switch (item.id) {
        memorySkill => memorySource,
        compressionSkill => compressionSource,
        _ => null,
      },
      sourceAsset: item.sourceAsset,
      menuActions: [
        if (share != null) _DetailMenuAction.copyLink(() => share(entry)),
      ],
      onDeveloper: item.developer == marketOfficialDeveloper
          ? () => _follow(
              context,
              Navigator.of(context).push(
                MaterialPageRoute<ExtensionChatRequest>(
                  builder: (_) =>
                      _BuiltinAuthorPage(cloud: cloud, onCopyLink: share),
                ),
              ),
            )
          : null,
      skills: [
        for (final id in item.skills)
          if (_builtinById[id] case final skill?
              when cloud.toolAvailable(id) ||
                  officialToolDefaults.containsKey(id))
            _DetailRow(
              name: skill.name,
              disabled: !cloud.toolAvailable(id),
              icon: 'skill',
              description: skill.description,
              presentation: skill.entry.presentation,
              onTap: () => _follow(
                context,
                _pushBuiltinDetail(context, skill, cloud, onCopyLink: share),
              ),
            ),
      ],
      tools: [
        for (final (tool, description) in item.tools)
          _DetailRow.tool(
            context,
            {'name': tool, 'description': description},
            provider: item.name,
            read: definitions == null
                ? null
                : () async => {
                    'name': tool,
                    'description': definitions[tool]!.description,
                    'inputSchema': definitions[tool]!.schema,
                  },
          ),
      ],
    );
  }
}

class _BuiltinTitle extends StatelessWidget {
  const _BuiltinTitle(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      marketIconButton('back', '返回', () => Navigator.pop(context)),
      Expanded(
        child: Text(
          text,
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
        ),
      ),
      const SizedBox(width: 48),
    ],
  );
}

class _BuiltinAuthorPage extends StatelessWidget {
  const _BuiltinAuthorPage({required this.cloud, required this.onCopyLink});
  final CapabilityCloudSync cloud;
  final Future<void> Function(_MarketEntry)? onCopyLink;

  @override
  Widget build(BuildContext context) => Theme(
    data: marketTheme(context),
    child: MarketFrame(
      children: [
        const _BuiltinTitle('作者'),
        marketHeading(marketOfficialDeveloper, subtitle: 'π 官方内置插件与技能'),
        for (final item in [
          ..._builtinPlugins,
          ..._builtinSkills,
          ..._builtinPluginSkills,
        ])
          if (item.developer == marketOfficialDeveloper &&
              (cloud.toolAvailable(item.id) ||
                  officialToolDefaults.containsKey(item.id)))
            ListTile(
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 10,
                vertical: 4,
              ),
              leading: SkillPresentationIcon(item.entry.presentation, size: 40),
              title: marketToolName(
                item.name,
                const TextStyle(fontSize: 16),
                disabled: !cloud.toolAvailable(item.id),
              ),
              subtitle: Text(
                item.description,
                style: const TextStyle(color: marketMuted),
              ),
              onTap: () async {
                final result = await _pushBuiltinDetail(
                  context,
                  item,
                  cloud,
                  onCopyLink: onCopyLink,
                );
                if (result != null && context.mounted) {
                  Navigator.pop(context, result);
                }
              },
            ),
      ],
    ),
  );
}
