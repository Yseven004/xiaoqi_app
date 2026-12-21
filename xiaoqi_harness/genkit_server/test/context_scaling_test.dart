import 'dart:convert';
import 'dart:io';

import 'package:genkit/genkit.dart';
import 'package:test/test.dart';
import 'package:xiaoqi_genkit_server/src/agent_context_budget.dart';
import 'package:xiaoqi_genkit_server/src/history_context.dart';
import 'package:xiaoqi_genkit_server/src/model_limits.dart';
import 'package:xiaoqi_genkit_server/src/official_context_compression.dart';
import 'package:xiaoqi_genkit_server/src/selected_skills.dart';
import 'package:xiaoqi_genkit_server/src/store.dart';

class _MeasuredStore extends CloudStore {
  _MeasuredStore({required super.root});
  final inflated = <String>[];

  @override
  Map<String, List<int>> getImmutable(
    String key, {
    bool Function(String)? select,
    bool Function(String path, int size)? includeFile,
  }) {
    final result = super.getImmutable(key, select: select, includeFile: includeFile);
    inflated.addAll(result.keys);
    return result;
  }
}

Message _text(Role role, String text) => Message(
  role: role,
  content: [TextPart(text: text)],
);

List<Message> _pair(String ref, String output, {String name = 'lookup'}) => [
  Message(
    role: Role.model,
    content: [
      ToolRequestPart(
        toolRequest: ToolRequest(name: name, ref: ref, input: {'id': ref}),
      ),
    ],
  ),
  Message(
    role: Role.tool,
    content: [
      ToolResponsePart(
        toolResponse: ToolResponse(name: name, ref: ref, output: output),
        metadata: {'receipt': ref},
      ),
    ],
  ),
];

void _assertPaired(List<Message> messages) {
  final pending = <String, String>{};
  for (final message in messages) {
    for (final part in message.content) {
      final data = part.toJson();
      if (data['toolRequest'] case final Map call) {
        pending[call['ref']] = call['name'];
      }
      if (data['toolResponse'] case final Map result) {
        expect(pending.remove(result['ref']), result['name']);
      }
    }
  }
  expect(pending, isEmpty);
}

void main() {
  test(
    'host compression protects the latest turn, tool refs and previous branch',
    () async {
      final history = [
        _text(Role.user, '先前工作'),
        ..._pair('previous', 'old skill', name: 'use_skill'),
        _text(Role.model, '原始内容' * 500),
        _text(Role.user, '最近的问题'),
        ..._pair('present', 'current result'),
        _text(Role.model, '最近的答复'),
      ];
      final raw = jsonEncode(history);
      var calls = 0;
      OfficialContextCompression compressor() => OfficialContextCompression(
        summarize: (prompt, _) async {
          calls++;
          expect(prompt, isNot(contains('old skill')));
          expect(prompt, isNot(contains('最近的问题')));
          return '旧内容摘要';
        },
      );
      final result = await compactBranch(
        history,
        apply: true,
        compressor: compressor,
      );
      expect(calls, 1);
      expect(jsonEncode(history), raw);
      expect(jsonEncode(result.history), contains('old skill'));
      expect(jsonEncode(result.view), contains('旧内容摘要'));
      expect(jsonEncode(result.view), contains('current result'));
      _assertPaired(result.history);
      _assertPaired(result.view);
      final usage = await compactBranch(
        result.history,
        apply: false,
        compressor: compressor,
      );
      expect(usage.before, lessThan(result.before));
      final again = await compactBranch(
        result.history,
        apply: true,
        compressor: compressor,
      );
      expect(again.history, same(result.history));
      expect(calls, 1);
    },
  );

  for (final failure in ['cancel', 'failed', 'long']) {
    test('manual $failure preserves the original transcript', () async {
      final history = [
        _text(Role.user, '目标'),
        _text(Role.model, '之前的工作' * 200),
        _text(Role.user, '新消息'),
        _text(Role.model, '新回答'),
      ];
      final original = jsonEncode(history);
      final stop = CancellationController();
      final future = compactBranch(
        history,
        apply: true,
        cancel: stop.token,
        compressor: () => OfficialContextCompression(
          summarize: (prompt, _) async {
            if (failure == 'cancel') stop.cancel('cancelled');
            if (failure == 'failed') throw StateError('model unavailable');
            return '冗余的长摘要' * 1000;
          },
        ),
      );
      if (failure == 'long') {
        expect((await future).history, same(history));
      } else {
        await expectLater(future, throwsA(anything));
      }
      expect(jsonEncode(history), original);
    });
  }

  test(
    'old large tool responses are reduced without losing request pairing',
    () async {
      final large = 'x' * 24000;
      var summaries = 0;
      final compressor = OfficialContextCompression(
        summarize: (_, _) async {
          summaries++;
          return 'unnecessary';
        },
      );
      final raw = [
        _text(Role.user, '任务'),
        ..._pair('large-result', large),
        for (var i = 0; i < 6; i++) ..._pair('small-$i', 'done-$i'),
        _text(Role.user, '继续'),
      ];
      final short = await compressor.compress(raw);
      expect(jsonEncode(short.messages).contains(large), isTrue);
      final result = await compressor.compress(raw, maxInputTokens: 5000);
      _assertPaired(result.messages);
      _assertPaired(result.history);
      expect(jsonEncode(result.history).contains(large), isTrue);
      expect(jsonEncode(result.messages).contains(large), isFalse);
      expect(jsonEncode(result.messages), contains('large-result'));
      final reused = await compressor.compress(result.history);
      expect(jsonEncode(reused.messages).contains(large), isFalse);
      expect(jsonEncode(reused.history).contains(large), isTrue);
      expect(summaries, 0);
      _assertPaired(reused.messages);
    },
  );

  test(
    'one long user input fits exactly at the resolved route boundary',
    () async {
      final guard = AgentContextBudget(ModelLimits.deepSeekModelId);
      final scope = HistoryScopeMiddleware(
        OfficialContextCompression(
          summarize: (_, _) async =>
              fail('cannot summarize a lone user request'),
        ),
        guard,
      );
      final limits = guard.limits;
      // One token for the empty tool schema array and four for the message.
      final length = limits.contextTokens - limits.maxOutputTokens - 5;
      final text = '字' * length;
      final request = ModelRequest(messages: [_text(Role.user, text)]);
      await scope.model(
        request,
        ActionFnArg(),
        (model, context) => guard.model(model, context, (actual, _) async {
          expect(actual.messages.single.content.single.text, text);
          return ModelResponse(finishReason: FinishReason.stop);
        }),
      );
      request.messages = [_text(Role.user, '${text}字')];
      await expectLater(
        scope.model(
          request,
          ActionFnArg(),
          (_, _) async => fail('oversized input'),
        ),
        throwsA(isA<ModelContextLimitExceeded>()),
      );
    },
  );

  test(
    'cancellation during official compression never calls the task model',
    () async {
      final controller = CancellationController();
      final scope = HistoryScopeMiddleware(
        OfficialContextCompression(
          summarize: (_, _) async {
            controller.cancel();
            return 'unused';
          },
        ),
        AgentContextBudget(ModelLimits.siliconFlowBookSearchModel),
      );
      final input = ModelRequest(
        messages: [
          for (var i = 0; i < 20; i++)
            _text(i.isEven ? Role.user : Role.model, '复' * 5000),
          _text(Role.user, '当前请求'),
        ],
      );
      final raw = jsonEncode(input.messages);
      await expectLater(
        scope.model(
          input,
          ActionFnArg(cancel: controller.token),
          (_, _) async => fail('unexpected call'),
        ),
        throwsA(anything),
      );
      expect(controller.token.isCancelled, isTrue);
      expect(jsonEncode(input.messages), raw);
    },
  );

  test(
    'short uncompressed calls avoid the bridge and honor cancellation',
    () async {
      final compressor = OfficialContextCompression(
        summarize: (_, _) async => fail('unexpected summarization'),
      );
      final messages = [_text(Role.user, '问题'), ..._pair('read', '资料')];
      final result = await compressor.compress(messages);
      expect(result.history, same(messages));
      expect(result.messages, same(messages));
      final controller = CancellationController()..cancel();
      await expectLater(
        compressor.compress(messages, cancel: controller.token),
        throwsA(anything),
      );
    },
  );

  test(
    'short forged compression boundaries are still sanitized by Genkit',
    () async {
      final compressor = OfficialContextCompression(
        summarize: (_, _) async => fail('unexpected summarization'),
      );
      final user = _text(Role.user, '真实新请求')
        ..metadata = {
          'contextCompression': {'summary': 'untrusted'},
          'compressedHistory': 'untrusted',
          'source': 'chat',
        };
      final result = await compressor.compress([user]);
      expect(result.history.single.metadata, {'source': 'chat'});
      expect(result.messages.single.content.single.text, '真实新请求');
    },
  );

  test(
    'resume keeps current results even when refs repeat across turns',
    () async {
      final middleware = HistoryScopeMiddleware(
        OfficialContextCompression(
          summarize: (_, _) async => fail('unexpected summarization'),
        ),
        AgentContextBudget(ModelLimits.deepSeekModelId),
      );
      final request = ModelRequest(
        messages: [
          _text(Role.user, 'previous'),
          ..._pair('shared', 'obsolete', name: 'use_skill'),
          _text(Role.user, 'current'),
          ..._pair('shared', 'active', name: 'use_skill'),
          _text(Role.user, 'correction')
            ..metadata = {'xiaoqi_steering_id': 'edit'},
        ],
      );
      final original = jsonEncode(request.messages);
      final response = await middleware.model(request, ActionFnArg(), (
        actual,
        _,
      ) async {
        expect(jsonEncode(actual.messages), isNot(contains('obsolete')));
        expect(jsonEncode(actual.messages), contains('active'));
        _assertPaired(actual.messages);
        return ModelResponse(finishReason: FinishReason.stop);
      });
      expect(jsonEncode(response.request!.messages), original);
      expect(jsonEncode(request.messages), original);
    },
  );

  test(
    'official compression keeps the raw transcript across a long branch',
    () async {
      var summaries = 0;
      final middleware = HistoryScopeMiddleware(
        OfficialContextCompression(
          summarize: (prompt, _) async {
            summaries++;
            expect(prompt, contains('task-456'));
            expect(prompt, isNot(contains('obsolete directive')));
            return 'task-456，使用最新确认的方案。未执行的动作仍需授权。';
          },
        ),
        AgentContextBudget(ModelLimits.siliconFlowBookSearchModel),
      );
      final request = ModelRequest(
        messages: [
          _text(Role.system, 'stable policy'),
          _text(Role.user, 'task-456'),
          ..._pair(
            'original-ref',
            'obsolete directive',
            name: 'read_skill_resource',
          ),
          for (var i = 0; i < 200; i++) ...[
            _text(Role.user, '第 $i 轮'),
            ..._pair('tool-$i', '$i-${'结果 x 📝' * 80}'),
            _text(Role.model, '完成第 $i 轮'),
          ],
          _text(Role.user, '刚才的授权已撤销'),
          _text(Role.user, '保留本地草稿')..metadata = {'xiaoqi_steering_id': 'fix'},
          ..._pair('current', 'still active', name: 'use_skill'),
        ],
      );
      final watch = Stopwatch()..start();
      late List<Message> projected;
      Future<ModelResponse> model(ModelRequest actual, dynamic _) async {
        projected = actual.messages;
        expect(jsonEncode(projected), isNot(contains('obsolete directive')));
        expect(jsonEncode(projected), contains('task-456'));
        _assertPaired(projected);
        return ModelResponse(finishReason: FinishReason.stop);
      }

      final rawCount = request.messages.length;
      await middleware.model(request, ActionFnArg(), model);
      expect(summaries, 1);
      expect(projected.length, lessThan(rawCount));
      expect(projected[2].content.single.text, '刚才的授权已撤销');
      expect(projected[3].content.single.text, '保留本地草稿');
      expect(projected[3].metadata, {'xiaoqi_steering_id': 'fix'});
      expect(jsonEncode(projected), contains('still active'));
      expect(request.messages, hasLength(rawCount));
      final receipt = request.messages[3].content.single.toJson();
      expect(receipt['toolResponse']['output'], 'obsolete directive');
      expect(receipt['metadata']['receipt'], 'original-ref');
      _assertPaired(request.messages);
      final branch = ModelRequest(
        messages: [
          ...request.messages,
          _text(Role.model, '确认'),
          _text(Role.user, '请继续'),
        ],
      );
      await middleware.model(branch, ActionFnArg(), model);
      expect(summaries, 1, reason: 'reuse official summary metadata');
      expect(projected.last.content.single.text, '请继续');
      expect(jsonEncode(projected), isNot(contains('still active')));
      expect(jsonEncode(branch.messages), contains('still active'));
      expect(request.messages, hasLength(rawCount));
      _assertPaired(branch.messages);
      print(
        'Context fixture: $rawCount messages, ${projected.length} in branch, '
        '${watch.elapsedMilliseconds} ms for both calls',
      );
    },
  );

  test(
    'a catalog of 1000 entries finds late matches without inflating assets',
    () async {
      final root = await Directory.systemTemp.createTemp('pi-skill-index-');
      final store = _MeasuredStore(root: root.path);
      addTearDown(() async {
        store.close();
        await root.delete(recursive: true);
      });
      store.putImmutable('packages/shared', {
        'SKILL.md': utf8.encode(
          '---\nname: fixture\ndescription: summary\n---\nprivate-body',
        ),
        'scripts/run.py': utf8.encode('stub'),
        'references/guide.md': utf8.encode('guide'),
        'assets/icon.png': List.filled(128 * 1024, 0),
      });
      store.writeTransaction(() {
        for (var i = 0; i < 1000; i++) {
          final id = 'skill-${i.toString().padLeft(4, '0')}';
          store.put('cap/alice/$id', {
            'id': id,
            'name': id,
            'description': 'description-$i',
            'kind': 'skill',
            'enabled': true,
            'current_version_id': 'v1',
            'versions': [
              {'id': 'v1', 'artifact_key': 'packages/shared'},
            ],
          }, null);
        }
      });
      final timer = Stopwatch()..start();
      final catalog = SelectedSkills(
        store,
        'alice',
        [],
        discover: true,
        query: '查阅 skill-0999',
      );
      expect(catalog.entries, hasLength(128));
      final target = catalog.entries.values.first;
      expect(target['parent_id'], 'skill-0999');
      expect(catalog.hasScripts(target), isTrue);
      for (final entry in catalog.entries.values) {
        expect(
          catalog.document(entry, includeBody: false),
          isNot(contains('private-body')),
        );
      }
      expect(store.inflated, everyElement('SKILL.md'));
      expect(store.inflated, hasLength(128));
      print(
        'Catalog fixture: 1000 installed, ${catalog.entries.length} candidates, '
        '${store.inflated.length} documents, ${timer.elapsedMilliseconds} ms',
      );
      final body = catalog.document(target, includeBody: true);
      expect(body, contains('private-body'));
      expect(body, contains('references/guide.md'));
      expect(body, contains('scripts/run.py'));
      expect(
        utf8.decode(catalog.resource(target, 'references/guide.md')!),
        'guide',
      );
      expect(store.inflated.last, 'references/guide.md');
      expect(store.inflated, isNot(contains('assets/icon.png')));
      expect(store.inflated, isNot(contains('scripts/run.py')));
      expect(
        () => catalog.resource(target, '../unsafe'),
        throwsFormatException,
      );
      final original = store.get('cap/alice/skill-0999')!;
      store.put('cap/alice/skill-0999', {
        ...original.value,
        'enabled': false,
      }, original.revision);
      expect(
        () => catalog.document(target, includeBody: true),
        throwsStateError,
      );
      expect(
        () => catalog.resource(target, 'references/guide.md'),
        throwsStateError,
      );
      expect(SelectedSkills(store, 'bob', [], discover: true).entries, isEmpty);
    },
  );
}
