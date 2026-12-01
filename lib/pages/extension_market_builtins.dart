part of 'extension_market_page.dart';

enum _BuiltinAction { chat, read, find, scan, draw, convert }

const _readMaterial = ('read_task_material', '读取本次任务的附件和可用材料');
const _writeDraft = ('write_task_text_file', '写出本次任务的 Markdown 草稿文件');
const _findBook = ('find_book_material', '按书名、作者、ISBN 或版次查找电子书');
const _inspectBook = ('inspect_book_source', '核对电子书来源、版本和文件入口');
const _puzzle = 'assets/icons/capabilities/extension.svg';

class _BuiltinCapability {
  const _BuiltinCapability(
    this.id,
    this.name,
    this.description,
    this.category,
    this.examples, {
    this.kind = ExtensionKind.skill,
    this.asset = _puzzle,
    this.action = _BuiltinAction.chat,
    this.tools = const [],
    this.skills = const [],
    this.setting,
    this.website,
    this.upstream,
    this.version,
    this.caseImages = const [],
  });

  final String id, name, description, category, asset;
  final String? setting, website, upstream, version;
  final ExtensionKind kind;
  final _BuiltinAction action;
  final List<String> examples, skills, caseImages;
  final List<(String, String)> tools;

  _MarketEntry get entry => _MarketEntry(
    id: id,
    name: name,
    description: description,
    kind: kind,
    category: category,
    author: 'π',
    examples: examples,
    keywords: [category, ...examples],
    aliases: switch (id) {
      'create-skill' => const ['创建技能', '生成技能'],
      'find-skills' => const ['查找能力', '查找技能', '搜索插件', '查找 MCP'],
      'skill-installer' => const ['安装技能', '安装插件', '管理技能', '管理插件'],
      'markitdown' => const ['Microsoft', '微软', 'MarkItDown'],
      _ => const [],
    },
    builtIn: true,
  );

  String get button => switch (action) {
    _BuiltinAction.chat => '在聊天中使用',
    _BuiltinAction.read => '进入阅读空间',
    _BuiltinAction.find => '开始找书',
    _BuiltinAction.scan => '打开扫描器',
    _BuiltinAction.draw => '打开画板',
    _BuiltinAction.convert => '选择文件',
  };
}

const _builtinPlugins = <_BuiltinCapability>[
  _BuiltinCapability(
    'reading-companion',
    '沉浸伴读',
    '在阅读空间看原文、做注释，也可以围绕当前书页或选段向 π 提问。',
    '阅读辅助',
    ['解释这一段的核心观点', '根据当前书页举一个例子', '在书里找前文对这个概念的说明'],
    kind: ExtensionKind.plugin,
    asset: BookFlowTheme.companionIconAsset,
    action: _BuiltinAction.read,
    setting: 'reading-companion',
    tools: [_readMaterial],
  ),
  _BuiltinCapability(
    'online-book-search',
    '网上找书',
    '按书名、作者或 ISBN 查找电子书，核对版次和来源后选择导入。',
    '图书检索',
    ['帮我找《论语》的公开电子版', '找这本书的中文版 EPUB', '按我给的 ISBN 查找对应版本'],
    kind: ExtensionKind.plugin,
    asset: 'assets/images/online_book_search.svg',
    action: _BuiltinAction.find,
    setting: 'online-book-search',
    version: '1.0.3',
    skills: ['online-book-search-workflow'],
    tools: [_findBook, _inspectBook],
  ),
  _BuiltinCapability(
    'isbn-scanner',
    'ISBN 扫描器',
    '扫描书背条码或手动输入 ISBN，核对书目信息后加入书库。',
    '书库导入',
    ['扫描一本新书的 ISBN', '按 ISBN 查找这本书', '核对这个 ISBN 对应的书名和版次'],
    kind: ExtensionKind.plugin,
    asset: 'assets/images/book_import_scan.svg',
    action: _BuiltinAction.scan,
  ),
  _BuiltinCapability(
    'drawing-board',
    '绘图画板',
    '在画板上画草图或标注图片，完成后保存或把结果加到聊天。',
    '绘图和标注',
    ['打开画板，我想画一张草图', '我想在参考图片上圈出重点', '我想画一张关系图再发到聊天'],
    kind: ExtensionKind.plugin,
    asset: 'assets/icons/capabilities/home_quick_drawing.svg',
    action: _BuiltinAction.draw,
  ),
  _BuiltinCapability(
    'markitdown',
    '文档转 Markdown',
    '使用 Microsoft MarkItDown 把支持的文档转成 Markdown，可预览并保存转换结果。',
    '文档处理',
    [
      '把这份 Word 文档转成 Markdown',
      '把这份 PDF 转成 Markdown 并保留标题层级',
      '把这份表格转成便于阅读的 Markdown',
    ],
    kind: ExtensionKind.plugin,
    asset: '${marketAssets}microsoft.svg',
    action: _BuiltinAction.convert,
    website: 'https://github.com/microsoft/markitdown',
    upstream: 'Microsoft MarkItDown',
    version: 'MarkItDown 0.1.9',
  ),
  _BuiltinCapability(
    'notes',
    '笔记',
    '把原文、划线或对话整理成带来源的笔记草稿。',
    '笔记管理',
    ['把刚才的对话整理成读书笔记草稿', '把这份附件整理成带出处的读书笔记', '把几段划线按主题整理成笔记'],
    skills: ['organize-reading-notes'],
    tools: [_readMaterial, _writeDraft],
    kind: ExtensionKind.plugin,
    asset: 'assets/icons/chat_note_editor/note-pencil.svg',
  ),
];

const _builtinSkills = <_BuiltinCapability>[
  _BuiltinCapability(
    'create-skill',
    'Create Skill',
    '把对话中的做法整理成可复用的私人技能，也可以先生成一份草稿。',
    '技能创作',
    ['把刚才整理讲义的方法做成技能', '把这套批改笔记的规则做成私人技能', '先给我一份读书周报技能草稿'],
    asset: '${marketAssets}anthropic.svg',
    website:
        'https://github.com/anthropics/skills/tree/main/skills/skill-creator',
    upstream: 'Anthropic Skills',
    setting: 'create-skill',
    tools: [_writeDraft, ('save_private_skill', '把技能保存为私人记录')],
  ),
  _BuiltinCapability(
    'find-skills',
    'Find Skills',
    '查找能完成任务的技能、插件和 MCP。先查小栖市场，再按需核对公开仓库。',
    '扩展发现',
    ['找一个能读取 Zotero 资料库的能力', '帮我找能把 PDF 转成 Markdown 的工具', '找一个能整理阅读划线的技能'],
    asset: '${marketAssets}vercel.svg',
    website: 'https://skills.sh/',
    upstream: 'Vercel Skills',
    setting: 'find-skills',
    tools: [
      ('search_capability_market', '查找小栖市场的扩展'),
      ('web_search', '在允许联网时查找公开仓库'),
      ('inspect_github_capability', '核对公开仓库包的来源、版本和兼容性'),
    ],
  ),
  _BuiltinCapability(
    'skill-installer',
    'Skill Installer',
    '安装或管理私人技能和插件，可以查询启停状态、检查更新或卸载。',
    '扩展管理',
    ['查看我已安装的技能', '安装刚才检查过的那个技能', '帮我检查这个插件是否有更新'],
    setting: 'skill-installer',
    tools: [('manage_personal_capability', '查询和管理本人的扩展安装')],
  ),
];

const _builtinPluginSkills = <_BuiltinCapability>[
  _BuiltinCapability(
    'organize-reading-notes',
    '整理读书笔记',
    '从原文、划线或对话里提取要点，保留出处并形成草稿。',
    '读书笔记',
    ['按主题整理我发来的划线', '把这篇文章整理成带出处的读书笔记', '把刚才的三个观点写成一份草稿'],
    setting: 'organize-reading-notes',
    tools: [_readMaterial, _writeDraft],
  ),
  _BuiltinCapability(
    'online-book-search-workflow',
    '找书流程',
    '按指定条件查找电子书，并核对来源、版次和可获取的文件。',
    '图书检索',
    ['找一个可核对来源的公开版本', '只查我指定译者的中文版', '帮我比对候选电子版的版次'],
    action: _BuiltinAction.find,
    setting: 'online-book-search',
    version: '1.0.3',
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

Widget _builtinIcon(_BuiltinCapability item, double size) => Container(
  width: size,
  height: size,
  padding: EdgeInsets.all(size * .22),
  decoration: BoxDecoration(
    borderRadius: BorderRadius.circular(size * .22),
    color: item.upstream != null ? Colors.white : const Color(0xFFEFE8F9),
    border: item.upstream == null ? null : Border.all(color: marketLine),
  ),
  child: SvgPicture.asset(item.asset, excludeFromSemantics: true),
);

final _companionBuiltinSettings = ReadingCompanionPreferences.instance;
final _bookSearchBuiltinSettings = OnlineBookSearch.instance;

Listenable _listenToBuiltinSettings(CapabilityCloudSync cloud) =>
    Listenable.merge([
      cloud.builtinSkillSettings,
      _companionBuiltinSettings.enabled,
      _bookSearchBuiltinSettings.enabled,
    ]);

bool? _readBuiltinSetting(CapabilityCloudSync cloud, String? id) =>
    switch (id) {
      null => true,
      'reading-companion' => _companionBuiltinSettings.enabled.value,
      'online-book-search' => _bookSearchBuiltinSettings.enabled.value,
      _ => cloud.builtinSkillSettings.value?[id],
    };

Future<void> _loadBuiltinSetting(CapabilityCloudSync cloud, String id) async {
  switch (id) {
    case 'reading-companion':
      await _companionBuiltinSettings.load();
    case 'online-book-search':
      await _bookSearchBuiltinSettings.loadEnabled();
    default:
      await cloud.loadBuiltinSkillSettings();
  }
}

Future<void> _writeBuiltinSetting(
  CapabilityCloudSync cloud,
  String id,
  bool enabled,
) => switch (id) {
  'reading-companion' => _companionBuiltinSettings.setEnabled(enabled),
  'online-book-search' => _bookSearchBuiltinSettings.setEnabled(enabled),
  _ => cloud.setBuiltinSkillEnabled(id, enabled),
};

class _BuiltinListSwitch extends StatefulWidget {
  const _BuiltinListSwitch({
    required this.item,
    required this.cloud,
    super.key,
  });
  final _BuiltinCapability item;
  final CapabilityCloudSync cloud;

  @override
  State<_BuiltinListSwitch> createState() => _BuiltinListSwitchState();
}

class _BuiltinListSwitchState extends State<_BuiltinListSwitch> {
  bool _busy = false;
  bool _error = false;

  @override
  void initState() {
    super.initState();
    widget.cloud.emailSessionRevision.addListener(_reload);
    unawaited(_update());
  }

  @override
  void dispose() {
    widget.cloud.emailSessionRevision.removeListener(_reload);
    super.dispose();
  }

  void _reload() => unawaited(_update());

  Future<void> _update([bool? value]) async {
    if (_busy) return;
    final cloud = widget.cloud;
    final session = cloud.emailSessionRevision.value;
    final id = widget.item.setting!;
    setState(() {
      _busy = true;
      _error = false;
    });
    try {
      if (value == null) {
        await _loadBuiltinSetting(cloud, id);
      } else {
        await _writeBuiltinSetting(cloud, id, value);
      }
    } catch (_) {
      if (mounted && session == cloud.emailSessionRevision.value) {
        if (value == null) {
          setState(() => _error = true);
        } else {
          AppToast.show(context, '设置保存失败，请重试');
        }
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        if (session != cloud.emailSessionRevision.value) _reload();
      }
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _listenToBuiltinSettings(widget.cloud),
    builder: (context, _) {
      final enabled = _readBuiltinSetting(widget.cloud, widget.item.setting);
      if (_error) {
        return marketIconButton('gear', '重新读取启用状态', _reload);
      }
      return Semantics(
        label: '启用${widget.item.name}',
        child: Switch(
          value: enabled ?? false,
          onChanged: _busy || enabled == null ? null : _update,
        ),
      );
    },
  );
}

Future<ExtensionChatRequest?> _pushBuiltinDetail(
  BuildContext context,
  _BuiltinCapability item,
  CapabilityCloudSync cloud,
) => Navigator.of(context).push(
  MaterialPageRoute<ExtensionChatRequest>(
    builder: (_) => _BuiltinDetailPage(item: item, cloud: cloud),
  ),
);

class _BuiltinDetailPage extends StatefulWidget {
  const _BuiltinDetailPage({required this.item, required this.cloud});

  final _BuiltinCapability item;
  final CapabilityCloudSync cloud;

  @override
  State<_BuiltinDetailPage> createState() => _BuiltinDetailPageState();
}

class _BuiltinDetailPageState extends State<_BuiltinDetailPage> {
  bool _saving = false;
  bool _loading = false;
  bool _failed = false;
  _BuiltinCapability get item => widget.item;
  CapabilityCloudSync get cloud => widget.cloud;
  String? get _setting => item.setting;
  bool? get _enabled => _readBuiltinSetting(cloud, _setting);

  @override
  void initState() {
    super.initState();
    cloud.emailSessionRevision.addListener(_sessionChanged);
    if (_setting != null) unawaited(_loadSetting());
  }

  @override
  void dispose() {
    cloud.emailSessionRevision.removeListener(_sessionChanged);
    super.dispose();
  }

  void _sessionChanged() {
    if (mounted && _setting != null) unawaited(_loadSetting());
  }

  Future<void> _loadSetting() async {
    final session = cloud.emailSessionRevision.value;
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      await _loadBuiltinSetting(cloud, _setting!);
    } catch (_) {
      if (mounted && session == cloud.emailSessionRevision.value) {
        setState(() => _failed = true);
      }
    } finally {
      if (mounted && session == cloud.emailSessionRevision.value) {
        setState(() => _loading = false);
      }
    }
  }

  Future<void> _setEnabled(bool enabled) async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      await _writeBuiltinSetting(cloud, _setting!, enabled);
    } catch (error) {
      if (mounted) AppToast.show(context, '设置保存失败：$error');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _chat([String prompt = '']) {
    final id = item.id == 'notes' ? 'organize-reading-notes' : item.id;
    final skill = item.action == _BuiltinAction.chat ? _builtinById[id] : null;
    if (skill != null && cloud.builtinSkillSettings.value?[skill.id] == false) {
      AppToast.show(context, '请先启用${skill.name}');
      return;
    }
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

  Future<void> _use() async {
    FocusManager.instance.primaryFocus?.unfocus();
    switch (item.action) {
      case _BuiltinAction.chat:
        _chat();
      case _BuiltinAction.read:
        await Navigator.push<void>(
          context,
          MaterialPageRoute(builder: (_) => const BookLearningShellPage()),
        );
      case _BuiltinAction.find:
        await showOnlineBookSearch(context, library: BookLibraryService());
      case _BuiltinAction.scan:
        try {
          final library = BookLibraryService();
          final id = await scanAndSaveReadingBook(context, library);
          if (id != null && mounted) AppToast.show(context, '已加入书库');
        } catch (error) {
          if (mounted) AppToast.show(context, '书籍保存失败：$error');
        }
      case _BuiltinAction.draw:
        Navigator.pop(
          context,
          const ExtensionChatRequest(
            {},
            nativeAction: ExtensionNativeAction.drawing,
          ),
        );
      case _BuiltinAction.convert:
        await Navigator.push<void>(
          context,
          MaterialPageRoute(
            builder: (_) => _MarkdownConversionPage(cloud: cloud),
          ),
        );
    }
  }

  Future<void> _follow(Future<ExtensionChatRequest?> result) async {
    final request = await result;
    if (request != null && mounted) Navigator.pop(context, request);
  }

  Future<void> _openWebsite() async {
    final uri = Uri.tryParse(item.website ?? '');
    if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) return;
    try {
      if (await launchUrl(uri, mode: LaunchMode.externalApplication)) return;
    } catch (_) {}
    if (mounted) AppToast.show(context, '无法打开网站');
  }

  Widget _header(bool? enabled) => Padding(
    padding: const EdgeInsets.only(top: 18, bottom: 4),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _builtinIcon(item, 68),
        const SizedBox(width: 16),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                item.name,
                style: const TextStyle(
                  fontSize: 27,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                item.description,
                style: const TextStyle(
                  color: marketMuted,
                  fontSize: 15,
                  height: 1.5,
                ),
              ),
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 4,
                children: [
                  const Text('由', style: TextStyle(color: marketMuted)),
                  TextButton(
                    onPressed: () => _follow(
                      Navigator.of(context).push(
                        MaterialPageRoute<ExtensionChatRequest>(
                          builder: (_) => _BuiltinAuthorPage(cloud: cloud),
                        ),
                      ),
                    ),
                    style: TextButton.styleFrom(
                      foregroundColor: marketInk,
                      minimumSize: const Size(44, 44),
                      padding: const EdgeInsets.symmetric(horizontal: 3),
                    ),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        CircleAvatar(
                          radius: 10,
                          backgroundColor: marketInk,
                          child: Text(
                            'π',
                            style: TextStyle(color: Colors.white, fontSize: 12),
                          ),
                        ),
                        SizedBox(width: 6),
                        Text('π'),
                      ],
                    ),
                  ),
                  const Text('开发', style: TextStyle(color: marketMuted)),
                ],
              ),
              if (_setting != null)
                if (_failed)
                  TextButton(
                    onPressed: _loadSetting,
                    child: const Text('重新读取启用状态'),
                  )
                else
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(
                        child: Text(
                          item.kind == ExtensionKind.plugin ? '启用插件' : '启用技能',
                        ),
                      ),
                      const SizedBox(width: 6),
                      Switch(
                        value: enabled ?? false,
                        onChanged: _loading || _saving || enabled == null
                            ? null
                            : _setEnabled,
                      ),
                    ],
                  ),
            ],
          ),
        ),
      ],
    ),
  );

  Widget _examples(bool enabled) => Container(
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      gradient: const LinearGradient(
        colors: [Color(0xFFCEDFFA), Color(0xFFE3D5F6)],
      ),
      borderRadius: BorderRadius.circular(12),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final example in item.examples)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: TextButton(
              onPressed: enabled ? () => _chat(example) : null,
              style: TextButton.styleFrom(
                foregroundColor: marketInk,
                disabledForegroundColor: marketMuted,
                backgroundColor: const Color(0xDEF9F8FB),
                disabledBackgroundColor: const Color(0xBFF9F8FB),
                minimumSize: const Size(48, 44),
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                shape: const StadiumBorder(),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  marketIcon('chat-dots', size: 17),
                  const SizedBox(width: 8),
                  Flexible(child: Text(example, textAlign: TextAlign.start)),
                  const SizedBox(width: 8),
                  marketIcon('arrow-right', size: 16, color: marketMuted),
                ],
              ),
            ),
          ),
      ],
    ),
  );

  Widget _labelRow(String label, Widget value) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 6),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 92,
          child: Text(label, style: const TextStyle(color: marketMuted)),
        ),
        Expanded(child: value),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _listenToBuiltinSettings(cloud),
    builder: (context, _) {
      final enabled = _enabled;
      final canUse = enabled == true && !_loading && !_failed && !_saving;
      return Theme(
        data: marketTheme(context),
        child: MarketFrame(
          children: [
            _BuiltinTitle(item.kind == ExtensionKind.plugin ? '插件详情' : '技能详情'),
            _header(enabled),
            marketSection('适合这样用'),
            _examples(canUse),
            if (item.id == 'notes')
              Align(
                alignment: Alignment.centerLeft,
                child: marketButton(
                  '打开笔记',
                  () => Navigator.pop(
                    context,
                    const ExtensionChatRequest(
                      {},
                      nativeAction: ExtensionNativeAction.notes,
                    ),
                  ),
                  outlined: false,
                ),
              ),
            if (item.skills.isNotEmpty) ...[
              marketSection('包含的技能'),
              for (final id in item.skills)
                _BuiltinCapabilityRow(
                  item: _builtinById[id]!,
                  onTap: () => _follow(
                    _pushBuiltinDetail(context, _builtinById[id]!, cloud),
                  ),
                ),
            ],
            if (item.tools.isNotEmpty) ...[
              marketSection('使用的工具'),
              DecoratedBox(
                decoration: BoxDecoration(
                  color: marketSoft,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Column(
                  children: [
                    for (final (id, description) in item.tools)
                      ListTile(
                        leading: SvgPicture.asset(
                          'assets/images/reading_sidebar_wrench.svg',
                          width: 20,
                          height: 20,
                          excludeFromSemantics: true,
                        ),
                        title: Text(
                          id,
                          style: const TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 14,
                          ),
                        ),
                        subtitle: Text(
                          description,
                          style: const TextStyle(color: marketMuted),
                        ),
                      ),
                  ],
                ),
              ),
            ],
            if (item.caseImages.isNotEmpty) ...[
              marketSection('案例'),
              for (final image in item.caseImages)
                Semantics(
                  image: true,
                  label: '${item.name}案例',
                  child: Image.asset(image),
                ),
            ],
            marketSection('信息'),
            const Divider(height: 1),
            _labelRow('开发者', const Text('π')),
            if (item.website != null)
              _labelRow(
                '网站',
                Align(
                  alignment: Alignment.centerLeft,
                  child: marketButton(
                    item.upstream ?? '查看网站',
                    _openWebsite,
                    icon: 'external',
                    outlined: false,
                    height: 44,
                  ),
                ),
              ),
            _labelRow('版本', Text(item.version ?? releaseId)),
            _labelRow('功能分类', Text(item.category)),
          ],
          footer: SizedBox(
            width: double.infinity,
            child: marketButton(
              _failed
                  ? '重新读取设置'
                  : enabled == false
                  ? '重新启用'
                  : item.button,
              _failed
                  ? _loadSetting
                  : canUse
                  ? _use
                  : enabled == false && !_saving && !_loading
                  ? () => _setEnabled(true)
                  : null,
              primary: true,
              radius: 14,
              height: 52,
            ),
          ),
        ),
      );
    },
  );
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

class _BuiltinCapabilityRow extends StatelessWidget {
  const _BuiltinCapabilityRow({required this.item, required this.onTap});
  final _BuiltinCapability item;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => ListTile(
    contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
    leading: _builtinIcon(item, 40),
    title: Text(item.name),
    subtitle: Text(
      item.description,
      style: const TextStyle(color: marketMuted),
    ),
    onTap: onTap,
  );
}

class _BuiltinAuthorPage extends StatelessWidget {
  const _BuiltinAuthorPage({required this.cloud});
  final CapabilityCloudSync cloud;

  @override
  Widget build(BuildContext context) => Theme(
    data: marketTheme(context),
    child: MarketFrame(
      children: [
        const _BuiltinTitle('作者'),
        marketHeading('π', subtitle: '小栖内置插件与技能'),
        for (final item in [
          ..._builtinPlugins,
          ..._builtinSkills,
          ..._builtinPluginSkills,
        ])
          _BuiltinCapabilityRow(
            item: item,
            onTap: () async {
              final result = await _pushBuiltinDetail(context, item, cloud);
              if (result != null && context.mounted)
                Navigator.pop(context, result);
            },
          ),
      ],
    ),
  );
}
