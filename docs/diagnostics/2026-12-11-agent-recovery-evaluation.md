# π Agent 后台执行与评测

| 需求 | 锁定 SDK / 项目入口 | 复用、缺口与状态所有者 |
| --- | --- | --- |
| 掉线与服务重启 | Genkit Dart 1.0.2 的 Agent.action、AgentInit、SessionRunner.run，src/ai/agents/agent.dart 的 _resolveSession 与 _assertResumable | 已完成的快照由 CloudSessionStore 保存。附着流被杀时可能没有本轮快照。任务账本保留原始已鉴权输入和指定父快照以重放只读请求，结束后移除输入。不能从任意最新兄弟分支接手。 |
| 工具、撤权与暂停 | GenerateMiddleware.tool 和 ToolExecution 操作回执 | 执行前核对宿主只读工具名单、任务身份及当前会话权限。书籍等资源继续经过原工具的权限检查。用户主动暂停、未知副作用或新的写入要求均需人工继续。 |
| 用量与成本 | GenerateMiddleware.model 的 ModelResponse.usage | 任务拥有聚合计数。日志写请求、任务、会话、调用类型、耗时与已报告 token。费用仅在配置了对应模型的估算费率且有用量时计算。 |
| 质量评测 | Genkit defineEvaluator 与现有隔离 DevTools Flow | 评测对照标注和实际输出，按有判定依据的样本聚合。生产统计和调试数据集分开。 |

复用 Genkit 1.0.2（Apache-2.0）的发布源码，客户端与服务端锁文件一致。[Dart SDK 发布源码](https://pub.dev/packages/genkit/versions/1.0.2) · [Genkit 评测](https://genkit.dev/docs/evaluation/)

## 后台任务

当客户端主动进入后台或失联超过 60 秒，服务仅继续已授权的只读回合。宿主在真实工具分派前检查名称。书籍委派的子 Agent 只注册读取资料工具，沿用同一取消令牌与权限检查。设备会话撤销、书籍失效或换版、待处理的补充指令、未知操作和写操作会暂停任务。用户停止或后台暂停后，前台心跳不会重新执行。

生产入口 `bin/server.dart` 构造 `XiaoqiApi`。启动时按现有账本发现被打断的回合。生存中的 worker 每 10 秒续约，原 worker 的 35 秒租约到期后才允许接手。重放沿用原会话与指定的父快照。首轮必须验证该会话没有后续快照。原始输入在正式快照落盘后移除。状态不明的旧任务沿用旧版的中断处理。依赖设备瞬态记忆的任务在进程重启后需由用户继续，私有记忆不会被保存成重放输入。

## 运行数据

管理页读取 `GET /v1/agent/observability`。身份由业务认证提供，同一账号可看其账号任务，匿名设备仅能看其设备任务。返回各状态数量、最多 12 项近期任务、普通聊天模型上下文限额与已报告 token。快速选段解释没有业务任务 ID，其模型日志仅关联真实请求和会话。运营方可用 `XIAOQI_MODEL_USD_PER_MILLION` 提供按实际模型 ID 指定的美元估算费率，例如 `{"example-model":{"input":1,"output":2}}`。缺少费率或输入、输出 token 时不产生估价。汇总的 `usage_samples` 和 `cost_samples` 标明有完整数据的调用数。估价并非供应商账单。

## 在隔离环境评测

从 `xiaoqi_harness/genkit_server` 运行 `dart run tool/evaluate_agent.dart samples.jsonl`。每行包含独立的 `reference` 与 `output`。工具准确率比较整组实际调用与预期调用，知识与记忆召回率用命中的标注 ID 数除以标注数，引用准确率用正确引用数除以实际引用数。压缩仅在实际发生压缩时计算事实保留率。恢复需验证任务、会话、父快照、完成状态以及是否重复产生外部操作。各项先计算每个用例的结果，再按有证据的用例平均。没有观测时返回零样本及 null。

现有 Genkit Developer UI 的 `xiaoqi_agent_dev_test` 和 `pi_context_retention` Flow 会返回 `evaluation_evidence`。为数据行单独填写 `reference` 后即可使用 `pi/tool_accuracy` 等六个评测器。仅将脱敏合成数据交给离线 CLI。客户端记忆、知识检索和服务端恢复的专项测试支持通过 `PI_AGENT_EVAL_JSONL` 追加本次真实观察。恢复测试使用可控模型替身，真机表现另行验收。

2026-12-11 本地 CLI 汇合 6 个隔离场景。工具选择、知识召回、记忆召回、压缩保留、恢复各有 1 个可评分样本，引用有 2 个。每项均为 1.0。压缩用例验证真实供应商的回答涵盖原始目标、纠正后的决策与约束，Trace 为 `0d71fe7410aa8f5292a6544804ddd915`。工具选择与其中一个引用样本复用了上一阶段长材料追问的 DeepSeek 快照，核对实际调用名、上一轮独立来源回执与最终正文的来源链接。其余样本来自本轮。样本量仅覆盖列出的回归场景。
