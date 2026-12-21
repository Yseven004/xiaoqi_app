import 'dart:convert';
import 'package:flutter_quill/quill_delta.dart';
import 'package:pi_resources/note_commands.dart';
import 'package:pi_resources/note_canvas.dart';
import 'package:pi_resources/note_templates.dart';
import 'dart:math' as math;
import '../capabilities/data/capability_cloud_sync.dart';

import '../../models/note_editor_document.dart';
import 'note_paper.dart';

const noteFigureKey = 'pi_note_figure';
typedef LaidOutNote = ({List<NoteOp> ops, NotePaper paper});

String inkHex(int rgb) => '#${(rgb & 0xffffff).toRadixString(16).padLeft(6, '0')}';

int noteColor(Object? value, {bool background = false}) {
  if (background && noteHighlights.containsKey(value)) return noteHighlights[value]!;
  if (notePalette[value] case final color?) return color;
  if (value is String && RegExp(r'^#[0-9a-fA-F]{6}$').hasMatch(value)) {
    return 0xff000000 | int.parse(value.substring(1), radix: 16);
  }
  throw const FormatException('请选择调色板颜色或六位色值');
}

NoteOp noteFigureOp(Map data) => {
  'insert': {noteFigureKey: jsonEncode(data)},
};

// Weight each column by its typical line length, tempered to keep space for
// short labels. Store the ratios in the editable table just once. User
// resizing and later text edits therefore cannot undo each other.
List<double> _studyWidths(List<List<String>> rows, bool cues) {
  final count = rows.first.length;
  double length(String text) => text.runes.fold<double>(0, (v, c) => v + (c < 128 ? 0.55 : 1));
  final lengths = List.generate(count, (i) {
    final lines = rows.map((r) => length(r[i])).toList()..sort();
    return lines[(lines.length * .75).floor()];
  });
  if (cues) {
    final fraction = lengths.first > lengths.last
        ? 0.48
        : lengths.first > 18
        ? 0.40
        : .31;
    return [2 * fraction, 2 * (1 - fraction)];
  }
  final weights = lengths.map((n) => math.sqrt(math.max(n, 1))).toList();
  final sum = weights.reduce((a, b) => a + b);
  final base = [for (final w in weights) .30 + .70 * count * w / sum];
  // A short column often contains the word being studied. Reserve room
  // for whole Latin words on a narrow page before sharing the rest. This
  // applies to the initial widths only, never to a student's manual resize.
  final word = RegExp(r"[a-zA-Z]+(?:['’][a-zA-Z]+)*[.,?!;:]?");
  final unit = 300 / count;
  final preferred = List.generate(count, (i) {
    double width = 60;
    for (final row in rows) {
      for (final match in word.allMatches(row[i])) {
        final em = match[0]!.runes.fold<double>(0, (n, rune) {
          final c = String.fromCharCode(rune);
          return n +
              ('ilIjt.,;:'.contains(c)
                  ? 0.31
                  : 'WMwm'.contains(c)
                  ? 0.86
                  : 0.59);
        });
        width = math.max(width, em * (count > 2 ? 14.5 : 16) + 16);
      }
    }
    return width / unit;
  });
  double lack = 0, spare = 0;
  for (final (i, w) in base.indexed) {
    final diff = preferred[i] - w;
    if (diff > 0) {
      lack += diff;
    } else {
      spare -= diff;
    }
  }
  if (lack == 0 || lack > spare) return base;
  return [
    for (final (i, w) in base.indexed)
      w < preferred[i] ? preferred[i] : w - (w - preferred[i]) * lack / spare,
  ];
}

/// Build the very same Delta read by the normal editor. All content is
/// supplied by the caller; this routine never looks up an example by topic.
LaidOutNote layoutNote(Map request, {NotePaper? existing, String? figureId}) {
  final template = existing?.template ?? NoteTemplate.parse(request['note_template']);
  final sections = checkedSections(
    request['blocks'],
    template: existing == null ? template : null,
  );
  // Only the generator's page title is redundant. Never deduplicate body
  // text, excerpts, or a subsequent append that intentionally repeats it.
  if (request['title'] case final String title when existing == null) {
    sections.removeWhere(
      (b) => b['kind'] == 'heading' && (b['text'] as String).trim() == title.trim(),
    );
    if (sections.isEmpty) throw const FormatException('标题之外还需要正文');
  }
  final accent = request['title_color'];
  if (accent != null && !notePalette.containsKey(accent)) throw const FormatException('标题色无效');
  var paper = existing ?? NotePaper.study(template: template, accent: accent as String?);
  final ops = <NoteOp>[];
  final theme = template?.accent ?? paper.accent;
  int color(String name) => noteColor(name);
  final soft = switch (theme) {
    'green' => 0xffdcf2c7,
    'violet' => 0xffefe1fc,
    'blue' => 0xffdfeefa,
    'ochre' => 0xffffefad,
    _ => 0xffe3efed,
  };
  for (final (index, b) in sections.indexed) {
    final kind = b['kind'];
    final adjacentStep =
        (index > 0 && sections[index - 1]['kind'] == 'step') ||
        (index + 1 < sections.length && sections[index + 1]['kind'] == 'step');
    if (noteElementKinds.contains(kind)) {
      ops.add(noteElementOp(_elementData(b)));
      ops.add({'insert': '\n'});
      continue;
    }
    if (kind == 'table' || kind == 'cues') {
      final rows = [for (final row in b['rows'] as List) List<String>.from(row as List)];
      final cues = kind == 'cues';
      final fixes = request['_column_widths'];
      final position = fixes == null ? null : noteSelectionText(ops).length;
      final widths = fixes is Map<int, List<double>> && existing == null
          ? fixes[position] ?? _studyWidths(rows, cues)
          : _studyWidths(rows, cues);
      ops.add(
        NoteEditorTable(
          rows,
          widths,
          style: cues ? 'cues' : 'study',
          accent: theme,
        ).toInsert(),
      );
      ops.add({'insert': '\n'});
      continue;
    }
    if (kind == 'figure') {
      final id = figureId ?? CapabilityCloudSync.newTaskId();
      final figure = <String, dynamic>{
        'blockId': id,
        'accent': theme,
        for (final key in ['figure', 'labels', 'routes', 'coefficients', 'text'])
          if (b[key] != null) key: b[key],
      };
      ops.add(noteFigureOp(figure));
      ops.add({'insert': '\n'});
      if (b['circle'] != null) {
        paper = paper.mark({
          'id': CapabilityCloudSync.newTaskId(),
          'blockId': id,
          'circle': b['circle'],
          'color': color('red'),
        });
      }
      continue;
    }
    final text = b['text'] as String;
    final mark = b['mark'] as String?;
    final heading = kind == 'heading';
    final emphasis = kind == 'summary' || kind == 'correct';
    final textColor =
        b['color'] as String? ??
        switch (kind) {
          'wrong' => 'red',
          'correct' => 'green',
          'heading' || 'summary' => theme,
          'step' when template == NoteTemplate.review => 'blue',
          _ => 'ink',
        };
    final attributes = <String, dynamic>{
      if (heading || emphasis) 'bold': true,
      if (textColor != 'ink') 'color': inkHex(color(textColor)),
      if (heading) 'background': inkHex(soft),
    };
    final style = <String, dynamic>{
      if (heading) 'header': 3,
      if (kind == 'step' && adjacentStep) 'list': 'ordered',
      if (kind == 'bullet') 'list': 'bullet',
      if (kind == 'check') 'list': 'unchecked',
    };
    // A short written cue keeps the distinction when colours cannot be seen.
    // This applies only to newly authored wrong/correct blocks. Chat excerpts
    // have a separate, lossless layout path.
    final prefix = switch (kind) {
      'wrong'
          when !RegExp(
            r'^(?:错|误|原误|原错|原答|原解|我的答案|×|✗|❌|[Ww]rong)',
          ).hasMatch(text.trimLeft()) =>
        '误　',
      'correct'
          when !RegExp(r'^(?:对|正|订正|改正|改为|纠正|✓|✔|[Cc]orrect)').hasMatch(text.trimLeft()) =>
        '正　',
      _ => '',
    };
    if (prefix.isNotEmpty) {
      ops.add({
        'insert': prefix,
        'attributes': {...attributes, 'bold': true},
      });
    }
    final start = mark == null ? -1 : text.indexOf(mark);
    int offset = 0;
    for (final line in text.split('\n')) {
      void add(int a, int b, {bool highlight = false}) {
        if (a >= b) return;
        ops.add({
          'insert': line.substring(a, b),
          if (attributes.isNotEmpty || highlight)
            'attributes': {
              ...attributes,
              if (highlight) 'background': inkHex(color('yellow')),
            },
        });
      }

      if (start < 0) {
        add(0, line.length);
      } else {
        final a = (start - offset).clamp(0, line.length);
        final b = (start + mark!.length - offset).clamp(0, line.length);
        add(0, a);
        add(a, b, highlight: true);
        add(b, line.length);
      }
      ops.add({'insert': '\n', if (style.isNotEmpty) 'attributes': style});
      offset += line.length + 1;
    }
  }
  return (ops: ops, paper: paper);
}

/// Both entry points update one cell in the same table operation. A cell is
/// plain text with one local style. Do not misrepresent partial runs as rich
/// text and do not write to the body selection underneath the table.
NoteCellFormats formatNoteCell(NoteCellFormats current, NoteCellKey cell, Map patch) {
  if (patch.isEmpty) throw const FormatException('请选择单元格格式');
  final next = {...?current[cell]};
  for (final e in patch.entries) {
    final v = e.value;
    switch (e.key) {
      case 'color' || 'background':
        if (v == 'none') {
          next.remove(e.key);
        } else {
          next[e.key] = inkHex(noteColor(v, background: e.key == 'background'));
        }
      case 'bold' || 'italic' || 'underline' || 'strike' when v is bool:
        next[e.key] = v;
      case 'align' when const {'left', 'center', 'right'}.contains(v):
        next[e.key] = v;
      default:
        throw const FormatException('单元格支持整格文字样式、字色、高亮和左中右对齐');
    }
  }
  final result = {...current};
  if (next.isEmpty) {
    result.remove(cell);
  } else {
    result[cell] = next;
  }
  return result;
}

void _applyCellFormat(List<NoteOp> ops, Map range) {
  final tableIndex = range['table_index'],
      row = range['row_index'],
      column = range['column_index'];
  if (tableIndex is! int ||
      tableIndex < 0 ||
      row is! int ||
      row < 0 ||
      column is! int ||
      column < 0) {
    throw const FormatException('请先读取表格并指定表、行和列的序号，从零开始');
  }
  var count = 0;
  for (final (i, op) in ops.indexed) {
    if (op['insert'] is! Map) continue;
    final block = noteEmbed(op['insert'] as Map);
    if (block.key != 'pi_note_table' || count++ != tableIndex) continue;
    final table = NoteEditorTable.decode(block.value);
    if (row >= table.rows.length ||
        column >= table.columnWidths.length ||
        table.rows[row][column] != range['old_text']) {
      throw const FormatException('请核对行列与单元格的完整原文');
    }
    final formats = formatNoteCell(table.formats, (
      row: row,
      column: column,
    ), range['attributes'] as Map);
    ops[i] = inheritNoteMediaLayout(
      op,
      NoteEditorTable(
        table.rows,
        table.columnWidths,
        style: table.style,
        accent: table.accent,
        formats: formats,
      ).toInsert(),
    );
    return;
  }
  throw const FormatException('未找到该表格');
}

/// Only an exact range in this revision may be modified. Reject ambiguous
/// matches rather than coloring every occurrence of a phrase.
List<NoteOp> applyNoteFormat(
  List<NoteOp> ops,
  String needle,
  Map attrs, {
  Object? occurrence,
}) {
  final text = noteSelectionText(ops);
  if (occurrence != null && (occurrence is! int || occurrence < 1 || occurrence > 1000)) {
    throw const FormatException('重复短语用从 1 开始的 occurrence 指定');
  }
  var start = text.indexOf(needle);
  if (occurrence is int && needle.isNotEmpty) {
    for (int i = 1; i < occurrence && start >= 0; i++) {
      start = text.indexOf(needle, start + needle.length);
    }
  }
  if (start < 0 && needle.isNotEmpty) {
    var tableIndex = 0;
    for (final op in ops) {
      if (op['insert'] is! Map) continue;
      final embed = noteEmbed(op['insert'] as Map);
      if (embed.key != 'pi_note_table') continue;
      final table = NoteEditorTable.decode(embed.value);
      if (table.rows.any((row) => row.any((s) => s.contains(needle)))) {
        throw FormatException(
          '此短语在表格内。请先用 read 查看 table_index=$tableIndex，整格改格式需填该表号、从 0 起的 row_index 和 column_index，以及整格 old_text，不能只改格内一部分。此次修改均未写入。',
        );
      }
      tableIndex++;
    }
  }
  if (needle.isEmpty ||
      start < 0 ||
      occurrence == null && text.indexOf(needle, start + 1) >= 0 ||
      needle.contains('\uFFFC') ||
      attrs.isEmpty) {
    throw const FormatException('请读取最新内容，指定一处唯一的连续原文和所需格式');
  }
  final inline = <String, dynamic>{};
  final paragraph = <String, dynamic>{};
  for (final entry in attrs.entries) {
    final k = entry.key, v = entry.value;
    switch (k) {
      case 'bold' || 'italic' || 'underline' || 'strike' || 'code':
        if (v is! bool) throw const FormatException('开关需要布尔值');
        inline[k] = v ? true : null;
      case 'color' || 'background':
        inline[k] = v == 'none' ? null : inkHex(noteColor(v, background: k == 'background'));
      case 'link':
        final uri = Uri.tryParse(v.toString());
        if (uri == null ||
            !{'https', 'http'}.contains(uri.scheme) ||
            uri.host.isEmpty ||
            uri.userInfo.isNotEmpty) {
          throw const FormatException('链接必须是有效的网页地址');
        }
        inline[k] = v;
      case 'font'
          when const {'NotoSansCJKSC', 'LXGWWenKai', 'MaShanZheng', 'Tinos'}.contains(v):
        inline[k] = v;
      case 'size' when const {'small', 'large', 'huge'}.contains(v):
        inline[k] = v;
      case 'header' when v is int && v >= 0 && v <= 3:
        paragraph['list'] = null;
        paragraph[k] = v == 0 ? null : v;
      case 'align' when const {'left', 'right', 'center', 'justify'}.contains(v):
        paragraph[k] = v == 'left' ? null : v;
      case 'indent' when v is int && v >= 0 && v <= 8:
        paragraph[k] = v == 0 ? null : v;
      case 'list' when const {'checked', 'unchecked', 'ordered', 'bullet', 'none'}.contains(v):
        paragraph['header'] = null;
        paragraph[k] = v == 'none' ? null : v;
      default:
        throw const FormatException('不支持这一格式或数值');
    }
  }
  final change = Delta();
  int at = 0;
  for (var i = start; i < text.length; i++) {
    final newline = text[i] == '\n';
    final inside = i < start + needle.length;
    if (!inside && !newline) continue;
    final format = newline ? paragraph : inline;
    if (format.isNotEmpty) {
      change.retain(i - at);
      change.retain(1, format);
      at = i + 1;
    }
    if (newline && i >= start + needle.length - 1) break;
  }
  return Delta.fromJson(ops).compose(change).toJson();
}

// Only blocks rendered by NoteMediaLayout are addressable. Indexes are
// scoped to the revision returned by read, never paths or internal ids.
String? _mediaKind(String key, dynamic data) {
  final kind = data is Map ? data['kind'] : null;
  return switch (key) {
    'image' => 'image',
    'note_attachment' when kind == 'image' || kind == 'video' => kind as String,
    'pi_note_media_link' when kind == 'video' => 'video',
    'pi_note_visualization' => 'visualization',
    'pi_note_interactive' when data is Map && data['relativePath'] != null => 'visualization',
    _ => null,
  };
}

/// Bounded projection of editable elements. Preserve indexes even when an
/// exceptionally large table has to be represented by its dimensions.
List<Map<String, Object?>> describeNoteElements(List<NoteOp> ops) {
  final result = <Map<String, Object?>>[];
  var tables = 0, figures = 0, media = 0, elements = 0, remaining = 24000;
  int end = 0;
  for (final op in ops) {
    final offset = end;
    end += op['insert'] is String ? (op['insert'] as String).length : 1;
    if (op['insert'] is! Map) continue;
    final block = noteEmbed(op['insert'] as Map);
    final data = block.value;
    final kind = _mediaKind(block.key, data);
    final value = data is Map ? data : const {};
    final layout = value['layout'];
    final entry = <String, Object?>{'type': block.key, 'offset': offset};
    if (block.key == noteElementKey) {
      entry.addAll({
        'element_index': elements++,
        'kind': value['kind'],
        'color': value['tone'],
        'alignment': value['mediaAlignment'],
        for (final k in const ['text', 'pattern', 'width', 'gap'])
          if (value[k] != null) k: value[k],
        if (value['ink'] != null) 'handwriting': true,
      });
    } else if (kind != null) {
      entry.addAll({
        'media_index': media++,
        'kind': kind,
        'alignment': const ['right', 'center'].contains(value['mediaAlignment'])
            ? value['mediaAlignment']
            : 'left',
        if (layout is Map && layout['automaticSize'] != true && layout['width'] is num)
          'width': layout['width']
        else
          'automatic': true,
        for (final axis in ['Top', 'Bottom'])
          if (value['mediaCrop$axis'] is num)
            'crop_${axis.toLowerCase()}': value['mediaCrop$axis'],
      });
    } else if (block.key == 'pi_note_table' || block.key == noteFigureKey) {
      final table = block.key == 'pi_note_table';
      if (table) {
        entry['table_index'] = tables++;
      } else {
        entry['figure_index'] = figures++;
      }
      final projection = {
        if (table && data is List) 'rows': data,
        for (final key
            in (table
                ? const ['style', 'rows', 'cellFormats', 'columnWidths']
                : const [
                    'figure',
                    'text',
                    'labels',
                    'routes',
                    'coefficients',
                    'caption_position',
                    'caption_alignment',
                  ]))
          if (value[key] != null) key: value[key],
      };
      if (jsonEncode(projection).length > remaining - 120) {
        entry['truncated'] = true;
        if (projection['rows'] case final List rows) entry['row_count'] = rows.length;
      } else {
        entry['data'] = projection;
      }
    } else {
      continue;
    }
    remaining -= jsonEncode(entry).length;
    if (remaining < 0 || result.length >= 100) {
      result.add({'truncated': true});
      break;
    }
    result.add(entry);
  }
  return result;
}

void _layoutMedia(List<NoteOp> ops, Map input) {
  final n = checkNoteMediaEdit(input);
  var index = 0;
  for (final (i, op) in ops.indexed) {
    if (op['insert'] is! Map) continue;
    final block = noteEmbed(op['insert'] as Map);
    final kind = _mediaKind(block.key, block.value);
    if (kind == null || index++ != n) continue;
    final data = block.value;
    final layout = data is Map ? data['layout'] : null;
    if (kind == 'video' && (input['width'] != null || input['automatic'] != null)) {
      throw const FormatException('视频保留插入时的大小，可修改对齐方式');
    }
    ops[i] = withNoteMediaFields(op, {
      if (input['alignment'] != null) 'mediaAlignment': input['alignment'],
      if (input['width'] != null || input['automatic'] == true)
        'layout': {
          if (layout is Map) ...layout,
          'automaticSize': input['automatic'] == true,
          if (input['width'] != null) 'width': input['width'],
        },
      if (input['crop_top'] != null) 'mediaCropTop': input['crop_top'],
      if (input['crop_bottom'] != null) 'mediaCropBottom': input['crop_bottom'],
    });
    return;
  }
  throw const FormatException('该笔记中找不到这处媒体，请重新读取');
}

Map<String, dynamic> _elementData(Map b, {Map existing = const {}}) {
  final kind = b['kind'] ?? existing['kind'];
  final text = b['text'] ?? existing['text'] ?? '';
  if (kind == 'sticker' && !noteStickers.contains(text) ||
      kind == 'divider' && b.containsKey('text') ||
      kind != 'divider' && b.containsKey('pattern') ||
      kind == 'formula' && text.length > 480) {
    throw const FormatException('请检查该元素的文字或线型');
  }
  return {
    ...Map<String, dynamic>.from(existing),
    'kind': kind,
    'text': text,
    'tone':
        b['color'] ??
        existing['tone'] ??
        (kind == 'sticker' || kind == 'sticky' ? 'yellow' : 'blue'),
    'width': b['width'] ?? existing['width'] ?? 1,
    'gap': b['gap'] ?? existing['gap'] ?? 6,
    'mediaAlignment': b['alignment'] ?? existing['mediaAlignment'] ?? 'center',
    if (kind == 'divider') 'pattern': b['pattern'] ?? existing['pattern'] ?? 'solid',
  };
}

List<NoteOp> _editElement(List<NoteOp> ops, Map input) {
  checkNoteCanvas(input);
  var offset = 0, index = 0;
  for (final (i, op) in ops.indexed) {
    final insert = op['insert'];
    if (insert is Map) {
      final block = noteEmbed(insert);
      if (block.key == noteElementKey && index++ == input['element_index']) {
        final existing = block.value;
        if (existing is! Map || !noteElementKinds.contains(existing['kind'])) {
          throw const FormatException('无法编辑该元素');
        }
        final next = noteElementOp(
          _elementData(input['element_patch'] as Map? ?? const {}, existing: existing),
        );
        final destination = input['before_offset'];
        if (input['remove'] != true && destination == null) {
          ops[i] = next;
          return ops;
        }
        final text = noteSelectionText(ops);
        final isolated =
            (offset == 0 || text[offset - 1] == '\n') &&
            offset + 1 < text.length &&
            text[offset + 1] == '\n';
        if (!isolated) throw const FormatException('请在编辑器里移动行内内容');
        if (destination is int &&
            (destination > text.length || destination > 0 && text[destination - 1] != '\n')) {
          throw const FormatException('请从 inspect_layout 选择段首 offset 或文末');
        }
        final delta = Delta.fromJson(ops);
        final edit = Delta()
          ..retain(offset)
          ..delete(2);
        var result = delta.compose(edit);
        if (destination is int) {
          final at = destination > offset ? destination - 2 : destination;
          result = result.compose(
            Delta()
              ..retain(at)
              ..insert(next['insert'])
              ..insert('\n'),
          );
        }
        return result.isEmpty
            ? [
                {'insert': '\n'},
              ]
            : result.toJson();
      }
    }
    offset += insert is String ? insert.length : 1;
  }
  throw const FormatException('请先读取元素序号');
}

LaidOutNote updateNoteElement(List<NoteOp> current, NotePaper paper, Map input) {
  final action = input['action'];
  final ops = List<NoteOp>.of(current);
  if (action == 'edit_element') return (ops: _editElement(ops, input), paper: paper);
  if (action == 'layout_media') {
    _layoutMedia(ops, input);
    return (ops: ops, paper: paper);
  }
  if (action == 'format') {
    // A heading colour and one or more highlights use the same snapshot.
    // A bad/ambiguous range aborts the whole change before any write.
    final attrs = input['attributes'];
    final titleOnly = input['target'] == 'title';
    final titleColor =
        input['title_color'] ??
        (titleOnly ? input['color'] ?? (attrs is Map ? attrs['color'] : null) : null);
    final formatted = titleColor == null ? paper : paper.titleInk(noteColor(titleColor));
    if (titleOnly) {
      if (titleColor == null ||
          (attrs != null && (attrs is! Map || attrs.keys.any((k) => k != 'color'))) ||
          input['old_text'] != null ||
          input['ranges'] != null) {
        throw const FormatException('只改标题颜色用 title_color，同时修改正文时省略 target');
      }
      return (ops: ops, paper: formatted);
    }
    final ranges = input['ranges'];
    if (ranges == null && attrs == null && input['old_text'] == null && titleColor != null) {
      return (ops: ops, paper: formatted);
    }
    if (ranges != null &&
        (ranges is! List ||
            ranges.isEmpty ||
            ranges.length > 24 ||
            input['old_text'] != null ||
            attrs != null)) {
      throw const FormatException('请在 ranges 中指定 1 至 24 处正文样式');
    }
    var output = ops;
    for (final range in ranges is List ? ranges : [input]) {
      if (range is! Map || range['attributes'] is! Map || range['old_text'] is! String) {
        throw const FormatException('请选择唯一正文 old_text 并指定 attributes');
      }
      if (const ['table_index', 'row_index', 'column_index'].any(range.containsKey)) {
        _applyCellFormat(output, range);
      } else {
        output = applyNoteFormat(
          output,
          range['old_text'] as String,
          range['attributes'] as Map,
          occurrence: range['occurrence'],
        );
      }
    }
    return (ops: output, paper: formatted);
  }
  final points = input['points'];
  if (action == 'draw' && points != null) {
    if (points is! List ||
        points.length < 2 ||
        points.length > 1000 ||
        points.any(
          (p) =>
              p is! List ||
              p.length != 2 ||
              p.any((v) => v is! num || !v.isFinite || v < 0) ||
              (p.first as num) > paper.width ||
              (p.last as num) > 32000,
        )) {
      throw const FormatException('请使用纸面内的连续坐标');
    }
    return (
      ops: ops,
      paper: paper.mark({
        'id': CapabilityCloudSync.newTaskId(),
        'points': points,
        'color': noteColor(input['color'] ?? 'red'),
      }),
    );
  }
  final table = action == 'edit_table';
  final key = table ? 'pi_note_table' : noteFigureKey;
  final n = input[table ? 'table_index' : 'figure_index'];
  final matches = [
    for (int i = 0; i < ops.length; i++)
      if (ops[i]['insert'] is Map && noteEmbed(ops[i]['insert'] as Map).key == key) i,
  ];
  if (n is! int || n < 0 || n >= matches.length) {
    throw const FormatException('请先读取图或表的准确序号，从零开始');
  }
  final index = matches[n];
  final payload = noteEmbed(ops[index]['insert'] as Map).value;
  final before = payload is Map ? payload : const {};
  if (action == 'layout_figure') {
    checkNoteCanvas(input);
    if (before['text'] == null || before['text'].toString().isEmpty) {
      throw const FormatException('图解尚无图注');
    }
    ops[index] = noteFigureOp({
      ...before,
      for (final key in ['caption_position', 'caption_alignment'])
        if (input[key] != null) key: input[key],
    });
    return (ops: ops, paper: paper);
  }
  if (action == 'draw') {
    final circle = input['circle'];
    if (circle is! String ||
        ![
          ...(before['labels'] as List? ?? const []),
          ...(before['routes'] as List? ?? const []),
        ].contains(circle)) {
      throw const FormatException('无法准确定位，请指出图中需要圈画的部分');
    }
    return (
      ops: ops,
      paper: paper.mark({
        'id': CapabilityCloudSync.newTaskId(),
        'blockId': before['blockId'],
        'circle': circle,
        'color': noteColor(input['color'] ?? 'red'),
      }),
    );
  }
  final replacement = layoutNote(
    input,
    existing: paper,
    figureId: before['blockId'] as String?,
  );
  if (replacement.ops.length != 2 ||
      replacement.ops.first['insert'] is! Map ||
      noteEmbed(replacement.ops.first['insert'] as Map).key != key) {
    throw const FormatException('请一次修改同类型的一个元素');
  }
  final changed = noteEmbed(replacement.ops.first['insert'] as Map).value as Map;
  if (!table) {
    final labels = {...?(changed['labels'] as List?), ...?(changed['routes'] as List?)};
    if (paper.marks.any(
      (m) =>
          m['blockId'] == before['blockId'] &&
          m['circle'] != null &&
          !labels.contains(m['circle']),
    )) {
      throw const FormatException('原图有未定位的圈画，先在编辑器打开并保存笔迹，再替换标注');
    }
  }
  var updated = inheritNoteMediaLayout(ops[index], replacement.ops.first);
  if (!table) {
    updated = withNoteMediaFields(updated, {
      for (final key in ['caption_position', 'caption_alignment'])
        if (before[key] != null) key: before[key],
    });
  }
  if (table &&
      before['columnWidths'] is List &&
      (before['columnWidths'] as List).length == (changed['columnWidths'] as List).length) {
    final prior = NoteEditorTable.decode(before);
    final rows = changed['rows'] as List;
    final kept = prior.formats.entries.where(
      (e) =>
          e.key.row < rows.length &&
          rows[e.key.row][e.key.column] == prior.rows[e.key.row][e.key.column],
    );
    updated = withNoteMediaFields(updated, {
      'columnWidths': before['columnWidths'],
      if (kept.isNotEmpty)
        'cellFormats': [
          for (final e in kept)
            {'row': e.key.row, 'column': e.key.column, 'attributes': e.value},
        ],
    });
  }
  ops[index] = updated;
  return (ops: ops, paper: replacement.paper);
}
