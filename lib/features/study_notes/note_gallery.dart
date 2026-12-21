import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:pi_resources/note_templates.dart';
import '../../widgets/home_composer_menu.dart';

class NoteGallery extends StatefulWidget {
  const NoteGallery({super.key, required this.host, required this.onChoose, this.current});
  final ComposerMenuHost host;
  final NoteTemplate? current;
  final ValueChanged<NoteTemplate?> onChoose;
  @override
  State<NoteGallery> createState() => _NoteGalleryState();
}

class _NoteGalleryState extends State<NoteGallery> {
  final _scroll = ScrollController();
  double? _lastStride;
  int _resize = 0;
  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _track(double stride) {
    final previous = _lastStride;
    _lastStride = stride;
    if (stride == previous) return;
    final index = previous != null && _scroll.hasClients
        ? _scroll.offset / previous
        : (widget.current?.index ?? 0).toDouble();
    final generation = ++_resize;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || generation != _resize || !_scroll.hasClients) return;
      _scroll.jumpTo((index * stride).clamp(0, _scroll.position.maxScrollExtent));
    });
  }

  @override
  Widget build(BuildContext context) => ComposerMenuPanel(
    title: '图文笔记模板',
    host: widget.host,
    groups: const [],
    content: LayoutBuilder(
      builder: (context, bounds) {
        const gap = 10.0;
        final small = widget.host.compact;
        final inset = small ? 12.0 : 16.0;
        final font = small ? 14.0 : 16.0;
        final caption = MediaQuery.textScalerOf(context).scale(font) * 1.45 + 12;
        final height = math.max(1.0, bounds.maxHeight - caption - 11);
        final width = math.min(height / 1.74, math.max(46.0, bounds.maxWidth - 2 * inset));
        _track(width + gap);
        return ListView.separated(
          key: const ValueKey('note-templates'),
          primary: false,
          controller: _scroll,
          scrollDirection: Axis.horizontal,
          padding: EdgeInsets.fromLTRB(inset, 9, inset, 2),
          itemCount: NoteTemplate.values.length,
          separatorBuilder: (_, _) => const SizedBox(width: gap),
          itemBuilder: (context, i) {
            final t = NoteTemplate.values[i];
            final selected = t == widget.current;
            return Semantics(
              button: true,
              selected: selected,
              label: selected ? '${t.label}，再次点按取消模板' : '${t.label}，${t.title}',
              child: InkWell(
                key: ValueKey('template-${t.name}'),
                onTap: () => widget.onChoose(selected ? null : t),
                borderRadius: BorderRadius.circular(9),
                child: ExcludeSemantics(
                  child: SizedBox(
                    width: width,
                    child: Column(
                      children: [
                        Expanded(
                          child: Container(
                            clipBehavior: Clip.antiAlias,
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(9),
                            ),
                            foregroundDecoration: BoxDecoration(
                              border: Border.all(
                                width: selected ? 1.7 : .75,
                                color: selected
                                    ? const Color(0xffb57425)
                                    : const Color(0xffd6dae0),
                              ),
                              borderRadius: BorderRadius.circular(9),
                            ),
                            child: Image.asset(
                              t.previewAsset,
                              width: width,
                              fit: BoxFit.cover,
                              alignment: Alignment.topCenter,
                              filterQuality: FilterQuality.medium,
                              errorBuilder: (_, _, _) => Center(
                                child: Padding(
                                  padding: const EdgeInsets.all(8),
                                  child: Text(
                                    t.title,
                                    textAlign: TextAlign.center,
                                    style: const TextStyle(
                                      color: Color(0xff222222),
                                      fontFamily: 'MaShanZheng',
                                      fontSize: 20,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                        SizedBox(
                          height: math.min(caption, math.max(0, bounds.maxHeight - 11)),
                          child: Center(
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                t.label,
                                style: TextStyle(
                                  fontSize: font,
                                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        );
      },
    ),
  );
}
