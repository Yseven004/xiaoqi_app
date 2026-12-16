import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pi_resources/documents.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xiaoqi_app/config/release.dart';
import 'package:xiaoqi_app/features/capabilities/data/capability_cloud_sync.dart';
import 'package:xiaoqi_app/pages/agent_evaluation_report.dart';
import 'package:xiaoqi_app/pages/agent_platform_page.dart';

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
    'one public document per component with independent reader settings',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      expect(AgentSystemComponents.count(''), 19);
      expect(AgentSystemComponents.count('上下文管理'), 1);
      for (final a in documents) {
        expect(AgentSystemComponents.matchesSearch(a.title), isTrue);
      }
      await tester.pumpWidget(const MaterialApp(home: AgentPlatformPage()));
      final top = [
        for (final id in [
          'skills',
          'plugins',
          'mcp-tools',
          'capabilities',
          'tool-design',
        ])
          tester.getTopLeft(find.byKey(ValueKey('agent-component-$id'))).dy,
      ];
      expect(top, orderedEquals([...top]..sort()));
      expect(AgentSystemComponents.matchesSearch('架构'), isTrue);
      await tester.scrollUntilVisible(find.text('工具调用机制'), 180);
      expect(find.byType(Switch), findsNothing);
      final row = tester.getRect(
        find.byKey(const ValueKey('agent-component-tools')),
      );
      await tester.tapAt(row.centerRight - const Offset(12, 0));
      await tester.pumpAndSettle();
      expect(find.text('π 的工具调用机制'), findsOneWidget);
      await tester.tap(find.byTooltip('暗夜模式'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('阅读选项'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('放大字号'));
      await tester.pumpAndSettle();
      expect(find.text('19'), findsOneWidget);
      await tester.tap(find.byTooltip('缩小字号'));
      await tester.pumpAndSettle();
      expect(find.text('18'), findsOneWidget);
      await tester.tap(find.text('左右翻页'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('下一页'), findsOneWidget);
      await tester.tap(find.byTooltip('下一页'));
      await tester.pumpAndSettle();
      expect(find.textContaining('2 / '), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('工具调用机制'), findsOneWidget);
    },
  );
}
