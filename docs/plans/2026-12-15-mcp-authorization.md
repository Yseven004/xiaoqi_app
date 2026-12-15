# π 的通用 MCP 连接与授权 · 2026-12-15

## 范围与交互

沿用 [市场的连接可见性规则](2026-12-15-mcp-market.md) 和用户确认的连接、流程、异常三张图。市场、粘贴地址、聊天中的 MCP 接入共用一次选择和验证。仓库仍须确认实际服务地址，聊天中的目标经确认后固定。公开服务直接检查，单一方式直接进入账号授权或私密令牌输入，只有多种有效方式才出现选择。账号授权暂不可用时，只有支持令牌的服务才给替代入口。取消不视为首次成功，旧授权失效可修复，原来停用和卸载的规则继续有效。输入不抢焦点，空输入收键盘失焦，点按钮一次生效。服务状态用静态文字。

GitHub 官方连接器只显示账号授权，旧草稿和粘贴同一服务地址时也遵循此规则。其他服务按声明选择。详见 [GitHub 只读连接及主页](2026-12-15-github-mcp-login.md)。飞书内置连接器已下架，个人手动添加的连接保留。

## 依据与归属

| 需求 | 官方接口与锁定源码 | 已有入口和复用方式 | 补充能力与状态归属 |
| --- | --- | --- | --- |
| 发现、验证远程工具 | [MCP tools/list](https://modelcontextprotocol.io/specification/2025-11-25/server/tools)，双端 genkit 1.0.2，服务 genkit_mcp 1.0.2 的 lib/src/client/mcp_client.dart 中 McpServerConfig 和 listTools | 保留 McpConnectionService、连接草稿测试、服务端发现和现有工具表 | 可用性由所属账号的服务端连接和非空工具表决定。客户端不另存工具授权，不改执行、分支、快照、停止和恢复 |
| 选择认证方式 | [MCP 2025-11-25 授权与发现](https://modelcontextprotocol.io/specification/2025-11-25/basic/authorization)、[Bearer 挑战](https://www.rfc-editor.org/rfc/rfc6750) | 沿用目录、受保护资源元数据和 HTTPS 检查 | 服务端声明可用方式，连接保存实际使用的方式。Flutter 负责显示选项、校验目标和错误恢复。未知错误不推断需要令牌 |
| 登录、取消、重连 | [动态注册](https://www.rfc-editor.org/rfc/rfc7591)、[PKCE](https://www.rfc-editor.org/rfc/rfc7636) | 复用现有服务端加密凭据、登录 state、租户及版本检查和回调 | 绑定注册、授权与换票的回调地址。取消只影响匹配的登录尝试。客户端只记录账号下的连接标识和版本等提示，回跳不能指定保存或使用的连接 |
| 聊天里的授权请求 | genkit 1.0.2 的 lib/src/ai/agents/agent_core.dart 中 restart(resumed) | home_page.dart 已向 agent_capability_tools.dart 提交 setup_cancelled 或 connection_id | 只调整 agent_capability_actions.dart 的授权视图。继续由原任务校验用户选择、连接、权限与恢复状态，私有 REST 操作保持独立，绝不把它作为 MCP 地址探测 |
| 识别授权挑战 | mcp_dart 2.4.2 的 lib/src/client/streamable_https.dart 使用 HTTP Client 发送 POST，SDK 异常不能可靠保留认证挑战 | 复用 genkit_mcp 的真实传输与项目的 McpOriginClient，仅在丢弃上游错误响应前读取必要的挑战字段 | 单次发现请求保管认证方式和元数据地址，绝不转发错误正文或保留原始头。将来若 SDK 为该失败路径提供等效字段，移除此处观察逻辑 |

参考 [GitHub 官方 MCP Server v2.3.0](https://github.com/github/github-mcp-server/releases/tag/v2.3.0)（[MIT](https://github.com/github/github-mcp-server/blob/main/LICENSE)）的远程服务与认证选项、[GitHub OAuth 应用](https://docs.github.com/en/apps/oauth-apps/building-oauth-apps/creating-an-oauth-app)、[令牌管理](https://docs.github.com/zh/authentication/keeping-your-account-and-data-secure/managing-your-personal-access-tokens)、[飞书官方远程 MCP](https://open.feishu.cn/document/mcp_open_tools/end-user-use-remote-mcp-server.md)和[飞书开发者模式](https://open.feishu.cn/document/mcp_open_tools/developers-call-remote-mcp-server.md)。参考 [OpenAI](https://platform.openai.com/docs/guides/tools-connectors-mcp) 和 [Claude Code](https://code.claude.com/docs/en/mcp) 的第三方目标确认、连接授权和工具访问边界。均于 2026-12-15 核对，仅参考行为，不引入外部实现或依赖。

## 兼容、风险与验收

- 保留现有契约 54 的必填项。目录和预检的 auth_methods、目录 url、错误码、更新时的 revision 和取消操作为增量能力，旧端继续读取 auth_mode。新客户端连接旧服务时不得假装已支持旧服务缺失的安全检查。回滚以同一版本的服务和客户端为单位，保留既有回调和数据，不清空已有授权。
- 凭据只在用户指明的 HTTPS 目标使用，不写入日志、聊天、示例或应用构建。授权链接只用于外部浏览器。确认授权结果必须回读当前账号、连接、版本和工具。对取消与重试、迟到回调、并发切换账号、删除、重复安装做定向覆盖。

## 通用路径修复

目标是一个没有内置 ID 的服务也能通过粘贴地址、目录或聊天接入。沿用现有弹窗和服务端 HTTPS 回调，直连、授权、令牌、多方式选择、恢复、退出和取消以实际验证结果为准。仅本地，保留契约 54 的已有字段，新增可选信息。第三方注册、设备监听、权限扩张和部署不在本次范围内。

| 需求 | 依据与现有能力 | 缺口、处理和状态归属 |
| --- | --- | --- |
| 独立登录域名、作用域与注册方式 | [MCP 授权](https://modelcontextprotocol.io/specification/2025-11-25/basic/authorization)、[RFC 9728](https://www.rfc-editor.org/rfc/rfc9728.html#section-7.6)、[RFC 8414](https://www.rfc-editor.org/rfc/rfc8414.html#section-3.3)、[RFC 9207](https://www.rfc-editor.org/rfc/rfc9207.html)。沿用上表锁定的 SDK 和 McpOriginClient 观察真实挑战 | 发现服务校验资源和发行者的双向绑定或目录信任，区分预注册、客户端元数据和动态注册。服务端保管作用域、回调、发行者和一次性 state，未配置注册路径时单独提示。保留私有 REST 的原隔离边界 |
| 匿名保存、重连、刷新及返回 App | Genkit MCP 1.0.2 的 McpServerConfig、listTools 与原服务认证记录；Flutter 原会话和连接弹窗 | 匿名保存显式标记待核验，成功读到非空工具列表才就绪。瞬时刷新失败保留加密授权，禁用过期调用，用户重试恢复；确定失效则重新授权。客户端恢复时保留目录支持的连接方式，暂时离线先测试现有凭据 |

参考 [MCP TypeScript SDK v1.26.0](https://github.com/modelcontextprotocol/typescript-sdk/blob/v1.26.0/src/client/auth.ts)（[MIT](https://github.com/modelcontextprotocol/typescript-sdk/blob/v1.26.0/LICENSE)，2026-12-15 查阅）的发现和注册顺序，仅参考行为，不复制代码。无新依赖或 Agent 执行改动。旧服务继续使用已声明方式，不新增本地凭据。回退保留账号、连接及原回调，不迁移已有授权。用隔离的第三方服务模拟成功、取消、拒绝、不匹配、旧客户端和暂时离线，另跑内置目录回归，真实授权单列。

复核补充。服务端将已锁定的 mcp_dart 2.4.2 从间接依赖改为直接声明，复用 `OAuthBearerChallengeParameters`、`OAuthProtectedResourceMetadataDocument` 和 `OAuthAuthorizationServerMetadataDocument`，不升级版本。Genkit 的连接配置没有传入 OAuth provider 的入口，保留原有服务端会话和凭据存储。资源与登录域名不同且未在目录明确绑定时，要求登录服务声明该资源。目录可用 `oauth_issuer` 和 `registration_url` 指定可信地址，用 `require_issuer` 和 `requires_client_secret` 指定校验要求。声明支持客户端元数据的服务可以读取公开的 `/v1/mcp/oauth/client.json`，内容只取自受信任的服务端配置。

回跳时仅凭连接版本递增，可能把另一个设备改名或重新授权当成当前尝试成功。沿用登录接口和按账号暂存的待处理连接，新增可选的 `oauth_attempt_id`。服务端生成与 OAuth state 无关的随机编号，确认授权写入后才在本人连接上返回，客户端对照本次编号、授权方式及有效工具目录。旧端忽略新字段，新端在旧服务上保留原有核验。编号没有授权能力，不放入回跳链接。取消留下的未成功草稿不计入多账号歧义，多个曾连接账号仍需明确选择。刷新时按集合核对作用域，范围改变时停止使用。

## 账号与撤销

在获取会话、核对服务版本后和接收响应时检查本机账号是否变化。切换账号后不继续发起原账号的卸载，不把迟到的结果交给新账号。写操作前后清除对应的连接缓存，包括服务端已变更状态但返回错误的情况。已发出的请求由服务端按原账号的会话处理。

## 主页和注册

- 现有 Caddy 将根路径交给 π 服务。复用 Shelf 在 `GET /` 返回独立静态 HTML，插图按 App 的 `assets/pi/read.png` 和 `assets/pi/star.png` 以矢量路径绘制。浏览器缓存一小时。保持 `/health`、私有 API、分享和登录回调彼此独立。测试覆盖无登录访问、无查询内容回显、键盘和触屏操作、小屏换行、页面大小及授权地址不变。

- 使用同一服务端配置生成 `client_uri`，供支持读取客户端信息或动态注册的服务显示 π 主页。只从受信任的 `XIAOQI_PUBLIC_HOST` 生成，保持与回调同源，不接收请求头指定的站点。客户端不保存应用密钥。既有注册仍用原客户端编号，不自动重注册。回退时移除主页路由和这个可选字段，不改原连接数据。

GitHub App 仅限所有者安装，使用服务端的 XIAOQI_GITHUB_MCP_CLIENT_ID 和 XIAOQI_GITHUB_MCP_CLIENT_SECRET。申请只读仓库内容及基础元数据权限。已注册应用与配置服务端。指定仓库的安装、真机登录、回到 π 并读取文件仍需独立验收。

## 验收

保留覆盖通用地址、市场、聊天授权、旧客户端与旧服务、账号切换、回跳、取消重试、权限变化、卸载及恢复的自动化测试。独立的页面截图、性能采样和热重载临时程序不随代码分发。

- 2026-12-15，在本机用隔离的 Dart 服务检查实际 HTML 输出，响应正文含插图共 6,324 字节。静态内容随现有服务编译，不依赖磁盘上的独立网站目录。热重载后返回 200，正文与预览相同。
- 本机回环请求预热 200 次，再连续两组各 1,000 次，均返回完整页面。每组结束回收后的 Dart 堆依次约 27.4、30.9、28.2 MiB。这是包含本地测试客户端的整个调试进程中该隔离区的堆，受即时编译和回收影响，仅说明这次采样没有持续增长。正式服务器的常驻内存增量未测。
- 在 320、390、768、1366 像素宽度的 Chromium 中检查，含深色模式。三个问题可点击、可用键盘展开和收起，禁用脚本时仍正常，没有外部请求或横向溢出。独立视觉复核通过，保留网页的响应式字号。未修改 App 设计规范。
