import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xiaoqi_app/models/home_chat_attachment.dart';
import 'package:xiaoqi_app/services/home_chat_attachment_preparer.dart';
import 'package:xiaoqi_app/widgets/home_chat_attachment_controls.dart';
import 'package:xiaoqi_app/widgets/home_composer_attachment_tray.dart';
import 'package:xiaoqi_app/widgets/media_outline.dart';

const first = HomeChatAttachment(
  id: 'first',
  name: '中文资料.pdf',
  path: '/private/first.pdf',
  mimeType: 'application/pdf',
  byteLength: 2048,
  source: 'file',
);
const second = HomeChatAttachment(
  id: 'second',
  name: '另一份资料.docx',
  path: '/private/second.docx',
  mimeType:
      'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
  byteLength: 4096,
  source: 'file',
);

// Material route transitions can have their own RotationTransition.
Finder get _rotatingProgressRing => find.ancestor(
  of: find.byType(CircularProgressIndicator),
  matching: find.descendant(
    of: find.byType(HomeComposerAttachmentTray),
    matching: find.byType(RotationTransition),
  ),
);

void main() {
  testWidgets('每张发送的图片独立描边，文件无图片框，点击仍预览对应图片', (tester) async {
    final items = [
      for (final id in ['one', 'two'])
        HomeChatAttachment(
          id: id,
          name: '$id.png',
          path: '/private/$id.png',
          mimeType: 'image/png',
          byteLength: 80,
          source: 'image',
        ),
      first,
    ];
    String? preview;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: HomeChatMessageAttachments(
            attachments: items,
            onPreviewImage: (item) => preview = item.id,
          ),
        ),
      ),
    );
    final frames = find.byType(OutlinedMedia);
    expect(frames, findsNWidgets(2));
    expect(tester.getSize(frames.first), const Size(124, 104));
    final borders = find.descendant(
      of: frames,
      matching: find.byWidgetPredicate(
        (w) =>
            w is DecoratedBox &&
            w.position == DecorationPosition.foreground &&
            w.decoration is BoxDecoration &&
            (w.decoration as BoxDecoration).border == mediaOutline,
      ),
    );
    expect(borders, findsNWidgets(2));
    await tester.tap(frames.last);
    expect(preview, 'two');
  });

  testWidgets('home thumbnail center previews while its upper corner removes', (
    tester,
  ) async {
    const image = HomeChatAttachment(
      id: 'image',
      name: '照片.jpg',
      path: '/draft/photo.jpg',
      mimeType: 'image/jpeg',
      byteLength: 1024,
      source: 'image',
    );
    final states = ValueNotifier<Map<String, AttachmentPreparationState>>({});
    addTearDown(states.dispose);
    final tapped = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: true),
          child: child!,
        ),
        home: Scaffold(
          body: HomeComposerAttachmentTray(
            attachments: const [image],
            preparationStates: states,
            onPreviewImage: (item) => tapped.add('preview ${item.id}'),
            onRemove: (item) => tapped.add('remove ${item.id}'),
            onRetry: (_) {},
          ),
        ),
      ),
    );
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(_rotatingProgressRing, findsNothing);
    await tester.tapAt(tester.getCenter(find.byType(Image)));
    await tester.tap(find.byTooltip('移除照片.jpg'));
    expect(tapped, ['preview image', 'remove image']);
  });

  testWidgets(
    'home draft file shows its actual preparation phase in the card',
    (tester) async {
      final states = ValueNotifier<Map<String, AttachmentPreparationState>>({});
      addTearDown(states.dispose);
      String? retried;
      String? removed;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: HomeComposerAttachmentTray(
              attachments: const [first],
              preparationStates: states,
              onPreviewImage: null,
              onRemove: (item) => removed = item.id,
              onRetry: (item) => retried = item.id,
            ),
          ),
        ),
      );
      expect(find.text('准备中…'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(_rotatingProgressRing, findsOneWidget);
      final rect = tester.getRect(find.text(first.name));
      for (final (phase, label, progress) in [
        ('uploading', '上传中…', .42),
        ('ocr', '处理中…', null),
      ]) {
        states.value = {
          first.id: AttachmentPreparationState(
            attachmentId: first.id,
            phase: phase,
            label: phase,
            progress: progress,
          ),
        };
        await tester.pump();
        expect(find.text(label), findsOneWidget);
        expect(tester.getRect(find.text(first.name)), rect);
        expect(
          tester
              .widget<CircularProgressIndicator>(
                find.byType(CircularProgressIndicator),
              )
              .value,
          progress ?? .72,
        );
        expect(
          _rotatingProgressRing,
          progress == null ? findsOneWidget : findsNothing,
        );
      }
      states.value = {
        first.id: AttachmentPreparationState(
          attachmentId: first.id,
          phase: 'failed',
          label: '读取失败',
          error: '连接中断',
          retryable: true,
        ),
      };
      await tester.pump();
      await tester.tap(find.text('重试'));
      expect(retried, first.id);
      states.value = {
        first.id: AttachmentPreparationState(
          attachmentId: first.id,
          phase: 'ready',
          label: '已可阅读',
          ready: true,
        ),
      };
      await tester.pump();
      expect(find.text('2 KB'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.text('PDF'), findsOneWidget);
      await tester.tap(find.byTooltip('移除${first.name}'));
      expect(removed, first.id);
    },
  );

  testWidgets(
    'selection feedback appears on first frame and reports real upload progress',
    (tester) async {
      final states = ValueNotifier<Map<String, AttachmentPreparationState>>({});
      addTearDown(states.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 280,
              child: HomeChatAttachmentTray(
                attachments: const [first],
                onRemove: (_) {},
                preparationStates: states,
              ),
            ),
          ),
        ),
      );
      expect(find.text('正在准备'), findsOneWidget);
      states.value = {
        first.id: const AttachmentPreparationState(
          attachmentId: 'first',
          phase: 'copying',
          label: '正在准备文件',
        ),
      };
      await tester.pump();
      expect(find.text('正在准备文件'), findsOneWidget);
      expect(
        tester
            .widget<LinearProgressIndicator>(
              find.byType(LinearProgressIndicator),
            )
            .value,
        isNull,
      );
      states.value = {
        first.id: const AttachmentPreparationState(
          attachmentId: 'first',
          phase: 'uploading',
          label: '正在上传 50%',
          progress: .5,
        ),
      };
      await tester.pump();
      expect(find.text('正在上传 50%'), findsOneWidget);
      expect(
        tester
            .widget<LinearProgressIndicator>(
              find.byType(LinearProgressIndicator),
            )
            .value,
        .5,
      );
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'retry targets the failed attachment while other ready files remain available',
    (tester) async {
      final states = ValueNotifier<Map<String, AttachmentPreparationState>>({
        first.id: const AttachmentPreparationState(
          attachmentId: 'first',
          phase: 'failed',
          label: '读取失败',
          error: '连接中断，进度已保留',
          retryable: true,
        ),
        second.id: const AttachmentPreparationState(
          attachmentId: 'second',
          phase: 'ready',
          label: '已可阅读',
          ready: true,
        ),
      });
      addTearDown(states.dispose);
      String? retried;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 390,
              child: HomeChatAttachmentTray(
                attachments: const [first, second],
                onRemove: (_) {},
                preparationStates: states,
                onRetry: (attachment) => retried = attachment.id,
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('重试'));
      expect(retried, first.id);
      expect(find.text('已可阅读'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'late preparation feedback from another conversation is not displayed',
    (tester) async {
      final states = ValueNotifier<Map<String, AttachmentPreparationState>>({
        second.id: const AttachmentPreparationState(
          attachmentId: 'second',
          phase: 'reading',
          label: '正在阅读',
        ),
      });
      addTearDown(states.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: HomeChatMessageAttachments(
              attachments: const [second],
              preparationStates: states,
            ),
          ),
        ),
      );
      states.value = {
        ...states.value,
        first.id: const AttachmentPreparationState(
          attachmentId: 'first',
          phase: 'failed',
          label: '旧会话失败',
          error: '旧会话错误',
          retryable: true,
        ),
      };
      await tester.pump();
      expect(find.text('正在阅读'), findsOneWidget);
      expect(find.text('旧会话失败'), findsNothing);
      expect(find.text('准备失败'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
