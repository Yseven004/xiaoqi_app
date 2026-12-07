import 'dart:convert';

import 'package:flutter_quill/flutter_quill.dart' as quill;
import 'package:flutter_quill/quill_delta.dart';

import '../models/note_editor_document.dart';

/// Frontend block helpers.
///
/// The backend persists unknown embeds verbatim, so the editor may introduce
/// its own placeholder blocks and still round-trip them through save and
/// reopen. Everything here is pure so the offset and document contracts can be
/// unit tested without a database.

/// Placeholder blocks that are waiting for a picture, a file or a link.
const notePlaceholderKey = 'pi_note_placeholder';

/// Placeholder kinds that are not backed by a generation task.
const notePlaceholderKinds = {'image', 'video', 'audio', 'file'};

NoteOp notePlaceholderOp(
  String kind, {
  required String blockId,
  String? prompt,
}) => {
  'insert': {
    notePlaceholderKey: jsonEncode({
      'kind': kind,
      'blockId': blockId,
      if (prompt != null && prompt.isNotEmpty) 'prompt': prompt,
    }),
  },
};

/// The embed key of an insert operation, or an empty string for text.
String noteOpKey(NoteOp op) {
  final insert = op['insert'];
  return insert is Map ? noteEmbed(insert).key : '';
}

const noteInlineAttachmentViewKey = 'pi_note_inline_attachment';

/// Quill switches to its whole-row caret renderer for solitary embeds whose
/// builder is expanded. Give inline attachments their own builder in the live
/// document while leaving the storage key common to all attachments.
NoteOp noteProjectInlineAttachment(NoteOp op) {
  if (noteOpKey(op) != 'note_attachment') return op;
  final data = noteOpPayload(op);
  if (data == null || (data['kind'] != 'audio' && data['kind'] != 'file')) {
    return op;
  }
  return {
    ...op,
    'insert': {noteInlineAttachmentViewKey: jsonEncode(op['insert'])},
  };
}

NoteOp noteUnprojectInlineAttachment(NoteOp op) {
  final insert = op['insert'];
  final stored = insert is Map ? insert[noteInlineAttachmentViewKey] : null;
  if (stored is String) {
    try {
      final original = jsonDecode(stored);
      if (original is Map && noteEmbed(original).key == 'note_attachment') {
        return {...op, 'insert': original};
      }
    } on FormatException {
      // Unknown or damaged embeds are preserved for later recovery.
    }
  }
  return op;
}

bool noteIsFullWidthMedia(NoteOp op) {
  final key = noteOpKey(op);
  if (const {
    'image',
    'video',
    'pi_note_visualization',
    'pi_note_interactive',
    'pi_note_generation',
  }.contains(key)) {
    return true;
  }
  final kind = noteOpPayload(op)?['kind'];
  return const {
        notePlaceholderKey,
        'note_attachment',
        'pi_note_media_link',
      }.contains(key) &&
      (kind == 'image' || kind == 'video' || kind == 'visualization');
}

/// Blocks with controls in the page gutter use the full editor line.
bool noteUsesPageGutter(NoteOp op) =>
    noteIsFullWidthMedia(op) || noteOpKey(op) == 'pi_note_table';

bool noteIsPageBlockLine(quill.Line? line) =>
    line != null &&
    line.hasEmbed &&
    line.childCount == 1 &&
    noteUsesPageGutter({'insert': line.toDelta().first.data});

bool noteStartsWithPageBlock(quill.Document document) =>
    noteIsPageBlockLine(document.querySegmentLeafNode(0).line);

Iterable<quill.Line> _selectedParagraphs(
  quill.QuillController controller,
) sync* {
  final selection = controller.selection;
  if (!selection.isValid) return;
  final document = controller.document;
  final end = selection.isCollapsed ? selection.end : selection.end - 1;
  var line = document.querySegmentLeafNode(selection.start).line;
  while (line != null && line.documentOffset <= end) {
    if (!noteIsPageBlockLine(line)) {
      yield line;
    }
    line = line.nextLine;
  }
}

String? noteParagraphFormat(quill.QuillController controller) {
  final formats = _selectedParagraphs(controller).map((line) {
    final style = line.style.attributes;
    return switch (style[quill.Attribute.header.key]?.value) {
      1 => 'h1',
      2 => 'h2',
      3 => 'h3',
      _ => switch (style[quill.Attribute.list.key]?.value) {
        'ordered' => 'ol',
        'bullet' => 'ul',
        'checked' || 'unchecked' => 'check',
        _ => style.containsKey(quill.Attribute.blockQuote.key) ? 'quote' : null,
      },
    };
  }).toSet();
  return formats.singleOrNull;
}

/// Sets only the terminators of selected paragraphs in a single undoable edit.
/// A selection ending at the start of another paragraph excludes that paragraph.
void formatNoteParagraphs(quill.QuillController controller, String format) {
  final attribute = switch (format) {
    'h1' => quill.Attribute.h1,
    'h2' => quill.Attribute.h2,
    'h3' => quill.Attribute.h3,
    'ol' => quill.Attribute.ol,
    'ul' => quill.Attribute.ul,
    'check' => quill.Attribute.unchecked,
    'quote' => quill.Attribute.blockQuote,
    _ => null,
  };
  if (attribute == null && format != 'plain') return;

  final delta = Delta();
  var cursor = 0;
  for (final line in _selectedParagraphs(controller)) {
    final current = line.style.attributes;
    final attrs = <String, dynamic>{
      for (final key in quill.Attribute.exclusiveBlockKeys)
        if (key != attribute?.key && current.containsKey(key)) key: null,
      if (attribute?.key != quill.Attribute.list.key &&
          current.containsKey(quill.Attribute.indent.key))
        quill.Attribute.indent.key: null,
      if (attribute != null && current[attribute.key] != attribute)
        attribute.key: attribute.value,
    };
    if (attrs.isEmpty) continue;
    final newline = line.documentOffset + line.length - 1;
    delta
      ..retain(newline - cursor)
      ..retain(1, attrs);
    cursor = newline + 1;
  }
  if (delta.isNotEmpty) {
    controller.compose(delta, controller.selection, quill.ChangeSource.local);
  }
}

/// The decoded payload of an embed operation, or null for text operations.
Map<String, dynamic>? noteOpPayload(NoteOp op) {
  final insert = op['insert'];
  if (insert is! Map) return null;
  final value = noteEmbed(insert).value;
  return value is Map ? Map<String, dynamic>.from(value) : null;
}

String? noteOpBlockId(NoteOp op) {
  final payload = noteOpPayload(op);
  final id = payload?['blockId'];
  return id is String && id.isNotEmpty ? id : null;
}

int? noteOpBlockRevision(NoteOp op) {
  final revision = noteOpPayload(op)?['blockRevision'];
  return revision is int ? revision : null;
}

/// Length of an operation in document offsets: embeds always count as one.
int noteOpLength(NoteOp op) {
  final insert = op['insert'];
  return insert is String ? insert.length : 1;
}

int noteOpsLength(List<NoteOp> ops) =>
    ops.fold(0, (sum, op) => sum + noteOpLength(op));

/// Document offset of the first operation that carries [blockId].
int? noteBlockOffset(List<NoteOp> ops, String blockId) {
  var offset = 0;
  for (final op in ops) {
    if (noteOpBlockId(op) == blockId) return offset;
    offset += noteOpLength(op);
  }
  return null;
}

/// Index of the first operation that carries [blockId], or -1.
int noteBlockIndex(List<NoteOp> ops, String blockId) {
  for (final (index, op) in ops.indexed) {
    if (noteOpBlockId(op) == blockId) return index;
  }
  return -1;
}

/// Copy of [ops] with the operation at [index] replaced.
List<NoteOp> noteOpsReplace(List<NoteOp> ops, int index, NoteOp replacement) =>
    [for (final (i, op) in ops.indexed) i == index ? replacement : op];

/// Document operations of a live editor, in the persisted insert-only shape.
List<NoteOp> noteOpsFromDocument(quill.Document document) => [
  for (final op in document.toDelta().toJson())
    noteUnprojectInlineAttachment(Map<String, dynamic>.from(op as Map)),
];

/// Editor document for persisted operations.
quill.Document noteDocumentFromOps(List<NoteOp> ops) {
  final projected = <NoteOp>[];
  var lineStart = true;
  var standaloneBlock = false;
  for (final op in ops) {
    final insert = op['insert'];
    if (insert is! String) {
      standaloneBlock = lineStart && noteUsesPageGutter(op);
      lineStart = false;
      projected.add(noteProjectInlineAttachment(op));
      continue;
    }
    // Quill alignment groups let block controls use the page gutter while
    // the table and media surfaces meet the paragraph edges.
    if (standaloneBlock && insert.startsWith('\n')) {
      projected.add({
        'insert': '\n',
        'attributes': {'align': 'left'},
      });
      if (insert.length > 1) {
        projected.add({...op, 'insert': insert.substring(1)});
      }
    } else {
      projected.add(op);
    }
    standaloneBlock = false;
    if (insert.isNotEmpty) lineStart = insert.endsWith('\n');
  }
  return quill.Document.fromJson(jsonDecode(jsonEncode(projected)) as List);
}

/// The persisted operations, or null when the editor holds a document the
/// backend would reject (retain, delete, or a missing final newline).
List<NoteOp>? noteOpsForSave(quill.Document document) {
  final ops = noteOpsFromDocument(document);
  try {
    noteOperations(jsonEncode(ops));
  } on FormatException {
    return null;
  }
  return ops;
}

/// Text of the current selection, using the same offsets the backend uses for
/// annotations: UTF-16 code units, with every embed counted as one character.
String? noteSelectionQuote(List<NoteOp> ops, int start, int end) {
  final text = noteSelectionText(ops);
  if (start < 0 || start >= end || end > text.length) return null;
  return text.substring(start, end);
}
