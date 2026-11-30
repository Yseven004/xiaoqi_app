import 'dart:convert';

import 'package:genkit/genkit.dart';
import 'package:test/test.dart';
import 'package:xiaoqi_genkit_server/src/skill_tool_recovery_middleware.dart';

void main() {
  test(
    'explicitly loaded instructions stay scoped to their original model context',
    () async {
      final events = <Map<String, Object?>>[];
      var validated = 0;
      var reads = 0;
      final loader = SkillToolRecoveryMiddleware(
        skillIds: ['alpha'],
        onEvent: events.add,
        beforeLoad: (_) {
          validated++;
          return {'capability_name': 'Alpha'};
        },
        alreadyLoaded: (_, scope) =>
            scope['xiaoqi_plugin_agent_invocation'] == null,
      );
      final request = ToolRequestPart(
        toolRequest: ToolRequest(
          name: 'use_skill',
          input: {'skillName': 'alpha'},
        ),
      );
      Future<ToolResult> read(
        ToolRequestPart _,
        ActionFnArg<void, dynamic, void> context,
      ) async {
        reads++;
        return ToolResult.response('source instructions');
      }

      final cached = await loader.tool(request, ActionFnArg(), read);
      expect(
        jsonDecode((cached as ToolResponseResult).output as String)['status'],
        'already_loaded',
      );
      expect(events, isEmpty);
      await loader.tool(
        request,
        ActionFnArg(context: {'xiaoqi_plugin_agent_invocation': 'child'}),
        read,
      );
      expect(reads, 1);
      expect(validated, 2);
      expect(events.map((e) => e['type']), ['tool_started', 'tool_succeeded']);
    },
  );
  test(
    'successful load activates its original session and returns compatibility notes',
    () async {
      final activated = <String>[];
      final middleware = SkillToolRecoveryMiddleware(
        skillIds: ['alpha'],
        onEvent: (_) {},
        onLoaded: (id, context) =>
            activated.add('$id:${context['xiaoqi_plugin_agent_invocation']}'),
        compatibilityNotes: (_) => ['Unmapped lifecycle remains pending'],
      );
      final request = ToolRequestPart(
        toolRequest: ToolRequest(
          name: 'use_skill',
          input: {'skillName': 'alpha'},
        ),
      );
      final result = await middleware.tool(
        request,
        ActionFnArg(
          context: {'xiaoqi_plugin_agent_invocation': 'private-child'},
        ),
        (_, _) async => ToolResult.response('source instructions'),
      );
      expect(activated, ['alpha:private-child']);
      expect(
        (result as ToolResponseResult).output,
        contains('source instructions'),
      );
      expect(result.output, contains('Unmapped lifecycle remains pending'));
      await middleware.tool(
        request,
        ActionFnArg(),
        (_, _) async => throw StateError('failed load'),
      );
      expect(activated, hasLength(1));
    },
  );
  test(
    'a missing skill name returns recoverable guidance to the model',
    () async {
      final events = <Map<String, Object?>>[];
      final middleware = SkillToolRecoveryMiddleware(
        skillIds: ['zeta', 'alpha', 'alpha'],
        onEvent: events.add,
      );
      final request = ToolRequestPart(
        toolRequest: ToolRequest(
          name: 'use_skill',
          input: {'skillName': 'display name'},
        ),
      );

      final result = await middleware.tool(
        request,
        ActionFnArg<void, dynamic, void>(),
        (_, _) async => throw StateError('skill not found'),
      );

      expect(result, isA<ToolResponseResult>());
      final output = (result as ToolResponseResult).output as String;
      final payload = jsonDecode(output) as Map<String, dynamic>;
      expect(payload['ok'], isFalse);
      expect(payload['available_skill_ids'], ['alpha', 'zeta']);
      expect(payload['instruction'], contains('继续完成用户请求'));
      expect(events.map((event) => event['type']), [
        'tool_started',
        'tool_failed',
      ]);
    },
  );

  test('a valid skill result passes through unchanged', () async {
    final events = <Map<String, Object?>>[];
    final middleware = SkillToolRecoveryMiddleware(
      skillIds: ['alpha'],
      onEvent: events.add,
    );
    final request = ToolRequestPart(
      toolRequest: ToolRequest(
        name: 'use_skill',
        input: {'skillName': 'alpha'},
      ),
    );

    final result = await middleware.tool(
      request,
      ActionFnArg<void, dynamic, void>(),
      (_, _) async => ToolResult.response('skill instructions'),
    );

    expect((result as ToolResponseResult).output, 'skill instructions');
    expect(events.map((event) => event['type']), [
      'tool_started',
      'tool_succeeded',
    ]);
  });
}
