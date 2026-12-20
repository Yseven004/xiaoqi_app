import 'dart:typed_data';

import 'package:flutter/foundation.dart' show compute;
import 'package:flutter/material.dart';
import 'package:markdown/markdown.dart' as md;

import '../services/task_file_document.dart';
import 'media_outline.dart';
import 'conversation_note_visual.dart' show isChatVisualization;

typedef TaskFile = Map<String, Object?>;

String taskFileExtension(TaskFile file) {
  final name = file['name']?.toString().trim() ?? '';
  final extension = RegExp(r'\.([A-Za-z0-9]{1,12})$').firstMatch(name);
  return extension?.group(1)?.toLowerCase() ??
      switch (file['media_type']?.toString().split(';').first) {
        'image/svg+xml' => 'svg',
        'application/pdf' => 'pdf',
        'application/json' => 'json',
        'text/markdown' => 'md',
        'text/html' => 'html',
        'text/plain' => 'txt',
        _ => '',
      };
}

bool taskRasterImage(TaskFile file) =>
    file['media_type']?.toString().startsWith('image/') == true &&
    taskFileExtension(file) != 'svg' &&
    file['media_type']?.toString().split(';').first != 'image/svg+xml';

bool taskSvgWork(TaskFile file) =>
    taskFileExtension(file) == 'svg' &&
    file['role'] != 'source' &&
    file['kind'] != 'source';

bool taskHtmlWork(TaskFile file) =>
    const {'html', 'htm'}.contains(taskFileExtension(file)) &&
    file['role'] != 'source' &&
    file['kind'] != 'source';

String taskFileTitle(TaskFile file, {String? label}) {
  final title = [label, file['title'], file['name']]
      .whereType<String>()
      .map((value) => value.trim())
      .where((value) => value.isNotEmpty && !value.contains('://'))
      .firstOrNull;
  final name = title?.split(RegExp(r'[/\\]')).last ?? '';
  final ext = taskFileExtension(file);
  final stem = ext.isNotEmpty && name.toLowerCase().endsWith('.$ext')
      ? name.substring(0, name.length - ext.length - 1)
      : name;
  return stem.trim().isEmpty ? '生成文件' : stem.trim();
}

bool _fileLabel(TaskFile file) {
  final type = file['media_type']?.toString() ?? '';
  return file['internal'] != true &&
      (!type.startsWith('image/') || taskFileExtension(file) == 'svg') &&
      !type.startsWith('video/') &&
      !type.startsWith('audio/') &&
      !type.contains('visualization') &&
      !isChatVisualization(file) &&
      !type.contains('mcp-app') &&
      !taskHtmlWork(file);
}

/// Resolve references only against the original turn. Never turn an arbitrary
/// URL, absolute path or bare filename into a request for a different file.
TaskFile? linkedTaskFile(Iterable<TaskFile> files, String href) {
  final key = RegExp(
    r'^pi-artifact:([A-Za-z0-9_-][A-Za-z0-9._-]*)$',
  ).firstMatch(href)?.group(1);
  if (key == null) return null;
  final matches = files.where((file) => _fileLabel(file) && file['id'] == key);
  return matches.length == 1 ? matches.single : null;
}

/// Code examples and image alt text must not suppress a real download.
Set<TaskFile> inlineTaskFiles(String text, List<TaskFile> files) {
  final result = <TaskFile>{};
  if (!text.contains('](pi-artifact:')) {
    return result;
  }
  final nodes = md.Document(
    extensionSet: md.ExtensionSet.gitHubWeb,
    encodeHtml: false,
  ).parseLines(text.split('\n'));
  final unique = <String>{};
  final ambiguous = <String>{};
  for (final table in nodes.whereType<md.Element>().where(
    (node) => node.tag == 'table',
  )) {
    if (!unique.add(table.textContent)) ambiguous.add(table.textContent);
  }
  void collect(List<md.Node> nodes) {
    for (final node in nodes.whereType<md.Element>()) {
      // The table builder sees plain labels only. Keep every other entry
      // accessible when there are two indistinguishable tables in one turn.
      if (node.tag == 'table' &&
          (!unique.contains(node.textContent) ||
              ambiguous.contains(node.textContent))) {
        continue;
      }
      if (node.tag == 'a') {
        final href = node.attributes['href'] ?? '';
        final file = linkedTaskFile(files, href);
        if (file != null && text.contains(']($href)')) result.add(file);
      } else if (node.children != null &&
          node.tag != 'code' &&
          node.tag != 'pre') {
        collect(node.children!);
      }
    }
  }

  collect(nodes);
  return result;
}

class TaskArtifactLinks extends InheritedWidget {
  const TaskArtifactLinks({
    super.key,
    required this.files,
    required this.onOpen,
    required super.child,
  });
  final List<TaskFile> files;
  final ValueChanged<TaskFile> onOpen;

  static InlineSpan? resolve(
    BuildContext context,
    String href, {
    required String label,
    required TextStyle style,
  }) {
    final scope = context
        .dependOnInheritedWidgetOfExactType<TaskArtifactLinks>();
    if (scope == null) return null;
    final file = linkedTaskFile(scope.files, href);
    if (file == null) return null;
    return WidgetSpan(
      alignment: PlaceholderAlignment.middle,
      child: TaskFileLink(
        file: file,
        label: label,
        style: style,
        onOpen: () => scope.onOpen(file),
      ),
    );
  }

  @override
  bool updateShouldNotify(TaskArtifactLinks oldWidget) =>
      files != oldWidget.files || onOpen != oldWidget.onOpen;
}

bool showPresentationCover(TaskFile file, String request) {
  final size = file['size'];
  return taskFileExtension(file) == 'pptx' &&
      size is int &&
      size > 0 &&
      size <= 8 * 1024 * 1024 &&
      file['role'] != 'attachment' &&
      !RegExp(r'不要预览|只要文件|只要链接|作为附件').hasMatch(request) &&
      RegExp(
        r'封面|配色|排版|设计|视觉|风格|预览|效果|美化|cover|design|preview',
        caseSensitive: false,
      ).hasMatch(request);
}

class PresentationCover extends StatefulWidget {
  const PresentationCover({super.key, required this.link, required this.load});
  final TaskFileLink link;
  final Future<Uint8List> Function() load;

  @override
  State<PresentationCover> createState() => _PresentationCoverState();
}

class _PresentationCoverState extends State<PresentationCover> {
  late final _thumbnail = widget.load().then(
    (bytes) => compute(presentationThumbnail, bytes),
  );

  @override
  Widget build(BuildContext context) => FutureBuilder<Uint8List?>(
    future: _thumbnail,
    builder: (context, snapshot) {
      final bytes = snapshot.data;
      final link = widget.link;
      if (bytes == null) return link;
      return Semantics(
        button: true,
        label: '打开演示文稿 ${taskFileTitle(link.file)}',
        child: InkWell(
          overlayColor: const WidgetStatePropertyAll(Colors.transparent),
          onTap: link.onOpen,
          child: OutlinedMedia(
            radius: 12,
            child: Image(
              image: ResizeImage(
                MemoryImage(bytes),
                width: 720,
                height: 480,
                policy: ResizeImagePolicy.fit,
              ),
              width: 360,
              fit: BoxFit.contain,
              errorBuilder: (_, _, _) => link,
            ),
          ),
        ),
      );
    },
  );
}

class TaskFileLink extends StatelessWidget {
  const TaskFileLink({
    super.key,
    required this.file,
    required this.onOpen,
    this.style,
    this.label,
  });

  final TaskFile file;
  final VoidCallback onOpen;
  final String? label;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final icon = switch (taskFileExtension(file)) {
      'xlsx' || 'xls' || 'csv' || 'tsv' => Icons.table_chart_outlined,
      'pptx' || 'ppt' => Icons.slideshow_outlined,
      'zip' || 'rar' || '7z' => Icons.folder_zip_outlined,
      'html' ||
      'css' ||
      'js' ||
      'xml' ||
      'json' ||
      'py' ||
      'dart' => Icons.code_rounded,
      _ => Icons.description_outlined,
    };
    final textStyle = (style ?? Theme.of(context).textTheme.bodyLarge!)
        .copyWith(
          color: Theme.of(context).brightness == Brightness.dark
              ? const Color(0xff8ec5ff)
              : const Color(0xff2166aa),
          fontWeight: FontWeight.w500,
          decoration: TextDecoration.none,
        );
    return Semantics(
      link: true,
      label: file['name']?.toString(),
      child: Tooltip(
        message: file['name']?.toString() ?? '',
        child: InkWell(
          overlayColor: const WidgetStatePropertyAll(Colors.transparent),
          borderRadius: BorderRadius.circular(5),
          onTap: onOpen,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: MediaQuery.sizeOf(context).width * .75,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  icon,
                  size: (textStyle.fontSize ?? 16) * 1.04,
                  color: textStyle.color,
                ),
                const SizedBox(width: 4),
                Flexible(
                  child: Text(
                    taskFileTitle(file, label: label),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textStyle,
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
