part of 'extension_market_page.dart';

class _EditMarketDetail extends StatefulWidget {
  const _EditMarketDetail({
    required this.original,
    required this.entry,
    required this.cloud,
    required this.examples,
    required this.originalExamples,
    this.version,
    this.projectLabel,
  });
  final _MarketEntry original, entry;
  final String? version, projectLabel;
  final CapabilityCloudSync cloud;
  final List<String> examples, originalExamples;

  @override
  State<_EditMarketDetail> createState() => _EditMarketDetailState();
}

class _EditMarketDetailState extends State<_EditMarketDetail>
    with _ExampleVisibility<_EditMarketDetail> {
  final _fields = MarketAuthoringFields();
  final _name = TextEditingController();
  final _focus = <TextEditingController, FocusNode>{};
  late final int _session;
  TextEditingController? _active;
  Map<String, dynamic>? _icon;
  bool _saving = false;
  String? _error;
  _MarketEntry get _original => widget.original;

  @override
  void initState() {
    super.initState();
    _session = widget.cloud.emailSessionRevision.value;
    for (final controller in [_name, ..._fields.controllers]) {
      final node = FocusNode(debugLabel: 'market detail field');
      _focus[controller] = node;
      node.addListener(() {
        if (node.hasFocus || _active != controller) return;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _active == controller && !node.hasFocus) {
            setState(() => _active = null);
          }
        });
      });
    }
    _restore(widget.entry, widget.examples);
  }

  void _restore(_MarketEntry entry, List<String> examples) {
    _active = null;
    _error = null;
    _name.text = entry.name;
    _fields.summary.text = entry.description;
    _fields.developer.text = entry.developer;
    _fields.introduction.text = entry.detailIntroduction ?? '';
    for (final (i, c) in _fields.examples.indexed) {
      c.text = i < examples.length ? examples[i] : '';
    }
    _icon = entry.appearance.containsKey('icon_data')
        ? {
            'icon_data': entry.appearance['icon_data'],
            'icon_asset': entry.appearance['icon_asset'],
          }
        : null;
  }

  @override
  void dispose() {
    for (final node in _focus.values) {
      node.dispose();
    }
    _name.dispose();
    for (final field in _fields.controllers) {
      field.dispose();
    }
    super.dispose();
  }

  String get _title => switch (_original.kind) {
    ExtensionKind.plugin => '编辑插件',
    ExtensionKind.skill => '编辑技能',
    ExtensionKind.mcp => '编辑 MCP 连接器',
  };

  Future<void> _pickIcon() async {
    final icon = await chooseSkillIcon(
      context,
      _icon ?? _original.presentation,
      defaultAsset: _original.defaultIcon,
    );
    if (mounted && icon != null) setState(() => _icon = icon);
  }

  Widget _field(
    TextEditingController controller,
    String label, {
    String? placeholder,
    TextStyle? style,
    bool lines = false,
  }) {
    final current = _active == controller;
    final value = controller.text;
    style ??= const TextStyle(fontSize: 15, height: 1.35);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: current
              ? TextField(
                  key: ValueKey(label),
                  autofocus: true,
                  focusNode: _focus[controller],
                  controller: controller,
                  cursorColor: _blue,
                  maxLines: lines ? null : 1,
                  style: style,
                  textInputAction: lines
                      ? TextInputAction.newline
                      : TextInputAction.done,
                  decoration: InputDecoration(
                    hintText: placeholder ?? label,
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(vertical: 10),
                    enabledBorder: const UnderlineInputBorder(
                      borderSide: BorderSide(color: _blue),
                    ),
                    focusedBorder: const UnderlineInputBorder(
                      borderSide: BorderSide(color: _blue, width: 1.4),
                    ),
                  ),
                )
              : Padding(
                  padding: const EdgeInsets.only(top: 10, bottom: 8),
                  child: Text(
                    value.isEmpty ? placeholder ?? label : value,
                    style: value.isEmpty
                        ? style.copyWith(color: marketMuted)
                        : style,
                  ),
                ),
        ),
        if (!current)
          IconButton(
            tooltip: '编辑$label',
            icon: marketIcon('edit', size: 18, color: marketMuted),
            onPressed: _saving
                ? null
                : () {
                    setState(() => _active = controller);
                    controller.selection = TextSelection.collapsed(
                      offset: controller.text.length,
                    );
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      if (mounted && _active == controller) {
                        _focus[controller]!.requestFocus();
                      }
                    });
                  },
          ),
      ],
    );
  }

  Future<void> _save() async {
    if (_saving) return;
    _focus[_active]?.unfocus();
    final summary = normalizeMarketSummary(_fields.summary.text);
    final name = _name.text.trim();
    final examples = _fields.examples
        .map((e) => e.text.trim())
        .where((s) => s.isNotEmpty)
        .toList();
    final developer = _fields.developer.text.trim();
    final introduction = _fields.introduction.text.trim();
    final validation = name.isEmpty || name.length > 128
        ? '名称需要 1 到 128 个字符。'
        : summary.isEmpty
        ? '请填写简介。'
        : _original.editable && _fields.summaryLength > marketSummaryLimit
        ? '简介最多 24 个字符。'
        : _fields.summaryLength > 256
        ? '简介最多 256 个字符。'
        : _fields.informationError ?? _fields.examplesError;
    if (validation != null) {
      setState(() => _error = validation);
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final owner = await widget.cloud.capabilityOwnerEmail;
      if (!mounted) return;
      if (owner == null ||
          _session != widget.cloud.emailSessionRevision.value) {
        throw const FormatException('请登录原账号后重试。');
      }
      // Only changes are retained. New upstream defaults remain visible.
      final changedExamples = <String, String>{
        for (final (index, field) in _fields.examples.indexed)
          if (field.text.trim() !=
              (widget.originalExamples.elementAtOrNull(index) ?? ''))
            '$index': field.text.trim(),
      };
      final changes = <String, dynamic>{
        if (name != _original.name) 'title': name,
        if (summary != _original.description) 'short_description': summary,
        if (introduction != (_original.detailIntroduction ?? ''))
          'introduction': introduction,
        if (_original.editable &&
            !listEquals(examples, widget.originalExamples))
          'examples': examples,
        if (!_original.editable && changedExamples.isNotEmpty)
          'example_overrides': changedExamples,
        if (_original.editable && developer != _original.developer)
          'display_developer': developer,
        ...?_icon,
      };
      final _MarketEntry result;
      if (_original.editable && changes.isNotEmpty) {
        final record = _original.record!;
        if (record.localOwnerEmail != owner) {
          throw const FormatException('请切换到作品所属账号后重试。');
        }
        final saved = await widget.cloud.syncAuthoredSkill(
          record.copyWith(
            presentation: {...record.presentation, ...changes},
            updatedAt: DateTime.now(),
          ),
        );
        result = _MarketEntry.fromRecord(saved, draft: _original.draft);
      } else if (!_original.editable) {
        await CapabilityStore.instance.saveMarketAppearance(
          owner,
          _original.appearanceId,
          changes,
        );
        result = _original.styled(changes);
      } else {
        result = _original;
      }
      if (mounted && _session == widget.cloud.emailSessionRevision.value) {
        Navigator.pop(context, result);
      }
    } catch (error) {
      if (mounted) {
        setState(
          () => _error = error is FormatException
              ? error.message
              : capabilitySyncFailureFor(error)?.message ?? '保存失败，修改已保留，请稍后重试。',
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    WidgetsBinding.instance.addPostFrameCallback((_) => _checkExamples());
    return Theme(
      data: PiPressTheme.data(marketTheme(context)),
      child: MarketInputFocusScope(
        child: PopScope(
          canPop: !_saving,
          child: Scaffold(
            appBar: _detailAppBar(
              _title,
              topAction: TextButton(
                onPressed: _saving ? null : () => Navigator.pop(context),
                child: const Text(
                  '取消',
                  style: TextStyle(color: marketMuted, fontSize: 16),
                ),
              ),
            ),
            body: SafeArea(
              top: false,
              bottom: false,
              child: Align(
                alignment: Alignment.topCenter,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 808),
                  child: SingleChildScrollView(
                    controller: _scroll,
                    key: _viewport,
                    padding: MediaQuery.sizeOf(context).width >= 600
                        ? const EdgeInsets.fromLTRB(24, 13, 24, 8)
                        : const EdgeInsets.fromLTRB(18, 13, 18, 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Column(
                              children: [
                                SkillPresentationIcon(
                                  {..._original.presentation, ...?_icon},
                                  size: 54,
                                  defaultAsset: _original.defaultIcon,
                                ),
                                TextButton(
                                  style: PiPressTheme.buttonStyle(
                                    TextButton.styleFrom(
                                      foregroundColor: _blue,
                                      padding: EdgeInsets.zero,
                                    ),
                                  ),
                                  onPressed: _saving ? null : _pickIcon,
                                  child: const Text('更换图标'),
                                ),
                              ],
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                children: [
                                  _field(
                                    _name,
                                    '名称',
                                    style: const TextStyle(
                                      fontSize: 22,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  _field(
                                    _fields.summary,
                                    '简介',
                                    lines: true,
                                    style: const TextStyle(
                                      color: marketMuted,
                                      fontSize: 14,
                                      height: 1.45,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 22),
                        _DetailSection(
                          _exampleLabel(_original),
                          _DetailExamples.edit(
                            key: _examplesKey,
                            visible: _examplesVisible,
                            editors: [
                              for (final (i, c) in _fields.examples.indexed)
                                _field(
                                  c,
                                  '示例 ${i + 1}',
                                  style: const TextStyle(
                                    fontSize: 15,
                                    height: 1.35,
                                    color: Color(0xFF1E2C35),
                                  ),
                                  lines: true,
                                  placeholder: '添加示例',
                                ),
                            ],
                          ),
                        ),
                        _DetailSection(
                          '详细介绍',
                          _field(
                            _fields.introduction,
                            '详细介绍',
                            lines: true,
                            placeholder: '添加详细介绍',
                          ),
                        ),
                        _DetailInformation(
                          entry: _original,
                          version: widget.version,
                          projectLabel: widget.projectLabel,
                          developerEditor: _original.editable
                              ? _field(
                                  _fields.developer,
                                  '开发者',
                                  style: const TextStyle(fontSize: 14),
                                )
                              : null,
                        ),
                        if (!_original.editable) ...[
                          const SizedBox(height: 12),
                          const Text(
                            '仅修改当前账号在本机的显示内容，原始来源和授权保持不变。',
                            style: TextStyle(color: marketMuted, height: 1.45),
                          ),
                          TextButton(
                            onPressed: _saving
                                ? null
                                : () => setState(
                                    () => _restore(
                                      _original,
                                      widget.originalExamples,
                                    ),
                                  ),
                            child: const Text('恢复默认'),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
            bottomNavigationBar: SafeArea(
              top: false,
              minimum: const EdgeInsets.fromLTRB(18, 5, 18, 14),
              child: Center(
                heightFactor: 1,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 760),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (_error case final error?)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Semantics(
                            liveRegion: true,
                            child: Text(
                              error,
                              style: const TextStyle(color: Color(0xFFB3261E)),
                            ),
                          ),
                        ),
                      FilledButton(
                        style: PiPressTheme.buttonStyle(
                          FilledButton.styleFrom(
                            backgroundColor: Colors.black,
                            minimumSize: const Size(48, 48),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(13),
                            ),
                          ),
                        ),
                        onPressed: _saving ? null : _save,
                        child: Text(
                          _saving ? '正在保存…' : '保存修改',
                          style: const TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
