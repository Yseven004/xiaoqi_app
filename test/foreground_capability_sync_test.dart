import 'dart:async';
import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xiaoqi_app/config/release.dart';
import 'package:xiaoqi_app/features/capabilities/data/capability_cloud_sync.dart';
import 'package:xiaoqi_app/features/capabilities/data/capability_store.dart';
import 'package:xiaoqi_app/features/capabilities/data/foreground_capability_sync.dart';

const _a = '0123456789abcdef0123456789abcdef';
const _b = 'fedcba9876543210fedcba9876543210';

String _session(String id) => jsonEncode({
  'access_token': 'synthetic-sync-test-session-$id',
  'account_id': id,
  'role': 'tester',
  'expires_at': DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600,
});

http.Response _health() => http.Response(
  jsonEncode({'api_contract_version': apiContractVersion}),
  200,
);

http.Response _items() => http.Response('{"items":[]}', 200);

// Drain asynchronous response and cancellation events without advancing the
// retry clock under test.
Future<void> _flushRequests(WidgetTester tester) async {
  await tester.pump();
  for (var i = 0; i < 2; i++) {
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('前台能力同步', () {
    late CapabilityCloudSync cloud;
    late ForegroundCapabilitySync sync;
    late FutureOr<http.Response> Function() health;
    late FutureOr<http.Response> Function() capabilities;
    late List<String> failures;
    late List<String?> authorizations;
    late int checks;

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({
        'xiaoqi.auth.beta.session.v1': _session(_a),
      });
      failures = [];
      checks = 0;
      authorizations = [];
      health = _health;
      capabilities = _items;
      final client = MockClient((request) async {
        switch (request.url.path) {
          case '/health':
            checks++;
            return health();
          case '/v1/capabilities':
            authorizations.add(request.headers['authorization']);
            return capabilities();
          case '/v1/auth/session':
            return http.Response('{}', 200);
          case '/v1/auth/beta/email/verify':
            return http.Response(_session(_b), 201);
          default:
            throw StateError('Unexpected request: ${request.url.path}');
        }
      });
      addTearDown(client.close);
      cloud = CapabilityCloudSync.forTesting(client)..useBetaSessions();
      sync = ForegroundCapabilitySync(cloud, onFailure: failures.add);
    });

    tearDown(() => FlutterSecureStorage.setMockInitialValues({}));

    testWidgets('隧道返回 530 网页后先静默重试，连续失败只提示一次，恢复后停止', (tester) async {
      health = () => http.Response('<html>Error 1033</html>', 530);
      sync.resume();
      await _flushRequests(tester);
      expect(checks, 1);
      expect(failures, isEmpty);
      await tester.pump(const Duration(milliseconds: 1999));
      expect(checks, 1);
      await tester.pump(const Duration(milliseconds: 1));
      await _flushRequests(tester);
      expect(checks, 2);
      expect(failures.single, contains('自动重试'));
      await tester.pump(const Duration(milliseconds: 5999));
      expect(checks, 2);
      await tester.pump(const Duration(milliseconds: 1));
      await _flushRequests(tester);
      expect(checks, 3);
      expect(failures, hasLength(1));
      health = _health;
      await tester.pump(const Duration(seconds: 15));
      await _flushRequests(tester);
      await tester.pump(const Duration(minutes: 5));
      expect(checks, 4);
      expect(authorizations, hasLength(1));
      expect(failures, hasLength(1));
      sync.dispose();
    });

    for (final error in [
      TimeoutException('timeout'),
      http.ClientException('offline'),
    ]) {
      testWidgets('已通过健康检查，读取安装信息遇到 ${error.runtimeType} 后可自动恢复', (
        tester,
      ) async {
        capabilities = () => throw error;
        sync.resume();
        await _flushRequests(tester);
        expect(authorizations, hasLength(1));
        expect(failures, isEmpty);
        capabilities = _items;
        await tester.pump(const Duration(seconds: 2));
        await _flushRequests(tester);
        expect(authorizations, hasLength(2));
        await tester.pump(const Duration(minutes: 5));
        expect(authorizations, hasLength(2));
        expect(failures, isEmpty);
        sync.dispose();
      });
    }

    testWidgets('遇到 429 遵守 Retry-After，等待结束后恢复一次', (tester) async {
      capabilities = () =>
          http.Response('{}', 429, headers: {'retry-after': '13'});
      sync.resume();
      await _flushRequests(tester);
      expect(authorizations, hasLength(1));
      capabilities = _items;
      await tester.pump(const Duration(milliseconds: 12999));
      await _flushRequests(tester);
      expect(authorizations, hasLength(1));
      await tester.pump(const Duration(milliseconds: 1));
      await _flushRequests(tester);
      expect(authorizations, hasLength(2));
      await tester.pump(const Duration(minutes: 5));
      expect(authorizations, hasLength(2));
      expect(failures, isEmpty);
      sync.dispose();
    });

    for (final status in [401, 403]) {
      testWidgets('安装信息返回 $status 时立即提示，不自动重试', (tester) async {
        capabilities = () => http.Response('{}', status);
        sync.resume();
        await _flushRequests(tester);
        expect(failures, hasLength(1));
        await tester.pump(const Duration(minutes: 5));
        expect(authorizations, hasLength(1));
        sync.dispose();
      });
    }

    testWidgets('安装信息缺少标识时不写入部分数据、不自动重试', (tester) async {
      capabilities = () => http.Response('{"items":[{"id":"valid"},{}]}', 200);
      sync.resume();
      await _flushRequests(tester);
      expect(failures, hasLength(1));
      await tester.pump(const Duration(minutes: 5));
      expect(authorizations, hasLength(1));
      expect(await CapabilityStore.instance.list(includeDeleted: true), isEmpty);
      sync.dispose();
    });

    testWidgets('契约不匹配时立即提示，不自动重试', (tester) async {
      health = () =>
          http.Response('{"api_contract_version":"unsupported"}', 200);
      sync.resume();
      await _flushRequests(tester);
      expect(failures, hasLength(1));
      await tester.pump(const Duration(minutes: 5));
      expect(checks, 1);
      expect(authorizations, isEmpty);
      sync.dispose();
    });

    testWidgets('切换账号后旧会话的重试不能代新账号发请求', (tester) async {
      capabilities = () => http.Response('{}', 503);
      sync.resume();
      await _flushRequests(tester);
      expect(authorizations, hasLength(1));
      await cloud.signOut();
      await cloud.signInWithEmailCode(email: 'new@example.com', code: '123456');
      expect(await cloud.betaAccountId, _b);
      await tester.pump(const Duration(minutes: 5));
      expect(authorizations, hasLength(1));
      expect(failures, isEmpty);
      sync.dispose();
    });

    testWidgets('切换账号时新请求独立执行，旧请求迟到失败不通知或清除新请求', (tester) async {
      final oldReply = Completer<http.Response>();
      final newReply = Completer<http.Response>();
      capabilities = () => oldReply.future;
      sync.resume();
      await _flushRequests(tester);
      expect(authorizations, ['Bearer synthetic-sync-test-session-$_a']);
      await cloud.signOut();
      await cloud.signInWithEmailCode(email: 'new@example.com', code: '123456');
      capabilities = () => newReply.future;
      sync.resume();
      await _flushRequests(tester);
      expect(authorizations, [
        'Bearer synthetic-sync-test-session-$_a',
        'Bearer synthetic-sync-test-session-$_b',
      ]);
      final activeSync = cloud.syncNow();
      final activeRecords = cloud.syncCapabilityRecords();
      oldReply.complete(http.Response('{}', 403));
      await _flushRequests(tester);
      expect(cloud.syncNow(), same(activeSync));
      expect(cloud.syncCapabilityRecords(), same(activeRecords));
      newReply.complete(_items());
      await _flushRequests(tester);
      await activeSync;
      await tester.pump(const Duration(minutes: 5));
      expect(authorizations, hasLength(2));
      expect(failures, isEmpty);
      sync.dispose();
    });

    testWidgets('退到后台取消等待，回到前台立即同步，重复恢复只发一次', (tester) async {
      capabilities = () => http.Response('{}', 502);
      sync.resume();
      await _flushRequests(tester);
      expect(authorizations, hasLength(1));
      sync.pause();
      await tester.pump(const Duration(minutes: 5));
      expect(authorizations, hasLength(1));
      capabilities = _items;
      sync.resume();
      sync.resume();
      await _flushRequests(tester);
      expect(authorizations, hasLength(2));
      await tester.pump(const Duration(minutes: 5));
      expect(authorizations, hasLength(2));
      expect(failures, isEmpty);
      sync.dispose();
    });

    testWidgets('销毁时已发出的请求即使迟到失败，也不再通知或重试', (tester) async {
      final pending = Completer<http.Response>();
      capabilities = () => pending.future;
      sync.resume();
      await _flushRequests(tester);
      expect(authorizations, hasLength(1));
      sync.dispose();
      pending.complete(http.Response('{}', 503));
      await _flushRequests(tester);
      await tester.pump(const Duration(minutes: 5));
      expect(authorizations, hasLength(1));
      expect(failures, isEmpty);
    });

    testWidgets('未登录时不发请求、不提示', (tester) async {
      FlutterSecureStorage.setMockInitialValues({});
      sync.resume();
      await _flushRequests(tester);
      await tester.pump(const Duration(minutes: 5));
      expect(checks, 0);
      expect(authorizations, isEmpty);
      expect(failures, isEmpty);
      sync.dispose();
    });

    for (final stall in [false, true]) {
      testWidgets(stall ? '下载停滞时中止旧请求再重试' : '安装包持续下载超过 20 秒仍能同步', (
        tester,
      ) async {
        final stream = StreamController<List<int>>();
        var aborted = false;
        var loads = 0;
        final client = MockClient.streaming((request, _) async {
          if (request.url.path == '/health') {
            return http.StreamedResponse(
              Stream.value(_health().bodyBytes),
              200,
            );
          }
          if (++loads > 1) {
            return http.StreamedResponse(Stream.value(_items().bodyBytes), 200);
          }
          final abort = (request as http.AbortableRequest).abortTrigger!;
          unawaited(abort.then((_) => aborted = true));
          return http.StreamedResponse(stream.stream, 200);
        });
        addTearDown(client.close);
        final other = CapabilityCloudSync.forTesting(client)..useBetaSessions();
        final foreground = ForegroundCapabilitySync(
          other,
          onFailure: failures.add,
        );
        foreground.resume();
        await _flushRequests(tester);
        expect(loads, 1);
        stream.add(utf8.encode('{"items":'));
        await tester.pump();
        if (stall) {
          await tester.pump(const Duration(seconds: 20));
          await _flushRequests(tester);
          expect(aborted, isTrue);
          expect(loads, 1);
          await tester.pump(const Duration(seconds: 2));
          await _flushRequests(tester);
          expect(loads, 2);
        } else {
          await tester.pump(const Duration(seconds: 12));
          stream.add(utf8.encode('['));
          await tester.pump();
          await tester.pump(const Duration(seconds: 12));
          stream.add(utf8.encode(']}'));
        }
        unawaited(stream.close());
        await _flushRequests(tester);
        await tester.pump(const Duration(minutes: 3));
        expect(loads, stall ? 2 : 1);
        expect(aborted, stall);
        expect(failures, isEmpty);
        foreground.dispose();
        sync.dispose();
      });
    }
  });
}
