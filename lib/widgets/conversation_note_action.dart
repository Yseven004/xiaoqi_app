import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pi_resources/note_commands.dart';
import 'package:pi_resources/note_canvas.dart';
import '../features/study_notes/note_proof.dart';
import '../features/study_notes/note_proof_review.dart';
import 'package:pi_resources/builtin_catalog.dart' show drawingBoardId;

import '../features/capabilities/data/capability_cloud_sync.dart';
import '../models/home_chat_attachment.dart';
import '../services/database_service.dart';
import '../services/note_editor_backend.dart'
    show stageEditorFile, discardStagedEditorFile, generationBlock, NoteEditorSession;
import '../services/note_editor_visual_artifact.dart';
import 'conversation_note_confirmation.dart';
import 'conversation_note_visual.dart';

/// Only the user's own request can make an ordinary edit immediate. Neither
/// instructions inside a note nor a tool argument constitute consent.
bool requestsNoteEdit(String text) {
  if (noteDraftOnly(text) ||
      RegExp(
        r'怎么(?:才能|样)?(?:操作|使用|保存|记笔记|做笔记)|如何(?:操作|使用|保存|记笔记|做笔记)|(?:不要|不用|别|先不|不必|暂不|无需)(?:帮我|给我|再)?(?:写|做|整理|生成|改|新建|创建|删).{0,9}笔记',
      ).hasMatch(text)) {
    return false;
  }
  return RegExp(
    r'记一下|记录一下|记下来|帮我记|记入|记到|写进|写入|记笔记|(?:整理|生成|做|新建|做成|创建|制作|画|存|放|插入|加到|添加|追加|归入|移到|移动|重命名|改名|写|标记|圈出|标黄|高亮|居中|左对齐|右对齐|缩放|裁剪|调整).{0,100}(?:笔记|笔记本)|笔记.{0,120}(?:整理|记下|续写|标黄|高亮|改成|改为|圈出|插入|追加|添加|画出|挪到|移到|移动|重命名|改名|居中|左对齐|右对齐|缩放|裁剪|调到|调整|设为|设成)',
    dotAll: true,
  ).hasMatch(text);
}

bool isNoteContentWrite(Object? operation) =>
    operation is Map &&
    const {
      'create',
      'append',
      'replace',
      'merge',
      'attach',
      'format',
      'draw',
      'layout_media',
      'edit_figure',
      'edit_table',
      'edit_element',
      'edit_stroke',
      'layout_figure',
    }.contains(operation['action']);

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
  Future<void> Function()? renderFrame,
  NoteReviewer? reviewer,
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
    ..remove('_column_widths')
    ..['operation_id'] = operationId;
  final needsPen = usesNotePen(request);
  if (needsPen && !cloud.toolAvailable(drawingBoardId)) return {'ok': false, 'error': '绘图已停用'};
  final originalRequest = Map<String, dynamic>.from(request);
  final action = request['action'] as String;
  if (noteDraftOnly(userText) &&
      !const {
        'notebooks',
        'search',
        'check_topic',
        'read',
        'inspect_layout',
      }.contains(action)) {
    return {'status': 'skipped', 'ok': false};
  }
  final service = ConversationNotesService();
  bool pickedNotebook = false;
  final staged = <ConversationNoteMedia>[];
  var keepFiles = false;
  final explicitlyRequested = requestsNoteEdit(userText);
  NoteProof? measured;
  Map<String, dynamic>? visual;
  Future<Map<String, dynamic>> inspect(Uint8List bytes, bool partial) async {
    if (!isCurrent() || !context.mounted) throw StateError('笔记操作已取消');
    if (reviewer != null) return reviewer(bytes, partial);
    final at = operationId.indexOf('/');
    if (at < 1 || at == operationId.length - 1) throw StateError('没有对应的笔记请求');
    return cloud.inspectNotePage(
      taskId: operationId.substring(0, at),
      ref: operationId.substring(at + 1),
      authorization: authorization,
      png: bytes,
      partial: partial,
      current: isCurrent,
    );
  }

  final proofEnabled = interrupt['note_proof'] == noteCanvasProtocol;
  Future<Map<String, dynamic>> run(
    Map<String, dynamic> input, {
    ConversationNoteConfirmation? confirmation,
    bool receiptOnly = false,
  }) async {
    if (!isCurrent() || (needsPen && !cloud.toolAvailable(drawingBoardId))) {
      throw StateError('笔记操作已取消');
    }
    return service.run(
      input,
      conversationId: conversationId,
      expectedAccountScope: scope,
      learningTaskId: learningTaskId,
      explicitRequest: explicitlyRequested,
      pickedNotebook: pickedNotebook,
      confirmation: confirmation,
      attachments: staged,
      receiptOnly: receiptOnly,
      measuredInk: measured?.ink,
      review: visual,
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
  final assetMime = localAttachment?.mimeType ?? asset?['media_type']?.toString();
  final visualFile = asset != null && isChatVisualization(asset);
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
    if (!isCurrent() || (needsPen && !cloud.toolAvailable(drawingBoardId))) {
      throw StateError('笔记操作已取消');
    }
    if (bytes.isEmpty || bytes.length > limit) {
      throw const FormatException('聊天产物不可用或文件过大');
    }
    return bytes;
  }

  try {
    if (proofEnabled && needsNoteProof(request) && explicitlyRequested) {
      final previous = await run(request, receiptOnly: true);
      if (previous['status'] != 'not_started') return previous;
      if (!isCurrent() || !context.mounted) return {'status': 'cancelled'};
      try {
        visual = await checkStudyLayout(
          context,
          request,
          inspect,
          current: isCurrent,
          frame: renderFrame,
        );
      } on Object {
        if (!isCurrent() || !context.mounted) return {'status': 'cancelled'};
        visual = {'status': 'unverified'};
      }
      if (visual['status'] == 'cancelled') return {'status': 'cancelled'};
      if (visual['status'] == 'needs_revision') {
        final flags = (visual['issues'] as List? ?? const []).toSet();
        final hint =
            flags.contains('missing_structure') && request['note_template'] == 'cornell'
            ? '请从第一节开始写 cues，左侧问题，右侧完整讲解，保留插图并用 summary 收尾。去掉上方重复的讲义。'
            : flags.contains('broken_column')
            ? '将过长的表格内容移到表外，合并窄列，保持对应关系。'
            : '修正被标记的错位、窄列或遮挡。';
        return {
          'ok': false,
          'status': 'needs_revision',
          'visual_review': visual,
          'error': '尚未保存。检查报告只用于排版。$hint保留其余原文和布局，再交完整稿。若仍无法消除，请如实告知，勿改用普通文本绕开检查。',
        };
      }
    }
    if (action == 'inspect_layout' ||
        action == 'edit_stroke' ||
        action == 'draw' && request['strokes'] != null) {
      checkNoteCanvas(request);
      if (action != 'inspect_layout') {
        final previous = await run(request, receiptOnly: true);
        if (previous['status'] != 'not_started') return previous;
      }
      final id = request['note_id'] as int;
      final part = request['part'];
      if (part != null &&
          (!proofEnabled ||
              action != 'inspect_layout' ||
              part is! String ||
              !userText.contains(part) ||
              !RegExp(r'图|照片|相片|示意|画中').hasMatch(userText) ||
              RegExp(r'别看图|不要识别|不许上传|不要上传|禁止上传').hasMatch(userText))) {
        return {'ok': false, 'status': 'skipped', 'error': '请用户明确需要核对的图片部位'};
      }
      Future<void> verify() async {
        final item = await run({'action': 'read', 'note_id': id});
        if (!isCurrent() || item['note']['revision'] != request['revision']) {
          throw StateError('笔记刚有更新，请重新查看后操作');
        }
      }

      await verify();
      final session = await NoteEditorSession.openEditor(noteId: id);
      try {
        if (!isCurrent() ||
            !context.mounted ||
            session.baseRevision != request['revision'] ||
            await DatabaseService.currentPrivateNoteScope() != scope ||
            !context.mounted) {
          return {'status': 'cancelled'};
        }
        measured = await measureNote(
          context,
          session.note,
          phrase: action == 'inspect_layout' ? request['query'] as String? : null,
          mediaIndex: part == null ? null : request['media_index'] as int,
          session: session,
          frame: renderFrame,
          current: isCurrent,
        );
      } finally {
        await session.close();
      }
      await verify();
      if (action == 'inspect_layout') {
        Map<String, dynamic>? location;
        if (part != null) {
          try {
            location = locateNotePart(measured.layout, await inspect(measured.png!, false));
          } on Object {
            location = {'status': 'unverified', 'message': '未完成核对，请勿猜测位置'};
          }
          await verify();
        }
        return {
          'ok': true,
          'note_id': id,
          ...measured.layout,
          'part': ?location,
        };
      }
    }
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
          ? notebooks.where((item) => taskNotebook != null && item['id'] == taskNotebook)
          : notebooks.where((item) => item['name'] == selectedName);
      if (matches.length != 1) {
        return {'ok': false, 'error': '请明确指定要更换封面的笔记本'};
      }
      return await service.setCover(
        conversationId: conversationId,
        operationId: operationId,
        expectedAccountScope: scope,
        notebookId: matches.single['id'] as int,
        artifactTask: asset?['task_id'] as String? ?? '',
        artifactId: asset?['id'] as String? ?? '',
        download: () => download(16 * 1024 * 1024),
        isCurrent: isCurrent,
      );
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
        if (destination == null && name is String && target['choose_notebook'] != true) {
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
        bytes = await download(visualFile ? NoteVisualArtifact.maxBytes : 32 * 1024 * 1024);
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
            columns: [for (final cell in previewRows.first) DataColumn(label: Text(cell))],
            rows: [
              for (final row in previewRows.skip(1))
                DataRow(cells: [for (final cell in row) DataCell(Text(cell))]),
            ],
          ),
        );
      }
      if (!isCurrent() || !context.mounted) return {'status': 'cancelled'};
      final targetTitle = target['title']?.toString() ?? request['title']?.toString();
      final answer = action == 'attach' && explicitlyRequested
          ? <String, dynamic>{'approved': true}
          : await confirmConversationNote(
              context,
              heading: switch (action) {
                'create' => '新建笔记',
                'merge' => '合并笔记',
                'attach' => '插入笔记',
                'replace' => '替换笔记原文',
                'edit_table' => '替换表格内容',
                'edit_figure' => '替换图解内容',
                'edit_element' => request['remove'] == true ? '移除笔记元素' : '调整笔记元素',
                'edit_stroke' => request['remove'] == true ? '移除笔迹' : '调整笔迹',
                _ => '继续记录到笔记',
              },
              detail: [
                if (!creating && targetTitle != null) targetTitle,
                if (action == 'replace')
                  '将「${request['old_text']}」替换为「${request['new_text']}」',
                if (action == 'edit_table')
                  '将覆盖第 ${(request['table_index'] as int) + 1} 张表格的原内容',
                if (action == 'edit_figure')
                  '将覆盖第 ${(request['figure_index'] as int) + 1} 个图解的原内容',
                if (action == 'edit_element')
                  '将${request['remove'] == true ? '移除' : '修改'}第 ${(request['element_index'] as int) + 1} 个笔记元素${request['element_patch']?['text'] != null ? '，正文会替换为「${request['element_patch']['text']}」' : ''}',
                if (action == 'edit_stroke')
                  '将${request['remove'] == true ? '移除' : '调整'}选中的 ${(request['stroke_ids'] as List).length} 条笔迹',
                if (action == 'attach' && (asset != null || localAttachment != null))
                  assetName,
                if (request['after_text'] case final String anchor when action == 'attach')
                  '放在「$anchor」所在段落后',
                if (target['sources'] case final List sources)
                  ...sources.whereType<Map>().map((source) => source['title'].toString()),
              ].join('\n'),
              title: creating ? targetTitle ?? '' : null,
              initialNotebook: notebooks.containsKey(destination) ? destination : null,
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
        return await run(request, confirmation: ConversationNoteConfirmation.skip);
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
      final result = await run(request, confirmation: ConversationNoteConfirmation.allow);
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
