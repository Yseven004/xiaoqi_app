import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import 'store.dart';
import 'turn_contract.dart';

typedef ArtifactRecorder = Future<void> Function(Map<String, dynamic> artifact);

class ImageProviderException extends HttpException {
  ImageProviderException({
    required this.httpStatus,
    required this.providerMessage,
    this.providerCode,
    this.requestId,
    required this.category,
    required this.retryable,
  }) : safeMessage = _safeMessage(providerMessage),
       super(
         '生图服务返回错误 (${httpStatus ?? 'unknown'})'
         '${providerCode == null ? '' : ': $providerCode'}'
         '${requestId == null ? '' : ' (request_id: $requestId)'}',
       );

  final int? httpStatus;
  final String? providerCode;
  final String? requestId;
  final String? providerMessage;
  final String category;
  final bool retryable;
  final String safeMessage;

  static String _safeMessage(String? value) {
    final normalized = value?.replaceAll(RegExp(r'\s+'), ' ').trim() ?? '';
    if (normalized.isEmpty) return '图片供应商拒绝了本次请求。';
    return normalized.length <= 240
        ? normalized
        : '${normalized.substring(0, 240)}…';
  }
}

/// Calls Ark once per image request and stores returned bytes in the protected
/// task object store. Timeouts are deliberately not retried because billing may
/// have succeeded even when the response was lost.
class ImageService {
  ImageService(
    this.store, {
    http.Client? client,
    String? apiKey,
    String? apiUrl,
    String? model,
    Duration apiTimeout = const Duration(minutes: 3),
    int maxAttempts = 3,
    Duration retryBaseDelay = const Duration(milliseconds: 250),
  }) : _client = client ?? http.Client(),
       _apiKey = apiKey,
       _apiUrl = apiUrl,
       _model = model,
       _apiTimeout = apiTimeout,
       _maxAttempts = maxAttempts.clamp(1, 3).toInt(),
       _retryBaseDelay = retryBaseDelay;

  final CloudStore store;
  final http.Client _client;
  final String? _apiKey;
  final String? _apiUrl;
  final String? _model;
  final Duration _apiTimeout;
  final int _maxAttempts;
  final Duration _retryBaseDelay;

  bool get isConfigured =>
      (_apiKey ?? Platform.environment['ARK_API_KEY'] ?? '').isNotEmpty;

  String get modelId =>
      _model ??
      Platform.environment['ARK_IMAGE_MODEL'] ??
      'doubao-seedream-5-0-260128';

  Future<Map<String, dynamic>> generate({
    required String taskId,
    required String prompt,
    String? imageUrl,
    int count = 1,
    String? size,
    String? tenantId,
    String? idempotencyKey,
    ArtifactRecorder? recordArtifact,
  }) => _generate(
    taskId: taskId,
    prompt: prompt,
    imageUrl: imageUrl,
    count: count,
    size: size,
    tenantId: tenantId,
    idempotencyKey: idempotencyKey,
    recordArtifact: recordArtifact,
  );

  /// A user-authorized scheduled image has no cloud task, retry journal,
  /// downloadable URL or persisted artifact. Its caller owns the due claim.
  Future<void> generateForDevice({
    required String prompt,
    required void Function(List<int>, Map<String, dynamic>) receive,
  }) async {
    await _generate(taskId: 'local', prompt: prompt, inlineArtifact: receive);
  }

  Future<Map<String, dynamic>> _generate({
    required String taskId,
    required String prompt,
    String? imageUrl,
    int count = 1,
    String? size,
    String? tenantId,
    String? idempotencyKey,
    ArtifactRecorder? recordArtifact,
    void Function(List<int>, Map<String, dynamic>)? inlineArtifact,
  }) async {
    final apiKey = _apiKey ?? Platform.environment['ARK_API_KEY'] ?? '';
    if (apiKey.isEmpty) throw StateError('服务器未配置 ARK_API_KEY');
    if (prompt.trim().isEmpty || prompt.length > 12000) {
      throw const FormatException('图片提示词不能为空且不能超过 12000 个字符');
    }
    final imageCount = count.clamp(1, 4);
    final initialTask = inlineArtifact == null && recordArtifact == null
        ? store.get('task/${tenantId ?? 'personal'}/$taskId')?.value
        : null;
    final submittedSequence =
        (initialTask?['turn_scope']?['steering_sequence'] as num?)?.toInt() ??
        0;
    final model =
        _model ??
        Platform.environment['ARK_IMAGE_MODEL'] ??
        'doubao-seedream-5-0-260128';
    final body = <String, dynamic>{
      'model': model,
      'prompt': prompt,
      'size': _normalizeSize(size),
      'response_format': 'url',
      'watermark': false,
      if (imageCount > 1) 'sequential_image_generation': 'auto',
      if (imageCount > 1)
        'sequential_image_generation_options': {'max_images': imageCount},
      if (imageUrl != null && imageUrl.isNotEmpty) 'image': imageUrl,
    };
    final attemptKey = idempotencyKey?.trim();
    if (attemptKey != null && attemptKey.isNotEmpty) {
      final previous = _readImageAttempt(
        tenantId ?? 'personal',
        taskId,
        attemptKey,
      );
      final previousStatus = previous?['status']?.toString();
      final previousResult = previous?['result'];
      if (previousStatus == 'completed' && previousResult is Map) {
        return Map<String, dynamic>.from(previousResult);
      }
      if (previousStatus == 'started' &&
          _isRecentAttempt(previous?['started_at'])) {
        throw ImageProviderException(
          httpStatus: null,
          providerMessage: '同一图片请求仍在处理中，请稍后查看任务结果。',
          category: 'image_attempt_in_progress',
          retryable: false,
        );
      }
      _writeImageAttempt(tenantId ?? 'personal', taskId, attemptKey, {
        'status': 'started',
        'started_at': _nowSeconds(),
      });
    }
    final attempts = _maxAttempts;
    late http.Response response;
    for (var attempt = 1; attempt <= attempts; attempt++) {
      try {
        response = await _client
            .post(
              Uri.parse(
                _apiUrl ??
                    Platform.environment['ARK_IMAGE_API_URL'] ??
                    'https://ark.cn-beijing.volces.com/api/v3/images/generations',
              ),
              headers: {
                HttpHeaders.authorizationHeader: 'Bearer $apiKey',
                HttpHeaders.contentTypeHeader: 'application/json',
              },
              body: jsonEncode(body),
            )
            .timeout(_apiTimeout);
      } on TimeoutException {
        throw TimeoutException('Seedream 图片生成请求超时');
      } on SocketException catch (error) {
        throw HttpException('Seedream 图片生成网络连接失败：${error.message}');
      } on http.ClientException catch (error) {
        throw HttpException('Seedream 图片生成请求失败：${error.message}');
      }
      if (response.statusCode >= 200 && response.statusCode < 300) break;
      final providerError = _providerError(response.statusCode, response.body);
      if (!providerError.retryable || attempt == attempts) {
        if (attemptKey != null && attemptKey.isNotEmpty) {
          _writeImageAttempt(tenantId ?? 'personal', taskId, attemptKey, {
            'status': 'failed',
            'failed_at': _nowSeconds(),
            'category': providerError.category,
          });
        }
        throw providerError;
      }
      await Future<void>.delayed(_retryBaseDelay * attempt);
    }
    final payload = jsonDecode(response.body);
    final entries = payload is Map && payload['data'] is List
        ? (payload['data'] as List).whereType<Map>().toList()
        : const <Map>[];
    if (entries.isEmpty) throw const FormatException('生图服务没有返回图片');
    final artifacts = <Map<String, dynamic>>[];
    for (final entry in entries.take(imageCount)) {
      final imageBytes = await _imageBytes(entry);
      final id =
          'img-${DateTime.now().microsecondsSinceEpoch}-${Random.secure().nextInt(1 << 32).toRadixString(16)}';
      final key =
          'tenants/${tenantId ?? 'personal'}/tasks/$taskId/artifacts/$id';
      final artifact = <String, dynamic>{
        'id': id,
        'name': 'xiaoqi-image-$id.${imageBytes.extension}',
        'media_type': imageBytes.mediaType,
        'size': imageBytes.bytes.length,
        'sha256': sha256.convert(imageBytes.bytes).toString(),
      };
      if (inlineArtifact != null) {
        inlineArtifact(imageBytes.bytes, artifact);
      } else {
        store.putTaskBlob(key, imageBytes.bytes);
        artifact['object_key'] = key;
        if (recordArtifact != null) {
          await recordArtifact(artifact);
        } else {
          _recordOnTask(
            tenantId ?? 'personal',
            taskId,
            artifact,
            submittedSequence,
          );
        }
      }
      artifacts.add(artifact);
    }
    final result = <String, dynamic>{
      'ok': true,
      'count': artifacts.length,
      'artifacts': [for (final item in artifacts) _publicArtifact(item)],
    };
    if (attemptKey != null && attemptKey.isNotEmpty) {
      _writeImageAttempt(tenantId ?? 'personal', taskId, attemptKey, {
        'status': 'completed',
        'completed_at': _nowSeconds(),
        'result': result,
      });
    }
    return result;
  }

  Map<String, dynamic>? _readImageAttempt(
    String tenantId,
    String taskId,
    String attemptKey,
  ) {
    final value = store.get('task/$tenantId/$taskId')?.value;
    final attempts = value?['image_attempts'];
    if (attempts is! Map) return null;
    final attempt = attempts[attemptKey];
    return attempt is Map ? Map<String, dynamic>.from(attempt) : null;
  }

  void _writeImageAttempt(
    String tenantId,
    String taskId,
    String attemptKey,
    Map<String, dynamic> update,
  ) {
    final key = 'task/$tenantId/$taskId';
    for (var attempt = 0; attempt < 8; attempt++) {
      final current = store.get(key);
      if (current == null) return;
      final value = current.value;
      final attempts = <String, dynamic>{
        if (value['image_attempts'] is Map)
          ...Map<String, dynamic>.from(value['image_attempts'] as Map),
      };
      attempts[attemptKey] = update;
      try {
        store.put(key, {
          ...value,
          'image_attempts': attempts,
        }, current.revision);
        return;
      } on RevisionConflict {
        continue;
      }
    }
  }

  static int _nowSeconds() => DateTime.now().millisecondsSinceEpoch ~/ 1000;

  static bool _isRecentAttempt(Object? startedAt) {
    final seconds = startedAt is num ? startedAt.toInt() : 0;
    return seconds > 0 && _nowSeconds() - seconds < 15 * 60;
  }

  Future<_ImageData> _imageBytes(Map entry) async {
    final base64Data = entry['b64_json'];
    if (base64Data is String && base64Data.isNotEmpty) {
      return _ImageData(base64Decode(base64Data), 'image/png', 'png');
    }
    final url = entry['url']?.toString();
    if (url == null || url.isEmpty) throw const FormatException('生图结果地址缺失');
    final parsed = Uri.parse(url);
    if (parsed.scheme != 'https') throw const FormatException('生图结果必须使用 HTTPS');
    late final http.Response response;
    try {
      response = await _client.get(parsed).timeout(const Duration(seconds: 45));
    } on TimeoutException {
      throw TimeoutException('Seedream 生图结果下载超时');
    } on SocketException catch (error) {
      throw HttpException('Seedream 生图结果下载网络失败：${error.message}');
    }
    if (response.statusCode < 200 ||
        response.statusCode >= 300 ||
        response.bodyBytes.isEmpty) {
      throw HttpException('无法下载生图结果 (${response.statusCode})');
    }
    final type =
        response.headers['content-type']?.split(';').first.toLowerCase() ?? '';
    final mediaType =
        const {'image/png', 'image/jpeg', 'image/webp'}.contains(type)
        ? type
        : 'image/png';
    final extension = switch (mediaType) {
      'image/jpeg' => 'jpg',
      'image/webp' => 'webp',
      _ => 'png',
    };
    return _ImageData(response.bodyBytes, mediaType, extension);
  }

  static String _normalizeSize(String? requested) {
    const allowed = {'2k', '3k', '4k'};
    final normalized = requested?.trim().toLowerCase();
    return allowed.contains(normalized) ? normalized! : '2k';
  }

  static ImageProviderException _providerError(int status, String body) {
    final details = _providerErrorDetails(body);
    final code = details['code']?.toString();
    final message = details['message']?.toString();
    final requestId = details['request_id']?.toString();
    final normalized = '${code ?? ''} ${message ?? ''}'.toLowerCase();
    final policy =
        normalized.contains('sensitive') ||
        normalized.contains('copyright') ||
        normalized.contains('policy');
    return ImageProviderException(
      httpStatus: status,
      providerCode: code,
      requestId: requestId,
      providerMessage: message,
      category: policy ? 'image_policy_blocked' : 'image_provider_error',
      retryable: status == 429 || status >= 500,
    );
  }

  static Map<String, Object?> _providerErrorDetails(String body) {
    try {
      final payload = jsonDecode(body);
      if (payload is! Map) return const {};
      final error = payload['error'];
      final map = error is Map ? error : payload;
      final message = map['message'] ?? map['detail'] ?? payload['message'];
      final code = map['code'] ?? map['type'] ?? payload['code'];
      final rawRequestId = map['request_id'] ?? payload['request_id'];
      final requestId =
          rawRequestId?.toString() ??
          RegExp(
            r'Request id:\s*([A-Za-z0-9_-]+)',
            caseSensitive: false,
          ).firstMatch(body)?.group(1);
      return {
        if (message != null) 'message': message.toString(),
        if (code != null) 'code': code.toString(),
        if (requestId != null && requestId.isNotEmpty) 'request_id': requestId,
      };
    } on FormatException {
      return const {};
    }
  }

  static Map<String, dynamic> _publicArtifact(Map<String, dynamic> item) => {
    if (item['display_as_link'] == true) 'display_as_link': true,
    if (item['image_offset'] case final int offset) 'image_offset': offset,
    for (final key in const ['id', 'name', 'media_type', 'size', 'sha256'])
      key: item[key],
  };

  void _recordOnTask(
    String tenantId,
    String taskId,
    Map<String, dynamic> artifact,
    int submittedSequence,
  ) {
    final key = 'task/$tenantId/$taskId';
    for (var attempt = 0; attempt < 8; attempt++) {
      final current = store.get(key);
      if (current == null) return;
      final value = current.value;
      // Keep the original file when the provider cannot cancel an accepted
      // request, but respect a later instruction to stop showing pictures.
      if ((value['steering_instructions'] as List? ?? const [])
          .whereType<Map>()
          .any(
            (entry) =>
                (entry['sequence'] as num? ?? 0) > submittedSequence &&
                TurnContract.forbidsImages(entry['content']?.toString() ?? ''),
          )) {
        artifact['display_as_link'] = true;
      }
      if (value['image_offset'] case final int offset) {
        artifact['image_offset'] = offset;
      }
      final artifacts = (value['artifacts'] as List? ?? const [])
          .whereType<Map>()
          .map((item) => Map<String, dynamic>.from(item))
          .toList();
      if (!artifacts.any((item) => item['id'] == artifact['id'])) {
        artifacts.add(artifact);
      }
      final events = (value['events'] as List? ?? const [])
          .whereType<Map>()
          .map((item) => Map<String, dynamic>.from(item))
          .toList();
      events.add({
        'seq': events.length,
        'type': 'artifacts_ready',
        'artifacts': [_publicArtifact(artifact)],
        'created_at': DateTime.now().millisecondsSinceEpoch ~/ 1000,
      });
      try {
        store.put(key, {
          ...value,
          'artifacts': artifacts,
          'events': events,
        }, current.revision);
        return;
      } on RevisionConflict {
        continue;
      }
    }
  }
}

class _ImageData {
  const _ImageData(this.bytes, this.mediaType, this.extension);
  final List<int> bytes;
  final String mediaType;
  final String extension;
}
