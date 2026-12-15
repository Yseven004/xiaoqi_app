import 'dart:convert';
import 'dart:io';

import 'package:genkit/genkit.dart';

import 'capability_review.dart';
import 'mcp_connection_service.dart';

/// Data transformation runs in the offline worker. Only this host adapter
/// can perform the exact request which was shown in the approval dialog.
final class PersonalApi {
  const PersonalApi._(this.url, this.method, this.auth);
  final Uri url;
  final String method, auth;

  static PersonalApi parse(Object? raw) {
    if (raw is! Map ||
        raw.length != 3 ||
        !const {
          'GET',
          'POST',
          'PUT',
          'PATCH',
          'DELETE',
        }.contains(raw['method']) ||
        !const {'oauth', 'none'}.contains(raw['auth']) ||
        raw['url'] is! String) {
      throw const FormatException('请明确 HTTPS 接口、请求方式和登录方式');
    }
    final address = raw['url'] as String;
    CapabilityReview.checkCredentials(address);
    final uri = McpConnectionService.parseRemoteUrl(address);
    if (address.length > 320 ||
        address != uri.toString() ||
        !RegExp(
          r'^(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,63}$',
        ).hasMatch(uri.host) ||
        !RegExp(r'^[/a-zA-Z0-9._~-]*$').hasMatch(uri.path) ||
        uri.path.contains('//') ||
        uri.pathSegments.any((s) => s == '.' || s == '..' || s.length > 80) ||
        _secret.hasMatch(uri.path)) {
      throw const FormatException('仅支持固定的公开 HTTPS 接口，不能包含凭据、查询参数或重定向');
    }
    return PersonalApi._(uri, raw['method'], raw['auth']);
  }

  Map<String, String> toJson() => {
    'url': url.toString(),
    'method': method,
    'auth': auth,
  };

  static final _secret = RegExp(
    r'(?:(?:^|[^a-z0-9])(?:authorization|proxy-authorization|cookie|set-cookie|password|passwd|access[_-]?token|refresh[_-]?token|id[_-]?token|api[_-]?key|client[_-]?secret|private[_-]?key|token|secret)(?:$|[^a-z0-9]))|bearer\s+\S+|-----BEGIN [A-Z ]*PRIVATE KEY-----|(?:gh[pousr]_|github_pat_|sk-(?:proj-)?)[a-zA-Z0-9_-]{24,}',
    caseSensitive: false,
  );
  static final _unsafeValue = RegExp(
    r'[\u0000-\u0008\u000b\u000c\u000e-\u001f\u007f\u200b-\u200f\u202a-\u202e\u2066-\u2069\ufeff]|\bbearer\s+\S+',
    caseSensitive: false,
  );

  static void checkData(Object? value, {String? bearerToken}) {
    _checkFields(value);
    CapabilityReview.checkCredentials(value, bearerToken: bearerToken);
  }

  // Standard public OAuth metadata names describe capabilities and URLs.
  // Values are still recursively checked, including real bearer echoes.
  static const _metadataKeys = {
    'authorization_servers',
    'authorization_endpoint',
    'token_endpoint',
    'token_endpoint_auth_methods_supported',
    'token_endpoint_auth_signing_alg_values_supported',
    'token_type',
  };

  static void _checkFields(Object? value, [int depth = 0]) {
    if (depth > 12) throw const FormatException('接口数据层级过多');
    if (value is Map) {
      for (final e in value.entries) {
        if (e.key is! String ||
            (!_metadataKeys.contains(e.key) && _secret.hasMatch(e.key))) {
          throw const FormatException('请使用网页登录，接口数据不能包含凭据');
        }
        _checkFields(e.key, depth + 1);
        _checkFields(e.value, depth + 1);
      }
    } else if (value is List) {
      for (final item in value) {
        _checkFields(item, depth + 1);
      }
    } else if (value is String && _unsafeValue.hasMatch(value)) {
      throw const FormatException('请移除不可见字符或敏感信息');
    }
  }

  PersonalRequest prepare(Object? output) {
    if (output is! Map<String, dynamic>) {
      throw const FormatException('联网工具必须生成 JSON 对象，不能自行发送请求');
    }
    checkData(output);
    final fields = _ordered(output) as Map<String, dynamic>;
    final body = jsonEncode(fields);
    // Older supported clients display at most 1,000 characters per line.
    if (body.length > 880) throw const FormatException('请求太长，无法完整预览，请缩短本次内容');
    var target = url;
    if (method == 'GET' && fields.isNotEmpty) {
      if (fields.values.any((v) => v is! String && v is! num && v is! bool)) {
        throw const FormatException('查询参数只接受文字、数字或布尔值');
      }
      target = url.replace(
        queryParameters: {
          for (final e in fields.entries) e.key: e.value.toString(),
        },
      );
    }
    return PersonalRequest._(this, target, body);
  }

  static Object? _ordered(Object? input) {
    if (input is Map) {
      final keys = input.keys.cast<String>().toList()..sort();
      return <String, dynamic>{
        for (final key in keys) key: _ordered(input[key]),
      };
    }
    if (input is List) return input.map(_ordered).toList();
    return input;
  }
}

typedef PersonalSend =
    Future<Map<String, dynamic>> Function(
      PersonalRequest request,
      String? access,
      CancellationToken token,
      void Function() check,
    );

final class PersonalRequest {
  const PersonalRequest._(this.api, this.target, this.body);
  final PersonalApi api;
  final Uri target;
  final String body;

  String get preview => api.method == 'GET'
      ? '将使用以下参数查询。请检查发送给网站的内容。\n$body'
      : '确认后将向该网站提交以下内容，可能会修改对方的数据。\n$body';

  static Object? decodeResponse(String raw, {String? bearerToken}) {
    // Check the original wire text too, before parsing collapses duplicate keys.
    CapabilityReview.checkCredentials(
      raw,
      bearerToken: bearerToken,
      onlyCurrentToken: true,
    );
    final Object? result;
    try {
      result = raw.trim().isEmpty ? null : jsonDecode(raw);
    } on FormatException {
      throw const FormatException('响应格式无效');
    }
    PersonalApi.checkData(result, bearerToken: bearerToken);
    return result;
  }

  static Future<Map<String, dynamic>> send(
    PersonalRequest request,
    String? access,
    CancellationToken token,
    void Function() check,
  ) async {
    if ((request.api.auth == 'oauth') !=
        (access != null && access.isNotEmpty)) {
      throw StateError('登录状态不匹配，请重新确认');
    }
    token.throwIfCancelled();
    check();
    CapabilityReview.checkCredentials(
      [request.target.toString(), request.body],
      bearerToken: access,
      onlyCurrentToken: true,
    );
    final client = McpConnectionService.publicClient(request.api.url);
    final cancel = token.onCancel(() => client.close(force: true));
    try {
      final req = await client
          .openUrl(request.api.method, request.target)
          .timeout(const Duration(seconds: 12));
      req.followRedirects = false;
      req.headers.set(HttpHeaders.acceptHeader, 'application/json');
      if (access != null)
        req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $access');
      check();
      token.throwIfCancelled();
      if (request.api.method != 'GET') {
        final bytes = utf8.encode(request.body);
        req.headers.contentType = ContentType.json;
        req.contentLength = bytes.length;
        req.add(bytes);
      }
      final res = await req.close().timeout(const Duration(seconds: 20));
      if (res.statusCode == 401 || res.statusCode == 403) {
        return {
          'ok': false,
          'status': 'authorization_required',
          'http_status': res.statusCode,
        };
      }
      if (res.statusCode < 200 || res.statusCode >= 300) {
        throw StateError('服务没有提供成功回执');
      }
      final bytes = <int>[];
      await res
          .forEach((chunk) {
            if (bytes.length + chunk.length > 16000)
              throw const FormatException('响应过大');
            bytes.addAll(chunk);
          })
          .timeout(const Duration(seconds: 10));
      final result = decodeResponse(utf8.decode(bytes), bearerToken: access);
      // Persist the acknowledgement for replay without crediting a completed
      // task when the provider rejected the action or merely queued it.
      final rejected =
          result is Map &&
          (result['ok'] == false || result['success'] == false);
      if (rejected || res.statusCode == HttpStatus.accepted) {
        return {
          'ok': false,
          'status': rejected ? 'rejected' : 'accepted',
          'message': rejected
              ? '网站未确认成功，请先核对返回信息。'
              : '网站已受理，尚未确认完成。请查询进度，不要重复提交。',
          'http_status': res.statusCode,
          'response': result,
        };
      }
      return {'ok': true, 'http_status': res.statusCode, 'response': result};
    } on Object {
      token.throwIfCancelled();
      throw StateError('未取得可用回执，请先核对网站记录，不能直接重发');
    } finally {
      cancel();
      client.close(force: true);
    }
  }
}
