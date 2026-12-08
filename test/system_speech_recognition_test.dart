import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xiaoqi_app/services/offline_speech_plugin.dart';
import 'package:xiaoqi_app/services/speech_recognition_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const speech = MethodChannel('xiaoqi_app/offline_speech');
  const record = MethodChannel('com.llfbandit.record/messages');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late SpeechRecognitionService service;

  late Object owner;
  late List<String> speechCalls;
  late List<String> recordCalls;

  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    owner = Object();
    speechCalls = [];
    recordCalls = [];
    messenger.setMockMethodCallHandler(record, (call) async {
      recordCalls.add(call.method);
      return switch (call.method) {
        'hasPermission' => true,
        'stop' => 'note.m4a',
        _ => null,
      };
    });
    service = SpeechRecognitionService.instance;
    service.recheckSystemRecognition();
    expect(service.acquireSession(owner), isTrue);
  });

  tearDown(() async {
    await service.cancelSession(owner);
    messenger.setMockMethodCallHandler(speech, null);
    messenger.setMockMethodCallHandler(record, null);
    debugDefaultTargetPlatformOverride = null;
  });

  void useSpeechMock(FutureOr<Object?> Function(MethodCall) response) {
    messenger.setMockMethodCallHandler(speech, (call) async {
      speechCalls.add(call.method);
      return response(call);
    });
  }

  test(
    'the app asks the system for transcription and returns it on stop',
    () async {
      useSpeechMock((call) => call.method == 'stop' ? ' 本地文字 ' : null);
      await service.prepareRecognition(owner: owner);
      await service.startRecording(owner: owner);
      expect(speechCalls, ['prepare', 'start']);
      expect(await service.stopAndRecognize(owner), '本地文字');
      service.releaseSession(owner);
      expect(speechCalls, ['prepare', 'start', 'stop']);
      expect(recordCalls, contains('hasPermission'));
      expect(recordCalls, isNot(contains('startStream')));
    },
  );

  test(
    'cancel discards a pending recognition and releases the microphone',
    () async {
      final stopped = Completer<String>();
      useSpeechMock((call) {
        switch (call.method) {
          case 'stop':
            return stopped.future;
          case 'cancel':
            stopped.complete('迟到的识别结果');
        }
        return null;
      });
      await service.prepareRecognition(owner: owner);
      await service.startRecording(owner: owner);
      final result = service.stopAndRecognize(owner);
      await service.cancelSession(owner);
      expect(await result, '');
      expect(service.ownsSession(owner), isFalse);
      expect(speechCalls, ['prepare', 'start', 'stop', 'cancel']);
      expect(recordCalls, isNot(contains('cancel')));
    },
  );

  test(
    'cancel releases the session while system permission is pending',
    () async {
      final preparing = Completer<void>();
      useSpeechMock(
        (call) => call.method == 'prepare' ? preparing.future : null,
      );
      final first = service.prepareRecognition(owner: owner);
      await service.cancelSession(owner);
      expect(service.acquireSession(owner), isTrue);

      preparing.complete();
      await first;
      expect(recordCalls, isNot(contains('hasPermission')));
      expect(speechCalls, ['prepare', 'cancel']);
    },
  );

  test(
    'unavailable Chinese recognition cannot start microphone capture',
    () async {
      final error = PlatformException(code: 'speech_language_unavailable');
      useSpeechMock((call) {
        if (call.method == 'prepare') throw error;
        return null;
      });
      await expectLater(
        service.prepareRecognition(owner: owner),
        throwsA(isA<PlatformException>()),
      );
      expect(service.messageForException(error), contains('中文离线识别不可用'));
      await service.cancelSession(owner);
      expect(speechCalls, ['prepare', 'modelDirectory', 'cancel']);
      expect(recordCalls, isNot(contains('hasPermission')));
    },
  );

  test(
    'a note attachment records without calling the system speech channel',
    () async {
      useSpeechMock((_) => fail('Notes do not transcribe audio'));
      await service.initialize(owner: owner);
      await service.startAudioFileRecording(owner: owner, path: 'note.m4a');
      expect(await service.stopAudioFileRecording(owner), 'note.m4a');
      service.releaseSession(owner);
      expect(
        recordCalls,
        containsAllInOrder(['hasPermission', 'start', 'stop']),
      );
      expect(speechCalls, isEmpty);
    },
  );

  test(
    'iOS speech permission is separate from the enabled local plugin',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      final root = Directory.systemTemp.createTempSync(
        'pi_speech_fallback_test_',
      );
      addTearDown(() => root.deleteSync(recursive: true));
      final installed = Directory.fromUri(
        root.uri.resolve(
          'sherpa-onnx-streaming-zipformer-small-ctc-zh-int8-2025-04-01/',
        ),
      )..createSync();
      for (final (name, size) in [
        ('model.int8.onnx', 26342340),
        ('tokens.txt', 13366),
      ]) {
        final file = File.fromUri(
          installed.uri.resolve(name),
        ).openSync(mode: FileMode.write);
        file.truncateSync(size);
        file.closeSync();
      }
      SharedPreferences.setMockInitialValues({
        'offline_speech_input.enabled': true,
      });
      useSpeechMock(
        (call) => switch (call.method) {
          'modelDirectory' => root.path,
          'prepare' => throw PlatformException(code: 'speech_permission'),
          _ => null,
        },
      );

      await service.prepareRecognition(owner: owner);
      expect(OfflineSpeechPlugin.instance.enabled, isTrue);
      expect(speechCalls, ['prepare', 'modelDirectory', 'cancel']);
      expect(recordCalls, contains('hasPermission'));
    },
  );
}
