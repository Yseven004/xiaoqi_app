import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

const _android = MethodChannel('pi/android_update');
const _idleTimeout = Duration(seconds: 20);
const _manifestUrl = String.fromEnvironment('ANDROID_UPDATE_MANIFEST_URL');
const _maxApkBytes = 1024 * 1024 * 1024;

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

  static AndroidRelease? forDevice(
    Map<String, dynamic> json,
    Map<Object?, Object?> device,
    Uri manifest,
  ) {
    final code = json['versionCode'];
    final size = json['size'];
    final minSdk = json['minSdk'];
    final abis = json['abis'];
    final version = json['versionName'];
    final notes = json['notes'];
    final digest = json['sha256'];
    final url = json['url'];
    if (code is! int ||
        code <= (device['versionCode'] as int) ||
        json['packageName'] != device['packageName'] ||
        minSdk is! int ||
        minSdk < 1 ||
        minSdk > (device['sdk'] as int) ||
        abis is! List ||
        !(abis.contains('universal') ||
            (device['abis'] as List).any(abis.contains)) ||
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

Future<AndroidRelease?> checkAndroidRelease(
  http.Client client, {
  Uri? source,
  Map<Object?, Object?>? installedDevice,
}) async {
  final manifest = source ?? Uri.tryParse(_manifestUrl);
  if (manifest == null || !_isHttps(manifest)) return null;
  final device =
      installedDevice ??
      await _android.invokeMapMethod<Object?, Object?>('device');
  if (device == null) return null;
  final response = await _request(client, 'GET', manifest);
  if (response.statusCode != HttpStatus.ok) return null;
  final bytes = <int>[];
  await for (final chunk in response.stream.timeout(_idleTimeout)) {
    if (bytes.length + chunk.length > 64 * 1024) return null;
    bytes.addAll(chunk);
  }
  final json = jsonDecode(utf8.decode(bytes));
  if (json is! Map<String, dynamic>) return null;
  final release = AndroidRelease.forDevice(json, device, manifest);
  if (release == null) return null;
  final head = await _request(client, 'HEAD', release.uri);
  return head.statusCode == HttpStatus.ok &&
          (head.contentLength == null || head.contentLength == release.size)
      ? release
      : null;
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
