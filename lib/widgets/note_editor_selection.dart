import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderAbstractViewport;
import 'package:flutter_quill/flutter_quill.dart' as quill;
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';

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

  @override
  Offset getHandleAnchor(TextSelectionHandleType type, double textLineHeight) =>
      Offset(_target/2, anchorLift);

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
      child: GestureDetector(
        behavior:HitTestBehavior.opaque,
        onTap:onTap,
        child:Align(
          alignment: Alignment.topCenter,
          child: Transform.translate(
            offset:Offset(switch(type){
              TextSelectionHandleType.left=>-3,
              TextSelectionHandleType.right=>3,
              TextSelectionHandleType.collapsed=>0,
            },0),
            child:const SizedBox.square(dimension:12,child:DecoratedBox(
              decoration:BoxDecoration(color:noteEditorSelection,shape:BoxShape.circle),
            )),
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

/// Keeps the finger in viewport coordinates, with the word or handle anchored
/// in the document. Each scroll step needs a fresh hit test, even at rest.
class NoteSelectionDrag {
  NoteSelectionDrag(this.editor, this.start, this.onTarget, {
    this.grabOffset = Offset.zero,
  }) {
    final scrollable = Scrollable.maybeOf(editor.context, axis: Axis.vertical);
    if (scrollable != null) {
      _autoScroll = EdgeDraggingAutoScroller(
        scrollable,
        velocityScalar: 18,
        onScrollViewScrolled: _trackFinger,
      );
    }
  }

  final quill.QuillRawEditorState editor;
  final Offset start;
  final Offset grabOffset;
  final ValueChanged<Offset> onTarget;
  Offset? _finger;
  EdgeDraggingAutoScroller? _autoScroll;

  void update(Offset finger) {
    _finger = finger;
    _trackFinger();
  }

  void stop() {
    _finger = null;
    _autoScroll?.stopAutoScroll();
    _autoScroll = null;
  }

  void _trackFinger() {
    final finger = _finger;
    if (finger == null) return;
    if (!editor.mounted ||
        !editor.renderEditor.attached ||
        !editor.widget.config.focusNode.hasFocus) {
      stop();
      return;
    }
    var target = finger - grabOffset;
    final scroll = _autoScroll;
    if (scroll != null && scroll.scrollable.mounted) {
      final viewport = scroll.scrollable.context.findRenderObject() as RenderBox;
      final top = viewport.localToGlobal(Offset.zero).dy;
      final bottom = top + viewport.size.height;
      final edge = math.min(32.0, viewport.size.height / 2);
      if (edge > 0) {
        // A low grip moving sideways must not cause vertical scrolling.
        final dy = finger.dy - start.dy;
        final y = dy < -8 ? target.dy : dy > 8 ? finger.dy : (top + bottom) / 2;
        scroll.startAutoScrollIfNecessary(Rect.fromCenter(
          center: Offset(finger.dx, y),
          width: 1,
          height: edge * 2,
        ));
        target = Offset(target.dx, target.dy.clamp(top + edge / 2, bottom - edge / 2));
      }
    }
    onTarget(target);
  }
}

class _NoteEditorHandleDragState extends State<_NoteEditorHandleDrag> {
  NoteSelectionDrag? _drag;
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
    _drag?.stop();
    _drag = NoteSelectionDrag(
      editor,
      details.globalPosition,
      _selectAt,
      grabOffset: details.globalPosition - anchor,
    );
  }

  void _onStart(DragStartDetails details) {
    final drag = _drag;
    if (drag != null) {
      drag.editor.widget.dragOffsetNotifier?.value = details.globalPosition - drag.grabOffset;
    }
  }

  void _onUpdate(DragUpdateDetails details) => _drag?.update(details.globalPosition);

  void _selectAt(Offset target) {
    final editor = _drag?.editor;
    if (!mounted || editor == null) return;
    final controller = editor.widget.controller;
    final drag = editor.widget.dragOffsetNotifier;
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
  }

  void _finish() {
    _drag?.stop();
    _drag = null;
    final drag = widget.editorForDrag()?.widget.dragOffsetNotifier;
    if (drag != null) drag.value = null;
  }

  @override
  void dispose() {
    _drag?.stop();
    super.dispose();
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
    required this.onCopy,
    required this.onLink,
  });

  final quill.QuillRawEditorState editor;
  final quill.QuillController controller;
  final VoidCallback onCopy;
  final ValueChanged<TextSelection> onLink;

  @override
  State<NoteEditorSelectionMenu> createState() =>
      _NoteEditorSelectionMenuState();
}

class _NoteEditorSelectionMenuState extends State<NoteEditorSelectionMenu> {
  final _clipboard=ClipboardStatusNotifier();
  TextSelectionToolbarAnchors? _anchors;
  bool _refreshScheduled = false;

  @override
  void initState() {
    super.initState();
    _clipboard.addListener(_refreshAfterLayout);
    unawaited(_clipboard.update());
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
    _clipboard.dispose();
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
    const cause = SelectionChangedCause.toolbar;
    return _NoteSelectionBar(
      key: const ValueKey('note-editor-selection-toolbar'),
      anchors: anchors,
      renderBox: editor.renderEditor,
      actions: [
        _NoteSelectionAction(label:'剪切',onTap:(_)=>editor.cutSelection(cause)),
        _NoteSelectionAction(label:'复制',onTap:(_)=>widget.onCopy()),
        _NoteSelectionAction(label:'粘贴',onTap: !editor.pasteEnabled ||
            _clipboard.value==ClipboardStatus.notPasteable ? null : (_)=>editor.pasteText(cause)),
        _NoteSelectionAction(label:'全选',onTap:(_)=>editor.selectAll(cause)),
        _NoteSelectionAction(label:'链接',icon:PhosphorIconsRegular.link,
            onTap:(_)=>widget.onLink(controller.selection)),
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
    final windowBottom=media.size.height-math.max(media.padding.bottom,media.viewInsets.bottom);
    final bottom=math.min(windowBottom,viewport is RenderBox
        ? viewportTop+(viewport as RenderBox).size.height:windowBottom)-8;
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
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Row(mainAxisSize:MainAxisSize.min,children:actions),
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
  double get _belowEdge => below.dy + 23;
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
  const _NoteSelectionAction({required this.label,required this.onTap,this.icon});
  final String label;
  final IconData? icon;
  final FutureOr<void> Function(BuildContext)? onTap;
  @override
  Widget build(BuildContext context) {
    final compact=compactNoteEditor(context);
    return NoteEditorPressable(
      targetSize:48,
      onTap:onTap,
      shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(8)),
      child:Padding(
        padding:EdgeInsets.symmetric(horizontal:compact?10:13),
        child:ConstrainedBox(
          constraints:const BoxConstraints(minHeight:48),
          child:Row(mainAxisSize:MainAxisSize.min,children:[
          if(icon != null)...[
            Icon(icon,size:compact?16:18,color:noteEditorInk),
            const SizedBox(width:4),
          ],
          Text(label,maxLines:1,style:TextStyle(
            fontSize:15,fontWeight:FontWeight.w500,color:onTap==null?noteEditorMuted:noteEditorInk)),
        ])),
      ),
    );
  }
}
