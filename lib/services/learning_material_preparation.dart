import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../features/capabilities/data/capability_cloud_sync.dart';
import '../models/home_chat_attachment.dart';
import 'account_storage.dart';
import 'home_chat_attachment_preparer.dart';
import 'learning_space_store.dart';

class LearningMaterialPreparation {
  LearningMaterialPreparation._();

  static LearningMaterialPreparation get instance =>
      AccountStorage.current.resource(
        LearningMaterialPreparation._,
        onExit: (value) => value._preparer.dispose(),
      );
  final _preparer = HomeChatAttachmentPreparer();
  final changes = ValueNotifier<int>(0);
  final _queued = <int>{};
  Future<void> _queue = Future<void>.value();

  Future<void> ensurePrepared(LearningSpaceStore store, LearningMaterial item) {
    prepare(store, item, retry: true);
    return _queue;
  }

  void prepare(
    LearningSpaceStore store,
    LearningMaterial item, {
    bool retry = false,
  }) {
    if (store.scope == 'local' ||
        item.hasReadyAttachment ||
        item.kind == 'book' ||
        (item.kind == 'link' && item.readableText == null) ||
        (!retry && item.preparationError != null) ||
        !_queued.add(item.id)) {
      return;
    }
    _queue =
        AccountStorage.runScoped(
          () => _queue.then((_) => _prepare(store, item)),
        ).whenComplete(() {
          _queued.remove(item.id);
          changes.value++;
        });
  }

  Future<void> _prepare(LearningSpaceStore store, LearningMaterial item) async {
    try {
      await store.checkAccount();
      final current = await store.material(item.id);
      if (current == null ||
          current.readableText != item.readableText ||
          current.hasReadyAttachment)
        return;
      final isLink = item.kind == 'link';
      final mimeType = isLink ? 'text/markdown' : _mime(item.title);
      if (mimeType == null) {
        await store.saveMaterialPreparation(item, error: '此格式暂不支持正文检索');
        return;
      }
      final auth = (await CapabilityCloudSync.instance
          .authenticatedHeaders())['Authorization']!;
      await store.checkAccount();
      final file = isLink
          ? await store.linkSnapshot(item)
          : File(item.location);
      final stats = await file.stat();
      if (stats.type != FileSystemEntityType.file || stats.size == 0) {
        await store.saveMaterialPreparation(item, error: '原资料不可用');
        return;
      }
      final prepared = await _preparer.prepare(
        HomeChatAttachment(
          id: 'knowledge-${item.id}-${p.basename(file.path)}',
          name: isLink ? '${item.title}.md' : item.title,
          path: file.path,
          mimeType: mimeType,
          byteLength: stats.size,
          source: 'knowledge_base',
        ),
        expectedAuthorization: auth,
      );
      if (prepared.remoteAttachmentId == null ||
          prepared.preparationExpiresAt == null) {
        await store.saveMaterialPreparation(item, error: '正文还未就绪，可重试');
        return;
      }
      await store.saveMaterialPreparation(
        item,
        attachmentId: prepared.remoteAttachmentId,
        expiresAt: prepared.preparationExpiresAt,
      );
    } catch (_) {
      try {
        await store.saveMaterialPreparation(item, error: '正文读取失败，可重试');
      } catch (_) {
        // Account changes and removed records leave earlier source data intact.
      }
    }
  }

  String? _mime(String name) => switch (p.extension(name).toLowerCase()) {
    '.pdf' => 'application/pdf',
    '.epub' => 'application/epub+zip',
    '.doc' => 'application/msword',
    '.docx' =>
      'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
    '.ppt' => 'application/vnd.ms-powerpoint',
    '.pptx' =>
      'application/vnd.openxmlformats-officedocument.presentationml.presentation',
    '.xls' => 'application/vnd.ms-excel',
    '.xlsx' =>
      'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
    '.txt' => 'text/plain',
    '.md' || '.markdown' => 'text/markdown',
    _ => null,
  };
}
