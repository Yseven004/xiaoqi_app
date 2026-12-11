# 小七 Genkit Dart 单机部署

当前部署包含 Dart API、私有 Docker 沙箱执行器和 Caddy。Dart 服务提供兼容 Flutter 的 HTTP API，并在容器内提供 Genkit MCP；Caddy 负责公开 HTTPS、转发 API，并在转发 `/mcp` 前检查现有单人登录会话。沙箱执行器只在服务器内部接收任务，唯一能访问 Docker socket 的是这个受限执行器；用户代码容器不会拿到 socket 或主机目录。没有管理后台，模型、邮件、图片和沙箱配置全部从服务器环境变量读取。

Flutter 继续使用原有 HTTP 协议，不需要升级 Flutter 或添加 Genkit Flutter 客户端依赖。技能和草稿的本地数据仍由 Flutter 保存；服务端保留已有云端同步 API 与 SQLite 文档/对象格式。

## 服务器配置

在服务器进入 `xiaoqi_harness/deploy`，复制示例并编辑仅存于服务器的文件：

```sh
cp single-server.env.example single-server.env
chmod 600 single-server.env
```

至少填写单人邮箱登录、SMTP、`CAPABILITY_AUTH_CODE_PEPPER` 和 `DEEPSEEK_API_KEY`。对话统一使用 DeepSeek V4.1 Flash。补全接口的温度由 `XIAOQI_TEXT_TEMPERATURE` 控制，密钥只保存在服务器。

联网搜索和用户粘贴网页后的正文抓取使用 DeepSeek 原生 Search/Fetch API，服务器配置 `DEEPSEEK_API_KEY`；默认地址为 `https://api.deepseek.com/v1`，可用 `DEEPSEEK_SEARCH_BASE_URL` 覆盖。Search 只发送最短查询词并只引用接口返回的真实 URL 来源；未配置、接口失败或没有可验证来源时，会明确报告失败，不会切换服务商或伪造来源。官方原始 API 当前按成功请求计费（Search 与 Fetch 均为 5 元/千次），不要把“DeepSeek Harness / Claude Code / Codex 的服务端工具暂免”当作本应用原始 API 调用的免费额度。

要启用聊天中的图片生成，还要在服务器的 `single-server.env` 配置火山引擎 Ark `ARK_API_KEY`。默认图片模型为 Seedream 5.0 Lite（模型 ID：`doubao-seedream-5-0-260128`），API 地址可用 `ARK_IMAGE_API_URL` 覆盖。不要把密钥放进客户端或提交到仓库；未配置时，生图请求会返回“服务器未配置 ARK_API_KEY”。首次部署时，在服务器上生成沙箱执行器内部令牌：

```sh
sed -i "s/^SANDBOX_RUNNER_TOKEN=.*/SANDBOX_RUNNER_TOKEN=$(openssl rand -hex 32)/" single-server.env
```

令牌只保存在服务器的 `single-server.env`。`XIAOQI_PUBLIC_HOST` 设为已经指向这台 ECS 的域名；示例使用 `47-76-60-77.sslip.io`。密钥不返回 Flutter，也不要提交 `single-server.env`。

扫码查书通过已鉴权的 `/v1/book-metadata/isbn` 上传校验后的 ISBN。可在服务器私有环境文件配置 `TANSHU_PROXY_ENDPOINT` 和 `TANSHU_PROXY_TOKEN` 启用原 ISBN 网关。网关未配置或暂时不可用时，复用服务端已接入的 [Open Library 版本书目](https://openlibrary.org/dev/docs/api/search)和 Internet Archive 书目，只返回 ISBN 一致的记录。联调所用的网关配置放在本机 `private/models.local.env`，由 Genkit 启动脚本读取。Android 的 `CAPABILITIES_BASE_URL` 填写 π 服务地址。替换含密钥的旧安装包时，同步轮换暴露的凭据，再检查模型和扫码服务。

## 一键部署与自动恢复

在单人开发阶段，AI 修改了服务端代码、部署配置或客户端/服务端接口后，应在测试通过后自动运行下面的命令，不需要用户手动部署。只改 Flutter 界面、文档或测试时不部署：

```powershell
powershell -ExecutionPolicy Bypass -File .\xiaoqi_harness\deploy\deploy_current.ps1
```

这个命令保留为 AI 的标准入口和紧急手工入口。AI 必须根据实际代码差异判断是否需要部署，并在交付时明确说明“已部署并验证”或“不需要部署”及原因。

已审核和检查的完整版本先正常提交、推送到 `main`。GitHub Actions 相对最近成功且支持累计检查的基线选择检查范围；失败后的补丁仍包含此前未验证改动。首次启用新检查规则时执行完整基线。四个组件分别按源码输入和基础镜像身份计算指纹，复用最近已验证成品中指纹一致的镜像，只构建变化或缺失的组件。每份成品仍包含完整四组件、当前 main 源码、实际组件来源、镜像 ID 和 SHA256 清单；导出后重新导入并核对。能力包独立发布，Flutter 界面或文档改动不触发服务端发布。

部署入口要求工作区干净、本机 main 与 origin/main 完全一致；它不会自动暂存、提交或推送代码。脚本先检查线上空间、内存、架构和当前健康，再等待当前 main 的精确提交对应的成品。若成品已过期，会仅对相同 main 提交触发一次手动构建；构建失败、main 中途变化或成品来源不一致时，在切换前停止。线上服务器不再编译，也不会隐式构建镜像。

构建成品通过短期 HTTPS 下载链接交给 ECS。服务器验证成品来源提交、版本、哈希和镜像 ID，然后运行合成探针，保存上一版源码、镜像和数据，再切换；健康、公网版本或数据核对失败时自动恢复上一版。任务独立于云助手连接执行，控制器丢线不取消部署，也不清理活动输入。完整日志在 `/opt/xiaoqi-single-server/logs/<release>.log`（权限 0600），完成后下载到本机 `.codex-artifacts/deploy/`。服务器保留最近七份日志。整个切换过程持有锁，重复部署会明确拒绝。

切换与数据核对期间只开放 `/health`。业务请求暂时返回 503、错误码 `service_maintenance` 和 `Retry-After`，让客户端提示服务更新。核对和恢复点提交后恢复业务访问，避免新写入被回滚覆盖。当前构建机与 ECS 均使用 containerd 存储，上传前必须通过镜像删除和重新导入校验。实际运行来源记录在 `current/.xiaoqi-artifact.json`。

成功后只保留当前运行版本和一份 `latest-good` 应急恢复点，清理旧项目镜像标签、构建缓存和已结束的旧上传。服务器密钥始终留在 `/opt/xiaoqi-single-server/config/single-server.env`，不会进入仓库、Actions 或发布包；本机 Git Credential Manager 的 GitHub 凭据只在内存使用，ECS 仅取得单个成品的短期下载链接。

需要手工查看或恢复时，通过阿里云助手执行服务器上的固定脚本：

```sh
/opt/xiaoqi-single-server/release_manager.sh status
/opt/xiaoqi-single-server/release_manager.sh rollback
```

不要使用 `docker compose down -v`，它会删除业务数据卷。

Genkit 服务复用现有 `xiaoqi-data` 卷，SQLite 表结构及 `objects/` 文件布局保持一致，不复制或重写用户数据。Compose 只声明业务数据卷和 Caddy 证书卷。不要用 `docker compose down -v` 删除这些卷。代码执行镜像由独立构建环境生成；每个任务使用独立容器、临时卷和网络。默认网络关闭；用户为任务授权域名后，执行器才会创建该任务专属网络和 Squid 出口代理，代理只放行授权域名的 80/443 端口。任务结束或取消时会删除容器、代理、网络和临时卷。

沙箱容器使用非 root 用户、只读根文件系统、只挂载自己的任务卷、移除 Linux capabilities，并设置进程数、内存、CPU 和日志上限。Docker 容器仍共享 ECS 的 Linux 内核，隔离强度低于独立虚拟机；执行器的 Docker socket 权限等同于主机管理权限，因此不要把执行器端口公开给互联网或把 socket 挂载给 Dart API、MCP 或用户代码。

Agent 会话使用 `on`、`off` 两种联网模式；新会话和缺省值为 `off`，旧会话中的 `auto` 按 `off` 读取。开启时，Agent 只在事实请求需要实时资料时优先搜索，问候和纯创作不强制搜索。关闭时，普通聊天和普通代码执行不能联网；当前账号、技能版本均通过校验的技能，确需联网才能完成本任务时，可以为一次网页搜索或脚本 / Python 执行临时联网。搜索调用须带技能 ID 和用途；代码执行还须声明精确域名和用途。脚本域名仅传入本次执行创建的 Squid 代理，不写入任务的持久允许列表；该次执行结束或取消时，执行器清除临时容器、代理、网络与卷。手动切换会话开关时，API 先更新任务策略；切换到 `off` 会调用私有 runner 终止该任务正在运行的代理，并短暂记录拒绝状态，避免排队中的执行请求在关闭后重建代理。运行中的本地计算可以继续；若撤销失败，API 会返回服务错误并记录失败事件，不会报告撤销成功。

## 验证与故障恢复

服务器发布只运行与服务端或执行组件改动相符的检查；学习能力包的说明、脚本和素材改动由 `Yseven004/xiaoqi-capabilities` 的独立检查与发布流程验证，不触发小七服务镜像重建。过去针对原生学习插件的单次发布豁免已由能力包独立维护方案取代。

部署入口默认使用与 `Region` 对应的 ECS 区域端点（香港为 `ecs.cn-hongkong.aliyuncs.com`），仍可通过 `-Endpoint` 显式覆盖。创建远程目录和上传文件前，先执行可重试的认证只读 `DescribeInstances` 检查；检查失败时不发送远程写命令，也不发送清理命令。`RunCommand`、上传和发布启动仍不自动重试，避免网络超时后重复执行。

本机若使用 FlClash 等虚拟 DNS，解析出的虚拟地址必须经对应隧道路由。若出现虚拟网段经 WLAN 网关的更具体路由，TLS 会超时。本次观察到 `28.0.0.0/24 -> WLAN` 冲突路由会重复出现，单次删除不足以修复。阿里云 CLI 未显式配置 HTTP(S) 代理时，部署入口现在复用 Windows 已启用的无凭据本地 HTTP 代理（仅 localhost/127.0.0.1），绕过对该虚拟 IP 直连路由的依赖；显式环境变量优先，每次 CLI 调用后恢复环境。认证只读查询已验证此路径。脚本不会启动代理、修改全局代理或系统路由，也不会关闭证书校验。

目标服务器应验证 `/health`、邮箱登录、连续聊天与流式事件、任务取消/恢复、技能云同步和草稿冲突、MCP 登录鉴权，以及容器重启后的数据读取。笔记分析、图片笔记分析、文字改写和会话标题通过带邮箱会话鉴权的 `/v1/chat/completions` 进入 Genkit；模型密钥只从服务器环境读取。代码执行还应验证 Python、JavaScript、TypeScript、默认断网、未授权域名被拒、已授权域名可访问、取消后资源清理和产物下载；沙箱无需第三方账号或服务密钥。图片生成验收推迟到本次架构迁移完成后。

每次成功部署后只保留一份 `latest-good`。手工执行 `release_manager.sh rollback` 会先备份并核对当前数据，再恢复上一版源码和四个业务镜像；聊天、笔记、附件及执行记录保持原样。激活失败时仍会在写入闸门内按备份恢复旧数据，并通过健康与数据核对后才恢复流量。这个机制处理“新代码或新镜像部署失败”；如果整台 ECS 或云盘损坏，仍需阿里云磁盘快照等异机备份，项目脚本无法从已经丢失的磁盘自行恢复。

## 参考资料

| 来源 | 查阅时间 | 用途 |
| --- | --- | --- |
| [Genkit Dart Agents](https://genkit.dev/docs/dart/agents/overview/) | 2026-10-09 | Dart Agent API；Beta API 固定版本并由 `XiaoqiAgentRuntime` 隔离 |
| [Genkit Dart middleware](https://genkit.dev/docs/dart/middleware/) and [source](https://github.com/genkit-ai/genkit-dart) | 2026-10-11 | `genkit_middleware 1.0.0`（Apache-2.0）；复用官方 Skills middleware 与 `use_skill` 按需加载，不复制技能运行框架 |
| [Genkit A2UI](https://genkit.dev/docs/agents/a2ui/) and [Flutter GenUI](https://github.com/flutter/genui) | 2026-10-11 | `genkit_a2ui 0.4.0`（Apache-2.0）、`genui 0.10.4`（BSD-3-Clause）、`a2ui_core 0.1.1`（Apache-2.0）；复用官方 middleware、受限目录、`SurfaceController` 和 action 消息 |
| [DeepSeek 网页搜索与抓取](https://api-docs.deepseek.com/zh-cn/guides/search/) | 2026-10-17 | 按官方 Search/Fetch 原始 JSON 契约接入；自动化契约测试覆盖请求字段、正文和真实 URL 来源校验 |
| [Genkit Dart on pub.dev](https://pub.dev/packages/genkit/versions) | 2026-10-09 | Genkit 1.0.0 与 Dart SDK 版本约束 |
| [Genkit MCP Dart](https://pub.dev/documentation/genkit_mcp/latest/) | 2026-10-09 | 服务端 MCP tools、resources 与 prompts |
| [Docker Compose volumes](https://docs.docker.com/reference/compose-file/volumes/) | 2026-10-09 | 命名卷持久化行为 |
| [Docker Engine security](https://docs.docker.com/engine/security/) | 2026-10-10 | Docker socket 权限与容器隔离边界 |
| [Docker resource constraints](https://docs.docker.com/engine/containers/resource_constraints/) | 2026-10-10 | 沙箱内存与 CPU 限制 |
| [Squid `http_access`](https://www.squid-cache.org/Doc/config/http_access/) | 2026-10-10 | 每个任务的域名访问控制 |

### 从已审核提交到后端发布

工作区已经提交、干净且处于 `main` 时，可以在项目根目录运行
`./xiaoqi_harness/deploy/deploy_current.ps1 -Push`。它只正常推送已审核的
准确提交，不自动提交文件、不强推、不跳过 Git hooks；随后跟踪该提交的
GitHub 成品。已推送时继续使用原命令（不带 `-Push`）。遇到模糊的推送/
云助手错误，先核对已有推送或发布任务，再决定是否重试。

发布检查中的长依赖构建与其他 stdio 检查使用独立 runner、网络和任务记录，
可以重叠执行；两项真实超时检查不缩短，任一路失败仍会阻断发布。
发布包继续包含全部四个镜像。外层保持兼容格式，但不再重复压缩已压缩内容；
上一成品的解包和内容哈希合为一次读取。生产仍保留同一套镜像身份、备份、
健康与契约、数据核对及回滚检查。

比较耗时时，分别记录推送、GitHub 排队与每个 step、ECS 日志的
`PHASE=` 时间及恢复流量的时间。正常回归与会走完整镜像重建的发布分开比较，
不要把本地打包基准或并行节省的理论值当成线上实测。

服务端 Dart 检查先在独立 GitHub runner 上跑完，才开始拉取上一份成品、
加载镜像和打包。慢的 capability runtime 与 plugin agent runtime 测试分开排队，
每个分片内部保持原来的单并发；Dart 分析和 Python 文档转换检查仍跑一次。
任一必跑分片失败或取消都不产出发布包。检查策略更新后的第一次运行以完整
测试集建立基线，之后仍按累计改动选检查，失败或取消不能冲掉未验收的改动。

这两套测试每个场景仍独立启动 Dart 进程，只把重复编译的合成测试入口
改为每套编译一次，不共享环境、假服务端或运行时状态。需要复核旧执行方式时，
可用 `XIAOQI_TEST_COMPILE_FIXTURES=0 bash test/support/run_server_tests.sh` 重跑同一套测试。

普通客户端 UI 或文档提交用常规 Git 推送即可；不需要调用部署命令。部署仍
只接受 GitHub Actions 为目标 main 提交生成的成品，不在 ECS 编译。比较时间时，
以 `RELEASE_TIMING` 记录这次推送的起止，远端的 `PHASE=TRAFFIC_RESUMED`
只在代理实际重新放行后记录，最后仍核对 `DEPLOYMENT_VERIFIED`。
