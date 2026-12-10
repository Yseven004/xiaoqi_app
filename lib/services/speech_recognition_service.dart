import 'dart:async';
import 'dart:typed_data' show BytesBuilder;

import 'package:flutter/foundation.dart'
    show TargetPlatform, debugPrint, defaultTargetPlatform;
import 'package:flutter/services.dart';
import 'package:record/record.dart';

import 'offline_speech_plugin.dart';
import 'offline_speech_recognizer.dart';

/// Gives one voice entry point at a time access to the microphone.
class SpeechRecognitionService {
  SpeechRecognitionService._();

  static final SpeechRecognitionService instance = SpeechRecognitionService._();
  static const _speech = offlineSpeechChannel;

  late final AudioRecorder _recorder = AudioRecorder();
  Object? _sessionOwner;
  int _sessionId = 0;
  bool _systemSession = false;
  bool _recorderActive = false;
  bool _systemNeedsRetry = false;
  bool _cancelling = false;
  OfflineSpeechModel? _localModel;
  int _offlineTranscriptions = 0;
  Future<({Uint8List? data, Object? error})>? _localAudio;
  void Function(double level)? _systemSoundLevel;
  StreamSubscription<Amplitude>? _amplitudeSubscription;
  String? _recordingFilePath;
  String _phase = 'idle';
  final Stopwatch _sessionClock = Stopwatch();

  void _log(String event) {
    final elapsed = _sessionOwner == null
        ? ''
        : ' +${_sessionClock.elapsedMilliseconds}ms';
    debugPrint('[SpeechRecognition] session=$_sessionId$elapsed $event');
  }

  bool acquireSession(Object owner) {
    if (_sessionOwner != null) return false;
    _sessionOwner = owner;
    _sessionId++;
    _sessionClock
      ..reset()
      ..start();
    setPhase(owner, 'acquired');
    return true;
  }

  bool ownsSession(Object owner) => identical(_sessionOwner, owner);

  bool get hasVoiceWork => _sessionOwner != null || _offlineTranscriptions > 0;

  void releaseSession(Object owner) {
    if (!ownsSession(owner)) return;
    _log('phase=$_phase event=released');
    _sessionClock.stop();
    unawaited(_amplitudeSubscription?.cancel());
    _amplitudeSubscription = null;
    _recordingFilePath = null;
    _systemSoundLevel = null;
    _systemSession = false;
    _recorderActive = false;
    _cancelling = false;
    _localModel = null;
    _localAudio = null;
    _sessionOwner = null;
    _phase = 'idle';
  }

  Future<void> initialize({required Object owner}) async {
    if (!ownsSession(owner)) {
      throw StateError('Voice session is not owned by this page');
    }
    if (defaultTargetPlatform != TargetPlatform.android &&
        defaultTargetPlatform != TargetPlatform.iOS) {
      throw PlatformException(code: 'speech_system_unavailable');
    }
    setPhase(owner, 'checking_microphone_permission');
    final session = _sessionId;
    final allowed = await _recorder.hasPermission();
    if (!_isCurrentSession(owner, session)) return;
    if (!allowed) {
      throw PlatformException(code: 'error_permission');
    }
    setPhase(owner, 'ready');
  }

  Map<String, int> get _nativeSession => {'session': _sessionId};

  static bool systemUnavailable(Object error) =>
      error is PlatformException &&
      (error.code == 'speech_system_unavailable' ||
          error.code == 'speech_language_unavailable');

  void recheckSystemRecognition() => _systemNeedsRetry = false;

  Future<void> prepareRecognition({required Object owner}) async {
    if (!ownsSession(owner)) {
      throw StateError('Voice session is not owned by this page');
    }
    final session = _sessionId;
    if (_systemNeedsRetry) {
      final model = await OfflineSpeechPlugin.instance.enabledModel();
      if (!_isCurrentSession(owner, session)) return;
      _localModel = model;
    }
    if (_localModel == null) {
      _systemSession = true;
      _speech.setMethodCallHandler(_handleSystemEvent);
      try {
        await _speech.invokeMethod<void>('prepare', _nativeSession);
      } catch (error) {
        if (!_isCurrentSession(owner, session)) return;
        if (!systemUnavailable(error) &&
            !(error is PlatformException &&
                error.code == 'speech_permission')) {
          rethrow;
        }
        final model = await OfflineSpeechPlugin.instance.enabledModel();
        if (!_isCurrentSession(owner, session)) return;
        if (model == null) rethrow;
        await _speech
            .invokeMethod<void>('cancel', _nativeSession)
            .timeout(const Duration(seconds: 3));
        if (!_isCurrentSession(owner, session)) return;
        _systemSession = false;
        _localModel = model;
      }
    }
    if (_isCurrentSession(owner, session)) {
      await initialize(owner: owner);
    }
  }

  Future<Object?> _handleSystemEvent(MethodCall call) async {
    if (!_systemSession || call.method != 'level') return null;
    final data = call.arguments as Map?;
    final level = data?['level'];
    if (data?['session'] == _sessionId && level is num) {
      _systemSoundLevel?.call(level.toDouble());
    }
    return null;
  }

  Future<void> startRecording({
    required Object owner,
    void Function(double level)? onSoundLevel,
  }) async {
    final sessionId = _sessionId;
    if (!_isCurrentSession(owner, sessionId)) return;
    if (_localModel != null) {
      _recorderActive = true;
      final stream = await _recorder
          .startStream(
            const RecordConfig(
              encoder: AudioEncoder.pcm16bits,
              sampleRate: 16000,
              numChannels: 1,
            ),
          )
          .timeout(const Duration(seconds: 8));
      if (!_isCurrentSession(owner, sessionId)) return;
      _localAudio = _collectAudio(stream);
      if (onSoundLevel != null) {
        _amplitudeSubscription = _recorder
            .onAmplitudeChanged(const Duration(milliseconds: 100))
            .listen((amplitude) {
              if (_isCurrentSession(owner, sessionId)) {
                onSoundLevel(
                  ((amplitude.current + 72) / 48).clamp(0.0, 1.0).toDouble(),
                );
              }
            });
      }
      return;
    }
    if (!_systemSession) return;
    _systemSoundLevel = onSoundLevel;
    try {
      await _speech
          .invokeMethod<void>('start', _nativeSession)
          .timeout(const Duration(seconds: 5));
    } catch (error) {
      if (!_isCurrentSession(owner, sessionId)) return;
      if (systemUnavailable(error)) _systemNeedsRetry = true;
      rethrow;
    }
  }

  Future<String> stopAndRecognize(Object owner) async {
    final session = _sessionId;
    if (!_isCurrentSession(owner, session)) return '';
    setPhase(owner, 'transcribing_locally');
    final model = _localModel;
    if (model != null) {
      final audio = _localAudio;
      await _recorder.stop().timeout(const Duration(seconds: 4));
      if (!_isCurrentSession(owner, session)) return '';
      _recorderActive = false;
      await _amplitudeSubscription?.cancel();
      if (!_isCurrentSession(owner, session)) return '';
      _amplitudeSubscription = null;
      final captured = await audio?.timeout(const Duration(seconds: 4));
      if (!_isCurrentSession(owner, session) || captured == null) return '';
      if (captured.error case final cause?) throw cause;
      _offlineTranscriptions++;
      try {
        final text = await transcribeOfflineSpeech(model, captured.data!);
        return _isCurrentSession(owner, session) ? text : '';
      } finally {
        _offlineTranscriptions--;
      }
    }
    if (!_systemSession) return '';
    _systemSoundLevel = null;
    try {
      final result = await _speech
          .invokeMethod<String>('stop', _nativeSession)
          .timeout(const Duration(seconds: 10));
      return _isCurrentSession(owner, session) ? result?.trim() ?? '' : '';
    } catch (error) {
      if (!_isCurrentSession(owner, session)) return '';
      if (systemUnavailable(error)) _systemNeedsRetry = true;
      rethrow;
    }
  }

  Future<({Uint8List? data, Object? error})> _collectAudio(
    Stream<Uint8List> stream,
  ) async {
    const maxBytes = 60 * 16000 * 2;
    final bytes = BytesBuilder(copy: false);
    try {
      await for (final chunk in stream) {
        if (bytes.length + chunk.length > maxBytes) {
          return (
            data: null,
            error: PlatformException(code: 'speech_too_long'),
          );
        }
        bytes.add(chunk);
      }
      return (data: bytes.takeBytes(), error: null);
    } catch (error) {
      return (data: null, error: error);
    }
  }

  /// Saves a recording attachment without invoking the system recognizer.
  Future<void> startAudioFileRecording({
    required Object owner,
    required String path,
    void Function(double decibels)? onSoundLevel,
  }) async {
    final sessionId = _sessionId;
    if (!_isCurrentSession(owner, sessionId)) return;
    _recorderActive = true;
    setPhase(owner, 'starting_audio_file_recording');
    await _recorder
        .start(
          const RecordConfig(
            encoder: AudioEncoder.aacLc,
            sampleRate: 44100,
            numChannels: 1,
          ),
          path: path,
        )
        .timeout(const Duration(seconds: 8));
    if (!_isCurrentSession(owner, sessionId)) return;
    _recordingFilePath = path;
    if (onSoundLevel != null) {
      _amplitudeSubscription = _recorder
          .onAmplitudeChanged(const Duration(milliseconds: 100))
          .listen((amplitude) {
            if (_isCurrentSession(owner, sessionId)) {
              onSoundLevel(amplitude.current);
            }
          });
    }
    setPhase(owner, 'recording_audio_file');
  }

  Future<String?> stopAudioFileRecording(Object owner) async {
    final session = _sessionId;
    if (!_isCurrentSession(owner, session)) return null;
    setPhase(owner, 'stopping_audio_file_recording');
    final outputPath = await _recorder.stop().timeout(
      const Duration(seconds: 4),
    );
    if (!_isCurrentSession(owner, session)) return null;
    _recorderActive = false;
    await _amplitudeSubscription?.cancel();
    if (!_isCurrentSession(owner, session)) return null;
    _amplitudeSubscription = null;
    setPhase(owner, 'audio_file_saved');
    return outputPath ?? _recordingFilePath;
  }

  bool _isCurrentSession(Object owner, int sessionId) =>
      !_cancelling && ownsSession(owner) && _sessionId == sessionId;

  void setPhase(Object owner, String phase) {
    if (!ownsSession(owner)) return;
    _phase = phase;
    _log('phase=$phase');
  }

  void reportException(Object owner, Object error, {String? phase}) {
    if (!ownsSession(owner) && phase == null) return;
    final code = error is PlatformException ? ' code=${error.code}' : '';
    _log('phase=${phase ?? _phase} exception=${error.runtimeType}$code');
  }

  String messageForException(Object error) {
    if (error is PlatformException) {
      switch (error.code) {
        case 'speech_system_unavailable':
          return '这台设备暂不支持系统离线语音识别';
        case 'speech_language_unavailable':
          return '系统的中文离线识别不可用，请检查系统语音设置';
        case 'speech_permission':
          return '请在系统设置中允许 π 使用语音识别，然后再次按住说话';
        case 'error_permission':
          return '请允许麦克风权限后再次按住说话';
        case 'speech_too_long':
          return '离线语音插件单次支持最多 60 秒，请分段说话';
      }
    }
    if (error is TimeoutException) return '系统语音识别超时，请重试';
    return '系统离线语音识别未完成，请重试';
  }

  Future<void> cancelSession(Object owner) async {
    final session = _sessionId;
    if (!_isCurrentSession(owner, session)) return;
    _cancelling = true;
    setPhase(owner, 'cancelling');
    _systemSoundLevel = null;
    try {
      if (_systemSession) {
        await _speech
            .invokeMethod<void>('cancel', _nativeSession)
            .timeout(const Duration(seconds: 3));
      } else if (_recorderActive) {
        await _recorder.cancel().timeout(const Duration(seconds: 3));
      }
    } catch (error) {
      reportException(owner, error, phase: 'cancelling');
    } finally {
      if (ownsSession(owner) && _sessionId == session) releaseSession(owner);
    }
  }
}
