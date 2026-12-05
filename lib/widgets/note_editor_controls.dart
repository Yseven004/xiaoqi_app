import 'dart:ui' show FlutterView;

import 'package:flutter/material.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';

import 'message_selection_action_card.dart';

enum NoteEditorInsert { visualization, video, audio, file }

enum NoteEditorMenu { move, exportMarkdown, duplicate, delete }

enum NoteEditorAxisAction { insertBefore, insertAfter, delete }

enum NoteEditorPanelKind { image, visualization, video, audio, file }

enum _NoteToolbarSymbol { table, insert }

ThemeData noteEditorInteractionTheme(ThemeData base) {
  final style = ButtonStyle(
    elevation: const WidgetStatePropertyAll(0),
    shadowColor: const WidgetStatePropertyAll(Colors.transparent),
    splashFactory: NoSplash.splashFactory,
    overlayColor: WidgetStateProperty.resolveWith(
      (states) =>
          states.contains(WidgetState.pressed) ? Colors.transparent : null,
    ),
  );
  return base.copyWith(
    splashFactory: NoSplash.splashFactory,
    splashColor: Colors.transparent,
    highlightColor: Colors.transparent,
    filledButtonTheme: FilledButtonThemeData(
      style: (base.filledButtonTheme.style ?? const ButtonStyle()).merge(style),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: (base.outlinedButtonTheme.style ?? const ButtonStyle()).merge(
        style,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: (base.textButtonTheme.style ?? const ButtonStyle()).merge(style),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: (base.iconButtonTheme.style ?? const ButtonStyle()).merge(style),
    ),
  );
}

class NoteEditorControls extends StatelessWidget {
  const NoteEditorControls({
    required this.onImage,
    required this.onTable,
    required this.onInsert,
    required this.onHistory,
    required this.onMenu,
    required this.onShare,
    super.key,
  });

  final VoidCallback onImage;
  final VoidCallback onTable;
  final ValueChanged<NoteEditorInsert> onInsert;
  final VoidCallback onHistory;
  final ValueChanged<NoteEditorMenu> onMenu;
  final VoidCallback onShare;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
        final wide = constraints.maxWidth >= 620 && scale <= 1.75;
        final showLabels = constraints.maxWidth >= 304 + 100 * scale;
        final showInsertLabel =
            showLabels || constraints.maxWidth >= 304 + 40 * scale;
        final insert = NoteEditorCapsule(
          width: wide ? constraints.maxWidth * .396 : null,
          weights: const [7, 4, 9],
          actions: [
            NoteEditorAction(
              icon: PhosphorIconsRegular.imageSquare,
              label: '图片',
              onPressed: onImage,
              showLabel: showLabels,
              wide: wide,
            ),
            NoteEditorAction._toolbarSymbol(
              _NoteToolbarSymbol.table,
              label: '插入表格',
              onPressed: onTable,
              showLabel: false,
              wide: wide,
            ),
            NoteEditorAction._toolbarSymbol(
              _NoteToolbarSymbol.insert,
              label: '插入',
              onShowMenu: (anchor) async {
                final value = await _showInsertMenu(anchor);
                if (anchor.mounted && value != null) onInsert(value);
              },
              showLabel: showInsertLabel,
              showCaret: true,
              wide: wide,
            ),
          ],
        );
        final note = NoteEditorCapsule(
          width: wide ? constraints.maxWidth * .326 : null,
          weights: const [27, 27, 46],
          actions: [
            NoteEditorAction(
              icon: PhosphorIconsRegular.clockCounterClockwise,
              label: '历史版本',
              onPressed: onHistory,
              showLabel: false,
              wide: wide,
            ),
            NoteEditorAction(
              icon: PhosphorIconsRegular.dotsThree,
              label: '更多操作',
              onShowMenu: (anchor) async {
                final value = await _showNoteMenu(anchor);
                if (anchor.mounted && value != null) onMenu(value);
              },
              showLabel: false,
              wide: wide,
            ),
            NoteEditorAction(
              icon: PhosphorIconsRegular.export,
              label: '分享',
              onPressed: onShare,
              showLabel: showLabels,
              wide: wide,
            ),
          ],
        );
        if (constraints.maxWidth < 300) {
          return Wrap(
            spacing: 8,
            runSpacing: 4,
            alignment: WrapAlignment.spaceBetween,
            children: [insert, note],
          );
        }
        return Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [insert, note],
        );
      },
    );
  }
}

class NoteEditorCapsule extends StatelessWidget {
  const NoteEditorCapsule({
    required this.actions,
    this.width,
    this.weights,
    super.key,
  });

  final List<NoteEditorAction> actions;
  final double? width;
  final List<int>? weights;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final inset = width == null ? 4.0 : 0.0;
    return SizedBox(
      width: width,
      child: Stack(
        children: [
          Positioned.fill(
            top: inset,
            bottom: inset,
            child: DecoratedBox(decoration: _capsuleDecoration(colors)),
          ),
          Material(
            type: MaterialType.transparency,
            shape: const StadiumBorder(),
            clipBehavior: Clip.antiAlias,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var index = 0; index < actions.length; index++) ...[
                  if (index > 0)
                    SizedBox(
                      width: 1,
                      height: width == null ? 18 : 24,
                      child: ColoredBox(color: colors.outlineVariant),
                    ),
                  if (width == null)
                    actions[index]
                  else
                    Expanded(flex: weights?[index] ?? 1, child: actions[index]),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class NoteEditorAction extends StatefulWidget {
  const NoteEditorAction({
    required this.label,
    this.icon,
    this.onPressed,
    this.onShowMenu,
    this.expanded,
    this.showLabel = true,
    this.showCaret = false,
    this.wide = false,
    super.key,
  }) : _symbol = null;

  const NoteEditorAction._toolbarSymbol(
    this._symbol, {
    required this.label,
    this.onPressed,
    this.onShowMenu,
    this.showLabel = true,
    this.showCaret = false,
    this.wide = false,
  }) : icon = null,
       expanded = null;

  final IconData? icon;
  final _NoteToolbarSymbol? _symbol;
  final String label;
  final VoidCallback? onPressed;
  final Future<void> Function(BuildContext anchor)? onShowMenu;
  final bool? expanded;
  final bool showLabel;
  final bool showCaret;
  final bool wide;

  @override
  State<NoteEditorAction> createState() => _NoteEditorActionState();
}

class _NoteEditorActionState extends State<NoteEditorAction> {
  bool _expanded = false;
  bool _pressed = false;

  Future<void> _showMenu() async {
    if (_expanded) return;
    setState(() => _expanded = true);
    try {
      await widget.onShowMenu!(context);
    } finally {
      if (mounted) setState(() => _expanded = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final tap = widget.onShowMenu != null ? _showMenu : widget.onPressed;
    final expanded =
        widget.expanded ?? (widget.onShowMenu != null ? _expanded : null);
    final color = tap == null
        ? colors.onSurface.withValues(alpha: .38)
        : _pressed
        ? colors.onSurface.withValues(alpha: .68)
        : colors.onSurface;
    final control = Semantics(
      button: true,
      enabled: tap != null,
      expanded: expanded,
      label: widget.showLabel ? null : widget.label,
      child: InkWell(
        onTap: tap,
        splashFactory: NoSplash.splashFactory,
        highlightColor: Colors.transparent,
        onHighlightChanged: (pressed) {
          if (_pressed != pressed) setState(() => _pressed = pressed);
        },
        child: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: widget.showLabel ? 10 : 8,
              vertical: 6,
            ),
            child: Center(
              widthFactor: 1,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (widget.icon case final icon?)
                    Icon(icon, size: widget.wide ? 23 : 18, color: color),
                  if (widget._symbol case final symbol?)
                    CustomPaint(
                      size: Size.square(widget.wide ? 23 : 18),
                      painter: _NoteToolbarSymbolPainter(symbol, color),
                    ),
                  if (widget.showLabel) ...[
                    if (widget.icon != null || widget._symbol != null)
                      const SizedBox(width: 5),
                    Flexible(
                      child: Text(
                        widget.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: color,
                          fontSize: widget.wide ? 16 : 14,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ],
                  if (widget.showCaret) ...[
                    SizedBox(width: widget.wide ? 6 : 4),
                    RotatedBox(
                      quarterTurns: expanded == true ? 2 : 0,
                      child: Icon(
                        PhosphorIconsBold.caretDown,
                        size: widget.wide ? 17 : 15,
                        color: color,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
    if (widget.showLabel) return control;
    return Tooltip(
      message: widget.label,
      excludeFromSemantics: true,
      child: control,
    );
  }
}

class _NoteToolbarSymbolPainter extends CustomPainter {
  const _NoteToolbarSymbolPainter(this.symbol, this.color);

  final _NoteToolbarSymbol symbol;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round
      ..strokeWidth = size.width * .077;
    final bounds = Rect.fromCenter(
      center: center,
      width: size.width * .86,
      height: size.height * (symbol == _NoteToolbarSymbol.table ? .86 : .76),
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(bounds, Radius.circular(size.width * .16)),
      paint,
    );
    if (symbol == _NoteToolbarSymbol.table) {
      canvas.drawLine(
        Offset(center.dx, bounds.top),
        Offset(center.dx, bounds.bottom),
        paint,
      );
      canvas.drawLine(
        Offset(bounds.left, center.dy),
        Offset(bounds.right, center.dy),
        paint,
      );
    } else {
      final dx = size.width * .12;
      final dy = size.height * .15;
      canvas.drawPath(
        Path()
          ..moveTo(center.dx - dx, center.dy - dy)
          ..lineTo(center.dx + dx + 1, center.dy)
          ..lineTo(center.dx - dx, center.dy + dy)
          ..close(),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _NoteToolbarSymbolPainter oldDelegate) =>
      oldDelegate.symbol != symbol || oldDelegate.color != color;
}

Future<NoteEditorInsert?> _showInsertMenu(BuildContext anchor) {
  return _showEditorMenu<NoteEditorInsert>(
    anchor,
    label: '插入',
    startAligned: true,
    widthFraction: .287,
    entries: [
      _MenuHeading('生成'),
      _MenuAction(
        NoteEditorInsert.visualization,
        '创建可视化',
        PhosphorIconsRegular.graph,
      ),
      _MenuHeading('媒体'),
      _MenuAction(NoteEditorInsert.video, '视频', PhosphorIconsRegular.video),
      _MenuAction(
        NoteEditorInsert.audio,
        '音频',
        PhosphorIconsRegular.headphones,
      ),
      _MenuAction(NoteEditorInsert.file, '文件', PhosphorIconsRegular.paperclip),
    ],
  );
}

Future<NoteEditorMenu?> _showNoteMenu(BuildContext anchor) {
  return _showEditorMenu<NoteEditorMenu>(
    anchor,
    label: '本篇笔记',
    widthFraction: .367,
    pointer: true,
    entries: [
      _MenuHeading('本篇笔记'),
      _MenuAction(NoteEditorMenu.move, '移动到笔记本', PhosphorIconsRegular.folder),
      _MenuAction(
        NoteEditorMenu.exportMarkdown,
        '导出 Markdown',
        PhosphorIconsRegular.fileArrowDown,
      ),
      _MenuAction(NoteEditorMenu.duplicate, '创建副本', PhosphorIconsRegular.copy),
      const PopupMenuDivider(height: 9),
      _MenuAction(NoteEditorMenu.delete, '删除笔记', PhosphorIconsRegular.trash),
    ],
  );
}

Future<NoteEditorAxisAction?> showNoteEditorTableMenu(
  BuildContext anchor, {
  required bool row,
  required bool canDelete,
}) {
  return _showEditorMenu<NoteEditorAxisAction>(
    anchor,
    label: row ? '行操作' : '列操作',
    startAligned: true,
    entries: [
      _MenuAction(
        NoteEditorAxisAction.insertBefore,
        row ? '在上方插入 1 行' : '在左侧插入 1 列',
        row ? PhosphorIconsRegular.arrowUp : PhosphorIconsRegular.plus,
      ),
      _MenuAction(
        NoteEditorAxisAction.insertAfter,
        row ? '在下方插入 1 行' : '在右侧插入 1 列',
        row ? PhosphorIconsRegular.arrowDown : PhosphorIconsRegular.plus,
      ),
      const PopupMenuDivider(height: 9),
      _MenuAction(
        NoteEditorAxisAction.delete,
        row ? '删除此行' : '删除此列',
        PhosphorIconsRegular.trash,
        danger: true,
        enabled: canDelete,
      ),
    ],
  );
}

class NoteEditorBlockFormatMenu extends StatelessWidget {
  const NoteEditorBlockFormatMenu({
    required this.label,
    required this.active,
    required this.controller,
    required this.onSelected,
    super.key,
  });

  final String label;
  final int active;
  final MenuController controller;
  final ValueChanged<int> onSelected;

  static const _styles = [
    (label: '正文', icon: PhosphorIconsRegular.textAlignLeft),
    (label: '标题 1', icon: PhosphorIconsRegular.textHOne),
    (label: '标题 2', icon: PhosphorIconsRegular.textHTwo),
    (label: '标题 3', icon: PhosphorIconsRegular.textHThree),
    (label: '无序列表', icon: PhosphorIconsRegular.listBullets),
    (label: '有序列表', icon: PhosphorIconsRegular.listNumbers),
    (label: '引用', icon: PhosphorIconsRegular.quotes),
  ];
  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final colors = Theme.of(context).colorScheme;
    final minimumWidth = media.textScaler.scale(15) > 18 ? 264.0 : 188.0;
    final width = (media.size.width * .34).clamp(minimumWidth, 312.0);
    final availableHeight =
        media.size.height - media.padding.vertical - media.viewInsets.vertical;
    // Leave room on at least one side of the 48dp trigger even with the IME open.
    final maximumHeight = ((availableHeight - 68) / 2).clamp(55.0, 364.0);
    return MenuAnchor(
      controller: controller,
      alignmentOffset: Offset(-width / 2, 2),
      style: MenuStyle(
        alignment: const AlignmentDirectional(0, 1),
        visualDensity: VisualDensity.standard,
        fixedSize: WidgetStatePropertyAll(Size.fromWidth(width)),
        maximumSize: WidgetStatePropertyAll(
          Size(double.infinity, maximumHeight),
        ),
        padding: const WidgetStatePropertyAll(
          EdgeInsets.symmetric(vertical: 4, horizontal: 4),
        ),
        backgroundColor: WidgetStatePropertyAll(colors.surface),
        surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
        shadowColor: WidgetStatePropertyAll(
          colors.shadow.withValues(alpha: .22),
        ),
        elevation: const WidgetStatePropertyAll(7),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(13),
            side: BorderSide(color: colors.outlineVariant),
          ),
        ),
      ),
      builder: (context, menu, _) => NoteEditorAction(
        label: label,
        showCaret: true,
        expanded: menu.isOpen,
        onPressed: menu.isOpen ? menu.close : menu.open,
      ),
      menuChildren: [
        for (var index = 0; index < _styles.length; index++)
          SizedBox(
            width: width - 8,
            child: TextFieldTapRegion(
              child: MenuItemButton(
                requestFocusOnHover: false,
                style: const ButtonStyle(
                  minimumSize: WidgetStatePropertyAll(Size(0, 48)),
                  padding: WidgetStatePropertyAll(
                    EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                  ),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                onPressed: () => onSelected(index),
                child: _MenuActionLabel(
                  _styles[index].label,
                  _styles[index].icon,
                  selected: index == active,
                  danger: false,
                  enabled: true,
                ),
              ),
            ),
          ),
      ],
    );
  }
}

Future<T?> _showEditorMenu<T>(
  BuildContext anchor, {
  required String label,
  required List<PopupMenuEntry<T>> entries,
  bool startAligned = false,
  double widthFraction = .32,
  bool pointer = false,
}) {
  final overlay =
      Navigator.of(anchor).overlay!.context.findRenderObject() as RenderBox;
  final colors = Theme.of(anchor).colorScheme;
  final minimumWidth = MediaQuery.textScalerOf(anchor).scale(15) > 18
      ? 264.0
      : 188.0;
  final width = (overlay.size.width * widthFraction).clamp(minimumWidth, 312.0);

  final target = anchor.findRenderObject();
  if (target is! RenderBox || !target.attached || !target.hasSize) {
    return Future.value(null);
  }
  final offset = target.localToGlobal(Offset.zero, ancestor: overlay);
  final x = startAligned
      ? offset.dx
      : offset.dx + target.size.width / 2 - width / 2;
  // A selection toolbar can detach when the popup takes focus.
  final initialPosition = RelativeRect.fromSize(
    Rect.fromLTWH(x, offset.dy + target.size.height + 2, width, 0),
    overlay.size,
  );
  final maxMenuX = overlay.size.width - width - 8;
  final menuX = maxMenuX > 8
      ? initialPosition.left.clamp(8.0, maxMenuX)
      : initialPosition.left;
  final border = BorderSide(color: colors.outlineVariant);
  return showMenu<T>(
    context: anchor,
    position: initialPosition,
    semanticLabel: label,
    items: entries,
    constraints: BoxConstraints(minWidth: width, maxWidth: width),
    shape: pointer
        ? _NoteMenuShape(border, initialPosition.left + width / 2 - menuX)
        : RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(13),
            side: border,
          ),
    color: colors.surface,
    elevation: 7,
    shadowColor: colors.shadow.withValues(alpha: .22),
    surfaceTintColor: Colors.transparent,
    menuPadding: const EdgeInsets.symmetric(vertical: 4, horizontal: 4),
  );
}

class _NoteMenuShape extends ShapeBorder {
  const _NoteMenuShape(this.side, this.pointerX);

  final BorderSide side;
  final double pointerX;

  @override
  EdgeInsetsGeometry get dimensions => EdgeInsets.all(side.width);

  @override
  Path getOuterPath(Rect rect, {TextDirection? textDirection}) {
    const corner = 13.0;
    const tip = 7.0;
    final l = rect.left;
    final r = rect.right;
    final t = rect.top;
    final b = rect.bottom;
    final x = (l + pointerX).clamp(l + corner + tip, r - corner - tip);
    return Path()
      ..moveTo(l + corner, t)
      ..lineTo(x - tip, t)
      ..lineTo(x, t - tip)
      ..lineTo(x + tip, t)
      ..lineTo(r - corner, t)
      ..quadraticBezierTo(r, t, r, t + corner)
      ..lineTo(r, b - corner)
      ..quadraticBezierTo(r, b, r - corner, b)
      ..lineTo(l + corner, b)
      ..quadraticBezierTo(l, b, l, b - corner)
      ..lineTo(l, t + corner)
      ..quadraticBezierTo(l, t, l + corner, t)
      ..close();
  }

  @override
  Path getInnerPath(Rect rect, {TextDirection? textDirection}) =>
      getOuterPath(rect.deflate(side.width), textDirection: textDirection);

  @override
  void paint(Canvas canvas, Rect rect, {TextDirection? textDirection}) {
    canvas.drawPath(
      getOuterPath(rect.deflate(side.width / 2), textDirection: textDirection),
      side.toPaint(),
    );
  }

  @override
  ShapeBorder scale(double t) => _NoteMenuShape(side.scale(t), pointerX);
}

class _MenuHeading<T> extends PopupMenuItem<T> {
  _MenuHeading(String label)
    : super(height: 32, enabled: false, child: _MenuHeadingLabel(label));
}

class _MenuHeadingLabel extends StatelessWidget {
  const _MenuHeadingLabel(this.label);

  final String label;

  @override
  Widget build(BuildContext context) => Semantics(
    header: true,
    child: Text(
      label,
      style: TextStyle(
        fontSize: 12,
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
    ),
  );
}

class _MenuAction<T> extends PopupMenuItem<T> {
  _MenuAction(
    T value,
    String label,
    IconData icon, {
    bool danger = false,
    super.enabled,
  }) : super(
         value: value,
         padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
         child: _MenuActionLabel(label, icon, danger: danger, enabled: enabled),
       );
}

class _MenuActionLabel extends StatelessWidget {
  const _MenuActionLabel(
    this.label,
    this.icon, {
    required this.danger,
    required this.enabled,
    this.selected,
  });

  final String label;
  final IconData icon;
  final bool danger;
  final bool enabled;
  final bool? selected;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final wide = MediaQuery.sizeOf(context).width >= 700;
    final foreground = danger
        ? colors.brightness == Brightness.dark
              ? const Color(0xFFF0A69D)
              : const Color(0xFFB42318)
        : colors.onSurface;
    final color = enabled ? foreground : foreground.withValues(alpha: .38);
    final row = Row(
      children: [
        Icon(icon, size: wide ? 21 : 18, color: color),
        const SizedBox(width: 9),
        Expanded(
          child: Text(
            label,
            style: TextStyle(fontSize: wide ? 16 : 14, color: color),
          ),
        ),
        if (selected == true)
          Icon(PhosphorIconsRegular.check, color: color, size: wide ? 20 : 18),
      ],
    );
    if (selected == null) return row;
    return Semantics(
      selected: selected,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: selected! ? colors.onSurface.withValues(alpha: .07) : null,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 9),
          child: row,
        ),
      ),
    );
  }
}

class NoteEditorInsertPanel extends StatelessWidget {
  const NoteEditorInsertPanel({
    required this.kind,
    this.onAdd,
    this.onGenerate,
    this.onLink,
    this.prompt,
    this.status,
    super.key,
  });

  final NoteEditorPanelKind kind;
  final VoidCallback? onAdd;
  final VoidCallback? onGenerate;
  final VoidCallback? onLink;
  final Widget? prompt;
  final String? status;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final (icon, label) = switch (kind) {
      NoteEditorPanelKind.image => (PhosphorIconsRegular.imageSquare, '图片'),
      NoteEditorPanelKind.visualization => (PhosphorIconsRegular.shapes, '可视化'),
      NoteEditorPanelKind.video => (PhosphorIconsRegular.videoCamera, '视频'),
      NoteEditorPanelKind.audio => (PhosphorIconsRegular.musicNotes, '音频'),
      NoteEditorPanelKind.file => (PhosphorIconsRegular.file, '文件'),
    };
    final imagePanel = kind == NoteEditorPanelKind.image;
    final dashed = imagePanel || kind == NoteEditorPanelKind.visualization;
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
        final wide = width >= 560 && scale <= 1.75;
        final actions = [
          if (onGenerate != null)
            NoteEditorAction(
              icon: PhosphorIconsRegular.sparkle,
              label: '生成',
              onPressed: onGenerate,
              wide: wide,
            ),
          if (onAdd != null)
            NoteEditorAction(
              icon: PhosphorIconsRegular.paperclip,
              label: imagePanel ? '添加图片' : '添加附件',
              onPressed: onAdd,
              wide: wide,
            ),
          if (onLink != null)
            NoteEditorAction(
              icon: PhosphorIconsRegular.linkSimple,
              label: '链接',
              onPressed: onLink,
              wide: wide,
            ),
        ];
        final radius = BorderRadius.circular(imagePanel ? 10 : 8);
        final panelHeight = (width * (imagePanel ? .337 : .308)).clamp(
          140.0,
          244.0,
        );
        final overlap = imagePanel && (prompt != null || actions.isNotEmpty)
            ? 24.0
            : 0.0;
        final controls = prompt == null
            ? actions.isEmpty
                  ? null
                  : SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      clipBehavior: Clip.none,
                      child: NoteEditorCapsule(
                        actions: actions,
                        width: wide
                            ? width *
                                  (imagePanel
                                      ? .47
                                      : actions.length == 1
                                      ? .22
                                      : .38)
                            : null,
                        weights: actions.length == 2
                            ? imagePanel
                                  ? const [46, 54]
                                  : const [55, 45]
                            : null,
                      ),
                    )
            : ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: wide && dashed
                      ? width * (imagePanel ? .69 : .77)
                      : double.infinity,
                ),
                child: prompt!,
              );
        return Column(
          children: [
            SizedBox(
              height: panelHeight + overlap,
              child: Stack(
                children: [
                  Positioned.fill(
                    bottom: overlap,
                    child: CustomPaint(
                      foregroundPainter: dashed
                          ? _DashedBorder(colors.outline, radius)
                          : null,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: colors.surfaceContainerLow,
                          borderRadius: radius,
                          border: dashed
                              ? null
                              : Border.all(color: colors.outlineVariant),
                        ),
                        child: Align(
                          alignment: Alignment(0, imagePanel ? -.08 : -.2),
                          child: Icon(
                            icon,
                            semanticLabel: label,
                            color: imagePanel
                                ? colors.onSurfaceVariant
                                : colors.onSurface,
                            size: wide ? 44 : 34,
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (controls != null)
                    Positioned(
                      left: 12,
                      right: 12,
                      bottom: imagePanel ? 0 : 12,
                      child: Center(child: controls),
                    ),
                ],
              ),
            ),
            if (status case final message?)
              Padding(
                padding: const EdgeInsets.all(8),
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    message,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 13,
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _DashedBorder extends CustomPainter {
  const _DashedBorder(this.color, this.radius);

  final Color color;
  final BorderRadius radius;

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()
      ..addRRect(radius.toRRect((Offset.zero & size).deflate(.5)));
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke;
    for (final metric in path.computeMetrics()) {
      for (var start = 0.0; start < metric.length; start += 6) {
        canvas.drawPath(metric.extractPath(start, start + 3.5), paint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _DashedBorder oldDelegate) =>
      oldDelegate.color != color || oldDelegate.radius != radius;
}

class NoteEditorPromptBar extends StatefulWidget {
  const NoteEditorPromptBar({
    required this.controller,
    required this.hint,
    required this.onSubmit,
    this.focusNode,
    this.leading,
    this.mention,
    this.busy = false,
    this.onVoice,
    this.recording = false,
    super.key,
  });

  final TextEditingController controller;
  final String hint;
  final ValueChanged<String> onSubmit;
  final FocusNode? focusNode;
  final IconData? leading;
  final String? mention;
  final bool busy;
  final VoidCallback? onVoice;
  final bool recording;

  @override
  State<NoteEditorPromptBar> createState() => _NoteEditorPromptBarState();
}

class _NoteEditorPromptBarState extends State<NoteEditorPromptBar>
    with WidgetsBindingObserver {
  final _localFocus = FocusNode();
  FlutterView? _view;
  double _keyboardInset = 0;
  FocusNode get _focus => widget.focusNode ?? _localFocus;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _view = View.of(context);
    _keyboardInset = _view!.viewInsets.bottom;
  }

  @override
  void didChangeMetrics() {
    final inset = _view?.viewInsets.bottom ?? 0;
    if (_keyboardInset > 0 &&
        inset == 0 &&
        _focus.hasFocus &&
        widget.controller.text.isEmpty) {
      _focus.unfocus();
    }
    _keyboardInset = inset;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _localFocus.dispose();
    super.dispose();
  }

  void _submit(String text) {
    final request = text.trim();
    if (request.isEmpty || widget.busy) return;
    _focus.unfocus();
    widget.onSubmit(request);
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final wide = MediaQuery.sizeOf(context).width >= 700;
    final draft = widget.mention != null;
    final size = wide ? 16.0 : 14.0;
    final textStyle = TextStyle(
      color: colors.onSurface,
      fontSize: size,
      height: 1.45,
    );
    final editor = Semantics(
      label: widget.hint,
      child: TextField(
        controller: widget.controller,
        focusNode: _focus,
        contextMenuBuilder: (context, editor) => messageTextFieldSelectionMenu(
          context,
          editor,
          dark: colors.brightness == Brightness.dark,
        ),
        readOnly: widget.busy,
        minLines: draft ? 2 : 1,
        maxLines: draft ? 5 : 1,
        textInputAction: draft ? TextInputAction.newline : TextInputAction.send,
        textCapitalization: TextCapitalization.sentences,
        onTapOutside: (_) => _focus.unfocus(),
        onSubmitted: draft ? null : _submit,
        style: textStyle,
        decoration: InputDecoration(
          hintText: draft ? null : widget.hint,
          hintStyle: TextStyle(color: colors.onSurfaceVariant),
          contentPadding: EdgeInsets.symmetric(vertical: draft ? 0 : 10),
          isDense: draft,
          border: InputBorder.none,
        ),
      ),
    );
    final actions = [
      if (widget.onVoice case final onVoice?)
        IconButton(
          tooltip: widget.recording ? '停止录音' : '语音输入',
          onPressed: widget.busy
              ? null
              : () {
                  _focus.unfocus();
                  onVoice();
                },
          style: IconButton.styleFrom(
            minimumSize: const Size(48, 48),
            foregroundColor: colors.onSurface,
          ),
          icon: Icon(
            widget.recording
                ? PhosphorIconsRegular.stop
                : PhosphorIconsRegular.microphone,
            size: 18,
          ),
        ),
      ListenableBuilder(
        listenable: widget.controller,
        builder: (context, _) {
          final enabled =
              widget.controller.text.trim().isNotEmpty && !widget.busy;
          return IconButton(
            tooltip: '提交',
            onPressed: enabled ? () => _submit(widget.controller.text) : null,
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            padding: EdgeInsets.zero,
            icon: Container(
              width: wide ? 36 : 32,
              height: wide ? 36 : 32,
              decoration: BoxDecoration(
                color: enabled ? colors.onSurface : colors.outlineVariant,
                shape: BoxShape.circle,
              ),
              child: Icon(
                PhosphorIconsRegular.arrowUp,
                size: 17,
                color: enabled ? colors.surface : colors.onSurfaceVariant,
              ),
            ),
          );
        },
      ),
    ];

    return TextFieldTapRegion(
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: colors.surface,
          border: Border.all(color: colors.outlineVariant),
          borderRadius: BorderRadius.circular(draft ? 14 : 999),
          boxShadow: draft
              ? [
                  BoxShadow(
                    color: colors.shadow.withValues(alpha: .08),
                    blurRadius: 12,
                    offset: const Offset(0, 4),
                  ),
                ]
              : null,
        ),
        child: draft
            ? Padding(
                padding: const EdgeInsets.fromLTRB(14, 13, 5, 5),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(right: 9),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            widget.mention!,
                            style: textStyle.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(width: 7),
                          Expanded(child: editor),
                        ],
                      ),
                    ),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: actions,
                    ),
                  ],
                ),
              )
            : Padding(
                padding: const EdgeInsetsDirectional.only(start: 12, end: 2),
                child: Row(
                  children: [
                    if (widget.leading case final icon?) ...[
                      Icon(icon, size: 18, color: colors.onSurface),
                      const SizedBox(width: 8),
                    ],
                    Expanded(child: editor),
                    ...actions,
                  ],
                ),
              ),
      ),
    );
  }
}

BoxDecoration _capsuleDecoration(ColorScheme colors) => BoxDecoration(
  color: colors.surface,
  borderRadius: BorderRadius.circular(120),
  border: Border.all(color: colors.outlineVariant.withValues(alpha: .58)),
  boxShadow: [
    BoxShadow(
      color: colors.shadow.withValues(alpha: .09),
      blurRadius: 8,
      offset: const Offset(0, 3),
    ),
  ],
);

Future<bool> showNoteEditorRecycleConfirmation(BuildContext context) async {
  final colors = Theme.of(context).colorScheme;
  return await showDialog<bool>(
        context: context,
        barrierColor: colors.scrim.withValues(alpha: .2),
        builder: (dialogContext) => Dialog(
          backgroundColor: colors.surface,
          surfaceTintColor: Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 320),
            child: Theme(
              data: noteEditorInteractionTheme(Theme.of(dialogContext)),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 18),
                    child: Column(
                      children: [
                        Text(
                          '移入回收站？',
                          style: TextStyle(
                            color: colors.onSurface,
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          '笔记将在回收站保留 30 天。',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: colors.onSurface,
                            fontSize: 14,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Divider(height: 1, color: colors.outlineVariant),
                  Padding(
                    padding: const EdgeInsets.all(8),
                    child: Row(
                      children: [
                        Expanded(
                          child: TextButton(
                            style: TextButton.styleFrom(
                              foregroundColor: colors.onSurface,
                              minimumSize: const Size(48, 48),
                            ),
                            onPressed: () =>
                                Navigator.pop(dialogContext, false),
                            child: const Text(
                              '取消',
                              textAlign: TextAlign.center,
                            ),
                          ),
                        ),
                        Expanded(
                          child: FilledButton(
                            style: FilledButton.styleFrom(
                              backgroundColor: colors.onSurface,
                              foregroundColor: colors.surface,
                              minimumSize: const Size(48, 48),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(9),
                              ),
                            ),
                            onPressed: () => Navigator.pop(dialogContext, true),
                            child: const Text(
                              '移入回收站',
                              textAlign: TextAlign.center,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ) ??
      false;
}
