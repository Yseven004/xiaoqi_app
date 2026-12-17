# π 提问与生成文件预览修复

2026-12-17。依据四段真机录屏和本次确认，取代 12 月 16 日「每次打开会话恢复未答题」及正文列出全部选项的约定。

## 范围与验收

- 新收到的普通问题在当前会话提示一次，输入时等待。收起后正文只放题干和「回答问题」。切换会话、重建页面和历史同步都不得自行再弹，补答仍能恢复草稿。原有授权和中断任务不变。
- 在原问题确认所选内容。补答时不再画第二个用户气泡，手打追问仍正常。流式、历史、复制分享和补充上下文都应能区分内部控件描述和用户索要的代码。不给界面文本执行权限。
- 第三段 3.5 秒点作品的「关闭」后只剩背景。13.9–16.4 秒重新进入文件详情时完全空白。处理作品关闭、加载等待、渲染失败和反复下载。复查 PDF、Office、表格、Markdown、图片和媒体，保存和注释仍绑定原件。
- 第四段 2.5–9.9 秒重试时旧版本仍在新进度上方。当前分支保留原版本，渲染只展示重试的用户消息及新输出。核对任务落库、重开、暂停、失败及完成后的切版。
- 只在客户端持有需要回答的阻断问题时显示「等你回答」。Genkit 内部读写、补资料等短暂中断及普通问题不把状态改为等待用户。授权仍经各自的确认入口。
- 客户端本地修复。使用已有界面和菜单。无数据迁移、无新依赖、无额外模型调用。保留用户历史及原件，当前分支和账号隔离。失败可重试或查看原件，回退还原本次客户端投影、预览和控件即可。

## 能力与归属

| 需求 | 官方接口和已核源码 | π 的现状、缺口和改动 |
| --- | --- | --- |
| 普通问题只提醒一次 | 两端 genkit 1.0.2 的 Message / Part，服务端 genkit_a2ui 0.5.0 的 src/types.dart、parser.dart、part.dart 使用 v0.9。客户端 a2ui_core 0.7.0 的 src/processing/processor.dart 和 a2ui_flutter 0.3.0 的 src/a2ui_surface.dart | 保留 ask_user、MessageProcessor、A2uiSurface 和 onAction。问题、草稿、确认状态沿用本地分支历史。仅当前页新收到的题可自动弹出，历史恢复不作为新事件。 |
| 答复和正文分离 | Agent 的消息、工具结果和会话快照保持原样。api.dart 的 steering_receipts 已返回 intent_mode。agent_runtime.dart 将 question_answer 作为无操作权限的补充 | 当前客户端丢失补答来源、把补答渲染成追问。沿用 isQuestionAnswer 和回执，保留模型上下文与分支关系。旧格式 beginRendering 等被模型写到普通文本而非 A2UI 数据部件，额外做只读展示过滤，不解析为可执行界面，不变更服务端历史。 |
| 重试和等待 | genkit 1.0.2 的会话快照、branch 与工具 interrupt / respond / restart | 任务落库会把旧分支重新带回显示列表。生成期间只投影至目标问题，历史仍由原会话保存。服务端 finishProcess 对自动设备操作也会发 waiting，只有本地确实打开的阻断问题需要回答。 |
| 文件加载 | webview_flutter_platform_interface 2.15.1 的 PlatformNavigationDelegate、PlatformWebViewController，现有文件读取、校验与沙箱 | 缩略图、详情每次单独请求，页面无加载反馈。共用本会话内有界、按文件版本隔离的读取，明确加载和失败状态。HTML 只在原隔离环境中恢复画面，原件与权限不变。 |

## 参考

2026-12-17 查阅，仅参考交互和生命周期，不复制源码。Codex 桌面端的视觉细节以录屏为准。

- [Codex App Server](https://developers.openai.com/codex/app-server/) 和 [openai/codex 的 request_user_input](https://github.com/openai/codex/blob/main/codex-rs/protocol/src/request_user_input.rs)（main，Apache-2.0）分开承载问题、选项和按问题标识关联的回答。π 保留普通问题可稍后答的产品规则。
- [Anthropic 的工具使用](https://platform.claude.com/docs/en/agents-and-tools/tool-use/overview)将结果与调用关联。具体实现服从项目锁定的 Dart SDK。
- [Flutter WebView 2.15.1 平台接口](https://pub.dev/packages/webview_flutter_platform_interface/versions/2.15.1)（BSD-3-Clause）、[Android WebViewClient](https://developer.android.com/reference/android/webkit/WebViewClient#onPageFinished(android.webkit.WebView,%20java.lang.String))。主文档完成不保证子页面有可见内容。保留[独立源与脚本限制](https://developer.mozilla.org/en-US/docs/Web/HTML/Reference/Elements/iframe#sandbox)。

## 验证记录

- 客户端已实现。完整 Flutter 测试通过 669 项，跳过 3 项默认关闭的伴读 PDF 性能测试。相对主分支的 28 个 Dart 文件静态检查无错误和警告。74 条提示均在未改动的行上。
- 提交前复查并补测了三个场景。工具调用的名称已输出但参数还未写完时不显示半截内容，用户后来明确说「不要代码」时采用最新要求，后续状态回执缺少补答标记时保留原来的消息类型。
- 主界面测试覆盖重开会话、运行中切回、保留题干与草稿、隐藏补答气泡、手动追问、重试时隐藏旧答案、连点暂停和恢复。另测等待状态、回答版本、分段输出与明确索要代码。过滤仅作用于已识别的控件和工具文本，未修改模型快照、工具权限或原始历史。
- 文件测试覆盖读取失败再试、版本校验、并发读取、清空缓存后旧请求迟到、源码与预览切换、重载、PDF 标注和文档导出。在 Flutter 测试设备上对 Markdown 文件预览执行热重载，未发现运行错误。
- 桌面 Edge 用相同沙箱和示例问卷连续两次验证关闭、出现「重新打开网页」、恢复画面。未使用用户原网页。真机未执行验证，待用户真机验证。重点核对移动端 WebView 首屏和重载耗时、输入法与读屏、真实会话中连续工具调用和补答时的状态。未做同状态真机画面对比和在线模型端到端验证。
- server deployment not needed。本次仅改客户端，沿用现有消息和回执字段。未改服务端、部署配置或两端接口。
