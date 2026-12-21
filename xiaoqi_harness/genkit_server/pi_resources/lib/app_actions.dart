import 'dart:convert';

import 'builtin_catalog.dart';
import 'memory.dart' show memorySkill;

/// Wire contract shared by the two locked Genkit runtimes. The model sees
/// one discovery tool. The device accepts only operations in this enum.
const appActionsVersion = 1;
const appActionTool = 'use_app_action';
const appActionInterrupt = 'app_device_operation';
const appActionName = '应用操作';

enum AppArea {
  tasks('学习任务'),
  knowledge('知识库与资料'),
  books('书架与书籍分类'),
  reading('伴读与批注'),
  notes('笔记本与版本'),
  chats('聊天记录'),
  plans('定时任务与报告'),
  preferences('个人偏好与设置'),
  extensions('工具与扩展'),
  screens('打开页面');

  const AppArea(this.title);
  final String title;
}

enum AppEffect { read, write, confirm, present }

/// A new operation must have an executable case in the device switch. Names
/// are protocol IDs. Display names and purpose stay in Chinese.
enum AppAction {
  listTasks(AppArea.tasks, '查看学习任务', '查名称、置顶和关联资料。无需打开任务正文', AppEffect.read, [], [
    'query',
    'offset',
  ]),
  createTask(
    AppArea.tasks,
    '新建学习任务',
    '开始一个学习项目，不用于定时计划',
    AppEffect.write,
    ['title'],
    ['description'],
  ),
  pinTask(AppArea.tasks, '置顶学习任务', '把已有任务置顶或取消置顶', AppEffect.write, ['id', 'enabled']),
  linkTask(AppArea.tasks, '关联知识库', '给任务绑定资料库。替换已有绑定前核对', AppEffect.write, ['id', 'baseId']),
  removeTask(
    AppArea.tasks,
    '移除学习任务',
    '默认保留笔记。仅明确要求同时移入回收站才传 trash=true',
    AppEffect.confirm,
    ['id'],
    ['trash'],
  ),
  listBases(AppArea.knowledge, '查看知识库', '查知识库、分类、资料计数', AppEffect.read, [], [
    'query',
    'offset',
  ]),
  libraryView(AppArea.knowledge, '查看资料库视图', '查看资料库的网格或紧凑列表设置', AppEffect.read),
  setLibraryView(
    AppArea.knowledge,
    '切换资料库视图',
    '修改资料库默认显示方式，mode 用 grid 封面网格或 learningList 紧凑列表',
    AppEffect.write,
    ['mode'],
  ),
  baseArt(AppArea.knowledge, '查看知识库封面', '查看知识库当前封面、可选内置图案及横幅取景参数，不读取本机文件', AppEffect.read, [
    'id',
  ]),
  changeBaseArt(
    AppArea.knowledge,
    '设置知识库封面',
    '用 baseArt 列出的图案名 style 更换知识库封面。自定义图片由本人在知识库选择',
    AppEffect.write,
    ['id', 'style'],
  ),
  frameBanner(
    AppArea.knowledge,
    '调整知识库横幅',
    '按用户要求调整封面的横幅取景，x、y 范围 -1 到 1，zoom 为 1 到 5，未填项保持不变',
    AppEffect.write,
    ['id'],
    ['x', 'y', 'zoom'],
  ),
  createBase(
    AppArea.knowledge,
    '新建知识库',
    '建资料库，可同时指定任务和分类',
    AppEffect.write,
    ['title'],
    ['description', 'taskId', 'categoryId'],
  ),
  editBase(
    AppArea.knowledge,
    '编辑知识库',
    '调整标题、简介或分类。清除分类用 clearCategory',
    AppEffect.write,
    ['id'],
    ['title', 'description', 'categoryId', 'clearCategory'],
  ),
  deleteBase(AppArea.knowledge, '删除知识库', '移除知识库及关联，确认后执行', AppEffect.confirm, ['id']),
  baseCategories(AppArea.knowledge, '列出知识库分类', '查看资料库分类编号', AppEffect.read, [], [
    'query',
    'offset',
  ]),
  createBaseCategory(AppArea.knowledge, '新建知识库分类', '新增资料分类，不用于图书', AppEffect.write, ['title']),
  renameBaseCategory(AppArea.knowledge, '重命名知识库分类', '修改现有分类名', AppEffect.write, [
    'id',
    'title',
  ]),
  deleteBaseCategory(AppArea.knowledge, '删除知识库分类', '仅移除分类', AppEffect.confirm, ['id']),
  materials(AppArea.knowledge, '查看资料', '按知识库或任务查看已关联的资料条目。读取正文使用原有资料工具', AppEffect.read, [], [
    'baseId',
    'taskId',
    'query',
    'offset',
  ]),
  linkMaterials(
    AppArea.knowledge,
    '关联资料',
    '将资料列表中选中的条目关联到目标知识库，ids 中的书籍编号保留负号',
    AppEffect.write,
    ['baseId', 'ids'],
  ),
  unlinkMaterial(AppArea.knowledge, '移出资料', '解除一项知识库关联', AppEffect.confirm, ['baseId', 'id']),
  listBooks(AppArea.books, '查看书架', '查找已入库图书和分类，不用于网上找书', AppEffect.read, [], [
    'query',
    'offset',
  ]),
  bookCategories(AppArea.books, '查看书籍分类', '列出书架分类', AppEffect.read, [], ['query', 'offset']),
  createBookCategory(AppArea.books, '新建书籍分类', '新建自定义分类', AppEffect.write, ['title']),
  renameBookCategory(AppArea.books, '重命名书籍分类', '仅自定义分类可改名', AppEffect.write, ['id', 'title']),
  deleteBookCategory(AppArea.books, '删除书籍分类', '删除自定义分类，不删书', AppEffect.confirm, ['id']),
  categorizeBook(AppArea.books, '设置书籍分类', '将图书加入或移出一个分类，保留其他分类', AppEffect.write, [
    'id',
    'categoryId',
    'enabled',
  ]),
  pinBook(AppArea.books, '置顶书籍', '置顶或取消置顶', AppEffect.write, ['id', 'enabled']),
  readingSpace(AppArea.books, '调整阅读空间', '将图书显示在阅读空间或移出', AppEffect.write, ['id', 'enabled']),
  startReadingTask(AppArea.books, '设为阅读任务', '根据已入库书籍建立或恢复学习任务', AppEffect.write, ['id']),
  bookDescription(AppArea.books, '修改书籍简介', '用用户指定的内容改写图书简介', AppEffect.confirm, [
    'id',
    'description',
  ]),
  sources(
    AppArea.books,
    '查看书籍来源',
    '列出书籍已经关联的电子书与资料，不提供本机路径',
    AppEffect.read,
    ['id'],
    ['offset'],
  ),
  renameSource(AppArea.books, '重命名书籍来源', '修改来源名称', AppEffect.write, ['bookId', 'id', 'title']),
  primarySource(AppArea.books, '设置默认书源', '将这本书已有的来源设为首选', AppEffect.write, ['bookId', 'id']),
  moveSource(AppArea.books, '转移书源', '将书籍的一份来源移到另一本已入库的书，保留原文件', AppEffect.confirm, [
    'bookId',
    'id',
    'targetId',
  ]),
  reuseSource(AppArea.books, '复用书源', '同一账号内为另一本书关联已有来源，不对外分享', AppEffect.write, [
    'bookId',
    'id',
    'targetId',
  ]),
  unlinkSource(AppArea.books, '移除书源', '解除书籍与来源的关联，不删除本地原文件', AppEffect.confirm, [
    'bookId',
    'id',
  ]),
  deleteBook(AppArea.books, '移除书籍', '从书架中移除指定书籍', AppEffect.confirm, ['id']),
  recentReading(
    AppArea.reading,
    '查看最近阅读',
    '按最近访问顺序查本人仍可用的书籍和书源编号，不读取书中原文或批注',
    AppEffect.read,
    [],
    ['query', 'offset'],
  ),
  readingPosition(
    AppArea.reading,
    '查看阅读位置',
    '查看指定书源上次保存的页码或章节定位和翻译开关，bookId 和 sourceId 从最近阅读或书籍来源取，不传书籍正文',
    AppEffect.read,
    ['bookId', 'sourceId'],
  ),
  translateReading(
    AppArea.reading,
    '开关连续翻译',
    '指定书源下次打开时是否连续翻译。开启会传输可见内容，须本人确认。仅想翻译一句话时不用',
    AppEffect.write,
    ['bookId', 'sourceId', 'enabled'],
  ),
  readerSettings(AppArea.reading, '查看阅读设置', '查看伴读、字号、边距、行距、翻页、主题及可用的亮度设置', AppEffect.read),
  changeReader(
    AppArea.reading,
    '调整阅读版式',
    '调整阅读页。font 为字号倍率 0.8–1.5，margin 为边距比例 0.025–0.12，line 为行距倍率 0.85–1.35，dark 为夜间模式。ebookTurn 可填 vertical、horizontal、paper，pdfTurn 可填 vertical、horizontal。手机和平板阅读亮度 brightness 填 0.05–1 或 system 恢复跟随系统，下次阅读生效',
    AppEffect.write,
    [],
    ['font', 'margin', 'line', 'dark', 'ebookTurn', 'pdfTurn', 'brightness'],
  ),
  companion(AppArea.reading, '开关伴读', '切换阅读时的伴读入口，不授权上传书籍', AppEffect.write, ['enabled']),
  annotations(
    AppArea.reading,
    '查看书籍批注',
    '按书籍查本人的批注摘要和定位。按章节或关键词用 query 查找，完整批注用 readAnnotation',
    AppEffect.read,
    ['bookId'],
    ['query', 'offset'],
  ),
  readAnnotation(
    AppArea.reading,
    '读取批注',
    '读取已选的本人批注与选段。按 offset 分页，不提供本机路径或其他正文',
    AppEffect.read,
    ['bookId', 'key'],
    ['offset'],
  ),
  editAnnotation(
    AppArea.reading,
    '修改书籍批注',
    '替换本人已有的文字批注，保留其原选区、图片和音频。revision 从 readAnnotation 取得',
    AppEffect.confirm,
    ['bookId', 'key', 'revision', 'body'],
  ),
  removeAnnotation(AppArea.reading, '删除批注', '移除所选批注', AppEffect.confirm, ['bookId', 'key']),
  listNotebooks(
    AppArea.notes,
    '查看笔记本',
    '列出可用、已归档或已删除的笔记本。state 选 active、archived、trash',
    AppEffect.read,
    [],
    ['taskId', 'state', 'query', 'offset'],
  ),
  newNotebook(
    AppArea.notes,
    '新建笔记本',
    '新建空白笔记本，按需指定所属任务',
    AppEffect.write,
    ['title'],
    ['taskId'],
  ),
  renameNotebook(AppArea.notes, '重命名笔记本', '调整名称，保留封面', AppEffect.write, ['id', 'title']),
  pinNotebook(AppArea.notes, '置顶笔记本', '切换置顶状态', AppEffect.write, ['id', 'enabled']),
  homeNotebook(AppArea.notes, '设置首页笔记本', '在首页显示或取消显示', AppEffect.write, ['id', 'enabled']),
  archiveNotebook(AppArea.notes, '归档笔记本', '归档或取消归档', AppEffect.write, ['id', 'enabled']),
  trashNotebook(AppArea.notes, '回收笔记本', '将笔记本与其中的笔记移入回收站', AppEffect.confirm, ['id']),
  restoreNotebook(AppArea.notes, '恢复笔记本', '从回收站恢复一本笔记本', AppEffect.write, ['id']),
  listNotes(
    AppArea.notes,
    '查看笔记目录',
    '查看指定笔记本中的笔记标题，正文编辑使用超级笔记',
    AppEffect.read,
    ['id'],
    ['query', 'offset'],
  ),
  excerptDefault(
    AppArea.notes,
    '查看默认摘录笔记',
    '查看本次学习任务的默认摘录目标。普通聊天共用。仅查看不会切换笔记',
    AppEffect.read,
  ),
  captureQuote(
    AppArea.notes,
    '原文记笔记',
    '仅在用户明确要求原样摘录上一条回答时使用。quote 必须是该回答里唯一连续的原文，不可改写。用 id 指定当前范围的目标笔记，省略时沿用默认笔记。成功后记为默认。不用于创作和总结',
    AppEffect.write,
    ['quote'],
    ['id'],
  ),
  trashedNotes(AppArea.notes, '查看回收站', '列出已回收笔记', AppEffect.read, [], ['query', 'offset']),
  purgeNotebook(AppArea.notes, '彻底删除笔记本', '仅用户明确要求永久删除时使用，限已移到回收站的笔记本', AppEffect.confirm, [
    'id',
  ]),
  purgeNote(AppArea.notes, '彻底删除笔记', '限回收站内的指定笔记，普通删除只用 trashNote', AppEffect.confirm, ['id']),
  noteRelations(
    AppArea.notes,
    '查看关联笔记',
    '查找这篇笔记链接到的笔记和反向链接',
    AppEffect.read,
    ['id'],
    ['offset', 'query'],
  ),
  noteAttachments(
    AppArea.notes,
    '查看笔记附件',
    '查看笔记里的文件清单和类型，不读取文件正文',
    AppEffect.read,
    ['id'],
    ['offset', 'query'],
  ),
  noteComments(
    AppArea.notes,
    '列出笔记评论',
    '按笔记查询当前用户的评论和对应原文片段。返回评论编号和版本',
    AppEffect.read,
    ['id'],
    ['offset', 'query'],
  ),
  commentNote(
    AppArea.notes,
    '评论笔记',
    '给本人的普通笔记添加评论，quote 是最新正文中可唯一定位的连续原句，revision 来自读笔记',
    AppEffect.write,
    ['id', 'quote', 'body', 'revision'],
  ),
  editNoteComment(
    AppArea.notes,
    '修改笔记评论',
    '仅编辑用户指定的现有评论，commentId、revision 取自评论列表',
    AppEffect.confirm,
    ['id', 'commentId', 'body', 'revision'],
  ),
  deleteNoteComment(AppArea.notes, '删除笔记评论', '删除指定笔记下的一条本人评论，不删除原文', AppEffect.confirm, [
    'id',
    'commentId',
    'revision',
  ]),
  shareNotePdf(
    AppArea.notes,
    '分享笔记 PDF',
    '用户明确要求分享时调用。先确认当前笔记版本，再打开系统分享页，由本人选接收方。仅生成笔记时不调用',
    AppEffect.present,
    ['id'],
  ),
  pinNote(AppArea.notes, '置顶笔记', '调整笔记置顶状态', AppEffect.write, ['id', 'enabled']),
  relateNotes(AppArea.notes, '关联笔记', '建立或解除两篇普通笔记之间的关联', AppEffect.write, [
    'id',
    'otherId',
    'enabled',
  ]),
  trashNote(AppArea.notes, '回收笔记', '将笔记移入回收站', AppEffect.confirm, ['id']),
  restoreNote(AppArea.notes, '恢复笔记', '从回收站恢复笔记', AppEffect.write, ['id']),
  noteVersions(AppArea.notes, '查看版本历史', '查看历史版本编号与时间', AppEffect.read, ['id'], ['offset']),
  readNoteVersion(
    AppArea.notes,
    '预览笔记版本',
    '对照历史文字。按 offset 分页，不改变当前正文',
    AppEffect.read,
    ['id', 'versionId'],
    ['offset'],
  ),
  restoreNoteVersion(AppArea.notes, '恢复笔记版本', '恢复指定版本，确认前核对笔记', AppEffect.confirm, [
    'id',
    'versionId',
  ]),
  listChats(AppArea.chats, '查找对话', '按对话标题查找，返回会话标识 key，不返回消息正文', AppEffect.read, [], [
    'query',
    'offset',
  ]),
  pinChat(AppArea.chats, '置顶对话', '置顶或取消置顶', AppEffect.write, ['key', 'enabled']),
  renameChat(AppArea.chats, '重命名对话', '修改一个已有对话的标题', AppEffect.write, ['key', 'title']),
  linkChatBook(AppArea.chats, '关联对话和书籍', '将对话关联到指定图书或解除指定关联', AppEffect.write, [
    'key',
    'bookId',
    'enabled',
  ]),
  deleteChat(AppArea.chats, '删除对话', '删除指定的非活跃历史对话，不删除正在执行的会话', AppEffect.confirm, ['key']),
  listPlans(AppArea.plans, '查看定时任务', '查看任务时刻、启用状态与标识 key', AppEffect.read, [], [
    'query',
    'offset',
  ]),
  createPlan(
    AppArea.plans,
    '新建定时任务',
    '与应用一致使用北京时间。time 用 HH:mm，repeat 用 once、daily、weekdays、weekly，date 用 YYYY-MM-DD，weekday 为 1 至 7。资料授权在本人页面完成',
    AppEffect.confirm,
    ['instruction', 'time', 'repeat'],
    ['date', 'weekday'],
  ),
  editPlan(
    AppArea.plans,
    '编辑定时任务',
    '更改说明、执行时刻或重复规则。含授权资料和外部操作的计划需在页面编辑',
    AppEffect.confirm,
    ['key'],
    ['instruction', 'time', 'repeat', 'date', 'weekday'],
  ),
  enablePlan(AppArea.plans, '切换定时任务', '暂停或重新启用计划', AppEffect.write, ['key', 'enabled']),
  cancelPlan(AppArea.plans, '取消定时任务', '停止指定计划，不抹除历史报告', AppEffect.confirm, ['key']),
  reports(AppArea.plans, '查找任务报告', '查看报告标题和执行时间，key 指计划标识', AppEffect.read, [], [
    'key',
    'query',
    'offset',
  ]),
  readReport(
    AppArea.plans,
    '读取任务报告',
    '读取所选报告正文，保留未读状态。due 来自报告列表',
    AppEffect.read,
    ['key', 'due'],
    ['offset'],
  ),
  deleteReport(AppArea.plans, '删除任务报告', '删除所选的一次报告与其附件', AppEffect.confirm, ['key', 'due']),
  settings(AppArea.preferences, '查看应用偏好', '查看对话推理级别等偏好，不读身份凭证', AppEffect.read),
  modelLevel(AppArea.preferences, '调整思考深度', '更改新对话默认推理级别，level 取自应用偏好', AppEffect.write, [
    'level',
  ]),
  memoryPreferences(AppArea.preferences, '查看记忆设置', '查看是否自动记忆、是否引用记忆，不列举内容', AppEffect.read),
  setMemory(
    AppArea.preferences,
    '调整记忆设置',
    '按需提供 capture 自动记忆、recall 引用记忆。扩大权限时确认',
    AppEffect.write,
    [],
    ['capture', 'recall'],
  ),
  renameProfile(AppArea.preferences, '修改昵称', '修改本人账号昵称', AppEffect.confirm, ['title']),
  products(AppArea.preferences, '查看产品消息', '查看产品消息标题', AppEffect.read, [], ['offset', 'query']),
  markProductRead(AppArea.preferences, '标记产品消息已读', '将指定产品消息标记已读', AppEffect.write, ['key']),
  tools(
    AppArea.extensions,
    '查看工具设置',
    '查看个人内置技能及快捷入口状态。安装、更新或管理个人扩展请使用原有技能与连接工具',
    AppEffect.read,
  ),
  visibleTool(AppArea.extensions, '显示或隐藏快捷工具', '仅调整菜单可见性，key 必须来自工具设置', AppEffect.write, [
    'key',
    'enabled',
  ]),
  enableTool(
    AppArea.extensions,
    '启用或停用内置工具',
    '更改本人内置技能启用状态。平台开关和授权仍由本人管理',
    AppEffect.confirm,
    ['key', 'enabled'],
  ),
  openPage(
    AppArea.screens,
    '打开指定页面',
    '仅明确要求查看界面或必须本人操作时打开，不替代可直接完成的动作。选择附件、身份验证和系统分享由本人完成',
    AppEffect.present,
    ['page'],
    ['id'],
  );

  const AppAction(
    this.area,
    this.title,
    this.usage,
    this.effect, [
    this.requiredKeys = const [],
    this.optionalKeys = const [],
  ]);
  final AppArea area;
  final String title, usage;
  final AppEffect effect;
  final List<String> requiredKeys, optionalKeys;
  Set<String> get owners => switch (this) {
    AppAction.memoryPreferences || AppAction.setMemory => {memorySkill},
    _ => switch (area) {
      AppArea.reading => {readingPluginId},
      AppArea.notes => {noteEditorId, superNotesId},
      _ => {},
    },
  };

  static AppAction? named(Object? name) =>
      values.where((command) => command.name == name).firstOrNull;
  Map<String, dynamic> describe({bool Function(String)? enabled}) => {
    'action': name,
    'name': title,
    'when': usage,
    'effect': effect.name,
    if (requiredKeys.isNotEmpty) 'required': requiredKeys,
    if (optionalKeys.isNotEmpty) 'optional': optionalKeys,
    if (this == openPage)
      'pages': AppPage.values
          .where((p) => enabled == null || p.owners.every(enabled))
          .map((p) => '${p.name} · ${p.title}')
          .toList(),
  };
}

enum AppPage {
  tasks('学习任务'),
  library('资料库'),
  knowledge('指定知识库，需知识库 id，可选择文件、链接或编辑封面'),
  books('书架'),
  reading('阅读，需书籍 id'),
  notes('笔记本'),
  editNote('继续编辑，需笔记 id'),
  drawing('画板'),
  schedule('定时任务'),
  market('扩展市场'),
  settings('设置'),
  account('账号管理'),
  backup('数据管理'),
  profile('个人资料'),
  usage('用量'),
  notifications('产品消息'),
  memory('记忆管理'),
  scanner('扫描 ISBN'),
  share('分享当前对话');

  const AppPage(this.title);
  final String title;
  Set<String> get owners => switch (this) {
    reading => {readingPluginId},
    notes || editNote => {noteEditorId, superNotesId},
    drawing => {drawingBoardId},
    memory => {memorySkill},
    scanner => {isbnScannerId, readingPluginId},
    _ => {},
  };
}

class AppCommand {
  AppCommand._(this.action, this.args);
  final AppAction action;
  final Map<String, dynamic> args;
  AppPage? get page => AppPage.values.where((p) => p.name == args['page']).firstOrNull;
  bool available(bool Function(String) enabled) =>
      action.owners.every(enabled) && (page?.owners.every(enabled) ?? true);

  factory AppCommand.parse(Map raw) {
    final action = AppAction.named(raw['action']);
    final args = raw['args'] ?? const {};
    if (action == null ||
        action.area.name != raw['area'] ||
        args is! Map ||
        raw.keys.any((key) => !const {'area', 'action', 'args'}.contains(key)) ||
        jsonEncode(raw).length > 8000)
      throw const FormatException('请从该分组的操作目录中选择');
    final allowed = {...action.requiredKeys, ...action.optionalKeys};
    if (!action.requiredKeys.every(args.containsKey) ||
        args.keys.any((k) => !allowed.contains(k))) {
      throw FormatException(
        '请核对${action.title}参数，必填 ${action.requiredKeys.join("、")}，可选 ${action.optionalKeys.join("、")}',
      );
    }
    final command = AppCommand._(action, Map<String, dynamic>.from(args));
    for (final MapEntry(:key, :value) in command.args.entries) {
      final valid = switch (key) {
        'enabled' ||
        'dark' ||
        'capture' ||
        'recall' ||
        'trash' ||
        'clearCategory' => value is bool,
        'ids' =>
          value is List &&
              value.isNotEmpty &&
              value.length <= 50 &&
              value.every((v) => v is int && v != 0) &&
              value.toSet().length == value.length,
        'font' || 'line' || 'margin' => value is num && value.isFinite,
        'brightness' =>
          value == 'system' || value is num && value.isFinite && value >= .05 && value <= 1,
        'x' || 'y' => value is num && value.isFinite && value.abs() <= 1,
        'zoom' => value is num && value.isFinite && value >= 1 && value <= 5,
        'offset' => value is int && value >= 0 && value <= 1000000,
        'page' => command.page != null,
        _ when key == 'id' || key.endsWith('Id') || key == 'due' || key == 'weekday' =>
          value is int && value > 0,
        _ =>
          value is String &&
              (key == 'description' || value.trim().isNotEmpty) &&
              value.length <=
                  switch (key) {
                    'description' || 'instruction' || 'body' => 4000,
                    'quote' => 1000,
                    _ => 220,
                  } &&
              !value.contains('\u0000'),
      };
      if (!valid) throw FormatException('参数 $key 的格式或范围不正确');
    }
    if (command.page case final p?) {
      if (const {AppPage.editNote, AppPage.reading, AppPage.knowledge}.contains(p) !=
          args.containsKey('id')) {
        throw const FormatException('仅打开某本书、笔记或知识库时需提供对应 id');
      }
    }
    return command;
  }

  /// Stable identity even when a JSON transport reorders argument keys.
  String get canonical => jsonEncode([
    action.name,
    for (final key in args.keys.toList()..sort()) [key, args[key]],
  ]);
  Map<String, dynamic> toJson() => {
    'area': action.area.name,
    'action': action.name,
    'args': args,
  };
}
