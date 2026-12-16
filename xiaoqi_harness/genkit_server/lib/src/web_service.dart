import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html;
import 'package:http/http.dart' as http;

import 'deepseek_web_service.dart';

/// Public, read-only web access. Provider selection is never a model decision.
class WebService {
  WebService({
    required this.tinyFishKey,
    required String deepSeekKey,
    String deepSeekBaseUrl = 'https://api.deepseek.com/v1',
    http.Client? client,
    this.checkCancelled,
    this.resolveHost = InternetAddress.lookup,
  }) : _client = client ?? http.Client(),
       _ownsClient = client == null,
       _search = DeepSeekWebSearchService(
         apiKey: deepSeekKey,
         baseUrl: deepSeekBaseUrl,
         client: client,
       ),
       _fetch = DeepSeekWebFetchService(
         apiKey: deepSeekKey,
         baseUrl: deepSeekBaseUrl,
         client: client,
       );

  final String tinyFishKey;
  final http.Client _client;
  final bool _ownsClient;
  final DeepSeekWebSearchService _search;
  final DeepSeekWebFetchService _fetch;
  final void Function()? checkCancelled;
  final Future<List<InternetAddress>> Function(String) resolveHost;

  // Carry the provider's hint through without fetching the icon or blocking
  // the answer on a second DNS lookup. The viewer validates DNS and redirects
  // again before it downloads the image.
  static String? siteIcon(String url, Map source) {
    final metadata = source['page_metadata'];
    final raw =
        source['site_icon'] ??
        source['favicon'] ??
        source['favicon_url'] ??
        (metadata is Map ? metadata['favicon'] : null);
    if (raw is! String || raw.trim().isEmpty || raw.length > 2048) return null;
    try {
      final uri = Uri.parse(url).resolve(raw.trim());
      final host = uri.host.toLowerCase();
      if (uri.scheme != 'https' ||
          uri.userInfo.isNotEmpty ||
          uri.port != 443 ||
          host.endsWith('.localhost') ||
          host.endsWith('.internal') ||
          host.endsWith('.local') ||
          (!host.contains('.') && !host.contains(':')))
        return null;
      final ip = InternetAddress.tryParse(host);
      if (ip != null && !publicAddress(ip)) return null;
      return uri.toString();
    } on FormatException {
      return null;
    }
  }

  static List<Map<String, Object?>> mergeSources(
    Iterable<Map> existing,
    Iterable<Map> incoming,
  ) {
    final merged = <String, Map<String, Object?>>{};
    for (final source in existing.followedBy(incoming)) {
      final url = source['url'];
      if (url is! String || url.isEmpty) continue;
      final previous = merged[url];
      final icon = siteIcon(url, source) ?? previous?['site_icon'];
      merged[url] = {
        ...?previous,
        for (final entry in source.entries)
          if (entry.key != 'site_icon' &&
              entry.value != null &&
              (entry.value != '' || previous?[entry.key] == null))
            entry.key as String: entry.value,
        if (icon != null) 'site_icon': icon,
      };
    }
    return merged.values.take(10).toList(growable: false);
  }

  static bool publicAddress(InternetAddress address) {
    final b = address.rawAddress;
    if (b.length == 4) {
      return !(b[0] == 0 ||
          b[0] == 10 ||
          b[0] == 127 ||
          b[0] >= 224 ||
          (b[0] == 100 && b[1] >= 64 && b[1] <= 127) ||
          (b[0] == 169 && b[1] == 254) ||
          (b[0] == 172 && b[1] >= 16 && b[1] <= 31) ||
          (b[0] == 192 && (b[1] == 168 || b[1] == 0)) ||
          (b[0] == 198 && (b[1] == 18 || b[1] == 19)));
    }
    // Only global unicast IPv6, excluding documentation and mapped addresses.
    return b.length == 16 &&
        (b[0] & 0xe0) == 0x20 &&
        !(b[0] == 0x20 && b[1] == 1 && b[2] == 0x0d && b[3] == 0xb8);
  }

  Future<Uri> validateUrl(String raw) async {
    final uri = Uri.tryParse(raw.trim());
    if (raw.length > 8192 ||
        uri == null ||
        !{'http', 'https'}.contains(uri.scheme) ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        (uri.hasPort && uri.port != 80 && uri.port != 443)) {
      throw const FormatException('请输入不含账号信息的公开 HTTP(S) 网页地址');
    }
    final host = uri.host.replaceAll('[', '').replaceAll(']', '').toLowerCase();
    if (host == 'localhost' ||
        host.endsWith('.localhost') ||
        host.endsWith('.local') ||
        host.endsWith('.internal') ||
        !host.contains('.') && !host.contains(':')) {
      throw const FormatException('不能读取本机、内网或云元数据地址');
    }
    final literal = InternetAddress.tryParse(host);
    final addresses = literal == null
        ? await resolveHost(host).timeout(const Duration(seconds: 5))
        : [literal];
    if (addresses.isEmpty || addresses.any((a) => !publicAddress(a))) {
      throw const FormatException('不能读取本机、内网或云元数据地址');
    }
    return uri;
  }

  Future<Map<String, dynamic>> _tiny(
    String operation,
    Map<String, Object?> args,
  ) async {
    checkCancelled?.call();
    if (tinyFishKey.trim().isEmpty)
      throw const WebProviderException('not_configured');
    final request = http.Request(
      operation == 'search' ? 'GET' : 'POST',
      operation == 'search'
          ? Uri.https(
              'api.search.tinyfish.ai',
              '/',
              args.map((k, v) => MapEntry(k, v.toString())),
            )
          : Uri.https('api.fetch.tinyfish.ai', '/'),
    );
    request.headers.addAll({
      'X-API-Key': tinyFishKey.trim(),
      'Content-Type': 'application/json',
    });
    request.followRedirects = false;
    if (operation != 'search') request.body = jsonEncode(args);
    return (() async {
      final response = await _client.send(request);
      checkCancelled?.call();
      if (response.statusCode < 200 || response.statusCode >= 300) {
        await response.stream.drain<void>();
        throw WebProviderException('http_${response.statusCode}');
      }
      final bytes = <int>[];
      await for (final chunk in response.stream) {
        checkCancelled?.call();
        if (bytes.length + chunk.length > 4 * 1024 * 1024) {
          throw const WebProviderException('response_too_large');
        }
        bytes.addAll(chunk);
      }
      final Object? decoded;
      try {
        decoded = jsonDecode(utf8.decode(bytes));
      } on FormatException {
        throw const WebProviderException('invalid_response');
      }
      if (decoded is! Map) throw const WebProviderException('invalid_response');
      return Map<String, dynamic>.from(decoded);
    })().timeout(Duration(seconds: operation == 'search' ? 20 : 50));
  }

  Future<Map<String, dynamic>> search(
    String query, {
    String? purpose,
    int limit = 5,
  }) async {
    query = query.trim();
    if (query.isEmpty ||
        query.runes.length > 128 ||
        limit < 1 ||
        limit > 10 ||
        (purpose?.runes.length ?? 0) > 300) {
      throw const FormatException(
        'query 需为 1–128 字符，limit 为 1–10，purpose 最多 300 字符',
      );
    }
    String? fallback;
    List<Map<String, Object?>> sources;
    try {
      final body = await _tiny('search', {
        'query': query,
        if (purpose?.trim().isNotEmpty == true) 'purpose': purpose!.trim(),
      });
      if (body['results'] is! List)
        throw const WebProviderException('invalid_response');
      sources = [];
      for (final item in (body['results'] as List).take(50).whereType<Map>()) {
        final url = item['url']?.toString() ?? '';
        try {
          await validateUrl(url);
        } on FormatException {
          continue;
        }
        sources.add({
          'title': _bounded(item['title']?.toString() ?? url, 300),
          'url': url,
          if (siteIcon(url, item) case final String icon) 'site_icon': icon,
          'summary': _bounded(
            (item['snippet'] ?? item['description'] ?? '').toString(),
            1200,
          ),
        });
        if (sources.length == limit) break;
      }
    } on Object catch (error) {
      checkCancelled?.call();
      fallback = error is WebProviderException ? error.code : 'request_failed';
      final result = await _search.search(query, count: limit);
      sources = [];
      for (final source in result.sources) {
        try {
          await validateUrl(source.url);
          final fields = source.toJson();
          final icon = siteIcon(source.url, fields);
          fields.remove('site_icon');
          if (icon != null) fields['site_icon'] = icon;
          sources.add(fields);
        } on FormatException {
          continue;
        }
      }
    }
    checkCancelled?.call();
    return {
      'status': 'ok',
      'provider': fallback == null ? 'tinyfish' : 'deepseek',
      if (fallback != null) 'fallback_reason': fallback,
      'evidence_type': 'search_snippet',
      'fetched_at': DateTime.now().toUtc().toIso8601String(),
      'sources': sources.map((s) => {...s, 'source_id': s['url']}).toList(),
    };
  }

  /// Library OPAC snippets must include the bibliographic fields that identify
  /// an edition. Query the existing structured search provider once for these.
  Future<List<Map<String, Object?>>> searchLibraryRecords(
    String title, {
    required bool Function(Uri) acceptUri,
  }) async {
    checkCancelled?.call();
    final query =
        '"${String.fromCharCodes(title.runes.take(86))}" ISBN 出版社 图书馆 不同版本 书目';
    final result = await _search.search(query, count: 8);
    final sources = await Future.wait(
      result.sources.map((source) async {
        final uri = Uri.tryParse(source.url);
        if (uri == null || !acceptUri(uri)) return null;
        checkCancelled?.call();
        try {
          await validateUrl(source.url);
          return source.toJson();
        } on FormatException {
          return null;
        } on SocketException {
          return null;
        } on TimeoutException {
          return null;
        }
      }),
    );
    checkCancelled?.call();
    return sources.nonNulls.toList();
  }

  Future<Map<String, dynamic>> fetch(String rawUrl) async {
    checkCancelled?.call();
    final url = (await validateUrl(rawUrl)).toString();
    String? fallback;
    String? icon;
    String title, content;
    try {
      final body = await _tiny('fetch', {
        'urls': [url],
        'format': 'markdown',
        'per_url_timeout_ms': 45000,
      });
      if (body['results'] is! List || (body['results'] as List).isEmpty) {
        final errors = body['errors'];
        final targetStatus =
            errors is List && errors.isNotEmpty && errors.first is Map
            ? (errors.first as Map)['status']
            : null;
        if (const {401, 403, 404, 410}.contains(targetStatus)) {
          throw const FormatException('目标网页不存在或需要访问权限，请提供公开且有效的链接');
        }
        final code = errors is List && errors.isNotEmpty && errors.first is Map
            ? (errors.first as Map)['error']?.toString()
            : 'invalid_response';
        if ({
          'login_required',
          'page_not_found',
          'invalid_url',
          'invalid_redirect_url',
        }.contains(code)) {
          throw FormatException('网页不可读取：$code；请提供公开且有效的链接');
        }
        throw WebProviderException(code ?? 'invalid_response');
      }
      final page = (body['results'] as List).first as Map;
      await validateUrl((page['url'] ?? url).toString());
      if (page['final_url'] != null)
        await validateUrl(page['final_url'].toString());
      title = page['title']?.toString() ?? '';
      content = page['text']?.toString() ?? '';
      if (content.trim().isEmpty)
        throw const WebProviderException('empty_content');
      icon = siteIcon(url, page);
    } on FormatException {
      rethrow;
    } on Object catch (error) {
      checkCancelled?.call();
      fallback = error is WebProviderException ? error.code : 'request_failed';
      final result = await _fetch.fetch(url);
      title = result.title;
      content = result.content;
    }
    checkCancelled?.call();
    final chars = content.runes.toList();
    const cap = 500000;
    return {
      'status': 'ok',
      'provider': fallback == null ? 'tinyfish' : 'deepseek',
      if (fallback != null) 'fallback_reason': fallback,
      'title': title,
      'url': url,
      'source_id': url,
      if (icon != null) 'site_icon': icon,
      'evidence_type': 'page_content',
      'fetched_at': DateTime.now().toUtc().toIso8601String(),
      'content': String.fromCharCodes(chars.take(cap)),
      'content_incomplete': chars.length > cap,
    };
  }

  /// Reads the published metadata and only indexes text appropriate to the
  /// source. A video without a public caption track remains a saved link.
  Future<Map<String, Object?>> fetchLearningLink(String rawUrl) async {
    final url = await validateUrl(rawUrl);
    var title = url.host;
    var siteName = url.host;
    var video = _isVideoUrl(url);
    var kind = 'link';
    String? content, coverUrl;
    try {
      final response = await _tiny('fetch', {
        'urls': [url.toString()],
        'format': 'html',
        'page_metadata': true,
        'per_url_timeout_ms': 12000,
      }).timeout(const Duration(seconds: 15));
      final page = await _learningPage(response, url);
      if (page != null) {
        final (metadata, finalUrl) = page;
        final markup = (metadata['text'] ?? metadata['html'] ?? '').toString();
        final document = html.parse(markup);
        final pageMetadata = metadata['page_metadata'];
        String? meta(String key) => _pageMeta(pageMetadata, document, key);

        final sourceTitle =
            meta('og:title') ??
            meta('twitter:title') ??
            _nonEmpty(metadata['title']);
        title = sourceTitle ?? title;
        siteName = meta('og:site_name') ?? finalUrl.host;
        coverUrl = await _publicCover(
          finalUrl,
          meta('og:image:secure_url') ??
              meta('og:image') ??
              meta('twitter:image'),
        );
        video =
            video ||
            _isVideoUrl(finalUrl) ||
            (meta('og:type')?.toLowerCase().startsWith('video') ?? false) ||
            meta('og:video') != null ||
            meta('og:video:url') != null ||
            document.querySelector('video track') != null ||
            (document.querySelector('video') != null &&
                document.querySelector('article') == null);
        final directCaptions = finalUrl.path.toLowerCase().endsWith('.vtt')
            ? _captionText(markup)
            : null;
        if (video || directCaptions != null) {
          content =
              directCaptions ?? await _readPublicCaptions(finalUrl, document);
          if (content != null) kind = 'captions';
        } else {
          content = _articleText(document);
          if (content != null) kind = 'article';
        }
      }
    } on FormatException {
      // A private redirect or a restricted source provides no readable text.
    } on Object {
      checkCancelled?.call();
    }
    return {
      'title': _bounded(title, 300),
      'site_name': _bounded(siteName, 120),
      if (coverUrl != null) 'cover_url': coverUrl,
      'content_kind': kind,
      if (content != null) 'content': _bounded(content, 500000),
    };
  }

  Future<(Map, Uri)?> _learningPage(
    Map<String, dynamic> result,
    Uri url,
  ) async {
    final results = result['results'];
    if (results is! List || results.isEmpty || results.first is! Map)
      return null;
    final page = results.first as Map;
    await validateUrl((page['url'] ?? url).toString());
    final finalUrl = await validateUrl(
      (page['final_url'] ?? page['url'] ?? url).toString(),
    );
    return (page, finalUrl);
  }

  static String? _nonEmpty(Object? value) {
    if (value is! String || value.trim().isEmpty) return null;
    return value.trim();
  }

  static String? _pageMeta(Object? raw, dom.Document document, String key) {
    if (raw is Map) {
      final field = _nonEmpty(raw[key]);
      if (field != null) return field;
      final prefix = key.substring(0, key.indexOf(':'));
      final category = raw[prefix];
      if (category is Map) {
        final value =
            category[key.substring(prefix.length + 1)] ?? category[key];
        final text =
            _nonEmpty(value) ??
            (value is List && value.isNotEmpty ? _nonEmpty(value.first) : null);
        if (text != null) return text;
      }
    }
    return _nonEmpty(
      document
          .querySelector('meta[property="$key"], meta[name="$key"]')
          ?.attributes['content'],
    );
  }

  Future<String?> _publicCover(Uri base, String? raw) async {
    if (raw == null) return null;
    try {
      final uri = base.resolve(raw);
      if (uri.scheme != 'https') return null;
      return (await validateUrl(uri.toString())).toString();
    } on Object {
      checkCancelled?.call();
      return null;
    }
  }

  static bool _isVideoUrl(Uri url) {
    final host = url.host.toLowerCase();
    final path = url.path.toLowerCase();
    bool site(String domain) => host == domain || host.endsWith('.$domain');
    return site('youtube.com') ||
        site('youtu.be') ||
        site('youtube-nocookie.com') ||
        site('b23.tv') ||
        site('bilibili.com') && path.startsWith('/video/') ||
        site('douyin.com') ||
        site('tiktok.com') ||
        site('vimeo.com') ||
        RegExp(r'\.(?:mp4|webm|m4v|mov|m3u8|vtt)$').hasMatch(path);
  }

  Future<String?> _readPublicCaptions(Uri base, dom.Document document) async {
    final tracks = document.querySelectorAll('video track[src]').where((track) {
      final kind = track.attributes['kind']?.toLowerCase() ?? 'subtitles';
      return kind == 'subtitles' || kind == 'captions';
    }).toList();
    final candidates = <Uri>{};
    for (final track in [
      ...tracks.where((track) => track.attributes.containsKey('default')),
      ...tracks.where((track) => !track.attributes.containsKey('default')),
    ].take(6)) {
      final src = _nonEmpty(track.attributes['src']);
      if (src == null) continue;
      try {
        candidates.add(await validateUrl(base.resolve(src).toString()));
      } on Object {
        checkCancelled?.call();
        continue;
      }
      if (candidates.length >= 3) break;
    }
    if (candidates.isEmpty) return null;
    final response = await _tiny('fetch', {
      'urls': candidates.map((uri) => uri.toString()).toList(),
      'format': 'html',
      'per_url_timeout_ms': 7000,
    }).timeout(const Duration(seconds: 9));
    final files = response['results'];
    if (files is! List) return null;
    for (final candidate in candidates) {
      final track = files
          .whereType<Map>()
          .where((file) => file['url'] == candidate.toString())
          .firstOrNull;
      if (track == null) continue;
      try {
        await validateUrl((track['final_url'] ?? candidate).toString());
      } on FormatException {
        continue;
      }
      final captions = _captionText(
        (track['text'] ?? track['html'] ?? '').toString(),
      );
      if (captions != null) return captions;
    }
    return null;
  }

  static String? _captionText(String source) {
    var text = source.trim();
    if (text.startsWith('<')) {
      final document = html.parse(text);
      text = (document.querySelector('pre')?.text ?? document.body?.text ?? '')
          .trim();
    }
    text = text.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    if (!RegExp(r'^\uFEFF?WEBVTT(?:[ \t][^\n]*)?\n').hasMatch(text))
      return null;
    final timing = RegExp(
      r'^((?:\d{2,}:)?[0-5]\d:[0-5]\d\.\d{3})[ \t]+-->[ \t]+'
      r'(?:\d{2,}:)?[0-5]\d:[0-5]\d\.\d{3}(?:[ \t]|$)',
    );
    final cues = <String>[];
    for (final block in text.split(RegExp(r'\n[ \t]*\n'))) {
      final lines = block.trim().split('\n');
      if (lines.length < 2 ||
          RegExp(
            r'^(?:WEBVTT|NOTE|STYLE|REGION)(?:[ \t]|$)',
          ).hasMatch(lines.first)) {
        continue;
      }
      final firstTiming = timing.firstMatch(lines.first);
      final line = firstTiming == null ? 1 : 0;
      final match = firstTiming ?? timing.firstMatch(lines[line]);
      if (match == null) continue;
      final cue =
          html.parseFragment(lines.skip(line + 1).join(' ')).text?.trim() ?? '';
      if (cue.isNotEmpty) cues.add('[${match[1]}] $cue');
    }
    return cues.isEmpty ? null : cues.join('\n\n');
  }

  static String? _articleText(dom.Document document) {
    for (final ignored in document.querySelectorAll(
      'script, style, nav, footer, aside, template',
    )) {
      ignored.remove();
    }
    final article =
        document.querySelector('article') ??
        document.querySelector('main') ??
        document.body;
    if (article == null) return null;

    const headings = {'h1', 'h2', 'h3', 'h4', 'h5', 'h6'};
    const blockTags = {...headings, 'p', 'li', 'pre'};
    final blocks = <String>[];
    final pending = StringBuffer();

    void finishBlock(String? tag) {
      final value = pending.toString().trim();
      pending.clear();
      if (value.isEmpty) return;
      blocks.add(
        headings.contains(tag) ? '${'#' * int.parse(tag![1])} $value' : value,
      );
    }

    void readNode(dom.Node node, String? enclosingBlock) {
      if (node is dom.Text) {
        if (enclosingBlock != null) pending.write(node.data);
        return;
      }
      final tag = node is dom.Element ? node.localName : null;
      final isBlock = blockTags.contains(tag);
      if (isBlock) finishBlock(enclosingBlock);
      for (final child in node.nodes) {
        readNode(child, isBlock ? tag : enclosingBlock);
      }
      if (isBlock) finishBlock(tag);
    }

    readNode(article, null);
    return blocks.isEmpty ? _nonEmpty(article.text) : blocks.join('\n\n');
  }

  static Map<String, dynamic> page(
    Map<String, dynamic> document, {
    int start = 0,
    int maxChars = 12000,
  }) {
    if (start < 0 || maxChars < 1 || maxChars > 20000) {
      throw const FormatException('start_char 必须非负，max_chars 为 1–20000');
    }
    final chars = document['content'].toString().runes.toList();
    final end = (start + maxChars).clamp(0, chars.length);
    final more = end < chars.length;
    return {
      ...document,
      'content': String.fromCharCodes(chars.skip(start).take(maxChars)),
      'start_char': start,
      'total_chars': chars.length,
      'truncated': more || document['content_incomplete'] == true,
      if (more) 'next_start_char': end,
    };
  }

  static String _bounded(String text, int limit) =>
      String.fromCharCodes(text.runes.take(limit));

  void close() {
    if (_ownsClient) _client.close();
    _search.close();
    _fetch.close();
  }
}

class WebProviderException implements Exception {
  const WebProviderException(this.code);
  final String code;
  @override
  String toString() => '网页服务暂不可用：$code';
}
