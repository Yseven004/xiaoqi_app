part of 'app_action_service.dart';

extension _ReadingActions on _Operation {
  Future<_Prepared> reading() async {
    final companion = ReadingCompanionPreferences.instance;
    const positions = ReaderPaginationPreferences();
    switch (action) {
      case AppAction.recentReading:
        final recent = await positions.recentBooks();
        if (recent.isEmpty) return list([]);
        final available = await (await db.database).rawQuery('''
          SELECT b.id AS bookId, b.title, s.id AS sourceId
          FROM books b JOIN book_sources s ON s.book_id=b.id
          WHERE b.is_deleted=0
        ''');
        final books = {for (final row in available) (row['bookId'], row['sourceId']): row};
        return list([
          for (final visit in recent)
            if (books[(visit.bookId, visit.sourceId)] case final entry?) {...entry},
        ]);
      case AppAction.readingPosition:
      case AppAction.translateReading:
        final bookId = args['bookId'] as int;
        final sourceId = args['sourceId'] as int;
        final book = await service.books.getBook(bookId) ?? _missing();
        final source =
            (await service.books.listSourcesForBook(
              bookId,
            )).where((s) => s.id == sourceId).firstOrNull ??
            _missing();
        final prefs = await SharedPreferences.getInstance();
        final translation = ReaderTranslation(bookId, sourceId);
        final translating = translation.enabled(prefs);
        if (action == AppAction.translateReading) {
          final turnOn = enabled;
          return change(
            '《${book.title}》 · ${source.displayName}\n${turnOn
                    ? '下次打开此来源时开启连续翻译。${ReaderTranslation.disclosure}'
                    : '下次打开此来源时停止连续翻译。'}',
            () => translation.save(prefs, turnOn, consent: turnOn),
            confirm: turnOn && !translating,
            revision: [source.contentHash, translating, translation.allowed(prefs)],
            values: {'translation': turnOn, 'effective': 'next_open'},
          );
        }
        final anchor = await positions.loadAnchor(bookId: bookId, sourceId: sourceId);
        final located = anchor != null && anchor.sourceId == sourceId.toString();
        return _Prepared.read({
          'title': book.title,
          'bookId': bookId,
          'sourceId': sourceId,
          'translation': translating,
          'located': located,
          if (located && anchor is PdfReaderAnchor) 'pageNumber': anchor.pageNumber,
          if (located && anchor is FlowReaderAnchor) ...{
            if (RegExp(r'^[\w.一-鿿-]{1,80}$').hasMatch(anchor.chapterId))
              'chapter': anchor.chapterId,
            'characterOffset': anchor.characterOffset,
          },
        });
      case AppAction.readerSettings:
        await companion.load();
        return _Prepared.read({
          ...ReaderDisplay.read(await SharedPreferences.getInstance()),
          'companion': companion.enabled.value,
        });
      case AppAction.changeReader:
        ReaderDisplay.validate(args);
        final prefs = await SharedPreferences.getInstance();
        return change(
          '调整阅读设置',
          () => ReaderDisplay.save(prefs, args),
          values: {...args, 'effective': 'next_open'},
        );
      case AppAction.companion:
        return change(enabled ? '开启伴读' : '关闭伴读', () => companion.setEnabled(enabled));
      case AppAction.annotations:
      case AppAction.readAnnotation:
      case AppAction.editAnnotation:
      case AppAction.removeAnnotation:
        final number = args['bookId'] as int;
        final book = await service.books.getBook(number) ?? _missing();
        const store = CompanionAnnotationStore();
        final scope = await store.accountScope();
        final annotations = await store.list(scope, number);
        if (action == AppAction.annotations) {
          return list(
            annotations.map(
              (a) => <String, dynamic>{
                'key': a.id,
                'text': a.text.characters.take(320).toString(),
                'position': a.selection.locator,
                'images': a.images.length,
                'audio': a.audio.length,
              },
            ),
          );
        }
        final a = annotations.where((e) => e.id == key).firstOrNull ?? _missing();
        if (action == AppAction.readAnnotation) {
          return pageText(
            a.text,
            extra: {
              'revision': a.revision,
              'position': a.selection.locator,
              'quote': a.selection.quote.characters.take(600).toString(),
              'key': a.id,
            },
          );
        }
        if (action == AppAction.editAnnotation) {
          if (a.revision != args['revision']) _missing('批注已变化，请重新读取。');
          final body = (args['body'] as String).trim();
          return change(
            '把《${book.title}》${a.selection.locator}的批注「${a.text.characters.take(80)}」改为「$body」，保留原选段与附件。',
            () => store.save(
              scope: scope,
              selection: a.selection,
              text: body,
              images: a.images,
              audio: a.audio,
              initial: a,
            ),
            revision: a.revision,
          );
        }
        return change(
          '删除《${book.title}》中「${a.text.characters.take(80)}」的批注及其 ${a.images.length} 张图片、${a.audio.length} 个录音。',
          () => store.remove(scope, a),
          revision: a.revision,
        );
      default:
        _invalid();
    }
  }
}
