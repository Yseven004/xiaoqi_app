import 'dart:convert';

import 'package:http/http.dart' as http;

/// Genkit uses the same header resolver for turns, snapshots and cancellation.
/// Attach the transient context only to the specific newly authored turn.
class AgentMemoryHttpClient extends http.BaseClient {
  AgentMemoryHttpClient(
    this.inner,
    this.turnUrl,
    this.messageId,
    this.recall,
    this.checkAccount,
  );
  final http.Client inner;
  final Uri turnUrl;
  final String messageId;
  final Future<List<String>> Function() recall;
  final void Function() checkAccount;
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    checkAccount();
    if (request is http.Request &&
        request.method == 'POST' &&
        request.url.origin == turnUrl.origin &&
        request.url.path == turnUrl.path) {
      final envelope = jsonDecode(request.body);
      final data = envelope is Map ? envelope['data'] : null;
      final message = data is Map && data['resume'] == null
          ? data['message']
          : null;
      final meta = message is Map && message['role'] == 'user'
          ? message['metadata']
          : null;
      final turn = meta is Map ? meta['xiaoqi_agent_turn'] : null;
      if (turn is Map && turn['user_message_id'] == messageId) {
        final items = await recall();
        if (items.isNotEmpty) {
          request.followRedirects = false;
          request.headers['x-pi-memory'] = base64UrlEncode(
            utf8.encode(jsonEncode(items)),
          );
        }
      }
    }
    checkAccount();
    return inner.send(request);
  }
}
