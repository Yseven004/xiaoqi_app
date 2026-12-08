# π 对话笔记插件实施记录

产品范围见[笔记插件简报](https://chatgpt.com/space/page_4b47c26c2d4c819193542384a3520e80)。插件经 π 公开市场安装，采用市场通用详情。笔记本封面通过独立宿主工具设置，相册与聊天共用本机保存操作。

| 需求 | 锁定接口和源码 | 现有集成与取舍 | 缺口和状态归属 |
| --- | --- | --- | --- |
| 加载公开插件并持续选择技能 | Genkit Middleware 1.0.2 `lib/src/skills_middleware.dart` 的 `skills(skillPaths:)`，Genkit 1.0.2 `lib/src/ai/agents/agent_core.dart` | 复用官方目录、安装和 `SelectedSkills`；「创建可视化」选择已安装组件 | 新能力包声明和宿主工具。目录管理发布版本，安装记录管理可用版本 |
| 聊天查找、编辑、合并和应用封面 | Genkit 1.0.2 `lib/src/ai/tool.dart` 的 `ToolResult.interrupt`，`lib/src/ai/agents/agent_core.dart` 的 `AgentInterrupt.respond` | 服务端 Genkit 继续使用正常工具循环。设备工具中断将已受约束的请求交给 Flutter，Flutter 回传实际执行结果 | 笔记和封面属于现有设备数据库。账号、笔记归属、重试回执和更新由设备校验；对话检查点由 Genkit 保存 |
| 新建和跨聊天续写时确认 | 服务端 `genkit_a2ui` 0.5.0 `lib/src/a2ui_middleware.dart` 支持 v0.9，客户端 `a2ui_core` 0.7.0、`a2ui_flutter` 0.3.0 的 `MessageProcessor` 和 `A2uiSurface` | 使用现有渲染协议与交互控件。客户端处理确认后才调用本机写入 | 本机管理确认的目标笔记和主题跳过记录，工具输出只返回已执行的结果 |
| 聊天预览后插入图表和素材 | 现有编辑器的附件、可视化和表格序列化，Genkit 任务产物引用 | 复用同一产物格式和附件存储，沿用现有交互 HTML 隔离与 SVG 校验 | 静态图、聊天预览和产物引用确认。任务产物由服务端保存，已插入块由编辑器保存 |

包复用来源、版本和许可证见简报。首版可视化与笔记指令再利用 Notion 和 Obsidian 的整理方式，宿主工具及原始素材由 π 提供。部署回滚沿用已验证的服务恢复点，包版本按安装身份保留，已有笔记和自定义封面继续沿用本机保存。
