# π 理解选择、执行和交付

2026-12-19，已确认开发。依据两段录屏和四张图。学习空间用户选技能后只需补充目标。明确任务直接做，歧义会改变结果才追问一件事。停止、失败和跨分支都不能沿用未确认的写入。只改变个人资源，不代用户公开发布。

## 能力映射和状态归属

| 需求 | 现有契约及实现 | 本次缺口和验收 |
| --- | --- | --- |
| 标签和追问 | Flutter 草稿、会话消息和 Genkit AgentSnapshot（genkit 1.0.2，ai/agents/agent_core.dart 425） | 保存成功清除本次技能和工具，保留资料和新输入。纯标签禁用执行，取相关上下文。追问用当前分支，不增加选择存储。 |
| 按需消歧 | 两端 genkit 1.0.2 的 genkit_class.dart 175 defineTool、ai/generate.dart 648–754 官方循环，intent_router 已有分类 | resolve_intent 只读，利用历史和已绑定对象，复用可信分类，失败不写。对比偏好 D、明确换 D、别换、为什么没换、两组 D。恢复、分支、授权仍由宿主控制。 |
| 网页截图 | middleware 1.0.2 skills_middleware.dart 140–215 按需读取技能，现有网页文字工具、任务沙箱、文件服务 | 通过 Playwright 截真实公开网页，受技能开关、隔离、网络范围、超时和取消约束。验证拒绝内网、登录、空白及生图关闭时返回图片。 |
| 工具落点及图标 | 个人技能和插件登记、管理及外观同步，任务文件授权、版本与写入记录 | 先查重，区分一次、保存、启用及更新。默认讲用途和用法。可编辑个人条目仅使用确定的原图，防跨账号、过期写，回读、可撤销。未开放的操作说明具体边界。 |
| 文件与卡片 | 现有文件服务、查看器、媒体描边。genkit_a2ui 0.5.0 协议 v0.9，a2ui_core 0.7、a2ui_flutter 0.3 的 MessageProcessor / A2uiSurface | 保留原文件、历史和下载，安全 SVG 优先看图，失败提示，代码按需查看。下载与展开保留操作去胶囊。无附件时注释置顶，图片、PDF 等附件旁的注释保留原来的底对齐。 |

## 参考与取舍

2026-12-19 核对。[Genkit](https://github.com/genkit-ai/genkit) Apache-2.0，直接沿用[锁定的 Dart SDK](https://pub.dev/packages/genkit/versions/1.0.2)。[OpenAI 函数调用](https://developers.openai.com/api/docs/guides/function-calling)、[评测](https://developers.openai.com/api/docs/guides/evaluation-best-practices)、[Anthropic 上下文](https://www.anthropic.com/research/effective-context-engineering-for-ai-agents)、[工具定义](https://platform.claude.com/docs/en/agents-and-tools/tool-use/define-tools)、[Rasa 对话理解](https://rasa.com/docs/learn/concepts/calm) 只参考宿主提供已知输入、意图与执行分离、按需载入、成对评测。保留确定性安全校验，避免每轮额外调用。

[Playwright](https://github.com/microsoft/playwright/tree/v1.58.2) 1.58.2 Apache-2.0，直接用于[截图](https://playwright.dev/docs/screenshots)和[隔离上下文](https://playwright.dev/docs/browser-contexts)。[Playwright 标识](https://github.com/microsoft/playwright.dev/blob/main/static/img/playwright-logo.svg) 原作者 Microsoft，来源库 CC BY 4.0，原样标识使用的技术，公开分发前核对[商标要求](https://www.microsoft.com/en-us/legal/intellectualproperty/trademarks)。参考 [SVG 图片约束](https://developer.mozilla.org/en-US/docs/Web/SVG/Guides/SVG_as_an_image) 和[授权检查](https://cheatsheetseries.owasp.org/cheatsheets/Authorization_Cheat_Sheet.html)。

## 验证与回退

沿用契约 54，无全量迁移。旧客户端仍可用文件链接，旧服务端不提供新动作。浏览器增加镜像和内存成本，按任务限时、限资源，失败说明原因，不伪造截图。用户中止或断网按已有任务状态恢复，结果不明先读回。只记录可观察的调用与状态，避免凭据和私有输入进入日志。可关闭截图技能，服务端按现有发布流程回退到唯一恢复点。检查自动化、隔离 Flow、旧文件、授权、重试、视觉、真机、发布分别记录。

### 本地验收记录

- 服务端提交 `946a991`。相关 Dart 测试 217 项通过，干净目录另跑 70 项重叠用例。沙箱 Python 测试 102 项、浏览器测试 2 项、发布组件指纹检查 3 项通过。图标用例涵盖读取选中 SVG 原件、替换、回读、撤销及过期写入保护。个人条目变更不会公开发布。
- 隔离的 Genkit 业务 Flow 中，问早、单发「创建工具」和单发「网页截图」均未调用工具。只发「网页截图」追问网址，在分支补网址后调用了截图。两组 D 的场景里说「那就刚才那个吧，还是之前说的那版」时，模型自主调用 `resolve_intent` 后用 `ask_user` 追问。请求先看书摘复习示例时没有保存，问怎么用时没有触发工具。取消后的原任务可继续。以上为有限对话样本，不能据此推断总体识别率。
- 本机 Playwright 对真实公开网页成功截图。受控动态页面实测首屏、整页、区域、登录、空白和非只读请求。开发机没有 Docker，隔离 Flow 在截图执行阶段走失败提示，用户账号和手机收图需另验。
- Flutter 相关 7 个测试文件共 118 项通过。改动文件静态分析未报错误或警告，仍有提示级建议。Flutter 组件同状态对照覆盖无附件、带图、PDF、A2UI 按钮和静态 SVG。12 月 19 日按最新标注意见保留 PDF 旁原有底对齐。用同一测试场景重渲染后，812 × 840 图上变化仅限右侧 PDF 旁注释位置。未打包、未执行手机真机验收。

### 12 月 20 日发布复核与补测

- [构建与验证](https://github.com/Yseven004/xiaoqi_app/actions/runs/50503297238)通过。发布 `20261219-231146-946a991` 已于 12 月 19 日完成，契约 54。发布时云端 HTTPS 返回 200，次日本机公网复查为 ok。服务健康，数据校验通过，保留一个可用恢复点。未重复发布。
- 用独立测试任务经线上执行器截取 Playwright 官网首屏，返回一个 1280 × 900 的 PNG，共 351301 字节。任务结果已确认，清理完成。没有使用客户会话。
- 本机 Genkit 业务 Flow 用临时测试连接代替 Docker，限定到 Playwright 官网和首屏截图，调用同一份截图代码。直接提出截图要求只调用一次截图工具。单发技能标签、补充网址的分支也产生了截图，随后模型多尝试了一次命令，测试连接拒绝执行。两次均触发附件就绪，保存后的图片与对应浏览器输出校验值一致。未验证手机端实际收图。
- 在隔离账号中，先看书摘理解题示例再要求保存，前两次保存未通过，第三次成功，只有一个已启用的个人技能。换图标首次模型连接中断，经核对无写入后重试，到达确认步骤，未代替用户确认。实际图标保存、回读、撤销已由服务层测试覆盖。

### 后续进展

早期只读演示验证了切换官网语言和读取安装说明。12 月 20 日，内置技能「网页截图」升级为「浏览器操作」，已接入官方 Playwright MCP 并移除独立截图实现。当前方案和验收记录见[浏览器操作](2026-12-20-pi-browser-mcp.md)。
