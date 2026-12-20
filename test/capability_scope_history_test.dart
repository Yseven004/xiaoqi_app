import 'package:flutter_test/flutter_test.dart';
import 'package:xiaoqi_app/features/ai_study_annotation/data/ai_conversation_history.dart';
import 'package:xiaoqi_app/features/capabilities/data/capability_models.dart';

void main() {
  final now = DateTime(2026, 10, 19);
  final selected = <String, Object?>{
    'type': 'plugin',
    'id': 'notes',
    'version_id': 'v1',
    'name': 'Notes',
  };
  test(
    'an explicit built-in replaces the previous package on send, edit and history restore',
    () {
      const creator = {'type': 'builtin_skill', 'id': 'create-skill'};
      const oldAction = {'type': 'action', 'id': 'create-skill'};
      AiConversationMessage question(
        Map<String, Object?>? metadata,
        String operation, [
        String? origin,
      ]) => AiConversationMessage(
        isUser: true,
        text: '继续',
        createdAt: now,
        capabilityMetadata: metadata,
        capabilityScopeOperation: operation,
        capabilityTagOrigin: origin,
      );
      Map<String, Object?>? active(AiConversationMessage next) =>
          AiConversationRecord(
            id: 'branch',
            title: '',
            createdAt: now,
            updatedAt: now,
            messages: [question(selected, 'replace'), next],
          ).activeCapabilityMetadata;
      for (final fallback in ['clear', 'inherit']) {
        for (final skill in [creator, oldAction]) {
          expect(
            composerCapabilityScope(
              skill,
              explicit: true,
              whenUnselected: fallback,
            ),
            'replace',
          );
          expect(
            composerCapabilityScope(
              skill,
              explicit: false,
              whenUnselected: fallback,
            ),
            fallback,
          );
        }
      }
      final saved = AiConversationMessage.fromJson(
        question(creator, 'clear', 'explicit').toJson(),
      );
      expect(saved.effectiveCapabilityScopeOperation, 'replace');
      expect(active(saved), creator);
      const notes = {'type': 'builtin_skill', 'id': superNotesId};
      const library = {'type': 'mcp', 'id': 'library'};
      final combined = AiConversationMessage.fromJson(
        question(
          {
            ...creator,
            'selected_capabilities': [notes, selected, creator],
            'selected_mcp_connections': [library],
          },
          'replace',
          'explicit',
        ).toJson(),
      );
      final restored = active(combined);
      expect(selectedSkillWorkflow(restored), creator);
      expect(selectedTools(restored), [notes, selected, creator, library]);
      expect(active(question(oldAction, 'replace', 'explicit')), isNull);
      expect(
        question({
          ...oldAction,
          'composer_text_offset': 0,
        }, 'clear').effectiveCapabilityScopeOperation,
        'replace',
      );
      expect(
        question(oldAction, 'clear').effectiveCapabilityScopeOperation,
        'clear',
      );
      expect(
        question(
          creator,
          'clear',
          'inherited',
        ).effectiveCapabilityScopeOperation,
        'clear',
      );
      expect(active(question(null, 'clear')), isNull);
      expect(active(question(null, 'inherit')), selected);
    },
  );
  test(
    'capability scope survives persistence, followups and explicit removal',
    () {
      AiConversationMessage message(
        String text, {
        Map<String, Object?>? metadata,
        String operation = 'inherit',
      }) => AiConversationMessage(
        text: text,
        isUser: true,
        createdAt: now,
        capabilityMetadata: metadata,
        capabilityScopeOperation: operation,
      );
      final first = message('', metadata: selected, operation: 'replace');
      final followup = message('请用它整理');
      final conversation = AiConversationRecord(
        id: 'book',
        title: 'Book',
        createdAt: now,
        updatedAt: now,
        messages: [first, followup],
      );
      expect(conversation.activeCapabilityMetadata, selected);
      final cleared = message('继续', operation: 'clear');
      final restored = AiConversationMessage.fromJson(cleared.toJson());
      expect(restored.capabilityScopeOperation, 'clear');
      final afterRemoval = AiConversationRecord(
        id: 'book',
        title: 'Book',
        createdAt: now,
        updatedAt: now,
        messages: [first, followup, restored],
      );
      expect(afterRemoval.activeCapabilityMetadata, isNull);
      expect(first.copyWith(text: '重新提问').capabilityMetadata, selected);
    },
  );

  test('paused and waiting work stays open; completed work starts fresh', () {
    final question = AiConversationMessage(
      id: 'question',
      text: '分析资料',
      isUser: true,
      workId: 'work-1',
      problemAttemptStageId: 'stage-1',
      createdAt: now,
      capabilityMetadata: selected,
      capabilityScopeOperation: 'replace',
    );
    AiConversationRecord conversationWith(String status) {
      final answer = AiConversationMessage(
        id: 'answer-$status',
        text: '进度说明',
        isUser: false,
        parentMessageId: question.id,
        workId: question.workId,
        problemAttemptStageId: question.problemAttemptStageId,
        createdAt: now,
        agentProcessStatus: status,
      );
      final record = AiConversationRecord.empty()
          .copyWith(nodes: [question])
          .appendAnswerVersion(question.id, answer);
      return AiConversationRecord.fromJson(record.toJson());
    }

    final paused = conversationWith('paused');
    expect(paused.hasOpenWork, isTrue);
    expect(paused.activeWorkId, 'work-1');
    expect(paused.latestUserMessage!.problemAttemptStageId, 'stage-1');
    expect(paused.activeCapabilityMetadata, selected);

    expect(conversationWith('waiting_for_user').hasOpenWork, isTrue);
    expect(conversationWith('completed').hasOpenWork, isFalse);
  });
}
