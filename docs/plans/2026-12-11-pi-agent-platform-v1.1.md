# π Agent 平台实施方案 V1.1

2026-12-11 · 八个内置组件 · 适用于 Flutter 宿主、Genkit Dart 服务和能力包

## 八个组件的当前实现

入口为 **设置 → Agent 系统组件**，以及 **扩展市场 → 插件 → 官方内置 → Agent 系统组件**。目录随宿主更新，可进入各组件。技能安装助手和创建助手保留在内置技能中。[管理页](../../lib/pages/agent_platform_page.dart)

用户确认了三项边界。本机记忆默认关闭，用户开启后自动提取，可以查看、修改和忘记。书籍、文档和笔记的索引在设备上计算。应用退出或服务重启后，已获授权的只读任务可自动继续，可能产生外部写入的任务需要用户继续。

| 内置组件 | 实际入口、实现和状态归属 |
| --- | --- |
| 能力运行时 | 管理已安装的技能、插件和 MCP 连接。复用宿主安装记录、能力版本、依赖及 Genkit 工具注册。安装与运行均核对当前版本。[宿主契约](../../xiaoqi_harness/genkit_server/lib/src/capability_host_contract.dart) |
| 界面扩展 | 从安装归档解析声明，按七个宿主插槽和受支持的组件渲染。管理页列出安装版本、插槽、渲染器和授权状态。[组件协议与兼容策略](../architecture/ui-extension-runtime.md) |
| 上下文管理 | Genkit 中间件与实际模型决定输入预算和输出预留。压缩保留原会话历史，原文由带版本的来源回执定位。管理页从当前服务读取预算。[预算实现](../../xiaoqi_harness/genkit_server/lib/src/agent_context_budget.dart) |
| 跨会话记忆 | 本机 SQLite 记录来源、范围、纠正和遗忘。向远程 Agent 提供相关记忆需单独授权，使用当次推理请求。[范围与回归](2026-12-11-pi-agent-memory.md) |
| 知识检索 | 设备侧生成与查询向量，结合字词匹配重排。检索页支持定位原文；学习任务仅在既有资料权限下交给服务端核对页、章和版本。[本机检索](../../lib/services/local_knowledge_service.dart) · [服务端候选验证](../../xiaoqi_harness/genkit_server/lib/src/local_knowledge_candidates.dart) |
| 会话与任务 | Genkit 管理会话、快照和分支。任务账本管理租约、读写资格及操作回执。恢复前核对身份、检查点和已执行操作。[恢复设计与验证](../diagnostics/2026-12-11-agent-recovery-evaluation.md) |
| 权限与安全 | 通过已安装插件详情授权或撤销版本权限。外部连接沿用原有账户授权流程。UI 动作逐次核对当前安装、归档和动作声明；脚本由原有沙箱控制。[授权服务](../../xiaoqi_harness/genkit_server/lib/src/ui_extension_service.dart) |
| 监控与评测 | 当前账号可查看调用、用量、费用样本和任务状态。Genkit Evaluator 与本地 JSONL 工具根据独立标注评测工具、检索、引用、记忆、压缩及恢复；样本缺失时标记未测。[评测入口](../../xiaoqi_harness/genkit_server/tool/evaluate_agent.dart) |

**本机验证记录**

- 两个真实样例归档通过 HTTP 导入、安装和授权。两个包合计提供六个入口。跨扩展动作返回 403，撤销或卸载其中一个后另一个仍然可用，最后全部卸载时目录为空。[ZIP 验证入口](../../xiaoqi_harness/genkit_server/tool/verify_ui_sample_packages.dart)
- 另取本机官方批注插件目录安装到隔离账号，用真实模型完成新增批注与修改批注。两次响应均通过原文锚点和正文检查。该验证覆盖 API 和插件操作，阅读器手势需要在目标设备验证。[批注验证入口](../../xiaoqi_harness/genkit_server/tool/verify_reader_annotation_plugin.dart)
- 本机 DevTools 的 `pi_context_retention` Flow 用真实 DeepSeek 验证合成对话。首轮记录初始目标、纠正后的最终决定和约束，再通过官方快照加入 16 条合成长历史。追问不含预期答案，结果三项全部命中，已保存的快照包含压缩摘要且父快照正确。Trace 为 `0d71fe7410aa8f5292a6544804ddd915`。[可复现 Flow](../../xiaoqi_harness/genkit_server/tool/genkit_devtools_agent.dart)
- Flutter 的组件目录、账号切换、界面插槽、阅读批注和官方市场四组共 29 项通过。旧账号的响应在切换账号后返回时被丢弃。安装、目录、授权和预算等七组服务端回归共 107 项通过。
- 本机记忆专项覆盖账号、SQLite 重开、纠正与遗忘、正式客户端传输及官方快照。Flutter 五项及服务端三项通过。本机索引覆盖 PDF 页码、EPUB 章节、版本变更、任务解绑、退出和切账号。Windows 调试环境以 52,689 字、209 个分块的合成资料测得首次建索引并查询 370 ms，已有索引再查询 77 ms。[记忆验收](2026-12-11-pi-agent-memory.md) · [知识检索验收](../diagnostics/2026-12-11-local-knowledge.md)
- 用量与恢复专项覆盖撤权、崩溃重启、原任务/父快照、外部写入等待、运行中失去权限和费用缺失。用六个隔离样例运行了评测 CLI。引用指标有两个样本，其余指标各一个。可从“监控与评测 → 打开本机评测报告”读取 CLI 生成的 JSON。[运行与评测](../diagnostics/2026-12-11-agent-recovery-evaluation.md)
- Flutter 全套最终 467 项通过。修复引文高度及简介、附件、绘图、学习笔记四组测试的设置和断言后，五份专项文件的 31 项也全部通过。
- 服务端分组验收中，92 份测试文件在当前工作树运行，680 项通过，13 项按用例的环境条件跳过。另五份测试涉及独立 Dart 子进程。Windows 上并行冷启动曾超过 20、30、45 或 90 秒的等待时限，复验保留原业务断言。MCP 的两项服务重启用例在源码启动及同源预编译两种方式下均通过。服务端全包静态分析通过。
- 上述五份的最终结果为附件回合 9/9，MCP 恢复 2/2，能力运行时 57/57，插件运行时 44/44，能力聊天 API 2/2。后三份在隔离副本以相同源码生成的 Dart kernel 启动子进程，调用断言和超时值均保留。首次副本缺少官方样本文档的一例在补齐后通过，另有一例并发超时后在原门限内通过。合并 97 份测试文件，794 个不同用例有通过记录，13 个跳过。
- 本次按用户选择保留现有 Windows 工具链，交付范围为本地代码与测试。Windows 调试构建在 NuGet 配置锁失败，同机 Build Tools 未安装 ATL；未验证完整 Windows 主程序与 WebView2 交互。Android 与 iOS 真机未验收。没有发布、提交或部署。

以下阶段记录保留最初的审计与阶段 1 的验收条件。

**π 已能在长对话压缩后按原引用重读资料。** 阶段 0 找到了裁剪丢失来源标识的反例。阶段 1 在真实本地 HTTP 路由上复现了断点，原快照保留了回执，但追问时模型拿不到来源 ID。现在由服务端在压缩后提供已验证的来源目录，沿用原资料工具回到对应版本和位置。证据、适用范围和发布状态见第 5 节。[资料工具](../../xiaoqi_harness/genkit_server/lib/src/agent_runtime.dart) · [证据持久化](../../xiaoqi_harness/genkit_server/lib/src/api.dart)

V1.0 的平台目标继续采用。下列审计和阶段计划记录当时的判断。记忆、索引和后台执行三项产品决定，以及两份插件归档的验证结果，以文首的实现记录为准。

## 1. 阶段 0 审计使用的代码基线

| 证据 | 核对结果 | 实施影响 |
| --- | --- | --- |
| 本次独立工作树 `a402` | 审计开始时干净，detached HEAD 为 `9de505322ecbe4e0e1a3291d9dfe971dd3c0c84d`。两端源码标识为 `2026-12-11-deepseek-flash`，接口契约 54 | 以下“已接入”默认指该提交。源码版本说明构建目标，生产运行版本另验 |
| 桌面主工作区 `C:/Users/20833/Desktop/xiaoqi_app` | 本地 main 的 HEAD 相同。清单、授权、客户端挂载、WebView、测试和说明有未提交增量，包括 `ui_extension_manifest.dart`、`ui_extension_service.dart` 和 `ui_extension_slot.dart` | UI 插件实施以这组完整增量为候选基线。交接时核对已跟踪与未跟踪文件、两端锁文件及官方能力包版本。勿在 a402 重写，也不要整树覆盖桌面改动 |
| 官方能力包 | 宿主与包独立交付。本机另一个能力仓库工作树中有尚未提交的 `reader-annotations/`。本轮核到了其与桌面宿主的版本切换。双示例的原始 ZIP 未齐 | 待取得同批次 `reader-annotations` 与 `task-checklist` 归档后，记录来源提交、包版本与哈希，运行既有双包 HTTP 检查。[能力包契约](../architecture/capability-packages.md) |
| V1.0 引用的实施报告 | 133 项服务端、66 项 Flutter、Android 调试资源、Windows WebView2 点击、Windows ATL 阻塞、阅读导航失败均为原报告记录 | 不合并到本轮计数。导航失败的同版本复现、Windows 整包、Android/iOS 真机和实际账号安装分别验收 |

## 2. 锁定技术与状态归属

客户端和服务端分别按自己的锁文件解析。本轮保持锁定版本。Dart 正式库提供生成、流、工具和 embedding 接口，Agent、Session、Snapshot 通过 experimental 导入。包版本与线上协议版本是两个字段。[客户端锁文件](../../pubspec.lock) · [服务端锁文件](../../xiaoqi_harness/genkit_server/pubspec.lock) · [Genkit Dart 稳定性说明](https://genkit.dev/docs/dart/api-stability/)

| 需求 | 锁定版本、源码入口 | π 的现有接入与状态归属 | 修订后的缺口或决定 |
| --- | --- | --- | --- |
| 对话、工具、流式、会话和分支 | 两端 `genkit 1.0.2`。SDK 的 `src/experimental/agent_veneer.dart`、`src/ai/agents/agent_core.dart`、`session.dart`、`src/ai/generate.dart` | HTTP 外层以 `defineCustomAgent` 接认证上下文与 `CloudSessionStore`，SQLite 保存官方快照。普通聊天内层以 `defineAgent`、`chat.sendStream` / `resumeStream` 驱动模型和工具。[API](../../xiaoqi_harness/genkit_server/lib/src/api.dart) · [Agent](../../xiaoqi_harness/genkit_server/lib/src/agent_runtime.dart) · [会话存储](../../xiaoqi_harness/genkit_server/lib/src/store.dart) | 已接入。保留现有适配边界。分支选择精确快照。摘要、显示文本均无权改变父快照或完成工具调用 |
| 任务、取消、审批和外部副作用 | 同版 Agent snapshot、abort、respond/restart。SDK 的 `src/ai/agents/agent.dart`、`agent_core.dart` | 任务记录持有业务状态、用户意图和产物。快照持有已完成轮次。`ToolExecution` 等现有记录持有外部操作、回执与未知结果。客户端持有展示进度。[操作记录](../../xiaoqi_harness/genkit_server/lib/src/tool_execution.dart) · [任务 API](../../xiaoqi_harness/genkit_server/lib/src/api.dart) | 部分接入。取消后恢复、待批工具、可见文本续写、重生成分支分别验收。服务重启后读任务可见 `paused` 或 `failed/execution_interrupted`。承诺无人值守重启续跑需要独立需求 |
| 压缩、预算与大型工具结果 | Dart `GenerateMiddleware.model`。项目还锁定 JS `@genkit-ai/middleware 0.12.0`、`genkit 1.44.0`，仅通过 stdio 使用其压缩器 | `_HistoryScopeMiddleware` 过滤旧技能正文，将历史和推理视图分开。Dart 宿主管理摘要调用、取消和模型。Node 子进程不执行工具。已有 `ModelLimits` 路由配置和受权限约束的任务产物引用。[Dart 适配](../../xiaoqi_harness/genkit_server/lib/src/official_context_compression.dart) · [压缩配置](../../xiaoqi_harness/genkit_server/context_compression/compress.mjs) · [模型限制](../../xiaoqi_harness/genkit_server/lib/src/model_limits.dart) · [产物引用](../../xiaoqi_harness/genkit_server/lib/src/artifact_context.dart) | 部分接入。固定 80,000 是估算软阈值，调用仅传消息和取消信号。补实际模型预算、工具定义与输出预留、裁剪后的引用回读。未来锁定的 Dart API 具备等价行为且相同用例通过后，可去除 Node 适配 |
| 能力包、技能与 MCP | 服务端 `genkit_middleware`、`genkit_mcp`、`genkit_openai`、`genkit_shelf` 均为 1.0.2。复用 `skills`、`defineTool`、`createMcpClient` 等入口 | 账号安装记录持有启停、保留版本和任务绑定。MCP 连接服务持有连接身份与生命周期。服务端执行器负责受限脚本。[导入](../../xiaoqi_harness/genkit_server/lib/src/capability_import_service.dart) · [MCP](../../xiaoqi_harness/genkit_server/lib/src/mcp_connection_service.dart) · [内置技能](../../xiaoqi_harness/genkit_server/lib/src/builtin_capability_skills.dart) | 已有能力继续复用。桌面增量中的精确包依赖及 UI 授权单独交接。技能目录给模型名称、触发条件和目的，命中后加载正文。工具说明给适用条件、输入来源、结果和限制 |
| 会话动态 UI 与包内 UI | 服务端 `genkit_a2ui 0.5.0`、传递依赖 `a2ui_core 0.5.0`。锁定发布包 `src/a2ui_middleware.dart` 指定输出 v0.9。Flutter 锁定 `a2ui_core 0.7.0`、`a2ui_flutter 0.3.0` | Flutter 已用官方 `MessageProcessor`、`A2uiSurface`、`dispatchAction` 处理会话。桌面插件 `schema` 渲染宿主登记的 `host.card`，`native` 选择已编译组件，`web` 展示受限的包内 HTML。[会话宿主](../../lib/pages/home_page.dart) · [Flutter 包](https://pub.dev/packages/a2ui_flutter/versions/0.3.0) | 会话已接入，七槽扩展属桌面增量。插件要增加原生绘制、组件或桥动作时，先升级宿主目录。已有宿主能力内的新组合可随包交付 |
| 图书、资料与证据 | Genkit 1.0.2 的 `genkit_ai.dart` 提供 `embed`，`genkit_class.dart` 提供 `defineEmbedder`。项目已有 SQLite FTS5、图书解析 worker 和来源版本 | `XiaoqiDocument` 保存客户端章节、块、资源。服务端从获准的书源按页或章生成 passages，既有资料工具返回证据。Flutter 校验版本后跳转，有唯一匹配时可高亮。[文档模型](../../lib/models/xiaoqi_document.dart) · [图书检索](../../xiaoqi_harness/genkit_server/lib/src/progressive_book_service.dart) · [来源跳转](../../lib/widgets/agent_material_navigation.dart) | 关键词已接入。通用逐段引用、embedding 模型接入、跨资料的向量索引和混排仍待验证。用已有来源身份做映射，保留不同格式的页、章和无精确位置状态 |
| 记忆、隐私与质量评测 | SDK 会话历史限定于 session / snapshot。跨会话记忆是产品数据 | `ReadingDiscussionSummaries` 已按账号、同书、授权版本、选中分支查讨论摘录，支持撤销和删除。用户资料、显式笔记、跨书偏好各有用途。DevTools 已有 Flow、Trace，生产侧有公开事件与工具标识。[讨论摘录](../../xiaoqi_harness/genkit_server/lib/src/reading_discussion_summaries.dart) · [资料设置](../../lib/services/pi_profile_store.dart) · [Flow](../../xiaoqi_harness/genkit_server/tool/genkit_devtools_agent.dart) | 通用记忆治理缺失。`genkit_otel` 未出现在两端锁文件。辅助 Chat Completions 接口的可空 usage 不能代表主 Agent 所有 turn。先补场景数据集和主链路证据 |

SDK 实现直接复用 Genkit Dart 1.0.2（Apache-2.0）和上述既有包。JS 压缩的实现依据为 Genkit 1.44.0 标签中的中间件（Apache-2.0）。Anthropic 2025-09-29 的上下文工程文章用于确定按需取证和压缩质量检查。OpenAI 的 Agent 指南用于核对工具循环与权限边界，两篇仅作为设计参考。既有 SDK 与该提交源码优先于浮动的在线示例。[Dart 发布包](https://pub.dev/packages/genkit/versions/1.0.2) · [Dart 项目](https://github.com/genkit-ai/genkit-dart) · [锁定 JS 实现](https://github.com/genkit-ai/genkit/blob/genkit%401.44.0/js/plugins/middleware/src/context-compression.ts) · [Anthropic](https://www.anthropic.com/engineering/effective-context-engineering-for-ai-agents) · [OpenAI](https://openai.com/business/guides-and-resources/a-practical-guide-to-building-ai-agents/)

## 3. 阶段 1 验证长对话的证据回读并补齐预算

**用户闭环**　用户在已关联资料的对话里追问早先的决定或出处。π 应按当前分支找到证据。查看来源时回到正确版本。若资料被撤销、原文件不可用或旧位置有歧义，应给出具体原因。停止时保留已有记录，用户可继续或从先前节点重新生成。

### 本地反例

用当前锁文件的真实压缩器运行五组合成消息。摘要回调返回固定响应，全部使用虚构文本和引用。这里测到的是模型调用前可见的消息内容。

| 输入 | 原始历史 | 模型调用前的结果 |
| --- | --- | --- |
| 一条带引用的短消息 | 1 条，引用可见 | 1 条，引用可见，未触发摘要 |
| 22 条交替消息，摘要刻意漏掉早期引用 | 22 条，引用保留 | 摘要输入包含引用，推理视图 5 条，引用已丢失 |
| 同一批历史，令摘要回调失败 | 22 条，引用保留 | 推理视图 3 条，出现截断提示，早期引用不可见 |
| 单条用户输入 400,012 字符 | 1 条 | 原样 400,012 字符进入视图。字符数仅描述夹具，供应商的 token 数需另测 |
| 5 组工具请求/响应，首个结果的 340,000 个填充字符后放唯一引用 | 16 条，保留完整引用 | 触发一次摘要，摘要输入和最后 10 条推理消息均无该引用 |

从仓库根目录可重跑。使用 Node 24 和该目录的锁文件，探针不需要模型密钥。每行 JSON 给出历史、摘要输入和模型视图中的引用状态。`null` 表示没有摘要调用。[合成探针](../diagnostics/probes/pi-context-compression.mjs)

```powershell
npm.cmd ci --prefix xiaoqi_harness/genkit_server/context_compression --ignore-scripts --no-audit --no-fund
node docs/diagnostics/probes/pi-context-compression.mjs
```

### 开发顺序与通过条件

1. **先验已有记录能否回读。** `read_task_material` 将同批来源放入工具结果的 `sources` 和 `material_evidence` 事件。API 把后者存进任务和会话自定义字段，Flutter 也会恢复它。用实际任务资料构造强制触发压缩的长对话，记录来源产生、裁剪、下一轮工具调用、返回版本和点开位置。如果通过，就保留现有协议。如果失败，在第一个丢失身份或无法解析的位置补上已有资料或产物的引用。按当前账号、所选分支、任务、书籍或安装版本重新授权。覆盖来源已删、账号切换和兄弟分支。完整正文遵守原保留期。[资料工具](../../xiaoqi_harness/genkit_server/lib/src/agent_runtime.dart) · [任务与会话](../../xiaoqi_harness/genkit_server/lib/src/api.dart) · [客户端来源恢复](../../lib/pages/home_page.dart)
2. **把预算接到实际模型调用上。** 在现有 middleware 请求边界计入系统指令、工具声明、消息、工具结果、多模态内容和该路由的输出预留。查书的 32,768/8,192 是项目预算，主对话走自己的配置。调用前使用匹配的 tokenizer 或可标明来源的保守估算。调用后用提供商返回的 usage 校准。超预算且无法再裁时保留用户输入，反馈可分段或缩小资料范围。验证临界值、单条超长、摘要失败、取消和模型拒绝时的行为。
3. **在现有恢复路径做回归。** 暂停再继续应沿原任务和可恢复快照。工具审批使用原工具调用的 ref 及 `respond` / `restart`。重生成从指定父快照建分支。已显示半句按现有供应商续写能力处理。SDK 的已完成轮次检查点不承诺恢复生成中的 token 或 KV 状态。外部操作已完成则复用回执。结果未知先对账，无法核实就保持未知，并给用户可执行的下一步。试验要比对操作次数、实例、版本、回执和快照父子关系。
4. **用实际链路验收。** 在隔离租户运行 `xiaoqi_agent_dev_test`，分别做短聊天、长资料追问、暂停恢复、提问中断和重新生成。检查每个模型 span 收到的引用、工具身份和结果，保存脱敏的场景与预期。再用有授权的账号及对应插件版本做单独验证。正常短对话沿用当前循环。只有达到压缩条件才需要摘要模型调用。

## 4. 阶段 0 拟定的实施顺序

| 顺序 | 入口、行为与数据归属 | 验收和放行条件 |
| --- | --- | --- |
| 2A · 已关联资料的检索与回跳 | 读者从主对话或伴读询问当前书/知识库。复用 `ProgressiveBookService.search`、FTS5 trigram、中文短词有界查找、资料工具和现有 PDF/EPUB 导航。任务公开来源键目前按 material/version/page/chapter 生成，同页两段可能共用一个 ID。优先复用 `ReaderAnchor`、已有选区和引文定位信息 | 用获准的 EPUB、原生 PDF、扫描/无文字页、同页重句、旧版本和撤权样例。核对原文、版本和实际落点。无法唯一定位时降到页/章。无页码的资料展示可验证来源。保留尚未建完索引、资料过期、取消和重试的真实状态。[证据键](../../xiaoqi_harness/genkit_server/lib/src/reading_book_evidence.dart) · [定位模型](../../lib/models/reader_pagination.dart) |
| 2B · 语义检索实验 | 先固定中文精确词、同义改写、歧义词、无答案的标注问题及允许的来源。与 2A 关键词基线对照，再决定是否增加 embedding、混排或重排。记录模型/维度/索引版本和数据运行位置 | 比对 Top-k 召回、引用定位、首次/增量建索引耗时、端上空间和撤权生效。更换模型可重建派生索引。实验失败继续用关键词。远程 embedding 需要明确正文外发范围。Docling、端侧向量库及独立数据库均非首批依赖。[原解析选型记录](../attachment-processing-reuse-research-2026-10-18.md) |
| 3 · 跨会话长期记忆 | 同书讨论摘录继续按当前边界工作。建议首批从用户说“记住”进入，支持查看来源、修正、忘记和新会话按需使用。自动提取保留为待确认范围。记录所有者、作用域、来源及其版本、修订/删除状态和可选到期时间。信息不确定时请求澄清 | 用户需决定显式保存或自动提取、账号/项目/书籍范围、端上与跨设备语义、允许送模的内容及删除边界。覆盖冲突、新版本覆盖、并发写入、离线重连、旧任务晚到、来源删除和跨账号零召回。更正或忘记后派生索引同步失效。历史快照保留与未来回忆需分别向用户说明 |
| 4 · 扩展整合与目录 | 七个候选插槽为 `chat.message`、`chat.action`、`reader.toolbar`、`reader.overlay`、`reader.sidebar`、`workspace.panel`、`task.status`。复用宿主清单、`plugin.json`、账号安装、不可变包与当前权限。内置实际注册含 `find-skills`、`skill-installer`、`create-skill`。创建个人技能和公开分发是两项产品动作 | 双包同时安装、各自授权、版本切换、撤销和卸载，检查另一插件仍可用，旧任务仍绑定原版本。未知组件、旧宿主、断网或重新鉴权失败应有明确状态。八个系统服务作为工程职责。是否对用户展示管理页、允许配置哪些项，由产品确认。公开投稿、审核、上架单独立项 |
| 5 · 质量与运维 | 每阶段就做权限、隐私和可观测性检查。用现有 task/session/snapshot、工具名/ref 和安装版本关联请求。主链 token/成本只展示提供商已报告或明示估算的项目。先复用 DevTools 和已有日志 | 区分业务通过、Trace 收集成功、设备通过。合成租户做回归。生产指标只记录必要元数据，对原始提示、私有正文、凭据和工具实参分别检查采集边界。确定保留期、访问范围、清理和计费口径后再选生产 exporter |

**本地与服务端的数据边界。** Flutter 的本地书库、文件及显示历史与服务端的快照、任务、已授权书源和索引分别持久化。登录账号下，部分文件和链接会由 `LearningMaterialPreparation` 准备为有到期时间的远程附件，本地 scope 跳过该流程。远程 Agent 读取本地资料需经过已有授权和已认证接口。未来增加“完全离线检索”或“所有记忆仅存本机”会影响断网、跨设备和模型输入，应单列产品决定。[资料准备](../../lib/services/learning_material_preparation.dart) · [书源索引与撤销](../../xiaoqi_harness/genkit_server/lib/src/progressive_book_service.dart)

**后台任务。** 首批沿用现有用户暂停、明确继续和进程中断后的处理。若产品要求关掉客户端后持续执行、服务重启后自动接手，先确定适用任务、用户取消权、截止时间与通知，再验证 worker 租约、崩溃对账和单次副作用。沿用任务记录与操作记录，避免在适配层复制 Genkit 执行历史。[原恢复设计](../diagnostics/2026-11-15-genkit-1.0-reuse-repair-plan.md)

**权限和供应链。** 包内容哈希用来核对归档身份，来源可信度、版本可用性和用户授权分别判断。桌面增量把 UI 授权绑定至账号的安装、版本及归档，敏感动作在服务端重新校验。脚本与 MCP 沿用现有执行器、任务范围与网络授权。验收时覆盖运行中撤权、跨包动作、超时后的清理和旧版本回滚。资料正文、技能说明、模型输出均不能给自身授予权限。供应商凭据只在服务端使用，涉及调用或构建路径变化时检查待分发包和响应日志。[受限执行器](../../xiaoqi_harness/genkit_server/lib/src/code_execution_service.dart) · [动作授权](../../xiaoqi_harness/genkit_server/lib/src/user_action_authorization.dart)

## 5. 本轮验证和发布边界

### 阶段 1 实施对应

| 需求 | 官方入口与已有数据 | 实施位置和状态归属 |
| --- | --- | --- |
| 压缩后仍可按引用重读 | Genkit Dart 1.0.2 的选中快照、`Message`/`ToolResponsePart` 和 `GenerateMiddleware.model`。书籍和附件已有服务器签发的 `material_evidence` | 仅在当前资料可读、版本匹配时向主 Agent 展示有界的引用目录。沿用 `read_task_material` 做精确回读，核对实际返回位置。引用是查找线索，权限由原书源或附件服务持有。取消和分支继续使用官方快照 |
| 控制实际模型请求大小 | 锁定 SDK 在 `generate.dart` 构建含工具声明的 `ModelRequest`。现有压缩 middleware 接受输入阈值，`genkit_openai` 将供应商 usage 映射到模型响应 | 在现有逐模型配置上预留输出、扣除请求开销，压缩后对最终视图再检查。辅助生成不递归摘要。预算估算只用于本次模型调用，不另存执行历史 |
| 点击出处回到原版本 | Flutter 已有 `AgentMaterialEvidence`、书源内容哈希和页章导航接口 | 修复书库导航中本地材料 ID 相同就跳过引用版本校验的问题。存在版本时同时核验可用的书源登记与磁盘文件 SHA-256，再打开原页或章节。旧记录沿用本地资料匹配。[客户端来源导航](../../lib/widgets/agent_material_navigation.dart) |

### 阶段 0 基线

| 工作区及复验 | 结果 | 能支持的结论 |
| --- | --- | --- |
| a402 服务端，`model_limits_test`、`reading_book_evidence_test`、`tool_execution_reconciliation_test`、`remote_agent_api_test` | 42 项通过 | 路由配置、来源筛选、回执与未知操作、真实本地 HTTP/SQLite 上的暂停、分支、审批。远程 Agent 测试使用可控的运行时替身 |
| a402 服务端，`progressive_book_service_test`、`reading_discussion_summaries_test` | 7 项通过 | 真实临时 SQLite/FTS5，覆盖中文查找、局部索引、撤权、失败恢复、同书授权版本、选中分支和删除。解析 worker 为替身 |
| a402 服务端，`book_search_agent_test` 的 `reading provides inline references` | 1 项通过 | 本地模型端点给出脚本化的工具请求，实际阅读 Agent 调用 `read_task_material`，生成含材料 ID、来源版本与页码的 `material_evidence`。该用例覆盖短对话 |
| a402 Flutter，`a2ui_task_recovery_test`、`book_source_import_anchor_test`、`reading_companion_evidence_test`、`companion_source_range_test` | 20 项通过 | 会话卡片与工具绑定、资料导入菜单锚点、来源持久化、唯一引文和原文范围。导入菜单锚点属于界面布局 |
| 桌面未提交版本，`reader_annotation_plan_test`、`skill_market_api_test` 的 `one host switches`、`ui_extension_slot_test` | 服务端 2 + 1 项、Flutter 7 项通过 | 批注计划限定选区，使用授权版本包内的技能。同一宿主的版本切换。插槽布局、账号切换、撤权和过期回调。版本切换用了本机批注源包和合成发布目录 |
| 本地压缩器与摘要替身 | 上文 5 个场景复现 | 检查实际送模视图和历史差异。真实模型的回答质量另验 |

定向测试可从 `xiaoqi_harness/genkit_server` 用 `dart test test/<名称>.dart` 复跑。Flutter 从根目录用 `./flutterw.cmd test --no-pub test/<名称>.dart`。扩展测试须在含该增量的工作区执行。当前缺双原包 HTTP 复验、真实模型长对话质量评测、Android/iOS 实机交互、Windows 整包及发布目标核验。附件中提到的两次真实模型批注属于原报告证据。

### 阶段 1 实现与验收

普通资料工具返回的 `sources` 与完整工具结果保存在所选分支的 Genkit 消息中。全文解读只在快照的 `custom.material_evidence` 中留下回执。服务端在继续这类快照时给对应答复标记其官方快照 ID，使后续轮次可在当前工作范围内找到原回执。读取历史引用时先校验当前资料、所有者及来源版本，读完再次校验实际来源 ID。PDF 使用原页，EPUB 使用章节，转换过的 PDF 将原页映射回解析单元。没有精确位置的文件引用只承诺到文件级。没有可核验版本的历史引用仍可通过原有资料检索取得新回执。[来源目录](../../xiaoqi_harness/genkit_server/lib/src/material_source_context.dart) · [资料读取](../../xiaoqi_harness/genkit_server/lib/src/agent_runtime.dart)

送模目录最多 24 项，不含正文。显式引用还可查当前分支保存的工具回执，全文解读回查最近 24 个有标记的来源快照。服务端继续读取旧格式所选快照中的回执。更早版本已经走过多个后续回合、且当前快照和工具历史均已失去来源身份的全文解读，可以从原解读快照继续。[HTTP 回归](../../xiaoqi_harness/genkit_server/test/book_search_agent_test.dart)

预算使用实际模型请求中的消息、工具定义、图片、资料和输出预留计算，调用后仅记录估算与供应商返回的用量数字。估算按路由进行，支持当前回合内的用量校准。历史压缩和快照仍由既有组件管理。当前消息单独超限时保留原输入，提示分段或缩小资料范围。用例覆盖摘要失败、供应商拒绝、取消，以及读取失败快照后重试。[预算实现](../../xiaoqi_harness/genkit_server/lib/src/agent_context_budget.dart) · [预算回归](../../xiaoqi_harness/genkit_server/test/agent_context_budget_test.dart)

| 本地验收 | 已核实的行为 |
| --- | --- |
| 可控模型、实际 HTTP/Genkit/SQLite 和官方压缩器 | 修复前，长对话摘要漏掉早期来源 ID。修复后从同一分支按 ID 重读原版本第 21 页。旁支、换版、撤权、过期覆盖拒绝路径。全文解读旧快照跨过一个无回执的普通回合后仍可读回相同 SHA-256 的原文 |
| 真实 DeepSeek 与隔离合成账号 | 首轮模型按主题检索合成 PDF。加入 16 条合成长历史并实际触发摘要后，追问中没有书页、关键词或 ID。模型自行用原 `material_id` 和 `source_id` 回读，回复含原文和第 21 页。最终候选首读和追问各 3 次模型调用，其中 1 次用于摘要。填充使用空白以控制实际 token 成本。诊断 Flow 沿用正式鉴权端点，Trace 为 `a2f8f6c953e3c805abfb8a10a372995d` |
| Genkit 停止、提问与分支 | 实际模型回合停止后沿原任务恢复，恢复快照指向停止快照。回答 `ask_user` 使用原工具 ref。由同一父快照创建的两条分支产生独立快照。副作用的复用和未知结果对账使用现有操作记录回归 |

服务端运行 11 份测试文件，共 115 项通过，服务端全包 `dart analyze` 通过。按客户端实际发送的工作范围重跑 10 项引用、分支和恢复回归，全部通过。最终源码的隔离模型测试采到 12 次有供应商用量的返回。普通短聊调用一次，估算输入 14,099，供应商报告输入 8,168、输出 3。取消的调用没有返回 usage，费用无法据此确定。停止与恢复 Flow 分别为 `fbd467fc97933b5140e71d21b8eafddd` 和 `bc585a2921b9fc03c5f096107e22671f`，提问中断与答复 Flow 为 `4221b463169138d636f1a4cad2328371`。负载由合成资料构成，原始 Trace 保存在本地私有目录。

Flutter 六组测试共 35 项通过，包括来源持久化、卡片恢复、引用点击、资料准备和伴读整页导航。新增用例实际点开双章 EPUB 的第二章并核对原文，随后分别换用不相符的引用版本、替换磁盘上的文件，两次均拒绝打开。该用例在修复前可复现错版打开。整页回归在入场时测量随页面移动的输入区域，再从“市场”的“官方内置”打开知识库。客户端涉及的两个 Dart 文件静态分析通过。[客户端版本核对](../../lib/widgets/agent_material_navigation.dart) · [伴读导航回归](../../test/reading_companion_navigation_test.dart)

改动保留在本地分支 `codex/pi-agent-phase1`，接口契约仍为 54，无数据库迁移。回滚服务代码后可沿用原有快照格式。生产发布预检要求干净且已推送的 `main`，本次功能分支未进入部署。真机尚未验证。发布时需补验已分发客户端与候选服务器、新客户端与回滚服务器两个组合。阶段 2 以后按第 4 节推进。[发布验证规则](../architecture/release-flow-validation-2026-11-05.md) · [部署入口](../../xiaoqi_harness/deploy/README.docker.md)
