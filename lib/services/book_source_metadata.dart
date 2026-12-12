import 'dart:ffi' as ffi;
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:ffi/ffi.dart';
import 'package:image/image.dart' as image;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:pdfium_dart/pdfium_dart.dart' as pdfium;
import 'package:pdfrx/pdfrx.dart';

import '../models/book_recognition.dart';
import '../plugins/document_recognition/fast_ocr_plugin.dart';
import 'epub_document_service.dart';
import 'pdf_catalog_service.dart';
import 'pdf_native_document.dart';

class BookSourceMetadataPreview {
  BookSourceMetadataPreview(this.book, this.coverFile, this.coverDirectory);

  final BookRecord book;
  final File? coverFile;
  final Directory? coverDirectory;

  Future<void> dispose() async {
    try {
      await coverFile?.delete();
    } on FileSystemException {
      // Preview files are temporary.
    }
    try {
      await coverDirectory?.delete();
    } on FileSystemException {
      // The platform can remove abandoned preview directories.
    }
  }

  static Future<BookSourceMetadataPreview> read(
    String path,
    BookRecord fallback,
  ) async {
    var book = fallback;
    BookFileCover? cover;
    try {
      if (fallback.source == 'local_epub') {
        final metadata = await Isolate.run(
          () => const EpubDocumentService().readMetadata(path),
        );
        book = fallback.copyWith(
          title: metadata.title.isEmpty ? fallback.title : metadata.title,
          authors: metadata.authors,
          publisher: metadata.publisher,
          edition: metadata.edition,
          publishedDate: metadata.publishedDate,
        );
        final asset = metadata.cover;
        if (asset != null) {
          cover = await Isolate.run(
            () => validateEmbeddedBookCover(asset.bytes, asset.mimeType),
          );
        }
      } else if (fallback.source == 'local_pdf' &&
          await File(path).length() <= PdfCatalogService.maxPdfBytes) {
        await pdfrxFlutterInitialize();
        final document = await PdfDocument.openFile(path);
        try {
          var fields = const <String, String>{};
          try {
            fields = await readNativePdfDocument(document, _readPdfMetadata);
          } on Object {
            // Extracted page text is still available without native metadata.
          }
          final frontMatter = StringBuffer();
          if (document.permissions?.allowsCopying != false) {
            for (final page in document.pages.take(3)) {
              try {
                frontMatter.writeln((await page.loadText())?.fullText ?? '');
              } on Object {
                // An unreadable preliminary page does not hide the PDF info.
              }
            }
          }
          final frontText = frontMatter.toString();
          final title = fields['Title']?.isNotEmpty == true
              ? fields['Title']!
              : _explicitField(frontText, '书名|作品名称');
          final author = fields['Author']?.isNotEmpty == true
              ? fields['Author']!
              : _explicitField(frontText, '作者|著者');
          book = fallback.copyWith(
            title: title.isEmpty ? fallback.title : title,
            authors: author.isEmpty ? [] : [author],
            publisher: fields['Publisher']?.isNotEmpty == true
                ? fields['Publisher']
                : _explicitField(frontText, '出版者|出版社|出版单位'),
            edition: _explicitEdition(frontText),
            publishedDate: _explicitPublicationYear(frontText),
          );
          cover = await _pdfCover(document);
        } finally {
          await document.dispose();
        }
      }
    } on Object {
      // A damaged or missing cover does not invalidate the book metadata.
    }
    if (cover == null) return BookSourceMetadataPreview(book, null, null);
    Directory? directory;
    File? file;
    try {
      directory = await (await getTemporaryDirectory()).createTemp(
        'book-metadata-',
      );
      file = File(p.join(directory.path, 'cover.${cover.extension}'));
      await file.writeAsBytes(cover.bytes);
      if (book.source == 'local_epub' && book.edition.isEmpty) {
        book = book.copyWith(
          edition: _explicitEdition(await _readCoverText(file)),
        );
      }
      return BookSourceMetadataPreview(
        book.copyWith(coverPath: file.path, coverType: 'uploaded'),
        file,
        directory,
      );
    } on Object {
      await BookSourceMetadataPreview(book, file, directory).dispose();
      return BookSourceMetadataPreview(book, null, null);
    }
  }
}

typedef BookFileCover = ({Uint8List bytes, String extension});

/// Reads the original file locally. Metadata and OCR are unnecessary for a
/// thumbnail. Callers may validate a PDF without encoding a throwaway image.
Future<BookFileCover?> readBookFileCover(
  String path,
  String format, {
  int maxEdge = 1080,
  bool validateOnly = false,
}) async {
  if (format == 'epub') {
    return Isolate.run(() async {
      final metadata = await const EpubDocumentService().readMetadata(path);
      final cover = metadata.cover;
      return cover == null
          ? null
          : validateEmbeddedBookCover(cover.bytes, cover.mimeType);
    });
  }
  if (format != 'pdf' ||
      await File(path).length() > PdfCatalogService.maxPdfBytes) {
    return null;
  }
  await pdfrxFlutterInitialize();
  final document = await PdfDocument.openFile(
    path,
    useProgressiveLoading: true,
  );
  try {
    return await _pdfCover(
      document,
      maxEdge: maxEdge,
      validateOnly: validateOnly,
    );
  } finally {
    await document.dispose();
  }
}

Future<BookFileCover?> _pdfCover(
  PdfDocument document, {
  int maxEdge = 1080,
  bool validateOnly = false,
}) async {
  if (document.pages.isEmpty) throw const FormatException('PDF 没有首页');
  final save = !validateOnly && document.permissions?.allowsCopying != false;
  final page = document.pages.first;
  final scale = (save ? maxEdge : 256) / math.max(page.width, page.height);
  final raster = await page.render(
    fullWidth: math.max(1.0, page.width * scale),
    fullHeight: math.max(1.0, page.height * scale),
    backgroundColor: 0xffffffff,
  );
  if (raster == null) throw const FormatException('PDF 首页无法渲染');
  try {
    if (!save) return null;
    final bitmap = await raster.createImage();
    try {
      final png = await bitmap.toByteData(format: ui.ImageByteFormat.png);
      if (png == null) return null;
      return (
        bytes: png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes),
        extension: 'png',
      );
    } finally {
      bitmap.dispose();
    }
  } on Exception {
    // The first page rendered successfully. A preview is optional.
    return null;
  } finally {
    raster.dispose();
  }
}

BookFileCover? validateEmbeddedBookCover(List<int> asset, String mimeType) {
  final bytes = asset is Uint8List ? asset : Uint8List.fromList(asset);
  final (decoder, extension) = switch (mimeType) {
    'image/jpeg' => (image.JpegDecoder(), 'jpg'),
    'image/png' => (image.PngDecoder(), 'png'),
    'image/webp' => (image.WebPDecoder(), 'webp'),
    _ => (null, ''),
  };
  try {
    final info = decoder?.startDecode(bytes);
    if (info == null ||
        info.width <= 0 ||
        info.height <= 0 ||
        info.width * info.height > 16 * 1024 * 1024) {
      return null;
    }
    return (bytes: bytes, extension: extension);
  } on Object {
    return null;
  }
}

Future<String> _readCoverText(File cover) async {
  try {
    return (await NativeFastOcrPlugin().recognize(cover.path)).fullText;
  } on Object {
    return '';
  }
}

String _explicitEdition(String text) {
  final value = RegExp(
    r'(?:版\s*本|版\s*次|\bedition)[ \t：:]*([vV]?[ \t]*\d+(?:[.．][ \t]*\d+)+|第[ \t]*[一二三四五六七八九十0-9]+[ \t]*版)',
    caseSensitive: false,
  ).firstMatch(text)?.group(1);
  return value?.replaceAll(RegExp(r'[ \t]'), '').replaceAll('．', '.') ?? '';
}

String _explicitField(String text, String labels) =>
    RegExp(
      '^\\s*(?:$labels)\\s*[：:]\\s*([^\\r\\n]{2,100})',
      multiLine: true,
    ).firstMatch(text)?.group(1)?.trim() ??
    '';

String _explicitPublicationYear(String text) =>
    RegExp(
      r'(?:出版日期|出版年份|出版时间)[ \t：:]+((?:19|20)\d{2})',
    ).firstMatch(text)?.group(1) ??
    '';

Map<String, String> _readPdfMetadata(int address) {
  final engine = pdfium.getPdfium(modulePath: Pdfrx.pdfiumModulePath);
  final document = pdfium.FPDF_DOCUMENT.fromAddress(address);
  return {
    for (final field in const ['Title', 'Author', 'Publisher'])
      field: using((arena) {
        final tag = field.toNativeUtf8(allocator: arena).cast<ffi.Char>();
        final count = engine.FPDF_GetMetaText(document, tag, ffi.nullptr, 0);
        if (count <= 2 || count > 4096) return '';
        final buffer = arena<ffi.Uint16>((count + 1) ~/ 2);
        final written = engine.FPDF_GetMetaText(
          document,
          tag,
          buffer.cast(),
          count,
        );
        final units = buffer.asTypedList(math.min(written, count) ~/ 2);
        return String.fromCharCodes(
          units.takeWhile((unit) => unit != 0),
        ).trim();
      }),
  };
}
