import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart' show HitTestTarget;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../services/note_editor_visual_artifact.dart';
import 'learning_controls.dart' show isLearningTablet;

export 'note_editor_typography.dart';

/// Shared look of the editor: white page, soft gray blocks, blue selection.
const noteEditorInk = Color(0xFF1B1C1F);
const noteEditorMuted = Color(0xFF696E76);
const noteEditorDivider = Color(0xFFE7E8EC);
const noteEditorBlockFill = Color(0xFFF6F6F7);
const noteEditorFrameBorder = Color(0xFFD9DADF);
const noteEditorSelection = Color(0xFF1A73E8);
const noteEditorDanger = Color(0xFFD93025);
const noteEditorMenuHighlight = Color(0xFFF1F2F4);

bool compactNoteEditor(BuildContext context) => !isLearningTablet(context);

// Text, table handles, media grips and drag coordinates share the same rail.
double noteEditorGutter(BuildContext context) =>
    compactNoteEditor(context) ? 18 : 24;
double notePageInset(BuildContext context, double width) =>
    compactNoteEditor(context) ? 18 : (width * .055).clamp(24.0, 56.0);
double noteBlockBottom(BuildContext context) =>
    compactNoteEditor(context) ? 15 : 22;

enum NoteGenerationPhase { idle, running, failed, cancelled }

@immutable
class NoteGenerationView {
  const NoteGenerationView({
    this.phase = NoteGenerationPhase.idle,
    this.operationId,
    this.message,
  });

  final NoteGenerationPhase phase;
  final String? operationId;
  final String? message;
}

/// Blocks register the last input they still owe the document, so saving,
/// exporting and leaving can commit a table cell or a column width first.
class NoteEditorCommitRegistry {
  final _committers = <VoidCallback>{};
  final _mediaSizes = <String, VoidCallback>{};

  void registerMedia(String id, VoidCallback capture) =>
      _mediaSizes[id] = capture;
  void unregisterMedia(String id, VoidCallback capture) {
    if (_mediaSizes[id] == capture) _mediaSizes.remove(id);
  }

  void captureMedia(String id) => _mediaSizes[id]?.call();

  void add(VoidCallback commit) => _committers.add(commit);

  void remove(VoidCallback commit) => _committers.remove(commit);

  void flush() {
    for (final commit in _committers.toList()) {
      commit();
    }
  }
}

typedef NoteGenerateCallback =
    Future<void> Function(String blockId, String kind, String prompt);
typedef NotePickAttachmentCallback =
    Future<void> Function(
      String blockId,
      String kind, {
      required bool fromMaterial,
    });
typedef NoteSubmitLinkCallback =
    Future<void> Function(String blockId, String kind, String url);
typedef NoteBlockCallback = Future<void> Function(String blockId);
typedef NoteAttachmentCallback = Future<void> Function(String relativePath);
typedef NoteSideEditor = ({
  Object group,
  String style,
  ValueChanged<String> format,
});
typedef NoteMediaCaret = ({int offset, bool atStart});

const _embeddedTap = Object();

/// Marks the parts of an embed that handle taps themselves. Quill observes
/// those taps even when the child's recognizer wins the gesture arena.
class NoteEditorEmbeddedTapRegion extends StatelessWidget {
  const NoteEditorEmbeddedTapRegion({
    super.key,
    required this.child,
    this.isolateFocus = false,
  });

  final Widget child;
  final bool isolateFocus;

  @override
  Widget build(BuildContext context) => MetaData(
    metaData: _embeddedTap,
    behavior: HitTestBehavior.translucent,
    child: isolateFocus
        // A media or grid text field is a sibling of the body in the focus
        // tree. Quill treats focus anywhere below its node as body input.
        ? Focus(
            parentNode: FocusScope.of(context),
            canRequestFocus: false,
            skipTraversal: true,
            child: child,
          )
        : child,
  );
}

bool noteEditorOwnsEmbeddedTap(
  BuildContext context,
  Offset globalPosition, {
  bool Function(HitTestTarget target)? ownsAdditionalTarget,
}) {
  final surface = context.findRenderObject();
  if (surface is! RenderBox || !surface.attached || !surface.hasSize) {
    return false;
  }
  final hit = BoxHitTestResult();
  // Inspect the editor's subtree even if the tapped control has already
  // opened a menu that now covers it in the route's overlay.
  surface.hitTest(hit, position: surface.globalToLocal(globalPosition));
  return hit.path.any((entry) {
    final target = entry.target;
    return (target is RenderMetaData &&
            identical(target.metaData, _embeddedTap)) ||
        (ownsAdditionalTarget?.call(target) ?? false);
  });
}

abstract interface class NoteGridEditing {
  Map<String,dynamic>? get cellAttributes;
  void formatCell(String key,Object value);
  void leaveTable();
}

/// Everything an embedded block needs from the page.
class NoteEditorBlockHost {
  const NoteEditorBlockHost({
    required this.readOnly,
    required this.commits,
    required this.generations,
    required this.onGenerate,
    required this.onPickAttachment,
    required this.onSubmitLink,
    required this.onCancelGeneration,
    required this.onOpenAttachment,
    required this.onRemoveBlock,
    required this.resolveAttachment,
    required this.readVisualization,
    this.showMediaTools = false,
    this.onSideFocus,
    this.onStepMedia,
    this.onMediaCaret,
    this.onInlineCaret,
    this.onMediaFrameSelection,
    this.onGridSelection,
    this.formattingCell=false,
    this.measure,
    this.onLeaveInput,
    this.selectedMedia,
    this.mediaCaret,
    this.mediaCaretKey,
  });

  final bool readOnly;
  final bool showMediaTools;
  final ValueChanged<NoteSideEditor?>? onSideFocus;
  final void Function(int source, bool down)? onStepMedia;
  final void Function(int embedOffset, bool atStart)? onMediaCaret;
  final ValueChanged<TextPosition>? onInlineCaret;
  final void Function(Object mediaInstance, bool isSelected)?
  onMediaFrameSelection;
  final void Function(NoteGridEditing grid, bool isSelected)? onGridSelection;
  final bool formattingCell;
  final GlobalKey Function(String name)? measure;
  final VoidCallback? onLeaveInput;
  final NoteEditorCommitRegistry commits;
  final ValueListenable<Map<String, NoteGenerationView>> generations;
  final ValueListenable<int?>? selectedMedia;
  final ValueListenable<NoteMediaCaret?>? mediaCaret;
  final GlobalKey? mediaCaretKey;
  final NoteGenerateCallback onGenerate;
  final NotePickAttachmentCallback onPickAttachment;
  final NoteSubmitLinkCallback onSubmitLink;
  final NoteBlockCallback onCancelGeneration;
  final NoteAttachmentCallback onOpenAttachment;
  final NoteBlockCallback onRemoveBlock;
  final Future<File?> Function(String relativePath) resolveAttachment;
  final Future<NoteVisualArtifact?> Function(String relativePath)
  readVisualization;
}

/// Opens [builder] next to [anchor] and keeps it inside the screen, so a
/// handle near an edge never pushes its menu off screen.
Future<T?> showNoteEditorPopover<T>({
  required BuildContext context,
  required BuildContext anchor,
  required WidgetBuilder builder,
  bool alignEnd = false,
  double gap = 6,
  bool keepAnchorVisible = false,
}) {
  final box = anchor.findRenderObject() as RenderBox?;
  if (box == null || !box.hasSize || !box.attached) return Future<T?>.value();
  final overlay = Navigator.of(context).overlay?.context.findRenderObject();
  final rect = box.localToGlobal(Offset.zero, ancestor: overlay) & box.size;
  return showNoteEditorPopoverAt<T>(
    context: context,
    anchor: rect,
    builder: builder,
    alignEnd: alignEnd,
    gap: gap,
    keepAnchorVisible: keepAnchorVisible,
  );
}

/// Use an offset in the navigator's overlay for anchors inside rendered text.
Future<T?> showNoteEditorPopoverAt<T>({
  required BuildContext context,
  required Rect anchor,
  required WidgetBuilder builder,
  bool alignEnd = false,
  double gap = 6,
  bool keepAnchorVisible = false,
}) {
  return showGeneralDialog<T>(
    context: context,
    useRootNavigator: false,
    requestFocus: false,
    barrierColor: Colors.transparent,
    barrierDismissible: true,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    transitionDuration: Duration.zero,
    pageBuilder: (menuContext, _, _) {
      final media = MediaQuery.of(menuContext);
      final safe = EdgeInsets.fromLTRB(
        math.max(media.viewPadding.left, media.viewInsets.left),
        math.max(media.viewPadding.top, media.viewInsets.top),
        math.max(media.viewPadding.right, media.viewInsets.right),
        math.max(media.viewPadding.bottom, media.viewInsets.bottom),
      );
      return CustomSingleChildLayout(
        delegate: _NotePopoverLayout(
          anchor: anchor,
          gap: gap,
          alignEnd: alignEnd,
          safe: safe,
          keepAnchorVisible: keepAnchorVisible,
        ),
        child: Builder(builder: builder),
      );
    },
  );
}

void closeNoteEditorPopover(BuildContext context, [Object? value]) =>
    Navigator.of(context).pop(value);

class _NotePopoverLayout extends SingleChildLayoutDelegate {
  const _NotePopoverLayout({
    required this.anchor,
    required this.gap,
    required this.alignEnd,
    required this.safe,
    required this.keepAnchorVisible,
  });

  final Rect anchor;
  final double gap;
  final bool alignEnd;
  final EdgeInsets safe;
  final bool keepAnchorVisible;
  static const _margin = 8.0;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      BoxConstraints(
        maxWidth: math.max(
          0,
          math.min(360, constraints.maxWidth - safe.horizontal - 2 * _margin),
        ),
        maxHeight: math.max(
          0,
          keepAnchorVisible
              ? math.max(
                  anchor.top - gap - safe.top - _margin,
                  constraints.maxHeight -
                      safe.bottom -
                      _margin -
                      anchor.bottom -
                      gap,
                )
              : constraints.maxHeight - safe.vertical - 2 * _margin,
        ),
      );

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final minLeft = safe.left + _margin;
    final minTop = safe.top + _margin;
    final bottom = size.height - safe.bottom - _margin;
    final maxLeft = math.max(
      minLeft,
      size.width - safe.right - childSize.width - _margin,
    );
    final left = (alignEnd ? anchor.right - childSize.width : anchor.left)
        .clamp(minLeft, maxLeft);
    var top = math.max(minTop, anchor.bottom + gap);
    if (top + childSize.height > bottom) {
      final above = anchor.top - gap - childSize.height;
      top = above.clamp(minTop, math.max(minTop, bottom - childSize.height));
    }
    return Offset(left, top);
  }

  @override
  bool shouldRelayout(covariant _NotePopoverLayout oldDelegate) =>
      oldDelegate.anchor != anchor ||
      oldDelegate.gap != gap ||
      oldDelegate.alignEnd != alignEnd ||
      oldDelegate.safe != safe ||
      oldDelegate.keepAnchorVisible != keepAnchorVisible;
}

class NoteEditorMenuPanel extends StatelessWidget {
  const NoteEditorMenuPanel({
    super.key,
    required this.children,
    this.width = 320,
    this.maxHeight = 430,
  });

  final List<Widget> children;
  final double width;
  final double maxHeight;

  @override
  Widget build(BuildContext context) => Container(
    constraints: BoxConstraints(maxWidth: width, maxHeight: maxHeight),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(14),
      border: Border.all(color: noteEditorDivider),
      boxShadow: const [
        BoxShadow(
          color: Color(0x1F000000),
          blurRadius: 24,
          offset: Offset(0, 8),
        ),
      ],
    ),
    child: Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(14),
      clipBehavior: Clip.antiAlias,
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: children,
        ),
      ),
    ),
  );
}

class NoteEditorMenuSection extends StatelessWidget {
  const NoteEditorMenuSection(this.label, {super.key});

  final String label;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(14, 8, 14, 4),
    child: Text(
      label,
      style: const TextStyle(color: noteEditorMuted, fontSize: 13),
    ),
  );
}

class NoteEditorMenuDivider extends StatelessWidget {
  const NoteEditorMenuDivider({super.key});

  @override
  Widget build(BuildContext context) => const Padding(
    padding: EdgeInsets.symmetric(vertical: 6),
    child: Divider(height: 1, color: noteEditorDivider),
  );
}

class NoteEditorMenuItem extends StatelessWidget {
  const NoteEditorMenuItem({
    super.key,
    required this.label,
    this.icon,
    this.hint,
    this.trailing,
    this.selected = false,
    this.enabled = true,
    this.danger = false,
    this.onTap,
  });

  final String label;
  final IconData? icon;
  final String? hint;
  final Widget? trailing;
  final bool selected;
  final bool enabled;
  final bool danger;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final color = !enabled
        ? noteEditorMuted.withValues(alpha: .55)
        : danger
        ? noteEditorDanger
        : noteEditorInk;
    return Semantics(
      button: true,
      enabled: enabled,
      selected: selected,
      label: label,
      hint: hint,
      child: NoteEditorPressable(
        onTap: enabled && onTap != null ? (_) => onTap!() : null,
        shape: const RoundedRectangleBorder(),
        child: Container(
          constraints: const BoxConstraints(minHeight: 48),
          color: selected ? noteEditorMenuHighlight : null,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
          child: Row(
            children: [
              if (icon != null) ...[
                Icon(icon, size: 18, color: color),
                const SizedBox(width: 10),
              ],
              if (hint == null)
                Expanded(
                  child: Text(
                    label,
                    style: TextStyle(fontSize: 15, color: color),
                  ),
                )
              else
                Flexible(
                  child: Text(
                    label,
                    style: TextStyle(fontSize: 15, color: color),
                  ),
                ),
              if (hint != null) ...[
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    hint!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 13,
                      color: noteEditorMuted,
                    ),
                  ),
                ),
              ],
              ?trailing,
            ],
          ),
        ),
      ),
    );
  }
}

/// Momentary press feedback, with the shadow held while an anchored surface
/// is open. The dialog route itself consumes outside taps.
class NoteEditorPressable extends StatefulWidget {
  const NoteEditorPressable({
    super.key,
    required this.child,
    required this.onTap,
    this.onTapWhenOpen,
    this.label,
    this.targetSize = 48,
    this.persistent = false,
    this.shape = const StadiumBorder(),
    this.pressedColor = noteEditorMenuHighlight,
  });

  final Widget child;
  final FutureOr<void> Function(BuildContext)? onTap;
  final VoidCallback? onTapWhenOpen;
  final String? label;
  final double targetSize;
  final bool persistent;
  final ShapeBorder shape;
  final Color pressedColor;

  @override
  State<NoteEditorPressable> createState() => _NoteEditorPressableState();
}

class _NoteEditorPressableState extends State<NoteEditorPressable> {
  bool _pressed = false;
  bool _open = false;

  Future<void> _activate() async {
    final action = widget.onTap;
    if (action == null || _open) return;
    final keepPressed = widget.persistent;
    if (keepPressed) setState(() => _open = true);
    try {
      await action(context);
    } finally {
      if (mounted && keepPressed) setState(() => _open = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final pressed = _pressed || _open;
    final child = Material(
      animationDuration: Duration.zero,
      color: pressed ? widget.pressedColor : Colors.transparent,
      shape: widget.shape,
      elevation: pressed ? 2 : 0,
      shadowColor: const Color(0x50000000),
      child: InkWell(
        customBorder: widget.shape,
        splashFactory: NoSplash.splashFactory,
        highlightColor: Colors.transparent,
        onHighlightChanged: (pressed) => setState(() => _pressed = pressed),
        onTap: _open
            ? widget.onTapWhenOpen
            : widget.onTap == null
            ? null
            : _activate,
        child: widget.label == null
            ? widget.child
            : SizedBox(
                width: widget.targetSize,
                height: widget.targetSize,
                child: Center(child: widget.child),
              ),
      ),
    );
    final label = widget.label;
    return label == null ? child : Tooltip(message: label, child: child);
  }
}

class NoteEditorTextButton extends StatelessWidget {
  const NoteEditorTextButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.fill,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final Color? fill;

  @override
  Widget build(BuildContext context) {
    final foreground = onPressed == null
        ? noteEditorMuted
        : fill == null
        ? noteEditorInk
        : Colors.white;
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(9),
    );
    return Material(
      color: fill ?? Colors.transparent,
      shape: shape,
      child: NoteEditorPressable(
        shape: shape,
        pressedColor: fill == null
            ? noteEditorMenuHighlight
            : Color.alphaBlend(Colors.black12, fill!),
        onTap: onPressed == null ? null : (_) => onPressed!(),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (icon != null) ...[
                  Icon(icon, size: 16, color: foreground),
                  const SizedBox(width: 5),
                ],
                Flexible(
                  child: Text(
                    label,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: foreground,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Dashed rounded frame of an empty block, matching the reference recording.
class NoteEditorDashedFrame extends StatelessWidget {
  const NoteEditorDashedFrame({
    super.key,
    required this.child,
    this.radius = 12,
    this.color = noteEditorFrameBorder,
    this.fill = noteEditorBlockFill,
  });

  final Widget child;
  final double radius;
  final Color color;
  final Color fill;

  @override
  Widget build(BuildContext context) => CustomPaint(
    painter: _DashedRoundedPainter(radius: radius, color: color, fill: fill),
    child: child,
  );
}

class _DashedRoundedPainter extends CustomPainter {
  const _DashedRoundedPainter({
    required this.radius,
    required this.color,
    required this.fill,
  });

  final double radius;
  final Color color;
  final Color fill;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final rrect = RRect.fromRectAndRadius(
      rect.deflate(0.5),
      Radius.circular(radius),
    );
    canvas.drawRRect(rrect, Paint()..color = fill);
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    final path = Path()..addRRect(rrect);
    for (final metric in path.computeMetrics()) {
      var distance = 0.0;
      while (distance < metric.length) {
        canvas.drawPath(
          metric.extractPath(distance, math.min(distance + 5, metric.length)),
          stroke,
        );
        distance += 9;
      }
    }
  }

  @override
  bool shouldRepaint(covariant _DashedRoundedPainter oldDelegate) =>
      oldDelegate.radius != radius ||
      oldDelegate.color != color ||
      oldDelegate.fill != fill;
}
