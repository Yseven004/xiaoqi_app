import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:xiaoqi_app/config/release.dart';
import 'package:xiaoqi_app/features/capabilities/data/capability_cloud_sync.dart';
import 'package:xiaoqi_app/pages/extension_market_page.dart';

void _account(String role) {
  FlutterSecureStorage.setMockInitialValues({
    'xiaoqi.auth.beta.session.v1': jsonEncode({
      'access_token': 'synthetic-market-test-0000000000',
      'account_id': '1234567890abcdef1234567890abcdef',
      'expires_at': DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600,
      'role': role,
    }),
  });
}

CapabilityCloudSync _cloud(
  http.Response Function(http.Request request) handler,
) {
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
    return handler(request);
  });
  addTearDown(client.close);
  return CapabilityCloudSync.forTesting(client);
}

Future<void> _tap(WidgetTester tester, String label) async {
  final item = find.text(label);
  await tester.ensureVisible(item);
  await tester.tap(item);
  await tester.pumpAndSettle();
}

void main() {
  final digest = '0' * 64;
  http.Response ok(Map data) => http.Response(
    jsonEncode(data),
    200,
    headers: {'content-type': 'application/json; charset=utf-8'},
  );

  testWidgets('non-owner cannot read or decide even via a direct route', (
    tester,
  ) async {
    _account('tester');
    var calls = 0;
    final cloud = _cloud((request) {
      calls++;
      return ok({'items': []});
    });
    await tester.pumpWidget(MaterialApp(home: MarketReviewPage(cloud: cloud)));
    await tester.pumpAndSettle();
    expect(find.textContaining('核对账号权限'), findsOneWidget);
    await expectLater(
      cloud.reviewMarketWork(digest, decision: 'approve'),
      throwsStateError,
    );
    expect(calls, 0);
  });

  testWidgets('owner role never bypasses server rejection', (tester) async {
    _account('owner');
    final cloud = _cloud((request) => http.Response('private-response', 403));
    await tester.pumpWidget(MaterialApp(home: MarketReviewPage(cloud: cloud)));
    await tester.pumpAndSettle();
    expect(find.textContaining('核对账号权限'), findsOneWidget);
    expect(find.textContaining('private-response'), findsNothing);
    expect(find.text('通过并上架'), findsNothing);
  });

  testWidgets(
    'changing accounts during preview discards the private response',
    (tester) async {
      _account('owner');
      final cloud = _cloud((request) {
        if (request.method == 'GET') {
          return ok({
            'items': [
              {
                'digest': digest,
                'reasons': ['复核原创依据'],
              },
            ],
          });
        }
        _account('tester');
        return ok({
          'preview': {'name': '不应显示的作品'},
          'authorship_proof': '私密作者证明',
          'digest': digest,
        });
      });
      await tester.pumpWidget(
        MaterialApp(home: MarketReviewPage(cloud: cloud)),
      );
      await tester.pumpAndSettle();
      await _tap(tester, '复核原创依据');
      expect(find.text('不应显示的作品'), findsNothing);
      expect(find.text('私密作者证明'), findsNothing);
      expect(find.text('通过并上架'), findsNothing);
      expect(find.textContaining('无法确认当前版本'), findsOneWidget);
    },
  );

  for (final decision in ['approve', 'reject', 'stale']) {
    testWidgets(
      'owner checks proof, previews the exact version and confirms $decision',
      (tester) async {
        _account('owner');
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(360, 720);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        final requests = <String>[];
        final cloud = _cloud((request) {
          if (request.method == 'GET') {
            expect(request.url.path, '/v1/market-reviews');
            return ok({
              'items': [
                {
                  'digest': digest,
                  'reasons': ['复核原创依据'],
                  'created_at': '2026-12-14T01:23:00Z',
                },
              ],
            });
          }
          expect(request.url.path, '/v1/market-reviews/$digest');
          requests.add((jsonDecode(request.body) as Map)['decision'] as String);
          if (requests.last == 'preview') {
            return ok({
              'digest': decision == 'stale' ? 'a' * 64 : digest,
              'preview': {
                'name': '阅读报告',
                'author': '原作者',
                'description': '汇总笔记',
                'permissions': ['读取书摘'],
                'files': {'SKILL.md': '生成读书小结'},
              },
              'authorship_proof': '独立设计了笔记标签',
            });
          }
          return ok({
            'status': decision == 'approve' ? 'published' : 'rejected',
          });
        });
        await tester.pumpWidget(
          MaterialApp(home: MarketReviewPage(cloud: cloud)),
        );
        await tester.pumpAndSettle();
        expect(requests, isEmpty);
        await _tap(tester, '复核原创依据');
        expect(requests, ['preview']);
        if (decision == 'stale') {
          expect(find.textContaining('无法确认当前版本'), findsOneWidget);
          expect(find.text('独立设计了笔记标签'), findsNothing);
          expect(find.text('通过并上架'), findsNothing);
          return;
        }
        expect(find.text('独立设计了笔记标签'), findsOneWidget);
        expect(find.text('读取书摘'), findsOneWidget);
        await _tap(tester, 'SKILL.md');
        expect(find.text('生成读书小结'), findsOneWidget);
        final button = decision == 'approve' ? '通过并上架' : '拒绝投稿';
        await _tap(tester, button);
        await _tap(tester, '取消');
        expect(requests, ['preview']);
        await _tap(tester, button);
        await _tap(tester, decision == 'approve' ? '确认上架' : '确认拒绝');
        expect(requests, ['preview', decision]);
        expect(find.text('暂无待复核作品'), findsOneWidget);
        expect(find.text('独立设计了笔记标签'), findsNothing);
        await tester.pump(const Duration(seconds: 4));
      },
    );
  }
}
