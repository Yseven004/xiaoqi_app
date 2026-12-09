import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../features/capabilities/data/capability_cloud_sync.dart';
import '../../models/book_recognition.dart';
import '../../utils/isbn.dart';

/// The ISBN lookup boundary used by the scanner. Providers never receive a
/// camera image; only a checksum-validated ISBN is allowed across it.
abstract interface class BookMetadataPlugin {
  Future<BookMetadataLookupResult> lookupByIsbn(String isbn);
}

abstract interface class BookMetadataProvider {
  Future<BookMetadataProviderResult?> lookupByIsbn(String isbn);
}

class BookMetadataProviderResult {
  const BookMetadataProviderResult({
    required this.book,
    required this.provider,
    this.diagnostics = const {},
  });

  final BookRecord book;
  final String provider;
  final Map<String, Object?> diagnostics;
}

class BookMetadataProviderException implements Exception {
  const BookMetadataProviderException(this.message, {this.statusCode});

  final String message;
  final int? statusCode;

  @override
  String toString() => message;
}

/// Adapts a structured provider to the scanner result contract. Provider
/// failures are contained so a valid barcode can continue to confirmation.
class CompositeBookMetadataPlugin implements BookMetadataPlugin {
  CompositeBookMetadataPlugin(this._provider);

  final BookMetadataProvider _provider;
  final Map<String, BookMetadataLookupResult> _successCache = {};
  final Map<String, Future<BookMetadataLookupResult>> _inFlight = {};

  @override
  Future<BookMetadataLookupResult> lookupByIsbn(String value) {
    final isbn = Isbn.normalize(value);
    if (isbn == null) {
      return Future.value(
        BookMetadataLookupResult(
          book: const BookRecord(title: '待确认书籍'),
          exactIsbnMatch: false,
          missingFields: const ['ISBN'],
          retryableError: '这串数字不是有效的图书条形码',
        ),
      );
    }
    final cached = _successCache[isbn];
    if (cached != null) return Future.value(cached);
    final existing = _inFlight[isbn];
    if (existing != null) return existing;
    final future = _lookup(isbn);
    _inFlight[isbn] = future;
    unawaited(
      future
          .then((result) {
            if (result.exactIsbnMatch) _successCache[isbn] = result;
          })
          .whenComplete(() => _inFlight.remove(isbn)),
    );
    return future;
  }

  Future<BookMetadataLookupResult> _lookup(String isbn) async {
    final diagnostics = <String, Object?>{};
    final errors = <String>[];
    BookMetadataProviderResult? result;
    try {
      result = await _provider.lookupByIsbn(isbn);
      if (result != null) diagnostics.addAll(result.diagnostics);
    } on BookMetadataProviderException catch (error) {
      errors.add(error.message);
    } catch (_) {
      errors.add('书目搜索暂时不可用');
    }

    final book =
        result?.book ??
        BookRecord(
          title: '待确认书籍',
          isbn13: isbn,
          source: 'isbn_unresolved',
          sourceId: 'isbn-$isbn',
        );
    final exactIsbnMatch = result != null;
    if (errors.isNotEmpty) diagnostics['provider_errors'] = errors;
    return BookMetadataLookupResult(
      book: book,
      exactIsbnMatch: exactIsbnMatch,
      missingFields: _missingFields(book),
      retryableError: exactIsbnMatch || errors.isEmpty ? null : errors.first,
      diagnostics: diagnostics,
    );
  }

  List<String> _missingFields(BookRecord book) => [
    if (book.title.trim().isEmpty || book.title == '待确认书籍') '书名',
    if (book.authors.isEmpty) '作者',
    if (book.publisher.trim().isEmpty) '出版社',
    if (book.publishedDate.trim().isEmpty) '出版时间',
    if (book.coverUrl.trim().isEmpty) '封面',
  ];
}

class CloudBookMetadataProvider implements BookMetadataProvider {
  CloudBookMetadataProvider({CapabilityCloudSync? cloud})
    : _cloud = cloud ?? CapabilityCloudSync.instance;

  final CapabilityCloudSync _cloud;

  @override
  Future<BookMetadataProviderResult?> lookupByIsbn(String isbn) async {
    final canonical = Isbn.normalize(isbn);
    if (canonical == null) return null;
    final stopwatch = Stopwatch()..start();
    final uri = _cloud
        .capabilityEndpoint('book-metadata/isbn')
        .replace(queryParameters: {'isbn': canonical});
    final headers = await _cloud.authenticatedHeaders();
    final response = await http
        .get(uri, headers: headers)
        .timeout(const Duration(seconds: 24));
    if (response.statusCode != 200) {
      throw BookMetadataProviderException(
        '书目服务暂时不可用',
        statusCode: response.statusCode,
      );
    }
    final decoded = _decodeObject(response);
    final data = decoded['data'];
    if (decoded.containsKey('data') && data == null) {
      throw const BookMetadataProviderException('没有找到相关书籍');
    }
    if (data is! Map<String, dynamic>) {
      throw const BookMetadataProviderException('书目服务返回格式异常');
    }
    return _structuredBookResult(
      provider: switch (data['metadata_source']) {
        'open_library' => 'open_library',
        'internet_archive' => 'internet_archive',
        _ => 'tanshu_proxy',
      },
      isbn: canonical,
      returnedIsbn: data['isbn'],
      title: data['title'],
      authors: data['author'],
      publisher: data['publisher'],
      edition: data['edition'],
      publishedDate: data['pubdate'],
      description: data['summary'],
      coverUrl: data['img'],
      isbn10: data['isbn10'],
      tableOfContents: data['bookCatalog'],
      elapsedMs: stopwatch.elapsedMilliseconds,
    );
  }
}

List<String> _authors(Object? raw) {
  final values = raw is List
      ? raw
      : (raw?.toString() ?? '').split(RegExp(r'[,，、/]'));
  return values
      .map((item) => _compact(item, 100))
      .where((item) => item.isNotEmpty)
      .toSet()
      .toList(growable: false);
}

List<BookTocEntry> _tocEntries(Object? raw) {
  if (raw is! List) return const [];
  final entries = <BookTocEntry>[];
  for (var index = 0; index < raw.length; index++) {
    final value = raw[index];
    if (value is Map) {
      final item = BookTocEntry.fromJson(value.cast<String, dynamic>());
      if (item.title.isNotEmpty) entries.add(item);
    } else {
      final title = _compact(value, 180);
      if (title.isNotEmpty) {
        entries.add(BookTocEntry(title: title, index: index));
      }
    }
  }
  return entries;
}

String _compact(Object? value, int limit) {
  final compact =
      value?.toString().replaceAll(RegExp(r'\s+'), ' ').trim() ?? '';
  return compact.length <= limit ? compact : compact.substring(0, limit);
}

String _httpUrl(Object? value) {
  final url = value?.toString().trim() ?? '';
  return url.startsWith('https://') || url.startsWith('http://') ? url : '';
}

Map<String, dynamic> _decodeObject(http.Response response) {
  try {
    final decoded = jsonDecode(utf8.decode(response.bodyBytes));
    if (decoded is Map<String, dynamic>) return decoded;
  } catch (_) {}
  throw const BookMetadataProviderException('书目服务返回格式异常');
}

BookMetadataProviderResult? _structuredBookResult({
  required String provider,
  required String isbn,
  required Object? returnedIsbn,
  required Object? title,
  required Object? authors,
  required Object? publisher,
  required Object? edition,
  required Object? publishedDate,
  required Object? description,
  required Object? coverUrl,
  required Object? isbn10,
  required Object? tableOfContents,
  required int elapsedMs,
}) {
  if (Isbn.normalize(returnedIsbn?.toString() ?? '') != isbn) return null;
  final normalizedTitle = _compact(title, 180);
  if (normalizedTitle.isEmpty) return null;
  final normalizedAuthors = _authors(authors);
  final normalizedPublisher = _compact(publisher, 160);
  final normalizedEdition = _compact(edition, 100);
  final normalizedDate = _compact(publishedDate, 48);
  final normalizedDescription = _compact(description, 2400);
  final normalizedCover = _httpUrl(coverUrl);
  final toc = tableOfContents is List
      ? _tocEntries(tableOfContents)
      : _tocText(tableOfContents);
  final fetchedAt = DateTime.now().toIso8601String();
  final sourceId = '$provider:$isbn';
  return BookMetadataProviderResult(
    provider: provider,
    book: BookRecord(
      title: normalizedTitle,
      authors: normalizedAuthors,
      publisher: normalizedPublisher,
      edition: normalizedEdition,
      publishedDate: normalizedDate,
      description: normalizedDescription,
      tableOfContents: toc,
      metadataSources: [
        BookMetadataSource(
          provider: provider,
          sourceId: sourceId,
          fields: [
            '书名',
            if (normalizedAuthors.isNotEmpty) '作者',
            if (normalizedPublisher.isNotEmpty) '出版社',
            if (normalizedEdition.isNotEmpty) '版次',
            if (normalizedDate.isNotEmpty) '出版时间',
            if (normalizedDescription.isNotEmpty) '简介',
            if (toc.isNotEmpty) '目录',
            if (normalizedCover.isNotEmpty) '封面',
          ],
          fetchedAt: fetchedAt,
          exactIsbnMatch: true,
        ),
      ],
      metadataUpdatedAt: fetchedAt,
      isbn10: _compact(isbn10, 20),
      isbn13: isbn,
      coverUrl: normalizedCover,
      coverType: normalizedCover.isNotEmpty ? 'official' : 'auto',
      source: provider,
      sourceId: sourceId,
    ),
    diagnostics: {'provider': provider, 'lookup_ms': elapsedMs},
  );
}

List<BookTocEntry> _tocText(Object? raw) {
  if (raw is! String) return const [];
  final entries = <BookTocEntry>[];
  for (final line in raw.split(RegExp(r'\r?\n'))) {
    final title = _compact(line, 180);
    if (title.isNotEmpty) {
      entries.add(BookTocEntry(title: title, index: entries.length));
    }
  }
  return entries;
}

BookMetadataPlugin resolveBookMetadataPlugin() {
  if (const bool.fromEnvironment('USE_MOCK_BOOK_METADATA')) {
    return _MockBookMetadataPlugin();
  }
  return CompositeBookMetadataPlugin(CloudBookMetadataProvider());
}

class _MockBookMetadataPlugin implements BookMetadataPlugin {
  @override
  Future<BookMetadataLookupResult> lookupByIsbn(String isbn) async {
    final normalized = Isbn.normalize(isbn) ?? isbn;
    return BookMetadataLookupResult(
      exactIsbnMatch: true,
      book: BookRecord(
        title: '思考，快与慢',
        authors: const ['丹尼尔·卡尼曼'],
        publisher: '中信出版社',
        publishedDate: '2012',
        description: '关于直觉与理性思考的经典著作。',
        isbn13: normalized,
        source: 'mock_book_metadata',
        sourceId: 'mock-$normalized',
      ),
    );
  }
}
