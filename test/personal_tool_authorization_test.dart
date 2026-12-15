import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xiaoqi_app/config/release.dart';
import 'package:xiaoqi_app/features/capabilities/data/capability_cloud_sync.dart';
import 'package:xiaoqi_app/features/capabilities/presentation/agent_capability_actions.dart';

void main() {
  for (final change in [false, true]) {
    testWidgets(
      'Private API login checks the original target, changed=$change',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        FlutterSecureStorage.setMockInitialValues({
          'xiaoqi.capabilities.device_token.v1': 'fixture',
          'xiaoqi.auth.method.v1': 'email',
          'xiaoqi.auth.email.v1': 'reader@example.test',
        });
        final id = 'pi-api-${'1' * 64}';
        final item = {
          'name': 'club.example',
          'url': 'https://club.example/api/excerpts',
          'id': id,
          'catalog_id': 'pi-private-api',
          'auth_mode': 'oauth',
          'status': 'needs_login',
        };
        final launches = <String>[];
        final calls = <String>[];
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        const links = MethodChannel('com.llfbandit.app_links/events');
        const launcher = MethodChannel('plugins.flutter.io/url_launcher');
        messenger.setMockMethodCallHandler(links, (_) async => null);
        messenger.setMockMethodCallHandler(launcher, (call) async {
          launches.add((call.arguments as Map)['url'] as String);
          return true;
        });
        addTearDown(() {
          messenger.setMockMethodCallHandler(links, null);
          messenger.setMockMethodCallHandler(launcher, null);
        });
        final mock = MockClient((request) async {
          if (request.url.path == '/health') {
            return http.Response(
              jsonEncode({
                'release_id': releaseId,
                'api_contract_version': apiContractVersion,
              }),
              200,
            );
          }
          calls.add(request.url.path);
          final data = request.url.path.endsWith('/login')
              ? {'auth_url': 'https://club.example/authorize'}
              : {
                  'connection': {
                    ...item,
                    if (launches.isNotEmpty) ...{
                      'status': 'ready',
                      'tool_count': 1,
                      if (change) 'url': 'https://other.example/api/excerpts',
                    },
                  },
                };
          return http.Response(
            jsonEncode(data),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        });
        addTearDown(mock.close);
        final cloud = CapabilityCloudSync.forTesting(mock);
        String? result;
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (c) => TextButton(
                  onPressed: () async {
                    final ready = await showAgentCapabilityMcpSetup(
                      c,
                      item,
                      cloud: cloud,
                    );
                    result = ready?.id ?? 'cancelled';
                  },
                  child: const Text('start'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('start'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('登录授权'));
        await tester.pumpAndSettle();
        expect(launches, ['https://club.example/authorize']);
        expect(result, isNull);
        await tester.tap(find.text('检查连接'));
        await tester.pumpAndSettle();
        expect(calls, [
          '/v1/mcp/connections/$id/test',
          '/v1/mcp/installations/$id/login',
          '/v1/mcp/connections/$id/test',
        ]);
        if (change) {
          expect(result, isNull);
          await tester.tap(find.text('取消'));
          await tester.pumpAndSettle();
          expect(result, 'cancelled');
        } else {
          expect(result, id);
        }
      },
    );
  }
  testWidgets(
    'An exact request is visible before submission and can be declined',
    (tester) async {
      final body = '测' * 850;
      bool? result;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (c) => TextButton(
                onPressed: () async {
                  result = await showAgentCapabilityApproval(c, {
                    'approval_hash': 'binding',
                    'description': body,
                    'source': 'POST https://club.example/api/excerpts',
                    'action_label': '确认提交',
                  });
                },
                child: const Text('start'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('start'));
      await tester.pumpAndSettle();
      expect(find.text(body), findsOneWidget);
      expect(result, isNull);
      await tester.ensureVisible(find.text('暂不'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('暂不'));
      await tester.pumpAndSettle();
      expect(result, isFalse);
    },
  );
}
