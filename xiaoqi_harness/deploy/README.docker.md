# 小七 Genkit Dart 单机部署

当前部署包含 Dart API、私有 Docker 沙箱执行器和本地 Caddy 网关。Dart 服务提供兼容 Flutter 的 HTTP API，并在容器内提供 Genkit MCP；本地 Caddy 网关负责转发 API 和更新站，并在转发 `/mcp` 前检查现有单人登录会话；公开 HTTPS 由 Cloudflare Tunnel 提供。沙箱执行器只在服务器内部接收任务，唯一能访问 Docker socket 的是这个受限执行器；用户代码容器不会拿到 socket 或主机目录。没有管理后台，模型、邮件、图片和沙箱配置全部从本地运行环境文件读取。

Flutter 继续使用原有 HTTP 协议，不需要升级 Flutter 或添加 Genkit Flutter 客户端依赖。技能和草稿的本地数据仍由 Flutter 保存；服务端保留已有云端同步 API 与 SQLite 文档/对象格式。

## 当前生产拓扑（2026-12-24）

π 服务现在运行在**本机 Windows** 上，不再使用阿里云 ECS 或云助手。发布规则见 [release.md](../../docs/engineering/release.md)，操作命令、故障签名和恢复步骤见 [local-runtime.md](../../docs/engineering/local-runtime.md)。

- 运行根目录：`D:\Pi-Runtime`（不是 Git 仓库）。
- Docker Desktop Compose 项目 `xiaoqi-single-server`，服务：`app`（`127.0.0.1:18180->8080`）、`gateway`（`127.0.0.1:18888->8080` 应用，`127.0.0.1:18889->8081` 更新站）、`sandbox-runner`。
- **活跃 Compose 目录**：`D:\Pi-Runtime\restore-2026-12-21-HK\current\deploy`，包含 `compose.yaml`、`compose.local.yaml`、`single-server.env`。`compose.local.yaml` 只存在于运行环境：它添加 `gateway` 服务（`xiaoqi-caddy:local`），映射 18888/18889 端口，并挂载 `D:/Pi-Runtime/caddy-local/Caddyfile` 与 `D:/Pi-Runtime/updates`。仓库里的 `compose.yaml` 没有 `gateway` 服务；不要只靠仓库的 Compose 文件重建生产栈。
- 公网入口：`D:\Cloudflared` 下的 Cloudflare Tunnel（隧道 `xiaoqi-local`）：`pi.xiaoqiapp.cn` -> `http://localhost:18888`，`updates.xiaoqiapp.cn` -> `http://localhost:18889`。隧道由 `start-tunnel.vbs` 启动，登录启动快捷方式 + 每 2 分钟的 `Xiaoqi Cloudflare Tunnel Watchdog` 计划任务兜底。
- 发布入口 `xiaoqi_harness/deploy/deploy_current.ps1` 现在只做**本机准备与校验**（等待精确提交的 GitHub 成品、校验、加载镜像、检查镜像身份），不会自行切换服务。激活、恢复点、数据验证、回滚、清理是 `docs/engineering/local-runtime.md` 中的手动步骤；准备完成后必须按该文档完成激活和验证，才能声称“已部署并验证”。
- 旧的阿里云 ECS 控制器已归档到 [legacy/](legacy/README.md)，不要再用于生产。历史 ECS 说明保留在 git 历史、`docs/architecture/release-flow-validation-2026-11-05.md` 与 `legacy/` 中。

## 运行环境与服务器配置（本机）

运行环境文件是 `D:\Pi-Runtime\restore-2026-12-21-HK\current\deploy\single-server.env`，只保存在本机，不要提交到仓库、GitHub 或成品。首次搭建或重建环境时从示例复制并编辑：

```powershell
Copy-Item .\xiaoqi_harness\deploy\single-server.env.example D:\Pi-Runtime\restore-2026-12-21-HK\current\deploy\single-server.env
# 把文件 ACL 限制为当前用户和管理员可读写；不要放进仓库或云盘同步目录。
```

仓库里被 `.gitignore` 忽略的 `xiaoqi_harness\deploy\single-server.env` 是迁移前的旧本地残留，不是生产配置，也不要使用或提交。

至少填写单人邮箱登录、SMTP、`CAPABILITY_AUTH_CODE_PEPPER` 和 `DEEPSEEK_API_KEY`。对话统一使用 DeepSeek V4.1 Flash。补全接口的温度由 `XIAOQI_TEXT_TEMPERATURE` 控制，密钥只保存在运行环境。

联网搜索和用户粘贴网页后的正文抓取使用 DeepSeek 原生 Search/Fetch API，服务器配置 `DEEPSEEK_API_KEY`；默认地址为 `https://api.deepseek.com/v1`，可用 `DEEPSEEK_SEARCH_BASE_URL` 覆盖。Search 只发送最短查询词并只引用接口返回的真实 URL 来源；未配置、接口失败或没有可验证来源时，会明确报告失败，不会切换服务商或伪造来源。官方原始 API 当前按成功请求计费（Search 与 Fetch 均为 5 元/千次），不要把“DeepSeek Harness / Claude Code / Codex 的服务端工具暂免”当作本应用原始 API 调用的免费额度。

要启用聊天中的图片生成，还要在运行环境配置火山引擎 Ark `ARK_API_KEY`。默认图片模型为 Seedream 5.0 Lite（模型 ID：`doubao-seedream-5-0-260128`），API 地址可用 `ARK_IMAGE_API_URL` 覆盖。不要把密钥放进客户端或提交到仓库；未配置时，生图请求会返回“服务器未配置 ARK_API_KEY”。首次部署时生成沙箱执行器内部令牌 `SANDBOX_RUNNER_TOKEN`（32 字节随机十六进制；旧 ECS 流程用 `openssl rand -hex 32`，本机可用 PowerShell 随机字节生成），令牌只写进运行环境文件。

`XIAOQI_PUBLIC_HOST` 设为 `pi.xiaoqiapp.cn`（Cloudflare Tunnel 的公网域名，不要再指向 ECS 或 `47-76-60-77.sslip.io`）。密钥不返回 Flutter，也不要提交 `single-server.env`。

扫码查书通过已鉴权的 `/v1/book-metadata/isbn` 上传校验后的 ISBN。可在运行环境配置 `TANSHU_PROXY_ENDPOINT` 和 `TANSHU_PROXY_TOKEN` 启用原 ISBN 网关。网关未配置或暂时不可用时，复用服务端已接入的 [Open Library 版本书目](https://openlibrary.org/dev/docs/api/search)和 Internet Archive 书目，只返回 ISBN 一致的记录。联调所用的网关配置放在本机 `private/models.local.env`，由 Genkit 启动脚本读取。Android 的 `CAPABILITIES_BASE_URL` 填写 `https://pi.xiaoqiapp.cn/v1`；更新清单地址为 `https://updates.xiaoqiapp.cn/latest.json`。替换含密钥的旧安装包时，同步轮换暴露的凭据，再检查模型和扫码服务。

## 本地发布入口

在单人开发阶段，AI 修改了服务端代码、部署配置或客户端/服务端接口后，应在测试通过后自动运行下面的命令，不需要用户手动部署。只改 Flutter 界面、文档或测试时不部署：

```powershell
powershell -ExecutionPolicy Bypass -File .\xiaoqi_harness\deploy\deploy_current.ps1
```

这个命令是 AI 的标准入口和紧急手工入口。它现在只做本机准备与校验：

- 要求工作区干净、本机 `main` 与 `origin/main` 完全一致，且客户端/服务端发布号和接口契约一致；`-Push` 只正常推送已审核提交，不自动暂存/提交、不强推、不跳过 hooks。
- 只读检查 Docker 引擎、活跃 Compose 目录、当前容器与本地健康、磁盘空间。
- 等待精确 `main` 提交的 GitHub Actions 成品，校验 GitHub digest/size 与提交身份，用 `xiaoqi_harness/deploy/download_artifact.py`（经校验的可续传下载器，仓库副本为准；原始副本在 `D:\Pi-Runtime\setup`）下载，用 `release_artifact.py unpack` 校验哈希、清单、源码与发布号，`docker load` 并逐个核对镜像 ID/OS/架构与 CI 清单。
- 不会改 `:local` 标签、重启容器、接触数据卷、修改隧道或执行 `docker compose up`。成功后打印填好提交号的激活、验证、回滚命令。
- `-Verify` 只读检查活跃清单、运行中的 app/runner 镜像 ID 以及 app/gateway/公网健康；不带 `-ExpectedCommit` 时检查当前 `main`，带 `-ExpectedCommit <sha>` 时检查该活跃提交（也用于回滚后的验证）。

准备完成后，按 [local-runtime.md](../../docs/engineering/local-runtime.md) 的 “Local release activation” 手动创建恢复点、切换并验证，按 “Rollback” 手动回滚。2026-12-22 的本机启用是手工完成的，目前没有经过验证的本机自动切换/回滚脚本；不要把未演练的自动化当成可依赖的恢复手段。

AI 必须根据实际代码差异判断是否需要部署，并在交付时明确说明“已部署并验证”或“不需要部署”及原因。只有准备、激活、健康检查、数据检查和公网验证全部通过后，才可以说“已部署并验证”；准备完成但尚未激活时不能说已部署。

### 构建成品与复用规则

已审核和检查的完整版本先正常提交、推送到 `main`。GitHub Actions（`.github/workflows/server-release.yml`）为精确 `main` 提交生成 `server-release` 成品；不创建单独构建分支或未提交源码快照。成品过期时只能对同一 `main` 提交用 `workflow_dispatch` 重建，绝不替换成其他分支或提交的成品；激活前重新检查 `main`。服务器/应用镜像由 CI 构建，不在本机回退编译服务端镜像（`xiaoqi-caddy:local` 只是本地 Caddy 静态包装镜像）。

GitHub Actions 相对最近成功且支持累计检查的基线选择检查范围；失败后的补丁仍包含此前未验证改动。首次启用新检查规则时执行完整基线。四个组件分别按源码输入和基础镜像身份计算指纹，复用最近已验证成品中指纹一致的镜像，只构建变化或缺失的组件。每份成品仍包含完整四组件、当前 main 源码、实际组件来源、镜像 ID 和 SHA256 清单；导出后重新导入并核对。能力包独立发布，Flutter 界面或文档改动不触发服务端发布。

发布检查中的长依赖构建与其他 stdio 检查使用独立 runner、网络和任务记录，可以重叠执行；两项真实超时检查不缩短，任一路失败仍会阻断发布。服务端 Dart 检查先在独立 GitHub runner 上跑完，才开始拉取上一份成品、加载镜像和打包。需要复核旧执行方式时，可用 `XIAOQI_TEST_COMPILE_FIXTURES=0 bash test/support/run_server_tests.sh` 重跑同一套测试。详细的历史构建/验证说明见 `docs/architecture/release-flow-validation-2026-11-05.md`（ECS 时期，仅作规则参考）。

### 数据、沙箱与运行约束

Genkit 服务复用现有 `xiaoqi-data` 卷（Compose 名为 `xiaoqi-single-server_xiaoqi-data`），SQLite 表结构及 `objects/` 文件布局保持一致，不复制或重写用户数据。Compose 只声明业务数据卷和 Caddy 证书卷。**不要用 `docker compose down -v` 删除这些卷**；它会删除业务数据卷。代码执行镜像由独立构建环境生成；每个任务使用独立容器、临时卷和网络。默认网络关闭；用户为任务授权域名后，执行器才会创建该任务专属网络和 Squid 出口代理，代理只放行授权域名的 80/443 端口。任务结束或取消时会删除容器、代理、网络和临时卷。

沙箱容器使用非 root 用户、只读根文件系统、只挂载自己的任务卷、移除 Linux capabilities，并设置进程数、内存、CPU 和日志上限。Docker 容器仍共享本机 Linux 内核，隔离强度低于独立虚拟机；执行器的 Docker socket 权限等同于主机管理权限，因此不要把执行器端口公开给互联网或把 socket 挂载给 Dart API、MCP 或用户代码。

Agent 会话使用 `on`、`off` 两种联网模式；新会话和缺省值为 `off`，旧会话中的 `auto` 按 `off` 读取。开启时，Agent 只在事实请求需要实时资料时优先搜索，问候和纯创作不强制搜索。关闭时，普通聊天和普通代码执行不能联网；当前账号、技能版本均通过校验的技能，确需联网才能完成本任务时，可以为一次网页搜索或脚本 / Python 执行临时联网。搜索调用须带技能 ID 和用途；代码执行还须声明精确域名和用途。脚本域名仅传入本次执行创建的 Squid 代理，不写入任务的持久允许列表；该次执行结束或取消时，执行器清除临时容器、代理、网络与卷。手动切换会话开关时，API 先更新任务策略；切换到 `off` 会调用私有 runner 终止该任务正在运行的代理，并短暂记录拒绝状态，避免排队中的执行请求在关闭后重建代理。运行中的本地计算可以继续；若撤销失败，API 会返回服务错误并记录失败事件，不会报告撤销成功。

## 验证与故障恢复

服务器发布只运行与服务端或执行组件改动相符的检查；学习能力包的说明、脚本和素材改动由 `Yseven004/xiaoqi-capabilities` 的独立检查与发布流程验证，不触发小七服务镜像重建。过去针对原生学习插件的单次发布豁免已由能力包独立维护方案取代。

本机发布的自动化边界、恢复点规则和回滚步骤见 [release.md](../../docs/engineering/release.md)；健康检查、隧道/看门狗、供电与休眠命令、常见故障签名见 [local-runtime.md](../../docs/engineering/local-runtime.md)。发布前必须确认 Docker 引擎可用、当前本机栈健康、本机与公网 `/health` 正常。公开入口依赖 Cloudflare Tunnel：HTTP 530 / Cloudflare error 1033 表示隧道不可用（先查 `cloudflared`、包装脚本和看门狗）；本地健康 200 而公网失败不是应用故障。`pi.xiaoqiapp.cn/health` 中 `release_id` 是旧 Android 标识，应核对 `deployed_release_id` 与 `api_contract_version`。

目标运行环境应验证 `/health`、邮箱登录、连续聊天与流式事件、任务取消/恢复、技能云同步和草稿冲突、MCP 登录鉴权，以及容器重启后的数据读取。笔记分析、图片笔记分析、文字改写和会话标题通过带邮箱会话鉴权的 `/v1/chat/completions` 进入 Genkit；模型密钥只从运行环境读取。代码执行还应验证 Python、JavaScript、TypeScript、默认断网、未授权域名被拒、已授权域名可访问、取消后资源清理和产物下载；沙箱无需第三方账号或服务密钥。

每次成功发布后只保留当前运行版本和一份 `:restore` 应急恢复点（恢复点目录、镜像标签、数据快照与清单）。本机回滚是手动的：先备份/核对当前数据，再恢复上一版镜像与配置；立即失败且未服务新流量的激活可同时恢复数据快照。聊天、笔记、附件及执行记录保持原样。旧的 ECS `release_manager.sh` 自动回滚与云助手机制已停用；如果整台本机或磁盘损坏，需要另行的异机/离线备份，项目脚本无法从已丢失的磁盘自行恢复。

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

### 从已审核提交到构建成品

工作区已经提交、干净且处于 `main` 时，可以在项目根目录运行 `./xiaoqi_harness/deploy/deploy_current.ps1 -Push`，它只正常推送已审核的准确提交，不自动提交文件、不强推、不跳过 Git hooks；随后本机入口等待该提交的 GitHub 成品并完成准备。已推送时继续使用不带 `-Push` 的命令。遇到模糊的推送错误，先核对已有推送或成品，再决定是否重试。普通客户端 UI 或文档提交用常规 Git 推送即可，不需要调用部署命令。发布仍只接受 GitHub Actions 为目标 `main` 提交生成的成品，不在本机制作服务端镜像；比较时间时不要把本地准备时间当作线上激活时间。

## 历史：阿里云 ECS 单机部署（已停用，仅存档）

旧生产由 GitHub Actions 成品经阿里云云助手（`SendFile`/`RunCommand`）投递到 ECS 的 `/opt/xiaoqi-single-server`，由 Linux `release_manager.sh` 做切换、`latest-good` 恢复点和自动回滚，公网域名曾为 `47-76-60-77.sslip.io`。2026-12-22 起生产已迁到本机 Windows + Docker Desktop + Cloudflare Tunnel，上述入口、脚本和域名都不再是当前流程。

- 旧控制器与测试：`xiaoqi_harness/deploy/legacy/`（见 [legacy/README.md](legacy/README.md)）。不要运行。
- 旧构建/验证规则记录：`docs/architecture/release-flow-validation-2026-11-05.md`、`docs/diagnostics/` 与 git 历史。
- `release_manager.sh`、`release_artifact.py`、`verify_store.py` 等仍留在 `xiaoqi_harness/deploy/`，因为 CI 成品格式和数据校验还在使用它们；它们的远端 Linux 部署用法是历史用法。
