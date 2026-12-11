import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:open_filex/open_filex.dart';

import '../features/ai_study_annotation/data/ai_conversation_history.dart';
import '../models/agent_material_evidence.dart';
import '../features/capabilities/data/capability_cloud_sync.dart';
import '../models/book_source.dart';
import '../models/reading_companion_evidence.dart';
import '../pages/book_sources_page.dart';
import '../services/book_library_service.dart';
import '../services/learning_space_store.dart';
import '../services/reading_task_materials.dart';
import 'app_toast.dart';
import 'learning_text_preview.dart';

/// The message's branch and linked book determine which local files may open.
Future<void> openAgentMaterialEvidence(
  BuildContext context,
  AgentMaterialEvidence evidence,
  AiConversationRecord record, {
  AiConversationMessage? question,
  Future<void> Function(ReadingCompanionEvidence)? revealInBook,
}) async {
  final revision = CapabilityCloudSync.instance.emailSessionRevision.value;
  bool sameAccount() =>
      CapabilityCloudSync.instance.emailSessionRevision.value == revision;
  void unavailable() {
    if (context.mounted) AppToast.show(context, '此版本的资料暂不可用');
  }

  try {
    final learningId = RegExp(
      r'^learning-(\d+)(?:-|$)',
    ).firstMatch(evidence.materialId);
    if (learningId != null) {
      final store = await LearningSpaceStore.open();
      final material = await store.material(int.parse(learningId.group(1)!));
      if (material == null || !context.mounted || !sameAccount()) {
        unavailable();
        return;
      }
      if (material.kind == 'link') {
        final url = Uri.tryParse(material.location);
        if (url == null || !{'http', 'https'}.contains(url.scheme)) {
          unavailable();
          return;
        }
        final version = evidence.version?.toLowerCase();
        final snapshot = version == null
            ? null
            : await store.archivedLink(version);
        if (snapshot == null ||
            (await sha256.bind(snapshot.openRead()).first).toString() !=
                version) {
          unavailable();
          return;
        }
        final body = await snapshot.readAsString();
        if (!context.mounted || !sameAccount()) return;
        await Navigator.of(context).push<void>(
          MaterialPageRoute(
            builder: (_) => LearningTextPreview(
              title: evidence.title,
              locator: evidence.locator,
              text: body,
              sourceUrl: url,
            ),
          ),
        );
        return;
      }
      if (material.bookId == null) {
        final file = File(material.location);
        if (evidence.version == null ||
            !await file.exists() ||
            (await sha256.bind(file.openRead()).first).toString() !=
                evidence.version!.toLowerCase()) {
          unavailable();
          return;
        }
        if (!context.mounted || !sameAccount()) return;
        final name = material.title.toLowerCase();
        if (name.endsWith('.pdf')) {
          await Navigator.of(context).push<void>(
            MaterialPageRoute(
              builder: (_) => PdfSourceReaderPage(
                path: file.path,
                title: material.title,
                initialPage: evidence.page ?? 1,
              ),
            ),
          );
        } else if (name.endsWith('.epub')) {
          await Navigator.of(context).push<void>(
            MaterialPageRoute(
              builder: (_) => EpubSourceReaderPage.attachment(
                path: file.path,
                title: material.title,
                chapterId: evidence.chapterId,
              ),
            ),
          );
        } else if ((await OpenFilex.open(file.path)).type != ResultType.done) {
          unavailable();
        }
        return;
      }
      final book = material.bookId!;
      record = AiConversationRecord.empty(bookId: book);
    }
    var node = question ?? record.messages.lastOrNull;
    final ancestors = <String>{};
    while (node != null && ancestors.add(node.id)) {
      final attachment = node.attachments
          .where((a) => a.id == evidence.materialId)
          .firstOrNull;
      if (attachment != null) {
        final file = File(attachment.path);
        if (!await file.exists()) {
          unavailable();
          return;
        }
        final expected = evidence.version ?? attachment.contentHash;
        if (expected == null ||
            (await sha256.bind(file.openRead()).first).toString() !=
                expected.toLowerCase()) {
          unavailable();
          return;
        }
        if (!context.mounted || !sameAccount()) return;
        if (attachment.mimeType == 'application/pdf' ||
            attachment.name.toLowerCase().endsWith('.pdf')) {
          await Navigator.of(context).push<void>(
            MaterialPageRoute(
              builder: (_) => PdfSourceReaderPage(
                path: file.path,
                title: attachment.name,
                initialPage: evidence.page ?? 1,
              ),
            ),
          );
        } else if (attachment.mimeType == 'application/epub+zip' ||
            attachment.name.toLowerCase().endsWith('.epub')) {
          await Navigator.of(context).push<void>(
            MaterialPageRoute(
              builder: (_) => EpubSourceReaderPage.attachment(
                path: file.path,
                title: attachment.name,
                chapterId: evidence.chapterId,
              ),
            ),
          );
        } else if ((await OpenFilex.open(file.path)).type != ResultType.done) {
          unavailable();
        }
        return;
      }
      node = node.parentMessageId == null
          ? null
          : record.nodeById(node.parentMessageId!);
    }
    final bookId = record.bookId;
    if (bookId == null) {
      unavailable();
      return;
    }
    final library = BookLibraryService();
    final sources = await library.listSourcesForBook(bookId);
    for (final source in sources.where((s) => s.status == 'ready')) {
      final file = File(source.filePath);
      final stat = await file.stat();
      if (stat.type != FileSystemEntityType.file) continue;
      final citedVersion = evidence.version?.toLowerCase();
      final libraryVersion = source.contentHash.toLowerCase();
      if (citedVersion != null && libraryVersion.isNotEmpty) {
        if (citedVersion != libraryVersion) continue;
      } else if (ReadingTaskMaterials.localMaterialId(source, stat) !=
          evidence.materialId) {
        continue;
      }
      final expectedVersion =
          citedVersion ?? (libraryVersion.isEmpty ? null : libraryVersion);
      if (expectedVersion != null &&
          (await sha256.bind(file.openRead()).first).toString() !=
              expectedVersion) {
        continue;
      }
      if (!context.mounted || !sameAccount()) return;
      final anchor = ReadingCompanionEvidence.fromJson({
        ...evidence.toJson(),
        'source_version': expectedVersion,
      });
      if (revealInBook != null && anchor != null) {
        await revealInBook(anchor);
      } else if (normalizeBookSourceFormat(source.format) == 'pdf') {
        await Navigator.of(context).push<void>(
          MaterialPageRoute(
            builder: (_) => PdfSourceReaderPage(
              path: file.path,
              title: source.displayName,
              initialPage: evidence.page ?? 1,
            ),
          ),
        );
      } else if (normalizeBookSourceFormat(source.format) == 'epub') {
        await Navigator.of(context).push<void>(
          MaterialPageRoute(
            builder: (_) => EpubSourceReaderPage(
              source: source,
              bookLibraryService: library,
              chapterId: evidence.chapterId,
            ),
          ),
        );
      } else if ((await OpenFilex.open(file.path)).type != ResultType.done) {
        unavailable();
      }
      return;
    }
    unavailable();
  } on Object {
    unavailable();
  }
}
