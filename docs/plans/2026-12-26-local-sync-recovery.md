# π 本机云同步故障修复

内测用户开着 π 时，笔记本唤醒、网络切换或公网短暂断开后，已登录账号应能重新读取安装和授权信息。沿用现有启动和回到前台的入口、账号及本机存储。按用户授权仅调整 π 隧道的出站连接，只覆盖安装安卓调试版。保留合盖睡眠、全局代理、其他应用规则、系统路由、DNS、权限、凭据、API 和学习数据范围。电脑睡眠时单机无法提供公网服务。

## 现场证据（北京时间）

- Windows 12 月 26 日 18:14:22 合盖待机，21:02:05 开盖唤醒，21:04 至 22:50 守护程序因公网探测失败重启 10 次，Docker 应用未重启。
- 22:54、22:56、22:59 的 /v1/capabilities 有远端取消记录。无法由此确认每个请求的取消原因或用户看到的具体错误。
- 23:09:31 两条 QUIC 连接同时超时。真机探测复现 502，随后连续 530，本机 /ready 返回 503 且连接数为零。23:10:10 短暂重连，约 10 秒后再次断开。本地网关仍在毫秒级正常响应。
- 23:12 切换 HTTP/2，23:18 和 23:29 再次同时断连。23:29 的调试版提示与此吻合。FlClash 返回的两个合成地址随 WLAN 更具体路由的出现一起失去连接，现象与本机业务服务仍健康并存。合盖可以解释休眠时的失败，无法单独解释唤醒数小时后的中断。

## 处理与验证

- 保留原域名、端口、证书验证、VBS 和计划任务。仅为指定 cloudflared 进程路径和目标端口 7844 添加直连规则。隧道绑定物理网卡，使用两个区域的真实边缘地址，恢复自动协议选择。23:32:51 起该进程建立四条 QUIC 连接，已核对套接字。未重启 FlClash，未单独验证附加规则命中。静态边缘地址在供应商或版本变化时需要复核，见[运行手册](../engineering/local-runtime.md#direct-tunnel-transport-2026-12-26)。
- 守护程序在物理地址失效时为下次启动更新绑定。公网探测失败时保留仍有连接的进程，确认本地网关健康、重复探测确实为零连接、进程身份匹配且超过冷却期才尝试重启。23:46 和 23:48 本机探测超时，四条连接均保留，同期安卓端访问正常。
- Flutter 仅对内测前台同步的暂时网络或网关错误退避重试，首个瞬时故障静默，持续故障单次反馈。切后台、账号切换、销毁后不再为旧会话调度，返回前台立即尝试。拒绝登录、权限、格式和版本错误直接反馈。沿用原有按账号待删队列及其 404 成功语义，不自动重放非幂等写操作。无需新依赖或数据迁移。
- 读取安装信息时给响应头及数据停滞各 20 秒，正文最长两分钟，超时中止旧请求。调试日志只记录路径、状态、大小、耗时和重试结果。回滚客户端撤回本次调度、读取与会话隔离改动，主机按运行手册恢复备份和撤销单条规则。无需回滚数据或 Docker 镜像。

## 验收结果

- 提交前全量测试发现安装信息读取在市场及首页留下超时计时器。改为逐块等待响应，保留停滞和总时限，超时取消读取。安装项缺少有效标识时拒收整批，避免写入部分记录。复测时原 94 个失败用例均通过。

- 44 项 Flutter 测试通过，覆盖限流、下载慢与停滞、网关故障、退后台、切账号、登录和草稿队列。静态分析无错误或警告，保留 69 条提示。守护逻辑的 13 项模拟场景及物理地址变更模拟通过。未强制让生产电脑睡眠或断网。
- 真机连续 26 次公网健康检查均为 200，最慢约 13 秒。手机访问更新清单成功。23:33:10 到 23:50:26 服务端记录的 12 次安装信息请求均返回 200。电脑默认网络探测有过超时，单次校验进程经既有本地代理通过，23:50 默认网络也再次通过部署校验与更新清单检查。运行镜像及契约 54 未变。未改 Codex 或全局网络配置。
- 调试版签名与已安装版本相符，覆盖安装前在调试版私有空间留存账号文件副本。新包校验一致，冷启动与两次回前台均完成登录账号同步，均无需重试。同步后账号文件与覆盖前逐文件一致，两个 SQLite 库检查通过。正式版未更新，切回前台时服务端的安装信息请求两次返回 200，没有正式版客户端完成日志。
- 两个应用的绑定邮箱相同，包名与本地目录不同。各自的笔记页可见本机记录，正式版侧边栏仍显示学习任务和历史会话。同步安装信息不会在两包之间搬运学习资料。未清数据、合并账号或还原旧副本。应用私有副本无法防止卸载或清除应用数据。

## 参考（仅参考实现与接口）

- [cloudflared](https://github.com/cloudflare/cloudflared) 本机 2026.12.2，Apache-2.0。[协议选择](https://developers.cloudflare.com/tunnel/reference/run-parameters/)、[连接预检](https://developers.cloudflare.com/cloudflare-one/networks/connectors/cloudflare-tunnel/troubleshoot-tunnels/connectivity-prechecks/)与 [ready 源码](https://github.com/cloudflare/cloudflared/blob/master/metrics/readiness.go)用于区分本机出站失败和真实断连。
- [FlClash 0.8.96 附加规则](https://github.com/concord-net/FlClash/blob/v0.8.96/lib/common/task.dart#L220-L264)（GPL-3.0）及 [Mihomo 匹配规则](https://wiki.metacubex.one/config/rules/)用于限制进程与端口。[Cloudflare 端点](https://developers.cloudflare.com/cloudflare-one/networks/connectors/cloudflare-tunnel/configure-tunnels/tunnel-with-firewall/)用于校验两个区域的地址。
- [Dart http 1.6.0](https://github.com/dart-lang/http/blob/master/pkgs/http/lib/retry.dart)（BSD-3-Clause）参考退避和错误筛选，按 [RFC 9110 §9.2.2](https://datatracker.ietf.org/doc/html/rfc9110#section-9.2.2) 限制操作范围。[Flutter 3.47.5 生命周期](https://api.flutter.dev/flutter/widgets/WidgetsBindingObserver/didChangeAppLifecycleState.html)（BSD-3-Clause）沿用首页现有观察者。
