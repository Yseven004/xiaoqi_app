import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../features/capabilities/data/capability_cloud_sync.dart';
import '../services/note_editor_visual_artifact.dart';
import 'companion_annotation_sheet.dart' show guardPrivateAnnotationContent;
import 'media_outline.dart';
import 'task_html_view.dart';
import 'reply_content_action.dart';

bool isChatVisualization(Map<String, Object?> artifact) =>
    artifact['role'] != 'source' &&
    artifact['kind'] != 'source' &&
    hasVisualizationName(artifact['workspace_path'] ?? artifact['name']);

Future<void> showInteractiveVisual(
  BuildContext context,
  NoteVisualArtifact artifact,
) {
  final revision = CapabilityCloudSync.instance.emailSessionRevision.value;
  return Navigator.of(context).push<void>(
    MaterialPageRoute(
      builder: (_) => guardPrivateAnnotationContent(
        revision,
        Scaffold(
          appBar: AppBar(
            title: Text(
              artifact.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          body: SafeArea(
            child: SizedBox.expand(
              child: TaskVisualizationView(
                visual: (
                  title: artifact.title,
                  summary: artifact.summary,
                  interactiveHtml: artifact.interactiveHtml,
                  preview: artifact,
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

/// Rasterize the validated vector, never the on-screen thumbnail or WebView.
Future<Uint8List> renderChatVisualization(NoteVisualArtifact artifact) async {
  final vector = await vg.loadPicture(
    SvgStringLoader(artifact.previewSvg),
    null,
  );
  try {
    final size = vector.size;
    if (size.isEmpty || !size.isFinite) {
      throw const FormatException('预览画布无效');
    }
    final scale = math.min(
      3072 / size.longestSide,
      math.sqrt(6000000 / (size.width * size.height)),
    );
    final width = math.max(1, (size.width * scale).round());
    final height = math.max(1, (size.height * scale).round());
    final recorder = ui.PictureRecorder();
    ui.Canvas(recorder)
      ..drawColor(Colors.white, ui.BlendMode.src)
      ..scale(width / size.width, height / size.height)
      ..drawPicture(vector.picture);
    final picture = recorder.endRecording();
    try {
      final image = await picture.toImage(width, height);
      try {
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        if (data == null) throw StateError('可视化暂时无法预览');
        return Uint8List.sublistView(data);
      } finally {
        image.dispose();
      }
    } finally {
      picture.dispose();
    }
  } finally {
    vector.picture.dispose();
  }
}

class ConversationNoteVisual extends StatelessWidget {
  const ConversationNoteVisual({
    super.key,
    required this.artifact,
    this.onPreview,
  });

  final NoteVisualArtifact artifact;
  final VoidCallback? onPreview;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Semantics(
        button: onPreview == null ? null : true,
        label: onPreview == null ? artifact.title : '预览图片：${artifact.title}',
        child: InkWell(
          onTap: onPreview,
          overlayColor: const WidgetStatePropertyAll(Colors.transparent),
          child: OutlinedMedia(
            radius: 14,
            child: SvgPicture.string(
              artifact.previewSvg,
              width: double.infinity,
              height: 230,
              fit: BoxFit.contain,
              excludeFromSemantics: true,
            ),
          ),
        ),
      ),
      if (artifact.hasInteraction)
        ReplyContentAction(
          onPressed: () => showInteractiveVisual(context, artifact),
          label: '打开交互版本',
        ),
      Text(artifact.summary),
    ],
  );
}
