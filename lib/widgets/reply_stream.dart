import 'dart:collection';

import 'package:flutter/material.dart';

import 'reply_content_action.dart';

/// A chunk offset is scoped to the public model message, not the whole task.
/// Keep a gap private until it is filled or the final snapshot supersedes it.
class ReplyDeltas {
  final _ends = <String, int>{};
  final _waiting = <String, SplayTreeMap<int, String>>{};

  String accept(
    String text, {
    Object? message,
    Object? offset,
    Object? length,
  }) {
    if (message is! String ||
        offset is! int ||
        offset < 0 ||
        text.isEmpty ||
        length != text.length)
      return text;
    var cursor = _ends[message] ?? 0;
    if (offset + text.length <= cursor) return '';
    final queue = _waiting.putIfAbsent(message, SplayTreeMap<int, String>.new);
    if ((queue[offset]?.length ?? 0) < text.length) queue[offset] = text;
    final ready = StringBuffer();
    while (queue.isNotEmpty && queue.firstKey()! <= cursor) {
      final start = queue.firstKey()!;
      final fragment = queue.remove(start)!;
      if (start + fragment.length <= cursor) continue;
      ready.write(fragment.substring(cursor - start));
      cursor = start + fragment.length;
    }
    _ends[message] = cursor;
    if (queue.isEmpty) _waiting.remove(message);
    return ready.toString();
  }

  void clear() {
    _ends.clear();
    _waiting.clear();
  }
}

String nextReplyFrame(String displayed, String raw) {
  if (!raw.startsWith(displayed)) return raw;
  final count = ((raw.length - displayed.length) / 8).ceil().clamp(2, 80);
  final tail = raw.substring(displayed.length);
  if (tail.length <= count) return raw;
  return displayed + tail.characters.take(count).toString();
}

final _fence = RegExp(r'^[ \t]{0,3}(`{3,}|~{3,})', multiLine: true);
final _divider = RegExp(r'^\s*\|?\s*:?-{1,}:?\s*(?:\|\s*:?-{1,}:?\s*)+\|?\s*$');
final _listStart = RegExp(r'^([ \t]*)(?:[-+*]|\d+[.)])\s+');

/// Presentation only. Never use the held suffix for history, offsets or export.
String streamingMarkdown(String raw) {
  if (raw.isEmpty) return raw;
  String? fence;
  for (final match in _fence.allMatches(raw)) {
    final marker = match[1]!;
    if (fence == null) {
      fence = marker;
    } else if (marker.startsWith(fence)) {
      fence = null;
    }
  }
  if (fence != null) return raw;
  final start = raw.lastIndexOf('\n') + 1;
  final tail = raw.substring(start);
  if (tail.isEmpty) return raw;
  final previous = start == 0 ? '' : raw.substring(0, start - 1).trimRight();
  final priorLine = previous.substring(previous.lastIndexOf('\n') + 1);
  if (tail.trimLeft().startsWith('|') ||
      (priorLine.contains('|') && RegExp(r'^\s*[:|-]').hasMatch(tail))) {
    return raw.substring(0, start);
  }
  if (start > 0 && !raw.substring(0, start).endsWith('\n\n')) {
    var end = start - 1;
    while (end > 0) {
      final from = raw.lastIndexOf('\n', end - 1) + 1;
      final line = raw.substring(from, end);
      if (_divider.hasMatch(line)) return raw.substring(0, start);
      if (!line.contains('|')) break;
      end = from - 1;
    }
  }
  int? label;
  var code = false;
  var depth = 0;
  for (var i = 0; i < tail.length; i++) {
    final c = tail[i];
    if (c == r'\') {
      i++;
      continue;
    }
    if (c == '`') code = !code;
    if (code) continue;
    if (depth > 0) {
      if (c == '(') depth++;
      if (c == ')' && --depth == 0) label = null;
    } else if (c == '[') {
      label = i > 0 && tail[i - 1] == '!' ? i - 1 : i;
    } else if (c == ']' && label != null && i + 1 < tail.length) {
      if (tail[i + 1] == '(') {
        depth = 1;
        i++;
      } else {
        label = null;
      }
    }
  }
  if (label != null) return raw.substring(0, start + label);
  if (!code) {
    final url = RegExp(r'https?://[^\s<>\[\]()，。！？、]+$').firstMatch(tail);
    if (url != null) return raw.substring(0, start + url.start);
  }
  return raw;
}

/// Only complete list groups in tool output and reports can be folded.
/// Paragraphs, code, headings and intervening actions always stay visible.
class FoldReplyLists extends StatefulWidget {
  const FoldReplyLists({super.key, required this.text, required this.builder});
  final String text;
  final Widget Function(String text) builder;

  @override
  State<FoldReplyLists> createState() => _FoldReplyListsState();
}

class _FoldReplyListsState extends State<FoldReplyLists> {
  final _open = <int>{};

  @override
  Widget build(BuildContext context) {
    final lines = widget.text.split('\n');
    final limit =
        (MediaQuery.sizeOf(context).height *
                .4 /
                MediaQuery.textScalerOf(context).scale(32))
            .floor()
            .clamp(4, 10);
    final children = <Widget>[];
    var from = 0;
    var inCode = false;
    void render(int start, int end) {
      final block = lines.sublist(start, end).join('\n');
      if (block.trim().isNotEmpty) children.add(widget.builder(block));
    }

    for (var i = 0; i < lines.length; i++) {
      if (_fence.hasMatch(lines[i])) inCode = !inCode;
      final first = _listStart.firstMatch(lines[i]);
      if (inCode || first == null) continue;
      final start = i;
      final indent = first[1]!.length;
      final items = <int>[start];
      while (i + 1 < lines.length) {
        final next = lines[i + 1];
        final match = _listStart.firstMatch(next);
        if (match != null && match[1]!.length == indent) {
          items.add(i + 1);
        } else if (next.trim().isEmpty ||
            next.length - next.trimLeft().length <= indent) {
          break;
        }
        i++;
      }
      if (items.length <= limit + 2) continue;
      render(from, start);
      final expanded = _open.contains(start);
      render(start, expanded ? i + 1 : items[limit]);
      children.add(
        ReplyContentAction(
          onPressed: () => setState(() {
            if (expanded) {
              _open.remove(start);
            } else {
              _open.add(start);
            }
          }),
          label: expanded ? '收起' : '展开全部 ${items.length} 项',
        ),
      );
      from = i + 1;
    }
    if (children.isEmpty) return widget.builder(widget.text);
    render(from, lines.length);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: children,
    );
  }
}
