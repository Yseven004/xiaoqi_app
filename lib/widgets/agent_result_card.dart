import 'dart:async';

import 'package:a2ui_core/a2ui_core.dart';
import 'package:a2ui_flutter/a2ui_flutter.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:markdown/markdown.dart' as md;

import '../config/agent_surface_theme.dart';
import '../features/ai_study_annotation/domain/ai_chat_web_source.dart';
import '../services/agent_result_pdf.dart';
import 'agent_reply_markdown.dart';
import 'app_toast.dart';

typedef _ResultNode = ComponentNode<ComponentImplementation>;
typedef _ResultSurface = SurfaceModel<ComponentImplementation>;
typedef _MarkdownBuilder = Widget Function(BuildContext, String);
typedef _LinkResolver = Uri? Function(String);
typedef _PdfText = List<AgentResultPdfRow> Function(String);

const _resultComponents = {'Card', 'Row', 'Column', 'Text', 'Divider'};
const _headingVariants = {'h1', 'h2', 'h3', 'h4', 'h5'};
const _downloadIcon = 'assets/icons/chat_annotations/download.svg';
const _expandIcon = 'assets/images/home_composer_expand.svg';

/// Keeps the v0.9 schemas and legacy builders. Only result cards opt into the
/// Xiaoqi presentation overrides.
Iterable<ComponentImplementation> agentResultComponents(
  CatalogImplementation base,
) sync* {
  for (final component in base.components.values) {
    if (!_resultComponents.contains(component.name)) {
      yield component;
      continue;
    }
    yield ComponentImplementation(
      name: component.name,
      schema: component.schema,
      allowedParents: component.allowedParents,
      allowedChildren: component.allowedChildren,
      builder: (context, node, props, buildChild) {
        final scope = _ResultStyle.maybeOf(context);
        if (scope == null) {
          return component.builder(context, node, props, buildChild);
        }
        return switch (node.type) {
          'Card' => switch (props.child('child')) {
            final child? => buildChild(child),
            null => const SizedBox.shrink(),
          },
          'Column' => _resultColumn(
            context,
            props,
            buildChild,
            scope.headingId,
          ),
          'Row' => _resultRow(context, node, props, buildChild, component),
          'Text' => _resultText(
            context,
            node,
            props,
            scope,
            buildChild,
            component,
          ),
          'Divider' when props.string('axis') != 'vertical' => Divider(
            height: 1,
            color: Theme.of(context).colorScheme.outlineVariant,
          ),
          _ => component.builder(context, node, props, buildChild),
        };
      },
    );
  }
}

class _ResultStyle extends InheritedWidget {
  const _ResultStyle({
    required this.headingId,
    required this.buildMarkdown,
    required super.child,
  });

  final String? headingId;
  final _MarkdownBuilder? buildMarkdown;

  static _ResultStyle? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_ResultStyle>();

  @override
  bool updateShouldNotify(_ResultStyle oldWidget) =>
      headingId != oldWidget.headingId ||
      buildMarkdown != oldWidget.buildMarkdown;
}

Widget _resultColumn(
  BuildContext context,
  ComponentProps props,
  ChildWidgetBuilder buildChild,
  String? headingId,
) {
  final children = props
      .children('children')
      .where((node) => !node.isPlaceholder && node.instanceId != headingId)
      .toList(growable: false);
  return Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: switch (props.string('align')) {
      'start' => CrossAxisAlignment.start,
      'center' => CrossAxisAlignment.center,
      'end' => CrossAxisAlignment.end,
      _ => CrossAxisAlignment.stretch,
    },
    children: [
      for (var index = 0; index < children.length; index++) ...[
        if (index != 0 &&
            children[index - 1].type != 'Divider' &&
            children[index].type != 'Divider')
          if (children[index - 1].type == 'Row' &&
              children[index].type == 'Row')
            Divider(
              height: 1,
              color: Theme.of(context).colorScheme.outlineVariant,
            )
          else
            const SizedBox(height: 8),
        KeyedSubtree(
          key: NodeKey(children[index].instanceId),
          child: buildChild(children[index]),
        ),
      ],
    ],
  );
}

Widget _resultRow(
  BuildContext context,
  _ResultNode node,
  ComponentProps props,
  ChildWidgetBuilder buildChild,
  ComponentImplementation fallback,
) {
  final children = props
      .children('children')
      .where((child) => !child.isPlaceholder)
      .toList(growable: false);
  final defaultColumns =
      (children.length == 2 || children.length == 3) &&
      props.string('justify') == null &&
      (props.string('align') == null || props.string('align') == 'start') &&
      children.every(
        (child) =>
            (ComponentProps(child.props.value).number('weight') ?? 0) <= 0,
      );
  return Padding(
    padding: const EdgeInsets.symmetric(vertical: 7),
    child: defaultColumns
        ? Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 12,
            children: [
              for (var index = 0; index < children.length; index++)
                Flexible(
                  key: NodeKey(children[index].instanceId),
                  flex: index == 0 ? 1 : (children.length == 2 ? 3 : 2),
                  fit: FlexFit.tight,
                  child: buildChild(children[index]),
                ),
            ],
          )
        : fallback.builder(context, node, props, buildChild),
  );
}

Widget _resultText(
  BuildContext context,
  _ResultNode node,
  ComponentProps props,
  _ResultStyle scope,
  ChildWidgetBuilder buildChild,
  ComponentImplementation fallback,
) {
  if (node.instanceId == scope.headingId) return const SizedBox.shrink();
  final text = props.string('text') ?? '';
  final variant = props.string('variant');
  final markdown = scope.buildMarkdown;
  if (markdown == null) {
    return fallback.builder(context, node, props, buildChild);
  }
  final base = DefaultTextStyle.of(context).style;
  final style = _headingVariants.contains(variant)
      ? base.copyWith(
          fontWeight: FontWeight.w600,
          fontSize: (base.fontSize ?? 14) + 2,
        )
      : variant == 'caption'
      ? base.copyWith(
          fontSize: (base.fontSize ?? 14) - 1,
          color: Theme.of(context).colorScheme.onSurfaceVariant,
        )
      : base;
  return DefaultTextStyle(
    style: style,
    child: Builder(builder: (context) => markdown(context, text)),
  );
}

/// Renders a live or completed read-only result through the official surface.
class AgentResultCard extends StatefulWidget {
  const AgentResultCard({
    super.key,
    required this.surface,
    this.buildMarkdown,
    this.resolveLink,
    this.webSources = const [],
    this.showActions = true,
    this.buildPreview,
  }) : _preview = false;

  const AgentResultCard._preview({
    required this.surface,
    this.buildMarkdown,
    this.resolveLink,
    required this.webSources,
  }) : _preview = true,
       showActions = true,
       buildPreview = null;

  final SurfaceModel<ComponentImplementation> surface;
  final Widget Function(BuildContext, String)? buildMarkdown;
  final Uri? Function(String)? resolveLink;
  final List<AiChatWebSource> webSources;
  final bool showActions;
  final WidgetBuilder? buildPreview;
  final bool _preview;

  @override
  State<AgentResultCard> createState() => _AgentResultCardState();
}

class _AgentResultCardState extends State<AgentResultCard> {
  late NodeResolver<ComponentImplementation> _resolver;
  late void Function() _disposeTitleEffect;
  ({String text, String? id}) _title = (text: '结果卡片', id: null);
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _attach();
  }

  @override
  void didUpdateWidget(AgentResultCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.surface, widget.surface)) {
      _detach();
      _attach();
    }
  }

  void _attach() {
    _resolver = NodeResolver(widget.surface);
    var first = true;
    final resolver = _resolver;
    _disposeTitleEffect = effect(() {
      final title = _resultTitle(_resolver.rootNode.value);
      if (first) {
        _title = title;
      } else if (title != _title) {
        // A surface update can arrive while another widget is being built.
        scheduleMicrotask(() {
          if (mounted && identical(resolver, _resolver) && title != _title) {
            setState(() => _title = title);
          }
        });
      }
    });
    first = false;
  }

  void _detach() {
    _disposeTitleEffect();
    _resolver.dispose();
  }

  @override
  void dispose() {
    _detach();
    super.dispose();
  }

  Future<void> _download() async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      final root = _resolver.rootNode.peek();
      final rows = _pdfRows(
        root,
        _title.id,
        (text) => _pdfTextRows(text, widget.resolveLink, widget.webSources),
      );
      final saved = await saveAgentResultCardPdf(
        title: _title.text,
        rows: rows,
      );
      if (saved && mounted) AppToast.show(context, '已保存 PDF');
    } catch (_) {
      if (mounted) AppToast.show(context, 'PDF 保存失败，请重试');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _openPreview() {
    final source = widget;
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder:
            source.buildPreview ??
            (_) => AgentResultCard._preview(
              surface: source.surface,
              buildMarkdown: source.buildMarkdown,
              resolveLink: source.resolveLink,
              webSources: source.webSources,
            ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = agentSurfaceTheme(context);
    final colors = theme.colorScheme;
    final preview = widget._preview;
    final download = _ResultAction(
      asset: _downloadIcon,
      label: _saving ? '正在保存卡片' : '下载卡片',
      onPressed: _saving ? null : _download,
    );
    final card = DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: colors.outlineVariant),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          DecoratedBox(
            decoration: BoxDecoration(
              color: colors.surfaceContainerLow,
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(13),
              ),
            ),
            child: Padding(
              padding: const EdgeInsetsDirectional.only(start: 14, end: 4),
              child: Row(
                children: [
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Semantics(
                        header: true,
                        child: Text(
                          _title.text,
                          maxLines: preview ? null : 2,
                          overflow: preview ? null : TextOverflow.ellipsis,
                          style: theme.textTheme.titleSmall?.copyWith(
                            color: colors.onSurface,
                            fontSize: preview ? 20 : 16,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (!preview && widget.showActions) ...[
                    download,
                    _ResultAction(
                      asset: _expandIcon,
                      label: '放大预览',
                      onPressed: _openPreview,
                    ),
                  ],
                ],
              ),
            ),
          ),
          Padding(
            padding: EdgeInsets.all(preview ? 18 : 12),
            child: _ResultStyle(
              headingId: _title.id,
              buildMarkdown: widget.buildMarkdown,
              child: DefaultTextStyle(
                style: theme.textTheme.bodyMedium!.copyWith(
                  color: colors.onSurface,
                  fontSize: preview ? 17 : 14,
                  height: 1.5,
                ),
                child: A2uiSurface(surface: widget.surface),
              ),
            ),
          ),
        ],
      ),
    );
    return Theme(
      data: theme,
      child: preview
          ? Scaffold(
              backgroundColor: colors.surface,
              appBar: AppBar(
                centerTitle: true,
                backgroundColor: colors.surface,
                title: const Text('卡片预览'),
                leadingWidth: 112,
                leading: TextButton.icon(
                  onPressed: () => Navigator.of(context).maybePop(),
                  icon: const BackButtonIcon(),
                  label: const Text('返回对话'),
                ),
                actions: [download],
              ),
              body: SafeArea(
                top: false,
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(16),
                  child: card,
                ),
              ),
            )
          : card,
    );
  }
}

class _ResultAction extends StatelessWidget {
  const _ResultAction({
    required this.asset,
    required this.label,
    required this.onPressed,
  });

  final String asset;
  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: label,
    onPressed: onPressed,
    style: IconButton.styleFrom(
      minimumSize: const Size.square(48),
      tapTargetSize: MaterialTapTargetSize.padded,
      foregroundColor: Theme.of(context).colorScheme.onSurface,
    ),
    icon: Builder(
      builder: (context) => SvgPicture.asset(
        asset,
        width: 19,
        height: 19,
        colorFilter: ColorFilter.mode(
          IconTheme.of(context).color ??
              Theme.of(context).colorScheme.onSurface,
          BlendMode.srcIn,
        ),
      ),
    ),
  );
}

/// Replays one stored presentation surface. An expanded route owns a
/// separate processor, so a chat rebuild cannot invalidate its content.
class SavedAgentResultCard extends StatefulWidget {
  const SavedAgentResultCard({
    super.key,
    required this.envelopes,
    required this.catalog,
    required this.surfaceId,
    this.buildMarkdown,
    this.resolveLink,
    this.webSources = const [],
  }) : _preview = false;

  SavedAgentResultCard._preview(SavedAgentResultCard source)
    : envelopes = source.envelopes,
      catalog = source.catalog,
      surfaceId = source.surfaceId,
      buildMarkdown = source.buildMarkdown,
      resolveLink = source.resolveLink,
      webSources = source.webSources,
      _preview = true;

  final List<Map<String, dynamic>> envelopes;
  final CatalogImplementation catalog;
  final String surfaceId;
  final Widget Function(BuildContext, String)? buildMarkdown;
  final Uri? Function(String)? resolveLink;
  final List<AiChatWebSource> webSources;
  final bool _preview;

  @override
  State<SavedAgentResultCard> createState() => _SavedAgentResultCardState();
}

class _SavedAgentResultCardState extends State<SavedAgentResultCard> {
  late MessageProcessor<ComponentImplementation> _processor;
  _ResultSurface? _surface;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(SavedAgentResultCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.envelopes, widget.envelopes) ||
        !identical(oldWidget.catalog, widget.catalog) ||
        oldWidget.surfaceId != widget.surfaceId) {
      // Descendants detach from the old model at this frame boundary.
      final previous = _processor;
      WidgetsBinding.instance.addPostFrameCallback((_) => previous.dispose());
      _load();
    }
  }

  void _load() {
    final base = widget.catalog;
    final catalog = CatalogImplementation(
      id: base.id,
      components: [
        for (final component in base.components.values)
          if (_resultComponents.contains(component.name)) component,
      ],
      functions: [
        for (final function in base.functions.values)
          if (function.name != 'openUrl') function,
      ],
      definitions: base.definitions,
      schemaId: base.schemaId,
      themeSchema: base.themeSchema,
      protocolVersion: A2uiProtocolVersion.v0_9,
    );
    _processor = MessageProcessor<ComponentImplementation>(
      catalogs: [catalog],
      defaultVersion: A2uiProtocolVersion.v0_9,
      validationConfig: ValidationConfig.relaxed,
    );
    _surface = null;
    try {
      _processor.processMessages(widget.envelopes);
      final surface = _processor.model.getSurface(widget.surfaceId);
      if (surface != null &&
          surface.componentsModel.get(surface.rootId) != null) {
        _surface = surface;
      }
    } on A2uiError {
      // A malformed saved presentation cannot prevent reading the reply.
    }
  }

  @override
  void dispose() {
    _processor.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final surface = _surface;
    if (surface == null) return const SizedBox.shrink();
    final source = widget;
    return widget._preview
        ? AgentResultCard._preview(
            surface: surface,
            buildMarkdown: widget.buildMarkdown,
            resolveLink: widget.resolveLink,
            webSources: widget.webSources,
          )
        : AgentResultCard(
            surface: surface,
            buildMarkdown: widget.buildMarkdown,
            resolveLink: widget.resolveLink,
            webSources: widget.webSources,
            buildPreview: (_) => SavedAgentResultCard._preview(source),
          );
  }
}

final _markdownHeading = RegExp(r'^#{1,6}\s+(.+?)\s*#*$');
final _inlineLink = RegExp(r'\]\(|https?://|<a\s|\[\d+\]');

({String text, String? id}) _resultTitle(_ResultNode? node) {
  if (node == null || node.isPlaceholder) return (text: '结果卡片', id: null);
  var top = node;
  if (top.type == 'Card') {
    top = ComponentProps(top.props.value).child('child') ?? top;
  }
  if (top.type == 'Column') {
    top =
        ComponentProps(top.props.value)
            .children('children')
            .where((child) => !child.isPlaceholder)
            .firstOrNull ??
        top;
  }
  if (top.type != 'Text' || top.isPlaceholder) {
    return (text: '结果卡片', id: null);
  }
  final props = ComponentProps(top.props.value);
  final text = (props.string('text') ?? '').trim();
  if (text.isEmpty || text.contains('\n') || _inlineLink.hasMatch(text)) {
    return (text: '结果卡片', id: null);
  }
  final heading = _markdownHeading.firstMatch(text)?.group(1);
  if (heading == null && !_headingVariants.contains(props.string('variant'))) {
    return (text: '结果卡片', id: null);
  }
  final title = _pdfTextRows(heading ?? text, null, const [])
      .expand((row) => _joinPdfCells(row.cells))
      .map((run) => run.text)
      .join()
      .trim();
  return title.isEmpty
      ? (text: '结果卡片', id: null)
      : (text: title, id: top.instanceId);
}

List<AgentResultPdfRow> _pdfRows(
  _ResultNode? node,
  String? headingId,
  _PdfText pdfText,
) {
  if (node == null || node.isPlaceholder || node.instanceId == headingId) {
    return const [];
  }
  final props = ComponentProps(node.props.peek());
  return switch (node.type) {
    'Card' => _pdfRows(props.child('child'), headingId, pdfText),
    'Column' => [
      for (final child in props.children('children'))
        ..._pdfRows(child, headingId, pdfText),
    ],
    'Row' => [
      AgentResultPdfRow([
        for (final child in props.children('children'))
          if (!child.isPlaceholder && child.type != 'Divider')
            _pdfCell(child, headingId, pdfText),
      ]),
    ],
    'Text' => pdfText(props.string('text') ?? ''),
    _ => const [],
  };
}

List<AgentResultPdfRun> _pdfCell(
  _ResultNode node,
  String? headingId,
  _PdfText pdfText,
) {
  final texts = <List<AgentResultPdfRun>>[];
  void collect(_ResultNode current) {
    if (current.isPlaceholder || current.instanceId == headingId) return;
    final props = ComponentProps(current.props.peek());
    if (current.type == 'Text') {
      for (final row in pdfText(props.string('text') ?? '')) {
        final runs = _joinPdfCells(row.cells);
        if (runs.isNotEmpty) texts.add(runs);
      }
    } else if (props.child('child') case final child?) {
      collect(child);
    } else {
      for (final child in props.children('children')) {
        collect(child);
      }
    }
  }

  collect(node);
  return [
    for (var index = 0; index < texts.length; index++) ...[
      if (index != 0) AgentResultPdfRun('\n'),
      ...texts[index],
    ],
  ];
}

/// Translates the same numbered citations as GptMarkdown to links in export.
class _NumberedSourceSyntax extends md.InlineSyntax {
  _NumberedSourceSyntax(this.sources) : super(r'\[(\d+)\](?!\(|\[)');

  final List<AiChatWebSource> sources;

  @override
  bool onMatch(md.InlineParser parser, Match match) {
    final number = int.tryParse(match[1]!);
    if (number == null || number < 1 || number > sources.length) {
      parser.addNode(md.Text(match[0]!));
    } else {
      final source = sources[number - 1];
      parser.addNode(
        md.Element.text(
          'a',
          source.title.trim().isEmpty ? match[0]! : source.title,
        )..attributes['href'] = source.url,
      );
    }
    return true;
  }
}

List<AgentResultPdfRow> _pdfTextRows(
  String text,
  _LinkResolver? resolveLink,
  List<AiChatWebSource> webSources,
) {
  final document = md.Document(
    extensionSet: md.ExtensionSet.gitHubFlavored,
    encodeHtml: false,
    inlineSyntaxes: [
      if (webSources.isNotEmpty) _NumberedSourceSyntax(webSources),
    ],
  );
  final blocks = document.parseLines(
    linkKnownRepositories(text, webSources).split('\n'),
  );
  final rows = <AgentResultPdfRow>[];
  var paragraph = <AgentResultPdfRun>[];
  void finishParagraph() {
    if (paragraph.isEmpty) return;
    rows.add(AgentResultPdfRow([paragraph]));
    paragraph = [];
  }

  for (final block in blocks) {
    if (block is md.Element && block.tag == 'table') {
      finishParagraph();
      rows.addAll(_pdfTableRows(block, resolveLink));
    } else {
      if (paragraph.isNotEmpty) paragraph.add(const AgentResultPdfRun('\n'));
      _appendPdfRuns(block, paragraph, resolveLink);
    }
  }
  finishParagraph();
  return rows;
}

Iterable<AgentResultPdfRow> _pdfTableRows(
  md.Element table,
  _LinkResolver? resolveLink,
) sync* {
  for (final group in (table.children ?? const []).whereType<md.Element>()) {
    for (final row in (group.children ?? const []).whereType<md.Element>()) {
      if (row.tag != 'tr') continue;
      final cells = <List<AgentResultPdfRun>>[];
      for (final cell in (row.children ?? const []).whereType<md.Element>()) {
        if (cell.tag != 'td' && cell.tag != 'th') continue;
        final runs = <AgentResultPdfRun>[];
        _appendPdfRuns(cell, runs, resolveLink);
        cells.add(runs);
      }
      if (cells.isNotEmpty) yield AgentResultPdfRow(cells);
    }
  }
}

List<AgentResultPdfRun> _joinPdfCells(List<List<AgentResultPdfRun>> cells) => [
  for (var index = 0; index < cells.length; index++) ...[
    if (index != 0) const AgentResultPdfRun(' | '),
    ...cells[index],
  ],
];

void _appendPdfRuns(
  md.Node node,
  List<AgentResultPdfRun> runs,
  _LinkResolver? resolveLink,
) {
  if (node is md.Element) {
    if (node.tag == 'a') {
      final href = node.attributes['href'];
      runs.add(
        AgentResultPdfRun(
          node.textContent,
          url: href == null ? null : resolveLink?.call(href),
        ),
      );
      return;
    }
    if (node.tag == 'img') {
      final label = node.attributes['alt']?.trim();
      if (label != null && label.isNotEmpty) runs.add(AgentResultPdfRun(label));
      return;
    }
    if (node.tag == 'br') {
      runs.add(AgentResultPdfRun('\n'));
      return;
    }
    if (node.tag == 'table') {
      // When table markup is itself nested in a prose block, keep its
      // cells separated rather than joining adjacent words.
      runs.add(const AgentResultPdfRun('\n'));
      for (final row in _pdfTableRows(node, resolveLink)) {
        runs
          ..addAll(_joinPdfCells(row.cells))
          ..add(const AgentResultPdfRun('\n'));
      }
      return;
    }
    final children = node.children;
    if (children != null) {
      for (final child in children) {
        _appendPdfRuns(child, runs, resolveLink);
      }
      if (node.tag == 'li') runs.add(AgentResultPdfRun('\n'));
      return;
    }
  }
  if (node.textContent.isNotEmpty) {
    runs.add(AgentResultPdfRun(node.textContent));
  }
}
