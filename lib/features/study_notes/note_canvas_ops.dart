import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter_painter/flutter_painter.dart';
import 'package:pi_resources/note_canvas.dart';

import '../capabilities/data/capability_cloud_sync.dart';
import 'note_layout.dart';
import 'note_paper.dart';
import 'paper_shapes.dart';
import 'paper_stroke.dart';

/// This data never comes from the model. Only coordinates from a projection of
/// the same note and revision may materialize previously unpainted marks.
typedef MeasuredInk = ({int id, String revision, double height, List<PaperStroke> resolved});

Future<List<PaperStroke>> _existing(NotePaper paper) async {
  if (paper.ink == null) return [];
  final decoded = await decodePaperInk(paper.ink!);
  final strokes = <PaperStroke>[];
  for (final (index, item) in decoded.indexed) {
    if (item is PaperStroke) {
      strokes.add(item);
    } else if (item is FreeStyleDrawable) {
      strokes.add(PaperStroke.from(item, {'id': 'ink-$index'}));
    } else {
      throw const FormatException('此页包含当前画板无法调整的对象，请在编辑器中查看');
    }
  }
  return strokes;
}

Future<Map<String, Object?>> describePageInk(
  NotePaper paper,
  List<PaperStroke> resolved,
) async {
  final visible = [
    ...await _existing(paper),
    ...resolved,
  ].where((stroke) => !stroke.hidden).toList();
  return {
    'strokes': [
      for (final (i, stroke) in visible.take(160).indexed)
        {
          'layer': i,
          'id': stroke.id,
          if (stroke.group != null) 'group': stroke.group,
          'bounds': [
            stroke.bounds.left.round(),
            stroke.bounds.top.round(),
            stroke.bounds.right.round(),
            stroke.bounds.bottom.round(),
          ],
          'nib': stroke.nib.name,
          'shape': stroke.shape?.name ?? 'freehand',
          'pattern': stroke.line.name,
          'color': inkHex(stroke.color.toARGB32()),
          'weight': stroke.strokeWidth,
          if (stroke.head != PaperEnd.none) 'head': stroke.head.name,
          if (stroke.tail != PaperEnd.none) 'tail': stroke.tail.name,
          if (stroke.filled) 'filled': true,
        },
    ],
    if (visible.length > 160) 'stroke_count': visible.length,
  };
}

PaperStroke _makeStroke(Map item) {
  final path = [
    for (final point in item['points'] as List)
      Offset((point[0] as num).toDouble(), (point[1] as num).toDouble()),
  ];
  final shape = PaperShape.values.where((s) => s.name == item['shape']).firstOrNull;
  final fit = shape == null ? null : fitPaperShape(path, shape);
  if (shape != null && fit == null) throw const FormatException('图形太小，请重新确认范围');
  final nib = PaperNib.values.byName(
    item['nib'] as String? ?? (shape == null ? 'ball' : 'shape'),
  );
  final marker = nib == PaperNib.marker;
  return PaperStroke(
    path: fit?.points ?? path,
    nib: nib,
    shape: shape,
    color: Color(
      noteColor(item['color'] ?? (marker ? 'yellow' : 'red')),
    ).withValues(alpha: marker ? 0.38 : 1),
    strokeWidth: (item['weight'] as num?)?.toDouble() ?? (marker ? 21 : 3.5),
    line: PaperLine.values.byName(item['pattern'] as String? ?? 'solid'),
    head: PaperEnd.values.byName(item['head'] as String? ?? 'none'),
    tail: PaperEnd.values.byName(
      item['tail'] as String? ?? (shape == PaperShape.arrow ? 'arrow' : 'none'),
    ),
    filled: item['filled'] == true,
  );
}

Future<NotePaper> editPageInk(NotePaper paper, Map input, {MeasuredInk? measured}) async {
  checkNoteCanvas(input);
  if (measured != null &&
      (measured.id != input['note_id'] || measured.revision != input['revision'])) {
    throw const FormatException('版面有更新，请重新定位');
  }
  final strokes = await _existing(paper);
  final pending = paper.marks.toList();
  final height = measured?.height ?? paper.height;
  if (measured != null) {
    for (final item in measured.resolved) {
      final index = pending.indexWhere((m) => m['id'] == item.id);
      if (index < 0) continue;
      strokes.add(item);
      pending.removeAt(index);
    }
  }
  void check(PaperStroke s) {
    if (s.path.any(
      (p) =>
          !p.dx.isFinite ||
          !p.dy.isFinite ||
          p.dx < 0 ||
          p.dy < 0 ||
          p.dx > paper.width ||
          p.dy > 32000 ||
          height > 0 && p.dy > height + 1,
    )) {
      throw const FormatException('笔迹超出纸面，请按最新布局调整坐标');
    }
  }

  if (input['action'] == 'draw') {
    final additions = [for (final item in input['strokes'] as List) _makeStroke(item as Map)];
    for (final item in additions) {
      check(item);
    }
    strokes.addAll(additions);
  } else if (input['action'] == 'edit_stroke') {
    final ids = (input['stroke_ids'] as List).toSet();
    final chosen = strokes.where((s) => !s.hidden && ids.contains(s.id)).toList();
    if (chosen.length != ids.length) throw const FormatException('笔迹已变化，请用最新布局重新选择');
    if (input['remove'] == true) {
      strokes.removeWhere((s) => ids.contains(s.id));
    } else {
      final change = input['stroke_change'] as Map;
      final bounds = chosen.map((s) => s.bounds).reduce((a, b) => a.expandToInclude(b));
      final center = bounds.center;
      final move = Offset(
        (change['dx'] as num?)?.toDouble() ?? 0,
        (change['dy'] as num?)?.toDouble() ?? 0,
      );
      final scale = (change['scale'] as num?)?.toDouble() ?? 1;
      final group = change['group'] == 'join' ? CapabilityCloudSync.newTaskId() : null;
      final edited = <PaperStroke>[];
      for (final s in chosen) {
        if (change['filled'] == true &&
            !const {
              PaperShape.ellipse,
              PaperShape.rectangle,
              PaperShape.triangle,
            }.contains(s.shape)) {
          throw const FormatException('只能填充封闭图形');
        }
        final next = s.copyWith(
          path: [for (final p in s.path) center + (p - center) * scale + move],
          group: group,
          ungroup: change['group'] == 'split',
          strokeWidth: (change['weight'] as num?)?.toDouble(),
          color: change['color'] == null
              ? null
              : Color(noteColor(change['color'])).withValues(alpha: s.color.a),
          line: change['pattern'] == null
              ? null
              : PaperLine.values.byName(change['pattern'] as String),
          head: change['head'] == null
              ? null
              : PaperEnd.values.byName(change['head'] as String),
          tail: change['tail'] == null
              ? null
              : PaperEnd.values.byName(change['tail'] as String),
          filled: change['filled'] as bool?,
        );
        check(next);
        edited.add(next);
      }
      if (change['layer'] == null) {
        for (final (i, s) in chosen.indexed) {
          strokes[strokes.indexWhere((v) => v.id == s.id)] = edited[i];
        }
      } else {
        strokes.removeWhere((s) => ids.contains(s.id));
        strokes.insertAll(change['layer'] == 'back' ? 0 : strokes.length, edited);
      }
    }
  } else {
    throw const FormatException('不是绘图操作');
  }
  final bottom = strokes.fold<double>(0, (n, s) => math.max(n, s.bounds.bottom));
  return paper.saveInk(
    document: strokes.isEmpty ? null : await encodePaperInk(strokes),
    height: math.max(paper.height, bottom),
    unresolved: pending,
  );
}
