import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_math_fork/flutter_math.dart';
import 'package:flutter_quill/flutter_quill.dart' as quill;
import 'package:pi_resources/note_canvas.dart' show noteElementKinds, noteStickers;
import 'package:pi_resources/note_templates.dart';

import '../../models/note_editor_document.dart';
import '../../pages/drawing_board_page.dart';
import '../../widgets/note_editor_host.dart';

/// Displays elements from saved documents and Super Notes without editing them.
class NoteElementBuilder extends quill.EmbedBuilder {
  const NoteElementBuilder(this.host);
  final NoteEditorBlockHost host;

  @override
  String get key => noteElementKey;

  @override
  Widget build(BuildContext context, quill.EmbedContext embedContext) {
    final node = embedContext.node;
    final raw = node.value.data;
    final data = raw is String ? jsonDecode(raw) : raw;
    if (data is! Map) return const Text('[内容块]');
    final kind = data['kind'];
    if (embedContext.inline || !noteElementKinds.contains(kind)) {
      return Text(data['text']?.toString() ?? '[内容块]');
    }
    final placement = switch (data['mediaAlignment']) {
      'left' => Alignment.centerLeft,
      'right' => Alignment.centerRight,
      _ => Alignment.center,
    };
    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: noteEditorGutter(context),
        vertical: (data['gap'] as num?)?.toDouble().clamp(0, 40) ?? 6,
      ),
      child: NoteEditorEmbeddedTapRegion(
        child: LayoutBuilder(
          builder: (context, box) {
            final maxWidth = switch (kind) {
              'sticker' => math.min(box.maxWidth, 118.0),
              'sticky' => math.min(box.maxWidth, 352.0),
              _ => box.maxWidth,
            };
            return Align(
              alignment: placement,
              child: SizedBox(
                key: host.measure?.call('element/${node.documentOffset}'),
                width: maxWidth * ((data['width'] as num?)?.toDouble() ?? 1).clamp(.35, 1.0),
                child: NoteElementView(data: data),
              ),
            );
          },
        ),
      ),
    );
  }
}

class NoteElementView extends StatelessWidget {
  const NoteElementView({super.key, required this.data});
  final Map data;

  @override
  Widget build(BuildContext context) {
    final kind = data['kind'];
    final text = data['text']?.toString() ?? '';
    final tone = data['tone'] ?? 'yellow';
    final bg = Color(noteHighlights[tone] ?? noteHighlights['yellow']!);
    final fg = Color(notePalette[tone == 'yellow' ? 'ochre' : tone] ?? notePalette['ink']!);
    final style = TextStyle(color: fg, fontSize: 17, height: 1.55, fontFamily: 'LXGWWenKai');
    switch (kind) {
      case 'sticker':
        final index = noteStickers.indexOf(text);
        return Transform.rotate(
          angle: -.04,
          child: Container(
            decoration: BoxDecoration(
              color: bg,
              border: Border.all(color: fg, width: 1.2),
              borderRadius: BorderRadius.circular(28),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    const [
                      Icons.star_border_rounded,
                      Icons.error_outline,
                      Icons.schedule,
                      Icons.done,
                      Icons.help_outline,
                      Icons.push_pin_outlined,
                      Icons.replay,
                      Icons.lightbulb_outline,
                    ][index < 0 ? 0 : index],
                    color: fg,
                    size: 18,
                  ),
                  const SizedBox(width: 5),
                  Text(text, style: style.copyWith(fontWeight: FontWeight.w600)),
                ],
              ),
            ),
          ),
        );
      case 'divider':
        return SizedBox(
          height: 26,
          child: CustomPaint(
            painter: _DividerLine(fg, data['pattern']?.toString() ?? 'solid'),
          ),
        );
      case 'formula':
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Math.tex(
              text,
              textStyle: TextStyle(fontSize: 22, color: fg),
              onErrorFallback: (_) => Text(text, style: style),
            ),
          ),
        );
      case 'sticky':
        return LayoutBuilder(
          builder: (_, bounds) => Stack(
            children: [
              Container(
                width: bounds.maxWidth,
                constraints: BoxConstraints(minHeight: bounds.maxWidth * .62),
                padding: const EdgeInsets.all(14),
                decoration: _paper(bg),
                child: Text(text, style: style.copyWith(color: const Color(0xff292826))),
              ),
              if (data['ink'] is Map)
                Positioned.fill(child: _StickyInk(document: data['ink'] as Map)),
            ],
          ),
        );
      case 'focus':
      case 'textbox':
        final focus = kind == 'focus';
        return Container(
          padding: const EdgeInsets.all(13),
          decoration: BoxDecoration(
            color: focus ? bg.withValues(alpha: .64) : Colors.transparent,
            border: focus
                ? Border(left: BorderSide(color: fg, width: 3))
                : Border.all(color: fg.withValues(alpha: .52)),
            borderRadius: focus ? null : BorderRadius.circular(8),
          ),
          child: Text(
            text,
            style: style.copyWith(fontWeight: focus ? FontWeight.w600 : FontWeight.w400),
          ),
        );
      default:
        return Text(text);
    }
  }
}

BoxDecoration _paper(Color bg) => BoxDecoration(
  color: bg.withValues(alpha: .74),
  borderRadius: const BorderRadius.only(bottomRight: Radius.circular(18)),
  boxShadow: const [BoxShadow(color: Color(0x0f504a23), offset: Offset(1, 3), blurRadius: 5)],
);

class _StickyInk extends StatefulWidget {
  const _StickyInk({required this.document});
  final Map document;
  @override
  State<_StickyInk> createState() => _StickyInkState();
}

class _StickyInkState extends State<_StickyInk> {
  late DrawingAnnotationLayer _layer = _create();
  DrawingAnnotationLayer _create() => DrawingAnnotationLayer(
    size: const Size(540, 335),
    document: Map<String, Object?>.from(widget.document),
  );
  @override
  void didUpdateWidget(_StickyInk oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(widget.document, oldWidget.document) &&
        jsonEncode(widget.document) != jsonEncode(oldWidget.document)) {
      _layer.dispose();
      _layer = _create();
    }
  }

  @override
  void dispose() {
    _layer.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ExcludeFocus(
    child: DrawingBoardPage.annotation(
      key: ObjectKey(_layer),
      layer: _layer,
      paperCoordinates: true,
    ),
  );
}

class _DividerLine extends CustomPainter {
  const _DividerLine(this.color, this.pattern);
  final Color color;
  final String pattern;
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color.withValues(alpha: .63)
      ..strokeWidth = 1.4
      ..strokeCap = StrokeCap.round;
    final w = size.width;
    final dash = pattern == 'solid'
        ? w
        : pattern == 'dotted'
        ? 0.2
        : 8.0;
    for (double x = 0; x < w; x += dash + 5) {
      canvas.drawLine(Offset(x, 13), Offset(math.min(w, x + dash), 13), paint);
    }
  }

  @override
  bool shouldRepaint(_DividerLine old) => color != old.color || pattern != old.pattern;
}
