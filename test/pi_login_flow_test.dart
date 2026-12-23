import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:xiaoqi_app/config/release.dart';
import 'package:xiaoqi_app/features/capabilities/data/capability_cloud_sync.dart';
import 'package:xiaoqi_app/main.dart';
import 'package:xiaoqi_app/pages/home_page.dart';
import 'package:xiaoqi_app/pages/pi_login_page.dart';
import 'package:xiaoqi_app/pages/pi_settings_page.dart';
import 'package:xiaoqi_app/services/account_storage.dart';

const _a = '0123456789abcdef0123456789abcdef';
const _b = 'fedcba9876543210fedcba9876543210';

Map<String, Object?> _session(String id) => {
  'access_token': 'synthetic-session-for-login-test-$id',
  'account_id': id,
  'role': 'tester',
  'email': id == _a ? 'example@example.com' : null,
  'expires_at': DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600,
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  testWidgets('设置取消、失败重试、直接退出、邀请码切换账号、邮箱重新登录、失效返回登录', (tester) async {
    final root = Directory.systemTemp.createTempSync('pi-flow-');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const paths = MethodChannel('plugins.flutter.io/path_provider');
    const links = MethodChannel('com.llfbandit.app_links/events');
    messenger.setMockMethodCallHandler(paths, (_) async => root.path);
    messenger.setMockMethodCallHandler(links, (_) async => null);
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({
      'xiaoqi.auth.beta.session.v1': jsonEncode(_session(_a)),
    });
    var attempts = 0;
    var revoked = false;
    final client = MockClient((req) async {
      switch (req.url.path) {
        case '/health':
          return http.Response(
            jsonEncode({
              'api_contract_version': apiContractVersion,
              'release_id': releaseId,
              'beta_invite_login': true,
            }),
            200,
          );
        case '/v1/auth/me':
          return http.Response('{}', revoked ? 401 : 200);
        case '/v1/auth/session':
          expect(req.method, 'DELETE');
          attempts++;
          return http.Response('{}', attempts == 1 ? 503 : 200);
        case '/v1/auth/invite/redeem':
          expect(jsonDecode(req.body)['code'], 'TEST-INVITE');
          return http.Response(jsonEncode(_session(_b)), 201);
        case '/v1/auth/beta/email/start':
          return http.Response('{}', 202);
        case '/v1/auth/beta/email/verify':
          expect(jsonDecode(req.body)['code'], '123456');
          return http.Response(jsonEncode(_session(_a)), 201);
        default:
          return http.Response('{}', 503);
      }
    });
    http.runWithClient(
      () => CapabilityCloudSync.instance.useBetaSessions(),
      () => client,
    );
    AccountStorage.select(null);
    await tester.binding.setSurfaceSize(const Size(800, 1280));
    addTearDown(() async {
      await tester.binding.setSurfaceSize(null);
      AccountStorage.select(null);
      client.close();
      messenger.setMockMethodCallHandler(paths, null);
      messenger.setMockMethodCallHandler(links, null);
      FlutterSecureStorage.setMockInitialValues({});
      await root.delete(recursive: true);
    });
    Future<void> pump([int steps = 10]) async {
      for (int i = 0; i < steps; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 18)),
        );
        await tester.pump(const Duration(milliseconds: 80));
      }
      expect(tester.takeException(), isNull);
    }

    Future<void> tap(String label) async {
      final target = find.text(label);
      expect(target, findsOneWidget);
      await tester.ensureVisible(target);
      await tester.pump();
      await tester.tap(target);
      await pump();
    }

    Future<void> acceptTerms() async {
      final target = find.byKey(const ValueKey('pi-login-terms'));
      expect(target, findsOneWidget);
      await tester.ensureVisible(target);
      await tester.pump();
      await tester.tap(target);
      await pump();
    }

    Future<void> settings() async {
      expect(find.byType(HomePage), findsOneWidget);
      tester.widget<HomePage>(find.byType(HomePage)).onOpenAccount!();
      await pump();
      expect(find.byType(PiSettingsPage), findsOneWidget);
    }

    void loggedOut() {
      expect(find.byType(PiLoginPage), findsOneWidget);
      expect(find.text('用邮箱登录'), findsOneWidget);
      expect(find.text('输入邀请码'), findsOneWidget);
      expect(find.text('关闭 π'), findsNothing);
      expect(find.byType(HomePage, skipOffstage: false), findsNothing);
      expect(find.byType(PiSettingsPage, skipOffstage: false), findsNothing);
      expect(
        Navigator.canPop(tester.element(find.byType(PiLoginPage))),
        isFalse,
      );
      expect(() => AccountStorage.current, throwsStateError);
    }

    await tester.pumpWidget(const MyApp());
    await pump(24);
    await settings();
    final oldSettings = tester.widget<PiSettingsPage>(
      find.byType(PiSettingsPage),
    );
    await tap('退出登录');
    await tap('取消');
    expect(attempts, 0);
    await tap('退出登录');
    await tap('退出');
    expect(attempts, 1);
    expect(find.text('退出登录失败'), findsOneWidget);
    expect(AccountStorage.current.accountId, _a);
    await tap('退出登录');
    await tap('退出');
    loggedOut();
    expect(attempts, 2);
    await acceptTerms();
    await tap('输入邀请码');
    await tester.enterText(find.byType(TextField), ' TEST-INVITE ');
    await tap('进入 π');
    await pump(20);
    expect(AccountStorage.current.accountId, _b);
    oldSettings.onSignOut();
    await settings();
    await tap('退出登录');
    expect(find.textContaining('还没绑定邮箱'), findsOneWidget);
    await tap('退出');
    loggedOut();
    await acceptTerms();
    await tap('用邮箱登录');
    await tester.enterText(find.byType(TextField), 'example@example.com');
    await tap('获取验证码');
    await tester.enterText(find.byType(TextField).last, '123456');
    await tap('登录原账号');
    await pump(20);
    expect(AccountStorage.current.accountId, _a);
    await settings();
    revoked = true;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await pump(16);
    loggedOut();
    // Only a staged archive needs the cold-start screen.
    revoked = false;
    await acceptTerms();
    await tap('输入邀请码');
    await tester.enterText(find.byType(TextField), 'TEST-INVITE');
    await tap('进入 π');
    await pump(20);
    await settings();
    tester
        .widget<PiSettingsPage>(find.byType(PiSettingsPage))
        .onRestoreQueued();
    await pump();
    expect(find.text('备份已就绪。重新打开 π 后开始恢复。'), findsOneWidget);
    expect(find.text('关闭 π'), findsOneWidget);
    expect(find.byType(PiLoginPage), findsNothing);
    expect(await CapabilityCloudSync.instance.betaAccountId, _b);
    await tester.pumpWidget(const SizedBox.shrink());
    await pump(2);
  }, timeout: const Timeout(Duration(minutes: 3)));

  test('先前的退出请求迟到时，不能把新登录的设备会话清掉', () async {
    FlutterSecureStorage.setMockInitialValues({
      'xiaoqi.auth.beta.session.v1': jsonEncode(_session(_a)),
    });
    final started = Completer<void>();
    final reply = Completer<http.Response>();
    final client = MockClient((request) async {
      if (request.method == 'DELETE') {
        started.complete();
        return reply.future;
      }
      return http.Response(jsonEncode(_session(_b)), 201);
    });
    addTearDown(client.close);
    final cloud = CapabilityCloudSync.forTesting(client)..useBetaSessions();
    final pending = cloud.signOut();
    await started.future;
    await cloud.signInWithEmailCode(email: 'new@example.com', code: '123456');
    final result = expectLater(pending, throwsStateError);
    reply.complete(http.Response('{}', 200));
    await result;
    expect(await cloud.betaAccountId, _b);
    FlutterSecureStorage.setMockInitialValues({});
  });
}
