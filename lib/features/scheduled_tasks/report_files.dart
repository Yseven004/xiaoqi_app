import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show compute;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;

import '../../features/capabilities/data/capability_cloud_sync.dart';
import '../../pages/task_file_viewer.dart';
import '../../services/task_file_document.dart';
import '../../widgets/companion_annotation_sheet.dart'
    show guardPrivateAnnotationContent;
import '../../widgets/media_outline.dart';
import '../../widgets/pi_press_theme.dart';
import '../../widgets/task_artifact_links.dart';
import '../../widgets/task_artifact_media.dart';
import '../../widgets/task_html_view.dart';
import 'report_actions.dart';
import 'scheduled_task.dart';
import 'scheduled_tasks.dart';

/// Opening a report file never uploads it or includes it in a follow-up.
/// Every view, playback and save resolves against this exact local revision.
class ReportFilePreview {
  ReportFilePreview(this.store, this.report)
    : revision = CapabilityCloudSync.instance.emailSessionRevision.value;
  final ScheduledTasks store;
  final ScheduledResult report;
  final int revision;

  bool get current {
    try {
      store.checkActive();
      return store.db.isOpen &&
          revision == CapabilityCloudSync.instance.emailSessionRevision.value;
    } on Object {
      return false;
    }
  }

  void _check() {
    if (!current) throw StateError('报告已关闭');
  }

  Future<Uint8List> load(ScheduleAttachment attachment) async {
    _check();
    final bytes = await store.attachmentBytes(report, attachment);
    _check();
    return bytes;
  }

  Future<bool> save(
    String name,
    String mime,
    Uint8List bytes,
    String hash,
  ) async {
    _check();
    verifiedTaskFileHash(bytes, hash);
    final result = await FilePicker.saveFile(
      dialogTitle: '保存到本机',
      fileName: name,
      bytes: bytes,
      mimeType: name.toLowerCase().endsWith('.pdf') ? 'application/pdf' : mime,
    );
    return result != null && current;
  }

  Future<void> open(
    BuildContext context, {
    ScheduleAttachment? file,
    bool pdf = false,
  }) async {
    _check();
    FocusManager.instance.primaryFocus?.unfocus();
    final images = file?.image == true
        ? report.attachments.where((f) => f.image).toList()
        : const <ScheduleAttachment>[];
    Widget guard(Widget child) =>
        guardPrivateAnnotationContent(revision, child);
    Widget viewer(ScheduleAttachment? item, {String? pageLabel}) {
      final name = item?.name ?? '定时报告-${report.due}.${pdf ? 'pdf' : 'md'}';
      final mime = item?.mime ?? (pdf ? 'application/pdf' : 'text/markdown');
      return TaskFileViewer(
        file: {'name': name, 'media_type': mime, 'sha256': item?.hash},
        fileRef: 'report:${report.taskId}:${report.due}:${item?.index ?? -1}',
        messageId: '',
        pageLabel: pageLabel,
        confirmOriginal: item == null,
        isCurrent: () => current,
        guard: guard,
        load: () async {
          _check();
          if (item != null) return load(item);
          if (!pdf) return utf8.encode(report.content);
          final font = await rootBundle.load(
            'assets/fonts/LXGWWenKai-Regular.ttf',
          );
          _check();
          return compute(buildReportPdf, (report: report, font: font));
        },
        save: (name, bytes, hash) => save(name, mime, bytes, hash),
      );
    }

    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => guard(
          PiPressTheme(
            child: images.length <= 1
                ? viewer(file)
                : _ImagePages(
                    initial: images.indexOf(file!),
                    count: images.length,
                    buildPage: (i) => viewer(
                      images[i],
                      pageLabel: '${i + 1} / ${images.length}',
                    ),
                  ),
          ),
        ),
      ),
    );
  }
}

class _ImagePages extends StatefulWidget {
  const _ImagePages({
    required this.initial,
    required this.count,
    required this.buildPage,
  });
  final int initial, count;
  final Widget Function(int) buildPage;
  @override
  State<_ImagePages> createState() => _ImagePagesState();
}

class _ImagePagesState extends State<_ImagePages> {
  late final _controller = PageController(initialPage: widget.initial);
  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PageView.builder(
    controller: _controller,
    itemCount: widget.count,
    itemBuilder: (_, i) => widget.buildPage(i),
  );
}

class ReportAttachmentView extends StatefulWidget {
  const ReportAttachmentView({
    super.key,
    required this.store,
    required this.report,
    required this.file,
  });
  final ScheduledTasks store;
  final ScheduledResult report;
  final ScheduleAttachment file;
  @override
  State<ReportAttachmentView> createState() => _ReportAttachmentViewState();
}

class _ReportAttachmentViewState extends State<ReportAttachmentView> {
  late final _preview = ReportFilePreview(widget.store, widget.report);
  late final _image = _preview.load(widget.file);
  String? _status;
  bool _saving = false;

  Future<void> _open() async {
    try {
      await _preview.open(context, file: widget.file);
    } on Object {
      if (mounted) setState(() => _status = '附件暂时无法打开。');
    }
  }

  Future<void> _save() async {
    if (_saving) return;
    final file = widget.file;
    setState(() {
      _saving = true;
      _status = '正在保存';
    });
    try {
      final bytes = await _preview.load(file);
      if (!mounted) return;
      final saved = await _preview.save(
        file.name,
        file.mime,
        bytes,
        verifiedTaskFileHash(bytes, file.hash),
      );
      if (mounted) setState(() => _status = saved ? '已保存' : null);
    } on Object {
      if (mounted) setState(() => _status = '文件未保存，请稍后重试。');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final f = widget.file;
    final item = {'name': f.name, 'media_type': f.mime};
    final video = f.mime.startsWith('video/');
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (f.image && taskFileExtension(item) != 'svg')
            Semantics(
              button: true,
              label: '查看${f.name}',
              child: InkWell(
                onTap: _open,
                child: FutureBuilder<Uint8List>(
                  future: _image,
                  builder: (context, snapshot) {
                    if (snapshot.hasError) return const Text('图片暂时无法加载，轻触重试');
                    if (!snapshot.hasData) return const SizedBox(height: 180);
                    return OutlinedMedia(
                      radius: 12,
                      child: Image.memory(
                        snapshot.data!,
                        cacheWidth: 1080,
                        fit: BoxFit.contain,
                        errorBuilder: (_, _, _) =>
                            const Text('图片暂时无法预览，轻触查看原件'),
                      ),
                    );
                  },
                ),
              ),
            )
          else if (video || f.mime.startsWith('audio/'))
            TaskArtifactMedia(
              video: video,
              extension: taskFileExtension(item),
              load: () => _preview.load(f),
              download: IconButton(
                tooltip: '保存附件',
                onPressed: _saving ? null : _save,
                icon: const Icon(Icons.file_download_outlined),
              ),
            )
          else if (taskHtmlWork(item) || taskSvgWork(item))
            TaskHtmlThumbnail(
              svg: taskSvgWork(item),
              title: taskFileTitle(item),
              load: () => _preview.load(f),
              onOpen: _open,
            )
          else
            TaskFileLink(file: item, onOpen: _open),
          if (_status case final status?) Text(status),
        ],
      ),
    );
  }
}
