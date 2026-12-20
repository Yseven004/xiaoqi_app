import 'dart:convert';
import 'package:genkit/genkit.dart';
import 'package:genkit/experimental.dart';
import 'package:pi_resources/tool_interrupts.dart';

import 'agent_tool_protocol.dart';
import 'store.dart';
import 'tool_execution.dart';

/// Resumes the exact private child session; no child prompt/state comes from
/// the model or approval payload. The public approval uses the existing card.
class PluginAgentSessionResult {
  PluginAgentSessionResult(this.result, {this.interrupt});
  final Map<String, dynamic> result;
  final Map<String, dynamic>? interrupt;
}

class PluginAgentSessions {
  PluginAgentSessions(this.store);
  final CloudStore store;
  static final _active = <String>{};

  Future<PluginAgentSessionResult> run({
    required Agent<dynamic> agent,
    required ToolExecution owner,
    required String invocation,
    required String definitionBinding,
    required String task,
    required CancellationToken cancellation,
    Map<String, dynamic>? resumed,
    Map<String, dynamic> context = const {},
  }) async {
    cancellation.throwIfCancelled();
    owner.check('workspace');
    if (invocation.isEmpty || task.trim().isEmpty)
      throw const FormatException('子 Agent 调用身份和任务不能为空');
    final binding = ToolExecution.digest([definitionBinding, task, context]);
    final key =
        'private_plugin_agent/${owner.tenantId}/${owner.taskId}/${ToolExecution.digest([owner.requestIdentity, invocation])}';
    final activeKey = '${store.root.absolute.path}/$key';
    if (!_active.add(activeKey))
      throw UnconfirmedToolOperation('原子 Agent 仍在执行，不能重复提交');
    final childCancellation = CancellationController();
    final unregister = cancellation.onCancel(
      () => childCancellation.cancel(cancellation.reason),
    );
    String? operation;
    try {
      var saved = store.get(key);
      if (saved != null && saved.value['binding'] != binding)
        throw StateError('子 Agent 的版本、工具或任务绑定已变化，不能恢复原会话');
      if (saved == null && resumed != null)
        throw StateError('原子 Agent 审批会话不存在，不能把审批用于新会话');
      operation = owner.beginDelegation(invocation, binding);
      if (saved?.value['phase'] == 'completed' ||
          saved?.value['phase'] == 'failed') {
        final result = Map<String, dynamic>.from(saved!.value['result'] as Map);
        owner.checkpointDelegation(
          operation,
          result['ok'] == true ? 'succeeded' : 'failed',
        );
        return PluginAgentSessionResult(result);
      }
      if (const {'active', 'unknown'}.contains(saved?.value['phase'])) {
        owner.checkpointDelegation(operation, 'unknown');
        throw UnconfirmedToolOperation('原子 Agent 的执行结果尚未确认，不能从头重跑其任务');
      }
      final state = saved?.value['state'];
      final session = state is Map
          ? SessionState.fromJson(Map<String, dynamic>.from(state))
          : null;
      List<ToolRequestPart>? restarts;
      if (saved?.value['phase'] == 'interrupted') {
        final history = normalizeToolHistory(session?.messages ?? const []);
        if (session == null || history.lastOrNull?.role != Role.model) {
          throw StateError('子 Agent 的确认会话缺失，不能恢复');
        }
        session.messages = history;
        final pending = pendingToolRequests(messageToolCalls(history.last));
        if (pending.isEmpty) throw StateError('原子 Agent 审批请求缺失，不能恢复');
        if (resumed == null) {
          owner.checkpointDelegation(operation, 'interrupted');
          return PluginAgentSessionResult(
            {'ok': false, 'status': 'interrupted'},
            interrupt: Map<String, dynamic>.from(
              pending.first.metadata!['interrupt'] as Map,
            ),
          );
        }
        if (resumed['approved'] is! bool || resumed['approval_hash'] is! String)
          throw StateError('子 Agent 审批响应格式无效');
        // The parent has displayed only the first approval. A decision for a
        // different pending request is not authority for this step.
        final part = pending.first;
        if ((part.metadata!['interrupt'] as Map)['approval_hash'] !=
            resumed['approval_hash']) {
          throw StateError('子 Agent 审批不属于当前请求');
        }
        checkToolReply(part, part.restart(resumed));
        // SDK resume requires every pending request. Only the selected request
        // receives a decision; the others re-enter their existing approval
        // guard with no grant and remain interrupted, without submitting an effect.
        restarts = [
          for (final original in pending)
            original.restart(identical(original, part) ? resumed : const {}),
        ];
      } else if (resumed != null) {
        throw StateError('子 Agent 当前没有待恢复审批');
      }
      if (saved == null) {
        saved = store.put(key, {'binding': binding, 'phase': 'prepared'}, null);
      }
      final chat = agent.chat(state: session);
      owner.check('workspace');
      cancellation.throwIfCancelled();
      saved = store.put(key, {
        ...saved.value,
        'phase': 'active',
      }, saved.revision);
      owner.checkpointDelegation(operation, 'running');
      final childContext = {...context, 'xiaoqi_plugin_agent_invocation': key};
      final turn = restarts == null
          ? chat.sendStream(
              text: task,
              cancel: childCancellation.token,
              context: childContext,
            )
          : chat.resumeStream(
              restart: restarts,
              cancel: childCancellation.token,
              context: childContext,
            );
      await for (final _ in turn.stream) {
        cancellation.throwIfCancelled();
        owner.check('read');
      }
      final response = await turn.response;
      final interrupts = response.finishReason == AgentFinishReason.interrupted
          ? pendingToolRequests(response.toolRequests)
          : const <ToolRequestPart>[];
      final interrupted =
          response.finishReason == AgentFinishReason.interrupted &&
          interrupts.isNotEmpty;
      final toolFailures = _toolFailures(chat.messages);
      final completed =
          response.finishReason == AgentFinishReason.stop &&
          response.text.trim().isNotEmpty &&
          toolFailures.isEmpty;
      final result = {
        'ok': completed,
        'status': interrupted
            ? 'interrupted'
            : completed
            ? 'completed'
            : 'failed',
        'finish_reason': response.finishReason.value,
        if (response.text.isNotEmpty) 'text': response.text,
        if (toolFailures.isNotEmpty) 'tool_failures': toolFailures,
        if (!interrupted && !completed) 'error': '子 Agent 未完成任务，请检查任务执行记录',
      };
      final snapshot =
          response.raw.state ??
          SessionState(messages: chat.messages, artifacts: chat.artifacts);
      snapshot.messages = normalizeToolHistory(
        snapshot.messages ?? chat.messages,
      );
      final current = store.get(key)!;
      store.put(key, {
        ...current.value,
        'phase': interrupted
            ? 'interrupted'
            : completed
            ? 'completed'
            : 'failed',
        'state': snapshot.toJson(),
        // Older versions read this projection. Always restore from SessionState.
        'pending': interrupts.map((part) => part.toJson()).toList(),
        'result': result,
      }, current.revision);
      owner.checkpointDelegation(
        operation,
        interrupted
            ? 'interrupted'
            : completed
            ? 'succeeded'
            : 'failed',
      );
      cancellation.throwIfCancelled();
      owner.check('read');
      return PluginAgentSessionResult(
        result,
        interrupt: interrupted
            ? Map<String, dynamic>.from(
                interrupts.first.metadata!['interrupt'] as Map,
              )
            : null,
      );
    } on Object {
      childCancellation.cancel('child delegation stopped');
      final current = store.get(key);
      if (current?.value['phase'] == 'active') {
        store.put(key, {
          ...current!.value,
          'phase': 'unknown',
        }, current.revision);
        if (operation != null) owner.checkpointDelegation(operation, 'unknown');
      }
      rethrow;
    } finally {
      unregister();
      _active.remove(activeKey);
    }
  }

  static List<String> _toolFailures(List<Message> messages) {
    final latest = <String, bool>{};
    final hard = <String>{};
    for (final message in messages) {
      final batchFailures = <String>{};
      for (final part in message.content) {
        if (!part.isToolResponse) continue;
        final response = part.toolResponse!;
        Object? output = response.output;
        if (output is String) {
          try {
            output = jsonDecode(output);
          } on FormatException {
            continue;
          }
        }
        if (output is! Map) {
          latest[response.name] = batchFailures.contains(response.name);
          continue;
        }
        final status = output['status'];
        final failed =
            output['ok'] == false ||
            output['isError'] == true ||
            const {
              'failed',
              'denied',
              'external_result_unknown',
              'workspace_result_unknown',
              'catalog_unavailable',
              'catalog_changed',
              'not_submitted',
              'unavailable',
            }.contains(status) ||
            (output['error'] != null &&
                status != 'completed' &&
                output['ok'] != true);
        if (failed) batchFailures.add(response.name);
        latest[response.name] = batchFailures.contains(response.name);
        if (const {
          'denied',
          'external_result_unknown',
          'workspace_result_unknown',
        }.contains(status))
          hard.add(response.name);
      }
    }
    return {
      ...hard,
      for (final entry in latest.entries)
        if (entry.value) entry.key,
    }.toList();
  }
}
