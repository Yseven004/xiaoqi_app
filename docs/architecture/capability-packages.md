# 官方能力包

## 能力运行时实施记录（2026-12-11）

本轮的验收场景是官方在固定发布仓库增加一个宿主已支持的包，用户刷新市场、手动安装、调用并切换保留版本。私人作品按账号保存，历史市场安装保留原发布身份。现有内测继续关闭个人作品公开发布。

| 需求 | 已核对的契约、状态归属 | 实施位置 |
| --- | --- | --- |
| 发现新包、撤回发布 | 固定仓库的 v1 索引、版本发布标签与归档摘要；CloudStore 保存已验证的目录 | 在 official_catalog 和 SkillMarket 处理发布身份，替换逐包写死的准入条件 |
| 安装、更新、回滚 | 每个租户的安装记录保存当前版本，版本记录指向不可变归档。工作保存实际使用的版本 | 复用安装和 version 接口，确认更新时校验安装修订号，切换版本时沿用账号、来源与权限 |
| 运行时发现与调用 | 客户端与服务端锁定 Genkit 1.0.2。服务端复用 SkillsMiddleware 的 use_skill、SessionRunner 和现有 defineTool 注册。MCP 使用 genkit_mcp 1.0.2 | SelectedSkills、工作选择范围、MCP 工具目录在每轮绑定候选，执行时检查安装、连接与动作授权 |
| 脚本、MCP 与展示 | 服务端 runner 管理脚本、隔离 stdio 与工作文件。远程 MCP 连接及凭据由账号持有；Flutter 使用现有市场、A2UI 组件及受约束的 MCP Apps 视图 | 保留现有执行器、操作日志和宿主。版本切换只改变新工作的默认包 |

参考基线包括 MCP Registry 的 v0.1 目录接口（Apache-2.0）、Anthropic 的 SKILL.md 包格式（各技能按目录许可证分发），以及 OpenAI 对远程 MCP 工具发现与审批的说明。上述项目仅作为设计参考。直接依赖以两端锁文件和已解析 Dart 源码为准，包括 `genkit-1.0.2/lib/src/core/dynamic_action_provider.dart` 和 `genkit_middleware-1.0.2/lib/src/skills_middleware.dart`。SDK 的动态目录接口可枚举动作，π 的账号安装记录还负责版本保留和授权，因此继续使用项目中已有的适配层。[MCP Registry](https://github.com/modelcontextprotocol/registry) · [Anthropic Skills](https://github.com/anthropics/skills) · [OpenAI MCP](https://developers.openai.com/api/docs/guides/tools-connectors-mcp)

移动端仍由安装包提供原生组件和系统权限入口。新包可交付数据、说明和服务端脚本，MCP Apps 的 HTML 在既有受限 WebView 中展示。提交应用商店前需按实际分发内容核对 Apple 2.5.2 及 4.7 对插件目录、授权、内容管理和原生 API 的要求，以及 Google Play 对外部可执行代码和解释型代码的规定。[Apple App Review Guidelines](https://developer.apple.com/app-store/review/guidelines/) · [Google Play Device and Network Abuse](https://support.google.com/googleplay/android-developer/answer/16559646)

π 负责界面、Agent、上下文、任务状态、通用工具、安装与授权，以及聊天、笔记和附件等用户数据。能力仓库存放专用说明、流程、脚本、模板、素材、依赖声明和发布记录。

## 仓库和包

源码与发布包由公开仓库 [`Yseven004/xiaoqi-capabilities`](https://github.com/Yseven004/xiaoqi-capabilities) 管理。以下四个历史包于 2026-11-30 列入产品退役范围。

| 包目录 | 展示名称 | 类型 |
| --- | --- | --- |
| `study-notes-studio` | 学霸笔记图 | skill |
| `book-to-skill` | Book to Skill | skill |
| `original-reading-annotations` | 原文批注 | plugin |
| `learning-notes-manager` | 学习笔记管家 | plugin |

`xiaoqi-capability.json` 声明稳定 ID、语义版本、宿主 API、所需工具、运行依赖和能力声明。`PROVENANCE.json` 与许可证随包发布。包发布校验源码提交、不可变版本标签、归档 SHA-256，并更新 `catalog.json`。

新发布的能力包在 `xiaoqi-capability.json` 填写 `short_description`，用一句话说明能完成什么。市场列表与详情页头部共用该字段，提交时将连续空白合并为单个空格，并按用户可见字符计数，上限为 24 字。详情页可以在使用示例下方展示单独填写的 `introduction` 或包的原始说明。`SKILL.md` 的 `description` 仍按技能文档规范编写，既有包继续沿用原有安装记录。

## 退役边界和验收

市场改版的发布标识为 `2026-12-11-capability-market`，继续采用 API 契约 54。新版宿主在 `/health` 声明 `capability_market_v2`。客户端据此启用分享、技能源码与 MCP 工具详情，并在同步新增展示字段前检查支持情况。兼容旧 Android 的健康响应保留原 `release_id`，部署脚本按 `deployed_release_id` 核对实际版本。联网授权与任务恢复沿用既有检查点格式。

退役作用于官方发布身份。发布索引撤下四项，宿主对已缓存的市场记录和已有安装执行同一规则。用户保留原有笔记、批注、图片和聊天记录。同名的私人作品按各自的发布和安装身份处理。

下架验收还要覆盖启动、回到前台、普通聊天、任务恢复、工具说明、错误提示、重试、旧标签和本地缓存。移除专属入口及后台任务，服务端注册和执行前复核权限。保留退役 ID 用于识别旧记录。已绑定的历史工作保留原归档和已有结果，不能再凭退役包发起新的设备写入。新账号、旧账号和本地数据库异常时均不得显示退役工具的系统提示。

| 需求 | 复用的入口和状态归属 | 验收 |
| --- | --- | --- |
| 市场下架 | 发布仓维护当前索引，服务端 `SkillMarket` 管理官方发布身份和安装，市场 API 从同一规则读取。 | 缓存仍有旧发布时，列表、搜索、详情、安装和检查更新均不能重新提供四项。 |
| 新任务移除四项 | Flutter 从安装记录生成菜单和待发送标签。服务端按本轮可用安装和版本生成 `SelectedSkills`，交给已锁定的 `genkit_middleware` 1.0.2 `SkillsMiddleware` 和 `use_skill`。 | 旧缓存、旧标签和自动发现均不能让新任务调用四项。其他能力仍可选择和调用。 |
| 保留旧任务 | 宿主保存工作绑定与归档。沿用 `genkit` 1.0.2 的 `SessionRunner`、会话和快照恢复。 | 已绑定的旧工作可按原有权限继续使用原版本。新工作不能据此获得绑定。历史消息、资料与产物继续可读。 |

版本来源为客户端及服务端 `pubspec.lock` 与 Pub 包 `genkit-1.0.2/lib/src/ai/agents/agent.dart`、`genkit_middleware-1.0.2/lib/src/skills_middleware.dart`。退役在市场、安装和候选构建时生效。版本索引记录显式撤回的包 ID，历史发布标签与校验值保留。服务端回滚沿用既有发布恢复点。[Genkit 1.0.2](https://pub.dev/packages/genkit/versions/1.0.2) · [Skills 中间件 1.0.2](https://pub.dev/packages/genkit_middleware/versions/1.0.2) · [官方发布目录](https://github.com/Yseven004/xiaoqi-capabilities/blob/8bf186ff067f9792e13b9d9bdcb063b363975566/catalog.json)

## 导入、更新和版本固定

小七只信任固定 GitHub 仓库索引。索引和归档经过 HTTPS 来源、大小、版本、清单及 SHA-256 校验；校验失败时保留当前目录和已安装包。索引暂不可用时继续使用上次已核验的本地目录。

检查新版和安装新版都由用户在现有能力管理入口手动发起。安装新版保留旧归档、安装身份、用户开关和权限状态；不会自动授权清单中声明的工具。撤销授权和停用仍立即生效。

每个任务把显式选中或自动发现的能力绑定到实际使用的版本。安装新版不改变现有任务绑定，新任务使用当前默认版本。管理入口可把已安装能力切回已保留版本；版本切换不回滚聊天、笔记、附件或进行中的任务。

## 宿主能力声明

### 包间依赖

Skill 和 Plugin 可以在归档根目录的 `xiaoqi-capability.json` 声明 `package_dependencies`。以下片段要求本账号先安装并启用官方 `conversation-notes` 的 1.0.0 版本。实际发布时使用目标包的真实版本。

```json
{
  "id": "my-reading-workflow",
  "version": "1.0.0",
  "package_dependencies": [
    {"source": "official", "id": "conversation-notes", "version": "1.0.0"}
  ]
}
```

| 依赖来源 | 需要填写的版本标识 |
| --- | --- |
| `official` | 官方包的稳定 ID 与精确版本。可额外填写 `sha256` 固定内容。 |
| 市场作品的 64 位 `publication_id` | 填在 `source`，同时填写包清单的 `id`、`version` 和目标版本的 `content_hash`（填写在 `sha256`）。详情中的作品 ID 能区分不同发布者。 |
| `installation` | 用于本账号的 ZIP、GitHub 导入或自创作品。额外填写安装记录的 `installation_id` 和版本的 `content_hash`（填写在 `sha256`）。换账号后需具备对应安装及完全相同的内容。 |

版本采用固定的三段非负整数。每个包最多声明 16 项，单次解析最多检查 64 条依赖边，嵌套深度至多 16 层。自引用和重复声明会导致包检查失败。两个已安装包互相引用时，受影响的能力保持不可用。

服务端按租户读取当前启用的版本，验证包身份、来源、内容及传递依赖。用户可先安装使用方，再补齐依赖。依赖被停用、卸载或切到不匹配版本后，Agent 目录、技能调用、包所绑定的 MCP 和 UI 扩展都会重新检查，切回匹配版本可恢复。缺少 UI 授权或 MCP 连接授权时还需分别授权。单独选择的 MCP 连接沿用自己的授权。服务端不会自动安装包。原有的 `.mcp.json` 和包内脚本运行依赖继续按各自协议解析。

包声明需要的宿主工具时，小七仍按既有权限流程检查和授权。只有从可信官方发布安装、用户启用并在当前工作中选中的具体版本，其宿主能力声明才参与路由。声明本身不创建授权，切回旧版本时也使用旧版本自己的声明。

首批没有独立运行的在线 MCP 服务。未来如有在线 MCP，代码与发布包仍放在能力仓库，服务部署位置单独登记；小七复用现有 MCP 连接和授权能力。

## 检查与发布边界

能力仓库分别检查包格式、脚本和素材；包的更新不触发小七服务镜像构建。小七服务改动按服务、执行器、代理和部署脚本的影响范围选择检查与组件构建。服务发布仍执行版本契约、数据核对、健康检查和自动回滚。生产部署授权与此文档无关，必须保持用户明确授权状态。
