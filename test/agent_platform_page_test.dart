import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:xiaoqi_app/config/release.dart';
import 'package:xiaoqi_app/features/capabilities/data/capability_cloud_sync.dart';
import 'package:xiaoqi_app/pages/agent_platform_page.dart';
import 'package:xiaoqi_app/pages/agent_evaluation_report.dart';

class _AccountCloud extends CapabilityCloudSync {
  _AccountCloud()
    : super.forTesting(MockClient((_) => throw StateError('unexpected HTTP')));
  final account = ValueNotifier<int>(0);
  final first = Completer<Map<String, dynamic>>();
  @override
  ValueNotifier<int> get emailSessionRevision => account;
  @override
  Future<bool> get hasLocalEmailSession async => true;
  @override
  Future<Map<String, dynamic>> agentObservability() => account.value == 0
      ? first.future
      : Future.value({
          'context': {'model': '账号乙模型', 'context_tokens': 8192},
        });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'evaluation report distinguishes missing samples from a measured zero',
    () {
      final rows = <String, Object?>{
        'cases': 2,
        for (final key in AgentEvaluationReport.labels.keys)
          key: {'samples': 0, 'score': null},
        'tool_accuracy': {'samples': 1, 'score': 0},
      };
      final report = AgentEvaluationReport.parse(jsonEncode(rows));
      expect(report.metrics['tool_accuracy'], (samples: 1, score: 0.0));
      expect(report.metrics['memory_recall'], (samples: 0, score: null));
      rows['recovery_success'] = {'samples': 3, 'score': 1};
      expect(
        () => AgentEvaluationReport.parse(jsonEncode(rows)),
        throwsFormatException,
      );
    },
  );
  test(
    'background heartbeat is withheld from rollback hosts and never renews a write lease there',
    () async {
      FlutterSecureStorage.setMockInitialValues({
        'xiaoqi.capabilities.device_token.v1': 'fixture',
        'xiaoqi.auth.method.v1': 'email',
        'xiaoqi.auth.email.v1': 'fixture@invalid.local',
      });
      for (final supported in [false, true]) {
        final states = <String?>[];
        final cloud = CapabilityCloudSync.forTesting(
          MockClient((request) async {
            if (request.url.path == '/health') {
              return http.Response(
                jsonEncode({
                  'api_contract_version': apiContractVersion,
                  if (supported) 'agent_background_read_v1': true,
                }),
                200,
              );
            }
            expect(request.url.path, endsWith('/agent/tasks/demo/heartbeat'));
            states.add(request.headers['x-pi-client-state']);
            return http.Response('{"status":"running"}', 200);
          }),
        );
        expect(
          await cloud.heartbeatTask('demo', background: true),
          supported ? 'running' : null,
        );
        expect(await cloud.heartbeatTask('demo'), 'running');
        expect(states, [if (supported) 'background', 'foreground']);
        expect(await cloud.agentObservability(), {'supported': false});
      }
    },
  );
  testWidgets(
    'eight built-in services are discoverable and a late account response is discarded',
    (tester) async {
      final cloud = _AccountCloud();
      addTearDown(cloud.account.dispose);
      await tester.pumpWidget(
        MaterialApp(home: AgentPlatformPage(cloud: cloud)),
      );
      const labels = [
        '能力运行时',
        '界面扩展',
        '上下文管理',
        '跨会话记忆',
        '知识检索',
        '会话与任务',
        '权限与安全',
        '监控与评测',
      ];
      for (final label in labels) {
        expect(AgentSystemComponents.matchesSearch(label), isTrue);
      }
      await tester.scrollUntilVisible(find.text('监控与评测'), 160);
      expect(find.text('监控与评测'), findsOneWidget);
      await tester.scrollUntilVisible(find.text('上下文管理'), -160);
      await tester.tap(find.text('上下文管理'));
      await tester.pumpAndSettle();
      expect(find.text('正在读取…'), findsOneWidget);
      cloud.account.value++;
      await tester.pumpAndSettle();
      expect(find.text('账号乙模型'), findsOneWidget);
      cloud.first.complete({
        'context': {'model': '账号甲模型'},
      });
      await tester.pumpAndSettle();
      expect(find.text('账号甲模型'), findsNothing);
      expect(find.text('账号乙模型'), findsOneWidget);
    },
  );
}
