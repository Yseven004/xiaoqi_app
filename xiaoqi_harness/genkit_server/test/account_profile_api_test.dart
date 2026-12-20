import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:genkit/genkit.dart' show CancellationToken;
import 'package:image/image.dart' as image;
import 'package:pi_resources/builtin_catalog.dart';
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

  test(
    'owner policy spans accounts and preserves hidden shortcuts and child choices',
    () async {
      const path = '/v1/builtin-skill-settings';
      Future<Response> configure(
        String id,
        bool enabled,
        int revision, {
        String token = 'device-a',
      }) => call(
        'PUT',
        path: '/v1/official-tools',
        token: token,
        body: {'id': id, 'enabled': enabled, 'revision': revision},
      );
      Future<Map> read([String token = 'other-device']) async =>
          jsonDecode(
                await (await call(
                  'GET',
                  path: path,
                  token: token,
                )).readAsString(),
              )
              as Map;
      final initial = await read();
      final tools = initial['official_tools'] as Map;
      expect(tools, officialToolDefaults);
      expect(tools[browserOperationId], isTrue);
      expect(
        tools.keys.where((k) => tools[k] == false),
        unorderedEquals(['online-book-search', 'isbn-scanner']),
      );
      expect(initial['official_revision'], 0);
      for (final token in ['legacy', 'device-b', 'other-device']) {
        expect(
          (await configure('isbn-scanner', true, 0, token: token)).statusCode,
          403,
        );
      }
      final key = 'auth-beta/account/$account';
      store.put(key, {
        'account_id': account,
        'role': 'owner',
      }, store.get(key)!.revision);
      expect((await configure('agent-core', false, 0)).statusCode, 400);
      expect(
        (await configure('conversation-notes-skill', false, 0)).statusCode,
        400,
      );
      const menu = 'builtin:conversation-notes';
      expect(
        (await call(
          'PUT',
          path: path,
          token: 'other-device',
          body: {'menu_item': menu, 'visible': false},
        )).statusCode,
        200,
      );
      expect((await read())['settings']['conversation-notes'], true);
      expect((await configure('conversation-notes', false, 0)).statusCode, 200);
      final off = await read();
      expect(off['settings']['conversation-notes'], false);
      expect(off['settings']['note-visualize'], false);
      expect(off['official_tools']['note-visualize'], true);
      expect((await configure('isbn-scanner', true, 0)).statusCode, 409);
      for (final body in [
        {'menu_item': menu, 'visible': true},
        {'id': 'conversation-notes', 'enabled': true},
      ]) {
        expect(
          (await call(
            'PUT',
            path: path,
            token: 'other-device',
            body: body,
          )).statusCode,
          403,
        );
      }
      expect(
        (await configure(
          'conversation-notes',
          true,
          off['official_revision'] as int,
          token: 'device-b',
        )).statusCode,
        200,
      );
      final restored = await read();
      expect(restored['settings']['note-visualize'], true);
      expect(restored['menu_overrides'], contains(menu));
      expect((await read('device-a'))['menu_overrides'], isNot(contains(menu)));
      expect(restored['official_tools']['isbn-scanner'], false);
      final revision = restored['official_revision'] as int;
      expect(
        (await configure('online-book-search', true, revision)).statusCode,
        200,
      );
      expect(
        (await call(
          'PUT',
          path: '/v1/book-search-settings',
          body: {'enabled': true},
        )).statusCode,
        200,
      );
      expect(
        (await configure(
          'online-book-search',
          false,
          (await read())['official_revision'] as int,
        )).statusCode,
        200,
      );
      expect(
        (await call(
          'PUT',
          path: '/v1/book-search-settings',
          body: {'enabled': true},
        )).statusCode,
        403,
      );
    },
  );

  test(
    'paused book endpoints reject old clients before invoking providers',
    () async {
      for (final (method, path) in [
        ('GET', '/v1/book-metadata/isbn?isbn=9787300000000'),
        ('PUT', '/v1/book-search-settings'),
        ('POST', '/v1/book-searches'),
        ('GET', '/v1/book-searches/test'),
        ('POST', '/v1/book-searches/test/stop'),
        ('POST', '/v1/book-searches/test/candidates/abc/resolve'),
        ('GET', '/v1/book-searches/test/candidates/abc/file'),
      ]) {
        expect((await call(method, path: path)).statusCode, 403, reason: path);
      }
      expect(
        jsonDecode(
          await (await call(
            'GET',
            path: '/v1/book-search-settings',
          )).readAsString(),
        ),
        {'enabled': false},
      );
    },
  );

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
