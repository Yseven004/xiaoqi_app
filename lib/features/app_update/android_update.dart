import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

const _android = MethodChannel('pi/android_update');
const _download = MethodChannel('pi/android_update_download');
const _idleTimeout = Duration(seconds: 20);
bool _backgroundDownloadMarked = false;
const _manifestUrl = String.fromEnvironment('ANDROID_UPDATE_MANIFEST_URL');
const _maxApkBytes = 1024 * 1024 * 1024;

Uri? get configuredAndroidUpdateManifest {
  final uri = Uri.tryParse(_manifestUrl);
  return uri != null && _isHttps(uri) ? uri : null;
}

enum AndroidUpdateStatus { available, latest, incompatible, unavailable }

class AndroidUpdateCheck {
  const AndroidUpdateCheck(this.status, {this.release});

  final AndroidUpdateStatus status;
  final AndroidRelease? release;
}

class AndroidRelease {
  const AndroidRelease({
    required this.code,
    required this.version,
    required this.notes,
    required this.uri,
    required this.size,
    required this.digest,
  });

  final int code;
  final String version;
  final String notes;
  final Uri uri;
  final int size;
  final String digest;

  static AndroidRelease? _fromManifest(
    Map<String, dynamic> json,
    Uri manifest,
  ) {
    final code = json['versionCode'];
    final size = json['size'];
    final version = json['versionName'];
    final notes = json['notes'];
    final digest = json['sha256'];
    final url = json['url'];
    if (code is! int ||
        code <= 0 ||
        version is! String ||
        version.trim().isEmpty ||
        notes is! String ||
        url is! String ||
        url.trim().isEmpty ||
        size is! int ||
        size <= 0 ||
        size > _maxApkBytes ||
        digest is! String ||
        !RegExp(r'^[a-fA-F0-9]{64}$').hasMatch(digest)) {
      return null;
    }
    final uri = manifest.resolve(url);
    if (!_isHttps(manifest) ||
        !_isHttps(uri) ||
        uri.origin != manifest.origin) {
      return null;
    }
    return AndroidRelease(
      code: code,
      version: version,
      notes: notes,
      uri: uri,
      size: size,
      digest: digest.toLowerCase(),
    );
  }
}

bool _isHttps(Uri uri) =>
    uri.isScheme('https') &&
    uri.host.isNotEmpty &&
    uri.userInfo.isEmpty &&
    !uri.hasFragment;

Future<http.StreamedResponse> _request(
  http.Client client,
  String method,
  Uri uri,
) {
  final request = http.Request(method, uri)..followRedirects = false;
  request.headers['Accept-Encoding'] = 'identity';
  return client.send(request).timeout(_idleTimeout);
}

Future<String?> installedAndroidVersion() async {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return null;
  try {
    final device = await _android.invokeMapMethod<Object?, Object?>('device');
    final version = device?['versionName'];
    return version is String && version.trim().isNotEmpty ? version : null;
  } on PlatformException {
    return null;
  } on MissingPluginException {
    return null;
  }
}

Future<AndroidUpdateCheck> checkAndroidUpdate(
  http.Client client, {
  Uri? source,
  Map<Object?, Object?>? installedDevice,
}) async {
  const unavailable = AndroidUpdateCheck(AndroidUpdateStatus.unavailable);
  final manifest = source ?? configuredAndroidUpdateManifest;
  if (manifest == null || !_isHttps(manifest)) return unavailable;
  if (installedDevice == null &&
      (kIsWeb || defaultTargetPlatform != TargetPlatform.android)) {
    return unavailable;
  }
  try {
    final device =
        installedDevice ??
        await _android.invokeMapMethod<Object?, Object?>('device');
    if (device case {
      'versionCode': final int installedCode,
      'packageName': final String packageName,
      'sdk': final int sdk,
      'abis': final List<Object?> deviceAbis,
    }) {
      final response = await _request(client, 'GET', manifest);
      if (response.statusCode != HttpStatus.ok) return unavailable;
      final bytes = <int>[];
      await for (final chunk in response.stream.timeout(_idleTimeout)) {
        if (bytes.length + chunk.length > 64 * 1024) return unavailable;
        bytes.addAll(chunk);
      }
      final json = jsonDecode(utf8.decode(bytes));
      if (json is! Map<String, dynamic>) return unavailable;
      final release = AndroidRelease._fromManifest(json, manifest);
      final minSdk = json['minSdk'];
      final abis = json['abis'];
      final releasePackage = json['packageName'];
      if (release == null ||
          minSdk is! int ||
          minSdk < 1 ||
          abis is! List ||
          abis.isEmpty ||
          abis.any((abi) => abi is! String || abi.isEmpty) ||
          releasePackage is! String ||
          releasePackage.isEmpty) {
        return unavailable;
      }
      if (releasePackage != packageName) {
        return const AndroidUpdateCheck(AndroidUpdateStatus.incompatible);
      }
      if (release.code <= installedCode) {
        return const AndroidUpdateCheck(AndroidUpdateStatus.latest);
      }
      if (minSdk > sdk ||
          !(abis.contains('universal') || deviceAbis.any(abis.contains))) {
        return const AndroidUpdateCheck(AndroidUpdateStatus.incompatible);
      }
      final head = await _request(client, 'HEAD', release.uri);
      if (head.statusCode == HttpStatus.ok &&
          (head.contentLength == null || head.contentLength == release.size)) {
        return AndroidUpdateCheck(
          AndroidUpdateStatus.available,
          release: release,
        );
      }
    }
  } on Exception {
    return unavailable;
  }
  return unavailable;
}

Future<File> downloadAndroidRelease(
  AndroidRelease release,
  http.Client client,
  void Function(double) progress, {
  Directory? cacheDirectory,
}) async {
  final cache = cacheDirectory ?? await getTemporaryDirectory();
  final dir = await Directory(
    '${cache.path}/pi-updates',
  ).create(recursive: true);
  final staged = File('${dir.path}/release.part');
  final releaseFile = File('${dir.path}/release.apk');
  if (await releaseFile.exists()) await releaseFile.delete();
  try {
    final response = await _request(client, 'GET', release.uri);
    if (response.statusCode != HttpStatus.ok ||
        (response.contentLength != null &&
            response.contentLength != release.size)) {
      throw const FormatException('安装包暂时不可用，请稍后重试。');
    }
    var size = 0;
    final file = await staged.open(mode: FileMode.write);
    try {
      await for (final chunk in response.stream.timeout(_idleTimeout)) {
        size += chunk.length;
        if (size > release.size) throw const FormatException('安装包大小校验失败。');
        await file.writeFrom(chunk);
        progress(size / release.size);
      }
    } finally {
      await file.close();
    }
    if (size != release.size ||
        (await sha256.bind(staged.openRead()).single).toString() !=
            release.digest) {
      throw const FormatException('安装包校验失败，请重新下载。');
    }
    return await staged.rename(releaseFile.path);
  } finally {
    if (await staged.exists()) await staged.delete();
  }
}

Future<bool> installAndroidRelease(AndroidRelease release) async =>
    await _android.invokeMethod<bool>('install', {
      'versionCode': release.code,
    }) ??
    false;

class AndroidUpdateNetworkState {
  const AndroidUpdateNetworkState({
    required this.connected,
    required this.unmetered,
  });

  final bool connected;
  final bool unmetered;
}

Future<AndroidUpdateNetworkState?> androidUpdateNetworkState() async {
  try {
    final result = await _download.invokeMapMethod<Object?, Object?>('network');
    if (result == null) return null;
    return AndroidUpdateNetworkState(
      connected: result['connected'] == true,
      unmetered: result['unmetered'] == true,
    );
  } on PlatformException {
    return null;
  } on MissingPluginException {
    return null;
  }
}

Future<bool> requestAndroidUpdateNotificationPermission() async {
  try {
    return await _download.invokeMethod<bool>('notifications') ?? false;
  } on PlatformException {
    return false;
  } on MissingPluginException {
    return false;
  }
}

Future<void> startAndroidUpdateBackgroundDownload(AndroidRelease release) async {
  await _download.invokeMethod<bool>('start', {
    'url': release.uri.toString(),
    'size': release.size,
    'sha256': release.digest,
    'versionCode': release.code,
    'versionName': release.version,
  });
  _backgroundDownloadMarked = true;
}

/// Avoids a platform-channel round trip in every automatic check. Only after
/// this process has actually started a background download do we ask native
/// state whether another update prompt would be redundant.
bool androidUpdateBackgroundDownloadMarked() => _backgroundDownloadMarked;

Future<bool> androidUpdateBackgroundDownloadActive() async {
  if (!_backgroundDownloadMarked) return false;
  final state = await androidUpdateDownloadState();
  if (state == 'downloading' || state == 'ready') return true;
  _backgroundDownloadMarked = false;
  return false;
}

Future<String?> androidUpdateDownloadState() async {
  try {
    final result = await _download.invokeMapMethod<Object?, Object?>('status');
    final state = result?['state'];
    return state is String ? state : null;
  } on PlatformException {
    return null;
  } on MissingPluginException {
    return null;
  }
}
