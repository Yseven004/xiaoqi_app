# 生成文件预览与阅读、伴读界面修正

录屏中的 visualization-portrait.json 含 schemaVersion、title、summary 和 interactiveHtml。聊天原来只识别 visualization.json，其他名称进入通用文件查看器后只显示 JSON。预览按内容识别版本 1 的可视化，普通 JSON 和明确标为源码的文件仍显示原文。保留原始字节、下载、账号与消息归属校验。静态封面必须通过原 SVG 校验，交互内容只在点开后进入既有隔离网页。静态图缺失时使用摘要，不能执行时允许返回、查看原文或下载。

聊天与笔记的交互网页使用完整可用高度，图片先显示已有预览。生成内容的操作紧随内容左对齐。手机表格优先给长列留空间，过宽时横向滚动。阅读引用按书籍版本与最近阅读模式定位，保留普通附件查看入口。两端同步运行图标、消息切换、伴读输入框展开与笔记视频控制。笔记菜单和恢复按钮按屏幕尺寸调整。无数据迁移、协议或服务端改动，可按组件独立还原。

沿用 [Flutter 官方 WebView 插件](https://github.com/flutter/packages/tree/main/packages/webview_flutter/webview_flutter)（BSD-3-Clause，项目锁定平台接口 2.15.1、Android 4.14.1、WKWebView 3.25.1）。参考 [iframe sandbox](https://developer.mozilla.org/en-US/docs/Web/HTML/Reference/Elements/iframe)、[Android WebView 本地访问限制](https://developer.android.com/privacy-and-security/risks/webview-unsafe-file-inclusion) 和 [Flutter Image.frameBuilder](https://api.flutter.dev/flutter/widgets/Image/frameBuilder.html)。沿用已有无原生桥接的沙箱和首帧占位方式。测试直接引用项目已锁定的 video_player_platform_interface 6.9.0 模拟视频状态，客户端运行依赖没有变化。

## 交互与验收

- 伴读输入框在原会话中展开，复用主页输入布局。折叠时保留草稿和当前书籍。手机、平板分别检查输入前后布局，深色模式检查附件图标。
- 笔记视频在内嵌和全屏下开始播放时隐藏按钮与进度条。轻点唤回，播放 3 秒后自动收起，暂停、播放结束或拖动时保留。测试覆盖 360 和 800 逻辑像素宽度，聊天中的视频沿用原有操作。
- 阅读器从第 2 页的历史记录打开第 3 页的引用，分别检查 PDF 和电子书的显示模式和实际页码。测试结束前等待后台转换释放文件，避免 Windows 的文件锁影响后续用例。

本地 23 个测试文件共 191 项通过。已检查伴读输入框和深色附件菜单的组件渲染图，连接的 Android 手机已完成热重载，未出现运行时报错。真机视频解码、预览首帧和跨设备操作效果仍需实际观看确认。仅客户端改动，无需部署。
