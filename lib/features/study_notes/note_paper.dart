import 'dart:convert';

import 'package:pi_resources/note_templates.dart';

/// Presentation belongs to a normal note and its versions. Never interpreted
/// as a second document, and unrelated to the annotated scan/photo payload.
class NotePaper {
  const NotePaper([this._data = const {}]);
  final Map<String, dynamic> _data;
  factory NotePaper.decode(String raw) {
    if (raw.isEmpty) return const NotePaper();
    final value = jsonDecode(raw);
    if (value is! Map<String, dynamic> || value['v'] != 1) {
      throw const FormatException('请使用支持此笔记格式的版本');
    }
    return NotePaper(value);
  }

  factory NotePaper.study({NoteTemplate? template, String? accent}) => NotePaper({
    'v': 1,
    if (template != null) ...{
      'template': template.name,
      'templateVersion': NoteTemplate.version,
    },
    'handwriting': true,
    'accent': accent ?? template?.accent ?? 'ink',
  });

  NoteTemplate? get template => NoteTemplate.parse(_data['template']);
  bool get handwriting => _data['handwriting'] == true;
  String get accent => _data['accent'] as String? ?? 'ink';
  int get titleColor =>
      _data['titleColor'] as int? ?? notePalette[accent] ?? notePalette['ink']!;
  double get width => (_data['width'] as num?)?.toDouble() ?? 720;
  double get height => (_data['height'] as num?)?.toDouble() ?? 0;
  Map<String, Object?>? get ink => _data['ink'] as Map<String, Object?>?;
  List<Map> get marks => (_data['marks'] as List? ?? const []).whereType<Map>().toList();
  bool get hasInk => ink != null || marks.isNotEmpty;
  NotePaper _with(Map<String, dynamic> fields) {
    final data = <String, dynamic>{..._data, 'v': 1, ...fields}
      ..removeWhere((k, v) => v == null);
    return data.length == 1 ? const NotePaper() : NotePaper(data);
  }

  NotePaper titleInk(int color) => _with({'titleColor': color});
  NotePaper mark(Map<String, Object?> stroke) => _with({
    'marks': [...marks, stroke],
  });
  NotePaper saveInk({
    required Map<String, Object?>? document,
    required double height,
    List<Map> unresolved = const [],
  }) => _with({
    'ink': document,
    'marks': unresolved.isEmpty ? null : unresolved,
    'width': document == null ? null : width,
    'height': document == null ? null : height,
  });
  String encode() => _data.isEmpty ? '' : jsonEncode(_data);
}
