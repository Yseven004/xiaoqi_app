part of 'extension_market_page.dart';

class _PublishDialog extends StatefulWidget {
  const _PublishDialog({required this.cloud, required this.entry});
  final CapabilityCloudSync cloud;
  final _MarketEntry entry;
  @override
  State<_PublishDialog> createState() => _PublishDialogState();
}

class _PublishDialogState extends State<_PublishDialog> {
  late final int _session;
  final _proof = TextEditingController();
  bool get _imported =>
      widget.entry.record?.origin != 'local' ||
      _preview?['requires_authorship_proof'] == true;
  Map? _preview;
  String? _digest, _problem, _status;
  bool _expanded = false, _busy = false;

  @override
  void initState() {
    super.initState();
    _session = widget.cloud.emailSessionRevision.value;
    widget.cloud.emailSessionRevision.addListener(_accountChanged);
    unawaited(_request(submit: false));
  }

  void _accountChanged() {
    if (mounted && ModalRoute.isCurrentOf(context) == true) {
      Navigator.pop(context);
    }
  }

  @override
  void dispose() {
    widget.cloud.emailSessionRevision.removeListener(_accountChanged);
    _proof.dispose();
    super.dispose();
  }

  Future<void> _request({required bool submit}) async {
    if (_busy || submit && (_digest == null || _preview == null)) return;
    FocusManager.instance.primaryFocus?.unfocus();
    final proof = _proof.text.trim();
    if (submit && _imported && (proof.isEmpty || proof.length > 500)) {
      setState(() => _problem = '请在 500 字内说明这是你本人创作的作品。');
      return;
    }
    setState(() {
      _busy = true;
      _problem = null;
    });
    try {
      final owner = await widget.cloud.capabilityOwnerEmail;
      final record = widget.entry.record!;
      if (!mounted || _session != widget.cloud.emailSessionRevision.value) {
        return;
      }
      if (owner == null || owner != record.localOwnerEmail) {
        throw const FormatException('请登录作品所属账号后重试。');
      }
      final data = await widget.cloud.submitMarketWork(
        record.id,
        digest: submit ? _digest : null,
        authorshipProof: submit && _imported ? proof : null,
      );
      if (!mounted || _session != widget.cloud.emailSessionRevision.value) {
        return;
      }
      if (data['status'] == 'rejected' || data['status'] == 'pending_review') {
        setState(() => _status = data['status'] as String);
        return;
      }
      if (submit) {
        if (data['status'] != 'published') {
          throw const FormatException('尚未确认提交结果，请先核对发布状态。');
        }
        setState(() => _status = data['status'] as String);
      } else {
        final preview = data['preview'];
        final digest = _marketField(data['digest']);
        if (preview is! Map ||
            digest == null ||
            _marketField(preview['name']) == null) {
          throw const FormatException('暂时无法准备公开版本，请稍后重试。');
        }
        setState(() {
          _preview = preview;
          _digest = digest;
        });
      }
    } catch (error) {
      if (!mounted) return;
      setState(() {
        if (submit) {
          _preview = null;
          _digest = null;
          _expanded = false;
        }
        _problem = error is FormatException
            ? error.message
            : capabilitySyncFailureFor(error)?.message ??
                  (submit
                      ? '未能确认上架，请核对发布状态后重新预览。'
                      : '未能准备公开版本。仅支持本人原创或与 π 共同创作的作品。');
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_status != null) {
      return _ToolDialog(
        title: switch (_status) {
          'published' => '已发布到市场',
          'rejected' => '审核未通过',
          _ => '已提交审核',
        },
        subtitle: switch (_status) {
          'published' => '其他用户现在可以安装这项作品。',
          'rejected' => '作品仍为个人使用。请核对创作来源、公开内容和所需权限，修改后再提交。',
          _ => '这项作品需要人工复核，通过后才会公开。',
        },
        children: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('完成'),
          ),
        ],
      );
    }
    final preview = _preview;
    if (preview == null) {
      return _ToolDialog(
        title: '发布到市场',
        problem: _problem,
        children: [
          if (_busy)
            const Text('正在准备公开版本…', textAlign: TextAlign.center)
          else
            TextButton(
              onPressed: () => _request(submit: false),
              child: const Text('重新预览'),
            ),
        ],
      );
    }
    final presentation = Map<String, dynamic>.from(
      preview['presentation'] as Map? ?? const {},
    );
    return _ToolDialog(
      title: _expanded ? '预览公开内容' : '发布到市场',
      busy: _busy,
      problem: _problem,
      actions: _dialogActions(
        _expanded ? '返回' : '预览公开内容',
        _busy ? null : () => setState(() => _expanded = !_expanded),
        _busy ? '正在提交…' : '提交审核',
        _busy ? null : () => _request(submit: true),
      ),
      children: [
        Center(
          child: SkillPresentationIcon(
            presentation,
            size: 58,
            defaultAsset: widget.entry.defaultIcon,
          ),
        ),
        const SizedBox(height: 12),
        Text(
          preview['name'].toString(),
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 6),
        Text(
          _publicSummary(preview),
          textAlign: TextAlign.center,
          style: const TextStyle(color: marketMuted, fontSize: 15),
        ),
        const SizedBox(height: 20),
        if (!_expanded)
          Text(
            _imported ? '导入的原创作品需人工复核，通过后才会公开。' : '审核通过后，其他用户就能安装。',
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 16),
          )
        else
          ..._publicWorkDetails(preview),
        const SizedBox(height: 16),
        const Text(
          '提交即确认这是我本人或与 π 共同创作的作品。',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 14, color: marketMuted),
        ),
        if (_imported) ...[
          const SizedBox(height: 16),
          TextField(
            key: const ValueKey('authorship-proof'),
            controller: _proof,
            minLines: 2,
            maxLines: 4,
            maxLength: 500,
            enabled: !_busy,
            decoration: const InputDecoration(
              labelText: '原创说明（必填）',
              hintText: '请填写原始项目地址或简述创作过程。',
              helperText: '仅供审核，请勿填写个人隐私、密码或访问令牌。',
              helperMaxLines: 2,
              border: OutlineInputBorder(),
            ),
          ),
        ],
      ],
    );
  }
}
