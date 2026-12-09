import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:uuid/uuid.dart';

import 'store.dart';

class BetaAuthException implements Exception {
  const BetaAuthException(this.status, this.message);

  final int status;
  final String message;
}

/// Internal accounts and device credentials for the invite-only release.
class BetaAuth {
  BetaAuth(this.store, {int Function()? now}) : _now = now ?? _unixTime;

  final CloudStore store;
  final int Function() _now;
  static final _random = Random.secure();
  static const _alphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
  static const _ownerKey = 'auth-beta/owner';
  static const _invitePrefix = 'auth-beta/invite/';
  static const _invalidCode = BetaAuthException(401, '验证码无效或已过期，请重新获取');
  static const _invalidSession = BetaAuthException(401, '登录状态已失效，请重新登录');
  static final _invitePattern = RegExp('^[$_alphabet]{16}\$');
  static final _secretPattern = RegExp(r'^[A-Za-z0-9_-]{43}$');
  static final _idPattern = RegExp(r'^[a-f0-9]{32}$');

  Map<String, dynamic> bootstrapOwner({int validHours = 24}) =>
      store.writeTransaction(() {
        final state = store.get(_ownerKey);
        if (state?.value['account_id'] != null) {
          throw const BetaAuthException(409, '已开通负责人账号');
        }
        final invite = _writeInvite('owner', validHours);
        final previous = state?.value['invite_id'];
        if (previous is String) store.delete('$_invitePrefix$previous');
        store.put(_ownerKey, {
          'invite_id': invite['invite_id'],
        }, state?.revision);
        return invite;
      });

  Map<String, dynamic> issueInvite(String sessionKey, {int validHours = 168}) =>
      store.writeTransaction(() {
        _requireOwner(sessionKey);
        return _writeInvite('tester', validHours);
      });

  Map<String, dynamic> _writeInvite(String role, int validHours) {
    if (validHours < 1 || validHours > 720) {
      throw const FormatException('邀请码有效期须为 1 到 720 小时');
    }
    final code = List.generate(
      16,
      (_) => _alphabet[_random.nextInt(_alphabet.length)],
    ).join();
    final id = _hash(code);
    final expiresAt = _now() + 3600 * validHours;
    store.put('$_invitePrefix$id', {
      'role': role,
      'expires_at': expiresAt,
    }, null);
    return {
      'code': List.generate(
        4,
        (index) => code.substring(index * 4, index * 4 + 4),
      ).join('-'),
      'invite_id': id,
      'expires_at': expiresAt,
    };
  }

  void revokeInvite(String sessionKey, String id) => store.writeTransaction(() {
    _requireOwner(sessionKey);
    final invite = store.get('$_invitePrefix$id');
    if (invite == null || invite.value['role'] != 'tester') {
      throw const BetaAuthException(404, '邀请码不存在');
    }
    if (invite.value['account_id'] != null) {
      throw const BetaAuthException(409, '邀请码已使用，请撤销对应账号的内测资格');
    }
    store.put('$_invitePrefix$id', {
      ...invite.value,
      'revoked_at': _now(),
    }, invite.revision);
  });

  void revokeTester(String sessionKey, String accountId) =>
      store.writeTransaction(() {
        _requireOwner(sessionKey);
        final account = store.get(_accountKey(accountId));
        if (account == null || account.value['role'] != 'tester') {
          throw const BetaAuthException(404, '内测账号不存在');
        }
        if (account.value['revoked_at'] != null) return;
        store.put(_accountKey(accountId), {
          ...account.value,
          'revoked_at': _now(),
        }, account.revision);
      });

  /// Owner view for finding issued invitation IDs and tester accounts.
  List<Map<String, dynamic>> invitations(String sessionKey, {String? afterId}) {
    _requireOwner(sessionKey);
    if (afterId != null && !RegExp(r'^[a-f0-9]{64}$').hasMatch(afterId)) {
      throw const FormatException('分页位置无效');
    }
    return <Map<String, dynamic>>[
      for (final (key, doc) in store.list(
        _invitePrefix,
        afterKey: afterId == null ? null : '$_invitePrefix$afterId',
        limit: 51,
      ))
        if (doc.value['role'] == 'tester')
          {
            'invite_id': key.substring(_invitePrefix.length),
            'account_id': doc.value['account_id'],
            'expires_at': doc.value['expires_at'],
            'status': _inviteStatus(doc.value),
          },
    ].take(50).toList();
  }

  String _inviteStatus(Map<String, dynamic> invite) {
    if (invite['account_id'] case final String accountId) {
      return _activeAccount(accountId) == null ? 'revoked' : 'redeemed';
    }
    if (invite['revoked_at'] != null) return 'revoked';
    if ((invite['expires_at'] as int) <= _now()) return 'expired';
    return 'issued';
  }

  Map<String, dynamic> redeem(Object? input, Object? secret) {
    final code = (input is String ? input : '')
        .replaceAll(RegExp(r'[\s-]'), '')
        .toUpperCase();
    if (!_invitePattern.hasMatch(code)) {
      throw const BetaAuthException(400, '请输入完整的邀请码');
    }
    if (secret is! String || !_secretPattern.hasMatch(secret)) {
      throw const FormatException('设备兑换凭据无效');
    }
    final key = '$_invitePrefix${_hash(code)}';
    final token = base64Url
        .encode(
          Hmac(
            sha256,
            base64Url.decode(base64Url.normalize(secret)),
          ).convert(utf8.encode('pi-beta-invite-session:$code')).bytes,
        )
        .replaceAll('=', '');
    final sessionKey = sessionKeyForDigest(_hash(token));
    return store.writeTransaction(() {
      final invite = store.get(key);
      if (invite == null) throw const BetaAuthException(404, '邀请码无效');
      if (invite.value['revoked_at'] != null) {
        throw const BetaAuthException(410, '邀请码已撤销');
      }
      if (invite.value['account_id'] case final String usedBy) {
        final session = store.get(sessionKey)?.value;
        final account = accountForDevice(session);
        if (session == null ||
            account?['account_id'] != usedBy ||
            invite.value['session_key'] != sessionKey) {
          throw const BetaAuthException(409, '邀请码已使用');
        }
        return {...sessionSummary(session, account!), 'access_token': token};
      }
      if ((invite.value['expires_at'] as int) <= _now()) {
        throw const BetaAuthException(410, '邀请码已过期');
      }
      final id = const Uuid().v4().replaceAll('-', '');
      final account = <String, dynamic>{
        'account_id': id,
        'role': invite.value['role'],
        'created_at': _now(),
      };
      if (account['role'] == 'owner') {
        final state = store.get(_ownerKey);
        if (state == null ||
            state.value['account_id'] != null ||
            state.value['invite_id'] != key.substring(_invitePrefix.length)) {
          throw const BetaAuthException(409, '负责人邀请码已更换或使用');
        }
        store.put(_ownerKey, {
          ...state.value,
          'account_id': id,
        }, state.revision);
      }
      store.put(_accountKey(id), account, null);
      store.put(key, {
        ...invite.value,
        'account_id': id,
        'session_key': sessionKey,
      }, invite.revision);
      return _createSession(account, token);
    });
  }

  /// Returns the code to send only when this request opens a new challenge.
  String? beginEmail(String email, String? sessionKey, String pepper) =>
      store.writeTransaction(() {
        final binding = sessionKey != null;
        final account = binding
            ? _requireBetaSession(sessionKey)
            : _accountForEmail(email);
        if (account == null) return null;
        if (binding && account['email'] != null && account['email'] != email) {
          throw const BetaAuthException(409, '此账号已绑定邮箱');
        }
        final now = _now();
        final hash = _hash(email);
        final targetLimit = 'auth-beta/mail-limit/address/$hash';
        final senderLimit = binding
            ? 'auth-beta/mail-limit/account/${account['account_id']}'
            : null;
        if (!_canSend(targetLimit, now) ||
            (senderLimit != null && !_canSend(senderLimit, now))) {
          return null;
        }
        final code = _random.nextInt(1000000).toString().padLeft(6, '0');
        final key = _challengeKey(email, binding);
        store.put(key, {
          'account_id': account['account_id'],
          'code_hash': _codeHash(key, code, pepper),
          'expires_at': now + 600,
          'attempts': 0,
        }, store.get(key)?.revision);
        _recordSend(targetLimit, now);
        if (senderLimit != null) _recordSend(senderLimit, now);
        return code;
      });

  Map<String, dynamic> verifyEmail(
    String email,
    String code,
    String? sessionKey,
    String pepper,
  ) {
    final result = store.writeTransaction<Map<String, dynamic>?>(() {
      final binding = sessionKey != null;
      final account = binding
          ? _requireBetaSession(sessionKey)
          : _accountForEmail(email);
      final key = _challengeKey(email, binding);
      final challenge = store.get(key);
      if (account == null ||
          challenge == null ||
          challenge.value['account_id'] != account['account_id'] ||
          (challenge.value['expires_at'] as int) <= _now() ||
          challenge.value['consumed'] == true ||
          (challenge.value['attempts'] as int) >= 5) {
        return null;
      }
      if (!_equal(
        challenge.value['code_hash'] as String,
        _codeHash(key, code, pepper),
      )) {
        store.put(key, {
          ...challenge.value,
          'attempts': (challenge.value['attempts'] as int) + 1,
        }, challenge.revision);
        return null;
      }
      store.put(key, {
        ...challenge.value,
        'consumed': true,
      }, challenge.revision);
      if (binding) {
        final id = account['account_id'] as String;
        final storedAccount = store.get(_accountKey(id))!;
        final index = store.get(_emailKey(email));
        if ((index != null && index.value['account_id'] != id) ||
            (account['email'] != null && account['email'] != email)) {
          throw const BetaAuthException(409, '该邮箱已绑定其他账号，或当前账号已有邮箱');
        }
        if (index == null)
          store.put(_emailKey(email), {'account_id': id}, null);
        store.put(_accountKey(id), {
          ...account,
          'email': email,
          'email_verified_at': _now(),
        }, storedAccount.revision);
        return sessionSummary(store.get(sessionKey)!.value, {
          ...account,
          'email': email,
        });
      }
      final token = base64Url
          .encode(List<int>.generate(32, (_) => _random.nextInt(256)))
          .replaceAll('=', '');
      return _createSession(account, token);
    });
    return result ?? (throw _invalidCode);
  }

  void cancelUnsentEmail(
    String email,
    bool binding,
    String code,
    String pepper,
  ) {
    final key = _challengeKey(email, binding);
    store.writeTransaction(() {
      final challenge = store.get(key);
      if (challenge?.value['code_hash'] != _codeHash(key, code, pepper)) return;
      store.delete(key, expectedRevision: challenge!.revision);
    });
  }

  Map<String, dynamic> _createSession(
    Map<String, dynamic> account,
    String token,
  ) {
    final session = <String, dynamic>{
      'account_id': account['account_id'],
      'tenant_id': account['account_id'],
      'auth_method': 'beta',
      'device_id': 'device-${const Uuid().v4().replaceAll('-', '')}',
      'created_at': _now(),
      'expires_at': _now() + 365 * 86400,
    };
    store.put(sessionKeyForDigest(_hash(token)), session, null);
    return {...sessionSummary(session, account), 'access_token': token};
  }

  static Map<String, dynamic> sessionSummary(
    Map<String, dynamic> session,
    Map<String, dynamic> account,
  ) => {
    'authenticated': true,
    'account_id': account['account_id'],
    'tenant_id': session['tenant_id'],
    'device_id': session['device_id'],
    'role': account['role'],
    'email': account['email'],
    'expires_at': session['expires_at'],
  };

  Map<String, dynamic>? accountForDevice(Map<String, dynamic>? session) {
    if (session == null ||
        session['auth_method'] != 'beta' ||
        session['revoked_at'] != null ||
        (session['expires_at'] as num? ?? 0) <= _now()) {
      return null;
    }
    final id = session['account_id'];
    if (id is! String ||
        !_idPattern.hasMatch(id) ||
        session['tenant_id'] != id) {
      return null;
    }
    return _activeAccount(id);
  }

  Map<String, dynamic> _requireBetaSession(String key) =>
      accountForDevice(store.get(key)?.value) ?? (throw _invalidSession);

  void _requireOwner(String sessionKey) {
    if (_requireBetaSession(sessionKey)['role'] != 'owner') {
      throw const BetaAuthException(403, '仅负责人可管理内测');
    }
  }

  Map<String, dynamic>? _activeAccount(String id) {
    final account = store.get(_accountKey(id))?.value;
    if (account == null ||
        account['revoked_at'] != null ||
        account['account_id'] != id) {
      return null;
    }
    return account;
  }

  Map<String, dynamic>? _accountForEmail(String email) {
    final id = store.get(_emailKey(email))?.value['account_id'];
    if (id is! String) return null;
    final account = _activeAccount(id);
    return account?['email'] == email ? account : null;
  }

  List<int> _sendTimes(String key, int now) =>
      (store.get(key)?.value['sent'] as List? ?? const [])
          .whereType<int>()
          .where((time) => now - time < 3600)
          .toList();

  bool _canSend(String key, int now) {
    final times = _sendTimes(key, now);
    return times.length < 5 && (times.isEmpty || now - times.last >= 60);
  }

  void _recordSend(String key, int now) => store.put(key, {
    'sent': [..._sendTimes(key, now), now],
  }, store.get(key)?.revision);

  static String _accountKey(String id) => 'auth-beta/account/$id';
  static bool isAccountTenant(CloudStore store, String tenant) =>
      _idPattern.hasMatch(tenant) && store.get(_accountKey(tenant)) != null;

  static String _emailKey(String email) => 'auth-beta/email/${_hash(email)}';
  static String _challengeKey(String email, bool binding) =>
      'auth-beta/challenge/${binding ? 'bind' : 'recover'}/${_hash(email)}';
  // The rollback server must not accept beta tokens through its legacy device
  // lookup because it cannot validate beta qualification or session expiry.
  static String sessionKeyForDigest(String digest) => 'auth-beta/session/$digest';
  static String _hash(String value) =>
      sha256.convert(utf8.encode(value)).toString();
  static String _codeHash(String key, String code, String pepper) => Hmac(
    sha256,
    utf8.encode(pepper),
  ).convert(utf8.encode('$key:$code')).toString();
  static int _unixTime() => DateTime.now().millisecondsSinceEpoch ~/ 1000;

  static bool _equal(String a, String b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
    }
    return diff == 0;
  }
}
