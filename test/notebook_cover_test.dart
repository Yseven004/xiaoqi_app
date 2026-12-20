import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:image/image.dart' as image;
// The platform picker is replaced in this test to keep the native album closed.
// ignore: depend_on_referenced_packages
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:xiaoqi_app/models/notebook.dart';
import 'package:xiaoqi_app/services/database_service.dart';
import 'package:xiaoqi_app/widgets/notebook_cover.dart';
import 'package:xiaoqi_app/widgets/notebook_editor_overlay.dart';

class _Gallery extends ImagePickerPlatform {
  _Gallery(this.results);

  final List<XFile?> results;
  final sources = <ImageSource>[];

  @override
  Future<XFile?> getImageFromSource({
    required ImageSource source,
    ImagePickerOptions options = const ImagePickerOptions(),
  }) async {
    sources.add(source);
    return results.removeAt(0);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  final database = DatabaseService();
  final imageBytes = image.encodePng(image.Image(width: 12, height: 18));
  const pathChannel = MethodChannel('plugins.flutter.io/path_provider');
  final messages =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late Database db;
  late Directory root;
  late int id;

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    root = await Directory.systemTemp.createTemp('pi_notebook_cover_test_');
    messages.setMockMethodCallHandler(pathChannel, (_) async => root.path);
    db = await databaseFactoryFfi.openDatabase(p.join(root.path, 'cover.db'));
    database.useDatabaseForTesting(db);
    await database.createForTesting(db);
    id = await database.createNotebook(name: '采购成本');
  });

  tearDown(() async {
    messages.setMockMethodCallHandler(pathChannel, null);
    database.useDatabaseForTesting(null);
    await db.close();
    await root.delete(recursive: true);
  });

  test(
    'sets an app-owned cover without overwriting other notebook fields',
    () async {
      final original = await database.setNotebookCover(
        notebookId: id,
        imageBytes: imageBytes,
      );
      expect(File(original.coverPath).readAsBytesSync(), imageBytes);
      await database.setNotebookPinned(id, true);
      final renamed = await database.editNotebookIdentity(
        notebookId: id,
        name: '新版标题',
      );
      expect(renamed.coverPath, original.coverPath);
      await expectLater(
        database.setNotebookCover(notebookId: id, imageBytes: Uint8List(8)),
        throwsA(isA<Exception>()),
      );
      expect(
        (await database.getNotebookById(id))!.coverPath,
        original.coverPath,
      );
      final replacement = await database.setNotebookCover(
        notebookId: id,
        imageBytes: imageBytes,
      );
      expect(replacement.name, '新版标题');
      expect(replacement.isPinned, isTrue);
      expect(File(replacement.coverPath).existsSync(), isTrue);
      expect(File(original.coverPath).existsSync(), isFalse);
      await database.editNotebookIdentity(
        notebookId: id,
        name: '新版标题',
        presetCoverIndex: 3,
      );
      final reopened = (await database.getNotebookById(id))!;
      expect(reopened.coverPath, isEmpty);
      expect(reopened.coverIndex, 3);
      expect(File(replacement.coverPath).existsSync(), isFalse);
      await db.insert('conversation_note_notebooks', {
        'scope': 'different-account',
        'purpose': 'task-1',
        'notebook_id': id,
      });
      await expectLater(
        database.setNotebookCover(notebookId: id, imageBytes: imageBytes),
        throwsStateError,
      );
      expect(
        Directory(p.join(root.path, 'notebook_covers')).listSync(),
        isEmpty,
      );
    },
  );

  test(
    'replaying a tool cannot overwrite a subsequently edited cover',
    () async {
      var downloads = 0;
      var active = true;
      Future<Map> apply({
        String asset = 'image',
        String ref = 'a',
        String account = 'local',
      }) => ConversationNotesService().setCover(
        conversationId: 'chat',
        operationId: 'task/$ref',
        expectedAccountScope: account,
        notebookId: id,
        artifactTask: 'source',
        artifactId: asset,
        download: () async {
          downloads++;
          return imageBytes;
        },
        isCurrent: () => active,
      );
      final first = await apply();
      expect(first['status'], 'saved');
      await database.editNotebookIdentity(
        notebookId: id,
        name: '新的名称',
        presetCoverIndex: 3,
      );
      final replay = await apply();
      expect(replay, {...first, 'replayed': true});
      await expectLater(apply(asset: 'another'), throwsStateError);
      await expectLater(apply(account: 'another'), throwsStateError);
      active = false;
      await expectLater(apply(ref: 'b'), throwsStateError);
      expect(downloads, 1);
      final notebook = await database.getNotebookById(id);
      expect(notebook!.coverPath, isEmpty);
      expect(notebook.coverIndex, 3);
      expect(await db.query('conversation_note_operations'), hasLength(1));
    },
  );

  test(
    'concurrent duplicate cover submissions leave one receipt and one file',
    () async {
      final both = Completer<void>();
      var started = 0;
      Future<Map> apply() => ConversationNotesService().setCover(
        conversationId: 'chat',
        operationId: 'task/a',
        expectedAccountScope: 'local',
        notebookId: id,
        artifactTask: 'source',
        artifactId: 'image',
        download: () async {
          if (++started == 2) both.complete();
          await both.future;
          return imageBytes;
        },
        isCurrent: () => true,
      );
      final results = await Future.wait([apply(), apply()]);
      expect(results.where((v) => v['replayed'] == true), hasLength(1));
      expect(await db.query('conversation_note_operations'), hasLength(1));
      final files = Directory(p.join(root.path, 'notebook_covers')).listSync();
      expect(
        files.single.path,
        (await database.getNotebookById(id))!.coverPath,
      );
    },
  );

  testWidgets('both cover taps open the album and only saving persists', (
    tester,
  ) async {
    final oldPlatform = ImagePickerPlatform.instance;
    final gallery = _Gallery([XFile.fromData(imageBytes), null]);
    ImagePickerPlatform.instance = gallery;
    addTearDown(() => ImagePickerPlatform.instance = oldPlatform);
    final result = Completer<Notebook?>();
    final notebook = Notebook(
      id: id,
      name: '采购成本',
      createdAt: '',
      updatedAt: '',
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showNotebookEditor(
                context: context,
                notebook: notebook,
              ).then(result.complete),
              child: const Text('编辑'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('编辑'));
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel(RegExp('观星 π')));
    await tester.pumpAndSettle();
    final cover = find.bySemanticsLabel('更换笔记本封面');
    await tester.tap(cover);
    await tester.pumpAndSettle();
    final preview = find.descendant(
      of: cover,
      matching: find.byType(NotebookCover),
    );
    expect(
      tester.widget<NotebookCover>(preview).previewImage,
      isA<MemoryImage>(),
    );
    expect(tester.widget<NotebookCover>(preview).notebook.coverIndex, 1);
    expect(
      find.descendant(of: preview, matching: find.byType(ClipPath)),
      findsNWidgets(2),
    );
    await tester.tapAt(tester.getBottomRight(cover) - const Offset(12, 12));
    await tester.pumpAndSettle();
    expect(gallery.sources, [ImageSource.gallery, ImageSource.gallery]);
    expect(
      tester.widget<NotebookCover>(preview).previewImage,
      isA<MemoryImage>(),
    );
    await tester.runAsync(() async {
      expect((await database.getNotebookById(id))!.coverPath, isEmpty);
      await tester.tap(find.text('保存'));
    });
    for (var attempt = 0; attempt < 50 && !result.isCompleted; attempt++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pumpAndSettle();
    }
    expect(result.isCompleted, isTrue);
    final saved = (await result.future)!;
    expect(saved.coverIndex, 1);
    expect(saved.coverPath, isNotEmpty);
    await tester.runAsync(() async {
      expect((await database.getNotebookById(id))!.coverPath, saved.coverPath);
    });
  });
}
