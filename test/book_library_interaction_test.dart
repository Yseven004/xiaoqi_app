import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import 'package:xiaoqi_app/features/capabilities/presentation/official_tool_scope.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xiaoqi_app/features/capabilities/presentation/skill_presentation.dart';
import 'package:xiaoqi_app/models/book_library_item.dart';
import 'package:xiaoqi_app/models/book_recognition.dart';
import 'package:xiaoqi_app/models/library_art.dart';
import 'package:xiaoqi_app/widgets/book_pdf_import_sheet.dart';
import 'package:xiaoqi_app/widgets/learning_art.dart';

final class _PickedFile extends PlatformFile {
  @override
  String get name => 'sample.pdf';

  @override
  int lengthSync() => 123;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

BookLibraryItem _item(int id, String title) => BookLibraryItem(
  book: BookRecord(id: id, title: title),
  noteCount: 0,
  recognizedPageCount: 0,
  activeDaysInLast30Days: 0,
  isPinned: false,
  categories: const [],
);

void main() {
  testWidgets('手机知识库横幅增高，取景预览与详情一致，封面和平板比例不变', (tester) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    const art = LibraryArt(0);
    for (final width in [360.0, 800.0]) {
      tester.view.physicalSize = Size(width, 1080);
      await tester.pumpWidget(
        MaterialApp(
          home: Column(
            children: [
              const BoundCover(art, banner: true),
              CoverViewport(
                art: art,
                path: null,
                banner: true,
                onChange: (_) {},
              ),
              const BoundCover(art),
            ],
          ),
        ),
      );
      final covers = find.byType(BoundCover);
      final banner = tester.getSize(covers.first);
      expect(banner.aspectRatio, closeTo(width < 600 ? 2.5 : 3.88, .001));
      expect(tester.getSize(find.byType(CoverViewport)), banner);
      expect(tester.getSize(covers.last).aspectRatio, closeTo(1.42, .001));
    }
  });

  testWidgets(
    'existing book selection waits for explicit import confirmation',
    (tester) async {
      BookPdfImportSelection? result;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  result = await showBookPdfImportSheet(
                    context: context,
                    file: _PickedFile(),
                    books: [_item(1, '第一本'), _item(2, '第二本')],
                  );
                },
                child: const Text('导入'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('导入'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('第二本').last);
      await tester.tap(find.text('第二本').last);
      await tester.pumpAndSettle();
      expect(result, isNull);
      await tester.ensureVisible(find.text('确认关联并导入'));
      await tester.tap(find.text('确认关联并导入'));
      await tester.pumpAndSettle();
      expect(result?.bookId, 2);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('re-enabled source actions grow at 200 percent text size', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(320, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    BookAddAction? result;
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => OfficialToolScope(
          notifier: ValueNotifier({
            ...officialToolDefaults,
            onlineBookSearchId: true,
            isbnScannerId: true,
          }),
          child: MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(2)),
            child: child!,
          ),
        ),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async =>
                  result = await showBookAddSourceSheet(context),
              child: const Text('添加'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('添加'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final sourceRows = [
      '扫描/输入 ISBN',
      '本机导入',
      '微信导入',
      '网上找书',
    ].map((label) => tester.getTopLeft(find.text(label)).dy).toList();
    expect(sourceRows, orderedEquals([...sourceRows]..sort()));
    for (final entry in {
      '扫描/输入 ISBN': 'isbn-scanner',
      '网上找书': 'online-book-search',
    }.entries) {
      final row = find
          .ancestor(of: find.text(entry.key), matching: find.byType(InkWell))
          .first;
      final image = tester.widget<Image>(
        find.descendant(of: row, matching: find.byType(Image)),
      );
      expect(
        (image.image as AssetImage).assetName,
        marketCatalogIconPath(entry.value),
      );
    }
    await tester.ensureVisible(find.text('扫描/输入 ISBN'));
    await tester.tap(find.text('扫描/输入 ISBN'));
    await tester.pumpAndSettle();
    expect(result, BookAddAction.scan);
  });
}
