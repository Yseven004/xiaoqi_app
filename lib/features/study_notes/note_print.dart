import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Only the export is flattened. Reuse the exact text layout, diagrams,
/// table cells and user pen layer. Never include editor or selection controls.
class NotePrintBoundary extends RepaintBoundary {
  const NotePrintBoundary({super.key, required super.child});

  @override
  NotePrintSurface createRenderObject(BuildContext context) => NotePrintSurface();
}

class NotePrintSurface extends RenderRepaintBoundary {
  Future<ui.Image> renderStrip(Rect bounds, double ratio) {
    final backing = layer;
    if (!attached || backing is! OffsetLayer) throw StateError('笔记已关闭');
    return backing.toImage(bounds, pixelRatio: ratio);
  }

  /// Ask a small raster where the ink is, instead of guessing line heights
  /// across different fonts, inline media and display scales.
  Future<({double cut, bool blank})> _break(Rect region, Iterable<Rect> figures) async {
    final preview = await renderStrip(region, math.min(1, 540 / region.width));
    try {
      final rgba = await preview.toByteData();
      if (rgba == null) throw StateError('无法读取页面');
      final data = rgba.buffer.asUint8List(rgba.offsetInBytes, rgba.lengthInBytes);
      final scale = region.height / preview.height;
      final counts = List<int>.filled(preview.height, 0);
      for (int y = 0; y < preview.height; y++) {
        int score = 0;
        for (int x = 0, p = y * preview.width * 4; x < preview.width; x++, p += 4) {
          // Pale page guides alone have no content. A blue or red stroke
          // can have one very bright channel, so check all three.
          if (data[p + 3] > 80 && (data[p] < 202 || data[p + 1] < 202 || data[p + 2] < 202)) {
            score++;
          }
        }
        counts[y] = score;
      }
      if (region.bottom >= size.height) {
        return (cut: region.bottom, blank: counts.every((n) => n == 0));
      }
      double cut = region.bottom;
      var best = double.infinity;
      for (var i = counts.length - 3; i > counts.length * .55; i--) {
        final at = region.top + scale * i;
        if (figures.any(
          (f) => f.height < region.height * .96 && at > f.top - 3 && at < f.bottom + 3,
        )) {
          continue;
        }
        final cost =
            2 * counts[i] +
            counts[i - 1] +
            counts[i + 1] +
            (counts[i - 2] + counts[i + 2]) * .25 +
            (counts.length - i) / counts.length * 4;
        if (cost < best) {
          cut = at;
          best = cost;
        }
      }
      // A figure occupying most of the bottom of a page is kept intact.
      for (final f in figures) {
        if (f.height < region.height * .96 &&
            f.top > region.top + region.height * .1 &&
            cut > f.top &&
            cut < f.bottom) {
          cut = f.top - 2;
        }
      }
      return (cut: cut, blank: false);
    } finally {
      preview.dispose();
    }
  }

  Stream<Uint8List> pages({
    required double heightPerWidth,
    required List<Rect> figures,
    required bool Function() current,
  }) async* {
    final initial = size;
    final span = initial.width * heightPerWidth;
    if (span < 60 || !span.isFinite || !initial.height.isFinite) throw StateError('页面大小无效');
    var top = 0.0;
    while (top < initial.height - .01) {
      if (!current() || !attached || size != initial) throw StateError('请在页面稳定后重新导出');
      final bottom = math.min(top + span, initial.height);
      final region = Rect.fromLTRB(0, top, initial.width, bottom);
      final slice = await _break(region, figures);
      if (top > 0 && slice.blank) break;
      if (slice.cut <= top) throw StateError('无法计算分页');
      final image = await renderStrip(
        Rect.fromLTRB(0, top, initial.width, slice.cut),
        (1560 / initial.width).clamp(1.0, 3.0),
      );
      try {
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        if (bytes == null) throw StateError('页面导出失败');
        yield bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes);
      } finally {
        image.dispose();
      }
      top = slice.cut;
    }
    if (!current() || !attached || size != initial) throw StateError('笔记已变化，请重新导出');
  }
}
