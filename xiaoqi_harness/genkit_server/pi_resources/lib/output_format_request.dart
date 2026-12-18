/// A narrow empty-input guard. Callers first exclude prior context, selected
/// content and explicit actions. Any topic, source or example leaves this path.
String? missingFormatSubject(String text) {
  final compact = text.trim().replaceAll(RegExp(r'\s+'), '');
  if (compact.length > 48) return null;
  final format = _onlyFormat.firstMatch(compact)?.group(1);
  return format == null ? null : '你想把什么内容做成$format？';
}

final _onlyFormat = RegExp(
  r'^(?:请|麻烦)?(?:你)?(?:帮我|给我|为我|替我)?'
  r'(?:生成|制作|创建|做|整理|输出|列|写|画|给|来)(?:一下|一个|一张|一份|一篇|个|张|份|篇|成|出)?'
  r'(?:Markdown)?(表格|表|图表|清单|思维导图|大纲|报告|文档|PPT)'
  r'(?:给我|让我|我)?(?:看一看|看看|看下|看一下|瞧瞧)?(?:吧|呗|好吗|可以吗)?[。！？!?.]*$',
  caseSensitive: false,
);
