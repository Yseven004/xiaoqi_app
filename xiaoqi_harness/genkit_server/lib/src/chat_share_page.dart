import 'dart:convert';

import 'package:markdown/markdown.dart' as md;

String _escape(Object? text) =>
    const HtmlEscape().convert(text?.toString() ?? '');

String _link(Object? target, String label) {
  final uri = Uri.tryParse(target?.toString() ?? '');
  if (uri == null ||
      !const {'https', 'http'}.contains(uri.scheme) ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty) {
    return label;
  }
  return '<a href="${_escape(uri)}" rel="nofollow noopener noreferrer">$label</a>';
}

// Markdown may contain arbitrary HTML. Emit only these tags and validated
// links, never raw markup, event attributes or remote media.
String _node(md.Node node) {
  if (node is! md.Element) return _escape(node.textContent);
  final content = node.children?.map(_node).join() ?? '';
  final tag = node.tag;
  return switch (tag) {
    'a' => _link(node.attributes['href'], content),
    'img' => _escape(node.attributes['alt']),
    'br' || 'hr' => '<$tag>',
    'table' => '<div class="scroll"><table>$content</table></div>',
    'thead' ||
    'tbody' ||
    'tr' ||
    'th' ||
    'td' ||
    'p' ||
    'strong' ||
    'em' ||
    'del' ||
    'blockquote' ||
    'pre' ||
    'code' ||
    'h1' ||
    'h2' ||
    'h3' ||
    'h4' ||
    'h5' ||
    'h6' ||
    'ol' ||
    'ul' ||
    'li' => '<$tag>$content</$tag>',
    _ => content,
  };
}

String _renderRound(Map round) {
  final sources = (round['sources'] as List? ?? const [])
      .whereType<Map>()
      .map(
        (source) =>
            '<li>${_link(source['url'], _escape(source['title']))}</li>',
      )
      .join();
  final doc = md.Document(
    extensionSet: md.ExtensionSet.gitHubFlavored,
    encodeHtml: false,
  );
  final answer = doc.parseLines(
    const LineSplitter().convert(round['answer'] as String? ?? ''),
  );
  return '''<article>
<div class="question">${_escape(round['question'])}</div>
<div class="answer">${answer.map(_node).join()}</div>
${sources.isEmpty ? '' : '<aside>网页来源<ol>$sources</ol></aside>'}
</article>''';
}

String renderChatSharePage(Iterable<Map> rounds) =>
    '''<!doctype html>
<html lang="zh-CN"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<meta name="robots" content="noindex,nofollow,noarchive">
<title>分享的对话</title>
<style>
*{box-sizing:border-box}
body{margin:0;background:white;color:#191919;font:16px/1.6 system-ui,sans-serif;overflow-wrap:anywhere}
header{padding:16px;text-align:center;font-weight:700;font-size:18px}
main{max-width:760px;margin:auto;padding:12px clamp(18px,5vw,36px) 48px}
article+article{margin-top:36px}
.question{width:fit-content;max-width:85%;margin:0 0 18px auto;padding:7px 14px;background:#f5f5f5;border-radius:20px;white-space:pre-wrap}
.answer{font:17px/1.65 "Songti SC","Noto Serif CJK SC","SimSun",serif}
.answer p{margin:.7em 0;white-space:pre-line}
h1,h2,h3,h4,h5,h6{font-size:1.12em}
.scroll,pre{overflow-x:auto}
table{border-collapse:collapse;width:100%;font-size:.94em}
th,td{text-align:left;vertical-align:top;padding:5px 12px 5px 0;border-bottom:1px solid #eaeaea;min-width:5em}
th{border-color:#dadada}
pre{padding:12px;background:#f5f5f5;border-radius:10px}
blockquote{margin:0;padding-left:12px;border-left:3px solid #ddd}
ol,ul{padding-left:1.5em}a{color:#2366a0}
aside,footer{font-size:14px;color:#707070}
footer{display:flex;align-items:center;justify-content:space-between;gap:12px;margin-top:36px}
</style></head>
<body><header>分享的对话</header><main>${rounds.map(_renderRound).join()}
<footer>内容由 AI 生成，仅供参考
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 44 36" width="44" height="36" aria-hidden="true"><path fill="#fff9f0" stroke="#1e1d1c" stroke-width="2" stroke-linejoin="round" d="M18 2h8v2h2v4h4v2h2v3h3v3h2v2h2v2h1v8h-2v2h-3v2h-3v2h-6v-2H16v2h-6v-2H7v-2H4v-2H2v-8h2v-3h3v-3h3v-3h2V9h4V4h2z"/><path stroke="#1e1d1c" stroke-width="2.6" stroke-linecap="round" d="M17 16v3m10-3v3"/></svg>
</footer></main></body></html>''';
