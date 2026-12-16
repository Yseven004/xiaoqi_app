import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:genkit/genkit.dart';
import 'package:path/path.dart' as p;

/// Stdio adapter to the pinned, unmodified @genkit-ai/middleware package.
/// Compression policy and history metadata are owned by that package.
class OfficialContextCompression {
  const OfficialContextCompression({required this.summarize});

  final Future<String> Function(String prompt, CancellationToken? cancel)
  summarize;

  // The pinned 0.12.0 bridge estimates at 3.5 UTF-16 code units per token,
  // shortens older tool results to 12000 characters above the threshold,
  // has a separate 400000 character safety cap, and no message count cap.
  // Only skip a proven no-op. Send metadata, media and compound tool parts
  // through the official sanitization, resolution and compaction machinery.
  static bool _isPassThrough(List<Message> messages, int maxInputTokens) {
    final loneRequest =
        messages.length == 1 && messages.single.role == Role.user;
    var remaining = maxInputTokens * 3;
    for (final message in messages) {
      final metadata = message.metadata;
      if (metadata != null &&
          (metadata.containsKey('contextCompression') ||
              metadata.containsKey('compressedHistory'))) {
        return false;
      }
      for (final part in message.content) {
        final value = part.toJson();
        final flags = value['metadata'];
        if (flags is Map && flags.containsKey('contextCompression')) {
          return false;
        }
        if (value['text'] case final String text) {
          remaining -= text.length;
        } else if (value['reasoning'] case final String reasoning) {
          remaining -= reasoning.length;
        } else if (value['toolRequest'] is Map) {
          remaining -= jsonEncode(value).length;
        } else if (value['toolResponse'] case final Map result
            when result['content'] == null) {
          final length = jsonEncode(value).length;
          if (length > 400000) return false;
          remaining -= length;
        } else {
          return false;
        }
        // There is no prior turn to summarize for one user message. The
        // model-specific guard separately enforces the actual context window.
        if (remaining < 0 && !loneRequest) return false;
      }
    }
    return true;
  }

  static Future<List<Message>> resolve(
    List<Message> messages, {
    CancellationToken? cancel,
  }) async {
    cancel?.throwIfCancelled();
    if (!messages.any(
      (m) =>
          m.metadata?['contextCompression'] != null ||
          m.metadata?['compressedHistory'] != null ||
          m.content.any((p) => p.metadata?['contextCompression'] != null),
    )) {
      return messages;
    }
    return (await _bridge(messages, cancel: cancel)).messages;
  }

  Future<({List<Message> history, List<Message> messages})> compress(
    List<Message> messages, {
    CancellationToken? cancel,
    int maxInputTokens = 80000,
    ({int keep, int maxMessages})? manual,
  }) => _bridge(
    messages,
    cancel: cancel,
    maxInputTokens: maxInputTokens,
    manual: manual,
    summarize: summarize,
  );

  static Future<({List<Message> history, List<Message> messages})> _bridge(
    List<Message> messages, {
    CancellationToken? cancel,
    int maxInputTokens = 80000,
    ({int keep, int maxMessages})? manual,
    Future<String> Function(String, CancellationToken?)? summarize,
  }) async {
    cancel?.throwIfCancelled();
    if (manual == null && _isPassThrough(messages, maxInputTokens)) {
      return (history: messages, messages: messages);
    }
    final script =
        Platform.environment['XIAOQI_CONTEXT_COMPRESSION_PATH'] ??
        p.join(Directory.current.path, 'context_compression', 'compress.mjs');
    final process = await Process.start(
      Platform.environment['XIAOQI_NODE_PATH'] ?? 'node',
      ['--max-old-space-size=192', script],
      includeParentEnvironment: false,
      environment: {
        'PATH': Platform.environment['PATH'] ?? '',
        if (Platform.environment['SystemRoot'] case final String root)
          'SystemRoot': root,
        'GENKIT_ENV': 'prod',
      },
    );
    final timeout = Timer(const Duration(minutes: 3), () => process.kill());
    final unsubscribe = cancel?.onCancel(process.kill);
    // Official middleware diagnostics may contain provider error details; they
    // do not belong in public events or the host's general logs.
    final errors = process.stderr.drain<void>();
    try {
      cancel?.throwIfCancelled();
      process.stdin.writeln(
        jsonEncode({
          'messages': messages.map((message) => message.toJson()).toList(),
          'maxInputTokens': maxInputTokens,
          if (summarize == null) 'resolveOnly': true,
          if (manual != null)
            'manual': {'keep': manual.keep, 'maxMessages': manual.maxMessages},
        }),
      );
      Map? result;
      await for (final line
          in process.stdout
              .transform(utf8.decoder)
              .transform(const LineSplitter())) {
        cancel?.throwIfCancelled();
        final value = jsonDecode(line) as Map;
        if (value['type'] == 'summarize') {
          if (summarize == null) throw StateError('只读操作不能生成摘要');
          try {
            final text = await summarize(value['prompt'] as String, cancel);
            cancel?.throwIfCancelled();
            process.stdin.writeln(jsonEncode({'text': text}));
          } on Object {
            cancel?.throwIfCancelled();
            process.stdin.writeln(jsonEncode({'error': true}));
          }
        } else if (value['type'] == 'result') {
          result = value;
        } else if (value['type'] == 'error') {
          throw StateError('官方上下文压缩组件运行失败，执行已停止。');
        }
      }
      final exitCode = await process.exitCode;
      await errors;
      cancel?.throwIfCancelled();
      if (exitCode != 0 || result == null) {
        throw StateError('官方上下文压缩组件未返回有效结果，执行已停止。');
      }
      // Automatic overflows may use the SDK's fallback truncation. A manual
      // action must never install a fallback when the summarizer failed.
      if (manual != null &&
          (result['stats']?['summarized'] != true ||
              result['stats']?['truncationNoticeInserted'] == true)) {
        throw StateError('未生成可用的上下文摘要');
      }
      List<Message> decode(Object? value) => (value as List)
          .map(
            (message) =>
                Message.fromJson(Map<String, dynamic>.from(message as Map)),
          )
          .toList();
      return (
        history: decode(result['history']),
        messages: decode(result['messages']),
      );
    } finally {
      unsubscribe?.call();
      timeout.cancel();
      process.kill();
    }
  }
}
