import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_painter/flutter_painter.dart';
import 'package:photo_manager/photo_manager.dart' show PermissionState;
import 'package:xiaoqi_app/models/chat_annotation.dart';
import 'package:xiaoqi_app/models/home_chat_attachment.dart';
import 'package:xiaoqi_app/pages/drawing_board_page.dart';
import 'package:xiaoqi_app/services/home_chat_drawing_draft_store.dart';
import 'package:xiaoqi_app/services/note_editor_visual_artifact.dart';
import 'package:xiaoqi_app/widgets/conversation_note_visual.dart';
import 'package:xiaoqi_app/widgets/chat_annotation_controls.dart';
import 'package:xiaoqi_app/widgets/chat_image_gallery.dart';
import 'package:xiaoqi_app/widgets/message_selection_action_card.dart';

Future<Uint8List> pictureBytes({int width = 120, int height = 80}) async {
  final recorder = ui.PictureRecorder();
  Canvas(recorder).drawColor(const Color(0xFFEEEEEE), BlendMode.src);
  final picture = recorder.endRecording();
  final image = await picture.toImage(width, height);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  picture.dispose();
  return data!.buffer.asUint8List();
}

Future<void> waitFor(
  WidgetTester tester,
  bool Function() ready, {
  Duration timeout = const Duration(seconds: 5),
}) async {
  final elapsed = Stopwatch()..start();
  while (!ready()) {
    if (elapsed.elapsed >= timeout) fail('等待界面状态超时');
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump();
  }
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'quote matching keeps the selected repeated occurrence after reflow',
    () {
      const text = '重复原文\n前一段\n重复\n  原文\n结尾';
      final location = locateChatQuote(text, '重复 原文', 11);
      expect(location, isNotNull);
      expect(location!.start, 9);
      expect(
        text
            .substring(location.start, location.end)
            .replaceAll(RegExp(r'\s+'), ' '),
        '重复 原文',
      );
      expect(locateChatQuote(text, '已消失的原文', 0), isNull);
    },
  );

  test('local attachment copies keep original and editable metadata', () {
    final a = HomeChatAttachment(
      id: 'image-a',
      name: '标注.png',
      path: '/snapshot.png',
      mimeType: 'image/png',
      byteLength: 100,
      source: 'drawing',
      originalImagePath: '/original.jpg',
      originalImageName: '原图.jpg',
      annotationImagePath: '/clean.png',
      annotationSnapshotDirty: true,
      imageAnnotations: const [
        ChatAnnotation(
          id: 'pin',
          attachmentId: 'image-a',
          comment: '改这里',
          x: .2,
          y: .7,
        ),
      ],
    );
    final restored = HomeChatAttachment.fromJson(
      jsonDecode(jsonEncode(a.toJson())),
    ).copyWith(remoteAttachmentId: 'remote');
    expect(restored.originalImagePath, '/original.jpg');
    expect(restored.originalImageName, '原图.jpg');
    expect(restored.annotationImagePath, '/clean.png');
    expect(restored.imageAnnotations.single.x, .2);
    expect(restored.annotationSnapshotDirty, isTrue);
    expect(
      restored.copyWith(annotationSnapshotDirty: false).annotationSnapshotDirty,
      isFalse,
    );
    expect(restored.copyWith(imageAnnotations: []).imageAnnotations, isEmpty);
  });

  test('explanation owner survives history and cannot be rebound', () {
    const draft = HomeChatAttachment(
      id: 'explanation',
      name: '说明图.png',
      path: '/private/explanation.png',
      mimeType: 'image/png',
      byteLength: 100,
      source: HomeChatAttachment.annotationExplanationSource,
    );
    expect(draft.isImage, isTrue);
    expect(draft.isEditableImage, isFalse);
    expect(draft.belongsToExplanationOwner('account_a'), isFalse);
    expect(() => draft.bindExplanationOwner('local'), throwsFormatException);

    final owned = draft.bindExplanationOwner('account_a');
    final restored = HomeChatAttachment.fromJson(
      jsonDecode(jsonEncode(owned.toJson())),
    );
    expect(restored.belongsToExplanationOwner('account_a'), isTrue);
    expect(restored.belongsToExplanationOwner('account_b'), isFalse);
    expect(
      () => restored.bindExplanationOwner('account_b'),
      throwsFormatException,
    );
    expect(
      restored
          .copyWith(
            path: '/saved/explanation.png',
            annotationOwnerScope: 'account_b',
          )
          .belongsToExplanationOwner('account_a'),
      isTrue,
    );
  });

  test('batch material tracks changes with the same attachment id', () {
    const sent = HomeChatAttachment(
      id: 'drawing',
      name: '绘图.png',
      path: '/snapshot.png',
      mimeType: 'image/png',
      byteLength: 100,
      source: 'drawing',
      drawingDraftPath: '/editable.json',
      contentHash: 'sent-content',
    );
    expect(sent.isEditableImage, isTrue);
    expect(
      sent.hasSameDraftMaterial(HomeChatAttachment.fromJson(sent.toJson())),
      isTrue,
    );
    expect(
      sent.hasSameDraftMaterial(sent.copyWith(path: '/changed.png')),
      isFalse,
    );
    expect(
      sent.hasSameDraftMaterial(sent.copyWith(contentHash: 'edited-content')),
      isFalse,
    );
    expect(
      sent.hasSameDraftMaterial(sent.copyWith(annotationSnapshotDirty: true)),
      isFalse,
    );
    expect(
      sent.hasSameDraftMaterial(sent.copyWith(remoteAttachmentId: 'uploaded')),
      isTrue,
    );
    final unprepared = sent.copyWith(contentHash: '');
    expect(
      unprepared.hasSameDraftMaterial(
        sent.copyWith(
          extractedText: '准备时生成的文字',
          sourceLabel: '服务端生成的描述',
          pageImagePaths: ['/prepared/page.png'],
          remoteAttachmentId: 'uploaded',
        ),
      ),
      isTrue,
    );
  });

  test(
    'annotation-only prompt binds image numbering separately for each image',
    () {
      final text = appendChatAnnotations(
        '',
        const [
          ChatAnnotation(
            id: 't',
            messageId: 'reply-v2',
            quote: '原文\n下一行',
            startOffset: 4,
            endOffset: 10,
            sourceHash: 'hash',
          ),
          ChatAnnotation(
            id: 'a1',
            attachmentId: 'a',
            comment: '左边',
            x: .1,
            y: .4,
          ),
          ChatAnnotation(
            id: 'b1',
            attachmentId: 'b',
            comment: '右边',
            x: .9,
            y: .4,
          ),
          ChatAnnotation(
            id: 'a2',
            attachmentId: 'a',
            comment: '下方',
            x: .5,
            y: .8,
          ),
        ],
        attachmentNames: const {'a': 'A.png', 'b': 'B.png'},
      );
      expect(text, startsWith('请根据以下注释'));
      expect(text, contains('> 原文\n> 下一行'));
      expect(text, contains('图片：A.png；图中编号 2'));
      expect(text, contains('图片：B.png；图中编号 1'));
      expect(text, contains('从左 10.0%'));
      expect(
        ChatAnnotation.fromJson(const {'id': 'bad', 'x': 2, 'y': -1}).x,
        1,
      );
    },
  );

  test(
    'numbered export preserves aspect and never modifies original bytes',
    () async {
      final original = await pictureBytes();
      final copy = Uint8List.fromList(original);
      final output = await renderChatAnnotatedImage(original, const [
        ChatAnnotation(id: 'p', attachmentId: 'a', x: .5, y: .5, comment: '这里'),
      ]);
      expect(original, orderedEquals(copy));
      expect(output, isNot(orderedEquals(original)));
      final codec = await ui.instantiateImageCodec(output);
      final frame = await codec.getNextFrame();
      codec.dispose();
      expect(frame.image.width, 120);
      expect(frame.image.height, 80);
      frame.image.dispose();
      final tiny = await pictureBytes(width: 1, height: 1);
      expect(
        await renderChatAnnotatedImage(tiny, const [
          ChatAnnotation(id: 'p', attachmentId: 'a'),
        ]),
        isNotEmpty,
      );
    },
  );

  test(
    'image editing fork does not replace the normal active drawing',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'xiaoqi-annotation-fork-',
      );
      try {
        final store = HomeChatDrawingDraftStore(
          rootDirectory: directory,
          accountScope: 'test',
        );
        final original = await store.open('conversation');
        await store.save(original.path, const {
          'schemaVersion': 1,
          'drawables': [],
        }, backgroundBytes: await pictureBytes());
        final fork = await store.fork(
          'conversation',
          sourcePath: original.path,
          backgroundBytes: await pictureBytes(),
        );
        expect(fork.path, isNot(original.path));
        expect((await store.open('conversation')).path, original.path);
        await store.delete('conversation', fork.path);
        expect(await File(original.path).exists(), isTrue);
      } finally {
        await directory.delete(recursive: true);
      }
    },
  );

  testWidgets('text anchors follow reflow and open the latest comment', (
    tester,
  ) async {
    var width = 300.0;
    var comment = '原评论';
    String? opened;
    Widget screen() => MaterialApp(
      home: Scaffold(
        body: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: width,
            child: ChatTextAnnotationLayer(
              annotations: [
                ChatAnnotation(
                  id: 'quote',
                  quote: '目标原文',
                  comment: comment,
                  startOffset: 10,
                ),
              ],
              onTapAnnotation: (annotation, _) => opened = annotation.comment,
              child: const Text('这是稍长的开头。目标原文。后面还有一些内容，供换行使用。'),
            ),
          ),
        ),
      ),
    );
    await tester.pumpWidget(screen());
    await tester.pumpAndSettle();
    expect(find.byType(ChatAnnotationPin), findsOneWidget);
    void expectPinOnQuote() {
      final paragraph = tester.renderObject<RenderBox>(
        find.text('这是稍长的开头。目标原文。后面还有一些内容，供换行使用。'),
      );
      final boxes = chatTextQuoteBoxes(
        paragraph,
        const ChatAnnotation(id: 'quote', quote: '目标原文', startOffset: 10),
      );
      expect(
        tester.getTopLeft(find.byType(ChatAnnotationPin)) +
            ChatAnnotationPin.textAnchor,
        paragraph.localToGlobal(boxes.last.bottomRight),
      );
    }

    expectPinOnQuote();
    final before = tester.getTopLeft(find.byType(ChatAnnotationPin));
    width = 140;
    comment = '已修改评论';
    await tester.pumpWidget(screen());
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.byType(ChatAnnotationPin)), isNot(before));
    expectPinOnQuote();
    await tester.tap(find.byType(ChatAnnotationPin));
    expect(opened, '已修改评论');
  });

  testWidgets(
    'dismissing an unsubmitted comment cancels without blocking the outside tap',
    (tester) async {
      String? comment;
      var completed = false;
      var outsideTaps = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: Column(
                children: [
                  TextButton(
                    onPressed: () async {
                      comment = await showChatAnnotationComment(
                        context,
                        initialText: '',
                        anchor: const Offset(300, 300),
                      );
                      completed = true;
                    },
                    child: const Text('注释'),
                  ),
                  TextButton(
                    onPressed: () => outsideTaps++,
                    child: const Text('其他原文'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('注释'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '保留这段评论');
      expect(tester.getTopLeft(find.byType(ChatAnnotationInput)).dy, 308);
      await tester.tap(find.text('其他原文'));
      await tester.pumpAndSettle();
      expect(completed, isTrue);
      expect(comment, isNull);
      expect(outsideTaps, 1);
      expect(find.byType(ChatAnnotationInput), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('an anchored comment input stays above the software keyboard', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(600, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetViewInsets);
    VoidCallback? dismissPopover;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            resizeToAvoidBottomInset: false,
            body: TextButton(
              onPressed: () => showChatAnnotationComment(
                context,
                initialText: '',
                anchor: const Offset(300, 760),
                onDismissReady: (dismiss) => dismissPopover = dismiss,
              ),
              child: const Text('注释'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('注释'));
    await tester.pumpAndSettle();
    tester.view.viewInsets = const FakeViewPadding(bottom: 320);
    await tester.pumpAndSettle();
    final input = tester.getRect(find.byType(ChatAnnotationInput));
    final keyboardTop = tester.view.physicalSize.height - 320;
    expect(input.bottom, lessThanOrEqualTo(keyboardTop));
    expect(input.top, greaterThanOrEqualTo(0));
    dismissPopover!();
    await tester.pumpAndSettle();
    expect(find.byType(ChatAnnotationInput), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('only explicit submission commits a nonempty comment', (
    tester,
  ) async {
    String? comment;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                comment = await showChatAnnotationComment(
                  context,
                  initialText: '',
                  anchor: const Offset(300, 200),
                );
              },
              child: const Text('注释'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('注释'));
    await tester.pumpAndSettle();
    IconButton submit() => tester.widget<IconButton>(
      find.byWidgetPredicate(
        (widget) => widget is IconButton && widget.tooltip == '确认评论',
      ),
    );
    expect(submit().onPressed, isNull);
    await tester.enterText(find.byType(TextField), '  ');
    await tester.pump();
    expect(submit().onPressed, isNull);
    await tester.enterText(find.byType(TextField), '  已保存注释  ');
    await tester.pump();
    expect(comment, isNull);
    expect(submit().onPressed, isNotNull);
    await tester.tap(find.byTooltip('确认评论'));
    await tester.pumpAndSettle();
    expect(comment, '已保存注释');
    expect(find.byType(ChatAnnotationInput), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'the docked text composer clips the quote and cancels without saving',
    (tester) async {
      const quote = '所选引文第一行\n完整引文第二行';
      String? saved;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  saved = await showChatAnnotationComment(
                    context,
                    initialText: '',
                    anchor: Offset.zero,
                    quote: quote,
                  );
                },
                child: const Text('写注释'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('写注释'));
      await tester.pumpAndSettle();
      final quoteLine = tester.widget<Text>(find.text('所选引文第一行 完整引文第二行'));
      expect(quoteLine.maxLines, 1);
      expect(quoteLine.overflow, TextOverflow.clip);
      await tester.tap(find.byWidget(quoteLine));
      await tester.pumpAndSettle();
      expect(find.text(quote), findsOneWidget);
      await tester.tap(find.text('关闭'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '这段还要补充');
      await tester.pumpAndSettle();
      final field = tester.widget<TextField>(find.byType(TextField));
      expect(field.controller?.text, '这段还要补充');
      expect(field.focusNode?.hasFocus, isTrue);
      await tester.tapAt(const Offset(6, 6));
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsNothing);
      expect(saved, isNull);
    },
  );

  testWidgets(
    'the text composer keeps at most three ordered explanation images',
    (tester) async {
      final temp = Directory.systemTemp.createTempSync('annotation-composer-');
      addTearDown(() => temp.deleteSync(recursive: true));
      final bytes = await tester.runAsync(pictureBytes);
      final images = [
        for (var index = 1; index <= 4; index++)
          HomeChatAttachment(
            id: 'explanation-$index',
            name: 'same-name.png',
            path: (File(
              '${temp.path}/$index.png',
            )..writeAsBytesSync(bytes!)).path,
            mimeType: 'image/png',
            byteLength: bytes.length,
            source: HomeChatAttachment.annotationExplanationSource,
          ),
      ];
      const picker = MethodChannel('plugins.flutter.io/image_picker');
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(picker, (call) async {
        expect(call.method, 'pickMultiImage');
        return images.map((image) => image.path).toList();
      });
      addTearDown(() => messenger.setMockMethodCallHandler(picker, null));
      ChatAnnotationComposerResult? result;
      var remaining = -1;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async =>
                    result = await showChatAnnotationComposer(
                      context,
                      initialText: '',
                      quote: '选中文本',
                      onImportImages: (files, limit) async {
                        remaining = limit;
                        expect(
                          files.map((file) => file.path),
                          images.map((image) => image.path),
                        );
                        return images;
                      },
                    ),
                child: const Text('新建注释'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('新建注释'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('添加解释图'));
      await tester.pumpAndSettle();
      expect(remaining, 3);
      final add = find.byWidgetPredicate(
        (widget) => widget is IconButton && widget.tooltip == '添加解释图',
      );
      expect(tester.widget<IconButton>(add).onPressed, isNull);
      expect(find.byTooltip('移除图片 3'), findsOneWidget);
      expect(find.byTooltip('移除图片 4'), findsNothing);
      await tester.tap(find.byTooltip('移除图片 2'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('加入待发送注释'));
      await tester.pumpAndSettle();
      expect(result?.comment, isEmpty);
      expect(result?.images.map((image) => image.id), [
        'explanation-1',
        'explanation-3',
      ]);
    },
  );

  testWidgets('an unsaved text draft has no numbered pin', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ChatTextAnnotationLayer(
            annotations: [],
            draft: const ChatAnnotation(id: 'draft', quote: '选中原文'),
            onTapAnnotation: (_, _) {},
            child: const Text('这里是选中原文。'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(ChatAnnotationPin), findsNothing);
  });

  testWidgets(
    'review editing follows the keyboard and cancels on keyboard dismissal',
    (tester) async {
      tester.view.physicalSize = const Size(600, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetViewInsets);
      String? comment;
      var completed = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              resizeToAvoidBottomInset: false,
              body: TextButton(
                onPressed: () async {
                  comment = await showChatAnnotationComment(
                    context,
                    initialText: '原注释',
                    anchor: Offset.zero,
                    dockToKeyboard: true,
                  );
                  completed = true;
                },
                child: const Text('修改'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('修改'));
      await tester.pumpAndSettle();
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      await tester.pumpAndSettle();
      expect(tester.getRect(find.byType(ChatAnnotationInput)).bottom, 692);
      await tester.enterText(find.byType(TextField), '尚未保存');
      tester.view.resetViewInsets();
      await tester.pumpAndSettle();
      expect(completed, isTrue);
      expect(comment, isNull);
      expect(find.byType(ChatAnnotationInput), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('selection menu places annotation between note and copy', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MessageSelectionActionCard(
            primaryLabel: '做笔记',
            primaryAsset: 'assets/images/home_reply_note.svg',
            onPrimaryAction: () {},
            onAnnotate: () {},
            onCopy: () {},
          ),
        ),
      ),
    );
    expect(
      tester.getCenter(find.text('做笔记')).dx,
      lessThan(tester.getCenter(find.text('注释')).dx),
    );
    expect(
      tester.getCenter(find.text('注释')).dx,
      lessThan(tester.getCenter(find.text('复制')).dx),
    );
  });

  testWidgets(
    'draft photo opens edge to edge and closes back to its composer',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 780);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetViewInsets);
      final bytes = await tester.runAsync(pictureBytes);
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                child: const Text('草稿图片'),
                onPressed: () => Navigator.of(context).push<void>(
                  MaterialPageRoute(
                    builder: (_) => ChatImageGallery(
                      fullScreenPreview: true,
                      images: [
                        ChatImageSource(
                          id: 'draft',
                          name: '照片.png',
                          loadOriginal: () async => bytes!,
                        ),
                      ],
                      initialIndex: 0,
                      conversationId: 'test',
                      accountScope: 'test',
                      onComplete: (_) async {},
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('草稿图片'));
      await tester.pumpAndSettle();
      final viewer = find.byKey(const ValueKey('gallery-viewer:draft'));
      await waitFor(tester, () => viewer.evaluate().isNotEmpty);
      expect(
        tester.getSize(viewer),
        tester.getSize(find.byType(Scaffold).last),
      );
      final viewport = tester.getRect(viewer);
      for (final action in [
        find.text('标注'),
        find.text('注释'),
        find.byTooltip('下载原图'),
      ]) {
        expect(action, findsOneWidget);
        expect(
          viewport.bottom - tester.getRect(action).bottom,
          inInclusiveRange(0.0, 48.0),
        );
      }
      await tester.tap(viewer);
      await tester.pumpAndSettle();
      expect(find.text('标注'), findsOneWidget);
      expect(find.byTooltip('下载原图'), findsOneWidget);
      final photo = find.descendant(of: viewer, matching: find.byType(Image));
      final transform = tester
          .widget<InteractiveViewer>(viewer)
          .transformationController!;
      transform.value = Matrix4.identity()
        ..translateByDouble(-90, -195, 0, 1)
        ..scaleByDouble(1.5, 1.5, 1, 1);
      await tester.pumpAndSettle();
      final original = tester.getRect(photo);
      expect(original.width, closeTo(540, .1));
      await tester.tap(find.text('注释'));
      await tester.pumpAndSettle();
      expect(tester.getRect(photo), original);
      await tester.tapAt(original.bottomCenter - const Offset(0, 12));
      await tester.pumpAndSettle();
      final pin = tester.getRect(find.byType(ChatAnnotationPin));
      await tester.tap(find.byType(TextField));
      for (final inset in [160.0, 360.0, 0.0]) {
        tester.view.viewInsets = FakeViewPadding(bottom: inset);
        await tester.pumpAndSettle();
        expect(tester.getRect(photo), original);
        expect(transform.value.getMaxScaleOnAxis(), 1.5);
        expect(tester.getRect(find.byType(ChatAnnotationPin)), pin);
        final field = tester.getRect(find.byType(ChatAnnotationInput));
        expect(field.bottom, lessThanOrEqualTo(780 - inset));
        expect(field.overlaps(pin), isFalse);
      }
      await tester.tap(find.text('注释'));
      await tester.pumpAndSettle();
      expect(tester.getRect(photo), original);
      await tester.tap(find.byTooltip('关闭预览'));
      await tester.pumpAndSettle();
      expect(find.text('草稿图片'), findsOneWidget);
    },
  );

  testWidgets('static diagram is tappable and exports its own pixels', (
    tester,
  ) async {
    final visual = NoteVisualArtifact.parse(
      utf8.encode(
        jsonEncode({
          'schemaVersion': 1,
          'title': '静态图解',
          'summary': '查看详情',
          'previewSvg':
              '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100"><rect width="50" height="100" fill="#0000ff"/></svg>',
        }),
      ),
    );
    var opened = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ConversationNoteVisual(
            artifact: visual,
            onPreview: () => opened++,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('打开交互版本'), findsNothing);
    await tester.tap(find.bySemanticsLabel('预览图片：静态图解'));
    expect(opened, 1);
    final pixels = await tester.runAsync(() async {
      final png = await renderChatVisualization(visual);
      final codec = await ui.instantiateImageCodec(png, targetWidth: 10);
      final frame = await codec.getNextFrame();
      codec.dispose();
      try {
        return await frame.image.toByteData();
      } finally {
        frame.image.dispose();
      }
    });
    expect(pixels!.getUint32(4 * 52), 0x0000FFFF);
    expect(pixels.getUint32(4 * 57), 0xFFFFFFFF);
  });

  testWidgets(
    'tapping the SVG opens a sharp image, supports comments and preserves interaction',
    (tester) async {
      final visual = NoteVisualArtifact.parse(
        utf8.encode(
          jsonEncode({
            'schemaVersion': 1,
            'title': '沉浸伴读',
            'summary': '选书后提问',
            'previewSvg':
                '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 320 180"><rect x="20" y="10" width="280" height="160" fill="blue"/></svg>',
            'interactiveHtml': '<button>交互</button>',
          }),
        ),
      );
      expect(
        isChatVisualization({'workspace_path': 'result/visualization.json'}),
        isTrue,
      );
      final png = await tester.runAsync(() => renderChatVisualization(visual));
      final header = ByteData.sublistView(png!);
      expect(header.getUint32(0), 0x89504E47);
      expect(header.getUint32(16), 3072);
      expect(header.getUint32(20), 1728);
      const channel = MethodChannel('com.fluttercandies/photo_manager');
      final messenger = tester.binding.defaultBinaryMessenger;
      var permission = PermissionState.denied;
      Map? saved;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'getPermissionState' ||
            call.method == 'requestPermissionExtend') {
          return permission.index;
        }
        if (call.method == 'saveImage') {
          saved = call.arguments as Map;
          return {'id': 'photo', 'type': 1, 'width': 3072, 'height': 1728};
        }
        throw MissingPluginException(call.method);
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      List<ChatImageEdit>? completed;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ConversationNoteVisual(
                artifact: visual,
                onPreview: () {
                  Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => ChatImageGallery(
                        images: [
                          ChatImageSource(
                            id: 'task:chart',
                            name: '沉浸伴读.png',
                            loadOriginal: () async => png,
                          ),
                        ],
                        initialIndex: 0,
                        conversationId: 'fixture',
                        accountScope: 'fixture',
                        onComplete: (edits) async {
                          completed = edits;
                        },
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('打开交互版本'), findsOneWidget);
      await tester.tap(find.bySemanticsLabel('预览图片：沉浸伴读'));
      await waitFor(
        tester,
        () => tester
            .widgetList<RawImage>(find.byType(RawImage))
            .any((image) => image.image?.width == 3072),
      );
      expect(find.byTooltip('下载原图'), findsOneWidget);
      expect(find.text('标注'), findsOneWidget);
      await tester.tap(find.byTooltip('下载原图'));
      await tester.pumpAndSettle();
      expect(saved, isNull);
      expect(find.textContaining('请在系统设置中允许'), findsOneWidget);
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      permission = PermissionState.authorized;
      await tester.tap(find.byTooltip('下载原图'));
      await tester.pumpAndSettle();
      expect(saved?['filename'], '沉浸伴读.png');
      expect(saved?['image'], png);
      expect(find.text('原图已保存到相册'), findsOneWidget);
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      await tester.tap(find.text('注释'));
      await tester.pump();
      await tester.tapAt(
        tester.getCenter(find.byType(InteractiveViewer).first),
      );
      await tester.pumpAndSettle();
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetViewInsets);
      tester.view.devicePixelRatio = 1;
      for (final width in [360.0, 800.0]) {
        tester.view.physicalSize = Size(width, 810);
        tester.view.resetViewInsets();
        await tester.pumpAndSettle();
        final photo = find.descendant(
          of: find.byType(InteractiveViewer).first,
          matching: find.byType(Image),
        );
        final photoBefore = tester.getRect(photo);
        final pinBefore = tester.getRect(find.byType(ChatAnnotationPin));
        tester.view.viewInsets = const FakeViewPadding(bottom: 310);
        await tester.pumpAndSettle();
        final pin = tester.getRect(find.byType(ChatAnnotationPin));
        expect(pin, pinBefore);
        expect(tester.getRect(photo), photoBefore);
        final input = tester.getRect(find.byType(ChatAnnotationInput));
        expect(input.width, width < 600 ? 252 : 320);
        expect(input.overlaps(pin), isFalse);
        expect(input.bottom, lessThanOrEqualTo(500));
        await tester.enterText(find.byType(TextField), '一行\n二行\n三行\n四行');
        await tester.pumpAndSettle();
        expect(tester.getRect(photo), photoBefore);
        expect(
          tester.getRect(find.byType(ChatAnnotationInput)).bottom,
          lessThanOrEqualTo(500),
        );
        expect(
          tester.getRect(find.byType(ChatAnnotationInput)).overlaps(pin),
          isFalse,
        );
      }
      tester.view.resetViewInsets();
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '这里加大字号');
      await tester.tap(find.byTooltip('确认评论'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('完成'));
      await tester.pumpAndSettle();
      expect(completed?.single.annotations.single.comment, '这里加大字号');
      expect(completed?.single.source.id, 'task:chart');
      expect(find.text('打开交互版本'), findsOneWidget);
    },
  );

  testWidgets(
    'gallery keeps comments per image and finishes all changed images',
    (tester) async {
      tester.view.physicalSize = const Size(600, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final bytes = await tester.runAsync(pictureBytes);
      final fullImage = Completer<Uint8List>();
      List<ChatImageEdit>? completed;
      var attempts = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: ChatImageGallery(
            images: [
              ChatImageSource(
                id: 'a',
                name: 'A.png',
                preview: const Text('A 的缩略图'),
                loadOriginal: () => fullImage.future,
              ),
              ChatImageSource(
                id: 'b',
                name: 'B.png',
                loadOriginal: () async => bytes!,
              ),
            ],
            initialIndex: 0,
            conversationId: 'test',
            accountScope: 'test',
            onComplete: (edits) async {
              if (attempts++ == 0) throw StateError('测试保存失败');
              completed = edits;
            },
          ),
        ),
      );
      await tester.pump();
      expect(find.text('A 的缩略图'), findsOneWidget);
      fullImage.complete(bytes!);
      await waitFor(
        tester,
        () => find.byType(InteractiveViewer).evaluate().isNotEmpty,
      );
      await waitFor(tester, () => find.text('A 的缩略图').evaluate().isEmpty);
      await tester.tap(find.text('注释'));
      await tester.pump();
      await tester.tapAt(
        tester.getRect(find.byType(InteractiveViewer).first).center,
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '第一张评论');
      await tester.tap(find.byTooltip('确认评论'));
      await tester.pumpAndSettle();
      await tester.drag(find.byType(PageView), const Offset(-500, 0));
      await tester.pumpAndSettle();
      await waitFor(
        tester,
        () =>
            find.text('2 / 2').evaluate().isNotEmpty &&
            find
                .byKey(const ValueKey('gallery-viewer:b'))
                .evaluate()
                .isNotEmpty,
      );
      await tester.tapAt(
        tester.getRect(find.byKey(const ValueKey('gallery-viewer:b'))).center,
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '第二张评论');
      await tester.tap(find.byTooltip('确认评论'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('完成'));
      await tester.pumpAndSettle();
      expect(completed, isNull);
      expect(find.text('2 条注释'), findsOneWidget);
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      await tester.tap(find.text('注释'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('完成'));
      await tester.pumpAndSettle();
      expect(completed, hasLength(2));
      expect(completed![0].annotations.single.comment, '第一张评论');
      expect(completed![1].annotations.single.comment, '第二张评论');
      expect(completed![0].originalBytes, orderedEquals(bytes));
    },
  );

  testWidgets(
    'marking stays in the image viewer without a board card or route',
    (tester) async {
      List<ChatImageEdit>? completed;
      tester.view.physicalSize = const Size(360, 780);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final directory = (await tester.runAsync(
        () => Directory.systemTemp.createTemp('xiaoqi-inline-drawing-'),
      ))!;
      final binding =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      binding.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (_) async => directory.path,
      );
      addTearDown(() async {
        binding.setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          null,
        );
        if (await directory.exists()) await directory.delete(recursive: true);
      });
      final bytes = await tester.runAsync(pictureBytes);
      await tester.pumpWidget(
        MaterialApp(
          home: ChatImageGallery(
            images: [
              ChatImageSource(
                id: 'inline',
                name: '原图.png',
                loadOriginal: () async => bytes!,
              ),
            ],
            initialIndex: 0,
            conversationId: 'test',
            accountScope: 'test',
            onComplete: (edits) async {
              completed = edits;
            },
          ),
        ),
      );
      await waitFor(
        tester,
        () => find.byType(InteractiveViewer).evaluate().isNotEmpty,
      );
      await tester.tap(find.text('标注'));
      await waitFor(
        tester,
        () => find
            .byKey(const ValueKey('inline-drawing:inline'))
            .evaluate()
            .isNotEmpty,
        // The editor opens after the draft and its image are flushed to disk.
        timeout: const Duration(seconds: 30),
      );
      expect(find.byType(DrawingBoardPage), findsOneWidget);
      expect(find.byKey(const ValueKey('drawing-canvas-card')), findsNothing);
      expect(find.byKey(const ValueKey('drawing-finish-button')), findsNothing);
      expect(find.byTooltip('完成标注').hitTestable(), findsOneWidget);
      expect(find.byKey(const ValueKey('drawing-tool-1')), findsOneWidget);
      expect(find.byType(Dialog), findsNothing);
      await waitFor(
        tester,
        () =>
            find
                .byKey(const ValueKey('drawing-canvas-edit-lock'))
                .evaluate()
                .isNotEmpty &&
            !tester
                .widget<AbsorbPointer>(
                  find.byKey(const ValueKey('drawing-canvas-edit-lock')),
                )
                .absorbing,
      );
      final painter = tester.widget<FlutterPainter>(
        find.byType(FlutterPainter),
      );
      final start = tester.getRect(find.byType(FlutterPainter)).center;
      await tester.dragFrom(start, const Offset(70, 30));
      await tester.pump();
      expect(painter.controller.value.drawables, isNotEmpty);
      final surface = tester
          .widget<DrawingBoardPage>(find.byType(DrawingBoardPage))
          .surfaceController!;
      final exported = await tester.runAsync(surface.export);
      expect(exported, isNotNull);
      tester.view.physicalSize = const Size(600, 1000);
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpAndSettle();
      final resized = await tester.runAsync(surface.export);
      expect(resized!.pngBytes, orderedEquals(exported!.pngBytes));
      expect(find.byTooltip('完成标注').hitTestable(), findsOneWidget);
      final imageRect = tester.getRect(
        find.byKey(const ValueKey('inline-drawing:inline')),
      );
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      await tester.pumpAndSettle();
      expect(
        tester.getRect(find.byKey(const ValueKey('inline-drawing:inline'))),
        imageRect,
      );
      tester.view.resetViewInsets();
      await tester.pumpAndSettle();
      final ratio = await tester.runAsync(() async {
        final codec = await ui.instantiateImageCodec(exported.pngBytes);
        final frame = await codec.getNextFrame();
        codec.dispose();
        final ratio = frame.image.width / frame.image.height;
        frame.image.dispose();
        return ratio;
      });
      expect(ratio, closeTo(1.5, .002));
      await tester.tap(find.byKey(const ValueKey('drawing-tool-4')));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('清空画布'));
      await tester.pumpAndSettle();
      expect(painter.controller.value.drawables, isEmpty);
      expect(
        painter.controller.value.background,
        isA<ImageBackgroundDrawable>(),
      );
      await tester.tap(find.byKey(const ValueKey('drawing-tool-1')));
      await tester.pumpAndSettle();
      await tester.dragFrom(
        tester.getCenter(find.byType(FlutterPainter)),
        const Offset(60, 25),
      );
      await tester.pump();
      await tester.tap(find.byTooltip('完成标注'));
      await waitFor(tester, () => completed != null);
      expect(completed!.single.drawingDraftPath, isNotEmpty);
      expect(completed!.single.imageBytes, isNot(orderedEquals(bytes!)));
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
    },
  );
}
