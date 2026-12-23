import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter_quill/flutter_quill.dart' as quill;

import '../../models/note.dart';
import '../../services/note_editor_backend.dart';
import '../../widgets/note_editor_host.dart';
import 'note_document_view.dart';
import 'note_canvas_ops.dart';
import 'paper_stroke.dart';
import 'note_layout.dart';
import 'note_paper.dart';
import 'note_print.dart';

class NoteProof {
  const NoteProof(this.layout, this.png, [this.ink]);
  final MeasuredInk? ink;
  final Map<String, Object?> layout;
  final Uint8List? png;
}

Note draftNote(Map request) {
  final laid = layoutNote(request);
  return Note(
    type: 'text',
    title: request['title'] as String? ?? '',
    contentDelta: jsonEncode(laid.ops),
    paperJson: laid.paper.encode(),
    createdAt: '',
    updatedAt: '',
  );
}

/// Render the regular read-only editor with the active theme, fonts, width and
/// accessibility scale. A translated, non-interactive overlay paints its OWN
/// boundary. No capture of the window, keyboard, chat or selection controls.
Future<NoteProof> measureNote(
  BuildContext context,
  Note note, {
  String? phrase,
  bool image = false,
  NoteEditorSession? session,
  int? mediaIndex,
  bool Function()? current,
  Future<void> Function()? frame,
}) async {
  final overlay = Overlay.of(context, rootOverlay: true);
  final media = MediaQuery.of(context);
  final keys = NoteCaptureKeys();
  if (image && note.id != null) throw const FormatException('只复查本次新稿，已有笔记请先指定图片');
  final ops = noteOperations(note.contentDelta, note.content);
  final cached = <String, File>{};
  String? mediaKey;
  if (mediaIndex != null) {
    final target = describeNoteElements(
      ops,
    ).where((e) => e['media_index'] == mediaIndex).firstOrNull;
    if (target == null ||
        target['kind'] != 'image' ||
        target['type'] != 'note_attachment' ||
        session == null ||
        note.id == null ||
        session.note.id != note.id ||
        session.baseRevision != note.updatedAt) {
      throw const FormatException('请先在笔记中选择一张本地图片');
    }
    final offset = target['offset'];
    int cursor = 0;
    for (final op in ops) {
      final insert = op['insert'];
      if (cursor == offset && insert is Map) {
        final path = noteEmbed(insert).value['relativePath'] as String;
        final file = await session.readAttachment(path);
        if (file == null || !context.mounted || current?.call() == false) {
          throw StateError('图片不可用');
        }
        var failed = false;
        await precacheImage(FileImage(file), context, onError: (_, _) => failed = true);
        if (failed) throw const FormatException('图片无法解码');
        cached[path] = file;
        mediaKey = 'media/$offset';
        break;
      }
      cursor += insert is String ? insert.length : 1;
    }
    if (mediaKey == null) throw const FormatException('找不到所选图片');
  }
  final views = ValueNotifier<Map<String, NoteGenerationView>>({});
  final host = NoteEditorBlockHost(
    readOnly: true,
    commits: NoteEditorCommitRegistry(),
    generations: views,
    measure: keys.tag,
    onGenerate: (_, _, _) async {},
    onCancelGeneration: (_) async {},
    onOpenAttachment: (_) async {},
    onRemoveBlock: (_) async {},
    onSubmitLink: (_, _, _) async {},
    onPickAttachment: (_, _, {required fromMaterial}) async {},
    resolveAttachment: (path) async => cached[path] ?? await session?.readAttachment(path),
    readVisualization: (_) async => null,
  );
  void check() {
    if (!context.mounted ||
        current?.call() == false ||
        MediaQuery.sizeOf(context) != media.size) {
      throw StateError('笔记页面或账号已变化，请重新读取');
    }
  }

  if (!context.mounted) throw StateError('已关闭笔记');
  if (note.contentDelta.contains('lily')) {
    await precacheImage(const AssetImage('assets/images/study_flower.webp'), context);
  }
  check();
  final entry = OverlayEntry(
    builder: (_) => Positioned.fill(
      child: IgnorePointer(
        child: ExcludeSemantics(
          child: ExcludeFocus(
            child: Transform.translate(
              offset: Offset(-media.size.width - 32, 0),
              child: MediaQuery(
                data: media.copyWith(viewInsets: EdgeInsets.zero),
                child: Material(
                  color: Colors.white,
                  child: NoteDocumentView(note: note, host: host, capture: keys),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  overlay.insert(entry);
  Future<void> next() async {
    if (frame != null) {
      await frame();
    } else {
      await WidgetsBinding.instance.endOfFrame.timeout(const Duration(seconds: 3));
    }
    check();
  }

  try {
    await next();
    await next();
    await next();
    final surface = keys.paper.currentContext?.findRenderObject();
    final editor = keys.editor.currentState?.editableTextKey.currentState?.renderEditor;
    if (surface is! NotePrintSurface ||
        editor == null ||
        !editor.attached ||
        !editor.hasSize ||
        !surface.attached ||
        !surface.hasSize ||
        surface.size.width <= 0) {
      throw StateError('未取得笔记排版');
    }
    final paper = NotePaper.decode(note.paperJson);
    final scale = paper.width / surface.size.width;
    final coordinates = <String, Rect>{...?keys.anchors?.regions(surface)};
    for (final item in keys.blocks.entries) {
      final box = item.value.currentContext?.findRenderObject();
      if (box is RenderBox && box.attached && box.hasSize) {
        coordinates[item.key] =
            surface.globalToLocal(box.localToGlobal(Offset.zero)) & box.size;
      }
    }
    final text = noteSelectionText(ops);
    final details = _measureLines(surface, editor, text, phrase, scale);
    final offsets = <int>[];
    var offset = 0;
    for (final op in ops) {
      if (op['insert'] is Map) offsets.add(offset);
      offset += op['insert'] is String ? (op['insert'] as String).length : 1;
    }
    final warnings = <String>[];
    for (final row in coordinates.entries) {
      final r = row.value;
      if (r.left < -1 ||
          r.right > surface.size.width + 1 ||
          r.top < -1 ||
          r.bottom > surface.size.height + 1) {
        warnings.add('${row.key} 越界');
      }
    }
    Uint8List? png;
    double bottom = surface.size.height;
    if (image || mediaKey != null) {
      // Keep the whole page at native logical resolution when possible.
      // This stays within the proof endpoint's 3000 px / 2.8 MP ceiling.
      const proofHeight = 2920.0;
      final ratio = math.min(
        math.min(2.0, 900 / surface.size.width),
        math.max(1.0, proofHeight / surface.size.height),
      );
      bottom = math.min(surface.size.height, proofHeight / ratio);
      if (surface.size.height - bottom < 0.01) bottom = surface.size.height;
      ui.Image raster;
      if (mediaKey != null) {
        final target = keys.blocks[mediaKey]?.currentContext?.findRenderObject();
        if (target is! RenderRepaintBoundary ||
            !target.attached ||
            !target.hasSize ||
            target.size.shortestSide < 24) {
          throw const FormatException('图片尚未显示');
        }
        raster = await target.toImage(
          pixelRatio: math.min(2.5, 1280 / target.size.longestSide),
        );
        bottom = surface.size.height;
      } else {
        raster = await surface.renderStrip(
          Rect.fromLTWH(0, 0, surface.size.width, bottom),
          ratio,
        );
      }
      try {
        final data = await raster.toByteData(format: ui.ImageByteFormat.png);
        if (data != null && data.lengthInBytes <= 2400000) {
          png = data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
        }
      } finally {
        raster.dispose();
      }
    }
    check();
    final resolved = List<PaperStroke>.of(keys.ink?.resolvedMarks ?? const []);
    final strokes = await describePageInk(paper, resolved);
    check();
    return NoteProof(
      {
        'revision': note.updatedAt,
        'paper_width': paper.width,
        'paper_height': (surface.size.height * scale).round(),
        'viewport_width': surface.size.width.round(),
        'units': '纸面左上角为原点，矩形按左、上、右、下。序号从 0 开始。',
        'block_offsets': offsets.take(160).toList(),
        'end_offset': text.length,
        if (mediaKey != null) 'media_region': _rect(coordinates[mediaKey]!, scale),
        ...strokes,
        'regions': {
          for (final e in coordinates.entries.take(240)) e.key: _rect(e.value, scale),
        },
        if (coordinates.length > 240) 'regions_truncated': true,
        ...details,
        'warnings': warnings.take(10).toList(),
        if (bottom < surface.size.height) 'preview_bottom': (bottom * scale).round(),
      },
      png,
      note.id == null
          ? null
          : (
              id: note.id!,
              revision: note.updatedAt,
              height: surface.size.height * scale,
              resolved: resolved,
            ),
    );
  } finally {
    entry.remove();
    entry.dispose();
    views.dispose();
  }
}

List<int> _rect(Rect r, double scale) => [
  for (final n in [r.left, r.top, r.right, r.bottom]) (n * scale).round(),
];

Map<String, Object?> _measureLines(
  NotePrintSurface paper,
  quill.RenderEditor editor,
  String text,
  String? phrase,
  double scale,
) {
  final origin = paper.globalToLocal(editor.localToGlobal(Offset.zero));
  Rect caret(int at, {bool end = false}) => editor
      .getLocalRectForCaret(
        TextPosition(
          offset: at,
          affinity: end ? TextAffinity.upstream : TextAffinity.downstream,
        ),
      )
      .shift(origin);
  final paragraphs = <Map<String, Object?>>[];
  int offset = 0;
  for (final segment in text.split('\n')) {
    if (paragraphs.length >= 100 || offset >= text.length) break;
    if (segment.isNotEmpty && segment != '\uFFFC') {
      final first = caret(offset), last = caret(offset + segment.length, end: true);
      paragraphs.add({
        'offset': offset,
        'length': segment.length,
        'top': (first.top * scale).round(),
        'bottom': (last.bottom * scale).round(),
      });
    }
    offset += segment.length + 1;
  }
  final hits = <Map<String, Object?>>[];
  if (phrase != null && phrase.isNotEmpty) {
    if (phrase.length > 240 || phrase.contains('\uFFFC')) {
      throw const FormatException('定位请使用不跨图片的短语');
    }
    var at = 0;
    while (hits.length < 32) {
      at = text.indexOf(phrase, at);
      if (at < 0) break;
      final lines = <Rect>[];
      for (int i = at; i < at + phrase.length; i++) {
        if (text[i] == '\n') continue;
        final first = caret(i), last = caret(i + 1, end: true);
        final box = _sameLine(first, last) ? first.expandToInclude(last) : first;
        if (lines.isEmpty || !_sameLine(lines.last, box)) {
          lines.add(box);
        } else {
          lines.last = lines.last.expandToInclude(box);
        }
      }
      hits.add({
        'occurrence': hits.length + 1,
        'offset': at,
        'boxes': [for (final line in lines) _rect(line, scale)],
      });
      at += phrase.length;
    }
  }
  return {'paragraphs': paragraphs, if (phrase != null) 'matches': hits};
}

bool _sameLine(Rect a, Rect b) =>
    (a.center.dy - b.center.dy).abs() < math.max(a.height, b.height) * .55;
