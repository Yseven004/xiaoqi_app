import 'dart:convert';

import 'package:genkit/experimental_client.dart' show AgentInterrupt;
import 'package:genkit/genkit.dart'
    show Part, ToolRequestPart, ToolResponsePart;

import 'app_actions.dart';
import 'memory.dart' show memoryTools;

class ToolBatchException extends FormatException {
  const ToolBatchException(super.message);
}

class StaleToolApproval extends ToolBatchException {
  const StaleToolApproval() : super('确认内容已变化，请查看当前操作。');
}

/// Genkit 1.0.2 may leave interrupt on a completed sibling. A null result
/// is a real result too. Do not let stale UI or a replay restart it.
bool hasToolResult(Map? metadata) =>
    metadata?.containsKey('pendingOutput') == true;

bool needsToolReply(Map? metadata) =>
    metadata?['interrupt'] != null && !hasToolResult(metadata);

/// Validate *all* identities before the SDK invokes the first tool, or before
/// the app opens the first confirmation. Genkit indexes a batch by ref alone.
void checkToolRequestIds(List<ToolRequestPart> requests) {
  final refs = <String>{};
  for (final part in requests) {
    final request = part.toolRequest;
    final ref = request.ref;
    if (request.name.trim().isEmpty ||
        (ref == null && requests.length > 1) ||
        (ref != null && (ref.isEmpty || ref.trim() != ref || !refs.add(ref)))) {
      throw const ToolBatchException('工具请求编号缺失或重复，已停止本次操作。');
    }
  }
}

const _approvals = {
  'mcp_tool_approval',
  'capability_approval',
  'network_permission',
  'dependency_install_permission',
};

bool _hasText(Object? value) => value is String && value.trim().isNotEmpty;

bool _validQuestions(Object? questions, {bool allowLegacy = true}) {
  if (questions is! List || questions.isEmpty) return false;
  final ids = <String>{};
  return questions.every(
    (q) =>
        q is Map &&
        _hasText(q['question']) &&
        (allowLegacy && questions.length == 1 && q['id'] == null ||
            _hasText(q['id']) && ids.add(q['id'] as String)),
  );
}

bool _appIdentity(Object? input, Object? operation) {
  if (input is! Map || operation is! Map) return false;
  try {
    return AppCommand.parse(input).canonical ==
        AppCommand.parse(operation).canonical;
  } on FormatException {
    return false;
  }
}

/// Only server-generated interrupt data describes the device operation.
/// Original model arguments alone never authorize a device or external action.
List<ToolRequestPart> pendingToolRequests(List<ToolRequestPart> requests) {
  checkToolRequestIds(requests);
  final pending = <ToolRequestPart>[];
  for (final part in requests) {
    if (hasToolResult(part.metadata)) continue;
    final data = part.metadata?['interrupt'];
    final name = part.toolRequest.name;
    // A legacy, single network prompt uses a boolean marker. Only the server
    // handles it, and still verifies the original request on restart.
    final input = part.toolRequest.input;
    if (data == true &&
        name == 'request_network_permission' &&
        requests.length == 1 &&
        input is Map &&
        input['domains'] is List &&
        (input['domains'] as List).every(_hasText)) {
      pending.add(part);
      continue;
    }
    if (data is! Map) throw const ToolBatchException('工具请求缺少确认信息。');
    final type = data['type'];
    final operation = data['operation'];
    final valid = switch (type) {
      appActionInterrupt =>
        name == appActionTool &&
            data['version'] == appActionsVersion &&
            _appIdentity(input, operation),
      'note_device_operation' =>
        operation is Map &&
            _hasText(operation['action']) &&
            (operation['action'] == 'set_cover'
                ? name == 'set_notebook_cover'
                : name == 'manage_notes'),
      'memory_device_operation' =>
        memoryTools.containsKey(name) && data['operation'] is Map,
      'file_lookup' =>
        name == 'list_task_files' &&
                const {'device', 'library'}.contains(data['action']) ||
            name == 'read_task_material' &&
                data['action'] == 'read' &&
                _hasText(data['material_id']),
      'user_questions' =>
        name == 'ask_user' && _validQuestions(data['questions']),
      'capability_mcp_setup' => data['connection'] is Map,
      'capability_refresh' => true,
      'network_permission' || 'dependency_install_permission' =>
        _hasText(data['approval_hash']) &&
            data['domains'] is List &&
            (data['domains'] as List).every(_hasText),
      'mcp_tool_approval' ||
      'capability_approval' => _hasText(data['approval_hash']),
      _ => false,
    };
    if (!valid || part.toolRequest.ref == null && type != 'user_questions') {
      throw const ToolBatchException('工具请求信息不完整或不受支持。');
    }
    pending.add(part);
  }
  return pending;
}

bool _matchesDomains(Object? expected, Object? actual) =>
    expected is List &&
    actual is List &&
    actual.length == expected.length &&
    actual.toSet().length == expected.length &&
    actual.toSet().containsAll(expected);

/// The batch must be one-to-one across both reply channels. A respond cannot
/// replace an approval handler, even when its tool name and ref match.
void checkToolReply(ToolRequestPart part, Part reply) {
  final original = part.toolRequest;
  final data = part.metadata!['interrupt'];
  final type = data is Map ? data['type'] : null;
  final respond =
      type == appActionInterrupt ||
      type == 'note_device_operation' ||
      type == 'memory_device_operation' ||
      type == 'user_questions' ||
      type == 'file_lookup' && data['action'] != 'read';
  if (respond &&
      reply is ToolResponsePart &&
      reply.toolResponse.ref == original.ref &&
      reply.toolResponse.name == original.name)
    return;
  if (!respond &&
      reply is ToolRequestPart &&
      reply.toolRequest.ref == original.ref &&
      reply.toolRequest.name == original.name) {
    final decision = reply.metadata?['resumed'];
    if (decision is Map) {
      if (data == true && original.name == 'request_network_permission') {
        final domains = decision['authorized_network_domains'];
        if (decision.length == 1 &&
            domains is List &&
            (domains.isEmpty ||
                _matchesDomains((original.input as Map)['domains'], domains)))
          return;
        throw const ToolBatchException('联网权限与原请求不一致。');
      }
      if (_approvals.contains(type) &&
          decision['approval_hash'] != data['approval_hash']) {
        throw const StaleToolApproval();
      }
      if (_approvals.contains(type) &&
          decision['approved'] is bool &&
          decision.length == (data['domains'] == null ? 2 : 3) &&
          (data['domains'] == null ||
              _matchesDomains(data['domains'], decision['domains'])))
        return;
      if (type == 'capability_refresh' &&
          decision['refresh'] == true &&
          decision.length == 1)
        return;
      if (type == 'capability_mcp_setup' &&
          (decision['setup_cancelled'] == true && decision.length == 1 ||
              decision['refresh'] == true &&
                  _hasText(decision['connection_id']) &&
                  decision.length == 2))
        return;
      if (type == 'file_lookup' &&
          decision['ok'] is bool &&
          !decision.keys.any(
            const {
              'approved',
              'approval_hash',
              'domains',
              'refresh',
              'connection_id',
            }.contains,
          ) &&
          (decision['ok'] == false && !decision.containsKey('material_id') ||
              decision['material_id'] == data['material_id']))
        return;
    }
  }
  throw const ToolBatchException('工具结果或授权与当前请求不匹配，已停止后续操作。');
}

typedef AgentReplies = ({
  List<ToolResponsePart> respond,
  List<ToolRequestPart> restart,
});

/// Owned by one chat send, never shared across accounts, tasks or branches.
/// Only mixed resumes need a transient fallback for an older server: Genkit
/// 1.0.2 can re-emit the *same* device requests when a restart pauses again.
/// Keep the last unacknowledged device replies only, never an approval.
class AgentReplyCollector {
  Map<String?, ({String request, ToolResponsePart reply})> _previous = {};
  Set<String> _restarted = {};

  Future<AgentReplies?> collect(
    List<ToolRequestPart> requests, {
    required bool Function() isCurrent,
    required Future<Part?> Function(AgentInterrupt interrupt, Map input) handle,
  }) async {
    final pending = pendingToolRequests(requests);
    if (pending.isEmpty ||
        pending.any((p) {
          final data = p.metadata?['interrupt'];
          return data is! Map ||
              data['type'] == 'user_questions' &&
                  !_validQuestions(data['questions'], allowLegacy: false);
        })) {
      throw const ToolBatchException('没有可继续处理的工具请求。');
    }
    final previous = _previous;
    final sameBatch = pending.any(
      (p) => _restarted.contains(jsonEncode(p.toolRequest.toJson())),
    );
    _previous = {};
    _restarted = {};
    String identity(ToolRequestPart p) =>
        jsonEncode([p.toolRequest.toJson(), p.metadata!['interrupt']]);
    if (sameBatch) {
      for (final part in pending) {
        final saved = previous[part.toolRequest.ref];
        if (saved != null && saved.request != identity(part)) {
          throw const ToolBatchException('已处理的工具请求内容发生变化，请重新确认任务。');
        }
      }
    }
    final respond = <ToolResponsePart>[];
    final restart = <ToolRequestPart>[];
    final completed = <String?, ({String request, ToolResponsePart reply})>{};
    for (final part in pending) {
      if (!isCurrent()) return null;
      final interrupt = AgentInterrupt(part);
      final original = identity(part);
      final saved = sameBatch ? previous[interrupt.ref] : null;
      final reply =
          saved?.reply ??
          await handle(interrupt, part.metadata!['interrupt'] as Map);
      if (reply == null || !isCurrent()) return null;
      if (original != identity(part) ||
          reply is ToolRequestPart &&
              jsonEncode(reply.toolRequest.input) !=
                  jsonEncode(part.toolRequest.input)) {
        throw const ToolBatchException('工具请求在确认时发生变化，请重新确认任务。');
      }
      checkToolReply(part, reply);
      if (reply is ToolResponsePart) {
        respond.add(reply);
        completed[interrupt.ref] = (request: original, reply: reply);
      } else {
        restart.add(reply as ToolRequestPart);
      }
    }
    if (respond.isNotEmpty && restart.isNotEmpty) {
      _previous = completed;
      _restarted = {
        for (final p in restart) jsonEncode(p.toolRequest.toJson()),
      };
    }
    return (respond: respond, restart: restart);
  }
}
