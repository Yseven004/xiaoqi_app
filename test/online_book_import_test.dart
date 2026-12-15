import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show ValueNotifier;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:pdf/pdf.dart' as pdf;
import 'package:pdfrx/pdfrx.dart' show Pdfrx;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:xiaoqi_app/models/book_recognition.dart';
import 'package:xiaoqi_app/models/book_source.dart';
import 'package:xiaoqi_app/services/book_library_service.dart';
import 'package:xiaoqi_app/services/book_download_storage.dart';
import 'package:xiaoqi_app/services/book_source_metadata.dart';
import 'package:xiaoqi_app/services/companion_pdf_reflow.dart';
import 'package:xiaoqi_app/services/database_service.dart';
import 'package:xiaoqi_app/services/online_book_import.dart';
import 'package:xiaoqi_app/services/online_book_search.dart';
import 'package:xiaoqi_app/services/source_document_loader.dart';

List<int> _minimalEpub({String passage = '测试正文。', bool withCover = false}) {
  final coverMeta = withCover ? '<meta name="cover" content="front"/>' : '';
  final coverItems = withCover
      ? '<item id="front" href="pages/front.xhtml" media-type="application/xhtml+xml"/>'
            '<item id="art" href="art.png" media-type="image/png"/>'
      : '';
  final archive = Archive()
    ..addFile(
      ArchiveFile.bytes('mimetype', utf8.encode('application/epub+zip'))
        ..compression = CompressionType.none,
    )
    ..addFile(
      ArchiveFile.bytes(
        'META-INF/container.xml',
        utf8.encode(
          '<container xmlns="urn:oasis:names:tc:opendocument:xmlns:container" version="1.0"><rootfiles><rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/></rootfiles></container>',
        ),
      ),
    )
    ..addFile(
      ArchiveFile.bytes(
        'OEBPS/content.opf',
        utf8.encode(
          '<package xmlns="http://www.idpf.org/2007/opf" version="3.0"><metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:title>Hello 算法</dc:title><dc:creator>靳宇栋</dc:creator><dc:publisher>测试出版社</dc:publisher><dc:date>2024-04-03</dc:date><dc:language>zh-CN</dc:language>$coverMeta</metadata><manifest>$coverItems<item id="chapter" href="chapter.xhtml" media-type="application/xhtml+xml"/></manifest><spine><itemref idref="chapter"/></spine></package>',
        ),
      ),
    )
    ..addFile(
      ArchiveFile.bytes(
        'OEBPS/chapter.xhtml',
        utf8.encode(
          '<html xmlns="http://www.w3.org/1999/xhtml"><head><title>第一章</title></head><body><h1>第一章</h1><p>$passage</p></body></html>',
        ),
      ),
    );
  if (withCover) {
    archive.addFile(
      ArchiveFile.bytes(
        'OEBPS/pages/front.xhtml',
        utf8.encode(
          '<html><body><svg><image xlink:href="../art.png"/></svg></body></html>',
        ),
      ),
    );
    archive.addFile(
      ArchiveFile.bytes(
        'OEBPS/art.png',
        img.encodePng(img.Image(width: 70, height: 100)),
      ),
    );
  }
  return ZipEncoder().encode(archive);
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const pathProvider = MethodChannel('plugins.flutter.io/path_provider');
  final databaseService = DatabaseService();
  late Directory root;
  late Database db;
  late BookLibraryService library;
  final book = BookRecord(
    title: '中文电子书',
    authors: ['作者'],
    edition: '数字版',
    source: 'online_book_search',
    sourceId: 'sample-zh-1',
  );
  final sourcePage = Uri.parse('https://www.hello-algo.com/');

  setUp(() async {
    sqfliteFfiInit();
    root = await Directory.systemTemp.createTemp('online-book-import-');
    db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    databaseService.useDatabaseForTesting(db);
    await databaseService.createForTesting(db);
    library = BookLibraryService(databaseService: databaseService);
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      pathProvider,
      (_) async => root.path,
    );
  });

  tearDown(() async {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(pathProvider, null);
    databaseService.useDatabaseForTesting(null);
    await db.close();
    final tempPath = await Directory.systemTemp.resolveSymbolicLinks();
    final fixturePath = await root.resolveSymbolicLinks();
    if (!p.equals(p.dirname(fixturePath), tempPath) ||
        !p.basename(fixturePath).startsWith('online-book-import-')) {
      throw StateError('Unexpected temporary fixture path: $fixturePath');
    }
    final fixture = Directory(fixturePath);
    for (var attempt = 1; ; attempt++) {
      try {
        await fixture.delete(recursive: true);
        break;
      } on FileSystemException catch (error) {
        // Windows can briefly retain an open handle after EPUB cache warming.
        if (!Platform.isWindows ||
            error.osError?.errorCode != 32 ||
            attempt >= 10) {
          rethrow;
        }
        await Future<void>.delayed(const Duration(milliseconds: 80));
      }
    }
  });

  test('concurrent confirmations share one book and one source', () async {
    // Represents the staged artifact after downloader format validation.
    final file = File('${root.path}/download.epub')
      ..writeAsStringSync('staged');
    final results = await Future.wait([
      for (var index = 0; index < 2; index++)
        library.importVerifiedOnlineBook(
          book: book,
          sourcePath: file.path,
          displayName: '中文电子书.epub',
          format: 'epub',
          sourcePage: sourcePage,
        ),
    ]);
    final first = results.first.source;
    expect(results.map((result) => result.source.bookId).toSet(), {
      first.bookId,
    });
    expect(results.map((result) => result.source.id).toSet(), {first.id});
    expect(results.where((result) => result.reusedExisting), hasLength(1));
    final record = (await library.listSourcesForBook(first.bookId)).single;
    expect(record.originUri, sourcePage.toString());
    expect(record.canonicalUri, sourcePage.toString());
    expect(DateTime.tryParse(record.capturedAt), isNotNull);
    expect(await File(record.filePath).readAsString(), 'staged');
  });

  test('stale book search actions never use the new account', () async {
    final search = OnlineBookSearch.instance;
    final revision = search.sessionRevision as ValueNotifier<int>;
    final previous = revision.value;
    revision.value++;
    final stale = throwsA(
      isA<StateError>().having(
        (error) => error.message,
        'message',
        contains('账号已切换'),
      ),
    );
    await expectLater(
      search.read('old-search', requiredSession: previous),
      stale,
    );
    await expectLater(
      search.resolve('old-search', 'candidate', requiredSession: previous),
      stale,
    );
    await expectLater(
      search.downloadVerifiedFile(
        'old-search',
        'candidate',
        expectedLength: 256,
        expectedSha256: 'a' * 64,
        requiredSession: previous,
      ),
      stale,
    );
    expect(await search.stop('old-search', requiredSession: previous), isNull);
  });

  test(
    'a session change during source validation rolls back book and file',
    () async {
      final bytes = _minimalEpub();
      final file = await File('${root.path}/incoming.epub').writeAsBytes(bytes);
      final digest = sha256.convert(bytes);
      final stored = File('${root.path}/book_sources/$digest.epub');

      await expectLater(
        library.importLocalBookWithSource(
          book: book,
          sourcePath: file.path,
          displayName: 'incoming.epub',
          format: 'epub',
          canCommit: () => !stored.existsSync(),
        ),
        throwsA(isA<BookImportInterrupted>()),
      );
      expect(await db.query('books'), isEmpty);
      expect(await db.query('book_sources'), isEmpty);
      expect(await stored.exists(), isFalse);
      expect(await file.exists(), isTrue);
    },
  );

  for (final hadDamagedFile in [false, true]) {
    test(
      'an interrupted repair preserves a ${hadDamagedFile ? 'damaged' : 'missing'} body',
      () async {
        final bytes = _minimalEpub();
        final original = await File(
          '${root.path}/original.epub',
        ).writeAsBytes(bytes);
        final imported = await library.importVerifiedOnlineBook(
          book: book,
          sourcePath: original.path,
          displayName: 'original.epub',
          format: 'epub',
          sourcePage: sourcePage,
        );
        final source = imported.source;
        final stored = File(source.filePath);
        const damagedBytes = [1, 2, 3, 4];
        if (hadDamagedFile) {
          await stored.writeAsBytes(damagedBytes);
        } else {
          await stored.delete();
        }
        final before = (await db.query('book_sources')).single;

        Future<BookSourceImportResult> restore({bool Function()? canCommit}) =>
            library.importBookSourceForBook(
              bookId: source.bookId,
              sourcePath: original.path,
              displayName: 'original.epub',
              format: 'epub',
              canCommit: canCommit,
            );

        var interrupted = false;
        await expectLater(
          restore(
            canCommit: () {
              interrupted |=
                  stored.existsSync() && stored.lengthSync() == bytes.length;
              return !interrupted;
            },
          ),
          throwsA(isA<BookImportInterrupted>()),
        );
        expect(interrupted, isTrue);
        expect((await db.query('book_sources')).single, before);
        expect(await stored.exists(), hadDamagedFile);
        if (hadDamagedFile) expect(await stored.readAsBytes(), damagedBytes);

        final retried = await restore();
        expect(retried.reusedExisting, isTrue);
        expect(retried.source.id, source.id);
        expect(await stored.readAsBytes(), bytes);
        final storageEntries = await stored.parent.list().toList();
        expect(storageEntries.map((entry) => entry.path), [stored.path]);
      },
    );
  }

  test(
    'concurrent different bodies fill a metadata-only book exactly once',
    () async {
      final bookId = await library.saveBook(book);
      final files = [
        File('${root.path}/first.epub')..writeAsBytesSync(_minimalEpub()),
        File('${root.path}/second.epub')
          ..writeAsBytesSync(_minimalEpub(passage: '另一份正文。')),
      ];
      expect((await library.listBooksWithoutBody()).single.book.id, bookId);
      expect(await library.hasBookBody(bookId), isFalse);

      Future<({File file, int? sourceId})> attach(
        File file, {
        required bool online,
      }) async {
        try {
          final result = online
              ? await library.importVerifiedOnlineBook(
                  book: book,
                  bookId: bookId,
                  sourcePath: file.path,
                  displayName: '正文.epub',
                  format: 'epub',
                  sourcePage: sourcePage,
                )
              : await library.importBookSourceForBook(
                  bookId: bookId,
                  sourcePath: file.path,
                  displayName: '正文.epub',
                  format: 'epub',
                );
          return (file: file, sourceId: result.source.id);
        } on BookBodyAlreadyAssigned {
          return (file: file, sourceId: null);
        }
      }

      final results = await Future.wait([
        attach(files.first, online: false),
        attach(files.last, online: true),
      ]);
      final winner = results.singleWhere((result) => result.sourceId != null);
      expect(results.where((result) => result.sourceId == null), hasLength(1));
      final body = (await library.listSourcesForBook(bookId)).single;
      expect(body.id, winner.sourceId);
      expect(body.isPrimary, isTrue);
      expect(await library.listBooksWithoutBody(), isEmpty);

      await File(body.filePath).delete();
      expect(await library.hasBookBody(bookId), isTrue);
      expect(await library.listBooksWithoutBody(), isEmpty);
      final restored = await library.importBookSourceForBook(
        bookId: bookId,
        sourcePath: winner.file.path,
        displayName: '原文件再导入.epub',
        format: 'epub',
      );
      expect(restored.reusedExisting, isTrue);
      expect(restored.source.id, body.id);
      expect(
        await File(body.filePath).readAsBytes(),
        winner.file.readAsBytesSync(),
      );
      expect(await db.query('book_sources'), hasLength(1));
    },
  );

  test('local, online, copy and move cannot introduce another body', () async {
    final original = File('${root.path}/original.epub')
      ..writeAsStringSync('first staged epub');
    final different = File('${root.path}/different.epub')
      ..writeAsStringSync('different staged epub');
    final first = (await library.importVerifiedOnlineBook(
      book: book,
      sourcePath: original.path,
      displayName: '原书.epub',
      format: 'epub',
      sourcePage: sourcePage,
    )).source;
    await expectLater(
      library.importLocalBookWithSource(
        book: book,
        sourcePath: different.path,
        displayName: '第二份正文.epub',
        format: 'epub',
      ),
      throwsA(isA<BookBodyAlreadyAssigned>()),
    );
    await expectLater(
      library.importVerifiedOnlineBook(
        book: book,
        sourcePath: different.path,
        displayName: '第二份正文.epub',
        format: 'epub',
        sourcePage: sourcePage,
      ),
      throwsA(isA<BookBodyAlreadyAssigned>()),
    );
    await expectLater(
      library.importVerifiedOnlineBook(
        book: const BookRecord(title: '网上查找结果'),
        bookId: first.bookId,
        sourcePath: different.path,
        displayName: '第二份正文.epub',
        format: 'epub',
        sourcePage: sourcePage,
      ),
      throwsA(isA<BookBodyAlreadyAssigned>()),
    );

    final second = (await library.importVerifiedOnlineBook(
      book: const BookRecord(title: '另一册书'),
      sourcePath: different.path,
      displayName: '另一册书.epub',
      format: 'epub',
      sourcePage: sourcePage,
    )).source;
    await expectLater(
      library.shareBookSource(
        sourceId: second.id,
        currentBookId: second.bookId,
        targetBookId: first.bookId,
      ),
      throwsA(isA<BookBodyAlreadyAssigned>()),
    );
    await expectLater(
      library.moveBookSource(
        sourceId: second.id,
        currentBookId: second.bookId,
        targetBookId: first.bookId,
      ),
      throwsA(isA<BookBodyAlreadyAssigned>()),
    );
    expect(
      (await library.listSourcesForBook(second.bookId)).single.id,
      second.id,
    );

    final third = await library.saveBook(const BookRecord(title: '共享书'));
    for (var attempt = 0; attempt < 2; attempt++) {
      await library.shareBookSource(
        sourceId: first.id,
        currentBookId: first.bookId,
        targetBookId: third,
      );
    }
    final shared = (await library.listSourcesForBook(third)).single;
    expect(shared.filePath, first.filePath);
    expect(shared.contentHash, first.contentHash);
    expect(
      (await library.listSourcesForBook(first.bookId)).single.id,
      first.id,
    );
  });

  test(
    'local prefill reads the EPUB and failed import commits no book',
    () async {
      const fallback = BookRecord(title: 'download', source: 'local_epub');
      final file = File('${root.path}/download.epub')
        ..writeAsBytesSync(_minimalEpub());
      final preview = await BookSourceMetadataPreview.read(file.path, fallback);
      addTearDown(preview.dispose);
      expect(preview.book.title, 'Hello 算法');
      expect(preview.book.authors, ['靳宇栋']);
      expect(preview.book.publisher, '测试出版社');
      expect(preview.book.editionLabel, startsWith('2024'));
      await expectLater(
        library.importLocalBookWithSource(
          book: preview.book,
          sourcePath: '${root.path}/missing.epub',
          displayName: 'download.epub',
          format: 'epub',
        ),
        throwsStateError,
      );
      expect(await library.listBooks(), isEmpty);
      final imported = await library.importLocalBookWithSource(
        book: preview.book,
        sourcePath: file.path,
        displayName: 'download.epub',
        format: 'epub',
      );
      expect(
        (await library.getBook(imported.source.bookId))?.publisher,
        '测试出版社',
      );
    },
  );

  test(
    'untitled PDF keeps the actual first page on create, link and reopen',
    () async {
      final previous = Pdfrx.cacheDirectoryPath;
      Pdfrx.cacheDirectoryPath = root.path;
      addTearDown(() async {
        await CompanionPdfReflow.pendingPreparations;
        Pdfrx.cacheDirectoryPath = previous;
      });
      final doc = pdf.PdfDocument();
      pdf.PdfPage(doc).getGraphics()
        ..setFillColor(const pdf.PdfColor(1, 0, 0))
        ..drawRect(0, 0, 600, 850)
        ..fillPath();
      final file = await File(
        '${root.path}/file.pdf',
      ).writeAsBytes(await doc.save());
      const fallback = BookRecord(title: 'unknown', source: 'local_pdf');
      final preview = await BookSourceMetadataPreview.read(file.path, fallback);
      addTearDown(preview.dispose);
      final image = img.decodePng(await preview.coverFile!.readAsBytes())!;
      expect(image.height, 1080);
      expect(image.getPixel(100, 100).r, 255);
      expect(image.getPixel(100, 100).g, 0);
      final imported = await library.importLocalBookWithSource(
        book: preview.book,
        sourcePath: file.path,
        displayName: 'file.pdf',
        format: 'pdf',
      );
      await preview.dispose();
      expect(await preview.coverFile!.exists(), isFalse);
      final stored = (await library.getBook(imported.source.bookId))!;
      expect(stored.coverType, 'uploaded');
      expect(await File(stored.coverPath).exists(), isTrue);

      final id = await library.saveBook(const BookRecord(title: '已有书籍'));
      Future<void> link(int bookId) async {
        await library.importPdfForBook(
          bookId: bookId,
          sourcePath: file.path,
          displayName: 'file.pdf',
        );
      }

      await link(id);
      final path = (await library.getBook(id))!.coverPath;
      expect(
        await File(path).readAsBytes(),
        await File(stored.coverPath).readAsBytes(),
      );
      await link(id);
      expect((await library.getBook(id))!.coverPath, path);
      final template = await library.saveBook(
        const BookRecord(title: '自选封面', coverType: 'template'),
      );
      await link(template);
      expect((await library.getBook(template))!.coverType, 'template');
      expect(await File(path).parent.list().length, 2);
    },
  );

  test(
    'EPUB cover-page SVG resolves relative artwork and cleans up on failure',
    () async {
      final file = await File(
        '${root.path}/art.epub',
      ).writeAsBytes(_minimalEpub(withCover: true));
      const fallback = BookRecord(title: 'untitled', source: 'local_epub');
      final preview = await BookSourceMetadataPreview.read(file.path, fallback);
      addTearDown(preview.dispose);
      expect(preview.book.title, 'Hello 算法');
      final bytes = await preview.coverFile!.readAsBytes();
      expect(img.decodePng(bytes)!.width, 70);
      final id = await library.saveBook(const BookRecord(title: '另一本'));
      Future<BookSourceImportResult> link() => library.importBookSourceForBook(
        bookId: id,
        sourcePath: file.path,
        displayName: 'art.epub',
        format: 'epub',
      );
      final imported = await link();
      // Join the import's EPUB worker before teardown can remove its cache.
      final reader = await SourceDocumentLoader.openEpubReader(imported.source);
      await reader.updates.drain<void>();
      final saved = (await library.getBook(id))!;
      expect(await File(saved.coverPath).readAsBytes(), bytes);
      await db.update(
        'books',
        {'cover_type': 'auto', 'cover_path': ''},
        where: 'id=?',
        whereArgs: [id],
      );
      await file.writeAsBytes(_minimalEpub(withCover: true, passage: 'second'));
      await expectLater(link(), throwsA(isA<BookBodyAlreadyAssigned>()));
      expect((await library.getBook(id))!.coverPath, isEmpty);
      expect(await File(saved.coverPath).parent.list().length, 1);
    },
  );

  test('failed file import rolls back the new book', () async {
    await expectLater(
      library.importVerifiedOnlineBook(
        book: book,
        sourcePath: '${root.path}/missing.epub',
        displayName: '缺少的文件.epub',
        format: 'epub',
        sourcePage: sourcePage,
      ),
      throwsStateError,
    );
    expect(await db.query('books'), isEmpty);
    expect(await db.query('book_sources'), isEmpty);
  });

  test('reimport keeps the book and its user-edited title', () async {
    final file = File('${root.path}/download.epub')
      ..writeAsStringSync('staged');
    Future<int> confirmImport() async =>
        (await library.importVerifiedOnlineBook(
          book: book,
          sourcePath: file.path,
          displayName: '中文电子书.epub',
          format: 'epub',
          sourcePage: sourcePage,
        )).source.bookId;
    final bookId = await confirmImport();
    await library.updateBookMetadata(
      (await library.getBook(bookId))!.copyWith(title: '我改过的书名'),
    );
    expect(await confirmImport(), bookId);
    expect((await library.getBook(bookId))!.title, '我改过的书名');
  });

  test(
    'imports only the staged file whose full length and hash were verified',
    () async {
      final bytes = _minimalEpub();
      final staged = File('${root.path}/verified.epub')
        ..writeAsBytesSync(bytes);
      final candidate = {
        'id': 'hello-algo-1.3.0-epub',
        'title': 'Hello 算法',
        'author': '靳宇栋',
        'language': '简体中文',
        'edition': '1.3.0',
        'format': 'epub',
        'sourceName': '作者官方仓库',
        'sourceUrl': 'https://github.com/krahets/hello-algo/releases/tag/1.3.0',
        'importable': true,
        'verified': true,
        'fileSha256': sha256.convert(bytes).toString(),
        'fileLength': bytes.length,
        'stagedFilePath': staged.path,
      };

      File? downloaded;
      final result = await importOnlineBook(
        candidate,
        library: library,
        saveDownload:
            ({
              required file,
              required displayName,
              required format,
              required sha256,
            }) async {
              downloaded = await saveVerifiedBookToDownloadDirectory(
                directory: Directory('${root.path}/Downloads'),
                file: file,
                displayName: displayName,
                format: format,
                expectedSha256: sha256,
              );
            },
      );
      expect(result.source.bookId, greaterThan(0));
      expect(await File(result.source.filePath).readAsBytes(), bytes);
      await staged.delete();
      expect(await downloaded!.readAsBytes(), bytes);
      expect(downloaded!.path, contains('Downloads'));
      expect(await File(result.source.filePath).readAsBytes(), bytes);
    },
  );

  test(
    'public save failure preserves library and retry reuses the same source',
    () async {
      final bytes = _minimalEpub();
      final staged = File('${root.path}/verified.epub')
        ..writeAsBytesSync(bytes);
      final candidate = {
        'id': 'hello-algo-1.3.0-epub',
        'title': 'Hello 算法',
        'author': '靳宇栋',
        'edition': '1.3.0',
        'format': 'epub',
        'sourceName': '作者官方仓库',
        'sourceUrl': 'https://github.com/krahets/hello-algo/releases/tag/1.3.0',
        'importable': true,
        'verified': true,
        'fileSha256': sha256.convert(bytes).toString(),
        'fileLength': bytes.length,
        'stagedFilePath': staged.path,
      };
      OnlineBookDownloadSaveException? failure;
      try {
        await importOnlineBook(
          candidate,
          library: library,
          saveDownload:
              ({
                required file,
                required displayName,
                required format,
                required sha256,
              }) async {
                throw const FileSystemException('disk full');
              },
        );
        fail('public save must not report success');
      } on OnlineBookDownloadSaveException catch (error) {
        failure = error;
      }
      expect(failure.message, contains('已导入书库'));
      expect(await File(failure.result.source.filePath).readAsBytes(), bytes);
      final retried = await importOnlineBook(
        candidate,
        library: library,
        saveDownload:
            ({
              required file,
              required displayName,
              required format,
              required sha256,
            }) async {
              await saveVerifiedBookToDownloadDirectory(
                directory: Directory('${root.path}/Downloads'),
                file: file,
                displayName: displayName,
                format: format,
                expectedSha256: sha256,
              );
            },
      );
      expect(retried.reusedExisting, isTrue);
      expect(retried.source.id, failure.result.source.id);
      expect(await db.query('books'), hasLength(1));
      expect(await db.query('book_sources'), hasLength(1));
    },
  );

  test(
    'download storage reuses bytes and never overwrites a modified public file',
    () async {
      final bytes = _minimalEpub();
      final source = File('${root.path}/verified.epub')
        ..writeAsBytesSync(bytes);
      final downloads = Directory('${root.path}/Downloads');
      Future<File> save() => saveVerifiedBookToDownloadDirectory(
        directory: downloads,
        file: source,
        displayName: '../标题/安全.epub',
        format: 'epub',
        expectedSha256: sha256.convert(bytes).toString(),
      );
      final first = await save();
      expect((await save()).path, first.path);
      expect(
        await FileSystemEntity.identical(
          first.parent.path,
          Directory('${downloads.path}/小栖').path,
        ),
        isTrue,
      );
      await first.writeAsString('用户改动');
      final replacement = await save();
      expect(replacement.path, isNot(first.path));
      expect(await first.readAsString(), '用户改动');
      expect(await replacement.readAsBytes(), bytes);
      expect((await save()).path, replacement.path);
    },
  );

  test('rejects a staged file changed after server verification', () async {
    final staged = File('${root.path}/modified.pdf')
      ..writeAsBytesSync('%PDF- altered'.codeUnits);
    await expectLater(
      importOnlineBook({
        'id': 'hello-algo-1.3.0-pdf',
        'title': 'Hello 算法',
        'format': 'pdf',
        'sourceUrl': 'https://github.com/krahets/hello-algo/releases/tag/1.3.0',
        'importable': true,
        'verified': true,
        'fileSha256': List.filled(64, '0').join(),
        'fileLength': 256,
        'stagedFilePath': staged.path,
      }, library: library),
      throwsFormatException,
    );
    expect(await db.query('books'), isEmpty);
    expect(await db.query('book_sources'), isEmpty);
  });

  test('long Chinese download names fit filesystem byte limits', () async {
    final bytes = _minimalEpub();
    final source = File('${root.path}/verified.epub')..writeAsBytesSync(bytes);
    final saved = await saveVerifiedBookToDownloadDirectory(
      directory: Directory('${root.path}/Downloads'),
      file: source,
      displayName: '${List.filled(100, '中文📖').join()}.epub',
      format: 'epub',
      expectedSha256: sha256.convert(bytes).toString(),
    );
    expect(utf8.encode(saved.uri.pathSegments.last).length, lessThan(255));
    expect(saved.uri.pathSegments.last, isNot(contains('\uFFFD')));
    expect(await saved.readAsBytes(), bytes);
  });

  test(
    'failed download copy validation leaves no published or staging file',
    () async {
      final source = File('${root.path}/verified.epub')
        ..writeAsBytesSync(_minimalEpub());
      final downloads = Directory('${root.path}/Downloads');
      await expectLater(
        saveVerifiedBookToDownloadDirectory(
          directory: downloads,
          file: source,
          displayName: '书.epub',
          format: 'epub',
          expectedSha256: List.filled(64, '0').join(),
        ),
        throwsFormatException,
      );
      expect(await Directory('${downloads.path}/小栖').list().toList(), isEmpty);
      expect(await source.exists(), isTrue);
    },
  );

  test(
    'rejects unapproved download addresses before opening a connection',
    () async {
      for (final url in [
        'https://github.com/unapproved/repo/releases/download/v1/book.pdf',
        'https://release-assets.githubusercontent.com/anything',
        'https://zh-v2.d2l.ai:8443/d2l-zh.pdf',
        'http://zh-v2.d2l.ai/d2l-zh.pdf',
        'https://127.0.0.1/book.pdf',
        'https://ws-export.wmcloud.org/?format=epub-3&lang=zh&page=吶喊',
      ]) {
        await expectLater(
          importOnlineBook({
            'id': 'd2l-2.0.0-pytorch-pdf',
            'title': book.title,
            'format': 'pdf',
            'importable': true,
            'sourceUrl': sourcePage.toString(),
            'downloadUrl': url,
          }),
          throwsFormatException,
        );
      }
      final wiki = Uri.https('zh.wikisource.org', '/wiki/吶喊');
      for (final invalid in [
        {'sourceUrl': 'https://example.org/wiki/吶喊'},
        {'downloadUrl': 'https://example.org/book.epub'},
        {'epubBase64': 'AQID', 'sha256': 'wrong'},
      ]) {
        await expectLater(
          importOnlineBook({
            'id': 'wikisource-zh-11-12',
            'title': '吶喊',
            'format': 'epub',
            'importable': true,
            'inlineEpub': true,
            'sourceUrl': wiki.toString(),
            ...invalid,
          }),
          throwsFormatException,
        );
      }
    },
  );
}
