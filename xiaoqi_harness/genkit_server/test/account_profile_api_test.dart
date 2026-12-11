import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:genkit/genkit.dart' show CancellationToken;
import 'package:image/image.dart' as image;
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';
import 'package:xiaoqi_genkit_server/src/agent_runtime.dart';
import 'package:xiaoqi_genkit_server/src/api.dart';
import 'package:xiaoqi_genkit_server/src/beta_auth.dart';
import 'package:xiaoqi_genkit_server/src/release.dart';
import 'package:xiaoqi_genkit_server/src/store.dart';

class _UnusedRuntime implements XiaoqiAgentRuntime {
  @override
  Future<String> run({
    required String tenantId,
    required String taskId,
    required Map<String, dynamic> request,
    required void Function(String) onDelta,
    required CancellationToken cancellation,
    void Function()? onImageGenerationStarted,
  }) => throw UnimplementedError();
}

void main() {
  const account = '11111111111111111111111111111111';
  const otherAccount = '22222222222222222222222222222222';
  late CloudStore store;
  late XiaoqiApi api;

  String digest(String token) => sha256.convert(utf8.encode(token)).toString();
  String betaKey(String token) => BetaAuth.sessionKeyForDigest(digest(token));

  setUp(() {
    final root = Directory.systemTemp.createTempSync('pi-profile-api-');
    store = CloudStore(root: root.path);
    api = XiaoqiApi(store, _UnusedRuntime());
    for (final id in [account, otherAccount]) {
      store.put('auth-beta/account/$id', {
        'account_id': id,
        'role': 'tester',
      }, null);
    }
    final expiration = DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600;
    for (final (token, id) in [
      ('device-a', account),
      ('device-b', account),
      ('other-device', otherAccount),
    ]) {
      store.put(betaKey(token), {
        'account_id': id,
        'tenant_id': id,
        'device_id': token,
        'auth_method': 'beta',
        'expires_at': expiration,
      }, null);
    }
    store.put('device/${digest('legacy')}', {
      'tenant_id': 'personal',
      'device_id': 'legacy',
      'auth_method': 'email',
      'account_email': 'tester@example.com',
    }, null);
    addTearDown(() async {
      await api.close();
      store.close();
      await root.delete(recursive: true);
    });
  });

  Future<Response> call(
    String method, {
    String? token = 'device-a',
    String path = '/v1/account/profile',
    Object? body,
  }) => api.router.call(
    Request(
      method,
      Uri.parse('http://localhost$path'),
      headers: {
        'x-xiaoqi-contract': apiContractVersion,
        if (token != null) 'authorization': 'Bearer $token',
        if (body != null) 'content-type': 'application/json',
      },
      body: body is Map ? jsonEncode(body) : body,
    ),
  );

  Future<Map<String, dynamic>> profile(Response response) async {
    expect(response.statusCode, 200);
    expect(response.headers['cache-control'], 'no-store');
    return jsonDecode(await response.readAsString()) as Map<String, dynamic>;
  }

  Map<String, Object?> save({
    String nickname = '读者',
    String? avatar,
    int revision = 0,
  }) => {'nickname': nickname, 'avatar_base64': avatar, 'revision': revision};

  test('requires a π account and preserves legacy account access', () async {
    expect((await call('GET', token: null)).statusCode, 401);
    expect((await call('GET', token: 'legacy')).statusCode, 403);
    expect((await call('PUT', body: save(), token: 'legacy')).statusCode, 403);
    expect(
      (await call('GET', token: 'legacy', path: '/v1/auth/me')).statusCode,
      200,
    );
  });

  test(
    'shares normalized profile only between the same account devices',
    () async {
      const fresh = {'nickname': '', 'avatar_base64': null, 'revision': 0};
      expect(await profile(await call('GET')), fresh);
      final original = image.Image(
        width: 3,
        height: 3,
        numChannels: 4,
        textData: {'Comment': 'source metadata'},
      )..setPixelRgba(0, 0, 45, 125, 210, 195);
      final stored = await profile(
        await call(
          'PUT',
          body: {
            ...save(
              nickname: '  林宁  ',
              avatar: base64Encode(image.encodePng(original)),
            ),
            'account_id': otherAccount,
          },
        ),
      );
      expect(stored['nickname'], '林宁');
      expect(stored['revision'], 1);
      final avatar = image.decodePng(
        base64Decode(stored['avatar_base64'] as String),
      )!;
      expect(avatar.textData ?? {}, isEmpty);
      expect(avatar.getPixel(0, 0), original.getPixel(0, 0));
      expect(await profile(await call('GET', token: 'device-b')), stored);
      expect(await profile(await call('GET', token: 'other-device')), fresh);
    },
  );

  test('rejects a stale write and permits an explicit avatar reset', () async {
    final avatar = base64Encode(
      image.encodePng(image.Image(width: 2, height: 2)),
    );
    final first = await profile(await call('PUT', body: save(avatar: avatar)));
    expect(
      (await call(
        'PUT',
        token: 'device-b',
        body: save(nickname: '过期编辑'),
      )).statusCode,
      409,
    );
    expect(await profile(await call('GET')), first);
    final current = await profile(
      await call(
        'PUT',
        token: 'device-b',
        body: save(nickname: '', revision: 1),
      ),
    );
    expect(current, {'nickname': '', 'avatar_base64': null, 'revision': 2});
  });

  test('validates nickname and avatar before persisting either', () async {
    for (final invalid in [
      save(nickname: '一' * 25),
      save(nickname: '名称\n换行'),
      save(avatar: base64Encode(utf8.encode('not an image'))),
      save(
        avatar: base64Encode(
          image.encodePng(image.Image(width: 257, height: 257)),
        ),
      ),
      save(
        avatar: base64Encode(image.encodePng(image.Image(width: 3, height: 2))),
      ),
      {'nickname': '无头像字段', 'revision': 0},
    ]) {
      expect((await call('PUT', body: invalid)).statusCode, 400);
    }
    expect(await profile(await call('GET')), {
      'nickname': '',
      'avatar_base64': null,
      'revision': 0,
    });
  });

  test('signing out during an upload prevents the save', () async {
    final loading = Completer<void>();
    final body = StreamController<List<int>>(onListen: loading.complete);
    final request = call('PUT', body: body.stream);
    await loading.future;
    final session = store.get(betaKey('device-a'))!;
    store.put(betaKey('device-a'), {
      ...session.value,
      'revoked_at': 1,
    }, session.revision);
    body.add(utf8.encode(jsonEncode(save())));
    await body.close();
    expect((await request).statusCode, 401);
    expect(
      (await profile(await call('GET', token: 'device-b')))['revision'],
      0,
    );
  });
}
