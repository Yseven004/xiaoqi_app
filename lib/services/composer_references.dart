import 'dart:io';

import 'package:path/path.dart' as p;

import '../models/note.dart';
import '../models/note_attachment.dart';
import 'account_paths.dart';
import 'database_service.dart';
import 'learning_space_store.dart';
import 'note_editor_backend.dart';

/// Resolve message labels against the active account. Never use a path, title
/// or an attachment handle supplied by a label as authority to read a file.
class ComposerReferences {
  const ComposerReferences(this.knowledge, this.notes);
  static const empty = ComposerReferences([], []);
  final List<LearningMaterial> knowledge;
  final List<ReferencedNote> notes;

  static Future<ComposerReferences> resolve(
    LearningSpaceStore store,
    List<Map<String, Object?>> labels,
    bool Function() isCurrent,
  ) async {
    final db = DatabaseService();
    final bases = <int, List<LearningMaterial>>{};
    final materials = <int, LearningMaterial>{};
    final notes = <int, Note>{};
    const missing = FormatException('所选资料已移除或不在当前账号，请重新选择');
    await store.checkAccount();
    final availableBases =
        labels.any((s) => const {'base', 'material'}.contains(s['source_kind']))
        ? (await store.knowledgeBases()).map((b) => b.id).toSet()
        : const <int>{};
    final books =
        labels.any((s) => const {'notebook', 'note'}.contains(s['source_kind']))
        ? {for (final b in await db.queryNotebooks()) b.id: b.name}
        : const <int, String>{};
    for (final label in labels) {
      if (!isCurrent()) throw const FormatException('当前操作已取消');
      final id = label['source_id'];
      final kind = label['source_kind'];
      if (label['scope'] != store.scope ||
          label['type'] != 'source' ||
          id is! int ||
          id <= 0) {
        throw missing;
      }
      final parent = kind == 'material' || kind == 'note'
          ? label['parent_id']
          : id;
      if (parent is! int) throw missing;
      switch (kind) {
        case 'base':
        case 'material':
          if (!availableBases.contains(parent)) throw missing;
          final items = bases[parent] ??= await store.materials(baseId: parent);
          final selected = items.where(
            (m) => !m.unavailable && (kind == 'base' || m.id == id),
          );
          if (selected.isEmpty) {
            throw const FormatException('所选知识库或资料暂时没有可读内容，请检查后重试');
          }
          for (final m in selected) {
            materials[m.id] = m;
          }
        case 'notebook':
        case 'note':
          if (!books.containsKey(parent)) throw missing;
          if (kind == 'note') {
            final note = await db.getNoteById(id);
            if (note == null ||
                note.notebookId != parent ||
                note.isDeleted != 0) {
              throw missing;
            }
            notes[id] = note;
          } else {
            final entries = await db.queryAllNotes(notebookId: parent);
            if (entries.isEmpty) throw const FormatException('所选笔记本里还没有笔记');
            for (final note in entries) {
              notes[note.id!] = note;
            }
          }
        default:
          throw missing;
      }
    }
    final attachments = await db.referenceAttachments(notes.keys);
    await store.checkAccount();
    if (!isCurrent()) throw const FormatException('当前操作已取消');
    return ComposerReferences(materials.values.toList(), [
      for (final note in notes.values)
        ReferencedNote(
          store,
          books[note.notebookId]!,
          note,
          attachments[note.id] ?? const [],
        ),
    ]);
  }

  /// Keep the model index short even for large notebooks. The full text of
  /// every entry remains available via the existing paginated file lookup.
  Iterable<Map<String, Object?>> get noteMaterials sync* {
    final groups = <int, List<ReferencedNote>>{};
    for (final item in notes) {
      (groups[item.note.notebookId!] ??= []).add(item);
    }
    var budget = 120000;
    for (final group in groups.values) {
      final first = group.first;
      final body = StringBuffer(
        '笔记目录。可在资料库中按笔记名、文件名查找正文和附件。视频仅提供带时间点的静态画面，可按 文件名 分:秒 查询，无音轨。\n',
      );
      for (final item in group) {
        body.writeln('\n【${item.title}】');
        for (final file in item.attachments) {
          body.writeln(
            '${file.kind == 'video'
                ? '视频抽帧'
                : file.kind == 'image'
                ? '图片'
                : '附件'}：${file.name}',
          );
        }
        if (item.note.photoPath.isNotEmpty) body.writeln('照片');
        if (item.note.pdfPath.isNotEmpty) body.writeln('PDF');
        final text = item.text;
        if (text.length <= budget) {
          body.writeln(text);
          budget -= text.length;
        } else {
          body.writeln('正文见资料库「${item.title}.txt」');
        }
      }
      yield {
        'id': 'notes-${first.note.notebookId}',
        'name': group.length == 1
            ? '${first.book} / ${first.title}'
            : '${first.book}（${group.length} 篇笔记）',
        'kind': 'document',
        'text': body.toString(),
      };
    }
  }
}

class ReferencedNote {
  ReferencedNote(this.store, this.book, this.note, List<NoteAttachment> files)
    : attachments = visibleFiles(note, files);
  final LearningSpaceStore store;
  final Note note;
  final String book;
  final List<NoteAttachment> attachments;
  String get title =>
      DatabaseService.referenceNoteTitle(note.title, note.content);
  String get text => [
    if (note.bookName.isNotEmpty) '${note.bookName} ${note.bookPage}',
    note.content.replaceAll('\uFFFC', ''),
  ].join('\n').trim();

  /// Removed inline resources can still belong to undo history.
  static List<NoteAttachment> visibleFiles(
    Note note,
    List<NoteAttachment> files,
  ) {
    if (files.isEmpty) return const [];
    final paths = <String>{};
    for (final op in noteOperations(note.contentDelta)) {
      final insert = op['insert'];
      if (insert is Map) {
        final data = noteEmbed(insert).value;
        if (data is Map && data['relativePath'] is String) {
          paths.add(data['relativePath'] as String);
        }
      }
    }
    return files
        .where((f) => !f.isInline || paths.contains(f.relativePath))
        .toList();
  }

  Future<void> verify([NoteAttachment? file]) async {
    await store.checkAccount();
    final db = DatabaseService();
    final current = await db.getNoteById(note.id!);
    const changed = FormatException('笔记已更改或移除，请重新选择');
    if (current == null ||
        current.isDeleted != 0 ||
        current.notebookId != note.notebookId ||
        current.updatedAt != note.updatedAt ||
        current.content != note.content ||
        current.contentDelta != note.contentDelta ||
        current.photoPath != note.photoPath ||
        current.pdfPath != note.pdfPath) {
      throw changed;
    }
    if (file != null &&
        !(await db.queryNoteAttachments(note.id!)).any(
          (a) =>
              a.id == file.id &&
              a.relativePath == file.relativePath &&
              a.kind == file.kind &&
              a.name == file.name,
        )) {
      throw changed;
    }
    await store.checkAccount();
  }

  Future<File> mediaFile(NoteAttachment? file, {bool pdf = false}) async {
    await verify(file);
    if (file != null) {
      final result = await editorResourceFile(file.relativePath);
      if (result != null) return result;
    } else {
      final original = File(pdf ? note.pdfPath : note.photoPath);
      if (await original.exists()) {
        final path = await original.resolveSymbolicLinks();
        for (final root in [
          await getApplicationDocumentsDirectory(),
          await getApplicationSupportDirectory(),
        ]) {
          if (p.isWithin(await root.resolveSymbolicLinks(), path)) {
            return File(path);
          }
        }
      }
    }
    throw const FormatException('笔记附件缺失或不可访问');
  }
}
