# 主界面思考强度与 DeepSeek V4.1 Flash

已确认主界面复用伴读问答的弹层，只提供低、高、最高三档。服务端统一使用 DeepSeek V4.1 Flash。当前处于开发阶段。移除 MiMo 的供应商配置、模型适配和旧参数兼容。当前会话已有的三档选择照常读取。

## 参考与能力对应

| 需求 | 官方 API 和版本依据 | 现有接入与改动 | 状态归属 |
| --- | --- | --- | --- |
| 两种界面共用三档单选 | Flutter Material 单选分段控件的交互约定 | 复用伴读的弹层与控件，移除模型列表和旧的两档分支 | Flutter 会话、现有本地思考强度偏好 |
| 统一模型与思考强度 | DeepSeek 官方 `deepseek-flash` 支持图像、工具和 `low`、`high`、`max`。已解析的 `genkit_openai` 1.0.2 `deepSeek` 插件、`src/provider.dart` 的 `deepSeekChatBody` 负责序列化强度和 `thinking` 开关 | 复用插件，在既有服务端路由固定上游模型。找书弹窗保留 SiliconFlow 的同型号接入 | 服务端模型配置，供应商密钥保留在服务器 |
| 继续、分支、工具调用 | 客户端与服务端锁定 `genkit` 1.0.2。已解析的 `src/experimental/agent_veneer.dart` 和 `src/ai/agents/agent_core.dart` 提供现有 Agent 及会话接口 | 复用现有 Agent 和会话存储，在执行前选择 DeepSeek。没有新增 SDK 缺口、执行阶段、工具身份或状态存储 | 现有 Genkit 会话及服务端任务记录 |

参考采用官方契约，沿用项目现有依赖。Genkit Dart 1.0.2 源码采用 Apache-2.0。DeepSeek 2026-09-10 发布记录和 API 文档用于核实上游模型名、视觉输入以及强度参数，未引入外部实现。[Genkit Dart 源码](https://github.com/genkit-ai/genkit-dart) · [Genkit 1.0.2](https://pub.dev/packages/genkit/versions/1.0.2) · [DeepSeek 模型](https://api-docs.deepseek.com/quick_start/pricing/) · [DeepSeek 思考模式](https://api-docs.deepseek.com/guides/thinking_mode/) · [Flutter 分段单选](https://api.flutter.dev/flutter/material/SegmentedButton/segments.html)

## 验收与回滚

- 界面检查覆盖三个选项、切换强度和关闭弹层。后端检查核对发给 DeepSeek 的请求体与会话、附件和工具路径。
- 保持 API 契约 54 和已有会话数据结构。DeepSeek 不可用时沿用现有错误反馈。生产依赖现有 DeepSeek 密钥，部署失败由发布脚本恢复前一版。
- 单独核对本地模型代理、生产部署和真机。真机验收以用户操作为准。
