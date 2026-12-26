import 'dart:async';
import 'dart:io';
import '../../../config/release.dart';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter/foundation.dart'
    show ValueListenable, ValueNotifier, debugPrint, kDebugMode, visibleForTesting;
import 'package:genkit/experimental_client.dart' as genkit_client;
import 'package:http/http.dart' as http;

import '../../../config/api_config.dart';
import '../../../services/task_artifact_image_cache.dart';
import '../../../services/agent_memory_http.dart';
import '../../../services/learning_space_store.dart';
import 'capability_models.dart';
import 'capability_store.dart';

class CapabilityCloudResponseError extends StateError {
  CapabilityCloudResponseError(
    this.status,
    super.message, {
    this.code,
    this.retryAfter,
  });

  final int status;
  final String? code;
  final Duration? retryAfter;

  static Duration? parseRetryAfter(String? value) {
    if (value == null) return null;
    final seconds = int.tryParse(value);
    if (seconds != null && seconds >= 0) {
      return Duration(seconds: min(seconds, 86400));
    }
    try {
      return HttpDate.parse(value).difference(DateTime.now().toUtc());
    } on FormatException {
      return null;
    } on HttpException {
      return null;
    }
  }
}

CapabilitySyncFailure? capabilitySyncFailureFor(Object error) =>
    switch (error) {
      TimeoutException() => const CapabilitySyncFailure('连接超时', canRetry: true),
      SocketException() || http.ClientException() =>
        const CapabilitySyncFailure('连接中断', canRetry: true),
      CapabilityCloudResponseError(:final status, :final message) =>
        CapabilitySyncFailure(
          status == 401 ? '登录已失效，请重新登录' : message.toString(),
          canRetry:
              status == 401 || status == 408 || status == 429 || status >= 500,
        ),
      _ => null,
    };

class SkillDraftConflict implements Exception {
  const SkillDraftConflict(this.remote, {this.deleted = false});
  final CapabilityDraft? remote;
  final bool deleted;
  @override
  String toString() => deleted ? '云端草稿已删除，本机内容已保留' : '云端版本有变化，本机内容已保留';
}

({String code, String message, String details}) _presentTaskFailure(
  Object? value, {
  Object? fallback,
  bool imageGeneration = false,
}) {
  final raw = (value ?? fallback)?.toString().trim() ?? '';
  final normalized = raw.toLowerCase();
  final isArkFailure =
      normalized.contains('seedream') ||
      normalized.contains('生图服务') ||
      normalized.contains('生图结果') ||
      normalized.contains('ark');
  final isImageGenerationFailure =
      imageGeneration || normalized.contains('generate_image') || isArkFailure;
  final details = raw
      .replaceAll(RegExp(r'Bearer\s+\S+', caseSensitive: false), 'Bearer [已隐藏]')
      .replaceAll(
        RegExp(r'\b(?:ark|sk)-[A-Za-z0-9_-]{12,}\b', caseSensitive: false),
        '[密钥已隐藏]',
      );
  if (RegExp(
    r'(overdue balance|balance.{0,16}overdue|account.{0,24}overdue|past[- ]due|outstanding balance|insufficient balance|账户欠费|账户逾期|余额不足|欠费)',
  ).hasMatch(normalized)) {
    return (
      code: isArkFailure
          ? 'ark_account_overdue'
          : 'text_model_billing_required',
      message: isArkFailure
          ? '图片生成失败：火山引擎 Ark 账户存在逾期欠款，Seedream 已拒绝请求。请在火山引擎控制台结清欠款后重试。'
          : '任务失败：文字模型服务提示账户欠费或余额不足，请在对应服务商控制台处理账单后重试。',
      details: details,
    );
  }
  if (normalized.contains('ark_api_key')) {
    return (
      code: 'ark_not_configured',
      message:
          '图片生成失败：服务端没有配置火山引擎 Ark 密钥（ARK_API_KEY）。请在实际连接的 API 服务器配置密钥并重启服务。',
      details: details,
    );
  }
  if (normalized.contains('deepseek_api_key')) {
    return (
      code: 'text_model_not_configured',
      message: '任务失败：服务端缺少 DeepSeek 的 API Key，请配置后重启服务。',
      details: details,
    );
  }

  final status = RegExp(
    r'(?:http|返回错误)\s*[\(: ]\s*(\d{3})',
    caseSensitive: false,
  ).firstMatch(raw)?.group(1);
  if (status != null) {
    final statusCode = int.tryParse(status);
    if (isImageGenerationFailure &&
        isArkFailure &&
        (statusCode == 401 || statusCode == 403)) {
      return (
        code: 'ark_auth_failed',
        message:
            '图片生成失败：Seedream 拒绝了服务器凭据（HTTP $status）。请检查 Ark API Key 和模型权限。',
        details: details,
      );
    }
    if (isImageGenerationFailure && isArkFailure && statusCode == 429) {
      return (
        code: 'ark_rate_limited',
        message: '图片生成失败：Seedream 当前限流或额度不足（HTTP 429），请查看 Ark 配额。',
        details: details,
      );
    }
    if (isImageGenerationFailure && isArkFailure && statusCode == 400) {
      return (
        code: 'ark_request_rejected',
        message: '图片生成失败：Seedream 拒绝了请求（HTTP 400）。$details',
        details: details,
      );
    }
    if (isImageGenerationFailure &&
        isArkFailure &&
        statusCode != null &&
        statusCode >= 500) {
      return (
        code: 'ark_server_error',
        message: '图片生成失败：Seedream 服务端暂时异常（HTTP $status），请稍后再试。',
        details: details,
      );
    }
    if (statusCode == 401 || statusCode == 403) {
      return (
        code: 'upstream_auth_failed',
        message: isImageGenerationFailure
            ? '图片任务未能启动：文字模型服务鉴权失败（HTTP $status）。'
            : '任务失败：上游模型服务鉴权失败（HTTP $status）。',
        details: details,
      );
    }
    if (statusCode == 429) {
      return (
        code: 'upstream_rate_limited',
        message: '任务失败：上游模型服务限流或额度不足（HTTP 429）。',
        details: details,
      );
    }
    if (statusCode != null && statusCode >= 500) {
      return (
        code: 'upstream_server_error',
        message: '任务失败：上游服务暂时异常（HTTP $status）。',
        details: details,
      );
    }
  }
  if (normalized.contains('timeout') || normalized.contains('超时')) {
    return (
      code: 'task_timeout',
      message:
          isImageGenerationFailure &&
              (normalized.contains('seedream') ||
                  normalized.contains('生图服务') ||
                  normalized.contains('生图结果'))
          ? '图片生成请求超时。服务端没有自动重试；结果可能未知，请确认 Ark 任务状态后再重试。'
          : '任务等待上游服务响应超时。请先确认任务状态，再决定是否重试。',
      details: details,
    );
  }
  if (normalized.contains('socketexception') ||
      normalized.contains('clientexception') ||
      normalized.contains('failed host lookup')) {
    return (
      code: 'task_network_error',
      message: '任务失败：服务端无法连接上游服务，请检查服务器网络和 DNS。',
      details: details,
    );
  }

  final clean = details
      .replaceFirst(RegExp(r'^(Bad state: |Exception: |HttpException: )'), '')
      .trim();
  if (clean.isEmpty ||
      clean == '任务执行失败，请检查服务端配置或稍后重试' ||
      clean == '图片生成失败，请检查服务端配置或稍后重试') {
    return (
      code: 'task_error_details_unavailable',
      message: '服务端只返回了通用失败状态，没有提供具体原因。',
      details: '',
    );
  }
  return (
    code: 'agent_task_failed',
    message: '任务执行失败：$clean',
    details: details,
  );
}

class AttachmentCloudException extends FormatException {
  const AttachmentCloudException(
    super.message, {
    this.code = 'attachment_failed',
    this.retryable = false,
    this.statusCode,
  });

  final String code;
  final bool retryable;
  final int? statusCode;
}

const readingBookMarkItDownAttachmentProfile = 'reading-book-markitdown-v1';
const documentMarkItDownAttachmentProfile = 'document-markitdown-v1';

int attachmentUploadLimitBytes(String? profile) =>
    (profile == readingBookMarkItDownAttachmentProfile ? 256 : 50) *
    1024 *
    1024;

void verifyAttachmentConversionProfile(
  Map<String, dynamic>? snapshot, {
  required String profile,
  required String sourceFormat,
}) {
  if (snapshot?['parser_profile'] == profile &&
      snapshot?['source_format'] == sourceFormat) {
    return;
  }
  throw const AttachmentCloudException(
    '服务端没有返回预期的文档转换结果',
    code: 'unexpected_attachment_profile',
  );
}

class _BetaSession {
  const _BetaSession(this.json);

  final Map<String, dynamic> json;
  String get token => json['access_token'] as String;
  String get accountId => json['account_id'] as String;
  String? get email => json['email'] as String?;
  String get role => json['role'] as String;

  static _BetaSession? parse(Map<String, dynamic> json) {
    final token = json['access_token'];
    final account = json['account_id'];
    final expiresAt = json['expires_at'];
    final email = json['email'];
    final role = json['role'];
    if (token is! String ||
        token.length < 24 ||
        account is! String ||
        !CapabilityCloudSync._accountIdPattern.hasMatch(account) ||
        expiresAt is! int ||
        expiresAt * 1000 <= DateTime.now().millisecondsSinceEpoch ||
        (email != null && email is! String) ||
        (role != 'owner' && role != 'tester')) {
      return null;
    }
    return _BetaSession({
      'access_token': token,
      'account_id': account,
      'expires_at': expiresAt,
      'email': email,
      'role': role,
    });
  }
}

class CapabilityCloudSync {
  final _emailSessionRevision = ValueNotifier(0);
  final _uiExtensionsRevision = ValueNotifier(0);
  ValueListenable<int> get uiExtensionsRevision => _uiExtensionsRevision;
  bool _changingEmailSession = false;
  ValueListenable<int> get emailSessionRevision => _emailSessionRevision;
  CapabilityCloudSync._()
    : _client = http.Client(),
      _imageCache = TaskArtifactImageCache() {
    LearningSpaceStore.directoryRevision.addListener(_syncUsageDirectory);
  }

  @visibleForTesting
  CapabilityCloudSync.forTesting(
    this._client, {
    TaskArtifactImageCache? imageCache,
  }) : _imageCache = imageCache ?? TaskArtifactImageCache();

  static final instance = CapabilityCloudSync._();
  static const _tokenKey = 'xiaoqi.capabilities.device_token.v1';
  static const _authMethodKey = 'xiaoqi.auth.method.v1';
  static const _emailKey = 'xiaoqi.auth.email.v1';
  static const _betaSessionKey = 'xiaoqi.auth.beta.session.v1';
  static const _inviteDeviceKey = 'xiaoqi.auth.beta.invite-device.v1';
  static final _accountIdPattern = RegExp(r'^[a-f0-9]{32}$');
  final FlutterSecureStorage _secureStorage = const FlutterSecureStorage();
  bool _betaOnly = false;
  Future<void>? _redeemingInvite;
  final http.Client _client;
  final TaskArtifactImageCache _imageCache;
  genkit_client.AgentApi<Map<String, dynamic>>? _remoteAgent;
  (int, Future<void>)? _syncing;
  (int, Future<void>)? _capabilitySyncing;
  final _capabilityRecordSyncs = <(int, String), Future<void>>{};
  final Map<String, Future<void>> _draftUploads = {};
  final Map<String, Object> _marketValues = {};
  final Map<String, DateTime> _marketReadAt = {};
  final Map<String, Future<Object>> _marketRequests = {};
  int _mcpListRevision = 0;
  // UI only. Never include menu preferences in a capability or Agent request.
  final _menuOverrides = ValueNotifier<Set<String>?>(null);
  ValueListenable<Set<String>?> get menuOverrides => _menuOverrides;
  bool? _syncsToolMenu;
  bool get syncsToolMenu => _syncsToolMenu == true;

  Future<void> setToolVisible(String item, bool visible) =>
      _queueBuiltinSkillSettings(
        change: {'menu_item': item, 'visible': visible},
      );

  final _builtinSkillSettings = ValueNotifier<Map<String, bool>?>(null);
  final _officialTools = ValueNotifier<Map<String, bool>>(officialToolDefaults);
  ValueListenable<Map<String, bool>> get officialTools => _officialTools;
  int? _officialRevision;
  int? get officialRevision => _officialRevision;

  bool toolAvailable(String id) =>
      officialToolEnabled(_officialTools.value, id);

  Future<void> setOfficialToolEnabled(String id, bool enabled) async {
    final session = _emailSessionRevision.value;
    final revision = _officialRevision;
    if (revision == null ||
        !officialToolDefaults.containsKey(id) ||
        !await isBetaOwner) {
      throw StateError('无法管理该工具，请重新读取');
    }
    _checkCapabilitySession(session);
    await _queueBuiltinSkillSettings(
      official: true,
      change: {'id': id, 'enabled': enabled, 'revision': revision},
    );
    _checkCapabilitySession(session);
    if (_officialRevision == null || _officialTools.value[id] != enabled) {
      throw StateError('未能确认工具状态，请重新读取');
    }
  }

  ValueListenable<Map<String, bool>?> get builtinSkillSettings =>
      _builtinSkillSettings;
  (int, Future<void>)? _builtinSkillSettingsRead;
  (int, Future<void>)? _builtinSkillSettingsQueue;
  String? _marketToken;

  Future<void> loadBuiltinSkillSettings() {
    final session = _emailSessionRevision.value;
    final loading = _builtinSkillSettingsRead;
    if (loading != null && loading.$1 == session) return loading.$2;
    final read = _queueBuiltinSkillSettings().whenComplete(() {
      if (_builtinSkillSettingsRead?.$1 == session) {
        _builtinSkillSettingsRead = null;
      }
    });
    _builtinSkillSettingsRead = (session, read);
    return read;
  }

  // Check actual server availability independently of toolbar visibility. A
  // missing id is also significant when the service has been rolled back.
  Future<void> requireBuiltinSkillEnabled(String id, String name) async {
    final session = _emailSessionRevision.value;
    try {
      await loadBuiltinSkillSettings();
    } catch (error) {
      _checkCapabilitySession(session);
      if (error is CapabilityCloudResponseError && error.status == 401) {
        throw StateError('登录已失效，请重新登录后再选择「$name」。');
      }
      if (error is TimeoutException ||
          error is SocketException ||
          error is http.ClientException) {
        throw StateError('网络连接中断，请检查网络后再选择「$name」。');
      }
      throw StateError('无法确认「$name」的启用状态，请稍后重试。');
    }
    if (session != _emailSessionRevision.value) {
      throw StateError('账号已切换，请重新选择。');
    }
    if (!toolAvailable(id)) throw StateError('「$name」已停用');
    final settings = _builtinSkillSettings.value;
    final parentId = builtinAgentCatalog[id]?.parentId;
    if (settings?[id] == null ||
        (parentId != null && settings?[parentId] == null)) {
      throw StateError('当前服务暂不支持「$name」，请稍后重试。');
    }
    if (parentId != null && settings?[parentId] == false) {
      throw StateError(
        '请先在「我的 → 官方内置」中启用${builtinAgentCatalog[parentId]!.name}。',
      );
    }
    if (settings?[id] == false) {
      throw StateError('请先在「我的 → 官方内置」中启用$name。');
    }
  }

  Future<void> setBuiltinSkillEnabled(String id, bool enabled) =>
      _queueBuiltinSkillSettings(change: {'id': id, 'enabled': enabled});

  Future<void> _queueBuiltinSkillSettings({
    Map<String, Object>? change,
    bool official = false,
  }) {
    final session = _emailSessionRevision.value;
    final queued = _builtinSkillSettingsQueue;
    final previous = queued != null && queued.$1 == session
        ? queued.$2
        : Future<void>.value();
    final operation = previous.then((_) async {
      try {
        await _readBuiltinSkillSettings(session, change, official: official);
      } catch (error) {
        // A transient read can be retried once. Never replay a visibility
        // change or fall back to a cached permission.
        if (change != null ||
            capabilitySyncFailureFor(error)?.canRetry != true ||
            (error is CapabilityCloudResponseError &&
                (error.status == 401 || error.status == 429))) {
          rethrow;
        }
        await Future<void>.delayed(const Duration(milliseconds: 250));
        _checkCapabilitySession(session);
        await _readBuiltinSkillSettings(session, null);
      }
    });
    _builtinSkillSettingsQueue = (session, operation.catchError((Object _) {}));
    return operation;
  }

  Future<void> _readBuiltinSkillSettings(
    int session,
    Map<String, Object>? change, {
    bool official = false,
  }) async {
    if (session != _emailSessionRevision.value) {
      throw StateError('账号已切换，请重新打开详情');
    }
    final item = change?['menu_item'];
    final store = CapabilityStore.instance;
    final owner = await capabilityOwnerEmail;
    _checkCapabilitySession(session);
    if (owner == null) throw StateError('请先登录个人账号');
    if (_menuOverrides.value == null) {
      final saved = await store.cachedOfficialTools().onError((_, _) => null);
      _checkCapabilitySession(session);
      if (saved != null) {
        _officialTools.value = Map.unmodifiable({
          ...officialToolDefaults,
          ...saved,
        });
      }
      final cached = await store
          .menuOverrides(owner)
          .onError((_, _) => <String>{});
      _checkCapabilitySession(session);
      _menuOverrides.value = Set.unmodifiable(cached);
    }
    if (item is String && _syncsToolMenu == false) {
      // A server without menu_overrides only understands actual enable/disable.
      final next = {..._menuOverrides.value!};
      if (change!['visible'] == defaultMenuTools.contains(item)) {
        next.remove(item);
      } else {
        next.add(item);
      }
      await store.cacheMenuOverrides(owner, next);
      _checkCapabilitySession(session);
      _menuOverrides.value = Set.unmodifiable(next);
      return;
    }
    final token = await _requireToken();
    _checkCapabilitySession(session);
    final uri = Uri.parse(
      official
          ? '$_baseUrl/official-tools'
          : '$_baseUrl/builtin-skill-settings',
    );
    final result = _checked(
      await (change == null
              ? _client.get(uri, headers: _headers(token))
              : _client.put(
                  uri,
                  headers: _headers(token),
                  body: jsonEncode(change),
                ))
          .timeout(const Duration(seconds: 15)),
    );
    if (session != _emailSessionRevision.value) {
      throw StateError('账号已切换，请重新打开详情');
    }
    final raw = result['settings'];
    if (raw is! Map ||
        raw.entries.any((e) => e.key is! String || e.value is! bool)) {
      throw const FormatException('内置技能设置回复无效');
    }
    final policy = result['official_tools'];
    final revision = result['official_revision'];
    if (policy != null || revision != null) {
      if (policy is! Map ||
          revision is! int ||
          revision < 0 ||
          officialToolDefaults.keys.any((id) => policy[id] is! bool)) {
        throw const FormatException('官方工具设置回复无效');
      }
    }
    final overrides = result['menu_overrides'];
    if (overrides != null &&
        (overrides is! List || overrides.any((id) => id is! String))) {
      throw const FormatException('工具显示设置回复无效');
    }
    _syncsToolMenu = overrides != null;
    if (item is String &&
        (overrides == null ||
            overrides.contains(item) !=
                (change!['visible'] != defaultMenuTools.contains(item)))) {
      throw StateError('未能保存工具显示设置');
    }
    if (overrides is List) {
      final next = Set<String>.unmodifiable(overrides.cast<String>());
      final previous = _menuOverrides.value!;
      if (next.length != previous.length || !next.containsAll(previous)) {
        _menuOverrides.value = next;
        await store.cacheMenuOverrides(owner, next).catchError((Object _) {});
        _checkCapabilitySession(session);
      }
    }
    final values = Map<String, bool>.unmodifiable({
      for (final id in officialToolDefaults.keys)
        id: policy == null ? officialToolDefaults[id]! : policy[id] as bool,
    });
    if (_officialRevision != revision ||
        values.keys.any((key) => _officialTools.value[key] != values[key])) {
      _officialRevision = revision as int?;
      _officialTools.value = values;
      await store.cacheOfficialTools(values).catchError((Object _) {});
      _checkCapabilitySession(session);
    }
    _builtinSkillSettings.value = Map<String, bool>.unmodifiable(
      Map<String, bool>.from(raw),
    );
  }

  void invalidateMarketCache([String? collection]) {
    if (collection == null || collection == 'connections') _mcpListRevision++;
    if (collection == null) {
      _marketValues.clear();
      _marketReadAt.clear();
      _marketRequests.clear();
    } else {
      _marketValues.remove(collection);
      _marketReadAt.remove(collection);
      _marketRequests.remove(collection);
    }
  }

  Future<T> _marketRead<T extends Object>(
    String collection,
    Future<T> Function(String token) load, {
    Duration ttl = const Duration(minutes: 5),
  }) async {
    final session = _emailSessionRevision.value;
    final token = await _requireToken();
    _checkCapabilitySession(session);
    if (_marketToken != token) {
      invalidateMarketCache();
      _marketToken = token;
    }
    final value = _marketValues[collection];
    final readAt = _marketReadAt[collection];
    if (value != null &&
        readAt != null &&
        DateTime.now().difference(readAt) < ttl) {
      return value as T;
    }
    final active = _marketRequests[collection];
    if (active != null) {
      final result = await active as T;
      _checkCapabilitySession(session);
      if (_marketToken != token) throw StateError('账号已变化，请重新读取列表');
      return result;
    }
    final operation = load(token);
    _marketRequests[collection] = operation;
    try {
      final result = await operation;
      if (await _readDeviceToken() != token) {
        throw StateError('账号已变化，请重新读取列表');
      }
      _checkCapabilitySession(session);
      if (_marketToken == token &&
          identical(_marketRequests[collection], operation)) {
        _marketValues[collection] = result;
        _marketReadAt[collection] = DateTime.now();
      }
      return result;
    } finally {
      if (identical(_marketRequests[collection], operation)) {
        _marketRequests.remove(collection);
      }
    }
  }

  String get _baseUrl {
    final value = ApiConfig.capabilitiesBaseUrl.trim();
    if (value.isEmpty) {
      throw StateError('小七服务地址尚未配置，请在构建时设置 CAPABILITIES_BASE_URL。');
    }
    return value.replaceFirst(RegExp(r'/$'), '');
  }

  Future<bool> get hasEmailSession => hasLocalEmailSession;

  Future<bool> get hasLocalEmailSession async {
    final beta = await _readBetaSession();
    if (beta != null) return true;
    if (_betaOnly) return false;
    final method = await _secureStorage.read(key: _authMethodKey);
    final token = await _readDeviceToken();
    return method == 'email' && token?.isNotEmpty == true;
  }

  void useBetaSessions() => _betaOnly = true;

  bool get keepsLearningDataLocally => _betaOnly;

  Future<String?> _readDeviceToken() async {
    final beta = await _readBetaSession();
    return beta?.token ??
        (_betaOnly ? null : await _secureStorage.read(key: _tokenKey));
  }

  Future<Map<String, String>> authenticatedHeaders() async =>
      _headers(await _authenticatedEmailToken());

  Future<String> _authenticatedEmailToken({
    String? expectedAuthorization,
    bool verifyContract = true,
  }) async {
    final revision = _emailSessionRevision.value;
    _checkCapabilitySession(revision);
    final token = await _readDeviceToken();
    if (token == null || token.isEmpty || !await hasLocalEmailSession) {
      throw StateError('请先登录个人账号');
    }
    if (expectedAuthorization != null &&
        expectedAuthorization != 'Bearer $token') {
      throw const AttachmentCloudException(
        '账号已变更，请重新发送问题',
        code: 'account_changed',
      );
    }
    if (verifyContract) await _verifyContract();
    _checkCapabilitySession(revision);
    return token;
  }

  Future<String> accountIdForAuthorization(String authorization) async {
    final headers = await _attachmentHeaders(authorization);
    final response = await _client
        .get(Uri.parse('$_baseUrl/auth/me'), headers: headers)
        .timeout(const Duration(seconds: 8));
    final account = _checked(response);
    final id =
        (account['account_id'] ?? account['email'])
            ?.toString()
            .trim()
            .toLowerCase() ??
        '';
    if (account['authenticated'] != true ||
        id.isEmpty ||
        (_betaOnly && !_accountIdPattern.hasMatch(id))) {
      throw StateError('请先登录个人账号');
    }
    if (await _readDeviceToken() != authorization.replaceFirst('Bearer ', '')) {
      throw StateError('账号已变化，请重新操作');
    }
    return id;
  }

  Uri capabilityEndpoint(String path) => Uri.parse('$_baseUrl/$path');

  /// Uploads a content-addressed resource once. Progress is actual bytes read
  /// into the HTTP request; parsing progress comes from server snapshots.
  Future<Map<String, dynamic>> createAttachment({
    required String path,
    required String name,
    required String mimeType,
    String? contentHash,
    void Function(int sent, int total)? onProgress,
    Future<void>? abortTrigger,
    String? expectedAuthorization,
    String? attachmentProfile,
    String? annotationMessageId,
    ({String book, String version})? readingBook,
    String? readingAuthorization,
    String? readingBinding,
  }) async {
    final headers = await _attachmentHeaders(expectedAuthorization);
    final file = File(path);
    final size = await file.length();
    final limit = attachmentUploadLimitBytes(attachmentProfile);
    if (size <= 0 || size > limit) {
      throw AttachmentCloudException(
        '附件为空或超过 ${limit ~/ (1024 * 1024)} MB 限制',
        code: 'invalid_size',
      );
    }
    final request =
        http.AbortableStreamedRequest(
            'POST',
            readingBook != null
                ? _readingBookEndpoint(readingBook.book, readingBook.version)
                : annotationMessageId == null
                ? Uri.parse('$_baseUrl/attachments')
                : capabilityEndpoint(
                    'annotation-images/${Uri.encodeComponent(annotationMessageId)}',
                  ),
            abortTrigger: abortTrigger,
          )
          ..headers.addAll(headers)
          ..headers['Content-Type'] = mimeType
          ..headers['X-Xiaoqi-Filename'] = Uri.encodeComponent(name)
          ..contentLength = size;
    if (contentHash != null) request.headers['X-Xiaoqi-Sha256'] = contentHash;
    if (attachmentProfile != null) {
      request.headers['X-Xiaoqi-Attachment-Profile'] = attachmentProfile;
    }
    if (readingAuthorization != null) {
      request.headers['X-Xiaoqi-Reading-Authorization'] = readingAuthorization;
    }
    if (readingBinding != null) {
      request.headers['X-Xiaoqi-Reading-Binding'] = readingBinding;
    }
    var sent = 0;
    onProgress?.call(sent, size);
    final response = _client.send(request).then(http.Response.fromStream);
    final pump = file
        .openRead()
        .map((bytes) {
          sent += bytes.length;
          onProgress?.call(sent, size);
          return bytes;
        })
        .pipe(request.sink);
    final results = await Future.wait<Object?>([
      response,
      pump,
    ], eagerError: readingBook != null).timeout(const Duration(minutes: 10));
    return _checkedAttachment(results.first as http.Response);
  }

  Uri _readingBookEndpoint(
    String book,
    String version, {
    bool target = false,
  }) => capabilityEndpoint(
    'reading-books/${Uri.encodeComponent(book)}/'
    '${Uri.encodeComponent(version)}${target ? '/target' : ''}',
  );

  Future<({Map<String, dynamic>? status, String? generation, bool bound})>
  readingBookStatus(
    String book,
    String version, {
    required String authorization,
    required String binding,
  }) async {
    final headers = await _attachmentHeaders(authorization);
    headers['X-Xiaoqi-Reading-Binding'] = binding;
    final response = await _client
        .get(_readingBookEndpoint(book, version), headers: headers)
        .timeout(const Duration(seconds: 12));
    return (
      status: response.statusCode == 404 ? null : _checkedAttachment(response),
      generation: response.headers['x-xiaoqi-reading-authorization'],
      bound: response.headers['x-xiaoqi-reading-binding-active'] == 'true',
    );
  }

  Future<void> bindReadingBook(
    String book,
    String version, {
    required String authorization,
    required String binding,
    required String generation,
  }) async {
    final headers = await _attachmentHeaders(authorization);
    final response = await _client
        .put(
          Uri.parse('${_readingBookEndpoint(book, version)}/binding'),
          headers: {
            ...headers,
            'X-Xiaoqi-Reading-Binding': binding,
            'X-Xiaoqi-Reading-Authorization': generation,
          },
        )
        .timeout(const Duration(seconds: 12));
    _checkedAttachment(response);
  }

  Future<void> setReadingBookTarget(
    String book,
    String version,
    Map<String, Object?> target, {
    required String authorization,
    required String binding,
  }) async {
    final headers = await _attachmentHeaders(authorization);
    headers['X-Xiaoqi-Reading-Binding'] = binding;
    final response = await _client
        .put(
          _readingBookEndpoint(book, version, target: true),
          headers: headers,
          body: jsonEncode(target),
        )
        .timeout(const Duration(seconds: 12));
    _checkedAttachment(response);
  }

  Future<void> revokeReadingBook(
    String book,
    String version, {
    required String authorization,
    required String binding,
  }) async {
    final headers = await _attachmentHeaders(authorization);
    headers['X-Xiaoqi-Reading-Binding'] = binding;
    final response = await _client
        .delete(_readingBookEndpoint(book, version), headers: headers)
        .timeout(const Duration(seconds: 12));
    _checkedAttachment(response);
  }

  Future<void> deleteReadingDiscussion(
    String book,
    String workflow, {
    required String authorization,
  }) async {
    final headers = await _attachmentHeaders(authorization);
    final response = await _client
        .delete(
          capabilityEndpoint(
            'reading-discussions/${Uri.encodeComponent(book)}/'
            '${Uri.encodeComponent(workflow)}',
          ),
          headers: headers,
        )
        .timeout(const Duration(seconds: 12));
    _checkedAttachment(response);
  }

  Future<void> selectReadingDiscussion(
    String book,
    String workflow,
    String? snapshotId, {
    required String authorization,
  }) async {
    final headers = await _attachmentHeaders(authorization);
    final response = await _client
        .put(
          capabilityEndpoint(
            'reading-discussions/${Uri.encodeComponent(book)}/'
            '${Uri.encodeComponent(workflow)}/selection',
          ),
          headers: headers,
          body: jsonEncode({'snapshot_id': snapshotId}),
        )
        .timeout(const Duration(seconds: 12));
    _checkedAttachment(response);
  }

  Future<Map<String, dynamic>> getAttachment(
    String id, {
    Future<void>? abortTrigger,
    String? expectedAuthorization,
  }) => _attachmentRequest(
    'GET',
    id,
    abortTrigger: abortTrigger,
    expectedAuthorization: expectedAuthorization,
  );

  Future<Map<String, dynamic>> readAttachment(
    String id, {
    String mode = 'overview',
    String? query,
    List<int>? pages,
    Future<void>? abortTrigger,
    String? expectedAuthorization,
  }) => _attachmentRequest(
    'POST',
    '$id/read',
    body: {'mode': mode, 'query': ?query, 'pages': ?pages},
    abortTrigger: abortTrigger,
    expectedAuthorization: expectedAuthorization,
  );

  Future<Map<String, dynamic>> exportAttachmentMarkdown(
    String id, {
    Future<void>? abortTrigger,
    String? expectedAuthorization,
  }) => _attachmentRequest(
    'GET',
    '$id/markdown',
    abortTrigger: abortTrigger,
    expectedAuthorization: expectedAuthorization,
  );

  /// Cancellation stops active work; completed pages remain in the server's
  /// 24-hour resource cache. Never call this on success or a polling failure.
  Future<void> cancelAttachment(
    String id, {
    String? expectedAuthorization,
  }) async {
    await _attachmentRequest(
      'DELETE',
      id,
      expectedAuthorization: expectedAuthorization,
    );
  }

  Future<Map<String, dynamic>> waitForAttachment(
    String id, {
    Map<String, dynamic>? initial,
    Future<void>? abortTrigger,
    bool Function()? isCancelled,
    void Function(Map<String, dynamic>)? onSnapshot,
    Duration pollInterval = const Duration(seconds: 1),
    Duration retryInterval = const Duration(seconds: 1),
    String? expectedAuthorization,
  }) async {
    var snapshot = initial;
    var consecutiveFailures = 0;
    final deadline = DateTime.now().add(const Duration(hours: 2));
    while (DateTime.now().isBefore(deadline)) {
      if (isCancelled?.call() == true) {
        throw const AttachmentCloudException(
          '已停止读取附件',
          code: 'cancelled',
          retryable: true,
        );
      }
      if (snapshot != null) {
        onSnapshot?.call(snapshot);
        if (snapshot['status'] == 'failed') {
          throw AttachmentCloudException(
            snapshot['message']?.toString() ??
                snapshot['error_message']?.toString() ??
                '附件解析失败',
            code: snapshot['error_code']?.toString() ?? 'parse_failed',
            retryable: snapshot['retryable'] == true,
          );
        }
        if (snapshot['ready'] == true || snapshot['status'] == 'ready')
          return snapshot;
        if (snapshot['status'] == 'cancelled') {
          throw const AttachmentCloudException(
            '已停止读取附件，可重试继续',
            code: 'cancelled',
            retryable: true,
          );
        }
        await _attachmentDelay(pollInterval, abortTrigger);
      }
      try {
        snapshot = await getAttachment(
          id,
          abortTrigger: abortTrigger,
          expectedAuthorization: expectedAuthorization,
        );
        consecutiveFailures = 0;
      } on Object catch (error) {
        if (!_transientAttachmentError(error) || ++consecutiveFailures > 5)
          rethrow;
        // A single 30-second poll timeout must not delete successfully read pages.
        await _attachmentDelay(
          retryInterval * min(consecutiveFailures, 4),
          abortTrigger,
        );
      }
    }
    throw const AttachmentCloudException(
      '附件仍在处理中，已保存进度，请重试继续',
      code: 'poll_timeout',
      retryable: true,
    );
  }

  Future<void> _attachmentDelay(Duration duration, Future<void>? abort) async {
    if (abort == null) return Future<void>.delayed(duration);
    await Future.any<void>([
      Future<void>.delayed(duration),
      abort.then<void>(
        (_) => throw const AttachmentCloudException(
          '已停止读取附件',
          code: 'cancelled',
          retryable: true,
        ),
      ),
    ]);
  }

  bool _transientAttachmentError(Object error) =>
      error is TimeoutException ||
      error is SocketException ||
      (error is http.ClientException &&
          error is! http.RequestAbortedException) ||
      (error is AttachmentCloudException &&
          error.retryable &&
          error.code != 'cancelled');

  Future<Map<String, dynamic>> _attachmentRequest(
    String method,
    String suffix, {
    Map<String, Object?>? body,
    Future<void>? abortTrigger,
    String? expectedAuthorization,
  }) async {
    final headers = await _attachmentHeaders(expectedAuthorization);
    // IDs are server-generated; encode only the ID, retain the endpoint suffix.
    final parts = suffix.split('/');
    parts[0] = Uri.encodeComponent(parts[0]);
    final request = http.AbortableRequest(
      method,
      Uri.parse('$_baseUrl/attachments/${parts.join('/')}'),
      abortTrigger: abortTrigger,
    )..headers.addAll(headers);
    if (body != null) request.body = jsonEncode(body);
    return _checkedAttachment(
      await _client
          .send(request)
          .then(http.Response.fromStream)
          .timeout(const Duration(seconds: 30)),
    );
  }

  Future<Map<String, String>> _attachmentHeaders(
    String? expectedAuthorization,
  ) async => _headers(
    await _authenticatedEmailToken(
      expectedAuthorization: expectedAuthorization,
    ),
  );

  Map<String, dynamic> _checkedAttachment(http.Response response) {
    if (response.statusCode >= 200 && response.statusCode < 300)
      return _decode(response);
    Map<String, dynamic> decoded;
    try {
      decoded = _decode(response);
    } on Object {
      decoded = {};
    }
    final error = decoded['error'];
    final code = error is Map
        ? error['code']?.toString()
        : decoded['error_code']?.toString();
    throw AttachmentCloudException(
      _errorMessage(decoded, '附件请求失败', statusCode: response.statusCode),
      code: code ?? 'http_${response.statusCode}',
      statusCode: response.statusCode,
      retryable:
          response.statusCode == 408 ||
          response.statusCode == 429 ||
          response.statusCode >= 500,
    );
  }

  /// Kept as a local convenience for full-PDF consumers, using only the current
  /// attachment resource contract. Chat preparation requests overview instead.
  Future<List<String>> recognizePdf(
    String path, {
    bool Function()? isCancelled,
  }) async {
    final started = await createAttachment(
      path: path,
      name: path.split(RegExp(r'[/\\]')).last,
      mimeType: 'application/pdf',
      attachmentProfile: documentMarkItDownAttachmentProfile,
    );
    final id = started['id']?.toString() ?? '';
    if (id.isEmpty) throw const FormatException('服务端没有创建附件任务');
    verifyAttachmentConversionProfile(
      started,
      profile: documentMarkItDownAttachmentProfile,
      sourceFormat: 'pdf',
    );
    if (isCancelled?.call() == true) {
      await cancelAttachment(id);
      throw const FormatException('已停止识别附件');
    }
    final job = await readAttachment(id, mode: 'full');
    final result = await waitForAttachment(
      id,
      initial: job,
      isCancelled: isCancelled,
    );
    verifyAttachmentConversionProfile(
      result,
      profile: documentMarkItDownAttachmentProfile,
      sourceFormat: 'pdf',
    );
    final count = (result['page_count'] as num?)?.toInt() ?? 0;
    final pages = List<String>.filled(count, '');
    for (final segment
        in result['segments'] is List ? result['segments'] as List : const []) {
      if (segment is! Map) continue;
      final page =
          (segment['page'] as num?)?.toInt() ??
          ((segment['index'] as num?)?.toInt() ?? 0) + 1;
      if (page > 0 && page <= count)
        pages[page - 1] += segment['text']?.toString() ?? '';
    }
    return pages;
  }

  Future<String?> get signedInEmail async =>
      (await _readBetaSession())?.email ??
      (_betaOnly ? null : await _secureStorage.read(key: _emailKey));

  Future<String?> get signedInAccountId async =>
      (await _readBetaSession())?.accountId ??
      (_betaOnly ? null : await _secureStorage.read(key: _emailKey));

  Future<String?> get betaAccountId async =>
      (await _readBetaSession())?.accountId;

  Future<bool> get isBetaOwner async =>
      (await _readBetaSession())?.role == 'owner';

  Future<String?> get capabilityOwnerEmail async {
    final revision = _emailSessionRevision.value;
    if (_changingEmailSession || !await hasLocalEmailSession) return null;
    final owner = (await signedInAccountId)?.trim().toLowerCase();
    if (_changingEmailSession || revision != _emailSessionRevision.value) {
      return null;
    }
    return owner?.isNotEmpty == true ? owner : null;
  }

  void _checkCapabilitySession(int revision) {
    if (_changingEmailSession || revision != _emailSessionRevision.value) {
      throw StateError('账号已变化，请重新读取列表');
    }
  }

  Future<void> requestEmailLoginCode(String email) async {
    await _postBetaAuth('email/start', {'email': email.trim()}, status: 202);
  }

  Future<String> signInWithEmailCode({
    required String email,
    required String code,
  }) async {
    final decoded = await _postBetaAuth('email/verify', {
      'email': email.trim(),
      'code': code.trim(),
    }, status: 201);
    await _saveBetaSession(decoded);
    return decoded['email']?.toString() ?? email.trim();
  }

  /// Recheck the recovery address with the signed-in account. An older
  /// invitation session can predate a binding made on another device.
  Future<String?> checkRecoveryEmail() async {
    final revision = _emailSessionRevision.value;
    final beta = await _readBetaSession();
    _checkCapabilitySession(revision);
    if (beta == null) {
      if (_betaOnly) throw StateError('请先登录 π');
      return signedInEmail;
    }
    final response = await _client
        .get(Uri.parse('$_baseUrl/auth/me'), headers: _headers(beta.token))
        .timeout(const Duration(seconds: 8));
    _checkCapabilitySession(revision);
    final json = _checked(response);
    final raw = json['email'];
    if (json['authenticated'] != true ||
        json['account_id'] != beta.accountId ||
        !json.containsKey('email') ||
        (raw != null && raw is! String)) {
      throw StateError('暂时无法确认绑定状态');
    }
    final value = (raw as String?)?.trim();
    final email = value == null || value.isEmpty ? null : value;
    if (beta.email != email) {
      final current = await _readBetaSession();
      _checkCapabilitySession(revision);
      if (current?.token != beta.token) throw StateError('账号已变化');
      // A successful verification on this device may have overtaken the read.
      if (current?.email != beta.email) return current?.email;
      await _secureStorage.write(
        key: _betaSessionKey,
        value: jsonEncode({...beta.json, 'email': email}),
      );
      _checkCapabilitySession(revision);
    }
    return email;
  }

  Future<void> requestEmailBindingCode(String email) async {
    await _postBetaAuth(
      'email/start',
      {'email': email.trim()},
      status: 202,
      token: await _authenticatedEmailToken(),
    );
  }

  Future<void> bindVerifiedEmail({
    required String email,
    required String code,
  }) async {
    final revision = _emailSessionRevision.value;
    final session = await _readBetaSession();
    if (session == null) throw StateError('请先登录 π');
    final decoded = await _postBetaAuth(
      'email/verify',
      {'email': email.trim(), 'code': code.trim()},
      status: 200,
      token: session.token,
    );
    _checkCapabilitySession(revision);
    final verifiedEmail = decoded['email'];
    if (verifiedEmail is! String ||
        verifiedEmail.isEmpty ||
        verifiedEmail.toLowerCase() != email.trim().toLowerCase()) {
      throw StateError('服务未返回已验证的邮箱');
    }
    await _secureStorage.write(
      key: _betaSessionKey,
      value: jsonEncode({...session.json, 'email': verifiedEmail}),
    );
  }

  Future<void> redeemInvitation(String code) {
    if (_redeemingInvite != null) throw StateError('正在提交邀请码');
    return _redeemingInvite = _redeemInvitation(
      code.trim(),
    ).whenComplete(() => _redeemingInvite = null);
  }

  Future<void> _redeemInvitation(String code) async {
    // The server binds the device proof to each invite. Keep it stable across
    // alternate spellings of a code, timeouts and subsequent attempts.
    var secret = await _secureStorage.read(key: _inviteDeviceKey);
    if (secret == null) {
      final random = Random.secure();
      secret = base64UrlEncode(
        List.generate(32, (_) => random.nextInt(256)),
      ).replaceAll('=', '');
      await _secureStorage.write(key: _inviteDeviceKey, value: secret);
    }
    final decoded = await _postBetaAuth('../invite/redeem', {
      'code': code,
      'redeem_secret': secret,
    }, status: 201);
    await _saveBetaSession(decoded);
  }

  Future<Map<String, dynamic>> issueBetaInvitation({
    int validHours = 168,
  }) async => _postBetaAuth(
    'invites',
    {'valid_hours': validHours},
    status: 201,
    token: await _authenticatedEmailToken(),
  );

  Future<List<Map<String, dynamic>>> listBetaInvitations({
    String? after,
  }) async {
    final uri = Uri.parse(
      '$_baseUrl/auth/beta/invites',
    ).replace(queryParameters: after == null ? null : {'after': after});
    final response = await _client
        .get(uri, headers: await authenticatedHeaders())
        .timeout(const Duration(seconds: 12));
    final items = _checked(response)['items'];
    if (items is! List) throw StateError('邀请码列表暂不可用');
    return items.whereType<Map<String, dynamic>>().toList();
  }

  Future<void> revokeBetaInvite(String inviteId) =>
      _revokeBetaAccess('invites', inviteId);

  Future<void> revokeBetaTester(String accountId) =>
      _revokeBetaAccess('accounts', accountId);

  Future<void> _revokeBetaAccess(String resource, String id) async {
    final response = await _client
        .delete(
          Uri.parse('$_baseUrl/auth/beta/$resource/${Uri.encodeComponent(id)}'),
          headers: await authenticatedHeaders(),
        )
        .timeout(const Duration(seconds: 12));
    _checked(response);
  }

  Future<Map<String, dynamic>> _postBetaAuth(
    String path,
    Map<String, Object?> data, {
    required int status,
    String? token,
  }) async {
    try {
      final response = await _client
          .post(
            Uri.parse('$_baseUrl/auth/beta/').resolve(path),
            headers: {
              'Content-Type': 'application/json',
              'X-Xiaoqi-Contract': apiContractVersion,
              'X-Xiaoqi-Release': releaseId,
              if (token != null) 'Authorization': 'Bearer $token',
            },
            body: jsonEncode(data),
          )
          .timeout(const Duration(seconds: 20));
      final decoded = _decode(response);
      if (response.statusCode == status) return decoded;
      final fallback = switch (response.statusCode) {
        404 => '登录服务暂不可用',
        429 => '尝试次数过多，请稍后再试',
        503 => '服务维护中，请稍后再试',
        _ => '操作未完成，请检查输入后重试',
      };
      throw StateError(_errorMessage(decoded, fallback));
    } on TimeoutException {
      throw StateError('连接超时，请重试');
    } on http.ClientException {
      throw StateError('无法连接服务，请检查网络后重试');
    }
  }

  Future<_BetaSession?> _readBetaSession() async {
    final raw = await _secureStorage.read(key: _betaSessionKey);
    if (raw == null) return null;
    try {
      return _BetaSession.parse(jsonDecode(raw) as Map<String, dynamic>);
    } on FormatException {
      return null;
    } on TypeError {
      return null;
    }
  }

  Future<void> _saveBetaSession(Map<String, dynamic> decoded) async {
    final session = _BetaSession.parse(decoded);
    if (session == null) throw StateError('服务未返回有效的 π 账号');
    _changingEmailSession = true;
    try {
      await _secureStorage.write(
        key: _betaSessionKey,
        value: jsonEncode(session.json),
      );
      invalidateMarketCache();
      _marketToken = null;
      _syncsToolMenu = null;
      _menuOverrides.value = null;
      _builtinSkillSettings.value = null;
      _officialRevision = null;
      _officialTools.value = officialToolDefaults;
    } finally {
      _changingEmailSession = false;
    }
    _emailSessionRevision.value++;
    _uiExtensionsRevision.value++;
  }

  Future<bool> validateEmailSession() async {
    if (!await hasLocalEmailSession) return false;
    final revision = _emailSessionRevision.value;
    final token = await _readDeviceToken();
    if (token == null || token.isEmpty) return false;
    final response = await _client
        .get(Uri.parse('$_baseUrl/auth/me'), headers: _headers(token))
        .timeout(const Duration(seconds: 8));
    _checkCapabilitySession(revision);
    if (response.statusCode == 200) return true;
    if (response.statusCode == 401) {
      if (_betaOnly && !await _serverSupportsBetaSessions()) {
        throw StateError('内测账号服务暂不可用');
      }
      _checkCapabilitySession(revision);
      await _clearLocalSession();
      return false;
    }
    final decoded = _decode(response);
    throw StateError(_errorMessage(decoded, '登录状态暂时无法验证'));
  }

  Future<void> signOut() async {
    final revision = _emailSessionRevision.value;
    final token = await _readDeviceToken();
    _checkCapabilitySession(revision);
    if (token != null && token.isNotEmpty) {
      final response = await _client
          .delete(Uri.parse('$_baseUrl/auth/session'), headers: _headers(token))
          .timeout(const Duration(seconds: 8));
      _checkCapabilitySession(revision);
      if (response.statusCode == 401) {
        if (_betaOnly && !await _serverSupportsBetaSessions()) {
          throw StateError('内测账号服务暂不可用，请稍后退出');
        }
        _checkCapabilitySession(revision);
        await _clearLocalSession();
        return;
      }
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw StateError(_errorMessage(_decode(response), '退出登录失败'));
      }
    }
    await _clearLocalSession();
  }

  Future<void> _clearLocalSession() async {
    invalidateMarketCache();
    _marketToken = null;
    CapabilityStore.instance.clearSkillPreviews();
    _changingEmailSession = true;
    try {
      await _secureStorage.delete(key: _betaSessionKey);
      if (!_betaOnly) {
        await _secureStorage.delete(key: _tokenKey);
        await _secureStorage.delete(key: _authMethodKey);
        await _secureStorage.delete(key: _emailKey);
      }
    } finally {
      _changingEmailSession = false;
      _syncsToolMenu = null;
      _menuOverrides.value = null;
      _builtinSkillSettings.value = null;
      _officialRevision = null;
      _officialTools.value = officialToolDefaults;
      _emailSessionRevision.value++;
      _uiExtensionsRevision.value++;
    }
  }

  Future<void> syncNow() {
    final revision = _emailSessionRevision.value;
    final active = _syncing;
    if (active != null && active.$1 == revision) return active.$2;
    final operation = _sync(revision).whenComplete(() {
      if (_syncing?.$1 == revision) _syncing = null;
    });
    _syncing = (revision, operation);
    return operation;
  }

  Future<void> _sync(int revision) async {
    // A draft failure must never block the installed capabilities collection.
    await syncCapabilityRecords();
    _checkCapabilitySession(revision);
    if (!_betaOnly) {
      await syncDrafts();
    } else {
      final token = await _requireToken();
      final owner = await signedInAccountId;
      _checkCapabilitySession(revision);
      if (owner != null) {
        final error = await _syncPendingDraftDeletions(token, owner);
        if (error != null) throw error;
      }
    }
  }

  Future<void> syncDrafts() async {
    final revision = _emailSessionRevision.value;
    final token = await _readDeviceToken();
    if (token == null || token.isEmpty) throw StateError('请先登录个人账号');
    await _verifyContract();
    final store = CapabilityStore.instance;
    final accountEmail = (await signedInAccountId)?.trim().toLowerCase() ?? '';
    _checkCapabilitySession(revision);
    await store.retireLegacyDrafts(accountEmail: accountEmail);
    // Retire legacy drafts; current authoring drafts are restored and synced.
    final legacyResponse = await _client
        .get(Uri.parse('$_baseUrl/drafts'), headers: _headers(token))
        .timeout(const Duration(seconds: 20));
    _checkCapabilitySession(revision);
    if (legacyResponse.statusCode < 200 || legacyResponse.statusCode >= 300) {
      throw StateError(_errorMessage(_decode(legacyResponse), '旧草稿清理失败'));
    }
    for (final raw
        in (_decode(legacyResponse)['items'] as List? ?? []).whereType<Map>()) {
      _checkCapabilitySession(revision);
      final id = raw['id']?.toString();
      if (id == null || id.isEmpty) continue;
      if (raw['authoring_version'] == 1 && raw['deleted_at'] == null) {
        if (await store.isDraftDeleted(id)) continue;
        final remote = CapabilityDraft.fromJson(
          raw,
        ).copyWith(cloudOwnerEmail: accountEmail);
        final local = (await store.authoringDrafts(
          accountEmail,
        )).where((draft) => draft.id == id).firstOrNull;
        _checkCapabilitySession(revision);
        final synced = remote.copyWith(
          lastSyncedHash: skillDraftFingerprint(remote),
        );
        if (local == null) {
          await store.saveAuthoringDraft(synced);
        } else if (local.lastSyncedHash == skillDraftFingerprint(local) ||
            skillDraftFingerprint(local) == skillDraftFingerprint(remote)) {
          await store.applySyncedAuthoringDraft(local, synced);
        }
        continue;
      }
      if (raw['deleted_at'] != null) {
        final local = (await store.authoringDrafts(
          accountEmail,
        )).where((draft) => draft.id == id).firstOrNull;
        _checkCapabilitySession(revision);
        if (local != null &&
            local.lastSyncedHash != skillDraftFingerprint(local)) {
          await store.markDraftSyncIssue(local, DraftSyncIssue.deleted);
        } else {
          await store.rememberRemoteDraftDeletion(
            id,
            accountEmail: accountEmail,
          );
        }
      } else {
        await store.queueDraftDeletion(
          id: id,
          cloudRevision: (raw['cloud_revision'] as num?)?.toInt() ?? 0,
          accountEmail: accountEmail,
        );
      }
    }
    _checkCapabilitySession(revision);
    var firstError = await _syncPendingDraftDeletions(
      token,
      accountEmail,
      includeUnowned: true,
    );

    for (final draft in await store.authoringDrafts(accountEmail)) {
      _checkCapabilitySession(revision);
      if (draft.syncIssue == DraftSyncIssue.conflict ||
          draft.syncIssue == DraftSyncIssue.deleted)
        continue;
      if (draft.cloudRevision > 0 &&
          draft.lastSyncedHash == skillDraftFingerprint(draft))
        continue;
      try {
        await syncAuthoringDraft(draft);
      } catch (error) {
        if (error is! SkillDraftConflict) firstError ??= error;
      }
    }
    if (firstError != null) throw firstError;
  }

  Future<Object?> _syncPendingDraftDeletions(
    String token,
    String owner, {
    bool includeUnowned = false,
  }) async {
    final store = CapabilityStore.instance;
    final revision = _emailSessionRevision.value;
    Object? firstError;
    for (final deletion in await store.pendingDraftDeletions()) {
      _checkCapabilitySession(revision);
      final ownerEmail = deletion['account_email']?.toString() ?? '';
      if (ownerEmail != owner && !(includeUnowned && ownerEmail.isEmpty))
        continue;
      final id = deletion['id']?.toString();
      if (id == null || id.isEmpty) continue;
      try {
        await _sendDraftDeletion(token, id, ownerEmail);
      } catch (error) {
        firstError ??= error;
      }
    }
    return firstError;
  }

  Future<void> syncCapabilityRecords() {
    final revision = _emailSessionRevision.value;
    final active = _capabilitySyncing;
    if (active != null && active.$1 == revision) return active.$2;
    final operation = _syncCapabilityRecords().whenComplete(() {
      if (_capabilitySyncing?.$1 == revision) _capabilitySyncing = null;
    });
    _capabilitySyncing = (revision, operation);
    return operation;
  }

  Future<void> _syncCapabilityRecords() async {
    if (!_betaOnly) {
      final revision = _emailSessionRevision.value;
      final owner = await capabilityOwnerEmail;
      final token = await _requireToken();
      final store = CapabilityStore.instance;

      for (final record in await store.list(includeDeleted: true)) {
        _checkCapabilitySession(revision);
        if (record.localOwnerEmail != owner) {
          continue;
        }
        if (record.isServerInstallation) continue;
        if (record.syncState == CapabilitySyncState.synced ||
            record.syncState == CapabilitySyncState.conflict ||
            record.syncFailure?.canRetry == false) {
          continue;
        }
        await _syncPendingCapability(record.id, token, revision, owner);
      }

      _checkCapabilitySession(revision);
    }
    invalidateMarketCache('capabilities');
    await refreshCapabilityRecords();
  }

  Future<void> syncCapabilityRecord(String id) async {
    final revision = _emailSessionRevision.value;
    final owner = await capabilityOwnerEmail;
    final record = await CapabilityStore.instance.findForOwner(id, owner);
    _checkCapabilitySession(revision);
    if (owner == null ||
        record == null ||
        record.localOwnerEmail != owner ||
        record.isDeleted ||
        record.isServerInstallation) {
      throw StateError('没有可重试同步的扩展');
    }
    final token = await _requireToken();
    await _syncPendingCapability(id, token, revision, owner, manual: true);
  }

  Future<void> _syncPendingCapability(
    String id,
    String token,
    int revision,
    String? owner, {
    bool manual = false,
  }) {
    _checkCapabilitySession(revision);
    final key = (revision, id);
    return _capabilityRecordSyncs.putIfAbsent(key, () async {
      CapabilityRecord? submitted;
      try {
        final store = CapabilityStore.instance;
        final record = await store.findForOwner(id, owner);
        _checkCapabilitySession(revision);
        if (record == null ||
            (record.localOwnerEmail != null &&
                record.localOwnerEmail != owner) ||
            (manual && (record.localOwnerEmail != owner || record.isDeleted)) ||
            record.isServerInstallation ||
            record.syncState == CapabilitySyncState.synced ||
            record.syncState == CapabilitySyncState.conflict) {
          return;
        }
        submitted = record;
        final response = await _client
            .post(
              Uri.parse('$_baseUrl/capabilities/sync'),
              headers: _headers(token),
              body: jsonEncode({
                'record': record.toJson(),
                'expected_revision': record.cloudRevision,
              }),
            )
            .timeout(const Duration(seconds: 25));
        _checkCapabilitySession(revision);
        if (response.statusCode == 409) {
          final error = _decode(response)['error'];
          final current = error is Map ? error['current'] : null;
          if (current is Map) {
            final remote = CapabilityRecord.fromJson(current);
            if (remote.cloudRevision > record.cloudRevision &&
                remote.currentVersionId == record.currentVersionId &&
                remote.updatedAt == record.updatedAt) {
              await store.applyCapabilitySyncResult(
                record,
                synced: _preserveLocalVersionFiles(remote, record),
              );
              invalidateMarketCache('capabilities');
              return;
            }
          }
          await store.applyCapabilitySyncResult(record);
          return;
        }
        final decoded = _checked(response);
        final remote = decoded['record'];
        final synced = remote is Map
            ? _preserveLocalVersionFiles(
                CapabilityRecord.fromJson(remote),
                record,
              )
            : record.copyWith(
                cloudRevision:
                    (decoded['cloud_revision'] as num?)?.toInt() ??
                    record.cloudRevision + 1,
              );
        await store.applyCapabilitySyncResult(record, synced: synced);
        invalidateMarketCache('capabilities');
      } catch (error) {
        final failure = capabilitySyncFailureFor(error);
        if (submitted != null && failure != null) {
          _checkCapabilitySession(revision);
          await CapabilityStore.instance.applyCapabilitySyncResult(
            submitted,
            failure: failure,
          );
        }
        rethrow;
      } finally {
        _capabilityRecordSyncs.remove(key);
      }
    });
  }

  Future<List<CapabilityRecord>> refreshCapabilityRecords() async {
    final store = CapabilityStore.instance;
    final revision = _emailSessionRevision.value;
    final owner = await capabilityOwnerEmail;
    _checkCapabilitySession(revision);
    final items = await _marketRead<List<CapabilityRecord>>('capabilities', (
      token,
    ) async {
      final response = await _readInstallations(token);
      final items = response['items'];
      if (items is! List) throw const FormatException('安装信息格式无效');
      return items.map((item) {
        final record = CapabilityRecord.fromJson(item);
        if (record.id.trim().isEmpty) {
          throw const FormatException('安装信息缺少标识');
        }
        return record;
      }).toList();
    }, ttl: const Duration(seconds: 30));
    _checkCapabilitySession(revision);
    await store.mergeRefreshedRecords(items, ownerEmail: owner);
    return items;
  }

  Future<Map<String, dynamic>> createAgentTask({
    required List<Map<String, Object?>> messages,
    required String modelId,
    required String reasoningLevel,
    required Map<String, Object?>? capability,
    String? taskId,
    String? expectedAuthorization,
    List<Map<String, Object?>> materials = const [],
  }) async {
    final headers = expectedAuthorization == null
        ? _headers(await _requireToken())
        : await _attachmentHeaders(expectedAuthorization);
    final requestBody = jsonEncode({
      'task_id': taskId ?? newTaskId(),
      'messages': messages,
      'model_id': modelId,
      'reasoning_level': reasoningLevel,
      ...capabilityRequestFields(capability),
      'materials': materials,
    });
    late http.Response response;
    try {
      response = await _postAgentTask(headers, requestBody);
    } on TimeoutException {
      response = await _postAgentTask(headers, requestBody);
    } on http.ClientException {
      response = await _postAgentTask(headers, requestBody);
    }
    final decoded = _decode(response);
    if (response.statusCode != 202 && response.statusCode != 200) {
      throw StateError(_errorMessage(decoded, '技能任务无法启动'));
    }
    return decoded;
  }

  genkit_client.AgentApi<Map<String, dynamic>> createRemoteAgent({
    String? expectedAuthorization,
    bool readingDiscussion = false,
    ({String messageId, Future<List<String>> Function() recall})? deviceMemory,
    MemoryDeviceChannel? memoryChannel,
  }) {
    final revision = _emailSessionRevision.value;
    genkit_client.AgentApi<Map<String, dynamic>> create() =>
        genkit_client.remoteAgent<Map<String, dynamic>>(
          // _baseUrl already includes /v1, like the other capability endpoints.
          url: readingDiscussion
              ? '$_baseUrl/agent/reading-discussion'
              : '$_baseUrl/agent/chat',
          headers: () => expectedAuthorization == null
              ? _requireToken().then(_headers)
              : _attachmentHeaders(expectedAuthorization),
          httpClient: deviceMemory == null
              ? null
              : AgentMemoryHttpClient(
                  _client,
                  Uri.parse('$_baseUrl/agent/chat'),
                  deviceMemory.messageId,
                  () async =>
                      _supportsDeviceMemory &&
                          toolAvailable('memory-management')
                      ? await deviceMemory.recall()
                      : const <String>[],
                  () => _checkCapabilitySession(revision),
                  channel: memoryChannel,
                  supportsTools: () =>
                      _supportsMemoryTools &&
                      toolAvailable('memory-management') &&
                      _builtinSkillSettings.value?['memory-management'] !=
                          false,
                ),
        );
    return expectedAuthorization == null &&
            !readingDiscussion &&
            deviceMemory == null
        ? _remoteAgent ??= create()
        : create();
  }

  genkit_client.AgentApi<Map<String, dynamic>> createReadingExplanationAgent(
    String authorization,
  ) => genkit_client.remoteAgent<Map<String, dynamic>>(
    url: '$_baseUrl/agent/reading-explanation',
    headers: () => _attachmentHeaders(authorization),
  );

  Future<http.Response> _postAgentTask(
    Map<String, String> headers,
    String body,
  ) => _client
      .post(Uri.parse('$_baseUrl/agent/tasks'), headers: headers, body: body)
      .timeout(const Duration(seconds: 25));

  Future<Map<String, dynamic>> getTask(
    String taskId, {
    String? expectedAuthorization,
  }) async =>
      (await findTask(taskId, expectedAuthorization: expectedAuthorization)) ??
      (throw StateError('任务不存在'));

  /// The proof is transient and bound to the active note tool interrupt.
  /// Never send it as an attachment, user message or persisted job input.
  Future<Map<String, dynamic>> inspectNotePage({
    required String taskId,
    required String ref,
    required String authorization,
    required Uint8List png,
    required bool partial,
    required bool Function() current,
  }) async {
    final headers = await _attachmentHeaders(authorization);
    if (!current()) throw StateError('笔记复查已结束');
    final response = await _client
        .post(
          capabilityEndpoint(
            'agent/tasks/${Uri.encodeComponent(taskId)}/note-proof',
          ),
          headers: headers,
          body: jsonEncode({
            'ref': ref,
            'png': base64Encode(png),
            'partial': partial,
          }),
        )
        .timeout(const Duration(seconds: 21));
    if (!current()) throw StateError('设备或对话已切换');
    if (const {401, 403, 404, 409, 410}.contains(response.statusCode)) {
      return {'status': 'cancelled'};
    }
    return _checkedAttachment(response);
  }

  Future<Map<String, dynamic>> _contextRequest(
    String snapshotId, {
    required bool apply,
  }) async {
    final revision = _emailSessionRevision.value;
    final token = await _authenticatedEmailToken();
    _checkCapabilitySession(revision);
    final action = apply ? 'compact' : 'usage';
    final response = await _client
        .post(
          Uri.parse('$_baseUrl/agent/context/$action'),
          headers: _headers(token),
          body: jsonEncode({'snapshot_id': snapshotId}),
        )
        .timeout(Duration(seconds: apply ? 130 : 12));
    _checkCapabilitySession(revision);
    if (response.statusCode == 409) throw StateError('回复尚未完成，暂不支持压缩');
    if (response.statusCode == 403) throw StateError('请先在市场开启上下文压缩');
    if (response.statusCode == 404) throw StateError('当前对话暂不支持压缩');
    if (response.statusCode != 200) throw StateError('上下文压缩失败，请稍后重试');
    return _checked(response);
  }

  Future<double> contextUsage(String snapshotId) async {
    final result = await _contextRequest(snapshotId, apply: false);
    final percent = result['percent'];
    if (result['status'] != 'usage' ||
        percent is! num ||
        !percent.isFinite ||
        percent < 0 ||
        percent > 100) {
      throw const FormatException('上下文占用数据无效');
    }
    return percent.toDouble();
  }

  Future<String?> compressContext(String snapshotId) async {
    final result = await _contextRequest(snapshotId, apply: true);
    if (result['status'] == 'unchanged') return null;
    final next = result['snapshot_id'];
    if (result['status'] != 'compressed' ||
        next is! String ||
        next == snapshotId ||
        !RegExp(r'^[A-Za-z0-9_-]{1,128}$').hasMatch(next)) {
      throw StateError('压缩结果无效，已保留原上下文');
    }
    return next;
  }

  Future<void> acknowledgeTaskDelivery(String taskId, String snapshotId) async {
    if (!_betaOnly) return;
    try {
      final headers = await authenticatedHeaders();
      await _client
          .post(
            Uri.parse(
              '$_baseUrl/agent/tasks/${Uri.encodeComponent(taskId)}/delivery-saved',
            ),
            headers: headers,
            body: jsonEncode({'snapshot_id': snapshotId}),
          )
          .timeout(const Duration(seconds: 8));
    } on Exception {
      // A missed receipt leaves the delivery available until expiry.
    } on StateError {
      // The local reply is already saved and the account may have signed out.
    }
  }

  Future<Map<String, dynamic>?> findTask(
    String taskId, {
    String? expectedAuthorization,
  }) async {
    final headers = expectedAuthorization == null
        ? _headers(await _requireToken())
        : await _attachmentHeaders(expectedAuthorization);
    final response = await _client
        .get(Uri.parse('$_baseUrl/agent/tasks/$taskId'), headers: headers)
        .timeout(const Duration(seconds: 20));
    return response.statusCode == 404 ? null : _checked(response);
  }

  Future<String> getMessageTaskId(
    String conversationId,
    String messageId,
  ) async {
    final token = await _requireToken();
    final response = await _client
        .get(
          Uri.parse(
            '$_baseUrl/agent/message-task/${Uri.encodeComponent(conversationId)}/${Uri.encodeComponent(messageId)}',
          ),
          headers: _headers(token),
        )
        .timeout(const Duration(seconds: 20));
    final result = _checked(response);
    return result['task_id'] as String;
  }

  Future<Map<String, dynamic>> getTaskEvents(
    String taskId,
    int after, {
    String? expectedAuthorization,
  }) async {
    final headers = expectedAuthorization == null
        ? _headers(await _requireToken())
        : await _attachmentHeaders(expectedAuthorization);
    final response = await _client
        .get(
          Uri.parse('$_baseUrl/agent/tasks/$taskId/events?after=$after'),
          headers: headers,
        )
        .timeout(const Duration(seconds: 20));
    return _checked(response);
  }

  Stream<Map<String, dynamic>> watchTask(
    String taskId, {
    bool imageGeneration = false,
    String? expectedAuthorization,
  }) async* {
    var cursor = -1;
    final started = DateTime.now();
    var completionReceived = false;
    var errorReceived = false;
    var consecutiveNetworkFailures = 0;
    DateTime? disconnectedAt;
    var connectingPublished = false;
    String? lastWebSourcesJson;
    while (DateTime.now().difference(started) < const Duration(minutes: 20)) {
      late final Map<String, dynamic> response;
      try {
        response = await getTaskEvents(
          taskId,
          cursor,
          expectedAuthorization: expectedAuthorization,
        );
        consecutiveNetworkFailures = 0;
        disconnectedAt = null;
        connectingPublished = false;
      } on TimeoutException {
        consecutiveNetworkFailures++;
        disconnectedAt ??= DateTime.now();
        if (!connectingPublished) {
          connectingPublished = true;
          yield const {'type': 'connection', 'status': 'connecting'};
        }
        if (DateTime.now().difference(disconnectedAt) >=
            const Duration(seconds: 60)) {
          throw TimeoutException('连接已中断，暂时无法确认任务进度。');
        }
        await Future<void>.delayed(
          Duration(seconds: consecutiveNetworkFailures),
        );
        continue;
      } on http.ClientException {
        consecutiveNetworkFailures++;
        disconnectedAt ??= DateTime.now();
        if (!connectingPublished) {
          connectingPublished = true;
          yield const {'type': 'connection', 'status': 'connecting'};
        }
        if (DateTime.now().difference(disconnectedAt) >=
            const Duration(seconds: 60)) {
          throw http.ClientException('连接已中断，暂时无法确认任务进度。');
        }
        await Future<void>.delayed(
          Duration(seconds: consecutiveNetworkFailures),
        );
        continue;
      }
      final webSources = response['web_sources'];
      if (webSources is List) {
        final encodedSources = jsonEncode(webSources);
        if (encodedSources != lastWebSourcesJson) {
          lastWebSourcesJson = encodedSources;
          yield {'type': 'web_sources', 'sources': webSources};
        }
      }
      // Reopening a task replays its event log from the beginning. Only the
      // status alongside this batch describes the currently selected attempt.
      final status = response['status']?.toString();
      final finished = const {
        'completed',
        'succeeded',
        'partially_completed',
      }.contains(status);
      final cleanupPending = response['sandbox_cleanup_pending'] == true;
      String? reported;
      final events = response['events'];
      if (events is List) {
        for (final raw in events.whereType<Map>()) {
          var event = raw.cast<String, dynamic>();
          cursor = max(cursor, (event['seq'] as num?)?.toInt() ?? cursor);
          if (status != null) {
            switch (event['type']) {
              case 'status':
                if (event['status'] != status) continue;
                reported = status;
              case 'error':
                if (status != 'failed') continue;
              case 'completed':
                if (!finished) continue;
              case 'network_permission_required':
                if (status != 'awaiting_network_permission') continue;
            }
          }
          if (event['type'] == 'completed') completionReceived = true;
          if (event['type'] == 'error') {
            errorReceived = true;
            event = await _detailedTaskErrorEvent(
              taskId,
              event['message'],
              event,
              imageGeneration,
              expectedAuthorization,
            );
          }
          yield event;
          if (event['type'] == 'completed' || event['type'] == 'error') {
            return;
          }
          if (event['type'] == 'status' &&
              event['status'] == 'waiting_for_user') {
            return;
          }
        }
      }
      if (response['content_expired'] == true) return;
      if (!cleanupPending &&
          (finished ||
              const {
                'waiting_for_user',
                'failed',
                'cancelled',
                'paused',
              }.contains(status))) {
        if (!completionReceived && finished) {
          final task = await getTask(
            taskId,
            expectedAuthorization: expectedAuthorization,
          );
          yield {
            'type': 'completed',
            'status': status,
            'text': task['result'],
            'draft': task['draft'],
            'files': task['files'],
            if (task['created_skill'] != null)
              'created_skill': task['created_skill'],
            'artifacts': task['artifacts'] ?? const [],
          };
        } else if (status == 'failed' && !errorReceived) {
          final task = await getTask(
            taskId,
            expectedAuthorization: expectedAuthorization,
          );

          yield await _detailedTaskErrorEvent(
            taskId,
            task['error'],
            task,
            imageGeneration,
            expectedAuthorization,
          );
        } else if (reported != status && !finished) {
          yield {'type': 'status', 'status': status};
        }
        return;
      }
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
    throw TimeoutException('技能任务等待超时，可稍后恢复。');
  }

  Future<Map<String, dynamic>> _detailedTaskErrorEvent(
    String taskId,
    Object? reportedMessage,
    Map<String, dynamic> reported,
    bool imageGeneration,
    String? expectedAuthorization,
  ) async {
    final message = reportedMessage?.toString().trim() ?? '';
    final generic =
        message == '任务执行失败，请检查服务端配置或稍后重试' || message == '图片生成失败，请检查服务端配置或稍后重试';
    Map<String, dynamic> task = reported;
    if (generic || message.isEmpty) {
      try {
        task = await getTask(
          taskId,
          expectedAuthorization: expectedAuthorization,
        );
      } on Object {
        // Preserve the original event when the follow-up detail request fails.
      }
    }
    final storedDetails = task['error_details'] ?? task['error'];
    if (!generic && message.isNotEmpty) {
      return {
        ...reported,
        'type': 'error',
        'message': message,
        'error_code': ?task['error_code'],
        'details': ?storedDetails,
      };
    }
    final failure = _presentTaskFailure(
      storedDetails,
      fallback: message.isEmpty ? reportedMessage : message,
      imageGeneration: imageGeneration,
    );
    return {
      ...reported,
      'type': 'error',
      'message': failure.message,
      'error_code': task['error_code'] ?? failure.code,
      if (failure.details.isNotEmpty) 'details': failure.details,
    };
  }

  Future<Uint8List> downloadTaskArtifact(
    String taskId,
    String artifactId, {
    bool cacheImage = false,
    String? expectedAuthorization,
  }) async {
    final token = expectedAuthorization == null
        ? await _requireToken(verifyContract: !cacheImage)
        : await _authenticatedEmailToken(
            expectedAuthorization: expectedAuthorization,
            verifyContract: !cacheImage,
          );
    Future<Uint8List> download() async {
      if (cacheImage) await _verifyContract();
      final response = await _client
          .get(
            Uri.parse(
              '$_baseUrl/agent/tasks/${Uri.encodeComponent(taskId)}/artifacts/${Uri.encodeComponent(artifactId)}',
            ),
            headers: _headers(token),
          )
          .timeout(const Duration(seconds: 90));
      if (response.statusCode != 200) {
        final decoded = _decode(response);
        throw StateError(_errorMessage(decoded, '文件下载失败'));
      }
      return response.bodyBytes;
    }

    if (!cacheImage) return download();
    return _imageCache.load(
      scope: jsonEncode([_baseUrl, token]),
      taskId: taskId,
      artifactId: artifactId,
      download: download,
    );
  }

  Future<Map<String, dynamic>> openMcpApp(String task, String app) async {
    final token = await _requireToken();
    final response = await _client
        .get(
          Uri.parse(
            '$_baseUrl/agent/tasks/${Uri.encodeComponent(task)}/apps/${Uri.encodeComponent(app)}',
          ),
          headers: _headers(token),
        )
        .timeout(const Duration(seconds: 30));
    final body = _decode(response);
    if (response.statusCode != 200)
      throw StateError(_errorMessage(body, '插件面板暂不可用'));
    return body;
  }

  Future<Map<String, dynamic>> callMcpApp({
    required String task,
    required String app,
    required String callId,
    required String tool,
    required Map<String, dynamic> arguments,
    Map<String, dynamic>? approval,
  }) async {
    final token = await _requireToken();
    // One original call ID is retained by the caller after a transport error.
    // Never retry a mutating request automatically with a fresh identity.
    final response = await _client
        .post(
          Uri.parse(
            '$_baseUrl/agent/tasks/${Uri.encodeComponent(task)}/apps/${Uri.encodeComponent(app)}',
          ),
          headers: _headers(token),
          body: jsonEncode({
            'call_id': callId,
            'tool_name': tool,
            'arguments': arguments,
            if (approval != null) 'approval': approval,
          }),
        )
        .timeout(const Duration(minutes: 3));
    final body = _decode(response);
    if (response.statusCode != 200)
      throw StateError(_errorMessage(body, '插件面板操作未确认，请核实原结果'));
    return body;
  }

  Future<void> cancelMcpApp(String task, String app, String callId) async {
    final token = await _requireToken();
    final response = await _client
        .post(
          Uri.parse(
            '$_baseUrl/agent/tasks/${Uri.encodeComponent(task)}/apps/${Uri.encodeComponent(app)}/cancel',
          ),
          headers: _headers(token),
          body: jsonEncode({'call_id': callId}),
        )
        .timeout(const Duration(seconds: 15));
    if (response.statusCode != 200) throw StateError('面板取消状态未确认');
  }

  Future<String?> cancelTask(
    String taskId, {
    String? expectedAuthorization,
    bool pauseOnly = false,
    String? snapshotId,
  }) async {
    final token = expectedAuthorization == null
        ? await _requireToken()
        : await _authenticatedEmailToken(
            expectedAuthorization: expectedAuthorization,
          );
    final uri = Uri.parse('$_baseUrl/agent/tasks/$taskId/cancel').replace(
      queryParameters: pauseOnly
          ? {'pause_only': 'true', 'snapshot_id': ?snapshotId}
          : null,
    );
    Future<http.Response> send() => _client
        .post(uri, headers: _headers(token))
        .timeout(const Duration(seconds: 20));
    var response = await send();
    // Stop can race the first HTTP turn's task registration.
    for (
      var attempt = 0;
      response.statusCode == 404 && attempt < 8;
      attempt++
    ) {
      await Future<void>.delayed(
        Duration(milliseconds: pauseOnly && attempt < 2 ? 80 : 250),
      );
      if (expectedAuthorization != null) {
        await _authenticatedEmailToken(
          expectedAuthorization: expectedAuthorization,
        );
      }
      response = await send();
    }
    final decoded = _decode(response);
    final accepted =
        (response.statusCode >= 200 && response.statusCode < 300) ||
        decoded['cancel_requested'] == true;
    if (!accepted) {
      throw StateError(_errorMessage(decoded, '云端任务停止失败'));
    }

    var cursor = -1;
    final deadline = DateTime.now().add(const Duration(seconds: 30));
    var status = decoded['status']?.toString();
    if (pauseOnly && decoded['cancel_requested'] == false) return status;
    var pollDelay = pauseOnly ? 80 : 500;
    var cleanupPending = decoded['sandbox_cleanup_pending'] == true;
    bool isTerminal(String? value) =>
        value == 'cancelled' ||
        value == 'completed' ||
        value == 'succeeded' ||
        value == 'partially_completed' ||
        value == 'waiting_for_user' ||
        value == 'paused' ||
        value == 'failed';
    while ((!isTerminal(status) || cleanupPending) &&
        DateTime.now().isBefore(deadline)) {
      final state = await getTaskEvents(
        taskId,
        cursor,
        expectedAuthorization: expectedAuthorization,
      ).timeout(const Duration(seconds: 20));
      final events = state['events'];
      if (events is List) {
        for (final raw in events.whereType<Map>()) {
          cursor = max(cursor, (raw['seq'] as num?)?.toInt() ?? cursor);
        }
      }
      status = state['status']?.toString();
      cleanupPending = state['sandbox_cleanup_pending'] == true;
      if (!isTerminal(status) || cleanupPending) {
        await Future<void>.delayed(Duration(milliseconds: pollDelay));
        pollDelay = min(500, pollDelay * 2);
      }
    }
    return isTerminal(status) && !cleanupPending ? status : null;
  }

  Future<void> authorizeTaskDomains(
    String taskId,
    List<String> domains, {
    required String approvalHash,
  }) async {
    final token = await _requireToken();
    final response = await _client.post(
      Uri.parse('$_baseUrl/agent/tasks/$taskId/authorize-network'),
      headers: _headers(token),
      body: jsonEncode({'domains': domains, 'approval_hash': approvalHash}),
    );
    _checked(response);
  }

  Future<bool> sendAgentTaskSteering({
    required String taskId,
    required String messageId,
    required int sequence,
    required String content,
    bool questionAnswer = false,
  }) async {
    if (content.trim().isEmpty || content.length > 4000 || sequence < 1) {
      throw const FormatException('补充指令无效或超过 4000 字');
    }
    final token = await _requireToken();
    final response = await _client
        .post(
          Uri.parse('$_baseUrl/agent/tasks/$taskId/instructions'),
          headers: _headers(token),
          body: jsonEncode({
            'message_id': messageId,
            'sequence': sequence,
            'content': content,
            if (questionAnswer) 'intent_mode': 'question_answer',
          }),
        )
        .timeout(const Duration(seconds: 20));
    if (response.statusCode == 409) {
      final data = _decode(response);
      final error = data['error'];
      final code = error is Map ? error['code'] : null;
      if (code == 'task_finished' ||
          (code == null && _errorMessage(data, '云端请求失败').startsWith('任务已结束'))) {
        return false;
      }
    }
    _checked(response);
    return true;
  }

  Future<void> resumeTask(String taskId) async {
    final token = await _requireToken();
    final response = await _client.post(
      Uri.parse('$_baseUrl/agent/tasks/$taskId/resume'),
      headers: _headers(token),
    );
    _checked(response);
  }

  Future<String?> heartbeatTask(
    String taskId, {
    bool background = false,
  }) async {
    final token = await _requireToken();
    // A rollback host treats every heartbeat as foreground permission.
    if (background && !_supportsBackgroundRead) return null;
    final response = await _client
        .post(
          Uri.parse(
            '$_baseUrl/agent/tasks/${Uri.encodeComponent(taskId)}/heartbeat',
          ),
          headers: {
            ..._headers(token),
            'x-pi-client-state': background ? 'background' : 'foreground',
          },
        )
        .timeout(const Duration(seconds: 15));
    return _checked(response)['status']?.toString();
  }

  Future<Map<String, dynamic>> createChatShare({
    required String conversationId,
    required List<Map<String, Object?>> rounds,
  }) async {
    final token = await _requireToken();
    final response = await _client
        .post(
          Uri.parse('$_baseUrl/chat-shares'),
          headers: _headers(token),
          body: jsonEncode({
            'conversation_id': conversationId,
            'rounds': rounds,
          }),
        )
        .timeout(const Duration(seconds: 20));
    return _checked(response);
  }

  Future<Uri> capabilityShareUrl({
    required String scope,
    required String kind,
    required String id,
  }) async {
    await _requireMarketDetails();
    var shareId = id;
    if (scope == 'personal') {
      final token = await _requireToken();
      final result = _checked(
        await _client
            .post(
              Uri.parse('$_baseUrl/capability-shares'),
              headers: _headers(token),
              body: jsonEncode({'id': id, 'kind': kind}),
            )
            .timeout(const Duration(seconds: 20)),
      );
      shareId = result['id'] as String? ?? '';
    }
    return _capabilityShareUrl(scope, kind, shareId);
  }

  Future<Uri> shareCapabilityDraft(CapabilityDraft draft) async {
    final revision = _emailSessionRevision.value;
    final token = await _requireToken();
    await _requireMarketDetails();
    final owner = await signedInAccountId;
    _checkCapabilitySession(revision);
    if (owner == null || draft.cloudOwnerEmail != owner) {
      throw StateError('请从草稿所属账号复制链接');
    }
    final saved = (await CapabilityStore.instance.authoringDrafts(owner))
        .where((item) => item.id == draft.id && item.kind == draft.kind)
        .firstOrNull;
    if (saved == null) throw StateError('请先保存草稿');
    final fromServer =
        saved.cloudRevision > 0 &&
        saved.lastSyncedHash == skillDraftFingerprint(saved);
    final kind = saved.kind.name;
    final presentation = saved.presentation;
    final skillSources = <String, String>{};
    if (!fromServer && saved.kind == CapabilityKind.plugin) {
      final pathPattern = RegExp(
        r'^(?:[A-Za-z0-9_-][A-Za-z0-9._-]*/)+SKILL\.md$',
      );
      for (final file in saved.files.entries) {
        if (file.key.length > 240 ||
            !pathPattern.hasMatch(file.key) ||
            file.value.length > 3 * 1024 * 1024)
          continue;
        try {
          skillSources[file.key] = utf8.decode(base64Decode(file.value));
        } on FormatException {
          continue;
        }
      }
    }
    final payload = jsonEncode({
      'id': saved.id,
      'kind': kind,
      if (fromServer) 'expected_revision': saved.cloudRevision,
      if (!fromServer)
        'snapshot': {
          'name': saved.name,
          'description': saved.description,
          'presentation': {
            for (final key in const [
              'title',
              'icon_asset',
              'icon_data',
              'display_developer',
              'display_version',
              'short_description',
              'introduction',
              'examples',
              'project_label',
              'project_url',
            ])
              if (presentation.containsKey(key)) key: presentation[key],
          },
          if (saved.kind == CapabilityKind.skill) 'content': saved.content,
          if (skillSources.isNotEmpty) 'skill_sources': skillSources,
        },
    });
    if (utf8.encode(payload).length > 4 * 1024 * 1024) {
      throw const FormatException('草稿内容过长，无法生成分享链接');
    }
    _checkCapabilitySession(revision);
    final response = await _client
        .post(
          Uri.parse('$_baseUrl/capability-shares/drafts'),
          headers: _headers(token),
          body: payload,
        )
        .timeout(const Duration(seconds: 20));
    _checkCapabilitySession(revision);
    return _capabilityShareUrl(
      'personal',
      kind,
      _checked(response)['id'] as String? ?? '',
    );
  }

  Uri _capabilityShareUrl(String scope, String kind, String shareId) {
    final uri = Uri.parse(
      _baseUrl,
    ).replace(pathSegments: ['c', scope, kind, shareId]);
    if (CapabilityShareLink.parse(uri) == null) {
      throw const FormatException('条目分享链接无效');
    }
    return uri;
  }

  Future<Map<String, dynamic>> readSharedCapability(String token) async {
    await _requireMarketDetails();
    return _checked(
      await _client
          .get(
            Uri.parse(
              '$_baseUrl/capability-shares/${Uri.encodeComponent(token)}',
            ),
          )
          .timeout(const Duration(seconds: 20)),
    );
  }

  Future<Map<String, dynamic>> readSharedMarketCapability(
    String kind,
    String id,
  ) async {
    await _requireMarketDetails();
    final uri = Uri.parse('$_baseUrl/capability-shares/market').replace(
      pathSegments: [
        ...Uri.parse(_baseUrl).pathSegments,
        'capability-shares',
        'market',
        kind,
        id,
      ],
    );
    return _checked(
      await _client.get(uri).timeout(const Duration(seconds: 20)),
    );
  }

  Future<Map<String, dynamic>> readInstalledCapabilityDocuments(
    String id, {
    String? versionId,
    String? reference,
  }) async {
    final session = _emailSessionRevision.value;
    final token = await _requireToken();
    await _requireMarketDetails();
    _checkCapabilitySession(session);
    final uri =
        Uri.parse(
          '$_baseUrl/capabilities/${Uri.encodeComponent(id)}/skill-documents',
        ).replace(
          queryParameters: {
            'version_id': ?versionId,
            'directory': '1',
            'reference': ?reference,
          },
        );
    final documents = _checked(
      await _client
          .get(uri, headers: _headers(token))
          .timeout(const Duration(seconds: 20)),
    );
    _checkCapabilitySession(session);
    return documents;
  }

  Future<List<Map<String, dynamic>>> listChatShares() async {
    final token = await _requireToken();
    final response = await _client
        .get(Uri.parse('$_baseUrl/chat-shares'), headers: _headers(token))
        .timeout(const Duration(seconds: 20));
    final body = _checked(response);
    return (body['items'] as List? ?? const [])
        .whereType<Map>()
        .map((item) => item.cast<String, dynamic>())
        .toList(growable: false);
  }

  Future<void> revokeConversationShares(String conversationId) async {
    final token = await _requireToken();
    final uri = Uri.parse(
      '$_baseUrl/chat-shares',
    ).replace(queryParameters: {'conversation_id': conversationId});
    final response = await _client
        .delete(uri, headers: _headers(token))
        .timeout(const Duration(seconds: 20));
    _checked(response);
  }

  Future<void> revokeChatShare(String id) async {
    final token = await _requireToken();
    final response = await _client
        .delete(
          Uri.parse('$_baseUrl/chat-shares/${Uri.encodeComponent(id)}'),
          headers: _headers(token),
        )
        .timeout(const Duration(seconds: 20));
    _checked(response);
  }

  Future<void> associateChatShare(
    String id, {
    required String conversationId,
  }) async {
    final token = await _requireToken();
    final response = await _client
        .post(
          Uri.parse(
            '$_baseUrl/chat-shares/${Uri.encodeComponent(id)}/associate',
          ),
          headers: _headers(token),
          body: jsonEncode({'conversation_id': conversationId}),
        )
        .timeout(const Duration(seconds: 20));
    _checked(response);
  }

  Future<String> _requireToken({bool verifyContract = true}) async {
    if (_betaOnly) {
      return _authenticatedEmailToken(verifyContract: verifyContract);
    }
    final token = await _readDeviceToken();
    if (token == null || token.isEmpty) throw StateError('请先登录个人账号');
    if (verifyContract) await _verifyContract();
    return token;
  }

  DateTime? _contractCheckedAt;
  bool _serverSupportsMarketDetails = false;
  bool _supportsRetainedVersions = false;
  bool get supportsRetainedVersions => _supportsRetainedVersions;
  bool _supportsMcpVisibility = false;
  bool get supportsMcpVisibility => _supportsMcpVisibility;
  bool _supportsUiExtensions = false;
  bool get supportsUiExtensions => _supportsUiExtensions;
  bool _supportsBackgroundRead = false;
  bool _supportsAgentObservability = false;
  bool _supportsUsage = false;
  bool _supportsTrace = false;
  bool _supportsDeviceMemory = false;
  bool _supportsMemoryTools = false;
  Future<void>? _contractVerification;

  Future<void> _requireMarketDetails() async {
    await _verifyContract();
    if (!_serverSupportsMarketDetails) {
      throw StateError('服务端暂不支持新版市场资料，请稍后重试');
    }
  }

  static bool _hasNewMarketFields(Map<String, dynamic> data) => const [
    'short_description',
    'display_developer',
    'display_version',
    'display_source',
    'project_url',
    'project_label',
    'examples',
  ].any(data.containsKey);
  Future<void> _verifyContract() {
    if (_contractCheckedAt != null &&
        DateTime.now().difference(_contractCheckedAt!) <
            const Duration(seconds: 30)) {
      return Future<void>.value();
    }
    return _contractVerification ??= _checkContract().whenComplete(() {
      _contractVerification = null;
    });
  }

  Future<void> _checkContract() async {
    final health = await _fetchHealth();
    final supported = health['supported_api_contract_versions'];
    final compatible = supported is List
        ? supported.any((version) => version.toString() == apiContractVersion)
        : health['api_contract_version'].toString() == apiContractVersion;
    if (!compatible) {
      throw StateError(
        '客户端 $releaseId（接口 $apiContractVersion）与服务端 ${health['release_id'] ?? "未知"}（接口 ${health['api_contract_version'] ?? "未知"}）不匹配，请重新构建客户端或部署匹配的服务端。',
      );
    }
    _serverSupportsMarketDetails =
        health['capability_market_v2'] == true ||
        (health['deployed_release_id'] ?? health['release_id']) == releaseId;
    _supportsRetainedVersions = health['capability_retained_versions'] == true;
    _supportsMcpVisibility = health['capability_mcp_visibility'] == true;
    _supportsUiExtensions = health['ui_extensions_v1'] == true;
    _supportsBackgroundRead = health['agent_background_read_v1'] == true;
    _supportsAgentObservability = health['agent_observability_v1'] == true;
    _supportsUsage = health['agent_usage_v2'] == true;
    _supportsTrace = health['agent_usage_trace_v1'] == true;
    _supportsDeviceMemory = health['agent_device_memory_v1'] == true;
    _supportsMemoryTools =
        health['agent_memory_tools'] == memoryProtocolVersion;
    _contractCheckedAt = DateTime.now();
  }

  Future<Map<String, dynamic>> _fetchHealth() async => _checked(
    await _client
        .get(Uri.parse(_baseUrl).replace(path: '/health', query: null))
        .timeout(const Duration(seconds: 15)),
  );

  // Keep a progressing installation download alive. Abort stalled sockets
  // before retrying instead of leaving an old request running in parallel.
  Future<Map<String, dynamic>> _readInstallations(String token) async {
    final url = Uri.parse('$_baseUrl/capabilities');
    const timeout = Duration(seconds: 20);
    final abort = Completer<void>();
    final request = http.AbortableRequest('GET', url, abortTrigger: abort.future)
      ..headers.addAll(_headers(token));
    final elapsed = kDebugMode ? (Stopwatch()..start()) : null;
    StreamIterator<List<int>>? body;
    try {
      final response = await _client.send(request).timeout(timeout);
      final chunks = body = StreamIterator(response.stream);
      Future<Uint8List> readBody() async {
        final buffer = BytesBuilder(copy: false);
        while (await chunks.moveNext().timeout(timeout)) {
          buffer.add(chunks.current);
        }
        return buffer.takeBytes();
      }

      final bytes = await readBody().timeout(const Duration(minutes: 2));
      if (kDebugMode) {
        debugPrint(
          '[PiSync] ${url.path} HTTP ${response.statusCode} '
          '${bytes.length} bytes ${elapsed!.elapsedMilliseconds}ms',
        );
      }
      return _checked(
        http.Response.bytes(
          bytes,
          response.statusCode,
          headers: response.headers,
        ),
      );
    } on TimeoutException {
      abort.complete();
      await body?.cancel();
      rethrow;
    }
  }

  Future<bool> _serverSupportsBetaSessions() async =>
      (await _fetchHealth())['beta_invite_login'] == true;

  static String newTaskId() {
    final random = Random.secure();
    final suffix = List<int>.generate(
      24,
      (_) => random.nextInt(16),
    ).map((value) => value.toRadixString(16)).join();
    return 'task-$suffix';
  }

  Map<String, String> _headers(String token) => {
    'Content-Type': 'application/json',
    'Authorization': 'Bearer $token',
    'X-Xiaoqi-Contract': apiContractVersion,
    'X-Xiaoqi-Release': releaseId,
  };

  Future<Map<String, dynamic>> runImportOperation(
    Map<String, Object?> body, {
    bool install = false,
    void Function(String id)? onJob,
  }) async {
    final session = _emailSessionRevision.value;
    final owner = await capabilityOwnerEmail;
    final token = await _requireToken();
    _checkCapabilitySession(session);
    final started = _checked(
      await _client
          .post(
            Uri.parse(
              '$_baseUrl/capabilities/${install ? 'install' : 'imports'}',
            ),
            headers: _headers(token),
            body: jsonEncode(body),
          )
          .timeout(
            Duration(seconds: body.containsKey('archive_base64') ? 90 : 25),
          ),
    );
    final id = started['id'].toString();
    onJob?.call(id);
    final elapsed = Stopwatch()..start();
    while (elapsed.elapsed < const Duration(minutes: 15)) {
      await Future<void>.delayed(const Duration(seconds: 2));
      final result = _checked(
        await _client
            .get(
              Uri.parse('$_baseUrl/capabilities/import-jobs/$id'),
              headers: _headers(token),
            )
            .timeout(const Duration(seconds: 25)),
      );
      if (result['status'] == 'failed' || result['status'] == 'cancelled') {
        throw StateError(result['message']?.toString() ?? '操作失败');
      }
      if (result['status'] == 'completed') {
        _checkCapabilitySession(session);
        if (result['record'] is Map) {
          await CapabilityStore.instance.applyRemote(
            CapabilityRecord.fromJson(
              result['record'],
            ).copyWith(localOwnerEmail: owner),
          );
          _installedCapabilitiesChanged();
        }
        return result;
      }
    }
    throw StateError('等待超时，操作可能仍在服务器进行。请刷新已安装列表后再重试。');
  }

  Future<Map<String, dynamic>> capabilityImportPolicy() async {
    final token = await _requireToken();
    return _checked(
      await _client
          .get(
            Uri.parse('$_baseUrl/capabilities/import-policy'),
            headers: _headers(token),
          )
          .timeout(const Duration(seconds: 20)),
    );
  }

  Future<Map<String, dynamic>> inspectCapabilityUpload({
    required String fileName,
    required List<int> bytes,
    void Function(String id)? onJob,
  }) {
    if (fileName.trim().isEmpty || bytes.isEmpty) {
      throw const FormatException('请先选择要上传的文件');
    }
    return runImportOperation({
      'file_name': fileName.trim(),
      'archive_base64': base64Encode(bytes),
    }, onJob: onJob);
  }

  Future<void> cancelImportOperation(String id) async {
    final token = await _requireToken();
    _checked(
      await _client
          .post(
            Uri.parse(
              '$_baseUrl/capabilities/import-jobs/${Uri.encodeComponent(id)}/cancel',
            ),
            headers: _headers(token),
          )
          .timeout(const Duration(seconds: 20)),
    );
  }

  Future<List<CapabilityRecord>> installedCapabilities() async {
    final session = _emailSessionRevision.value;
    final owner = await capabilityOwnerEmail;
    final token = await _requireToken();
    _checkCapabilitySession(session);
    final value = _checked(
      await _client
          .get(Uri.parse('$_baseUrl/capabilities'), headers: _headers(token))
          .timeout(const Duration(seconds: 25)),
    );
    final records = (value['items'] as List? ?? const [])
        .map(CapabilityRecord.fromJson)
        .toList();
    _checkCapabilitySession(session);
    await CapabilityStore.instance.mergeRefreshedRecords(
      records,
      ownerEmail: owner,
    );
    return records.where((r) => !r.isDeleted).toList();
  }

  // Out-of-band measurements only. They never enter Genkit tool replies.
  Future<void> recordUsageTimings(
    String task,
    String? snapshot,
    List<Map<String, Object>> events,
  ) async {
    if (!_supportsTrace || snapshot == null || events.isEmpty) return;
    final revision = _emailSessionRevision.value;
    try {
      final token = await _requireToken();
      _checkCapabilitySession(revision);
      if (!_supportsTrace) return;
      await _usageRequest(token, {
        'timing': {'task': task, 'snapshot': snapshot, 'events': events},
      });
    } on Object {
      // Offline clients still have server receipt/wait timing.
    }
  }

  Future<void> _syncUsageDirectory() async {
    try {
      final revision = _emailSessionRevision.value;
      if (!await hasLocalEmailSession) return;
      final token = await _requireToken();
      if (!_supportsTrace) return;
      _checkCapabilitySession(revision);
      final directory = await (await LearningSpaceStore.open())
          .usageDirectory();
      _checkCapabilitySession(revision);
      await _usageRequest(token, {'directory': directory, 'sync_only': true});
    } on Object {
      // Local removal is authoritative. Resend the directory on next visit.
    }
  }

  Future<Map<String, dynamic>> _usageRequest(String token, Map body) async =>
      _checked(
        await _client
            .post(
              Uri.parse('$_baseUrl/agent/usage'),
              headers: _headers(token),
              body: jsonEncode(body),
            )
            .timeout(const Duration(seconds: 20)),
      );

  Future<Map<String, dynamic>> personalUsage(
    Map<String, String> filters,
  ) async {
    final session = _emailSessionRevision.value;
    final token = await _requireToken();
    _checkCapabilitySession(session);
    if (!_supportsUsage) return {'supported': false};
    if (_supportsTrace) {
      Map? directory;
      if (!filters.containsKey('scope') &&
          !filters.containsKey('detail') &&
          !filters.containsKey('cursor')) {
        try {
          directory = await (await LearningSpaceStore.open()).usageDirectory();
        } on Object {
          /* No unverified historical names when local storage is unavailable. */
        }
      }
      _checkCapabilitySession(session);
      final data = await _usageRequest(token, {
        'filters': filters,
        'directory': ?directory,
      });
      _checkCapabilitySession(session);
      if (directory == null &&
          !filters.containsKey('scope') &&
          !filters.containsKey('detail') &&
          !filters.containsKey('cursor')) {
        data['options'] = <String, String>{};
        data['directory_missing'] = true;
      }
      return data;
    }
    if (filters.containsKey('scope') || filters.containsKey('detail')) {
      throw StateError('服务暂不支持任务诊断');
    }
    final data = _checked(
      await _client
          .get(
            Uri.parse(
              '$_baseUrl/agent/observability',
            ).replace(queryParameters: {...filters, 'view': 'usage'}),
            headers: _headers(token),
          )
          .timeout(const Duration(seconds: 20)),
    );
    _checkCapabilitySession(session);
    // The rollback server only knows historical labels. Do not present stale
    // titles as live directory entries.
    if (data['v'] != 2) return {'supported': false};
    return {
      ...data,
      'options': <String, String>{},
      'items': [
        for (final row in (data['items'] as List).whereType<Map>())
          {...row, 'title': '对话任务'},
      ],
    };
  }

  Future<Map<String, dynamic>> agentObservability() async {
    final session = _emailSessionRevision.value;
    final token = await _requireToken();
    _checkCapabilitySession(session);
    if (!_supportsAgentObservability) return {'supported': false};
    final data = _checked(
      await _client
          .get(
            Uri.parse('$_baseUrl/agent/observability'),
            headers: _headers(token),
          )
          .timeout(const Duration(seconds: 20)),
    );
    _checkCapabilitySession(session);
    return data;
  }

  Future<List<Map<String, dynamic>>> listUiExtensions() async {
    final session = _emailSessionRevision.value;
    if (!await hasLocalEmailSession) return const [];
    final token = await _requireToken();
    _checkCapabilitySession(session);
    if (!_supportsUiExtensions) return const [];
    final value = _checked(
      await _client
          .get(Uri.parse('$_baseUrl/ui-extensions'), headers: _headers(token))
          .timeout(const Duration(seconds: 20)),
    );
    _checkCapabilitySession(session);
    return (value['items'] as List)
        .map((item) => Map<String, dynamic>.from(item as Map))
        .toList(growable: false);
  }

  Future<List<Map<String, dynamic>>> readPackageRequirements(
    CapabilityRecord record,
  ) async {
    final session = _emailSessionRevision.value;
    final owner = await capabilityOwnerEmail;
    final token = await _requireToken();
    _checkCapabilitySession(session);
    if (owner == null || owner != record.localOwnerEmail) {
      throw StateError('请切换到扩展所属账号');
    }
    final data = _checked(
      await _client
          .get(
            Uri.parse(
              '$_baseUrl/capabilities/${Uri.encodeComponent(record.id)}',
            ),
            headers: _headers(token),
          )
          .timeout(const Duration(seconds: 20)),
    );
    _checkCapabilitySession(session);
    final fresh = CapabilityRecord.fromJson(data['record']);
    if (fresh.id != record.id ||
        fresh.currentVersionId != record.currentVersionId) {
      throw StateError('安装版本已变化，请重新打开详情');
    }
    return fresh.packageRequirements;
  }

  Future<void> authorizeUiExtensionAction({
    required String capabilityId,
    required String versionId,
    required String extensionId,
    required String action,
  }) async {
    final session = _emailSessionRevision.value;
    final token = await _requireToken();
    _checkCapabilitySession(session);
    if (!_supportsUiExtensions) throw StateError('当前服务端不支持界面扩展');
    final value = _checked(
      await _client
          .post(
            Uri.parse('$_baseUrl/ui-extensions/authorize-action'),
            headers: _headers(token),
            body: jsonEncode({
              'capability_id': capabilityId,
              'version_id': versionId,
              'extension_id': extensionId,
              'action': action,
            }),
          )
          .timeout(const Duration(seconds: 20)),
    );
    _checkCapabilitySession(session);
    if (value['ok'] != true) throw StateError('界面扩展操作未获授权');
  }

  Future<void> setUiExtensionGrant(
    CapabilityRecord record, {
    required int expectedRevision,
    required bool authorized,
  }) async {
    final session = _emailSessionRevision.value;
    final owner = await capabilityOwnerEmail;
    final token = await _requireToken();
    _checkCapabilitySession(session);
    if (owner == null || record.localOwnerEmail != owner) {
      throw StateError('请切换到插件所属账号后授权');
    }
    if (!_supportsUiExtensions) throw StateError('当前服务端不支持界面扩展');
    final value = _checked(
      await _client
          .put(
            Uri.parse(
              '$_baseUrl/capabilities/${Uri.encodeComponent(record.id)}/ui-grant',
            ),
            headers: _headers(token),
            body: jsonEncode({
              'version_id': record.currentVersionId,
              'authorized': authorized,
              'expected_revision': expectedRevision,
            }),
          )
          .timeout(const Duration(seconds: 20)),
    );
    _checkCapabilitySession(session);
    if (value['ok'] != true) throw StateError('界面扩展权限未保存');
    _installedCapabilitiesChanged();
  }

  void _installedCapabilitiesChanged() {
    invalidateMarketCache('capabilities');
    _uiExtensionsRevision.value++;
  }

  // Older servers may still return the retired built-in. Keep custom entries.
  static const _retiredMcpCatalogId = 'feishu';

  Future<List<McpConnectionRecord>> listMcpConnections() =>
      _marketRead('connections', (token) async {
        final session = _emailSessionRevision.value;
        final revision = _mcpListRevision;
        final value = _checked(
          await _client
              .get(
                Uri.parse('$_baseUrl/mcp/connections'),
                headers: _headers(token),
              )
              .timeout(const Duration(seconds: 20)),
        );
        final items = (value['items'] as List? ?? const [])
            .where(
              (item) =>
                  item is! Map || item['catalog_id'] != _retiredMcpCatalogId,
            )
            .toList(growable: false);
        final needsHistory =
            items.isEmpty ||
            items.any(
              (item) => item is Map && !item.containsKey('has_connected'),
            );
        final owner = needsHistory ? await capabilityOwnerEmail : null;
        _checkCapabilitySession(session);
        // Never restore a removed connection from a read that began before
        // uninstall or reauthorization. Reuse the newer request or cache.
        if (revision != _mcpListRevision) return listMcpConnections();
        if (owner != null) {
          return CapabilityStore.instance.legacyMcpConnections(owner, items);
        }
        return items.map(McpConnectionRecord.fromJson).toList(growable: false);
      }, ttl: const Duration(seconds: 30));

  Future<List<McpCatalogEntry>> listMcpCatalog() =>
      _marketRead('catalog', (token) async {
        final value = _checked(
          await _client
              .get(Uri.parse('$_baseUrl/mcp/catalog'), headers: _headers(token))
              .timeout(const Duration(seconds: 20)),
        );
        return (value['items'] as List? ?? const [])
            .map(McpCatalogEntry.fromJson)
            .where((entry) => entry.id != _retiredMcpCatalogId)
            .toList(growable: false);
      });

  // Mutations can also change a connection's status on failure. Do not reuse
  // reads started during the request or issue a write after a session switch.
  Future<Map<String, dynamic>> _changeMcpConnection(
    Future<http.Response> Function(String token) send,
  ) async {
    final session = _emailSessionRevision.value;
    final token = await _requireToken();
    _checkCapabilitySession(session);
    invalidateMarketCache('connections');
    try {
      final response = await send(token);
      _checkCapabilitySession(session);
      return _checked(response);
    } finally {
      invalidateMarketCache('connections');
    }
  }

  Future<McpConnectionRecord> installMcp(String catalogId) async {
    final value = await _changeMcpConnection(
      (token) => _client
          .post(
            Uri.parse('$_baseUrl/mcp/installations'),
            headers: _headers(token),
            body: jsonEncode({'catalog_id': catalogId}),
          )
          .timeout(const Duration(seconds: 45)),
    );
    return McpConnectionRecord.fromJson(value['connection']);
  }

  Future<Uri?> startMcpLogin(String connectionId) async =>
      (await beginMcpLogin(connectionId)).uri;

  Future<({Uri? uri, int? revision, String? attemptId})> beginMcpLogin(
    String connectionId,
  ) async {
    final value = await _changeMcpConnection(
      (token) => _client
          .post(
            Uri.parse(
              '$_baseUrl/mcp/installations/${Uri.encodeComponent(connectionId)}/login',
            ),
            headers: _headers(token),
          )
          .timeout(const Duration(seconds: 20)),
    );
    final raw = value['auth_url']?.toString();
    final attemptId = value['oauth_attempt_id'] as String?;
    if (attemptId != null && attemptId.trim().isEmpty) {
      throw const FormatException('未取得有效的授权信息，请重试。');
    }
    return (
      uri: raw == null || raw.isEmpty ? null : Uri.tryParse(raw),
      revision: value['revision'] as int?,
      attemptId: attemptId,
    );
  }

  Future<bool> cancelMcpLogin(String connectionId, String state) async {
    final result = await _changeMcpConnection(
      (token) => _client
          .post(
            Uri.parse(
              '$_baseUrl/mcp/installations/${Uri.encodeComponent(connectionId)}/login/cancel',
            ),
            headers: _headers(token),
            body: jsonEncode({'state': state}),
          )
          .timeout(const Duration(seconds: 10)),
    );
    return result['cancelled'] == true;
  }

  Future<McpConnectionRecord> reconnectMcp(String connectionId) async {
    final value = await _changeMcpConnection(
      (token) => _client
          .post(
            Uri.parse(
              '$_baseUrl/mcp/installations/${Uri.encodeComponent(connectionId)}/reconnect',
            ),
            headers: _headers(token),
          )
          .timeout(const Duration(seconds: 45)),
    );
    return McpConnectionRecord.fromJson(value['connection']);
  }

  Future<McpConnectionRecord> saveMcpConnection({
    String? id,
    int? revision,
    String? resourceMetadata,
    String? oauthHint,
    required String name,
    required String url,
    String? bearerToken,
    String? authMode,
    Map<String, dynamic>? icon,
    Map<String, dynamic>? presentation,
  }) async {
    final session = _emailSessionRevision.value;
    if (presentation != null) await _requireMarketDetails();
    _checkCapabilitySession(session);
    final value = await _changeMcpConnection(
      (token) => _client
          .post(
            Uri.parse('$_baseUrl/mcp/connections'),
            headers: _headers(token),
            body: jsonEncode({
              'id': id,
              'revision': ?revision,
              'name': name,
              'url': url,
              'bearer_token': bearerToken?.trim(),
              if (authMode == 'oauth' ||
                  authMode == 'bearer' ||
                  authMode == 'none')
                'auth_mode': authMode,
              if (authMode == 'oauth' && oauthHint != null)
                'oauth_hint': oauthHint,
              if (authMode == 'oauth' && resourceMetadata != null)
                'resource_metadata': resourceMetadata,
              'icon': ?icon,
              'presentation': ?presentation,
            }),
          )
          .timeout(const Duration(seconds: 45)),
    );
    return McpConnectionRecord.fromJson(value['connection']);
  }

  Future<Map<String, dynamic>> testMcpConnection(String id) async {
    return _changeMcpConnection(
      (token) => _client
          .post(
            Uri.parse(
              '$_baseUrl/mcp/connections/${Uri.encodeComponent(id)}/test',
            ),
            headers: _headers(token),
          )
          .timeout(const Duration(seconds: 45)),
    );
  }

  Future<List<Map<String, dynamic>>> readMcpTools(
    String id, {
    String? toolName,
  }) async {
    final session = _emailSessionRevision.value;
    final token = await _requireToken();
    await _requireMarketDetails();
    _checkCapabilitySession(session);
    final uri = Uri.parse(
      '$_baseUrl/mcp/connections/${Uri.encodeComponent(id)}/tools',
    ).replace(queryParameters: toolName == null ? null : {'name': toolName});
    final result = _checked(
      await _client
          .get(uri, headers: _headers(token))
          .timeout(const Duration(seconds: 20)),
    );
    _checkCapabilitySession(session);
    return (result['tools'] as List? ?? const [])
        .whereType<Map>()
        .map((item) => Map<String, dynamic>.from(item))
        .toList(growable: false);
  }

  Future<List<String>> resolveMcpRepository(String url) async {
    final token = await _requireToken();
    final response = _checked(
      await _client
          .post(
            Uri.parse('$_baseUrl/mcp/connection-tests'),
            headers: _headers(token),
            body: jsonEncode({'repository_url': url}),
          )
          .timeout(const Duration(seconds: 45)),
    );
    final links = response['remotes'];
    if (links is! List) {
      throw const FormatException('当前服务暂不支持解析仓库，请填写 MCP 服务地址。');
    }
    return links.whereType<String>().where((link) {
      final uri = Uri.tryParse(link);
      return uri != null &&
          uri.scheme == 'https' &&
          uri.host.isNotEmpty &&
          uri.host != 'github.com' &&
          uri.userInfo.isEmpty &&
          !uri.hasQuery &&
          !uri.hasFragment;
    }).toList();
  }

  Future<Map<String, dynamic>> testMcpConnectionDraft({
    String? id,
    required String name,
    required String url,
    String? bearerToken,
  }) async {
    final session = _emailSessionRevision.value;
    final token = await _requireToken();
    _checkCapabilitySession(session);
    return _checked(
      await _client
          .post(
            Uri.parse('$_baseUrl/mcp/connection-tests'),
            headers: _headers(token),
            body: jsonEncode({
              if (id != null) 'id': id,
              'name': name.trim(),
              'url': url.trim(),
              if (bearerToken != null) 'bearer_token': bearerToken.trim(),
            }),
          )
          .timeout(const Duration(seconds: 45)),
    );
  }

  Future<void> setMcpEnabled(
    McpConnectionRecord connection,
    bool enabled,
  ) async {
    final session = _emailSessionRevision.value;
    final token = await _requireToken();
    _checkCapabilitySession(session);
    if (!_supportsMcpVisibility || connection.revision == null) {
      throw StateError('当前服务端暂不支持切换连接状态');
    }
    try {
      _checked(
        await _client
            .patch(
              Uri.parse(
                '$_baseUrl/mcp/connections/${Uri.encodeComponent(connection.id)}/visibility',
              ),
              headers: _headers(token),
              body: jsonEncode({
                'enabled': enabled,
                'expected_revision': connection.revision,
              }),
            )
            .timeout(const Duration(seconds: 20)),
      );
      _checkCapabilitySession(session);
    } finally {
      invalidateMarketCache('connections');
    }
  }

  Future<void> deleteMcpConnection(String id) async {
    await _changeMcpConnection(
      (token) => _client
          .delete(
            Uri.parse('$_baseUrl/mcp/connections/${Uri.encodeComponent(id)}'),
            headers: _headers(token),
          )
          .timeout(const Duration(seconds: 20)),
    );
  }

  Future<void> manageInstallation(
    CapabilityRecord record, {
    bool? enabled,
    bool? showInMenu,
    bool uninstall = false,
  }) async {
    invalidateMarketCache('capabilities');
    final session = _emailSessionRevision.value;
    final owner = await capabilityOwnerEmail;
    final token = await _requireToken();
    _checkCapabilitySession(session);
    if (record.localOwnerEmail != null && record.localOwnerEmail != owner) {
      throw StateError('请切换到扩展所属账号后管理');
    }
    final uri = Uri.parse(
      '$_baseUrl/capabilities/${Uri.encodeComponent(record.id)}${uninstall ? '?expected_revision=${record.cloudRevision}' : '/visibility'}',
    );
    final response = uninstall
        ? await _client
              .delete(uri, headers: _headers(token))
              .timeout(const Duration(seconds: 20))
        : await _client
              .patch(
                uri,
                headers: _headers(token),
                body: jsonEncode({
                  'expected_revision': record.cloudRevision,
                  'enabled': ?enabled,
                  'show_in_menu': ?showInMenu,
                }),
              )
              .timeout(const Duration(seconds: 20));
    final result = _checked(response);
    _checkCapabilitySession(session);
    _installedCapabilitiesChanged();
    if (uninstall) {
      await CapabilityStore.instance.applyRemote(
        record.copyWith(
          deletedAt: DateTime.now(),
          localOwnerEmail: owner,
          cloudRevision:
              (result['cloud_revision'] as num?)?.toInt() ??
              record.cloudRevision + 1,
        ),
      );
    } else if (result['record'] is Map) {
      await CapabilityStore.instance.applyRemote(
        _preserveLocalVersionFiles(
          CapabilityRecord.fromJson(
            result['record'],
          ).copyWith(localOwnerEmail: owner),
          record,
        ),
      );
    }
  }

  Future<List<Map<String, dynamic>>> skillMarket() => _marketRead(
    'publications',
    (token) async {
      final value = _checked(
        await _client
            .get(Uri.parse('$_baseUrl/skill-market'), headers: _headers(token))
            .timeout(const Duration(seconds: 180)),
      );
      return (value['items'] as List? ?? [])
          .whereType<Map>()
          .where((item) => !isRetiredOfficialPublication(item['id']))
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
    },
  );

  Future<List<Map<String, dynamic>>> pendingMarketReviews() async {
    final data = await _marketReviewRequest();
    final rows = data['items'];
    if (rows is! List) throw const FormatException('暂时无法读取待复核作品。');
    return rows.whereType<Map<String, dynamic>>().toList();
  }

  Future<Map<String, dynamic>> reviewMarketWork(
    String digest, {
    required String decision,
  }) {
    if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(digest) ||
        !const {'preview', 'approve', 'reject'}.contains(decision)) {
      throw const FormatException('无效的复核请求。');
    }
    return _marketReviewRequest(digest: digest, decision: decision);
  }

  // Never cache private evidence or reuse it for another account.
  Future<Map<String, dynamic>> _marketReviewRequest({
    String? digest,
    String? decision,
  }) async {
    final revision = _emailSessionRevision.value;
    final owner = await _readBetaSession();
    if (owner == null || owner.role != 'owner') {
      throw StateError('当前账号没有市场复核权限。');
    }
    final token = await _authenticatedEmailToken(
      expectedAuthorization: 'Bearer ${owner.token}',
    );
    _checkCapabilitySession(revision);
    final base = '$_baseUrl/market-reviews';
    final response =
        await (digest == null
                ? _client.get(Uri.parse(base), headers: _headers(token))
                : _client.post(
                    Uri.parse('$base/$digest'),
                    headers: _headers(token),
                    body: jsonEncode({'decision': decision}),
                  ))
            .timeout(const Duration(seconds: 30));
    final current = await _readBetaSession();
    _checkCapabilitySession(revision);
    if (current?.role != 'owner' ||
        current?.token != token ||
        response.statusCode == 403 ||
        response.statusCode == 401) {
      throw StateError('当前账号没有市场复核权限。');
    }
    final result = _checked(response);
    if (decision == 'approve' && result['status'] == 'published') {
      invalidateMarketCache('publications');
    }
    return result;
  }

  Future<Map<String, dynamic>> submitMarketWork(
    String id, {
    String? digest,
    String? authorshipProof,
  }) async {
    final session = _emailSessionRevision.value;
    final token = await _requireToken();
    _checkCapabilitySession(session);
    if (digest != null && digest.trim().isEmpty) {
      throw const FormatException('请重新预览公开内容');
    }
    final value = _checked(
      await _client
          .post(
            Uri.parse(
              '$_baseUrl/skill-market/${Uri.encodeComponent(id)}/publish',
            ),
            headers: _headers(token),
            body: jsonEncode(
              digest == null
                  ? {'preview': true}
                  : {
                      'digest': digest,
                      'confirm_original': true,
                      'authorship_proof': ?authorshipProof,
                    },
            ),
          )
          .timeout(const Duration(seconds: 45)),
    );
    _checkCapabilitySession(session);
    if (value['status'] == 'published') invalidateMarketCache('publications');
    return value;
  }

  Future<Map<String, dynamic>> skillMarketDetail(String id) async {
    final token = await _requireToken();
    final value = _checked(
      await _client
          .get(
            Uri.parse('$_baseUrl/skill-market/${Uri.encodeComponent(id)}'),
            headers: _headers(token),
          )
          .timeout(const Duration(seconds: 30)),
    );
    return Map<String, dynamic>.from(value['publication'] as Map);
  }

  CapabilityRecord _preserveLocalVersionFiles(
    CapabilityRecord remote,
    CapabilityRecord local,
  ) {
    final localVersions = {
      for (final version in local.versions) version.id: version,
    };
    final versions = remote.versions
        .map((version) {
          final previous = localVersions[version.id];
          if (previous == null) return version;
          return CapabilityVersion(
            id: version.id,
            number: version.number,
            content: previous.content.isNotEmpty
                ? previous.content
                : version.content,
            contentHash: version.contentHash,
            createdAt: version.createdAt,
            parentVersionId:
                version.parentVersionId ?? previous.parentVersionId,
            versionLabel: version.versionLabel ?? previous.versionLabel,
            capabilityRelease:
                version.capabilityRelease ?? previous.capabilityRelease,
            files: previous.files.isNotEmpty ? previous.files : version.files,
            components: version.components.isNotEmpty
                ? version.components
                : previous.components,
          );
        })
        .toList(growable: false);
    return remote.copyWith(versions: versions);
  }

  Future<CapabilityRecord> syncAuthoredSkill(CapabilityRecord record) async {
    invalidateMarketCache('capabilities');
    final revision = _emailSessionRevision.value;
    final owner = await capabilityOwnerEmail;
    if (record.localOwnerEmail != null && record.localOwnerEmail != owner) {
      throw StateError('请切换到扩展所属账号后同步');
    }
    final token = await _requireToken();
    if (_hasNewMarketFields(record.presentation)) await _requireMarketDetails();
    _checkCapabilitySession(revision);
    final Map<String, dynamic> value;
    try {
      value = _checked(
        await _client
            .post(
              Uri.parse('$_baseUrl/capabilities/sync'),
              headers: _headers(token),
              body: jsonEncode({
                'record': record.toJson(),
                'expected_revision': record.cloudRevision,
              }),
            )
            .timeout(const Duration(seconds: 45)),
      );
    } catch (error) {
      final failure = capabilitySyncFailureFor(error);
      if (failure != null) {
        _checkCapabilitySession(revision);
        await CapabilityStore.instance.applyCapabilitySyncResult(
          record,
          failure: failure,
        );
      }
      rethrow;
    }
    _checkCapabilitySession(revision);
    final saved = _preserveLocalVersionFiles(
      CapabilityRecord.fromJson(
        value['record'],
      ).copyWith(localOwnerEmail: owner, syncState: CapabilitySyncState.synced),
      record,
    );
    await CapabilityStore.instance.applyRemote(saved);
    _installedCapabilitiesChanged();
    return saved;
  }

  Future<CapabilityRecord> installMarketSkill(
    String id,
    int revision, {
    CapabilityRecord? expectedInstallation,
  }) async {
    invalidateMarketCache('capabilities');
    final session = _emailSessionRevision.value;
    final owner = await capabilityOwnerEmail;
    final token = await _requireToken();
    _checkCapabilitySession(session);
    if (expectedInstallation?.localOwnerEmail != null &&
        expectedInstallation!.localOwnerEmail != owner) {
      throw StateError('请切换到扩展所属账号后更新');
    }
    final value = _checked(
      await _client
          .post(
            Uri.parse(
              '$_baseUrl/skill-market/${Uri.encodeComponent(id)}/install',
            ),
            headers: _headers(token),
            body: jsonEncode({
              'publication_revision': revision,
              if (expectedInstallation != null)
                'expected_revision': expectedInstallation.cloudRevision,
            }),
          )
          .timeout(const Duration(seconds: 45)),
    );
    _checkCapabilitySession(session);
    final saved = CapabilityRecord.fromJson(
      value['record'],
    ).copyWith(localOwnerEmail: owner);
    await CapabilityStore.instance.applyRemote(saved);
    _installedCapabilitiesChanged();
    return saved;
  }

  Future<Map<String, dynamic>> checkOfficialMarketUpdate(String id) async {
    invalidateMarketCache('publications');
    final token = await _requireToken();
    final value = _checked(
      await _client
          .post(
            Uri.parse(
              '$_baseUrl/skill-market/${Uri.encodeComponent(id)}/check-update',
            ),
            headers: _headers(token),
          )
          .timeout(const Duration(seconds: 60)),
    );
    invalidateMarketCache('publications');
    return Map<String, dynamic>.from(value['publication'] as Map);
  }

  Future<CapabilityRecord> setInstalledCapabilityVersion(
    CapabilityRecord record,
    String versionId,
  ) async {
    invalidateMarketCache('capabilities');
    final session = _emailSessionRevision.value;
    final owner = await capabilityOwnerEmail;
    final token = await _requireToken();
    _checkCapabilitySession(session);
    if (record.localOwnerEmail != null && record.localOwnerEmail != owner) {
      throw StateError('请切换到扩展所属账号后更改版本');
    }
    final store = CapabilityStore.instance;
    if (record.origin == 'local') {
      final latest = await store.findForOwner(record.id, owner);
      _checkCapabilitySession(session);
      if (latest == null ||
          latest.syncState != CapabilitySyncState.synced ||
          latest.cloudRevision != record.cloudRevision ||
          latest.currentVersionId != record.currentVersionId) {
        throw StateError('本机作品有变化，请同步后再切换版本');
      }
    }
    final value = _checked(
      await _client
          .post(
            Uri.parse(
              '$_baseUrl/capabilities/${Uri.encodeComponent(record.id)}/version',
            ),
            headers: _headers(token),
            body: jsonEncode({
              'expected_revision': record.cloudRevision,
              'version_id': versionId,
            }),
          )
          .timeout(const Duration(seconds: 30)),
    );
    _checkCapabilitySession(session);
    final saved = _preserveLocalVersionFiles(
      CapabilityRecord.fromJson(
        value['record'],
      ).copyWith(localOwnerEmail: owner),
      record,
    );
    await store.mergeRefreshedRecords([saved], ownerEmail: owner);
    _installedCapabilitiesChanged();
    return saved;
  }

  Future<CapabilityDraft> syncAuthoringDraft(CapabilityDraft draft) {
    final key = '${draft.cloudOwnerEmail}/${draft.id}';
    final previous = _draftUploads[key] ?? Future<void>.value();
    final operation = previous.then((_) => _syncAuthoringDraft(draft));
    final tail = operation.then<void>(
      (_) {},
      onError: (Object _, StackTrace __) {},
    );
    _draftUploads[key] = tail;
    unawaited(
      tail.then((_) {
        if (identical(_draftUploads[key], tail)) _draftUploads.remove(key);
      }),
    );
    return operation;
  }

  Future<CapabilityDraft?> readAuthoringDraft(String id) async {
    final session = _emailSessionRevision.value;
    final token = await _requireToken();
    final owner = await signedInAccountId;
    _checkCapabilitySession(session);
    final value = _checked(
      await _client
          .get(Uri.parse('$_baseUrl/drafts'), headers: _headers(token))
          .timeout(const Duration(seconds: 20)),
    );
    if (await _readDeviceToken() != token) {
      throw StateError('账号已变化，请重新读取草稿');
    }
    _checkCapabilitySession(session);
    for (final item in (value['items'] as List? ?? []).whereType<Map>()) {
      if (item['id'] == id && item['deleted_at'] == null) {
        final remote = CapabilityDraft.fromJson(
          item,
        ).copyWith(cloudOwnerEmail: owner);
        return remote.copyWith(lastSyncedHash: skillDraftFingerprint(remote));
      }
    }
    return null;
  }

  Future<void> syncDraftDeletion(CapabilityDraft draft) async {
    final revision = _emailSessionRevision.value;
    final token = await _requireToken();
    if (await signedInAccountId != draft.cloudOwnerEmail) {
      throw StateError('请切换到草稿所属账号后同步');
    }
    _checkCapabilitySession(revision);
    return _sendDraftDeletion(token, draft.id, draft.cloudOwnerEmail ?? '');
  }

  Future<void> _sendDraftDeletion(String token, String id, String owner) async {
    final session = _emailSessionRevision.value;
    final response = await _client
        .delete(
          Uri.parse('$_baseUrl/drafts/${Uri.encodeComponent(id)}'),
          headers: _headers(token),
        )
        .timeout(const Duration(seconds: 20));
    if (response.statusCode != 404) _checked(response);
    _checkCapabilitySession(session);
    await CapabilityStore.instance.completeDraftDeletion(id, owner);
  }

  Future<CapabilityDraft> _syncAuthoringDraft(CapabilityDraft requested) async {
    final store = CapabilityStore.instance;
    final session = _emailSessionRevision.value;
    var draft = requested;
    try {
      final token = await _requireToken();
      final owner = await signedInAccountId;
      _checkCapabilitySession(session);
      if (requested.cloudOwnerEmail != owner) throw StateError('请切换到草稿所属账号后同步');
      if (await store.isDraftDeleted(requested.id)) {
        throw const SkillDraftConflict(null, deleted: true);
      }
      draft =
          (await store.authoringDrafts(
            owner,
          )).where((item) => item.id == requested.id).firstOrNull ??
          requested;
      if (draft.kind != requested.kind) throw StateError('草稿类型已变化，已保留本机内容');
      if (_hasNewMarketFields(draft.presentation))
        await _requireMarketDetails();
      if (draft.syncIssue == DraftSyncIssue.conflict ||
          draft.syncIssue == DraftSyncIssue.deleted ||
          draft.cloudRevision > 0 &&
              draft.lastSyncedHash == skillDraftFingerprint(draft)) {
        final remote = await readAuthoringDraft(draft.id);
        _checkCapabilitySession(session);
        if (remote == null) throw const SkillDraftConflict(null, deleted: true);
        if (skillDraftFingerprint(remote) == skillDraftFingerprint(draft)) {
          return await store.applySyncedAuthoringDraft(draft, remote);
        }
        if (skillDraftFingerprint(remote) != draft.lastSyncedHash) {
          throw SkillDraftConflict(remote);
        }
        draft = draft.copyWith(
          cloudRevision: remote.cloudRevision,
          syncIssue: DraftSyncIssue.none,
        );
      }
      Future<http.Response> upload(CapabilityDraft value) => _client
          .put(
            Uri.parse('$_baseUrl/drafts'),
            headers: _headers(token),
            body: jsonEncode({
              'draft': value.toJson(includeLocalMetadata: false),
              'expected_revision': value.cloudRevision,
            }),
          )
          .timeout(const Duration(seconds: 45));
      var response = await upload(draft);
      if (await _readDeviceToken() != token) {
        throw StateError('账号已变化，草稿仍保留在原账号');
      }
      _checkCapabilitySession(session);
      if (response.statusCode == 409) {
        final error = _decode(response)['error'];
        final current = error is Map ? error['current'] : null;
        if (current is Map && current['deleted_at'] == null) {
          final remote = CapabilityDraft.fromJson(
            current,
          ).copyWith(cloudOwnerEmail: owner);
          if (skillDraftFingerprint(remote) == skillDraftFingerprint(draft)) {
            return await store.applySyncedAuthoringDraft(
              draft,
              remote.copyWith(lastSyncedHash: skillDraftFingerprint(remote)),
            );
          }
          if (draft.lastSyncedHash == skillDraftFingerprint(remote)) {
            // Only metadata changed remotely; the user's edit can be safely rebased once.
            draft = draft.copyWith(cloudRevision: remote.cloudRevision);
            response = await upload(draft);
          }
        }
        if (response.statusCode == 409) {
          final latestError = _decode(response)['error'];
          final latest = latestError is Map ? latestError['current'] : null;
          throw SkillDraftConflict(
            latest is Map && latest['deleted_at'] == null
                ? CapabilityDraft.fromJson(
                    latest,
                  ).copyWith(cloudOwnerEmail: owner)
                : null,
            deleted: latest is Map && latest['deleted_at'] != null,
          );
        }
      }
      final value = _checked(response);
      if (await _readDeviceToken() != token) {
        throw StateError('账号已变化，草稿仍保留在原账号');
      }
      final saved = CapabilityDraft.fromJson(
        value['draft'],
      ).copyWith(cloudOwnerEmail: owner);
      _checkCapabilitySession(session);
      return await store.applySyncedAuthoringDraft(
        draft,
        saved.copyWith(lastSyncedHash: skillDraftFingerprint(saved)),
      );
    } catch (error) {
      _checkCapabilitySession(session);
      await store.markDraftSyncIssue(
        draft,
        error is SkillDraftConflict
            ? error.deleted
                  ? DraftSyncIssue.deleted
                  : DraftSyncIssue.conflict
            : DraftSyncIssue.network,
      );
      rethrow;
    }
  }

  Future<CapabilityDraft> inspectedSkillDraft(
    String inspectionId,
    String candidateId,
  ) async {
    final session = _emailSessionRevision.value;
    final owner = await signedInAccountId;
    final token = await _requireToken();
    _checkCapabilitySession(session);
    final value = _checked(
      await _client
          .get(
            Uri.parse(
              '$_baseUrl/capabilities/imports/${Uri.encodeComponent(inspectionId)}/draft',
            ).replace(queryParameters: {'candidate': candidateId}),
            headers: _headers(token),
          )
          .timeout(const Duration(seconds: 30)),
    );
    _checkCapabilitySession(session);
    return CapabilityDraft.fromJson(
      value['draft'],
    ).copyWith(cloudOwnerEmail: owner);
  }

  Map<String, dynamic> _checked(http.Response response) {
    if (response.statusCode < 200 || response.statusCode >= 300) {
      Map<String, dynamic> decoded;
      try {
        decoded = _decode(response);
      } on StateError {
        decoded = const {};
      }
      final serverError = decoded['error'];
      final maintenance =
          response.statusCode == 503 &&
          (serverError is Map && serverError['code'] == 'service_maintenance' ||
              response.body == 'Service updating. Please retry shortly.');
      throw CapabilityCloudResponseError(
        response.statusCode,
        maintenance
            ? '服务更新中，请稍后重试'
            : _errorMessage(decoded, '云端请求失败', statusCode: response.statusCode),
        code: serverError is Map ? serverError['code']?.toString() : null,
        retryAfter: CapabilityCloudResponseError.parseRetryAfter(
          response.headers['retry-after'],
        ),
      );
    }
    return _decode(response);
  }

  Map<String, dynamic> _decode(http.Response response) {
    Object? value;
    try {
      value = jsonDecode(utf8.decode(response.bodyBytes));
    } on FormatException {
      throw StateError('云端返回格式无效（HTTP ${response.statusCode}），请检查服务地址或稍后重试');
    }
    if (value is! Map) throw StateError('云端返回格式无效');
    return value.cast<String, dynamic>();
  }

  String _errorMessage(
    Map<String, dynamic> value,
    String fallback, {
    int? statusCode,
  }) {
    final error = value['error'];
    String? message;
    if (error is Map) {
      message = error['message']?.toString();
    } else if (error is String) {
      message = error;
    } else {
      message = value['message']?.toString() ?? value['Message']?.toString();
    }
    if (message != null && message.trim().isNotEmpty) return message.trim();
    return statusCode == null ? fallback : '$fallback（HTTP $statusCode）';
  }
}
