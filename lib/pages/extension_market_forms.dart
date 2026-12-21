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
    primaryColor: forSkill ? const Color(0xFFE4F2E8) : const Color(0xFF0069D9),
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
      description: marketIntro(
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
    final contents = _MarketContents(entry, draft: draft);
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
          skills: contents.skillRows(routeContext),
          connectors: _connectorRows(routeContext, contents),
          modules: contents.modules,
          declarations: _skillDeclarations(
            routeContext,
            contents.source,
            contents.tools.keys,
          ),
          tools: contents.toolRows(routeContext),
          requirements: contents.requirementRows(routeContext),
          source: contents.source,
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
  bool _link = false, _expanded = false;
  Map? _selected;
  late final int _session;
  bool get _anyKind => !widget.forEditor && widget.update == null;
  bool _busy = false, _upload = false, _loadingPolicy = false;
  String? _error, _jobId;
  String _progress = '';
  bool get _hasFile => _file != null;
  @override
  void initState() {
    super.initState();
    _upload = widget.upload;
    _cloud.emailSessionRevision.addListener(_accountChanged);
    _session = _cloud.emailSessionRevision.value;
    _url.text =
        widget.url ?? widget.update?.source['requested_url']?.toString() ?? '';
    if (_upload && widget.onDraft == null) unawaited(_loadPolicy());
    widget.controller?.read = _inspect;
    widget.controller?.pick = _choose;
  }

  void _accountChanged() {
    if (mounted &&
        !widget.forEditor &&
        ModalRoute.isCurrentOf(context) == true) {
      Navigator.pop(context);
    }
  }

  @override
  void dispose() {
    _cloud.emailSessionRevision.removeListener(_accountChanged);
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
        skill: _anyKind || widget.skill,
        policy: _policy,
      );
      if (allowedExtensions.isEmpty) {
        throw const FormatException('无法取得支持的文件格式，请稍后重试。');
      }
      final android =
          !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
      final pickerExtensions = android
          ? marketAndroidPickerExtensions(
              skill: _anyKind || widget.skill,
              policy: _policy,
            )
          : allowedExtensions;
      if (pickerExtensions.isEmpty) {
        throw const FormatException('无法取得支持的文件格式，请稍后重试。');
      }
      final file = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: pickerExtensions,
        dialogTitle: _anyKind
            ? '选择插件或技能文件'
            : widget.skill
            ? '选择技能文件'
            : '选择插件文件',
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
        skill: _anyKind || widget.skill,
        policy: _policy,
      );
      if (validationError != null) throw FormatException(validationError);
      setState(() {
        _upload = true;
        _file = file;
        _fileSize = size;
        if (widget.onDraft == null) _url.clear();
        _inspection = null;
        _selected = null;
        _error = null;
      });
      widget.controller?.invalidateSource?.call();
      widget.controller?.hasSource = true;
      widget.controller?.sync(ready: false, attempted: false);
      if (!widget.forEditor &&
          mounted &&
          _session == _cloud.emailSessionRevision.value) {
        await _inspect();
      }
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
      final shared = uri == null ? null : CapabilityShareLink.parse(uri);
      if (!widget.forEditor && widget.update == null && shared != null) {
        Navigator.pop(context, shared);
        return;
      }
      if (uri == null ||
          uri.scheme != 'https' ||
          uri.host != 'github.com' ||
          uri.pathSegments.length < 2 ||
          uri.hasQuery ||
          uri.hasFragment ||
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
      _progress = '正在识别作品并检查内容…';
      _selected = null;
      _expanded = false;
    });
    try {
      Map<String, dynamic> result;
      if (_upload) {
        final file = _file;
        if (file == null) throw const FormatException('请先选择文件');
        final limit = (_policy!['max_archive_bytes'] as num).toInt();
        final currentSize = await file.length();
        if (currentSize == null || currentSize <= 0 || currentSize > limit) {
          throw const FormatException('文件大小已变化，请重新选择');
        }
        final bytes = await file.readAsBytes();
        if (bytes.isEmpty || bytes.length > limit) {
          throw const FormatException('文件大小已变化，请重新选择');
        }
        result = await _cloud.inspectCapabilityUpload(
          fileName: file.name,
          bytes: bytes,
          onJob: _onJob,
        );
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
          final importable = candidates
              .whereType<Map>()
              .where(_canImportCandidate)
              .toList();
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
      _progress = widget.forEditor ? '正在读取已检查的扩展内容…' : '正在添加…';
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
            if (mounted) {
              setState(() {
                if (accepted) _inspection = null;
              });
            }
            widget.controller?.sync(ready: accepted);
          } else {
            Navigator.pop(context, draft);
          }
        }
        return;
      }
      if (_session != _cloud.emailSessionRevision.value) {
        throw const FormatException('账号已变化，请重新检查');
      }
      final result = await _cloud.runImportOperation(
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
      final record = result['record'];
      if (record is! Map || record['id'] is! String) {
        throw const FormatException('未收到添加结果，请刷新列表核实。');
      }
      if (mounted) Navigator.pop(context, record['id']);
    } catch (error) {
      if (mounted) {
        setState(
          () => _error =
              capabilitySyncFailureFor(error)?.message ??
              (widget.onDraft == null ? error.toString() : '暂时无法导入所选内容，请重试。'),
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

  void _clearSource() {
    if (_busy) return;
    final embedded = widget.onDraft != null;
    setState(() {
      _file = null;
      _fileSize = 0;
      _selected = null;
      _link = false;
      _expanded = false;
      _inspection = null;
      _error = null;
      _upload = embedded && _url.text.trim().isEmpty;
      if (!embedded) _url.clear();
    });
    widget.controller?.hasSource = embedded && _url.text.trim().isNotEmpty;
    widget.controller?.sync(ready: false, attempted: false);
  }

  @override
  Widget build(BuildContext context) =>
      widget.onDraft != null ? _embeddedImport() : _importDialog();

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
        for (final candidate in candidates.whereType<Map>().where(
          _canImportCandidate,
        ))
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(candidate['name']?.toString() ?? ''),
            subtitle: Text(candidate['description']?.toString() ?? ''),
            trailing: marketAuthoringButton('导入', () => _install(candidate)),
          ),
    ],
  );

  Widget _importDialog() {
    final phone = !isLearningTablet(context);
    if (_busy || _loadingPolicy) {
      return _ToolDialog(
        compact: phone,
        title: '导入插件或技能',
        busy: true,
        actions: _jobId == null
            ? null
            : TextButton(onPressed: _cancel, child: const Text('取消')),
        problem: _error,
        children: [
          Semantics(
            liveRegion: true,
            child: Text(
              _loadingPolicy ? '正在确认可选文件…' : _progress,
              textAlign: TextAlign.center,
            ),
          ),
        ],
      );
    }
    final candidates = (_inspection?['candidates'] as List? ?? const [])
        .whereType<Map>()
        .where(
          (candidate) =>
              widget.update == null ||
              candidate['kind'] == widget.update!.kind.name,
        )
        .toList();
    if (_inspection != null) {
      if (candidates.isEmpty) {
        return _ToolDialog(
          compact: phone,
          title: '未找到可添加的作品',
          subtitle: '请检查链接位置，或确认压缩包中有插件清单或 SKILL.md。',
          children: [
            TextButton(onPressed: _clearSource, child: const Text('重新选择')),
          ],
        );
      }
      if (candidates.length > 1 && _selected == null) {
        return _ToolDialog(
          compact: phone,
          title: '选择要添加的作品',
          children: [
            for (final c in candidates)
              ListTile(
                title: Text(c['name']?.toString() ?? '未命名作品'),
                subtitle: Text(c['kind'] == 'skill' ? '技能' : '插件'),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => setState(() => _selected = c),
              ),
            TextButton(onPressed: _clearSource, child: const Text('重新选择来源')),
          ],
        );
      }
      final candidate = _selected ?? candidates.single;
      final skill = candidate['kind'] == 'skill';
      final presentation = Map<String, dynamic>.from(
        candidate['presentation'] as Map? ?? const {},
      );
      final name =
          _marketField(presentation['title']) ??
          _marketField(candidate['name']) ??
          '未命名作品';
      final summary =
          _marketField(presentation['short_description']) ??
          _marketField(candidate['description']);
      final author =
          _marketField(presentation['display_developer']) ??
          _marketField(candidate['author']);
      final permissions = (candidate['permissions'] as List? ?? const [])
          .whereType<String>()
          .toList();
      final warnings = <String>{
        for (final item in candidate['warnings'] as List? ?? const [])
          item.toString(),
        for (final component
            in (candidate['components'] as List? ?? const []).whereType<Map>())
          for (final issue in component['issues'] as List? ?? const [])
            issue.toString(),
      };
      final supported =
          const {'skill', 'plugin'}.contains(candidate['kind']) &&
          const {'partial', 'supported'}.contains(candidate['status']);
      final source = _inspection?['source_url'] ?? _file?.name ?? _url.text;
      return _ToolDialog(
        compact: phone,
        problem: _error,
        actions: _dialogActions(
          _expanded ? '收起详情' : '查看详情',
          () => setState(() => _expanded = !_expanded),
          !supported
              ? '重新选择'
              : widget.update != null
              ? '确认更新'
              : skill
              ? '添加到我的技能'
              : '添加到我的插件',
          supported ? () => _install(candidate) : _clearSource,
          compact: phone,
        ),
        children: [
          Center(
            child: SkillPresentationIcon(
              presentation,
              defaultAsset: skill ? 'file-text' : 'extension',
              size: phone ? 44 : 64,
            ),
          ),
          const SizedBox(height: 10),
          Text(
            name,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontWeight: FontWeight.bold,
              fontSize: phone ? 16 : 22,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            '${author ?? '开发者未提供'} · ${skill ? '技能' : '插件'}',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: marketMuted,
              fontSize: phone ? LearningPhone.label : 15,
            ),
          ),
          if (summary != null) ...[
            const SizedBox(height: 14),
            Text(
              summary,
              textAlign: TextAlign.center,
              maxLines: _expanded ? null : 3,
              overflow: _expanded ? null : TextOverflow.ellipsis,
            ),
          ],
          const SizedBox(height: 12),
          TextButton.icon(
            icon: const Icon(Icons.lock_outline_rounded, size: 17),
            style: PiPressTheme.buttonStyle(
              TextButton.styleFrom(foregroundColor: marketMuted),
            ),
            label: Text(
              permissions.isEmpty ? '使用时按需授权' : permissions.join('、'),
              textAlign: TextAlign.center,
            ),
            onPressed: () => setState(() => _expanded = !_expanded),
          ),
          if (!supported ||
              candidate['status'] == 'partial' ||
              warnings.isNotEmpty)
            Text(
              [
                if (!supported)
                  '暂不支持此作品。'
                else if (candidate['status'] == 'partial')
                  '仅添加可用部分。',
                ...warnings,
              ].join('\n'),
              style: const TextStyle(color: Color(0xFF9C4710), height: 1.55),
            ),
          if (_expanded) ...[
            const Divider(),
            _DetailSection('来源', SelectableText(source.toString())),
            if (_marketField(presentation['introduction']) ?? summary
                case final intro?)
              _DetailSection('详细介绍', Text(intro)),
            for (final example in _marketExamples(presentation['examples']))
              Text('“$example”'),
            for (final component
                in (candidate['components'] as List? ?? const [])
                    .whereType<Map>())
              Text(
                '${component['name'] ?? ''} · ${component['status'] == 'supported' ? '可用' : '部分功能不可用'}',
              ),
          ],
          if (candidates.length > 1)
            TextButton(
              onPressed: () => setState(() {
                _selected = null;
                _expanded = false;
              }),
              child: const Text('选择其他作品'),
            ),
        ],
      );
    }
    if (_link || _url.text.isNotEmpty) {
      return _ToolDialog(
        compact: phone,
        title: widget.update == null ? '粘贴链接' : '检查并更新',
        subtitle: '支持公开 GitHub 仓库、子目录或 π 市场作品链接',
        problem: _error,
        actions: _dialogActions(
          '返回',
          _clearSource,
          '继续',
          _inspect,
          compact: phone,
        ),
        children: [
          _linkInput(
            _url,
            compact: phone,
            label: '作品链接',
            hint: 'https://github.com/…',
            onClear: () => setState(_url.clear),
            onChanged: (_) => setState(() => _error = null),
          ),
        ],
      );
    }
    return _ToolDialog(
      compact: phone,
      title: widget.update == null ? '导入插件或技能' : '检查并更新',
      subtitle: '所选文件将上传给 π 自动识别并检查内容',
      problem: _error,
      children: [
        _sourceChoices(
          compact: phone,
          firstIcon: const Icon(
            Icons.folder_rounded,
            color: Color(0xFF559BFF),
            size: 49,
          ),
          first: '选择文件',
          onFirst: _choose,
          second: '粘贴链接',
          onSecond: () async {
            setState(() {
              _link = true;
              _upload = false;
              _file = null;
              _error = null;
            });
            try {
              final value = await Clipboard.getData(Clipboard.kTextPlain);
              if (!mounted || !_link || _url.text.isNotEmpty) return;
              final text = value?.text?.trim() ?? '';
              if (Uri.tryParse(text)?.hasScheme == true) {
                setState(() => _url.text = text);
              }
            } catch (_) {
              // Manual paste remains available when clipboard access is denied.
            }
          },
        ),
        if (_file != null)
          TextButton(onPressed: _inspect, child: const Text('重新检查已选文件')),
      ],
    );
  }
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
    _tools = connection?.isUsable == true ? connection!.tools : const [];
    _toolCount = connection?.isUsable == true
        ? connection!.toolCount ?? _tools.length
        : null;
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
    final entry = _MarketEntry.fromMcp(null, connection);
    final partial = (_toolCount ?? 0) > _tools.length;
    final save = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (routeContext) => _UnifiedDetailPage(
          entry: entry,
          pageTitle: 'MCP 预览',
          actionLabel: '返回编辑',
          onAction: () => Navigator.pop(routeContext, false),
          topAction: _previewSaveButton(
            '保存 MCP',
            () => Navigator.pop(routeContext, true),
          ),
          status: _toolCount == null ? '待连接' : '已连接',
          connected: _toolCount != null,
          tools: _mcpRows(routeContext, entry, _tools, null),
          discoveredTools: _tools,
          toolPreview: true,
          previewNote: partial
              ? '这里只预览 ${_tools.length} 项。保存后可在 MCP 详情查看全部 $_toolCount 项。'
              : '本次连接检查返回的工具，实际可用范围取决于授权。',
          toolNotice: _toolCount == null
              ? '测试连接后可预览工具。'
              : _mcpNotice(connection),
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
            hint:
                _connection?.hasBearerToken == true &&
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
