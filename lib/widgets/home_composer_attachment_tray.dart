import 'dart:io';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../features/capabilities/presentation/capability_inline_label.dart';
import '../features/capabilities/presentation/composer_quick_action.dart';
import '../models/home_chat_attachment.dart';
import '../services/home_chat_attachment_preparer.dart';
import 'media_outline.dart';

const _thumbnailSize = 76.0;
const _cardTop = 3.0;

class HomeComposerAttachmentTray extends StatelessWidget {
  const HomeComposerAttachmentTray({
    required this.attachments,
    this.annotationTray,
    required this.preparationStates,
    required this.onPreviewImage,
    required this.onRemove,
    required this.onRetry,
    super.key,
  });

  final List<HomeChatAttachment> attachments;
  final Widget? annotationTray;
  final ValueListenable<Map<String, AttachmentPreparationState>>
  preparationStates;
  final ValueChanged<HomeChatAttachment>? onPreviewImage;
  final ValueChanged<HomeChatAttachment> onRemove;
  final ValueChanged<HomeChatAttachment> onRetry;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: preparationStates,
    builder: (context, states, _) => Align(
      alignment: AlignmentDirectional.centerStart,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(2, 3, 2, 4),
        child: Row(
          spacing: 6,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final item in attachments)
              _AttachmentCard(
                key: ValueKey(item.id),
                item: item,
                state: states[item.id],
                onPreview:
                    item.isEditableImage &&
                        item.path.isNotEmpty &&
                        onPreviewImage != null
                    ? () => onPreviewImage!(item)
                    : null,
                onRemove: () {
                  FocusManager.instance.primaryFocus?.unfocus();
                  onRemove(item);
                },
                onRetry: () {
                  FocusManager.instance.primaryFocus?.unfocus();
                  onRetry(item);
                },
              ),
            if (annotationTray != null)
              // A drawing label or upload error can extend below the image.
              ConstrainedBox(
                constraints: BoxConstraints(
                  minHeight:
                      _cardTop +
                      (attachments.any((item) => item.isImage)
                          ? _thumbnailSize
                          : 64),
                ),
                child: Align(
                  widthFactor: 1,
                  heightFactor: 1,
                  alignment: AlignmentDirectional.bottomStart,
                  child: annotationTray,
                ),
              ),
          ],
        ),
      ),
    ),
  );
}

class _AttachmentCard extends StatelessWidget {
  const _AttachmentCard({
    required this.item,
    required this.state,
    required this.onPreview,
    required this.onRemove,
    required this.onRetry,
    super.key,
  });
  final HomeChatAttachment item;
  final AttachmentPreparationState? state;
  final VoidCallback? onPreview;
  final VoidCallback onRemove;
  final VoidCallback onRetry;

  bool get _ready => state?.ready ?? (item.remoteAttachmentId != null);
  bool get _busy => !_ready && state?.error == null;
  String get _status {
    if (state?.error case final error?) return error;
    if (_ready) {
      final bytes = item.byteLength;
      if (bytes < 1024) return '$bytes B';
      if (bytes < 1024 * 1024) return '${(bytes / 1024).ceil()} KB';
      return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
    }
    return switch (state?.phase) {
      null || 'copying' || 'validating' || 'converting' => '准备中…',
      'uploading' => '上传中…',
      _ => '处理中…',
    };
  }

  Widget _progress(Color color) {
    final progress = state?.progress;
    return _AttachmentLoadingRing(
      color: color,
      label: _status,
      progress: progress != null && progress.isFinite
          ? progress.clamp(0.0, 1.0).toDouble()
          : null,
    );
  }

  @override
  Widget build(BuildContext context) => Stack(
    children: [
      Padding(
        padding: const EdgeInsets.only(top: _cardTop, right: 8),
        child: item.isImage ? _image(context) : _file(context),
      ),
      Positioned(
        top: 0,
        right: 0,
        child: Tooltip(
          message: '移除${item.name}',
          child: Semantics(
            button: true,
            child: InkResponse(
              onTap: onRemove,
              child: SizedBox.square(
                dimension: 44,
                child: Align(
                  alignment: Alignment.topRight,
                  child: Container(
                    width: 19,
                    height: 19,
                    margin: const EdgeInsets.only(top: 5, right: 9),
                    padding: const EdgeInsets.all(3),
                    decoration: BoxDecoration(
                      color: const Color(0xD943484B),
                      shape: BoxShape.circle,
                      border: Border.all(color: Colors.white),
                    ),
                    child: SvgPicture.asset(
                      'assets/icons/note_format/close.svg',
                      colorFilter: const ColorFilter.mode(
                        Colors.white,
                        BlendMode.srcIn,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ],
  );

  Widget _image(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      Semantics(
        button: onPreview != null,
        image: true,
        label: '${item.name}，${state?.label ?? _status}',
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onPreview,
          child: Container(
            width: _thumbnailSize,
            height: _thumbnailSize,
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              color: const Color(0xFFF0F2F4),
              borderRadius: BorderRadius.circular(12),
            ),
            foregroundDecoration: BoxDecoration(
              border: mediaOutline,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (item.path.isNotEmpty)
                  Image.file(
                    File(item.path),
                    fit: BoxFit.cover,
                    cacheWidth:
                        (_thumbnailSize *
                                MediaQuery.devicePixelRatioOf(context))
                            .ceil(),
                    excludeFromSemantics: true,
                    errorBuilder: (_, _, _) =>
                        const ColoredBox(color: Color(0xFFF0F2F4)),
                  ),
                if (_busy)
                  ColoredBox(
                    color: const Color(0x4D000000),
                    child: Center(child: _progress(Colors.white)),
                  ),
                if (state?.error != null)
                  Align(
                    alignment: Alignment.bottomCenter,
                    child: Container(
                      width: double.infinity,
                      color: const Color(0xB5303030),
                      padding: const EdgeInsets.symmetric(vertical: 3),
                      child: const Text(
                        '准备失败',
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 11, color: Colors.white),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
      if (item.source == 'drawing' && item.originalImagePath == null)
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: ExcludeSemantics(
            child: ComposerQuickAction.drawing.withLabelInk(
              (ink) => CapabilityInlineLabel(
                name: ComposerQuickAction.drawing.label,
                role: ComposerQuickAction.drawing.role,
                style: const TextStyle(fontSize: 12),
                color: ink,
                iconBuilder: (_) => ComposerQuickAction.drawing.buildIcon(),
                inTextSpan: false,
              ),
            ),
          ),
        ),
      if (state?.error case final error?)
        Tooltip(
          message: error,
          child: state?.retryable == true
              ? TextButton(onPressed: onRetry, child: const Text('重试'))
              : const Text('请重新选择', style: TextStyle(fontSize: 12)),
        ),
    ],
  );

  Widget _file(BuildContext context) {
    final error = state?.error;
    final retry = state?.retryable == true;
    final status = _status;
    return Tooltip(
      message:
          '${item.name}\n${state?.label ?? status}${error == null ? '' : '\n$error'}',
      child: Material(
        color: Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: const BorderSide(color: Color(0xFFE0E4E7)),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: retry ? onRetry : null,
          child: Container(
            width: 192,
            constraints: const BoxConstraints(minHeight: 64),
            padding: const EdgeInsets.fromLTRB(8, 8, 24, 8),
            child: Row(
              children: [
                Container(
                  width: 44,
                  height: 44,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: const Color(0xFFF2F4F5),
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: _busy
                      ? _progress(const Color(0xFF686F74))
                      : _DocumentIcon(item.name),
                ),
                const SizedBox(width: 9),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        item.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 14,
                          color: Color(0xFF24282B),
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Semantics(
                        liveRegion: true,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              status,
                              maxLines: error == null ? 1 : 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12,
                                color: error == null
                                    ? const Color(0xFF666C71)
                                    : Theme.of(context).colorScheme.error,
                              ),
                            ),
                            if (error != null &&
                                (retry || !error.contains('重新选择')))
                              Text(
                                retry ? '重试' : '请重新选择',
                                style: const TextStyle(fontSize: 12),
                              ),
                          ],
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
    );
  }
}

class _AttachmentLoadingRing extends StatefulWidget {
  const _AttachmentLoadingRing({
    required this.color,
    required this.label,
    this.progress,
  });

  final Color color;
  final String label;
  final double? progress;

  @override
  State<_AttachmentLoadingRing> createState() => _AttachmentLoadingRingState();
}

class _AttachmentLoadingRingState extends State<_AttachmentLoadingRing>
    with SingleTickerProviderStateMixin {
  late final AnimationController _rotation = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  );

  bool get _shouldRotate =>
      widget.progress == null && !MediaQuery.disableAnimationsOf(context);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _updateRotation();
  }

  @override
  void didUpdateWidget(covariant _AttachmentLoadingRing oldWidget) {
    super.didUpdateWidget(oldWidget);
    if ((widget.progress == null) != (oldWidget.progress == null)) {
      _updateRotation();
    }
  }

  void _updateRotation() {
    if (_shouldRotate) {
      if (!_rotation.isAnimating) _rotation.repeat();
    } else {
      _rotation.stop();
    }
  }

  @override
  void dispose() {
    _rotation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final progress = widget.progress;
    final ring = CircularProgressIndicator(
      value: progress ?? .72,
      strokeWidth: 1.7,
      strokeAlign: CircularProgressIndicator.strokeAlignInside,
      strokeCap: StrokeCap.round,
      trackGap: 0,
      padding: EdgeInsets.zero,
      color: widget.color,
      backgroundColor: widget.color.withValues(alpha: .24),
    );
    return Semantics(
      label: widget.label,
      value: progress == null ? null : '${(progress * 100).round()}%',
      child: ExcludeSemantics(
        child: SizedBox.square(
          dimension: 20,
          child: _shouldRotate
              ? RotationTransition(turns: _rotation, child: ring)
              : ring,
        ),
      ),
    );
  }
}

class _DocumentIcon extends StatelessWidget {
  const _DocumentIcon(this.name);
  final String name;

  @override
  Widget build(BuildContext context) {
    final format = name.split('.').last.toUpperCase();
    final color = switch (format) {
      'PDF' => const Color(0xFFD75149),
      'XLS' || 'XLSX' => const Color(0xFF267B5E),
      'DOC' || 'DOCX' => const Color(0xFF3974B7),
      'PPT' || 'PPTX' => const Color(0xFFC26B34),
      'EPUB' => const Color(0xFF7D61A1),
      _ => const Color(0xFF586572),
    };
    return ExcludeSemantics(
      child: SizedBox.square(
        dimension: 38,
        child: Stack(
          alignment: Alignment.center,
          children: [
            SvgPicture.asset(
              'assets/images/home_attachment_document.svg',
              width: 38,
              height: 38,
              colorFilter: ColorFilter.mode(color, BlendMode.srcIn),
            ),
            Positioned(
              left: 7,
              right: 9,
              top: 17,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  format == 'MARKDOWN' ? 'MD' : format,
                  maxLines: 1,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 9,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
