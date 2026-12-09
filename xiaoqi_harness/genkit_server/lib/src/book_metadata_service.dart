import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'book_search_service.dart';
import 'book_search_sources.dart';

/// Looks up an ISBN through the existing catalogue gateway. The app's session
/// authorizes the request to π. Only the gateway receives its own credential.
final class BookMetadataService {
  BookMetadataService({
    String? endpoint,
    String? token,
    http.Client Function()? createClient,
    Future<BookSearchCandidate?> Function(String)? lookupCatalogue,
  }) : _endpoint = Uri.tryParse(
         (endpoint ?? Platform.environment['TANSHU_PROXY_ENDPOINT'] ?? '')
             .trim(),
       ),
       _token = (token ?? Platform.environment['TANSHU_PROXY_TOKEN'] ?? '')
           .trim(),
       _createClient = createClient ?? http.Client.new,
       _lookupCatalogue =
           lookupCatalogue ?? BookSearchSources().lookupCatalogueIsbn;

  final Uri? _endpoint;
  final String _token;
  final http.Client Function() _createClient;
  final Future<BookSearchCandidate?> Function(String) _lookupCatalogue;

  Future<Map<String, dynamic>?> lookup(String isbn) async {
    if (!_validIsbn(isbn)) throw const FormatException('请输入有效的 ISBN-13');
    try {
      return await _lookupGateway(isbn);
    } on BookMetadataUnavailable {
      // Reuse the existing exact-edition catalogue when the gateway is down.
      try {
        final book = await _lookupCatalogue(
          isbn,
        ).timeout(const Duration(seconds: 10));
        if (book == null || book.isbn != isbn) return null;
        return {
          'isbn': isbn,
          'title': book.title,
          'author': book.author,
          'publisher': book.publisher,
          'pubdate': book.publicationYear,
          'edition': book.edition,
          'metadata_source': book.sourceUri.host == 'openlibrary.org'
              ? 'open_library'
              : 'internet_archive',
        };
      } catch (_) {
        throw const BookMetadataUnavailable();
      }
    }
  }

  Future<Map<String, dynamic>?> _lookupGateway(String isbn) async {
    final endpoint = _endpoint;
    if (endpoint == null ||
        endpoint.scheme != 'https' ||
        endpoint.host.isEmpty ||
        endpoint.userInfo.isNotEmpty ||
        _token.isEmpty) {
      throw const BookMetadataUnavailable();
    }
    final client = _createClient();
    try {
      return await _lookup(
        client,
        endpoint,
        isbn,
      ).timeout(const Duration(seconds: 10));
    } catch (_) {
      // The upstream may include its request URL or credentials in errors.
      throw const BookMetadataUnavailable();
    } finally {
      client.close();
    }
  }

  Future<Map<String, dynamic>?> _lookup(
    http.Client client,
    Uri endpoint,
    String isbn,
  ) async {
    final uri = endpoint.replace(
      queryParameters: {...endpoint.queryParameters, 'isbn': isbn},
    );
    final request = http.Request('GET', uri)
      ..followRedirects = false
      ..headers['accept'] = 'application/json'
      ..headers['x-xiaoqi-proxy-token'] = _token;
    final response = await client.send(request);
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in response.stream) {
      if (bytes.length + chunk.length > 1024 * 1024) {
        throw const BookMetadataUnavailable();
      }
      bytes.add(chunk);
    }
    final result = jsonDecode(utf8.decode(bytes.takeBytes()));
    if (result is! Map<String, dynamic>) throw const BookMetadataUnavailable();
    final code = result['code']?.toString();
    if (code == '207802' &&
        const {200, 502, 555}.contains(response.statusCode)) {
      return null;
    }
    if (response.statusCode != 200 ||
        (code != null && !const {'1', '0', '200', 'success'}.contains(code))) {
      throw const BookMetadataUnavailable();
    }
    final payload = result['data'] ?? result['result'] ?? result;
    final book = payload is List
        ? payload.whereType<Map>().firstOrNull
        : payload;
    if (book is! Map) throw const BookMetadataUnavailable();
    return {
      for (final key in const [
        'isbn',
        'isbn10',
        'title',
        'author',
        'publisher',
        'edition',
        'pubdate',
        'summary',
        'img',
        'bookCatalog',
      ])
        if (book.containsKey(key)) key: book[key],
    };
  }

  static bool _validIsbn(String isbn) {
    if (!RegExp(r'^97[89][0-9]{10}$').hasMatch(isbn)) return false;
    var sum = 0;
    for (var index = 0; index < isbn.length; index++) {
      sum += (isbn.codeUnitAt(index) - 48) * (index.isEven ? 1 : 3);
    }
    return sum % 10 == 0;
  }
}

final class BookMetadataUnavailable implements Exception {
  const BookMetadataUnavailable();
}
