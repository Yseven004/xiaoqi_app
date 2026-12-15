# MCP 连接和工具入口 · 2026-12-15

## 产品决定

- 市场连接后先授权并验证工具。首次失败、取消、等待授权不进入「我的」。同一次安装曾成功后失效仍可重连或卸载，主动停用可重新启用。卸载只在服务确认后移除，重新安装从新连接开始。
- 市场和个人列表行尾统一呈现连接、连接中、重试、绿色小圆点已连接、重新连接或已停用，不再重复显示行下状态。已连接点进详情，开关功能保留在详情菜单。主界面快捷操作及搜索只列当前可用且已开启展示的连接器，没有则隐藏分组，不展示状态或灰行。名称后继续显示同一份市场简介，快捷操作使用各自的文案，初始只显示快捷操作，按账号同步其他工具的显示偏好。
- 「添加工具」标题左对齐。根据平板反馈，宽度上限从初稿的 560 dp 收到 488 dp，窄屏各留 16 dp。沿用「创建工具」的紫色拼图，蓝色连接器与黄色导入图标使用相同的 48 单位画布、1.55 单位紫灰描边和圆角。个人插件和技能空列表共用翻箱子的 π，保留现有文字、输入失焦规则、静态页面占位及减少动画设置。搜索无结果、读取失败与市场空状态单独处理。

## 边界与依据

- 连接可用性 → [MCP 2025-11-25 tools/list](https://modelcontextprotocol.io/specification/2025-11-25/server/tools) 和 [授权](https://modelcontextprotocol.io/specification/2025-11-25/basic/authorization) → 双端锁定 Genkit 1.0.2，服务 genkit_mcp 1.0.2 的 lib/src/client/mcp_client.dart 中 listTools → 复用已有 McpConnectionService 发现、非空校验、授权与删除。缺失的历史成功事实归该账号的连接文档所有。仅增加可选布尔展示数据 has_connected，不改变契约 54 的必填项、执行权限、Agent 循环、快照或恢复逻辑。展示标志绝不作为调用授权。
- 兼容旧服务时客户端仅在账号范围记住确认成功的连接实例，不保存凭据。旧记录若已经失效且没有成功证据，无法从待授权状态倒推历史。按未确认处理，从市场重新验证。旧客户端忽略新字段，回滚可恢复旧读写实现，无需删除记录。无外部新依赖。
- 参考 [Flutter 3.35.0](https://github.com/flutter/flutter/releases/tag/3.35.0)（[BSD-3-Clause](https://github.com/flutter/flutter/blob/3.35.0/LICENSE)）和 [Dialog.constraints](https://api.flutter.dev/flutter/material/Dialog/constraints.html) 的自适应弹窗，实际沿用项目 Flutter 包装入口与现有组件。参考 [Google Play 待处理与确认完成的区分](https://developer.android.com/google/play/billing/integrate)，不复用支付代码。动画从确认的原创分镜渲染为现有透明 WebP 格式。

## 验收

用隔离数据验证首次失败与取消、授权回跳、重试、失效、停用、删除、迟到请求、重新安装和账号隔离。验证不同宽度、搜索、简介一致、空态资源解码与静态帧。真实账号的授权回跳和断网恢复由用户在真机验证。详见 [工具弹窗显示偏好](2026-12-15-tool-menu-visibility.md) 和 [通用连接与授权](2026-12-15-mcp-authorization.md)。
