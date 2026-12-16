const compressionSkill = 'context-compression';
const compressionName = '上下文压缩';
const compressionVersion = '1.0.0';
const compressionDescription = '精简早期对话，保留任务进度';
const compressionGuide = '''
在市场打开开关后，进入普通聊天，在「快捷操作」中点击「上下文压缩」。占用比例按当前分支估算。回复生成或输出期间暂不支持压缩。

π 会把较早的对话整理为摘要，保留最近一轮和聊天原文。压缩期间可以编辑草稿，完成后可以继续发送消息。没有可精简的内容时，原上下文保持不变。

手动压缩仅通过快捷操作触发，不写入长期记忆。关闭开关后，接近输入上限时的自动压缩仍然生效。
''';
const compressionSource = '# 上下文压缩\n\n$compressionGuide';
