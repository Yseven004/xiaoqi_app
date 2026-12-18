import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';
import 'package:xiaoqi_app/widgets/note_editor_media_players.dart';
import 'package:xiaoqi_app/widgets/task_artifact_media.dart';

class _VideoPlatform extends VideoPlayerPlatform {
  @override
  Future<void> init() async {}
  @override
  Future<int> createWithOptions(VideoCreationOptions options) async => 1;
  @override
  Stream<VideoEvent> videoEventsFor(int playerId) => Stream.value(
    VideoEvent(
      eventType: VideoEventType.initialized,
      size: const Size(320, 180),
      duration: const Duration(minutes: 1),
    ),
  );
  @override
  Widget buildViewWithOptions(VideoViewOptions options) =>
      const ColoredBox(key: Key('test-video'), color: Colors.grey);
  @override
  Future<void> dispose(int playerId) async {}
  @override
  Future<void> play(int playerId) async {}
  @override
  Future<void> pause(int playerId) async {}
  @override
  Future<void> setVolume(int playerId, double volume) async {}
  @override
  Future<void> setLooping(int playerId, bool looping) async {}
  @override
  Future<void> setPlaybackSpeed(int playerId, double speed) async {}
  @override
  Future<Duration> getPosition(int playerId) async => Duration.zero;
}

void main() {
  for (final width in [360.0, 800.0]) {
    testWidgets('笔记视频播放时收起控件，点画面唤回，内嵌和全屏一致 $width', (tester) async {
      final original = VideoPlayerPlatform.instance;
      VideoPlayerPlatform.instance = _VideoPlatform();
      addTearDown(() => VideoPlayerPlatform.instance = original);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width, 800);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: NoteEditorVideoPlayer(
                uri: Uri.parse('https://example.invalid/test.mp4'),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final video = find.byKey(const Key('test-video'));
      final play = find.byTooltip('播放视频');
      final pause = find.byTooltip('暂停视频');
      final fullscreen = find.byTooltip('全屏播放');
      expect(tester.getCenter(play), tester.getCenter(video));
      expect(
        tester.getCenter(fullscreen).dx,
        greaterThan(tester.getCenter(video).dx),
      );
      expect(
        tester.getCenter(fullscreen).dy,
        greaterThan(tester.getCenter(video).dy),
      );
      expect(find.byType(Slider), findsNothing);
      for (final full in [false, true]) {
        if (full) {
          await tester.tap(fullscreen);
          await tester.pumpAndSettle();
          expect(find.byType(Slider), findsOneWidget);
        }
        await tester.tap(play);
        await tester.pump();
        expect(play, findsNothing);
        expect(pause, findsNothing);
        expect(fullscreen, findsNothing);
        expect(find.byType(Slider), findsNothing);
        expect(find.byTooltip('退出全屏'), findsNothing);
        await tester.tap(video);
        await tester.pump();
        expect(pause, findsOneWidget);
        await tester.pump(const Duration(seconds: 4));
        expect(pause, findsNothing);
        await tester.tap(video);
        await tester.pump();
        await tester.tap(pause);
        await tester.pump(const Duration(seconds: 4));
        expect(play, findsOneWidget);
      }
      await tester.tap(find.byTooltip('退出全屏').first);
      await tester.pumpAndSettle();
      expect(fullscreen, findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets(
    'video failure retains the glass download button and retry is independent',
    (tester) async {
      var loads = 0, downloads = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TaskArtifactMedia(
              video: true,
              extension: 'mp4',
              load: () async {
                loads++;
                throw StateError('offline');
              },
              download: IconButton(
                tooltip: '下载原视频',
                onPressed: () => downloads++,
                icon: const Icon(Icons.file_download_outlined),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('视频暂时无法播放'), findsOneWidget);
      expect(
        find.ancestor(
          of: find.byTooltip('下载原视频'),
          matching: find.byType(BackdropFilter),
        ),
        findsOneWidget,
      );
      await tester.tap(find.byTooltip('下载原视频'));
      await tester.pumpAndSettle();
      expect(downloads, 1);
      expect(loads, 1);
      await tester.tap(find.text('重试'));
      await tester.pumpAndSettle();
      expect(loads, 2);
      expect(downloads, 1);
    },
  );

  testWidgets(
    'audio pauses on navigation and background then releases its file',
    (tester) async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        const MethodChannel('xyz.luan/audioplayers.global'),
        (_) async => null,
      );
      messenger.setMockStreamHandler(
        const EventChannel('xyz.luan/audioplayers.global/events'),
        MockStreamHandler.inline(onListen: (_, _) {}),
      );
      var pauses = 0, plays = 0, releases = 0;
      final calls = <String>[];
      MockStreamHandlerEventSink? events;
      messenger.setMockMethodCallHandler(
        const MethodChannel('xyz.luan/audioplayers'),
        (call) async {
          final id = (call.arguments as Map)['playerId'] as String;
          calls.add(call.method);
          switch (call.method) {
            case 'create':
              messenger.setMockStreamHandler(
                EventChannel('xyz.luan/audioplayers/events/$id'),
                MockStreamHandler.inline(
                  onListen: (_, sink) {
                    events = sink;
                  },
                  onCancel: (_) {
                    events = null;
                  },
                ),
              );
            case 'setSourceUrl':
              events!.success({'event': 'audio.onPrepared', 'value': true});
              events!.success({'event': 'audio.onDuration', 'value': 14000});
            case 'getDuration':
              return 14000;
            case 'getCurrentPosition':
              return 0;
            case 'resume':
              plays++;
            case 'pause':
              pauses++;
          }
          return null;
        },
      );
      final nav = GlobalKey<NavigatorState>();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: nav,
          home: Scaffold(
            body: NoteEditorAudioPlayer(
              inline: true,
              resolve: () async => DeviceFileSource('local-test.mp3'),
              onReleased: () => releases++,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('00:00 / 00:14'), findsOneWidget);
      await tester.tap(find.byIcon(Icons.play_arrow));
      await tester.pump(const Duration(milliseconds: 80));
      expect(plays, 1);
      nav.currentState!.push<void>(
        MaterialPageRoute(builder: (_) => const Scaffold()),
      );
      await tester.pumpAndSettle();
      expect(pauses, 1);
      nav.currentState!.pop();
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.play_arrow));
      await tester.pump(const Duration(milliseconds: 80));
      expect(plays, 2);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pumpAndSettle();
      expect(pauses, 2);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 4));
      expect(calls, containsAllInOrder(['stop', 'release']));
      expect(releases, 1);
    },
  );
}
