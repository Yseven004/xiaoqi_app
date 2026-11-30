import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:xiaoqi_app/config/release.dart';
import 'package:xiaoqi_app/features/capabilities/data/capability_cloud_sync.dart';
import 'package:xiaoqi_app/features/capabilities/data/capability_models.dart';
import 'package:xiaoqi_app/features/capabilities/presentation/agent_capability_actions.dart';

void main() {
  testWidgets(
    'capability approval shows inspected limitations before accepting',
    (tester) async {
      bool? approved;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () async {
                  approved = await showAgentCapabilityApproval(context, {
                    'title': '查资料',
                    'description': '查找账号里的资料。',
                    'source': 'π 市场',
                    'action_label': '安装',
                    'approval_hash': 'authorized-candidate',
                    'details': {
                      'version': '2',
                      'status': '部分支持',
                      'warnings': ['需要登录授权。'],
                      'components': [
                        {
                          'name': '资料库',
                          'status': 'partial',
                          'issues': ['需要连接到资料库。'],
                        },
                      ],
                    },
                  });
                },
                child: const Text('打开确认'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('打开确认'));
      await tester.pumpAndSettle();
      expect(find.text('查资料'), findsOneWidget);
      expect(find.text('来源  π 市场'), findsOneWidget);
      expect(find.text('目标版本  2'), findsOneWidget);
      expect(find.text('需要登录授权。'), findsOneWidget);
      expect(find.textContaining('需要连接到资料库。'), findsOneWidget);
      expect(approved, isNull);
      await tester.tap(find.text('暂不'));
      await tester.pumpAndSettle();
      expect(approved, isFalse);

      await tester.tap(find.text('打开确认'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('安装'));
      await tester.pumpAndSettle();
      expect(approved, isTrue);
    },
  );

  testWidgets(
    'custom MCP setup keeps one record and only returns a freshly checked connection with tools',
    (tester) async {
      FlutterSecureStorage.setMockInitialValues({
        'xiaoqi.capabilities.device_token.v1': 'test-token',
        'xiaoqi.auth.method.v1': 'email',
        'xiaoqi.auth.email.v1': 'reader@example.com',
      });
      final savedIds = <Object?>[];
      var checks = 0;
      var reads = 0;
      const endpoint = 'https://example.org/mcp';
      const id = 'exact-connection';
      Map<String, Object?> record() => {
        'id': id,
        'name': '资料库',
        'url': endpoint,
        'status': 'ready',
        'tool_count': checks < 2 ? 0 : 1,
      };
      final client = MockClient((request) async {
        final path = request.url.path;
        final Object body;
        if (path == '/health') {
          body = {
            'release_id': releaseId,
            'api_contract_version': apiContractVersion,
          };
        } else if (path.endsWith('/mcp/connections/$id/test')) {
          checks++;
          body = {'connection_id': id, 'tool_count': checks < 2 ? 0 : 1};
        } else if (path.endsWith('/mcp/connections') &&
            request.method == 'POST') {
          final data = jsonDecode(request.body) as Map;
          expect(data['url'], endpoint);
          savedIds.add(data['id']);
          body = {'connection': record()};
        } else if (path.endsWith('/mcp/connections')) {
          reads++;
          body = {
            'items': [
              {...record(), 'id': 'other-connection', 'tool_count': 20},
              if (savedIds.isNotEmpty) record(),
            ],
          };
        } else {
          throw StateError('Unexpected request ${request.method} $path');
        }
        return http.Response(
          jsonEncode(body),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      });
      addTearDown(client.close);
      final cloud = CapabilityCloudSync.forTesting(client);
      McpConnectionRecord? result;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () async {
                  result = await showAgentCapabilityMcpSetup(context, {
                    'name': '资料库',
                    'url': endpoint,
                    'status': 'needs_setup',
                  }, cloud: cloud);
                },
                child: const Text('连接资料库'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('连接资料库'));
      await tester.pumpAndSettle();
      final address = tester.widget<TextField>(
        find.widgetWithText(TextField, endpoint),
      );
      expect(address.readOnly, isTrue);
      await tester.tap(find.text('添加'));
      await tester.pumpAndSettle();
      expect(savedIds, [null]);
      expect(checks, 1);
      expect(reads, 2);
      expect(find.textContaining('未发现可用工具'), findsOneWidget);
      expect(result, isNull);
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(savedIds, [null, id]);
      expect(checks, 2);
      expect(reads, 3);
      expect(result?.id, id);
      expect(result?.toolCount, 1);
      expect(find.text('连接设置'), findsNothing);
    },
  );
}
