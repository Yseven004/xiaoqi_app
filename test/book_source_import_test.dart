import 'dart:async';
import 'dart:io';

import 'package:cross_file/cross_file.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import 'package:xiaoqi_app/features/capabilities/presentation/official_tool_scope.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart'
    show FlutterSecureStorage;
import 'package:flutter_test/flutter_test.dart';
import 'package:receive_sharing_intent/receive_sharing_intent.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:xiaoqi_app/features/capabilities/data/capability_cloud_sync.dart';
import 'package:xiaoqi_app/models/book_recognition.dart';
import 'package:xiaoqi_app/models/book_source.dart';
import 'package:xiaoqi_app/pages/learning_material_library_page.dart';
import 'package:xiaoqi_app/services/book_library_service.dart';
import 'package:xiaoqi_app/services/database_service.dart';
import 'package:xiaoqi_app/services/learning_space_store.dart';
import 'package:xiaoqi_app/widgets/book_metadata_form_sheet.dart';
import 'package:xiaoqi_app/widgets/book_source_import.dart';
import 'package:xiaoqi_app/widgets/learning_task_dialog.dart';

class _Picker extends FilePickerPlatform {
  PlatformFile? selection;
  List<String>? extensions;

  @override
  Future<PlatformFile?> pickFile({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    int compressionQuality = 0,
    AndroidOptions androidOptions = const AndroidOptions(),
    DarwinOptions darwinOptions = const DarwinOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async {
    extensions = allowedExtensions;
    return selection;
  }
}

final class _PickedSource extends PlatformFile {
  _PickedSource(this.file);

  final File file;

  @override
  Uri get uri => file.uri;
  @override
  String get name => '本机资料.epub';
  @override
  String get path => file.path;
  @override
  XFile get xFile => XFile(file.path);
  @override
  int lengthSync() => file.lengthSync();
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Library extends BookLibraryService {
  final sources = <BookSourceRecord>[];
  int? importedBook;
  String? importedPath;

  @override
  Future<BookRecord?> getBook(int id) async =>
      BookRecord(id: id, title: '测试读本');

  @override
  Future<bool> hasBookBody(int bookId) async =>
      sources.any((source) => source.bookId == bookId);

  @override
  Future<BookSourceImportResult> importBookSourceForBook({
    required int bookId,
    required String sourcePath,
    required String displayName,
    required String format,
    bool Function()? canCommit,
  }) async {
    if (canCommit?.call() == false) throw const BookImportInterrupted();
    importedBook = bookId;
    importedPath = sourcePath;
    final source = _source(
      sourcePath,
      displayName,
      bookId: bookId,
      format: format,
    );
    sources.add(source);
    return BookSourceImportResult(source: source, reusedExisting: false);
  }
}

BookSourceRecord _source(
  String path,
  String name, {
  int bookId = 4,
  String format = 'epub',
}) => BookSourceRecord(
  id: 15,
  bookId: bookId,
  kind: 'book_file',
  format: format,
  isPrimary: true,
  displayName: name,
  filePath: path,
  fileSize: 512,
  contentHash: 'test-source',
  status: 'ready',
  createdAt: '2026-11-20T21:10:00',
  updatedAt: '2026-11-20T21:10:00',
);

Widget _bookImportHost(_Library library) {
  BookSourceImportResult? imported;
  return Scaffold(
    body: Center(
      child: StatefulBuilder(
        builder: (context, setState) => Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Builder(
              builder: (anchor) => FilledButton(
                onPressed: () async {
                  final result = await showExistingBookSourceImport(
                    context,
                    bookId: 4,
                    library: library,
                    anchorContext: anchor,
                  );
                  if (context.mounted && result != null) {
                    setState(() => imported = result);
                  }
                },
                child: const Text('导入资料'),
              ),
            ),
            Text(imported?.source.displayName ?? '还没有导入资料'),
          ],
        ),
      ),
    ),
  );
}

Widget _withSearch(Widget child) => OfficialToolScope(
  notifier: ValueNotifier({...officialToolDefaults, onlineBookSearchId: true}),
  child: child,
);

Future<void> _openChooser(WidgetTester tester) async {
  await tester.tap(find.text('导入资料'));
  await tester.pumpAndSettle();
  expect(find.text('本机导入'), findsOneWidget);
  expect(find.text('微信导入'), findsOneWidget);
  final active = OfficialToolScope.canUse(
    tester.element(find.text('本机导入')),
    onlineBookSearchId,
  );
  expect(find.text('网上找书'), active ? findsOneWidget : findsNothing);
  expect(find.text('扫描/输入 ISBN'), findsNothing);
  expect(find.text('导入中'), findsNothing);
}

Future<void> _awaitUi(WidgetTester tester, Finder finder) async {
  for (var attempt = 0; attempt < 50 && !finder.tryEvaluate(); attempt++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 20));
  }
  expect(finder, findsOneWidget);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'reading task switches to Add Book and commits a selected file once',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});
      sqfliteFfiInit();
      final (db, store, bookId) = (await tester.runAsync(() async {
        final db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
        DatabaseService().useDatabaseForTesting(db);
        await DatabaseService().createForTesting(db);
        final id = await BookLibraryService().saveBook(
          BookRecord(title: '阅读任务用书'),
        );
        return (db, await LearningSpaceStore.open(), id);
      }))!;
      final directory = Directory.systemTemp.createTempSync(
        'reading-task-file-',
      );
      final file = File('${directory.path}/source.epub')
        ..writeAsStringSync('fixture');
      final previousPicker = FilePickerPlatform.instance;
      final picker = _Picker();
      FilePickerPlatform.instance = picker;
      addTearDown(() async {
        FilePickerPlatform.instance = previousPicker;
        DatabaseService().useDatabaseForTesting(null);
        await db.close();
        file.deleteSync();
        directory.deleteSync();
      });
      final library = _Library();
      LearningTask? result;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  result = await showLearningTaskDialog(
                    context,
                    store,
                    library,
                  );
                },
                child: const Text('打开新建弹窗'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('打开新建弹窗'));
      await tester.pumpAndSettle();
      final nameField = find.byWidgetPredicate(
        (w) => w is TextField && w.decoration?.hintText == '输入名称',
      );
      await tester.enterText(nameField, '主题名称草稿');
      await tester.tap(find.text('阅读任务'));
      await tester.pumpAndSettle();
      final existingLabel = find.text('选择已有书籍');
      final importLabel = find.text('导入书籍文件');
      final existingRow = find.widgetWithText(ListTile, '选择已有书籍');
      final importRow = find.widgetWithText(ListTile, '导入书籍文件');
      expect(
        tester.getTopLeft(existingLabel).dx,
        tester.getTopLeft(importLabel).dx,
      );
      for (final (row, label) in [
        (existingRow, existingLabel),
        (importRow, importLabel),
      ]) {
        final icon = find.byWidget(tester.widget<ListTile>(row).leading!);
        expect(
          tester.getTopLeft(label).dx - tester.getTopRight(icon).dx,
          closeTo(8, .5),
        );
        expect(tester.getSize(row).height, greaterThanOrEqualTo(48));
      }
      final importTile = tester.widget<ListTile>(importRow);
      final rowCenter = tester.getCenter(importRow).dy;
      final icon = (importTile.leading! as Transform).child!;
      final arrow = (importTile.trailing! as Transform).child!;
      for (final content in [
        find.byWidget(icon),
        importLabel,
        find.byWidget(arrow),
      ]) {
        expect(tester.getCenter(content).dy - rowCenter, closeTo(3, .5));
      }
      expect(
        tester
            .widget<TextButton>(find.widgetWithText(TextButton, '创建'))
            .onPressed,
        isNull,
      );
      expect(
        tester.getCenter(find.text('取消')).dx,
        lessThan(tester.getCenter(find.text('创建')).dx),
      );
      await tester.tap(find.text('导入书籍文件'));
      await tester.pumpAndSettle();
      expect(find.text('新建学习任务'), findsNothing);
      expect(find.text('添加图书'), findsOneWidget);
      expect(find.text('扫描/输入 ISBN'), findsNothing);
      expect(find.text('网上找书'), findsNothing);
      for (final label in ['本机导入', '微信导入']) {
        expect(find.text(label), findsOneWidget);
      }
      await tester.tap(find.text('本机导入'));
      await tester.pumpAndSettle();
      expect(find.text('添加图书'), findsOneWidget);
      expect(library.importedBook, isNull);

      picker.selection = _PickedSource(file);
      await tester.tap(find.text('本机导入'));
      await _awaitUi(tester, find.text('本机资料.epub'));
      expect(picker.extensions, ['pdf', 'epub']);
      expect(library.importedBook, isNull);
      expect(await tester.runAsync(store.tasks), isEmpty);
      await tester.tap(find.text('主题任务'));
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(nameField).controller!.text, '主题名称草稿');
      await tester.tap(find.text('阅读任务'));
      await tester.pumpAndSettle();
      expect(find.text('本机资料.epub'), findsOneWidget);
      await tester.tap(find.text('创建'));
      final confirm = find.text('确认关联并导入');
      await _awaitUi(tester, confirm);
      await tester.tap(confirm);
      final localOnly = find.text('仅保存在本机');
      await _awaitUi(tester, localOnly);
      await tester.tap(localOnly);
      await _awaitUi(tester, find.text('打开新建弹窗').hitTestable());
      expect(library.importedBook, bookId);
      expect(library.sources, hasLength(1));
      expect(result?.bookId, bookId);
      expect((await tester.runAsync(store.tasks))!.single.bookId, bookId);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('local picker cancel leaves the book ready for another import', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    final original = FilePickerPlatform.instance;
    final picker = _Picker();
    FilePickerPlatform.instance = picker;
    addTearDown(() => FilePickerPlatform.instance = original);
    final root = Directory.systemTemp.createTempSync('book-picker-');
    addTearDown(() => root.deleteSync(recursive: true));
    final file = File('${root.path}/picker-cache.epub')
      ..writeAsStringSync('test');
    final library = _Library();
    await tester.pumpWidget(MaterialApp(home: _bookImportHost(library)));
    await tester.pumpAndSettle();
    await _openChooser(tester);
    await tester.tap(find.text('本机导入'));
    await tester.pumpAndSettle();
    expect(picker.extensions, ['pdf', 'epub']);
    expect(library.importedBook, isNull);
    expect(find.text('导入中'), findsNothing);
    picker.selection = _PickedSource(file);
    await _openChooser(tester);
    await tester.tap(find.text('本机导入'));
    final localOnly = find.text('仅保存在本机');
    await _awaitUi(tester, localOnly);
    expect(library.importedBook, isNull);
    await tester.tap(localOnly);
    await _awaitUi(tester, find.text('本机资料.epub'));
    expect(library.importedBook, 4);
    expect(library.importedPath, file.path);
    await tester.tap(find.text('导入资料'));
    await tester.pumpAndSettle();
    expect(find.text('这本书已有正文'), findsOneWidget);
    expect(find.text('本机导入'), findsNothing);
    expect(library.sources, hasLength(1));
  });

  testWidgets('online search submits and closes on a narrow display', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    await tester.binding.setSurfaceSize(const Size(320, 630));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final library = _Library();
    await tester.pumpWidget(
      _withSearch(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(1.6)),
            child: child!,
          ),
          home: _bookImportHost(library),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await _openChooser(tester);
    await tester.ensureVisible(find.text('网上找书'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('网上找书'));
    await tester.pumpAndSettle();
    expect(find.text('想找哪本书？'), findsOneWidget);
    expect(find.text('帮我找《测试读本》中文版'), findsOneWidget);
    expect(tester.testTextInput.isVisible, isFalse);
    await tester.enterText(find.byType(TextField), '9780131103627');
    await tester.pump();
    await tester.tap(find.byTooltip('发送'));
    await tester.pumpAndSettle();
    expect(find.text('想找哪本书？'), findsNothing);
    expect(find.text('9780131103627'), findsOneWidget);
    expect(find.text('请先登录个人账号'), findsOneWidget);
    expect(tester.testTextInput.isVisible, isFalse);
    expect(library.sources, isEmpty);
    await tester.tap(find.byTooltip('关闭'));
    await tester.pumpAndSettle();
    expect(find.text('还没有导入资料'), findsOneWidget);
    await _openChooser(tester);
    expect(tester.takeException(), isNull);
  });

  testWidgets('account change before cloud confirmation cancels first import', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    void account(String email) => FlutterSecureStorage.setMockInitialValues({
      'xiaoqi.capabilities.device_token.v1': 'test-token',
      'xiaoqi.auth.method.v1': 'email',
      'xiaoqi.auth.email.v1': email,
    });
    account('alice@example.test');
    final original = FilePickerPlatform.instance;
    final root = Directory.systemTemp.createTempSync('book-picker-account-');
    final file = File('${root.path}/picker-cache.epub')
      ..writeAsStringSync('test');
    FilePickerPlatform.instance = _Picker()..selection = _PickedSource(file);
    addTearDown(() {
      FilePickerPlatform.instance = original;
      FlutterSecureStorage.setMockInitialValues({});
      root.deleteSync(recursive: true);
    });
    final library = _Library();
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(navigatorKey: navigator, home: _bookImportHost(library)),
    );
    await _openChooser(tester);
    await tester.tap(find.text('本机导入'));
    final localOnly = find.text('仅保存在本机');
    await _awaitUi(tester, localOnly);
    expect(find.text('导入并准备伴读'), findsOneWidget);
    final unrelated = MaterialPageRoute<void>(
      builder: (_) => const Scaffold(body: Text('独立登录页')),
    );
    unawaited(navigator.currentState!.push(unrelated));
    await tester.pumpAndSettle();

    account('bob@example.test');
    final revision =
        CapabilityCloudSync.instance.emailSessionRevision as ValueNotifier<int>;
    revision.value++;
    await tester.pumpAndSettle();
    expect(find.text('导入书籍资料', skipOffstage: false), findsNothing);
    expect(unrelated.isCurrent, isTrue);
    expect(find.text('独立登录页'), findsOneWidget);
    expect(library.sources, isEmpty);
    navigator.currentState!.pop();
    await tester.pumpAndSettle();
    expect(find.text('还没有导入资料'), findsOneWidget);
  });

  testWidgets('switching accounts closes the old online book search', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    final library = _Library();
    await tester.pumpWidget(
      _withSearch(MaterialApp(home: _bookImportHost(library))),
    );
    await _openChooser(tester);
    await tester.tap(find.text('网上找书'));
    await tester.pumpAndSettle();
    expect(find.text('想找哪本书？'), findsOneWidget);

    const previousQuery = '9780131103627';
    await tester.enterText(find.byType(TextField), previousQuery);
    await tester.pump();
    await tester.tap(find.byTooltip('发送'));
    await tester.pumpAndSettle();
    expect(find.text(previousQuery), findsOneWidget);

    final revision =
        CapabilityCloudSync.instance.emailSessionRevision as ValueNotifier<int>;
    revision.value++;
    await tester.pumpAndSettle();
    expect(find.text(previousQuery), findsNothing);
    expect(find.byTooltip('关闭'), findsNothing);
    expect(find.text('还没有导入资料'), findsOneWidget);
    expect(library.sources, isEmpty);

    await _openChooser(tester);
    await tester.tap(find.text('网上找书'));
    await tester.pumpAndSettle();
    expect(find.text('想找哪本书？'), findsOneWidget);
    expect(find.text(previousQuery), findsNothing);
    await tester.tap(find.byTooltip('关闭'));
    await tester.pumpAndSettle();
  });

  testWidgets('knowledge cover separates framing and replacement', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    void account(String email) => FlutterSecureStorage.setMockInitialValues({
      'xiaoqi.capabilities.device_token.v1': 'test-token',
      'xiaoqi.auth.method.v1': 'email',
      'xiaoqi.auth.email.v1': email,
    });
    account('alice@example.test');
    final database = (await tester.runAsync(() async {
      sqfliteFfiInit();
      final db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
      DatabaseService().useDatabaseForTesting(db);
      await DatabaseService().createForTesting(db);
      await (await LearningSpaceStore.open()).saveKnowledgeBase(
        title: '甲的知识库',
        description: '',
      );
      return db;
    }))!;
    addTearDown(() async {
      FlutterSecureStorage.setMockInitialValues({});
      DatabaseService().useDatabaseForTesting(null);
      await database.close();
    });
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: LearningMaterialLibraryPage(onReadBook: (_, _) async {}),
      ),
    );
    await _awaitUi(tester, find.text('甲的知识库'));
    await tester.tap(find.byTooltip('新建知识库'));
    await _awaitUi(tester, find.text('更换封面'));
    await tester.tap(find.bySemanticsLabel('调整封面'));
    await tester.pumpAndSettle();
    expect(find.text('官方封面'), findsNothing);
    await tester.tap(find.text('更换图片'));
    await tester.pumpAndSettle();
    expect(find.text('官方封面'), findsOneWidget);
    await tester.tap(find.byTooltip('关闭'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('更换封面'));
    await tester.pumpAndSettle();
    expect(find.text('更换图片'), findsNothing);
    expect(find.text('官方封面'), findsOneWidget);
    expect(
      tester.getCenter(find.text('从相册选择')).dy,
      closeTo(tester.getCenter(find.text('重置')).dy, 2),
    );
    await tester.tap(find.text('完成'));
    await tester.pumpAndSettle();
    expect(find.text('官方封面'), findsNothing);
  });

  testWidgets('switching accounts withdraws the local book import and draft', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    void account(String email) => FlutterSecureStorage.setMockInitialValues({
      'xiaoqi.capabilities.device_token.v1': 'test-token',
      'xiaoqi.auth.method.v1': 'email',
      'xiaoqi.auth.email.v1': email,
    });
    account('alice@example.test');
    final database = (await tester.runAsync(() async {
      sqfliteFfiInit();
      final db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
      DatabaseService().useDatabaseForTesting(db);
      await DatabaseService().createForTesting(db);
      await (await LearningSpaceStore.open()).saveKnowledgeBase(
        title: '甲的知识库',
        description: '',
      );
      return db;
    }))!;
    final root = Directory.systemTemp.createTempSync('book-import-scope-');
    final file = File('${root.path}/alice.epub')..writeAsStringSync('fixture');
    final original = FilePickerPlatform.instance;
    FilePickerPlatform.instance = _Picker()..selection = _PickedSource(file);
    addTearDown(() async {
      FlutterSecureStorage.setMockInitialValues({});
      FilePickerPlatform.instance = original;
      DatabaseService().useDatabaseForTesting(null);
      await database.close();
      file.deleteSync();
      root.deleteSync();
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => Navigator.of(context).push<void>(
                MaterialPageRoute(
                  builder: (_) =>
                      LearningMaterialLibraryPage(onReadBook: (_, _) async {}),
                ),
              ),
              child: const Text('资料库入口'),
            ),
          ),
        ),
      ),
    );
    final entry = find.text('资料库入口');
    await tester.tap(entry);
    final base = find.text('甲的知识库');
    await _awaitUi(tester, base);
    await tester.tap(base);
    final add = find.text('添加资料');
    await _awaitUi(tester, add);
    await tester.tap(add);
    await tester.pumpAndSettle();
    await tester.tap(find.text('添加书籍'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('本机导入'));
    final association = find.text('添加到书籍');
    await _awaitUi(tester, association);
    expect(find.text('本机资料.epub'), findsOneWidget);

    await tester.tap(find.text('创建新书并关联'));
    final metadata = find.byType(BookMetadataFormSheet);
    await _awaitUi(tester, metadata);
    final title = find.descendant(
      of: metadata,
      matching: find.byType(TextField),
    );
    await tester.enterText(title.first, '甲的书名草稿');

    account('bob@example.test');
    final revision =
        CapabilityCloudSync.instance.emailSessionRevision as ValueNotifier<int>;
    revision.value++;
    await _awaitUi(tester, entry.hitTestable());
    expect(
      find.byType(BookMetadataFormSheet, skipOffstage: false),
      findsNothing,
    );
    expect(find.text('添加到书籍', skipOffstage: false), findsNothing);
    expect(find.text('本机资料.epub', skipOffstage: false), findsNothing);
    expect(find.text('甲的书名草稿', skipOffstage: false), findsNothing);
    expect(await tester.runAsync(() => database.query('books')), isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Wechat captures only a book file during the scoped guide', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    final directory = Directory.systemTemp.createTempSync('book-share-');
    addTearDown(() => directory.deleteSync(recursive: true));
    final file = File('${directory.path}/shared.epub')
      ..writeAsStringSync('test');
    final epub = SharedMediaFile(
      path: file.path,
      type: SharedMediaType.file,
      mimeType: 'application/epub+zip',
    );
    final other = SharedMediaFile(
      path: 'https://example.test/book',
      type: SharedMediaType.url,
    );
    final library = _Library();
    await tester.pumpWidget(MaterialApp(home: _bookImportHost(library)));
    await tester.pumpAndSettle();
    expect(routeExistingBookSharedMedia([epub]), [epub]);
    await _openChooser(tester);
    await tester.tap(find.text('微信导入'));
    await tester.pumpAndSettle();
    expect(find.text('选择已保存文件'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(routeExistingBookSharedMedia([epub]), [epub]);
    await _openChooser(tester);
    await tester.tap(find.text('微信导入'));
    await tester.pumpAndSettle();
    final revision =
        CapabilityCloudSync.instance.emailSessionRevision as ValueNotifier<int>;
    revision.value++;
    expect(routeExistingBookSharedMedia([epub]), [epub]);
    await tester.pumpAndSettle();
    expect(find.text('选择已保存文件'), findsNothing);
    await _openChooser(tester);
    await tester.tap(find.text('微信导入'));
    await tester.pumpAndSettle();
    expect(routeExistingBookSharedMedia([other]), [other]);
    expect(routeExistingBookSharedMedia([other, epub]), [other]);
    final localOnly = find.text('仅保存在本机');
    await _awaitUi(tester, localOnly);
    expect(library.importedBook, isNull);
    await tester.tap(localOnly);
    await _awaitUi(tester, find.text('shared.epub'));
    expect(library.importedBook, 4);
    expect(library.importedPath, file.path);
    expect(routeExistingBookSharedMedia([epub]), [epub]);
    expect(tester.takeException(), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));
}
