part of 'note_editor_bar.dart';

/// Replaces the four actions while Aa is open. Keeping the swatches in this
/// subtree also keeps them in the editor / active cell's TextFieldTapRegion.
class _NoteFormatPanel extends StatelessWidget {
  const _NoteFormatPanel(this.bar, {required this.wide});

  final NoteEditorBottomBar bar;
  final bool wide;
  double get _scale => wide ? 1.25 : 1.0;
  static const _selected = Color(0xFF24272C);
  static const _radius = Radius.circular(8);
  static const _round = BorderRadius.all(_radius);
  Widget get _gap => SizedBox(height: 4 * _scale);

  bool get _inCell => bar.cell != null;
  bool get _paletteOpen => bar.panel!.isPalette;

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final inset = wide ? notePageInset(context, size.width) : 16.0;
    final limit = wide
        ? (size.height * .57).clamp(96.0, 338.0)
        : (size.height * .48).clamp(96.0, 310.0);
    return Container(
      constraints: BoxConstraints(maxHeight: (limit - bar.keyboardHeight).clamp(0.0, limit)),
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
        boxShadow: [BoxShadow(color: Color(0x10000000), blurRadius: 16, offset: Offset(0, -4))],
      ),
      clipBehavior: Clip.antiAlias,
      child: Material(
        color: Colors.white,
        child: SingleChildScrollView(
          child: Padding(
            padding: EdgeInsets.fromLTRB(inset, 5 * _scale, inset, 10 * _scale),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _header(),
                if (bar.title)
                  _swatches(background: false)
                else ...[
                  if (!_inCell) _styles(),
                  if (!bar.sideText) ...[_gap, _tools()],
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _header() => Row(
    children: [
      const SizedBox(width: 8),
      Expanded(
        child: Text(
          '格式',
          style: TextStyle(
            fontSize: 18 * _scale,
            fontWeight: FontWeight.w500,
            color: noteEditorInk,
          ),
        ),
      ),
      IconButton(
        tooltip: '关闭格式',
        onPressed: () => bar.onPanel(NotePanel.format),
        padding: EdgeInsets.zero,
        alignment: Alignment.centerRight,
        constraints: BoxConstraints.tightFor(width: 48 * _scale, height: 48 * _scale),
        icon: CircleAvatar(
          radius: 14 * _scale,
          backgroundColor: const Color(0xFFF5F5F5),
          child: Icon(PhosphorIconsBold.x, size: 15 * _scale, color: const Color(0xFF626367)),
        ),
      ),
    ],
  );

  Widget _styles() => LayoutBuilder(
    builder: (context, bounds) => SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: ConstrainedBox(
        constraints: BoxConstraints(minWidth: bounds.maxWidth),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            for (final (key, label, text, size) in const [
              ('h1', '一级标题', '标题', 23.0),
              ('h2', '二级标题', '副标题', 19.0),
              ('h3', '三级标题', '小标题', 16.0),
              ('plain', '正文', '正文', 16.0),
              ('quote', '引用', '引用', 14.0),
            ])
              if (!bar.sideText || key != 'quote')
                _button(
                  label,
                  () => bar.onFormat(key),
                  selected: (bar.format ?? 'plain') == key,
                  fill: Colors.transparent,
                  child: Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: bounds.maxWidth < 310 ? 5 : 9 * _scale,
                    ),
                    child: Text(
                      text,
                      maxLines: 1,
                      style: TextStyle(
                        fontSize: size * _scale,
                        height: 1.2,
                        fontWeight: key.startsWith('h') ? FontWeight.w700 : FontWeight.w400,
                      ),
                    ),
                  ),
                ),
          ],
        ),
      ),
    ),
  );

  Widget _button(
    String label,
    VoidCallback onTap, {
    required Widget child,
    bool selected = false,
    BorderRadius radius = _round,
    Color fill = noteEditorMenuHighlight,
  }) {
    final ink = selected ? Colors.white : noteEditorInk;
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: Tooltip(
        message: label,
        excludeFromSemantics: true,
        child: InkWell(
          onTap: onTap,
          borderRadius: radius,
          child: Padding(
            padding: EdgeInsets.symmetric(vertical: 2 * _scale),
            child: Ink(
              decoration: BoxDecoration(color: selected ? _selected : fill, borderRadius: radius),
              child: ConstrainedBox(
                constraints: BoxConstraints(minWidth: 48 * _scale, minHeight: 44 * _scale),
                child: Center(
                  widthFactor: 1,
                  heightFactor: 1,
                  child: ExcludeSemantics(
                    child: IconTheme(
                      data: IconThemeData(color: ink, size: 23 * _scale),
                      child: DefaultTextStyle.merge(
                        style: TextStyle(color: ink),
                        child: child,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _group(List<Widget Function(BorderRadius)> buttons) => Expanded(
    flex: buttons.length,
    child: Row(
      children: [
        for (final (i, button) in buttons.indexed) ...[
          if (i > 0) const SizedBox(width: 1.5),
          Expanded(
            child: button(
              BorderRadius.horizontal(
                left: i == 0 ? _radius : Radius.zero,
                right: i == buttons.length - 1 ? _radius : Radius.zero,
              ),
            ),
          ),
        ],
      ],
    ),
  );

  Object? _value(String key) => _inCell ? bar.cell![key] : bar.attributes[key]?.value;

  Widget Function(BorderRadius) _inline(String label, IconData icon, quill.Attribute attr) {
    final value = _value(attr.key) ?? (attr.key == 'align' ? 'left' : null);
    return (radius) => _button(
      label,
      () => bar.onInline(attr),
      radius: radius,
      selected: value == attr.value,
      child: Icon(icon),
    );
  }

  Widget Function(BorderRadius) _list(String key, String label, IconData? icon) {
    final active = bar.format == key;
    return (radius) => _button(
      label,
      () => bar.onFormat(active ? 'plain' : key),
      radius: radius,
      selected: active,
      child: icon != null
          ? Icon(icon)
          : CustomPaint(
              size: const Size(25, 24) * _scale,
              painter: _ChecklistIcon(
                color: active ? Colors.white : noteEditorInk,
                background: active ? _selected : noteEditorMenuHighlight,
              ),
            ),
    );
  }

  Widget _tools() => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      if (!_inCell || !_paletteOpen)
        Row(
          children: [
            _group([
              _inline('粗体', PhosphorIconsBold.textB, quill.Attribute.bold),
              _inline('斜体', PhosphorIconsRegular.textItalic, quill.Attribute.italic),
              _inline('下划线', PhosphorIconsRegular.textUnderline, quill.Attribute.underline),
              _inline('删除线', PhosphorIconsRegular.textStrikethrough, quill.Attribute.strikeThrough),
              if (!_inCell) _inline('行内代码', PhosphorIconsRegular.code, quill.Attribute.inlineCode),
            ]),
          ],
        ),
      if (!_inCell) _gap,
      // Replace the covered row so it cannot steal taps or screen-reader focus.
      if (_paletteOpen)
        TapRegion(
          groupId: bar,
          onTapOutside: (_) => bar.onPanel(bar.panel!),
          child: Material(
            color: Colors.white,
            borderRadius: BorderRadius.circular(12),
            elevation: 4,
            shadowColor: const Color(0x44000000),
            child: _swatches(background: bar.panel == NotePanel.highlight),
          ),
        )
      else if (!_inCell)
        Row(
          children: [
            _group([
              _list('ul', '无序列表', PhosphorIconsRegular.listBullets),
              _list('check', '清单', null),
              _list('ol', '有序列表', PhosphorIconsRegular.listNumbers),
            ]),
            const SizedBox(width: 8),
            _group([
              (r) => _button(
                '增加缩进',
                () => bar.onIndent(true),
                radius: r,
                child: const Icon(Icons.format_indent_increase_rounded),
              ),
              (r) => _button(
                '减少缩进',
                () => bar.onIndent(false),
                radius: r,
                child: const Icon(Icons.format_indent_decrease_rounded),
              ),
            ]),
          ],
        ),
      _gap,
      Row(
        children: [
          _group([
            _inline('左对齐', PhosphorIconsRegular.textAlignLeft, quill.Attribute.leftAlignment),
            _inline('居中', PhosphorIconsRegular.textAlignCenter, quill.Attribute.centerAlignment),
            _inline('右对齐', PhosphorIconsRegular.textAlignRight, quill.Attribute.rightAlignment),
          ]),
          const SizedBox(width: 8),
          Expanded(
            flex: 2,
            child: TapRegion(
              groupId: bar,
              child: Row(
                children: [
                  Expanded(
                    child: _button(
                      '高亮颜色',
                      () => bar.onPanel(NotePanel.highlight),
                      child: _marker(),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _button(
                      '文字颜色',
                      () => bar.onPanel(NotePanel.textColor),
                      fill: Colors.transparent,
                      child: _inkRing(),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    ],
  );

  Color? _currentColor(bool background) {
    if (bar.title) return Color(bar.titleColor);
    final value = _value(background ? 'background' : 'color');
    if (value == null) return null;
    try {
      return Color(noteColor(value, background: background));
    } on FormatException {
      return null;
    }
  }

  Widget _inkRing() => Container(
    width: 40 * _scale,
    height: 40 * _scale,
    decoration: const BoxDecoration(
      shape: BoxShape.circle,
      gradient: SweepGradient(
        colors: [
          Color(0xFFFF152B),
          Color(0xFFED00FF),
          Color(0xFF1716FF),
          Color(0xFF00E7FF),
          Color(0xFF00F93C),
          Color(0xFFFFF000),
          Color(0xFFFF152B),
        ],
      ),
    ),
    padding: const EdgeInsets.all(2),
    child: DecoratedBox(
      decoration: BoxDecoration(
        color: _currentColor(false) ?? noteEditorInk,
        shape: BoxShape.circle,
        border: Border.all(color: Colors.white, width: 2),
      ),
    ),
  );

  Widget _marker() => SizedBox.square(
    dimension: 26 * _scale,
    child: Stack(
      children: [
        Positioned(
          right: 2 * _scale,
          bottom: 3 * _scale,
          width: 16 * _scale,
          height: 6 * _scale,
          child: ColoredBox(color: _currentColor(true) ?? const Color(0xFFFFDF13)),
        ),
        Icon(PhosphorIconsRegular.highlighter, size: 25 * _scale),
      ],
    ),
  );

  Widget _swatches({required bool background}) {
    final current = _currentColor(background);
    final prefix = background
        ? '高亮'
        : bar.title
        ? '标题'
        : '文字';
    final colors = background ? noteHighlights : notePalette;
    return SizedBox(
      height: 48 * _scale,
      child: Row(
        children: [
          for (final (key, name) in [
            ('', '清除颜色'),
            if (background) ('yellow', '黄') else ('ink', '黑'),
            ('green', '绿'),
            ('blue', '蓝'),
            ('violet', '紫'),
            ('red', '红'),
          ])
            Expanded(
              child: _swatch(
                key.isEmpty ? name : '$prefix$name',
                key.isEmpty ? null : Color(colors[key]!),
                current,
                background,
              ),
            ),
        ],
      ),
    );
  }

  Widget _swatch(String label, Color? color, Color? current, bool background) => Semantics(
    button: true,
    selected: current == color,
    child: Tooltip(
      message: label,
      child: InkWell(
        borderRadius: _round,
        onTap: () => bar.onColor(color, background),
        child: Center(
          child: color == null
              ? Icon(PhosphorIconsRegular.prohibit, color: noteEditorInk, size: 28 * _scale)
              : Container(
                  width: 32 * _scale,
                  height: 32 * _scale,
                  decoration: BoxDecoration(
                    color: color,
                    shape: BoxShape.circle,
                    border: Border.all(color: Colors.black12),
                  ),
                  child: current == color
                      ? Icon(
                          PhosphorIconsBold.check,
                          size: 18 * _scale,
                          color: background ? noteEditorInk : Colors.white,
                        )
                      : null,
                ),
        ),
      ),
    ),
  );
}
