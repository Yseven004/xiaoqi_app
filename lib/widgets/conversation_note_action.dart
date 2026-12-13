import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

import '../features/capabilities/data/capability_cloud_sync.dart';
import '../models/home_chat_attachment.dart';
import '../services/database_service.dart';
import '../services/note_editor_backend.dart'
    show stageEditorFile, discardStagedEditorFile, generationBlock;
import '../services/note_editor_visual_artifact.dart';
import 'conversation_note_confirmation.dart';
import 'conversation_note_visual.dart';

Future<Map<String, dynamic>> runConversationNoteAction({
  required BuildContext context,
  required Map<dynamic, dynamic> interrupt,
  required CapabilityCloudSync cloud,
  required String authorization,
  required String conversationId,
  required String operationId,
  required int? learningTaskId,
  required String userText,
  required bool Function() isCurrent,
  required Iterable<HomeChatAttachment> chatAttachments,
}) async {
  final scope = await DatabaseService.currentPrivateNoteScope();
  if (scope == null || scope == 'local' || !isCurrent()) {
    return {'ok': false, 'error': '当前账号无法执行笔记操作'};
  }
  final operation = interrupt['operation'];
  if (operation is! Map || operation['action'] is! String) {
    return {'ok': false, 'error': '笔记操作无效'};
  }
  final request = Map<String, dynamic>.from(operation)
    ..['operation_id'] = operationId;
  final originalRequest = Map<String, dynamic>.from(request);
  final action = request['action'] as String;
  final service = ConversationNotesService();
  bool pickedNotebook = false;
  final staged = <ConversationNoteMedia>[];
  var keepFiles = false;
  final explicitlyRequested = RegExp(
    r'记一下|记录一下|记下来|帮我记|记入|记到|写进|写入|记笔记',
  ).hasMatch(userText);
  Future<Map<String, dynamic>> run(
    Map<String, dynamic> input, {
    ConversationNoteConfirmation? confirmation,
  }) async {
    if (!isCurrent()) throw StateError('笔记操作已取消');
    return service.run(
      input,
      conversationId: conversationId,
      expectedAccountScope: scope,
      learningTaskId: learningTaskId,
      explicitRequest: explicitlyRequested,
      pickedNotebook: pickedNotebook,
      confirmation: confirmation,
      attachments: staged,
      originalRequest: identical(input, request) ? originalRequest : null,
    );
  }

  final asset = interrupt['artifact'] is Map
      ? Map<String, dynamic>.from(interrupt['artifact'] as Map)
      : null;
  final localId = interrupt['attachment_id'];
  final localAttachment = localId is String
      ? chatAttachments.where((item) => item.id == localId).firstOrNull
      : null;
  if (localId != null && localAttachment == null) {
    return {'ok': false, 'error': '本机没有该附件，请在聊天里重新添加'};
  }
  final assetName = localAttachment?.name ?? asset?['name']?.toString() ?? '附件';
  final assetMime =
      localAttachment?.mimeType ?? asset?['media_type']?.toString();
  final visualFile =
      asset != null && assetName.split('/').last == 'visualization.json';
  if (action == 'attach' && asset != null && request['table_rows'] != null) {
    return {'ok': false, 'error': '请分别确认并插入每份成品'};
  }
  Future<Uint8List> download(int limit) async {
    if (localAttachment != null) {
      final file = File(localAttachment.path);
      if (!await file.exists()) {
        throw const FormatException('本机没有该附件，请在聊天里重新添加');
      }
      final size = await file.length();
      if (size == 0 || size > limit || !isCurrent()) {
        throw const FormatException('附件不可用或文件过大');
      }
      final bytes = await file.readAsBytes();
      if (!isCurrent() || bytes.length != size) {
        throw const FormatException('附件已变化，请重新选择');
      }
      return bytes;
    }
    final id = asset?['id'];
    final task = asset?['task_id'];
    final length = asset?['size_bytes'];
    if (id is! String || task is! String || (length is num && length > limit)) {
      throw const FormatException('聊天产物不可用或文件过大');
    }
    final bytes = await cloud.downloadTaskArtifact(
      task,
      id,
      expectedAuthorization: authorization,
    );
    if (!isCurrent()) throw StateError('笔记操作已取消');
    if (bytes.isEmpty || bytes.length > limit) {
      throw const FormatException('聊天产物不可用或文件过大');
    }
    return bytes;
  }

  try {
    if (action == 'set_cover') {
      if (!RegExp(r'封面').hasMatch(userText) ||
          !RegExp(
            r'用.+(?:作|当|做).{0,14}封面|设.{0,12}封面|换.{0,12}封面|替换.{0,12}封面',
          ).hasMatch(userText) ||
          RegExp(r'不要|不用|别|暂不|取消|先不|不能|能否|可以吗|如果').hasMatch(userText)) {
        return {'ok': false, 'error': '请在聊天里明确选择要用作封面的图片'};
      }
      final list = await run({'action': 'notebooks'});
      final notebooks = (list['notebooks'] as List).whereType<Map>();
      final taskNotebook = list['task_notebook_id'];
      final selectedName = request['notebook'];
      final referringToTask = RegExp(r'这(个|本)笔记本|当前笔记本').hasMatch(userText);
      final matches = selectedName == null && referringToTask
          ? notebooks.where(
              (item) => taskNotebook != null && item['id'] == taskNotebook,
            )
          : notebooks.where((item) => item['name'] == selectedName);
      if (matches.length != 1) {
        return {'ok': false, 'error': '请明确指定要更换封面的笔记本'};
      }
      final bytes = await download(16 * 1024 * 1024);
      if (scope != await DatabaseService.currentPrivateNoteScope() ||
          !isCurrent()) {
        throw StateError('账号已切换');
      }
      final notebook = await DatabaseService().setNotebookCover(
        notebookId: matches.single['id'] as int,
        imageBytes: bytes,
      );
      return {'ok': true, 'notebook': notebook.name, 'status': 'saved'};
    }

    try {
      return await run(request);
    } on ConversationNoteConfirmationRequired catch (confirmation) {
      if (!isCurrent() || !context.mounted) return {'status': 'cancelled'};
      final target = confirmation.target;
      final creating = action == 'create' || action == 'merge';
      final table = request['table_rows'];
      final notebooks = <String, String>{};
      String? destination;
      if (creating) {
        final available = await run({'action': 'notebooks'});
        for (final item in (available['notebooks'] as List).whereType<Map>()) {
          notebooks[item['id'].toString()] = item['name'].toString();
        }
        final notebookId = target['notebook_id'] ?? request['notebook_id'];
        final name = target['notebook_name'] ?? available['task_title'];
        if (notebookId != null) destination = notebookId.toString();
        if (target['choose_notebook'] == true && notebooks.isEmpty) {
          notebooks['task'] = '新建任务同名笔记本';
        }
        if (destination == null &&
            name is String &&
            target['choose_notebook'] != true) {
          if (target['creates_task_notebook'] == true) {
            notebooks['task'] = '$name（将新建）';
            destination = 'task';
          } else {
            destination = notebooks.entries
                .where((entry) => entry.value == name)
                .firstOrNull
                ?.key;
          }
        }
      }
      Uint8List? bytes;
      NoteVisualArtifact? visual;
      Widget? preview;
      if (action == 'attach' && (asset != null || localAttachment != null)) {
        bytes = await download(
          visualFile ? NoteVisualArtifact.maxBytes : 32 * 1024 * 1024,
        );
        if (visualFile) {
          visual = NoteVisualArtifact.parse(bytes);
          preview = ConversationNoteVisual(artifact: visual);
        } else if (assetMime?.startsWith('image/') == true) {
          preview = Image.memory(bytes, height: 220, fit: BoxFit.contain);
        }
      }
      if (action == 'attach' && table != null) {
        if (table is! List ||
            table.isEmpty ||
            table.length > 50 ||
            table.first is! List ||
            (table.first as List).isEmpty ||
            (table.first as List).length > 20) {
          throw const FormatException('表格大小无效');
        }
        final columns = (table.first as List).length;
        final previewRows = <List<String>>[];
        for (final row in table) {
          if (row is! List ||
              row.length != columns ||
              row.any((value) => value is! String || value.length > 2000)) {
            throw const FormatException('表格行列或单元格无效');
          }
          previewRows.add(row.cast<String>());
        }
        preview = SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: DataTable(
            columns: [
              for (final cell in previewRows.first)
                DataColumn(label: Text(cell)),
            ],
            rows: [
              for (final row in previewRows.skip(1))
                DataRow(cells: [for (final cell in row) DataCell(Text(cell))]),
            ],
          ),
        );
      }
      if (!isCurrent() || !context.mounted) return {'status': 'cancelled'};
      final targetTitle =
          target['title']?.toString() ?? request['title']?.toString();
      final answer = await confirmConversationNote(
        context,
        heading: switch (action) {
          'create' => '新建笔记',
          'merge' => '合并笔记',
          'attach' => '插入笔记',
          _ => '继续记录到笔记',
        },
        detail: [
          if (!creating && targetTitle != null) targetTitle,
          if (action == 'attach' && (asset != null || localAttachment != null))
            assetName,
          if (request['after_text'] case final String anchor
              when action == 'attach')
            '放在「$anchor」所在段落后',
          if (target['sources'] case final List sources)
            ...sources.whereType<Map>().map(
              (source) => source['title'].toString(),
            ),
        ].join('\n'),
        title: creating ? targetTitle ?? '' : null,
        initialNotebook: notebooks.containsKey(destination)
            ? destination
            : null,
        notebooks: notebooks,
        merge: action == 'merge',
        dismissLabel: const {'create', 'append', 'replace'}.contains(action)
            ? '这次不记'
            : '暂不',
        preview: preview,
      );
      if (!isCurrent()) return {'status': 'cancelled'};
      if (answer?['approved'] != true) {
        if (action != 'create' && action != 'append' && action != 'replace') {
          return {'status': 'cancelled'};
        }
        return await run(
          request,
          confirmation: ConversationNoteConfirmation.skip,
        );
      }
      if (creating) {
        request['title'] = answer!['title'];
        pickedNotebook = answer['picked'] == true;
        final value = int.tryParse(answer['notebook']?.toString() ?? '');
        if (value != null) {
          request['notebook_id'] = value;
        } else if (answer['notebook'] == 'task') {
          request.remove('notebook_id');
        }
        if (action == 'merge') {
          request['source_disposition'] = answer['source_disposition'];
        }
      }
      if (bytes != null) {
        final tempRoot = await getTemporaryDirectory();
        final holding = await tempRoot.createTemp('note_asset_');
        final source = File('${holding.path}${Platform.pathSeparator}asset');
        try {
          await source.writeAsBytes(bytes, flush: true);
          final kind = visual != null
              ? 'visualization'
              : switch (assetMime?.split('/').first) {
                  'image' => 'image',
                  'video' => 'video',
                  'audio' => 'audio',
                  _ => 'file',
                };
          final media = await stageEditorFile(
            source,
            name: assetName,
            kind: kind,
            mimeType: assetMime,
          );
          staged.add(
            ConversationNoteMedia(
              attachment: media,
              block: visual == null
                  ? null
                  : generationBlock(
                      operationId,
                      0,
                      relativePath: media.relativePath,
                      title: visual.title,
                      summary: visual.summary,
                    ),
            ),
          );
        } finally {
          if (await source.exists()) await source.delete();
          await holding.delete();
        }
      }
      final result = await run(
        request,
        confirmation: ConversationNoteConfirmation.allow,
      );
      keepFiles = result['status'] == 'saved' && result['replayed'] != true;
      return result;
    }
  } on FormatException catch (error) {
    return {'ok': false, 'error': error.message};
  } on StateError catch (error) {
    return {'ok': false, 'error': error.message};
  } on Exception {
    return {'ok': false, 'error': '笔记操作未完成，可按原要求重试'};
  } finally {
    if (!keepFiles) {
      for (final media in staged) {
        try {
          await discardStagedEditorFile(media.attachment);
        } on FileSystemException {
          // An unreferenced staged asset can be reclaimed by editor cleanup.
        }
      }
    }
  }
}
