import 'dart:convert';

import 'package:genkit/genkit.dart';

/// Keeps a bad model-emitted skill name from aborting the whole agent turn.
///
/// Genkit's Skills middleware intentionally rejects names that do not match a
/// discovered skill directory. This adapter preserves that boundary and
/// returns the valid identifiers so the model can correct the call or answer
/// without a skill.
class SkillToolRecoveryMiddleware extends GenerateMiddleware {
  SkillToolRecoveryMiddleware({
    required Iterable<String> skillIds,
    required this.onEvent,
    this.beforeLoad,
    this.alreadyLoaded,
    this.onLoaded,
    this.compatibilityNotes,
  }) : skillIds = List.unmodifiable(skillIds.toSet().toList()..sort());

  final List<String> skillIds;
  final void Function(Map<String, Object?> event) onEvent;
  final Map<String, Object?> Function(String id)? beforeLoad;
  final bool Function(String id, Map<String, dynamic> context)? alreadyLoaded;
  final void Function(String id, Map<String, dynamic> context)? onLoaded;
  final List<String> Function(String id)? compatibilityNotes;

  @override
  Future<ToolResult> tool(
    ToolRequestPart request,
    ActionFnArg<void, dynamic, void> context,
    Future<ToolResult> Function(
      ToolRequestPart request,
      ActionFnArg<void, dynamic, void> context,
    )
    next,
  ) async {
    final name = request.toolRequest.name.split('/').last;
    if (name != 'use_skill') return next(request, context);

    try {
      final input = request.toolRequest.input;
      final id = input is Map ? input['skillName']?.toString() ?? '' : '';
      final binding = beforeLoad?.call(id) ?? const <String, Object?>{};
      final scope = Map<String, dynamic>.from(context.context ?? const {});
      if (alreadyLoaded?.call(id, scope) == true) {
        return ToolResult.response(
          jsonEncode({'status': 'already_loaded', 'skill_id': id}),
        );
      }
      onEvent({
        'type': 'tool_started',
        'tool': 'use_skill',
        'source': 'model_tool',
        if (request.toolRequest.ref != null)
          'tool_ref': request.toolRequest.ref,
        ...binding,
      });
      final result = await next(request, context);
      onLoaded?.call(id, scope);
      onEvent({'type': 'tool_succeeded', 'tool': 'use_skill', ...binding});
      final notes = compatibilityNotes?.call(id) ?? const <String>[];
      if (notes.isNotEmpty && result is ToolResponseResult) {
        return ToolResult.response(
          '${result.output}\n\n技能宿主兼容说明：\n${notes.join('\n')}',
          parts: result.parts,
          metadata: result.metadata,
        );
      }
      return result;
    } on Object {
      if (context.cancel?.isCancelled == true) {
        onEvent({
          'type': 'tool_cancelled',
          'tool': 'use_skill',
          'source': 'model_tool',
        });
        rethrow;
      }
      onEvent({
        'type': 'tool_failed',
        'tool': 'use_skill',
        'source': 'model_tool',
        if (request.toolRequest.ref != null)
          'tool_ref': request.toolRequest.ref,
        'message': '技能标识未匹配到本轮可用目录',
      });
      return ToolResult.response(
        jsonEncode({
          'ok': false,
          'error': '技能标识未匹配到本轮可用目录。',
          'available_skill_ids': skillIds,
          'instruction':
              '只使用 available_skill_ids 中的精确标识重试一次；若没有相关技能，继续完成用户请求，不要再调用技能。',
        }),
      );
    }
  }
}
