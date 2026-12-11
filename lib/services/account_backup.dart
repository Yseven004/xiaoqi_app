import 'dart:convert';
import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:crypto/crypto.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart' as platform;
import 'package:sqflite/sqflite.dart';

import 'account_preferences.dart';
import 'account_storage.dart';
import 'database_service.dart';

/// A user-selected backup contains learning data only. Authentication and MCP
/// credentials remain in the platform's secure storage.
class AccountBackup {
  static const _manifest = 'pi-backup.json';
  static const _rows = 'learning-data.jsonl';
  static const _maxEntries = 100000;
  static bool _busy = false;

  static Future<String?> firstImportNotice() async {
    const key = 'pi.backup.import_notice.v1';
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getBool(key) == true) return null;
      await prefs.setBool(key, true);
      return '资料保存在此设备，换机前请导出备份。';
    } catch (_) {
      // A failed preference write should not interrupt or hide the import.
      return '资料保存在此设备，换机前请导出备份。';
    }
  }

  static Future<T> _exclusive<T>(Future<T> Function() operation) async {
    if (_busy) throw StateError('已有备份操作正在进行');
    _busy = true;
    try {
      return await operation();
    } finally {
      _busy = false;
    }
  }

  static Future<bool> exportWithPicker() => _exclusive(() async {
    final scope = AccountStorage.current;
    final temporary = await (await platform.getTemporaryDirectory()).createTemp(
      'pi-backup-',
    );
    try {
      final archive = File(p.join(temporary.path, 'backup.zip'));
      await writeArchive(scope, archive);
      scope.checkActive();
      if (Platform.isAndroid) {
        return await const MethodChannel(
              'pi/account_backup',
            ).invokeMethod<bool>('save', {'path': archive.path}) ??
            false;
      }
      final folder = await FilePicker.getDirectoryPath(dialogTitle: '选择备份保存目录');
      if (folder == null) return false;
      scope.checkActive();
      final destination = File(
        p.join(folder, 'π-学习资料-${DateTime.now().millisecondsSinceEpoch}.zip'),
      );
      await destination.create(exclusive: true);
      try {
        await archive.copy(destination.path);
      } catch (_) {
        await destination.delete();
        rethrow;
      }
      return true;
    } finally {
      await temporary.delete(recursive: true);
    }
  });

  static Future<bool> restoreWithPicker() => _exclusive(() async {
    final scope = AccountStorage.current;
    final root = await scope.root();
    await _requireEmpty(root);
    final file = await FilePicker.pickFile(
      dialogTitle: '选择 π 资料备份',
      type: FileType.custom,
      allowedExtensions: ['zip'],
    );
    if (file == null) return false;
    if (file.path == null) throw const FormatException('无法读取此备份文件');
    scope.checkActive();
    await stageArchive(scope, File(file.path!));
    return true;
  });

  static Future<List<String>> _tables(DatabaseExecutor db) async =>
      (await db.rawQuery(
            "SELECT name FROM sqlite_master WHERE type='table' ORDER BY name",
          ))
          .map((row) => row['name'] as String)
          .where(
            (name) => !name.startsWith('sqlite_') && name != 'android_metadata',
          )
          .toList();

  static Future<void> _exportRows(Database db, File file) async {
    final sink = file.openWrite();
    try {
      await db.transaction((txn) async {
        for (final table in await _tables(txn)) {
          int? last;
          while (true) {
            final rows = await txn.rawQuery(
              'SELECT rowid AS __backup_rowid, * FROM "$table" ${last == null ? '' : 'WHERE rowid > ?'} ORDER BY rowid LIMIT 32',
              last == null ? [] : [last],
            );
            if (rows.isEmpty) break;
            for (final item in rows) {
              final row = Map.of(item);
              last = row.remove('__backup_rowid') as int;
              row.updateAll(
                (_, value) =>
                    value is Uint8List ? {'bytes': base64Encode(value)} : value,
              );
              sink.writeln(jsonEncode([table, row]));
            }
            await sink.flush();
          }
        }
      });
    } finally {
      await sink.close();
    }
  }

  static Future<void> writeArchive(AccountStorage scope, File out) async {
    final root = await scope.root();
    final snapshot = await out.parent.createTemp('.snapshot-');
    final rows = File(p.join(snapshot.path, _rows));
    try {
      await _exportRows(await DatabaseService().database, rows);
      final encoder = ZipFileEncoder()..create(out.path);
      final hashes = <String, String>{};
      Future<void> add(String name, File file) async {
        scope.checkActive();
        if (hashes.length >= _maxEntries) {
          throw const FormatException('备份的文件数量超出支持范围');
        }
        hashes[name] = (await sha256.bind(file.openRead()).first).toString();
        final input = InputFileStream(file.path);
        try {
          encoder.addArchiveFile(
            ArchiveFile.stream(name, input)..compression = CompressionType.none,
          );
        } finally {
          await input.close();
        }
      }

      try {
        await add(_rows, rows);
        for (final dir in ['documents', 'support', 'preferences']) {
          final folder = Directory(p.join(root.path, dir));
          if (!await folder.exists()) continue;
          await for (final entity in folder.list(
            recursive: true,
            followLinks: false,
          )) {
            if (entity is! File) continue;
            final name = p
                .split(p.relative(entity.path, from: root.path))
                .join('/');
            if (!_validFile(name)) continue;
            await add(name, entity);
          }
        }
        final manifest = jsonEncode({
          'format': 1,
          'account_id': scope.accountId,
          'root': root.path,
          'sha256': hashes,
        });
        encoder.addArchiveFile(
          ArchiveFile.string(_manifest, manifest)
            ..compression = CompressionType.none,
        );
      } finally {
        await encoder.close();
      }
    } finally {
      await snapshot.delete(recursive: true);
    }
  }

  static bool _validFile(String name) {
    final parts = name.split('/');
    if (parts.length < 2 ||
        !{'documents', 'support', 'preferences'}.contains(parts.first) ||
        parts.any(
          (s) =>
              s.isEmpty ||
              s == '.' ||
              s == '..' ||
              s.contains(RegExp(r'[\\:\x00-\x1f]')),
        )) {
      return false;
    }
    if (parts.first == 'preferences') {
      return parts.length == 2 &&
          RegExp(r'^[a-f0-9]{64}\.json$').hasMatch(parts.last);
    }
    return !parts.last.endsWith('.writing') &&
        !name.startsWith('documents/xiaoqi.db');
  }

  static Future<void> stageArchive(
    AccountStorage scope,
    File archiveFile,
  ) async {
    final root = await scope.root();
    await root.parent.create(recursive: true);
    await _requireEmpty(root);
    final stage = await root.parent.createTemp(
      '.${scope.accountId}.unpacking-',
    );
    final pending = Directory('${root.path}.restore');
    var published = false;
    try {
      if (await pending.exists()) throw StateError('此账号已有待恢复的备份，请重新打开 π');
      final input = InputFileStream(archiveFile.path);
      try {
        final archive = (ZipDirectory()..read(input)).fileHeaders;
        if (archive.length > _maxEntries + 1) {
          throw const FormatException('文件不是受支持的 π 备份');
        }
        final entries = <String,ZipFile>{};
        final names = <String>{};
        var total = 0;
        final inputSize = await archiveFile.length();
        for (final header in archive) {
          final f = header.file;
          final name = header.filename;
          total += header.uncompressedSize;
          if (!names.add(name.toLowerCase()) || f == null || f.filename != name ||
              (name != _manifest && name != _rows && !_validFile(name)) ||
              f.compressionMethod != CompressionType.none || header.compressionMethod != 0 ||
              f.flags & 1 != 0 || header.generalPurposeBitFlag & 1 != 0 ||
              (header.externalFileAttributes >> 16) & 0xf000 == 0xa000 ||
              header.compressedSize != header.uncompressedSize || total > inputSize) {
            throw const FormatException('备份文件清单无效');
          }
          entries[name] = f;
        }
        final manifest = entries.remove(_manifest);
        if (manifest == null || manifest.header!.compressedSize > 16 * 1024 * 1024) {
          throw const FormatException('文件不是受支持的 π 备份');
        }
        final meta = jsonDecode(utf8.decode(manifest.getStream(decompress:false).toUint8List())) as Map;
        if (meta['format'] != 1 || meta['account_id'] != scope.accountId) {
          throw const FormatException('备份版本或所属账号不匹配');
        }
        final oldRoot = meta['root'] as String;
        if (!oldRoot
            .replaceAll('\\', '/')
            .endsWith('/pi_accounts/${scope.accountId}')) {
          throw const FormatException('备份的存储目录无效');
        }
        final expected = Map<String, String>.from(meta['sha256'] as Map);
        if (!expected.containsKey(_rows)) {
          throw const FormatException('备份缺少资料目录');
        }
        for (final entry in entries.entries) {
          final name = entry.key;
          if (!expected.containsKey(name)) {
            throw const FormatException('备份文件清单无效');
          }
          final file = File(p.joinAll([stage.path, ...name.split('/')]));
          await file.parent.create(recursive: true);
          final output = OutputFileStream(file.path);
          try {
            entry.value.decompress(output);
          } finally {
            await output.close();
          }
          if ((await sha256.bind(file.openRead()).first).toString() !=
              expected.remove(name)) {
            throw const FormatException('备份文件不完整');
          }
          if (name.startsWith('preferences/')) {
            final record = jsonDecode(await file.readAsString()) as Map;
            if (SharedPreferences.filename(record['key'] as String) !=
                p.basename(file.path)) {
              throw const FormatException('备份偏好文件无效');
            }
          }
          if (name.startsWith('preferences/') && oldRoot != root.path) {
            final body = await file.readAsString();
            await file.writeAsString(
              _rebase(body, oldRoot, root.path),
              flush: true,
            );
          }
        }
        if (expected.isNotEmpty) throw const FormatException('备份缺少文件');
        await _restoreRows(stage, oldRoot, root.path);
      } finally {
        await input.close();
      }
      scope.checkActive();
      await _requireEmpty(root);
      await stage.rename(pending.path);
      published = true;
    } finally {
      if (!published && await stage.exists()) {
        await stage.delete(recursive: true);
      }
    }
  }

  static String _rebase(String text, String oldRoot, String newRoot) {
    if (oldRoot == newRoot) return text;
    return text
        .replaceAll(
          jsonEncode(oldRoot).substring(1, jsonEncode(oldRoot).length - 1),
          jsonEncode(newRoot).substring(1, jsonEncode(newRoot).length - 1),
        )
        .replaceAll(oldRoot, newRoot);
  }

  static Future<void> _restoreRows(
    Directory stage,
    String oldRoot,
    String newRoot,
  ) async {
    final documents = await Directory(
      p.join(stage.path, 'documents'),
    ).create(recursive: true);
    final db = await DatabaseService().openAccountDatabase(
      p.join(documents.path, 'xiaoqi.db'),
    );
    final rows = File(p.join(stage.path, _rows));
    try {
      await db.transaction((txn) async {
        final columns = <String, Set<String>>{};
        for (final table in await _tables(txn)) {
          columns[table] = (await txn.rawQuery(
            'PRAGMA table_info("$table")',
          )).map((r) => r['name'] as String).toSet();
          await txn.delete(table);
        }
        await for (final line
            in rows
                .openRead()
                .transform(utf8.decoder)
                .transform(const LineSplitter())) {
          final record = jsonDecode(line) as List;
          final table = record[0] as String;
          final values = Map<String, Object?>.from(record[1] as Map);
          if (!columns.containsKey(table) ||
              !columns[table]!.containsAll(values.keys)) {
            throw const FormatException('备份中的资料格式不受支持');
          }
          values.updateAll((key, value) {
            if (value is Map) return base64Decode(value['bytes'] as String);
            if (value is String) return _rebase(value, oldRoot, newRoot);
            return value;
          });
          await txn.insert(table, values);
        }
        if ((await txn.rawQuery('PRAGMA foreign_key_check')).isNotEmpty) {
          throw const FormatException('资料之间的关联不完整');
        }
      });
    } finally {
      await db.close();
    }
    await rows.delete();
  }

  static Future<void> _requireEmpty(Directory root) async {
    if (!await root.exists()) return;
    final dbFile = File(p.join(root.path, 'documents', 'xiaoqi.db'));
    if (await dbFile.exists()) {
      final db = await openReadOnlyDatabase(dbFile.path, singleInstance: false);
      try {
        for (final table in await _tables(db)) {
          if (table == 'user' || table == 'companion_sync_clock') continue;
          final where = switch (table) {
            'notebooks' =>
              "WHERE is_default != 1 OR name != '默认笔记本' OR description != '' OR cover_path != ''",
            'book_categories' => 'WHERE is_system != 1',
            _ => '',
          };
          if ((await db.rawQuery(
            'SELECT 1 FROM "$table" $where LIMIT 1',
          )).isNotEmpty) {
            throw StateError('此账号已有学习资料。备份只能恢复到尚未保存学习资料的账号。');
          }
        }
      } finally {
        await db.close();
      }
    }
    await for (final file in root.list(recursive: true, followLinks: false)) {
      if (file is! File) continue;
      final name = p.split(p.relative(file.path, from: root.path)).join('/');
      if (!_validFile(name)) continue;
      if (name.startsWith('preferences/')) {
        final item = jsonDecode(await file.readAsString()) as Map;
        final key = item['key'] as String;
        final value = item['value'];
        if (key.startsWith('xiaoqi_skill_authoring_') ||
            key == 'xiaoqi_capabilities_v1' ||
            key == 'ai_study_annotation.conversations.v1') {
          final data = value is String ? jsonDecode(value) : value;
          if (data is Map && data.isEmpty || data is List && data.isEmpty) {
            continue;
          }
          if (key == 'xiaoqi_capabilities_v1' &&
              data is List &&
              data.every((r) => r is Map && r['origin'] == 'market')) {
            continue;
          }
        } else {
          continue;
        }
      }
      throw StateError('此账号已有学习资料。备份只能恢复到尚未保存学习资料的账号。');
    }
  }

  /// Called after restoring a device session, before any account files are opened.
  static Future<void> applyPendingRestore() => _exclusive(() async {
    final scope = AccountStorage.current;
    final root = await scope.root();
    final pending = Directory('${root.path}.restore');
    final previous = Directory('${root.path}.previous');
    if (await pending.exists()) {
      if (await root.exists()) {
        try {
          await _requireEmpty(root);
        } catch (_) {
          // Later local edits take priority. A fresh import may be attempted.
          await pending.delete(recursive: true);
          rethrow;
        }
        scope.checkActive();
        await root.rename(previous.path);
      }
      try {
        await pending.rename(root.path);
      } catch (_) {
        if (!await root.exists() && await previous.exists()) {
          await previous.rename(root.path);
        }
        rethrow;
      }
    }
    if (await previous.exists()) {
      if (await root.exists()) {
        await previous.delete(recursive: true);
      } else {
        await previous.rename(root.path);
      }
    }
  });
}
