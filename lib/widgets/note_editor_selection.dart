import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderAbstractViewport;
import 'package:flutter_quill/flutter_quill.dart' as quill;
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';

import '../services/note_editor_block_ops.dart';
import 'note_editor_host.dart';

final noteEditorSelectionHandles = NoteEditorSelectionHandles();

/// Keep Quill's selection overlay and give each handle an easy-to-hit region.
class NoteEditorSelectionHandles extends MaterialTextSelectionControls
    with TextSelectionHandleControls {
  NoteEditorSelectionHandles({
    this.groupId = EditableText,
    this.onPointerCancel,
    this.anchorLift = 0,
    this.editorForDrag,
  });

  final Object groupId;
  final VoidCallback? onPointerCancel;
  final double anchorLift;
  final quill.QuillRawEditorState? Function()? editorForDrag;
  static const _target = 48.0;

  @override
  Size getHandleSize(double textLineHeight) => const Size.square(_target);

  Offset _inset(double height) =>
      Offset((_target - super.getHandleSize(height).width) / 2, 0);

  @override
  Offset getHandleAnchor(TextSelectionHandleType type, double textLineHeight) =>
      super.getHandleAnchor(type, textLineHeight) +
      _inset(textLineHeight) +
      Offset(0, anchorLift);

  @override
  Widget buildHandle(
    BuildContext context,
    TextSelectionHandleType type,
    double textHeight, [
    VoidCallback? onTap,
  ]) {
    final handle = SizedBox.square(
      key: ValueKey(('note-editor-handle', type)),
      dimension: _target,
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: _inset(textHeight).dx),
        child: Align(
          alignment: Alignment.topCenter,
          child: TextSelectionTheme(
            data: const TextSelectionThemeData(
              selectionHandleColor: noteEditorSelection,
            ),
            child: Builder(
              builder: (context) =>
                  super.buildHandle(context, type, textHeight, onTap),
            ),
          ),
        ),
      ),
    );
    final editor = editorForDrag;
    return TapRegion(
      groupId: groupId,
      behavior: HitTestBehavior.opaque,
      child: Listener(
        behavior: HitTestBehavior.opaque,
        onPointerCancel: onPointerCancel == null
            ? null
            : (_) => onPointerCancel!(),
        child: editor == null
            ? handle
            : _NoteEditorHandleDrag(
                type: type,
                editorForDrag: editor,
                child: handle,
              ),
      ),
    );
  }
}

class _NoteEditorHandleDrag extends StatefulWidget {
  const _NoteEditorHandleDrag({
    required this.type,
    required this.editorForDrag,
    required this.child,
  });

  final TextSelectionHandleType type;
  final quill.QuillRawEditorState? Function() editorForDrag;
  final Widget child;

  @override
  State<_NoteEditorHandleDrag> createState() => _NoteEditorHandleDragState();
}

class _NoteEditorHandleDragState extends State<_NoteEditorHandleDrag> {
  Offset? _grabOffset;
  Offset? _fingerStart;
  bool _movesStart = false;

  void _onDown(DragDownDetails details) {
    final editor = widget.editorForDrag();
    if (editor == null || !editor.mounted) return;
    final render = editor.renderEditor;
    if (!render.attached || !render.hasSize) return;
    final selection = editor.widget.controller.selection;
    _movesStart =
        (widget.type == TextSelectionHandleType.left) ==
        (render.textDirection == TextDirection.ltr);
    final endpoints = render.getEndpointsForSelection(selection);
    final endpoint = _movesStart ? endpoints.first : endpoints.last;
    final textPosition = TextPosition(
      offset: _movesStart ? selection.start : selection.end,
      affinity: selection.isCollapsed
          ? selection.affinity
          : (_movesStart ? TextAffinity.downstream : TextAffinity.upstream),
    );
    final caret = render.getLocalRectForCaret(textPosition);
    final anchor = render.localToGlobal(
      Offset(endpoint.point.dx, caret.center.dy),
    );
    // The touch target extends well below the text. Moving sideways from a
    // low grab should move the caret along the original row.
    _grabOffset = details.globalPosition - anchor;
    _fingerStart = details.globalPosition;
  }

  void _onStart(DragStartDetails details) {
    final drag = widget.editorForDrag()?.widget.dragOffsetNotifier;
    final grabOffset = _grabOffset;
    if (drag != null && grabOffset != null) {
      drag.value = details.globalPosition - grabOffset;
    }
  }

  void _onUpdate(DragUpdateDetails details) {
    final editor = widget.editorForDrag();
    final grabOffset = _grabOffset;
    if (editor == null || !editor.mounted || grabOffset == null) return;
    final controller = editor.widget.controller;
    final drag = editor.widget.dragOffsetNotifier;
    final target = details.globalPosition - grabOffset;
    if (drag != null) drag.value = target;
    final position = editor.renderEditor.getPositionForOffset(target);
    final selection = controller.selection;
    final TextSelection next;
    if (selection.isCollapsed) {
      next = TextSelection.fromPosition(position);
    } else {
      if (_movesStart
          ? position.offset >= selection.end
          : position.offset <= selection.start) {
        return;
      }
      final movesBase =
          _movesStart == (selection.baseOffset <= selection.extentOffset);
      next = selection.copyWith(
        baseOffset: movesBase ? position.offset : null,
        extentOffset: movesBase ? null : position.offset,
        affinity: movesBase ? null : position.affinity,
      );
    }
    if (next != selection) {
      final skipKeyboard = controller.skipRequestKeyboard;
      controller.skipRequestKeyboard = true;
      try {
        controller.updateSelection(next, quill.ChangeSource.local);
      } finally {
        controller.skipRequestKeyboard = skipKeyboard;
      }
    }
    editor.bringIntoView(
      _revealPosition(editor, position, details.globalPosition),
    );
  }

  TextPosition _revealPosition(
    quill.QuillRawEditorState editor,
    TextPosition caret,
    Offset finger,
  ) {
    final start = _fingerStart;
    final render = editor.renderEditor;
    final viewport = RenderAbstractViewport.maybeOf(render);
    if (start == null || viewport is! RenderBox) return caret;
    final box = viewport as RenderBox;
    final top = box.localToGlobal(Offset.zero).dy;
    final bottom = top + box.size.height;
    const edge = 12.0;
    // Keep the selection anchored as usual. At an intentional vertical drag
    // into a viewport edge, reveal the text the finger is reaching toward.
    if (finger.dy < top + edge && finger.dy < start.dy - edge) {
      return render.getPositionForOffset(finger.translate(0, -edge));
    }
    if (finger.dy > bottom - edge && finger.dy > start.dy + edge) {
      return render.getPositionForOffset(finger.translate(0, edge));
    }
    return caret;
  }

  void _finish() {
    _grabOffset = null;
    _fingerStart = null;
    final drag = widget.editorForDrag()?.widget.dragOffsetNotifier;
    if (drag != null) drag.value = null;
  }

  @override
  Widget build(BuildContext context) => RawGestureDetector(
    behavior: HitTestBehavior.opaque,
    excludeFromSemantics: true,
    gestures: {
      _NoteHandlePanRecognizer:
          GestureRecognizerFactoryWithHandlers<_NoteHandlePanRecognizer>(
            _NoteHandlePanRecognizer.new,
            (recognizer) => recognizer
              ..gestureSettings = MediaQuery.maybeGestureSettingsOf(context)
              ..dragStartBehavior = DragStartBehavior.down
              ..onDown = _onDown
              ..onStart = _onStart
              ..onUpdate = _onUpdate
              ..onEnd = (_) {
                _finish();
              }
              ..onCancel = _finish,
          ),
    },
    child: widget.child,
  );
}

class _NoteHandlePanRecognizer extends PanGestureRecognizer {
  @override
  bool hasSufficientGlobalDistanceToAccept(
    PointerDeviceKind kind,
    double? deviceTouchSlop,
  ) => globalDistanceMoved.abs() > computeHitSlop(kind, gestureSettings);
}

Widget noteEditorFieldMenu(
  BuildContext context,
  EditableTextState editor, {
  bool keepBelowPageChrome = false,
}) => _clipboardBar(
  anchors: editor.contextMenuAnchors,
  items: editor.contextMenuButtonItems,
  renderBox: keepBelowPageChrome ? editor.renderEditable : null,
  groupId: editor.widget.groupId,
);

class NoteEditorSelectionMenu extends StatefulWidget {
  const NoteEditorSelectionMenu({
    super.key,
    required this.editor,
    required this.controller,
    required this.onFormat,
    required this.onInlineFormat,
    required this.onCopy,
    required this.onLink,
    required this.onComment,
  });

  final quill.QuillRawEditorState editor;
  final quill.QuillController controller;
  final ValueChanged<String> onFormat;
  final ValueChanged<quill.Attribute<dynamic>> onInlineFormat;
  final VoidCallback onCopy;
  final ValueChanged<TextSelection> onLink;
  final ValueChanged<TextSelection> onComment;

  @override
  State<NoteEditorSelectionMenu> createState() =>
      _NoteEditorSelectionMenuState();
}

class _NoteEditorSelectionMenuState extends State<NoteEditorSelectionMenu> {
  TextSelectionToolbarAnchors? _anchors;
  ModalRoute<dynamic>? _paragraphMenuRoute;
  bool _refreshScheduled = false;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_refreshAfterLayout);
    _refreshAfterLayout();
  }

  @override
  void didUpdateWidget(covariant NoteEditorSelectionMenu oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_refreshAfterLayout);
      widget.controller.addListener(_refreshAfterLayout);
    }
    _refreshAfterLayout();
  }

  @override
  void dispose() {
    widget.controller.removeListener(_refreshAfterLayout);
    super.dispose();
  }

  void _refreshAfterLayout() {
    if (_refreshScheduled) return;
    _refreshScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _refreshScheduled = false;
      final editor = widget.editor;
      if (!mounted || !editor.mounted || !editor.renderEditor.attached) return;
      // A paragraph format can replace a render line with a list block.
      // Read new anchor geometry after Quill has laid out that replacement.
      setState(() => _anchors = editor.contextMenuAnchors);
    });
  }

  static const _paragraphs = [
    ('h1', '一级标题'),
    ('h2', '二级标题'),
    ('h3', '三级标题'),
    ('plain', '正文'),
    ('ol', '有序列表'),
    ('ul', '无序列表'),
    ('check', '任务清单'),
    ('quote', '引用'),
  ];
  static const _marks = [
    ('粗体', PhosphorIconsRegular.textB, quill.Attribute.bold),
    ('斜体', PhosphorIconsRegular.textItalic, quill.Attribute.italic),
    ('下划线', PhosphorIconsRegular.textUnderline, quill.Attribute.underline),
    (
      '删除线',
      PhosphorIconsRegular.textStrikethrough,
      quill.Attribute.strikeThrough,
    ),
    ('行内代码', PhosphorIconsRegular.code, quill.Attribute.inlineCode),
  ];

  Future<void> _showParagraphMenu(BuildContext anchor, String format) async {
    final choice = await showNoteEditorPopover<String>(
      context: anchor,
      anchor: anchor,
      keepAnchorVisible: true,
      builder: (menu) {
        _paragraphMenuRoute = ModalRoute.of(menu);
        return NoteEditorMenuPanel(
          width: 176,
          children: [
            for (final (value, label) in _paragraphs)
              NoteEditorMenuItem(
                label: label,
                selected: value == format,
                trailing: value == format
                    ? const Icon(PhosphorIconsRegular.check, size: 16)
                    : null,
                onTap: () => closeNoteEditorPopover(menu, value),
              ),
          ],
        );
      },
    );
    _paragraphMenuRoute = null;
    if (choice != null && mounted && widget.editor.mounted) {
      widget.editor.hideToolbar(false);
      widget.onFormat(choice);
    }
  }

  void _hideParagraphMenu() {
    // The selection toolbar uses its own overlay entry above the popover.
    final route = _paragraphMenuRoute;
    if (route != null && route.isCurrent) route.navigator?.pop();
  }

  Widget _buildToolbar() {
    final anchors = _anchors;
    final editor = widget.editor;
    final controller = widget.controller;
    if (anchors == null || !editor.mounted) return const SizedBox.shrink();
    if (controller.selection.isCollapsed) {
      return _clipboardBar(
        anchors: anchors,
        items: editor.contextMenuButtonItems,
        renderBox: editor.renderEditor,
      );
    }
    final format = noteParagraphFormat(controller) ?? 'plain';
    final active = controller.getSelectionStyle().attributes;
    return _NoteSelectionBar(
      key: const ValueKey('note-editor-selection-toolbar'),
      anchors: anchors,
      renderBox: editor.renderEditor,
      actions: [
        _NoteSelectionAction(label: '复制', onTap: (_) => widget.onCopy()),
        for (final (label, icon, attribute) in _marks)
          _NoteSelectionAction(
            label: label,
            icon: icon,
            selected: active.containsKey(attribute.key),
            onTap: (_) {
              editor.hideToolbar(false);
              widget.onInlineFormat(attribute);
            },
          ),
        _NoteSelectionAction(
          label: '链接',
          icon: PhosphorIconsRegular.link,
          onTap: (_) => widget.onLink(controller.selection),
        ),
        _NoteSelectionAction(
          label: _paragraphs.firstWhere((item) => item.$1 == format).$2,
          trailing: PhosphorIconsRegular.caretDown,
          persistent: true,
          onTap: (anchor) => _showParagraphMenu(anchor, format),
          onTapWhenOpen: _hideParagraphMenu,
        ),
        _NoteSelectionAction(
          label: '评论',
          icon: PhosphorIconsRegular.chatCenteredText,
          showLabel: true,
          onTap: (_) => widget.onComment(controller.selection),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final drag = widget.editor.widget.dragOffsetNotifier;
    if (drag == null) return _buildToolbar();
    return ValueListenableBuilder<Offset?>(
      valueListenable: drag,
      builder: (_, position, _) =>
          position == null ? _buildToolbar() : const SizedBox.shrink(),
    );
  }
}

Widget _clipboardBar({
  required TextSelectionToolbarAnchors anchors,
  required List<ContextMenuButtonItem> items,
  RenderBox? renderBox,
  Object groupId = EditableText,
}) {
  const labels = {
    ContextMenuButtonType.cut: '剪切',
    ContextMenuButtonType.copy: '复制',
    ContextMenuButtonType.paste: '粘贴',
    ContextMenuButtonType.selectAll: '全选',
  };
  final actions = [
    for (final item in items)
      if (labels[item.type] case final label?)
        _NoteSelectionAction(
          label: label,
          onTap: (_) => item.onPressed?.call(),
        ),
  ];
  if (actions.isEmpty) return const SizedBox.shrink();
  return _NoteSelectionBar(
    anchors: anchors,
    renderBox: renderBox,
    groupId: groupId,
    actions: actions,
  );
}

class _NoteSelectionBar extends StatelessWidget {
  const _NoteSelectionBar({
    super.key,
    required this.anchors,
    required this.renderBox,
    required this.actions,
    this.groupId = EditableText,
  });

  final TextSelectionToolbarAnchors anchors;
  final RenderBox? renderBox;
  final List<Widget> actions;
  final Object groupId;

  @override
  Widget build(BuildContext context) {
    final topAnchor = anchors.primaryAnchor;
    final bottomAnchor = anchors.secondaryAnchor ?? topAnchor;
    final media = MediaQuery.of(context);
    final viewport = RenderAbstractViewport.maybeOf(renderBox);
    final viewportTop = viewport is RenderBox
        ? (viewport as RenderBox).localToGlobal(Offset.zero).dy
        : 0.0;
    final top = math.max(media.padding.top, viewportTop) + 8;
    final bottom =
        media.size.height -
        math.max(media.padding.bottom, media.viewInsets.bottom) -
        8;
    final layout = _SelectionBarLayout(
      above: topAnchor,
      below: bottomAnchor,
      top: top,
      bottom: bottom,
      left: media.padding.left + 8,
      right: media.padding.right + 8,
    );
    if (layout.availableHeight < 48 ||
        bottomAnchor.dy < top - 8 ||
        topAnchor.dy > bottom + 8) {
      return const SizedBox.shrink();
    }
    return CustomSingleChildLayout(
      delegate: layout,
      child: TextFieldTapRegion(
        groupId: groupId,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: Colors.white,
            border: Border.all(color: noteEditorDivider),
            borderRadius: BorderRadius.circular(12),
            boxShadow: const [
              BoxShadow(
                color: Color(0x180B1020),
                blurRadius: 10,
                offset: Offset(0, 3),
              ),
            ],
          ),
          child: ClipRRect(
            key: const ValueKey('note-editor-selection-surface'),
            borderRadius: BorderRadius.circular(12),
            child: SingleChildScrollView(
              child: Wrap(
                alignment: WrapAlignment.center,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: actions,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SelectionBarLayout extends SingleChildLayoutDelegate {
  const _SelectionBarLayout({
    required this.above,
    required this.below,
    required this.top,
    required this.bottom,
    required this.left,
    required this.right,
  });

  final Offset above;
  final Offset below;
  final double top;
  final double bottom;
  final double left;
  final double right;

  double get _aboveEdge => above.dy - 8;
  double get _belowEdge => below.dy + NoteEditorSelectionHandles._target;
  double get availableHeight => math.max(_aboveEdge - top, bottom - _belowEdge);

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      BoxConstraints(
        maxWidth: math.max(0, constraints.maxWidth - left - right),
        maxHeight: availableHeight,
      );

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final aboveTop = _aboveEdge - childSize.height;
    final placeAbove = aboveTop >= top;
    final anchor = placeAbove ? above : below;
    return Offset(
      (anchor.dx - childSize.width / 2).clamp(
        left,
        math.max(left, size.width - childSize.width - right),
      ),
      placeAbove ? aboveTop : _belowEdge,
    );
  }

  @override
  bool shouldRelayout(covariant _SelectionBarLayout old) =>
      old.above != above ||
      old.below != below ||
      old.top != top ||
      old.bottom != bottom ||
      old.left != left ||
      old.right != right;
}

class _NoteSelectionAction extends StatelessWidget {
  const _NoteSelectionAction({
    required this.label,
    required this.onTap,
    this.onTapWhenOpen,
    this.icon,
    this.trailing,
    this.selected = false,
    this.persistent = false,
    this.showLabel = false,
  });

  final String label;
  final IconData? icon;
  final IconData? trailing;
  final bool selected;
  final bool persistent;
  final bool showLabel;
  final FutureOr<void> Function(BuildContext) onTap;
  final VoidCallback? onTapWhenOpen;

  @override
  Widget build(BuildContext context) {
    final color = selected ? noteEditorSelection : noteEditorInk;
    final textVisible = icon == null || showLabel;
    final compact = compactNoteEditor(context);
    final size = compact ? 40.0 : 48.0;
    return Semantics(
      selected: selected,
      child: NoteEditorPressable(
        label: textVisible ? null : label,
        targetSize: size,
        onTap: onTap,
        onTapWhenOpen: onTapWhenOpen,
        persistent: persistent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
        child: textVisible
            ? ConstrainedBox(
                constraints: BoxConstraints(minWidth: size, minHeight: size),
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: compact ? 7 : 10),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (icon != null) ...[
                        Icon(icon, size: compact ? 16 : 18, color: color),
                        const SizedBox(width: 6),
                      ],
                      Flexible(
                        child: Text(
                          label,
                          style: TextStyle(
                            fontSize: compact ? 13 : 14,
                            color: color,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                      if (trailing != null) ...[
                        const SizedBox(width: 4),
                        Icon(trailing, size: 14, color: color),
                      ],
                    ],
                  ),
                ),
              )
            : Icon(icon, size: compact ? 17 : 19, color: color),
      ),
    );
  }
}
