# 内置插件与技能详情

2026 年 12 月 1 日确认的 11 页预览覆盖内置插件、独立技能和插件附带的技能。当前条目以 Flutter 内置目录和服务端技能注册为准。笔记编辑器入口见[编辑器方案](../../plans/2026-12-05-note-editor-plugin-backend.md)。微信读书不接入。

Flutter 沿用市场详情的安全区、返回和固定底部按钮，正文手机左右 20 dp、平板 32 dp。标题下合并简介和「由［头像及作者名］开发」，作者行无底板或阴影。可使用的内置项有三个提示词模板，点提示词回填聊天。工具行显示调用标识和中文用途，统一复用 18 dp 扳手。技能默认使用 24 dp 拼图，上游图标保留原色。默认省略案例，有图时放在「信息」前。「信息」依次显示开发者、可用的 HTTPS 网站、实际版本、功能分类。页面切换用静态布局，遵循 DESIGN.md 的全局焦点规则。

## 能力映射

| 需求 | 版本与接口 | 现有集成与决策 | 缺口及归属 |
| --- | --- | --- | --- |
| 账号停用后不候选、不手动加载 | Flutter 与服务端 genkit 1.0.2，服务端 genkit_middleware 1.0.2。锁定源码 `lib/src/skills_middleware.dart` 的 `skills(skillPaths:)` 只从已暂存路径发现正文 | 复用当前内置技能文件生成、`skills` 和既有 `SkillToolRecoveryMiddleware` | 暂存和显式选择都需要状态判断。账号偏好由服务端现有 SQLite 文档保存，不进入会话快照 |
| 停用后，续接或运行中的下一次调用受约束 | genkit 1.0.2 `defineTool`、`SessionRunner` 与快照契约 | 复用内置宿主工具及现有权限、副作用记录；在关联工具执行前取当前偏好。保留通用工具和原始历史 | SDK 不保存账号级偏好，恢复阶段重读服务端状态；在途副作用仍由现有记录对账 |
| 执行原生插件 | Flutter 路由及现有书库、画板、找书、附件转换 | 复用宿主已存在的功能入口。工具栏只列 Agent 注册过且流程使用的精确名称 | 书库、画板、附件的生命周期仍由原页面和服务拥有 |
| 样例、图片和作者 | Flutter 详情页、现有展示资料和导入来源 | 优先用结构化字段，图片未配置时省略区块。原生模板点按复用聊天草稿 | 无作者页来源时保留署名；内置作者页展示对应已确认目录 |

公用工具仍可执行一般操作。对已停用的显式内置技能提示重新启用；保留当前请求文字、历史版本与已产生的产物。错误状态包括未登录、状态读取或保存失败、缺附件、转换失败和打开网站失败。回滚沿用当前发布脚本，账号开关是新增偏好文档，默认启用，原有笔记与书库数据不迁移。

上游参考和归属见 [原有能力计划](../../plans/2026-11-30-agent-capabilities-v1-implementation.md) 及 [MarkItDown](https://github.com/microsoft/markitdown)。自动化、视觉对照和真机状态分别记录。

## 图标资产

| 图标 | 来源与边界 | 显示与消费位置 |
| --- | --- | --- |
| `assets/icons/extension_market/microsoft.svg` | [Microsoft 出品的开源站点标志](https://github.com/microsoft/opensource.microsoft.com/blob/main/src/assets/images/Microsoft_logo.svg)中的四色图形，原路径、颜色和正方形边界，viewBox 为 `0 0 129 129` | 文档转换条目和详情白底图标，列表 40 dp 容器，详情 68 dp |
| `assets/icons/extension_market/anthropic.svg` | [Anthropic 官网](https://www.anthropic.com/)标志中的原始 A 字形，viewBox 为 `0 0 64 64` | Create Skill 来源标识，同尺寸 |
| `assets/icons/extension_market/vercel.svg` | 复用市场已有 SVG，相关许可证见同目录清单，viewBox 为 `0 0 24 24` | Find Skills 来源标识，同尺寸 |
| `assets/icons/capabilities/extension.svg` | 复用已有拼图，viewBox 为 `0 -960 960 960` | 默认技能图标，列表、详情和插件组件行 |
| `assets/images/reading_sidebar_wrench.svg` | 已有 Phosphor Wrench Regular，MIT，viewBox 为 `0 0 256 256` | 工具行，20 dp，独立阅读语义由工具名称提供 |

官方图标和原有图形在预览中确认。Flutter 同状态截图和真机验收待执行。

## 验证记录

2026-12-01 本地服务端静态分析通过。现有真 API Agent 安装、调度、恢复和分支回归通过；新增测试覆盖了账号及租户隔离、停用后的暂存目录和启用恢复。使用锁定的 MarkItDown 0.1.9 和 Python 3.11 运行三个实际 worker 用例，验证文档 Markdown 导出、不同租户的 404 和阅读专用附件的拒绝。测试使用隔离数据。
