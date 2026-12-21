import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'agent_skill_authoring.dart';
import 'capability_import_service.dart';
import 'capability_import_jobs.dart';
import 'capability_installation_state.dart';
import 'personal_tool_service.dart' show PersonalToolService;
import 'capability_keywords.dart';
import 'capability_scope.dart';
import 'artifact_context.dart';
import 'release.dart';
import 'chat_share_page.dart';
import 'execution_limits.dart';
import 'skill_market.dart';
import 'scheduled_tasks.dart';
import 'capability_review.dart';
import 'ui_extension_service.dart';
import 'package_dependencies.dart';
import 'companion_annotation_sync.dart';

import 'package:crypto/crypto.dart';
import 'package:genkit/experimental.dart'
    show
        Agent,
        AgentInput,
        AgentOutput,
        AgentInit,
        AgentFinishReason,
        AgentFnOptions,
        AgentResult,
        AgentStreamChunk,
        Artifact,
        GenkitAgents,
        SessionRunner,
        SessionSnapshot,
        SessionState,
        SnapshotStatus,
        TurnResult;
import 'package:genkit/genkit.dart'
    show
        Action,
        CancellationController,
        Genkit,
        GenkitException,
        Message,
        ModelResponseChunk,
        Part,
        PartExtension,
        Role,
        StatusCode,
        TextPart,
        ToolRequestPart,
        ToolResponse,
        ToolResponsePart;
import 'package:genkit/io.dart' show GenkitRouter, RequestData;
import 'package:genkit_shelf/genkit_shelf.dart' show GenkitRouterShelf;
import 'package:mailer/mailer.dart' hide Message;
import 'package:mailer/mailer.dart' as mailer;
import 'package:mailer/smtp_server.dart';
import 'package:shelf/shelf.dart';
import 'package:shelf_router/shelf_router.dart';
import 'package:uuid/uuid.dart';

import 'account_profile.dart';
import 'app_homepage.dart';
import 'agent_documents.dart';
import 'agent_runtime.dart';
import 'note_device_tools.dart' show manageNotesTool, noteDeviceInterrupt;
import 'note_visual_review.dart';
import 'package:pi_resources/note_canvas.dart';
import 'package:pi_resources/note_templates.dart';
import 'agent_tool_protocol.dart';
import 'device_memory_context.dart';
import 'package:pi_resources/builtin_catalog.dart';
import 'package:pi_resources/memory.dart';
import 'package:pi_resources/app_actions.dart';
import 'package:pi_resources/tool_interrupts.dart';
import 'beta_auth.dart';
import 'task_delivery_retention.dart';
import 'book_metadata_service.dart';
import 'book_search_plugin.dart';
import 'book_search_service.dart';
import 'builtin_capability_skills.dart';
import 'tool_menu_preferences.dart';
import 'reading_discussion_summaries.dart';
import 'reading_book_evidence.dart';
import 'public_agent_process.dart';
import 'public_agent_transport.dart';
import 'attachment_service.dart';
import 'chat_annotation_images.dart';
import 'chat_completion_service.dart';
import 'agent_context_budget.dart';
import 'history_context.dart';
import 'package:pi_resources/context_compression.dart';
import 'agent_turn_observation.dart';
import 'agent_usage.dart';
import 'usage_trace.dart';
import 'usage_dashboard.dart';
import 'agent_background.dart';
import 'model_limits.dart';
import 'code_execution_service.dart';
import 'web_service.dart';
import 'image_service.dart';
import 'mcp_connection_service.dart';
import 'mcp_app_surface.dart';
import 'tool_execution.dart';
import 'store.dart';
import 'task_delivery_artifacts.dart';
import 'official_catalog.dart';
import 'official_tools.dart';
import 'capability_share.dart';

const _remoteAgentTurnMetadataKey = 'xiaoqi_agent_turn';
const _materialSourceSnapshot = 'xiaoqi_material_source_snapshot';
const _readingDiscussionVersionsKey = '_reading_discussion_source_versions';
const _readingDiscussionTaskContextKey = '_reading_discussion_task_context';
const _readingAuthorizationHeader = 'x-xiaoqi-reading-authorization';
const _readingBindingHeader = 'x-xiaoqi-reading-binding';
const _readingBindingActiveHeader = 'x-xiaoqi-reading-binding-active';
final _deepSeekApiKey = Platform.environment['DEEPSEEK_API_KEY'] ?? '';
final _deepSeekBaseUrl =
    Platform.environment['DEEPSEEK_SEARCH_BASE_URL']?.trim().isNotEmpty == true
    ? Platform.environment['DEEPSEEK_SEARCH_BASE_URL']!.trim()
    : 'https://api.deepseek.com/v1';

({String code, String message, String details}) _taskFailurePresentation(
  Object error, {
  required bool imageGeneration,
}) {
  if (ModelContextLimitExceeded.matches(error)) {
    return (
      code: ModelContextLimitExceeded.code,
      message: ModelContextLimitExceeded.guidance,
      details: ModelContextLimitExceeded.guidance,
    );
  }
  final details = error is ImageProviderException
      ? _redactTaskError(
          [
            error.toString(),
            if (error.providerMessage != null) error.providerMessage!,
            if (error.providerCode != null) error.providerCode!,
            if (error.requestId != null) 'Request id: ${error.requestId}',
          ].join(' '),
        )
      : _redactTaskError(error.toString());
  final normalized = details.toLowerCase();
  final isArkFailure =
      normalized.contains('seedream') ||
      normalized.contains('生图服务') ||
      normalized.contains('生图结果') ||
      normalized.contains('ark');
  final accountOverdue = RegExp(
    r'(overdue balance|balance.{0,16}overdue|account.{0,24}overdue|past[- ]due|outstanding balance|insufficient balance|账户欠费|账户逾期|余额不足|欠费)',
  ).hasMatch(normalized);

  if (accountOverdue && isArkFailure) {
    return (
      code: 'ark_account_overdue',
      message: '图片生成失败：火山引擎 Ark 账户存在逾期欠款，Seedream 已拒绝请求。请在火山引擎控制台结清欠款后重试。',
      details: details,
    );
  }
  if (accountOverdue) {
    return (
      code: 'text_model_billing_required',
      message: '任务失败：文字模型服务提示账户欠费或余额不足，请在对应服务商控制台处理账单后重试。',
      details: details,
    );
  }

  if (imageGeneration &&
      error is ImageProviderException &&
      error.category == 'image_policy_blocked') {
    return (
      code: 'image_policy_blocked',
      message:
          '图片内容被当前供应商的安全或版权策略拒绝；文字内容已经完成。'
          '请改为描述需要表达的概念、结构或过程，避免要求生成真人相似肖像。',
      details: details,
    );
  }

  if (imageGeneration && normalized.contains('ark_api_key')) {
    return (
      code: 'ark_not_configured',
      message:
          '图片生成失败：服务端没有配置火山引擎 Ark 密钥（ARK_API_KEY）。'
          '请在实际连接的 API 服务器配置密钥并重启服务。',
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
  ).firstMatch(details)?.group(1);
  final statusCode = status == null ? null : int.tryParse(status);
  if (imageGeneration && status != null && isArkFailure) {
    final providerDetail = RegExp(
      r'生图服务返回错误\s*\(\d{3}\)\s*:\s*(.+)$',
      caseSensitive: false,
    ).firstMatch(details)?.group(1);
    if (statusCode == 401 || statusCode == 403) {
      return (
        code: 'ark_auth_failed',
        message:
            '图片生成失败：Seedream 拒绝了服务器凭据（HTTP $status）。'
            '请检查 Ark API Key、模型权限和服务端配置。',
        details: details,
      );
    }
    if (statusCode == 429) {
      return (
        code: 'ark_rate_limited',
        message: '图片生成失败：Seedream 当前限流或额度不足（HTTP 429），请稍后查看 Ark 配额。',
        details: details,
      );
    }
    if (statusCode == 400) {
      return (
        code: 'ark_request_rejected',
        message:
            '图片生成失败：Seedream 拒绝了请求（HTTP 400）。'
            '${providerDetail == null ? '' : '\n原因：$providerDetail'}',
        details: details,
      );
    }
    if (statusCode != null && statusCode >= 500) {
      return (
        code: 'ark_server_error',
        message: '图片生成失败：Seedream 服务端暂时异常（HTTP $status），请稍后再试。',
        details: details,
      );
    }
  }
  if (imageGeneration && statusCode != null) {
    if (statusCode == 401 || statusCode == 403) {
      return (
        code: 'text_model_auth_failed',
        message: '图片任务未能启动：负责理解描述的文字模型鉴权失败（HTTP $statusCode）。',
        details: details,
      );
    }
    if (statusCode == 429) {
      return (
        code: 'text_model_rate_limited',
        message: '图片任务未能启动：负责理解描述的文字模型限流或额度不足（HTTP 429）。',
        details: details,
      );
    }
    if (statusCode == 400) {
      return (
        code: 'text_model_request_rejected',
        message: '图片任务未能启动：负责理解描述的文字模型拒绝了请求（HTTP 400）。',
        details: details,
      );
    }
    if (statusCode >= 500) {
      return (
        code: 'upstream_server_error',
        message: '图片任务失败：上游模型服务暂时异常（HTTP $statusCode）。',
        details: details,
      );
    }
  }
  if (!imageGeneration && statusCode != null) {
    if (statusCode == 401 || statusCode == 403) {
      return (
        code: 'text_model_auth_failed',
        message: '任务失败：文字模型服务拒绝了服务器凭据或当前模型权限（HTTP $statusCode）。',
        details: details,
      );
    }
    if (statusCode == 429) {
      return (
        code: 'text_model_rate_limited',
        message: '任务失败：文字模型服务当前限流或额度不足（HTTP 429）。',
        details: details,
      );
    }
    if (statusCode >= 500) {
      return (
        code: 'text_model_server_error',
        message: '任务失败：文字模型服务暂时异常（HTTP $statusCode）。',
        details: details,
      );
    }
  }
  if (normalized.contains('timeout') || normalized.contains('超时')) {
    final isArkFailure =
        normalized.contains('seedream') ||
        normalized.contains('生图服务') ||
        normalized.contains('生图结果') ||
        normalized.contains('ark');
    return (
      code: imageGeneration ? 'image_generation_timeout' : 'task_timeout',
      message: imageGeneration && isArkFailure
          ? '图片生成请求超时。服务端没有自动重试；结果可能未知，请确认 Ark 任务状态后再重试。'
          : imageGeneration
          ? '图片任务等待文字模型响应超时。请检查文字模型服务状态后再试。'
          : '任务等待超时，请检查服务端任务状态后再重试。',
      details: details,
    );
  }
  if (normalized.contains('socketexception') ||
      normalized.contains('clientexception') ||
      normalized.contains('failed host lookup')) {
    final isArkFailure =
        normalized.contains('seedream') ||
        normalized.contains('生图服务') ||
        normalized.contains('生图结果') ||
        normalized.contains('ark');
    return (
      code: imageGeneration ? 'ark_network_error' : 'task_network_error',
      message: imageGeneration && isArkFailure
          ? '图片生成失败：服务端无法连接 Seedream。请检查服务器出网、DNS 和 Ark API 地址。'
          : imageGeneration
          ? '图片任务未能启动：服务端无法连接负责理解描述的文字模型。请检查模型地址和服务器网络。'
          : '任务失败：服务端无法连接上游服务，请检查网络连接。',
      details: details,
    );
  }

  final summary = details.isEmpty ? '服务端没有提供错误详情。' : details;
  return (
    code: imageGeneration ? 'image_generation_failed' : 'agent_task_failed',
    message: imageGeneration ? '图片生成失败：$summary' : '任务执行失败：$summary',
    details: details,
  );
}

String _redactTaskError(String value) {
  var safe = value.replaceAll(
    RegExp(r'Bearer\s+\S+', caseSensitive: false),
    'Bearer [已隐藏]',
  );
  for (final entry in Platform.environment.entries) {
    if (entry.key.contains('KEY') ||
        entry.key.contains('TOKEN') ||
        entry.key.contains('PASSWORD') ||
        entry.key.contains('PEPPER')) {
      final secret = entry.value;
      if (secret.length >= 8) safe = safe.replaceAll(secret, '[已隐藏]');
    }
  }
  safe = safe.replaceAll(
    RegExp(r'\b(?:ark|sk)-[A-Za-z0-9_-]{12,}\b', caseSensitive: false),
    '[密钥已隐藏]',
  );
  return safe.length <= 320 ? safe : '${safe.substring(0, 320)}…';
}

class XiaoqiApi {
  XiaoqiApi(
    this.store,
    this.runtime, {
    ChatCompletionService? chatCompletions,
    WebService? webFetch,
    AttachmentService? attachments,
    BookMetadataService? bookMetadata,
    Future<Map<String, dynamic>> Function(CloudStore)? officialCatalogRefresher,
  }) : chatCompletions = chatCompletions ?? ChatCompletionService(),
       _attachments = attachments,
       _bookMetadata = bookMetadata ?? BookMetadataService(),
       _officialCatalogRefresher =
           officialCatalogRefresher ?? refreshOfficialCatalog,
       webFetch =
           webFetch ??
           WebService(
             tinyFishKey: Platform.environment['TINYFISH_API_KEY'] ?? '',
             deepSeekKey: _deepSeekApiKey,
             deepSeekBaseUrl: _deepSeekBaseUrl,
           ) {
    importJobs = runtime is GenkitXiaoqiAgentRuntime
        ? (runtime as GenkitXiaoqiAgentRuntime).capabilityImportJobs
        : CapabilityImportJobs(
            store,
            CapabilityImportService(
              store,
              prepareDependencies: DockerCodeExecutionService(
                store,
              ).prepareDependencies,
            ),
          );
    importJobs.recoverInterrupted();
    _agentRouter = GenkitRouter();
    final genkit = Genkit();
    _remoteAgent = genkit.defineCustomAgent<Map<String, dynamic>>(
      name: 'xiaoqi_chat_agent',
      store: CloudSessionStore(store),
      fn: _runRemoteAgent,
    );
    final originalAction = _remoteAgent.action;
    final cancellableAction =
        Action<AgentInput, AgentOutput, AgentStreamChunk, AgentInit>(
          name: originalAction.name,
          actionType: originalAction.actionType,
          inputSchema: originalAction.inputSchema,
          outputSchema: originalAction.outputSchema,
          streamSchema: originalAction.streamSchema,
          initSchema: originalAction.initSchema,
          metadata: originalAction.metadata,
          fn: (input, ctx) async {
            await _requireResumeIntent(input, ctx.init, ctx.context);
            final replay = await _explicitInterruptedInput(
              input,
              ctx.init,
              ctx.context,
            );
            var firstInput = true;
            final controller = CancellationController();
            final invocationId = const Uuid().v4();
            _agentInvocations[invocationId] = controller;
            final unlink = ctx.cancel?.link(controller);
            try {
              return (await originalAction.run(
                replay?.$1 ?? input,
                inputStream: replay == null
                    ? ctx.inputStream
                    : ctx.inputStream?.map((next) {
                        if (!firstInput) return next;
                        firstInput = false;
                        return replay.$1;
                      }),
                init: replay?.$2 ?? ctx.init,
                context: {
                  ...?ctx.context,
                  '_agent_invocation_id': invocationId,
                  if (replay != null) '_explicit_replay_task': replay.$3,
                },
                onChunk: ctx.streamingRequested ? ctx.sendChunk : null,
                cancel: controller.token,
              )).result;
            } finally {
              unlink?.call();
              _agentInvocations.remove(invocationId);
            }
          },
        );
    _agentRouter.addAction(
      cancellableAction,
      path: '/v1/agent/chat',
      contextProvider: _agentRequestContext,
    );
    _agentRouter.addAction(
      _remoteAgent.getSnapshotDataAction,
      path: '/v1/agent/chat/getSnapshot',
      contextProvider: _agentRequestContext,
    );
    Map<String, dynamic> discussionContext(RequestData request) => {
      ..._agentRequestContext(request),
      '_reading_discussion': true,
    };
    _agentRouter.addAction(
      cancellableAction,
      path: '/v1/agent/reading-discussion',
      contextProvider: (request) {
        final context = discussionContext(request);
        if (!_officialTools.enabled(readingPluginId)) {
          throw GenkitException(
            '超级阅读插件已停用',
            status: StatusCode.permissionDenied,
          );
        }
        return context;
      },
    );
    _agentRouter.addAction(
      _remoteAgent.getSnapshotDataAction,
      path: '/v1/agent/reading-discussion/getSnapshot',
      contextProvider: discussionContext,
    );
    final explanation = genkit.defineCustomAgent<Map<String, dynamic>>(
      name: 'xiaoqi_reading_explanation',
      fn: _runReadingExplanation,
    );
    _agentRouter.addAction(
      explanation.action,
      path: '/v1/agent/reading-explanation',
      contextProvider: _agentRequestContext,
    );
    _taskLeaseTimer = Timer.periodic(const Duration(seconds: 10), (_) {
      _pauseExpiredTaskLeases();
      _recoverDueTasks();
      unawaited(_schedules.tick());
    });
    _discoverInterruptedTasks();
    _taskDeliveryTimer = Timer.periodic(const Duration(minutes: 1), (_) {
      try {
        _taskDelivery.sweep();
      } on Object {
        // The deadline remains queued for the next pass after a storage error.
        stderr.writeln('Could not prune temporary task delivery data');
      }
    });
  }

  final CloudStore store;
  late final _officialTools = OfficialTools(store);
  late final _uiExtensions = UiExtensionService(store);
  late final _betaAuth = BetaAuth(store);
  late final _taskDelivery = TaskDeliveryRetention(store);
  final XiaoqiAgentRuntime runtime;
  late final BookSearchPlugin _bookSearch = switch (runtime) {
    final GenkitXiaoqiAgentRuntime native => native.bookSearch,
    _ => BookSearchPlugin(store),
  };
  final ChatCompletionService chatCompletions;
  final BookMetadataService _bookMetadata;
  late final _companionAnnotationSync = CompanionAnnotationSyncService(store);
  final WebService webFetch;
  AttachmentService? _attachments;
  final Future<Map<String, dynamic>> Function(CloudStore)
  _officialCatalogRefresher;
  AttachmentService get attachments =>
      _attachments ??= AttachmentService(store);
  late final CapabilityImportJobs importJobs;
  CapabilityImportService get imports => importJobs.imports;
  late final GenkitRouter _agentRouter;
  late final Agent<Map<String, dynamic>> _remoteAgent;
  final _controllers = <String, CancellationController>{};
  final _noteReviewers=<String,CancellationController>{};
  final _liveSteeringSequences = <String, int>{};
  final _restartCandidates = <String>{};
  final _restarting = <String>{};
  final _workerId = const Uuid().v4();
  final _agentInvocations = <String, CancellationController>{};
  final _leasedTaskKeys = <String>{};
  Timer? _taskLeaseTimer;
  late final _schedules = ScheduledTaskService(
    store,
    sessionActive: (key, tenant, account) {
      final device = _deviceForKey(key);
      return device != null &&
          device.tenant == tenant &&
          device.annotationAccount == account;
    },
  );
  Timer? _taskDeliveryTimer;
  final _appControllers =
      <String, ({String callId, CancellationController controller})>{};
  static const _uuid = Uuid();
  static const _maxJsonBytes = 22 * 1024 * 1024;
  static const _maxCapabilityBytes = 2 * 1024 * 1024;

  Router get router {
    final router = Router()
      ..get('/', appHomepage)
      ..get(
        '/v1/companion-annotations',
        (Request request) => _annotationAuthenticated(
          request,
          (account) => _companionAnnotationSync.pull(request, account),
        ),
      )
      ..post(
        '/v1/companion-annotations',
        (Request request) => _annotationAuthenticated(
          request,
          (account) => _companionAnnotationSync.push(request, account),
        ),
      )
      ..put(
        '/v1/companion-annotations/media/<digest>',
        (Request request, String digest) => _annotationAuthenticated(
          request,
          (account) =>
              _companionAnnotationSync.upload(request, account, digest),
        ),
      )
      ..get(
        '/v1/companion-annotations/media/<digest>',
        (Request request, String digest) => _annotationAuthenticated(
          request,
          (account) => _companionAnnotationSync.download(account, digest),
        ),
      )
      ..post(
        '/v1/capabilities/import-jobs/<id>/cancel',
        (Request r, String id) => _authenticated(r, (d) async {
          final result = importJobs.cancel(d.tenant, _safeId(id, '操作 ID'));
          return result == null ? _error('操作不存在', 404) : _json(result);
        }),
      )
      ..get(
        '/health',
        (Request request) => _json({
          'status': 'ok',
          // Legacy Android builds send no identity to /health and one
          // requires this exact value before using the unchanged contract 54.
          'release_id': legacyAndroidReleaseId,
          'deployed_release_id': releaseId,
          'api_contract_version': apiContractVersion,
          'supported_api_contract_versions': [apiContractVersion],
          'beta_invite_login': true,
          'capability_market_v2': true,
          'ui_extensions_v1': true,
          'official_tools_v1': true,
          'agent_observability_v1': true,
          'agent_usage_v2': true,
          'agent_usage_trace_v1': true,
          'agent_device_memory_v1': true,
          'agent_memory_tools': memoryVersion,
          'agent_background_read_v1': true,
          'capability_mcp_visibility': true,
          'capability_retained_versions': true,
        }),
      )
      ..get(
        '/v1/ui-extensions',
        (Request r) => _authenticated(
          r,
          (d) async => _json({'items': _uiExtensions.list(d.tenant)}),
        ),
      )
      ..put(
        '/v1/capabilities/<id>/ui-grant',
        (Request r, String id) =>
            _authenticated(r, (d) => _uiExtensionOperation(r, d, id: id)),
      )
      ..post(
        '/v1/ui-extensions/authorize-action',
        (Request r) => _authenticated(r, (d) => _uiExtensionOperation(r, d)),
      )
      ..get('/docs', (Request _) => Response.seeOther(Uri.parse('/docs/')))
      ..get('/docs/', (Request _) => agentDocumentResponse(''))
      ..get('/docs/<id>', (Request _, String id) => agentDocumentResponse(id))
      ..get(
        '/docs/<rest|.*>',
        (Request _, String rest) => agentDocumentResponse('missing'),
      )
      ..get('/s/<id>', _publicChatShare)
      ..get('/c/<scope>/<kind>/<id>', _capabilityShareLanding)
      ..get('/v1/capability-shares/<id>', _readCapabilityShare)
      ..get(
        '/v1/capabilities/<id>/skill-documents',
        (request, id) => _authenticated(
          request,
          (device) async => _installedCapabilityDocuments(request, device, id),
        ),
      )
      ..get(
        '/v1/capability-shares/market/<kind>/<id>',
        _readSharedMarketCapability,
      )
      ..post(
        '/v1/capability-shares',
        (request) => _authenticated(
          request,
          (device) => _createCapabilityShare(request, device),
        ),
      )
      ..post(
        '/v1/capability-shares/drafts',
        (request) => _authenticated(
          request,
          (device) => _createDraftCapabilityShare(request, device),
        ),
      )
      ..post(
        '/v1/chat-shares',
        (request) => _authenticated(
          request,
          (device) => _createChatShare(request, device),
        ),
      )
      ..get(
        '/v1/chat-shares',
        (request) => _authenticated(
          request,
          (device) => _listChatShares(request, device),
        ),
      )
      ..delete(
        '/v1/chat-shares',
        (request) => _authenticated(
          request,
          (device) => _revokeConversationShares(request, device),
        ),
      )
      ..delete(
        '/v1/chat-shares/<id>',
        (request, id) =>
            _authenticated(request, (device) => _revokeChatShare(device, id)),
      )
      ..post(
        '/v1/chat-shares/<id>/associate',
        (request, id) => _authenticated(
          request,
          (device) => _associateChatShare(request, device, id),
        ),
      )
      ..post(
        '/v1/attachments',
        (Request request) => _authenticated(request, (device) async {
          final profile = request.headers['x-xiaoqi-attachment-profile'];
          if (profile == AttachmentService.readingBookMarkItDownProfile &&
              !_officialTools.enabled(readingPluginId)) {
            return _error('超级阅读插件已停用', 403);
          }
          if ((profile == AttachmentService.documentMarkItDownProfile ||
                  profile == AttachmentService.readingBookMarkItDownProfile) &&
              !_officialTools.enabled(markdownPluginId)) {
            return _error('MarkItDown 已停用', 403);
          }
          return attachments.upload(request, device.tenant);
        }),
      )
      ..post(
        '/v1/reading-books/<book>/<version>',
        (Request request, String book, String version) => _authenticated(
          request,
          (device) => _readingBook(request, device, book, version),
        ),
      )
      ..get(
        '/v1/reading-books/<book>/<version>',
        (Request request, String book, String version) => _authenticated(
          request,
          (device) => _readingBook(request, device, book, version),
        ),
      )
      ..delete(
        '/v1/reading-books/<book>/<version>',
        (Request request, String book, String version) => _authenticated(
          request,
          (device) => _readingBook(request, device, book, version),
        ),
      )
      ..put(
        '/v1/reading-books/<book>/<version>/target',
        (Request request, String book, String version) => _authenticated(
          request,
          (device) => _readingBook(request, device, book, version),
        ),
      )
      ..put(
        '/v1/reading-books/<book>/<version>/binding',
        (Request request, String book, String version) => _authenticated(
          request,
          (device) => _readingBook(
            request,
            device,
            book,
            version,
            registerBinding: true,
          ),
        ),
      )
      ..delete(
        '/v1/reading-discussions/<book>/<workflow>',
        (Request request, String book, String workflow) =>
            _authenticated(request, (device) async {
              final account = device.annotationAccount;
              if (account == null) return _error('请先登录个人账号', 403);
              try {
                ReadingDiscussionSummaries(store).delete(
                  owner: readingBookOwner(device.tenant, account),
                  bookKey: _safeId(book, '书籍 ID'),
                  workflow: _safeId(workflow, '讨论 ID'),
                );
                return _json({'ok': true});
              } on FormatException catch (error) {
                return _error(error.message, 400);
              }
            }),
      )
      ..put(
        '/v1/reading-discussions/<book>/<workflow>/selection',
        (Request request, String book, String workflow) => _authenticated(
          request,
          (device) => _selectReadingDiscussion(request, device, book, workflow),
        ),
      )
      ..get(
        '/v1/attachments/<id>',
        (Request request, String id) => _authenticated(
          request,
          (device) => attachments.status(device.tenant, id),
        ),
      )
      ..put(
        '/v1/attachments/<id>/segments',
        (Request request, String id) => _authenticated(
          request,
          (device) => attachments.submitSegments(request, device.tenant, id),
        ),
      )
      ..post(
        '/v1/attachments/<id>/read',
        (Request request, String id) => _authenticated(
          request,
          (device) => attachments.read(request, device.tenant, id),
        ),
      )
      ..get(
        '/v1/attachments/<id>/markdown',
        (Request request, String id) => _authenticated(
          request,
          (device) => attachments.exportMarkdown(device.tenant, id),
        ),
      )
      ..delete(
        '/v1/attachments/<id>',
        (Request request, String id) => _authenticated(
          request,
          (device) => attachments.cancel(device.tenant, id),
        ),
      )
      ..post(
        '/v1/annotation-images/<messageId>',
        (Request request, String messageId) =>
            _authenticated(request, (device) {
              final account = device.annotationAccount;
              if (account == null) return Future.value(_error('请先登录个人账号', 403));
              try {
                final id = _safeId(messageId, '消息 ID');
                return attachments.upload(
                  request,
                  annotationImageNamespace(account, id),
                  annotationImage: true,
                );
              } on FormatException catch (error) {
                return Future.value(_error(error.message, 400));
              }
            }),
      )
      ..post(
        '/v1/capabilities/imports',
        (Request r) => _authenticated(r, (d) => _importJob(r, d, false)),
      )
      ..get(
        '/v1/capabilities/import-policy',
        (Request r) => _authenticated(
          r,
          (_) async => _json({
            'upload_extensions': CapabilityImportService.uploadExtensions,
            'max_archive_bytes': CapabilityImportService.maxArchiveBytes,
            'max_expanded_bytes': CapabilityImportService.maxExpandedBytes,
            'max_file_bytes': CapabilityImportService.maxFileBytes,
            'max_files': CapabilityImportService.maxFiles,
          }),
        ),
      )
      ..post(
        '/v1/capabilities/install',
        (Request r) => _authenticated(r, (d) => _importJob(r, d, true)),
      )
      ..get(
        '/v1/capabilities/import-jobs/<id>',
        (Request r, String id) => _authenticated(r, (d) async {
          final job = store.get(
            'import-job/${d.tenant}/${_safeId(id, '检查 ID')}',
          );
          return job == null ? _error('检查不存在', 404) : _json(job.value);
        }),
      )
      ..get(
        '/v1/capabilities/imports/<id>',
        (Request r, String id) => _authenticated(r, (d) async {
          try {
            return _json(
              CapabilityImportService.publicInspection(
                imports.getInspection(d.tenant, id),
              ),
            );
          } catch (_) {
            return _error('检查不存在或已过期，请重新检查', 404);
          }
        }),
      )
      ..get(
        '/v1/capabilities/imports/<id>/draft',
        (Request r, String id) => _authenticated(r, (d) async {
          try {
            return _json({
              'draft': imports.skillDraft(
                d.tenant,
                _safeId(id, '检查 ID'),
                _safeId(r.url.queryParameters['candidate'], '候选 ID'),
              ),
            });
          } on FormatException catch (error) {
            return _error(error.message, 400);
          } on Object {
            return _error('技能内容读取失败，请重新检查；当前草稿已保留', 503);
          }
        }),
      )
      ..post('/v1/auth/email/start', _startEmail)
      ..post('/v1/auth/email/verify', _verifyEmail)
      ..post('/v1/auth/invite/redeem', _redeemBetaInvite)
      ..post('/v1/auth/beta/email/start', _startBetaEmail)
      ..post('/v1/auth/beta/email/verify', _verifyBetaEmail)
      ..post(
        '/v1/auth/beta/invites',
        (Request request) => _authenticated(
          request,
          (device) => _betaReply(() async {
            final body = await _body(request, 1024);
            final validHours = body['valid_hours'] ?? 168;
            if (validHours is! int) throw const FormatException('有效期须为整数小时');
            return _json(
              _betaAuth.issueInvite(device.key, validHours: validHours),
              201,
            );
          }),
        ),
      )
      ..get(
        '/v1/auth/beta/invites',
        (Request request) => _authenticated(
          request,
          (device) => _betaReply(() async {
            final items = _betaAuth.invitations(
              device.key,
              afterId: request.url.queryParameters['after'],
            );
            return _json({'items': items});
          }),
        ),
      )
      ..delete(
        '/v1/auth/beta/invites/<id>',
        (Request request, String id) => _authenticated(
          request,
          (device) => _betaReply(() async {
            _betaAuth.revokeInvite(device.key, _safeId(id, '邀请码标识'));
            return _json({'ok': true});
          }),
        ),
      )
      ..delete(
        '/v1/auth/beta/accounts/<id>',
        (Request request, String id) => _authenticated(
          request,
          (device) => _betaReply(() async {
            _betaAuth.revokeTester(device.key, _safeId(id, '账号标识'));
            return _json({'ok': true});
          }),
        ),
      )
      ..get(
        '/v1/auth/me',
        (request) =>
            _authenticated(request, (device) => _authMe(request, device)),
      )
      ..get(
        '/v1/account/profile',
        (request) => _authenticated(
          request,
          (device) => _accountProfile(request, device),
        ),
      )
      ..put(
        '/v1/account/profile',
        (request) => _authenticated(
          request,
          (device) => _accountProfile(request, device),
        ),
      )
      ..delete(
        '/v1/auth/session',
        (request) =>
            _authenticated(request, (device) => _revokeDevice(request, device)),
      )
      ..delete(
        '/v1/devices/me',
        (request) =>
            _authenticated(request, (device) => _revokeDevice(request, device)),
      )
      ..get(
        '/v1/capabilities',
        (request) => _authenticated(
          request,
          (device) => _listCapabilities(request, device),
        ),
      )
      ..get(
        '/v1/mcp/catalog',
        (request) => _authenticated(
          request,
          (device) async => _json({
            'items': McpConnectionService(store)
                .catalog()
                .map((entry) => entry.toCatalog())
                .toList(growable: false),
          }),
        ),
      )
      ..post(
        '/v1/mcp/installations',
        (request) => _authenticated(request, (device) async {
          try {
            final body = await _body(request, 8 * 1024);
            final catalogId = body['catalog_id']?.toString().trim() ?? '';
            if (catalogId.isEmpty) {
              return _error('请选择要安装的 MCP 工具', 400);
            }
            return _json({
              'connection': await McpConnectionService(
                store,
              ).install(device.tenant, catalogId),
            }, 201);
          } on FormatException catch (error) {
            return _error(error.message, 400);
          } on Object catch (error) {
            return _error(error.toString(), 503);
          }
        }),
      )
      ..post(
        '/v1/mcp/installations/<id>/login',
        (request, id) => _authenticated(request, (device) async {
          try {
            return _json(
              await McpConnectionService(store).startLogin(device.tenant, id),
            );
          } on McpConnectionError catch (error) {
            return _error(error.message, 503, code: error.code);
          } on FormatException {
            return _error('无法识别安全的账号授权配置', 400, code: 'oauth_unavailable');
          } on StateError catch (error) {
            return _error(error.message, 503, code: 'oauth_unavailable');
          } on Object {
            return _error('无法连接授权服务，请稍后重试', 502, code: 'connection_failed');
          }
        }),
      )
      ..post(
        '/v1/mcp/installations/<id>/login/cancel',
        (Request request, String id) => _authenticated(request, (device) async {
          try {
            final input = await _body(request, 1024);
            if (input['state'] is! String) return _error('无效的授权状态', 400);
            return _json({
              'cancelled': McpConnectionService(
                store,
              ).cancelLogin(device.tenant, id, input['state'] as String),
            });
          } on FormatException {
            return _error('无法识别要取消的授权', 400);
          }
        }),
      )
      ..post(
        '/v1/mcp/installations/<id>/reconnect',
        (request, id) => _authenticated(request, (device) async {
          try {
            return _json({
              'connection': await McpConnectionService(
                store,
              ).reconnect(device.tenant, id),
            });
          } on Object catch (error) {
            return _error(error.toString(), 503);
          }
        }),
      )
      ..get(mcpOAuthCallbackPath, _mcpOAuthCallback)
      ..get(mcpStandardOAuthCallbackPath, _mcpOAuthCallback)
      ..get(mcpOAuthClientMetadataPath, (Request request) {
        try {
          // Always use the configured public origin, never the Host header.
          return _json(McpConnectionService(store).oauthClientMetadata());
        } on McpConnectionError catch (error) {
          return _error(error.message, 503, code: error.code);
        }
      })
      ..get(
        '/v1/mcp/connections',
        (request) => _authenticated(
          request,
          (device) async =>
              _json({'items': McpConnectionService(store).list(device.tenant)}),
        ),
      )
      ..post(
        '/v1/mcp/connections',
        (request) => _authenticated(request, (device) async {
          try {
            final body = await _body(request, 256 * 1024);
            final item = await McpConnectionService(
              store,
            ).save(device.tenant, body);
            return _json({'connection': item}, 201);
          } on FormatException catch (error) {
            return _error(error.message, 400);
          } on McpConnectionError catch (error) {
            return _error(error.message, 502, code: error.code);
          } on StateError catch (error) {
            return _error(error.message, 503);
          } on RevisionConflict {
            return _error('连接器信息已在其他设备更新，请刷新后再保存', 409);
          } on Object {
            return _error('保存 MCP 连接器失败', 503);
          }
        }),
      )
      ..post(
        '/v1/mcp/connection-tests',
        (request) => _authenticated(request, (device) async {
          try {
            final body = await _body(request, 16 * 1024);
            if (body.containsKey('repository_url')) {
              if (body.length != 1 || body['repository_url'] is! String) {
                throw const FormatException('请只提交公开 GitHub 仓库链接');
              }
              final links = await imports.mcpRemotes(
                body['repository_url'] as String,
              );
              return _json({'remotes': links});
            }
            return _json(
              await McpConnectionService(store).testDraft(device.tenant, body),
            );
          } on McpConnectionError catch (error) {
            return _error(error.message, 502, code: error.code);
          } on FormatException catch (error) {
            return _error(error.message, 400);
          } on StateError catch (error) {
            return _error(error.message, 502);
          } on Object {
            return _error('MCP 连接测试失败，请检查地址、访问令牌和服务状态', 502);
          }
        }),
      )
      ..patch(
        '/v1/mcp/connections/<id>/visibility',
        (request, id) => _authenticated(request, (device) async {
          try {
            final body = await _body(request, 8 * 1024);
            final enabled = body['enabled'];
            final revision = body['expected_revision'];
            if (enabled is! bool || revision is! int || revision < 1) {
              return _error('请提供启用状态和连接的当前修订号', 400);
            }
            return _json({
              'connection': McpConnectionService(store).setEnabled(
                device.tenant,
                id,
                enabled: enabled,
                expectedRevision: revision,
              ),
            });
          } on FormatException catch (error) {
            return _error(error.message, 400);
          } on RevisionConflict {
            return _error('连接器信息已在其他设备更新，请刷新后重试', 409);
          } on StateError catch (error) {
            return _error(error.message, 404);
          }
        }),
      )
      ..post(
        '/v1/mcp/connections/<id>/test',
        (request, id) => _authenticated(request, (device) async {
          try {
            return _json(
              await McpConnectionService(store).test(device.tenant, id),
            );
          } on McpConnectionError catch (error) {
            return _error(error.message, 502, code: error.code);
          } on FormatException catch (error) {
            return _error(error.message, 400);
          } on StateError catch (error) {
            return _error(error.message, 502);
          } on Object {
            return _error('MCP 连接测试失败，请检查地址、登录令牌和服务状态', 502);
          }
        }),
      )
      ..get(
        '/v1/mcp/connections/<id>/tools',
        (request, id) => _authenticated(request, (device) async {
          try {
            return _json({
              'tools': McpConnectionService(store).storedTools(
                device.tenant,
                id,
                toolName: request.url.queryParameters['name'],
              ),
            });
          } on FormatException catch (error) {
            return _error(error.message, 400);
          } on StateError catch (error) {
            return _error(error.message, 404);
          }
        }),
      )
      ..delete(
        '/v1/mcp/connections/<id>',
        (request, id) => _authenticated(request, (device) async {
          try {
            store.writeTransaction(() {
              McpConnectionService(store).delete(device.tenant, id);
              if (device.annotationAccount case final account?) {
                ToolMenuPreferences(
                  store,
                  device.tenant,
                  account,
                ).setVisible('mcp:$id', false);
              }
            });
            return _json({'ok': true});
          } on FormatException catch (error) {
            return _error(error.message, 400);
          } on Object {
            return _error('删除 MCP 连接器失败', 503);
          }
        }),
      )
      ..post(
        '/v1/capabilities/sync',
        (request) => _authenticated(
          request,
          (device) => _syncCapability(request, device),
        ),
      )
      ..patch(
        '/v1/capabilities/<id>/visibility',
        (request, id) => _authenticated(
          request,
          (device) => _setVisibility(request, device, id),
        ),
      )
      ..post(
        '/v1/capabilities/<id>/version',
        (request, id) => _authenticated(
          request,
          (device) => _setCapabilityVersion(request, device, id),
        ),
      )
      ..delete(
        '/v1/capabilities/<id>',
        (request, id) => _authenticated(
          request,
          (device) => _deleteCapability(request, device, id),
        ),
      )
      ..get(
        '/v1/capabilities/<id>',
        (Request request, String id) => _authenticated(request, (device) async {
          try {
            final safeId = _safeId(id, '能力 ID');
            final saved = store.get('cap/${device.tenant}/$safeId');
            if (saved == null ||
                saved.value['deleted_at'] != null ||
                OfficialPackageRetirements(
                  store,
                ).isRetiredInstallation(saved.value)) {
              return _error('能力已不可用', 404);
            }
            return _json({
              'record': _publicCapability(
                saved.value,
                saved.revision,
                false,
                dependencyTenant: device.tenant,
              ),
            });
          } on FormatException catch (error) {
            return _error(error.message, 400);
          }
        }),
      )
      ..get(
        '/v1/drafts',
        (request) =>
            _authenticated(request, (device) => _drafts(request, device)),
      )
      ..get(
        '/v1/skill-market',
        (request) =>
            _authenticated(request, (device) => _skillMarket(request, device)),
      )
      ..get(
        '/v1/skill-market/<id>',
        (request, id) => _authenticated(
          request,
          (device) => _skillMarket(request, device, id: id),
        ),
      )
      ..post(
        '/v1/scheduled-tasks/<action>',
        (Request request, String action) => _authenticated(
          request,
          (device) => _schedules.handle(
            request,
            action,
            tenant: device.tenant,
            account: device.annotationAccount,
            deviceKey: device.key,
          ),
        ),
      )
      ..get(
        '/v1/market-reviews',
        (Request request) => _authenticated(request, (device) async {
          if (device.betaAccount?['role'] != 'owner')
            return _error('仅运营者可复核', 403);
          return _json({'items': CapabilityReview(store).pending()});
        }),
      )
      ..post(
        '/v1/market-reviews/<digest>',
        (Request request, String digest) =>
            _authenticated(request, (device) async {
              if (device.betaAccount?['role'] != 'owner')
                return _error('仅运营者可复核', 403);
              try {
                final body = await _body(request, 4096);
                return _json(
                  store.writeTransaction(
                    () => CapabilityReview(
                      store,
                    ).decide(_safeId(digest, '审核编号'), body),
                  ),
                );
              } on RevisionConflict {
                return _error('原作品已变化，请作者重新提交', 409);
              } on FormatException catch (error) {
                return _error(error.message, 400);
              }
            }),
      )
      ..post(
        '/v1/skill-market/<id>/publish',
        (request, id) => _authenticated(
          request,
          (device) => _skillMarket(request, device, id: id, action: 'publish'),
        ),
      )
      ..post(
        '/v1/skill-market/<id>/install',
        (request, id) => _authenticated(
          request,
          (device) => _skillMarket(request, device, id: id, action: 'install'),
        ),
      )
      ..post(
        '/v1/skill-market/<id>/check-update',
        (request, id) => _authenticated(
          request,
          (device) =>
              _skillMarket(request, device, id: id, action: 'check-update'),
        ),
      )
      ..put(
        '/v1/drafts',
        (request) =>
            _authenticated(request, (device) => _drafts(request, device)),
      )
      ..delete(
        '/v1/drafts/<id>',
        (request, id) =>
            _authenticated(request, (device) => _deleteDraft(device, id)),
      )
      ..post(
        '/v1/agent/tasks',
        (request) =>
            _authenticated(request, (device) => _createTask(request, device)),
      )
      ..post(
        '/v1/chat/completions',
        (request) =>
            _authenticated(request, (_) => chatCompletions.handle(request)),
      )
      ..post(
        '/v1/web/fetch',
        (request) => _authenticated(request, (_) => _fetchWebPage(request)),
      )
      ..post(
        '/v1/agent/context/usage',
        (request) => _authenticated(
          request,
          (device) => _chatContext(request, device, apply: false),
        ),
      )
      ..post(
        '/v1/agent/context/compact',
        (request) => _authenticated(
          request,
          (device) => _chatContext(request, device, apply: true),
        ),
      )
      ..get(
        '/v1/builtin-skill-settings',
        (request) => _authenticated(
          request,
          (device) => _builtinSkillSettings(request, device),
        ),
      )
      ..put(
        '/v1/builtin-skill-settings',
        (request) => _authenticated(
          request,
          (device) => _builtinSkillSettings(request, device),
        ),
      )
      ..put(
        '/v1/official-tools',
        (Request request) => _authenticated(
          request,
          (device) => _setOfficialTool(request, device),
        ),
      )
      ..get(
        '/v1/book-metadata/isbn',
        (Request request) => _authenticated(request, (_) async {
          if (!_officialTools.enabled(isbnScannerId)) {
            return _error('ISBN 扫描器已停用', 403);
          }
          try {
            final book = await _bookMetadata.lookup(
              request.url.queryParameters['isbn'] ?? '',
            );
            return _json({'data': book});
          } on FormatException catch (error) {
            return _error(error.message, 400);
          } on BookMetadataUnavailable {
            return _error('书目服务暂时不可用', 503);
          }
        }),
      )
      ..get(
        '/v1/book-search-settings',
        (Request request) => _authenticated(
          request,
          (device) async => _json({'enabled': _bookSearch.enabled(device.key)}),
        ),
      )
      ..put(
        '/v1/book-search-settings',
        (Request request) => _authenticated(
          request,
          (device) => _bookSearchCall(device, () async {
            final body = await _body(request, 1024);
            final enabled = body['enabled'];
            if (enabled is! bool) throw const FormatException('缺少插件状态');
            _bookSearch.setEnabled(device.key, enabled);
            return {'enabled': enabled};
          }, requireEnabled: false),
        ),
      )
      ..post(
        '/v1/book-searches',
        (Request request) => _authenticated(
          request,
          (device) => _bookSearchCall(device, () async {
            final body = await _body(request, 4096);
            if (!_bookSearch.enabled(device.key)) {
              throw const BookSearchException(403, '网上找书已关闭');
            }
            return _bookSearch.searches.start(
              owner: device.key,
              id: body['id']?.toString() ?? '',
              query: body['query']?.toString() ?? '',
            );
          }),
        ),
      )
      ..get(
        '/v1/book-searches/<id>',
        (Request request, String id) => _authenticated(
          request,
          (device) => _bookSearchCall(
            device,
            () async => _bookSearch.searches.read(owner: device.key, id: id),
          ),
        ),
      )
      ..post(
        '/v1/book-searches/<id>/stop',
        (Request request, String id) => _authenticated(
          request,
          (device) => _bookSearchCall(
            device,
            () async => _bookSearch.searches.stop(owner: device.key, id: id),
            requireEnabled: false,
          ),
        ),
      )
      ..post(
        '/v1/book-searches/<id>/candidates/<candidateId>/resolve',
        (Request request, String id, String candidateId) => _authenticated(
          request,
          (device) => _bookSearchCall(device, () async {
            final body = await _body(request, 1024);
            if (!_bookSearch.enabled(device.key)) {
              throw const BookSearchException(403, '网上找书已关闭');
            }
            final accepted = body['acceptedCandidateToken'];
            if (body.containsKey('acceptedSha256')) {
              throw const FormatException('确认参数已更新，请使用当前客户端');
            }
            if (body.containsKey('acceptedCandidateToken') &&
                (accepted is! String ||
                    !RegExp(r'^[a-f0-9]{64}$').hasMatch(accepted))) {
              throw const FormatException('确认候选版本无效');
            }
            final resolved = await _bookSearch.searches.resolve(
              owner: device.key,
              id: id,
              candidateId: candidateId,
              acceptedCandidateToken: accepted as String?,
            );
            if (!_bookSearch.enabled(device.key)) {
              throw const BookSearchException(403, '网上找书已关闭');
            }
            return resolved;
          }),
        ),
      )
      ..get(
        '/v1/book-searches/<id>/candidates/<candidateId>/file',
        (Request request, String id, String candidateId) =>
            _authenticated(request, (device) async {
              if (!_bookSearch.enabled(device.key)) {
                return _error('网上找书已关闭', 403);
              }
              try {
                final file = _bookSearch.searches.verifiedFile(
                  owner: device.key,
                  id: id,
                  candidateId: candidateId,
                );
                final snapshot = _bookSearch.searches.read(
                  owner: device.key,
                  id: id,
                );
                final candidate = (snapshot['candidates'] as List)
                    .whereType<Map>()
                    .firstWhere((row) => row['id'] == candidateId);
                Stream<List<int>> guarded() async* {
                  await for (final chunk in file.openRead()) {
                    if (!_bookSearch.enabled(device.key)) {
                      throw const BookSearchException(403, '网上找书已关闭');
                    }
                    yield chunk;
                  }
                }

                return Response.ok(
                  guarded(),
                  headers: {
                    'content-type': 'application/octet-stream',
                    'content-length': '${file.lengthSync()}',
                    'x-book-sha256': candidate['fileSha256'] as String,
                    'cache-control': 'no-store',
                  },
                );
              } on BookSearchException catch (error) {
                return _error(error.message, error.statusCode);
              }
            }),
      )
      ..get(
        '/v1/agent/message-task/<workflow>/<message>',
        (request, workflow, message) => _authenticated(request, (device) async {
          try {
            final key =
                'message-operation/${device.tenant}/${_safeId(workflow, '会话 ID')}/${_safeId(message, '消息 ID')}';
            final legacy = store.get(key);
            final ids = <String>{};
            final candidates = [
              if (legacy != null) (key, legacy),
            ].followedBy(_taskRecords('$key/'));
            for (final (_, binding) in candidates) {
              final id = binding.value['task_id'];
              if (id is! String) continue;
              final task = store.get('task/${device.tenant}/$id')?.value;
              if (task == null || !_canAccessTask(device, task)) continue;
              ids.add(id);
              if (ids.length > 1) {
                return _error('这条消息有多个回复版本，请从对应的回复继续。', 409);
              }
            }
            if (ids.isEmpty) return _error('原任务不存在，请重新发送消息', 404);
            return _json({'task_id': ids.single});
          } on FormatException catch (error) {
            return _error(error.message, 400);
          }
        }),
      )
      ..post(
        '/v1/agent/usage',
        (request) =>
            _authenticated(request, (device) => _diagnostics(request, device)),
      )
      ..get(
        '/v1/agent/observability',
        (request) => _authenticated(request, (device) async {
          final q = request.url.queryParameters;
          if (q['view'] != 'usage') return _usageSummary(device);
          try {
            return _json(
              usageSummary(
                store.agentUsageRecords(
                  device.tenant,
                  device.annotationAccount,
                  device.value['device_id'] as String?,
                ),
                q,
                DateTime.now().millisecondsSinceEpoch,
                directory: _dashboard(device).legacyDirectory(),
              ),
            );
          } on FormatException {
            return _json({'error': 'invalid_cursor'}, 400);
          }
        }),
      )
      ..get(
        '/v1/agent/tasks/<id>',
        (request, id) =>
            _authenticated(request, (device) => _getTask(device, id)),
      )
      ..post('/v1/agent/tasks/<id>/note-proof',
        (request,id)=>_authenticated(request,(device)=>_inspectNoteProof(request,device,id)))
      ..get(
        '/v1/agent/tasks/<id>/events',
        (request, id) => _authenticated(
          request,
          (device) => _getEvents(request, device, id),
        ),
      )
      ..post(
        '/v1/agent/tasks/<id>/delivery-saved',
        (request, id) => _authenticated(
          request,
          (device) => _taskDeliverySaved(request, device, id),
        ),
      )
      ..post(
        '/v1/agent/tasks/<id>/cancel',
        (request, id) => _authenticated(
          request,
          (device) => _cancelTask(request, device, id),
        ),
      )
      ..post(
        '/v1/agent/tasks/<id>/authorize-network',
        (request, id) => _authenticated(
          request,
          (device) => _authorizeNetwork(request, device, id),
        ),
      )
      ..post(
        '/v1/agent/tasks/<id>/instructions',
        (request, id) => _authenticated(
          request,
          (device) => _sendAgentTaskInstruction(request, device, id),
        ),
      )
      ..post(
        '/v1/agent/tasks/<id>/resume',
        (request, id) =>
            _authenticated(request, (device) => _resumeTask(device, id)),
      )
      ..post(
        '/v1/agent/tasks/<id>/heartbeat',
        (request, id) => _authenticated(
          request,
          (device) => _heartbeatTask(
            device,
            id,
            background: request.headers['x-pi-client-state'] == 'background',
          ),
        ),
      )
      ..get(
        '/v1/agent/tasks/<task>/artifacts/<artifact>',
        (request, task, artifact) => _authenticated(
          request,
          (device) => _downloadArtifact(device, task, artifact),
        ),
      )
      ..get(
        '/v1/agent/tasks/<task>/apps/<app>',
        (request, task, app) => _authenticated(
          request,
          (device) => _mcpApp(request, device, task, app),
        ),
      )
      ..post(
        '/v1/agent/tasks/<task>/apps/<app>',
        (request, task, app) => _authenticated(
          request,
          (device) => _mcpApp(request, device, task, app),
        ),
      )
      ..post(
        '/v1/agent/tasks/<task>/apps/<app>/cancel',
        (request, task, app) => _authenticated(
          request,
          (device) => _cancelMcpApp(request, device, task, app),
        ),
      );
    return router;
  }

  Handler get handler {
    final shelfRouter = router;
    final agentHandler = _agentRouter.asShelfHandler();
    Future<Response> handle(Request request) async {
      final response = await shelfRouter.call(request);
      if (!identical(response, Router.routeNotFound)) return response;
      return publicAgentResponse(await agentHandler(request));
    }

    final withRequestLog = logRequests()(handle);
    return (request) {
      final path = request.requestedUri.path;
      if (path == '/' ||
          path.startsWith('/docs/') ||
          path == mcpOAuthCallbackPath ||
          path == mcpStandardOAuthCallbackPath ||
          path.startsWith('/v1/capability-shares/') ||
          path.startsWith('/c/personal/')) {
        return handle(request);
      }
      return withRequestLog(request);
    };
  }

  Future<Response> _mcpOAuthCallback(Request request) async {
    final html = await McpConnectionService(
      store,
    ).oauthCallback(request.url.queryParameters);
    return Response.ok(
      html,
      headers: const {
        'content-type': 'text/html; charset=utf-8',
        'cache-control': 'no-store',
        'referrer-policy': 'no-referrer',
        'content-security-policy':
            "default-src 'none'; style-src 'unsafe-inline'; frame-ancestors 'none'; base-uri 'none'",
      },
    );
  }

  Future<void> close() async {
    _taskLeaseTimer?.cancel();
    _taskDeliveryTimer?.cancel();
    await _attachments?.close();
    await store.progressiveBooks.close();
  }

  final _readingUploads =
      <(String, String, String, String), Set<CancellationController>>{};

  Future<Response> _readingBook(
    Request request,
    _Device device,
    String book,
    String version, {
    bool registerBinding = false,
  }) async {
    final account = device.annotationAccount;
    if (account == null) return _error('请先登录个人账号', 403);
    if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(book) ||
        !RegExp(r'^[0-9a-f]{64}$').hasMatch(version)) {
      return _error('书籍或资料版本无效', 400);
    }
    final binding = request.headers[_readingBindingHeader];
    if (binding == null ||
        !RegExp(r'^[A-Za-z0-9][A-Za-z0-9_-]{0,127}$').hasMatch(binding)) {
      return _error('资料绑定无效', 400);
    }
    final owner = readingBookOwner(device.tenant, account);
    final books = store.progressiveBooks;
    final scope = (owner, book, version, binding);
    final authorization = request.headers[_readingAuthorizationHeader];
    ({String generation, bool active}) currentBinding() =>
        books.sourceBinding(owner, book, version, binding);

    if (request.method == 'POST' || registerBinding) {
      if (!_officialTools.enabled(readingPluginId) ||
          !_officialTools.enabled(markdownPluginId)) {
        return _error('书籍解析已停用', 403);
      }
      if (authorization == null ||
          authorization != currentBinding().generation) {
        return _json({
          'error': {
            'message': '资料授权已变更，请重新检查上传选项',
            'code': 'authorization_changed',
          },
        }, 409);
      }
    }

    if (registerBinding) {
      final source = books.lookup(owner, book, version);
      if (!books.hasActiveBindings(owner, book, version) ||
          source == null ||
          source['status'] == 'uploading') {
        return _error('书籍资料尚未登记', 404);
      }
      if (!currentBinding().active) {
        books.grantSourceBinding(owner, book, version, binding, authorization!);
      }
      return _json(source);
    }

    if (request.method == 'POST') {
      final key = device.key;
      final controller = CancellationController();
      final pending = _readingUploads.putIfAbsent(scope, () => {});
      pending.add(controller);
      bool isAllowed() {
        if (controller.token.isCancelled ||
            authorization != currentBinding().generation)
          return false;
        return _deviceForKey(key)?.annotationAccount == account;
      }

      try {
        return await attachments.upload(
          request,
          device.tenant,
          registerReadingBook: (original, format, hash) async {
            if (version != hash) {
              throw const AttachmentFailure(
                '原件校验失败，请重新选择书籍资料',
                code: 'version_mismatch',
                statusCode: 409,
              );
            }
            if (!isAllowed()) {
              throw const AttachmentFailure(
                '资料授权已变更',
                code: 'authorization_changed',
                statusCode: 409,
              );
            }
            if (!currentBinding().active) {
              books.grantSourceBinding(
                owner,
                book,
                version,
                binding,
                authorization!,
              );
            }
            return books.ingest(
              tenant: owner,
              bookKey: book,
              version: version,
              format: format,
              original: original,
              verifiedSha256: hash,
              isAllowed: isAllowed,
            );
          },
        );
      } finally {
        pending.remove(controller);
        if (pending.isEmpty) _readingUploads.remove(scope);
      }
    }
    if (request.method == 'DELETE') {
      final last = books.revokeSourceBinding(owner, book, version, binding);
      for (final pending
          in _readingUploads[scope] ?? const <CancellationController>{}) {
        pending.cancel();
      }
      if (!last) return _json({'ok': true});
      ReadingDiscussionSummaries(
        store,
      ).deleteSource(owner: owner, bookKey: book, sourceVersion: version);
      return _json({'ok': true});
    }
    final source = books.lookup(owner, book, version);
    if (request.method == 'GET') {
      final grant = currentBinding();
      final response = source == null ? _error('书籍资料尚未登记', 404) : _json(source);
      return response.change(
        headers: {
          _readingAuthorizationHeader: grant.generation,
          _readingBindingActiveHeader: grant.active.toString(),
        },
      );
    }
    if (source == null) return _error('书籍资料尚未登记', 404);
    final targetBinding = currentBinding();
    if (!targetBinding.active) return _error('该设备未授权书籍资料', 403);
    final id = source['id'] as String;
    try {
      final body = await _body(request, 8192);
      final instance = _safeId(body['instance'], '阅读实例');
      final sequence = body['sequence'];
      final page = body['page'];
      final chapter = body['chapter_id'];
      final release = body['release'] == true;
      if (sequence is! int ||
          sequence < 0 ||
          (page != null && (page is! int || page < 1)) ||
          (chapter != null && (chapter is! String || chapter.length > 1024)) ||
          (!release && page == null && chapter == null)) {
        return _error('阅读位置无效', 400);
      }
      if (currentBinding() != targetBinding) {
        return _error('资料授权已变更，请重新检查上传选项', 409);
      }
      final accepted = books.prioritize(
        owner,
        id,
        instance: instance,
        sequence: sequence,
        binding: binding,
        chapterId: chapter as String?,
        page: page as int?,
        release: release,
      );
      return _json({'ok': true, 'accepted': accepted});
    } on FormatException catch (error) {
      return _error(error.message, 400);
    }
  }

  Future<AgentResult> _runReadingExplanation(
    SessionRunner<Map<String, dynamic>> session,
    AgentFnOptions options,
  ) async {
    final tenant = options.context?['tenant_id'] as String?;
    final account = options.context?['_annotation_account'] as String?;
    final native = runtime;
    if (tenant == null || account == null) {
      throw GenkitException('请先登录个人账号', status: StatusCode.permissionDenied);
    }
    if (!_officialTools.enabled(readingPluginId)) {
      throw GenkitException('超级阅读插件已停用', status: StatusCode.permissionDenied);
    }
    if (native is! GenkitXiaoqiAgentRuntime) {
      throw GenkitException('伴读暂时不可用', status: StatusCode.unavailable);
    }
    await session.run((input, _) async {
      final metadata = input.message?.metadata?['reading_explanation'];
      if (input.message?.role != Role.user || metadata is! Map) {
        throw const FormatException('缺少阅读选段');
      }
      void checkReadingDevice() {
        if (!_officialTools.enabled(readingPluginId)) {
          throw GenkitException(
            '超级阅读插件已停用',
            status: StatusCode.permissionDenied,
          );
        }
        final key = options.context?['_authenticated_device_key'];
        final device = key is String ? _deviceForKey(key) : null;
        if (device?.tenant != tenant || device?.annotationAccount != account) {
          throw GenkitException('阅读授权已撤销', status: StatusCode.permissionDenied);
        }
      }

      final observation = AgentTurnObservation(
        taskId: null,
        sessionId: session.session.sessionId,
        requestId: _uuid.v4(),
        onModel: (_) {},
        checkRoute: (_) {},
        checkTool: (_) => checkReadingDevice(),
        checkAuthority: checkReadingDevice,
      );
      final output = await observation.run(
        () => native.explainReadingPassage(
          tenantId: tenant,
          owner: readingBookOwner(tenant, account),
          input: Map<String, dynamic>.from(metadata),
          cancel: options.cancel,
          onChunk: options.sendChunk,
        ),
      );
      if (output.message case final response?) session.addMessages([response]);
      return TurnResult(finishReason: output.finishReason);
    });
    final last = session.getMessages().lastOrNull;
    return AgentResult(
      message: last?.role == Role.model ? last : null,
      finishReason: session.lastTurnFinishReason,
    );
  }

  bool _canAccessTask(_Device device, Map task) {
    for (final field in ['annotation_account', '_request_account']) {
      if (task[field] != null && task[field] != device.annotationAccount)
        return false;
    }
    return task['remote_agent_turn'] != true ||
        task['_request_account'] != null ||
        task['annotation_account'] != null ||
        task['device_id'] == null ||
        task['device_id'] == device.value['device_id'];
  }

  bool _ownsObservation(_Device device, Map task) =>
      device.tenant == task['tenant_id'] &&
      (task['_request_account'] != null
          ? device.annotationAccount == task['_request_account']
          : task['device_id'] is String &&
                device.value['device_id'] == task['device_id']) &&
      (task['annotation_account'] == null ||
          device.annotationAccount == task['annotation_account']);

  Iterable<(String, StoredDocument)> _taskRecords(String prefix) sync* {
    String? after;
    while (true) {
      final page = store.list(prefix, afterKey: after, limit: 100);
      yield* page;
      if (page.length < 100) break;
      after = page.last.$1;
    }
  }

  UsageDashboard _dashboard(_Device d) => UsageDashboard(
    store,
    tenant: d.tenant,
    device: d.value['device_id'] as String? ?? '',
    account: d.annotationAccount,
    deviceKey: d.key,
    owner: d.betaAccount?['role'] == 'owner',
  );

  Future<Response> _diagnostics(Request request, _Device initial) async {
    try {
      final body = await _body(request, 512 * 1024);
      final device = _deviceForKey(initial.key);
      if (device == null ||
          device.annotationAccount != initial.annotationAccount)
        return _error('请重新登录', 401);
      if (body['timing'] case final Map timing) {
        final id = timing['task'];
        if (id is! String || id.length > 160 || id.contains('/'))
          throw const FormatException();
        final key = 'task/${device.tenant}/$id';
        final current = store.get(key);
        if (current == null ||
            !_ownsObservation(device, current.value) ||
            current.value['_recovery_device_id'] != device.value['device_id'])
          throw const UsageDenied();
        final next = applyDeviceTiming(current.value, timing);
        if (!identical(next, current.value))
          store.put(key, next, current.revision);
        return _json({'v': 3});
      }
      final board = _dashboard(device);
      if (body['directory'] case final Map data) board.sync(data);
      if (body['sync_only'] == true) return _json({'v': 3});
      final q = body['filters'];
      if (q is! Map || q.values.any((v) => v is! String || v.length > 128))
        throw const FormatException();
      final result = await board.query(
        Map<String, String>.from(q),
        DateTime.now().millisecondsSinceEpoch,
      );
      final current = _deviceForKey(device.key);
      if (current == null ||
          device.annotationAccount != current.annotationAccount ||
          device.betaAccount?['role'] != current.betaAccount?['role'])
        throw const UsageDenied();
      return _json(result);
    } on UsageDenied {
      return _error('无权查看或记录已不存在', 403);
    } on FormatException {
      return _error('统计范围已变化，请重新读取', 400);
    }
  }

  Response _usageSummary(_Device device) {
    final states = <String, int>{};
    final samples = <Map>[];
    for (final sample in store.agentUsageRecords(
      device.tenant,
      device.annotationAccount,
      device.value['device_id'] as String?,
    )) {
      final status = _publicTaskStatus(sample['status']).toString();
      samples.add({...sample, 'status': status});
      states.update(status, (count) => count + 1, ifAbsent: () => 1);
    }
    samples.sort(
      (a, b) => ((b['started_at_ms'] as num?) ?? 0).compareTo(
        (a['started_at_ms'] as num?) ?? 0,
      ),
    );
    final recent = [
      for (final sample in samples.take(12))
        {
          for (final field in const [
            'task_id',
            'request_id',
            'session_id',
            'duration_ms',
            'model_calls',
            'last_model_id',
            'error_type',
            'status',
          ])
            if (sample[field] != null) field: sample[field],
        },
    ];
    const model = ModelLimits.deepSeekModelId;
    final limits = ModelLimits.forModel(model);
    return _json({
      ...aggregateAgentUsage(samples),
      'task_statuses': states,
      'recent_tasks': recent,
      'context': {
        'model': model,
        'context_tokens': limits.contextTokens,
        'max_output_tokens': limits.maxOutputTokens,
        'application_budget': limits.applicationBudget,
      },
    });
  }

  _Device? _recoveryDevice(Map task) {
    final key = task['_recovery_device'];
    if (key is! String) return null;
    final device = _deviceForKey(key);
    if (device == null ||
        !_ownsObservation(device, task) ||
        device.value['device_id'] !=
            (task['_recovery_device_id'] ?? task['device_id']))
      return null;
    if (task['_recovery_books'] case final Map books when books.isNotEmpty) {
      final account = device.annotationAccount;
      if (account == null) return null;
      final owner = readingBookOwner(device.tenant, account);
      for (final e in books.entries) {
        if (store.progressiveBooks.status(
              owner,
              e.key as String,
            )?['source_version'] !=
            e.value)
          return null;
      }
    }
    return device;
  }

  void _discoverInterruptedTasks() {
    _restartCandidates.addAll(store.interruptedAgentTasks);
    _recoverDueTasks();
  }

  void _recoverDueTasks() {
    for (final key in _restartCandidates.toList()) {
      if (_restarting.length >= 2) return;
      final value = store.get(key)?.value;
      if (value != null &&
          value['_worker'] != _workerId &&
          (value['_worker_until'] as int? ?? 0) > _now())
        continue;
      _restartCandidates.remove(key);
      if (value == null) {
        store.delete('agent-replay/$key');
        continue;
      }
      if (!const {'running', 'pausing'}.contains(value['status'])) {
        // The task row and the official SDK snapshot have separate commits.
        // Settle a crash in either order from the reserved snapshot identity.
        final snapshot = value['agent_snapshot_id'];
        final session = value['agent_session_id'];
        final tenant = value['tenant_id'];
        if (snapshot is String &&
            session is String &&
            tenant is String &&
            CloudSessionStore(
              store,
            ).hasFinalTaskSnapshot(tenant, session, snapshot)) {
          store.delete('agent-replay/$key');
          continue;
        }
        if (value['status'] == 'completed' &&
            canContinueAgentRead({...value, 'status': 'running'})) {
          _mutateTask(key, (v) => {...v, 'status': 'running'});
        } else {
          if (!const {'paused', 'cancelled'}.contains(value['status']))
            _pauseForForeground(key, 'checkpoint_missing');
          continue;
        }
      }
      _recoverInterruptedRemoteAgentTask(key);
    }
  }

  void _pauseForForeground(String key, String reason) {
    _mutateTask(
      key,
      (v) => {
        ...v,
        'status': _controllers.containsKey(key) ? 'pausing' : 'paused',
        'cancel_requested': true,
        'background_pause_reason': reason,
        'updated_at': _now(),
      },
    );
    _controllers[key]?.cancel('任务需要用户继续');
  }

  Future<void> _retryInterruptedRead(String key) async {
    try {
      final task = store.get(key)?.value;
      if (task == null) return;
      final device = _recoveryDevice(task);
      if (device == null || !canContinueAgentRead(task)) {
        _pauseForForeground(key, 'authority_or_effect');
        return;
      }
      final original = _replayInput(key, task);
      if (original is! Map || task['agent_session_id'] is! String) {
        _pauseForForeground(key, 'missing_input');
        return;
      }
      final context = {
        'tenant_id': device.tenant,
        'device_id': device.value['device_id'],
        '_authenticated_device_key': device.key,
        if (device.annotationAccount case final account?)
          '_annotation_account': account,
        '_reading_discussion': task['_recovery_reading'] == true,
        '_background_restart': true,
        '_agent_invocation_id': _uuid.v4(),
      };
      final parent = task['_recovery_parent'] as String?;
      final sessionId = task['agent_session_id'] as String;
      if (parent == null &&
          await CloudSessionStore(
                store,
              ).getSnapshot(sessionId: sessionId, context: context) !=
              null) {
        _pauseForForeground(key, 'session_advanced');
        return;
      }
      // Claim against the observed revision. Competing hosts see the lease.
      final current = store.get(key);
      if (current == null ||
          !canContinueAgentRead(current.value) ||
          (current.value['_worker_until'] as int? ?? 0) > _now() &&
              current.value['_worker'] != _workerId)
        return;
      store.put(key, {
        ...current.value,
        '_worker': _workerId,
        '_worker_until': _now() + 35,
        'background_running': true,
      }, current.revision);
      await _remoteAgent.action.run(
        AgentInput.fromJson(Map<String, dynamic>.from(original)),
        init: AgentInit(sessionId: sessionId, snapshotId: parent),
        context: context,
      );
      if (store.get(key)?.value['status'] == 'running')
        _pauseForForeground(key, 'recovery_incomplete');
    } on RevisionConflict {
      // Another worker now owns this task.
    } on Object {
      if (store.get(key)?.value['status'] == 'running')
        _pauseForForeground(key, 'recovery_failed');
    } finally {
      _restarting.remove(key);
      _recoverDueTasks();
    }
  }

  Map? _replayInput(String key, Map task) {
    final record = store.get('agent-replay/$key')?.value;
    return record != null && record['snapshot'] == task['agent_snapshot_id']
        ? record['input'] as Map?
        : null;
  }

  AgentTurnObservation _observeTurn(
    String key,
    String taskId,
    String sessionId,
    String requestId,
  ) {
    void check() {
      final value = store.get(key)?.value;
      if (value == null ||
          _recoveryDevice(value) == null ||
          value['cancel_requested'] == true) {
        _pauseForForeground(key, 'authority_or_stop');
        throw StateError('任务已暂停');
      }
      if (value['background_running'] == true && !canContinueAgentRead(value)) {
        _pauseForForeground(key, 'foreground_required');
        throw StateError('任务需要用户继续');
      }
    }

    return AgentTurnObservation(
      taskId: taskId,
      sessionId: sessionId,
      requestId: requestId,
      checkAuthority: check,
      onStep: (step) => _mutateTask(
        key,
        (v) => v['observability']?['request_id'] == requestId
            ? withUsageEvent(v, step)
            : v,
      ),
      latestSteeringSequence: () => _liveSteeringSequences[key] ?? 0,
      checkRoute: (readOnly) {
        _mutateTask(
          key,
          (v) => {
            ...v,
            'background_read_only':
                readOnly && v['background_effectful'] != true,
          },
        );
        check();
      },
      checkTool: (name) {
        if (!backgroundReadTools.contains(name)) {
          _mutateTask(
            key,
            (v) => {
              ...v,
              'background_read_only': false,
              'background_effectful': true,
            },
          );
        }
        check();
        if (!name.startsWith('effect/')) {
          try {
            stderr.writeln(
              jsonEncode(
                AgentTurnObservation.record('tool_dispatch', taskId, {
                  'tool_name': name,
                }),
              ),
            );
          } on Object {
            /* A closed log sink does not cancel a permitted read. */
          }
        }
      },
      onModel: (sample) => _mutateTask(
        key,
        (v) => {
          ...v,
          'observability': addModelSample(
            v['observability'] as Map? ?? const {},
            sample,
          ),
        },
      ),
    );
  }

  void _pauseExpiredTaskLeases() {
    final now = _now();
    for (final key in _leasedTaskKeys.toList(growable: false)) {
      final document = store.get(key);
      if (document == null) {
        _leasedTaskKeys.remove(key);
        continue;
      }
      final value = document.value;
      if (_controllers.containsKey(key) && value['_worker'] == _workerId) {
        if (_recoveryDevice(value) == null) {
          _pauseForForeground(key, 'authority_revoked');
          continue;
        }
        _mutateTask(key, (v) => {...v, '_worker_until': now + 35});
      }
      if (value['remote_agent_turn'] != true ||
          value['lease_required'] != true ||
          !const {'queued', 'running'}.contains(value['status'])) {
        _leasedTaskKeys.remove(key);
        continue;
      }
      final storedHeartbeat =
          value['last_client_heartbeat_at']?.toString() ?? '';
      final seconds = int.tryParse(storedHeartbeat);
      final legacyDate = seconds == null
          ? DateTime.tryParse(storedHeartbeat)
          : null;
      final heartbeat =
          seconds ??
          (legacyDate == null
              ? null
              : legacyDate.millisecondsSinceEpoch ~/ 1000);
      if (heartbeat == null || now - heartbeat < 60) continue;
      if (canContinueAgentRead(value) && _recoveryDevice(value) != null) {
        if (value['background_running'] != true)
          _mutateTask(key, (v) => {...v, 'background_running': true});
        continue;
      }
      final updated = _mutateTask(
        key,
        (current) => {
          ...current,
          'status': 'pausing',
          'cancel_requested': true,
          'pause_reason': 'client_disconnected',
          'lease_expired_at': _now(),
          'updated_at': _now(),
        },
      );
      if (updated?.value['status'] != 'pausing') continue;
      _leasedTaskKeys.remove(key);
      _controllers[key]?.cancel('客户端连接已中断，任务已暂停');
      _appendEvent(key, {
        'type': 'status',
        'status': 'pausing',
        'reason': 'client_disconnected',
      });
    }
  }

  Map<String, dynamic> _agentRequestContext(RequestData request) {
    if (request.headers['x-xiaoqi-contract'] != apiContractVersion) {
      throw GenkitException(
        contractMismatch(request.headers['x-xiaoqi-contract']),
        status: StatusCode.failedPrecondition,
      );
    }
    final device = _resolveDevice(request.headers['authorization']);
    if (device == null) {
      throw GenkitException(
        '登录状态已失效，请重新登录',
        status: StatusCode.unauthenticated,
      );
    }
    final memoryAvailable = _officialTools.enabled(memorySkill);
    return {
      'tenant_id': device.tenant,
      'device_id': device.value['device_id'],
      '_authenticated_device_key': device.key,
      if (memoryAvailable &&
          device.annotationAccount != null &&
          request.headers['x-pi-memory-tools'] == memoryVersion)
        '_memory_tools': memoryVersion,
      if (memoryAvailable &&
          device.annotationAccount != null &&
          request.headers['x-pi-memory-match'] == '1')
        '_memory_match': true,
      if (memoryAvailable &&
          device.annotationAccount != null &&
          request.headers.containsKey('x-pi-memory'))
        '_device_memory': readDeviceMemory(request.headers['x-pi-memory']),
      if (device.annotationAccount case final account?)
        '_annotation_account': account,
    };
  }

  Future<Response> _selectReadingDiscussion(
    Request request,
    _Device device,
    String book,
    String workflow,
  ) async {
    final account = device.annotationAccount;
    if (account == null) return _error('请先登录个人账号', 403);
    try {
      if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(book)) {
        throw const FormatException('书籍 ID 无效');
      }
      _safeId(workflow, '讨论 ID');
      final payload = await _body(request, 2048);
      if (!payload.containsKey('snapshot_id')) {
        throw const FormatException('缺少已选快照');
      }
      final rawSnapshotId = payload['snapshot_id'];
      final owner = readingBookOwner(device.tenant, account);
      final summaries = ReadingDiscussionSummaries(store);
      if (rawSnapshotId == null) {
        summaries.select(
          owner: owner,
          bookKey: book,
          workflow: workflow,
          sessionId: null,
          snapshotId: null,
          turns: const [],
        );
        return _json({'ok': true});
      }
      if (rawSnapshotId is! String) {
        throw const FormatException('快照 ID 无效');
      }
      final snapshotId = _safeId(rawSnapshotId, '快照 ID');
      final sessions = CloudSessionStore(store);
      final context = <String, dynamic>{
        'tenant_id': device.tenant,
        '_annotation_account': account,
        '_reading_discussion': true,
      };
      Future<SessionSnapshot?> load(String id) =>
          sessions.getSnapshot(snapshotId: id, context: context);
      final selected = await load(snapshotId);
      final sessionId = selected?.sessionId;
      if (selected == null ||
          sessionId == null ||
          !sessions.ownsReadingSession(
            device.tenant,
            sessionId,
            account,
            book,
            workflow,
          )) {
        return _error('伴读快照不存在', 404);
      }
      if (!_completedSnapshot(selected)) {
        return _error('伴读快照尚未完成', 409);
      }

      final turns = <ReadingDiscussionTurn>[];
      SessionSnapshot? snapshot = selected;
      for (
        var i = 0;
        i < ReadingDiscussionSummaries.maxTurns && snapshot != null;
        i++
      ) {
        if (snapshot.sessionId != sessionId) break;
        final turn = _readingDiscussionTurn(snapshot, book, workflow);
        if (turn != null) turns.add(turn);
        final parent = snapshot.parentId;
        snapshot = parent == null ? null : await load(parent);
      }
      summaries.select(
        owner: owner,
        bookKey: book,
        workflow: workflow,
        sessionId: sessionId,
        snapshotId: snapshotId,
        turns: turns.where(
          (turn) => turn.sourceVersions.every(
            (version) =>
                store.progressiveBooks.hasSourceVersion(owner, book, version),
          ),
        ),
      );
      return _json({'ok': true});
    } on FormatException catch (error) {
      return _error(error.message, 400);
    }
  }

  static ReadingDiscussionTurn? _readingDiscussionTurn(
    SessionSnapshot snapshot,
    String book,
    String workflow,
  ) {
    if (!_completedSnapshot(snapshot)) return null;
    final messages = snapshot.state?.messages ?? const <Message>[];
    final answer = messages.lastOrNull;
    if (answer?.role != Role.model) return null;
    final userIndex = messages.lastIndexWhere(
      (message) => message.role == Role.user,
    );
    if (userIndex < 0) return null;
    final config = messages[userIndex].metadata?[_remoteAgentTurnMetadataKey];
    if (config is! Map ||
        config['reading_companion_book'] != book ||
        config[_readingDiscussionTaskContextKey] == true ||
        config['workflow_id'] != workflow)
      return null;
    final versions = config[_readingDiscussionVersionsKey];
    if (versions is! List || versions.isEmpty) return null;
    final version = RegExp(r'^[0-9a-f]{64}$');
    if (versions.any((value) => value is! String || !version.hasMatch(value))) {
      return null;
    }
    return (
      snapshotId: snapshot.snapshotId,
      userText: config['current_turn_text']?.toString() ?? '',
      answerText: answer!.content.map((part) => part.text).nonNulls.join(),
      sourceVersions: versions.cast<String>(),
    );
  }

  static bool _completedSnapshot(SessionSnapshot snapshot) =>
      snapshot.status == SnapshotStatus.completed &&
      snapshot.error == null &&
      (snapshot.finishReason == null ||
          snapshot.finishReason == AgentFinishReason.stop);

  Future<(AgentInput, AgentInit, String)?> _explicitInterruptedInput(
    AgentInput? input,
    AgentInit? init,
    Map<String, dynamic>? context,
  ) async {
    final expected = init?.snapshotId;
    if (input?.message?.metadata?['xiaoqi_agent_resume'] is! Map ||
        expected == null ||
        context == null)
      return null;
    final snapshots = CloudSessionStore(store);
    if (await snapshots.getSnapshot(snapshotId: expected, context: context) !=
        null)
      return null;
    final deviceKey = context['_authenticated_device_key'];
    final device = deviceKey is String ? _deviceForKey(deviceKey) : null;
    if (device == null) return null;
    for (final (key, doc) in _taskRecords('task/${device.tenant}/')) {
      final value = doc.value;
      if (value['agent_snapshot_id'] != expected ||
          value['status'] != 'paused' ||
          !_ownsObservation(device, value) ||
          value['_recovery_reading'] !=
              (context['_reading_discussion'] == true) ||
          _controllers.containsKey(key) ||
          _restarting.contains(key))
        continue;
      final marker = input?.message?.metadata?[_remoteAgentTurnMetadataKey];
      if (marker is Map && marker['task_id'] != value['task_id']) {
        throw GenkitException(
          '恢复任务与原消息不匹配。',
          status: StatusCode.failedPrecondition,
        );
      }
      final original = _replayInput(key, value);
      final sessionId = value['agent_session_id'];
      if (original is! Map ||
          sessionId is! String ||
          init?.sessionId != null && init?.sessionId != sessionId)
        return null;
      final parent = value['_recovery_parent'] as String?;
      if (parent == null &&
          await snapshots.getSnapshot(sessionId: sessionId, context: context) !=
              null)
        return null;
      return (
        AgentInput.fromJson(Map<String, dynamic>.from(original)),
        AgentInit(sessionId: sessionId, snapshotId: parent),
        value['task_id'] as String,
      );
    }
    return null;
  }

  Future<void> _requireResumeIntent(
    AgentInput? input,
    AgentInit? init,
    Map<String, dynamic>? context,
  ) async {
    if (input?.message != null ||
        input?.resume?.respond?.isNotEmpty == true ||
        input?.resume?.restart?.isNotEmpty == true ||
        init == null ||
        context == null) {
      return;
    }
    final snapshotId = init.snapshotId;
    final sessionId = snapshotId == null ? init.sessionId : null;
    final tenant = context['tenant_id'];
    if (tenant is! String || (snapshotId == null && sessionId == null)) return;
    final snapshot = await CloudSessionStore(store).getSnapshot(
      snapshotId: snapshotId,
      sessionId: sessionId,
      context: context,
    );
    final latestUser = snapshot?.state?.messages
        ?.where((message) => message.role == Role.user)
        .lastOrNull;
    final turn = latestUser?.metadata?[_remoteAgentTurnMetadataKey];
    final taskId = turn is Map ? turn['task_id'] : null;
    if (taskId is! String) return;
    final status = _recoverInterruptedRemoteAgentTask(
      'task/$tenant/$taskId',
    )?.value['status'];
    if (status == 'paused' || status == 'pausing') {
      throw GenkitException(
        '任务已停止，请点击继续以恢复',
        status: StatusCode.failedPrecondition,
      );
    }
  }

  // Only short-lived mutual exclusion. SessionStore owns all history.
  final _compacting = <(String, String)>{};
  final _activeChats = <(String, String), int>{};

  Future<Response> _chatContext(
    Request request,
    _Device device, {
    required bool apply,
  }) async {
    final account = device.annotationAccount;
    if (account == null) return _error('请先登录个人账号', 403);
    final tenant = device.tenant;
    final skills = BuiltinSkillPreferences(store, tenant, account);
    final menu = ToolMenuPreferences(store, tenant, account);
    bool enabled() =>
        skills.enabled(compressionSkill) &&
        menu.overrides.contains('builtin:$compressionSkill');
    if (!enabled()) return _error('请先在市场开启上下文压缩', 403);
    final String id;
    try {
      final data = await _body(request, 1024);
      if (data.length != 1 || data['snapshot_id'] is! String) {
        throw const FormatException('请选择当前对话');
      }
      id = _safeId(data['snapshot_id'], '快照 ID');
    } on FormatException catch (e) {
      return _error(e.message, 400);
    }
    final snapshots = CloudSessionStore(store);
    final context = {'tenant_id': tenant, '_annotation_account': account};
    final parent = await snapshots.getSnapshot(
      snapshotId: id,
      context: context,
    );
    final session = parent?.sessionId;
    final messages = parent?.state?.messages;
    if (parent == null ||
        session == null ||
        messages == null ||
        snapshots.readingSessionClaimed(tenant, session) ||
        (snapshots.annotationSessionOwner(tenant, session) != account &&
            !_canClaimExistingSession(
              tenant,
              parent,
              account,
              device.value['device_id'],
            ))) {
      return _error('对话不存在', 404);
    }
    final turn = messages
        .where((m) => m.role == Role.user)
        .lastOrNull
        ?.metadata?[_remoteAgentTurnMetadataKey];
    final taskId = turn is Map ? turn['task_id'] : null;
    final task = taskId is String
        ? store.get('task/$tenant/$taskId')?.value
        : null;
    if (task == null ||
        task['agent_session_id'] != session ||
        task['_request_account'] != null &&
            task['_request_account'] != account ||
        task['annotation_account'] != null &&
            task['annotation_account'] != account ||
        task['_recovery_reading'] == true) {
      return _error('对话不存在', 404);
    }
    final key = (tenant, session);
    if (!_completedSnapshot(parent) ||
        messages.lastOrNull?.role != Role.model ||
        task['status'] != 'completed' ||
        _activeChats.containsKey(key) ||
        _compacting.contains(key)) {
      return _error('当前对话尚未完成，暂不支持压缩', 409);
    }
    final cancellation = CancellationController();
    if (apply) _compacting.add(key);
    try {
      final childId =
          'compact_${sha256.convert(utf8.encode('$tenant/$session/$id'))}';
      final prior = apply
          ? await snapshots.getSnapshot(snapshotId: childId, context: context)
          : null;
      bool authorized() =>
          _deviceForKey(device.key)?.annotationAccount == account && enabled();
      if (!authorized()) return _error('请重新检查账号和开关', 403);
      if (prior?.parentId == id && prior?.sessionId == session) {
        return _json({'status': 'compressed', 'snapshot_id': childId});
      }
      final result =
          await compactBranch(
            messages,
            apply: apply,
            cancel: cancellation.token,
            compressor: () {
              final host = runtime;
              if (host is! GenkitXiaoqiAgentRuntime || !authorized())
                throw StateError('不可用');
              return host.manualCompressor();
            },
          ).timeout(
            const Duration(minutes: 2),
            onTimeout: () {
              cancellation.cancel('压缩超时');
              throw TimeoutException('压缩超时');
            },
          );
      if (!authorized()) return _error('请重新检查账号和开关', 403);
      if (!apply) {
        final usage = task['observability'];
        final samples = usage is Map ? usage['calls'] : null;
        final last = samples is List ? samples.lastOrNull : null;
        final input = last is Map ? last['input'] : null;
        final output = last is Map ? last['output'] : null;
        // A provider sample applies only to the exact snapshot that generated it.
        // A compacted branch has not made another chat request yet.
        final tokens =
            task['agent_snapshot_id'] == id && input is num && input > 0
            ? input + (output is num ? output : 0)
            : result.before;
        final percent = (tokens * 100 / ModelLimits.deepSeek.contextTokens)
            .clamp(0, 100);
        return _json({'status': 'usage', 'percent': percent});
      }
      if (identical(result.history, messages))
        return _json({'status': 'unchanged'});
      final child = SessionSnapshot(
        snapshotId: childId,
        sessionId: session,
        parentId: id,
        createdAt: DateTime.now().toUtc().toIso8601String(),
        status: SnapshotStatus.completed,
        finishReason: AgentFinishReason.stop,
        state: SessionState.fromJson({
          ...parent.state!.toJson(),
          'messages': result.history.map((m) => m.toJson()).toList(),
        }),
      );
      final saved = await snapshots.saveSnapshot(
        childId,
        (existing) => existing == null ? child : null,
        context: context,
      );
      if (saved == null) return _error('对话已更新，请重试', 409);
      return _json({'status': 'compressed', 'snapshot_id': saved});
    } on Object {
      return _error('压缩未完成，请稍后重试', 503);
    } finally {
      if (apply) _compacting.remove(key);
    }
  }

  Future<AgentResult> _runRemoteAgent(
    SessionRunner<Map<String, dynamic>> session,
    AgentFnOptions options,
  ) async {
    final key = (
      options.context?['tenant_id']?.toString() ?? '',
      session.session.sessionId,
    );
    if (_compacting.contains(key)) {
      throw GenkitException('正在压缩上下文', status: StatusCode.failedPrecondition);
    }
    _activeChats[key] = (_activeChats[key] ?? 0) + 1;
    try {
      return await _executeRemoteAgent(session, options);
    } finally {
      final remaining = _activeChats[key]! - 1;
      if (remaining == 0) {
        _activeChats.remove(key);
      } else {
        _activeChats[key] = remaining;
      }
    }
  }

  Future<AgentResult> _executeRemoteAgent(
    SessionRunner<Map<String, dynamic>> session,
    AgentFnOptions options,
  ) async {
    String? executedTenantId;
    String? executedTaskId;
    String? executedSnapshotId;
    await session.run((input, turnContext) async {
      final context = options.context ?? const <String, dynamic>{};
      final tenantId = context['tenant_id']?.toString() ?? '';
      if (tenantId.isEmpty) {
        throw GenkitException(
          '登录状态已失效，请重新登录',
          status: StatusCode.unauthenticated,
        );
      }
      executedTenantId = tenantId;
      if (input.message case final message? when message.role != Role.user) {
        throw const FormatException('新消息必须来自用户，工具答复请使用原中断继续');
      }
      final parentSnapshot = session.lastSnapshot;
      var messages = normalizeToolHistory(
        _bindMaterialSourceSnapshot(session.getMessages(), parentSnapshot),
      );
      final rawResume = input.message?.metadata?['xiaoqi_agent_resume'];
      final resumeControl = rawResume is Map
          ? Map<String, dynamic>.from(rawResume)
          : null;
      if (input.message?.role == Role.user &&
          input.resume == null &&
          resumeControl == null) {
        messages = _messagesForNewInput(messages);
      }
      var currentUserIndex = messages.lastIndexWhere(
        (message) => message.role == Role.user,
      );
      if (currentUserIndex < 0) {
        throw const FormatException('Genkit Agent 当前回合缺少用户消息');
      }
      var currentUser = messages[currentUserIndex];
      final rawConfig = currentUser.metadata?[_remoteAgentTurnMetadataKey];
      Map<String, dynamic>? config = rawConfig is Map
          ? Map<String, dynamic>.from(rawConfig)
          : null;
      if (config == null) {
        // A2UI's actionToMessage helper only carries the action payload. The
        // app-level turn metadata belongs to the preceding user turn, so
        // inherit it when a client sends a structurally valid action message.
        for (final message in messages.reversed.skip(1)) {
          final previous = message.metadata?[_remoteAgentTurnMetadataKey];
          if (previous is Map) {
            config = Map<String, dynamic>.from(previous);
            break;
          }
        }
      }
      if (config == null) {
        throw const FormatException('Genkit Agent 回合参数缺失');
      }
      if (config['book_search_id'] != null && !_bookSearch.available) {
        throw GenkitException('网上找书已停用', status: StatusCode.permissionDenied);
      }
      if (context['_reading_discussion'] == true &&
          !_officialTools.enabled(readingPluginId)) {
        throw GenkitException('超级阅读插件已停用', status: StatusCode.permissionDenied);
      }
      if (resumeControl != null) {
        // This is a transport marker for an aborted turn, not a user message.
        // Remove it before the Genkit session is persisted so history remains
        // the original conversation branch.
        if (messages.isNotEmpty &&
            messages.last.metadata?['xiaoqi_agent_resume'] is Map) {
          messages = messages.take(messages.length - 1).toList();
          session.setMessages(messages);
        }
        currentUserIndex = messages.lastIndexWhere(
          (message) => message.role == Role.user,
        );
        if (currentUserIndex < 0) {
          throw const FormatException('恢复快照缺少原始用户消息');
        }
        currentUser = messages[currentUserIndex];
        final originalTurn = currentUser.metadata?[_remoteAgentTurnMetadataKey];
        if (originalTurn is Map) {
          if (config['task_id'] != originalTurn['task_id']) {
            throw GenkitException(
              '恢复任务与原消息不匹配。',
              status: StatusCode.failedPrecondition,
            );
          }
          // This is the same request, with provider-specific settings and
          // tool history tied to its original model.
          for (final key in ['model_id', 'reasoning_level']) {
            if (originalTurn.containsKey(key)) {
              config[key] = originalTurn[key];
            } else {
              config.remove(key);
            }
          }
        }
      }
      final taskId = _safeId(config['task_id'], '任务 ID');
      final annotationGroups = parseAnnotationGroups(
        config['annotation_groups'],
      );
      final isAnnotationBatch =
          config['annotation_batch'] == true || annotationGroups.isNotEmpty;
      final annotationAccount = context['_annotation_account'] as String?;
      final sessionStore = CloudSessionStore(store);
      final sessionId = session.session.sessionId;
      final readingDiscussion = context['_reading_discussion'] == true;
      final privateDeviceTools =
          annotationAccount != null &&
          (context['_memory_tools'] == memoryVersion ||
              config['app_tools_protocol'] == appActionsVersion ||
              config['device_note_tools'] == true ||
              config['device_file_lookup'] == true);
      final rawReadingVersion = config['reading_companion_version'];
      final readingVersion =
          rawReadingVersion is String &&
              RegExp(r'^[0-9a-f]{64}$').hasMatch(rawReadingVersion)
          ? rawReadingVersion
          : null;
      if (readingDiscussion) {
        final book = config['reading_companion_book'];
        if (annotationAccount == null ||
            book is! String ||
            !RegExp(r'^[0-9a-f]{64}$').hasMatch(book)) {
          throw GenkitException(
            '伴读会话缺少有效书籍',
            status: StatusCode.failedPrecondition,
          );
        }
        sessionStore.claimReadingSession(
          tenantId,
          sessionId,
          annotationAccount,
          book,
          readingVersion,
          _safeId(config['workflow_id'], '讨论 ID'),
        );
      } else if (sessionStore.readingSessionClaimed(tenantId, sessionId)) {
        throw GenkitException('会话不存在', status: StatusCode.notFound);
      }
      final sessionOwner = sessionStore.annotationSessionOwner(
        tenantId,
        sessionId,
      );
      if (sessionOwner != null && sessionOwner != annotationAccount) {
        throw GenkitException('会话不存在', status: StatusCode.notFound);
      }
      if (privateDeviceTools && sessionOwner == null) {
        final parent = session.lastSnapshot;
        if (parent != null &&
            !_canClaimExistingSession(
              tenantId,
              parent,
              annotationAccount,
              context['device_id'],
            )) {
          throw GenkitException('会话不存在', status: StatusCode.notFound);
        }
        sessionStore.claimAnnotationSession(
          tenantId,
          sessionId,
          annotationAccount,
        );
      }
      if (isAnnotationBatch && annotationAccount == null) {
        throw GenkitException(
          '注释批次须使用个人账号发送',
          status: StatusCode.permissionDenied,
        );
      }

      final rawLegacyHistory = config['legacy_history'];
      if (messages.length == 1 && rawLegacyHistory is List) {
        messages = [
          ...agentMessagesFromRequest(rawLegacyHistory, history: true),
          currentUser,
        ];
      }
      final cleanConfig =
          resolveCapabilityScope(
              config,
              messages
                  .take(
                    messages.lastIndexWhere(
                      (message) => message.role == Role.user,
                    ),
                  )
                  .toList()
                  .reversed
                  .where((message) => message.role == Role.user)
                  .map(
                    (message) => message.metadata?[_remoteAgentTurnMetadataKey],
                  )
                  .whereType<Map>()
                  .where((value) {
                    final contextIds =
                        config?['work_context_message_ids'] as List?;
                    return contextIds == null ||
                        contextIds
                            .map((id) => id.toString())
                            .contains(value['user_message_id']?.toString());
                  })
                  .map((value) => Map<String, dynamic>.from(value)),
            )
            ..remove('legacy_history')
            ..remove(_readingDiscussionVersionsKey)
            ..remove(_readingDiscussionTaskContextKey)
            // These are one-request transport controls, never conversation data.
            ..remove('_continue_aborted_turn');
      final learningTask = cleanConfig['learning_task_id'];
      final materials = cleanConfig['materials'];
      var hasReadingTaskContext =
          readingDiscussion &&
          (learningTask is int && learningTask > 0 ||
              (session.lastSnapshot?.state?.messages?.any((message) {
                    final turn = message.metadata?[_remoteAgentTurnMetadataKey];
                    return message.role == Role.user &&
                        turn is Map &&
                        turn[_readingDiscussionTaskContextKey] == true;
                  }) ??
                  false));
      // Task sources stay in their conversation. Later answers can still use
      // that history, so the selected branch remains scoped on follow-up turns.
      final readingSourceVersions = <String>{
        if (readingDiscussion && readingVersion != null) readingVersion,
      };
      SkillMarket(store).applyRetirement(
        tenantId,
        cleanConfig,
        task: store.get('task/$tenantId/$taskId')?.value,
        dropInheritedSelections:
            cleanConfig['capability_scope_operation'] == 'inherit',
      );
      var hasAuthorizedReadingBook = false;
      final authorizedBooks = <String, String>{};
      if (materials is List &&
          materials.whereType<Map>().any(
            (material) => material.containsKey('reading_book_id'),
          )) {
        final bookOwner = annotationAccount == null
            ? null
            : readingBookOwner(tenantId, annotationAccount);
        final scopedBook = readingDiscussion
            ? config['reading_companion_book']
            : null;
        final scoped = <Object?>[];
        for (final material in materials) {
          if (material is! Map || !material.containsKey('reading_book_id')) {
            scoped.add(material);
            continue;
          }
          final id = material['reading_book_id'];
          if (bookOwner == null || id is! String) continue;
          final status = store.progressiveBooks.status(bookOwner, id);
          if (status == null) continue;
          final version = status['source_version'] as String;
          final knowledgeReference = material['knowledge_reference'] == true;
          if (readingDiscussion) {
            if (knowledgeReference) {
              final alias = material['id'];
              final referenceId = alias is String && alias.length <= 128
                  ? RegExp(
                      r'^learning-[1-9][0-9]*-reading-book-(.+)$',
                    ).firstMatch(alias)?.group(1)
                  : null;
              // The task and alias come from Flutter's local knowledge base.
              // They never substitute for the authenticated book lookup above.
              if ((material['selected_reference'] != true &&
                      (learningTask is! int || learningTask <= 0)) ||
                  material['kind'] != 'document' ||
                  referenceId != id) {
                continue;
              }
            } else if (status['book_key'] != scopedBook ||
                (readingVersion != null && readingVersion != version)) {
              continue;
            } else {
              readingSourceVersions.add(version);
            }
          }
          hasAuthorizedReadingBook = true;
          authorizedBooks[id] = version;
          scoped.add(material);
        }
        cleanConfig['materials'] = scoped;
      }
      // Only accepted references can change the scope of a book discussion.
      final accepted = cleanConfig['materials'];
      if (readingDiscussion &&
          accepted is List &&
          accepted.whereType<Map>().any((item) {
            final id = item['id'];
            return id is String &&
                (id.startsWith('notes-') || id.startsWith('learning-'));
          })) {
        hasReadingTaskContext = true;
      }
      if (hasReadingTaskContext) {
        cleanConfig[_readingDiscussionTaskContextKey] = true;
      }
      if (annotationAccount != null &&
          (isAnnotationBatch ||
              !readingDiscussion && hasAuthorizedReadingBook)) {
        final parent = session.lastSnapshot;
        if (!readingDiscussion &&
            hasAuthorizedReadingBook &&
            sessionOwner == null &&
            parent != null &&
            !_canClaimExistingSession(
              tenantId,
              parent,
              annotationAccount,
              context['device_id'],
            )) {
          throw GenkitException('会话不存在', status: StatusCode.notFound);
        }
        sessionStore.claimAnnotationSession(
          tenantId,
          sessionId,
          annotationAccount,
        );
      }
      currentUserIndex = messages.lastIndexWhere(
        (message) => message.role == Role.user,
      );
      final latestUser = messages[currentUserIndex];
      final latestUserContent = _legacyMessageFor(latestUser)['content'];
      if (!cleanConfig.containsKey('current_turn_text')) {
        final derivedTurnText = latestUserContent is List
            ? latestUserContent
                  .whereType<Map>()
                  .map((part) => part['text']?.toString() ?? '')
                  .where((part) => part.isNotEmpty)
                  .join('\n')
            : latestUserContent?.toString() ?? '';
        cleanConfig['current_turn_text'] = derivedTurnText;
      }
      messages[currentUserIndex] = Message(
        role: latestUser.role,
        content: latestUser.content,
        metadata: {
          ...?latestUser.metadata,
          _remoteAgentTurnMetadataKey: cleanConfig,
          if (cleanConfig['user_message_id'] case final String id)
            'xiaoqi_work_message_id': id,
        },
      );
      final workContextIds = (cleanConfig['work_context_message_ids'] as List?)
          ?.map((value) => value.toString())
          .where((value) => value.isNotEmpty)
          .toSet();
      var executionMessages = messages;
      if (workContextIds != null && workContextIds.isNotEmpty) {
        final scopedMessages = <Message>[];
        final publicDialogueMessages = <Message>[];
        String? currentContextMessageId;
        for (final message in messages) {
          if (message.role == Role.user) {
            currentContextMessageId = null;
            final turnMetadata = message.metadata?[_remoteAgentTurnMetadataKey];
            if (turnMetadata is Map &&
                turnMetadata['user_message_id'] != null) {
              currentContextMessageId = turnMetadata['user_message_id']
                  .toString();
            } else if (message.metadata?['xiaoqi_work_message_id'] != null) {
              currentContextMessageId = message
                  .metadata!['xiaoqi_work_message_id']
                  .toString();
            }
          } else if (message.metadata?['xiaoqi_work_parent_message_id'] !=
              null) {
            currentContextMessageId = message
                .metadata!['xiaoqi_work_parent_message_id']
                .toString();
          }
          if ((message.role == Role.system &&
                  (message.metadata?['xiaoqi_work_message_id'] == null ||
                      workContextIds.contains(
                        message.metadata?['xiaoqi_work_message_id'].toString(),
                      ))) ||
              (currentContextMessageId != null &&
                  workContextIds.contains(currentContextMessageId))) {
            scopedMessages.add(message);
          }
          if (_isPublicDialogueMessage(message)) {
            publicDialogueMessages.add(message);
          }
        }
        executionMessages = scopedMessages;
        // Conversation history is readable context; it is not execution scope.
        // Keep public user/assistant text from the selected session branch while
        // leaving tools, artifacts, system prompts and permissions scoped.
        final publicIds = publicDialogueMessages
            .map((message) => identityHashCode(message))
            .toSet();
        messages = [
          for (final message in messages)
            if (scopedMessages.contains(message) ||
                publicIds.contains(identityHashCode(message)))
              message,
        ];
      }
      currentUserIndex = messages.lastIndexWhere(
        (message) => message.role == Role.user,
      );
      if (currentUserIndex < 0) {
        throw const FormatException('当前工作上下文缺少用户消息');
      }
      currentUser = messages[currentUserIndex];
      session.setMessages(messages);

      // Public history on the selected branch can locate a prior deliverable
      // even after the work scope changes. Never grant it to scripts or plugins.
      final recentTaskIds = messages
          .take(currentUserIndex)
          .where((m) => m.role == Role.user)
          .map((m) => m.metadata?[_remoteAgentTurnMetadataKey])
          .whereType<Map>()
          .map((m) => m['task_id']?.toString() ?? '')
          .where((id) => id.isNotEmpty && id != taskId);
      final request = Map<String, dynamic>.from(cleanConfig)
        ..['remote_agent'] = true
        ..['_reading_discussion'] = readingDiscussion
        ..['_recent_files'] = visibleTaskArtifacts(
          store,
          tenantId,
          recentTaskIds,
          annotationAccount: annotationAccount,
          deviceId: context['device_id'],
        )
        ..['_visible_artifacts'] = visibleTaskArtifacts(
          store,
          tenantId,
          executionMessages
              .take(
                executionMessages.lastIndexWhere(
                  (message) => message.role == Role.user,
                ),
              )
              .where((m) => m.role == Role.user)
              .map((m) => m.metadata?[_remoteAgentTurnMetadataKey])
              .whereType<Map>()
              .map((m) => m['task_id']?.toString() ?? ''),
          annotationAccount: annotationAccount,
          deviceId: context['device_id'],
        );
      if (resumeControl != null) {
        request['_continue_aborted_turn'] = true;
      }
      if (request.containsKey('text_continuation_of')) {
        final previous = _safeId(request['text_continuation_of'], '原任务 ID');
        final sourceKey = 'task/$tenantId/$previous';
        final source = store.get(sourceKey)?.value;
        final deviceKey = context['_authenticated_device_key'];
        final device = deviceKey is String ? _deviceForKey(deviceKey) : null;
        if (device == null ||
            source == null ||
            previous == taskId ||
            !_textContinuationSafe(device, sourceKey, source) ||
            source['_recovery_parent'] != turnContext.parentSnapshotId ||
            input.message?.role != Role.user ||
            !input.message!.content.every((part) => part.isText) ||
            (materials is List && materials.isNotEmpty) ||
            readingDiscussion ||
            isAnnotationBatch ||
            input.resume != null) {
          throw GenkitException(
            '无法确认原任务已停止或原会话已变化，请先核对原回复。',
            status: StatusCode.failedPrecondition,
          );
        }
      }
      _ensureRemoteAgentTask(
        tenantId,
        taskId,
        context['device_id'],
        annotationAccount: annotationAccount,
        allowPrivateClaim: privateDeviceTools,
        privateAnnotations:
            isAnnotationBatch ||
            privateDeviceTools ||
            sessionOwner != null ||
            readingDiscussion ||
            hasAuthorizedReadingBook,
      );
      try {
        _bindRemoteUserMessage(tenantId, taskId, request);
      } on FormatException catch (error) {
        if (store
                .get('task/$tenantId/$taskId')
                ?.value['user_message_binding'] ==
            null) {
          _setRemoteAgentTaskStatus(tenantId, taskId, 'failed');
        }
        throw GenkitException(
          error.message,
          status: StatusCode.failedPrecondition,
        );
      }
      final executionKey = 'task/$tenantId/$taskId';
      final settled = store.get(executionKey)!.value;
      final hasResumeAction =
          input.resume?.respond?.isNotEmpty == true ||
          input.resume?.restart?.isNotEmpty == true;
      final pending = const {
        'waiting_for_user',
        'awaiting_network_permission',
      }.contains(settled['status']);
      final done = const {
        'completed',
        'partially_completed',
      }.contains(settled['status']);
      final checkpoint = settled['agent_snapshot_id'];
      final snapshotPrompt = _interruptData(messages);
      final snapshotInterrupt = snapshotPrompt?['type']?.toString();
      final reopenInterrupt =
          snapshotPrompt != null &&
          resumeControl != null &&
          const {'paused', 'cancelled'}.contains(settled['status']);
      final recoveringInput =
          context['_explicit_replay_task'] == taskId ||
          context['_background_restart'] == true;
      // A transport retry carries the original turn metadata. A new A2UI
      // action can inherit metadata from the previous message.
      var replay =
          !hasResumeAction &&
          !recoveringInput &&
          (reopenInterrupt ||
              (done || pending) &&
                  (input.message == null ||
                      resumeControl != null ||
                      (rawConfig != null &&
                          cleanConfig['a2ui_action'] == null)));
      if (!recoveringInput &&
          !hasResumeAction &&
          resumeControl == null &&
          const {
            'paused',
            'pausing',
            'cancelled',
          }.contains(settled['status'])) {
        throw GenkitException(
          '任务已停止，请点击继续以恢复',
          status: StatusCode.failedPrecondition,
        );
      }
      if (hasResumeAction && !recoveringInput) {
        // A reconnect can create a child snapshot with the same pending
        // request. Accept that request only while its original is still live.
        if (!pending ||
            checkpoint is! String ||
            settled['agent_session_id'] != sessionId) {
          throw GenkitException(
            '原操作已结束，请查看最新回复。',
            status: StatusCode.failedPrecondition,
          );
        }
        if (checkpoint != turnContext.parentSnapshotId) {
          final saved = await sessionStore.getSnapshot(
            snapshotId: checkpoint,
            context: context,
          );
          final last = saved?.state?.messages?.lastOrNull;
          if (saved?.sessionId != sessionId ||
              last == null ||
              last.role != Role.model ||
              _canonical(last.toJson()) != _canonical(messages.last.toJson()) ||
              store.get(executionKey)?.value['agent_snapshot_id'] !=
                  checkpoint) {
            throw GenkitException(
              '这次操作已更新，请从最新回复继续。',
              status: StatusCode.failedPrecondition,
            );
          }
        }
      }
      if (hasResumeAction) {
        if (input.message != null) {
          throw GenkitException(
            '请分别提交新消息和工具答复。',
            status: StatusCode.invalidArgument,
          );
        }
        try {
          validateToolResume(messages.lastOrNull, input.resume!);
        } on StaleToolApproval catch (error) {
          // Keep the existing single-prompt UX for an outdated decision.
          // Do not rerun the tool or re-prompt a whole mixed batch.
          if (pendingToolRequests(messageToolCalls(messages.last)).length !=
              1) {
            throw GenkitException(
              error.message,
              status: StatusCode.failedPrecondition,
            );
          }
          replay = true;
        } on ToolBatchException catch (error) {
          throw GenkitException(
            error.message,
            status: StatusCode.invalidArgument,
          );
        }
      }
      if (replay) {
        final saved = checkpoint is! String
            ? null
            : checkpoint == parentSnapshot?.snapshotId
            ? parentSnapshot
            : await sessionStore.getSnapshot(
                snapshotId: checkpoint,
                context: context,
              );
        final history = saved?.state?.messages;
        final sameSession =
            saved != null &&
            saved.sessionId == sessionId &&
            history != null &&
            history.isNotEmpty;
        if (reopenInterrupt) {
          if (!sameSession ||
              checkpoint != turnContext.parentSnapshotId ||
              _controllers.containsKey(executionKey)) {
            throw GenkitException(
              '恢复点已变化，请从最新回复继续。',
              status: StatusCode.failedPrecondition,
            );
          }
          pendingToolRequests(messageToolCalls(messages.last));
          // The user explicitly reopened a suspended approval. Only the
          // original Genkit interrupt can be answered, no tool runs here.
          _mutateTask(
            executionKey,
            (value) => {...value, 'cancel_requested': false},
          );
          _setRemoteAgentTaskStatus(
            tenantId,
            taskId,
            _interruptStatus(snapshotInterrupt),
            pendingQuestion: _interruptQuestion(snapshotPrompt),
            interruptType: snapshotInterrupt,
          );
        }
        if (sameSession) {
          // Restore the actual transcript, including tool refs, once. The
          // task result is a presentation string, not another model message.
          session.setMessages(normalizeToolHistory(history));
        } else if (!done ||
            _taskDelivery.isExpired(settled) ||
            turnContext.parentSnapshotId != null) {
          throw GenkitException(
            '无法恢复原任务，请打开已保存的会话。',
            status: StatusCode.failedPrecondition,
          );
        } else {
          // A fresh chat retry has no rights to import another session's
          // history. Keep the existing annotation retry semantics.
          session.setMessages([
            ...messages,
            Message(
              role: Role.model,
              content: [TextPart(text: settled['result']?.toString() ?? '')],
            ),
          ]);
        }
        final savedCustom = sameSession ? saved.state?.custom : null;
        session.updateCustom(
          (current) => {
            if (savedCustom is Map) ...Map<String, dynamic>.from(savedCustom),
            'task_id': taskId,
            'answer_text':
                settled['result'] ??
                (savedCustom is Map ? savedCustom['answer_text'] : null) ??
                '',
            'inline_questions': settled['inline_questions'] ?? const [],
            'steering_receipts': _steeringReceipts(
              settled,
              context['device_id'],
            ),
            if (settled['material_evidence'] case final List references)
              'material_evidence': references,
            if (readingDiscussion && settled['reading_evidence'] is List)
              'reading_evidence': readingBookEvidence({
                'matches': settled['reading_evidence'],
              }),
          },
        );
        session.addArtifacts(_remoteAgentArtifacts(tenantId, taskId));
        if (pending ||
            reopenInterrupt ||
            settled['status'] == 'partially_completed') {
          session.addArtifacts([
            _remoteAgentStatusArtifact(
              taskId,
              reopenInterrupt ? store.get(executionKey)!.value : settled,
              interruptType: snapshotInterrupt,
            ),
          ]);
        }
        return TurnResult(
          finishReason: reopenInterrupt
              ? AgentFinishReason.interrupted
              : saved?.finishReason ?? AgentFinishReason.stop,
        );
      }
      if (!recoveringInput &&
          resumeControl != null &&
          (checkpoint != turnContext.parentSnapshotId ||
              (settled['agent_session_id'] != null &&
                  settled['agent_session_id'] != sessionId))) {
        throw GenkitException(
          '恢复点已变化，请从最新回复继续。',
          status: StatusCode.failedPrecondition,
        );
      }
      if (_controllers.containsKey(executionKey)) {
        throw GenkitException(
          '任务仍在执行或暂停中，请等待确认',
          status: StatusCode.failedPrecondition,
        );
      }
      // The Genkit run itself proves the client is connected. Seed the lease
      // here so a freshly resumed task cannot be paused using an old heartbeat
      // timestamp before the client's next 10-second heartbeat arrives.
      _leasedTaskKeys.add(executionKey);
      _mutateTask(
        executionKey,
        (value) => {
          ...value,
          'lease_required': true,
          'last_client_heartbeat_at': _now(),
        },
      );
      final executionCancellation =
          _agentInvocations[options.context?['_agent_invocation_id']] ??
          CancellationController();
      final unlinkCancellation = options.cancel?.link(executionCancellation);
      _controllers[executionKey] = executionCancellation;
      try {
        // Genkit reserves this ID for the snapshot it will persist after the
        // handler returns. Bind the task to that exact official snapshot; a
        // hand-written pre-run snapshot is not a resumable execution point.
        final checkpointId = turnContext.snapshotId;
        if (checkpointId.isEmpty) {
          throw StateError('Genkit 没有为本轮预留恢复快照');
        }
        executedTaskId = taskId;
        executedSnapshotId = checkpointId;
        final acceptedTask = store.get(executionKey);
        if (resumeControl == null &&
            context['_explicit_replay_task'] != taskId &&
            input.message != null &&
            acceptedTask?.value['cancel_requested'] == true) {
          _mutateTask(
            executionKey,
            (value) => {
              ...value,
              'agent_snapshot_id': checkpointId,
              'status': 'pausing',
              'updated_at': _now(),
              'attempt': (value['attempt'] as num? ?? 0).toInt() + 1,
            },
          );
          _appendEvent(executionKey, {'type': 'status', 'status': 'paused'});
          return TurnResult(finishReason: AgentFinishReason.aborted);
        }
        store.writeTransaction(() {
          final replayKey = 'agent-replay/$executionKey';
          store.put(replayKey, {
            'snapshot': checkpointId,
            'input': input.toJson(),
          }, store.get(replayKey)?.revision);
          _mutateTask(executionKey, (value) {
            final requestId =
                context['_agent_invocation_id'] as String? ?? _uuid.v4();
            final next = {
              ...value,
              'agent_snapshot_id': checkpointId,
              'agent_session_id': sessionId,
              '_worker': _workerId,
              '_worker_until': _now() + 35,
              '_recovery_device': context['_authenticated_device_key'],
              '_recovery_device_id': context['device_id'],
              '_recovery_parent': turnContext.parentSnapshotId,
              '_recovery_books': authorizedBooks,
              '_recovery_reading': readingDiscussion,
              '_requires_live_input':
                  (context['_device_memory'] as List? ?? const []).isNotEmpty,
              '_plain_text_input':
                  !isAnnotationBatch &&
                  !readingDiscussion &&
                  input.message?.role == Role.user &&
                  input.message!.content.every((part) => part.isText) &&
                  (request['materials'] as List? ?? const []).isEmpty &&
                  (request['selected_capabilities'] as List? ?? const [])
                      .isEmpty &&
                  (request['selected_mcp_connections'] as List? ?? const [])
                      .isEmpty,
              'background_running': context['_background_restart'] == true,
              'background_read_only': context['_background_restart'] == true,
              'background_effectful': value['background_effectful'] == true,
              'observability': {
                ...beginUsage(
                  value['observability'] as Map? ?? const {},
                  requestId,
                  DateTime.now().millisecondsSinceEpoch,
                  learningId: learningTask,
                  title: cleanConfig['learning_task_title'],
                  device:
                      usageSource(cleanConfig['usage_source']) ??
                      context['device_id'],
                ),
                'status': 'running',
                'duration_ms': null,
                'error_type': null,
                'request_id': requestId,
                'session_id': sessionId,
                'task_id': taskId,
              },
              'status': 'running',
              'cancel_requested': false,
              'pause_reason': null,
              'steering_closed': false,
              'attempt': (value['attempt'] as num? ?? 0).toInt() + 1,
            };
            if (value['error_code'] == ModelContextLimitExceeded.code) {
              next.remove('error_code');
              next.remove('error');
            }
            return next;
          });
        });
        final binding = _canonical(
          request['selected_capabilities'] ?? const [],
        );
        final taskKey = 'task/$tenantId/$taskId';
        final boundTask = store.get(taskKey)!;
        if (boundTask.value['selection_binding'] != null &&
            boundTask.value['selection_binding'] != binding) {
          throw const FormatException('不能在同一次任务中更换扩展版本，请新建一轮对话');
        }
        if (boundTask.value['selection_binding'] == null) {
          store.put(taskKey, {
            ...boundTask.value,
            'selection_binding': binding,
          }, boundTask.revision);
        }
        var readingEvidence = readingDiscussion
            ? readingBookEvidence({
                'matches': store.get(taskKey)?.value['reading_evidence'],
              })
            : <Map<String, Object?>>[];
        final materialEvidence = <String, Map<String, Object?>>{
          for (final record
              in (boundTask.value['material_evidence'] as List? ?? const [])
                  .whereType<Map>())
            if (record['id'] case final String id)
              id: Map<String, Object?>.from(record),
        };
        final continuing = hasResumeAction || resumeControl != null;
        var inlineQuestions =
            (boundTask.value['inline_questions'] as List? ?? const [])
                .whereType<Map>()
                .toList(growable: false);
        final priorPresentation = continuing ? session.getCustom() : null;
        final priorElapsed =
            (priorPresentation?['process_elapsed_ms'] as num?)?.toInt() ?? 0;
        final publicProcess = PublicAgentProcess(
          _uuid.v4(),
          restored: (priorPresentation?['agent_process'] as List? ?? const [])
              .whereType<Map>(),
        );
        final processClock = Stopwatch()..start();
        session.updateCustom(
          (_) => {
            'agent_process': publicProcess.rows,
            'task_id': taskId,
            'answer_text': '',
            'image_pending': false,
            if (boundTask.value['image_offset'] case final int offset)
              'image_offset': offset,
            'inline_questions': inlineQuestions,
            'steering_receipts': _steeringReceipts(
              boundTask.value,
              context['device_id'],
            ),
            'process_elapsed_ms': priorElapsed,
            'process_started_at_ms': DateTime.now().millisecondsSinceEpoch,
            'process_phase': 'thinking',
            'current_step': '我在思考',
            'answer_started': false,
            'process_status': 'thinking',
            'web_sources': continuing
                ? (boundTask.value['web_sources'] ??
                      priorPresentation?['web_sources'] ??
                      const [])
                : const [],
            if (materialEvidence.isNotEmpty)
              'material_evidence': materialEvidence.values.toList(),
            if (readingDiscussion) 'reading_evidence': readingEvidence,
          },
        );

        final fallbackMessageId = _uuid.v4();
        final publicOffsets = <String, int>{};
        void publishChunk(AgentStreamChunk chunk) {
          final model = chunk.modelChunk;
          if (model != null) {
            final length = model.content.fold<int>(
              0,
              (n, part) => n + (part.isText ? part.text?.length ?? 0 : 0),
            );
            if (length > 0) {
              final id =
                  model.custom?['public_message_id'] as String? ??
                  fallbackMessageId;
              final offset = publicOffsets[id] ?? 0;
              model.custom = {
                'public_message_id': id,
                'public_text_offset': offset,
                'public_text_length': length,
              };
              publicOffsets[id] = offset + length;
              chunk.modelChunk = model;
            }
          }
          options.sendChunk(chunk);
        }

        final emittedArtifacts = <String>{};
        void emitArtifact(Artifact artifact) {
          if (emittedArtifacts.add(_canonical(artifact.metadata))) {
            options.sendChunk(AgentStreamChunk(artifact: artifact));
          }
        }

        void addProcessEvent(Map<String, Object?> rawEvent) {
          if (isPrivateProcessRow(rawEvent)) return;
          if (rawEvent['type'] == 'tool_succeeded' &&
              rawEvent['fallback_reason'] != null) {
            AgentTurnObservation.step(
              () => {
                'kind': 'fallback',
                'degraded': true,
                'tool': publicToolName(rawEvent['tool']?.toString() ?? ''),
              },
            );
          }
          if (rawEvent['source'] == 'host_preload' &&
              const {
                'tool_succeeded',
                'tool_failed',
              }.contains(rawEvent['type'])) {
            AgentTurnObservation.step(
              () => {
                'kind': 'skill',
                'tool': 'use_skill',
                if (builtinCapabilitySkills[rawEvent['capability_id']]
                    case final skill?)
                  'label': skill.name,
                if (rawEvent['type'] == 'tool_failed') 'fault': 'tool',
              },
            );
          }
          if (rawEvent['type'] == 'image_generation_started' ||
              (rawEvent['tool'] == 'generate_image' &&
                  const {
                    'tool_succeeded',
                    'tool_failed',
                  }.contains(rawEvent['type']))) {
            final starting = rawEvent['type'] == 'image_generation_started';
            final fields = {
              'image_pending': starting,
              if (starting)
                'image_offset': publicOffsets.values.fold<int>(
                  0,
                  (sum, n) => sum + n,
                ),
            };
            _mutateTask(taskKey, (value) => {...value, ...fields});
            session.updateCustom((current) => {...?current, ...fields});
            if (rawEvent['type'] == 'tool_succeeded' &&
                request['inline_artifacts'] == true) {
              for (final artifact in _remoteAgentArtifacts(tenantId, taskId)) {
                emitArtifact(artifact);
              }
            }
          }
          if (rawEvent['type'] == 'steering_applying' ||
              rawEvent['type'] == 'steering_applied') {
            final offset = publicOffsets.values.fold<int>(
              0,
              (sum, n) => sum + n,
            );
            final updated = _mutateTask(
              taskKey,
              (task) => {
                ...task,
                'steering_instructions': [
                  for (final entry
                      in (task['steering_instructions'] as List? ?? const [])
                          .whereType<Map>())
                    if (entry['message_id'] == rawEvent['message_id'] &&
                        entry['answer_offset'] == null)
                      {...entry, 'answer_offset': offset}
                    else
                      entry,
                ],
              },
            );
            if (updated != null) {
              session.updateCustom(
                (current) => {
                  ...?current,
                  'steering_receipts': _steeringReceipts(
                    updated.value,
                    context['device_id'],
                  ),
                  if (rawEvent['type'] == 'steering_applying')
                    'current_step': '我在按你的补充调整',
                },
              );
            }
            if (rawEvent['type'] == 'steering_applying') return;
          }
          if (rawEvent['type'] == 'inline_questions') {
            final questions = rawEvent['questions'];
            if (request['inline_questions'] != true ||
                questions is! List ||
                questions.isEmpty ||
                inlineQuestions.any(
                  (group) =>
                      _canonical(group['questions']) == _canonical(questions),
                )) {
              return;
            }
            // Keep the group id stable across reconnects. A fresh list is
            // required for Genkit to emit the custom state patch in order.
            inlineQuestions = [
              ...inlineQuestions,
              {'id': _uuid.v4(), 'questions': questions},
            ];
            _mutateTask(
              taskKey,
              (task) => {...task, 'inline_questions': inlineQuestions},
            );
            session.updateCustom(
              (current) => {...?current, 'inline_questions': inlineQuestions},
            );
            return;
          }
          if ((rawEvent['type'], rawEvent['references']) case (
            'material_evidence',
            final List references,
          )) {
            for (final record in references.whereType<Map<String, Object?>>()) {
              if (record['id'] case final String id) {
                materialEvidence[id] = record;
              }
            }
            final value = materialEvidence.values.toList(growable: false);
            _mutateTask(
              taskKey,
              (task) => {...task, 'material_evidence': value},
            );
            session.updateCustom(
              (current) => {...?current, 'material_evidence': value},
            );
            return;
          }
          if (rawEvent['type'] == 'reading_evidence') {
            if (!readingDiscussion) return;
            readingEvidence = readingBookEvidence({
              'matches': rawEvent['references'],
            }, previous: readingEvidence);
            _mutateTask(
              taskKey,
              (value) => {...value, 'reading_evidence': readingEvidence},
            );
            session.updateCustom(
              (current) => {...?current, 'reading_evidence': readingEvidence},
            );
            _appendEvent(taskKey, {
              'type': 'reading_evidence',
              'references': readingEvidence,
            });
            return;
          }
          if (rawEvent['type'] == 'book_search_reference') {
            _mutateTask(
              taskKey,
              (value) => {...value, 'book_search_reference': rawEvent['id']},
            );
            session.updateCustom(
              (current) => {
                ...?current,
                'book_search_reference': rawEvent['id'],
              },
            );
            _appendEvent(taskKey, {
              'type': 'book_search_reference',
              'id': rawEvent['id'],
            });
            return;
          }
          final firstTokenMs = rawEvent['model_first_token_ms'];
          if (rawEvent['type'] == 'answer_started' && firstTokenMs is num) {
            _logTaskEvent('model_first_token', taskId, {
              'duration_ms': firstTokenMs.toInt(),
            });
          }
          final event = publicProcess.add(rawEvent);
          if (event != null) _appendEvent(taskKey, event);
          final labelEvent = <String, dynamic>{
            'type': rawEvent['type'],
            'tool':
                event?['tool'] ??
                publicToolName(rawEvent['tool']?.toString() ?? ''),
            if (event?['capability_name'] != null)
              'capability_name': event!['capability_name'],
          };
          session.updateCustom((current) {
            final custom = current == null
                ? <String, dynamic>{}
                : Map<String, dynamic>.from(current);
            return {
              ...custom,
              'agent_process': publicProcess.rows,
              'process_phase': _agentProcessPhase(labelEvent),
              'current_step': _agentProcessLabel(labelEvent),
              'answer_started':
                  custom['answer_started'] == true ||
                  rawEvent['type'] == 'answer_started',
              if (firstTokenMs is num)
                'model_first_token_ms': firstTokenMs.toInt(),
            };
          });
        }

        void finishProcess(
          String status, {
          bool pendingQuestion = false,
          String? answer,
        }) {
          publicProcess.finish(status);
          processClock.stop();
          session.updateCustom(
            (current) => {
              ...?current,
              'agent_process': publicProcess.rows,
              if (answer != null) 'answer_text': answer,
              'process_status': status,
              'process_elapsed_ms':
                  priorElapsed + processClock.elapsedMilliseconds,
              'current_step': switch (status) {
                'completed' => '已完成',
                'stopped' => '已停止',
                'waiting' => pendingQuestion ? '等你回答' : '需要授权',
                _ => '生成未完成',
              },
            },
          );
        }

        late final XiaoqiAgentTurnResult result;
        try {
          if (annotationGroups.isNotEmpty) {
            // A suspended Genkit turn already owns the prepared media in its
            // snapshot. Reattach only when the original parts are absent.
            final storedMediaIndex = messages.lastIndexWhere(
              (item) =>
                  item.role == Role.user &&
                  (item.metadata?[_remoteAgentTurnMetadataKey]
                          as Map?)?['user_message_id'] ==
                      request['user_message_id'] &&
                  item.content.any(
                    (part) =>
                        part.isMedia &&
                        part.metadata?[groupedAnnotationMediaMarker] == true,
                  ),
            );
            final userIndex = messages.lastIndexWhere(
              (item) =>
                  item.role == Role.user &&
                  (item.metadata?[_remoteAgentTurnMetadataKey]
                          as Map?)?['user_message_id'] ==
                      request['user_message_id'],
            );
            final fromSnapshot =
                input.message == null ||
                resumeControl != null ||
                (cleanConfig['a2ui_action'] != null &&
                    storedMediaIndex >= 0 &&
                    storedMediaIndex < currentUserIndex);
            final index = fromSnapshot && storedMediaIndex >= 0
                ? storedMediaIndex
                : userIndex < 0
                ? currentUserIndex
                : userIndex;
            final original = messages[index];
            if (!fromSnapshot ||
                !original.content.any(
                  (part) =>
                      part.isMedia &&
                      part.metadata?[groupedAnnotationMediaMarker] == true,
                )) {
              if (!fromSnapshot &&
                  original.content.any((part) => part.isMedia)) {
                throw const FormatException('解释图必须按本轮消息上传');
              }
              final ordinaryImageBytes = original.content
                  .where((part) => part.isMedia)
                  .fold<int>(
                    0,
                    (total, part) =>
                        total + inlineAgentImageBytes(part.media!.url),
                  );
              final parts = await buildAnnotationGroupParts(
                annotationGroups,
                attachments: attachments,
                namespace: annotationImageNamespace(
                  annotationAccount!,
                  _safeId(request['user_message_id'], '消息 ID'),
                ),
                byteBudget: 5 * 1024 * 1024 - ordinaryImageBytes,
              );
              messages[index] = Message(
                role: original.role,
                content: [...original.content, ...parts],
                metadata: original.metadata,
              );
              session.setMessages(messages);
            }
          }
          final modelMessages = messages.map(_withoutTurnMetadata).toList();
          final activeRuntime = runtime;
          if (activeRuntime is XiaoqiStreamingAgentRuntime) {
            final observation = _observeTurn(
              executionKey,
              taskId,
              sessionId,
              store.get(executionKey)!.value['observability']['request_id']
                  as String,
            );
            result = await observation.run(() async {
              AgentTurnObservation.step(
                () => {
                  'kind': hasResumeAction ? 'resume' : 'start',
                  if (!hasResumeAction && turnContext.parentSnapshotId != null)
                    'parent': usageDigest(
                      turnContext.parentSnapshotId,
                    ).substring(0, 10),
                  if (materials is List) 'materials': materials.length,
                  if (cleanConfig['selected_capabilities'] is List)
                    'selections':
                        (cleanConfig['selected_capabilities'] as List).length,
                  if (input.resume?.respond != null)
                    'received': input.resume!.respond!.length,
                  if (hasResumeAction)
                    'expected': messages.lastOrNull?.content
                        .where(
                          (p) => p.isToolRequest && needsToolReply(p.metadata),
                        )
                        .length,
                },
              );
              for (final part
                  in input.resume?.respond ?? const <ToolResponsePart>[]) {
                AgentTurnObservation.step(() {
                  final r = part.toolResponse;
                  return {
                    'kind': 'device',
                    ...usageRequest(r.name, r.ref, null),
                    ...usageResult(r.output),
                  };
                });
              }
              for (final part
                  in input.resume?.restart ?? const <ToolRequestPart>[]) {
                AgentTurnObservation.step(() {
                  final r = part.toolRequest;
                  return {
                    'kind': 'decision',
                    ...usageRequest(r.name, r.ref, r.input),
                    'output': technical(part.metadata?['resumed']),
                  };
                });
              }
              return (activeRuntime as XiaoqiStreamingAgentRuntime)
                  .runAgentTurn(
                    tenantId: tenantId,
                    taskId: taskId,
                    request: {
                      ...request,
                      '_memory_tools': context['_memory_tools'],
                      '_memory_match':
                          input.resume == null &&
                          input.message?.role == Role.user &&
                          context['_memory_match'] == true,
                      '_authenticated_device_key':
                          context['_authenticated_device_key'],
                      'messages': [
                        for (final message in modelMessages)
                          _legacyMessageFor(message),
                      ],
                    },
                    messages: modelMessages,
                    deviceMemory:
                        (input.message?.role == Role.user &&
                                input.resume == null &&
                                resumeControl == null &&
                                rawConfig is Map) ||
                            (context['_memory_tools'] == memoryVersion &&
                                !readingDiscussion &&
                                input.resume?.respond?.any(
                                      (p) =>
                                          p.toolResponse.name ==
                                              'recall_memory' &&
                                          p.toolResponse.ref != null,
                                    ) ==
                                    true)
                        ? context['_device_memory'] as List<String>? ?? const []
                        : const [],
                    priorMaterialEvidence:
                        materials is List && materials.isNotEmpty
                        ? await _priorMaterialEvidence(
                            executionMessages,
                            parentSnapshot,
                            context,
                            sessionStore,
                          )
                        : const [],
                    respond: input.resume?.respond,
                    restart: input.resume?.restart,
                    onChunk: publishChunk,
                    onProcessEvent: addProcessEvent,
                    cancellation: executionCancellation.token,
                    continueAbortedTurn:
                        request['_continue_aborted_turn'] == true,
                    onImageGenerationStarted: () => addProcessEvent({
                      'type': 'image_generation_started',
                      'tool': 'generate_image',
                    }),
                  );
            });
            if (!executionCancellation.isCancelled)
              observation.checkAuthority();
          } else {
            final output = StringBuffer();
            var answerStarted = false;
            final text = await activeRuntime.run(
              tenantId: tenantId,
              taskId: taskId,
              request: {
                ...request,
                'messages': [
                  for (final message in modelMessages)
                    _legacyMessageFor(message),
                ],
              },
              cancellation: executionCancellation.token,
              onDelta: (delta) {
                if (delta.isEmpty) return;
                if (!answerStarted) {
                  answerStarted = true;
                  addProcessEvent({'type': 'answer_started'});
                }
                output.write(delta);
                publishChunk(
                  AgentStreamChunk(
                    modelChunk: ModelResponseChunk(
                      role: Role.model,
                      content: [TextPart(text: delta)],
                    ),
                  ),
                );
              },
              onImageGenerationStarted: () => addProcessEvent({
                'type': 'image_generation_started',
                'tool': 'generate_image',
              }),
            );
            final reply = text.isEmpty ? output.toString() : text;
            result = XiaoqiAgentTurnResult(
              text: reply,
              messages: [
                ...modelMessages,
                Message(
                  role: Role.model,
                  content: [TextPart(text: reply)],
                ),
              ],
            );
          }
        } on Object catch (error) {
          finishProcess(
            executionCancellation.isCancelled ? 'stopped' : 'failed',
          );
          final currentTask = store.get(executionKey)?.value;
          final paused =
              currentTask?['status'] == 'pausing' ||
              currentTask?['cancel_requested'] == true;
          final contextLimit =
              !paused && ModelContextLimitExceeded.matches(error);
          _setRemoteAgentTaskStatus(
            tenantId,
            taskId,
            paused ? 'paused' : 'failed',
            contextLimit: contextLimit,
            errorType: paused ? null : error.runtimeType.toString(),
          );
          if (contextLimit) throw ModelContextLimitExceeded();
          rethrow;
        }

        // The model loop has exited. A newly accepted instruction cannot
        // reach another model call in this attempt. Expose receipts so
        // the sender can carry any unclaimed messages into the next turn.
        final closedTask = _mutateTask(
          taskKey,
          (value) => {...value, 'steering_closed': true},
        );
        session.updateCustom(
          (current) => {
            ...?current,
            'steering_receipts': _steeringReceipts(
              closedTask!.value,
              context['device_id'],
            ),
          },
        );
        final resumedRefs =
            input.resume?.respond
                ?.map((part) => part.toolResponse.ref)
                .whereType<String>()
                .toSet() ??
            const <String>{};
        final resultMessages = normalizeToolHistory(
          result.messages,
          respond: result.finishReason == AgentFinishReason.interrupted
              ? input.resume?.respond
              : null,
        );
        publicProcess.acknowledgeResponses([
          // A provider may reuse a ref from an older turn. Only the new
          // responses or receipts on this batch can settle its pending rows.
          for (final message in resultMessages.skip(messages.length))
            if (message.role == Role.tool)
              for (final part in message.content)
                if (part.toolResponse?.ref case final String ref
                    when resumedRefs.contains(ref))
                  ref,
          for (final part
              in resultMessages.lastOrNull?.content ?? const <Part>[])
            if (hasToolResult(part.metadata) &&
                resumedRefs.contains(part.toolRequest?.ref))
              part.toolRequest!.ref!,
        ]);
        for (
          var index = 0;
          index < messages.length && index < resultMessages.length;
          index++
        ) {
          final internalMetadata = <String, dynamic>{
            for (final key in const [
              'xiaoqi_work_message_id',
              'xiaoqi_work_parent_message_id',
              _materialSourceSnapshot,
            ])
              if (messages[index].metadata?[key] != null)
                key: messages[index].metadata![key],
          };
          if (internalMetadata.isNotEmpty) {
            final resultMessage = resultMessages[index];
            resultMessages[index] = Message(
              role: resultMessage.role,
              content: resultMessage.content,
              metadata: {...?resultMessage.metadata, ...internalMetadata},
            );
          }
        }
        // Activation belongs to this task. It must never become a user-selected
        // preference merely because the model loaded a skill or connector.
        cleanConfig['task_active_capabilities'] =
            result.activeCapabilities ?? const [];
        cleanConfig['task_active_mcp_connections'] =
            result.activeMcpConnections ?? const [];
        // Implicit activation belongs to this runtime, so an approved resume must
        // compare against the newly bound versions rather than the initial list.
        _mutateTask(
          taskKey,
          (value) => {
            ...value,
            'selection_binding': _canonical(
              cleanConfig['selected_capabilities'] ?? const [],
            ),
            'task_active_capabilities': cleanConfig['task_active_capabilities'],
            'task_active_mcp_connections':
                cleanConfig['task_active_mcp_connections'],
          },
        );
        final webSources =
            (store.get('task/$tenantId/$taskId')?.value['web_sources']
                        as List? ??
                    const [])
                .whereType<Map>()
                .map((source) => Map<String, Object?>.from(source))
                .where(
                  (source) =>
                      source['url'] is String && source['title'] is String,
                )
                .toList(growable: false);
        if (webSources.isNotEmpty &&
            result.finishReason != AgentFinishReason.interrupted) {
          // Stream sources through the agent's custom state. An empty model
          // chunk is transport-dependent and may be discarded before it reaches
          // the Flutter client; customPatch is the protocol's reliable state
          // channel and is already consumed by AgentApi as `chunk.custom`.
          session.updateCustom((current) {
            final custom = current == null
                ? <String, dynamic>{}
                : Map<String, dynamic>.from(current);
            return {...custom, 'web_sources': webSources};
          });
        }
        session.updateCustom(
          (current) => {
            ...?current,
            'learning_notes_task_id': taskId,
            'learning_notes':
                result.finishReason == AgentFinishReason.interrupted ||
                    result.finishReason == AgentFinishReason.aborted ||
                    result.extensionEvidenceMissing
                ? const []
                : store
                          .get('task/$tenantId/$taskId')
                          ?.value['learning_notes'] ??
                      const [],
          },
        );
        if (result.finishReason != AgentFinishReason.interrupted &&
            result.finishReason != AgentFinishReason.aborted) {
          final receipt = AgentSkillAuthoring(
            store,
          ).receiptForTask(tenantId, taskId);
          if (receipt != null) {
            session.updateCustom(
              (current) => {...?current, 'created_skill': receipt},
            );
          }
        }
        final artifacts = _remoteAgentArtifacts(tenantId, taskId);
        if (artifacts.isNotEmpty) {
          session.addArtifacts(artifacts);
          for (final artifact in artifacts) {
            emitArtifact(artifact);
          }
        }
        final taskValue =
            store.get('task/$tenantId/$taskId')?.value ?? const {};
        final interruptData = _interruptData(resultMessages);
        final interruptType = interruptData?['type']?.toString();
        if (readingDiscussion && interruptType == 'file_lookup') {
          cleanConfig[_readingDiscussionTaskContextKey] = true;
        }
        final pendingQuestion =
            result.pendingQuestion ?? _interruptQuestion(interruptData);
        final resolvedScope = taskValue['turn_scope'];
        final requestedImage = resolvedScope is Map
            ? (resolvedScope['image_limit'] as num? ?? 0) > 0
            : false;
        final storedArtifacts = (taskValue['artifacts'] as List? ?? const [])
            .whereType<Map>()
            .toList();
        final partialImage =
            result.finishReason != AgentFinishReason.interrupted &&
            requestedImage &&
            (request['current_turn_text']?.toString().trim().isNotEmpty ??
                true) &&
            storedArtifacts.isEmpty;
        final resultText = partialImage
            ? '${result.text}\n\n图片未生成，文字内容已完成。你可以单独重试图片。'
            : result.text;
        final pauseRequested = taskValue['cancel_requested'] == true;
        final problemLimitReached = taskValue['problem_attempt_limit'] is Map;
        final annotationVisionFailed =
            isAnnotationBatch &&
            const {
              AgentFinishReason.failed,
              AgentFinishReason.blocked,
            }.contains(result.finishReason);
        final finalTaskStatus = result.finishReason == AgentFinishReason.aborted
            ? pauseRequested
                  ? 'pausing'
                  : 'failed'
            : const {
                AgentFinishReason.failed,
                AgentFinishReason.blocked,
              }.contains(result.finishReason)
            ? 'failed'
            : result.finishReason == AgentFinishReason.interrupted
            ? _interruptStatus(interruptType)
            : result.waitingForUser
            ? 'waiting_for_user'
            : problemLimitReached ||
                  result.finishReason == AgentFinishReason.length ||
                  partialImage ||
                  result.extensionEvidenceMissing
            ? 'partially_completed'
            : 'completed';
        // Publish the terminal status and the full visible answer together.
        // A reader stopping at 'completed' must never see the initial empty
        // answer while waiting for a separate trailing patch.
        finishProcess(
          switch (finalTaskStatus) {
            'completed' => 'completed',
            'waiting_for_user' || 'awaiting_network_permission' => 'waiting',
            _ when result.finishReason == AgentFinishReason.aborted =>
              'stopped',
            _ => 'incomplete',
          },
          pendingQuestion:
              interruptType == 'user_questions' || result.waitingForUser,
          answer:
              result.finishReason == AgentFinishReason.interrupted ||
                  result.finishReason == AgentFinishReason.aborted
              ? null
              : resultText,
        );
        if (finalTaskStatus == 'completed' &&
            !hasReadingTaskContext &&
            readingSourceVersions.isNotEmpty) {
          cleanConfig[_readingDiscussionVersionsKey] = readingSourceVersions
              .toList();
        }
        final latestResultUserIndex = resultMessages.lastIndexWhere(
          (message) => message.role == Role.user,
        );
        if (latestResultUserIndex >= 0) {
          final resultUser = resultMessages[latestResultUserIndex];
          resultMessages[latestResultUserIndex] = Message(
            role: resultUser.role,
            content: resultUser.content,
            metadata: {
              ...?resultUser.metadata,
              _remoteAgentTurnMetadataKey: cleanConfig,
            },
          );
        }
        session.setMessages(resultMessages);
        if (finalTaskStatus == 'partially_completed' ||
            finalTaskStatus == 'failed') {
          final cause = partialImage
              ? 'image_missing'
              : result.extensionEvidenceMissing
              ? 'unverified'
              : problemLimitReached
              ? 'attempt_limit'
              : result.finishReason == AgentFinishReason.length
              ? 'length'
              : result.finishReason == AgentFinishReason.blocked
              ? 'blocked'
              : null;
          if (cause != null) {
            try {
              _mutateTask(
                taskKey,
                (v) => withUsageEvent(v, {'kind': 'delivery', 'fault': cause}),
              );
            } on Object {
              /* Delivery does not depend on the optional projection. */
            }
          }
        }
        _setRemoteAgentTaskStatus(
          tenantId,
          taskId,
          finalTaskStatus,
          result: annotationVisionFailed ? null : resultText,
          pendingQuestion: finalTaskStatus == 'waiting_for_user'
              ? pendingQuestion
              : null,
          interruptType: finalTaskStatus == 'waiting_for_user'
              ? interruptType
              : null,
          partialReason: partialImage
              ? ((taskValue['image_failure'] as Map?)?['category']
                        ?.toString() ??
                    'requested_image_missing')
              : result.extensionEvidenceMissing
              ? 'extension_execution_unverified'
              : null,
        );
        if (taskValue['steering_instructions'] case final List entries
            when entries.isNotEmpty) {
          final latest = store.get(taskKey)!.value;
          session.updateCustom(
            (current) => {
              ...?current,
              'steering_receipts': _steeringReceipts(
                latest,
                context['device_id'],
              ),
            },
          );
        }
        if (finalTaskStatus == 'waiting_for_user' ||
            finalTaskStatus == 'partially_completed') {
          final settledTaskValue =
              store.get('task/$tenantId/$taskId')?.value ?? taskValue;
          final statusArtifact = _remoteAgentStatusArtifact(
            taskId,
            settledTaskValue,
            pendingQuestion: pendingQuestion,
            interruptType: interruptType,
          );
          session.addArtifacts([statusArtifact]);
          options.sendChunk(AgentStreamChunk(artifact: statusArtifact));
        }
        // A business-level clarification ends this Genkit turn normally. It
        // waits for a new user message, but it is not a Genkit tool interrupt
        // that needs AgentResume.respond/restart.
        return TurnResult(
          finishReason:
              result.finishReason ??
              (result.waitingForUser ? AgentFinishReason.stop : null),
        );
      } on Object {
        final status = store.get(executionKey)?.value['status'];
        if (status == 'running' || status == 'pausing') {
          final currentTask = store.get(executionKey)?.value;
          final paused =
              currentTask?['status'] == 'pausing' ||
              currentTask?['cancel_requested'] == true;
          _setRemoteAgentTaskStatus(
            tenantId,
            taskId,
            paused ? 'paused' : 'failed',
          );
        }
        rethrow;
      } finally {
        unlinkCancellation?.call();
        if (identical(_controllers[executionKey], executionCancellation)) {
          _controllers.remove(executionKey);
          _liveSteeringSequences.remove(executionKey);
        }
      }
    });

    // SessionRunner has now written its official end-of-turn snapshot. Only
    // after that write may the task become resumable in the task API.
    final lastTaskId = executedTaskId;
    final lastTenantId = executedTenantId;
    if (lastTaskId != null && lastTaskId.isNotEmpty && lastTenantId != null) {
      final taskKey = 'task/$lastTenantId/$lastTaskId';
      final currentTask = store.get(taskKey)?.value;
      if (currentTask != null &&
          currentTask['agent_snapshot_id'] == executedSnapshotId) {
        final finishReason = session.lastTurnFinishReason;
        final pending = currentTask['status']?.toString();
        final settledStatus = pending == 'pausing'
            ? finishReason == AgentFinishReason.aborted
                  ? 'paused'
                  : finishReason == AgentFinishReason.failed
                  ? 'failed'
                  : pending
            : pending;
        store.writeTransaction(() {
          _mutateTask(
            taskKey,
            (value) => {
              ...value,
              if (session.lastSnapshot?.snapshotId != null)
                'agent_snapshot_id': session.lastSnapshot!.snapshotId,
              if (settledStatus != null) 'status': settledStatus,
              'updated_at': _now(),
            },
          );
          if (session.lastSnapshot?.snapshotId == executedSnapshotId) {
            store.delete('agent-replay/$taskKey');
          }
        });
        if (BetaAuth.isAccountTenant(store, lastTenantId)) {
          _recordTaskDelivery(taskKey);
        }
      }
    }

    final messages = session.getMessages();
    final lastMessage = messages.isNotEmpty ? messages.last : null;
    return AgentResult(
      message: lastMessage?.role == Role.model ? lastMessage : null,
      artifacts: session.getArtifacts(),
      finishReason: session.lastTurnFinishReason,
    );
  }

  void _bindRemoteUserMessage(
    String tenantId,
    String taskId,
    Map<String, dynamic> request,
  ) {
    final messageId = _safeId(request['user_message_id'] ?? taskId, '消息 ID');
    final workflowId = _safeId(request['workflow_id'] ?? taskId, '会话 ID');
    final fingerprint = sha256
        .convert(
          utf8.encode(
            _canonical([
              request['current_turn_text'],
              request['materials'] ?? const [],
              request['selected_capabilities'] ?? const [],
              request['selected_mcp_connections'] ?? const [],
              if (request.containsKey('annotation_groups'))
                request['annotation_groups'],
              if (request['annotation_batch'] == true) true,
            ]),
          ),
        )
        .toString();
    final attemptId = _safeId(request['attempt_id'] ?? taskId, '任务尝试 ID');
    final key = 'message-operation/$tenantId/$workflowId/$messageId/$attemptId';
    final legacyKey = 'message-operation/$tenantId/$workflowId/$messageId';
    final legacy = store.get(legacyKey);
    final existingBinding = store
        .get('task/$tenantId/$taskId')
        ?.value['user_message_binding'];
    if (existingBinding != null &&
        (existingBinding != messageId ||
            (legacy?.value['task_id'] != taskId && store.get(key) == null))) {
      throw const FormatException('不能把已有任务用于另一条消息或尝试');
    }
    if (legacy != null && legacy.value['task_id'] == taskId) {
      if (legacy.value['fingerprint'] != fingerprint) {
        throw const FormatException('同一任务尝试的消息内容发生变化，请新建一轮对话');
      }
    }
    for (var attempt = 0; attempt < 8; attempt++) {
      final previous = store.get(key);
      if (previous != null) {
        if (previous.value['task_id'] != taskId ||
            previous.value['fingerprint'] != fingerprint) {
          throw const FormatException('同一消息已经绑定任务或内容发生变化，请读取原结果或发送新消息');
        }
        break;
      }
      try {
        store.put(key, {'task_id': taskId, 'fingerprint': fingerprint}, null);
        break;
      } on RevisionConflict {
        if (attempt == 7) rethrow;
      }
    }
    _mutateTask('task/$tenantId/$taskId', (value) {
      if (value['user_message_binding'] != null &&
          value['user_message_binding'] != messageId) {
        throw const FormatException('不能把已有任务用于另一条用户消息');
      }
      return {...value, 'user_message_binding': messageId};
    });
  }

  bool _canClaimExistingSession(
    String tenantId,
    SessionSnapshot snapshot,
    String account,
    Object? deviceId,
  ) {
    final messages = snapshot.state?.messages ?? const <Message>[];
    for (final message in messages) {
      if (message.role != Role.user) continue;
      final config = message.metadata?[_remoteAgentTurnMetadataKey];
      final rawTaskId = config is Map ? config['task_id'] : null;
      if (rawTaskId is! String) continue;
      final task = store.get('task/$tenantId/$rawTaskId')?.value;
      if (task == null) continue;
      final requestAccount = task['_request_account'];
      return requestAccount != null
          ? requestAccount == account
          : deviceId != null && task['device_id'] == deviceId;
    }
    return false;
  }

  void _ensureRemoteAgentTask(
    String tenantId,
    String taskId,
    Object? deviceId, {
    String? annotationAccount,
    bool privateAnnotations = false,
    bool allowPrivateClaim = false,
  }) {
    final key = 'task/$tenantId/$taskId';
    final current = store.get(key);
    if (current != null) {
      final owner = current.value['annotation_account'];
      final requestAccount = current.value['_request_account'];
      if (requestAccount != null && requestAccount != annotationAccount ||
          requestAccount == null &&
              owner == null &&
              current.value['device_id'] != null &&
              current.value['device_id'] != deviceId) {
        throw GenkitException('任务不存在', status: StatusCode.notFound);
      }
      final canClaim =
          allowPrivateClaim &&
          owner == null &&
          annotationAccount != null &&
          (requestAccount != null
              ? requestAccount == annotationAccount
              : deviceId != null && current.value['device_id'] == deviceId);
      if ((owner != null && owner != annotationAccount) ||
          (privateAnnotations && owner != annotationAccount && !canClaim)) {
        throw GenkitException('任务不存在', status: StatusCode.notFound);
      }
      if (current.value['remote_agent_turn'] != true) {
        throw StateError('任务 ID 已用于其他任务');
      }
      if (canClaim) {
        store.put(key, {
          ...current.value,
          'annotation_account': annotationAccount,
        }, current.revision);
      }
      return;
    }
    store.put(key, {
      'task_id': taskId,
      'tenant_id': tenantId,
      'device_id': deviceId,
      if (annotationAccount != null) '_request_account': annotationAccount,
      if (privateAnnotations) 'annotation_account': annotationAccount,
      'remote_agent_turn': true,
      'status': 'running',
      'authorized_network_domains': <String>[],
      'requested_network_domains': <String>[],
      'steering_instructions': <Map<String, dynamic>>[],
      'artifacts': <Map<String, dynamic>>[],
      'created_at': _now(),
      'updated_at': _now(),
    }, null);
  }

  void _setRemoteAgentTaskStatus(
    String tenantId,
    String taskId,
    String status, {
    String? result,
    String? pendingQuestion,
    String? interruptType,
    String? partialReason,
    bool contextLimit = false,
    String? errorType,
  }) {
    final key = 'task/$tenantId/$taskId';
    final previous = store.get(key)?.value['status'];
    _mutateTask(key, (value) {
      final updated = <String, dynamic>{
        ...value,
        'status': status,
        if (contextLimit) 'error_code': ModelContextLimitExceeded.code,
        if (contextLimit) 'error': ModelContextLimitExceeded.guidance,
        if (result != null) 'result': result,
        if (partialReason != null) 'partial_reason': partialReason,
        'updated_at': _now(),
      };
      if (value['observability'] case final Map metrics) {
        updated['observability'] = {
          ...metrics,
          ...finishUsage(
            metrics,
            status,
            DateTime.now().millisecondsSinceEpoch,
          ),
          'status': status,
          if (errorType != null) 'error_type': errorType,
          if (metrics['started_at_ms'] case final int start)
            'duration_ms': DateTime.now().millisecondsSinceEpoch - start,
        };
      }
      if (status == 'waiting_for_user') {
        if (pendingQuestion != null) {
          updated['pending_question'] = pendingQuestion;
        }
        if (interruptType != null) {
          updated['interrupt_type'] = interruptType;
        }
      } else {
        updated.remove('pending_question');
        updated.remove('interrupt_type');
      }
      return updated;
    });
    if (previous != status) {
      _appendEvent(key, {'type': 'status', 'status': status});
    }
  }

  List<Artifact> _remoteAgentArtifacts(String tenantId, String taskId) {
    final raw = store.get('task/$tenantId/$taskId')?.value['artifacts'];
    final artifacts = _publicTaskArtifacts(raw, taskId);
    // Keep verified account effects on the final response as well as the
    // streaming custom patch. Both projections come from the same task record.
    final receipt = AgentSkillAuthoring(store).receiptForTask(tenantId, taskId);
    if (artifacts.isEmpty && receipt == null) return const [];
    return [
      Artifact(
        name: 'xiaoqi-artifacts-$taskId',
        parts: const [],
        metadata: {
          'task_id': taskId,
          'artifacts': artifacts,
          if (receipt != null) 'created_skill': receipt,
        },
      ),
    ];
  }

  Artifact _remoteAgentStatusArtifact(
    String taskId,
    Map<String, dynamic> taskValue, {
    String? pendingQuestion,
    String? interruptType,
  }) {
    final resolvedQuestion =
        pendingQuestion ?? taskValue['pending_question']?.toString();
    final resolvedInterruptType =
        interruptType ?? taskValue['interrupt_type']?.toString();
    return Artifact(
      name: 'xiaoqi-task-status-$taskId',
      parts: const [],
      metadata: {
        'task_id': taskId,
        'task_status': taskValue['status'],
        if (resolvedQuestion != null) 'pending_question': resolvedQuestion,
        if (resolvedInterruptType != null)
          'interrupt_type': resolvedInterruptType,
        'problem_attempt_limit': taskValue['problem_attempt_limit'],
      },
    );
  }

  static Map<String, Object?> _legacyMessageFor(Message message) => {
    'role': switch (message.role) {
      Role.system => 'system',
      Role.user => 'user',
      Role.model => 'assistant',
      _ => 'assistant',
    },
    'content': [
      for (final part in message.content)
        if (part.toJson()['text'] is String)
          {'type': 'text', 'text': part.toJson()['text']}
        else if (part.toJson()['media'] is Map)
          {
            'type': 'image_url',
            'image_url': {'url': (part.toJson()['media'] as Map)['url']},
          },
    ],
  };

  static bool _isPublicDialogueMessage(Message message) {
    if (message.role != Role.user && message.role != Role.model) return false;
    final texts = message.content
        .map((part) => part.toJson()['text'])
        .whereType<String>()
        .map((text) => text.trim())
        .where((text) => text.isNotEmpty)
        .toList(growable: false);
    if (texts.isEmpty) return false;
    return message.content.every((part) {
      final json = part.toJson();
      return json['text'] is String &&
          (json['text'] as String).trim().isNotEmpty;
    });
  }

  static const _capabilityInterrupts = {
    'file_lookup',
    'capability_approval',
    'capability_refresh',
    'capability_mcp_setup',
    appActionInterrupt,
    'note_device_operation',
    'memory_device_operation',
  };

  /// A fresh user turn can branch from an interrupted snapshot. In that new
  /// branch only, omit abandoned calls so no provider sees a tool request
  /// followed by a user message instead of a matching tool result.
  static List<Message> _messagesForNewInput(List<Message> messages) {
    final branch = <Message>[];
    for (var i = 0; i < messages.length; i++) {
      final message = messages[i];
      if (message.role != Role.model ||
          i + 1 == messages.length ||
          messages[i + 1].role != Role.user ||
          !message.content.any(
            (p) =>
                p.isToolRequest && p.metadata?.containsKey('interrupt') == true,
          )) {
        branch.add(message);
        continue;
      }
      final kept = <Part>[];
      final receipts = <Part>[];
      for (final part in message.content) {
        final request = part.toolRequestPart?.toolRequest;
        if (request == null) {
          kept.add(part);
          continue;
        }
        // Genkit 1.0.2 preserves completed siblings of a parallel interrupt
        // in pendingOutput, including null. Use only these actual receipts.
        final metadata = part.metadata;
        if (metadata == null || !hasToolResult(metadata)) continue;
        kept.add(ToolRequestPart(toolRequest: request));
        receipts.add(
          ToolResponsePart(
            toolResponse: ToolResponse(
              name: request.name,
              ref: request.ref,
              output: metadata['pendingOutput'],
              content: metadata['pendingContent'] as List?,
            ),
            metadata: (metadata['pendingMetadata'] as Map?)
                ?.cast<String, dynamic>(),
          ),
        );
      }
      if (receipts.isEmpty) kept.removeWhere((part) => part.isReasoning);
      if (kept.isNotEmpty) {
        branch.add(
          Message(role: Role.model, content: kept, metadata: message.metadata),
        );
      }
      if (receipts.isNotEmpty)
        branch.add(Message(role: Role.tool, content: receipts));
    }
    return branch;
  }

  static String _interruptStatus(String? type) =>
      type == 'user_questions' || _capabilityInterrupts.contains(type)
      ? 'waiting_for_user'
      : 'awaiting_network_permission';

  static Map<String, dynamic>? _interruptData(List<Message> messages) {
    final last = messages.lastOrNull;
    if (last == null || last.role != Role.model) return null;
    for (final part in last.content) {
      if (!part.isToolRequest || !needsToolReply(part.metadata)) continue;
      final value = part.metadata?['interrupt'];
      if (value is Map) return Map<String, dynamic>.from(value);
      if (value == true &&
          part.toolRequest?.name == 'request_network_permission') {
        return const {'type': 'network_permission'};
      }
    }
    return null;
  }

  static String? _interruptQuestion(Map<String, dynamic>? data) {
    final questions = data?['questions'];
    if (questions is! List) return null;
    final values = questions
        .whereType<Map>()
        .map((question) => question['question']?.toString().trim() ?? '')
        .where((question) => question.isNotEmpty)
        .toList(growable: false);
    return values.isEmpty ? null : values.join('\n');
  }

  // Full-document answers have real source receipts in snapshot custom state
  // but no model tool response. Bind the selected parent to its answer, also
  // when opening a snapshot written before this marker existed.
  static List<Message> _bindMaterialSourceSnapshot(
    List<Message> messages,
    SessionSnapshot? parent,
  ) {
    final custom = parent?.state?.custom;
    if (parent == null ||
        custom is! Map ||
        custom['material_evidence'] is! List) {
      return messages;
    }
    final previous = parent.state?.messages ?? const <Message>[];
    if (previous.isEmpty ||
        previous.length > messages.length ||
        previous.last.role != Role.model) {
      return messages;
    }
    final user = previous.lastIndexWhere(
      (message) => message.role == Role.user,
    );
    if (user < 0 ||
        previous
            .skip(user + 1)
            .any(
              (message) =>
                  message.role == Role.tool &&
                  message.content.any(
                    (part) => part.toolResponse?.name == 'read_task_material',
                  ),
            )) {
      return messages;
    }
    final answer = messages[previous.length - 1];
    final turn = previous[user].metadata?[_remoteAgentTurnMetadataKey];
    if (answer.role != Role.model || turn is! Map) return messages;
    return [...messages]
      ..[previous.length - 1] = Message(
        role: answer.role,
        content: answer.content,
        metadata: {
          ...?answer.metadata,
          _materialSourceSnapshot: parent.snapshotId,
          if (turn['user_message_id'] case final String id)
            'xiaoqi_work_parent_message_id': id,
        },
      );
  }

  static Future<List<Map<String, Object?>>> _priorMaterialEvidence(
    List<Message> scoped,
    SessionSnapshot? parent,
    Map<String, dynamic> context,
    CloudSessionStore store,
  ) async {
    if (parent == null) return const [];
    final ids = scoped.reversed
        .where((m) => m.role == Role.model)
        .map((m) => m.metadata?[_materialSourceSnapshot])
        .whereType<String>();
    final seen = <String>{};
    final receipts = <Map<String, Object?>>[];
    for (final id in ids) {
      if (!seen.add(id)) continue;
      final source = id == parent.snapshotId
          ? parent
          : await store.getSnapshot(snapshotId: id, context: context);
      final custom = source?.state?.custom;
      final refs = custom is Map ? custom['material_evidence'] : null;
      if (source?.sessionId == parent.sessionId && refs is List) {
        receipts.addAll(refs.whereType<Map<String, Object?>>());
      }
      if (seen.length >= 24) break;
    }
    return receipts;
  }

  static Message _withoutTurnMetadata(Message message) {
    final metadata = Map<String, dynamic>.from(message.metadata ?? const {})
      ..remove(_remoteAgentTurnMetadataKey)
      ..remove(_materialSourceSnapshot);
    metadata
      ..remove('xiaoqi_work_message_id')
      ..remove('xiaoqi_work_parent_message_id');
    return Message(
      role: message.role,
      content: message.content,
      metadata: metadata.isEmpty ? null : metadata,
    );
  }

  static String _agentProcessPhase(Map<String, dynamic> event) {
    final type = event['type'];
    if (type == 'answer_started' ||
        type == 'text_completed' ||
        type == 'extension_execution_unverified')
      return 'answer';
    if (type == 'mcp_connection_started') return 'connecting_mcp';
    if (type == 'mcp_tool_approval_required' ||
        type == 'network_permission_required')
      return 'waiting_permission';
    if (type == 'image_generation_started' || type == 'visual_brief_compiled')
      return 'generating_image';
    if (type != 'tool_requested' && type != 'tool_started') return 'thinking';
    final tool = event['tool']?.toString() ?? '';
    if (tool.startsWith('mcp_') || tool.startsWith('MCP')) return 'using_mcp';
    return switch (tool) {
      'prepare_task_dependencies' => 'preparing',
      'manage_notes' || 'set_notebook_cover' => 'writing_note',
      'write_task_text_file' || 'edit_task_text_file' => 'writing_file',
      'ask_user' => 'asking',
      'web_search' => 'searching',
      'web_fetch' => 'reading_web',
      'use_skill' ||
      'read_skill_resource' ||
      'execute_skill_script' => 'using_skill',
      'read_task_material' => 'reading_material',
      'execute_python' => 'executing',
      'generate_image' => 'generating_image',
      _ => 'using_tool',
    };
  }

  static String _agentProcessLabel(Map<String, dynamic> event) {
    final connection = event['connection_name'] ?? event['capability_name'];
    if (event['type'] == 'tool_failed') return '我在核对结果';
    if (event['type'] == 'steering_applied') return '我在按你的补充调整';
    return switch (_agentProcessPhase(event)) {
      'answer' => '我在写回复',
      'connecting_mcp' => connection == null ? '我在连接服务' : '我在连接$connection',
      'using_mcp' ||
      'using_skill' => connection == null ? '我在整理资料' : '我在使用$connection',
      'waiting_permission' => '需要授权',
      'searching' => '我在搜索资料',
      'reading_web' => '我在阅读网页',
      'reading_material' => '我在查看附件',
      'executing' => '我在运行代码',
      'generating_image' => '我在画图',
      'writing_note' => '我在整理笔记',
      'writing_file' => '我在整理文件',
      'asking' => '我想确认一下',
      'preparing' => '我在做准备',
      'using_tool' => '我在处理任务',
      _ => '我在思考',
    };
  }

  Future<Response> _betaReply(Future<Response> Function() action) async {
    try {
      return await action();
    } on FormatException catch (error) {
      return _error(error.message, 400);
    } on BetaAuthException catch (error) {
      return _error(error.message, error.status);
    } on Object {
      return _error('内测登录服务暂不可用，请稍后重试', 503);
    }
  }

  Future<Response> _redeemBetaInvite(Request request) => _betaReply(() async {
    final body = await _body(request, 1024);
    return _json(_betaAuth.redeem(body['code'], body['redeem_secret']), 201);
  });

  String? _betaEmailSessionKey(Request request) {
    final header = request.headers[HttpHeaders.authorizationHeader];
    if (header == null) return null;
    final device = _resolveDevice(header);
    if (device?.betaAccount == null) {
      throw const BetaAuthException(401, '登录状态已失效，请重新登录');
    }
    return device!.key;
  }

  Future<Response> _startBetaEmail(Request request) => _betaReply(() async {
    final body = await _body(request, 1024);
    final email = _email(body['email']);
    final key = _betaEmailSessionKey(request);
    final config = _emailConfig(requireOwner: false);
    final code = _betaAuth.beginEmail(email, key, config.pepper);
    if (code != null) {
      final delivery = _deliverBetaEmail(
        config,
        email,
        code,
        binding: key != null,
      );
      if (key == null) {
        // Recovery must return without revealing whether this email exists
        // through the time spent waiting for SMTP.
        unawaited(delivery);
      } else if (!await delivery) {
        return _error('邮件暂未送达，请稍后重新获取验证码', 503);
      }
    }
    return _genericCodeResponse();
  });

  Future<bool> _deliverBetaEmail(
    _EmailConfig config,
    String email,
    String code, {
    required bool binding,
  }) async {
    try {
      await _sendEmailCode(config, email, code, beta: true);
      return true;
    } on Object {
      try {
        _betaAuth.cancelUnsentEmail(email, binding, code, config.pepper);
      } on Object {
        // The challenge expires shortly even when cleanup is unavailable.
      }
      return false;
    }
  }

  Future<Response> _verifyBetaEmail(Request request) => _betaReply(() async {
    final body = await _body(request, 1024);
    final email = _email(body['email']);
    final code = body['code']?.toString().trim() ?? '';
    if (!RegExp(r'^\d{6}$').hasMatch(code)) {
      return _error('请输入 6 位验证码', 400);
    }
    final key = _betaEmailSessionKey(request);
    final config = _emailConfig(requireOwner: false);
    return _json(
      _betaAuth.verifyEmail(email, code, key, config.pepper),
      key == null ? 201 : 200,
    );
  });

  Future<void> _sendEmailCode(
    _EmailConfig config,
    String email,
    String code, {
    bool beta = false,
  }) async {
    final smtp = SmtpServer(
      config.smtpHost,
      port: config.smtpPort,
      username: config.smtpUsername,
      password: config.smtpPassword,
      ssl: config.smtpPort == 465,
    );
    final name = beta ? 'π' : '小七';
    final message = mailer.Message()
      ..from = Address(config.smtpUsername, name)
      ..recipients.add(email)
      ..subject = '$name 邮箱验证码'
      ..text = '你的 $name 邮箱验证码是：$code\n验证码 10 分钟内有效，请勿转发给他人。';
    await send(message, smtp).timeout(const Duration(seconds: 15));
  }

  Future<Response> _startEmail(Request request) async {
    try {
      final body = await _body(request, 1024);
      final email = _email(body['email']);
      final config = _emailConfig();
      if (!_constantTimeEquals(email, config.ownerEmail))
        return _genericCodeResponse();
      final now = _now();
      final key = 'auth-code/${sha256.convert(utf8.encode(email))}';
      final current = store.get(key);
      final sent = (current?.value['send_times'] as List? ?? const [])
          .whereType<num>()
          .map((value) => value.toInt())
          .where((value) => now - value < 3600)
          .toList();
      if (current != null &&
          (now - (current.value['sent_at'] as num).toInt() < 60 ||
              sent.length >= 5)) {
        return _genericCodeResponse();
      }
      final code = Random.secure().nextInt(1000000).toString().padLeft(6, '0');
      final challenge = <String, dynamic>{
        'email': email,
        'code_hash': _codeDigest(email, code, config.pepper),
        'expires_at': now + 600,
        'sent_at': now,
        'send_times': [...sent, now],
        'attempts': 0,
        'consumed': false,
      };
      final saved = store.put(key, challenge, current?.revision);
      try {
        await _sendEmailCode(config, email, code);
      } on Object {
        try {
          store.put(key, {...challenge, 'consumed': true}, saved.revision);
        } on Object {}
        return _genericCodeResponse();
      }
      return _genericCodeResponse();
    } on FormatException catch (error) {
      return _error(error.message, 400);
    } on _ConfigurationException {
      return _error('登录服务暂不可用', 503);
    } on RevisionConflict {
      return _genericCodeResponse();
    } on Object {
      return _error('登录服务暂不可用', 503);
    }
  }

  Future<Response> _verifyEmail(Request request) async {
    String? token;
    String? tokenHash;
    try {
      final body = await _body(request, 1024);
      final email = _email(body['email']);
      final code = body['code']?.toString().trim() ?? '';
      final config = _emailConfig();
      if (!_constantTimeEquals(email, config.ownerEmail) ||
          !RegExp(r'^\d{6}$').hasMatch(code)) {
        return _error('验证码无效或已过期', 401);
      }
      final key = 'auth-code/${sha256.convert(utf8.encode(email))}';
      final challenge = store.get(key);
      final now = _now();
      final valid =
          challenge != null &&
          challenge.value['consumed'] != true &&
          (challenge.value['expires_at'] as num? ?? 0) >= now &&
          (challenge.value['attempts'] as num? ?? 0) < 5 &&
          _constantTimeEquals(
            challenge.value['code_hash']?.toString() ?? '',
            _codeDigest(email, code, config.pepper),
          );
      if (!valid) {
        if (challenge != null && challenge.value['consumed'] != true) {
          final attempts =
              (challenge.value['attempts'] as num? ?? 0).toInt() + 1;
          try {
            store.put(key, {
              ...challenge.value,
              'attempts': attempts,
              'consumed': attempts >= 5,
            }, challenge.revision);
          } on Object {}
        }
        return _error('验证码无效或已过期', 401);
      }
      token = _token();
      tokenHash = sha256.convert(utf8.encode(token)).toString();
      final deviceId = 'device-${_uuid.v4().replaceAll('-', '')}';
      store.put('device/$tokenHash', {
        'tenant_id': 'personal',
        'device_id': deviceId,
        'auth_method': 'email',
        'account_email': email,
        'created_at': now,
        'revoked_at': null,
      }, null);
      try {
        store.put(key, {
          ...challenge.value,
          'consumed': true,
          'consumed_at': now,
        }, challenge.revision);
      } on RevisionConflict {
        final issued = store.get('device/$tokenHash');
        if (issued != null)
          store.put('device/$tokenHash', {
            ...issued.value,
            'revoked_at': now,
          }, issued.revision);
        return _error('验证码已使用，请重新获取', 409);
      }
      return _json({
        'access_token': token,
        'device_id': deviceId,
        'email': email,
      }, 201);
    } on FormatException catch (error) {
      return _error(error.message, 400);
    } on _ConfigurationException {
      return _error('登录服务暂不可用', 503);
    } on Object {
      if (tokenHash != null) {
        final issued = store.get('device/$tokenHash');
        if (issued != null) {
          try {
            store.put('device/$tokenHash', {
              ...issued.value,
              'revoked_at': _now(),
            }, issued.revision);
          } on Object {}
        }
      }
      return _error('登录失败，请重新获取验证码', 503);
    }
  }

  Future<Response> _authMe(Request request, _Device device) async {
    if (device.betaAccount case final account?) {
      return _json(BetaAuth.sessionSummary(device.value, account));
    }
    if (device.value['auth_method'] != 'email')
      return _error('请先使用个人邮箱登录', 401);
    return _json({
      'authenticated': true,
      'email': device.value['account_email'] ?? '',
      'tenant_id': device.tenant,
    });
  }

  Future<Response> _accountProfile(Request request, _Device device) async {
    final account = device.betaAccount?['account_id'];
    if (account is! String) return _error('请先登录 π 账号', 403);
    final key = 'account-profile/$account';
    if (request.method == 'GET') {
      final profile = store.get(key);
      return _json({
        'nickname': profile?.value['nickname'] ?? '',
        'avatar_base64': profile?.value['avatar_base64'],
        'revision': profile?.revision ?? 0,
      });
    }

    try {
      final body = await _body(request, accountProfileRequestByteLimit);
      final profile = parseAccountProfile(body);
      return store.writeTransaction<Response>(() {
        // The session can be signed out while the request body is arriving.
        final current = _betaAuth.accountForDevice(
          store.get(device.key)?.value,
        );
        if (current?['account_id'] != account) {
          return _error('登录状态已失效，请重新登录', 401);
        }
        final saved = store.put(
          key,
          profile.value,
          profile.revision == 0 ? null : profile.revision,
        );
        return _json({...saved.value, 'revision': saved.revision});
      });
    } on FormatException catch (error) {
      return _error(error.message, 400);
    } on RevisionConflict {
      return _error('个人资料已在其他设备变更，请刷新后重试', 409);
    }
  }

  Future<Response> _revokeDevice(Request request, _Device device) async {
    store.writeTransaction(() {
      final current = store.get(device.key);
      if (current == null || current.value['revoked_at'] != null) return;
      store.put(device.key, {
        ...current.value,
        'revoked_at': _now(),
      }, current.revision);
    });
    return _json({'ok': true});
  }

  Future<Response> _listCapabilities(Request request, _Device device) async {
    try {
      final records = <Map<String, dynamic>>[];
      final retired = OfficialPackageRetirements(store);
      for (final (_, doc) in store.list('cap/${device.tenant}/', limit: 200)) {
        if (retired.isRetiredInstallation(doc.value)) continue;
        records.add(
          _publicCapability(
            doc.value,
            doc.revision,
            true,
            dependencyTenant: device.tenant,
          ),
        );
      }
      return _json({'items': records});
    } on Object {
      return _error('读取云端能力失败', 503);
    }
  }

  Future<Response> _uiExtensionOperation(
    Request request,
    _Device device, {
    String? id,
  }) async {
    try {
      final body = await _body(request, 4096);
      if (id == null) {
        _uiExtensions.authorizeAction(device.tenant, body);
        return _json({'ok': true});
      }
      final version = body['version_id'], authorized = body['authorized'];
      final revision = body['expected_revision'];
      if (version is! String || authorized is! bool || revision is! int) {
        return _error('需要当前安装版本、修订号和明确授权状态', 400);
      }
      final saved = _uiExtensions.setGrant(
        device.tenant,
        id,
        version,
        authorized,
        revision,
      );
      return _json({'ok': true, 'cloud_revision': saved.revision});
    } on RevisionConflict {
      return _error('安装版本已变化，请刷新授权信息', 409);
    } on FormatException catch (error) {
      return _error(error.message, 400);
    } on StateError {
      return _error('界面扩展不可用或尚未授权', 403);
    } on Object {
      return _error('暂时无法读取界面扩展', 503);
    }
  }

  Future<Response> _importJob(
    Request request,
    _Device device,
    bool install,
  ) async {
    try {
      final body = await _body(
        request,
        install ? 8192 : CapabilityImportService.maxUploadBodyBytes,
      );
      if (importJobs.atCapacity(device.tenant)) {
        return _error('已有导入或安装进行中，请稍后重试', 429);
      }
      final uploaded =
          !install &&
          (body.containsKey('file_name') || body.containsKey('archive_base64'));
      if (uploaded && body.containsKey('url')) {
        throw const FormatException('GitHub 链接与上传文件不能同时提交');
      }
      final upload = uploaded ? CapabilityImportService.readUpload(body) : null;
      final job = importJobs.start(
        device.tenant,
        install: install,
        work: (cancellation) async {
          if (install) {
            final saved = await imports.install(
              device.tenant,
              _safeId(body['inspection_id'], '检查 ID'),
              _safeId(body['candidate_id'], '候选 ID'),
              updateId: body['update_id'] == null
                  ? null
                  : _safeId(body['update_id'], '扩展 ID'),
              expectedRevision: _asInt(body['expected_revision']),
              cancellation: cancellation,
            );
            return {
              'record': _publicCapability(saved.value, saved.revision, false),
            };
          }
          final inspection = upload == null
              ? await imports.inspect(
                  device.tenant,
                  body['url']?.toString() ?? '',
                  cancellation: cancellation,
                )
              : await imports.inspectUpload(
                  device.tenant,
                  upload.fileName,
                  upload.bytes,
                  cancellation: cancellation,
                );
          return {'inspection': inspection};
        },
      );
      unawaited(job.result);
      return _json({'id': job.id, 'status': 'running'}, 202);
    } on FormatException catch (e) {
      return _error(e.message, 400);
    }
  }

  Future<Response> _syncCapability(Request request, _Device device) async {
    try {
      final body = await _body(request, _maxJsonBytes);
      final raw = body['record'];
      if (raw is! Map) throw const FormatException('技能记录格式无效');
      final key = 'cap/${device.tenant}/${_safeId(raw['id'], '能力 ID')}';
      final current = store.get(key);
      const imports = {'github', 'upload', 'market'};
      if (imports.contains(raw['origin']) ||
          imports.contains(current?.value['origin'])) {
        return _error('导入扩展只能通过安装、更新、启停或卸载接口管理', 400);
      }
      final expected = _asInt(body['expected_revision']);
      if (current != null &&
          current.value['kind'] != (raw['kind'] ?? 'skill')) {
        return _error('不能将已有作品改为另一种扩展类型，请创建独立草稿', 400);
      }
      if (current == null && expected != null && expected != 0)
        return _error('云端版本已变化', 409);
      if (current != null && expected != current.revision) {
        return _json({
          'error': {
            'message': '云端版本已变化',
            'current': _publicCapability(current.value, current.revision, true),
            'cloud_revision': current.revision,
          },
        }, 409);
      }
      // Work bindings address an immutable (installation, version) pair.
      // Older clients can sync a subset of their locally cached history.
      final artifacts = <String, Map<String, List<int>>>{};
      final record = switch (raw['kind'] ?? 'skill') {
        'skill' => normalizeAuthoredSkill(
          store,
          device.tenant,
          raw,
          stagedArtifacts: artifacts,
        ),
        'plugin' => _normalizeAuthoredPlugin(device.tenant, raw, artifacts),
        _ => throw const FormatException('能力类型无效'),
      };
      final history = {
        for (final version
            in (current?.value['versions'] as List? ?? []).whereType<Map>())
          version['id']: version,
      };
      final supplied = <String>{};
      for (final version in (record['versions'] as List).cast<Map>()) {
        final versionId = version['id'] as String;
        if (!supplied.add(versionId)) return _error('版本 ID 重复', 400);
        final previous = history[versionId];
        if (previous != null &&
            previous['artifact_key'] != version['artifact_key']) {
          return _error('此版本已有不同内容，请保存为新版本', 409);
        }
        history[versionId] = <String, dynamic>{
          ...version.cast<String, dynamic>(),
          if (previous != null)
            for (final field in [
              'tool_display',
              'skill_name',
              'skill_description',
            ])
              if (previous.containsKey(field)) field: previous[field],
        };
      }
      if (history.length > 100) return _error('能力版本数量已达上限', 400);
      if (history.isNotEmpty &&
          !history.containsKey(record['current_version_id'])) {
        return _error('当前版本不在已保存的历史中', 400);
      }
      record['versions'] = history.values.toList();
      for (final package in artifacts.values) {
        CapabilityReview.check(package);
      }
      for (final entry in artifacts.entries) {
        store.putImmutable(entry.key, entry.value);
      }
      _retainOmittedMarketFields(record, current?.value);
      if (record['deleted_at'] == null &&
          current?.value['deleted_at'] == null &&
          current?.value[uiInstallationGrantsKey] is Map) {
        record[uiInstallationGrantsKey] =
            current!.value[uiInstallationGrantsKey];
      }
      record['cloud_revision'] = (current?.revision ?? 0) + 1;
      if (current?.value['enabled'] is bool) {
        record['enabled'] = current!.value['enabled'];
      }
      if (current?.value['internal_mcp'] == true) {
        record['internal_mcp'] = true;
        if (current!.value['tool_descriptor'] != null) {
          record['tool_descriptor'] = current.value['tool_descriptor'];
        }
        record['program_hash'] = current.value['program_hash'];
      }
      if (current?.value['_agent_creation'] is Map) {
        record['_agent_creation'] = current!.value['_agent_creation'];
      }
      final saved = store.put(key, record, current?.revision);
      return _json({
        'record': _publicCapability(saved.value, saved.revision, true),
        'cloud_revision': saved.revision,
      });
    } on FormatException catch (error) {
      return _error(error.message, 400);
    } on RevisionConflict {
      return _error('云端版本已变化', 409);
    } on Object {
      return _error('同步能力失败', 503);
    }
  }

  Future<Response> _setCapabilityVersion(
    Request request,
    _Device device,
    String id,
  ) async {
    try {
      final safeId = _safeId(id, '能力 ID');
      final body = await _body(request, 8192);
      final versionId = _safeId(body['version_id'], '能力版本 ID');
      final key = 'cap/${device.tenant}/$safeId';
      final current = store.get(key);
      if (current == null || current.value['deleted_at'] != null) {
        return _error('能力不存在', 404);
      }
      if (OfficialPackageRetirements(
        store,
      ).isRetiredInstallation(current.value)) {
        return _error('此官方扩展已下架', 410);
      }
      final curatedId = current.value['curated_capability_id']?.toString();
      final source = current.value['source'] as Map?;
      final publicationId = source?['publication_id']?.toString();
      final origin = current.value['origin'];
      final publication = publicationId == null
          ? null
          : SkillMarket(store).publicationFor(device.tenant, publicationId);
      final validInstall = switch (origin) {
        'local' => current.value['owner_tenant'] == device.tenant,
        'github' || 'upload' => source != null,
        'market' => publication != null && safeId == 'market-$publicationId',
        _ => false,
      };
      final official = origin == 'market' && curatedId != null;
      if (!validInstall ||
          (curatedId != null &&
              (!official ||
                  source?['curated_capability_id'] != curatedId ||
                  publication?.value['owner_tenant'] != '_official-curated' ||
                  publication?.value['capability_id'] != curatedId))) {
        return _error('当前安装来源不支持切换版本', 403);
      }
      if (_asInt(body['expected_revision']) != current.revision) {
        return _json({
          'error': {
            'message': '云端版本已变化，请刷新后再切换',
            'current': _publicCapability(current.value, current.revision, true),
            'cloud_revision': current.revision,
          },
        }, 409);
      }
      final versions = (current.value['versions'] as List? ?? const [])
          .whereType<Map>()
          .where((version) => version['id'] == versionId)
          .toList();
      if (versions.length != 1) {
        return _error('所选版本不在已安装历史中', 404);
      }
      final artifact = versions.single['artifact_key']?.toString() ?? '';
      if (artifact.isEmpty || !store.taskBlobFile(artifact).existsSync()) {
        return _error('所选版本文件不完整，当前版本保持不变', 409);
      }
      final files = store.getImmutable(artifact);
      if (files.isEmpty) return _error('所选版本归档为空', 409);
      if (current.value['current_version_id'] == versionId) {
        return _json({
          'record': _publicCapability(current.value, current.revision, false),
          'cloud_revision': current.revision,
        });
      }
      final updatedSource = Map<String, dynamic>.from(
        current.value['source'] as Map? ?? const {},
      )..remove('capability_release');
      final release = official ? versions.single['capability_release'] : null;
      if (release is Map) {
        updatedSource['capability_release'] = Map<String, dynamic>.from(
          release,
        );
      }
      final localTool =
          origin == 'local' &&
              (current.value['internal_mcp'] == true ||
                  current.value['kind'] == 'skill')
          ? versions.single['tool_display'] as Map?
          : null;
      final display = origin == 'market'
          ? versions.single['market_display'] as Map? ?? const {}
          : localTool == null
          ? const {}
          : {
              'name': versions.single['skill_name'] ?? localTool['title'],
              'description':
                  versions.single['skill_description'] ??
                  localTool['introduction'],
              'presentation': localTool,
            };
      final saved = store.put(key, {
        ...current.value,
        if (origin != 'market')
          ...CapabilityImportService.retainedVersionFields(
            current.value,
            versions.single,
            files,
          ),
        if (display['name'] is String) 'name': display['name'],
        if (display['description'] is String)
          'description': display['description'],
        if (display['presentation'] is Map)
          'presentation': display['presentation'],
        if (origin == 'market' && current.value['kind'] == 'plugin')
          'compatibility':
              display['compatibility'] ??
              {'components': versions.single['components'] ?? []},
        if (origin == 'market' &&
            current.value['kind'] == 'plugin' &&
            current.value['keywords_edited'] != true)
          'keywords': display['keywords'] ?? [],
        'current_version_id': versionId,
        if (current.value['internal_mcp'] == true &&
            files['operation.py'] != null &&
            files[PersonalToolService.identifier] != null)
          ...PersonalToolService.versionMetadata(files),
        if (origin == 'market') 'source': updatedSource,
        if (official) 'capability_release': release is Map ? release : null,
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      }, current.revision);
      if (current.value['internal_mcp'] == true &&
          current.value['current_version_id'] != versionId) {
        PersonalApiGrant.revoke(store, device.tenant, safeId);
      }
      return _json({
        'record': _publicCapability(saved.value, saved.revision, false),
        'cloud_revision': saved.revision,
      });
    } on FormatException catch (error) {
      return _error(error.message, 400);
    } on RevisionConflict {
      return _error('云端版本已变化，请刷新后再切换', 409);
    } on Object {
      return _error('切换版本失败，当前版本保持不变', 503);
    }
  }

  Future<Response> _setVisibility(
    Request request,
    _Device device,
    String id,
  ) async {
    try {
      final safeId = _safeId(id, '能力 ID');
      final body = await _body(request, 16 * 1024);
      for (final field in ['enabled', 'show_in_menu']) {
        if (body.containsKey(field) && body[field] is! bool) {
          return _error('$field 必须是布尔值', 400);
        }
      }
      final key = 'cap/${device.tenant}/$safeId';
      final current = store.get(key);
      if (current == null || current.value['deleted_at'] != null)
        return _error('能力不存在', 404);
      List<String>? keywords;
      if (body.containsKey('keywords')) {
        if (current.value['kind'] != 'plugin') {
          return _error('技能关键词请在技能编辑器中修改', 400);
        }
        keywords = parseCapabilityKeywords(body['keywords']);
      }
      if (_asInt(body['expected_revision']) != current.revision)
        return _json({
          'error': {
            'message': '云端版本已变化',
            'current': _publicCapability(current.value, current.revision, true),
            'cloud_revision': current.revision,
          },
        }, 409);
      final saved = store.writeTransaction(() {
        final saved = CapabilityInstallationState(store).change(
          device.tenant,
          safeId,
          current.revision,
          enabled: body['enabled'] as bool?,
          showInMenu: body['show_in_menu'] as bool?,
          keywords: keywords,
          updatedAt: body['updated_at']?.toString(),
        );
        if (body['enabled'] is bool) {
          BuiltinSkillPreferences(
            store,
            device.tenant,
            device.annotationAccount,
          ).syncLegacyNotes(saved);
        }
        return saved;
      });
      return _json({
        'record': _publicCapability(saved.value, saved.revision, false),
        'cloud_revision': saved.revision,
      });
    } on FormatException catch (error) {
      return _error(error.message, 400);
    } on RevisionConflict {
      return _error('云端版本已变化，请刷新后再保存关键词', 409);
    } on Object {
      return _error('更新展示偏好失败', 503);
    }
  }

  Future<Response> _deleteCapability(
    Request request,
    _Device device,
    String id,
  ) async {
    try {
      final safeId = _safeId(id, '能力 ID');
      final expected =
          int.tryParse(
            request.url.queryParameters['expected_revision'] ?? '',
          ) ??
          -1;
      final key = 'cap/${device.tenant}/$safeId';
      final current = store.get(key);
      if (current == null) return _json({'ok': true});
      if (expected != current.revision)
        return _json({
          'error': {
            'message': '云端版本已变化',
            'current': _publicCapability(current.value, current.revision, true),
            'cloud_revision': current.revision,
          },
        }, 409);
      final saved = store.writeTransaction(() {
        final saved = CapabilityInstallationState(
          store,
        ).change(device.tenant, safeId, expected, uninstall: true);
        if (device.annotationAccount case final account?) {
          ToolMenuPreferences(
            store,
            device.tenant,
            account,
          ).setVisible('cap:$safeId', false);
        }
        BuiltinSkillPreferences(
          store,
          device.tenant,
          device.annotationAccount,
        ).syncLegacyNotes(saved);
        return saved;
      });
      return _json({'ok': true, 'cloud_revision': saved.revision});
    } on Object {
      return _error('同步删除标记失败', 503);
    }
  }

  Future<Response> _fetchWebPage(Request request) async {
    try {
      final body = await _body(request, 16 * 1024);
      final url = body['url']?.toString() ?? '';
      return _json(
        body['learning_link'] == true
            ? await webFetch.fetchLearningLink(url)
            : await webFetch.fetch(url),
      );
    } on FormatException catch (error) {
      return _error(error.message, 400);
    } on Object {
      return _error('网页抓取失败，请稍后重试', 502);
    }
  }

  Future<Response> _skillMarket(
    Request request,
    _Device device, {
    String? id,
    String? action,
  }) async {
    try {
      final market = SkillMarket(store);
      if (id == null) {
        try {
          await _officialCatalogRefresher(store);
        } on Object catch (error) {
          stderr.writeln('OFFICIAL_CAPABILITY_INDEX_STALE error=$error');
        }
        final query = (request.url.queryParameters['q'] ?? '')
            .toLowerCase()
            .trim();
        return _json({
          'items': [
            for (final doc in market.publicationsFor(device.tenant))
              if (query.isEmpty ||
                  jsonEncode({
                    'name': (doc.value['record'] as Map)['name'],
                    'description': (doc.value['record'] as Map)['description'],
                    'title':
                        ((doc.value['record'] as Map)['presentation']
                            as Map?)?['title'],
                  }).toLowerCase().contains(query))
                market.listing(doc, device.tenant),
          ],
        });
      }
      final safeId = _safeId(id, '技能 ID');
      if (action == 'publish') {
        final body = await _body(request, 4096);
        if (body['preview'] != true && body['confirm_original'] != true) {
          return _error('请先预览公开内容并确认原创', 403);
        }
        return _json(
          CapabilityReview(store).submit(device.tenant, safeId, body),
        );
      }
      if (OfficialPackageRetirements(store).publicationIds.contains(safeId)) {
        return _error('此官方扩展已下架', 410);
      }
      final publication = market.publicationFor(device.tenant, safeId);
      if (device.betaAccount != null && publication == null) {
        return _error('技能未发布或已不可用', 404);
      }
      if (action == 'check-update') {
        final refreshed = await refreshOfficialCapability(store, safeId);
        final updatedPublication = market.publicationFor(device.tenant, safeId);
        if (updatedPublication == null) {
          return _error('官方能力包暂不可用，现有安装保持不变', 503);
        }
        return _json({
          ...refreshed,
          'publication': market.listing(
            updatedPublication,
            device.tenant,
            detail: true,
          ),
        });
      }
      if (action == 'install') {
        final body = await _body(request, 4096);
        final expected = body['expected_revision'];
        if (body.containsKey('expected_revision') &&
            (expected is! int || expected < 1)) {
          return _error('已安装版本修订号无效', 400);
        }
        final saved = store.writeTransaction(() {
          final saved = market.install(
            device.tenant,
            safeId,
            _asInt(body['publication_revision']) ?? -1,
            expectedInstallationRevision: expected as int?,
          );
          BuiltinSkillPreferences(
            store,
            device.tenant,
            device.annotationAccount,
          ).syncLegacyNotes(saved);
          return saved;
        });
        return _json({
          'record': _publicCapability(saved.value, saved.revision, true),
        });
      }
      if (publication == null) return _error('技能未发布或已不可用', 404);
      return _json({
        'publication': market.listing(publication, device.tenant, detail: true),
      });
    } on RevisionConflict {
      return _error('版本已变化，请刷新后再操作；草稿和已发布版本均已保留', 409);
    } on FormatException catch (error) {
      return _error(error.message, 400);
    } on Object {
      return _error('技能市场操作失败，原有内容已保留', 503);
    }
  }

  Future<Response> _drafts(Request request, _Device device) async {
    final prefix = 'draft/${device.tenant}/';
    if (request.method == 'GET') {
      return _json({
        'items': [
          for (final (_, item) in store.list(prefix, limit: 200))
            {...item.value, 'cloud_revision': item.revision},
        ],
      });
    }
    try {
      final body = await _body(request, _maxJsonBytes);
      final draft = body['draft'];
      if (draft is! Map) return _error('草稿格式无效', 400);
      final draftValue = Map<String, dynamic>.from(draft);
      draftValue['presentation'] = normalizeSkillPresentation(
        draftValue['presentation'],
        allowIncompleteDraft: true,
      );
      final id = _safeId(draftValue['id'], '草稿 ID');
      final key = prefix + id;
      final current = store.get(key);
      final expected = _asInt(body['expected_revision']);
      if (current != null && current.value['deleted_at'] != null)
        return _json({
          'error': {
            'message': '云端草稿已删除',
            'current': {...current.value, 'cloud_revision': current.revision},
            'cloud_revision': current.revision,
          },
        }, 409);
      if (current == null && expected != null && expected != 0)
        return _error('云端草稿已变化', 409);
      if (current != null && expected != current.revision)
        return _json({
          'error': {
            'message': '云端草稿已变化',
            'current': {...current.value, 'cloud_revision': current.revision},
            'cloud_revision': current.revision,
          },
        }, 409);
      _retainOmittedMarketFields(draftValue, current?.value);
      draftValue['cloud_revision'] = (current?.revision ?? 0) + 1;
      Map<String, dynamic>? currentWithoutRevision;
      if (current != null) {
        currentWithoutRevision = {...current.value};
        currentWithoutRevision.remove('cloud_revision');
      }
      final draftWithoutRevision = {...draftValue}..remove('cloud_revision');
      if (current != null &&
          _canonical(currentWithoutRevision) ==
              _canonical(draftWithoutRevision)) {
        return _json({
          'draft': current.value,
          'cloud_revision': current.revision,
        });
      }
      final saved = store.put(key, draftValue, current?.revision);
      return _json({'draft': saved.value, 'cloud_revision': saved.revision});
    } on FormatException catch (error) {
      return _error(error.message, 400);
    } on Object {
      return _error('同步草稿失败', 503);
    }
  }

  // Older contract-54 editors send only the presentation fields they understand.
  // New editors explicitly send empty strings/lists when users clear a value.
  static void _retainOmittedMarketFields(Map next, Map? current) {
    final previous = current?['presentation'];
    final edited = next['presentation'];
    if (previous is! Map || edited is! Map) return;
    for (final key in const [
      'short_description',
      'display_developer',
      'display_version',
      'display_source',
      'project_url',
      'project_label',
      'examples',
    ]) {
      if (previous.containsKey(key) && !edited.containsKey(key)) {
        edited[key] = previous[key];
      }
    }
  }

  Future<Response> _deleteDraft(_Device device, String id) async {
    try {
      final safeId = _safeId(id, '草稿 ID');
      final key = 'draft/${device.tenant}/$safeId';
      final current = store.get(key);
      if (current != null && current.value['deleted_at'] != null)
        return _json({'ok': true, 'cloud_revision': current.revision});
      final deletedAt = DateTime.now().toIso8601String();
      final saved = store.put(key, {
        'id': safeId,
        'deleted_at': deletedAt,
        'updated_at': deletedAt,
        'cloud_revision': (current?.revision ?? 0) + 1,
      }, current?.revision);
      return _json({'ok': true, 'cloud_revision': saved.revision});
    } on Object {
      return _error('删除云端草稿失败', 503);
    }
  }

  Future<Response> _createTask(Request request, _Device device) async {
    try {
      final body = await _body(request, _maxJsonBytes);
      final taskId = _safeId(body['task_id'] ?? 'task-${_uuid.v4()}', '任务 ID');
      if (body['messages'] is! List) return _error('messages 必须是列表', 400);
      if (body['book_search_id'] != null && !_bookSearch.available) {
        return _error('网上找书已停用', 403);
      }
      final key = 'task/${device.tenant}/$taskId';
      final requestHash = sha256
          .convert(utf8.encode(_canonical(body)))
          .toString();
      final existing = store.get(key);
      if (existing != null) {
        if (existing.value['request_hash'] != requestHash)
          return _error('任务 ID 已用于另一份请求', 409);
        return _json({
          'task_id': taskId,
          'status': _publicTaskStatus(existing.value['status']),
          'deduplicated': true,
        });
      }
      SkillMarket(store).applyRetirement(device.tenant, body);
      final now = _now();
      final task = <String, dynamic>{
        'task_id': taskId,
        'request_hash': requestHash,
        'tenant_id': device.tenant,
        'device_id': device.value['device_id'],
        if (device.annotationAccount case final account?)
          '_request_account': account,
        'status': 'queued',
        'attempt': 1,
        'events': [
          {'seq': 0, 'type': 'status', 'status': 'queued', 'created_at': now},
        ],
        'draft_files': <String, String>{},
        'artifacts': <Map<String, dynamic>>[],
        'cancel_requested': false,
        'authorized_network_domains': <String>[],
        'requested_network_domains': <String>[],
        'created_at': now,
        'updated_at': now,
      };
      final inputKey = 'tenants/${device.tenant}/tasks/$taskId/input.json';
      store.putImmutable(inputKey, {
        'input.json': utf8.encode(jsonEncode(body)),
      });
      task['input_object_key'] = inputKey;
      store.put(key, task, null);
      unawaited(_runTask(device.tenant, taskId, body));
      return _json({'task_id': taskId, 'status': 'queued'}, 202);
    } on FormatException catch (error) {
      return _error(error.message, 400);
    } on Object {
      return _error('创建后台任务失败', 503);
    }
  }

  Future<void> _runTask(
    String tenant,
    String taskId,
    Map<String, dynamic> body,
  ) async {
    final key = 'task/$tenant/$taskId';
    final cancellation = CancellationController();
    final startedAt = DateTime.now();
    final messages = (body['messages'] as List? ?? const [])
        .whereType<Map>()
        .toList(growable: false);
    final imageCount = messages.fold<int>(0, (count, message) {
      final content = message['content'];
      return count +
          (content is List
              ? content
                    .whereType<Map>()
                    .where((part) => part['type'] == 'image_url')
                    .length
              : 0);
    });
    _logTaskEvent('started', taskId, {
      'model_id': body['model_id'],
      'message_count': messages.length,
      'roles': messages
          .map((message) => message['role']?.toString())
          .toSet()
          .toList(),
      'image_count': imageCount,
      'capability_selected': body['capability'] is Map,
    });
    _controllers[key] = cancellation;
    try {
      _mutateTask(
        key,
        (value) => {...value, 'status': 'running', 'updated_at': _now()},
      );
      _appendEvent(key, {'type': 'status', 'status': 'running'});
      final answer = await runtime.run(
        tenantId: tenant,
        taskId: taskId,
        request: body,
        cancellation: cancellation.token,
        onDelta: (text) =>
            _appendEvent(key, {'type': 'assistant_delta', 'text': text}),
        onImageGenerationStarted: () =>
            _appendEvent(key, {'type': 'image_generation_started'}),
      );
      final current = store.get(key);
      if (current == null) return;
      if (cancellation.isCancelled ||
          current.value['cancel_requested'] == true) {
        _mutateTask(
          key,
          (value) => {...value, 'status': 'cancelled', 'updated_at': _now()},
        );
        _appendEvent(key, {
          'type': 'status',
          'status': store.get(key)!.value['status'],
        });
        _logTaskEvent('finished', taskId, {
          'status': 'cancelled',
          'duration_ms': DateTime.now().difference(startedAt).inMilliseconds,
        });
      } else {
        final artifacts = _publicTaskArtifacts(
          current.value['artifacts'],
          taskId,
        );
        final scope = current.value['turn_scope'];
        final partial =
            scope is Map &&
            (scope['image_limit'] as num? ?? 0) > 0 &&
            artifacts.isEmpty;
        final imageFailure = current.value['image_failure'];
        final partialReason = imageFailure is Map
            ? imageFailure['category']?.toString()
            : null;
        final resultText = partial
            ? '$answer\n\n图片未生成，文字内容已完成。你可以单独重试图片。'
            : answer;
        _mutateTask(
          key,
          (value) => {
            ...value,
            'status': partial ? 'partially_completed' : 'completed',
            'result': resultText,
            if (partial)
              'partial_reason': partialReason ?? 'requested_image_missing',
            'updated_at': _now(),
          },
        );
        _appendEvent(key, {
          'type': 'completed',
          'status': partial ? 'partially_completed' : 'completed',
          'text': resultText,
          if (partial)
            'partial_reason': partialReason ?? 'requested_image_missing',
          'draft': null,
          'files': {},
          'artifacts': artifacts,
        });
        if (BetaAuth.isAccountTenant(store, tenant)) _recordTaskDelivery(key);
        _logTaskEvent('finished', taskId, {
          'status': partial ? 'partially_completed' : 'completed',
          'partial_reason': partial ? 'requested_image_missing' : null,
          'duration_ms': DateTime.now().difference(startedAt).inMilliseconds,
        });
      }
    } on NetworkPermissionRequired catch (required) {
      final current = store.get(key);
      if (current != null) {
        if (cancellation.isCancelled ||
            current.value['cancel_requested'] == true) {
          final status = current.value['remote_agent_turn'] == true
              ? 'paused'
              : 'cancelled';
          _mutateTask(
            key,
            (value) => {...value, 'status': status, 'updated_at': _now()},
          );
          _appendEvent(key, {'type': 'status', 'status': status});
        } else {
          _mutateTask(
            key,
            (value) => {
              ...value,
              'status': 'awaiting_network_permission',
              'requested_network_domains': required.domains,
              'network_purpose': required.purpose,
              'network_details': required.details,
              'requested_network_action_hash': required.approvalHash,
              'requested_network_scope_hash': required.scopeHash,
              'updated_at': _now(),
            },
          );
          _appendEvent(key, {
            'type': 'network_permission_required',
            'domains': required.domains,
            'purpose': required.purpose,
            'approval_hash': required.approvalHash,
            'details': required.details,
          });
          _logTaskEvent('awaiting_network_permission', taskId, {
            'domain_count': required.domains.length,
            'duration_ms': DateTime.now().difference(startedAt).inMilliseconds,
          });
        }
      }
    } on Object catch (error) {
      final current = store.get(key);
      if (current != null) {
        final cancelled =
            cancellation.isCancelled ||
            current.value['cancel_requested'] == true;
        final capability = body['capability'];
        final normalizedError = error.toString().toLowerCase();
        final imageGeneration =
            (capability is Map &&
                capability['type'] == 'action' &&
                capability['id'] == 'create-image') ||
            normalizedError.contains('generate_image') ||
            normalizedError.contains('seedream') ||
            normalizedError.contains('生图服务');
        final failure = _taskFailurePresentation(
          error,
          imageGeneration: imageGeneration,
        );
        _mutateTask(
          key,
          (value) => {
            ...value,
            'status': cancelled
                ? current.value['remote_agent_turn'] == true
                      ? 'paused'
                      : 'cancelled'
                : 'failed',
            if (!cancelled) 'error': failure.message,
            if (!cancelled) 'error_code': failure.code,
            if (!cancelled) 'error_details': failure.details,
            'updated_at': _now(),
          },
        );
        _appendEvent(
          key,
          cancelled
              ? {
                  'type': 'status',
                  'status': current.value['remote_agent_turn'] == true
                      ? 'paused'
                      : 'cancelled',
                }
              : {
                  'type': 'error',
                  'message': failure.message,
                  'error_code': failure.code,
                  'details': failure.details,
                },
        );
        _logTaskEvent('finished', taskId, {
          'status': cancelled ? 'cancelled' : 'failed',
          'error_type': error.runtimeType.toString(),
          if (!cancelled) 'error_code': failure.code,
          if (!cancelled) 'error_summary': failure.details,
          'duration_ms': DateTime.now().difference(startedAt).inMilliseconds,
        });
      }
    } finally {
      _controllers.remove(key);
    }
  }

  void _logTaskEvent(
    String event,
    String taskId,
    Map<String, Object?> details,
  ) {
    try {
      stderr.writeln(
        jsonEncode({
          ...AgentTurnObservation.record(event, taskId, details),
          'component': 'agent_task',
        }),
      );
    } on Object {
      // Logging must not change the task result.
    }
  }

  void _checkMcpAppSource(String tenant, Map record) {
    final source = record['source'] as Map?;
    if (source == null || source['capability_id'] is! String)
      throw StateError('插件面板没有已绑定的来源');
    final cap = store.get('cap/$tenant/${source['capability_id']}')?.value;
    if (cap == null ||
        cap['enabled'] == false ||
        cap['deleted_at'] != null ||
        !(cap['versions'] as List? ?? const []).whereType<Map>().any(
          (version) =>
              version['id'] == source['version_id'] &&
              version['artifact_key'] == source['artifact_key'],
        )) {
      throw StateError('插件已撤回或绑定版本已变化');
    }
  }

  Future<Response> _mcpApp(
    Request request,
    _Device device,
    String task,
    String app,
  ) async {
    String? controllerKey;
    CancellationController? cancellation;
    try {
      final taskId = _safeId(task, '任务 ID');
      final surfaces = McpAppSurfaceStore(store, device.tenant, taskId);
      final surface = surfaces.load(
        app,
        check: (record) => _checkMcpAppSource(device.tenant, record),
      );
      final taskKey = 'task/${device.tenant}/$taskId';
      final taskValue = store.get(taskKey)!.value;
      final ready = const {
        'completed',
        'partially_completed',
      }.contains(taskValue['status']);
      if (request.method == 'GET') {
        final pending = store
            .list(
              'private_mcp_app_calls/${device.tenant}/$taskId/$app/',
              limit: 256,
            )
            .map((row) => row.$2.value)
            .where(
              (value) => const {'pending', 'unknown'}.contains(value['phase']),
            )
            .firstOrNull;
        return _json({
          'app_id': app,
          'task_id': taskId,
          'html': surface['html'],
          'title':
              (surface['tool'] as Map)['title'] ??
              (surface['tool'] as Map)['name'],
          'input': surface['input'],
          'result': surface['result'],
          'enabled': ready,
          'protocol_version': '2026-01-26',
          if (pending != null)
            'pending_call': {
              for (final field in ['call_id', 'tool_name', 'arguments'])
                field: pending[field],
            },
        });
      }
      if (!ready ||
          _controllers.containsKey(taskKey) ||
          _appControllers.containsKey(taskKey))
        return _error('任务仍在执行，请等待当前操作完成', 409);
      final body = await _body(request, 128 * 1024);
      if (_controllers.containsKey(taskKey) ||
          _appControllers.containsKey(taskKey))
        return _error('请等待当前面板操作完成', 409);
      final tool = body['tool_name'];
      final arguments = body['arguments'];
      final call = body['call_id'];
      if (tool is! String ||
          tool.isEmpty ||
          tool.length > 256 ||
          arguments is! Map<String, dynamic> ||
          call is! String ||
          !RegExp(r'^[A-Za-z0-9_-]{1,128}$').hasMatch(call))
        return _error('插件面板请求格式无效', 400);
      final binding = ToolExecution.digest([app, tool, arguments]);
      final actionKey =
          'private_mcp_app_calls/${device.tenant}/$taskId/$app/${ToolExecution.digest(call)}';
      final saved = store.get(actionKey);
      if (saved != null && saved.value['binding'] != binding)
        return _error('原面板请求的参数已变化', 409);
      if (saved?.value['phase'] == 'completed')
        return _json(saved!.value['response'] as Map);
      final approval = body['approval'];
      if (approval != null) {
        if (approval is! Map<String, dynamic> ||
            approval.length != 2 ||
            approval['approved'] is! bool ||
            approval['approval_hash'] is! String ||
            (approval['approval_hash'] as String).trim().isEmpty) {
          return _error('插件操作确认格式无效', 400);
        }
        if (saved?.value['phase'] != 'pending' ||
            saved?.value['approval_hash'] != approval['approval_hash']) {
          return _error('面板确认已变化，请从原操作重新确认', 409);
        }
      }
      final active = runtime;
      if (active is! GenkitXiaoqiAgentRuntime)
        return _error('当前运行时未提供插件面板执行入口', 503);
      final priorCalls = store.list(
        'private_mcp_app_calls/${device.tenant}/$taskId/$app/',
        limit: 257,
      );
      if (saved == null && priorCalls.length >= 256)
        return _error('此面板的请求预算已用完', 429);
      if (saved == null &&
          priorCalls.any(
            (row) =>
                const {'pending', 'unknown'}.contains(row.$2.value['phase']),
          )) {
        return _error('上次面板操作的结果尚未确认，请先核实原请求', 409);
      }
      if (saved == null)
        store.put(actionKey, {
          'phase': 'pending',
          'binding': binding,
          'call_id': call,
          'tool_name': tool,
          'arguments': arguments,
        }, null);
      cancellation = CancellationController();
      controllerKey = taskKey;
      _appControllers[taskKey] = (
        callId: '$app:$call',
        controller: cancellation,
      );
      final panelProcess = PublicAgentProcess(_uuid.v4());
      final result = await active.runMcpAppAction(
        tenantId: device.tenant,
        taskId: taskId,
        surface: surface,
        tool: tool,
        arguments: arguments,
        callId: call,
        approval: approval as Map<String, dynamic>?,
        cancellation: cancellation.token,
        onProcessEvent: (event) {
          final row = panelProcess.add(event);
          if (row != null) _appendEvent(taskKey, row);
        },
      );
      if (result.finishReason == AgentFinishReason.interrupted) {
        // The panel dispatcher issues exactly one bound call. Never pick the
        // first prompt from a transcript, or authorize a sibling by accident.
        final prompt = mcpAppApproval(
          result.messages,
          callId: call,
          tool: tool,
        );
        final current = store.get(actionKey)!;
        store.put(actionKey, {
          ...current.value,
          'approval_hash': prompt['approval_hash'],
        }, current.revision);
        return _json({'status': 'approval_required', 'approval': prompt});
      }
      final output = jsonDecode(result.text);
      if (output is! Map<String, dynamic> ||
          utf8.encode(result.text).length > 2 * 1024 * 1024)
        throw const FormatException('面板操作结果格式或大小无效');
      final response = {'status': 'completed', 'result': output};
      final unknown = const {
        'workspace_result_unknown',
        'external_result_unknown',
      }.contains(output['status']);
      if (unknown) response['status'] = 'pending';
      final current = store.get(actionKey)!;
      store.put(actionKey, {
        ...current.value,
        'phase': unknown ? 'unknown' : 'completed',
        'response': response,
      }, current.revision);
      cancellation.token.throwIfCancelled();
      surfaces.load(
        app,
        check: (record) => _checkMcpAppSource(device.tenant, record),
      );
      if (tool == (surface['tool'] as Map)['name'] &&
          output['status'] == 'completed') {
        surfaces.updateResult(
          app,
          output,
          check: (record) => _checkMcpAppSource(device.tenant, record),
        );
      }
      return _json(response);
    } on FormatException catch (error) {
      return _error(error.message, 400);
    } on RevisionConflict {
      return _error('面板操作状态已变化，请核实原结果', 409);
    } on Object {
      return _error(
        cancellation?.isCancelled == true
            ? '面板操作已取消；已完成结果会保留'
            : '面板来源或执行结果不可用；请核实原结果，不要重复提交',
        409,
      );
    } finally {
      if (controllerKey != null &&
          identical(_appControllers[controllerKey]?.controller, cancellation))
        _appControllers.remove(controllerKey);
    }
  }

  Future<Response> _cancelMcpApp(
    Request request,
    _Device device,
    String task,
    String app,
  ) async {
    try {
      final body = await _body(request, 2048);
      final key = 'task/${device.tenant}/${_safeId(task, '任务 ID')}';
      final active = _appControllers[key];
      if (active != null && active.callId == '$app:${body['call_id']}')
        active.controller.cancel('用户收起或取消插件面板操作');
      return _json({'ok': true});
    } on Object {
      return _error('面板取消请求无效', 400);
    }
  }

  void _recordTaskDelivery(String key) {
    try {
      _taskDelivery.recordCompletion(key);
    } on Object {
      // An unavailable cleanup index cannot invalidate a completed SDK turn.
      stderr.writeln('Could not schedule temporary task delivery cleanup');
    }
  }

  Future<Response> _taskDeliverySaved(
    Request request,
    _Device device,
    String id,
  ) async {
    if (device.betaAccount == null) return _error('任务不存在', 404);
    try {
      final key = 'task/${device.tenant}/${_safeId(id, '任务 ID')}';
      final body = await _body(request, 1024);
      final snapshot = _safeId(body['snapshot_id'], '快照 ID');
      if (store.get(key) == null) return _error('任务不存在', 404);
      if (!_taskDelivery.acknowledgePlainReply(key, snapshot)) {
        return _error('这个结果仍有资料需要保留', 409);
      }
      return Response(204);
    } on FormatException catch (error) {
      return _error(error.message, 400);
    } on Object {
      return _error('无法确认任务结果已保存', 503);
    }
  }

  bool _textContinuationSafe(_Device device, String key, Map task) {
    // Merely offering device tools can disable background work. For a manual
    // continuation also accept a recorded plain answer with no tool effects.
    final scope = task['turn_scope'];
    final readOnly =
        task['background_read_only'] == true ||
        (scope is Map &&
            scope['mode'] == 'answer' &&
            scope['image_limit'] == 0);
    if (task['remote_agent_turn'] != true ||
        !const {'paused', 'failed'}.contains(task['status']) ||
        task['_plain_text_input'] != true ||
        task['_requires_live_input'] == true ||
        task['device_id'] != device.value['device_id'] ||
        !_ownsObservation(device, task) ||
        _controllers.containsKey(key) ||
        _restarting.contains(key) ||
        task['interrupt_type'] != null ||
        task['image_pending'] == true ||
        !readOnly ||
        task['background_effectful'] == true ||
        (task['uncertain_network_scopes'] as Map? ?? const {}).isNotEmpty ||
        (task['artifacts'] as List? ?? const []).isNotEmpty ||
        (task['scope_operations'] as Map? ?? const {}).isNotEmpty ||
        (task['steering_instructions'] as List? ?? const []).isNotEmpty) {
      return false;
    }
    final snapshot = task['agent_snapshot_id'];
    final session = task['agent_session_id'];
    if (snapshot == null) return true;
    if (snapshot is! String ||
        session is! String ||
        _replayInput(key, task) != null)
      return false;
    return !CloudSessionStore(
      store,
    ).hasFinalTaskSnapshot(device.tenant, session, snapshot);
  }

  /// The active Genkit interrupt is the capability. No arbitrary prompt, URL,
  /// task switch or user-supplied template is accepted on this route.
  Future<Response> _inspectNoteProof(Request request,_Device device,String id)async{
    final account=device.annotationAccount;
    if(account==null)return _error('请先登录个人账号',403);
    final Object active=runtime;
    if(active is! NotePageInspector)return _error('暂不能复查图片',503);
    final cancellation=CancellationController();
    final key='task/${device.tenant}/$id';
    bool permitted(Map? task)=>task!=null&&task['remote_agent_turn']==true&&
      task['status']=='waiting_for_user'&&task['interrupt_type']==noteDeviceInterrupt&&
      task['cancel_requested']!=true&&task['background_read_only']!=true&&
      task['device_id']==device.value['device_id']&&_ownsObservation(device,task)&&
      _officialTools.enabled(noteEditorId)&&_officialTools.enabled(superNotesId)&&
      BuiltinSkillPreferences(store,device.tenant,account).enabled(superNotesId)&&
      _deviceForKey(device.key)?.annotationAccount==account;
    try{
      _safeId(id,'任务 ID');
      final initial=store.get(key)?.value;
      final snapshotId=initial?['agent_snapshot_id'];
      if(!permitted(initial)||snapshotId is! String)return _error('当前没有待复查的笔记',403);
      final data=await _body(request,3210000);
      final ref=data['ref'],png=data['png'];
      if(data.keys.any((k)=>!const {'ref','png','partial'}.contains(k))||
          ref is! String||ref.isEmpty||ref.length>200||png is! String||png.length>3200000||
          data.containsKey('partial')&&data['partial'] is! bool)return _error('页面格式无效',400);
      final snapshot=await CloudSessionStore(store).getSnapshot(snapshotId:snapshotId,
        context:{'tenant_id':device.tenant,'_annotation_account':account});
      final message=snapshot?.state?.messages?.lastOrNull;
      if(message==null||snapshot?.sessionId!=initial?['agent_session_id']){
        return _error('对话已变化',409);
      }
      final pending=pendingToolRequests(messageToolCalls(message))
        .where((p)=>p.toolRequest.ref==ref&&p.toolRequest.name==manageNotesTool);
      if(pending.length!=1)return _error('操作已变化',409);
      final interrupt=pending.single.metadata?['interrupt'];
      if(interrupt is! Map||interrupt['type']!=noteDeviceInterrupt||
          interrupt['note_proof']!=noteCanvasProtocol)return _error('未获准复查页面',403);
      final op=interrupt['operation'];
      if(op is! Map)return _error('笔记操作无效',400);
      final part=op['action']=='inspect_layout'?op['part']:null;
      if(!needsNoteProof(op)&&part is! String)return _error('无需复查这项操作',403);
      if(part!=null)checkNoteCanvas(op);
      NoteVisualReview.validatePage(base64Decode(png));
      final doc=store.get(key);
      if(doc==null||!permitted(doc.value)||doc.value['agent_snapshot_id']!=snapshotId||
          _noteReviewers.containsKey(key))return _error('页面已变化或正在复查',409);
      final proofId=ToolExecution.digest([snapshotId,ref]);
      final used=doc.value['_note_proof_id']==proofId?doc.value['_note_proof_count'] as int:0;
      if(used>=(part==null?2:1))return _error('本次页面检查已结束',429);
      store.put(key,{...doc.value,'_note_proof_id':proofId,'_note_proof_count':used+1},doc.revision);
      _noteReviewers[key]=cancellation;
      final circle=(op['blocks'] as List? ?? const []).whereType<Map>()
        .where((b)=>b['figure']=='lily').map((b)=>b['circle']).whereType<String>().firstOrNull;
      final result=await active.inspectNotePage(tenantId:device.tenant,taskId:id,png:png,
        cancellation:cancellation.token,template:NoteTemplate.parse(op['note_template']),
        circle:circle,part:part as String?,partial:data['partial']==true)
        .timeout(const Duration(seconds:18),onTimeout:(){
          cancellation.cancel('笔记复查超时');return NoteVisualReview.unavailable;
        });
      final current=store.get(key)?.value;
      if(!permitted(current)||current?['agent_snapshot_id']!=snapshotId)return _error('操作已结束',409);
      return _json(result);
    }on FormatException{return _error('笔记页面无效',400);}
    on RevisionConflict{return _error('操作已变化',409);}
    on Object{return _error('图片复查未完成',503);}
    finally{
      if(identical(_noteReviewers[key],cancellation))_noteReviewers.remove(key);
    }
  }

  Future<Response> _getTask(_Device device, String id) async {
    try {
      final taskId = _safeId(id, '任务 ID');
      final key = 'task/${device.tenant}/$taskId';
      final doc = _recoverInterruptedRemoteAgentTask(key);
      if (doc == null) return _error('任务不存在', 404);
      final value = doc.value;
      final resultExpired = _taskDelivery.isExpired(value);
      final files = Map<String, dynamic>.from(
        value['draft_files'] as Map? ?? const {},
      );
      final encoded = {
        for (final entry in files.entries)
          entry.key: base64Encode(utf8.encode(entry.value.toString())),
      };
      return _json({
        'task_id': taskId,
        if (_ownsObservation(device, value) && value['observability'] is Map)
          'observability': value['observability'],
        'status': _publicTaskStatus(value['status']),
        'remote_agent_turn': value['remote_agent_turn'] == true,
        if (_textContinuationSafe(device, key, value))
          'text_continuation_safe': true,
        if (value['inline_questions'] is List)
          'inline_questions': value['inline_questions'],
        if (value['image_offset'] case final int offset) ...{
          'image_offset': offset,
          'image_pending':
              value['image_pending'] == true &&
              const {'running', 'pausing'}.contains(value['status']),
        },
        if (value['remote_agent_turn'] == true)
          'steering_receipts': _steeringReceipts(
            value,
            device.value['device_id'],
          ),
        if (const {'paused', 'pausing'}.contains(value['status']) &&
            value['pause_reason'] != null)
          'pause_reason': value['pause_reason'],
        'attempt': value['attempt'] ?? 1,
        'agent_snapshot_id': value['agent_snapshot_id'],
        if (_capabilityInterrupts.contains(value['interrupt_type']))
          'interrupt_type': value['interrupt_type'],
        if (value['device_id'] == device.value['device_id'])
          'book_search_reference': value['book_search_reference'],
        'error': value['error'],
        'error_code': value['error_code'],
        'error_details': value['error_details'],
        if (value['annotation_account'] != null)
          'annotation_retry_safe':
              (value['scope_operations'] as Map? ?? const {}).values
                  .whereType<Map>()
                  .every(
                    (operation) =>
                        operation['effect'] == 'read' ||
                        operation['status'] == 'not_submitted',
                  ),
        'partial_reason': value['partial_reason'],
        'image_failure': value['image_failure'],
        'problem_attempt_limit': value['problem_attempt_limit'],
        'result': resultExpired ? null : value['result'],
        if (resultExpired) 'result_expired': true,
        if (AgentSkillAuthoring(store).receiptForTask(device.tenant, taskId)
            case final receipt?)
          'created_skill': receipt,
        if (value['reading_evidence'] is List)
          'reading_evidence': readingBookEvidence({
            'matches': value['reading_evidence'],
          }),
        if (value['material_evidence'] case final List references)
          'material_evidence': references,
        'learning_notes': value['status'] == 'completed'
            ? value['learning_notes'] ?? const []
            : const [],
        'draft': files['SKILL.md'],
        'files': encoded,
        'artifacts': _publicTaskArtifacts(value['artifacts'], taskId),
        'requested_network_domains': value['requested_network_domains'] ?? [],
        'network_purpose': value['network_purpose'],
        'network_details': value['network_details'],
        'network_approval_hash': value['requested_network_action_hash'],
        'cloud_revision': doc.revision,
      });
    } on FormatException catch (error) {
      return _error(error.message, 400);
    } on Object {
      return _error('读取任务失败', 503);
    }
  }

  Future<Response> _getEvents(
    Request request,
    _Device device,
    String id,
  ) async {
    try {
      final taskId = _safeId(id, '任务 ID');
      final after =
          int.tryParse(request.url.queryParameters['after'] ?? '-1') ?? -1;
      final doc = _recoverInterruptedRemoteAgentTask(
        'task/${device.tenant}/$taskId',
      );
      if (doc == null) return _error('任务不存在', 404);
      if (_taskDelivery.isExpired(doc.value)) {
        return _error('这次任务的临时回复已清理', 410);
      }
      final events = (doc.value['events'] as List? ?? const [])
          .whereType<Map>()
          .map((item) => Map<String, dynamic>.from(item))
          .where((item) => (item['seq'] as num? ?? 0) > after)
          .where((item) => !isPrivateProcessRow(item))
          .map((item) => _publicEvent(item, taskId))
          .toList();
      return _json({
        'events': events,
        'status': _publicTaskStatus(doc.value['status']),
        'web_sources': [
          for (final source
              in (doc.value['web_sources'] as List? ?? const [])
                  .whereType<Map>())
            if (source['title'] is String && source['url'] is String)
              Map<String, Object?>.from(source),
        ],
        'sandbox_cleanup_pending': false,
      });
    } on FormatException catch (error) {
      return _error(error.message, 400);
    } on Object {
      return _error('读取任务事件失败', 503);
    }
  }

  Future<Response> _cancelTask(
    Request request,
    _Device device,
    String id,
  ) async {
    try {
      final key = 'task/${device.tenant}/${_safeId(id, '任务 ID')}';
      final current = store.get(key);
      if (current == null) return _error('任务不存在', 404);
      final remoteAgentTurn = current.value['remote_agent_turn'] == true;
      // Older clients use a second cancel to discard the checkpoint. A new
      // pause is scoped to the active attempt and may be delivered twice.
      final query = request.url.queryParameters;
      final snapshot = query['snapshot_id'];
      if (query['pause_only'] == 'true' &&
          (!const {'running', 'queued'}.contains(current.value['status']) ||
              (snapshot != null &&
                  snapshot != current.value['agent_snapshot_id']))) {
        return _json({
          'ok': true,
          'cancel_requested': current.value['cancel_requested'] == true,
          'status': _publicTaskStatus(current.value['status']),
        });
      }
      if (const {
        'queued',
        'running',
        'pausing',
        'awaiting_network_permission',
        'waiting_for_user',
        'paused',
      }.contains(current.value['status'])) {
        final canCancelImmediately = const {
          'waiting_for_user',
          'awaiting_network_permission',
          'paused',
        }.contains(current.value['status']);
        _noteReviewers[key]?.cancel('笔记操作已停止');
        final nextStatus =
            remoteAgentTurn &&
                current.value['status'] != 'pausing' &&
                !canCancelImmediately
            ? 'pausing'
            : canCancelImmediately
            ? 'cancelled'
            : current.value['status'];
        _mutateTask(
          key,
          (value) => {
            ...value,
            'cancel_requested': nextStatus == 'pausing',
            if (nextStatus == 'pausing' && value['status'] != 'pausing')
              'pause_reason': 'user_paused',
            'status': remoteAgentTurn ? nextStatus : 'cancelled',
            'updated_at': _now(),
          },
        );
        if (nextStatus == 'pausing') {
          _controllers[key]?.cancel('用户暂停当前工作');
        }
        _appendEvent(key, {
          'type': 'status',
          'status': remoteAgentTurn ? nextStatus : 'cancelled',
        });
      }
      return _json({
        'ok': true,
        'cancel_requested': true,
        'status': _publicTaskStatus(store.get(key)?.value['status']),
      });
    } on Object {
      return _error('取消任务失败', 503);
    }
  }

  Future<Response> _authorizeNetwork(
    Request request,
    _Device device,
    String id,
  ) async {
    try {
      final body = await _body(request, 2048);
      final domains = body['domains'];
      final approvalHash = body['approval_hash'];
      if (approvalHash is! String ||
          !RegExp(r'^[a-f0-9]{64}$').hasMatch(approvalHash)) {
        return _error('需要本次联网操作的确认标识', 400);
      }
      if (domains is! List || domains.isEmpty)
        return _error('需要明确授权至少一个域名', 400);
      final requested =
          domains
              .map(
                (item) => item.toString().trim().toLowerCase().replaceFirst(
                  RegExp(r'\.$'),
                  '',
                ),
              )
              .toSet()
              .toList()
            ..sort();
      final domainPattern = RegExp(
        r'^(?=.{1,253}$)(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,63}$',
      );
      if (requested.any((domain) => !domainPattern.hasMatch(domain)))
        return _error('域名格式无效', 400);
      final key = 'task/${device.tenant}/${_safeId(id, '任务 ID')}';
      final doc = store.get(key);
      if (doc == null) return _error('任务不存在', 404);
      if (doc.value['status'] != 'awaiting_network_permission')
        return _error('任务当前没有待确认的联网请求', 409);
      if (doc.value['requested_network_action_hash'] != approvalHash) {
        return _error('联网操作已变更，请查看当前确认请求', 409);
      }
      final scopeHash = doc.value['requested_network_scope_hash'];
      if ((doc.value['tool_authorization_denials'] as Map?)?[scopeHash] ==
          true) {
        return _error('本任务已拒绝联网，请更新任务后重新确认', 409);
      }
      final asked =
          (doc.value['requested_network_domains'] as List? ?? const [])
              .map((item) => item.toString())
              .toSet();
      if (requested.length != asked.length ||
          !requested.toSet().containsAll(asked))
        return _error('只能授权本次任务已说明的域名', 400);
      final inputKey = doc.value['input_object_key']?.toString();
      if (inputKey == null || inputKey.isEmpty) {
        return _error('任务输入已过期', 410);
      }
      final savedInput =
          jsonDecode(utf8.decode(store.getImmutable(inputKey)['input.json']!))
              as Map<String, dynamic>;
      _mutateTask(key, (value) {
        if (value['status'] != 'awaiting_network_permission' ||
            value['requested_network_action_hash'] != approvalHash ||
            (value['tool_authorization_denials'] as Map?)?[scopeHash] == true) {
          throw StateError('联网确认已失效');
        }
        final decisions = value['tool_authorizations'] as Map? ?? const {};
        if (!decisions.containsKey(approvalHash) &&
            decisions.length >= const ExecutionLimits().toolOperations) {
          throw ExecutionBudgetExceeded('本任务的操作确认数量已达到上限');
        }
        return {
          ...value,
          'tool_authorizations': {
            ...?(value['tool_authorizations'] as Map?),
            approvalHash: true,
          },
          'requested_network_domains': [],
          'requested_network_action_hash': null,
          'requested_network_scope_hash': null,
          'status': 'queued',
          'attempt': (value['attempt'] as num? ?? 1).toInt() + 1,
          'updated_at': _now(),
        };
      });
      unawaited(_runTask(device.tenant, id, savedInput));
      return _json({'ok': true, 'status': 'queued'});
    } on FormatException catch (error) {
      return _error(error.message, 400);
    } on ExecutionBudgetExceeded catch (error) {
      return _error(error.message.toString(), 429);
    } on StateError {
      return _error('联网确认已失效，请刷新任务状态', 409);
    } on Object {
      return _error('授权联网失败', 503);
    }
  }

  Future<Response> _sendAgentTaskInstruction(
    Request request,
    _Device device,
    String id,
  ) async {
    try {
      // Allow the existing 4,000 character limit even for JSON-escaped CJK.
      final body = await _body(request, 24 * 1024);
      final taskId = _safeId(id, '任务 ID');
      final messageId = _safeId(body['message_id'], '消息 ID');
      final sequence = body['sequence'] is num
          ? (body['sequence'] as num).toInt()
          : 0;
      final content = body['content'] as String? ?? '';
      final preference = body['intent_mode'] == 'question_answer';
      if (sequence < 1 || content.trim().isEmpty || content.length > 4000) {
        return _error('补充指令无效或超过 4000 字', 400);
      }
      final key = 'task/${device.tenant}/$taskId';
      final current = store.get(key);
      if (current == null || current.value['remote_agent_turn'] != true) {
        return _error('Agent 任务不存在', 404);
      }
      final instructions =
          (current.value['steering_instructions'] as List? ?? const [])
              .whereType<Map>()
              .map((item) => Map<String, dynamic>.from(item))
              .toList();
      final duplicate = instructions
          .where((item) => item['message_id'] == messageId)
          .firstOrNull;
      if (duplicate != null) {
        if (duplicate['content'] != content ||
            (duplicate['intent_mode'] == 'question_answer') != preference ||
            duplicate['sequence'] != sequence) {
          return _error(
            '消息 ID 已用于其他补充指令',
            409,
            code: 'steering_message_conflict',
          );
        }
        return _json({
          'ok': true,
          'status': duplicate['status'] ?? 'received',
          'sequence': sequence,
          'duplicate': true,
        });
      }
      if (current.value['steering_closed'] == true ||
          !const {'queued', 'running'}.contains(current.value['status'])) {
        return _error('任务已结束；请将补充内容作为下一条消息发送', 409, code: 'task_finished');
      }
      final latestSequence = instructions.fold<int>(
        0,
        (latest, item) => max(
          latest,
          item['sequence'] is num ? (item['sequence'] as num).toInt() : 0,
        ),
      );
      if (sequence != latestSequence + 1) {
        return _error('补充指令顺序已变化，请重试', 409, code: 'steering_sequence_conflict');
      }
      final instruction = <String, dynamic>{
        if (preference) 'intent_mode': 'question_answer',
        'device_id': device.value['device_id'],
        'message_id': messageId,
        'sequence': sequence,
        'content': content,
        'status': 'received',
        'created_at': _now(),
      };
      _mutateTask(
        key,
        (value) => {
          ...value,
          'steering_instructions': [...instructions, instruction],
          'updated_at': _now(),
        },
      );
      if (_controllers.containsKey(key)) _liveSteeringSequences[key] = sequence;
      _appendEvent(key, {
        'type': 'steering_received',
        'message_id': messageId,
        'sequence': sequence,
      });
      return _json({'ok': true, 'status': 'received', 'sequence': sequence});
    } on FormatException catch (error) {
      return _error(error.message, 400);
    } on Object {
      return _error('发送补充指令失败', 503);
    }
  }

  static List<Map<String, Object?>> _steeringReceipts(
    Map task,
    Object? deviceId,
  ) => [
    for (final item
        in (task['steering_instructions'] as List? ?? const [])
            .whereType<Map>())
      {
        'message_id': item['message_id'],
        'sequence': item['sequence'],
        'status': item['status'],
        if (item['intent_mode'] == 'question_answer')
          'intent_mode': 'question_answer',
        if (item['answer_offset'] case final int offset) ...{
          'answer_offset': offset,
          'answered':
              item['status'] == 'applied' &&
              const {
                'completed',
                'partially_completed',
              }.contains(task['status']) &&
              (task['result']?.toString().length ?? 0) > offset,
        },
        if (deviceId != null &&
            (item['device_id'] ?? task['device_id']) == deviceId)
          'content': item['content'],
      },
  ];

  Future<Response> _resumeTask(_Device device, String id) async {
    try {
      final taskId = _safeId(id, '任务 ID');
      final key = 'task/${device.tenant}/$taskId';
      final task = _recoverInterruptedRemoteAgentTask(key);
      if (task == null) return _error('任务不存在', 404);
      if (!const {
        'failed',
        'paused',
        'awaiting_network_permission',
      }.contains(task.value['status']))
        return _error('任务当前无法恢复', 409);
      final inputKey = task.value['input_object_key']?.toString();
      if (inputKey == null) return _error('任务输入已过期', 410);
      final requestMap =
          jsonDecode(utf8.decode(store.getImmutable(inputKey)['input.json']!))
              as Map<String, dynamic>;
      _mutateTask(
        key,
        (value) => {
          ...value,
          'status': 'queued',
          'cancel_requested': false,
          'lease_required': false,
          'last_client_heartbeat_at': null,
          'pause_reason': null,
          'steering_closed': false,
          'lease_expired_at': null,
          'attempt': (value['attempt'] as num? ?? 1).toInt() + 1,
          'updated_at': _now(),
        },
      );
      unawaited(_runTask(device.tenant, taskId, requestMap));
      return _json({'ok': true, 'status': 'queued'});
    } on Object {
      return _error('恢复任务失败', 503);
    }
  }

  Future<Response> _heartbeatTask(
    _Device device,
    String id, {
    bool background = false,
  }) async {
    try {
      final key = 'task/${device.tenant}/${_safeId(id, '任务 ID')}';
      final task = store.get(key);
      if (task == null) return _error('任务不存在', 404);
      if (task.value['_recovery_device'] != null &&
          (!_ownsObservation(device, task.value) ||
              (task.value['_recovery_device_id'] ?? task.value['device_id']) !=
                  device.value['device_id']))
        return _error('任务不存在', 404);
      final status = task.value['status']?.toString();
      if (!const {'queued', 'running', 'pausing'}.contains(status)) {
        _leasedTaskKeys.remove(key);
        return _json({'ok': true, 'status': _publicTaskStatus(status)});
      }
      _leasedTaskKeys.add(key);
      if (background && task.value['remote_agent_turn'] == true) {
        if (!canContinueAgentRead(task.value) ||
            _recoveryDevice(task.value) == null) {
          _pauseForForeground(key, 'foreground_required');
          return _json({
            'ok': true,
            'status': _publicTaskStatus(store.get(key)?.value['status']),
          });
        }
        _mutateTask(key, (v) => {...v, 'background_running': true});
      }
      final updated = _mutateTask(
        key,
        (value) => {
          ...value,
          'lease_required': true,
          'last_client_heartbeat_at': _now(),
        },
      );
      return _json({
        'ok': true,
        'status': _publicTaskStatus(updated?.value['status']),
      });
    } on FormatException catch (error) {
      return _error(error.message, 400);
    } on Object {
      return _error('任务连接状态更新失败', 503);
    }
  }

  Future<Response> _downloadArtifact(
    _Device device,
    String taskId,
    String artifactId,
  ) async {
    try {
      final safeTask = _safeId(taskId, '任务 ID');
      final safeArtifact = _safeId(artifactId, '产物 ID');
      final doc = store.get('task/${device.tenant}/$safeTask');
      if (doc == null ||
          !ownsTaskFiles(
            doc.value,
            device.annotationAccount,
            device.value['device_id'],
          )) {
        return _error('任务不存在', 404);
      }
      final artifact = (doc.value['artifacts'] as List? ?? const [])
          .whereType<Map>()
          .cast<Map<String, dynamic>>()
          .where((item) => item['id'] == safeArtifact)
          .firstOrNull;
      if (artifact == null) return _error('产物不存在', 404);
      final bytes = store.getObject(artifact['object_key'].toString());
      final name = artifact['name']?.toString() ?? 'artifact';
      final fallbackName = name.replaceAll(RegExp(r'[^A-Za-z0-9 ._-]'), '_');
      // RFC 8187 uses percent-encoded UTF-8, including spaces.
      final encodedName = Uri.encodeQueryComponent(name).replaceAll('+', '%20');
      return Response.ok(
        bytes,
        headers: {
          HttpHeaders.contentTypeHeader:
              artifact['media_type'] ?? 'application/octet-stream',
          HttpHeaders.contentLengthHeader: '${bytes.length}',
          'content-disposition':
              'attachment; filename="$fallbackName"; filename*=UTF-8\'\'$encodedName',
          'Cache-Control': 'private, no-store',
        },
      );
    } on Object {
      return _error('下载产物失败', 404);
    }
  }

  Future<Response> _annotationAuthenticated(
    Request request,
    Future<Response> Function(String) action,
  ) => _authenticated(request, (device) async {
    final account = device.annotationAccount;
    if (account == null) {
      return _error('请先登录个人账号', 403);
    }
    if (request.headers['x-xiaoqi-annotation-scope'] != account) {
      return _error('私密注释账号已变更', 403);
    }
    return action(account);
  });

  Future<Response> _authenticated(
    Request request,
    Future<Response> Function(_Device) action,
  ) async {
    if (request.headers['x-xiaoqi-contract'] != apiContractVersion) {
      return _error(
        contractMismatch(request.headers['x-xiaoqi-contract']),
        426,
      );
    }
    final device = _resolveDevice(
      request.headers[HttpHeaders.authorizationHeader],
    );
    if (device == null) return _error('登录状态已失效，请重新登录', 401);
    final route = request.url.pathSegments;
    if (route.length >= 4 &&
        route[0] == 'v1' &&
        route[1] == 'agent' &&
        route[2] == 'tasks') {
      final task = store.get('task/${device.tenant}/${route[3]}')?.value;
      if (task != null && !_canAccessTask(device, task)) {
        return _error('任务不存在', 404);
      }
    }
    return action(device);
  }

  _Device? _resolveDevice(String? header) {
    if (header == null || !header.startsWith('Bearer ')) return null;
    final token = header.substring(7).trim();
    if (token.isEmpty || token.length > 512) return null;
    final digest = sha256.convert(utf8.encode(token)).toString();
    return _deviceForKey(BetaAuth.sessionKeyForDigest(digest)) ??
        _deviceForKey('device/$digest');
  }

  _Device? _deviceForKey(String key) {
    final record = store.get(key)?.value;
    if (record == null || record['revoked_at'] != null) return null;
    if (record['tenant_id'] is! String ||
        (record['tenant_id'] as String).isEmpty) {
      return null;
    }
    if (record['auth_method'] == 'beta') {
      final account = _betaAuth.accountForDevice(record);
      return account == null
          ? null
          : _Device(key, record, betaAccount: account);
    }
    if (!key.startsWith('device/')) return null;
    return _Device(key, record);
  }

  Future<Response> _setOfficialTool(Request request, _Device device) async {
    if (device.betaAccount?['role'] != 'owner') {
      return _error('仅管理账号可更改官方工具', 403);
    }
    try {
      final body = await _body(request, 1024);
      final id = body['id'];
      final enabled = body['enabled'];
      final revision = body['revision'];
      if (body.length != 3 ||
          id is! String ||
          enabled is! bool ||
          revision is! int) {
        return _error('官方工具设置无效', 400);
      }
      if (_deviceForKey(device.key)?.betaAccount?['role'] != 'owner') {
        return _error('管理权限已失效', 403);
      }
      _officialTools.setEnabled(id, enabled, revision);
      if (id == onlineBookSearchId && !enabled) _bookSearch.searches.stopAll();
      return _builtinSettingsResponse(device);
    } on RevisionConflict {
      return _error('工具状态已变化，请刷新后重试', 409);
    } on FormatException catch (error) {
      return _error(error.message, 400);
    }
  }

  Response _builtinSettingsResponse(_Device device) {
    final account = device.annotationAccount!;
    return _json({
      'settings': BuiltinSkillPreferences(store, device.tenant, account).read(),
      'menu_overrides': ToolMenuPreferences(
        store,
        device.tenant,
        account,
      ).overrides,
      ..._officialTools.read(),
    });
  }

  Future<Response> _builtinSkillSettings(
    Request request,
    _Device device,
  ) async {
    final account = device.annotationAccount;
    if (account == null) return _error('请先登录个人账号', 403);
    final settings = BuiltinSkillPreferences(store, device.tenant, account);
    final menu = ToolMenuPreferences(store, device.tenant, account);
    try {
      if (request.method == 'PUT') {
        final body = await _body(request, 1024);
        if (body.containsKey('menu_item') || body.containsKey('visible')) {
          final item = body['menu_item'];
          final visible = body['visible'];
          if (body.length != 2 || item is! String || visible is! bool) {
            throw const FormatException('工具显示设置无效');
          }
          if (visible &&
              item.startsWith('builtin:') &&
              officialToolDefaults.containsKey(item.substring(8)) &&
              !_officialTools.enabled(item.substring(8))) {
            return _error('该工具已停用', 403);
          }
          menu.setVisible(item, visible);
        } else {
          // Older clients still send runtime enablement changes.
          final id = body['id'];
          final enabled = body['enabled'];
          if (id is! String || enabled is! bool) {
            throw const FormatException('缺少内置技能标识或状态');
          }
          if (officialToolDefaults.containsKey(id) &&
              !_officialTools.enabled(id)) {
            return _error('该工具已停用', 403);
          }
          settings.setEnabled(id, enabled);
        }
      }
      return _builtinSettingsResponse(device);
    } on FormatException catch (error) {
      return _error(error.message, 400);
    } on RevisionConflict {
      return _error('内置技能设置已更新，请重试', 409);
    }
  }

  Future<Response> _bookSearchCall(
    _Device device,
    Future<Map<String, dynamic>> Function() action, {
    bool requireEnabled = true,
  }) async {
    if (!_bookSearch.available) return _error('网上找书已停用', 403);
    if (requireEnabled && !_bookSearch.enabled(device.key)) {
      return _error('网上找书已关闭', 403);
    }
    try {
      return _json(await action());
    } on BookSearchException catch (error) {
      return _error(error.message, error.statusCode);
    } on FormatException catch (error) {
      return _error(error.message, 400);
    }
  }

  static const _sharePrivacyHeaders = {
    'cache-control': 'no-store',
    'referrer-policy': 'no-referrer',
    'x-robots-tag': 'noindex, nofollow',
  };

  Future<Response> _createCapabilityShare(
    Request request,
    _Device device,
  ) async {
    try {
      final body = await _body(request, 4096);
      final id = CapabilityShares(store).create(
        device.tenant,
        body['kind']?.toString() ?? '',
        body['id']?.toString() ?? '',
        'cs-${_token().substring(0, 32)}',
      );
      return _json({'id': id}, 201).change(headers: _sharePrivacyHeaders);
    } on FormatException catch (error) {
      return _error(error.message, 400);
    } on Object {
      return _error('暂时无法生成分享链接，请稍后重试', 503);
    }
  }

  Response _readCapabilityShare(Request request, String id) {
    final snapshot = CapabilityShares(store).read(id);
    final response = snapshot == null
        ? _error('该分享已不可用', 404)
        : _json(snapshot);
    return response.change(headers: _sharePrivacyHeaders);
  }

  Future<Response> _createDraftCapabilityShare(
    Request request,
    _Device device,
  ) async {
    try {
      final body = await _body(request, 4 * 1024 * 1024);
      final id = CapabilityShares(
        store,
      ).createDraft(device.tenant, body, 'cs-${_token().substring(0, 32)}');
      return _json({'id': id}, 201).change(headers: _sharePrivacyHeaders);
    } on RevisionConflict {
      return _error('云端草稿已变化，请刷新后再复制链接', 409);
    } on FormatException catch (error) {
      return _error(error.message, 400);
    } on Object {
      return _error('暂时无法生成草稿分享链接，请稍后重试', 503);
    }
  }

  Response _readSharedMarketCapability(
    Request request,
    String kind,
    String id,
  ) {
    if (!CapabilityShares.validLink('market', kind, id)) {
      return _error('该条目已不可用', 404);
    }
    if (kind == 'mcp') {
      final entry = McpConnectionService(store)
          .catalog()
          .where((item) => item.id == id && item.status == 'verified')
          .firstOrNull;
      return entry == null ? _error('该条目已不可用', 404) : _json(entry.toPublic());
    }
    final market = SkillMarket(store);
    final publication = market.curatedPublication(id);
    if (publication == null ||
        (publication.value['record'] as Map)['kind'] != kind) {
      return _error('该条目已不可用', 404);
    }
    return _json(market.listing(publication, '', detail: true));
  }

  Response _installedCapabilityDocuments(
    Request request,
    _Device device,
    String id,
  ) {
    try {
      final safeId = _safeId(id, '能力 ID');
      final rawVersion = request.url.queryParameters['version_id'];
      final version = rawVersion == null ? null : _safeId(rawVersion, '版本 ID');
      final saved = store.get('cap/${device.tenant}/$safeId');
      if (saved == null || saved.value['deleted_at'] != null) {
        return _error('能力内容已不可用', 404);
      }
      final documents = capabilitySkillDocuments(
        store,
        saved.value,
        versionId: version,
        installedDirectory: request.url.queryParameters['directory']=='1',
        reference: request.url.queryParameters['reference'],
      );
      return documents.isEmpty
          ? _error('此版本没有可查看的技能源码', 404)
          : _json(documents);
    } on FormatException catch (error) {
      return _error(error.message, 400);
    } on FileSystemException {
      return _error('技能源码文件已不可用', 404);
    }
  }

  Response _capabilityShareLanding(
    Request request,
    String scope,
    String kind,
    String id,
  ) {
    final valid =
        CapabilityShares.validLink(scope, kind, id) &&
        (scope != 'personal' ||
            CapabilityShares(store).read(id)?['kind'] == kind);
    final deepLink = Uri(
      scheme: 'xiaoqi',
      host: 'capability',
      pathSegments: [scope, kind, id],
    );
    final content = valid
        ? '<p>在 π 中查看这项能力。</p><a href="$deepLink">打开 π</a>'
        : '<p>该分享已不可用。</p>';
    return Response(
      valid ? 200 : 404,
      body:
          '<!doctype html><html lang="zh-CN"><meta charset="utf-8">'
          '<meta name="viewport" content="width=device-width, initial-scale=1">'
          '<title>π 分享</title><main>$content</main></html>',
      headers: {
        ..._sharePrivacyHeaders,
        'content-type': 'text/html; charset=utf-8',
        'content-security-policy': "default-src 'none'; frame-ancestors 'none'",
      },
    );
  }

  Future<Response> _createChatShare(Request request, _Device device) async {
    try {
      final body = await _body(request, 512 * 1024);
      final conversationId = body['conversation_id']?.toString().trim() ?? '';
      final rawRounds = body['rounds'];
      final legacyQuestion = body['question']?.toString().trim() ?? '';
      final legacyAnswer = body['answer']?.toString().trim() ?? '';
      final rounds = <Map<String, dynamic>>[];
      final inputRounds = rawRounds is List
          ? rawRounds
          : legacyQuestion.isNotEmpty && legacyAnswer.isNotEmpty
          ? [
              {
                'question': legacyQuestion,
                'answer': legacyAnswer,
                'sources': body['sources'],
              },
            ]
          : const [];
      if (inputRounds.length > 50) {
        return _error('一次最多分享 50 组问答', 400);
      }
      for (final raw in inputRounds.take(50)) {
        if (raw is! Map) continue;
        final question = raw['question']?.toString().trim() ?? '';
        final answer = raw['answer']?.toString().trim() ?? '';
        if (question.isEmpty || answer.isEmpty) continue;
        if (question.length > 12000 || answer.length > 60000) {
          return _error('分享内容过长，请减少选中的内容', 400);
        }
        rounds.add({
          'question': question,
          'answer': answer,
          'sources': _chatShareSources(raw['sources']),
        });
      }
      if (rounds.isEmpty) {
        return _error('请选择一组完整问答', 400);
      }
      final id = 's-${_token().substring(0, 22)}';
      final now = _now();
      store.put('chat-share/$id', {
        'id': id,
        'tenant_id': device.tenant,
        if (conversationId.isNotEmpty) 'conversation_id': conversationId,
        'rounds': rounds,
        'created_at': now,
        'revoked_at': null,
      }, null);
      final publicUrl = _publicChatShareUrl(request, id);
      return _json({'id': id, 'url': publicUrl, 'created_at': now}, 201);
    } on FormatException catch (error) {
      return _error(error.message, 400);
    } on Object {
      return _error('创建分享链接失败', 503);
    }
  }

  List<Map<String, String>> _chatShareSources(Object? rawSources) {
    final sources = <Map<String, String>>[];
    for (final raw in (rawSources is List ? rawSources : const []).take(50)) {
      if (raw is! Map) continue;
      final url = Uri.tryParse(raw['url']?.toString().trim() ?? '');
      if (url == null ||
          !const {'http', 'https'}.contains(url.scheme.toLowerCase()) ||
          url.host.isEmpty)
        continue;
      final rawTitle = raw['title']?.toString().trim() ?? url.host;
      sources.add({
        'title': rawTitle.substring(0, min(300, rawTitle.length)),
        'url': url.toString(),
      });
    }
    return sources;
  }

  String _publicChatShareUrl(Request request, String id) {
    final configuredBase =
        Platform.environment['XIAOQI_PUBLIC_BASE_URL']?.trim() ?? '';
    if (configuredBase.isNotEmpty) {
      return '${configuredBase.replaceFirst(RegExp(r'/$'), '')}/s/$id';
    }
    final publicHost = Platform.environment['XIAOQI_PUBLIC_HOST']?.trim() ?? '';
    if (publicHost.isNotEmpty) return 'https://$publicHost/s/$id';
    return request.requestedUri.resolve('/s/$id').toString();
  }

  Future<Response> _listChatShares(Request request, _Device device) async {
    final items =
        store
            .list('chat-share/', limit: 1000)
            .map((row) => row.$2.value)
            .where(
              (value) =>
                  value['tenant_id'] == device.tenant &&
                  value['revoked_at'] == null,
            )
            .map(
              (value) => {
                'id': value['id'],
                'conversation_id': value['conversation_id'],
                'created_at': value['created_at'],
                'url': _publicChatShareUrl(request, value['id'].toString()),
              },
            )
            .toList(growable: false)
          ..sort(
            (a, b) => '${b['created_at']}'.compareTo('${a['created_at']}'),
          );
    return _json({'items': items});
  }

  Future<Response> _revokeConversationShares(
    Request request,
    _Device device,
  ) async {
    try {
      final conversationId =
          request.url.queryParameters['conversation_id']?.trim() ?? '';
      if (conversationId.isEmpty) return _error('需要会话 ID', 400);
      var count = 0;
      for (final (key, document) in store.list('chat-share/', limit: 1000)) {
        final value = document.value;
        if (value['tenant_id'] != device.tenant ||
            value['conversation_id'] != conversationId ||
            value['revoked_at'] != null)
          continue;
        store.put(key, {...value, 'revoked_at': _now()}, document.revision);
        count++;
      }
      return _json({'ok': true, 'revoked': count});
    } on RevisionConflict {
      return _error('分享状态已变化，请重试', 409);
    }
  }

  Future<Response> _revokeChatShare(_Device device, String rawId) async {
    try {
      final id = _safeId(rawId, '分享 ID');
      final key = 'chat-share/$id';
      final record = store.get(key);
      if (record == null || record.value['tenant_id'] != device.tenant) {
        return _error('分享链接不存在', 404);
      }
      if (record.value['revoked_at'] == null) {
        store.put(key, {
          ...record.value,
          'revoked_at': _now(),
        }, record.revision);
      }
      return _json({'ok': true});
    } on FormatException catch (error) {
      return _error(error.message, 400);
    } on RevisionConflict {
      return _error('分享状态已变化，请重试', 409);
    }
  }

  Future<Response> _associateChatShare(
    Request request,
    _Device device,
    String rawId,
  ) async {
    try {
      final id = _safeId(rawId, '分享 ID');
      final body = await _body(request, 2048);
      final conversationId = body['conversation_id']?.toString().trim() ?? '';
      if (conversationId.isEmpty) return _error('需要会话 ID', 400);
      final key = 'chat-share/$id';
      final record = store.get(key);
      if (record == null || record.value['tenant_id'] != device.tenant) {
        return _error('分享链接不存在', 404);
      }
      final existing = record.value['conversation_id']?.toString();
      if (existing != null &&
          existing.isNotEmpty &&
          existing != conversationId) {
        return _error('分享链接已关联其他会话', 409);
      }
      store.put(key, {
        ...record.value,
        'conversation_id': conversationId,
      }, record.revision);
      return _json({'ok': true});
    } on FormatException catch (error) {
      return _error(error.message, 400);
    } on RevisionConflict {
      return _error('分享状态已变化，请重试', 409);
    }
  }

  Future<Response> _publicChatShare(Request request, String rawId) async {
    try {
      final id = _safeId(rawId, '分享 ID');
      final record = store.get('chat-share/$id');
      if (record == null || record.value['revoked_at'] != null) {
        return Response.notFound('分享链接不存在或已撤销');
      }
      final value = record.value;
      final rounds = value['rounds'] is List
          ? (value['rounds'] as List).whereType<Map>().toList(growable: false)
          : <Map>[
              {
                'question': value['question'],
                'answer': value['answer'],
                'sources': value['sources'],
              },
            ];
      return Response.ok(
        renderChatSharePage(rounds),
        headers: const {
          'content-type': 'text/html; charset=utf-8',
          'cache-control': 'no-store',
          'x-content-type-options': 'nosniff',
          'content-security-policy':
              "default-src 'none'; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'",
          'referrer-policy': 'no-referrer',
        },
      );
    } on FormatException {
      return Response.notFound('分享链接不存在或已撤销');
    }
  }

  Map<String, dynamic> _normalizeAuthoredPlugin(
    String tenant,
    Map raw,
    Map<String, Map<String, List<int>>> artifacts,
  ) {
    final id = _safeId(raw['id'], '能力 ID');
    final name = raw['name']?.toString().trim() ?? '';
    final description = raw['description']?.toString().trim() ?? '';
    final versions = raw['versions'];
    if (name.isEmpty ||
        name.length > 128 ||
        description.length > 2048 ||
        versions is! List ||
        versions.isEmpty ||
        versions.length > 100) {
      throw const FormatException('插件名称、描述或版本列表无效');
    }
    final currentId = _safeId(raw['current_version_id'], '当前版本 ID');
    final normalized = <Map<String, dynamic>>[];
    Map<String, dynamic>? currentCandidate;
    for (final version in versions) {
      if (version is! Map || version['files'] is! Map) {
        throw const FormatException('插件版本必须包含完整包文件');
      }
      final versionId = _safeId(version['id'], '版本 ID');
      if (normalized.any((v) => v['id'] == versionId)) {
        throw const FormatException('插件包含重复版本 ID');
      }
      final files = <String, List<int>>{};
      var total = 0;
      for (final entry in (version['files'] as Map).entries) {
        final path = CapabilityImportService.safePath(entry.key.toString());
        if (entry.value is! String) throw const FormatException('插件文件编码无效');
        final bytes = base64Decode(entry.value as String);
        total += bytes.length;
        if (total > _maxCapabilityBytes || files.length >= 128) {
          throw const FormatException('创作插件最多 128 个文件、总量 2 MB');
        }
        files[path] = bytes;
      }
      final main = const [
        'plugin.json',
        '.claude-plugin/plugin.json',
        '.codex-plugin/plugin.json',
      ].where(files.containsKey).firstOrNull;
      if (main == null || utf8.decode(files[main]!) != version['content']) {
        throw const FormatException('插件清单与包内容不一致');
      }
      CapabilityImportService.validateDependencies(files);
      final candidate = CapabilityImportService.discover(
        files,
        '',
      ).where((c) => c['kind'] == 'plugin' && c['root'] == '').firstOrNull;
      if (candidate == null ||
          candidate['status'] == 'unsupported' ||
          versionId == currentId && candidate['name'] != name) {
        throw const FormatException('请提供名称一致、至少包含一个受支持组件的完整插件包');
      }
      final digest = sha256
          .convert(
            utf8.encode(
              _canonical({
                for (final path in files.keys) path: base64Encode(files[path]!),
              }),
            ),
          )
          .toString();
      final supplied = version['content_hash']?.toString() ?? '';
      if (supplied.isNotEmpty && supplied != digest) {
        throw const FormatException('插件版本校验值不匹配');
      }
      final artifact =
          'tenants/$tenant/capabilities/$id/versions/$versionId-$digest.zip';
      artifacts[artifact] = files;
      normalized.add({
        'id': versionId,
        'number': _asInt(version['number']) ?? normalized.length + 1,
        'content_hash': digest,
        'created_at': version['created_at']?.toString() ?? '',
        'parent_version_id': version['parent_version_id'],
        'artifact_key': artifact,
        'ui_manifest_checked': true,
        ...PackageDependencies.snapshot(files[PackageDependencies.filename]),
        'components': (candidate['components'] as List)
            .whereType<Map>()
            .where((c) => c['status'] != 'unsupported')
            .toList(),
      });
      if (versionId == currentId) currentCandidate = candidate;
    }
    if (currentCandidate == null) throw const FormatException('当前插件版本不存在');
    final presentation = normalizeSkillPresentation(raw['presentation']);
    return {
      'schema_version': 2,
      'id': id,
      'kind': 'plugin',
      'name': name,
      'description': description,
      'versions': normalized,
      'current_version_id': currentId,
      'created_at': raw['created_at']?.toString() ?? '',
      'updated_at': raw['updated_at']?.toString() ?? '',
      'show_in_menu': raw['show_in_menu'] != false,
      'deleted_at': raw['deleted_at'],
      'origin': 'local',
      'owner_tenant': tenant,
      'presentation': presentation,
      'compatibility': currentCandidate,
      'keywords': currentCandidate['keywords'] ?? const <String>[],
    };
  }

  Map<String, dynamic> _publicCapability(
    Map<String, dynamic> document,
    int revision,
    bool includeContent, {
    String? dependencyTenant,
  }) {
    final result = {...document, 'cloud_revision': revision};
    result.remove('package_requirements');
    result.remove(uiInstallationGrantsKey);
    result.remove('_agent_creation');
    final owner = result.remove('owner_tenant')?.toString();
    if (owner != null) {
      final publication = store.get(
        'skill-market/${SkillMarket.publicationId(owner, document['id'].toString())}',
      );
      if (publication != null) {
        result['publication_id'] = publication.value['id'];
        result['published_revision'] = publication.revision;
      }
    }
    result['versions'] = (document['versions'] as List? ?? const [])
        .whereType<Map>()
        .map((raw) {
          final version = Map<String, dynamic>.from(raw)
            ..remove('market_display')
            ..remove('tool_display')
            ..remove('skill_name')
            ..remove('skill_description')
            ..remove('import_snapshot');
          if (dependencyTenant != null &&
              version['id'] == document['current_version_id'] &&
              document['deleted_at'] == null &&
              version['package_dependencies'] is List) {
            final rows = PackageDependencies.statuses(
              store,
              dependencyTenant,
              version,
            );
            if (rows.isNotEmpty) result['package_requirements'] = rows;
          }
          final artifactKey = version.remove('artifact_key')?.toString() ?? '';
          if (document['kind'] == 'plugin' &&
              result['keywords'] == null &&
              version['id'] == document['current_version_id'] &&
              artifactKey.isNotEmpty) {
            // Existing installations can derive keywords without changing their package.
            result['keywords'] = <String>[];
            try {
              final files = store.getImmutable(artifactKey);
              for (final path in [
                '.claude-plugin/plugin.json',
                '.codex-plugin/plugin.json',
                'plugin.json',
              ]) {
                final bytes = files[path];
                if (bytes == null) continue;
                final manifest = jsonDecode(utf8.decode(bytes));
                if (manifest is Map && manifest['keywords'] is List) {
                  result['keywords'] = (manifest['keywords'] as List)
                      .whereType<String>()
                      .map((v) => v.trim())
                      .where((v) => v.isNotEmpty)
                      .toSet()
                      .toList();
                }
                break;
              }
            } on Object {
              // Missing or malformed metadata must not hide an installed plugin.
            }
          }
          if (includeContent &&
              artifactKey.isNotEmpty &&
              !const {'github', 'upload'}.contains(document['origin'])) {
            final files = store.getImmutable(artifactKey);
            final plugin = document['kind'] == 'plugin';
            final main = plugin
                ? const [
                    'plugin.json',
                    '.claude-plugin/plugin.json',
                    '.codex-plugin/plugin.json',
                  ].firstWhere(files.containsKey, orElse: () => 'plugin.json')
                : 'SKILL.md';
            version['content'] = utf8.decode(files[main] ?? const []);
            version['files'] = {
              for (final entry in files.entries)
                if (plugin || entry.key != 'SKILL.md')
                  entry.key: base64Encode(entry.value),
            };
          }
          return version;
        })
        .toList();
    return result;
  }

  void _appendEvent(String key, Map<String, dynamic> event) {
    if (isPrivateProcessRow(event)) return;
    _mutateTask(key, (value) {
      final events = (value['events'] as List? ?? const [])
          .whereType<Map>()
          .map((item) => Map<String, dynamic>.from(item))
          .toList();
      final nextSeq = (events.lastOrNull?['seq'] as int? ?? -1) + 1;
      events.add({'seq': nextSeq, ...event, 'created_at': _now()});
      return {...value, 'events': events, 'updated_at': _now()};
    });
  }

  StoredDocument? _mutateTask(
    String key,
    Map<String, dynamic> Function(Map<String, dynamic>) transform,
  ) {
    for (var attempt = 0; attempt < 10; attempt++) {
      final current = store.get(key);
      if (current == null) return null;
      try {
        return store.put(key, transform(current.value), current.revision);
      } on RevisionConflict {
        continue;
      }
    }
    throw StateError('任务更新冲突过多');
  }

  StoredDocument? _recoverInterruptedRemoteAgentTask(String key) {
    final current = store.get(key);
    if (current == null ||
        _controllers.containsKey(key) ||
        current.value['remote_agent_turn'] != true ||
        !const {'running', 'pausing'}.contains(current.value['status'])) {
      return current;
    }
    if (current.value['_recovery_device'] != null) {
      if (_restarting.contains(key) ||
          ((current.value['_worker_until'] as int? ?? 0) > _now() &&
              current.value['_worker'] != _workerId))
        return current;
      if (canContinueAgentRead(current.value) &&
          current.value['_requires_live_input'] != true &&
          _recoveryDevice(current.value) != null) {
        _restarting.add(key);
        unawaited(_retryInterruptedRead(key));
      } else {
        _pauseForForeground(key, 'foreground_required');
      }
      return store.get(key);
    }
    final paused =
        current.value['status'] == 'pausing' ||
        current.value['cancel_requested'] == true;
    final status = paused ? 'paused' : 'failed';
    final recovered = _mutateTask(
      key,
      (value) => {
        ...value,
        'status': status,
        if (!paused) 'error_code': 'execution_interrupted',
        'updated_at': _now(),
      },
    );
    _appendEvent(key, {'type': 'status', 'status': status});
    return recovered;
  }

  List<Map<String, dynamic>> _publicTaskArtifacts(Object? raw, String taskId) =>
      [
        for (final artifact in latestTaskDeliveryArtifacts(raw))
          _publicArtifact(artifact, taskId),
      ];

  Map<String, dynamic> _publicArtifact(
    Map<String, dynamic> item,
    String taskId,
  ) => {
    'task_id': taskId,
    for (final field in const [
      'id',
      'name',
      'media_type',
      'size',
      'sha256',
      'internal',
      'display_as_link',
      'image_offset',
    ])
      if (item.containsKey(field)) field: item[field],
  };

  Map<String, dynamic> _publicEvent(Map<String, dynamic> item, String taskId) {
    // Previous panel actions journalled executor events directly. Render their
    // public identity/status without exposing old arguments or diagnostics.
    final type = item['type']?.toString() ?? '';
    if (item['kind'] == null &&
        (type.startsWith('tool_') || type.startsWith('mcp_'))) {
      final row = PublicAgentProcess('event-${item['seq']}').add(item);
      if (row != null) return {'seq': item['seq'], ...row};
      return {'seq': item['seq'], 'type': type};
    }
    final result = {...item};
    if (result['artifacts'] is List) {
      result['artifacts'] = (result['artifacts'] as List)
          .whereType<Map>()
          .map((raw) => _publicArtifact(Map<String, dynamic>.from(raw), taskId))
          .toList();
    }
    return result;
  }

  static Future<Map<String, dynamic>> _body(Request request, int limit) async {
    final declared = int.tryParse(request.headers['content-length'] ?? '');
    if (declared != null && declared > limit)
      throw const FormatException('请求内容过大');
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in request.read()) {
      if (bytes.length + chunk.length > limit)
        throw const FormatException('请求内容过大');
      bytes.add(chunk);
    }
    final decoded = jsonDecode(utf8.decode(bytes.takeBytes()));
    if (decoded is! Map) throw const FormatException('请求格式无效');
    return Map<String, dynamic>.from(decoded);
  }

  _EmailConfig _emailConfig({bool requireOwner = true}) {
    final env = Platform.environment;
    final email = (env['CAPABILITY_OWNER_EMAIL'] ?? '').trim().toLowerCase();
    final host = (env['CAPABILITY_SMTP_HOST'] ?? 'smtp.qq.com').trim();
    final username = (env['CAPABILITY_SMTP_USERNAME'] ?? '').trim();
    final password = env['CAPABILITY_SMTP_PASSWORD'] ?? '';
    final pepper = env['CAPABILITY_AUTH_CODE_PEPPER'] ?? '';
    final port = int.tryParse(env['CAPABILITY_SMTP_PORT'] ?? '465') ?? 0;
    if ((requireOwner && !_validEmail(email)) ||
        host.isEmpty ||
        username.isEmpty ||
        password.isEmpty ||
        pepper.length < 32 ||
        port < 1 ||
        port > 65535)
      throw const _ConfigurationException();
    return _EmailConfig(email, host, username, password, pepper, port);
  }

  static String _email(Object? value) {
    final email = value?.toString().trim().toLowerCase() ?? '';
    if (!_validEmail(email)) throw const FormatException('邮箱地址格式无效');
    return email;
  }

  static bool _validEmail(String email) =>
      email.length <= 254 &&
      RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(email);
  static String _codeDigest(String email, String code, String pepper) => Hmac(
    sha256,
    utf8.encode(pepper),
  ).convert(utf8.encode('$email:$code')).toString();
  static bool _constantTimeEquals(String a, String b) {
    final left = utf8.encode(a), right = utf8.encode(b);
    var difference = left.length ^ right.length;
    final size = max(left.length, right.length);
    for (var i = 0; i < size; i++)
      difference |=
          (i < left.length ? left[i] : 0) ^ (i < right.length ? right[i] : 0);
    return difference == 0;
  }

  static String _token() => base64Url
      .encode(List<int>.generate(48, (_) => Random.secure().nextInt(256)))
      .replaceAll('=', '');
  static String _safeId(Object? value, String label) {
    final id = value?.toString() ?? '';
    if (!RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$').hasMatch(id))
      throw FormatException('$label无效');
    return id;
  }

  static int? _asInt(Object? value) =>
      value is num ? value.toInt() : int.tryParse(value?.toString() ?? '');
  static Object _publicTaskStatus(Object? status) =>
      status == 'completed' ? 'succeeded' : status ?? 'unknown';
  static int _now() => DateTime.now().millisecondsSinceEpoch ~/ 1000;
  static String _canonical(Object? value) {
    if (value is Map) {
      final keys = value.keys.map((key) => key.toString()).toList()..sort();
      return '{${keys.map((key) => '${jsonEncode(key)}:${_canonical(value[key])}').join(',')}}';
    }
    if (value is List) return '[${value.map(_canonical).join(',')}]';
    return jsonEncode(value);
  }

  static Response _json(Object? value, [int status = 200]) => Response(
    status,
    body: jsonEncode(value),
    headers: {
      'content-type': 'application/json; charset=utf-8',
      'cache-control': 'no-store',
    },
  );
  static Response _error(String message, int status, {String? code}) => _json({
    'error': {'message': message, if (code != null) 'code': code},
  }, status);
  static Response _genericCodeResponse() =>
      _json({'ok': true, 'message': '如果该邮箱已获准登录，验证码会发送到邮箱'}, 202);
}

class _Device {
  const _Device(this.key, this.value, {this.betaAccount});
  final String key;
  final Map<String, dynamic> value;
  final Map<String, dynamic>? betaAccount;
  String get tenant => value['tenant_id'] as String;
  String? get annotationAccount {
    final identity =
        betaAccount?['account_id'] as String? ??
        (value['auth_method'] == 'email'
            ? value['account_email']?.toString().trim().toLowerCase()
            : null);
    if (identity == null || identity.isEmpty) return null;
    return sha256.convert(utf8.encode(identity)).toString();
  }
}

class _EmailConfig {
  const _EmailConfig(
    this.ownerEmail,
    this.smtpHost,
    this.smtpUsername,
    this.smtpPassword,
    this.pepper,
    this.smtpPort,
  );
  final String ownerEmail, smtpHost, smtpUsername, smtpPassword, pepper;
  final int smtpPort;
}

class _ConfigurationException implements Exception {
  const _ConfigurationException();
}
