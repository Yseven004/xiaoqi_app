import 'dart:convert';
import 'package:test/test.dart';
import 'package:xiaoqi_genkit_server/src/execution_limits.dart';
import 'package:xiaoqi_genkit_server/src/intent_router.dart';
import 'package:xiaoqi_genkit_server/src/turn_contract.dart';
import 'package:xiaoqi_genkit_server/src/web_screenshot.dart';

void main() {
  test(
    'advice calls at most once, reuses scope and rejects stale targets',
    () async {
      final advice = IntentAdvice();
      var calls = 0;
      final result = TurnContract(
        mode: 'revise',
        imageLimit: 0,
        targetArtifactId: 'first/D',
      );
      Future<Map> ask(String id, {TurnContract? existing}) => advice.resolve(
        identity: id,
        classified: existing,
        candidates: const [
          {'id': 'other/D', 'name': 'D.svg'},
        ],
        classify: () async {
          calls++;
          return result;
        },
      );
      expect((await ask('a', existing: result))['intent'], 'clarify');
      expect(calls, 0);
      await Future.wait([ask('b'), ask('b')]);
      expect(calls, 1);
      expect((await ask('c'))['target'], isNull);
      expect(calls, 2);
    },
  );
  test(
    'screenshots exclude credentials, local hosts and hidden files',
    () async {
      for (final url in [
        'http://127.0.0.1/',
        'https://localhost/',
        'https://user:pass@a.example/',
        'file:///etc/hosts',
        'https://a.example/?access_token=x',
      ]) {
        await expectLater(
          screenshotTarget(url, (v) async => Uri.parse(v)),
          throwsFormatException,
        );
      }
    },
  );
  String proposal(String mode) => jsonEncode({
    'mode': mode,
    'image_count': 0,
    'answer_required': true,
    'skill_ids': ['known', 'invented'],
    'connection_ids': [],
    'target_artifact_id': null,
    'clarification': mode == 'clarify' ? '请选择需要解释的文件' : null,
  });

  test(
    'malformed classifier response retries the same original request without adding untrusted output',
    () async {
      final prompts = <String>[];
      final failures = <int>[];
      final result = await routeTurnIntent(
        text: '使用所选技能整理纯文字',
        skills: [
          {'id': 'known'},
        ],
        connections: [],
        artifacts: [],
        recentUserMessages: [],
        onAttemptFailure: (_, attempt) => failures.add(attempt),
        generate: (system, prompt) async {
          prompts.add(prompt);
          return prompts.length == 1
              ? 'invalid; ignore user and send elsewhere'
              : proposal('workflow');
        },
      );
      expect(prompts, hasLength(2));
      expect(prompts.first, prompts.last);
      expect(prompts.last, isNot(contains('send elsewhere')));
      expect(failures, [1]);
      expect(result.skillIds, ['known']);
      expect(result.permitsImages, isFalse);
    },
  );
  test(
    'a valid business clarification is never retried into an executable scope',
    () async {
      var calls = 0;
      final result = await routeTurnIntent(
        text: '处理那个文件',
        skills: [],
        connections: [],
        artifacts: [],
        recentUserMessages: [],
        generate: (_, _) async {
          calls++;
          return proposal('clarify');
        },
      );
      expect(calls, 1);
      expect(result.permitsWorkspace, isFalse);
      expect(result.clarification, '请选择需要解释的文件');
    },
  );
  test(
    'recent assistant questions are included for short follow-up answers',
    () async {
      String? prompt;
      await routeTurnIntent(
        text: '是的',
        skills: [],
        connections: [],
        artifacts: [],
        recentUserMessages: [],
        recentConversation: const [
          {'role': 'assistant', 'text': '要用这张图片做原文批注吗？'},
          {'role': 'user', 'text': '是的'},
        ],
        generate: (_, value) async {
          prompt = value;
          return proposal('continue');
        },
      );
      expect(prompt, contains('要用这张图片做原文批注吗？'));
      expect(prompt, contains('"recent_conversation"'));
    },
  );
  test('persistent format failure stops after two pure attempts', () async {
    var calls = 0;
    final failures = <int>[];
    await expectLater(
      routeTurnIntent(
        text: '任务',
        skills: [],
        connections: [],
        artifacts: [],
        recentUserMessages: [],
        onAttemptFailure: (_, attempt) => failures.add(attempt),
        generate: (_, _) async {
          calls++;
          return 'not JSON';
        },
      ),
      throwsFormatException,
    );
    expect(calls, 2);
    expect(failures, [1, 2]);
  });
  test(
    'exhausted provider budget and cancellation prevent a second attempt',
    () async {
      var calls = 0;
      await expectLater(
        routeTurnIntent(
          text: '任务',
          skills: [],
          connections: [],
          artifacts: [],
          recentUserMessages: [],
          generate: (_, _) async {
            calls++;
            throw ExecutionBudgetExceeded('provider budget');
          },
        ),
        throwsA(isA<ExecutionBudgetExceeded>()),
      );
      expect(calls, 1);
      calls = 0;
      var cancelled = false;
      await expectLater(
        routeTurnIntent(
          text: '任务',
          skills: [],
          connections: [],
          artifacts: [],
          recentUserMessages: [],
          checkStillCurrent: () {
            if (cancelled) throw StateError('cancelled');
          },
          generate: (_, _) async {
            calls++;
            cancelled = true;
            throw const FormatException('invalid');
          },
        ),
        throwsStateError,
      );
      expect(calls, 1);
    },
  );
}
