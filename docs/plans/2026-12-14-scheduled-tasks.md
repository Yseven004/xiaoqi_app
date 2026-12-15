# π 定时任务实现与验收记录

2026-12-14，按《π 工具创作、市场、定时任务与笔记需求》实施。开发和内测阶段不增加模型调用次数和费用上限。任务正文按账号保存在接收设备，默认不向云端登记纯报告。明确授权同步的资料和外部操作安排单独管理。

## 已核对的接入依据

客户端与服务端的 pubspec.lock 和已解析源码都为 Genkit Dart 1.0.2。先核对项目 2026-11-15 Genkit 修复计划及现行 API。

|需求|官方 API 和版本源码|已有接入及判断|待补能力与状态归属|
|---|---|---|---|
|到时生成报告|genkit 1.0.2 lib/src/experimental/agent_veneer.dart 的 defineAgent，lib/src/ai/agents/agent_core.dart 的 chat/send，session.dart 的可选 SessionStore|普通聊天的 CloudSessionStore 保持不动，定时报告用独立的一次临时会话，沿用现有 deepSeek 配置，不接持久会话|设备保存结果和阅读状态。服务端不持久化正文、模型消息和工具返回内容，用户主动追问才走已有聊天|
|复用在用工具|genkit 1.0.2 defineTool、schemantic，genkit_mcp 1.0.2 lib/src/client/mcp_client.dart 的 listTools/callTool|沿用 SelectedSkills 按本次生效的版本解析指令，McpConnectionService 重读授权与工具定义，ToolExecution.authorizedExternal 保证外部调用留存状态和散列|调用前检查账号、连接、参数和任务授权，用户未授权时不执行。版本变更不会自动扩大目标或权限|
|个人内部 MCP 定时计算|genkit 1.0.2 defineTool，genkit_mcp 1.0.2 lib/src/server/mcp_server.dart 的 handleRequest、tools/list 和 tools/call，现有 PersonalToolService.apply|现有 InternalMcp.sandbox 经 DockerCodeExecutionService.execute 会强制写入 result.json，不能用于本机报告。选择 InternalMcp.scheduled 专用断网计算。只暴露本次绑定工具的 input，固定 run、id、版本和 save=false，不读取操作包装技能当提示词|经认证的账号需启用「创建工具」，当前工具仍在安装和启用状态，执行前后均校验。没有配置专用执行环境时目录排除，历史任务、旧客户端或手工传入的选择返回明确原因。模型没有成功调用时不交付结果和外部操作|
|调度与恢复|Flutter 3.47.5 WidgetsBindingObserver、Dart Timer、sqflite 2.4.2+1|普通聊天的继续、工具中断与重新生成路径不改。设备用账号目录独立数据库。外部操作使用既有服务端周期检查和 CloudStore|本机只补最近一次到期，唯一任务期次防重，授权任务由服务端调度并保留状态。暂停不删除历史。撤权本地即停，断网显式标明待联网，服务端收到后清除该授权的材料|
|确认创建|Flutter 当前聊天输入区和自定义弹窗|共用一个创建入口和授权检查，不为普通对话增加分类模型调用|用户确认后才登记或同步。点击页面空处或按钮保留输入并失焦，空输入收键盘失焦|
|本机归档图片、文件|[MCP 2025-11-25 工具返回](https://modelcontextprotocol.io/specification/2025-11-25/server/tools)，genkit_mcp 1.0.2 的 callTool，FilePicker 13.1.0 的 saveFile|复用现有 McpToolResultAdapter，新增收取内联产物的回调，本次请求通过响应直接交给发起设备，无中转文件或下载服务。模型只接收文本和产物信息|只读工具返回的内嵌图片、文件、文本资源由本机数据库按期分块保存和按需导出。未知下载链接不自动访问。按本次响应合计 8 MiB 做内存保护，超出提示缩小查询范围|
|用户要求定时生图|现行 agent_runtime.dart 的直接生图分支、TurnContract.forDirectAgentTurn、ImageService.generate|用户必须手动选择图片并确认授权。复用相同图像服务、供应商、用户输入和参数校验，按直接生图流程生成一张图片。通过本次响应内联保存到本机|授权记录仅存设置摘要和已申请的期次，未知结果不重复生成。不接入外部写入、笔记本或模型代选参考资料。普通聊天现有图片落盘和重试逻辑保持不变|
|不将定时任务正文写入追踪|genkit 1.0.2 的 genkit_class.dart、src/o11y/instrumentation.dart|isDevEnv 设为 false 不会主动启用追踪，但同一 isolate 的其他实例可注册全局追踪器。锁定版仅在内部源码提供 isInstrumentedBy 查询，全局关闭会干扰普通会话|已有跟踪器的调试实例拒绝调度推理，使用独立无跟踪后端验证。升级后优先采用公开的按请求关闭跟踪接口|

## 参考和取舍

- [Flutter 离线优先设计](https://docs.flutter.dev/app-architecture/design-patterns/offline-first)和[应用生命周期](https://api.flutter.dev/flutter/dart-ui/AppLifecycleState.html)说明系统可能直接结束应用。设备在线时调度，回前台核对期次。
- [sqflite 源码](https://github.com/tekartik/sqflite)与[锁定发布包](https://pub.dev/packages/sqflite/versions/2.4.2%2B1)，2.4.2+1，发布包 LICENSE 为 BSD-2-Clause，复用项目现有依赖和事务。
- 2026-12-14 查阅 [OpenAI 定时任务](https://developers.openai.com/codex/app/automations/)和 [Claude Code 定时任务](https://code.claude.com/docs/en/scheduled-tasks)，仅参考任务创建、设备在线条件与可暂停的交互。π 将收到的报告留在本机，不打开额外聊天，不推送。
- 旧客户端不依赖新增接口。服务端回滚后保留设备侧历史和编辑内容，提示服务暂不可用。恢复时先处理撤权。云端登记仅含获批配置、源资料和状态，诊断不输出凭据、正文或输入。

## 验收清单

- 设备侧覆盖日期边界、停用及重启、遗漏多期、离线恢复、重复触发、授权与撤销、过滤、搜索、独立历史及蓝点。
- 服务端用隔离 SQLite、受控模型和连接器检查租户隔离、无正文持久化、未知结果不重发、授权变更和撤回竞争。
- 联网真实模型、飞书授权、设备断网杀进程、同状态视觉与客户端/回滚服务兼容需分别验收。

## 2026-12-14 本地验证

- `flutterw.cmd test --no-pub test/scheduled_tasks_test.dart` 通过 11 项。包含聊天示例时间解析、周末/跨天、离线多期合并、同一期防重、重开数据库、跨账号、晚到响应、首次同步、拒绝授权、图片授权、文件分块与校验、报告摘录、360 dp 窄屏筛选和取消。定时模块、侧栏和对应测试的静态分析通过。
- 服务端在临时包中复用当前源码目录、锁文件和 SDK，用隔离账号及 SQLite 运行 `scheduled_tasks_test.dart`、`image_service_test.dart`、`capability_chain_test.dart`，合计 32 项通过。16 项定时用例含真实 Shelf 路由的契约版本和设备认证、同租户不同账号隔离、无设备请求时的外部操作、首次同步前等待、撤权竞争、未确认结果不重发、账号并发、附件不上云。Genkit 使用本机模型替身，验证本次技能版本切换、撤销和停用。MCP 客户端连接本地合成工具，图片服务使用模拟 HTTP 响应。定时模块、图片和 MCP 结果适配器静态分析通过。
- 内部 MCP 单独核对无专用执行环境、账号停用、无授权的包装技能、模型未调用工具、伪造其他工具标识时的拒绝路径。真实 Genkit 工具循环通过 InternalMcp.invoke 调用固定测试计算，运行中更新为三倍计算时本期仍用旧版，下一期才使用新版。验证未产生任务、响应或报告的云端副本。此测试在计算边界注入模拟函数，未接触真实 Docker 服务。
- 普通聊天继续使用既有会话。只在用户主动追问时建立本机期次关联，首问及后续相关问题通过现有 DeviceMemoryContext 提供最多三段短摘录用于推理，不同步原报告和附件。独立报告没有聊天分支和暂停后恢复生成的语义，编辑或撤销会使旧响应失效。
- 本机调度限前台，使用用户确认时的固定时区偏移。文件资料支持 UTF-8 的 txt、md、csv、json 所选副本，笔记本在前台定期同步，到期使用最近一次成功同步的内容。已批准的外部操作由服务端独立执行，设备只接收状态。只有宿主明确声明允许正文替换的字段可以使用本期报告。操作范围或连接变化须重新授权。
- 未连接可热重载的 Flutter 进程。App 真机、系统文件选择/导出、用户真实账号、飞书及真实模型服务、安装包和发布环境仍需独立验收。

## 客户端交互更新
沿用 Flutter 3.47.5 [菜单](https://api.flutter.dev/flutter/material/showMenu.html)及项目的学习空间图标和按压主题。复用 [share_plus 13.3.1](https://github.com/fluttercommunity/plus_plugins/tree/main/packages/share_plus/share_plus)（BSD-3-Clause，系统分享和 iPad 锚点）、[pdf 3.13.1](https://github.com/DavBfr/dart_pdf/tree/master/pdf)（Apache-2.0，沿用应用内中文字体与分页）。不新增依赖。按用户选择导出或保存正文，附件仍单独保存。追问只在用户发送后使用原有报告关联和摘录。
手动重新生成复用 run，仅允许文字报告，确认后使用当前有效配置和对应期次。旧版、撤权、已取消、对外操作及生图不得绕过授权或重放。失败保留原报告。成功在本机事务内替换该期报告和附件，清除聊天关联，不修改调度游标。回滚客户端无需迁移旧表。验收包括无数据、手动替换失败、过期响应、手机与平板布局、导出取消和账号隔离。

### 本轮客户端核验
- flutterw.cmd analyze --no-pub lib/features/scheduled_tasks test/scheduled_tasks_test.dart 通过。scheduled_tasks_test.dart 和 agent_result_card_test.dart 共 18 项通过，含本机重新生成、重复点击、取消后的迟到结果、中文 PDF 表格生成和菜单按压态。
- 在开发阶段生成 700 × 1120 测试渲染图。已查看列表、空状态、新建、任务菜单、取消确认、报告操作和追问。主界面最近结果副标题显示期次和执行状态，未加载报告正文预览。
- 当前 Flutter 进程热重载成功。用户真机验收未执行，系统保存、系统分享、真实笔记本写入和联网追问未在设备验证。本轮仅改 Flutter 客户端，复用现有 run 和聊天摘录路径，无服务端改动。

### 录屏修复对照（12 月 14 日）
以用户确认的定时任务列表、睡眠 π、六张双屏稿和最终银灰白稿为准。录屏一 00:08、00:17 的菜单过窄，00:42 时间另弹钟盘，00:58 资料没有选择页，01:15 高级设置错误地堆在主表单，01:43 详情缺少开关、时钟和历史搜索。录屏二 00:17 取消最后一个任务后被本地取消记录挡住空状态。
- 仅调整客户端。保留取消标记供撤权重试和历史关联使用，不再提供取消记录列表。按未取消的任务判断空状态，历史结果独立可达。删除本机存储说明，保留授权范围、失败和撤权未完成时的必要反馈。
- 使用 Flutter 3.47.5 [框架源码](https://github.com/flutter/flutter/tree/3.47.5/packages/flutter/lib/src)（BSD-3-Clause）和 [showMenu](https://api.flutter.dev/flutter/material/showMenu.html)、[滚轮选择器](https://api.flutter.dev/flutter/cupertino/CupertinoPicker-class.html) 的定位、滚动和无障碍实现。复用学习空间图标、笔记本封面和 PiPressTheme。资料和高级设置在同一弹窗内切换，按确认范围保存，不新增服务端请求类型。
- 列表仅读取有限的开头文字作为标题与摘要，搜索使用本机参数化查询，不向外发送结果。旧表不迁移，回滚恢复旧版视图。开发中以手机和平板尺寸的本地 Flutter 测试验证，真机由用户验收。

### 录屏修复后的核验
- 定时任务首页、详情、筛选、任务菜单、灰白编辑弹窗、时间滚轮、资料选择和授权、历史搜索与报告操作已调整。取消任务保留本地撤权状态和往期报告。保存到笔记及重新生成沿用同一套弹窗控件。
- `./flutterw.cmd analyze --no-pub lib/features/scheduled_tasks test/scheduled_tasks_test.dart` 通过。运行 `./flutterw.cmd test --no-pub test/scheduled_tasks_test.dart test/agent_result_card_test.dart --reporter expanded`，24 项通过。包含取消最后一个任务（有、无报告）、重开后历史搜索、未确认授权、失败重试、窄屏焦点和返回保留输入。测试中使用隔离数据库、模拟请求和示例笔记本，未调用真实外部服务。
- 本地检查 768 × 1024 平板和 390 × 844 手机各 18 个 Flutter 渲染状态。首轮发现测试字体回退和封面载入时序问题，确认图中文字、时分滚轮、封面正常。另测 320 × 640 放大字体及键盘收起。渲染图不含系统状态栏。调试进程已热重载。
- 录屏中「当前服务暂不支持定时任务」对应客户端收到定时任务接口的 HTTP 404。已提供失败重试，未修改或部署服务端，真实联网授权、系统选文件、导出分享和设备效果仍需在相应环境核验。真机未执行验证，待用户真机验证。

### 平板反馈与动效调整
录屏 00:00–00:03 主表单与资料页多次切换，00:08 切到文件时卡片高度骤变。收紧定时任务页及弹窗字号、图标和留白，保留触控范围和系统字体缩放。空状态改用自带 PiMascot 的睡眠动效，旁边加双铃闹钟。暂停和减少动态效果沿用现有播放器。

- 根据项目锁定的 [Flutter 3.47.5](https://github.com/flutter/flutter/tree/3.47.5/packages/flutter/lib/src)（BSD-3-Clause），复用 [showGeneralDialog](https://api.flutter.dev/flutter/widgets/showGeneralDialog.html) 和聊天选择文件来源的 150 ms 整卡淡入缩放。替换默认弹出菜单的尺寸展开。用 [AnimatedSwitcher](https://api.flutter.dev/flutter/widgets/AnimatedSwitcher-class.html) 和 [AnimatedSize](https://api.flutter.dev/flutter/widgets/AnimatedSize-class.html) 保持同一层玻璃背景，切换时平滑调整内容和高度，资料切换预留稳定区域。无新增依赖。
- 去掉时区选项。新建和聊天草稿使用北京时间。旧任务按实际执行时刻换算显示，保留已有协议、授权和调度记录。验证跨天、每周和工作日的显示，避免仅改说明就改了执行时间。无需数据迁移，可回退客户端。
- 2026-12-15 按截图调整「使用资料 → 文本文件」。复用市场导入虚线资源，空列表整区选文件，有文件才出现搜索与继续添加。以完整的已选文件集合判断空状态，搜索未命中保留输入。选文件不触发同步，沿用原来的明确授权和文件校验。

### 发布审查

同批到期的授权操作 → 延用 Genkit 1.0.2 的 Agent 和 CancellationController，调度入口仍为 API 租约时钟调用的 ScheduledTaskService.tick。原先每页最多 30 条，遇到四个并行任务会跳过剩余行，同一账号也会漏掉第二个到期任务。改为在同一页分批处理，等待后重读当前记录，跳过已撤销的授权。仍由 CloudStore 的原有领取记录及 ToolExecution 控制重复提交，不新增执行历史或改变协议。验证跨页、多账号、同账号串行和等待时撤权。
- 筛选、任务和报告操作、重复、生成内容、思考强度的菜单均已缩窄，保留 48 dp 的点击范围。核对 768 × 1024 和 390 × 844 的 Flutter 渲染图。修复首个文件添加后手机卡片增高 4 dp 的问题。测试包括文件选择器模拟取消、重试、搜索、继续添加、移除、快速切换和 320 × 640 放大文字。相关测试 34 项通过，静态分析无问题，调试热重载成功。系统文件选择器与设备操作体验未执行验证，待用户真机验证。
