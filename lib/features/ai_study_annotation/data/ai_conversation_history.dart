import 'package:shared_preferences/shared_preferences.dart' as platform;
import 'dart:async';
import 'dart:convert';

import '../../../services/account_preferences.dart';
import '../../../services/account_storage.dart';
import '../../capabilities/data/capability_models.dart';

import '../domain/ai_web_source.dart';
import '../domain/ai_chat_web_source.dart';
import '../domain/ai_chat_process.dart';
import '../domain/inline_question.dart';
import '../../../models/home_chat_attachment.dart';
import '../../../models/chat_annotation.dart';
import '../../../models/reading_companion_evidence.dart';
import '../../../models/agent_material_evidence.dart';
import '../../../models/agent_result_card.dart';
import '../../../services/companion_annotation_store.dart';
import '../../../services/reading_book_preparation.dart';

int _generatedMessageSequence = 0;
const String _rootMessageKey = '__conversation_root__';

String _newMessageId() =>
    'message-${DateTime.now().microsecondsSinceEpoch}-${_generatedMessageSequence++}';

/// A message node in a locally stored conversation tree.
class AiConversationMessage implements AgentReplyMetadata {
  AiConversationMessage({
    required this.text,
    required this.isUser,
    this.isQuestionAnswer = false,
    required this.createdAt,
    String? id,
    this.parentMessageId,
    this.workId,
    this.problemAttemptStageId,
    this.workReferenceQuestionId,
    this.pageLabel = '',
    this.attachments = const [],
    this.isDeletedMarker = false,
    this.isIncomplete = false,
    this.capabilityMetadata,
    this.displayText,
    this.readingPassage,
    List<ChatAnnotation> annotations = const [],
    this.capabilityTagOrigin,
    this.capabilityScopeOperation = 'inherit',
    this.outputArtifacts = const [],
    this.agentTaskId,
    this.agentTaskPending = false,
    this.agentReplyNotice = '',
    this.agentSessionId,
    this.agentSnapshotId,
    this.agentProcessSummary,
    this.agentProcessDetails = const [],
    this.agentProcessDurationMs,
    this.agentProcessStatus,
    this.agentProcessExpanded = false,
    this.agentWebSources = const [],
    this.readingEvidence = const [],
    this.agentResultCards = const [],
    this.materialEvidence = const [],
    this.bookSearchId,
    Map<String, Object?>? agentClarification,
  }) : id = id ?? _newMessageId(),
       annotations = List<ChatAnnotation>.unmodifiable(annotations),
       agentClarification = agentClarification == null
           ? null
           : Map<String, Object?>.unmodifiable(agentClarification);

  final String id;
  final String? parentMessageId;
  final String? workId;
  final String? problemAttemptStageId;
  final String? workReferenceQuestionId;
  final String text;
  final bool isUser;
  /// Panel submissions can contain model-authored labels. Keep this distinction
  /// through history reads, edits and retries so labels never grant permission.
  final bool isQuestionAnswer;
  final String pageLabel;
  final DateTime createdAt;
  final List<HomeChatAttachment> attachments;
  final bool isDeletedMarker;
  final bool isIncomplete;
  final Map<String, Object?>? capabilityMetadata;

  /// Local presentation only. [text] remains the runtime/model input.
  final String? displayText;
  final String? readingPassage;
  final List<ChatAnnotation> annotations;

  /// null identifies older records; never sent as capability metadata.
  final String? capabilityTagOrigin;
  final String capabilityScopeOperation;

  /// An explicit selection asks what to do next. An inherited workflow,
  /// attachment or quote must never be mistaken for an empty tag submission.
  bool get isSelectionOnly =>
      isUser &&
      !isQuestionAnswer &&
      capabilityTagOrigin == 'explicit' &&
      capabilityMetadata != null &&
      text.trim().isEmpty &&
      (displayText ?? '').trim().isEmpty &&
      (readingPassage ?? '').trim().isEmpty &&
      annotations.isEmpty &&
      attachments.isEmpty;

  // Older composers saved an explicit built-in skill alongside "clear".
  // An inherited workflow can carry the same metadata without a submitted tag.
  String get effectiveCapabilityScopeOperation {
    final selected = capabilityMetadata;
    final explicit =
        capabilityTagOrigin == 'explicit' ||
        (capabilityTagOrigin == null &&
            selected?['composer_text_offset'] is int);
    if (isUser &&
        capabilityScopeOperation == 'clear' &&
        explicit &&
        (selected?['type'] == 'builtin_skill' ||
            isBuiltinSkillCreator(selected))) {
      return 'replace';
    }
    return capabilityScopeOperation;
  }

  final List<Map<String, Object?>> outputArtifacts;
  final String? agentTaskId;
  final bool agentTaskPending;

  /// User-facing status for this question, stored separately from model text.
  final String agentReplyNotice;
  final String? agentSessionId;
  final String? agentSnapshotId;
  final String? agentProcessSummary;
  final List<Map<String, Object?>> agentProcessDetails;
  final int? agentProcessDurationMs;
  final String? agentProcessStatus;
  final bool agentProcessExpanded;
  final List<AiChatWebSource> agentWebSources;
  final List<ReadingCompanionEvidence> readingEvidence;
  final List<AgentResultCardData> agentResultCards;
  final List<AgentMaterialEvidence> materialEvidence;
  final String? bookSearchId;
  final Map<String, Object?>? agentClarification;

  bool get hasAgentProcess =>
      agentProcessDetails.isNotEmpty ||
      agentProcessSummary?.trim().isNotEmpty == true ||
      agentProcessStatus != null;

  bool get hasAssistantContent =>
      text.trim().isNotEmpty ||
      hasAgentProcess ||
      bookSearchId != null ||
      agentResultCards.isNotEmpty ||
      outputArtifacts.isNotEmpty ||
      hasA2uiReadingSources;

  bool get hasA2uiReadingSources =>
      readingEvidence.any((source) => source.showsAsA2ui);

  AiConversationMessage copyWith({
    String? id,
    String? parentMessageId,
    String? workId,
    String? problemAttemptStageId,
    String? workReferenceQuestionId,
    bool clearParentMessageId = false,
    String? text,
    bool? isUser,
    String? pageLabel,
    DateTime? createdAt,
    List<HomeChatAttachment>? attachments,
    bool? isDeletedMarker,
    bool? isIncomplete,
    Map<String, Object?>? capabilityMetadata,
    String? displayText,
    String? readingPassage,
    List<ChatAnnotation>? annotations,
    String? capabilityTagOrigin,
    bool clearCapabilityMetadata = false,
    String? capabilityScopeOperation,
    List<Map<String, Object?>>? outputArtifacts,
    String? agentTaskId,
    bool clearAgentTaskId = false,
    bool? agentTaskPending,
    String? agentReplyNotice,
    String? agentSessionId,
    bool clearAgentSessionId = false,
    String? agentSnapshotId,
    bool clearAgentSnapshotId = false,
    String? agentProcessSummary,
    bool clearAgentProcessSummary = false,
    List<Map<String, Object?>>? agentProcessDetails,
    int? agentProcessDurationMs,
    String? agentProcessStatus,
    bool? agentProcessExpanded,
    List<AiChatWebSource>? agentWebSources,
    List<ReadingCompanionEvidence>? readingEvidence,
    List<AgentResultCardData>? agentResultCards,
    List<AgentMaterialEvidence>? materialEvidence,
    String? bookSearchId,
    Map<String, Object?>? agentClarification,
    bool clearAgentClarification = false,
  }) => AiConversationMessage(
    id: id ?? this.id,
    parentMessageId: clearParentMessageId
        ? null
        : parentMessageId ?? this.parentMessageId,
    workId: workId ?? this.workId,
    problemAttemptStageId: problemAttemptStageId ?? this.problemAttemptStageId,
    workReferenceQuestionId:
        workReferenceQuestionId ?? this.workReferenceQuestionId,
    text: text ?? this.text,
    displayText: displayText ?? this.displayText,
    readingPassage: readingPassage ?? this.readingPassage,
    annotations: annotations ?? this.annotations,
    capabilityTagOrigin: capabilityTagOrigin ?? this.capabilityTagOrigin,
    isUser: isUser ?? this.isUser,
    isQuestionAnswer: isQuestionAnswer,
    pageLabel: pageLabel ?? this.pageLabel,
    createdAt: createdAt ?? this.createdAt,
    attachments: attachments ?? this.attachments,
    isDeletedMarker: isDeletedMarker ?? this.isDeletedMarker,
    isIncomplete: isIncomplete ?? this.isIncomplete,
    capabilityMetadata: clearCapabilityMetadata
        ? null
        : capabilityMetadata ?? this.capabilityMetadata,
    capabilityScopeOperation:
        capabilityScopeOperation ?? this.capabilityScopeOperation,
    outputArtifacts: outputArtifacts ?? this.outputArtifacts,
    agentTaskId: clearAgentTaskId ? null : agentTaskId ?? this.agentTaskId,
    agentTaskPending: agentTaskPending ?? this.agentTaskPending,
    agentReplyNotice: agentReplyNotice ?? this.agentReplyNotice,
    agentSessionId: clearAgentSessionId
        ? null
        : agentSessionId ?? this.agentSessionId,
    agentSnapshotId: clearAgentSnapshotId
        ? null
        : agentSnapshotId ?? this.agentSnapshotId,
    agentProcessSummary: clearAgentProcessSummary
        ? null
        : agentProcessSummary ?? this.agentProcessSummary,
    agentProcessDetails: agentProcessDetails ?? this.agentProcessDetails,
    agentProcessDurationMs:
        agentProcessDurationMs ?? this.agentProcessDurationMs,
    agentProcessStatus: agentProcessStatus ?? this.agentProcessStatus,
    agentProcessExpanded: agentProcessExpanded ?? this.agentProcessExpanded,
    agentWebSources: agentWebSources ?? this.agentWebSources,
    readingEvidence: readingEvidence ?? this.readingEvidence,
    agentResultCards: agentResultCards ?? this.agentResultCards,
    materialEvidence: materialEvidence ?? this.materialEvidence,
    bookSearchId: bookSearchId ?? this.bookSearchId,
    agentClarification: clearAgentClarification
        ? null
        : agentClarification ?? this.agentClarification,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'parent_message_id': parentMessageId,
    if (workId != null) 'work_id': workId,
    if (problemAttemptStageId != null)
      'problem_attempt_stage_id': problemAttemptStageId,
    if (workReferenceQuestionId != null)
      'work_reference_question_id': workReferenceQuestionId,
    'text': text,
    if (displayText != null) 'display_text': displayText,
    if (readingPassage != null) 'reading_passage': readingPassage,
    if (annotations.isNotEmpty)
      'annotations': annotations.map((a) => a.toJson()).toList(),
    if (capabilityTagOrigin != null)
      'capability_tag_origin': capabilityTagOrigin,
    'is_user': isUser,
    if (isQuestionAnswer) 'is_question_answer': true,
    'page_label': pageLabel,
    'created_at': createdAt.toIso8601String(),
    'attachments': attachments
        .map(
          (item) =>
              Map<String, Object?>.from(item.toJson())
                ..remove('extracted_text'),
        )
        .toList(),
    'is_deleted_marker': isDeletedMarker,
    'is_incomplete': isIncomplete,
    if (capabilityMetadata != null) 'capability_metadata': capabilityMetadata,
    'capability_scope_operation': capabilityScopeOperation,
    if (outputArtifacts.isNotEmpty) 'output_artifacts': outputArtifacts,
    if (agentTaskId != null) 'agent_task_id': agentTaskId,
    if (agentTaskPending) 'agent_task_pending': true,
    if (agentReplyNotice.isNotEmpty) 'agent_reply_notice': agentReplyNotice,
    if (agentSessionId != null) 'agent_session_id': agentSessionId,
    if (agentSnapshotId != null) 'agent_snapshot_id': agentSnapshotId,
    if (agentProcessSummary != null)
      'agent_process_summary': agentProcessSummary,
    if (agentProcessDetails.isNotEmpty)
      'agent_process_details': settleChatProcessDetails(
        agentProcessDetails,
        status: agentProcessStatus ?? (isIncomplete ? 'stopped' : 'completed'),
      ),
    if (agentProcessDurationMs != null)
      'agent_process_duration_ms': agentProcessDurationMs,
    if (agentProcessStatus != null) 'agent_process_status': agentProcessStatus,
    if (agentProcessExpanded) 'agent_process_expanded': true,
    if (agentWebSources.isNotEmpty)
      'agent_web_sources': agentWebSources
          .map((source) => source.toJson())
          .toList(),
    if (materialEvidence.isNotEmpty)
      'material_evidence': materialEvidence
          .map((entry) => entry.toJson())
          .toList(),
    if (readingEvidence.isNotEmpty)
      'reading_evidence': readingEvidence
          .map((entry) => entry.toJson())
          .toList(),
    if (agentResultCards.isNotEmpty)
      'agent_result_cards': agentResultCards
          .map((entry) => entry.toJson())
          .toList(),
    if (bookSearchId != null) 'book_search_id': bookSearchId,
    if (agentClarification != null) 'agent_clarification': agentClarification,
  };

  factory AiConversationMessage.fromJson(Object? raw) {
    if (raw is! Map) {
      return AiConversationMessage(
        text: '',
        isUser: true,
        createdAt: DateTime.fromMillisecondsSinceEpoch(0),
      );
    }
    final createdAt = DateTime.tryParse(raw['created_at']?.toString() ?? '');
    return AiConversationMessage(
      id: raw['id']?.toString(),
      parentMessageId: raw['parent_message_id']?.toString(),
      workId: raw['work_id']?.toString(),
      problemAttemptStageId: raw['problem_attempt_stage_id']?.toString(),
      workReferenceQuestionId: raw['work_reference_question_id']?.toString(),
      text: raw['text']?.toString() ?? '',
      displayText: raw['display_text'] as String?,
      readingPassage: raw['reading_passage'] as String?,
      annotations: raw['annotations'] is List
          ? (raw['annotations'] as List)
                .whereType<Map>()
                .where((a) => a['id'] is String)
                .map(ChatAnnotation.fromJson)
                .toList()
          : const [],
      capabilityTagOrigin: raw['capability_tag_origin'] as String?,
      isUser: raw['is_user'] != false,
      isQuestionAnswer: raw['is_question_answer'] == true,
      pageLabel: raw['page_label']?.toString() ?? '',
      createdAt: createdAt ?? DateTime.fromMillisecondsSinceEpoch(0),
      attachments: raw['attachments'] is List
          ? (raw['attachments'] as List)
                .map(HomeChatAttachment.fromJson)
                .toList(growable: false)
          : const [],
      isDeletedMarker: raw['is_deleted_marker'] == true,
      isIncomplete: raw['is_incomplete'] == true,
      capabilityMetadata: raw['capability_metadata'] is Map
          ? Map<String, Object?>.from(raw['capability_metadata'] as Map)
          : null,
      capabilityScopeOperation:
          raw['capability_scope_operation']?.toString() ?? 'inherit',
      outputArtifacts: raw['output_artifacts'] is List
          ? (raw['output_artifacts'] as List)
                .whereType<Map>()
                .map((item) => Map<String, Object?>.from(item))
                .toList(growable: false)
          : const [],
      agentTaskId: raw['agent_task_id']?.toString(),
      agentTaskPending: raw['agent_task_pending'] == true,
      agentReplyNotice: raw['agent_reply_notice']?.toString() ?? '',
      agentSessionId: raw['agent_session_id']?.toString(),
      agentSnapshotId: raw['agent_snapshot_id']?.toString(),
      agentProcessSummary: raw['agent_process_summary']?.toString(),
      agentProcessDetails: settleChatProcessDetails(
        raw['agent_process_details'] is List
            ? (raw['agent_process_details'] as List)
                  .whereType<Map>()
                  .map((item) => Map<String, Object?>.from(item))
                  .toList(growable: false)
            : const [],
        status:
            raw['agent_process_status']?.toString() ??
            (raw['is_incomplete'] == true ? 'stopped' : 'completed'),
      ),
      agentProcessDurationMs: raw['agent_process_duration_ms'] is num
          ? (raw['agent_process_duration_ms'] as num).toInt()
          : null,
      agentProcessStatus: raw['agent_process_status']?.toString(),
      agentProcessExpanded: raw['agent_process_expanded'] == true,
      agentWebSources: raw['agent_web_sources'] is List
          ? (raw['agent_web_sources'] as List)
                .map(AiChatWebSource.fromJson)
                .toList(growable: false)
          : const [],
      readingEvidence: ReadingCompanionEvidence.fromPayload(
        raw['reading_evidence'],
      ),
      agentResultCards: AgentResultCardData.fromPayload(
        raw['agent_result_cards'],
      ),
      materialEvidence: AgentMaterialEvidence.fromPayload(
        raw['material_evidence'],
      ),
      bookSearchId: raw['book_search_id'] is String
          ? raw['book_search_id'] as String
          : null,
      agentClarification: raw['agent_clarification'] is Map
          ? Map<String, Object?>.from(raw['agent_clarification'] as Map)
          : null,
    );
  }
}

class AiConversationDeletePreview {
  const AiConversationDeletePreview({
    required this.deletesQuestion,
    required this.answerVersionCount,
    required this.followUpQuestionCount,
    required this.followUpReplyCount,
  });

  final bool deletesQuestion;
  final int answerVersionCount;
  final int followUpQuestionCount;
  final int followUpReplyCount;
}

/// A conversation visible in the history drawer.
class AiConversationRecord {
  /// Patch only the matching turn. The user node carries live presentation
  /// until the reply is saved. Later edits also update that exact reply.
  AiConversationRecord withInlineQuestion(InlineQuestion group) {
    var changed = false;
    final updated = nodes
        .map((node) {
          if (node.isDeletedMarker) return node;
          final state = node.agentClarification;
          if (node.isUser) {
            if (node.id != group.parentId ||
                (node.agentTaskId ?? state?['task_id']) != group.taskId) {
              return node;
            }
          } else if (node.parentMessageId != group.parentId) {
            return node;
          }
          final previous = state?['submissions'];
          final items =
              previous is List &&
                  (!node.isUser || state?['task_id'] == group.taskId)
              ? previous.whereType<Map>().toList()
              : <Map>[];
          final i = items.indexWhere(
            (entry) =>
                entry['task_id'] == group.taskId &&
                entry['inline_id'] == group.id,
          );
          if (!node.isUser && node.agentTaskId != group.taskId && i == -1) {
            return node;
          }
          if (i == -1) {
            items.add(group.toJson());
          } else {
            items[i] = group.toJson();
          }
          changed = true;
          return node.copyWith(
            agentClarification: {
              if (!node.isUser || state?['task_id'] == group.taskId) ...?state,
              if (node.isUser) 'task_id': group.taskId,
              'submissions': items,
            },
          );
        })
        .toList(growable: false);
    return changed ? copyWith(nodes: updated) : this;
  }

  AiConversationRecord({
    required this.id,
    required this.title,
    required List<AiConversationMessage> messages,
    required this.createdAt,
    required this.updatedAt,
    List<AiConversationMessage>? nodes,
    Map<String, String>? selectedChildren,
    this.bookId,
    this.bookName = '',
    this.learningTaskId,
    bool? readingCompanion,
    this.usesDedicatedCompanion = false,
    this.companionSourceId,
    this.companionPassageOrigin,
    this.companionOpenedAt,
    this.pageLabel = '',
    this.isPinned = false,
    this.webSources = const [],
    this.modelId,
    this.reasoningLevel,
    this.titleRevision = -1,
  }) : isReadingCompanion =
           readingCompanion ??
           (nodes ?? messages).any(
             (message) =>
                 message.isUser &&
                 (message.readingPassage?.isNotEmpty ?? false),
           ),
       nodes = nodes == null
           ? List<AiConversationMessage>.unmodifiable(
               _linearizeMessages(messages),
             )
           : List<AiConversationMessage>.unmodifiable(nodes),
       selectedChildren = Map<String, String>.unmodifiable(
         selectedChildren ??
             _initialSelections(nodes ?? _linearizeMessages(messages)),
       );

  final String id;
  final String title;
  final List<AiConversationMessage> nodes;
  final Map<String, String> selectedChildren;
  final DateTime createdAt;
  final DateTime updatedAt;
  final int? bookId;
  final String bookName;
  final int? learningTaskId;
  final bool isReadingCompanion;
  final bool usesDedicatedCompanion;
  final int? companionSourceId;
  final CompanionAnnotationSelection? companionPassageOrigin;

  /// Last opened from companion history. Stored independently of the chat tree.
  final DateTime? companionOpenedAt;

  late final bool hasCompanionQuestion =
      isReadingCompanion &&
      nodes.any((message) => message.isUser && !message.isDeletedMarker);

  bool get _hasHistoryContent =>
      isReadingCompanion ? hasCompanionQuestion : messages.isNotEmpty;

  /// The original selection belongs to the conversation, including its
  /// follow-ups and alternate answers. Free conversations have no selection.
  late final String? companionPassage = isReadingCompanion
      ? nodes
            .where(
              (message) =>
                  message.isUser &&
                  !message.isDeletedMarker &&
                  message.readingPassage?.trim().isNotEmpty == true,
            )
            .firstOrNull
            ?.readingPassage
      : null;

  late final String? companionPassageExcerpt = _companionQuote();

  String? _companionQuote() {
    final passage = companionPassage;
    if (passage == null) return null;
    final lines = const LineSplitter().convert(passage);
    final quote = lines
        .where((line) => line.startsWith('> '))
        .map((line) => line.substring(2))
        .join('\n')
        .trim();
    if (quote.isNotEmpty) return quote;
    // Older plain-text excerpts have no generated Markdown source header.
    return passage.startsWith('### 用户选中的原文') ? null : passage.trim();
  }

  late final DateTime companionLastUsedAt = _lastCompanionUse();

  DateTime _lastCompanionUse() {
    var latest = companionOpenedAt;
    for (final message in nodes) {
      if (message.isUser &&
          !message.isDeletedMarker &&
          message.createdAt.microsecondsSinceEpoch != 0 &&
          (latest == null || message.createdAt.isAfter(latest))) {
        latest = message.createdAt;
      }
    }
    // Records without timestamps on their original turns only have the
    // conversation-level date available until the next visit.
    return latest ?? updatedAt;
  }

  final String pageLabel;
  final bool isPinned;
  final List<AiWebSource> webSources;
  final String? modelId;
  final String? reasoningLevel;

  /// Per-conversation web access policy: on or off.

  /// -1 marks records saved before automatic titles, 0 is eligible,
  /// 1 is an attempted title request, and 2+ is a finalized title.
  final int titleRevision;

  late final Map<String, AiConversationMessage> _nodesById = {
    for (final node in nodes) node.id: node,
  };
  late final Map<String, List<AiConversationMessage>> _childrenByParent =
      _indexChildrenByParent();

  Map<String, List<AiConversationMessage>> _indexChildrenByParent() {
    final grouped = <String, List<AiConversationMessage>>{};
    for (final node in nodes) {
      grouped
          .putIfAbsent(
            node.parentMessageId ?? _rootMessageKey,
            () => <AiConversationMessage>[],
          )
          .add(node);
    }
    return Map.unmodifiable({
      for (final entry in grouped.entries)
        entry.key: List<AiConversationMessage>.unmodifiable(entry.value),
    });
  }

  /// The currently selected root-to-leaf path. Other answer versions and
  /// their continuations remain in [nodes].
  // Both nodes and selectedChildren are immutable. A branch switch produces
  // a new record, so status updates can reuse this path without walking it.
  late final List<AiConversationMessage> messages = _visiblePath();

  List<AiConversationMessage> _visiblePath() {
    if (nodes.isEmpty) return const [];
    final path = <AiConversationMessage>[];
    final visited = <String>{};
    var parentKey = _rootMessageKey;
    while (true) {
      final candidates = _childrenByParent[parentKey];
      if (candidates == null || candidates.isEmpty) break;
      final selectedId = selectedChildren[parentKey];
      final selected = selectedId == null ? null : _nodesById[selectedId];
      var next =
          selected != null &&
              (selected.parentMessageId ?? _rootMessageKey) == parentKey
          ? selected
          : candidates.first;
      if (!next.isUser && !next.isDeletedMarker && !next.hasAssistantContent) {
        final validAnswers = candidates
            .where(
              (node) =>
                  !node.isUser &&
                  !node.isDeletedMarker &&
                  node.hasAssistantContent,
            )
            .toList(growable: false);
        if (validAnswers.isNotEmpty) next = validAnswers.last;
      }
      if (!visited.add(next.id)) break;
      if (!next.isDeletedMarker && (next.isUser || next.hasAssistantContent)) {
        path.add(next);
      }
      parentKey = next.id;
    }
    return List<AiConversationMessage>.unmodifiable(path);
  }

  AiConversationMessage? nodeById(String messageId) => _nodesById[messageId];

  /// The selected branch owns its capabilities; unrelated branches never leak in.
  Map<String, Object?>? get activeCapabilityMetadata {
    Map<String, Object?>? active;
    for (final message in messages.where((message) => message.isUser)) {
      final metadata = message.capabilityMetadata;
      final operation = message.effectiveCapabilityScopeOperation;
      if (operation == 'clear') {
        active = null;
      } else if (operation == 'replace') {
        active = followUpSelection(metadata);
      } else if (message.capabilityTagOrigin != 'inherited') {
        // Earlier messages could contain an actual selection with the default "inherit".
        active = followUpSelection(metadata) ?? active;
      }
    }
    return active;
  }

  late final AiConversationMessage? latestUserMessage =
      messages.reversed.where((message) => message.isUser).firstOrNull;

  String? get activeWorkId => latestUserMessage?.workId;

  /// A stopped, failed, partial, or waiting turn remains the current work.
  /// Only a completed assistant turn closes automatic capability inheritance.
  bool get hasOpenWork {
    final visible = messages;
    final userIndex = visible.lastIndexWhere(
      (message) => message.isUser && !message.isDeletedMarker,
    );
    if (userIndex < 0) return false;
    final answer = visible
        .skip(userIndex + 1)
        .where((message) => !message.isUser && !message.isDeletedMarker)
        .lastOrNull;
    if (answer == null) return true;
    if (answer.isIncomplete) return true;
    if (answer.agentProcessStatus == null) return false;
    return !const {
      'completed',
      'succeeded',
    }.contains(answer.agentProcessStatus);
  }

  /// Adds a work identity to a legacy unfinished branch exactly once.
  AiConversationRecord bindOpenWork(String workId) {
    if (!hasOpenWork || activeWorkId != null) return this;
    final visible = messages;
    final lastUserIndex = visible.lastIndexWhere(
      (message) => message.isUser && !message.isDeletedMarker,
    );
    var firstIndex = 0;
    for (var index = lastUserIndex - 1; index >= 0; index--) {
      final message = visible[index];
      if (!message.isUser &&
          !message.isDeletedMarker &&
          !message.isIncomplete &&
          (message.agentProcessStatus == null ||
              const {
                'completed',
                'succeeded',
              }.contains(message.agentProcessStatus))) {
        firstIndex = index + 1;
        break;
      }
    }
    final ids = visible
        .skip(firstIndex)
        .take(lastUserIndex - firstIndex + 1)
        .map((message) => message.id)
        .toSet();
    return copyWith(
      nodes: nodes
          .map(
            (message) => ids.contains(message.id)
                ? message.copyWith(workId: workId)
                : message,
          )
          .toList(growable: false),
    );
  }

  List<AiConversationMessage> messagesForWork(String workId) => messages
      .where((message) => message.workId == workId)
      .toList(growable: false);

  List<AiConversationMessage> answerVersionsFor(AiConversationMessage answer) {
    if (answer.isUser ||
        answer.isDeletedMarker ||
        !answer.hasAssistantContent) {
      return const [];
    }
    final question = nodeById(answer.parentMessageId ?? '');
    if (question == null || !question.isUser) return [answer];
    final children = _childrenByParent[question.id];
    if (children == null) return const [];
    return children
        .where(
          (node) =>
              !node.isUser && !node.isDeletedMarker && node.hasAssistantContent,
        )
        .toList(growable: false);
  }

  List<AiConversationMessage> questionVersionsFor(
    AiConversationMessage question,
  ) {
    if (!question.isUser || question.isDeletedMarker) return [question];
    final siblings =
        _childrenByParent[question.parentMessageId ?? _rootMessageKey];
    if (siblings == null) return const [];
    return siblings
        .where((node) => node.isUser && !node.isDeletedMarker)
        .toList(growable: false);
  }

  AiConversationDeletePreview? previewDeleteReply(String messageId) {
    final answer = nodeById(messageId);
    if (answer == null || answer.isUser || answer.isDeletedMarker) return null;
    final question = nodeById(answer.parentMessageId ?? '');
    if (question == null || !question.isUser) return null;
    final versions = answerVersionsFor(answer);
    if (!versions.any((version) => version.id == answer.id)) return null;

    final deletesQuestion = versions.length == 1;
    final deletedIds = _subtreeIds(deletesQuestion ? question.id : answer.id);
    final deletedNodes = nodes.where((node) => deletedIds.contains(node.id));
    final followUpQuestionCount = deletedNodes
        .where((node) => node.isUser && node.id != question.id)
        .length;
    final removedReplyCount = deletedNodes
        .where((node) => !node.isUser && !node.isDeletedMarker)
        .length;

    return AiConversationDeletePreview(
      deletesQuestion: deletesQuestion,
      answerVersionCount: versions.length,
      followUpQuestionCount: followUpQuestionCount,
      followUpReplyCount: (removedReplyCount - 1)
          .clamp(0, removedReplyCount)
          .toInt(),
    );
  }

  AiConversationRecord? deleteReplyVersion(
    String messageId, {
    required DateTime updatedAt,
  }) {
    final preview = previewDeleteReply(messageId);
    if (preview == null) return null;
    final answer = nodeById(messageId)!;
    final question = nodeById(answer.parentMessageId!)!;
    final versions = answerVersionsFor(answer);
    final selectedIndex = versions.indexWhere(
      (version) => version.id == answer.id,
    );
    final currentSelection = nodeById(selectedChildren[question.id] ?? '');
    final hasOtherValidSelection =
        currentSelection != null &&
        currentSelection.id != answer.id &&
        versions.any((version) => version.id == currentSelection.id);
    final nextSelectedAnswer = preview.deletesQuestion
        ? null
        : hasOtherValidSelection
        ? currentSelection
        : versions[selectedIndex + 1 < versions.length
              ? selectedIndex + 1
              : selectedIndex - 1];
    final deletedIds = _subtreeIds(
      preview.deletesQuestion ? question.id : answer.id,
    );
    final updatedNodes = nodes
        .where((node) => !deletedIds.contains(node.id))
        .toList();
    while (true) {
      final parentsWithChildren = updatedNodes
          .map((node) => node.parentMessageId)
          .whereType<String>()
          .toSet();
      final emptyMarkers = updatedNodes
          .where(
            (node) =>
                node.isDeletedMarker && !parentsWithChildren.contains(node.id),
          )
          .map((node) => node.id)
          .toSet();
      if (emptyMarkers.isEmpty) break;
      updatedNodes.removeWhere((node) => emptyMarkers.contains(node.id));
    }
    final childrenByParent = <String, List<AiConversationMessage>>{};
    for (final node in updatedNodes) {
      childrenByParent
          .putIfAbsent(node.parentMessageId ?? _rootMessageKey, () => [])
          .add(node);
    }
    final selections = <String, String>{};
    for (final entry in childrenByParent.entries) {
      final children = entry.value;
      final previouslySelected = selectedChildren[entry.key];
      selections[entry.key] =
          children.any((child) => child.id == previouslySelected)
          ? previouslySelected!
          : children.first.id;
    }
    if (nextSelectedAnswer != null) {
      selections[question.id] = nextSelectedAnswer.id;
    }

    return copyWith(
      nodes: updatedNodes,
      selectedChildren: selections,
      updatedAt: updatedAt,
    );
  }

  Set<String> _subtreeIds(String rootId) {
    final childrenByParent = <String, List<String>>{};
    for (final node in nodes) {
      childrenByParent
          .putIfAbsent(node.parentMessageId ?? _rootMessageKey, () => [])
          .add(node.id);
    }
    final visited = <String>{};
    final pending = <String>[rootId];
    while (pending.isNotEmpty) {
      final id = pending.removeLast();
      if (!visited.add(id)) continue;
      pending.addAll(childrenByParent[id] ?? const <String>[]);
    }
    return visited;
  }

  bool isLatestVisibleAnswer(String messageId) {
    final lastVisibleMessage = messages.lastOrNull;
    return lastVisibleMessage?.id == messageId &&
        lastVisibleMessage != null &&
        !lastVisibleMessage.isUser;
  }

  AiConversationRecord selectAnswerVersion(String messageId) {
    final answer = nodeById(messageId);
    if (answer == null || answer.isUser || answer.parentMessageId == null) {
      return this;
    }
    return copyWith(
      selectedChildren: {
        ...selectedChildren,
        answer.parentMessageId!: answer.id,
      },
    );
  }

  AiConversationRecord selectQuestionVersion(String messageId) {
    final question = nodeById(messageId);
    if (question == null || !question.isUser || question.isDeletedMarker) {
      return this;
    }
    return copyWith(
      selectedChildren: {
        ...selectedChildren,
        (question.parentMessageId ?? _rootMessageKey): question.id,
      },
    );
  }

  AiConversationRecord appendQuestionVersion(
    String sourceQuestionId,
    AiConversationMessage question,
  ) {
    final source = nodeById(sourceQuestionId);
    if (source == null ||
        !source.isUser ||
        source.isDeletedMarker ||
        !question.isUser ||
        question.isDeletedMarker ||
        nodes.any((node) => node.id == question.id)) {
      return this;
    }
    final newQuestion = question.copyWith(
      parentMessageId: source.parentMessageId,
      clearParentMessageId: source.parentMessageId == null,
      readingPassage: source.readingPassage,
    );
    return copyWith(
      nodes: [...nodes, newQuestion],
      selectedChildren: {
        ...selectedChildren,
        (newQuestion.parentMessageId ?? _rootMessageKey): newQuestion.id,
      },
    );
  }

  AiConversationRecord appendAnswerVersion(
    String questionId,
    AiConversationMessage answer,
  ) {
    final updatedAnswer = answer.copyWith(parentMessageId: questionId);
    return copyWith(
      nodes: [...nodes, updatedAnswer],
      selectedChildren: {...selectedChildren, questionId: updatedAnswer.id},
    );
  }

  factory AiConversationRecord.empty({
    int? bookId,
    String bookName = '',
    int? learningTaskId,
    bool readingCompanion = false,
    bool usesDedicatedCompanion = false,
    int? companionSourceId,
    CompanionAnnotationSelection? companionPassageOrigin,
    String pageLabel = '',
    bool enableAutoTitle = false,
  }) {
    final now = DateTime.now();
    return AiConversationRecord(
      id: 'conversation-${now.microsecondsSinceEpoch}',
      title: '',
      messages: const [],
      createdAt: now,
      updatedAt: now,
      bookId: bookId,
      bookName: bookName,
      learningTaskId: learningTaskId,
      readingCompanion: readingCompanion,
      usesDedicatedCompanion: usesDedicatedCompanion,
      companionSourceId: companionSourceId,
      companionPassageOrigin: companionPassageOrigin,
      pageLabel: pageLabel,
      webSources: const [],
      titleRevision: enableAutoTitle ? 0 : -1,
    );
  }

  factory AiConversationRecord.fromJson(Object? raw) {
    if (raw is! Map) throw const FormatException('Invalid conversation');
    final createdAt = DateTime.tryParse(raw['created_at']?.toString() ?? '');
    final updatedAt = DateTime.tryParse(raw['updated_at']?.toString() ?? '');
    List<AiConversationMessage> readMessages(Object? value) => value is List
        ? value
              .map(AiConversationMessage.fromJson)
              .where(
                (message) =>
                    message.isDeletedMarker ||
                    message.hasAgentProcess ||
                    message.hasA2uiReadingSources ||
                    message.text.trim().isNotEmpty ||
                    message.capabilityMetadata != null ||
                    message.agentTaskId != null ||
                    message.outputArtifacts.isNotEmpty ||
                    message.attachments.isNotEmpty,
              )
              .toList(growable: false)
        : const <AiConversationMessage>[];
    final messages = readMessages(raw['messages']);
    final nodes = readMessages(raw['nodes']);
    final rawSelections = raw['selected_children'];
    final selectedChildren = rawSelections is Map
        ? rawSelections.map(
            (key, value) => MapEntry(key.toString(), value.toString()),
          )
        : null;
    final bookId = int.tryParse(raw['book_id']?.toString() ?? '');
    final companionSourceId = int.tryParse(
      raw['companion_source_id']?.toString() ?? '',
    );
    CompanionAnnotationSelection? passageOrigin;
    if (raw['companion_passage_origin'] case final Map origin) {
      final originBookId = origin.containsKey('book_id')
          ? int.tryParse(origin['book_id']?.toString() ?? '')
          : bookId;
      final originSourceId = origin.containsKey('source_id')
          ? int.tryParse(origin['source_id']?.toString() ?? '')
          : companionSourceId;
      if (originBookId != null && originSourceId != null) {
        try {
          passageOrigin = CompanionAnnotationSelection.fromJson(
            Map<String, dynamic>.from(origin),
            bookId: originBookId,
            sourceId: originSourceId,
          );
        } catch (_) {
          // An invalid optional locator must not hide the rest of the history.
        }
      }
    }
    return AiConversationRecord(
      id: raw['id']?.toString() ?? '',
      title: raw['title']?.toString() ?? '',
      messages: messages,
      nodes: nodes.isEmpty ? null : nodes,
      selectedChildren: selectedChildren,
      createdAt: createdAt ?? DateTime.fromMillisecondsSinceEpoch(0),
      updatedAt:
          updatedAt ?? createdAt ?? DateTime.fromMillisecondsSinceEpoch(0),
      bookId: bookId,
      bookName: raw['book_name']?.toString() ?? '',
      learningTaskId: raw['learning_task_id'] as int?,
      // Older companion conversations stored their origin only on user turns.
      readingCompanion: raw['reading_companion'] == true ? true : null,
      usesDedicatedCompanion: raw['dedicated_reading_companion'] == true,
      companionSourceId: companionSourceId,
      companionPassageOrigin: passageOrigin,
      pageLabel: raw['page_label']?.toString() ?? '',
      isPinned: raw['is_pinned'] == true,
      webSources: raw['web_sources'] is List
          ? (raw['web_sources'] as List)
                .map((item) {
                  try {
                    return AiWebSource.fromJson(item);
                  } on FormatException {
                    return null;
                  }
                })
                .whereType<AiWebSource>()
                .toList(growable: false)
          : const [],
      modelId: raw['model_id']?.toString(),
      reasoningLevel: raw['reasoning_level']?.toString(),
      titleRevision: raw['title_revision'] is int
          ? raw['title_revision'] as int
          : -1,
    );
  }

  AiConversationRecord copyWith({
    String? title,
    List<AiConversationMessage>? messages,
    DateTime? updatedAt,
    DateTime? companionOpenedAt,
    String? pageLabel,
    bool? isPinned,
    List<AiWebSource>? webSources,
    String? modelId,
    String? reasoningLevel,
    List<AiConversationMessage>? nodes,
    Map<String, String>? selectedChildren,
    int? titleRevision,
    int? learningTaskId,
    bool clearLearningTask = false,
    int? bookId,
    String? bookName,
    bool clearBook = false,
  }) {
    final updatedNodes =
        nodes ?? (messages == null ? this.nodes : _mergeVisiblePath(messages));
    final updatedSelections =
        selectedChildren ??
        (messages == null
            ? this.selectedChildren
            : _selectionsForVisiblePath(messages));
    return AiConversationRecord(
      id: id,
      title: title ?? this.title,
      // The supplied tree and branch selection already define the message path.
      messages: messages ?? const [],
      nodes: updatedNodes,
      selectedChildren: updatedSelections,
      createdAt: createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      bookId: clearBook ? null : bookId ?? this.bookId,
      bookName: clearBook ? '' : bookName ?? this.bookName,
      learningTaskId: clearLearningTask
          ? null
          : learningTaskId ?? this.learningTaskId,
      readingCompanion: isReadingCompanion,
      usesDedicatedCompanion: usesDedicatedCompanion,
      companionSourceId: companionSourceId,
      companionPassageOrigin: companionPassageOrigin,
      companionOpenedAt: companionOpenedAt ?? this.companionOpenedAt,
      pageLabel: pageLabel ?? this.pageLabel,
      isPinned: isPinned ?? this.isPinned,
      webSources: webSources ?? this.webSources,
      modelId: modelId ?? this.modelId,
      reasoningLevel: reasoningLevel ?? this.reasoningLevel,
      titleRevision: titleRevision ?? this.titleRevision,
    );
  }

  Map<String, Object?> toJson() => {
    'schema_version': 2,
    'id': id,
    'title': title,
    'messages': messages.map((message) => message.toJson()).toList(),
    'nodes': nodes.map((message) => message.toJson()).toList(),
    'selected_children': selectedChildren,
    'created_at': createdAt.toIso8601String(),
    'updated_at': updatedAt.toIso8601String(),
    'book_id': bookId,
    'book_name': bookName,
    if (learningTaskId != null) 'learning_task_id': learningTaskId,
    if (isReadingCompanion) 'reading_companion': true,
    if (usesDedicatedCompanion) 'dedicated_reading_companion': true,
    if (companionSourceId != null) 'companion_source_id': companionSourceId,
    if (companionPassageOrigin case final origin?)
      'companion_passage_origin': {
        ...origin.toJson(),
        'book_id': origin.bookId,
        'source_id': origin.sourceId,
      },
    'page_label': pageLabel,
    'is_pinned': isPinned,
    'web_sources': webSources.map((source) => source.toJson()).toList(),
    'model_id': modelId,
    'reasoning_level': reasoningLevel,
    'title_revision': titleRevision,
  };

  String get displayTitle {
    final normalizedTitle = title.trim();
    if (normalizedTitle.isNotEmpty) return normalizedTitle;
    final firstQuestion = messages
        .where((message) => message.isUser && message.text.trim().isNotEmpty)
        .map((message) => message.text.trim())
        .firstOrNull;
    return firstQuestion == null ? '未命名会话' : _shorten(firstQuestion);
  }

  bool matches(String query) {
    final normalized = query.trim().toLowerCase();
    if (normalized.isEmpty) return true;
    return displayTitle.toLowerCase().contains(normalized) ||
        bookName.toLowerCase().contains(normalized) ||
        messages.any(
          (message) =>
              !message.isDeletedMarker &&
              message.text.toLowerCase().contains(normalized),
        );
  }

  String? matchSnippet(String query) {
    final normalized = query.trim().toLowerCase();
    if (normalized.isEmpty) return null;
    final candidates = <String>[
      displayTitle,
      bookName,
      ...messages
          .where((item) => !item.isDeletedMarker)
          .map((item) => item.text),
    ];
    for (final candidate in candidates) {
      final lower = candidate.toLowerCase();
      final index = lower.indexOf(normalized);
      if (index < 0) continue;
      final start = index > 18 ? index - 18 : 0;
      final end = (index + normalized.length + 28)
          .clamp(0, candidate.length)
          .toInt();
      return '${start > 0 ? '…' : ''}${candidate.substring(start, end)}${end < candidate.length ? '…' : ''}';
    }
    return null;
  }

  static String _shorten(String text) {
    if (text.length <= 28) return text;
    return '${text.substring(0, 28)}…';
  }

  List<AiConversationMessage> _mergeVisiblePath(
    List<AiConversationMessage> visibleMessages,
  ) {
    final merged = {for (final node in nodes) node.id: node};
    var parentId = null as String?;
    for (final message in visibleMessages) {
      final node = message.copyWith(
        parentMessageId: parentId,
        clearParentMessageId: parentId == null,
      );
      merged[node.id] = node;
      parentId = node.id;
    }
    return List<AiConversationMessage>.unmodifiable(merged.values);
  }

  Map<String, String> _selectionsForVisiblePath(
    List<AiConversationMessage> visibleMessages,
  ) {
    final selections = {...selectedChildren};
    String? parentId;
    for (final message in visibleMessages) {
      selections[parentId ?? _rootMessageKey] = message.id;
      parentId = message.id;
    }
    return selections;
  }
}

List<AiConversationMessage> _linearizeMessages(
  List<AiConversationMessage> messages,
) {
  final result = <AiConversationMessage>[];
  String? parentId;
  for (final message in messages) {
    final node = message.copyWith(
      parentMessageId: parentId,
      clearParentMessageId: parentId == null,
    );
    result.add(node);
    parentId = node.id;
  }
  return List<AiConversationMessage>.unmodifiable(result);
}

Map<String, String> _initialSelections(List<AiConversationMessage> nodes) {
  final result = <String, String>{};
  for (final node in nodes) {
    result.putIfAbsent(node.parentMessageId ?? _rootMessageKey, () => node.id);
  }
  return result;
}

/// Local-only persistence for conversation history.
///
/// It deliberately stores only conversations that contain a real user
/// message. Empty sessions never appear in history, which prevents design
/// placeholder data from looking like a user's past conversation.
class AiConversationHistoryService {
  AiConversationHistoryService({this._preferences}) : _owner = null;

  AiConversationHistoryService._forLogin(this._owner);
  final AccountStorage? _owner;

  static AiConversationHistoryService get instance {
    final owner = AccountStorage.current;
    return owner.resource(() => AiConversationHistoryService._forLogin(owner));
  }

  Future<platform.SharedPreferences> _openPreferences() {
    _owner?.checkActive();
    return SharedPreferences.getInstance();
  }

  static const _storageKey = 'ai_study_annotation.conversations.v1';
  static const _versionSelectionStorageKey =
      'ai_study_annotation.version_selections.v1';
  static const _readingSourceKeyPrefix =
      'ai_study_annotation.reading_source.v1.';
  static const _companionOpenedKeyPrefix =
      'ai_study_annotation.companion_opened.v1.';

  final Map<String, AiConversationRecord> _records = {};
  final Map<String, _VersionSelectionSnapshot> _versionSelections = {};
  final Map<String, _VersionSelectionSnapshot> _persistedVersionSelections = {};
  final Map<String, _VersionSelectionSnapshot> _versionSelectionFallbacks = {};
  final Map<String, int> _versionSelectionRevisions = {};
  final _readingSelections = <String, ({int book, String snapshot})>{};
  final List<_PendingVersionSelectionWrite> _versionSelectionWaiters = [];
  bool _versionSelectionFlushScheduled = false;
  platform.SharedPreferences? _preferences;
  Future<void>? _loading;
  Future<void>? _writeQueue;
  bool _loaded = false;

  Future<List<AiConversationRecord>> list({
    int? bookId,
    String bookName = '',
    bool allBooks = false,
    bool? companionMode,
    String query = '',
  }) async {
    await _ensureLoaded();
    if (companionMode == true) {
      // A drawer reopened immediately after a visit must see its committed order.
      await _writeQueue?.catchError((Object _) {});
    }
    _owner?.checkActive();
    final result = _records.values
        .map(_applyVersionSelection)
        .where(
          (record) =>
              (!record.isReadingCompanion || record.hasCompanionQuestion) &&
              (companionMode == null ||
                  record.isReadingCompanion == companionMode) &&
              (allBooks ||
                  _sameBook(record, bookId: bookId, bookName: bookName)) &&
              record.matches(query),
        )
        .toList();
    result.sort((a, b) {
      if (companionMode == true) {
        return b.companionLastUsedAt.compareTo(a.companionLastUsedAt);
      }
      final pinOrder = (b.isPinned ? 1 : 0).compareTo(a.isPinned ? 1 : 0);
      if (pinOrder != 0) return pinOrder;
      return b.updatedAt.compareTo(a.updatedAt);
    });
    return result;
  }

  Future<AiConversationRecord?> get(String id) async {
    await _ensureLoaded();
    final pendingWrite = _writeQueue;
    if (pendingWrite != null) await pendingWrite;
    _owner?.checkActive();
    final record = _records[id];
    return record == null ? null : _applyVersionSelection(record);
  }

  /// Material selection is local conversation metadata. Keeping it out of
  /// the chat tree prevents in-flight replies from overwriting a newer choice.
  Future<int?> readingSourceId(String conversationId, int bookId) async {
    final prefs = _preferences ??= await _openPreferences();
    return prefs.getInt('$_readingSourceKeyPrefix$conversationId.$bookId');
  }

  Future<void> selectReadingSource(
    String conversationId, {
    required int bookId,
    required int sourceId,
  }) async {
    await _setHistoryInt(
      '$_readingSourceKeyPrefix$conversationId.$bookId',
      sourceId,
      '无法保存关联资料',
    );
  }

  /// Opening a stored conversation only writes its visit time. Saving a later
  /// answer or a branch selection must not undo or reorder this visit.
  Future<void> markCompanionOpened(String id) async {
    final openedAt = DateTime.now();
    await _ensureLoaded();
    await _enqueueMutation(
      apply: () {
        final record = _records[id];
        return record != null &&
            record.hasCompanionQuestion &&
            openedAt.isAfter(record.companionLastUsedAt);
      },
      persist: () async {
        await _setHistoryInt(
          '$_companionOpenedKeyPrefix$id',
          openedAt.microsecondsSinceEpoch,
          '无法保存对话访问时间',
        );
        final current = _records[id];
        if (current != null) {
          _records[id] = current.copyWith(companionOpenedAt: openedAt);
        }
      },
      rollback: () {},
      throwOnFailure: true,
    );
  }

  Future<void> _setHistoryInt(
    String key,
    int value,
    String errorMessage,
  ) async {
    final prefs = _preferences ??= await _openPreferences();
    final previous = prefs.getInt(key);
    if (previous == value) return;
    try {
      if (await prefs.setInt(key, value)) return;
    } catch (_) {
      // SharedPreferences can fail after updating its in-memory cache.
    }
    if (prefs.getInt(key) == value) {
      try {
        if (previous == null) {
          await prefs.remove(key);
        } else {
          await prefs.setInt(key, previous);
        }
      } catch (_) {
        // The cache is restored even when the platform rejects the rollback.
      }
    }
    throw StateError(errorMessage);
  }

  Future<AiConversationRecord?> latestForBook({
    int? bookId,
    String bookName = '',
  }) async {
    final records = await list(bookId: bookId, bookName: bookName);
    records.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return records.firstOrNull;
  }

  Future<void> save(AiConversationRecord record) async {
    if (!record._hasHistoryContent) return;
    await _ensureLoaded();
    await _enqueueMutation(
      apply: () {
        _synchronizeSelectionForStructuralWrite(record);
        return true;
      },
      rollback: () {},
    );
  }

  /// Persists a structural conversation change atomically and restores the
  /// in-memory record when the underlying local write fails.
  Future<void> saveTransactional(AiConversationRecord record) async {
    await _ensureLoaded();
    AiConversationRecord? previous;
    var hadPrevious = false;
    _VersionSelectionSnapshot? previousSelection;
    var selectionChanged = false;
    await _enqueueMutation(
      apply: () {
        hadPrevious = _records.containsKey(record.id);
        if (!hadPrevious &&
            record.isReadingCompanion &&
            !record.hasCompanionQuestion) {
          return false;
        }
        previous = _records[record.id];
        previousSelection = _versionSelections[record.id];
        selectionChanged =
            previous != null &&
            !_sameSelections(
              previous!.selectedChildren,
              record.selectedChildren,
            );
        _synchronizeSelectionForStructuralWrite(record);
        return true;
      },
      rollback: () {
        if (hadPrevious && previous != null) {
          _records[record.id] = previous!;
        } else {
          _records.remove(record.id);
        }
        if (selectionChanged) {
          if (previousSelection == null) {
            _versionSelections.remove(record.id);
          } else {
            _versionSelections[record.id] = previousSelection!;
          }
        }
      },
      throwOnFailure: true,
    );
  }

  /// Draft writes race the end of a streamed response. Apply to the latest
  /// stored tree inside the existing write queue, without moving its branch.
  Future<void> saveInlineQuestion(String id, InlineQuestion group) async {
    await _ensureLoaded();
    AiConversationRecord? previous;
    await _enqueueMutation(
      apply: () {
        final record = previous = _records[id];
        if (record == null) return false;
        final next = record.withInlineQuestion(group);
        if (identical(record, next)) return false;
        _records[id] = next;
        return true;
      },
      rollback: () {
        if (previous != null) _records[id] = previous!;
      },
      throwOnFailure: true,
    );
  }

  /// Updates the visible branch immediately and persists only its selection.
  Future<void> saveVersionSelection(
    AiConversationRecord record, {
    required AiConversationRecord fallbackRecord,
  }) {
    final revision = (_versionSelectionRevisions[record.id] ?? 0) + 1;
    _versionSelectionRevisions[record.id] = revision;
    _versionSelectionFallbacks.putIfAbsent(
      record.id,
      () => _snapshotSelection(fallbackRecord),
    );
    _versionSelections[record.id] = _snapshotSelection(record);
    final stored = _records[record.id];
    _records[record.id] = stored == null
        ? record
        : stored.copyWith(
            selectedChildren: record.selectedChildren,
            updatedAt: record.updatedAt,
          );

    final completer = Completer<void>();
    _versionSelectionWaiters.add(
      _PendingVersionSelectionWrite(record.id, revision, completer),
    );
    _scheduleVersionSelectionFlush();
    return completer.future;
  }

  /// Restores the most recently persisted selection after a write failure.
  AiConversationRecord restoreVersionSelection(AiConversationRecord record) {
    final snapshot =
        _persistedVersionSelections[record.id] ??
        _versionSelectionFallbacks[record.id];
    if (snapshot == null) return record;
    return record.copyWith(
      selectedChildren: snapshot.selectedChildren,
      updatedAt: snapshot.updatedAt,
    );
  }

  AiConversationRecord _applyVersionSelection(AiConversationRecord record) {
    final snapshot = _versionSelections[record.id];
    if (snapshot == null || !snapshot.updatedAt.isAfter(record.updatedAt)) {
      return record;
    }
    return record.copyWith(
      selectedChildren: snapshot.selectedChildren,
      updatedAt: snapshot.updatedAt,
    );
  }

  void _synchronizeSelectionForStructuralWrite(AiConversationRecord record) {
    final previous = _records[record.id];
    var next = previous != null && previous.titleRevision > record.titleRevision
        ? record.copyWith(
            title: previous.title,
            titleRevision: previous.titleRevision,
          )
        : record;
    // A reply may have captured its parent just before a queued draft write.
    // Keep those drafts without reviving a deleted or regenerated message.
    if (previous != null) {
      for (final node in previous.nodes) {
        final items = node.agentClarification?['submissions'];
        if (items is! List || node.isDeletedMarker) continue;
        final replacement = next.nodeById(node.id);
        if (replacement == null || identical(node, replacement)) continue;
        for (final item in items.whereType<Map>()) {
          if (item['inline_id'] == null) continue;
          final group = InlineQuestion.read(item);
          if (group != null) next = next.withInlineQuestion(group);
        }
      }
    }
    final lastOpened = previous?.companionOpenedAt;
    if (lastOpened != null &&
        (next.companionOpenedAt == null ||
            lastOpened.isAfter(next.companionOpenedAt!))) {
      next = next.copyWith(companionOpenedAt: lastOpened);
    }
    if (previous != null &&
        !_sameSelections(previous.selectedChildren, next.selectedChildren)) {
      // Structural actions can deliberately move a branch selection, such as
      // appending a new reply or removing the selected version. Let that
      // current tree replace the older browsing override.
      _versionSelections[record.id] = _snapshotSelection(next);
    }
    _records[record.id] = _applyVersionSelection(next);
  }

  /// Marks one newly-created conversation as having started its title attempt.
  /// The title check and state transition share the serialized storage queue.
  Future<AiConversationRecord?> beginAutoTitleGeneration(
    String id, {
    required String expectedTitle,
  }) async {
    await _ensureLoaded();
    AiConversationRecord? previous;
    AiConversationRecord? updated;
    await _enqueueMutation(
      apply: () {
        final record = _records[id];
        if (record == null ||
            record.titleRevision != 0 ||
            record.title != expectedTitle) {
          return false;
        }
        previous = record;
        updated = record.copyWith(titleRevision: 1);
        _records[id] = updated!;
        return true;
      },
      rollback: () {
        if (previous != null && identical(_records[id], updated)) {
          _records[id] = previous!;
        }
      },
      throwOnFailure: true,
    );
    return updated;
  }

  /// Completes an automatic title only while the attempt still owns the title.
  Future<AiConversationRecord?> completeAutoTitleGeneration(
    String id, {
    required String expectedTitle,
    required String title,
  }) async {
    await _ensureLoaded();
    final normalizedTitle = title.trim();
    if (normalizedTitle.isEmpty) return null;
    AiConversationRecord? previous;
    AiConversationRecord? updated;
    await _enqueueMutation(
      apply: () {
        final record = _records[id];
        if (record == null ||
            record.titleRevision != 1 ||
            record.title != expectedTitle) {
          return false;
        }
        previous = record;
        updated = record.copyWith(title: normalizedTitle, titleRevision: 2);
        _records[id] = updated!;
        return true;
      },
      rollback: () {
        if (previous != null && identical(_records[id], updated)) {
          _records[id] = previous!;
        }
      },
      throwOnFailure: true,
    );
    return updated;
  }

  bool _sameSelections(Map<String, String> first, Map<String, String> second) {
    if (identical(first, second)) return true;
    if (first.length != second.length) return false;
    for (final entry in first.entries) {
      if (second[entry.key] != entry.value) return false;
    }
    return true;
  }

  _VersionSelectionSnapshot _snapshotSelection(AiConversationRecord record) =>
      _VersionSelectionSnapshot(record.selectedChildren, record.updatedAt);

  void _scheduleVersionSelectionFlush() {
    if (_versionSelectionFlushScheduled) return;
    _versionSelectionFlushScheduled = true;
    scheduleMicrotask(() {
      _versionSelectionFlushScheduled = false;
      final waiters = List<_PendingVersionSelectionWrite>.of(
        _versionSelectionWaiters,
      );
      _versionSelectionWaiters.clear();
      final revisions = {
        for (final waiter in waiters) waiter.conversationId: waiter.revision,
      };
      unawaited(_flushVersionSelectionWrites(waiters, revisions));
    });
  }

  Future<void> _flushVersionSelectionWrites(
    List<_PendingVersionSelectionWrite> waiters,
    Map<String, int> revisions,
  ) async {
    try {
      await _ensureLoaded();
      final previous = _writeQueue;
      final operation = (previous ?? Future<void>.value())
          .catchError((Object _) {})
          .then((_) => _writeVersionSelections());
      _writeQueue = operation;
      try {
        await operation;
      } finally {
        if (identical(_writeQueue, operation)) _writeQueue = null;
      }
      for (final entry in revisions.entries) {
        if (_versionSelectionRevisions[entry.key] == entry.value) {
          _versionSelectionFallbacks.remove(entry.key);
        }
      }
      for (final waiter in waiters) {
        if (!waiter.completer.isCompleted) waiter.completer.complete();
      }
    } catch (error, stackTrace) {
      for (final entry in revisions.entries) {
        if (_versionSelectionRevisions[entry.key] != entry.value) continue;
        final saved = _persistedVersionSelections[entry.key];
        final fallback = _versionSelectionFallbacks[entry.key];
        final restore = saved ?? fallback;
        if (restore == null) {
          _versionSelections.remove(entry.key);
        } else {
          _versionSelections[entry.key] = restore;
        }
        final record = _records[entry.key];
        if (record != null && restore != null) {
          _records[entry.key] = record.copyWith(
            selectedChildren: restore.selectedChildren,
            updatedAt: restore.updatedAt,
          );
        }
      }
      for (final waiter in waiters) {
        if (!waiter.completer.isCompleted) {
          waiter.completer.completeError(error, stackTrace);
        }
      }
    }
    if (_versionSelectionWaiters.isNotEmpty) {
      _scheduleVersionSelectionFlush();
    }
  }

  Future<void> _writeVersionSelections() async {
    _preferences ??= await _openPreferences();
    final snapshot = Map<String, _VersionSelectionSnapshot>.of(
      _versionSelections,
    );
    final activeIds = _records.keys.toSet();
    snapshot.removeWhere((id, _) => !activeIds.contains(id));
    final committedRecords = [
      for (final entry in snapshot.entries)
        if (_records[entry.key] case final record?)
          if (record.usesDedicatedCompanion)
            record.copyWith(selectedChildren: entry.value.selectedChildren),
    ];
    final saved = await _preferences!.setString(
      _versionSelectionStorageKey,
      jsonEncode({
        for (final entry in snapshot.entries) entry.key: entry.value.toJson(),
      }),
    );
    if (!saved) throw StateError('Could not save conversation version');
    _persistedVersionSelections
      ..clear()
      ..addAll(snapshot);
    _versionSelections.removeWhere((id, _) => !activeIds.contains(id));
    await _queueReadingSelections(committedRecords);
  }

  Future<void> setPinned(String id, bool pinned) async {
    await _ensureLoaded();
    await _enqueueMutation(
      apply: () {
        final record = _records[id];
        if (record == null) return false;
        _records[id] = record.copyWith(isPinned: pinned);
        return true;
      },
      rollback: () {},
    );
  }

  /// Moves an existing conversation into a book without changing its id,
  /// messages, timestamps, or source lineage.
  Future<void> attachToBook(
    String id, {
    required int bookId,
    required String bookName,
  }) async {
    await _ensureLoaded();
    AiConversationRecord? previous;
    AiConversationRecord? updated;
    await _enqueueMutation(
      apply: () {
        final record = _records[id];
        if (record == null) return false;
        previous = record;
        updated = AiConversationRecord(
          id: record.id,
          title: record.title,
          messages: record.messages,
          nodes: record.nodes,
          selectedChildren: record.selectedChildren,
          createdAt: record.createdAt,
          updatedAt: record.updatedAt,
          bookId: bookId,
          bookName: bookName,
          readingCompanion: record.isReadingCompanion,
          usesDedicatedCompanion: record.usesDedicatedCompanion,
          companionSourceId: record.companionSourceId,
          learningTaskId: record.learningTaskId,
          companionPassageOrigin: record.companionPassageOrigin,
          companionOpenedAt: record.companionOpenedAt,
          pageLabel: record.pageLabel,
          isPinned: record.isPinned,
          webSources: record.webSources,
          modelId: record.modelId,
          reasoningLevel: record.reasoningLevel,
          titleRevision: record.titleRevision,
        );
        _records[id] = updated!;
        return true;
      },
      rollback: () {
        if (previous != null && identical(_records[id], updated)) {
          _records[id] = previous!;
        }
      },
      throwOnFailure: true,
    );
  }

  /// Moves a conversation back to the independent list without changing its
  /// messages, timestamps, title, or source lineage.
  Future<void> detachFromBook(String id) async {
    await _ensureLoaded();
    AiConversationRecord? previous;
    AiConversationRecord? updated;
    await _enqueueMutation(
      apply: () {
        final record = _records[id];
        if (record == null ||
            (record.bookId == null && record.bookName.trim().isEmpty)) {
          return false;
        }
        previous = record;
        updated = AiConversationRecord(
          id: record.id,
          title: record.title,
          messages: record.messages,
          nodes: record.nodes,
          selectedChildren: record.selectedChildren,
          createdAt: record.createdAt,
          updatedAt: record.updatedAt,
          readingCompanion: record.isReadingCompanion,
          usesDedicatedCompanion: record.usesDedicatedCompanion,
          companionSourceId: record.companionSourceId,
          learningTaskId: record.learningTaskId,
          companionPassageOrigin: record.companionPassageOrigin,
          companionOpenedAt: record.companionOpenedAt,
          pageLabel: record.pageLabel,
          isPinned: record.isPinned,
          webSources: record.webSources,
          modelId: record.modelId,
          reasoningLevel: record.reasoningLevel,
          titleRevision: record.titleRevision,
        );
        _records[id] = updated!;
        return true;
      },
      rollback: () {
        if (previous != null && identical(_records[id], updated)) {
          _records[id] = previous!;
        }
      },
      throwOnFailure: true,
    );
  }

  Future<void> rename(String id, String title) async {
    await _ensureLoaded();
    final normalizedTitle = title.trim();
    if (normalizedTitle.isEmpty) return;
    AiConversationRecord? previous;
    AiConversationRecord? updated;
    await _enqueueMutation(
      apply: () {
        final record = _records[id];
        if (record == null) return false;
        previous = record;
        updated = record.copyWith(
          title: normalizedTitle,
          updatedAt: DateTime.now(),
          titleRevision: record.titleRevision < 1
              ? 2
              : record.titleRevision + 1,
        );
        _records[id] = updated!;
        return true;
      },
      rollback: () {
        if (previous != null && identical(_records[id], updated)) {
          _records[id] = previous!;
        }
      },
      throwOnFailure: true,
    );
  }

  Future<void> delete(Iterable<String> ids) async {
    await _ensureLoaded();
    final uniqueIds = ids.toSet();
    final previous = <String, AiConversationRecord>{};
    await _enqueueMutation(
      apply: () {
        for (final id in uniqueIds) {
          final record = _records[id];
          if (record != null) previous[id] = record;
        }
        if (previous.isEmpty) return false;
        for (final id in previous.keys) {
          _records.remove(id);
        }
        return true;
      },
      rollback: () => _records.addAll(previous),
      persist: () async {
        await _writeRecords();
        for (final record in previous.values) {
          _readingSelections.remove(record.id);
          final bookId = record.bookId;
          if (record.usesDedicatedCompanion && bookId != null) {
            try {
              await ReadingBookPreparation.instance.deleteDiscussion(
                bookId,
                record.id,
              );
            } on Object {
              // The local conversation is already deleted.
            }
          }
          if (record.companionOpenedAt != null) {
            // The history deletion is committed even if a visit marker cannot
            // be removed. A marker alone can never recreate a conversation.
            try {
              await _preferences!.remove(
                '$_companionOpenedKeyPrefix${record.id}',
              );
            } catch (_) {}
          }
        }
      },
      throwOnFailure: true,
    );
  }

  Future<void> _enqueueMutation({
    required bool Function() apply,
    required void Function() rollback,
    Future<void> Function()? persist,
    bool throwOnFailure = false,
  }) async {
    final previous = _writeQueue;
    final operation = (previous ?? Future<void>.value())
        .catchError((Object _) {})
        .then((_) async {
          try {
            if (!apply()) return;
            await (persist ?? _writeRecords)();
          } catch (_) {
            if (throwOnFailure) {
              rollback();
              rethrow;
            }
          }
        });
    _writeQueue = operation;
    try {
      await operation;
    } finally {
      if (identical(_writeQueue, operation)) _writeQueue = null;
    }
  }

  Future<void> _writeRecords() async {
    _preferences ??= await _openPreferences();
    final currentRecords = _records.values
        .where((record) => record._hasHistoryContent)
        .toList(growable: false);
    final records = currentRecords.map((record) => record.toJson()).toList();
    final saved = await _preferences!.setString(
      _storageKey,
      jsonEncode(records),
    );
    if (!saved) throw StateError('Could not save conversation history');

    final activeIds = currentRecords.map((record) => record.id).toSet();
    _versionSelections.removeWhere((id, _) => !activeIds.contains(id));
    _persistedVersionSelections.removeWhere((id, _) => !activeIds.contains(id));
    for (final record in currentRecords) {
      final persisted = _snapshotSelection(record);
      _persistedVersionSelections[record.id] = persisted;
      final pending = _versionSelections[record.id];
      if (pending == null ||
          (!pending.updatedAt.isAfter(record.updatedAt) &&
              _sameSelections(
                pending.selectedChildren,
                record.selectedChildren,
              ))) {
        _versionSelections[record.id] = persisted;
      }
    }
    await _queueReadingSelections(currentRecords);
    // The full record write already committed these selections. The compact
    // index is a fast-path mirror, so its failure must not roll back that write.
    try {
      await _writeVersionSelections();
    } catch (_) {}
  }

  Future<void> _queueReadingSelections(
    Iterable<AiConversationRecord> records,
  ) async {
    for (final record in records) {
      if (!record.usesDedicatedCompanion) continue;
      final previous = _readingSelections[record.id];
      final next = _selectedReadingSnapshot(record);
      if (previous == next) continue;
      final book = next?.book ?? previous?.book;
      if (book == null) continue;
      try {
        await ReadingBookPreparation.instance.queueDiscussionSelection(
          book,
          record.id,
          next?.snapshot,
        );
        if (next == null) {
          _readingSelections.remove(record.id);
        } else {
          _readingSelections[record.id] = next;
        }
      } on Object {
        // Reading history is already durable. A later save can queue it again.
      }
    }
  }

  static ({int book, String snapshot})? _selectedReadingSnapshot(
    AiConversationRecord record,
  ) {
    final book = record.bookId;
    if (book == null) return null;
    for (final message in record.messages.reversed) {
      final snapshot = message.agentSnapshotId;
      if (!message.isUser &&
          !message.isIncomplete &&
          message.hasAssistantContent &&
          snapshot != null &&
          snapshot.isNotEmpty) {
        return (book: book, snapshot: snapshot);
      }
    }
    return null;
  }

  Future<void> _ensureLoaded() async {
    _owner?.checkActive();
    final activeLoad = _loading;
    if (activeLoad != null) return activeLoad;
    if (_loaded) return;
    final load = _load();
    _loading = load;
    try {
      await load;
    } finally {
      if (identical(_loading, load)) _loading = null;
    }
  }

  Future<void> _load() async {
    try {
      _preferences ??= await _openPreferences();
      final selectionsRaw = _preferences!.getString(
        _versionSelectionStorageKey,
      );
      if (selectionsRaw != null && selectionsRaw.trim().isNotEmpty) {
        try {
          final decodedSelections = jsonDecode(selectionsRaw);
          if (decodedSelections is Map) {
            for (final entry in decodedSelections.entries) {
              try {
                final id = entry.key.toString();
                final snapshot = _VersionSelectionSnapshot.fromJson(
                  entry.value,
                );
                _persistedVersionSelections[id] = snapshot;
                _versionSelections.putIfAbsent(id, () => snapshot);
              } on FormatException {
                // Ignore a corrupt selection without hiding its conversation.
              }
            }
          }
        } on FormatException {
          // The main history remains usable if this small index is corrupt.
        }
      }
      final raw = _preferences!.getString(_storageKey);
      if (raw != null && raw.trim().isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          for (final item in decoded) {
            try {
              var record = AiConversationRecord.fromJson(item);
              if (record.isReadingCompanion) {
                final micros = _preferences!.getInt(
                  '$_companionOpenedKeyPrefix${record.id}',
                );
                if (micros != null) {
                  record = record.copyWith(
                    companionOpenedAt: DateTime.fromMicrosecondsSinceEpoch(
                      micros,
                    ),
                  );
                }
              }
              if (record.id.isNotEmpty && record._hasHistoryContent) {
                final snapshot = _versionSelections[record.id];
                if (snapshot != null &&
                    !snapshot.updatedAt.isAfter(record.updatedAt)) {
                  final persisted = _snapshotSelection(record);
                  _versionSelections[record.id] = persisted;
                  _persistedVersionSelections[record.id] = persisted;
                  _records[record.id] = record;
                } else {
                  _records[record.id] = _applyVersionSelection(record);
                }
              }
            } on FormatException {
              // Ignore one corrupt record without hiding the remaining history.
            }
          }
        }
      }
    } catch (_) {
      // History is an enhancement; a storage/plugin failure must not block
      // opening the editor or sending the current question.
    } finally {
      for (final record in _records.values) {
        if (!record.usesDedicatedCompanion) continue;
        final selected = _selectedReadingSnapshot(record);
        if (selected != null) _readingSelections[record.id] = selected;
      }
      _loaded = true;
    }
  }

  bool _sameBook(
    AiConversationRecord record, {
    required int? bookId,
    required String bookName,
  }) {
    if (bookId != null) return record.bookId == bookId;
    final normalizedName = bookName.trim();
    if (normalizedName.isNotEmpty) {
      return record.bookId == null && record.bookName.trim() == normalizedName;
    }
    return record.bookId == null && record.bookName.trim().isEmpty;
  }
}

class _VersionSelectionSnapshot {
  _VersionSelectionSnapshot(
    Map<String, String> selectedChildren,
    this.updatedAt,
  ) : selectedChildren = Map<String, String>.unmodifiable(selectedChildren);

  final Map<String, String> selectedChildren;
  final DateTime updatedAt;

  factory _VersionSelectionSnapshot.fromJson(Object? raw) {
    if (raw is! Map || raw['selected_children'] is! Map) {
      throw const FormatException('Invalid conversation selection');
    }
    final rawSelections = raw['selected_children'] as Map;
    final updatedAt = DateTime.tryParse(raw['updated_at']?.toString() ?? '');
    if (updatedAt == null) {
      throw const FormatException('Invalid conversation selection date');
    }
    return _VersionSelectionSnapshot(
      rawSelections.map(
        (key, value) => MapEntry(key.toString(), value.toString()),
      ),
      updatedAt,
    );
  }

  Map<String, Object?> toJson() => {
    'selected_children': selectedChildren,
    'updated_at': updatedAt.toIso8601String(),
  };
}

class _PendingVersionSelectionWrite {
  const _PendingVersionSelectionWrite(
    this.conversationId,
    this.revision,
    this.completer,
  );

  final String conversationId;
  final int revision;
  final Completer<void> completer;
}

extension<T> on Iterable<T> {
  T? get firstOrNull {
    final iterator = this.iterator;
    return iterator.moveNext() ? iterator.current : null;
  }
}
