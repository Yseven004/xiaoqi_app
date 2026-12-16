import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xiaoqi_app/widgets/note_editor_media_players.dart';
import 'package:xiaoqi_app/widgets/task_artifact_media.dart';

void main() {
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
