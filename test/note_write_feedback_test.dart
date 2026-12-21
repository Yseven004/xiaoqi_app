import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xiaoqi_app/features/capabilities/presentation/skill_presentation.dart';
import 'package:xiaoqi_app/widgets/conversation_note_action.dart';
import 'package:xiaoqi_app/widgets/note_write_feedback.dart';

void main() {
  test('only actual note content operations can confirm a write', () {
    for (final action in ['create', 'append', 'draw', 'format', 'edit_table']) {
      expect(isNoteContentWrite({'action': action}), isTrue);
    }
    for (final action in [
      'search',
      'notebooks',
      'read',
      'authorize',
      'set_cover',
    ]) {
      expect(isNoteContentWrite({'action': action}), isFalse);
    }
    expect(requestsNoteEdit('帮我记一下这个知识点'), isTrue);
    expect(requestsNoteEdit('如何记笔记？'), isFalse);
  });

  testWidgets(
    'a confirmed write replaces the notebook for exactly one second',
    (tester) async {
      final feedback = NoteWriteFeedback();
      addTearDown(feedback.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: NoteFeedbackScope(
            conversation: 'chat',
            notifier: feedback,
            child: const Center(child: NotebookStatusIcon(size: 24)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final book = find.byType(CapabilityArtwork);
      final tick = find.byIcon(Icons.check_rounded);
      expect(book, findsOneWidget);
      final center = tester.getCenter(book);
      final original = tester.element(book);
      feedback.beginAgent(1, 'chat');
      await tester.pump();
      await tester.pump(const Duration(seconds: 10));
      expect(tester.binding.hasScheduledFrame, isTrue);
      expect(find.bySemanticsLabel('正在记笔记'), findsOneWidget);
      expect(tester.getCenter(book), center);
      expect(tester.element(book), same(original));
      feedback.finishAgentExcerpt(1, {'ok': true, 'status': 'completed'});
      await tester.pump();
      expect(book, findsNothing);
      expect(tester.getCenter(tick), center);
      await tester.pump(const Duration(milliseconds: 999));
      expect(tick, findsOneWidget);
      await tester.pump(const Duration(milliseconds: 1));
      expect(tick, findsNothing);
      expect(tester.getCenter(book), center);
      expect(tester.element(book), same(original));
    },
  );

  testWidgets(
    'cancellation, old completions and account changes cannot show success',
    (tester) async {
      final feedback = NoteWriteFeedback();
      addTearDown(feedback.dispose);
      feedback.beginAgent(1, 'first');
      feedback.beginAgent(2, 'second');
      feedback.finishAgent(1, saved: true);
      expect(feedback.phase('first'), NoteWritePhase.idle);
      expect(feedback.phase('second'), NoteWritePhase.writing);
      feedback.cancelAgent();
      feedback.finishAgent(2, saved: true);
      expect(feedback.phase('second'), NoteWritePhase.idle);
      final excerpt = feedback.beginExcerpt('second');
      feedback.beginAgent(3, 'second');
      feedback.finishExcerpt(excerpt);
      expect(feedback.phase('second'), NoteWritePhase.writing);
      feedback.finishAgent(3, saved: true);
      await tester.pump(const Duration(milliseconds: 700));
      feedback.beginAgent(4, 'second');
      await tester.pump(const Duration(milliseconds: 400));
      expect(feedback.phase('second'), NoteWritePhase.writing);
      feedback.reset();
      feedback.finishAgent(4, saved: true);
      expect(feedback.phase('second'), NoteWritePhase.idle);
      for (final flag in ['replayed', 'alreadyCaptured']) {
        feedback.beginAgent(5, 'second');
        feedback.finishAgentExcerpt(5, {
          'ok': true,
          'status': 'completed',
          flag: true,
        });
        expect(feedback.phase('second'), NoteWritePhase.idle);
      }
    },
  );

  testWidgets('reduced motion keeps the busy indication without a ticker', (
    tester,
  ) async {
    final feedback = NoteWriteFeedback()..beginAgent(1, 'reader');
    addTearDown(feedback.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: NoteFeedbackScope(
            conversation: 'reader',
            notifier: feedback,
            child: const Center(child: NotebookStatusIcon(size: 20)),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('正在记笔记'), findsOneWidget);
    expect(tester.binding.hasScheduledFrame, isFalse);
    feedback.finishAgent(1);
    await tester.pump();
    expect(find.bySemanticsLabel('正在记笔记'), findsNothing);
    expect(find.byIcon(Icons.check_rounded), findsNothing);
  });
}
