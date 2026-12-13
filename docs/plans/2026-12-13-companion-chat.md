# 伴读问答共用聊天界面

12 月 13 日确认直接实现，跳过原型。阅读者可以不离开当前书籍，发图、调用工具、比较笔记和其他书，再从引用回原文。单行输入框保留「＋ → 文件、工具、资料」，不放常驻工具栏。笔记在问答页右上角、侧栏左边，打开当前书和任务。保留原文阅读、选段、快捷解释、历史、阅读位置和原始会话归属。补充确认，两个侧栏按阅读任务共用会话。首页点书名沿用切换任务，点右箭头展开。伴读可在原界面打开同一任务的普通会话。切换界面不复制历史或更换 Agent 会话类型，搜索、选择、重命名、删除和已读状态使用同一会话 ID。

## 范围与资料边界

工具和资料用首页浮层及插入规则，打开时收起一级菜单。历史和实时回复复用同一列表、消息、图片查看器、文件、结果、操作与版本控件。书中引文交回阅读器定位。主动选中的知识库与笔记按账号解析，同账号其他会话附件也可按需查找。沿用系统选择器、取消语义和笔记视频抽帧，不自动扫描设备。引用不绑定任务，不把参考书改为正在读的书。混合资料的回答不能进入纯书籍摘要。

## 依据和能力映射

2026-12-13 核对 [Flutter 3.38 参考版本](https://github.com/flutter/flutter/releases/tag/3.38.0)（BSD-3-Clause）、[UI 分层](https://docs.flutter.dev/app-architecture/case-study/ui-layer) 与 [OverlayPortal](https://api.flutter.dev/flutter/widgets/OverlayPortal-class.html)，借鉴状态与展示分工、弹窗定位，沿用本项目 Flutter 3.47.5。核对 [Genkit Dart](https://github.com/genkit-ai/genkit-dart) 及 [1.0.2](https://pub.dev/packages/genkit/versions/1.0.2)（Apache-2.0）。两端 pubspec.lock 和 package_config 都指向 1.0.2，实际实现以本机两份 lib/src 为准。未复制外部源码。

|需求|SDK 源码与接入点|缺口与状态归属|
|---|---|---|
|共用消息与引用|types.g.dart Message.content / metadata，HomePage 的 xiaoqi_agent_turn.materials 和会话历史|SDK 不管理本机资料和阅读定位。复用 ComposerReferences 和阅读服务，书籍、原文位置由阅读器持有，草稿和渲染由客户端聊天模块持有|
|列出与读取文件|ai/agents/agent_core.dart AgentInterrupt.respond 和 restart，agent_runtime 的 list_task_files、read_task_material|开放伴读已有中断路径，列表用 respond，读取用 restart。ConversationFileLookup 持有本次本机授权，服务端核对账号、文件与会话。插件子调用和受委派阅读仍受限|
|停止、继续、改写分支|experimental_types.g.dart AgentInit.sessionId / snapshotId、ai/agents/session.dart SessionStore|沿用服务端快照和用户选中分支。中止后沿用恢复请求，不假设流式半句是快照，不重发资料。无新模型阶段、执行历史或工具标识|
|提问和结果卡|genkit_a2ui 0.5.0 的 a2ui_middleware.dart 发 v0.9，客户端 a2ui_core 0.7.0 MessageProcessor 和 a2ui_flutter 0.3.0 A2uiSurface|沿用现有交互和渲染，补足伴读的原文出处跳转|

## 验收与回退

检查手机和平板、明暗色、焦点与返回、编辑取消、纯图片和历史重开、资料标签、跨书出处、无效资料、异账号、选择器取消、停止恢复和分支。检查同一滚动控制器只挂载一次，非当前会话不标已读。用隔离数据、模拟模型和官方 Agent API 验证，分开记录真机与线上结果。无新依赖、数据迁移或新必填参数。保留合约 54，旧客户端不声明文件检索仍按原行为。回退到上一个服务版本时原有书籍问答可用，新客户端的扩展检索需要新服务。生产走既有检查、构建和部署脚本。

补充核对发现，伴读会拒绝工具面板里已选的内置技能。沿用 agent_runtime.dart 的 scopeRequirements、内置技能目录、授权与官方 use_skill 中间件，伴读只开放明确选中且启用的内置技能和对应工具，继续检查工作区权限与操作授权。用模拟模型从伴读接口验证创建技能和持久化回执。附件下载用例补齐创建任务时的设备归属，保留无归属访问被拒断言。

## 实现复核

- 首页和伴读由 HomePage 构建同一个消息列表。阅读器只补充书籍标题、原文按钮、笔记入口、选段和出处定位。紧凑输入框复用标签控制器、附件预览、工具与资料选择和发送处理。弹窗仍然只有一个滚动区域，搜索和返回保留草稿。
- 测试库中建立同一任务的两条会话和一本书下未关联任务的独立会话。检查展开、切换、图片、插入资料、返回恢复原草稿。平板尺寸下核对首页展开、伴读历史和工具弹窗。调试机曾因热重载丢失旧菜单状态，保留原状态类名并热重启后，确认首页三个入口和输入框正常，未再报告运行错误。
- remote_agent_api_test 覆盖停止后从原检查点恢复、重新生成和分支权限隔离。agent_capability_chat_api_test 中普通和伴读路由分别从同一会话的中断继续，核对 list_task_files、read_task_material 名称和已授权文件的内容，并检查伴读创建技能回执。测试使用模拟模型，未代替真实账号、真机发图、系统选取文件和在线跨资料问答验收。
