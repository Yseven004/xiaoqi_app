import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_painter/flutter_painter.dart';
import 'package:pi_resources/note_templates.dart';

import '../../pages/drawing_board_page.dart';
import 'note_figure.dart';
import 'note_paper.dart';
import 'paper_stroke.dart';
import 'paper_shapes.dart';

/// A paper uses a fixed logical width. The board's physical height follows the
/// document, but strokes never use a fraction of the changing document height.
class NoteInkController {
  NoteInkController(this.onChanged);
  final VoidCallback onChanged;
  final anchors = NoteFigureAnchors();
  final tools = DrawingAnnotationTools();
  final _key = GlobalKey();
  var paper = const NotePaper();
  DrawingAnnotationLayer? _layer;
  var _dirtyMarks = false;
  bool _disposed = false;
  var _unresolved = <Map>[];
  final resolvedMarks = <PaperStroke>[];

  void reset(NotePaper next) {
    resolvedMarks.clear();
    _layer?.dispose();
    _layer = null;
    paper = next;
    _unresolved = List.of(next.marks);
    _dirtyMarks = false;
    if (next.ink != null || next.marks.isEmpty) _makeLayer();
  }

  void _makeLayer([List<Drawable> initial = const []]) {
    _layer = DrawingAnnotationLayer(
      size: Size(paper.width, math.max(1, paper.height)),
      document: paper.ink,
      initial: initial,
      onChanged: onChanged,
    );
  }

  void begin() {
    resolve();
    if (_layer == null) _makeLayer();
    tools.begin(color: const Color(0xff252525));
  }

  // Resolve generated marks against the *actual* first layout on this
  // device. Subsequent edits, line wraps and scrolling cannot move the mark.
  bool resolve() {
    if (_disposed || _unresolved.isEmpty) return false;
    final box = _key.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize || box.size.width <= 0) {
      return false;
    }
    final scale = paper.width / box.size.width;
    final additions = <Drawable>[];
    final pending = <Map>[];
    for (final m in _unresolved) {
      final points = m['points'];
      if (points is List) {
        additions.add(
          PaperStroke(
            id: m['id'] as String?,
            path: [
              for (final pair in points)
                Offset((pair[0] as num).toDouble(), (pair[1] as num).toDouble()),
            ],
            strokeWidth: 4,
            color: Color(m['color'] as int),
          ),
        );
        continue;
      }
      final rect = anchors.locate(m, box);
      if (rect == null) {
        pending.add(m);
        continue;
      }
      final path = <Offset>[];
      for (int k = 0; k <= 72; k++) {
        final a = math.pi * 2 * k / 72;
        path.add(
          (rect.center + Offset(math.cos(a) * rect.width / 2, math.sin(a) * rect.height / 2)) *
              scale,
        );
      }
      additions.add(
        PaperStroke(
          id: m['id'] as String?,
          shape: PaperShape.ellipse,
          path: path,
          color: Color(m['color'] as int),
          strokeWidth: 4.2,
        ),
      );
    }
    if (additions.isEmpty) return false;
    _unresolved = pending;
    resolvedMarks.addAll(additions.whereType<PaperStroke>());
    _dirtyMarks = true;
    final old = _layer;
    _makeLayer([...?old?.initial, ...additions]);
    old?.dispose();
    return true;
  }

  Future<String> save() async {
    final layer = _layer;
    if (layer == null || !layer.changed && !_dirtyMarks) return paper.encode();
    final box = _key.currentContext?.findRenderObject();
    final revision = layer.revision;
    final height = box is RenderBox && box.hasSize && box.size.width > 0
        ? box.size.height * paper.width / box.size.width
        : paper.height;
    final encoded = await layer.encode();
    if (identical(_layer, layer) && layer.revision == revision && !_disposed) {
      paper = paper.saveInk(
        document: layer.empty ? null : encoded,
        height: height,
        unresolved: _unresolved,
      );
      layer.saved(encoded);
      _dirtyMarks = false;
    }
    return paper.encode();
  }

  NotePaper get displayPaper => _dirtyMarks
      ? paper.saveInk(document: paper.ink, height: paper.height, unresolved: _unresolved)
      : paper;
  double minHeight(double width) => paper.height * width / paper.width;

  Widget overlay({required bool drawing, required VoidCallback onResolved}) {
    if (_unresolved.isNotEmpty && !_dirtyMarks) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (resolve()) onResolved();
      });
    }
    return IgnorePointer(
      ignoring: !drawing,
      child: SizedBox.expand(
        key: _key,
        child:
            _layer != null && (drawing || paper.ink != null || _dirtyMarks || _layer!.changed)
            ? DrawingBoardPage.annotation(
                key: ObjectKey(_layer),
                layer: _layer!,
                paperCoordinates: true,
                annotationTools: drawing ? tools : null,
              )
            : null,
      ),
    );
  }

  void dispose() {
    _disposed = true;
    tools.dispose();
    _layer?.dispose();
  }
}

/// Subtle guides stay on the page when the keyboard appears.
class StudyPaperLines extends CustomPainter {
  const StudyPaperLines(this.template);
  final NoteTemplate? template;
  @override
  bool shouldRepaint(StudyPaperLines old) => old.template != template;
  @override
  void paint(Canvas canvas, Size size) {
    if (template != NoteTemplate.review && template != NoteTemplate.cornell) return;
    final grid = template == NoteTemplate.review;
    final p = Paint()
      ..color = grid ? const Color(0x1975a3dc) : const Color(0x1f7da2c7)
      ..strokeWidth = .7;
    for (double y = 0; y < size.height; y += grid ? 18 : 32) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), p);
    }
    if (grid) {
      for (double x = 0; x < size.width; x += 18) {
        canvas.drawLine(Offset(x, 0), Offset(x, size.height), p);
      }
    }
  }
}
