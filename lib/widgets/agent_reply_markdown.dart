import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:gpt_markdown/gpt_markdown.dart';

import '../features/ai_study_annotation/domain/ai_chat_web_source.dart';
import '../features/capabilities/presentation/capability_inline_label.dart';
import '../features/capabilities/presentation/skill_presentation.dart';
import '../models/agent_material_evidence.dart';
import 'site_favicon.dart';
import 'task_artifact_links.dart';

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

typedef _EventIdentity = (Object?, Object?, Object?, Object?, Object?);

_EventIdentity _eventIdentity(Map<String, Object?> row) => (
  row['capability_kind'],
  row['capability_id'],
  row['version_id'],
  row['component_id'],
  row['capability_name'],
);

Set<String> _ambiguousCapabilityNames(List<Map<String, Object?>> rows) {
  final first = <String, _EventIdentity>{};
  final ambiguous = <String>{};
  for (final row in rows) {
    final name = row['capability_name'];
    if (row['kind'] != 'event' || name is! String || name.isEmpty) continue;
    final identity = _eventIdentity(row);
    if (first.putIfAbsent(name, () => identity) != identity)
      ambiguous.add(name);
  }
  return ambiguous;
}

String markAgentActivityMentions(String text, List<Map<String, Object?>> rows) {
  // Mark after question offsets are resolved. A source URL or code sample
  // stays literal, including when it happens to contain a capability name.
  final protected = _protectedMarkdown.allMatches(text).toList();
  final insertions = <int>{};
  final ambiguous = _ambiguousCapabilityNames(rows);
  final commentary = rows
      .where((row) => row['kind'] == 'commentary')
      .map((r) => r['text'])
      .whereType<String>();
  for (final event in rows) {
    final name = event['capability_name'];
    if (event['kind'] != 'event' ||
        event['capability_kind'] == null ||
        name is! String ||
        name.isEmpty ||
        ambiguous.contains(name))
      continue;
    final lines = [
      ...commentary.where((line) => line.contains(name)),
      if (event['text'] case final String detail when detail.isNotEmpty)
        detail.contains(name) ? detail : '$detail · $name',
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

/// Only allow the public event schema here. No tool arguments or model internals.
List<Map<String, Object?>> publicProcessRows(
  List<Map<String, Object?>> events,
) {
  final rows = <Map<String, Object?>>[];
  for (final event in events) {
    if (!const {'event', 'commentary'}.contains(event['kind']) ||
        event['source'] == 'model_reasoning' ||
        event['type'] == 'thinking_update' ||
        event['type'] == 'reasoning_update' ||
        event['text'] is! String)
      continue;
    final previous = rows.lastOrNull;
    if (previous != null &&
        event['text'] == previous['text'] &&
        _eventIdentity(event) == _eventIdentity(previous) &&
        event['status'] == previous['status'] &&
        const {'completed', 'succeeded'}.contains(event['status']))
      continue;
    rows.add(event);
  }
  return rows;
}

String processLine(Map<String, Object?> row) {
  final text = row['text'].toString().replaceAll(RegExp(r'\s+'), ' ').trim();
  final compact = text.characters.take(88).toString();
  final line = compact == text ? text : '$compact…';
  final name = row['capability_name'];
  if (row['kind'] != 'event' ||
      name is! String ||
      name.isEmpty ||
      row['capability_kind'] == null)
    return line;
  if (line.contains(name)) return line.replaceFirst(name, '$_callMarker$name');
  return '$line · $_callMarker$name';
}

/// The answer owns its text. Public progress belongs to the disclosure,
/// including tools that have no natural mention in the answer.
String presentedAgentReply(String answer, List<Map<String, Object?>> rows) =>
    answer;

class ReplyCapabilityScope extends InheritedWidget {
  const ReplyCapabilityScope({
    super.key,
    required this.insert,
    required super.child,
  });
  final Future<String?> Function(Map<String, Object?> selection) insert;
  @override
  bool updateShouldNotify(ReplyCapabilityScope oldWidget) =>
      insert != oldWidget.insert;
}

class _ReplyTag extends StatefulWidget {
  const _ReplyTag({
    required this.selection,
    required this.toolName,
    required this.style,
  });
  final Map<String, Object?> selection;
  final String? toolName;
  final TextStyle style;
  @override
  State<_ReplyTag> createState() => _ReplyTagState();
}

class _ReplyTagState extends State<_ReplyTag> {
  String? _error;
  bool _busy = false;
  @override
  void didUpdateWidget(_ReplyTag oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selection['id'] != widget.selection['id']) _error = null;
  }

  @override
  Widget build(BuildContext context) {
    final target = context
        .dependOnInheritedWidgetOfExactType<ReplyCapabilityScope>();
    final label = InstalledCapabilityInlineLabel(
      selection: widget.selection,
      toolName: widget.toolName,
      style: widget.style,
      onTap: target == null
          ? null
          : () async {
              if (_busy) return;
              _busy = true;
              final selection = widget.selection;
              try {
                final error = await target.insert(selection);
                if (mounted && widget.selection['id'] == selection['id'])
                  setState(() => _error = error);
              } finally {
                _busy = false;
              }
            },
    );
    return _error == null
        ? label
        : Wrap(
            children: [
              label,
              Text(_error!, style: Theme.of(context).textTheme.bodySmall),
            ],
          );
  }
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
      pattern: RegExp(
        '$_callMarker(?:(\\d+)$_callMarker)?(${names.map(RegExp.escape).join('|')})',
      ),
      builder: (context, match, style) {
        final name = match.group(2)!;
        final index = int.tryParse(match.group(1) ?? '');
        final row =
            index != null &&
                index >= 0 &&
                index < rows.length &&
                rows[index]['capability_name'] == name
            ? rows[index]
            : labels[name]!;
        final kind = row['capability_kind'];
        final id = row['capability_id'];
        // Installed skills are identified by package version and component.
        // Host-provided skill events carry the catalog ID directly.
        final catalogSkill =
            kind == 'skill' &&
            row['version_id'] == null &&
            row['component_id'] == null &&
            id is String &&
            marketCatalogIconPath(id) != null;
        final widget = const {'skill', 'plugin', 'mcp'}.contains(kind)
            ? _ReplyTag(
                selection: {
                  'id': id,
                  'type': catalogSkill ? 'builtin_skill' : kind,
                  if (row['component_id'] == null)
                    'display_name': row['capability_name'],
                  'name': row['capability_name'],
                  if (row['component_id'] != null)
                    'component_id': row['component_id'],
                  if (row['version_id'] != null)
                    'version_id': row['version_id'],
                  if (row['catalog_id'] != null)
                    'catalog_id': row['catalog_id'],
                },
                toolName: name == row['capability_name']
                    ? null
                    : row['tool_name'] as String?,
                style: style,
              )
            : CapabilityInlineLabel(
                name: name,
                role: '工具',
                style: style,
                color: CapabilityInlineLabel.skillInk,
                iconBuilder: (size) => SvgPicture.asset(
                  'assets/images/reading_sidebar_wrench.svg',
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
    return Padding(
      padding: const EdgeInsets.only(right: 4),
      child: SvgPicture.asset(
        'assets/icons/extension_market/github.svg',
        width: size,
        height: size,
      ),
    );
  }
  return SiteFavicon(
    page: uri,
    declaredIcon: source?.siteIcon ?? '',
    size: size,
    fallback: const SizedBox.shrink(),
    trailingSpace: 4,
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
              child: _siteIcon(uri, source, (tag.style.fontSize ?? 16) * .85),
            ),
            TextSpan(text: label),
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
  final file = TaskArtifactLinks.resolve(
    link.context,
    link.url,
    label: link.label,
    style: link.style,
  );
  if (file != null) return file;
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
      : link.isAutolink ||
            _webUri(link.label) != null ||
            link.label.trim().isEmpty
      ? _webLabel(uri!, source, '')
      : link.label.trim();
  final standalone =
      material != null || link.isAutolink || _webUri(link.label) != null;
  final iconSize = (link.style.fontSize ?? 16) * .85;
  return link.defaultSpan(
    style: link.style.copyWith(decoration: TextDecoration.none),
    children: [
      if (standalone)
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
        text: material == null ? title : '\u00a0$title',
        style: link.style.copyWith(
          color: _linkInk,
          decoration: TextDecoration.none,
        ),
      ),
    ],
  );
}
