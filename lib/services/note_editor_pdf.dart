import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/services.dart';
import 'package:image/image.dart' as raster;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import '../features/capabilities/data/capability_cloud_sync.dart';
import '../models/note_attachment.dart';
import '../models/note_editor_document.dart';
import 'agent_result_pdf_document.dart';
import 'database_service.dart';
import 'note_editor_backend.dart' show editorResourceFile;
import 'note_editor_visual_artifact.dart';

/// Unique, immutable share file; delete its temporary directory after the share sheet returns.
Future<({File file, String name, String mimeType})> exportNotePdf(
  int noteId, {
  required String revision,
  Stream<Uint8List> Function(double heightPerWidth)? printed,
  Map<String, Uint8List> currentPreviews = const {},
}) async {
  final db = DatabaseService();
  final account = CapabilityCloudSync.instance.emailSessionRevision.value;
  final snapshot = await db.editorTransaction((tx, scope) async {
    final note = await db.editorNote(tx, noteId, scope);
    if (note.updatedAt != revision) throw StateError('笔记已更新，请先保存再导出');
    final resources = (await tx.query(
      'note_attachments',
      where: 'note_id=?',
      whereArgs: [noteId],
      orderBy: 'position,id',
    )).map(NoteAttachment.fromMap).toList();
    return (note, resources);
  });
  final (note, resources) = snapshot;
  final title = note.title.trim().isEmpty ? '未命名笔记' : note.title.trim();
  if(note.paperJson.isNotEmpty || note.contentDelta.contains('pi_note_figure') ||
      note.contentDelta.contains('pi_note_element')){
    if(printed==null)throw StateError('请在支持画板的编辑器中重新导出');
    final pages=await studyNotePdfBytes(title,printed);
    if((await db.getNoteById(noteId))?.updatedAt!=revision)throw StateError('笔记已更新，请重新导出');
    return _shareFile(title,pages,account);
  }
  final font = pw.Font.ttf(
    await rootBundle.load('assets/fonts/LXGWWenKai-Regular.ttf'),
  );
  final pdf = pw.Document(
    title: title,
    theme: pw.ThemeData.withFont(
      base: font,
      bold: font,
      italic: font,
      boldItalic: font,
    ),
  );
  final body = <pw.Widget>[
    pw.Text(
      title,
      style: const pw.TextStyle(fontSize: 24),
      overflow: pw.TextOverflow.span,
    ),
    pw.SizedBox(height: 12),
  ];
  var spans = <pw.InlineSpan>[];
  int ordinal = 0;
  void line(Map attrs) {
    final level = attrs['header'], list = attrs['list'];
    final prefix = switch (list) {
      'ordered' => '${++ordinal}. ',
      'bullet' => '• ',
      'checked' => '☑ ',
      'unchecked' => '☐ ',
      _ => attrs['blockquote'] == true ? '│ ' : '',
    };
    if (list != 'ordered') ordinal = 0;
    body.add(
      pw.RichText(
        overflow: pw.TextOverflow.span,
        textAlign: switch (attrs['align']) {
          'center' => pw.TextAlign.center,
          'right' => pw.TextAlign.right,
          'justify' => pw.TextAlign.justify,
          _ => pw.TextAlign.left,
        },
        text: pw.TextSpan(
          style: pw.TextStyle(
            fontSize: switch (level) {
              1 => 21,
              2 => 17,
              3 => 14,
              _ => 11,
            },
            lineSpacing: 3,
          ),
          children: [
            if (prefix.isNotEmpty) pw.TextSpan(text: prefix),
            ...spans,
            if (spans.isEmpty && prefix.isEmpty) const pw.TextSpan(text: ' '),
          ],
        ),
      ),
    );
    spans = [];
  }

  final byPath = {for (final a in resources) a.relativePath: a};
  final used = <String>{};
  Future<void> resource(
    String path, {
    bool visual = false,
    String? label,
  }) async {
    final item = byPath[path];
    final file = item == null
        ? null
        : await editorResourceFile(item.relativePath);
    used.add(path);
    if (file == null) {
      body.add(pw.Text("附件缺失 · ${item?.name ?? label ?? '未命名附件'}"));
      return;
    }
    if (visual) {
      if (await file.length() > NoteVisualArtifact.maxBytes) {
        throw const FormatException('可视化文件过大');
      }
      final artifact = NoteVisualArtifact.parse(await file.readAsBytes());
      body.addAll([
        pw.Text(artifact.title, style: const pw.TextStyle(fontSize: 15)),
        if (currentPreviews[path] case final Uint8List preview
            when preview.isNotEmpty && preview.length <= 4 * 1024 * 1024)
          pw.Image(
            pw.MemoryImage(preview),
            width: 490,
            height: 240,
            fit: pw.BoxFit.contain,
          )
        else
          pw.SvgImage(
            svg: artifact.previewSvg,
            customFontLookup: (_, _, _) => font,
            width: 490,
            height: 240,
            fit: pw.BoxFit.contain,
          ),
        pw.Text(artifact.summary, overflow: pw.TextOverflow.span),
      ]);
    } else if (item!.kind == 'image') {
      try {
        final bytes = await file.readAsBytes();
        final image = raster.decodeImage(bytes);
        if (image == null) throw const FormatException();
        final thumb = image.width > 1800 || image.height > 1800
            ? raster.copyResize(
                image,
                width: image.width >= image.height ? 1800 : null,
                height: image.height > image.width ? 1800 : null,
              )
            : image;
        body.add(
          pw.Image(
            pw.MemoryImage(raster.encodePng(thumb)),
            height: math.min(340, thumb.height.toDouble()),
            fit: pw.BoxFit.contain,
          ),
        );
      } on Exception {
        body.add(pw.Text('图片无法读取 · ${item.name}'));
      }
    } else {
      final kind = switch (item.kind) {
        'audio' => '音频',
        'video' => '视频',
        _ => '文件',
      };
      body.add(pw.Text('$kind · ${item.name}'));
    }
  }

  final ops = noteOperations(note.contentDelta, note.content);
  for (final op in ops) {
    final insert = op['insert'], attrs = (op['attributes'] as Map?) ?? const {};
    if (insert is String) {
      final parts = insert.split('\n');
      for (var i = 0; i < parts.length; i++) {
        if (parts[i].isNotEmpty) {
          final url = publicPdfWebUrl(
            Uri.tryParse(attrs['link']?.toString() ?? ''),
          );
          spans.add(
            pw.TextSpan(
              text: parts[i],
              annotation: url == null ? null : pw.AnnotationUrl(url),
              style: pw.TextStyle(
                fontWeight: attrs['bold'] == true ? pw.FontWeight.bold : null,
                renderingMode: attrs['bold'] == true
                    ? PdfTextRenderingMode.fillAndStroke
                    : null,
                fontStyle: attrs['italic'] == true ? pw.FontStyle.italic : null,
                decoration: attrs['strike'] == true
                    ? pw.TextDecoration.lineThrough
                    : attrs['underline'] == true || url != null
                    ? pw.TextDecoration.underline
                    : null,
                color: url == null ? null : PdfColors.blue700,
                background: attrs['code'] == true
                    ? const pw.BoxDecoration(color: PdfColors.grey200)
                    : null,
              ),
            ),
          );
        }
        if (i + 1 < parts.length) line(attrs);
      }
      continue;
    }
    final block = noteEmbed(insert as Map);
    final data = block.value;
    if (block.key == 'pi_note_link' && data is Map) {
      final url = publicPdfWebUrl(Uri.tryParse(data['url']?.toString() ?? ''));
      spans.add(
        pw.TextSpan(
          text: data['name']?.toString() ?? url ?? '链接',
          annotation: url == null ? null : pw.AnnotationUrl(url),
          style: const pw.TextStyle(color: PdfColors.blue700),
        ),
      );
      continue;
    }
    if (block.key == 'note_attachment' &&
        data is Map &&
        (data['kind'] == 'audio' || data['kind'] == 'file')) {
      final path = data['relativePath']?.toString();
      final item = byPath[path];
      final label = item?.name ?? data['name']?.toString() ?? '附件';
      if (path != null) used.add(path);
      final file = item == null
          ? null
          : await editorResourceFile(item.relativePath);
      spans.add(
        pw.TextSpan(
          text: file == null ? '附件缺失 · $label' : label,
          style: const pw.TextStyle(color: PdfColors.blue700),
        ),
      );
      continue;
    }
    if (spans.isNotEmpty) line({});
    switch (block.key) {
      case 'pi_note_table':
        body.addAll(_table(NoteEditorTable.decode(data)));
      case 'note_attachment' || 'pi_note_interactive':
        if (data is Map && data['relativePath'] is String) {
          await resource(
            data['relativePath'] as String,
            visual: block.key == 'pi_note_interactive',
            label: data['name']?.toString(),
          );
        } else {
          body.add(
            pw.Text(
              data is Map ? data['title']?.toString() ?? '可视化尚未生成' : '附件缺失',
            ),
          );
        }
      case 'pi_note_media_link':
        if (data is Map) {
          final url = publicPdfWebUrl(
            Uri.tryParse(data['url']?.toString() ?? ''),
          );
          body.add(
            pw.RichText(
              text: pw.TextSpan(
                text: data['kind'] == 'audio' ? '音频链接' : '视频链接',
                annotation: url == null ? null : pw.AnnotationUrl(url),
              ),
            ),
          );
        }
      case 'pi_note_visualization':
        if (data is Map) {
          body.add(pw.Text(data['title']?.toString() ?? '可视化'));
          for (final item in (data['items'] as List? ?? []).whereType<Map>()) {
            body.add(
              pw.Text(
                [
                  item['label'],
                  item['value'],
                  item['detail'],
                ].whereType<Object>().join(' · '),
              ),
            );
          }
        }
      case 'divider' || 'horizontal-rule':
        body.add(pw.Divider());
      case 'formula':
        body.add(pw.Text(data.toString()));
      default:
        body.add(pw.Text('[此内容块暂不支持打印]'));
    }
    if (data case {'layout': final Map layout}) {
      final text = layout['text'];
      if (text is String && text.isNotEmpty) body.add(pw.Paragraph(text: text));
    }
  }
  if (spans.isNotEmpty) line({});
  for (final a in resources.where(
    (a) => !a.isInline && !used.contains(a.relativePath),
  )) {
    await resource(a.relativePath);
  }
  pdf.addPage(
    pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(42),
      maxPages: 1000,
      build: (_) => body,
    ),
  );
  return _shareFile(title,await pdf.save(),account);
}

Future<Uint8List> studyNotePdfBytes(String title,Stream<Uint8List> Function(double) paper)async{
  final pdf=pw.Document(title:title);
  const page=PdfPageFormat.a4;
  const margin=18.0;
  final width=page.width-2*margin,height=page.height-2*margin;
  var count=0;
  await for(final bytes in paper((height-2)/width)){
    final image=pw.MemoryImage(bytes);
    pdf.addPage(pw.Page(pageFormat:page,margin:const pw.EdgeInsets.all(margin),
      build:(_)=>pw.Align(alignment:pw.Alignment.topCenter,
        child:pw.Image(image,width:width,fit:pw.BoxFit.contain))));
    count++;
  }
  if(count==0)throw StateError('没有可分享的页面');
  return pdf.save();
}

Future<({File file,String name,String mimeType})> _shareFile(String title,Uint8List bytes,int account)async{
  final directory = await (await getTemporaryDirectory()).createTemp(
    'note_pdf_',
  );
  final name = agentResultPdfFileName(title);
  try {
    final file = await File(
      p.join(directory.path, name),
    ).writeAsBytes(bytes, flush: true);
    if (CapabilityCloudSync.instance.emailSessionRevision.value != account) {
      throw StateError('账号已切换，请重新导出');
    }
    return (file: file, name: name, mimeType: 'application/pdf');
  } catch (_) {
    await directory.delete(recursive: true);
    rethrow;
  }
}

// Split exceptionally wide tables and tall cells so every cell can paginate.
Iterable<pw.Widget> _table(NoteEditorTable table) sync* {
  for (var from = 0; from < table.columnWidths.length; from += 6) {
    final end = math.min(from + 6, table.columnWidths.length);
    final rows = <pw.TableRow>[];
    for (var i = 0; i < table.rows.length; i++) {
      final cells = table.rows[i]
          .sublist(from, end)
          .map((s) => s.runes.toList())
          .toList();
      final chunks = cells
          .map((cell) => (cell.length / 90).ceil())
          .fold(1, math.max);
      for (var k = 0; k < chunks; k++) {
        rows.add(
          pw.TableRow(
            decoration: i == 0
                ? const pw.BoxDecoration(color: PdfColors.grey200)
                : null,
            children: [
              for (final cell in cells)
                pw.Padding(
                  padding: const pw.EdgeInsets.all(3),
                  child: pw.Text(
                    String.fromCharCodes(cell.skip(k * 90).take(90)),
                    style: const pw.TextStyle(fontSize: 9),
                  ),
                ),
            ],
          ),
        );
      }
    }
    yield pw.Table(
      border: pw.TableBorder.all(width: 0.4, color: PdfColors.grey400),
      columnWidths: {
        for (var i = from; i < end; i++)
          i - from: pw.FlexColumnWidth(
            (table.columnWidths[i] /
                    table.columnWidths.sublist(from, end).reduce(math.max))
                .clamp(0.12, 1.0),
          ),
      },
      children: rows,
    );
  }
}
