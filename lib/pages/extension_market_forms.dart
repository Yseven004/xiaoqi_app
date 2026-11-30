part of 'extension_market_page.dart';

class _PackageImportDialog extends StatefulWidget {
  const _PackageImportDialog({
    this.url,
    this.upload = false,
    this.skill = false,
    this.update,
    this.forEditor = false,
    this.onMcp,
    this.onDraft,
    this.onBusy,
    this.controller,
    this.initialDraft,
    this.cloud,
    super.key,
  });
  final String? url;
  final bool upload, skill;
  final CapabilityRecord? update;
  final bool forEditor;
  final VoidCallback? onMcp;
  final Future<bool> Function(CapabilityDraft)? onDraft;
  final ValueChanged<bool>? onBusy;
  final MarketImportController? controller;
  final CapabilityDraft? initialDraft;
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
  String? _error, _jobId, _acceptedName, _acceptedKind;
  String _progress = '';
  bool get _hasFile =>
      _file != null || (_acceptedName != null && _acceptedKind != 'github');
  @override
  void initState() {
    super.initState();
    _upload = widget.upload;
    final initial = widget.initialDraft;
    if (initial != null &&
        initial.kind ==
            (widget.skill ? CapabilityKind.skill : CapabilityKind.plugin)) {
      final source = initial.importSource;
      _acceptedName = source.isNotEmpty && source['type'] != 'github'
          ? initial.presentation['title']?.toString() ?? initial.name
          : null;
      _acceptedKind = source['type']?.toString();
      _fileSize = (source['bytes'] as num?)?.toInt() ?? 0;
      if (source.isEmpty &&
          (initial.content.isNotEmpty || initial.files.isNotEmpty)) {
        _acceptedName =
            initial.presentation['title']?.toString() ?? initial.name;
        _acceptedKind = widget.skill ? 'document' : 'archive';
        _fileSize = -1;
      }
      if (source['type'] == 'github')
        _url.text = source['url']?.toString() ?? '';
    }
    if (_url.text.isEmpty)
      _url.text =
          widget.url ??
          widget.update?.source['requested_url']?.toString() ??
          '';
    if (_upload) unawaited(_loadPolicy());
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
    } catch (error) {
      if (mounted) setState(() => _error = '无法取得上传限制：$error');
    } finally {
      if (mounted) setState(() => _loadingPolicy = false);
    }
  }

  Future<void> _choose() async {
    if (_url.text.trim().isNotEmpty) return;
    try {
      final allowedExtensions = marketUploadExtensions(
        skill: widget.skill,
        policy: _policy,
      );
      if (allowedExtensions.isEmpty) {
        throw const FormatException('无法取得支持的文件格式，请稍后重试。');
      }
      final android = !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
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
        _url.clear();
        _inspection = null;
        _acceptedName = null;
        _acceptedKind = null;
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

  Future<void> _inspect() async {
    if (_busy) return;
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
        if (widget.forEditor &&
            candidates.length == 1 &&
            candidates.first is Map) {
          final candidate = candidates.first as Map;
          final importable =
              candidate['status'] != 'unsupported' &&
              candidate['kind'] == (widget.skill ? 'skill' : 'plugin') &&
              (!widget.skill || candidate['status'] == 'supported');
          if (importable) {
            await _install(candidate);
          } else {
            throw const FormatException('无法识别有效的扩展内容，请检查必要文件和压缩包结构。');
          }
        } else if (widget.forEditor && candidates.isEmpty) {
          throw const FormatException('未识别到技能或插件，请检查必要文件和压缩包结构。');
        }
      }
    } catch (error) {
      if (mounted)
        setState(
          () => _error = error is FormatException
              ? error.message
              : error.toString(),
        );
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
                  'type': _upload
                      ? (_file?.name.toLowerCase().endsWith('.md') == true
                            ? 'document'
                            : 'archive')
                      : 'github',
                  if (_upload) 'bytes': _fileSize,
                  if (!_upload) 'url': _url.text.trim(),
                },
              ),
            );
            if (mounted) {
              setState(() {
                if (accepted && _upload) {
                  _acceptedName =
                      draft.presentation['title']?.toString() ?? draft.name;
                  _acceptedKind =
                      _file?.name.toLowerCase().endsWith('.md') == true
                      ? 'document'
                      : 'archive';
                }
                if (accepted) _inspection = null;
              });
              widget.controller?.sync(ready: accepted);
            }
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
      if (mounted) setState(() => _error = error.toString());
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
    setState(() {
      _file = null;
      _fileSize = 0;
      _checkedBytes = null;
      _acceptedName = null;
      _acceptedKind = null;
      _inspection = null;
      _error = null;
      _upload = widget.onDraft != null;
      _url.clear();
    });
    widget.controller?.clearContent?.call();
    widget.controller?.hasSource = false;
    widget.controller?.sync(ready: false, attempted: false);
  }

  Widget _sourceIcon() {
    final icon =
        _acceptedKind == 'document' ||
            _file?.name.toLowerCase().endsWith('.md') == true
        ? 'file-text'
        : _acceptedKind == 'folder'
        ? 'folder'
        : 'archive';
    return marketIcon(icon, size: 50, color: marketInk);
  }

  @override
  Widget build(BuildContext context) => MarketDialog(
    embedded: widget.onDraft != null,
    title: _upload
        ? widget.skill
              ? '上传技能'
              : '创建插件'
        : widget.update == null
        ? '从 GitHub 导入'
        : '检查并更新',
    canClose: !_busy,
    leadingAction: widget.onDraft == null && _upload && !widget.skill
        ? marketDialogButton(
            '添加自定义 MCP 服务器',
            _busy ? null : widget.onMcp ?? () => Navigator.pop(context, 'mcp'),
          )
        : null,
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
                                _acceptedName ?? _file!.name,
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
                                _fileSize < 0 ? '原始文件大小未记录' : _size(_fileSize),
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

class _McpConnectionDialog extends StatefulWidget {
  const _McpConnectionDialog({
    this.cloud,
    this.connection,
    this.initialUrl,
    this.initialName,
    this.stillActive,
    this.forEditor = false,
    this.forAgentSetup = false,
    super.key,
  });
  final CapabilityCloudSync? cloud;
  final McpConnectionRecord? connection;
  final String? initialUrl, initialName;
  final bool Function()? stillActive;
  final bool forEditor, forAgentSetup;
  @override
  State<_McpConnectionDialog> createState() => _McpConnectionDialogState();
}

class _McpConnectionDialogState extends State<_McpConnectionDialog> {
  final _name = TextEditingController(),
      _url = TextEditingController(),
      _token = TextEditingController();
  String? _error, _result;
  bool _busy = false;
  Map<String, dynamic> _icon = {'icon_asset': 'mcp', 'icon_data': ''};
  McpConnectionRecord? _saved;
  McpConnectionRecord? get _connection => _saved ?? widget.connection;

  @override
  void initState() {
    super.initState();
    _name.text = widget.connection?.name ?? widget.initialName ?? '';
    _url.text = widget.connection?.url ?? widget.initialUrl ?? '';
    _icon = Map<String, dynamic>.from(widget.connection?.icon ?? _icon);
  }

  @override
  void dispose() {
    _name.dispose();
    _url.dispose();
    _token.clear();
    _token.dispose();
    super.dispose();
  }

  void _changed(String _) => setState(() {
    _error = null;
    _result = null;
  });

  Future<void> _chooseIcon() async {
    final icon = await chooseSkillIcon(context, _icon, defaultAsset: 'mcp');
    if (icon != null && mounted) setState(() => _icon = icon);
  }

  Widget _fieldLabel(String label, {String? suffix}) => Padding(
    padding: const EdgeInsets.only(bottom: 4),
    child: Text.rich(
      TextSpan(
        text: label,
        children: [
          if (suffix != null)
            TextSpan(
              text: suffix,
              style: const TextStyle(
                color: marketMuted,
                fontWeight: FontWeight.w400,
              ),
            ),
        ],
      ),
      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
    ),
  );

  InputDecoration _inputDecoration(String hint) => InputDecoration(
    hintText: hint,
    hintStyle: const TextStyle(color: Color(0xFF89919C)),
    filled: true,
    fillColor: marketSoft,
    contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
    border: OutlineInputBorder(
      borderRadius: BorderRadius.circular(10),
      borderSide: const BorderSide(color: Color(0xFFDDE1E6)),
    ),
    enabledBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(10),
      borderSide: const BorderSide(color: Color(0xFFDDE1E6)),
    ),
    focusedBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(10),
      borderSide: const BorderSide(color: Color(0xFF888888), width: 2),
    ),
  );

  Widget _actionButton(
    String label,
    VoidCallback? onPressed, {
    required double width,
    bool primary = false,
  }) => SizedBox(
    width: width,
    child: marketDialogButton(
      label,
      onPressed,
      primary: primary,
      height: 58,
      fontSize: 16,
    ),
  );

  Future<void> _submit({required bool test}) async {
    if (widget.stillActive?.call() == false) {
      Navigator.pop(context);
      return;
    }
    final uri = Uri.tryParse(_url.text.trim());
    if (_name.text.trim().isEmpty ||
        uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasFragment) {
      setState(() => _error = '填写名称和有效的 HTTPS 服务器地址，不要在地址中包含密码。');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _result = null;
    });
    try {
      // Null preserves an existing stored token; a newly typed token stays in this form only.
      final token = _token.text.trim().isEmpty ? null : _token.text.trim();
      final cloud = widget.cloud ?? CapabilityCloudSync.instance;
      if (test) {
        final result = await cloud.testMcpConnectionDraft(
          id: _connection?.id,
          name: _name.text.trim(),
          url: uri.toString(),
          bearerToken: token,
        );
        if (!mounted) return;
        if (widget.stillActive?.call() == false) {
          Navigator.pop(context);
          return;
        }
        setState(
          () => _result =
              '连接成功 · ${result['tool_count'] ?? result['tools_count'] ?? '已取得'} 个工具（尚未保存）',
        );
      } else {
        final previous = _connection;
        final saved = await cloud.saveMcpConnection(
          id: previous?.id,
          name: _name.text.trim(),
          url: uri.toString(),
          bearerToken: token,
          icon: widget.connection?.catalogId == null ? _icon : null,
        );
        if (!mounted) return;
        if (widget.stillActive?.call() == false) {
          Navigator.pop(context);
          return;
        }
        FocusManager.instance.primaryFocus?.unfocus();
        if (widget.forEditor) {
          Navigator.pop(
            context,
            CapabilityDraft(
              id: CapabilityStore.instance.newDraftId(),
              kind: CapabilityKind.plugin,
              name: '',
              description: '',
              content: '',
              presentation: {...saved.icon, 'title': saved.name},
              updatedAt: DateTime.now(),
            ),
          );
        } else if (widget.forAgentSetup) {
          if (saved.id.isEmpty ||
              saved.url != uri.toString() ||
              (previous != null && saved.id != previous.id)) {
            throw StateError('MCP 连接与当前任务不匹配');
          }
          _saved = saved;
          await cloud.testMcpConnection(saved.id);
          if (!mounted) return;
          if (widget.stillActive?.call() == false) {
            Navigator.pop(context);
            return;
          }
          cloud.invalidateMarketCache('connections');
          final checked = (await cloud.listMcpConnections())
              .where(
                (record) =>
                    record.id == saved.id &&
                    record.url == saved.url &&
                    record.isReady &&
                    (record.authMode != 'bearer' || record.hasBearerToken) &&
                    (record.toolCount ?? 0) > 0,
              )
              .firstOrNull;
          if (!mounted) return;
          if (widget.stillActive?.call() == false) {
            Navigator.pop(context);
          } else if (checked != null) {
            Navigator.pop(context, checked);
          } else {
            setState(() => _error = '连接未发现可用工具，请检查服务器后重试。');
          }
        } else {
          Navigator.pop(context, true);
        }
      }
    } catch (error) {
      if (mounted) {
        setState(
          () => _error = widget.forAgentSetup
              ? '连接尚未就绪，请检查服务器地址和访问令牌后重试。'
              : '${test ? '测试' : '保存'}失败：$error',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => MarketDialog(
    title: widget.connection == null && widget.initialUrl == null
        ? '添加自定义 MCP 服务器'
        : '连接设置',
    moveWithKeyboard: true,
    canClose: !_busy,
    maxWidth: 520,
    cornerRadius: 18,
    contentPadding: const EdgeInsets.fromLTRB(32, 12, 32, 16),
    actionsDivider: true,
    fixedActions: true,
    children: [
      const Text(
        '连接你信任的 MCP 服务器，让小七使用其中的工具。',
        style: TextStyle(color: marketMuted, fontSize: 15, height: 1.65),
      ),
      const SizedBox(height: 6),
      Builder(
        builder: (context) {
          final inputHeight =
              (MediaQuery.textScalerOf(context).scale(16) * 1.5 + 26).clamp(
                50.0,
                double.infinity,
              );
          final canEditIcon =
              !widget.forAgentSetup && widget.connection?.catalogId == null;
          return Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Tooltip(
                message: canEditIcon ? '编辑图标' : '服务器图标',
                child: Semantics(
                  button: canEditIcon,
                  child: InkWell(
                    onTap: canEditIcon && !_busy ? _chooseIcon : null,
                    borderRadius: BorderRadius.circular(10),
                    child: SizedBox(
                      width: inputHeight,
                      height: inputHeight,
                      child: Stack(
                        clipBehavior: Clip.none,
                        children: [
                          SkillPresentationIcon(
                              _icon,
                              size: inputHeight,
                              defaultAsset: 'mcp',
                          ),
                          if (canEditIcon)
                            Positioned(
                              right: -2,
                              bottom: -2,
                              child: ExcludeSemantics(
                                child: marketIcon(
                                  'pencil',
                                  size: 12,
                                  color: const Color(0xFF999DA5),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: SizedBox(
                  height: inputHeight,
                  child: TextField(
                    controller: _name,
                    enabled: !_busy,
                    onChanged: _changed,
                    textAlignVertical: TextAlignVertical.center,
                    decoration: _inputDecoration('名称'),
                  ),
                ),
              ),
            ],
          );
        },
      ),
      const SizedBox(height: 6),
      _fieldLabel('服务器地址'),
      TextField(
        controller: _url,
        enabled: !_busy,
        readOnly: widget.forAgentSetup,
        onChanged: _changed,
        keyboardType: TextInputType.url,
        decoration: _inputDecoration('使用 HTTPS 连接远程服务器'),
      ),
      const SizedBox(height: 6),
      _fieldLabel('访问令牌', suffix: '  ·  可选'),
      TextField(
        controller: _token,
        enabled: !_busy,
        onChanged: _changed,
        obscureText: true,
        enableSuggestions: false,
        autocorrect: false,
        decoration: _inputDecoration(
          _connection?.hasBearerToken == true
              ? '留空保留已保存的令牌'
              : '仅在服务器需要时填写',
        ),
      ),
      if (_error != null)
        Padding(
          padding: const EdgeInsets.only(top: 18),
          child: Text(
            _error!,
            style: const TextStyle(color: Color(0xFFA52B25), height: 1.65),
          ),
        ),
      if (_result != null)
        Padding(
          padding: const EdgeInsets.only(top: 18),
          child: Semantics(
            liveRegion: true,
            child: Text(_result!, style: const TextStyle(height: 1.65)),
          ),
        ),
      const SizedBox(height: 8),
    ],
    leadingAction: _actionButton(
      _busy ? '正在处理…' : '测试连接',
      _busy ? null : () => _submit(test: true),
      width: 154,
    ),
    actions: [
      _actionButton(
        '取消',
        _busy ? null : () => Navigator.pop(context),
        width: 112,
      ),
      _actionButton(
        _connection == null ? '添加' : '保存',
        _busy ? null : () => _submit(test: false),
        width: 128,
        primary: true,
      ),
    ],
  );
}
