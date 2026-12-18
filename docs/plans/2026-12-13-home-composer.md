# 学习空间的输入框与菜单

## 2026-12-18 阅读、笔记和回复对齐

按确认稿调整主聊天与伴读。两端阅读顶栏的模式开关按整栏居中，退出伴读放在侧栏标题右边。笔记菜单按整条笔记居中。主聊天和伴读的状态文字从思考到用时保持原位，按钮按图标边缘对齐正文。仅手机缩小笔记编辑器、伴读问答标题组和输入按钮、回复操作图标与间隔。尺寸与交互见 [DESIGN.md](../../DESIGN.md)。

参考 [Flutter NavigationToolbar 源码](https://github.com/flutter/flutter/blob/6a19cca56475dbfba1478ee68d7bd0c2ef891da1/packages/flutter/lib/src/widgets/navigation_toolbar.dart)（3.47.5，BSD-3-Clause）和 [IconButton](https://api.flutter.dev/flutter/material/IconButton-class.html) 的图标与点击区域分离设计。为避免左右控件不等宽挤偏格式切换器，使用两侧等宽的 Row。沿用现有退出流程和消息、笔记状态，仅借鉴布局方式。无新依赖、权限、数据迁移或服务端契约。可单独还原本轮布局和尺寸调整。

验收涵盖 320、360、800 dp 的笔记菜单位置、空白媒体、手机工具栏单行，手机和平板顶栏居中、退出伴读、状态切换与回复操作图标对齐。14 组相关 Flutter 测试共 95 项通过，真机下的大字号、触控及流式回复视觉仍待确认。

本轮只改变学习空间主聊天。使用者要在保留上半屏对话的同时切换学习任务、选工具或引用资料。依据 12 月 13 日确认的整屏高度和四张局部稿。主回答沿用伴读字体，发送气泡为中性浅灰。输入框仍为上下两层，保留附件、语音、草稿、思考与发送。三个入口平铺、细线隔开，当前任务显示名称。

## 2026-12-18 三个菜单的手势补充

本节优先于下方最初高度约定。沿用已确认的手机、平板预览。主聊天的学习任务、工具、资料及伴读已有的工具、资料共用同一浮层。按原高度打开，仅手机工具列表行高从 48 调到 40 dp。拖动顶部拉手可向上扩至学习空间顶栏下方 8 dp，伴读以问答正文区顶部为准，避开书名和当前引文，向下收回初始高度。底边保持在输入框上方 8 dp。列表滚动到边界时不接管拉手，横滑只移动当前项的单行说明，保留完整文案、状态、选择、长按与搜索。检查窄屏、放大文字、键盘、深色、草稿、菜单返回和关闭后重新打开。

参考 [Flutter BottomSheet](https://github.com/flutter/flutter/blob/6a19cca56475dbfba1478ee68d7bd0c2ef891da1/packages/flutter/lib/src/material/bottom_sheet.dart) 及 [手势区分](https://docs.flutter.dev/ui/interactivity/gestures)。按项目 SDK 3.47.5（2026-09-17，BSD-3-Clause）核对拉手独立识别方式。直接使用 Flutter 的纵向拖动、列表及横向单子项滚动组件，避免 [DraggableScrollableSheet](https://api.flutter.dev/flutter/widgets/DraggableScrollableSheet-class.html) 默认把列表滚动与高度联动。搜索时沿用现有键盘避让和返回逻辑。不新增依赖、持久状态或接口。回退只需还原这次公共菜单的布局和手势变更。

本地验证通过 45 项相关 Flutter 测试，包括手机和平板三类菜单的手势分离、输入框锚点、伴读返回与顶部边界。对照 360 × 804 dp 的手机工具菜单截图，默认 263 dp 高，上拉到模拟顶栏下方 8 dp 时高 577 dp，底边均为 y = 665 dp。平板和伴读未做真机视觉验收，客户端改动不涉及服务端部署。

## 交互与验收

- 弹窗盖住操作栏和 π，距输入框 8 dp，与其等宽。高度按内容收缩，上限取屏高 35% 和输入框上方至屏幕中线的较小值。保留行距，滚动内容，固定标题和底部操作。极低可用高度优先保证所有操作能滚动到达。空态约 20% 屏高，学习任务用捧书 π，资料用放大镜 π。没有扩展时保留三个快捷操作和添加工具。
- 搜索按钮在关闭左侧，明确点击后才打开键盘，沿用学习任务的键盘上方搜索和上方结果。空搜索收键盘失焦，非空保留文本。切换控件单击生效。搜索、分组与主菜单依次返回，关闭保留草稿。
- 列出主题和阅读任务，保留选择、长按删除及原确认、新建和直接聊天。工具合并技能、插件和连接器，优先展示快捷操作、可用和常用项。分类最多预览五项，超过五项可在同一弹窗查看全部。保留未授权提示、重试和市场。
- 资料先列知识库、笔记本，点主体插入一个行内标签并收起，重新打开可继续添加。点右箭头只展开，向下箭头收起。搜索可直达单项。选择不创建任务关联。新建复用原编辑器。发送前重新验证账号与范围，恢复和编辑使用相同标签位置。切换账号、删除、取消或读取失败不允许以同名其他资料替代。

## 参考与分工

2026-12-13 查阅 [Flutter 3.35.0 ExpansionTile 源码](https://github.com/flutter/flutter/blob/3.35.0/packages/flutter/lib/src/material/expansion_tile.dart)和 [BSD-3-Clause 许可](https://github.com/flutter/flutter/blob/3.35.0/LICENSE)。仅参考展开语义及图标转动，整行展开会与插入冲突，改用独立点击区。复用项目 Flutter 3.47.5 的 [OverlayPortal](https://api.flutter.dev/flutter/widgets/OverlayPortal-class.html) 与 [ListView.builder](https://api.flutter.dev/flutter/widgets/ListView/ListView.builder.html) 定位和按需构建列表。无外部源码复制。使用现有账号偏好存放有限的常用条目 ID，不记录查询和正文。

|需求|官方接口及锁定源码|现有集成、取舍与状态归属|
|---|---|---|
|发送明确选中的资料|两端 pubspec.lock 和 package_config 均为 [genkit 1.0.2](https://pub.dev/packages/genkit/versions/1.0.2)，lib/src/types.g.dart 的 Message.content、metadata|复用 HomePage 的 _messageForAgent、xiaoqi_agent_turn.materials 和已有阅读准备、附件、文本资料通道。SDK 不管理本地资料目录和光标位置，Flutter 在 CapabilityTagTextController 中单独保存资料标识和顺序，执行前剥离，不注册为技能或 MCP。正文由当前账号的数据库提供。|
|返回、继续、编辑与分支|同版 lib/src/experimental_types.g.dart 的 AgentInit.sessionId、snapshotId|原会话与历史服务继续持有分支，服务端持有快照。只在新提交的消息中解析显式选中范围，恢复不重选、不改工具身份。无新增模型阶段或运行时状态。|
|检索文字及媒体|现有 agent_runtime.dart 的 readTaskMaterial 和 attachment_service.dart|笔记本范围为当前账号可见的活动笔记，单篇只读所选项。图片、视频按能力边界单独检验，原附件服务不接收视频原件。|

### 已确认的媒体范围

用户同意引用整本笔记时包含可见的文字、图片及媒体，单篇仅限该篇。视频采用用户选定的带时间点抽帧方案，原视频留在本机，不包含音轨。2026-12-13 查阅 [DeepSeek 输入类型](https://api-docs.deepseek.com/guides/responses_api/)、[Android MediaMetadataRetriever](https://developer.android.com/reference/android/media/MediaMetadataRetriever) 和 [Apple AVAssetImageGenerator](https://developer.apple.com/documentation/avfoundation/avassetimagegenerator)。使用平台本地能力，按需提供近似时间点的 JPEG，画面采样无法保证捕捉瞬间动作。Genkit 已有 file_lookup 中断、list_task_files 和 read_task_material 路径可处理任务内图片，复用 ConversationFileLookup 的授权和返回值，客户端补足笔记附件目录及解码。服务端无需新增工具、文件类型或协议。拒绝不存在、越界、跨账号或失效的本地文件。

## 执行与回退

先做共用浮层、菜单、标签和引用解析，再做 Flutter 组件与回归测试。验证小屏、平板、横屏、放大字体、减少动画、颜色、空态、错误、返回、长列表、单击和标签混排。检查无越权、无静默丢失。保留原有账号和数据表，不写入内容副本到偏好。仅撤销界面与引用适配即可回退，已有技能和资料无需迁移。截图、自动化、真机和上线分开记录。

## 实现与边界

- 首页复用伴读的正文衬线字体和浅灰消息气泡，保留双层输入框。学习任务、工具、资料共用弹窗。资料中隐藏没有笔记的系统默认本，普通空本仍可见。分类有第六项时才显示“查看全部”。
- 发送时按用户选中范围生成笔记目录。单条消息的笔记正文合计预留 120000 个字符，放不下的整篇以名称列出，可通过原资料库分页查看对应的文本文件。正文之外的图片和支持的附件由原工具按需获取。不会自动扩大到同账号的其他笔记本。
- [DeepSeek 视觉接口](https://api-docs.deepseek.com/guides/vision/)列出图片输入格式，本次使用 JPEG。每个视频最多列出 12 个建议时间点，也能按“文件名 分:秒”指定任意有效秒数。只有读取画面时才在本机提取长边不超过 1200 像素的图片，使用现有的图片附件接口，清除临时文件。视频和声音留在设备，帧上的时间表示请求的近似位置。
- 沿用当前任务的 file_lookup 中断和已授权文件目录。文件标识绑定账号、任务和笔记版本，视频帧标识包含时间信息。只有新提交时组装消息，恢复时从原有引用重建并校验可读范围。取消、切换账号、资料更改或删除时停止相应读取。没有新增 Agent 循环、快照、分支状态或工具身份。

## 2026-12-13 验证记录

- Flutter 全量测试 438 项通过、3 项跳过。改动涉及的 Dart 文件静态分析未发现错误或警告，home_page.dart 仍有 38 条信息级提示。git diff --check 通过。
- 使用隔离数据库和合成数据，在 360 × 740 与 800 × 1280 视口渲染首页，检查主界面、任务选中、资料展开、搜索及标签。验收后移除临时截图和生成脚本，保留 home_composer_regression_test.dart 中的交互与像素断言。控件测试覆盖长草稿展开、收起和切换任务。平板首次热重载时出现一次输入按钮 GlobalKey 重复，第二次重载没有新增错误，控件测试未复现，尚待真机冷启动复核。
- 使用模拟平台通道和 HTTP 客户端验证同一画面重复读取只上传一次、无效请求被拒绝、其他任务不能使用该标识、同任务重建后可以恢复查询。未用真实账号笔记请求模型。真实视频解码、真实模型按需查看、iOS 编译和完整真机交互尚未验证。原生改动需要重新编译，Flutter 热重载不会加载取帧通道。
- Android 全架构检查遇到 x64 的 PDFium 依赖下载失败。按平板的 ARM64 目标执行离线 :app:compileDebugKotlin 已通过。此次只改客户端及文档、测试，保留在本地，未打发行包、提交、推送或部署。服务端与 API 合约均未改变。

## 真机反馈后的界面修订

用户希望白底截图可辨认，同一任务和同一能力在各处可辨认，并为主题任务填写可选简介。保留消息图片尺寸、圆角、预览、下载行为和任务选择逻辑。每张图片用现有 mediaOutline 前景描边。任务菜单、侧栏和选中按钮共用主题图标或真实书封。恢复未选中时显示原按钮。保留图书仍需的封面素材。市场、快捷操作和消息标签从同一目录取图，列表简介共用市场规则。沿用 24 字的能力简介限制。

2026-12-13 参考 [Flutter 3.35.0 container.dart](https://github.com/flutter/flutter/blob/3.35.0/packages/flutter/lib/src/widgets/container.dart)（[BSD-3-Clause](https://github.com/flutter/flutter/blob/3.35.0/LICENSE)），[DecoratedBox 文档](https://api.flutter.dev/flutter/widgets/DecoratedBox-class.html)和 [SQLite ALTER TABLE](https://www.sqlite.org/lang_altertable.html)。借鉴前景装饰及带默认值的增列方式，无外部代码复制或新增依赖。仅在本机学习任务表增设可空白的简介，旧任务默认为空，跟随原账号和任务，不注入 AI 请求。取消不保存，失败保留输入以便重试。回退时保留兼容列，停用展示。检查新旧库、标题与简介显示、任务切换、标签和白底图片边缘。

### 修订验收

- 旧库第一次保存非空简介时在同一事务内补列和写入，已打开的数据库也适用。空简介不要求升级。验证旧任务、连续创建、切换保留草稿、取消不写入、选中主题和阅读任务、七种图标加载及恢复直接聊天。市场和聊天标签使用同一图稿，创建技能标签按新图标取色。
- 以三张白底 PNG 检查每张缩略图的边缘像素为 #A0A9B2，内侧一像素为白色，并检查点击第二张仍指向该图片。Flutter 测试渲染检查了任务简介、书封、手机与平板的快捷操作。仅使用合成数据。未在真机上实际发送、生成或下载图片。
- 本轮全量 Flutter 测试 443 项通过、3 项跳过。26 个 Dart 文件静态分析无错误或警告，另有 100 条信息提示。平板热重载成功，未出现新增运行错误。仅改客户端、测试和文档，未发布。

### 快捷操作和阅读按钮复核

按用户要求仅三个快捷操作保留指定长简介，窄屏可换行并在弹窗内滚动。单本查询此前缺少 cover_source_path，现与列表共用对应 SQL，沿用既有文件封面组件。49 项相关测试通过，含 PDF、EPUB 来源路径对照。平板热重载成功，未实测用户的具体文件。
