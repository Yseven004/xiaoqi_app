# π 工具、市场和定时任务开发记录

[确认范围](2026-12-14-pi-scope.md) · [文案](2026-12-14-pi-market-copy.md) · [包与版本](../architecture/capability-packages.md) · [界面运行时](../architecture/ui-extension-runtime.md) · [恢复与分支基准](../diagnostics/2026-11-15-genkit-1.0-reuse-repair-plan.md)

## 进度

- [x] 确认用户路径和排除项，核对双端锁文件、已解析源码和运行时
- [x] 本地计算工具、市场、定时任务和笔记的首轮实现，接入账号、授权、版本和审核规则
- [x] 本地实现固定 HTTPS 接口的授权与执行、复用判断、审核、长对话处理和详情页恢复
- [x] 执行自动化回归、隔离 Flow 和异常恢复测试，证据按场景分开记录
- [x] 使用模拟账号在 Flutter 窄屏和平板布局检查详情、菜单、添加和编辑
- [ ] 用户统一真机验收，核对系统字体、触摸、浏览器回跳与后台恢复
- [ ] 发布条件、兼容性与回退核查

## 实施前映射

### 12 月 14 日续作

按现有详情页组件恢复示例容器、光晕、按钮和间距。菜单按新版保留，信息值贴标签，单独收窄添加弹窗。检查平板与窄屏。旧服务缺少开关时不伪造可用状态。开发及自动化验证留在本地，用户统一验收真机后决定发布。

|需求|锁定 SDK 及已有入口|改动、边界和状态归属|
|---|---|---|
|从接口说明创建内部 MCP|Genkit 1.0.2 genkit_class.dart defineTool、genkit_mcp 1.0.2 server/mcp_server.dart handleRequest，沿用 InternalMcp|模型从公开文档选定端点和请求转换函数。无额外模型轮次。Python 保持断网，试跑仅比较请求数据。个人工具的不可变文件保存方法、固定 HTTPS 端点、认证类型，不写具体用户数据或凭据。个人工具仍由 PersonalToolService 管理。|
|确认每次真实请求|genkit 1.0.2 ai/tool.dart ToolResult.interrupt、ToolFnArg.resumed 和 ai/agents/agent_core.dart AgentInterrupt.restart|使用现有 capability_approval 及 capability_mcp_setup，内容、版本、授权变化均须重审。ToolExecution.authorizedExternal 负责结果及未知状态，不建第二本执行账。宿主采用现有 OAuth 动态注册和加密存储，API 授权与 MCP 令牌隔离，仅限原资源和本人。注销、取消、停用或版本变化后不得继续原请求。|
|临时工具保留|复用 AgentCapabilityTools 和按账号隔离的 CloudStore，不增加 SDK 会话|试跑不计入真实任务。独立成功任务、稳定性、近期使用、同类候选共同决定保留。旧记录保留可执行性。|

初次接入支持公开 HTTPS 或支持同源动态注册、PKCE 和资源绑定的 OAuth 服务。固定端点由宿主约束，GET 只接受简单查询，写请求仅 JSON，拒绝重定向、内网、凭据字段和未完整展示的请求。接口协议无法匹配时明确说明，绝不绕开授权。需要逐次确认的 API 不可作为离线定时计算工具。回退前禁用这些工具并清理专属授权，避免旧宿主误把请求预览当作远端成功。仅记录错误类别和操作摘要，不记录密钥。验证取消、更新、拒绝、重试、跨账号、结果未知、已授权工具复用。

参考 [AWS Labs OpenAPI MCP Server 1.1.9](https://github.com/awslabs/mcp/blob/main/src/openapi-mcp-server/README.md)（[Apache-2.0](https://github.com/awslabs/mcp/blob/main/src/openapi-mcp-server/pyproject.toml)）按接口建立工具，未引入其 Python 服务。[OpenAI](https://developers.openai.com/api/docs/guides/tools-connectors-mcp) 与 [Claude Code](https://code.claude.com/docs/en/mcp) 用于比较逐项确认和登录。[MCP 授权规范](https://modelcontextprotocol.io/specification/2025-11-25/basic/authorization) 和 [OWASP](https://cheatsheetseries.owasp.org/cheatsheets/Server_Side_Request_Forgery_Prevention_Cheat_Sheet.html) 用于目标绑定、禁用跳转和地址校验。以项目锁定的 Dart 实现为准。

双端 pubspec.lock 与各自 .dart_tool/package_config.json 一致。Genkit Dart 1.0.2，服务端 genkit_middleware、genkit_mcp 1.0.2，mcp_dart 2.4.2，schemantic 1.0.0。客户端 a2ui_core 0.7.0、a2ui_flutter 0.3.0，服务端 genkit_a2ui 0.5.0，保持渲染协议不变。下列包路径相对于已解析依赖的 lib 目录。

|需求|官方入口和对应源码|已有实现与取舍|缺口及状态归属|
|---|---|---|---|
|按需加载工具和笔记|genkit_middleware/src/skills_middleware.dart SkillsMiddleware，genkit/src/genkit_class.dart defineTool|复用 agent_runtime、builtin_capability_skills 及 note_device_tools|内置对话笔记及可视化。账号偏好决定启停，设备管理笔记，完成写入以设备回执为准|
|创建与调用|genkit/src/ai/tool.dart ToolResult，genkit_mcp/src/client/mcp_client.dart、transports/client_transport.dart|扩展 AgentCapabilityTools、AgentSkillAuthoring、隔离 MCP 及 ToolExecution。沿用标准工具循环|补齐审核、可复用的个人版本、内网隔离及任务内可用性。CloudStore 持有租户安装、不可变包和操作记录，临时项不进入公开市场|
|长上下文与恢复|genkit/src/ai/agents/session.dart SessionStore、agent_core.dart AgentSnapshot、AgentInterrupt.respond、AgentChat|保留既有 Genkit 会话、流和官方压缩适配。按需给出简短目录|防止大结果挤占上下文。取消从已提交快照恢复，工具中断按原协议 respond 或 restart，续答为新输入，重新生成从原分支点发起。无第二份执行历史|
|授权和发布|genkit_mcp 客户端发现工具，genkit/src/ai/tool.dart 的 interrupt|复用 mcp_connection_service、skill_market、capability_import_service|服务端校验包、所有权、授权、公开内容摘要和复核记录。远端账号能力以实际发现为准。拒绝、超时和撤权均不能视为完成|
|定时工作|genkit/src/ai/agents/agent_core.dart AgentApi 和既有模型入口|普通对话仍按既有会话路径。纯报告避免持久化聊天，设备接收后分账号归档|设备只补最近一期，服务端只保留获授权输入、计划和必要的操作状态。外部操作结果未知先核实，不能重复发送。不得以提示词代替授权|
|定时调用个人计算工具|Genkit 1.0.2 defineTool 与 genkit_mcp 1.0.2 handleRequest|维持相同工具发现、不可变版本与隔离容器。常规 DockerCodeExecutionService.execute 和 runner 的 execution_sessions.py 会把标准输出存入执行日志，无法满足本机独存|仅用户选定的内部计算工具走已鉴权的私有 runner 短时执行入口。只允许断网、无附件的 Python，输入输出不进入恢复日志。授权及期次仍归定时任务，宿主无此入口时拒绝执行，不伪造运行结果。可复用普通执行器的无存储模式出现时替换|
|生成展示文案|genkit 1.0.2 src/genkit_ai.dart generate(messages, config, cancel)|复用 ChatCompletionService，在用户导入或连接成功时只处理可公开的功能描述，不赋予工具权限|候选展示信息归本次检查所有。字段核验失败或超时沿用原始资料|
|内部 MCP|genkit_mcp 1.0.2 src/server/mcp_server.dart createMcpServer、handleRequest、close|用已有代码执行服务的断网沙箱执行纯 Python 计算，Genkit 处理发现与调用，无公开端口|临时定义仅存本人租户，按用途和源码查重。初始试验采用 30 天未使用过期和 3 个独立成功任务作为自动保留条件，正式包走原有不可变版本。失败试跑不切换版本。|

## 依赖和回退

保留旧 ID、旧版本和已有授权的原有边界。客户端不接收供应商密钥。服务端新字段采用可选字段，旧接口维持原有读取路径。新增操作在旧服务不可用时保留草稿并提示用户重试。回退前停止新任务领取，保存已有副作用凭证，旧服务不继续未知操作。发布前双向验证客户端和服务端，跟踪耗时、失败类型、取消、分支、停用和跨租户访问，日志不记录凭据与报告正文。开发和内测均不增加模型预算上限。

## 参考项目

### 可用于后续对照的开源工具

- [Cisco Skill Scanner 2.3.3](https://github.com/cisco-ai-defense/skill-scanner/releases/tag/2.3.3)（2026-12-03，[Apache-2.0](https://github.com/cisco-ai-defense/skill-scanner/blob/2.3.3/LICENSE)）。可检查技能说明和脚本中的可疑行为。[项目说明](https://github.com/cisco-ai-defense/skill-scanner/tree/2.3.3#scope-and-limitations)明确提示可能有误报、漏报。它无法覆盖所有插件组件。

- [Cisco MCP Scanner 4.8.8](https://github.com/cisco-ai-defense/mcp-scanner/releases/tag/4.8.8)（2026-11-30，[Apache-2.0](https://github.com/cisco-ai-defense/mcp-scanner/blob/4.8.8/LICENSE)）。可用[离线模式](https://github.com/cisco-ai-defense/mcp-scanner/blob/4.8.8/docs/static-scanning.md)检查已获取的工具说明、提示和资源清单。清单不能证明远端服务实际会做什么，服务变更后需重新评估。

### 参考的审核流程

- [Claude 企业版扫描说明](https://support.claude.com/en/articles/15927065-get-started-with-skill-and-plugin-scanning)覆盖上传、编辑和对话创建的技能，按版本检查，区分通过、提醒和阻止。MCP 服务另行处理。

- [OpenAI 插件提交指南](https://developers.openai.com/plugins/deploy/submission)区分自动检查、送审和公开发布。可参考[目录审核要求](https://developers.openai.com/plugins/plugin-guidelines)，核对功能、介绍、隐私和权限。两家提供的流程都仅作参考。

## 外部参考与取舍

[OpenAI 的工具搜索](https://developers.openai.com/api/docs/guides/tools-tool-search)将发现与加载完整参数分开。[OpenAI 的上下文压缩](https://developers.openai.com/api/docs/guides/compaction)针对长对话。[Claude Code 的上下文说明](https://code.claude.com/docs/en/how-claude-code-works#when-context-fills-up)说明大结果可能在压缩后立刻重新占满空间。[Anthropic 的上下文编辑](https://platform.claude.com/docs/en/build-with-claude/context-editing)提供单独处理旧工具结果的方式。只借鉴这些策略，不预设当前模型供应商支持同名参数。

### 定时任务与连接器（2026 年 12 月 14 日）

[OpenAI 定时任务说明](https://learn.chatgpt.com/docs/automations?surface=app)把任务和最近结果放在侧边栏同一入口。网页任务可以用已上传资料和已连接工具。桌面任务需要访问电脑本地文件时，设备和应用要保持运行。结果可以回到已有对话，也能将各次运行分开。π 将各次结果集中保存在任务内，只有用户发出追问才创建普通聊天。

[Claude Code 官方说明](https://code.claude.com/docs/en/overview#schedule-recurring-tasks)区分能在电脑关闭后运行的云端任务和读取本地资料的桌面任务。π 可参考这种权限和资料可用性的划分，具体执行仍以项目架构和锁定的 Genkit Dart 为准。

[OpenAI 人工确认指引](https://developers.openai.com/api/docs/guides/agents/guardrails-approvals)和 [Claude Code 权限规则](https://code.claude.com/docs/en/settings)可用于比较敏感动作什么时候停下确认。π 在用户预先授权的范围内按计划执行，新增收件人、扩大可用资料范围或改变操作需重新确认。

[飞书 MCP 官方说明](https://open.feishu.cn/document/uAjLw4CM/ukTMukTMukTM/mcp_integration/mcp_introduction)及[授权服务器元数据](https://accounts.feishu.cn/.well-known/oauth-authorization-server/mcp)于 2026-12-14 核对。按 [MCP 授权规范](https://modelcontextprotocol.io/specification/latest/basic/authorization)使用授权码、S256 和动态注册，服务端仅访问经校验的公开地址。自定义服务默认只接受同源授权发现，飞书按官方披露的独立地址核对。图标取自[飞书开放平台](https://open.feishu.cn/)的[网站图标](https://lf-package-cn.feishucdn.com/obj/feishu-static/lark/open/website/favicon.png)，限于标识连接器。

### 关键取舍与核对来源

- 飞书仅使用指定资源、授权方和官方注册域。登录状态在服务端绑定租户、连接和授权版本，十分钟有效。回调只消费一次。按[授权码和刷新令牌规范](https://www.rfc-editor.org/rfc/rfc6749.html#section-6)使用原授权续期。并发请求共享本次续期，替换返回的新令牌，权限范围变化或授权失效要求重新登录。回到应用时核对账号和实际可用目录。
- [Docker SDK for Python 7.1.0](https://github.com/docker/docker-py/tree/7.1.0) 使用 Apache-2.0，沿用项目锁定版本。[容器参数](https://github.com/docker/docker-py/blob/7.1.0/docker/api/container.py#L392)、[帧读取](https://github.com/docker/docker-py/blob/7.1.0/docker/utils/socket.py#L69-L81)和[容器日志配置](https://docs.docker.com/engine/logging/configure/)用于核对仅供内部定时计算的处理方式。该路径关闭日志和代理，不挂载工作卷，无网络，运行超时 15 秒，代码和结果各限 64 KiB。普通任务仍按已有执行凭证恢复。执行保护独立于模型用量，内测没有新增单次或每日模型预算。
- 目录仅投影名称、展示标题和关键词，优先保留任务绑定，再按相关性读取对应版本。单次 MCP 多段文本共用 16,000 字符的展示空间，超长内容留在当前任务附件，定时任务改为仅交给本机。长历史继续使用项目已有压缩实现。
- 保留历史会话的内部创建标识。超级笔记继承同一账号已停用或卸载的可信官方旧安装，保留显式历史绑定。同名第三方工具不参与迁移。
- 自动检查复用现有包、依赖、版本、权限和脚本隔离规则，增加私密信息、路径和公开内容核对。自动上架要求原创确认以及与预览一致的本人版本。脚本、外部访问和需核验原创的导入走人工复核。当前未部署 Cisco 扫描器，规则检查仍有误报和漏报。当前公开投稿只接受能完整预览的文本包，无法审阅的二进制内容留在个人版本。
- 个人内部 MCP 支持纯计算 Python 程序，运行于 π 私有环境，无外部连接地址。第三方账号读写仍由用户授权的连接器执行。尚未验证从任意第三方网站的 API 说明开始，自动实现其全部鉴权及发送流程。自定义授权发现限同源且支持动态注册的服务，飞书按官方来源处理。
- [定时任务细节与边界](2026-12-14-scheduled-tasks.md)单独记录。资料同步仅限授权笔记本和支持的文本文件。本人报告在前台运行或补最近一期。已授权对外操作由服务端调度，未知结果不得自动重发。

## 续作核对与回归

1. 界面按 [DESIGN.md](../../DESIGN.md) 恢复原有详情光晕、示例容器、字号和主按钮。菜单宽 176 dp，添加工具最大宽 336 dp。开发者、版本和链接贴标签排列。新界面的按下反馈在局部主题内处理，保留键盘焦点和选中状态。模拟账号生成 23 张不同状态的 Flutter 渲染图，核对窄屏和平板的关键布局，对比三点按钮按下前后的 48 × 48 区域。仅为本机组件验证。
2. [上下文与工具加载](2026-12-14-pi-context.md) 复核 Genkit Dart 1.0.2 官方工具、会话及中断入口。仅调整模型收到的历史和技能目录，保留原始回执、用户纠正和任务绑定。合成 808 条历史消息、201 对调用和回执、1,000 项安装记录。真实模型与合成账号在隔离 Flow 中完成两次分支、两次取消再恢复。未加新的模型阶段、执行历史或预算限制。
3. [审核](2026-12-14-pi-review.md) 与 [MCP 网络传输](2026-12-14-pi-mcp-transport.md) 分别记录覆盖范围。异步发现或刷新完成后再次核对账号、连接实例和授权版本。拦截已知凭据回显，避免过期连接覆盖新授权。参考 [RFC 6750 第 5 节](https://www.rfc-editor.org/rfc/rfc6750.html#section-5) 与 [OWASP 日志排除项](https://cheatsheetseries.owasp.org/cheatsheets/Logging_Cheat_Sheet.html#data-to-exclude)。本次用 Dart 访问飞书资源与授权服务器的公开发现地址，均返回 200，核对了资源与签发方。未登录真实账号，未调用飞书业务工具。
4. 自建工具试跑仅生成请求预览。宿主按 URL、方法、请求体、版本和授权核验确认，复用现有操作记录去重。单次请求体限 880 字符以适配完整预览，方法限 GET、POST、PUT、PATCH、DELETE。支持固定公开接口或同源动态注册的 OAuth，无法自动适配任意网站。临时工具可单独断开授权。已有受信连接器的[定时任务预授权](2026-12-14-scheduled-tasks.md)与新建接口的逐次确认分开。保留条件为近 30 天三个独立成功任务且没有相近候选，按定义、名称和接口等比较，仍可能漏掉语义相同的工具。
5. 使用本机 HTTP 接收端核对三条书摘，确认前收不到请求，批准后重放仍只收到一次。登录与断网执行器由测试替身提供。按 [RFC 9110 第 15.3.3 节](https://www.rfc-editor.org/rfc/rfc9110.html#section-15.3.3) 区分已受理和已完成。HTTP 202 或返回对象明确声明 ok 或 success 为 false 时，保留回执供核对，不计入自动保留次数，重放不重复发送。其他供应商自定义的业务状态需要对照接口说明核实。

### 续作自动化记录

- Flutter 全套 501 项通过、3 项跳过。静态分析无错误、无警告，有 190 条信息级提示，命令因提示返回非零。没有连接可热重载的调试进程。
- 服务端 lib、test 静态分析通过。在使用当前源码和锁文件的独立测试目录重新构建项目自带的 compiled_runtime_main，串行运行 44 个相关测试文件，430 项通过。包括已受理、明确失败、取消与恢复、重复提交、权限及版本变化。首次并行运行时，模拟 API 进程中断的一项测试在等待子进程提交时超过其内部 20 秒时限。单独重跑恢复与取消两项都通过，串行整组也通过，未放宽断言或该时限。重复测试只记一次。
- 其余 62 个服务端测试文件用同一组已编译的测试程序运行，456 项通过、13 项跳过。核对两组测试文件互不重叠，覆盖当前 test 目录全部 106 个测试文件，合计 886 项通过。跳过项涉及指定的 MarkItDown 环境和在线书源测试。Flutter 跳过的 3 项为 PDF 性能样本。
- 两端候选标识均为 `2026-12-14-pi-tools`，契约版本 54。真实 Docker 沙箱、真实飞书授权及业务调用、已分发客户端与候选服务、当前客户端与回滚服务尚待验证。真机未执行验证，待用户真机验证。开发改动仅在本地，未提交、推送、打包或部署。

## 首轮本地验证记录（续作前）

- 双端候选标识 `2026-12-14-pi-tools`，契约 54。新增独立接口和可选字段。保留已分发客户端的旧笔记开关、卸载及版本恢复行为。真实已分发客户端对候选服务、当前客户端对回滚服务的互验仍待执行。
- 本地隔离的 Genkit Developer UI 测试 Flow 使用合成账号和实际模型。完成 2 + 3 得到 5，从该结果分支后乘 7 得到 35。取消后按原任务恢复完成。查询书摘计数工具的 Trace 中有 personal_tool 调用，没有新建工具。工具中断的设备回执由 API 测试验证。没有另建 Agent 运行历史。
- Flutter 以模拟账号渲染 9 张界面，覆盖个人、内置、添加、导入、MCP 接入、详情菜单和逐项编辑，以及两种窄屏状态。Flutter 全套 489 项通过，3 个可选 PDF 性能场景跳过。没有已连接的 Flutter 调试进程，无法热重载。
- 定时与版本测试使用本地模拟模型。已验证同一期中途升级仍使用旧版，下一期使用新版，撤权立即阻断。固定 Python 样例真实经过工具注册、Genkit MCP 发现、执行接口和 Python 子进程，结果为 6，重复请求只保存一次。私有执行器的 101 项测试在模拟 Docker 守护进程下重跑通过，首次有一项既有时间戳测试偶发失败。
- 公开飞书元数据可由本机系统网络读取。Dart 的固定地址直连超时。模拟服务覆盖登录状态、授权变化、刷新和工具发现，未实际登录用户账号。没有使用或更改生产凭据。
- 服务端全套 844 项通过，13 项因本机依赖或在线测试开关跳过，1 项 official-skill-reviewer 在并发下超过默认 30 秒。该项隔离重跑 14 秒通过。最终重新编译官方运行时测试程序，以 120 秒测试超时复跑 7 项核心场景全部通过，包括原超时项、撤权、隐式工具、同名 MCP 和对外发送后的恢复。上述次数互有交集，不累计。
- 在锁定版本下校验工具的实际输入结构，修复空的 expected 声明被 SDK 拒绝，以及断网计算错误绑定联网操作日志。验证通过实际注册到 Genkit 的 personal_tool 创建、查找、重复请求和重新使用。另有 111 项市场、授权、定时和笔记相关回归及最后 17 项工具回归通过。服务端静态检查无问题。Flutter 静态检查没有错误和警告，194 条信息提示。
- 仅用户本人进行真机验收。实际 Docker 容器、飞书账号授权、真机交互、关闭应用与系统回收、正式发布环境尚未验收。未提交、未推送、未部署。

## 验收

### 端到端验收场景

在不同的隔离账号中，用对话和自定义弹窗分别创建同一个每周阅读报告。对照计划时间、时区、资料、权限和实际执行结果。两条路径的任务均可从独立页面找到。取消创建不新增任务、不授权。暂停期间不启动新任务，恢复后按下一次计划运行。重试不得重复写入。

对照用户两张筛选截图，逐一验证「默认、下次运行、最近更新、名称」与不同状态的组合。切换筛选不改变任务开关、数据或计划时间。筛选无匹配时提供清除筛选入口。打开与关闭弹窗、切换输入框及收起键盘沿用项目焦点规则，点按钮首次即生效，页面切换不使用转圈过渡。

连续生成 30 期报告，确认普通聊天数量不变。打开一个报告、查看引用、输入后取消仍不创建聊天。首次发送追问才建一个聊天，再次追问该期不重复创建。

分别验证一条成功、多条成功、一条失败和成功失败并存。侧栏最多显示一个小蓝点，无数字或红色角标。检查读屏能识别有新结果，列表用状态文字区分失败原因。操作一个账号不能清除其他账号的未读状态。

用隔离测试账号预先授权向指定读书会发送三条书摘，核对按计划执行且不重复发送。换收件人或撤销授权后，原授权不能继续用于提交。

用两本笔记本和一个文件测试，仅授权一本，检查另一本和文件从未同步。选择后取消、扩展范围、撤回授权、已有任务再次触发时，核实实际传输和读取范围。撤权后禁止继续用该授权访问已同步内容。

**撤权清理**。两项任务分别获准使用同一资料。只撤销一项后，另一项继续使用；最后一项撤销后，核查定时任务专用副本、索引和缓存已清理，本机原件和既有报告仍在。模拟离线撤销、清理失败、旧同步请求迟到和备份恢复，确认旧权限不会复活。

用同一计划分别验证两种情况。若 18:00 同步成功，另一台设备离线后又新增三条笔记，接收端在线时 20:00 仍按 18:00 的内容执行，报告时间与资料截止时间分开显示。恢复同步不应自动重复生成该期报告。若首次同步仍未完成，20:00 应等待，首次同步完成且权限有效后再执行一次。另测已成功同步的空笔记本，不能把内容为空误判为尚未同步。

连续错过三期只供本人阅读的报告后，重新打开 App 并联网，确认只补最近一期。再次打开不重复生成，也不重复执行已完成的第三方操作。

在隔离环境用可识别的示例正文和附件验证本机保存、重启恢复与换账号隔离。核查服务器的会话快照、任务结果、工具记录、缓存、文件和日志没有留下生成内容副本。断网、设备写入失败或中途退出时，不得误报保存成功。核对追问只使用本次授权范围，避免整份历史重新写回云端。

分别测试 App 已关闭、笔记未同步、用户撤回授权、账号切换、服务中断和跨时区。未授权的笔记本不得被同步或读取。记录所用资料的截止时间，资料不全时不能声称已覆盖整周。以上场景是验收目标，已完成的检查以上方记录为准。

## 市场连接器修订（2026-12-14）

- 已核对两端 genkit 1.0.2 和服务端 genkit_mcp 1.0.2 的 lib/src/client/mcp_client.dart GenkitMcpClient.listTools、mcp_dart 2.4.2。连接授权 → GitHub OAuth 授权码 + PKCE → 复用 McpConnectionService 的 state、加密授权、刷新、验证、目录发现和租户绑定。补齐预注册 GitHub 应用参数与旧 bearer 转换。状态仍由服务端连接记录持有，不增加 Agent 阶段、调用历史或恢复逻辑。
- 仓库链接 → MCP Registry server.json remotes → 复用 CapabilityImportService 的公开仓库校验及固定提交读取，连接测试只返回候选地址，Flutter 展示确认后才进入原接入流程。服务端保留现有 API 的普通地址分支。无新依赖。
- 参考（2026-12-14 查阅，不复制实现）[GitHub MCP Server](https://github.com/github/github-mcp-server/blob/main/docs/remote-server.md)（MIT，repos/readonly）、[GitHub OAuth](https://docs.github.com/en/apps/oauth-apps/building-oauth-apps/authorizing-oauth-apps)（授权码、S256、服务端密钥）、[MCP Registry](https://modelcontextprotocol.io/registry/remote-servers)（streamable-http 地址）。服务端私有变量 XIAOQI_GITHUB_MCP_CLIENT_ID 与 XIAOQI_GITHUB_MCP_CLIENT_SECRET，回调 https://服务域名/v1/mcp/oauth/callback。使用专用应用，默认仅公开仓库，不申请 repo 写权限。验收包括未配置、取消、重放、凭据不外泄、来源确认、旧连接兼容和停用。

本轮局部回归采用 Flutter 8 个测试文件（含渲染样例）76 项通过，服务端 9 个文件 121 项通过。覆盖快捷功能停用、个人分组四种组合、两种市场登录、仓库确认前不联系目标、账号取消、重放和刷新。复查 Flutter 生成的接入弹窗、市场、个人空状态和单组画面，修复测试画面按钮中文缺字。变更文件静态分析服务端无问题，客户端 54 条 info、无错误和警告。客户端及原生工程、构建配置没有引用新增的服务端 GitHub OAuth 变量。未打包，未发布，未执行真实供应商授权或设备验收。旧客户端和回滚服务的双向验证留到发布前。定时任务仅生成设计预览。

## 2026-12-15 发布前审查

本次发布范围包括笔记、市场、连接授权、个人工具、审核、上下文压缩和定时任务。双端产品标识为 2026-12-14-pi-tools，保留接口契约 54，旧 Android 的健康检查标识保持不变。普通聊天继续复用 Genkit 1.0.2 的工具循环、中断、快照和分支机制。定时任务分批处理及领取状态见[调度审查](2026-12-14-scheduled-tasks.md#发布审查)。

- 以 992b1b4 作为上一版本，在隔离目录用两个版本的实际路由、合成身份和空市场生成接口响应，分别交给另一版本的 Flutter 客户端数据层测试。已覆盖内置技能设置、已安装列表、市场列表与 MCP 列表。两个版本的服务端都接受原来的内置技能开关写入。此检查不覆盖已安装的真实账号、移动端二进制或第三方 OAuth。
- Flutter 回归 522 项通过、3 项跳过。服务端按文件分组，重点 345 项通过，其余 546 项通过、13 项跳过。Windows 下首次直接运行有 3 次启动超时，已按 CI 的编译入口在独立目录重跑对应套件通过。执行器 101 项通过。检查使用现有 SDK 和锁定依赖，未引入新的模型阶段、执行记录或权限来源。
- 清除截图开关、一次性渲染样例、隔离测试输出及合成数据，保留覆盖授权、账号隔离、撤销、调度和交互的回归测试。正式服务是否更新以发布脚本日志为准。GitHub MCP 新登录依赖服务端专用 OAuth 配置，发布前未配置。真机与第三方登录未验收。

### 配图交付的发布检查

8e8a412 在替换线上镜像前的隔离检查中失败。请求「做成一张配图学习卡」被归为普通问答，技能能读取资料，但没有图片权限。另一条「做成一张学习卡」需要结合用户已选的配图插件判断。本次保留原发布探针、完整测试集及回滚机制。

需求 → 判断用户对配图的要求。Genkit Dart 1.0.2 的 GenkitAI.generate 与 outputSchema（lib/src/genkit_ai.dart）→ 复用现有 _classifyTurn、routeTurnIntent 和 TurnContract.proposalSchema。缺口仅在现有视觉路由的入口。对配图请求、明确选择含图技能并要求制作内容的请求，交给现有范围判断。目录描述只能触发判断，不能直接授予权限。普通对话、恢复时已绑定的范围、用户禁止图片及数量限制保持原有约束。执行仍由 ToolExecution 和原任务作用域管理，不新增模型阶段、状态持有者或数据迁移。

回归覆盖隐式配图、已选图文工具、普通聊天、仅文字和撤回。线上以原始全量检查为准，失败时维持健康版本。

另一次本地检查发现「不需要图片」也会单独触发视觉判断。入口现在仅在检测视觉线索时排除这类否定词组，原文仍交给任务范围约束。已有图片引用仍走原先判断。重试和仅用户可调用的命令测试改用真实的图片引用触发同一路由，原有断言保留。静态分析通过，工具调用、任务范围和 Agent 回归共 94 项通过。隔离环境以真实文本模型、回环地址的图片服务替身运行原始发布检查，两个配图场景各调用一次，普通问答、问候和文字技能均为零次。该检查不能证明线上图片服务可用。
