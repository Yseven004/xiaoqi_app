# 工具弹窗显示偏好 · 2026-12-15

## 用户确认与范围

登录用户在「我的」决定哪些入口显示。超级笔记加入快捷操作，沿用点击后在聊天中带入内置标签的交互。初始只显示创建工具、创建可视化、超级笔记和绘图。其余可调整的内置工具、个人插件和技能、MCP 连接器均需手动开启展示，同一个入口仅出现一次。普通插件、技能和已连接的 MCP 都可以隐藏。隐藏同时影响弹窗的搜索，不影响市场、添加、显式标签、历史会话、π 的自动发现或原有权限。卸载、授权失效和实际停用仍由原有安全检查处理。绘图和离线语音等本机功能维持原行为。

最终选择同账号跨设备同步，打开工具弹窗或管理页时更新，无轮询。旧停用项无需迁移。已核对用户授权的当前账号，没有仍安装且停用的项目，已删除记录保留同步标记。不能把其他账号的停用项自动启用或删除。先在本地开发与验证，生产服务保持原样。

## 能力映射与参考

| 需求 | 官方能力及本机源码 | 现有集成、复用和差距 | 状态归属 |
| --- | --- | --- | --- |
| 选择内置工具 | 两端锁定 genkit 1.0.2，lib/src/ai/agents/remote_agent.dart，agent_core.dart | 复用 builtin_skill、现有聊天标签和选中校验。仅补充菜单入口 | 客户端选择，服务端核对权限 |
| 自动调用、恢复和分支 | 服务端 genkit 1.0.2 的 lib/src/genkit_class.dart defineTool 与 genkit_mcp 1.0.2 的 lib/src/client/mcp_client.dart listTools，mcp_dart 2.4.2 | agent_runtime.dart 按安装、授权、版本和任务范围发现工具。隐藏入口不改工具、连接、审批、快照或操作日志，不增模型步骤 | 原 Agent、安装服务与连接服务 |
| 按账号隐藏入口 | Flutter shared_preferences 2.5.5 与项目已有 AccountStorage、CloudStore | 偏好属于应用 UI，复用已鉴权的设置读取和串行写入。独立存放与默认值不同的工具标识，不写入安装记录 | 服务端租户和账号，本机按账号缓存 |

参考 [VS Code 1.100.0](https://github.com/microsoft/vscode/releases/tag/1.100.0)（[MIT](https://github.com/microsoft/vscode/blob/1.100.0/LICENSE.txt)）[隐藏工具栏操作](https://code.visualstudio.com/docs/configure/custom-layout#_hide-items-in-tool-bars)，保留其他调用入口。参考 [OpenAI MCP 授权](https://platform.openai.com/docs/guides/tools-remote-mcp) 和 [Claude 工具调用](https://platform.claude.com/docs/en/agents-and-tools/tool-use/overview) 将权限和展示分开。在线资料查阅于 2026-12-15，仅参考交互与边界，未复制代码。

## 兼容、失败与验收

- 在已有设置响应增补 menu_overrides。每次只改一项，事务合并，更新同一项以最后一次保存为准。仅保存有界标识，不保存令牌、简介或图标。空集删除偏好文档。卸载时清理对应偏好。
- 旧客户端继续读取 settings，原启停操作保持兼容。旧服务没有新字段时只在本机记住选择并告知用户，升级后以云端为准。失败保留上次有效值，切换账号丢弃迟到结果。回滚无需迁移安装或凭据。 同一账号最多保存 512 个与默认值不同的工具标识。
- 验收覆盖快捷操作、可切换内置项、搜索、重开、关闭不改权限、跨设备与账号隔离、卸载、错误恢复、旧协议、手机和平板布局及开关语义。输入焦点和页面静态占位规则照旧。

## 本地结果

服务端 98 项测试和 Flutter 127 项测试通过，后者含两项临时渲染检查。已复查 360 和 800 dp 模拟布局。账号偏好跨设备模拟、连接发现和卸载失效、技能版本绑定、内置笔记和可视化独立显示均通过。服务端指定文件静态检查通过，客户端 53 条信息提示，无错误和警告。Flutter test device 热重载成功。未部署，未在真实设备之间验证。
