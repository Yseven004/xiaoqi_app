# π 账号授权和连接器接入 · 2026-12-15

## 范围与验收

- 本次发布服务端通用 MCP 登录、取消、重试、连接验证以及介绍页。保留契约 54 的旧字段和已保存的其他连接。工具菜单跨设备同步和客户端分发不在本次发布范围，飞书继续下架。
- GitHub 市场入口和同址预览均只提供账号授权。GitHub App 由 Yseven004 持有，先仅本人可安装。只申请 Contents 只读和 GitHub 自动附带的基础元数据读取权限，关闭 Webhook。不改第三方连接器和自定义地址的通用方式。
- 用户在 π 点连接，在 GitHub 确认账号和权限，通过 HTTPS 回到 π。授权拒绝可重试，首次未完成或无可用工具不进个人列表。返回后以当前账号和本次登录的服务端状态为准。旧连接在新授权失败时保留，卸载后不接受迟到的授权。
- 服务验收包含旧客户端兼容、跨账号隔离、取消和重试、浏览器回调、密钥边界以及工具可用性。真机验收还需用户通过授权读取公开仓库的 README 或一次提交，模拟结果不代替真实授权。

## 依据和实施

| 需求 | 官方来源和版本 | 复用与边界 | 状态归属 |
| --- | --- | --- | --- |
| 读取工具目录 | [MCP 工具协议](https://modelcontextprotocol.io/specification/2025-11-25/server/tools)，双端 genkit 1.0.2，服务 genkit_mcp 1.0.2 的 lib/src/client/mcp_client.dart | 复用 GenkitMcpClient.listTools 与连接服务。只在非空目录确认成功。未改 Agent 的循环、工具身份、分支、快照或恢复 | 账号的服务端连接及其授权版本 |
| 识别登录方式 | [MCP 授权](https://modelcontextprotocol.io/specification/2025-11-25/basic/authorization)，mcp_dart 2.4.2 的 lib/src/client/streamable_https.dart | 复用 OAuth 元数据类型及挑战解析。SDK 异常不稳定携带挑战，在 McpOriginClient 只读取当前请求的状态与必要字段，丢弃上游错误正文。SDK 可直接暴露挑战时移除此观察逻辑 | 仅当前探测请求，目录控制已知服务的选择 |
| 授权和换票 | [GitHub 官方 MCP 接入示例](https://github.com/github/github-mcp-server/blob/main/docs/host-integration.md)（main，MIT，2026-12-15 查阅，仅参考）、[GitHub App 用户授权](https://docs.github.com/en/apps/creating-github-apps/authenticating-with-a-github-app/generating-a-user-access-token-for-a-github-app) | 复用现有 OAuth 授权码和 PKCE，对 GitHub 固定令牌端点，按注册权限授权，不请求 repo 范围。通用 MCP 继续按服务声明处理 | 服务端加密保管授权，由账号、安装记录和登录尝试共同约束。浏览器只收到返回状态 |

## 上线与恢复

首页使用现有服务的 HTTPS 根路径。回调为同域 /v1/mcp/oauth/callback，注册与服务配置必须一致。部署后核对首页、回调和公开元数据，再通过 [GitHub 官方注册流程](https://docs.github.com/en/apps/sharing-github-apps/registering-a-github-app-from-a-manifest) 配置服务器私有环境的 XIAOQI_GITHUB_MCP_CLIENT_ID 和 XIAOQI_GITHUB_MCP_CLIENT_SECRET。不向客户端传递密钥，不把访问令牌或授权码写入日志。未完成应用配置时登录暂不可用，不能转成静默令牌接入。失败时保留既有环境和账号数据，按部署流程恢复上一个健康版本。
