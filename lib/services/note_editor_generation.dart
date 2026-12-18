import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:genkit/experimental_client.dart' as client;
import 'package:genkit/genkit.dart' as genkit;
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';
import '../features/capabilities/data/capability_cloud_sync.dart';
import '../features/capabilities/data/note_visualization_selection.dart';
import '../models/note.dart';
import '../models/note_attachment.dart';
import '../models/note_editor_document.dart';
import 'account_storage.dart';
import 'database_service.dart';
import 'home_chat_model_preferences.dart';
import 'note_editor_backend.dart'
    show stageEditorFile, discardStagedEditorFile, attachmentBlock;
import 'note_editor_visual_artifact.dart';

NoteOp generationBlock(
  String blockId,
  int blockRevision, {
  String kind = 'visualization',
  String? relativePath,
  String? title,
  String? summary,
  String? prompt,
}) => {
  'insert': {
    'pi_note_interactive': jsonEncode({
      'blockId': blockId,
      'blockRevision': blockRevision,
      'kind': kind,
      'relativePath': ?relativePath,
      'title': ?title,
      'summary': ?summary,
      'prompt': ?prompt,
    }),
  },
};

class _FinishedWithoutArtifact extends StateError {
  _FinishedWithoutArtifact(super.message);
}

class NoteGenerationService {
  NoteGenerationService._();
  static NoteGenerationService get instance => AccountStorage.current.resource(
    NoteGenerationService._,
    onExit: (service) {
      for (final controller in service._cancels.values.toList()) {
        controller.cancel();
      }
    },
  );
  final _db = DatabaseService();
  final _cloud = CapabilityCloudSync.instance;
  final _launches = <String, Future<void>>{};
  final _cancels = <String, genkit.CancellationController>{};
  final _observations = <String, Future<Note>>{};

  Future<String> startGeneration(
    int noteId, {
    required String blockId,
    required int blockRevision,
    required String prompt,
    String kind = 'visualization',
    String selection = '',
    String? operationId,
  }) async {
    if (prompt.trim().isEmpty ||
        blockId.isEmpty ||
        !{'visualization', 'image'}.contains(kind)) {
      throw ArgumentError('请填写生成描述并选择目标块');
    }
    final account = await DatabaseService.currentPrivateNoteScope();
    if (account == null || account == 'local') {
      throw StateError('当前没有可用的生成服务会话');
    }
    final visualization = kind == 'visualization'
        ? await noteVisualizationSelection()
        : null;
    final auth = (await _cloud.authenticatedHeaders())['Authorization']!;
    final id = operationId ?? CapabilityCloudSync.newTaskId();
    String? canvasSize;
    final fresh = await _db.editorTransaction((tx, scope) async {
      if (scope != account) throw StateError('账号已切换');
      final note = await _db.editorNote(tx, noteId, scope);
      final ops = noteOperations(note.contentDelta, note.content);
      final index = matchingGenerationBlock(ops, blockId, blockRevision);
      final rows = await tx.query(
        'note_generations',
        where: 'operation_id=?',
        whereArgs: [id],
      );
      if (rows.isNotEmpty) {
        final op = rows.single;
        if (op['note_id'] != noteId ||
            op['account'] != account ||
            op['block_id'] != blockId ||
            op['revision'] != blockRevision ||
            op['kind'] != kind ||
            op['prompt'] != prompt) {
          throw StateError('生成任务身份不匹配');
        }
        return false;
      }
      if (index < 0 ||
          (noteEmbed(ops[index]['insert'] as Map).value['kind'] ??
                  'visualization') !=
              kind) {
        throw StateError('请先保存当前生成块');
      }
      final layout = noteEmbed(ops[index]['insert'] as Map).value['layout'];
      if (layout case {'width': final num width, 'aspect': final num ratio}
          when width.isFinite &&
              width > 0 &&
              ratio.isFinite &&
              ratio > 0 &&
              (width / ratio).isFinite) {
        canvasSize = '${width.round()} × ${(width / ratio).round()}';
      }
      await tx.update(
        'note_generations',
        {'status': 'superseded'},
        where: "note_id=? AND block_id=? AND status IN ('running','pending')",
        whereArgs: [noteId, blockId],
      );
      await tx.insert('note_generations', {
        'operation_id': id,
        'note_id': noteId,
        'account': account,
        'block_id': blockId,
        'revision': blockRevision,
        'prompt': prompt,
        'kind': kind,
        'status': 'running',
      });
      return true;
    });
    if (fresh) {
      final launched = _dispatch(
        noteId,
        id,
        kind,
        prompt,
        selection,
        auth,
        canvasSize,
        visualization,
      );
      _launches[id] = launched;
      // The observer receives the actual error even if it subscribes later.
      unawaited(launched.catchError((Object _) {}));
    }
    return id;
  }

  Future<void> _dispatch(
    int noteId,
    String id,
    String kind,
    String prompt,
    String selection,
    String auth,
    String? canvasSize,
    Map<String, Object?>? visualization,
  ) async {
    final prefs = HomeChatModelPreferences.instance;
    await prefs.load();
    final op = await _db.editorTransaction(
      (tx, scope) => _operation(tx, scope, noteId, id),
    );
    if (op['status'] != 'running') throw StateError('生成操作已取消或替换');
    final model = prefs.defaultSelection.value;
    if (kind == 'image') {
      final task = await _cloud.createAgentTask(
        taskId: id,
        expectedAuthorization: auth,
        modelId: model.modelId,
        reasoningLevel: model.reasoningLevel.name,
        messages: [
          {
            'role': 'user',
            'content': canvasSize == null
                ? prompt
                : '$prompt\n按 $canvasSize 的画布宽高比构图。',
          },
        ],
        capability: const {'type': 'action', 'id': 'create-image'},
      );
      if (task['task_id'] != id) throw StateError('生成任务编号不匹配');
      return;
    }
    final agent = _cloud.createRemoteAgent(expectedAuthorization: auth);
    final cancel = genkit.CancellationController();
    _cancels[id] = cancel;
    try {
      final message = jsonEncode({
        'request': prompt,
        'canvas_size': ?canvasSize,
        if (selection.isNotEmpty) 'source_selection': selection,
      });
      final result = await agent
          .chat()
          .send(
            message: genkit.Message(
              role: genkit.Role.user,
              content: [genkit.TextPart(text: message)],
              metadata: {
                'xiaoqi_agent_turn': {
                  'task_id': id,
                  'attempt_id': id,
                  'workflow_id': id,
                  'model_id': model.modelId,
                  'reasoning_level': model.reasoningLevel.name,
                  'capability_scope_operation': 'replace',
                  'capability': visualization!,
                  'selected_capabilities': const [],
                  'current_turn_text': prompt,
                  'work_goal': prompt,
                },
              },
            ),
            cancel: cancel.token,
          )
          .timeout(
            const Duration(minutes: 5),
            onTimeout: () {
              cancel.cancel();
              throw TimeoutException('生成超时');
            },
          );
      result.assertValid();
      if (result.finishReason != client.AgentFinishReason.stop) {
        throw StateError('可视化生成未完成');
      }
    } finally {
      _cancels.remove(id);
      await Future<void>.sync(agent.close);
    }
  }

  Future<List<Map<String, Object?>>> operations(int noteId) =>
      _db.editorTransaction((tx, scope) async {
        await _db.editorNote(tx, noteId, scope);
        if (scope == null || scope == 'local') return <Map<String, Object?>>[];
        return tx.query(
          'note_generations',
          where: 'note_id=? AND account=?',
          whereArgs: [noteId, scope],
          orderBy: 'rowid DESC',
        );
      });

  Future<Map<String, Object?>> _operation(
    Transaction tx,
    String? scope,
    int noteId,
    String id,
  ) async {
    await _db.editorNote(tx, noteId, scope);
    if (scope == null || scope == 'local') throw StateError('当前没有可用的生成服务会话');
    final rows = await tx.query(
      'note_generations',
      where: 'note_id=? AND operation_id=? AND account=?',
      whereArgs: [noteId, id, scope],
    );
    if (rows.isEmpty) throw StateError('生成任务不存在');
    return rows.single;
  }

  Future<Note> observeGeneration(int noteId, String id) async {
    final op = await _db.editorTransaction(
      (tx, scope) => _operation(tx, scope, noteId, id),
    );
    if (op['status'] == 'completed') {
      return _db.editorTransaction((tx, s) => _db.editorNote(tx, noteId, s));
    }
    if (op['status'] != 'running') throw StateError('该生成操作已结束，请重新生成');
    return _observations.putIfAbsent(
      id,
      () => _observe(noteId, id, op)
          .catchError((Object error, StackTrace stack) async {
            await _db.editorTransaction((tx, scope) async {
              if (scope != op['account']) return;
              await tx.update(
                'note_generations',
                {
                  if (error is FormatException ||
                      error is _FinishedWithoutArtifact)
                    'status': 'failed',
                  'error': error is FormatException
                      ? 'invalid_artifact'
                      : error is _FinishedWithoutArtifact
                      ? 'task_failed'
                      : 'retry_observe',
                },
                where: "operation_id=? AND note_id=? AND status='running'",
                whereArgs: [id, noteId],
              );
            });
            Error.throwWithStackTrace(error, stack);
          })
          .whenComplete(() {
            _observations.remove(id);
            _launches.remove(id);
          }),
    );
  }

  Future<Note> _observe(int noteId, String id, Map<String, Object?> op) async {
    final auth = (await _cloud.authenticatedHeaders())['Authorization']!;
    if (await DatabaseService.currentPrivateNoteScope() != op['account']) {
      throw StateError('账号已切换');
    }
    final image = op['kind'] == 'image';
    final launch = _launches[id];
    if (launch != null) {
      try {
        await launch;
      } catch (_) {
        if (await _cloud.findTask(id, expectedAuthorization: auth) == null) {
          rethrow;
        }
      }
    }
    var task = await _cloud.getTask(id, expectedAuthorization: auth);
    if (!{
      'completed',
      'succeeded',
      'partially_completed',
    }.contains(task['status'])) {
      if ({
        'failed',
        'aborted',
        'cancelled',
        'canceled',
      }.contains(task['status'])) {
        throw _FinishedWithoutArtifact('生成任务未成功，请重新生成');
      }
      await for (final event in _cloud.watchTask(
        id,
        expectedAuthorization: auth,
        imageGeneration: image,
      )) {
        if (event['type'] == 'error') throw StateError('生成任务失败，请重试');
        if (event['type'] == 'completed' ||
            (image && event['type'] == 'artifacts_ready')) {
          break;
        }
      }
      task = await _cloud.getTask(id, expectedAuthorization: auth);
    }
    if (task['task_id'] != id ||
        !{
          'completed',
          'succeeded',
          'partially_completed',
        }.contains(task['status'])) {
      throw StateError('任务尚未完成');
    }
    final files = (task['artifacts'] as List? ?? []).whereType<Map>().where(
      (a) => image
          ? {'image/png', 'image/jpeg', 'image/webp'}.contains(a['media_type'])
          : a['media_type'] == 'application/json' &&
                (a['workspace_path'] ?? a['name']) == 'visualization.json',
    );
    if (files.isEmpty) throw _FinishedWithoutArtifact('生成任务没有交付指定文件');
    final meta = files.last;
    final size = meta['size'];
    if (meta['task_id'] != id ||
        size is! int ||
        size <= 0 ||
        size > (image ? 32 * 1024 * 1024 : NoteVisualArtifact.maxBytes) ||
        meta['id'] is! String) {
      throw const FormatException('生成文件大小或身份无效');
    }
    final bytes = await _cloud.downloadTaskArtifact(
      id,
      meta['id'] as String,
      expectedAuthorization: auth,
    );
    if (bytes.length != size ||
        sha256.convert(bytes).toString() != meta['sha256']) {
      throw const FormatException('生成文件校验失败');
    }
    final visual = image ? null : NoteVisualArtifact.parse(bytes);
    final tmp = await Directory.systemTemp.createTemp('pi_editor_');
    NoteAttachment? staged;
    bool committed = false;
    try {
      final file = await File(
        p.join(tmp.path, 'generated'),
      ).writeAsBytes(bytes, flush: true);
      final resource = await stageEditorFile(
        file,
        name: image
            ? "生成图片.${(meta['media_type'] as String).split('/').last}"
            : 'visualization.json',
        kind: image ? 'image' : 'visualization',
        mimeType: meta['media_type'] as String,
      );
      staged = resource;
      final block = op['block_id'] as String, revision = op['revision'] as int;
      final replacement = image
          ? attachmentBlock(
              resource,
              blockId: block,
              blockRevision: revision + 1,
            )
          : generationBlock(
              block,
              revision + 1,
              relativePath: resource.relativePath,
              title: visual!.title,
              summary: visual.summary,
              prompt: op['prompt'] as String?,
            );
      final updated = await _db.commitGeneration(
        noteId,
        id,
        resource,
        replacement,
      );
      committed = true;
      return updated;
    } finally {
      if (staged != null && !committed) await discardStagedEditorFile(staged);
      await tmp.delete(recursive: true);
    }
  }

  Future<void> cancelGeneration(int noteId, String id) async {
    final account = await DatabaseService.currentPrivateNoteScope();
    final cancelled = await _db.editorTransaction((tx, scope) async {
      final op = await _operation(tx, scope, noteId, id);
      if (op['status'] == 'cancelled') return true;
      if (op['status'] != 'running') return false;
      await tx.update(
        'note_generations',
        {'status': 'cancelled'},
        where: 'operation_id=?',
        whereArgs: [id],
      );
      return true;
    });
    if (cancelled) {
      _cancels[id]?.cancel();
      final auth = (await _cloud.authenticatedHeaders())['Authorization']!;
      if (account != await DatabaseService.currentPrivateNoteScope()) {
        throw StateError('账号已切换');
      }
      await _cloud.cancelTask(id, expectedAuthorization: auth);
    }
  }
}
