part of 'companion_pdf_reflow.dart';

typedef _PdfTextTag = ({int id, int heading});
typedef _PdfGlyphStyle = ({double size, bool bold, _PdfTextTag? tag});

final _pdfGlyphWhitespace = RegExp(r'[\s\u00a0\u3000]');

bool _isGlyphSpace(int code) {
  // Avoid a one-character string and a regex call for ordinary text.
  if (code > 0x3000) return code == 0xfeff;
  if (code > 0x20 && code < 0xa0) return false;
  return _pdfGlyphWhitespace.hasMatch(String.fromCharCode(code));
}

final _pdfBoldFontName = RegExp(
  r'(?:[-+_ ,]|^)(?:(?:Extra|Ultra|Semi|Demi)?Bold|Heavy|Black)(?:Italic|Oblique|[-_ ,]|$)',
  caseSensitive: false,
);

typedef _PdfTextLayer = ({PdfPageRawText raw, List<_PdfGlyphStyle?> styles});

// pdfrx_engine 0.4.7 interprets character rectangles relative to the page
// bounding box. Collect them while the text handle is open for font metadata.
// Its own loadStructuredText still owns whitespace, fragments and offsets.
_PdfTextLayer? _pageTextLayer(
  pdfium.PDFium engine,
  pdfium.FPDF_PAGE page,
  double height,
  Set<int> mappedObjects,
) {
  try {
    final text = engine.FPDFText_LoadPage(page);
    if (text == ffi.nullptr) return null;
    try {
      return _readPdfGlyphs(engine, page, text, height, mappedObjects);
    } finally {
      engine.FPDFText_ClosePage(text);
    }
  } on Object {
    // Fall back to the backend's text reader when metadata is unavailable.
    return null;
  }
}

List<_PdfGlyphStyle?>? _alignStyles(_PdfTextLayer layer, String formatted) {
  final source = layer.raw.fullText;
  if (formatted == source) return layer.styles;
  final aligned = List<_PdfGlyphStyle?>.filled(formatted.length, null);
  var offset = 0;
  for (var i = 0; i < source.length; i++) {
    if (_isGlyphSpace(source.codeUnitAt(i))) continue;
    while (offset < formatted.length &&
        _isGlyphSpace(formatted.codeUnitAt(offset))) {
      offset++;
    }
    if (offset >= formatted.length ||
        formatted.codeUnitAt(offset) != source.codeUnitAt(i)) {
      return null;
    }
    aligned[offset++] = layer.styles[i];
  }
  return formatted.substring(offset).trim().isEmpty ? aligned : null;
}

_PdfTextLayer? _readPdfGlyphs(
  pdfium.PDFium engine,
  pdfium.FPDF_PAGE page,
  pdfium.FPDF_TEXTPAGE text,
  double pageHeight,
  Set<int> mappedObjects,
) {
  final count = engine.FPDFText_CountChars(text);
  if (count < 0 || count > 20000 || pageHeight <= 0) return null;
  final tags = count == 0
      ? const <int, _PdfTextTag>{}
      : _readPdfTextTags(engine, page);
  final glyphs = List<_PdfGlyphStyle?>.filled(count, null);
  final stylesByObject = <int, _PdfGlyphStyle>{};
  return using((arena) {
    final bounds = arena<pdfium.FS_RECTF>();
    if (engine.FPDF_GetPageBoundingBox(page, bounds) == 0) return null;
    final dx = bounds.ref.left;
    final dy = bounds.ref.bottom;
    final left = arena<ffi.Double>();
    final right = arena<ffi.Double>();
    final top = arena<ffi.Double>();
    final bottom = arena<ffi.Double>();
    final raw = StringBuffer();
    final boxes = <PdfRect>[];
    const capacity = 512;
    final fontName = arena<ffi.Uint8>(capacity);
    final fontFlags = arena<ffi.Int>();
    var previousObject = 0;
    _PdfGlyphStyle? previousStyle;
    for (var i = 0; i < count; i++) {
      final code = engine.FPDFText_GetUnicode(text, i);
      // Let pdfrx handle any non-1:1 mapping between characters and UTF-16.
      if (code < 1 ||
          code > 0xffff ||
          engine.FPDFText_GetCharBox(text, i, left, right, bottom, top) == 0) {
        return null;
      }
      raw.writeCharCode(code);
      boxes.add(
        PdfRect(
          left.value - dx,
          top.value - dy,
          right.value - dx,
          bottom.value - dy,
        ),
      );
      if (_isGlyphSpace(code)) continue;
      final object = engine.FPDFText_GetTextObject(text, i);
      if (object == ffi.nullptr) continue;
      if (object.address == previousObject) {
        glyphs[i] = previousStyle;
        continue;
      }
      previousObject = object.address;
      previousStyle = stylesByObject.putIfAbsent(previousObject, () {
        final size = engine.FPDFText_GetFontSize(text, i);
        final weight = engine.FPDFText_GetFontWeight(text, i);
        // Some embedded CJK fonts report nonsensical weights (e.g. 2092 for regular SimSun).
        var bold = weight >= 600 && weight <= 1000;
        if (!bold) {
          final length = engine.FPDFText_GetFontInfo(
            text,
            i,
            fontName.cast(),
            capacity,
            fontFlags,
          );
          if (length > 1 && length <= capacity) {
            final name = utf8.decode(
              fontName.asTypedList(length - 1),
              allowMalformed: true,
            );
            bold =
                (fontFlags.value & (1 << 18)) != 0 ||
                _pdfBoldFontName.hasMatch(name);
          }
        }
        return (
          size: size.isFinite && size > 0 ? size / pageHeight : 0.0,
          bold: bold,
          tag: tags.isEmpty
              ? null
              : tags[engine.FPDFPageObj_GetMarkedContentID(object)],
        );
      });
      glyphs[i] = previousStyle;
    }
    mappedObjects.addAll(stylesByObject.keys);
    return (raw: PdfPageRawText(raw.toString(), boxes), styles: glyphs);
  });
}

Map<int, _PdfTextTag> _readPdfTextTags(
  pdfium.PDFium engine,
  pdfium.FPDF_PAGE page,
) {
  final tags = <int, _PdfTextTag>{};
  final tree = engine.FPDF_StructTree_GetForPage(page);
  if (tree == ffi.nullptr) return tags;
  try {
    return using((arena) {
      // P, H, and H1–H6 fit in three UTF-16 code units, including NUL.
      final type = arena<ffi.Uint16>(3);
      final visited = <int>{};
      final conflicting = <int>{};
      var paragraph = 0;

      void associate(int content, _PdfTextTag tag) {
        if (content < 0 || conflicting.contains(content)) return;
        final existing = tags[content];
        if (existing != null && existing != tag) {
          tags.remove(content);
          conflicting.add(content);
        } else {
          tags[content] = tag;
        }
      }

      void read(
        pdfium.FPDF_STRUCTELEMENT entry,
        _PdfTextTag? parent,
        int depth,
      ) {
        if (entry == ffi.nullptr ||
            depth > 32 ||
            visited.length >= 16384 ||
            !visited.add(entry.address)) {
          return;
        }
        final bytes = engine.FPDF_StructElement_GetType(entry, type.cast(), 6);
        final tag = switch ((bytes, type[0], type[1])) {
          (4, 0x50, _) => (id: ++paragraph, heading: 0), // P
          (4, 0x48, _) => (id: ++paragraph, heading: 1), // H
          (6, 0x48, >= 0x31 && <= 0x36) => (
            id: ++paragraph,
            heading: type[1] - 0x30,
          ),
          _ => parent,
        };
        if (tag != null) {
          associate(engine.FPDF_StructElement_GetMarkedContentID(entry), tag);
        }
        final children = engine.FPDF_StructElement_CountChildren(entry);
        for (var i = 0; i < children && i < 16384; i++) {
          final child = engine.FPDF_StructElement_GetChildAtIndex(entry, i);
          if (child != ffi.nullptr) {
            read(child, tag, depth + 1);
          } else if (tag != null) {
            associate(
              engine.FPDF_StructElement_GetChildMarkedContentID(entry, i),
              tag,
            );
          }
        }
      }

      final children = engine.FPDF_StructTree_CountChildren(tree);
      for (var i = 0; i < children && i < 16384; i++) {
        read(engine.FPDF_StructTree_GetChildAtIndex(tree, i), null, 0);
      }
      return tags;
    });
  } on Object {
    // Keep font metadata when a backend cannot inspect the structure tree.
    return const {};
  } finally {
    engine.FPDF_StructTree_Close(tree);
  }
}
