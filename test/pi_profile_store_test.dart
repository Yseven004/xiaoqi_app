import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xiaoqi_app/config/release.dart';
import 'package:xiaoqi_app/features/capabilities/data/capability_cloud_sync.dart';
import 'package:xiaoqi_app/pages/pi_profile_editor_page.dart';
import 'package:xiaoqi_app/services/account_storage.dart';
import 'package:xiaoqi_app/services/pi_profile_store.dart';

const _account = '1234567890abcdef1234567890abcdef';
const _token = 'beta-test-token-0000000000000000';
const _cacheKey = 'pi.profile.cache.v1.$_account';

http.Response _profile(String nickname, int revision) => http.Response.bytes(
  utf8.encode(
    jsonEncode(PiProfile(nickname: nickname, revision: revision).toJson()),
  ),
  200,
);

PiProfileStore _store(Future<http.Response> Function(http.Request) profile) {
  final client = MockClient((request) async {
    if (request.url.path == '/health') {
      return http.Response(
        jsonEncode({'api_contract_version': apiContractVersion}),
        200,
      );
    }
    expect(request.url.path, endsWith('/v1/account/profile'));
    expect(request.headers['Authorization'], 'Bearer $_token');
    return profile(request);
  });
  addTearDown(client.close);
  final store = PiProfileStore.forTesting(
    CapabilityCloudSync.forTesting(client),
    client,
  );
  addTearDown(store.dispose);
  return store;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    AccountStorage.select(_account);
    FlutterSecureStorage.setMockInitialValues({
      'xiaoqi.auth.beta.session.v1': jsonEncode({
        'access_token': _token,
        'account_id': _account,
        'expires_at': DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600,
        'role': 'tester',
      }),
    });
    SharedPreferences.setMockInitialValues({
      _cacheKey: jsonEncode(
        const PiProfile(nickname: '离线昵称', revision: 7).toJson(),
      ),
    });
  });
  tearDown(() => AccountStorage.select(null));

  test(
    'offline cache survives GET failure and writes use the profile revision',
    () async {
      var available = false;
      var stale = true;
      final store = _store((request) async {
        if (request.method == 'GET') {
          return available ? _profile('云端昵称', 8) : http.Response('{}', 503);
        }
        expect(request.method, 'PUT');
        expect(jsonDecode(request.body), {
          'nickname': '我的昵称',
          'avatar_base64': null,
          'revision': 8,
        });
        return stale ? http.Response('{}', 409) : _profile('我的昵称', 9);
      });

      expect(await store.refresh(), isFalse);
      expect(store.value.nickname, '离线昵称');
      available = true;
      expect(await store.refresh(), isTrue);
      expect(store.value.nickname, '云端昵称');
      const draft = PiProfile(nickname: '我的昵称', revision: 8);
      await expectLater(store.save(draft), throwsA(isA<PiProfileConflict>()));
      expect(store.value.nickname, '云端昵称');
      stale = false;
      await store.save(draft);
      expect(store.value.nickname, '我的昵称');
      expect(store.value.revision, 9);
      await store.clear();
    },
  );

  test(
    'a response that finishes after closing the account cannot restore identity',
    () async {
      final requested = Completer<void>();
      final response = Completer<http.Response>();
      final store = _store((request) {
        requested.complete();
        return response.future;
      });

      final refresh = store.refresh();
      await requested.future;
      expect(store.value.nickname, '离线昵称');
      final clearing = store.clear();
      AccountStorage.select(null);
      expect(store.value.displayName, 'π 用户');
      response.complete(_profile('旧账号资料', 9));
      expect(await refresh, isFalse);
      await clearing;
      expect(store.value.displayName, 'π 用户');
      expect(
        (await SharedPreferences.getInstance()).containsKey(_cacheKey),
        isFalse,
      );
    },
  );

  testWidgets(
    'profile editor rebases a conflict and keeps the draft on failure',
    (tester) async {
      var writes = 0;
      final pendingSave = Completer<PiProfile>();
      final store = _EditorStore((draft) async {
        writes++;
        expect(draft.nickname, '我的新昵称');
        expect(draft.revision, writes == 1 ? 8 : 9);
        return switch (writes) {
          1 => throw const PiProfileConflict(),
          2 => throw StateError('Service unavailable'),
          _ => pendingSave.future,
        };
      });
      addTearDown(store.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () => Navigator.of(context).push<void>(
                MaterialPageRoute(
                  builder: (_) => PiProfileEditorPage(profiles: store),
                ),
              ),
              child: const Text('打开编辑'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('打开编辑'));
      await tester.pumpAndSettle();
      final field = find.byType(TextField);
      final done = find.text('完成');
      await tester.enterText(field, '我的新昵称');
      await tester.pump();
      await tester.tap(done);
      await tester.pumpAndSettle();
      expect(writes, 1);
      expect(find.text('已读取其他设备更新，请确认草稿后再点完成'), findsOneWidget);
      expect(find.text('我的新昵称'), findsOneWidget);
      expect(find.text('重新读取个人资料'), findsNothing);

      await tester.tap(done);
      await tester.pumpAndSettle();
      expect(find.text('暂时无法保存，草稿已保留。请稍后重试'), findsOneWidget);
      expect(find.text('我的新昵称'), findsOneWidget);

      await tester.tap(done);
      await tester.pumpAndSettle();
      expect(find.text('正在保存…'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('个人资料'), findsOneWidget);
      pendingSave.complete(const PiProfile(nickname: '我的新昵称', revision: 10));
      await tester.pumpAndSettle();
      expect(find.text('打开编辑'), findsOneWidget);
      expect(store.value.nickname, '我的新昵称');
    },
  );

  testWidgets(
    'default avatar goes straight to gallery, chosen photo saves only on Done',
    (tester) async {
      PiProfile? saved;
      final photo = base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8'
        '/x8AAwMCAO+jkKsAAAAASUVORK5CYII=',
      );
      final store = _EditorStore((draft) async => saved = draft);
      addTearDown(store.dispose);
      await tester.pumpWidget(
        MaterialApp(home: PiProfileEditorPage(profiles: store)),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('更换头像'));
      await tester.pumpAndSettle();
      expect(store.pickCount, 1);
      expect(store.value.avatarBytes, isNull);
      expect(saved, isNull);
      expect(find.text('从相册选择'), findsNothing);
      store.nextPhoto = photo;
      await tester.tap(find.byTooltip('更换头像'));
      await tester.pumpAndSettle();
      expect(store.pickCount, 2);
      expect(saved, isNull);
      expect(store.value.avatarBytes, isNull);
      await tester.tap(find.text('完成'));
      await tester.pumpAndSettle();
      expect(saved?.avatarBytes, same(photo));
      expect(saved?.nickname, '原昵称');
    },
  );

  testWidgets(
    'gallery cancellation keeps nickname, existing avatar and pending edits',
    (tester) async {
      final avatar = base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8'
        '/x8AAwMCAO+jkKsAAAAASUVORK5CYII=',
      );
      PiProfile? saved;
      final store = _EditorStore(
        (draft) async => saved = draft,
        initial: PiProfile(nickname: '原昵称', revision: 8, avatarBytes: avatar),
      );
      addTearDown(store.dispose);
      await tester.pumpWidget(
        MaterialApp(home: PiProfileEditorPage(profiles: store)),
      );
      await tester.pumpAndSettle();
      final avatarButton = find.byTooltip('更换头像');
      await tester.tap(avatarButton);
      await tester.pumpAndSettle();
      expect(store.pickCount, 1);
      expect(find.text('从相册选择'), findsNothing);
      expect(find.text('移除头像'), findsNothing);
      expect(
        tester
            .widget<TextButton>(find.widgetWithText(TextButton, '完成'))
            .onPressed,
        isNull,
      );
      final field = find.byType(TextField);
      await tester.enterText(field, '昵称草稿');
      await tester.tap(avatarButton);
      await tester.pumpAndSettle();
      expect(store.pickCount, 2);
      expect(tester.widget<TextField>(field).focusNode!.hasFocus, isFalse);
      expect(saved, isNull);
      await tester.tap(find.text('完成'));
      await tester.pumpAndSettle();
      expect(saved?.nickname, '昵称草稿');
      expect(saved?.avatarBytes, same(avatar));
    },
  );

  testWidgets(
    'restored avatar opens gallery directly, cancelling keeps the draft',
    (tester) async {
      final avatar = base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8'
        '/x8AAwMCAO+jkKsAAAAASUVORK5CYII=',
      );
      PiProfile? saved;
      final store = _EditorStore(
        (draft) async => saved = draft,
        initial: const PiProfile(),
        recovered: (
          nickname: '选图前昵称',
          nicknameEdited: false,
          revision: 8,
          avatarBytes: avatar,
        ),
      );
      addTearDown(store.dispose);
      await tester.pumpWidget(
        MaterialApp(home: PiProfileEditorPage(profiles: store)),
      );
      await tester.pumpAndSettle();
      final badge = find.byIcon(Icons.photo_camera_rounded);
      final field = find.byType(TextField);
      final fieldTop = tester.getTopLeft(field).dy;
      expect(find.text('选图前昵称'), findsOneWidget);
      await tester.tapAt(tester.getCenter(badge));
      await tester.pumpAndSettle();
      expect(find.text('从相册选择'), findsNothing);
      expect(find.text('移除头像'), findsNothing);
      expect(store.pickCount, 1);
      expect(find.byType(Image), findsWidgets);
      expect(tester.getTopLeft(field).dy, fieldTop);
      expect(find.text('选图前昵称'), findsOneWidget);

      await tester.tapAt(tester.getCenter(badge));
      await tester.pumpAndSettle();
      expect(find.text('从相册选择'), findsNothing);
      expect(store.pickCount, 2);
      await tester.tap(find.text('完成'));
      await tester.pumpAndSettle();
      expect(saved?.nickname, '选图前昵称');
      expect(saved?.revision, 8);
      expect(saved?.avatarBytes, same(avatar));
    },
  );
}

class _EditorStore extends PiProfileStore {
  _EditorStore(
    this._onSave, {
    PiProfile initial = const PiProfile(nickname: '原昵称', revision: 8),
    this.recovered,
  }) : super.forTesting(
         CapabilityCloudSync.instance,
         MockClient((_) => throw StateError('Unexpected request')),
       ) {
    value = initial;
  }

  final Future<PiProfile> Function(PiProfile) _onSave;
  final PiAvatarDraft? recovered;
  int pickCount = 0;
  Uint8List? nextPhoto;

  @override
  Future<PiAvatarDraft?> takeRecoveredAvatar() async => recovered;

  @override
  Future<Uint8List?> pickAvatar({
    required String nickname,
    required bool nicknameEdited,
    required int revision,
  }) async {
    pickCount++;
    return nextPhoto;
  }

  @override
  Future<bool> refresh() async {
    value = const PiProfile(nickname: '其他设备昵称', revision: 9);
    return true;
  }

  @override
  Future<void> save(PiProfile draft) async => value = await _onSave(draft);
}
