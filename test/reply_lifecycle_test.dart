import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:xiaoqi_app/config/release.dart';
import 'package:xiaoqi_app/features/capabilities/data/capability_cloud_sync.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xiaoqi_app/features/ai_study_annotation/data/ai_conversation_history.dart';
import 'package:xiaoqi_app/features/ai_study_annotation/domain/ai_chat_process.dart';
import 'package:xiaoqi_app/features/ai_study_annotation/domain/reply_lifecycle.dart';
import 'package:xiaoqi_app/features/capabilities/presentation/skills_plugins_composer_controls.dart';
import 'package:xiaoqi_app/pages/home_page.dart'
    show ReplyComposerButton, savedAgentProcessSummary;
import 'package:xiaoqi_app/widgets/reply_activity.dart';
import 'package:xiaoqi_app/widgets/reply_markdown_theme.dart';

final now = DateTime.utc(2026, 12, 17);
AiConversationMessage question(String id, {String? task}) =>
    AiConversationMessage(
      id: id,
      text: '马斯克的第一性原理',
      isUser: true,
      createdAt: now,
      agentTaskId: task,
      agentTaskPending: task != null,
    );
AiConversationMessage answer(
  String id, {
  String status = 'completed',
  String text = '第一段',
  String? snapshot,
}) => AiConversationMessage(
  id: id,
  text: text,
  isUser: false,
  createdAt: now,
  agentSnapshotId: snapshot,
  agentProcessStatus: status,
  isIncomplete: status != 'completed',
);
AiConversationRecord conversation(List<AiConversationMessage> path) =>
    AiConversationRecord(
      id: 'thread',
      title: '例子',
      messages: path,
      createdAt: now,
      updatedAt: now,
    );

void main() {
  test(
    'attachment-only answers survive replay and stay scoped to their task',
    () {
      const image = {'id': 'cover', 'media_type': 'image/png'};
      final files = replyArtifacts(
        't',
        [
          null,
          {
            'task_id': 'previous',
            'artifacts': [
              {'id': 'old'},
            ],
          },
          {
            'task_id': 't',
            'artifacts': [
              image,
              {'id': 'other', 'task_id': 'not-t'},
              {'id': 'secret', 'internal': true},
              {'id': 'report', 'media_type': 'application/pdf'},
            ],
          },
        ],
        delivered: [
          image,
          {'id': 'diagram', 'media_type': 'image/png', 'image_offset': 5},
        ],
        imageOffset: 2,
      );
      final msg = answer('a', text: '').copyWith(
        outputArtifacts: files,
        agentProcessStatus: replyProcessStatus('partially_completed'),
      );
      final saved = AiConversationMessage.fromJson(msg.toJson());
      expect(hasReplyOutput(saved), isTrue);
      expect(saved.outputArtifacts.map((a) => a['id']), [
        'cover',
        'report',
        'diagram',
      ]);
      expect(saved.outputArtifacts.map((a) => a['image_offset']), [2, null, 5]);
      expect(saved.outputArtifacts.every((a) => a['task_id'] == 't'), isTrue);
      expect(saved.agentProcessStatus, 'incomplete');
      expect(saved.isIncomplete, isFalse);
    },
  );

  test('partial delivery and truncation never report success', () {
    expect(replyProcessStatus('partially_completed'), 'incomplete');
    expect(replyProcessStatus(null, incomplete: true), 'incomplete');
    expect(
      replyProcessStatus('waiting_for_user', incomplete: true),
      'waiting_for_user',
    );
    expect(replyProcessStatus('completed'), 'completed');
    expect(replyProcessStatus('failed'), 'failed');
  });

  TestWidgetsFlutterBinding.ensureInitialized();

  test('重试覆盖原位置，任务登记和恢复不会把旧版本夹在用户与新进度之间', () {
    final initial = conversation([question('q'), answer('old')]);
    expect(
      replyDisplayPath(initial.messages, replacingParent: 'q').single.id,
      'q',
    );
    final active = conversation([question('q', task: 'new'), answer('old')]);
    expect(replyDisplayPath(active.messages).single.id, 'q');
    expect(replyDisplayPath(initial.messages), hasLength(2));
    final updated = active.appendAnswerVersion(
      'q',
      answer('new').copyWith(agentTaskId: 'new'),
    );
    expect(replyDisplayPath(updated.messages).last.id, 'new');
    expect(updated.selectAnswerVersion('old').messages.last.id, 'old');
    final continuing = conversation([
      question('q', task: 'new'),
      answer('partial', status: 'paused').copyWith(agentTaskId: 'new'),
    ]);
    expect(replyDisplayPath(continuing.messages).last.id, 'partial');
    expect(
      replyDisplayPath(initial.messages, replacingParent: 'other'),
      hasLength(2),
    );
  });

  test('自动设备操作中断不是用户答题，普通追问与面板答复保留不同来源', () {
    for (final label in ['需要授权', '等你回答', '正在读取文件']) {
      expect(isTransientAgentWait('waiting', label), isTrue);
    }
    expect(isTransientAgentWait('thinking', '等你回答'), isTrue);
    expect(isTransientAgentWait('thinking', '正在阅读'), isFalse);
    expect(isTransientAgentWait('completed', '已完成'), isFalse);
    final rows = settleChatProcessDetails([
      {
        'step_id': 'follow_up:1',
        'kind': 'follow_up',
        'text': '回答',
        'intent_mode': 'question_answer',
      },
      {
        'step_id': 'follow_up:1',
        'kind': 'follow_up',
        'text': '回答',
        'status': 'answered',
      },
      {'kind': 'follow_up', 'text': '追问'},
    ], status: 'completed');
    expect(rows.first['intent_mode'], 'question_answer');
    expect(rows.first['status'], 'answered');
    expect(rows.last.containsKey('intent_mode'), isFalse);
  });

  testWidgets(
    'status changes keep baseline and do not reserve an empty icon slot',
    (tester) async {
      Future<void> render(
        String text,
        String phase, {
        bool reduce = false,
        bool finished = false,
      }) async {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: MediaQuery(
                data: MediaQueryData(disableAnimations: reduce),
                child: ReplyStatusHeader(
                  text: text,
                  phase: phase,
                  animated: !finished,
                  expanded: finished ? false : null,
                ),
              ),
            ),
          ),
        );
      }

      await render('我在运行代码', 'executing');
      final top = tester.getTopLeft(find.text('我在运行代码'));
      expect(top.dx, 21);
      expect(tester.getTopLeft(find.byType(ReplyActivityIcon)).dx, 0);
      await tester.pump(const Duration(milliseconds: 550));
      expect(tester.getTopLeft(find.text('我在运行代码')), top);
      expect(find.byType(ShaderMask), findsOneWidget);
      await render('我在处理任务', 'using_tool');
      expect(find.byType(ReplyActivityIcon), findsNothing);
      expect(tester.getTopLeft(find.text('我在处理任务')), Offset(0, top.dy));
      await render('我在搜索资料', 'searching', reduce: true);
      expect(find.byType(ShaderMask), findsNothing);
      expect(tester.binding.transientCallbackCount, 0);
      expect(tester.getTopLeft(find.text('我在搜索资料')), top);
      await render('用时 4 秒', '', finished: true);
      expect(tester.getTopLeft(find.text('用时 4 秒')), Offset(0, top.dy));
    },
  );

  test(
    'reconnecting ignores old waiting, error, permission and pause events',
    () async {
      FlutterSecureStorage.setMockInitialValues({
        'xiaoqi.capabilities.device_token.v1': 'fixture',
        'xiaoqi.auth.method.v1': 'email',
        'xiaoqi.auth.email.v1': 'fixture@invalid.local',
      });
      for (final status in ['succeeded', 'paused', 'cancelled']) {
        final cloud = CapabilityCloudSync.forTesting(
          MockClient((request) async {
            expect(request.method, 'GET');
            if (request.url.path == '/health') {
              return http.Response(
                jsonEncode({'api_contract_version': apiContractVersion}),
                200,
              );
            }
            expect(request.url.path, endsWith('/agent/tasks/t1/events'));
            return http.Response(
              jsonEncode({
                'status': status,
                'events': [
                  {'type': 'status', 'status': 'waiting_for_user', 'seq': 0},
                  {'type': 'error', 'message': 'earlier failure', 'seq': 1},
                  {'type': 'network_permission_required', 'seq': 2},
                  {'type': 'status', 'status': 'running', 'seq': 3},
                  if (status == 'succeeded') ...[
                    {'type': 'status', 'status': 'paused', 'seq': 4},
                    {'type': 'completed', 'text': 'all done', 'seq': 5},
                  ],
                ],
              }),
              200,
            );
          }),
        );
        final events = await cloud.watchTask('t1').toList();
        expect(events, hasLength(1));
        if (status == 'succeeded') {
          expect(events.single['text'], 'all done');
        } else {
          expect(events.single['status'], status);
        }
      }
    },
  );

  test('only the latest selected turn can own a running task', () {
    final stale = question('q0', task: 'old');
    final record = conversation([
      stale,
      answer('a0', status: 'paused'),
      question('q1'),
      answer('a1', snapshot: 's1'),
    ]);
    expect(currentReplyTask(record), isNull);
    final partial = conversation([
      question('q1', task: 't1'),
      answer('a1', status: 'pausing'),
    ]);
    final branched = partial.copyWith(
      nodes: [
        ...partial.nodes,
        answer('a2').copyWith(parentMessageId: 'q1', agentTaskId: 't1'),
      ],
    );
    expect(currentReplyTask(branched)?.agentTaskId, 't1');
    expect(
      currentReplyTask(
        branched.copyWith(
          selectedChildren: {...branched.selectedChildren, 'q1': 'a2'},
        ),
      ),
      isNull,
    );
  });

  test(
    'waiting, disconnection and pause persist without losing material or progress',
    () {
      final partial = answer('a1', status: 'pausing').copyWith(
        outputArtifacts: [
          {'id': 'cover', 'media_type': 'image/png'},
        ],
        agentProcessDetails: [
          {
            'kind': 'follow_up',
            'step_id': 'follow_up:steer',
            'text': '画成图',
            'offset': 0,
          },
        ],
      );
      final record = conversation([question('q1', task: 't1'), partial]);
      expect(awaitingPauseConfirmation(record.messages.last), isTrue);
      final checking = withReplyStatus(
        record,
        'q1',
        '正在确认进度',
        processStatus: 'checking',
      );
      final reloaded = AiConversationRecord.fromJson(checking.toJson());
      expect(awaitingPauseConfirmation(reloaded.messages.last), isTrue);
      final confirmed = withReplyStatus(
        reloaded,
        'q1',
        '网络中断，已暂停',
        processStatus: 'stopped',
        snapshotId: 's1',
      );
      final a = confirmed.messages.last;
      expect(a.agentSnapshotId, 's1');
      expect(a.text, partial.text);
      expect(hasReplyFollowUp(a), isTrue);
      expect(a.outputArtifacts.single['id'], 'cover');
      expect(confirmed.latestUserMessage?.agentReplyNotice, '网络中断，已暂停');
      expect(awaitingPauseConfirmation(a), isFalse);
      expect(currentReplyTask(confirmed)?.agentTaskId, 't1');
      expect(
        withReplyStatus(confirmed, 'q1', '网络中断，已暂停', processStatus: 'stopped'),
        same(confirmed),
      );
    },
  );
  test('new follow up never branches behind an unsaved question', () {
    final path = [
      question('q0'),
      answer('a0', snapshot: 'old'),
      question('q1'),
      question('q2'),
    ];
    expect(replyAnchor(path, 'q2'), isNull);
    path.insert(3, answer('a1', status: 'stopped', snapshot: 'paused'));
    expect(replyAnchor(path, 'q2')?.agentSnapshotId, 'paused');
    expect(mergeChatAssistantContinuation('第一段', '第一段，第二段'), '第一段，第二段');
  });
  test(
    'the pause command cannot cancel an already paused or completed task',
    () async {
      for (final state in [
        'paused',
        'pausing',
        'failed',
        'completed',
        'succeeded',
        'cancelled',
        'waiting_for_user',
      ]) {
        final result = await requestReplyPause(
          resuming: false,
          read: () async => {'status': state},
          pause: (_) async => fail('extra pause'),
          sameAccount: () => true,
        );
        expect(result, state);
      }
      expect(isSettledReplyStatus('running'), isFalse);
      expect(isSettledReplyStatus('paused'), isTrue);
    },
  );
  test(
    'rapid pause after resume waits for registration and sends one command',
    () async {
      final responses = <String?>[null, 'paused', 'paused', 'running'];
      var stops = 0;
      final result = await requestReplyPause(
        resuming: true,
        read: () async {
          final state = responses.removeAt(0);
          return state == null ? null : {'status': state};
        },
        pause: (_) async {
          stops++;
          return 'paused';
        },
        sameAccount: () => true,
        retryDelay: Duration.zero,
      );
      expect(result, 'paused');
      expect(stops, 1);
      expect(responses, isEmpty);
    },
  );
  test(
    'unknown task or changed account cannot trigger a second operation',
    () async {
      var valid = true;
      for (final changed in [false, true]) {
        final result = await requestReplyPause(
          resuming: false,
          read: () async {
            valid = !changed;
            return changed ? {'status': 'running'} : null;
          },
          pause: (_) async => fail('wrong account'),
          sameAccount: () => valid,
          retryDelay: Duration.zero,
        );
        expect(result, isNull);
      }
    },
  );
  test(
    'a completed snapshot with older content is necessary for compression',
    () {
      final path = [question('q1'), answer('a1', snapshot: 's1')];
      expect(compressibleSnapshot(path), isNull);
      path.add(question('q2'));
      expect(compressibleSnapshot(path), isNull);
      path.add(answer('a2', snapshot: 's2'));
      expect(compressibleSnapshot(path), 's2');
      path.addAll([
        question('q3', task: 't3'),
        answer('a3', status: 'stopped', snapshot: 's3'),
      ]);
      expect(compressibleSnapshot(path), isNull);
      for (final p in [null, 0.2, 9.99, double.nan]) {
        expect(canCompressContext(p), isFalse);
      }
      expect(canCompressContext(10), isTrue);
    },
  );
  test('status alone has no actions, but media and files do', () {
    final empty = answer('a', text: '', status: 'stopped');
    expect(showReplyActions(empty, generating: false), isFalse);
    expect(showReplyActions(answer('t'), generating: true), isFalse);
    expect(
      showReplyActions(answer('t', status: 'stopped'), generating: false),
      isTrue,
    );
    for (final type in ['image/png', 'video/mp4', 'application/pdf']) {
      final m = empty.copyWith(
        outputArtifacts: [
          {'media_type': type},
        ],
      );
      expect(showReplyActions(m, generating: false), isTrue);
      expect(showReplyActions(m, generating: true), isFalse);
    }
  });
  test('first pause reaches the server without an extra round trip', () async {
    final calls = <String>[];
    final result = await requestReplyPause(
      fresh: true,
      resuming: false,
      read: () async => fail('unnecessary read'),
      pause: (snapshot) async {
        expect(snapshot, isNull);
        calls.add('pause');
        return 'paused';
      },
      sameAccount: () => true,
    );
    expect(result, 'paused');
    expect(calls, ['pause']);
  });

  test(
    'guarded pause carries the current snapshot and handles a legacy server',
    () async {
      FlutterSecureStorage.setMockInitialValues({
        'xiaoqi.capabilities.device_token.v1': 'fixture',
        'xiaoqi.auth.method.v1': 'email',
        'xiaoqi.auth.email.v1': 'fixture@invalid.local',
      });
      final requests = <String>[];
      final cloud = CapabilityCloudSync.forTesting(
        MockClient((request) async {
          final path = request.url.path;
          if (path == '/health') {
            return http.Response(
              jsonEncode({'api_contract_version': apiContractVersion}),
              200,
            );
          }
          requests.add(path.split('/').last);
          if (path.endsWith('/cancel')) {
            expect(request.url.queryParameters, {
              'pause_only': 'true',
              'snapshot_id': 's2',
            });
            // Older servers ignore these query parameters and reply "pausing".
            return http.Response(
              '{"status":"pausing","cancel_requested":true}',
              200,
            );
          }
          if (path.endsWith('/events')) {
            return http.Response('{"status":"paused","events":[]}', 200);
          }
          return http.Response(
            '{"status":"running","agent_snapshot_id":"s2"}',
            200,
          );
        }),
      );
      final result = await requestReplyPause(
        resuming: true,
        read: () => cloud.findTask('t1'),
        pause: (snapshot) =>
            cloud.cancelTask('t1', pauseOnly: true, snapshotId: snapshot),
        sameAccount: () => true,
      );
      expect(result, 'paused');
      expect(requests, ['t1', 'cancel', 'events']);
    },
  );

  test('leaving and returning cannot send an old tap or draft', () {
    for (final typed in [false, true]) {
      final pending = ReplyPauseIntent('chat', 1, 2)..resume();
      if (typed) pending.followUp(() => fail('wrong visit'));
      pending
        ..abandon()
        ..resume()
        ..settle(
          current: true,
          paused: true,
          completed: false,
          onResume: () => fail('resumed on return'),
        );
      expect(pending.resuming, isFalse);
    }
  });

  test('slow confirmation honours the last tap, not a stale visit', () {
    for (final active in [true, false]) {
      for (var count = 0; count < 101; count++) {
        var resumes = 0;
        final pending = ReplyPauseIntent('chat', 1, 2);
        for (var i = 0; i < count; i++) {
          if (pending.resuming) {
            pending.hold();
          } else {
            pending.resume();
          }
        }
        for (var n = 0; n < 2; n++) {
          pending.settle(
            current: active,
            paused: true,
            completed: false,
            onResume: () => resumes++,
          );
        }
        expect(resumes, active && count.isOdd ? 1 : 0);
      }
    }
  });

  test(
    'a typed follow-up supersedes resume and only dispatches after confirmation',
    () {
      for (final state in ['completed', 'paused', 'unknown']) {
        var sends = 0;
        final pause = ReplyPauseIntent('chat', 1, 2)
          ..resume()
          ..followUp(() => sends++)
          ..followUp(() => sends++)
          ..resume();
        expect(sends, 0);
        pause.settle(
          current: true,
          paused: state == 'paused',
          completed: state == 'completed',
          onResume: () => fail('would start two turns'),
        );
        expect(sends, state == 'unknown' ? 0 : 1);
      }
    },
  );

  test(
    'rapid follow-ups keep order and share only pending duplicate taps',
    () async {
      final held = Completer<bool>();
      final calls = <String>[];
      final queue = ReplyInstructionQueue();
      Future<bool> send(String text, {int generation = 1}) => queue.submit(
        taskId: 't1',
        generation: generation,
        manual: true,
        text: text,
        send: () async {
          calls.add(text);
          return text == '第一条' ? held.future : true;
        },
      );
      final first = send('第一条');
      final second = send('第二条');
      final duplicate = send('第二条');
      final third = send('第三条');
      await Future<void>.delayed(Duration.zero);
      expect(calls, ['第一条']);
      expect(queue.busy, isTrue);
      held.complete(true);
      expect(
        await Future.wait([first, second, duplicate, third]),
        everyElement(true),
      );
      expect(calls, ['第一条', '第二条', '第三条']);
      expect(queue.busy, isFalse);
      expect(
        nextReplyInstructionSequence([
          {'sequence': 4},
          {'sequence': 2},
        ]),
        5,
      );
    },
  );

  testWidgets(
    'resume is tappable on the very next frame while the pause is in flight',
    (tester) async {
      ReplyPauseIntent? pause;
      int stops = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, update) => ReplyComposerButton(
                canSend: false,
                isGenerating: pause == null || pause!.resuming,
                onContinue: pause == null ? null : () => update(pause!.resume),
                onStop: () => update(() {
                  if (pause == null) {
                    stops++;
                    pause = ReplyPauseIntent('chat', 1, 2);
                  } else {
                    pause!.hold();
                  }
                }),
                onSend: () => fail('empty draft sent'),
              ),
            ),
          ),
        ),
      );
      for (var i = 0; i < 11; i++) {
        await tester.tap(find.byType(ReplyComposerButton));
        await tester.pump();
        expect(
          find.bySemanticsLabel(i.isEven ? '继续回复' : '暂停回复'),
          findsOneWidget,
        );
      }
      expect(stops, 1);
      expect(pause!.resuming, isFalse);
    },
  );

  testWidgets('旧任务中的 waiting 不能假装当前有一道需要回答的问题', (tester) async {
    final message = answer(
      'a',
      status: 'waiting_for_user',
    ).copyWith(agentProcessSummary: '等你回答');
    await tester.pumpWidget(
      MaterialApp(home: Scaffold(body: savedAgentProcessSummary(message)!)),
    );
    expect(find.text('等你回答'), findsNothing);
    expect(find.text('需要处理'), findsOneWidget);
  });

  testWidgets(
    'remote confirmation and loss of connection have distinct labels',
    (tester) async {
      var clicks = 0;
      for (final status in ['pausing', 'checking', 'stopped']) {
        final m = answer('a', status: status, text: '');
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Column(
                children: [
                  savedAgentProcessSummary(m)!,
                  ReplyComposerButton(
                    canSend: false,
                    isGenerating: false,
                    pausing: awaitingPauseConfirmation(m),
                    onStop: () {},
                    onContinue: () {
                      clicks++;
                    },
                    onSend: () {},
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.text(switch (status) {
            'pausing' => '正在暂停',
            'checking' => '正在确认进度',
            _ => '已暂停',
          }),
          findsOneWidget,
        );
        expect(find.byType(ReplyComposerButton), findsOneWidget);
        expect(find.bySemanticsLabel('发送'), findsNothing);
        await tester.tap(find.byType(ReplyComposerButton));
        expect(clicks, status == 'stopped' ? 1 : 0);
      }
    },
  );
  testWidgets('icons share motion groups and respect reduced motion', (
    tester,
  ) async {
    expect(replyActivity('using_tool', '我在处理任务'), isNull);
    expect(replyActivity('preparing', '我在做准备'), isNull);
    expect(
      replyActivity('reading_web', ''),
      replyActivity('reading_material', ''),
    );
    expect(replyActivity('answer', ''), replyActivity('generating_image', ''));
    expect(replyActivity('using_skill', ''), ReplyActivity.tool);
    expect(replyActivity('executing', ''), ReplyActivity.code);
    for (final reduce in [false, true]) {
      for (final action in ReplyActivity.values) {
        await tester.pumpWidget(
          MaterialApp(
            home: MediaQuery(
              data: MediaQueryData(disableAnimations: reduce),
              child: Center(
                child: ReplyActivityIcon(action, color: Colors.black),
              ),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 400));
        expect(
          tester.getSize(find.byType(ReplyActivityIcon)),
          const Size.square(16),
        );
        expect(
          tester.binding.transientCallbackCount > 0,
          !reduce && action != ReplyActivity.tool,
        );
        await tester.pump(const Duration(milliseconds: 1000));
        expect(tester.takeException(), isNull);
      }
    }
    final style = replyBodyStyle(
      tester.element(find.byType(ReplyActivityIcon)),
    );
    expect(style.fontFamily, 'NotoSerifCJKSC');
    expect(style.color, const Color(0xff151515));
    expect(style.fontSize, 16);
    expect(style.height, 1.65);
  });
}
