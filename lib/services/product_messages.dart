import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../features/app_update/android_update.dart';

class ProductMessage {
  const ProductMessage._({
    required this.id,
    required this.title,
    required this.body,
    required this.publishedAt,
    required this.isUpdate,
  });

  final String id;
  final String title;
  final String body;
  final DateTime publishedAt;
  final bool isUpdate;
}

class ProductMessages extends ChangeNotifier {
  ProductMessages({Uri? source, http.Client Function()? client})
    : _source = source ?? _configuredSource(),
      _createClient = client ?? http.Client.new;

  static final instance = ProductMessages();
  static const _maxFeedBytes = 256 * 1024;
  static const _maxMessages = 100;
  static const _maxReadReceipts = 512;
  static const _networkTimeout = Duration(seconds: 12);
  static final _idFormat = RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]{0,95}$');
  static final _dateFormat = RegExp(
    r'^(\d{4})-(\d{2})-(\d{2})T(?:[01]\d|2[0-3]):[0-5]\d:[0-5]\d'
    r'(?:\.\d{1,6})?(?:Z|[+-](?:[01]\d|2[0-3]):[0-5]\d)$',
  );

  final Uri? _source;
  final http.Client Function() _createClient;
  final _unreadCount = ValueNotifier(0);
  List<ProductMessage> _messages = const [];
  Set<String> _readIds = {};
  Future<void>? _restore;
  Future<void>? _readReceipts;
  Future<void>? _refreshing;
  String? _accountId;
  int _accountRevision = 0;
  bool _receiptsReady = false;
  bool _loading = false;
  bool _failed = false;
  bool _disposed = false;

  List<ProductMessage> get messages => _messages;
  ValueListenable<int> get unreadCount => _unreadCount;
  bool get loading => _loading;
  bool get failed => _failed;

  bool isUnread(ProductMessage message) =>
      _receiptsReady && !_readIds.contains(message.id);

  static Uri? _configuredSource() {
    const value = String.fromEnvironment('ANDROID_PRODUCT_MESSAGES_URL');
    return value.isEmpty
        ? configuredAndroidUpdateManifest?.resolve('product-messages.json')
        : Uri.tryParse(value);
  }

  static bool _isHttps(Uri source) =>
      source.isScheme('https') &&
      source.host.isNotEmpty &&
      source.userInfo.isEmpty &&
      !source.hasFragment;

  String get _cacheKey =>
      'pi.product_messages.feed.v1.${sha256.convert(utf8.encode('$_source'))}';

  String _readKey(String accountId) =>
      'pi.product_messages.read.v1.${sha256.convert(utf8.encode(accountId))}';

  Future<void> selectAccount(String? accountId) async {
    if (_accountId != accountId) {
      _accountId = accountId;
      final revision = ++_accountRevision;
      _readIds = {};
      _receiptsReady = false;
      _readReceipts = accountId == null
          ? null
          : _loadReceipts(accountId, revision);
      _publish();
    }
    final receiptRead = _readReceipts;
    if (receiptRead != null) {
      await Future.wait([_restore ??= _restoreCache(), receiptRead]);
    }
  }

  Future<void> _loadReceipts(String accountId, int revision) async {
    Iterable<String>? ids;
    try {
      final prefs = await SharedPreferences.getInstance();
      final stored = prefs.get(_readKey(accountId));
      if (stored is List) ids = stored.whereType<String>();
    } on Exception {
      // The inbox remains usable with in-memory read receipts.
    }
    if (_disposed || revision != _accountRevision) return;
    _readIds = ids?.take(_maxReadReceipts).toSet() ?? {};
    _receiptsReady = true;
    _publish();
  }

  Future<void> markRead(String id) async {
    final accountId = _accountId;
    if (accountId == null) return;
    final revision = _accountRevision;
    await _readReceipts;
    if (_disposed || revision != _accountRevision || !_readIds.add(id)) return;
    if (_readIds.length > _maxReadReceipts) _readIds.remove(_readIds.first);
    final reads = _readIds.toList(growable: false);
    _publish();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_readKey(accountId), reads);
    } on Exception {
      // Still clear this article's dot for the active session.
    }
  }

  Future<void> refresh() => _refreshing ??= Future<void>.microtask(
    _refresh,
  ).whenComplete(() => _refreshing = null);

  Future<void> _refresh() async {
    _loading = true;
    _failed = false;
    _publish();
    try {
      await (_restore ??= _restoreCache());
      final source = _source;
      if (source == null || !_isHttps(source)) {
        throw const FormatException('Invalid product message feed URL');
      }
      final client = _createClient();
      try {
        final raw = await _load(client, source).timeout(_networkTimeout);
        final messages = _parse(raw);
        if (_disposed) return;
        _messages = messages;
        await _saveCache(raw);
      } finally {
        client.close();
      }
    } on Exception {
      _failed = true;
    } finally {
      _loading = false;
      _publish();
    }
  }

  static Future<String> _load(http.Client client, Uri source) async {
    final request = http.Request('GET', source)..followRedirects = false;
    request.headers['Accept'] = 'application/json';
    final response = await client.send(request);
    if (response.statusCode != 200) {
      throw const FormatException('Product message feed unavailable');
    }
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in response.stream) {
      if (bytes.length + chunk.length > _maxFeedBytes) {
        throw const FormatException('Product message feed exceeds size limit');
      }
      bytes.add(chunk);
    }
    return utf8.decode(bytes.takeBytes());
  }

  Future<void> _restoreCache() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.get(_cacheKey);
      if (raw is! String || raw.length > _maxFeedBytes || _disposed) return;
      _messages = _parse(raw);
      _publish();
    } on Exception {
      // A corrupt local cache can be replaced by the next valid response.
    }
  }

  Future<void> _saveCache(String raw) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_cacheKey, raw);
    } on Exception {
      // Keep successfully read messages in memory if storage is unavailable.
    }
  }

  static List<ProductMessage> _parse(String raw) {
    const invalid = FormatException('Invalid product message feed');
    final json = jsonDecode(raw);
    if (json case {
      'messages': final List<Object?> items,
    } when items.length <= _maxMessages) {
      final ids = <String>{};
      final messages = <ProductMessage>[];
      for (final item in items) {
        if (item
            case {
              'id': final String id,
              'title': final String title,
              'body': final String body,
              'published_at': final String date,
            }
            when _idFormat.hasMatch(id) &&
                title.trim().isNotEmpty &&
                title.length <= 200 &&
                body.trim().isNotEmpty &&
                body.length <= 12000 &&
                ids.add(id)) {
          final publishedAt = _parseDate(date);
          if (publishedAt == null) throw invalid;
          final type = (item as Map)['type'];
          if (type != null && type != 'announcement' && type != 'update') {
            throw invalid;
          }
          messages.add(
            ProductMessage._(
              id: id,
              title: title.trim(),
              body: body.trim(),
              publishedAt: publishedAt,
              isUpdate: type == 'update',
            ),
          );
        } else {
          throw invalid;
        }
      }
      messages.sort((a, b) {
        final byDate = b.publishedAt.compareTo(a.publishedAt);
        return byDate == 0 ? a.id.compareTo(b.id) : byDate;
      });
      return List.unmodifiable(messages);
    }
    throw invalid;
  }

  static DateTime? _parseDate(String value) {
    final match = _dateFormat.firstMatch(value);
    if (match == null) return null;
    final year = int.parse(match[1]!);
    final month = int.parse(match[2]!);
    final day = int.parse(match[3]!);
    final normalized = DateTime.utc(year, month, day);
    if (normalized.month != month || normalized.day != day) return null;
    return DateTime.tryParse(value);
  }

  void _publish() {
    if (_disposed) return;
    _unreadCount.value = _messages.where(isUnread).length;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _unreadCount.dispose();
    super.dispose();
  }
}
