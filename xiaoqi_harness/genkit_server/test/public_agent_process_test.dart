import 'dart:async';
import 'dart:convert';

import 'package:genkit/genkit.dart';
import 'package:test/test.dart';
import 'package:xiaoqi_genkit_server/src/agent_presentation_middleware.dart';
import 'package:xiaoqi_genkit_server/src/public_agent_process.dart';

void main() {
  test('book search keeps its public tool identity and status', () {
    final process = PublicAgentProcess('book-turn');
    final started = process.add({
      'type': 'tool_started',
      'tool': 'tools/find_book_material',
    });
    expect(started?['tool'], 'find_book_material');
    expect(started?['text'], '正在网上找书');
    final stopped = process.add({
      'type': 'tool_cancelled',
      'tool': 'find_book_material',
    });
    expect(stopped?['step_id'], started?['step_id']);
    expect(stopped?['status'], 'stopped');
    expect(stopped?['text'], '网上找书已停止');
  });

  test(
    'cancellation is recorded as stopped instead of a tool failure',
    () async {
      final process = PublicAgentProcess('turn');
      final cancellation = CancellationController();
      final middleware = AgentPresentationMiddleware(
        preparing: true,
        onEvent: process.add,
      );
      await expectLater(
        middleware.tool(
          ToolRequestPart(
            toolRequest: ToolRequest(name: 'web_search', input: {}),
          ),
          ActionFnArg<void, dynamic, void>(cancel: cancellation.token),
          (_, _) async {
            cancellation.cancel('user stopped');
            throw StateError('cancelled');
          },
        ),
        throwsStateError,
      );
      expect(process.rows.single['status'], 'stopped');
    },
  );
  test(
    'provider reasoning is private, verified skill identity and commentary retain order',
    () {
      final process = PublicAgentProcess('turn');
      expect(
        process.add({
          'type': 'reasoning_update',
          'source': 'model_reasoning',
          'text': 'plain private thoughts',
        }),
        isNull,
      );
      process.add({'type': 'public_commentary', 'text': '我会用站会整理提取阻塞。'});
      runZoned(() {
        process.add({
          'type': 'tool_requested',
          'tool': 'use_skill',
          'source': 'model_tool',
          'tool_ref': 'call-1',
        });
        process.add({
          'type': 'tool_started',
          'tool': 'use_skill',
          'capability_id': 'standup',
          'capability_name': '站会整理',
        });
        process.add({'type': 'tool_succeeded', 'tool': 'use_skill'});
      }, zoneValues: {publicProcessInvocation: Object()});
      expect(process.rows.map((row) => row['kind']), ['commentary', 'event']);
      expect(process.rows.last, containsPair('status', 'completed'));
      expect(process.rows.last, containsPair('source', 'model_tool'));
      expect(process.rows.last, containsPair('capability_kind', 'skill'));
      expect(process.rows.last, containsPair('capability_name', '站会整理'));
      expect(process.rows.last, containsPair('tool_ref', 'call-1'));
    },
  );

  test(
    'restored attempts reuse tool references and verified host preloads',
    () {
      final first = PublicAgentProcess('first');
      const host = {
        'tool': 'use_skill',
        'source': 'host_preload',
        'capability_id': 'standup',
        'version_id': '1',
        'capability_name': '站会整理',
      };
      first.add({...host, 'type': 'tool_started'});
      first.add({...host, 'type': 'tool_succeeded'});
      first.add({'type': 'public_commentary', 'text': '请确认选项。'});
      runZoned(() {
        first.add({
          'type': 'tool_requested',
          'tool': 'ask_user',
          'source': 'model_tool',
          'tool_ref': 'q1',
        });
        first.add({
          'type': 'tool_returned',
          'tool': 'ask_user',
          'status': 'waiting',
        });
      }, zoneValues: {publicProcessInvocation: Object()});
      final resumed = PublicAgentProcess(
        'next',
        restored: [
          ...first.rows,
          {'kind': 'reasoning', 'type': 'reasoning_update', 'text': 'private'},
        ],
      );
      resumed.add({...host, 'type': 'tool_started'});
      resumed.add({...host, 'type': 'tool_succeeded'});
      resumed.acknowledgeResponses(['q1']);
      expect(
        resumed.rows.map((r) => r['step_id']),
        first.rows.map((r) => r['step_id']),
      );
      expect(resumed.rows.last['text'], '已回答');
      resumed.add({'type': 'tool_started', 'tool': 'web_search'});
      expect(resumed.rows.last['sequence'], 4);
    },
  );

  test(
    'concurrent identical tools keep separate identities and exact results',
    () async {
      final process = PublicAgentProcess('turn');
      final first = Completer<void>();
      final second = Completer<void>();
      Future<void> call(Completer<void> gate, int count) => runZoned(() async {
        process.add({'type': 'tool_requested', 'tool': 'web_search'});
        process.add({'type': 'tool_started', 'tool': 'web_search'});
        await gate.future;
        process.add({
          'type': 'tool_succeeded',
          'tool': 'web_search',
          'source_count': count,
          'result': 'secret',
          'script_path': '/workspace/private',
        });
        process.add({
          'type': 'tool_returned',
          'tool': 'web_search',
          'status': 'completed',
        });
      }, zoneValues: {publicProcessInvocation: Object()});
      final calls = [call(first, 2), call(second, 5)];
      final ids = process.rows.map((row) => row['step_id']).toList();
      final runningSnapshot = process.rows;
      second.complete();
      await Future<void>.delayed(Duration.zero);
      first.complete();
      await Future.wait(calls);
      expect(process.rows.map((row) => row['step_id']), ids);
      expect(process.rows.map((row) => row['source_count']), [2, 5]);
      expect(process.rows.map((row) => row['text']), [
        '搜索到 2 个网页',
        '搜索到 5 个网页',
      ]);
      expect(runningSnapshot.first['status'], 'running');
      expect(jsonEncode(process.rows), isNot(contains('secret')));
      expect(jsonEncode(process.rows), isNot(contains('script_path')));
    },
  );

  test(
    'all rows survive, and terminal states never imply unverified success',
    () {
      final process = PublicAgentProcess('turn');
      for (var index = 0; index < 60; index++) {
        process.add({'type': 'tool_started', 'tool': 'web_search'});
        process.add({
          'type': 'tool_succeeded',
          'tool': 'web_search',
          'source_count': index,
        });
      }
      process.add({'type': 'tool_started', 'tool': 'execute_python'});
      process.finish('completed');
      expect(process.rows, hasLength(61));
      expect(process.rows.last['status'], 'incomplete');
      expect(process.rows.last['text'], isNot(startsWith('正在')));
      expect(process.rows.first['sequence'], 1);
      expect(process.rows.last['sequence'], 61);
    },
  );

  test('failed and skipped evidence beats generic successful tool return', () {
    final process = PublicAgentProcess('turn');
    runZoned(() {
      process.add({'type': 'tool_requested', 'tool': 'web_search'});
      process.add({'type': 'tool_skipped', 'tool': 'web_search'});
      process.add({
        'type': 'tool_returned',
        'tool': 'web_search',
        'status': 'completed',
      });
    }, zoneValues: {publicProcessInvocation: Object()});
    expect(process.rows.single['status'], 'skipped');
    process.add({'type': 'tool_started', 'tool': 'execute_python'});
    process.finish('stopped');
    expect(process.rows.last['status'], 'stopped');
  });

  test(
    'middleware correlates nested runtime evidence and reports thrown failures',
    () async {
      final process = PublicAgentProcess('turn');
      final middleware = AgentPresentationMiddleware(
        preparing: true,
        onEvent: process.add,
      );
      final request = ToolRequestPart(
        toolRequest: ToolRequest(name: 'web_search', input: {}),
      );
      await middleware.tool(request, ActionFnArg<void, dynamic, void>(), (
        _,
        _,
      ) async {
        process.add({'type': 'tool_started', 'tool': 'web_search'});
        process.add({
          'type': 'tool_failed',
          'tool': 'web_search',
          'message': 'private failure',
        });
        return ToolResult.response('{}');
      });
      expect(process.rows, hasLength(1));
      expect(process.rows.single['status'], 'failed');
      await expectLater(
        middleware.tool(
          request,
          ActionFnArg<void, dynamic, void>(),
          (_, _) async => throw StateError('private error'),
        ),
        throwsStateError,
      );
      expect(process.rows, hasLength(2));
      expect(process.rows.last['status'], 'failed');
      expect(jsonEncode(process.rows), isNot(contains('private')));
    },
  );
}
