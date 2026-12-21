part of 'app_action_service.dart';

extension _BookActions on _Operation {
  Future<_Prepared> books() async {
    final library = service.books;
    switch (action) {
      case AppAction.listBooks:
        return list(
          (await library.listBooks()).map(
            (item) => <String, dynamic>{
              'id': item.book.id,
              'title': item.book.title,
              'authors': item.book.authors.join('、'),
              'pinned': item.isPinned,
              'readingSpace': item.isInReadingSpace,
              'categoryIds': item.categories.map((e) => e.id).toList(),
            },
          ),
        );
      case AppAction.bookCategories:
        return list(
          (await library.listCategories()).map(
            (c) => <String, dynamic>{'id': c.id, 'title': c.name, 'system': c.isSystem},
          ),
        );
      case AppAction.createBookCategory:
        return _Prepared.write(
          title,
          () async => {'id': (await library.saveCustomCategory(title)).id},
        );
      case AppAction.renameBookCategory:
      case AppAction.deleteBookCategory:
        final category =
            (await library.listCategories())
                .where((c) => c.id == id && !c.isSystem)
                .firstOrNull ??
            _missing();
        if (action == AppAction.renameBookCategory) {
          return change(category.name, () => library.renameCustomCategory(id, title));
        }
        final count = await library.countBooksInCategory(id);
        return change(
          '删除分类「${category.name}」，保留其中的 $count 本书。',
          () => library.deleteCustomCategory(id),
          revision: category.updatedAt,
        );
      default:
        break;
    }
    final number = args['bookId'] as int? ?? id;
    final item = await library.getBookLibraryItem(number) ?? _missing();
    final book = item.book;
    switch (action) {
      case AppAction.categorizeBook:
        final category = args['categoryId'] as int;
        if (!(await library.listCategories()).any((c) => c.id == category)) _missing();
        final ids = item.categories.map((c) => c.id).whereType<int>().toSet();
        if (enabled) {
          ids.add(category);
        } else {
          ids.remove(category);
        }
        return change(book.title, () => library.setBookCategories(number, ids));
      case AppAction.pinBook:
        return change(book.title, () async {
          if (item.isPinned != enabled) await library.setBookPinned(number, enabled);
        });
      case AppAction.readingSpace:
        return change(book.title, () => library.setBookInReadingSpace(number, enabled));
      case AppAction.startReadingTask:
        final store = await LearningSpaceStore.open();
        return _Prepared.write(book.title, () async {
          final created = await store.setReadingTask(number);
          final task = (await store.tasks()).where((t) => t.bookId == number).firstOrNull;
          return {'created': created, if (task != null) 'taskId': task.id};
        });
      case AppAction.bookDescription:
        return change(
          '将《${book.title}》的简介改为「${args["description"]}」。',
          () => library.updateBookDescription(number, args['description']),
          revision: book.description,
        );
      case AppAction.sources:
        return list(
          (await library.listSourcesForBook(number)).map(
            (s) => <String, dynamic>{
              'id': s.id,
              'bookId': number,
              'title': s.displayName,
              'format': s.format,
              'primary': s.isPrimary,
            },
          ),
        );
      case AppAction.renameSource:
      case AppAction.primarySource:
      case AppAction.moveSource:
      case AppAction.reuseSource:
      case AppAction.unlinkSource:
        final source =
            (await library.listSourcesForBook(number)).where((s) => s.id == id).firstOrNull ??
            _missing();
        if (action == AppAction.renameSource) {
          return change(
            source.displayName,
            () => library.renameBookSource(bookId: number, sourceId: id, displayName: title),
          );
        }
        if (action == AppAction.primarySource) {
          return change(
            source.displayName,
            () => library.setPrimaryBookSource(bookId: number, sourceId: id),
          );
        }
        if (action == AppAction.moveSource || action == AppAction.reuseSource) {
          final target = args['targetId'] as int;
          if (number == target) _invalid();
          final destination = await library.getBook(target) ?? _missing();
          final move = action == AppAction.moveSource;
          return change(
            '把《${book.title}》中的「${source.displayName}」${move ? '转移' : '关联'}到《${destination.title}》。${move ? '原书将不再关联这份资料。' : '保留原书关联。'}',
            () => move
                ? library.moveBookSource(
                    sourceId: id,
                    currentBookId: number,
                    targetBookId: target,
                  )
                : library.shareBookSource(
                    sourceId: id,
                    currentBookId: number,
                    targetBookId: target,
                  ),
            revision: [source.updatedAt, source.contentHash, destination.updatedAt],
          );
        }
        return change(
          '从《${book.title}》移除「${source.displayName}」及与它关联的识别页链接，保留原文件。',
          () => library.removeBookSource(bookId: number, sourceId: id),
          revision: [source.isPrimary, source.contentHash, source.updatedAt],
        );
      case AppAction.deleteBook:
        final notes = await library.getNotesForBook(number);
        return change(
          '移除《${book.title}》，专属于这本书的笔记会一起移入回收站，保留 30 天。其他书共享的笔记会保留。',
          () => library.deleteBooks([number]),
          revision: [
            book.updatedAt,
            for (final n in notes) [n.id, n.updatedAt],
          ],
        );
      default:
        _invalid();
    }
  }
}
