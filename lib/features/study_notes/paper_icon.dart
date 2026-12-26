import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

// Vector paths from the approved phone/tablet note controls.
enum PaperIcon {
  pen(
    '<path d="M3.5 20.6 6 14l11-11a2 2 0 0 1 2.9 0L21 4.1a2 2 0 0 1 0 2.9L10 18l-6.5 2.6Z M6 14l4 4M15 5l4 4M3.5 20.6l2.2-2.2"/>',
  ),
  marker(
    '<path d="M6 13 16.7 2.3l5 5L11 18H7l-1-1Zm0 0 5 5M4.5 16l3 3-2 2H2v-2Z"/><path d="M9 21h12" stroke="#edb335" stroke-width="2.6"/>',
  ),
  eraser(
    '<path d="M20.5 20.8H8.9L2.7 14.6a1.8 1.8 0 0 1 0-2.5l10-10a1.7 1.7 0 0 1 2.4 0l6.2 6.2a1.7 1.7 0 0 1 0 2.4L11.2 20.8M6.5 8.3l8.8 8.6"/>',
  ),
  lasso(
    '<path d="M7.4 16Q1 14 2 9.6C2.4 5.7 7.6 3 13.5 3.1c5.4.1 8.6 3.1 8.4 6.7-.3 3.6-5.1 6.6-11 6.9" stroke-dasharray="2.7 3.1"/><path d="M10.4 16.9c-4.9-.6-2-5.3-.1-2.1 2.2 3.2 1 7.5-2.7 6.5"/>',
  ),
  shape('<path d="m12 2 5.3 8.5H6.7ZM3 14h7.4v7H3z"/><circle cx="17.6" cy="17.3" r="3.8"/>'),
  auto(
    '<circle cx="8.4" cy="15" r="6.1"/><path d="M8 9V6a2 2 0 0 1 2-2h5M20 10v4a2 2 0 0 1-2 2h-3.6M19 1.5V7m-2.75-2.75h5.5"/>',
  ),
  lines('<path d="m3 19 18-14"/>'),
  arrow('<path d="M3 19 20.5 5M12 4.6h9v9"/>'),
  elbow('<path d="M3 5h9v14h9m-3-3 3 3-3 3"/>'),
  wave('<path d="M2.5 17C4 8 8 5 11 11s7 7 10-4"/>'),
  rectangle('<path d="M3 4.5h18v15H3Z"/>'),
  oval('<path d="M21.5 12a9.5 8 0 1 1-19 0 9.5 8 0 1 1 19 0Z"/>'),
  triangle('<path d="M12 3 22 20H2Z"/>'),
  picture(
    '<path d="M3 4h18v16H3zM3 16l5.5-5.5 5.2 5.2 3-3L21 17M17 8.6a1.4 1.4 0 1 1-2.8 0 1.4 1.4 0 1 1 2.8 0"/>',
  ),
  video('<path d="M2 5.5h14v13H2zM16 10l6-3v10l-6-3"/>'),
  table('<path d="M3 4h18v16H3ZM3 9h18M3 14.5h18M9 9v11M15 9v11"/>'),
  visual('<path d="M3.5 3v17.5H21M8 16v-5.5m5 5.5V4m5 12V8.5"/>'),
  mic(
    '<path d="M8 5a4 4 0 0 1 8 0v6a4 4 0 0 1-8 0ZM5 10v1a7 7 0 0 0 14 0v-1m-7 8v4m-3 0h6"/>',
  ),
  file(
    '<path d="M4 5h6l2 2h8q1.5 0 1.5 1.5v10Q21.5 20 20 20H4q-1.5 0-1.5-1.5V6.5Q2.5 5 4 5Z"/>',
  );

  const PaperIcon(this._body);
  final String _body;

  Widget icon({double size = 22, Color color = const Color(0xff1b1c1f)}) => SvgPicture.string(
    '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round">$_body</svg>',
    width: size,
    height: size,
    theme: SvgTheme(currentColor: color),
    excludeFromSemantics: true,
  );
}
