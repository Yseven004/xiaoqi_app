import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive_io.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import '../features/capabilities/data/capability_cloud_sync.dart';
import 'package:pi_resources/builtin_catalog.dart';
import 'account_preferences.dart';

import 'offline_speech_recognizer.dart' show OfflineSpeechModel;

const offlineSpeechChannel = MethodChannel('xiaoqi_app/offline_speech');

/// Model files and the enable switch belong to this device.
class OfflineSpeechPlugin extends ChangeNotifier {
  OfflineSpeechPlugin._();

  static final instance = OfflineSpeechPlugin._();
  static const id = 'offline-speech-input';
  static const title = '离线语音输入';

  static const _enabledKey = 'offline_speech_input.enabled';
  static const _release =
      'sherpa-onnx-streaming-zipformer-small-ctc-zh-int8-2025-04-01';
  static const _archiveUrl =
      'https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models/$_release.tar.bz2';
  static const _archiveSize = 21264113;
  static const _archiveSha =
      'b3b309f7ce4a737195fcc6963ea19b0653a7d3401580af5ae0d3e284cbb71f0b';
  static const _modelFile = 'model.int8.onnx';
  static const _tokensFile = 'tokens.txt';
  static const _files = {_modelFile: 26342340, _tokensFile: 13366};

  Directory? _directory;
  OfflineSpeechModel? _model;
  Future<void>? _loading;
  Completer<void>? _install;
  bool _changing = false;
  bool _enabled = false;
  int? _percent;
  String? _error;

  bool get supported =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);
  bool get installed => _model != null;
  bool get available =>
      CapabilityCloudSync.instance.toolAvailable(offlineSpeechId);
  bool get enabled => available && installed && _enabled;
  bool get installing => _install != null;
  bool get changing => _changing;
  bool get cancelling => _install?.isCompleted ?? false;
  int? get percent => _percent;
  String? get error => _error;

  Future<void> load() async {
    if (!supported || _directory != null) return;
    final current = _loading ??= _loadFromDisk();
    try {
      await current;
    } finally {
      if (identical(_loading, current)) _loading = null;
    }
  }

  Future<void> _loadFromDisk() async {
    try {
      final path = await offlineSpeechChannel.invokeMethod<String>(
        'modelDirectory',
      );
      if (path == null || path.isEmpty) {
        throw StateError('Offline speech model directory unavailable');
      }
      final directory = Directory(path);
      final model = await _readModel(
        Directory(p.join(directory.path, _release)),
      );
      final prefs = await SharedPreferences.getInstance();
      _directory = directory;
      _model = model;
      _enabled = model != null && (prefs.getBool(_enabledKey) ?? false);
      _error = null;
    } catch (_) {
      _error = '无法读取本机插件，请重试。';
    }
    notifyListeners();
  }

  Future<OfflineSpeechModel?> enabledModel() async {
    await load();
    return enabled && !_changing ? _model : null;
  }

  Future<void> setEnabled(bool value) async {
    if (value && !available) return;
    if (!installed || _changing || installing || _enabled == value) return;
    _changing = true;
    _error = null;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!await prefs.setBool(_enabledKey, value)) {
        throw StateError('Speech plugin setting was not saved');
      }
      _enabled = value;
    } catch (_) {
      _error = '开关未保存，请重试。';
    } finally {
      _changing = false;
      notifyListeners();
    }
  }

  Future<void> install() async {
    if (!available) return;
    if (!supported || installing || installed || _changing) return;
    final cancel = Completer<void>();
    _install = cancel;
    _error = null;
    _percent = 0;
    notifyListeners();

    Directory? staging;
    try {
      await load();
      if (installed || cancel.isCompleted) return;
      final directory = _directory;
      if (directory == null) throw StateError('Plugin storage unavailable');
      await directory.create(recursive: true);
      if (await FileSystemEntity.type(directory.path, followLinks: false) !=
          FileSystemEntityType.directory) {
        throw const FileSystemException(
          'Offline speech storage is not a regular directory',
        );
      }
      final target = Directory(p.join(directory.path, _release));
      staging = Directory(p.join(directory.path, '.install'));
      if (await staging.exists()) await staging.delete(recursive: true);
      await staging.create();
      final compressed = File(p.join(staging.path, 'model.tar.bz2'));
      await _download(compressed, cancel);
      if (cancel.isCompleted) return;

      _percent = null;
      notifyListeners();
      await _unpackOffUi(staging.path);
      if (await _readModel(staging) == null) {
        throw const FormatException(
          'Offline speech model files are incomplete',
        );
      }
      if (cancel.isCompleted) return;
      final prefs = await SharedPreferences.getInstance();
      if (!await prefs.setBool(_enabledKey, false)) {
        throw StateError('Offline speech plugin setting was not saved');
      }
      await _removeModelFiles(target);
      if (cancel.isCompleted) return;
      if (await target.exists()) {
        for (final filename in _files.keys) {
          await File(
            p.join(staging.path, filename),
          ).rename(p.join(target.path, filename));
        }
      } else {
        await staging.rename(target.path);
      }
      _model = await _readModel(target);
      _enabled = false;
      if (_model == null) {
        throw const FormatException('Plugin install incomplete');
      }
    } catch (_) {
      if (!cancel.isCompleted) {
        _error = '安装未完成，请检查网络和可用存储空间后重试。';
      }
    } finally {
      if (staging != null) {
        try {
          if (await staging.exists()) await staging.delete(recursive: true);
        } on FileSystemException {
          // The reserved staging directory is cleared on the next install.
        }
      }
      _install = null;
      _percent = null;
      notifyListeners();
    }
  }

  Future<void> uninstall({required bool Function() voiceInUse}) async {
    if (!supported || installing || _changing) return;
    if (voiceInUse()) {
      _error = '语音正在使用，请结束后再卸载。';
      notifyListeners();
      return;
    }
    _changing = true;
    _error = null;
    notifyListeners();

    Directory? target;
    try {
      await load();
      final directory = _directory;
      if (directory == null) throw StateError('Plugin storage unavailable');
      target = Directory(p.join(directory.path, _release));
      final prefs = await SharedPreferences.getInstance();
      if (!await prefs.setBool(_enabledKey, false)) {
        throw StateError('Offline speech plugin setting was not saved');
      }
      _enabled = false;
      await _removeModelFiles(target);
      _model = null;
    } catch (_) {
      if (target != null) {
        try {
          _model = await _readModel(target);
        } on FileSystemException {
          _model = null;
        }
      }
      _error = '卸载未完成，请重试。';
    } finally {
      _changing = false;
      notifyListeners();
    }
  }

  static Future<void> _removeModelFiles(Directory directory) async {
    final type = await FileSystemEntity.type(
      directory.path,
      followLinks: false,
    );
    if (type == FileSystemEntityType.notFound) return;
    if (type != FileSystemEntityType.directory ||
        await FileSystemEntity.type(
              directory.parent.path,
              followLinks: false,
            ) !=
            FileSystemEntityType.directory) {
      throw const FileSystemException(
        'Offline speech model directory is not a regular directory',
      );
    }
    final files = <File>[];
    for (final filename in _files.keys) {
      final file = File(p.join(directory.path, filename));
      final type = await FileSystemEntity.type(file.path, followLinks: false);
      if (type == FileSystemEntityType.notFound) continue;
      if (type != FileSystemEntityType.file) {
        throw const FileSystemException(
          'Offline speech model is not a regular file',
        );
      }
      files.add(file);
    }
    for (final file in files) {
      await file.delete();
    }
    if (await directory.list(followLinks: false).isEmpty) {
      await directory.delete();
    }
  }

  void cancelInstall() {
    final install = _install;
    if (install == null || install.isCompleted) return;
    install.complete();
    notifyListeners();
  }

  Future<void> _download(File file, Completer<void> cancel) async {
    final client = http.Client();
    const timeout = Duration(seconds: 30);
    try {
      final request = http.AbortableRequest(
        'GET',
        Uri.parse(_archiveUrl),
        abortTrigger: cancel.future,
      );
      final response = await client.send(request).timeout(timeout);
      if (response.statusCode != 200) {
        throw const HttpException('Offline speech model download failed');
      }
      final output = await file.open(mode: FileMode.write);
      var size = 0;
      try {
        await for (final chunk in response.stream.timeout(timeout)) {
          size += chunk.length;
          if (cancel.isCompleted) return;
          if (size > _archiveSize) {
            throw const FormatException('Model is too large');
          }
          await output.writeFrom(chunk);
          final value = size * 100 ~/ _archiveSize;
          if (value != _percent) {
            _percent = value;
            notifyListeners();
          }
        }
      } finally {
        await output.close();
      }
      if (size != _archiveSize ||
          (await sha256.bind(file.openRead()).first).toString() !=
              _archiveSha) {
        throw const FormatException('Model package integrity check failed');
      }
    } finally {
      client.close();
    }
  }

  static Future<OfflineSpeechModel?> _readModel(Directory directory) async {
    if (await FileSystemEntity.type(directory.path, followLinks: false) !=
        FileSystemEntityType.directory) {
      return null;
    }
    for (final file in _files.entries) {
      final modelFile = File(p.join(directory.path, file.key));
      if (await FileSystemEntity.type(modelFile.path, followLinks: false) !=
              FileSystemEntityType.file ||
          await modelFile.length() != file.value) {
        return null;
      }
    }
    return (
      model: p.join(directory.path, _modelFile),
      tokens: p.join(directory.path, _tokensFile),
    );
  }

  static Future<void> _unpackOffUi(String directory) =>
      Isolate.run(() => _unpack(directory));

  static void _unpack(String directory) {
    final compressed = File(p.join(directory, 'model.tar.bz2'));
    final tar = File(p.join(directory, 'model.tar'));
    final source = InputFileStream(compressed.path);
    final decoded = OutputFileStream(tar.path);
    try {
      if (!BZip2Decoder().decodeStream(source, decoded, verify: true)) {
        throw const FormatException('Invalid model archive');
      }
    } finally {
      source.closeSync();
      decoded.closeSync();
    }
    compressed.deleteSync();

    final input = InputFileStream(tar.path);
    try {
      final archive = TarDecoder().decodeStream(input);
      for (final file in _files.entries) {
        final archiveName = '$_release/${file.key}';
        final entry =
            archive.findFile(archiveName) ?? archive.findFile('./$archiveName');
        if (entry == null ||
            !entry.isFile ||
            entry.isSymbolicLink ||
            entry.size != file.value) {
          throw const FormatException('Unexpected files in the model archive');
        }
        final output = OutputFileStream(p.join(directory, file.key));
        try {
          entry.writeContent(output);
        } finally {
          output.closeSync();
        }
      }
    } finally {
      input.closeSync();
    }
    tar.deleteSync();
  }
}
