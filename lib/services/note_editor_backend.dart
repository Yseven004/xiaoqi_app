import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_quill/quill_delta.dart';
import 'package:path/path.dart' as p;
import 'account_paths.dart';

import '../features/capabilities/data/capability_cloud_sync.dart';
import '../models/note.dart';
import '../models/note_attachment.dart';
import '../models/note_editor_document.dart';
import 'database_service.dart';
import 'learning_space_store.dart';
import 'note_editor_visual_artifact.dart';

export '../models/note_editor_document.dart';
export 'database_service.dart'
    show NoteEditorStore, NoteBodyVersion, EditorReceipt;
export 'note_editor_pdf.dart' show exportNotePdf;
export 'note_editor_generation.dart'
    show NoteGenerationService, generationBlock;
export 'note_editor_visual_artifact.dart'
    show NoteVisualArtifact, openNoteVisualization;

class NoteEditorSession {
  NoteEditorSession._(
    this.draftKey,
    this.note,
    this.autoNotebookBookId,
    this.taskId,
    this.attachments,
  );
  final String draftKey;
  final int? autoNotebookBookId, taskId;
  Note note;
  final List<NoteAttachment> attachments;
  final _db = DatabaseService();
  final _staged = <String, NoteAttachment>{};
  final _annotationEdits = <NoteAnnotationEdit>[];
  Future<EditorReceipt>? _pending;
  int _queued = 0;
  int ackSeq = 0;
  bool _closed = false;
  final _accountRevision =
      CapabilityCloudSync.instance.emailSessionRevision.value;
  void _checkSession() {
    if (_closed ||
        _accountRevision !=
            CapabilityCloudSync.instance.emailSessionRevision.value) {
      throw StateError('编辑会话已关闭或账号已变更');
    }
  }

  String get baseRevision => note.updatedAt;
  bool get readOnly {
    try {
      noteOperations(note.contentDelta, note.content);
      return false;
    } on FormatException {
      return true;
    }
  }

  List<NoteOp> get delta => noteOperations(note.contentDelta, note.content);

  static Future<NoteEditorSession> openEditor({
    int? noteId,
    int? notebookId,
    int? taskId,
    int? bookId,
    String? draftKey,
  }) async {
    if ([noteId, notebookId, bookId].whereType<int>().length > 1) {
      throw ArgumentError('选择一个笔记或目标笔记本');
    }
    final key = draftKey ?? CapabilityCloudSync.newTaskId();
    final db = DatabaseService();
    final time = DateTime.now().toIso8601String();
    return db.editorTransaction((tx, scope) async {
      final receipts = await tx.query(
        'note_editor_drafts',
        where: 'draft_key=?',
        whereArgs: [key],
      );
      final id = receipts.firstOrNull?['note_id'] as int? ?? noteId;
      if (noteId != null && id != noteId) throw StateError('草稿不属于该笔记');
      final note = id == null
          ? Note(
              type: 'text',
              notebookId: notebookId,
              createdAt: time,
              updatedAt: time,
            )
          : await db.editorNote(tx, id, scope);
      final resources = id == null
          ? <NoteAttachment>[]
          : (await tx.query(
              'note_attachments',
              where: 'note_id=?',
              whereArgs: [id],
              orderBy: 'position,id',
            )).map(NoteAttachment.fromMap).toList();
      final session = NoteEditorSession._(key, note, bookId, taskId, resources);
      session.ackSeq = receipts.firstOrNull?['ack_seq'] as int? ?? 0;
      session._queued = session.ackSeq;
      return session;
    });
  }

  /// Retain the real edit offsets until the full document is durably saved.
  void recordDocumentChange(Delta before, Delta change) {
    if (change.operations.every((op) => op.isRetain)) return;
    final textChange = Delta();
    for (final op in change.operations) {
      if (op.isInsert) {
        textChange.insert(op.data is String ? op.data : '\uFFFC');
      } else if (op.isDelete) {
        textChange.delete(op.length!);
      } else {
        textChange.retain(op.length!);
      }
    }
    _annotationEdits.add(
      NoteAnnotationEdit(noteSelectionText(before.toJson()), textChange),
    );
  }

  /// Pass the complete local document, including IME and active table edits.
  Future<EditorReceipt> saveDraft({
    required int editSeq,
    required String title,
    required List<NoteOp> delta,
    String? paperJson,
  }) {
    _checkSession();
    if (readOnly) throw StateError('富文本需要修复');
    if (editSeq < _queued || editSeq < 1) throw StateError('保存序号已过期');
    final encoded = jsonEncode(delta);
    final previous = _pending;
    final previousInput = _lastQueuedInput;
    final submittedBase = note;
    final submittedAnnotationEdits = _annotationEdits.toSet();
    _queued = editSeq;
    _lastQueuedInput = encoded;
    final future = () async {
      String data = encoded;
      if (previous != null) {
        EditorReceipt? prior;
        try {
          prior = await previous;
        } catch (_) {
          /* A later full input can retry. */
        }
        if (prior != null &&
            identical(submittedBase, note) == false &&
            previousInput != null &&
            prior.note.contentDelta.isNotEmpty &&
            previousInput != prior.note.contentDelta) {
          // Reapply the user's changes over a concurrently appended learning note.
          final before = Delta.fromJson(noteOperations(previousInput));
          final confirmed = Delta.fromJson(
            noteOperations(prior.note.contentDelta),
          );
          final edited = Delta.fromJson(noteOperations(encoded));
          final concurrent = before.diff(confirmed);
          data = jsonEncode(
            confirmed
                .compose(concurrent.transform(before.diff(edited), true))
                .toJson(),
          );
        }
      }
      final ops = noteOperations(data);
      final paths = editorResourcePaths(ops);
      final staged = [for (final path in paths) ?_staged[path]];
      _checkSession();
      final receipt = await _db.saveEditorChange(
        draftKey: draftKey,
        editSeq: editSeq,
        base: note,
        title: title,
        delta: data,
        paperJson: paperJson,
        bookId: autoNotebookBookId,
        taskId: taskId,
        attachments: staged,
        annotationEdits: _annotationEdits
            .where(submittedAnnotationEdits.contains)
            .toList(),
      );
      _annotationEdits.removeWhere(submittedAnnotationEdits.contains);
      for (final a in staged) {
        _staged.remove(a.relativePath);
        attachments.add(a.copyWith(noteId: receipt.note.id));
      }
      note = receipt.note;
      ackSeq = receipt.ackSeq;
      return receipt;
    }();
    _pending = future;
    return future;
  }

  String? _lastQueuedInput;

  Future<EditorReceipt> flush({
    required int throughSeq,
    bool clearedDraft = false,
  }) async {
    _checkSession();
    final pending = _pending;
    EditorReceipt receipt = (note: note, ackSeq: ackSeq);
    if (pending != null) {
      try {
        receipt = await pending;
      } catch (_) {
        // A newer empty edit supersedes the failed save. Do not replay it
        // on close or advance the revision used by recycleClearedDraft.
        if (!clearedDraft || throughSeq > ackSeq || !identical(_pending, pending)) {
          rethrow;
        }
        _checkSession();
        _pending = null;
        _lastQueuedInput = null;
        _queued = ackSeq;
      }
    }
    if (receipt.ackSeq < throughSeq) throw StateError('请先提交最后一次编辑');
    return receipt;
  }

  /// The empty edit stays local until exit. Keep the last non-empty snapshot
  /// in the recycle bin and refuse to remove a concurrent writer's revision.
  Future<void> recycleClearedDraft() async {
    _checkSession();
    await _db.softDelete(note.id!, expectedRevision: baseRevision);
  }

  Future<NoteVisualArtifact> readVisualization(String relativePath) async {
    final file = await readAttachment(relativePath);
    if (file == null || await file.length() > NoteVisualArtifact.maxBytes) {
      throw const FormatException('可视化资源缺失或过大');
    }
    return NoteVisualArtifact.parse(await file.readAsBytes());
  }

  Future<File?> readAttachment(String relativePath) async {
    _checkSession();
    if (_staged.containsKey(relativePath)) {
      return editorResourceFile(relativePath);
    }
    if (note.id == null) return null;
    final allowed = await _db.editorTransaction((tx, scope) async {
      await _db.editorNote(tx, note.id!, scope);
      return (await tx.query(
        'note_attachments',
        columns: ['id'],
        where: 'note_id=? AND relative_path=?',
        whereArgs: [note.id, relativePath],
        limit: 1,
      )).isNotEmpty;
    });
    _checkSession();
    return allowed ? editorResourceFile(relativePath) : null;
  }

  Future<NoteAttachment> importAttachment(
    File file, {
    required String name,
    required String kind,
    String? mimeType,
  }) async {
    _checkSession();
    if (readOnly) throw StateError('笔记不可编辑');
    final a = await stageEditorFile(
      file,
      name: name,
      kind: kind,
      mimeType: mimeType,
    );
    if (_closed ||
        _accountRevision !=
            CapabilityCloudSync.instance.emailSessionRevision.value) {
      await discardStagedEditorFile(a);
      throw StateError('笔记已关闭');
    }
    _staged[a.relativePath] = a;
    return a;
  }

  Future<NoteAttachment> importMaterial(
    int materialId, {
    required String kind,
    String? mimeType,
  }) async {
    final store = await LearningSpaceStore.open();
    final material = await store.material(materialId);
    if (material == null || material.kind != 'file' || material.unavailable) {
      throw StateError('资料文件不可用');
    }
    final imported = await importAttachment(
      File(material.location),
      name: material.title,
      kind: kind,
      mimeType: mimeType,
    );
    try {
      await store.checkAccount();
      return imported;
    } catch (_) {
      _staged.remove(imported.relativePath);
      await discardStagedEditorFile(imported);
      rethrow;
    }
  }

  Future<Note> insertPageLink({
    required int offset,
    required int throughSeq,
    int? targetId,
    String title = '未命名笔记',
  }) async {
    _checkSession();
    await flush(throughSeq: throughSeq);
    final result = await _db.insertPageLink(
      note.id,
      baseRevision: baseRevision,
      offset: offset,
      targetId: targetId,
      title: title,
      newDraftKey: draftKey,
      notebookId: note.notebookId,
      bookId: autoNotebookBookId,
      taskId: taskId,
      ackSeq: ackSeq,
    );
    note = result.parent;
    _pending = null;
    _lastQueuedInput = null;
    return result.target;
  }

  Future<Note> restoreVersion(int versionId, {required int throughSeq}) async {
    await flush(throughSeq: throughSeq);
    final restored = await _db.restoreNoteBodyVersion(
      note.id!,
      versionId,
      currentUpdatedAt: baseRevision,
    );
    acceptDocument(restored);
    return restored;
  }

  /// Accept the authoritative result of a flushed page link, generation or restore.
  void acceptDocument(Note saved) {
    if (saved.id == null || note.id != saved.id) throw StateError('笔记身份已改变');
    note = saved;
    _pending = null;
    _lastQueuedInput = null;
  }

  /// Recover an unsaved conflict into an independent note, preserving file ownership.
  Future<NoteEditorSession> saveAsCopy({
    String? paperJson,
    required String title,
    required List<NoteOp> delta,
  }) async {
    _checkSession();
    final copy = await openEditor(notebookId: note.notebookId);
    copy.note = Note(
      type: 'text',
      notebookId: note.notebookId,
      privateAccountScope: note.privateAccountScope,
      createdAt: copy.note.createdAt,
      updatedAt: copy.note.updatedAt,
    );
    final owned = {
      for (final a in [...attachments, ..._staged.values]) a.relativePath: a,
    };
    if (note.id != null) {
      for (final a in await _db.queryNoteAttachments(note.id!)) {
        owned[a.relativePath] = a;
      }
    }
    final ops = noteOperations(jsonEncode(delta));
    final replacements = <String, NoteAttachment>{};
    try {
      for (final op in ops) {
        final insert = op['insert'];
        if (insert is! Map) continue;
        final block = noteEmbed(insert);
        final value = block.value;
        if (value is! Map || value['relativePath'] is! String) continue;
        final path = value['relativePath'] as String;
        final old = owned[path], file = await readAttachment(path);
        if (old == null || file == null) throw StateError('附件缺失，无法另存完整副本');
        final a = replacements[path] ??= await copy.importAttachment(
          file,
          name: old.name,
          kind: old.kind,
          mimeType: old.mimeType,
        );
        final encoded = jsonEncode({...value, 'relativePath': a.relativePath});
        op['insert'] = insert.containsKey('custom')
            ? {
                'custom': jsonEncode({block.key: encoded}),
              }
            : {block.key: encoded};
      }
      _checkSession();
      await copy.saveDraft(editSeq: 1, title: title, delta: ops, paperJson:paperJson??note.paperJson);
      if (copy.note.id == null) throw StateError('空白笔记无需另存');
      return copy;
    } catch (_) {
      for (final a in copy._staged.values) {
        await discardStagedEditorFile(a);
      }
      rethrow;
    }
  }

  Future<void> close() async {
    if (_pending != null) await flush(throughSeq: _queued);
    await discardUnsubmitted();
  }

  /// Explicitly abandon a failed or unsent draft after the user chooses to discard it.
  Future<void> discardUnsubmitted() async {
    _closed = true;
    try {
      await _pending;
    } catch (_) {
      /* Already committed snapshots remain durable. */
    }
    for (final item in _staged.values) {
      await discardStagedEditorFile(item);
    }
    _staged.clear();
  }
}

Set<String> editorResourcePaths(List<NoteOp> document) => {
  for (final op in document)
    if (op['insert'] case final Map embed)
      if (noteEmbed(embed).value case final Map value)
        if (value['relativePath'] case final String path) path,
};

NoteOp attachmentBlock(
  NoteAttachment a, {
  String? blockId,
  int? blockRevision,
}) => {
  'insert': {
    'custom': jsonEncode({
      'note_attachment': jsonEncode({
        'name': a.name,
        'kind': a.kind,
        'relativePath': a.relativePath,
        'mimeType': a.mimeType,
        'blockId': ?blockId,
        'blockRevision': ?blockRevision,
      }),
    }),
  },
};

Future<NoteAttachment> stageEditorFile(
  File file, {
  required String name,
  required String kind,
  String? mimeType,
}) async {
  if (!const {
    'image',
    'audio',
    'video',
    'file',
    'visualization',
  }.contains(kind)) {
    throw ArgumentError.value(kind);
  }
  final root = await getApplicationDocumentsDirectory();
  final folder = Directory(p.join(root.path, 'note_attachments'));
  await folder.create(recursive: true);
  final staging = await folder.createTemp('editor_');
  try {
    final ext = p.extension(name).toLowerCase();
    final suffix = RegExp(r'^\.[a-z0-9]{1,10}$').hasMatch(ext) ? ext : '';
    final dest = await file.copy(p.join(staging.path, 'resource$suffix'));
    if (await dest.length() == 0 ||
        await dest.length() != await file.length()) {
      throw const FormatException('附件复制不完整');
    }
    return NoteAttachment(
      name: p.basename(name.replaceAll(r'\', '/')),
      relativePath: p.relative(dest.path, from: root.path),
      kind: kind,
      mimeType: mimeType,
      isInline: true,
      position: 0,
      createdAt: DateTime.now().toIso8601String(),
    );
  } catch (_) {
    await staging.delete(recursive: true);
    rethrow;
  }
}

Future<File?> editorResourceFile(String relativePath) async {
  final docs = await getApplicationDocumentsDirectory();
  final root = Directory(p.join(docs.path, 'note_attachments'));
  final target = File(p.join(docs.path, relativePath));
  if (p.isAbsolute(relativePath) ||
      !p.isWithin(root.path, p.normalize(target.path)) ||
      !await target.exists()) {
    return null;
  }
  final resolved = await target.resolveSymbolicLinks();
  if (!p.isWithin(await root.resolveSymbolicLinks(), resolved)) return null;
  return File(resolved);
}

/// Only called with an attachment freshly created by stageEditorFile.
Future<void> discardStagedEditorFile(NoteAttachment resource) async {
  final file = await editorResourceFile(resource.relativePath);
  if (file == null) return;
  await file.delete();
  if (await file.parent.list().isEmpty) await file.parent.delete();
}
