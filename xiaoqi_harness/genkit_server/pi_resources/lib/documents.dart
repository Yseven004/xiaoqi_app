/// Shared, compile-time public material. Never accepts account or workspace data.
library;

part 'src/architecture.dart';
part 'src/mechanisms.dart';
part 'src/guides.dart';

const edition = '2026.12.16';
const documents = <Article>[...architecture, ...mechanisms, ...guides];

class Article {
  const Article(
    this.id,
    this.title,
    this.icon,
    this.aliases,
    this.summary,
    this.abstract,
    this.sections,
  );
  final String id, title, icon, aliases, summary, abstract;
  final List<Section> sections;

  // Public references are fixed by the authors. Never derive them from traces.
  String get sources => switch (id) {
    'capabilities' => 'agent_runtime.dart、capability_scope.dart、store.dart',
    'ui' => 'ui_extension_manifest.dart、ui_extension_service.dart',
    'context' =>
      'agent_context_budget.dart、history_context.dart、official_context_compression.dart、compress.mjs',
    'memory' =>
      'agent_memory_document.dart、memory_device_tools.dart、device_memory_context.dart',
    'knowledge' =>
      'local_knowledge_candidates.dart、material_source_context.dart',
    'state' => 'store.dart 中的 CloudSessionStore、api.dart',
    'security' => 'capability_scope.dart、tool_access_policy.dart',
    'observability' =>
      'agent_turn_observation.dart、agent_usage.dart、agent_evaluation.dart',
    'review' =>
      'capability_review.dart、capability_import_service.dart、skill_market.dart',
    'tools' =>
      'agent_runtime.dart、execution_limits.dart、Genkit Dart 1.0.2 的 ai/generate.dart',
    'react' =>
      'agent_runtime.dart、agent_turn_observation.dart、Genkit Dart 1.0.2',
    'guards' =>
      'tool_access_policy.dart、execution_limits.dart、skill_tool_recovery_middleware.dart',
    'status' => 'home_page.dart 中的 _AgentStreamPresentation、api.dart',
    'hooks' =>
      'plugin_hook_catalog.dart、plugin_hook_lifecycle.dart、scoped_skill_hooks.dart',
    'evolution' => 'personal_tool_service.dart、agent_skill_authoring.dart',
    'tool-design' => 'agent_capability_tools.dart、tool_access_policy.dart',
    'skills' => 'selected_skills.dart、capability_import_service.dart',
    'plugins' => 'capability_import_service.dart、plugin_components.dart',
    'mcp-tools' => 'mcp_tool_directory.dart、mcp_tool_result.dart',
    _ => throw StateError('文章缺少实现依据'),
  };
  String get heading =>
      title.startsWith('Agent ') ||
          title.startsWith('ReAct ') ||
          title.endsWith('最佳实践')
      ? title
      : 'π 的$title';
  bool matches(String term) =>
      [title, aliases, summary].any((x) => x.toLowerCase().contains(term));
  String path([String? section]) =>
      '/docs/$id${section == null ? '' : '#$section'}';
}

class Section {
  const Section(
    this.id,
    this.title,
    this.paragraphs, {
    this.cite,
    this.figure,
    this.practice,
  });
  final String id, title;
  final List<String> paragraphs;
  final Citation? cite;
  final Diagram? figure;
  final Exercise? practice;
}

typedef Citation = ({String name, String url});
const genkit = (
  name: 'Genkit',
  url: 'https://genkit.dev/docs/dart/tool-calling/',
);
const openai = (
  name: 'OpenAI',
  url: 'https://developers.openai.com/api/docs/guides/function-calling',
);
const anthropic = (
  name: 'Anthropic',
  url:
      'https://platform.claude.com/docs/en/agents-and-tools/tool-use/handle-tool-calls',
);
const agentLoop = (
  name: 'OpenAI',
  url: 'https://openai.com/zh-Hans-CN/index/unrolling-the-codex-agent-loop/',
);
const skillDocs = (
  name: 'Anthropic',
  url:
      'https://platform.claude.com/docs/en/agents-and-tools/agent-skills/best-practices',
);
const mcp = (
  name: 'MCP',
  url: 'https://modelcontextprotocol.io/specification/2025-11-25/server/tools',
);

/// Numbered lanes. Reverse paths are responses. A reader can isolate any step.
class Diagram {
  const Diagram(this.caption, this.lanes, this.steps);
  final String caption;
  final List<String> lanes;
  final List<(int, int, String)> steps;
}

class Exercise {
  const Exercise(
    this.prompt,
    this.sample,
    this.answer,
    this.error,
    this.template,
  );
  final String prompt, sample, answer, error, template;
}
