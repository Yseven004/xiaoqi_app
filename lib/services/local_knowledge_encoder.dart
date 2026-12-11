import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/services.dart';

/// Quantized static embeddings derived from MinishLab's multilingual potion model.
class LocalKnowledgeEncoder {
  LocalKnowledgeEncoder._(this._bytes, this._offsets, this.dimension);

  static const version = 'potion-73908c3-zh-en-q8-v1';
  static Future<LocalKnowledgeEncoder>? _instance;
  static Future<LocalKnowledgeEncoder> load() => _instance ??= _loadAsset();

  static Future<LocalKnowledgeEncoder> _loadAsset() async {
    try {
      return fromBytes(await rootBundle.load('assets/potion_zh_en_v1.bin'));
    } catch (_) {
      _instance = null;
      rethrow;
    }
  }

  final ByteData _bytes;
  final Map<String, int> _offsets;
  final int dimension;
  static final _words = RegExp(
    r'[\u3400-\u9fff]+|[a-z0-9]+',
    caseSensitive: false,
  );

  static LocalKnowledgeEncoder fromBytes(ByteData bytes) {
    final view = Uint8List.sublistView(bytes);
    if (ascii.decode(view.sublist(0, 4)) != 'PQV1') {
      throw const FormatException('本机检索模型格式无效');
    }
    final dim = bytes.getUint16(4, Endian.little);
    final count = bytes.getUint32(6, Endian.little);
    final offsets = <String, int>{};
    var offset = 10;
    for (var i = 0; i < count; i++) {
      final size = bytes.getUint8(offset++);
      final token = utf8.decode(
        Uint8List.sublistView(view, offset, offset + size),
      );
      offset += size;
      offsets[token] = offset;
      offset += 4 + dim;
    }
    if (offset != bytes.lengthInBytes) {
      throw const FormatException('本机检索模型长度无效');
    }
    return LocalKnowledgeEncoder._(bytes, offsets, dim);
  }

  Float32List encode(String text) {
    final sum = Float32List(dimension);
    void add(int offset) {
      final scale = _bytes.getFloat32(offset, Endian.little);
      for (var j = 0; j < dimension; j++) {
        sum[j] += scale * _bytes.getInt8(offset + 4 + j);
      }
    }

    for (final match in _words.allMatches(text.toLowerCase())) {
      final word = match.group(0)!;
      if (word.codeUnitAt(0) < 0x3400) {
        final offset = _offsets[word];
        if (offset != null) add(offset);
        continue;
      }
      for (var start = 0; start < word.length;) {
        var end = math.min(word.length, start + 12);
        while (end > start) {
          final offset = _offsets[word.substring(start, end)];
          if (offset != null) {
            add(offset);
            break;
          }
          end--;
        }
        start = math.max(start + 1, end);
      }
    }
    final norm = math.sqrt(dot(sum, sum));
    if (norm > 0) {
      for (var j = 0; j < dimension; j++) {
        sum[j] /= norm;
      }
    }
    return sum;
  }

  static double dot(Float32List a, Float32List b) {
    var value = 0.0;
    for (var i = 0; i < a.length; i++) {
      value += a[i] * b[i];
    }
    return value;
  }

  static Set<String> terms(String value) {
    final terms = <String>{};
    for (final match in _words.allMatches(value.toLowerCase())) {
      final text = match.group(0)!;
      if (text.codeUnitAt(0) < 0x3400 || text.length == 1) {
        terms.add(text);
      } else {
        for (var i = 0; i < text.length - 1; i++) {
          terms.add(text.substring(i, i + 2));
        }
      }
    }
    return terms;
  }
}

class KnowledgeQuery {
  KnowledgeQuery(LocalKnowledgeEncoder model, this.query)
    : vector = model.encode(query),
      terms = LocalKnowledgeEncoder.terms(query);
  final String query;
  final Set<String> terms;
  final Float32List vector;

  double? score(String text, Float32List embedding) {
    if (terms.isEmpty) return null;
    final tokens = LocalKnowledgeEncoder.terms(text);
    final overlap = terms.where(tokens.contains).length / terms.length;
    final cosine = LocalKnowledgeEncoder.dot(vector, embedding);
    final phrase = text.toLowerCase().contains(query.trim().toLowerCase());
    if (!phrase && cosine < 0.40 && (overlap < 0.40 || cosine < 0.12)) {
      return null;
    }
    return 0.74 * cosine + 0.26 * overlap + (phrase ? 0.08 : 0);
  }
}
