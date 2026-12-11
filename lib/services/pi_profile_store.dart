import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show StringCharacters;
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../features/capabilities/data/capability_cloud_sync.dart';
import 'account_storage.dart';

class PiProfile {
  const PiProfile({this.nickname = '', this.avatarBytes, this.revision = 0});

  static const maxNicknameLength = 24;
  static const maxNicknameCodeUnits = 256;
  static const _maxAvatarSize = 512 * 1024;
  static const _maxAvatarBase64 = ((_maxAvatarSize + 2) ~/ 3) * 4;

  final String nickname;
  final Uint8List? avatarBytes;
  final int revision;

  String get displayName => nickname.isEmpty ? 'π 用户' : nickname;

  factory PiProfile.fromJson(Map<String, dynamic> json) {
    final nickname = json['nickname'];
    final avatar = json['avatar_base64'];
    final revision = json['revision'];
    if (nickname is! String ||
        nickname.length > maxNicknameCodeUnits ||
        nickname.characters.length > maxNicknameLength ||
        revision is! int ||
        revision < 0 ||
        (avatar != null &&
            (avatar is! String || avatar.length > _maxAvatarBase64))) {
      throw const FormatException('个人资料格式无效');
    }
    final bytes = avatar == null ? null : base64Decode(avatar as String);
    if (bytes != null && bytes.length > _maxAvatarSize) {
      throw const FormatException('头像文件过大');
    }
    return PiProfile(
      nickname: nickname,
      avatarBytes: bytes,
      revision: revision,
    );
  }

  Map<String, Object?> toJson() => {
    'nickname': nickname,
    'avatar_base64': avatarBytes == null ? null : base64Encode(avatarBytes!),
    'revision': revision,
  };
}

class PiProfileConflict implements Exception {
  const PiProfileConflict();
}

typedef PiAvatarDraft = ({
  String nickname,
  bool nicknameEdited,
  int revision,
  Uint8List avatarBytes,
});

class PiProfileStore extends ValueNotifier<PiProfile> {
  PiProfileStore._(this._cloud, this._client, this._picker)
    : super(const PiProfile());

  @visibleForTesting
  PiProfileStore.forTesting(CapabilityCloudSync cloud, http.Client client)
    : this._(cloud, client, ImagePicker());

  static final instance = PiProfileStore._(
    CapabilityCloudSync.instance,
    http.Client(),
    ImagePicker(),
  );

  final CapabilityCloudSync _cloud;
  final http.Client _client;
  final ImagePicker _picker;
  AccountStorage? _scope;
  int _generation = 0;
  Future<bool>? _refreshing;
  Future<void> _cacheWork = Future.value();
  Future<PiAvatarDraft?>? _recoveredAvatar;
  bool _pickerInProgress = false;
  bool _cached = false;

  static String _cacheKey(String account) => 'pi.profile.cache.v1.$account';
  static const _pickerKey = 'pi.profile.picker.v1';

  Future<SharedPreferences> get _prefs => SharedPreferences.getInstance();

  AccountStorage? get _selectedScope {
    try {
      return AccountStorage.current;
    } on StateError {
      return null;
    }
  }

  (AccountStorage, int) _bind() {
    final scope = _selectedScope;
    if (scope?.accountId == null) throw StateError('请先登录 π');
    if (!identical(_scope, scope)) {
      _reset(scope);
    }
    return (scope!, _generation);
  }

  bool _active(AccountStorage scope, int generation) =>
      generation == _generation && identical(scope, _selectedScope);

  void _reset(AccountStorage? scope) {
    _generation++;
    _scope = scope;
    _refreshing = null;
    _recoveredAvatar = null;
    _cached = false;
    value = const PiProfile();
  }

  Future<void> _writeCache(Future<void> Function(SharedPreferences) action) {
    // A queued write must not race with sign-out clearing the same key.
    return _cacheWork = _cacheWork.then((_) async {
      try {
        await action(await _prefs);
      } catch (_) {
        // The local cache is optional. The server owns the saved profile.
      }
    });
  }

  Future<void> clear() {
    final account = (_scope ?? _selectedScope)?.accountId;
    _reset(null);
    if (account == null) return Future.value();
    return _writeCache((prefs) async {
      await prefs.remove(_cacheKey(account));
      final picker = prefs.getString(_pickerKey);
      if (picker != null && (jsonDecode(picker) as Map)['account'] == account) {
        await prefs.remove(_pickerKey);
      }
    });
  }

  Future<bool> refresh() async {
    if (_selectedScope?.accountId == null) return false;
    final (scope, generation) = _bind();
    final existing = _refreshing;
    if (existing != null) return existing;
    final pending = _refresh(scope, generation);
    _refreshing = pending;
    try {
      return await pending;
    } finally {
      if (identical(_refreshing, pending)) _refreshing = null;
    }
  }

  Future<bool> _refresh(AccountStorage scope, int generation) async {
    _recoveredAvatar ??= _recoverAvatar(scope, generation);
    if (!_cached) {
      try {
        await _cacheWork;
        final raw = (await _prefs).getString(_cacheKey(scope.accountId!));
        if (raw != null && _active(scope, generation)) {
          final cached = _decode(raw);
          if (cached.revision > value.revision) value = cached;
        }
      } catch (_) {
        // A malformed cache cannot stop a fresh request.
      }
      if (!_active(scope, generation)) return false;
      _cached = true;
    }
    try {
      final session = _cloud.emailSessionRevision.value;
      final headers = await _headers(scope, generation);
      final response = await _client
          .get(_cloud.capabilityEndpoint('account/profile'), headers: headers)
          .timeout(const Duration(seconds: 8));
      if (response.statusCode != 200 ||
          !_active(scope, generation) ||
          session != _cloud.emailSessionRevision.value) {
        return false;
      }
      _publish(_decodeResponse(response), scope, generation);
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> save(PiProfile draft) async {
    final (scope, generation) = _bind();
    final session = _cloud.emailSessionRevision.value;
    final headers = await _headers(scope, generation);
    final response = await _client
        .put(
          _cloud.capabilityEndpoint('account/profile'),
          headers: headers,
          body: jsonEncode(draft.toJson()),
        )
        .timeout(const Duration(seconds: 8));
    if (!_active(scope, generation) ||
        session != _cloud.emailSessionRevision.value) {
      throw StateError('账号已切换，请重新编辑');
    }
    if (response.statusCode == 409) throw const PiProfileConflict();
    if (response.statusCode != 200) throw StateError('暂时无法保存，请稍后重试');
    _publish(_decodeResponse(response), scope, generation);
  }

  Future<Map<String, String>> _headers(
    AccountStorage scope,
    int generation,
  ) async {
    final headers = await _cloud.authenticatedHeaders();
    if (await _cloud.betaAccountId != scope.accountId ||
        !_active(scope, generation)) {
      throw StateError('账号已切换，请重新编辑');
    }
    return headers;
  }

  PiProfile _decodeResponse(http.Response response) {
    if (response.bodyBytes.length > PiProfile._maxAvatarBase64 + 8192) {
      throw const FormatException('个人资料数据过大');
    }
    return _decode(utf8.decode(response.bodyBytes));
  }

  PiProfile _decode(String raw) =>
      PiProfile.fromJson(jsonDecode(raw) as Map<String, dynamic>);

  void _publish(PiProfile profile, AccountStorage scope, int generation) {
    // Foreground refresh may finish after a save. Ignore its older response.
    if (profile.revision <= value.revision) return;
    value = profile;
    unawaited(
      _writeCache((prefs) async {
        if (!_active(scope, generation)) return;
        await prefs.setString(
          _cacheKey(scope.accountId!),
          jsonEncode(profile.toJson()),
        );
      }),
    );
  }

  Future<Uint8List?> pickAvatar({
    required String nickname,
    required bool nicknameEdited,
    required int revision,
  }) async {
    if (_pickerInProgress) return null;
    final (scope, generation) = _bind();
    _pickerInProgress = true;
    try {
      if (defaultTargetPlatform == TargetPlatform.android) {
        await _cacheWork;
        final prefs = await _prefs;
        if (!_active(scope, generation)) return null;
        await prefs.setString(
          _pickerKey,
          jsonEncode({
            'account': scope.accountId,
            'nickname': nickname,
            'nicknameEdited': nicknameEdited,
            'revision': revision,
          }),
        );
      }
      if (!_active(scope, generation)) return null;
      final file = await _picker.pickImage(
        source: ImageSource.gallery,
        maxWidth: 1600,
        maxHeight: 1600,
        requestFullMetadata: false,
      );
      if (file == null || !_active(scope, generation)) return null;
      final bytes = await _normalizeAvatar(file);
      return _active(scope, generation) ? bytes : null;
    } finally {
      _pickerInProgress = false;
      if (defaultTargetPlatform == TargetPlatform.android) {
        await _writeCache((prefs) => prefs.remove(_pickerKey));
      }
    }
  }

  Future<PiAvatarDraft?> takeRecoveredAvatar() async {
    final (scope, generation) = _bind();
    final recovering = _recoveredAvatar ??= _recoverAvatar(scope, generation);
    final result = await recovering;
    if (!_active(scope, generation) ||
        !identical(recovering, _recoveredAvatar)) {
      return null;
    }
    _recoveredAvatar = Future.value();
    return result;
  }

  Future<PiAvatarDraft?> _recoverAvatar(
    AccountStorage scope,
    int generation,
  ) async {
    if (_pickerInProgress || defaultTargetPlatform != TargetPlatform.android) {
      return null;
    }
    try {
      final raw = (await _prefs).getString(_pickerKey);
      if (raw == null || _pickerInProgress || !_active(scope, generation)) {
        return null;
      }
      final draft = jsonDecode(raw) as Map<String, dynamic>;
      if (draft['account'] != scope.accountId) return null;
      final result = await _picker.retrieveLostData();
      await _writeCache((prefs) => prefs.remove(_pickerKey));
      final file = result.files?.firstOrNull;
      if (file == null || !_active(scope, generation)) return null;
      final bytes = await _normalizeAvatar(file);
      if (!_active(scope, generation)) return null;
      return (
        nickname: draft['nickname'] as String,
        nicknameEdited: draft['nicknameEdited'] as bool,
        revision: draft['revision'] as int,
        avatarBytes: bytes,
      );
    } catch (_) {
      return null;
    }
  }
}

Future<Uint8List> _normalizeAvatar(XFile file) async {
  if (await file.length() > 12 * 1024 * 1024) {
    throw const FormatException('头像原图须小于 12 MB');
  }
  final buffer = await ui.ImmutableBuffer.fromUint8List(
    await file.readAsBytes(),
  );
  ui.ImageDescriptor? descriptor;
  ui.Codec? codec;
  ui.Image? image;
  ui.Picture? picture;
  ui.Image? cropped;
  try {
    descriptor = await ui.ImageDescriptor.encoded(buffer);
    final factor = math.min(
      1.0,
      1024 / math.max(descriptor.width, descriptor.height),
    );
    codec = await descriptor.instantiateCodec(
      targetWidth: math.max(1, (descriptor.width * factor).round()),
      targetHeight: math.max(1, (descriptor.height * factor).round()),
    );
    image = (await codec.getNextFrame()).image;
    final edge = math.min(image.width, image.height);
    final size = math.min(edge, 256);
    final recorder = ui.PictureRecorder();
    ui.Canvas(recorder).drawImageRect(
      image,
      ui.Rect.fromCenter(
        center: ui.Offset(image.width / 2, image.height / 2),
        width: edge.toDouble(),
        height: edge.toDouble(),
      ),
      ui.Rect.fromLTWH(0, 0, size.toDouble(), size.toDouble()),
      ui.Paint()..filterQuality = ui.FilterQuality.medium,
    );
    picture = recorder.endRecording();
    cropped = await picture.toImage(size, size);
    final png = await cropped.toByteData(format: ui.ImageByteFormat.png);
    if (png == null || png.lengthInBytes > PiProfile._maxAvatarSize) {
      throw const FormatException('头像文件过大');
    }
    return png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes);
  } finally {
    cropped?.dispose();
    picture?.dispose();
    image?.dispose();
    codec?.dispose();
    descriptor?.dispose();
    buffer.dispose();
  }
}
