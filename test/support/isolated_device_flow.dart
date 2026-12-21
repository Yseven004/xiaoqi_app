import 'dart:async';
import 'dart:convert';
import 'dart:io';

const port = int.fromEnvironment('PI_FLOW_PORT', defaultValue: 3101);

class IsolatedDeviceFlow extends HttpOverrides {
  Future<Map> call(Map input, {bool proof = false}) async {
    final client = super.createHttpClient(null);
    try {
      final req = await client.postUrl(Uri.http('127.0.0.1:$port', '/api/runAction'));
      req.followRedirects = false;
      req.headers.contentType = ContentType.json;
      req.add(
        utf8.encode(
          jsonEncode({
            'key': proof ? '/flow/xiaoqi_note_proof' : '/flow/xiaoqi_agent_dev_test',
            'input': input,
          }),
        ),
      );
      final response = await req.close().timeout(const Duration(minutes: 5));
      final payload =
          jsonDecode(
                await utf8.decodeStream(response).timeout(Duration(seconds: proof ? 28 : 150)),
              )
              as Map;
      final r = payload['result'];
      if (r is! Map) {
        final error = payload['error'];
        final brief =
            (error is Map ? error['message'] : error)?.toString().split('\n').first ?? '';
        throw StateError(
          'Flow HTTP ${response.statusCode} ${payload.keys.join(',')} '
          '${brief.replaceAll(RegExp(r"[a-zA-Z0-9_.-]{22,}"), "…").split("Bearer").first.substring(0, brief.replaceAll(RegExp(r"[a-zA-Z0-9_.-]{22,}"), "…").split("Bearer").first.length.clamp(0, 180))}',
        );
      }
      return r
        ..remove('reasoning')
        ..['trace_id'] = payload['telemetry']?['traceId'];
    } finally {
      client.close(force: true);
    }
  }
}
