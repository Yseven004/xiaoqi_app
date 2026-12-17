# π 暂停与连续追问修复 · 2026-12-17

## 现场与边界

隔离复现先触发工作区保护错误。修复后，同样的三条追问全部收到并采用，原正文与澄清保存在同一任务。模拟模型等待期间手动暂停得到 aborted 快照，手动继续后原任务完成。服务端本地定向测试 84 项通过，改动文件静态检查通过。以上不代表手机、实际服务商或线上验证。

录屏中暂停等待约 6 秒。只读核对该时段的服务运行指标，暂停请求成功后原模型请求又等待约 5 秒。第二段追问已收到，服务端给出需要澄清的判断，随后任务失败。用隔离身份、模拟模型、真实 Genkit 开发 Flow 和任务接口复现。澄清进入 PluginHookMiddleware.model 时触发 ToolExecution.check 的工作区限制。该限制必须保留。

| 需求 | 现有能力与缺口 | 改动和状态归属 |
|---|---|---|
| 立即停住 | 两端 [Genkit Dart 1.0.2](https://pub.dev/packages/genkit/versions/1.0.2)，agent_core.dart 的 AgentTurn.abort 负责本地传输，agent.dart 的 SessionRunner 持有恢复快照。服务端已有任务取消令牌，但 TaskModelClient 只在发出请求前检查 | 通过 core/cancellation.dart 的 onCancel 关闭本轮专属 http 1.6.0 客户端，解除等待。保留原有取消、快照、外部副作用核实流程。客户端先停显示，继续或追问须等原任务确认，只处理最后的有效操作 |
| 多次暂停 | 现有 cancel 在已暂停时表示彻底取消，网络延迟时有误取消风险 | 可选 pause_only 限定只暂停运行中的任务，可附当前恢复点防止错停下一轮。老客户端省略参数仍用原语义。新客户端恢复时仍核对原任务，兼容回滚。保持接口版本 54 |
| 连续输入 | 项目已有 instructions 顺序回执、GenerateMiddleware.model、chat.sendStream。原来异步判断时又收到补充会带旧范围进入工具校验，澄清和取消也走工具路径 | 由原任务登记并按序采纳补充。更新期间新到的输入先合并。澄清和取消复用普通轮已有的文字反馈，交给原生消息与快照，绝不触发工具。已提交的操作不重放。展示依旧使用同一条回复和对应回执 |

参考 [Codex App Server 0.100.0](https://github.com/openai/codex/blob/rust-v0.100.0/codex-rs/app-server/README.md)（[Apache 2.0](https://github.com/openai/codex/blob/rust-v0.100.0/LICENSE)）、[OpenAI 当前回合追问和中断](https://developers.openai.com/codex/app-server/)及 [Anthropic 连续输入](https://code.claude.com/docs/en/agent-sdk/streaming-vs-single-mode)，2026-12-17 查阅。只参考回合绑定和中断行为，继续使用项目锁定的 Dart SDK。无新依赖、数据迁移或第二份执行记录。

验证覆盖模型首字前和流中、连点、切会话、弱网、同轮多条追问、澄清后再补充、取消、正常完成抢先、旧端请求、恢复、分支、工具身份与权限。历史只读兼容。失败时保留内容并核实任务，未知结果不自动重试。服务端沿用统一发布与单一应急恢复点，客户端可独立回退。
