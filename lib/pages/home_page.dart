import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' show max, min, pi, sin;
import 'dart:ui' show ImageByteFormat, ImageFilter;

import 'package:flutter/foundation.dart'
    show
        TargetPlatform,
        ValueListenable,
        defaultTargetPlatform,
        kIsWeb,
        listEquals,
        visibleForTesting;
import 'package:flutter/gestures.dart'
    show LongPressGestureRecognizer, PointerDownEvent;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../widgets/chat_message_scroll_view.dart';
import '../widgets/chat_reading_position.dart';
import '../widgets/pi_activity.dart';
import '../widgets/pi_greeting.dart';
import '../widgets/pi_mascot.dart';

import 'package:flutter/services.dart';
import 'package:app_links/app_links.dart';
import 'package:a2ui_core/a2ui_core.dart' as a2ui_core;
import 'package:a2ui_flutter/a2ui_flutter.dart' as a2ui_flutter;
import 'package:a2ui_flutter/v0_9/basic_catalog.dart' as a2ui_v09;
import 'package:crypto/crypto.dart';
import 'package:genkit/experimental_client.dart' as genkit_client;
import 'package:genkit/genkit.dart' as genkit;
import 'package:json_schema_builder/json_schema_builder.dart' as json_schema;
import 'package:gpt_markdown/gpt_markdown.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:file_picker/file_picker.dart';
import 'package:image_picker/image_picker.dart';
import '../services/account_paths.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:receive_sharing_intent/receive_sharing_intent.dart';
import '../services/account_preferences.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../config/agent_surface_theme.dart';
import '../features/scheduled_tasks/schedule_editor.dart';
import '../features/scheduled_tasks/schedule_page.dart';
import '../features/scheduled_tasks/scheduled_tasks.dart';
import '../features/ai_study_annotation/data/ai_conversation_history.dart';
import '../features/ai_study_annotation/domain/ai_chat_web_source.dart';
import '../features/ai_study_annotation/domain/ai_chat_process.dart';
import '../features/ai_study_annotation/domain/reply_lifecycle.dart';
import '../widgets/reply_activity.dart';
import '../features/ai_study_annotation/domain/chat_message_presentation.dart';
import '../features/ai_study_annotation/domain/inline_question.dart';
import '../widgets/inline_question_panel.dart';
import '../features/capabilities/data/capability_store.dart';
import '../features/capabilities/data/capability_models.dart';
import '../features/capabilities/data/capability_cloud_sync.dart';
import '../features/capabilities/presentation/ui_extension_slot.dart';
import '../features/capabilities/presentation/agent_capability_actions.dart';
import '../features/capabilities/presentation/capability_tag_text_controller.dart';
import '../features/capabilities/presentation/created_skill_reply.dart';
import '../features/capabilities/presentation/skill_presentation.dart';
import '../features/capabilities/presentation/skills_plugins_composer_controls.dart';
import '../features/capabilities/presentation/mcp_app_card.dart';
import '../models/book_library_item.dart';
import '../models/book_source.dart';
import '../models/home_chat_attachment.dart';
import '../services/book_library_service.dart';
import '../services/learning_space_store.dart';
import '../services/local_knowledge_service.dart';
import '../services/learning_material_preparation.dart';
import '../services/reading_companion_preferences.dart';
import '../services/reading_task_context.dart';
import '../services/reading_task_materials.dart';
import '../services/reading_book_preparation.dart';
import '../models/reader_pagination.dart';
import '../models/reading_companion_evidence.dart';
import '../models/agent_material_evidence.dart';
import '../models/agent_result_card.dart';
import '../services/agent_task_failure_notice.dart';
import '../services/agent_memory_store.dart';
import '../services/agent_memory_http.dart';
import 'memory_device_action.dart';
import 'package:pi_resources/memory.dart';
import '../services/task_artifact_downloads.dart';
import '../services/task_file_document.dart';
import '../widgets/task_artifact_links.dart';
import '../widgets/task_artifact_media.dart';
import '../widgets/task_html_view.dart';
import '../widgets/agent_reply_markdown.dart';
import '../widgets/reply_markdown_theme.dart';
import '../widgets/reply_table.dart';
import '../widgets/reply_photo_stack.dart';
import '../services/image_gallery_save.dart';
import '../services/chat_image_clipboard.dart';
import '../widgets/reply_stream.dart';
import '../widgets/agent_reply_notice.dart';
import '../widgets/agent_result_card.dart';
import '../widgets/agent_material_navigation.dart';
import '../services/ai_service.dart';
import '../services/a2ui_genkit_bridge.dart';
import '../services/learning_notes_service.dart';
import '../services/note_editor_visual_artifact.dart';
import '../widgets/conversation_note_action.dart';
import '../widgets/conversation_note_visual.dart';
import '../widgets/reply_content_action.dart';
import '../widgets/learning_notes_status_bar.dart';
import '../widgets/agent_question_summary.dart';
import '../services/conversation_sidebar_status.dart'
    show ConversationSidebarStatusStore;
import '../services/pi_profile_store.dart';
import '../services/product_messages.dart';
import '../services/home_chat_attachment_preparer.dart';
import '../services/conversation_file_lookup.dart';
import '../services/composer_references.dart';
import '../services/home_chat_drawing_draft_store.dart';
import '../models/chat_annotation.dart';
import '../widgets/chat_annotation_controls.dart';
import '../widgets/chat_annotated_markdown.dart';
import '../widgets/companion_annotation_sheet.dart'
    show guardPrivateAnnotationContent;
import '../widgets/chat_annotation_navigation.dart';
import '../widgets/chat_image_gallery.dart';
import '../widgets/image_generation_glow.dart';
import '../services/home_chat_model_preferences.dart';
import '../services/speech_recognition_service.dart';
import '../services/offline_speech_plugin.dart';
import '../widgets/book_source_import.dart';
import '../widgets/composer_layout.dart';
import '../widgets/learning_controls.dart' show isLearningTablet;
import '../widgets/learning_glyph.dart' show LearningGlyph, Mark;
import '../widgets/learning_task_dialog.dart';
import '../widgets/pi_page.dart' show showPiMenuCard;
import '../widgets/pi_press_theme.dart' show PiPressTheme;
import '../widgets/media_outline.dart';
import '../widgets/online_book_search_dialog.dart';
import '../widgets/reading_sidebar_host.dart';
import '../widgets/reading_space_sidebar.dart';
import '../widgets/reading_task_switcher.dart';
import '../widgets/reading_companion.dart';
import '../widgets/reading_companion_composer.dart';
import '../widgets/reading_companion_sources.dart';
import '../widgets/home_chat_attachment_action_panel.dart';
import '../widgets/home_chat_attachment_controls.dart';
import '../widgets/home_composer_attachment_tray.dart';
import '../widgets/home_composer_menu.dart' show ComposerMenuViewport;
import '../widgets/home_chat_model_selector.dart';
import '../widgets/message_selection_action_card.dart';
import '../widgets/app_toast.dart';
import 'task_file_viewer.dart';
import 'email_login_page.dart';
import 'note_management_page.dart';
import 'learning_material_library_page.dart';
import 'drawing_board_page.dart';
import 'extension_market_page.dart';
import 'pi_product_messages_page.dart';

part 'home_inline_questions.dart';
part 'home_reading_positions.dart';

class _AgentTaskFailure extends AiException {
  const _AgentTaskFailure(
    super.message, {
    required this.isImageGeneration,
    this.errorCode,
    this.details,
    this.restoreQuestionSubmission = false,
  });

  final bool isImageGeneration;
  final String? errorCode;
  final String? details;
  final bool restoreQuestionSubmission;
}

List<Map<String, Object?>> _distinctTaskArtifacts(
  Iterable<Map<String, Object?>> items,
) {
  final ids = <(Object?, String)>{};
  return [
    for (final item in items)
      if (item['internal'] != true &&
          (item['id'] is! String ||
              ids.add((item['task_id'], item['id'] as String))))
        item,
  ];
}

class _AgentStreamPresentation implements AgentReplyMetadata {
  @override
  List<Map<String, Object?>> get agentProcessDetails => details;
  @override
  List<AiChatWebSource> get agentWebSources => webSources;

  const _AgentStreamPresentation({
    this.currentStep = '',
    this.events = const [],
    this.details = const [],
    this.detailsRevision = 0,
    this.durationMs = 0,
    this.processStatus = 'thinking',
    this.phase = 'thinking',
    this.expanded = false,
    this.completed = false,
    this.answerStarted = false,
    this.materialEvidence = const [],
    this.webSources = const [],
    this.bookSearchId,
    this.images = const [],
    this.imageOffset,
    this.imagePending = false,
  });

  @override
  final List<AgentMaterialEvidence> materialEvidence;
  final List<AiChatWebSource> webSources;
  final String currentStep;
  final List<Map<String, Object?>> events;
  final List<Map<String, Object?>> details;
  final int detailsRevision;
  final int durationMs;
  final String processStatus;
  final String phase;
  final bool expanded;
  final bool completed;
  final bool answerStarted;
  final String? bookSearchId;
  final List<Map<String, Object?>> images;
  final int? imageOffset;
  final bool imagePending;

  bool get hasProcess =>
      currentStep.isNotEmpty || events.isNotEmpty || details.isNotEmpty;

  _AgentStreamPresentation copyWith({
    String? currentStep,
    List<Map<String, Object?>>? events,
    List<Map<String, Object?>>? details,
    int? detailsRevision,
    int? durationMs,
    String? processStatus,
    String? phase,
    bool? expanded,
    bool? completed,
    bool? answerStarted,
    List<AgentMaterialEvidence>? materialEvidence,
    List<AiChatWebSource>? webSources,
    String? bookSearchId,
    List<Map<String, Object?>>? images,
    int? imageOffset,
    bool? imagePending,
  }) => _AgentStreamPresentation(
    currentStep: currentStep ?? this.currentStep,
    events: events ?? this.events,
    details: details ?? this.details,
    detailsRevision: detailsRevision ?? this.detailsRevision,
    durationMs: durationMs ?? this.durationMs,
    processStatus: processStatus ?? this.processStatus,
    phase: phase ?? this.phase,
    expanded: expanded ?? this.expanded,
    completed: completed ?? this.completed,
    answerStarted: answerStarted ?? this.answerStarted,
    materialEvidence: materialEvidence ?? this.materialEvidence,
    webSources: webSources ?? this.webSources,
    bookSearchId: bookSearchId ?? this.bookSearchId,
    images: images ?? this.images,
    imageOffset: imageOffset ?? this.imageOffset,
    imagePending: imagePending ?? this.imagePending,
  );
}

class _AgentClarification {
  const _AgentClarification({
    required this.processor,
    required this.surfaceIds,
    required this.conversationId,
    required this.messageId,
    required this.generation,
    this.status = '请补充信息',
    this.answerSummary,
    this.taskId,
    this.questions = const [],
    this.draft = const {},
    this.currentIndex = 0,
    this.questionPanel = false,
    this.paused = false,
    this.interruptRef,
    this.submitting = false,
    this.waitingForOperation = false,
    this.resultOffsets = const {},
  });

  final a2ui_core.MessageProcessor<a2ui_flutter.ComponentImplementation>
  processor;
  final List<String> surfaceIds;
  final String conversationId;
  final String messageId;
  final int generation;
  final String status;
  final String? answerSummary;
  final String? taskId;
  final List<Map<String, Object?>> questions;
  final Map<String, Object?> draft;
  final int currentIndex;
  final bool questionPanel;
  final bool paused;
  final String? interruptRef;
  final bool submitting;
  final bool waitingForOperation;
  final Map<String, int> resultOffsets;

  _AgentClarification copyWith({
    String? status,
    String? answerSummary,
    Map<String, Object?>? draft,
    int? currentIndex,
    bool? paused,
    bool? submitting,
  }) => _AgentClarification(
    processor: processor,
    surfaceIds: surfaceIds,
    conversationId: conversationId,
    messageId: messageId,
    generation: generation,
    status: status ?? this.status,
    answerSummary: answerSummary ?? this.answerSummary,
    taskId: taskId,
    questions: questions,
    draft: draft ?? this.draft,
    currentIndex: currentIndex ?? this.currentIndex,
    questionPanel: questionPanel,
    paused: paused ?? this.paused,
    interruptRef: interruptRef,
    submitting: submitting ?? this.submitting,
    waitingForOperation: waitingForOperation,
    resultOffsets: resultOffsets,
  );
}

const _agentClarificationCatalogId = 'com.xiaoqi.chat.clarification.v1';

List<Map<String, Object?>> _submittedQuestions(Map<String, Object?>? state) =>
    (state?['submissions'] as List? ?? const [])
        .whereType<Map>()
        .map(Map<String, Object?>.from)
        .toList(growable: false);

Map<String, Object?>? _savedQuestionPresentation(
  AiConversationMessage? question,
  String? taskId,
) {
  final state = question?.agentClarification;
  if (taskId == null || state?['task_id'] != taskId) return null;
  final submissions = _submittedQuestions(state);
  return submissions.isEmpty ? null : {'submissions': submissions};
}

String _joinQuestionReply(String prefix, String text) {
  final next = text.trim();
  if (next.isEmpty || prefix.endsWith(next)) return prefix;
  if (prefix.isEmpty || next.startsWith(prefix)) return next;
  return '$prefix\n\n$next';
}

List<AgentResultCardData> _resultCardsForContinuedReply(
  AiConversationMessage answer,
  String mergedText,
  List<AgentResultCardData> newCards,
) {
  if (answer.agentResultCards.isEmpty) return newCards;
  final addedLength = max(0, mergedText.length - answer.text.length);
  final latestIds = newCards.map((card) => card.surfaceId).toSet();
  return [
    for (final card in answer.agentResultCards)
      if (!latestIds.contains(card.surfaceId))
        card.withTextAfter(card.textAfter + addedLength),
    ...newCards,
  ];
}

final _agentClarificationBaseCatalog = a2ui_v09.basicCatalog();

final _agentQuestionPanelComponent = a2ui_flutter.ComponentImplementation(
  name: 'XiaoqiQuestionPanel',
  schema: json_schema.Schema.object(
    properties: {
      'questions': json_schema.Schema.list(items: json_schema.Schema.any()),
      'draft': json_schema.Schema.object(additionalProperties: true),
      'currentIndex': json_schema.Schema.integer(),
      'paused': json_schema.Schema.boolean(),
      'inline': json_schema.Schema.object(additionalProperties: true),
    },
    required: ['questions', 'draft', 'currentIndex', 'paused'],
  ),
  builder: (context, node, props, buildChild) => _AgentQuestionPanelSurface(
    data: {
      'questions': props.list('questions'),
      'draft': props.value('draft'),
      'currentIndex': props.value('currentIndex'),
      'paused': props.value('paused'),
      'inline': props.value('inline'),
    },
    componentId: node.componentId,
  ),
);

final _agentClarificationCatalog = a2ui_flutter.CatalogImplementation(
  id: _agentClarificationCatalogId,
  components: [
    ...agentResultComponents(_agentClarificationBaseCatalog),
    _agentQuestionPanelComponent,
  ],
  functions: _agentClarificationBaseCatalog.functions.values.toList(),
  themeSchema: _agentClarificationBaseCatalog.themeSchema,
  schemaId: _agentClarificationBaseCatalog.schemaId,
  title: _agentClarificationBaseCatalog.title,
  description: _agentClarificationBaseCatalog.description,
  protocolVersion: a2ui_core.A2uiProtocolVersion.v0_9,
  instructions: _agentClarificationBaseCatalog.instructions,
  definitions: _agentClarificationBaseCatalog.definitions,
);

String _agentToolLabel(String name) => switch (name) {
  'web_search' => '联网搜索',
  'find_book_material' => '网上找书',
  'web_fetch' => '阅读网页',
  'execute_python' => 'Python',
  'execute_shell' => 'Shell',
  'execute_skill_script' => '技能脚本',
  'use_skill' => '读取技能',
  'read_skill_resource' => '读取技能资料',
  'generate_image' => '图片生成',
  'read_task_material' => '读取附件',
  'mcp_connection' => 'MCP 连接器',
  _ when name.startsWith('mcp_') => 'MCP 工具',
  _ => name,
};

String? _safeAgentTaskDetails(Object error) {
  final details = error
      .toString()
      .replaceAll(RegExp(r'Bearer\s+\S+', caseSensitive: false), 'Bearer [已隐藏]')
      .replaceAll(
        RegExp(r'\b(?:ark|sk)-[A-Za-z0-9_-]{12,}\b', caseSensitive: false),
        '[密钥已隐藏]',
      );
  if (details.isEmpty) return null;
  return details.length <= 320 ? details : '${details.substring(0, 320)}…';
}

/// 极简聊天首页：空间切换、会话消息和键盘跟随输入区。
class HomePage extends StatefulWidget {
  const HomePage({super.key, this.onOpenAccount, this.accountProfile});

  final VoidCallback? onOpenAccount;
  final ValueListenable<PiProfile>? accountProfile;

  @override
  State<HomePage> createState() => _HomePageState();
}

Future<String> _currentDrawingAccountScope() async {
  final cloud = CapabilityCloudSync.instance;
  if (!await cloud.hasEmailSession) return 'local';
  final email = (await cloud.signedInAccountId)?.trim().toLowerCase() ?? '';
  return email.isEmpty ? 'local' : _drawingAccountScope(email);
}

String _drawingAccountScope(String email) =>
    'account_${sha256.convert(utf8.encode(email))}';

const double _homeComposerTapTargetSize = ComposerLayout.tapSize;
const double _homeAssistantMarkdownSegmentSpacing = 8;

class _HomePageState extends State<HomePage> with WidgetsBindingObserver {
  static const _chatHorizontalInset = 20.0;
  static const _chatBottomInset = 12.0;
  StreamSubscription<Uri>? _capabilityLinks;
  final _openingCapabilityLinks = <(String, String, String)>{};
  final _sidebarStatus = ConversationSidebarStatusStore.instance;
  final _composerController = CapabilityTagTextController();
  final _composerKey = GlobalKey<_HomeComposerState>();
  final _composerFocusNode = FocusNode();
  var _readingPositions = ChatReadingMemory();
  final _companionFocusNode = FocusNode();
  late final _messagesScrollController = _ReadingScrollController(
    onDetach: (_) {
      _latestScrollEpoch++;
      _latestScrollAnimating = false;
      _scrollToBottomAnimating = false;
      _showScrollToBottom = false;
      _replyBodyOverflowsMessageCanvas = false;
      _userScrollingMessages = false;
    },
  );
  final _streamingReply = ValueNotifier<String>('');
  final _streamingReadingEvidence =
      ValueNotifier<List<ReadingCompanionEvidence>>(const []);
  final _agentStreamPresentation = ValueNotifier<_AgentStreamPresentation>(
    const _AgentStreamPresentation(),
  );
  final _agentClarification = ValueNotifier<_AgentClarification?>(null);
  final _inline = _InlineQuestions();

  void _refreshInlinePanel() {
    if (mounted) setState(() {});
  }

  final _imageGenerationInProgress = ValueNotifier<bool>(false);
  final _streamingReplyBuffer = StringBuffer();
  final _speechService = SpeechRecognitionService.instance;
  final _voiceSoundLevel = ValueNotifier<double>(0.0);
  final _messages = <AiConversationMessage>[];
  final _historyService = AiConversationHistoryService.instance;
  final _modelPreferences = HomeChatModelPreferences.instance;
  final _bookLibrary = BookLibraryService();
  final _conversationDrafts = <String, CapabilityTextSnapshot>{};
  final _attachmentPreparer = HomeChatAttachmentPreparer();
  final _readingTaskMaterials = ReadingTaskMaterials();
  final _attachmentCopies = <String, Future<HomeChatAttachment>>{};
  final _cancelledAttachmentPreparations = <String>{};
  final _removedAttachmentIds = <String>{};
  final _disposedAgentSurfaces = Expando<bool>();
  final _messageEditAddedAttachments = <String, HomeChatAttachment>{};
  StreamSubscription<Object?>? _sharedMediaSubscription;

  bool _spaceMenuOpen = false;
  bool _isGenerating = false;
  bool _isPreparingToSend = false;
  bool _isSelectingAnswerVersion = false;
  bool _isSelectingQuestionVersion = false;
  int _pendingAnswerVersionSaves = 0;
  int _pendingQuestionVersionSaves = 0;
  final Map<String, int> _versionSelectionRevisions = {};
  bool _isDeletingReply = false;
  bool _followLatestMessage = true;
  bool _showScrollToBottom = false;
  bool _scrollToBottomAnimating = false;
  bool _latestScrollAnimating = false;
  int _latestScrollEpoch = 0;
  bool _replyBodyOverflowsMessageCanvas = false;
  bool _composerExpanded = false;
  bool _notePanelOpen = false;
  bool _composerSizeTransitioning = false;
  bool _taskSearchKeepsComposerFixed = false;
  bool _learningTaskEditorOpen = false;
  bool _bookSearchKeepsComposerFixed = false;
  bool _keyboardOverlayLayoutLocked = false;
  bool _agentQuestionOwnsLayoutLock = false;
  bool _allowAgentQuestionPop = false;
  bool _agentQuestionPauseInProgress = false;
  Completer<Map<String, Object?>?>? _agentQuestionActionCompleter;
  bool _unlockKeyboardOverlayLayoutAfterImeHides = false;
  bool _releaseTaskSearchLayoutAfterKeyboardHides = false;
  Timer? _streamingReplyPublishTimer;
  Timer? _agentReasoningPublishTimer;
  Timer? _agentQuestionDraftPersistTimer;
  Future<void> _agentQuestionDraftWrite = Future<void>.value();
  a2ui_core.Subscription? _agentQuestionRestoreSubscription;
  Stopwatch? _agentReasoningStopwatch;
  int _clockOffsetMs = 0;
  int? _serverClockStart;
  final _agentProcessDetails = <Map<String, Object?>>[];
  var _agentWebSources = <AiChatWebSource>[];
  final _replyDeltas = ReplyDeltas();
  String? _publicDeltaId;
  int _publicDeltaStart = 0;
  bool _latestScrollScheduled = false;
  bool _latestScrollImmediate = false;
  bool _latestScrollRequiresFollow = false;
  bool _userScrollingMessages = false;
  AiConversationRecord? _conversation;
  final _sidebarHostKey = GlobalKey<ReadingSidebarHostState>();
  final _readingCompanionKey = GlobalKey<ReadingCompanionState>();
  final _companionPreferences = ReadingCompanionPreferences.instance;
  bool _readingCompanionOpen = false;
  bool _companionInkEditing = false;
  bool _companionInkKeyboardClosing = false;
  bool _companionAnnotationEditing = false;
  bool _companionAnnotationKeyboardClosing = false;
  bool _companionChatOpen = false;
  bool _companionChatKeyboardClosing = false;
  bool _companionImmersive = false;
  bool _companionDark = false;
  ReadingCompanionTarget? _companionTarget;
  String? _companionHistoryNotice;
  bool _companionMenuOpen = false;
  String? _companionConversationId;
  ReadingCompanionPassage? _readingPassage;
  String? _companionExplanationSeed;
  AiConversationRecord? _conversationBeforeCompanion;
  int _conversationPresentationRevision = 0;
  String? _conversationFocusMessageId;
  int? _selectedReadingTaskBookId;
  LearningTask? _selectedLearningTask;
  String? _learningTaskChoiceDraftId;
  int? _learningReaderTaskId;
  String _selectedReadingTaskBookName = '';
  String? _pendingReplyParentId;
  String? _pendingContinuationMessageId;
  String? _continuingReplyId;
  bool _isContinuingReply = false;
  String? _stoppedEmptyReplyConversationId;
  String? _stoppedEmptyReplyParentId;
  int _requestGeneration = 0;
  int _readingTaskGeneration = 0;
  double _lastKeyboardInset = 0;
  final ValueNotifier<bool> _keyboardInsetsChanging = ValueNotifier(false);
  Timer? _keyboardInsetSettleTimer;
  Timer? _composerExpansionTimer;
  bool _voicePanelVisible = false;
  bool _voicePointerHeld = false;
  bool _voiceCancelArmed = false;
  bool _voiceStarting = false;
  bool _voiceTranscribing = false;
  bool _voiceListenRequested = false;
  bool _attachmentPanelOpen = false;
  bool _attachmentPanelPending = false;
  bool _preparingAttachments = false;
  List<HomeChatAttachment> _attachments = const [];
  List<ChatAnnotation> _annotations = const [];
  AiConversationMessage? _pendingAnnotationBatch;
  String? _pendingAnnotationBatchScope;
  List<ChatAnnotation>? _annotationsBeforeMessageEdit;
  Future<void> _annotationSaveQueue = Future<void>.value();
  int _annotationDraftEpoch = 0;
  VoidCallback? _dismissAnnotationComment;
  int _annotationCommentEpoch = 0;
  bool _annotationCommentOwnsLayoutLock = false;
  bool _textAnnotationEditorVisible = false;
  Map<String, Object?>? _activeSkillWorkflow;
  CapabilityDraft? _pendingSkillDraftReview;
  String? _activeCapabilityTaskId;
  final Set<String> _leasedCapabilityTaskIds = <String>{};
  int _progressRead = 0;
  final _pendingPauses = <String, ReplyPauseIntent>{};
  ReplyPauseIntent? get _localPause {
    final record = _conversation;
    final pending = _pendingPauses[record?.latestUserMessage?.id];
    return pending != null &&
            pending.conversationId == record?.id &&
            pending.revision ==
                CapabilityCloudSync.instance.emailSessionRevision.value &&
            pending.generation == _requestGeneration
        ? pending
        : null;
  }

  bool get _composerGenerating => _localPause?.resuming ?? _isGenerating;
  bool get _checkingProgress => _localPause == null && _pausePending;
  bool get _remotePausing =>
      _isGenerating &&
      _agentStreamPresentation.value.processStatus == 'pausing';
  bool get _pausePending {
    if (_isGenerating) {
      return _remotePausing ||
          _pendingPauses.containsKey(_pendingReplyParentId);
    }
    final record = _conversation;
    if (record == null) return false;
    final tip = record.messages.lastOrNull;
    final question = tip?.isUser == true ? tip?.id : tip?.parentMessageId;
    return _pendingPauses.containsKey(question) ||
        awaitingPauseConfirmation(tip) ||
        _stoppingTaskIds.contains(record.latestUserMessage?.agentTaskId);
  }

  final Set<String> _stoppingTaskIds = <String>{};
  Timer? _capabilityHeartbeatTimer;
  String? _activeRemoteAgentTaskId;
  String? _activeRemoteAgentConversationId;
  bool _activeRemoteIsResume = false;
  String? _lastAgentSteeringTaskId;
  int _nextAgentSteeringSequence = 0;
  String? _pendingAgentSteeringText;
  bool _pendingAgentSteeringQuestionAnswer = false;
  String? _pendingAgentSteeringMessageId;
  int? _pendingAgentSteeringSequence;
  final _instructions = ReplyInstructionQueue();
  bool _sendingRichFollowUp = false;
  final _lateAgentContinuations = <_DeferredFollowUp>[];
  bool _dispatchingLateAgentContinuations = false;
  VoidCallback? _abortActiveAgentTurn;
  bool _emailSignedIn = false;
  bool _openingEmailLogin = false;
  final Set<String> _pendingCapabilityTaskCreationIds = <String>{};
  final Set<String> _cancelCapabilityTaskAfterCreateIds = <String>{};
  AiConversationMessage? _editingQuestion;
  CapabilityTextSnapshot? _composerValueBeforeMessageEdit;
  List<HomeChatAttachment>? _attachmentsBeforeMessageEdit;
  bool _composerWasExpandedBeforeMessageEdit = false;
  bool _composerWasFocusedBeforeMessageEdit = false;
  bool _savingMessageEdit = false;
  int _voiceSession = 0;
  Future<void>? _voiceStartOperation;
  ScheduledTasks? _scheduledTasks;
  int _scheduleAccountEpoch = 0;

  @override
  void initState() {
    super.initState();
    _companionPreferences.enabled.addListener(_companionPreferenceChanged);
    _bookSearchKeepsComposerFixed = openOnlineBookSearchDialogs.value > 0;
    openOnlineBookSearchDialogs.addListener(_onOnlineBookSearchDialogChanged);
    unawaited(_companionPreferences.load());
    _attachmentPreparer.states.addListener(_onAttachmentPreparationChanged);
    WidgetsBinding.instance.addObserver(this);
    _modelPreferences.defaultSelection.addListener(_onDefaultModelChanged);
    unawaited(_modelPreferences.load().catchError((_) {}));
    _conversation = AiConversationRecord.empty(enableAutoTitle: true);
    CapabilityCloudSync.instance.emailSessionRevision.addListener(
      _onLearningAccountChanged,
    );
    unawaited(_refreshEmailSession());
    unawaited(_openScheduledStorage());
    unawaited(
      _syncCapabilitiesAtStartup().whenComplete(
        () => LearningNotesService.instance.catchUp(),
      ),
    );
    _lastKeyboardInset = _currentKeyboardInset;
    _composerController.addListener(_cacheCurrentDraft);
    _composerFocusNode.addListener(_onComposerFocusChanged);
    _composerFocusNode.addListener(_scheduleInlineQuestion);
    _companionFocusNode.addListener(_scheduleInlineQuestion);
    _messagesScrollController.addListener(_onMessagesScrolled);
    _listenForSharedMedia();
    _listenForCapabilityLinks();
  }

  void _listenForCapabilityLinks() {
    final appLinks = AppLinks();
    _capabilityLinks = appLinks.uriLinkStream.listen(
      _openCapabilityLink,
      onError: (Object _) {},
    );
    unawaited(
      appLinks
          .getInitialLink()
          .then((uri) {
            if (uri != null && isMarketMcpReturn(uri)) {
              // A live authorization is handled by the market dialog. Only
              // restore an interrupted flow when the OS restarted the app.
              WidgetsBinding.instance.addPostFrameCallback((_) async {
                if (!mounted || ModalRoute.isCurrentOf(context) != true) return;
                final page = await marketForMcpReturn(uri);
                if (!mounted ||
                    page == null ||
                    ModalRoute.isCurrentOf(context) != true) {
                  return;
                }
                _dismissComposerFocus();
                final request = await Navigator.of(context)
                    .push<ExtensionChatRequest>(
                      MaterialPageRoute(builder: (_) => page),
                    );
                if (mounted && request != null) {
                  await _applyMarketRequest(request);
                }
              });
              WidgetsBinding.instance.ensureVisualUpdate();
            } else if (uri != null) {
              _openCapabilityLink(uri);
            }
          })
          .catchError((Object _) {}),
    );
  }

  void _openCapabilityLink(Uri uri) {
    final link = CapabilityShareLink.parse(uri);
    if (!mounted || link == null) return;
    final key = (link.scope, link.kind, link.id);
    if (!_openingCapabilityLinks.add(key)) return;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      _dismissComposerFocus();
      try {
        final canReturnToComposer = ModalRoute.isCurrentOf(context) == true;
        final request = await Navigator.of(context).push<ExtensionChatRequest>(
          MaterialPageRoute(
            builder: (_) => ExtensionMarketPage(
              initialKind: ExtensionKind.values.byName(link.kind),
              shareLink: link,
              canReturnToComposer: canReturnToComposer,
            ),
          ),
        );
        if (mounted && request != null) await _applyMarketRequest(request);
      } finally {
        _openingCapabilityLinks.remove(key);
      }
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  Future<void> _refreshEmailSession() async {
    final signedIn = await CapabilityCloudSync.instance.hasEmailSession;
    if (mounted) setState(() => _emailSignedIn = signedIn);
    if (signedIn)
      unawaited(ReadingBookPreparation.instance.resume(_bookLibrary));
  }

  Future<bool> _openEmailLogin() async {
    if (widget.onOpenAccount case final openAccount?) {
      openAccount();
      return false;
    }
    if (_openingEmailLogin) return false;
    _openingEmailLogin = true;
    try {
      final authenticated = await Navigator.of(context).push<bool>(
        MaterialPageRoute<bool>(
          builder: (loginContext) => EmailLoginPage(
            onAuthenticated: () => Navigator.of(loginContext).pop(true),
          ),
        ),
      );
      if (authenticated == true && mounted) {
        setState(() => _emailSignedIn = true);
        unawaited(ReadingBookPreparation.instance.resume(_bookLibrary));
        final conversation = _conversation;
        if (conversation != null) {
          unawaited(_resumePendingCapabilityTask(conversation));
        }
      }
      return authenticated == true;
    } finally {
      _openingEmailLogin = false;
    }
  }

  Future<bool> _ensureEmailSessionForChat() async {
    if (await CapabilityCloudSync.instance.hasEmailSession) return true;
    await _openEmailLogin();
    return false;
  }

  Future<void> _syncCapabilitiesAtStartup() async {
    try {
      if (!await CapabilityCloudSync.instance.hasEmailSession) return;
      await CapabilityCloudSync.instance.syncNow();
    } catch (error) {
      if (!mounted) return;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          final reason = error.toString().replaceFirst('Bad state: ', '');
          AppToast.show(context, '云同步失败，本机内容已保留：$reason');
        }
      });
    }
  }

  Future<void> _retryCapabilitySyncOnResume() async {
    if (!await CapabilityCloudSync.instance.hasEmailSession) return;
    try {
      await CapabilityCloudSync.instance.syncNow();
    } catch (_) {
      // Startup already reports the failure; retry quietly when the app resumes.
    }
  }

  @override
  void didChangeMetrics() {
    _handleKeyboardInsetChanged(_currentKeyboardInset);
  }

  double get _currentKeyboardInset {
    final views = WidgetsBinding.instance.platformDispatcher.views;
    if (views.isEmpty) return 0;
    final view = views.first;
    return view.viewInsets.bottom / view.devicePixelRatio;
  }

  @override
  void dispose() {
    _scheduledTasks?.dispose();
    _releaseDeferredFollowUps();
    unawaited(_capabilityLinks?.cancel());
    CapabilityCloudSync.instance.emailSessionRevision.removeListener(
      _onLearningAccountChanged,
    );
    _companionPreferences.enabled.removeListener(_companionPreferenceChanged);
    openOnlineBookSearchDialogs.removeListener(
      _onOnlineBookSearchDialogChanged,
    );
    _dismissAnnotationComment?.call();
    WidgetsBinding.instance.removeObserver(this);
    _modelPreferences.defaultSelection.removeListener(_onDefaultModelChanged);
    _keyboardInsetSettleTimer?.cancel();
    _composerExpansionTimer?.cancel();
    _taskRecheck?.cancel();
    _streamingReplyPublishTimer?.cancel();
    _agentReasoningPublishTimer?.cancel();
    _agentReasoningStopwatch?.stop();
    _capabilityHeartbeatTimer?.cancel();
    _abortActiveAgentTurn?.call();
    _abortActiveAgentTurn = null;
    _streamingReply.dispose();
    _streamingReadingEvidence.dispose();
    _agentStreamPresentation.dispose();
    _closeInlineQuestion(disposing: true);
    _clearAgentClarification();
    _agentClarification.dispose();
    _attachmentPreparer.states.removeListener(_onAttachmentPreparationChanged);
    _attachmentPreparer.dispose();
    unawaited(_readingTaskMaterials.dispose());
    _imageGenerationInProgress.dispose();
    _keyboardInsetsChanging.dispose();
    unawaited(_cancelVoiceInput());
    _voiceSoundLevel.dispose();
    unawaited(_sharedMediaSubscription?.cancel());
    if (!_savingMessageEdit) unawaited(_deleteMessageEditAttachments());
    _composerController.removeListener(_cacheCurrentDraft);
    CapabilityStore.instance.clearSkillPreviews();
    _composerFocusNode.removeListener(_onComposerFocusChanged);
    _composerFocusNode.removeListener(_scheduleInlineQuestion);
    _companionFocusNode.removeListener(_scheduleInlineQuestion);
    _composerController.dispose();
    _composerFocusNode.dispose();
    _companionFocusNode.dispose();
    _messagesScrollController
      ..removeListener(_onMessagesScrolled)
      ..dispose();
    super.dispose();
  }

  void _leaseCapabilityTask(String taskId) {
    _leasedCapabilityTaskIds.add(taskId);
    _capabilityHeartbeatTimer ??= Timer.periodic(
      const Duration(seconds: 10),
      (_) => unawaited(_heartbeatCapabilityTasks()),
    );
    unawaited(_heartbeatCapabilityTasks());
  }

  void _releaseCapabilityTaskLease(String taskId) {
    _leasedCapabilityTaskIds.remove(taskId);
    if (_leasedCapabilityTaskIds.isEmpty) {
      _capabilityHeartbeatTimer?.cancel();
      _capabilityHeartbeatTimer = null;
    }
  }

  bool _backgroundTaskLease = const {
    AppLifecycleState.hidden,
    AppLifecycleState.paused,
    AppLifecycleState.detached,
  }.contains(WidgetsBinding.instance.lifecycleState);

  Future<void> _heartbeatCapabilityTasks() async {
    final generation = _requestGeneration;
    final revision = CapabilityCloudSync.instance.emailSessionRevision.value;
    for (final taskId in _leasedCapabilityTaskIds.toList(growable: false)) {
      try {
        final status = await CapabilityCloudSync.instance.heartbeatTask(
          taskId,
          background: _backgroundTaskLease,
        );
        if ((generation != _requestGeneration &&
                (_activeRemoteAgentTaskId == taskId ||
                    _activeCapabilityTaskId == taskId)) ||
            revision !=
                CapabilityCloudSync.instance.emailSessionRevision.value ||
            status == null ||
            !_leasedCapabilityTaskIds.contains(taskId)) {
          continue;
        }
        if (_isGenerating &&
            (_activeRemoteAgentTaskId == taskId ||
                _activeCapabilityTaskId == taskId) &&
            isSettledReplyStatus(status)) {
          // A heartbeat can race both resume and normal stream completion.
          // Only repair a stream that stayed open past a second server read.
          unawaited(_reconcileStalledStream(taskId, status));
          continue;
        }
        if (status == 'pausing' &&
            _isGenerating &&
            !_remotePausing &&
            (_activeRemoteAgentTaskId == taskId ||
                _activeCapabilityTaskId == taskId)) {
          setState(() {
            _agentStreamPresentation.value = _agentStreamPresentation.value
                .copyWith(currentStep: '正在暂停', processStatus: 'pausing');
          });
        }
        unawaited(_sidebarStatus.noteTaskStatus(taskId, status));
        if (!const {'queued', 'running', 'pausing'}.contains(status)) {
          _releaseCapabilityTaskLease(taskId);
        }
      } catch (_) {
        // The server checks the task's read permissions when its foreground lease expires.
      }
    }
  }

  Future<void> _reconcileStalledStream(String taskId, String status) async {
    final generation = _requestGeneration;
    final record = _conversation;
    final parent = _pendingReplyParentId;
    final cloud = CapabilityCloudSync.instance;
    final revision = cloud.emailSessionRevision.value;
    if (record == null || parent == null) return;
    bool active() =>
        _isCurrentRequest(generation, record.id) &&
        revision == cloud.emailSessionRevision.value &&
        _isGenerating &&
        _pendingReplyParentId == parent &&
        _agentClarification.value == null &&
        !_sendingRichFollowUp &&
        _leasedCapabilityTaskIds.contains(taskId) &&
        (_activeRemoteAgentTaskId == taskId ||
            _activeCapabilityTaskId == taskId);
    await Future<void>.delayed(const Duration(seconds: 3));
    if (!active()) return;
    try {
      final observed = await cloud.getTask(taskId);
      if (!active() || observed['status'] != status) return;
    } catch (_) {
      return; // The next heartbeat retries without interrupting a live stream.
    }
    final next = ++_requestGeneration;
    _flushStreamingReply(next, record.id);
    final abort = _abortActiveAgentTurn;
    _abortActiveAgentTurn = null;
    _activeRemoteAgentTaskId = null;
    _activeRemoteAgentConversationId = null;
    _activeCapabilityTaskId = null;
    _releaseCapabilityTaskLease(taskId);
    abort?.call();
    await _finishStoppedReply(
      _streamingReplyBuffer.toString(),
      conversationId: record.id,
      parentMessageId: parent,
      continuationMessageId: _pendingContinuationMessageId,
      stoppedGeneration: next,
      processStatus: 'checking',
    );
    if (_isCurrentRequest(next, record.id) &&
        revision == cloud.emailSessionRevision.value) {
      await _resumePendingCapabilityTask(_conversation!);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _scheduledTasks?.foreground(state == AppLifecycleState.resumed);
    if (state != AppLifecycleState.inactive) {
      final background = state != AppLifecycleState.resumed;
      if (_backgroundTaskLease != background) {
        _backgroundTaskLease = background;
        unawaited(_heartbeatCapabilityTasks());
      }
    }
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused) {
      _flushAgentQuestionDraft();
      _flushInlineDraft();
    }
    if (state != AppLifecycleState.resumed && _voicePanelVisible) {
      unawaited(_cancelVoiceInput());
    }
    if (state == AppLifecycleState.resumed) {
      final record = _conversation;
      if (record != null && !_isGenerating && !_sendLocked) {
        unawaited(_resumePendingCapabilityTask(record));
      }
      _speechService.recheckSystemRecognition();
      unawaited(_retryCapabilitySyncOnResume());
      unawaited(ReadingBookPreparation.instance.resume(_bookLibrary));
      if (mounted) setState(() {});
    }
  }

  void _listenForSharedMedia() {
    if (kIsWeb) return;
    if (Platform.isAndroid) {
      _sharedMediaSubscription = const EventChannel('xiaoqi_app/android_shares')
          .receiveBroadcastStream()
          .listen((event) {
            if (event is! Map || event['files'] is! List) return;
            final files = (event['files'] as List)
                .whereType<Map>()
                .map(
                  (value) =>
                      SharedMediaFile.fromMap(Map<String, dynamic>.from(value)),
                )
                .toList();
            unawaited(
              _startConversationForSharedMedia(
                files,
                coldStart: event['coldStart'] == true,
              ).catchError(_reportShareError),
            );
          }, onError: _reportShareError);
      return;
    }
    if (!Platform.isIOS) return;
    final receiver = ReceiveSharingIntent.instance;
    _sharedMediaSubscription = receiver.getMediaStream().listen(
      (files) => unawaited(
        _startConversationForSharedMedia(files).catchError(_reportShareError),
      ),
      onError: _reportShareError,
    );
    unawaited(_loadInitialSharedMedia(receiver));
  }

  void _reportShareError(Object error) {
    if (mounted) _showReplyError('接收微信文件失败，请重试');
  }

  Future<void> _loadInitialSharedMedia(ReceiveSharingIntent receiver) async {
    try {
      final files = await receiver.getInitialMedia();
      if (files.isEmpty) return;
      await _startConversationForSharedMedia(files, coldStart: true);
    } catch (error) {
      if (mounted) _showReplyError('接收微信文件失败：$error');
    } finally {
      await receiver.reset();
    }
  }

  Future<bool> _recoverKnowledgeWechatImport(
    List<SharedMediaFile> media, {
    required bool coldStart,
  }) async {
    final files = knowledgeSharedFiles(media);
    if (files.isEmpty) return false;
    LearningSpaceStore store;
    ({int? baseId, String token})? pending;
    final originals = files.map((file) => File(file.xFile.path)).toList();
    try {
      store = await LearningSpaceStore.open();
      pending = await store.pendingWechatReturn();
      if (pending == null && await store.isRepeatWechatReturn(originals)) {
        if (mounted) _showReplyError('这批微信文件已处理');
        return true;
      }
    } catch (_) {
      return false;
    }
    if (pending == null) return false;
    final baseId = pending.baseId;
    try {
      if (baseId == null) {
        if (mounted) _showReplyError('请重新从知识库发起微信导入');
        return true;
      }
      var added = 0;
      var failed = 0;
      for (final file in files) {
        try {
          if (await store.importFile(baseId, File(file.xFile.path), file.name))
            added++;
        } catch (_) {
          failed++;
        }
      }
      if (mounted) {
        final note = failed == files.length
            ? '微信文件未能导入，请重试'
            : '已导入 $added 份，${files.length - added - failed} 份已存在，$failed 份失败';
        _showReplyError(note);
        if (coldStart)
          unawaited(_openBookLibraryFromSidebar(initialBaseId: baseId));
      }
      if (failed < files.length) {
        await store.rememberWechatReturn(originals);
      }
    } finally {
      await store.clearWechatImport(pending.token);
    }
    return true;
  }

  Future<void> _startConversationForSharedMedia(
    List<SharedMediaFile> sharedFiles, {
    bool coldStart = false,
  }) async {
    final remainingFiles = routeExistingBookSharedMedia(sharedFiles);
    if (sharedFiles.isNotEmpty && remainingFiles.isEmpty) {
      if (Platform.isIOS) await ReceiveSharingIntent.instance.reset();
      return;
    }
    if (await _recoverKnowledgeWechatImport(
      remainingFiles,
      coldStart: coldStart,
    )) {
      if (Platform.isIOS) await ReceiveSharingIntent.instance.reset();
      return;
    }
    final picked = <XFile>[];
    for (final shared in remainingFiles) {
      if (shared.type == SharedMediaType.text ||
          shared.type == SharedMediaType.url) {
        continue;
      }
      final uri = Uri.tryParse(shared.path);
      final path = uri?.scheme == 'file' ? uri!.toFilePath() : shared.path;
      final file = File(path);
      if (!await file.exists()) continue;
      picked.add(XFile(path));
    }
    if (picked.isEmpty) {
      if (mounted) _showReplyError('微信分享中没有可添加的图片或文件');
      return;
    }
    if (!mounted) return;
    _closeReadingCompanion();
    await _startNewConversation();
    if (!mounted) return;
    await _importPickedFiles(picked, 'wechat');
    if (mounted) _showReplyError('已从微信添加文件，并新建了独立会话');
    if (Platform.isIOS) await ReceiveSharingIntent.instance.reset();
  }

  void _dismissComposerFocus() {
    _composerFocusNode.unfocus();
    _companionFocusNode.unfocus();
  }

  Widget _pi({double? homeWidth, bool reading = false}) {
    final focus = reading ? _companionFocusNode : _composerFocusNode;
    return ListenableBuilder(
      listenable: Listenable.merge([
        _agentStreamPresentation,
        _imageGenerationInProgress,
        _agentClarification,
        focus,
      ]),
      builder: (context, _) {
        final progress = _agentStreamPresentation.value;
        if (homeWidth == null &&
            _showsAgentQuestion(_agentClarification.value)) {
          return const SizedBox(width: 64, height: 56);
        }
        return PiMascot(
          homeWidth: homeWidth,
          turn: (_conversation?.id, _requestGeneration),
          quiet: focus.hasFocus || (!reading && _userScrollingMessages),
          onInteract: _dismissComposerFocus,
          activity: PiActivity.fromProgress(
            generating: _isGenerating,
            preparing: _isPreparingToSend,
            listening: _voicePanelVisible || _voiceTranscribing,
            drawing: _imageGenerationInProgress.value,
            status: progress.processStatus,
            phase: progress.phase,
            events: progress.events,
          ),
        );
      },
    );
  }

  void _cacheCurrentDraft() {
    if (_editingQuestion != null) return;
    final conversationId = _conversation?.id;
    if (conversationId == null) return;
    final previous = _conversationDrafts[conversationId];
    final draft = _composerController.snapshot();
    _conversationDrafts[conversationId] = draft;
    if (_pendingAnnotationBatch != null &&
        (previous?.value.text != draft.value.text ||
            previous?.tag?.isExplicit != draft.tag?.isExplicit ||
            jsonEncode(previous?.tag?.data) != jsonEncode(draft.tag?.data))) {
      unawaited(_persistAnnotationDraft().catchError((Object _) {}));
    }
  }

  void _restoreConversationDraft(AiConversationRecord conversation) {
    _restoreInlineQuestions(conversation);
    CapabilityStore.instance.clearSkillPreviews();
    _dismissAnnotationComment?.call();
    _clearAgentClarification();
    final pausedQuestion = conversation.messages
        .where((node) => node.isUser)
        .lastOrNull;
    if (pausedQuestion != null &&
        pausedQuestion.agentClarification?['status'] == 'paused') {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _conversation?.id == conversation.id) {
          _showPausedAgentQuestion(conversation.id, pausedQuestion);
        }
      });
    }
    for (final attachment in _attachments) {
      _cancelAttachmentPreparation(attachment);
    }
    _pendingAnnotationBatch = null;
    _pendingAnnotationBatchScope = null;
    _abandonMessageEdit();
    final draft = _conversationDrafts[conversation.id];
    if (draft != null) {
      _composerController.restore(draft);
    } else {
      _composerController.setMessage('', null, isExplicit: false);
    }
    _attachmentPanelOpen = false;
    _attachments = const [];
    _annotations = const [];
    ++_annotationDraftEpoch;
    unawaited(_loadAttachments(conversation.id));
  }

  Iterable<HomeChatAttachment> _restorableAttachments(String raw) =>
      (jsonDecode(raw) as List)
          .map(HomeChatAttachment.fromJson)
          .where((item) => item.exists);

  Future<void> _loadAttachments(String conversationId) async {
    if (await _loadAnnotationDraft(conversationId)) return;
    final preferences = await SharedPreferences.getInstance();
    final raw = preferences.getString(
      'home-chat-draft-attachments:$conversationId',
    );
    if (!mounted ||
        _conversation?.id != conversationId ||
        _editingQuestion != null ||
        raw == null) {
      return;
    }
    try {
      final restored = _restorableAttachments(raw).toList(growable: false);
      if (_conversation?.id == conversationId) {
        setState(() {
          _attachments = [
            ..._attachments.where((item) => item.isAnnotationExplanation),
            ...restored.where((item) => !item.isAnnotationExplanation),
          ];
          _annotations = [
            ..._annotations.where((a) => !a.isImage),
            ...restored.expand((a) => a.imageAnnotations),
          ];
        });
        for (final attachment in restored) {
          _attachmentPreparer.start(attachment);
        }
      }
    } on FormatException {
      await preferences.remove('home-chat-draft-attachments:$conversationId');
    }
  }

  Future<void> _persistAttachments() async {
    if (_editingQuestion != null) return;
    if (_pendingAnnotationBatch != null) return _persistAnnotationDraft();
    final id = _conversation?.id;
    if (id == null) return;
    final snapshot = _attachments
        .where((item) => !item.isAnnotationExplanation && item.exists)
        .map((item) => item.toJson())
        .toList();
    final preferences = await SharedPreferences.getInstance();
    final saved = await preferences.setString(
      'home-chat-draft-attachments:$id',
      jsonEncode(snapshot),
    );
    if (!saved) throw StateError('附件草稿保存失败');
  }

  void _onAttachmentPreparationChanged() {
    if (!mounted) return;
    var changed = false;
    final updated = _attachments
        .map((attachment) {
          final prepared =
              _attachmentPreparer.states.value[attachment.id]?.attachment ??
              _attachmentPreparer.prepared(attachment.id);
          if (prepared == null || identical(prepared, attachment)) {
            return attachment;
          }
          changed = true;
          return prepared;
        })
        .toList(growable: false);
    setState(() {
      if (changed) _attachments = updated;
    });
    if (changed && _editingQuestion == null) unawaited(_persistAttachments());
  }

  void _retryAttachment(HomeChatAttachment attachment) {
    _cancelledAttachmentPreparations.remove(attachment.id);
    _attachmentPreparer.retry(attachment);
    final parentId = _stoppedEmptyReplyParentId;
    if (!_isGenerating &&
        parentId != null &&
        _stoppedEmptyReplyConversationId == _conversation?.id &&
        (_conversation
                ?.nodeById(parentId)
                ?.attachments
                .any((item) => item.id == attachment.id) ??
            false)) {
      unawaited(_continueStoppedReply(parentMessageId: parentId));
    }
  }

  void _toggleAttachmentPanel() {
    if (_voicePanelVisible || _composerExpanded) return;
    if (_attachmentPanelOpen || _attachmentPanelPending) {
      _setAttachmentPanel(open: false);
      return;
    }
    final waitForKeyboard = _currentKeyboardInset > 0;
    _setAttachmentPanel(open: !waitForKeyboard, pending: waitForKeyboard);
    _dismissComposerFocus();
  }

  Future<void> _addAttachments(int action) async {
    if (_attachments.length >= 9) {
      _showReplyError('每个会话最多添加 9 个文件');
      return;
    }
    _setAttachmentPanel(open: false);
    try {
      if (action == 0) {
        final images = await ImagePicker().pickMultiImage();
        await _importAttachmentPaths(
          images.map((image) => image.path),
          'image',
        );
      } else if (action == 1) {
        final image = await ImagePicker().pickImage(source: ImageSource.camera);
        if (image != null) await _importAttachmentPaths([image.path], 'camera');
      } else {
        if (action == 3) {
          final useSavedFile = await showDialog<bool>(
            context: context,
            builder: (context) => AlertDialog(
              title: const Text('添加微信文件'),
              content: const Text(
                '在微信打开文件后，使用“其他应用打开”或系统分享菜单选择小七；收到后会创建一个独立会话。也可以先保存到手机，再选择已保存的文件。',
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context, false),
                  child: const Text('取消'),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(context, true),
                  child: const Text('选择已保存文件'),
                ),
              ],
            ),
          );
          if (useSavedFile != true) return;
        }
        final files = await _pickChatFiles();
        if (files.isEmpty) return;
        await _importPickedFiles(
          files.map((file) => file.xFile).toList(),
          action == 3 ? 'wechat' : 'file',
        );
      }
    } catch (error) {
      if (mounted) _showReplyError('添加失败：${error.toString()}');
    }
  }

  Future<List<PlatformFile>> _pickChatFiles() => FilePicker.pickFiles(
    type: FileType.custom,
    allowedExtensions: const [
      'jpg',
      'jpeg',
      'png',
      'webp',
      'gif',
      'heic',
      'pdf',
      'epub',
      'doc',
      'docx',
      'ppt',
      'pptx',
      'xls',
      'xlsx',
      'txt',
      'md',
      'markdown',
    ],
  );

  Future<List<PlatformFile>> _chooseFilesForReply(
    bool Function() isCurrent,
  ) async {
    if (!mounted || !isCurrent() || ModalRoute.of(context)?.isCurrent != true) {
      return const [];
    }
    _dismissComposerFocus();
    final approved = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('从手机选择文件？'),
        content: const Text('π 只能读取你选中的文件。所选文件会上传到 π，用于回答这次问题。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('选择文件'),
          ),
        ],
      ),
    );
    if (approved != true || !isCurrent()) return const [];
    final files = await _pickChatFiles();
    if (!isCurrent()) return const [];
    if (files.length > 9) throw const FormatException('一次最多选择 9 个文件');
    return files;
  }

  Future<void> _addRecentImageToDraft(
    String path,
    String assetId,
    (String?, String?) draft,
  ) async {
    if (!mounted ||
        draft != (_conversation?.id, _editingQuestion?.id) ||
        _attachments.any((item) => item.sourceAssetId == assetId)) {
      return;
    }
    await _importAttachmentPaths([path], 'image', sourceAssetIds: [assetId]);
  }

  Future<void> _importAttachmentPaths(
    Iterable<String> paths,
    String source, {
    List<String?>? sourceAssetIds,
  }) async {
    final picked = <XFile>[];
    for (final path in paths) {
      picked.add(XFile(path));
    }
    await _importPickedFiles(picked, source, sourceAssetIds: sourceAssetIds);
  }

  Future<void> _importPickedFiles(
    List<XFile> files,
    String source, {
    List<String?>? sourceAssetIds,
  }) async {
    final conversationId = _conversation?.id;
    if (conversationId == null) return;
    final editQuestionId = _editingQuestion?.id;
    var added = 0;
    var skipped = 0;
    for (var index = 0; index < files.length; index++) {
      final picked = files[index];
      if (_attachments.length >= 9) {
        skipped += 1;
        continue;
      }
      final ext = picked.name.split('.').last.toLowerCase();
      final mime = _attachmentMime(ext);
      if (mime == null) {
        skipped += 1;
        continue;
      }
      final id = '${DateTime.now().microsecondsSinceEpoch}_$added';
      _removedAttachmentIds.remove(id);
      final attachment = HomeChatAttachment(
        id: id,
        name: picked.name,
        path: '',
        mimeType: mime,
        byteLength: 0,
        source: source,
        sourceAssetId: sourceAssetIds != null && index < sourceAssetIds.length
            ? sourceAssetIds[index]
            : null,
      );
      _attachments = [..._attachments, attachment];
      if (mounted) setState(() {});
      _attachmentPreparer.markCopying(attachment);
      if (editQuestionId != null) _messageEditAddedAttachments[id] = attachment;
      final copy = _copyPickedAttachment(
        picked,
        attachment,
        conversationId: conversationId,
      );
      _attachmentCopies[id] = copy;
      unawaited(
        _finishPickedAttachmentCopy(
          copy,
          attachment,
          conversationId: conversationId,
          editQuestionId: editQuestionId,
        ),
      );
      added += 1;
    }
    if (skipped > 0 && mounted) {
      _showReplyError('已添加 $added 个，$skipped 个文件超出数量、大小或格式限制');
    }
  }

  Future<HomeChatAttachment> _copyPickedAttachment(
    XFile picked,
    HomeChatAttachment attachment, {
    required String conversationId,
  }) async {
    final byteLength = await picked.length();
    if (byteLength <= 0 || byteLength > 50 * 1024 * 1024) {
      throw const FormatException('附件为空或超过 50 MB 限制');
    }
    final root = await getApplicationSupportDirectory();
    final target = Directory(
      '${root.path}/home_chat_attachments/$conversationId',
    )..createSync(recursive: true);
    final safeName = picked.name.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
    final filePath = '${target.path}/${attachment.id}_$safeName';
    final file = File(filePath);
    if (picked.path.isNotEmpty && await File(picked.path).exists()) {
      await File(picked.path).copy(filePath);
    } else {
      final bytes = await picked.readAsBytes();
      if (bytes.length != byteLength) {
        throw const FormatException('附件读取不完整，请重新选择');
      }
      await file.writeAsBytes(bytes, flush: true);
    }
    if (await file.length() != byteLength) {
      try {
        await file.delete();
      } catch (_) {}
      throw const FormatException('附件复制不完整，请重试');
    }
    return attachment.copyWith(path: filePath, byteLength: byteLength);
  }

  Future<void> _finishPickedAttachmentCopy(
    Future<HomeChatAttachment> copy,
    HomeChatAttachment placeholder, {
    required String conversationId,
    required String? editQuestionId,
  }) async {
    try {
      final stable = await copy;
      if (_removedAttachmentIds.contains(stable.id)) {
        try {
          await File(stable.path).delete();
        } catch (_) {}
        return;
      }
      if (mounted &&
          _conversation?.id == conversationId &&
          _editingQuestion?.id == editQuestionId &&
          _attachments.any((item) => item.id == stable.id)) {
        _attachments = _attachments
            .map((item) => item.id == stable.id ? stable : item)
            .toList(growable: false);
        if (editQuestionId != null) {
          _messageEditAddedAttachments[stable.id] = stable;
        }
        setState(() {});
        if (_cancelledAttachmentPreparations.contains(stable.id)) {
          _attachmentPreparer.markStopped(stable);
        } else {
          _attachmentPreparer.start(stable);
        }
        if (editQuestionId == null) await _persistAttachments();
      } else if (editQuestionId == null) {
        await _persistAttachmentForConversation(conversationId, stable);
      } else {
        try {
          await File(stable.path).delete();
        } catch (_) {}
      }
    } on Object catch (error) {
      if (_removedAttachmentIds.contains(placeholder.id)) return;
      _attachmentPreparer.markCopyFailure(placeholder, error);
      if (mounted && _conversation?.id == conversationId) {
        final message = error is FormatException
            ? error.message
            : '无法读取所选文件，请重新选择';
        _showReplyError('附件准备失败：$message');
      }
    }
  }

  Future<void> _persistAttachmentForConversation(
    String conversationId,
    HomeChatAttachment attachment,
  ) async {
    if (_removedAttachmentIds.contains(attachment.id)) return;
    final preferences = await SharedPreferences.getInstance();
    final key = 'home-chat-draft-attachments:$conversationId';
    final saved = <HomeChatAttachment>[];
    final raw = preferences.getString(key);
    if (raw != null) {
      try {
        saved.addAll(
          (jsonDecode(raw) as List)
              .map(HomeChatAttachment.fromJson)
              .where((item) => item.id != attachment.id && item.exists),
        );
      } on Object {
        saved.clear();
      }
    }
    if (!saved.any((item) => item.id == attachment.id) && saved.length < 9) {
      saved.add(attachment);
    }
    await preferences.setString(
      key,
      jsonEncode(saved.map((item) => item.toJson()).toList()),
    );
  }

  void _cancelAttachmentPreparation(HomeChatAttachment attachment) {
    if (_attachmentPreparer.states.value[attachment.id]?.ready != true) {
      _cancelledAttachmentPreparations.add(attachment.id);
    }
    _attachmentPreparer.cancel(attachment.id);
    if (_attachmentPreparer.states.value[attachment.id]?.phase == 'copying') {
      _attachmentPreparer.markStopped(attachment);
    }
  }

  Future<HomeChatAttachment> _prepareAttachment(
    HomeChatAttachment attachment, {
    bool Function()? isCancelled,
  }) async {
    _cancelledAttachmentPreparations.remove(attachment.id);
    final stable = attachment.path.isEmpty
        ? await (_attachmentCopies[attachment.id] ??
              Future<HomeChatAttachment>.value(attachment))
        : attachment;
    if (isCancelled?.call() == true ||
        _cancelledAttachmentPreparations.contains(attachment.id)) {
      throw const FormatException('已停止识别附件');
    }
    return _attachmentPreparer.prepare(stable, isCancelled: isCancelled);
  }

  Future<void> _removeAttachment(HomeChatAttachment attachment) async {
    if (attachment.isAnnotationExplanation) {
      final updated = [
        for (final annotation in _annotations)
          annotation.copyWith(
            explanationImageIds: [
              for (final id in annotation.explanationImageIds)
                if (id != attachment.id) id,
            ],
          ),
      ];
      _applyAnnotations(
        updated
            .where(
              (annotation) =>
                  annotation.isImage ||
                  annotation.comment.trim().isNotEmpty ||
                  annotation.explanationImageIds.isNotEmpty,
            )
            .toList(),
      );
      return;
    }
    _annotations = _annotations
        .where((a) => a.attachmentId != attachment.id)
        .toList();
    final conversation = _conversation;
    final wasEditing = _editingQuestion != null;
    final isPending =
        _pendingAnnotationBatch?.attachments.any(
          (item) => item.id == attachment.id && item.path == attachment.path,
        ) ??
        false;
    if (!isPending) {
      _removedAttachmentIds.add(attachment.id);
      _cancelAttachmentPreparation(attachment);
    }
    _attachments = _attachments
        .where((item) => item.id != attachment.id)
        .toList();
    final isNewEditAttachment =
        wasEditing &&
        _messageEditAddedAttachments.remove(attachment.id) != null;
    if (mounted) setState(() {});
    await _persistAttachments();
    if (wasEditing && !isNewEditAttachment) return;
    final retained = await _retainedChatAttachments(conversation);
    if (attachment.path.isNotEmpty &&
        !retained.any((item) => item.path == attachment.path)) {
      try {
        await File(attachment.path).delete();
      } on FileSystemException {
        // The file may already have been removed.
      }
    }
    final drawingPath = attachment.drawingDraftPath;
    if (drawingPath != null &&
        !retained.any(
          (item) =>
              item.drawingDraftPath == drawingPath &&
              item.drawingDraftScope == attachment.drawingDraftScope,
        )) {
      await _deleteDrawingDrafts(conversation?.id ?? '', [attachment]);
    }
  }

  Future<List<HomeChatAttachment>> _retainedChatAttachments(
    AiConversationRecord? conversation,
  ) async {
    final saved = conversation == null
        ? null
        : await _historyService.get(conversation.id);
    return [
      ...?conversation?.nodes.expand((node) => node.attachments),
      ...?saved?.nodes.expand((node) => node.attachments),
      if (conversation != null && _conversation?.id == conversation.id) ...[
        ..._conversation!.nodes.expand((node) => node.attachments),
        ..._attachments,
        ...?_attachmentsBeforeMessageEdit,
        ...?_pendingAnnotationBatch?.attachments,
      ],
    ];
  }

  Future<void> _openDrawingBoard({HomeChatAttachment? editing}) async {
    final conversation = _conversation;
    if (conversation == null) return;
    if (editing == null && _attachments.length >= 9) {
      _showReplyError('每个会话最多添加 9 个文件');
      return;
    }
    if (editing != null &&
        (!editing.isEditableImage ||
            !_attachments.any((attachment) => attachment.id == editing.id))) {
      return;
    }
    _dismissComposerFocus();
    final accountScope =
        editing?.drawingDraftScope ?? await _currentDrawingAccountScope();
    if (!mounted || _conversation?.id != conversation.id) return;
    final draftStore = HomeChatDrawingDraftStore(accountScope: accountScope);
    // The drawing route is a transparent overlay. Keep the home composer
    // layout locked while its text field owns the IME; otherwise the home
    // Scaffold sees the keyboard inset and shifts the composer underneath the
    // already-fixed drawing card.
    if (!_keyboardOverlayLayoutLocked && mounted) {
      setState(() => _keyboardOverlayLayoutLocked = true);
    }
    HomeChatDrawingResult? result;
    try {
      result = await Navigator.of(context).push<HomeChatDrawingResult>(
        PageRouteBuilder<HomeChatDrawingResult>(
          opaque: false,
          barrierDismissible: false,
          transitionDuration: Duration.zero,
          reverseTransitionDuration: Duration.zero,
          pageBuilder: (_, _, _) => DrawingBoardPage(
            conversationId: conversation.id,
            accountScope: accountScope,
            draftPath: editing?.drawingDraftPath,
            draftStore: draftStore,
          ),
          transitionsBuilder: (_, _, _, child) => child,
        ),
      );
    } finally {
      _releaseKeyboardOverlayLayoutLockSafely();
    }
    if (result == null) return;
    final completedResult = result;
    Future<void> restoreDraftForRecovery() async {
      try {
        await draftStore.reactivate(conversation.id, completedResult.draftPath);
      } catch (_) {}
    }

    if (!mounted || _conversation?.id != conversation.id) {
      await restoreDraftForRecovery();
      return;
    }
    if (completedResult.pngBytes.length > 5 * 1024 * 1024) {
      _showReplyError('绘图图片超过 5 MB，请缩小底图后重试');
      await restoreDraftForRecovery();
      return;
    }
    final id =
        editing?.id ?? 'drawing_${DateTime.now().microsecondsSinceEpoch}';
    File? file;
    File? tempFile;
    List<HomeChatAttachment>? previousAttachments;
    try {
      final root = await getApplicationSupportDirectory();
      final target = Directory(
        '${root.path}/home_chat_attachments/${conversation.id}',
      );
      await target.create(recursive: true);
      file = File(
        '${target.path}/${id}_${DateTime.now().microsecondsSinceEpoch}.png',
      );
      tempFile = File('${file.path}.tmp');
      await tempFile.writeAsBytes(completedResult.pngBytes, flush: true);
      await tempFile.rename(file.path);

      if (!mounted || _conversation?.id != conversation.id) {
        await file.delete();
        await restoreDraftForRecovery();
        return;
      }

      final updated = HomeChatAttachment(
        id: id,
        name: '绘图.png',
        path: file.path,
        mimeType: 'image/png',
        byteLength: completedResult.pngBytes.length,
        source: 'drawing',
        drawingDraftPath: completedResult.draftPath,
        drawingDraftScope: accountScope,
      );
      previousAttachments = _attachments;
      if (editing != null) _cancelAttachmentPreparation(editing);
      if (editing == null) {
        _attachments = [..._attachments, updated];
        if (_editingQuestion != null) {
          _messageEditAddedAttachments[id] = updated;
        }
      } else {
        _attachments = _attachments
            .map(
              (attachment) =>
                  attachment.id == editing.id ? updated : attachment,
            )
            .toList(growable: false);
      }
      if (mounted) setState(() {});
      _attachmentPreparer.start(updated);
      await _persistAttachments();
      try {
        await draftStore.finish(conversation.id, completedResult.draftPath);
      } catch (error) {
        _showReplyError('绘图已加入输入框，草稿清理失败：$error');
      }
      final oldPath = editing?.path;
      if (oldPath != null && oldPath != file.path) {
        try {
          final retained = await _retainedChatAttachments(conversation);
          if (!retained.any((item) => item.path == oldPath)) {
            await File(oldPath).delete();
          }
        } catch (_) {}
      }
    } catch (error) {
      if (previousAttachments != null) {
        _attachments = previousAttachments;
        if (mounted) setState(() {});
      }
      if (file != null && await file.exists()) {
        try {
          await file.delete();
        } catch (_) {}
      }
      if (tempFile != null && await tempFile.exists()) {
        try {
          await tempFile.delete();
        } catch (_) {}
      }
      await restoreDraftForRecovery();
      _showReplyError('保存绘图图片失败：$error');
    }
  }

  Future<bool> _loadAnnotationDraft(String conversationId) async {
    final epoch = _annotationDraftEpoch;
    await _annotationSaveQueue.catchError((Object _) {});
    final scope = await _currentDrawingAccountScope();
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString('home-chat-annotations:$scope:$conversationId');
    if (!mounted ||
        epoch != _annotationDraftEpoch ||
        _conversation?.id != conversationId) {
      return false;
    }
    try {
      final decoded = raw == null ? const [] : jsonDecode(raw);
      final values =
          (decoded is Map ? decoded['annotations'] as List : decoded as List)
              .map(ChatAnnotation.fromJson)
              .where(
                (a) =>
                    a.isImage ||
                    (a.quote.isNotEmpty &&
                        (a.comment.trim().isNotEmpty ||
                            a.explanationImageIds.isNotEmpty)),
              )
              .toList();
      final images = decoded is Map
          ? (decoded['images'] as List? ?? const [])
                .map(HomeChatAttachment.fromJson)
                .where((item) => item.isAnnotationExplanation && item.isImage)
          : const <HomeChatAttachment>[];
      final known = values.map((annotation) => annotation.id).toSet();
      final pending = decoded is Map && decoded['pending'] is Map
          ? AiConversationMessage.fromJson(
              Map<String, dynamic>.from(decoded['pending'] as Map),
            )
          : null;
      setState(() {
        _annotations = [
          ...values,
          ..._annotations.where((a) => a.isImage && !known.contains(a.id)),
        ];
        _attachments = [
          ..._attachments.where((item) => !item.isAnnotationExplanation),
          ...images,
        ];
        _pendingAnnotationBatch = pending;
        _pendingAnnotationBatchScope = pending == null ? null : scope;
      });
      if (pending != null) {
        final draftRecord = decoded as Map;
        final rawAttachments = draftRecord['draft_attachments'] as List?;
        if (rawAttachments != null) {
          _attachments = rawAttachments
              .map(HomeChatAttachment.fromJson)
              .toList();
        } else {
          _attachments = [
            ..._attachments,
            ...pending.attachments.where(
              (item) => !_attachments.any((current) => current.id == item.id),
            ),
          ];
        }
        if (_composerController.messageText.trim().isEmpty &&
            !_composerController.hasExplicitCapability) {
          final draftComposer = draftRecord['draft_composer'];
          final metadata = draftComposer is Map
              ? draftComposer['capability']
              : null;
          _composerController.setMessage(
            draftComposer is Map
                ? draftComposer['text'] as String? ?? ''
                : pending.displayText ?? '',
            draftComposer is Map
                ? (metadata is Map ? Map<String, Object?>.from(metadata) : null)
                : pending.capabilityTagOrigin == 'explicit'
                ? pending.capabilityMetadata
                : null,
            isExplicit: draftComposer is Map
                ? draftComposer['explicit'] == true
                : pending.capabilityTagOrigin == 'explicit',
          );
        }
        _finishAnsweredAnnotationBatch();
        return true;
      }
    } on FormatException {
      _showReplyError('注释草稿无法读取');
    } on TypeError {
      _showReplyError('注释草稿无法读取');
    }
    return false;
  }

  Future<void> _persistAnnotationDraft({
    String? accountScope,
    Future<void>? waitFor,
  }) {
    final id = _conversation?.id;
    if (id == null || _editingQuestion != null) return Future<void>.value();
    final values = _annotations.map((a) => a.toJson()).toList();
    final images = _attachments
        .where((attachment) => attachment.isAnnotationExplanation)
        .map((attachment) => attachment.toJson())
        .toList();
    final pending = _pendingAnnotationBatch?.toJson();
    final batchAttachments = pending == null
        ? null
        : _attachments.map((item) => item.toJson()).toList();
    final batchComposer = pending == null
        ? null
        : {
            'text': _composerController.messageText,
            'capability': _composerController.messageMetadata(),
            'explicit': _composerController.hasExplicitCapability,
          };
    final retainedScope = accountScope ?? _pendingAnnotationBatchScope;
    final scope = retainedScope == null
        ? _currentDrawingAccountScope()
        : Future.value(retainedScope);
    return _annotationSaveQueue =
        Future.wait<void>([
          _annotationSaveQueue.catchError((Object _) {}),
          ?waitFor,
        ]).then((_) async {
          final key = 'home-chat-annotations:${await scope}:$id';
          final prefs = await SharedPreferences.getInstance();
          if (!await prefs.setString(
            key,
            jsonEncode({
              'annotations': values,
              'images': images,
              'pending': ?pending,
              'draft_attachments': ?batchAttachments,
              'draft_composer': ?batchComposer,
            }),
          )) {
            throw StateError('注释草稿保存失败');
          }
        });
  }

  Future<void> _applyFileAnnotations(
    Set<String> replaced,
    List<ChatAnnotation> comments,
  ) async {
    final conversationId = _conversation?.id;
    if (conversationId == null || _editingQuestion != null) {
      throw StateError('请先退出消息编辑');
    }
    final before = _annotations;
    final updated = [
      for (final old in before)
        if (!replaced.contains(old.id)) old,
      ...comments,
    ];
    ++_annotationDraftEpoch;
    setState(() => _annotations = updated);
    try {
      await _persistAnnotationDraft();
    } on Object {
      if (mounted &&
          _conversation?.id == conversationId &&
          identical(_annotations, updated)) {
        setState(() => _annotations = before);
      }
      rethrow;
    }
  }

  void _applyAnnotations(List<ChatAnnotation> values) {
    ++_annotationDraftEpoch;
    final conversation = _conversation;
    final referenced = values.expand((a) => a.explanationImageIds).toSet();
    final discarded = _attachments
        .where(
          (item) =>
              item.isAnnotationExplanation && !referenced.contains(item.id),
        )
        .toList(growable: false);
    setState(() {
      _annotations = List.of(values);
      _attachments = _attachments
          .where((item) => !discarded.contains(item))
          .map((item) {
            if (item.originalImagePath == null) return item;
            final comments = values
                .where((a) => a.attachmentId == item.id)
                .toList();
            final changed =
                jsonEncode(comments.map((a) => a.toJson()).toList()) !=
                jsonEncode(
                  item.imageAnnotations.map((a) => a.toJson()).toList(),
                );
            return item.copyWith(
              imageAnnotations: comments,
              annotationSnapshotDirty: item.annotationSnapshotDirty || changed,
            );
          })
          .toList();
    });
    unawaited(
      _persistAnnotationDraft()
          .then((_) async {
            if (conversation == null || discarded.isEmpty) return;
            final historyFiles = (await _retainedChatAttachments(
              conversation,
            )).map((item) => item.path).toSet();
            for (final item in discarded) {
              if (historyFiles.contains(item.path) ||
                  _attachments.any((value) => value.path == item.path))
                continue;
              try {
                await File(item.path).delete();
              } on FileSystemException {
                // The file may already have been removed.
              }
            }
          })
          .catchError((Object _) {
            if (mounted) _showReplyError('注释草稿保存失败，请重试');
          }),
    );
    unawaited(
      _persistAttachments().catchError((Object _) {
        if (mounted) _showReplyError('附件注释保存失败，请重试');
      }),
    );
  }

  Future<void> _annotateText(
    ChatAnnotation annotation,
    Offset anchor, {
    Rect? Function()? resolveAnchor,
  }) async {
    if (_pendingAnnotationBatch != null && (_isGenerating || _sendLocked))
      return;
    if (_editingQuestion != null) {
      _showReplyError('请先完成当前消息修改');
      return;
    }
    final conversationId = _conversation?.id;
    if (conversationId == null) return;
    final existing = _annotations
        .where((a) => a.id == annotation.id)
        .firstOrNull;
    final updated = await _editAnnotationDraft(
      existing ?? annotation,
      resolveAnchor: resolveAnchor,
    );
    if (!mounted || _conversation?.id != conversationId || updated == null) {
      return;
    }
    _applyAnnotations([
      for (final a in _annotations)
        if (a.id == annotation.id) updated else a,
      if (existing == null) updated,
    ]);
  }

  Future<ChatAnnotation?> _editAnnotationDraft(
    ChatAnnotation annotation, {
    BuildContext? editorContext,
    Rect? Function()? resolveAnchor,
  }) async {
    if (annotation.isImage) {
      final value = await _showAnnotationComment(
        initialText: annotation.comment,
        anchor: Offset.zero,
        editorContext: editorContext,
        dockToKeyboard: true,
        requireText: false,
      );
      return value == null ? null : annotation.copyWith(comment: value);
    }
    final conversationId = _conversation?.id;
    final sessionRevision = CapabilityCloudSync.instance.emailSessionRevision;
    final revision = sessionRevision.value;
    final scope = await _currentDrawingAccountScope();
    if (!mounted ||
        conversationId == null ||
        _conversation?.id != conversationId ||
        sessionRevision.value != revision)
      return null;
    if (_editingQuestion == null &&
        _pendingAnnotationBatch != null &&
        _pendingAnnotationBatchScope != scope) {
      _showReplyError('请切换到原账号编辑待发注释');
      return null;
    }
    final imagesById = {for (final item in _attachments) item.id: item};
    final existing = [
      for (final id in annotation.explanationImageIds)
        if (imagesById[id] case final item?) item,
    ];
    if (existing.any((item) => !_canViewDraftExplanation(item, scope))) {
      _showReplyError('解释图属于原账号，请切换到原账号再编辑');
      return null;
    }
    _dismissAnnotationComment?.call();
    final epoch = ++_annotationCommentEpoch;
    if (!_keyboardOverlayLayoutLocked ||
        _unlockKeyboardOverlayLayoutAfterImeHides) {
      _annotationCommentOwnsLayoutLock = true;
    }
    _unlockKeyboardOverlayLayoutAfterImeHides = false;
    setState(() {
      _keyboardOverlayLayoutLocked = true;
      _textAnnotationEditorVisible = resolveAnchor != null;
    });
    final staged = <HomeChatAttachment>[];
    var retained = const <HomeChatAttachment>[];
    bool isCurrentEditor() =>
        mounted &&
        epoch == _annotationCommentEpoch &&
        _conversation?.id == conversationId &&
        sessionRevision.value == revision;
    try {
      final imageLimit = min(
        ChatAnnotation.maxExplanationImages,
        max(existing.length, 9 - _attachments.length + existing.length),
      );
      final result = await showChatAnnotationComposer(
        editorContext ?? context,
        initialText: annotation.comment,
        quote: annotation.quote,
        resolveAnchor: resolveAnchor,
        scrollPosition:
            resolveAnchor != null && _messagesScrollController.hasClients
            ? _messagesScrollController.position
            : null,
        initialImages: existing,
        imageLimit: imageLimit,
        guardContent: (child) => guardPrivateAnnotationContent(revision, child),
        onDismissReady: (dismiss) => _dismissAnnotationComment = dismiss,
        onImportImages: (files, limit) async {
          final selected = <HomeChatAttachment>[];
          try {
            if (!isCurrentEditor() ||
                await _currentDrawingAccountScope() != scope) {
              return selected;
            }
            for (final file in files.take(limit)) {
              if (!isCurrentEditor()) break;
              final mime = _attachmentMime(
                file.name.split('.').last.toLowerCase(),
              );
              if (mime == null || !mime.startsWith('image/')) {
                _showReplyError('所选图片格式不受支持');
                continue;
              }
              try {
                final photo = HomeChatAttachment(
                  id: CapabilityCloudSync.newTaskId(),
                  name: file.name,
                  path: '',
                  mimeType: mime,
                  byteLength: 0,
                  source: HomeChatAttachment.annotationExplanationSource,
                );
                final stable = await _copyPickedAttachment(
                  file,
                  scope == 'local' ? photo : photo.bindExplanationOwner(scope),
                  conversationId: conversationId,
                );
                if (!isCurrentEditor()) {
                  await File(stable.path).delete();
                  return selected;
                }
                staged.add(stable);
                selected.add(stable);
              } on Object {
                if (isCurrentEditor()) _showReplyError('有一张解释图无法读取，请重新选择');
              }
            }
            if (files.length > limit && isCurrentEditor()) {
              _showReplyError('本条最多添加三张解释图，当前发送最多九个附件');
            }
          } on Object {
            if (isCurrentEditor()) _showReplyError('图片添加失败，请重试');
          }
          return selected;
        },
      );
      if (result == null ||
          !mounted ||
          _conversation?.id != conversationId ||
          await _currentDrawingAccountScope() != scope ||
          !mounted ||
          sessionRevision.value != revision)
        return null;
      retained = result.images;
      final ids = _attachments.map((item) => item.id).toSet();
      _attachments = [
        ..._attachments,
        ...retained.where((item) => !ids.contains(item.id)),
      ];
      if (_editingQuestion != null) {
        for (final item in retained.where((item) => !ids.contains(item.id))) {
          _messageEditAddedAttachments[item.id] = item;
        }
      }
      return annotation.copyWith(
        comment: result.comment,
        explanationImageIds: retained.map((item) => item.id).toList(),
      );
    } finally {
      if (epoch == _annotationCommentEpoch) {
        ++_annotationCommentEpoch;
        _dismissAnnotationComment = null;
        if (mounted) setState(() => _textAnnotationEditorVisible = false);
        if (_annotationCommentOwnsLayoutLock) {
          _annotationCommentOwnsLayoutLock = false;
          _releaseKeyboardOverlayLayoutLockSafely();
        }
      }
      for (final item in staged.where((item) => !retained.contains(item))) {
        try {
          await File(item.path).delete();
        } on FileSystemException {
          // Cancelled copies need no durable reference.
        }
      }
    }
  }

  Future<String?> _showAnnotationComment({
    required String initialText,
    required Offset anchor,
    BuildContext? editorContext,
    Rect? Function()? resolveAnchor,
    ScrollPosition? scrollPosition,
    bool dockToKeyboard = false,
    bool requireText = true,
    String? quote,
  }) async {
    _dismissAnnotationComment?.call();
    final epoch = ++_annotationCommentEpoch;
    if (!_keyboardOverlayLayoutLocked ||
        _unlockKeyboardOverlayLayoutAfterImeHides) {
      _annotationCommentOwnsLayoutLock = true;
    }
    _unlockKeyboardOverlayLayoutAfterImeHides = false;
    setState(() {
      _keyboardOverlayLayoutLocked = true;
      _textAnnotationEditorVisible = !dockToKeyboard;
    });
    try {
      return await showChatAnnotationComment(
        editorContext ?? context,
        initialText: initialText,
        anchor: anchor,
        resolveAnchor: resolveAnchor,
        scrollPosition: scrollPosition,
        dockToKeyboard: dockToKeyboard,
        requireText: requireText,
        quote: quote,
        onDismissReady: (dismiss) => _dismissAnnotationComment = dismiss,
      );
    } finally {
      if (epoch == _annotationCommentEpoch) {
        _dismissAnnotationComment = null;
        if (mounted) setState(() => _textAnnotationEditorVisible = false);
        if (_annotationCommentOwnsLayoutLock) {
          _annotationCommentOwnsLayoutLock = false;
          _releaseKeyboardOverlayLayoutLockSafely();
        }
      }
    }
  }

  bool _canViewDraftExplanation(HomeChatAttachment item, String scope) =>
      item.isAnnotationExplanation &&
      (item.belongsToExplanationOwner(scope) ||
          (item.annotationOwnerScope == null &&
              _editingQuestion?.attachments.any(
                    (stored) => stored.id == item.id,
                  ) !=
                  true));

  Future<void> _reviewAnnotations() async {
    if (_pendingAnnotationBatch != null && (_isGenerating || _sendLocked))
      return;
    final id = _conversation?.id;
    final editingId = _editingQuestion?.id;
    final sessionRevision = CapabilityCloudSync.instance.emailSessionRevision;
    final revision = sessionRevision.value;
    final scope = await _currentDrawingAccountScope();
    if (!mounted ||
        _conversation?.id != id ||
        _editingQuestion?.id != editingId ||
        sessionRevision.value != revision)
      return;
    await showChatAnnotationReview(
      context,
      annotations: _annotations,
      guardContent: (child) => guardPrivateAnnotationContent(revision, child),
      explanationImages: () => _attachments
          .where(
            (item) =>
                sessionRevision.value == revision &&
                _canViewDraftExplanation(item, scope),
          )
          .toList(),
      onEditAnnotation: (sheetContext, annotation) =>
          _editAnnotationDraft(annotation, editorContext: sheetContext),
      onChanged: (values) {
        if (mounted &&
            _conversation?.id == id &&
            _editingQuestion?.id == editingId) {
          _applyAnnotations(values);
        }
      },
    );
  }

  Future<void> _openPendingImage(
    HomeChatAttachment attachment, {
    bool fullScreenPreview = false,
  }) async {
    final images = _attachments
        .where((a) => a.isEditableImage && a.path.isNotEmpty)
        .map((a) => ChatImageSource.fromAttachment(a, pending: true))
        .toList();
    final index = images.indexWhere((a) => a.id == attachment.id);
    if (index >= 0) {
      await _openImageGallery(
        images,
        index,
        fullScreenPreview: fullScreenPreview,
      );
    }
  }

  Future<void> _openImageGallery(
    List<ChatImageSource> images,
    int index, {
    bool fullScreenPreview = false,
  }) async {
    final id = _conversation?.id;
    if (id == null || images.isEmpty) return;
    _dismissComposerFocus();
    final scope = await _currentDrawingAccountScope();
    if (!mounted || _conversation?.id != id) return;
    await Navigator.of(context).push<void>(
      PageRouteBuilder<void>(
        transitionDuration: Duration.zero,
        reverseTransitionDuration: Duration.zero,
        pageBuilder: (_, _, _) => ChatImageGallery(
          fullScreenPreview: fullScreenPreview,
          images: images,
          initialIndex: index,
          conversationId: id,
          accountScope: scope,
          onComplete: (edits) => _stageImageEdits(id, scope, edits),
        ),
      ),
    );
  }

  Future<void> _stageImageEdits(
    String conversationId,
    String scope,
    List<ChatImageEdit> edits,
  ) async {
    if (!mounted ||
        _conversation?.id != conversationId ||
        await _currentDrawingAccountScope() != scope) {
      throw StateError('会话或账号已变化，编辑尚未提交');
    }
    if (_editingQuestion != null) throw StateError('请先完成当前消息修改');
    if (_attachments.length + edits.where((e) => !e.source.pending).length >
        9) {
      throw StateError('最多添加 9 个附件，请先移除部分附件；本次编辑已保留');
    }
    final previous = _attachments;
    final previousAnnotations = _annotations;
    final created = <File>[];
    try {
      final root = await getApplicationSupportDirectory();
      final safeId = conversationId.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
      final directory = Directory(
        '${root.path}/home_chat_image_edits/$scope/$safeId',
      );
      await directory.create(recursive: true);
      var updated = List<HomeChatAttachment>.of(previous);
      var annotations = List<ChatAnnotation>.of(previousAnnotations);
      for (final edit in edits) {
        if (edit.source.attachment?.isAnnotationExplanation == true) {
          throw StateError('请在注释输入框中更换解释图');
        }
        final id = edit.source.pending
            ? edit.source.id
            : 'image_${DateTime.now().microsecondsSinceEpoch}';
        if (edit.source.pending &&
            !updated.any((a) => a.id == id && a.isEditableImage)) {
          throw StateError('待发送图片已被移除');
        }
        final stem =
            '${directory.path}/${DateTime.now().microsecondsSinceEpoch}';
        Future<File> write(String suffix, Uint8List bytes) async {
          final file = File('$stem.$suffix');
          final temp = File('${file.path}.tmp');
          created.add(temp);
          await temp.writeAsBytes(bytes, flush: true);
          await temp.rename(file.path);
          created.add(file);
          return file;
        }

        final original = await write('original', edit.originalBytes);
        final clean = await write('working', edit.imageBytes);
        final comments = edit.annotations
            .map((a) => a.copyWith(attachmentId: id))
            .toList();
        final png = await renderChatAnnotatedImage(edit.imageBytes, comments);
        if (png.length > 5 * 1024 * 1024) {
          throw StateError('标注图片超过 5 MB，请简化标注后重试');
        }
        final image = await write('png', png);
        final base = edit.source.name
            .replaceAll(RegExp(r'[\\/:*?"<>|\u0000-\u001F]'), '_')
            .replaceFirst(RegExp(r'\.[^.]+$'), '');
        final attachment = HomeChatAttachment(
          id: id,
          name: '标注_$base.png',
          path: image.path,
          mimeType: 'image/png',
          byteLength: png.length,
          source: 'drawing',
          sourceAssetId: edit.source.pending
              ? edit.source.attachment?.sourceAssetId
              : null,
          originalImagePath: original.path,
          originalImageName: edit.source.name,
          annotationImagePath: clean.path,
          imageAnnotations: comments,
          drawingDraftPath: edit.drawingDraftPath,
          drawingDraftScope: scope,
        );
        if (edit.source.pending) {
          updated = updated.map((a) => a.id == id ? attachment : a).toList();
        } else {
          updated.add(attachment);
        }
        annotations = [
          ...annotations.where((a) => a.attachmentId != id),
          ...comments,
        ];
      }
      if (!mounted ||
          _conversation?.id != conversationId ||
          await _currentDrawingAccountScope() != scope) {
        throw StateError('会话或账号已变化，编辑尚未提交');
      }
      setState(() {
        _attachments = updated;
        _annotations = annotations;
      });
      await _persistAttachments();
      for (final edit in edits) {
        if (edit.source.pending && edit.source.attachment != null) {
          _cancelAttachmentPreparation(edit.source.attachment!);
        }
      }
      for (final a in updated.where((a) => !previous.contains(a))) {
        _attachmentPreparer.start(a);
      }
    } catch (_) {
      if (mounted && _conversation?.id == conversationId) {
        setState(() {
          _attachments = previous;
          _annotations = previousAnnotations;
        });
        try {
          await _persistAttachments();
        } catch (_) {}
      }
      for (final file in created.reversed) {
        try {
          if (await file.exists()) await file.delete();
        } catch (_) {}
      }
      rethrow;
    }
  }

  Future<void> _refreshAnnotationSnapshots(
    List<HomeChatAttachment> snapshot,
  ) async {
    final id = _conversation?.id;
    for (final attachment in snapshot.toList()) {
      if (!attachment.annotationSnapshotDirty) continue;
      final bytes = await File(
        attachment.annotationImagePath ?? attachment.path,
      ).readAsBytes();
      final png = await renderChatAnnotatedImage(
        bytes,
        attachment.imageAnnotations,
      );
      if (png.length > 5 * 1024 * 1024) throw StateError('标注图片超过 5 MB');
      final file = File(
        '${attachment.path}.${DateTime.now().microsecondsSinceEpoch}.png',
      );
      await file.writeAsBytes(png, flush: true);
      if (!mounted ||
          _conversation?.id != id ||
          !_attachments.any((a) => a.hasSameDraftMaterial(attachment))) {
        await file.delete();
        throw const FormatException('注释已更改，请重新发送');
      }
      _cancelAttachmentPreparation(attachment);
      final refreshed = attachment.copyWith(
        path: file.path,
        byteLength: png.length,
        remoteAttachmentId: null,
        contentHash: '',
        annotationSnapshotDirty: false,
      );
      snapshot[snapshot.indexOf(attachment)] = refreshed;
      setState(
        () => _attachments = _attachments
            .map((a) => a.id == attachment.id ? refreshed : a)
            .toList(),
      );
      await _persistAttachments();
    }
  }

  Future<void> _deleteDrawingDrafts(
    String conversationId,
    Iterable<HomeChatAttachment> attachments,
  ) async {
    for (final attachment in attachments) {
      if (attachment.originalImagePath != null) continue;
      final path = attachment.drawingDraftPath;
      if (path == null) continue;
      try {
        await HomeChatDrawingDraftStore(
          accountScope: attachment.drawingDraftScope ?? 'local',
        ).delete(conversationId, path);
      } catch (_) {}
    }
  }

  String? _attachmentMime(String extension) => switch (extension) {
    'jpg' || 'jpeg' => 'image/jpeg',
    'png' => 'image/png',
    'webp' => 'image/webp',
    'gif' => 'image/gif',
    'heic' => 'image/heic',
    'pdf' => 'application/pdf',
    'epub' => 'application/epub+zip',
    'doc' => 'application/msword',
    'docx' =>
      'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
    'ppt' => 'application/vnd.ms-powerpoint',
    'pptx' =>
      'application/vnd.openxmlformats-officedocument.presentationml.presentation',
    'xls' => 'application/vnd.ms-excel',
    'xlsx' =>
      'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
    'txt' => 'text/plain',
    'md' || 'markdown' => 'text/markdown',
    _ => null,
  };

  void _setComposerExpanded(bool expanded) {
    if (_composerExpanded == expanded) return;
    _transitionComposerSize(() {
      if (expanded) {
        _attachmentPanelOpen = false;
        _attachmentPanelPending = false;
        _spaceMenuOpen = false;
      }
      _composerExpanded = expanded;
      if (expanded) _showScrollToBottom = false;
    });
  }

  void _transitionComposerSize(VoidCallback update) {
    _composerExpansionTimer?.cancel();
    setState(() {
      update();
      _composerSizeTransitioning = true;
    });
    _composerExpansionTimer = Timer(const Duration(milliseconds: 220), () {
      _composerExpansionTimer = null;
      if (!mounted) return;
      setState(() => _composerSizeTransitioning = false);
    });
  }

  void _setAttachmentPanel({required bool open, bool pending = false}) {
    if (_attachmentPanelOpen == open && _attachmentPanelPending == pending) {
      return;
    }
    setState(() {
      _attachmentPanelOpen = open;
      _attachmentPanelPending = pending;
    });
  }

  void _onMessagesScrolled() {
    if (!_messagesScrollController.hasClients) return;
    if (_latestScrollAnimating ||
        _scrollToBottomAnimating ||
        _userScrollingMessages)
      return;
    final position = _messagesScrollController.position;
    final atBottom = position.extentBefore <= 1;
    _followLatestMessage = atBottom;
  }

  void _onReplyBodyOverflowChanged(bool overflows) {
    _replyBodyOverflowsMessageCanvas = overflows;
    final shouldShow =
        overflows && !_scrollToBottomAnimating && !_composerExpanded;
    if (_showScrollToBottom == shouldShow || !mounted) return;
    setState(() => _showScrollToBottom = shouldShow);
  }

  bool _onMessagesScrollNotification(ScrollNotification notification) {
    if (notification.depth != 0) return false;
    if (notification is ScrollStartNotification &&
        notification.dragDetails != null) {
      _latestScrollEpoch++;
      _latestScrollAnimating = false;
      _scrollToBottomAnimating = false;
      _userScrollingMessages = true;
      _followLatestMessage = false;
    } else if (notification is ScrollEndNotification &&
        _userScrollingMessages) {
      _userScrollingMessages = false;
      _onMessagesScrolled();
    }
    return false;
  }

  void _onMessagesMetricsChanged(ScrollMetrics metrics) {
    if (metrics.axis == Axis.vertical &&
        _isGenerating &&
        _followLatestMessage &&
        !_userScrollingMessages &&
        !_scrollToBottomAnimating &&
        metrics.extentBefore > 1) {
      _scrollToLatest(requireFollow: true);
    }
  }

  void _scrollToLatest({bool immediate = false, bool requireFollow = false}) {
    if (!requireFollow) _forgetReadingPosition();
    _latestScrollImmediate = _latestScrollImmediate || immediate;
    _latestScrollRequiresFollow = _latestScrollRequiresFollow || requireFollow;
    if (_latestScrollScheduled) return;
    _latestScrollScheduled = true;
    final conversationId = _conversation?.id;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final jump = _latestScrollImmediate;
      final followOnly = _latestScrollRequiresFollow;
      _latestScrollScheduled = false;
      _latestScrollImmediate = false;
      _latestScrollRequiresFollow = false;
      if (_conversation?.id != conversationId) {
        if (_conversationFocusMessageId == null) {
          _scrollToLatest(immediate: true, requireFollow: true);
        }
        return;
      }
      if (!_messagesScrollController.hasClients) return;
      if (followOnly && (!_followLatestMessage || _userScrollingMessages)) {
        return;
      }
      if (followOnly && _latestScrollAnimating && !jump) {
        return;
      }
      final position = _messagesScrollController.position;
      final target = position.minScrollExtent;
      if ((target - position.pixels).abs() < 1) return;
      final epoch = ++_latestScrollEpoch;
      if (jump || MediaQuery.of(context).disableAnimations) {
        _latestScrollAnimating = false;
        _messagesScrollController.jumpTo(target);
      } else {
        _latestScrollAnimating = true;
        unawaited(
          _messagesScrollController
              .animateTo(
                target,
                duration: const Duration(milliseconds: 420),
                curve: Curves.easeOutCubic,
              )
              .whenComplete(() {
                if (!mounted ||
                    epoch != _latestScrollEpoch ||
                    _conversation?.id != conversationId) {
                  return;
                }
                _latestScrollAnimating = false;
                if (_isGenerating &&
                    _followLatestMessage &&
                    !_userScrollingMessages) {
                  _scrollToLatest(requireFollow: true);
                } else {
                  _onMessagesScrolled();
                }
              }),
        );
      }
    });
  }

  void _jumpToLatestMessage() {
    if (!_messagesScrollController.hasClients) return;
    _forgetReadingPosition();
    final conversationId = _conversation?.id;
    final epoch = ++_latestScrollEpoch;
    _latestScrollAnimating = false;
    _followLatestMessage = true;
    _userScrollingMessages = false;
    final target = _messagesScrollController.position.minScrollExtent;
    _scrollToBottomAnimating = true;
    if (_showScrollToBottom) {
      setState(() => _showScrollToBottom = false);
    }
    if ((target - _messagesScrollController.position.pixels).abs() < 1) {
      _scrollToBottomAnimating = false;
      _onReplyBodyOverflowChanged(_replyBodyOverflowsMessageCanvas);
      return;
    }
    unawaited(
      _messagesScrollController
          .animateTo(
            target,
            duration: const Duration(milliseconds: 260),
            curve: Curves.easeOutCubic,
          )
          .whenComplete(() {
            if (!mounted ||
                epoch != _latestScrollEpoch ||
                _conversation?.id != conversationId) {
              return;
            }
            _scrollToBottomAnimating = false;
            if (mounted) {
              // Follow only content that is still arriving.
              if (_isGenerating &&
                  _followLatestMessage &&
                  !_userScrollingMessages) {
                _scrollToLatest(requireFollow: true);
              } else {
                _onMessagesScrolled();
              }
              _onReplyBodyOverflowChanged(_replyBodyOverflowsMessageCanvas);
            }
          }),
    );
  }

  bool get _keyboardOverlayKeepsComposerFixed =>
      _keyboardOverlayLayoutLocked ||
      _bookSearchKeepsComposerFixed ||
      _learningTaskEditorOpen;

  void _onOnlineBookSearchDialogChanged() {
    if (!mounted) return;
    // Route exit can finish before the keyboard has fully moved off screen.
    final keepFixed =
        openOnlineBookSearchDialogs.value > 0 ||
        (_bookSearchKeepsComposerFixed &&
            _currentKeyboardInset > 0 &&
            !_composerFocusNode.hasFocus);
    if (keepFixed != _bookSearchKeepsComposerFixed) {
      setState(() => _bookSearchKeepsComposerFixed = keepFixed);
    }
  }

  void _handleKeyboardInsetChanged(double keyboardInset) {
    if (keyboardInset == _lastKeyboardInset) return;
    var releasedKeyboardOverlayLock = false;
    _lastKeyboardInset = keyboardInset;
    if (keyboardInset == 0 && _companionInkKeyboardClosing) {
      setState(() => _companionInkKeyboardClosing = false);
    }
    if (keyboardInset == 0 && _companionAnnotationKeyboardClosing) {
      setState(() => _companionAnnotationKeyboardClosing = false);
    }
    if (keyboardInset == 0 && _companionChatKeyboardClosing) {
      setState(() => _companionChatKeyboardClosing = false);
    }
    if (keyboardInset == 0 && _composerController.text.isEmpty) {
      _dismissComposerFocus();
    }
    _keyboardInsetSettleTimer?.cancel();
    if (_keyboardOverlayKeepsComposerFixed) {
      _keyboardInsetSettleTimer = null;
      _keyboardInsetsChanging.value = false;
    } else if (keyboardInset == 0) {
      _keyboardInsetSettleTimer = null;
      _keyboardInsetsChanging.value = false;
      if (!_keyboardOverlayKeepsComposerFixed &&
          _attachmentPanelPending &&
          !_composerFocusNode.hasFocus) {
        _setAttachmentPanel(open: true);
      }
    } else {
      _keyboardInsetsChanging.value = true;
      if (!_keyboardOverlayKeepsComposerFixed && _attachmentPanelOpen) {
        _setAttachmentPanel(open: false);
      }
      _keyboardInsetSettleTimer = Timer(const Duration(milliseconds: 90), () {
        _keyboardInsetSettleTimer = null;
        _keyboardInsetsChanging.value = false;
      });
    }

    if (keyboardInset == 0 && _unlockKeyboardOverlayLayoutAfterImeHides) {
      _unlockKeyboardOverlayLayoutAfterImeHides = false;
      if (_keyboardOverlayLayoutLocked && mounted) {
        setState(() => _keyboardOverlayLayoutLocked = false);
        releasedKeyboardOverlayLock = true;
      }
    }

    if (keyboardInset == 0 && _releaseTaskSearchLayoutAfterKeyboardHides) {
      _releaseTaskSearchLayoutAfterKeyboardHides = false;
      if (_taskSearchKeepsComposerFixed && mounted) {
        setState(() => _taskSearchKeepsComposerFixed = false);
      }
    }

    if (keyboardInset == 0 && _bookSearchKeepsComposerFixed) {
      _onOnlineBookSearchDialogChanged();
      releasedKeyboardOverlayLock =
          releasedKeyboardOverlayLock || !_bookSearchKeepsComposerFixed;
    }

    if (!releasedKeyboardOverlayLock &&
        !_keyboardOverlayKeepsComposerFixed &&
        !_taskSearchKeepsComposerFixed &&
        !_isGenerating &&
        _followLatestMessage &&
        _messages.isNotEmpty) {
      _scrollToLatest(immediate: true, requireFollow: true);
    }
  }

  void _onReadingTaskSearchFocusChanged(bool focused) {
    if (focused) {
      _releaseTaskSearchLayoutAfterKeyboardHides = false;
      if (!_taskSearchKeepsComposerFixed) {
        setState(() => _taskSearchKeepsComposerFixed = true);
      }
      return;
    }

    if (_lastKeyboardInset > 0) {
      _releaseTaskSearchLayoutAfterKeyboardHides = true;
      return;
    }
    _releaseTaskSearchLayoutAfterKeyboardHides = false;
    if (_taskSearchKeepsComposerFixed) {
      setState(() => _taskSearchKeepsComposerFixed = false);
    }
  }

  void _onComposerFocusChanged() {
    if (_composerFocusNode.hasFocus && _bookSearchKeepsComposerFixed) {
      _onOnlineBookSearchDialogChanged();
    }
    if (_composerFocusNode.hasFocus &&
        (_attachmentPanelOpen || _attachmentPanelPending)) {
      _setAttachmentPanel(open: false);
    }
    if (!_composerFocusNode.hasFocus ||
        (!_taskSearchKeepsComposerFixed &&
            !_releaseTaskSearchLayoutAfterKeyboardHides)) {
      return;
    }
    _releaseTaskSearchLayoutAfterKeyboardHides = false;
    setState(() => _taskSearchKeepsComposerFixed = false);
  }

  HomeChatModelSelection get _selectedModel => _selectionFor(_conversation);

  HomeChatModelSelection _selectionFor(AiConversationRecord? conversation) {
    if (conversation?.usesDedicatedCompanion != true &&
        conversation?.modelId == null) {
      return _modelPreferences.defaultSelection.value;
    }
    return HomeChatModelSelection(
      reasoningLevel:
          HomeChatReasoningLevelLabel.parse(conversation?.reasoningLevel) ??
          HomeChatReasoningLevel.high,
    );
  }

  void _onDefaultModelChanged() {
    if (mounted && _conversation?.modelId == null) setState(() {});
  }

  bool get _canChangeModelSelection =>
      !_sendLocked && !_isDeletingReply && !_savingMessageEdit;

  void _setSelectedModel(HomeChatModelSelection selection) {
    if (!_canChangeModelSelection) return;
    final current =
        _conversation ?? AiConversationRecord.empty(enableAutoTitle: true);
    final previous = _selectionFor(current);
    if (previous.reasoningLevel == selection.reasoningLevel) {
      return;
    }
    final updated = current.copyWith(
      modelId: selection.modelId,
      reasoningLevel: selection.reasoningLevel.name,
      updatedAt: current.messages.isEmpty ? current.updatedAt : DateTime.now(),
    );
    setState(() => _conversation = updated);
    final bookId =
        updated.bookId ??
        (_selectedReadingTaskBookName.trim() == updated.bookName.trim()
            ? _selectedReadingTaskBookId
            : null);
    _rememberReadingTask(bookId, updated);
    if (updated.messages.isNotEmpty) {
      unawaited(
        _historyService.save(updated).catchError((_) {
          if (mounted) AppToast.show(context, '思考强度保存失败');
        }),
      );
    }
  }

  FocusNode get _activeComposerFocus =>
      _readingCompanionOpen ? _companionFocusNode : _composerFocusNode;

  void _beginMessageEdit(AiConversationMessage question) {
    final current = _conversation;
    if (current == null ||
        current.nodeById(question.id) == null ||
        !question.isUser ||
        question.isDeletedMarker ||
        _isGenerating ||
        _sendLocked ||
        _isSelectingAnswerVersion ||
        _isSelectingQuestionVersion ||
        _savingMessageEdit) {
      return;
    }
    _messageEditAddedAttachments.clear();
    _composerValueBeforeMessageEdit = _composerController.snapshot();
    _attachmentsBeforeMessageEdit = List<HomeChatAttachment>.of(_attachments);
    _annotationsBeforeMessageEdit = List<ChatAnnotation>.of(_annotations);
    final presentation = presentChatMessage(_conversation!, question);
    _composerWasExpandedBeforeMessageEdit = _composerExpanded;
    _composerWasFocusedBeforeMessageEdit = _activeComposerFocus.hasFocus;
    setState(() {
      _editingQuestion = question;
      _attachments = List<HomeChatAttachment>.of(question.attachments);
      _annotations = List<ChatAnnotation>.of(presentation.annotations);
      _attachmentPanelOpen = false;
      _attachmentPanelPending = false;
      _composerController.setMessage(
        presentation.text,
        question.capabilityMetadata,
        isExplicit: presentation.capability != null,
      );
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _editingQuestion?.id != question.id) return;
      _activeComposerFocus.requestFocus();
      if (_readingCompanionOpen) return;
      // Let the focus change establish the platform input connection first.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _editingQuestion?.id != question.id) return;
        _composerKey.currentState?._requestKeyboard();
      });
      WidgetsBinding.instance.ensureVisualUpdate();
    });
  }

  void _cancelMessageEdit() {
    if (_savingMessageEdit) return;
    _leaveMessageEdit(restoreFocus: _composerWasFocusedBeforeMessageEdit);
  }

  void _abandonMessageEdit() {
    if (_editingQuestion == null) return;
    _leaveMessageEdit(
      restoreFocus: false,
      preserveAddedAttachments: _savingMessageEdit,
    );
  }

  void _leaveMessageEdit({
    required bool restoreFocus,
    bool preserveAddedAttachments = false,
    bool keepAddedAttachments = false,
  }) {
    if (_editingQuestion == null) return;
    final previousValue = _composerValueBeforeMessageEdit;
    final previousAttachments = _attachmentsBeforeMessageEdit;
    final wasExpanded = _composerWasExpandedBeforeMessageEdit;
    _editingQuestion = null;
    _composerValueBeforeMessageEdit = null;
    _attachmentsBeforeMessageEdit = null;
    _attachmentPanelOpen = false;
    _attachmentPanelPending = false;
    _setComposerExpanded(wasExpanded);
    _attachments = previousAttachments ?? const [];
    _annotations = _annotationsBeforeMessageEdit ?? const [];
    _annotationsBeforeMessageEdit = null;
    _composerController.restore(
      previousValue ?? CapabilityTextSnapshot(value: TextEditingValue.empty),
    );
    if (keepAddedAttachments) {
      _messageEditAddedAttachments.clear();
    } else if (!preserveAddedAttachments) {
      unawaited(_deleteMessageEditAttachments());
    }
    if (mounted) setState(() {});
    if (restoreFocus) {
      _activeComposerFocus.requestFocus();
    } else {
      _activeComposerFocus.unfocus();
    }
    _finishAnsweredAnnotationBatch();
  }

  Future<void> _deleteMessageEditAttachments() async {
    final attachments = _messageEditAddedAttachments.values.toList();
    _messageEditAddedAttachments.clear();
    for (final attachment in attachments) {
      try {
        await File(attachment.path).delete();
      } catch (_) {}
    }
    await _deleteDrawingDrafts(_conversation?.id ?? '', attachments);
  }

  Future<void> _saveMessageEdit() async {
    if (_compressing ||
        _savingMessageEdit ||
        _isGenerating ||
        _isDeletingReply ||
        _voicePanelVisible) {
      return;
    }
    final source = _editingQuestion;
    final current = _conversation;
    if (source == null || current == null) return;
    final rawText = _composerController.messageText;
    final annotationsForMessage = List<ChatAnnotation>.of(_annotations);
    if (!ConversationFile.canSendAnnotations(current, annotationsForMessage)) {
      _showReplyError('注释对应的文件已变更或不在当前对话里，请检查后再发送。');
      return;
    }
    final capabilityTagOrigin = _composerController.hasExplicitCapability
        ? 'explicit'
        : 'inherited';
    final capabilityMetadata = _composerController.messageMetadata();
    if (rawText.trim().isEmpty &&
        annotationsForMessage.isEmpty &&
        _attachments.isEmpty &&
        capabilityMetadata == null) {
      return;
    }
    if (!await _ensureEmailSessionForChat()) return;
    final List<HomeChatAttachment> selectedAttachments;
    try {
      final scope = await _currentDrawingAccountScope();
      if (!mounted || _editingQuestion?.id != source.id) return;
      selectedAttachments = [
        for (final item in _attachments)
          if (!item.isAnnotationExplanation)
            item
          else if (source.attachments.any(
                (previous) => previous.id == item.id,
              ) &&
              !item.belongsToExplanationOwner(scope))
            throw const FormatException('解释图属于原账号，请用原账号重新发送')
          else
            item.bindExplanationOwner(scope),
      ];
    } on FormatException catch (error) {
      if (mounted) _showReplyError(error.message);
      return;
    }
    setState(() => _savingMessageEdit = true);
    List<HomeChatAttachment> preparedAttachments;
    try {
      if (selectedAttachments.isNotEmpty) {
        setState(() => _preparingAttachments = true);
      }
      try {
        preparedAttachments = await _prepareMessageAttachments(
          selectedAttachments,
        );
      } on FormatException catch (error) {
        if (mounted) {
          setState(() => _preparingAttachments = false);
          if (_editingQuestion?.id == source.id) _showReplyError(error.message);
        }
        return;
      } catch (error) {
        if (mounted) {
          setState(() => _preparingAttachments = false);
          if (_editingQuestion?.id == source.id) {
            _showReplyError('读取附件失败：$error');
          }
        }
        return;
      }
      if (mounted) setState(() => _preparingAttachments = false);
      if (!mounted ||
          _conversation?.id != current.id ||
          _editingQuestion?.id != source.id) {
        return;
      }

      final latest = _conversation!;
      if (latest.nodeById(source.id) == null) return;
      final selection = _selectionFor(latest);
      final sourceHasCompletedAnswer = latest.nodes
          .where(
            (answer) =>
                answer.parentMessageId == source.id &&
                !answer.isUser &&
                !answer.isDeletedMarker,
          )
          .any(
            (answer) =>
                !answer.isIncomplete &&
                (answer.agentProcessStatus == null ||
                    const {
                      'completed',
                      'succeeded',
                    }.contains(answer.agentProcessStatus)),
          );
      final editedWorkId = sourceHasCompletedAnswer
          ? CapabilityCloudSync.newTaskId()
          : source.workId ??
                latest.activeWorkId ??
                CapabilityCloudSync.newTaskId();
      final editedAttemptStageId = sourceHasCompletedAnswer
          ? editedWorkId
          : source.problemAttemptStageId ?? editedWorkId;
      final now = DateTime.now();
      final editedQuestion = AiConversationMessage(
        text: rawText,
        isQuestionAnswer: source.isQuestionAnswer,
        displayText: rawText,
        readingPassage: source.readingPassage,
        annotations: annotationsForMessage,
        capabilityTagOrigin: capabilityTagOrigin,
        workId: editedWorkId,
        problemAttemptStageId: editedAttemptStageId,
        isUser: true,
        pageLabel: source.pageLabel,
        createdAt: now,
        attachments: preparedAttachments,
        capabilityMetadata: capabilityMetadata,
        capabilityScopeOperation: composerCapabilityScope(
          capabilityMetadata,
          explicit: capabilityTagOrigin == 'explicit',
          whenUnselected:
              sourceHasCompletedAnswer ||
                  source.capabilityScopeOperation == 'clear' ||
                  (capabilityMetadata == null &&
                      source.capabilityMetadata != null)
              ? 'clear'
              : 'inherit',
        ),
      );
      final updateRootTitle =
          source.parentMessageId == null && latest.titleRevision < 2;
      final updated = latest
          .appendQuestionVersion(source.id, editedQuestion)
          .copyWith(
            title: updateRootTitle
                ? (rawText.trim().isEmpty
                      ? (capabilityMetadata?['name']?.toString() ?? '能力任务')
                      : rawText.trim())
                : latest.title,
            titleRevision: updateRootTitle && latest.titleRevision == 1
                ? 2
                : latest.titleRevision,
            updatedAt: now,
            modelId: selection.modelId,
            reasoningLevel: selection.reasoningLevel.name,
          );
      try {
        await _historyService.saveTransactional(updated);
      } catch (error) {
        if (_editingQuestion?.id == source.id) {
          _showReplyError('保存修改失败：$error');
        }
        return;
      }
      await _deleteDrawingDrafts(current.id, selectedAttachments);
      if (!mounted) {
        _messageEditAddedAttachments.clear();
        return;
      }
      _clearEmptyStoppedReply();
      _pendingReplyParentId = editedQuestion.id;
      _pendingContinuationMessageId = null;
      _continuingReplyId = null;
      _isContinuingReply = false;
      final requestGeneration = ++_requestGeneration;
      final conversationId = latest.id;
      _messageEditAddedAttachments.clear();
      if (_conversation?.id != conversationId ||
          _editingQuestion?.id != source.id) {
        return;
      }
      _leaveMessageEdit(restoreFocus: false, keepAddedAttachments: true);
      setState(() {
        _conversation = updated;
        _messages
          ..clear()
          ..addAll(updated.messages);
        _isGenerating = true;
        _clearStreamingReply();
        _followLatestMessage = true;
        _userScrollingMessages = false;
      });
      _rememberReadingTask(updated.bookId, updated);
      _scrollToLatest();

      late final List<Map<String, Object?>> aiMessages;
      try {
        aiMessages = await _buildAiMessages(updated.messages);
      } catch (_) {
        if (_isCurrentRequest(requestGeneration, conversationId)) {
          setState(() {
            _isGenerating = false;
            _clearStreamingReply();
          });
          _pendingReplyParentId = null;
          await _recordAgentReplyNotice(
            requestGeneration,
            conversationId,
            editedQuestion.id,
            '附件没有准备好，检查文件后可以重新发送。',
          );
        }
        return;
      }
      if (!_isCurrentRequest(requestGeneration, conversationId)) return;
      try {
        final taskReply = await _runAgentTaskReply(
          generation: requestGeneration,
          conversationId: conversationId,
          question: editedQuestion,
          history: updated.messages,
          aiMessages: aiMessages,
          modelId: selection.modelId,
          reasoningLevel: selection.reasoningLevel.name,
        );
        if (taskReply == null ||
            !_isCurrentRequest(requestGeneration, conversationId)) {
          return;
        }
        await _appendAssistantReply(
          taskReply.reply,
          parentMessageId: editedQuestion.id,
          clearAgentTaskId: true,
          outputArtifacts: taskReply.artifacts,
          skillDocument: taskReply.skillDocument,
          skillFiles: taskReply.skillFiles,
          createdSkill: taskReply.createdSkill,
          agentSessionId: taskReply.agentSessionId,
          agentSnapshotId: taskReply.agentSnapshotId,
          agentProcessSummary: taskReply.processSummary,
          agentProcessStatus: taskReply.processStatus,
          agentWebSources: taskReply.webSources,
          readingEvidence: taskReply.readingEvidence,
          resultCards: taskReply.resultCards,
          bookSearchId: taskReply.bookSearchId,
        );
      } on TimeoutException {
        if (_isCurrentRequest(requestGeneration, conversationId)) {
          await _savePartialAgentReply(
            conversationId: conversationId,
            parentMessageId: editedQuestion.id,
          );
          _clearStreamingReply();
          await _recordAgentReplyNotice(
            requestGeneration,
            conversationId,
            editedQuestion.id,
            '暂时没收到完整回复，已保留进度。',
          );
        }
      } on AiException catch (error) {
        if (_isCurrentRequest(requestGeneration, conversationId)) {
          await _savePartialAgentReply(
            conversationId: conversationId,
            parentMessageId: editedQuestion.id,
          );
          _clearStreamingReply();
          final restoredQuestion =
              error is _AgentTaskFailure &&
              error.restoreQuestionSubmission &&
              await _restorePausedAgentQuestionAfterSubmissionFailure(
                conversationId,
                editedQuestion.id,
              );
          await _recordAgentReplyNotice(
            requestGeneration,
            conversationId,
            editedQuestion.id,
            restoredQuestion
                ? '回答已保留，暂时没有提交成功。点击“继续任务”再试。'
                : _agentReplyNoticeFor(error),
          );
        }
      } catch (_) {
        if (_isCurrentRequest(requestGeneration, conversationId)) {
          await _savePartialAgentReply(
            conversationId: conversationId,
            parentMessageId: editedQuestion.id,
          );
          _clearStreamingReply();
          await _recordAgentReplyNotice(
            requestGeneration,
            conversationId,
            editedQuestion.id,
            '这次任务没有完成，请稍后再试。',
          );
        }
      } finally {
        if (mounted && requestGeneration == _requestGeneration) {
          setState(() {
            _isGenerating = false;
          });
        }
        if (requestGeneration == _requestGeneration) {
          _pendingReplyParentId = null;
        }
      }
    } finally {
      if (mounted) {
        setState(() {
          _savingMessageEdit = false;
          _preparingAttachments = false;
        });
      }
      if ((!mounted || _editingQuestion == null) &&
          _messageEditAddedAttachments.isNotEmpty) {
        await _deleteMessageEditAttachments();
      }
      unawaited(_dispatchLateAgentContinuations());
    }
  }

  Future<List<HomeChatAttachment>> _prepareMessageAttachments(
    List<HomeChatAttachment> attachments, {
    bool Function()? isCancelled,
  }) async {
    final prepared = <HomeChatAttachment>[];
    for (final attachment in attachments) {
      if (isCancelled?.call() == true) {
        throw const FormatException('已停止识别附件');
      }
      if (attachment.isAnnotationExplanation) {
        prepared.add(attachment);
        continue;
      }
      final ready = await _prepareAttachment(
        attachment,
        isCancelled: isCancelled,
      );
      prepared.add(
        ready.copyWith(drawingDraftPath: null, drawingDraftScope: null),
      );
    }
    return prepared;
  }

  Future<bool> _sendMcpAppMessage(String text, String conversationId) async {
    if (!mounted ||
        _conversation?.id != conversationId ||
        _isGenerating ||
        _sendLocked ||
        _composerController.messageText.trim().isNotEmpty ||
        _attachments.isNotEmpty ||
        _annotations.isNotEmpty ||
        _editingQuestion != null)
      return false;
    _composerController.setMessage(text, _composerController.messageMetadata());
    final queued = Completer<bool>();
    unawaited(
      _sendMessage(
            onQueued: () {
              if (!queued.isCompleted) queued.complete(true);
            },
          )
          .catchError((Object _) {
            if (!queued.isCompleted) queued.complete(false);
          })
          .whenComplete(() {
            if (!queued.isCompleted) queued.complete(false);
          }),
    );
    return queued.future;
  }

  void _finishAnsweredAnnotationBatch() {
    final conversation = _conversation;
    final pending = _pendingAnnotationBatch;
    if (conversation == null || pending == null) return;
    final question = conversation.nodeById(pending.id);
    if (question != null &&
        !question.agentTaskPending &&
        conversation.nodes.any(
          (answer) =>
              !answer.isUser &&
              answer.parentMessageId == pending.id &&
              !answer.isIncomplete &&
              !answer.isDeletedMarker,
        )) {
      _finishPendingAnnotationBatch(conversation.id, pending.id);
    }
  }

  void _finishPendingAnnotationBatch(String conversationId, String? messageId) {
    final batch = _pendingAnnotationBatch;
    if (batch == null ||
        batch.id != messageId ||
        _conversation?.id != conversationId ||
        _editingQuestion != null ||
        !mounted) {
      return;
    }
    final sentAnnotations = {
      for (final item in batch.annotations) item.id: jsonEncode(item.toJson()),
    };
    final sentAttachments = {
      for (final item in batch.attachments) item.id: item,
    };
    final changedAttachmentIds = {
      for (final item in _attachments)
        if (sentAttachments[item.id]?.hasSameDraftMaterial(item) == false)
          item.id,
    };
    final accountScope = _pendingAnnotationBatchScope;
    final composerText = _composerController.messageText;
    final composerCapability = _composerController.messageMetadata();
    final shouldClearComposer =
        composerText == (batch.displayText ?? '') &&
        _batchHasSameExplicitCapability(
          batch,
          _composerController.hasExplicitCapability,
          composerCapability,
        );
    setState(() {
      _pendingAnnotationBatch = null;
      _pendingAnnotationBatchScope = null;
      _annotations = _annotations
          .where(
            (item) =>
                changedAttachmentIds.contains(item.attachmentId) ||
                sentAnnotations[item.id] != jsonEncode(item.toJson()),
          )
          .toList();
      final stillReferenced = _annotations
          .expand((item) => item.explanationImageIds)
          .toSet();
      _attachments = _attachments
          .where(
            (item) =>
                stillReferenced.contains(item.id) ||
                !(sentAttachments[item.id]?.hasSameDraftMaterial(item) ??
                    false),
          )
          .toList();
      ++_annotationDraftEpoch;
    });
    if (shouldClearComposer) {
      _composerController.setMessage('', null, isExplicit: false);
    }
    unawaited(
      _persistAnnotationDraft(
        accountScope: accountScope,
        waitFor: _persistAttachments(),
      ).catchError((Object _) {
        if (mounted) _showReplyError('已发送，待发注释清理失败');
      }),
    );
    final retainedAttachments = [
      ..._attachments,
      ...?_attachmentsBeforeMessageEdit,
    ];
    unawaited(
      _deleteDrawingDrafts(
        conversationId,
        batch.attachments.where(
          (item) => !retainedAttachments.any(
            (current) =>
                current.drawingDraftScope == item.drawingDraftScope &&
                current.drawingDraftPath == item.drawingDraftPath,
          ),
        ),
      ),
    );
  }

  bool _batchHasSameExplicitCapability(
    AiConversationMessage batch,
    bool hasExplicitCapability,
    Map<String, Object?>? capability,
  ) =>
      (batch.capabilityTagOrigin == 'explicit') == hasExplicitCapability &&
      (!hasExplicitCapability ||
          jsonEncode(batch.capabilityMetadata) == jsonEncode(capability));

  String? _compressingReplyId;
  String? _compressedSnapshot;
  bool get _compressing => _compressingReplyId != null;
  bool get _sendLocked =>
      _isPreparingToSend || _compressing || _sendingRichFollowUp;

  Future<void> _compressCurrentContext() async {
    _dismissComposerFocus();
    if (_compressing) return;
    final current = _conversation;
    if (_isGenerating || _sendLocked || _pausePending) return;
    if (_isSelectingAnswerVersion ||
        _isSelectingQuestionVersion ||
        _voicePanelVisible ||
        _voiceTranscribing ||
        _isDeletingReply ||
        _savingMessageEdit ||
        _editingQuestion != null) {
      AppToast.show(context, '请先完成当前操作');
      return;
    }
    final answer = current?.messages.lastOrNull;
    final snapshot = current == null
        ? null
        : compressibleSnapshot(current.messages);
    if (current == null ||
        current.isReadingCompanion ||
        answer == null ||
        answer.isUser ||
        answer.isIncomplete ||
        snapshot == null ||
        snapshot.isEmpty) {
      AppToast.show(context, '当前没有可压缩的上下文');
      return;
    }
    final cloud = CapabilityCloudSync.instance;
    final account = cloud.emailSessionRevision.value;
    bool active() =>
        cloud.emailSessionRevision.value == account &&
        _conversation?.id == current.id &&
        _conversation?.messages.lastOrNull?.id == answer.id &&
        _conversation?.nodeById(answer.id)?.agentSnapshotId == snapshot;
    setState(() => _compressingReplyId = answer.id);
    try {
      final percent = await cloud.contextUsage(snapshot);
      if (!mounted || !active() || _isGenerating || _pausePending) return;
      if (!canCompressContext(percent)) {
        AppToast.show(context, '当前占用较低，暂不需要压缩');
        return;
      }
      final next = await cloud.compressContext(snapshot);
      if (!mounted || !active()) return;
      if (next == null) {
        AppToast.show(context, '当前上下文无需压缩');
        return;
      }
      // Preserve the latest local edits, message identity, task and all siblings.
      final record = _conversation!;
      final updated = record.copyWith(
        nodes: [
          for (final node in record.nodes)
            if (node.id == answer.id)
              node.copyWith(agentSnapshotId: next)
            else
              node,
        ],
      );
      await _historyService.saveTransactional(updated);
      if (!mounted || !active()) return;
      setState(() {
        _conversation = updated;
        _messages
          ..clear()
          ..addAll(updated.messages);
        _compressedSnapshot = next;
      });
    } on StateError catch (error) {
      if (mounted && active()) AppToast.show(context, error.message.toString());
    } catch (_) {
      if (mounted && active()) AppToast.show(context, '压缩未完成，请稍后重试');
    } finally {
      if (mounted) setState(() => _compressingReplyId = null);
    }
  }

  Future<void> _sendMessage({
    VoidCallback? onQueued,
    bool allowSchedule = true,
    bool questionAnswer = false,
    String? submittedText,
    ({
      String text,
      Map<String, Object?>? capability,
      bool explicit,
      List<ChatAnnotation> annotations,
      List<HomeChatAttachment> attachments,
      AiConversationMessage? batch,
    })?
    submittedDraft,
    String? submittedConversationId,
    VoidCallback? onPersisted,
    Future<void> Function()? beforeQueue,
  }) async {
    if (_isSelectingAnswerVersion || _isSelectingQuestionVersion) {
      _showReplyError('版本正在保存，请稍后发送');
      return;
    }
    if (_isGenerating ||
        _sendLocked ||
        _pausePending ||
        _isDeletingReply ||
        _voicePanelVisible) {
      return;
    }
    final scopedDraft = _conversation;
    final preset = submittedText != null;
    if (preset &&
        (submittedConversationId != scopedDraft?.id ||
            _editingQuestion != null))
      return;
    final rawText =
        submittedDraft?.text ??
        submittedText ??
        _composerController.messageText;
    final selectedCapability = submittedDraft != null
        ? submittedDraft.capability
        : preset
        ? null
        : _composerController.messageMetadata();
    final annotationSnapshot =
        submittedDraft?.annotations ??
        (preset ? <ChatAnnotation>[] : List.of(_annotations));
    if (!ConversationFile.canSendAnnotations(scopedDraft, annotationSnapshot)) {
      _showReplyError('注释对应的文件已变更或不在当前对话里，请检查后再发送。');
      return;
    }
    final attachmentSnapshot =
        submittedDraft?.attachments ??
        (preset ? <HomeChatAttachment>[] : List.of(_attachments));
    final batch = submittedDraft != null
        ? submittedDraft.batch
        : preset
        ? null
        : _pendingAnnotationBatch;
    if (_learningTaskChoiceDraftId != null &&
        _learningTaskChoiceDraftId == scopedDraft?.id) {
      _showReplyError(
        scopedDraft!.isReadingCompanion
            ? _readingTaskChoiceRequired
            : _learningTaskChoiceRequired,
      );
      return;
    }
    final sessionRevision = CapabilityCloudSync.instance.emailSessionRevision;
    final sendRevision = sessionRevision.value;
    bool sameAccount() => sendRevision == sessionRevision.value;
    if (scopedDraft?.learningTaskId case final taskId?) {
      setState(() => _isPreparingToSend = true);
      LearningTaskMembership membership;
      try {
        final store = await LearningSpaceStore.open();
        membership = await store.taskMembership(taskId);
      } catch (_) {
        if (mounted) _showReplyError('暂时无法确认学习任务，请重试');
        return;
      } finally {
        if (mounted) setState(() => _isPreparingToSend = false);
      }
      if (!mounted ||
          !sameAccount() ||
          !identical(scopedDraft, _conversation)) {
        return;
      }
      if (membership == LearningTaskMembership.absent) {
        _leaveForeignLearningTask(scopedDraft!);
        return;
      }
      if (membership == LearningTaskMembership.removed) {
        _onLearningTasksRemoved({taskId});
      }
    }
    if (attachmentSnapshot.any((a) => a.annotationSnapshotDirty)) {
      setState(() => _isPreparingToSend = true);
      try {
        await _refreshAnnotationSnapshots(attachmentSnapshot);
      } catch (_) {
        if (mounted) _showReplyError('图片注释保存失败，内容已保留，请重试');
        return;
      } finally {
        if (mounted) setState(() => _isPreparingToSend = false);
      }
      if (!mounted) return;
    }
    if (!sameAccount() || !identical(scopedDraft, _conversation)) return;
    final annotationsForMessage = annotationSnapshot;
    final isAnnotationBatch = annotationsForMessage.isNotEmpty || batch != null;
    if (!preset &&
        allowSchedule &&
        !isAnnotationBatch &&
        attachmentSnapshot.isEmpty &&
        selectedCapability == null &&
        _editingQuestion == null &&
        !_readingCompanionOpen &&
        _agentClarification.value == null &&
        _scheduledTasks != null) {
      final draft = ScheduleDraft.parse(rawText, DateTime.now());
      if (draft != null) {
        final saved = await editScheduledTask(
          context,
          _scheduledTasks!,
          draft: draft,
        );
        if (mounted && sameAccount() && saved) {
          if (_composerController.messageText == rawText) {
            _composerController.setMessage('', null, isExplicit: false);
          }
          AppToast.show(context, '已保存，可在侧边栏「定时任务」查看');
        }
        return;
      }
    }
    if ((selectedCapability?['type'] == 'builtin_skill' ||
            isBuiltinSkillCreator(selectedCapability)) &&
        CapabilityCloudSync
                .instance
                .builtinSkillSettings
                .value?[selectedCapability?['id']] ==
            false) {
      _showReplyError('所选内置技能已停用，请重新启用或移除技能标签');
      return;
    }
    final hasExplicitCapability =
        (submittedDraft?.explicit ??
            _composerController.hasExplicitCapability) &&
        selectedCapability != null;
    final current =
        _conversation ?? AiConversationRecord.empty(enableAutoTitle: true);
    final passage = current.id == _companionConversationId
        ? _readingPassage
        : null;
    final explanation =
        current.id == _companionConversationId && !current.hasCompanionQuestion
        ? _companionExplanationSeed
        : null;
    final intentText = isAnnotationBatch
        ? [
            rawText,
            ...annotationsForMessage.map((item) => item.comment),
          ].join('\n')
        : rawText;
    final continuesWork =
        current.hasOpenWork && !_startsSeparateWork(intentText);
    final workId = continuesWork
        ? current.activeWorkId ?? CapabilityCloudSync.newTaskId()
        : CapabilityCloudSync.newTaskId();
    final waitingForDirection =
        current.messages.lastOrNull?.agentProcessStatus == 'waiting_for_user';
    final problemAttemptStageId = !continuesWork
        ? workId
        : waitingForDirection && _requestsProblemAttemptContinuation(intentText)
        ? CapabilityCloudSync.newTaskId()
        : current.latestUserMessage?.problemAttemptStageId ?? workId;
    final workReferenceMessageId =
        !continuesWork &&
            _referencesPreviousResult(intentText) &&
            current.messages.lastOrNull?.isUser == false
        ? current.messages.lastOrNull?.id
        : null;
    final workReferenceQuestionId = workReferenceMessageId == null
        ? null
        : current.nodeById(workReferenceMessageId)?.parentMessageId;
    final baseConversation = continuesWork
        ? current.bindOpenWork(workId)
        : current;
    final capabilityTagOrigin = hasExplicitCapability
        ? 'explicit'
        : 'inherited';
    final capabilityForMessage =
        selectedCapability ??
        (continuesWork
            ? CapabilityTagTextController.availableMetadata(
                rawText,
                CapabilityTagTextController.toolsOnly(
                  rawText,
                  _activeSkillWorkflow ?? current.activeCapabilityMetadata,
                ),
              )
            : null);
    final capabilityScopeOperation = composerCapabilityScope(
      selectedCapability,
      explicit: hasExplicitCapability,
      whenUnselected: continuesWork ? 'inherit' : 'clear',
    );
    if (rawText.trim().isEmpty &&
        annotationsForMessage.isEmpty &&
        attachmentSnapshot.isEmpty &&
        !hasExplicitCapability) {
      return;
    }
    setState(() {
      _isPreparingToSend = true;
    });
    String? annotationTaskId = batch?.agentTaskId;
    String? batchAccount;
    late final List<HomeChatAttachment> selectedAttachments;
    try {
      if (!await _ensureEmailSessionForChat() || !sameAccount()) return;
      if (isAnnotationBatch) {
        batchAccount = await _currentDrawingAccountScope();
        if (batch != null && _pendingAnnotationBatchScope != batchAccount) {
          if (mounted) _showReplyError('账号已变更，请打开原账号会话重试');
          return;
        }
      }
      final draftAttachments = [
        for (final item in attachmentSnapshot)
          if (item.annotationSnapshotDirty)
            _attachments
                    .where((a) => a.id == item.id && !a.annotationSnapshotDirty)
                    .firstOrNull ??
                (throw const FormatException('注释有变化，请重新发送'))
          else
            item,
      ];
      selectedAttachments = [
        for (final item in draftAttachments)
          if (isAnnotationBatch && item.isAnnotationExplanation)
            item.bindExplanationOwner(batchAccount!)
          else if (isAnnotationBatch && item.path.isEmpty)
            await (_attachmentCopies[item.id] ?? Future.value(item))
          else
            item,
      ];
      if (!mounted || !sameAccount() || _conversation?.id != current.id) return;
      if (annotationTaskId != null) {
        final remote = await CapabilityCloudSync.instance.findTask(
          annotationTaskId,
        );
        if (!mounted || !sameAccount() || _conversation?.id != current.id)
          return;
        if (remote != null) {
          final status = remote['status'];
          final failed = const {
            'failed',
            'paused',
            'cancelled',
          }.contains(status);
          if (!failed) {
            unawaited(
              Future<void>(() => _resumePendingCapabilityTask(current)),
            );
            return;
          }
          final sameContents =
              batch != null &&
              (batch.displayText ?? batch.text) == rawText &&
              jsonEncode(
                    batch.annotations.map((item) => item.toJson()).toList(),
                  ) ==
                  jsonEncode(
                    annotationsForMessage.map((item) => item.toJson()).toList(),
                  ) &&
              batch.attachments.length == selectedAttachments.length &&
              batch.attachments.indexed.every(
                (entry) => entry.$2.hasSameDraftMaterial(
                  selectedAttachments[entry.$1],
                ),
              ) &&
              _batchHasSameExplicitCapability(
                batch,
                hasExplicitCapability,
                selectedCapability,
              );
          if (sameContents && remote['agent_snapshot_id'] != null) {
            unawaited(
              Future<void>(
                () => _continueStoppedReply(parentMessageId: batch.id),
              ),
            );
            return;
          }
          if (remote['annotation_retry_safe'] != true) {
            _showReplyError('原任务的操作结果仍需确认，请先继续原任务，已保留整批注释');
            return;
          }
          annotationTaskId = null;
        }
      }
    } on FormatException catch (error) {
      if (mounted && _conversation?.id == current.id)
        _showReplyError(error.message);
      return;
    } on Object {
      if (mounted && _conversation?.id == current.id) {
        _showReplyError('无法确认原任务状态，已保留整批注释，请稍后重试');
      }
      return;
    } finally {
      if (mounted) setState(() => _isPreparingToSend = false);
    }
    if (!mounted || !sameAccount() || _conversation?.id != current.id) return;
    if (beforeQueue != null) {
      setState(() => _isPreparingToSend = true);
      try {
        await beforeQueue();
      } finally {
        if (mounted) setState(() => _isPreparingToSend = false);
      }
      if (!mounted || !sameAccount() || _conversation?.id != current.id) return;
    }
    if (isAnnotationBatch) annotationTaskId ??= CapabilityCloudSync.newTaskId();
    if (!preset && _composerController.messageText == rawText) {
      _dismissComposerFocus();
      _setComposerExpanded(false);
    }

    final selection = _selectionFor(current);
    final now = DateTime.now();
    var userMessage = AiConversationMessage(
      id: batch?.id,
      isQuestionAnswer: questionAnswer,
      parentMessageId: current.nodeById(batch?.id ?? '')?.parentMessageId,
      text: rawText,
      displayText: rawText,
      readingPassage: passage == null
          ? current.companionPassage
          : readingPassageMarkdown(
                  source: passage.sourceName,
                  locator: passage.locator,
                  text: passage.text,
                ) +
                (explanation == null ? '' : '\n\n### 此前的临时解释\n$explanation'),
      annotations: annotationsForMessage,
      capabilityTagOrigin: capabilityTagOrigin,
      workId: batch?.workId ?? workId,
      problemAttemptStageId: problemAttemptStageId,
      workReferenceQuestionId: workReferenceQuestionId,
      isUser: true,
      createdAt: now,
      attachments: selectedAttachments,
      agentTaskId: annotationTaskId,
      agentTaskPending: isAnnotationBatch,
      capabilityMetadata: capabilityForMessage == null
          ? null
          : Map<String, Object?>.from(capabilityForMessage),
      capabilityScopeOperation: capabilityScopeOperation,
    );
    if (isBuiltinSkillCreator(selectedCapability) ||
        (selectedCapability?['type'] == 'action' &&
            selectedCapability?['id'] == 'revise-skill')) {
      _activeSkillWorkflow = Map<String, Object?>.from(
        CapabilityTagTextController.toolsOnly(rawText, selectedCapability)!,
      )..remove('composer_text_offset');
    } else if (capabilityScopeOperation != 'inherit') {
      _activeSkillWorkflow = null;
    }
    final capabilityTitle = capabilityForMessage == null
        ? null
        : capabilityForMessage['name']?.toString();
    var withUserMessage = baseConversation.copyWith(
      title: current.title.trim().isEmpty
          ? (rawText.trim().isNotEmpty
                ? rawText.trim()
                : annotationsForMessage.isNotEmpty
                ? '注释讨论'
                : capabilityTitle ?? '能力任务')
          : current.title,
      messages: baseConversation.nodeById(userMessage.id) == null
          ? [...baseConversation.messages, userMessage]
          : null,
      nodes: baseConversation.nodeById(userMessage.id) == null
          ? null
          : [
              for (final node in baseConversation.nodes)
                if (node.id == userMessage.id) userMessage else node,
            ],
      updatedAt: now,
      modelId: selection.modelId,
      reasoningLevel: selection.reasoningLevel.name,
    );
    _clearEmptyStoppedReply();
    _pendingReplyParentId = userMessage.id;
    _pendingContinuationMessageId = null;
    _continuingReplyId = null;
    _isContinuingReply = false;
    final requestGeneration = ++_requestGeneration;
    final conversationId = withUserMessage.id;

    if (isAnnotationBatch) {
      final sent = {for (final item in selectedAttachments) item.id: item};
      _attachments = [
        for (final item in _attachments)
          if (item.isAnnotationExplanation && sent[item.id]?.path == item.path)
            sent[item.id]!
          else
            item,
      ];
      _pendingAnnotationBatch = userMessage;
      _pendingAnnotationBatchScope = batchAccount;
      setState(() => _isPreparingToSend = true);
      try {
        await _persistAnnotationDraft();
      } on Object {
        if (mounted && _conversation?.id == conversationId) {
          setState(() => _isPreparingToSend = false);
          _showReplyError('待发送注释无法保存，内容已保留，请重试');
        }
        _pendingReplyParentId = null;
        return;
      }
      if (!_isCurrentRequest(requestGeneration, conversationId)) return;
    }

    void restoreAnnotationDraft() {
      if (!mounted ||
          isAnnotationBatch ||
          _conversation?.id != conversationId ||
          (annotationsForMessage.isEmpty &&
              !selectedAttachments.any((a) => a.originalImagePath != null))) {
        return;
      }
      final ids = _annotations.map((a) => a.id).toSet();
      setState(() {
        _annotations = [
          ...annotationsForMessage.where((a) => !ids.contains(a.id)),
          ..._annotations,
        ];
        final attachmentIds = _attachments.map((a) => a.id).toSet();
        _attachments = [
          ...selectedAttachments.where((a) => !attachmentIds.contains(a.id)),
          ..._attachments,
        ];
      });
      if (_composerController.messageText.isEmpty) {
        _composerController.setMessage(rawText, null, isExplicit: false);
      }
      unawaited(_persistAnnotationDraft().catchError((Object _) {}));
      unawaited(_persistAttachments().catchError((Object _) {}));
    }

    // Do not move the viewport, consume any draft or insert a transient row
    // until the exact outgoing message has a durable place in this branch.
    if (!_isPreparingToSend) setState(() => _isPreparingToSend = true);
    try {
      await _historyService.saveTransactional(withUserMessage);
    } on Object {
      if (_isCurrentRequest(requestGeneration, conversationId)) {
        _pendingReplyParentId = null;
        _showReplyError('会话保存失败，内容已保留，请重试');
      }
      return;
    } finally {
      if (mounted && requestGeneration == _requestGeneration) {
        setState(() => _isPreparingToSend = false);
      }
    }
    if (!_isCurrentRequest(requestGeneration, conversationId) ||
        !sameAccount()) {
      return;
    }
    setState(() {
      _conversation = withUserMessage;
      _messages
        ..clear()
        ..addAll(withUserMessage.messages);
      _isGenerating = true;
      _isPreparingToSend = false;
      _clearStreamingReply();
      if (selectedAttachments.isNotEmpty) {
        _agentStreamPresentation.value = const _AgentStreamPresentation(
          currentStep: '正在阅读',
          phase: 'reading_material',
        );
      }
      _followLatestMessage = true;
      _userScrollingMessages = false;
    });
    final bookId =
        withUserMessage.bookId ??
        (_selectedReadingTaskBookName.trim() == withUserMessage.bookName.trim()
            ? _selectedReadingTaskBookId
            : null);
    _rememberReadingTask(bookId, withUserMessage);
    if (!isAnnotationBatch && !preset) {
      _attachments = _attachments
          .where(
            (a) =>
                !attachmentSnapshot.any((old) => old.hasSameDraftMaterial(a)),
          )
          .toList();
      ++_annotationDraftEpoch;
      unawaited(_persistAnnotationDraft().catchError((Object _) {}));
      if (_composerController.messageText == rawText &&
          jsonEncode(_composerController.messageMetadata()) ==
              jsonEncode(selectedCapability)) {
        _composerController.setMessage('', null, isExplicit: false);
      }
      unawaited(_persistAttachments());
    }
    _scrollToLatest();
    onQueued?.call();
    onPersisted?.call();
    if (!preset) _onQuestionFollowUpSent(conversationId, rawText);

    late final List<Map<String, Object?>> aiMessages;
    try {
      if (selectedAttachments.isNotEmpty) {
        _agentStreamPresentation.value = _agentStreamPresentation.value
            .copyWith(currentStep: '正在阅读', phase: 'reading_material');
        final prepared = await _prepareMessageAttachments(
          selectedAttachments,
          isCancelled: () =>
              !_isCurrentRequest(requestGeneration, conversationId),
        );
        if (!_isCurrentRequest(requestGeneration, conversationId)) return;
        final latest = _conversation!;
        userMessage = latest
            .nodeById(userMessage.id)!
            .copyWith(attachments: prepared);
        withUserMessage = latest.copyWith(
          nodes: latest.nodes
              .map((node) => node.id == userMessage.id ? userMessage : node)
              .toList(),
        );
        await _historyService.saveTransactional(withUserMessage);
        if (!_isCurrentRequest(requestGeneration, conversationId)) return;
        setState(() {
          _conversation = withUserMessage;
          _messages
            ..clear()
            ..addAll(withUserMessage.messages);
        });
        if (!isAnnotationBatch) {
          await _deleteDrawingDrafts(conversationId, selectedAttachments);
        }
      }
      aiMessages = await _buildAiMessages(withUserMessage.messages);
    } catch (_) {
      if (_isCurrentRequest(requestGeneration, conversationId)) {
        setState(() {
          _isGenerating = false;
          _clearStreamingReply();
        });
        restoreAnnotationDraft();
        _stoppedEmptyReplyConversationId = conversationId;
        _stoppedEmptyReplyParentId = userMessage.id;
        _pendingReplyParentId = null;
        await _recordAgentReplyNotice(
          requestGeneration,
          conversationId,
          userMessage.id,
          '这条消息没能发出。请检查附件后再试。',
        );
      }
      return;
    }
    if (!_isCurrentRequest(requestGeneration, conversationId)) return;
    try {
      final taskReply = await _runAgentTaskReply(
        generation: requestGeneration,
        conversationId: conversationId,
        question: userMessage,
        history: withUserMessage.messages,
        aiMessages: aiMessages,
        modelId: selection.modelId,
        reasoningLevel: selection.reasoningLevel.name,
        annotationTaskId: annotationTaskId,
      );
      if (taskReply == null ||
          !_isCurrentRequest(requestGeneration, conversationId)) {
        return;
      }
      final saved = await _appendAssistantReply(
        taskReply.reply,
        parentMessageId: _pendingReplyParentId,
        clearAgentTaskId: true,
        outputArtifacts: taskReply.artifacts,
        skillDocument: taskReply.skillDocument,
        skillFiles: taskReply.skillFiles,
        createdSkill: taskReply.createdSkill,
        agentSessionId: taskReply.agentSessionId,
        agentSnapshotId: taskReply.agentSnapshotId,
        agentProcessSummary: taskReply.processSummary,
        agentProcessStatus: taskReply.processStatus,
        agentWebSources: taskReply.webSources,
        readingEvidence: taskReply.readingEvidence,
        resultCards: taskReply.resultCards,
        bookSearchId: taskReply.bookSearchId,
      );
      if (saved) _finishPendingAnnotationBatch(conversationId, userMessage.id);
    } on TimeoutException {
      if (_isCurrentRequest(requestGeneration, conversationId)) {
        if (!isAnnotationBatch)
          await _savePartialAgentReply(
            conversationId: conversationId,
            parentMessageId: userMessage.id,
          );
        _clearStreamingReply();
        await _recordAgentReplyNotice(
          requestGeneration,
          conversationId,
          userMessage.id,
          '暂时没收到完整回复，已保留进度。',
        );
        if (!isAnnotationBatch) restoreAnnotationDraft();
      }
    } on AiException catch (error) {
      if (_isCurrentRequest(requestGeneration, conversationId)) {
        if (!isAnnotationBatch)
          await _savePartialAgentReply(
            conversationId: conversationId,
            parentMessageId: userMessage.id,
          );
        _clearStreamingReply();
        final restoredQuestion =
            error is _AgentTaskFailure &&
            error.restoreQuestionSubmission &&
            await _restorePausedAgentQuestionAfterSubmissionFailure(
              conversationId,
              userMessage.id,
            );
        await _recordAgentReplyNotice(
          requestGeneration,
          conversationId,
          userMessage.id,
          restoredQuestion
              ? '回答已保留，暂时没有提交成功。点击“继续任务”再试。'
              : _agentReplyNoticeFor(error),
        );
        if (!isAnnotationBatch) restoreAnnotationDraft();
      }
    } catch (_) {
      if (_isCurrentRequest(requestGeneration, conversationId)) {
        if (!isAnnotationBatch)
          await _savePartialAgentReply(
            conversationId: conversationId,
            parentMessageId: userMessage.id,
          );
        _clearStreamingReply();
        await _recordAgentReplyNotice(
          requestGeneration,
          conversationId,
          userMessage.id,
          '这次任务没有完成，请稍后再试。',
        );
        if (!isAnnotationBatch) restoreAnnotationDraft();
      }
    } finally {
      if (mounted && requestGeneration == _requestGeneration) {
        setState(() {
          _isGenerating = false;
        });
      }
      if (requestGeneration == _requestGeneration) {
        _pendingReplyParentId = null;
      }
      unawaited(_dispatchLateAgentContinuations());
    }
  }

  String? get _steerableTaskId {
    if (!_isGenerating || _agentClarification.value?.questionPanel == true)
      return null;
    if (_activeRemoteAgentConversationId == _conversation?.id &&
        _activeRemoteAgentTaskId != null)
      return _activeRemoteAgentTaskId;
    final parent = _conversation?.nodeById(_pendingReplyParentId ?? '');
    return parent?.agentTaskId == _activeCapabilityTaskId
        ? _activeCapabilityTaskId
        : null;
  }

  Future<bool> _sendQuestionFollowUp({
    required String text,
    required String conversationId,
    required String parentMessageId,
    required String taskId,
  }) async {
    final current = _conversation;
    if (!mounted ||
        current == null ||
        current.id != conversationId ||
        !current.messages.any((m) => m.id == parentMessageId) ||
        text.trim().isEmpty)
      return false;
    if (_isGenerating) {
      if (taskId != _steerableTaskId ||
          parentMessageId != _pendingReplyParentId)
        return false;
      return _steerReply(taskId, conversationId, text, manual: false);
    }
    final persisted = Completer<bool>();
    unawaited(
      _sendMessage(
            allowSchedule: false,
            questionAnswer: true,
            submittedText: text,
            submittedConversationId: conversationId,
            onPersisted: () => persisted.complete(true),
          )
          .catchError((Object _) {
            if (!persisted.isCompleted) persisted.complete(false);
          })
          .whenComplete(() {
            if (!persisted.isCompleted) persisted.complete(false);
          }),
    );
    return persisted.future;
  }

  Iterable<Map<String, Object?>> _followUpReceipts(
    Object? raw, {
    required String taskId,
    required int offset,
    required bool current,
  }) sync* {
    if (raw is! List || raw.isEmpty) return;
    for (final receipt in raw.whereType<Map>()) {
      final sequence = receipt['sequence'];
      final id = receipt['message_id'];
      if (id is! String || sequence is! int) continue;
      if (current) {
        if (_lastAgentSteeringTaskId != taskId) {
          _lastAgentSteeringTaskId = taskId;
          _pendingAgentSteeringText = null;
          _nextAgentSteeringSequence = 0;
        }
        _nextAgentSteeringSequence = max(sequence, _nextAgentSteeringSequence);
      }
      final content = receipt['content'];
      if (content is! String || content.isEmpty) continue;
      final key = 'follow_up:$id';
      final existing = current
          ? _agentProcessDetails
                .where((row) => row['step_id'] == key)
                .firstOrNull
          : null;
      yield <String, Object?>{
        'step_id': key,
        'kind': 'follow_up',
        if (receipt['intent_mode'] == 'question_answer')
          'intent_mode': 'question_answer',
        'sequence': sequence,
        'offset': receipt['answer_offset'] is int
            ? receipt['answer_offset']
            : existing?['offset'] ?? offset,
        'status': receipt['answered'] == true ? 'answered' : receipt['status'],
        'text': content,
      };
    }
  }

  Future<void> _sendAgentInterruption() async {
    final taskId = _steerableTaskId;
    final conversationId = _conversation?.id;
    if (taskId == null || conversationId == null) return;
    if (_sendingRichFollowUp) return;
    // The instructions endpoint accepts text only. Bind files and annotation
    // permissions to their own message after confirming the old turn stopped.
    if (_attachments.isNotEmpty ||
        _annotations.isNotEmpty ||
        _composerController.hasExplicitCapability ||
        _pendingAnnotationBatch != null) {
      final parent = _pendingReplyParentId;
      if (parent == null ||
          _instructions.busy ||
          _pendingCapabilityTaskCreationIds.contains(taskId))
        return;
      final cloud = CapabilityCloudSync.instance;
      final account = cloud.emailSessionRevision.value;
      final draft = (
        text: _composerController.messageText,
        capability: _composerController.messageMetadata(),
        explicit: _composerController.hasExplicitCapability,
        annotations: List.of(_annotations),
        attachments: List.of(_attachments),
        batch: _pendingAnnotationBatch,
      );
      setState(() => _sendingRichFollowUp = true);
      bool active() =>
          mounted &&
          _conversation?.id == conversationId &&
          _conversation!.messages.any(
            (m) =>
                m.id == parent &&
                (m.agentTaskId == taskId ||
                    m.agentTaskId == null &&
                        _conversation!.messages.lastOrNull?.parentMessageId ==
                            parent),
          ) &&
          cloud.emailSessionRevision.value == account;
      try {
        await _stopReply();
        if (!active()) return;
        final task = await cloud.getTask(taskId);
        if (!active()) return;
        if (const {'running', 'queued', 'pausing'}.contains(task['status'])) {
          await _recordAgentReplyNotice(
            _requestGeneration,
            conversationId,
            parent,
            '还没确认暂停，追问和附件已留在输入框',
          );
          _recheckTask(taskId);
          return;
        }
        if (!const {
          'paused',
          'failed',
          'cancelled',
          'completed',
          'succeeded',
          'partially_completed',
        }.contains(task['status']))
          return;
        if (const {
          'completed',
          'succeeded',
          'partially_completed',
        }.contains(task['status'])) {
          await _resumePendingCapabilityTask(_conversation!);
          if (!active() || _isGenerating) return;
        }
        setState(() => _sendingRichFollowUp = false);
        await _sendMessage(submittedDraft: draft, allowSchedule: false);
      } catch (_) {
        if (active()) {
          await _recordAgentReplyNotice(
            _requestGeneration,
            conversationId,
            parent,
            '追问还没发出，草稿已保留',
          );
        }
      } finally {
        if (mounted && _sendingRichFollowUp)
          setState(() => _sendingRichFollowUp = false);
      }
      return;
    }
    await _steerReply(
      taskId,
      conversationId,
      _composerController.messageText,
      manual: true,
    );
  }

  Future<bool> _steerReply(
    String taskId,
    String conversationId,
    String text, {
    required bool manual,
  }) async {
    final parent = _pendingReplyParentId;
    if (parent == null || text.trim().isEmpty) return false;
    final cloud = CapabilityCloudSync.instance;
    final revision = cloud.emailSessionRevision.value;
    final offset = _streamingReply.value.length;
    final draft = _composerController.value;
    final capability = jsonEncode(_composerController.messageMetadata());
    final generation = _requestGeneration;
    return _instructions.submit(
      taskId: taskId,
      generation: generation,
      manual: manual,
      text: text,
      send: () async {
        bool inScope() =>
            _isCurrentRequest(generation, conversationId) &&
            revision == cloud.emailSessionRevision.value &&
            _conversation?.latestUserMessage?.id == parent;
        if (!inScope()) return false;
        final queued = _lateAgentContinuations
            .where(
              (item) =>
                  item.parent == parent &&
                  item.conversationId == conversationId &&
                  (item.draft != null) == manual &&
                  item.text == text &&
                  item.revision == revision,
            )
            .firstOrNull;
        if (queued != null) return queued.dispatched.future;
        if (_lastAgentSteeringTaskId != taskId) {
          _lastAgentSteeringTaskId = taskId;
          _nextAgentSteeringSequence = 0;
          _pendingAgentSteeringText = null;
        }
        if (_pendingAgentSteeringText != text ||
            _pendingAgentSteeringQuestionAnswer != !manual) {
          _pendingAgentSteeringQuestionAnswer = !manual;
          _pendingAgentSteeringText = text;
          _pendingAgentSteeringMessageId = CapabilityCloudSync.newTaskId();
          _pendingAgentSteeringSequence = _nextAgentSteeringSequence + 1;
        }
        final messageId = _pendingAgentSteeringMessageId!;
        var sequence = _pendingAgentSteeringSequence!;
        Future<bool> post() => cloud.sendAgentTaskSteering(
          taskId: taskId,
          messageId: messageId,
          sequence: sequence,
          content: text,
          questionAnswer: !manual,
        );
        try {
          bool accepted;
          try {
            accepted = await post();
          } catch (error) {
            if (!inScope()) return false;
            final snapshot = await cloud.findTask(taskId);
            if (!inScope()) return false;
            final receipts = snapshot?['steering_receipts'];
            if (receipts is! List) rethrow;
            if (receipts.whereType<Map>().any(
              (r) => r['message_id'] == messageId,
            )) {
              accepted = true;
            } else if (error is CapabilityCloudResponseError &&
                error.code == 'steering_sequence_conflict') {
              // Only an explicit rejection permits resequencing the same ID.
              sequence = nextReplyInstructionSequence(receipts);
              _pendingAgentSteeringSequence = sequence;
              accepted = await post();
            } else {
              rethrow;
            }
          }
          if (!inScope()) return false;
          if (!accepted) {
            final item = _DeferredFollowUp(
              conversationId: conversationId,
              text: text,
              revision: revision,
              parent: parent,
              draft: manual ? draft : null,
              capability: capability,
            );
            _lateAgentContinuations.add(item);
            unawaited(_dispatchLateAgentContinuations());
            return await item.dispatched.future;
          } else if (_steerableTaskId == taskId && inScope()) {
            _nextAgentSteeringSequence = max(
              sequence,
              _nextAgentSteeringSequence,
            );
            final live = _agentStreamPresentation.value;
            final rows = mergeChatProcessDetails([
              ...live.events,
              {
                'step_id': 'follow_up:$messageId',
                'kind': 'follow_up',
                if (!manual) 'intent_mode': 'question_answer',
                'sequence': sequence,
                'status': 'received',
                'offset': offset,
                'text': text,
              },
            ]);
            _agentProcessDetails
              ..clear()
              ..addAll(rows);
            _agentStreamPresentation.value = live.copyWith(
              events: rows,
              details: rows,
              detailsRevision: live.detailsRevision + 1,
            );
          }
          _pendingAgentSteeringText = null;
          _pendingAgentSteeringMessageId = null;
          _pendingAgentSteeringSequence = null;
          if (inScope()) {
            if (manual &&
                _composerController.value == draft &&
                jsonEncode(_composerController.messageMetadata()) ==
                    capability) {
              _composerController.clear();
            }
            if (manual) _onQuestionFollowUpSent(conversationId, text);
            _followLatestMessage = true;
            _userScrollingMessages = false;
            _scrollToLatest();
          }
          return true;
        } catch (_) {
          if (inScope()) {
            await _recordAgentReplyNotice(
              _requestGeneration,
              conversationId,
              parent,
              '追问还没确认收到，内容已保留，请重试',
            );
          }
          return false;
        }
      },
    );
  }

  Future<void> _dispatchLateAgentContinuations() async {
    if (!mounted || _dispatchingLateAgentContinuations || _isGenerating) return;
    if (_sendLocked ||
        _savingMessageEdit ||
        _editingQuestion != null ||
        _isDeletingReply ||
        _voicePanelVisible) {
      _releaseDeferredFollowUps();
      return;
    }
    _dispatchingLateAgentContinuations = true;
    try {
      while (mounted && !_isGenerating && _lateAgentContinuations.isNotEmpty) {
        final conversationId = _conversation?.id;
        if (conversationId == null) {
          _releaseDeferredFollowUps();
          return;
        }
        final revision =
            CapabilityCloudSync.instance.emailSessionRevision.value;
        final item = _lateAgentContinuations.first;
        if (item.revision != revision ||
            item.conversationId != conversationId ||
            !_conversation!.messages.any((m) => m.id == item.parent)) {
          _lateAgentContinuations.remove(item);
          item.finish(false);
          continue;
        }
        try {
          await _sendMessage(
            allowSchedule: false,
            submittedText: item.text,
            questionAnswer: item.draft == null,
            submittedConversationId: conversationId,
            onPersisted: () {
              if (!_lateAgentContinuations.remove(item)) return;
              item.finish(true);
              if (item.draft != null) {
                if (_composerController.value == item.draft &&
                    jsonEncode(_composerController.messageMetadata()) ==
                        item.capability) {
                  _composerController.clear();
                }
                _onQuestionFollowUpSent(conversationId, item.text);
              }
            },
          );
        } on Object {
          if (mounted &&
              _conversation?.id == conversationId &&
              item.draft != null) {
            _showReplyError('追问未发送，内容已保留，请重试');
          }
        } finally {
          if (_lateAgentContinuations.remove(item)) item.finish(false);
        }
      }
    } finally {
      _dispatchingLateAgentContinuations = false;
    }
  }

  Future<bool> _confirmAgentMcpTool({
    required String connectionName,
    required String toolName,
    required String description,
    required Object? arguments,
  }) async {
    if (!mounted) return false;
    final encodedArguments = const JsonEncoder.withIndent(
      '  ',
    ).convert(arguments is Map ? arguments : const <String, Object?>{});
    final visibleArguments = encodedArguments.length <= 6000
        ? encodedArguments
        : '${encodedArguments.substring(0, 6000)}\n…（内容过长，已截断）';
    return await showDialog<bool>(
          context: context,
          barrierDismissible: false,
          builder: (dialogContext) => AlertDialog(
            backgroundColor: Colors.white,
            title: Text('允许调用 $connectionName？'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    toolName.isEmpty ? 'MCP 工具' : toolName,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  if (description.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Text(description),
                  ],
                  const SizedBox(height: 14),
                  const Text('将发送给这个连接器的内容：'),
                  const SizedBox(height: 6),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF5F5F7),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: SelectableText(
                      visibleArguments,
                      style: const TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 12,
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  const Text(
                    '确认绑定当前对象和参数；内容变化后会重新判断。拒绝后等待你更新任务。',
                    style: TextStyle(color: Color(0xFF666666), fontSize: 13),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(false),
                child: const Text('拒绝'),
              ),
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(true),
                child: const Text('允许执行一次'),
              ),
            ],
          ),
        ) ??
        false;
  }

  Future<bool> _confirmAgentNetworkAccess(
    String purpose,
    List<String> domains, {
    Object? details,
    bool dependencyInstall = false,
  }) async {
    if (!mounted || domains.isEmpty) return false;
    return await showDialog<bool>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            backgroundColor: Colors.white,
            title: Text(dependencyInstall ? '允许为当前任务准备依赖？' : '允许本次脚本联网？'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(purpose),
                  if (details is Map && details.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    const Text('本次执行的内容：'),
                    const SizedBox(height: 6),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF5F5F7),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: SelectableText(
                        const JsonEncoder.withIndent('  ').convert(details),
                        style: const TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 12,
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                  for (final domain in domains)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: Text('• $domain'),
                    ),
                  const SizedBox(height: 10),
                  Text(
                    dependencyInstall
                        ? '仅用于从官方包源下载清单中的依赖，并供当前任务后续沙箱调用。任务代码仍保持断网。'
                        : '仅允许本次已确认的代码、参数和文件访问以上域名；不会给其他调用开放权限。',
                    style: TextStyle(color: Color(0xFF666666), fontSize: 13),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(false),
                child: Text(dependencyInstall ? '拒绝安装' : '保持断网'),
              ),
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(true),
                child: const Text('允许本次'),
              ),
            ],
          ),
        ) ??
        false;
  }

  Future<List<Map<String, Object?>>> _buildAiMessages(
    List<AiConversationMessage> history,
  ) async {
    final aiMessages = <Map<String, Object?>>[];
    AiConversationMessage? user;
    for (final message in history.where((item) => !item.isDeletedMarker)) {
      if (message.isUser) user = message;
      // Process-only nodes belong to the UI, not to the model conversation.
      if (!message.isUser && hasReplyFollowUp(message)) {
        // Used only when no native checkpoint exists. Keep follow-ups in the
        // original order without exposing private process or tool metadata.
        final parts = splitAgentReplyAtQuestions(
          message.text,
          message.agentProcessDetails.where((d) => d['kind'] == 'follow_up'),
        );
        for (final part in parts) {
          if (part case AgentReplyText(:final text)) {
            final prose = chatReplyText(
              _conversation,
              user,
              text,
              message.agentProcessDetails,
            );
            if (prose.trim().isNotEmpty) {
              aiMessages.add({'role': 'assistant', 'content': prose});
            }
          } else if (part case AgentReplyQuestion(:final value)) {
            aiMessages.add({'role': 'user', 'content': value['text']});
          }
        }
        continue;
      }
      if (!message.isUser && message.text.trim().isEmpty) continue;
      final presented = presentChatMessage(_conversation, message);
      final text = message.isUser
          ? presented.text
          : chatReplyText(
              _conversation,
              user,
              message.text,
              message.agentProcessDetails,
            );
      final parts = <Map<String, Object?>>[
        if (text.isNotEmpty) {'type': 'text', 'text': text},
        if (message.isUser)
          for (final label in CapabilityTagTextController.submittedLabels(
            text,
            presented.capability,
          ))
            {'type': 'text', 'text': label},
        if (message.readingPassage case final passage?)
          {'type': 'text', 'text': passage},
      ];
      for (final attachment in message.attachments) {
        if (attachment.isAnnotationExplanation) continue;
        final ready = await _prepareAttachment(attachment);
        parts.add({
          'type': 'text',
          'text': '附件《${ready.name}》（资料 ID：${ready.id}）',
        });
      }
      if (presented.annotations.isNotEmpty) {
        final names = {for (final a in message.attachments) a.id: a.name};
        for (final (index, annotation) in presented.annotations.indexed) {
          final context = chatAnnotationGroupText(
            annotation,
            presented.annotations,
            names,
            preserveComment: true,
          );
          parts.add({
            'type': 'text',
            'text': '[注释 ${index + 1}] $context',
            'annotation_context': true,
          });
        }
      }
      aiMessages.add({
        'role': message.isUser ? 'user' : 'assistant',
        'content': parts,
        'work_message_id': message.id,
        if (!message.isUser && message.parentMessageId != null)
          'work_parent_message_id': message.parentMessageId,
      });
    }
    return aiMessages;
  }

  bool _referencesPreviousResult(String text) => RegExp(
    r'(这个|上述|刚才|上一份|上一个|之前的|已有的|结果|成果|它|继续|修改|改成|优化|完善)',
  ).hasMatch(text);

  bool _startsSeparateWork(String text) =>
      RegExp(r'(新任务|新工作|另一个任务|另一个工作|另外一件事|换个任务|换个工作)').hasMatch(text);

  bool _requestsProblemAttemptContinuation(String text) => RegExp(
    r'(继续|再试|重新尝试|继续排查|继续修复|换一种|换个方法|换成|改为|改用|补充条件|新条件|我提供|我决定)',
  ).hasMatch(text);

  Future<List<Map<String, Object?>>> _agentTaskMaterials(
    List<AiConversationMessage> messages, {
    String? workId,
    String? referenceQuestionId,
    String? annotationQuestionId,
  }) async {
    final allowedMessageIds = <String>{
      for (final message in messages)
        if (message.workId == workId) message.id,
      if (referenceQuestionId != null) referenceQuestionId,
    };
    final pendingReply = messages.reversed
        .where((message) => !message.isUser && !message.isDeletedMarker)
        .firstOrNull;
    if (pendingReply?.agentProcessStatus == 'waiting_for_user' &&
        pendingReply?.parentMessageId != null) {
      allowedMessageIds.add(pendingReply!.parentMessageId!);
    }
    final materialsById = <String, Map<String, Object?>>{};
    for (final message in messages) {
      if (message.isDeletedMarker) continue;
      if (!allowedMessageIds.contains(message.id)) continue;
      for (final attachment in message.attachments) {
        if (attachment.isAnnotationExplanation) continue;
        if (annotationQuestionId != null &&
            attachment.isImage &&
            message.id != annotationQuestionId)
          continue;
        final ready = await _prepareAttachment(attachment);
        materialsById[attachment.id] = {
          'id': attachment.id,
          'name': attachment.name,
          'attachment_id': ready.remoteAttachmentId,
          'kind': attachment.isImage ? 'image' : 'document',
        };
      }
    }
    return materialsById.values.toList(growable: false);
  }

  Future<List<Map<String, Object?>>> _learningKnowledgeMaterials(
    LearningSpaceStore store,
    int? taskId, {
    List<LearningMaterial>? selected,
    required String query,
    required bool Function() isCurrent,
    required List<Map<String, String>> issues,
  }) async {
    final sources = selected ?? await store.materials(taskId: taskId);
    if (sources.isEmpty || !isCurrent()) return const [];
    final ready = <(int, Map<String, Object?>)>[];
    for (var source in sources) {
      if (!isCurrent()) return const [];
      if (source.bookId case final bookId?) {
        if (store.scope == 'local') continue;
        try {
          final result = await _readingTaskMaterials.prepare(
            library: _bookLibrary,
            bookId: bookId,
            isCancelled: () => !isCurrent(),
            allowLegacyConversion: false,
          );
          for (final material in result.materials) {
            ready.add((
              source.id,
              {
                ...material,
                'id': 'learning-${source.id}-${material['id']}',
                'knowledge_reference': true,
                if (selected != null) 'selected_reference': true,
              },
            ));
          }
          for (final issue in result.issues) {
            issues.add({
              'source_name': issue.sourceName,
              'message': issue.message,
            });
          }
        } catch (_) {
          if (!isCurrent()) return const [];
          await store.checkAccount();
          issues.add({'source_name': source.title, 'message': '书籍正文暂不可读取'});
        }
        continue;
      }
      if (selected != null && !source.hasReadyAttachment) {
        await LearningMaterialPreparation.instance.ensurePrepared(
          store,
          source,
        );
        if (!isCurrent()) return const [];
        final refreshed = await store.material(source.id);
        if (refreshed == null || refreshed.location != source.location) {
          throw const FormatException('所选资料已变更，请重新选择');
        }
        source = refreshed;
        if (source.kind == 'link' && source.readableText == null) {
          issues.add({
            'source_name': source.title,
            'message': '链接正文尚未就绪，请在知识库中重新读取',
          });
          continue;
        }
      }
      if (source.hasReadyAttachment) {
        ready.add((
          source.id,
          {
            'id': 'learning-${source.id}',
            'name': source.title,
            'kind': 'document',
            'attachment_id': source.attachmentId,
          },
        ));
      } else if (source.kind != 'link' || source.readableText != null) {
        LearningMaterialPreparation.instance.prepare(store, source);
        issues.add({
          'source_name': source.title,
          'message':
              source.preparationError ??
              (store.scope == 'local' ? '登录后可准备正文' : '正文正在准备'),
        });
      }
    }
    return LocalKnowledgeService(
      store,
    ).rankAgentMaterials(query, ready, taskId: taskId, isCurrent: isCurrent);
  }

  Future<Map<String, Object?>?> _agentTaskCapability(
    AiConversationMessage question, {
    bool resume = false,
  }) async {
    final metadata = CapabilityTagTextController.toolsOnly(
      question.text,
      resume
          ? question.capabilityMetadata
          : CapabilityTagTextController.availableMetadata(
              question.text,
              question.capabilityMetadata,
            ),
    );
    if (question.capabilityMetadata?['type'] == 'source') return null;
    if (metadata?['type'] == 'action' && metadata?['id'] == 'create-image') {
      return {'type': 'action', 'id': 'create-image'};
    }
    if (metadata?['type'] == 'action' && metadata?['id'] == 'create-skill') {
      return {'type': 'action', 'id': 'create-skill'};
    }
    if (metadata?['type'] == 'action' && metadata?['id'] == 'revise-skill') {
      return {
        'type': 'action',
        'id': 'revise-skill',
        if (metadata?['target_id'] case final String targetId)
          'target_id': targetId,
      };
    }
    if (metadata?['type'] == 'skill' ||
        metadata?['type'] == 'plugin' ||
        metadata?['type'] == 'mcp' ||
        metadata?['type'] == 'builtin_skill') {
      return CapabilityTagTextController.executionMetadata(metadata!);
    }
    final targetId =
        metadata?['target_id']?.toString() ??
        _messages
            .where(
              (message) =>
                  !message.isUser &&
                  message.capabilityMetadata?['type'] == 'draft',
            )
            .lastOrNull
            ?.capabilityMetadata?['draft_id']
            ?.toString();
    if (targetId == null) return null;
    final target = await CapabilityStore.instance.findForOwner(
      targetId,
      await CapabilityCloudSync.instance.signedInAccountId,
    );
    final version = target?.currentVersion;
    if (target == null || version == null) return null;
    return {'id': target.id, 'version_id': version.id};
  }

  Future<List<Map<String, Object?>>> _uploadAnnotationGroups(
    AiConversationMessage question,
    String authorization, {
    required String accountScope,
    required bool Function() isCurrent,
  }) async {
    final annotations = question.annotations;
    final images = {
      for (final item in question.attachments.where(
        (item) => item.isAnnotationExplanation,
      ))
        item.id: item,
    };
    final ids = annotations
        .expand((annotation) => annotation.explanationImageIds)
        .toList();
    if (ids.isEmpty) return const [];
    if (question.attachments.length > 9 ||
        ids.length > 9 ||
        ids.toSet().length != ids.length ||
        ids.any((id) => !images.containsKey(id))) {
      throw const AiException('解释图或附件数量无效，已保留整批注释');
    }
    if (ids.any((id) => !images[id]!.belongsToExplanationOwner(accountScope))) {
      throw const AiException('解释图属于原账号，请切换到原账号再发送');
    }
    final ordinaryBytes = question.attachments
        .where((item) => item.isImage && !item.isAnnotationExplanation)
        .fold<int>(0, (sum, item) => sum + item.byteLength);
    final imageBudget = (5 * 1024 * 1024 - ordinaryBytes) ~/ ids.length;
    if (imageBudget <= 0) {
      throw const AiException('本轮图片合计超过 5 MB，已保留整批注释');
    }
    final names = {for (final item in question.attachments) item.id: item.name};
    final groups = <Map<String, Object?>>[];
    for (final (index, annotation) in annotations.indexed) {
      final imageIds = annotation.explanationImageIds;
      if (imageIds.length > ChatAnnotation.maxExplanationImages) {
        throw AiException('注释 ${index + 1} 最多可以添加三张解释图');
      }
      final uploaded = <String>[];
      for (final id in imageIds) {
        if (!isCurrent()) return const [];
        try {
          uploaded.add(
            await _attachmentPreparer.uploadAnnotationImage(
              images[id]!,
              messageId: question.id,
              authorization: authorization,
              byteBudget: imageBudget,
            ),
          );
        } on Object catch (error) {
          final detail = error is FormatException
              ? error.message
              : '请检查图片或网络连接';
          throw AiException('注释 ${index + 1} 的解释图准备失败。$detail。已保留整批注释');
        }
      }
      groups.add({
        'id': annotation.id,
        'number': index + 1,
        'text': chatAnnotationGroupText(
          annotation,
          annotations,
          names,
          preserveComment: true,
        ),
        'image_ids': uploaded,
      });
    }
    return groups;
  }

  Future<
    ({
      String taskId,
      String reply,
      List<Map<String, Object?>> artifacts,
      String? skillDocument,
      Map<String, String>? skillFiles,
      CreatedSkillReceipt? createdSkill,
      String? agentSessionId,
      String? agentSnapshotId,
      String processSummary,
      String processStatus,
      List<AiChatWebSource> webSources,
      List<ReadingCompanionEvidence> readingEvidence,
      List<AgentResultCardData> resultCards,
      String? bookSearchId,
    })?
  >
  _runAgentTaskReply({
    required int generation,
    required String conversationId,
    required AiConversationMessage question,
    required List<AiConversationMessage> history,
    required List<Map<String, Object?>> aiMessages,
    required String modelId,
    required String reasoningLevel,
    String? resumeTaskId,
    Map<String, dynamic>? observedTask,
    String? textContinuationOf,
    String? annotationTaskId,
  }) async {
    final workId = question.workId;
    final conversation = _conversation;
    bool isCurrent() => _isCurrentRequest(generation, conversationId);
    if (!isCurrent()) return null;
    final conversationBookName = conversation?.bookName.trim() ?? '';
    final bookId =
        conversation?.bookId ??
        (conversationBookName.isNotEmpty &&
                conversationBookName == _selectedReadingTaskBookName.trim()
            ? _selectedReadingTaskBookId
            : null);
    final resumesBookTask = resumeTaskId != null && bookId != null;
    var learningTaskId = conversation?.learningTaskId;
    String? usageTaskTitle;
    final resumesLearningTask = resumeTaskId != null && learningTaskId != null;
    final hasExplanationImages = question.annotations.any(
      (annotation) => annotation.explanationImageIds.isNotEmpty,
    );
    final hasAnnotationBatch =
        hasExplanationImages ||
        annotationTaskId != null ||
        _pendingAnnotationBatch?.id == question.id;
    if (hasAnnotationBatch &&
        _pendingAnnotationBatch?.id == question.id &&
        await _currentDrawingAccountScope() != _pendingAnnotationBatchScope) {
      throw const AiException('账号已变更，请打开原账号会话重试');
    }
    final cloud = CapabilityCloudSync.instance;
    final accountRevision = cloud.emailSessionRevision.value;
    final readingDiscussion = conversation?.usesDedicatedCompanion == true;
    final authorization = hasAnnotationBatch || readingDiscussion
        ? (await cloud.authenticatedHeaders())['Authorization']!
        : null;
    final annotationGroups = !hasExplanationImages
        ? const <Map<String, Object?>>[]
        : await _uploadAnnotationGroups(
            question,
            authorization!,
            accountScope: _drawingAccountScope(
              await cloud.accountIdForAuthorization(authorization),
            ),
            isCurrent: isCurrent,
          );
    if (!isCurrent()) return null;
    final passage = conversationId == _companionConversationId
        ? _readingPassage
        : null;
    final sourceId = bookId == null || resumesBookTask
        ? null
        : passage != null && passage.bookId == bookId
        ? passage.sourceId
        : conversation?.isReadingCompanion == true
        ? conversation?.companionSourceId ??
              (_companionTarget?.source.bookId == bookId
                  ? _companionTarget?.source.id
                  : null)
        : await _historyService.readingSourceId(conversationId, bookId);
    if (!isCurrent()) return null;
    final firstQuestionInWork = history
        .takeWhile((message) => message.id != question.id)
        .every(
          (message) =>
              !message.isUser ||
              message.isDeletedMarker ||
              message.workId != workId,
        );
    final readingContext = firstQuestionInWork && !resumesBookTask
        ? await loadReadingTaskContext(_bookLibrary, bookId, sourceId: sourceId)
        : '';
    if (!isCurrent()) return null;
    final materials = <Map<String, Object?>>[
      if (!resumesBookTask && !resumesLearningTask)
        ...await _agentTaskMaterials(
          history,
          workId: workId,
          referenceQuestionId: question.workReferenceQuestionId,
          annotationQuestionId: hasExplanationImages ? question.id : null,
        ),
    ];
    final readingMaterialIssues = <Map<String, String>>[];
    if (learningTaskId case final taskId? when resumeTaskId == null) {
      try {
        final store = await LearningSpaceStore.open();
        switch (await store.taskMembership(taskId)) {
          case LearningTaskMembership.active:
            usageTaskTitle = (await store.tasks())
                .where((task) => task.id == taskId)
                .firstOrNull
                ?.title;
            materials.addAll(
              await _learningKnowledgeMaterials(
                store,
                taskId,
                query: question.text,
                isCurrent: isCurrent,
                issues: readingMaterialIssues,
              ),
            );
          case LearningTaskMembership.removed:
            learningTaskId = null;
          case LearningTaskMembership.absent:
            throw const AiException('这条会话不在当前账号的学习任务中');
        }
      } on StateError {
        learningTaskId = null;
        if (isCurrent()) _showReplyError('暂时无法读取任务知识库');
      }
    }
    var references = ComposerReferences.empty;
    final labels = CapabilityTagTextController.sources(
      presentChatMessage(conversation, question).capability,
    );
    if (labels.isNotEmpty && isCurrent() && resumeTaskId == null) {
      try {
        final store = await LearningSpaceStore.open();
        references = await ComposerReferences.resolve(store, labels, isCurrent);
        if (!isCurrent()) return null;
        final selected = await _learningKnowledgeMaterials(
          store,
          null,
          selected: references.knowledge,
          query: question.text,
          isCurrent: isCurrent,
          issues: readingMaterialIssues,
        );
        if (!isCurrent()) return null;
        if (selected.isEmpty && references.notes.isEmpty) {
          throw const AiException('所选资料的正文暂不可读，请在知识库检查后重试');
        }
        final known = materials.map((m) => m['id']).toSet();
        materials.addAll(selected.where((m) => known.add(m['id'])));
        materials.addAll(references.noteMaterials);
        await store.checkAccount();
      } on FormatException catch (error) {
        throw AiException(error.message);
      } on StateError {
        throw const AiException('当前账号无法读取所选资料，请重新选择');
      }
    }
    if (bookId != null && resumeTaskId == null && isCurrent()) {
      _agentStreamPresentation.value = const _AgentStreamPresentation(
        currentStep: '正在同步书籍资料',
        phase: 'reading_material',
        expanded: true,
      );
      final ReadingTaskMaterialResult prepared;
      try {
        prepared = await _readingTaskMaterials.prepare(
          library: _bookLibrary,
          bookId: bookId,
          sourceId: sourceId,
          isCancelled: () => !isCurrent(),
          allowLegacyConversion: !readingDiscussion,
        );
      } on FormatException catch (error) {
        throw AiException(error.message);
      }
      if (!isCurrent()) return null;
      if (prepared.materials.isNotEmpty) {
        final store = await LearningSpaceStore.open();
        final localBook = (await store.materials())
            .where((s) => s.bookId == bookId)
            .firstOrNull;
        if (localBook != null) {
          materials.addAll(
            await LocalKnowledgeService(store).rankAgentMaterials(
              question.text,
              [for (final m in prepared.materials) (localBook.id, m)],
              isCurrent: isCurrent,
            ),
          );
        }
      }
      if (prepared.issues.isNotEmpty) {
        readingMaterialIssues.addAll(
          prepared.issues
              .take(8)
              .map(
                (issue) => {
                  'source_name': issue.sourceName,
                  'message': issue.message,
                },
              ),
        );
        if (!readingDiscussion) {
          _showReplyError(
            prepared.materials.isEmpty
                ? '这本书的正文暂未同步，可继续使用书籍信息和选段'
                : '部分书籍正文暂未同步，已就绪的资料仍可读取',
          );
        }
      }
    }
    if (!isCurrent()) return null;
    final taskMessages = aiMessages;
    final capability = await _agentTaskCapability(
      question,
      resume: resumeTaskId != null,
    );
    final isImageGeneration =
        capability?['type'] == 'action' && capability?['id'] == 'create-image';
    if (!_isCurrentRequest(generation, conversationId)) return null;

    final taskId =
        resumeTaskId ?? annotationTaskId ?? CapabilityCloudSync.newTaskId();
    Map<String, dynamic>? recovery;
    var continueAbortedTurn = false;
    if (resumeTaskId != null) {
      recovery = observedTask ?? await cloud.getTask(taskId);
      if (recovery['status'] == 'running' || recovery['status'] == 'pausing') {
        throw const AiException('云端仍在确认暂停，请稍后继续');
      }
      if (recovery['status'] == 'cancelled') {
        throw const AiException('这个任务已取消');
      }
      if (recovery['agent_snapshot_id'] == null) {
        throw const AiException('原任务没有可用恢复快照，请重新发送消息');
      }
      continueAbortedTurn = const {
        'paused',
        'failed',
      }.contains(recovery['status']);
    }
    if (!isCurrent() || cloud.emailSessionRevision.value != accountRevision) {
      return null;
    }
    _agentReasoningStopwatch?.stop();
    _agentReasoningPublishTimer?.cancel();
    _agentProcessDetails.clear();
    final previousDetails = _conversation
        ?.nodeById(_pendingContinuationMessageId ?? '')
        ?.agentProcessDetails;
    if (resumeTaskId != null) {
      _agentProcessDetails.addAll(
        mergeChatProcessDetails([
          ...?previousDetails?.where((d) => d['kind'] == 'follow_up'),
          ..._followUpReceipts(
            recovery?['steering_receipts'],
            taskId: taskId,
            offset:
                _conversation
                    ?.nodeById(_pendingContinuationMessageId ?? '')
                    ?.text
                    .length ??
                0,
            current: true,
          ),
        ]),
      );
    }
    _agentWebSources = <AiChatWebSource>[];
    _agentStreamPresentation.value = const _AgentStreamPresentation(
      currentStep: '正在思考',
      expanded: true,
    );
    _startAgentReasoningClock();
    String? startSessionId = question.agentSessionId;
    String? startSnapshotId = question.agentSnapshotId;
    if (startSessionId == null &&
        startSnapshotId == null &&
        resumeTaskId == null) {
      final previous = replyAnchor(history, question.id);
      if (previous != null && !previous.isIncomplete) {
        startSessionId = previous.agentSessionId;
        startSnapshotId = previous.agentSnapshotId;
      } else if (previous != null && previous.agentSnapshotId != null) {
        // A recovery id may only be a replay marker. Branch only from a real
        // snapshot that includes this turn. Otherwise use the selected history.
        final priorId = conversation
            ?.nodeById(previous.parentMessageId ?? '')
            ?.agentTaskId;
        final prior = await cloud
            .createRemoteAgent(
              expectedAuthorization: authorization,
              readingDiscussion: readingDiscussion,
            )
            .getSnapshot(snapshotId: previous.agentSnapshotId!);
        if (!isCurrent() ||
            cloud.emailSessionRevision.value != accountRevision) {
          return null;
        }
        if (prior != null &&
            priorId != null &&
            prior.messages.any((m) {
              final turn = m.metadata?['xiaoqi_agent_turn'];
              return m.role == genkit.Role.user &&
                  turn is Map &&
                  turn['task_id'] == priorId;
            })) {
          startSnapshotId = prior.snapshotId;
        }
      }
    }
    final latestLegacyMessageIndex = taskMessages.lastIndexWhere(
      (message) => message['role'] == 'user',
    );
    if (latestLegacyMessageIndex < 0) {
      throw const FormatException('当前回合缺少用户消息');
    }
    final latestBaseMessage = taskMessages[latestLegacyMessageIndex];
    final submitted = presentChatMessage(_conversation, question);
    final currentTurnText = textContinuationOf == null
        ? submitted.text
        : latestBaseMessage['content'].toString();
    final latestLegacyMessage = hasExplanationImages
        ? {
            ...latestBaseMessage,
            'content': [
              for (final part
                  in (latestBaseMessage['content'] as List).whereType<Map>())
                if (part['annotation_context'] != true) part,
            ],
          }
        : latestBaseMessage;
    final intentMode = question.isQuestionAnswer
        ? 'question_answer'
        : currentTurnText.trim().isNotEmpty || submitted.annotations.isNotEmpty
        ? null
        : submitted.capability != null &&
              submitted.capability?['type'] != 'source'
        ? 'capability_only'
        : materials.isNotEmpty
        ? 'attachment_only'
        : null;
    final skillRevisionDraft = await _skillRevisionDraft(question);
    final notesService = LearningNotesService.instance;
    final notesScope = await notesService.accountScope();
    final nativeNotesEnabled = await notesService.selected(capability);
    if (nativeNotesEnabled) notesService.processing(conversationId);
    final turnMetadata = <String, dynamic>{
      'inline_questions': true,
      'inline_artifacts': true,
      if (textContinuationOf != null)
        'text_continuation_of': textContinuationOf,
      if (notesScope != null) 'device_file_lookup': true,
      'visual_preview': 'image_gallery',
      if (notesScope != null) 'device_note_tools': true,
      if (nativeNotesEnabled)
        'learning_note_topics': await notesService.topics(),
      'task_id': taskId,
      'attempt_id': taskId,
      'workflow_id': conversationId,
      if (workId != null) 'work_id': workId,
      'work_context_message_ids': {
        for (final message in history)
          if (message.isUser &&
              !message.isDeletedMarker &&
              (workId == null || message.workId == workId))
            message.id,
        if (question.workReferenceQuestionId != null)
          question.workReferenceQuestionId!,
      }.toList(),
      if (question.workReferenceQuestionId != null)
        'work_reference_question_id': question.workReferenceQuestionId,
      'problem_attempt_stage_id':
          question.problemAttemptStageId ?? workId ?? conversationId,
      'work_goal': history
          .where(
            (message) =>
                message.isUser &&
                !message.isDeletedMarker &&
                (workId == null || message.workId == workId),
          )
          .map((message) => message.text.trim())
          .firstWhere(
            (text) => text.isNotEmpty,
            orElse: () => question.text.trim(),
          ),
      'user_message_id': question.id,
      'capability_scope_operation': question.effectiveCapabilityScopeOperation,
      'model_id': modelId,
      'reasoning_level': reasoningLevel,
      if (question.capabilityTagOrigin != 'inherited' && capability != null)
        'capability': capability,
      'selected_capabilities':
          capability == null ||
              capability['type'] == 'action' ||
              question.capabilityTagOrigin == 'inherited'
          ? const []
          : capability['selected_capabilities'] ??
                (capability['type'] == 'skill' || capability['type'] == 'plugin'
                    ? [capability]
                    : const []),
      'selected_mcp_connections':
          capability == null ||
              capability['type'] == 'action' ||
              question.capabilityTagOrigin == 'inherited'
          ? const []
          : capability['selected_mcp_connections'] ??
                (capability['type'] == 'mcp' ? [capability] : const []),
      'materials': materials,
      if (learningTaskId != null) 'learning_task_id': learningTaskId,
      'learning_task_title': ?usageTaskTitle,
      if (readingContext.isNotEmpty) 'reading_context': readingContext,
      if (readingMaterialIssues.isNotEmpty)
        'reading_material_issues': readingMaterialIssues,
      if (skillRevisionDraft != null)
        'skill_revision_draft': skillRevisionDraft,
      if (readingDiscussion && bookId != null)
        'reading_companion_book': await ReadingBookPreparation.instance.bookKey(
          bookId,
        ),
      if (readingDiscussion && bookId != null && sourceId != null)
        'reading_companion_version': (await _bookLibrary.listSourcesForBook(
          bookId,
        )).where((source) => source.id == sourceId).firstOrNull?.contentHash,
      if (hasAnnotationBatch) 'annotation_batch': true,
      if (submitted.annotations.isNotEmpty)
        'annotation_count': submitted.annotations.length,
      if (annotationGroups.isNotEmpty) 'annotation_groups': annotationGroups,
      if (intentMode != null) 'intent_mode': intentMode,
      'current_turn_text': currentTurnText,
      if (startSessionId == null && startSnapshotId == null)
        'legacy_history': taskMessages
            .take(latestLegacyMessageIndex)
            .toList(growable: false),
    };
    final userMessage = _messageForAgent(
      latestLegacyMessage,
      metadata: {'xiaoqi_agent_turn': turnMetadata},
    );
    Future<List<String>> Function()? deviceMemory;
    MemoryDeviceChannel? memoryChannel;
    if (!readingDiscussion &&
        !hasAnnotationBatch &&
        !isImageGeneration &&
        question.isUser &&
        !question.isQuestionAnswer &&
        (submitted.capability == null ||
            submitted.capability?['id'] == memorySkill) &&
        submitted.annotations.isEmpty &&
        question.annotations.isEmpty &&
        question.attachments.isEmpty &&
        question.readingPassage == null &&
        question.displayText == question.text &&
        currentTurnText.trim().isNotEmpty) {
      final memory = await AgentMemoryStore.forChat();
      final owner = memory == null ? null : await cloud.signedInAccountId;
      if (!isCurrent() || accountRevision != cloud.emailSessionRevision.value) {
        return null;
      }
      if (memory != null && memory.owner == owner) {
        final scope = AgentMemoryScope(
          conversationId,
          project: learningTaskId?.toString(),
          work: workId,
        );
        memoryChannel = MemoryDeviceChannel(memory, scope, currentTurnText);
        deviceMemory = () async {
          if (accountRevision != cloud.emailSessionRevision.value ||
              await cloud.signedInAccountId != memory.owner) {
            throw StateError('账号已变化，请重新发送');
          }
          final excerpts = await _scheduledTasks?.excerptsForConversation(
            conversationId,
            currentTurnText,
          );
          if (excerpts != null && excerpts.isNotEmpty) return excerpts;
          return const <String>[];
        };
      }
    }
    final agent = cloud.createRemoteAgent(
      expectedAuthorization: authorization,
      readingDiscussion: readingDiscussion,
      memoryChannel: memoryChannel,
      deviceMemory: deviceMemory == null
          ? null
          : (messageId: question.id, recall: deviceMemory),
    );
    if (readingDiscussion) {
      await ReadingBookPreparation.instance
          .rememberDiscussionOwner(
            conversationId,
            expectedAuthorization: authorization,
          )
          .catchError((Object _) {});
    }
    // Register only after preparing files, context and identity. A local pause
    // during preparation must not leave a task that was never submitted.
    if (!isCurrent() || cloud.emailSessionRevision.value != accountRevision) {
      return null;
    }
    await _persistCapabilityTaskId(conversationId, question.id, taskId);
    if (!isCurrent() || cloud.emailSessionRevision.value != accountRevision) {
      if (resumeTaskId == null &&
          cloud.emailSessionRevision.value == accountRevision) {
        await _clearCapabilityTaskId(conversationId, question.id, taskId);
      }
      return null;
    }
    _activeRemoteIsResume = resumeTaskId != null;
    _activeRemoteAgentTaskId = taskId;
    _activeRemoteAgentConversationId = conversationId;
    _leaseCapabilityTask(taskId);
    if (mounted) setState(() {});
    if (!isCurrent()) return null;
    final chat = agent.chat(
      snapshotId: recovery?['agent_snapshot_id'] as String? ?? startSnapshotId,
      sessionId: recovery == null && startSnapshotId == null
          ? startSessionId
          : null,
    );
    final surfaceProcessor =
        a2ui_core.MessageProcessor<a2ui_flutter.ComponentImplementation>(
          catalogs: [_agentClarificationCatalog],
          defaultVersion: a2ui_core.A2uiProtocolVersion.v0_9,
          validationConfig: a2ui_core.ValidationConfig.relaxed,
        );
    Completer<({genkit.Message message, Map<String, dynamic> action})?>?
    clarificationAction;
    ({genkit.Message message, Map<String, dynamic> action})? pendingA2uiAction;
    var hasInteractiveA2ui = false;
    var keepSurface = false;
    final resultOffsets = <String, int>{};
    Map<String, Object?>? pendingQuestionSubmission;
    var questionPreamble = question.agentClarification?['task_id'] == taskId
        ? (question.agentClarification?['presentation_prefix'] as String? ?? '')
        : '';
    final previousAnswer = conversation?.nodeById(
      _pendingContinuationMessageId ?? '',
    );
    final previousText = previousAnswer?.isIncomplete == true
        ? visibleChatAssistantText(previousAnswer!.text).trimRight()
        : '';

    final receivedGroups = <String>{};
    Future<void> receiveQuestions(Object? raw) async {
      if (raw is! List || cloud.emailSessionRevision.value != accountRevision)
        return;
      final fresh = raw
          .whereType<Map>()
          .where(
            (item) =>
                item['id'] is String &&
                receivedGroups.add(item['id'] as String),
          )
          .toList();
      if (fresh.isEmpty) return;
      final prefix = isCurrent()
          ? mergeChatAssistantContinuation(
              previousText,
              visibleChatAssistantText(_streamingReplyBuffer.toString()),
            )
          : previousText;
      await _receiveInlineQuestions(
        conversationId,
        question.id,
        taskId,
        fresh,
        offer: isCurrent(),
        prefix: prefix.trimRight(),
      );
    }

    Future<void> markQuestionSubmissionAccepted() async {
      final submission = pendingQuestionSubmission;
      if (submission == null) return;
      pendingQuestionSubmission = null;
      try {
        await _persistAgentQuestionState(
          conversationId: conversationId,
          messageId: question.id,
          taskId: taskId,
          questions: (submission['questions'] as List)
              .whereType<Map>()
              .map((item) => Map<String, Object?>.from(item))
              .toList(growable: false),
          draft: Map<String, Object?>.from(submission['draft'] as Map),
          currentIndex: submission['current_index'] as int,
          status: 'submitted',
          interruptRef: submission['interrupt_ref'] as String?,
          presentationPrefix: submission['presentation_prefix'] as String,
        );
      } on Object {
        // Keep the durable `submitting` draft rather than failing an accepted
        // model turn because summary persistence was temporarily unavailable.
      }
    }

    _clearAgentClarification();
    final actionSubscription = surfaceProcessor.model.onAction.subscribe((
      event,
    ) {
      if (!_isCurrentRequest(generation, conversationId)) return;
      final submission = a2uiActionToMessage(event);
      final activeClarification = _agentClarification.value;
      if (activeClarification?.questionPanel == true &&
          identical(activeClarification!.processor, surfaceProcessor)) {
        final actionCompleter = _agentQuestionActionCompleter;
        if (actionCompleter != null && !actionCompleter.isCompleted) {
          unawaited(
            _handleAgentQuestionAction(
              submission.action,
              processor: surfaceProcessor,
              taskId: activeClarification.taskId ?? taskId,
              questions: activeClarification.questions,
              completer: actionCompleter,
            ),
          );
        }
        return;
      }
      final pendingAction = clarificationAction;
      if (pendingAction != null && !pendingAction.isCompleted) {
        pendingAction.complete(submission);
      } else {
        pendingA2uiAction = submission;
      }
    });
    Future<genkit_client.AgentTurn<Map<String, dynamic>>?> submitSurfaceAction(
      Map<String, dynamic> originalTurn,
    ) async {
      final surfaceIds = surfaceProcessor.model.allSurfaces
          .map((surface) => surface.id)
          .toList(growable: false);
      final actionCompleter =
          Completer<({genkit.Message message, Map<String, dynamic> action})?>();
      clarificationAction = actionCompleter;
      _abortActiveAgentTurn = () {
        if (!actionCompleter.isCompleted) actionCompleter.complete(null);
      };
      _agentClarification.value = _AgentClarification(
        processor: surfaceProcessor,
        surfaceIds: surfaceIds,
        conversationId: conversationId,
        messageId: question.id,
        generation: generation,
        status: '请在卡片中完成操作',
        taskId: taskId,
        waitingForOperation: true,
      );
      _lockAgentQuestionLayout();
      final result = pendingA2uiAction ?? await actionCompleter.future;
      clarificationAction = null;
      pendingA2uiAction = null;
      if (result == null || !isCurrent()) return null;
      FocusManager.instance.primaryFocus?.unfocus();
      _unlockAgentQuestionLayout();
      _agentClarification.value = _AgentClarification(
        processor: surfaceProcessor,
        surfaceIds: const [],
        conversationId: conversationId,
        messageId: question.id,
        generation: generation,
        status: '已收到，正在继续',
      );
      return chat.sendStream(
        message: genkit.Message(
          role: result.message.role,
          content: result.message.content,
          metadata: {
            'xiaoqi_agent_turn': {
              ...originalTurn,
              'a2ui_action': result.action,
            },
          },
        ),
      );
    }

    final backgroundProcessDetails = <Map<String, Object?>>[];
    var backgroundSources = <AiChatWebSource>[];
    var backgroundMaterials = <AgentMaterialEvidence>[];
    var bookSearchId = recovery?['book_search_reference'] as String?;
    final backgroundStartedAt = DateTime.now();
    try {
      genkit_client.AgentTurn<Map<String, dynamic>>? restoredTurn;
      var surfaceTurnMetadata = turnMetadata;
      final recoveryStatus = recovery?['status'] as String?;
      if (const {'succeeded', 'partially_completed'}.contains(recoveryStatus) ||
          (recoveryStatus == 'waiting_for_user' &&
              question.agentClarification?['task_id'] != taskId)) {
        final snapshot = await agent.getSnapshot(
          snapshotId: recovery!['agent_snapshot_id'] as String,
        );
        if (!isCurrent()) return null;
        final pendingCard = pendingA2uiFromSnapshot(
          snapshot?.messages ?? const [],
          taskId,
        );
        if (pendingCard != null) {
          surfaceProcessor.processMessages(pendingCard.envelopes);
          if (surfaceProcessor.model.allSurfaces.isNotEmpty) {
            surfaceTurnMetadata = pendingCard.turn;
            restoredTurn = await submitSurfaceAction(surfaceTurnMetadata);
            if (restoredTurn == null) return null;
          }
        }
      }
      var turn =
          restoredTurn ??
          (resumeTaskId == null
              ? chat.sendStream(message: userMessage)
              : continueAbortedTurn
              ? chat.sendStream(
                  message: genkit.Message(
                    role: genkit.Role.user,
                    content: const [],
                    metadata: {
                      // Keep the original material binding for the resumed turn.
                      if (!resumesBookTask && !resumesLearningTask)
                        ...?userMessage.metadata,
                      'xiaoqi_agent_resume': const <String, dynamic>{},
                    },
                  ),
                )
              : chat.sendStream());
      late genkit_client.AgentResponse<Map<String, dynamic>> response;
      String settledText() {
        final state = response.state;
        final answer = state?['answer_text'];
        if (state?['task_id'] == taskId &&
            answer is String &&
            answer.isNotEmpty)
          return answer;
        return response.text;
      }

      final autoRefreshedInterrupts = <Object?>{};
      bool sameActionContext() =>
          isCurrent() && cloud.emailSessionRevision.value == accountRevision;
      ConversationFileLookup? fileLookup;
      var replayStatus =
          restoredTurn == null && resumeTaskId != null && !continueAbortedTurn
          ? recoveryStatus
          : null;
      String? turnTaskStatus;
      while (true) {
        // Response artifacts can include state from earlier turns in this
        // session. Use a fresh stream event or the status of this replay.
        turnTaskStatus = replayStatus;
        replayStatus = null;
        if (_isCurrentRequest(generation, conversationId)) {
          _abortActiveAgentTurn = turn.abort;
        }
        try {
          await for (final chunk in turn.stream) {
            if (cloud.emailSessionRevision.value != accountRevision ||
                (_conversation?.id == conversationId &&
                    _conversation?.latestUserMessage?.id == question.id &&
                    !isCurrent())) {
              continue;
            }
            if (chunk.custom?['task_id'] == taskId) {
              await receiveQuestions(chunk.custom?['inline_questions']);
            }
            final artifactMetadata = chunk.artifact?.metadata;
            final status = artifactMetadata?['task_status'];
            if (artifactMetadata?['task_id'] == taskId &&
                status is String &&
                !_stoppingTaskIds.contains(taskId) &&
                _leasedCapabilityTaskIds.contains(taskId)) {
              turnTaskStatus = status;
              unawaited(
                _sidebarStatus.noteTaskStatus(
                  taskId,
                  status,
                  interruptType: artifactMetadata?['interrupt_type'] as String?,
                ),
              );
            }
            final reference = chunk.custom?['book_search_reference'];
            if (reference is String && reference != bookSearchId) {
              bookSearchId = reference;
              if (isCurrent()) {
                _agentStreamPresentation.value = _agentStreamPresentation.value
                    .copyWith(bookSearchId: reference);
              }
            }
            if (!_isCurrentRequest(generation, conversationId)) {
              final custom = chunk.custom ?? chunk.raw.modelChunk?.custom;
              final events = custom?['agent_process'];
              if (events is List) {
                final merged = mergeChatProcessDetails([
                  ...backgroundProcessDetails,
                  ...events.whereType<Map>().map(
                    (event) => Map<String, Object?>.from(event),
                  ),
                ]);
                backgroundProcessDetails
                  ..clear()
                  ..addAll(merged);
              }
              final rawSources = custom?['web_sources'];
              if (custom?['material_evidence'] case final List refs) {
                backgroundMaterials = AgentMaterialEvidence.fromPayload(refs);
              }
              if (rawSources is List) {
                backgroundSources = rawSources
                    .map(AiChatWebSource.fromJson)
                    .where((source) => source.url.startsWith('http'))
                    .toList(growable: false);
              }
              continue;
            }
            var surfaceOffset = _streamingReplyBuffer.length;
            _handleAgentChunk(
              chunk,
              generation: generation,
              conversationId: conversationId,
            );
            // The remote Agent sends status artifacts before the resumed
            // model call starts. They are not an acknowledgement that the
            // user's interrupt response was consumed. Confirm on the first
            // real model part (including a follow-up interrupt), or after the
            // turn response resolves below.
            if (pendingQuestionSubmission != null &&
                chunk.raw.modelChunk?.content.isNotEmpty == true) {
              await markQuestionSubmissionAccepted();
            }
            if (artifactMetadata?['task_id'] == taskId) {
              final ready = _taskArtifacts(artifactMetadata?['artifacts']);
              _prefetchArtifactImages(ready);
              final photos = ready
                  .where(
                    (file) =>
                        file['media_type']?.toString().startsWith('image/') ==
                        true,
                  )
                  .toList();
              if (photos.isNotEmpty && isCurrent()) {
                final process = _agentStreamPresentation.value;
                _agentStreamPresentation.value = process.copyWith(
                  images: _placeImages(
                    _distinctTaskArtifacts([...photos, ...process.images]),
                    process.imageOffset ?? _streamingReplyBuffer.length,
                  ),
                  imagePending: false,
                );
                _imageGenerationInProgress.value = false;
              }
            }
            final cards = <(int, Map<String, dynamic>)>[];
            for (final part
                in chunk.raw.modelChunk?.content ?? const <genkit.Part>[]) {
              surfaceOffset += part.text?.length ?? 0;
              for (final envelope in a2uiMessagesFrom([part])) {
                cards.add((surfaceOffset, envelope));
              }
            }
            for (final (offset, message) in cards) {
              try {
                surfaceProcessor.processMessages([message]);
              } on Object {
                // An invalid surface must not discard streamed prose or stop
                // later valid A2UI messages in the same turn.
                continue;
              }
              hasInteractiveA2ui =
                  hasInteractiveA2ui ||
                  a2uiEnvelopeHasInteractiveComponent(message);
              final surfaceIds = surfaceProcessor.model.allSurfaces
                  .map((surface) => surface.id)
                  .toList(growable: false);
              resultOffsets.removeWhere((id, _) => !surfaceIds.contains(id));
              for (final id in surfaceIds) {
                resultOffsets.putIfAbsent(id, () => offset);
              }
              if ((hasInteractiveA2ui || surfaceIds.isEmpty) &&
                  identical(
                    _agentClarification.value?.processor,
                    surfaceProcessor,
                  ) &&
                  _agentClarification.value?.questionPanel != true) {
                // An older generated form can arrive over several envelopes.
                // Wait until it can be shown at the bottom as a single panel.
                _agentClarification.value = null;
              } else if (surfaceIds.isNotEmpty && !hasInteractiveA2ui) {
                _agentClarification.value = _AgentClarification(
                  processor: surfaceProcessor,
                  surfaceIds: surfaceIds,
                  conversationId: conversationId,
                  messageId: question.id,
                  generation: generation,
                  resultOffsets: Map.unmodifiable(resultOffsets),
                );
              }
            }
            final custom = chunk.custom;
            final rawSources =
                custom?['web_sources'] ??
                chunk.raw.modelChunk?.custom?['web_sources'];
            if (rawSources is List) {
              _agentWebSources = AiChatWebSource.snapshot(
                _agentWebSources,
                rawSources,
              );
            }
            final events = custom == null ? null : custom['agent_process'];
            if (events is List) {
              final imageSteps = events
                  .whereType<Map>()
                  .where((event) => event['tool'] == 'generate_image')
                  .toList();
              if (imageSteps.isNotEmpty) {
                _imageGenerationInProgress.value = imageSteps.any(
                  (event) => event['status'] == 'running',
                );
              }
            }
          }
          response = await turn.response;
          if (response.state?['task_id'] == taskId) {
            await receiveQuestions(response.state?['inline_questions']);
          }
          if (pendingQuestionSubmission != null &&
              const {
                genkit_client.AgentFinishReason.aborted,
                genkit_client.AgentFinishReason.blocked,
              }.contains(response.finishReason)) {
            throw const AiException('回答未送达，请继续任务后重试提交');
          }
          await markQuestionSubmissionAccepted();
          final reference = response.state?['book_search_reference'];
          if (reference is String) bookSearchId = reference;
          final responseSources = response.state?['web_sources'];
          final responseMaterials = response.state?['material_evidence'];
          final settledRows = response.state?['agent_process'];
          final receipts = response.state?['task_id'] == taskId
              ? (response.state?['steering_receipts'])
              : null;
          if (settledRows is List || receipts is List) {
            final target = isCurrent()
                ? _agentProcessDetails
                : backgroundProcessDetails;
            final merged = mergeChatProcessDetails([
              ...target,
              ..._followUpReceipts(
                receipts,
                taskId: taskId,
                offset: settledText().length,
                current: isCurrent(),
              ),
              if (settledRows is List)
                ...settledRows.whereType<Map>().map(
                  (row) => Map<String, Object?>.from(row),
                ),
            ]);
            target
              ..clear()
              ..addAll(merged);
          }
          if (isCurrent()) {
            final elapsed = response.state?['process_elapsed_ms'];
            if (elapsed is int) {
              _agentReasoningStopwatch?.stop();
              _agentReasoningStopwatch = null;
            }
            _agentStreamPresentation.value = _agentStreamPresentation.value
                .copyWith(
                  materialEvidence: responseMaterials is List
                      ? AgentMaterialEvidence.fromPayload(responseMaterials)
                      : null,
                  webSources: responseSources is List
                      ? AiChatWebSource.snapshot(
                          _agentWebSources,
                          responseSources,
                        )
                      : null,
                  durationMs: elapsed is int ? elapsed : null,
                  details: List.of(_agentProcessDetails),
                  events: List.of(_agentProcessDetails),
                );
          }
          if (!_isCurrentRequest(generation, conversationId)) {
            // Stop confirmation and the selected conversation's watcher own
            // this result. A late frame cannot write over a newer attempt.
            if (cloud.emailSessionRevision.value != accountRevision ||
                _stoppingTaskIds.contains(taskId) ||
                _pendingPauses.containsKey(question.id) ||
                (_conversation?.id == conversationId &&
                    _conversation?.latestUserMessage?.id == question.id)) {
              return null;
            }
            final resultCards = agentResultCardsFromParts(
              response.message?.content,
            );
            final backgroundTask = await CapabilityCloudSync.instance
                .getTask(taskId)
                .catchError((Object _) => <String, dynamic>{});
            final createdSkill =
                cloud.emailSessionRevision.value == accountRevision
                ? CreatedSkillReceipt.fromPayload(
                    backgroundTask[CreatedSkillReceipt.field],
                    taskId: taskId,
                  )
                : null;
            final backgroundText =
                createdSkill?.messageText ??
                mergeChatAssistantContinuation(
                  previousText,
                  _joinQuestionReply(questionPreamble, settledText()),
                ).trimRight();
            final readingEvidence = ReadingCompanionEvidence.fromPayload(
              response.state?['reading_evidence'] ??
                  backgroundTask['reading_evidence'],
            );
            if (cloud.emailSessionRevision.value == accountRevision &&
                (backgroundText.isNotEmpty ||
                    bookSearchId != null ||
                    resultCards.isNotEmpty ||
                    readingEvidence.any((source) => source.showsAsA2ui)) &&
                response.interrupts.isEmpty &&
                const {
                  'succeeded',
                  'completed',
                  'partially_completed',
                }.contains(backgroundTask['status'])) {
              final stored = await _historyService.get(conversationId);
              final storedQuestion = stored?.nodeById(question.id);
              if (stored != null && storedQuestion?.agentTaskId == taskId) {
                final snapshotId = response.snapshotId ?? chat.snapshotId;
                final alreadySaved = stored.nodes
                    .where(
                      (node) =>
                          !node.isUser &&
                          node.parentMessageId == question.id &&
                          !node.isIncomplete &&
                          snapshotId != null &&
                          node.agentSnapshotId == snapshotId,
                    )
                    .firstOrNull;
                final incomplete = stored.nodeById(previousAnswer?.id ?? '');
                final continuing =
                    incomplete?.isIncomplete == true &&
                    incomplete?.parentMessageId == question.id;
                final finalBackgroundSources = responseSources is List
                    ? responseSources
                          .map(AiChatWebSource.fromJson)
                          .where((source) => source.url.startsWith('http'))
                          .toList(growable: false)
                    : backgroundSources;
                final answer =
                    alreadySaved?.copyWith(
                      agentResultCards: alreadySaved.agentResultCards.isEmpty
                          ? resultCards
                          : alreadySaved.agentResultCards,
                    ) ??
                    AiConversationMessage(
                      id: continuing ? incomplete?.id : null,
                      text: backgroundText,
                      isUser: false,
                      createdAt: continuing
                          ? incomplete!.createdAt
                          : DateTime.now(),
                      parentMessageId: question.id,
                      workId: storedQuestion?.workId,
                      problemAttemptStageId:
                          storedQuestion?.problemAttemptStageId,
                      agentSessionId: response.sessionId ?? chat.sessionId,
                      agentSnapshotId: snapshotId,
                      agentProcessSummary: '已完成',
                      agentProcessDetails: settleChatProcessDetails(
                        backgroundProcessDetails,
                        status: 'completed',
                      ),
                      agentProcessDurationMs:
                          response.state?['process_elapsed_ms'] as int? ??
                          DateTime.now()
                              .difference(backgroundStartedAt)
                              .inMilliseconds,
                      agentProcessStatus: 'completed',
                      agentWebSources: finalBackgroundSources,
                      materialEvidence: responseMaterials is List
                          ? AgentMaterialEvidence.fromPayload(responseMaterials)
                          : backgroundMaterials,
                      readingEvidence: readingEvidence,
                      agentResultCards: continuing
                          ? _resultCardsForContinuedReply(
                              incomplete!,
                              backgroundText,
                              resultCards,
                            )
                          : resultCards,
                      bookSearchId: bookSearchId,
                      capabilityMetadata: createdSkill?.toMessageMetadata(),
                      agentClarification:
                          _savedQuestionPresentation(storedQuestion, taskId) ??
                          incomplete?.agentClarification,
                    );
                final completed = alreadySaved != null || continuing
                    ? stored
                    : stored.appendAnswerVersion(question.id, answer);
                final finalized = completed.copyWith(
                  nodes: [
                    for (final node in completed.nodes)
                      if (node.id == question.id)
                        node.copyWith(
                          clearAgentTaskId: true,
                          agentTaskPending: false,
                        )
                      else if ((continuing || alreadySaved != null) &&
                          node.id == answer.id)
                        answer
                      else
                        node,
                  ],
                  updatedAt: DateTime.now(),
                );
                await _historyService.saveTransactional(finalized);
                if (createdSkill != null) {
                  unawaited(_refreshCreatedSkills());
                }
                if (const {
                  'succeeded',
                  'completed',
                }.contains(backgroundTask['status'])) {
                  unawaited(_sidebarStatus.recordCompleted(finalized, answer));
                }
              }
            }
            _releaseCapabilityTaskLease(taskId);
            return null;
          }
          if (responseSources is List) {
            _agentWebSources = AiChatWebSource.snapshot(
              _agentWebSources,
              responseSources,
            );
          }
        } finally {
          if (_isCurrentRequest(generation, conversationId)) {
            _abortActiveAgentTurn = null;
          }
        }
        if (response.interrupts.isEmpty && hasInteractiveA2ui) {
          hasInteractiveA2ui = false;
          final next = await submitSurfaceAction(surfaceTurnMetadata);
          if (next == null) return null;
          turn = next;
          continue;
        }
        if (response.interrupts.isEmpty) break;

        final interrupt = response.interrupts.first;
        final input = response.toolRequests
            .firstWhere(
              (part) =>
                  part.toolRequest.name == interrupt.name &&
                  part.toolRequest.ref == interrupt.ref &&
                  part.metadata?['interrupt'] != null,
            )
            .metadata?['interrupt'];
        if (input is! Map) {
          throw const AiException('服务端返回了暂不支持的工具权限请求');
        }
        if (input['type'] == 'file_lookup' &&
            notesScope != null &&
            (interrupt.name == 'list_task_files' &&
                    const {'device', 'library'}.contains(input['action']) ||
                interrupt.name == 'read_task_material' &&
                    input['action'] == 'read')) {
          if (!mounted || !sameActionContext() || interrupt.ref == null) {
            return null;
          }
          // Resuming the existing snapshot must not resubmit text materials.
          // Only re-open the local directory if a tool actually requests it.
          if (fileLookup == null && resumeTaskId != null) {
            final local = labels
                .where(
                  (label) =>
                      const {'notebook', 'note'}.contains(label['source_kind']),
                )
                .toList();
            if (local.isNotEmpty) {
              try {
                references = await ComposerReferences.resolve(
                  await LearningSpaceStore.open(),
                  local,
                  sameActionContext,
                );
              } on FormatException {
                // A deleted or moved item must not block the rest of the turn.
                references = ComposerReferences.empty;
              }
            }
          }
          if (!sameActionContext()) return null;
          fileLookup ??= ConversationFileLookup(
            currentId: conversationId,
            notes: references.notes,
            taskId: taskId,
            history: _historyService,
            books: _bookLibrary,
            reading: _readingTaskMaterials,
            mime: _attachmentMime,
            authorization:
                authorization ??
                (await cloud.authenticatedHeaders())['Authorization']!,
            isCurrent: sameActionContext,
            pick: () => _chooseFilesForReply(sameActionContext),
          );
          if (!sameActionContext()) return null;
          _agentStreamPresentation.value = _agentStreamPresentation.value
              .copyWith(
                currentStep: switch (input['action']) {
                  'device' => '等待选择文件',
                  'read' => '正在读取文件',
                  _ => '正在查找文件',
                },
              );
          final result = await fileLookup.handle(input);
          if (!sameActionContext()) return null;
          turn = input['action'] == 'read'
              ? chat.resumeStream(restart: [interrupt.restart(result)])
              : chat.resumeStream(
                  respond: [interrupt.respond(jsonEncode(result))],
                );
          continue;
        }
        if (input['type'] == 'memory_device_operation' &&
            memoryTools.containsKey(interrupt.name)) {
          if (!mounted || !sameActionContext() || interrupt.ref == null) {
            return null;
          }
          _agentStreamPresentation.value = _agentStreamPresentation.value
              .copyWith(
                currentStep: interrupt.name == 'recall_memory'
                    ? '正在查阅记忆'
                    : '正在处理记忆',
              );
          final result = await runMemoryAction(
            context: context,
            channel: memoryChannel,
            cloud: cloud,
            name: interrupt.name,
            ref: interrupt.ref!,
            task: taskId,
            message: question.id,
            interrupt: input,
            active: sameActionContext,
          );
          if (!sameActionContext()) return null;
          turn = chat.resumeStream(respond: [interrupt.respond(result)]);
          continue;
        }
        if (input['type'] == 'note_device_operation' &&
            const {
              'manage_notes',
              'set_notebook_cover',
            }.contains(interrupt.name)) {
          final deviceAuthorization =
              authorization ??
              (await cloud.authenticatedHeaders())['Authorization']!;
          if (!mounted || !sameActionContext() || interrupt.ref == null) {
            return null;
          }
          _agentStreamPresentation.value = _agentStreamPresentation.value
              .copyWith(currentStep: '正在处理笔记操作');
          final result = await runConversationNoteAction(
            context: context,
            interrupt: input,
            cloud: cloud,
            authorization: deviceAuthorization,
            conversationId: conversationId,
            operationId: '$taskId/${interrupt.ref}',
            learningTaskId: learningTaskId,
            userText: question.isQuestionAnswer ? '' : currentTurnText,
            isCurrent: sameActionContext,
            chatAttachments: history
                .where((message) => message.isUser && !message.isDeletedMarker)
                .expand((message) => message.attachments)
                .where((attachment) => !attachment.isAnnotationExplanation),
          );
          if (!sameActionContext()) return null;
          turn = chat.resumeStream(respond: [interrupt.respond(result)]);
          continue;
        }
        if (input['type'] == 'capability_refresh') {
          if (!sameActionContext()) return null;
          if (!autoRefreshedInterrupts.add(interrupt.ref)) {
            throw const AiException('新能力未能加载，请继续任务重试');
          }
          _agentStreamPresentation.value = _agentStreamPresentation.value
              .copyWith(currentStep: '正在加载本次新增的能力');
          turn = chat.resumeStream(
            restart: [
              interrupt.restart({'refresh': true}),
            ],
          );
          continue;
        }
        if (input['type'] == 'capability_approval') {
          if (!mounted || !sameActionContext()) return null;
          final approvalHash = input['approval_hash'];
          if (approvalHash is! String || approvalHash.isEmpty) {
            throw const AiException('能力确认请求缺少身份信息，请重试当前任务');
          }
          _agentStreamPresentation.value = _agentStreamPresentation.value
              .copyWith(currentStep: '等待你确认能力操作');
          final approved = await showAgentCapabilityApproval(
            context,
            Map<String, dynamic>.from(input),
          );
          if (!sameActionContext()) return null;
          turn = chat.resumeStream(
            restart: [
              interrupt.restart({
                'approved': approved == true,
                'approval_hash': approvalHash,
              }),
            ],
          );
          continue;
        }
        if (input['type'] == 'capability_mcp_setup') {
          if (!mounted || !sameActionContext()) return null;
          final connection = input['connection'];
          if (connection is! Map) {
            throw const AiException('连接设置请求内容无效，请重试当前任务');
          }
          _agentStreamPresentation.value = _agentStreamPresentation.value
              .copyWith(currentStep: '等待连接设置完成');
          final ready = await showAgentCapabilityMcpSetup(
            context,
            Map<String, dynamic>.from(connection),
            cloud: cloud,
            stillActive: sameActionContext,
          );
          if (!sameActionContext()) return null;
          turn = chat.resumeStream(
            restart: [
              interrupt.restart(
                ready == null
                    ? {'setup_cancelled': true}
                    : {'refresh': true, 'connection_id': ready.id},
              ),
            ],
          );
          continue;
        }
        if (input['type'] == 'user_questions') {
          final questions = (input['questions'] as List? ?? const [])
              .whereType<Map>()
              .map((item) => Map<String, Object?>.from(item))
              .where(
                (item) =>
                    item['id']?.toString().trim().isNotEmpty == true &&
                    item['question']?.toString().trim().isNotEmpty == true,
              )
              .take(3)
              .toList(growable: false);
          if (questions.isEmpty) {
            throw const AiException('服务端提问内容无效，请重试当前任务');
          }
          final saved = _conversation
              ?.nodeById(question.id)
              ?.agentClarification;
          final savedForQuestion =
              saved?['task_id'] == taskId &&
              (saved?['interrupt_ref'] == null
                  ? jsonEncode(saved?['questions']) == jsonEncode(questions)
                  : saved?['interrupt_ref'] == interrupt.ref) &&
              const {
                'paused',
                'waiting_for_user',
                'submitting',
              }.contains(saved?['status']);
          final draft = savedForQuestion && saved?['draft'] is Map
              ? Map<String, Object?>.from(saved!['draft'] as Map)
              : <String, Object?>{};
          final currentIndex = savedForQuestion
              ? (saved?['current_index'] as num? ?? 0).toInt()
              : 0;
          final turnPreamble = visibleChatAssistantText(response.text).trim();
          questionPreamble = _joinQuestionReply(
            _joinQuestionReply(previousText, questionPreamble),
            turnPreamble,
          );
          _streamingReplyBuffer
            ..clear()
            ..write(questionPreamble == previousText ? '' : questionPreamble);
          _flushStreamingReply(generation, conversationId);
          final questionAction = Completer<Map<String, Object?>?>();
          _agentQuestionActionCompleter = questionAction;
          _abortActiveAgentTurn = () {
            if (!questionAction.isCompleted) {
              questionAction.complete(null);
            }
          };
          final surfaceId = _createAgentQuestionSurface(
            processor: surfaceProcessor,
            taskId: taskId,
            questions: questions,
            draft: draft,
            currentIndex: currentIndex,
            paused: false,
          );
          _agentStreamPresentation.value = _agentStreamPresentation.value
              .copyWith(
                currentStep: '等你回答',
                processStatus: 'waiting',
                phase: 'user_questions',
              );
          _agentClarification.value = _AgentClarification(
            processor: surfaceProcessor,
            surfaceIds: [surfaceId],
            conversationId: conversationId,
            messageId: question.id,
            generation: generation,
            status: '请补充信息',
            taskId: taskId,
            questions: questions,
            draft: draft,
            currentIndex: currentIndex,
            questionPanel: true,
            interruptRef: interrupt.ref,
          );
          _lockAgentQuestionLayout();
          await _persistAgentQuestionState(
            conversationId: conversationId,
            messageId: question.id,
            taskId: taskId,
            questions: questions,
            draft: draft,
            currentIndex: currentIndex,
            status: 'waiting_for_user',
            interruptRef: interrupt.ref,
            presentationPrefix: questionPreamble,
          );
          if (!isCurrent()) return null;
          final result = await questionAction.future;
          if (identical(_agentQuestionActionCompleter, questionAction)) {
            _agentQuestionActionCompleter = null;
          }
          if (!_isCurrentRequest(generation, conversationId) ||
              result == null) {
            return null;
          }
          final action = result['action']?.toString();
          if (action == 'pause') {
            final partial = _streamingReplyBuffer.toString().trimRight();
            final previous = _conversation?.nodeById(
              _pendingContinuationMessageId ?? '',
            );
            if (previous != null && previous.isIncomplete) {
              await _updateIncompleteReply(
                previous.id,
                mergeChatAssistantContinuation(previous.text, partial),
                agentTaskId: taskId,
                isIncomplete: true,
                agentSessionId: response.sessionId ?? chat.sessionId,
                agentSnapshotId: response.snapshotId ?? chat.snapshotId,
                agentProcessSummary: '任务已暂停',
                agentProcessStatus: 'stopped',
                agentWebSources: _agentWebSources,
              );
            } else {
              await _appendAssistantReply(
                partial,
                parentMessageId: question.id,
                agentTaskId: taskId,
                isIncomplete: true,
                agentSessionId: response.sessionId ?? chat.sessionId,
                agentSnapshotId: response.snapshotId ?? chat.snapshotId,
                agentProcessSummary: '任务已暂停',
                agentProcessStatus: 'stopped',
                agentWebSources: _agentWebSources,
              );
            }
            _releaseCapabilityTaskLease(taskId);
            final pausedQuestion = _conversation?.nodeById(question.id);
            if (_isCurrentRequest(generation, conversationId) &&
                pausedQuestion != null) {
              _showPausedAgentQuestion(conversationId, pausedQuestion);
            }
            return null;
          }
          if (action != 'submit') {
            _releaseCapabilityTaskLease(taskId);
            return null;
          }
          final answers = result['answers'] is Map
              ? Map<String, Object?>.from(result['answers'] as Map)
              : <String, Object?>{};
          _agentStreamPresentation.value = _agentStreamPresentation.value
              .copyWith(
                currentStep: '正在继续',
                processStatus: 'thinking',
                phase: 'thinking',
              );
          pendingQuestionSubmission = {
            'questions': questions,
            'draft': answers,
            'current_index': result['current_index'] as int? ?? currentIndex,
            'interrupt_ref': interrupt.ref,
            'presentation_prefix': questionPreamble,
          };
          if (questionPreamble.isNotEmpty) _streamingReplyBuffer.write('\n\n');
          turn = chat.resumeStream(
            respond: [
              interrupt.respond({'answers': answers}),
            ],
          );
          continue;
        }
        if (input['type'] == 'mcp_tool_approval') {
          final connectionName =
              input['connection_name']?.toString().trim().isNotEmpty == true
              ? input['connection_name'].toString().trim()
              : 'MCP 连接器';
          final toolName = input['tool_name']?.toString().trim() ?? '';
          final description = input['description']?.toString().trim() ?? '';
          final arguments = input['arguments'];
          _agentStreamPresentation.value = _agentStreamPresentation.value
              .copyWith(currentStep: '等待你确认 MCP 工具调用');
          final allow = await _confirmAgentMcpTool(
            connectionName: connectionName,
            toolName: toolName,
            description: description,
            arguments: arguments,
          );
          if (!_isCurrentRequest(generation, conversationId)) return null;
          // Both decisions must run the server's exact-action handler so a
          // denial is persisted and cannot trigger another confirmation.
          turn = chat.resumeStream(
            restart: [
              interrupt.restart({
                'approved': allow,
                'approval_hash': input['approval_hash'],
              }),
            ],
          );
          continue;
        }
        if (input['type'] != 'network_permission' &&
            input['type'] != 'dependency_install_permission') {
          throw const AiException('服务端返回了暂不支持的工具权限请求');
        }
        final domains = (input['domains'] as List? ?? const [])
            .map((value) => value.toString())
            .where((value) => value.isNotEmpty)
            .toList(growable: false);
        final purpose = input['purpose']?.toString() ?? '脚本需要访问这些域名';
        final dependencyInstall =
            input['type'] == 'dependency_install_permission';
        _agentStreamPresentation.value = _agentStreamPresentation.value
            .copyWith(
              currentStep: dependencyInstall ? '等待依赖安装确认' : '等待你确认联网权限',
            );
        final allow = await _confirmAgentNetworkAccess(
          purpose,
          domains,
          details: dependencyInstall
              ? {'dependencies': input['dependencies'], 'scope': '仅当前任务'}
              : input['details'],
          dependencyInstall: dependencyInstall,
        );
        if (!_isCurrentRequest(generation, conversationId)) return null;
        turn = chat.resumeStream(
          restart: [
            interrupt.restart({
              'approved': allow,
              'domains': domains,
              'approval_hash': input['approval_hash'],
            }),
          ],
        );
      }

      if (hasAnnotationBatch &&
          const {
            genkit_client.AgentFinishReason.aborted,
            genkit_client.AgentFinishReason.failed,
            genkit_client.AgentFinishReason.blocked,
          }.contains(response.finishReason)) {
        throw const AiException('本轮解释图未完成，已保留整批注释，请重试');
      }
      if (response.finishReason == genkit_client.AgentFinishReason.aborted ||
          response.finishReason == genkit_client.AgentFinishReason.failed ||
          const {
            'paused',
            'pausing',
            'cancelled',
            'failed',
          }.contains(turnTaskStatus)) {
        if (!sameActionContext()) return null;
        final partial = _streamingReplyBuffer.toString();
        final delivered = settledText();
        _releaseCapabilityTaskLease(taskId);
        await _finishStoppedReply(
          delivered.startsWith(partial) ? delivered : partial,
          conversationId: conversationId,
          parentMessageId: question.id,
          continuationMessageId: _pendingContinuationMessageId,
          stoppedGeneration: generation,
          processStatus: 'checking',
        );
        if (sameActionContext()) _recheckTask(taskId);
        return null;
      }
      if (response.state?['learning_notes_task_id'] == taskId) {
        await notesService.accept(
          response.state?['learning_notes'],
          conversationId: conversationId,
          messageId: question.id,
          expectedScope: notesScope,
        );
      }
      notesService.finishWithoutUpdates(conversationId);
      final createdSkill =
          CreatedSkillReceipt.fromTaskArtifactMetadata(
            response.artifacts.map((artifact) => artifact.metadata),
            taskId: taskId,
          ) ??
          CreatedSkillReceipt.fromPayload(
            response.state?[CreatedSkillReceipt.field],
            taskId: taskId,
          ) ??
          CreatedSkillReceipt.fromPayload(
            recovery?[CreatedSkillReceipt.field],
            taskId: taskId,
          );
      final resultCards = agentResultCardsFromParts(response.message?.content);
      final finalText =
          createdSkill?.messageText ??
          (questionPreamble.isEmpty
              ? settledText().trimRight()
              : _joinQuestionReply(questionPreamble, settledText()));
      if (finalText.isNotEmpty) {
        _streamingReplyBuffer
          ..clear()
          ..write(finalText);
      }
      if (_agentClarification.value != null) {
        final clarification = _agentClarification.value!;
        _agentClarification.value = _AgentClarification(
          processor: clarification.processor,
          surfaceIds: clarification.surfaceIds,
          conversationId: conversationId,
          messageId: question.id,
          generation: generation,
          status: '已完成',
          answerSummary: clarification.answerSummary,
          resultOffsets: {
            ...clarification.resultOffsets,
            for (final card in resultCards)
              card.surfaceId: max(0, finalText.length - card.textAfter),
          },
        );
        keepSurface = true;
      }
      var reply = _streamingReplyBuffer.toString().trimRight();
      if (reply.isEmpty && keepSurface && resultCards.isEmpty) {
        // A valid UI-only response still needs a persisted assistant row so
        // the completed surface has a stable parent in the conversation.
        reply = '已生成交互界面。';
      }
      final readingEvidence = ReadingCompanionEvidence.fromPayload(
        response.state?['reading_evidence'],
      );

      final reportedArtifacts = <Map<String, Object?>>[];
      for (final artifact in response.artifacts) {
        final metadata = artifact.metadata;
        if (metadata?['task_id'] == taskId && metadata?['artifacts'] is List) {
          reportedArtifacts.addAll(_taskArtifacts(metadata!['artifacts']));
        }
      }
      final media = _agentStreamPresentation.value;
      final artifacts = _placeImages(
        _distinctTaskArtifacts([...reportedArtifacts, ...media.images]),
        media.imageOffset ?? response.state?['image_offset'] as int?,
      );
      if (reply.trim().isEmpty &&
          artifacts.isEmpty &&
          bookSearchId == null &&
          resultCards.isEmpty &&
          !readingEvidence.any((source) => source.showsAsA2ui)) {
        throw const AiException('AI没有返回可用内容，请重试');
      }
      _prefetchArtifactImages(artifacts);
      final processStatus = switch (turnTaskStatus) {
        'waiting_for_user' ||
        'awaiting_network_permission' ||
        'blocked' ||
        'failed' => turnTaskStatus!,
        _ => 'completed',
      };
      final processSummary = switch (processStatus) {
        'waiting_for_user' => '需要处理',
        'awaiting_network_permission' => '需要授权',
        'blocked' => '需要处理',
        'failed' => '生成未完成',
        _ => _agentProcessSummary(),
      };
      final durationMs = _finishAgentReasoningClock();
      _agentStreamPresentation.value = _agentStreamPresentation.value.copyWith(
        currentStep: processStatus == 'completed' ? '已完成' : processSummary,
        completed: true,
        processStatus: processStatus,
        durationMs: durationMs,
      );
      _flushStreamingReply(generation, conversationId);
      _releaseCapabilityTaskLease(taskId);
      return (
        taskId: taskId,
        reply: reply,
        artifacts: artifacts,
        skillDocument: null,
        skillFiles: null,
        createdSkill: createdSkill,
        agentSessionId: response.sessionId ?? chat.sessionId,
        agentSnapshotId: response.snapshotId ?? chat.snapshotId,
        processSummary: processSummary,
        processStatus: processStatus,
        webSources: List<AiChatWebSource>.unmodifiable(_agentWebSources),
        readingEvidence: readingEvidence,
        resultCards: resultCards,
        bookSearchId: bookSearchId,
      );
    } catch (error) {
      final failedQuestionSubmission = pendingQuestionSubmission;
      if (failedQuestionSubmission != null) {
        try {
          await _persistAgentQuestionState(
            conversationId: conversationId,
            messageId: question.id,
            taskId: taskId,
            questions: (failedQuestionSubmission['questions'] as List)
                .whereType<Map>()
                .map((item) => Map<String, Object?>.from(item))
                .toList(growable: false),
            draft: Map<String, Object?>.from(
              failedQuestionSubmission['draft'] as Map,
            ),
            currentIndex: failedQuestionSubmission['current_index'] as int,
            status: 'paused',
            interruptRef: failedQuestionSubmission['interrupt_ref'] as String?,
          );
        } on Object {
          // The persisted `submitting` draft is still sufficient to restore it.
        }
      }
      if (_isCurrentRequest(generation, conversationId)) {
        _abortActiveAgentTurn = null;
      }
      if (isCurrent() && failedQuestionSubmission == null) {
        _recheckTask(taskId);
      }
      throw _AgentTaskFailure(
        '任务未完成',
        isImageGeneration: isImageGeneration,
        details: _safeAgentTaskDetails(error),
        restoreQuestionSubmission: failedQuestionSubmission != null,
      );
    } finally {
      if (_isCurrentRequest(generation, conversationId)) {
        _abortActiveAgentTurn = null;
      }
      notesService.finishWithoutUpdates(conversationId);
      if (_activeRemoteAgentTaskId == taskId &&
          _isCurrentRequest(generation, conversationId)) {
        _activeRemoteAgentTaskId = null;
        _activeRemoteAgentConversationId = null;
        if (mounted) setState(() {});
      }
      actionSubscription.unsubscribe();
      if (!keepSurface) {
        _disposeAgentSurface(surfaceProcessor);
        if (mounted &&
            identical(_agentClarification.value?.processor, surfaceProcessor)) {
          _agentClarification.value = null;
          _unlockAgentQuestionLayout();
        }
      }
    }
  }

  genkit.Message _messageForAgent(
    Map<String, Object?> message, {
    Map<String, dynamic>? metadata,
  }) {
    final role = switch (message['role']?.toString()) {
      'system' => genkit.Role.system,
      'assistant' => genkit.Role.model,
      _ => genkit.Role.user,
    };
    final content = <genkit.Part>[];
    final rawContent = message['content'];
    if (rawContent is String && rawContent.isNotEmpty) {
      content.add(genkit.TextPart(text: rawContent));
    } else if (rawContent is List) {
      for (final rawPart in rawContent.whereType<Map>()) {
        final part = Map<String, Object?>.from(rawPart);
        if (part['type'] == 'text' && part['text'] is String) {
          content.add(genkit.TextPart(text: part['text']! as String));
        } else if (part['type'] == 'image_url') {
          final rawImage = part['image_url'];
          final url = rawImage is Map
              ? rawImage['url']?.toString()
              : rawImage?.toString();
          if (url != null && url.isNotEmpty) {
            content.add(
              genkit.MediaPart(
                media: genkit.Media(
                  contentType: _agentImageContentType(url),
                  url: url,
                ),
              ),
            );
          }
        }
      }
    }
    return genkit.Message(role: role, content: content, metadata: metadata);
  }

  String _agentImageContentType(String url) {
    final dataType = RegExp(r'^data:([^;,]+)').firstMatch(url)?.group(1);
    if (dataType != null) return dataType;
    final path = Uri.tryParse(url)?.path.toLowerCase() ?? '';
    if (path.endsWith('.png')) return 'image/png';
    if (path.endsWith('.webp')) return 'image/webp';
    if (path.endsWith('.gif')) return 'image/gif';
    return 'image/jpeg';
  }

  // Legacy task execution remains available for persisted-task recovery only.
  // ignore: unused_element
  Future<
    ({
      String taskId,
      String reply,
      List<Map<String, Object?>> artifacts,
      String? skillDocument,
      Map<String, String>? skillFiles,
    })?
  >
  // ignore: unused_element
  _runLegacyAgentTaskReply({
    required int generation,
    required String conversationId,
    required AiConversationMessage question,
    required List<AiConversationMessage> history,
    required List<Map<String, Object?>> aiMessages,
    required String modelId,
    required String reasoningLevel,
  }) async {
    final materials = await _agentTaskMaterials(history);
    final taskMessages = aiMessages;
    final capability = await _agentTaskCapability(question);
    final isImageGeneration =
        capability?['type'] == 'action' && capability?['id'] == 'create-image';
    if (!_isCurrentRequest(generation, conversationId)) return null;

    final taskId = CapabilityCloudSync.newTaskId();
    await _persistCapabilityTaskId(conversationId, question.id, taskId);
    if (!_isCurrentRequest(generation, conversationId)) {
      await _clearCapabilityTaskId(conversationId, question.id, taskId);
      return null;
    }
    Map<String, dynamic> task;
    _pendingCapabilityTaskCreationIds.add(taskId);
    try {
      task = await CapabilityCloudSync.instance.createAgentTask(
        taskId: taskId,
        messages: taskMessages,
        modelId: modelId,
        reasoningLevel: reasoningLevel,
        capability: capability,
        materials: materials,
      );
    } on Object catch (error) {
      await _clearCapabilityTaskId(conversationId, question.id, taskId);
      throw _AgentTaskFailure(
        '任务未完成',
        isImageGeneration: isImageGeneration,
        details: _safeAgentTaskDetails(error),
      );
    } finally {
      _pendingCapabilityTaskCreationIds.remove(taskId);
    }
    if (_cancelCapabilityTaskAfterCreateIds.remove(taskId)) {
      await _cancelStoppedCapabilityTask(taskId);
      await _clearCapabilityTaskId(conversationId, question.id, taskId);
      return null;
    }
    if (task['task_id']?.toString() != taskId) {
      await _clearCapabilityTaskId(conversationId, question.id, taskId);
      throw const AiException('云端返回的任务编号与本地记录不一致');
    }
    if (!_isCurrentRequest(generation, conversationId)) return null;
    _activeCapabilityTaskId = taskId;
    _leaseCapabilityTask(taskId);

    var terminalFailure = false;
    var cancelled = false;
    String? completedText;
    String? completedSkillDocument;
    Map<String, String>? completedSkillFiles;
    List<Map<String, Object?>> artifacts = const [];
    try {
      await for (final event in CapabilityCloudSync.instance.watchTask(
        taskId,
        imageGeneration: isImageGeneration,
      )) {
        if (!_isCurrentRequest(generation, conversationId)) return null;
        switch (event['type']) {
          case 'assistant_delta':
            _streamingReplyBuffer.write(event['text']?.toString() ?? '');
            _scheduleStreamingReplyUpdate(generation, conversationId);
            break;
          case 'image_generation_started':
            _imageGenerationInProgress.value = true;
            break;
          case 'network_permission_required':
            final domains = (event['domains'] as List? ?? const [])
                .map((value) => value.toString())
                .toList(growable: false);
            final allow = await _confirmAgentNetworkAccess(
              event['purpose']?.toString() ?? '脚本需要访问这些域名',
              domains,
              details: event['details'],
            );
            if (!_isCurrentRequest(generation, conversationId)) return null;
            if (allow) {
              await CapabilityCloudSync.instance.authorizeTaskDomains(
                taskId,
                domains,
                approvalHash: event['approval_hash'].toString(),
              );
            } else {
              final status = await CapabilityCloudSync.instance.cancelTask(
                taskId,
              );
              terminalFailure = status == 'cancelled';
              throw const AiException('已取消这次联网执行');
            }
            break;
          case 'completed':
            completedText = event['text']?.toString();
            completedSkillDocument = event['draft']?.toString();
            completedSkillFiles = _taskSkillFiles(event['files']);
            artifacts = _taskArtifacts(event['artifacts']);
            _prefetchArtifactImages(artifacts);
            break;
          case 'artifacts_ready':
            artifacts = _taskArtifacts(event['artifacts']);
            _prefetchArtifactImages(artifacts);
            break;
          case 'status':
            if (event['status']?.toString() == 'cancelled') {
              cancelled = true;
              terminalFailure = true;
            }
            break;
          case 'connection':
            _agentStreamPresentation.value = _agentStreamPresentation.value
                .copyWith(currentStep: '连接中', processStatus: 'thinking');
            break;
          case 'error':
            terminalFailure = true;
            final errorCode = event['error_code']?.toString();
            throw _AgentTaskFailure(
              event['message']?.toString() ?? '服务端未提供任务失败原因。',
              isImageGeneration:
                  isImageGeneration ||
                  errorCode?.startsWith('ark_') == true ||
                  errorCode?.startsWith('image_generation_') == true,
              errorCode: errorCode,
              details: event['details']?.toString(),
            );
        }
      }

      if (!_isCurrentRequest(generation, conversationId)) return null;
      if (cancelled) {
        await _clearCapabilityTaskId(conversationId, question.id, taskId);
        return null;
      }
      if (completedText != null) {
        _streamingReplyBuffer
          ..clear()
          ..write(completedText);
      }
      final reply = _streamingReplyBuffer.toString().trimRight();
      if (reply.trim().isEmpty) {
        terminalFailure = true;
        throw const AiException('AI没有返回可用内容，请重试');
      }
      _flushStreamingReply(generation, conversationId);
      return (
        taskId: taskId,
        reply: reply,
        artifacts: artifacts,
        skillDocument: completedSkillDocument,
        skillFiles: completedSkillFiles,
      );
    } on _AgentTaskFailure {
      if (terminalFailure) {
        await _clearCapabilityTaskId(conversationId, question.id, taskId);
      }
      rethrow;
    } on Object catch (error) {
      if (terminalFailure) {
        await _clearCapabilityTaskId(conversationId, question.id, taskId);
      }
      throw _AgentTaskFailure(
        '任务未完成',
        isImageGeneration: isImageGeneration,
        details: _safeAgentTaskDetails(error),
      );
    } finally {
      if (_activeCapabilityTaskId == taskId) _activeCapabilityTaskId = null;
      if (terminalFailure || cancelled || completedText != null) {
        _releaseCapabilityTaskLease(taskId);
      }
    }
  }

  Future<String?> _skillRevisionDraft(AiConversationMessage message) async {
    final metadata = message.capabilityMetadata;
    if (metadata?['type'] != 'action' || metadata?['id'] != 'revise-skill') {
      return null;
    }
    final targetId = metadata?['target_id']?.toString();
    if (targetId == null) return null;
    final store = CapabilityStore.instance;
    final owner = await CapabilityCloudSync.instance.signedInAccountId;
    final draft = await store.skillPreview(targetId, accountEmail: owner);
    if (draft != null) return draft.content;
    return (await store.findForOwner(targetId, owner))?.currentVersion?.content;
  }

  Future<void> _discardSkillPreview(CapabilityDraft draft) async {
    CapabilityStore.instance.discardSkillPreview(draft.id);
  }

  Future<void> _openSkillDraftReview(String draftId) async {
    final store = CapabilityStore.instance;
    final draft = await store.skillPreview(
      draftId,
      accountEmail: await CapabilityCloudSync.instance.signedInAccountId,
    );

    if (!mounted) return;
    if (draft == null) {
      _showReplyError('这份未保存内容已丢弃');
      return;
    }
    if (_composerExpanded) _setComposerExpanded(false);
    await showExtensionCreation(context, draft: draft);
  }

  Future<void> _refreshCreatedSkills() async {
    final cloud = CapabilityCloudSync.instance;
    cloud.invalidateMarketCache('capabilities');
    try {
      await cloud.refreshCapabilityRecords();
    } catch (_) {
      // The chat receipt is already durable. Retry when the label is used.
    }
  }

  Future<void> _useCreatedSkill(CreatedSkillReceipt receipt) async {
    final cloud = CapabilityCloudSync.instance;
    final session = cloud.emailSessionRevision.value;
    final conversationId = _conversation?.id;
    final editingId = _editingQuestion?.id;
    final companionOpen = _readingCompanionOpen;
    bool sameDraft() =>
        mounted &&
        cloud.emailSessionRevision.value == session &&
        _conversation?.id == conversationId &&
        _editingQuestion?.id == editingId &&
        _readingCompanionOpen == companionOpen;
    _dismissComposerFocus();
    try {
      cloud.invalidateMarketCache('capabilities');
      final records = await cloud.refreshCapabilityRecords();
      if (!sameDraft()) return;
      final skill = records
          .where((record) => record.id == receipt.id)
          .firstOrNull;
      final version = skill?.currentVersionId;
      if (skill == null ||
          skill.kind != CapabilityKind.skill ||
          skill.isDeleted ||
          skill.isRetired ||
          !skill.enabled ||
          version == null ||
          version.isEmpty) {
        _showReplyError('这个技能当前不可用，请到「我的技能」查看');
        return;
      }
      _activeSkillWorkflow = null;
      if (!_composerController.appendCapabilityExample({
        'type': 'skill',
        'id': skill.id,
        'name': skill.name,
        'display_name': skill.displayName,
        'description': skill.description,
        'version_id': version,
      }, receipt.promptExample)) {
        _showReplyError('输入框已选用太多技能，请先移除一项');
      }
    } catch (_) {
      if (sameDraft()) _showReplyError('暂时无法核对技能状态，请稍后重试');
    }
  }

  void _dismissSkillDraftReview() {
    final preview = _pendingSkillDraftReview;
    if (preview == null) return;
    CapabilityStore.instance.discardSkillPreview(preview.id);
    if (mounted) setState(() => _pendingSkillDraftReview = null);
    unawaited(
      _updateDraftMessageMetadata(preview.id, null).catchError((Object error) {
        if (mounted) _showReplyError('内容已丢弃，聊天标记清理失败：$error');
      }),
    );
  }

  Future<void> _deleteSkillDraft(CapabilityDraft draft) async {
    await _discardSkillPreview(draft);
    await _updateDraftMessageMetadata(draft.id, null);
    if (mounted && _pendingSkillDraftReview?.id == draft.id) {
      setState(() => _pendingSkillDraftReview = null);
    }
  }

  Future<void> _updateDraftMessageMetadata(
    String draftId,
    Map<String, Object?>? metadata,
  ) async {
    final records = await _historyService.list(allBooks: true);
    final current = _conversation;
    if (current != null) {
      final index = records.indexWhere((record) => record.id == current.id);
      if (index < 0) {
        records.add(current);
      } else {
        records[index] = current;
      }
    }
    AiConversationRecord? updatedCurrent;
    for (final listedRecord in records) {
      final record = _conversation?.id == listedRecord.id
          ? _conversation!
          : await _historyService.get(listedRecord.id) ?? listedRecord;
      var changed = false;
      final nodes = record.nodes
          .map((message) {
            final currentMetadata = message.capabilityMetadata;
            if (message.isUser ||
                currentMetadata?['type'] != 'draft' ||
                currentMetadata?['draft_id']?.toString() != draftId) {
              return message;
            }
            changed = true;
            return metadata == null
                ? message.copyWith(clearCapabilityMetadata: true)
                : message.copyWith(capabilityMetadata: metadata);
          })
          .toList(growable: false);
      if (!changed) continue;
      final updated = record.copyWith(nodes: nodes);
      await _historyService.saveTransactional(updated);
      if (current?.id == updated.id) updatedCurrent = updated;
    }
    if (mounted &&
        updatedCurrent != null &&
        _conversation?.id == updatedCurrent.id) {
      setState(() {
        _conversation = updatedCurrent;
        _messages
          ..clear()
          ..addAll(updatedCurrent!.messages);
      });
    }
  }

  Future<void> _reconcileDraftTags(String conversationId) async {
    final store = CapabilityStore.instance;
    final deletedIds = await store.deletedDraftIds();
    final drafts = await store.skillPreviews(
      accountEmail: await CapabilityCloudSync.instance.signedInAccountId,
    );
    final records = await _historyService.list(allBooks: true);
    final current = _conversation;
    if (current != null) {
      final index = records.indexWhere((record) => record.id == current.id);
      if (index < 0) {
        records.add(current);
      } else {
        records[index] = current;
      }
    }

    final candidateDrafts = <String, List<String>>{};
    final candidateMessages = <String, List<String>>{};
    for (final draft in drafts) {
      for (final record in records) {
        for (final answer in record.nodes) {
          if (answer.isUser ||
              answer.isDeletedMarker ||
              answer.isIncomplete ||
              answer.text.trim().isEmpty ||
              answer.parentMessageId == null ||
              draft.content.trim().isEmpty) {
            continue;
          }
          final existingMetadata = answer.capabilityMetadata;
          if (existingMetadata != null &&
              !(existingMetadata['type'] == 'draft' &&
                  existingMetadata['draft_id']?.toString() == draft.id)) {
            continue;
          }
          final question = record.nodeById(answer.parentMessageId!);
          if (question == null ||
              !question.isUser ||
              question.text != draft.userSuggestion) {
            continue;
          }
          final generatedContent = _extractSkillDocument(answer.text);
          if (generatedContent != draft.content &&
              !answer.text.contains(draft.content)) {
            continue;
          }
          final messageKey = '${record.id}\u0000${answer.id}';
          (candidateDrafts[draft.id] ??= []).add(messageKey);
          (candidateMessages[messageKey] ??= []).add(draft.id);
        }
      }
    }

    final uniqueLinks = <String, String>{};
    for (final entry in candidateDrafts.entries) {
      if (entry.value.length != 1) continue;
      final messageKey = entry.value.single;
      if (candidateMessages[messageKey]?.length == 1) {
        uniqueLinks[messageKey] = entry.key;
      }
    }

    AiConversationRecord? updatedCurrent;
    for (final listedRecord in records) {
      final record = _conversation?.id == listedRecord.id
          ? _conversation!
          : await _historyService.get(listedRecord.id) ?? listedRecord;
      var changed = false;
      final nodes = record.nodes
          .map((message) {
            final metadata = message.capabilityMetadata;
            final existingDraftId = metadata?['draft_id']?.toString();
            final shouldRemove =
                !message.isUser &&
                metadata?['type'] == 'draft' &&
                existingDraftId != null &&
                (deletedIds.contains(existingDraftId) ||
                    !drafts.any((draft) => draft.id == existingDraftId));
            if (shouldRemove) {
              changed = true;
              return message.copyWith(clearCapabilityMetadata: true);
            }
            final messageKey = '${record.id}\u0000${message.id}';
            final draftId = uniqueLinks[messageKey];
            if (message.isUser || draftId == null || metadata != null) {
              return message;
            }
            final draft = drafts.firstWhere((item) => item.id == draftId);
            changed = true;
            return message.copyWith(
              capabilityMetadata: {
                'type': 'draft',
                'draft_id': draft.id,
                'name': draft.name,
                'kind': draft.kind.name,
              },
            );
          })
          .toList(growable: false);
      if (!changed) continue;
      final updated = record.copyWith(nodes: nodes);
      await _historyService.saveTransactional(updated);
      if (updated.id == conversationId) updatedCurrent = updated;
    }
    final clearDeletedReview =
        _pendingSkillDraftReview != null &&
        deletedIds.contains(_pendingSkillDraftReview!.id);
    if (mounted &&
        ((updatedCurrent != null && _conversation?.id == conversationId) ||
            clearDeletedReview)) {
      setState(() {
        if (updatedCurrent != null && _conversation?.id == conversationId) {
          _conversation = updatedCurrent;
          _messages
            ..clear()
            ..addAll(updatedCurrent.messages);
        }
        if (clearDeletedReview) _pendingSkillDraftReview = null;
      });
    }
  }

  String? _extractSkillDocument(String response) {
    final headedBlock = RegExp(
      r'##\s*(?:`?SKILL\.md`?|技能正文)\s*\r?\n+```(?:markdown|md)?\s*\r?\n([\s\S]*?)```',
      caseSensitive: false,
      dotAll: true,
    ).firstMatch(response);
    final blocks = <String>[
      if (headedBlock != null) headedBlock.group(1)!,
      ...RegExp(
        r'```(?:markdown|md)?\s*\r?\n([\s\S]*?)```',
        dotAll: true,
      ).allMatches(response).map((match) => match.group(1)!),
    ];
    for (final block in blocks) {
      final content = block.trim();
      if (RegExp(
            r'^---\s*\r?\n[\s\S]*?\r?\n---(?:\r?\n|$)',
            dotAll: true,
          ).hasMatch(content) &&
          RegExp(r'^name:\s*\S', multiLine: true).hasMatch(content) &&
          RegExp(r'^description:\s*\S', multiLine: true).hasMatch(content)) {
        return content;
      }
    }
    return null;
  }

  Map<String, String> _extractSkillFiles(String response) {
    final files = <String, String>{};
    final pattern = RegExp(
      r'^##\s+(scripts|references|assets)/([^\s]+)\s*\r?\n```[^\r\n]*\r?\n([\s\S]*?)```',
      multiLine: true,
    );
    for (final match in pattern.allMatches(response)) {
      final directory = match.group(1)!;
      final filename = match.group(2)!;
      final path = '$directory/$filename';
      if (path.contains('..') || path.startsWith('/') || path.contains('\\')) {
        continue;
      }
      final value = match.group(3) ?? '';
      files[path] = base64.encode(utf8.encode(value));
    }
    return files;
  }

  String _frontmatterValue(String content, String key) {
    final match = RegExp(
      '^${RegExp.escape(key)}:'
      r'\s*(.*?)\s*$',
      multiLine: true,
    ).firstMatch(content);
    if (match == null) return '';
    var value = match.group(1)!.trim();
    if (value.length >= 2 &&
        ((value.startsWith('"') && value.endsWith('"')) ||
            (value.startsWith("'") && value.endsWith("'")))) {
      value = value.substring(1, value.length - 1);
    }
    return value;
  }

  Future<CapabilityDraft?> _skillDraftFromReply(
    AiConversationMessage? parent,
    String response, {
    String? skillDocument,
    Map<String, String>? skillFiles,
  }) async {
    if (parent == null || parent.isIncomplete) return null;
    final metadata = parent.capabilityMetadata;
    if (metadata?['type'] != 'action' && !isBuiltinSkillCreator(metadata)) {
      return null;
    }
    final actionId = metadata?['id']?.toString();
    if (actionId != 'create-skill' && actionId != 'revise-skill') {
      return null;
    }
    final content = skillDocument ?? _extractSkillDocument(response);
    if (content == null) return null;
    if (!RegExp(r'^---\s*\r?\n[\s\S]*?\r?\n---(?:\r?\n|$)').hasMatch(content)) {
      return null;
    }
    final targetId = metadata?['target_id']?.toString();
    final owner = await CapabilityCloudSync.instance.signedInAccountId;
    final previousDraft = targetId == null
        ? null
        : await CapabilityStore.instance.skillPreview(
            targetId,
            accountEmail: owner,
          );
    final existingRecord = targetId == null
        ? null
        : await CapabilityStore.instance.findForOwner(targetId, owner);
    final previousContent =
        previousDraft?.content ?? existingRecord?.currentVersion?.content;
    final rawName = _frontmatterValue(content, 'name');
    final description = _frontmatterValue(content, 'description');
    if (rawName.length > 64 ||
        !RegExp(r'^[a-z0-9]+(?:-[a-z0-9]+)*$').hasMatch(rawName) ||
        description.isEmpty ||
        description.length > 1024 ||
        description.contains('<') ||
        description.contains('>')) {
      return null;
    }
    return CapabilityDraft(
      id: previousDraft?.id ?? CapabilityStore.instance.newDraftId(),
      targetCapabilityId:
          previousDraft?.targetCapabilityId ?? existingRecord?.id,
      name: rawName,
      description: description,
      content: content,
      previousContent: previousContent,
      userSuggestion: parent.text,
      updatedAt: DateTime.now(),
      files: skillFiles ?? _extractSkillFiles(response),
      cloudOwnerEmail: owner,
      cloudRevision: previousDraft?.cloudRevision ?? 0,
      lastSyncedHash: previousDraft?.lastSyncedHash,
      presentation:
          previousDraft?.presentation ??
          existingRecord?.presentation ??
          const {},
    );
  }

  Future<void> _saveSkillDraft(CapabilityDraft draft) async {
    final existing = await CapabilityStore.instance.findForOwner(
      draft.targetCapabilityId ?? draft.id,
      draft.cloudOwnerEmail,
    );
    final record = await CapabilityStore.instance.commitDraft(
      draft,
      existingId: existing?.id,
    );
    // Discard the preview only after the formal version is safely stored.
    await _discardSkillPreview(draft);
    await _updateDraftMessageMetadata(draft.id, {
      'type': record.kind.name,
      'id': record.id,
      'name': record.name,
    });
    if (await CapabilityCloudSync.instance.hasEmailSession) {
      unawaited(
        CapabilityCloudSync.instance.syncCapabilityRecords().catchError((_) {}),
      );
    }
    if (!mounted) return;
    setState(() => _pendingSkillDraftReview = null);
  }

  Future<void> _requestSkillDraftRevision(CapabilityDraft draft) async {
    await CapabilityStore.instance.stageSkillPreview(draft);
    if (!mounted) return;
    setState(() {
      _pendingSkillDraftReview = null;
      _activeSkillWorkflow = null;
      _composerController.insertCapability({
        'type': 'action',
        'id': 'revise-skill',
        'target_id': draft.id,
        'name': '修改技能：${draft.name}',
      });
    });
    _activeComposerFocus.requestFocus();
  }

  bool _isCurrentRequest(int generation, String conversationId) =>
      mounted &&
      generation == _requestGeneration &&
      _conversation?.id == conversationId;

  void _scheduleStreamingReplyUpdate(int generation, String conversationId) {
    if (_streamingReplyPublishTimer != null) return;
    void publish() {
      _streamingReplyPublishTimer = null;
      if (!_isCurrentRequest(generation, conversationId)) return;
      final raw = visibleChatAssistantText(_streamingReplyBuffer.toString());
      final frame =
          _activeCapabilityTaskId != null ||
              MediaQuery.disableAnimationsOf(context)
          ? raw
          : nextReplyFrame(_streamingReply.value, raw);
      _streamingReply.value = frame;
      if (frame != raw)
        _scheduleStreamingReplyUpdate(generation, conversationId);
    }

    if (_streamingReply.value.isEmpty) {
      publish();
    } else {
      _streamingReplyPublishTimer = Timer(
        const Duration(milliseconds: 16),
        publish,
      );
    }
  }

  void _flushStreamingReply(int generation, String conversationId) {
    _streamingReplyPublishTimer?.cancel();
    _streamingReplyPublishTimer = null;
    if (!_isCurrentRequest(generation, conversationId)) return;
    _streamingReply.value = visibleChatAssistantText(
      _streamingReplyBuffer.toString(),
    );
  }

  void _handleAgentChunk(
    genkit_client.AgentChunk<Map<String, dynamic>> chunk, {
    required int generation,
    required String conversationId,
  }) {
    if (!_isCurrentRequest(generation, conversationId)) return;
    final current = _agentStreamPresentation.value;
    var nextEvents = current.events;
    var nextStep = current.currentStep;
    var nextPhase = current.phase;
    var nextStatus = current.processStatus;
    var eventsChanged = false;
    final custom = chunk.custom;
    if (custom != null) {
      if (custom['reading_evidence'] case final List references) {
        final evidence = ReadingCompanionEvidence.fromPayload(references);
        if (!listEquals(
          evidence.map((item) => (item.identity, item.showsAsA2ui)).toList(),
          _streamingReadingEvidence.value
              .map((item) => (item.identity, item.showsAsA2ui))
              .toList(),
        )) {
          _streamingReadingEvidence.value = evidence;
        }
      }
      final status = custom['process_status']?.toString();
      final step = custom['current_step']?.toString().trim();
      if (!isTransientAgentWait(status, step)) {
        nextStatus = status ?? nextStatus;
        if (step != null && step.isNotEmpty) nextStep = step;
        final phase = custom['process_phase']?.toString();
        if (phase != null && phase.isNotEmpty) nextPhase = phase;
      }
      final rawEvents = custom['agent_process'];
      final receipts = custom['task_id'] == _activeRemoteAgentTaskId
          ? custom['steering_receipts']
          : null;
      if (rawEvents is List || receipts is List) {
        final newEvents = (rawEvents is List ? rawEvents : const [])
            .whereType<Map>()
            .map((event) => Map<String, Object?>.from(event))
            .toList(growable: false);
        nextEvents = mergeChatProcessDetails([
          ...current.events,
          ..._followUpReceipts(
            receipts,
            taskId: _activeRemoteAgentTaskId ?? '',
            offset: _streamingReplyBuffer.length,
            current: true,
          ),
          ...newEvents,
        ]);
        eventsChanged = jsonEncode(current.events) != jsonEncode(nextEvents);
        if (eventsChanged) {
          _agentProcessDetails
            ..clear()
            ..addAll(nextEvents);
        }
      }
    }
    if (chunk.toolRequests.isNotEmpty && nextPhase == 'thinking') {
      nextPhase = 'using_tool';
      nextStep =
          '正在准备调用${_agentToolLabel(chunk.toolRequests.last.toolRequest.name)}';
    }
    final marker = chunk.raw.modelChunk?.custom;
    final publicText = _replyDeltas.accept(
      chunk.text,
      message: marker?['public_message_id'],
      offset: marker?['public_text_offset'],
      length: marker?['public_text_length'],
    );
    final newCommentary = nextEvents.where(
      (row) =>
          row['kind'] == 'commentary' &&
          !current.events.any(
            (previous) => previous['step_id'] == row['step_id'],
          ),
    );
    for (final row in newCommentary) {
      if (row['public_message_id'] != null &&
          row['public_message_id'] == _publicDeltaId) {
        final end = _publicDeltaStart.clamp(0, _streamingReplyBuffer.length);
        final earlier = _streamingReplyBuffer.toString().substring(0, end);
        _streamingReplyBuffer
          ..clear()
          ..write(earlier);
        _publicDeltaId = null;
      }
    }
    final messageId = chunk.raw.modelChunk?.custom?['public_message_id'];
    final classified =
        messageId != null &&
        nextEvents.any(
          (row) =>
              row['kind'] == 'commentary' &&
              row['public_message_id'] == messageId,
        );
    if (publicText.isNotEmpty && !classified) {
      if (messageId is String && messageId != _publicDeltaId) {
        _publicDeltaId = messageId;
        _publicDeltaStart = _streamingReplyBuffer.length;
      }
      _streamingReplyBuffer.write(publicText);
    }
    if (publicText.isNotEmpty || newCommentary.isNotEmpty) {
      _scheduleStreamingReplyUpdate(generation, conversationId);
    }
    final imageOffset = custom?['image_offset'];
    final imagePending = custom?['image_pending'];
    final elapsed = custom?['process_elapsed_ms'];
    final startedAt = custom?['process_started_at_ms'];
    final isTerminal = const {
      'completed',
      'waiting',
      'stopped',
      'failed',
      'blocked',
      'incomplete',
    }.contains(nextStatus);
    if (!isTerminal && startedAt is int && startedAt != _serverClockStart) {
      _startAgentReasoningClock(
        elapsedMs: elapsed is int ? elapsed : 0,
        serverStart: startedAt,
      );
    }
    final materials = custom?['material_evidence'];
    final sources = custom?['web_sources'];
    if (sources is List)
      _agentWebSources = AiChatWebSource.snapshot(_agentWebSources, sources);
    final answerStarted = current.answerStarted || publicText.isNotEmpty;
    if (elapsed is int ||
        imageOffset is int ||
        imagePending is bool ||
        materials is List ||
        sources is List ||
        nextStep != current.currentStep ||
        nextPhase != current.phase ||
        nextStatus != current.processStatus ||
        eventsChanged ||
        answerStarted != current.answerStarted) {
      if (elapsed is int && isTerminal) {
        _agentReasoningStopwatch?.stop();
        _agentReasoningStopwatch = null;
      }
      _agentStreamPresentation.value = current.copyWith(
        currentStep: nextStep,
        imageOffset: imageOffset is int ? imageOffset : null,
        imagePending: imagePending is bool ? imagePending : null,
        phase: nextPhase,
        processStatus: nextStatus,
        completed: nextStatus == 'completed',
        details: nextEvents,
        events: nextEvents,
        detailsRevision: current.detailsRevision + (eventsChanged ? 1 : 0),
        durationMs: elapsed is int && isTerminal ? elapsed : current.durationMs,
        answerStarted: answerStarted,
        materialEvidence: materials is List
            ? AgentMaterialEvidence.fromPayload(materials)
            : null,
        webSources: sources is List ? _agentWebSources : null,
      );
    }
  }

  void _publishAgentReasoningText() {
    _agentReasoningPublishTimer?.cancel();
    _agentReasoningPublishTimer = null;
    if (!mounted) return;
    _agentStreamPresentation.value = _agentStreamPresentation.value.copyWith(
      details: List<Map<String, Object?>>.of(_agentProcessDetails),
    );
  }

  void _startAgentReasoningClock({int elapsedMs = 0, int? serverStart}) {
    _clockOffsetMs = elapsedMs;
    _serverClockStart = serverStart;
    final stopwatch = Stopwatch()..start();
    _agentReasoningStopwatch = stopwatch;
  }

  int _finishAgentReasoningClock() {
    _publishAgentReasoningText();
    final durationMs = _agentReasoningStopwatch == null
        ? _agentStreamPresentation.value.durationMs
        : _clockOffsetMs + _agentReasoningStopwatch!.elapsedMilliseconds;
    _agentReasoningStopwatch?.stop();
    _agentReasoningStopwatch = null;
    _agentStreamPresentation.value = _agentStreamPresentation.value.copyWith(
      durationMs: durationMs,
    );
    return durationMs;
  }

  String _agentProcessSummary() {
    final tools = <String>{};
    for (final event in _agentStreamPresentation.value.events) {
      if (event['status'] == 'completed' && event['tool'] != null) {
        if (event['temporary_network'] == true) {
          tools.add('${event['capability_name'] ?? '技能'}临时联网');
        } else {
          final name = event['tool']?.toString();
          if (name != null && name.isNotEmpty) tools.add(_agentToolLabel(name));
        }
      }
    }
    return tools.isEmpty ? '回复已完成' : '已使用${tools.take(3).join('、')}';
  }

  Future<bool> _savePartialAgentReply({
    required String conversationId,
    required String? parentMessageId,
  }) async {
    if (_conversation?.id != conversationId) return false;
    final partial = _streamingReplyBuffer.toString().trimRight();
    final hasDetails =
        _agentProcessDetails.isNotEmpty ||
        _agentStreamPresentation.value.bookSearchId != null;
    if ((partial.trim().isEmpty && !hasDetails) || parentMessageId == null) {
      return false;
    }
    return _appendAssistantReply(
      partial,
      parentMessageId: parentMessageId,
      isIncomplete: true,
      clearAgentTaskId: true,
      agentProcessSummary: _agentProcessSummary(),
      agentProcessStatus: 'failed',
      agentWebSources: _agentWebSources,
    );
  }

  void _disposeAgentSurface(
    a2ui_core.MessageProcessor<a2ui_flutter.ComponentImplementation> processor,
  ) {
    if (_disposedAgentSurfaces[processor] == true) return;
    _disposedAgentSurfaces[processor] = true;
    processor.dispose();
  }

  void _lockAgentQuestionLayout() {
    if (_unlockKeyboardOverlayLayoutAfterImeHides) {
      _unlockKeyboardOverlayLayoutAfterImeHides = false;
      _agentQuestionOwnsLayoutLock = true;
    }
    _dismissComposerFocus();
    if (_keyboardOverlayLayoutLocked) return;
    _agentQuestionOwnsLayoutLock = true;
    if (mounted) setState(() => _keyboardOverlayLayoutLocked = true);
  }

  void _unlockAgentQuestionLayout() {
    if (!_agentQuestionOwnsLayoutLock) return;
    _agentQuestionOwnsLayoutLock = false;
    if (_currentKeyboardInset > 0) {
      _unlockKeyboardOverlayLayoutAfterImeHides = true;
      return;
    }
    if (mounted) setState(() => _keyboardOverlayLayoutLocked = false);
  }

  String _createAgentQuestionSurface({
    required a2ui_core.MessageProcessor<a2ui_flutter.ComponentImplementation>
    processor,
    required String taskId,
    required List<Map<String, Object?>> questions,
    required Map<String, Object?> draft,
    required int currentIndex,
    required bool paused,
    InlineQuestion? inline,
  }) {
    final surfaceId =
        'xiaoqi-question-${taskId}-${DateTime.now().microsecondsSinceEpoch}';
    processor.processMessages([
      {
        'version': a2ui_core.A2uiProtocolVersion.v0_9.jsonValue,
        'createSurface': {
          'surfaceId': surfaceId,
          'catalogId': _agentClarificationCatalogId,
        },
      },
      {
        'version': a2ui_core.A2uiProtocolVersion.v0_9.jsonValue,
        'updateComponents': {
          'surfaceId': surfaceId,
          'components': [
            {
              'id': 'root',
              'component': 'XiaoqiQuestionPanel',
              if (inline != null) 'inline': inline.toJson(),
              'questions': questions,
              'draft': draft,
              'currentIndex': currentIndex,
              'paused': paused,
            },
          ],
        },
      },
    ]);
    return surfaceId;
  }

  Future<void> _persistAgentQuestionState({
    required String conversationId,
    required String messageId,
    required String taskId,
    required List<Map<String, Object?>> questions,
    required Map<String, Object?> draft,
    required int currentIndex,
    required String status,
    String? interruptRef,
    String? presentationPrefix,
  }) {
    final previous = _agentQuestionDraftWrite;
    final next = () async {
      try {
        await previous;
      } on Object {
        // A later draft write must still proceed after a prior local write fails.
      }
      final record = await _historyService.get(conversationId);
      final question = record?.nodeById(messageId);
      if (record == null || question == null || !question.isUser) return;
      if (question.agentTaskId != null && question.agentTaskId != taskId) {
        return;
      }
      final saved = question.agentClarification ?? const <String, Object?>{};
      final sameTask = saved['task_id'] == taskId;
      final questionRef =
          interruptRef ?? (sameTask ? saved['interrupt_ref'] : null);
      final prefix =
          presentationPrefix ??
          (sameTask ? saved['presentation_prefix'] as String? : null);
      final submissions = sameTask ? _submittedQuestions(saved) : const [];
      final clarification = <String, Object?>{
        'task_id': taskId,
        'questions': questions,
        'draft': draft,
        'current_index': currentIndex,
        'status': status,
        'interrupt_ref': ?questionRef,
        'presentation_prefix': ?prefix,
        'submissions': [
          ...submissions,
          if (status == 'submitted' &&
              !submissions.any((item) => item['interrupt_ref'] == questionRef))
            <String, Object?>{
              'task_id': taskId,
              'interrupt_ref': ?questionRef,
              'questions': questions,
              'draft': draft,
              'offset': prefix?.length ?? 0,
              if (prefix != null && prefix.isNotEmpty)
                'prefix_tail': prefix.substring(max(0, prefix.length - 48)),
            },
        ],
      };
      final updated = record.copyWith(
        nodes: [
          for (final node in record.nodes)
            if (node.id == messageId)
              node.copyWith(agentClarification: clarification)
            else
              node,
        ],
        updatedAt: DateTime.now(),
      );
      await _historyService.saveTransactional(updated);
      if (mounted && _conversation?.id == conversationId) {
        setState(() {
          _conversation = updated;
          _messages
            ..clear()
            ..addAll(updated.messages);
        });
      }
    }();
    _agentQuestionDraftWrite = next;
    return next;
  }

  void _acceptAgentQuestionDraft(Map<String, dynamic> action) {
    final clarification = _agentClarification.value;
    if (clarification == null || !clarification.questionPanel) return;
    final rawContext = action['context'];
    if (rawContext is! Map) return;
    final context = Map<String, dynamic>.from(rawContext);
    final rawDraft = context['draft'];
    if (rawDraft is! Map) return;
    final draft = Map<String, Object?>.from(rawDraft);
    final index = (context['current_index'] as num? ?? 0)
        .toInt()
        .clamp(0, max(0, clarification.questions.length - 1))
        .toInt();
    _agentClarification.value = clarification.copyWith(
      draft: draft,
      currentIndex: index,
    );
    _agentQuestionDraftPersistTimer?.cancel();
    _agentQuestionDraftPersistTimer = Timer(
      const Duration(milliseconds: 180),
      _flushAgentQuestionDraft,
    );
  }

  void _flushAgentQuestionDraft() {
    if (_agentQuestionDraftPersistTimer == null) return;
    _agentQuestionDraftPersistTimer?.cancel();
    _agentQuestionDraftPersistTimer = null;
    final current = _agentClarification.value;
    if (current == null || !current.questionPanel || current.submitting) return;
    unawaited(
      _persistAgentQuestionState(
        conversationId: current.conversationId,
        messageId: current.messageId,
        taskId: current.taskId ?? '',
        questions: current.questions,
        draft: current.draft,
        currentIndex: current.currentIndex,
        status: current.paused ? 'paused' : 'waiting_for_user',
        interruptRef: current.interruptRef,
      ).catchError((Object _) {
        if (mounted && _conversation?.id == current.conversationId) {
          _showReplyError('回答草稿暂未保存，请保持卡片打开并重试');
        }
      }),
    );
  }

  Future<void> _handleAgentQuestionAction(
    Map<String, dynamic> action, {
    required a2ui_core.MessageProcessor<a2ui_flutter.ComponentImplementation>
    processor,
    required String taskId,
    required List<Map<String, Object?>> questions,
    required Completer<Map<String, Object?>?> completer,
  }) async {
    final name = action['name']?.toString();
    if (_agentQuestionPauseInProgress) return;
    if (name == 'question_draft') {
      _acceptAgentQuestionDraft(action);
      return;
    }
    final clarification = _agentClarification.value;
    if (clarification == null ||
        !clarification.questionPanel ||
        clarification.submitting ||
        !identical(clarification.processor, processor)) {
      return;
    }
    final context = action['context'] is Map
        ? Map<String, dynamic>.from(action['context'] as Map)
        : <String, dynamic>{};
    final draftValue = name == 'question_submit'
        ? context['answers']
        : context['draft'];
    final draft = draftValue is Map
        ? Map<String, Object?>.from(draftValue)
        : clarification.draft;
    final index =
        (context['current_index'] as num? ?? clarification.currentIndex)
            .toInt()
            .clamp(0, max(0, questions.length - 1))
            .toInt();
    _agentQuestionDraftPersistTimer?.cancel();
    _agentQuestionDraftPersistTimer = null;
    if (name == 'question_pause') {
      _agentClarification.value = clarification.copyWith(
        draft: draft,
        currentIndex: index,
      );
      await _pauseAgentQuestion();
      return;
    }
    if (name == 'question_submit') {
      _agentClarification.value = clarification.copyWith(
        submitting: true,
        draft: draft,
        currentIndex: index,
      );
      try {
        await _persistAgentQuestionState(
          conversationId: clarification.conversationId,
          messageId: clarification.messageId,
          taskId: taskId,
          questions: questions,
          draft: draft,
          currentIndex: index,
          status: 'submitting',
          interruptRef: clarification.interruptRef,
        );
      } on Object {
        if (mounted &&
            identical(_agentClarification.value?.processor, processor)) {
          _agentClarification.value = _agentClarification.value?.copyWith(
            submitting: false,
          );
          _showReplyError('回答暂未保存，请重试提交');
        }
        return;
      }
      if (!mounted || completer.isCompleted) return;
      _agentClarification.value = null;
      _unlockAgentQuestionLayout();
      processor.processMessages([
        for (final surfaceId in clarification.surfaceIds)
          a2ui_core.DeleteSurfaceMessage(
            version: a2ui_core.A2uiProtocolVersion.v0_9.jsonValue,
            surfaceId: surfaceId,
          ).toJson(),
      ]);
      _agentStreamPresentation.value = _agentStreamPresentation.value.copyWith(
        currentStep: '正在继续',
      );
      completer.complete({
        'action': 'submit',
        'answers': draft,
        'current_index': index,
      });
      return;
    }
    if (name != 'question_cancel') return;
    _agentQuestionPauseInProgress = true;
    try {
      final status = await CapabilityCloudSync.instance.cancelTask(taskId);
      if (status != 'cancelled') {
        throw StateError('服务端未确认任务已取消');
      }
      await _persistAgentQuestionState(
        conversationId: clarification.conversationId,
        messageId: clarification.messageId,
        taskId: taskId,
        questions: questions,
        draft: draft,
        currentIndex: index,
        status: 'cancelled',
      );
      await _clearCapabilityTaskId(
        clarification.conversationId,
        clarification.messageId,
        taskId,
      );
      if (!mounted || completer.isCompleted) return;
      _agentClarification.value = null;
      _unlockAgentQuestionLayout();
      completer.complete({'action': 'cancel'});
    } on Object catch (error) {
      if (mounted) _showReplyError('取消任务失败：$error');
    } finally {
      _agentQuestionPauseInProgress = false;
    }
  }

  Future<void> _pauseAgentQuestion({bool leavePage = false}) async {
    final clarification = _agentClarification.value;
    if (clarification == null ||
        !clarification.questionPanel ||
        clarification.submitting ||
        _agentQuestionPauseInProgress) {
      return;
    }
    _agentQuestionPauseInProgress = true;
    try {
      if (!clarification.paused) {
        final actionCompleter = _agentQuestionActionCompleter;
        if (actionCompleter == null || actionCompleter.isCompleted) return;
        FocusManager.instance.primaryFocus?.unfocus();
        _agentQuestionDraftPersistTimer?.cancel();
        _agentQuestionDraftPersistTimer = null;
        await _persistAgentQuestionState(
          conversationId: clarification.conversationId,
          messageId: clarification.messageId,
          taskId: clarification.taskId!,
          questions: clarification.questions,
          draft: clarification.draft,
          currentIndex: clarification.currentIndex,
          status: 'paused',
        );
        if (!mounted || _conversation?.id != clarification.conversationId) {
          return;
        }
        if (!actionCompleter.isCompleted) {
          actionCompleter.complete({'action': 'pause'});
        }
      }
      if (!leavePage || !mounted) return;
      _allowAgentQuestionPop = true;
      setState(() {});
      final popped = await Navigator.of(context).maybePop();
      if (mounted && !popped) {
        setState(() => _allowAgentQuestionPop = false);
      }
    } on Object {
      if (mounted) _showReplyError('暂停任务失败，卡片和当前回答仍保留，请重试');
    } finally {
      _agentQuestionPauseInProgress = false;
    }
  }

  void _showPausedAgentQuestion(
    String conversationId,
    AiConversationMessage question,
  ) {
    final saved = question.agentClarification;
    if (!mounted ||
        saved == null ||
        !const {'paused', 'submitting'}.contains(saved['status'])) {
      return;
    }
    final taskId = saved['task_id']?.toString() ?? question.agentTaskId ?? '';
    final questions = (saved['questions'] as List? ?? const [])
        .whereType<Map>()
        .map((item) => Map<String, Object?>.from(item))
        .toList(growable: false);
    final draft = Map<String, Object?>.from(
      (saved['draft'] as Map?) ?? const {},
    );
    if (taskId.isEmpty || questions.isEmpty) return;
    final processor =
        a2ui_core.MessageProcessor<a2ui_flutter.ComponentImplementation>(
          catalogs: [_agentClarificationCatalog],
          defaultVersion: a2ui_core.A2uiProtocolVersion.v0_9,
          validationConfig: a2ui_core.ValidationConfig.relaxed,
        );
    final surfaceId = _createAgentQuestionSurface(
      processor: processor,
      taskId: taskId,
      questions: questions,
      draft: draft,
      currentIndex: (saved['current_index'] as num? ?? 0).toInt(),
      paused: true,
    );
    _agentClarification.value = _AgentClarification(
      processor: processor,
      surfaceIds: [surfaceId],
      conversationId: conversationId,
      messageId: question.id,
      generation: _requestGeneration,
      status: '任务已暂停',
      taskId: taskId,
      questions: questions,
      draft: draft,
      currentIndex: (saved['current_index'] as num? ?? 0).toInt(),
      questionPanel: true,
      paused: true,
      interruptRef: saved['interrupt_ref'] as String?,
    );
    _lockAgentQuestionLayout();
    _agentQuestionRestoreSubscription?.unsubscribe();
    var handlingDecision = false;
    _agentQuestionRestoreSubscription = processor.model.onAction.subscribe((
      event,
    ) {
      if (handlingDecision ||
          !identical(_agentClarification.value?.processor, processor)) {
        return;
      }
      final action = a2uiActionToMessage(event).action;
      final name = action['name']?.toString();
      if (name == 'question_draft') {
        _acceptAgentQuestionDraft(action);
        return;
      }
      _acceptAgentQuestionDraft(action);
      _agentQuestionDraftPersistTimer?.cancel();
      _agentQuestionDraftPersistTimer = null;
      final current = _agentClarification.value;
      if (current == null) return;
      final rawContext = action['context'];
      final context = rawContext is Map
          ? Map<String, dynamic>.from(rawContext)
          : const <String, dynamic>{};
      final updatedDraft = context['draft'] is Map
          ? Map<String, Object?>.from(context['draft'] as Map)
          : current.draft;
      final currentIndex =
          (context['current_index'] as num? ?? current.currentIndex).toInt();
      if (name == 'question_continue_task') {
        handlingDecision = true;
        unawaited(
          () async {
            if (_isGenerating ||
                _sendLocked ||
                _isDeletingReply ||
                _savingMessageEdit ||
                _isSelectingAnswerVersion ||
                _isSelectingQuestionVersion) {
              if (mounted) _showReplyError('当前有其他操作进行，请完成后再继续任务');
              return;
            }
            try {
              await _persistAgentQuestionState(
                conversationId: conversationId,
                messageId: question.id,
                taskId: taskId,
                questions: questions,
                draft: updatedDraft,
                currentIndex: currentIndex,
                status: 'waiting_for_user',
              );
            } on Object {
              if (mounted) _showReplyError('回答草稿暂未保存，任务未继续');
              return;
            }
            if (!mounted ||
                _conversation?.id != conversationId ||
                !identical(_agentClarification.value?.processor, processor)) {
              return;
            }
            _clearAgentClarification();
            _unlockAgentQuestionLayout();
            final currentRecord = _conversation;
            final previous = currentRecord?.nodeById(
              currentRecord.selectedChildren[question.id] ?? '',
            );
            await _continueStoppedReply(
              parentMessageId: question.id,
              messageId: previous?.isIncomplete == true ? previous!.id : null,
            );
            if (!mounted || _conversation?.id != conversationId) return;
            final current = _conversation?.nodeById(question.id);
            if (!_isGenerating &&
                current?.agentClarification?['status'] == 'waiting_for_user') {
              await _persistAgentQuestionState(
                conversationId: conversationId,
                messageId: question.id,
                taskId: taskId,
                questions: questions,
                draft: updatedDraft,
                currentIndex: currentIndex,
                status: 'paused',
              );
              final restored = _conversation?.nodeById(question.id);
              if (restored != null) {
                _showPausedAgentQuestion(conversationId, restored);
              }
            }
          }().whenComplete(() => handlingDecision = false),
        );
      } else if (name == 'question_cancel') {
        handlingDecision = true;
        unawaited(
          () async {
            try {
              final status = await CapabilityCloudSync.instance.cancelTask(
                taskId,
              );
              if (status != 'cancelled') {
                throw StateError('服务端未确认任务已取消');
              }
              await _persistAgentQuestionState(
                conversationId: conversationId,
                messageId: question.id,
                taskId: taskId,
                questions: questions,
                draft: updatedDraft,
                currentIndex: currentIndex,
                status: 'cancelled',
              );
              await _clearCapabilityTaskId(conversationId, question.id, taskId);
            } catch (_) {
              if (mounted) _showReplyError('取消任务失败，请稍后重试');
              return;
            }
            if (mounted &&
                identical(_agentClarification.value?.processor, processor)) {
              _clearAgentClarification();
              _unlockAgentQuestionLayout();
            }
          }().whenComplete(() => handlingDecision = false),
        );
      }
    });
  }

  Future<bool> _restorePausedAgentQuestionAfterSubmissionFailure(
    String conversationId,
    String messageId,
  ) async {
    var record = await _historyService.get(conversationId);
    var question = record?.nodeById(messageId);
    var saved = question?.agentClarification;
    if (saved == null ||
        !const {'paused', 'submitting'}.contains(saved['status'])) {
      return false;
    }
    if (saved['status'] != 'paused') {
      try {
        await _persistAgentQuestionState(
          conversationId: conversationId,
          messageId: messageId,
          taskId: saved['task_id']?.toString() ?? question!.agentTaskId ?? '',
          questions: (saved['questions'] as List? ?? const [])
              .whereType<Map>()
              .map((item) => Map<String, Object?>.from(item))
              .toList(growable: false),
          draft: Map<String, Object?>.from(
            (saved['draft'] as Map?) ?? const {},
          ),
          currentIndex: (saved['current_index'] as num? ?? 0).toInt(),
          status: 'paused',
        );
      } on Object {
        // The submitting draft is enough to restore a retryable card.
      }
      record = await _historyService.get(conversationId);
      question = record?.nodeById(messageId) ?? question;
    }
    if (!mounted || _conversation?.id != conversationId || question == null) {
      return false;
    }
    _showPausedAgentQuestion(conversationId, question);
    return _agentClarification.value?.questionPanel == true;
  }

  void _clearAgentClarification() {
    _flushAgentQuestionDraft();
    final actionCompleter = _agentQuestionActionCompleter;
    _agentQuestionActionCompleter = null;
    if (actionCompleter != null && !actionCompleter.isCompleted) {
      actionCompleter.complete(null);
    }
    _agentQuestionRestoreSubscription?.unsubscribe();
    _agentQuestionRestoreSubscription = null;
    final clarification = _agentClarification.value;
    _agentClarification.value = null;
    if (clarification != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _disposeAgentSurface(clarification.processor);
      });
    }
    if (_inline.panel == null) _unlockAgentQuestionLayout();
  }

  void _clearStreamingReply({bool keepPausedQuestion = false}) {
    if (!keepPausedQuestion || _agentClarification.value?.paused != true) {
      _clearAgentClarification();
    }
    _streamingReplyPublishTimer?.cancel();
    _streamingReplyPublishTimer = null;
    _streamingReplyBuffer.clear();
    _replyDeltas.clear();
    _publicDeltaId = null;
    _publicDeltaStart = 0;
    _finishAgentReasoningClock();
    _agentProcessDetails.clear();
    _agentWebSources = <AiChatWebSource>[];
    _streamingReply.value = '';
    _streamingReadingEvidence.value = const [];
    _imageGenerationInProgress.value = false;
    _agentStreamPresentation.value = const _AgentStreamPresentation();
  }

  Future<void> _persistCapabilityTaskId(
    String conversationId,
    String messageId,
    String taskId,
  ) async {
    final generation = _requestGeneration;
    final current =
        await _historyService.get(conversationId) ??
        (_conversation?.id == conversationId ? _conversation : null);
    if (!_isCurrentRequest(generation, conversationId)) return;
    if (current == null) throw StateError('会话已不存在');
    var found = false;
    final updated = current.copyWith(
      nodes: current.nodes
          .map((node) {
            if (node.id != messageId) return node;
            found = true;
            return node.copyWith(
              agentTaskId: taskId,
              agentTaskPending: true,
              agentReplyNotice: '',
            );
          })
          .toList(growable: false),
      updatedAt: DateTime.now(),
    );
    if (!found) throw StateError('找不到对应的任务消息');
    await _historyService.saveTransactional(updated);
    if (_isCurrentRequest(generation, conversationId)) {
      unawaited(_sidebarStatus.trackTask(taskId));
      setState(() {
        _conversation = updated;
        _messages
          ..clear()
          ..addAll(updated.messages);
      });
    }
    final bookId = updated.bookId;
    _rememberReadingTask(bookId, updated);
  }

  Future<void> _clearCapabilityTaskId(
    String conversationId,
    String messageId,
    String taskId, {
    bool cancelled = false,
  }) async {
    final current = await _historyService.get(conversationId);
    if (current == null) return;
    var changed = false;
    final updated = current.copyWith(
      nodes: current.nodes
          .map((node) {
            if (node.id != messageId || node.agentTaskId != taskId) {
              return node;
            }
            changed = true;
            return node.copyWith(
              clearAgentTaskId: true,
              agentTaskPending: false,
              agentClarification: cancelled
                  ? {
                      ...?node.agentClarification,
                      'task_id': taskId,
                      'status': 'cancelled',
                    }
                  : null,
            );
          })
          .toList(growable: false),
      updatedAt: DateTime.now(),
    );
    if (!changed) return;
    await _historyService.saveTransactional(updated);
    if (mounted && _conversation?.id == conversationId) {
      setState(() {
        _conversation = updated;
        _messages
          ..clear()
          ..addAll(updated.messages);
      });
    }
    final bookId = updated.bookId;
    _rememberReadingTask(bookId, updated);
  }

  AiConversationMessage? _pendingCapabilityTask(AiConversationRecord record) =>
      currentReplyTask(record);

  Future<void> _recoverSubmittedAgentQuestion(
    AiConversationRecord record,
    AiConversationMessage question,
    String taskId,
    String snapshotId,
  ) async {
    final saved = question.agentClarification;
    final ref = saved?['interrupt_ref'];
    if (saved?['status'] != 'submitting' ||
        saved?['task_id'] != taskId ||
        ref is! String) {
      return;
    }
    try {
      final snapshot = await CapabilityCloudSync.instance
          .createRemoteAgent(readingDiscussion: record.usesDedicatedCompanion)
          .getSnapshot(snapshotId: snapshotId);
      final answers = answeredAgentQuestionFromSnapshot(
        snapshot?.messages ?? const [],
        ref,
      );
      if (!mounted || _conversation?.id != record.id || answers == null) {
        return;
      }
      await _persistAgentQuestionState(
        conversationId: record.id,
        messageId: question.id,
        taskId: taskId,
        questions: (saved?['questions'] as List? ?? const [])
            .whereType<Map>()
            .map(Map<String, Object?>.from)
            .toList(growable: false),
        draft: answers,
        currentIndex: (saved?['current_index'] as num? ?? 0).toInt(),
        status: 'submitted',
        interruptRef: ref,
      );
    } on Object {
      // Keep the saved draft until the original task can confirm its outcome.
    }
  }

  Timer? _taskRecheck;
  int _recheckCount = 0;
  String? _recheckingTaskId;
  void _selectRecheckTask(String taskId) {
    if (_recheckingTaskId == taskId) return;
    _taskRecheck?.cancel();
    _recheckCount = 0;
    _recheckingTaskId = taskId;
  }

  void _recheckTask(String taskId) {
    if (!mounted) return;
    final account = CapabilityCloudSync.instance.emailSessionRevision.value;
    final generation = _requestGeneration;
    final id = _conversation?.id;
    if (id == null ||
        _pendingCapabilityTask(_conversation!)?.agentTaskId != taskId) {
      return;
    }
    _selectRecheckTask(taskId);
    _taskRecheck?.cancel();
    _taskRecheck = Timer(
      Duration(seconds: [1, 2, 4, 8, 15][_recheckCount.clamp(0, 4)]),
      () {
        if (!_isCurrentRequest(generation, id) ||
            _isGenerating ||
            account !=
                CapabilityCloudSync.instance.emailSessionRevision.value ||
            _pendingCapabilityTask(_conversation!)?.agentTaskId != taskId)
          return;
        _recheckCount++;
        unawaited(_resumePendingCapabilityTask(_conversation!));
      },
    );
  }

  Future<void> _restorePausedOutput(
    String taskId,
    String parentId,
    Map<String, dynamic> task,
  ) async {
    final current = _conversation;
    if (current == null ||
        _isGenerating ||
        current.nodeById(parentId)?.agentTaskId != taskId)
      return;
    final images = _placeImages(
      _taskArtifacts(
        task['artifacts'],
      ).where((item) => item['task_id'] == taskId),
      task['image_offset'] as int?,
    );
    final result = task['result'];
    final serverText = result is String ? visibleChatAssistantText(result) : '';
    final receipts = _followUpReceipts(
      task['steering_receipts'],
      taskId: taskId,
      offset: serverText.length,
      current: false,
    ).toList();
    if (current.latestUserMessage?.id != parentId) return;
    final previous = current.messages
        .where(
          (m) => m.parentMessageId == parentId && !m.isUser && m.isIncomplete,
        )
        .lastOrNull;
    if (previous == null && current.messages.lastOrNull?.id != parentId) return;
    final merged = _distinctTaskArtifacts([
      ...images,
      ...?previous?.outputArtifacts,
    ]);
    final localText = previous?.text ?? '';
    // Frames received after a local stop must not move the reading position.
    // An independent device still needs the server's partial result.
    final frozen =
        previous?.agentProcessStatus == 'stopped' &&
        (task['status'] == 'paused' || task['status'] == 'pausing') &&
        (_localPause != null ||
            previous?.agentSnapshotId != null &&
                previous?.agentSnapshotId == task['agent_snapshot_id']);
    final text = !frozen && serverText.startsWith(localText)
        ? serverText
        : localText;
    final details = mergeChatProcessDetails([
      ...?previous?.agentProcessDetails,
      ...receipts,
    ]);
    if (previous != null &&
        text == localText &&
        jsonEncode(details) == jsonEncode(previous.agentProcessDetails) &&
        jsonEncode(merged) == jsonEncode(previous.outputArtifacts)) {
      return;
    }
    _prefetchArtifactImages(
      images
          .where(
            (a) => a['media_type']?.toString().startsWith('image/') == true,
          )
          .toList(),
    );
    final updated = previous == null
        ? current.copyWith(
            messages: [
              ...current.messages,
              AiConversationMessage(
                parentMessageId: parentId,
                agentTaskId: taskId,
                text: text,
                agentProcessDetails: details,
                isUser: false,
                createdAt: DateTime.now(),
                isIncomplete: true,
                agentProcessStatus: task['status'] == 'paused'
                    ? 'stopped'
                    : task['status']?.toString(),
                outputArtifacts: merged,
              ),
            ],
          )
        : current.copyWith(
            nodes: [
              for (final m in current.nodes)
                if (m.id == previous.id)
                  m.copyWith(
                    outputArtifacts: merged,
                    text: text,
                    agentProcessDetails: details,
                  )
                else
                  m,
            ],
          );
    setState(() {
      _conversation = updated;
      _messages
        ..clear()
        ..addAll(updated.messages);
      _clearEmptyStoppedReply();
    });
    try {
      await _historyService.saveTransactional(updated);
    } catch (_) {
      // The server still owns the original. The next task lookup reconciles it.
    }
  }

  Future<void> _resumePendingCapabilityTask(AiConversationRecord record) async {
    if (!mounted || _conversation?.id != record.id) return;
    if (_inline.visit != record.id && _conversation?.id == record.id) {
      _restoreInlineQuestions(record);
    }
    final read = ++_progressRead;
    final observedGeneration = _requestGeneration;
    final accountRevision =
        CapabilityCloudSync.instance.emailSessionRevision.value;
    bool stillViewing() =>
        read == _progressRead &&
        _isCurrentRequest(observedGeneration, record.id) &&
        accountRevision ==
            CapabilityCloudSync.instance.emailSessionRevision.value;
    final message = _pendingCapabilityTask(record);
    final taskId = message?.agentTaskId;
    if (message == null ||
        taskId == null ||
        _stoppingTaskIds.contains(taskId) ||
        !await CapabilityCloudSync.instance.hasEmailSession ||
        !stillViewing()) {
      return;
    }
    if (_isGenerating ||
        _conversation?.nodeById(message.id)?.agentTaskId != taskId) {
      return;
    }
    Map<String, dynamic> task;
    _selectRecheckTask(taskId);
    try {
      final found = await CapabilityCloudSync.instance.findTask(taskId);
      if (found == null) {
        if (!stillViewing()) return;
        if (_recheckCount < 2) {
          _recheckTask(taskId);
        } else {
          _showContinueForWaitingTask(
            record.id,
            message.id,
            record.messages.lastOrNull?.isIncomplete == true
                ? record.messages.last.id
                : null,
          );
          await _recordAgentReplyNotice(
            observedGeneration,
            record.id,
            message.id,
            '暂未找到原任务，已保留内容。点击继续可重新核对。',
            processStatus: 'failed',
          );
        }
        return;
      }
      task = found;
    } catch (_) {
      if (stillViewing() && !_isGenerating) {
        _recheckTask(taskId);
        if (_recheckCount < 2 &&
            (message.agentReplyNotice.isEmpty ||
                awaitingPauseConfirmation(
                  _conversation?.messages.lastOrNull,
                ))) {
          await _recordAgentReplyNotice(
            observedGeneration,
            record.id,
            message.id,
            '暂时连不上，正在确认进度',
            processStatus: 'checking',
          );
        }
      }
      return;
    }
    if (!stillViewing()) return;
    if (_stoppingTaskIds.contains(taskId) ||
        _isGenerating ||
        _conversation?.nodeById(message.id)?.agentTaskId != taskId) {
      return;
    }
    if (task['inline_questions'] case final List groups) {
      await _receiveInlineQuestions(
        record.id,
        message.id,
        taskId,
        groups,
        offer: false,
      );
      if (!stillViewing()) return;
    }
    final status = task['status']?.toString();
    if (status == null || status == 'unknown') {
      _recheckTask(taskId);
      await _recordAgentReplyNotice(
        observedGeneration,
        record.id,
        message.id,
        '正在确认进度',
        processStatus: 'checking',
      );
      return;
    }
    if (status == 'pausing' ||
        task['image_pending'] == true && status == 'paused') {
      _recheckTask(taskId);
    } else {
      _taskRecheck?.cancel();
      _recheckCount = 0;
    }
    await _sidebarStatus.noteTaskStatus(
      taskId,
      status,
      interruptType: task['interrupt_type'] as String?,
    );
    if (!stillViewing() || _stoppingTaskIds.contains(taskId)) return;
    if (task['status'] == 'cancelled') {
      await _recordAgentReplyNotice(
        observedGeneration,
        record.id,
        message.id,
        '任务已取消',
        processStatus: 'cancelled',
      );
      if (!stillViewing()) return;
      await _clearCapabilityTaskId(
        record.id,
        message.id,
        taskId,
        cancelled: true,
      );
      return;
    }
    if (task['agent_snapshot_id'] case final String snapshotId) {
      await _recoverSubmittedAgentQuestion(record, message, taskId, snapshotId);
      if (!stillViewing()) return;
    }
    final incompleteAnswer = _conversation!.messages.reversed
        .where(
          (node) =>
              !node.isUser &&
              node.parentMessageId == message.id &&
              node.isIncomplete,
        )
        .firstOrNull;
    // A server permission prompt may win the race with a pause. Re-enable the
    // original permission flow without treating the pending action as accepted.
    if (awaitingPauseConfirmation(incompleteAnswer) &&
        const {
          'waiting_for_user',
          'awaiting_network_permission',
        }.contains(status)) {
      await _recordAgentReplyNotice(
        observedGeneration,
        record.id,
        message.id,
        '',
        processStatus: status,
      );
      if (!stillViewing()) return;
    }
    if (const {
          'capability_approval',
          'capability_refresh',
          'capability_mcp_setup',
          'note_device_operation',
          'memory_device_operation',
          'file_lookup',
        }.contains(task['interrupt_type']) &&
        status == 'waiting_for_user') {
      if (incompleteAnswer == null) {
        setState(() {
          _stoppedEmptyReplyConversationId = record.id;
          _stoppedEmptyReplyParentId = message.id;
        });
      }
      return;
    }
    if (const {'pausing', 'paused', 'failed'}.contains(status)) {
      await _restorePausedOutput(taskId, message.id, task);
      if (!stillViewing()) return;
      if (_conversation?.messages.lastOrNull?.isIncomplete != true) {
        setState(() {
          _stoppedEmptyReplyConversationId = record.id;
          _stoppedEmptyReplyParentId = message.id;
        });
      }
      final notice = switch (status) {
        'pausing' => '正在暂停',
        'failed' => agentTaskFailureNotice(
          details: [
            task['error'],
            task['error_details'],
          ].whereType<String>().join('\n'),
          code: task['error_code']?.toString(),
          isImageGeneration:
              message.capabilityMetadata?['id'] == 'create-image',
        ),
        _ => task['pause_reason'] == 'client_disconnected' ? '网络中断，已暂停' : '',
      };
      await _recordAgentReplyNotice(
        observedGeneration,
        record.id,
        message.id,
        notice,
        processStatus: status == 'paused' ? 'stopped' : status,
        snapshotId: status == 'paused'
            ? task['agent_snapshot_id'] as String?
            : null,
      );
      return;
    }
    if (task['remote_agent_turn'] == true &&
        const {
          'waiting_for_user',
          'awaiting_network_permission',
        }.contains(task['status'])) {
      _showContinueForWaitingTask(record.id, message.id, incompleteAnswer?.id);
      return;
    }

    final generation = ++_requestGeneration;
    final completedAtOpen = const {
      'succeeded',
      'completed',
      'partially_completed',
    }.contains(status);
    _clearEmptyStoppedReply();
    _pendingReplyParentId = message.id;
    _pendingContinuationMessageId = incompleteAnswer?.id;
    _continuingReplyId = incompleteAnswer?.id;
    _isContinuingReply = incompleteAnswer != null;
    _activeCapabilityTaskId = taskId;
    if (!completedAtOpen) _leaseCapabilityTask(taskId);
    _clearStreamingReply();
    _agentProcessDetails.addAll(
      _followUpReceipts(
        task['steering_receipts'],
        taskId: taskId,
        offset: incompleteAnswer?.text.length ?? 0,
        current: true,
      ).toList(),
    );
    if (!completedAtOpen) _startAgentReasoningClock();
    setState(() {
      _isGenerating = !completedAtOpen;
      if (!completedAtOpen)
        _agentStreamPresentation.value = _AgentStreamPresentation(
          currentStep: '正在思考',
          expanded: true,
          details: List.of(_agentProcessDetails),
          events: List.of(_agentProcessDetails),
          bookSearchId: task['book_search_reference'] as String?,
        );
    });
    final watching = _watchRestoredCapabilityTask(
      taskId: taskId,
      messageId: message.id,
      conversationId: record.id,
      generation: generation,
      imageGeneration:
          message.capabilityMetadata?['type'] == 'action' &&
          message.capabilityMetadata?['id'] == 'create-image',
      continuationMessageId: incompleteAnswer?.id,
      remoteAgentTurn: task['remote_agent_turn'] == true,
      completedAtOpen: completedAtOpen,
      deliveryExpired: task['result_expired'] == true,
    );
    // A follow-up may already be waiting for this completed parent to be saved.
    if (completedAtOpen) {
      await watching;
    } else {
      unawaited(watching);
    }
  }

  Future<void> _watchRestoredCapabilityTask({
    required String taskId,
    required String messageId,
    required String conversationId,
    required int generation,
    required bool imageGeneration,
    String? continuationMessageId,
    required bool remoteAgentTurn,
    required bool completedAtOpen,
    bool deliveryExpired = false,
  }) async {
    List<Map<String, Object?>> artifacts = const [];
    List<ReadingCompanionEvidence> readingEvidence = const [];
    String? completedText;
    String? skillDocument;
    Map<String, String>? skillFiles;
    CreatedSkillReceipt? createdSkill;
    List<AgentResultCardData> resultCards = const [];
    String? agentSnapshotId;
    String? agentSessionId;
    final cloud = CapabilityCloudSync.instance;
    final accountRevision = cloud.emailSessionRevision.value;
    bool isCurrent() =>
        _isCurrentRequest(generation, conversationId) &&
        cloud.emailSessionRevision.value == accountRevision;
    var cancelled = false;
    var paused = false;
    var waitingForInput = false;
    try {
      final events = deliveryExpired
          ? const Stream<Map<String, dynamic>>.empty()
          : cloud.watchTask(taskId, imageGeneration: imageGeneration);
      await for (final event in events) {
        if (!_isCurrentRequest(generation, conversationId)) return;
        if (completedAtOpen &&
            !const {
              'completed',
              'artifacts_ready',
              'reading_evidence',
              'web_sources',
              'book_search_reference',
            }.contains(event['type']))
          continue;
        switch (event['type']) {
          case 'assistant_delta':
            _streamingReplyBuffer.write(event['text']?.toString() ?? '');
            _scheduleStreamingReplyUpdate(generation, conversationId);
            break;
          case 'network_permission_required':
            final domains = (event['domains'] as List? ?? const [])
                .map((value) => value.toString())
                .toList(growable: false);
            final allow = await _confirmAgentNetworkAccess(
              event['purpose']?.toString() ?? '脚本需要访问这些域名',
              domains,
              details: event['details'],
            );
            if (!_isCurrentRequest(generation, conversationId)) return;
            if (allow) {
              await CapabilityCloudSync.instance.authorizeTaskDomains(
                taskId,
                domains,
                approvalHash: event['approval_hash'].toString(),
              );
            } else {
              final status = await CapabilityCloudSync.instance
                  .cancelTask(taskId)
                  .catchError((Object _) => null);
              cancelled = status == 'cancelled';
              if (status == null && mounted) {
                await _recordAgentReplyNotice(
                  generation,
                  conversationId,
                  messageId,
                  '暂停状态还没确认，已保留进度',
                );
              }
            }
            break;
          case 'completed':
            completedText = event['text']?.toString();
            skillDocument = event['draft']?.toString();
            skillFiles = _taskSkillFiles(event['files']);
            createdSkill = CreatedSkillReceipt.fromPayload(
              event[CreatedSkillReceipt.field],
              taskId: taskId,
            );
            artifacts = _taskArtifacts(event['artifacts']);
            _prefetchArtifactImages(artifacts);
            break;
          case 'artifacts_ready':
            artifacts = _taskArtifacts(event['artifacts']);
            _prefetchArtifactImages(artifacts);
            break;
          case 'reading_evidence':
            readingEvidence = ReadingCompanionEvidence.fromPayload(
              event['references'],
            );
            _streamingReadingEvidence.value = readingEvidence;
            break;
          case 'web_sources':
            _agentWebSources = AiChatWebSource.snapshot(
              _agentWebSources,
              (event['sources'] as List? ?? const []),
            );
            break;
          case 'book_search_reference':
            if (event['id'] case final String id) {
              _agentStreamPresentation.value = _agentStreamPresentation.value
                  .copyWith(bookSearchId: id);
            }
            break;
          case 'status':
            final status = event['status']?.toString();
            cancelled = status == 'cancelled';
            paused = status == 'paused';
            waitingForInput = remoteAgentTurn && status == 'waiting_for_user';
            if (status == 'pausing') {
              _agentStreamPresentation.value = _agentStreamPresentation.value
                  .copyWith(currentStep: '正在暂停', processStatus: 'pausing');
            }
            if (status != null) {
              unawaited(_sidebarStatus.noteTaskStatus(taskId, status));
            }
            break;
          case 'connection':
            _agentStreamPresentation.value = _agentStreamPresentation.value
                .copyWith(currentStep: '连接中', processStatus: 'thinking');
            break;
          case 'error':
            throw _AgentTaskFailure(
              event['message']?.toString() ?? '任务未完成',
              isImageGeneration: imageGeneration,
              errorCode: event['error_code']?.toString(),
              details: event['details']?.toString(),
            );
          default:
            if (event['step_id'] != null) {
              final previous = _agentStreamPresentation.value;
              final merged = mergeChatProcessDetails([
                ..._agentProcessDetails,
                Map<String, Object?>.from(event),
              ]);
              final changed =
                  jsonEncode(_agentProcessDetails) != jsonEncode(merged);
              if (changed) {
                _agentProcessDetails
                  ..clear()
                  ..addAll(merged);
                final waiting = isTransientAgentWait(
                  event['status']?.toString(),
                  event['text']?.toString(),
                );
                final commentary = event['kind'] == 'commentary';
                _agentStreamPresentation.value = previous.copyWith(
                  currentStep: waiting
                      ? previous.currentStep
                      : commentary
                      ? '处理中'
                      : event['text']?.toString() ?? previous.currentStep,
                  phase: waiting
                      ? previous.phase
                      : commentary
                      ? 'thinking'
                      : 'using_tool',
                  processStatus: waiting ? previous.processStatus : 'thinking',
                  events: merged,
                  details: merged,
                  detailsRevision: previous.detailsRevision + 1,
                );
              }
            }
        }
      }

      if (!_isCurrentRequest(generation, conversationId)) return;
      if (waitingForInput) return;
      if (paused) {
        await _finishStoppedReply(
          _streamingReplyBuffer.toString(),
          conversationId: conversationId,
          parentMessageId: messageId,
          continuationMessageId: continuationMessageId,
          stoppedGeneration: generation,
        );
        return;
      }
      if (cancelled) {
        await _clearCapabilityTaskId(
          conversationId,
          messageId,
          taskId,
          cancelled: true,
        );
        return;
      }
      final state = _conversation?.nodeById(messageId)?.agentClarification;
      var resultText = completedText ?? _streamingReplyBuffer.toString();
      final prefix =
          state?['task_id'] == taskId && _submittedQuestions(state).isNotEmpty
          ? (state?['presentation_prefix'] as String? ?? '')
          : '';
      Map<String, dynamic>? task;
      if (remoteAgentTurn) {
        final agent = cloud.createRemoteAgent(
          readingDiscussion: _conversation?.usesDedicatedCompanion == true,
        );
        final snapshot = await readCompletedAgentSnapshot(() async {
          task ??= await cloud.getTask(taskId);
          if (!isCurrent()) return null;
          if (task?['agent_snapshot_id'] case final String snapshotId
              when snapshotId.isNotEmpty) {
            return agent.getSnapshot(snapshotId: snapshotId);
          }
          task = null;
          return null;
        }, isCurrent: isCurrent);
        if (!isCurrent()) return;
        if (snapshot == null) {
          throw TimeoutException('暂未取回完整回复。重新打开会话可继续恢复。');
        }
        final last = snapshot.messages.lastOrNull;
        if (last?.role == genkit.Role.model) {
          resultCards = agentResultCardsFromParts(last!.content);
          if (deliveryExpired || (completedAtOpen && resultText.isEmpty)) {
            resultText = last.content
                .whereType<genkit.TextPart>()
                .map((part) => part.text)
                .join();
            artifacts = _taskArtifacts(task?['artifacts']);
          }
        }
        if (task?['result'] case final String result when result.isNotEmpty)
          resultText = result;
        artifacts = _placeImages(
          _distinctTaskArtifacts([
            ..._taskArtifacts(task?['artifacts']),
            ...artifacts,
          ]),
          task?['image_offset'] as int?,
        );
        final merged = mergeChatProcessDetails([
          ..._agentProcessDetails,
          ..._followUpReceipts(
            task?['steering_receipts'],
            taskId: taskId,
            offset: resultText.length,
            current: true,
          ),
        ]);
        _agentProcessDetails
          ..clear()
          ..addAll(merged);
        agentSnapshotId = snapshot.snapshotId;
        agentSessionId = snapshot.sessionId;
      } else if ((readingEvidence.isEmpty &&
              _conversation?.usesDedicatedCompanion == true) ||
          resultText.contains('](pi-source:')) {
        task = await cloud
            .getTask(taskId)
            .catchError((Object _) => <String, dynamic>{});
        if (!isCurrent()) return;
      }
      if (task?['reading_evidence'] case final List refs) {
        readingEvidence = ReadingCompanionEvidence.fromPayload(refs);
      }
      if (task?['material_evidence'] case final List refs) {
        _agentStreamPresentation.value = _agentStreamPresentation.value
            .copyWith(
              materialEvidence: AgentMaterialEvidence.fromPayload(refs),
            );
      }
      final result =
          createdSkill?.messageText ??
          (prefix.isEmpty
              ? resultText
              : _joinQuestionReply(prefix, resultText));
      await LearningNotesService.instance.collectTask(
        taskId,
        conversationId: conversationId,
        messageId: messageId,
        expectedScope: await LearningNotesService.instance.accountScope(),
      );
      if (!isCurrent()) return;
      if (result.trim().isEmpty &&
          _agentStreamPresentation.value.bookSearchId == null &&
          resultCards.isEmpty &&
          !readingEvidence.any((source) => source.showsAsA2ui)) {
        throw AiException(
          deliveryExpired ? '这次任务的临时回复已过期' : '任务已结束，但没有返回可恢复的结果',
        );
      }
      _streamingReplyBuffer
        ..clear()
        ..write(result);
      _flushStreamingReply(generation, conversationId);
      _agentStreamPresentation.value = _agentStreamPresentation.value.copyWith(
        currentStep: '已完成',
        phase: 'answer',
        processStatus: 'completed',
        completed: true,
      );
      final incompleteAnswer = continuationMessageId == null
          ? null
          : _conversation?.nodeById(continuationMessageId);
      if (incompleteAnswer?.isIncomplete == true &&
          incompleteAnswer?.parentMessageId == messageId) {
        await _updateIncompleteReply(
          incompleteAnswer!.id,
          mergeChatAssistantContinuation(incompleteAnswer.text, result),
          isIncomplete: false,
          clearAgentTaskId: true,
          outputArtifacts: artifacts,
          skillDocument: skillDocument,
          skillFiles: skillFiles,
          createdSkill: createdSkill,
          agentSnapshotId: agentSnapshotId,
          agentSessionId: agentSessionId,
          agentProcessSummary: _agentProcessSummary(),
          agentProcessStatus: 'completed',
          agentWebSources: _agentWebSources,
          readingEvidence: readingEvidence,
          resultCards: resultCards,
        );
      } else {
        await _appendAssistantReply(
          result,
          parentMessageId: messageId,
          outputArtifacts: artifacts,
          skillDocument: skillDocument,
          skillFiles: skillFiles,
          createdSkill: createdSkill,
          agentSnapshotId: agentSnapshotId,
          agentSessionId: agentSessionId,
          agentProcessSummary: _agentProcessSummary(),
          agentProcessStatus: 'completed',
          agentWebSources: _agentWebSources,
          readingEvidence: readingEvidence,
          resultCards: resultCards,
        );
      }
    } on TimeoutException catch (error) {
      if (isCurrent()) {
        _recheckTask(taskId);
        await _retainRestoredPartial(
          continuationMessageId,
          conversationId,
          messageId,
        );
        if (!isCurrent()) return;
        _recheckTask(taskId);
        await _recordAgentReplyNotice(
          generation,
          conversationId,
          messageId,
          _agentReplyNoticeFor(error),
        );
      }
    } on AiException catch (error) {
      if (_isCurrentRequest(generation, conversationId)) {
        await _retainRestoredPartial(
          continuationMessageId,
          conversationId,
          messageId,
        );
        if (!isCurrent()) return;
        _clearStreamingReply();
        await _recordAgentReplyNotice(
          generation,
          conversationId,
          messageId,
          _agentReplyNoticeFor(error),
        );
      }
      if (isCurrent()) _recheckTask(taskId);
    } catch (_) {
      if (_isCurrentRequest(generation, conversationId)) {
        _recheckTask(taskId);
        await _retainRestoredPartial(
          continuationMessageId,
          conversationId,
          messageId,
        );
        if (!isCurrent()) return;
        _clearStreamingReply();
        await _recordAgentReplyNotice(
          generation,
          conversationId,
          messageId,
          '暂时没能接回这次任务。稍后重新打开会话看看。',
        );
      }
    } finally {
      if (mounted && generation == _requestGeneration) {
        setState(() {
          _isGenerating = false;
          _isContinuingReply = false;
          _continuingReplyId = null;
          _pendingContinuationMessageId = null;
        });
        if (_activeCapabilityTaskId == taskId) {
          _activeCapabilityTaskId = null;
        }
        _pendingReplyParentId = null;
        _clearStreamingReply();
      }
      if (paused || cancelled || waitingForInput || completedText != null) {
        _releaseCapabilityTaskLease(taskId);
      }
      if (waitingForInput && _isCurrentRequest(generation, conversationId)) {
        _showContinueForWaitingTask(
          conversationId,
          messageId,
          continuationMessageId,
        );
      }
      if (mounted && generation == _requestGeneration) {
        if (waitingForInput || paused || cancelled) {
          _releaseDeferredFollowUps();
        } else {
          unawaited(_dispatchLateAgentContinuations());
        }
      }
    }
  }

  Future<void> _retainRestoredPartial(
    String? answerId,
    String conversationId,
    String messageId,
  ) async {
    final answer = _conversation?.nodeById(answerId ?? '');
    if (answer == null) {
      await _savePartialAgentReply(
        conversationId: conversationId,
        parentMessageId: messageId,
      );
      return;
    }
    if (!answer.isIncomplete || answer.parentMessageId != messageId) return;
    final partial = _streamingReplyBuffer.toString();
    if (partial.isEmpty && _agentProcessDetails.isEmpty) return;
    await _updateIncompleteReply(
      answer.id,
      mergeChatAssistantContinuation(answer.text, partial),
      isIncomplete: true,
      agentProcessSummary: _agentProcessSummary(),
      agentProcessStatus: 'checking',
      agentWebSources: _agentWebSources,
    );
  }

  void _showContinueForWaitingTask(
    String conversationId,
    String parentId,
    String? answerId,
  ) {
    if (answerId != null || !mounted || _conversation?.id != conversationId)
      return;
    setState(() {
      _stoppedEmptyReplyConversationId = conversationId;
      _stoppedEmptyReplyParentId = parentId;
    });
  }

  List<Map<String, Object?>> _taskArtifacts(Object? value) => value is List
      ? _distinctTaskArtifacts(
          value.whereType<Map>().map(Map<String, Object?>.from),
        )
      : const [];

  List<Map<String, Object?>> _placeImages(
    Iterable<Map<String, Object?>> items,
    int? offset,
  ) => [
    for (final item in items)
      if (item['media_type']?.toString().startsWith('image/') == true &&
          offset != null)
        {...item, 'image_offset': item['image_offset'] ?? offset}
      else
        item,
  ];

  void _prefetchArtifactImages(List<Map<String, Object?>> artifacts) {
    for (final artifact in artifacts) {
      if (artifact['media_type']?.toString().startsWith('image/') != true) {
        continue;
      }
      final taskId = artifact['task_id']?.toString() ?? '';
      final id = artifact['id']?.toString() ?? '';
      if (taskId.isEmpty || id.isEmpty) continue;
      unawaited(
        CapabilityCloudSync.instance
            .downloadTaskArtifact(taskId, id, cacheImage: true)
            .then<void>((_) {}, onError: (Object _) {}),
      );
    }
  }

  // Keep resource bytes separate from the model's Markdown presentation.
  Map<String, String>? _taskSkillFiles(Object? value) {
    if (value == null) return null;
    if (value is! Map) throw const FormatException('技能文件格式无效');
    final files = <String, String>{};
    for (final entry in value.entries) {
      final path = entry.key;
      final encoded = entry.value;
      if (path is! String ||
          encoded is! String ||
          path.isEmpty ||
          path.startsWith('/') ||
          path.contains('\\') ||
          path.contains(':') ||
          path.contains(RegExp(r'[\x00-\x1f\x7f]')) ||
          path
              .split('/')
              .any((part) => part.isEmpty || part == '.' || part == '..')) {
        throw const FormatException('技能文件路径或内容无效');
      }
      base64.decode(encoded);
      if (path != 'SKILL.md') files[path] = encoded;
    }
    return files;
  }

  // The history write can be slow. Show the exact same record synchronously
  // and leave the write on the existing transactional queue.
  bool _publishLocalPause(AiConversationRecord updated, String? status) {
    if (status != 'stopped' || _localPause == null || !_isGenerating) {
      return false;
    }
    setState(() {
      _conversation = updated;
      _messages
        ..clear()
        ..addAll(updated.messages);
      _isGenerating = false;
      _isContinuingReply = false;
      _continuingReplyId = null;
      _clearStreamingReply();
    });
    return true;
  }

  Future<bool> _appendAssistantReply(
    String reply, {
    String? parentMessageId,
    String? agentTaskId,
    bool clearAgentTaskId = false,
    bool isIncomplete = false,
    List<Map<String, Object?>> outputArtifacts = const [],
    String? skillDocument,
    Map<String, String>? skillFiles,
    CreatedSkillReceipt? createdSkill,
    String? agentSessionId,
    String? agentSnapshotId,
    String? agentProcessSummary,
    String? agentProcessStatus,
    List<AiChatWebSource> agentWebSources = const [],
    List<ReadingCompanionEvidence> readingEvidence = const [],
    List<AgentResultCardData> resultCards = const [],
    String? bookSearchId,
  }) async {
    if (!mounted) return false;
    final savedSkill = isIncomplete ? null : createdSkill;
    final content = savedSkill?.messageText ?? reply.trimRight();
    final durationMs = _finishAgentReasoningClock();
    final activeProcess = _agentStreamPresentation.value;
    if (isIncomplete && activeProcess.images.isNotEmpty) {
      outputArtifacts = _distinctTaskArtifacts([
        ...outputArtifacts,
        ...activeProcess.images,
      ]);
    }
    final searchId = bookSearchId ?? activeProcess.bookSearchId;
    final processDetails = settleChatProcessDetails(
      _agentProcessDetails,
      status: agentProcessStatus ?? (isIncomplete ? 'stopped' : 'completed'),
    );
    final hasProcess =
        (isIncomplete && agentProcessStatus != null) ||
        processDetails.isNotEmpty ||
        activeProcess.events.isNotEmpty ||
        activeProcess.currentStep.isNotEmpty ||
        durationMs > 0;
    final current = _conversation;
    if ((content.isEmpty &&
            !hasProcess &&
            searchId == null &&
            resultCards.isEmpty &&
            outputArtifacts.isEmpty &&
            !readingEvidence.any((source) => source.showsAsA2ui)) ||
        current == null) {
      _clearStreamingReply();
      return false;
    }
    final parentId = parentMessageId ?? current.messages.lastOrNull?.id;
    if (parentId == null) return false;
    final replyTaskId = clearAgentTaskId
        ? null
        : agentTaskId ?? current.nodeById(parentId)?.agentTaskId;
    final parent = current.nodeById(parentId);
    CapabilityDraft? skillDraft;
    try {
      skillDraft = isIncomplete || savedSkill != null
          ? null
          : await _skillDraftFromReply(
              current.nodeById(parentId),
              content,
              skillDocument: skillDocument,
              skillFiles: skillFiles,
            );
      if (skillDraft != null) {
        await CapabilityStore.instance.stageSkillPreview(skillDraft);
      }
    } catch (_) {
      // Keep the completed assistant reply if its skill preview cannot be read.
      _showReplyError('回复已完成，但技能预览未能读取；请重新生成。');
      skillDraft = null;
    }
    final authoredSkill = savedSkill != null || skillDraft != null;
    final resolvedStatus = authoredSkill ? 'completed' : agentProcessStatus;
    final now = DateTime.now();
    var updated = current
        .appendAnswerVersion(
          parentId,
          AiConversationMessage(
            text: content,
            isUser: false,
            parentMessageId: parentId,
            workId: current.nodeById(parentId)?.workId,
            problemAttemptStageId: current
                .nodeById(parentId)
                ?.problemAttemptStageId,
            createdAt: now,
            isIncomplete: isIncomplete,
            agentTaskId: replyTaskId,
            agentSessionId: agentSessionId,
            agentSnapshotId: agentSnapshotId,
            agentProcessSummary: authoredSkill
                ? '已完成'
                : (hasProcess ? agentProcessSummary : null),
            agentProcessDetails: processDetails,
            agentProcessDurationMs: hasProcess ? durationMs : null,
            agentProcessStatus: authoredSkill || hasProcess
                ? resolvedStatus ??
                      (activeProcess.completed
                          ? 'completed'
                          : isIncomplete
                          ? 'stopped'
                          : 'failed')
                : null,
            agentProcessExpanded: content.isNotEmpty && activeProcess.expanded,
            agentWebSources: agentWebSources,
            readingEvidence: readingEvidence,
            agentResultCards: resultCards,
            materialEvidence: activeProcess.materialEvidence,
            bookSearchId: searchId,
            capabilityMetadata:
                savedSkill?.toMessageMetadata() ??
                (skillDraft == null
                    ? null
                    : {
                        'type': 'draft',
                        'draft_id': skillDraft.id,
                        'name': skillDraft.name,
                        'kind': skillDraft.kind.name,
                      }),
            outputArtifacts:
                savedSkill?.visibleArtifacts(outputArtifacts) ??
                outputArtifacts,
            agentClarification: _savedQuestionPresentation(
              parent,
              agentTaskId ?? parent?.agentTaskId,
            ),
          ),
        )
        .copyWith(updatedAt: now);
    if (!isIncomplete && (clearAgentTaskId || replyTaskId != null)) {
      updated = updated.copyWith(
        nodes: updated.nodes
            .map(
              (node) =>
                  node.id == parentId &&
                      (clearAgentTaskId || node.agentTaskId == replyTaskId)
                  ? node.copyWith(
                      clearAgentTaskId: true,
                      agentTaskPending: false,
                      agentReplyNotice: resolvedStatus == 'failed'
                          ? '这次任务没有完成，请稍后再试。'
                          : '',
                    )
                  : node,
            )
            .toList(growable: false),
      );
    }
    final shown = _publishLocalPause(updated, resolvedStatus);
    try {
      await _historyService.saveTransactional(updated);
    } catch (error) {
      if (mounted && _conversation?.id == current.id) {
        _showReplyError('回复保存失败，请重试：$error');
      }
      return false;
    }
    if (!shown && mounted && _conversation?.id == current.id) {
      setState(() {
        _conversation = updated;
        _messages
          ..clear()
          ..addAll(updated.messages);
        if (authoredSkill) {
          _pendingSkillDraftReview = null;
          _activeSkillWorkflow = null;
        }
        _clearStreamingReply();
      });
    }
    if (savedSkill != null) unawaited(_refreshCreatedSkills());
    final deliveredTask = agentTaskId ?? parent?.agentTaskId;
    if (!isIncomplete &&
        resolvedStatus == 'completed' &&
        !updated.isReadingCompanion &&
        outputArtifacts.isEmpty &&
        resultCards.isEmpty &&
        savedSkill == null &&
        skillDraft == null &&
        searchId == null &&
        agentSnapshotId != null &&
        deliveredTask != null) {
      unawaited(
        CapabilityCloudSync.instance.acknowledgeTaskDelivery(
          deliveredTask,
          agentSnapshotId,
        ),
      );
    }
    final bookId =
        updated.bookId ??
        (_selectedReadingTaskBookName.trim() == updated.bookName.trim()
            ? _selectedReadingTaskBookId
            : null);
    _rememberReadingTask(bookId, updated);
    if (!isIncomplete) {
      final answer = updated.messages.lastOrNull;
      if (answer != null &&
          !answer.isUser &&
          answer.parentMessageId == parentId) {
        unawaited(_sidebarStatus.recordCompleted(updated, answer));
      }
      _finishPendingAnnotationBatch(updated.id, parentId);
      _maybeGenerateConversationTitle(updated, parentId, content);
    }
    return true;
  }

  Future<bool> _updateIncompleteReply(
    String messageId,
    String text, {
    required bool isIncomplete,
    String? agentTaskId,
    bool clearAgentTaskId = false,
    List<Map<String, Object?>>? outputArtifacts,
    String? skillDocument,
    Map<String, String>? skillFiles,
    CreatedSkillReceipt? createdSkill,
    String? agentSessionId,
    String? agentSnapshotId,
    String? agentProcessSummary,
    String? agentProcessStatus,
    List<AiChatWebSource>? agentWebSources,
    List<ReadingCompanionEvidence>? readingEvidence,
    List<AgentResultCardData> resultCards = const [],
    String? bookSearchId,
  }) async {
    if (!mounted) return false;
    final current = _conversation;
    final answer = current?.nodeById(messageId);
    final savedSkill = isIncomplete ? null : createdSkill;
    final content = savedSkill?.messageText ?? text.trimRight();
    final durationMs = _finishAgentReasoningClock();
    final activeProcess = _agentStreamPresentation.value;
    final searchId = bookSearchId ?? activeProcess.bookSearchId;
    final hasActiveProcess =
        agentProcessSummary != null ||
        activeProcess.details.isNotEmpty ||
        activeProcess.events.isNotEmpty;
    final processDetails = settleChatProcessDetails([
      ...?answer?.agentProcessDetails,
      if (hasActiveProcess) ..._agentProcessDetails,
    ], status: agentProcessStatus ?? (isIncomplete ? 'stopped' : 'completed'));
    if (current == null ||
        answer == null ||
        answer.isUser ||
        !answer.isIncomplete ||
        (content.trim().isEmpty &&
            !(isIncomplete && agentProcessStatus != null) &&
            processDetails.isEmpty &&
            searchId == null &&
            resultCards.isEmpty &&
            answer.agentResultCards.isEmpty &&
            (outputArtifacts ?? answer.outputArtifacts).isEmpty &&
            !(readingEvidence ?? answer.readingEvidence).any(
              (source) => source.showsAsA2ui,
            ))) {
      return false;
    }
    final replyTaskId = clearAgentTaskId
        ? null
        : agentTaskId ??
              current.nodeById(answer.parentMessageId ?? '')?.agentTaskId ??
              answer.agentTaskId;
    final parent = current.nodeById(answer.parentMessageId ?? '');
    CapabilityDraft? skillDraft;
    outputArtifacts = _distinctTaskArtifacts([
      ...?outputArtifacts,
      if (isIncomplete) ...activeProcess.images,
      ...answer.outputArtifacts,
    ]);
    if (!isIncomplete && savedSkill == null) {
      skillDraft = await _skillDraftFromReply(
        current.nodeById(answer.parentMessageId ?? ''),
        content,
        skillDocument: skillDocument,
        skillFiles: skillFiles,
      );
      if (skillDraft != null) {
        try {
          await CapabilityStore.instance.stageSkillPreview(skillDraft);
        } catch (_) {
          _showReplyError('回复已完成，但技能预览未能读取；请重新生成。');
          skillDraft = null;
        }
      }
    }
    final authoredSkill = savedSkill != null || skillDraft != null;
    final resolvedStatus = authoredSkill ? 'completed' : agentProcessStatus;
    final now = DateTime.now();
    var updated = current.copyWith(
      nodes: current.nodes
          .map(
            (node) => node.id == messageId
                ? node.copyWith(
                    text: content,
                    isIncomplete: isIncomplete,
                    agentTaskId: replyTaskId,
                    agentSessionId: agentSessionId ?? answer.agentSessionId,
                    agentSnapshotId: agentSnapshotId ?? answer.agentSnapshotId,
                    agentProcessSummary: authoredSkill
                        ? '已完成'
                        : (agentProcessSummary ?? answer.agentProcessSummary),
                    agentProcessDetails: processDetails,
                    agentProcessDurationMs: hasActiveProcess
                        ? (answer.agentProcessDurationMs ?? 0) + durationMs
                        : answer.agentProcessDurationMs,
                    agentProcessStatus:
                        resolvedStatus ??
                        (hasActiveProcess
                            ? activeProcess.completed
                                  ? 'completed'
                                  : isIncomplete
                                  ? 'stopped'
                                  : 'failed'
                            : answer.agentProcessStatus),
                    agentProcessExpanded:
                        content.isNotEmpty && activeProcess.expanded,
                    agentWebSources: agentWebSources ?? answer.agentWebSources,
                    readingEvidence: readingEvidence ?? answer.readingEvidence,
                    agentResultCards: _resultCardsForContinuedReply(
                      answer,
                      content,
                      resultCards,
                    ),
                    materialEvidence: activeProcess.materialEvidence.isNotEmpty
                        ? activeProcess.materialEvidence
                        : answer.materialEvidence,
                    bookSearchId: searchId,
                    outputArtifacts:
                        savedSkill?.visibleArtifacts(
                          outputArtifacts ?? answer.outputArtifacts,
                        ) ??
                        outputArtifacts ??
                        answer.outputArtifacts,
                    agentClarification: _savedQuestionPresentation(
                      parent,
                      agentTaskId ?? parent?.agentTaskId ?? answer.agentTaskId,
                    ),
                    capabilityMetadata:
                        savedSkill?.toMessageMetadata() ??
                        (skillDraft == null
                            ? answer.capabilityMetadata
                            : {
                                'type': 'draft',
                                'draft_id': skillDraft.id,
                                'name': skillDraft.name,
                                'kind': skillDraft.kind.name,
                              }),
                  )
                : node,
          )
          .toList(growable: false),
      updatedAt: now,
    );
    if (!isIncomplete && (clearAgentTaskId || replyTaskId != null)) {
      updated = updated.copyWith(
        nodes: updated.nodes
            .map(
              (node) =>
                  node.id == answer.parentMessageId &&
                      (clearAgentTaskId || node.agentTaskId == replyTaskId)
                  ? node.copyWith(
                      clearAgentTaskId: true,
                      agentTaskPending: false,
                      agentReplyNotice: resolvedStatus == 'failed'
                          ? '这次任务没有完成，请稍后再试。'
                          : '',
                    )
                  : node,
            )
            .toList(growable: false),
      );
    }
    final shown = _publishLocalPause(updated, resolvedStatus);
    try {
      await _historyService.saveTransactional(updated);
    } catch (error) {
      if (mounted && _conversation?.id == current.id) {
        _showReplyError('回复保存失败，请重试：$error');
      }
      return false;
    }
    if (!shown && mounted && _conversation?.id == current.id) {
      setState(() {
        _conversation = updated;
        _messages
          ..clear()
          ..addAll(updated.messages);
        _clearStreamingReply();
      });
    }
    final bookId = updated.bookId;
    _rememberReadingTask(bookId, updated);
    if (answer.isIncomplete && !isIncomplete) {
      final completed = updated.nodeById(answer.id);
      if (completed != null) {
        unawaited(_sidebarStatus.recordCompleted(updated, completed));
      }
      _finishPendingAnnotationBatch(updated.id, answer.parentMessageId);
      if (mounted && _conversation?.id == current.id && authoredSkill) {
        setState(() {
          _pendingSkillDraftReview = null;
          _activeSkillWorkflow = null;
        });
      }
      _maybeGenerateConversationTitle(updated, answer.parentMessageId, content);
    }
    if (savedSkill != null) unawaited(_refreshCreatedSkills());
    return true;
  }

  void _maybeGenerateConversationTitle(
    AiConversationRecord record,
    String? parentMessageId,
    String answer,
  ) {
    if (record.titleRevision != 0 || parentMessageId == null) return;
    final firstQuestion = record.nodes
        .where(
          (message) =>
              message.isUser &&
              !message.isDeletedMarker &&
              message.parentMessageId == null,
        )
        .firstOrNull;
    if (firstQuestion == null || firstQuestion.id != parentMessageId) return;
    unawaited(_generateConversationTitle(record, firstQuestion, answer));
  }

  Future<void> _generateConversationTitle(
    AiConversationRecord record,
    AiConversationMessage question,
    String answer,
  ) async {
    final expectedTitle = record.title;
    try {
      final started = await _historyService.beginAutoTitleGeneration(
        record.id,
        expectedTitle: expectedTitle,
      );
      if (started == null) return;
      final title = await AiService().generateConversationTitle(
        userMessage: question.text.trim().isNotEmpty
            ? question.text
            : question.capabilityMetadata?['name']?.toString() ?? '能力任务',
        assistantMessage: answer,
      );
      if (title == null) return;
      final titled = await _historyService.completeAutoTitleGeneration(
        record.id,
        expectedTitle: expectedTitle,
        title: title,
      );
      if (titled == null) return;

      final visible = _conversation;
      if (mounted && visible?.id == record.id) {
        final current = visible!.copyWith(
          title: titled.title,
          titleRevision: titled.titleRevision,
        );
        setState(() => _conversation = current);
        final bookId = current.bookId;
        _rememberReadingTask(bookId, current);
      } else {
        final bookId = titled.bookId;
        _rememberReadingTask(bookId, titled);
      }
    } catch (_) {
      // Title generation is best-effort and must not affect the saved reply.
    }
  }

  void _clearEmptyStoppedReply() {
    _stoppedEmptyReplyConversationId = null;
    _stoppedEmptyReplyParentId = null;
  }

  void _showReplyError(String message) {
    if (!mounted) return;
    final parent = _pendingReplyParentId;
    final conversationId = _conversation?.id;
    if (_isGenerating && parent != null && conversationId != null) {
      unawaited(
        _recordAgentReplyNotice(
          _requestGeneration,
          conversationId,
          parent,
          message,
        ),
      );
      return;
    }
    AppToast.show(context, message);
  }

  String _agentReplyNoticeFor(Object error) {
    if (error is _AgentTaskFailure) {
      return agentTaskFailureNotice(
        details: [error.message, error.details ?? ''].join('\n'),
        code: error.errorCode,
        isImageGeneration: error.isImageGeneration,
      );
    }
    return agentTaskFailureNotice(details: error.toString());
  }

  Future<void> _recordAgentReplyNotice(
    int generation,
    String conversationId,
    String questionId,
    String message, {
    String? processStatus,
    String? snapshotId,
  }) async {
    if (!_isCurrentRequest(generation, conversationId)) return;
    final current = _conversation!;
    final updated = withReplyStatus(
      current,
      questionId,
      message,
      processStatus: processStatus,
      snapshotId: snapshotId,
    );
    if (identical(updated, current)) return;
    setState(() {
      _conversation = updated;
      _messages
        ..clear()
        ..addAll(updated.messages);
    });
    try {
      await _historyService.saveTransactional(updated);
      if (_isCurrentRequest(generation, conversationId) &&
          identical(_conversation, updated)) {
        _rememberReadingTask(updated.bookId, updated);
      }
    } on Object {
      // Keep the message visible in the current conversation if storage fails.
    }
  }

  VoidCallback? get _continueAction {
    final current = _conversation;
    final pending = _localPause;
    if (pending != null && !_sendLocked && _editingQuestion == null) {
      return () {
        if (identical(_localPause, pending)) setState(pending.resume);
      };
    }
    if (_isGenerating ||
        current == null ||
        _editingQuestion != null ||
        _sendLocked ||
        _pausePending) {
      return null;
    }
    final last = current.messages.lastOrNull;
    if (last == null) return null;
    final parentId = last.isUser ? last.id : last.parentMessageId;
    if (parentId == null) return null;
    final parent = current.nodeById(parentId);
    if (parent == null ||
        parent.agentClarification?['status'] == 'cancelled' ||
        _stoppingTaskIds.contains(parent.agentTaskId)) {
      return null;
    }
    if (!last.isUser && last.isIncomplete) {
      return () => unawaited(_continueIncompleteReply(last.id));
    }
    if (last.isUser &&
        _stoppedEmptyReplyConversationId == current.id &&
        _stoppedEmptyReplyParentId == parentId) {
      return () => unawaited(_continueStoppedReply(parentMessageId: parentId));
    }
    return null;
  }

  void _sendFromComposer() {
    final pause = _localPause;
    if (pause == null) {
      unawaited(_sendMessage());
      return;
    }
    // The draft stays editable until the preceding turn has a checkpoint.
    // Never submit text or attachments added after the tap.
    final draft = (
      text: _composerController.messageText,
      capability: _composerController.messageMetadata(),
      explicit: _composerController.hasExplicitCapability,
      annotations: List.of(_annotations),
      attachments: List.of(_attachments),
      batch: _pendingAnnotationBatch,
    );
    setState(() {
      pause.followUp(() {
        unawaited(_sendMessage(submittedDraft: draft, allowSchedule: false));
      });
    });
  }

  Future<void> _stopReply() async {
    final previous = _localPause;
    if (previous != null) {
      setState(previous.hold);
      return;
    }
    Future<String?>? confirmation;
    if (!_isGenerating || _pausePending) return;
    if (_agentClarification.value?.questionPanel == true) {
      unawaited(_pauseAgentQuestion());
      return;
    }
    final conversationId = _conversation?.id;
    final replyParentId = _pendingReplyParentId;
    final pendingMessage = replyParentId == null
        ? null
        : _conversation?.nodeById(replyParentId);
    for (final attachment
        in pendingMessage?.attachments ?? const <HomeChatAttachment>[]) {
      _cancelAttachmentPreparation(attachment);
    }
    final remote = _activeRemoteAgentTaskId;
    final capabilityTaskId =
        remote ??
        _activeCapabilityTaskId ??
        (_pendingCapabilityTaskCreationIds.contains(pendingMessage?.agentTaskId)
            ? pendingMessage?.agentTaskId
            : null);
    final continuationMessageId = _pendingContinuationMessageId;
    final waitingForInlineAction =
        capabilityTaskId != null &&
        _agentClarification.value?.taskId == capabilityTaskId;
    final revision = CapabilityCloudSync.instance.emailSessionRevision.value;
    if (replyParentId == null || conversationId == null) return;
    final stoppedGeneration = ++_requestGeneration;
    final pause = ReplyPauseIntent(conversationId, revision, stoppedGeneration);
    setState(() => _pendingPauses[replyParentId] = pause);
    _taskRecheck?.cancel();
    _progressRead++;
    final abortLocalTurn = _abortActiveAgentTurn;
    _abortActiveAgentTurn = null;
    _activeCapabilityTaskId = null;
    _activeRemoteAgentTaskId = null;
    _activeRemoteAgentConversationId = null;
    if (capabilityTaskId != null) {
      _releaseCapabilityTaskLease(capabilityTaskId);
    }
    if (capabilityTaskId != null && !waitingForInlineAction) {
      _stoppingTaskIds.add(capabilityTaskId);
      unawaited(_sidebarStatus.noteTaskStatus(capabilityTaskId, 'pausing'));
      final taskIsBeingCreated = _pendingCapabilityTaskCreationIds.contains(
        capabilityTaskId,
      );
      if (taskIsBeingCreated) {
        _cancelCapabilityTaskAfterCreateIds.add(capabilityTaskId);
      } else {
        confirmation = _cancelStoppedCapabilityTask(
          capabilityTaskId,
          fresh: remote != null && !_activeRemoteIsResume,
          resuming: remote != null && _activeRemoteIsResume,
          abortLocalTurn: abortLocalTurn,
        );
      }
    } else {
      abortLocalTurn?.call();
    }
    _streamingReplyPublishTimer?.cancel();
    final partialReply = _streamingReply.value;
    String? status;
    try {
      await _finishStoppedReply(
        partialReply,
        conversationId: conversationId,
        parentMessageId: replyParentId,
        continuationMessageId: continuationMessageId,
        stoppedGeneration: stoppedGeneration,
      );
      status = await confirmation;
      if (confirmation != null &&
          mounted &&
          !_isGenerating &&
          revision == CapabilityCloudSync.instance.emailSessionRevision.value &&
          _conversation?.id == conversationId &&
          _conversation != null &&
          _pendingCapabilityTask(_conversation!)?.agentTaskId ==
              capabilityTaskId) {
        await _resumePendingCapabilityTask(_conversation!);
      }
    } finally {
      final selected = identical(_localPause, pause);
      if (identical(_pendingPauses[replyParentId], pause)) {
        _pendingPauses.remove(replyParentId);
      }
      if (mounted) setState(() {});
      final tip = _conversation?.messages.lastOrNull;
      final complete =
          tip?.parentMessageId == replyParentId &&
          tip?.isIncomplete == false &&
          tip?.isUser == false;
      pause.settle(
        current:
            mounted &&
            !_isGenerating &&
            revision ==
                CapabilityCloudSync.instance.emailSessionRevision.value &&
            _conversation?.id == conversationId &&
            _conversation?.latestUserMessage?.id == replyParentId &&
            (selected ||
                (complete && _requestGeneration == stoppedGeneration + 1)),
        paused:
            !complete &&
            (capabilityTaskId == null ||
                waitingForInlineAction ||
                status == 'paused' ||
                tip?.agentProcessStatus == 'stopped' && status == 'pausing'),
        completed: complete,
        onResume: () => _continueAction?.call(),
      );
    }
  }

  Future<String?> _cancelStoppedCapabilityTask(
    String taskId, {
    VoidCallback? abortLocalTurn,
    bool fresh = false,
    bool resuming = false,
  }) async {
    final cloud = CapabilityCloudSync.instance;
    final revision = cloud.emailSessionRevision.value;
    String? status;
    try {
      final authorization = (await cloud
          .authenticatedHeaders())['Authorization']!;
      status = await requestReplyPause(
        fresh: fresh,
        resuming: resuming,
        read: () =>
            cloud.findTask(taskId, expectedAuthorization: authorization),
        pause: (snapshot) => cloud.cancelTask(
          taskId,
          expectedAuthorization: authorization,
          pauseOnly: true,
          snapshotId: snapshot,
        ),
        sameAccount: () => cloud.emailSessionRevision.value == revision,
      );
      if (!mounted || cloud.emailSessionRevision.value != revision) return null;
      if (status != null) {
        unawaited(_sidebarStatus.noteTaskStatus(taskId, status));
      }
      return status;
    } catch (_) {
      // Recheck the original task before offering to continue it.
      if (mounted && cloud.emailSessionRevision.value == revision) {
        _recheckTask(taskId);
      }
      return null;
    } finally {
      _stoppingTaskIds.remove(taskId);
      if (mounted && cloud.emailSessionRevision.value == revision) {
        setState(() {});
      }
      abortLocalTurn?.call();
    }
  }

  void _leaveReplyRunningInBackground() {
    _releaseDeferredFollowUps();
    _closeInlineQuestion();
    _clearAgentClarification();
    if (!_isGenerating) {
      if (_localPause != null) {
        _localPause!.abandon();
        _requestGeneration++;
      }
      _clearStreamingReply();
      return;
    }
    _requestGeneration++;
    _pendingReplyParentId = null;
    _pendingContinuationMessageId = null;
    _continuingReplyId = null;
    _isContinuingReply = false;
    _activeCapabilityTaskId = null;
    _activeRemoteAgentTaskId = null;
    _activeRemoteAgentConversationId = null;
    _clearStreamingReply();
    if (mounted) setState(() => _isGenerating = false);
  }

  Future<void> _finishStoppedReply(
    String partialReply, {
    required String? conversationId,
    required String? parentMessageId,
    required String? continuationMessageId,
    required int stoppedGeneration,
    String processStatus = 'stopped',
  }) async {
    var answerWasSaved = false;

    if (continuationMessageId != null) {
      final answer = _conversation?.nodeById(continuationMessageId);
      if (answer != null && answer.isIncomplete) {
        answerWasSaved = await _updateIncompleteReply(
          continuationMessageId,
          mergeChatAssistantContinuation(answer.text, partialReply),
          isIncomplete: true,
          clearAgentTaskId: true,
          agentProcessSummary: _agentProcessSummary(),
          agentProcessStatus: processStatus,
          agentWebSources: _agentWebSources,
        );
      }
    } else if (parentMessageId != null) {
      answerWasSaved = await _appendAssistantReply(
        partialReply,
        parentMessageId: parentMessageId,
        clearAgentTaskId: true,
        isIncomplete: true,
        agentProcessSummary: _agentProcessSummary(),
        agentProcessStatus: processStatus,
        agentWebSources: _agentWebSources,
      );
    }
    if (mounted &&
        _requestGeneration == stoppedGeneration &&
        _conversation?.id == conversationId) {
      setState(() {
        _isGenerating = false;
        _clearStreamingReply();
        _continuingReplyId = null;
        _isContinuingReply = false;
        _messages
          ..clear()
          ..addAll(_conversation?.messages ?? const []);
        if (continuationMessageId == null &&
            !answerWasSaved &&
            partialReply.trim().isEmpty &&
            parentMessageId != null) {
          _stoppedEmptyReplyConversationId = conversationId;
          _stoppedEmptyReplyParentId = parentMessageId;
        }
      });
    }
    if (_requestGeneration == stoppedGeneration) {
      _releaseDeferredFollowUps();
      final id = _conversation?.nodeById(parentMessageId ?? '')?.agentTaskId;
      if (id != null &&
          mounted &&
          processStatus == 'stopped' &&
          _localPause == null) {
        _recheckTask(id);
      }
      _pendingReplyParentId = null;
      _pendingContinuationMessageId = null;
    }
  }

  Future<void> _copyReply(AiConversationMessage message) async {
    try {
      await Clipboard.setData(
        ClipboardData(
          text: chatReplyPlainText(
            _conversation ?? AiConversationRecord.empty(),
            message,
          ),
        ),
      );
      if (mounted) AppToast.show(context, '已复制回复');
    } catch (_) {
      _showReplyError('复制失败');
    }
  }

  Future<void> _copySelectedMessageText(String selectedText) async {
    if (selectedText.isEmpty) return;
    try {
      await Clipboard.setData(ClipboardData(text: selectedText));
      if (mounted) AppToast.show(context, '已复制选中文字');
    } catch (_) {
      _showReplyError('复制失败');
    }
  }

  Future<void> _openNotesPanel() async {
    if (_notePanelOpen) return;
    _notePanelOpen = true;
    final conversation = _conversation;
    final bookId = conversation?.bookId ?? _selectedReadingTaskBookId;
    final bookName = conversation?.bookName.trim().isNotEmpty == true
        ? conversation!.bookName
        : bookId == _selectedReadingTaskBookId
        ? _selectedReadingTaskBookName
        : '';
    try {
      await _showKeyboardStableDialog<void>(
        (_) => NoteManagementPage(
          asPanel: true,
          initialBookId: bookId,
          taskId: _readingCompanionOpen
              ? _learningReaderTaskId ?? conversation?.learningTaskId
              : conversation?.learningTaskId ?? _selectedLearningTask?.id,
          initialBookName: bookName,
        ),
        slideFromBottom: true,
        safeArea: false,
        keepLayoutLockedAfterClose: true,
      );
    } finally {
      _notePanelOpen = false;
      _releaseKeyboardOverlayLayoutLockSafely();
    }
  }

  Future<void> _shareReply(AiConversationMessage message) async {
    final record = _conversation;
    if (record == null) return;
    final rounds = <_ChatShareRound>[];
    for (final answer in record.messages.where((item) => !item.isUser)) {
      final question = record.nodeById(answer.parentMessageId ?? '');
      if (question == null || !question.isUser || answer.isIncomplete) continue;
      final questionText = question.isQuestionAnswer
          ? '补充回答'
          : presentChatMessage(record, question).text.trim();
      final answerText = chatReplyPlainText(record, answer).trim();
      if (questionText.isEmpty || answerText.isEmpty) continue;
      rounds.add(
        _ChatShareRound(
          messageId: answer.id,
          question: questionText,
          answer: answerText,
          sources: answer.agentWebSources,
        ),
      );
    }
    if (!rounds.any((round) => round.messageId == message.id)) return;
    final selected = <String>{message.id};
    final previewKeys = <int, GlobalKey>{};
    final preferences = await SharedPreferences.getInstance();
    var storageKey = 'chat-share.${record.id}.${message.id}';
    var shareId = preferences.getString('$storageKey.id');
    var shareUrl = preferences.getString('$storageKey.url');
    var busy = false;
    final revokedShareIds = <String>{};
    final existingSharesFuture = CapabilityCloudSync.instance.listChatShares();
    if (shareId != null) {
      try {
        await CapabilityCloudSync.instance.associateChatShare(
          shareId,
          conversationId: record.id,
        );
      } on Object {
        // Deletion retries association before revoking this conversation's shares.
      }
    }
    if (!mounted) return;

    List<_ChatShareRound> selectedRounds() => rounds
        .where((round) => selected.contains(round.messageId))
        .toList(growable: false);

    List<_ChatShareRound> previewRounds() {
      const maxAnswerCharacters = 4200;
      final result = <_ChatShareRound>[];
      for (final round in selectedRounds()) {
        final parts = _splitShareAnswer(round.answer, maxAnswerCharacters);
        for (var index = 0; index < parts.length; index++) {
          result.add(
            _ChatShareRound(
              messageId: round.messageId,
              question: index == 0 ? round.question : '${round.question}（续）',
              answer: parts[index],
              sources: index == parts.length - 1 ? round.sources : const [],
            ),
          );
        }
      }
      return result;
    }

    List<List<_ChatShareRound>> previewPages() {
      final pages = <List<_ChatShareRound>>[];
      var current = <_ChatShareRound>[];
      var characters = 0;
      for (final round in previewRounds()) {
        final length = round.question.length + round.answer.length;
        if (current.isNotEmpty && characters + length > 4800) {
          pages.add(current);
          current = <_ChatShareRound>[];
          characters = 0;
        }
        current.add(round);
        characters += length;
      }
      if (current.isNotEmpty) pages.add(current);
      return pages;
    }

    Future<void> shareImages() async {
      final directory = await getTemporaryDirectory();
      final pixelRatio = MediaQuery.devicePixelRatioOf(context).clamp(1.5, 2.5);
      final files = <XFile>[];
      final pages = previewPages();
      for (var index = 0; index < pages.length; index++) {
        final boundary = previewKeys[index]?.currentContext?.findRenderObject();
        if (boundary is! RenderRepaintBoundary) continue;
        final image = await boundary.toImage(pixelRatio: pixelRatio);
        final data = await image.toByteData(format: ImageByteFormat.png);
        image.dispose();
        if (data == null) continue;
        final file = File(
          '${directory.path}${Platform.pathSeparator}xiaoqi-share-${message.id}-${index + 1}.png',
        );
        await file.writeAsBytes(data.buffer.asUint8List(), flush: true);
        files.add(XFile(file.path, mimeType: 'image/png'));
      }
      if (files.isEmpty) throw StateError('长图生成失败');
      await SharePlus.instance.share(
        ShareParams(files: files, text: '来自 π 的问答'),
      );
    }

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) => StatefulBuilder(
        builder: (context, setSheetState) {
          Future<void> run(Future<void> Function() action) async {
            if (busy) return;
            setSheetState(() => busy = true);
            try {
              await action();
            } catch (error) {
              if (mounted) AppToast.show(this.context, '分享失败，请重试');
            } finally {
              if (sheetContext.mounted) setSheetState(() => busy = false);
            }
          }

          return SafeArea(
            child: Material(
              color: Colors.white,
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(24),
              ),
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  20,
                  14,
                  20,
                  20 + MediaQuery.viewInsetsOf(context).bottom,
                ),
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Center(
                        child: Container(
                          width: 36,
                          height: 4,
                          decoration: BoxDecoration(
                            color: const Color(0xFFD4D7DC),
                            borderRadius: BorderRadius.circular(4),
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),
                      const Text(
                        '选择要分享的问答',
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 8),
                      for (final round in rounds)
                        CheckboxListTile(
                          value: selected.contains(round.messageId),
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          controlAffinity: ListTileControlAffinity.leading,
                          title: Text(
                            round.question,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          onChanged: busy
                              ? null
                              : (checked) {
                                  if (checked != true && selected.length == 1) {
                                    return;
                                  }
                                  setSheetState(() {
                                    checked == true
                                        ? selected.add(round.messageId)
                                        : selected.remove(round.messageId);
                                    final ids = selected.toList()..sort();
                                    storageKey =
                                        'chat-share.${record.id}.${ids.join('-')}';
                                    shareId = preferences.getString(
                                      '$storageKey.id',
                                    );
                                    shareUrl = preferences.getString(
                                      '$storageKey.url',
                                    );
                                  });
                                },
                        ),
                      if (shareUrl != null) ...[
                        const SizedBox(height: 4),
                        SelectableText(
                          shareUrl!,
                          style: const TextStyle(
                            color: Color(0xFF3158D8),
                            fontSize: 13,
                          ),
                        ),
                      ],
                      FutureBuilder<List<Map<String, dynamic>>>(
                        future: existingSharesFuture,
                        builder: (context, snapshot) {
                          if (!snapshot.hasData) {
                            if (snapshot.hasError) {
                              return const Padding(
                                padding: EdgeInsets.only(top: 8),
                                child: Text(
                                  '已有链接暂时无法读取',
                                  style: TextStyle(
                                    color: Color(0xFF858A92),
                                    fontSize: 12,
                                  ),
                                ),
                              );
                            }
                            return const SizedBox.shrink();
                          }
                          final existing = snapshot.data!
                              .where((item) {
                                final linkedConversation =
                                    item['conversation_id']?.toString().trim();
                                return linkedConversation == record.id ||
                                    linkedConversation == null ||
                                    linkedConversation.isEmpty;
                              })
                              .where(
                                (item) => !revokedShareIds.contains(
                                  item['id']?.toString(),
                                ),
                              )
                              .toList(growable: false);
                          if (existing.isEmpty) return const SizedBox.shrink();
                          return Padding(
                            padding: const EdgeInsets.only(top: 12),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text(
                                  '已有公开链接',
                                  style: TextStyle(
                                    color: Color(0xFF62666D),
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                for (final item in existing)
                                  ListTile(
                                    dense: true,
                                    contentPadding: EdgeInsets.zero,
                                    title: SelectableText(
                                      item['url']?.toString() ?? '',
                                      style: const TextStyle(fontSize: 12),
                                    ),
                                    subtitle: Text(
                                      item['conversation_id'] == record.id
                                          ? '本会话'
                                          : '旧链接，未关联会话',
                                      style: const TextStyle(fontSize: 11),
                                    ),
                                    trailing: Wrap(
                                      spacing: 0,
                                      children: [
                                        IconButton(
                                          tooltip: '复制链接',
                                          visualDensity: VisualDensity.compact,
                                          onPressed: busy
                                              ? null
                                              : () => run(() async {
                                                  await Clipboard.setData(
                                                    ClipboardData(
                                                      text:
                                                          item['url']
                                                              ?.toString() ??
                                                          '',
                                                    ),
                                                  );
                                                  if (mounted) {
                                                    AppToast.show(
                                                      this.context,
                                                      '链接已复制',
                                                    );
                                                  }
                                                }),
                                          icon: const Icon(
                                            Icons.copy_outlined,
                                            size: 18,
                                          ),
                                        ),
                                        IconButton(
                                          tooltip: '撤销链接',
                                          visualDensity: VisualDensity.compact,
                                          onPressed: busy
                                              ? null
                                              : () => run(() async {
                                                  final id = item['id']
                                                      ?.toString();
                                                  if (id == null) return;
                                                  await CapabilityCloudSync
                                                      .instance
                                                      .revokeChatShare(id);
                                                  revokedShareIds.add(id);
                                                  if (shareId == id) {
                                                    await preferences.remove(
                                                      '$storageKey.id',
                                                    );
                                                    await preferences.remove(
                                                      '$storageKey.url',
                                                    );
                                                    shareId = null;
                                                    shareUrl = null;
                                                  }
                                                  if (mounted) {
                                                    AppToast.show(
                                                      this.context,
                                                      '公开链接已撤销',
                                                    );
                                                  }
                                                }),
                                          icon: const Icon(
                                            Icons.link_off_outlined,
                                            size: 18,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                              ],
                            ),
                          );
                        },
                      ),
                      const SizedBox(height: 8),
                      for (final entry in previewPages().indexed)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: RepaintBoundary(
                            key: previewKeys.putIfAbsent(
                              entry.$1,
                              () => GlobalKey(),
                            ),
                            child: _ChatSharePreview(rounds: entry.$2),
                          ),
                        ),
                      if (previewPages().length > 1)
                        Text(
                          '内容较长，将生成 ${previewPages().length} 张清晰图片',
                          style: const TextStyle(
                            color: Color(0xFF70747C),
                            fontSize: 12,
                          ),
                        ),
                      const SizedBox(height: 16),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          _ChatShareAction(
                            icon: Icons.image_outlined,
                            label: '生成长图',
                            enabled: !busy,
                            onTap: () => run(shareImages),
                          ),
                          _ChatShareAction(
                            icon: Icons.link,
                            label: shareUrl == null ? '复制公开链接' : '复制链接',
                            enabled: !busy,
                            onTap: () => run(() async {
                              if (shareUrl == null) {
                                final result = await CapabilityCloudSync
                                    .instance
                                    .createChatShare(
                                      conversationId: record.id,
                                      rounds: [
                                        for (final round in selectedRounds())
                                          round.toJson(),
                                      ],
                                    );
                                shareId = result['id']?.toString();
                                shareUrl = result['url']?.toString();
                                if (shareId == null || shareUrl == null) {
                                  throw StateError('分享链接无效');
                                }
                                await preferences.setString(
                                  '$storageKey.id',
                                  shareId!,
                                );
                                await preferences.setString(
                                  '$storageKey.url',
                                  shareUrl!,
                                );
                              }
                              await Clipboard.setData(
                                ClipboardData(text: shareUrl!),
                              );
                              if (mounted) AppToast.show(this.context, '链接已复制');
                            }),
                          ),
                          _ChatShareAction(
                            icon: Icons.ios_share_outlined,
                            label: '系统分享',
                            enabled: !busy,
                            onTap: () => run(() async {
                              await SharePlus.instance.share(
                                ShareParams(
                                  text:
                                      shareUrl ??
                                      selectedRounds()
                                          .map(
                                            (round) =>
                                                '提问：${round.question}\n\n回答：${round.answer}',
                                          )
                                          .join('\n\n——\n\n'),
                                ),
                              );
                            }),
                          ),
                          if (shareId != null)
                            _ChatShareAction(
                              icon: Icons.link_off,
                              label: '撤销链接',
                              enabled: !busy,
                              destructive: true,
                              onTap: () => run(() async {
                                await CapabilityCloudSync.instance
                                    .revokeChatShare(shareId!);
                                await preferences.remove('$storageKey.id');
                                await preferences.remove('$storageKey.url');
                                if (!sheetContext.mounted) return;
                                setSheetState(() {
                                  shareId = null;
                                  shareUrl = null;
                                });
                                if (mounted)
                                  AppToast.show(this.context, '公开链接已撤销');
                              }),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Future<T?> _showKeyboardStableDialog<T>(
    WidgetBuilder builder, {
    bool slideFromBottom = false,
    bool safeArea = true,
    bool keepLayoutLockedAfterClose = false,
  }) {
    _unlockKeyboardOverlayLayoutAfterImeHides = false;
    if (!_keyboardOverlayLayoutLocked) {
      setState(() => _keyboardOverlayLayoutLocked = true);
    }
    final dialog = showGeneralDialog<T>(
      context: context,
      barrierDismissible: true,
      barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
      barrierColor: const Color(0x70000000),
      transitionDuration: Duration(milliseconds: slideFromBottom ? 320 : 220),
      transitionBuilder: (context, animation, secondaryAnimation, child) {
        final curved = animation.drive(
          CurveTween(curve: Curves.easeInOutCubic),
        );
        if (slideFromBottom) {
          return SlideTransition(
            position: Tween<Offset>(begin: const Offset(0, 1), end: Offset.zero)
                .animate(
                  CurvedAnimation(
                    parent: animation,
                    curve: Curves.easeOutCubic,
                    reverseCurve: Curves.easeInCubic,
                  ),
                ),
            child: child,
          );
        }
        return FadeTransition(
          opacity: curved,
          child: ScaleTransition(
            scale: Tween<double>(begin: 0.96, end: 1).animate(curved),
            child: child,
          ),
        );
      },
      pageBuilder: (dialogContext, animation, secondaryAnimation) {
        final media = MediaQuery.of(dialogContext);
        return MediaQuery(
          data: media.copyWith(
            padding: media.viewPadding,
            viewInsets: EdgeInsets.zero,
          ),
          child: safeArea
              ? SafeArea(child: builder(dialogContext))
              : builder(dialogContext),
        );
      },
    );
    return dialog.whenComplete(() {
      if (keepLayoutLockedAfterClose) return;
      _releaseKeyboardOverlayLayoutLockSafely();
    });
  }

  void _releaseKeyboardOverlayLayoutLockSafely() {
    if (!mounted) return;
    if (_currentKeyboardInset > 0 && !_composerFocusNode.hasFocus) {
      _unlockKeyboardOverlayLayoutAfterImeHides = true;
      return;
    }
    _unlockKeyboardOverlayLayoutAfterImeHides = false;
    if (_keyboardOverlayLayoutLocked) {
      setState(() => _keyboardOverlayLayoutLocked = false);
    }
  }

  Future<void> _showReplyFeedbackForm(_ReplyFeedbackKind kind) async {
    final selectedReasons = <String>{};
    final reasons = kind == _ReplyFeedbackKind.helpful
        ? ['解释清楚', '依据充分', '回答到位', '内容准确', '符合我的需求', '很实用']
        : ['解释不清楚', '依据不足', '没有回答我的问题', '内容有误', '偏离我的需求', '不够实用'];
    await _showKeyboardStableDialog<void>(
      (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          scrollable: true,
          backgroundColor: Colors.white,
          surfaceTintColor: Colors.transparent,
          shape: RoundedRectangleBorder(
            side: const BorderSide(color: Color(0xFFE6E8EC)),
            borderRadius: BorderRadius.circular(18),
          ),
          insetPadding: const EdgeInsets.symmetric(
            horizontal: 20,
            vertical: 24,
          ),
          titlePadding: const EdgeInsets.fromLTRB(20, 16, 12, 0),
          contentPadding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
          title: Row(
            children: [
              Expanded(
                child: Text(
                  kind == _ReplyFeedbackKind.helpful ? '谢谢你的鼓励' : '这条回复哪里需要改进？',
                  style: const TextStyle(
                    color: Color(0xFF24272C),
                    fontSize: 21,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
              IconButton(
                tooltip: '关闭',
                onPressed: () {
                  FocusScope.of(dialogContext).unfocus();
                  Navigator.pop(dialogContext);
                },
                icon: const Icon(Icons.close),
              ),
            ],
          ),
          content: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                kind == _ReplyFeedbackKind.helpful
                    ? '告诉 π，这条回复哪里帮到了你。反馈接收暂未开放，内容不会发送或保存。'
                    : '选择原因，告诉 π 这条回复哪里没有满足你的需要。反馈接收暂未开放，内容不会发送或保存。',
                style: const TextStyle(color: Color(0xFF70747C), height: 1.35),
              ),
              const SizedBox(height: 18),
              Wrap(
                spacing: 7,
                runSpacing: 6,
                children: [
                  for (final reason in reasons)
                    FilterChip(
                      label: Text(reason),
                      selected: selectedReasons.contains(reason),
                      showCheckmark: false,
                      backgroundColor: Colors.white,
                      selectedColor: const Color(0xFF24272C),
                      side: BorderSide(
                        color: selectedReasons.contains(reason)
                            ? const Color(0xFF24272C)
                            : const Color(0xFFD5D8DF),
                      ),
                      shape: const StadiumBorder(),
                      labelStyle: TextStyle(
                        color: selectedReasons.contains(reason)
                            ? Colors.white
                            : const Color(0xFF333741),
                        fontSize: 14,
                      ),
                      onSelected: (selected) => setDialogState(() {
                        if (selected) {
                          selectedReasons.add(reason);
                        } else {
                          selectedReasons.remove(reason);
                        }
                      }),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              TextField(
                minLines: 2,
                maxLines: 5,
                maxLength: 500,
                decoration: const InputDecoration(
                  hintText: '补充说明（选填）',
                  filled: true,
                  fillColor: Colors.white,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.all(Radius.circular(12)),
                    borderSide: BorderSide(color: Color(0xFFD5D8DF)),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.all(Radius.circular(12)),
                    borderSide: BorderSide(color: Color(0xFFD5D8DF)),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.all(Radius.circular(12)),
                    borderSide: BorderSide(color: Color(0xFF24272C)),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: FilledButton(onPressed: null, child: const Text('提交')),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _confirmDeleteReply(AiConversationMessage message) async {
    if (_isDeletingReply || _savingMessageEdit) {
      _showReplyError('删除处理中，请稍后再试');
      return;
    }
    if (_isGenerating ||
        _sendLocked ||
        _isSelectingAnswerVersion ||
        _isSelectingQuestionVersion) {
      _showReplyError('回复处理中，请稍后再删除');
      return;
    }
    _isDeletingReply = true;
    try {
      final current = _conversation;
      final preview = current?.previewDeleteReply(message.id);
      if (current == null || preview == null) return;

      final followUpSummary =
          preview.followUpQuestionCount == 0 && preview.followUpReplyCount == 0
          ? ''
          : '还会删除 ${preview.followUpQuestionCount} 条后续追问和 ${preview.followUpReplyCount} 条后续回复。';
      final title = preview.deletesQuestion ? '删除这一轮？' : '删除这个回复版本？';
      final details = preview.deletesQuestion
          ? '将删除这个提问和它唯一的回复。$followUpSummary'
          : '将删除当前回复及其后续问答。$followUpSummary';
      final confirmed = await _showKeyboardStableDialog<bool>(
        (dialogContext) => AlertDialog(
          backgroundColor: Colors.white,
          surfaceTintColor: Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
            side: const BorderSide(color: Color(0xFFE5E6E8)),
          ),
          titleTextStyle: const TextStyle(
            color: Color(0xFF24272C),
            fontSize: 21,
            fontWeight: FontWeight.w500,
          ),
          contentTextStyle: const TextStyle(
            color: Color(0xFF565B63),
            fontSize: 15,
            height: 1.45,
          ),
          title: Text(title),
          content: Text(details),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('取消'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFF24272C),
                foregroundColor: Colors.white,
              ),
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('删除'),
            ),
          ],
        ),
      );
      if (!mounted || confirmed != true || !identical(_conversation, current)) {
        return;
      }
      if (_isGenerating ||
          _sendLocked ||
          _isSelectingAnswerVersion ||
          _isSelectingQuestionVersion) {
        _showReplyError('回复处理中，请稍后再删除');
        return;
      }

      final updated = current.deleteReplyVersion(
        message.id,
        updatedAt: DateTime.now(),
      );
      if (updated == null) return;
      try {
        if (updated.nodes.isEmpty) {
          await _associateStoredConversationShares(current);
          await CapabilityCloudSync.instance.revokeConversationShares(
            current.id,
          );
          await _historyService.delete([current.id]);
        } else {
          await _historyService.saveTransactional(updated);
        }
      } catch (error) {
        _showReplyError('删除失败，原会话未更改：$error');
        return;
      }
      if (!mounted || _conversation?.id != current.id) return;
      setState(() {
        _conversation = updated;
        _messages
          ..clear()
          ..addAll(updated.messages);
      });
      _rememberReadingTask(updated.bookId, updated);
    } finally {
      _isDeletingReply = false;
    }
  }

  Future<bool> _selectAnswerVersion(String messageId) async {
    if (_isGenerating ||
        _sendLocked ||
        _isDeletingReply ||
        _savingMessageEdit) {
      return false;
    }
    final current = _conversation;
    final answer = current?.nodeById(messageId);
    if (current == null || answer == null || answer.isUser) return false;
    final updated = current
        .selectAnswerVersion(messageId)
        .copyWith(updatedAt: DateTime.now());
    _restoreInlineQuestions(updated);
    _clearEmptyStoppedReply();
    final revision = (_versionSelectionRevisions[current.id] ?? 0) + 1;
    _versionSelectionRevisions[current.id] = revision;
    setState(() {
      _pendingAnswerVersionSaves++;
      _isSelectingAnswerVersion = true;
      _conversation = updated;
      _messages
        ..clear()
        ..addAll(updated.messages);
    });
    unawaited(
      _historyService
          .saveVersionSelection(updated, fallbackRecord: current)
          .then<void>(
            (_) => _finishVersionSelectionSave(answer: true),
            onError: (Object error, StackTrace stackTrace) {
              _finishVersionSelectionSave(answer: true);
              if (!mounted ||
                  _conversation?.id != current.id ||
                  _versionSelectionRevisions[current.id] != revision) {
                return;
              }
              final restored = _historyService.restoreVersionSelection(
                _conversation!,
              );
              setState(() {
                _conversation = restored;
                _messages
                  ..clear()
                  ..addAll(restored.messages);
              });
              _showReplyError('切换回复版本失败，已恢复上次保存的版本：$error');
            },
          ),
    );
    return true;
  }

  Future<bool> _selectQuestionVersion(String messageId) async {
    if (_isGenerating ||
        _sendLocked ||
        _isDeletingReply ||
        _savingMessageEdit) {
      return false;
    }
    final current = _conversation;
    final question = current?.nodeById(messageId);
    if (current == null ||
        question == null ||
        !question.isUser ||
        question.isDeletedMarker) {
      return false;
    }
    final updated = current
        .selectQuestionVersion(messageId)
        .copyWith(updatedAt: DateTime.now());
    _restoreInlineQuestions(updated);
    _clearEmptyStoppedReply();
    final revision = (_versionSelectionRevisions[current.id] ?? 0) + 1;
    _versionSelectionRevisions[current.id] = revision;
    setState(() {
      _pendingQuestionVersionSaves++;
      _isSelectingQuestionVersion = true;
      _conversation = updated;
      _messages
        ..clear()
        ..addAll(updated.messages);
    });
    unawaited(
      _historyService
          .saveVersionSelection(updated, fallbackRecord: current)
          .then<void>(
            (_) => _finishVersionSelectionSave(answer: false),
            onError: (Object error, StackTrace stackTrace) {
              _finishVersionSelectionSave(answer: false);
              if (!mounted ||
                  _conversation?.id != current.id ||
                  _versionSelectionRevisions[current.id] != revision) {
                return;
              }
              final restored = _historyService.restoreVersionSelection(
                _conversation!,
              );
              setState(() {
                _conversation = restored;
                _messages
                  ..clear()
                  ..addAll(restored.messages);
              });
              _showReplyError('切换提问版本失败，已恢复上次保存的版本：$error');
            },
          ),
    );
    return true;
  }

  void _finishVersionSelectionSave({required bool answer}) {
    if (!mounted) return;
    setState(() {
      if (answer) {
        if (_pendingAnswerVersionSaves > 0) _pendingAnswerVersionSaves--;
        _isSelectingAnswerVersion = _pendingAnswerVersionSaves > 0;
      } else {
        if (_pendingQuestionVersionSaves > 0) _pendingQuestionVersionSaves--;
        _isSelectingQuestionVersion = _pendingQuestionVersionSaves > 0;
      }
    });
  }

  Future<void> _regenerateReply(String messageId) async {
    if (_isGenerating ||
        _sendLocked ||
        _isDeletingReply ||
        _savingMessageEdit ||
        _isSelectingAnswerVersion ||
        _isSelectingQuestionVersion) {
      return;
    }
    final current = _conversation;
    if (current == null || !current.isLatestVisibleAnswer(messageId)) return;
    final answer = current.nodeById(messageId);
    final questionId = answer?.parentMessageId;
    if (answer == null || questionId == null) return;
    final path = current.messages;
    final questionIndex = path.indexWhere((item) => item.id == questionId);
    if (questionIndex < 0) return;
    final requestPath = path.take(questionIndex + 1).toList(growable: false);
    final revision = CapabilityCloudSync.instance.emailSessionRevision.value;
    if (!await _ensureEmailSessionForChat() ||
        !mounted ||
        _isGenerating ||
        _sendLocked ||
        revision != CapabilityCloudSync.instance.emailSessionRevision.value ||
        current.id != _conversation?.id ||
        _conversation?.isLatestVisibleAnswer(messageId) != true) {
      return;
    }
    final question = current.nodeById(questionId);
    if (question == null || !question.isUser) return;
    final selection = _selectionFor(current);
    final requestGeneration = ++_requestGeneration;
    final conversationId = current.id;
    _clearEmptyStoppedReply();
    _closeInlineQuestion();
    _pendingReplyParentId = questionId;
    _pendingContinuationMessageId = null;
    _continuingReplyId = null;
    _isContinuingReply = false;
    setState(() {
      _isGenerating = true;
      _messages
        ..clear()
        ..addAll(requestPath);
      _clearStreamingReply();
      _agentStreamPresentation.value = const _AgentStreamPresentation(
        currentStep: '正在思考',
      );
      _followLatestMessage = true;
    });
    try {
      final aiMessages = await _buildAiMessages(requestPath);
      if (!_isCurrentRequest(requestGeneration, conversationId)) return;
      final taskReply = await _runAgentTaskReply(
        generation: requestGeneration,
        conversationId: conversationId,
        question: question,
        history: requestPath,
        aiMessages: aiMessages,
        modelId: selection.modelId,
        reasoningLevel: selection.reasoningLevel.name,
      );
      if (taskReply == null ||
          !_isCurrentRequest(requestGeneration, conversationId)) {
        return;
      }
      await _appendAssistantReply(
        taskReply.reply,
        parentMessageId: questionId,
        clearAgentTaskId: true,
        outputArtifacts: taskReply.artifacts,
        skillDocument: taskReply.skillDocument,
        skillFiles: taskReply.skillFiles,
        createdSkill: taskReply.createdSkill,
        agentSessionId: taskReply.agentSessionId,
        agentSnapshotId: taskReply.agentSnapshotId,
        agentProcessSummary: taskReply.processSummary,
        agentProcessStatus: taskReply.processStatus,
        agentWebSources: taskReply.webSources,
        readingEvidence: taskReply.readingEvidence,
        resultCards: taskReply.resultCards,
        bookSearchId: taskReply.bookSearchId,
      );
    } on TimeoutException {
      if (_isCurrentRequest(requestGeneration, conversationId)) {
        _clearStreamingReply();
        await _recordAgentReplyNotice(
          requestGeneration,
          conversationId,
          question.id,
          '暂时没收到完整回复，已保留进度。',
        );
      }
    } on AiException catch (error) {
      if (_isCurrentRequest(requestGeneration, conversationId)) {
        _clearStreamingReply();
        final restoredQuestion =
            error is _AgentTaskFailure &&
            error.restoreQuestionSubmission &&
            await _restorePausedAgentQuestionAfterSubmissionFailure(
              conversationId,
              question.id,
            );
        await _recordAgentReplyNotice(
          requestGeneration,
          conversationId,
          question.id,
          restoredQuestion
              ? '回答已保留，暂时没有提交成功。点击“继续任务”再试。'
              : _agentReplyNoticeFor(error),
        );
      }
    } catch (error) {
      if (_isCurrentRequest(requestGeneration, conversationId)) {
        _clearStreamingReply();
        await _recordAgentReplyNotice(
          requestGeneration,
          conversationId,
          question.id,
          _agentReplyNoticeFor(error),
        );
      }
    } finally {
      if (mounted && requestGeneration == _requestGeneration) {
        setState(() {
          _isGenerating = false;
          _clearStreamingReply(keepPausedQuestion: true);
          _messages
            ..clear()
            ..addAll(_conversation?.messages ?? const []);
        });
        _pendingReplyParentId = null;
        _pendingContinuationMessageId = null;
        unawaited(_dispatchLateAgentContinuations());
      }
    }
  }

  Future<void> _continueIncompleteReply(String messageId) async {
    final answer = _conversation?.nodeById(messageId);
    final parentMessageId = answer?.parentMessageId;
    if (answer == null || parentMessageId == null || !answer.isIncomplete) {
      return;
    }
    await _continueStoppedReply(
      parentMessageId: parentMessageId,
      messageId: messageId,
    );
  }

  Future<void> _continueStoppedReply({
    required String parentMessageId,
    String? messageId,
  }) async {
    if (_isGenerating ||
        _sendLocked ||
        _pausePending ||
        _isDeletingReply ||
        _savingMessageEdit ||
        _isSelectingAnswerVersion ||
        _isSelectingQuestionVersion) {
      return;
    }
    final current = _conversation;
    if (current == null) return;
    final answer = messageId == null ? null : current.nodeById(messageId);
    if (messageId != null &&
        (answer == null ||
            answer.isUser ||
            !answer.isIncomplete ||
            answer.parentMessageId != parentMessageId)) {
      return;
    }
    final path = current.messages;
    final questionIndex = path.indexWhere(
      (item) => item.id == parentMessageId && item.isUser,
    );
    if (questionIndex < 0) return;
    final question = current.nodeById(parentMessageId);
    if (question == null ||
        !question.isUser ||
        question.agentClarification?['status'] == 'cancelled') {
      return;
    }
    if (_stoppingTaskIds.contains(question.agentTaskId)) {
      await _recordAgentReplyNotice(
        _requestGeneration,
        current.id,
        parentMessageId,
        '正在确认暂停状态',
      );
      return;
    }
    // A second tap may arrive while secure storage is still being read.
    // Bind that tap to this visit, before starting any new model request.
    final intent = ReplyPauseIntent(
      current.id,
      CapabilityCloudSync.instance.emailSessionRevision.value,
      _requestGeneration,
    )..resume();
    setState(() => _pendingPauses[parentMessageId] = intent);
    try {
      final authorized = await _ensureEmailSessionForChat();
      if (!authorized ||
          !mounted ||
          !identical(_localPause, intent) ||
          _sendLocked ||
          _isGenerating) {
        return;
      }
    } finally {
      if (identical(_pendingPauses[parentMessageId], intent)) {
        _pendingPauses.remove(parentMessageId);
      }
      if (mounted) setState(() {});
    }
    if (!intent.resuming) {
      intent.settle(
        current: true,
        paused: true,
        completed: false,
        onResume: () {},
      );
      return;
    }
    final requestPath = path.take(questionIndex + 1).toList(growable: false);
    final selection = _selectionFor(current);
    final requestGeneration = ++_requestGeneration;
    final conversationId = current.id;
    _clearEmptyStoppedReply();
    _pendingReplyParentId = parentMessageId;
    _pendingContinuationMessageId = messageId;
    setState(() {
      _isGenerating = true;
      _continuingReplyId = messageId;
      _isContinuingReply = messageId != null;
      _messages
        ..clear()
        ..addAll(current.messages);
      _clearStreamingReply();
      _followLatestMessage = true;
    });

    Future<bool> retainPartialAfterFailure() async {
      final addedText = _streamingReplyBuffer.toString().trimRight();
      if (addedText.trim().isEmpty &&
          _agentStreamPresentation.value.details.isEmpty &&
          _agentStreamPresentation.value.bookSearchId == null) {
        return false;
      }
      if (answer != null) {
        return _updateIncompleteReply(
          answer.id,
          mergeChatAssistantContinuation(answer.text, addedText),
          isIncomplete: true,
          clearAgentTaskId: true,
          agentProcessSummary: _agentProcessSummary(),
          agentProcessStatus: 'failed',
        );
      }
      return _appendAssistantReply(
        addedText,
        parentMessageId: parentMessageId,
        clearAgentTaskId: true,
        isIncomplete: true,
        agentProcessSummary: _agentProcessSummary(),
        agentProcessStatus: 'failed',
      );
    }

    void restoreEmptyStoppedHint({bool answerWasSaved = false}) {
      if (answer != null ||
          answerWasSaved ||
          !mounted ||
          _conversation?.id != conversationId) {
        return;
      }
      _stoppedEmptyReplyConversationId = conversationId;
      _stoppedEmptyReplyParentId = parentMessageId;
    }

    try {
      final aiMessages = await _buildAiMessages(requestPath);
      if (!_isCurrentRequest(requestGeneration, conversationId)) return;
      final cloud = CapabilityCloudSync.instance;
      final hasPartial = answer != null && answer.text.trim().isNotEmpty;
      final locallyStopped =
          question.agentTaskId == null &&
          !hasPartial &&
          question.agentClarification == null &&
          (answer == null ||
              (!hasReplyOutput(answer) &&
                  !hasReplyFollowUp(answer) &&
                  !answer.agentProcessDetails.any((d) => d['tool'] != null)));
      final resumeTaskId =
          question.agentTaskId ??
          (locallyStopped
              ? null
              : await cloud.getMessageTaskId(conversationId, question.id));
      if (!_isCurrentRequest(requestGeneration, conversationId)) return;
      final observed = resumeTaskId == null
          ? null
          : await cloud.getTask(resumeTaskId);
      if (!_isCurrentRequest(requestGeneration, conversationId)) return;
      if (const {
        'running',
        'queued',
        'pausing',
        'completed',
        'succeeded',
        'partially_completed',
        'cancelled',
      }.contains(observed?['status'])) {
        setState(() => _isGenerating = false);
        await _resumePendingCapabilityTask(_conversation!);
        return;
      }
      final textOnly =
          observed != null &&
          observed['text_continuation_safe'] == true &&
          const {'paused', 'failed'}.contains(observed['status']) &&
          question.text.trim().isNotEmpty &&
          question.annotations.isEmpty &&
          question.attachments.isEmpty &&
          question.capabilityMetadata == null &&
          question.agentClarification == null &&
          current.bookId == null &&
          current.learningTaskId == null &&
          (answer == null ||
              (!hasReplyOutput(answer) || answer.text.trim().isNotEmpty) &&
                  answer.outputArtifacts.isEmpty &&
                  answer.agentResultCards.isEmpty &&
                  !hasReplyFollowUp(answer) &&
                  !answer.agentProcessDetails.any((e) => e['tool'] != null));
      if (textOnly && hasPartial) {
        aiMessages.last['content'] =
            '原问题\n${question.text}\n\n已经显示的回答\n${answer.text}\n\n请从末尾接着写，只返回后续正文。';
      }
      final taskReply = await _runAgentTaskReply(
        generation: requestGeneration,
        conversationId: conversationId,
        question: question,
        history: requestPath,
        aiMessages: aiMessages,
        modelId: selection.modelId,
        reasoningLevel: selection.reasoningLevel.name,
        resumeTaskId: textOnly ? null : resumeTaskId,
        observedTask: textOnly ? null : observed,
        textContinuationOf: textOnly ? resumeTaskId : null,
      );
      if (taskReply == null ||
          !_isCurrentRequest(requestGeneration, conversationId)) {
        return;
      }
      if (answer != null) {
        await _updateIncompleteReply(
          answer.id,
          mergeChatAssistantContinuation(answer.text, taskReply.reply),
          isIncomplete: false,
          clearAgentTaskId: true,
          outputArtifacts: taskReply.artifacts,
          skillDocument: taskReply.skillDocument,
          skillFiles: taskReply.skillFiles,
          createdSkill: taskReply.createdSkill,
          agentSessionId: taskReply.agentSessionId,
          agentSnapshotId: taskReply.agentSnapshotId,
          agentProcessSummary: taskReply.processSummary,
          agentProcessStatus: taskReply.processStatus,
          agentWebSources: taskReply.webSources,
          readingEvidence: taskReply.readingEvidence,
          resultCards: taskReply.resultCards,
          bookSearchId: taskReply.bookSearchId,
        );
      } else {
        final saved = await _appendAssistantReply(
          taskReply.reply,
          parentMessageId: parentMessageId,
          clearAgentTaskId: true,
          outputArtifacts: taskReply.artifacts,
          skillDocument: taskReply.skillDocument,
          skillFiles: taskReply.skillFiles,
          createdSkill: taskReply.createdSkill,
          agentSessionId: taskReply.agentSessionId,
          agentSnapshotId: taskReply.agentSnapshotId,
          agentProcessSummary: taskReply.processSummary,
          agentProcessStatus: taskReply.processStatus,
          agentWebSources: taskReply.webSources,
          readingEvidence: taskReply.readingEvidence,
          resultCards: taskReply.resultCards,
          bookSearchId: taskReply.bookSearchId,
        );
        if (!saved) restoreEmptyStoppedHint();
      }
    } on TimeoutException {
      if (_isCurrentRequest(requestGeneration, conversationId)) {
        final answerWasSaved = await retainPartialAfterFailure();
        restoreEmptyStoppedHint(answerWasSaved: answerWasSaved);
        await _recordAgentReplyNotice(
          requestGeneration,
          conversationId,
          question.id,
          '暂时没收到完整回复，已保留进度。',
        );
      }
    } on AiException catch (error) {
      if (_isCurrentRequest(requestGeneration, conversationId)) {
        final answerWasSaved = await retainPartialAfterFailure();
        restoreEmptyStoppedHint(answerWasSaved: answerWasSaved);
        final restoredQuestion =
            error is _AgentTaskFailure &&
            error.restoreQuestionSubmission &&
            await _restorePausedAgentQuestionAfterSubmissionFailure(
              conversationId,
              question.id,
            );
        await _recordAgentReplyNotice(
          requestGeneration,
          conversationId,
          question.id,
          restoredQuestion
              ? '回答已保留，暂时没有提交成功。点击“继续任务”再试。'
              : _agentReplyNoticeFor(error),
        );
      }
    } catch (error) {
      if (_isCurrentRequest(requestGeneration, conversationId)) {
        final answerWasSaved = await retainPartialAfterFailure();
        restoreEmptyStoppedHint(answerWasSaved: answerWasSaved);
        await _recordAgentReplyNotice(
          requestGeneration,
          conversationId,
          question.id,
          _agentReplyNoticeFor(error),
        );
      }
    } finally {
      if (mounted && requestGeneration == _requestGeneration) {
        setState(() {
          _isGenerating = false;
          _continuingReplyId = null;
          _isContinuingReply = false;
          _clearStreamingReply(keepPausedQuestion: true);
          _messages
            ..clear()
            ..addAll(_conversation?.messages ?? const []);
        });
        _pendingReplyParentId = null;
        _pendingContinuationMessageId = null;
        unawaited(_dispatchLateAgentContinuations());
      }
    }
  }

  bool get _supportsVoiceInput =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  bool _isCurrentVoiceSession(int session) =>
      mounted && _voicePanelVisible && session == _voiceSession;

  void _startVoiceInput() {
    if (_voicePanelVisible || _compressing) return;
    if (_isGenerating) {
      _showReplyError('请等待当前回复完成，再使用语音输入');
      return;
    }
    if (!_supportsVoiceInput) {
      _showReplyError('语音输入目前支持 Android 和 iOS');
      return;
    }
    if (!_speechService.acquireSession(this)) {
      _showReplyError('上一轮语音识别仍在结束，请稍后重试');
      return;
    }

    final session = ++_voiceSession;
    _voicePointerHeld = true;
    _voiceCancelArmed = false;
    _voiceStarting = true;
    _voiceTranscribing = false;
    _voiceListenRequested = false;
    _voiceSoundLevel.value = 0.0;
    setState(() => _voicePanelVisible = true);
    _voiceStartOperation = _startVoiceRecognition(session);
  }

  Future<void> _startVoiceRecognition(int session) async {
    try {
      await _speechService.prepareRecognition(owner: this);
      if (!_isCurrentVoiceSession(session)) return;
      if (!_voicePointerHeld) {
        _resetVoicePanel(releaseSession: false);
        await _speechService.cancelSession(this);
        _showReplyError('离线识别已就绪，请再次按住说话');
        return;
      }

      _speechService.setPhase(this, 'starting_recording');
      _voiceListenRequested = true;
      await _speechService.startRecording(
        owner: this,
        onSoundLevel: (level) {
          if (!_isCurrentVoiceSession(session) || !level.isFinite) return;
          _voiceSoundLevel.value = level.clamp(0.0, 1.0).toDouble();
        },
      );
      if (!_isCurrentVoiceSession(session)) return;
      _speechService.setPhase(this, 'recording');
      setState(() => _voiceStarting = false);
    } catch (error) {
      await _handleVoiceInputError(session, error);
    }
  }

  void _updateVoiceCancelGesture(double offsetFromOriginY) {
    if (!_voicePanelVisible || !_voicePointerHeld) return;
    final shouldArmCancel = offsetFromOriginY <= -72;
    if (shouldArmCancel == _voiceCancelArmed) return;
    setState(() => _voiceCancelArmed = shouldArmCancel);
  }

  void _finishVoiceInput() {
    if (!_voicePanelVisible) return;
    _voicePointerHeld = false;
    if (_voiceCancelArmed) {
      unawaited(_cancelVoiceInput());
      return;
    }
    setState(() => _voiceTranscribing = true);
    _voiceSoundLevel.value = 0;
    unawaited(_sendVoiceInput(_voiceSession));
  }

  Future<void> _sendVoiceInput(int session) async {
    final startOperation = _voiceStartOperation;
    if (startOperation != null) await startOperation;
    if (!_isCurrentVoiceSession(session)) return;
    if (!_voiceListenRequested) {
      _resetVoicePanel();
      _speechService.releaseSession(this);
      return;
    }

    try {
      _speechService.setPhase(this, 'stopping');
      final recognizedText = await _speechService.stopAndRecognize(this);
      if (!_isCurrentVoiceSession(session)) return;
      final draft = _composerController.text.trim();
      _resetVoicePanel();
      _speechService.releaseSession(this);
      if (recognizedText.isEmpty) {
        _showReplyError('没有检测到有效语音，本次未发送；请说话后松开重试');
        return;
      }

      final message = draft.isEmpty ? recognizedText : '$draft $recognizedText';
      _composerController.value = TextEditingValue(
        text: message,
        selection: TextSelection.collapsed(offset: message.length),
      );
      unawaited(_sendMessage());
    } catch (error) {
      await _handleVoiceInputError(session, error);
    }
  }

  Future<void> _cancelVoiceInput() async {
    if (!_voicePanelVisible && !_voiceListenRequested) return;
    _resetVoicePanel(releaseSession: false);
    await _speechService.cancelSession(this);
  }

  void _failVoiceInput(int session, String message) {
    if (!_isCurrentVoiceSession(session)) return;
    _resetVoicePanel(releaseSession: false);
    unawaited(_speechService.cancelSession(this));
    _showReplyError(message);
  }

  Future<void> _handleVoiceInputError(int session, Object error) async {
    if (!_isCurrentVoiceSession(session)) return;
    _speechService.reportException(this, error);
    if (!SpeechRecognitionService.systemUnavailable(error)) {
      _failVoiceInput(session, _speechService.messageForException(error));
      return;
    }

    _resetVoicePanel(releaseSession: false);
    final closedSession = _voiceSession;
    await _speechService.cancelSession(this);
    final plugin = OfflineSpeechPlugin.instance;
    await plugin.load();
    if (!mounted || closedSession != _voiceSession) return;
    if (plugin.enabled) {
      _showReplyError('系统识别不可用，请再次按住说话以使用离线语音插件');
      return;
    }

    final installed = plugin.installed;
    _dismissComposerFocus();
    final openMarket = await showDialog<bool>(
      context: context,
      requestFocus: false,
      builder: (dialogContext) => AlertDialog(
        scrollable: true,
        title: Text(installed ? '启用离线语音输入？' : '安装离线语音输入？'),
        content: Text(
          installed
              ? '系统离线识别不可用。前往市场启用已安装的插件，即可在本机识别中文。'
              : '系统离线识别不可用。可前往市场安装离线语音输入插件，录音留在设备上。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('前往市场'),
          ),
        ],
      ),
    );
    if (mounted && openMarket == true) {
      await _openExtensionMarket(initialOfficial: true);
    }
  }

  void _resetVoicePanel({bool releaseSession = true}) {
    _voiceSession++;
    if (releaseSession) _speechService.releaseSession(this);
    _voicePointerHeld = false;
    _voiceCancelArmed = false;
    _voiceStarting = false;
    _voiceTranscribing = false;
    _voiceListenRequested = false;
    _voiceStartOperation = null;
    _voiceSoundLevel.value = 0.0;
    if (mounted) setState(() => _voicePanelVisible = false);
  }

  Future<void> _startNewConversation() async {
    _activeSkillWorkflow = null;
    // The new conversation resets the composer in _restoreConversationDraft.
    // Clearing tags here would also overwrite the previous conversation's draft.
    _cacheCurrentDraft();
    _pendingSkillDraftReview = null;
    final generation = ++_readingTaskGeneration;
    if (_voicePanelVisible) await _cancelVoiceInput();
    if (!mounted || generation != _readingTaskGeneration) return;
    _dismissComposerFocus();
    _leaveReplyRunningInBackground();
    _clearEmptyStoppedReply();
    _setComposerExpanded(false);
    final conversation = AiConversationRecord.empty(enableAutoTitle: true);
    _clearEmptyStoppedReply();
    setState(() {
      _conversation = conversation;
      _selectedLearningTask = null;
      _learningTaskChoiceDraftId = null;
      _conversationPresentationRevision++;
      _continuingReplyId = null;
      _pendingContinuationMessageId = null;
      _isContinuingReply = false;
      _selectedReadingTaskBookId = null;
      _selectedReadingTaskBookName = '';
      _messages.clear();
      _followLatestMessage = true;
      _userScrollingMessages = false;
      _spaceMenuOpen = false;
    });
    _restoreConversationDraft(conversation);
  }

  void _startNewConversationFromTopBar() {
    if (_readingCompanionOpen) {
      final target = _companionTarget;
      if (target == null) return;
      _startCompanionChat(target);
      _showCompanionChatAfterBuild();
      return;
    }
    unawaited(_startNewConversation());
  }

  Future<void> _openCurrentCompanionChat() async {
    final target = _companionTarget;
    if (!_readingCompanionOpen || target == null) return;
    final generation = ++_readingTaskGeneration;
    final current = _conversation;
    if (current != null && current.id == _companionConversationId) {
      _readingCompanionKey.currentState?.openHistoryChat(preserveSeed: true);
      if (current.hasCompanionQuestion) {
        unawaited(_markCompanionOpened(current.id));
      }
      return;
    }
    try {
      final taskId = _learningReaderTaskId;
      final history = await _historyService.list(
        bookId: target.source.bookId,
        bookName: target.title,
        companionMode: true,
      );
      if (!mounted || generation != _readingTaskGeneration) return;
      final latest = history
          .where(
            (record) =>
                record.companionSourceId == target.source.id &&
                record.learningTaskId == taskId,
          )
          .firstOrNull;
      if (latest != null) {
        await _selectSidebarConversation(latest);
      } else {
        _startCompanionChat(target);
        _showCompanionChatAfterBuild();
      }
    } catch (_) {
      if (mounted && generation == _readingTaskGeneration) {
        _showReplyError('打开伴读记录失败，请重试');
      }
    }
  }

  void _startIndependentConversation() {
    unawaited(_selectLearningTask(null));
  }

  Future<bool> _createLearningTask() async {
    _dismissComposerFocus();
    try {
      final store = await LearningSpaceStore.open();
      if (!mounted || _learningTaskEditorOpen) return false;
      setState(() => _learningTaskEditorOpen = true);
      final LearningTask? task;
      try {
        task = await showLearningTaskDialog(context, store, _bookLibrary);
      } finally {
        if (mounted) {
          setState(() {
            _learningTaskEditorOpen = false;
            if (_currentKeyboardInset > 0 && !_keyboardOverlayLayoutLocked) {
              _keyboardOverlayLayoutLocked = true;
              _unlockKeyboardOverlayLayoutAfterImeHides = true;
            }
          });
        }
      }
      if (!mounted || task == null) return false;
      if (task.bookId != null) return true;
      await _selectLearningTask(task);
    } catch (_) {
      if (mounted) _showReplyError('创建学习任务失败，请重试');
    }
    return false;
  }

  Future<void> _selectLearningTask(LearningTask? task) async {
    _dismissComposerFocus();
    var current = _conversation;
    if (current == null) return;
    if (current.learningTaskId == task?.id &&
        current.bookId == task?.bookId &&
        _learningTaskChoiceDraftId == null) {
      return;
    }
    if (_sendLocked || _savingMessageEdit) {
      _showReplyError('消息正在保存，请稍后切换任务');
      return;
    }
    if (current.nodes.isNotEmpty || _messages.isNotEmpty) {
      final nextGeneration = _readingTaskGeneration + 1;
      _cacheCurrentDraft();
      await _startNewConversation();
      if (!mounted || _readingTaskGeneration != nextGeneration) return;
      current = _conversation;
      if (current == null || current.nodes.isNotEmpty) return;
    }
    final bookId = task?.bookId;
    final updated = current.copyWith(
      learningTaskId: task?.id,
      clearLearningTask: task == null,
      bookId: bookId,
      bookName: bookId == null ? null : task!.title,
      clearBook: bookId == null,
    );
    setState(() {
      _conversation = updated;
      _selectedLearningTask = task;
      _selectedReadingTaskBookId = updated.bookId;
      _selectedReadingTaskBookName = updated.bookName;
      _learningTaskChoiceDraftId = null;
    });
  }

  void _onLearningAccountChanged() {
    if (!mounted) return;
    _releaseDeferredFollowUps();
    _readingPositions.navigation++;
    _readingPositions = ChatReadingMemory();
    _closeInlineQuestion();
    _inline.visit = null;
    _inline.pending.clear();
    unawaited(_openScheduledStorage());
    final current = _conversation;
    if (current != null && current.learningTaskId != null) {
      unawaited(_revalidateLearningTask(current));
    }
  }

  void _onLearningTasksRemoved(Set<int> ids) {
    if (!mounted) return;
    setState(() {
      if (ids.contains(_selectedLearningTask?.id)) _selectedLearningTask = null;
      final current = _conversation;
      // Existing history keeps its account association via the original task.
      if (current != null &&
          current.nodes.isEmpty &&
          ids.contains(current.learningTaskId)) {
        _conversation = current.copyWith(
          clearLearningTask: true,
          clearBook: !current.isReadingCompanion,
        );
        if (!current.isReadingCompanion) {
          _selectedReadingTaskBookId = null;
          _selectedReadingTaskBookName = '';
        }
        _learningTaskChoiceDraftId = null;
      }
      if (ids.contains(_learningReaderTaskId)) _learningReaderTaskId = null;
    });
  }

  Future<void> _revalidateLearningTask(AiConversationRecord record) async {
    final taskId = record.learningTaskId;
    if (taskId == null) return;
    final revision = CapabilityCloudSync.instance.emailSessionRevision;
    final account = revision.value;
    try {
      final store = await LearningSpaceStore.open();
      final membership = await store.taskMembership(taskId);
      final current = _conversation;
      if (!mounted ||
          revision.value != account ||
          current?.id != record.id ||
          current?.learningTaskId != taskId) {
        return;
      }
      if (membership == LearningTaskMembership.absent) {
        _leaveForeignLearningTask(current!);
      } else if (membership == LearningTaskMembership.removed) {
        _onLearningTasksRemoved({taskId});
      }
    } catch (_) {
      // Sending rechecks task ownership if the account is temporarily changing.
    }
  }

  static const _learningTaskChoiceRequired = '任务不在当前账号，请重新选择学习任务或点「直接聊天」';
  static const _readingTaskChoiceRequired = '任务不在当前账号，请返回学习空间重新打开阅读任务或新建会话';

  void _leaveForeignLearningTask(AiConversationRecord current) {
    if (current.nodes.isEmpty) {
      setState(() {
        _conversation = current.copyWith(
          clearLearningTask: true,
          clearBook: !current.isReadingCompanion,
        );
        _selectedLearningTask = null;
        if (!current.isReadingCompanion) {
          _selectedReadingTaskBookId = null;
          _selectedReadingTaskBookName = '';
        }
        _learningReaderTaskId = null;
        _learningTaskChoiceDraftId = current.id;
      });
      _showReplyError(
        current.isReadingCompanion
            ? _readingTaskChoiceRequired
            : _learningTaskChoiceRequired,
      );
      return;
    }
    if (_readingCompanionOpen) _closeReadingCompanion();
    if (!_readingCompanionOpen) unawaited(_startNewConversation());
  }

  Future<void> _openCitedBook(
    BookSourceRecord source,
    ReadingCompanionEvidence? citation,
  ) async {
    final origin = _conversation;
    final generation = ++_readingTaskGeneration;
    final account = CapabilityCloudSync.instance.emailSessionRevision.value;
    bool sameConversation() => _conversation?.id == origin?.id;
    final item = await _bookLibrary.getBookLibraryItem(source.bookId);
    if (!mounted ||
        generation != _readingTaskGeneration ||
        CapabilityCloudSync.instance.emailSessionRevision.value != account ||
        !sameConversation()) {
      return;
    }
    if (item == null) {
      _showReplyError('此版本的资料暂不可用');
      return;
    }
    await _openLearningBook(
      item,
      fromTaskId: origin?.bookId == source.bookId
          ? origin?.learningTaskId
          : null,
      isOriginCurrent: sameConversation,
      citedSource: source,
      citation: citation,
    );
  }

  Future<void> _openLearningBook(
    BookLibraryItem item, {
    int? fromTaskId,
    BuildContext? importContext,
    bool Function()? isOriginCurrent,
    VoidCallback? onReaderReady,
    String? readingExample,
    BookSourceRecord? citedSource,
    ReadingCompanionEvidence? citation,
  }) async {
    final bookId = item.book.id;
    if (bookId == null) return;
    if (!_companionPreferences.enabled.value) {
      _showReplyError('请在技能·插件中启用伴读');
      return;
    }
    _dismissComposerFocus();
    final generation = ++_readingTaskGeneration;
    final revision = CapabilityCloudSync.instance.emailSessionRevision;
    final account = revision.value;
    bool current() =>
        mounted &&
        generation == _readingTaskGeneration &&
        revision.value == account &&
        (isOriginCurrent?.call() ?? true);
    try {
      if (fromTaskId != null) {
        final store = await LearningSpaceStore.open();
        final ownsTask = await store.ownsTask(fromTaskId);
        if (!current()) return;
        if (!ownsTask) {
          _showReplyError('这项学习任务不在当前账号');
          return;
        }
      }
      Future<ReadingCompanionTarget?> resolve(int? sourceId) =>
          ReadingCompanionTarget.resolve(
            library: _bookLibrary,
            bookId: bookId,
            title: item.book.title,
            preferredSourceId: sourceId,
          );
      var target = await resolve(citedSource?.id);
      if (!current()) return;
      // A citation must never fall back to another edition or prompt for import.
      if (citedSource != null &&
          (target == null ||
              target.source.id != citedSource.id ||
              target.source.contentHash != citedSource.contentHash ||
              target.source.filePath != citedSource.filePath)) {
        _showReplyError('此版本的资料暂不可用');
        return;
      }
      if (target == null) {
        final hasBody = await _bookLibrary.hasBookBody(bookId);
        if (!current()) return;
        if (hasBody) {
          _showReplyError('这本书的正文暂不可用，阅读位置已保留');
          return;
        }
        final dialogContext = importContext ?? context;
        if (!dialogContext.mounted) return;
        final imported = await showExistingBookSourceImport(
          dialogContext,
          library: _bookLibrary,
          bookId: bookId,
          bookTitle: item.book.title,
        );
        if (!current() || imported == null) return;
        target = await resolve(imported.source.id);
        if (!current()) return;
        if (target == null) {
          _showReplyError('导入的正文暂不可用');
          return;
        }
      }
      onReaderReady?.call();
      _enterLearningReader(bookId, item.book.title, target, taskId: fromTaskId);
      if (readingExample != null || citation != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted &&
              _readingCompanionOpen &&
              revision.value == account &&
              identical(_companionTarget, target)) {
            final reader = _readingCompanionKey.currentState;
            if (citation != null) {
              unawaited(reader?.openReadingEvidence(citation));
            } else if (readingExample != null) {
              reader?.useReadingExample(readingExample);
            }
          }
        });
      }
    } catch (_) {
      if (current()) _showReplyError('打开书籍失败，请重试');
    }
  }

  Future<void> _selectReadingTaskFromSidebar(BookLibraryItem book) async {
    final generation = ++_readingTaskGeneration;
    final revision = CapabilityCloudSync.instance.emailSessionRevision;
    final account = revision.value;
    bool active() =>
        mounted &&
        generation == _readingTaskGeneration &&
        revision.value == account;
    try {
      final tasks = await (await LearningSpaceStore.open()).tasks();
      final task = tasks
          .where((task) => task.bookId == book.book.id)
          .firstOrNull;
      if (!active()) return;
      if (task == null) {
        _showReplyError('这项阅读任务已不存在');
        return;
      }
      if (_conversation?.learningTaskId == task.id) return;
      if (_sendLocked || _savingMessageEdit) {
        _showReplyError('消息正在保存，请稍后切换任务');
        return;
      }
      final history = await _historyService.list(
        bookId: book.book.id,
        bookName: book.book.title,
        companionMode: false,
      );
      if (!active()) return;
      final existing = history
          .where((item) => item.learningTaskId == task.id)
          .firstOrNull;
      if (existing == null) {
        await _selectLearningTask(task);
      } else {
        _openConversationFromSidebar(existing);
      }
    } catch (_) {
      if (active()) _showReplyError('暂时无法打开阅读任务');
    }
  }

  Future<void> _openSelectedTaskCompanion() async {
    final conversation = _conversation;
    final task = _selectedLearningTask;
    final bookId = task?.bookId;
    if (bookId == null || task?.id != conversation?.learningTaskId) return;
    final generation = ++_readingTaskGeneration;
    final revision = CapabilityCloudSync.instance.emailSessionRevision;
    final account = revision.value;
    bool sameTask() =>
        mounted &&
        revision.value == account &&
        _conversation?.id == conversation?.id &&
        _conversation?.learningTaskId == task?.id;
    try {
      final book = await _bookLibrary.getBookLibraryItem(bookId);
      if (!sameTask() || generation != _readingTaskGeneration) return;
      if (book == null) {
        _showReplyError('这本书已不在当前知识库');
        return;
      }
      await _openLearningBook(
        book,
        fromTaskId: task!.id,
        isOriginCurrent: sameTask,
      );
    } catch (_) {
      if (sameTask()) _showReplyError('暂时无法打开伴读');
    }
  }

  void _enterLearningReader(
    int bookId,
    String title,
    ReadingCompanionTarget? target, {
    AiConversationRecord? history,
    int? taskId,
  }) {
    final previous = _readingCompanionOpen
        ? _conversationBeforeCompanion
        : _conversation;
    _cacheCurrentDraft();
    _leaveReplyRunningInBackground();
    if (_voicePanelVisible) unawaited(_cancelVoiceInput());
    setState(() {
      _conversationBeforeCompanion = previous;
      _learningReaderTaskId = taskId;
      _companionTarget = target;
      _selectedReadingTaskBookId = bookId;
      _selectedReadingTaskBookName = title;
      _companionHistoryNotice = history != null && target == null
          ? '原资料暂不可用，仍可查看已保存的会话'
          : null;
      _companionConversationId = history?.id;
      _readingPassage = null;
      _companionExplanationSeed = null;
      _attachmentPanelOpen = false;
      _attachmentPanelPending = false;
      _spaceMenuOpen = false;
      _companionImmersive = false;
      _companionChatOpen = false;
      _companionChatKeyboardClosing = false;
      _readingCompanionOpen = true;
    });
    if (history != null) _openConversationFromSidebar(history);
  }

  void _companionPreferenceChanged() {
    if (!mounted) return;
    if (!_companionPreferences.enabled.value && _readingCompanionOpen) {
      if (_readingCompanionKey.currentState?.finishInkForBack(
            onSaved: () {
              if (mounted && !_companionPreferences.enabled.value)
                _closeReadingCompanion();
            },
          ) ==
          true) {
        return;
      }
      _closeReadingCompanion();
    } else {
      setState(() {});
    }
  }

  void _openReadingPassage(ReadingCompanionPassage passage) {
    final target = _companionTarget;
    if (!_readingCompanionOpen ||
        target == null ||
        target.source.id != passage.sourceId ||
        target.source.bookId != passage.bookId) {
      return;
    }
    final previous = _readingPassage;
    if (_conversation?.id == _companionConversationId &&
        previous?.sameLocationAs(passage) == true) {
      final record = _conversation;
      if (record != null && record.hasCompanionQuestion) {
        unawaited(_markCompanionOpened(record.id));
      }
      return;
    }
    _startCompanionChat(target, passage: passage);
  }

  void _startCompanionChat(
    ReadingCompanionTarget target, {
    ReadingCompanionPassage? passage,
    String? explanation,
  }) {
    final conversation = AiConversationRecord.empty(
      bookId: target.source.bookId,
      bookName: target.title,
      learningTaskId: _learningReaderTaskId,
      readingCompanion: true,
      usesDedicatedCompanion: true,
      companionSourceId: target.source.id,
      companionPassageOrigin: passage?.annotationSelection,
      enableAutoTitle: true,
    );
    _companionHistoryNotice = null;
    _readingPassage = passage;
    _companionExplanationSeed = explanation;
    _companionConversationId = conversation.id;
    _openConversationFromSidebar(conversation);
  }

  void _continueReadingExplanation(ReadingCompanionExplanation explanation) {
    final target = _companionTarget;
    if (target == null ||
        target.source.id != explanation.passage.sourceId ||
        target.source.bookId != explanation.passage.bookId) {
      return;
    }
    _startCompanionChat(
      target,
      passage: explanation.passage,
      explanation: explanation.text,
    );
  }

  Stream<String> _explainReadingPassage(
    ReadingCompanionPassage passage,
    genkit.CancellationToken cancellation,
  ) async* {
    final target = _companionTarget;
    if (target == null ||
        target.source.id != passage.sourceId ||
        target.source.bookId != passage.bookId) {
      throw const AiException('已切换阅读资料');
    }
    final preparation = ReadingBookPreparation.instance;
    final authorization = await preparation.authorization();
    if (authorization == null) throw const AiException('请先登录个人账号');
    cancellation.throwIfCancelled();
    final id = await preparation.cloudChoice(target.source) == true
        ? await preparation.identity(target.source)
        : null;
    final cloud = CapabilityCloudSync.instance;
    final agent = cloud.createReadingExplanationAgent(authorization);
    final turn = agent.chat().sendStream(
      message: genkit.Message(
        role: genkit.Role.user,
        content: [genkit.TextPart(text: '解释这段')],
        metadata: {
          'reading_explanation': {
            'quote': passage.text,
            'before': passage.beforeText,
            'after': passage.afterText,
            if (id != null) 'book': id.book,
            if (id != null) 'version': id.version,
            if (passage.anchor case FlowReaderAnchor(:final chapterId))
              'chapter_id': chapterId,
            if (passage.anchor case PdfReaderAnchor(:final pageNumber))
              'page': pageNumber,
            'model_id': _selectedModel.modelId,
          },
        },
      ),
      cancel: cancellation,
    );
    try {
      var emitted = false;
      await for (final chunk in turn.stream) {
        if (chunk.text.isEmpty) continue;
        emitted = true;
        yield chunk.text;
      }
      final result = await turn.response;
      cancellation.throwIfCancelled();
      result.assertValid();
      if (!emitted && result.text.isNotEmpty) yield result.text;
    } finally {
      await agent.close();
    }
  }

  void _closeReadingCompanion() {
    if (!_readingCompanionOpen) return;
    if (_readingCompanionKey.currentState?.finishInkForBack() == true) return;
    _readingCompanionKey.currentState?.closeReaderPanelForBack();
    _dismissComposerFocus();
    _readingCompanionKey.currentState?.closeChatForBack();
    if (_voicePanelVisible) unawaited(_cancelVoiceInput());
    _cacheCurrentDraft();
    final previous = _conversationBeforeCompanion;
    ++_readingTaskGeneration;
    setState(() {
      _readingCompanionOpen = false;
      _learningReaderTaskId = null;
      _selectedReadingTaskBookId = previous?.bookId;
      _selectedReadingTaskBookName = previous?.bookName ?? '';
      _companionAnnotationEditing = false;
      _companionAnnotationKeyboardClosing = _currentKeyboardInset > 0;
      _companionChatOpen = false;
      _companionChatKeyboardClosing = _currentKeyboardInset > 0;
      _companionImmersive = false;
      _companionDark = false;
      _companionMenuOpen = false;
      _readingPassage = null;
      _companionExplanationSeed = null;
      _companionConversationId = null;
      _conversationBeforeCompanion = null;
      _companionHistoryNotice = null;
    });
    if (previous != null && _conversation?.id != previous.id) {
      _openConversationFromSidebar(previous);
      final target = _companionTarget;
      if (target != null &&
          previous.bookId == null &&
          previous.bookName == target.title) {
        _selectedReadingTaskBookId = target.source.bookId;
      }
    }
  }

  Future<void> _openCompanionMarket(ExtensionKind kind) async {
    _dismissComposerFocus();
    final conversationId = _companionConversationId;
    final request = await Navigator.of(context).push<ExtensionChatRequest>(
      MaterialPageRoute(builder: (_) => ExtensionMarketPage(initialKind: kind)),
    );
    if (!mounted ||
        !_readingCompanionOpen ||
        _companionConversationId != conversationId ||
        request == null) {
      return;
    }
    await _applyMarketRequest(request);
  }

  Future<void> _applyMarketRequest(ExtensionChatRequest request) async {
    switch (request.nativeAction) {
      case ExtensionNativeAction.readingExample:
        final prompt = request.prompt.trim();
        if (prompt.isEmpty) return;
        final reader = _readingCompanionKey.currentState;
        if (_readingCompanionOpen &&
            _companionTarget != null &&
            reader != null) {
          reader.useReadingExample(prompt);
        } else {
          await _openBookLibraryFromSidebar(readingExample: prompt);
        }
        return;
      case ExtensionNativeAction.voiceInput:
        if (_readingCompanionOpen && !_companionChatOpen) {
          await _openCurrentCompanionChat();
        }
        return;
      case ExtensionNativeAction.drawing:
        if (_conversation == null) await _startNewConversation();
        if (mounted) await _openDrawingBoard();
        return;
      case ExtensionNativeAction.notes:
        await _openNotesPanel();
        return;
      case ExtensionNativeAction.library:
        await _openBookLibraryFromSidebar();
        return;
      case null:
        break;
    }
    if (request.startNewChat) {
      if (_savingMessageEdit || _editingQuestion != null || _sendLocked) {
        _showReplyError('请先完成当前消息，再创建工具');
        return;
      }
      if (_readingCompanionOpen) {
        _closeReadingCompanion();
        if (_readingCompanionOpen) return;
      }
      final previous = _conversation?.id;
      final revisions = CapabilityCloudSync.instance.emailSessionRevision;
      final revision = revisions.value;
      await _startNewConversation();
      if (!mounted ||
          revisions.value != revision ||
          _conversation?.id == previous) {
        return;
      }
    }
    _activeSkillWorkflow = null;
    if (request.selection.isNotEmpty && request.prompt.isNotEmpty) {
      _composerController.appendCapabilityExample(
        request.selection,
        request.prompt,
      );
      return;
    }
    if (request.selection.isNotEmpty) {
      final selection = _composerController.selection;
      if (selection.isValid && !selection.isCollapsed) {
        _composerController.selection = TextSelection.collapsed(
          offset: selection.extentOffset,
        );
      }
      _composerController.insertCapability(request.selection);
      return;
    }
    _appendMarketPrompt(request.prompt);
  }

  void _appendMarketPrompt(String prompt) {
    if (prompt.isEmpty) return;
    final text = _composerController.text;
    if (!_composerController.messageText.contains(prompt)) {
      final next = text.isEmpty ? prompt : '$text\n\n$prompt';
      _composerController.value = TextEditingValue(
        text: next,
        selection: TextSelection.collapsed(offset: next.length),
      );
    }
  }

  void _onCompanionInkEditingChanged(bool editing) {
    if (!mounted || _companionInkEditing == editing) return;
    setState(() {
      _companionInkEditing = editing;
      _companionInkKeyboardClosing = !editing && _currentKeyboardInset > 0;
    });
  }

  void _onCompanionAnnotationEditingChanged(bool editing) {
    if (!mounted || _companionAnnotationEditing == editing) return;
    setState(() {
      _companionAnnotationEditing = editing;
      _companionAnnotationKeyboardClosing =
          !editing && _currentKeyboardInset > 0;
    });
  }

  // The chat stays attached to one viewport, including during the reader slide.
  Widget _conversationBody({
    Future<void> Function(ReadingCompanionEvidence)? revealInBook,
    String? messageId,
    String? seed,
  }) {
    if (_messages.isEmpty && seed == null && !_isGenerating) {
      return const SizedBox.expand();
    }
    return Stack(
      fit: StackFit.expand,
      children: [
        ReplyCapabilityScope(
          insert: _useReplyCapability,
          child: _ConversationMessages(
            reportLink: _reportLink(),
            openLibrarySource: _openCitedBook,
            revealInBook: revealInBook,
            readingEvidence: _streamingReadingEvidence,
            seed: seed,
            key: ValueKey(_conversation?.id),
            onSendMcpAppMessage: _sendMcpAppMessage,
            annotations: _annotations,
            annotationEditorVisible: _textAnnotationEditorVisible,
            onAnnotate: _annotateText,
            onAnnotationNavigation: () {
              _latestScrollEpoch++;
              _latestScrollAnimating = false;
              _scrollToBottomAnimating = false;
              _followLatestMessage = false;
            },
            onPreviewImages: _openImageGallery,
            onFileAnnotations: _applyFileAnnotations,
            record:
                _conversation ??
                AiConversationRecord.empty(enableAutoTitle: true),
            presentationRevision: _conversationPresentationRevision,
            targetMessageId: revealInBook != null
                ? messageId
                : _conversationFocusMessageId,
            messages: replyDisplayPath(
              _messages,
              replacingParent: _isGenerating && _continuingReplyId == null
                  ? _pendingReplyParentId
                  : _stoppedEmptyReplyParentId,
            ),
            scrollController: _messagesScrollController,
            readingPositions: _readingPositions,
            isGenerating: _isGenerating,
            isContinuingReply: _isContinuingReply,
            continuingReplyId: _continuingReplyId,
            liveQuestionSubmissions: _activeQuestionSubmissions,
            openQuestion: _openInlineQuestion,
            activeQuestion: _inline.group?.key,
            onCollapseQuestion: _collapseInlineFromChat,
            stoppedEmptyReplyParentId:
                _stoppedEmptyReplyConversationId == _conversation?.id
                ? _stoppedEmptyReplyParentId
                : null,
            isPreparingToSend: _sendLocked,
            compressingReplyId: _compressingReplyId,
            compressedSnapshot: _compressedSnapshot,
            isSelectingVersion:
                _isSelectingAnswerVersion || _isSelectingQuestionVersion,
            isUserScrollingMessages: _userScrollingMessages,
            streamingReply: _streamingReply,
            agentClarification: _agentClarification,
            attachmentPreparationStates: _attachmentPreparer.states,
            onRetryAttachment: _retryAttachment,
            agentStreamPresentation: _agentStreamPresentation,
            imageGenerationInProgress: _imageGenerationInProgress,
            onScrollNotification: _onMessagesScrollNotification,
            onScrollMetricsChanged: _onMessagesMetricsChanged,
            onReplyBodyOverflowChanged: _onReplyBodyOverflowChanged,
            onResultSeen: (record, answer) => _markSidebarResultSeen(
              record,
              answer,
              fromCompanion: revealInBook != null,
            ),
            onCopy: _copyReply,
            onCopySelectedText: _copySelectedMessageText,
            onEditMessage: _beginMessageEdit,
            onFeedback: _showReplyFeedbackForm,
            onShare: _shareReply,
            onDelete: _confirmDeleteReply,
            onRegenerate: _regenerateReply,
            onSelectVersion: _selectAnswerVersion,
            onSelectQuestionVersion: _selectQuestionVersion,
            onOpenDraftReview: _openSkillDraftReview,
            onUseCreatedSkill: _useCreatedSkill,
            onRetryPhoto: (answer) async {
              final current = _conversation;
              if (current == null ||
                  _isGenerating ||
                  current.messages.lastOrNull?.id != answer.id)
                return;
              await _sendMessage(
                allowSchedule: false,
                submittedConversationId: current.id,
                submittedText: '只重试上一条回复中生成失败的图片，保留已完成的内容。不要重复其他操作。',
              );
            },
          ),
        ),
        if (_showScrollToBottom && !_composerExpanded)
          Positioned(
            right: _readingCompanionOpen ? 16 : 10,
            bottom: 12,
            child: _ScrollToBottomButton(
              compact: !_readingCompanionOpen,
              isGenerating: _isGenerating,
              onPressed: _jumpToLatestMessage,
            ),
          ),
      ],
    );
  }

  Future<String?> _useReplyCapability(Map<String, Object?> selection) async {
    final id = selection['id'];
    final type = selection['type'];
    final component = selection['component_id'];
    const unavailable = '当前不可用';
    if (id is! String || id.isEmpty) return unavailable;
    final cloud = CapabilityCloudSync.instance;
    final account = cloud.emailSessionRevision.value;
    final conversation = _conversation?.id;
    final edit = _editingQuestion?.id;
    final latest = Map<String, Object?>.of(selection);
    try {
      if (type == 'builtin_skill') {
        if (cloud.builtinSkillSettings.value?[id] == false) return unavailable;
      } else if (type == 'mcp') {
        final records = await cloud.listMcpConnections();
        final item = records
            .where(
              (item) =>
                  item.id == id &&
                  item.enabled &&
                  item.status == McpInstallationState.ready,
            )
            .firstOrNull;
        if (item == null) return unavailable;
        latest['name'] = item.name;
        latest.remove('version_id');
      } else {
        final records = await cloud.refreshCapabilityRecords();
        final record = records
            .where(
              (item) =>
                  item.id == id &&
                  item.enabled &&
                  !item.isDeleted &&
                  !item.isRetired,
            )
            .firstOrNull;
        final version = record?.currentVersion;
        if (record == null ||
            version == null ||
            (component == null && record.kind.name != type))
          return unavailable;
        latest['version_id'] = version.id;
        latest['type'] = record.kind.name;
        if (component != null) {
          final item = version.components
              .where((c) => c['id'] == component)
              .firstOrNull;
          if (item == null || item['enabled'] == false) return unavailable;
          latest['name'] =
              item['display_name'] ?? item['name'] ?? selection['name'];
        } else {
          latest['name'] = latest['display_name'] = record.displayName;
        }
      }
      if (!mounted ||
          account != cloud.emailSessionRevision.value ||
          _conversation?.id != conversation ||
          _editingQuestion?.id != edit)
        return unavailable;
      _dismissComposerFocus();
      final caret = _composerController.selection;
      if (caret.isValid && !caret.isCollapsed) {
        _composerController.selection = TextSelection.collapsed(
          offset: caret.end,
        );
      }
      if (!_composerController.insertCapability(latest)) return '无法添加，请检查已选标签';
      _activeSkillWorkflow = null;
      return null;
    } catch (_) {
      return '暂时无法确认，请重试';
    }
  }

  void _insertComposerSelection(Map<String, Object?> capability) {
    if (capability['type'] != 'source') _activeSkillWorkflow = null;
    if (!_composerController.insertCapability(capability)) {
      _showReplyError('选择数量已达上限，请先移除一个标签');
    }
    _dismissComposerFocus();
  }

  Widget _buildReadingCompanion() {
    final target = _companionTarget;
    final bookId = target?.source.bookId ?? _selectedReadingTaskBookId;
    if (bookId == null) return const SizedBox.shrink();
    final chat = _conversation?.id == _companionConversationId
        ? _conversation
        : null;
    final hasPassage =
        _readingPassage?.text.isNotEmpty == true ||
        chat?.companionPassageExcerpt?.isNotEmpty == true;
    return ReadingCompanion(
      readingVisible: _readingCompanionOpen,
      key: _readingCompanionKey,
      bookId: bookId,
      target: target,
      originalUnavailable: target == null && _companionHistoryNotice != null,
      onSourceChanged: _changeCompanionSource,
      library: _bookLibrary,
      onOpenNotes: () => unawaited(_openNotesPanel()),
      savedPassageExcerpt: chat?.companionPassageExcerpt,
      savedPassageOrigin: chat?.companionPassageOrigin,
      savedPassageMarkdown:
          _companionHistoryNotice == null && chat?.bookId == bookId
          ? chat?.companionPassage
          : null,
      onPassageOpened: _openReadingPassage,
      onExampleDraft: (prompt) {
        if (_readingCompanionOpen &&
            _companionConversationId != null &&
            _conversation?.id == _companionConversationId) {
          _appendMarketPrompt(prompt);
        }
      },
      onExplainPassage: _explainReadingPassage,
      onContinueExplanation: _continueReadingExplanation,
      onReadingTargetChanged: (source, anchor) => unawaited(
        ReadingBookPreparation.instance.readingTarget(source, anchor),
      ),
      onInkEditingChanged: _onCompanionInkEditingChanged,
      onAnnotationEditingChanged: _onCompanionAnnotationEditingChanged,
      immersive: _companionImmersive,
      toolbarBuilder: _buildCompanionTopBar,
      onDarkChanged: (dark) {
        if (_readingCompanionOpen && _companionDark != dark) {
          setState(() => _companionDark = dark);
        }
      },
      onToggleImmersive: () {
        if (_readingCompanionOpen && !_spaceMenuOpen) {
          setState(() => _companionImmersive = !_companionImmersive);
        }
      },
      onEnterImmersive: () {
        if (_readingCompanionOpen && !_spaceMenuOpen && !_companionImmersive) {
          setState(() => _companionImmersive = true);
        }
      },
      onFreeChat: () => unawaited(_openCurrentCompanionChat()),
      onOpenSidebar: _openReadingSidebar,
      onChatVisibilityChanged: (visible) {
        if (!_readingCompanionOpen) return;
        final keyboardClosing = !visible && _currentKeyboardInset > 0;
        if (_companionChatOpen != visible ||
            _companionChatKeyboardClosing != keyboardClosing ||
            (!visible && _companionMenuOpen)) {
          setState(() {
            _companionChatOpen = visible;
            _companionChatKeyboardClosing = keyboardClosing;
            if (!visible) _companionMenuOpen = false;
          });
          if (visible && _conversation != null) {
            _restoreInlineQuestions(_conversation!);
          } else if (!visible) {
            _closeInlineQuestion();
          }
        }
      },
      discussionBuilder: (reveal, messageId, seed) {
        final history = chat == null
            ? const SizedBox.expand()
            : _conversationBody(
                revealInBook: reveal,
                messageId: messageId,
                seed: seed,
              );
        return _companionHistoryNotice != null
            ? Column(
                children: [
                  Expanded(child: history),
                  Text(_companionHistoryNotice!),
                ],
              )
            : ReadingCompanionComposer(
                key: ValueKey(chat?.id),
                content: Column(
                  children: [
                    Expanded(child: history),
                    LearningNotesStatusBar(conversationId: chat?.id),
                  ],
                ),
                draftHeader: _editingQuestion != null
                    ? Row(
                        children: [
                          Text(_savingMessageEdit ? '正在保存…' : '修改消息'),
                          const Spacer(),
                          IconButton(
                            tooltip: '取消修改',
                            onPressed: _savingMessageEdit
                                ? null
                                : _cancelMessageEdit,
                            icon: const Icon(Icons.close, size: 20),
                          ),
                        ],
                      )
                    : null,
                annotationTray:
                    _editingQuestion == null && _annotations.isNotEmpty
                    ? ChatAnnotationTray(
                        annotations: _annotations,
                        onTap: _reviewAnnotations,
                        onRemove: () => _applyAnnotations(const []),
                      )
                    : null,
                mascot: _pi(reading: true),
                covered: _showsAgentQuestion(_agentClarification.value),
                hintText: hasPassage ? '继续问这段…' : '问问这本书…',
                controller: _composerController,
                focusNode: _companionFocusNode,
                reasoningSelection: _selectedModel,
                reasoningEnabled: _canChangeModelSelection,
                onReasoningChanged: (level) =>
                    _setSelectedModel(_selectedModel.withReasoning(level)),
                onSend: _editingQuestion == null
                    ? _sendFromComposer
                    : _saveMessageEdit,
                onStop: _stopReply,
                onSteer: _localPause != null
                    ? _sendFromComposer
                    : _steerableTaskId == null
                    ? null
                    : _sendAgentInterruption,
                pausing: _checkingProgress,
                onContinue: _continueAction,
                sendingEnabled:
                    !_sendLocked &&
                    !_preparingAttachments &&
                    !_savingMessageEdit,
                generating: _composerGenerating,
                signedIn: _emailSignedIn,
                requestLogin: _ensureEmailSessionForChat,
                onAddAttachment: (action) => unawaited(_addAttachments(action)),
                onDrawingSelected: () => unawaited(_openDrawingBoard()),
                onCapabilitySelected: _insertComposerSelection,
                onOpenMarket: () =>
                    unawaited(_openCompanionMarket(ExtensionKind.skill)),
                onSaveReviewDraft: _saveSkillDraft,
                onReviseReviewDraft: _requestSkillDraftRevision,
                onDismissReviewDraft: _dismissSkillDraftReview,
                onDeleteReviewDraft: _deleteSkillDraft,
                reviewDraft: _pendingSkillDraftReview,
                onSearchFocusChanged: _onReadingTaskSearchFocusChanged,
                attachments: _attachments
                    .where((item) => !item.isAnnotationExplanation)
                    .toList(),
                attachmentPreparationStates: _attachmentPreparer.states,
                onRemoveAttachment: _removeAttachment,
                onRetryAttachment: _retryAttachment,
                onPreviewAttachment: (attachment) => unawaited(
                  _openPendingImage(attachment, fullScreenPreview: true),
                ),
                voiceRecording: _voicePanelVisible,
                voiceCancelArmed: _voiceCancelArmed,
                voiceStarting: _voiceStarting,
                voiceTranscribing: _voiceTranscribing,
                voiceSoundLevel: _voiceSoundLevel,
                onVoiceLongPressStart: _startVoiceInput,
                onVoiceLongPressMove: _updateVoiceCancelGesture,
                onVoiceLongPressEnd: _finishVoiceInput,
                onVoiceLongPressCancel: () => unawaited(_cancelVoiceInput()),
                onMenuOpenChanged: (open) {
                  if (open != _companionMenuOpen &&
                      mounted &&
                      _readingCompanionOpen) {
                    setState(() => _companionMenuOpen = open);
                  }
                },
              );
      },
    );
  }

  Future<void> _changeCompanionSource(BookSourceRecord source) async {
    final current = _companionTarget;
    final task = _conversationBeforeCompanion;
    final bookId = current?.source.bookId ?? _selectedReadingTaskBookId;
    if (task == null || bookId != source.bookId) {
      return;
    }
    final generation = ++_readingTaskGeneration;
    final revision = CapabilityCloudSync.instance.emailSessionRevision;
    final account = revision.value;
    bool currentSelection() =>
        mounted &&
        _readingCompanionOpen &&
        generation == _readingTaskGeneration &&
        revision.value == account;
    final target = await ReadingCompanionTarget.resolve(
      library: _bookLibrary,
      bookId: source.bookId,
      title: current?.title ?? _selectedReadingTaskBookName,
      preferredSourceId: source.id,
    );
    if (!currentSelection()) return;
    if (target == null || target.source.id != source.id) {
      _showReplyError('引文对应的原资料暂不可用');
      return;
    }
    await _historyService.selectReadingSource(
      task.id,
      bookId: source.bookId,
      sourceId: source.id,
    );
    if (!currentSelection()) return;
    _showCompanionTask(task, target, switchingToSourceId: source.id);
  }

  Future<void> _openComposerMarket() async {
    _dismissComposerFocus();
    final conversationId = _conversation?.id;
    final editingId = _editingQuestion?.id;
    bool sameDraft() =>
        mounted &&
        !_readingCompanionOpen &&
        _conversation?.id == conversationId &&
        _editingQuestion?.id == editingId;
    if (!_emailSignedIn && !await _openEmailLogin()) return;
    if (!mounted || !sameDraft()) return;

    final session = CapabilityCloudSync.instance.emailSessionRevision;
    final marketSession = session.value;
    final request = await Navigator.of(context).push<ExtensionChatRequest>(
      MaterialPageRoute(builder: (_) => const ExtensionMarketPage()),
    );
    if (request == null || !sameDraft() || session.value != marketSession) {
      return;
    }

    await _applyMarketRequest(request);
  }

  Future<void> _openExtensionMarket({
    ExtensionKind kind = ExtensionKind.plugin,
    bool initialOfficial = false,
    bool fromSidebar = false,
  }) async {
    final market = ExtensionMarketPage(
      initialKind: kind,
      initialOfficial: initialOfficial,
    );
    final route = !fromSidebar
        ? MaterialPageRoute<ExtensionChatRequest>(builder: (_) => market)
        : PageRouteBuilder<ExtensionChatRequest>(
            transitionDuration: Duration.zero,
            reverseTransitionDuration: Duration.zero,
            pageBuilder: (_, _, _) => market,
          );
    final request = await Navigator.of(context).push(route);
    if (request == null || !mounted) return;
    if (request.startNewChat ||
        request.nativeAction == ExtensionNativeAction.readingExample ||
        request.nativeAction == ExtensionNativeAction.voiceInput ||
        request.nativeAction == ExtensionNativeAction.notes ||
        request.nativeAction == ExtensionNativeAction.library) {
      await _applyMarketRequest(request);
      return;
    }
    if (_readingCompanionOpen && _companionTarget != null) {
      _startCompanionChat(_companionTarget!);
      _showCompanionChatAfterBuild();
    } else {
      await _startNewConversation();
    }
    if (!mounted) return;
    await _applyMarketRequest(request);
  }

  void _rememberReadingTask(int? bookId, AiConversationRecord record) {
    if (record.isReadingCompanion) return;
    if (_conversationBeforeCompanion?.id == record.id) {
      _conversationBeforeCompanion = record;
    }
  }

  void _toggleSpaceMenu() {
    _readingCompanionKey.currentState?.closeReaderPanelForBack();
    if (_voicePanelVisible) unawaited(_cancelVoiceInput());
    _dismissComposerFocus();
    setState(() => _spaceMenuOpen = !_spaceMenuOpen);
  }

  SidebarConversationStatus? _sidebarStatusFor(AiConversationRecord stored) {
    final record = _conversation?.id == stored.id ? _conversation! : stored;
    final question = record.messages.where((node) => node.isUser).lastOrNull;
    if (_stoppingTaskIds.contains(question?.agentTaskId)) {
      return SidebarConversationStatus.pausing;
    }
    final clarification = _agentClarification.value;
    if (clarification?.conversationId == record.id &&
        clarification?.messageId == question?.id) {
      if (clarification!.paused) return SidebarConversationStatus.paused;
      if (clarification.waitingForOperation) {
        return SidebarConversationStatus.waitingForConfirmation;
      }
      if (clarification.questionPanel) {
        return clarification.submitting
            ? SidebarConversationStatus.running
            : SidebarConversationStatus.waitingForAnswer;
      }
    }
    final status = _sidebarStatus.statusFor(record);
    if (status != null) return status;
    if (_conversation?.id == record.id &&
        _isGenerating &&
        question?.id == _pendingReplyParentId &&
        question != null) {
      return SidebarConversationStatus.running;
    }
    return null;
  }

  void _markSidebarResultSeen(
    AiConversationRecord record,
    AiConversationMessage answer, {
    bool fromCompanion = false,
  }) {
    if (_conversation?.id != record.id ||
        fromCompanion != _readingCompanionOpen ||
        (fromCompanion && !_companionChatOpen) ||
        _spaceMenuOpen ||
        _agentClarification.value?.questionPanel == true ||
        ModalRoute.of(context)?.isCurrent != true ||
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
      return;
    }
    unawaited(_sidebarStatus.markSeen(record, answer));
  }

  void _openReadingSidebar() {
    if (_readingCompanionOpen &&
        _readingCompanionKey.currentState?.finishInkForBack() == true) {
      return;
    }
    _sidebarHostKey.currentState?.open();
  }

  void _commitSidebarOpen() {
    ++_readingTaskGeneration;
    if (_voicePanelVisible) unawaited(_cancelVoiceInput());
    _dismissComposerFocus();
  }

  Future<void> _openScheduledStorage({bool reportErrors = false}) async {
    final epoch = ++_scheduleAccountEpoch;
    final old = _scheduledTasks;
    if (old != null) {
      setState(() => _scheduledTasks = null);
      old.dispose();
    }
    try {
      final store = await ScheduledTasks.open();
      if (store == null) return;
      if (!mounted || epoch != _scheduleAccountEpoch) {
        store.dispose();
        return;
      }
      setState(() => _scheduledTasks = store);
      final state = WidgetsBinding.instance.lifecycleState;
      store.foreground(state == null || state == AppLifecycleState.resumed);
    } on Object {
      // An inaccessible account directory must not block ordinary chat.
      if (reportErrors) rethrow;
    }
  }

  Widget? _reportLink() {
    final store = _scheduledTasks;
    final id = _conversation?.id;
    if (store == null || id == null || store.linkedReport(id) == null) {
      return null;
    }
    return ScheduleReportLink(
      store: store,
      conversation: id,
      onFollow: (follow) => _followSchedule(store, follow),
    );
  }

  Future<void> _showSchedules() async {
    _dismissComposerFocus();
    final existing = _scheduledTasks;
    await Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) {
          if (existing != null) {
            return ScheduledTasksPage(
              store: existing,
              onFollow: (follow) => _followSchedule(existing, follow),
            );
          }
          return ScheduleEntry(
            load: () async {
              if (_scheduledTasks == null) {
                await _openScheduledStorage(reportErrors: true);
              }
              return _scheduledTasks;
            },
            onFollow: _followSchedule,
          );
        },
      ),
    );
  }

  /// Inspect the destination before switching. Never paste into an unfinished
  /// message, a pending turn, a voice recording or an annotation draft.
  Future<void> _checkReportDestination(AiConversationRecord? target) async {
    const busy = ScheduleException('π 正在回答，请稍后再发。问题已保留');
    const draft = ScheduleException('这段聊天里还有草稿，请先处理。追问已保留');
    if (_sendLocked ||
        _isSelectingAnswerVersion ||
        _isSelectingQuestionVersion ||
        _isDeletingReply ||
        _savingMessageEdit) {
      throw busy;
    }
    if (_voicePanelVisible || _editingQuestion != null) throw draft;
    if (target == null) return;
    final id = target.id;
    final current = _conversation?.id == id;
    final pending = _pendingCapabilityTask(target);
    if ((current && (_isGenerating || _isContinuingReply)) ||
        pending?.agentTaskPending == true ||
        target.latestUserMessage?.agentClarification?['status'] == 'paused') {
      throw busy;
    }
    final cached = _conversationDrafts[id];
    if ((current && _reportComposerOccupied) ||
        (!current &&
            (cached?.value.text.isNotEmpty == true || cached?.tag != null))) {
      throw draft;
    }
    // Attachment and annotation drafts can still be loading when the route
    // is opened. Check the same keys used by the composer restore path.
    await _annotationSaveQueue.catchError((Object _) {});
    final scope = await _currentDrawingAccountScope();
    final prefs = await SharedPreferences.getInstance();
    final attachments = prefs.getString('home-chat-draft-attachments:$id');
    final notes = prefs.getString('home-chat-annotations:$scope:$id');
    if (attachments != null && _restorableAttachments(attachments).isNotEmpty) {
      throw draft;
    }
    if (notes != null) {
      final data = jsonDecode(notes);
      if (data is List && data.isNotEmpty ||
          data is Map &&
              (data['pending'] != null ||
                  (data['annotations'] as List?)?.isNotEmpty == true ||
                  (data['images'] as List?)?.isNotEmpty == true)) {
        throw draft;
      }
    }
  }

  bool get _reportComposerOccupied =>
      _composerController.messageText.isNotEmpty ||
      _composerController.messageMetadata() != null ||
      _attachments.isNotEmpty ||
      _annotations.isNotEmpty ||
      _pendingAnnotationBatch != null ||
      _editingQuestion != null ||
      _agentClarification.value != null;

  Future<void> _followSchedule(
    ScheduledTasks store,
    ScheduleFollowUp follow,
  ) async {
    final home = ModalRoute.of(context);
    final nav = Navigator.of(context);
    final origin = _conversation?.id;
    const changed = ScheduleException('会话已变化，请重新打开报告');
    void check() {
      if (!mounted ||
          !identical(_scheduledTasks, store) ||
          !follow.active() ||
          home?.isActive != true) {
        throw changed;
      }
      store.checkActive();
    }

    check();
    final id = follow.result.conversation;
    final previous = id == null
        ? null
        : (_conversation?.id == id
              ? _conversation
              : await _historyService.get(id));
    check();
    await _checkReportDestination(previous);
    check();
    if (_conversation?.id != origin) throw changed;
    if (_readingCompanionOpen) _closeReadingCompanion();
    if (_readingCompanionOpen) throw changed;
    if (previous == null) {
      await _startNewConversation();
    } else if (previous.id != _conversation?.id) {
      await _selectSidebarConversation(previous);
    }
    check();
    final current = _conversation;
    if (current == null ||
        (previous == null ? current.id == origin : current.id != previous.id)) {
      throw changed;
    }
    if (_reportComposerOccupied ||
        _isGenerating ||
        _sendLocked ||
        _pendingCapabilityTask(current)?.agentTaskPending == true) {
      throw const ScheduleException('请先处理这段聊天中的消息，追问已保留');
    }
    bool queued = false;
    _composerController.setMessage(follow.question, null, isExplicit: false);
    try {
      await _sendMessage(
        allowSchedule: false,
        beforeQueue: () async {
          check();
          if (_conversation?.id != current.id ||
              _composerController.messageText != follow.question ||
              _attachments.isNotEmpty ||
              _annotations.isNotEmpty ||
              _isGenerating) {
            throw changed;
          }
          await store.attachConversation(follow.result, current.id);
          check();
        },
        onQueued: () {
          queued = true;
          store.keepQuestion(follow.result, '');
          if (home?.isActive == true && follow.active()) {
            nav.popUntil((route) => route == home);
          }
        },
      );
      if (!queued) throw const ScheduleException('未能发送，追问已保留');
    } finally {
      if (!queued &&
          mounted &&
          identical(_scheduledTasks, store) &&
          _conversation?.id == current.id &&
          _composerController.messageText == follow.question &&
          _composerController.messageMetadata() == null) {
        _composerController.setMessage('', null, isExplicit: false);
      }
    }
  }

  ReadingSpaceSidebar _buildReadingSidebar(Key key, VoidCallback onDismiss) {
    void openAfterClose(VoidCallback action, {bool immediate = false}) {
      _sidebarHostKey.currentState?.close(
        afterClose: action,
        immediate: immediate,
      );
    }

    return ReadingSpaceSidebar(
      key: key,
      onDismiss: onDismiss,
      activeConversationId: _readingCompanionOpen
          ? (_companionChatOpen ? _companionConversationId : null)
          : _conversation?.id,
      statusForConversation: _sidebarStatusFor,
      statusChanges: Listenable.merge([
        _sidebarStatus,
        _agentClarification,
        _agentStreamPresentation,
      ]),
      onStatusRecordsChanged: (records) =>
          unawaited(_sidebarStatus.refresh(records)),
      companionMode: _readingCompanionOpen,
      onExitCompanion: () => openAfterClose(_closeReadingCompanion),
      currentBookId: _readingCompanionOpen
          ? _companionTarget?.source.bookId ?? _selectedReadingTaskBookId
          : _selectedReadingTaskBookId ?? _conversation?.bookId,
      currentBookTitle: _selectedReadingTaskBookName.isNotEmpty
          ? _selectedReadingTaskBookName
          : _conversation?.bookName ?? '',
      onNewConversation: () => openAfterClose(_startNewConversationFromTopBar),
      onCreateLearningTask: () => openAfterClose(() async {
        if (await _createLearningTask() && mounted) {
          _openReadingSidebar();
        }
      }),
      onOpenTaskKnowledge: (task) =>
          openAfterClose(() => _openBookLibraryFromSidebar(task: task)),
      onTasksRemoved: _onLearningTasksRemoved,
      onOpenBook: (item) => openAfterClose(
        _readingCompanionOpen
            ? () => _openBookFromSidebar(item)
            : () => _selectReadingTaskFromSidebar(item),
      ),
      onOpenConversation: (record) =>
          openAfterClose(() => _selectSidebarConversation(record)),
      onOpenConversationMatch: (record, messageId) => openAfterClose(
        () => _selectSidebarConversation(record, messageId: messageId),
      ),
      onConversationChanged: (record) {
        _rememberReadingTask(record.bookId, record);
        if (_conversation?.id == record.id) {
          setState(() {
            _conversation = record;
            if (!_readingCompanionOpen) {
              _selectedReadingTaskBookId = record.bookId;
              _selectedReadingTaskBookName = record.bookName;
            }
          });
        }
      },
      onBeforeConversationDeleted: _cancelReplyBeforeConversationDelete,
      onConversationDeleted: _clearDeletedConversation,
      onOpenLibrary: () => openAfterClose(_openBookLibraryFromSidebar),
      onOpenSchedules: () => openAfterClose(_showSchedules),
      unreadSchedules: _scheduledTasks?.unread,
      onOpenAccount: widget.onOpenAccount == null
          ? null
          : () => openAfterClose(widget.onOpenAccount!),
      accountProfile: widget.accountProfile,
      unreadProductMessageCount: ProductMessages.instance.unreadCount,
      onOpenProductMessages: () => openAfterClose(
        () => Navigator.of(context).push<void>(
          MaterialPageRoute<void>(
            settings: const RouteSettings(
              name: PiProductMessagesPage.routeName,
            ),
            builder: (_) => const PiProductMessagesPage(),
          ),
        ),
      ),
      // The market already supplies a single, immediate transition.
      onOpenExtensionMarket: () => openAfterClose(
        () => _openExtensionMarket(fromSidebar: true),
        immediate: true,
      ),
    );
  }

  void _openConversationFromSidebar(
    AiConversationRecord record, {
    String? messageId,
  }) {
    _readingPositions.navigation++;
    _cacheCurrentDraft();
    if (_messagesScrollController.hasClients) {
      _messagesScrollController.jumpTo(_messagesScrollController.offset);
    }
    _activeSkillWorkflow = null;
    _pendingSkillDraftReview = null;
    if (_voicePanelVisible) unawaited(_cancelVoiceInput());
    _readingTaskGeneration++;
    _dismissComposerFocus();
    _leaveReplyRunningInBackground();
    _clearEmptyStoppedReply();
    setState(() {
      _latestScrollEpoch++;
      _latestScrollAnimating = false;
      _scrollToBottomAnimating = false;
      _showScrollToBottom = false;
      _replyBodyOverflowsMessageCanvas = false;
      _conversation = record;
      _conversationFocusMessageId = messageId;
      _conversationPresentationRevision++;
      _continuingReplyId = null;
      _pendingContinuationMessageId = null;
      _isContinuingReply = false;
      if (!_readingCompanionOpen) {
        _selectedReadingTaskBookId = record.bookId;
        _selectedReadingTaskBookName = record.bookName;
      }
      _messages
        ..clear()
        ..addAll(record.messages);
      _followLatestMessage = true;
      _userScrollingMessages = false;
      _spaceMenuOpen = false;
    });
    _restoreConversationDraft(record);
    unawaited(_loadConversationLearningTask(record));
    unawaited(_resumePendingCapabilityTask(record));
    unawaited(_reconcileDraftTags(record.id));
    // The new reverse viewport starts at the latest reply. Its own post-layout
    // restoration gives explicit message links priority over reading history.
  }

  Future<void> _cancelReplyBeforeConversationDelete(
    AiConversationRecord record,
  ) async {
    await _associateStoredConversationShares(record);
    await CapabilityCloudSync.instance.revokeConversationShares(record.id);
    final pendingTaskIds = record.nodes
        .where((message) => message.isUser && message.agentTaskId != null)
        .where(
          (message) => !record.nodes.any((node) {
            if (node.parentMessageId != message.id ||
                node.isUser ||
                node.isDeletedMarker ||
                node.isIncomplete ||
                (node.text.trim().isEmpty &&
                    node.agentResultCards.isEmpty &&
                    !node.hasA2uiReadingSources)) {
              return false;
            }
            return message.agentTaskPending
                ? node.agentTaskId == message.agentTaskId
                : true;
          }),
        )
        .map((message) => message.agentTaskId!)
        .toSet();
    for (final taskId in pendingTaskIds) {
      if (_pendingCapabilityTaskCreationIds.contains(taskId)) {
        _cancelCapabilityTaskAfterCreateIds.add(taskId);
      }
      unawaited(
        CapabilityCloudSync.instance
            .cancelTask(taskId)
            .then<void>((_) {})
            .catchError((Object _) {}),
      );
    }
    if (_conversation?.id != record.id) return;
    _requestGeneration++;
    _activeCapabilityTaskId = null;
    _pendingReplyParentId = null;
    _pendingContinuationMessageId = null;
    _continuingReplyId = null;
    _isContinuingReply = false;
    _clearStreamingReply();
    if (mounted) {
      setState(() {
        _isGenerating = false;
      });
    }
  }

  Future<void> _associateStoredConversationShares(
    AiConversationRecord record,
  ) async {
    final preferences = await SharedPreferences.getInstance();
    for (final answer in record.nodes.where((node) => !node.isUser)) {
      final key = 'chat-share.${record.id}.${answer.id}';
      final shareId = preferences.getString('$key.id');
      if (shareId != null) {
        await CapabilityCloudSync.instance.associateChatShare(
          shareId,
          conversationId: record.id,
        );
      }
    }
  }

  void _clearDeletedConversation(AiConversationRecord record) {
    unawaited(_readingPositions.removeConversation(record.id));
    if (_conversationBeforeCompanion?.id == record.id) {
      _conversationBeforeCompanion = AiConversationRecord.empty(
        bookId: record.bookId,
        bookName: record.bookName,
        learningTaskId: record.learningTaskId,
        enableAutoTitle: true,
      );
    }
    if (_conversation?.id != record.id) return;
    final task = _conversationBeforeCompanion;
    final target = _companionTarget;
    if (_readingCompanionOpen && task != null && target != null) {
      _showCompanionTask(task, target);
      return;
    }
    if (_voicePanelVisible) unawaited(_cancelVoiceInput());
    _readingTaskGeneration++;
    final bookId = _selectedReadingTaskBookId ?? record.bookId;
    final bookName = _selectedReadingTaskBookName.trim().isNotEmpty
        ? _selectedReadingTaskBookName
        : record.bookName;
    final conversation = AiConversationRecord.empty(
      bookId: bookId,
      bookName: bookName,
      learningTaskId: record.learningTaskId,
      enableAutoTitle: true,
    );
    setState(() {
      _conversation = conversation;
      _conversationPresentationRevision++;
      _activeSkillWorkflow = null;
      _pendingSkillDraftReview = null;
      _continuingReplyId = null;
      _pendingContinuationMessageId = null;
      _isContinuingReply = false;
      _selectedReadingTaskBookId = bookId;
      _selectedReadingTaskBookName = bookName;
      _messages.clear();
      _clearStreamingReply();
      _isGenerating = false;
      _followLatestMessage = true;
      _userScrollingMessages = false;
    });
    _restoreConversationDraft(conversation);
  }

  Future<void> _loadConversationLearningTask(
    AiConversationRecord record,
  ) async {
    try {
      final id = record.learningTaskId;
      final task = id == null
          ? null
          : (await (await LearningSpaceStore.open()).tasks())
                .where((item) => item.id == id)
                .firstOrNull;
      if (mounted &&
          _conversation?.id == record.id &&
          _conversation?.learningTaskId == id &&
          !_readingCompanionOpen) {
        setState(() => _selectedLearningTask = task);
      }
    } catch (_) {
      // The saved conversation remains available if task metadata cannot load.
    }
  }

  Future<void> _openBookLibraryFromSidebar({
    LearningTask? task,
    int? initialBaseId,
    String? readingExample,
  }) async {
    if (_voicePanelVisible) unawaited(_cancelVoiceInput());
    _dismissComposerFocus();
    final homeRoute = ModalRoute.of(context);
    final navigator = Navigator.of(context);
    await navigator.push<void>(
      MaterialPageRoute(
        builder: (_) => LearningMaterialLibraryPage(
          task: task,
          initialBaseId: initialBaseId,
          selectingBook: readingExample != null,
          onReadBook: (origin, bookId) async {
            final originRoute = ModalRoute.of(origin);
            final revision = CapabilityCloudSync.instance.emailSessionRevision;
            final account = revision.value;
            bool isOriginCurrent() =>
                originRoute?.isCurrent == true && revision.value == account;
            if (homeRoute == null || !isOriginCurrent()) return;
            try {
              final item = await _bookLibrary.getBookLibraryItem(bookId);
              if (!mounted || !origin.mounted || !isOriginCurrent()) return;
              if (item == null) {
                _showReplyError('这本书暂不可用，请重试');
                return;
              }
              await _openLearningBook(
                item,
                readingExample: readingExample,
                fromTaskId: task?.id,
                importContext: origin,
                isOriginCurrent: isOriginCurrent,
                onReaderReady: () =>
                    navigator.popUntil((route) => identical(route, homeRoute)),
              );
            } catch (_) {
              if (mounted && isOriginCurrent()) {
                _showReplyError('打开书籍失败，请重试');
              }
            }
          },
        ),
      ),
    );
    if (!mounted) return;
    setState(() {
      _clearEmptyStoppedReply();
      _conversationPresentationRevision++;
    });
  }

  Future<void> _openBookFromSidebar(BookLibraryItem item) async {
    final target = _companionTarget;
    if (_readingCompanionOpen &&
        target != null &&
        target.source.bookId == item.book.id) {
      return;
    }
    final revision = CapabilityCloudSync.instance.emailSessionRevision;
    final account = revision.value;
    final generation = ++_readingTaskGeneration;
    try {
      final tasks = await (await LearningSpaceStore.open()).tasks();
      if (!mounted ||
          !_readingCompanionOpen ||
          generation != _readingTaskGeneration ||
          account != revision.value) {
        return;
      }
      final task = tasks
          .where((task) => task.bookId == item.book.id)
          .firstOrNull;
      await _openLearningBook(item, fromTaskId: task?.id);
    } catch (_) {
      if (mounted &&
          account == revision.value &&
          generation == _readingTaskGeneration) {
        _showReplyError('暂时无法确认阅读任务，请重试');
      }
    }
  }

  void _showCompanionTask(
    AiConversationRecord task,
    ReadingCompanionTarget? target, {
    AiConversationRecord? history,
    int? bookId,
    String? title,
    int? switchingToSourceId,
  }) {
    final targetBookId = target?.source.bookId ?? bookId;
    if (targetBookId == null) return;
    _readingCompanionKey.currentState?.closeChatForBack(
      switchingToSourceId: switchingToSourceId,
    );
    final next = history ?? task;
    if (_conversation?.id != next.id) _openConversationFromSidebar(next);
    setState(() {
      _companionTarget = target;
      _conversationBeforeCompanion = task;
      _selectedReadingTaskBookId = targetBookId;
      _selectedReadingTaskBookName = target?.title ?? title ?? task.bookName;
      _companionHistoryNotice = null;
      _readingPassage = null;
      _companionExplanationSeed = null;
      _companionConversationId = history?.id;
      _companionMenuOpen = false;
    });
  }

  Future<void> _selectSidebarConversation(
    AiConversationRecord record, {
    String? messageId,
  }) async {
    final revision = CapabilityCloudSync.instance.emailSessionRevision;
    final account = revision.value;
    bool sameAccount() => mounted && revision.value == account;
    final fromReader = _readingCompanionOpen;
    if (!record.isReadingCompanion) {
      _flushAgentQuestionDraft();
      _flushInlineDraft();
      await _agentQuestionDraftWrite.catchError((Object _) {});
      if (!sameAccount()) return;
      final latest = await _historyService.get(record.id);
      if (!sameAccount()) return;
      if (latest == null || fromReader != _readingCompanionOpen) return;
      record = latest;
    }
    int? activeTaskId;
    if (record.learningTaskId case final taskId?) {
      try {
        final store = await LearningSpaceStore.open();
        final membership = await store.taskMembership(taskId);
        if (!sameAccount()) return;
        if (fromReader != _readingCompanionOpen) return;
        if (membership == LearningTaskMembership.absent) {
          _showReplyError('这条会话不在当前账号的学习任务中');
          return;
        }
        if (membership == LearningTaskMembership.active) {
          activeTaskId = taskId;
          if (_readingCompanionOpen && !record.isReadingCompanion) {
            final task = (await store.tasks())
                .where((t) => t.id == taskId)
                .firstOrNull;
            if (!sameAccount() ||
                !_readingCompanionOpen ||
                task?.bookId != record.bookId) {
              return;
            }
          }
        }
      } catch (_) {
        if (sameAccount()) _showReplyError('无法确认会话归属，请重试');
        return;
      }
    }
    if (!record.isReadingCompanion && !_readingCompanionOpen) {
      _openConversationFromSidebar(record, messageId: messageId);
      return;
    }
    final bookId = record.bookId;
    if (bookId == null ||
        (!record.isReadingCompanion && activeTaskId == null)) {
      return;
    }
    if (!_companionPreferences.enabled.value) {
      _showReplyError('请在技能·插件中启用伴读');
      return;
    }
    final generation = ++_readingTaskGeneration;
    try {
      var target = await ReadingCompanionTarget.resolve(
        library: _bookLibrary,
        bookId: bookId,
        title: record.bookName,
        preferredSourceId: record.companionSourceId,
      );
      if (!sameAccount() || generation != _readingTaskGeneration) return;
      if (record.isReadingCompanion &&
          record.companionSourceId == null &&
          target?.sources.length != 1) {
        target = null;
      }
      _enterLearningReader(
        bookId,
        record.bookName,
        target,
        history: record,
        taskId: activeTaskId,
      );
      _showCompanionChatAfterBuild(messageId: messageId);
      if (record.isReadingCompanion) await _markCompanionOpened(record.id);
    } catch (_) {
      if (sameAccount() && generation == _readingTaskGeneration) {
        _showReplyError('打开伴读记录失败，请重试');
      }
    }
  }

  Future<void> _markCompanionOpened(String id) async {
    try {
      await _historyService.markCompanionOpened(id);
    } catch (_) {
      if (mounted && _readingCompanionOpen && _conversation?.id == id) {
        _showReplyError('最近打开时间未能保存');
      }
    }
  }

  void _showCompanionChatAfterBuild({String? messageId}) {
    final conversationId = _companionConversationId;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted &&
          _readingCompanionOpen &&
          _conversation?.id == conversationId) {
        _readingCompanionKey.currentState?.openHistoryChat(
          messageId: messageId,
        );
      }
    });
  }

  String get _spaceTitle => '学习空间';

  List<Map<String, Object?>> get _activeQuestionSubmissions =>
      _submittedQuestions(
        _savedQuestionPresentation(
          _conversation?.nodeById(_pendingReplyParentId ?? ''),
          _activeRemoteAgentTaskId ?? _activeCapabilityTaskId,
        ),
      );

  bool _showsAgentQuestion(_AgentClarification? clarification) {
    final question = _visibleQuestion(clarification);
    return question != null &&
        question.questionPanel &&
        question.conversationId == _conversation?.id &&
        (!_readingCompanionOpen || _companionChatOpen);
  }

  @override
  Widget build(BuildContext context) {
    return ReadingSidebarHost(
      key: _sidebarHostKey,
      dragEnabled:
          (!_readingCompanionOpen || _companionChatOpen) &&
          !_voicePanelVisible &&
          !_composerExpanded &&
          !_attachmentPanelOpen &&
          !_attachmentPanelPending &&
          !_spaceMenuOpen &&
          !_textAnnotationEditorVisible &&
          !_showsAgentQuestion(_agentClarification.value),
      onOpen: _commitSidebarOpen,
      sidebarBuilder: _buildReadingSidebar,
      child: _buildHomeCanvas(context),
    );
  }

  Widget _buildHomeCanvas(BuildContext context) {
    final windowContext = context;
    final companionMenuWasOpen = _companionMenuOpen;
    final bottomSafeArea = MediaQuery.viewPaddingOf(context).bottom;
    final keepComposerFixed =
        _keyboardOverlayKeepsComposerFixed || _taskSearchKeepsComposerFixed;
    final keepViewportFixed =
        keepComposerFixed ||
        _companionInkEditing ||
        _companionInkKeyboardClosing ||
        _companionChatOpen ||
        _companionChatKeyboardClosing ||
        _companionAnnotationEditing ||
        _companionAnnotationKeyboardClosing;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: _readingCompanionOpen && _companionDark
            ? Brightness.light
            : Brightness.dark,
        systemNavigationBarColor: _readingCompanionOpen && _companionDark
            ? const Color(0xFF191B1E)
            : const Color(0xFFFDFDFD),
        systemNavigationBarIconBrightness:
            _readingCompanionOpen && _companionDark
            ? Brightness.light
            : Brightness.dark,
        systemNavigationBarDividerColor: Colors.transparent,
      ),
      child: PopScope<void>(
        canPop:
            _allowAgentQuestionPop ||
            (!_voicePanelVisible &&
                !_composerExpanded &&
                !_attachmentPanelOpen &&
                !_attachmentPanelPending &&
                !_readingCompanionOpen &&
                !_spaceMenuOpen &&
                !_showsAgentQuestion(_agentClarification.value)),
        onPopInvokedWithResult: (didPop, _) {
          if (_sidebarHostKey.currentState?.active == true) return;
          if (didPop) {
            if (_allowAgentQuestionPop) _allowAgentQuestionPop = false;
            return;
          }
          if (_showsAgentQuestion(_agentClarification.value)) {
            if (MediaQuery.viewInsetsOf(context).bottom > 0) {
              FocusManager.instance.primaryFocus?.unfocus();
            } else if (_inline.panel != null &&
                _agentClarification.value?.questionPanel != true) {
              _closeInlineQuestion();
            } else {
              unawaited(_pauseAgentQuestion(leavePage: true));
            }
            return;
          }
          if (_voicePanelVisible) {
            unawaited(_cancelVoiceInput());
            return;
          }
          if (_composerExpanded) {
            _setComposerExpanded(false);
            return;
          }
          if (_attachmentPanelOpen || _attachmentPanelPending) {
            _setAttachmentPanel(open: false);
            return;
          }
          if (_readingCompanionOpen && !_spaceMenuOpen) {
            if (_readingCompanionKey.currentState?.closeReaderPanelForBack() ==
                true) {
              return;
            }
            if (companionMenuWasOpen ||
                _readingCompanionKey.currentState?.closeChatForBack() == true) {
              return;
            }
            _closeReadingCompanion();
            return;
          }
          if (!_spaceMenuOpen) return;
          setState(() => _spaceMenuOpen = false);
        },
        child: Scaffold(
          backgroundColor: _readingCompanionOpen && _companionDark
              ? const Color(0xFF191B1E)
              : const Color(0xFFFDFDFD),
          resizeToAvoidBottomInset: !keepViewportFixed,
          body: SafeArea(
            maintainBottomViewPadding: keepViewportFixed,
            child: LayoutBuilder(
              builder: (context, constraints) {
                final dockPi =
                    _messages.isNotEmpty || _isPreparingToSend || _isGenerating;
                final conversation = SizedBox.expand(
                  child: Stack(
                    children: [
                      if (!dockPi)
                        Builder(
                          builder: (context) {
                            final hidden =
                                MediaQuery.viewInsetsOf(windowContext).bottom >
                                    0 &&
                                !keepComposerFixed;
                            final titleTop =
                                constraints.maxHeight *
                                (constraints.maxHeight >= 680 ? .38 : .34);
                            final bodyWidth = min(
                              (constraints.maxWidth * .16).clamp(78.0, 126.0),
                              max(0.0, (titleTop - 66) / 1.5),
                            );
                            final showPi = bodyWidth >= 32;
                            return Positioned(
                              top:
                                  titleTop -
                                  (showPi ? bodyWidth * 1.5 + 18 : 0),
                              left: 20,
                              right: 20,
                              child: IgnorePointer(
                                ignoring: hidden,
                                child: ExcludeSemantics(
                                  excluding: hidden,
                                  child: AnimatedOpacity(
                                    duration: const Duration(milliseconds: 240),
                                    curve: Curves.easeInOut,
                                    opacity: hidden ? 0 : 1,
                                    child: _WelcomeCopy(
                                      profile: widget.accountProfile,
                                      mascot: showPi
                                          ? TickerMode(
                                              enabled:
                                                  !hidden && !_composerExpanded,
                                              child: _pi(homeWidth: bodyWidth),
                                            )
                                          : null,
                                    ),
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                      AnimatedPositioned(
                        duration: const Duration(milliseconds: 220),
                        curve: Curves.easeInOutCubic,
                        top: _composerExpanded ? 0 : 44,
                        left: _composerExpanded ? 0 : _chatHorizontalInset,
                        right: _composerExpanded ? 0 : _chatHorizontalInset,
                        bottom: 0,
                        child: LayoutBuilder(
                          builder: (context, constraints) {
                            final expanded = _composerExpanded;
                            final chat = Column(
                              children: [
                                Expanded(
                                  child: _readingCompanionOpen
                                      ? const SizedBox.expand()
                                      : _conversationBody(),
                                ),
                                LearningNotesStatusBar(
                                  conversationId: _conversation?.id,
                                ),
                                if (_isPreparingToSend || _isGenerating)
                                  ValueListenableBuilder<
                                    _AgentStreamPresentation
                                  >(
                                    valueListenable: _agentStreamPresentation,
                                    builder: (_, progress, _) =>
                                        UiExtensionSlot(
                                          slot: 'task.status',
                                          status: _isPreparingToSend
                                              ? '准备中'
                                              : progress.currentStep.isEmpty
                                              ? '执行中'
                                              : progress.currentStep,
                                        ),
                                  ),
                                if (!expanded)
                                  UiExtensionSlot(
                                    slot: 'chat.action',
                                    onSelectCapability: (selection) =>
                                        _applyMarketRequest(
                                          ExtensionChatRequest(selection),
                                        ),
                                  ),
                                ValueListenableBuilder<bool>(
                                  valueListenable: _keyboardInsetsChanging,
                                  builder: (context, keyboardInsetsChanging, _) {
                                    final keyboardVisible =
                                        MediaQuery.viewInsetsOf(
                                          context,
                                        ).bottom >
                                        0;
                                    final attachmentDraft = (
                                      _conversation?.id,
                                      _editingQuestion?.id,
                                    );
                                    return AnimatedSize(
                                      duration:
                                          _composerSizeTransitioning &&
                                              !keyboardInsetsChanging &&
                                              !(expanded && keyboardVisible)
                                          ? const Duration(milliseconds: 220)
                                          // Duration.zero can synchronously
                                          // re-dirty RenderAnimatedSize.
                                          : const Duration(milliseconds: 1),
                                      curve: Curves.easeInOutCubic,
                                      alignment: Alignment.bottomCenter,
                                      child: ConstrainedBox(
                                        constraints: BoxConstraints(
                                          maxHeight:
                                              expanded ||
                                                  _attachments.isNotEmpty ||
                                                  _annotations.isNotEmpty
                                              ? constraints.maxHeight
                                              : constraints.maxHeight * .65,
                                        ),
                                        child: SizedBox(
                                          height: expanded
                                              ? constraints.maxHeight
                                              : null,
                                          width: double.infinity,
                                          child: Padding(
                                            padding: EdgeInsets.only(
                                              bottom: expanded
                                                  ? 0
                                                  : _chatBottomInset,
                                            ),
                                            child: ValueListenableBuilder<_AgentClarification?>(
                                              valueListenable:
                                                  _agentClarification,
                                              builder:
                                                  (
                                                    context,
                                                    clarification,
                                                    composer,
                                                  ) {
                                                    final covered =
                                                        _showsAgentQuestion(
                                                          clarification,
                                                        );
                                                    return Visibility(
                                                      visible: !covered,
                                                      maintainSize: true,
                                                      maintainAnimation: true,
                                                      maintainState: true,
                                                      child: composer!,
                                                    );
                                                  },
                                              child: _HomeComposer(
                                                pausing: _checkingProgress,
                                                onCompressContext:
                                                    _compressCurrentContext,
                                                compressing: _compressing,
                                                contextSnapshot:
                                                    compressibleSnapshot(
                                                      _messages,
                                                    ),
                                                contextBusy:
                                                    _isGenerating ||
                                                    _isPreparingToSend ||
                                                    _pausePending,
                                                key: _composerKey,
                                                mascot: dockPi ? _pi() : null,
                                                annotations: _annotations,
                                                onReviewAnnotations:
                                                    _reviewAnnotations,
                                                onRemoveAnnotations: () =>
                                                    _applyAnnotations(const []),
                                                onPreviewImage: (item) =>
                                                    unawaited(
                                                      _openPendingImage(
                                                        item,
                                                        fullScreenPreview: true,
                                                      ),
                                                    ),
                                                onRequestLogin: _openEmailLogin,
                                                isSignedIn: _emailSignedIn,
                                                onOpenMarket: () => unawaited(
                                                  _openComposerMarket(),
                                                ),
                                                controller: _composerController,
                                                focusNode: _composerFocusNode,
                                                modelSelection: _selectedModel,
                                                modelSelectionEnabled:
                                                    _canChangeModelSelection,
                                                onDrawingSelected: () =>
                                                    unawaited(
                                                      _openDrawingBoard(),
                                                    ),
                                                onCapabilitySelected:
                                                    _insertComposerSelection,
                                                pendingSkillDraftReview:
                                                    _pendingSkillDraftReview,
                                                onSaveSkillDraft:
                                                    _saveSkillDraft,
                                                onReviseSkillDraft:
                                                    _requestSkillDraftRevision,
                                                onDismissSkillDraftReview:
                                                    _dismissSkillDraftReview,
                                                onDeleteSkillDraft:
                                                    _deleteSkillDraft,
                                                onModelSelectionChanged:
                                                    _setSelectedModel,
                                                bookLibrary: _bookLibrary,
                                                learningTask:
                                                    _selectedLearningTask,
                                                onSelectLearningTask:
                                                    _selectLearningTask,
                                                onLearningTasksRemoved:
                                                    _onLearningTasksRemoved,
                                                onCreateLearningTask:
                                                    _createLearningTask,
                                                onReadingTaskSearchFocusChanged:
                                                    _onReadingTaskSearchFocusChanged,
                                                onStartIndependent:
                                                    _startIndependentConversation,
                                                isGenerating:
                                                    _composerGenerating,
                                                canSteerActiveTask:
                                                    _steerableTaskId != null ||
                                                    _localPause != null,
                                                onContinue: _continueAction,
                                                isEditingMessage:
                                                    _editingQuestion != null,
                                                isSavingMessageEdit:
                                                    _savingMessageEdit,
                                                expanded: expanded,
                                                onToggleExpanded: () =>
                                                    _setComposerExpanded(
                                                      !_composerExpanded,
                                                    ),
                                                onSend: _editingQuestion == null
                                                    ? _sendFromComposer
                                                    : _saveMessageEdit,
                                                onSteer: _localPause == null
                                                    ? _sendAgentInterruption
                                                    : _sendFromComposer,
                                                onCancelMessageEdit:
                                                    _cancelMessageEdit,
                                                onStop: _stopReply,
                                                voiceRecording:
                                                    _voicePanelVisible,
                                                voiceCancelArmed:
                                                    _voiceCancelArmed,
                                                voiceStarting: _voiceStarting,
                                                voiceTranscribing:
                                                    _voiceTranscribing,
                                                voiceSoundLevel:
                                                    _voiceSoundLevel,
                                                attachments: _attachments
                                                    .where(
                                                      (item) => !item
                                                          .isAnnotationExplanation,
                                                    )
                                                    .toList(),
                                                attachmentPreparationStates:
                                                    _attachmentPreparer.states,
                                                onRetryAttachment:
                                                    _retryAttachment,
                                                preparingAttachments:
                                                    _preparingAttachments,
                                                attachmentPanelOpen:
                                                    _attachmentPanelOpen,
                                                attachmentPanelPending:
                                                    _attachmentPanelPending,
                                                resizeToAvoidBottomInset:
                                                    !keepComposerFixed,
                                                onToggleAttachmentPanel:
                                                    _toggleAttachmentPanel,
                                                onAddAttachment:
                                                    _addAttachments,
                                                onRecentImageSelected:
                                                    (path, assetId) =>
                                                        _addRecentImageToDraft(
                                                          path,
                                                          assetId,
                                                          attachmentDraft,
                                                        ),
                                                onRemoveAttachment:
                                                    _removeAttachment,
                                                onVoiceLongPressStart:
                                                    _startVoiceInput,
                                                onVoiceLongPressMove:
                                                    _updateVoiceCancelGesture,
                                                onVoiceLongPressEnd:
                                                    _finishVoiceInput,
                                                onVoiceLongPressCancel: () =>
                                                    unawaited(
                                                      _cancelVoiceInput(),
                                                    ),
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                    );
                                  },
                                ),
                              ],
                            );
                            return ComposerMenuViewport(child: chat);
                          },
                        ),
                      ),
                    ],
                  ),
                );
                return SizedBox.expand(
                  child: Stack(
                    children: [
                      _ReadingModeTransition(
                        companionOpen: _readingCompanionOpen,
                        home: conversation,
                        companion: MediaQuery(
                          data:
                              (_agentQuestionOwnsLayoutLock ||
                                      _taskSearchKeepsComposerFixed ||
                                      _unlockKeyboardOverlayLayoutAfterImeHides) &&
                                  _companionChatOpen
                              ? MediaQuery.of(
                                  context,
                                ).removeViewInsets(removeBottom: true)
                              : MediaQuery.of(context),
                          child: _buildReadingCompanion(),
                        ),
                      ),
                      // Keep the menu above the conversation canvas and composer.
                      if (_spaceMenuOpen) ...[
                        Positioned(
                          top: _readingCompanionOpen
                              ? readingCompanionToolbarHeight(context)
                              : 45,
                          left: 0,
                          right: 0,
                          bottom: 0,
                          child: GestureDetector(
                            onTap: () => setState(() => _spaceMenuOpen = false),
                            behavior: HitTestBehavior.opaque,
                            child: const SizedBox.expand(),
                          ),
                        ),
                      ],
                      if (!_composerExpanded && !_readingCompanionOpen)
                        _buildTopBar(showNewConversation: _messages.isNotEmpty),
                      _buildAgentQuestionOverlay(
                        windowContext,
                        constraints,
                        bottomSafeArea,
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildAgentQuestionOverlay(
    BuildContext windowContext,
    BoxConstraints constraints,
    double bottomSafeArea,
  ) => ValueListenableBuilder<_AgentClarification?>(
    valueListenable: _agentClarification,
    builder: (context, legacy, _) {
      final clarification = _visibleQuestion(legacy);
      if (clarification == null ||
          (!clarification.questionPanel &&
              !clarification.waitingForOperation) ||
          clarification.conversationId != _conversation?.id ||
          (_readingCompanionOpen && !_companionChatOpen) ||
          clarification.surfaceIds.isEmpty) {
        return const SizedBox.shrink();
      }
      final keyboardInset = MediaQuery.viewInsetsOf(windowContext).bottom;
      final companion = _readingCompanionOpen && _companionChatOpen;
      final anchorBottom = companion
          ? readingCompanionDiscussionBottomInset
          : (_composerExpanded ? 0.0 : _chatBottomInset);
      final horizontalInset = companion
          ? readingCompanionDiscussionHorizontalInset
          : (_composerExpanded ? 0.0 : _chatHorizontalInset);
      final theme = agentSurfaceTheme(
        context,
        brightness: companion
            ? (_companionDark ? Brightness.dark : Brightness.light)
            : null,
      );
      final surfaces = clarification.surfaceIds
          .map(clarification.processor.model.getSurface)
          .nonNulls
          .toList(growable: false);
      if (surfaces.isEmpty) return const SizedBox.shrink();
      final content = clarification.questionPanel
          ? a2ui_flutter.A2uiSurface(
              key: ObjectKey(surfaces.first),
              surface: surfaces.first,
            )
          : SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final surface in surfaces)
                    a2ui_flutter.A2uiSurface(
                      key: ObjectKey(surface),
                      surface: surface,
                    ),
                ],
              ),
            );
      return buildAgentQuestionOverlayLayout(
        keyboardInset: keyboardInset,
        anchorBottom: anchorBottom,
        bottomSafeArea: bottomSafeArea,
        horizontalInset: horizontalInset,
        availableHeight: constraints.maxHeight,
        onTapBackdrop: identical(clarification, _inline.panel)
            ? _collapseInlineFromChat
            : null,
        child: Theme(
          data: theme,
          child: Material(
            color: theme.colorScheme.surface,
            surfaceTintColor: Colors.transparent,
            elevation: 6,
            shadowColor: Colors.black.withValues(alpha: .2),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: BorderSide(color: theme.colorScheme.outlineVariant),
            ),
            clipBehavior: Clip.antiAlias,
            child: Padding(
              padding: identical(clarification, _inline.panel)
                  ? EdgeInsets.zero
                  : const EdgeInsets.all(16),
              child: IgnorePointer(
                ignoring: clarification.submitting,
                child: ExcludeFocus(
                  excluding: clarification.submitting,
                  child: MediaQuery.removeViewInsets(
                    context: context,
                    removeBottom: true,
                    child: content,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    },
  );

  double get _topBarIconSize => isLearningTablet(context) ? 25.5 : 22.95;

  Widget _spaceSwitcher() {
    final phone = !isLearningTablet(context);
    final button = _SpaceSwitcher(
      phone: phone,
      title: _spaceTitle,
      expanded: _spaceMenuOpen,
      onToggle: _toggleSpaceMenu,
    );
    if (!_spaceMenuOpen) return button;
    return _AnchoredSpaceMenu(
      phone: phone,
      button: button,
      menu: _SpaceMenu(
        phone: phone,
        onClose: () => setState(() => _spaceMenuOpen = false),
      ),
    );
  }

  Widget _buildCompanionTopBar(
    BuildContext context,
    Widget? formats,
    Widget? extension,
    Widget? actions,
  ) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final ink = dark ? const Color(0xFFE6E3DC) : const Color(0xFF262626);
    final wide = MediaQuery.sizeOf(context).width >= 600;

    void openSidebar() {
      _readingCompanionKey.currentState?.closeReaderPanelForBack();
      _openReadingSidebar();
    }

    return Material(
      color: dark ? const Color(0xFF191B1E) : const Color(0xFFFEFEFE),
      child: ReadingCompanionToolbar(
        formats: formats,
        leading: [
          ReadingCompanionSidebarButton(onPressed: openSidebar, color: ink),
          ?extension,
        ],
        trailing: [
          ?actions,
          IconButton(
            tooltip: '笔记',
            icon: CapabilityArtwork(
              catalogId: 'notes',
              kind: 'plugin',
              size: wide ? 25.5 : 22,
            ),
            onPressed: () {
              _readingCompanionKey.currentState?.closeReaderPanelForBack();
              unawaited(_openNotesPanel());
            },
          ),
        ],
      ),
    );
  }

  Widget _buildTopBar({required bool showNewConversation}) {
    final showCompanion = _companionPreferences.enabled.value;
    final showNewOnLeft =
        showNewConversation &&
        showCompanion &&
        MediaQuery.sizeOf(context).width < 412;
    final rightControls =
        44.0 +
        (showCompanion ? 44 : 0) +
        (showNewConversation && !showNewOnLeft ? 44 : 0);
    return Positioned(
      top: 0,
      left: 14,
      right: 14,
      height: 44,
      child: Stack(
        alignment: Alignment.center,
        clipBehavior: Clip.none,
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: Semantics(
              button: true,
              label: '打开侧边栏',
              child: IconButton(
                onPressed: _openReadingSidebar,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints.tightFor(
                  width: 44,
                  height: 44,
                ),
                splashRadius: 24,
                icon: SvgPicture.asset(
                  'assets/images/home_sidebar_icon.svg',
                  width: _topBarIconSize,
                  height: _topBarIconSize,
                  fit: BoxFit.contain,
                ),
              ),
            ),
          ),
          if (showNewOnLeft)
            Positioned(left: 44, child: _newConversationTopButton()),
          Align(
            alignment: Alignment.centerRight,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (showCompanion)
                  SizedBox.square(
                    dimension: 44,
                    child: IconButton(
                      tooltip: '超级阅读插件',
                      onPressed: () {
                        _dismissComposerFocus();
                        if (_selectedLearningTask?.bookId == null) {
                          _showReplyError('请先在「学习任务」中选择一本书');
                          return;
                        }
                        unawaited(_openSelectedTaskCompanion());
                      },
                      padding: EdgeInsets.zero,
                      icon: CapabilityArtwork(
                        catalogId: 'reading-companion',
                        kind: 'plugin',
                        size: _topBarIconSize,
                      ),
                    ),
                  ),
                Semantics(
                  button: true,
                  label: '笔记',
                  child: InkResponse(
                    onTap: () => unawaited(_openNotesPanel()),
                    radius: 22,
                    child: SizedBox(
                      width: 44,
                      height: 44,
                      child: Center(
                        child: CapabilityArtwork(
                          catalogId: 'notes',
                          kind: 'plugin',
                          size: _topBarIconSize,
                        ),
                      ),
                    ),
                  ),
                ),
                if (showNewConversation && !showNewOnLeft)
                  _newConversationTopButton(),
              ],
            ),
          ),
          Positioned.fill(
            left: rightControls,
            right: rightControls,
            child: Align(alignment: Alignment.center, child: _spaceSwitcher()),
          ),
        ],
      ),
    );
  }

  Widget _newConversationTopButton() => IconButton(
    tooltip: '新建会话',
    onPressed: _startNewConversationFromTopBar,
    padding: EdgeInsets.zero,
    constraints: const BoxConstraints.tightFor(width: 44, height: 44),
    icon: SvgPicture.asset(
      'assets/images/home_new_conversation_icon.svg',
      width: _topBarIconSize,
      height: _topBarIconSize,
    ),
  );
}

class _ReadingModeTransition extends StatelessWidget {
  const _ReadingModeTransition({
    required this.companionOpen,
    required this.home,
    required this.companion,
  });

  final bool companionOpen;
  final Widget home;
  final Widget companion;

  Widget _page(Widget child, {required bool active}) => ExcludeFocus(
    excluding: !active,
    child: ExcludeSemantics(
      excluding: !active,
      child: IgnorePointer(
        ignoring: !active,
        child: RepaintBoundary(child: child),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final homePage = _page(home, active: !companionOpen);
    final companionPage = _page(companion, active: companionOpen);
    final duration = companionOpen
        ? const Duration(milliseconds: 420)
        : const Duration(milliseconds: 260);
    return ClipRect(
      child: TweenAnimationBuilder<double>(
        tween: Tween<double>(begin: 0, end: companionOpen ? 1 : 0),
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : duration,
        curve: Curves.easeInOutSine,
        builder: (context, progress, _) => Stack(
          fit: StackFit.expand,
          children: [
            Offstage(
              offstage: progress == 1,
              child: TickerMode(
                enabled: progress < 1,
                child: FractionalTranslation(
                  translation: Offset(-progress, 0),
                  child: homePage,
                ),
              ),
            ),
            if (companionOpen || progress > 0)
              Positioned.fill(
                child: FractionalTranslation(
                  translation: Offset(1 - progress, 0),
                  child: ReadingCompanionLayoutGate(
                    entering: companionOpen && progress < 1,
                    child: companionPage,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _WelcomeCopy extends StatelessWidget {
  const _WelcomeCopy({this.profile, this.mascot});

  final ValueListenable<PiProfile>? profile;
  final Widget? mascot;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (mascot != null) ...[mascot!, const SizedBox(height: 18)],
        PiGreeting(profile: profile),
        const SizedBox(height: 13),
        const Text(
          '今天想一起做点什么？',
          textAlign: TextAlign.center,
          style: TextStyle(
            color: Color(0xFF505154),
            fontFamily: 'LXGWWenKai',
            fontSize: 18,
            height: 1.15,
            fontWeight: FontWeight.w400,
          ),
        ),
      ],
    );
  }
}

class _SpaceSwitcher extends StatelessWidget {
  const _SpaceSwitcher({
    required this.phone,
    required this.title,
    required this.expanded,
    required this.onToggle,
  });

  final String title;
  final bool expanded;
  final VoidCallback onToggle;
  final bool phone;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      expanded: expanded,
      label: '切换空间，当前为$title',
      child: GestureDetector(
        onTap: onToggle,
        behavior: HitTestBehavior.opaque,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: expanded
                        ? const Color(0xFF9B9DA0)
                        : const Color(0xFF343639),
                    fontSize: phone ? 17.1 : 19,
                    height: 1,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              SizedBox(width: phone ? 7.2 : 8),
              Icon(
                expanded
                    ? PhosphorIconsRegular.caretUp
                    : PhosphorIconsRegular.caretDown,
                color: expanded
                    ? const Color(0xFFB0B2B5)
                    : const Color(0xFF65676A),
                size: phone ? 14.4 : 16,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AnchoredSpaceMenu extends StatefulWidget {
  final bool phone;
  const _AnchoredSpaceMenu({
    required this.phone,
    required this.button,
    required this.menu,
  });

  final Widget button;
  final Widget menu;

  @override
  State<_AnchoredSpaceMenu> createState() => _AnchoredSpaceMenuState();
}

class _AnchoredSpaceMenuState extends State<_AnchoredSpaceMenu> {
  final _portal = OverlayPortalController()..show();

  @override
  Widget build(BuildContext context) => OverlayPortal.overlayChildLayoutBuilder(
    controller: _portal,
    child: widget.button,
    overlayChildBuilder: (context, info) {
      final button = MatrixUtils.transformRect(
        info.childPaintTransform,
        Offset.zero & info.childSize,
      );
      final padding = MediaQuery.paddingOf(Overlay.of(context).context);
      final leftEdge = padding.left + 8;
      final rightEdge = info.overlaySize.width - padding.right - 8;
      final width = min(
        widget.phone ? 212.0 : 264.0,
        max(0.0, rightEdge - leftEdge),
      );
      final left = (button.center.dx - width / 2)
          .clamp(leftEdge, max(leftEdge, rightEdge - width))
          .toDouble();
      final top = button.bottom + 6;
      return Positioned(
        left: left,
        top: top,
        width: width,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: max(
              0,
              info.overlaySize.height - padding.bottom - top - 8,
            ),
          ),
          child: SingleChildScrollView(child: widget.menu),
        ),
      );
    },
  );
}

class _SpaceMenu extends StatelessWidget {
  final bool phone;
  const _SpaceMenu({required this.phone, required this.onClose});

  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: Container(
        padding: EdgeInsets.all(phone ? 4 : 6),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(phone ? 14 : 18),
          border: Border.all(color: const Color(0xFFF0F0F1)),
          boxShadow: const [
            BoxShadow(
              color: Color(0x18000000),
              blurRadius: 11,
              offset: Offset(0, 5),
            ),
          ],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _SpaceMenuItem(
              phone: phone,
              title: '学习空间',
              description: '阅读、研究、整理知识',
              selected: true,
              onTap: onClose,
            ),
            _SpaceMenuItem(
              phone: phone,
              title: '创作空间',
              description: '构思、写作、打磨作品',
              status: '暂未开放',
              onTap: onClose,
            ),
          ],
        ),
      ),
    );
  }
}

class _SpaceMenuItem extends StatelessWidget {
  final bool phone;
  const _SpaceMenuItem({
    required this.phone,
    required this.title,
    this.description,
    this.status,
    required this.onTap,
    this.selected = false,
  });

  final String title;
  final String? description;
  final String? status;
  final VoidCallback onTap;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final scale = phone ? .8 : 1.0;
    const secondaryInk = Color(0xFF626468);
    return Semantics(
      button: true,
      selected: selected ? true : null,
      label: [title, ?description, ?status].join('，'),
      onTap: onTap,
      excludeSemantics: true,
      child: Material(
        color: selected ? const Color(0xFFF1F2F3) : Colors.transparent,
        borderRadius: BorderRadius.circular(12 * scale),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12 * scale),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: description == null
                  ? 48
                  : phone
                  ? 56
                  : 72,
            ),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(15, 9, 12, 9) * scale,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          style: TextStyle(
                            color: const Color(0xFF36383B),
                            fontSize: description == null ? 16.5 : 19 * scale,
                            height: 1.15,
                            fontWeight: description == null
                                ? FontWeight.w500
                                : FontWeight.w700,
                          ),
                        ),
                        if (description case final detail?) ...[
                          SizedBox(height: phone ? 2 : 3),
                          Text(
                            detail,
                            style: TextStyle(
                              color: secondaryInk,
                              fontSize: 14 * scale,
                              height: 1.2,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (status case final availability?) ...[
                    SizedBox(width: phone ? 6 : 8),
                    Container(
                      constraints: const BoxConstraints(maxWidth: 108),
                      padding:
                          const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ) *
                          scale,
                      decoration: BoxDecoration(
                        color: const Color(0xFFF1F2F3),
                        borderRadius: BorderRadius.circular(7 * scale),
                      ),
                      child: Text(
                        availability,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: secondaryInk,
                          fontSize: 13 * scale,
                          height: 1.2,
                        ),
                      ),
                    ),
                  ],
                  if (selected)
                    Padding(
                      padding: const EdgeInsets.only(left: 12),
                      child: Icon(
                        Icons.check,
                        color: const Color(0xFF55575A),
                        size: 19 * scale,
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _HomeComposer extends StatefulWidget {
  final VoidCallback onCompressContext;
  final bool pausing;
  final String? contextSnapshot;
  final bool contextBusy;
  final bool compressing;

  const _HomeComposer({
    required this.onCompressContext,
    required this.compressing,
    required this.contextBusy,
    required this.contextSnapshot,
    required this.pausing,
    this.mascot,
    required this.attachmentPreparationStates,
    required this.onRetryAttachment,
    super.key,
    this.annotations = const [],
    this.onReviewAnnotations,
    this.onRemoveAnnotations,
    this.onPreviewImage,
    this.onRequestLogin,
    required this.isSignedIn,
    required this.onOpenMarket,
    required this.controller,
    required this.focusNode,
    required this.modelSelection,
    required this.modelSelectionEnabled,
    required this.onCapabilitySelected,
    required this.onDrawingSelected,
    required this.pendingSkillDraftReview,
    required this.onSaveSkillDraft,
    required this.onReviseSkillDraft,
    required this.onDismissSkillDraftReview,
    required this.onDeleteSkillDraft,
    required this.onModelSelectionChanged,
    required this.learningTask,
    required this.onSelectLearningTask,
    required this.onLearningTasksRemoved,
    required this.onCreateLearningTask,
    required this.bookLibrary,
    required this.onReadingTaskSearchFocusChanged,
    required this.onStartIndependent,
    required this.isGenerating,
    required this.canSteerActiveTask,
    required this.isEditingMessage,
    required this.isSavingMessageEdit,
    required this.expanded,
    required this.onToggleExpanded,
    required this.onSend,
    required this.onSteer,
    required this.onCancelMessageEdit,
    required this.onStop,
    required this.onContinue,
    required this.voiceRecording,
    required this.voiceCancelArmed,
    required this.voiceStarting,
    required this.voiceTranscribing,
    required this.voiceSoundLevel,
    required this.attachments,
    required this.preparingAttachments,
    required this.attachmentPanelOpen,
    required this.attachmentPanelPending,
    required this.resizeToAvoidBottomInset,
    required this.onToggleAttachmentPanel,
    required this.onAddAttachment,
    required this.onRecentImageSelected,
    required this.onRemoveAttachment,
    required this.onVoiceLongPressStart,
    required this.onVoiceLongPressMove,
    required this.onVoiceLongPressEnd,
    required this.onVoiceLongPressCancel,
  });

  final Future<bool> Function()? onRequestLogin;
  final Widget? mascot;
  final List<ChatAnnotation> annotations;
  final VoidCallback? onReviewAnnotations;
  final VoidCallback? onRemoveAnnotations;
  final ValueChanged<HomeChatAttachment>? onPreviewImage;
  final bool isSignedIn;
  final VoidCallback onOpenMarket;
  final CapabilityTagTextController controller;
  final FocusNode focusNode;
  final HomeChatModelSelection modelSelection;
  final bool modelSelectionEnabled;
  final ValueChanged<Map<String, Object?>> onCapabilitySelected;
  final VoidCallback onDrawingSelected;
  final CapabilityDraft? pendingSkillDraftReview;
  final Future<void> Function(CapabilityDraft draft) onSaveSkillDraft;
  final Future<void> Function(CapabilityDraft draft) onReviseSkillDraft;
  final VoidCallback onDismissSkillDraftReview;
  final Future<void> Function(CapabilityDraft draft) onDeleteSkillDraft;
  final ValueChanged<HomeChatModelSelection> onModelSelectionChanged;
  final LearningTask? learningTask;
  final ValueChanged<LearningTask> onSelectLearningTask;
  final ValueChanged<Set<int>> onLearningTasksRemoved;
  final Future<bool> Function() onCreateLearningTask;
  final BookLibraryService bookLibrary;
  final ValueChanged<bool> onReadingTaskSearchFocusChanged;
  final VoidCallback onStartIndependent;
  final bool isGenerating;
  final bool canSteerActiveTask;
  final bool isEditingMessage;
  final bool isSavingMessageEdit;
  final bool expanded;
  final VoidCallback onToggleExpanded;
  final VoidCallback onSend;
  final VoidCallback onSteer;
  final VoidCallback onCancelMessageEdit;
  final VoidCallback onStop;
  final VoidCallback? onContinue;
  final bool voiceRecording;
  final bool voiceCancelArmed;
  final bool voiceStarting;
  final bool voiceTranscribing;
  final ValueListenable<double> voiceSoundLevel;
  final List<HomeChatAttachment> attachments;
  final ValueListenable<Map<String, AttachmentPreparationState>>
  attachmentPreparationStates;
  final ValueChanged<HomeChatAttachment> onRetryAttachment;
  final bool preparingAttachments;
  final bool attachmentPanelOpen;
  final bool attachmentPanelPending;
  final bool resizeToAvoidBottomInset;
  final VoidCallback onToggleAttachmentPanel;
  final ValueChanged<int> onAddAttachment;
  final Future<void> Function(String path, String assetId)
  onRecentImageSelected;
  final Future<void> Function(HomeChatAttachment) onRemoveAttachment;
  final VoidCallback onVoiceLongPressStart;
  final ValueChanged<double> onVoiceLongPressMove;
  final VoidCallback onVoiceLongPressEnd;
  final VoidCallback onVoiceLongPressCancel;

  @override
  State<_HomeComposer> createState() => _HomeComposerState();
}

class _HomeComposerState extends State<_HomeComposer> {
  Future<BookLibraryItem?>? _taskBook;

  @override
  void didUpdateWidget(_HomeComposer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.learningTask != widget.learningTask ||
        oldWidget.bookLibrary != widget.bookLibrary) {
      _taskBook = null;
    }
  }

  Widget? _taskArt() {
    final task = widget.learningTask;
    if (task == null) return null;
    final bookId = task.bookId;
    if (bookId == null) return ReadingTaskCover.topic(task);
    return FutureBuilder<BookLibraryItem?>(
      key: ObjectKey(task),
      future: _taskBook ??= widget.bookLibrary.getBookLibraryItem(bookId),
      builder: (context, snapshot) {
        final item = snapshot.data;
        if (item == null) {
          return const Icon(PhosphorIconsRegular.bookOpen, size: 19);
        }
        return FittedBox(child: ReadingTaskCover.book(item));
      },
    );
  }

  final Object _composerTapRegionGroup = Object();
  final Object _capabilityEditorTapRegionGroup = Object();
  final _draftScrollController = ScrollController();
  final _composerAddButtonKey = GlobalKey();
  final _composerModelButtonKey = GlobalKey();
  final _composerVoiceButtonKey = GlobalKey();
  final _composerSendButtonKey = GlobalKey();
  final _composerExpandButtonKey = GlobalKey();
  bool _thinkingOpen = false;
  bool _hasScrollableDraft = false;
  bool? _pendingScrollableDraft;
  int _metricsRevision = 0;
  bool _hasRecentPhotos = false;

  @override
  void dispose() {
    _draftScrollController.dispose();
    super.dispose();
  }

  bool _onScrollMetrics(ScrollMetricsNotification notification) {
    if (notification.depth != 0) return false;

    final hasScrollableDraft = notification.metrics.maxScrollExtent > 1;
    if (hasScrollableDraft == _hasScrollableDraft) {
      if (_pendingScrollableDraft != null) {
        _metricsRevision++;
        _pendingScrollableDraft = null;
      }
      return false;
    }
    if (hasScrollableDraft == _pendingScrollableDraft) return false;

    final revision = ++_metricsRevision;
    _pendingScrollableDraft = hasScrollableDraft;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || revision != _metricsRevision) return;
      _pendingScrollableDraft = null;
      if (hasScrollableDraft == _hasScrollableDraft) return;
      setState(() => _hasScrollableDraft = hasScrollableDraft);
    });
    return false;
  }

  void _onRecentPhotosChanged(bool hasPhotos) {
    if (_hasRecentPhotos == hasPhotos) return;
    setState(() => _hasRecentPhotos = hasPhotos);
  }

  bool _isBlankComposerPosition(PointerDownEvent event) {
    final controlKeys = [
      _composerAddButtonKey,
      _composerModelButtonKey,
      _composerVoiceButtonKey,
      _composerSendButtonKey,
      _composerExpandButtonKey,
    ];
    if (controlKeys.any(
      (key) => _containsGlobalPosition(key, event.position),
    )) {
      return false;
    }

    final text = widget.controller.text;
    if (text.isEmpty) return true;

    final editableState = widget.focusNode.context
        ?.findAncestorStateOfType<EditableTextState>();
    if (editableState == null || !editableState.renderEditable.attached) {
      return false;
    }

    final renderEditable = editableState.renderEditable;
    final localPosition = renderEditable.globalToLocal(event.position);
    final textBoxes = renderEditable.getBoxesForSelection(
      TextSelection(baseOffset: 0, extentOffset: text.length),
    );
    return !textBoxes.any(
      (box) => box.toRect().inflate(2).contains(localPosition),
    );
  }

  bool _containsGlobalPosition(GlobalKey key, Offset position) {
    final renderObject = key.currentContext?.findRenderObject();
    if (renderObject is! RenderBox || !renderObject.attached) return false;
    final topLeft = renderObject.localToGlobal(Offset.zero);
    return (topLeft & renderObject.size).contains(position);
  }

  void _requestKeyboard() {
    final editableContext = widget.focusNode.context;
    final editableText = editableContext
        ?.findAncestorStateOfType<EditableTextState>();
    if (editableText != null) {
      editableText.requestKeyboard();
    } else {
      widget.focusNode.requestFocus();
    }
  }

  Widget _withComposerLongPress(Widget child) {
    if (widget.isEditingMessage) return child;
    return RawGestureDetector(
      behavior: HitTestBehavior.translucent,
      gestures: {
        _ComposerBlankLongPressGestureRecognizer:
            GestureRecognizerFactoryWithHandlers<
              _ComposerBlankLongPressGestureRecognizer
            >(
              () => _ComposerBlankLongPressGestureRecognizer(
                shouldAcceptPointer: (event) =>
                    !widget.focusNode.hasFocus &&
                    _isBlankComposerPosition(event),
                duration: const Duration(milliseconds: 450),
                debugOwner: this,
              ),
              (recognizer) {
                recognizer
                  ..onLongPressStart = (_) {
                    widget.onVoiceLongPressStart();
                  }
                  ..onLongPressMoveUpdate = (details) {
                    widget.onVoiceLongPressMove(details.offsetFromOrigin.dy);
                  }
                  ..onLongPressEnd = (_) {
                    widget.onVoiceLongPressEnd();
                  }
                  ..onLongPressCancel = widget.onVoiceLongPressCancel;
              },
            ),
      },
      child: child,
    );
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: _buildComposer);

  Widget _buildComposer(BuildContext context, BoxConstraints bounds) {
    final phone = !isLearningTablet(context) && !widget.expanded;
    final layout = phone ? ComposerLayout.phone : ComposerLayout.tablet;
    final radius = layout.radius;
    final hideControls = phone && _thinkingOpen;
    final keyboardInset = MediaQuery.viewInsetsOf(context).bottom;
    final panelOpen = widget.attachmentPanelOpen && !widget.expanded;
    final panelPending = widget.attachmentPanelPending && !widget.expanded;
    final panelHeight = HomeChatAttachmentActionPanel.heightFor(
      context,
      includeRecentPhotos: _hasRecentPhotos,
    );
    // As the keyboard falls, reveal only the part of the panel it has cleared.
    final keyboardReveal = widget.resizeToAvoidBottomInset
        ? (1 - keyboardInset / panelHeight).clamp(0.0, 1.0).toDouble()
        : 1.0;
    final annotationTray =
        !widget.isEditingMessage && widget.annotations.isNotEmpty
        ? ChatAnnotationTray(
            annotations: widget.annotations,
            onTap: widget.onReviewAnnotations ?? () {},
            onRemove: widget.onRemoveAnnotations ?? () {},
          )
        : null;
    final composerCard = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.voiceRecording ? null : _requestKeyboard,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          _withComposerLongPress(
            ExcludeSemantics(
              excluding: widget.voiceRecording,
              child: Container(
                constraints: BoxConstraints(
                  minHeight: widget.expanded ? 0 : layout.minHeight,
                ),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.vertical(
                    top: Radius.circular(widget.expanded ? 16 : radius),
                    bottom: Radius.circular(widget.expanded ? 0 : radius),
                  ),
                  boxShadow: widget.expanded
                      ? null
                      : const [
                          BoxShadow(
                            color: Color(0x14202C40),
                            blurRadius: 10,
                            offset: Offset(0, 3),
                            spreadRadius: -2,
                          ),
                        ],
                ),
                child: _ComposerGlassBackdrop(
                  expanded: widget.expanded,
                  borderRadius: BorderRadius.vertical(
                    top: Radius.circular(widget.expanded ? 16 : radius),
                    bottom: Radius.circular(widget.expanded ? 0 : radius),
                  ),
                  child: Container(
                    decoration: BoxDecoration(
                      color: widget.expanded ? const Color(0xFFFDFDFD) : null,
                      gradient: widget.expanded
                          ? null
                          : const LinearGradient(
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                              colors: [Color(0xEDFFFFFF), Color(0xCFFFFFFF)],
                            ),
                      borderRadius: BorderRadius.vertical(
                        top: Radius.circular(widget.expanded ? 16 : radius),
                        bottom: Radius.circular(widget.expanded ? 0 : radius),
                      ),
                      border: widget.expanded
                          ? null
                          : Border.all(
                              color: const Color(0x30283040),
                              width: .7,
                            ),
                    ),
                    child: Padding(
                      padding: layout.padding,
                      child: Column(
                        mainAxisSize: widget.expanded
                            ? MainAxisSize.max
                            : MainAxisSize.min,
                        children: [
                          if (widget.isEditingMessage)
                            SizedBox(
                              height: 40,
                              child: Row(
                                children: [
                                  if (widget.isSavingMessageEdit)
                                    const Text(
                                      '正在保存…',
                                      style: TextStyle(
                                        color: Color(0xFF8E949C),
                                        fontSize: 12,
                                      ),
                                    ),
                                  IconButton(
                                    tooltip: '取消修改',
                                    onPressed: widget.isSavingMessageEdit
                                        ? null
                                        : widget.onCancelMessageEdit,
                                    icon: const Icon(Icons.close, size: 20),
                                    visualDensity: VisualDensity.compact,
                                  ),
                                ],
                              ),
                            ),
                          if (widget.attachments.isEmpty &&
                              annotationTray != null)
                            Align(
                              alignment: Alignment.centerLeft,
                              child: annotationTray,
                            ),
                          if (widget.attachments.isNotEmpty)
                            HomeComposerAttachmentTray(
                              annotationTray: annotationTray,
                              onPreviewImage: widget.onPreviewImage,
                              attachments: widget.attachments,
                              preparationStates:
                                  widget.attachmentPreparationStates,
                              onRetry: widget.onRetryAttachment,
                              onRemove: widget.onRemoveAttachment,
                            ),
                          Flexible(
                            fit: widget.expanded
                                ? FlexFit.tight
                                : FlexFit.loose,
                            child: ConstrainedBox(
                              constraints: BoxConstraints(
                                minHeight: widget.expanded
                                    ? 0
                                    : phone
                                    ? 41.6
                                    : 48,
                              ),
                              child: Stack(
                                children: [
                                  Padding(
                                    padding: EdgeInsets.only(
                                      left: widget.expanded ? 8 : 10,
                                      top:
                                          widget.expanded &&
                                              !widget.isEditingMessage
                                          ? 48
                                          : 0,
                                      right: widget.expanded
                                          ? 68
                                          : (_hasScrollableDraft ? 48 : 8),
                                    ),
                                    child: NotificationListener<ScrollMetricsNotification>(
                                      onNotification: _onScrollMetrics,
                                      child: ScrollbarTheme(
                                        data: ScrollbarThemeData(
                                          thumbColor:
                                              WidgetStatePropertyAll<Color?>(
                                                const Color(0x80949CA3),
                                              ),
                                          trackColor:
                                              WidgetStatePropertyAll<Color?>(
                                                Colors.transparent,
                                              ),
                                          trackBorderColor:
                                              const WidgetStatePropertyAll<
                                                Color?
                                              >(Colors.transparent),
                                          thickness:
                                              const WidgetStatePropertyAll<
                                                double?
                                              >(4),
                                          radius: const Radius.circular(4),
                                        ),
                                        child: Scrollbar(
                                          controller: _draftScrollController,
                                          thumbVisibility: false,
                                          trackVisibility: false,
                                          interactive: true,
                                          child: AnimatedBuilder(
                                            animation: widget.focusNode,
                                            builder: (context, _) => TapRegion(
                                              groupId:
                                                  _capabilityEditorTapRegionGroup,
                                              child: TextField(
                                                groupId:
                                                    _composerTapRegionGroup,
                                                onTapOutside: (event) =>
                                                    dismissComposerOnOutsideTap(
                                                      event,
                                                      widget.focusNode,
                                                    ),
                                                controller: widget.controller,
                                                focusNode: widget.focusNode,
                                                scrollController:
                                                    _draftScrollController,
                                                minLines: widget.expanded
                                                    ? null
                                                    : 1,
                                                maxLines: widget.expanded
                                                    ? null
                                                    : 5,
                                                expands: widget.expanded,
                                                keyboardType:
                                                    TextInputType.multiline,
                                                textAlignVertical:
                                                    TextAlignVertical.top,
                                                textInputAction:
                                                    TextInputAction.newline,
                                                style: const TextStyle(
                                                  color: Color(0xFF303134),
                                                  fontSize: 16,
                                                  height: 1.25,
                                                  fontWeight: FontWeight.w400,
                                                ),
                                                decoration: InputDecoration(
                                                  isCollapsed: true,
                                                  border: InputBorder.none,
                                                  hintText: hideControls
                                                      ? null
                                                      : widget
                                                            .focusNode
                                                            .hasFocus
                                                      ? '随心输入...'
                                                      : '发消息或按住说话',
                                                  hintStyle: TextStyle(
                                                    color: Color(0xFF777777),
                                                    fontSize: phone ? 14.4 : 16,
                                                    height: 1.1,
                                                    fontWeight: FontWeight.w400,
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                  if (widget.expanded &&
                                      !widget.isEditingMessage)
                                    Positioned(
                                      top: 0,
                                      right: 0,
                                      child: TextButton(
                                        key: _composerExpandButtonKey,
                                        onPressed: widget.onToggleExpanded,
                                        style: TextButton.styleFrom(
                                          foregroundColor: Colors.black,
                                          minimumSize: const Size(56, 48),
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 8,
                                          ),
                                        ),
                                        child: const Text('收起'),
                                      ),
                                    )
                                  else if (_hasScrollableDraft)
                                    Positioned(
                                      top: 0,
                                      right: 0,
                                      child: SizedBox(
                                        width: 48,
                                        height: 48,
                                        child: IconButton(
                                          key: _composerExpandButtonKey,
                                          tooltip: '展开输入框',
                                          onPressed: widget.onToggleExpanded,
                                          iconSize: 48,
                                          constraints:
                                              const BoxConstraints.tightFor(
                                                width: 48,
                                                height: 48,
                                              ),
                                          alignment: Alignment.topRight,
                                          padding: EdgeInsets.zero,
                                          icon: Padding(
                                            padding: const EdgeInsets.only(
                                              top: 4,
                                              right: 4,
                                            ),
                                            child: SvgPicture.asset(
                                              'assets/images/home_composer_expand.svg',
                                              width: 20,
                                              height: 20,
                                              excludeFromSemantics: true,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                          SizedBox(
                            height: _homeComposerTapTargetSize,
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.center,
                              children: [
                                KeyedSubtree(
                                  key: _composerAddButtonKey,
                                  child: _EmptyIconButton(
                                    label: '添加内容',
                                    asset:
                                        'assets/images/home_composer_add.svg',
                                    onTap: widget.onToggleAttachmentPanel,
                                  ),
                                ),
                                const Spacer(),
                                SizedBox(
                                  key: _composerModelButtonKey,
                                  width: _homeComposerTapTargetSize,
                                  height: _homeComposerTapTargetSize,
                                  child: HomeChatReasoningSelector(
                                    selection: widget.modelSelection,
                                    enabled: widget.modelSelectionEnabled,
                                    onOpen: widget.focusNode.unfocus,
                                    onVisibilityChanged: (open) =>
                                        setState(() => _thinkingOpen = open),
                                    onChanged: widget.onModelSelectionChanged,
                                  ),
                                ),
                                SizedBox(width: layout.actionGap),
                                if (!widget.isEditingMessage)
                                  KeyedSubtree(
                                    key: _composerVoiceButtonKey,
                                    child: _EmptyIconButton(
                                      label: '语音输入',
                                      asset:
                                          'assets/images/home_composer_microphone.svg',
                                    ),
                                  ),
                                SizedBox(width: layout.actionGap),
                                KeyedSubtree(
                                  key: _composerSendButtonKey,
                                  child:
                                      ValueListenableBuilder<TextEditingValue>(
                                        valueListenable: widget.controller,
                                        builder: (context, value, _) {
                                          final isGenerating =
                                              widget.isGenerating;
                                          final hasInput =
                                              value.text.trim().isNotEmpty ||
                                              widget.attachments.isNotEmpty ||
                                              widget.annotations.isNotEmpty;
                                          final canSendSupplement =
                                              isGenerating &&
                                              widget.canSteerActiveTask &&
                                              hasInput;
                                          return ReplyComposerButton(
                                            pausing: widget.pausing,
                                            canSend:
                                                canSendSupplement ||
                                                (!widget.compressing &&
                                                    !isGenerating &&
                                                    hasInput &&
                                                    !widget
                                                        .isSavingMessageEdit),
                                            isGenerating:
                                                isGenerating && !hasInput,
                                            onSend: canSendSupplement
                                                ? widget.onSteer
                                                : widget.onSend,
                                            onStop: widget.onStop,
                                            onContinue: widget.onContinue,
                                            sendLabel:
                                                canSendSupplement ||
                                                    widget.onContinue != null
                                                ? '发送追问'
                                                : '发送',
                                          );
                                        },
                                      ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          if (widget.voiceRecording)
            Positioned.fill(
              child: Semantics(
                container: true,
                liveRegion: true,
                label: widget.voiceTranscribing
                    ? '正在本机识别'
                    : widget.voiceStarting
                    ? '正在准备麦克风；松开取消语音输入'
                    : widget.voiceCancelArmed
                    ? '松开以取消语音输入'
                    : '正在录音。松开后本机识别并发送，上滑取消。',
                customSemanticsActions: {
                  if (!widget.voiceTranscribing && !widget.voiceStarting)
                    CustomSemanticsAction(label: '发送识别内容'):
                        widget.onVoiceLongPressEnd,
                  if (!widget.voiceTranscribing)
                    CustomSemanticsAction(label: '取消语音输入'):
                        widget.onVoiceLongPressCancel,
                },
                child: AbsorbPointer(
                  child: _VoiceRecordingPanel(
                    soundLevel: widget.voiceSoundLevel,
                    voiceStarting: widget.voiceStarting,
                    voiceCancelArmed: widget.voiceCancelArmed,
                    voiceTranscribing: widget.voiceTranscribing,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
    final children = <Widget>[
      if (!widget.expanded)
        TweenAnimationBuilder<double>(
          tween: Tween<double>(end: panelOpen || panelPending ? 1 : 0),
          duration: panelPending || MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          builder: (context, value, child) => ClipRect(
            child: Align(
              alignment: Alignment.topCenter,
              heightFactor: value * keyboardReveal,
              child: ExcludeSemantics(
                excluding: !panelOpen,
                child: IgnorePointer(
                  ignoring: !panelOpen,
                  child: ExcludeFocus(
                    excluding: !panelOpen,
                    child: Opacity(
                      opacity: value * keyboardReveal,
                      child: child,
                    ),
                  ),
                ),
              ),
            ),
          ),
          child: HomeChatAttachmentActionPanel(
            onSelected: widget.onAddAttachment,
            isVisible: panelOpen,
            selectedAssetIds: widget.attachments
                .map((attachment) => attachment.sourceAssetId)
                .whereType<String>()
                .toSet(),
            onRecentImageSelected: widget.onRecentImageSelected,
            onRecentImageDeselected: (assetId) async {
              final attachment = widget.attachments
                  .where((item) => item.sourceAssetId == assetId)
                  .firstOrNull;
              if (attachment != null) {
                await widget.onRemoveAttachment(attachment);
              }
            },
            onRecentPhotosChanged: _onRecentPhotosChanged,
          ),
        ),
    ];
    final composer = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: widget.expanded ? MainAxisSize.max : MainAxisSize.min,
      children: [
        if (!widget.expanded)
          ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: widget.pendingSkillDraftReview == null
                  ? bounds.maxHeight
                  : double.infinity,
            ),
            child: SkillsPluginsComposerControls(
              isReadingSpace: true,
              compactHome: phone,
              hideToolbar: hideControls,
              contextSnapshot: widget.contextSnapshot,
              contextBusy: widget.contextBusy,
              onCompressContext: widget.onCompressContext,
              trailingControl: widget.mascot,
              onRequestLogin: widget.onRequestLogin,
              isSignedIn: widget.isSignedIn,
              composer: composerCard,
              editorTapRegionGroup: _capabilityEditorTapRegionGroup,
              onOpenMarket: widget.onOpenMarket,
              dismissMenu: panelOpen || panelPending || widget.voiceRecording,
              onOpenMenu: () {
                widget.focusNode.unfocus();
                if (panelOpen || panelPending) widget.onToggleAttachmentPanel();
              },
              onCapabilitySelected: widget.onCapabilitySelected,
              onDrawingSelected: widget.onDrawingSelected,
              reviewDraft: widget.pendingSkillDraftReview,
              onSaveReviewDraft: widget.onSaveSkillDraft,
              onReviseReviewDraft: widget.onReviseSkillDraft,
              onDismissReviewDraft: widget.onDismissSkillDraftReview,
              onDeleteReviewDraft: widget.onDeleteSkillDraft,
              onSearchFocusChanged: widget.onReadingTaskSearchFocusChanged,
              taskTitle: widget.learningTask?.title ?? '学习任务',
              taskArt: _taskArt(),
              taskMenuBuilder: (host, reopen) => ReadingTaskSwitcher(
                host: host,
                library: widget.bookLibrary,
                onStartIndependent: widget.onStartIndependent,
                selectedTask: widget.learningTask,
                onSelectTask: widget.onSelectLearningTask,
                onTasksRemoved: widget.onLearningTasksRemoved,
                onCreateTask: () async {
                  host.close();
                  if (await widget.onCreateLearningTask() && mounted) reopen();
                },
              ),
            ),
          )
        else
          Expanded(child: composerCard),
        ...children,
      ],
    );
    return TapRegion(
      groupId: _composerTapRegionGroup,
      onTapOutside: (_) {
        if (widget.attachmentPanelOpen || widget.attachmentPanelPending) {
          widget.onToggleAttachmentPanel();
        }
      },
      child: widget.expanded
          ? composer
          : SingleChildScrollView(
              primary: false,
              reverse: true,
              child: composer,
            ),
    );
  }
}

class _ComposerBlankLongPressGestureRecognizer
    extends LongPressGestureRecognizer {
  _ComposerBlankLongPressGestureRecognizer({
    required this.shouldAcceptPointer,
    super.duration,
    super.debugOwner,
  });

  final bool Function(PointerDownEvent event) shouldAcceptPointer;

  @override
  bool isPointerAllowed(PointerDownEvent event) =>
      shouldAcceptPointer(event) && super.isPointerAllowed(event);
}

class _VoiceRecordingPanel extends StatefulWidget {
  const _VoiceRecordingPanel({
    required this.soundLevel,
    required this.voiceStarting,
    required this.voiceCancelArmed,
    required this.voiceTranscribing,
  });

  final ValueListenable<double> soundLevel;
  final bool voiceStarting;
  final bool voiceCancelArmed;
  final bool voiceTranscribing;

  @override
  State<_VoiceRecordingPanel> createState() => _VoiceRecordingPanelState();
}

class _VoiceRecordingPanelState extends State<_VoiceRecordingPanel>
    with SingleTickerProviderStateMixin {
  late final AnimationController _breathingController = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
  );

  static final _waveProfile = List<double>.unmodifiable(
    List<double>.generate(64, (index) {
      final slow = sin(index * 0.91);
      final fast = sin(index * 2.31 + 0.7);
      return (0.42 + slow * 0.18 + fast * 0.1).clamp(0.14, 0.78).toDouble();
    }),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _breathingController
        ..stop()
        ..value = 0;
    } else if (!_breathingController.isAnimating) {
      _breathingController.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _breathingController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    return AnimatedBuilder(
      animation: _breathingController,
      builder: (context, _) => ValueListenableBuilder<double>(
        valueListenable: widget.soundLevel,
        builder: (context, soundLevel, _) {
          final level = soundLevel.clamp(0.0, 1.0).toDouble();
          // The recorder maps silence to the bottom of the 0..1 range. Keep
          // small room noise below the speaking gate so the idle line stays
          // calm instead of constantly jittering.
          const speechGate = 0.06;
          final speaking =
              !widget.voiceStarting &&
              !widget.voiceTranscribing &&
              level >= speechGate;
          final activity = speaking
              ? ((level - speechGate) / (1 - speechGate))
                    .clamp(0.0, 1.0)
                    .toDouble()
              : 0.0;
          final phase = disableAnimations
              ? 0.0
              : _breathingController.value * pi * 2;
          final wavePhase = speaking ? phase : 0.0;
          final breath = disableAnimations ? 0.5 : 0.5 + sin(phase) * 0.5;
          final glowStrength = 0.1 + breath * 0.06 + activity * 0.14;

          return ClipRRect(
            borderRadius: BorderRadius.circular(24),
            child: Stack(
              fit: StackFit.expand,
              children: [
                DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Color(0xFFFDFEFF),
                        Color(0xFFF9FBFF),
                        Color(0xFFF0F6FF),
                      ],
                      stops: [0.0, 0.48, 1.0],
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: const Color(
                          0xFF9DBBFF,
                        ).withValues(alpha: glowStrength),
                        blurRadius: 24 + breath * 14 + activity * 18,
                        spreadRadius: 1 + breath * 2,
                      ),
                    ],
                  ),
                ),
                DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: RadialGradient(
                      center: Alignment(sin(phase * 0.7) * 0.16, 0.92),
                      radius: 0.95 + breath * 0.08,
                      colors: [
                        const Color(0xFF8EAEFF).withValues(alpha: glowStrength),
                        const Color(
                          0xFFBFD2FF,
                        ).withValues(alpha: glowStrength * 0.22),
                        Colors.transparent,
                      ],
                      stops: const [0.0, 0.45, 1.0],
                    ),
                  ),
                ),
                Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        widget.voiceTranscribing
                            ? '正在本机识别'
                            : widget.voiceStarting
                            ? '正在准备麦克风'
                            : widget.voiceCancelArmed
                            ? '松开以取消'
                            : '正在听',
                        style: const TextStyle(
                          color: Color(0xFF68738A),
                          fontSize: 13,
                          height: 1.2,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        widget.voiceTranscribing
                            ? '语音只在本机处理'
                            : widget.voiceStarting
                            ? '松开取消'
                            : widget.voiceCancelArmed
                            ? '移回输入框可继续录音'
                            : '松手发送，上滑取消',
                        style: const TextStyle(
                          color: Color(0xFF68738A),
                          fontSize: 12,
                          height: 1.2,
                        ),
                      ),
                      const SizedBox(height: 13),
                      SizedBox(
                        height: 28,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            for (
                              var index = 0;
                              index < _waveProfile.length;
                              index++
                            )
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 0.75,
                                ),
                                child: AnimatedContainer(
                                  duration: disableAnimations
                                      ? Duration.zero
                                      : const Duration(milliseconds: 100),
                                  curve: Curves.easeOut,
                                  width: 2,
                                  height: () {
                                    final profile = _waveProfile[index];
                                    final waveMotion = speaking
                                        ? (sin(
                                                    wavePhase * 1.35 +
                                                        index * 0.53,
                                                  ) +
                                                  1) /
                                              2
                                        : 0.0;
                                    final height = speaking
                                        ? 2.0 +
                                              profile *
                                                  (1.6 +
                                                      activity *
                                                          (2.8 +
                                                              waveMotion * 22))
                                        : 2.0;
                                    return height.clamp(2.0, 27.0).toDouble();
                                  }(),
                                  decoration: BoxDecoration(
                                    color: const Color(
                                      0xFF547CD0,
                                    ).withValues(alpha: 0.48 + activity * 0.42),
                                    borderRadius: BorderRadius.circular(2),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class ReplyComposerButton extends StatelessWidget {
  const ReplyComposerButton({
    super.key,
    required this.canSend,
    required this.isGenerating,
    required this.onSend,
    required this.onStop,
    required this.onContinue,
    this.pausing = false,
    this.sendLabel = '发送',
  });

  final bool canSend;
  final bool isGenerating;
  final VoidCallback onSend;
  final VoidCallback onStop;
  final VoidCallback? onContinue;
  final bool pausing;
  final String sendLabel;

  @override
  Widget build(BuildContext context) {
    final resume = !pausing && !canSend && !isGenerating && onContinue != null;
    final asset = isGenerating || pausing
        ? 'assets/images/home_send_stop.svg'
        : canSend
        ? 'assets/images/home_send_active.svg'
        : resume
        ? 'assets/images/home_send_resume.svg'
        : 'assets/images/home_send_idle.svg';
    final label = pausing
        ? '正在确认进度'
        : isGenerating
        ? '暂停回复'
        : resume
        ? '继续回复'
        : sendLabel;
    return Semantics(
      button: true,
      enabled: !pausing && (isGenerating || canSend || resume),
      label: label,
      child: InkResponse(
        onTap: pausing
            ? null
            : isGenerating
            ? onStop
            : canSend
            ? onSend
            : onContinue,
        radius: 24,
        child: SizedBox(
          width: _homeComposerTapTargetSize,
          height: _homeComposerTapTargetSize,
          child: Center(
            child: _ComposerGlassControl(
              child: AnimatedSwitcher(
                duration:
                    isGenerating ||
                        resume ||
                        MediaQuery.disableAnimationsOf(context)
                    ? Duration.zero
                    : const Duration(milliseconds: 120),
                child: SvgPicture.asset(
                  asset,
                  key: ValueKey(asset),
                  width: 25,
                  height: 25,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _AgentProcessPanel extends StatefulWidget {
  const _AgentProcessPanel({
    super.key,
    required this.presentation,
    this.notice = '',
  });
  final String notice;
  final _AgentStreamPresentation presentation;

  @override
  State<_AgentProcessPanel> createState() => _AgentProcessPanelState();
}

class _AgentProcessPanelState extends State<_AgentProcessPanel> {
  bool _expanded = false;
  _AgentStreamPresentation get presentation => widget.presentation;
  bool get _isWorking =>
      !presentation.completed &&
      const {
        'thinking',
        'running',
        'working',
      }.contains(presentation.processStatus);

  @override
  void didUpdateWidget(_AgentProcessPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (presentation.completed && !oldWidget.presentation.completed)
      _expanded = false;
  }

  String _title() {
    final process = presentation;
    if (widget.notice.isNotEmpty) return widget.notice;
    switch (process.processStatus) {
      case 'stopped':
      case 'paused':
        return '已暂停';
      case 'pausing':
        return '正在暂停';
      case 'checking':
        return '正在确认进度';
      case 'cancelled':
        return '任务已取消';
      case 'failed':
      case 'incomplete':
        return '生成未完成';
      case 'completed':
        return process.durationMs > 0
            ? '用时 ${_formatDuration(process.durationMs)}'
            : '已完成';
      case 'permission':
        return '需要授权';
      case 'waiting':
      case 'waiting_for_user':
        return switch (process.currentStep) {
          '需要授权' => '需要授权',
          '等你回答' when process.phase == 'user_questions' => '等你回答',
          _ => '需要处理',
        };
      case 'blocked':
        return '需要处理';
    }
    final label = process.currentStep.trim();
    if (label.isEmpty) return '我在思考';
    return label.replaceFirst(RegExp(r'^正在'), '我在');
  }

  String _formatDuration(int durationMs) {
    if (durationMs < 1000) return '不到 1 秒';
    final seconds = durationMs ~/ 1000;
    if (seconds < 60) return '$seconds 秒';
    final minutes = seconds ~/ 60;
    final remainder = seconds % 60;
    return remainder == 0 ? '$minutes 分钟' : '$minutes 分钟 $remainder 秒';
  }

  @override
  Widget build(BuildContext context) {
    final rows = publicProcessRows(
      presentation.details.isEmpty ? presentation.events : presentation.details,
    );
    final header = ReplyStatusHeader(
      text: _title(),
      phase: presentation.phase,
      animated: _isWorking,
      expanded: rows.isEmpty ? null : _expanded,
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 1),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (rows.isEmpty)
            header
          else
            Semantics(
              button: true,
              expanded: _expanded,
              child: InkWell(
                splashFactory: NoSplash.splashFactory,
                highlightColor: Colors.transparent,
                onTap: () => setState(() => _expanded = !_expanded),
                child: header,
              ),
            ),
          if (_expanded)
            for (final row in rows)
              Padding(
                padding: const EdgeInsets.only(left: 12, bottom: 6),
                child: GptMarkdown(
                  processLine(row),
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.45,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                  inlinePatterns: agentCapabilityPatterns([row]),
                  animation: GptMarkdownAnimation.none,
                  blockAnimation: GptMarkdownBlockAnimation.none,
                  imageBuilder: (_, _, _, _) => const SizedBox.shrink(),
                  autolink: false,
                ),
              ),
        ],
      ),
    );
  }
}

@visibleForTesting
a2ui_flutter.CatalogImplementation get agentQuestionCatalogForTesting =>
    _agentClarificationCatalog;

@visibleForTesting
Widget buildAgentQuestionOverlayLayout({
  VoidCallback? onTapBackdrop,
  required double keyboardInset,
  required double anchorBottom,
  required double bottomSafeArea,
  required double horizontalInset,
  required double availableHeight,
  required Widget child,
}) {
  final bottom = keyboardInset > 0
      ? max(anchorBottom, keyboardInset - bottomSafeArea + 10)
      : anchorBottom;
  final cardHeight = (availableHeight - bottom - 8)
      .clamp(0.0, 560.0)
      .toDouble();
  return Positioned.fill(
    child: Stack(
      children: [
        if (keyboardInset > 0)
          Positioned.fill(
            key: const ValueKey('agent-question-keyboard-barrier'),
            child: ModalBarrier(
              color: Colors.black.withValues(alpha: .24),
              dismissible: true,
              onDismiss:
                  onTapBackdrop ??
                  () => FocusManager.instance.primaryFocus?.unfocus(),
              semanticsLabel: onTapBackdrop == null ? '收起键盘' : '收起问题',
            ),
          ),
        // Preserve the editor and its IME connection as the barrier is added
        // or removed from this Stack.
        Positioned(
          key: const ValueKey('agent-question-card'),
          left: horizontalInset,
          right: horizontalInset,
          bottom: bottom,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: cardHeight),
            child: child,
          ),
        ),
      ],
    ),
  );
}

class _AgentQuestionPanelSurface extends StatefulWidget {
  const _AgentQuestionPanelSurface({
    required this.data,
    required this.componentId,
  });

  final Map<String, Object?> data;
  final String componentId;

  @override
  State<_AgentQuestionPanelSurface> createState() =>
      _AgentQuestionPanelSurfaceState();
}

class _AgentQuestionPanelSurfaceState extends State<_AgentQuestionPanelSurface>
    with WidgetsBindingObserver {
  late final List<Map<String, Object?>> _questions =
      (widget.data['questions'] as List? ?? const [])
          .whereType<Map>()
          .map((question) => Map<String, Object?>.from(question))
          .toList(growable: false);
  late int _index = (widget.data['currentIndex'] as num? ?? 0)
      .toInt()
      .clamp(0, max(0, _questions.length - 1))
      .toInt();
  late bool _paused = widget.data['paused'] == true;
  final FocusNode _focusNode = FocusNode();
  final Map<String, TextEditingController> _textControllers = {};
  final Map<String, Set<String>> _selectedOptions = {};
  late String _syncedDraftFingerprint;
  late int _syncedCurrentIndex;
  bool _keyboardWasVisible = false;
  String? _error;

  String _id(Map<String, Object?> question) => question['id']?.toString() ?? '';

  Map<String, Object?> get _rawDraft =>
      Map<String, Object?>.from((widget.data['draft'] as Map?) ?? const {});

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final saved = _rawDraft;
    _syncedDraftFingerprint = jsonEncode(saved);
    _syncedCurrentIndex = _index;
    for (final question in _questions) {
      final id = _id(question);
      if (id.isEmpty) continue;
      final draft = Map<String, Object?>.from((saved[id] as Map?) ?? const {});
      _textControllers[id] = TextEditingController(
        text: draft['custom_text']?.toString() ?? '',
      );
      _selectedOptions[id] = (draft['selected_options'] as List? ?? const [])
          .map((value) => value.toString())
          .toSet();
    }
  }

  @override
  void didUpdateWidget(covariant _AgentQuestionPanelSurface oldWidget) {
    super.didUpdateWidget(oldWidget);
    _paused = widget.data['paused'] == true;
    final incomingIndex = (widget.data['currentIndex'] as num? ?? _index)
        .toInt()
        .clamp(0, max(0, _questions.length - 1))
        .toInt();
    if (incomingIndex != _syncedCurrentIndex) {
      _index = incomingIndex;
      _syncedCurrentIndex = incomingIndex;
    }
    final saved = _rawDraft;
    final incomingFingerprint = jsonEncode(saved);
    if (incomingFingerprint == _syncedDraftFingerprint) return;
    _syncedDraftFingerprint = incomingFingerprint;
    for (final question in _questions) {
      final id = _id(question);
      final draft = Map<String, Object?>.from((saved[id] as Map?) ?? const {});
      final text = draft['custom_text']?.toString() ?? '';
      final controller = _textControllers[id];
      if (controller != null && controller.text != text) {
        controller.value = TextEditingValue(
          text: text,
          selection: TextSelection.collapsed(offset: text.length),
        );
      }
      _selectedOptions[id] = (draft['selected_options'] as List? ?? const [])
          .map((value) => value.toString())
          .toSet();
    }
  }

  @override
  void didChangeMetrics() {
    final view = View.maybeOf(context);
    if (view == null) return;
    final wasVisible = _keyboardWasVisible;
    final visible = view.viewInsets.bottom > 0;
    _keyboardWasVisible = visible;
    if (!wasVisible || visible || !_focusNode.hasFocus) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted &&
          !_keyboardWasVisible &&
          view.viewInsets.bottom == 0 &&
          _focusNode.hasFocus) {
        _focusNode.unfocus();
      }
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _focusNode.dispose();
    for (final controller in _textControllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  Map<String, Object?> _currentDraft() => {
    for (final question in _questions)
      if (_id(question).isNotEmpty)
        _id(question): {
          'selected_options': (_selectedOptions[_id(question)] ?? const {})
              .toList(growable: false),
          'custom_text': _textControllers[_id(question)]?.text ?? '',
        },
  };

  void _emit(String name) {
    _dispatchAction(name, {'draft': _currentDraft(), 'current_index': _index});
  }

  void _dispatchAction(String name, Map<String, Object?> eventContext) {
    final surface = a2ui_flutter.A2uiSurface.of(context);
    unawaited(
      surface.dispatchAction({
        'event': {'name': name, 'context': eventContext},
      }, widget.componentId),
    );
  }

  bool _answered(Map<String, Object?> question) {
    final id = _id(question);
    return (_selectedOptions[id]?.isNotEmpty ?? false) ||
        (_textControllers[id]?.text.trim().isNotEmpty ?? false);
  }

  String _optionIconAsset({required bool multiple, required bool selected}) {
    final control = multiple ? 'checkbox' : 'radio';
    final state = selected ? 'selected' : 'unselected';
    return 'assets/images/agent_question_${control}_$state.svg';
  }

  void _select(String option) {
    final question = _questions[_index];
    final id = _id(question);
    final selected = _selectedOptions.putIfAbsent(id, () => <String>{});
    final multiple = question['selection_mode'] == 'multiple';
    setState(() {
      _error = null;
      if (multiple) {
        if (!selected.add(option)) selected.remove(option);
      } else {
        selected
          ..clear()
          ..add(option);
        if (_index < _questions.length - 1) _index++;
      }
    });
    _emit('question_draft');
  }

  void _navigate(int offset) {
    setState(() {
      _index = (_index + offset).clamp(0, _questions.length - 1).toInt();
      _error = null;
    });
    _emit('question_draft');
  }

  void _submit() {
    _focusNode.unfocus();
    final firstMissing = _questions.indexWhere(
      (question) => question['required'] == true && !_answered(question),
    );
    if (firstMissing >= 0) {
      setState(() {
        _index = firstMissing;
        _error = '请回答这道必答题';
      });
      _emit('question_draft');
      return;
    }
    _dispatchAction('question_submit', {
      'answers': _currentDraft(),
      'current_index': _index,
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_questions.isEmpty) return const SizedBox.shrink();
    if (widget.data['inline'] case final Map value) {
      final group = InlineQuestion.read(value);
      if (group != null) {
        return InlineQuestionPanel(initial: group, onAction: _dispatchAction);
      }
    }
    final colors = Theme.of(context).colorScheme;
    final question = _questions[_index];
    final id = _id(question);
    final options = (question['options'] as List? ?? const [])
        .map((value) => value.toString())
        .toList(growable: false);
    final multiple = question['selection_mode'] == 'multiple';
    final details = [
      if (_questions.length > 1) '第 ${_index + 1} / ${_questions.length} 题',
      if (options.isNotEmpty && multiple) '可多选',
      if (_questions.length > 1 && question['required'] == true) '必答',
    ].join(' · ');
    final fieldBorder = OutlineInputBorder(
      borderRadius: BorderRadius.circular(10),
      borderSide: BorderSide(color: colors.outlineVariant),
    );

    return TextFieldTapRegion(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final height = constraints.maxHeight.isFinite
              ? constraints.maxHeight
              : 560.0;
          final headerHeight = min(height, max(48.0, height * .28));
          return ConstrainedBox(
            constraints: BoxConstraints(maxHeight: height),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ConstrainedBox(
                  constraints: BoxConstraints(maxHeight: headerHeight),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: SingleChildScrollView(
                          key: ValueKey('header:$id'),
                          primary: false,
                          padding: const EdgeInsets.symmetric(vertical: 9),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              if (details.isNotEmpty)
                                Text(
                                  details,
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: colors.onSurfaceVariant,
                                  ),
                                ),
                              Semantics(
                                header: true,
                                child: Text(
                                  question['question']?.toString() ?? '',
                                  style: TextStyle(
                                    color: colors.onSurface,
                                    fontSize: 18,
                                    height: 1.35,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                              if (_paused)
                                Padding(
                                  padding: const EdgeInsets.only(top: 6),
                                  child: Text(
                                    '任务已暂停，继续后可接着回答。',
                                    style: TextStyle(
                                      color: colors.onSurfaceVariant,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      TextButton(
                        style: TextButton.styleFrom(
                          foregroundColor: colors.brightness == Brightness.dark
                              ? const Color(0xFFFFA19A)
                              : const Color(0xFFB42318),
                          minimumSize: const Size(48, 48),
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                        ),
                        onPressed: () {
                          _focusNode.unfocus();
                          _emit('question_cancel');
                        },
                        child: const Text('取消任务'),
                      ),
                    ],
                  ),
                ),
                Flexible(
                  child: LayoutBuilder(
                    builder: (context, body) => Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Flexible(
                          child: SingleChildScrollView(
                            key: ValueKey(id),
                            primary: false,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                for (final option in options)
                                  _answerOption(colors, id, option, multiple),
                              ],
                            ),
                          ),
                        ),
                        ConstrainedBox(
                          constraints: BoxConstraints(
                            maxHeight: min(140.0, body.maxHeight),
                          ),
                          child: SingleChildScrollView(
                            primary: false,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                const SizedBox(height: 10),
                                TextField(
                                  controller: _textControllers[id],
                                  focusNode: _focusNode,
                                  enabled: !_paused,
                                  minLines: 1,
                                  maxLines: 3,
                                  textInputAction: TextInputAction.newline,
                                  keyboardType: TextInputType.multiline,
                                  decoration: InputDecoration(
                                    hintText: options.isEmpty
                                        ? '自定义回答'
                                        : '自定义补充',
                                    isDense: true,
                                    filled: true,
                                    fillColor: colors.surface,
                                    enabledBorder: fieldBorder,
                                    disabledBorder: fieldBorder,
                                    focusedBorder: fieldBorder.copyWith(
                                      borderSide: BorderSide(
                                        color: colors.onSurface,
                                        width: 1.5,
                                      ),
                                    ),
                                    contentPadding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                      vertical: 14,
                                    ),
                                  ),
                                  onChanged: (_) {
                                    setState(() => _error = null);
                                    _emit('question_draft');
                                  },
                                ),
                                if (_error case final error?)
                                  Padding(
                                    padding: const EdgeInsets.only(top: 6),
                                    child: Semantics(
                                      liveRegion: true,
                                      child: Text(
                                        error,
                                        style: TextStyle(
                                          color: colors.onSurface,
                                          fontSize: 13,
                                        ),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    if (!_paused)
                      TextButton.icon(
                        style: TextButton.styleFrom(
                          foregroundColor: colors.onSurfaceVariant,
                          minimumSize: const Size(48, 48),
                        ),
                        onPressed: () {
                          _focusNode.unfocus();
                          _emit('question_pause');
                        },
                        icon: SvgPicture.asset(
                          'assets/icons/note_format/pause.svg',
                          width: 16,
                          height: 16,
                          colorFilter: ColorFilter.mode(
                            colors.onSurfaceVariant,
                            BlendMode.srcIn,
                          ),
                        ),
                        label: const Text('暂停'),
                      ),
                    Expanded(
                      child: Wrap(
                        alignment: WrapAlignment.end,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          if (!_paused && _index > 0)
                            TextButton(
                              onPressed: () => _navigate(-1),
                              child: const Text('上一题'),
                            ),
                          if (_paused)
                            FilledButton(
                              onPressed: () =>
                                  _dispatchAction('question_continue_task', {
                                    'draft': _currentDraft(),
                                    'current_index': _index,
                                  }),
                              child: const Text('继续任务'),
                            )
                          else if (_index < _questions.length - 1)
                            FilledButton(
                              onPressed: () => _navigate(1),
                              child: const Text('下一题'),
                            )
                          else
                            FilledButton(
                              onPressed: _submit,
                              child: const Text('提交并继续'),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _answerOption(
    ColorScheme colors,
    String id,
    String option,
    bool multiple,
  ) {
    final selected = _selectedOptions[id]?.contains(option) ?? false;
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(10),
      side: BorderSide(
        color: selected ? colors.onSurface : colors.outlineVariant,
      ),
    );
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Semantics(
        checked: selected,
        inMutuallyExclusiveGroup: !multiple,
        enabled: !_paused,
        child: Material(
          color: selected ? colors.surfaceContainerLow : colors.surface,
          shape: shape,
          child: InkWell(
            customBorder: shape,
            onTap: _paused ? null : () => _select(option),
            child: Container(
              constraints: const BoxConstraints(minHeight: 48),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Row(
                children: [
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: colors.brightness == Brightness.dark
                          ? Colors.white
                          : Colors.transparent,
                      shape: multiple ? BoxShape.rectangle : BoxShape.circle,
                      borderRadius: multiple ? BorderRadius.circular(4) : null,
                    ),
                    child: SvgPicture.asset(
                      _optionIconAsset(multiple: multiple, selected: selected),
                      width: 20,
                      height: 20,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(child: Text(option)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

Widget _liveAgentProcess({
  required ValueListenable<_AgentStreamPresentation> presentation,
  bool showWaitingStatus = false,
}) => ValueListenableBuilder<_AgentStreamPresentation>(
  valueListenable: presentation,
  builder: (context, process, _) {
    if (process.hasProcess) {
      return _AgentProcessPanel(presentation: process);
    }
    return showWaitingStatus
        ? const ReplyStatusHeader(text: '我在思考', animated: true)
        : const SizedBox.shrink();
  },
);

Widget? savedAgentProcessSummary(
  AiConversationMessage message, {
  bool compressing = false,
  bool compressed = false,
  String notice = '',
}) {
  if (compressing || compressed) {
    return Padding(
      key: ValueKey('process:${message.id}'),
      padding: const EdgeInsets.only(bottom: 1),
      child: Semantics(
        liveRegion: true,
        child: ReplyStatusHeader(
          textOnly: true,
          text: compressing ? '正在压缩上下文' : '上下文已压缩',
        ),
      ),
    );
  }
  if (message.hasAgentProcess) {
    final status = savedChatProcessStatus(
      message.agentProcessStatus,
      isIncomplete: message.isIncomplete,
    );
    return _AgentProcessPanel(
      key: ValueKey('process:${message.id}'),
      notice: notice,
      presentation: _AgentStreamPresentation(
        currentStep: message.agentProcessSummary ?? '',
        details: message.agentProcessDetails,
        durationMs: message.agentProcessDurationMs ?? 0,
        processStatus: status,
        completed: status == 'completed',
      ),
    );
  }
  return message.isIncomplete ? const ReplyStatusHeader(text: '已暂停') : null;
}

class _ScrollToBottomButton extends StatefulWidget {
  const _ScrollToBottomButton({
    required this.compact,
    required this.isGenerating,
    required this.onPressed,
  });

  final bool compact;
  final bool isGenerating;
  final VoidCallback onPressed;

  @override
  State<_ScrollToBottomButton> createState() => _ScrollToBottomButtonState();
}

class _ScrollToBottomButtonState extends State<_ScrollToBottomButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ringController = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1500),
  );
  bool _pressed = false;
  bool _reduceMotion = false;

  @override
  void didUpdateWidget(covariant _ScrollToBottomButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.isGenerating != widget.isGenerating) {
      _syncRingAnimation();
    }
  }

  void _syncRingAnimation() {
    if (widget.isGenerating && !_reduceMotion) {
      if (!_ringController.isAnimating) _ringController.repeat();
    } else {
      _ringController.stop();
      _ringController.value = 0;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduceMotion = MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    _syncRingAnimation();
  }

  @override
  void dispose() {
    _ringController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tablet = isLearningTablet(context);
    final diameter = widget.compact ? (tablet ? 40.0 : 38.0) : 46.0;
    final arrow = widget.compact ? (tablet ? 20.0 : 18.0) : 22.0;
    return Semantics(
      button: true,
      label: widget.isGenerating ? '跳到最新回复，正在生成' : '跳到回复底部',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onPressed,
        onTapDown: (_) => setState(() => _pressed = true),
        onTapUp: (_) => setState(() => _pressed = false),
        onTapCancel: () => setState(() => _pressed = false),
        child: AnimatedOpacity(
          duration: const Duration(milliseconds: 100),
          opacity: _pressed ? .72 : 1,
          // Only shrink the visible circle, keeping the original hit area.
          child: Container(
            width: 46,
            height: 46,
            padding: EdgeInsets.all((46 - diameter) / 2),
            child: AnimatedBuilder(
              animation: _ringController,
              builder: (context, child) => CustomPaint(
                painter: _ScrollToBottomRingPainter(
                  progress: _ringController.value,
                  animated: widget.isGenerating && !_reduceMotion,
                ),
                child: child,
              ),
              child: Container(
                decoration: const BoxDecoration(
                  shape: BoxShape.circle,
                  boxShadow: [
                    BoxShadow(
                      color: Color(0x18000000),
                      blurRadius: 12,
                      offset: Offset(0, 3),
                    ),
                  ],
                ),
                child: Padding(
                  padding: const EdgeInsets.all(1),
                  child: ClipOval(
                    child: BackdropFilter(
                      filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
                      child: DecoratedBox(
                        decoration: const BoxDecoration(
                          shape: BoxShape.circle,
                          gradient: LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: [Color(0xD9FFFFFF), Color(0x86F2F6FF)],
                          ),
                        ),
                        child: Center(
                          child: SvgPicture.asset(
                            'assets/icons/chat_note_editor/scroll_to_bottom.svg',
                            width: arrow,
                            height: arrow,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ScrollToBottomRingPainter extends CustomPainter {
  const _ScrollToBottomRingPainter({
    required this.progress,
    required this.animated,
  });

  final double progress;
  final bool animated;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final radius = (size.shortestSide - 2) / 2;
    final center = rect.center;
    final ringRect = Rect.fromCircle(center: center, radius: radius);
    final base = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.25
      ..color = const Color(0x78AEBED2);
    canvas.drawCircle(center, radius, base);
    if (!animated) return;

    final glow = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6
      ..strokeCap = StrokeCap.round
      ..shader = SweepGradient(
        transform: GradientRotation(progress * pi * 2 - pi / 2),
        colors: const [
          Color(0x00FFFFFF),
          Color(0xB5A7C7FF),
          Color(0xE8D7A8FF),
          Color(0x00FFFFFF),
        ],
        stops: const [0, .36, .56, 1],
      ).createShader(ringRect);
    canvas.drawArc(ringRect, 0, pi * 2, false, glow);
  }

  @override
  bool shouldRepaint(covariant _ScrollToBottomRingPainter oldDelegate) =>
      oldDelegate.progress != progress || oldDelegate.animated != animated;
}

class _ConversationMessages extends StatefulWidget {
  const _ConversationMessages({
    required this.readingPositions,
    this.reportLink,
    required this.openLibrarySource,
    this.revealInBook,
    required this.readingEvidence,
    this.seed,
    super.key,
    required this.onSendMcpAppMessage,
    required this.attachmentPreparationStates,
    required this.onRetryAttachment,
    required this.record,
    required this.presentationRevision,
    this.targetMessageId,
    required this.messages,
    required this.scrollController,
    required this.isGenerating,
    required this.isContinuingReply,
    required this.continuingReplyId,
    this.liveQuestionSubmissions = const [],
    required this.openQuestion,
    required this.activeQuestion,
    required this.onCollapseQuestion,
    required this.stoppedEmptyReplyParentId,
    required this.isPreparingToSend,
    required this.compressingReplyId,
    required this.compressedSnapshot,
    required this.isSelectingVersion,
    required this.isUserScrollingMessages,
    required this.streamingReply,
    required this.agentClarification,
    required this.agentStreamPresentation,
    required this.imageGenerationInProgress,
    required this.onScrollNotification,
    required this.onReplyBodyOverflowChanged,
    required this.onResultSeen,
    required this.onScrollMetricsChanged,
    required this.onCopy,
    required this.onCopySelectedText,
    required this.onEditMessage,
    required this.onFeedback,
    required this.onShare,
    required this.onDelete,
    required this.onRegenerate,
    required this.onSelectVersion,
    required this.onSelectQuestionVersion,
    required this.onOpenDraftReview,
    required this.onUseCreatedSkill,
    required this.onRetryPhoto,
    this.annotations = const [],
    this.annotationEditorVisible = false,
    required this.onAnnotate,
    required this.onAnnotationNavigation,
    required this.onPreviewImages,
    required this.onFileAnnotations,
  });

  final AiConversationRecord record;
  final Future<void> Function(BookSourceRecord, ReadingCompanionEvidence?)
  openLibrarySource;
  final Future<void> Function(ReadingCompanionEvidence)? revealInBook;
  final ValueListenable<List<ReadingCompanionEvidence>> readingEvidence;
  final String? seed;
  final void Function(AiConversationRecord, AiConversationMessage) onResultSeen;
  final List<Map<String, Object?>> liveQuestionSubmissions;
  final ChatReadingMemory readingPositions;
  final ValueChanged<InlineQuestion> openQuestion;
  final (String, String)? activeQuestion;
  final VoidCallback onCollapseQuestion;
  final Future<bool> Function(String, String) onSendMcpAppMessage;
  final Widget? reportLink;
  final int presentationRevision;
  final String? targetMessageId;
  final List<AiConversationMessage> messages;
  final _ReadingScrollController scrollController;
  final bool isGenerating;
  final bool isContinuingReply;
  final String? continuingReplyId;
  final String? stoppedEmptyReplyParentId;
  final bool isPreparingToSend;
  final String? compressingReplyId, compressedSnapshot;
  final bool isSelectingVersion;
  final bool isUserScrollingMessages;
  final ValueListenable<String> streamingReply;
  final ValueListenable<_AgentClarification?> agentClarification;
  final ValueListenable<Map<String, AttachmentPreparationState>>
  attachmentPreparationStates;
  final ValueChanged<HomeChatAttachment> onRetryAttachment;
  final ValueListenable<_AgentStreamPresentation> agentStreamPresentation;
  final ValueListenable<bool> imageGenerationInProgress;
  final bool Function(ScrollNotification) onScrollNotification;
  final ValueChanged<bool> onReplyBodyOverflowChanged;
  final ValueChanged<ScrollMetrics> onScrollMetricsChanged;
  final Future<void> Function(AiConversationMessage) onCopy;
  final Future<void> Function(String) onCopySelectedText;
  final ValueChanged<AiConversationMessage> onEditMessage;
  final Future<void> Function(_ReplyFeedbackKind) onFeedback;
  final Future<void> Function(AiConversationMessage) onShare;
  final Future<void> Function(AiConversationMessage) onDelete;
  final Future<void> Function(String) onRegenerate;
  final Future<bool> Function(String) onSelectVersion;
  final Future<bool> Function(String) onSelectQuestionVersion;
  final ValueChanged<String> onOpenDraftReview;
  final ValueChanged<CreatedSkillReceipt> onUseCreatedSkill;
  final ValueChanged<AiConversationMessage> onRetryPhoto;
  final List<ChatAnnotation> annotations;
  final bool annotationEditorVisible;
  final Future<void> Function(
    ChatAnnotation,
    Offset, {
    Rect? Function()? resolveAnchor,
  })
  onAnnotate;
  final VoidCallback onAnnotationNavigation;
  final Future<void> Function(List<ChatImageSource>, int) onPreviewImages;
  final ApplyFileComments onFileAnnotations;

  @override
  State<_ConversationMessages> createState() => _ConversationMessagesState();
}

class _ConversationMessagePadding extends StatelessWidget {
  const _ConversationMessagePadding({
    required this.annotationEditorVisible,
    required this.sliver,
  });

  final bool annotationEditorVisible;
  final Widget sliver;

  @override
  Widget build(BuildContext context) {
    final annotationPadding = annotationEditorVisible
        ? 160 + MediaQuery.viewInsetsOf(context).bottom
        : 0.0;
    return SliverPadding(
      padding: EdgeInsets.only(top: 24, bottom: 20 + annotationPadding),
      sliver: sliver,
    );
  }
}

class _ConversationMessagesState extends State<_ConversationMessages>
    with WidgetsBindingObserver {
  bool _readingDrag = false;
  int? _openingReadingEpoch;
  int? _awaitingReadingStream;

  void _finishReadingRestore(int epoch) {
    if (mounted && _openingReadingEpoch == epoch) {
      setState(() => _openingReadingEpoch = null);
    }
  }

  final Map<String, ChatMessagePresentation> _presentations = {};
  final Map<String, double> _messageRowHeights = {};
  ChatAnnotation? _annotationHighlight;
  Timer? _annotationHighlightTimer;
  int _annotationNavigationEpoch = 0;

  @override
  void dispose() {
    _artifactSessionRevision.removeListener(_artifactAccountChanged);
    WidgetsBinding.instance.removeObserver(this);
    _annotationNavigationEpoch++;
    _annotationHighlightTimer?.cancel();
    super.dispose();
  }

  ChatMessagePresentation _presentation(AiConversationMessage message) =>
      _presentations.putIfAbsent(
        message.id,
        () => presentChatMessage(widget.record, message),
      );

  AiConversationMessage? _annotationQuestion(AiConversationMessage? reply) =>
      reply == null
      ? widget.messages.reversed.where((m) => m.isUser).firstOrNull
      : widget.record.nodeById(reply.parentMessageId ?? '');

  Future<void> _locateAnnotation(ChatAnnotation annotation) async {
    FocusManager.instance.primaryFocus?.unfocus();
    _clearActiveSelection();
    widget.onAnnotationNavigation();
    final epoch = ++_annotationNavigationEpoch;
    final conversationId = widget.record.id;
    bool cancelled() =>
        !mounted ||
        epoch != _annotationNavigationEpoch ||
        widget.record.id != conversationId;
    void unavailable(String message) {
      if (!cancelled()) AppToast.show(context, message);
    }

    if (annotation.isImage) {
      final images = widget.messages
          .expand((m) => m.attachments)
          .where((a) => a.isImage)
          .map(ChatImageSource.fromAttachment)
          .toList();
      final index = images.indexWhere((a) => a.id == annotation.attachmentId);
      if (index < 0) {
        unavailable('原图片不在当前会话中，仍可查看注释详情');
        return;
      }
      await widget.onPreviewImages(images, index);
      return;
    }
    final source = widget.record.nodeById(annotation.messageId ?? '');
    if (source == null || source.isDeletedMarker) {
      unavailable('原文已删除或来源无法确认，仍可查看注释详情');
      return;
    }
    if (annotation.fileRef case final ref?) {
      final file = source.outputArtifacts
          .where(
            (item) =>
                item['internal'] != true &&
                ConversationFile.resultId(
                      widget.record.id,
                      source.id,
                      '${item['task_id']}',
                      '${item['id']}',
                    ) ==
                    ref,
          )
          .firstOrNull;
      if (file == null || !widget.messages.any((m) => m.id == source.id)) {
        unavailable('原文件不在当前对话中，仍可查看注释详情');
        return;
      }
      await _previewDocumentArtifact(
        file,
        sourceId: source.id,
        locate: annotation,
      );
      return;
    }
    if (annotation.sourceHash !=
        sha256.convert(utf8.encode(source.text)).toString()) {
      unavailable('原文版本已改变，无法准确定位');
      return;
    }
    final revealed = await revealChatMessage(
      messageId: source.id,
      messageIds: _messageRows.reversed.map((r) => r.message.id).toList(),
      anchors: _messageAnchorKeys,
      heights: _messageRowHeights,
      controller: widget.scrollController,
      cancelled: cancelled,
    );
    if (!mounted || cancelled()) return;
    if (!revealed) {
      unavailable('原文不在当前分支或暂时无法定位');
      return;
    }
    final root = _messageContentKeys[source.id]?.currentContext
        ?.findRenderObject();
    final viewport = _messageViewportKey.currentContext?.findRenderObject();
    if (root is! RenderBox ||
        viewport is! RenderBox ||
        !widget.scrollController.hasClients) {
      return;
    }
    final boxes = chatTextQuoteBoxes(root, annotation);
    if (boxes.isEmpty) {
      unavailable('未找到原文选区，仍可查看注释详情');
      return;
    }
    final position = widget.scrollController.position;
    final top =
        root.localToGlobal(boxes.first.topLeft).dy -
        viewport.localToGlobal(Offset.zero).dy;
    final offset = (position.pixels - top + viewport.size.height * .25)
        .clamp(position.minScrollExtent, position.maxScrollExtent)
        .toDouble();
    if (MediaQuery.disableAnimationsOf(context)) {
      widget.scrollController.jumpTo(offset);
    } else {
      await widget.scrollController.animateTo(
        offset,
        duration: const Duration(milliseconds: 240),
        curve: Curves.easeOutCubic,
      );
    }
    if (cancelled()) return;
    _annotationHighlightTimer?.cancel();
    setState(() => _annotationHighlight = annotation);
    _annotationHighlightTimer = Timer(const Duration(seconds: 2), () {
      if (!cancelled()) setState(() => _annotationHighlight = null);
    });
  }

  _AgentClarification? _currentClarification(_AgentClarification? value) {
    if (value == null ||
        value.questionPanel ||
        value.waitingForOperation ||
        value.conversationId != widget.record.id) {
      return null;
    }
    final latestUser = widget.messages.reversed
        .where((message) => message.isUser)
        .firstOrNull;
    return latestUser?.id == value.messageId ? value : null;
  }

  late List<AiConversationMessage> _messageSnapshot;
  late List<_ConversationMessageRow> _messageRows;
  late ThemeData _assistantMarkdownTheme;
  _MessageSelectionAreaState? _activeSelectionArea;
  final Map<String, GlobalKey> _versionAnchorKeys = {};
  final Map<String, GlobalKey> _messageAnchorKeys = {};
  final Map<String, GlobalKey> _messageContentKeys = {};
  final Set<String> _downloadingArtifactKeys = {};
  final Set<String> _openingArtifactKeys = {};
  final Map<String, Future<Uint8List>> _artifactPreviewFutures = {};
  final _filePreviews = TaskPreviewCache();
  final Map<String, String> _artifactPreviewErrors = {};
  final Map<String, String> _artifactDownloadErrors = {};
  final Map<String, Future<bool>> _artifactSavedChecks = {};
  late final ValueListenable<int> _artifactSessionRevision;
  late Future<String?> _artifactDownloadOwner;
  final GlobalKey _messageViewportKey = GlobalKey(
    debugLabel: 'conversation-message-viewport',
  );
  final GlobalKey _latestReplyBodyKey = GlobalKey(
    debugLabel: 'latest-reply-body',
  );
  int _versionAnchorEpoch = 0;
  _PendingVersionAnchor? _pendingVersionAnchor;
  bool _replyBodyMeasurementScheduled = false;

  bool _lastReportedReplyOverflow = false;

  @override
  void initState() {
    super.initState();
    final cloud = CapabilityCloudSync.instance;
    _artifactSessionRevision = cloud.emailSessionRevision;
    _artifactDownloadOwner = cloud.capabilityOwnerEmail.catchError(
      (Object _) => null,
    );
    _artifactSessionRevision.addListener(_artifactAccountChanged);
    WidgetsBinding.instance.addObserver(this);
    _rebuildMessageRows();
    _scheduleMessageFocus();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _assistantMarkdownTheme = replyMarkdownTheme(Theme.of(context));
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _artifactSavedChecks.isNotEmpty) {
      setState(_artifactSavedChecks.clear);
    }
  }

  @override
  void didUpdateWidget(covariant _ConversationMessages oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.record.id != widget.record.id) {
      _filePreviews.clear();
      _artifactPreviewFutures.clear();
      _artifactPreviewErrors.clear();
      _artifactDownloadErrors.clear();
      _artifactSavedChecks.clear();
      _lastReportedReplyOverflow = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.onReplyBodyOverflowChanged(false);
      });
    }
    if (oldWidget.record.id != widget.record.id ||
        oldWidget.presentationRevision != widget.presentationRevision) {
      _annotationNavigationEpoch++;
      _annotationHighlightTimer?.cancel();
      _annotationHighlight = null;
      _messageRowHeights.clear();
      _clearActiveSelection();
      _versionAnchorEpoch++;
      _versionAnchorKeys.clear();
      _pendingVersionAnchor = null;
    }
    final messagesChanged = !_messagesMatchSnapshot();
    if (messagesChanged) {
      _rebuildMessageRows();
      _scheduleReplyBodyMeasurement();
    }
    if (oldWidget.record.id != widget.record.id ||
        oldWidget.presentationRevision != widget.presentationRevision ||
        oldWidget.targetMessageId != widget.targetMessageId) {
      _scheduleMessageFocus();
    }
    if (messagesChanged && _pendingVersionAnchor != null) {
      final epoch = _pendingVersionAnchor!.epoch;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _restoreVersionAnchor(epoch);
        if (mounted && epoch == _versionAnchorEpoch) _scheduleReadingRestore();
      });
    }
  }

  bool _messagesMatchSnapshot() {
    if (_messageSnapshot.length != widget.messages.length) return false;
    for (var index = 0; index < _messageSnapshot.length; index++) {
      if (!identical(_messageSnapshot[index], widget.messages[index])) {
        return false;
      }
    }
    return true;
  }

  void _rebuildMessageRows() {
    _presentations.clear();
    _messageSnapshot = List<AiConversationMessage>.of(widget.messages);
    _messageRows = [];
    final latestQuestion = widget.record.latestUserMessage?.id;
    for (final message in _messageSnapshot) {
      if (message.isDeletedMarker) continue;
      if (message.isUser) {
        if (message.isQuestionAnswer && message.agentReplyNotice.isEmpty) {
          continue;
        }
        _messageRows.add(_ConversationMessageRow(message: message));
        continue;
      }
      if (!message.hasAssistantContent ||
          (message.parentMessageId != latestQuestion &&
              !hasReplyOutput(message) &&
              !hasReplyFollowUp(message) &&
              savedAgentQuestionSubmissions(widget.record, message).isEmpty)) {
        continue;
      }
      final visibleText = visibleChatAssistantText(message.text);
      final segments = visibleText.trim().isEmpty
          ? const <String>[]
          : _splitAssistantMarkdown(visibleText) ?? [visibleText];
      _messageRows.add(
        _ConversationMessageRow(
          message: message,
          text: visibleText,
          segments: segments,
        ),
      );
    }
  }

  void _scheduleMessageFocus() {
    final targetId = widget.targetMessageId;
    _awaitingReadingStream = null;
    if (targetId == null || targetId.isEmpty) {
      _scheduleReadingRestore(opening: true);
      return;
    }
    _openingReadingEpoch = null;
    widget.scrollController.openingPixels = 0;
    final epoch = ++_annotationNavigationEpoch;
    bool cancelled() =>
        !mounted ||
        widget.targetMessageId != targetId ||
        epoch != _annotationNavigationEpoch;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (cancelled()) return;
      widget.onAnnotationNavigation();
      final revealed = await revealChatMessage(
        messageId: targetId,
        messageIds: _messageRows.reversed.map((row) => row.message.id).toList(),
        anchors: _messageAnchorKeys,
        heights: _messageRowHeights,
        controller: widget.scrollController,
        cancelled: cancelled,
      );
      if (cancelled() || !revealed) return;
      if (!mounted) return;
      final targetContext = _messageAnchorKeys[targetId]?.currentContext;
      if (targetContext == null || !targetContext.mounted) return;
      unawaited(
        Scrollable.ensureVisible(
          targetContext,
          alignment: .25,
          duration: const Duration(milliseconds: 240),
          curve: Curves.easeOutCubic,
        ),
      );
    });
  }

  GlobalKey _messageAnchorKey(String messageId) =>
      _messageAnchorKeys.putIfAbsent(
        messageId,
        () => GlobalKey(debugLabel: 'message:$messageId'),
      );

  bool _isLatestAssistantRow(_ConversationMessageRow row) {
    for (final candidate in _messageRows.reversed) {
      if (candidate.text == null) continue;
      return identical(candidate, row);
    }
    return false;
  }

  Widget _readingSources(
    BuildContext context,
    String text,
    AgentReplyMetadata? metadata,
    List<ReadingCompanionEvidence> evidence,
  ) {
    final citations = companionReplyCitations(
      text,
      metadata?.materialEvidence ?? const [],
      evidence,
    );
    if (citations.readingTargets.isEmpty) return const SizedBox.shrink();
    return _assistantMarkdown(
      context,
      citations.markdown.substring(text.trimRight().length).trimLeft(),
      isStreaming: false,
      readingSources: citations.materials,
      readingTargets: citations.readingTargets,
    );
  }

  Widget _assistantBodyWithQuestions(
    BuildContext context,
    String text,
    List<Map<String, Object?>> submissions, {
    AiConversationMessage? answer,
    required bool streaming,
    _AgentClarification? liveResult,
    Widget? progress,
    int? liveTextLength,
  }) {
    final AgentReplyMetadata? metadata = streaming
        ? widget.agentStreamPresentation.value
        : answer;
    final liveCards = [
      if (liveResult != null)
        for (final id in liveResult.surfaceIds)
          AgentResultCardData(
            surfaceId: id,
            textAfter: max(
              0,
              (liveTextLength ?? text.length) -
                  (liveResult.resultOffsets[id] ?? text.length),
            ),
            envelopes: const [],
          ),
    ];
    final resultCards = answer == null
        ? liveCards
        : _resultCardsForContinuedReply(answer, text, liveCards);
    final process = streaming ? widget.agentStreamPresentation.value : null;
    final visuals = _distinctTaskArtifacts([
      ...?process?.images,
      ...?answer?.outputArtifacts,
    ]).where(_galleryItem).toList();
    final positioned = <int, List<Map<String, Object?>>>{};
    for (final item in visuals) {
      if (item['display_as_link'] == true) continue;
      if (item['image_offset'] case final int offset) {
        (positioned[offset] ??= []).add(item);
      }
    }
    if (process?.imagePending == true && process?.imageOffset != null) {
      positioned.putIfAbsent(process!.imageOffset!, () => []);
    }
    final inserts = [
      for (final offset in positioned.keys)
        <String, Object?>{'kind': 'illustration', 'offset': offset},
      ...submissions.where(
        (item) => widget.activeQuestion != (item['task_id'], item['inline_id']),
      ),
      ...mergeChatProcessDetails([
        if (streaming && answer != null) ...answer.agentProcessDetails,
        ...?metadata?.agentProcessDetails,
      ]).where(
        (row) =>
            row['kind'] == 'follow_up' &&
            row['intent_mode'] != 'question_answer',
      ),
    ];
    final ordered = inserts.indexed.toList()
      ..sort((a, b) {
        final byOffset = (a.$2['offset'] as int? ?? 0).compareTo(
          b.$2['offset'] as int? ?? 0,
        );
        return byOffset == 0 ? a.$1.compareTo(b.$1) : byOffset;
      });
    final parts = splitAgentReplyAtQuestions(
      presentedAgentReply(text, metadata?.agentProcessDetails ?? const []),
      ordered.map((entry) => entry.$2),
      resultCards: resultCards,
    );
    final lastText = parts.lastIndexWhere((part) => part is AgentReplyText);
    final after = parts.lastIndexWhere(
      (part) => part is AgentReplyQuestion && part.value['kind'] == 'follow_up',
    );
    final question = _annotationQuestion(answer);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (progress != null && after == -1) progress,
        for (final (index, part) in parts.indexed) ...[
          Padding(
            padding: EdgeInsets.only(
              bottom: index == parts.length - 1
                  ? 0
                  : _homeAssistantMarkdownSegmentSpacing,
            ),
            child: switch (part) {
              AgentReplyText(:final text) =>
                streaming && index == lastText
                    ? _assistantStreamingText(
                        context,
                        text,
                        question: question,
                        metadata: metadata,
                      )
                    : _assistantText(
                        context,
                        text,
                        metadata: metadata,
                        question: question,
                      ),
              AgentReplyQuestion(:final value)
                  when value['kind'] == 'illustration' =>
                positioned[value['offset']]!.isEmpty
                    ? const _ImageGenerationProgress()
                    : _mediaGroup(
                        positioned[value['offset']]!,
                        visuals,
                        answer?.id ?? widget.record.id,
                      ),
              AgentReplyQuestion(:final value)
                  when value['kind'] == 'follow_up' =>
                Align(
                  alignment: Alignment.centerRight,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      vertical: 9,
                      horizontal: 14,
                    ),
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.surfaceContainerLow,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Text(value['text'] as String),
                  ),
                ),
              AgentReplyQuestion(:final value) => SelectionContainer.disabled(
                child: switch (InlineQuestion.read(value)) {
                  final group? when !group.complete => InlineQuestionPrompt(
                    key: ValueKey(group.key),
                    group: group,
                    onOpen: () => widget.openQuestion(group),
                  ),
                  _ => AgentQuestionSummary(
                    key: ValueKey((
                      value['task_id'],
                      value['interrupt_ref'] ?? value['inline_id'],
                      index,
                    )),
                    value: value,
                  ),
                },
              ),
              AgentReplyResult(:final card) => _resultCardForReply(
                card,
                answer: answer,
                liveResult: liveResult,
                liveWebSources: metadata?.agentWebSources ?? const [],
              ),
            },
          ),
          if (progress != null && index == after) progress,
        ],
        if (streaming && widget.revealInBook != null)
          ValueListenableBuilder<List<ReadingCompanionEvidence>>(
            valueListenable: widget.readingEvidence,
            builder: (context, live, _) => _readingSources(
              context,
              text,
              metadata,
              [...?answer?.readingEvidence, ...live],
            ),
          ),
      ],
    );
  }

  Widget _resultCardForReply(
    AgentResultCardData card, {
    required AiConversationMessage? answer,
    required _AgentClarification? liveResult,
    required List<AiChatWebSource> liveWebSources,
  }) {
    if (card.envelopes.isEmpty) {
      final surface = liveResult?.processor.model.getSurface(card.surfaceId);
      if (surface == null) return const SizedBox.shrink();
      return AgentResultCard(
        key: ObjectKey(surface),
        surface: surface,
        buildMarkdown: (context, text) =>
            _resultCardMarkdown(context, text, liveWebSources),
        resolveLink: _resultWebUri,
        webSources: liveWebSources,
        showActions: false,
      );
    }
    return SavedAgentResultCard(
      key: ValueKey((answer?.id, card.surfaceId)),
      surfaceId: card.surfaceId,
      envelopes: card.envelopes,
      catalog: _agentClarificationCatalog,
      buildMarkdown: (context, text) => _resultCardMarkdown(
        context,
        text,
        answer?.agentWebSources ?? const [],
      ),
      resolveLink: _resultWebUri,
      webSources: answer?.agentWebSources ?? const [],
    );
  }

  void _scheduleReplyBodyMeasurement() {
    if (_replyBodyMeasurementScheduled) return;
    _replyBodyMeasurementScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _replyBodyMeasurementScheduled = false;
      if (!mounted) return;
      _resumeReadingWhenStreamArrives();
      _measureReplyBodyOverflow();
      _markLatestVisibleResult();
    });
  }

  void _markLatestVisibleResult() {
    final answer = widget.record.messages.lastOrNull;
    if (answer == null ||
        answer.isUser ||
        answer.isIncomplete ||
        answer.isDeletedMarker ||
        widget.isGenerating) {
      return;
    }
    final viewport = _messageViewportKey.currentContext?.findRenderObject();
    final content = _messageContentKeys[answer.id]?.currentContext
        ?.findRenderObject();
    if (viewport is! RenderBox ||
        !viewport.hasSize ||
        content is! RenderBox ||
        !content.hasSize) {
      return;
    }
    final view = viewport.localToGlobal(Offset.zero) & viewport.size;
    final result = content.localToGlobal(Offset.zero) & content.size;
    final visible = view.intersect(result);
    if (visible.width > 0 &&
        visible.height >= min(24, result.height) &&
        result.height > 0) {
      widget.onResultSeen(widget.record, answer);
    }
  }

  void _reportReplyBodyOverflow(bool overflows) {
    if (_lastReportedReplyOverflow == overflows) return;
    _lastReportedReplyOverflow = overflows;
    widget.onReplyBodyOverflowChanged(overflows);
  }

  void _measureReplyBodyOverflow() {
    final position = widget.scrollController.hasClients
        ? widget.scrollController.position
        : null;
    _reportReplyBodyOverflow(
      position != null &&
          position.hasContentDimensions &&
          position.extentBefore > 1,
    );
  }

  void _handleSelectionAreaStateChanged(
    _MessageSelectionAreaState area,
    bool hasSelection,
  ) {
    if (hasSelection) {
      if (identical(_activeSelectionArea, area)) return;
      final previous = _activeSelectionArea;
      _activeSelectionArea = area;
      previous?._clearSelection();
    } else if (identical(_activeSelectionArea, area)) {
      _activeSelectionArea = null;
    }
  }

  void _clearActiveSelection() {
    _activeSelectionArea?._clearSelection();
  }

  GlobalKey _versionAnchorKeyFor(AiConversationMessage message) {
    final questionId =
        '${widget.record.id}:${message.parentMessageId ?? message.id}';
    return _versionAnchorKeys.putIfAbsent(
      questionId,
      () => GlobalKey(debugLabel: 'reply-version-anchor-$questionId'),
    );
  }

  GlobalKey _questionVersionAnchorKeyFor(AiConversationMessage message) {
    final questionId =
        '${widget.record.id}:${message.parentMessageId ?? '__root__'}';
    return _versionAnchorKeys.putIfAbsent(
      'prompt:$questionId',
      () => GlobalKey(debugLabel: 'prompt-version-anchor-$questionId'),
    );
  }

  double? _anchorTop(GlobalKey key) {
    final renderObject = key.currentContext?.findRenderObject();
    if (renderObject is! RenderBox ||
        !renderObject.attached ||
        !renderObject.hasSize) {
      return null;
    }
    return renderObject.localToGlobal(Offset.zero).dy;
  }

  Future<void> _selectVersion(
    AiConversationMessage message,
    String versionId,
  ) async {
    if (widget.isGenerating || widget.isPreparingToSend) return;
    final epoch = ++_versionAnchorEpoch;
    _pendingVersionAnchor = null;
    final anchorKey = _versionAnchorKeyFor(message);
    final anchorTop = _anchorTop(anchorKey);
    if (anchorTop != null && !widget.isUserScrollingMessages) {
      _pendingVersionAnchor = _PendingVersionAnchor(
        anchorKey,
        anchorTop,
        epoch,
      );
    }
    final selected = await widget.onSelectVersion(versionId);
    if (!selected && epoch == _versionAnchorEpoch) {
      _pendingVersionAnchor = null;
    }
  }

  Future<void> _selectQuestionVersion(
    AiConversationMessage message,
    String versionId,
  ) async {
    if (widget.isGenerating || widget.isPreparingToSend) return;
    final epoch = ++_versionAnchorEpoch;
    _pendingVersionAnchor = null;
    final anchorKey = _questionVersionAnchorKeyFor(message);
    final anchorTop = _anchorTop(anchorKey);
    if (anchorTop != null && !widget.isUserScrollingMessages) {
      _pendingVersionAnchor = _PendingVersionAnchor(
        anchorKey,
        anchorTop,
        epoch,
      );
    }
    final selected = await widget.onSelectQuestionVersion(versionId);
    if (!selected && epoch == _versionAnchorEpoch) {
      _pendingVersionAnchor = null;
    }
  }

  void _restoreVersionAnchor(int epoch) {
    if (epoch != _versionAnchorEpoch) return;
    final pending = _pendingVersionAnchor;
    if (!mounted || pending == null || pending.epoch != epoch) {
      return;
    }
    if (!widget.scrollController.hasClients) {
      _pendingVersionAnchor = null;
      return;
    }
    if (widget.isUserScrollingMessages) {
      _versionAnchorEpoch++;
      _pendingVersionAnchor = null;
      return;
    }
    final nextTop = _anchorTop(pending.key);
    if (nextTop == null) {
      _pendingVersionAnchor = null;
      return;
    }
    final position = widget.scrollController.position;
    if (!position.hasContentDimensions) {
      _pendingVersionAnchor = null;
      return;
    }
    final desired = position.pixels - nextTop + pending.top;
    final target = desired
        .clamp(position.minScrollExtent, position.maxScrollExtent)
        .toDouble();
    if ((target - position.pixels).abs() > .5) {
      widget.scrollController.jumpTo(target);
    }
    _pendingVersionAnchor = null;
  }

  bool _isPhoto(Map<String, Object?> item) =>
      item['media_type']?.toString().startsWith('image/') == true;

  bool _galleryItem(Map<String, Object?> item) =>
      _isPhoto(item) ||
      (item['display_as_link'] != true &&
          isChatVisualization(item) &&
          item['task_id'] != null);

  Widget _mediaGroup(
    List<Map<String, Object?>> group,
    List<Map<String, Object?>> gallery,
    String sourceId,
  ) {
    Widget item(BuildContext context, int i) => _assistantArtifactCard(
      group[i],
      imageGroup: gallery,
      sourceId: sourceId,
    );
    return group.length == 1
        ? item(context, 0)
        : ReplyPhotoStack(
            key: ValueKey((sourceId, _artifactKey(group.first))),
            count: group.length,
            itemBuilder: item,
          );
  }

  Widget _assistantArtifactCards(AiConversationMessage message) {
    final artifacts = _distinctTaskArtifacts(
      message.outputArtifacts.where(
        (artifact) =>
            artifact['id']?.toString().trim().isNotEmpty == true &&
            artifact['name']?.toString().trim().isNotEmpty == true,
      ),
    );
    final inline = inlineTaskFiles(message.text, artifacts);
    artifacts.removeWhere(inline.contains);
    if (artifacts.isEmpty) return const SizedBox.shrink();
    final images = artifacts.where(_galleryItem).toList(growable: false);
    final groups = <List<Map<String, Object?>>>[];
    for (final item in artifacts) {
      if (_galleryItem(item) &&
          item['image_offset'] is int &&
          item['display_as_link'] != true)
        continue;
      final previous = groups.lastOrNull?.last;
      if (previous != null &&
          _isPhoto(previous) &&
          _isPhoto(item) &&
          item['display_as_link'] != true &&
          previous['display_as_link'] != true &&
          previous['task_id'] == item['task_id'] &&
          previous['group_id'] == item['group_id']) {
        groups.last.add(item);
      } else {
        groups.add([item]);
      }
    }
    if (groups.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: groups.map((group) {
          final artifact = group.first;
          final key = _artifactKey(artifact);
          final downloadError = _artifactDownloadErrors[key];
          final previewError = _artifactPreviewErrors[key];
          return Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _mediaGroup(group, images, message.id),
                if (downloadError != null)
                  AgentReplyNotice(downloadError, isError: true),
                if (previewError != null && previewError != downloadError)
                  AgentReplyNotice(previewError),
              ],
            ),
          );
        }).toList(),
      ),
    );
  }

  String _artifactKey(Map<String, Object?> artifact) =>
      '${artifact['task_id']?.toString().trim() ?? ''}:${artifact['id']?.toString().trim() ?? ''}';

  void _artifactAccountChanged() {
    setState(() {
      _artifactDownloadOwner = CapabilityCloudSync.instance.capabilityOwnerEmail
          .catchError((Object _) => null);
      _artifactSavedChecks.clear();
      _filePreviews.clear();
      _artifactPreviewFutures.clear();
      _artifactDownloadErrors.clear();
      _artifactPreviewErrors.clear();
    });
  }

  Future<String?> _artifactReceiptKey(String taskId, String artifactId) async {
    if (taskId.isEmpty || artifactId.isEmpty) return null;
    final revision = _artifactSessionRevision.value;
    final owner = await _artifactDownloadOwner;
    if (owner == null || revision != _artifactSessionRevision.value)
      return null;
    return taskArtifactDownloadKey(
      server: CapabilityCloudSync.instance.capabilityEndpoint(''),
      owner: owner,
      taskId: taskId,
      artifactId: artifactId,
    );
  }

  Future<bool> _checkArtifactSaved(Map<String, Object?> artifact) async {
    final key = await _artifactReceiptKey(
      artifact['task_id']?.toString().trim() ?? '',
      artifact['id']?.toString().trim() ?? '',
    );
    if (key == null) return false;
    try {
      return await isTaskArtifactSaved(key);
    } on Object {
      return false;
    }
  }

  Widget _artifactDownloadButton(
    Map<String, Object?> artifact, {
    String label = '下载文件',
    bool compact = false,
  }) {
    final key = _artifactKey(artifact);
    final downloading = _downloadingArtifactKeys.contains(key);
    final failed = _artifactDownloadErrors.containsKey(key);
    return FutureBuilder<bool>(
      key: ValueKey((widget.record.id, _artifactSessionRevision.value, key)),
      future: downloading || failed
          ? null
          : _artifactSavedChecks.putIfAbsent(
              key,
              () => _checkArtifactSaved(artifact),
            ),
      builder: (context, snapshot) {
        final saved =
            !downloading &&
            !failed &&
            snapshot.connectionState == ConnectionState.done &&
            snapshot.data == true;
        final color = Theme.of(context).colorScheme.onSurfaceVariant;
        if (compact) {
          return IconButton(
            tooltip: downloading
                ? '正在下载'
                : saved
                ? '已保存'
                : failed
                ? '重试'
                : label,
            onPressed:
                downloading || saved || _openingArtifactKeys.contains(key)
                ? null
                : () => unawaited(_downloadArtifact(artifact)),
            style: IconButton.styleFrom(
              overlayColor: Colors.transparent,
              splashFactory: NoSplash.splashFactory,
            ),
            icon: Icon(
              saved
                  ? Icons.check
                  : downloading
                  ? Icons.hourglass_empty
                  : failed
                  ? Icons.refresh
                  : Icons.file_download_outlined,
              color: const Color(0xff303134),
            ),
          );
        }
        return TextButton(
          onPressed: downloading || saved || _openingArtifactKeys.contains(key)
              ? null
              : () => unawaited(_downloadArtifact(artifact)),
          style: TextButton.styleFrom(
            disabledForegroundColor: saved ? color : null,
            overlayColor: Colors.transparent,
            splashFactory: NoSplash.splashFactory,
            padding: EdgeInsets.zero,
            alignment: Alignment.centerLeft,
          ),
          child: downloading
              ? Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SizedBox.square(
                      dimension: 14,
                      child: CircularProgressIndicator(
                        strokeWidth: 1.7,
                        color: color,
                      ),
                    ),
                    const SizedBox(width: 8),
                    const Text('下载中'),
                  ],
                )
              : Text(saved ? '已保存' : (failed ? '重试' : label)),
        );
      },
    );
  }

  String _imagePreviewKey(TaskFile artifact) {
    final hash = artifact['sha256'];
    return _artifactKey(artifact) + (hash == null ? '' : ':$hash');
  }

  Future<Uint8List> _artifactImageBytes(TaskFile artifact) {
    final taskId = artifact['task_id'].toString();
    final id = artifact['id'].toString();
    final hash = artifact['sha256'];
    final key = _imagePreviewKey(artifact);
    return _artifactPreviewFutures.putIfAbsent(key, () async {
      try {
        Future<Uint8List> download() => CapabilityCloudSync.instance
            .downloadTaskArtifact(taskId, id, cacheImage: true);
        return await _filePreviews.load(taskId, id, hash, download);
      } catch (_) {
        _artifactPreviewFutures.remove(key);
        rethrow;
      }
    });
  }

  Widget _assistantArtifactCard(
    Map<String, Object?> artifact, {
    List<Map<String, Object?>>? imageGroup,
    required String sourceId,
  }) {
    if (artifact['media_type'] == 'application/vnd.xiaoqi.mcp-app+json') {
      final conversationId = widget.record.id;
      return McpAppCard(
        key: ValueKey('mcp-app-${artifact['task_id']}-${artifact['id']}'),
        artifact: artifact,
        onSendMessage: (text) =>
            widget.onSendMcpAppMessage(text, conversationId),
      );
    }
    final artifactId = artifact['id']!.toString();
    final taskId = artifact['task_id']?.toString() ?? '';
    if (isChatVisualization(artifact) && artifact['display_as_link'] == true) {
      return TaskFileLink(
        file: artifact,
        onOpen: () =>
            unawaited(_previewDocumentArtifact(artifact, sourceId: sourceId)),
      );
    }
    if (_isPhoto(artifact) && artifact['display_as_link'] == true) {
      return TaskFileLink(
        file: artifact,
        label: '查看生成的图片',
        onOpen: () =>
            unawaited(_showImagePreview(artifact, imageGroup ?? [artifact])),
      );
    }
    if (taskId.isNotEmpty &&
        artifactId.isNotEmpty &&
        isChatVisualization(artifact)) {
      final revision = _artifactSessionRevision.value;
      return FutureBuilder<Uint8List>(
        key: ValueKey((taskId, artifactId, revision, artifact['sha256'])),
        future: _artifactImageBytes(artifact),
        builder: (context, snapshot) {
          if (revision != _artifactSessionRevision.value) {
            return const SizedBox.shrink();
          }
          if (snapshot.hasError) {
            return TaskFileLink(
              file: artifact,
              onOpen: () => unawaited(
                _previewDocumentArtifact(artifact, sourceId: sourceId),
              ),
            );
          }
          final bytes = snapshot.data;
          if (bytes == null) return const Text('正在准备可视化');
          final document = NoteVisualArtifact.tryPreview(bytes);
          final visual = document?.preview;
          if (visual == null) {
            void open() => unawaited(
              _previewDocumentArtifact(artifact, sourceId: sourceId),
            );
            if (document == null) {
              return TaskFileLink(file: artifact, onOpen: open);
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  document.title,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                Text(document.summary),
                ReplyContentAction(label: '打开交互版本', onPressed: open),
              ],
            );
          }
          return GestureDetector(
            onLongPressStart: (details) => unawaited(
              _photoActions(
                details.globalPosition,
                () => renderChatVisualization(visual),
                '可视化.png',
              ),
            ),
            child: ConversationNoteVisual(
              artifact: visual,
              onPreview: () => unawaited(
                _showImagePreview(
                  artifact,
                  imageGroup ?? [artifact],
                  visual: visual,
                ),
              ),
            ),
          );
        },
      );
    }
    final isImage =
        artifact['media_type']?.toString().startsWith('image/') == true;
    final preview = isImage && taskId.isNotEmpty && artifactId.isNotEmpty
        ? _artifactImageBytes(artifact)
        : null;
    if (isImage) {
      return _assistantImageArtifact(
        artifact,
        preview,
        imageGroup ?? [artifact],
      );
    }

    final mediaType = artifact['media_type']?.toString().toLowerCase() ?? '';
    final revision = _artifactSessionRevision.value;
    final key = ValueKey((
      widget.record.id,
      sourceId,
      taskId,
      artifactId,
      revision,
      artifact['sha256'],
    ));
    Future<Uint8List> load() async {
      if (!mounted || _artifactSessionRevision.value != revision) {
        throw StateError('账号已切换');
      }
      final bytes = await _filePreviews.load(
        taskId,
        artifactId,
        artifact['sha256'],
        () => CapabilityCloudSync.instance.downloadTaskArtifact(
          taskId,
          artifactId,
        ),
      );
      if (!mounted || _artifactSessionRevision.value != revision) {
        throw StateError('账号已切换');
      }
      return bytes;
    }

    void open() =>
        unawaited(_previewDocumentArtifact(artifact, sourceId: sourceId));
    if (mediaType.startsWith('audio/') || mediaType.startsWith('video/')) {
      return TaskArtifactMedia(
        key: key,
        video: mediaType.startsWith('video/'),
        extension: taskFileExtension(artifact),
        load: load,
        download: _artifactDownloadButton(artifact, compact: true),
      );
    }
    if (taskHtmlWork(artifact)) {
      return TaskHtmlThumbnail(
        key: key,
        title: taskFileTitle(artifact),
        load: load,
        onOpen: open,
      );
    }
    final link = TaskFileLink(key: key, file: artifact, onOpen: open);
    if (taskFileExtension(artifact) == 'pptx') {
      final answer = widget.record.nodeById(sourceId);
      final request = answer == null
          ? ''
          : _annotationQuestion(answer)?.text ?? '';
      if (showPresentationCover(artifact, request)) {
        return PresentationCover(key: key, link: link, load: load);
      }
    }
    return link;
  }

  Future<void> _photoActions(
    Offset position,
    Future<Uint8List> Function() load,
    String name,
  ) async {
    final revision = _artifactSessionRevision.value;
    final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
    final action = await showMenu<String>(
      context: context,
      position: RelativeRect.fromRect(
        overlay.globalToLocal(position) & const Size(1, 1),
        Offset.zero & overlay.size,
      ),
      items: [
        if (Platform.isAndroid || Platform.isIOS)
          const PopupMenuItem(value: 'copy', child: Text('复制图片')),
        const PopupMenuItem(value: 'save', child: Text('保存到相册')),
      ],
    );
    bool active() => mounted && _artifactSessionRevision.value == revision;
    if (action == null || !active()) return;
    try {
      final bytes = await load();
      if (!active()) return;
      final copy = action == 'copy';
      final ok = copy
          ? await copyChatImage(bytes)
          : await saveImageToGallery(
              loadImage: () async {
                if (!active()) throw StateError('账号已切换');
                return bytes;
              },
              filename: name.split(RegExp(r'[/\\]')).last,
            );
      if (active())
        AppToast.show(
          context,
          copy ? (ok ? '已复制图片' : '图片复制失败') : (ok ? '已保存到相册' : '请允许访问相册后再试'),
        );
    } on Object {
      if (active()) AppToast.show(context, '图片暂时不可用，请重试');
    }
  }

  Widget _assistantImageArtifact(
    Map<String, Object?> artifact,
    Future<Uint8List>? preview,
    List<Map<String, Object?>> imageGroup,
  ) {
    if (preview == null) return const Text('图片预览不可用');
    return FutureBuilder<Uint8List>(
      future: preview,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('图片预览加载失败'),
              ReplyContentAction(
                onPressed: () => setState(
                  () => _artifactPreviewFutures.remove(
                    _imagePreviewKey(artifact),
                  ),
                ),
                label: '重新加载',
              ),
            ],
          );
        }
        final bytes = snapshot.data;
        if (bytes == null) {
          return Align(
            alignment: Alignment.centerLeft,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: AspectRatio(
                aspectRatio: 3 / 4,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: const Color(0xFFF7F7F8),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: const Color(0xFFE7E8EA)),
                  ),
                ),
              ),
            ),
          );
        }

        final maxWidth = min(
          480.0,
          MediaQuery.sizeOf(context).width - 40,
        ).clamp(1.0, 480.0);
        return Align(
          alignment: Alignment.centerLeft,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: maxWidth),
            child: Semantics(
              button: true,
              label: '预览图片：${artifact['name'] ?? '生成图片'}',
              child: GestureDetector(
                onLongPressStart: (event) => unawaited(
                  _photoActions(
                    event.globalPosition,
                    () async => bytes,
                    artifact['name']?.toString() ?? '图片.png',
                  ),
                ),
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final provider = ResizeImage.resizeIfNeeded(
                      (constraints.maxWidth *
                              MediaQuery.devicePixelRatioOf(context))
                          .ceil(),
                      null,
                      MemoryImage(bytes),
                    );
                    return Material(
                      color: Colors.transparent,
                      child: InkWell(
                        borderRadius: BorderRadius.circular(14),
                        overlayColor: const WidgetStatePropertyAll(
                          Colors.transparent,
                        ),
                        onTap: () => unawaited(
                          _showImagePreview(
                            artifact,
                            imageGroup,
                            thumbnail: Image(
                              image: provider,
                              fit: BoxFit.contain,
                              errorBuilder: (_, _, _) => const Center(
                                child: Text(
                                  '正在打开图片…',
                                  style: TextStyle(color: Colors.white70),
                                ),
                              ),
                            ),
                          ),
                        ),
                        child: OutlinedMedia(
                          radius: 14,
                          child: Image(
                            image: provider,
                            width: constraints.maxWidth,
                            fit: BoxFit.fitWidth,
                            errorBuilder: (context, error, stackTrace) =>
                                const AspectRatio(
                                  aspectRatio: 3 / 4,
                                  child: Center(child: Text('图片格式无法预览')),
                                ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Future<void> _showImagePreview(
    Map<String, Object?> artifact,
    List<Map<String, Object?>> group, {
    NoteVisualArtifact? visual,
    Widget? thumbnail,
  }) async {
    final revision = _artifactSessionRevision.value;
    final images = group.map((item) {
      final taskId = item['task_id']?.toString() ?? '';
      final id = item['id']?.toString() ?? '';
      final key = '$taskId:$id';
      if (isChatVisualization(item)) {
        final parsed = identical(artifact, item) ? visual : null;
        return ChatImageSource(
          id: key,
          name: '${parsed?.title ?? '可视化'}.png',
          preview: parsed == null
              ? null
              : Center(
                  child: AspectRatio(
                    aspectRatio: parsed.aspectRatio,
                    child: ColoredBox(
                      color: Colors.white,
                      child: SvgPicture.string(
                        parsed.previewSvg,
                        fit: BoxFit.contain,
                      ),
                    ),
                  ),
                ),
          loadOriginal: () async {
            if (revision != _artifactSessionRevision.value) {
              throw StateError('账号已切换');
            }
            final data =
                parsed ??
                NoteVisualArtifact.parse(await _artifactImageBytes(item));
            final png = await renderChatVisualization(data);
            if (revision != _artifactSessionRevision.value) {
              throw StateError('账号已切换');
            }
            return png;
          },
        );
      }
      return ChatImageSource(
        id: key,
        name: item['name']?.toString() ?? '生成图片.png',
        preview: identical(item, artifact) ? thumbnail : null,
        loadOriginal: () => _artifactImageBytes(item),
      );
    }).toList();
    await widget.onPreviewImages(images, group.indexOf(artifact));
  }

  String? _missingArtifactNotice(Object error) => switch (error) {
    StateError(message: '任务不存在' || '产物不存在') => '找不到这份文件，可以请 Agent 重新生成。',
    StateError(:final message) when message.contains('文件已过期') =>
      '文件已过期，可以请 Agent 重新生成。',
    _ => null,
  };

  Future<void> _previewDocumentArtifact(
    TaskFile artifact, {
    required String sourceId,
    ChatAnnotation? locate,
  }) async {
    final taskId = artifact['task_id']?.toString().trim() ?? '';
    final artifactId = artifact['id']?.toString().trim() ?? '';
    final key = '$taskId:$artifactId';
    if (taskId.isEmpty || artifactId.isEmpty) {
      setState(() => _artifactPreviewErrors[key] = '缺少原文件信息，可以请 π 重新生成。');
      return;
    }
    if (_openingArtifactKeys.contains(key) ||
        _downloadingArtifactKeys.contains(key)) {
      return;
    }

    final cloud = CapabilityCloudSync.instance;
    final revision = cloud.emailSessionRevision.value;
    final conversation = widget.record.id;
    final fileRef = ConversationFile.resultId(
      conversation,
      sourceId,
      taskId,
      artifactId,
    );
    final hash = artifact['sha256'];
    bool isCurrent() =>
        mounted &&
        revision == cloud.emailSessionRevision.value &&
        conversation == widget.record.id &&
        widget.messages.any(
          (message) =>
              message.id == sourceId &&
              !message.isDeletedMarker &&
              message.outputArtifacts.any(
                (item) =>
                    item['internal'] != true &&
                    item['task_id'] == taskId &&
                    item['id'] == artifactId &&
                    item['sha256'] == hash,
              ),
        );
    if (!isCurrent()) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _artifactPreviewErrors.remove(key);
      _openingArtifactKeys.add(key);
    });
    Widget guard(Widget child) =>
        guardPrivateAnnotationContent(revision, child);
    try {
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => guard(
            TaskFileViewer(
              file: Map.unmodifiable(artifact),
              fileRef: fileRef,
              messageId: sourceId,
              guard: guard,
              isCurrent: isCurrent,
              annotations: widget.annotations,
              locate: locate,
              load: () {
                if (!isCurrent()) throw StateError('原文件不可用');
                if (isChatVisualization(artifact)) {
                  return _artifactImageBytes(artifact);
                }
                return _filePreviews.load(
                  taskId,
                  artifactId,
                  hash,
                  () => cloud.downloadTaskArtifact(taskId, artifactId),
                );
              },
              save: (name, bytes, version) async {
                final receipt = await _artifactReceiptKey(taskId, artifactId);
                if (receipt == null || !isCurrent()) throw StateError('文件不可用');
                final versionKey = sha256
                    .convert(utf8.encode('$receipt:$version'))
                    .toString();
                await saveTaskArtifactToDownloads(
                  key: versionKey,
                  displayName: name,
                  bytes: bytes,
                  expectedSha256: version,
                );
                return true;
              },
              applyComments: (replaced, values) {
                if (!isCurrent()) throw StateError('原文件不可用');
                return widget.onFileAnnotations(replaced, values);
              },
            ),
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _openingArtifactKeys.remove(key));
    }
  }

  Future<void> _downloadArtifact(Map<String, Object?> artifact) async {
    final taskId = artifact['task_id']?.toString().trim() ?? '';
    final artifactId = artifact['id']?.toString().trim() ?? '';
    final key = '$taskId:$artifactId';
    if (taskId.isEmpty || artifactId.isEmpty) {
      setState(() {
        _artifactDownloadErrors[key] = '这份文件缺少下载信息，可以请 Agent 重新生成。';
      });
      return;
    }

    if (_downloadingArtifactKeys.contains(key) ||
        _openingArtifactKeys.contains(key)) {
      return;
    }
    final cloud = CapabilityCloudSync.instance;
    final revision = cloud.emailSessionRevision.value;
    final conversationId = widget.record.id;
    bool isCurrent() =>
        mounted &&
        widget.record.id == conversationId &&
        revision == cloud.emailSessionRevision.value;
    var saving = false;
    setState(() {
      _artifactPreviewErrors.remove(key);
      _artifactDownloadErrors.remove(key);
      _downloadingArtifactKeys.add(key);
    });
    try {
      final receiptKey = await _artifactReceiptKey(taskId, artifactId);
      if (!isCurrent()) return;
      if (receiptKey == null) throw StateError('请先登录后下载文件');
      final alreadySaved = await isTaskArtifactSaved(
        receiptKey,
      ).catchError((Object _) => false);
      if (!isCurrent()) return;
      if (alreadySaved) {
        setState(() => _artifactSavedChecks[key] = Future.value(true));
        return;
      }
      final bytes = await cloud.downloadTaskArtifact(
        taskId,
        artifactId,
        cacheImage:
            artifact['media_type']?.toString().startsWith('image/') == true,
      );
      if (!isCurrent()) return;
      saving = true;
      await saveTaskArtifactToDownloads(
        key: receiptKey,
        displayName: artifact['name']?.toString() ?? '生成文件',
        bytes: bytes,
        expectedSha256: artifact['sha256']?.toString(),
      );
      if (isCurrent()) {
        setState(() => _artifactSavedChecks[key] = Future.value(true));
      }
    } catch (error) {
      if (isCurrent()) {
        setState(() {
          _artifactSavedChecks.remove(key);
          _artifactDownloadErrors[key] = switch (error) {
            MissingPluginException() when saving => '当前版本无法保存文件，请更新后重试。',
            FormatException() when saving => '文件不完整，没能保存。请重试。',
            _ when saving => '没能保存到本地，请重试。',
            StateError(:final message) when message.contains('请先登录') =>
              '请登录后再下载文件。',
            _ => _missingArtifactNotice(error) ?? '这份文件暂时下载不了，请稍后再试。',
          };
        });
      }
    } finally {
      if (mounted) setState(() => _downloadingArtifactKeys.remove(key));
    }
  }

  Widget _emptyStoppedReply(String parentMessageId) {
    final notice =
        widget.record.nodeById(parentMessageId)?.agentReplyNotice ?? '';
    return Padding(
      padding: const EdgeInsets.only(top: 12, bottom: 20),
      child: ReplyStatusHeader(text: notice.isEmpty ? '已暂停' : notice),
    );
  }

  @override
  Widget build(BuildContext context) => Visibility(
    visible: _openingReadingEpoch == null,
    maintainState: true,
    maintainAnimation: true,
    maintainSize: true,
    child: _messageCanvas(context),
  );

  Widget _messageCanvas(BuildContext context) {
    return NotificationListener<ScrollMetricsNotification>(
      onNotification: (notification) {
        if (notification.depth == 0) {
          _scheduleReplyBodyMeasurement();
          widget.onScrollMetricsChanged(notification.metrics);
        }
        return false;
      },
      child: NotificationListener<SizeChangedLayoutNotification>(
        onNotification: (_) {
          _scheduleReplyBodyMeasurement();
          return false;
        },
        child: NotificationListener<ScrollNotification>(
          onNotification: (notification) {
            if (notification.metrics.axis != Axis.vertical) return false;
            if (notification.depth == 0) {
              _onReadingScroll(notification);
              _scheduleReplyBodyMeasurement();
              if (notification is ScrollStartNotification &&
                  notification.dragDetails != null) {
                _annotationNavigationEpoch++;
                _annotationHighlightTimer?.cancel();
                if (_annotationHighlight != null) {
                  setState(() => _annotationHighlight = null);
                }
                _versionAnchorEpoch++;
                _pendingVersionAnchor = null;
              }
              return widget.onScrollNotification(notification);
            }
            return false;
          },
          child: Builder(
            builder: (context) {
              _scheduleReplyBodyMeasurement();
              final showSeparateStream =
                  (widget.isGenerating && widget.continuingReplyId == null) ||
                  _currentClarification(widget.agentClarification.value) !=
                      null;
              final answeredQuestions = {
                for (final row in _messageRows)
                  if (row.text != null) row.message.parentMessageId,
              };
              final latest = widget.messages.lastOrNull;
              final activeQuestionId = widget.isGenerating && latest != null
                  ? latest.isUser
                        ? latest.id
                        : latest.parentMessageId
                  : null;
              String noticeFor(String? questionId) =>
                  questionId == null || questionId == activeQuestionId
                  ? ''
                  : widget.record.nodeById(questionId)?.agentReplyNotice ?? '';
              final itemKeys = <Key>[const ValueKey<String>('ai-disclaimer')];
              for (final row in _messageRows) {
                itemKeys.add(
                  ValueKey<String>(
                    row.text == null
                        ? 'user-branch:${row.message.parentMessageId ?? '__root__'}'
                        : 'assistant:${row.message.id}',
                  ),
                );
              }
              if (showSeparateStream) {
                itemKeys.add(const ValueKey<String>('stream:0'));
              } else if (widget.stoppedEmptyReplyParentId != null) {
                itemKeys.add(
                  ValueKey<String>(
                    'stopped-empty:${widget.stoppedEmptyReplyParentId}',
                  ),
                );
              }
              final childIndexByKey = <Key, int>{
                for (var index = 0; index < itemKeys.length; index++)
                  itemKeys[index]: itemKeys.length - 1 - index,
              };
              return GestureDetector(
                behavior: HitTestBehavior.translucent,
                onTap: () {
                  _clearActiveSelection();
                  if (widget.activeQuestion != null) {
                    widget.onCollapseQuestion();
                  }
                },
                excludeFromSemantics: true,
                // Latest content stays at offset zero; older rows remain lazy.
                child: ChatMessageScrollView(
                  key: _messageViewportKey,
                  controller: widget.scrollController,
                  slivers: [
                    _ConversationMessagePadding(
                      annotationEditorVisible: widget.annotationEditorVisible,
                      sliver: SliverList(
                        delegate: SliverChildBuilderDelegate(
                          (context, reverseIndex) {
                            final index = itemKeys.length - 1 - reverseIndex;
                            if (index == 0) {
                              if (widget.revealInBook != null) {
                                return KeyedSubtree(
                                  key: itemKeys.first,
                                  child:
                                      _messageRows.isEmpty &&
                                          widget.seed != null
                                      ? _assistantText(context, widget.seed!)
                                      : const SizedBox(height: 12),
                                );
                              }
                              return const KeyedSubtree(
                                key: ValueKey<String>('ai-disclaimer'),
                                child: Padding(
                                  padding: EdgeInsets.only(bottom: 24),
                                  child: Center(
                                    child: Text(
                                      '内容由AI生成仅供参考',
                                      textAlign: TextAlign.center,
                                      style: TextStyle(
                                        color: Color(0xFFB0B2B5),
                                        fontSize: 12,
                                        height: 1.2,
                                      ),
                                    ),
                                  ),
                                ),
                              );
                            }
                            final rowIndex = index - 1;
                            if (showSeparateStream &&
                                rowIndex >= _messageRows.length) {
                              final child = ValueListenableBuilder<_AgentStreamPresentation>(
                                valueListenable: widget.agentStreamPresentation,
                                builder: (context, process, _) => ValueListenableBuilder<String>(
                                  valueListenable: widget.streamingReply,
                                  builder: (context, reply, _) =>
                                      ValueListenableBuilder<
                                        _AgentClarification?
                                      >(
                                        valueListenable:
                                            widget.agentClarification,
                                        builder:
                                            (
                                              context,
                                              rawClarification,
                                              _,
                                            ) => ValueListenableBuilder<bool>(
                                              valueListenable: widget
                                                  .imageGenerationInProgress,
                                              builder: (context, imageInProgress, _) {
                                                _scheduleReplyBodyMeasurement();
                                                final clarification =
                                                    _currentClarification(
                                                      rawClarification,
                                                    );
                                                final hasProcess =
                                                    process.hasProcess;
                                                final answers = widget
                                                    .liveQuestionSubmissions;
                                                final liveNotice =
                                                    widget.record
                                                        .nodeById(
                                                          activeQuestionId ??
                                                              '',
                                                        )
                                                        ?.agentReplyNotice ??
                                                    '';
                                                if (reply.isNotEmpty ||
                                                    process.images.isNotEmpty ||
                                                    process.imagePending ||
                                                    answers.isNotEmpty ||
                                                    widget.revealInBook !=
                                                        null ||
                                                    imageInProgress ||
                                                    hasProcess ||
                                                    process.bookSearchId !=
                                                        null ||
                                                    clarification != null) {
                                                  return Column(
                                                    crossAxisAlignment:
                                                        CrossAxisAlignment
                                                            .start,
                                                    mainAxisSize:
                                                        MainAxisSize.min,
                                                    children: [
                                                      if (hasProcess ||
                                                          reply.isNotEmpty ||
                                                          process
                                                              .images
                                                              .isNotEmpty ||
                                                          process
                                                              .imagePending ||
                                                          answers.isNotEmpty ||
                                                          widget.revealInBook !=
                                                              null ||
                                                          clarification !=
                                                              null ||
                                                          process
                                                              .details
                                                              .isNotEmpty)
                                                        _measureLatestReplyBody(
                                                          _assistantBodyWithQuestions(
                                                            context,
                                                            reply,
                                                            answers,
                                                            streaming: true,
                                                            progress: hasProcess
                                                                ? _AgentProcessPanel(
                                                                    presentation:
                                                                        process,
                                                                  )
                                                                : null,
                                                            liveResult:
                                                                clarification,
                                                          ),
                                                        ),
                                                      if (liveNotice.startsWith(
                                                        '追问',
                                                      ))
                                                        AgentReplyNotice(
                                                          liveNotice,
                                                          isError: true,
                                                        ),
                                                      if (process.bookSearchId
                                                          case final id?)
                                                        _bookSearchResults(id),
                                                      if (imageInProgress &&
                                                          process.imageOffset ==
                                                              null &&
                                                          process
                                                              .images
                                                              .isEmpty)
                                                        const Padding(
                                                          padding:
                                                              EdgeInsets.only(
                                                                top: 12,
                                                              ),
                                                          child:
                                                              _ImageGenerationProgress(),
                                                        ),
                                                    ],
                                                  );
                                                }
                                                if (widget.isContinuingReply) {
                                                  return const SizedBox.shrink();
                                                }
                                                return const ReplyStatusHeader(
                                                  text: '我在思考',
                                                  animated: true,
                                                );
                                              },
                                            ),
                                      ),
                                ),
                              );
                              return KeyedSubtree(
                                key: itemKeys[index],
                                // The question already supplies the gap before both live and saved replies.
                                child: KeyedSubtree(
                                  key: _messageAnchorKey(
                                    'stream:$activeQuestionId',
                                  ),
                                  child: child,
                                ),
                              );
                            }
                            if (!widget.isGenerating &&
                                widget.stoppedEmptyReplyParentId != null &&
                                rowIndex == _messageRows.length) {
                              return KeyedSubtree(
                                key: itemKeys[index],
                                child: _emptyStoppedReply(
                                  widget.stoppedEmptyReplyParentId!,
                                ),
                              );
                            }
                            final row = _messageRows[rowIndex];
                            if (row.text == null) {
                              final notice =
                                  (answeredQuestions.contains(row.message.id) ||
                                      widget.stoppedEmptyReplyParentId ==
                                          row.message.id)
                                  ? ''
                                  : noticeFor(row.message.id);
                              final userMessage = row.message.isQuestionAnswer
                                  ? const SizedBox.shrink()
                                  : _userMessage(context, row.message);
                              return KeyedSubtree(
                                key: itemKeys[index],
                                child: KeyedSubtree(
                                  key: _messageAnchorKey(row.message.id),
                                  child: notice.isEmpty
                                      ? userMessage
                                      : Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.stretch,
                                          children: [
                                            userMessage,
                                            AgentReplyNotice(notice),
                                          ],
                                        ),
                                ),
                              );
                            }
                            final segments = row.segments!;
                            final notice = noticeFor(
                              row.message.parentMessageId,
                            );
                            final isContinuing =
                                widget.isGenerating &&
                                widget.continuingReplyId == row.message.id;
                            final isLatestAssistant =
                                !showSeparateStream &&
                                _isLatestAssistantRow(row);
                            final savedAnswers = savedAgentQuestionSubmissions(
                              widget.record,
                              row.message,
                            );
                            final liveAnswers = isContinuing
                                ? widget.liveQuestionSubmissions
                                : const <Map<String, Object?>>[];
                            final createdSkill =
                                CreatedSkillReceipt.fromPayload(
                                  row
                                      .message
                                      .capabilityMetadata?[CreatedSkillReceipt
                                      .field],
                                );
                            final progress = isContinuing
                                ? _liveAgentProcess(
                                    presentation:
                                        widget.agentStreamPresentation,
                                  )
                                : (row.message.parentMessageId !=
                                          widget.record.latestUserMessage?.id &&
                                      !hasReplyOutput(row.message))
                                ? null
                                : savedAgentProcessSummary(
                                    row.message,
                                    notice: row.message.isIncomplete
                                        ? notice
                                        : '',
                                    compressing:
                                        widget.compressingReplyId ==
                                        row.message.id,
                                    compressed:
                                        isLatestAssistant &&
                                        widget.compressedSnapshot != null &&
                                        widget.compressedSnapshot ==
                                            row.message.agentSnapshotId,
                                  );
                            final inlineProgress =
                                isContinuing ||
                                (createdSkill == null &&
                                    hasReplyFollowUp(row.message));
                            final replyBody = isContinuing
                                ? ListenableBuilder(
                                    listenable: Listenable.merge([
                                      widget.streamingReply,
                                      widget.agentStreamPresentation,
                                    ]),
                                    builder: (context, _) {
                                      final addition =
                                          widget.streamingReply.value;
                                      _scheduleReplyBodyMeasurement();
                                      final text =
                                          mergeChatAssistantContinuation(
                                            row.message.text,
                                            addition,
                                          );
                                      return ValueListenableBuilder<
                                        _AgentClarification?
                                      >(
                                        valueListenable:
                                            widget.agentClarification,
                                        builder: (context, clarification, _) =>
                                            _assistantBodyWithQuestions(
                                              context,
                                              visibleChatAssistantText(text),
                                              [...savedAnswers, ...liveAnswers],
                                              answer: row.message,
                                              streaming: true,
                                              progress: progress,
                                              liveResult: _currentClarification(
                                                clarification,
                                              ),
                                              liveTextLength: addition.length,
                                            ),
                                      );
                                    },
                                  )
                                : createdSkill != null
                                ? Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      CreatedSkillReply(
                                        receipt: createdSkill,
                                        onUse: () => widget.onUseCreatedSkill(
                                          createdSkill,
                                        ),
                                      ),
                                      for (final card
                                          in row.message.agentResultCards)
                                        Padding(
                                          padding: const EdgeInsets.only(
                                            top: 8,
                                          ),
                                          child: _resultCardForReply(
                                            card,
                                            answer: row.message,
                                            liveResult: null,
                                            liveWebSources: const [],
                                          ),
                                        ),
                                    ],
                                  )
                                : row.message.outputArtifacts.any(
                                        (item) => item['image_offset'] is int,
                                      ) ||
                                      row.message.agentResultCards.isNotEmpty ||
                                      savedAnswers.isNotEmpty ||
                                      row.message.agentProcessDetails.any(
                                        (r) =>
                                            r['kind'] == 'commentary' ||
                                            r['kind'] == 'follow_up' ||
                                            r['capability_kind'] != null,
                                      )
                                ? _assistantBodyWithQuestions(
                                    context,
                                    row.text!,
                                    savedAnswers,
                                    answer: row.message,
                                    progress: inlineProgress ? progress : null,
                                    streaming: false,
                                  )
                                : Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      for (
                                        var segmentIndex = 0;
                                        segmentIndex < segments.length;
                                        segmentIndex++
                                      )
                                        Padding(
                                          padding: EdgeInsets.only(
                                            bottom:
                                                segmentIndex ==
                                                    segments.length - 1
                                                ? 0
                                                : _homeAssistantMarkdownSegmentSpacing,
                                          ),
                                          child: _assistantText(
                                            context,
                                            segments[segmentIndex],
                                            metadata: row.message,
                                            question: _annotationQuestion(
                                              row.message,
                                            ),
                                          ),
                                        ),
                                    ],
                                  );
                            return KeyedSubtree(
                              key: itemKeys[index],
                              child: KeyedSubtree(
                                key: _messageAnchorKey(row.message.id),
                                child: Padding(
                                  padding: const EdgeInsets.only(bottom: 20),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      if (!inlineProgress && progress != null)
                                        progress,
                                      _messageSelection(
                                        row.message,
                                        'assistant:${row.message.id}:${row.message.text.hashCode}',
                                        isLatestAssistant
                                            ? _measureLatestReplyBody(replyBody)
                                            : replyBody,
                                      ),
                                      if (!isContinuing &&
                                          widget.revealInBook != null &&
                                          row.message.hasA2uiReadingSources)
                                        _readingSources(
                                          context,
                                          row.text!,
                                          row.message,
                                          row.message.readingEvidence,
                                        ),
                                      const UiExtensionSlot(
                                        slot: 'chat.message',
                                      ),
                                      if (isContinuing)
                                        ValueListenableBuilder<
                                          _AgentStreamPresentation
                                        >(
                                          valueListenable:
                                              widget.agentStreamPresentation,
                                          builder: (context, process, _) {
                                            final id =
                                                process.bookSearchId ??
                                                row.message.bookSearchId;
                                            return id == null
                                                ? const SizedBox.shrink()
                                                : _bookSearchResults(id);
                                          },
                                        )
                                      else if (row.message.bookSearchId
                                          case final id?)
                                        _bookSearchResults(id),
                                      if (row.message.capabilityMetadata !=
                                              null &&
                                          createdSkill == null)
                                        Padding(
                                          padding: const EdgeInsets.only(
                                            top: 7,
                                            left: 2,
                                          ),
                                          child: CapabilityInlineTag(
                                            data:
                                                row.message.capabilityMetadata!,
                                            textStyle: const TextStyle(
                                              color: Color(0xFF24272C),
                                              fontSize: 16,
                                            ),
                                            onTap:
                                                row
                                                        .message
                                                        .capabilityMetadata?['type'] ==
                                                    'draft'
                                                ? () {
                                                    final id = row
                                                        .message
                                                        .capabilityMetadata?['draft_id']
                                                        ?.toString();
                                                    if (id != null &&
                                                        id.isNotEmpty) {
                                                      widget.onOpenDraftReview(
                                                        id,
                                                      );
                                                    }
                                                  }
                                                : null,
                                          ),
                                        ),
                                      if (row
                                          .message
                                          .outputArtifacts
                                          .isNotEmpty)
                                        _assistantArtifactCards(row.message),
                                      if (notice.isNotEmpty &&
                                          (!row.message.isIncomplete ||
                                              !row.message.hasAgentProcess))
                                        AgentReplyNotice(notice),
                                      if (!widget.isGenerating &&
                                          isLatestAssistant &&
                                          !row.message.outputArtifacts.any(
                                            _isPhoto,
                                          ) &&
                                          row.message.agentProcessDetails
                                                  .where(
                                                    (e) =>
                                                        e['tool'] ==
                                                        'generate_image',
                                                  )
                                                  .lastOrNull?['status'] ==
                                              'failed')
                                        Wrap(
                                          crossAxisAlignment:
                                              WrapCrossAlignment.center,
                                          children: [
                                            if (notice.isEmpty)
                                              const Text('这张图没能生成。'),
                                            ReplyContentAction(
                                              onPressed: () => widget
                                                  .onRetryPhoto(row.message),
                                              label: '重试这张图',
                                            ),
                                          ],
                                        ),
                                      if (showReplyActions(
                                        row.message,
                                        generating: isContinuing,
                                      ))
                                        _replyActionBar(row.message),
                                    ],
                                  ),
                                ),
                              ),
                            );
                          },
                          childCount: itemKeys.length,
                          findChildIndexCallback: (key) => childIndexByKey[key],
                        ),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  Future<void> _showSentAnnotationReview(
    BuildContext context,
    AiConversationMessage message,
    List<ChatAnnotation> annotations,
  ) async {
    final sessionRevision = CapabilityCloudSync.instance.emailSessionRevision;
    final revision = sessionRevision.value;
    final scope = await _currentDrawingAccountScope();
    if (!context.mounted || sessionRevision.value != revision) return;
    await showChatAnnotationReview(
      context,
      annotations: annotations,
      guardContent: (child) => guardPrivateAnnotationContent(revision, child),
      explanationImages: () =>
          scope == 'local' || sessionRevision.value != revision
          ? const []
          : message.attachments
                .where((item) => item.belongsToExplanationOwner(scope))
                .toList(),
      onLocate: (annotation) => unawaited(_locateAnnotation(annotation)),
    );
  }

  Widget _withReportLink(AiConversationMessage message, Widget content) {
    final link = widget.reportLink;
    if (link == null ||
        widget.messages.where((m) => m.isUser).firstOrNull?.id != message.id) {
      return content;
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [link, content],
    );
  }

  Widget _userMessage(BuildContext context, AiConversationMessage message) {
    final presentation = _presentation(message);
    return Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: Align(
        alignment: Alignment.centerRight,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: max(0, MediaQuery.sizeOf(context).width - 68),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (message.attachments.any(
                (item) => !item.isAnnotationExplanation,
              ))
                HomeChatMessageAttachments(
                  attachments: message.attachments
                      .where((item) => !item.isAnnotationExplanation)
                      .toList(),
                  onPreviewImage: (item) {
                    final images = message.attachments
                        .where((a) => a.isImage && !a.isAnnotationExplanation)
                        .map((a) => ChatImageSource.fromAttachment(a))
                        .toList();
                    unawaited(
                      widget.onPreviewImages(
                        images,
                        images.indexWhere((a) => a.id == item.id),
                      ),
                    );
                  },
                  preparationStates: widget.attachmentPreparationStates,
                  onRetry: widget.onRetryAttachment,
                ),
              if (presentation.annotations.isNotEmpty) ...[
                if (message.attachments.isNotEmpty) const SizedBox(height: 8),
                ChatAnnotationCountChip(
                  count: presentation.annotations.length,
                  onTap: () => unawaited(
                    _showSentAnnotationReview(
                      context,
                      message,
                      presentation.annotations,
                    ),
                  ),
                ),
              ],
              if (presentation.text.isNotEmpty ||
                  presentation.capability != null) ...[
                if (presentation.annotations.isNotEmpty ||
                    message.attachments.isNotEmpty)
                  const SizedBox(height: 8),
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: Theme.of(context).brightness == Brightness.dark
                        ? Theme.of(context).colorScheme.surfaceContainerHighest
                        : const Color(0xFFF7F7F8),
                    borderRadius: BorderRadius.circular(22),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 10,
                    ),
                    child: _withReportLink(
                      message,
                      _messageSelection(
                        message,
                        'user:${message.id}:${message.text.hashCode}',
                        CapabilityMessageText(
                          message: presentation.text,
                          metadata: presentation.capability,
                          textStyle: TextStyle(
                            color:
                                Theme.of(context).brightness == Brightness.dark
                                ? Theme.of(context).colorScheme.onSurface
                                : const Color(0xFF24272C),
                            fontSize: 16,
                            height: 1.5,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
              _questionVersionBar(message),
            ],
          ),
        ),
      ),
    );
  }

  Widget _questionVersionBar(AiConversationMessage message) {
    final versions = widget.record.questionVersionsFor(message);
    if (versions.length < 2) return const SizedBox.shrink();
    final index = versions.indexWhere((item) => item.id == message.id);
    final enabled = !widget.isGenerating && !widget.isPreparingToSend;
    return Align(
      alignment: Alignment.centerRight,
      key: _questionVersionAnchorKeyFor(message),
      child: Padding(
        padding: const EdgeInsets.only(top: 2),
        child: _MessageVersionSwitcher(
          index: index,
          count: versions.length,
          subject: '提问',
          alignVisibleTrailingEdge: true,
          onPrevious: enabled && index > 0
              ? () => unawaited(
                  _selectQuestionVersion(message, versions[index - 1].id),
                )
              : null,
          onNext: enabled && index >= 0 && index < versions.length - 1
              ? () => unawaited(
                  _selectQuestionVersion(message, versions[index + 1].id),
                )
              : null,
        ),
      ),
    );
  }

  Widget _messageSelection(
    AiConversationMessage message,
    String selectionId,
    Widget child,
  ) => _MessageSelectionArea(
    key: ValueKey<String>('selection:$selectionId'),
    message: message,
    editEnabled:
        !widget.isGenerating &&
        !widget.isPreparingToSend &&
        !widget.isSelectingVersion,
    onCopySelectedText: widget.onCopySelectedText,
    onEditMessage: widget.onEditMessage,
    annotationNumbers: {
      for (var i = 0; i < widget.annotations.length; i++)
        widget.annotations[i].id: i + 1,
    },
    annotations: widget.annotations
        .where(
          (a) =>
              a.messageId == message.id &&
              a.sourceHash ==
                  sha256.convert(utf8.encode(message.text)).toString(),
        )
        .toList(),
    onAnnotate: (annotation, anchor) => widget.onAnnotate(
      annotation,
      anchor,
      resolveAnchor: () {
        if (!mounted) return null;
        final root = _messageContentKeys[message.id]?.currentContext
            ?.findRenderObject();
        if (root is! RenderBox || !root.hasSize || !root.attached) return null;
        final boxes = chatTextQuoteBoxes(root, annotation);
        if (boxes.isEmpty) return null;
        return boxes
            .reduce((a, b) => a.expandToInclude(b))
            .shift(root.localToGlobal(Offset.zero));
      },
    ),
    highlight: _annotationHighlight?.messageId == message.id
        ? _annotationHighlight
        : null,
    onSelectionAreaChanged: _handleSelectionAreaStateChanged,
    child: Container(
      key: _messageContentKeys.putIfAbsent(
        message.id,
        () => GlobalKey(debugLabel: 'message-content:${message.id}'),
      ),
      child: message.outputArtifacts.isEmpty
          ? child
          : TaskArtifactLinks(
              files: _distinctTaskArtifacts(message.outputArtifacts),
              onOpen: (file) => unawaited(
                _previewDocumentArtifact(file, sourceId: message.id),
              ),
              child: child,
            ),
    ),
  );

  Widget _assistantText(
    BuildContext context,
    String text, {
    AgentReplyMetadata? metadata,
    AiConversationMessage? question,
  }) => _assistantMarkdown(
    context,
    chatReplyText(
      widget.record,
      question,
      text,
      metadata?.agentProcessDetails ?? const [],
    ),
    isStreaming: false,
    metadata: metadata,
    question: question,
  );

  Widget _measureLatestReplyBody(Widget child) =>
      Container(key: _latestReplyBodyKey, child: child);

  Widget _replyActionBar(AiConversationMessage message) {
    final versions = widget.record.answerVersionsFor(message);
    final versionIndex = versions.indexWhere((item) => item.id == message.id);
    final canRegenerate = widget.record.isLatestVisibleAnswer(message.id);
    final anchorKey = _versionAnchorKeyFor(message);
    return KeyedSubtree(
      key: anchorKey,
      child: Padding(
        padding: const EdgeInsets.only(top: 2),
        child: _ReplyActionBar(
          versionCount: versions.length,
          versionIndex: versionIndex,
          isSelectingVersion: widget.isSelectingVersion,
          canRegenerate: canRegenerate,
          onSelectPrevious: versionIndex > 0
              ? () => unawaited(
                  _selectVersion(message, versions[versionIndex - 1].id),
                )
              : null,
          onSelectNext: versionIndex >= 0 && versionIndex < versions.length - 1
              ? () => unawaited(
                  _selectVersion(message, versions[versionIndex + 1].id),
                )
              : null,
          onCopy: () => unawaited(widget.onCopy(message)),
          onFeedback: (kind) => unawaited(widget.onFeedback(kind)),
          onShare: () => unawaited(widget.onShare(message)),
          onDelete: () => unawaited(widget.onDelete(message)),
          onRegenerate:
              canRegenerate &&
                  !widget.isPreparingToSend &&
                  !widget.isSelectingVersion
              ? () => unawaited(widget.onRegenerate(message.id))
              : null,
        ),
      ),
    );
  }

  Widget _assistantStreamingText(
    BuildContext context,
    String text, {
    AgentReplyMetadata? metadata,
    AiConversationMessage? question,
  }) {
    question ??= _annotationQuestion(null);
    return _assistantMarkdown(
      context,
      streamingMarkdown(
        chatReplyText(
          widget.record,
          question,
          text,
          metadata?.agentProcessDetails ?? const [],
          streaming: true,
        ),
      ),
      isStreaming: true,
      metadata: metadata,
      question: question,
    );
  }

  Future<void> _openAgentUrl(String rawUrl) async {
    final uri = Uri.tryParse(rawUrl.trim());
    if (uri == null ||
        !const {'http', 'https'}.contains(uri.scheme.toLowerCase()) ||
        uri.host.isEmpty) {
      return;
    }
    try {
      if (await launchUrl(uri, mode: LaunchMode.externalApplication)) return;
    } on Exception {
      // The system may have no external handler for this link.
    }
    if (mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('网页暂时无法打开')));
    }
  }

  Widget _bookSearchResults(String id) => Padding(
    padding: const EdgeInsets.only(top: 12),
    child: OnlineBookSearchResults(key: ValueKey(id), searchId: id),
  );

  Uri? _resultWebUri(String url) {
    final uri = Uri.tryParse(url);
    return uri != null &&
            const {'https', 'http'}.contains(uri.scheme) &&
            uri.host.isNotEmpty &&
            uri.userInfo.isEmpty
        ? uri
        : null;
  }

  Widget _resultCardMarkdown(
    BuildContext context,
    String text,
    List<AiChatWebSource> sources,
  ) => FoldReplyLists(
    text: text,
    builder: (body) => GptMarkdown(
      linkKnownRepositories(body, sources),
      style: replyBodyStyle(context),
      styleSheet: Theme.of(context).brightness == Brightness.dark
          ? const GptMarkdownStyleSheet()
          : replyMarkdownStyle,
      tableBuilder: buildReplyTable,
      inlineLinkBuilder: (link) => agentSourceSpan(link, sources, const []),
      inlineSourceTagBuilder: (tag) => agentNumberedSourceSpan(tag, sources),
      onLinkTap: (url, _) {
        if (_resultWebUri(url) != null) unawaited(_openAgentUrl(url));
      },
      onSourceTagTap: (content) {
        final index = int.tryParse(content);
        if (index != null && index > 0 && index <= sources.length) {
          unawaited(_openAgentUrl(sources[index - 1].url));
        }
      },
      animation: GptMarkdownAnimation.none,
      blockAnimation: GptMarkdownBlockAnimation.none,
      useDollarSignsForLatex: false,
    ),
  );

  Widget _assistantMarkdown(
    BuildContext context,
    String text, {
    required bool isStreaming,
    AgentReplyMetadata? metadata,
    AiConversationMessage? question,
    List<AgentMaterialEvidence>? readingSources,
    Map<String, ReadingCompanionEvidence> readingTargets = const {},
  }) {
    final sources = metadata?.agentWebSources ?? const <AiChatWebSource>[];
    final dark = Theme.of(context).brightness == Brightness.dark;
    final materials =
        readingSources ??
        metadata?.materialEvidence ??
        const <AgentMaterialEvidence>[];
    final annotations = question == null
        ? const <ChatAnnotation>[]
        : _presentation(question).annotations;
    text = presentChatAnnotationReply(
      text,
      questionId: question?.id ?? '',
      annotationCount: annotations.length,
      isStreaming: isStreaming,
    );
    text = markAgentActivityMentions(
      linkKnownRepositories(text, sources),
      metadata?.agentProcessDetails ?? const [],
    );
    return Align(
      alignment: Alignment.centerLeft,
      child: Theme(
        data: _assistantMarkdownTheme,
        child: ChatAnnotatedMarkdown(
          markdown: GptMarkdown(
            text,
            tableBuilder: buildReplyTable,
            style: replyBodyStyle(context),
            styleSheet: dark
                ? const GptMarkdownStyleSheet()
                : replyMarkdownStyle,
            inlineLinkBuilder: (link) => agentSourceSpan(
              link,
              sources,
              materials,
              linkedBookId: widget.record.bookId,
              fallback: chatAnnotationLinkSpan,
            ),
            inlinePatterns: [
              ...agentCapabilityPatterns(
                metadata?.agentProcessDetails ?? const [],
              ),
            ],
            textDirection: Directionality.of(context),
            animation: GptMarkdownAnimation.none,
            blockAnimation: GptMarkdownBlockAnimation.none,
            isStreaming: isStreaming,
            onLinkTap: (url, _) {
              final uri = Uri.tryParse(url);
              if (uri?.scheme == 'pi-source') {
                if (readingTargets[url] case final target?) {
                  unawaited(widget.revealInBook!(target));
                  return;
                }
                final source = materials.where((m) => m.url == url).firstOrNull;
                if (source != null)
                  unawaited(
                    openAgentMaterialEvidence(
                      context,
                      source,
                      widget.record,
                      openLibrarySource: widget.openLibrarySource,
                      revealInBook: widget.revealInBook,
                      question: question,
                    ),
                  );
                return;
              }
              if (uri?.scheme == 'xiaoqi-annotation') {
                final index = int.tryParse(uri!.path);
                if (question != null &&
                    uri.queryParameters['question'] == question.id &&
                    index != null &&
                    index > 0 &&
                    index <= annotations.length) {
                  unawaited(_locateAnnotation(annotations[index - 1]));
                }
                return;
              }
              unawaited(_openAgentUrl(url));
            },
            onSourceTagTap: (content) {
              final index = int.tryParse(content);
              if (index != null && index >= 1 && index <= sources.length)
                unawaited(_openAgentUrl(sources[index - 1].url));
            },
            inlineSourceTagBuilder: (tag) =>
                agentNumberedSourceSpan(tag, sources),
            useDollarSignsForLatex: false,
          ),
        ),
      ),
    );
  }
}

class _ChatShareRound {
  const _ChatShareRound({
    required this.messageId,
    required this.question,
    required this.answer,
    required this.sources,
  });

  final String messageId;
  final String question;
  final String answer;
  final List<AiChatWebSource> sources;

  Map<String, Object?> toJson() => {
    'question': question,
    'answer': answer,
    'sources': [
      for (final source in sources) {'title': source.title, 'url': source.url},
    ],
  };
}

class _ChatSharePreview extends StatelessWidget {
  const _ChatSharePreview({required this.rounds});

  final List<_ChatShareRound> rounds;

  @override
  Widget build(BuildContext context) => Container(
    color: const Color(0xFFF5F6F8),
    padding: const EdgeInsets.all(18),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        const Text(
          'π',
          style: TextStyle(
            color: Color(0xFF24272C),
            fontSize: 17,
            fontWeight: FontWeight.w700,
          ),
        ),
        for (final round in rounds) ...[
          const SizedBox(height: 14),
          Align(
            alignment: Alignment.centerRight,
            child: Container(
              constraints: const BoxConstraints(maxWidth: 320),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: const Color(0xFFF7F7F8),
                borderRadius: BorderRadius.circular(22),
              ),
              child: Text(
                round.question,
                style: const TextStyle(fontSize: 15, height: 1.5),
              ),
            ),
          ),
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: Colors.white,
              border: Border.all(color: const Color(0xFFE6E8EC)),
              borderRadius: BorderRadius.circular(18),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                GptMarkdown(
                  round.answer,
                  tableBuilder: buildReplyTable,
                  style: const TextStyle(
                    color: Color(0xFF303134),
                    fontSize: 15,
                    height: 1.55,
                  ),
                  animation: GptMarkdownAnimation.none,
                  blockAnimation: GptMarkdownBlockAnimation.none,
                  useDollarSignsForLatex: false,
                ),
                if (round.sources.isNotEmpty) ...[
                  const SizedBox(height: 14),
                  const Divider(height: 1),
                  const SizedBox(height: 10),
                  Text(
                    '${round.sources.length} 个网页来源',
                    style: const TextStyle(
                      color: Color(0xFF686D75),
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 6),
                  for (var index = 0; index < round.sources.length; index++)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: Text(
                        '[${index + 1}] ${round.sources[index].title} · ${round.sources[index].siteName.isNotEmpty ? round.sources[index].siteName : round.sources[index].url}',
                        style: const TextStyle(
                          color: Color(0xFF3158D8),
                          fontSize: 12,
                          height: 1.4,
                        ),
                      ),
                    ),
                ],
              ],
            ),
          ),
        ],
      ],
    ),
  );
}

List<String> _splitShareAnswer(String answer, int maxCharacters) {
  if (answer.length <= maxCharacters) return [answer];
  final pages = <String>[];
  final current = StringBuffer();
  var currentLength = 0;
  void flush() {
    if (currentLength == 0) return;
    pages.add(current.toString().trim());
    current.clear();
    currentLength = 0;
  }

  for (final paragraph in answer.split('\n')) {
    final line = paragraph.isEmpty ? '\n' : '$paragraph\n';
    final codePoints = line.runes.toList(growable: false);
    if (codePoints.length > maxCharacters) {
      flush();
      for (var start = 0; start < codePoints.length; start += maxCharacters) {
        pages.add(
          String.fromCharCodes(
            codePoints.skip(start).take(maxCharacters),
          ).trim(),
        );
      }
      continue;
    }
    if (currentLength + codePoints.length > maxCharacters) flush();
    current.write(line);
    currentLength += codePoints.length;
  }
  flush();
  return pages.where((page) => page.isNotEmpty).toList(growable: false);
}

class _ChatShareAction extends StatelessWidget {
  const _ChatShareAction({
    required this.icon,
    required this.label,
    required this.enabled,
    required this.onTap,
    this.destructive = false,
  });

  final IconData icon;
  final String label;
  final bool enabled;
  final VoidCallback onTap;
  final bool destructive;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 112,
    height: 48,
    child: OutlinedButton.icon(
      onPressed: enabled ? onTap : null,
      icon: Icon(icon, size: 19),
      label: Text(label),
      style: OutlinedButton.styleFrom(
        foregroundColor: destructive
            ? const Color(0xFFB33A4A)
            : const Color(0xFF30343A),
        side: const BorderSide(color: Color(0xFFDDE0E5)),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        padding: const EdgeInsets.symmetric(horizontal: 10),
      ),
    ),
  );
}

class _ImageGenerationProgress extends StatelessWidget {
  const _ImageGenerationProgress();

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.centerLeft,
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 480),
      child: AspectRatio(
        aspectRatio: 3 / 4,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(14),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: const Color(0xFFFAFAFB),
              border: Border.all(color: const Color(0xFFE3E5E9)),
              borderRadius: BorderRadius.circular(14),
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(13),
              child: const ImageGenerationGlow(),
            ),
          ),
        ),
      ),
    ),
  );
}

class _MessageSelectionArea extends StatefulWidget {
  const _MessageSelectionArea({
    super.key,
    required this.message,
    required this.editEnabled,
    required this.onCopySelectedText,
    required this.onEditMessage,
    required this.annotations,
    this.highlight,
    required this.annotationNumbers,
    required this.onAnnotate,
    required this.onSelectionAreaChanged,
    required this.child,
  });

  final AiConversationMessage message;
  final bool editEnabled;
  final Future<void> Function(String) onCopySelectedText;
  final ValueChanged<AiConversationMessage> onEditMessage;
  final List<ChatAnnotation> annotations;
  final ChatAnnotation? highlight;
  final Map<String, int> annotationNumbers;
  final Future<void> Function(ChatAnnotation, Offset) onAnnotate;
  final void Function(_MessageSelectionAreaState, bool) onSelectionAreaChanged;
  final Widget child;

  @override
  State<_MessageSelectionArea> createState() => _MessageSelectionAreaState();
}

class _MessageSelectionAreaState extends State<_MessageSelectionArea> {
  final _selectionAreaKey = GlobalKey<SelectionAreaState>();
  final _selectionListener = SelectionListenerNotifier();
  String _selectedText = '';
  bool _hasSelection = false;
  ChatAnnotation? _annotationDraft;

  Future<void> _editAnnotation(ChatAnnotation annotation, Offset anchor) async {
    setState(() => _annotationDraft = annotation);
    try {
      await widget.onAnnotate(annotation, anchor);
    } finally {
      if (mounted) setState(() => _annotationDraft = null);
    }
  }

  void _clearSelection() {
    final region = _selectionAreaKey.currentState?.selectableRegion;
    if (region != null) {
      region.hideToolbar();
      region.clearSelection();
      return;
    }
    if (!_hasSelection) return;
    _selectedText = '';
    setState(() => _hasSelection = false);
    widget.onSelectionAreaChanged(this, false);
  }

  @override
  void dispose() {
    widget.onSelectionAreaChanged(this, false);
    _selectionListener.dispose();
    super.dispose();
  }

  Widget _buildContextMenu(BuildContext context, SelectableRegionState region) {
    if (_selectedText.isEmpty) return const SizedBox.shrink();

    final anchors = region.contextMenuAnchors;
    final isUserMessage = widget.message.isUser;
    return TextSelectionToolbar(
      anchorAbove: anchors.primaryAnchor,
      anchorBelow: anchors.secondaryAnchor ?? anchors.primaryAnchor,
      toolbarBuilder: (context, child) => child,
      children: [
        MessageSelectionActionCard(
          primaryLabel: isUserMessage ? '修改' : '注释',
          primaryAsset: isUserMessage
              ? 'assets/images/home_message_edit.svg'
              : 'assets/icons/chat_annotations/comment.svg',
          primaryEnabled: !isUserMessage || widget.editEnabled,
          onPrimaryAction: () {
            if (isUserMessage) {
              region.hideToolbar();
              region.clearSelection();
              widget.onEditMessage(widget.message);
              return;
            }
            final quote = _selectedText;
            final range = _selectionListener.registered
                ? _selectionListener.selection.range
                : null;
            final annotation = ChatAnnotation(
              id: 'text_${DateTime.now().microsecondsSinceEpoch}',
              messageId: widget.message.id,
              quote: quote,
              startOffset: range?.startOffset,
              endOffset: range?.endOffset,
              sourceHash: sha256
                  .convert(utf8.encode(widget.message.text))
                  .toString(),
            );
            region.hideToolbar();
            region.clearSelection();
            unawaited(
              _editAnnotation(
                annotation,
                anchors.secondaryAnchor ?? anchors.primaryAnchor,
              ),
            );
          },
          onCopy: () {
            final selectedText = _selectedText;
            region.hideToolbar();
            region.clearSelection();
            unawaited(widget.onCopySelectedText(selectedText));
          },
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_hasSelection,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop && _hasSelection) _clearSelection();
      },
      child: ChatTextAnnotationLayer(
        annotations: widget.annotations,
        draft: _annotationDraft,
        highlight: widget.highlight,
        annotationNumbers: widget.annotationNumbers,
        onTapAnnotation: (annotation, anchor) =>
            unawaited(_editAnnotation(annotation, anchor)),
        child: SelectionArea(
          key: _selectionAreaKey,
          contextMenuBuilder: _buildContextMenu,
          onSelectionChanged: (content) {
            _selectedText = content?.plainText ?? '';
            final hasSelection = _selectedText.isNotEmpty;
            if (_hasSelection == hasSelection) return;
            setState(() => _hasSelection = hasSelection);
            widget.onSelectionAreaChanged(this, hasSelection);
          },
          child: SelectionListener(
            selectionNotifier: _selectionListener,
            child: widget.child,
          ),
        ),
      ),
    );
  }
}

enum _ReplyFeedbackKind { helpful, improve }

class _ReplyActionBar extends StatelessWidget {
  const _ReplyActionBar({
    required this.versionCount,
    required this.versionIndex,
    required this.isSelectingVersion,
    required this.canRegenerate,
    required this.onSelectPrevious,
    required this.onSelectNext,
    required this.onCopy,
    required this.onFeedback,
    required this.onShare,
    required this.onDelete,
    required this.onRegenerate,
  });

  final int versionCount;
  final int versionIndex;
  final bool isSelectingVersion;
  final bool canRegenerate;
  final VoidCallback? onSelectPrevious;
  final VoidCallback? onSelectNext;
  final VoidCallback onCopy;
  final void Function(_ReplyFeedbackKind) onFeedback;
  final VoidCallback onShare;
  final VoidCallback onDelete;
  final VoidCallback? onRegenerate;

  Widget _button({
    required String asset,
    required String label,
    required double touchSize,
    required double iconSize,
    required VoidCallback? onPressed,
  }) {
    final enabled = onPressed != null;
    final iconColor = enabled
        ? const Color(0xFF73777F)
        : const Color(0xFFC2C6CC);
    final icon = SvgPicture.asset(
      asset,
      width: iconSize,
      height: iconSize,
      excludeFromSemantics: true,
      colorFilter: ColorFilter.mode(iconColor, BlendMode.srcIn),
    );
    return SizedBox(
      width: touchSize,
      height: 48,
      child: Semantics(
        button: true,
        label: label,
        enabled: enabled,
        child: IconButton(
          tooltip: label,
          onPressed: onPressed,
          padding: EdgeInsets.zero,
          constraints: BoxConstraints.tightFor(width: touchSize, height: 48),
          splashRadius: touchSize / 2,
          icon: icon,
        ),
      ),
    );
  }

  Future<void> _showMore(BuildContext anchor) async {
    final tablet = isLearningTablet(anchor);
    final picked = await showPiMenuCard<VoidCallback>(
      anchor,
      alignLeft: true,
      capsule: true,
      width: tablet ? 232 : 208,
      builder: (context) {
        final theme = Theme.of(context);
        final scheme = theme.colorScheme;
        final size = tablet ? 18.0 : 16.0;
        Widget action(
          String asset,
          String label,
          VoidCallback? callback, {
          bool destructive = false,
        }) {
          final color = callback == null
              ? theme.disabledColor
              : destructive
              ? scheme.error
              : scheme.onSurface;
          return Expanded(
            child: IconButton(
              tooltip: label,
              padding: EdgeInsets.zero,
              onPressed: callback == null
                  ? null
                  : () => Navigator.of(context).pop<VoidCallback>(callback),
              icon: SvgPicture.asset(
                'assets/images/$asset.svg',
                width: size,
                height: size,
                excludeFromSemantics: true,
                colorFilter: ColorFilter.mode(color, BlendMode.srcIn),
              ),
            ),
          );
        }

        return SizedBox(
          height: tablet ? 52 : 48,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              action(
                'home_reply_feedback_helpful',
                '赞',
                () => onFeedback(_ReplyFeedbackKind.helpful),
              ),
              action(
                'home_reply_feedback_improve',
                '踩',
                () => onFeedback(_ReplyFeedbackKind.improve),
              ),
              action('home_message_share', '分享', onShare),
              Center(
                child: Container(
                  width: 1,
                  height: tablet ? 20 : 18,
                  color: scheme.onSurface.withValues(alpha: .14),
                ),
              ),
              action(
                'home_reply_delete',
                '删除',
                isSelectingVersion ? null : onDelete,
                destructive: true,
              ),
            ],
          ),
        );
      },
    );
    if (anchor.mounted) picked?.call();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final phone = !isLearningTablet(context);
      final touchSize = phone ? 42.0 : 48.0;
      final iconSize = phone ? 16.0 : 18.0;
      // Align the glyph edges, not the outer bounds of the tap targets.
      final inset = (touchSize - iconSize) / 2;
      final actions = <Widget>[
        if (versionCount > 1)
          _MessageVersionSwitcher(
            index: versionIndex,
            count: versionCount,
            subject: '回复',
            onPrevious: onSelectPrevious,
            onNext: onSelectNext,
          ),
        _button(
          asset: 'assets/images/home_reply_copy.svg',
          label: '复制',
          touchSize: touchSize,
          iconSize: iconSize,
          onPressed: onCopy,
        ),
        SizedBox(
          width: touchSize,
          height: 48,
          child: Builder(
            builder: (anchor) => IconButton(
              tooltip: '更多回复操作',
              style: PiPressTheme.buttonStyle(null, 0),
              padding: EdgeInsets.zero,
              onPressed: () => _showMore(anchor),
              icon: LearningGlyph(
                Mark.more,
                size: iconSize,
                color: const Color(0xFF73777F),
              ),
            ),
          ),
        ),
      ];
      return SizedBox(
        height: 48,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned(
              left: -inset,
              right: touchSize + 8 - inset,
              top: 0,
              bottom: 0,
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(mainAxisSize: MainAxisSize.min, children: actions),
              ),
            ),
            Positioned(
              right: -inset,
              top: 0,
              bottom: 0,
              child: _button(
                asset: 'assets/images/home_reply_regenerate.svg',
                label: canRegenerate ? '重新生成回复' : '仅最新回复可重新生成',
                touchSize: touchSize,
                iconSize: iconSize,
                onPressed: onRegenerate,
              ),
            ),
          ],
        ),
      );
    },
  );
}

/// Visible spacing is independent of the two non-overlapping touch targets.
class _MessageVersionSwitcher extends StatelessWidget {
  const _MessageVersionSwitcher({
    required this.index,
    required this.count,
    required this.subject,
    this.alignVisibleTrailingEdge = false,
    this.onPrevious,
    this.onNext,
  });

  final int index;
  final int count;
  final String subject;
  final bool alignVisibleTrailingEdge;
  final VoidCallback? onPrevious;
  final VoidCallback? onNext;

  @override
  Widget build(BuildContext context) {
    final compact = !isLearningTablet(context);
    final scale = MediaQuery.textScalerOf(context).scale(16) / 16;
    final digits = count.toString().length;
    final numberWidth = (36 + (digits - 1) * 20) * scale;
    final arrowWidth = compact ? 42.0 : 48.0;
    final side = compact ? 24.0 : 30.0;
    final shift = alignVisibleTrailingEdge
        ? (arrowWidth - (compact ? 8 : 10)) / 2
        : 0.0;
    final width = numberWidth + 2 * side;
    Widget arrow(bool previous, VoidCallback? onPressed) => SizedBox(
      width: arrowWidth,
      height: 48,
      child: IconButton(
        alignment: alignVisibleTrailingEdge
            ? Alignment.centerRight
            : Alignment.center,
        tooltip: previous ? '上一个$subject版本' : '下一个$subject版本',
        onPressed: onPressed,
        style: IconButton.styleFrom(
          splashFactory: NoSplash.splashFactory,
          overlayColor: Colors.transparent,
        ),
        padding: previous
            ? const EdgeInsets.only(right: 4)
            : const EdgeInsets.only(left: 4),
        icon: SvgPicture.asset(
          previous
              ? 'assets/images/home_version_previous.svg'
              : 'assets/images/home_version_next.svg',
          width: compact ? 8 : 10,
          height: compact ? 16 : 20,
          excludeFromSemantics: true,
          colorFilter: ColorFilter.mode(
            onPressed == null
                ? const Color(0xFFC6C9CE)
                : const Color(0xFF73777F),
            BlendMode.srcIn,
          ),
        ),
      ),
    );
    return SizedBox(
      width: width,
      height: 48,
      child: Stack(
        children: [
          Positioned(left: 0, top: 0, child: arrow(true, onPrevious)),
          Positioned(right: 0, top: 0, child: arrow(false, onNext)),
          Positioned(
            left: side + shift,
            top: 0,
            width: numberWidth,
            height: 48,
            child: IgnorePointer(
              child: Center(
                child: Semantics(
                  label: '$subject版本，第${index + 1}个，共$count个',
                  child: ExcludeSemantics(
                    child: Text(
                      '${index + 1} / $count',
                      maxLines: 1,
                      style: TextStyle(
                        fontSize: compact ? 13 : 16,
                        color: const Color(0xFF73777F),
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ConversationMessageRow {
  const _ConversationMessageRow({
    required this.message,
    this.text,
    this.segments,
  });

  final AiConversationMessage message;
  final String? text;
  final List<String>? segments;
}

class _PendingVersionAnchor {
  const _PendingVersionAnchor(this.key, this.top, this.epoch);

  final GlobalKey key;
  final double top;
  final int epoch;
}

/// Splits only at independent top-level Markdown boundaries. Constructs whose
/// meaning can span blocks or whose continuation rules need a full parser stay
/// in one GptMarkdown widget.
List<String>? _splitAssistantMarkdown(String text) {
  if (text.length < 1800 ||
      RegExp(r'^\s{0,3}(?:`{3,}|~{3,})', multiLine: true).hasMatch(text) ||
      RegExp(r'^\s{4,}\S', multiLine: true).hasMatch(text) ||
      RegExp(r'^\s{0,3}<', multiLine: true).hasMatch(text) ||
      RegExp(r'^\s{0,3}\[[^\]]+\]:', multiLine: true).hasMatch(text)) {
    return null;
  }

  final lines = text.replaceAll('\r\n', '\n').split('\n');
  final segments = <String>[];
  var current = <String>[];
  var containsList = false;
  var containsQuote = false;

  void finishSegment() {
    if (current.isEmpty) return;
    segments.add(current.join('\n'));
    current = [];
    containsList = false;
    containsQuote = false;
  }

  final listMarker = RegExp(r'^\s*(?:[-+*]|\d{1,9}[.)])\s+');
  final quoteMarker = RegExp(r'^\s{0,3}>');
  for (var index = 0; index < lines.length; index++) {
    final line = lines[index];
    if (line.trim().isEmpty) {
      var nextIndex = index + 1;
      while (nextIndex < lines.length && lines[nextIndex].trim().isEmpty) {
        nextIndex++;
      }
      final nextLine = nextIndex < lines.length ? lines[nextIndex] : '';
      final continuesList =
          containsList &&
          (listMarker.hasMatch(nextLine) ||
              nextLine.startsWith(' ') ||
              nextLine.startsWith('\t'));
      final continuesQuote = containsQuote && quoteMarker.hasMatch(nextLine);
      if (continuesList || continuesQuote) {
        current.add(line);
      } else {
        finishSegment();
      }
      continue;
    }
    current.add(line);
    containsList = containsList || listMarker.hasMatch(line);
    containsQuote = containsQuote || quoteMarker.hasMatch(line);
  }
  finishSegment();

  if (segments.length < 2 || segments.length > 1000) return null;
  return segments;
}

class _EmptyIconButton extends StatelessWidget {
  const _EmptyIconButton({
    required this.label,
    required this.asset,
    this.onTap,
  });

  final String label;
  final String asset;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: label,
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: SizedBox(
          width: _homeComposerTapTargetSize,
          height: _homeComposerTapTargetSize,
          child: Center(
            child: _ComposerGlassControl(
              child: SvgPicture.asset(
                asset,
                width: 27,
                height: 27,
                fit: BoxFit.contain,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ComposerGlassBackdrop extends StatelessWidget {
  const _ComposerGlassBackdrop({
    required this.expanded,
    required this.borderRadius,
    required this.child,
  });

  final bool expanded;
  final BorderRadius borderRadius;
  final Widget child;

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: borderRadius,
    child: BackdropFilter(
      enabled: !expanded,
      filter: ImageFilter.blur(sigmaX: 7, sigmaY: 7),
      child: child,
    ),
  );
}

class _ComposerGlassControl extends StatelessWidget {
  const _ComposerGlassControl({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final scale = isLearningTablet(context) ? 1.0 : .9;
    return Container(
      width: 36 * scale,
      height: 36 * scale,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: const Color(0xA6F5F5F6),
        borderRadius: BorderRadius.circular(11 * scale),
      ),
      child: scale == 1 ? child : Transform.scale(scale: scale, child: child),
    );
  }
}
