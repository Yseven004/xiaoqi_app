# Android 17 内测版的本地开库与下架清理

录屏里侧栏报告 SQLite 编译错误，笔记和学习任务无法加载，聊天仍有回复。桌面使用 SQLite 3.38.5 执行原迁移，空库即可复现同一条错误。数据库打开失败还触发了启动时的全会话补写，空会话 ID 让已退役插件的错误出现在所有聊天中。

| 已确认要求 | 契约及已有实现 | 修复和状态归属 |
| --- | --- | --- |
| 新库和旧库都能打开 | sqflite 2.4.2+1 用设备 SQLite 执行创建和升级事务，两个入口都调用 upgradeTaskLibrary。3.39 之前不支持无分组的 HAVING | Flutter 继续用版本 45，在聚合表达式内判断唯一匹配。保留默认本、已移除任务、跨账号和显式关联的限制。侧栏保留重试，隐藏内部错误。 |
| 普通聊天、启动和恢复时不再出现已退役工具 | 旧客户端在启动和回前台时扫描所有聊天并全局补写。工具栏的退役过滤没有覆盖这条路径 | 移除常驻处理和专属状态栏。仅在明确选中有效包且有对应任务回执时处理该消息，按账号和回执去重，保留原笔记和历史。 |
| 退役工具不能再取得新写入权限 | 两端 genkit 1.0.2 的 lib/src/genkit_class.dart 中 defineTool 会注册工具。SelectedSkills 以官方安装、版本和显式选择检查权限，genkit_middleware 1.0.2 的 SkillsMiddleware 管理技能发现 | 服务端复用 OfficialPackageRetirements 和已有声明。仅为符合条件的请求注册通用追加工具，执行时复核。删除旧名称。保留已绑定版本档案和已有回执，沿用 lib/src/ai/agents/agent.dart 的 SessionRunner 及原快照，不增加执行阶段、历史或恢复机制。 |

维持 API 契约 54、内置超级笔记、笔记编辑、文件授权和用户作品。验证旧版 SQLite 的新建、升级及歧义数据，测试侧栏错误重试、普通聊天、历史标签、同名私有作品和有效扩展。按项目发布流程检查健康、数据与恢复点。数据库结构不变，失败可恢复旧服务，手机端需安装修复版。不要靠卸载或清空资料恢复。

参考 [SQLite 3.39 变更](https://www.sqlite.org/releaselog/3_39_0.html)（2022-06-25，公有领域）、[sqflite](https://github.com/tekartik/sqflite)（锁定 2.4.2+1，BSD-2-Clause）和 [Genkit Dart](https://pub.dev/packages/genkit/versions/1.0.2)（1.0.2，Apache-2.0）。工具可见范围和权限说明参考 [OpenAI](https://developers.openai.com/api/docs/guides/function-calling) 和 [Anthropic](https://platform.claude.com/docs/en/agents-and-tools/tool-use/define-tools) 的工具定义指南。无新增依赖。
