import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:test/test.dart';
import 'package:xiaoqi_genkit_server/src/beta_auth.dart';
import 'package:xiaoqi_genkit_server/src/store.dart';

void main() {
  test('QQ binding and recovery are scoped to one verified beta account', () {
    final dir = Directory.systemTemp.createTempSync('pi-mail-');
    final store = CloudStore(root: dir.path);
    addTearDown(() {
      store.close();
      dir.deleteSync(recursive: true);
    });
    var now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final auth = BetaAuth(store, now: () => now);
    final owner = auth.redeem(
      auth.bootstrapOwner()['code'],
      base64UrlEncode(List.filled(32, 1)).replaceAll('=', ''),
    );
    String session(Map user) => BetaAuth.sessionKeyForDigest(
      sha256.convert(utf8.encode(user['access_token'] as String)).toString(),
    );
    final key = session(owner);
    final tester = auth.redeem(
      auth.issueInvite(key)['code'],
      base64UrlEncode(List.filled(32, 2)).replaceAll('=', ''),
    );
    final other = session(tester);
    const address = 'pi-binding-test@qq.com';
    const pepper = 'local-only-fixture';
    final error = throwsA(isA<BetaAuthException>());
    expect(auth.beginEmail(address, null, pepper), isNull);
    final code = auth.beginEmail(address, key, pepper)!;
    expect(() => auth.verifyEmail(address, code, other, pepper), error);
    expect(() => auth.verifyEmail(address, code, null, pepper), error);
    final result = auth.verifyEmail(address, code, key, pepper);
    expect(result['email'], address);
    expect(result['account_id'], owner['account_id']);
    expect(() => auth.verifyEmail(address, code, key, pepper), error);
    expect(() => auth.beginEmail('another@qq.com', key, pepper), error);
    now += 61;
    final login = auth.beginEmail(address, null, pepper)!;
    expect(
      auth.verifyEmail(address, login, null, pepper)['account_id'],
      owner['account_id'],
    );
    now += 61;
    final duplicate = auth.beginEmail(address, other, pepper)!;
    expect(() => auth.verifyEmail(address, duplicate, other, pepper), error);
  });
}
