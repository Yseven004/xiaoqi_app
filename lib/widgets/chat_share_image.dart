import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:archive/archive.dart' show getCrc32;
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// The preview and the exported image share one layout, including offscreen
/// paragraphs. Only the rasterization is tiled, never the Markdown.
class ChatShareImage extends RepaintBoundary {
  const ChatShareImage({super.key, required super.child});

  @override
  RenderRepaintBoundary createRenderObject(BuildContext context) =>
      _ShareBoundary();

  static Future<Uint8List> capture(BuildContext context) async {
    final boundary = context.findRenderObject();
    if (boundary is! _ShareBoundary || !boundary.attached) {
      throw StateError('预览已关闭');
    }
    return boundary.capturePng();
  }
}

class _ShareBoundary extends RenderRepaintBoundary {
  Future<Uint8List> capturePng() async {
    final surface = layer! as OffsetLayer;
    final original = size;
    // Bound decoded size for gallery clients without scaling a long document
    // down to the height of a single GPU texture.
    final ratio = math.min(
      2.5,
      math.sqrt(40000000 / original.width / original.height),
    );
    final width = (original.width * ratio).ceil();
    final height = (original.height * ratio).ceil();
    if (height <= 4096) {
      final image = await toImage(pixelRatio: ratio);
      try {
        return (await image.toByteData(
          format: ui.ImageByteFormat.png,
        ))!.buffer.asUint8List();
      } finally {
        image.dispose();
      }
    }

    // PNG requires one continuous zlib stream, even across IDAT boundaries.
    final png = BytesBuilder(copy: false)
      ..add(const [137, 80, 78, 71, 13, 10, 26, 10]);
    void chunk(String name, List<int> payload) {
      final type = ascii.encode(name);
      final crc = getCrc32(payload, getCrc32(type));
      png
        ..add((ByteData(4)..setUint32(0, payload.length)).buffer.asUint8List())
        ..add(type)
        ..add(payload)
        ..add((ByteData(4)..setUint32(0, crc)).buffer.asUint8List());
    }

    final header = ByteData(13)
      ..setUint32(0, width)
      ..setUint32(4, height)
      ..setUint8(8, 8)
      ..setUint8(9, 6); // 8-bit RGBA
    chunk('IHDR', header.buffer.asUint8List());
    final encoder = ZLibEncoder(level: 3).startChunkedConversion(
      ByteConversionSink.withCallback((bytes) => chunk('IDAT', bytes)),
    );
    const band = 1024;
    final stride = width * 4;
    for (var y = 0; y < height; y += band) {
      if (!attached || layer != surface || size != original) {
        throw StateError('预览已变化，请重试');
      }
      final rows = math.min(band, height - y);
      // Each band starts on an integer *output* pixel. Rounding a logical
      // height per band would repeat or skip rows at fractional pixel ratios.
      final image = await surface.toImage(
        Rect.fromLTWH(0, y / ratio, original.width, rows / ratio),
        pixelRatio: ratio,
      );
      try {
        final data = await image.toByteData(
          format: ui.ImageByteFormat.rawStraightRgba,
        );
        if (data == null || image.width != width || image.height < rows) {
          throw StateError('图片生成失败');
        }
        final pixels = data.buffer.asUint8List(
          data.offsetInBytes,
          data.lengthInBytes,
        );
        final scanlines = Uint8List((stride + 1) * rows);
        for (var row = 0; row < rows; row++) {
          final offset = row * (stride + 1) + 1; // filter type 0
          scanlines.setRange(offset, offset + stride, pixels, row * stride);
        }
        encoder.add(scanlines);
      } finally {
        image.dispose();
      }
    }
    encoder.close();
    chunk('IEND', const []);
    return png.takeBytes();
  }
}
