import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../features/capabilities/presentation/official_tool_scope.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../features/capabilities/data/capability_cloud_sync.dart';
import '../models/book_source.dart';
import '../pages/book_isbn_scanner_page.dart';
import '../plugins/book_metadata/book_metadata_plugin.dart';
import '../services/book_library_service.dart';
import '../services/book_recognition_repository.dart';
import '../services/pdf_catalog_service.dart';
import 'app_toast.dart';
import 'book_editor_dialog.dart';
import 'book_pdf_import_sheet.dart';
import 'book_source_import.dart';
import 'online_book_search_dialog.dart';
import 'reading_book_cloud_choice.dart';

/// Runs the existing book creation/import interaction and returns the affected book.
Future<int?> runBookAddFlow(
  BuildContext context,
  BookLibraryService library,
  BookAddAction action, {
  BookRecognitionRepository? recognitionRepository,
  BookMetadataPlugin? metadataPlugin,
  bool Function()? scopeIsCurrent,
  BookEditorRoutePresenter presentRoute = openBookEditorRoute,
  PlatformFile? selectedFile,
}) async {
  final policy = OfficialToolScope.policy(context);
  final session = CapabilityCloudSync.instance.emailSessionRevision;
  final revision = session.value;
  bool sameScope() =>
      session.value == revision &&
      scopeIsCurrent?.call() != false &&
      officialToolEnabled(policy.value, readingPluginId) &&
      (action != BookAddAction.scan ||
          officialToolEnabled(policy.value, isbnScannerId)) &&
      (action != BookAddAction.findOnline ||
          officialToolEnabled(policy.value, onlineBookSearchId));
  bool canCommit() => context.mounted && sameScope();
  if (!canCommit()) return null;
  try {
    switch (action) {
      case BookAddAction.findOnline:
        return (await showOnlineBookSearch(
          context,
          library: library,
          canCommit: canCommit,
        ))?.source.bookId;
      case BookAddAction.scan:
        return await scanAndSaveBook(
          context,
          library,
          repository: recognitionRepository,
          metadataPlugin: metadataPlugin,
          canCommit: canCommit,
          presentRoute: presentRoute,
        );
      case BookAddAction.importPdf:
      case BookAddAction.importFromWechat:
        return await _importBookSource(
          context,
          library,
          fromWechat: action == BookAddAction.importFromWechat,
          sameScope: sameScope,
          presentRoute: presentRoute,
          initialFile: selectedFile,
        );
    }
  } catch (error) {
    if (canCommit()) {
      AppToast.show(context, switch (action) {
        BookAddAction.findOnline => '网上找书失败，请重试',
        BookAddAction.scan => '书籍保存失败：$error',
        _ => '资料导入失败：$error',
      });
    }
    return null;
  }
}

Future<int?> _importBookSource(
  BuildContext context,
  BookLibraryService library, {
  required bool fromWechat,
  required bool Function() sameScope,
  required BookEditorRoutePresenter presentRoute,
  PlatformFile? initialFile,
}) async {
  bool canCommit() => context.mounted && sameScope();
  Future<PlatformFile?> pick() => fromWechat
      ? presentRoute(context, () => pickWechatBookSource(context))
      : pickLocalBookFile(context);
  var file = initialFile ?? await pick();
  while (canCommit() && file != null) {
    final selectedFile = file;
    final availableBooks = await library.listBooksWithoutBody();
    if (!context.mounted || !sameScope()) return null;
    final selection = await showBookPdfImportSheet(
      context: context,
      file: selectedFile,
      books: availableBooks,
      presentRoute: presentRoute,
    );
    if (selection == null) return null;
    Directory? staging;
    try {
      if (!context.mounted || !sameScope()) return null;
      if (selection.shouldReselect) {
        file = await pick();
        continue;
      }
      final cloudChoice = await showReadingBookCloudChoice(
        context,
        canCommit: canCommit,
      );
      if (!canCommit() || cloudChoice == null) return null;
      final format = inferBookSourceFormat(selectedFile.name);
      var sourcePath = selectedFile.xFile.path;
      if (sourcePath.isEmpty || !await File(sourcePath).exists()) {
        staging = await (await getTemporaryDirectory()).createTemp('book-add-');
        sourcePath = p.join(staging.path, 'upload.$format');
        await selectedFile.xFile.saveTo(sourcePath);
      }
      if (!canCommit()) return null;
      final newBook = selection.newBook;
      final outcome = newBook != null
          ? await library.importLocalBookWithSource(
              book: newBook,
              sourcePath: sourcePath,
              displayName: selectedFile.name,
              format: format,
              canCommit: canCommit,
            )
          : await library.importBookSourceForBook(
              bookId: selection.bookId!,
              sourcePath: sourcePath,
              displayName: selectedFile.name,
              format: format,
              canCommit: canCommit,
            );
      if (!context.mounted || !sameScope()) return null;
      final source = outcome.source;
      await saveReadingBookCloudChoice(
        context,
        source,
        cloudChoice,
        canCommit: canCommit,
      );
      if (!canCommit()) return null;
      if (source.format == 'pdf' &&
          source.catalogStatus != 'processing' &&
          source.catalogStatus != 'confirmed' &&
          (source.catalogParserVersion < PdfCatalogService.parserVersion ||
              source.catalogStatus == 'not_started' ||
              source.catalogStatus == 'failed')) {
        unawaited(library.parsePdfCatalogForSource(source));
      }
      if (context.mounted && outcome.reusedExisting) {
        AppToast.show(context, '这份资料已经在本书资料中，不会重复添加');
      }
      return source.bookId;
    } finally {
      try {
        await staging?.delete(recursive: true);
      } on FileSystemException {
        // SQLite stores its own copy independently of the temporary file.
      }
      await selection.metadataPreview?.dispose();
    }
  }
  return null;
}

Future<PlatformFile?> pickLocalBookFile(BuildContext context) async {
  final file = await FilePicker.pickFile(
    type: FileType.custom,
    allowedExtensions: supportedBookSourceFileExtensions,
  );
  if (!context.mounted || file == null) return null;
  if (!supportedBookSourceFormats.contains(inferBookSourceFormat(file.name))) {
    AppToast.show(context, '目前支持导入 PDF 或 EPUB 文件');
    return null;
  }
  return file;
}
