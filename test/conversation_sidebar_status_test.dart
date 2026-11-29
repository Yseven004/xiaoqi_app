import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xiaoqi_app/features/ai_study_annotation/data/ai_conversation_history.dart';
import 'package:xiaoqi_app/services/conversation_sidebar_status.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const taskId = 'task-a';
  final date = DateTime(2026, 11, 29);
  late ValueNotifier<int> revision;
  late String account;
  late ConversationSidebarStatusStore store;
  late Map<String, dynamic>? remote;
  late String? interaction;
  late int snapshotReads;
  late int taskReads;
  Future<Map<String, dynamic>?>? delayedRead;

  AiConversationRecord conversation({
    String? boundTask,
    String? clarification,
    AiConversationMessage? answer,
  }) {
    final user = AiConversationMessage(
      id: 'question',
      text: 'question',
      isUser: true,
      createdAt: date,
      agentTaskId: boundTask,
      agentTaskPending: boundTask != null,
      agentClarification: clarification == null
          ? null
          : {'task_id': boundTask, 'status': clarification},
    );
    return AiConversationRecord(
      id: 'chat',
      title: '',
      messages: [user, ?answer],
      createdAt: date,
      updatedAt: date,
    );
  }

  AiConversationMessage answer(String id) => AiConversationMessage(
    id: id,
    text: 'response',
    isUser: false,
    createdAt: date,
    parentMessageId: 'question',
    agentSnapshotId: 'snapshot-$id',
    agentProcessStatus: 'completed',
  );

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    revision = ValueNotifier(0);
    account = 'first@example.test';
    remote = null;
    delayedRead = null;
    interaction = null;
    taskReads = 0;
    snapshotReads = 0;
    store = ConversationSidebarStatusStore(
      accountOwner: () async => account,
      sessionRevision: revision,
      findTask: (_) async {
        taskReads++;
        return delayedRead == null ? remote : await delayedRead;
      },
      snapshotInteraction: (_, _) async {
        snapshotReads++;
        return interaction;
      },
    );
  });
  tearDown(() {
    store.dispose();
    revision.dispose();
  });

  test(
    'distinguishes actual pending interactions and intentional pause',
    () async {
      final pending = conversation(boundTask: taskId);
      remote = {'status': 'running'};
      await store.refresh([pending, pending]);
      expect(taskReads, 1);
      expect(store.statusFor(pending), SidebarConversationStatus.running);
      remote = {
        'status': 'waiting_for_user',
        'agent_snapshot_id': 'original',
        'remote_agent_turn': true,
      };
      interaction = 'user_questions';
      await store.refresh([pending]);
      await store.refresh([pending]);
      expect(snapshotReads, 1);
      expect(
        store.statusFor(pending),
        SidebarConversationStatus.waitingForAnswer,
      );
      expect(
        store.statusFor(
          conversation(boundTask: taskId, clarification: 'paused'),
        ),
        SidebarConversationStatus.paused,
      );
      final submitting = conversation(
        boundTask: taskId,
        clarification: 'submitting',
      );
      expect(store.statusFor(submitting), SidebarConversationStatus.running);
      await store.noteTaskStatus(taskId, 'paused');
      expect(store.statusFor(submitting), SidebarConversationStatus.paused);
      await store.noteTaskStatus(taskId, 'failed');
      expect(store.statusFor(submitting), isNull);
      await store.noteTaskStatus(taskId, 'awaiting_network_permission');
      expect(
        store.statusFor(pending),
        SidebarConversationStatus.waitingForConfirmation,
      );
      remote = {
        'status': 'succeeded',
        'agent_snapshot_id': 'legacy-card',
        'remote_agent_turn': true,
      };
      interaction = 'a2ui_action';
      await store.refresh([pending]);
      expect(
        store.statusFor(pending),
        SidebarConversationStatus.waitingForConfirmation,
      );
      remote = {
        'status': 'waiting_for_user',
        'agent_snapshot_id': 'ordinary-follow-up',
        'remote_agent_turn': true,
      };
      interaction = null;
      await store.refresh([pending]);
      expect(
        store.statusFor(pending),
        SidebarConversationStatus.waitingForConfirmation,
      );
      await store.noteTaskStatus(taskId, 'cancelled');
      expect(store.statusFor(pending), isNull);
    },
  );

  test(
    'unread is only set for new, selected and successfully completed results',
    () async {
      final first = answer('first');
      final oldChat = conversation(answer: first);
      final second = answer('second');
      final newChat = oldChat.appendAnswerVersion('question', second);
      await store.refresh([oldChat, newChat]);
      expect(taskReads, 0);
      expect(store.statusFor(oldChat), isNull);
      await store.markSeen(oldChat, first);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getKeys(), isEmpty);
      await store.recordCompleted(newChat, second);
      expect(store.statusFor(newChat), SidebarConversationStatus.completed);
      expect(store.statusFor(newChat.selectAnswerVersion(first.id)), isNull);
      await store.markSeen(oldChat, second);
      expect(store.statusFor(newChat), SidebarConversationStatus.completed);
      await store.markSeen(newChat, second);
      await store.recordCompleted(newChat, second);
      expect(store.statusFor(newChat), isNull);
    },
  );

  test(
    'an old pending binding is not eligible for a green completion',
    () async {
      final pending = conversation(boundTask: taskId);
      remote = {'status': 'succeeded'};
      await store.refresh([pending]);
      expect(store.statusFor(pending), isNull);
      await store.trackTask(taskId);
      expect(store.statusFor(pending), SidebarConversationStatus.completed);
      await store.noteTaskStatus(taskId, 'partially_completed');
      expect(store.statusFor(pending), isNull);
    },
  );

  test(
    'a delivered skill resolves its old wait and preserves a new task',
    () async {
      final waited = answer(
        'draft',
      ).copyWith(agentProcessStatus: 'waiting_for_user', agentTaskId: taskId);
      final draft = waited.copyWith(
        capabilityMetadata: {
          'type': 'draft',
          'kind': 'skill',
          'draft_id': 'draft-1',
        },
      );
      final committed = waited.copyWith(
        capabilityMetadata: {'type': 'skill', 'id': 'skill-1'},
      );
      final oldChat = conversation(
        boundTask: taskId,
        clarification: 'waiting_for_user',
        answer: draft,
      );
      await store.noteTaskStatus(
        taskId,
        'waiting_for_user',
        interruptType: 'user_questions',
      );
      await store.refresh([oldChat]);
      expect(taskReads, 0);
      expect(store.statusFor(oldChat), isNull);
      await store.recordCompleted(oldChat, draft);
      expect(store.statusFor(oldChat), SidebarConversationStatus.completed);
      final afterSave = conversation(boundTask: taskId, answer: committed);
      await store.markSeen(afterSave, committed);
      expect(store.statusFor(oldChat), isNull);
      expect(store.statusFor(afterSave), isNull);

      final regenerated = conversation(
        boundTask: 'new-task',
        answer: committed,
      );
      remote = {'status': 'running'};
      await store.refresh([regenerated]);
      expect(taskReads, 1);
      expect(store.statusFor(regenerated), SidebarConversationStatus.running);

      // Waiting on a real question, failed generation, and a partial output
      // with old draft metadata keep their own outcomes.
      for (final pendingAnswer in [
        waited,
        waited.copyWith(
          capabilityMetadata: {
            'type': 'draft',
            'draft_id': 'draft-1',
            'kind': 'plugin',
          },
        ),
        draft.copyWith(isIncomplete: true),
        draft.copyWith(agentProcessStatus: 'failed'),
      ]) {
        final pending = conversation(boundTask: taskId, answer: pendingAnswer);
        await store.recordCompleted(pending, pendingAnswer);
        expect(
          store.statusFor(pending),
          SidebarConversationStatus.waitingForAnswer,
        );
      }
    },
  );

  test('ignores late task reads after an account switch', () async {
    final pending = conversation(boundTask: taskId);
    await store.trackTask(taskId);
    final lateTask = Completer<Map<String, dynamic>?>();
    delayedRead = lateTask.future;
    final lookup = store.refresh([pending]);
    await Future<void>.delayed(Duration.zero);
    account = 'second@example.test';
    revision.value++;
    lateTask.complete({'status': 'succeeded'});
    await lookup;
    delayedRead = null;
    remote = {'status': 'succeeded'};
    await store.refresh([pending]);
    expect(store.statusFor(pending), isNull);
    account = 'first@example.test';
    revision.value++;
    await store.refresh([pending]);
    expect(store.statusFor(pending), SidebarConversationStatus.completed);
  });
}
