import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../features/capabilities/presentation/official_tool_scope.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../config/book_flow_theme.dart';
import '../features/capabilities/data/capability_cloud_sync.dart';
import '../features/capabilities/presentation/skill_presentation.dart';
import '../models/book_library_item.dart';
import '../models/book_recognition.dart';
import '../models/book_source.dart';
import '../services/book_source_metadata.dart';
import 'book_cover.dart';
import 'book_editor_dialog.dart';
import 'book_metadata_form_sheet.dart';

enum BookAddAction { scan, importPdf, importFromWechat, findOnline }

Future<T?> pushAccountBookImportRoute<T>(
  NavigatorState navigator,
  Route<T> route,
) async {
  final session = CapabilityCloudSync.instance.emailSessionRevision;
  final revision = session.value;
  void closeOldAccountRoute() {
    if (session.value == revision) return;
    scheduleMicrotask(() {
      if (route.isActive) navigator.removeRoute(route);
    });
  }

  session.addListener(closeOldAccountRoute);
  try {
    final result = await navigator.push(route);
    return session.value == revision ? result : null;
  } finally {
    session.removeListener(closeOldAccountRoute);
  }
}

Future<BookAddAction?> showBookAddSourceSheet(
  BuildContext context, {
  BuildContext? anchorContext,
  bool forExistingBook = false,
}) {
  FocusManager.instance.primaryFocus?.unfocus();
  final navigator = Navigator.of(context, rootNavigator: true);
  final overlay = navigator.overlay;
  final anchored = anchorContext != null;
  final fromLibrary = !forExistingBook && anchored;
  final route = RawDialogRoute<BookAddAction>(
    barrierDismissible: true,
    barrierLabel: forExistingBook
        ? '关闭导入资料'
        : fromLibrary
        ? '关闭导入书籍'
        : '关闭添加图书',
    barrierColor: anchored ? const Color(0x55000000) : const Color(0x40000000),
    transitionDuration: const Duration(milliseconds: 160),
    pageBuilder: (_, _, _) => LayoutBuilder(
      builder: (context, constraints) {
        final padding = MediaQuery.viewPaddingOf(context);
        const margin = 16.0;
        final minLeft = padding.left + margin;
        final maxRight = constraints.maxWidth - padding.right - margin;
        final maxBottom = constraints.maxHeight - padding.bottom - margin;
        final minTop = padding.top + margin;
        final width = math.min(
          anchored ? 304.0 : 320.0,
          math.max(0.0, maxRight - minLeft),
        );
        final overlayBox = overlay?.context.findRenderObject();
        final anchorBox = anchorContext?.mounted == true
            ? anchorContext!.findRenderObject()
            : null;
        if (anchored &&
            overlayBox is RenderBox &&
            anchorBox is RenderBox &&
            anchorBox.attached &&
            anchorBox.hasSize) {
          final anchor =
              anchorBox.localToGlobal(Offset.zero, ancestor: overlayBox) &
              anchorBox.size;
          final top = math.max(minTop, anchor.bottom + 14);
          if (maxBottom - top >= 96) {
            final left = (anchor.right - width)
                .clamp(minLeft, maxRight - width)
                .toDouble();
            return Stack(
              children: [
                Positioned(
                  left: left,
                  top: top,
                  width: width,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(maxHeight: maxBottom - top),
                    child: BookAddSourceCard(
                      fromLibrary: fromLibrary,
                      forExistingBook: forExistingBook,
                      pointerCenter: (anchor.center.dx - left)
                          .clamp(16.0, math.max(16.0, width - 16))
                          .toDouble(),
                    ),
                  ),
                ),
              ],
            );
          }
        }
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(margin),
            child: Center(
              child: SizedBox(
                width: width,
                child: BookAddSourceCard(
                  fromLibrary: fromLibrary,
                  forExistingBook: forExistingBook,
                ),
              ),
            ),
          ),
        );
      },
    ),
    transitionBuilder: (_, animation, _, child) => FadeTransition(
      opacity: animation.drive(CurveTween(curve: Curves.easeOut)),
      child: child,
    ),
  );
  final policy = OfficialToolScope.policy(context);
  bool enabled() => officialToolEnabled(policy.value, readingPluginId);
  if (!enabled()) return Future.value();
  void closeDisabled() {
    if (!enabled() && route.isActive) navigator.removeRoute(route);
  }

  policy.addListener(closeDisabled);
  final result = forExistingBook
      ? pushAccountBookImportRoute(navigator, route)
      : navigator.push(route);
  return result.whenComplete(() => policy.removeListener(closeDisabled));
}

Future<BookPdfImportSelection?> showBookPdfImportSheet({
  required BuildContext context,
  required PlatformFile file,
  required List<BookLibraryItem> books,
  BookEditorRoutePresenter presentRoute = openBookEditorRoute,
}) => presentRoute(
  context,
  () => showModalBottomSheet<BookPdfImportSelection>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    barrierColor: const Color(0x99000000),
    builder: (_) => _BookPdfImportSheet(
      file: file,
      books: books,
      presentRoute: presentRoute,
    ),
  ),
);

class BookPdfImportSelection {
  const BookPdfImportSelection.existing(this.bookId)
    : newBook = null,
      metadataPreview = null,
      shouldReselect = false;

  const BookPdfImportSelection.newBook(this.newBook, [this.metadataPreview])
    : bookId = null,
      shouldReselect = false;

  const BookPdfImportSelection.reselect()
    : bookId = null,
      newBook = null,
      metadataPreview = null,
      shouldReselect = true;

  final int? bookId;
  final BookRecord? newBook;
  final BookSourceMetadataPreview? metadataPreview;
  final bool shouldReselect;
}

class BookAddSourceCard extends StatefulWidget {
  const BookAddSourceCard({
    super.key,
    this.fromLibrary = false,
    this.forExistingBook = false,
    this.pointerCenter,
    this.onSelected,
  });

  final bool fromLibrary;
  final bool forExistingBook;
  final double? pointerCenter;
  final ValueChanged<BookAddAction?>? onSelected;

  @override
  State<BookAddSourceCard> createState() => _BookAddSourceCardState();
}

class _BookAddSourceCardState extends State<BookAddSourceCard> {
  void _finish([BookAddAction? action]) {
    if (ModalRoute.of(context)?.isCurrent == true) {
      if (widget.onSelected case final select?) {
        select(action);
      } else {
        Navigator.of(context).pop(action);
      }
    }
  }

  Widget _card(BuildContext context) => Material(
    color: BookFlowTheme.surface,
    surfaceTintColor: Colors.transparent,
    shadowColor: const Color(0x50000000),
    elevation: 12,
    borderRadius: BorderRadius.circular(16),
    clipBehavior: Clip.antiAlias,
    child: SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Padding(
                  padding: EdgeInsets.symmetric(
                    vertical: widget.fromLibrary || widget.pointerCenter != null
                        ? 9
                        : 0,
                  ),
                  child: Text(
                    widget.forExistingBook
                        ? '导入资料'
                        : widget.fromLibrary
                        ? '导入书籍'
                        : '添加图书',
                    style: const TextStyle(
                      color: BookFlowTheme.ink,
                      fontSize: 18,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
              if (widget.pointerCenter == null)
                IconButton(
                  tooltip: '关闭',
                  onPressed: _finish,
                  icon: SvgPicture.asset(
                    'assets/icons/extension_market/detail/close.svg',
                    width: 18,
                    height: 18,
                    colorFilter: const ColorFilter.mode(
                      BookFlowTheme.inkSecondary,
                      BlendMode.srcIn,
                    ),
                  ),
                ),
            ],
          ),
          const Text('支持 PDF、EPUB', style: BookFlowTheme.caption),
          const SizedBox(height: 16),
          const Divider(height: 1, color: Color(0xFFEBEBEB)),
          const SizedBox(height: 7),
          if (!widget.forExistingBook &&
              OfficialToolScope.allows(context, isbnScannerId))
            _SourceActionCard(
              icon: const CapabilityArtwork(
                catalogId: 'isbn-scanner',
                kind: 'plugin',
              ),
              title: '扫描/输入 ISBN',
              onTap: () => _finish(BookAddAction.scan),
            ),
          _SourceActionCard(
            icon: _sourceActionGlyph(
              'assets/icons/extension_market/detail/folder.svg',
            ),
            title: '本机导入',
            onTap: () => _finish(BookAddAction.importPdf),
          ),
          _SourceActionCard(
            icon: _sourceActionGlyph(
              'assets/images/home_attachment_wechat.svg',
            ),
            title: '微信导入',
            onTap: () => _finish(BookAddAction.importFromWechat),
          ),
          if (OfficialToolScope.allows(context, onlineBookSearchId))
            _SourceActionCard(
              icon: const CapabilityArtwork(
                catalogId: onlineBookSearchId,
                kind: 'plugin',
              ),
              title: '网上找书',
              onTap: () => _finish(BookAddAction.findOnline),
            ),
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final pointerCenter = widget.pointerCenter;
    final card = _card(context);
    if (pointerCenter == null) return card;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        card,
        Positioned(
          left: pointerCenter - 13,
          top: -14,
          child: IgnorePointer(
            child: SvgPicture.asset(
              'assets/images/book_import_menu_pointer.svg',
              width: 26,
              height: 15,
            ),
          ),
        ),
      ],
    );
  }
}

Widget _sourceActionGlyph(String asset) => SvgPicture.asset(
  asset,
  colorFilter: const ColorFilter.mode(BookFlowTheme.ink, BlendMode.srcIn),
  excludeFromSemantics: true,
);

class _SourceActionCard extends StatelessWidget {
  const _SourceActionCard({
    required this.icon,
    required this.title,
    required this.onTap,
  });

  final Widget icon;
  final String title;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onTap,
    borderRadius: BorderRadius.circular(8),
    child: ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 50),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
        child: Row(
          children: [
            SizedBox.square(dimension: 24, child: icon),
            const SizedBox(width: 22),
            Expanded(
              child: Text(
                title,
                style: const TextStyle(
                  fontSize: 17,
                  height: 1.35,
                  fontWeight: FontWeight.w600,
                  color: BookFlowTheme.ink,
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class _BookPdfImportSheet extends StatefulWidget {
  const _BookPdfImportSheet({
    required this.file,
    required this.books,
    required this.presentRoute,
  });

  final PlatformFile file;
  final List<BookLibraryItem> books;
  final BookEditorRoutePresenter presentRoute;

  @override
  State<_BookPdfImportSheet> createState() => _BookPdfImportSheetState();
}

class _BookPdfImportSheetState extends State<_BookPdfImportSheet> {
  int? _selectedBookId;
  bool _readingMetadata = false;

  @override
  void initState() {
    super.initState();
    _selectedBookId = widget.books.isEmpty ? null : widget.books.first.book.id;
  }

  Future<void> _createNewBook() async {
    if (_readingMetadata) return;
    setState(() => _readingMetadata = true);
    final fallback = BookRecord(
      title: _suggestedTitle(widget.file.name),
      source: 'local_${inferBookSourceFormat(widget.file.name)}',
      isCustom: true,
    );
    BookSourceMetadataPreview? preview;
    Directory? sourceDirectory;
    File? sourceFile;
    try {
      var path = widget.file.path;
      if (path == null || path.isEmpty || !await File(path).exists()) {
        try {
          sourceDirectory = await (await getTemporaryDirectory()).createTemp(
            'book-import-preview-',
          );
          sourceFile = File(p.join(sourceDirectory.path, 'original'));
          await widget.file.xFile.saveTo(sourceFile.path);
          path = sourceFile.path;
        } on Object {
          // Keep manual confirmation available if the preview cannot be made.
        }
      }
      if (path != null && path.isNotEmpty) {
        preview = await BookSourceMetadataPreview.read(path, fallback);
      }
      if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
      final selected = await showBookMetadataForm(
        context: context,
        initial: preview?.book ?? fallback,
        presentRoute: widget.presentRoute,
      );
      if (!mounted || selected == null) return;
      Navigator.of(
        context,
      ).pop(BookPdfImportSelection.newBook(selected.book, preview));
      preview = null;
    } finally {
      if (preview != null) unawaited(preview.dispose());
      if (mounted) setState(() => _readingMetadata = false);
      try {
        if (await sourceFile?.exists() == true) await sourceFile!.delete();
        await sourceDirectory?.delete();
      } on FileSystemException {
        // The source preview only exists in the temporary directory.
      }
    }
  }

  @override
  Widget build(BuildContext context) => Material(
    color: BookFlowTheme.surface,
    borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
    clipBehavior: Clip.antiAlias,
    child: SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 42,
                  height: 5,
                  decoration: BoxDecoration(
                    color: const Color(0xFFD5D8DE),
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
              ),
              const SizedBox(height: 22),
              const Text('添加到书籍', style: BookFlowTheme.heading),
              const SizedBox(height: 16),
              _PdfFileCard(
                file: widget.file,
                onReselect: () {
                  if (!_readingMetadata) {
                    Navigator.of(
                      context,
                    ).pop(const BookPdfImportSelection.reselect());
                  }
                },
              ),
              const SizedBox(height: 12),
              if (widget.books.isNotEmpty) ...[
                _ImportChoiceCard(
                  selected: _selectedBookId != null,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const _ChoiceIcon(icon: Icons.menu_book_rounded),
                          const SizedBox(width: 12),
                          const Expanded(
                            child: Text('关联已有书籍', style: _bookCardTitle),
                          ),
                          DecoratedBox(
                            decoration: BoxDecoration(
                              color: const Color(0xFFF2F2F2),
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: const Padding(
                              padding: EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 5,
                              ),
                              child: Text(
                                '推荐',
                                style: TextStyle(
                                  color: BookFlowTheme.inkSecondary,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Padding(
                        padding: const EdgeInsets.only(left: 52),
                        child: Text(
                          '只显示尚未导入正文的书籍',
                          style: BookFlowTheme.caption,
                        ),
                      ),
                      const SizedBox(height: 12),
                      ...widget.books.map(
                        (item) => _BookChoiceRow(
                          item: item,
                          selected: item.book.id == _selectedBookId,
                          onTap: item.book.id == null
                              ? null
                              : () => setState(
                                  () => _selectedBookId = item.book.id,
                                ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton(
                          onPressed: _selectedBookId == null || _readingMetadata
                              ? null
                              : () => Navigator.of(context).pop(
                                  BookPdfImportSelection.existing(
                                    _selectedBookId!,
                                  ),
                                ),
                          style: FilledButton.styleFrom(
                            backgroundColor: BookFlowTheme.ink,
                            foregroundColor: Colors.white,
                            minimumSize: const Size.fromHeight(48),
                          ),
                          child: const Text('确认关联并导入'),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
              ],
              _ImportChoiceCard(
                onTap: _readingMetadata ? null : _createNewBook,
                child: Row(
                  children: [
                    const _ChoiceIcon(icon: Icons.note_add_rounded),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('创建新书并关联', style: _bookCardTitle),
                          const SizedBox(height: 4),
                          Text(
                            _readingMetadata
                                ? '正在读取原书资料…'
                                : '没有对应书籍？用这份资料创建一本新书',
                            style: BookFlowTheme.caption,
                          ),
                        ],
                      ),
                    ),
                    const Icon(
                      Icons.chevron_right_rounded,
                      color: BookFlowTheme.inkSecondary,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              const Row(
                children: [
                  Icon(
                    Icons.verified_user_outlined,
                    size: 20,
                    color: BookFlowTheme.inkSecondary,
                  ),
                  SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '文件将保存在本机；解析失败不会删除原文件',
                      style: BookFlowTheme.caption,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                style: TextButton.styleFrom(
                  foregroundColor: BookFlowTheme.ink,
                  minimumSize: const Size(48, 48),
                ),
                child: const Text('取消'),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class _ImportChoiceCard extends StatelessWidget {
  const _ImportChoiceCard({
    required this.child,
    this.onTap,
    this.selected = false,
  });

  final Widget child;
  final VoidCallback? onTap;
  final bool selected;

  @override
  Widget build(BuildContext context) => Material(
    color: selected ? const Color(0xFFF2F2F2) : BookFlowTheme.surface,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(18),
      side: BorderSide(
        color: selected ? BookFlowTheme.ink : const Color(0xFFD5D8DE),
        width: selected ? 1.5 : 1,
      ),
    ),
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(18),
      child: Padding(padding: const EdgeInsets.all(16), child: child),
    ),
  );
}

class _PdfFileCard extends StatelessWidget {
  const _PdfFileCard({required this.file, required this.onReselect});

  final PlatformFile file;
  final VoidCallback onReselect;

  @override
  Widget build(BuildContext context) {
    final formatLabel = _formatLabel(file.name);
    final fileSize = file.lengthSync();
    return DecoratedBox(
      decoration: BoxDecoration(
        color: const Color(0xFFF2F2F2),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Row(
          children: [
            DecoratedBox(
              decoration: BoxDecoration(
                color: BookFlowTheme.ink,
                borderRadius: BorderRadius.circular(10),
              ),
              child: SizedBox(
                width: 48,
                height: 58,
                child: Center(
                  child: Text(
                    formatLabel,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 14,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    file.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: _bookCardTitle,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    fileSize == null ? '大小未知' : _formatBytes(fileSize),
                    style: BookFlowTheme.caption,
                  ),
                ],
              ),
            ),
            TextButton(
              onPressed: onReselect,
              style: TextButton.styleFrom(
                foregroundColor: BookFlowTheme.ink,
                minimumSize: const Size(48, 48),
              ),
              child: const Text('重新选择'),
            ),
          ],
        ),
      ),
    );
  }
}

String _formatLabel(String fileName) =>
    inferBookSourceFormat(fileName).toUpperCase();

class _ChoiceIcon extends StatelessWidget {
  const _ChoiceIcon({required this.icon});

  final IconData icon;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: const BoxDecoration(
      color: Color(0xFFF2F2F2),
      shape: BoxShape.circle,
    ),
    child: Padding(
      padding: const EdgeInsets.all(12),
      child: Icon(icon, color: BookFlowTheme.ink, size: 23),
    ),
  );
}

class _BookChoiceRow extends StatelessWidget {
  const _BookChoiceRow({
    required this.item,
    required this.selected,
    required this.onTap,
  });

  final BookLibraryItem item;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Material(
    color: selected ? const Color(0xFFF2F2F2) : Colors.white,
    borderRadius: BorderRadius.circular(8),
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: Row(
          children: [
            SizedBox(width: 44, height: 60, child: BookCover(book: item.book)),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(item.book.title, style: _bookCardTitle),
                  const SizedBox(height: 3),
                  Text(
                    item.book.metadataLabel.isEmpty
                        ? '资料 ${item.recognizedPageCount + item.noteCount} 条'
                        : item.book.metadataLabel,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: BookFlowTheme.caption,
                  ),
                ],
              ),
            ),
            Icon(
              selected
                  ? Icons.radio_button_checked_rounded
                  : Icons.radio_button_off_rounded,
              color: selected ? BookFlowTheme.ink : BookFlowTheme.inkSecondary,
            ),
          ],
        ),
      ),
    ),
  );
}

String _formatBytes(int bytes) {
  if (bytes < 1024 * 1024) return '${(bytes / 1024).ceil()} KB';
  return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
}

String _suggestedTitle(String fileName) {
  final withoutExtension = fileName.replaceFirst(RegExp(r'\.[^.]+$'), '');
  return withoutExtension.trim().isEmpty ? '待确认书籍' : withoutExtension.trim();
}

const _bookCardTitle = TextStyle(
  color: BookFlowTheme.ink,
  fontSize: 15,
  height: 1.3,
  fontWeight: FontWeight.w700,
);
