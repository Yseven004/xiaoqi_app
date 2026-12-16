import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

/// One selectable text run. The caller supplies a verified public citation URL.
final class AgentResultPdfRun {
  const AgentResultPdfRun(this.text, {this.url});

  final String text;
  final Uri? url;
}

/// One row of text cells. A single cell takes the full available width.
final class AgentResultPdfRow {
  const AgentResultPdfRow(
    this.cells, {
    this.image,
    this.heading = 0,
    this.tableHeader = false,
  });

  final List<List<AgentResultPdfRun>> cells;
  final Uint8List? image;
  final int heading;
  final bool tableHeader;
}

const _ink = PdfColor.fromInt(0xFF1F2328);
const _linkInk = PdfColor.fromInt(0xFF175CB7);
const _rule = PdfColor.fromInt(0xFFE7E8EB);

String agentResultPdfFileName(String title) {
  final stem = title
      .trim()
      .replaceFirst(RegExp(r'\.pdf$', caseSensitive: false), '')
      .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), '_');
  var name = String.fromCharCodes(
    stem.runes.take(100),
  ).replaceFirst(RegExp(r'[ .]+$'), '');
  if (name.isEmpty) name = '聊天结果';
  if (RegExp(
    r'^(?:CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(?:\.|$)',
    caseSensitive: false,
  ).hasMatch(name)) {
    name = '_$name';
  }
  return '$name.pdf';
}

Future<Uint8List> buildAgentResultCardPdf({
  required String title,
  required List<AgentResultPdfRow> rows,
  required ByteData font,
}) async {
  final heading = title.trim().isEmpty ? '聊天结果' : title.trim();
  final document = pw.Document(
    title: heading,
    theme: pw.ThemeData.withFont(base: pw.Font.ttf(font)),
  );
  document.addPage(
    pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(44),
      maxPages: 500,
      footer: (context) => pw.Center(
        child: pw.Padding(
          padding: const pw.EdgeInsets.only(top: 12),
          child: pw.Text(
            '${context.pageNumber} / ${context.pagesCount}',
            style: const pw.TextStyle(fontSize: 10, color: _ink),
          ),
        ),
      ),
      build: (_) => [
        if (rows.isEmpty || rows.first.heading == 0) ...[
          pw.Text(
            heading,
            style: const pw.TextStyle(
              color: _ink,
              fontSize: 22,
              lineSpacing: 3,
            ),
            overflow: pw.TextOverflow.span,
          ),
          pw.SizedBox(height: 14),
        ],
        ..._documentParts(rows),
      ],
    ),
  );
  return document.save();
}

Iterable<pw.Widget> _documentParts(List<AgentResultPdfRow> rows) sync* {
  for (var index = 0; index < rows.length; index++) {
    final row = rows[index];
    if (row.image case final image?) {
      yield pw.Container(
        constraints: const pw.BoxConstraints(maxWidth: 500, maxHeight: 650),
        child: pw.Image(pw.MemoryImage(image), fit: pw.BoxFit.contain),
      );
    } else if (row.heading > 0) {
      yield pw.SizedBox(height: 10);
      yield _pdfText(row.cells.first, fontSize: 23 - row.heading.toDouble());
      yield pw.SizedBox(height: 12);
    } else if (row.tableHeader &&
        row.cells.length >= 2 &&
        row.cells.length <= 5 &&
        row.cells.every(_fitsColumn)) {
      final table = [row];
      while (index + 1 < rows.length) {
        final next = rows[index + 1];
        if (next.tableHeader ||
            next.cells.length != row.cells.length ||
            !next.cells.every(_fitsColumn)) {
          break;
        }
        table.add(next);
        index++;
      }
      yield pw.Table(
        defaultColumnWidth: const pw.FlexColumnWidth(),
        border: const pw.TableBorder(
          horizontalInside: pw.BorderSide(color: _rule, width: .5),
        ),
        children: [
          for (final line in table)
            pw.TableRow(
              repeat: line.tableHeader,
              children: [
                for (final cell in line.cells)
                  pw.Padding(
                    padding: const pw.EdgeInsets.fromLTRB(0, 7, 10, 7),
                    child: _pdfText(cell, fontSize: line.tableHeader ? 12 : 11),
                  ),
              ],
            ),
        ],
      );
      yield pw.SizedBox(height: 14);
    } else if (row.cells.length == 1) {
      yield _pdfText(row.cells.first);
      yield pw.SizedBox(height: 9);
    } else if (row.cells.isNotEmpty) {
      yield* _pdfRow(row);
    }
  }
}

List<pw.Widget> _pdfRow(AgentResultPdfRow row) {
  final cells = row.cells;
  // Keep compact rows in columns. Long cells can span pages as paragraphs.
  if (cells.length >= 2 && cells.length <= 4 && cells.every(_fitsColumn)) {
    return [
      pw.Row(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          for (var index = 0; index < cells.length; index++)
            pw.Expanded(
              child: pw.Padding(
                padding: const pw.EdgeInsets.only(right: 12),
                child: _pdfText(cells[index]),
              ),
            ),
        ],
      ),
      pw.Divider(color: _rule, height: 14, thickness: 0.5),
    ];
  }
  return [
    for (final cell in cells)
      if (cell.isNotEmpty) ...[_pdfText(cell), pw.SizedBox(height: 5)],
    pw.Divider(color: _rule, height: 14, thickness: 0.5),
  ];
}

bool _fitsColumn(List<AgentResultPdfRun> cell) {
  final text = cell.map((run) => run.text).join();
  return text.runes.take(221).length <= 220 &&
      '\n'.allMatches(text).length <= 12;
}

pw.RichText _pdfText(List<AgentResultPdfRun> runs, {double fontSize = 11}) =>
    pw.RichText(
      overflow: pw.TextOverflow.span,
      text: pw.TextSpan(
        style: pw.TextStyle(color: _ink, fontSize: fontSize, lineSpacing: 3),
        children: [
          for (final run in runs)
            if (publicPdfWebUrl(run.url) case final url?)
              pw.TextSpan(
                text: run.text,
                style: const pw.TextStyle(color: _linkInk),
                annotation: pw.AnnotationUrl(url),
              )
            else
              pw.TextSpan(text: run.text),
        ],
      ),
    );

String? publicPdfWebUrl(Uri? url) {
  if (url == null ||
      (url.scheme != 'http' && url.scheme != 'https') ||
      url.userInfo.isNotEmpty) {
    return null;
  }
  final host = url.host.replaceFirst(RegExp(r'\.$'), '');
  if (!RegExp(r'^(?:[a-z0-9-]+\.)+[a-z][a-z0-9-]*$').hasMatch(host) ||
      host.endsWith('.localhost') ||
      host.endsWith('.local') ||
      host.endsWith('.internal')) {
    return null;
  }
  return url.toString();
}
