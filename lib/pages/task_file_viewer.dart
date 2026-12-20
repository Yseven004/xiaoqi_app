import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show compute;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart'
    show Clipboard, ClipboardData, rootBundle;
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:url_launcher/url_launcher.dart';

import '../models/chat_annotation.dart';
import '../services/agent_result_pdf_document.dart';
import '../services/task_file_document.dart';
import '../services/task_markdown_pdf.dart';
import '../widgets/chat_annotation_controls.dart';
import '../widgets/pi_page.dart';
import '../widgets/reply_table.dart';
import '../widgets/task_artifact_links.dart';
import '../widgets/task_html_view.dart';

enum _Action { annotate, fullscreen, reload, source, copy, original, pdf }

typedef SaveTaskFile =
    Future<bool> Function(String name, Uint8List bytes, String hash);
typedef ApplyFileComments =
    Future<void> Function(Set<String> replaced, List<ChatAnnotation> values);

/// Every action uses the immutable download currently displayed, including the
/// optional, separately paginated Markdown PDF. Only user taps open links.
class TaskFileViewer extends StatefulWidget {
  const TaskFileViewer({
    super.key,
    required this.file,
    required this.fileRef,
    required this.messageId,
    required this.load,
    required this.save,
    required this.isCurrent,
    this.annotations = const [],
    this.applyComments,
    this.confirmOriginal = false,
    this.pageLabel,
    required this.guard,
    this.locate,
  });

  final TaskFile file;
  final String fileRef, messageId;
  final Future<Uint8List> Function() load;
  final SaveTaskFile save;
  final bool Function() isCurrent;
  final List<ChatAnnotation> annotations;
  final ApplyFileComments? applyComments;
  final bool confirmOriginal;
  final String? pageLabel;
  final Widget Function(Widget) guard;
  final ChatAnnotation? locate;

  @override
  State<TaskFileViewer> createState() => _TaskFileViewerState();
}

class _TaskFileViewerState extends State<TaskFileViewer> {
  final _pdfController = PdfViewerController();
  final _scroll = ScrollController();
  final _textKey = GlobalKey();
  TaskDocument? _document;
  List<TaskSheet> _sheets = const [];
  final _locateCell = GlobalKey();
  Uint8List? _bytes, _pdf;
  String? _failure, _status, _hash, _pdfHash;
  bool _busy = false, _original = false, _fullscreen = false;
  bool _annotating = false, _showPdf = false, _pdfReady = false;
  int _page = 1, _pages = 0;
  int _webRevision = 0;
  String _selection = '';
  List<ChatAnnotation> _comments = [];
  Set<String> _previous = {};
  ({String location, Offset point})? _pendingPin;
  VoidCallback? _closePointEditor;

  String get _name => widget.file['name']?.toString() ?? '生成文件';
  String get _extension => taskFileExtension(widget.file);
  bool get _markdown => const {'md', 'markdown'}.contains(_extension);
  bool get _visual =>
      _document?.visualization != null &&
      widget.file['role'] != 'source' &&
      widget.file['kind'] != 'source';
  bool get _html =>
      taskHtmlWork(widget.file) ||
      (_visual && _document!.visualization!.interactiveHtml != null);
  bool get _svg => taskSvgWork(widget.file);
  bool get _image =>
      _extension != 'svg' &&
      const {
        'image/png',
        'image/jpeg',
        'image/gif',
        'image/webp',
      }.contains(widget.file['media_type']);
  String get _pdfName => agentResultPdfFileName(taskFileTitle(widget.file));
  String? get _source => _document?.source;
  bool get _current => mounted && widget.isCurrent();

  @override
  void initState() {
    super.initState();
    _original = widget.confirmOriginal;
    unawaited(_load());
  }

  @override
  void dispose() {
    _closePointEditor?.call();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _failure = null);
    try {
      final bytes = await widget.load();
      if (!_current) throw StateError('会话已切换');
      final hash = await previewFileHash(bytes, widget.file['sha256']);
      if (!_current) throw StateError('会话已切换');
      final input = (
        ext: _extension,
        type: widget.file['media_type']?.toString() ?? '',
        bytes: bytes,
      );
      final document =
          _image ||
              _extension == 'pdf' ||
              (bytes.length <= 65536 &&
                  !const {'docx', 'xlsx', 'pptx'}.contains(_extension))
          ? TaskDocument.read(input)
          : await compute(TaskDocument.read, input);
      if (!_current) throw StateError('会话已切换');
      final locate = widget.locate;
      if (locate != null && locate.sourceHash != hash) {
        throw const FormatException('文件版本已变化，请重新打开原回复');
      }
      setState(() {
        _hash = hash;
        _bytes = bytes;
        _document = document;
        if (const {'csv', 'tsv', 'xlsx'}.contains(_extension)) {
          _sheets = TaskSheet.group(document.parts);
        }
        _comments = widget.annotations
            .where((a) => a.fileRef == widget.fileRef && a.sourceHash == hash)
            .toList();
        _previous = _comments.map((a) => a.id).toSet();
        if (locate != null) {
          _page =
              int.tryParse(
                RegExp(
                      r'^第 (\d+) 页$',
                    ).firstMatch(locate.fileLocation ?? '')?.group(1) ??
                    '',
              ) ??
              1;
          _original = locate.fileLocation == '原文';
          _annotating = true;
        }
      });
      if (locate != null && _extension != 'pdf') {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!_current || !_scroll.hasClients) return;
          final specific = _locateCell.currentContext;
          if (specific != null) {
            unawaited(Scrollable.ensureVisible(specific, alignment: .4));
            return;
          }
          final index = document.parts.indexWhere(
            (part) => part.anchor == locate.fileLocation,
          );
          final fraction = index < 0 ? locate.y : index / document.parts.length;
          _scroll.jumpTo(_scroll.position.maxScrollExtent * fraction);
        });
      }
    } on Object catch (error) {
      if (mounted) setState(() => _failure = taskFileError(error));
    }
  }

  Future<void> _action(_Action action) async {
    if (!_current || _busy || _bytes == null) return;
    setState(() => _status = null);
    switch (action) {
      case _Action.annotate:
        setState(() => _annotating = true);
        if (_selection.isNotEmpty) {
          await _add('选中文字', const Offset(.5, .5), _selection);
          _selection = '';
        }
      case _Action.fullscreen:
        setState(() => _fullscreen = true);
      case _Action.reload:
        setState(() {
          _selection = '';
          _webRevision++;
        });
      case _Action.source:
        _selection = '';
        setState(() => _original = !_original);
      case _Action.copy:
        await _run('正在复制', '未能复制，请稍后重试。', () async {
          await Clipboard.setData(ClipboardData(text: _source!));
          if (_current) setState(() => _status = _html ? '已复制代码' : '已复制原文');
        });
      case _Action.original:
        await _save(_name, _bytes!, _hash!);
      case _Action.pdf:
        await _run('正在生成分页预览', '无法生成 PDF，可以下载 Markdown 原件。', () async {
          if (_pdf == null) {
            final font = await rootBundle.load(
              'assets/fonts/LXGWWenKai-Regular.ttf',
            );
            if (!_current) return;
            _pdf = await compute(taskMarkdownPdf, (
              source: _source!,
              title: taskFileTitle(widget.file),
              font: font,
            ));
            _pdfHash = verifiedTaskFileHash(_pdf!, null);
          }
          if (!_current) return;
          setState(() {
            _status = null;
            _showPdf = true;
            _pdfReady = false;
            _page = 1;
          });
        });
    }
  }

  Future<void> _run(
    String status,
    String error,
    Future<void> Function() action,
  ) async {
    if (!_current || _busy) return;
    setState(() {
      _busy = true;
      _status = status;
    });
    try {
      await action();
    } on Object {
      if (_current) setState(() => _status = error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _save(String name, Uint8List bytes, String hash) =>
      _run('正在保存', '保存失败，请检查可用空间和权限后重试。', () async {
        final saved = await widget.save(name, bytes, hash);
        if (_current) setState(() => _status = saved ? '已保存 $name' : null);
      });

  Future<String?> _comment(
    BuildContext context,
    String quote,
    String initial,
  ) async {
    final response = await showChatAnnotationComposer(
      context,
      initialText: initial,
      quote: quote,
      guardContent: widget.guard,
    );
    final text = response?.comment.trim();
    return text == null || text.isEmpty ? null : text;
  }

  Future<String?> _pointComment(Offset position, String initial) =>
      showChatAnnotationComment(
        context,
        initialText: initial,
        anchor: position,
        guardContent: widget.guard,
        submitLabel: '加入待发送注释',
        onDismissReady: (dismiss) => _closePointEditor = dismiss,
        keepDraftOnTapOutside: true,
      );

  Future<void> _add(
    String anchor,
    Offset at,
    String quote, {
    Offset? position,
  }) async {
    if (!_current || !_annotating || _busy) return;
    final excerpt = String.fromCharCodes(quote.trim().runes.take(500));
    final reference = [
      '$_name · $anchor',
      if (excerpt.isNotEmpty) excerpt,
    ].join('\n');
    final point = Offset(at.dx.clamp(0, 1), at.dy.clamp(0, 1));
    String? comment;
    if (position == null) {
      // A selection has a quote but no single point on the page.
      comment = await _comment(context, reference, '');
    } else {
      if (_pendingPin != null) return;
      setState(() => _pendingPin = (location: anchor, point: point));
      try {
        comment = await _pointComment(position, '');
      } finally {
        if (mounted) setState(() => _pendingPin = null);
      }
    }
    if (!_current || comment == null || comment.trim().isEmpty) return;
    final value = comment.trim();
    final source = _source;
    final index = excerpt.isEmpty ? -1 : source?.indexOf(excerpt) ?? -1;
    final unique = index >= 0 && source!.lastIndexOf(excerpt) == index;
    setState(() {
      _comments = [
        ..._comments,
        ChatAnnotation(
          id: 'file_note_${DateTime.now().microsecondsSinceEpoch}',
          messageId: widget.messageId,
          fileRef: widget.fileRef,
          fileLocation: anchor,
          sourceHash: _hash,
          quote: reference,
          comment: value,
          startOffset: unique ? index : null,
          endOffset: unique ? index + excerpt.length : null,
          x: point.dx,
          y: point.dy,
        ),
      ];
    });
  }

  Future<void> _edit(ChatAnnotation annotation, Offset position) async {
    if (!_current || _busy) return;
    final text = await _pointComment(position, annotation.comment);
    if (!_current || text == null) return;
    setState(
      () => _comments = [
        for (final item in _comments)
          item.id == annotation.id ? item.copyWith(comment: text) : item,
      ],
    );
  }

  Future<void> _review() => showChatAnnotationReview(
    context,
    annotations: _comments,
    guardContent: widget.guard,
    onChanged: (items) {
      if (_current) setState(() => _comments = items);
    },
    onEditComment: (ctx, item) => _comment(ctx, item.quote, item.comment),
  );

  Future<void> _done() => _run('正在保存注释', '草稿未保存，注释已留在这里，请重试。', () async {
    if (_comments.isNotEmpty || _previous.isNotEmpty) {
      await widget.applyComments!(_previous, List.of(_comments));
    }
    if (mounted && widget.isCurrent()) Navigator.of(context).pop();
  });

  List<Widget> _markers(
    String anchor, {
    String quote = '',
    RenderBox? textBox,
  }) {
    if (!_annotating) return [];
    return [
      Positioned.fill(
        child: Builder(
          builder: (context) => GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapUp: (details) {
              final size = context.size;
              if (size == null || size.isEmpty) return;
              final point = details.localPosition;
              var excerpt = quote;
              if (textBox != null && textBox.attached && textBox.hasSize) {
                final result = BoxHitTestResult();
                textBox.hitTest(
                  result,
                  position: textBox.globalToLocal(details.globalPosition),
                );
                final paragraph = result.path
                    .map((entry) => entry.target)
                    .whereType<RenderParagraph>()
                    .firstOrNull;
                if (paragraph != null) {
                  final content = paragraph.text.toPlainText();
                  final at = paragraph
                      .getPositionForOffset(
                        paragraph.globalToLocal(details.globalPosition),
                      )
                      .offset;
                  excerpt = content.substring(
                    (at - 90).clamp(0, content.length),
                    (at + 140).clamp(0, content.length),
                  );
                }
              }
              unawaited(
                _add(
                  anchor,
                  Offset(point.dx / size.width, point.dy / size.height),
                  excerpt,
                  position: details.globalPosition,
                ),
              );
            },
          ),
        ),
      ),
      for (final (i, comment) in _comments.indexed)
        if (comment.fileLocation == anchor)
          _pin(i + 1, Offset(comment.x, comment.y), comment),
      if (_pendingPin case final pending? when pending.location == anchor)
        _pin(_comments.length + 1, pending.point, null),
    ];
  }

  // Position the tip, not the center of the hit box, at the file coordinate.
  Widget _pin(int number, Offset point, ChatAnnotation? saved) =>
      Positioned.fill(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final tip = Offset(
              point.dx * constraints.maxWidth,
              point.dy * constraints.maxHeight,
            );
            final origin = tip - ChatAnnotationPin.textAnchor;
            return Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned(
                  left: origin.dx,
                  top: origin.dy,
                  child: IgnorePointer(
                    ignoring: saved == null,
                    child: ChatAnnotationPin(
                      number: number,
                      onTap: () {
                        if (saved == null) return;
                        final box = context.findRenderObject() as RenderBox;
                        unawaited(_edit(saved, box.localToGlobal(tip)));
                      },
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      );

  Widget _target(
    String anchor,
    Widget child, {
    String quote = '',
    bool text = false,
  }) {
    return Stack(
      children: [
        KeyedSubtree(key: text ? _textKey : null, child: child),
        if (_annotating)
          Positioned.fill(
            child: Builder(
              builder: (_) => Stack(
                children: _markers(
                  anchor,
                  quote: quote,
                  textBox: text
                      ? _textKey.currentContext?.findRenderObject()
                            as RenderBox?
                      : null,
                ),
              ),
            ),
          ),
      ],
    );
  }

  Future<void> _openLink(Uri? uri) async {
    if (!_current || _annotating) return;
    if (uri != null && publicPdfWebUrl(uri) != null) {
      try {
        if (await launchUrl(uri, mode: LaunchMode.externalApplication)) return;
      } on Object {
        // Keep the same page and the user's annotations visible.
      }
    }
    if (_current) setState(() => _status = '这个链接暂时无法打开。');
  }

  Widget _pdfView(Uint8List bytes, String hash) {
    return PdfViewer.data(
      bytes,
      sourceName: 'task-file:${widget.fileRef}:$hash',
      controller: _pdfController,
      initialPageNumber: _page,
      params: PdfViewerParams(
        linkHandlerParams: _annotating
            ? null
            : PdfLinkHandlerParams(
                linkColor: Colors.transparent,
                enableAutoLinkDetection: false,
                onLinkTap: (link) {
                  if (!_current || _annotating) return;
                  if (link.dest != null) {
                    unawaited(_pdfController.goToDest(link.dest));
                  } else {
                    unawaited(_openLink(link.url));
                  }
                },
              ),
        loadingBannerBuilder: (_, _, _) =>
            const Center(child: Text('正在打开 PDF…')),
        errorBannerBuilder: (_, _, _, _) =>
            const Center(child: Text('无法显示这份 PDF，请检查文件或下载原件。')),
        onViewerReady: (document, _) {
          if (_current) {
            setState(() {
              _pages = document.pages.length;
              _pdfReady = true;
            });
          }
        },
        onPageChanged: (number) {
          if (_current && number != null && number != _page) {
            setState(() => _page = number);
          }
        },
        pageOverlaysBuilder: (_, _, page) => _markers('第 ${page.pageNumber} 页'),
      ),
    );
  }

  Widget _sheetView() => SingleChildScrollView(
    controller: _scroll,
    padding: const EdgeInsets.fromLTRB(18, 12, 18, 28),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final sheet in _sheets) ...[
          if (sheet.name.isNotEmpty)
            Text(
              sheet.name,
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
            ),
          ReplyTable(
            full: true,
            rows: sheet.rows,
            style: const TextStyle(fontSize: 15, height: 1.5, color: piPageInk),
            cellBuilder: (row, col, child) {
              if (row == 0 || col == 0) return child;
              final anchor = sheet.anchor(row, col);
              final content = _annotating
                  ? _target(anchor, child, quote: sheet.rows[row][col])
                  : child;
              return widget.locate?.fileLocation == anchor
                  ? KeyedSubtree(key: _locateCell, child: content)
                  : content;
            },
          ),
          const SizedBox(height: 20),
        ],
      ],
    ),
  );

  Widget _parts(TaskDocument doc) => ListView.builder(
    controller: _scroll,
    padding: const EdgeInsets.fromLTRB(18, 12, 18, 28),
    itemCount: doc.parts.length,
    itemBuilder: (context, index) {
      final part = doc.parts[index];
      return _target(
        part.anchor,
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(vertical: 12),
          decoration: const BoxDecoration(
            border: Border(bottom: BorderSide(color: piPageLine)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                part.anchor,
                style: const TextStyle(fontSize: 13, color: piPageSecondary),
              ),
              const SizedBox(height: 4),
              Text(
                part.text,
                style: const TextStyle(
                  fontSize: 16,
                  height: 1.55,
                  color: piPageInk,
                ),
              ),
            ],
          ),
        ),
        quote: part.text,
      );
    },
  );

  Widget _text(String source) {
    final rendered = _markdown && !_original;
    return SingleChildScrollView(
      controller: _scroll,
      padding: const EdgeInsets.all(18),
      child: SelectionArea(
        onSelectionChanged: (selection) =>
            _selection = selection?.plainText.trim() ?? '',
        child: _target(
          rendered ? 'Markdown 正文' : '原文',
          SizedBox(
            width: double.infinity,
            child: rendered
                ? MarkdownBody(
                    data: source,
                    onTapLink: (_, href, _) =>
                        unawaited(_openLink(Uri.tryParse(href ?? ''))),
                    styleSheet: MarkdownStyleSheet.fromTheme(Theme.of(context))
                        .copyWith(
                          p: const TextStyle(
                            fontSize: 16,
                            height: 1.6,
                            color: piPageInk,
                          ),
                          blockSpacing: 15,
                        ),
                    sizedImageBuilder: (config) {
                      final bytes = taskMarkdownImage(config.uri.toString());
                      if (bytes == null) {
                        return Text('［图片未嵌入 ${config.alt ?? ''}］');
                      }
                      return Image.memory(
                        bytes,
                        fit: BoxFit.contain,
                        errorBuilder: (_, _, _) => const Text('图片无法显示'),
                      );
                    },
                  )
                : Text(
                    source,
                    style: const TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 15,
                      height: 1.6,
                      color: piPageInk,
                    ),
                  ),
          ),
          text: true,
        ),
      ),
    );
  }

  Widget _body() {
    if (_failure != null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(_failure!),
            TextButton(onPressed: _load, child: const Text('重试')),
          ],
        ),
      );
    }
    final doc = _document;
    if (doc == null) {
      return Center(
        child: Semantics(liveRegion: true, child: const Text('正在打开文件…')),
      );
    }
    if (_showPdf) return _pdfView(_pdf!, _pdfHash!);
    if (_svg && !_original) {
      const unavailable = Center(child: Text('这张图暂时无法安全预览，可从菜单查看代码或下载原件。'));
      final svg = doc.svg;
      if (svg == null) return unavailable;
      return InteractiveViewer(
        maxScale: 6,
        child: SizedBox.expand(
          child: SvgPicture.string(
            svg,
            semanticsLabel: _name,
            errorBuilder: (_, _, _) => unavailable,
          ),
        ),
      );
    }
    if (_image) {
      return InteractiveViewer(
        maxScale: 6,
        child: Center(
          child: Image.memory(
            _bytes!,
            semanticLabel: _name,
            fit: BoxFit.contain,
            cacheWidth: 1920,
            frameBuilder: (_, child, frame, _) =>
                frame == null ? const Text('正在打开图片…') : child,
            errorBuilder: (_, _, _) => const Text('图片暂时无法预览，可下载原件查看。'),
          ),
        ),
      );
    }
    if (_extension == 'pdf') return _pdfView(_bytes!, _hash!);
    if (_visual) {
      final visual = doc.visualization!;
      return IndexedStack(
        index: _original ? 1 : 0,
        sizing: StackFit.expand,
        children: [
          _target(
            '可视化当前画面',
            SizedBox.expand(
              child: TaskVisualizationView(
                key: ValueKey(_webRevision),
                visual: visual,
              ),
            ),
            quote: visual.summary,
          ),
          if (_original) _text(_source!),
        ],
      );
    }
    if (_html && _source != null) {
      // Keep the same sandbox (including form state) behind the source view.
      return IndexedStack(
        index: _original ? 1 : 0,
        sizing: StackFit.expand,
        children: [
          _target(
            '网页当前画面',
            SizedBox.expand(
              child: TaskHtmlView(
                key: ValueKey(_webRevision),
                title: _name,
                source: _source!,
                interactive: true,
                fallback: Column(
                  children: [
                    const _Message('本设备仅支持静态文字预览，完整内容可查看代码或下载原件。'),
                    if (doc.parts.isNotEmpty)
                      Expanded(child: _parts(doc))
                    else
                      const Expanded(
                        child: Center(child: Text('此网页没有可预览的静态内容。')),
                      ),
                  ],
                ),
              ),
            ),
            quote: doc.parts.firstOrNull?.text ?? '',
          ),
          if (_original) _text(_source!),
        ],
      );
    }
    if (!_original && _sheets.isNotEmpty) return _sheetView();
    if (!_original && doc.parts.isNotEmpty) return _parts(doc);
    if (_source != null) return _text(_source!);
    return Center(
      child: TextButton.icon(
        onPressed: _busy ? null : () => _action(_Action.original),
        label: const Text('下载原文件'),
        icon: const Icon(Icons.file_download_outlined),
      ),
    );
  }

  PopupMenuItem<_Action> _entry(_Action value, Widget icon, String label) =>
      PopupMenuItem(
        value: value,
        height: 48,
        child: Row(
          children: [
            icon,
            const SizedBox(width: 10),
            Expanded(
              child: Text(label, style: const TextStyle(color: piPageInk)),
            ),
          ],
        ),
      );

  Widget _menu() => PiPageMenu<_Action>(
    tooltip: '文件操作',
    enabled: !_busy && _document != null,
    onSelected: _action,
    items: [
      if (widget.applyComments != null &&
          (_source != null ||
              _document?.parts.isNotEmpty == true ||
              _extension == 'pdf'))
        _entry(
          _Action.annotate,
          chatAnnotationIcon('comment', color: piPageInk),
          '注释',
        ),
      if (_html && _source != null)
        _entry(_Action.fullscreen, const Icon(Icons.fullscreen_rounded), '全屏'),
      if (_html && _source != null && !_original)
        _entry(_Action.reload, const Icon(Icons.refresh_rounded), '重新加载'),
      if ((_visual ||
              _svg ||
              _html ||
              _markdown ||
              _document?.parts.isNotEmpty == true) &&
          _source != null)
        _entry(
          _Action.source,
          const Icon(Icons.code_rounded),
          _original
              ? '返回预览'
              : _html || _svg
              ? '查看代码'
              : '查看原文',
        ),
      if (_source != null)
        _entry(
          _Action.copy,
          const Icon(Icons.copy_outlined),
          _html ? '复制代码' : '复制原文',
        ),
      if (_markdown && _source != null)
        _entry(
          _Action.pdf,
          const Icon(Icons.picture_as_pdf_outlined),
          '保存为 PDF',
        ),
      _entry(
        _Action.original,
        const Icon(Icons.file_download_outlined),
        _markdown ? '下载 Markdown 原文件' : '下载原文件',
      ),
    ],
  );

  void _back() {
    setState(() {
      _fullscreen = false;
      _showPdf = false;
      _status = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final previewingPdf = _showPdf || _extension == 'pdf';
    return PopScope(
      canPop: !_fullscreen && !_showPdf && !_busy,
      onPopInvokedWithResult: (popped, _) {
        if (!popped && !_busy) _back();
      },
      child: Scaffold(
        backgroundColor: Colors.white,
        // The floating comment field avoids the IME independently. Never
        // ask the viewer to refit the entire document to the remaining space.
        resizeToAvoidBottomInset: !_annotating,
        appBar: _fullscreen
            ? null
            : piPageHeader(
                context,
                _showPdf ? _pdfName : _name,
                actions: [
                  if (widget.pageLabel case final label?)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      child: Text(
                        label,
                        style: const TextStyle(color: piPageSecondary),
                      ),
                    ),
                  if (_annotating) ...[
                    if (_comments.isNotEmpty)
                      TextButton(
                        onPressed: _busy ? null : _review,
                        child: Text('注释 ${_comments.length}'),
                      ),
                    TextButton(
                      onPressed: _busy ? null : _done,
                      child: const Text('完成'),
                    ),
                  ] else if (widget.confirmOriginal)
                    TextButton(
                      onPressed:
                          !_busy &&
                              _bytes != null &&
                              (_extension != 'pdf' || _pdfReady)
                          ? () => _save(_name, _bytes!, _hash!)
                          : null,
                      child: const Text('确认保存'),
                    )
                  else if (_showPdf)
                    TextButton(
                      onPressed: _pdfReady && !_busy
                          ? () => _save(_pdfName, _pdf!, _pdfHash!)
                          : null,
                      child: const Text('确认保存'),
                    )
                  else
                    _menu(),
                ],
              ),
        body: SafeArea(
          maintainBottomViewPadding: _annotating,
          child: Column(
            children: [
              if (_status != null)
                _Message(_status!)
              else if (!_showPdf && !_image && _document?.notice != null)
                _Message(_document!.notice!),
              Expanded(child: _body()),
              if (previewingPdf && _pdfReady)
                _Message(
                  _annotating && _comments.isEmpty && _pendingPin == null
                      ? '点选要修改的位置　·　$_page / $_pages'
                      : '$_page / $_pages',
                  singleLine: true,
                ),
            ],
          ),
        ),
        floatingActionButton: _fullscreen
            ? IconButton.filledTonal(
                tooltip: '退出全屏',
                onPressed: _back,
                icon: const Icon(Icons.fullscreen_exit),
              )
            : null,
      ),
    );
  }
}

class _Message extends StatelessWidget {
  const _Message(this.value, {this.singleLine = false});
  final String value;
  final bool singleLine;
  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 9),
      child: Text(
        value,
        maxLines: singleLine ? 1 : null,
        overflow: singleLine ? TextOverflow.ellipsis : null,
        style: const TextStyle(fontSize: 13, color: piPageSecondary),
      ),
    ),
  );
}
