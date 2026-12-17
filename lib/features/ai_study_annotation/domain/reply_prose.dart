/// Display-only protection for control examples accidentally written into
/// ordinary Markdown by a model. Only the official data parts drive A2UI.
final _codeRequest = RegExp(
  r'源码|源代码|代码|编程|调试|报文|协议示例|接口示例|伪代码|脚本示例|'
  r'(?:写|给|展示|输出|返回|提供|生成|查看|需要|示例|用).{0,20}(?:jsonl?|xml|yaml|sql|html\s*片段)|'
  r'(?:jsonl?|xml|yaml|html|sql).{0,8}(?:示例|格式|模板|片段|怎么写)|'
  r'\b(?:code|snippet|payload|debug|schema|jsonl?|xml|yaml|sql)\b',
  caseSensitive: false,
);
final _noCode = RegExp(
  r'(?:不要|不用|不需要|无需|禁止|别)(?:输出|给我|展示|显示|写|回复|再|提供){0,3}(?:任何)?(?:源?代码|源码|JSON)|\bno code\b',
  caseSensitive: false,
);
// A later instruction may explicitly revoke an earlier request for code.
bool? replyCodePreference(String request) {
  if (_noCode.hasMatch(request)) return false;
  return _codeRequest.hasMatch(request) ? true : null;
}

const _controlKeys = [
  'beginRendering',
  'surfaceUpdate',
  'dataModelUpdate',
  'deleteSurface',
  'createSurface',
  'updateComponents',
  'updateDataModel',
  'userAction',
  'tool_calls',
  'toolRequest',
  'toolResponse',
  'function_call',
  'inline_questions',
  'steering_receipts',
];
final _key = RegExp(
  r'^\s*(?:\[\s*)?\{\s*"(?:version"\s*:\s*"v?0\.\d+(?:\.\d+)?"\s*,\s*")?(\w*)',
);
final _afterName = RegExp(r'^"\s*:\s*"(?:[^"\\]|\\.)+"\s*,\s*"(\w*)');
final _fence = RegExp(r'^([~]{3,}|[\x60]{3,})(.*)$');
final _tag = RegExp(
  r'^<(a2ui|tool_call|tool_response|function_call)(?:\s[^>]*)?>',
  caseSensitive: false,
);
final _controlCaption = RegExp(
  r'^(?:(?:下面|以下|这是|这里|本轮|已|根据).{0,150}A2UI.{0,100}(?:描述|弹窗|协议|渲染|配置|JSON).{0,180}|'
  r'(?:本轮|此次|本次)(?:弹窗|提问)|第\s*\d+\s*(?:轮|题)\s*[:：].{0,80}|'
  r'(?:A2UI|工具调用)(?:描述|弹窗|协议|配置|参数|JSON)?)\s*[:：]?$',
  caseSensitive: false,
);

bool _isControl(String value, bool unfinished) {
  if (_tag.hasMatch(value)) return true;
  if (unfinished) {
    if (RegExp(r'^(?:\[\s*)?(?:\{\s*)?$').hasMatch(value)) return true;
    if (const [
      '<a2ui>',
      '<tool_call>',
      '<tool_response>',
      '<function_call>',
    ].any((prefix) => prefix.startsWith(value))) {
      return true;
    }
  }
  final match = _key.firstMatch(value);
  if (match == null) return false;
  final key = match[1]!;
  if (unfinished) {
    if (match.end == value.length &&
        (_controlKeys.any((name) => name.startsWith(key)) ||
            'name'.startsWith(key) ||
            'version'.startsWith(key))) {
      return true;
    }
    if (key == 'version' &&
        !value.substring(match.end).contains(RegExp(r',\s*"'))) {
      return true;
    }
  }
  if (_controlKeys.contains(key) && value.startsWith('"', match.end)) {
    return true;
  }
  if (key != 'name') return false;
  // Wait for the second key to distinguish a tool call from ordinary data.
  final tail = value.substring(match.end);
  final second = _afterName.firstMatch(tail);
  if (second == null) return unfinished && !tail.contains('}');
  if (unfinished && second.end == tail.length) {
    return 'arguments'.startsWith(second[1]!);
  }
  return second[1] == 'arguments' && tail.startsWith('"', second.end);
}

/// Find the end of a bare control block without swallowing the next paragraph.
/// Strings may themselves contain escaped quotes, braces or brackets.
int _endOfBlock(String value, int start, String? tag) {
  if (tag != null) {
    final end = value.indexOf('</$tag>', start);
    return end < 0 ? value.length : end + tag.length + 3;
  }
  var depth = 0;
  var quoted = false;
  for (var i = start; i < value.length; i++) {
    final c = value.codeUnitAt(i);
    if (quoted && c == 92) {
      i++;
    } else if (c == 34) {
      quoted = !quoted;
    } else if (!quoted) {
      if (c == 91 || c == 123) depth++;
      if ((c == 93 || c == 125) && --depth == 0) return i + 1;
    }
  }
  return value.length;
}

/// Run after splitting at the original offsets. A partial control block stays
/// out of the stream. Ordinary code and user-requested examples stay verbatim.
String replyProse(
  String text, {
  bool allowExamples = false,
  bool streaming = false,
}) {
  if (allowExamples ||
      (!text.contains('{') &&
          !text.contains('<') &&
          !text.contains('~~~') &&
          !text.contains('```'))) {
    return text;
  }
  final result = StringBuffer();
  var cursor = 0;
  var removed = false;
  while (cursor < text.length) {
    final newline = text.indexOf('\n', cursor);
    final end = newline < 0 ? text.length : newline + 1;
    final line = text.substring(cursor, end).trim();
    final fence = _fence.firstMatch(line);
    var next = end;
    var omit = false;
    if (fence != null) {
      final ticks = fence[1]!;
      final language = fence[2]!.trim().toLowerCase();
      final eligible = const {
        '',
        'json',
        'jsonl',
        'jsonc',
        'a2ui',
        'xml',
        'text',
        'javascript',
        'js',
      }.contains(language);
      var closing = end;
      while (closing < text.length) {
        final pos = text.indexOf('\n', closing);
        next = pos < 0 ? text.length : pos + 1;
        final candidate = text.substring(closing, next).trim();
        if (candidate.startsWith(ticks) &&
            candidate.replaceAll(ticks[0], '').isEmpty) {
          break;
        }
        closing = next;
      }
      final block = text.substring(end, closing).trim();
      final partial = streaming && closing == text.length;
      omit =
          language == 'a2ui' ||
          eligible &&
              (_isControl(block, partial) || (partial && block.isEmpty));
    } else if (line.isNotEmpty &&
        (line[0] == '{' || line[0] == '[' || line[0] == '<')) {
      final start = cursor + text.substring(cursor, end).indexOf(line);
      final head = text.substring(
        start,
        start + 512 < text.length ? start + 512 : text.length,
      );
      if (_isControl(head, streaming && start + head.length == text.length)) {
        final close = _endOfBlock(text, start, _tag.firstMatch(head)?[1]);
        next = close < text.length && text[close] == '\n' ? close + 1 : close;
        omit = true;
      }
    }
    if (omit) {
      removed = true;
      var prior = result.toString().trimRight();
      while (prior.isNotEmpty) {
        final lastLine = prior.lastIndexOf('\n') + 1;
        if (!_controlCaption.hasMatch(
          prior.substring(lastLine).replaceAll(RegExp(r'^[#*\s]+|\*+$'), ''),
        )) {
          break;
        }
        result
          ..clear()
          ..write(prior.substring(0, lastLine));
        prior = result.toString().trimRight();
      }
    } else {
      result.write(text.substring(cursor, next));
    }
    cursor = next;
  }
  if (!removed) return text;
  final visible = result
      .toString()
      .replaceAll(RegExp(r'\n{3,}'), '\n\n')
      .trimLeft();
  return streaming ? visible : visible.trimRight();
}
