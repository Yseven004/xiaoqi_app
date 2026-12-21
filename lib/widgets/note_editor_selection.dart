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
    required this.onCopy,
    required this.onLink,
    required this.onComment,
  });

  final quill.QuillRawEditorState editor;
  final quill.QuillController controller;
  final VoidCallback onCopy;
  final ValueChanged<TextSelection> onLink;
  final ValueChanged<TextSelection> onComment;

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
        _NoteSelectionAction(label:'评论',icon:PhosphorIconsRegular.chatCenteredText,
            onTap:(_)=>widget.onComment(controller.selection)),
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
      targetSize:44,
      onTap:onTap,
      shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(8)),
      child:Padding(
        padding:EdgeInsets.symmetric(horizontal:compact?9:13),
        child:ConstrainedBox(
          constraints:const BoxConstraints(minHeight:46),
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
