part of 'agent_document_page.dart';

class _DiagramView extends StatelessWidget {
  const _DiagramView(this.figure, this.ink, this.accent);
  final Diagram figure;
  final Color ink, accent;
  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: figure.caption,
    child: InkWell(
      onTap: () {
        final box = context.findRenderObject()! as RenderBox;
        final center = box.localToGlobal(box.size.center(Offset.zero));
        showPiMenuCard<void>(
          context,
          width: 300,
          globalAnchor: Rect.fromCenter(center: center, width: 300, height: 0),
          builder: (ctx) => Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(figure.caption, style: Theme.of(ctx).textTheme.titleLarge),
                for (final (i, step) in figure.steps.indexed)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Text('${i + 1}'),
                    title: Text(step.$3),
                    subtitle: Text(
                      '${figure.lanes[step.$1]} → ${figure.lanes[step.$2]}',
                    ),
                  ),
              ],
            ),
          ),
        );
      },
      child: AspectRatio(
        aspectRatio: 1.7,
        child: CustomPaint(painter: _Sequence(figure, ink, accent)),
      ),
    ),
  );
}

class _Sequence extends CustomPainter {
  _Sequence(this.diagram, this.ink, this.accent);
  final Diagram diagram;
  final Color ink, accent;
  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 612);
    double x(int n) => 68 + 238.0 * n;
    final pen = Paint()..strokeWidth = 1.6;
    void label(
      String text,
      double center,
      double y,
      Color color, {
      bool bold = false,
    }) {
      final tp = TextPainter(
        text: TextSpan(
          text: text,
          style: TextStyle(
            color: color,
            fontFamily: 'PiDocumentSerif',
            fontSize: bold ? 19 : 17,
            fontWeight: bold ? FontWeight.w700 : FontWeight.w400,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(center - tp.width / 2, y));
    }

    for (final (index, name) in diagram.lanes.indexed) {
      final center = x(index);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(center: Offset(center, 23), width: 136, height: 40),
          const Radius.circular(3),
        ),
        pen..color = ink.withValues(alpha: .07),
      );
      label(name, center, 8, ink, bold: true);
      for (double y = 51; y < 354; y += 8) {
        canvas.drawLine(
          Offset(center, y),
          Offset(center, y + 4),
          pen..color = ink.withValues(alpha: .28),
        );
      }
    }
    for (final (i, step) in diagram.steps.indexed) {
      final y = 94 + 245.0 * i / (diagram.steps.length - 1);
      final a = x(step.$1), b = x(step.$2), direction = (b - a).sign;
      final response = i >= diagram.steps.length - 2;
      final color = response ? accent : ink;
      pen.color = color;
      if (response) {
        for (double d = 0; d < (a - b).abs() - 8; d += 13) {
          canvas.drawLine(
            Offset(a + d * direction, y),
            Offset(a + (d + 7) * direction, y),
            pen,
          );
        }
      } else {
        canvas.drawLine(Offset(a, y), Offset(b, y), pen);
      }
      canvas.drawPath(
        Path()
          ..moveTo(b, y)
          ..lineTo(b - 11 * direction, y - 6)
          ..lineTo(b - 11 * direction, y + 6)
          ..close(),
        pen,
      );
      label(step.$3, (a + b) / 2, y - 32, color);
    }
  }

  @override
  bool shouldRepaint(_Sequence old) =>
      diagram != old.diagram || old.ink != ink || old.accent != accent;
}

class _Practice extends StatefulWidget {
  const _Practice(this.exercise);
  final Exercise exercise;
  @override
  State<_Practice> createState() => _PracticeState();
}

class _PracticeState extends State<_Practice>
    with WidgetsBindingObserver, LoginInputFocus<_Practice> {
  final input = TextEditingController();
  final focus = FocusNode();
  @override
  Iterable<(FocusNode, TextEditingController)> get loginFields => [
    (focus, input),
  ];
  String? result;
  @override
  void dispose() {
    focus.dispose();
    input.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final e = widget.exercise;
    return Scaffold(
      appBar: AppBar(title: const Text('练习与模板')),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 670),
            child: ListView(
              padding: const EdgeInsets.all(22),
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              children: [
                Text(
                  '本地模拟 · 不会调用真实工具',
                  style: Theme.of(context).textTheme.labelLarge,
                ),
                const SizedBox(height: 18),
                Text(e.prompt, style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 14),
                TextField(
                  controller: input,
                  focusNode: focus,
                  onChanged: (_) => setState(() => result = null),
                  onTapOutside: (_) =>
                      FocusManager.instance.primaryFocus?.unfocus(),
                  decoration: const InputDecoration(
                    labelText: '输入答案',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  children: [
                    FilledButton(
                      onPressed: () => setState(
                        () => result = input.text.trim() == e.sample
                            ? e.answer
                            : e.error,
                      ),
                      child: const Text('检查结果'),
                    ),
                    TextButton(
                      onPressed: () => setState(() {
                        input.text = e.sample;
                        result = null;
                      }),
                      child: const Text('填入示例'),
                    ),
                    TextButton(
                      onPressed: () => setState(() {
                        input.clear();
                        result = null;
                      }),
                      child: const Text('重置'),
                    ),
                  ],
                ),
                Semantics(liveRegion: true, child: Text(result ?? '')),
                const SizedBox(height: 18),
                Row(
                  children: [
                    const Expanded(child: Text('可复制模板')),
                    IconButton(
                      tooltip: '复制模板',
                      icon: const Icon(Icons.copy_outlined),
                      onPressed: () async {
                        String message = '已复制模板';
                        try {
                          await Clipboard.setData(
                            ClipboardData(text: e.template),
                          );
                        } catch (_) {
                          message = '请选中下方模板手动复制';
                        }
                        if (context.mounted) {
                          ScaffoldMessenger.of(
                            context,
                          ).showSnackBar(SnackBar(content: Text(message)));
                        }
                      },
                    ),
                  ],
                ),
                SelectableText(
                  e.template,
                  style: const TextStyle(fontFamily: 'monospace', height: 1.65),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
