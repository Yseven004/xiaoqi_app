import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../models/reader_pagination.dart';
import '../models/xiaoqi_document.dart';
import 'document_text_style.dart';
import 'reader_paper_turn.dart';

part 'companion_pdf_pagination_cache.dart';

typedef ReaderBlockSliceBuilder =
    Widget Function(
      BuildContext context,
      ReaderBlockSlice slice,
      ValueChanged<bool> onSelectionChanged,
    );
typedef ReaderAnchorRemapper =
    FlowReaderAnchor Function(
      XiaoqiDocument previous,
      XiaoqiDocument current,
      FlowReaderAnchor anchor,
    );

/// Displays a format-neutral document as horizontally paginated screen pages.
///
/// The source document stays immutable. Pagination only creates references to
/// blocks and text ranges so an anchor can be resolved again after a resize or
/// text-scale change.
final _chapterHeadingWhitespace = RegExp(r'[\s　]+');

String _chapterHeadingText(String value) =>
    value.replaceAll(_chapterHeadingWhitespace, ' ').trim();

bool _coverChapter(List<XiaoqiDocumentBlock> blocks) =>
    blocks.length == 1 &&
    blocks.first.kind == 'image' &&
    (blocks.first.assetId == 'epub-cover' ||
        blocks.first.attributes['coverPage'] == 'true');

bool _isPdfFigure(XiaoqiDocumentBlock block) =>
    block.kind == 'image' && block.attributes['minimumReadableWidth'] == null;

XiaoqiDocumentBlock _plainChapterBlock(XiaoqiDocumentChapter chapter) =>
    XiaoqiDocumentBlock(
      id: '${chapter.id}:plain',
      kind: 'paragraph',
      text: chapter.plainText,
      sourceLocator: chapter.sourceLocator,
    );

/// Optional external page controls use the very same bounds and animation as gestures.
class ReflowPageControls {
  void Function(int)? _go;
  void goTo(int oneBasedPage) => _go?.call(oneBasedPage - 1);
}

class ReflowDocumentPager extends StatefulWidget {
  const ReflowDocumentPager({
    super.key,
    required this.document,
    required this.sourceId,
    required this.initialChapterId,
    required this.mode,
    required this.blockBuilder,
    this.initialAnchor,
    this.remapAnchor,
    this.onAnchorChanged,
    this.onUserAnchorChanged,
    this.onChapterChanged,
    this.onProgressChanged,
    this.onLayoutReady,
    this.pdfLayoutCache,
    this.epubLayoutCache,
    this.epubPreview = false,
    this.navigationRevision = 0,
    this.verticalChapterTitleStyle,
    this.chapterTitleAlign = TextAlign.start,
    this.verticalPadding = const EdgeInsets.fromLTRB(24, 18, 24, 28),
    this.verticalBackground = Colors.white,
    this.onVisibleBlocksChanged,
    this.textStyleBuilder,
    this.translations,
    this.onPreviousDocument,
    this.onNextDocument,
    this.onScrollActivityChanged,
    this.onUserNavigationStart,
    this.userNavigationEnabled = true,
    this.previewTypography = false,
    this.paperTurn = false,
    this.inkCanvasBuilder,
    this.controls,
  });

  final ReflowPageControls? controls;
  final XiaoqiDocument document;
  final String sourceId;
  final String? initialChapterId;
  final ReaderPaginationMode mode;
  final FlowReaderAnchor? initialAnchor;
  final ReaderAnchorRemapper? remapAnchor;
  final ReaderBlockSliceBuilder blockBuilder;
  final ValueChanged<FlowReaderAnchor>? onAnchorChanged;
  final ValueChanged<FlowReaderAnchor>? onUserAnchorChanged;
  final ValueChanged<String>? onChapterChanged;
  final ValueChanged<ReaderPaginationProgress>? onProgressChanged;
  final ValueChanged<bool>? onLayoutReady;
  final File? pdfLayoutCache;
  final File? epubLayoutCache;
  final bool epubPreview;
  final int navigationRevision;
  final TextStyle? verticalChapterTitleStyle;
  final TextAlign chapterTitleAlign;
  final EdgeInsets verticalPadding;
  final Color verticalBackground;
  final ValueChanged<List<XiaoqiDocumentBlock>>? onVisibleBlocksChanged;
  final TextStyle Function(TextStyle)? textStyleBuilder;
  final Map<String, String>? translations;
  final VoidCallback? onPreviousDocument;
  final VoidCallback? onNextDocument;
  final ValueChanged<bool>? onScrollActivityChanged;
  final VoidCallback? onUserNavigationStart;
  final bool userNavigationEnabled;

  /// The controls are moving. Rewrap the visible content and defer indexing
  /// the whole book until the reader releases the slider.
  final bool previewTypography;
  final bool paperTurn;
  final Widget Function(BuildContext, FlowReaderAnchor)? inkCanvasBuilder;

  @override
  State<ReflowDocumentPager> createState() => _ReflowDocumentPagerState();
}

class _ReflowDocumentPagerState extends State<ReflowDocumentPager> {
  late PageController _pageController;
  late final ScrollController _verticalController;
  List<ReaderPageSlice> _pages = const [];
  Map<String, int> _chapterFirstPages = const {};
  Object? _layoutSignature;
  Object? _preparingSignature;
  FlowReaderAnchor? _requestedAnchor;
  int _currentPage = 0;
  bool _selectionActive = false;
  bool _isPreparing = false;
  bool _refreshingContinuousDocument = false;
  bool _seekOnPublish = false;
  int? _publishedLayout;
  Object? _reportedReadiness;
  bool _jumpPending = false;
  int _jumpRevision = 0;
  Timer? _continuousPublishDelay;
  int? _dragStartPage;
  final Map<String, GlobalKey> _verticalBlockKeys = {};
  final _verticalCanvasPosition =
      ValueNotifier<({FlowReaderAnchor anchor, double scrollOffset})?>(null);
  bool _verticalRestoreScheduled = false;
  Offset? _edgeStart;
  int? _edgePointer;
  bool _startedAtFirst = false;
  bool _startedAtLast = false;
  int? _verticalLayout;
  bool _adjustingVerticalPosition = false;
  bool _verticalUserMoved = false;
  bool _userScrollReported = false;
  bool _paperTurnActive = false;
  ({Object signature, int epoch, int layout, _PaginationPublish publish})?
  _deferredPaperPublish;

  /// Chapter whose pages are currently published on their own, before the
  /// chapters in front of it have been paginated.
  String? _provisionalChapterId;

  /// Cancels the pagination pass that a widget update, a relayout or dispose
  /// made obsolete.
  int _paginationEpoch = 0;
  double _prepareWidth = 0;
  double _prepareHeight = 0;
  int _prepareLayout = 0;
  TextScaler _prepareTextScaler = TextScaler.noScaling;

  @override
  void initState() {
    super.initState();
    widget.controls?._go = _goToPage;
    _pageController = PageController();
    _verticalController = ScrollController();
    _requestedAnchor = widget.initialAnchor;
    _verticalRestoreScheduled = widget.mode == ReaderPaginationMode.vertical;
  }

  @override
  void didUpdateWidget(covariant ReflowDocumentPager oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controls != widget.controls) {
      oldWidget.controls?._go = null;
      widget.controls?._go = _goToPage;
    }
    final explicitNavigation =
        oldWidget.navigationRevision != widget.navigationRevision;
    if (explicitNavigation) {
      _selectionActive = false;
      _jumpRevision++;
      _jumpPending = false;
    }
    if (oldWidget.userNavigationEnabled && !widget.userNavigationEnabled) {
      final controller = widget.mode == ReaderPaginationMode.vertical
          ? _verticalController
          : _pageController;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted ||
            widget.userNavigationEnabled ||
            !controller.hasClients) {
          return;
        }
        if (controller is PageController) {
          final page = controller.page;
          if (page != null) controller.jumpToPage(page.round());
        } else {
          controller.jumpTo(controller.offset);
        }
      });
    }
    if (oldWidget.document != widget.document ||
        oldWidget.sourceId != widget.sourceId) {
      final extendsPdfReflow =
          widget.document.format == 'pdf-reflow' &&
          oldWidget.document.format == widget.document.format &&
          oldWidget.sourceId == widget.sourceId &&
          oldWidget.mode == widget.mode;
      final completesEpub =
          oldWidget.epubPreview &&
          !widget.epubPreview &&
          oldWidget.sourceId == widget.sourceId &&
          oldWidget.mode == widget.mode;
      if (extendsPdfReflow || completesEpub) {
        final previous = _requestedAnchor;
        if (oldWidget.initialAnchor != widget.initialAnchor) {
          _requestedAnchor = widget.initialAnchor;
          _seekOnPublish = true;
        } else if (previous != null) {
          _requestedAnchor =
              widget.remapAnchor?.call(
                oldWidget.document,
                widget.document,
                previous,
              ) ??
              previous;
        }
        _continuousPublishDelay?.cancel();
        _paginationEpoch++;
        _preparingSignature = null;
        _layoutSignature = null;
        _refreshingContinuousDocument = _pages.isNotEmpty;
        if (completesEpub && widget.mode == ReaderPaginationMode.horizontal) {
          _seekOnPublish = true;
        }
        if (widget.mode == ReaderPaginationMode.vertical) {
          if (_seekOnPublish ||
              previous?.blockId != _requestedAnchor?.blockId) {
            _verticalRestoreScheduled = true;
          } else if (oldWidget.document.chapters.first.blocks.firstOrNull?.id !=
              widget.document.chapters.first.blocks.firstOrNull?.id) {
            _preserveContinuousVerticalOffset();
          }
          _seekOnPublish = false;
        }
      } else {
        _invalidatePagination(clearVerticalKeys: true);
        _requestedAnchor = widget.initialAnchor;
        // Switching from the full horizontal PDF to its vertical page window
        // replaces the document and mode in the same widget update.
        _verticalRestoreScheduled =
            widget.mode == ReaderPaginationMode.vertical;
      }
      _isPreparing = false;
    } else if (oldWidget.mode != widget.mode) {
      // A mode change makes the old screen-page pass obsolete. In particular,
      // do not let a horizontal pass keep measuring while vertical mode builds
      // its chapter, or let its later snapshots overwrite the new mode.
      final currentAnchor = _requestedAnchor;
      _invalidatePagination();
      _isPreparing = false;
      _requestedAnchor = currentAnchor ?? widget.initialAnchor;
      _verticalRestoreScheduled = widget.mode == ReaderPaginationMode.vertical;
    } else if (oldWidget.initialAnchor != widget.initialAnchor ||
        explicitNavigation) {
      _requestedAnchor = widget.initialAnchor;
      if (widget.mode == ReaderPaginationMode.vertical) {
        _verticalRestoreScheduled = true;
      } else {
        _seekHorizontalAnchor(explicitNavigation: explicitNavigation);
      }
    }
    if (widget.previewTypography &&
        !oldWidget.previewTypography &&
        _isPreparing &&
        _pages.isNotEmpty) {
      ++_paginationEpoch;
      _preparingSignature = null;
    }
  }

  void _seekHorizontalAnchor({required bool explicitNavigation}) {
    final target =
        _findAnchorPage(_pages, complete: !_isPreparing) ??
        (_requestedAnchor?.blockId == null
            ? _chapterFirstPages[_preferredChapterId()]
            : null);
    if (target != null || (!_isPreparing && _pages.isNotEmpty)) {
      _seekOnPublish = false;
      _currentPage = target ?? _resolveTargetPage();
      _scheduleJump(_currentPage);
      return;
    }
    if (explicitNavigation && _isPreparing) {
      // Retain the visible page while the new target takes priority. The
      // old pass cannot publish its earlier chapter over this request.
      _seekOnPublish = true;
      _restartPrepare();
    } else if (_isPreparing &&
        _provisionalChapterId != null &&
        _provisionalChapterId != _preferredChapterId()) {
      _restartPrepare();
    }
  }

  @override
  void dispose() {
    _paginationEpoch++;
    _continuousPublishDelay?.cancel();
    _pageController.dispose();
    _verticalController.dispose();
    widget.controls?._go = null;
    _verticalCanvasPosition.dispose();
    super.dispose();
  }

  void _invalidatePagination({bool clearVerticalKeys = false}) {
    _dragStartPage = null;
    _paginationEpoch++;
    _jumpRevision++;
    _jumpPending = false;
    _verticalUserMoved = false;
    _continuousPublishDelay?.cancel();
    _deferredPaperPublish = null;
    _layoutSignature = null;
    _preparingSignature = null;
    _pages = const [];
    _chapterFirstPages = const {};
    _provisionalChapterId = null;
    _refreshingContinuousDocument = false;
    _seekOnPublish = false;
    _publishedLayout = null;
    _currentPage = 0;
    if (clearVerticalKeys) _verticalBlockKeys.clear();
  }

  // Notify after the frame in which the requested position is installed.
  void _reportReadiness(Object signature, bool ready) {
    if (widget.onLayoutReady == null) return;
    final stamp = (signature, widget.mode, widget.initialAnchor, ready);
    if (_reportedReadiness == stamp) return;
    _reportedReadiness = stamp;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _reportedReadiness == stamp) {
        widget.onLayoutReady?.call(ready);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final layoutBuilder = LayoutBuilder(
      builder: (context, constraints) {
        final textScaler = MediaQuery.textScalerOf(context);
        final blockStyle = widget.textStyleBuilder?.call(
          _styleForBlock(_headingBlock),
        );
        final width = math
            .max(1.0, constraints.maxWidth - widget.verticalPadding.horizontal)
            .toDouble();
        final height = math
            .max(1.0, constraints.maxHeight - widget.verticalPadding.vertical)
            .toDouble();
        final layout = Object.hash(
          widget.sourceId,
          width.round(),
          height.round(),
          textScaler.hashCode,
          blockStyle?.copyWith(color: Colors.black),
          widget.verticalChapterTitleStyle?.copyWith(color: Colors.black),
          Localizations.maybeLocaleOf(context),
          Directionality.maybeOf(context),
          WidgetsBinding.instance.platformDispatcher.locale,
          Object.hashAll(
            (widget.translations ?? const <String, String>{}).entries.map(
              (entry) => Object.hash(entry.key, entry.value),
            ),
          ),
        );
        final signature = Object.hash(widget.document, layout);
        if (widget.mode == ReaderPaginationMode.horizontal &&
            (_layoutSignature != signature || _isPreparing) &&
            (!widget.previewTypography || _pages.isEmpty) &&
            _preparingSignature != signature) {
          _schedulePrepare(
            signature,
            layout: layout,
            width: width,
            height: height,
            textScaler: textScaler,
          );
        }
        if (widget.mode == ReaderPaginationMode.vertical) {
          if (_verticalLayout != null &&
              _verticalLayout != layout &&
              _verticalController.hasClients &&
              _verticalController.offset > 0) {
            _verticalRestoreScheduled = true;
          }
          _verticalLayout = layout;
          final body = _buildVertical(context);
          _reportReadiness(signature, true);
          return body;
        }

        final ready =
            _pages.isNotEmpty &&
            (!_isPreparing || widget.document.format != 'pdf-reflow') &&
            _layoutSignature == signature;
        _reportReadiness(signature, ready);
        if (_pages.isEmpty) {
          return Center(
            child: Text(_isPreparing ? '正在准备阅读页面' : '资料暂时没有可读取的内容'),
          );
        }

        final safePage = _currentPage.clamp(0, _pages.length - 1).toInt();
        final canPage =
            (!_isPreparing ||
                _refreshingContinuousDocument ||
                widget.document.format != 'pdf-reflow') &&
            !_seekOnPublish &&
            !_selectionActive &&
            widget.userNavigationEnabled;
        final curl =
            widget.paperTurn && !MediaQuery.disableAnimationsOf(context);
        return Semantics(
          container: true,
          label: _pageSemantics(_pages[safePage], safePage),
          onIncrease: canPage && safePage + 1 < _pages.length
              ? () => _goToPage(safePage + 1)
              : null,
          onDecrease: canPage && safePage > 0
              ? () => _goToPage(safePage - 1)
              : null,
          child: NotificationListener<ScrollNotification>(
            onNotification: (notification) {
              if (notification.metrics.axis == Axis.horizontal &&
                  notification is ScrollStartNotification) {
                if (notification.depth == 0 &&
                    notification.dragDetails != null) {
                  _dragStartPage =
                      (_pageController.page ?? _currentPage.toDouble()).round();
                } else if (notification.dragDetails != null) {
                  _edgeStart = null;
                }
              } else if (notification.depth == 0 &&
                  notification.metrics.axis == Axis.horizontal &&
                  notification is ScrollEndNotification) {
                _dragStartPage = null;
              }
              return false;
            },
            child: ReaderPaperTurn(
              enabled: canPage && curl,
              onTurnStart: widget.onUserNavigationStart,
              onTurnActivityChanged: _onPaperTurnActivityChanged,
              revision: (
                _pageController,
                _pages[safePage],
                safePage,
                layout,
                widget.navigationRevision,
              ),
              page: safePage,
              pageCount: _pages.length,
              paper: widget.verticalBackground,
              buildAdjacentPage: (context, index) => _buildPage(
                context,
                _pages[index],
                index,
                viewport: constraints.biggest,
                preview: false,
                interactive: false,
              ),
              onTurn: (index) {
                if (!_jumpPending &&
                    _pageController.hasClients &&
                    (index - _currentPage).abs() == 1 &&
                    index >= 0 &&
                    index < _pages.length) {
                  _pageController.jumpToPage(index);
                }
              },
              child: KeyedSubtree(
                key: ObjectKey(_pageController),
                child: PageView.builder(
                  key: const Key('book_body_document_pager'),
                  controller: _pageController,
                  // pageSnapping adds Flutter's PageScrollPhysics above the
                  // supplied physics. The reader owns the threshold below.
                  pageSnapping: false,
                  allowImplicitScrolling: canPage,
                  physics: !canPage || curl
                      ? const NeverScrollableScrollPhysics()
                      : _ReaderPageScrollPhysics(
                          dragStartPage: () => _dragStartPage,
                        ),
                  itemCount: _pages.length,
                  onPageChanged: (index) {
                    // Attaching the replacement controller reports its initial
                    // index too. Only a different index is a new reading position.
                    if (!mounted || _jumpPending || index == _currentPage) {
                      return;
                    }
                    setState(() => _currentPage = index);
                    _emitAnchor(index, userNavigation: true);
                    _emitProgress(index);
                  },
                  itemBuilder: (context, index) => _buildPage(
                    context,
                    _pages[index],
                    index,
                    viewport: constraints.biggest,
                    preview:
                        index == _currentPage &&
                        _publishedLayout != null &&
                        _publishedLayout != layout,
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
    final pager = NotificationListener<ScrollNotification>(
      onNotification: (event) {
        if (event.depth == 0) {
          if (event is ScrollStartNotification) {
            _userScrollReported = event.dragDetails != null;
            if (_userScrollReported) widget.onUserNavigationStart?.call();
            widget.onScrollActivityChanged?.call(true);
          } else if (event is ScrollUpdateNotification &&
              event.dragDetails != null &&
              !_userScrollReported) {
            _userScrollReported = true;
            widget.onUserNavigationStart?.call();
          } else if (event is ScrollEndNotification) {
            _userScrollReported = false;
            widget.onScrollActivityChanged?.call(false);
          }
        }
        return false;
      },
      child: layoutBuilder,
    );
    // Keep this Listener in the tree while editing disables edge navigation.
    // The pager owns GlobalKeys for vertical block anchors; changing its root
    // wrapper on edit/finish can force those descendants through a reparenting
    // pass while inherited widgets notify their dependents.
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (event) {
        if (widget.onNextDocument == null &&
            widget.onPreviousDocument == null) {
          _edgePointer = null;
          _edgeStart = null;
          return;
        }
        if (_edgePointer != null || _selectionActive) {
          _edgeStart = null;
          return;
        }
        final controller = widget.mode == ReaderPaginationMode.vertical
            ? _verticalController
            : _pageController;
        if (!controller.hasClients ||
            !controller.position.hasContentDimensions) {
          return;
        }
        final position = controller.position;
        _edgePointer = event.pointer;
        _edgeStart = event.position;
        _startedAtFirst = position.pixels <= position.minScrollExtent + 1;
        _startedAtLast =
            position.pixels >= position.maxScrollExtent - 1 && !_isPreparing;
      },
      onPointerCancel: (_) {
        _edgePointer = null;
        _edgeStart = null;
      },
      onPointerUp: (event) {
        if (_edgePointer != event.pointer) return;
        final start = _edgeStart;
        _edgePointer = null;
        _edgeStart = null;
        if (start == null || _selectionActive) return;
        final delta = event.position - start;
        final horizontal = widget.mode == ReaderPaginationMode.horizontal;
        final main = horizontal ? delta.dx : delta.dy;
        final cross = horizontal ? delta.dy : delta.dx;
        if (main.abs() < 42 || main.abs() <= cross.abs() * 1.4) return;
        final turn = main < 0 && _startedAtLast
            ? widget.onNextDocument
            : main > 0 && _startedAtFirst
            ? widget.onPreviousDocument
            : null;
        if (turn == null) return;
        if (!_userScrollReported) widget.onUserNavigationStart?.call();
        turn();
      },
      child: pager,
    );
  }

  void _schedulePrepare(
    Object signature, {
    required int layout,
    required double width,
    required double height,
    required TextScaler textScaler,
  }) {
    _preparingSignature = signature;
    _prepareWidth = width;
    _prepareHeight = height;
    _prepareTextScaler = textScaler;
    _prepareLayout = layout;
    _isPreparing = true;
    // Any pass that is still running belongs to an older layout or document.
    final epoch = ++_paginationEpoch;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted || _preparingSignature != signature) return;
      await _paginateWithEpoch(
        signature,
        epoch: epoch,
        layout: layout,
        width: width,
        height: height,
        textScaler: textScaler,
      );
    });
  }

  /// Re-runs the pass for the layout that is already being paginated.
  void _restartPrepare() {
    final signature = _preparingSignature;
    if (signature == null) return;
    _schedulePrepare(
      signature,
      layout: _prepareLayout,
      width: _prepareWidth,
      height: _prepareHeight,
      textScaler: _prepareTextScaler,
    );
  }

  Future<void> _paginateWithEpoch(
    Object signature, {
    required int epoch,
    required int layout,
    required double width,
    required double height,
    required TextScaler textScaler,
  }) async {
    bool isCancelled() => !mounted || epoch != _paginationEpoch;
    final gate = _PageYieldGate(
      isCancelled: isCancelled,
      wholePdf: widget.document.format == 'pdf-reflow',
    );
    final translations = Map.of(
      widget.translations ?? const <String, String>{},
    );
    final epub = widget.document.format == 'epub';
    final locale = epub ? Localizations.maybeLocaleOf(context) : null;
    final direction = epub ? Directionality.maybeOf(context) : null;
    if (!epub && _refreshingContinuousDocument && _publishedLayout == layout) {
      final publish = await _extendPdfPagination(
        widget.document.chapters.first,
        width: width,
        height: height,
        textScaler: textScaler,
        translations: translations,
        gate: gate,
      );
      if (isCancelled()) return;
      if (publish != null) {
        _applyPublish(signature, epoch, layout, publish);
        return;
      }
    }
    final file = translations.isEmpty
        ? (epub ? widget.epubLayoutCache : widget.pdfLayoutCache)
        : null;
    final font = widget.textStyleBuilder?.call(_styleForBlock(_headingBlock));
    // These are the actual effective content bounds and typography. Theme
    // colours never invalidate a geometrically identical layout.
    final key = jsonEncode([
      epub ? 2 : 3,
      width,
      height,
      font?.fontFamily,
      font?.fontSize,
      font?.height,
      widget.verticalChapterTitleStyle?.fontSize,
      for (final size in [14.0, 17.0, 24.0, 32.0]) textScaler.scale(size),
      if (epub) ...[
        locale?.toLanguageTag(),
        direction?.name,
        WidgetsBinding.instance.platformDispatcher.locale.toLanguageTag(),
      ],
    ]);
    if (file != null) {
      final restored = await _loadReaderLayout(
        file,
        key,
        widget.document,
        gate,
        epub: epub,
      );
      if (isCancelled()) return;
      if (restored != null) {
        _applyPublish(signature, epoch, layout, restored);
        return;
      }
    }
    await _paginateDocumentProgressive(
      widget.document,
      width: width,
      height: height,
      textScaler: textScaler,
      preferredChapterId: _preferredChapterId(),
      headingStyle: widget.verticalChapterTitleStyle,
      textStyleBuilder: widget.textStyleBuilder,
      translations: translations,
      gate: gate,
      onPublish: (publish) {
        _applyPublish(signature, epoch, layout, publish);
        if (publish.complete && file != null && !isCancelled()) {
          unawaited(_saveReaderLayout(file, key, publish.pages, epub: epub));
        }
      },
    );
  }

  Future<_PaginationPublish?> _extendPdfPagination(
    XiaoqiDocumentChapter chapter, {
    required double width,
    required double height,
    required TextScaler textScaler,
    required Map<String, String> translations,
    required _PageYieldGate gate,
  }) async {
    final blocks = chapter.blocks;
    final indices = {
      for (var index = 0; index < blocks.length; index++)
        blocks[index].id: index,
    };
    bool reusable(ReaderPageSlice page) =>
        page.blocks.isNotEmpty &&
        page.blocks.every((slice) {
          final index = indices[slice.block.id];
          if (index == null) return false;
          final block = blocks[index];
          return block.kind == slice.block.kind &&
              block.assetId == slice.block.assetId &&
              block.text.startsWith(slice.block.text);
        });

    // The last screen can be short while the following original page loads.
    // Keep fully laid out screens and fill that tail from its old start.
    var first = _currentPage;
    if (first >= _pages.length || !reusable(_pages[first])) return null;
    while (first > 0 && reusable(_pages[first - 1])) {
      first--;
    }
    var last = first;
    while (last < _pages.length - 1 && reusable(_pages[last])) {
      last++;
    }
    // If a formerly merged block changed at a boundary, a suffix may have
    // no stable start. In that case resolve the source anchor in a fresh pass.
    if (!reusable(_pages[last])) return null;
    final firstSlice = _pages[first].blocks.first;
    final tailSlice = _pages[last].blocks.first;
    final start = (
      block: indices[firstSlice.block.id]!,
      offset: firstSlice.startOffset,
    );
    final tail = (
      block: indices[tailSlice.block.id]!,
      offset: tailSlice.startOffset,
    );
    if (start.block > tail.block ||
        (start.block == tail.block && start.offset > tail.offset)) {
      return null;
    }

    Future<_ChapterPaginationResult?> paginate({
      ({int block, int offset})? from,
      ({int block, int offset})? until,
    }) => _paginateChapter(
      chapter,
      translations: translations,
      headingStyle: widget.verticalChapterTitleStyle,
      textStyleBuilder: widget.textStyleBuilder,
      width: width,
      height: height,
      textScaler: textScaler,
      gate: gate,
      showUntitledHeading: false,
      fitPdfFigures: true,
      from: from,
      until: until,
    );

    final prefix = start.block == 0 && start.offset == 0
        ? null
        : await paginate(until: start);
    if (gate.cancelled) return null;
    final suffix = await paginate(from: tail);
    if (suffix == null || gate.cancelled) return null;
    return _PaginationPublish(
      pages: List.unmodifiable([
        ...?prefix?.pages,
        ..._pages.getRange(first, last),
        ...suffix.pages,
      ]),
      chapterFirstPages: {chapter.id: 0},
      complete: true,
    );
  }

  /// Publishes one incremental snapshot of the pagination pass.
  ///
  /// Snapshots that still contain pages in front of the reader's position keep
  /// the current page; the snapshot that places the anchor chapter at its real
  /// index shifts the reader by that offset so the visible content does not
  /// change under a reader who already started reading.
  void _applyPublish(
    Object signature,
    int epoch,
    int layout,
    _PaginationPublish publish,
  ) {
    if (!mounted || epoch != _paginationEpoch) return;
    if (_refreshingContinuousDocument) {
      if (widget.document.format == 'pdf-reflow' && !publish.complete) return;
      if (_pageController.hasClients &&
          _pageController.position.isScrollingNotifier.value) {
        _continuousPublishDelay = Timer(const Duration(milliseconds: 50), () {
          _applyPublish(signature, epoch, layout, publish);
        });
        return;
      }
    }
    final anchorPage = _findAnchorPage(
      publish.pages,
      complete: publish.complete,
    );
    // A partial prefix can precede a restored chapter or character.
    if (!publish.complete &&
        ((anchorPage == null &&
                !_anchorIsForeign &&
                (_requestedAnchor?.blockId != null ||
                    (_seekOnPublish &&
                        !publish.chapterFirstPages.containsKey(
                          _preferredChapterId(),
                        )))) ||
            (_pages.isEmpty && widget.document.format == 'pdf-reflow'))) {
      return;
    }
    final visiblePage = _currentPage < _pages.length
        ? _pages[_currentPage]
        : null;
    final retainedPage = _seekOnPublish || visiblePage == null
        ? -1
        : publish.pages.indexOf(visiblePage);
    final shiftOffset = _shiftOffsetFor(publish);
    final int target;
    if (shiftOffset != null) {
      // The same content now lives at its final index.
      target = (shiftOffset + _currentPage)
          .clamp(0, publish.pages.length - 1)
          .toInt();
    } else {
      target = retainedPage >= 0
          ? retainedPage
          : anchorPage ?? publish.chapterFirstPages[_preferredChapterId()] ?? 0;
    }
    // A page that is still ahead of the requested anchor can move again later,
    // so the parent is only told about a page that will not be replaced.
    final reportable =
        publish.complete ||
        anchorPage != null ||
        _anchorIsForeign ||
        (_requestedAnchor?.blockId == null &&
            publish.chapterFirstPages.containsKey(_preferredChapterId()));
    final moved = shiftOffset != null || target != _currentPage;
    if (_paperTurnActive && (moved || publish.complete)) {
      // A shifted or completed snapshot can install a new page position.
      // Finish the gesture first so its new anchor wins the repositioning.
      _deferredPaperPublish = (
        signature: signature,
        epoch: epoch,
        layout: layout,
        publish: publish,
      );
      return;
    }
    _deferredPaperPublish = null;
    if (moved) {
      // Insertions before the viewport change screen indices. Start at the
      // new index before layout so no frame paints an unrelated screen.
      final previous = _pageController;
      _dragStartPage = null;
      _pageController = PageController(initialPage: target, keepPage: false);
      WidgetsBinding.instance.addPostFrameCallback((_) => previous.dispose());
    }
    setState(() {
      _pages = publish.pages;
      _chapterFirstPages = publish.chapterFirstPages;
      _provisionalChapterId = publish.provisionalChapterId;
      _layoutSignature = signature;
      _publishedLayout = layout;
      _currentPage = target;
      _isPreparing = !publish.complete;
      _refreshingContinuousDocument = false;
      if (reportable) _seekOnPublish = false;
    });
    if (moved) {
      _scheduleJump(target, report: reportable);
    } else if (publish.complete) {
      _scheduleJump(target);
    }
    if (publish.complete) {
      // The finished pass always reports its final progress, also in vertical
      // mode where there is no page controller to jump.
      _emitProgress(target);
    }
  }

  void _onPaperTurnActivityChanged(bool active) {
    _paperTurnActive = active;
    if (active || _deferredPaperPublish == null) return;
    scheduleMicrotask(() {
      final pending = _deferredPaperPublish;
      if (!mounted || _paperTurnActive || pending == null) return;
      _deferredPaperPublish = null;
      _applyPublish(
        pending.signature,
        pending.epoch,
        pending.layout,
        pending.publish,
      );
    });
  }

  /// Page offset the reader moves by when a provisionally published chapter is
  /// placed at its real index, or null when the snapshot moves no page.
  int? _shiftOffsetFor(_PaginationPublish publish) {
    final provisionalChapterId = _provisionalChapterId;
    final placedChapterFirstPage = publish.placedChapterFirstPage;
    if (provisionalChapterId == null ||
        placedChapterFirstPage == null ||
        publish.placedChapterId != provisionalChapterId) {
      return null;
    }
    return placedChapterFirstPage;
  }

  Widget _buildVertical(BuildContext context) {
    final chapterId = _requestedAnchor?.chapterId ?? widget.initialChapterId;
    final chapter = widget.document.chapters.firstWhere(
      (item) => item.id == chapterId,
      orElse: () => widget.document.chapters.first,
    );
    final blocks = chapter.blocks.isEmpty
        ? [_plainChapterBlock(chapter)]
        : chapter.blocks;
    final blockKeys = <String, GlobalKey>{
      for (var index = 0; index < blocks.length; index++)
        _verticalKey(chapter.id, blocks[index].id, index): _verticalBlockKeys
            .putIfAbsent(
              _verticalKey(chapter.id, blocks[index].id, index),
              () => GlobalKey(),
            ),
    };
    final showTitle =
        !_coverChapter(blocks) &&
        chapter.title.trim().isNotEmpty &&
        (blocks.isEmpty ||
            blocks.first.kind != 'heading' ||
            _chapterHeadingText(blocks.first.text) !=
                _chapterHeadingText(chapter.title));
    final result = ColoredBox(
      color: widget.verticalBackground,
      child: NotificationListener<ScrollNotification>(
        onNotification: (notification) {
          if (notification.depth != 0 || _adjustingVerticalPosition) {
            return false;
          }
          if (notification is ScrollUpdateNotification) {
            _verticalUserMoved = widget.userNavigationEnabled;
          } else if (notification is ScrollEndNotification) {
            final moved = _verticalUserMoved;
            _verticalUserMoved = false;
            _emitVerticalAnchor(
              chapter.id,
              blocks,
              blockKeys,
              preserveRequested: !moved,
              userNavigation: moved,
            );
          }
          return false;
        },
        child: SingleChildScrollView(
          key: const Key('book_body_document_vertical_scroll'),
          controller: _verticalController,
          physics: widget.userNavigationEnabled
              ? null
              : const NeverScrollableScrollPhysics(),
          padding: widget.verticalPadding,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (showTitle) ...[
                Text(
                  chapter.title,
                  textAlign: widget.chapterTitleAlign,
                  style:
                      widget.verticalChapterTitleStyle ??
                      const TextStyle(
                        color: Color(0xFF252525),
                        fontSize: 22,
                        height: 1.3,
                        fontWeight: FontWeight.w700,
                      ),
                ),
                const SizedBox(height: 18),
              ],
              for (var index = 0; index < blocks.length; index++)
                KeyedSubtree(
                  key:
                      blockKeys[_verticalKey(
                        chapter.id,
                        blocks[index].id,
                        index,
                      )],
                  child: widget.blockBuilder(
                    context,
                    ReaderBlockSlice(
                      chapterId: chapter.id,
                      block: blocks[index],
                      text: blocks[index].text,
                    ),
                    (active) {
                      if (!mounted || _selectionActive == active) return;
                      setState(() => _selectionActive = active);
                    },
                  ),
                ),
            ],
          ),
        ),
      ),
    );
    if (_verticalRestoreScheduled) {
      _verticalRestoreScheduled = false;
      _scheduleVerticalRestore(chapter.id, blocks, blockKeys);
      if (widget.onVisibleBlocksChanged != null) {
        final anchor = _requestedAnchor;
        final revision = widget.navigationRevision;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted &&
              widget.mode == ReaderPaginationMode.vertical &&
              _requestedAnchor == anchor &&
              widget.navigationRevision == revision) {
            _emitVerticalAnchor(
              chapter.id,
              blocks,
              blockKeys,
              preserveRequested: true,
            );
          }
        });
      }
    }
    final inkCanvas = widget.inkCanvasBuilder;
    if (inkCanvas == null) return result;
    return Stack(
      fit: StackFit.expand,
      children: [
        result,
        ValueListenableBuilder(
          valueListenable: _verticalCanvasPosition,
          builder: (context, position, _) {
            final isCurrentChapter = position?.anchor.chapterId == chapter.id;
            final anchor = isCurrentChapter
                ? position!.anchor
                : _requestedAnchor;
            final canvas = inkCanvas(
              context,
              anchor != null && anchor.chapterId == chapter.id
                  ? anchor
                  : FlowReaderAnchor(
                      sourceId: widget.sourceId,
                      chapterId: chapter.id,
                      blockId: blocks.firstOrNull?.id,
                    ),
            );
            if (!isCurrentChapter) return canvas;
            final start = position!.scrollOffset;
            return AnimatedBuilder(
              animation: _verticalController,
              child: canvas,
              builder: (context, child) => Transform.translate(
                offset: Offset(
                  0,
                  _verticalController.hasClients
                      ? start - _verticalController.offset
                      : 0,
                ),
                child: child,
              ),
            );
          },
        ),
      ],
    );
  }

  String _verticalKey(String chapterId, String blockId, int index) =>
      widget.document.format == 'pdf-reflow'
      ? '$chapterId::$blockId'
      : '$chapterId::$index::$blockId';

  void _preserveContinuousVerticalOffset() {
    final anchor = _requestedAnchor;
    final blockId = anchor?.blockId;
    if (anchor == null || blockId == null) return;
    final key = _verticalBlockKeys[_verticalKey(anchor.chapterId, blockId, 0)];
    final previous = key?.currentContext?.findRenderObject();
    if (previous is! RenderBox || !previous.hasSize) return;
    final before = previous.localToGlobal(Offset.zero).dy;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          anchor != _requestedAnchor ||
          widget.mode != ReaderPaginationMode.vertical ||
          !_verticalController.hasClients) {
        return;
      }
      final next = key?.currentContext?.findRenderObject();
      if (next is! RenderBox || !next.hasSize) return;
      final delta = next.localToGlobal(Offset.zero).dy - before;
      final position = _verticalController.position;
      _jumpVerticalTo(
        (position.pixels + delta)
            .clamp(position.minScrollExtent, position.maxScrollExtent)
            .toDouble(),
      );
    });
  }

  void _scheduleVerticalRestore(
    String chapterId,
    List<XiaoqiDocumentBlock> blocks,
    Map<String, GlobalKey> blockKeys,
  ) {
    final anchor = _requestedAnchor;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          anchor != _requestedAnchor ||
          widget.mode != ReaderPaginationMode.vertical ||
          !_verticalController.hasClients) {
        return;
      }
      if (anchor == null) return;
      final targetBlockId = anchor.blockId;
      if (targetBlockId == null) {
        _jumpVerticalTo(0);
        return;
      }
      final index = blocks.indexWhere((block) => block.id == targetBlockId);
      if (index < 0) {
        _jumpVerticalTo(0);
        return;
      }
      final target = blockKeys[_verticalKey(chapterId, targetBlockId, index)]
          ?.currentContext;
      final box = target?.findRenderObject();
      final viewport = context.findRenderObject();
      if (box is! RenderBox ||
          viewport is! RenderBox ||
          !_verticalController.hasClients) {
        return;
      }
      final offset = anchor.characterOffset;
      final render = _textRenderOf(box);
      final canResolveText =
          offset > 0 &&
          render != null &&
          render.text?.toPlainText() == blocks[index].text &&
          offset <= blocks[index].text.length;
      final targetY = canResolveText
          ? render
                .localToGlobal(
                  render
                      .getLocalRectForCaret(TextPosition(offset: offset))
                      .topLeft,
                )
                .dy
          : box.localToGlobal(Offset.zero).dy;
      final position = _verticalController.position;
      final readingLine =
          viewport.localToGlobal(Offset.zero).dy + widget.verticalPadding.top;
      _jumpVerticalTo(
        (_verticalController.offset + targetY - readingLine)
            .clamp(position.minScrollExtent, position.maxScrollExtent)
            .toDouble(),
      );
    });
  }

  void _jumpVerticalTo(double offset) {
    _adjustingVerticalPosition = true;
    try {
      _verticalController.jumpTo(offset);
    } finally {
      _adjustingVerticalPosition = false;
    }
  }

  void _emitVerticalAnchor(
    String chapterId,
    List<XiaoqiDocumentBlock> blocks,
    Map<String, GlobalKey> blockKeys, {
    bool preserveRequested = false,
    bool userNavigation = false,
  }) {
    final viewport = context.findRenderObject();
    final viewportBox = viewport is RenderBox ? viewport : null;
    final viewportTop = viewportBox?.localToGlobal(Offset.zero).dy ?? 0;
    final viewportBottom =
        viewportTop + (viewportBox?.size.height ?? double.infinity);
    final targetLine = viewportTop + widget.verticalPadding.top;
    XiaoqiDocumentBlock? closest;
    RenderBox? closestRender;
    final visible = <XiaoqiDocumentBlock>[];
    var closestDistance = double.infinity;
    for (var index = 0; index < blocks.length; index++) {
      final block = blocks[index];
      final render = blockKeys[_verticalKey(chapterId, block.id, index)]
          ?.currentContext
          ?.findRenderObject();
      if (render is! RenderBox) continue;
      final top = render.localToGlobal(Offset.zero).dy;
      final bottom = top + render.size.height;
      if (bottom < viewportTop || top > viewportBottom) continue;
      visible.add(block);
      final distance = targetLine < top
          ? top - targetLine
          : math.max(0.0, targetLine - bottom);
      if (distance < closestDistance) {
        closest = block;
        closestRender = render;
        closestDistance = distance;
      }
    }
    widget.onVisibleBlocksChanged?.call(visible);
    if (closest == null) return;
    final text = _textRenderOf(closestRender);
    var characterOffset = _requestedAnchor?.blockId == closest.id
        ? _requestedAnchor!.characterOffset
        : 0;
    if (text != null && text.text?.toPlainText() == closest.text) {
      final origin = text.localToGlobal(Offset.zero);
      characterOffset = text
          .getPositionForPoint(
            Offset(origin.dx + 1, math.max(origin.dy, targetLine)),
          )
          .offset;
    }
    final anchor =
        preserveRequested &&
            visible.any((block) => block.id == _requestedAnchor?.blockId)
        ? _requestedAnchor!
        : FlowReaderAnchor(
            sourceId: widget.sourceId,
            chapterId: chapterId,
            blockId: closest.id,
            characterOffset: characterOffset,
          );
    _requestedAnchor = anchor;
    if (_verticalController.hasClients) {
      _verticalCanvasPosition.value = (
        anchor: anchor,
        scrollOffset: _verticalController.offset,
      );
    }
    widget.onAnchorChanged?.call(anchor);
    if (userNavigation) widget.onUserAnchorChanged?.call(anchor);
    widget.onChapterChanged?.call(chapterId);
  }

  RenderEditable? _textRenderOf(RenderObject? object) {
    if (object is RenderEditable) return object;
    RenderEditable? result;
    object?.visitChildren((child) => result ??= _textRenderOf(child));
    return result;
  }

  /// Draw just the viewport from its reading anchor. The
  /// normal page index may still be measuring chapters before this one.
  Widget _buildTypographyPreview(
    ReaderPageSlice page,
    int index,
    Size viewport,
  ) {
    final anchor = _requestedAnchor;
    final anchoredSlice = anchor == null
        ? null
        : page.blocks
              .where(
                (slice) =>
                    slice.block.id == anchor.blockId &&
                    anchor.characterOffset >= slice.startOffset &&
                    anchor.characterOffset <=
                        (slice.endOffset ?? slice.startOffset),
              )
              .firstOrNull;
    final first = anchoredSlice ?? page.blocks.first;
    var firstOffset =
        anchoredSlice == null || anchor!.characterOffset == first.endOffset
        ? first.startOffset
        : anchor.characterOffset;
    final localStart = firstOffset - first.startOffset;
    if (first.tableRows == null &&
        localStart > 0 &&
        localStart < first.text.length &&
        _isLowSurrogate(first.text.codeUnitAt(localStart))) {
      // Older saved anchors could point into the middle of an emoji.
      firstOffset--;
    }
    final style = widget.textStyleBuilder?.call(
      const TextStyle(fontSize: 17, height: 1.7),
    );
    final em = MediaQuery.textScalerOf(context).scale(style?.fontSize ?? 17);
    final line = em * (style?.height ?? 1.7);
    final visibleLines = math.max<int>(
      1,
      ((viewport.height - widget.verticalPadding.vertical) / line).ceil(),
    );
    // Narrow Latin glyphs can fit several to an em. Adjacent measured pieces
    // are joined so shrinking type does not insert old page breaks in a paragraph.
    final characters =
        visibleLines *
        math.max<int>(
          1,
          ((viewport.width - widget.verticalPadding.horizontal) * 4 / em)
              .ceil(),
        );
    final fragments = _previewSlices(
      index,
      page.blocks.indexOf(first),
      firstOffset,
      characters,
      visibleLines,
    ).iterator;
    final visible = <ReaderBlockSlice>[];
    final heading =
        page.showChapterTitle && first == page.blocks.first && firstOffset == 0
        ? 1
        : 0;
    return Semantics(
      key: Key('book_body_document_page_$index'),
      label: _pageSemantics(page, index),
      child: ColoredBox(
        color: widget.verticalBackground,
        child: ListView.builder(
          primary: false,
          physics: const NeverScrollableScrollPhysics(),
          padding: widget.verticalPadding,
          itemBuilder: (context, row) {
            if (row < heading) {
              return Padding(
                padding: const EdgeInsets.only(bottom: 18),
                child: Text(
                  page.chapterTitle,
                  textAlign: widget.chapterTitleAlign,
                  style: widget.verticalChapterTitleStyle,
                ),
              );
            }
            final offset = row - heading;
            while (visible.length <= offset) {
              if (!fragments.moveNext()) return null;
              visible.add(fragments.current);
            }
            final slice = visible[offset];
            return _fitPdfFigure(
              slice,
              viewport,
              widget.blockBuilder(context, slice, (_) {}),
            );
          },
        ),
      ),
    );
  }

  /// Reuse already measured source spans, including text-only legacy chapters
  /// and row ranges of split tables. Never decode a whole table in a slider frame.
  Iterable<ReaderBlockSlice> _previewSlices(
    int pageIndex,
    int firstIndex,
    int firstOffset,
    int maxChars,
    int maxRows,
  ) sync* {
    final chapter = _pages[pageIndex].chapterId;
    Iterable<ReaderBlockSlice> following() sync* {
      for (
        var i = pageIndex;
        i < _pages.length && _pages[i].chapterId == chapter;
        i++
      ) {
        yield* _pages[i].blocks.skip(i == pageIndex ? firstIndex : 0);
      }
    }

    final pieces = following().iterator;
    var more = pieces.moveNext();
    var from = firstOffset;
    while (more) {
      final first = pieces.current;
      if (first.endOffset == null) {
        yield first;
        more = pieces.moveNext();
      } else {
        final table = first.tableRows != null;
        final rows = <List<String>>[];
        final text = StringBuffer();
        final start = from;
        var end = start;
        do {
          final part = pieces.current;
          final available = table
              ? maxRows - rows.length
              : maxChars - text.length;
          end = math.min(part.endOffset!, from + available);
          final left = from - part.startOffset;
          var right = end - part.startOffset;
          if (table) {
            for (final row in part.tableRows!.getRange(left, right)) {
              rows.add([
                for (final cell in row)
                  cell.length <= maxChars
                      ? cell
                      : cell.substring(0, _afterSurrogatePair(cell, maxChars)),
              ]);
            }
          } else {
            right = _afterSurrogatePair(part.text, right);
            end = part.startOffset + right;
            text.write(part.text.substring(left, right));
          }
          if (end < part.endOffset!) {
            from = end;
            break;
          }
          more = pieces.moveNext();
          if (more) from = pieces.current.startOffset;
        } while (more &&
            pieces.current.block.id == first.block.id &&
            pieces.current.endOffset != null &&
            from == end &&
            rows.length < maxRows &&
            text.length < maxChars);
        if (end > start) {
          yield ReaderBlockSlice(
            block: first.block,
            chapterId: chapter,
            text: table
                ? rows.map((row) => row.join(' ')).join('\n')
                : text.toString(),
            startOffset: start,
            endOffset: end,
            continuation: start > 0,
            tableRows: table ? rows : null,
          );
        }
        continue;
      }
      if (more) from = pieces.current.startOffset;
    }
  }

  Widget _buildPage(
    BuildContext context,
    ReaderPageSlice page,
    int index, {
    required Size viewport,
    required bool preview,
    bool interactive = true,
  }) {
    if (preview && page.blocks.isNotEmpty) {
      return _buildTypographyPreview(page, index, viewport);
    }
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (page.showChapterTitle) ...[
          Text(
            page.chapterTitle,
            textAlign: widget.chapterTitleAlign,
            style:
                widget.verticalChapterTitleStyle ??
                const TextStyle(
                  color: Color(0xFF252525),
                  fontSize: 22,
                  height: 1.3,
                  fontWeight: FontWeight.w700,
                ),
          ),
          const SizedBox(height: 18),
        ],
        for (final slice in page.blocks)
          _fitPdfFigure(
            slice,
            viewport,
            widget.blockBuilder(context, slice, (active) {
              if (!interactive || !mounted || _selectionActive == active) {
                return;
              }
              setState(() => _selectionActive = active);
            }),
          ),
      ],
    );

    final scroll = SingleChildScrollView(
      physics:
          (page.mayOverflow || widget.document.format == 'pi-document') &&
              widget.userNavigationEnabled
          ? const ClampingScrollPhysics()
          : const NeverScrollableScrollPhysics(),
      padding: widget.verticalPadding,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          minHeight: math
              .max(0, viewport.height - widget.verticalPadding.vertical)
              .toDouble(),
        ),
        child: content,
      ),
    );
    final inkCanvas = widget.inkCanvasBuilder;
    final first = page.blocks.firstOrNull;
    return Semantics(
      key: Key('book_body_document_page_$index'),
      label: _pageSemantics(page, index),
      child: ColoredBox(
        color: widget.verticalBackground,
        child: inkCanvas == null
            ? scroll
            : Stack(
                fit: StackFit.expand,
                children: [
                  scroll,
                  inkCanvas(
                    context,
                    FlowReaderAnchor(
                      sourceId: widget.sourceId,
                      chapterId: page.chapterId,
                      blockId: first?.block.id,
                      characterOffset: first?.startOffset ?? 0,
                    ),
                  ),
                ],
              ),
      ),
    );
  }

  Widget _fitPdfFigure(ReaderBlockSlice slice, Size viewport, Widget child) {
    if (widget.document.format != 'pdf-reflow' || !_isPdfFigure(slice.block)) {
      return child;
    }
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: math.max(
          1.0,
          viewport.height - widget.verticalPadding.vertical,
        ),
      ),
      child: child,
    );
  }

  String _pageSemantics(ReaderPageSlice page, int index) =>
      '${page.chapterTitle.isEmpty ? '' : '${page.chapterTitle}，'}第 ${index + 1} 页'
      '${page.originalPageLabel == null ? '' : '，原书第 ${page.originalPageLabel} 页'}';

  void _scheduleJump(int target, {bool report = true}) {
    final revision = ++_jumpRevision;
    _jumpPending = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || revision != _jumpRevision) return;
      if (!_pageController.hasClients || _pages.isEmpty) {
        _jumpPending = false;
        return;
      }
      final safe = target.clamp(0, _pages.length - 1).toInt();
      if ((_pageController.page ?? 0).round() != safe) {
        _pageController.jumpToPage(safe);
      }
      _jumpPending = false;
      if (!report) return;
      _emitAnchor(safe, preserveRequested: true);
      _emitProgress(safe);
    });
  }

  void _goToPage(int index) {
    if (!_pageController.hasClients ||
        index < 0 ||
        index >= _pages.length ||
        index == _currentPage) {
      return;
    }
    if (MediaQuery.disableAnimationsOf(context)) {
      _pageController.jumpToPage(index);
      return;
    }
    _pageController.animateToPage(
      index,
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
    );
  }

  void _emitAnchor(
    int index, {
    bool preserveRequested = false,
    bool userNavigation = false,
  }) {
    if (index < 0 || index >= _pages.length) return;
    final page = _pages[index];
    final first = page.blocks.isEmpty ? null : page.blocks.first;
    final anchor =
        preserveRequested &&
            _findAnchorPage(_pages, complete: !_isPreparing) == index
        ? _requestedAnchor!
        : FlowReaderAnchor(
            sourceId: widget.sourceId,
            chapterId: page.chapterId,
            blockId: first?.block.id,
            characterOffset:
                widget.translations?.containsKey(first?.block.id) == true
                ? 0
                : first?.startOffset ?? 0,
          );
    _requestedAnchor = anchor;
    widget.onAnchorChanged?.call(anchor);
    if (userNavigation) widget.onUserAnchorChanged?.call(anchor);
    widget.onChapterChanged?.call(page.chapterId);
    widget.onVisibleBlocksChanged?.call(
      page.blocks.map((slice) => slice.block).toSet().toList(),
    );
  }

  void _emitProgress(int index) {
    if (index < 0 || index >= _pages.length) return;
    final page = _pages[index];
    widget.onProgressChanged?.call(
      ReaderPaginationProgress(
        currentScreenPage: index + 1,
        screenPageCount: _pages.length,
        originalPageLabel: page.originalPageLabel,
        originalPageCount: widget.document.originalPageCount,
      ),
    );
  }

  int _resolveTargetPage() =>
      _findAnchorPage(_pages, complete: !_isPreparing) ??
      _chapterFirstPages[_preferredChapterId()] ??
      0;

  /// Page that holds [_requestedAnchor], or null while that block has not been
  /// paginated yet.
  int? _findAnchorPage(List<ReaderPageSlice> pages, {required bool complete}) {
    final anchor = _requestedAnchor;
    if (anchor == null || anchor.sourceId != widget.sourceId) return null;
    // A split block uses [startOffset, endOffset). Search from the end so an
    // offset exactly at a page boundary belongs to the new continuation page,
    // not the page that just ended. Wait for the continuation when the index
    // is partial, and accept real EOF on the final complete snapshot.
    for (var i = pages.length - 1; i >= 0; i--) {
      final page = pages[i];
      if (page.chapterId != anchor.chapterId) continue;
      for (final slice in page.blocks) {
        final end = slice.endOffset;
        final offset = anchor.characterOffset;
        if (slice.block.id == anchor.blockId &&
            offset >= slice.startOffset &&
            (end == null
                ? offset == slice.startOffset
                : offset < end || (complete && offset == end))) {
          return i;
        }
      }
    }
    return null;
  }

  /// Chapter the reader asked for: the anchor chapter, else the initial one.
  String? _preferredChapterId() =>
      _requestedAnchor?.chapterId ?? widget.initialChapterId;

  /// True when [_requestedAnchor] can never be matched in this document, so the
  /// chapter fallback is already the final answer.
  bool get _anchorIsForeign {
    final anchor = _requestedAnchor;
    return anchor == null || anchor.sourceId != widget.sourceId;
  }
}

/// Snaps a reflowable page using the same distance/velocity rule as the PDF
/// reader instead of Flutter's default half-page threshold.
class _ReaderPageScrollPhysics extends ScrollPhysics {
  const _ReaderPageScrollPhysics({required this.dragStartPage, super.parent});

  final int? Function() dragStartPage;

  static const _minDistance = 48.0;
  static const _distanceFraction = .16;
  static const _minVelocity = 650.0;

  @override
  _ReaderPageScrollPhysics applyTo(ScrollPhysics? ancestor) =>
      _ReaderPageScrollPhysics(
        dragStartPage: dragStartPage,
        parent: buildParent(ancestor),
      );

  @override
  Simulation? createBallisticSimulation(
    ScrollMetrics position,
    double velocity,
  ) {
    // Flutter also asks for a simulation when new extents attach or resize.
    // At rest, snap to the actual viewport, never an earlier gesture's page.
    final gestureStart = dragStartPage();
    if (gestureStart == null) {
      return PageScrollPhysics(
        parent: parent,
      ).createBallisticSimulation(position, velocity);
    }
    if ((velocity <= 0.0 && position.pixels <= position.minScrollExtent) ||
        (velocity >= 0.0 && position.pixels >= position.maxScrollExtent)) {
      return super.createBallisticSimulation(position, velocity);
    }
    final viewport = position.viewportDimension;
    if (viewport <= 0) {
      return super.createBallisticSimulation(position, velocity);
    }

    final maxPage =
        ((position.maxScrollExtent - position.minScrollExtent) / viewport)
            .round();
    final startPage = gestureStart.clamp(0, maxPage).toInt();
    final startPixels = position.minScrollExtent + startPage * viewport;
    final delta = position.pixels - startPixels;
    final distanceThreshold = math.max(
      _minDistance,
      viewport * _distanceFraction,
    );
    final shouldAdvance =
        delta.abs() >= distanceThreshold || velocity.abs() >= _minVelocity;

    var targetPage = startPage;
    if (shouldAdvance) {
      final direction = velocity.abs() >= _minVelocity
          ? velocity.sign
          : delta.sign;
      if (direction != 0) targetPage += direction.toInt();
    }
    targetPage = targetPage.clamp(0, maxPage).toInt();
    final targetPixels = position.minScrollExtent + targetPage * viewport;
    final tolerance = toleranceFor(position);
    if ((targetPixels - position.pixels).abs() <= tolerance.distance) {
      return null;
    }
    return ScrollSpringSimulation(
      spring,
      position.pixels,
      targetPixels,
      velocity,
      tolerance: tolerance,
    );
  }
}

/// Pages that may accumulate before another incremental snapshot is published.
///
/// The first snapshot of a pass is always published once a single page exists,
/// so the reader paints the anchor chapter instead of a loading placeholder.
const int _pagesPerPublish = 8;

/// Hands the event loop a chance to run input and frames between slices of
/// pagination work.
///
/// [tick] counts text measurements and only creates a zero-duration timer once
/// a small budget is spent: a small document therefore still paginates in one
/// go without extra scheduling, while a huge chapter can no longer hold the
/// platform thread for seconds. Awaiting that timer returns control to the
/// event loop; it is a scheduler hand-off, not a delay.
class _PageYieldGate {
  _PageYieldGate({required this.isCancelled, required bool wholePdf})
    : _slice = wholePdf ? (Stopwatch()..start()) : null;

  // PDF readiness requires a complete layout. Budget actual UI isolate time
  // instead of queuing thousands of timers for short, cheap measurements.
  final Stopwatch? _slice;

  /// Whether the pass that owns this gate has been superseded or disposed.
  final bool Function() isCancelled;

  /// Text measurements allowed between two event loop turns.
  static const int _unitsPerYield = 4;

  /// Block iterations allowed between two event loop turns without measuring.
  static const int _blocksPerYield = 128;

  int _units = 0;
  int _blocks = 0;

  bool get cancelled => isCancelled();

  Future<void> tick() async {
    final slice = _slice;
    if (slice != null) {
      if (slice.elapsedMicroseconds < 3000) return;
    } else if (++_units < _unitsPerYield) {
      return;
    }
    _units = 0;
    await Future<void>.delayed(Duration.zero);
    slice?.reset();
  }

  /// Safety valve for blocks that measure no text (page breaks, dividers, empty
  /// paragraphs) so a chapter made of them cannot hold the thread either.
  Future<void> tickBlock() async {
    if (++_blocks < _blocksPerYield) return;
    _blocks = 0;
    await Future<void>.delayed(Duration.zero);
  }
}

/// Reports a chapter's finished pages while the chapter is still being
/// paginated. [chapterPages] is the live chapter list, so a listener has to copy
/// what it keeps.
typedef _ChapterPageListener =
    void Function(List<ReaderPageSlice> chapterPages, int chapterPageCount);

/// One incremental pagination snapshot.
///
/// The final snapshot of a pass always holds exactly the pages a plain
/// sequential pass would have produced; earlier snapshots only exist so the
/// reader can paint pages while the rest of the document is still measured.
class _PaginationPublish {
  const _PaginationPublish({
    required this.pages,
    required this.chapterFirstPages,
    required this.complete,
    this.provisionalChapterId,
    this.placedChapterId,
    this.placedChapterFirstPage,
  });

  final List<ReaderPageSlice> pages;
  final Map<String, int> chapterFirstPages;
  final bool complete;

  /// Set when [pages] hold only this chapter, starting at page 0, because the
  /// chapters in front of it have not been paginated yet.
  final String? provisionalChapterId;

  /// Set on the snapshot that first places a provisional chapter at its real
  /// position in the document.
  final String? placedChapterId;
  final int? placedChapterFirstPage;
}

class _ChapterPaginationResult {
  const _ChapterPaginationResult(this.pages, this.trailingOriginalPageLabel);

  final List<ReaderPageSlice> pages;
  final String? trailingOriginalPageLabel;
}

/// Paginates [document] chapter by chapter, publishing snapshots as they are
/// ready.
///
/// The chapter that holds the reader's position is paginated first so its first
/// page can be shown without waiting for the whole document. Until the chapters
/// in front of it are paginated it is published on its own
/// ([_PaginationPublish.provisionalChapterId]); it then moves to its real index
/// without being measured a second time, so page breaks, page count and page
/// order stay identical to a sequential pass.
Future<void> _paginateDocumentProgressive(
  XiaoqiDocument document, {
  required double width,
  required double height,
  required TextScaler textScaler,
  required String? preferredChapterId,
  required TextStyle? headingStyle,
  required TextStyle Function(TextStyle)? textStyleBuilder,
  required Map<String, String> translations,
  required _PageYieldGate gate,
  required void Function(_PaginationPublish publish) onPublish,
}) async {
  final chapters = document.chapters;
  final fitPdfFigures = document.format == 'pdf-reflow';
  final pages = <ReaderPageSlice>[];
  final chapterFirstPages = <String, int>{};
  String? pendingOriginalPageLabel;

  // Page count of the last published snapshot, -1 before the first one.
  var publishedPageCount = -1;

  final preferredIndex = preferredChapterId == null
      ? -1
      : chapters.indexWhere((chapter) => chapter.id == preferredChapterId);
  // Whether the published pages start at the document's first chapter. The
  // chapters in front of the reader's chapter are paginated without publishing
  // because their page indexes are not final yet.
  var prefixPlaced = preferredIndex <= 0;

  // The reader's chapter is measured before the chapters in front of it.
  _ChapterPaginationResult? head;
  if (preferredIndex > 0) {
    final headChapter = chapters[preferredIndex];
    final headResult = await _paginateChapter(
      headChapter,
      showUntitledHeading: document.format != 'pdf-reflow',
      fitPdfFigures: fitPdfFigures,
      translations: translations,
      headingStyle: headingStyle,
      textStyleBuilder: textStyleBuilder,
      width: width,
      height: height,
      textScaler: textScaler,
      gate: gate,
      onPageFlushed: (List<ReaderPageSlice> chapterPages, int count) {
        if (gate.cancelled) return;
        if (publishedPageCount >= 2 &&
            count - publishedPageCount < _pagesPerPublish) {
          return;
        }
        publishedPageCount = count;
        onPublish(
          _PaginationPublish(
            pages: List.unmodifiable(chapterPages.take(count)),
            chapterFirstPages: Map.unmodifiable(<String, int>{
              headChapter.id: 0,
            }),
            provisionalChapterId: headChapter.id,
            complete: false,
          ),
        );
      },
    );
    if (headResult == null) return;
    head = headResult;
    if (gate.cancelled) return;
    if (publishedPageCount < 0) {
      // The chapter only produced its empty fallback page.
      publishedPageCount = headResult.pages.length;
      onPublish(
        _PaginationPublish(
          pages: headResult.pages,
          chapterFirstPages: Map.unmodifiable(<String, int>{headChapter.id: 0}),
          provisionalChapterId: headChapter.id,
          complete: false,
        ),
      );
    }
  }

  for (var index = 0; index < chapters.length; index++) {
    if (gate.cancelled) return;
    final chapter = chapters[index];
    final base = pages.length;
    chapterFirstPages[chapter.id] = base;
    final placingHead = head != null && index == preferredIndex;
    // The reader's chapter is reused when it was measured with the same page
    // label state, so it is never paginated twice.
    final reuseHead = placingHead && pendingOriginalPageLabel == null;
    final _ChapterPaginationResult result;
    if (reuseHead) {
      result = head;
    } else {
      final chapterResult = await _paginateChapter(
        chapter,
        showUntitledHeading: document.format != 'pdf-reflow',
        fitPdfFigures: fitPdfFigures,
        translations: translations,
        headingStyle: headingStyle,
        textStyleBuilder: textStyleBuilder,
        width: width,
        height: height,
        textScaler: textScaler,
        gate: gate,
        initialOriginalPageLabel: pendingOriginalPageLabel,
        onPageFlushed: prefixPlaced && !fitPdfFigures
            ? (List<ReaderPageSlice> chapterPages, int count) {
                if (gate.cancelled) return;
                final total = base + count;
                if (publishedPageCount >= 2 &&
                    total - publishedPageCount < _pagesPerPublish) {
                  return;
                }
                publishedPageCount = total;
                onPublish(
                  _PaginationPublish(
                    pages: List.unmodifiable(<ReaderPageSlice>[
                      ...pages,
                      ...chapterPages.take(count),
                    ]),
                    chapterFirstPages: Map.unmodifiable(chapterFirstPages),
                    complete: false,
                  ),
                );
              }
            : null,
      );
      if (chapterResult == null || gate.cancelled) return;
      result = chapterResult;
    }
    pages.addAll(result.pages);
    pendingOriginalPageLabel = result.trailingOriginalPageLabel;
    if (placingHead) {
      // Placing the anchor chapter turns the provisional slice into a normal
      // document prefix; the widget shifts the reader onto the same content.
      prefixPlaced = true;
    }
    final needsPublish =
        placingHead ||
        publishedPageCount < 0 ||
        pages.length - publishedPageCount >= _pagesPerPublish;
    if (prefixPlaced && needsPublish && !fitPdfFigures) {
      publishedPageCount = pages.length;
      onPublish(
        _PaginationPublish(
          pages: List.unmodifiable(pages),
          chapterFirstPages: Map.unmodifiable(chapterFirstPages),
          placedChapterId: placingHead ? chapter.id : null,
          placedChapterFirstPage: placingHead ? base : null,
          complete: false,
        ),
      );
    }
    await Future<void>.delayed(Duration.zero);
  }

  if (pages.isEmpty) {
    final fallback = XiaoqiDocumentChapter(
      id: 'document:empty',
      title: document.title.isEmpty ? '全文' : document.title,
      href: '',
      html: '',
      plainText: '暂无识别内容',
      order: 0,
    );
    final fallbackResult = await _paginateChapter(
      fallback,
      translations: translations,
      headingStyle: headingStyle,
      textStyleBuilder: textStyleBuilder,
      width: width,
      height: height,
      textScaler: textScaler,
      gate: gate,
      initialOriginalPageLabel: pendingOriginalPageLabel,
    );
    if (fallbackResult == null) return;
    pages.addAll(fallbackResult.pages);
  }
  if (gate.cancelled) return;
  onPublish(
    _PaginationPublish(
      pages: List.unmodifiable(pages),
      chapterFirstPages: Map.unmodifiable(chapterFirstPages),
      complete: true,
    ),
  );
}

/// Paginates one chapter, yielding between measurements.
///
/// Returns null once the pass that owns [gate] was superseded, so an obsolete
/// pass stops measuring instead of competing with its replacement.
Future<_ChapterPaginationResult?> _paginateChapter(
  XiaoqiDocumentChapter chapter, {
  required Map<String, String> translations,
  required TextStyle? headingStyle,
  required TextStyle Function(TextStyle)? textStyleBuilder,
  required double width,
  required double height,
  required TextScaler textScaler,
  required _PageYieldGate gate,
  bool showUntitledHeading = true,
  bool fitPdfFigures = false,
  String? initialOriginalPageLabel,
  _ChapterPageListener? onPageFlushed,
  ({int block, int offset})? from,
  ({int block, int offset})? until,
}) async {
  final blocks = chapter.blocks.isEmpty
      ? [_plainChapterBlock(chapter)]
      : chapter.blocks;
  final showTitle =
      !_coverChapter(blocks) &&
      (showUntitledHeading || chapter.title.trim().isNotEmpty) &&
      (blocks.isEmpty ||
          blocks.first.kind != 'heading' ||
          _chapterHeadingText(blocks.first.text) !=
              _chapterHeadingText(chapter.title));
  final pages = <ReaderPageSlice>[];
  var current = <ReaderBlockSlice>[];
  var used = showTitle
      ? _measureText(
              chapter.title,
              _headingBlock,
              width,
              textScaler,
              style: headingStyle,
            ) +
            24
      : 0;
  var mayOverflow = false;
  var firstPage = true;
  var currentOriginalPageLabel = initialOriginalPageLabel;

  void flush() {
    if (current.isEmpty) return;
    pages.add(
      ReaderPageSlice(
        chapterId: chapter.id,
        chapterTitle: chapter.title.isEmpty && showUntitledHeading
            ? '全文'
            : chapter.title,
        blocks: List.unmodifiable(current),
        showChapterTitle: firstPage && showTitle,
        mayOverflow: mayOverflow,
        originalPageLabel: currentOriginalPageLabel,
      ),
    );
    current = <ReaderBlockSlice>[];
    used = 0;
    mayOverflow = false;
    firstPage = false;
    onPageFlushed?.call(pages, pages.length);
  }

  void put(ReaderBlockSlice slice, double blockHeight) {
    if (current.isNotEmpty && used + blockHeight > height) flush();
    if (used + blockHeight > height) mayOverflow = true;
    current.add(slice);
    used += blockHeight;
  }

  for (var index = from?.block ?? 0; index < blocks.length; index++) {
    if (until != null &&
        (index > until.block || (index == until.block && until.offset == 0))) {
      break;
    }
    final block = blocks[index];
    // Blocks without text (page breaks, dividers, images, empty paragraphs)
    // never measure anything, so they need their own cheap way to yield.
    await gate.tickBlock();
    if (gate.cancelled) return null;
    final text = translations[block.id] ?? block.text;
    if (block.kind == 'page_break') {
      flush();
      currentOriginalPageLabel = block.originalPageLabel;
      continue;
    }
    final tableRows = block.kind == 'table' ? _decodeTableRows(block) : null;
    if (tableRows != null && tableRows.isNotEmpty) {
      final columns = tableRows.fold<int>(1, (n, r) => math.max(n, r.length));
      final cellWidth = math.max(96.0, width / columns) - 20;
      const baseStyle = TextStyle(fontSize: 15, height: 1.45);
      final style = textStyleBuilder?.call(baseStyle) ?? baseStyle;
      final headerRows =
          int.tryParse(block.attributes['headerRows'] ?? '') ?? 0;
      final rowHeights = <double>[];
      for (final (index, row) in tableRows.indexed) {
        final measured = index < headerRows
            ? style.copyWith(fontWeight: FontWeight.w700)
            : style;
        double rowHeight = 0;
        for (final cell in row) {
          await gate.tick();
          if (gate.cancelled) return null;
          rowHeight = math.max(
            rowHeight,
            _measureText(cell, block, cellWidth, textScaler, style: measured) +
                20,
          );
        }
        rowHeights.add(rowHeight);
      }
      var rowStart = 0;
      while (rowStart < tableRows.length) {
        if (current.isNotEmpty && used + rowHeights[rowStart] + 14 > height) {
          flush();
        }
        var rowEnd = rowStart + 1;
        var tableHeight = rowHeights[rowStart] + 14;
        while (rowEnd < tableRows.length &&
            used + tableHeight + rowHeights[rowEnd] <= height) {
          tableHeight += rowHeights[rowEnd++];
        }
        put(
          ReaderBlockSlice(
            chapterId: chapter.id,
            block: block,
            text: text,
            startOffset: rowStart,
            endOffset: rowEnd,
            tableRows: tableRows.sublist(rowStart, rowEnd),
            continuation: rowStart > 0,
          ),
          tableHeight,
        );
        rowStart = rowEnd;
      }
      continue;
    }

    if (block.kind == 'reader-action') {
      put(
        ReaderBlockSlice(chapterId: chapter.id, block: block, text: text),
        60,
      );
      continue;
    }
    if (block.kind == 'image') {
      final ratio = double.tryParse(block.attributes['aspectRatio'] ?? '');
      final minimumWidth = double.tryParse(
        block.attributes['minimumReadableWidth'] ?? '',
      );
      final imageWidth = minimumWidth != null && minimumWidth.isFinite
          ? math.max(width, minimumWidth)
          : width;
      final imageHeight = ratio != null && ratio.isFinite && ratio > 0
          ? imageWidth / ratio + 12
          : 430.0;
      put(
        ReaderBlockSlice(chapterId: chapter.id, block: block, text: text),
        fitPdfFigures && _isPdfFigure(block)
            ? math.min(imageHeight, height)
            : imageHeight,
      );
      continue;
    }
    if (block.kind == 'divider') {
      put(
        ReaderBlockSlice(chapterId: chapter.id, block: block, text: text),
        18,
      );
      continue;
    }
    if (text.trim().isEmpty) continue;

    final blockStyle = textStyleBuilder?.call(_styleForBlock(block));
    final boldRanges = text == block.text
        ? block.boldRanges
        : const <DocumentBoldRange>[];
    var start = index == from?.block ? from!.offset : 0;
    final textEnd = index == until?.block
        ? math.min(until!.offset, text.length)
        : text.length;
    while (start < textEnd) {
      if (gate.cancelled) return null;
      final continuation = start > 0;
      final overhead = _blockOverhead(block, continuation);
      final available = math.max(1.0, height - used - overhead).toDouble();
      final prefix = documentListPrefix(block, continuation);
      final prefixWidth = prefix.isEmpty
          ? 0.0
          : TextPainter.computeWidth(
              text: TextSpan(
                text: prefix,
                style: blockStyle ?? _styleForBlock(block),
              ),
              textDirection: TextDirection.ltr,
              textScaler: textScaler,
            );
      final textWidth = math.max(1.0, width - prefixWidth);
      var fit = await _fitTextPrefix(
        text.substring(start, textEnd),
        block,
        textWidth,
        available,
        textScaler,
        gate: gate,
        style: blockStyle,
        boldRanges: boldRanges,
        textOffset: start,
      );
      if (gate.cancelled) return null;
      if (fit.count <= 0) {
        if (current.isNotEmpty) {
          flush();
          continue;
        }
        fit = await _fitTextPrefix(
          text.substring(start, textEnd),
          block,
          textWidth,
          math.max(1.0, height - overhead).toDouble(),
          textScaler,
          gate: gate,
          style: blockStyle,
          boldRanges: boldRanges,
          textOffset: start,
        );
        if (gate.cancelled) return null;
        mayOverflow = true;
      }
      final count = fit.count > 0
          ? fit.count
          : _afterSurrogatePair(text, start + 1) - start;
      final end = math.min(textEnd, start + count).toInt();
      final part = text.substring(start, end);
      final blockHeight =
          (fit.height ??
              _measureText(
                part,
                block,
                textWidth,
                textScaler,
                style: blockStyle,
                boldRanges: boldRanges,
                textOffset: start,
              )) +
          overhead;
      put(
        ReaderBlockSlice(
          chapterId: chapter.id,
          block: block,
          text: part,
          startOffset: start,
          endOffset: end,
          continuation: continuation,
        ),
        blockHeight,
      );
      start = end;
    }
  }
  flush();
  if (pages.isEmpty && from == null && until == null) {
    pages.add(
      ReaderPageSlice(
        chapterId: chapter.id,
        chapterTitle: chapter.title.isEmpty && showUntitledHeading
            ? '全文'
            : chapter.title,
        blocks: const [],
        showChapterTitle: showTitle,
        originalPageLabel: currentOriginalPageLabel,
      ),
    );
  }
  return _ChapterPaginationResult(
    List.unmodifiable(pages),
    currentOriginalPageLabel,
  );
}

List<List<String>>? _decodeTableRows(XiaoqiDocumentBlock block) {
  final raw = block.attributes['rows'];
  if (raw == null) return null;
  try {
    final decoded = jsonDecode(raw);
    if (decoded is! List) return null;
    final rows = decoded
        .whereType<List>()
        .map(
          (row) => row.map((cell) => cell.toString()).toList(growable: false),
        )
        .where((row) => row.isNotEmpty)
        .toList(growable: false);
    return rows.isEmpty ? null : rows;
  } catch (_) {
    return null;
  }
}

final _headingBlock = XiaoqiDocumentBlock(
  id: 'reader:heading',
  kind: 'heading',
  text: '',
);

TextStyle _styleForBlock(XiaoqiDocumentBlock block) {
  switch (block.kind) {
    case 'heading':
      return TextStyle(
        color: const Color(0xFF252525),
        fontSize: documentHeadingFontSize(block),
        height: 1.35,
        fontWeight: FontWeight.w700,
      );
    case 'list_item':
      return const TextStyle(
        color: Color(0xFF343434),
        fontSize: 17,
        height: 1.6,
      );
    case 'caption':
      return const TextStyle(
        color: Color(0xFF636363),
        fontSize: 14,
        height: 1.45,
      );
    case 'quote':
      return const TextStyle(
        color: Color(0xFF343434),
        fontSize: 16,
        height: 1.6,
      );
    case 'code':
      return const TextStyle(
        color: Color(0xFF252525),
        fontFamily: 'monospace',
        fontSize: 14,
        height: 1.5,
      );
    default:
      return const TextStyle(
        color: Color(0xFF343434),
        fontSize: 17,
        height: 1.7,
      );
  }
}

double _measureText(
  String text,
  XiaoqiDocumentBlock block,
  double width,
  TextScaler scaler, {
  TextStyle? style,
  List<DocumentBoldRange> boldRanges = const [],
  int textOffset = 0,
}) {
  final painter = TextPainter(
    text: documentTextSpan(
      text,
      style ?? _styleForBlock(block),
      boldRanges,
      textOffset,
    ),
    textDirection: TextDirection.ltr,
    textScaler: scaler,
  );
  try {
    painter.layout(maxWidth: width);
    return painter.height;
  } finally {
    painter.dispose();
  }
}

double _blockOverhead(XiaoqiDocumentBlock block, bool continuation) {
  switch (block.kind) {
    case 'heading':
      return continuation ? 6 : 20;
    case 'list_item':
      return 8;
    case 'quote':
      return 32;
    case 'code':
      return 40;
    default:
      return 12;
  }
}

Future<({int count, double? height})> _fitTextPrefix(
  String text,
  XiaoqiDocumentBlock block,
  double width,
  double maxHeight,
  TextScaler scaler, {
  required _PageYieldGate gate,
  required TextStyle? style,
  required List<DocumentBoldRange> boldRanges,
  required int textOffset,
}) async {
  const none = (count: 0, height: null);
  if (text.isEmpty) return none;
  double measure(String part) => _measureText(
    part,
    block,
    width,
    scaler,
    style: style,
    boldRanges: boldRanges,
    textOffset: textOffset,
  );
  await gate.tick();
  if (gate.cancelled) return none;
  final full = measure(text);
  if (full <= maxHeight) return (count: text.length, height: full);
  var low = 1;
  var high = text.length;
  var best = 0;
  double? bestHeight;
  while (low <= high) {
    await gate.tick();
    if (gate.cancelled) return none;
    final middle = (low + high) ~/ 2;
    final end = _afterSurrogatePair(text, middle);
    final measured = end == text.length
        ? full
        : measure(text.substring(0, end));
    if (measured <= maxHeight) {
      best = end;
      bestHeight = measured;
      low = end + 1;
    } else {
      high = middle - 1;
    }
  }
  if (best <= 0) return none;
  if (block.kind == 'code') {
    final lineBreak = text.substring(0, best).lastIndexOf('\n');
    if (lineBreak > 0) {
      return (
        count: lineBreak + 1,
        height: lineBreak + 1 == best ? bestHeight : null,
      );
    }
  }
  final whitespace = text.substring(0, best).lastIndexOf(RegExp(r'\s'));
  if (whitespace > best * .65 && whitespace + 1 < best) {
    return (count: whitespace + 1, height: null);
  }
  return (count: best, height: bestHeight);
}

bool _isLowSurrogate(int codeUnit) => codeUnit >= 0xDC00 && codeUnit <= 0xDFFF;

int _afterSurrogatePair(String text, int offset) =>
    offset > 0 &&
        offset < text.length &&
        _isLowSurrogate(text.codeUnitAt(offset))
    ? offset + 1
    : offset;
