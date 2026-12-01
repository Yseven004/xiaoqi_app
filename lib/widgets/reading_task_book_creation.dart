import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../config/api_config.dart';
import '../models/book_library_item.dart';
import '../models/book_recognition.dart';
import '../models/book_source.dart';
import '../plugins/book_metadata/book_metadata_plugin.dart';
import '../services/book_library_service.dart';
import '../services/book_recognition_repository.dart';
import '../services/pdf_catalog_service.dart';
import '../pages/book_isbn_scanner_page.dart';
import 'book_metadata_form_sheet.dart';
import 'book_pdf_import_sheet.dart';
import 'book_source_import.dart';
import 'app_toast.dart';
import 'online_book_search_dialog.dart';
import 'reading_book_cloud_choice.dart';

Future<BookLibraryItem?> createBookForReadingTask(
  BuildContext context, {
  required BookLibraryService library,
}) async {
  final action = await showBookAddSourceSheet(context);
  if (!context.mounted || action == null) return null;

  final int? bookId;
  if (action == BookAddAction.scan) {
    bookId = await scanAndSaveReadingBook(context, library);
  } else if (action == BookAddAction.findOnline) {
    bookId = (await showOnlineBookSearch(
      context,
      library: library,
    ))?.source.bookId;
  } else {
    if (!context.mounted) return null;
    bookId = await _importBook(
      context,
      library,
      fromWechat: action == BookAddAction.importFromWechat,
    );
  }
  if (!context.mounted || bookId == null) return null;
  return library.getBookLibraryItem(bookId);
}

Future<int?> scanAndSaveReadingBook(
  BuildContext context,
  BookLibraryService library,
) async {
  final recognition = ApiConfig.useCloudBookRecognition
      ? CloudBookRecognitionRepository()
      : MockBookRecognitionRepository();
  final candidate = await Navigator.of(context).push<BookCandidate>(
    MaterialPageRoute(
      fullscreenDialog: true,
      builder: (_) => BookIsbnScannerPage(
        repository: recognition,
        bookLibraryService: library,
        metadataPlugin: resolveBookMetadataPlugin(),
      ),
    ),
  );
  if (!context.mounted || candidate == null) return null;

  final firstConfirmation = await showBookMetadataForm(
    context: context,
    initial: candidate.book,
  );
  if (!context.mounted || firstConfirmation == null) return null;
  var confirmedBook = firstConfirmation.book;
  if (confirmedBook.title.trim().isEmpty || confirmedBook.title == '待确认书籍') {
    final completed = await showBookMetadataForm(
      context: context,
      initial: confirmedBook,
    );
    if (!context.mounted || completed == null) return null;
    confirmedBook = completed.book;
  }
  return library.saveBook(confirmedBook);
}

Future<int?> _importBook(
  BuildContext context,
  BookLibraryService library, {
  required bool fromWechat,
}) async {
  Future<PlatformFile?> pick() =>
      fromWechat ? pickWechatBookSource(context) : _pickBookSource(context);
  PlatformFile? file = await pick();
  while (context.mounted && file != null) {
    final books = await library.listBooks();
    if (!context.mounted) return null;
    final selection = await showBookPdfImportSheet(
      context: context,
      file: file,
      books: books,
    );
    if (selection == null) return null;
    if (!context.mounted) {
      await selection.metadataPreview?.dispose();
      return null;
    }
    if (selection.shouldReselect) {
      file = await pick();
      continue;
    }

    try {
      final cloudChoice = await showReadingBookCloudChoice(context);
      if (!context.mounted || cloudChoice == null) return null;
      final sourcePath = await _ensurePickedFilePath(file);
      final format = inferBookSourceFormat(file.name);
      final newBook = selection.newBook;
      final outcome = newBook != null
          ? await library.importLocalBookWithSource(
              book: newBook,
              sourcePath: sourcePath,
              displayName: file.name,
              format: format,
            )
          : await library.importBookSourceForBook(
              bookId: selection.bookId!,
              sourcePath: sourcePath,
              displayName: file.name,
              format: format,
            );
      await saveReadingBookCloudChoice(
        context.mounted ? context : null,
        outcome.source,
        cloudChoice,
      );
      if (outcome.source.format == 'pdf' &&
          outcome.source.catalogStatus != 'processing' &&
          outcome.source.catalogStatus != 'confirmed' &&
          (outcome.source.catalogParserVersion <
                  PdfCatalogService.parserVersion ||
              outcome.source.catalogStatus == 'not_started' ||
              outcome.source.catalogStatus == 'failed')) {
        unawaited(library.parsePdfCatalogForSource(outcome.source));
      }
      if (outcome.reusedExisting && context.mounted) {
        AppToast.show(context, '这份资料已经在本书资料中，不会重复添加');
      }
      return outcome.source.bookId;
    } catch (error) {
      if (context.mounted) {
        AppToast.show(context, '资料导入失败：$error');
      }
      return null;
    } finally {
      await selection.metadataPreview?.dispose();
    }
  }
  return null;
}

Future<PlatformFile?> _pickBookSource(BuildContext context) async {
  final file = await FilePicker.pickFile(
    type: FileType.custom,
    allowedExtensions: supportedBookSourceFileExtensions,
  );
  if (!context.mounted || file == null) return null;
  final format = inferBookSourceFormat(file.name);
  if (!supportedBookSourceFormats.contains(format)) {
    AppToast.show(context, '目前支持导入 PDF 或 EPUB 文件');
    return null;
  }
  return file;
}

Future<String> _ensurePickedFilePath(PlatformFile file) async {
  final existingPath = file.path;
  if (existingPath != null &&
      existingPath.trim().isNotEmpty &&
      await File(existingPath).exists()) {
    return existingPath;
  }
  final bytes = await file.readAsBytes();
  final temporary = await getTemporaryDirectory();
  final fallback = File(p.join(temporary.path, file.name));
  await fallback.writeAsBytes(bytes, flush: true);
  return fallback.path;
}
