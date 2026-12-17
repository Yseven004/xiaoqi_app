import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../services/account_preferences.dart';
import 'chat_annotation_navigation.dart';

// Use the rendered text in an individual paragraph or table cell. A media
// block shares neither its file bytes nor its link with the bookmark store.
bool _isBlock(RenderBox box) =>
    box is RenderParagraph || box is RenderImage && box.size.height >= 48;

/// Finds a visible descendant without walking the offscreen part of a long
/// message. Called during layout as well as after deliberate scrolling.
RenderBox firstReadingBlock(RenderBox row, RenderBox viewport) {
  RenderBox? best;
  double top = double.infinity;
  void visit(RenderObject child) {
    if (child is! RenderBox ||
        !child.attached ||
        !child.hasSize ||
        child is RenderOffstage && child.offstage) {
      return;
    }
    final p = child.localToGlobal(Offset.zero, ancestor: viewport);
    if (!p.isFinite ||
        p.dy >= viewport.size.height ||
        p.dy >= top ||
        p.dy + child.size.height <= 0 ||
        p.dx >= viewport.size.width ||
        p.dx + child.size.width <= 0) {
      return;
    }
    if (_isBlock(child)) {
      best = child;
      top = p.dy;
      return;
    }
    child.visitChildren(visit);
  }

  visit(row);
  return best ?? row;
}

List<RenderBox> _blocks(RenderBox root) {
  final result = <RenderBox>[];
  void visit(RenderObject child) {
    if (child is! RenderBox ||
        !child.attached ||
        !child.hasSize ||
        child is RenderOffstage && child.offstage) {
      return;
    }
    if (_isBlock(child)) {
      result.add(child);
    } else {
      child.visitChildren(visit);
    }
  }

  visit(root);
  return result;
}

String _identity(RenderBox box) {
  if (box is! RenderParagraph) return 'image';
  final text = box.text.toPlainText(includeSemanticsLabels: false);
  return sha256
      .convert(utf8.encode(text.length > 80 ? text.substring(0, 80) : text))
      .toString();
}

/// One position in a reverse lazy list. Store neither message contents nor
/// exact scroll extents, which become invalid when new rows appear below.
class ChatReadingMark {
  const ChatReadingMark._(
    this.message,
    this.previous,
    this.block,
    this.fingerprints,
    this.top, [
    this.initialPixels = 0,
  ]);

  final String message;
  final String? previous;
  final int block;
  final List<String> fingerprints;
  final double top;
  // A warm-start hint only. The paragraph marker remains authoritative.
  final double initialPixels;

  Map<String, Object?> toJson() => {
    'message': message,
    'previous': previous,
    'block': block,
    'fingerprints': fingerprints,
    'top': top,
  };

  factory ChatReadingMark.fromJson(Map value) => ChatReadingMark._(
    value['message'] as String,
    value['previous'] as String?,
    value['block'] as int,
    List<String>.from(value['fingerprints'] as List),
    (value['top'] as num).toDouble(),
  );

  static ChatReadingMark? capture({
    required List<String> latestFirst,
    required Map<String, GlobalKey> anchors,
    required RenderBox viewport,
    double initialPixels = 0,
  }) {
    final frame = Offset.zero & viewport.size;
    RenderBox? first;
    String? id;
    double top = double.infinity;
    for (final entry in anchors.entries) {
      final row = entry.value.currentContext?.findRenderObject();
      if (row is! RenderBox || !row.attached || !row.hasSize) continue;
      final rect =
          row.localToGlobal(Offset.zero, ancestor: viewport) & row.size;
      if (!frame.overlaps(rect) ||
          rect.top >= top ||
          !latestFirst.contains(entry.key)) {
        continue;
      }
      first = row;
      top = rect.top;
      id = entry.key;
    }
    if (first == null || id == null) return null;
    final block = firstReadingBlock(first, viewport);
    final blocks = _blocks(first);
    final i = blocks.indexOf(block);
    final index = latestFirst.indexOf(id);
    return ChatReadingMark._(
      id,
      index + 1 < latestFirst.length ? latestFirst[index + 1] : null,
      i,
      [for (var j = i; j >= 0 && j > i - 4; j--) _identity(blocks[j])],
      block.localToGlobal(Offset.zero, ancestor: viewport).dy,
      initialPixels,
    );
  }

  RenderBox _find(RenderBox row) {
    if (block < 0) return row;
    final blocks = _blocks(row);
    if (blocks.isEmpty) return row;
    final keys = List<String?>.filled(blocks.length, null);
    for (final (before, fingerprint) in fingerprints.indexed) {
      final near = (block - before).clamp(0, blocks.length - 1);
      for (var distance = 0; distance < blocks.length; distance++) {
        for (final i in [near - distance, near + distance]) {
          if (i < 0 || i >= blocks.length) continue;
          if ((keys[i] ??= _identity(blocks[i])) == fingerprint) {
            return blocks[i];
          }
        }
      }
    }
    return blocks[(block - 1).clamp(0, blocks.length - 1)];
  }

  Future<bool> restore({
    required List<String> latestFirst,
    required Map<String, GlobalKey> anchors,
    required Map<String, double> heights,
    required GlobalKey viewportKey,
    required ScrollController controller,
    required bool Function() cancelled,
    String? completedStreamId,
  }) async {
    if (cancelled() || !controller.hasClients) return false;
    final target = latestFirst.contains(message)
        ? message
        : completedStreamId ?? previous;
    if (target == null || !latestFirst.contains(target)) return false;
    if (anchors[target]?.currentContext == null) {
      final found = await revealChatMessage(
        messageId: target,
        messageIds: latestFirst,
        anchors: anchors,
        heights: heights,
        controller: controller,
        cancelled: cancelled,
      );
      if (!found || cancelled() || !controller.hasClients) return false;
    }
    final viewport = viewportKey.currentContext?.findRenderObject();
    final row = anchors[target]?.currentContext?.findRenderObject();
    if (row is! RenderBox ||
        viewport is! RenderBox ||
        !row.attached ||
        !row.hasSize ||
        !viewport.attached ||
        !viewport.hasSize) {
      return false;
    }
    final same = target == message || target == completedStreamId;
    final anchor = same ? _find(row) : row;
    final current = anchor.localToGlobal(Offset.zero, ancestor: viewport).dy;
    final position = controller.position;
    final correction = (same ? top : 0) - current;
    if (correction.isFinite && correction.abs() > .5) {
      controller.jumpTo(
        (position.pixels + correction).clamp(
          position.minScrollExtent,
          position.maxScrollExtent,
        ),
      );
    }
    return true;
  }
}

/// The selected leaf distinguishes sibling branches. If more replies arrived
/// while away, only the currently visible ancestors can supply a position.
class ChatReadingMemory {
  static const _key = 'chat.reading_positions.v1';
  final _marks = <(String, String), ChatReadingMark>{};
  late final _preferences = SharedPreferences.getInstance();
  Future<void>? _loaded;
  bool _ready = false;
  bool get ready => _ready;
  int navigation = 0;

  Future<void> _load() async {
    try {
      final prefs = await _preferences;
      final data = prefs.getString(_key);
      if (data == null) return;
      for (final row in (jsonDecode(data) as List).whereType<Map>()) {
        _marks[(row['conversation'] as String, row['leaf'] as String)] =
            ChatReadingMark.fromJson(row);
      }
    } on Object {
      // A stale bookmark never prevents a conversation opening.
    } finally {
      _ready = true;
    }
  }

  Future<ChatReadingMark?> read(String conversation, List<String> path) async {
    if (!_ready) await (_loaded ??= _load());
    return cached(conversation, path);
  }

  ChatReadingMark? cached(String conversation, List<String> path) {
    for (final leaf in path.reversed) {
      final mark = _marks[(conversation, leaf)];
      if (mark != null) return mark;
    }
    return null;
  }

  Future<void> save(
    String conversation,
    List<String> path,
    ChatReadingMark? mark,
  ) async {
    if (path.isEmpty) return;
    if (!_ready) await (_loaded ??= _load());
    final before = _marks.length;
    _marks.removeWhere(
      (key, _) => key.$1 == conversation && path.contains(key.$2),
    );
    if (mark != null) {
      _marks[(conversation, path.last)] = mark;
    } else if (before == _marks.length) {
      return;
    }
    while (_marks.length > 64) {
      _marks.remove(_marks.keys.first);
    }
    await _persist();
  }

  Future<void> removeConversation(String conversation) async {
    await (_loaded ??= _load());
    _marks.removeWhere((key, _) => key.$1 == conversation);
    await _persist();
  }

  Future<void> _persist() async {
    try {
      final prefs = await _preferences;
      await prefs.setString(
        _key,
        jsonEncode([
          for (final e in _marks.entries)
            {'conversation': e.key.$1, 'leaf': e.key.$2, ...e.value.toJson()},
        ]),
      );
    } on Object {
      // Memory still works during this visit when local storage is full.
    }
  }
}
