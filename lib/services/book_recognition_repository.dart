import 'dart:async';

import '../models/book_recognition.dart';
import '../models/captured_page.dart';

abstract interface class BookRecognitionRepository {
  Future<BookRecognitionResult> recognize({
    required String batchId,
    required List<CapturedPage> pages,
    String? recognizedText,
  });

  Future<List<BookCandidate>> search(String query);

  Future<List<BookCandidate>> lookupIsbn(String isbn);

  Future<BookRecord> saveCustom(BookRecord book);
}

enum MockBookRecognitionScenario {
  highConfidence,
  history,
  lowConfidence,
  missing,
  failure,
  timeout,
}

class MockBookRecognitionRepository implements BookRecognitionRepository {
  MockBookRecognitionRepository({
    this.scenario = MockBookRecognitionScenario.highConfidence,
    this.delay = const Duration(milliseconds: 420),
  });

  final MockBookRecognitionScenario scenario;
  final Duration delay;

  static const _candidates = <BookCandidate>[
    BookCandidate(
      book: BookRecord(
        title: '思考，快与慢',
        authors: ['丹尼尔·卡尼曼'],
        publisher: '中信出版社',
        edition: '2012年版',
        publishedDate: '2012',
        isbn13: '9787508633558',
        source: 'mock_google_books',
        sourceId: 'thinking-fast-slow-2012',
      ),
      confidence: BookMatchConfidence.high,
      matchLabel: '最可能',
      score: .93,
    ),
    BookCandidate(
      book: BookRecord(
        title: '思考，快与慢',
        authors: ['丹尼尔·卡尼曼'],
        publisher: '中信出版集团',
        edition: '2018年版',
        publishedDate: '2018',
        isbn13: '9787508694672',
        source: 'mock_google_books',
        sourceId: 'thinking-fast-slow-2018',
      ),
      confidence: BookMatchConfidence.medium,
      matchLabel: '相似版本',
      score: .72,
    ),
    BookCandidate(
      book: BookRecord(
        title: 'Thinking, Fast and Slow',
        authors: ['Daniel Kahneman'],
        publisher: 'Farrar, Straus and Giroux',
        edition: '2011 English edition',
        publishedDate: '2011',
        isbn13: '9780374275631',
        source: 'mock_open_library',
        sourceId: 'thinking-fast-slow-en',
      ),
      confidence: BookMatchConfidence.low,
      matchLabel: '英文原版',
      score: .45,
    ),
  ];

  @override
  Future<BookRecognitionResult> recognize({
    required String batchId,
    required List<CapturedPage> pages,
    String? recognizedText,
  }) async {
    if (delay > Duration.zero) await Future<void>.delayed(delay);
    switch (scenario) {
      case MockBookRecognitionScenario.failure:
        throw const BookRecognitionException('书籍资料识别失败，可稍后重试或自定义书籍');
      case MockBookRecognitionScenario.timeout:
        throw const BookRecognitionException('书籍资料识别超时，可直接继续或手动选择');
      case MockBookRecognitionScenario.missing:
        return BookRecognitionResult(
          batchId: batchId,
          candidates: const [
            BookCandidate(
              book: BookRecord(
                title: '待确认书籍',
                source: 'generated',
                sourceId: 'generated-pending',
              ),
              confidence: BookMatchConfidence.unknown,
              matchLabel: '系统生成 · 请核对',
            ),
          ],
        );
      case MockBookRecognitionScenario.lowConfidence:
        return BookRecognitionResult(
          batchId: batchId,
          candidates: [_candidates[1], _candidates[0], _candidates[2]],
        );
      case MockBookRecognitionScenario.history:
        final first = _candidates.first;
        return BookRecognitionResult(
          batchId: batchId,
          candidates: [
            BookCandidate(
              book: first.book,
              confidence: BookMatchConfidence.high,
              matchLabel: '来自历史书籍',
              score: .98,
              fromHistory: true,
            ),
            ..._candidates.skip(1),
          ],
        );
      case MockBookRecognitionScenario.highConfidence:
        return BookRecognitionResult(batchId: batchId, candidates: _candidates);
    }
  }

  @override
  Future<List<BookCandidate>> search(String query) async {
    if (delay > Duration.zero) {
      await Future<void>.delayed(
        Duration(milliseconds: delay.inMilliseconds ~/ 2),
      );
    }
    final normalized = query.trim().toLowerCase();
    if (normalized.isEmpty) return _candidates;
    return _candidates
        .where((candidate) {
          final book = candidate.book;
          return book.title.toLowerCase().contains(normalized) ||
              book.authorLabel.toLowerCase().contains(normalized) ||
              book.isbn10.contains(normalized) ||
              book.isbn13.contains(normalized);
        })
        .toList(growable: false);
  }

  @override
  Future<List<BookCandidate>> lookupIsbn(String isbn) async {
    if (delay > Duration.zero) {
      await Future<void>.delayed(
        Duration(milliseconds: delay.inMilliseconds ~/ 2),
      );
    }
    final exact = _candidates
        .where((candidate) => candidate.book.isbn13 == isbn)
        .toList(growable: false);
    if (exact.isNotEmpty) {
      return [
        for (final candidate in exact)
          BookCandidate(
            book: candidate.book,
            confidence: BookMatchConfidence.high,
            matchLabel: '书码精确匹配',
            score: 1,
          ),
      ];
    }
    return [
      BookCandidate(
        book: BookRecord(
          title: '待确认书籍',
          isbn13: isbn,
          source: 'isbn_unresolved',
          sourceId: 'isbn-$isbn',
        ),
        confidence: BookMatchConfidence.unknown,
        matchLabel: '已扫到书码 · 请补充书名',
      ),
    ];
  }

  @override
  Future<BookRecord> saveCustom(BookRecord book) async {
    if (delay > Duration.zero) {
      await Future<void>.delayed(
        Duration(milliseconds: delay.inMilliseconds ~/ 2),
      );
    }
    return book.copyWith(isCustom: true, source: 'custom');
  }
}

class BookRecognitionException implements Exception {
  const BookRecognitionException(this.message);

  final String message;

  @override
  String toString() => message;
}
