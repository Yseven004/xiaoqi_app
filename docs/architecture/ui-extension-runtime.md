# π 的能力运行时与界面扩展运行时

## 开发者如何交付一个扩展

宿主识别包的清单、安装身份、版本、组件和动作。宿主内置的组件目录决定这版 App 可以渲染什么。同一个插件可带多个声明式界面、Skill 和 MCP 连接，也可只提供界面。开发时可以在市场导入 ZIP。个人作品保存在当前账号，公开分发沿用官方能力仓库的独立发布流程。当前为开发阶段。

| 工作 | 数据或代码归属 | 生效方式 |
| --- | --- | --- |
| 修改技能指令、批注策略、已有组件的文案和位置 | 插件仓库中的 SKILL.md 和清单 | 发布包的新版本，账号手动安装或更新 |
| 组合受支持的 UI、服务端工具和 MCP 依赖 | 插件清单、包内 HTML、MCP 声明及不可变归档 | 同一版宿主读取新目录。用户绑定自己的远程账号并授权当前 UI 版本 |
| 新增绘制机制、原生系统能力、协议版本或桥操作 | Flutter 或服务端宿主的组件与权限目录 | 升级相关宿主，随后插件才能声明新组件 |
| 替换第三方远端服务本身 | 服务运营方 | 服务方提供版本化端点或自行发布和回滚。π 保留自身的安装、连接身份和授权校验 |

### 清单和安装

官方包保留 `xiaoqi-capability.json`、`plugin.json`、`PROVENANCE.json`、许可证及技能资源。前者是 π 的宿主契约，后者复用原有 Agent Plugins 1.0 组件发现机制，包内路径相对于插件根目录。UI 清单位于平台清单的 `ui` 字段。以下为最小声明式工作面板的完整平台清单，另配标准插件清单即可导入。

```json
{
  "id": "field-notes",
  "version": "1.0.0",
  "developer": "Example Studio",
  "type": "plugin",
  "host_api": 1,
  "display_name": "田野笔记",
  "description": "展示采集记录的提示。",
  "required_tools": [],
  "capabilities": [],
  "runtime": {},
  "mcp": null,
  "ui": {
    "schema_version": 1,
    "permissions": [],
    "extensions": [{
      "id": "reminder",
      "slot": "workspace.panel",
      "renderer": "schema",
      "component": "host.card",
      "component_version": 1,
      "title": "采集记录",
      "text": "写下时间、地点和观察对象。"
    }]
  }
}
```

宿主核对必需工具、能力、组件版本及运行声明。`package_dependencies` 可固定另一个插件的来源、包 ID 和精确版本。个人安装还需指定安装 ID 和内容摘要。Agent 与界面使用同一份依赖检查，市场详情列出待安装、待启用或版本不符的依赖。MCP 服务沿用现有插件声明，脚本依赖由服务端安装器准备。开发者为 v1 选择精确版本，用户决定是否安装和启用。声明示例见[能力包发布约定](capability-packages.md)。

### 插槽和 Renderer

| 插槽 | 宿主位置 | v1 用法 |
| --- | --- | --- |
| `chat.message` | 助手消息内容下方 | 展示授权的声明式卡片 |
| `chat.action` | 主对话输入区上方 | 打开本插件面板，或将本插件的当前版本插入聊天输入框 |
| `reader.toolbar` | 阅读器工具入口及选区操作菜单 | 展示卡片或以当前选区启动批注 |
| `reader.overlay` | 正文原有绘制层 | 只读卡片、在宿主计算出的选区矩形上绘制预览 |
| `reader.sidebar` | 阅读器批注面板 | 卡片、本书批注的操作入口 |
| `workspace.panel` | 知识库入口页和插件专属面板 | 声明式卡片、原生操作和隔离 Web 界面 |
| `task.status` | 正在准备或执行的对话任务 | 在卡片上显示当前任务步骤 |

`native` 选择宿主编译时注册的组件。v1 包含 `host.action` 及三个 `reader.annotation.*` 组件。`schema` 使用受约束的 `host.card`；原有对话 A2UI 表单继续使用项目锁定的官方渲染器。`web` 使用 `web.view` 和归档内的 HTML。服务端对 HTML 元素与属性做白名单规范化，支持折叠区域、核对框及声明过的按钮。Android 和 iOS 复用 WebView 宿主，Windows 使用 WebView2。未知组件、版本、权限、动作和任意远程页面 URL 无法注册。

### 授权、隔离与状态

1. 市场向当前账号展示插件版本的权限。用户明确允许后，云端将授权绑定到账号安装记录、版本、归档键和内容哈希。
2. `GET /v1/ui-extensions` 读取当前启用版本的扩展。未授权行仅供市场展示和申请授权；宿主仅挂载已授权行。HTML 资源只发送给已授权版本。
3. Flutter 将目录保存在内存中。登录态及安装状态变化会清除旧视图，前台恢复及周期刷新可发现其他设备产生的变化。敏感动作独立回到服务端核对当时的授权。
4. `PUT /v1/capabilities/<id>/ui-grant` 提交 `version_id`、`expected_revision` 和 `authorized`。`POST /v1/ui-extensions/authorize-action` 核对当前安装、版本、扩展 ID 和固定操作名。桥接代码忽略插件传入的任意 URL、文件和工具调用。
5. 安装新版需重新授权 UI。切回同一份已保留归档只使用该版本已有的权限。停用屏蔽挂载与调用，卸载清除该安装的 UI 授权。笔记、附件和已保存的批注继续由各自的业务存储管理。

带 Skill、命令、Agent 或 MCP 的插件可在 `chat.action` 声明 `host.action` 或 `host.card`，使用 `action: "chat.select"` 和 `chat.compose` 权限。点击后，宿主校验授权并把这个安装的 ID 和版本插入既有聊天输入框。用户可以继续编辑、移除选择或发送。后续工具调用沿用正常 Agent 权限流程。清单不能指定另一个插件的安装 ID，也不能通过此动作代用户发消息。

Web 内容通过隔离 iframe 与受信外壳通信。工作面板内的 `<button data-pi-action="workspace.open">` 需要声明同名动作与权限。点击后外壳校验 nonce、RPC 类型与请求 ID，向服务器重新授权，只回复当前面板的打开状态和名称。包内任意 JS、网络请求、文件访问和系统权限不属于这版通用 Web 插件契约。已有 MCP Apps 的专用协议继续独立运行。参考了 [VS Code 贡献点](https://code.visualstudio.com/api/references/contribution-points)、[A2UI 组件目录](https://a2ui.org/concepts/catalogs/) 和 [MCP Apps](https://github.com/modelcontextprotocol/ext-apps) 的模型；本协议不声称与这些清单互通。

## 平台宿主

本次直接使用的依赖为 Genkit 1.0.2、a2ui_core 0.7.0、a2ui_flutter 0.3.0，以及 Windows WebView2 适配器 flutter_inappwebview_windows 0.6.0（Apache-2.0）。移动端沿用已锁定的 Android WebView 4.14.1 和 WKWebView 3.25.1。Windows 缺少 WebView2 时，宿主显示不可用提示。[Windows 适配器及安装要求](https://pub.dev/packages/flutter_inappwebview_windows/versions/0.6.0)

完整 Windows App 的既有安全存储插件需要 MSVC v143 的 x64/x86 ATL 组件。若编译时报告缺少 `atlstr.h`，在对应的 Visual Studio Build Tools 实例安装 `Microsoft.VisualStudio.Component.VC.ATL`。[Microsoft Build Tools 组件目录](https://learn.microsoft.com/en-us/visualstudio/install/workload-component-id-vs-build-tools?view=vs-2022)

## 两个独立插件的验收

在官方能力仓库的 `reader-annotations/` 修改批注策略和三个插槽的声明。阅读器、笔记存储和同步仍由宿主管理。读者在原文选择一段，点击批注按钮，插件使用已授权的当前版本和选区生成 `{anchor, note}`。宿主核对锚点、长度、账号、书籍和版本。点击「换个角度」会将上一条批注和修订要求交回 Agent。确认后使用既有批注存储保存，已有内容按用户所见的追加操作处理。取消会保留原文与笔记。

第二个示例 `task-checklist` 只提供界面。它声明聊天入口、任务提示和 Web 工作面板，申请 `workspace.panel` 权限。将两个示例 ZIP 放在同一目录后，可通过正式 HTTP 上传、安装、授权和卸载路由复验。脚本启动临时本地服务并在结束时清理数据，检查清单插件能独立工作、无法使用伴读的动作，卸载其中一个不影响另一个。此检查不需要模型密钥。测试套件还覆盖了账号切换时销毁旧面板、同一发布在不同账号独立安装与授权、七个插槽以及停用与回滚。

可复验的服务端入口均在 `xiaoqi_harness/genkit_server` 目录。以下命令使用开发测试目录和测试账号。真实模型探针还需要项目现有的服务端模型配置。

```powershell
dart run tool/verify_ui_sample_packages.dart '<两个示例 ZIP 所在目录>'
dart test test/official_catalog_test.dart test/skill_market_api_test.dart test/reader_annotation_plan_test.dart
$env:XIAOQI_UI_PACKAGE_FIXTURE = '<本机官方能力仓库>/reader-annotations'
dart test test/skill_market_api_test.dart -n 'one host switches'
dart run tool/verify_reader_annotation_plugin.dart $env:XIAOQI_UI_PACKAGE_FIXTURE
```

Flutter 项目根目录可运行 `./flutterw.cmd test --no-pub test/ui_extension_slot_test.dart test/extension_market_page_test.dart`。发布新能力使用官方仓库现有工作流并核对真实提交和归档校验值。首次采用本协议时，客户端和服务端均需支持对应健康标记。离线或旧宿主无法验证权限时隐藏新增入口。平台商店审核、实际设备的原文选区与 WebView 手势须在对应发行环境单独验收。
