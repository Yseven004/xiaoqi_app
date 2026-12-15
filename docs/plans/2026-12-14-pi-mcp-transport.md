# π 普通远程 MCP 的网络边界

适用于连接预览、会话和定时调用共用的 McpConnectionService.connect。沿用 [Harness 方案](2026-12-14-pi-harness.md) 和 [Genkit 接入基准](../diagnostics/2026-11-15-genkit-1.0-reuse-repair-plan.md)。不改隔离执行器、账号凭据、连接数据、OAuth 流程或客户端协议。

## 2026-12-14 实施前映射

已核对服务端 pubspec.lock 和 package_config，路径均相对已解析依赖的 lib 目录。

|需求|锁定版本和官方源码|现有路径与取舍|缺口和状态归属|
|---|---|---|---|
|沿用官方 MCP 生命周期|genkit_mcp 1.0.2 src/client/mcp_client.dart 的构造、_connect、_createTransport、enable、restart，genkit_mcp.dart 的 createMcpClient|现有 connect 仅先查公共 IP，然后将 URL 和可选 Bearer 交给官方传输。保留 ready、超时、通知和关闭，覆盖构造与两条重新创建传输的入口|McpServerConfig 没有 HTTP 客户端注入参数，公开的自定义传输只传 JSON，内部 McpDartClientTransport 未公开。Genkit 仍拥有协议、工具、会话和重连状态|
|所有请求经过受限客户端|mcp_dart 2.4.2 src/client/streamable_https.dart 第 375、387 行保存唯一 final http.Client，第 1251、1851、2898、3271 行均调用其 send，第 2716 行 close|复用 http 1.6.0 src/client.dart 的 runWithClient 和 Client 工厂，在 Genkit 创建每个传输时绑定。后续 POST、GET 事件流和重连、DELETE 和协议内 OAuth 请求均使用同一实例|默认连接会自行解析地址并可能跟随跳转。每个实例只服务其初始 HTTPS 来源，拒绝 Host 改写和所有重定向。无全局开关、无二次协议实现|
|校验和实际连接使用相同 IP|http 1.6.0 src/io_client.dart 的 IOClient.send，将 followRedirects 传入 dart:io HttpClient|沿用 McpConnectionService.publicClient 与 personal_api.dart 的做法。每次新建套接字禁用代理，校验全部解析结果，直接连接已审核 IP，TLS 校验原始主机名|保留现有预检，真实连接再检查，防止两次解析之间的地址变化。授权绑定仍由连接服务持有，网络客户端不缓存凭据|

## 来源和验证计划

- 直接复用 [Genkit](https://github.com/genkit-ai/genkit) 的 genkit_mcp 1.0.2（Apache-2.0）、[mcp_dart 2.4.2](https://pub.dev/packages/mcp_dart/versions/2.4.2)（MIT）、[dart-lang/http 1.6.0](https://github.com/dart-lang/http)（BSD-3-Clause）。[runWithClient](https://pub.dev/documentation/http/latest/http/runWithClient.html) 在线文档是 latest，签名以本机 1.6.0 为准。另核对 [HttpClient.connectionFactory](https://api.dart.dev/dart-io/HttpClient/connectionFactory.html)。未来官方公开 HTTP 客户端工厂时，可移除客户端子类及其 Zone 适配。
- 仅参考 [MCP 安全指南](https://modelcontextprotocol.io/specification/draft/basic/security_best_practices) 和 [OWASP 服务端请求防护](https://cheatsheetseries.owasp.org/cheatsheets/Server_Side_Request_Forgery_Prevention_Cheat_Sheet.html)，查阅于 2026-12-14。
- 验证原生 SDK 初始化、列表、调用、重连与关闭是否经过同一策略，隔离两个来源，拒绝跨源和同源重定向。使用本地合成响应，不输出凭据。失败沿用连接错误和重新授权入口，不能降级为无限制网络。无数据迁移，发布失败按原有服务紧急恢复流程回退。

## 本地结果

1. 落地范围为连接函数及其 import、新增 mcp_remote_transport.dart 和测试。原连接地址先经 parseRemoteUrl 和公共 DNS 预检，实际 HTTP 层使用 IOClient(publicClient(endpoint))。检查本机 dart-sdk/lib/_http/http_impl.dart 的连接分支，设置 connectionFactory 时使用它返回的套接字。原有工厂用 Socket.startConnect 连接校验后的地址，再以原域名执行 SecureSocket.secure。重用套接字时仍逐次核验来源并禁跳转。
2. 静态检查通过。mcp_remote_transport、mcp_connection_service、mcp_tool_directory、trusted_mcp_read_profiles 共 37 项通过。新测试以真实 Genkit 与 mcp_dart 配合隔离 HTTP 响应，最外层 Zone 禁止默认 HTTP。server/discover、initialize、初始化通知、GET 事件流请求、列表和调用均由内部客户端接收。首次连接、restart 和 disable/enable 分别创建客户端，验证关闭、并行来源隔离及握手重定向失败。额外直接检查了 GET、POST、DELETE 对同源和异源跳转的拒绝，代理和异常来源在建立套接字前失败。
3. 未使用第三方凭据或真实外部服务，未测试公网 DNS 切换、证书轮换或真实事件流断线回放。真实 IP 选择和 TLS 沿用现有套接字工厂并以源码核验，不能把合成 HTTP 回归当成外网验收。未改设备和部署。
