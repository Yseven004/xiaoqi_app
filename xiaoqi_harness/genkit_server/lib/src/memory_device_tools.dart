import 'package:genkit/genkit.dart';
import 'package:pi_resources/memory.dart';
import 'package:schemantic/schemantic.dart';

void registerMemoryTools(Genkit ai, {required bool Function() allowed}) {
  for (final entry in memoryTools.entries) {
    ai.defineTool<Map<String, dynamic>, Map<String, dynamic>>(
      name: entry.key,
      description: entry.value.description,
      inputSchema: SchemanticType.from(
        jsonSchema: entry.value.schema,
        parse: (v) => Map<String, dynamic>.from(v as Map),
      ),
      fn: (input, ctx) async {
        if (!allowed() ||
            ctx.context?['xiaoqi_plugin_agent_invocation'] != null ||
            ctx.context?['xiaoqi_plugin_agent_read_only'] == true) {
          return ToolResult.response({
            'status': 'denied',
            'reason': '需要在当前对话中启用并读取记忆管理技能',
          });
        }
        return ToolResult.interrupt({
          'type': 'memory_device_operation',
          'version': memoryVersion,
          'operation': input,
        });
      },
    );
  }
}
