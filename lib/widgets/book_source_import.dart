import 'dart:async';
import 'dart:io';

import 'package:cross_file/cross_file.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../features/capabilities/presentation/official_tool_scope.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:receive_sharing_intent/receive_sharing_intent.dart';

import '../features/capabilities/data/capability_cloud_sync.dart';
import '../models/book_source.dart';
import '../services/book_library_service.dart';
import '../services/pdf_catalog_service.dart';
import 'app_toast.dart';
import 'book_pdf_import_sheet.dart';
import 'online_book_search_dialog.dart';
import 'reading_book_cloud_choice.dart';

/// Imports one source into a known book and returns its durable record.
Future<BookSourceImportResult?> showExistingBookSourceImport(
  BuildContext context, {
  required int bookId,
  required BookLibraryService library,
  String bookTitle = '',
  VoidCallback? onImporting,
  BuildContext? anchorContext,
}) async {
  final session = CapabilityCloudSync.instance.emailSessionRevision;
  final revision = session.value;
  final policy = OfficialToolScope.policy(context);
  bool sameAccount() =>
      session.value == revision &&
      officialToolEnabled(policy.value, readingPluginId);
  if (!sameAccount()) return null;
  bool canCommit() => context.mounted && sameAccount();
  try {
    if (await library.hasBookBody(bookId)) {
      if (context.mounted && sameAccount()) {
        AppToast.show(context, '这本书已有正文');
      }
      return null;
    }
  } catch (_) {
    if (context.mounted && sameAccount()) {
      AppToast.show(context, '暂时无法检查书籍正文，请重试');
    }
    return null;
  }
  if (!context.mounted || !sameAccount()) return null;
  final action = await showBookAddSourceSheet(
    context,
    anchorContext: anchorContext?.mounted == true ? anchorContext : null,
    forExistingBook: true,
  );
  if (!context.mounted || !sameAccount() || action == null) return null;
  if (action == BookAddAction.findOnline) {
    final title = bookTitle.trim().isNotEmpty
        ? bookTitle
        : (await library.getBook(bookId))?.title ?? '';
    if (!context.mounted || !sameAccount()) return null;
    return showOnlineBookSearch(
      context,
      library: library,
      bookId: bookId,
      title: title,
      onImporting: onImporting,
      canCommit: canCommit,
    );
  }
  Directory? staging;
  var started = false;
  void startImport() {
    if (started || !canCommit()) return;
    started = true;
    onImporting?.call();
  }

  try {
    final file = await switch (action) {
      BookAddAction.importPdf => _pickBookSource(),
      BookAddAction.importFromWechat => pickWechatBookSource(context),
      BookAddAction.findOnline ||
      BookAddAction.scan => Future<PlatformFile?>.value(),
    };
    if (!context.mounted || !sameAccount() || file == null) return null;
    final format = _bookFileFormat(file.name);
    if (format == null) {
      AppToast.show(context, '请选择 PDF 或 EPUB 文件');
      return null;
    }
    final cloudChoice = await showReadingBookCloudChoice(
      context,
      canCommit: canCommit,
    );
    if (!canCommit() || cloudChoice == null) return null;
    startImport();
    var path = file.xFile.path;
    if (path.isEmpty || !await File(path).exists()) {
      final directory = await (await getTemporaryDirectory()).createTemp(
        'book-source-',
      );
      staging = directory;
      path = p.join(directory.path, 'upload.$format');
      await file.xFile.saveTo(path);
    }
    if (!canCommit()) return null;
    final result = await library.importBookSourceForBook(
      bookId: bookId,
      sourcePath: path,
      displayName: file.name,
      format: format,
      canCommit: canCommit,
    );
    if (!context.mounted || !sameAccount()) return null;
    final source = result.source;
    await saveReadingBookCloudChoice(
      context,
      source,
      cloudChoice,
      canCommit: canCommit,
    );
    if (!canCommit()) return null;
    if (format == 'pdf' &&
        source.catalogStatus != 'processing' &&
        source.catalogStatus != 'confirmed' &&
        (source.catalogParserVersion < PdfCatalogService.parserVersion ||
            source.catalogStatus == 'not_started' ||
            source.catalogStatus == 'failed')) {
      unawaited(library.parsePdfCatalogForSource(source));
    }
    return result;
  } catch (error) {
    if (context.mounted && sameAccount()) {
      AppToast.show(context, '资料导入失败：$error');
    }
    return null;
  } finally {
    try {
      await staging?.delete(recursive: true);
    } on FileSystemException {
      // Only a private temporary copy is left; the imported record is valid.
    }
  }
}

Future<PlatformFile?> _pickBookSource() => FilePicker.pickFile(
  type: FileType.custom,
  allowedExtensions: supportedBookSourceFileExtensions,
);

String? _bookFileFormat(String name) {
  final extension = p.extension(name).toLowerCase();
  if (extension == '.pdf') return 'pdf';
  if (extension == '.epub') return 'epub';
  return null;
}

bool Function(List<PlatformFile>)? _pendingWechatSources;
bool _pendingWechatAnyFile = false;

PlatformFile? _sharedFile(SharedMediaFile media, {required bool anyFile}) {
  if (media.type == SharedMediaType.url || media.type == SharedMediaType.text)
    return null;
  if (!anyFile && media.type != SharedMediaType.file) return null;
  try {
    final uri = Uri.tryParse(media.path);
    final path = uri?.scheme == 'file' ? uri!.toFilePath() : media.path;
    final basename = p.basename(path);
    final format =
        _bookFileFormat(basename) ??
        switch (media.mimeType) {
          'application/pdf' => 'pdf',
          'application/epub+zip' => 'epub',
          _ => null,
        };
    if ((!anyFile && format == null) || !File(path).existsSync()) return null;
    final name = anyFile || _bookFileFormat(basename) != null
        ? basename
        : '$basename.$format';
    return _SharedBookFile(path, name);
  } on Object {
    return null;
  }
}

List<PlatformFile> knowledgeSharedFiles(List<SharedMediaFile> shared) => [
  for (final media in shared)
    if (_sharedFile(media, anyFile: true) case final file?) file,
];

/// Routes the share before the homepage can treat it as a chat attachment.
List<SharedMediaFile> routeExistingBookSharedMedia(
  List<SharedMediaFile> shared,
) {
  final receive = _pendingWechatSources;
  if (receive == null) return shared;
  if (_pendingWechatAnyFile) {
    final files = knowledgeSharedFiles(shared);
    return files.isNotEmpty && receive(files) ? const [] : shared;
  }
  for (final (index, media) in shared.indexed) {
    final file = _sharedFile(media, anyFile: false);
    if (file != null && receive([file])) {
      return [...shared.take(index), ...shared.skip(index + 1)];
    }
  }
  return shared;
}

Future<PlatformFile?> pickWechatBookSource(BuildContext context) async =>
    (await _pickWechatSources(context)).firstOrNull;

Future<List<PlatformFile>> pickKnowledgeWechatSources(
  BuildContext context, {
  required Future<void> Function() beforeOpenWechat,
}) => _pickWechatSources(
  context,
  anyFile: true,
  beforeOpenWechat: beforeOpenWechat,
);

Future<List<PlatformFile>> _pickWechatSources(
  BuildContext context, {
  bool anyFile = false,
  Future<void> Function()? beforeOpenWechat,
}) async {
  final acceptSystemShare =
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
  final session = CapabilityCloudSync.instance.emailSessionRevision;
  final revision = session.value;
  bool canUseImport() =>
      context.mounted && (anyFile || session.value == revision);
  final navigator = Navigator.of(context, rootNavigator: true);
  var sharedFiles = const <PlatformFile>[];
  bool Function(List<PlatformFile>)? handler;
  final bool? picked;
  try {
    final route = DialogRoute<bool>(
      context: context,
      themes: InheritedTheme.capture(from: context, to: navigator.context),
      barrierColor:
          DialogTheme.of(context).barrierColor ??
          Theme.of(context).dialogTheme.barrierColor ??
          Colors.black54,
      traversalEdgeBehavior: TraversalEdgeBehavior.closedLoop,
      builder: (dialogContext) {
        if (acceptSystemShare) {
          handler ??= (files) {
            if (!canUseImport() ||
                !dialogContext.mounted ||
                ModalRoute.of(dialogContext)?.isCurrent != true ||
                sharedFiles.isNotEmpty)
              return false;
            sharedFiles = files;
            Navigator.pop(dialogContext, true);
            return true;
          };
          _pendingWechatSources = handler;
          _pendingWechatAnyFile = anyFile;
        }
        return AlertDialog(
          title: Text(anyFile ? '微信文件' : '微信导入'),
          content: Text(
            acceptSystemShare && anyFile
                ? '在微信打开文件，选择「其他应用打开」或系统分享，再选回本应用。文件会导入当前知识库。'
                : acceptSystemShare
                ? '保持此窗口开启。在微信打开一份 PDF 或 EPUB，选择「其他应用打开」或系统分享，再选回本应用。也可以选择已保存的微信文件。'
                : anyFile
                ? '先将微信文件保存到设备，再选择该文件。'
                : '先将微信里的 PDF 或 EPUB 保存到设备，再选择该文件。',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('取消'),
            ),
            if (acceptSystemShare && anyFile)
              TextButton(
                onPressed: () async {
                  try {
                    await beforeOpenWechat?.call();
                    if (!dialogContext.mounted ||
                        ModalRoute.of(dialogContext)?.isCurrent != true)
                      return;
                    final opened = await const MethodChannel(
                      'xiaoqi_app/runtime_config',
                    ).invokeMethod<bool>('openWechat');
                    if (opened != true && dialogContext.mounted) {
                      AppToast.show(dialogContext, '无法打开微信，可选择已保存的文件');
                    }
                  } on Object {
                    if (dialogContext.mounted)
                      AppToast.show(dialogContext, '无法打开微信');
                  }
                },
                child: const Text('打开微信'),
              ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('选择已保存文件'),
            ),
          ],
        );
      },
    );
    picked = await (anyFile
        ? navigator.push(route)
        : pushAccountBookImportRoute(navigator, route));
  } finally {
    if (identical(_pendingWechatSources, handler)) {
      _pendingWechatSources = null;
      _pendingWechatAnyFile = false;
    }
  }
  if (!canUseImport() || picked != true) return const [];
  if (sharedFiles.isNotEmpty) return sharedFiles;
  final file = await (anyFile ? FilePicker.pickFile() : _pickBookSource());
  return file == null || !canUseImport() ? const [] : [file];
}

final class _SharedBookFile extends PlatformFile {
  _SharedBookFile(String path, this.name)
    : uri = Uri.file(path),
      xFile = XFile(path, name: name);

  @override
  final String name;

  @override
  final Uri uri;

  @override
  final XFile xFile;

  @override
  int? lengthSync() {
    try {
      return File.fromUri(uri).lengthSync();
    } on FileSystemException {
      return null;
    }
  }

  @override
  Future<int?> length() async => lengthSync();

  @override
  Future<Uint8List> readAsBytes() => xFile.readAsBytes();

  @override
  Stream<Uint8List> readAsByteStream() => xFile.openRead();
}
