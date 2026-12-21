import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart' show CustomSemanticsAction;
import 'package:flutter_math_fork/flutter_math.dart';
import 'package:flutter_quill/flutter_quill.dart' as quill;
import 'package:flutter_quill/quill_delta.dart';
import 'package:pi_resources/note_templates.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../capabilities/data/capability_cloud_sync.dart';
import '../capabilities/presentation/official_tool_scope.dart';
import '../../models/note_editor_document.dart';
import '../../pages/drawing_board_page.dart';
import '../../services/database_service.dart';
import '../../widgets/companion_annotation_sheet.dart' show guardPrivateAnnotationContent;
import '../../widgets/note_editor_bar.dart';
import '../../widgets/note_editor_host.dart';
import '../../widgets/note_editor_media_layout.dart';
import 'package:pi_resources/note_canvas.dart';
import 'paper_icon.dart';

const _accent = Color(0xff096af0);
const _stickers = noteStickers;
const _tones = ['yellow', 'green', 'blue', 'violet', 'orange', 'red'];
const _options = {
  NoteEditorInsertAction.sticky,
  NoteEditorInsertAction.sticker,
  NoteEditorInsertAction.formula,
  NoteEditorInsertAction.divider,
  NoteEditorInsertAction.textbox,
  NoteEditorInsertAction.focus,
};

Future<Map<String, dynamic>?> editNoteElement(
  BuildContext context,
  NoteEditorInsertAction kind,
  Map data,
) {
  final revision = CapabilityCloudSync.instance.emailSessionRevision.value;
  return showModalBottomSheet<Map<String, dynamic>>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.white,
    useSafeArea: true,
    builder: (_) => guardPrivateAnnotationContent(
      revision,
      _ElementSheet(kind: kind, data: Map<String, dynamic>.from(data)),
    ),
  );
}

class NoteElementBuilder extends quill.EmbedBuilder {
  const NoteElementBuilder(this.host);
  final NoteEditorBlockHost host;
  @override
  String get key => noteElementKey;
  @override
  Widget build(BuildContext context, quill.EmbedContext embedContext) {
    final node = embedContext.node;
    final raw = node.value.data;
    final data = raw is String ? jsonDecode(raw) : raw;
    if (data is! Map) return const Text('[内容块]');
    final kind = _options.where((kind) => kind.name == data['kind']).firstOrNull;
    if (kind == null || embedContext.inline) return Text(data['text']?.toString() ?? '[内容块]');
    final controller = embedContext.controller;
    int? offset() {
      if (controller.readOnly ||
          node.parent == null ||
          !identical(controller.queryNode(node.documentOffset), node)) {
        return null;
      }
      return node.documentOffset;
    }

    Future<void> edit() async {
      host.onLeaveInput?.call();
      final revision = CapabilityCloudSync.instance.emailSessionRevision.value;
      final updated = await editNoteElement(context, kind, data);
      if (updated == null ||
          !context.mounted ||
          revision != CapabilityCloudSync.instance.emailSessionRevision.value) {
        return;
      }
      final pos = offset();
      if (pos == null) return;
      final change = Delta()..retain(pos);
      if (updated.isNotEmpty) change.insert(noteElementOp(updated)['insert']);
      change.delete(1);
      final old = controller.ignoreFocusOnTextChange;
      controller.ignoreFocusOnTextChange = true;
      try {
        controller.compose(change, controller.selection, quill.ChangeSource.local);
      } finally {
        controller.ignoreFocusOnTextChange = old;
      }
    }

    final placement = switch (data['mediaAlignment']) {
      'left' => Alignment.centerLeft,
      'right' => Alignment.centerRight,
      _ => Alignment.center,
    };
    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: noteEditorGutter(context),
        vertical: (data['gap'] as num?)?.toDouble().clamp(0, 40) ?? 6,
      ),
      child: NoteEditorEmbeddedTapRegion(
        isolateFocus: true,
        child: LayoutBuilder(
          builder: (context, box) {
            final width =
                math.min(
                  box.maxWidth,
                  kind == NoteEditorInsertAction.sticker
                      ? 118.0
                      : kind == NoteEditorInsertAction.sticky
                      ? 352.0
                      : box.maxWidth,
                ) *
                ((data['width'] as num?)?.toDouble() ?? 1).clamp(.35, 1.0);
            Widget artwork() => SizedBox(
              key: host.measure?.call('element/${node.documentOffset}'),
              width: width,
              child: NoteElementView(data: data, kind: kind),
            );
            if (host.readOnly) return Align(alignment: placement, child: artwork());
            final drag = NoteMediaDrag(offset, Size(width, 0));
            return Align(
              alignment: placement,
              child: Semantics(
                button: true,
                label: kind.label,
                onTapHint: '编辑${kind.label}',
                customSemanticsActions: host.onStepMedia == null
                    ? null
                    : {
                        for (final down in [true, false])
                          CustomSemanticsAction(label: down ? '下移' : '上移'): () {
                            final p = offset();
                            if (p != null) host.onStepMedia?.call(p, down);
                          },
                      },
                child: LongPressDraggable<NoteMediaDrag>(
                  data: drag,
                  maxSimultaneousDrags: 1,
                  dragAnchorStrategy: drag.anchor,
                  onDragStarted: host.onLeaveInput,
                  feedback: Material(
                    color: Colors.transparent,
                    child: Opacity(opacity: .8, child: artwork()),
                  ),
                  childWhenDragging: Opacity(opacity: .2, child: artwork()),
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: edit,
                    child: artwork(),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class NoteElementView extends StatelessWidget {
  const NoteElementView({super.key, required this.data, required this.kind});
  final Map data;
  final NoteEditorInsertAction kind;
  @override
  Widget build(BuildContext context) {
    final text = data['text']?.toString() ?? '';
    final tone = data['tone'] ?? 'yellow';
    final bg = Color(noteHighlights[tone] ?? noteHighlights['yellow']!);
    final fg = Color(notePalette[tone == 'yellow' ? 'ochre' : tone] ?? notePalette['ink']!);
    final style = TextStyle(color: fg, fontSize: 17, height: 1.55, fontFamily: 'LXGWWenKai');
    switch (kind) {
      case NoteEditorInsertAction.sticker:
        final index = _stickers.indexOf(text);
        return Transform.rotate(
          angle: -.04,
          child: Container(
            decoration: BoxDecoration(
              color: bg,
              border: Border.all(color: fg, width: 1.2),
              borderRadius: BorderRadius.circular(28),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    const [
                      Icons.star_border_rounded,
                      Icons.error_outline,
                      Icons.schedule,
                      Icons.done,
                      Icons.help_outline,
                      Icons.push_pin_outlined,
                      Icons.replay,
                      Icons.lightbulb_outline,
                    ][index < 0 ? 0 : index],
                    color: fg,
                    size: 18,
                  ),
                  const SizedBox(width: 5),
                  Text(text, style: style.copyWith(fontWeight: FontWeight.w600)),
                ],
              ),
            ),
          ),
        );
      case NoteEditorInsertAction.divider:
        return SizedBox(
          height: 26,
          child: CustomPaint(
            painter: _DividerLine(fg, data['pattern']?.toString() ?? 'solid'),
          ),
        );
      case NoteEditorInsertAction.formula:
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Math.tex(
              text,
              textStyle: TextStyle(fontSize: 22, color: fg),
              onErrorFallback: (_) => Text(text, style: style),
            ),
          ),
        );
      case NoteEditorInsertAction.sticky:
        return LayoutBuilder(
          builder: (_, bounds) => Stack(
            children: [
              Container(
                width: bounds.maxWidth,
                constraints: BoxConstraints(minHeight: bounds.maxWidth * .62),
                padding: const EdgeInsets.all(14),
                decoration: _paper(bg),
                child: Text(text, style: style.copyWith(color: const Color(0xff292826))),
              ),
              if (data['ink'] is Map)
                Positioned.fill(child: _StickyInk(document: data['ink'] as Map)),
            ],
          ),
        );
      case NoteEditorInsertAction.focus:
      case NoteEditorInsertAction.textbox:
        final focus = kind == NoteEditorInsertAction.focus;
        return Container(
          padding: const EdgeInsets.all(13),
          decoration: BoxDecoration(
            color: focus ? bg.withValues(alpha: .64) : Colors.transparent,
            border: focus
                ? Border(left: BorderSide(color: fg, width: 3))
                : Border.all(color: fg.withValues(alpha: .52)),
            borderRadius: focus ? null : BorderRadius.circular(8),
          ),
          child: Text(
            text,
            style: style.copyWith(fontWeight: focus ? FontWeight.w600 : FontWeight.w400),
          ),
        );
      default:
        return Text(text);
    }
  }
}

BoxDecoration _paper(Color bg) => BoxDecoration(
  color: bg.withValues(alpha: .74),
  borderRadius: const BorderRadius.only(bottomRight: Radius.circular(18)),
  boxShadow: const [BoxShadow(color: Color(0x0f504a23), offset: Offset(1, 3), blurRadius: 5)],
);

class _StickyInk extends StatefulWidget {
  const _StickyInk({required this.document});
  final Map document;
  @override
  State<_StickyInk> createState() => _StickyInkState();
}

class _StickyInkState extends State<_StickyInk> {
  late DrawingAnnotationLayer _layer = _create();
  DrawingAnnotationLayer _create() => DrawingAnnotationLayer(
    size: const Size(540, 335),
    document: Map<String, Object?>.from(widget.document),
  );
  @override
  void didUpdateWidget(_StickyInk oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(widget.document, oldWidget.document) &&
        jsonEncode(widget.document) != jsonEncode(oldWidget.document)) {
      _layer.dispose();
      _layer = _create();
    }
  }

  @override
  void dispose() {
    _layer.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ExcludeFocus(
    child: DrawingBoardPage.annotation(
      key: ObjectKey(_layer),
      layer: _layer,
      paperCoordinates: true,
    ),
  );
}

class _DividerLine extends CustomPainter {
  const _DividerLine(this.color, this.pattern);
  final Color color;
  final String pattern;
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color.withValues(alpha: .63)
      ..strokeWidth = 1.4
      ..strokeCap = StrokeCap.round;
    final w = size.width;
    final dash = pattern == 'solid'
        ? w
        : pattern == 'dotted'
        ? 0.2
        : 8.0;
    for (double x = 0; x < w; x += dash + 5) {
      canvas.drawLine(Offset(x, 13), Offset(math.min(w, x + dash), 13), paint);
    }
  }

  @override
  bool shouldRepaint(_DividerLine old) => color != old.color || pattern != old.pattern;
}

class _ElementSheet extends StatefulWidget {
  const _ElementSheet({required this.kind, required this.data});
  final NoteEditorInsertAction kind;
  final Map<String, dynamic> data;
  @override
  State<_ElementSheet> createState() => _ElementSheetState();
}

class _ElementSheetState extends State<_ElementSheet> {
  late final _text = TextEditingController(text: widget.data['text'] as String?);
  late final _layer = DrawingAnnotationLayer(
    size: const Size(540, 335),
    document: widget.data['ink'] as Map<String, Object?>?,
  );
  final _tools = DrawingAnnotationTools();
  late String _tone =
      widget.data['tone'] as String? ?? (_sticky || _sticker ? 'yellow' : 'blue');
  late String _pattern = widget.data['pattern'] as String? ?? 'solid';
  late String _align = widget.data['mediaAlignment'] as String? ?? 'center';
  late double _width = (widget.data['width'] as num?)?.toDouble() ?? 1;
  late double _gap = (widget.data['gap'] as num?)?.toDouble() ?? 6;
  bool _drawing = false, _saving = false;
  String? _error;
  List<String> _favorites = [];
  String? _key;
  bool get _sticky => widget.kind == NoteEditorInsertAction.sticky;
  bool get _sticker => widget.kind == NoteEditorInsertAction.sticker;
  bool get _divider => widget.kind == NoteEditorInsertAction.divider;
  bool get _formula => widget.kind == NoteEditorInsertAction.formula;
  bool get _editing => widget.data.containsKey('text');

  @override
  void initState() {
    super.initState();
    if (_sticker) _readFavorites();
  }

  @override
  void dispose() {
    _tools.dispose();
    _layer.dispose();
    _text.dispose();
    super.dispose();
  }

  Future<void> _readFavorites() async {
    final scope = await DatabaseService.currentPrivateNoteScope();
    if (scope == null) return;
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    _key = 'note.stickers.$scope';
    setState(
      () => _favorites = (prefs.getStringList(_key!) ?? []).where(_stickers.contains).toList(),
    );
  }

  Future<void> _favorite(String text) async {
    final key = _key;
    if (key == null) return;
    setState(() {
      if (!_favorites.remove(text)) _favorites.insert(0, text);
    });
    await (await SharedPreferences.getInstance()).setStringList(key, _favorites);
  }

  Map<String, dynamic> _value() => {
    ...widget.data,
    'kind': widget.kind.name,
    'text': _text.text,
    'tone': _tone,
    'width': _width,
    'gap': _gap,
    'mediaAlignment': _align,
    if (_divider) 'pattern': _pattern,
  };

  Future<void> _submit() async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final value = _value();
      if (_sticky && _layer.changed) {
        if (_layer.empty) {
          value.remove('ink');
        } else {
          value['ink'] = await _layer.encode();
        }
      }
      if (!mounted) return;
      if (!_divider && _text.text.trim().isEmpty && value['ink'] == null) {
        setState(
          () => _error = _sticker
              ? '请选择一张贴纸'
              : _sticky
              ? '写点文字或画一笔再完成'
              : '请输入${widget.kind.label}内容',
        );
        return;
      }
      Navigator.pop(context, value);
    } catch (_) {
      if (mounted) setState(() => _error = '暂时无法保存，请重试');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final pen = OfficialToolScope.allows(context, drawingBoardId);
    final drawing = pen && _drawing;
    final color = Color(noteHighlights[_tone]!);
    final input = TextField(
      controller: _text,
      maxLines: _sticky ? 4 : null,
      maxLength: _sticky ? 400 : 2000,
      onChanged: (_) {
        if (_formula) setState(() {});
      },
      style: const TextStyle(
        fontSize: 17,
        height: 1.55,
        color: Color(0xff242524),
        fontFamily: 'LXGWWenKai',
      ),
      decoration: InputDecoration(
        border: InputBorder.none,
        contentPadding: const EdgeInsets.all(14),
        counterText: '',
        hintText: drawing || (_sticky && !_layer.empty)
            ? null
            : _formula
            ? '输入 LaTeX 公式'
            : _sticky
            ? '输入文字或切换到手写'
            : '输入内容',
      ),
    );
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        child: SingleChildScrollView(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 6, 16, 18),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        TextButton(
                          onPressed: () => Navigator.pop(context),
                          child: const Text('取消'),
                        ),
                        Expanded(
                          child: Center(
                            child: Text(
                              widget.kind.label,
                              style: const TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ),
                        TextButton(
                          onPressed: _saving ? null : _submit,
                          child: const Text('完成'),
                        ),
                      ],
                    ),
                    if (_error != null)
                      Text(_error!, style: const TextStyle(color: Color(0xffaa3333))),
                    if (_sticker)
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: [
                          for (final name in {..._favorites, ..._stickers})
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                ChoiceChip(
                                  label: Text(name),
                                  selected: _text.text == name,
                                  onSelected: (_) => setState(() => _text.text = name),
                                ),
                                IconButton(
                                  tooltip: _favorites.contains(name) ? '取消收藏$name' : '收藏$name',
                                  onPressed: _key == null ? null : () => _favorite(name),
                                  icon: Icon(
                                    _favorites.contains(name)
                                        ? Icons.favorite
                                        : Icons.favorite_outline,
                                    color: _accent,
                                    size: 19,
                                  ),
                                ),
                              ],
                            ),
                        ],
                      )
                    else if (_divider) ...[
                      NoteElementView(kind: widget.kind, data: _value()),
                      Wrap(
                        spacing: 12,
                        children: [
                          for (final i in const [
                            ('solid', '实线'),
                            ('dashed', '虚线'),
                            ('dotted', '点线'),
                          ])
                            ChoiceChip(
                              label: Text(i.$2),
                              selected: _pattern == i.$1,
                              onSelected: (_) => setState(() => _pattern = i.$1),
                            ),
                        ],
                      ),
                    ] else if (_sticky) ...[
                      if (pen)
                        Row(
                          children: [
                            TextButton(
                              onPressed: () => setState(() => _drawing = false),
                              child: const Text('打字'),
                            ),
                            TextButton.icon(
                              icon: PaperIcon.pen.icon(size: 17),
                              label: const Text('手写'),
                              onPressed: () {
                                FocusScope.of(context).unfocus();
                                _tools.paperBrush.show();
                                setState(() => _drawing = true);
                              },
                            ),
                            const Spacer(),
                            if (drawing)
                              ListenableBuilder(
                                listenable: _tools,
                                builder: (_, _) => Row(
                                  children: [
                                    IconButton(
                                      tooltip: '撤销便签笔迹',
                                      onPressed: _tools.canUndo ? _tools.undo : null,
                                      icon: const Icon(Icons.undo),
                                    ),
                                    IconButton(
                                      tooltip: '重做便签笔迹',
                                      onPressed: _tools.canRedo ? _tools.redo : null,
                                      icon: const Icon(Icons.redo),
                                    ),
                                  ],
                                ),
                              ),
                          ],
                        ),
                      AspectRatio(
                        aspectRatio: 540 / 335,
                        child: DecoratedBox(
                          decoration: _paper(color),
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              IgnorePointer(ignoring: drawing, child: input),
                              DrawingBoardPage.annotation(
                                layer: _layer,
                                paperCoordinates: true,
                                annotationTools: drawing ? _tools : null,
                              ),
                              if (drawing) _tools.paperControls(),
                            ],
                          ),
                        ),
                      ),
                    ] else ...[
                      DecoratedBox(
                        decoration: BoxDecoration(
                          color: color.withValues(alpha: .42),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: input,
                      ),
                      if (_formula && _text.text.isNotEmpty)
                        NoteElementView(kind: widget.kind, data: _value()),
                    ],
                    const SizedBox(height: 12),
                    Wrap(
                      alignment: WrapAlignment.center,
                      children: [
                        for (final tone in _tones)
                          IconButton(
                            tooltip: const {
                              'yellow': '黄色',
                              'green': '绿色',
                              'blue': '蓝色',
                              'violet': '紫色',
                              'orange': '橙色',
                              'red': '红色',
                            }[tone],
                            onPressed: () => setState(() => _tone = tone),
                            icon: CircleAvatar(
                              radius: 14,
                              backgroundColor: Color(noteHighlights[tone]!),
                              child: _tone == tone
                                  ? const Icon(Icons.check, size: 17, color: Colors.black)
                                  : null,
                            ),
                          ),
                      ],
                    ),
                    Row(
                      children: [
                        for (final i in const [
                          ('left', '左对齐', Icons.format_align_left),
                          ('center', '居中', Icons.format_align_center),
                          ('right', '右对齐', Icons.format_align_right),
                        ])
                          IconButton(
                            tooltip: i.$2,
                            onPressed: () => setState(() => _align = i.$1),
                            icon: Icon(
                              i.$3,
                              size: 19,
                              color: _align == i.$1 ? _accent : Colors.black,
                            ),
                          ),
                        Expanded(
                          child: Semantics(
                            label: '宽度',
                            child: Slider(
                              activeColor: _accent,
                              min: .35,
                              max: 1,
                              value: _width,
                              onChanged: (v) => setState(() => _width = v),
                            ),
                          ),
                        ),
                        if (_editing)
                          IconButton(
                            tooltip: '删除${widget.kind.label}',
                            onPressed: () => Navigator.pop(context, <String, dynamic>{}),
                            icon: const Icon(Icons.delete_outline, color: Color(0xffba3636)),
                          ),
                      ],
                    ),
                    Row(
                      children: [
                        const Text('上下间距'),
                        Expanded(
                          child: Slider(
                            activeColor: _accent,
                            min: 0,
                            max: 40,
                            divisions: 40,
                            value: _gap,
                            label: '${_gap.round()}',
                            onChanged: (v) => setState(() => _gap = v),
                          ),
                        ),
                        Text('${_gap.round()}'),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
