import 'dart:io';

import 'package:flutter/services.dart';

/// The only bytes that can leave this decoder are individual JPEGs.
class NoteVideoFrames {
  static const _channel = MethodChannel('pi/note_video_frames');

  static Future<int> duration(File file) async {
    final ms = await _channel.invokeMethod<int>('duration', {
      'path': file.path,
    });
    if (ms == null || ms <= 0) throw const FormatException('无法读取视频时长');
    return ms;
  }

  static Future<Uint8List> jpeg(File file, int ms) async {
    final data = await _channel.invokeMethod<Uint8List>('frame', {
      'path': file.path,
      'ms': ms,
    });
    if (data == null ||
        data.length < 4 ||
        data[0] != 0xff ||
        data[1] != 0xd8 ||
        data[data.length - 2] != 0xff ||
        data.last != 0xd9) {
      throw const FormatException('视频画面不可用');
    }
    return data;
  }

  static String label(int ms) {
    final seconds = ms ~/ 1000;
    String pad(int n) => n.toString().padLeft(2, '0');
    return '${pad(seconds ~/ 60)}:${pad(seconds % 60)}';
  }

  static ({String name, int? time}) parseQuery(String query) {
    final match = RegExp(r'(?:^|\s)(\d{1,5}):([0-5]\d)$').firstMatch(query);
    return match == null
        ? (name: query, time: null)
        : (
            name: query.substring(0, match.start).trim(),
            time: (int.parse(match[1]!) * 60 + int.parse(match[2]!)) * 1000,
          );
  }

  /// A paginated overview plus arbitrary mm:ss lookups via the existing query.
  static Iterable<int> times(int durationMs, int? requested) sync* {
    if (requested != null) {
      if (requested >= 0 && requested < durationMs) yield requested;
      return;
    }
    final last = (durationMs - 1) ~/ 1000;
    final count = (last ~/ 3 + 2).clamp(2, 12);
    if (last == 0) {
      yield 0;
      return;
    }
    for (var i = 0; i < count; i++) {
      yield (last * i / (count - 1)).round() * 1000;
    }
  }
}
