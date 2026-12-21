import 'dart:convert';

/// Only for display, export and inspection. Never write this projection back
/// to a package or use it to identify a tool, authorize it, or run it.
const _mask = '[已隐藏]';
final _privateBlock = RegExp(
  r'-----BEGIN [A-Z ]*PRIVATE KEY-----[\s\S]*?(?:-----END [A-Z ]*PRIVATE KEY-----|$)',
  caseSensitive: false,
);
final _credential = RegExp(
  r'''(?:^|[^a-z0-9])(?:[a-z0-9_-]{0,96}?(?:api[_-]?key|access[_-]?key|private[_-]?key|(?:refresh|access|auth|id|session|client)?[_-]?token|password|passwd|secret|cookie|authorization|credential)|密钥|口令|密码|令牌)["']?\s*[:=：]''',
  caseSensitive: false,
);
final _keyToken = RegExp(
  r'\b(?:bearer\s+[^\s,]+|basic\s+[a-z0-9+/=]{8,}|(?:sk-|ark-|gh[pousr]_|github_pat_|AKIA|xox[baprs]-)[a-z0-9_-]{10,}|eyJ[a-z0-9_-]{8,}\.[a-z0-9_-]+\.[a-z0-9_-]+)',
  caseSensitive: false,
);
final _sensitiveLink = RegExp(
  r'''(?:https?|wss?)://[^\s/]*@|(?:https?|wss?)://[^\s?#]+[?][^\s]*=|file://|[a-z]:\\Users\\|/(?:Users|home)/[^/\s]+/''',
  caseSensitive: false,
);
final _sensitivePath = RegExp(
  r'(?:^|[/_. -])(?:secret[s]?|token[s]?|private|credential[s]?|auth|env|password[s]?|cookie[s]?|settings|config|account[s]?|id_rsa|session[s]?|\.?mcp|key[s]?|日志|密码|令牌|密钥|凭据)(?:$|[/_. -])',
  caseSensitive: false,
);

String displaySkillText(String source) {
  if (source.isEmpty) return source;
  // A redacted line must not leave a multiline scalar or nested object behind.
  var hiddenIndent = -1;
  final lines = source.replaceAll(_privateBlock, _mask).split('\n');
  for (var i = 0; i < lines.length; i++) {
    final line = lines[i];
    final trimmed = line.trimLeft();
    if (trimmed.isEmpty) continue;
    final indent = line.length - trimmed.length;
    if (hiddenIndent >= 0 && indent > hiddenIndent) {
      lines[i] = _mask;
      continue;
    }
    hiddenIndent = -1;
    if (_credential.hasMatch(line) || _sensitiveLink.hasMatch(line)) {
      lines[i] = _mask;
      hiddenIndent = indent;
    } else {
      lines[i] = line.replaceAll(_keyToken, _mask);
    }
  }
  return lines.join('\n');
}

const maxSkillTextBytes = 768 * 1024;
const maxSkillImageBytes = 4 * 1024 * 1024;
bool isSkillRaster(String path) =>
    const {'png', 'jpg', 'jpeg', 'webp'}.contains(path.split('.').last.toLowerCase());

/// Input is always relative to the containing SKILL.md. In particular this
/// excludes package manifests, connection configs, arbitrary executable files,
/// dot folders and any sibling skill in an imported plugin.
bool canDisplaySkillReference(String path) {
  if (path.length > 260 ||
      path.isEmpty ||
      path == 'SKILL.md' ||
      path.contains(RegExp(r'[\x00-\x1f\x7f\\:%?#<>"|*\u202a-\u202e\u2066-\u2069]')) ||
      _sensitivePath.hasMatch(path) ||
      displaySkillText(path) != path)
    return false;
  final parts = path.split('/');
  if (parts.length > 12 || parts.any((s) => s.isEmpty || s.startsWith('.') || s.trim() != s))
    return false;
  if (parts.length > 1 &&
      !const {
        'references',
        'resources',
        'reference',
        'docs',
        'guide',
        'guides',
        'examples',
        'samples',
        'assets',
        'images',
        'templates',
        'cases',
        'scripts',
        '示范',
        '示例',
        '案例',
        '指南',
        '参考',
        '素材',
        '模板',
        '图片',
      }.contains(parts.first.toLowerCase()))
    return false;
  if (parts.last.toLowerCase() == 'skill.md' ||
      parts.last.toLowerCase() == 'xiaoqi-capability.json')
    return false;
  final ext = parts.last.split('.').last.toLowerCase();
  if (parts.length == 1 && !const {'md', 'txt'}.contains(ext)) return false;
  return isSkillRaster(path) ||
      const {
        'md',
        'txt',
        'json',
        'yaml',
        'yml',
        'csv',
        'tsv',
        'tex',
        'mmd',
        'py',
        'ts',
        'js',
        'dart',
        'sh',
      }.contains(ext);
}

String? readSkillReferenceText(List<int> bytes) {
  if (bytes.length > maxSkillTextBytes || bytes.contains(0)) return null;
  try {
    return displaySkillText(utf8.decode(bytes));
  } on FormatException {
    return null;
  }
}
