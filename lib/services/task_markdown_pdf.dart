import 'dart:convert';
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:markdown/markdown.dart' as md;

import 'agent_result_pdf_document.dart';

/// Never fetch author-supplied URLs or local paths while previewing or exporting.
Uint8List? taskMarkdownImage(String? source) {
  if (source == null || source.length > 2500000) return null;
  if (!source.startsWith('data:image/png;base64,') &&
      !source.startsWith('data:image/jpeg;base64,')) {
    return null;
  }
  try {
    final bytes = base64Decode(source.substring(source.indexOf(',') + 1));
    final img.Decoder decoder = source.startsWith('data:image/png;')
        ? img.PngDecoder()
        : img.JpegDecoder();
    final info = decoder.startDecode(bytes);
    if (info == null ||
        info.width * info.height > 8000000 ||
        info.numFrames != 1) {
      return null;
    }
    return bytes;
  } on Object {
    return null;
  }
}

List<AgentResultPdfRow> taskMarkdownRows(String source) {
  final doc = md.Document(
    extensionSet: md.ExtensionSet.gitHubWeb,
    encodeHtml: false,
  );
  final rows = <AgentResultPdfRow>[];
  final images = <Uint8List>[];
  List<AgentResultPdfRun> runs(md.Node node, [Uri? link]) {
    if (node is! md.Element) {
      return [AgentResultPdfRun(node.textContent, url: link)];
    }
    if (node.tag == 'br') return [const AgentResultPdfRun('\n')];
    if (node.tag == 'a') link = Uri.tryParse(node.attributes['href'] ?? '');
    if (node.tag == 'img') {
      final image = taskMarkdownImage(node.attributes['src']);
      if (image != null) {
        images.add(image);
        return [];
      }
      final alt = node.attributes['alt'] ?? '';
      return [
        AgentResultPdfRun(
          '［图片未嵌入 $alt］',
          url: Uri.tryParse(node.attributes['src'] ?? ''),
        ),
      ];
    }
    return [
      for (final part in node.children ?? const <md.Node>[])
        ...runs(part, link),
    ];
  }

  void add(md.Node node, {String prefix = ''}) {
    if (node is! md.Element) {
      if (node.textContent.trim().isNotEmpty) {
        rows.add(AgentResultPdfRow([runs(node)]));
      }
      return;
    }
    final children = node.children ?? const <md.Node>[];
    if (const {
      'table',
      'thead',
      'tbody',
      'blockquote',
      'ol',
      'ul',
    }.contains(node.tag)) {
      var counter = int.tryParse(node.attributes['start'] ?? '1') ?? 1;
      for (final child in children) {
        add(
          child,
          prefix: switch (node.tag) {
            'ol' => '${counter++}. ',
            'ul' => '• ',
            'blockquote' => '› ',
            _ => '',
          },
        );
      }
      return;
    }
    if (node.tag == 'tr') {
      rows.add(
        AgentResultPdfRow(
          [for (final cell in children.whereType<md.Element>()) runs(cell)],
          tableHeader: children.whereType<md.Element>().any(
            (cell) => cell.tag == 'th',
          ),
        ),
      );
    } else {
      final content = runs(node);
      if (prefix.isNotEmpty && content.isNotEmpty) {
        if (content.first.url == null) {
          content[0] = AgentResultPdfRun('$prefix${content.first.text}');
        } else {
          content.insert(0, AgentResultPdfRun(prefix));
        }
      }
      final heading = RegExp(r'^h([1-6])$').firstMatch(node.tag)?.group(1);
      if (content.isNotEmpty) {
        rows.add(
          AgentResultPdfRow([
            content,
          ], heading: int.tryParse(heading ?? '') ?? 0),
        );
      }
    }
    for (final image in images) {
      rows.add(AgentResultPdfRow(const [], image: image));
    }
    images.clear();
  }

  for (final node in doc.parseLines(const LineSplitter().convert(source))) {
    add(node);
  }
  return rows;
}

Future<Uint8List> taskMarkdownPdf(
  ({String source, String title, ByteData font}) data,
) => buildAgentResultCardPdf(
  title: data.title,
  rows: taskMarkdownRows(data.source),
  font: data.font,
);
