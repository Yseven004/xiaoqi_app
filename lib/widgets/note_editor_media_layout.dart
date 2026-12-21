import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart'
    show DragStartBehavior, kDoubleTapSlop, kDoubleTapTimeout;
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart' show CustomSemanticsAction;
import 'package:flutter_quill/flutter_quill.dart' as quill;
import 'package:flutter_quill/quill_delta.dart';

import '../models/note_editor_document.dart';
import '../features/capabilities/data/capability_cloud_sync.dart';
import 'companion_annotation_sheet.dart' show guardPrivateAnnotationContent;
import 'media_outline.dart';
import 'note_editor_host.dart';
import 'note_editor_selection.dart';

/// Resolve the current offset at drop time, after any intervening text edits.
class NoteMediaDrag {
  NoteMediaDrag(this.offset, this._frameSize);
  final int? Function() offset;
  final Size _frameSize;
  Offset _grab = Offset.zero;

  Offset anchor(Draggable<Object> source,BuildContext context,Offset position) =>
      _grab=childDragAnchorStrategy(source,context,position);

  double get frameWidth => _frameSize.width;

  Offset pointerAt(Offset feedbackOrigin) => feedbackOrigin + _grab;

  Offset frameCenterAt(Offset feedbackOrigin) =>
      feedbackOrigin + _frameSize.center(Offset.zero);
}

/// Crops the artwork of media with controls overlaid in the visible viewport.
class NoteMediaViewport extends InheritedWidget {
  const NoteMediaViewport({
    super.key,
    required this.editable,
    required this.fullHeight,
    required this.cropTop,
    required super.child,
  });

  final bool editable;
  final double fullHeight;
  final double cropTop;

  static NoteMediaViewport? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<NoteMediaViewport>();

  Widget cropArtwork(Widget artwork) =>
      _cropMediaArtwork(artwork, fullHeight, cropTop);

  @override
  bool updateShouldNotify(NoteMediaViewport oldWidget) =>
      editable != oldWidget.editable ||
      fullHeight != oldWidget.fullHeight ||
      cropTop != oldWidget.cropTop;
}

Widget _cropMediaArtwork(Widget artwork, double fullHeight, double cropTop) =>
    ClipRect(
      child: OverflowBox(
        alignment: Alignment.topCenter,
        minHeight: fullHeight,
        maxHeight: fullHeight,
        child: Transform.translate(
          offset: Offset(0, -cropTop * fullHeight),
          child: artwork,
        ),
      ),
    );

enum _MediaEdge { left, right, top, bottom }

typedef _MediaGeometry = ({Size full, double cropTop, double cropBottom});

extension on _MediaGeometry {
  double get visibleFraction => 1 - cropTop - cropBottom;

  Size get visible => Size(full.width, full.height * visibleFraction);
}

/// Supplies the exact picture plane to the frame after decoding the media.
/// The same plane can be painted in the drag overlay without duplicating an
/// interactive player, platform view, or focused field.
class NoteMediaContent extends StatelessWidget {
  const NoteMediaContent({
    super.key,
    required this.aspect,
    required this.artwork,
    this.onPreview,
    required this.child,
  });

  final double aspect;
  final WidgetBuilder artwork;
  final VoidCallback? onPreview;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    context.findAncestorStateOfType<_NoteMediaLayoutState>()?._content(this);
    return child;
  }
}

/// EditableText resolves its overridable key actions by widget ancestry even
/// when focus is isolated. Keep Quill's document delete from overriding the
/// nested field's own deletion and selection update.
class _UseFieldDelete<T extends DirectionalTextEditingIntent>
    extends ContextAction<T> {
  @override
  bool get isActionEnabled => callingAction?.isActionEnabled ?? false;

  @override
  Object? invoke(T intent, [BuildContext? context]) {
    final action = callingAction;
    if (action is ContextAction<T>) return action.invoke(intent, context);
    return action?.invoke(intent);
  }
}

Future<void> showNoteMediaPreview(
  BuildContext context, {
  required double aspect,
  required WidgetBuilder artwork,
  Widget? toolbar,
  int? accountRevision,
}) {
  final revision =
      accountRevision ??
      CapabilityCloudSync.instance.emailSessionRevision.value;
  if (revision != CapabilityCloudSync.instance.emailSessionRevision.value) {
    return Future<void>.value();
  }
  return Navigator.of(context).push<void>(
    MaterialPageRoute(
      builder: (context) => guardPrivateAnnotationContent(
        revision,
        Scaffold(
          backgroundColor: Colors.white,
          appBar: AppBar(
            backgroundColor: Colors.white,
            surfaceTintColor: Colors.transparent,
            leading: const CloseButton(),
            title: const Text('预览'),
            actions: [?toolbar],
          ),
          body: SafeArea(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final width = math.min(
                  constraints.maxWidth,
                  constraints.maxHeight * aspect,
                );
                return InteractiveViewer(
                  maxScale: 5,
                  child: Center(
                    child: SizedBox(
                      width: width,
                      height: width / aspect,
                      child: artwork(context),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ),
    ),
  );
}

/// An input or action inside the media surface owns its tap independently of
/// the resize and drag controls on the outer frame.
class NoteMediaControlRegion extends StatelessWidget {
  const NoteMediaControlRegion({super.key, required this.child});

  final Widget child;

  static void clearFrameSelection(
    BuildContext context, {
    bool leaveInput = false,
  }) {
    final layout = context.findAncestorStateOfType<_NoteMediaLayoutState>();
    layout?._deselect();
    if (leaveInput) layout?.widget.host.onLeaveInput?.call();
  }

  @override
  Widget build(BuildContext context) => TapRegion(
    onTapInside: (_) => clearFrameSelection(context),
    child: GestureDetector(
      behavior: HitTestBehavior.translucent,
      // A held playback or edit control still belongs to the control.
      onLongPress: () {},
      child: child,
    ),
  );
}

class NoteMediaLayout extends StatefulWidget {
  const NoteMediaLayout({
    super.key,
    required this.host,
    this.blockId,
    required this.embed,
    required this.layout,
    this.mediaAlignment,
    this.mediaCropTop,
    this.mediaCropBottom,
    required this.placeholder,
    required this.video,
    this.separateArtworkCrop = false,
    required this.offset,
    this.contentIdentity,
    required this.child,
  });

  final NoteEditorBlockHost host;
  final String? blockId;
  final quill.EmbedContext embed;
  final Object? layout;
  final Object? mediaAlignment;
  final Object? mediaCropTop;
  final Object? mediaCropBottom;
  final bool placeholder;
  final bool video;
  final bool separateArtworkCrop;
  final int? Function() offset;
  final Object? contentIdentity;
  final Widget child;

  @override
  State<NoteMediaLayout> createState() => _NoteMediaLayoutState();
}

class _NoteMediaLayoutState extends State<NoteMediaLayout>
    with WidgetsBindingObserver {
  // Quill may retain the embed widget when its payload alone changes.
  // Read the committed node so the frame does not snap back on pointer-up.
  Map? get _livePayload {
    final controller = widget.embed.controller;
    final at = widget.offset();
    if (at != null && at >= 0 && at < controller.document.length - 1) {
      final node = controller.queryNode(at);
      if (node is quill.Embed) {
        final data = noteEmbed(node.value.toJson()).value;
        if (data is Map) return data;
      }
    }
    return null;
  }

  Map get layout {
    final payload = _livePayload;
    final data = payload == null ? widget.layout : payload['layout'];
    return data is Map ? data : const {};
  }

  String get savedText => layout['text'] is String ? layout['text'] : '';
  late final _text = TextEditingController(text: savedText);
  final _sideFocus = FocusNode();
  late final _selectionHandles = NoteEditorSelectionHandles(
    groupId: _sideFocus,
  );
  _MediaGeometry? _dragGeometry;
  Size? _renderedSize;
  ({_MediaGeometry geometry, Offset pointer})? _resizeStart;
  bool _dirtyText = false;
  bool _selected = false;
  bool _moving = false;
  bool _sideKeyboardVisible = false;
  Timer? _previewTapTimeout;
  Offset? _previewTapPosition;
  NoteMediaContent? _mediaContent;
  bool _contentLayoutPending = false;
  late final int _accountRevision;

  void _content(NoteMediaContent content) {
    if (!content.aspect.isFinite || content.aspect <= 0) return;
    final previous = _mediaContent;
    _mediaContent = content;
    if (previous?.aspect == content.aspect &&
        (previous?.onPreview == null) == (content.onPreview == null)) {
      return;
    }
    if (_contentLayoutPending) return;
    _contentLayoutPending = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _contentLayoutPending = false;
      if (mounted) setState(() {});
    });
  }

  @override
  void initState() {
    super.initState();
    _accountRevision = CapabilityCloudSync.instance.emailSessionRevision.value;
    WidgetsBinding.instance.addObserver(this);
    widget.host.commits.add(_commitText);
    if (widget.blockId case final String id when !widget.host.readOnly) {
      widget.host.commits.registerMedia(id, _capture);
    }
    _sideFocus.addListener(_focusChanged);
  }

  @override
  void didUpdateWidget(NoteMediaLayout old) {
    super.didUpdateWidget(old);
    if (old.contentIdentity != widget.contentIdentity) {
      _clearPreviewTap();
      _mediaContent = null;
    }
    if (old.host.commits != widget.host.commits ||
        old.blockId != widget.blockId ||
        old.host.readOnly != widget.host.readOnly) {
      if (old.blockId case final id?) {
        old.host.commits.unregisterMedia(id, _capture);
      }
      if (widget.blockId case final id? when !widget.host.readOnly) {
        widget.host.commits.registerMedia(id, _capture);
      }
    }
    if (old.host.commits != widget.host.commits) {
      old.host.commits.remove(_commitText);
      widget.host.commits.add(_commitText);
    }
    if (!_dirtyText && savedText != _text.text) _text.text = savedText;
  }

  @override
  void dispose() {
    _clearPreviewTap();
    if (_selected) widget.host.onMediaFrameSelection?.call(this, false);
    WidgetsBinding.instance.removeObserver(this);
    if (widget.blockId case final id?) {
      widget.host.commits.unregisterMedia(id, _capture);
    }
    widget.host.commits.remove(_commitText);
    _sideFocus.dispose();
    _text.dispose();
    super.dispose();
  }

  @override
  void didChangeMetrics() {
    final visible = View.of(context).viewInsets.bottom > 0;
    if (_sideFocus.hasFocus &&
        _sideKeyboardVisible &&
        !visible &&
        _text.text.isEmpty) {
      _sideFocus.unfocus();
    }
    _sideKeyboardVisible = visible;
  }

  void _focusChanged() {
    if (_sideFocus.hasFocus) {
      _sideKeyboardVisible = View.of(context).viewInsets.bottom > 0;
    } else {
      _commitText();
    }
    widget.host.onSideFocus?.call(
      _sideFocus.hasFocus
          ? (
              group: _sideFocus,
              style: layout['textStyle'] as String? ?? 'plain',
              format: (value) {
                if (mounted) _write({'textStyle': value});
              },
            )
          : null,
    );
  }

  void _commitText() {
    if (!_dirtyText) return;
    _dirtyText = false;
    _write({'text': _text.text});
  }

  void _write(
    Map<String, dynamic> patch, {
    Map<String, dynamic> media = const {},
  }) {
    final controller = widget.embed.controller;
    final offset = widget.offset();
    if (!mounted ||
        widget.host.readOnly ||
        offset == null ||
        offset >= controller.document.length - 1) {
      return;
    }
    final node = controller.queryNode(offset);
    if (node is! quill.Embed) return;
    final original = {'insert': node.value.toJson()};
    final value = noteEmbed(original['insert'] as Map).value;
    final current = value is Map ? value['layout'] : null;
    final updated = withNoteMediaFields(original, {
      ...media,
      if (patch.isNotEmpty)
        'layout': {if (current is Map) ...current, ...patch},
    });
    final ignored = controller.ignoreFocusOnTextChange;
    controller.ignoreFocusOnTextChange = true;
    try {
      controller.compose(
        Delta()
          ..retain(offset)
          ..insert(updated['insert'])
          ..delete(1),
        controller.selection,
        quill.ChangeSource.local,
      );
      if (mounted) setState(() {});
    } finally {
      controller.ignoreFocusOnTextChange = ignored;
    }
  }

  double? _positiveDimension(Object? number) {
    return number is num && number.isFinite && number > 0
        ? number.toDouble()
        : null;
  }

  Size _fullSize(double room, double minWidth, double minHeight) {
    final geometry = layout;
    final storedWidth = _positiveDimension(geometry['width']);
    final storedAspect = _positiveDimension(geometry['aspect']);
    final automatic = storedWidth == null || geometry['automaticSize'] == true;
    final preferredWidth = (storedWidth ?? room).clamp(minWidth, room);
    final defaultAspect = widget.video ? 16 / 9 : 4 / 3;
    if (widget.placeholder) {
      return Size(
        automatic ? room : preferredWidth,
        (!automatic && storedAspect != null
                ? storedWidth / storedAspect
                : compactNoteEditor(context)
                ? 122.0
                : 152.0)
            .clamp(minHeight, math.max(720.0, minHeight)),
      );
    }
    final frameAspect = storedAspect ?? _mediaContent?.aspect ?? defaultAspect;
    final aspect =
        _mediaContent?.aspect ?? (automatic ? defaultAspect : frameAspect);
    if (automatic) {
      // Size against the editor before the keyboard opens so typing alongside
      // a media block does not shrink it or change the surrounding layout.
      final readingHeight = math.max(
        1.0,
        MediaQuery.sizeOf(context).height -
            MediaQuery.viewPaddingOf(context).vertical -
            2 * kToolbarHeight,
      );
      final heightLimit = math.min(
        720.0,
        readingHeight * (aspect < 1 ? .5 : .85),
      );
      final width = math.min(room * .85, heightLimit * aspect);
      return Size(width, width / aspect);
    }
    // Preserve an authored or older saved footprint and fit the actual media
    // inside it when the source ratio differs from the saved canvas ratio.
    final heightLimit = math.min(720.0, storedWidth / frameAspect);
    final width = math.min(preferredWidth, heightLimit * aspect);
    return Size(width, width / aspect);
  }

  double get _minimumVisibleHeight => widget.video ? 112 : 56;

  double _cropLimit(Size full) =>
      math.max(0.0, 1 - _minimumVisibleHeight / full.height);

  _MediaGeometry _boundedCrop(Size full, double top, double bottom) {
    final limit = _cropLimit(full);
    final cropTop = top.clamp(0.0, limit);
    return (
      full: full,
      cropTop: cropTop,
      cropBottom: bottom.clamp(0.0, limit - cropTop),
    );
  }

  _MediaGeometry _geometry(double room, double minWidth, double minHeight) {
    final full = _fullSize(room, minWidth, minHeight);
    if (widget.placeholder) return (full: full, cropTop: 0, cropBottom: 0);
    final payload = _livePayload;
    final top = payload == null ? widget.mediaCropTop : payload['mediaCropTop'];
    final bottom = payload == null
        ? widget.mediaCropBottom
        : payload['mediaCropBottom'];
    return _boundedCrop(
      full,
      _positiveDimension(top) ?? 0,
      _positiveDimension(bottom) ?? 0,
    );
  }

  _MediaGeometry _fitResizePreview(_MediaGeometry pending, double room) {
    if (pending.full.width <= room) return pending;
    if (widget.placeholder) {
      return (full: Size(room, pending.full.height), cropTop: 0, cropBottom: 0);
    }
    return _boundedCrop(
      Size(room, room / pending.full.aspectRatio),
      pending.cropTop,
      pending.cropBottom,
    );
  }

  _MediaGeometry _resize(
    _MediaGeometry from,
    _MediaEdge edge,
    Offset delta,
    double room,
    double minWidth,
    double minHeight,
    bool centered,
  ) {
    final horizontal = edge == _MediaEdge.left || edge == _MediaEdge.right;
    if (widget.placeholder) {
      final widthDelta = edge == _MediaEdge.left ? -delta.dx : delta.dx;
      final heightDelta = edge == _MediaEdge.top ? -delta.dy : delta.dy;
      return (
        full: Size(
          horizontal
              ? (from.full.width + widthDelta * (centered ? 2 : 1)).clamp(
                  minWidth,
                  room,
                )
              : from.full.width,
          horizontal
              ? from.full.height
              : (from.full.height + heightDelta).clamp(
                  minHeight,
                  math.max(720.0, minHeight),
                ),
        ),
        cropTop: 0,
        cropBottom: 0,
      );
    }
    if (horizontal) {
      final aspect = from.full.aspectRatio;
      final amount = edge == _MediaEdge.left ? -delta.dx : delta.dx;
      final maximum = math.min(room, 720.0 * aspect);
      final minimum = math.max(
        minWidth,
        _minimumVisibleHeight * aspect / from.visibleFraction,
      );
      final width = (from.full.width + amount * (centered ? 2 : 1))
          .clamp(math.min(from.full.width, math.min(minimum, maximum)), maximum)
          .toDouble();
      return (
        full: Size(width, width / aspect),
        cropTop: from.cropTop,
        cropBottom: from.cropBottom,
      );
    }
    final limit = _cropLimit(from.full);
    final trimTop = edge == _MediaEdge.top;
    return (
      full: from.full,
      cropTop: trimTop
          ? (from.cropTop + delta.dy / from.full.height).clamp(
              0.0,
              limit - from.cropBottom,
            )
          : from.cropTop,
      cropBottom: trimTop
          ? from.cropBottom
          : (from.cropBottom - delta.dy / from.full.height).clamp(
              0.0,
              limit - from.cropTop,
            ),
    );
  }

  void _capture() {
    final size = _renderedSize;
    if (size == null || !widget.placeholder) return;
    final geometry = layout;
    if (_positiveDimension(geometry['width']) != null &&
        geometry['automaticSize'] != true) {
      return;
    }
    if (geometry['width'] != size.width ||
        geometry['aspect'] != size.aspectRatio) {
      // Generation still needs the prompt canvas dimensions. A capture leaves
      // the placeholder automatic so it doesn't constrain the ready artwork.
      _write({
        'width': size.width,
        'aspect': size.aspectRatio,
        'automaticSize': true,
      });
    }
  }

  void _commitGeometry(_MediaGeometry before, _MediaGeometry after) {
    if (before == after) return;
    _write(
      {
        if (before.full != after.full) ...{
          'width': after.full.width,
          'aspect': after.full.aspectRatio,
          'automaticSize': false,
        },
      },
      media: {
        if (before.cropTop != after.cropTop) 'mediaCropTop': after.cropTop,
        if (before.cropBottom != after.cropBottom)
          'mediaCropBottom': after.cropBottom,
      },
    );
  }

  void _deselect() {
    _clearPreviewTap();
    if (_selected && _resizeStart == null && !_moving) {
      setState(() => _selected = false);
      widget.host.onMediaFrameSelection?.call(this, false);
    }
  }

  void _clearPreviewTap() {
    _previewTapTimeout?.cancel();
    _previewTapTimeout = null;
    _previewTapPosition = null;
  }

  void _tapFrame(TapUpDetails details, VoidCallback? preview) {
    if (preview != null) {
      final previous = _previewTapPosition;
      if (previous != null &&
          (previous - details.globalPosition).distance <= kDoubleTapSlop) {
        widget.host.onLeaveInput?.call();
        _deselect();
        preview();
        return;
      }
      // A preview double tap must not hold Quill's tap arena or delay the
      // first tap from immediately showing the media frame handles.
      _clearPreviewTap();
      _previewTapPosition = details.globalPosition;
      _previewTapTimeout = Timer(kDoubleTapTimeout, _clearPreviewTap);
    }
    if (!widget.host.readOnly) _selectFrame();
  }

  void _selectFrame() {
    widget.host.onLeaveInput?.call();
    if (!_selected) {
      setState(() => _selected = true);
      widget.host.onMediaFrameSelection?.call(this, true);
    }
  }

  void _placeCaret(bool atStart) {
    final at = widget.offset();
    if (at == null) return;
    _deselect();
    widget.host.onMediaCaret?.call(at, atStart);
  }

  Widget _sideText(double height) {
    final style = TextStyle(
      fontSize: switch (layout['textStyle']) {
        'h1' => noteHeadingOneSize,
        'h2' => noteHeadingTwoSize,
        'h3' => noteHeadingThreeSize,
        _ => noteBodySize,
      },
      fontWeight: switch (layout['textStyle']) {
        'h1' => FontWeight.w700,
        'h2' || 'h3' => FontWeight.w600,
        _ => FontWeight.w400,
      },
      color: noteEditorInk,
      height: 1.55,
    );
    if (widget.host.readOnly) return Text(savedText, style: style);
    return ConstrainedBox(
      constraints: BoxConstraints(minHeight: height),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => _sideFocus.requestFocus(),
        child: Align(
          alignment: Alignment.topLeft,
          child: TextField(
            key: const ValueKey('media-side-text'),
            groupId: _sideFocus,
            selectionControls: _selectionHandles,
            contextMenuBuilder: noteEditorFieldMenu,
            focusNode: _sideFocus,
            controller: _text,
            maxLines: null,
            textInputAction: TextInputAction.newline,
            onTapOutside: (_) => _sideFocus.unfocus(),
            onChanged: (_) {
              _dirtyText = true;
              _commitText();
            },
            style: style,
            decoration: const InputDecoration(
              isCollapsed: true,
              border: InputBorder.none,
              semanticCounterText: '',
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final editable = !widget.host.readOnly;
    final textScale = MediaQuery.textScalerOf(context).scale(15) / 15;
    return NoteEditorEmbeddedTapRegion(
      isolateFocus: editable,
      child: Actions(
        actions: {
          DeleteCharacterIntent: _UseFieldDelete<DeleteCharacterIntent>(),
          DeleteToNextWordBoundaryIntent:
              _UseFieldDelete<DeleteToNextWordBoundaryIntent>(),
          DeleteToLineBreakIntent: _UseFieldDelete<DeleteToLineBreakIntent>(),
        },
        child: LayoutBuilder(
          builder: (context, constraints) {
            final gutter = noteEditorGutter(context);
            final room = constraints.maxWidth - 2 * gutter;
            if (!room.isFinite || room < 1) return const SizedBox.shrink();
            final minWidth = math.min(
              room,
              widget.placeholder
                  ? 200.0
                  : widget.video
                  ? 96.0
                  : 96.0 * math.min(_mediaContent?.aspect ?? 1.0, 1.0),
            );
            final minHeight =
                (compactNoteEditor(context) ? 122.0 : 124.0) +
                math.max(0.0, textScale - 1.0) * 96;
            final pending = _dragGeometry;
            final geometry = pending == null
                ? _geometry(room, minWidth, minHeight)
                : _fitResizePreview(pending, room);
            final size = geometry.visible;
            _renderedSize = size;
            final payload = _livePayload;
            final alignment = payload == null
                ? widget.mediaAlignment
                : payload['mediaAlignment'];
            final remaining = math.max(0.0, room - size.width);
            final leftRoom = switch (alignment) {
              'center' => remaining / 2,
              'right' => remaining,
              _ => 0.0,
            };
            final rightRoom = remaining - leftRoom;
            final frameLeft = gutter + leftRoom;
            final captionLeft = alignment == 'right' && leftRoom >= 80;
            final captionRight = alignment != 'right' && rightRoom >= 80;
            final active =
                widget.host.showMediaTools &&
                _selected &&
                widget.offset() != null;
            final drag = NoteMediaDrag(widget.offset, size);
            final media = _mediaContent;
            Widget measure(Widget child){
              final key=widget.host.measure;
              final offset=key==null?null:widget.offset();
              if(offset==null||key==null)return child;
              return RepaintBoundary(key:key('media/$offset'),child:child);
            }
            Widget crop(Widget child) => _cropMediaArtwork(
              child,
              geometry.full.height,
              geometry.cropTop,
            );
            final feedback = SizedBox(
              key: const ValueKey('media-drag-feedback'),
              width: size.width,
              height: size.height,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: media != null
                    ? guardPrivateAnnotationContent(
                        _accountRevision,
                        crop(Builder(builder: media.artwork)),
                      )
                    : const ColoredBox(
                        color: noteEditorBlockFill,
                        child: Center(
                          child: Icon(Icons.drag_indicator, size: 20),
                        ),
                      ),
              ),
            );
            const top = 4.0;
            const edgeInside = 6.0;
            const sideGap = 16.0;
            Widget grip(_MediaEdge edge, String label, Offset position) {
              final horizontal =
                  edge == _MediaEdge.left || edge == _MediaEdge.right;
              final leading = edge == _MediaEdge.left || edge == _MediaEdge.top;

              _MediaGeometry resize(_MediaGeometry start, Offset delta) =>
                  _resize(
                    start,
                    edge,
                    delta,
                    room,
                    minWidth,
                    minHeight,
                    alignment == 'center',
                  );

              void adjust(double amount) {
                final delta = amount * (leading ? -1 : 1);
                _commitGeometry(
                  geometry,
                  resize(
                    geometry,
                    Offset(horizontal ? delta : 0, horizontal ? 0 : delta),
                  ),
                );
              }

              // Give the grip room outside the artwork, but keep controls
              // and any adjacent caption available immediately next to it.
              final hasCaption = leading ? captionLeft : captionRight;
              final outside = hasCaption ? sideGap : 38.0;
              const inside = 10.0;
              final before = horizontal ? (leading ? outside : inside) : 24.0;
              final after = horizontal ? (leading ? inside : outside) : 24.0;
              final left = math.max(0.0, position.dx - before);
              final width =
                  math.min(constraints.maxWidth, position.dx + after) - left;
              final height = horizontal ? 48.0 : 32.0;
              final gripTop = edge == _MediaEdge.bottom
                  ? position.dy - inside
                  : math.max(0.0, position.dy - height / 2);
              final markWidth = horizontal ? 4.0 : 23.0;
              final markHeight = horizontal ? 23.0 : 4.0;
              return Positioned(
                left: left,
                top: gripTop,
                width: width,
                height: height,
                child: Semantics(
                  key: ValueKey('media-resize-${edge.name}'),
                  slider: true,
                  label: label,
                  onIncrease: () => adjust(24),
                  onDecrease: () => adjust(-24),
                  child: MouseRegion(
                    cursor: horizontal
                        ? SystemMouseCursors.resizeLeftRight
                        : SystemMouseCursors.resizeUpDown,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      dragStartBehavior: DragStartBehavior.down,
                      onPanStart: (d) {
                        _clearPreviewTap();
                        widget.host.onLeaveInput?.call();
                        _resizeStart = (
                          geometry: geometry,
                          pointer: d.globalPosition,
                        );
                      },
                      onPanUpdate: (d) {
                        final start = _resizeStart;
                        if (start == null) return;
                        final delta = d.globalPosition - start.pointer;
                        setState(
                          () => _dragGeometry = resize(start.geometry, delta),
                        );
                      },
                      onPanCancel: () => setState(() {
                        _resizeStart = null;
                        _dragGeometry = null;
                      }),
                      onPanEnd: (_) {
                        final before = _resizeStart?.geometry;
                        final after = _dragGeometry;
                        if (before != null && after != null) {
                          _commitGeometry(before, after);
                        }
                        setState(() {
                          _resizeStart = null;
                          _dragGeometry = null;
                        });
                      },
                      child: Stack(
                        clipBehavior: Clip.none,
                        children: [
                          Positioned(
                            left: position.dx - left - markWidth / 2,
                            top: position.dy - gripTop - markHeight / 2,
                            width: markWidth,
                            height: markHeight,
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                color: noteEditorSelection,
                                borderRadius: BorderRadius.circular(4),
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

            void step(bool down) {
              final at = widget.offset();
              if (at != null) widget.host.onStepMedia?.call(at, down);
            }

            final frame = Semantics(
              customSemanticsActions: editable && widget.host.showMediaTools
                  ? {
                      if (widget.host.onStepMedia != null) ...{
                        CustomSemanticsAction(label: '上移一段'): () => step(false),
                        CustomSemanticsAction(label: '下移一段'): () => step(true),
                      },
                      if (remaining > 0)
                        for (final (value, label) in const [
                          ('left', '媒体左对齐'),
                          ('center', '媒体居中'),
                          ('right', '媒体右对齐'),
                        ])
                          if ((alignment ?? 'left') != value)
                            CustomSemanticsAction(label: label): () =>
                                _write({}, media: {'mediaAlignment': value}),
                    }
                  : null,
              child: LongPressDraggable<NoteMediaDrag>(
                data: drag,
                maxSimultaneousDrags:
                    editable &&
                        widget.host.showMediaTools &&
                        widget.offset() != null
                    ? 1
                    : 0,
                dragAnchorStrategy: drag.anchor,
                onDragStarted: () {
                  _clearPreviewTap();
                  _selectFrame();
                  setState(() => _moving = true);
                },
                onDragEnd: (_) {
                  if (mounted) setState(() => _moving = false);
                },
                feedback: feedback,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTapUp: !editable && media?.onPreview == null
                      ? null
                      : (details) => _tapFrame(details, media?.onPreview),
                  child: Opacity(
                    // Keep the source and its controller mounted while the
                    // drag overlay paints the artwork at the same size.
                    opacity: _moving ? 0 : 1,
                    child: measure(SizedBox(
                      key: const ValueKey('media-surface'),
                      width: size.width,
                      height: size.height,
                      child: DecoratedBox(
                        position: DecorationPosition.foreground,
                        decoration: BoxDecoration(
                          border: active
                              ? Border.all(color: noteEditorSelection)
                              : widget.placeholder || widget.separateArtworkCrop
                              ? null
                              : mediaOutline,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: widget.placeholder
                              ? widget.child
                              : widget.video || widget.separateArtworkCrop
                              ? NoteMediaViewport(
                                  editable:
                                      editable && widget.host.showMediaTools,
                                  fullHeight: geometry.full.height,
                                  cropTop: geometry.cropTop,
                                  child: widget.child,
                                )
                              : crop(widget.child),
                        ),
                      ),
                    )),
                  ),
                ),
              ),
            );
            final selection = widget.host.selectedMedia;
            final caret = widget.host.mediaCaret;
            return TapRegion(
              groupId: this,
              onTapOutside: (_) => _deselect(),
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                excludeFromSemantics: true,
                onTap: !editable
                    ? null
                    : () {
                        _deselect();
                        widget.host.onLeaveInput?.call();
                      },
                child: Stack(
                  children: [
                    Padding(
                      padding: EdgeInsets.fromLTRB(
                        gutter,
                        top,
                        gutter,
                        noteBlockBottom(context),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              SizedBox(
                                width: leftRoom,
                                child: captionLeft
                                    ? Padding(
                                        padding: const EdgeInsets.only(
                                          right: sideGap,
                                        ),
                                        child: _sideText(size.height),
                                      )
                                    : null,
                              ),
                              frame,
                              SizedBox(
                                width: rightRoom,
                                child: captionRight
                                    ? Padding(
                                        padding: const EdgeInsets.only(
                                          left: sideGap,
                                        ),
                                        child: _sideText(size.height),
                                      )
                                    : null,
                              ),
                            ],
                          ),
                          if (!captionLeft &&
                              !captionRight &&
                              (_text.text.isNotEmpty || _sideFocus.hasFocus))
                            _sideText(0),
                        ],
                      ),
                    ),
                    if (editable && widget.host.onMediaCaret != null)
                      for (final atStart in [true, false])
                        Positioned(
                          left: atStart
                              ? frameLeft - (captionLeft ? sideGap : gutter)
                              : frameLeft + size.width - edgeInside,
                          top: top,
                          width:
                              ((atStart ? captionLeft : captionRight)
                                  ? sideGap
                                  : gutter) +
                              edgeInside,
                          height: size.height,
                          child: Semantics(
                            button: true,
                            label: atStart ? '在媒体前编辑正文' : '在媒体后编辑正文',
                            child: MouseRegion(
                              cursor: SystemMouseCursors.text,
                              child: GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onTap: () => _placeCaret(atStart),
                              ),
                            ),
                          ),
                        ),
                    if (selection != null || caret != null)
                      Positioned.fill(
                        child: IgnorePointer(
                          child: AnimatedBuilder(
                            animation: Listenable.merge([selection, caret]),
                            builder: (context, _) {
                              final at = widget.offset();
                              if (at == null) return const SizedBox.shrink();
                              final location = caret?.value;
                              return Stack(
                                children: [
                                  if (selection?.value == at)
                                    Positioned(
                                      left: frameLeft,
                                      top: top,
                                      width: size.width,
                                      height: size.height,
                                      child: const DecoratedBox(
                                        decoration: BoxDecoration(
                                          color: Color(0x301A73E8),
                                          borderRadius: BorderRadius.all(
                                            Radius.circular(8),
                                          ),
                                        ),
                                      ),
                                    )
                                  else if (location != null &&
                                      location.offset == at)
                                    Positioned(
                                      left: location.atStart
                                          ? frameLeft - 3
                                          : frameLeft + size.width + 1,
                                      top: top,
                                      width: 2,
                                      height: size.height,
                                      child: KeyedSubtree(
                                        key: widget.host.mediaCaretKey,
                                        child: ColoredBox(
                                          key: ValueKey(
                                            location.atStart
                                                ? 'media-caret-start'
                                                : 'media-caret-end',
                                          ),
                                          color:
                                              TextSelectionTheme.of(
                                                context,
                                              ).cursorColor ??
                                              noteEditorSelection,
                                        ),
                                      ),
                                    ),
                                ],
                              );
                            },
                          ),
                        ),
                      ),
                    if (active && !_moving) ...[
                      grip(
                        _MediaEdge.left,
                        '从左侧调整媒体宽度',
                        Offset(frameLeft, top + size.height / 2),
                      ),
                      grip(
                        _MediaEdge.right,
                        '调整媒体宽度',
                        Offset(frameLeft + size.width, top + size.height / 2),
                      ),
                      grip(
                        _MediaEdge.top,
                        '从上方调整媒体高度',
                        Offset(frameLeft + size.width / 2, top),
                      ),
                      grip(
                        _MediaEdge.bottom,
                        '调整媒体高度',
                        Offset(frameLeft + size.width / 2, top + size.height),
                      ),
                    ],
                    if (_dragGeometry != null)
                      Positioned(
                        top: 0,
                        left: frameLeft,
                        child: IgnorePointer(
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: noteEditorSelection,
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 1,
                              ),
                              child: Text(
                                '${size.width.round()} × ${size.height.round()}',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 11,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
