import 'dart:convert';

import 'mcp_tool_result.dart';
import 'store.dart';

class ScheduledArtifactException implements Exception {
  const ScheduledArtifactException(this.message);
  final String message;
}

/// Exists for one request only. An MCP content block and the corresponding
/// structured response can contain the same file. Send it to the device once.
class ScheduledArtifacts {
  ScheduledArtifacts(this.store, this.tenant);
  final CloudStore store;
  final String tenant;
  final files = <Map<String, dynamic>>[];
  static const maxBytes = 8 * 1024 * 1024;
  static const _tooLarge = ScheduledArtifactException(
    '本期附件超过 8 MB 或数量过多，请缩小查询范围后重试',
  );
  int _bytes = 0;
  ScheduledArtifactException? failure;

  void collect(List<int> bytes, Map<String, dynamic> metadata) {
    if (bytes.isEmpty) throw const ScheduledArtifactException('未收到有效的附件');
    if (files.any((f) => f['id'] == metadata['id'])) return;
    if (files.length >= 32 || (_bytes += bytes.length) > maxBytes) {
      throw _tooLarge;
    }
    files.add({...metadata, 'data': base64Encode(bytes)});
  }

  /// Some servers repeat structuredContent as serialized text for clients
  /// that do not understand structured output. Avoid passing binary fields
  /// from either representation into Genkit, even for a small thumbnail.
  Map<String, dynamic> normalize(Map<String, dynamic> result) {
    try {
      final blocks = <Map<String, dynamic>>[];
      final extracted = <Map<String, dynamic>>[];
      Object? clean(Object? value, [int depth = 0]) {
        if (depth > 48) throw const FormatException();
        if (value is List) return [for (final v in value) clean(v, depth + 1)];
        if (value is Map) {
          final mime =
              value['mimeType'] ?? value['media_type'] ?? value['mime_type'];
          final encoded =
              value['blob'] ??
              value['base64'] ??
              (mime is String ? value['data'] : null);
          if (encoded is String) {
            if (encoded.length > (maxBytes + 2) ~/ 3 * 4) throw _tooLarge;
            extracted.add({
              'type': 'resource',
              'resource': {
                'blob': encoded,
                if (mime is String) 'mimeType': mime,
              },
            });
            return '[本机附件]';
          }
          return {
            for (final e in value.entries) e.key: clean(e.value, depth + 1),
          };
        }
        if (value is String &&
            value.startsWith('data:') &&
            value.contains(';base64,')) {
          final i = value.indexOf(';base64,');
          return clean({
            'mimeType': value.substring(5, i),
            'blob': value.substring(i + 8),
          }, depth + 1);
        }
        return value;
      }

      String text(String value) {
        final trimmed = value.trimLeft();
        if (trimmed.startsWith('{') || trimmed.startsWith('[')) {
          Object? parsed;
          try {
            parsed = jsonDecode(trimmed);
          } on FormatException {
            return value;
          }
          final previous = extracted.length;
          final safe = clean(parsed);
          if (previous != extracted.length) return jsonEncode(safe);
        }
        return clean(value) as String;
      }

      final raw = result['content'] ?? result['contents'] ?? const [];
      if (raw is! List || raw.length > 256) throw _tooLarge;
      for (final item in raw.whereType<Map>()) {
        final block = Map<String, dynamic>.from(item);
        final resource = block['resource'] is Map
            ? Map<String, dynamic>.from(block['resource'])
            : block;
        final encoded = block['data'] ?? resource['blob'];
        if (encoded is String && encoded.length > (maxBytes + 2) ~/ 3 * 4)
          throw _tooLarge;
        if (resource['text'] case final String value)
          resource['text'] = text(value);
        if (!identical(resource, block)) block['resource'] = resource;
        if (block['type'] == 'resource_link') {
          // A link does not grant access to fetch its contents or expose signed URLs.
          blocks.add({'type': 'text', 'text': '[外部资源链接未下载]'});
        } else {
          blocks.add(block);
        }
      }
      final structured = clean(result['structuredContent']);
      return McpToolResultAdapter(store, tenant, 'local').normalize({
        'content': [...blocks, ...extracted],
        if (structured != null) 'structuredContent': structured,
      }, inlineArtifact: collect);
    } on ScheduledArtifactException catch (e) {
      failure = e;
      rethrow;
    } on FormatException {
      failure = const ScheduledArtifactException('附件格式无效，请检查连接器返回的文件');
      throw failure!;
    }
  }
}
