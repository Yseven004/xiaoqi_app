part of 'extension_market_page.dart';

Widget _previewSaveButton(
  String label,
  VoidCallback onPressed, {
  bool forSkill = false,
}) => Padding(
  padding: const EdgeInsetsDirectional.only(end: 12),
  child: marketDialogButton(
    label,
    onPressed,
    primary: true,
    primaryColor: forSkill
        ? const Color(0xFFE4F2E8)
        : const Color(0xFF0069D9),
    primaryForegroundColor: forSkill ? marketSuccess : null,
    height: forSkill ? 38 : 48,
    fontSize: forSkill ? 13 : 14,
    padding: EdgeInsets.symmetric(horizontal: forSkill ? 9 : 12, vertical: 4),
  ),
);

class _MarketAuthoringPage extends StatefulWidget {
  const _MarketAuthoringPage({
    required this.kind,
    this.draft,
    this.record,
    this.cloud,
  });

  final CapabilityKind kind;
  final CapabilityDraft? draft;
  final CapabilityRecord? record;
  final CapabilityCloudSync? cloud;

  @override
  State<_MarketAuthoringPage> createState() => _MarketAuthoringPageState();
}

class _MarketAuthoringPageState extends State<_MarketAuthoringPage> {
  final _import = MarketImportController();

  @override
  Widget build(BuildContext context) => MarketSkillEditor(
    cloud: widget.cloud,
    draft: widget.draft,
    record: widget.record,
    kind: widget.kind,
    importController: _import,
    openMcp: widget.kind == CapabilityKind.plugin && widget.record == null
        ? () async {
            FocusManager.instance.primaryFocus?.unfocus();
            final saved = await showMarketMcpConnection(
              context,
              cloud: widget.cloud,
            );
            if (saved != null && context.mounted) {
              AppToast.show(context, 'MCP 已保存');
            }
          }
        : null,
    openPreview: _preview,
    contentBuilder: (_, onDraft, onBusy) => _PackageImportDialog(
      skill: widget.kind == CapabilityKind.skill,
      upload: true,
      forEditor: true,
      onDraft: onDraft,
      onBusy: onBusy,
      controller: _import,
      cloud: widget.cloud,
    ),
  );

  Future<bool?> _preview(BuildContext context, CapabilityDraft draft) {
    final info = draft.presentation;
    final isPlugin = draft.kind == CapabilityKind.plugin;
    final entry = _MarketEntry(
      id: draft.id,
      name: info['title']?.toString().trim().isNotEmpty == true
          ? info['title'].toString()
          : draft.name,
      description: _marketIntro(
        _marketField(info['short_description']) ?? draft.description,
      ),
      kind: isPlugin ? ExtensionKind.plugin : ExtensionKind.skill,
      author: info['display_developer']?.toString() ?? '',
      url: info['project_url']?.toString(),
      examples: (info['examples'] as List? ?? const [])
          .whereType<String>()
          .toList(),
      publication: {
        'presentation': info,
        'description': draft.description,
        'curated_capability_id':
            ?widget.record?.source['curated_capability_id'],
      },
    );
    return Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (routeContext) => _UnifiedDetailPage(
          entry: entry,
          pageTitle: isPlugin ? '插件预览' : '技能预览',
          version: info['display_version']?.toString(),
          projectLabel: info['project_label']?.toString(),
          actionLabel: '返回编辑',
          onAction: () => Navigator.pop(routeContext, false),
          skills: isPlugin
              ? _detailPluginSkills(routeContext, entry, files: draft.files)
              : const [],
          source: isPlugin ? null : draft.content,
          topAction: _previewSaveButton(
            '保存到我的${isPlugin ? '插件' : '技能'}',
            () => Navigator.pop(routeContext, true),
            forSkill: !isPlugin,
          ),
        ),
      ),
    );
  }
}

class _PackageImportDialog extends StatefulWidget {
  const _PackageImportDialog({
    this.url,
    this.upload = false,
    this.skill = false,
    this.update,
    this.forEditor = false,
    this.onDraft,
    this.onBusy,
    this.controller,
    this.cloud,
  });
  final String? url;
  final bool upload, skill;
  final CapabilityRecord? update;
  final bool forEditor;
  final Future<bool> Function(CapabilityDraft)? onDraft;
  final ValueChanged<bool>? onBusy;
  final MarketImportController? controller;
  final CapabilityCloudSync? cloud;
  @override
  State<_PackageImportDialog> createState() => _PackageImportDialogState();
}

class _PackageImportDialogState extends State<_PackageImportDialog> {
  final _url = TextEditingController();
  late final _cloud = widget.cloud ?? CapabilityCloudSync.instance;
  Map<String, dynamic>? _inspection, _policy;
  PlatformFile? _file;
  int _fileSize = 0;
  List<int>? _checkedBytes;
  bool _busy = false, _upload = false, _loadingPolicy = false;
  String? _error, _jobId;
  String _progress = '';
  bool get _hasFile => _file != null;
  @override
  void initState() {
    super.initState();
    _upload = widget.upload;
    _url.text =
        widget.url ?? widget.update?.source['requested_url']?.toString() ?? '';
    if (_upload && widget.onDraft == null) unawaited(_loadPolicy());
    widget.controller?.read = _inspect;
    widget.controller?.pick = _choose;
  }

  @override
  void dispose() {
    widget.controller?.read = null;
    widget.controller?.pick = null;
    _url.dispose();
    super.dispose();
  }

  Future<void> _loadPolicy() async {
    setState(() {
      _loadingPolicy = true;
      _error = null;
    });
    try {
      final policy = await _cloud.capabilityImportPolicy();
      if (mounted) setState(() => _policy = policy);
    } catch (_) {
      if (mounted) setState(() => _error = '暂时无法读取上传限制，请重试。');
    } finally {
      if (mounted) setState(() => _loadingPolicy = false);
    }
  }

  Future<void> _choose() async {
    if (_busy ||
        _loadingPolicy ||
        (widget.onDraft == null && _url.text.trim().isNotEmpty)) {
      return;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    if (_policy == null) await _loadPolicy();
    if (!mounted || _policy == null) return;
    try {
      final allowedExtensions = marketUploadExtensions(
        skill: widget.skill,
        policy: _policy,
      );
      if (allowedExtensions.isEmpty) {
        throw const FormatException('无法取得支持的文件格式，请稍后重试。');
      }
      final android =
          !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
      final pickerExtensions = android
          ? marketAndroidPickerExtensions(skill: widget.skill, policy: _policy)
          : allowedExtensions;
      if (pickerExtensions.isEmpty) {
        throw const FormatException('无法取得支持的文件格式，请稍后重试。');
      }
      final file = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: pickerExtensions,
        dialogTitle: widget.skill ? '选择技能文件' : '选择插件文件',
      );
      if (file == null || !mounted) return;
      final size = await file.length();
      if (!mounted) return;
      if (size == null) {
        throw const FormatException('无法读取所选文件大小，请重新选择。');
      }
      final validationError = validateMarketUpload(
        name: file.name,
        size: size,
        skill: widget.skill,
        policy: _policy,
      );
      if (validationError != null) throw FormatException(validationError);
      setState(() {
        _upload = true;
        _file = file;
        _fileSize = size;
        if (widget.onDraft == null) _url.clear();
        _inspection = null;
        _checkedBytes = null;
        _error = null;
      });
      widget.controller?.invalidateSource?.call();
      widget.controller?.hasSource = true;
      widget.controller?.sync(ready: false, attempted: false);
    } catch (error) {
      if (mounted) {
        setState(
          () => _error = error is FormatException
              ? error.message
              : error.toString(),
        );
      }
    }
  }

  bool _canImportCandidate(Map candidate) =>
      candidate['kind'] == (widget.skill ? 'skill' : 'plugin') &&
      (widget.skill
          ? candidate['status'] == 'supported'
          : candidate['status'] != 'unsupported');

  Future<void> _inspect() async {
    if (_busy) return;
    FocusManager.instance.primaryFocus?.unfocus();
    widget.controller?.sync(ready: false, attempted: true);
    if (!_upload) {
      final uri = Uri.tryParse(_url.text.trim());
      if (uri == null ||
          uri.scheme != 'https' ||
          uri.host != 'github.com' ||
          uri.pathSegments.length < 2 ||
          uri.userInfo.isNotEmpty) {
        setState(() => _error = '填写公开 GitHub 仓库或子目录的完整 HTTPS 链接。');
        return;
      }
    }
    widget.onBusy?.call(true);
    widget.controller?.sync(ready: false, busy: true);
    setState(() {
      _busy = true;
      _error = null;
      _jobId = null;
      _inspection = null;
      _progress = '正在读取清单、固定来源和检查依赖…';
    });
    try {
      Map<String, dynamic> result;
      if (_upload) {
        final file = _file;
        if (file == null) throw const FormatException('请先选择文件');
        final limit = (_policy!['max_archive_bytes'] as num).toInt();
        final currentSize = await file.length();
        if (currentSize == null || currentSize <= 0 || currentSize > limit)
          throw const FormatException('文件大小已变化，请重新选择');
        final bytes = await file.readAsBytes();
        if (bytes.isEmpty || bytes.length > limit)
          throw const FormatException('文件大小已变化，请重新选择');
        result = await _cloud.inspectCapabilityUpload(
          fileName: file.name,
          bytes: bytes,
          onJob: _onJob,
        );
        _checkedBytes = bytes;
      } else {
        result = await _cloud.runImportOperation({
          'url': _url.text.trim(),
        }, onJob: _onJob);
      }
      if (mounted) {
        final inspection = Map<String, dynamic>.from(
          result['inspection'] as Map,
        );
        setState(() => _inspection = inspection);
        final candidates = inspection['candidates'] as List? ?? const [];
        if (widget.forEditor &&
            candidates.isNotEmpty &&
            !candidates.whereType<Map>().any(
              (c) => c['kind'] == (widget.skill ? 'skill' : 'plugin'),
            )) {
          throw FormatException(
            '所选内容不属于${widget.skill ? '技能' : '插件'}，请切换到对应入口导入。',
          );
        }
        widget.controller?.sync(ready: false);
        if (widget.forEditor) {
          final importable =
              candidates.whereType<Map>().where(_canImportCandidate).toList();
          if (candidates.isEmpty) {
            throw const FormatException('未识别到技能或插件，请检查必要文件和压缩包结构。');
          }
          if (importable.isEmpty) {
            throw const FormatException('无法识别有效的扩展内容，请检查必要文件和压缩包结构。');
          }
          if (importable.length == 1) await _install(importable.single);
        }
      }
    } catch (error) {
      if (mounted) {
        setState(
          () => _error = error is FormatException
              ? error.message
              : capabilitySyncFailureFor(error)?.message ??
                  (widget.onDraft == null
                      ? error.toString()
                      : '读取失败，请检查来源和网络后重试。'),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
      widget.controller?.sync(busy: false);
      widget.onBusy?.call(false);
    }
  }

  void _onJob(String id) {
    if (mounted) setState(() => _jobId = id);
  }

  Future<void> _install(Map candidate) async {
    widget.onBusy?.call(true);
    setState(() {
      _busy = true;
      _jobId = null;
      _error = null;
      _progress = widget.forEditor ? '正在读取已检查的扩展内容…' : '正在安装固定版本，成功前不会显示为已安装…';
    });
    try {
      if (widget.forEditor) {
        final draft = await _cloud.inspectedSkillDraft(
          _inspection!['id'].toString(),
          candidate['id'].toString(),
        );
        if (mounted) {
          if (widget.onDraft != null) {
            final accepted = await widget.onDraft!(
              draft.copyWith(
                importSource: {
                  ...draft.importSource,
                  'type': _upload
                      ? (_file?.name.toLowerCase().endsWith('.md') == true
                            ? 'document'
                            : 'archive')
                      : 'github',
                  if (_upload) 'bytes': _fileSize,
                  if (!_upload) 'url': _url.text.trim(),
                },
                presentation: {
                  ...draft.presentation,
                  'display_source':
                      draft.presentation['display_source'] ??
                      (_upload
                          ? _file?.name.toLowerCase().endsWith('.md') == true
                                ? '本地文件'
                                : '本地压缩包'
                          : 'GitHub'),
                },
              ),
            );
            if (mounted)
              setState(() {
                if (accepted) _inspection = null;
              });
            widget.controller?.sync(ready: accepted);
          } else {
            Navigator.pop(context, draft);
          }
        }
        return;
      }
      if (_upload &&
          widget.skill &&
          candidate['kind'] == 'skill' &&
          candidate['status'] == 'supported' &&
          widget.update == null) {
        final draft = skillDraftFromUpload(
          fileName: _file!.name,
          bytes: _checkedBytes!,
          root: candidate['root']?.toString() ?? '',
          policy: _policy!,
        );
        if (mounted) Navigator.pop(context, draft);
        return;
      }
      await _cloud.runImportOperation(
        {
          'inspection_id': _inspection!['id'],
          'candidate_id': candidate['id'],
          if (widget.update != null) 'update_id': widget.update!.id,
          if (widget.update != null)
            'expected_revision': widget.update!.cloudRevision,
        },
        install: true,
        onJob: _onJob,
      );
      if (mounted) Navigator.pop(context, true);
    } catch (error) {
      if (mounted) {
        setState(
          () => _error = capabilitySyncFailureFor(error)?.message ??
              (widget.onDraft == null
                  ? error.toString()
                  : '暂时无法导入所选内容，请重试。'),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
      widget.onBusy?.call(false);
    }
  }

  Future<void> _cancel() async {
    if (!_busy) {
      Navigator.pop(context);
      return;
    }
    if (_jobId == null) return;
    setState(() => _progress = '正在请求取消，等待服务器确认…');
    try {
      await _cloud.cancelImportOperation(_jobId!);
    } catch (error) {
      if (mounted) setState(() => _error = '取消失败：$error');
    }
  }

  String _size(int bytes) => formatMarketFileSize(bytes);

  void _clearSource() {
    if (_busy) return;
    final embedded = widget.onDraft != null;
    setState(() {
      _file = null;
      _fileSize = 0;
      _checkedBytes = null;
      _inspection = null;
      _error = null;
      _upload = embedded && _url.text.trim().isEmpty;
      if (!embedded) _url.clear();
    });
    widget.controller?.hasSource = embedded && _url.text.trim().isNotEmpty;
    widget.controller?.sync(ready: false, attempted: false);
  }

  Widget _sourceIcon() {
    final icon = _file?.name.toLowerCase().endsWith('.md') == true
        ? 'file-text'
        : 'archive';
    return marketIcon(icon, size: 50, color: marketInk);
  }

  @override
  Widget build(BuildContext context) =>
      widget.onDraft != null ? _embeddedImport() : _legacyImport();

  Widget _embeddedImport() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      LayoutBuilder(
        builder: (context, constraints) => SizedBox(
          height: (constraints.maxWidth / 2.5).clamp(158.0, 244.0),
          child: Stack(
            fit: StackFit.expand,
            children: [
              IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(16),
                    color: const Color(0xFFF8F9FA),
                  ),
                  child: SvgPicture.asset(
                    '${marketAssets}detail/upload-border.svg',
                    fit: BoxFit.fill,
                    excludeFromSemantics: true,
                  ),
                ),
              ),
              OutlinedButton(
                onPressed: _busy || _loadingPolicy ? null : _choose,
                style: OutlinedButton.styleFrom(
                  side: BorderSide.none,
                  foregroundColor: Colors.black,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                  ),
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    marketIcon(
                      'upload-document',
                      size: 37,
                      color: Colors.black,
                    ),
                    const SizedBox(height: 10),
                    Text(
                      _file?.name ?? (widget.skill ? '上传技能文件' : '上传插件文件'),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: marketAuthoringSection,
                    ),
                    const SizedBox(height: 5),
                    Text(
                      _file != null
                          ? '更换文件'
                          : widget.skill
                          ? '支持 SKILL.md 和技能压缩包'
                          : '支持插件压缩包',
                      style: const TextStyle(color: marketMuted),
                    ),
                  ],
                ),
              ),
              if (_file != null)
                Positioned(
                  right: 4,
                  top: 4,
                  child: marketIconButton(
                    'close',
                    '移除文件',
                    _busy ? null : _clearSource,
                  ),
                ),
            ],
          ),
        ),
      ),
      const SizedBox(height: 16),
      Row(
        children: [
          SvgPicture.asset(
            'assets/icons/extensions/github_mark.svg',
            width: 19,
            height: 19,
            excludeFromSemantics: true,
          ),
          const SizedBox(width: 8),
          const Text('从 GitHub 导入', style: marketAuthoringSection),
        ],
      ),
      const SizedBox(height: 8),
      marketAuthoringField(
        'GitHub 链接',
        _url,
        hint: 'https://github.com/...',
        keyboardType: TextInputType.url,
        enabled: !_busy,
        hideLabel: true,
        onChanged: (_) {
          widget.controller?.invalidateSource?.call();
          setState(() {
            _upload = _url.text.trim().isEmpty;
            _inspection = null;
            _error = null;
          });
          widget.controller?.hasSource =
              _hasFile || _url.text.trim().isNotEmpty;
          widget.controller?.sync(ready: false, attempted: false);
        },
      ),
      if (_hasFile && _url.text.trim().isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text(
            _upload ? '将读取所选文件' : '将读取 GitHub 链接',
            style: const TextStyle(color: marketMuted),
          ),
        ),
      if (_error case final error?)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Text(error, style: const TextStyle(color: Color(0xFFB3261E))),
        ),
      if (_busy) ...[
        Semantics(liveRegion: true, child: Text(_progress)),
        if (_jobId != null) marketLink('取消读取', _cancel, icon: 'close'),
      ] else if (_inspection?['candidates'] case final List candidates)
        for (final candidate in candidates.whereType<Map>().where(_canImportCandidate))
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(candidate['name']?.toString() ?? ''),
            subtitle: Text(candidate['description']?.toString() ?? ''),
            trailing: marketAuthoringButton('导入', () => _install(candidate)),
          ),
    ],
  );

  Widget _legacyImport() => MarketDialog(
    embedded: widget.onDraft != null,
    title: _upload
        ? widget.skill
              ? '上传技能'
              : '创建插件'
        : widget.update == null
        ? '从 GitHub 导入'
        : '检查并更新',
    canClose: !_busy,
    children: [
      if (_upload || widget.onDraft != null) ...[
        ConstrainedBox(
          constraints: BoxConstraints(
            minHeight: widget.onDraft != null ? 150 : 240,
          ),
          child: AspectRatio(
            aspectRatio: widget.onDraft != null
                ? 2.3
                : widget.skill
                ? 1.84
                : 1.98,
            child: Stack(
              children: [
                Positioned.fill(
                  child: IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: const Color(0xFFFAFAFA),
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: SvgPicture.asset(
                        '${marketAssets}detail/upload-border.svg',
                        fit: BoxFit.fill,
                        excludeFromSemantics: true,
                      ),
                    ),
                  ),
                ),
                SizedBox(
                  width: double.infinity,
                  height: double.infinity,
                  // Match the prototype's roomy upload area without fixing text height.
                  child: OutlinedButton(
                    onPressed:
                        _busy || _policy == null || _url.text.trim().isNotEmpty
                        ? null
                        : _choose,
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 18),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                      ),
                      side: BorderSide.none,
                      minimumSize: Size.zero,
                      backgroundColor: Colors.transparent,
                      disabledBackgroundColor: Colors.transparent,
                      foregroundColor: marketMuted,
                    ),
                    child: _hasFile
                        ? Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              _sourceIcon(),
                              const SizedBox(height: 12),
                              Text(
                                _file!.name,
                                textAlign: TextAlign.center,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 20,
                                  fontWeight: FontWeight.w600,
                                  color: marketInk,
                                ),
                              ),
                              const SizedBox(height: 10),
                              Text(
                                _size(_fileSize),
                                style: const TextStyle(
                                  color: marketCreationMuted,
                                  fontSize: 14,
                                ),
                              ),
                            ],
                          )
                        : widget.onDraft != null
                        ? Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              marketIcon(
                                'upload-document',
                                size: 40,
                                color: marketInk,
                              ),
                              const SizedBox(height: 10),
                              Text(
                                widget.skill ? '上传技能文件' : '上传插件文件',
                                style: const TextStyle(
                                  fontSize: 18,
                                  color: marketInk,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(height: 8),
                              Text(
                                _url.text.isNotEmpty
                                    ? '已填写 GitHub 链接，移除后可切换'
                                    : widget.skill
                                    ? '支持 SKILL.md 和技能压缩包'
                                    : '支持插件压缩包',
                                style: const TextStyle(
                                  fontSize: 13,
                                  color: marketMuted,
                                ),
                              ),
                            ],
                          )
                        : Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              marketIcon(
                                'upload-document',
                                size: 48,
                                color: marketInk,
                              ),
                              const SizedBox(height: 18),
                              Text(
                                _file?.name ??
                                    (widget.skill ? '拖入技能文件' : '拖入插件文件'),
                                textAlign: TextAlign.center,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 20,
                                  fontWeight: FontWeight.w600,
                                  color: marketInk,
                                  height: 1.65,
                                ),
                              ),
                              const SizedBox(height: 13),
                              if (_file == null)
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 22,
                                    vertical: 10,
                                  ),
                                  decoration: BoxDecoration(
                                    color: marketSoft,
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: const Text(
                                    '或上传文件',
                                    style: TextStyle(
                                      color: marketInk,
                                      fontSize: 16,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                )
                              else
                                Text(
                                  '${_size(_fileSize)} · 点击重新上传',
                                  style: const TextStyle(
                                    color: marketMuted,
                                    fontSize: 14,
                                  ),
                                ),
                              const SizedBox(height: 12),
                              Text(
                                _loadingPolicy
                                    ? '正在读取上传限制…'
                                    : widget.skill
                                    ? '支持 SKILL.md 和技能压缩包'
                                    : '支持插件压缩包',
                                style: const TextStyle(
                                  color: marketMuted,
                                  fontSize: 14,
                                ),
                              ),
                              if (_policy != null &&
                                  widget.onDraft == null) ...[
                                const SizedBox(height: 12),
                                Text(
                                  '压缩包最多 ${_size((_policy!['max_archive_bytes'] as num).toInt())}，${_policy!['max_files']} 个文件',
                                  style: const TextStyle(
                                    color: marketMuted,
                                    fontSize: 12,
                                  ),
                                ),
                              ],
                            ],
                          ),
                  ),
                ),
                if (_hasFile)
                  Positioned(
                    top: 4,
                    right: 4,
                    child: marketIconButton(
                      'close',
                      '移除文件',
                      _busy ? null : _clearSource,
                    ),
                  ),
              ],
            ),
          ),
        ),
        if (_error != null && _upload && widget.onDraft != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              _error!,
              style: const TextStyle(color: Color(0xFFA52B25), height: 1.65),
            ),
          ),
        const SizedBox(height: 18),
        if (widget.onDraft == null)
          marketLink(
            '从公开 GitHub 链接导入',
            _busy || _file != null
                ? null
                : () => setState(() {
                    _upload = false;
                    _inspection = null;
                    _error = null;
                  }),
          ),
      ],
      if (!_upload || widget.onDraft != null) ...[
        if (widget.onDraft != null) ...[
          const Padding(
            padding: EdgeInsets.only(top: 2, bottom: 8),
            child: Row(
              children: [
                Expanded(child: Divider(height: 1, color: marketLine)),
                Padding(
                  padding: EdgeInsets.symmetric(horizontal: 12),
                  child: Text(
                    '另一种方式',
                    style: TextStyle(color: marketMuted, fontSize: 13),
                  ),
                ),
                Expanded(child: Divider(height: 1, color: marketLine)),
              ],
            ),
          ),
          Row(
            children: [
              SvgPicture.asset(
                'assets/icons/extensions/github_mark.svg',
                width: 22,
                height: 22,
              ),
              const SizedBox(width: 10),
              const Text('从 GitHub 上导入', style: TextStyle(fontSize: 18)),
            ],
          ),
          const SizedBox(height: 4),
        ],
        if (widget.onDraft == null) ...[
          const Text(
            '粘贴公开仓库或子目录链接，先检查，再添加。',
            style: TextStyle(color: marketMuted, height: 1.65),
          ),
          const SizedBox(height: 18),
        ],
        TextField(
          controller: _url,
          key: const ValueKey('import-github-url'),
          style: const TextStyle(
            fontFamily: 'NotoSansCJKSC',
            fontSize: 16,
            color: marketCreationMuted,
          ),
          enabled: !_busy && !_hasFile,
          keyboardType: TextInputType.url,
          onChanged: (_) {
            widget.controller?.invalidateSource?.call();
            setState(() {
              _upload = false;
              _inspection = null;
              _error = null;
            });
            widget.controller?.hasSource = _url.text.trim().isNotEmpty;
            widget.controller?.sync(ready: false, attempted: false);
          },
          decoration: InputDecoration(
            labelText: widget.onDraft == null ? 'GitHub 链接' : null,
            hintText: 'https://github.com/...',
            prefixIcon: Padding(
              padding: const EdgeInsets.all(13),
              child: marketIcon('link', size: 20, color: marketMuted),
            ),
            suffixIcon: widget.onDraft != null && _url.text.isNotEmpty
                ? marketIconButton(
                    'close',
                    '移除 GitHub 来源',
                    _busy ? null : _clearSource,
                  )
                : null,
            filled: true,
            fillColor: marketSoft,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: BorderSide.none,
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: BorderSide.none,
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: const BorderSide(color: marketInk, width: 1.5),
            ),
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 16,
              vertical: 16,
            ),
          ),
        ),
        if (_hasFile)
          const Padding(
            padding: EdgeInsets.only(top: 8),
            child: Text(
              '已选择文件，移除后可切换',
              style: TextStyle(color: marketMuted, fontSize: 13),
            ),
          ),
      ],
      if (_busy)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 18),
          child: Semantics(liveRegion: true, child: Text(_progress)),
        ),
      if (_error != null && (!_upload || widget.onDraft == null))
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Text(
            _error!,
            style: const TextStyle(color: Color(0xFFA52B25), height: 1.65),
          ),
        ),
      if (_upload && _policy == null && !_loadingPolicy)
        marketDialogButton('重新读取限制', _loadPolicy),
      if (_inspection != null) ...[
        const SizedBox(height: 18),
        SelectableText(
          '固定来源：${_inspection!['commit'] ?? _inspection!['archive_sha256'] ?? '见检查记录'}',
        ),
        if ((_inspection!['candidates'] as List? ?? []).isEmpty)
          const Text('没有找到符合格式的技能或技能型插件。'),
        for (final candidate
            in (_inspection!['candidates'] as List? ?? []).whereType<Map>())
          Container(
            padding: const EdgeInsets.symmetric(vertical: 16),
            decoration: const BoxDecoration(
              border: Border(bottom: BorderSide(color: marketLine)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${candidate['name']} · ${candidate['status'] == 'supported'
                      ? '可安装'
                      : candidate['status'] == 'partial'
                      ? '部分支持'
                      : '暂不支持'}',
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 8),
                Text(candidate['description']?.toString() ?? ''),
                for (final warning in candidate['warnings'] as List? ?? [])
                  Text(
                    warning.toString(),
                    style: const TextStyle(color: marketMuted, height: 1.6),
                  ),
                for (final component
                    in (candidate['components'] as List? ?? [])
                        .whereType<Map>())
                  Text(
                    '${component['name']}：${component['status'] == 'supported' ? '格式支持，任务效果未验证' : (component['issues'] as List? ?? []).join('；')}',
                    style: const TextStyle(color: marketMuted, height: 1.6),
                  ),
                const SizedBox(height: 10),
                marketDialogButton(
                  widget.forEditor
                      ? '导入'
                      : candidate['status'] == 'partial'
                      ? '仅安装支持的技能'
                      : widget.update == null
                      ? _upload && widget.skill && candidate['kind'] == 'skill'
                            ? '在编辑器中查看'
                            : '安装'
                      : '更新',
                  _busy ||
                          candidate['status'] == 'unsupported' ||
                          widget.forEditor &&
                              (candidate['kind'] !=
                                      (widget.skill ? 'skill' : 'plugin') ||
                                  widget.skill &&
                                      candidate['status'] != 'supported')
                      ? null
                      : () => _install(candidate),
                  primary: true,
                ),
              ],
            ),
          ),
      ],
    ],
    actions: widget.onDraft != null
        ? const []
        : [
            if (widget.onDraft == null || _busy)
              marketDialogButton(
                '取消',
                _busy && _jobId == null ? null : _cancel,
              ),
            marketDialogButton(
              _busy
                  ? '正在处理…'
                  : _inspection == null
                  ? '读取内容'
                  : '重新检查',
              _busy || _upload && (_loadingPolicy || _file == null)
                  ? null
                  : _inspect,
              primary: true,
            ),
          ],
  );
}

Future<McpConnectionRecord?> showMarketMcpConnection(
  BuildContext context, {
  CapabilityCloudSync? cloud,
  McpConnectionRecord? connection,
  String? initialName,
  String? initialUrl,
  bool Function()? stillActive,
  bool forAgentSetup = false,
}) => Navigator.push<McpConnectionRecord>(
  context,
  MaterialPageRoute(
    builder: (_) => _McpConnectionPage(
      cloud: cloud ?? CapabilityCloudSync.instance,
      connection: connection,
      initialName: initialName,
      initialUrl: initialUrl,
      stillActive: stillActive,
      forAgentSetup: forAgentSetup,
    ),
  ),
);

class _McpConnectionPage extends StatefulWidget {
  const _McpConnectionPage({
    required this.cloud,
    required this.forAgentSetup,
    this.connection,
    this.initialName,
    this.initialUrl,
    this.stillActive,
  });

  final CapabilityCloudSync cloud;
  final McpConnectionRecord? connection;
  final String? initialName, initialUrl;
  final bool Function()? stillActive;
  final bool forAgentSetup;

  @override
  State<_McpConnectionPage> createState() => _McpConnectionPageState();
}

class _McpConnectionPageState extends State<_McpConnectionPage> {
  final _name = TextEditingController();
  final _url = TextEditingController();
  final _token = TextEditingController();
  final _fields = MarketAuthoringFields();
  MarketAuthoringTab _tab = MarketAuthoringTab.content;
  Map<String, dynamic> _icon = const {'icon_asset': 'mcp', 'icon_data': ''};
  List<Map<String, dynamic>> _tools = const [];
  int? _toolCount;
  late final int _sessionRevision;
  bool _testing = false, _saving = false;
  bool get _busy => _testing || _saving;
  String? _error;
  McpConnectionRecord? _saved;
  McpConnectionRecord? get _connection => _saved ?? widget.connection;
  bool get _mayEditIdentity =>
      !widget.forAgentSetup && widget.connection?.catalogId == null;
  bool get _sameAccount =>
      widget.cloud.emailSessionRevision.value == _sessionRevision &&
      widget.stillActive?.call() != false;

  @override
  void initState() {
    super.initState();
    _sessionRevision = widget.cloud.emailSessionRevision.value;
    final connection = widget.connection;
    _name.text = connection?.name ?? widget.initialName ?? '';
    _url.text = connection?.url ?? widget.initialUrl ?? '';
    if (connection != null) {
      final display = marketConnectionPresentation(connection);
      _icon = {
        ...connection.icon,
        'icon_data': ?display['icon_data'],
        'asset_path': ?marketPresentationAsset(display),
      };
    }
    _tools = connection?.tools ?? const [];
    _toolCount = connection?.isReady == true ? connection?.toolCount : null;
    _fields.restore(connection?.presentation ?? const {});
  }

  @override
  void dispose() {
    _name.dispose();
    _url.dispose();
    _token.clear();
    _token.dispose();
    _fields.dispose();
    super.dispose();
  }

  void _credentialsChanged(String _) => setState(() {
    _error = null;
    _toolCount = null;
    _tools = const [];
  });

  Future<void> _chooseIcon() async {
    final icon = await chooseSkillIcon(context, _icon, defaultAsset: 'mcp');
    if (icon != null && mounted) setState(() => _icon = icon);
  }

  void _leave() {
    FocusManager.instance.primaryFocus?.unfocus();
    Navigator.pop(
      context,
      _sameAccount && !widget.forAgentSetup ? _saved : null,
    );
  }

  Future<void> _submit({required bool test}) async {
    if (_busy) return;
    if (!_sameAccount) {
      _leave();
      return;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    final name = _name.text.trim();
    if (name.isEmpty) {
      setState(() => _error = '请填写连接名称。');
      return;
    }
    if (name.length > 80) {
      setState(() => _error = '连接名称最多 80 个字符。');
      return;
    }
    final urlError = validateMcpServerUrl(_url.text);
    if (urlError != null) {
      setState(() => _error = urlError);
      return;
    }
    final displayError = _fields.summaryLength > marketSummaryLimit
        ? '请将简介精简到 24 字以内。'
        : _fields.informationError ?? _fields.examplesError;
    if (!test && displayError != null) {
      setState(() {
        _error = displayError;
        if (_fields.informationError != null) {
          _tab = MarketAuthoringTab.information;
        } else if (_fields.examplesError != null) {
          _tab = MarketAuthoringTab.examples;
        }
      });
      return;
    }
    setState(() {
      _testing = test;
      _saving = !test;
      _error = null;
      if (test) {
        _toolCount = null;
        _tools = const [];
      }
    });
    try {
      final url = Uri.parse(_url.text.trim()).toString();
      final token = _token.text.trim();
      final cloud = widget.cloud;
      final previous = _connection;
      if (test) {
        final useSavedConnection =
            previous != null && previous.url == url && token.isEmpty;
        final result = useSavedConnection
            ? await cloud.testMcpConnection(previous.id)
            : await cloud.testMcpConnectionDraft(
                id: previous?.id,
                name: name,
                url: url,
                bearerToken: token.isEmpty ? null : token,
              );
        if (useSavedConnection) cloud.invalidateMarketCache('connections');
        if (!mounted) return;
        if (!_sameAccount) {
          _leave();
          return;
        }
        setState(() {
          _tools = (result['tools'] as List? ?? const [])
              .whereType<Map>()
              .map((tool) => Map<String, dynamic>.from(tool))
              .toList();
          _toolCount = (result['tool_count'] as num?)?.toInt() ?? _tools.length;
          _tab = MarketAuthoringTab.content;
        });
        return;
      }
      final saved = await cloud.saveMcpConnection(
        id: previous?.id,
        name: name,
        url: url,
        bearerToken: token.isEmpty ? null : token,
        icon: _mayEditIdentity ? _icon : null,
        presentation: _mayEditIdentity ? _fields.presentation : null,
      );
      if (!mounted) return;
      if (!_sameAccount) {
        _leave();
        return;
      }
      if (saved.id.isEmpty ||
          saved.url != url ||
          (previous != null && saved.id != previous.id)) {
        throw StateError('MCP 连接与当前配置不匹配');
      }
      _saved = saved;
      await cloud.testMcpConnection(saved.id);
      if (!mounted) return;
      if (!_sameAccount) {
        _saved = null;
        _leave();
        return;
      }
      cloud.invalidateMarketCache('connections');
      final checked = (await cloud.listMcpConnections())
          .where((record) => record.id == saved.id && record.url == saved.url)
          .firstOrNull;
      if (!mounted) return;
      if (!_sameAccount) {
        _saved = null;
        _leave();
        return;
      }
      if (checked?.isReady != true ||
          (widget.forAgentSetup &&
              ((checked!.authMode == 'bearer' && !checked.hasBearerToken) ||
                  (checked.toolCount ?? 0) == 0))) {
        setState(
          () => _error =
              checked?.isReady == true && (checked?.toolCount ?? 0) == 0
              ? '未发现可用工具，请确认服务已提供工具后重试。'
              : '连接尚未就绪，请检查地址和访问令牌后重试。',
        );
        return;
      }
      Navigator.pop(context, checked);
    } catch (_) {
      if (mounted && _sameAccount) {
        setState(
          () => _error = test
              ? '测试连接失败，请检查服务器地址、网络和访问令牌后重试。'
              : _saved == null
              ? '保存失败，请检查网络后重试。'
              : '连接已保存，暂未就绪。请检查服务器后重试。',
        );
      }
    } finally {
      if (mounted) setState(() => _testing = _saving = false);
    }
  }

  Future<void> _preview() async {
    FocusManager.instance.primaryFocus?.unfocus();
    final info = _fields.presentation;
    final connection = McpConnectionRecord(
      id: _connection?.id ?? '',
      catalogId: _connection?.catalogId,
      name: _name.text.trim(),
      url: _url.text.trim(),
      status: _toolCount == null
          ? McpInstallationState.connecting
          : McpInstallationState.ready,
      // Preview state never exposes stored credentials or the connection URI as a website.
      hasBearerToken: false,
      icon: _icon,
      presentation: info,
      toolCount: _toolCount,
      tools: _tools,
    );
    final save = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (routeContext) => _UnifiedDetailPage(
          entry: _MarketEntry.fromMcp(null, connection),
          pageTitle: 'MCP 预览',
          actionLabel: '返回编辑',
          onAction: () => Navigator.pop(routeContext, false),
          topAction: _previewSaveButton(
            '保存 MCP',
            () => Navigator.pop(routeContext, true),
          ),
          status: _toolCount == null ? '待连接' : '已连接',
          connected: _toolCount != null,
          tools: [
            for (final tool in _tools)
              _DetailRow.tool(routeContext, tool, provider: _name.text.trim()),
          ],
        ),
      ),
    );
    if (save == true && mounted) await _submit(test: false);
  }

  Widget _toolList() {
    if (_toolCount == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            liveRegion: true,
            child: Row(
              children: [
                const DecoratedBox(
                  decoration: BoxDecoration(
                    color: Color(0xFF398451),
                    shape: BoxShape.circle,
                  ),
                  child: SizedBox.square(dimension: 10),
                ),
                const SizedBox(width: 9),
                const Text('连接成功', style: marketAuthoringSection),
                const SizedBox(width: 14),
                Text(
                  '发现 $_toolCount 个工具',
                  style: const TextStyle(color: marketMuted),
                ),
              ],
            ),
          ),
          if (_tools.isNotEmpty) ...[
            const SizedBox(height: 10),
            Material(
              color: const Color(0xFFEDF0F3),
              borderRadius: BorderRadius.circular(10),
              clipBehavior: Clip.antiAlias,
              child: Column(
                children: [
                  for (final tool in _tools)
                    ListTile(
                      leading: const SkillPresentationIcon(
                        {},
                        size: 37,
                        defaultAsset: 'tool',
                      ),
                      title: Text(
                        tool['name']?.toString() ?? '',
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      subtitle: tool['description'] == null
                          ? null
                          : Text(tool['description'].toString()),
                      onTap: _busy
                          ? null
                          : () => showExtensionToolDetails(
                              context,
                              tool,
                              provider: _name.text.trim(),
                            ),
                    ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_busy,
    child: MarketAuthoringFrame(
      title: widget.connection == null && !widget.forAgentSetup
          ? '新建 MCP'
          : '连接设置',
      back: _busy ? null : _leave,
      name: _name,
      onNameChanged: (_) => setState(() {}),
      fields: _fields,
      kindLabel: 'MCP',
      icon: _icon,
      catalogId: _connection?.catalogId,
      defaultIcon: 'mcp',
      changeIcon: _mayEditIdentity ? _chooseIcon : null,
      editable: !_busy && _mayEditIdentity,
      tab: _tab,
      contentLabel: '连接',
      changeTab: (value) => setState(() => _tab = value),
      topAction: TextButton(
        style: TextButton.styleFrom(foregroundColor: Colors.black),
        onPressed: _mayEditIdentity && !_busy && _name.text.trim().isNotEmpty
            ? _preview
            : null,
        child: const Text('预览'),
      ),
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          marketAuthoringField(
            '服务器地址',
            _url,
            hint: 'https://',
            enabled: !_busy,
            readOnly: !_mayEditIdentity,
            keyboardType: TextInputType.url,
            onChanged: (value) {
              _token.clear();
              _credentialsChanged(value);
            },
          ),
          const SizedBox(height: 14),
          marketAuthoringField(
            '访问令牌',
            _token,
            hint: _connection?.hasBearerToken == true &&
                    _connection?.url == _url.text.trim()
                ? '留空保留已保存的令牌'
                : '服务器需要时填写',
            enabled: !_busy,
            obscure: true,
            onChanged: _credentialsChanged,
          ),
          _toolList(),
        ],
      ),
      feedback: _error == null
          ? null
          : Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Semantics(
                liveRegion: true,
                child: Text(
                  _error!,
                  style: const TextStyle(color: Color(0xFFB3261E)),
                ),
              ),
            ),
      actions: marketAuthoringActions(
        marketAuthoringButton(
          _testing ? '测试中…' : '测试连接',
          _busy ? null : () => _submit(test: true),
        ),
        marketAuthoringButton(
          _saving ? '保存中…' : '保存 MCP',
          _busy ? null : () => _submit(test: false),
          primary: true,
        ),
      ),
    ),
  );
}
