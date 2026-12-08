import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:webview_flutter_platform_interface/webview_flutter_platform_interface.dart';

import '../features/capabilities/data/capability_cloud_sync.dart';
import '../services/note_editor_visual_artifact.dart';
import 'companion_annotation_sheet.dart' show guardPrivateAnnotationContent;

class ConversationNoteVisual extends StatelessWidget {
  const ConversationNoteVisual({super.key, required this.artifact});

  final NoteVisualArtifact artifact;

  Future<void> _open(BuildContext context) async {
    final account = CapabilityCloudSync.instance.emailSessionRevision;
    final revision = account.value;
    try {
      final controller = await openNoteVisualization(artifact);
      if (!context.mounted || account.value != revision) return;
      final view = PlatformWebViewWidget(
        PlatformWebViewWidgetCreationParams(controller: controller),
      );
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => guardPrivateAnnotationContent(
            revision,
            Scaffold(
              appBar: AppBar(title: Text(artifact.title)),
              body: Center(
                child: AspectRatio(
                  aspectRatio: artifact.aspectRatio,
                  child: view.build(context),
                ),
              ),
            ),
          ),
        ),
      );
    } on Object {
      if (context.mounted) {
        ScaffoldMessenger.maybeOf(
          context,
        )?.showSnackBar(const SnackBar(content: Text('当前设备可查看静态预览')));
      }
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      SvgPicture.string(
        artifact.previewSvg,
        width: double.infinity,
        height: 230,
        fit: BoxFit.contain,
        semanticsLabel: artifact.title,
      ),
      Text(artifact.summary),
      if (artifact.hasInteraction)
        TextButton(
          onPressed: () => _open(context),
          child: const Text('打开交互版本'),
        ),
    ],
  );
}
