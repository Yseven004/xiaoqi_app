import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_quill/flutter_quill.dart' as quill;
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';

import 'note_editor_table.dart';

/// Restricts generated visuals to data understood by the native renderer.
String validateNoteVisualization(Object? value) =>
    jsonEncode(_Visualization.parse(value).toJson());

String noteVisualizationSource(String? delta, String text) {
  final excerpt = _limitRunes(text, 6500);
  if (delta == null || delta.isEmpty) return excerpt;
  final tables = <Object>[];
  try {
    final operations = jsonDecode(delta);
    if (operations is! List) return excerpt;
    for (final operation in operations) {
      final insert = operation is Map ? operation['insert'] : null;
      if (insert is! Map) continue;
      final data = insert[NoteEditorTableEmbedBuilder.type];
      if (data is! String) continue;
      final rows = jsonDecode(data);
      if (rows is List &&
          rows.isNotEmpty &&
          rows.every(
            (row) => row is List && row.every((cell) => cell is String),
          )) {
        tables.add([
          for (final row in rows.take(16).whereType<List>())
            [
              for (final cell in row.take(8).whereType<String>())
                _limitRunes(cell, 50),
            ],
        ]);
        if (tables.length >= 2) break;
      }
    }
  } on FormatException {
    // A malformed stored table does not prevent using the plain note text.
  }
  if (tables.isEmpty) return excerpt;
  return '$excerpt\n\n表格数据（按行排列）\n${jsonEncode(tables)}';
}

String _limitRunes(String value, int limit) =>
    String.fromCharCodes(value.runes.take(limit));

class NoteVisualizationEmbedBuilder extends quill.EmbedBuilder {
  const NoteVisualizationEmbedBuilder();

  static const cardInsets = EdgeInsets.symmetric(vertical: 8);

  static const embedKey = 'pi_note_visualization';

  @override
  String get key => embedKey;

  @override
  Widget build(BuildContext context, quill.EmbedContext embedContext) {
    try {
      final visualization = _Visualization.parse(embedContext.node.value.data);
      return embedContext.inline
          ? Text(visualization.title, style: embedContext.textStyle)
          : _VisualizationCard(visualization: visualization);
    } on FormatException {
      return const Text('可视化内容无法显示');
    }
  }
}

enum _VisualizationKind { bar, flow }

class _Visualization {
  const _Visualization(this.kind, this.title, this.items);

  final _VisualizationKind kind;
  final String title;
  final List<_VisualizationItem> items;

  factory _Visualization.parse(Object? input) {
    final value = input is String ? jsonDecode(input) : input;
    if (value is! Map) throw const FormatException('可视化需要结构化数据');
    final kind = switch (value['type']) {
      'bar' => _VisualizationKind.bar,
      'flow' => _VisualizationKind.flow,
      _ => throw const FormatException('可视化类型应为图表或流程图'),
    };
    final title = _readText(value['title'], 120);
    final items = value['items'];
    if (items is! List || items.isEmpty || items.length > 24) {
      throw const FormatException('可视化需要 1 到 24 个数据项');
    }
    return _Visualization(kind, title, [
      for (final item in items) _VisualizationItem.parse(item, kind),
    ]);
  }

  Map<String, Object> toJson() => {
    'type': kind.name,
    'title': title,
    'items': items.map((item) => item.toJson()).toList(),
  };
}

class _VisualizationItem {
  const _VisualizationItem(this.label, this.detail, this.value);

  final String label;
  final String? detail;
  final num? value;

  factory _VisualizationItem.parse(Object? item, _VisualizationKind kind) {
    if (item is! Map) throw const FormatException('可视化数据项无效');
    final label = _readText(item['label'], 100);
    final detail = item['detail'];
    final value = item['value'];
    final hasBarValues = kind == _VisualizationKind.bar;
    if (hasBarValues && (value is! num || !value.isFinite)) {
      throw const FormatException('图表数值无效');
    }
    return _VisualizationItem(
      label,
      detail == null || detail == '' ? null : _readText(detail, 800),
      hasBarValues ? value as num : null,
    );
  }

  Map<String, Object> toJson() => {
    'label': label,
    'value': ?value,
    'detail': ?detail,
  };
}

String _readText(Object? value, int limit) {
  if (value is String) {
    final text = value.trim();
    if (text.isNotEmpty && text.length <= limit) return text;
  }
  throw const FormatException('可视化文字超出有效范围');
}

class _VisualizationCard extends StatelessWidget {
  const _VisualizationCard({required this.visualization});

  final _Visualization visualization;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final items = visualization.items;
    final isChart = visualization.kind == _VisualizationKind.bar;
    var minimum = 0.0;
    var maximum = 0.0;
    if (isChart) {
      for (final item in items) {
        minimum = math.min(minimum, item.value!.toDouble());
        maximum = math.max(maximum, item.value!.toDouble());
      }
    }

    return Padding(
      padding: NoteVisualizationEmbedBuilder.cardInsets,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: colors.surface,
          border: Border.all(color: colors.outlineVariant),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Semantics(
                header: true,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
                  child: Text(
                    visualization.title,
                    style: theme.textTheme.titleMedium?.copyWith(
                      color: colors.onSurface,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
              for (var index = 0; index < items.length; index++) ...[
                if (!isChart && index > 0)
                  ExcludeSemantics(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 3),
                      child: Icon(
                        PhosphorIconsRegular.arrowDown,
                        size: 16,
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ),
                _VisualizationEntry(
                  item: items[index],
                  flowStep: isChart ? null : index + 1,
                  minimum: minimum,
                  maximum: maximum,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _VisualizationEntry extends StatefulWidget {
  const _VisualizationEntry({
    required this.item,
    required this.minimum,
    required this.maximum,
    required this.flowStep,
  });

  final _VisualizationItem item;
  final double minimum;
  final double maximum;
  final int? flowStep;

  @override
  State<_VisualizationEntry> createState() => _VisualizationEntryState();
}

class _VisualizationEntryState extends State<_VisualizationEntry> {
  var _expanded = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final item = widget.item;
    final isFlowStep = widget.flowStep != null;
    final hasDetail = item.detail != null;
    final radius = BorderRadius.circular(8);
    return Material(
      color: isFlowStep ? colors.surfaceContainerLow : colors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: radius,
        side: isFlowStep
            ? BorderSide(color: colors.outlineVariant)
            : BorderSide.none,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            expanded: hasDetail ? _expanded : null,
            child: InkWell(
              borderRadius: radius,
              onTap: hasDetail
                  ? () => setState(() => _expanded = !_expanded)
                  : null,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 8,
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: Text(
                              isFlowStep
                                  ? '${widget.flowStep}. ${item.label}'
                                  : item.label,
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: colors.onSurface,
                              ),
                            ),
                          ),
                          if (item.value != null) ...[
                            const SizedBox(width: 8),
                            Flexible(
                              child: Text(
                                '${item.value}',
                                textAlign: TextAlign.end,
                              ),
                            ),
                          ],
                          if (hasDetail) ...[
                            const SizedBox(width: 8),
                            Icon(
                              _expanded
                                  ? PhosphorIconsRegular.caretUp
                                  : PhosphorIconsRegular.caretDown,
                              size: 16,
                              color: colors.onSurfaceVariant,
                            ),
                          ],
                        ],
                      ),
                      if (item.value != null) ...[
                        const SizedBox(height: 5),
                        _ValueBar(
                          minimum: widget.minimum,
                          maximum: widget.maximum,
                          value: item.value!.toDouble(),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
          if (_expanded && hasDetail)
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 0, 10, 10),
              child: Text(
                item.detail!,
                style: TextStyle(color: colors.onSurfaceVariant),
              ),
            ),
        ],
      ),
    );
  }
}

class _ValueBar extends StatelessWidget {
  const _ValueBar({
    required this.minimum,
    required this.maximum,
    required this.value,
  });

  final double minimum;
  final double maximum;
  final double value;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final scale = math.max(minimum.abs(), maximum.abs());
    final low = scale == 0 ? 0.0 : minimum / scale;
    final high = scale == 0 ? 1.0 : maximum / scale;
    final zero = -low / (high - low);
    final width = scale == 0 ? 0.0 : (value / scale).abs() / (high - low);
    return SizedBox(
      height: 6,
      child: LayoutBuilder(
        builder: (context, constraints) => Stack(
          children: [
            Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: colors.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(3),
                ),
              ),
            ),
            Positioned(
              left: (value < 0 ? zero - width : zero) * constraints.maxWidth,
              width: width * constraints.maxWidth,
              top: 0,
              bottom: 0,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: colors.onSurfaceVariant,
                  borderRadius: BorderRadius.circular(3),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
