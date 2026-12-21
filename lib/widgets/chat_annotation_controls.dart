import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:gpt_markdown/gpt_markdown.dart';
import 'package:image_picker/image_picker.dart';

import '../models/chat_annotation.dart';
import '../models/home_chat_attachment.dart';
import 'annotation_editor_back.dart';
import 'annotation_sheet.dart';
import 'app_toast.dart';
import 'chat_annotated_markdown.dart';
import 'learning_controls.dart' show isLearningTablet;
import 'reply_markdown_theme.dart' show replyListItemBoundary;

/// Keep source links selectable, with an explicit blue independent of theme.
InlineSpan chatAnnotationLinkSpan(LinkBuildDetails link) {
  if (Uri.tryParse(link.url)?.scheme != 'xiaoqi-annotation') {
    return link.defaultSpan();
  }
  return link.defaultSpan(
    children: [
      TextSpan(
        text: link.label,
        style: link.style.copyWith(
          color: const Color(0xFF3B82F6),
          fontWeight: FontWeight.w600,
          decoration: TextDecoration.none,
        ),
      ),
    ],
  );
}

Widget chatAnnotationIcon(
  String name, {
  Color color = Colors.white,
  double size = 22,
}) => SvgPicture.asset(
  'assets/icons/chat_annotations/$name.svg',
  width: size,
  height: size,
  colorFilter: ColorFilter.mode(color, BlendMode.srcIn),
  excludeFromSemantics: true,
);

class ChatAnnotationPin extends StatelessWidget {
  const ChatAnnotationPin({
    required this.number,
    required this.onTap,
    super.key,
  });
  final int number;
  final VoidCallback onTap;

  // The SVG's anchor dot is at (20, 49), inside a 40 × 54 viewBox.
  static const textAnchor = Offset(24, 44.1);

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: '注释 $number',
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: SizedBox(
        width: 48,
        height: 54,
        child: Stack(
          alignment: Alignment.topCenter,
          children: [
            SvgPicture.asset(
              'assets/icons/chat_annotations/pin.svg',
              width: 36,
              height: 48.6,
            ),
            Positioned(
              top: 9,
              child: Text(
                '$number',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class ChatAnnotationInput extends StatelessWidget {
  const ChatAnnotationInput({
    required this.controller,
    required this.onSubmit,
    this.onDelete,
    this.optional = false,
    this.autofocus = false,
    this.focusNode,
    this.requireText = false,
    this.submitLabel = '确认评论',
    super.key,
  });
  final TextEditingController controller;
  final VoidCallback onSubmit;
  final VoidCallback? onDelete;
  final bool optional;
  final bool autofocus;
  final FocusNode? focusNode;
  final bool requireText;
  final String submitLabel;

  @override
  Widget build(BuildContext context) {
    final phone = !isLearningTablet(context);
    return Material(
      color: Colors.white,
      elevation: 3,
      shadowColor: const Color(0x22000000),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(28),
        side: const BorderSide(color: Color(0xFFE1E2E5)),
      ),
      child: Padding(
        padding: EdgeInsets.only(left: phone ? 12 : 18, right: phone ? 0 : 4),
        child: Row(
          children: [
            Expanded(
              child: TextField(
                controller: controller,
                focusNode: focusNode,
                autofocus: autofocus,
                minLines: 1,
                maxLines: 4,
                maxLength: 4000,
                textInputAction: TextInputAction.done,
                onSubmitted: (_) {
                  if (!requireText || controller.text.trim().isNotEmpty) {
                    onSubmit();
                  }
                },
                style: TextStyle(
                  color: const Color(0xFF282828),
                  fontSize: phone ? 13 : 15,
                ),
                decoration: InputDecoration(
                  border: InputBorder.none,
                  counterText: '',
                  hintText: optional ? '添加可选评论…' : '添加评论…',
                  isDense: phone,
                  contentPadding: EdgeInsets.symmetric(
                    vertical: phone ? 8 : 14,
                  ),
                ),
              ),
            ),
            if (onDelete != null)
              IconButton(
                tooltip: '删除这条注释',
                onPressed: onDelete,
                icon: SvgPicture.asset(
                  'assets/icons/chat_note_editor/trash.svg',
                  width: phone ? 16 : 19,
                  height: phone ? 16 : 19,
                ),
              ),
            ValueListenableBuilder<TextEditingValue>(
              valueListenable: controller,
              builder: (context, value, _) {
                final enabled = !requireText || value.text.trim().isNotEmpty;
                return IconButton(
                  tooltip: submitLabel,
                  onPressed: enabled ? onSubmit : null,
                  icon: Container(
                    width: phone ? 28 : 34,
                    height: phone ? 28 : 34,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: enabled
                          ? const Color(0xFF252525)
                          : const Color(0xFFB8B8B8),
                      shape: BoxShape.circle,
                    ),
                    child: chatAnnotationIcon(
                      'arrow-up',
                      size: phone ? 17 : 21,
                    ),
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

Future<String?> showChatAnnotationComment(
  BuildContext context, {
  required String initialText,
  required Offset anchor,
  Rect? Function()? resolveAnchor,
  ScrollPosition? scrollPosition,
  bool dockToKeyboard = false,
  bool requireText = true,
  String? quote,
  ValueChanged<VoidCallback>? onDismissReady,
  Widget Function(Widget)? guardContent,
  String submitLabel = '确认评论',
  bool keepDraftOnTapOutside = false,
}) async {
  if (quote != null && quote.trim().isNotEmpty) {
    final result = await showChatAnnotationComposer(
      context,
      initialText: initialText,
      quote: quote,
      resolveAnchor: resolveAnchor,
      scrollPosition: scrollPosition,
      onDismissReady: onDismissReady,
      guardContent: guardContent,
    );
    return result?.comment;
  }
  final result = Completer<String?>();
  void close(String? value) {
    if (!result.isCompleted) result.complete(value);
  }

  final overlay = Overlay.of(context, rootOverlay: true);
  final history = LocalHistoryEntry(
    impliesAppBarDismissal: false,
    onRemove: () => close(null),
  );
  ModalRoute.of(context)?.addLocalHistoryEntry(history);
  final editor = _ChatAnnotationCommentPopover(
    initialText: initialText,
    anchor: anchor,
    resolveAnchor: resolveAnchor,
    scrollPosition: scrollPosition,
    dockToKeyboard: dockToKeyboard,
    requireText: requireText,
    submitLabel: submitLabel,
    keepDraftOnTapOutside: keepDraftOnTapOutside,
    onClose: close,
  );
  final entry = OverlayEntry(
    builder: (context) =>
        Positioned.fill(child: guardContent?.call(editor) ?? editor),
  );
  overlay.insert(entry);
  onDismissReady?.call(() => close(null));
  try {
    return await result.future;
  } finally {
    history.remove();
    entry.remove();
    entry.dispose();
  }
}

typedef ChatAnnotationComposerResult = ({
  String comment,
  List<HomeChatAttachment> images,
});

Future<ChatAnnotationComposerResult?> showChatAnnotationComposer(
  BuildContext context, {
  required String initialText,
  required String quote,
  List<HomeChatAttachment> initialImages = const [],
  int imageLimit = ChatAnnotation.maxExplanationImages,
  Future<List<HomeChatAttachment>> Function(List<XFile> files, int limit)?
  onImportImages,
  ValueChanged<VoidCallback>? onDismissReady,
  Widget Function(Widget)? guardContent,
  Rect? Function()? resolveAnchor,
  ScrollPosition? scrollPosition,
}) => showAnnotationSheet<ChatAnnotationComposerResult>(
  context,
  editing: true,
  barrierDismissible: true,
  matchReferenceProportions: true,
  sheetAnimationStyle: AnimationStyle.noAnimation,
  resolveAnchor: resolveAnchor,
  scrollPosition: scrollPosition,
  builder: (context) {
    final composer = _TextAnnotationComposer(
      initialText: initialText,
      quote: quote,
      initialImages: initialImages,
      imageLimit: imageLimit,
      onImportImages: onImportImages,
      onDismissReady: onDismissReady,
      guardContent: guardContent,
    );
    return guardContent?.call(composer) ?? composer;
  },
);

class _TextAnnotationComposer extends StatefulWidget {
  const _TextAnnotationComposer({
    required this.initialText,
    required this.quote,
    required this.initialImages,
    required this.imageLimit,
    this.onImportImages,
    required this.onDismissReady,
    this.guardContent,
  });

  final String initialText;
  final String quote;
  final List<HomeChatAttachment> initialImages;
  final int imageLimit;
  final Future<List<HomeChatAttachment>> Function(List<XFile> files, int limit)?
  onImportImages;
  final ValueChanged<VoidCallback>? onDismissReady;
  final Widget Function(Widget)? guardContent;

  @override
  State<_TextAnnotationComposer> createState() =>
      _TextAnnotationComposerState();
}

class _TextAnnotationComposerState extends State<_TextAnnotationComposer> {
  final _textFieldKey = GlobalKey();
  late final _controller = TextEditingController(text: widget.initialText);
  late final _images = List<HomeChatAttachment>.of(widget.initialImages);
  bool _importingPhotos = false;

  int get _availableImages => widget.imageLimit - _images.length;

  Future<void> _pickImages() async {
    if (_importingPhotos) return;
    final importImages = widget.onImportImages;
    final available = _availableImages;
    if (importImages == null || available <= 0) return;
    setState(() => _importingPhotos = true);
    try {
      final files = await pickAnnotationImages(_textFieldKey);
      if (!mounted ||
          files.isEmpty ||
          ModalRoute.isCurrentOf(context) != true) {
        return;
      }
      final picked = await importImages(files, available);
      if (mounted) setState(() => _images.addAll(picked.take(available)));
    } catch (_) {
      if (mounted) AppToast.show(context, '图片添加失败，请重试');
    } finally {
      if (mounted) setState(() => _importingPhotos = false);
    }
  }

  @override
  void initState() {
    super.initState();
    widget.onDismissReady?.call(() {
      if (!mounted) return;
      final route = ModalRoute.of(context);
      if (route?.isActive == true) Navigator.of(context).removeRoute(route!);
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      AnnotationEditorBack(child: _composer());

  Widget _composer() => ColoredBox(
    color: _images.isEmpty ? Colors.white : const Color(0xFFF4F4F5),
    child: SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(
        annotationComposerInset,
        6,
        annotationComposerInset,
        0,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: _images.isEmpty
                ? CrossAxisAlignment.center
                : CrossAxisAlignment.end,
            children: [
              if (widget.onImportImages != null)
                TextFieldTapRegion(
                  child: IconButton(
                    tooltip: '添加解释图',
                    constraints: const BoxConstraints.tightFor(
                      width: annotationComposerActionSize,
                      height: annotationComposerActionSize,
                    ),
                    style: annotationComposerActionStyle,
                    padding: EdgeInsets.zero,
                    onPressed: _importingPhotos || _availableImages <= 0
                        ? null
                        : _pickImages,
                    icon: annotationAsset(
                      'assets/images/reading_task_plus.svg',
                      size: annotationPlusSize,
                      color: _importingPhotos || _availableImages <= 0
                          ? const Color(0xFF9B9DA1)
                          : const Color(0xFF252932),
                    ),
                  ),
                ),
              Expanded(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: _images.isEmpty
                        ? const Color(0xFFF4F4F5)
                        : Colors.white,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        AnnotationTextField(
                          key: _textFieldKey,
                          controller: _controller,
                        ),
                        if (_images.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: AnnotationThumbnails(
                              paths: _images
                                  .map((image) => image.path)
                                  .toList(),
                              guardContent: widget.guardContent,
                              onRemove: _importingPhotos
                                  ? null
                                  : (index) =>
                                        setState(() => _images.removeAt(index)),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
              ValueListenableBuilder(
                valueListenable: _controller,
                builder: (context, value, _) {
                  final comment = value.text.trim();
                  final canSubmit =
                      !_importingPhotos &&
                      (comment.isNotEmpty || _images.isNotEmpty);
                  return IconButton(
                    tooltip: '加入待发送注释',
                    constraints: const BoxConstraints.tightFor(
                      width: annotationComposerActionSize,
                      height: annotationComposerActionSize,
                    ),
                    style: annotationComposerActionStyle,
                    padding: EdgeInsets.zero,
                    onPressed: canSubmit
                        ? () => Navigator.pop(context, (
                            comment: comment,
                            images: List<HomeChatAttachment>.unmodifiable(
                              _images,
                            ),
                          ))
                        : null,
                    icon: DecoratedBox(
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: canSubmit
                            ? const Color(0xFF252525)
                            : const Color(0xFF777B83),
                      ),
                      child: SizedBox.square(
                        dimension: 36,
                        child: Center(
                          child: chatAnnotationIcon('arrow-up', size: 24),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ],
          ),
          Padding(
            padding: EdgeInsetsDirectional.only(
              start: widget.onImportImages == null ? 0 : annotationQuoteInset,
            ),
            child: AnnotationQuoteLine(
              widget.quote,
              guardContent: widget.guardContent,
            ),
          ),
        ],
      ),
    ),
  );
}

class _ChatAnnotationCommentPopover extends StatefulWidget {
  const _ChatAnnotationCommentPopover({
    required this.initialText,
    required this.anchor,
    required this.resolveAnchor,
    required this.scrollPosition,
    required this.dockToKeyboard,
    required this.requireText,
    required this.submitLabel,
    required this.keepDraftOnTapOutside,
    required this.onClose,
  });

  final String initialText;
  final Offset anchor;
  final Rect? Function()? resolveAnchor;
  final ScrollPosition? scrollPosition;
  final bool dockToKeyboard;
  final bool requireText;
  final String submitLabel;
  final bool keepDraftOnTapOutside;
  final ValueChanged<String?> onClose;

  @override
  State<_ChatAnnotationCommentPopover> createState() =>
      _ChatAnnotationCommentPopoverState();
}

class _ChatAnnotationCommentPopoverState
    extends State<_ChatAnnotationCommentPopover> {
  late final _controller = TextEditingController(text: widget.initialText);
  final _focus = FocusNode();
  final _fieldKey = GlobalKey();
  double _fieldHeight = 56;
  late Rect _anchor = Rect.fromLTWH(widget.anchor.dx, widget.anchor.dy, 0, 0);
  bool _scheduled = false;
  bool _keyboardWasVisible = false;

  @override
  void initState() {
    super.initState();
    widget.scrollPosition?.addListener(_onScroll);
  }

  void _onScroll() {
    if (mounted) setState(() {});
  }

  void _revealAnchor(double safeTop, double bottom) {
    if (_scheduled) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (!mounted) return;
      final height = _fieldKey.currentContext?.size?.height;
      if (height != null && (height - _fieldHeight).abs() > .5) {
        setState(() => _fieldHeight = height);
      }
      if (widget.dockToKeyboard) return;
      final anchor = widget.resolveAnchor?.call();
      if (widget.resolveAnchor != null && anchor == null) {
        widget.onClose(null);
        return;
      }
      if (anchor != null && anchor != _anchor) {
        setState(() => _anchor = anchor);
      }
      final position = widget.scrollPosition;
      if (anchor == null ||
          position == null ||
          !position.hasContentDimensions) {
        return;
      }
      final needed = anchor.bottom + 16 + (height ?? _fieldHeight) - bottom;
      final delta = needed > 0 ? needed : math.min(0.0, anchor.top - safeTop);
      final target = (position.pixels + delta)
          .clamp(position.minScrollExtent, position.maxScrollExtent)
          .toDouble();
      if ((target - position.pixels).abs() > .5) position.jumpTo(target);
    });
  }

  @override
  void dispose() {
    widget.scrollPosition?.removeListener(_onScroll);
    _focus.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final media = MediaQuery.of(context);
      if (media.viewInsets.bottom > 0) _keyboardWasVisible = true;
      if (widget.dockToKeyboard &&
          _keyboardWasVisible &&
          media.viewInsets.bottom == 0) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) widget.onClose(null);
        });
      }
      final safeTop = media.padding.top + 8;
      final bottom =
          constraints.maxHeight -
          math.max(media.viewInsets.bottom, media.padding.bottom);
      final width = math.max(0.0, constraints.maxWidth - 24);
      final fieldWidth = widget.dockToKeyboard
          ? width
          : math.min(width, isLearningTablet(context) ? 360.0 : 252.0);
      final origin =
          (Overlay.of(context, rootOverlay: true).context.findRenderObject()
                  as RenderBox)
              .localToGlobal(Offset.zero);
      final anchor = _anchor.bottomRight - origin;
      final left = (anchor.dx - fieldWidth / 2).clamp(
        12.0,
        math.max(12.0, constraints.maxWidth - fieldWidth - 12),
      );
      final preferredTop = math.max(safeTop, anchor.dy + 8);
      final latestTop = math.max(safeTop, bottom - _fieldHeight - 8);
      // Leave the pin readable if there is room above but not below it.
      final above =
          anchor.dy - ChatAnnotationPin.textAnchor.dy - _fieldHeight - 8;
      final anchorTop = preferredTop <= latestTop
          ? preferredTop
          : above >= safeTop && above <= latestTop
          ? above
          : latestTop;
      _revealAnchor(safeTop + origin.dy, bottom + origin.dy);
      return Stack(
        children: [
          Positioned(
            left: widget.dockToKeyboard ? 12 : left.toDouble(),
            top: widget.dockToKeyboard ? null : anchorTop,
            bottom: widget.dockToKeyboard
                ? math.max(media.viewInsets.bottom, media.padding.bottom) + 8
                : null,
            width: fieldWidth,
            child: TapRegion(
              onTapOutside: (_) {
                final draft = _controller.text.trim();
                widget.onClose(
                  widget.keepDraftOnTapOutside && draft.isNotEmpty
                      ? draft
                      : null,
                );
              },
              child: ChatAnnotationInput(
                key: _fieldKey,
                controller: _controller,
                focusNode: _focus,
                autofocus: widget.dockToKeyboard,
                requireText: widget.requireText,
                submitLabel: widget.submitLabel,
                optional: !widget.requireText,
                onSubmit: () {
                  final value = _controller.text.trim();
                  if (widget.requireText && value.isEmpty) return;
                  widget.onClose(value);
                },
              ),
            ),
          ),
        ],
      );
    },
  );
}

class ChatAnnotationTray extends StatelessWidget {
  final bool hasAttachments;
  const ChatAnnotationTray({
    this.hasAttachments = false,
    required this.annotations,
    required this.onTap,
    required this.onRemove,
    super.key,
  });
  final List<ChatAnnotation> annotations;
  final VoidCallback onTap;
  final VoidCallback onRemove;
  @override
  Widget build(BuildContext context) {
    final tablet = isLearningTablet(context);
    final ink = Theme.of(context).colorScheme.onSurface;
    final line = ink.withValues(alpha: .16);
    final height = math.max(
      tablet ? 34.0 : 30.0,
      MediaQuery.textScalerOf(context).scale(tablet ? 13 : 12) * 1.5 + 8,
    );
    final edge = hasAttachments ? Alignment.bottomLeft : Alignment.topLeft;
    final center = hasAttachments ? Alignment.bottomCenter : Alignment.topCenter;
    return Align(
      alignment: edge,
      widthFactor: 1,
      heightFactor: 1,
      child: SizedBox(
        height: math.max(48.0, height),
        child: Stack(
          alignment: edge,
          children: [
            Positioned(
              left: 0,
              right: 0,
              bottom: hasAttachments ? 0 : null,
              top: hasAttachments ? null : 0,
              height: height,
              child: DecoratedBox(
                decoration: ShapeDecoration(
                  shape: StadiumBorder(side: BorderSide(color: line)),
                ),
              ),
            ),
            Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: hasAttachments
                  ? CrossAxisAlignment.end
                  : CrossAxisAlignment.start,
              children: [
                InkWell(
                  onTap: onTap,
                  child: Container(
                    height: math.max(48.0, height),
                    alignment: center,
                    padding: const EdgeInsets.only(left: 11, right: 9),
                    child: SizedBox(
                      height: height,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          chatAnnotationIcon(
                            'comment',
                            color: ink,
                            size: tablet ? 15 : 14,
                          ),
                          const SizedBox(width: 5),
                          Text(
                            '${annotations.length} 条注释',
                            style: TextStyle(
                              color: ink,
                              fontSize: tablet ? 13 : 12,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                SizedBox(
                  height: height,
                  child: Center(
                    child: Container(width: 1, height: 14, color: line),
                  ),
                ),
                InkWell(
                  onTap: onRemove,
                  child: Tooltip(
                    message: '删除所有注释',
                    child: SizedBox(
                      width: 36,
                      height: math.max(48.0, height),
                      child: Align(
                        alignment: center,
                        child: SizedBox(
                          height: height,
                          child: Icon(Icons.close, size: 15, color: ink),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

Future<void> showChatAnnotationReview(
  BuildContext context, {
  required List<ChatAnnotation> annotations,
  ValueChanged<List<ChatAnnotation>>? onChanged,
  Future<String?> Function(BuildContext context, ChatAnnotation annotation)?
  onEditComment,
  Future<ChatAnnotation?> Function(
    BuildContext context,
    ChatAnnotation annotation,
  )?
  onEditAnnotation,
  List<HomeChatAttachment> Function()? explanationImages,
  Widget Function(Widget)? guardContent,
  ValueChanged<ChatAnnotation>? onLocate,
}) async {
  var current = List<ChatAnnotation>.of(annotations);
  FocusManager.instance.primaryFocus?.unfocus();
  final editable =
      onChanged != null && (onEditComment != null || onEditAnnotation != null);
  await showDialog<void>(
    context: context,
    builder: (dialogContext) {
      final review = StatefulBuilder(
        builder: (context, update) => Dialog(
          alignment: const Alignment(0, .35),
          backgroundColor: Colors.white,
          surfaceTintColor: Colors.transparent,
          insetPadding: EdgeInsets.zero,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
          ),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minWidth: MediaQuery.sizeOf(context).width,
              maxHeight: MediaQuery.sizeOf(context).height * .7,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 12, 8, 4),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          editable ? '待发送注释' : '已发送注释',
                          style: const TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: '关闭',
                        onPressed: () => Navigator.pop(dialogContext),
                        icon: SvgPicture.asset(
                          'assets/icons/chat_note_editor/x.svg',
                          width: 20,
                          height: 20,
                        ),
                      ),
                    ],
                  ),
                ),
                Flexible(
                  child: current.isEmpty
                      ? const Padding(
                          padding: EdgeInsets.all(24),
                          child: Text('暂无注释'),
                        )
                      : ListView.separated(
                          shrinkWrap: true,
                          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
                          itemCount: current.length,
                          separatorBuilder: (_, _) => const Divider(
                            height: 25,
                            color: Color(0xFFE0E0E0),
                          ),
                          itemBuilder: (context, index) {
                            final a = current[index];
                            Future<void> edit() async {
                              final ChatAnnotation? value;
                              if (onEditAnnotation != null) {
                                value = await onEditAnnotation(
                                  dialogContext,
                                  a,
                                );
                              } else {
                                final comment = await onEditComment!(
                                  dialogContext,
                                  a,
                                );
                                value = comment == null
                                    ? null
                                    : a.copyWith(comment: comment);
                              }
                              if (value == null || !context.mounted) return;
                              final edited = value;
                              update(
                                () => current = current
                                    .map((v) => v.id == a.id ? edited : v)
                                    .toList(),
                              );
                              onChanged!(current);
                            }

                            final attachedById = {
                              for (final image
                                  in explanationImages?.call() ??
                                      const <HomeChatAttachment>[])
                                image.id: image.path,
                            };
                            final paths = [
                              for (final id in a.explanationImageIds)
                                if (attachedById[id] case final path?) path,
                            ];

                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Expanded(
                                      child: InkWell(
                                        onTap: onLocate == null
                                            ? null
                                            : () {
                                                Navigator.pop(dialogContext);
                                                onLocate(a);
                                              },
                                        child: Padding(
                                          padding: const EdgeInsets.symmetric(
                                            vertical: 12,
                                          ),
                                          child: Text(
                                            '注释 ${index + 1}',
                                            style: const TextStyle(
                                              color: Color(0xFF3B82F6),
                                              fontSize: 16,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                    if (editable)
                                      IconButton(
                                        tooltip: '编辑评论',
                                        onPressed: edit,
                                        icon: SvgPicture.asset(
                                          'assets/images/home_message_edit.svg',
                                          width: 20,
                                          height: 20,
                                        ),
                                      ),
                                    if (editable)
                                      IconButton(
                                        tooltip: '移除注释',
                                        icon: SvgPicture.asset(
                                          'assets/icons/chat_note_editor/trash.svg',
                                          width: 20,
                                          height: 20,
                                        ),
                                        onPressed: () {
                                          update(
                                            () => current = current
                                                .where((v) => v.id != a.id)
                                                .toList(),
                                          );
                                          onChanged(current);
                                        },
                                      ),
                                  ],
                                ),
                                if (a.isImage)
                                  Text(
                                    '图片点位 · ${(a.x * 100).round()}%，${(a.y * 100).round()}%',
                                    style: const TextStyle(
                                      fontSize: 15,
                                      height: 1.5,
                                    ),
                                  )
                                else
                                  AnnotationQuoteLine(
                                    a.quote,
                                    guardContent: guardContent,
                                  ),
                                const SizedBox(height: 14),
                                const Text(
                                  '评论：',
                                  style: TextStyle(
                                    fontSize: 15,
                                    height: 1.5,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                InkWell(
                                  onTap: editable ? edit : null,
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 6,
                                    ),
                                    child: Text(
                                      a.comment.isEmpty
                                          ? (editable ? '添加可选评论…' : '未填写评论')
                                          : a.comment,
                                      style: const TextStyle(
                                        fontSize: 15,
                                        height: 1.5,
                                      ),
                                    ),
                                  ),
                                ),
                                if (paths.isNotEmpty)
                                  AnnotationThumbnails(
                                    paths: paths,
                                    guardContent: guardContent,
                                  ),
                              ],
                            );
                          },
                        ),
                ),
              ],
            ),
          ),
        ),
      );
      return Theme(
        data: annotationPanelTheme(dialogContext),
        child: guardContent?.call(review) ?? review,
      );
    },
  );
}

/// A sent annotation-only message is this chip, without a parent text bubble.
class ChatAnnotationCountChip extends StatelessWidget {
  const ChatAnnotationCountChip({
    required this.count,
    required this.onTap,
    super.key,
  });
  final int count;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: '查看 $count 条注释',
    child: Material(
      color: Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(24),
        side: const BorderSide(color: Color(0xFFD5D8DE)),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                chatAnnotationIcon(
                  'comment',
                  color: const Color(0xFF555B62),
                  size: 18,
                ),
                const SizedBox(width: 8),
                Text(
                  '$count 条注释',
                  style: const TextStyle(
                    fontSize: 15,
                    color: Color(0xFF303134),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

/// Finds a quote in displayed text, using the actual selection range to resolve
/// repeated phrases. Whitespace is normalized without losing box offsets.
({int start, int end})? locateChatQuote(
  String text,
  String quote,
  int? preferredStart,
) {
  ({String text, List<int> offsets}) normalize(String value) {
    final b = StringBuffer();
    final offsets = <int>[];
    var wasSpace = false;
    for (var i = 0; i < value.length; i++) {
      final c = value.substring(i, i + 1);
      final space = RegExp(r'\s').hasMatch(c);
      if (!space || !wasSpace) {
        b.write(space ? ' ' : c);
        offsets.add(i);
      }
      wasSpace = space;
    }
    return (text: b.toString(), offsets: offsets);
  }

  final haystack = normalize(text);
  final needle = normalize(quote).text.trim();
  if (needle.isEmpty) return null;
  var at = haystack.text.indexOf(needle);
  int? best;
  while (at >= 0) {
    if (best == null ||
        (haystack.offsets[at] - (preferredStart ?? 0)).abs() <
            (haystack.offsets[best] - (preferredStart ?? 0)).abs()) {
      best = at;
    }
    at = haystack.text.indexOf(needle, at + 1);
  }
  return best == null
      ? null
      : (
          start: haystack.offsets[best],
          end: haystack.offsets[best + needle.length - 1] + 1,
        );
}

typedef _ChatRun = ({RenderParagraph box, String text, int start, int offset});

String _renderedChatText(
  RenderObject root, {
  List<_ChatRun>? paragraphs,
  Set<int>? listBreaks,
}) {
  final plain = StringBuffer();
  void visit(RenderObject object) {
    if (object is RenderChatInlineAnnotationPin) return;
    if (object is RenderParagraph) {
      final children = <RenderObject>[];
      object.visitChildren(children.add);
      var childIndex = 0;
      var offset = 0;
      void span(InlineSpan current) {
        if (current is TextSpan) {
          final text = current.text ?? '';
          if (text.isNotEmpty) {
            paragraphs?.add((
              box: object,
              text: text,
              start: plain.length,
              offset: offset,
            ));
            plain.write(text);
            offset += text.length;
          }
          current.children?.forEach(span);
        } else if (current is PlaceholderSpan) {
          if (childIndex < children.length) visit(children[childIndex++]);
          offset++;
        }
      }

      span(object.text);
    } else if (listBreaks != null &&
        object is RenderMetaData &&
        object.metaData == replyListItemBoundary) {
      listBreaks.add(plain.length);
      object.visitChildren(visit);
      listBreaks.add(plain.length);
    } else {
      object.visitChildren(visit);
    }
  }

  visit(root);
  return plain.toString();
}

/// SelectionArea joins distinct paragraphs without separators. Restore only
/// real list boundaries on export, leaving selection and annotation offsets
/// in Flutter's original coordinate space.
String chatSelectionForExport(RenderObject root, String text, int? start) {
  if (!text.contains('. ') && !text.contains('• ')) return text;
  final breaks = <int>{};
  final plain = _renderedChatText(root, listBreaks: breaks);
  if (breaks.isEmpty) return text;
  if (start == null ||
      start < 0 ||
      start > plain.length ||
      !plain.startsWith(text, start)) {
    start = plain.indexOf(text);
    // Never guess where a repeated or partially rendered selection came from.
    if (start < 0 || plain.indexOf(text, start + 1) != -1) return text;
  }
  final result = StringBuffer();
  var last = 0;
  for (final position in breaks) {
    final at = position - start;
    if (at <= 0 ||
        at >= text.length ||
        text[at - 1] == '\n' ||
        text[at] == '\n') {
      continue;
    }
    result.writeln(text.substring(last, at));
    last = at;
  }
  return (result..write(text.substring(last))).toString();
}

/// Measures the quote against the rendered paragraphs, in the root's coordinates.
List<Rect> chatTextQuoteBoxes(RenderBox root, ChatAnnotation annotation) {
  final paragraphs = <_ChatRun>[];
  final plain = _renderedChatText(root, paragraphs: paragraphs);
  final range = locateChatQuote(
    plain,
    annotation.quote,
    annotation.startOffset,
  );
  if (range == null) return const [];
  final boxes = <Rect>[];
  for (final p in paragraphs) {
    final start = (range.start - p.start).clamp(0, p.text.length);
    final end = (range.end - p.start).clamp(0, p.text.length);
    if (end <= start) continue;
    for (final box in p.box.getBoxesForSelection(
      TextSelection(baseOffset: p.offset + start, extentOffset: p.offset + end),
    )) {
      boxes.add(
        box.toRect().shift(p.box.localToGlobal(Offset.zero, ancestor: root)),
      );
    }
  }
  return boxes;
}

class ChatTextAnnotationLayer extends StatefulWidget {
  const ChatTextAnnotationLayer({
    required this.child,
    required this.annotations,
    this.annotationNumbers = const {},
    this.draft,
    this.highlight,
    required this.onTapAnnotation,
    super.key,
  });
  final Widget child;
  final List<ChatAnnotation> annotations;
  final Map<String, int> annotationNumbers;
  final ChatAnnotation? draft;
  final ChatAnnotation? highlight;
  final void Function(ChatAnnotation, Offset) onTapAnnotation;
  @override
  State<ChatTextAnnotationLayer> createState() =>
      _ChatTextAnnotationLayerState();
}

class _ChatTextAnnotationLayerState extends State<ChatTextAnnotationLayer> {
  final _contentKey = GlobalKey();
  List<({ChatAnnotation annotation, List<Rect> boxes})> _marks = [];
  Size _contentSize = Size.zero;
  bool _scheduled = false;
  bool _usesInlineLayout = false;

  void _onInlineAnnotationsRendered(Set<String> ids) {
    if (!mounted || _usesInlineLayout) return;
    // Opaque Markdown blocks cannot reserve a text slot through the public
    // renderer. Keep their quote highlight and pending-list edit entry, rather
    // than falling back to painting a pin over the code/table contents.
    setState(() => _usesInlineLayout = true);
  }

  void _measure() {
    if (_scheduled) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (!mounted) return;
      final root = _contentKey.currentContext?.findRenderObject();
      if (root is! RenderBox || !root.hasSize) return;
      final marks = <({ChatAnnotation annotation, List<Rect> boxes})>[];
      for (final a in [
        ...widget.annotations.where((a) => a.id != widget.draft?.id),
        if (widget.draft != null) widget.draft!,
        if (widget.highlight != null &&
            !widget.annotations.any((a) => a.id == widget.highlight!.id))
          widget.highlight!,
      ]) {
        final boxes = chatTextQuoteBoxes(root, a);
        if (boxes.isNotEmpty) marks.add((annotation: a, boxes: boxes));
      }
      String signature(
        List<({ChatAnnotation annotation, List<Rect> boxes})> values,
      ) => values
          .map((m) => '${m.annotation.id}:${m.annotation.comment}:${m.boxes}')
          .join('|');
      if (root.size != _contentSize || signature(marks) != signature(_marks)) {
        setState(() {
          _contentSize = root.size;
          _marks = marks;
        });
      }
    });
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, _) {
      _measure();
      return Stack(
        clipBehavior: Clip.none,
        children: [
          ChatInlineAnnotationScope(
            annotations: widget.annotations,
            numbers: widget.annotationNumbers,
            onTap: widget.onTapAnnotation,
            onRendered: _onInlineAnnotationsRendered,
            child: Container(key: _contentKey, child: widget.child),
          ),
          for (final mark in _marks) ...[
            for (final box in mark.boxes)
              Positioned.fromRect(
                rect: box,
                child: const IgnorePointer(
                  child: ColoredBox(color: Color(0x263B82F6)),
                ),
              ),
            if (mark.annotation.id != widget.draft?.id &&
                !_usesInlineLayout &&
                mark.annotation.id != widget.highlight?.id)
              Positioned(
                left: mark.boxes.last.right - ChatAnnotationPin.textAnchor.dx,
                top: mark.boxes.last.bottom - ChatAnnotationPin.textAnchor.dy,
                child: Builder(
                  builder: (pinContext) => ChatAnnotationPin(
                    number:
                        widget.annotationNumbers[mark.annotation.id] ??
                        widget.annotations.indexWhere(
                              (a) => a.id == mark.annotation.id,
                            ) +
                            1,
                    onTap: () {
                      final box = pinContext.findRenderObject() as RenderBox;
                      widget.onTapAnnotation(
                        mark.annotation,
                        box.localToGlobal(ChatAnnotationPin.textAnchor),
                      );
                    },
                  ),
                ),
              ),
          ],
        ],
      );
    },
  );
}
