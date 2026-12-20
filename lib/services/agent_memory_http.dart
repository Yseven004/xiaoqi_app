import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:pi_resources/memory.dart';
import 'agent_memory_store.dart';

const memoryProtocolVersion = memoryVersion;

/// One instance per user turn. Never store a recalled passage in a tool result.
class MemoryDeviceChannel {
  MemoryDeviceChannel(this.store, this.scope, this.text);
  final AgentMemoryStore store;
  final AgentMemoryScope scope;
  final String text;
  final _receipts = <String, Map>{};
  void bind(String ref, Map receipt) {
    if (receipt['revision'] == null) return;
    _receipts.removeWhere((_, old) => old['revision'] != receipt['revision']);
    _receipts[ref] = receipt;
  }

  bool owns(Map input) => _receipts.values.any(
    (receipt) =>
        receipt['revision'] == input['revision'] &&
        (receipt['matches'] as List? ?? []).whereType<Map>().any(
          (e) => e['ref'] == input['ref'],
        ),
  );

  Future<void> attach(http.Request request, Map data, bool fresh) async {
    request.followRedirects = false;
    request.headers['x-pi-memory-tools'] = memoryVersion;
    if (fresh) {
      if (await store.hasMatch(scope, text)) {
        request.headers['x-pi-memory-match'] = '1';
      }
      return;
    }
    final resume = data['resume'];
    final responses = resume is Map ? resume['respond'] : null;
    if (responses is! List || _receipts.isEmpty) return;
    final matches = <Map>[];
    for (final r in responses.whereType<Map>()) {
      final part = r['toolResponse'];
      if (part is! Map || part['name'] != 'recall_memory') continue;
      final receipt = _receipts[part['ref']];
      if (receipt == null ||
          jsonEncode(part['output']) != jsonEncode(receipt)) {
        continue;
      }
      matches.addAll((receipt['matches'] as List? ?? []).whereType<Map>());
    }
    if (matches.isEmpty) return;
    // Merge refs before reading the document. The three-excerpt limit applies
    // to the whole request even with several parallel recall calls.
    final excerpts = await store.excerpts(scope, text, {
      'revision': _receipts.values.first['revision'],
      'matches': matches,
    });
    if (excerpts.isNotEmpty) {
      request.headers['x-pi-memory'] = base64UrlEncode(
        utf8.encode(jsonEncode(excerpts)),
      );
    }
  }
}

/// Genkit uses the same header resolver for turns, snapshots and cancellation.
/// Attach the transient context only to the specific newly authored turn.
class AgentMemoryHttpClient extends http.BaseClient {
  AgentMemoryHttpClient(
    this.inner,
    this.turnUrl,
    this.messageId,
    this.recall,
    this.checkAccount, {
    this.channel,
    this.supportsTools,
  });
  final MemoryDeviceChannel? channel;
  final bool Function()? supportsTools;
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
      final fresh = turn is Map && turn['user_message_id'] == messageId;
      if (data is Map &&
          (fresh || data['resume'] != null) &&
          supportsTools?.call() == true) {
        try {
          await channel?.attach(request, data, fresh);
        } on Object {
          checkAccount();
          request.headers.remove('x-pi-memory-match');
          request.headers.remove('x-pi-memory');
        }
      }
      if (fresh) {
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
