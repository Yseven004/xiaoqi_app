# 笔记格式面板与选色输入

2026-12-21，用户确认石墨黑稿，要求布局固定，选色后接着打的字使用该颜色。

## 范围与交互

- 手机、平板的可编辑笔记共用。点 Aa 后原地替换底栏，顶部是「格式」和关闭，接着是标题、副标题、小标题、正文、引用的字形预览。三排依次为五种行内样式，三种列表与增加、减少缩进，三种对齐与高亮、字色。选中项深底白字，默认正文和左对齐。
- 点色环或高亮笔打开对应的五色与清除选项，选后收起色板，原位显示所选颜色。按后续确认的交互，每次选色都设为本篇正文接下来的输入样式，有选区时同时修改选中文字。连续输入、中文候选替换、移动光标、删除、换行和收起键盘都保留选择。字色和高亮分别换色、清除，清除后不从相邻的有色文字重新继承。换笔记不继承输入状态。标题、表格、旁注沿用原有格式范围。
- 保留原选区。关闭键回到先前的输入状态，未弹过键盘时不主动弹出。系统返回先退出色板、再退出面板。手动收键盘时空输入失焦。小屏、大字号能滚动访问全部控件，按钮有读屏名称和选中状态。只读时没有编辑入口。
- 用户补充平板格式面板偏小。800 dp 预览中格式工具只有 536 dp 宽，改为沿正文边缘铺开，格式与色板放大。用户核对原截图后确认「添加」无须调整，保持四入口和添加面板原尺寸与顺序。

## 依据和取舍

- 直接沿用 [Flutter Quill 11.5.1](https://pub.dev/packages/flutter_quill/versions/11.5.1)（[仓库](https://github.com/singerdmx/flutter-quill)，[MIT](https://pub.dev/packages/flutter_quill/versions/11.5.1/license)）。核对本地锁定包的 QuillController.formatSelection、_updateSelection、replaceText 和 PreserveInlineStylesRule。光标处未提交的格式由 toggledStyle 承载，重复的选区更新会重置它。尽量让库处理实际输入和撤销。
- 参考 [Quill 2.0.3](https://github.com/slab/quill/releases/tag/v2.0.3)（[BSD-3-Clause](https://github.com/slab/quill/blob/v2.0.3/LICENSE)）的[光标与选区格式语义](https://quilljs.com/docs/api/#format)和[工具栏分组](https://quilljs.com/docs/modules/toolbar/)，未引入网页实现。按 [Flutter TextFieldTapRegion](https://api.flutter.dev/flutter/widgets/TextFieldTapRegion-class.html) 将选色保留在原编辑目标内。
- 复用笔记按钮图标、调色板、段落与表格编辑逻辑。对照 [QuillController.replaceText](https://pub.dev/documentation/flutter_quill/latest/flutter_quill/QuillController/replaceText.html) 和本地 11.5.1 源码，输入法替换和移动光标会清理一次性样式。由本次打开的正文编辑器记录显式选择，未选过的属性仍按 Quill 原有规则继承。新增文字才使用当前输入色，不回刷旧段落，不给换行、嵌入块或撤销历史添加颜色。
- 无新增依赖、网络、凭据、日志、权限、服务端或数据迁移。沿用原本的 Delta、本地保存、离线、失败重试与历史恢复。回滚客户端界面和输入改动即可，已写入的颜色沿用原有格式。

## 验收

- 持续选色修订先复现清除后回到蓝字中间会再次变蓝。修复后 15 个笔记相关测试文件共 128 项通过，三个改动的 Dart 文件静态分析通过。额外覆盖选区设色后继续输入、分别清除两种颜色、混合颜色间重新落笔、连续换行、中文候选替换、删除、撤销重做及另一篇笔记的输入状态隔离。
- 本地静态分析通过，14 个笔记相关测试文件共 123 项通过。覆盖空正文选色、中文输入法组合与换行、换色和清除、选区与重开、取消与返回、键盘、标题、表格、权限变化及窄屏大字。Flutter 测试设备上的面板热重载通过。
- 已对照手机和平板的 Flutter 组件渲染图。800 dp 宽的平板上，格式工具区宽 712 dp，行高 60 dp。测试锁定左右边距和行高。添加面板保持原样。
- 用户自行验收设备。真机未执行验证，待用户真机验证。仅改客户端，无需部署。
