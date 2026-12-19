# 官方工具管理与两项图书插件的初始停用

## 后续确认的范围

管理账号在设置的「管理」第三行进入「工具管理」。按确认的设置页卡片和市场开关，插件、技能分别排列。手机单列，平板复用市场双列规则。点开关直接保存，保存中防止重复提交，失败后重新核实并允许重试。管理员能重新打开，市场显示名称、红色「停用」和不可操作的灰色关闭开关。进入、返回、读屏、放大文字与静态占位沿用项目规范。

管理范围为官方内置 9 个插件和 5 个技能，排除 Agent 系统组件、个人作品、第三方安装和 MCP。默认只停用网上找书和 ISBN 扫描器。管理员设置对所有账号生效，个人开关只控制快捷菜单和自扩展入口，原有授权和设备设置保留。重新启用恢复个人偏好。停用阅读器、笔记编辑器时保留既有内容查看和导出，关闭对应的新增、编辑、伴读和 π 调用。子技能服从所属插件的有效状态。

初版按版本固定开关的设想由管理页取代。参考 [VS Code 的扩展策略](https://code.visualstudio.com/docs/enterprise/extensions)和 [OWASP 授权检查](https://cheatsheetseries.owasp.org/cheatsheets/Authorization_Cheat_Sheet.html)。用现有 CloudStore 独立保存全局策略和修订号，管理写入在鉴权后再次核实 owner，拒绝未知标识、过期写入和非管理账号。由原有内置设置接口附带目录状态。旧客户端可忽略新增字段，回退服务端缺少管理能力时禁止写入。客户端同步后刷新各入口，离线保留上次确认的可见性，服务端每次校验。断网设备不能即时收到调整。恢复只改管理开关，回退代码保留独立策略记录。

## 需求与判断

|可能的需求|看什么就能区分|
|---|---|
|隐藏入口|菜单看不到，用户仍能从聊天或旧链接发起操作。|
|临时停用（已确认）|市场仍能查到两个插件，开关关闭且不可操作，聊天和接口也不再执行。|
|下架|市场中找不到插件条目。|

“先关闭置灰”保留了开关的位置，用户又确认暂停聊天和服务端接口、保留数据与插件条目。因此选择临时停用。现有市场将两个条目都当作常驻开启，找书详情和子技能还会自动开启设备偏好。旧版聊天可以直接发起专用找书回合。

## 按对实现的影响排序

|术语与参考|含义和原话对应点|可直接交给开发的要求|
|---|---|---|
|1. [停用扩展（Disable）](https://code.visualstudio.com/docs/configure/extensions/extension-marketplace)|“先关闭”让已安装的功能停止运行，保留将来再用的可能。|保留两个插件的名称、图标和说明，不卸载、不清记录。|
|2. [功能总开关（Kill switch）](https://docs.getunleash.io/concepts/feature-flags)|“服务端一起暂停”让同一功能的所有调用受产品状态控制。|在两端共享可用状态，设备原本开启也不能越过暂停。|
|3. [允许的工具（Allowed tools）](https://developers.openai.com/api/docs/guides/function-calling)|“聊天调用”取决于当轮允许模型使用哪些工具。|撤下找书技能及两个专用工具，保留普通网页工具。|
|4. [HTTP 403 Forbidden](https://www.rfc-editor.org/rfc/rfc9110.html)|“接口暂停”表示服务理解请求并拒绝执行。|先鉴权，再拒绝查询、下载和改设置，旧客户端读取开关仍得到关闭。|
|5. [命令启用条件（enablement）](https://code.visualstudio.com/api/extension-guides/command)|“不能再打开”指从任一操作路径都不能触发该命令。|详情按钮、子技能和示例不能跳转或自动启用。|
|6. [菜单可见条件（when）](https://code.visualstudio.com/api/extension-guides/command)|“移除入口”决定一个选项是否出现在菜单内。|添加图书和已有书籍补正文时只展示本机、微信两项。|
|7. [深层链接（Deep linking）](https://docs.flutter.dev/ui/navigation/deep-linking)|“相关入口”还包括直接到详情页的旧链接。|打开旧链接也只能查看暂停说明。|
|8. [开关值（on/off）](https://api.flutter.dev/flutter/material/Switch-class.html)|“关闭”指定的是开关当前的值。|圆钮靠左，开关值为 false。|
|9. [禁用状态（disabled）](https://api.flutter.dev/flutter/material/Switch-class.html)|“置灰”表示此时无法操作控件。|使用现有灰色轨道，禁用点击、拖动和键盘切换。|
|10. [无障碍语义（Semantics）](https://api.flutter.dev/flutter/semantics/SemanticsProperties-class.html)|“关闭置灰”需要分别传达[开关值](https://api.flutter.dev/flutter/semantics/SemanticsProperties/toggled.html)和[可操作性](https://api.flutter.dev/flutter/semantics/SemanticsProperties/enabled.html)。|读屏可识别名称、已关闭和不可用。|

编辑器扩展管理把菜单可见性与命令启用条件分开。π 也分开处理，但还要覆盖聊天和 HTTP 调用。发布管理中的功能总开关让功能可以恢复。π 只需要随版本生效的两个值，无需增加远程配置服务。容易忽略的是旧结果卡片自动拉取、旧版详情重新开启、账号切换和重试带来的重复请求。

### 确认后的需求

暂时停用「网上找书」和「ISBN 扫描器」。市场条目可查看，开关锁定为灰色关闭态。移除知识库、新建阅读任务、已有书籍补正文及插件详情中的操作入口，包括扫码和手输 ISBN。聊天停用专用工具，服务端拦截旧请求。保留书籍正文、书号、阅读进度、历史消息、原设备偏好和其他导入方式。

## 依据与实施计划

2026-12-19 核对 [VS Code 1.100.0](https://github.com/microsoft/vscode/releases/tag/1.100.0)（[MIT](https://github.com/microsoft/vscode/blob/1.100.0/LICENSE.txt)）及 [Unleash 6.0.0](https://github.com/Unleash/unleash/releases/tag/v6.0.0)（[Apache 2.0](https://github.com/Unleash/unleash/blob/v6.0.0/LICENSE)）。只借鉴行为。直接沿用项目的 [Flutter 3.47.5](https://github.com/flutter/flutter/blob/3.47.5/LICENSE)（BSD-3-Clause）、[Genkit Dart 1.0.2](https://pub.dev/packages/genkit/versions/1.0.2)（Apache 2.0）和 pi_resources。参考上述 OpenAI 工具限制和 [Anthropic 的工具使用条件](https://platform.claude.com/docs/en/agents-and-tools/tool-use/define-tools)，执行资格在宿主判断。

|需求|官方接口及当前接入|缺口、取舍和状态归属|
|---|---|---|
|市场、导入及历史聊天|Flutter Switch、MarketRowSwitch、BookAddSourceCard、OnlineBookSearchResults|共享目录维护版本可用性。只读详情显示暂停说明，历史消息保留引用，不主动请求结果。无新相机权限或加载页。|
|停用聊天工具|两端锁文件均为 1.0.2。SDK lib/src/genkit_class.dart 的 defineTool、lib/src/experimental/agent_veneer.dart 的 tools，项目 agent_runtime.dart 的 bookSearchAllowed|沿用 BookSearchPlugin.enabled 限制工具注册、技能加载和执行。旧专用回合在进入模型前拒绝。会话、快照、取消、恢复、分支和工具身份继续归原有 Genkit 与宿主管理。|
|接口停用|现有鉴权、book-search-settings、book-searches 和 book-metadata/isbn|在调用第三方服务或写入前拒绝。保留 GET 设置的布尔响应与现有错误结构。停止请求也不能创建新记录。只用既有状态码和任务日志。|

无需新依赖或数据迁移。旧版仍可能展示原控件，服务端负责拒绝。回退到未支持管理的服务端会恢复其原有能力，不能用回退替代停用。

验收覆盖手机和平板同状态对比、放大文字、读屏、返回、取消、切换账号、历史记录、原有导入、旧客户端请求、未认证拒绝、无外部调用、普通聊天工具、专用回合与恢复分支。记录本地与线上证据时区分自动化、真机和生产验证。

## 实施记录与验收

- 两端共用 pi_resources 的官方目录。GET /v1/builtin-skill-settings 在原有字段外返回 official_tools 和 official_revision。PUT /v1/official-tools 只接受管理账号、官方 id、布尔 enabled 和整型 revision。服务端冲突返回 409。客户端重新读取核对结果，避免重试覆盖另一台设备保存的改动。旧服务端缺少管理字段时保留市场和个人操作，管理页提示暂不支持。接口版本仍为 54。
- 开关保存后本机更新。其他设备启动、回前台、进入市场或在前台每分钟刷新。离线只读最近缓存，无法即时撤回离线能力。服务端在鉴权后判断可用性，停用找书时取消活动查找与下载。未给系统 Agent、普通联网工具或第三方同名能力增加官方身份。
- 只读阅读保留正文、已有注释、阅读位置和既有导出路径。停用笔记编辑器时保留现有富文本、导出 PDF 与停用前的待保存编辑。停用超级笔记会同时限制其子技能，保留子技能自身的开关值。记忆管理控制设备记忆通道，手动上下文压缩独立于系统自动压缩。
- 已通过 216 项客户端测试和 131 项服务端测试，另以 Flutter 测试设备对照 390、800 宽度的管理页、市场及来源菜单。覆盖管理员与普通账号、跨账号生效、失败回读、重复点击、重新启用、个人隐藏、自扩展、原笔记查看和旧请求拒绝。Genkit 测试覆盖真实 HTTP 路由、工具暴露、旧找书回合、伴读和分支恢复。测试使用隔离身份，尚无实际管理账号和实体设备验收。发布结果以对应 CI 和部署记录为准。
