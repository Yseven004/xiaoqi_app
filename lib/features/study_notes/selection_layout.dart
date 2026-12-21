import 'dart:convert';
import 'package:flutter_quill/quill_delta.dart';
import 'package:pi_resources/note_templates.dart';
import '../../models/note_editor_document.dart';
import 'note_layout.dart';
import 'note_paper.dart';

/// A layout decision may pick a location and attributes, never provide new
/// text. Rendered offsets cannot be used to slice the raw source Markdown.
class NoteExcerpt {
  const NoteExcerpt(
    this.ops,
    this.start,
    this.end, {
    this.cueRow,
    this.cueCount = 1,
    this.parts = const [],
  });
  // Positions are in the resulting Delta, ordered by the original selection.
  final List<({int start, int end})> parts;
  final List<NoteOp> ops;
  final int start, end;
  final int? cueRow;
  final int cueCount;

  /// The final extra terminator belongs to Quill, as do cell boundaries.
  String readBack(List<NoteOp> saved) {
    if (cueRow case final row?) {
      final block = noteEmbed(saved[start]['insert'] as Map);
      if (block.key != 'pi_note_table') throw const FormatException('自测表已经更改');
      return NoteEditorTable.decode(
        block.value,
      ).rows.skip(row).take(cueCount).expand((cells) => cells).join();
    }
    final text = noteSelectionText(saved);
    if (parts.isEmpty) return text.substring(start, end);
    return parts.map((p) => text.substring(p.start, p.end)).join();
  }
}

Set<String> _topics(String text) {
  final tokens = <String>{};
  for (final match in RegExp(r'[a-zA-Z]{3,}|[\u3400-\u9fff]{2,}').allMatches(text)) {
    final word = match[0]!.toLowerCase();
    if (word.codeUnitAt(0) < 128) {
      if (!const {'the', 'are', 'with', 'from', 'and', 'what', 'for', 'that'}.contains(word)) {
        tokens.add(word);
      }
    } else {
      for (int i = 1; i < word.length; i++) {
        final token = word.substring(i - 1, i + 1);
        if (!const {
          '这个',
          '可以',
          '什么',
          '如何',
          '因为',
          '所以',
          '哪些',
          '需要',
          '注意',
          '部分',
          '一个',
          '过程',
        }.contains(token)) {
          tokens.add(token);
        }
      }
    }
  }
  return tokens;
}

typedef _Line = ({String text, int end, Map attrs, Map inline});

List<_Line> _lines(List<NoteOp> body) {
  final lines = <_Line>[];
  final text = StringBuffer();
  final embeds = StringBuffer();
  int start = 0;
  Map inline = const {};
  for (final op in body) {
    final value = op['insert'];
    final attrs = op['attributes'] as Map? ?? const {};
    if (value is! String) {
      text.write('\uFFFC');
      // Match a label or caption without counting its letters in the Delta.
      embeds
        ..write(' ')
        ..write(noteSummaryText([op]));
      continue;
    }
    int from = 0;
    while (from < value.length) {
      final next = value.indexOf('\n', from);
      final to = next < 0 ? value.length : next;
      if (to > from && text.isEmpty) inline = attrs;
      text.write(value.substring(from, to));
      if (next < 0) break;
      start += text.length + 1;
      lines.add((
        text: text.toString() + embeds.toString(),
        end: start,
        attrs: attrs,
        inline: inline,
      ));
      embeds.clear();
      text.clear();
      inline = const {};
      from = next + 1;
    }
  }
  return lines;
}

typedef _Placement = ({int pos, bool matched});
typedef _Passage = ({String text, int order, _Placement target});

int _bodyEnd(List<_Line> lines, NotePaper paper) {
  if (lines.length < 2 || !paper.handwriting) return lines.length;
  final last = lines.last;
  // Keep the closing takeaway at the bottom of an authored page.
  if (last.inline['bold'] == true &&
      last.attrs['header'] == null &&
      last.inline['color'] == inkHex(noteColor(paper.accent)) &&
      !RegExp(r'^(?:订正|正　|正确|改正)').hasMatch(last.text)) {
    return lines.length - 1;
  }
  return lines.length;
}

final _cue = RegExp(r'^(原题|误答|错误|错因|正解|订正|正确|验算|例句|例题|注意|结论|重点|原因|答案|定义|区别|解析|步骤\s*\d*)[：:]');
String? _role(String text) {
  final cue = _cue.firstMatch(text)?[1];
  if (cue != null) {
    return switch (cue) {
      '误答' || '错误' => '误答',
      '正解' || '订正' || '正确' => '订正',
      '原题' || '例题' => '原题',
      _ => cue,
    };
  }
  if (text.startsWith('误　')) return '误答';
  if (text.startsWith('正　')) return '订正';
  return null;
}

_Placement _target(List<_Line> lines, int boundary, String excerpt, NotePaper paper) {
  final keywords = _topics(excerpt);
  final role = _role(excerpt);
  var score = 0;
  var best = -1;
  var exactRole = false;
  for (int i = 0; i < boundary; i++) {
    final line = lines[i];
    final overlap = _topics(line.text).intersection(keywords).length;
    final header = line.attrs['header'] != null;
    final sameRole = role != null && role == _role(line.text);
    // A broad description belongs beside the explanation, not under an
    // individual example that happens to repeat a few more of its words.
    final parallel =
        line.attrs['list'] != null &&
        RegExp(r'^.{1,16}[：:]').hasMatch(line.text) &&
        !RegExp(r'^.{1,16}[：:]').hasMatch(excerpt);
    final value =
        overlap *
        (header
            ? 8
            : parallel
            ? 1
            : 2);
    if (sameRole && !exactRole || sameRole == exactRole && value > score) {
      score = value;
      best = i;
      exactRole = sameRole;
    }
  }
  if (best < 0) return (pos: boundary, matched: false);
  int pos = best + 1;
  if (!exactRole &&
      !(lines[best].text.startsWith('\uFFFC') && paper.template == NoteTemplate.diagram)) {
    while (pos < boundary && lines[pos].attrs['header'] == null) {
      pos++;
    }
  }
  return (pos: pos, matched: true);
}

// Only divide at paragraph boundaries or a new explicit study cue. Never
// split a code block or infer a missing heading. Bound work on large pastes.
List<_Passage> _placements(
  List<_Line> lines,
  String source,
  NotePaper paper,
  bool originalOnly,
) {
  if (originalOnly || lines.isEmpty) {
    return [(text: source, order: 0, target: (pos: lines.length, matched: false))];
  }
  final boundary = _bodyEnd(lines, paper);
  final result = <_Passage>[];
  void append(String text) {
    if (text.isEmpty) return;
    final target = _target(lines, boundary, text, paper);
    if (result.isNotEmpty && result.last.target == target) {
      final prev = result.removeLast();
      text = prev.text + text;
    }
    result.add((text: text, order: result.length, target: target));
  }

  int from = 0;
  if (!source.contains('\x60\x60\x60') &&
      !source.contains('\t') &&
      source.length <= 12000 &&
      lines.length < 1500 &&
      !RegExp(r'^  ', multiLine: true).hasMatch(source)) {
    for (final split in RegExp(
      r'\n{2,}|\n(?=(?:原题|误答|错误|错因|正解|订正|正确|验算|例句|例题|解析)[：:])',
    ).allMatches(source).take(12)) {
      append(source.substring(from, split.end));
      from = split.end;
    }
  }
  append(source.substring(from));
  result.sort((a, b) {
    final cmp = a.target.pos.compareTo(b.target.pos);
    return cmp == 0 ? a.order.compareTo(b.order) : cmp;
  });
  return result;
}

// A question and its answer occupy one row. Every newline and space stays
// in the cell it came from. Prose before the first question has no prompt.
List<List<String>> _cuePairs(String source) {
  final questions = RegExp(
    r'^[^\n。！!？?]{1,80}[？?](?:\r?\n)?',
    multiLine: true,
  ).allMatches(source).where((m) => !m[0]!.contains('://')).take(50);
  final pairs = <List<String>>[];
  int start = 0;
  int split = 0;
  for (final q in questions) {
    if (q.start > start) {
      pairs.add([source.substring(start, split), source.substring(split, q.start)]);
    }
    start = q.start;
    split = q.end;
  }
  pairs.add([source.substring(start, split), source.substring(split)]);
  return pairs;
}

NoteExcerpt _cornell(List<NoteOp> body, NotePaper paper, String source) {
  final pairs = _cuePairs(source);
  final topics = _topics(source);
  var index = -1;
  var highest = -1;
  NoteEditorTable? target;
  for (final (i, op) in body.indexed) {
    final insert = op['insert'];
    if (insert is! Map) continue;
    final block = noteEmbed(insert);
    if (block.key != 'pi_note_table') continue;
    final table = NoteEditorTable.decode(block.value);
    if (table.style != 'cues' || table.columnWidths.length != 2) continue;
    final score = _topics(table.rows.expand((r) => r).join(' ')).intersection(topics).length;
    if (score >= highest) {
      highest = score;
      index = i;
      target = table;
    }
  }
  if (target != null) {
    final expanded = NoteEditorTable(
      [...target.rows, ...pairs],
      target.columnWidths,
      style: target.style,
      accent: target.accent,
      formats: target.formats,
    );
    return NoteExcerpt(
      [...body]..[index] = inheritNoteMediaLayout(body[index], expanded.toInsert()),
      index,
      index + 1,
      cueRow: target.rows.length,
      cueCount: pairs.length,
    );
  }
  final table = NoteEditorTable(pairs, [.62, 1.38], style: 'cues', accent: paper.accent);
  final ops = [
    table.toInsert(),
    <String, dynamic>{'insert': '\n'},
    if (noteHasBody(body)) ...body,
  ];
  return NoteExcerpt(ops, 0, 1, cueRow: 0, cueCount: pairs.length);
}

// Only link an address that is actually visible in the selected text. Never
// resolve an invisible Markdown destination or alter punctuation to fit.
void _insertRichLine(Delta delta, String line, Map<String, dynamic> attrs, int end) {
  var offset = 0;
  void plain(int last) {
    if (last <= offset) return;
    final styled = offset < end && attrs.isNotEmpty;
    if (styled && last > end) {
      delta.insert(line.substring(offset, end), attrs);
      delta.insert(line.substring(end, last));
    } else {
      delta.insert(line.substring(offset, last), styled ? attrs : null);
    }
    offset = last;
  }

  if (attrs['code'] != true) {
    for (final link in RegExp(r'https?://[a-zA-Z0-9_./:%?#&=+~@-]+').allMatches(line)) {
      final value = link[0]!.replaceFirst(RegExp(r'[.:?]+$'), '');
      final uri = Uri.tryParse(value);
      if (uri == null || uri.host.isEmpty || uri.userInfo.isNotEmpty) continue;
      plain(link.start);
      delta.insert(value, {'link': value});
      offset = link.start + value.length;
    }
  }
  plain(line.length);
}

NoteExcerpt placeSelection(
  List<NoteOp> body,
  NotePaper paper,
  String source, {
  bool originalOnly = false,
}) {
  if (source.isEmpty || source.length > 100000) throw const FormatException('请选中一段文字后再记');
  NoteExcerpt verify(NoteExcerpt result) {
    if (result.readBack(noteOperations(jsonEncode(result.ops))) != source) {
      throw const FormatException('选区与写入内容不一致');
    }
    return result;
  }

  if (!originalOnly && paper.template == NoteTemplate.cornell) {
    return verify(_cornell(body, paper, source));
  }
  final empty = body.length == 1 && body.single['insert'] == '\n';
  final lines = empty ? <_Line>[] : _lines(body);
  final passages = _placements(lines, source, paper, originalOnly);
  final added = Delta();
  int old = 0, extra = 0;
  final parts = List.filled(passages.length, (start: 0, end: 0));
  for (final passage in passages) {
    final pos = passage.target.pos;
    final offset = pos == 0 ? 0 : lines[pos - 1].end;
    final start = offset + extra;
    if (offset != old) added.retain(offset - old);
    old = offset;
    _addPassage(added, passage, lines, paper, originalOnly);
    extra += passage.text.length + (passage.text.endsWith('\n') ? 0 : 1);
    parts[passage.order] = (start: start, end: start + passage.text.length);
  }
  if (empty) added.delete(1);
  final ops = Delta.fromJson(body).compose(added).toJson();
  return verify(NoteExcerpt(ops, parts.first.start, parts.last.end, parts: parts));
}

void _addPassage(
  Delta added,
  _Passage passage,
  List<_Line> lines,
  NotePaper paper,
  bool originalOnly,
) {
  final pos = passage.target.pos;
  final previous = pos == 0 || !passage.target.matched ? null : lines[pos - 1];
  final heading = lines.take(pos).where((l) => l.attrs['header'] != null).lastOrNull;
  final segments = passage.text.split('\n');
  var code = false;
  for (final (i, line) in segments.indexed) {
    if (i == segments.length - 1 && line.isEmpty) break;
    final attributes = <String, dynamic>{};
    final paragraph = <String, dynamic>{};
    final fence = line.trimLeft().startsWith('\x60\x60\x60');
    final literal = code || fence || line.startsWith('  ') || line.startsWith('\t');
    if (fence) code = !code;
    int emphasis = 0;
    if (!originalOnly && line.isNotEmpty) {
      final headingLine =
          line.length <= 36 &&
          (RegExp(r'^(第[一二三四五六七八九十\d]+[章节课]|[一二三四五六七八九十]+[、.])').hasMatch(line) ||
              i < segments.length - 1 && line.length <= 18 && RegExp(r'[：:]$').hasMatch(line));
      if (literal) {
        attributes['code'] = true;
      } else if (headingLine) {
        paragraph['header'] = heading?.attrs['header'] ?? 3;
        attributes.addAll({
          'bold': true,
          'color': heading?.inline['color'] ?? inkHex(noteColor(paper.accent)),
          if (heading?.inline['background'] != null)
            'background': heading!.inline['background'],
        });
      } else {
        final prefix = _cue.firstMatch(line);
        if (prefix != null) {
          emphasis = prefix.end;
          attributes['bold'] = true;
          if (RegExp('^误答|^错误').hasMatch(line)) attributes['color'] = inkHex(noteColor('red'));
          if (RegExp('^订正|^正确|^正解').hasMatch(line)) {
            attributes['color'] = inkHex(noteColor('green'));
          }
        } else if ((paper.template == NoteTemplate.review ||
                paper.template == NoteTemplate.grammar) &&
            RegExp(r'^[a-zA-Z(（]\s*[=＝]|^[=＝]').hasMatch(line)) {
          attributes['color'] = inkHex(noteColor('blue'));
        } else if (previous != null &&
            previous.attrs['list'] != null &&
            !RegExp(r'^\s*([*-]|[0-9]+[、.)])').hasMatch(line)) {
          paragraph['list'] = previous.attrs['list'] == 'checked'
              ? 'unchecked'
              : previous.attrs['list'];
          if (previous.attrs['indent'] != null) paragraph['indent'] = previous.attrs['indent'];
        } else if (previous != null &&
            previous.attrs['header'] == null &&
            previous.inline['bold'] != true &&
            previous.inline['color'] != null &&
            previous.inline['background'] == null) {
          attributes['color'] = previous.inline['color'];
        }
      }
    }
    final end = emphasis == 0 ? line.length : emphasis;
    if (originalOnly) {
      if (line.isNotEmpty) added.insert(line);
    } else {
      _insertRichLine(added, line, attributes, end);
    }
    added.insert('\n', paragraph.isEmpty ? null : paragraph);
  }
}
