import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:gpt_markdown/gpt_markdown.dart';

import '../features/ai_study_annotation/domain/ai_chat_web_source.dart';
import '../features/capabilities/presentation/capability_inline_label.dart';
import '../models/agent_material_evidence.dart';

const _linkInk = Color(0xFF2467C9);

String _shortLabel(String value, {int limit = 28}) {
  final label = value.replaceAll(RegExp(r'\s+'), ' ').trim();
  return label.runes.length <= limit
      ? label
      : '${String.fromCharCodes(label.runes.take(limit - 1))}…';
}

String agentMaterialCitationLabel(AgentMaterialEvidence source, int? bookId) {
  final page = source.page;
  final location = page != null
      ? '第 $page 页'
      : _shortLabel(source.locator, limit: 16);
  // Both progressive book preparation and original reading-task imports use
  // this namespace. A separately attached PDF keeps its name for disambiguation.
  final isBook =
      bookId != null && source.materialId.startsWith('reading-book-');
  if (isBook) {
    if (location.isNotEmpty) return location;
    return source.chapterId == null ? '原文' : '本章';
  }
  final name = _shortLabel(
    source.title.replaceAll('\\', '/').split('/').last,
    limit: location.isEmpty ? 24 : 14,
  );
  return [
    name.isEmpty ? '文件' : name,
    if (location.isNotEmpty) location,
  ].join(' · ');
}

const _callMarker = '\uE002';
final _protectedMarkdown = RegExp(
  r'`{3}[\s\S]*?(?:`{3}|$)|~{3}[\s\S]*?(?:~{3}|$)|`[^`\n]*`|!?\[[^\]\n]*\]\([^\n]*?\)|https?://\S+',
);

String? _githubRepositorySlug(String url) {
  final uri = Uri.tryParse(url);
  if (uri == null ||
      !const {'http', 'https'}.contains(uri.scheme) ||
      uri.host != 'github.com' ||
      uri.userInfo.isNotEmpty ||
      uri.pathSegments.length != 2) {
    return null;
  }
  final owner = uri.pathSegments[0];
  final repo = uri.pathSegments[1].replaceFirst(RegExp(r'\.git$'), '');
  if (!RegExp(r'^[A-Za-z0-9-]+/[A-Za-z0-9_.-]+$').hasMatch('$owner/$repo') ||
      const {
        'topics',
        'orgs',
        'users',
        'collections',
        'sponsors',
      }.contains(owner)) {
    return null;
  }
  return '$owner/$repo';
}

/// Restores links in older replies that name an exact, recorded repository.
String linkKnownRepositories(String text, List<AiChatWebSource> sources) {
  if (sources.isEmpty) return text;
  final bySlug = <String, String>{};
  for (final source in sources) {
    final slug = _githubRepositorySlug(source.url);
    if (slug != null) bySlug.putIfAbsent(slug.toLowerCase(), () => source.url);
  }
  if (bySlug.isEmpty) return text;
  return text.splitMapJoin(
    _protectedMarkdown,
    onMatch: (match) {
      final span = match[0]!;
      if (!span.startsWith('`') || span.startsWith('``')) return span;
      final slug = span.substring(1, span.length - 1);
      final url = bySlug[slug.toLowerCase()];
      if (url == null || text.contains(']($url)')) return span;
      return '[$slug]($url)';
    },
  );
}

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
      if ((index == 0 || text[index - 1] != _callMarker) &&
          !protected.any((span) => span.start <= index && index < span.end))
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
    if (name is! String ||
        name.isEmpty ||
        !const {'skill', 'plugin', 'mcp'}.contains(row['capability_kind']))
      continue;
    if (_explicitUse(answer, name) ||
        commentary.any((block) => block.contains(name)))
      continue;
    // Show the capability at its call position without a result row.
    if (!blocks.contains('$_callMarker$name')) blocks.add('$_callMarker$name');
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

Widget _siteIcon(Uri uri, AiChatWebSource? source, double size) {
  if (uri.host == 'github.com') {
    return SvgPicture.asset(
      'assets/icons/extension_market/github.svg',
      width: size,
      height: size,
    );
  }
  final globe = SvgPicture.asset(
    'assets/icons/capabilities/web_search.svg',
    width: size,
    height: size,
    colorFilter: const ColorFilter.mode(_linkInk, BlendMode.srcIn),
  );
  final icon = Uri.tryParse(source?.siteIcon ?? '');
  if (icon == null ||
      icon.scheme != 'https' ||
      icon.host != uri.host ||
      icon.userInfo.isNotEmpty ||
      icon.port != 443) {
    return globe;
  }
  return Image.network(
    icon.toString(),
    width: size,
    height: size,
    fit: BoxFit.contain,
    frameBuilder: (_, child, frame, synchronous) =>
        synchronous || frame != null ? child : globe,
    errorBuilder: (_, _, _) => globe,
  );
}

Uri? _webUri(String target) {
  final uri = Uri.tryParse(target);
  return uri != null &&
          const {'http', 'https'}.contains(uri.scheme) &&
          uri.host.isNotEmpty &&
          uri.userInfo.isEmpty
      ? uri
      : null;
}

String _webLabel(Uri uri, AiChatWebSource? source, String suppliedLabel) {
  final slug = _githubRepositorySlug(uri.toString());
  if (slug != null) return _shortLabel('GitHub · ${slug.split('/').last}');
  final label = suppliedLabel.trim();
  if (label.isNotEmpty && _webUri(label) == null) return _shortLabel(label);
  final title = source?.title.trim() ?? '';
  if (title.isNotEmpty && _webUri(title) == null && title != '网页来源') {
    return _shortLabel(title);
  }
  final site = source?.siteName.trim() ?? '';
  return _shortLabel(site.isEmpty ? uri.host : site);
}

InlineSpan agentNumberedSourceSpan(
  SourceTagBuildDetails tag,
  List<AiChatWebSource> sources,
) {
  final number = int.tryParse(tag.id);
  if (number == null || number < 1 || number > sources.length)
    return TextSpan(text: '[${tag.id}]');
  final source = sources[number - 1];
  final uri = _webUri(source.url);
  if (uri == null) return TextSpan(text: '[${tag.id}]');
  final label = _webLabel(uri, source, '');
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
              child: _siteIcon(uri, source, tag.style.fontSize ?? 16),
            ),
            TextSpan(text: ' $label'),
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
  int? linkedBookId,
  InlineSpan Function(LinkBuildDetails)? fallback,
}) {
  final material = materials.where((m) => m.url == link.url).firstOrNull;
  final source = web.where((s) => s.url == link.url).firstOrNull;
  final uri = _webUri(link.url);
  if (material == null && uri == null) {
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
  final title = material != null
      ? agentMaterialCitationLabel(material, linkedBookId)
      : _webLabel(
          uri!,
          source,
          link.isAutolink || source != null && source.title.length <= 28
              ? ''
              : link.label,
        );
  final iconSize = (link.style.fontSize ?? 16) * .85;
  return link.defaultSpan(
    style: link.style.copyWith(decoration: TextDecoration.none),
    children: [
      WidgetSpan(
        alignment: PlaceholderAlignment.middle,
        child: ExcludeSemantics(
          child: material == null
              ? _siteIcon(uri!, source, iconSize)
              : SvgPicture.asset(
                  'assets/icons/extension_market/detail/file-text.svg',
                  width: iconSize,
                  height: iconSize,
                  colorFilter: const ColorFilter.mode(
                    _linkInk,
                    BlendMode.srcIn,
                  ),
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
