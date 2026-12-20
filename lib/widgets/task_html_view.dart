import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:webview_flutter_platform_interface/webview_flutter_platform_interface.dart';

import '../services/note_editor_visual_artifact.dart';
import '../services/task_file_document.dart';
import 'media_outline.dart';

/// The inline surface only displays a static, inert first look. The viewer
/// creates a separate sandbox and never gives downloaded code a native bridge.
class TaskHtmlView extends StatefulWidget {
  const TaskHtmlView({
    super.key,
    required this.title,
    required this.source,
    required this.interactive,
    required this.fallback,
    this.loading,
  });
  final String title, source;
  final bool interactive;
  final Widget fallback;
  final Widget? loading;

  @override
  State<TaskHtmlView> createState() => _TaskHtmlViewState();
}

class _TaskHtmlViewState extends State<TaskHtmlView> {
  PlatformWebViewWidget? _view;
  PlatformWebViewController? _controller;
  bool _failed = false, _ready = false;
  Timer? _deadline;

  void _finish({bool failed = false}) {
    if (!mounted || _failed || (_ready && !failed)) return;
    _deadline?.cancel();
    setState(() {
      _ready = !failed;
      _failed = failed;
    });
  }

  @override
  void initState() {
    super.initState();
    _deadline = Timer(const Duration(seconds: 10), () => _finish(failed: true));
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final controller = await openTaskHtml(
        widget.title,
        widget.source,
        interactive: widget.interactive,
        onReady: _finish,
        onFailed: () => _finish(failed: true),
      );
      if (!mounted || _failed) {
        await controller.loadHtmlString('');
        return;
      }
      _controller = controller;
      final view = PlatformWebViewWidget(
        PlatformWebViewWidgetCreationParams(controller: controller),
      );
      setState(() => _view = view);
    } on Object {
      _finish(failed: true);
    }
  }

  @override
  void dispose() {
    _deadline?.cancel();
    unawaited(_controller?.loadHtmlString('').catchError((Object _) {}));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_failed) return widget.fallback;
    return Stack(
      fit: StackFit.expand,
      children: [
        if (_view != null) _view!.build(context),
        if (!_ready || _view == null)
          widget.loading ??
              const ColoredBox(
                color: Color(0xfff6f6f7),
                child: Center(child: Text('正在打开网页…')),
              ),
      ],
    );
  }
}

/// A visual's cover ratio applies to its thumbnail, never to the live page.
class TaskVisualizationView extends StatelessWidget {
  const TaskVisualizationView({super.key, required this.visual});
  final TaskVisualization visual;

  @override
  Widget build(BuildContext context) {
    final preview = visual.preview;
    final cover = ColoredBox(
      color: Colors.white,
      child: preview == null
          ? Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(20),
                child: Text(
                  visual.summary,
                  style: const TextStyle(color: Colors.black87),
                ),
              ),
            )
          : SvgPicture.string(
              preview.previewSvg,
              fit: BoxFit.contain,
              semanticsLabel: visual.summary,
            ),
    );
    final html = visual.interactiveHtml;
    if (html == null) return cover;
    return TaskHtmlView(
      title: visual.title,
      source: html,
      interactive: true,
      loading: cover,
      fallback: Column(
        children: [
          Expanded(child: cover),
          const Padding(
            padding: EdgeInsets.all(12),
            child: Text('交互页面暂不可用，已显示静态预览'),
          ),
        ],
      ),
    );
  }
}

class TaskHtmlThumbnail extends StatefulWidget {
  const TaskHtmlThumbnail({
    super.key,
    required this.title,
    required this.load,
    required this.onOpen,
    this.svg = false,
  });
  final bool svg;
  final String title;
  final Future<Uint8List> Function() load;
  final VoidCallback onOpen;

  @override
  State<TaskHtmlThumbnail> createState() => _TaskHtmlThumbnailState();
}

class _TaskHtmlThumbnailState extends State<TaskHtmlThumbnail> {
  late final _source = widget.load().then((bytes) {
    if (bytes.length > 2 * 1024 * 1024) throw const FormatException();
    final source = utf8.decode(bytes);
    if (!widget.svg) return source;
    return NoteVisualArtifact.staticSvg(source) ??
        (throw const FormatException());
  });

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: widget.svg ? '打开图片 ${widget.title}' : '打开网页 ${widget.title}',
    child: InkWell(
      overlayColor: const WidgetStatePropertyAll(Colors.transparent),
      onTap: widget.onOpen,
      borderRadius: BorderRadius.circular(12),
      child: OutlinedMedia(
        radius: 12,
        child: SizedBox(
          width: double.infinity,
          height: 220,
          child: IgnorePointer(
            child: FutureBuilder<String>(
              future: _source,
              builder: (context, snapshot) {
                if (snapshot.hasError) {
                  return Center(child: Text('打开 ${widget.title}'));
                }
                final text = snapshot.data;
                if (text == null) {
                  if (widget.svg) return const SizedBox.expand();
                  return const ColoredBox(
                    color: Color(0xfff6f6f7),
                    child: Center(child: Text('正在打开网页…')),
                  );
                }
                if (widget.svg) {
                  return SvgPicture.string(
                    text,
                    semanticsLabel: widget.title,
                    errorBuilder: (_, _, _) =>
                        Center(child: Text('打开 ${widget.title}')),
                  );
                }
                return TaskHtmlView(
                  title: widget.title,
                  source: text,
                  interactive: false,
                  fallback: _Summary(title: widget.title, source: text),
                );
              },
            ),
          ),
        ),
      ),
    ),
  );
}

class _Summary extends StatelessWidget {
  const _Summary({required this.title, required this.source});
  final String title, source;

  @override
  Widget build(BuildContext context) {
    final paragraphs = TaskDocument.htmlSummary(source);
    return ColoredBox(
      color: Theme.of(context).colorScheme.surfaceContainerLow,
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('网页文字预览', style: Theme.of(context).textTheme.labelMedium),
            const SizedBox(height: 8),
            Text(
              title,
              style: Theme.of(context).textTheme.titleLarge,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: 8),
            if (paragraphs.isNotEmpty)
              Expanded(
                child: Text(
                  paragraphs.last.text,
                  maxLines: 4,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
          ],
        ),
      ),
    );
  }
}
