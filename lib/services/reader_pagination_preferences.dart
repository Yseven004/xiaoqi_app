import 'package:shared_preferences/shared_preferences.dart';

import '../features/capabilities/data/capability_cloud_sync.dart';
import '../models/book_source.dart';
import '../models/reader_pagination.dart';
import 'database_service.dart';

/// Per-book, per-format reading preference. It is deliberately not global:
/// the same book may use different modes for its PDF and reflowable sources.
class ReaderPaginationPreferences {
  const ReaderPaginationPreferences();

  static const _prefix = 'book_reader.pagination_mode.v1';
  static const _anchorPrefix = 'book_reader.anchor.v1';
  static const _recentPrefix = 'book_reader.recent.v1';
  static const _companionEbookPrefix = 'reading-companion.pdf-ebook.v1';
  static final _anchorWrites = <String, Future<bool>>{};
  static final _recentWrites = <int, Future<void>>{};
  static int get _sessionRevision =>
      CapabilityCloudSync.instance.emailSessionRevision.value;

  Future<bool> loadCompanionEbook({
    required int bookId,
    required int sourceId,
  }) async {
    try {
      final preferences = await SharedPreferences.getInstance();
      return preferences.getBool('$_companionEbookPrefix.$bookId.$sourceId') ??
          false;
    } catch (_) {
      return false;
    }
  }

  Future<void> saveCompanionEbook({
    required int bookId,
    required int sourceId,
    required bool ebook,
  }) async {
    try {
      final preferences = await SharedPreferences.getInstance();
      await preferences.setBool(
        '$_companionEbookPrefix.$bookId.$sourceId',
        ebook,
      );
    } catch (_) {
      // View preference storage must never interrupt reading.
    }
  }

  Future<ReaderPaginationMode> load({
    required int bookId,
    required String format,
  }) async {
    try {
      final preferences = await SharedPreferences.getInstance();
      final value = preferences.getString(_key(bookId, format));
      return ReaderPaginationMode.values.firstWhere(
        (mode) => mode.name == value,
        orElse: () => ReaderPaginationMode.horizontal,
      );
    } catch (_) {
      return ReaderPaginationMode.horizontal;
    }
  }

  Future<void> save({
    required int bookId,
    required String format,
    required ReaderPaginationMode mode,
  }) async {
    try {
      final preferences = await SharedPreferences.getInstance();
      await preferences.setString(_key(bookId, format), mode.name);
    } catch (_) {
      // A storage failure must never interrupt reading or page changes.
    }
  }

  Future<ReaderAnchor?> loadAnchor({
    required int bookId,
    required int sourceId,
  }) async {
    try {
      final key = _anchorKey(bookId, sourceId);
      await _anchorWrites[key];
      final preferences = await SharedPreferences.getInstance();
      return readerAnchorFromJson(preferences.getString(key));
    } catch (_) {
      return null;
    }
  }

  Future<void> saveAnchor({
    required int bookId,
    required ReaderAnchor anchor,
    bool recordRecent = false,
  }) async {
    final sourceId = int.tryParse(anchor.sourceId) ?? 0;
    final key = _anchorKey(bookId, sourceId);
    final timestamp = DateTime.now().microsecondsSinceEpoch;
    final previous = _anchorWrites[key];
    final write = () async {
      try {
        await previous;
        final preferences = await SharedPreferences.getInstance();
        return await preferences.setString(key, readerAnchorJson(anchor));
      } catch (_) {
        // Position persistence must never interrupt reading.
        return false;
      }
    }();
    _anchorWrites[key] = write;
    final recentWrite = recordRecent
        ? _markRecent(
            bookId,
            sourceId,
            timestamp,
            _sessionRevision,
            afterAnchor: write,
          )
        : null;
    await write;
    if (identical(_anchorWrites[key], write)) _anchorWrites.remove(key);
    await recentWrite;
  }

  /// Registers a visible reading visit while retaining the precise anchor.
  Future<void> markRecent({required int bookId, required int sourceId}) =>
      _markRecent(
        bookId,
        sourceId,
        DateTime.now().microsecondsSinceEpoch,
        _sessionRevision,
      );

  Future<void> _markRecent(
    int bookId,
    int sourceId,
    int timestamp,
    int sessionRevision, {
    Future<bool>? afterAnchor,
  }) async {
    if (sourceId <= 0) return;
    final previous = _recentWrites[bookId];
    final write = () async {
      try {
        await previous;
        if (afterAnchor != null && !await afterAnchor) return;
        if (sessionRevision != _sessionRevision) return;
        final scope = await DatabaseService.currentPrivateNoteScope();
        if (scope == null) return;
        final preferences = await SharedPreferences.getInstance();
        if (sessionRevision != _sessionRevision) return;
        final key = '$_recentPrefix.$scope.$bookId';
        final latest = _parseRecent(preferences.getString(key));
        if (latest == null || latest.timestamp < timestamp) {
          await preferences.setString(key, '$sourceId:$timestamp');
        }
      } catch (_) {
        // Reading remains available if recent history cannot be saved.
      }
    }();
    _recentWrites[bookId] = write;
    await write;
    if (identical(_recentWrites[bookId], write)) _recentWrites.remove(bookId);
  }

  Future<List<({int bookId, int sourceId, int timestamp})>>
  recentBooks() async {
    final sessionRevision = _sessionRevision;
    await Future.wait([..._anchorWrites.values, ..._recentWrites.values]);
    final scope = await DatabaseService.currentPrivateNoteScope();
    if (scope == null) return const [];
    final preferences = await SharedPreferences.getInstance();
    if (sessionRevision != _sessionRevision) return const [];
    final prefix = '$_recentPrefix.$scope.';
    final recent = <({int bookId, int sourceId, int timestamp})>[];
    for (final key in preferences.getKeys()) {
      if (!key.startsWith(prefix)) continue;
      final bookId = int.tryParse(key.substring(prefix.length));
      final position = _parseRecent(preferences.getString(key));
      if (bookId == null || position == null) continue;
      recent.add((
        bookId: bookId,
        sourceId: position.sourceId,
        timestamp: position.timestamp,
      ));
    }
    recent.sort((a, b) => b.timestamp.compareTo(a.timestamp));
    return recent;
  }

  ({int sourceId, int timestamp})? _parseRecent(String? value) {
    final parts = value?.split(':');
    if (parts == null || parts.length != 2) return null;
    final sourceId = int.tryParse(parts[0]);
    final timestamp = int.tryParse(parts[1]);
    if (sourceId == null || timestamp == null) return null;
    return (sourceId: sourceId, timestamp: timestamp);
  }

  String _key(int bookId, String format) =>
      '$_prefix.$bookId.${normalizeBookSourceFormat(format)}';

  String _anchorKey(int bookId, int sourceId) =>
      '$_anchorPrefix.$bookId.$sourceId';
}
