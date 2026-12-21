part of 'extension_market_page.dart';

enum _BuiltinAction { chat, read, find, scan, draw, convert, notes }

const _manageNotes = ('manage_notes', '查找、续写、合并和整理学习笔记');
const _noteCover = ('set_notebook_cover', '把你在聊天中选定的图片设为笔记本封面');
const _writeVisualization = ('write_task_text_file', '把图解保存成可打开的文件');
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
    this.modules = const [],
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
  final List<(String, String)> tools, modules;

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
    examples: superNotePrompts,
    introduction:
        '把课件、错题或一段讲解发给 π，用「对话笔记」整理重点，用「创建可视化」画图。点「超级笔记」标签可横滑选模板，往上拉可以看清示范。也可以直接说要求，让 π 自由排版。\n\n'
        '1. 看懂结构和过程\n想分清花药和柱头，可以让 π 为百合花画结构图，圈出花药，再把传粉过程分步写清。\n\n'
        '2. 找出具体错因\n把题目和自己的做法一起发来，让 π 保留误答、指出出错的一步，写出订正和验算。\n\n'
        '3. 继续补充\n长按聊天里想保留的句子，点「记笔记」。选好目标后就能接着记，点笔记名可以切换。打开笔记还可改字、调颜色、画批注。',
    kind: ExtensionKind.plugin,
    action: _BuiltinAction.chat,
    skills: [notesDetailId, noteVisualizationSkillId],
    tools: [_noteCover],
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
        '从知识库打开课本或讲义。PDF 上的字太小时，可以试试重排正文，再放大字号。看公式和插图时可切回原页。\n\n'
        '1. 调整版面\n阅读 EPUB 或重排后的 PDF 时，可以调整字号、行距和页边距。扫描页的文字如果无法提取，重排效果会受影响。\n\n'
        '2. 随手记录阅读心得\n遇到喜欢的段落，可以划线、添加批注，也可以通过图片和录音记录自己的想法。还支持将批注加入笔记库，方便日后整理和回顾。\n\n'
        '3. 对照外文课本\n确认开启联网翻译后，翻页时会继续翻译新的内容。遇到需要仔细推敲的句子，可以随时切换回原文，进行对照阅读。\n\n'
        '4. AI 智能伴读\n阅读过程中遇到难以理解的内容，选中原文即可让 π 结合上下文进行讲解。你还可以围绕书中的观点展开讨论、查找相关章节，或回到原文核对出处。',
    kind: ExtensionKind.plugin,
    action: _BuiltinAction.read,
    modules: [
      ('电子书解析引擎', '读取 EPUB 的目录、章节和正文，按老师指定的章节预习。'),
      ('PDF 阅读与重排', '保留讲义原页，也可以把能提取的正文重新排成适合小屏阅读的版面。'),
      ('排版与分页引擎', '阅读 EPUB 或重排后的 PDF 时，可调字号、行距和翻页方式。'),
      ('划线与批注', '在原文旁记下疑问，复习时回到对应段落。'),
      ('阅读进度', '按书籍记录阅读位置，下次打开接着读。'),
      ('连续翻译', '确认后联网翻译当前阅读内容，翻页时继续翻译，可随时切回原文。'),
      ('AI 伴读', '选中没看懂的段落，联网请 π 结合上下文讲解。'),
    ],
  ),
  _BuiltinCapability(
    createSkillId,
    createSkillDisplayName,
    createSkillSummary,
    '工具创作',
    examples: [
      '做一个书摘复习工具。每条书摘生成一道问题，答案单独放在最后。',
      '做个小组作业分工表，我填上组员和任务，就能看出谁还没分到任务。',
      '帮我做个算总评成绩的小工具，平时成绩占 40%，期末成绩占 60%。',
    ],
    introduction:
        '比如你每次做读书卡都要整理原文、写下感想、设计问题。把这套做法告诉 π，下次就能直接用。\n\n'
        '1. 先用已有的工具\nπ 会先找能完成任务的技能和插件。如果你只是想换一种输出格式，可以直接调整已有工具。\n\n'
        '2. 做出缺少的功能\n你可以让 π 把操作步骤整理成技能，或把几项功能做成插件。需要连接自己的服务时，π 还可以根据接口说明创建并运行仅供 π 使用的 MCP 服务。\n\n'
        '3. 试用、保存和修改\n通过检查后，先看工具用示例资料做出了什么。以后想调整，直接告诉 π。修改通过检查后自动生效，也可以撤销。',
    kind: ExtensionKind.plugin,
    action: _BuiltinAction.chat,
    tools: [
      ('save_private_skill', '保存或更新自己做的技能'),
      ('personal_tool', '查找、制作和试用自己的小工具'),
    ],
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
    modules: [
      ('图文编辑', '把课堂板书、解题过程和图解放在同一页，随时补写。'),
      ('笔记本与检索', '按学科整理笔记，输入关键词找回例题。'),
      ('批注管理', '查看阅读时留下的批注，补上自己的理解。'),
      ('历史版本', '对照修改前的读书报告，找回删去的段落。'),
      ('PDF 导出', '把整理好的笔记导出为文件，方便打印复习。'),
    ],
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
    modules: [
      ('版本筛选', '对照作者、译者和版次，确认与课程书目一致。'),
      ('知识库导入', '核对来源和格式，选择可以获取的电子书再导入。'),
    ],
  ),
  _BuiltinCapability(
    'isbn-scanner',
    'ISBN 扫描器',
    '扫一扫书背的条码，把纸质书的信息录入知识库。',
    '资料导入',
    examples: [
      '整理新学期的课本时，扫描书背，核对书名后加入知识库。',
      '书背条码被贴纸遮住时，翻到版权页，手动输入 ISBN。',
      '同一本书有好几个版本时，分别扫码，对照版权页核对出版社和版次。',
    ],
    introduction:
        '整理书架时，拿起一本书就能查到它的书目信息，省去逐项输入书名和作者的麻烦。\n\n'
        '1. 扫描书背条码\n将相机对准书背的 ISBN 条码。条码磨损或反光时，也可以手动输入 10 位或 13 位书号。\n\n'
        '2. 核对后再添加\n对照手中的书检查书名、作者和出版社等信息，确认后再加入知识库。扫码添加的是书目信息，电子版正文可另行导入。',
    kind: ExtensionKind.plugin,
    action: _BuiltinAction.scan,
    modules: [
      ('条码识别', '允许使用相机后，扫描课本背面的 ISBN 条码。'),
      ('手动录入与校验', '条码模糊时输入 10 位或 13 位 ISBN，检查书号是否有效。'),
      ('书目信息查询', '联网查询书名、作者和出版社，核对后保存书目，不含电子书正文。'),
    ],
  ),
  _BuiltinCapability(
    'drawing-board',
    '绘图',
    '随手画草图、标注图片，把想法画给 π 看。',
    '绘图和标注',
    examples: [
      '在几何题的照片上圈出看不懂的辅助线，问 π 为什么这样画。',
      '用箭头标出电路图里的电流方向，再请 π 帮我检查。',
      '画出水循环的过程，标上蒸发、凝结和降水，保存好用来复习。',
    ],
    introduction:
        '遇到很难用文字描述的位置或形状，可以先画下来，再把图带进对话。\n\n'
        '1. 从空白画板开始\n画出斜面上的小车，用箭头标出重力和支持力的方向。\n\n'
        '2. 直接在图片上标重点\n打开一张照片或截图，圈出需要讨论的区域。比如在一道几何题里，标出自己没看懂的辅助线。\n\n'
        '3. 保存或带入聊天\n画好后可以保存，也可以带着这张图继续提问，让 π 知道你指的是哪里。',
    kind: ExtensionKind.plugin,
    action: _BuiltinAction.draw,
    modules: [
      ('手写画板', '画出受力方向、几何辅助线或实验装置。'),
      ('图片标注', '在题目照片上圈出容易看错的条件。'),
      ('保存与提问', '保存画稿，或把标注后的图片带进聊天提问。'),
    ],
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
        '想把课件整理成复习提纲时，联网上传讲义，把能提取的文字转成可编辑的 Markdown 文件。仅上传你有权分享的材料。\n\n'
        '1. 选择文档\n从设备选择 PDF、DOCX、PPTX 或 XLSX 文件，上传后进行转换。适合处理有文字内容的讲义、报告和演示文稿。\n\n'
        '2. 预览并保存\n先检查标题、段落和表格的转换效果。长文档只预览开头，保存后可以查看完整结果。',
    kind: ExtensionKind.plugin,
    action: _BuiltinAction.convert,
    modules: [
      ('文件选择', '从设备选择 PDF、DOCX、PPTX 或 XLSX 格式的课程材料。'),
      ('文档转换引擎', '将文件上传到服务器，把能提取的文字和表格转换成 Markdown。'),
      ('预览与导出', '先核对讲义开头的转换效果，再保存完整的 .md 文件。'),
    ],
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
    examples: [
      '展开这门公开课的目录，截下第三章。',
      '查查北大校历，期末考试周是哪几天？',
      '截下《Hello 算法》里的二分查找示意图。',
    ],
    introduction:
        '直接告诉 π 要看哪个网页。π 可以在独立浏览器里点击、翻页、查看动态内容，也能截取首屏、整页或指定区域并附上来源。仅浏览公开内容，不代为登录或提交表单。',
    website: 'https://github.com/microsoft/playwright-mcp',
    upstream: 'Playwright MCP',
    // Display the Playwright tools available through the single on-demand action.
    tools: [
      ('browser_navigate', '打开指定的公开网页'),
      ('browser_snapshot', '读取页面文字，找到链接和按钮'),
      ('browser_click', '点击链接或展开课程目录'),
      ('browser_hover', '把鼠标移到菜单上，查看隐藏选项'),
      ('browser_select_option', '在下拉菜单里选择学期或科目'),
      ('browser_type', '在搜索框里输入公开关键词'),
      ('browser_press_key', '上下翻页，跳到页首或页尾，或退出菜单'),
      ('browser_wait_for', '等待网页加载新内容'),
      ('browser_navigate_back', '返回上一页'),
      ('browser_tabs', '查看或切换已打开的标签页'),
      ('browser_take_screenshot', '截取当前画面、整张网页或指定区域'),
    ],
  ),
  _BuiltinCapability(
    findSkillsId,
    findSkillsName,
    findSkillsIntro,
    '扩展发现',
    examples: [
      '写课程论文要整理参考文献，帮我找个能按作者和年份分类的工具。',
      '我想把老师发的课件转成能编辑的文字，有什么工具可以用？',
      '我想把英语错题做成复习卡，帮我找找有没有现成的工具。',
    ],
    introduction:
        '不知道要搜什么工具名时，直接描述想做的事就可以。\n\n'
        '1. 从任务出发查找\nπ 会先看已有工具和市场里的选项。如果还没找到合适的，你也可以允许 π 联网查找公开项目。\n\n'
        '2. 看懂各自的区别\nπ 会说明工具来自哪里、能做什么，以及是否需要登录或额外授权。查找不会自动安装。看过结果后，再决定是否安装。',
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
      '复习英语时能用上哪些已安装的插件？把停用的单独列出来。',
      '检查我的技能有没有新版本，先告诉我有哪些变化，暂时不要更新。',
      '帮我找出已停用的翻译技能，等我选好再启用。',
    ],
    introduction:
        '想知道自己装过哪些工具，或者想暂时停用其中一个，直接告诉 π。\n\n'
        '1. 查看安装状态\n查看已安装的插件和技能，了解哪些正在使用、哪些已经停用。也可以只检查更新，保留当前版本。\n\n'
        '2. 管理指定的工具\n说出工具名称和要做的操作，就可以安装、启用、停用、更新或卸载。重名时先选定具体条目。需要连接课程资料库时，按提示完成授权。',
    sourceAsset: 'assets/builtin_plugins/market_documents/skill-installer.md',
    tools: [
      ('manage_personal_capability', '查看、安装、更新或停用自己的插件和技能'),
      ('connect_capability_mcp', '连接外部服务，按提示完成授权'),
    ],
  ),
  _BuiltinCapability(
    memorySkill,
    memoryName,
    memoryDescription,
    '个人偏好',
    version: memoryVersion,
    examples: const ['以后我学经济学时，术语第一次出现请附上英文。', '我有哪些交流偏好？', '请忘掉我之前设置的称呼。'],
    introduction:
        '想让 π 讲英语阅读题时先给提示、再讲答案，可以把这个偏好记下来。整篇课堂讲义请存进笔记。你也可以在「用户 → 记忆系统」查看和编辑偏好。\n\n1. 按需查阅\n开启远程使用后，本机先判断是否有相关内容，确实需要时才按范围查阅。\n\n2. 自由编辑\n全篇最多 2,000 字。选中文字可调整适用范围和有效期。\n\n3. 保留控制权\n自动更新与远程使用分别控制。关闭技能不会清空本机文档。遗忘记忆不会删除聊天记录。',
    tools: [for (final e in memoryTools.entries) (e.key, e.value.summary)],
  ),
  _BuiltinCapability(
    compressionSkill,
    compressionName,
    compressionDescription,
    '对话管理',
    version: compressionVersion,
    introduction: compressionGuide,
    examples: [
      '和 π 复习了多个章节后，先在快捷操作里查看上下文占用。',
      '长对话里还有题没讲完时，等 π 回复结束，再点「上下文压缩」。',
    ],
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
      '帮我记下周末作业，背诵《出师表》、订正数学试卷、预习英语第三课。',
      '找到我的「数学错题」，把这道题加到「一元二次方程」下面。',
    ],
    introduction:
        '告诉 π 要记录什么、放到哪个笔记本。比如上完生物课，把课堂提问补进上周的光合作用笔记，复习时就能一起查到。\n\n'
        '1. 找到要改的那一条\n用标题或正文关键词查找笔记。遇到相似的记录，可以先看标题再决定改哪条。\n\n'
        '2. 把新内容放对地方\n把一段话追加到已有笔记，或将几条相关记录合并。新建、首次续写或合并时，可先核对目标。',
    tools: [_manageNotes],
  ),
  _BuiltinCapability(
    noteVisualizationSkillId,
    noteVisualizationDisplayName,
    '把文字、步骤或数据整理成容易看懂的图。',
    '图解',
    tools: [_writeVisualization],
    examples: [
      '画一张水循环示意图，用箭头标出蒸发、凝结和降水。',
      '把一到三月读完的 2 本、5 本、3 本书画成柱状图。',
      '画一张流程图，展示图书从借出到归还的过程，标出到期前续借的分支。',
    ],
    introduction:
        '把课本里的概念、实验步骤或一组数据发给 π。生成的图解会写入任务文件，可以在聊天里打开预览，核对后再放进笔记。\n\n'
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
    final disabled = !cloud.toolAvailable(item.id);
    final share = disabled ? null : onCopyLink;
    final unavailable = item.unavailableLabel(cloud.builtinSkillSettings.value);
    final definitions = switch (item.id) {
      memorySkill => memoryTools,
      _ => null,
    };
    return _UnifiedDetailPage(
      entry: entry,
      disabled: disabled,
      editableCloud: disabled ? null : cloud,
      actionLabel: disabled || item.id == compressionSkill
          ? null
          : unavailable ?? item.button,
      onAction: !disabled && unavailable == null && item.id != compressionSkill
          ? () => _use(context)
          : null,
      onExample:
          disabled ||
              item.id == compressionSkill ||
              unavailable != null ||
              entry.examples.isEmpty
          ? null
          : (example) => _use(context, example),
      projectLabel: item.upstream,
      version: item.version ?? '随应用',
      source: switch (item.id) {
        notesDetailId => noteSkillFiles()['SKILL.md'],
        memorySkill => memorySource,
        compressionSkill => compressionSource,
        _ => null,
      },
      sourceAsset: item.sourceAsset,
      references: item.id == notesDetailId ? _SkillFiles.notes() : null,
      appOperations: AppAction.values
          .where((a) => a.owners.contains(item.id) && item.id != superNotesId)
          .toList(),
      menuActions: [
        if (share != null) _DetailMenuAction.copyLink(() => share(entry)),
      ],
      onDeveloper: !disabled && item.developer == marketOfficialDeveloper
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
          if (_builtinById[id] case final skill?)
            _DetailRow(
              name: skill.name,
              disabled: !disabled && !cloud.toolAvailable(id),
              icon: 'skill',
              description: skill.description,
              presentation: skill.entry.presentation,
              onTap: () => _follow(
                context,
                _pushBuiltinDetail(context, skill, cloud, onCopyLink: share),
              ),
            ),
      ],
      modules: item.modules,
      tools: [
        for (final (tool, description) in item.tools)
          _DetailRow.tool(
            context,
            {'name': tool, 'description': description},
            builtin: true,
            provider: switch (tool) {
              'write_task_text_file' || 'web_search' => 'π 通用工具',
              'manage_notes' => superNotesName,
              _ when item.id == browserOperationId => 'Playwright MCP',
              _ => item.name,
            },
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
