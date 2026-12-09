# 回到会话时的暂停状态

在 Android 平板点停止后，切换会话再返回。读取当前任务时需要保留暂停状态，继续生成由用户点「继续」触发。若任务在处理停止请求前已完成，保留已完成结果。

| 需求 | Genkit 1.0.2 源码与现有接入 | 本轮处理与状态归属 |
| --- | --- | --- |
| 看回已暂停任务 | `agent_core.dart` 的 `getSnapshot` 只读。空参数 `AgentChat.sendStream` 仍会通过 `AgentTransport.runTurn` 提交一轮。项目在 `XiaoqiApi` 的 Genkit Action 包装中拿到官方 `AgentInit` 和当前租户。 | 继续用官方快照读历史。在 Agent Action 入口挡住引用已暂停任务的空轮次请求。已有手动继续标记，以及工具中断的 `respond`、`restart` 入口各自处理。任务文档负责操作状态，Genkit 掌管消息和快照。 |
| 心跳断开 60 秒后暂停 | `agent.dart` 的 `SessionRunner.run` 在关联取消令牌取消后提交 `aborted` 快照。现有客户端租约写 Unix 秒，过期检查却按日期字符串读取。 | 让租约按 Unix 秒比较，保留对日期字符串历史记录的读取。沿用现有任务与取消令牌，业务层记录暂停请求，官方快照提交后才确认继续点。 |

客户端和服务端的锁文件及本机解析源均为 [Genkit Dart 1.0.2](https://pub.dev/packages/genkit/versions/1.0.2)。这是 Apache-2.0 的现有依赖。恢复仅使用 SDK 已保存的状态。消息分支、工具引用和用户授权沿用当前 Genkit 会话及操作记录。

隔离服务端的两项 HTTP 回归验证通过。过期心跳使任务进入暂停，官方快照记录 `aborted`。空轮次再次打开时未增加执行次数，显式继续后复用原任务和快照，图片生成副作用共执行一次。本轮临时验证用例已在发布前清理。Android 平板的会话切换和状态显示待真机验证。
