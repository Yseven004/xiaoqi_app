part of 'extension_market_page.dart';

class _MarkdownConversionPage extends StatefulWidget {
  const _MarkdownConversionPage({required this.cloud});
  final CapabilityCloudSync cloud;

  @override
  State<_MarkdownConversionPage> createState() =>
      _MarkdownConversionPageState();
}

class _MarkdownConversionPageState extends State<_MarkdownConversionPage> {
  var _abort = Completer<void>();
  bool _working = false;
  String? _name, _markdown, _error, _notice;

  static const _mimes = {
    'pdf': 'application/pdf',
    'docx':
        'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
    'pptx':
        'application/vnd.openxmlformats-officedocument.presentationml.presentation',
    'xlsx': 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
  };

  @override
  void initState() {
    super.initState();
    widget.cloud.emailSessionRevision.addListener(_accountChanged);
    widget.cloud.officialTools.addListener(_checkPolicy);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_pick());
    });
  }

  @override
  void dispose() {
    widget.cloud.emailSessionRevision.removeListener(_accountChanged);
    widget.cloud.officialTools.removeListener(_checkPolicy);
    _abort.complete();
    super.dispose();
  }

  void _checkPolicy() {
    if (!mounted || widget.cloud.toolAvailable(markdownPluginId)) return;
    _accountChanged();
    final route = ModalRoute.of(context);
    if (route != null && route.isActive) {
      Navigator.of(context).removeRoute(route);
    }
  }

  void _accountChanged() {
    _abort.complete();
    _abort = Completer<void>();
    setState(() {
      _working = false;
      _name = _markdown = _error = _notice = null;
    });
  }

  Future<void> _pick() async {
    if (!widget.cloud.toolAvailable(markdownPluginId)) return;
    if (_working) return;
    final abort = _abort;
    setState(() => _working = true);
    try {
      final picked = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: _mimes.keys.toList(),
      );
      if (abort.isCompleted || picked.isEmpty) return;
      final file = picked.first;
      final extension = file.extension?.toLowerCase();
      final mime = _mimes[extension];
      final path = file.path;
      if (mime == null || path == null) {
        throw const FormatException('无法读取所选文件');
      }
      setState(() {
        _name = file.name;
        _markdown = null;
        _error = null;
        _notice = null;
      });
      final cloud = widget.cloud;
      final authorization = (await cloud
          .authenticatedHeaders())['Authorization'];
      if (abort.isCompleted) return;
      final started = await cloud.createAttachment(
        path: path,
        name: file.name,
        mimeType: mime,
        expectedAuthorization: authorization,
        attachmentProfile: documentMarkItDownAttachmentProfile,
        abortTrigger: abort.future,
      );
      final id = started['id'];
      if (id is! String || id.isEmpty) {
        throw const FormatException('服务端没有创建转换任务');
      }
      verifyAttachmentConversionProfile(
        started,
        profile: documentMarkItDownAttachmentProfile,
        sourceFormat: extension!,
      );
      final request = await cloud.readAttachment(
        id,
        mode: 'full',
        expectedAuthorization: authorization,
        abortTrigger: abort.future,
      );
      await cloud.waitForAttachment(
        id,
        initial: request,
        expectedAuthorization: authorization,
        abortTrigger: abort.future,
      );
      final result = await cloud.exportAttachmentMarkdown(
        id,
        expectedAuthorization: authorization,
        abortTrigger: abort.future,
      );
      final markdown = result['markdown'];
      if (markdown is! String || markdown.trim().isEmpty) {
        throw const FormatException('文件中没有可转换的文字');
      }
      if (abort.isCompleted) return;
      setState(() {
        _markdown = markdown;
        final skipped = result['skipped_pdf_pages'];
        if (skipped is List && skipped.isNotEmpty) {
          _notice = '无法提取文字的 PDF 页码：${skipped.join('、')}';
        }
      });
    } catch (error) {
      if (!abort.isCompleted) setState(() => _error = '文档转换失败：$error');
    } finally {
      if (!abort.isCompleted) setState(() => _working = false);
    }
  }

  Future<void> _export() async {
    final abort = _abort;
    final markdown = _markdown;
    final name = _name;
    if (_working || markdown == null || name == null) return;
    final stem = name.replaceFirst(RegExp(r'\.[^.]+$'), '');
    setState(() => _working = true);
    try {
      final path = await FilePicker.saveFile(
        dialogTitle: '保存 Markdown',
        fileName: '$stem.md',
        bytes: Uint8List.fromList(utf8.encode(markdown)),
      );
      if (path != null && mounted && !abort.isCompleted) {
        AppToast.show(context, '已保存 Markdown');
      }
    } catch (error) {
      if (mounted && !abort.isCompleted) AppToast.show(context, '保存失败：$error');
    } finally {
      if (!abort.isCompleted) setState(() => _working = false);
    }
  }

  @override
  Widget build(BuildContext context) => Theme(
    data: marketTheme(context),
    child: MarketFrame(
      children: [
        const _BuiltinTitle('文档转 Markdown'),
        marketHeading(
          _name ?? '选择文档',
          subtitle: '支持 PDF、Word、PowerPoint 和 Excel 文件。',
        ),
        if (_working && _markdown == null) const Text('正在处理文档…'),
        if (_error case final error?) Text(error),
        if (_notice case final notice?)
          Text(notice, style: const TextStyle(color: marketMuted)),
        if (_markdown case final text?) ...[
          marketSection('Markdown'),
          SelectableText(
            text.length > 32000 ? text.substring(0, 32000) : text,
            style: const TextStyle(fontFamily: 'monospace', height: 1.5),
          ),
          if (text.length > 32000) const Text('仅预览前 32000 字符，保存后可查看全文'),
        ],
      ],
      footer: Row(
        children: [
          if (_markdown != null) ...[
            Expanded(child: marketButton('重新选择', _working ? null : _pick)),
            const SizedBox(width: 10),
          ],
          Expanded(
            child: marketButton(
              _markdown == null ? '选择文件' : '保存 Markdown',
              _working
                  ? null
                  : _markdown == null
                  ? _pick
                  : _export,
              primary: true,
              radius: 14,
              height: 52,
            ),
          ),
        ],
      ),
    ),
  );
}
