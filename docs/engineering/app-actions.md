# π 的应用操作与授权

用户明确要处理 App 内的对象时使用「应用操作」。提问、讲解、只需给出建议或草稿时不调用。若目标缺失或同名，先按当前账号查找，仅追问仍无法确定的一项。涉及个人数据时只读取任务需要的内容。工具可用不意味着当前任务需要读取所有数据。

## 先找已有能力

| 界面与任务 | 复用路径 | 边界 |
| --- | --- | --- |
| 学习任务、知识库、书架、伴读 | 下表的任务、资料、书籍和阅读操作 | 有关内容检索、读文件、生成或写入文件沿用现有已授权文件工具。设备文件和系统相册由本人选择 |
| 笔记正文、图文模板、排版、笔迹 | 超级笔记的 `manage_notes` 及笔记本封面 `set_notebook_cover` | 先定位目标和元素，再传结构化变更。重写、移除等破坏性改动按现有审批执行。局部格式不重排无关内容。模板不自动发送 |
| 笔记目录、摘录、版本、分享 | 下表的笔记操作。手动选字走同一摘录服务 | 聊天原文必须来自选区或可回查的上一条消息。只对原文做样式和归类。分享先核对笔记、申请确认，再打开系统分享，由用户选择接收者 |
| 图片、视频、可视化、阅读和绘图 | 复用已授权素材、可视化或图片工具及笔记嵌入与绘图操作 | 不虚构附件、图示坐标、选区或生成结果。需要本人手写、拍摄或选择时可打开页面 |
| 个人技能、插件、连接器、记忆 | 复用 `save_private_skill`、`manage_personal_capability`、`connect_capability_mcp`、原有记忆与授权工具 | 下表另管内置技能开关、快捷入口和记忆偏好。不得操作平台开关、代签 OAuth、读取凭据或绕过禁用 |
| 对话、定时任务、设置、个人资料 | 下表的会话、计划、报告和偏好操作 | 后台计划仍由原有服务执行。不能把跳转当作备份、身份验证、系统授权、发消息或完成外部分享。无任意触屏、脚本或 SQL 接口 |

## 发现、执行与恢复

1. 设备声明支持版本后，服务端按会话、登录状态及能力授权提供 `use_app_action`。先查领域目录，再按领域取可用操作，使用返回的标识。输入由 [共享定义](../../xiaoqi_harness/genkit_server/pi_resources/lib/app_actions.dart) 白名单校验。详情与所有页面不会在每个请求中同时装入。旧版客户端不接收新中断。
2. [服务端](../../xiaoqi_harness/genkit_server/lib/src/app_device_tools.dart) 使用 Genkit 的原有工具循环。设备写入由 `app_device_operation` 中断承载。任务、账号、工具引用和版本来自会话及已校验的待办请求，不能由模型选择。恢复需匹配原引用、工具名、请求内容和版本。缺失、串户、参数改变或已失效的请求均不可当作成功。
3. [设备入口](../../lib/pages/home_app_actions.dart) 交给 [应用操作服务](../../lib/features/app_actions/app_action_service.dart) 和下列业务服务。读取返回当前账号的必要信息。普通操作成功后通过业务查询或保存结果核实。删除、覆盖、对外分享等在执行前展示目标和影响。取消不修改。等待确认后重新检查登录、能力开关、目标与版本。
4. 表中的“写入”表示通常直接执行。更换已有任务或聊天的关联、覆盖自定义封面或说明、开启翻译或记忆采集与召回、恢复会执行的计划等按目标现状再确认。分享笔记 PDF 也需确认。系统操作明确区分已打开、用户取消和已完成。
5. 设备回执按账号、任务及请求引用记录，对照指令摘要。重试复用已知结果，执行结果不明时先核实，禁止盲重试。分支和会话的唯一依据仍是 Genkit 快照。设备回执不替代会话。敏感内容不写到诊断报告。

## 新功能与扩展的交付约定

- 在同一改动中给手动功能和扩展接入对应工具。已有工具可表达时完善已有接口。需要设备能力时在共享定义中新增操作，明确适用和相邻不适用场景、所需标识的查询来源、字段、所有者和影响。新增不兼容协议时协商版本，保留旧端可用路径。
- 执行逻辑复用页面所用业务服务。对更新或删除保存目标版本及影响摘要。执行后返回可复核的结果，受限步骤引导本人处理。同步更新目录说明、技能示范和下表。
- 在设备测试实际调用操作，覆盖手动建后由 π 修改、π 新建后继续编辑、禁用、未授权、取消、切换账号、重复恢复和冲突。用服务端测试核对发现、分支与回执匹配。新增能力用隔离账号跑真实业务 Flow，分别记录自动检查、实机和线上结果。
- 下表覆盖本次设备协议的命令。原有专用工具仍单独注册。表格按字段与枚举核对，不能用命令数量推算整个 App 的交互覆盖率。

## 学习任务 · [tasks](../../lib/features/app_actions/learning_actions.dart)

| 操作 | 名称 | 适用范围 | 影响 | 必填 | 可选 |
| --- | --- | --- | --- | --- | --- |
| `listTasks` | 查看学习任务 | 查名称、置顶和关联资料。无需打开任务正文 | 读取 | — | query、offset |
| `createTask` | 新建学习任务 | 开始一个学习项目，不用于定时计划 | 写入 | title | description |
| `pinTask` | 置顶学习任务 | 把已有任务置顶或取消置顶 | 写入 | id、enabled | — |
| `linkTask` | 关联知识库 | 给任务绑定资料库。替换已有绑定前核对 | 写入 | id、baseId | — |
| `removeTask` | 移除学习任务 | 默认保留笔记。仅明确要求同时移入回收站才传 trash=true | 确认 | id | trash |

## 知识库与资料 · [knowledge](../../lib/features/app_actions/learning_actions.dart)

| 操作 | 名称 | 适用范围 | 影响 | 必填 | 可选 |
| --- | --- | --- | --- | --- | --- |
| `listBases` | 查看知识库 | 查知识库、分类、资料计数 | 读取 | — | query、offset |
| `libraryView` | 查看资料库视图 | 查看资料库的网格或紧凑列表设置 | 读取 | — | — |
| `setLibraryView` | 切换资料库视图 | 修改资料库默认显示方式，mode 用 grid 封面网格或 learningList 紧凑列表 | 写入 | mode | — |
| `baseArt` | 查看知识库封面 | 查看知识库当前封面、可选内置图案及横幅取景参数，不读取本机文件 | 读取 | id | — |
| `changeBaseArt` | 设置知识库封面 | 用 baseArt 列出的图案名 style 更换知识库封面。自定义图片由本人在知识库选择 | 写入 | id、style | — |
| `frameBanner` | 调整知识库横幅 | 按用户要求调整封面的横幅取景，x、y 范围 -1 到 1，zoom 为 1 到 5，未填项保持不变 | 写入 | id | x、y、zoom |
| `createBase` | 新建知识库 | 建资料库，可同时指定任务和分类 | 写入 | title | description、taskId、categoryId |
| `editBase` | 编辑知识库 | 调整标题、简介或分类。清除分类用 clearCategory | 写入 | id | title、description、categoryId、clearCategory |
| `deleteBase` | 删除知识库 | 移除知识库及关联，确认后执行 | 确认 | id | — |
| `baseCategories` | 列出知识库分类 | 查看资料库分类编号 | 读取 | — | query、offset |
| `createBaseCategory` | 新建知识库分类 | 新增资料分类，不用于图书 | 写入 | title | — |
| `renameBaseCategory` | 重命名知识库分类 | 修改现有分类名 | 写入 | id、title | — |
| `deleteBaseCategory` | 删除知识库分类 | 仅移除分类 | 确认 | id | — |
| `materials` | 查看资料 | 按知识库或任务查看已关联的资料条目。读取正文使用原有资料工具 | 读取 | — | baseId、taskId、query、offset |
| `linkMaterials` | 关联资料 | 将资料列表中选中的条目关联到目标知识库，ids 中的书籍编号保留负号 | 写入 | baseId、ids | — |
| `unlinkMaterial` | 移出资料 | 解除一项知识库关联 | 确认 | baseId、id | — |

## 书架与书籍分类 · [books](../../lib/features/app_actions/book_actions.dart)

| 操作 | 名称 | 适用范围 | 影响 | 必填 | 可选 |
| --- | --- | --- | --- | --- | --- |
| `listBooks` | 查看书架 | 查找已入库图书和分类，不用于网上找书 | 读取 | — | query、offset |
| `bookCategories` | 查看书籍分类 | 列出书架分类 | 读取 | — | query、offset |
| `createBookCategory` | 新建书籍分类 | 新建自定义分类 | 写入 | title | — |
| `renameBookCategory` | 重命名书籍分类 | 仅自定义分类可改名 | 写入 | id、title | — |
| `deleteBookCategory` | 删除书籍分类 | 删除自定义分类，不删书 | 确认 | id | — |
| `categorizeBook` | 设置书籍分类 | 将图书加入或移出一个分类，保留其他分类 | 写入 | id、categoryId、enabled | — |
| `pinBook` | 置顶书籍 | 置顶或取消置顶 | 写入 | id、enabled | — |
| `readingSpace` | 调整阅读空间 | 将图书显示在阅读空间或移出 | 写入 | id、enabled | — |
| `startReadingTask` | 设为阅读任务 | 根据已入库书籍建立或恢复学习任务 | 写入 | id | — |
| `bookDescription` | 修改书籍简介 | 用用户指定的内容改写图书简介 | 确认 | id、description | — |
| `sources` | 查看书籍来源 | 列出书籍已经关联的电子书与资料，不提供本机路径 | 读取 | id | offset |
| `renameSource` | 重命名书籍来源 | 修改来源名称 | 写入 | bookId、id、title | — |
| `primarySource` | 设置默认书源 | 将这本书已有的来源设为首选 | 写入 | bookId、id | — |
| `moveSource` | 转移书源 | 将书籍的一份来源移到另一本已入库的书，保留原文件 | 确认 | bookId、id、targetId | — |
| `reuseSource` | 复用书源 | 同一账号内为另一本书关联已有来源，不对外分享 | 写入 | bookId、id、targetId | — |
| `unlinkSource` | 移除书源 | 解除书籍与来源的关联，不删除本地原文件 | 确认 | bookId、id | — |
| `deleteBook` | 移除书籍 | 从书架中移除指定书籍 | 确认 | id | — |

## 伴读与批注 · [reading](../../lib/features/app_actions/reading_actions.dart)

| 操作 | 名称 | 适用范围 | 影响 | 必填 | 可选 |
| --- | --- | --- | --- | --- | --- |
| `recentReading` | 查看最近阅读 | 按最近访问顺序查本人仍可用的书籍和书源编号，不读取书中原文或批注 | 读取 | — | query、offset |
| `readingPosition` | 查看阅读位置 | 查看指定书源上次保存的页码或章节定位和翻译开关，bookId 和 sourceId 从最近阅读或书籍来源取，不传书籍正文 | 读取 | bookId、sourceId | — |
| `translateReading` | 开关连续翻译 | 指定书源下次打开时是否连续翻译。开启会传输可见内容，须本人确认。仅想翻译一句话时不用 | 写入 | bookId、sourceId、enabled | — |
| `readerSettings` | 查看阅读设置 | 查看伴读、字号、边距、行距、翻页、主题及可用的亮度设置 | 读取 | — | — |
| `changeReader` | 调整阅读版式 | 调整阅读页。font 为字号倍率 0.8–1.5，margin 为边距比例 0.025–0.12，line 为行距倍率 0.85–1.35，dark 为夜间模式。ebookTurn 可填 vertical、horizontal、paper，pdfTurn 可填 vertical、horizontal。手机和平板阅读亮度 brightness 填 0.05–1 或 system 恢复跟随系统，下次阅读生效 | 写入 | — | font、margin、line、dark、ebookTurn、pdfTurn、brightness |
| `companion` | 开关伴读 | 切换阅读时的伴读入口，不授权上传书籍 | 写入 | enabled | — |
| `annotations` | 查看书籍批注 | 按书籍查本人的批注摘要和定位。按章节或关键词用 query 查找，完整批注用 readAnnotation | 读取 | bookId | query、offset |
| `readAnnotation` | 读取批注 | 读取已选的本人批注与选段。按 offset 分页，不提供本机路径或其他正文 | 读取 | bookId、key | offset |
| `editAnnotation` | 修改书籍批注 | 替换本人已有的文字批注，保留其原选区、图片和音频。revision 从 readAnnotation 取得 | 确认 | bookId、key、revision、body | — |
| `removeAnnotation` | 删除批注 | 移除所选批注 | 确认 | bookId、key | — |

## 笔记本与版本 · [notes](../../lib/features/app_actions/notebook_actions.dart)

| 操作 | 名称 | 适用范围 | 影响 | 必填 | 可选 |
| --- | --- | --- | --- | --- | --- |
| `listNotebooks` | 查看笔记本 | 列出可用、已归档或已删除的笔记本。state 选 active、archived、trash | 读取 | — | taskId、state、query、offset |
| `newNotebook` | 新建笔记本 | 新建空白笔记本，按需指定所属任务 | 写入 | title | taskId |
| `renameNotebook` | 重命名笔记本 | 调整名称，保留封面 | 写入 | id、title | — |
| `pinNotebook` | 置顶笔记本 | 切换置顶状态 | 写入 | id、enabled | — |
| `homeNotebook` | 设置首页笔记本 | 在首页显示或取消显示 | 写入 | id、enabled | — |
| `archiveNotebook` | 归档笔记本 | 归档或取消归档 | 写入 | id、enabled | — |
| `trashNotebook` | 回收笔记本 | 将笔记本与其中的笔记移入回收站 | 确认 | id | — |
| `restoreNotebook` | 恢复笔记本 | 从回收站恢复一本笔记本 | 写入 | id | — |
| `listNotes` | 查看笔记目录 | 查看指定笔记本中的笔记标题，正文编辑使用超级笔记 | 读取 | id | query、offset |
| `excerptDefault` | 查看默认摘录笔记 | 查看本次学习任务的默认摘录目标。普通聊天共用。仅查看不会切换笔记 | 读取 | — | — |
| `captureQuote` | 原文记笔记 | 仅在用户明确要求原样摘录上一条回答时使用。quote 必须是该回答里唯一连续的原文，不可改写。用 id 指定当前范围的目标笔记，省略时沿用默认笔记。成功后记为默认。不用于创作和总结 | 写入 | quote | id |
| `trashedNotes` | 查看回收站 | 列出已回收笔记 | 读取 | — | query、offset |
| `purgeNotebook` | 彻底删除笔记本 | 仅用户明确要求永久删除时使用，限已移到回收站的笔记本 | 确认 | id | — |
| `purgeNote` | 彻底删除笔记 | 限回收站内的指定笔记，普通删除只用 trashNote | 确认 | id | — |
| `noteRelations` | 查看关联笔记 | 查找这篇笔记链接到的笔记和反向链接 | 读取 | id | offset、query |
| `noteAttachments` | 查看笔记附件 | 查看笔记里的文件清单和类型，不读取文件正文 | 读取 | id | offset、query |
| `noteComments` | 列出笔记评论 | 按笔记查询当前用户的评论和对应原文片段。返回评论编号和版本 | 读取 | id | offset、query |
| `commentNote` | 评论笔记 | 给本人的普通笔记添加评论，quote 是最新正文中可唯一定位的连续原句，revision 来自读笔记 | 写入 | id、quote、body、revision | — |
| `editNoteComment` | 修改笔记评论 | 仅编辑用户指定的现有评论，commentId、revision 取自评论列表 | 确认 | id、commentId、body、revision | — |
| `deleteNoteComment` | 删除笔记评论 | 删除指定笔记下的一条本人评论，不删除原文 | 确认 | id、commentId、revision | — |
| `shareNotePdf` | 分享笔记 PDF | 用户明确要求分享时调用。先确认当前笔记版本，再打开系统分享页，由本人选接收方。仅生成笔记时不调用 | 打开 | id | — |
| `pinNote` | 置顶笔记 | 调整笔记置顶状态 | 写入 | id、enabled | — |
| `relateNotes` | 关联笔记 | 建立或解除两篇普通笔记之间的关联 | 写入 | id、otherId、enabled | — |
| `trashNote` | 回收笔记 | 将笔记移入回收站 | 确认 | id | — |
| `restoreNote` | 恢复笔记 | 从回收站恢复笔记 | 写入 | id | — |
| `noteVersions` | 查看版本历史 | 查看历史版本编号与时间 | 读取 | id | offset |
| `readNoteVersion` | 预览笔记版本 | 对照历史文字。按 offset 分页，不改变当前正文 | 读取 | id、versionId | offset |
| `restoreNoteVersion` | 恢复笔记版本 | 恢复指定版本，确认前核对笔记 | 确认 | id、versionId | — |

## 聊天记录 · [chats](../../lib/features/app_actions/chat_actions.dart)

| 操作 | 名称 | 适用范围 | 影响 | 必填 | 可选 |
| --- | --- | --- | --- | --- | --- |
| `listChats` | 查找对话 | 按对话标题查找，返回会话标识 key，不返回消息正文 | 读取 | — | query、offset |
| `pinChat` | 置顶对话 | 置顶或取消置顶 | 写入 | key、enabled | — |
| `renameChat` | 重命名对话 | 修改一个已有对话的标题 | 写入 | key、title | — |
| `linkChatBook` | 关联对话和书籍 | 将对话关联到指定图书或解除指定关联 | 写入 | key、bookId、enabled | — |
| `deleteChat` | 删除对话 | 删除指定的非活跃历史对话，不删除正在执行的会话 | 确认 | key | — |

## 定时任务与报告 · [plans](../../lib/features/app_actions/plan_actions.dart)

| 操作 | 名称 | 适用范围 | 影响 | 必填 | 可选 |
| --- | --- | --- | --- | --- | --- |
| `listPlans` | 查看定时任务 | 查看任务时刻、启用状态与标识 key | 读取 | — | query、offset |
| `createPlan` | 新建定时任务 | 与应用一致使用北京时间。time 用 HH:mm，repeat 用 once、daily、weekdays、weekly，date 用 YYYY-MM-DD，weekday 为 1 至 7。资料授权在本人页面完成 | 确认 | instruction、time、repeat | date、weekday |
| `editPlan` | 编辑定时任务 | 更改说明、执行时刻或重复规则。含授权资料和外部操作的计划需在页面编辑 | 确认 | key | instruction、time、repeat、date、weekday |
| `enablePlan` | 切换定时任务 | 暂停或重新启用计划 | 写入 | key、enabled | — |
| `cancelPlan` | 取消定时任务 | 停止指定计划，不抹除历史报告 | 确认 | key | — |
| `reports` | 查找任务报告 | 查看报告标题和执行时间，key 指计划标识 | 读取 | — | key、query、offset |
| `readReport` | 读取任务报告 | 读取所选报告正文，保留未读状态。due 来自报告列表 | 读取 | key、due | offset |
| `deleteReport` | 删除任务报告 | 删除所选的一次报告与其附件 | 确认 | key、due | — |

## 个人偏好与设置 · [preferences](../../lib/features/app_actions/preference_actions.dart)

| 操作 | 名称 | 适用范围 | 影响 | 必填 | 可选 |
| --- | --- | --- | --- | --- | --- |
| `settings` | 查看应用偏好 | 查看对话推理级别等偏好，不读身份凭证 | 读取 | — | — |
| `modelLevel` | 调整思考深度 | 更改新对话默认推理级别，level 取自应用偏好 | 写入 | level | — |
| `memoryPreferences` | 查看记忆设置 | 查看是否自动记忆、是否引用记忆，不列举内容 | 读取 | — | — |
| `setMemory` | 调整记忆设置 | 按需提供 capture 自动记忆、recall 引用记忆。扩大权限时确认 | 写入 | — | capture、recall |
| `renameProfile` | 修改昵称 | 修改本人账号昵称 | 确认 | title | — |
| `products` | 查看产品消息 | 查看产品消息标题 | 读取 | — | offset、query |
| `markProductRead` | 标记产品消息已读 | 将指定产品消息标记已读 | 写入 | key | — |

## 工具与扩展 · [extensions](../../lib/features/app_actions/preference_actions.dart)

| 操作 | 名称 | 适用范围 | 影响 | 必填 | 可选 |
| --- | --- | --- | --- | --- | --- |
| `tools` | 查看工具设置 | 查看个人内置技能及快捷入口状态。安装、更新或管理个人扩展请使用原有技能与连接工具 | 读取 | — | — |
| `visibleTool` | 显示或隐藏快捷工具 | 仅调整菜单可见性，key 必须来自工具设置 | 写入 | key、enabled | — |
| `enableTool` | 启用或停用内置工具 | 更改本人内置技能启用状态。平台开关和授权仍由本人管理 | 确认 | key、enabled | — |

## 打开页面 · [screens](../../lib/features/app_actions/../../pages/home_app_actions.dart)

| 操作 | 名称 | 适用范围 | 影响 | 必填 | 可选 |
| --- | --- | --- | --- | --- | --- |
| `openPage` | 打开指定页面 | 仅明确要求查看界面或必须本人操作时打开，不替代可直接完成的动作。选择附件、身份验证和系统分享由本人完成 | 打开 | page | id |

### 可打开的页面

| 页面 | 用途和限制 |
| --- | --- |
| `tasks` | 学习任务 |
| `library` | 资料库 |
| `knowledge` | 指定知识库，需知识库 id，可选择文件、链接或编辑封面 |
| `books` | 书架 |
| `reading` | 阅读，需书籍 id |
| `notes` | 笔记本 |
| `editNote` | 继续编辑，需笔记 id |
| `drawing` | 画板 |
| `schedule` | 定时任务 |
| `market` | 扩展市场 |
| `settings` | 设置 |
| `account` | 账号管理 |
| `backup` | 数据管理 |
| `profile` | 个人资料 |
| `usage` | 用量 |
| `notifications` | 产品消息 |
| `memory` | 记忆管理 |
| `scanner` | 扫描 ISBN |
| `share` | 分享当前对话 |
