import 'dart:convert';

import 'package:genkit/genkit.dart';
import 'package:pi_resources/tool_interrupts.dart';

import 'agent_tool_protocol.dart';
import 'code_execution_service.dart';
import 'store.dart';
import 'tool_access_policy.dart';
import 'release.dart';

/// The polling API resumes the same interrupted SDK request as streaming.
/// The snapshot belongs to the task and is never accepted from tool arguments.
class NetworkResume {
  NetworkResume(this.store, this.tenant, this.taskId);
  final CloudStore store;
  final String tenant;
  final String taskId;
  String get _key => 'task/$tenant/$taskId';
  String _requestDigest(Map<String, dynamic> request) =>
      ToolAccessPolicy.actionHash(
        connectionId: 'task-resume',
        tool: 'network',
        requestIdentity: 'input',
        authority: request,
      );

  List<ToolRequestPart> _networkCalls(List<Message> messages) {
    if (messages.lastOrNull?.role != Role.model) {
      throw StateError('没有可恢复的联网请求');
    }
    final calls = pendingToolRequests(messageToolCalls(messages.last));
    if (calls.isEmpty ||
        !calls.every((call) {
          final prompt = call.metadata?['interrupt'];
          return prompt is Map && prompt['type'] == 'network_permission';
        })) {
      throw StateError('该任务还有当前入口无法处理的确认，请在原对话中继续');
    }
    return calls;
  }

  Never suspend(Map<String, dynamic> request, List<Message> messages) {
    final history = normalizeToolHistory(messages);
    final pending = _networkCalls(history).first;
    save(request: request, messages: history, pending: pending);
    throw permission(pending);
  }

  void save({
    required Map<String, dynamic> request,
    required List<Message> messages,
    required ToolRequestPart pending,
  }) {
    final permission = pending.metadata?['interrupt'] as Map;
    final body = utf8.encode(
      jsonEncode({
        'messages': messages.map((message) => message.toJson()).toList(),
        'pending': pending.toJson(),
      }),
    );
    if (body.length > 8 * 1024 * 1024) throw StateError('待确认的任务记录过大，无法安全恢复');
    final hash = permission['approval_hash'].toString();
    final objectKey = 'tenants/$tenant/tasks/$taskId/network-resume/$hash';
    store.putTaskBlob(objectKey, body);
    final current = store.get(_key)!;
    final previous = current.value['network_resume'];
    store.put(_key, {
      ...current.value,
      'network_resume': {
        'request_digest': _requestDigest(request),
        'object_key': objectKey,
        'approval_hash': hash,
        'release_id': networkCheckpointReleaseId,
        'api_contract_version': apiContractVersion,
      },
    }, current.revision);
    final previousKey = previous is Map
        ? previous['object_key']?.toString()
        : null;
    if (previousKey != null &&
        previousKey != objectKey &&
        previousKey.startsWith(
          'tenants/$tenant/tasks/$taskId/network-resume/',
        )) {
      store.deleteImmutable(previousKey);
    }
  }

  ({List<Message> messages, List<ToolRequestPart> restart})? load(
    Map<String, dynamic> request,
  ) {
    final task = store.get(_key)?.value;
    final saved = task?['network_resume'];
    if (saved is! Map ||
        saved['completed'] == true ||
        saved['request_digest'] != _requestDigest(request))
      return null;
    if ((saved['release_id'] != networkCheckpointReleaseId &&
            saved['release_id'] != legacyAndroidReleaseId) ||
        saved['api_contract_version'] != apiContractVersion) {
      throw StateError('待确认任务来自旧服务版本，请按当前版本重新开始任务');
    }
    final hash = saved['approval_hash'];
    final objectKey = saved['object_key']?.toString() ?? '';
    if (objectKey != 'tenants/$tenant/tasks/$taskId/network-resume/$hash') {
      throw StateError('待恢复的联网操作不属于当前任务');
    }
    final body = jsonDecode(utf8.decode(store.getObject(objectKey))) as Map;
    final pending = ToolRequestPart.fromJson(
      Map<String, dynamic>.from(body['pending'] as Map),
    );
    final original = pending.metadata?['interrupt'] as Map;
    final messages = normalizeToolHistory(
      (body['messages'] as List)
          .map((m) => Message.fromJson(Map<String, dynamic>.from(m as Map)))
          .toList(),
    );
    final calls = _networkCalls(messages);
    if (original['approval_hash'] != hash ||
        !calls.any(
          (call) => jsonEncode(call.toJson()) == jsonEncode(pending.toJson()),
        )) {
      throw StateError('待恢复的联网确认记录不一致');
    }
    // The polling endpoint shows one prompt at a time. Reuse its action
    // journal and the original snapshot. Do not submit a partial restart.
    final restart = <ToolRequestPart>[];
    for (final call in calls) {
      final prompt = call.metadata!['interrupt'] as Map;
      final action = prompt['approval_hash'];
      final decision = (task?['tool_authorizations'] as Map?)?[action];
      if (decision is! bool) throw permission(call);
      restart.add(
        call.restart({
          'approved': decision,
          'approval_hash': action,
          'domains': prompt['domains'],
        }),
      );
    }
    return (messages: messages, restart: restart);
  }

  NetworkPermissionRequired permission(ToolRequestPart pending) {
    final data = pending.metadata?['interrupt'] as Map;
    return NetworkPermissionRequired(
      (data['domains'] as List).cast<String>(),
      data['purpose'].toString(),
      approvalHash: data['approval_hash'].toString(),
      scopeHash: data['scope_hash'].toString(),
      details: Map<String, dynamic>.from(data['details'] as Map? ?? const {}),
    );
  }

  void complete(Map<String, dynamic> request) {
    final current = store.get(_key);
    final saved = current?.value['network_resume'];
    if (current == null ||
        saved is! Map ||
        saved['request_digest'] != _requestDigest(request))
      return;
    // Retain the last checkpoint as task data until normal task retention
    // cleanup; a later normal retry must not silently restart a completed turn.
    store.put(_key, {
      ...current.value,
      'network_resume': {...saved, 'completed': true},
    }, current.revision);
  }
}
