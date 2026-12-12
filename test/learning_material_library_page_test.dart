import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdf/pdf.dart' as pdf;
import 'package:pdfrx/pdfrx.dart' show Pdfrx;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:xiaoqi_app/features/capabilities/data/capability_cloud_sync.dart';
import 'package:xiaoqi_app/models/book_library_query.dart';
import 'package:xiaoqi_app/pages/book_sources_page.dart';
import 'package:xiaoqi_app/pages/learning_material_library_page.dart';
import 'package:xiaoqi_app/services/book_library_service.dart';
import 'package:xiaoqi_app/services/database_service.dart';
import 'package:xiaoqi_app/services/learning_space_store.dart';
import 'package:xiaoqi_app/services/web_article_source_service.dart';
import 'package:xiaoqi_app/widgets/book_editor_dialog.dart';
import 'package:xiaoqi_app/widgets/learning_text_preview.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  testWidgets('imports show the saved PDF cover and tolerate damaged files', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    const provider = MethodChannel('plugins.flutter.io/path_provider');
    await tester.binding.setSurfaceSize(const Size(720, 1146));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final messenger = tester.binding.defaultBinaryMessenger;
    final previous = Pdfrx.cacheDirectoryPath;
    final setup = (await tester.runAsync(() async {
      final db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
      DatabaseService().useDatabaseForTesting(db);
      await DatabaseService().createForTesting(db);
      final root = await Directory.systemTemp.createTemp('pi-cover-test-');
      Pdfrx.cacheDirectoryPath = root.path;
      messenger.setMockMethodCallHandler(provider, (_) async => root.path);
      final store = await LearningSpaceStore.open();
      final id = await store.saveKnowledgeBase(title: '书架', description: '');
      final doc = pdf.PdfDocument();
      pdf.PdfPage(doc).getGraphics()
        ..drawRect(0, 0, 500, 700)
        ..fillPath();
      final file = await File(
        '${root.path}/cover.pdf',
      ).writeAsBytes(await doc.save());
      await store.importFile(id, file, '封面.pdf');
      await file.delete();
      final saved = (await store.materials(baseId: id)).single;
      final legacy = await db.insert('books', {
        'canonical_key': 'legacy',
        'title': '旧书',
        'created_at': '2026-12-01',
        'updated_at': '2026-12-01',
      });
      await db.insert('book_sources', {
        'book_id': legacy,
        'file_path': saved.location,
        'display_name': saved.title,
        'content_hash': 'legacy-pdf',
        'created_at': '2026-12-01',
        'updated_at': '2026-12-01',
      });
      await store.associateMaterials(id, [-legacy]);
      final damaged = await File(
        '${root.path}/bad.epub',
      ).writeAsString('broken');
      await store.importFile(id, damaged, '损坏.epub');
      final materials = await store.materials(baseId: id);
      expect(
        materials.singleWhere((m) => m.bookId == legacy).bookFile,
        saved.location,
      );
      expect(materials.length, 3);
      return (id: id, root: root, db: db);
    }))!;
    addTearDown(() async {
      messenger.setMockMethodCallHandler(provider, null);
      Pdfrx.cacheDirectoryPath = previous;
      DatabaseService().useDatabaseForTesting(null);
      await setup.db.close();
      await setup.root.delete(recursive: true);
    });
    await tester.pumpWidget(
      MaterialApp(
        home: LearningMaterialLibraryPage(
          initialBaseId: setup.id,
          onReadBook: (_, _) async {},
        ),
      ),
    );
    await _waitFor(tester, find.text('封面.pdf'));
    Finder artwork(String title) => find.descendant(
      of: find
          .ancestor(of: find.text(title), matching: find.byType(InkWell))
          .first,
      matching: find.byWidgetPredicate(
        (widget) => widget is RawImage && widget.image != null,
      ),
    );
    await _waitFor(tester, artwork('封面.pdf'));
    await _waitFor(tester, artwork('旧书'));
    expect(find.text('损坏.epub'), findsOneWidget);
    expect(artwork('损坏.epub'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'library home contains only knowledge bases and links book actions to one base',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});
      final setup = (await tester.runAsync(() async {
        final database = await databaseFactoryFfi.openDatabase(
          inMemoryDatabasePath,
        );
        DatabaseService().useDatabaseForTesting(database);
        await DatabaseService().createForTesting(database);
        final store = await LearningSpaceStore.open();
        await store.saveKnowledgeBase(title: '课堂资料', description: '');
        final bookId = await database.insert('books', {
          'canonical_key': 'flutter-test-book',
          'title': '动画原理',
          'authors': '示例作者',
          'isbn_13': '9787110000000',
          'created_at': '2026-12-02',
          'updated_at': '2026-12-02',
        });
        return (database: database, bookId: bookId, store: store);
      }))!;
      addTearDown(() async {
        DatabaseService().useDatabaseForTesting(null);
        await setup.database.close();
      });
      await tester.binding.setSurfaceSize(const Size(720, 1146));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final pendingLinks = <String, Completer<LearningWebLinkResult>>{};
      int? trialBookId;
      Widget libraryApp() => MaterialApp(
        home: LearningMaterialLibraryPage(
          onReadBook: (_, bookId) async {
            trialBookId = bookId;
          },
          fetchLink: (url) =>
              (pendingLinks[url] = Completer<LearningWebLinkResult>()).future,
        ),
      );
      await tester.pumpWidget(libraryApp());
      await _waitFor(tester, find.text('课堂资料'));
      expect(find.text('知识库'), findsNWidgets(2));
      expect(find.text('动画原理'), findsNothing);
      expect(find.text('全部书籍'), findsNothing);
      expect(find.text('添加书籍'), findsNothing);
      expect(find.byType(SliverGrid), findsNothing);

      final query = find.byType(TextField);
      await tester.enterText(query, '示例作者');
      await tester.pumpAndSettle();
      expect(find.text('没有找到知识库'), findsOneWidget);
      expect(find.text('动画原理'), findsNothing);
      await tester.enterText(query, '');
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('展示方式'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.widgetWithText(PopupMenuItem<BookLibraryViewMode>, '双列展示'),
      );
      await tester.pumpAndSettle();
      expect(find.byType(SliverGrid), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(libraryApp());
      await _waitFor(tester, find.text('课堂资料'));
      expect(find.byType(SliverGrid), findsOneWidget);
      await tester.tap(find.byTooltip('展示方式'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.widgetWithText(PopupMenuItem<BookLibraryViewMode>, '列表展示'),
      );
      await tester.pumpAndSettle();
      expect(find.byType(SliverGrid), findsNothing);

      await tester.tap(find.text('新建知识库'));
      final editor = find.byType(BookEditorDialog);
      await _waitFor(tester, editor);
      expect(
        find.descendant(of: editor, matching: find.text('新建知识库')),
        findsOneWidget,
      );
      expect(find.text('简介（选填）'), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey('learning-editor-name')),
        '动画设计参考',
      );
      await tester.tap(find.text('创建'));
      final add = find.text('添加资料');
      await _waitFor(tester, add);
      expect(find.text('动画设计参考'), findsOneWidget);
      expect(find.text('还没有资料'), findsOneWidget);
      expect(find.text('管理资料'), findsNothing);

      await tester.tap(add);
      await tester.pumpAndSettle();
      expect(find.text('本地文件'), findsOneWidget);
      expect(find.text('微信文件'), findsOneWidget);
      await tester.tap(find.text('添加书籍'));
      await _waitFor(tester, find.text('网上找书'));
      expect(find.text('扫描/输入 ISBN'), findsOneWidget);
      expect(find.text('本机导入'), findsOneWidget);
      expect(find.text('微信导入'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await _waitFor(tester, add);

      await tester.tap(add);
      await tester.pumpAndSettle();
      await tester.tap(find.text('关联已有资料'));
      final bookTitle = find.byWidgetPredicate(
        (widget) =>
            widget is Text && widget.data == '动画原理' && widget.maxLines == 2,
      );
      await _waitFor(tester, bookTitle);
      await tester.tap(bookTitle);
      await tester.pumpAndSettle();
      await tester.tap(find.text('关联 1 份资料'));
      final bookMenu = find.byTooltip('动画原理的操作');
      await _waitFor(tester, bookMenu);
      final bookMetadata = find.text('书籍 · 示例作者');
      expect(bookMetadata, findsOneWidget);
      await tester.tap(bookMetadata);
      await tester.pumpAndSettle();
      expect(trialBookId, setup.bookId);

      await tester.tap(bookMenu);
      await tester.pumpAndSettle();
      expect(find.text('从知识库移除'), findsOneWidget);
      await tester.tap(find.text('设为阅读任务'));
      await _waitFor(tester, find.text('已设为阅读任务'));
      final tasks = await tester.runAsync(setup.store.tasks);
      expect(tasks!.single.bookId, setup.bookId);

      await tester.tap(bookMenu);
      await tester.pumpAndSettle();
      await tester.tap(find.text('从知识库移除'));
      await _waitFor(tester, find.text('还没有资料'));
      final original = await tester.runAsync(
        () => BookLibraryService().getBook(setup.bookId),
      );
      expect(original!.id, setup.bookId);

      await tester.tap(add);
      await tester.pumpAndSettle();
      await tester.tap(find.text('网页/视频链接'));
      await _waitFor(tester, editor);
      final urlField = find.byKey(const ValueKey('learning-editor-name'));
      const oldUrl = 'https://example.test/old';
      const newUrl = 'https://example.test/new';
      await tester.enterText(urlField, oldUrl);
      await tester.tap(find.text('预览'));
      await tester.pump();
      expect(find.text('读取预览…'), findsOneWidget);
      expect(tester.widget<TextField>(urlField).enabled, isTrue);
      await tester.enterText(urlField, newUrl);
      await tester.pump();
      await tester.tap(find.text('预览'));
      await tester.pump();
      pendingLinks[oldUrl]!.complete(
        const LearningWebLinkResult(title: '已替换的预览'),
      );
      await tester.pumpAndSettle();
      expect(find.text('已替换的预览'), findsNothing);
      expect(find.text('读取预览…'), findsOneWidget);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      pendingLinks[newUrl]!.complete(
        const LearningWebLinkResult(title: '已取消的预览'),
      );
      await tester.pumpAndSettle();
      expect(find.text('已取消的预览'), findsNothing);
      expect(add, findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'account changes withdraw private detail and previews, preserving same-owner refresh',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      void account(String email) => FlutterSecureStorage.setMockInitialValues({
        'xiaoqi.capabilities.device_token.v1': 'test-token',
        'xiaoqi.auth.method.v1': 'email',
        'xiaoqi.auth.email.v1': email,
      });
      const alice = 'alice@example.test';
      const bob = 'bob@example.test';
      account(alice);
      final revision =
          CapabilityCloudSync.instance.emailSessionRevision
              as ValueNotifier<int>;
      final setup = (await tester.runAsync(() async {
        final database = await databaseFactoryFfi.openDatabase(
          inMemoryDatabasePath,
        );
        final dir = await Directory.systemTemp.createTemp('pi-kb-scope-');
        final file = await File(
          '${dir.path}/alice.epub',
        ).writeAsString('secret');
        DatabaseService().useDatabaseForTesting(database);
        await DatabaseService().createForTesting(database);
        final store = await LearningSpaceStore.open();
        final id = await store.saveKnowledgeBase(
          title: '甲的知识库',
          description: '',
        );
        const location = 'https://example.test/alice';
        await store.importMaterial(
          id,
          store.linkIdentity(Uri.parse(location)),
          const LearningMaterial(
            id: 0,
            kind: 'link',
            title: '甲的网页',
            location: location,
            readableText: '甲的正文',
          ),
        );
        await store.importMaterial(
          id,
          'fixture-file',
          LearningMaterial(
            id: 0,
            kind: 'file',
            title: '甲的文件.epub',
            location: file.path,
          ),
        );
        for (final item in await store.materials(baseId: id)) {
          await store.saveMaterialPreparation(
            item,
            attachmentId: 'synthetic-prepared-attachment',
            expiresAt: DateTime.now().add(const Duration(days: 1)),
          );
        }
        account(bob);
        await (await LearningSpaceStore.open()).saveKnowledgeBase(
          title: '乙的知识库',
          description: '',
        );
        account(alice);
        return (database: database, dir: dir);
      }))!;
      addTearDown(() async {
        FlutterSecureStorage.setMockInitialValues({});
        DatabaseService().useDatabaseForTesting(null);
        await setup.database.close();
        await setup.dir.delete(recursive: true);
      });

      // Loading the generic route has not published any private data yet.
      // Renewing this session should let the first load try again in place.
      tester.binding.addPostFrameCallback((_) => revision.value++);
      final navigator = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: navigator,
          home: LearningMaterialLibraryPage(onReadBook: (_, _) async {}),
        ),
      );
      final aliceBase = find.text('甲的知识库');
      final aliceLink = find.text('甲的网页');
      final aliceFile = find.text('甲的文件.epub');
      final preview = find.byType(LearningTextPreview);
      final filePreview = find.byType(EpubSourceReaderPage);
      await _waitFor(tester, aliceBase);
      expect(find.text('重新打开知识库'), findsNothing);
      final row = find.ancestor(of: aliceBase, matching: find.byType(InkWell));
      final openBase = tester.widget<InkWell>(row.first).onTap!;
      openBase();
      openBase();
      await _waitFor(tester, aliceLink);
      await tester.tap(aliceFile);
      await _waitFor(tester, filePreview);
      await tester.binding.handlePopRoute();
      await _waitFor(tester, aliceLink);
      await tester.tap(aliceLink);
      await _waitFor(tester, preview);

      revision.value++;
      await _waitFor(tester, preview.hitTestable());
      await tester.binding.handlePopRoute();
      await _waitFor(tester, aliceLink);

      // Storage can change before the session revision is published. The
      // current detail must verify account access at the actual point of use.
      account(bob);
      await tester.tap(aliceLink);
      await _waitFor(tester, find.text('暂时无法打开这份资料'));
      expect(preview, findsNothing);
      await tester.tap(aliceFile);
      await tester.pumpAndSettle();
      expect(filePreview, findsNothing);

      account(alice);
      await tester.tap(aliceLink);
      await _waitFor(tester, preview);
      final foreignPage = find.text('外部登录页面');
      final external = MaterialPageRoute<void>(
        builder: (_) => const Scaffold(body: Center(child: Text('外部登录页面'))),
      );
      unawaited(navigator.currentState!.push(external));
      await _waitFor(tester, foreignPage);
      account(bob);
      revision.value++;
      final reopen = find.text('重新打开知识库', skipOffstage: false);
      await _waitFor(tester, reopen);
      expect(external.isCurrent, isTrue);
      expect(foreignPage.hitTestable(), findsOneWidget);
      expect(
        find.byType(LearningTextPreview, skipOffstage: false),
        findsNothing,
      );
      expect(find.text('甲的网页', skipOffstage: false), findsNothing);
      expect(find.text('甲的文件.epub', skipOffstage: false), findsNothing);
      expect(aliceBase, findsNothing);

      navigator.currentState!.pop();
      await _waitFor(tester, reopen.hitTestable());
      await tester.tap(reopen);
      await _waitFor(tester, find.text('乙的知识库'));
      expect(aliceBase, findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}

Future<void> _waitFor(WidgetTester tester, Finder finder) async {
  for (var attempt = 0; attempt < 100 && finder.evaluate().isEmpty; attempt++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 20));
  }
  expect(finder, findsOneWidget);
  await tester.pumpAndSettle();
}
