import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:webview_flutter_platform_interface/webview_flutter_platform_interface.dart';

import '../services/note_editor_visual_artifact.dart';
import '../services/task_file_document.dart';

/// The inline surface only displays a static, inert first look. The viewer
/// creates a separate sandbox and never gives downloaded code a native bridge.
class TaskHtmlView extends StatefulWidget {
  const TaskHtmlView({
    super.key,
    required this.title,
    required this.source,
    required this.interactive,
    required this.fallback,
  });
  final String title, source;
  final bool interactive;
  final Widget fallback;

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
          const ColoredBox(
            color: Color(0xfff6f6f7),
            child: Center(child: Text('正在打开网页…')),
          ),
      ],
    );
  }
}

class TaskHtmlThumbnail extends StatefulWidget {
  const TaskHtmlThumbnail({
    super.key,
    required this.title,
    required this.load,
    required this.onOpen,
  });
  final String title;
  final Future<Uint8List> Function() load;
  final VoidCallback onOpen;

  @override
  State<TaskHtmlThumbnail> createState() => _TaskHtmlThumbnailState();
}

class _TaskHtmlThumbnailState extends State<TaskHtmlThumbnail> {
  late final _source = widget.load().then((bytes) {
    if (bytes.length > 2 * 1024 * 1024) throw const FormatException();
    return utf8.decode(bytes);
  });

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: '打开网页 ${widget.title}',
    child: InkWell(
      onTap: widget.onOpen,
      borderRadius: BorderRadius.circular(12),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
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
                  return const ColoredBox(
                    color: Color(0xfff6f6f7),
                    child: Center(child: Text('正在打开网页…')),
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
