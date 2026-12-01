import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
import 'package:flutter/services.dart' show MethodChannel;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _downloads = MethodChannel('xiaoqi_app/book_downloads');

String taskArtifactDownloadKey({
  required Uri server,
  required String owner,
  required String taskId,
  required String artifactId,
}) => sha256
    .convert(
      utf8.encode(jsonEncode([server.toString(), owner, taskId, artifactId])),
    )
    .toString();

String _receiptKey(String key) => 'task_artifact_download:$key';

Future<bool> isTaskArtifactSaved(String key) async {
  if (defaultTargetPlatform == TargetPlatform.android) {
    return await _downloads.invokeMethod<bool>('isTaskArtifactSaved', {
          'downloadKey': key,
        }) ??
        false;
  }
  final preferences = await SharedPreferences.getInstance();
  final path = preferences.getString(_receiptKey(key));
  return path != null && await File(path).exists();
}

Future<void> saveTaskArtifactToDownloads({
  required String key,
  required String displayName,
  required Uint8List bytes,
  String? expectedSha256,
}) async {
  if (expectedSha256 != null &&
      RegExp(r'^[a-fA-F0-9]{64}$').hasMatch(expectedSha256) &&
      sha256.convert(bytes).toString() != expectedSha256.toLowerCase()) {
    throw const FormatException('文件校验失败');
  }
  final name = _safeName(displayName);
  if (defaultTargetPlatform == TargetPlatform.android) {
    final receipt = await _downloads.invokeMethod<String>('saveTaskArtifact', {
      'downloadKey': key,
      'displayName': name,
      'bytes': bytes,
    });
    if (receipt == null || receipt.isEmpty) {
      throw const FileSystemException('系统未确认文件已保存');
    }
    return;
  }

  final preferences = await SharedPreferences.getInstance();
  final existing = preferences.getString(_receiptKey(key));
  if (existing != null && await File(existing).exists()) return;
  final downloads = defaultTargetPlatform == TargetPlatform.iOS
      ? Directory(
          p.join((await getApplicationDocumentsDirectory()).path, 'Downloads'),
        )
      : await getDownloadsDirectory();
  if (downloads == null) {
    throw const FileSystemException('系统下载目录不可用');
  }
  final folder = Directory(p.join(downloads.path, '小栖'));
  await folder.create(recursive: true);
  final file = await _createUnusedFile(folder, name);
  try {
    await file.writeAsBytes(bytes, flush: true);
    if (!await preferences.setString(_receiptKey(key), file.path)) {
      throw const FileSystemException('无法保存下载记录');
    }
  } on Object {
    await file.delete().catchError((Object _) => file);
    rethrow;
  }
}

Future<File> _createUnusedFile(Directory folder, String name) async {
  final extension = p.extension(name);
  final stem = p.basenameWithoutExtension(name);
  for (var index = 0; ; index++) {
    final candidate = index == 0 ? name : '$stem ($index)$extension';
    try {
      return await File(p.join(folder.path, candidate)).create(exclusive: true);
    } on PathExistsException {
      // Another download or an existing file already has this name.
    }
  }
}

String _safeName(String displayName) {
  final cleaned = displayName
      .replaceAll(RegExp(r'[\x00-\x1f\x7f/\\:*?"<>|]'), '_')
      .trim()
      .replaceAll(RegExp(r'^[. ]+|[. ]+$'), '');
  if (cleaned.isEmpty) return '生成文件';
  final rawExtension = p.extension(cleaned);
  final extension = utf8.encode(rawExtension).length <= 32 ? rawExtension : '';
  final stem = extension.isEmpty
      ? cleaned
      : p.basenameWithoutExtension(cleaned);
  final limited = StringBuffer();
  var length = 0;
  for (final rune in stem.runes) {
    final character = String.fromCharCode(rune);
    length += utf8.encode(character).length;
    if (length > 180) break;
    limited.write(character);
  }
  final value = limited.toString().trimRight().replaceAll(
    RegExp(r'[. ]+$'),
    '',
  );
  final reserved = RegExp(
    r'^(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(?:\.|$)',
    caseSensitive: false,
  ).hasMatch(value);
  return '${value.isEmpty
      ? '生成文件'
      : reserved
      ? '_$value'
      : value}$extension';
}
