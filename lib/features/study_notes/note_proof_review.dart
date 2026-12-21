import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:pi_resources/note_templates.dart';

import '../../models/note_editor_document.dart';
import 'note_proof.dart';

typedef NoteReviewer = Future<Map<String, dynamic>> Function(Uint8List image, bool partial);

// Coordinates come from a remote reviewer. Accept only complete, ordered
// rectangles in the protocol's 0–1000 coordinate system.
List<int>? _reviewBox(Object? value) {
  if (value is! List ||
      value.length != 4 ||
      value.any((v) => v is! int || v < 0 || v > 1000)) {
    return null;
  }
  final box = value.cast<int>();
  return box[0] < box[2] && box[1] < box[3] ? box : null;
}

/// Keep user text, pen marks and diagrams unchanged. A visual report can
/// identify a narrow *draft* column, never dictate a command to the editor.
Map<int, List<double>> repairStudyColumns(Map request, Map layout, Map report) {
  final fixes = <int, List<double>>{};
  if (report['status'] != 'needs_revision' || report['issues'] is! List) return fixes;
  final ops = noteOperations(draftNote(request).contentDelta, '');
  final tables = <int, NoteEditorTable>{};
  var offset = 0;
  for (final op in ops) {
    final insert = op['insert'];
    if (insert is Map) {
      final block = noteEmbed(insert);
      if (block.key == 'pi_note_table') tables[offset] = NoteEditorTable.decode(block.value);
    }
    offset += insert is String ? insert.length : 1;
  }
  if (tables.isEmpty) return fixes;
  final regions = layout['regions'] as Map;
  for (final issue in (report['issues'] as List).whereType<Map>()) {
    final box = _reviewBox(issue['box']);
    if (issue['kind'] != 'broken_column' || box == null) continue;
    final x = (box[0] + box[2]) * (layout['paper_width'] as num) / 2000;
    final y =
        (box[1] + box[3]) *
        ((layout['preview_bottom'] ?? layout['paper_height']) as num) /
        2000;
    for (final e in regions.entries) {
      final keys = (e.key as String).split('/');
      if (keys.length != 4 || keys.first != 'cell') continue;
      final rect = e.value;
      if (x < rect[0] || x > rect[2] || y < rect[1] || y > rect[3]) continue;
      final id = int.parse(keys[1]), col = int.parse(keys[3]);
      final table = tables[id];
      if (table == null || col >= table.columnWidths.length || fixes.containsKey(id)) continue;
      // A tall answer column with long sentences is normal. Allow a repair
      // only where the photographed cell really is narrow.
      final widths = [...table.columnWidths];
      if (widths[col] >= 1 || table.rows.every((row) => row[col].runes.length < 4)) continue;
      final donors = [
        for (int i = 0; i < widths.length; i++)
          if (i != col) i,
      ]..sort((a, b) => widths[b].compareTo(widths[a]));
      if (donors.isEmpty) continue;
      final delta = math.min(.24, math.min(1 - widths[col], widths[donors.first] - .90));
      if (delta < .05) continue;
      widths[col] += delta;
      widths[donors.first] -= delta;
      fixes[id] = widths;
    }
  }
  return fixes;
}

Future<Map<String, dynamic>> checkStudyLayout(
  BuildContext context,
  Map<String, dynamic> request,
  NoteReviewer review, {
  required bool Function() current,
  Future<void> Function()? frame,
}) async {
  final timer = Stopwatch()..start();
  final template = NoteTemplate.parse(request['note_template']);
  Map<String, dynamic> receipt(
    String status, {
    Map? result,
    NoteProof? proof,
    int attempts = 0,
  }) => {
    'status': status,
    'checks': attempts,
    'elapsed_ms': timer.elapsedMilliseconds,
    if (template != null) 'template_compared': result?['template_compared'] == true,
    if (request['_column_widths'] != null)
      'adjusted_tables': (request['_column_widths'] as Map).length,
    if (proof != null) ...{
      'width': proof.layout['viewport_width'],
      if (proof.layout['preview_bottom'] != null) 'partial': true,
      if ((proof.layout['warnings'] as List).isNotEmpty)
        'overflow': (proof.layout['warnings'] as List).length,
    },
    if (result?['issues'] is List)
      'issues': [
        for (final issue in (result!['issues'] as List).take(3).whereType<Map>())
          if (const [
            'broken_column',
            'overlap',
            'cutoff',
            'unreadable',
            'misplaced_circle',
            'missing_structure',
          ].contains(issue['kind']))
            issue['kind'],
      ],
  };
  int checks = 0;
  for (; checks < 2;) {
    if (!context.mounted || !current()) throw StateError('操作已取消');
    final proof = await measureNote(
      context,
      draftNote(request),
      image: true,
      current: current,
      frame: frame,
    );
    if (!current() || !context.mounted) throw StateError('操作已取消');
    final bytes = proof.png;
    if (bytes == null) return receipt('unverified', proof: proof, attempts: checks);
    final result = await review(bytes, proof.layout['preview_bottom'] != null);
    checks++;
    if (!current() || !context.mounted) throw StateError('操作已取消');
    if (result['status'] == 'cancelled') return receipt('cancelled', attempts: checks);
    if (result['status'] == 'needs_revision' && checks == 1) {
      final changes = repairStudyColumns(request, proof.layout, result);
      if (changes.isNotEmpty) {
        request['_column_widths'] = changes;
        continue;
      }
    }
    final status = switch (result['status']) {
      'needs_revision'
          when proof.layout['preview_bottom'] != null &&
              result['issues'] is List &&
              (result['issues'] as List).every(
                (issue) => issue is Map && issue['kind'] == 'missing_structure',
              ) =>
        'partial',
      'needs_revision' => 'needs_revision',
      'checked' when (proof.layout['warnings'] as List).isNotEmpty => 'needs_revision',
      'checked'
          when proof.layout['preview_bottom'] != null ||
              template != null && result['template_compared'] != true =>
        'partial',
      'checked' => 'checked',
      _ => 'unverified',
    };
    return receipt(status, result: result, proof: proof, attempts: checks);
  }
  return receipt('unverified', attempts: checks);
}

Map<String, dynamic> locateNotePart(Map geometry, Map response) {
  final media = geometry['media_region'];
  final box = _reviewBox(response['box']);
  if (response['status'] != 'located' ||
      box == null ||
      media is! List ||
      media.length != 4 ||
      media.any((v) => v is! num || !v.isFinite || v < 0) ||
      media[0] >= media[2] ||
      media[1] >= media[3]) {
    return {'status': 'uncertain', 'message': '无法确定部位，请用户指出位置，不要猜测。'};
  }
  final rect = [
    for (int i = 0; i < 4; i++)
      (media[i % 2] + (media[i % 2 + 2] - media[i % 2]) * box[i] / 1000).round(),
  ];
  if (rect[2] - rect[0] < 4 || rect[3] - rect[1] < 4) return {'status': 'uncertain'};
  return {'status': 'located', 'box': rect, 'source': '图像估计'};
}
