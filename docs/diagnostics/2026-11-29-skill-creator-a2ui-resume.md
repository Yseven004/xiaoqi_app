# 技能创建、A2UI 问答与任务恢复

范围依据为 [技能创建规格](../design/extension-market-v2/skill-authoring-confirmed-2026-10-23.md#1-已确认的用户闭环)和[问答面板规格](../design/agent-question-panel-v1.md)。信息足够时直接交付已有编辑器可打开的草稿。缺失的用户决定通过黑白问答浮层收集。结果卡留在原消息中，沿用原来的动作。停止后恢复原任务和待答步骤。

## 能力映射

| 需求 | 固定版本的接口与源码 | 接入与缺口 | 状态归属 |
| --- | --- | --- | --- |
| 创建、修改技能 | [Anthropic Skill Creator 公开版本](https://github.com/anthropics/skills/blob/8a1541c4a3ffa5a20a5a91de0dcf3f0bab1d1ef4/skills/skill-creator/SKILL.md)，Apache-2.0 | 复用需求访谈及草稿写作指引、现有草稿提取和编辑器。已有快照会话从当轮消息接收创建指引。试跑由用户触发，Claude Code 命令与评测执行器依赖其宿主。 | Genkit 会话承载对话。现有 `CapabilityStore` 管理草稿。 |
| 需要用户回答的问题 | Genkit Dart 1.0.2 `AgentResponse.toolRequests`、`AgentInterrupt.respond`、`AgentChat.resumeStream`，源码 `lib/src/ai/agents/agent_core.dart` 和 `lib/src/ai/generate.dart` | 复用 `ask_user`。从 SDK 的 tool request metadata 读取真实中断载荷，回答绑定原工具名称和引用。工具中断已经在服务器等待，停止只保存本地问答进度，继续时重新接上原中断。 | Genkit 快照保存工具中断。原会话消息保存题号、已填答案与本地暂停状态。 |
| A2UI 卡片展示及旧卡恢复 | 服务端 `genkit_a2ui` 0.5.0 `src/express.dart` 生成 v0.9。Flutter `a2ui_core` 0.7.0 `MessageProcessor` 和 `a2ui_flutter` 0.3.0 `A2uiSurface`。Genkit 1.0.2 `Agent.getSnapshot` / `AgentSnapshot.messages`。 | 现有面板、结果卡继续使用官方渲染及动作。补齐旧通用卡片的恢复，使用原快照内的 A2UI 数据和标准动作消息。旧版未持久化的未提交输入仅能恢复到服务器已收到的步骤。 | SDK 快照保存模型已输出的原卡及上下文。Flutter 主题控制显示，Surface 管理当前控件。 |
| 生成中停止与继续 | Genkit 1.0.2 `AgentChat.sendStream` 和 `AgentTurn.abort`，沿用小栖任务 API 及快照恢复标记 | 保留被取消的生成检查点和原任务关联。等待工具答案与恢复已输出的卡片分别走对应官方入口。 | 后端任务与快照负责执行状态和副作用，客户端负责触发操作。 |

沿用当前 App 与服务端已锁定依赖及 API 契约。核对范围包括新会话与已有分支、暂停和明确取消、答案提交、旧卡片续接、草稿交接与结果卡动作。若需回滚，随 Flutter 客户端版本一起回退这组改动，作者草稿与会话记录继续使用原存储格式。

## 验证记录

- 使用隔离数据通过本地小栖 API 检查旧确认卡、正式问答、运行中停止、权限中断、任务回合绑定和重连。旧卡读取快照时模型调用次数保持不变。点击原卡动作后继续同一会话，且服务端仍校验原任务、用户消息和材料绑定。
- 使用真实 `GenkitXiaoqiAgentRuntime`、真实 `ask_user` 和本机模拟模型供应商，验证工具中断的 `ref` 保持一致。提交用户答案后，现有 Agent 工具循环收到同一引用对应的工具响应，模型继续产出下一步。
- Flutter 回归用例覆盖内置技能资源、旧卡的任务归属和增量恢复、窄屏问答、下题与末题提交、暂停保留回答及打开阅读出处。此次代码改动仅涉及 Flutter 客户端，无需部署服务端。真机交互及真实供应商输出待验收。
- 最终 31 项 Flutter 回归和 5 项现有服务端回归通过。伴读涂鸦另有一项测试在当前工作树和修改前的 `f3fd486` 都得到相同结果，预期 1 笔，实际 2 笔。
