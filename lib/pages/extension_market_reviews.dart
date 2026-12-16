part of 'extension_market_page.dart';

// Both the author and the reviewer inspect the server's public snapshot.
// File bodies and proof are rendered as text, never as live tools or links.
String _publicSummary(Map preview) {
  final presentation = preview['presentation'];
  final short = presentation is Map
      ? _marketField(presentation['short_description'])
      : null;
  return short ?? _detailText(preview['description']);
}

List<Widget> _publicWorkDetails(Map preview) {
  final description = _detailText(preview['description']);
  final permissions = (preview['permissions'] as List? ?? const [])
      .whereType<String>();
  final files = preview['files'] as Map? ?? const {};
  final examples = _marketExamples(preview['examples']);
  return [
    _DetailSection('开发者', Text(_marketField(preview['author']) ?? '未提供')),
    if (description.isNotEmpty && description != _publicSummary(preview))
      _DetailSection('作品说明', Text(description)),
    if (_marketField(preview['introduction']) case final intro?)
      _DetailSection('详细介绍', Text(intro)),
    if (examples.isNotEmpty) _DetailSection('使用示例', Text(examples.join('\n'))),
    _DetailSection(
      '所需权限',
      Text(permissions.isEmpty ? '未声明额外权限' : permissions.join('\n')),
    ),
    for (final file in files.entries)
      ExpansionTile(
        tilePadding: EdgeInsets.zero,
        title: Text(file.key.toString()),
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: SelectableText(file.value.toString()),
          ),
        ],
      ),
  ];
}

class MarketReviewPage extends StatefulWidget {
  const MarketReviewPage({super.key, required this.cloud});
  final CapabilityCloudSync cloud;
  @override
  State<MarketReviewPage> createState() => _MarketReviewPageState();
}

class _MarketReviewPageState extends State<MarketReviewPage> {
  late final int _session;
  CapabilityCloudSync get _cloud => widget.cloud;
  bool get _active => mounted && _session == _cloud.emailSessionRevision.value;
  List<Map<String, dynamic>> _items = const [];
  Map<String, dynamic>? _selected;
  Map? _preview;
  String? _proof, _problem;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _session = _cloud.emailSessionRevision.value;
    _cloud.emailSessionRevision.addListener(_invalidated);
    unawaited(_load());
  }

  @override
  void dispose() {
    _cloud.emailSessionRevision.removeListener(_invalidated);
    super.dispose();
  }

  void _clear() {
    _preview = null;
    _selected = null;
    _proof = null;
    _problem = null;
  }

  void _invalidated() {
    if (!mounted) return;
    setState(() {
      _clear();
      _items = const [];
      _busy = false;
      _problem = '账号已切换，请返回用户页。';
    });
  }

  Future<void> _load({Map<String, dynamic>? ticket}) async {
    if (_busy || !_active) return;
    setState(() {
      _clear();
      _busy = true;
    });
    try {
      if (ticket == null) {
        final rows = await _cloud.pendingMarketReviews();
        if (_active) setState(() => _items = rows);
      } else {
        final digest = ticket['digest'] as String;
        final data = await _cloud.reviewMarketWork(digest, decision: 'preview');
        if (!_active) return;
        if (data['digest'] != digest || data['preview'] is! Map) {
          throw const FormatException('作品已变化。');
        }
        setState(() {
          _selected = ticket;
          _preview = data['preview'] as Map;
          _proof = _marketField(data['authorship_proof']);
        });
      }
    } catch (_) {
      if (_active) {
        setState(() {
          _items = const [];
          _problem = ticket == null
              ? '无法读取待复核作品，请核对账号权限或稍后重试。'
              : '无法确认当前版本，作品可能已修改或处理。请刷新列表。';
        });
      }
    } finally {
      if (_active) setState(() => _busy = false);
    }
  }

  Future<void> _decide(bool approve) async {
    if (_busy || !_active || _preview == null) return;
    final digest = _selected!['digest'] as String;
    final action = approve ? '确认上架' : '确认拒绝';
    final confirmed = await showDialog<bool>(
      context: context,
      requestFocus: false,
      builder: (dialogContext) => PiPressTheme(
        child: AlertDialog(
          title: Text(approve ? '通过并公开这件作品？' : '拒绝这次投稿？'),
          content: Text(
            approve
                ? '请确认你已核对原创依据、公开内容和所需权限。通过后其他用户可以安装。'
                : '本次投稿不会公开，作者自己的工具将保留。',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: Text(action),
            ),
          ],
        ),
      ),
    );
    if (!_active ||
        confirmed != true ||
        _busy ||
        _selected?['digest'] != digest) {
      return;
    }
    setState(() => _busy = true);
    try {
      final data = await _cloud.reviewMarketWork(
        digest,
        decision: approve ? 'approve' : 'reject',
      );
      if (!_active) return;
      if (data['status'] != (approve ? 'published' : 'rejected')) {
        throw const FormatException('操作结果不明确');
      }
      setState(() {
        _items = _items.where((e) => e['digest'] != digest).toList();
        _clear();
      });
      if (mounted) AppToast.show(context, approve ? '已发布到市场' : '已拒绝投稿');
    } catch (_) {
      if (_active) {
        setState(() {
          _clear();
          _items = const [];
          _problem = '未能确认复核结果，请先刷新列表核实。';
        });
      }
    } finally {
      if (_active) setState(() => _busy = false);
    }
  }

  String _submitted(Map row) {
    final time = DateTime.tryParse(
      row['created_at']?.toString() ?? '',
    )?.toLocal();
    if (time == null) return '待复核投稿';
    String two(int n) => n.toString().padLeft(2, '0');
    return '${time.year} 年 ${time.month} 月 ${time.day} 日 ${two(time.hour)}:${two(time.minute)} 提交';
  }

  String _reasons(Map row) =>
      (row['reasons'] as List? ?? const []).whereType<String>().join('\n');

  @override
  Widget build(BuildContext context) => PiPressTheme(child: _page(context));

  Widget _page(BuildContext context) {
    final item = _selected;
    final preview = _preview;
    final detail = item != null && preview != null;
    return PopScope(
      canPop: !detail,
      onPopInvokedWithResult: (popped, _) {
        if (!popped && !_busy) setState(_clear);
      },
      child: Scaffold(
        backgroundColor: settingsGround,
        appBar: settingsBar(
          context,
          detail ? '复核投稿' : '市场作品复核',
          actions: [
            if (!detail && _active)
              IconButton(
                onPressed: _busy ? null : _load,
                tooltip: '刷新',
                icon: const Icon(PhosphorIconsRegular.arrowClockwise),
              ),
          ],
        ),
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 680),
              child: detail
                  ? ListView(
                      key: ValueKey(item['digest']),
                      padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
                      children: [
                        Text(
                          _marketField(preview['name']) ?? '未命名作品',
                          style: Theme.of(context).textTheme.headlineSmall,
                        ),
                        const SizedBox(height: 8),
                        Text(
                          _submitted(item),
                          style: const TextStyle(color: marketMuted),
                        ),
                        const SizedBox(height: 24),
                        _DetailSection('复核原因', Text(_reasons(item))),
                        if (_proof != null)
                          _DetailSection('原创说明（仅供复核）', SelectableText(_proof!)),
                        const SizedBox(height: 24),
                        _DetailSection('公开简介', Text(_publicSummary(preview))),
                        ..._publicWorkDetails(preview),
                        const SizedBox(height: 24),
                        _dialogActions(
                          '拒绝投稿',
                          _busy ? null : () => _decide(false),
                          _busy ? '正在提交…' : '通过并上架',
                          _busy ? null : () => _decide(true),
                        ),
                      ],
                    )
                  : _problem != null || _busy || _items.isEmpty
                  ? Padding(
                      padding: const EdgeInsets.all(24),
                      child: Semantics(
                        liveRegion: true,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (!_busy && _problem == null) ...[
                              const Icon(
                                PhosphorIconsRegular.clipboardText,
                                size: 36,
                                color: settingsMuted,
                              ),
                              const SizedBox(height: 16),
                            ],
                            Text(_problem ?? (_busy ? '正在核对投稿…' : '暂无待复核作品')),
                          ],
                        ),
                      ),
                    )
                  : SettingsBody(
                      children: [
                        SettingsGroup(
                          children: [
                            for (final row in _items)
                              SettingsRow(
                                title: _submitted(row),
                                detail: _reasons(row),
                                onTap: () => _load(ticket: row),
                              ),
                          ],
                        ),
                      ],
                    ),
            ),
          ),
        ),
      ),
    );
  }
}
