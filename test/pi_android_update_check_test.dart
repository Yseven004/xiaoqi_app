import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:xiaoqi_app/features/app_update/android_update.dart';
import 'package:xiaoqi_app/features/app_update/android_update_prompt.dart';
import 'package:xiaoqi_app/pages/pi_settings_page.dart';

final _source = Uri.https('releases.example.test', '/latest.json');
const _device = <Object?, Object?>{
  'versionCode': 20,
  'packageName': 'com.example.pi',
  'sdk': 35,
  'abis': ['arm64-v8a'],
};

Map<String, Object> _manifest({int code = 21, int minSdk = 29}) => {
  'versionCode': code,
  'packageName': 'com.example.pi',
  'minSdk': minSdk,
  'abis': ['arm64-v8a'],
  'versionName': '1.0.1',
  'notes': '',
  'sha256': '0' * 64,
  'size': 12345,
  'url': 'pi-release.apk',
};

void main() {
  test(
    'distinguishes valid available, current, incompatible and failed checks',
    () async {
      var release = _manifest();
      var headCode = 200;
      var headRequests = 0;
      final client = MockClient.streaming((request, _) async {
        if (request.method == 'GET') {
          return http.StreamedResponse(
            Stream.value(utf8.encode(jsonEncode(release))),
            200,
          );
        }
        headRequests++;
        expect(request.url, _source.resolve('pi-release.apk'));
        return http.StreamedResponse(
          const Stream.empty(),
          headCode,
          contentLength: 12345,
        );
      });
      addTearDown(client.close);
      Future<AndroidUpdateCheck> check() =>
          checkAndroidUpdate(client, source: _source, installedDevice: _device);

      expect((await check()).release?.version, '1.0.1');
      release = _manifest(code: 20);
      expect((await check()).status, AndroidUpdateStatus.latest);
      release = _manifest(minSdk: 36);
      expect((await check()).status, AndroidUpdateStatus.incompatible);
      expect(headRequests, 1);
      release = _manifest();
      headCode = 404;
      expect((await check()).status, AndroidUpdateStatus.unavailable);
      release = {
        ..._manifest(code: 20),
        'url': 'https://other.example.test/app.apk',
      };
      expect((await check()).status, AndroidUpdateStatus.unavailable);
      expect(headRequests, 2);
    },
  );

  testWidgets(
    'settings shares the in-flight auto check and only opens one update dialog',
    (tester) async {
      const updateChannel = MethodChannel('pi/android_update');
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        updateChannel,
        (call) async => {'versionName': '1.0.0-beta.20'},
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          updateChannel,
          null,
        ),
      );
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final inFlight = Completer<AndroidUpdateCheck>();
      var checks = 0;

      await tester.pumpWidget(
        MaterialApp(
          navigatorObservers: [androidUpdateNavigator],
          builder: (context, child) => AndroidUpdatePrompt(
            checkForRelease: (_) {
              checks++;
              return inFlight.future;
            },
            child: MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: TextScaler.linear(2)),
              child: child!,
            ),
          ),
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => Navigator.of(context).push<void>(
                  MaterialPageRoute<void>(
                    settings: const RouteSettings(
                      name: PiSettingsPage.routeName,
                    ),
                    builder: (_) => PiSettingsPage(
                      onSignOut: () => fail('unexpected sign out'),
                      onRestoreQueued: () => fail('unexpected restore'),
                    ),
                  ),
                ),
                child: const Text('打开设置'),
              ),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 600));
      expect(checks, 1);
      await tester.tap(find.text('打开设置'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('账号管理'));
      await tester.pumpAndSettle();
      expect(find.text('找回邮箱'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.text('数据管理'));
      await tester.pumpAndSettle();
      expect(find.text('导出备份'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(find.text('检查更新'), 220);
      await tester.pumpAndSettle();
      expect(find.text('1.0.0-beta.20'), findsOneWidget);
      await tester.tap(find.text('检查更新'));
      await tester.pump();
      expect(checks, 1);
      inFlight.complete(
        AndroidUpdateCheck(
          AndroidUpdateStatus.available,
          release: AndroidRelease(
            code: 21,
            version: '1.0.1',
            notes: '更新弹窗更简洁\n下载后改为居中轻提示',
            uri: _source.resolve('pi-release.apk'),
            size: 132838747,
            digest: '0' * 64,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('检测到新版本'), findsOneWidget);
      expect(find.text('1.0.1 · 132MB'), findsOneWidget);
      expect(find.text('更新弹窗更简洁'), findsOneWidget);
      expect(find.text('下载后改为居中轻提示'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('稍后'));
      await tester.pumpAndSettle();
      expect(find.text('发现新版本'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('打开设置'), findsOneWidget);
      expect(checks, 1);
    },
  );

  for (final page in [
    '/pi/account/edit',
    '/pi/settings/memory',
    '/pi/settings/data/restore',
  ]) {
    testWidgets('automatic update waits while $page is open', (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      var checks = 0;
      await tester.pumpWidget(
        MaterialApp(
          navigatorObservers: [androidUpdateNavigator],
          builder: (context, child) => AndroidUpdatePrompt(
            checkForRelease: (_) async {
              checks++;
              return const AndroidUpdateCheck(AndroidUpdateStatus.latest);
            },
            child: child!,
          ),
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => Navigator.of(context).push<void>(
                  MaterialPageRoute(
                    settings: RouteSettings(name: page),
                    builder: (_) =>
                        Scaffold(appBar: AppBar(title: const Text('编辑资料'))),
                  ),
                ),
                child: const Text('打开编辑页'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('打开编辑页'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('编辑资料'), findsOneWidget);
      expect(checks, 0);

      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 1));
      expect(checks, 1);
    });
  }
}
