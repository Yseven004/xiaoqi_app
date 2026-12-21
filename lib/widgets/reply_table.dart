import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:gpt_markdown/gpt_markdown.dart';
import 'package:markdown/markdown.dart' as md;

import '../features/capabilities/data/capability_cloud_sync.dart';
import 'companion_annotation_sheet.dart' show guardPrivateAnnotationContent;
import 'task_artifact_links.dart';
import 'reply_content_action.dart';
import 'pi_press_theme.dart';
import 'learning_controls.dart' show isLearningTablet;

// A short plain lead-in belongs on the same line as the two actions. Leave
// annotated text, rich paragraphs and ambiguous/multiple tables untouched.
({String text, TableBuilder builder}) replyTableLayout(
  String text, {
  bool keepSource = false,
}) {
  final original = (text: text, builder: buildReplyTable);
  if (keepSource || !text.contains('|')) return original;
  final match = RegExp(
    r'^([\p{L}\p{N} ，、。,.（）()]{1,32}[：:])[ \t]*\r?\n\s*(?=\|)',
    unicode: true,
  ).firstMatch(text);
  if (match == null) return original;
  final body = text.substring(match.end);
  final nodes = md.Document(
    extensionSet: md.ExtensionSet.gitHubFlavored,
  ).parseLines(body.split('\n'));
  final tables = nodes.whereType<md.Element>().where(
    (node) => node.tag == 'table',
  );
  if (tables.length != 1 || tables.first != nodes.first) return original;
  return (
    text: body,
    builder: (context, rows, style, config) =>
        _replyTable(context, rows, style, config, match[1]),
  );
}

Widget buildReplyTable(
  BuildContext context,
  List<CustomTableRow> rows,
  TextStyle style,
  GptMarkdownConfig config,
) => _replyTable(context, rows, style, config, null);

Widget _replyTable(
  BuildContext context,
  List<CustomTableRow> rows,
  TextStyle style,
  GptMarkdownConfig config,
  String? lead,
) {
  if (rows.isEmpty || rows.first.fields.isEmpty) return const SizedBox.shrink();
  final source = context.widget is GptMarkdown
      ? context.widget as GptMarkdown
      : context.findAncestorWidgetOfExactType<GptMarkdown>();
  final labels = [
    for (final row in rows) [for (final cell in row.fields) cell.data.trim()],
  ];
  return ReplyTable(
    rows: labels,
    lead: lead,
    linkedCells: _linkedCells(source?.data ?? '', labels),
    style: style,
    markdown: config,
  );
}

// gpt_markdown 1.3.0 passes only _plainText to TableBuilder. Recover links
// from the enclosing Markdown only if this exact table is unambiguous. The
// original labels still drive copy, accessible text and column measurement.
Map<(int, int), String> _linkedCells(String source, List<List<String>> labels) {
  if (!source.contains('](') && !source.contains('http')) return const {};
  final doc = md.Document(
    extensionSet: md.ExtensionSet.gitHubWeb,
    encodeHtml: false,
  );
  final links = <(int, int), String>{};
  var matched = false;
  String markup(md.Node node) {
    if (node is! md.Element) return node.textContent;
    if (node.tag == 'a' && node.attributes['href'] != null) {
      final label = node.textContent.replaceAll(']', r'\]');
      return '[$label](${node.attributes['href']})';
    }
    return node.children?.map(markup).join() ?? '';
  }

  for (final table
      in doc.parseLines(source.split('\n')).whereType<md.Element>()) {
    if (table.tag != 'table') continue;
    final rows = [
      for (final section in table.children!.whereType<md.Element>())
        for (final row in section.children!.whereType<md.Element>())
          row.children!.whereType<md.Element>().toList(),
    ];
    if (rows.length != labels.length ||
        !rows.indexed.every(
          (entry) =>
              entry.$2.length == labels[entry.$1].length &&
              entry.$2.indexed.every(
                (cell) =>
                    cell.$2.textContent.trim() == labels[entry.$1][cell.$1],
              ),
        )) {
      continue;
    }
    if (matched) return const {};
    matched = true;
    for (final (i, row) in rows.indexed) {
      for (final (j, cell) in row.indexed) {
        final value = markup(cell);
        if (value != labels[i][j] && value.contains('](')) {
          links[(i, j)] = value;
        }
      }
    }
  }
  return links;
}

class ReplyTable extends StatefulWidget {
  const ReplyTable({
    super.key,
    required this.rows,
    required this.style,
    this.lead,
    this.full = false,
    this.cellBuilder,
    this.markdown,
    this.linkedCells = const {},
  });

  final List<List<String>> rows;
  final TextStyle style;
  final String? lead;
  final bool full;
  final Widget Function(int row, int column, Widget cell)? cellBuilder;
  // Only reply tables interpret Markdown. Spreadsheet formulas and text are inert.
  final GptMarkdownConfig? markdown;
  final Map<(int, int), String> linkedCells;

  @override
  State<ReplyTable> createState() => _ReplyTableState();
}

class _ReplyTableState extends State<ReplyTable> {
  final _scroll = ScrollController(keepScrollOffset: false);
  bool _expanded = false;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _copy() => Clipboard.setData(
    ClipboardData(
      text: widget.rows
          .map(
            (row) => row
                .map((s) => s.replaceAll(RegExp(r'[\t\r\n]+'), ' '))
                .join('\t'),
          )
          .join('\n'),
    ),
  );

  void _open() {
    final rows = widget.rows;
    final style = widget.style;
    final config = widget.markdown;
    final linkedCells = widget.linkedCells;
    final files = context.getInheritedWidgetOfExactType<TaskArtifactLinks>();
    final revision = CapabilityCloudSync.instance.emailSessionRevision.value;
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (context) {
          final page = Scaffold(
            appBar: AppBar(title: const Text('表格')),
            body: SafeArea(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: ReplyTable(
                  rows: rows,
                  style: style,
                  full: true,
                  markdown: config,
                  linkedCells: linkedCells,
                ),
              ),
            ),
          );
          return guardPrivateAnnotationContent(
            revision,
            files == null
                ? page
                : TaskArtifactLinks(
                    files: files.files,
                    onOpen: files.onOpen,
                    child: page,
                  ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final columns = widget.rows.fold<int>(
        0,
        (length, row) => math.max(length, row.length),
      );
      if (columns == 0) return const SizedBox.shrink();
      final rows = [
        for (final row in widget.rows)
          if (row.length == columns)
            row
          else
            [...row, ...List.filled(columns - row.length, '')],
      ];
      final available = constraints.hasBoundedWidth
          ? constraints.maxWidth
          : MediaQuery.sizeOf(context).width - 40;
      final base = DefaultTextStyle.of(context).style.merge(widget.style);
      final compact = !isLearningTablet(context);
      final style = compact
          ? base.copyWith(fontSize: math.min(14.0, base.fontSize ?? 14.0))
          : base;
      final gap = compact ? 10.0 : 16.0;
      final vertical = compact ? 14.0 : 22.0;
      final head = style.copyWith(fontWeight: FontWeight.w600);
      final scaler = MediaQuery.textScalerOf(context);
      final em = scaler.scale(style.fontSize ?? 16);
      final direction = Directionality.of(context);
      final painter = TextPainter(textDirection: direction, textScaler: scaler);
      final config = widget.markdown;
      final linkText = <String, String>{};
      late final doc = md.Document(
        extensionSet: md.ExtensionSet.gitHubWeb,
        encodeHtml: false,
      );
      String measure(String text) {
        if (config == null ||
            (!text.contains('](') && !text.contains('http'))) {
          return text;
        }
        return linkText.putIfAbsent(text, () {
          final nodes = doc.parseInline(text);
          return nodes.map((node) {
            if (node is md.Element && node.tag == 'a') {
              final href = node.attributes['href'] ?? '';
              final icon = href.startsWith('pi-') || href == node.textContent
                  ? '　 '
                  : '';
              return '$icon${node.textContent}';
            }
            return node.textContent;
          }).join();
        });
      }

      // Only the header and first complete record determine the columns. Later
      // rows wrap inside those widths, including in the pinned column.
      String display(int row, int col) =>
          widget.linkedCells[(row, col)] ?? rows[row][col];
      final widths = List<double>.generate(columns, (i) {
        var natural = 0.0;
        for (var index = 0; index < math.min(rows.length, 2); index++) {
          painter.text = TextSpan(
            text: measure(display(index, i)),
            style: head,
          );
          painter.layout();
          natural = math.max(natural, painter.width);
        }
        return natural.clamp(3.0 * em, 12.0 * em).toDouble() + gap;
      });
      var natural = widths.reduce((a, b) => a + b);
      // Share spare space between long columns before introducing scrolling.
      if (compact && natural > available) {
        final floor = 6 * em + gap;
        final spare = widths.fold<double>(
          0,
          (sum, width) => sum + math.max(0, width - floor),
        );
        if (spare > 0) {
          final ratio = math.min(1.0, (natural - available) / spare);
          for (var i = 0; i < columns; i++) {
            widths[i] -= math.max(0.0, widths[i] - floor) * ratio;
          }
          natural = widths.reduce((a, b) => a + b);
        }
      }
      if (natural < available) {
        for (var i = 0; i < columns; i++) {
          widths[i] *= available / natural;
        }
      }
      final pin =
          columns > 1 &&
          natural > available + 1 &&
          widths.first <= math.min(available * .36, em * 7) &&
          available - widths.first >= 8 * em;
      final line = Theme.of(
        context,
      ).colorScheme.onSurface.withValues(alpha: .12);
      final limit =
          (MediaQuery.sizeOf(context).height * .46 / (em * 1.65 + vertical))
              .floor()
              .clamp(4, 10);
      final canFold = !widget.full && rows.length > limit + 2;
      final count = canFold && !_expanded ? limit + 1 : rows.length;
      final heights = List<double>.generate(count, (i) {
        var height = em * 1.5;
        for (var j = 0; j < columns; j++) {
          painter.text = TextSpan(
            text: measure(display(i, j)),
            style: i == 0 ? head : style,
          );
          painter.layout(maxWidth: widths[j] - gap);
          height = math.max(height, painter.height);
        }
        return height.ceilToDouble() + vertical;
      });
      painter.dispose();
      Widget cell(int i, int j) {
        final value = display(i, j);
        final cellStyle = i == 0 ? head : style;
        final content = SizedBox(
          width: widths[j],
          height: heights[i] - 1,
          child: Padding(
            padding: EdgeInsets.only(right: gap, top: (vertical - 2) / 2),
            child: Semantics(
              header: i == 0,
              sortKey: OrdinalSortKey((i * columns + j).toDouble()),
              child: config != null && linkText.containsKey(value)
                  ? GptMarkdown(
                      value,
                      style: cellStyle,
                      orderedListBuilder: config.orderedListBuilder,
                      unOrderedListBuilder: config.unOrderedListBuilder,
                      textDirection: direction,
                      inlineLinkBuilder: config.inlineLinkBuilder,
                      inlineSourceTagBuilder: config.inlineSourceTagBuilder,
                      onLinkTap: config.onLinkTap,
                      imageBuilder:
                          config.imageBuilder ??
                          (_, _, _, _) => const Text('图片未加载'),
                      styleSheet: config.styleSheet,
                      useDollarSignsForLatex: false,
                      animation: GptMarkdownAnimation.none,
                      blockAnimation: GptMarkdownBlockAnimation.none,
                    )
                  : Text(value, style: cellStyle, textAlign: TextAlign.left),
            ),
          ),
        );
        return widget.cellBuilder?.call(i, j, content) ?? content;
      }

      Widget section(int from, int to) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < count; i++)
            Container(
              height: heights[i],
              decoration: i == count - 1
                  ? null
                  : BoxDecoration(
                      border: Border(
                        bottom: BorderSide(color: line, width: i == 0 ? 1 : .6),
                      ),
                    ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [for (var j = from; j < to; j++) cell(i, j)],
              ),
            ),
        ],
      );
      return SizedBox(
        width: available,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                if (widget.lead case final lead?)
                  Expanded(
                    child: Text(lead, style: widget.markdown?.style ?? base),
                  ),
                _TableAction(
                  label: '复制全部表格',
                  asset: 'home_reply_copy',
                  size: compact ? 16 : 18,
                  onPressed: _copy,
                ),
                if (!widget.full)
                  _TableAction(
                    label: '放大表格',
                    asset: 'home_composer_expand',
                    // The copy strokes span 21.75 of 24 units, the two
                    // expand corners span 176 of 256. Match visible bounds.
                    size: (compact ? 16 : 18) * (21.75 / 24) / (176 / 256),
                    onPressed: _open,
                  ),
              ],
            ),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (pin) section(0, 1),
                Expanded(
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    controller: _scroll,
                    primary: false,
                    child: section(pin ? 1 : 0, columns),
                  ),
                ),
              ],
            ),
            if (canFold)
              Align(
                alignment: Alignment.centerLeft,
                child: ReplyContentAction(
                  onPressed: () => setState(() => _expanded = !_expanded),
                  label: _expanded ? '收起' : '展开全部 ${rows.length - 1} 行',
                ),
              ),
          ],
        ),
      );
    },
  );
}

class _TableAction extends StatelessWidget {
  const _TableAction({
    required this.label,
    required this.asset,
    required this.size,
    required this.onPressed,
  });

  final String label;
  final String asset;
  final double size;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).brightness == Brightness.dark
        ? const Color(0xFFBFC2C9)
        : const Color(0xFF73777F);
    return IconButton(
      tooltip: label,
      onPressed: onPressed,
      style: PiPressTheme.buttonStyle(
        IconButton.styleFrom(
          minimumSize: const Size.square(48),
          padding: EdgeInsets.zero,
          backgroundColor: Colors.transparent,
        ),
        0,
      ),
      icon: SvgPicture.asset(
        'assets/images/$asset.svg',
        width: size,
        height: size,
        colorFilter: ColorFilter.mode(color, BlendMode.srcIn),
      ),
    );
  }
}
