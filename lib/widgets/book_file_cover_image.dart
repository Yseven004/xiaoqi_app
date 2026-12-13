import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../services/book_source_metadata.dart';

/// Shared by the material library and the sidebar, including the decoded cache.
ImageProvider bookFileCoverImage(String path, String format) => ResizeImage(
  _FileCoverImage(path, format),
  width: 270,
  height: 300,
  policy: ResizeImagePolicy.fit,
);

typedef _FileCoverKey = ({
  String path,
  String format,
  DateTime modified,
  int size,
});

/// Use Flutter's image cache for both the import preview and saved files.
/// A picker can reuse its temporary file name for a different document.
class _FileCoverImage extends ImageProvider<_FileCoverKey> {
  const _FileCoverImage(this.path, this.format);

  final String path;
  final String format;

  @override
  Future<_FileCoverKey> obtainKey(ImageConfiguration configuration) async {
    final stat = await File(path).stat();
    return (
      path: path,
      format: format,
      modified: stat.modified,
      size: stat.size,
    );
  }

  // A long list can contain many large EPUB archives. Open one at a time.
  static Future<void> _pending = Future.value();

  @override
  ImageStreamCompleter loadImage(
    _FileCoverKey key,
    ImageDecoderCallback decode,
  ) {
    final codec = _pending.then((_) async {
      final cover = await readBookFileCover(key.path, key.format, maxEdge: 360);
      if (cover == null) throw const FormatException('文件没有可用封面');
      return decode(await ui.ImmutableBuffer.fromUint8List(cover.bytes));
    });
    _pending = codec.then<void>((_) {}, onError: (Object _) {});
    return MultiFrameImageStreamCompleter(codec: codec, scale: 1);
  }
}
