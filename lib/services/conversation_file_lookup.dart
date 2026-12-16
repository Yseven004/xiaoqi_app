import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:file_picker/file_picker.dart';
import 'package:path/path.dart' as p;

import '../features/ai_study_annotation/data/ai_conversation_history.dart';
import '../features/capabilities/data/capability_cloud_sync.dart';
import '../models/home_chat_attachment.dart';
import '../models/chat_annotation.dart';
import '../models/note_attachment.dart';
import 'account_paths.dart';
import 'book_library_service.dart';
import 'composer_references.dart';
import 'home_chat_attachment_preparer.dart';
import 'learning_material_preparation.dart';
import 'learning_space_store.dart';
import 'note_video_frames.dart';
import 'reading_task_materials.dart';

String _reference(List<Object?> identity) =>
    'file_${sha256.convert(utf8.encode(jsonEncode(identity))).toString().substring(0, 32)}';

/// Search metadata only. The local path, original tool output and message body
/// are deliberately not part of the result delivered to the model.
class ConversationFile {
  /// An annotation may outlive a branch switch or a regenerated attachment.
  /// Only accept a live result in this visible conversation, never a namesake.
  static bool canSendAnnotations(
    AiConversationRecord? record,
    Iterable<ChatAnnotation> annotations,
  ) {
    for (final note in annotations) {
      final ref = note.fileRef;
      if (ref == null) continue;
      if (record == null || note.sourceHash == null) return false;
      final message = record.messages
          .where(
            (m) => m.id == note.messageId && !m.isDeletedMarker && !m.isUser,
          )
          .firstOrNull;
      if (message == null) return false;
      final matches = message.outputArtifacts.where(
        (item) =>
            item['internal'] != true &&
            item['task_id'] is String &&
            item['id'] is String &&
            resultId(
                  record.id,
                  message.id,
                  item['task_id'] as String,
                  item['id'] as String,
                ) ==
                ref,
      );
      if (matches.length != 1) return false;
      final hash = matches.single['sha256']?.toString().toLowerCase();
      if (hash != null && hash != note.sourceHash) return false;
    }
    return true;
  }

  static String resultId(
    String conversationId,
    String messageId,
    String task,
    String id,
  ) => _reference(['result', conversationId, messageId, task, id]);

  ConversationFile._(
    this.id,
    this.name,
    this.source, {
    this.attachment,
    this.artifact,
    this.material,
    this.date,
    this.selectedFile,
    this.note,
    this.resource,
    this.frameMs,
    this.notePart,
  });

  final String id, name, source;
  final DateTime? date;
  final HomeChatAttachment? attachment;
  final Map<String, Object?>? artifact;
  final LearningMaterial? material;
  final PlatformFile? selectedFile;
  final ReferencedNote? note;
  final NoteAttachment? resource;
  final int? frameMs;
  final String? notePart;

  factory ConversationFile.selected(String taskId, PlatformFile file) =>
      ConversationFile._(
        _reference(['selection', taskId, CapabilityCloudSync.newTaskId()]),
        file.name,
        '用户本次选择',
        selectedFile: file,
      );

  Map<String, Object?> get metadata => {
    'material_id': id,
    'name': name,
    'source': source,
    if (date != null) 'date': date!.toIso8601String(),
  };

  static Iterable<ConversationFile> matches({
    required Iterable<AiConversationRecord> conversations,
    required Iterable<LearningMaterial> materials,
    required String currentId,
    required String query,
  }) sync* {
    final needle = query.trim().toLowerCase();
    bool match(String name) => name.toLowerCase().contains(needle);
    for (final record in conversations) {
      final title = record.displayTitle;
      final source = record.id == currentId ? '当前对话' : '对话「$title」';
      final byTitle = match(title);
      // messages follows selectedChildren. Never enumerate the other branches.
      for (final message in record.messages.reversed) {
        if (message.isDeletedMarker) continue;
        if (message.isUser) {
          for (final item in message.attachments) {
            if (item.isAnnotationExplanation ||
                !(byTitle || match(item.name))) {
              continue;
            }
            yield ConversationFile._(
              _reference([
                'upload',
                record.id,
                message.id,
                item.id,
                item.contentHash,
              ]),
              item.name,
              '$source · 上传',
              attachment: item,
              date: message.createdAt,
            );
          }
        } else {
          for (final item in message.outputArtifacts) {
            final task = item['task_id'];
            final id = item['id'];
            final name = item['name'];
            if (item['internal'] == true ||
                task is! String ||
                task.isEmpty ||
                id is! String ||
                id.isEmpty ||
                name is! String ||
                name.isEmpty ||
                item['media_type'] == 'application/vnd.xiaoqi.mcp-app+json' ||
                !(byTitle || match(name) || match(message.text))) {
              continue;
            }
            yield ConversationFile._(
              ConversationFile.resultId(record.id, message.id, task, id),
              name,
              '$source · 生成',
              artifact: item,
              date: message.createdAt,
            );
          }
        }
      }
    }
    for (final item in materials) {
      if (item.unavailable || !match(item.title)) continue;
      yield ConversationFile._(
        _reference([
          'library',
          item.id,
          item.kind,
          item.location,
          item.readableText,
        ]),
        item.title,
        '资料库',
        material: item,
      );
    }
  }
}

/// One foreground turn. No persistent file index or second conversation state.
class ConversationFileLookup {
  ConversationFileLookup({
    required this.currentId,
    required this.taskId,
    required this.history,
    required this.books,
    required this.reading,
    required this.mime,
    required this.isCurrent,
    required this.pick,
    required this.authorization,
    this.notes = const [],
    CapabilityCloudSync? cloud,
  }) : _cloud = cloud ?? CapabilityCloudSync.instance;

  final String currentId, taskId, authorization;
  final List<ReferencedNote> notes;
  final _listedNotes = <String, ConversationFile>{};
  final _durations = <String, int>{};
  final AiConversationHistoryService history;
  final BookLibraryService books;
  final ReadingTaskMaterials reading;
  final String? Function(String) mime;
  final bool Function() isCurrent;
  final Future<List<PlatformFile>> Function() pick;
  final _selected = <String, ConversationFile>{};
  final _preparedIds = <String, String>{};
  bool _declined = false;
  final CapabilityCloudSync _cloud;

  void _check() {
    if (!isCurrent()) throw const FormatException('当前操作已取消');
  }

  // The server retains only file_<32 hex> across a snapshot. An optional
  // timestamp suffix lets this client reconstruct a frame without persisting
  // a second file index. The hash binds the time, task and exact note version.
  String _noteId(
    ReferencedNote item,
    String part,
    NoteAttachment? file,
    int? ms,
  ) {
    final id = _reference([
      'note',
      taskId,
      item.store.scope,
      item.note.notebookId,
      item.note.id,
      item.note.updatedAt,
      part,
      file?.id,
      file?.relativePath,
      ms,
    ]);
    if (ms == null) return id;
    return id.substring(0, id.length - 8) +
        (ms ~/ 1000).toRadixString(16).padLeft(8, '0');
  }

  Future<ConversationFile?> _recoverNoteFile(Object? id) async {
    if (notes.isEmpty ||
        id is! String ||
        !RegExp(r'^file_[0-9a-f]{32}$').hasMatch(id)) {
      return null;
    }
    final ms = int.parse(id.substring(id.length - 8), radix: 16) * 1000;
    await for (final file in _notebookFiles('', recovering: id, time: ms)) {
      if (file.id == id) return file;
    }
    return null;
  }

  Stream<ConversationFile> _notebookFiles(
    String query, {
    String? recovering,
    int? time,
  }) async* {
    final q = query.trim().toLowerCase();
    final videoQuery = NoteVideoFrames.parseQuery(q);
    for (final item in notes) {
      _check();
      final source = '${item.book} · ${item.title}';
      bool matches(String name, String needle) =>
          '$source $name'.toLowerCase().contains(needle);
      ConversationFile entry(
        String part,
        String name, {
        NoteAttachment? file,
        int? ms,
      }) => ConversationFile._(
        _noteId(item, part, file, ms),
        name,
        source,
        note: item,
        notePart: part,
        resource: file,
        frameMs: ms,
      );
      if (item.text.isNotEmpty &&
          (matches('${item.title}.txt', q) ||
              item.text.toLowerCase().contains(q))) {
        yield entry('text', '${item.title}.txt');
      }
      if (item.note.photoPath.isNotEmpty && matches('照片', q)) {
        yield entry(
          'photo',
          '${item.title}${p.extension(item.note.photoPath)}',
        );
      }
      if (item.note.pdfPath.isNotEmpty && matches('PDF', q)) {
        yield entry('pdf', '${item.title}.pdf');
      }
      for (final resource in item.attachments) {
        final name = p.basename(resource.name.replaceAll(r'\', '/'));
        if (resource.kind == 'video') {
          if (!matches('视频 $name', videoQuery.name)) continue;
          if (recovering != null &&
              _noteId(item, 'frame', resource, time) != recovering) {
            continue;
          }
          try {
            final duration = _durations[resource.relativePath] ??=
                await NoteVideoFrames.duration(await item.mediaFile(resource));
            _check();
            for (final ms in NoteVideoFrames.times(
              duration,
              time ?? videoQuery.time,
            )) {
              yield entry(
                'frame',
                '$name · 约${NoteVideoFrames.label(ms)}.jpg',
                file: resource,
                ms: ms,
              );
            }
          } on Object {
            _check();
            yield entry('unavailable', '$name（画面暂不可用）', file: resource);
          }
        } else if (matches(
          '${resource.kind == 'image' ? '图片' : '附件'} $name',
          q,
        )) {
          yield entry('file', name, file: resource);
        }
      }
    }
  }

  Future<Iterable<ConversationFile>> _directory(String query) async {
    final conversations = await history.list(allBooks: true);
    _check();
    conversations.sort((a, b) {
      if (a.id == b.id) return 0;
      if (a.id == currentId) return -1;
      if (b.id == currentId) return 1;
      return b.updatedAt.compareTo(a.updatedAt);
    });
    final store = await LearningSpaceStore.open();
    final materials = await store.materials(linkedOnly: true);
    _check();
    return ConversationFile.matches(
      conversations: conversations,
      materials: materials,
      currentId: currentId,
      query: query,
    );
  }

  Future<Map<String, Object?>> handle(Map request) async {
    final id = request['material_id'];
    try {
      _check();
      switch (request['action']) {
        case 'library':
          final offset = request['offset'] as int? ?? 0;
          final query = request['query'] as String? ?? '';
          final page = <ConversationFile>[];
          var skip = offset;
          await for (final file in _notebookFiles(query)) {
            if (skip > 0) {
              skip--;
              continue;
            }
            page.add(file);
            if (page.length == 13) break;
          }
          if (page.length < 13) {
            page.addAll(
              (await _directory(query)).skip(skip).take(13 - page.length),
            );
          }
          for (final file in page.take(12)) {
            if (file.note != null) _listedNotes[file.id] = file;
          }
          _check();
          return {
            'ok': true,
            'scope': 'library',
            'files': [for (final file in page.take(12)) file.metadata],
            if (page.length > 12) 'next_offset': offset + 12,
          };
        case 'device':
          if (!_declined && _selected.isEmpty) {
            final picked = await pick();
            _check();
            for (final attachment in picked) {
              final file = ConversationFile.selected(taskId, attachment);
              _selected[file.id] = file;
            }
            _declined = picked.isEmpty;
          }
          return {
            'ok': !_declined,
            'scope': 'device',
            if (_declined) 'status': 'cancelled',
            'files': [for (final file in _selected.values) file.metadata],
          };
        case 'read':
          final file =
              _selected[id] ??
              _listedNotes[id] ??
              await _recoverNoteFile(id) ??
              (await _directory('')).where((f) => f.id == id).firstOrNull;
          if (file == null) throw const FormatException('文件已移除、分支已切换或本次选择已失效');
          await file.note?.verify(file.resource);
          _check();
          final result = await _resolve(file);
          _check();
          await file.note?.verify(file.resource);
          if (file.note == null &&
              !_selected.containsKey(id) &&
              !(await _directory('')).any((f) => f.id == id)) {
            throw const FormatException('文件已移除或已切换版本');
          }
          _check();
          return {'ok': true, 'material_id': id, 'name': file.name, ...result};
        default:
          throw const FormatException('不支持的文件操作');
      }
    } on FormatException catch (error) {
      return {'ok': false, 'material_id': id, 'error': error.message};
    } on Object {
      return {'ok': false, 'material_id': id, 'error': '文件暂时无法读取，请稍后重试'};
    }
  }

  Future<Map<String, Object?>> _resolve(ConversationFile file) async {
    // A second page of the same upload must not reopen a one-shot picker URI.
    if (_preparedIds[file.id] case final attachmentId?) {
      return {'attachment_id': attachmentId};
    }
    if (file.note case final note?) {
      final part = file.notePart;
      if (part == 'unavailable') {
        throw const FormatException('本机暂时无法提取视频画面，原片未上传');
      }
      final ext = p.extension(file.name).toLowerCase();
      final format = ext.isEmpty ? null : mime(ext.substring(1));
      if (format == null || part != 'frame' && file.resource?.kind == 'video') {
        throw const FormatException('此笔记附件格式暂不支持');
      }
      final temp = await (await getTemporaryDirectory()).createTemp('pi-note-');
      try {
        final local = File(p.join(temp.path, 'source$ext'));
        if (part == 'text') {
          await local.writeAsString(note.text);
        } else {
          final original = await note.mediaFile(
            file.resource,
            pdf: part == 'pdf',
          );
          _check();
          if (part == 'frame') {
            await local.writeAsBytes(
              await NoteVideoFrames.jpeg(original, file.frameMs!),
            );
          } else {
            if (await original.length() > 50 * 1024 * 1024) {
              throw const FormatException('笔记附件超过 50 MB');
            }
            await original.copy(local.path);
          }
        }
        await note.verify(file.resource);
        return await _prepare(
          file.id,
          HomeChatAttachment(
            id: file.id,
            name: file.name,
            path: local.path,
            mimeType: format,
            byteLength: await local.length(),
            source: 'file',
          ),
        );
      } finally {
        await temp.delete(recursive: true);
      }
    }
    if (file.material case final item?) {
      final store = await LearningSpaceStore.open();
      if (item.bookId case final bookId?) {
        final result = await reading.prepare(
          library: books,
          bookId: bookId,
          allowLegacyConversion: false,
          isCancelled: () => !isCurrent(),
        );
        if (result.materials.length != 1 ||
            result.materials.single['reading_book_id'] == null) {
          throw const FormatException('书籍正文未授权、未就绪或版本不明确，请在资料库确认');
        }
        return {'reading_book_id': result.materials.single['reading_book_id']};
      }
      if (!item.hasReadyAttachment) {
        await LearningMaterialPreparation.instance.ensurePrepared(store, item);
      }
      final ready = await store.material(item.id);
      if (ready == null || !ready.hasReadyAttachment) {
        throw const FormatException('资料正文已过期或尚未准备好');
      }
      return {'attachment_id': ready.attachmentId};
    }
    if (file.artifact != null || file.selectedFile != null) {
      final selected = file.selectedFile;
      final artifact = file.artifact;
      final extension = p.extension(file.name).toLowerCase();
      final format = extension.isEmpty ? null : mime(extension.substring(1));
      if (artifact != null) {
        final task = artifact['task_id'] as String,
            id = artifact['id'] as String;
        final type = artifact['media_type']?.toString() ?? '';
        if (type.startsWith('text/') ||
            type == 'application/json' ||
            file.name.endsWith('.json')) {
          return {'artifact_id': '$task/$id'};
        }
      }
      const limit = 50 * 1024 * 1024;
      if (format == null || (artifact?['size'] as num? ?? 0) > limit) {
        throw const FormatException('该文件超过 50 MB 或格式暂不支持');
      }
      _check();
      final temp = await (await getTemporaryDirectory()).createTemp('pi-read-');
      try {
        final local = File(p.join(temp.path, 'source$extension'));
        if (selected != null) {
          // Android content providers may return a URI with no filesystem path.
          var count = 0;
          final sink = local.openWrite();
          try {
            await sink.addStream(
              selected.readAsByteStream().map((part) {
                _check();
                count += part.length;
                if (count > limit) throw const FormatException('所选文件超过 50 MB');
                return part;
              }),
            );
          } finally {
            await sink.close();
          }
        } else {
          final bytes = await _cloud.downloadTaskArtifact(
            artifact!['task_id'] as String,
            artifact['id'] as String,
            expectedAuthorization: authorization,
          );
          if (artifact['sha256'] != null &&
              sha256.convert(bytes).toString() != artifact['sha256']) {
            throw const FormatException('文件版本校验失败');
          }
          await local.writeAsBytes(bytes);
        }
        return await _prepare(
          file.id,
          HomeChatAttachment(
            id: file.id,
            name: file.name,
            path: local.path,
            mimeType: format,
            byteLength: await local.length(),
            source: selected == null ? 'artifact' : 'file',
          ),
        );
      } finally {
        await temp.delete(recursive: true);
      }
    }
    final attachment = file.attachment!;
    if (attachment.remoteAttachmentId != null &&
        attachment.preparationExpiresAt?.isAfter(DateTime.now()) == true) {
      return {'attachment_id': attachment.remoteAttachmentId};
    }
    final root = await (await getApplicationSupportDirectory())
        .resolveSymbolicLinks();
    if (!attachment.exists ||
        !p.isWithin(root, await File(attachment.path).resolveSymbolicLinks())) {
      throw const FormatException('附件已过期或不可访问，请重新选择');
    }
    return _prepare(file.id, attachment);
  }

  Future<Map<String, Object?>> _prepare(
    String id,
    HomeChatAttachment attachment,
  ) async {
    _check();
    final preparer = HomeChatAttachmentPreparer(cloud: _cloud);
    try {
      final ready = await preparer.prepare(
        attachment,
        expectedAuthorization: authorization,
        isCancelled: () => !isCurrent(),
      );
      if (ready.remoteAttachmentId == null) {
        throw const FormatException('附件尚未就绪');
      }
      _check();
      _preparedIds[id] = ready.remoteAttachmentId!;
      return {'attachment_id': ready.remoteAttachmentId};
    } finally {
      preparer.dispose();
    }
  }
}
