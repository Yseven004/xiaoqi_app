# 上下文压缩快捷操作、自动记忆和找回邮箱

2026-12-16。本节替代下方旧版自然语言工具方案。仅在普通聊天主界面提供手动压缩。市场上原有的「在工具弹窗显示」就是唯一开关，开启后出现在绘图上方，保留市场插画，菜单用静态占用圆环和估算值。聊天复用该回复原有运行状态位置，仅显示「正在压缩上下文」或「上下文已压缩」。不加聊天消息、进度圈、耗时或百分比。回复、输出或准备发送时拒绝压缩，压缩时保留草稿并阻止各发送路径，失败或结束恢复。没有更早对话时保持原样。仍保留自动预算保护。自动更新记忆默认打开，保留用户主动关闭和远程使用的独立授权。账号页区分可绑定、已绑定和读取失败，保留验证码和账号归属要求，不新增解绑、换绑。

## 本轮能力对照与执行次序

核对客户端及服务端 lock 和 package_config，Genkit Dart 1.0.2，genkit_middleware 1.0.2，压缩包 @genkit-ai/middleware 0.12.0。直接复用 [Genkit](https://github.com/genkit-ai/genkit) Apache-2.0，官网 [中间件](https://genkit.dev/docs/js/middleware/) 为 JS，Dart 行为按安装源码。2026-12-16 参考 [OpenAI](https://developers.openai.com/api/docs/guides/compaction/) 的独立压缩、[Anthropic](https://platform.claude.com/docs/en/build-with-claude/compaction) 的历史摘要及 [OWASP](https://cheatsheetseries.owasp.org/cheatsheets/Authentication_Cheat_Sheet.html) 的敏感操作再验证，不复制外部代码。

| 需求 | 官方 API 及源码 | 现有接入 | 取舍与缺口 | 状态归属 |
|---|---|---|---|---|
| 禁止模型触发 | genkit_middleware/lib/src/skills_middleware.dart 的 use_skill 及 genkit/lib/src/ai/tool.dart | builtinCapabilitySkills 与手动工具 | 删除模型目录、预选、defineTool、恢复和子代理特例。宿主快捷操作复用 ToolMenuPreferences | 原账号市场开关 |
| 读取当前分支和占用 | genkit/lib/src/ai/agents/session.dart getSnapshot，middleware/src/context-compression.ts resolveCompressedHistory | CloudSessionStore、AgentContextBudget、模型窗口 | 增加鉴权只读请求，按菜单打开和快照变化读取有效历史估算，不累计历次调用量 | 账号范围内指定快照，不持久化另一份历史 |
| 无聊天轮次直接压缩 | 同上及 preserveOriginalMessages、summarize、genkit/lib/src/ai/agents/agent.dart 与 experimental_types.dart 的 SessionSnapshot 和 saveSnapshot | 官方压缩桥、同一无工具摘要调用和上下文预算 | 增加受保护的手动操作，保留最新完整轮和工具身份。只为有效缩短创建幂等子快照，父快照、任务和原文不改。停止、授权中断、恢复和再生成沿用原协议 | Genkit 会话与当前回复的快照引用，宿主只管理短时互斥 |
| 自动写入、邮箱 | 本机 AgentMemoryStore、设备工具、BetaAuth 和 /auth/me | 保留现有权限及验证码 | 无设置时允许自动更新，显式关闭保留。刷新邮箱归属并说明绑定状态 | 设备账号、服务端账号 |

仅新增兼容的 HTTP 操作，不加依赖和数据表，旧端原聊天可继续工作，旧服务未提供能力时不展示或提示不可用。操作失败、切换、超时、撤权不替换当前回复快照，重试复用相同成功结果。只传快照标识和统计，不输出原文、验证码或凭据。回滚先关闭入口再回退服务，保留官方快照格式。重点验收跨账号、并发、错误恢复、压缩前后分支、快捷操作、发送互斥、记忆偏好和邮箱验证码。按仓库规则分开记录本地验证、真机、发布及邮件投递结果。

## 合并与验收（2026-12-16）

用户已确认从 main 发布。保留新版定时任务、报告追问、菜单和旧客户端契约 54。两端产品标识同步到 2026-12-16-pi-agent。压缩只绑定当前回复的快照，沿用 Genkit 官方会话与工具身份。使用合成模型的 DevTools Flow 核对普通聊天、取消后继续及分支，未向模型注册手动压缩。独立 HTTP 回归覆盖跨账号、开关、并发、重复提交、压缩前后分支、工具配对和失败不覆盖。记忆设备工具仅在客户端协商并允许时可用。已绑定邮箱可查看用途和重新检查，未绑定通过验证码绑定。

合入后通过 161 项 Flutter 测试、77 项服务端测试、文档浏览器检查（19 篇、81 个锚点、4 个练习）、14 项发布相关 Python 测试及 PowerShell 控制器检查。服务端静态检查无问题，Flutter 无错误或警告，存在提示项。部署控制器遇到失效授权后立即停止，避免回显凭据。未以模拟测试代替真实邮箱投递、正式模型效果、分发安装包兼容或整机操作验收。服务激活及恢复点以发布任务记录为准。
