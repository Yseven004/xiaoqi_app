import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xiaoqi_app/config/release.dart';
import 'package:xiaoqi_app/features/capabilities/data/capability_cloud_sync.dart';
import 'package:xiaoqi_app/features/capabilities/presentation/market_ui.dart';
import 'package:xiaoqi_app/features/capabilities/presentation/official_tool_scope.dart';
import 'package:xiaoqi_app/pages/extension_market_page.dart';

void main() {
  for (final width in [390.0, 800.0]) {
    testWidgets(
      'official tools at $width save once and reconcile a failed write',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = Size(width, 915);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        SharedPreferences.setMockInitialValues({});
        FlutterSecureStorage.setMockInitialValues({
          'xiaoqi.auth.beta.session.v1': jsonEncode({
            'access_token': 'beta-test-token-0000000000000000',
            'account_id': '1234567890abcdef1234567890abcdef',
            'expires_at': DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600,
            'role': 'owner',
          }),
        });
        final policy = {...officialToolDefaults};
        int writes = 0, revision = 0;
        final wait = Completer<void>();
        final client = MockClient((request) async {
          if (request.url.path == '/health') {
            return http.Response(
              jsonEncode({
                'release_id': releaseId,
                'api_contract_version': apiContractVersion,
              }),
              200,
            );
          }
          if (request.method == 'PUT') {
            expect(request.url.path, '/v1/official-tools');
            final body = jsonDecode(request.body) as Map;
            expect(body['revision'], revision);
            expect(body['id'], onlineBookSearchId);
            writes++;
            if (writes == 1) await wait.future;
            if (writes == 2) return http.Response('{}', 409);
            revision++;
            policy[body['id'] as String] = body['enabled'] as bool;
            if (writes == 3) throw http.ClientException('lost response');
          } else {
            expect(request.url.path, '/v1/builtin-skill-settings');
          }
          return http.Response(
            jsonEncode({
              'official_tools': policy,
              'official_revision': revision,
              'settings': {},
              'menu_overrides': [],
            }),
            200,
          );
        });
        final cloud = CapabilityCloudSync.forTesting(client);
        await tester.pumpWidget(
          MaterialApp(
            initialRoute: '/manage',
            routes: {
              '/': (_) => const Scaffold(body: Text('设置')),
              '/manage': (_) => OfficialToolManagementPage(cloud: cloud),
            },
          ),
        );
        await tester.pumpAndSettle();
        Finder row(String id) => find.byKey(ValueKey('manage-$id'));
        Finder toggle(String id) => find.descendant(
          of: row(id),
          matching: find.byType(MarketRowSwitch),
        );
        expect(find.text('停用'), findsNWidgets(2));
        expect(
          find.byType(MarketRowSwitch),
          findsNWidgets(officialToolDefaults.length),
        );
        for (final id in officialToolDefaults.keys) {
          expect(toggle(id), findsOneWidget);
          expect(tester.widget<MarketRowSwitch>(toggle(id)).value, policy[id]);
        }
        final left = tester.getRect(row(onlineBookSearchId));
        final right = tester.getRect(row(isbnScannerId));
        if (width > 600) {
          expect(left.top, right.top);
          expect(left.right, lessThan(right.left));
        } else {
          expect(left.top, lessThan(right.top));
          expect(left.left, right.left);
        }
        final search = toggle(onlineBookSearchId);
        await tester.ensureVisible(search);
        await tester.tap(search);
        await tester.pump();
        expect(find.text('正在保存…'), findsOneWidget);
        await tester.tap(search);
        await tester.pump();
        expect(writes, 1);
        wait.complete();
        await tester.pumpAndSettle();
        expect(cloud.toolAvailable(onlineBookSearchId), isTrue);
        expect(find.text('停用'), findsOneWidget);
        await tester.tap(search);
        await tester.pumpAndSettle();
        expect(find.text('未能保存，请重试'), findsOneWidget);
        expect(cloud.toolAvailable(onlineBookSearchId), isTrue);
        await tester.tap(search);
        await tester.pumpAndSettle();
        expect(find.text('未能保存，请重试'), findsNothing);
        expect(cloud.toolAvailable(onlineBookSearchId), isFalse);
        expect(writes, 3);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.text('设置'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
