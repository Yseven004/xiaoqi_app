import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:gpt_markdown/gpt_markdown.dart';

import '../features/ai_study_annotation/domain/ai_chat_web_source.dart';
import '../features/capabilities/presentation/capability_inline_label.dart';
import '../models/agent_material_evidence.dart';

const _linkInk = Color(0xFF2467C9);

const _callMarker = '\uE002';
final _protectedMarkdown = RegExp(
  r'`{3}[\s\S]*?(?:`{3}|$)|~{3}[\s\S]*?(?:~{3}|$)|`[^`\n]*`|!?\[[^\]\n]*\]\([^\n]*?\)|https?://\S+',
);

bool _explicitUse(String text, String name) => RegExp(
  '(?:调用|选用|使用|采用|我会用|我用|再用|通过)[「『《“\\s]*${RegExp.escape(name)}',
).hasMatch(text);

String _activityText(Map<String, Object?> row, String name) {
  final text = row['text'] as String;
  return text.contains(name) ? text : '$text · $name';
}

String markAgentActivityMentions(String text, List<Map<String, Object?>> rows) {
  // Mark after question offsets are resolved. A source URL or code sample
  // stays literal, including when it happens to contain a capability name.
  text = text.replaceAll(_callMarker, '');
  final protected = _protectedMarkdown.allMatches(text).toList();
  final insertions = <int>{};
  final commentary = rows
      .where((row) => row['kind'] == 'commentary')
      .map((r) => r['text'])
      .whereType<String>();
  for (final event in rows) {
    final name = event['capability_name'];
    if (event['kind'] != 'event' ||
        event['capability_kind'] == null ||
        name is! String ||
        name.isEmpty)
      continue;
    final lines = [
      ...commentary.where((line) => line.contains(name)),
      _activityText(event, name),
    ];
    for (final line in lines) {
      final start = text.indexOf(line);
      if (start >= 0) {
        final index = start + line.indexOf(name);
        if (!protected.any((span) => span.start <= index && index < span.end))
          insertions.add(index);
      }
    }
    final direct = RegExp(
      '(?:调用|选用|使用|采用|我会用|我用|再用|通过)[「『《“\\s]*(${RegExp.escape(name)})',
    ).firstMatch(text);
    if (direct != null) {
      final index = direct.end - name.length;
      if (!protected.any((span) => span.start <= index && index < span.end))
        insertions.add(index);
    }
  }
  for (final offset in insertions.toList()..sort((a, b) => b.compareTo(a))) {
    text = text.replaceRange(offset, offset, _callMarker);
  }
  return text;
}

/// Build one public sequence from the native tool-loop events and answer.
/// Question interruption preambles may already be present in the answer.
String presentedAgentReply(String answer, List<Map<String, Object?>> rows) {
  final blocks = <String>[];
  var remainder = answer.trimLeft();
  final seenMessages = <String>{};
  final commentary = rows
      .where((row) => row['kind'] == 'commentary')
      .map((r) => r['text'])
      .whereType<String>();
  for (final row in rows) {
    final text = row['text'];
    if (text is! String || text.isEmpty) continue;
    if (row['kind'] == 'commentary') {
      final id = row['public_message_id'];
      if (id is String && !seenMessages.add(id)) continue;
      blocks.add(text);
      if (remainder.startsWith(text))
        remainder = remainder.substring(text.length).trimLeft();
      continue;
    }
    final name = row['capability_name'];
    if (name is! String || name.isEmpty || row['capability_kind'] == null)
      continue;
    if (_explicitUse(answer, name) ||
        commentary.any((block) => block.contains(name)))
      continue;
    // An unmatched activity remains at the place where it occurred.
    blocks.add(_activityText(row, name));
  }
  if (blocks.isEmpty) return answer;
  return [...blocks, if (remainder.isNotEmpty) remainder].join('\n\n');
}

List<InlinePattern> agentCapabilityPatterns(List<Map<String, Object?>> rows) {
  final labels = <String, Map<String, Object?>>{};
  for (final row in rows) {
    final name = row['capability_name'];
    if (name is! String ||
        name.isEmpty ||
        row['capability_kind'] == null ||
        row['kind'] != 'event')
      continue;
    final tool = row['tool_name'];
    if (tool is String && tool.isNotEmpty && tool != name)
      labels['$name · $tool'] = row;
    labels[name] = row;
  }
  if (labels.isEmpty) return const [];
  final names = labels.keys.toList()
    ..sort((a, b) => b.length.compareTo(a.length));
  return [
    InlinePattern(
      pattern: RegExp('$_callMarker(${names.map(RegExp.escape).join('|')})'),
      builder: (context, match, style) {
        final name = match.group(1)!;
        final row = labels[name]!;
        final kind = row['capability_kind'];
        final widget = kind == 'skill' || kind == 'plugin'
            ? InstalledCapabilityInlineLabel(
                selection: {
                  'id': row['capability_id'],
                  'type': kind,
                  'display_name': name,
                  'name': name,
                  if (row['version_id'] != null)
                    'version_id': row['version_id'],
                },
                style: style,
              )
            : CapabilityInlineLabel(
                name: name,
                role: kind == 'mcp' ? 'MCP 工具' : '工具',
                style: style,
                color: CapabilityInlineLabel.skillInk,
                iconBuilder: (size) => SvgPicture.asset(
                  kind == 'mcp'
                      ? 'assets/icons/capabilities/mcp_connector.svg'
                      : 'assets/images/reading_sidebar_wrench.svg',
                  width: size,
                  height: size,
                  colorFilter: const ColorFilter.mode(
                    CapabilityInlineLabel.skillInk,
                    BlendMode.srcIn,
                  ),
                ),
              );
        return WidgetSpan(
          alignment: PlaceholderAlignment.middle,
          child: widget,
        );
      },
    ),
  ];
}

bool hasInlineWebSources(String text, List<AiChatWebSource> sources) =>
    sources.indexed.any(
      (entry) =>
          text.contains('](${entry.$2.url})') ||
          text.contains('<${entry.$2.url}>') ||
          text.contains('[${entry.$1 + 1}]'),
    );

InlineSpan agentNumberedSourceSpan(
  SourceTagBuildDetails tag,
  List<AiChatWebSource> sources,
) {
  final number = int.tryParse(tag.id);
  if (number == null || number < 1 || number > sources.length)
    return TextSpan(text: '[${tag.id}]');
  final source = sources[number - 1];
  return tag.asWidgetSpan(
    Semantics(
      link: true,
      label: source.title,
      excludeSemantics: true,
      child: Text.rich(
        TextSpan(
          children: [
            WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              child: SvgPicture.asset(
                'assets/icons/extension_market/detail/external.svg',
                width: tag.style.fontSize ?? 16,
                height: tag.style.fontSize ?? 16,
                colorFilter: const ColorFilter.mode(_linkInk, BlendMode.srcIn),
              ),
            ),
            TextSpan(text: ' ${source.title}'),
          ],
        ),
        style: tag.style.copyWith(
          color: _linkInk,
          decoration: TextDecoration.none,
        ),
      ),
    ),
  );
}

InlineSpan agentSourceSpan(
  LinkBuildDetails link,
  List<AiChatWebSource> web,
  List<AgentMaterialEvidence> materials, {
  InlineSpan Function(LinkBuildDetails)? fallback,
}) {
  final material = materials.where((m) => m.url == link.url).firstOrNull;
  final source = web.where((s) => s.url == link.url).firstOrNull;
  if (material == null && source == null) {
    if (link.url.startsWith('pi-source:')) {
      return WidgetSpan(
        alignment: PlaceholderAlignment.baseline,
        baseline: TextBaseline.alphabetic,
        child: Text(
          link.label,
          style: link.style.copyWith(
            color: Theme.of(link.context).colorScheme.onSurface,
            decoration: TextDecoration.none,
          ),
        ),
      );
    }
    return fallback?.call(link) ?? link.defaultSpan();
  }
  final title = material?.label ?? source!.title;
  return link.defaultSpan(
    style: link.style.copyWith(decoration: TextDecoration.none),
    children: [
      WidgetSpan(
        alignment: PlaceholderAlignment.middle,
        child: ExcludeSemantics(
          child: SvgPicture.asset(
            material != null
                ? 'assets/icons/extension_market/detail/file-text.svg'
                : 'assets/icons/extension_market/detail/external.svg',
            width: link.style.fontSize ?? 16,
            height: link.style.fontSize ?? 16,
            colorFilter: const ColorFilter.mode(_linkInk, BlendMode.srcIn),
          ),
        ),
      ),
      TextSpan(
        text: ' $title',
        style: link.style.copyWith(
          color: _linkInk,
          decoration: TextDecoration.none,
        ),
      ),
    ],
  );
}
