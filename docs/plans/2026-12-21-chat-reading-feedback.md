# 学习空间和伴读问答的阅读与笔记反馈

2026-12-21，用户确认动图与两端排版后授权本地实现。长对话打开侧栏的停顿同时处理。追加范围为 Agent 系统组件的客户端文档和分享网页，移除专用字体及子集构建工具。按后续要求检查后提交推送，暂不部署服务器。

摘录只在本次确实新增内容时显示成功。操作重放和内容重复都不重复提示。同一条摘录的撤销完成前忽略连续点击。

1. 在长会话里点击或滑开侧栏，保留正文、已选分支、滚动位置、焦点规则和原有列表数据。用长回复记录重建次数，检查动画中是否重新排版正文，单独记录真机帧耗时。
2. 两个问答页共用无衬线正文，字号 16、行高 1.65，保留加粗层次。书籍原文、笔记字体和问候语不变。选区覆盖列表数字、句点、项目符号及正文，复制、注释、摘录共用同一选区。
3. 普通摘录和 AI 写入时，原笔记本外圈暖色光晕旋转。保存成功后原位换绿勾，1 秒后还原。去掉底部成功弹窗，保留上次摘录的撤销能力、失败重试和读屏反馈。取消、只读、未保存时不打勾。减少动效时光晕静止。
4. 文档正文、标题和图示跟随系统无衬线字体。分享网页只刷新样式缓存，保留文章版本号、链接和原有阅读位置。卸载文档专用 OTF，不动原文阅读、批注和手写笔记所用字体。检查 19 篇文档、窄屏与宽屏，以及删除字体资源后的构建清单。

## 依赖与职责

|需求|现有接口与依据|调整及状态归属|
|---|---|---|
|侧栏展示|[Flutter 3.47.5 Drawer](https://github.com/flutter/flutter/blob/3.47.5/packages/flutter/lib/src/material/drawer.dart)，BSD-3-Clause，参考 [构建开销](https://docs.flutter.dev/perf/best-practices) 和 [AnimatedBuilder.child](https://api.flutter.dev/flutter/widgets/AnimatedBuilder-class.html)|沿用 ReadingSidebarHost。动画只更新外层，历史仍由 AiConversationHistoryService 管理。|
|选择与字形|[gpt_markdown 1.3.0](https://pub.dev/packages/gpt_markdown/versions/1.3.0)，BSD-3-Clause。锁定源码 shared_render.dart 和 custom_widgets/unordered_ordered_list.dart 用画布单画序号。|沿用 [SelectionArea](https://api.flutter.dev/flutter/material/SelectionArea-class.html)，复用 orderedListBuilder / unOrderedListBuilder 补充可选择文字，不改 Markdown 源。|
|笔记回执|[Genkit Dart 1.0.2](https://pub.dev/packages/genkit/versions/1.0.2)，Apache-2.0，两端锁文件相同。src/ai/agents/agent_core.dart 中 AgentInterrupt.respond 沿用 name、ref。现有 runConversationNoteAction、应用摘录操作、LearningNotesService.accept 和 captureSelection 执行并保存。|Flutter 只投影本次操作的写入和完成状态。工具调用及确认、权限、账号、会话、恢复、分支、存储均沿用原链路。图标不推断执行结果，不新增模型步骤、服务或任务历史。|

参考 [OpenAI 工具调用](https://developers.openai.com/api/docs/guides/function-calling) 和 [Anthropic 工具使用](https://platform.claude.com/docs/en/agents-and-tools/tool-use/overview) 对请求与结果的区分。以上仅参考既有实现与公开接口，不引入新依赖或复用外部源码。风险包括旧选区偏移、异步回执跨会话、侧栏开启首帧开销。用真实布局的组件测试和历史回归检查。回滚只需还原这批展示和性能改动，无数据迁移。

## 本地实现和验收

- 学习空间和伴读共用横向平移的前景层。保留圆角、抬起阴影、侧栏菜单缩放和原有手势。会话行按视口构建，同一条不可变会话记录可复用选中分支，切换分支仍生成新记录。
- 手动摘录的撤销入口位于同一会话的笔记面板，沿用数据库对账号、任务、笔记版本和权限的检查。只在内存中保留最后一次可撤销的摘录。AI 写入以设备保存结果为准，读笔记、请求授权、仅生成草稿、暂停和失败不会报成功。
- 选区保留 Flutter 的原始偏移。复制和摘录时，根据实际渲染出的列表项边界补回换行，保留重复文字的定位和原始批注。书籍原文、问候语及手写笔记仍使用原有字体。
- 客户端本地回归覆盖 24 个测试文件，241 项通过。模拟 160 条历史时，首屏构建的会话行由两端各 160 条降为学习空间 6 条、伴读 8 条。40 轮问答、末条含 50 段的组件测试中，侧栏展开期间回答和选区没有重建。行数与重建次数不能代表真机帧耗时。
- 客户端静态分析无错误和警告，62 条提示均位于本次未改动的行。组件测试覆盖光晕、1 秒复位、取消、换账号、减少动效、摘录与撤销、选区、回复暂停与恢复、历史版本和文档阅读。隔离的 Flutter 测试实例热重载成功。对照合成内容截图检查了书本、光晕、对勾和列表选取。测试字体只能近似系统设备字形。
- 本地服务端文档测试和静态分析通过。回环地址下的浏览器检查覆盖 390 和 1280 像素宽、各 19 篇文章与 62 个章节。目录均可定位，未产生字体请求和横向溢出。文章标识、深链接和阅读进度键不变。
- 提交前合并复跑笔记与问答回归，34 个客户端测试文件共 341 项通过，包括重复摘录回执和连续点击撤销。服务端文档测试与静态分析通过。
- 按用户最新指示暂缓部署，线上分享页未变化。未执行真实账号的远程写入、手机和平板交互、实际帧耗时或生产环境验收。真机部分未执行验证，待用户真机验证。
