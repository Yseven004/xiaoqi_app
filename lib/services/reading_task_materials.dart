import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import '../features/capabilities/data/capability_cloud_sync.dart';
import '../models/book_source.dart';
import '../models/home_chat_attachment.dart';
import 'book_library_service.dart';
import 'home_chat_attachment_preparer.dart';
import 'reading_book_preparation.dart';

class ReadingTaskMaterialIssue {
  const ReadingTaskMaterialIssue(this.sourceName, this.message);

  final String sourceName;
  final String message;
}

class ReadingTaskMaterialResult {
  const ReadingTaskMaterialResult({
    this.materials = const [],
    this.issues = const [],
  });

  final List<Map<String, Object?>> materials;
  final List<ReadingTaskMaterialIssue> issues;
}

/// Sends the selected book's original sources through the authenticated
/// attachment API. The server converts each file to Markdown with MarkItDown.
class ReadingTaskMaterials {
  ReadingTaskMaterials({CapabilityCloudSync? cloud})
    : _cloud = cloud ?? CapabilityCloudSync.instance,
      _attachments = HomeChatAttachmentPreparer(
        cloud: cloud,
        attachmentProfile: readingBookMarkItDownAttachmentProfile,
      );

  final CapabilityCloudSync _cloud;
  final HomeChatAttachmentPreparer _attachments;
  Future<void> _pending = Future<void>.value();
  bool _disposed = false;

  Future<ReadingTaskMaterialResult> prepare({
    required BookLibraryService library,
    required int bookId,
    int? sourceId,
    bool Function()? isCancelled,
    bool allowLegacyConversion = true,
  }) {
    Future<ReadingTaskMaterialResult> prepareMaterials() => _prepare(
      library: library,
      bookId: bookId,
      sourceId: sourceId,
      isCancelled: () => _disposed || isCancelled?.call() == true,
      allowLegacyConversion: allowLegacyConversion,
    );
    // A lookup of the progressive index must not wait behind a legacy upload.
    if (!allowLegacyConversion) return prepareMaterials();
    final operation = _pending.then((_) => prepareMaterials());
    _pending = operation.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return operation;
  }

  Future<ReadingTaskMaterialResult> _prepare({
    required BookLibraryService library,
    required int bookId,
    required int? sourceId,
    required bool Function() isCancelled,
    required bool allowLegacyConversion,
  }) async {
    if (isCancelled()) return const ReadingTaskMaterialResult();
    final allSources = await library.listSourcesForBook(bookId);
    if (isCancelled()) return const ReadingTaskMaterialResult();
    final sources = sourceId == null
        ? allSources
        : allSources.where((source) => source.id == sourceId);
    if (sources.isEmpty) {
      if (sourceId != null) {
        return const ReadingTaskMaterialResult(
          issues: [ReadingTaskMaterialIssue('关联资料', '资料已移除，请重新选择')],
        );
      }
      return const ReadingTaskMaterialResult();
    }

    final materials = <Map<String, Object?>>[];
    final issues = <ReadingTaskMaterialIssue>[];
    final authorization = (await _cloud
        .authenticatedHeaders())['Authorization'];
    if (authorization == null) throw StateError('登录状态已失效，请重新登录');

    for (final source in sources) {
      if (isCancelled()) return const ReadingTaskMaterialResult();
      final title = _sourceTitle(source);
      final format = normalizeBookSourceFormat(source.format);
      final mimeType = switch (format) {
        'pdf' => 'application/pdf',
        'epub' => 'application/epub+zip',
        _ => null,
      };
      if (mimeType == null) {
        issues.add(ReadingTaskMaterialIssue(title, '阅读任务支持转换 PDF 和 EPUB'));
        continue;
      }
      if (source.status != 'ready') {
        issues.add(ReadingTaskMaterialIssue(title, '资料尚未就绪'));
        continue;
      }
      try {
        final progressive = ReadingBookPreparation.instance;
        final cloudChoice = await progressive.cloudChoice(source);
        if (cloudChoice != null || !allowLegacyConversion) {
          if (cloudChoice == true) {
            final material = await progressive.material(source, authorization);
            if (material != null) {
              materials.add(material);
              continue;
            }
          }
          issues.add(
            ReadingTaskMaterialIssue(title, switch (cloudChoice) {
              true => '正在准备已授权的书籍正文',
              false => '原文件仅保存在本机',
              null => '尚未取得此版本的云端正文授权',
            }),
          );
          continue;
        }
        final stat = await File(source.filePath).stat();
        if (stat.type != FileSystemEntityType.file) {
          throw const _ReadingTaskMaterialFailure('找不到原文件，请重新导入');
        }
        final materialId = localMaterialId(source, stat);
        final attachment = HomeChatAttachment(
          id: materialId,
          name: '$title.$format',
          path: source.filePath,
          mimeType: mimeType,
          byteLength: stat.size,
          source: 'reading_task',
        );
        await _checkSession(authorization);
        if (isCancelled()) return const ReadingTaskMaterialResult();
        final prepared = await _attachments.prepare(
          attachment,
          isCancelled: isCancelled,
          expectedAuthorization: authorization,
        );
        await _checkSession(authorization);
        if (isCancelled()) return const ReadingTaskMaterialResult();

        final current = (await library.listSourcesForBook(
          source.bookId,
        )).where((item) => item.id == source.id).firstOrNull;
        if (current == null ||
            localMaterialId(current, await File(current.filePath).stat()) !=
                materialId) {
          throw const _ReadingTaskMaterialFailure('资料已更新，请重新发送问题');
        }
        final remoteId = prepared.remoteAttachmentId;
        if (remoteId == null ||
            remoteId.isEmpty ||
            prepared.preparationPhase != 'ready' ||
            prepared.preparationCoverage != 'full') {
          throw const _ReadingTaskMaterialFailure('正文资料读取尚未完成');
        }
        materials.add({
          'id': attachment.id,
          'name': source.displayName,
          'attachment_id': remoteId,
          if (source.contentHash.isNotEmpty)
            'source_version': source.contentHash.toLowerCase(),
          'kind': 'document',
        });
        if (prepared.preparationSkippedPages > 0) {
          issues.add(
            ReadingTaskMaterialIssue(
              title,
              '已同步可读取的正文。有 ${prepared.preparationSkippedPages} 页没有可提取的文字。',
            ),
          );
        }
      } on _ReadingTaskAccountChanged {
        rethrow;
      } on Object catch (error) {
        if (error is AttachmentCloudException &&
            error.code == 'account_changed') {
          throw const _ReadingTaskAccountChanged();
        }
        if (isCancelled()) return const ReadingTaskMaterialResult();
        issues.add(ReadingTaskMaterialIssue(title, _materialError(error)));
      }
    }
    await _checkSession(authorization);
    return ReadingTaskMaterialResult(
      materials: List.unmodifiable(materials),
      issues: List.unmodifiable(issues),
    );
  }

  Future<void> _checkSession(String authorization) async {
    try {
      final headers = await _cloud.authenticatedHeaders();
      if (headers['Authorization'] == authorization) return;
    } on StateError {
      // A signed-out session cannot reference the converted materials.
    }
    throw const _ReadingTaskAccountChanged();
  }

  /// Identifies the local source that was used to prepare a converted material.
  static String localMaterialId(BookSourceRecord source, FileStat stat) =>
      'reading-book-${_sourceStamp(source, stat)}';

  static String _sourceStamp(BookSourceRecord source, FileStat stat) => sha256
      .convert(
        utf8.encode(
          jsonEncode([
            source.bookId,
            source.id,
            source.filePath,
            source.displayName,
            source.format,
            source.status,
            source.updatedAt,
            source.contentHash,
            source.sourceVersionId,
            stat.size,
            stat.modified.microsecondsSinceEpoch,
          ]),
        ),
      )
      .toString();

  String _sourceTitle(BookSourceRecord source) {
    final cleaned = source.displayName
        .replaceAll(RegExp(r'[\x00-\x1f\x7f/\\]'), ' ')
        .replaceFirst(RegExp(r'\.(pdf|epub)$', caseSensitive: false), '')
        .trim();
    return cleaned.isEmpty
        ? '阅读资料'
        : String.fromCharCodes(cleaned.runes.take(120));
  }

  String _materialError(Object error) => switch (error) {
    _ReadingTaskMaterialFailure(:final message) => message,
    AttachmentCloudException(code: 'no_readable_text') => '没有可提取的文字',
    AttachmentCloudException(code: 'invalid_size') => '原始资料为空或超过 256 MB 限制',
    AttachmentCloudException(code: 'unexpected_attachment_profile') =>
      '服务端暂未提供所需的 Markdown 转换',
    AttachmentCloudException(code: 'attachment_not_ready') =>
      '正文资料仍在准备，请重新发送问题',
    AttachmentCloudException() => '正文同步失败，请重新发送问题重试',
    FormatException() => '无法整理正文，请检查原文件后重试',
    _ => '正文同步失败，请重新发送问题重试',
  };

  Future<void> dispose() {
    if (_disposed) return _pending;
    _disposed = true;
    _attachments.dispose();
    return _pending;
  }
}

class _ReadingTaskAccountChanged extends FormatException {
  const _ReadingTaskAccountChanged() : super('账号已变更，请重新发送问题');
}

class _ReadingTaskMaterialFailure extends FormatException {
  const _ReadingTaskMaterialFailure(super.message);
}
