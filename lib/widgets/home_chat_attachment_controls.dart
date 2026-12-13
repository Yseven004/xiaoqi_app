import 'dart:io';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../models/home_chat_attachment.dart';
import '../services/home_chat_attachment_preparer.dart';
import 'media_outline.dart';

class HomeChatAttachmentTray extends StatelessWidget {
  const HomeChatAttachmentTray({
    required this.attachments,
    required this.onRemove,
    this.onEditDrawing,
    this.onPreviewImage,
    this.preparationStates,
    this.onRetry,
    super.key,
  });

  final List<HomeChatAttachment> attachments;
  final ValueChanged<HomeChatAttachment> onRemove;
  final ValueChanged<HomeChatAttachment>? onEditDrawing;
  final ValueChanged<HomeChatAttachment>? onPreviewImage;
  final ValueListenable<Map<String, AttachmentPreparationState>>?
  preparationStates;
  final ValueChanged<HomeChatAttachment>? onRetry;

  @override
  Widget build(BuildContext context) {
    if (attachments.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(2, 2, 2, 0),
      child: SizedBox(
        height: preparationStates == null ? 78 : 122,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          itemCount: attachments.length,
          separatorBuilder: (_, __) => const SizedBox(width: 8),
          itemBuilder: (context, index) {
            final item = attachments[index];
            final canEditDrawing =
                item.source == 'drawing' &&
                item.drawingDraftPath != null &&
                onEditDrawing != null;
            final thumbnail = GestureDetector(
              onTap: item.isImage && onPreviewImage != null
                  ? () => onPreviewImage!(item)
                  : canEditDrawing
                  ? () => onEditDrawing!(item)
                  : item.isImage
                  ? () => _showImage(context, item)
                  : null,
              child: Container(
                width: item.isImage ? 64 : 150,
                height: 68,
                padding: item.isImage
                    ? EdgeInsets.zero
                    : const EdgeInsets.fromLTRB(10, 7, 23, 7),
                decoration: BoxDecoration(
                  color: const Color(0xFFF4F4F4),
                  borderRadius: BorderRadius.circular(12),
                ),
                clipBehavior: Clip.antiAlias,
                foregroundDecoration: item.isImage
                    ? BoxDecoration(
                        border: mediaOutline,
                        borderRadius: BorderRadius.circular(12),
                      )
                    : null,
                child: item.isImage
                    ? Image.file(
                        File(item.path),
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) =>
                            const ColoredBox(color: Color(0xFFF1F1F1)),
                      )
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text(
                            item.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 12,
                              color: Color(0xFF303134),
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            item.byteLength > 0
                                ? '${item.name.split('.').last.toUpperCase()} · ${_size(item.byteLength)}'
                                : item.name.split('.').last.toUpperCase(),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 10,
                              color: Color(0xFF777777),
                            ),
                          ),
                        ],
                      ),
              ),
            );
            final preview = SizedBox(
              width: preparationStates == null
                  ? (item.isImage ? 64 : 150)
                  : (item.isImage ? 92 : 180),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  thumbnail,
                  if (preparationStates != null)
                    HomeChatAttachmentPreparationStatus(
                      attachment: item,
                      states: preparationStates!,
                      onRetry: onRetry,
                    ),
                ],
              ),
            );
            final editBadge = Positioned(
              right: 5,
              bottom: 5,
              child: IgnorePointer(
                child: Container(
                  width: 22,
                  height: 22,
                  decoration: const BoxDecoration(
                    color: Color(0xCCFFFFFF),
                    shape: BoxShape.circle,
                  ),
                  padding: const EdgeInsets.all(4),
                  child: SvgPicture.asset(
                    'assets/icons/capabilities/edit.svg',
                    excludeFromSemantics: true,
                  ),
                ),
              ),
            );
            Widget removeButton(Alignment alignment) => Semantics(
              button: true,
              label: '移除${item.name}',
              child: Tooltip(
                message: '移除${item.name}',
                child: SizedBox(
                  width: 44,
                  height: 44,
                  child: Material(
                    color: Colors.transparent,
                    child: InkWell(
                      customBorder: const CircleBorder(),
                      onTap: () => onRemove(item),
                      child: Align(
                        alignment: alignment,
                        child: Padding(
                          padding: const EdgeInsets.all(3),
                          child: CircleAvatar(
                            radius: 10,
                            backgroundColor: const Color(0xCC555555),
                            child: const Icon(
                              Icons.close,
                              size: 12,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            );

            if (canEditDrawing) {
              return Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Stack(children: [preview, editBadge]),
                  removeButton(Alignment.topLeft),
                ],
              );
            }
            return Stack(
              children: [
                preview,
                Positioned(
                  top: 0,
                  right: 0,
                  child: removeButton(Alignment.topRight),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  void _showImage(BuildContext context, HomeChatAttachment item) {
    showDialog<void>(
      context: context,
      builder: (context) => Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: const EdgeInsets.all(16),
        child: InteractiveViewer(
          child: Image.file(File(item.path), fit: BoxFit.contain),
        ),
      ),
    );
  }

  String _size(int bytes) => bytes < 1024 * 1024
      ? '${(bytes / 1024).ceil()} KB'
      : '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
}

class HomeChatMessageAttachments extends StatelessWidget {
  const HomeChatMessageAttachments({
    required this.attachments,
    this.preparationStates,
    this.onRetry,
    this.onPreviewImage,
    super.key,
  });

  final List<HomeChatAttachment> attachments;
  final ValueChanged<HomeChatAttachment>? onPreviewImage;
  final ValueListenable<Map<String, AttachmentPreparationState>>?
  preparationStates;
  final ValueChanged<HomeChatAttachment>? onRetry;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.end,
    children: [
      _attachments(context),
      if (preparationStates != null)
        for (final attachment in attachments)
          HomeChatAttachmentPreparationStatus(
            attachment: attachment,
            states: preparationStates!,
            onRetry: onRetry,
            hideWhenReady: true,
          ),
    ],
  );

  Widget _attachments(BuildContext context) => Wrap(
    alignment: WrapAlignment.end,
    spacing: 8,
    runSpacing: 8,
    children: attachments
        .map((item) {
          if (item.isImage) {
            return Semantics(
              image: true,
              label: item.name,
              child: GestureDetector(
                onTap: onPreviewImage != null
                    ? () => onPreviewImage!(item)
                    : () => showDialog<void>(
                        context: context,
                        builder: (context) => Dialog(
                          backgroundColor: Colors.transparent,
                          insetPadding: const EdgeInsets.all(16),
                          child: InteractiveViewer(
                            child: Image.file(
                              File(item.path),
                              fit: BoxFit.contain,
                              errorBuilder: (_, __, ___) => const Icon(
                                Icons.broken_image_outlined,
                                color: Colors.white,
                                size: 48,
                              ),
                            ),
                          ),
                        ),
                      ),
                child: OutlinedMedia(
                  radius: 10,
                  child: Image.file(
                    File(item.path),
                    width: 124,
                    height: 104,
                    fit: BoxFit.cover,
                    errorBuilder: (_, __, ___) => const SizedBox(
                      width: 124,
                      height: 104,
                      child: Icon(
                        Icons.broken_image_outlined,
                        color: Colors.grey,
                      ),
                    ),
                  ),
                ),
              ),
            );
          }
          return ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 210),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                SvgPicture.asset(
                  'assets/images/home_attachment_file.svg',
                  width: 24,
                  height: 24,
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        item.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Color(0xFF303134),
                          fontSize: 13,
                          height: 1.2,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        '${item.name.split('.').last.toUpperCase()} · ${_size(item.byteLength)}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Color(0xFF777777),
                          fontSize: 11,
                          height: 1.1,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          );
        })
        .toList(growable: false),
  );

  String _size(int bytes) => bytes < 1024 * 1024
      ? '${(bytes / 1024).ceil()} KB'
      : '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
}

class HomeChatAttachmentPreparationStatus extends StatelessWidget {
  const HomeChatAttachmentPreparationStatus({
    required this.attachment,
    required this.states,
    this.onRetry,
    this.hideWhenReady = false,
    super.key,
  });

  final HomeChatAttachment attachment;
  final ValueListenable<Map<String, AttachmentPreparationState>> states;
  final ValueChanged<HomeChatAttachment>? onRetry;
  final bool hideWhenReady;

  @override
  Widget build(BuildContext context) =>
      ValueListenableBuilder<Map<String, AttachmentPreparationState>>(
        valueListenable: states,
        builder: (context, values, _) {
          final state = values[attachment.id];
          if (hideWhenReady && (state == null || state.ready)) {
            return const SizedBox.shrink();
          }
          final error = state?.error;
          final label =
              state?.label ??
              (attachment.remoteAttachmentId == null ? '正在准备' : '已就绪');
          return Semantics(
            liveRegion: true,
            label: '${attachment.name}，${error ?? label}',
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 320),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: Tooltip(
                      message: error ?? label,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            error == null ? label : '准备失败',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11,
                              color: error == null
                                  ? const Color(0xFF777777)
                                  : Theme.of(context).colorScheme.error,
                            ),
                          ),
                          if (state?.ready != true &&
                              (state?.progress != null ||
                                  state?.phase == 'copying'))
                            Padding(
                              padding: const EdgeInsets.only(top: 3),
                              child: LinearProgressIndicator(
                                value: state?.progress?.clamp(0.0, 1.0),
                                minHeight: 2,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                  if (state?.retryable == true && onRetry != null)
                    SizedBox(
                      width: 44,
                      height: 44,
                      child: TextButton(
                        onPressed: () => onRetry!(attachment),
                        style: TextButton.styleFrom(padding: EdgeInsets.zero),
                        child: const Text('重试', style: TextStyle(fontSize: 11)),
                      ),
                    ),
                ],
              ),
            ),
          );
        },
      );
}
