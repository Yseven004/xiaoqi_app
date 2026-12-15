# π 长对话与技能加载

沿用[本次范围](2026-12-14-pi-scope.md)、[Harness 方案](2026-12-14-pi-harness.md)、[会话与恢复基准](../diagnostics/2026-11-15-genkit-1.0-reuse-repair-plan.md)和[官方压缩接入](../../xiaoqi_harness/genkit_server/context_compression/README.md)。管理全自动，无用量展示或新增模型预算上限。本轮只处理服务端上下文和已安装技能。客户端、协议、数据结构、现有硬件和模型窗口保护不变。

## 实施前映射

2026-12-14 核对两端 pubspec.lock 和已解析 package_config，客户端和服务端 genkit 1.0.2，服务端 genkit_middleware、genkit_mcp 1.0.2。下列 Dart 路径从已安装包的 lib 目录开始。Node 锁文件和已安装源码为 @genkit-ai/middleware 0.12.0、genkit 1.44.0。

|需求|官方接口与版本源码|现有接入与取舍|缺口和状态归属|
|---|---|---|---|
|精简历史，保留调用结果配对|genkit 1.0.2 src/ai/generate.dart 的 composedModel、currentRequest，src/ai/generate_types.dart 的 messages。官方 JS context-compression.ts 的 generate、model、preserveOriginalMessages|沿用 OfficialContextCompression、压缩阈值、工具缩短、摘要和失败回退。仅在能证明官方组件完全透传时省去进程启动。取消后释放订阅|_HistoryScopeMiddleware 先隐藏旧技能再把同一份内容写回会话，需把原始响应留在官方消息上。压缩标记由官方组件管理，Dart 仅隔离推理输入，无第二套历史|
|恢复、继续与分支|genkit 1.0.2 src/ai/agents/session.dart SessionStore，agent_core.dart respond、restart，generate.dart 的取消检查点|沿用现有快照和操作记录，保持同轮工具可用。取消后从最后可用检查点恢复，重新生成使用分支|历史技能正文不能因恢复而重新进入下一轮，工具 ref 和授权不随摘要改变。部分输出和推理缓存不作为恢复依据|
|大量已安装技能，按需提供正文|genkit_middleware 1.0.2 src/skills_middleware.dart 的目录扫描、use_skill，genkit 1.0.2 GenerateMiddleware.tool|复用 SelectedSkills、CloudStore.enabledCapabilityHints、getImmutable 的 select、官方 skills 和已有 beforeLoad。保留显式预载和 hook 校验|SDK 扫描文件获取简介，现有发现和暂存会解压所有资源。目录只提供技能头，命中后才暂存正文。为校验 YAML 与禁用隐式调用，旧包仍需读取 SKILL.md。账号、版本、停用和依赖由安装记录决定。缓存只在本轮有效|

## 来源及边界

- 直接复用 [Genkit 上游](https://github.com/genkit-ai/genkit) 的上述锁定版本，Apache-2.0。核对 [Dart 中间件](https://genkit.dev/docs/dart/middleware/)与 [JS 中间件](https://genkit.dev/docs/js/middleware/)，以已安装代码的实际签名为准。Dart 1.0.2 的 genkit_middleware 导出表没有 JS 中的 contextCompression，继续使用项目现有标准输入输出桥。官方 Dart 支持同等接口时可替换。
- 2026-12-14 查阅 [OpenAI 技能](https://developers.openai.com/codex/skills/)、[上下文压缩](https://developers.openai.com/api/docs/guides/compaction/)、[Anthropic 技能](https://platform.claude.com/docs/en/agents-and-tools/agent-skills/overview)、[压缩策略](https://platform.claude.com/docs/en/build-with-claude/compaction)。仅参考按需披露、保留近期轮次和延续任务的做法。供应商专属压缩对象和服务端会话均不接入，不增加模型阶段。

## 验收与回退

2026-12-14 压测追加的缺口。官方 0.12.0 源码 adjustForOvershoot 在超过两倍阈值时将 preserveRecent 降到两条。807 条历史中，末尾工具调用和结果占满两条，当前用户的撤权原话进入摘要后丢失。anchorUser 仅在特定截断路径启用。应在 Dart 模型视图中补回本轮实际用户消息与纠正，保持位于官方摘要之后和工具对之前，不增加会话消息，不改变摘要边界和权限。模型窗口守卫继续检查最终视图。若官方提供始终保留本轮请求的选项，删除这项适配。

大工具结果验证后追加。0.12.0 的 toolResponses.maxChars 仅在超过上下文阈值时用于较旧工具，独立硬保护默认 400,000 字符。原配置在截短旧结果后仍总是尝试摘要。启用同版本 skipSummarizationThreshold 的官方示例值 0.3，仅在节省至少 30% 且已低于阈值时跳过模型摘要。其余保留官方策略，真实模型输入仍经过 Dart 的混合语言估算和窗口保护。

验证短对话透传、长历史摘要与回退、匿名化前后记录、工具请求和结果、恢复与分支、错误输入、跨账号和旧版本、权限撤销、大目录靠后命中及资源按需读取。测试使用隔离数据，测试统计不记录正文。模型窗口不足继续走现有可操作错误。若性能或兼容性退化，可独立撤回短请求优化和技能暂存调整，保留原始消息保护。无需迁移，改动前已丢失的历史无法重建。

## 2026-12-14 本地验证

1. 复核改动。HistoryScopeMiddleware 仍挂在模型中间件，官方保存消息、标注压缩边界并管理工具配对。按工具消息顺序、部件位置、名称及 ref 恢复原回执，避免系统提示增减导致错位。当前用户原文只补回模型视图。技能目录仍使用官方 skills 和 use_skill，beforeLoad 完成权限与版本核对后才写完整暂存文件。未增加模型阶段、执行历史、存储或 API。
2. Dart 静态检查、格式检查、Node 语法检查和 git diff --check 通过。使用相同锁文件和源码目录的隔离测试包运行 context_scaling、agent_context_budget、selected_skills、capability_chain、turn_scope、skill_tool_recovery_middleware、agent_runtime，共 71 项通过。另跑 agent_capability_chat_api 三项通过，覆盖合成身份安装、设备中断与历史版本文件读取。后者为模拟供应商。
3. 实际 Node 压缩组件和模拟摘要。808 条消息含 201 对工具调用与结果，保留全部原始消息，后续分支投影 6 条，两次调用只生成一次摘要。本机一次合计 4,763 毫秒，含两个 Node 启动，仅为合成数据耗时。24,000 字符的旧工具结果在普通窗口保留原文，触发精简后无需摘要，重复投影保持精简。单条中文输入按本地估算 655,355 字正好可用，再加一字由模型硬窗口守卫拒绝。另测摘要期间取消、失败回退、伪造边界、跨轮相同 ref 和纠正。
4. SQLite 中写入 1,000 条安装记录，共用同一不可变测试包。按名称命中最后一项，128 条候选各读取 SKILL.md，没有展开资源或脚本正文。联跑目录生成耗时 159 毫秒，包含查询和组装，不含文件暂存、模型调用和真实网络。停用后读取正文及资料均拒绝。最后补充纠正消息去重标识检查，单独复跑 context_scaling 8 项通过。
5. 本地 Developer UI、Genkit CLI 1.45.0 和 xiaoqi_agent_dev_test Flow，合成身份调用真实 deepseek-flash。普通问题 23 加 19 得到 42，同一 session 先后分支得到 126 和 84，任务及快照独立。对应 API Trace 前缀 ce7ce19c、ebb20510、fc3942f3 均只有一次模型调用，19 个可用工具。两次取消延迟为 1,800 和 1,000 毫秒，均从 paused 到 completed，恢复沿用 task、session，新的 parent_snapshot_id 分别指向 abe9fa7a 和 330c7bc3 开头的暂停快照。只读场景的 duplicate_effects 均为 false。对应 API Trace 前缀 76625ebd、f24cfea2 和 036ddd1a、668423b3。检查了 trace:list 与 trace:get JSON。CLI 启动重复监听 4033 有告警，一次请求未生成证据，重新运行取到上述结果。原始 Trace 与正文不入库。未验证外部写入的幂等性、用户真实安装、设备或生产状态。
