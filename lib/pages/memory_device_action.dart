import 'package:flutter/material.dart';
import 'package:pi_resources/memory.dart';
import '../features/capabilities/data/capability_cloud_sync.dart';
import '../services/agent_memory_http.dart';
import '../services/agent_memory_store.dart';

Future<Map<String, dynamic>> runMemoryAction({
  required BuildContext context,
  required MemoryDeviceChannel? channel,
  required CapabilityCloudSync cloud,
  required String name,
  required String ref,
  required String task,
  required String message,
  required Map interrupt,
  required bool Function() active,
}) async {
  const denied = {'status': 'denied'};
  if (!cloud.toolAvailable(memorySkill) ||
      channel == null ||
      !memoryTools.containsKey(name) ||
      interrupt['version'] != memoryVersion ||
      interrupt['operation'] is! Map ||
      ref.isEmpty) {
    return denied;
  }
  final input = interrupt['operation'] as Map;
  final store = channel.store;
  try {
    if (!active() ||
        !cloud.toolAvailable(memorySkill) ||
        await cloud.signedInAccountId != store.owner) {
      return denied;
    }
    await cloud.requireBuiltinSkillEnabled(memorySkill, '记忆管理');
    if (!active() || !cloud.toolAvailable(memorySkill)) return denied;
    if (name != 'recall_memory') {
      final done = await store.memoryReceipt(
        channel.scope.chat,
        message,
        '$task/$ref',
        name,
      );
      if (!active() || !cloud.toolAvailable(memorySkill)) return denied;
      if (done != null) return done;
    }
    final settings = await store.settings();
    final forget = name == 'forget_memory';
    final modifies = name == 'update_memory';
    final target = input['ref'];
    if (target != null && (!channel.owns(input) || !settings.recall)) {
      return {'status': 'changed'};
    }
    final confirm =
        forget ||
        modifies &&
            (!settings.capture ||
                const ['merge', 'move'].contains(input['action']));
    if (confirm) {
      if (forget &&
          (target == null ||
              !RegExp(r'忘掉|忘记|遗忘|删除|移除').hasMatch(channel.text) ||
              RegExp(
                r'不要|别忘|不必|不用|别删|不能|不想|不许|无需|不希望',
              ).hasMatch(channel.text))) {
        return denied;
      }
      if (modifies &&
          !RegExp(
            r'记住|记下|更正|改成|修改记忆|更新记忆|调整范围|合并记忆|补充记忆',
          ).hasMatch(channel.text)) {
        return denied;
      }
      final doc = await store.document();
      final line = doc.lines.where((l) => l['ref'] == target).firstOrNull;
      if (target != null &&
          (line == null || doc.revision != input['revision'])) {
        return {'status': 'changed'};
      }
      if (!context.mounted || !active() || !cloud.toolAvailable(memorySkill)) {
        return denied;
      }
      final preview = forget ? line!['content'] : input['quote'];
      if (preview is! String || !forget && !channel.text.contains(preview)) {
        return denied;
      }
      final ok = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text(forget ? '遗忘这段记忆？' : '更新本机记忆？'),
          content: SingleChildScrollView(child: Text(preview)),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('取消'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(c, true),
              child: Text(forget ? '遗忘' : '更新'),
            ),
          ],
        ),
      );
      if (ok != true || !active() || !cloud.toolAvailable(memorySkill)) {
        return {'status': 'cancelled'};
      }
      await cloud.requireBuiltinSkillEnabled(memorySkill, '记忆管理');
    }
    if (!active() || !cloud.toolAvailable(memorySkill) || !context.mounted) {
      return denied;
    }
    final result = await store.memoryOperation(
      tool: name,
      input: input,
      userText: channel.text,
      scope: channel.scope,
      messageId: message,
      operationId: '$task/$ref',
      active: active,
      approved: confirm,
    );
    if (name == 'recall_memory' && active()) channel.bind(ref, result);
    return result;
  } on MemoryChanged {
    return {'status': 'changed'};
  } catch (_) {
    return {'status': 'unknown'};
  }
}
