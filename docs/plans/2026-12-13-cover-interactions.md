# 知识库与笔记本封面

知识库新建和编辑共用入口。点图只调整，点更换封面直接展开选图。在调整框点更换图片也可展开。展开后相册按钮占原位，官方封面紧接操作栏。选图后可继续比较，完成才应用，关闭丢弃本次调整。取消或读取失败保留原选择。横幅不变。

笔记本新建和编辑共用 NotebookCover。按用户确认，照片居中铺满封皮，保留六款原图的装订细节。复用现有图片与款式字段，选款再选图也要记住款式。旧数据直接使用已存款式，坏图回退预设。沿用系统选择器，不新增权限、上传、依赖或迁移。回滚客户端即可。重点检查窄屏按钮、浅色照片边界和各款绑带对齐。

参考 [Flutter 3.32.0](https://github.com/flutter/flutter/tree/3.32.0)（BSD-3-Clause）的 [Stack](https://api.flutter.dev/flutter/widgets/Stack-class.html) 和 [ClipPath](https://api.flutter.dev/flutter/widgets/ClipPath-class.html) 分层裁剪方式，直接使用项目 Flutter 3.47.5 组件，无外部源码复制。仅自定义照片增加裁剪，不生成合成文件。
