import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

/// Logical glyph bounds, independent of window width and tap area.
enum Mark {
  back(15, 'M22.5 12H1.5M11 2.5 1.5 12 11 21.5'),
  search(
    15,
    'M16.1 16.1 22.7 22.7M18.4 9.85A8.55 8.55 0 1 1 1.3 9.85a8.55 8.55 0 1 1 17.1 0',
  ),
  plus(15, 'M12 1.5v21M1.5 12h21'),
  close(13, 'M2.5 2.5l19 19M21.5 2.5l-19 19'),
  more(14, 'M3 12h.01M12 12h.01M21 12h.01', 4.5),
  filter(
    14,
    'M1 6h4m6 0h12M1 18h11m6 0h5M11 6a3 3 0 1 1-6 0 3 3 0 0 1 6 0M18 18a3 3 0 1 1-6 0 3 3 0 0 1 6 0',
  ),
  right(13, 'M7.5 3 16.5 12 7.5 21'),
  down(11, 'M3 8 12 16 21 8', 2.6),
  expand(15, 'M13 1.5h9.5V11M11 22.5H1.5V13'),
  sort(18, 'M5.5 3v15.5M1.7 15l3.8 4 3.8-4M11 6h12M11 10h9M11 14h5', 1.55),
  sortDescending(22, 'M2 5h12M2 11h8M2 17h4M18 6v12m-4-4 4 4 4-4', 1.8),
  order(15, 'M6.5 2v20m-5-5 5 5 5-5M17.5 22V2m-5 5 5-5 5 5'),
  write(
    21,
    'M13.4 3H4.2A1.7 1.7 0 0 0 2.5 4.7V20c0 1 .7 1.7 1.7 1.7h15.1A1.7 1.7 0 0 0 21 20V11M10 14l.6-3L20 1.6c1.6-1.6 4 1 2.5 2.5l-9.4 9.4L10 14Zm8.6-11L21 5.4',
    1.45,
  ),
  notebook(
    16,
    'M4 3Q4 1.5 5.5 1.5h13Q20 1.5 20 3v18q0 1.5-1.5 1.5h-13Q4 22.5 4 21ZM6 2v20',
    1.8,
  ),
  book(
    14,
    'M12 6C9 3 5.5 3 1.7 4v16C5 19 9 19 12 21c3-2 7-2 10.3-1V4C18.5 3 15 3 12 6v15',
    1.55,
  ),
  image(
    16,
    'M3 2.5h18q1.5 0 1.5 1.5v16q0 1.5-1.5 1.5H3q-1.5 0-1.5-1.5V4q0-1.5 1.5-1.5ZM2 16l6-6 11.5 11M13 15l3.5-3.5 6 6M18 7a1 1 0 1 1-2 0 1 1 0 0 1 2 0',
    1.7,
  ),
  task(
    20,
    'M9 4H4.5Q3 4 3 5.5V21q0 1.5 1.5 1.5h15Q21 22.5 21 21V5.5Q21 4 19.5 4H15M8 3v3h8V3h-2a2 2 0 0 0-4 0ZM8 14l3 3 5-6',
    1.6,
  ),
  tag(19, 'M10 2 6 22M18 2 14 22M3 8h19M2 16h19', 1.4),
  link(
    19,
    'M10 13a4.7 4.7 0 0 0 6.7-.3l5-5a4.3 4.3 0 0 0-6-6l-3 3M14 11a4.7 4.7 0 0 0-6.7.3l-5 5a4.3 4.3 0 0 0 6 6l3-3',
    1.6,
  ),
  reset(14, 'M2 3v6h6M2.6 9A9.5 9.5 0 1 1 3 17', 1.6),
  pencil.asset('assets/icons/extension_market/detail/pencil.svg'),
  pauseCircle(
    22,
    'M22 12a10 10 0 1 1-20 0 10 10 0 1 1 20 0M9.5 8v8M14.5 8v8',
    1.55,
  ),
  playCircle(
    22,
    'M22 12a10 10 0 1 1-20 0 10 10 0 1 1 20 0M9.5 7.5l7 4.5-7 4.5Z',
    1.55,
  ),
  cancelSchedule(
    22,
    'M4.5 3.5h15q3 0 3 3v13q0 3-3 3h-15q-3 0-3-3v-13q0-3 3-3ZM7 1v5M17 1v5M2 9h20M9.5 13l5 5M9.5 18l5-5',
    1.55,
  ),
  share.asset('assets/icons/chat_note_editor/share-network.svg'),
  copy.asset('assets/icons/chat_note_editor/copy.svg'),
  trash.asset('assets/icons/chat_note_editor/trash.svg'),
  regenerate.asset('assets/icons/chat_note_editor/arrow-clockwise.svg'),
  file.asset('assets/icons/extension_market/detail/file.svg'),
  code.asset('assets/icons/extension_market/detail/code.svg'),
  note(
    22,
    'M4.5 3.5Q4.5 2 6 2H18Q19.5 2 19.5 3.5V19Q19.5 21 17.5 21H15L12 19.5L9 21H6.5Q4.5 21 4.5 19ZM8 6H16M8 9H13',
    1.6,
  ),
  check(12, 'M3 12l6 6L21 5', 2.5);

  const Mark(this.size, this.path, [this.stroke = 2]) : asset = null;
  const Mark.asset(this.asset) : size = 22, path = '', stroke = 0;
  final String? asset;
  final double size, stroke;
  final String path;
}

class LearningGlyph extends StatelessWidget {
  const LearningGlyph(this.mark, {super.key, this.size, this.color});
  final Mark mark;
  final double? size;
  final Color? color;
  @override
  Widget build(BuildContext context) {
    final tablet = MediaQuery.sizeOf(context).shortestSide >= 600;
    if (tablet && mark == Mark.back && size == null) {
      return SvgPicture.asset(
        'assets/icons/extension_market/detail/back.svg',
        width: 22,
        height: 22,
        excludeFromSemantics: true,
      );
    }
    final edge =
        size ??
        (tablet
            ? switch (mark) {
                Mark.search || Mark.expand || Mark.plus => 19.0,
                Mark.more || Mark.sort || Mark.notebook => 18.0,
                Mark.close || Mark.filter || Mark.book || Mark.image => 16.0,
                Mark.order || Mark.right => 17.0,
                Mark.write => 22.0,
                _ => mark.size,
              }
            : mark.size);
    final tint = ColorFilter.mode(
      color ?? IconTheme.of(context).color ?? const Color(0xff171717),
      BlendMode.srcIn,
    );
    if (mark.asset case final asset?) {
      return SvgPicture.asset(
        asset,
        width: edge,
        height: edge,
        excludeFromSemantics: true,
        colorFilter: tint,
      );
    }
    return SvgPicture.string(
      '<svg viewBox="0 0 24 24" xmlns="http://www.w3.org/2000/svg"><path fill="none" stroke="black" stroke-width="${mark.stroke}" stroke-linecap="round" stroke-linejoin="round" d="${mark.path}"/></svg>',
      width: edge,
      height: edge,
      excludeFromSemantics: true,
      colorFilter: tint,
    );
  }
}

class LearningBack extends StatelessWidget {
  const LearningBack({super.key, this.onPressed});
  final VoidCallback? onPressed;
  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: MaterialLocalizations.of(context).backButtonTooltip,
    onPressed: onPressed ?? () => Navigator.maybePop(context),
    icon: const LearningGlyph(Mark.back),
  );
}
