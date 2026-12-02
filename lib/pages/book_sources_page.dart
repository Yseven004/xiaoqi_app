import 'dart:typed_data';

import 'package:flutter/foundation.dart' show compute;
import 'package:flutter/material.dart';
import 'package:pdfrx/pdfrx.dart';

import '../config/book_flow_theme.dart';
import '../models/book_source.dart';
import '../models/xiaoqi_document.dart';
import '../services/book_library_service.dart';
import '../services/docx_document_service.dart';
import '../services/source_document_loader.dart';
import '../widgets/book_editor_dialog.dart';
import '../widgets/xiaoqi_document_block_view.dart';

class _SourceFormatBadge extends StatelessWidget {
  const _SourceFormatBadge({required this.format});

  final String format;

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: 56,
    child: Stack(
      children: [
        bookEditorIcon('file', size: 56),
        Align(
          alignment: const Alignment(0, .42),
          child: SizedBox(
            width: 29,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                _sourceFormatLabel(format),
                style: const TextStyle(
                  color: BookFlowTheme.ink,
                  fontSize: 10,
                  height: 1,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
        ),
      ],
    ),
  );
}

class _SourcesIconButton extends StatelessWidget {
  const _SourcesIconButton({
    required this.tooltip,
    required this.icon,
    required this.onTap,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: tooltip,
    child: IconButton(
      onPressed: onTap,
      tooltip: tooltip,
      icon: Icon(icon, size: 28),
      color: BookFlowTheme.detailPrimary,
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
    ),
  );
}

class PdfSourceReaderPage extends StatefulWidget {
  const PdfSourceReaderPage({
    super.key,
    required String this.path,
    required this.title,
    this.initialPage = 1,
  }) : _attachmentBytes = null,
       _attachmentSourceName = null;

  const PdfSourceReaderPage.attachment({
    super.key,
    required Uint8List bytes,
    required String sourceName,
    required this.title,
  }) : path = null,
       initialPage = 1,
       _attachmentBytes = bytes,
       _attachmentSourceName = sourceName;

  final String? path;
  final String title;
  final int initialPage;
  final Uint8List? _attachmentBytes;
  final String? _attachmentSourceName;
  @override
  State<PdfSourceReaderPage> createState() => _PdfSourceReaderPageState();
}

class _PdfSourceReaderPageState extends State<PdfSourceReaderPage> {
  late final PdfViewerController _controller;
  late int _page = widget.initialPage;

  @override
  void initState() {
    super.initState();
    _controller = PdfViewerController();
  }

  @override
  void dispose() {
    super.dispose();
  }

  Widget _buildViewer() {
    final params = PdfViewerParams(
      onPageChanged: (page) {
        if (page != null && mounted) setState(() => _page = page);
      },
      loadingBannerBuilder: (_, _, _) =>
          const _ReaderPlaceholder(text: '资料正在打开'),
      errorBannerBuilder: (_, error, _, _) => _ReaderError(error: error),
    );
    final bytes = widget._attachmentBytes;
    if (bytes != null) {
      return PdfViewer.data(
        bytes,
        sourceName: widget._attachmentSourceName!,
        controller: _controller,
        params: params,
      );
    }
    return PdfViewer.file(
      widget.path!,
      initialPageNumber: widget.initialPage,
      controller: _controller,
      params: params,
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: BookFlowTheme.detailCanvas,
    body: SafeArea(
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
            child: Row(
              children: [
                _SourcesIconButton(
                  tooltip: widget._attachmentBytes == null ? '返回本书资料' : '返回对话',
                  icon: Icons.chevron_left_rounded,
                  onTap: () => Navigator.of(context).pop(),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    widget.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: BookFlowTheme.heading,
                  ),
                ),
                Text('第 $_page 页', style: BookFlowTheme.caption),
              ],
            ),
          ),
          Expanded(child: _buildViewer()),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: Row(
              children: [
                const Spacer(),
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: Text(
                    widget._attachmentBytes == null ? '回到书籍详情' : '返回对话',
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}

class DocxAttachmentReaderPage extends StatefulWidget {
  const DocxAttachmentReaderPage({
    super.key,
    required this.bytes,
    required this.title,
  });

  final Uint8List bytes;
  final String title;

  @override
  State<DocxAttachmentReaderPage> createState() =>
      _DocxAttachmentReaderPageState();
}

class _DocxAttachmentReaderPageState extends State<DocxAttachmentReaderPage> {
  late final Future<XiaoqiDocument> _documentFuture;

  @override
  void initState() {
    super.initState();
    _documentFuture = compute(
      const DocxDocumentService().parseBytes,
      widget.bytes,
      debugLabel: 'read DOCX attachment',
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: BookFlowTheme.detailCanvas,
    body: SafeArea(
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
            child: Row(
              children: [
                _SourcesIconButton(
                  tooltip: '返回对话',
                  icon: Icons.chevron_left_rounded,
                  onTap: () => Navigator.of(context).pop(),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    widget.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: BookFlowTheme.heading,
                  ),
                ),
                const _SourceFormatBadge(format: 'docx'),
              ],
            ),
          ),
          Expanded(
            child: FutureBuilder<XiaoqiDocument>(
              future: _documentFuture,
              builder: (context, snapshot) {
                if (snapshot.connectionState != ConnectionState.done) {
                  return const _ReaderPlaceholder(text: '正在打开文档');
                }
                final document = snapshot.data;
                if (document == null) {
                  return const _ReaderError(
                    format: 'docx',
                    error: '无法预览文档，请下载原文件后打开。',
                  );
                }
                final blocks = [
                  for (final chapter in document.chapters)
                    for (final block in chapter.blocks)
                      if (block.kind != 'page_break') block,
                ];
                if (blocks.isEmpty) {
                  return const _ReaderPlaceholder(text: '此文件没有可预览的正文');
                }
                final assets = {
                  for (final asset in document.assets) asset.id: asset,
                };
                return ListView.builder(
                  padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
                  itemCount: blocks.length,
                  itemBuilder: (context, index) {
                    final block = blocks[index];
                    return XiaoqiDocumentBlockView(
                      block: block,
                      asset: assets[block.assetId],
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    ),
  );
}

class EpubSourceReaderPage extends StatefulWidget {
  const EpubSourceReaderPage({
    super.key,
    required BookSourceRecord this.source,
    this.bookLibraryService,
    this.chapterId,
  }) : attachmentPath = null,
       attachmentName = null;
  const EpubSourceReaderPage.attachment({
    super.key,
    required String path,
    required String title,
    this.chapterId,
  }) : attachmentPath = path,
       attachmentName = title,
       source = null,
       bookLibraryService = null;
  final String? chapterId, attachmentPath, attachmentName;

  final BookSourceRecord? source;
  final BookLibraryService? bookLibraryService;

  @override
  State<EpubSourceReaderPage> createState() => _EpubSourceReaderPageState();
}

class _EpubSourceReaderPageState extends State<EpubSourceReaderPage> {
  late final Future<XiaoqiDocument> _documentFuture;

  @override
  void initState() {
    super.initState();
    _documentFuture = _loadDocument();
  }

  Future<XiaoqiDocument> _loadDocument() async {
    final source = widget.source;
    if (source == null)
      return const SourceDocumentLoader().parseFile(
        widget.attachmentPath!,
        format: 'epub',
      );
    final revision = await widget.bookLibraryService?.loadBookSourceRevision(
      source,
    );
    return revision ??
        await SourceDocumentLoader.parseBookSourceInBackground(source);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: BookFlowTheme.detailCanvas,
    body: SafeArea(
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
            child: Row(
              children: [
                _SourcesIconButton(
                  tooltip: '返回本书资料',
                  icon: Icons.chevron_left_rounded,
                  onTap: () => Navigator.of(context).pop(),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    widget.source?.displayName ?? widget.attachmentName!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: BookFlowTheme.heading,
                  ),
                ),
                const _SourceFormatBadge(format: 'epub'),
              ],
            ),
          ),
          Expanded(
            child: FutureBuilder<XiaoqiDocument>(
              future: _documentFuture,
              builder: (context, snapshot) {
                if (snapshot.connectionState != ConnectionState.done) {
                  return const _ReaderPlaceholder(text: '正在整理 EPUB 章节');
                }
                if (snapshot.hasError || snapshot.data == null) {
                  return _ReaderError(
                    error: snapshot.error ?? '未读取到 EPUB 内容',
                    format: 'epub',
                  );
                }
                final document = snapshot.data!;
                if (widget.chapterId case final String id) {
                  final chapter = document.chapters
                      .where(
                        (c) => c.id == id || c.id == 'epub:$id' || c.href == id,
                      )
                      .firstOrNull;
                  if (chapter == null)
                    return const _ReaderPlaceholder(text: '此章节在该版本中不可用');
                  return ListView(
                    padding: const EdgeInsets.all(20),
                    children: [
                      Text(chapter.title, style: BookFlowTheme.heading),
                      const SizedBox(height: 12),
                      SelectableText(
                        chapter.plainText,
                        style: BookFlowTheme.body,
                      ),
                    ],
                  );
                }
                return _EpubDocumentView(document: document);
              },
            ),
          ),
        ],
      ),
    ),
  );
}

class _EpubDocumentView extends StatelessWidget {
  const _EpubDocumentView({required this.document});

  final XiaoqiDocument document;

  @override
  Widget build(BuildContext context) => ListView.separated(
    padding: const EdgeInsets.fromLTRB(20, 10, 20, 32),
    itemCount: document.chapters.length + 1,
    separatorBuilder: (_, _) => const SizedBox(height: 12),
    itemBuilder: (context, index) {
      if (index == 0) {
        return _EpubDocumentHeader(document: document);
      }
      final chapter = document.chapters[index - 1];
      return Card(
        margin: EdgeInsets.zero,
        color: BookFlowTheme.surface,
        elevation: 0,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        child: ExpansionTile(
          initiallyExpanded: index == 1,
          tilePadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
          childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 18),
          title: Text(chapter.title, style: _sourceTitle),
          subtitle: Text('第 ${index} 节', style: BookFlowTheme.caption),
          children: [
            Align(
              alignment: Alignment.centerLeft,
              child: SelectableText(
                chapter.plainText,
                style: BookFlowTheme.body,
              ),
            ),
          ],
        ),
      );
    },
  );
}

class _EpubDocumentHeader extends StatelessWidget {
  const _EpubDocumentHeader({required this.document});

  final XiaoqiDocument document;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.fromLTRB(18, 18, 18, 16),
    decoration: BoxDecoration(
      color: BookFlowTheme.surface,
      borderRadius: BorderRadius.circular(18),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          document.title.isEmpty
              ? '${document.format == 'markdown' ? 'Markdown' : document.format.toUpperCase()} 资料'
              : document.title,
          style: BookFlowTheme.heading.copyWith(fontSize: 21),
        ),
        if (document.author.isNotEmpty) ...[
          const SizedBox(height: 6),
          Text(document.author, style: BookFlowTheme.caption),
        ],
        const SizedBox(height: 10),
        Text(
          '已读取 ${document.chapters.length} 个章节',
          style: BookFlowTheme.caption,
        ),
      ],
    ),
  );
}

class _ReaderPlaceholder extends StatelessWidget {
  const _ReaderPlaceholder({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: BookFlowTheme.detailCanvas,
    child: Center(child: Text(text, style: BookFlowTheme.caption)),
  );
}

class _ReaderError extends StatelessWidget {
  const _ReaderError({required this.error, this.format = 'pdf'});

  final Object error;
  final String format;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(28),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            format == 'epub'
                ? Icons.menu_book_outlined
                : format == 'pdf'
                ? Icons.picture_as_pdf_outlined
                : Icons.description_outlined,
            size: 42,
          ),
          const SizedBox(height: 12),
          Text('这份 ${_sourceFormatLabel(format)} 资料暂时打不开', style: _sourceTitle),
          const SizedBox(height: 6),
          Text(
            '$error',
            style: BookFlowTheme.caption,
            textAlign: TextAlign.center,
          ),
        ],
      ),
    ),
  );
}

const _sourceTitle = TextStyle(
  color: BookFlowTheme.ink,
  fontSize: 16,
  height: 1.3,
  fontWeight: FontWeight.w700,
);

class TextSourceReaderPage extends StatefulWidget {
  const TextSourceReaderPage({required this.source, this.bookLibraryService});

  final BookSourceRecord source;
  final BookLibraryService? bookLibraryService;

  @override
  State<TextSourceReaderPage> createState() => _TextSourceReaderPageState();
}

class _TextSourceReaderPageState extends State<TextSourceReaderPage> {
  late final Future<XiaoqiDocument> _documentFuture;

  @override
  void initState() {
    super.initState();
    _documentFuture = _loadDocument();
  }

  Future<XiaoqiDocument> _loadDocument() async {
    final revision = await widget.bookLibraryService?.loadBookSourceRevision(
      widget.source,
    );
    final loader = const SourceDocumentLoader();
    return revision ??
        await loader.parseFile(
          widget.source.filePath,
          format: widget.source.format,
        );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: BookFlowTheme.detailCanvas,
    body: SafeArea(
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
            child: Row(
              children: [
                _SourcesIconButton(
                  tooltip: '返回本书资料',
                  icon: Icons.chevron_left_rounded,
                  onTap: () => Navigator.of(context).pop(),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    widget.source.displayName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: BookFlowTheme.heading,
                  ),
                ),
                _SourceFormatBadge(format: widget.source.format),
              ],
            ),
          ),
          Expanded(
            child: FutureBuilder<XiaoqiDocument>(
              future: _documentFuture,
              builder: (context, snapshot) {
                if (snapshot.connectionState != ConnectionState.done) {
                  return const _ReaderPlaceholder(text: '正在整理文档内容');
                }
                if (snapshot.hasError || snapshot.data == null) {
                  return _ReaderError(
                    error: snapshot.error ?? '未读取到文档内容',
                    format: widget.source.format,
                  );
                }
                return _EpubDocumentView(document: snapshot.data!);
              },
            ),
          ),
        ],
      ),
    ),
  );
}

String _sourceFormatLabel(String format) =>
    format == 'markdown' ? 'MD' : format.toUpperCase();
