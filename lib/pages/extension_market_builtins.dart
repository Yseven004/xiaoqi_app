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

  List<String> get chatExamples =>
      kind == ExtensionKind.skill || skills.isNotEmpty || tools.isNotEmpty
      ? examples
      : const [];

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
      'reading-companion' => const ['AI 伴读'],
      'drawing-board' => const ['绘图画板', '画板', '标注图片'],
      'create-skill' => const ['Create Skill', '生成技能'],
      'find-skills' => const ['查找能力', '查找技能', '搜索插件', '查找 MCP'],
      'skill-installer' => const ['安装技能', '安装插件', '管理技能', '管理插件'],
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
    'reading-companion',
    '沉浸伴读',
    '阅读时批注或提问。',
    '阅读辅助',
    examples: ['解释这一段的核心观点', '根据当前书页举一个例子', '在书里找前文对这个概念的说明'],
    kind: ExtensionKind.plugin,
    action: _BuiltinAction.read,
    introduction: '从知识库打开书籍后，可以在伴读中查看原文、做注释，或围绕当前书页及选中的文字提问。',
    tools: [_readMaterial],
  ),
  _BuiltinCapability(
    'online-book-search',
    '网上找书',
    '按书名或 ISBN 找书。',
    '图书检索',
    examples: ['帮我找《论语》的公开电子版', '找这本书的中文版 EPUB', '按我给的 ISBN 查找对应版本'],
    kind: ExtensionKind.plugin,
    action: _BuiltinAction.find,
    version: '1.0.3',
    introduction: '在知识库中输入书名、作者或 ISBN 查找电子书。先核对候选结果的来源和版次，再选择获取或导入。',
    skills: ['online-book-search-workflow'],
    tools: [_findBook, _inspectBook],
  ),
  _BuiltinCapability(
    'isbn-scanner',
    'ISBN 扫描器',
    '扫描 ISBN 识别书目。',
    '资料导入',
    kind: ExtensionKind.plugin,
    action: _BuiltinAction.scan,
    introduction: '在知识库扫描书背条码，也可以手动输入 ISBN。找到书目后，先检查书名、作者和版次，再导入。',
  ),
  _BuiltinCapability(
    'drawing-board',
    drawingDisplayName,
    drawingSummary,
    '绘图和标注',
    kind: ExtensionKind.plugin,
    action: _BuiltinAction.draw,
    introduction: '在画板上绘制草图，或打开图片为重点做标注。完成后可保存作品，也可以把结果带入聊天。',
  ),
  _BuiltinCapability(
    'markitdown',
    'MarkItDown',
    '文档转 Markdown。',
    '文档处理',
    kind: ExtensionKind.plugin,
    action: _BuiltinAction.convert,
    introduction: '从设备选择文档后，由 MarkItDown 将文件转换成 Markdown。转换结果可预览和保存。',
    website: 'https://github.com/microsoft/markitdown',
    upstream: 'MarkItDown',
    developer: 'Microsoft',
    version: 'MarkItDown 0.1.9',
  ),
  _BuiltinCapability(
    'notes',
    '笔记编辑器',
    '编辑笔记和批注。',
    '笔记管理',
    kind: ExtensionKind.plugin,
    action: _BuiltinAction.notes,
    introduction: '在学习空间打开笔记编辑器，可以编写图文笔记、添加批注、查看历史版本，也可在正文中创建可视化。',
  ),
];

const _builtinSkills = <_BuiltinCapability>[
  _BuiltinCapability(
    'create-skill',
    createSkillDisplayName,
    createSkillSummary,
    '技能创作',
    examples: ['把刚才整理讲义的方法做成技能', '把这套批改笔记的规则做成私人技能', '先给我一份读书周报技能草稿'],
    website:
        'https://github.com/anthropics/skills/blob/main/skills/skill-creator/SKILL.md',
    upstream: 'Skill Creator',
    developer: 'Anthropic（上游），第七世界（适配）',
    sourceAsset:
        'assets/builtin_plugins/skill_creator/skills/create-skill/SKILL.md',
    introduction: '用一段对话、现有规则或重复执行的做法为起点。技能会整理适用场景、执行步骤和输出要求，帮助你起草或保存可复用的私人技能。',
    tools: [_writeDraft, ('save_private_skill', '把技能保存为私人记录')],
  ),
  _BuiltinCapability(
    'find-skills',
    'Find Skills',
    '查找适合任务的技能、插件和 MCP。',
    '扩展发现',
    examples: [
      '找一个能读取 Zotero 文献库的能力',
      '帮我找能把 PDF 转成 Markdown 的工具',
      '找一个能整理阅读划线的技能',
    ],
    website: 'https://www.skills.sh/vercel-labs/skills/find-skills',
    upstream: 'Find Skills',
    developer: 'Vercel Labs（上游），第七世界（适配）',
    sourceAsset: 'assets/builtin_plugins/market_documents/find-skills.md',
    introduction: '描述想完成的任务，让技能先查找 π 的扩展市场。需要时可继续核对公开仓库，了解候选能力的来源和兼容性。',
    tools: [
      ('search_capability_market', '查找 π 市场的扩展'),
      ('web_search', '在允许联网时查找公开仓库'),
      ('inspect_github_capability', '核对公开仓库包的来源、版本和兼容性'),
    ],
  ),
  _BuiltinCapability(
    'skill-installer',
    'Skill Installer',
    '安装和管理个人技能与插件。',
    '扩展管理',
    examples: ['查看我已安装的技能', '安装刚才检查过的那个技能', '帮我检查这个插件是否有更新'],
    sourceAsset: 'assets/builtin_plugins/market_documents/skill-installer.md',
    introduction: '在聊天中查看自己的扩展，查询安装状态或检查更新，也可明确指定要安装、启用、停用或卸载的插件或技能。',
    tools: [('manage_personal_capability', '查询和管理本人的扩展安装')],
  ),
];

const _builtinPluginSkills = <_BuiltinCapability>[
  _BuiltinCapability(
    'online-book-search-workflow',
    '找书流程',
    '查找电子书，并核对来源、版次和获取入口。',
    '图书检索',
    examples: ['找一个可核对来源的公开版本', '只查我指定译者的中文版', '帮我比对候选电子版的版次'],
    action: _BuiltinAction.find,
    version: '1.0.3',
    sourceAsset:
        'assets/builtin_plugins/market_documents/online-book-search-workflow.md',
    tools: [_findBook, _inspectBook],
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
    builder: (_) =>
        _BuiltinDetailPage(item: item, cloud: cloud, onCopyLink: onCopyLink),
  ),
);

class _BuiltinDetailPage extends StatelessWidget {
  const _BuiltinDetailPage({
    required this.item,
    required this.cloud,
    required this.onCopyLink,
  });

  final _BuiltinCapability item;
  final CapabilityCloudSync cloud;
  final Future<void> Function(_MarketEntry)? onCopyLink;

  Future<void> _chat(BuildContext context, [String prompt = '']) async {
    final skill = item.action == _BuiltinAction.chat ? item : null;
    if (skill != null && await cloud.hasEmailSession) {
      try {
        await cloud.loadBuiltinSkillSettings();
        if (cloud.builtinSkillSettings.value?[skill.id] == false) {
          await cloud.setBuiltinSkillEnabled(skill.id, true);
        }
      } catch (_) {
        if (context.mounted) AppToast.show(context, '暂时无法启用此技能，请重试。');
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
      ),
    );
  }

  void _native(BuildContext context, ExtensionNativeAction action) {
    if (ModalRoute.isCurrentOf(context) != true) return;
    Navigator.pop(
      context,
      ExtensionChatRequest(const {}, nativeAction: action),
    );
  }

  Future<void> _use(BuildContext context) async {
    if (ModalRoute.isCurrentOf(context) != true) return;
    FocusManager.instance.primaryFocus?.unfocus();
    switch (item.action) {
      case _BuiltinAction.chat:
        await _chat(context);
      case _BuiltinAction.notes:
        _native(context, ExtensionNativeAction.notes);
      case _BuiltinAction.read:
        try {
          final companion = ReadingCompanionPreferences.instance;
          await companion.load();
          if (!companion.enabled.value) await companion.setEnabled(true);
        } catch (_) {
          if (context.mounted) AppToast.show(context, '暂时无法启用沉浸伴读，请重试。');
          return;
        }
        if (context.mounted) _native(context, ExtensionNativeAction.library);
      case _BuiltinAction.find:
        try {
          final bookSearch = OnlineBookSearch.instance;
          if (await cloud.hasEmailSession && !await bookSearch.loadEnabled()) {
            await bookSearch.setEnabled(true);
          }
        } catch (_) {
          if (OnlineBookSearch.instance.enabled.value == false) {
            if (context.mounted) AppToast.show(context, '暂时无法启用网上找书，请重试。');
            return;
          }
        }
        if (context.mounted) _native(context, ExtensionNativeAction.library);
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
    final share = onCopyLink;
    return _UnifiedDetailPage(
      entry: entry,
      actionLabel: item.button,
      onAction: () => _use(context),
      onExample: entry.examples.isEmpty
          ? null
          : (example) => _chat(context, example),
      projectLabel: item.upstream,
      version: item.version ?? '随应用',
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
          if (_builtinById[id] case final skill?)
            _DetailRow(
              name: skill.name,
              icon: 'skill',
              description: skill.description,
              presentation: skill.entry.presentation,
              onTap: () => _openSkillSource(context, asset: skill.sourceAsset),
            ),
      ],
      tools: [
        for (final (tool, description) in item.tools)
          _DetailRow.tool(context, {
            'name': tool,
            'description': description,
          }, provider: item.name),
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
          if (item.developer == marketOfficialDeveloper)
            ListTile(
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 10,
                vertical: 4,
              ),
              leading: SkillPresentationIcon(item.entry.presentation, size: 40),
              title: Text(item.name),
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
                if (result != null && context.mounted)
                  Navigator.pop(context, result);
              },
            ),
      ],
    ),
  );
}
