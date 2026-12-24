# π 项目协作

先看用户当前目标和已有改动。讨论、出图、开发、发布分别按用户授权推进。对范围内可撤销的实现选择自行判断，遇到产品行为、数据范围或不可逆操作的实质变化再确认。保留别人正在进行的工作。

## 按任务读取

- 界面工作先读 [DESIGN.md](DESIGN.md) 的共用组件及相关页面约定。新页面和明显改版先出 UI 与交互图，得到确认后实现。已确认的设计直接执行。复用公共控件，必要时补充通用能力和示例。输入焦点、静态加载、读屏和减少动效按全局规范验收。
- Agent 执行、工具、流式、会话、恢复、分支或 A2UI 变更，先读项目 `developing-genkit-dart` 技能及[架构与调试要求](docs/engineering/agent-development.md)。核对两端锁文件和实际 SDK 源码，实施前记录需求、官方接口、现有接入、缺口和状态归属。沿用官方模型工具循环、消息、快照、分支与渲染协议。自定义逻辑须有确认过的业务需求或已验证的缺口，不能另建执行历史或用提示词替代协议保障。也应该多结合一下openai以及anthropic的相关最佳实践，然后给用户综合建议。
- 涉及发布、客户端与服务端契约、凭据或生产运行时，先读[发布与恢复要求](docs/engineering/release.md)并沿用仓库发布流程。保持单一有效版本，验证已分发客户端与回滚兼容性。保留健康检查、数据校验和单一应急恢复点。

## 开发与验证

- Windows 开发诊断在根目录运行 `./devcheck.ps1`。仓库状态、源码检索和可选工具检查分开执行。Flutter 使用 `./flutterw.cmd` 和项目锁定的 SDK，运行客户端用 `./flutterw.cmd run`。仅排查服务端 Agent 时使用 `./tools/start_genkit_devtools.ps1`、隔离身份和真实业务 Flow 检查调用与追踪。
- Android 位图素材统一使用高质量 WebP（默认 q92，保留透明通道；细密教学图/线稿可用无损 WebP），不要为界面新增大型 PNG；历史大图已由 `tools/convert_png_assets.py` 转换。Android 的 ABI 规则：release / profile 的 APK 固定只含 arm64-v8a；debug 的 APK 固定只含 arm64-v8a + x86_64。`android/app/build.gradle.kts` 按构建模式设置 NDK `abiFilters` 并压缩原生库；正式发布和真机性能验证仍显式用 `--target-platform android-arm64`，避免 Flutter 额外做被过滤 ABI 的 AOT 编译。`flutter run` 由 Flutter 按当前连接设备只构建一个 ABI；要双 ABI 的 debug 包用 `flutter build apk --debug`；不要因发布瘦身移除模拟器支持。
- 保持账号隔离、资料授权、工具版本、用户历史与书籍关联。外部操作结果不明时先核实，避免重复执行。第三方密钥仅在服务端私有环境使用，不进入客户端、仓库、日志、追踪或回复。
- 根据改动的实际风险选择验证。分别说明本地实现、自动化、同状态视觉对比、真机和线上验证结果，指出未验证部分。变更 Agent 时说明能力映射、例外和受影响的恢复、分支、工具身份验证结果。
- 仅客户端、文档或测试修改无需部署，默认留在本地供用户真机验收。生产服务端、部署运行时或两端 API 契约发生实际变化时，由 Agent 按发布要求完成相关检查和 `xiaoqi_harness/deploy/deploy_current.ps1`，失败时保护现有健康服务并报告阻塞。开发交付中注明 `server deployed and verified` 或 `server deployment not needed` 及原因。

## Flutter 热重载

来源：Flutter 官方 Dart and Flutter 插件的 `rules/flutter-hot-reload.md`，工具名已对应到 DSH。

修改 `lib/` 下的 `.dart` 文件后：

1. **不触发的情况**：改动不在 `lib/` 内（如 `test/**`、`integration_test/**`、`benchmark/**`、`test_driver/**`、`example/**`）；或仅改注释、文档字符串、空白。
2. **发现并连接**：用 `mcp__dart__dtd`（先 `listDtdUris`，再 `connect`，必要时 `listConnectedApps`）或 `mcp__dart__vm_service` 连接正在运行的应用。
3. **热重载/热重启**：修改 UI 组件（含 StatefulWidget 的 `build` 方法）或简单方法后，立即调用 `mcp__dart__hot_reload`；修改基础逻辑、状态初始化（如 `initState`）、全局/静态状态或 `main()` 后，调用 `mcp__dart__hot_restart`。
