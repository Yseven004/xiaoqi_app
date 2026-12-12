part of 'companion_pdf_reflow.dart';

/// The reader retains text and source regions. Figure pixels stay in the
/// per-source disk cache and are decoded only for visible Flutter images.
class PreparedCompanionPdf {
  PreparedCompanionPdf(this.pages, this.document, this.layoutCache);
  final File layoutCache;
  final Map<int, CompanionReflowPage> pages;
  final XiaoqiDocument document;
}

Future<PreparedCompanionPdf> _assembleBook(
  Map<int, CompanionReflowPage> pages,
  File cache,
) => Isolate.run(() => _preparedBook(pages, cache));

PreparedCompanionPdf _preparedBook(
  Map<int, CompanionReflowPage> pages,
  File cache,
) => PreparedCompanionPdf(
  pages,
  CompanionReflowPage.readingWindow(pages.values, pages.length),
  cache,
);

Future<bool> _hasCompleteManifest(File marker, int pages) async {
  try {
    final data = jsonDecode(await marker.readAsString());
    return data is Map && data['pages'] == pages;
  } on Exception {
    return false;
  }
}

final _preparingBooks = <String, Future<PreparedCompanionPdf>>{};
// Keep the last ebook that was opened. Its figure pixels remain on disk.
({String key, PreparedCompanionPdf book})? _recentlyOpenedEbook;
// A book the user has opened can interrupt a long background import at a
// page boundary. Close the old PDF first, then resume from its page cache.
final _extractions =
    <
      String,
      ({
        CompanionPdfReflow reflow,
        bool tryRestore,
        Completer<PreparedCompanionPdf> result,
      })
    >{};
String? _foregroundBook;

String get _nextBook => _extractions.containsKey(_foregroundBook)
    ? _foregroundBook!
    : _extractions.keys.first;

Future<void> _drainExtractions() async {
  while (_extractions.isNotEmpty) {
    final key = _nextBook;
    final request = _extractions[key]!;
    try {
      final book = await _extractBook(
        request.reflow,
        tryRestoreCompleteCache: request.tryRestore,
      );
      if (book == null) continue;
      _extractions.remove(key);
      request.result.complete(book);
    } catch (error, stack) {
      _extractions.remove(key);
      request.result.completeError(error, stack);
    }
  }
}

const _pdfMetadataSlice = Duration(milliseconds: 50);
final _preparationClock = Stopwatch()..start();
int _preparationResumeAt = 0;

void _deferPdfPreparation() {
  _preparationResumeAt =
      _preparationClock.elapsedMicroseconds +
      const Duration(milliseconds: 240).inMicroseconds;
}

Future<void> _waitForPdfReadingIdle() async {
  while (true) {
    final delay = _preparationResumeAt - _preparationClock.elapsedMicroseconds;
    if (delay <= 0) return;
    await Future<void>.delayed(Duration(microseconds: delay));
  }
}

Future<PreparedCompanionPdf?> _restorePreparedBook(
  String directory,
  int pageCount,
) => Isolate.run(() async {
  if (!await _hasCompleteManifest(
    File('$directory/complete.json'),
    pageCount,
  )) {
    return null;
  }
  try {
    final pages = <int, CompanionReflowPage>{};
    Future<CompanionReflowPage> loadPage(int number) async {
      final file = File('$directory/$number.json');
      return CompanionPdfReflow._decodePageCache(
        await file.readAsString(),
        file.path,
        number,
      );
    }

    const readBatchSize = 8;
    for (var start = 1; start <= pageCount; start += readBatchSize) {
      final batch = await Future.wait([
        for (
          var number = start;
          number < start + readBatchSize && number <= pageCount;
          number++
        )
          loadPage(number),
      ]);
      for (final page in batch) {
        if (!page.canRead) return null;
        pages[page.number] = page;
      }
    }
    return _preparedBook(pages, File('$directory/layout.json'));
  } on Object {
    // The original file can repair any missing or invalid cached page.
    return null;
  }
}, debugName: 'restore prepared PDF ebook');

Future<PreparedCompanionPdf> _prepareCompanionBook(
  CompanionPdfReflow reflow, {
  required int? loadedPageCount,
  required bool? allowsCopying,
}) {
  if (allowsCopying == false) {
    return Future.error(const FormatException('这份 PDF 限制复制内容'));
  }
  final key = reflow._cacheKey;
  final recent = _recentlyOpenedEbook;
  if (allowsCopying == true &&
      recent != null &&
      recent.key == key &&
      recent.book.pages.length == loadedPageCount) {
    return Future.value(recent.book);
  }
  if (allowsCopying == true && loadedPageCount != null) _foregroundBook = key;
  final current = _preparingBooks[key];
  if (current != null) return current;
  final result =
      _restoreOrExtractBook(
        reflow,
        allowsCopying == true ? loadedPageCount : null,
      ).whenComplete(() {
        _preparingBooks.remove(key);
        if (_foregroundBook == key) _foregroundBook = null;
      });
  _preparingBooks[key] = result;
  return result;
}

Future<PreparedCompanionPdf> _restoreOrExtractBook(
  CompanionPdfReflow reflow,
  int? loadedPageCount,
) async {
  final checkedCache = loadedPageCount != null && loadedPageCount > 0;
  if (checkedCache) {
    // The reader already opened the original and checked its copy permission.
    // A complete cache only needs disk I/O, so it can bypass native extraction.
    final directory = await reflow._directory;
    final cached = await _restorePreparedBook(directory.path, loadedPageCount);
    if (cached != null) return cached;
  }
  final result = Completer<PreparedCompanionPdf>();
  final idle = _extractions.isEmpty;
  _extractions[reflow._cacheKey] = (
    reflow: reflow,
    tryRestore: !checkedCache,
    result: result,
  );
  if (idle) unawaited(_drainExtractions());
  return result.future;
}

// Keep disk work off the UI isolate. Only text pages may be batched: large
// pictures must be written and released before starting the next page.
Future<void> _writeTextPages(
  String directory,
  List<CompanionReflowPage> pages,
) => Isolate.run(() async {
  await Future.wait(
    pages.map((page) async {
      try {
        await CompanionPdfReflow._saveCache(
          File('$directory/${page.number}.json'),
          page,
          'book-${page.number}',
        );
      } on FileSystemException {
        throw FormatException('第 ${page.number} 页无法写入，请检查可用存储空间后重试');
      }
    }),
  );
}, debugName: 'write PDF text pages');

Future<PreparedCompanionPdf?> _extractBook(
  CompanionPdfReflow reflow, {
  required bool tryRestoreCompleteCache,
}) async {
  await pdfrxFlutterInitialize();
  await _waitForPdfReadingIdle();
  final pdf = await PdfDocument.openFile(
    reflow._source.filePath,
    useProgressiveLoading: true,
  );
  try {
    if (pdf.permissions?.allowsCopying == false) {
      throw const FormatException('这份 PDF 限制复制内容');
    }
    final directory = await reflow._directory;
    final pageCount = pdf.pages.length;
    if (pageCount == 0) throw const FormatException('这份 PDF 没有可读页面');
    final pages = <int, CompanionReflowPage>{};
    final marker = File('${directory.path}/complete.json');
    if (tryRestoreCompleteCache && await marker.exists()) {
      final cached = await _restorePreparedBook(directory.path, pageCount);
      if (cached != null) return cached;
    }
    // A missing or unreadable page must invalidate the old completion flag,
    // even when re-extraction gets interrupted or fails.
    if (await marker.exists()) await marker.delete();
    await _waitForPdfReadingIdle();
    var paused = false;
    await pdf.loadPagesProgressively<void>(
      loadUnitDuration: _pdfMetadataSlice,
      onPageLoadProgress: (_, _, _) async {
        await _waitForPdfReadingIdle();
        paused = _nextBook != reflow._cacheKey;
        return !paused;
      },
    );
    if (paused || _nextBook != reflow._cacheKey) return null;
    // Keep at most two pages in flight. pdfrx serializes native rendering,
    // while the other page can be analysing pixels or replacing cache files.
    // Drain both workers on failure before releasing the PDF handle.
    final cold = await directory.list().isEmpty;
    final textPages = <CompanionReflowPage>[];
    Future<void> flush() async {
      if (textPages.isEmpty) return;
      final batch = textPages.toList();
      textPages.clear();
      await _writeTextPages(directory.path, batch);
    }

    var nextPage = 1;
    var failed = false;
    Future<void> readPage(int number) async {
      try {
        final page = await reflow._readPage(
          pdf,
          number,
          _ReflowJob(
            'book-$number',
            prefetch: false,
            queueText: textPages.add,
            cold: cold,
          ),
        );
        if (page == null || !page.canRead) {
          throw const FormatException('缺少可读内容');
        }
        pages[number] = page;
      } on FileSystemException {
        throw FormatException('第 $number 页无法写入，请检查可用存储空间后重试');
      } on FormatException catch (error) {
        throw FormatException('第 $number 页${error.message}，请重试');
      } on Exception {
        throw FormatException('第 $number 页未能完整解析，请重试');
      }
    }

    Future<void> readPages() async {
      try {
        while (!failed &&
            nextPage <= pageCount &&
            _nextBook == reflow._cacheKey) {
          await readPage(nextPage++);
          if (textPages.length >= 16) await flush();
        }
      } catch (_) {
        failed = true;
        rethrow;
      }
    }

    try {
      await Future.wait([readPages(), if (pageCount > 1) readPages()]);
    } finally {
      await flush();
    }
    if (pages.length != pageCount) return null;
    // Disk I/O may complete out of order. Document order is always physical.
    final ordered = {for (var i = 1; i <= pageCount; i++) i: pages[i]!};
    final staging = File('${marker.path}.tmp');
    await staging.writeAsString(jsonEncode({'pages': pages.length}));
    await staging.rename(marker.path);
    return await _assembleBook(ordered, File('${directory.path}/layout.json'));
  } finally {
    await pdf.dispose();
  }
}
