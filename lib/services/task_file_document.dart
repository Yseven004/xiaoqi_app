import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show compute;
import 'package:html/parser.dart' as html;
import 'package:xml/xml.dart';

import 'document_archive_safety.dart';
import 'docx_document_service.dart';
import 'note_editor_visual_artifact.dart';

String verifiedTaskFileHash(Uint8List bytes, Object? expected) {
  if (bytes.isEmpty) throw const FormatException('这份文件是空的');
  final hash = sha256.convert(bytes).toString();
  if (expected != null &&
      expected != '' &&
      hash != expected.toString().toLowerCase()) {
    throw const FormatException('文件版本已变化，请重新打开原回复');
  }
  return hash;
}

Future<String> previewFileHash(Uint8List bytes, Object? expected) async {
  if (bytes.length <= 512 * 1024) return verifiedTaskFileHash(bytes, expected);
  return compute(_verifyLargeFile, (bytes, expected?.toString()));
}

String _verifyLargeFile((Uint8List, String?) input) =>
    verifiedTaskFileHash(input.$1, input.$2);

/// One chat view only. Coalesce concurrent opens, retain verified versions in
/// memory, and never let an old account's late response refill a cleared cache.
class TaskPreviewCache {
  TaskPreviewCache({this.maxBytes = 12 * 1024 * 1024});

  final int maxBytes;
  final _ready = <(String, String, String), Uint8List>{};
  final _loading = <(String, String, String), Future<Uint8List>>{};
  int _size = 0;

  void clear() {
    _ready.clear();
    _loading.clear();
    _size = 0;
  }

  Future<Uint8List> load(
    String task,
    String id,
    Object? sha,
    Future<Uint8List> Function() download,
  ) {
    final hash = sha?.toString().toLowerCase() ?? '';
    final key = (task, id, hash);
    final hit = _ready.remove(key);
    if (hit != null) {
      _ready[key] = hit;
      return Future.value(hit);
    }
    return _loading.putIfAbsent(key, () {
      late final Future<Uint8List> pending;
      pending = Future.sync(download)
          .then((bytes) async {
            await previewFileHash(bytes, hash);
            if (hash.isNotEmpty &&
                bytes.length <= maxBytes &&
                identical(_loading[key], pending)) {
              while (_size + bytes.length > maxBytes || _ready.length >= 24) {
                _size -= _ready.remove(_ready.keys.first)!.length;
              }
              _ready[key] = bytes;
              _size += bytes.length;
            }
            return bytes;
          })
          .whenComplete(() {
            if (identical(_loading[key], pending)) _loading.remove(key);
          });
      return pending;
    });
  }
}

String taskFileError(Object error) => switch (error) {
  StateError(message: '任务不存在' || '产物不存在') => '找不到这份文件，可以请 π 重新生成。',
  StateError(:final message) when message.contains('过期') => '文件已过期，可以请 π 重新生成。',
  StateError(:final message)
      when message.contains('登录') || message.contains('权限') =>
    '当前账号无法打开这份文件。',
  FormatException(message: '这份文件是空的' || '文件版本已变化，请重新打开原回复') => error.message,
  _ => '暂时无法读取文件，请稍后重试。',
};

typedef TaskDocumentPart = ({String anchor, String text});

/// Preserve real worksheet labels even for sparse sheets. Avoid allocating a
/// huge rectangle for two distant cells. Large sets use the lazy cell list.
class TaskSheet {
  TaskSheet._(this.name, this.rows);
  final String name;
  final List<List<String>> rows;
  String anchor(int row, int col) =>
      '${name.isEmpty ? '' : '$name!'}${rows.first[col]}${rows[row].first}';

  static List<TaskSheet> group(List<TaskDocumentPart> parts) {
    if (parts.length > 2000) return const [];
    final groups = <String, Map<(int, String), String>>{};
    final address = RegExp(r'^(?:(.+)!)?([A-Z]+)([1-9][0-9]*)$');
    for (final part in parts) {
      final match = address.firstMatch(part.anchor);
      if (match == null) return const [];
      final row = int.tryParse(match.group(3)!);
      if (row == null) return const [];
      final group = groups.putIfAbsent(match.group(1) ?? '', () => {});
      final key = (row, match.group(2)!);
      if (group.containsKey(key)) return const [];
      group[key] = part.text;
    }
    var budget = 3000;
    final result = <TaskSheet>[];
    for (final entry in groups.entries) {
      final cells = entry.value;
      final numbers = cells.keys.map((k) => k.$1).toSet().toList()..sort();
      final labels = cells.keys.map((k) => k.$2).toSet().toList()
        ..sort(
          (a, b) => a.length == b.length
              ? a.compareTo(b)
              : a.length.compareTo(b.length),
        );
      budget -= (numbers.length + 1) * (labels.length + 1);
      if (budget < 0) return const [];
      result.add(
        TaskSheet._(entry.key, [
          ['', ...labels],
          for (final number in numbers)
            [
              '$number',
              for (final label in labels) cells[(number, label)] ?? '',
            ],
        ]),
      );
    }
    return result;
  }
}

/// Office content here is deliberately marked as extracted text. It cannot
/// replace an original or be used as a same-layout PDF.
class TaskDocument {
  const TaskDocument({
    this.source,
    this.parts = const [],
    this.notice,
    this.svg,
    this.visualization,
  });
  final String? svg;
  final TaskVisualization? visualization;
  final String? source;
  final List<TaskDocumentPart> parts;
  final String? notice;

  static const _text = {
    'txt',
    'md',
    'markdown',
    'mdx',
    'csv',
    'tsv',
    'html',
    'htm',
    'xml',
    'svg',
    'css',
    'scss',
    'json',
    'jsonl',
    'yaml',
    'yml',
    'toml',
    'js',
    'ts',
    'tsx',
    'jsx',
    'sql',
    'java',
    'kt',
    'py',
    'c',
    'cpp',
    'h',
    'sh',
    'rs',
    'dart',
    'swift',
    'go',
    'log',
    'tex',
    'ini',
    'rtf',
  };

  static TaskDocument read(({String ext, String type, Uint8List bytes}) input) {
    final (:ext, :type, :bytes) = input;
    if (ext == 'pdf') return const TaskDocument();
    if (const {'docx', 'pptx', 'xlsx'}.contains(ext)) {
      try {
        final parts = _readOffice(ext, bytes);
        if (parts.isNotEmpty) {
          return TaskDocument(
            parts: parts,
            notice: ext == 'xlsx'
                ? '仅预览单元格原值，公式、格式和合并区域以原件为准。'
                : '仅预览文字，图片、图表和排版请查看原件。',
          );
        }
      } on Object {
        // Password protection, invalid relationships, or an oversized archive.
      }
      return const TaskDocument(notice: '无法准确预览这份办公文件，请下载原件查看。');
    }
    if (!_text.contains(ext) && !type.startsWith('text/')) {
      return const TaskDocument(notice: '暂不支持预览这种格式，请下载原件查看。');
    }
    if (bytes.length > 2 * 1024 * 1024) {
      return const TaskDocument(notice: '文件较大，请下载原件查看完整内容。');
    }
    try {
      final source = utf8.decode(bytes);
      if (source.trim().isEmpty) {
        return const TaskDocument(notice: '文件里没有可显示的内容。');
      }
      if (ext == 'svg') {
        return TaskDocument(
          source: source,
          svg: NoteVisualArtifact.staticSvg(source),
        );
      }
      if (ext == 'json' && bytes.length <= NoteVisualArtifact.maxBytes) {
        final visual = NoteVisualArtifact.tryPreview(bytes);
        if (visual != null) {
          return TaskDocument(source: source, visualization: visual);
        }
      }
      if (ext == 'html' || ext == 'htm') {
        return TaskDocument(source: source, parts: htmlSummary(source));
      }
      if (ext == 'csv' || ext == 'tsv') {
        try {
          final parts = _table(source, ext == 'csv' ? ',' : '\t');
          return TaskDocument(source: source, parts: parts);
        } on FormatException {
          return TaskDocument(source: source, notice: '无法准确划分单元格，已显示原文。');
        }
      }
      return TaskDocument(source: source);
    } on FormatException {
      return const TaskDocument(notice: '无法识别文字编码，请下载原件查看。');
    }
  }

  static List<TaskDocumentPart> htmlSummary(String source) {
    final doc = html.parse(source);
    for (final node in doc.querySelectorAll(
      'script,style,template,noscript,iframe,object,svg,[hidden]',
    )) {
      node.remove();
    }
    final title = (doc.querySelector('h1') ?? doc.querySelector('title'))?.text
        .trim();
    final text = doc.body?.text.replaceAll(RegExp(r'\s+'), ' ').trim() ?? '';
    return [
      if (title != null && title.isNotEmpty) (anchor: '网页标题', text: title),
      if (text.isNotEmpty) (anchor: '网页正文', text: text),
    ];
  }
}

String _column(int n) {
  var label = '';
  for (var number = n + 1; number > 0; number = (number - 1) ~/ 26) {
    label = String.fromCharCode(65 + (number - 1) % 26) + label;
  }
  return label;
}

List<TaskDocumentPart> _table(String text, String delimiter) {
  final parts = <TaskDocumentPart>[];
  var row = 1, column = 0;
  var quoted = false;
  final value = StringBuffer();
  for (var i = 0; i <= text.length; i++) {
    final end = i == text.length;
    final char = end ? '\n' : text[i];
    if (char == '"') {
      if (quoted && i + 1 < text.length && text[i + 1] == '"') {
        value.write('"');
        i++;
      } else if (!quoted && value.isNotEmpty) {
        throw const FormatException();
      } else {
        quoted = !quoted;
      }
    } else if (!quoted && (char == delimiter || char == '\n' || char == '\r')) {
      if (value.isNotEmpty) {
        parts.add((anchor: '${_column(column)}$row', text: value.toString()));
      }
      value.clear();
      if (char == delimiter) {
        column++;
      } else {
        row++;
        column = 0;
        if (char == '\r' && i + 1 < text.length && text[i + 1] == '\n') i++;
      }
      if (parts.length > 30000) throw const FormatException();
    } else {
      value.write(char);
    }
  }
  if (quoted || parts.isEmpty) throw const FormatException();
  return parts;
}

/// Only show a thumbnail saved by the authoring application. Never substitute
/// a random media asset or a reconstruction from extracted slide text.
Uint8List? presentationThumbnail(Uint8List bytes) {
  if (bytes.length > 8 * 1024 * 1024) return null;
  DocumentArchiveSafety.preflightZip(
    bytes,
    maxEntries: 4000,
    maxExpandedBytes: 64 * 1024 * 1024,
  );
  final archive = ZipDecoder().decodeBytes(bytes);
  if (archive.findFile('ppt/presentation.xml') == null) return null;
  for (final ext in ['jpeg', 'jpg', 'png']) {
    final entry = archive.findFile('docProps/thumbnail.$ext');
    if (entry == null || entry.size <= 0 || entry.size > 1024 * 1024) continue;
    return entry.content;
  }
  return null;
}

List<TaskDocumentPart> _readOffice(String ext, Uint8List bytes) {
  if (bytes.length > 32 * 1024 * 1024) throw const FormatException();
  DocumentArchiveSafety.preflightZip(
    bytes,
    maxEntries: 4000,
    maxExpandedBytes: 64 * 1024 * 1024,
  );
  if (ext == 'docx') {
    final doc = const DocxDocumentService().parseBytes(bytes);
    return [
      for (final (i, chapter) in doc.chapters.indexed)
        if (chapter.plainText.trim().isNotEmpty)
          (anchor: '第 ${i + 1} 节', text: chapter.plainText),
    ];
  }
  final archive = ZipDecoder().decodeBytes(bytes);
  XmlElement read(String name) {
    final file = archive.findFile(name);
    if (file == null || file.size > 8 * 1024 * 1024) {
      throw const FormatException();
    }
    final text = utf8.decode(file.content);
    if (text.contains('<!DOCTYPE') || text.contains('<!ENTITY')) {
      throw const FormatException();
    }
    return XmlDocument.parse(text).rootElement;
  }

  Iterable<XmlElement> elements(XmlElement root, String name) =>
      root.descendantElements.where((element) => element.localName == name);
  String textOf(XmlElement root) =>
      elements(root, 't').map((n) => n.innerText).join();
  final slides = ext == 'pptx';
  final folder = slides ? 'ppt' : 'xl';
  final root = slides ? 'presentation.xml' : 'workbook.xml';
  final relationships = {
    for (final rel in elements(
      read('$folder/_rels/$root.rels'),
      'Relationship',
    ))
      if (rel.getAttribute('TargetMode') != 'External')
        rel.getAttribute('Id'): rel.getAttribute('Target'),
  };
  final shared = !slides && archive.findFile('xl/sharedStrings.xml') != null
      ? elements(read('xl/sharedStrings.xml'), 'si').map(textOf).toList()
      : const <String>[];
  final parts = <TaskDocumentPart>[];
  final pages = elements(read('$folder/$root'), slides ? 'sldId' : 'sheet');
  final seen = <String>{};
  for (final (i, page) in pages.indexed) {
    final path = relationships[page.getAttribute('r:id')];
    if (path == null ||
        !seen.add(path) ||
        path.contains('..') ||
        path.contains(':')) {
      throw const FormatException();
    }
    final target = path.startsWith('/') ? path.substring(1) : '$folder/$path';
    if (!target.startsWith(slides ? 'ppt/slides/' : 'xl/worksheets/')) {
      throw const FormatException();
    }
    final content = read(target);
    if (slides) {
      final text = elements(
        content,
        'p',
      ).map(textOf).where((s) => s.isNotEmpty).join('\n');
      parts.add((
        anchor: '第 ${i + 1} 张',
        text: text.isEmpty ? '此页没有可提取的文字' : text,
      ));
      continue;
    }
    final title = page.getAttribute('name');
    if (title == null) throw const FormatException();
    for (final cell in elements(content, 'c')) {
      final ref = cell.getAttribute('r');
      if (ref == null || !RegExp(r'^[A-Z]{1,3}[1-9][0-9]*$').hasMatch(ref)) {
        throw const FormatException();
      }
      var value = elements(cell, 'v').firstOrNull?.innerText ?? '';
      if (cell.getAttribute('t') == 's') value = shared[int.parse(value)];
      if (cell.getAttribute('t') == 'inlineStr') value = textOf(cell);
      if (elements(cell, 'f').isNotEmpty && value.isEmpty) value = '公式没有缓存值';
      if (value.isNotEmpty) parts.add((anchor: '$title!$ref', text: value));
      if (parts.length > 30000) throw const FormatException();
    }
  }
  return parts;
}
