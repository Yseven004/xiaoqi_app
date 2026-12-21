import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:share_plus/share_plus.dart';
import '../features/capabilities/data/capability_cloud_sync.dart';
import '../services/image_gallery_save.dart';
import '../services/learning_space_store.dart';
import '../widgets/app_toast.dart';
import '../widgets/chat_share_image.dart';
import '../widgets/pi_page.dart';
import '../widgets/pi_settings_ui.dart';

const _red = Color(0xffc3202b),
    _green = Color(0xff21704d),
    _pink = Color(0xfffff1f1);
const _muted = TextStyle(fontSize: 13, color: settingsMuted, height: 1.45);
const _strong = TextStyle(
  fontSize: 16,
  fontWeight: FontWeight.w600,
  height: 1.45,
  color: piPageInk,
);
const _plain = TextStyle(fontSize: 15, height: 1.55, color: piPageInk);
const _gap = SizedBox(height: 8);
String _time(Object? value, {bool date = false}) {
  if (value is! int || value <= 0) return '时间未记录';
  final iso = DateTime.fromMillisecondsSinceEpoch(value).toString();
  return date ? iso.substring(0, 19) : iso.substring(11, 23);
}

String _ms(Object? v) => v is! num
    ? '未上报'
    : v < 1000
    ? '$v ms'
    : '${(v / 1000).toStringAsFixed(2)} 秒';
String _state(Object? v) => switch (v) {
  'succeeded' || 'completed' => '已完成',
  'partially_completed' => '部分完成',
  'failed' || 'error' => '执行失败',
  'paused' || 'pausing' => '已暂停',
  'cancelled' || 'aborted' || 'canceled' => '已停止',
  'running' => '运行中',
  'queued' => '排队中',
  'waiting_for_user' ||
  'waiting_for_input' ||
  'waiting_for_approval' ||
  'awaiting_network_permission' => '等待回应',
  _ => '状态未记录',
};
String _tool(Object? v) =>
    const {
      'manage_notes': '超级笔记',
      'set_notebook_cover': '设置笔记本封面',
      'use_skill': '读取技能',
      'execute_python': '代码执行',
      'execute_shell': '命令执行',
      'web_search': '联网搜索',
      'web_fetch': '阅读网页',
      'generate_image': '生成图片',
      'use_app_action': '应用操作',
      'task_plan': '核对交付要求',
      'browser_action': '浏览器操作',
      'search_plugin_commands': '检索插件命令',
      'run_plugin_command': '运行插件命令',
      'mcp_tool': 'MCP 工具',
      'ask_user': '询问用户',
      'read_task_material': '读取资料',
      'recall_memory': '查阅记忆',
      'tool': '其他工具',
    }[v] ??
    v?.toString() ??
    '工具';
String _short(Object? x, [int max = 90]) {
  final s = x is String ? x : jsonEncode(x);
  return s.runes.length > max
      ? '${String.fromCharCodes(s.runes.take(max))}…'
      : s;
}

String _action(Map e) {
  final arg = e['input'];
  final index = arg is Map ? arg['media_index'] : null;
  return switch (e['action']) {
    'search' => '查找${e['tool'] == 'manage_notes' ? '笔记' : ''}',
    'read' => '读取${e['tool'] == 'manage_notes' ? '笔记' : ''}',
    'layout_media' => index is int ? '调整第 ${index + 1} 张图' : '调整图片',
    'create' => '创建',
    'update' => '更新',
    'save' => '保存',
    'delete' => '删除',
    _ => e['label'] ?? _tool(e['tool']),
  };
}

String _request(Map e) {
  final arg = e['input'];
  if (arg is! Map || arg.isEmpty) return arg == null ? '未记录请求参数' : _short(arg);
  final id = arg['note_id'];
  if (e['tool'] == 'manage_notes') {
    if (e['action'] == 'search') return '按关键词「${arg['query'] ?? '已隐藏'}」查找笔记。';
    if (e['action'] == 'read') return '读取笔记 #$id 的内容、图片和版本号。';
    if (e['action'] == 'layout_media') {
      return '笔记 #$id · ${_action(e)}${arg['width'] != null ? '，目标宽度 ${arg['width']} 像素' : ''}。';
    }
  }
  return [
    if (e['action'] != null) e['action'],
    for (final k in [
      'query',
      'title',
      'name',
      'text',
      'code',
      'note_id',
      'page',
      'width',
      'limit',
    ])
      if (arg.containsKey(k)) '$k = ${_short(arg[k], 65)}',
  ].join(' · ').nonEmptyOr(_short(arg));
}

extension on String {
  String nonEmptyOr(String value) => isEmpty ? value : this;
}

String _result(Map e) {
  final o = e['output'];
  if (o is Map) {
    final err = o['error'];
    if (err is Map) {
      return [
        err['code'],
        err['message'],
      ].nonNulls.join(' · ').nonEmptyOr('返回错误，原文未记录');
    }
    if (err is String && err.isNotEmpty) return err;
    if (o['notes'] case final List notes) {
      return '找到 ${notes.length} 篇笔记${notes.firstOrNull is Map ? ' · #${notes.first['id']} ${notes.first['title'] ?? ''}' : ''}';
    }
    if (o['note'] case final Map n) {
      final pics = (n['elements'] is List ? n['elements'] as List : const [])
          .whereType<Map>()
          .where((v) => v['kind'] == 'image');
      return [
        if (o['status'] == 'saved') '已保存' else '读到笔记 #${n['id'] ?? ''}',
        for (final p in pics.take(4)) '图片宽 ${p['width']} 像素',
        if (n['revision'] != null) '版本 ${n['revision']}',
      ].join(' · ');
    }
    if (o['message'] is String) return _short(o['message']);
  }
  if (o != null) return _short(o);
  if (e.containsKey('output')) return '已返回空结果';
  return '没有记录返回内容';
}

Widget _box(
  List<Widget> children, {
  Color color = Colors.white,
  double inset = 16,
}) => Container(
  padding: EdgeInsets.all(inset),
  decoration: BoxDecoration(
    color: color,
    borderRadius: BorderRadius.circular(17),
  ),
  child: Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: children,
  ),
);
Widget _line(String label, String value, {bool error = false}) => Padding(
  padding: const EdgeInsets.only(top: 6),
  child: Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      SizedBox(
        width: label.length > 2 ? 68 : 41,
        child: Text(label, style: _muted),
      ),
      Expanded(
        child: Text(
          value,
          style: _plain.copyWith(color: error ? _red : piPageInk),
        ),
      ),
    ],
  ),
);
Widget _json(String label, Object? raw, {bool error = false}) => Padding(
  padding: const EdgeInsets.only(top: 10),
  child: _box(
    [
      Text(label, style: _muted),
      _gap,
      Text(
        const JsonEncoder.withIndent('  ').convert(raw),
        style: TextStyle(
          fontFamily: 'monospace',
          fontSize: 12.5,
          height: 1.48,
          color: error ? _red : piPageInk,
        ),
      ),
    ],
    inset: 12,
    color: error ? _pink : const Color(0xffeef0f3),
  ),
);

class AgentUsageDetail extends StatefulWidget {
  const AgentUsageDetail({
    super.key,
    required this.cloud,
    required this.scope,
    required this.taskKey,
    this.locate = false,
  });
  final CapabilityCloudSync cloud;
  final String scope, taskKey;
  final bool locate;
  @override
  State<AgentUsageDetail> createState() => _DetailState();
}

class _DetailState extends State<AgentUsageDetail> with WidgetsBindingObserver {
  late final revision = widget.cloud.emailSessionRevision.value;
  Map? data;
  int request = 0;
  String? error;
  Set<int> opened = {};
  int selected = -1;
  final markers = <GlobalKey>[];
  Timer? check;
  bool get current =>
      mounted && revision == widget.cloud.emailSessionRevision.value;
  Map<String, String> get query => {
    'detail': widget.taskKey,
    if (widget.scope != 'me') 'scope': widget.scope,
  };
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.cloud.emailSessionRevision.addListener(_invalidate);
    LearningSpaceStore.directoryRevision.addListener(_invalidate);
    if (widget.scope != 'me') {
      check = Timer.periodic(
        const Duration(seconds: 45),
        (_) => _load(quiet: true),
      );
    }
    _load();
  }

  @override
  void dispose() {
    check?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    LearningSpaceStore.directoryRevision.removeListener(_invalidate);
    widget.cloud.emailSessionRevision.removeListener(_invalidate);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && current) _load(quiet: true);
  }

  void _invalidate() {
    request++;
    setState(() {
      data = null;
      opened = {};
      error = current ? '学习目录已变化，请重新读取。' : '账号已切换，请返回查看。';
    });
  }

  Future<void> _load({bool quiet = false}) async {
    if (!current) return;
    final id = ++request;
    if (!quiet) {
      setState(() {
        error = null;
      });
    }
    try {
      final next = await widget.cloud.personalUsage(query);
      if (!current || id != request) return;
      if (next['v'] != 3 || next['detail']?['key'] != widget.taskKey) {
        throw StateError('不可用');
      }
      final n = (next['steps'] as List).length;
      final initial = data == null;
      setState(() {
        data = next;
        error = null;
        while (markers.length < n) {
          markers.add(GlobalKey());
        }
        opened.removeWhere((i) => i >= n);
      });
      if (initial && widget.locate) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (current) _jump(1);
        });
      }
    } catch (_) {
      if (current && id == request) {
        setState(() {
          data = null;
          error = '记录已变化或当前无权查看，请重新读取。';
        });
      }
    }
  }

  void _jump(int direction) {
    if (data == null) return;
    final ids = <int>[
      for (final (i, s) in (data!['steps'] as List).indexed)
        if (s['fault'] != null) i,
    ];
    if (ids.isEmpty) return;
    selected = (selected + direction) % ids.length;
    final ctx = markers[ids[selected]].currentContext;
    if (ctx != null) {
      Scrollable.ensureVisible(ctx, alignment: .18, duration: Duration.zero);
    }
  }

  void _toggle(Set<int> next, int? anchor) {
    final ctx = anchor == null ? null : markers[anchor].currentContext;
    final y = ctx?.findRenderObject() as RenderBox?;
    final pos = y?.localToGlobal(Offset.zero).dy;
    setState(() => opened = next);
    if (pos != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!current || ctx == null || !ctx.mounted || y?.attached != true) {
          return;
        }
        final p = Scrollable.of(ctx).position;
        final target = p.pixels + y!.localToGlobal(Offset.zero).dy - pos;
        p.jumpTo(target.clamp(0.0, p.maxScrollExtent));
      });
    }
  }

  void _preview() {
    final snapshot = data!;
    final page = UsageImagePreview(
      cloud: widget.cloud,
      revision: revision,
      query: query,
      data: snapshot,
      opened: {...opened},
    );
    Navigator.push<void>(context, MaterialPageRoute(builder: (_) => page));
  }

  @override
  Widget build(BuildContext context) {
    final info = data;
    return Scaffold(
      backgroundColor: settingsGround,
      appBar: settingsBar(
        context,
        '任务详情',
        actions: [
          if (info != null)
            IconButton(
              tooltip: '导出长截图',
              onPressed: _preview,
              icon: const Icon(PhosphorIconsRegular.export, size: 22),
            ),
        ],
      ),
      body: info == null
          ? Center(
              child: error != null
                  ? Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(error!),
                        if (current)
                          TextButton(
                            onPressed: _load,
                            child: const Text('重新读取'),
                          ),
                      ],
                    )
                  : const Text('正在读取运行记录…', style: _muted),
            )
          : SafeArea(
              top: false,
              child: RefreshIndicator.noSpinner(
                onRefresh: () => _load(quiet: true),
                child: SingleChildScrollView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 720),
                      child: _Trace(
                        data: info,
                        opened: opened,
                        markers: markers,
                        onToggle: _toggle,
                        onJump: _jump,
                        onCompare: () {
                          final key = info['comparison']['key'];
                          Navigator.push<void>(
                            context,
                            MaterialPageRoute(
                              builder: (_) => AgentUsageDetail(
                                cloud: widget.cloud,
                                scope: widget.scope,
                                taskKey: key,
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                ),
              ),
            ),
    );
  }
}

class _Trace extends StatelessWidget {
  const _Trace({
    required this.data,
    required this.opened,
    this.markers,
    this.onToggle,
    this.onJump,
    this.onCompare,
    this.from = 0,
    this.until,
  });
  final Map data;
  final Set<int> opened;
  final List<GlobalKey>? markers;
  final void Function(Set<int>, int?)? onToggle;
  final ValueChanged<int>? onJump;
  final VoidCallback? onCompare;
  final int from;
  final int? until;
  bool get printing => onToggle == null;
  List<Map> get steps => (data['steps'] as List).cast<Map>();
  Map get row => data['detail'];
  Widget _step(int i) {
    final e = steps[i];
    final bad = e['fault'] != null;
    final kind = e['kind'];
    final expanded = opened.contains(i);
    final calls = (e['requests'] as List? ?? const [])
        .whereType<Map>()
        .toList();
    final replies = (e['replies'] as List? ?? const [])
        .whereType<Map>()
        .toList();
    final early =
        kind == 'model' &&
        steps.any((v) => v['early'] == true && v['round'] == e['round']);
    final tool = kind == 'device' || kind == 'tool';
    final (title, icon) = switch (kind) {
      'start' => (
        e['attempt'] == 1 ? 'π 收到任务' : '继续执行 · 第 ${e['attempt']} 次尝试',
        PhosphorIconsRegular.play,
      ),
      'model' => ('第 ${e['round']} 轮模型调用', PhosphorIconsRegular.cpu),
      'skill' => ('π 加载${e['label'] ?? '技能'}', PhosphorIconsRegular.bookOpen),
      'delivery' => ('核对交付', PhosphorIconsRegular.warningCircle),
      'steering' => ('用户补充指令', PhosphorIconsRegular.chatText),
      'question' => ('π 等待用户回应', PhosphorIconsRegular.chatText),
      'wait' => ('等待处理 · ${_action(e)}', PhosphorIconsRegular.clock),
      'decision' => ('授权与恢复', PhosphorIconsRegular.handPalm),
      'resume' => ('继续执行 · 接收回执', PhosphorIconsRegular.arrowBendDownRight),
      'fallback' => ('切换替代路径', PhosphorIconsRegular.arrowsSplit),
      'failure' => ('任务执行失败', PhosphorIconsRegular.x),
      _ => (
        e['number'] != null
            ? '第 ${e['number']} 次调用　${_action(e)}'
            : '${_action(e)} · 未执行',
        kind == 'device'
            ? PhosphorIconsRegular.deviceMobile
            : PhosphorIconsRegular.wrench,
      ),
    };
    final arg = e['input'];
    final raw = e['output'];
    final revision = arg is Map ? arg['revision'] : null;
    final fault = e['fault'];
    final cause = fault == row['why']
        ? row['reason']
        : switch (fault) {
            'timeout' => '等待响应超时',
            'format' => '无法解析返回内容',
            'connection' => '连接中断',
            'size' => '请求超出上下文限制',
            _ => '本步未完成',
          };
    final elapsed = e['device_ms'] != null
        ? '设备处理 ${_ms(e['device_ms'])}'
        : e['ms'] != null
        ? _ms(e['ms'])
        : '含等待 ${_ms(e['wait_ms'])}';
    final tag = bad
        ? '失败'
        : e['skipped'] == true
        ? '已取消或未执行'
        : kind == 'device'
        ? '已收到结果'
        : '已返回';
    final submitted = e['received'], expected = e['expected'];
    final meta = [
      if (e['ref'] != null) '调用编号 ${e['ref']}',
      if (e['round'] != null) '第 ${e['round']} 轮',
      if (e['attempt'] != null) '第 ${e['attempt']} 次尝试',
    ];
    final start = e['ms'] != null ? e['at'] - e['ms'] : null;
    void toggle() => onToggle?.call({...opened}..toggle(i), i);
    return Padding(
      key: markers?[i],
      padding: const EdgeInsets.only(top: 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 27,
            height: 27,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: bad
                  ? _red
                  : tool
                  ? const Color(0xffe1efe8)
                  : kind == 'model'
                  ? const Color(0xff303239)
                  : const Color(0xffe9ecf0),
            ),
            child: Icon(
              bad ? PhosphorIconsBold.x : icon,
              size: 15,
              color: bad || kind == 'model'
                  ? Colors.white
                  : tool
                  ? _green
                  : settingsMuted,
            ),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Semantics(
              expanded: printing ? null : expanded,
              button: !printing,
              child: InkWell(
                onTap: printing ? null : toggle,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 48),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              title,
                              style: _strong.copyWith(
                                color: bad ? _red : piPageInk,
                              ),
                            ),
                          ),
                          const SizedBox(width: 4),
                          Text(
                            _time(e['at']),
                            style: _muted.copyWith(fontSize: 11.5),
                          ),
                          if (!printing)
                            Icon(
                              expanded ? Icons.expand_less : Icons.expand_more,
                              size: 18,
                              color: settingsMuted,
                            ),
                        ],
                      ),
                      if (kind == 'steering' || kind == 'question') ...[
                        _line(
                          kind == 'steering' ? '补充' : '提问',
                          e['text'] ?? '正文已隐藏',
                        ),
                        if (kind == 'steering')
                          _line('状态', e['applied'] == true ? '已采纳' : '已收到'),
                      ] else if (kind == 'start') ...[
                        _line(
                          '输入',
                          [
                            if (e['materials'] != null)
                              '资料 ${e['materials']} 份',
                            if (e['selections'] != null)
                              '已选能力 ${e['selections']} 项',
                            if (e['parent'] != null) '上次快照 ${e['parent']}',
                          ].join(' · ').nonEmptyOr('承接本次提问'),
                        ),
                      ] else if (kind == 'skill') ...[
                        _line('请求', '读取所选技能的使用说明。'),
                        _line('返回', bad ? '未能完成加载' : '加载完成', error: bad),
                      ] else if (kind == 'model') ...[
                        if (e['legacy'] == true)
                          const Text('仅保留用量，本轮请求和返回未记录。', style: _muted)
                        else ...[
                          _line(
                            '发给模型',
                            replies.isEmpty
                                ? '本轮上下文 ${e['messages']} 条消息，可用工具 ${e['tools']} 个。'
                                : '收到 ${replies.length} 份工具结果。${replies.map((r) => '${_tool(r['tool'])} · ${r['fault'] != null ? '失败' : '已返回'}').join('，')}。',
                          ),
                          _line(
                            '模型返回',
                            bad
                                ? '$cause'
                                : calls.isNotEmpty
                                ? calls
                                      .map(
                                        (v) =>
                                            '${_tool(v['tool'])} · ${_action(v)}',
                                      )
                                      .join('、')
                                : e['finish'] == 'stop'
                                ? '本轮已结束，没有新的工具请求。'
                                : '结束状态 ${e['finish'] ?? '未记录'}',
                            error: bad,
                          ),
                          if (calls.isNotEmpty) ...[
                            _gap,
                            _box([
                              Text(
                                calls.length > 1
                                    ? '同一批请求 · ${calls.length} 项'
                                    : '工具请求',
                                style: _muted,
                              ),
                              for (final (j, c) in calls.indexed) ...[
                                _line('${j + 1}.', _request(c)),
                                if (c['input'] is Map &&
                                    c['input']['revision'] != null)
                                  Text(
                                    '版本 ${c['input']['revision']}',
                                    style: _muted.copyWith(
                                      color: early && j > 0 ? _red : null,
                                    ),
                                  ),
                              ],
                            ], inset: 12),
                          ],
                          if (early)
                            const Text(
                              '关联错误 · 多条修改请求在第一条保存前就已生成。',
                              style: TextStyle(color: _red, height: 1.6),
                            ),
                        ],
                        if (expanded) ...[
                          _json('本轮输入 · 消息与工具结果', {
                            if (e['round'] == 1 && data['question'] != null)
                              'question': data['question'],
                            'messages': e['messages'],
                            'available_tools': e['tools'],
                            'results': replies,
                          }),
                          _json('模型发出的请求', calls, error: early),
                          if (calls.isEmpty &&
                              data['reply'] != null &&
                              steps.lastWhere((v) => v['kind'] == 'model') == e)
                            _json('本轮最终回复', data['reply']),
                          Text(
                            '输入 ${e['in'] ?? '未上报'} · 输出 ${e['out'] ?? '未上报'} Token · ${_ms(e['ms'])}',
                            style: _muted,
                          ),
                        ],
                      ] else if (kind == 'resume') ...[
                        _line(
                          '收到',
                          submitted == null
                              ? '授权决定已返回。'
                              : '$submitted 份回执${expected == null ? '' : ' · 本批待处理 $expected 项'}。',
                        ),
                      ] else if (kind == 'wait' || kind == 'decision') ...[
                        _line('请求', _request(e)),
                        _line(
                          '状态',
                          kind == 'wait' ? '等待设备处理或授权，尚未计为执行。' : _result(e),
                        ),
                      ] else if (kind == 'failure' || kind == 'delivery')
                        Text('$cause', style: _plain.copyWith(color: _red))
                      else if (kind == 'fallback')
                        const Text('原路径未能完成，改用替代方式。', style: _plain)
                      else ...[
                        _gap,
                        _box([
                          Wrap(
                            spacing: 7,
                            runSpacing: 4,
                            children: [
                              Text(_tool(e['tool']), style: _muted),
                              if (e['action'] != null)
                                Text(e['action'], style: _muted),
                              Text(
                                '${bad ? '× ' : ''}$tag · $elapsed',
                                style: _muted.copyWith(
                                  color: bad ? _red : _green,
                                ),
                              ),
                            ],
                          ),
                          _line('请求', _request(e)),
                          if (revision != null)
                            Text(
                              '传入版本 $revision',
                              style: _muted.copyWith(
                                color: fault == 'revision'
                                    ? _red
                                    : settingsMuted,
                              ),
                            ),
                          _line(
                            '返回',
                            bad && raw == null ? '$cause' : _result(e),
                            error: bad,
                          ),
                          if (e['previous'] != null) ...[
                            _gap,
                            Text(
                              '第 ${e['prior_call']} 次保存后　${e['previous']}',
                              style: _muted.copyWith(color: _green),
                            ),
                            Text(
                              '本次仍使用旧版本　$revision',
                              style: _muted.copyWith(color: _red),
                            ),
                          ],
                          if (bad) ...[
                            _gap,
                            _box(
                              [
                                Text(
                                  fault == 'revision'
                                      ? '错误字段 · revision'
                                      : '${kind == 'device' ? '设备' : '工具'}返回错误',
                                  style: _strong.copyWith(
                                    color: _red,
                                    fontSize: 14,
                                  ),
                                ),
                                Text(
                                  fault == 'revision'
                                      ? '版本不符，设备拒绝写入。'
                                      : raw == null
                                      ? '$cause'
                                      : _result(e),
                                  style: _plain.copyWith(color: _red),
                                ),
                              ],
                              color: _pink,
                              inset: 10,
                            ),
                          ],
                          if (e['retry_of'] != null)
                            Text(
                              '第 ${e['retry_of']} 次调用重试后恢复',
                              style: _muted.copyWith(color: _green),
                            ),
                        ], inset: 13),
                      ],
                      if (expanded) ...[
                        if (arg != null)
                          _json(
                            '${kind == 'device' ? '发往设备' : '实际调用'} · ${e['tool']}',
                            arg,
                            error: fault == 'revision',
                          ),
                        if (e.containsKey('output'))
                          _json('返回原文 · 已过滤敏感字段', raw, error: bad),
                        if (start != null)
                          Text(
                            '${_time(start)} → ${_time(e['at'])}',
                            style: _muted,
                          ),
                        if (e['device_ms'] != null)
                          Text(
                            '设备完成 ${_time(e['device_at'])} · 含等待和回传 ${_ms(e['wait_ms'])}',
                            style: _muted,
                          ),
                        if (meta.isNotEmpty)
                          Text(meta.join(' · '), style: _muted),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final all = opened.length == steps.length;
    final errors = steps.where((e) => e['fault'] != null).length;
    final outcome =
        row['outcome']?.toString().nonEmptyOr(_state(row['state'])) ??
        _state(row['state']);
    final tools = row['tools'] as Map? ?? const {};
    final comparison = data['comparison'];
    final hasIssue = row['reason'] != null;
    final cross = data['cross'] == true;
    final periods = (data['periods'] as List? ?? []).whereType<Map>();
    final key = row['key'].toString();
    final closed = const {
      'succeeded',
      'partially_completed',
      'completed',
    }.contains(row['state']);
    return ColoredBox(
      color: settingsGround,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (printing)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 16),
                child: Text('π  ·  任务详情', style: _strong),
              ),
            _box([
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                spacing: 6,
                children: [
                  const Text('用户提问', style: _muted),
                  Text(
                    _time(
                      periods.firstOrNull?['start'] ?? row['at'],
                      date: true,
                    ),
                    style: _muted,
                  ),
                ],
              ),
              _gap,
              Text(
                cross
                    ? '其他用户的提问已隐藏'
                    : (data['question'] as String?)?.nonEmptyOr('原始提问未记录') ??
                          '原始提问不可用',
                style: _strong.copyWith(fontSize: 18.5),
              ),
              _gap,
              Text(
                [
                  row['account'],
                  outcome,
                  if (row['learning'] != null) row['learning'],
                  if (row['removed'] == true) '原学习任务已移除',
                ].join(' · '),
                style: _muted,
              ),
            ]),
            const SizedBox(height: 15),
            Row(
              children: [
                const Expanded(child: Text('完整运行轨迹', style: _strong)),
                if (!printing && steps.isNotEmpty)
                  TextButton(
                    onPressed: () => onToggle!(
                      all ? {} : Set.of(List.generate(steps.length, (i) => i)),
                      null,
                    ),
                    child: Text(
                      all ? '全部收起' : '全部展开',
                      style: const TextStyle(color: piPageInk),
                    ),
                  ),
              ],
            ),
            Wrap(
              spacing: 10,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  '模型 ${row['count'] ?? '未上报'} 轮 · 工具 ${row['tool_count'] ?? '未上报'} 次',
                  style: _muted,
                ),
                if (errors > 0)
                  if (printing)
                    Text('$errors 处错误', style: _muted.copyWith(color: _red))
                  else
                    TextButton(
                      onPressed: () => onJump!(1),
                      child: Text(
                        errors > 1 ? '下一处错误 · $errors' : '定位错误',
                        style: const TextStyle(color: _red),
                      ),
                    ),
                if (!printing && errors > 1)
                  IconButton(
                    tooltip: '上一处错误',
                    onPressed: () => onJump!(-1),
                    icon: const Icon(Icons.arrow_upward, size: 18),
                  ),
              ],
            ),
            if (tools.isNotEmpty)
              Text(
                tools.entries
                    .map((v) => '${_tool(v.key)} ${v.value} 次')
                    .join(' · '),
                style: _muted,
              ),
            if (data['missing'] == true || data['truncated'] == true)
              Text(
                data['truncated'] == true
                    ? '此任务过长，部分步骤未留存。'
                    : '历史记录不完整，未采集的步骤无法还原。',
                style: _muted,
              ),
            if (cross || all) const Text('敏感字段已过滤，隐藏内容不参与导出。', style: _muted),
            Stack(
              children: [
                const Positioned(
                  left: 13,
                  top: 21,
                  bottom: 12,
                  child: ColoredBox(
                    color: Color(0xffd8dbe1),
                    child: SizedBox(width: 1.5),
                  ),
                ),
                Column(
                  children: [
                    for (var i = from; i < (until ?? steps.length); i++)
                      _step(i),
                    if (until == null || until == steps.length)
                      Padding(
                        padding: const EdgeInsets.only(top: 20),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const CircleAvatar(
                              radius: 13.5,
                              backgroundColor: piPageInk,
                              child: Text(
                                'π',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                            const SizedBox(width: 9),
                            Expanded(
                              child: _box([
                                const Text('π 最终回复', style: _strong),
                                _gap,
                                Text(
                                  cross
                                      ? '回复正文已隐藏'
                                      : data['reply'] ??
                                            (!closed
                                                ? '当前状态为「$outcome」，未记录最终回复。'
                                                : data['expired'] == true
                                                ? '临时回复已清理，未找到可读取的原文。'
                                                : '未找到最终回复原文。'),
                                  style: _plain,
                                ),
                                if (data['artifacts'] is int &&
                                    data['artifacts'] > 0)
                                  Text(
                                    '已记录 ${data['artifacts']} 份产物',
                                    style: _muted,
                                  ),
                              ]),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 18),
            if (until == null || until == steps.length) ...[
              _box([
                Text(
                  hasIssue ? '失败与异常原因 · $outcome' : '任务结果 · $outcome',
                  style: _strong.copyWith(color: hasIssue ? _red : piPageInk),
                ),
                if (hasIssue) ...[
                  _gap,
                  Text(row['where'], style: _strong),
                  _gap,
                  Text(row['reason'], style: _plain),
                  _gap,
                  Text('建议检查', style: _strong.copyWith(fontSize: 14)),
                  Text(row['advice'], style: _plain),
                ],
                if (!hasIssue)
                  Text(
                    closed ? '本次执行已结束，实际交付请核对上方回执。' : '已展示当前可核对的记录。',
                    style: _plain,
                  ),
                if (data['missing'] == true)
                  const Text('缺少请求或结果原文，不能据此确认更深层原因。', style: _muted),
              ]),
              if (comparison is Map && !printing) ...[
                _gap,
                _box([
                  const Text('同一操作的成功记录', style: _strong),
                  Text(
                    '${comparison['operation']} · ${_time(comparison['at'], date: true)}',
                    style: _muted,
                  ),
                  _line('返回', _result(comparison)),
                  if (all) _json('成功时的参数', comparison['input']),
                  TextButton(onPressed: onCompare, child: const Text('对照成功任务')),
                ]),
              ],
              _gap,
              Text(
                '运行 ${_ms(row['duration_ms'])} · 等待 ${_ms(row['waiting_ms'])} · 输入 ${row['input'] ?? '未上报'} / 输出 ${row['output'] ?? '未上报'} Token',
                style: _muted,
              ),
              if (periods.length > 1)
                for (final (i, p) in periods.indexed)
                  Text(
                    '第 ${i + 1} 次尝试 · ${_time(p['start'])} – ${p['end'] == null ? '进行中' : _time(p['end'])} · ${_state(p['state'])}',
                    style: _muted,
                  ),
            ],
            _gap,
            Text(
              '任务 ${key.substring(0, key.length.clamp(0, 12))} · 截至 ${_time(data['as_of'], date: true)}',
              style: _muted,
            ),
          ],
        ),
      ),
    );
  }
}

extension on Set<int> {
  void toggle(int i) {
    if (!remove(i)) add(i);
  }
}

class UsageImagePreview extends StatefulWidget {
  const UsageImagePreview({
    super.key,
    required this.cloud,
    required this.revision,
    required this.query,
    required this.data,
    required this.opened,
  });
  final CapabilityCloudSync cloud;
  final int revision;
  final Map<String, String> query;
  final Map data;
  final Set<int> opened;
  @override
  State<UsageImagePreview> createState() => _ImageState();
}

class _ImageState extends State<UsageImagePreview> {
  Timer? _access;
  final boundary = GlobalKey();
  bool all = true, busy = false, revoked = false;
  int chunk = 0, page = 0;
  int get size => (widget.data['steps'] as List).length;
  bool get active =>
      mounted &&
      !revoked &&
      widget.revision == widget.cloud.emailSessionRevision.value &&
      ModalRoute.of(context)?.isCurrent == true;
  @override
  void initState() {
    super.initState();
    widget.cloud.emailSessionRevision.addListener(_revoke);
    LearningSpaceStore.directoryRevision.addListener(_revoke);
    if (widget.data['cross'] == true) {
      _access = Timer.periodic(const Duration(seconds: 45), (_) async {
        if (!active || busy) return;
        try {
          await _authorize(export: false);
        } on Object {
          _revoke();
        }
      });
    }
  }

  void _revoke() {
    if (mounted) setState(() => revoked = true);
  }

  @override
  void dispose() {
    _access?.cancel();
    widget.cloud.emailSessionRevision.removeListener(_revoke);
    LearningSpaceStore.directoryRevision.removeListener(_revoke);
    super.dispose();
  }

  Future<void> _authorize({bool export = true}) async {
    if (!active) throw StateError('已关闭');
    try {
      final data = await widget.cloud.personalUsage({
        ...widget.query,
        if (export) 'export': '1',
      });
      if (data['detail']?['key'] != widget.query['detail'] ||
          data['cross'] != widget.data['cross'] ||
          widget.data['question'] != null && data['question'] == null ||
          widget.data['reply'] != null && data['reply'] == null) {
        throw StateError('记录已变化');
      }
    } catch (e) {
      if (e is CapabilityCloudResponseError && [401, 403].contains(e.status) ||
          e is StateError) {
        _revoke();
      }
      rethrow;
    }
    if (!active) throw StateError('已关闭');
  }

  Future<Uint8List> _capture() async {
    await WidgetsBinding.instance.endOfFrame;
    if (!active) throw StateError('已关闭');
    final bytes = await ChatShareImage.capture(boundary.currentContext!);
    await _authorize();
    return bytes;
  }

  Future<void> _export(bool save, BuildContext button) async {
    if (busy || !active) return;
    final box = button.findRenderObject() as RenderBox;
    final origin = box.localToGlobal(Offset.zero) & box.size;
    final area = boundary.currentContext!.size!;
    if (area.width * area.height > 39000000) {
      if (size <= 1 || chunk == 1) {
        AppToast.show(context, '单步内容超出可读尺寸，请收起部分原文后再导出');
        return;
      }
      final split = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('整张图太长'),
          content: const Text('继续缩小会看不清文字。要按步骤分段预览并逐张保存吗？'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('取消'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('分段预览'),
            ),
          ],
        ),
      );
      if (active && split == true) {
        setState(() {
          chunk = ((chunk == 0 ? size : chunk) / 2).ceil();
          page = 0;
        });
      }
      return;
    }
    final filename = 'pi-trace-${widget.data['as_of']}-${page + 1}.png';
    setState(() => busy = true);
    try {
      if (save) {
        final ok = await saveImageToGallery(
          loadImage: _capture,
          filename: filename,
        );
        if (mounted && active) {
          AppToast.show(context, ok ? '已保存到相册' : '请允许访问相册后再保存');
        }
      } else {
        final bytes = await _capture();
        if (!active) return;
        await SharePlus.instance.share(
          ShareParams(
            files: [
              XFile.fromData(bytes, mimeType: 'image/png', name: filename),
            ],
            fileNameOverrides: [filename],
            sharePositionOrigin: origin,
          ),
        );
      }
    } catch (_) {
      if (mounted && active) {
        AppToast.show(
          context,
          save ? '保存失败，请检查连接、相册权限与可用空间后重试' : '生成或分享失败，请检查连接后重试',
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final start = page * chunk,
        end = chunk == 0 ? size : (start + chunk).clamp(0, size);
    return Scaffold(
      backgroundColor: settingsGround,
      appBar: settingsBar(context, '长截图预览'),
      body: revoked
          ? const Center(child: Text('账号、目录或访问权限已变化，请返回重新查看。'))
          : SafeArea(
              child: Column(
                children: [
                  Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      TextButton(
                        onPressed: busy
                            ? null
                            : () => setState(() {
                                all = !all;
                                page = chunk = 0;
                              }),
                        child: Text(all ? '全部展开 ✓　切换为当前状态' : '按当前状态 ✓　切换为全部展开'),
                      ),
                      if (chunk > 0) ...[
                        IconButton(
                          tooltip: '上一段',
                          onPressed: busy || page == 0
                              ? null
                              : () => setState(() => page--),
                          icon: const Icon(Icons.chevron_left),
                        ),
                        Text('第 ${page + 1} 段'),
                        IconButton(
                          tooltip: '下一段',
                          onPressed: busy || end >= size
                              ? null
                              : () => setState(() => page++),
                          icon: const Icon(Icons.chevron_right),
                        ),
                      ],
                    ],
                  ),
                  Expanded(
                    child: SingleChildScrollView(
                      key: ValueKey(page),
                      child: Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 560),
                          child: ChatShareImage(
                            key: boundary,
                            child: ColoredBox(
                              color: settingsGround,
                              child: Column(
                                children: [
                                  if (chunk > 0)
                                    Text(
                                      '第 ${page + 1} / ${(size / chunk).ceil()} 段 · 步骤 ${start + 1} – $end',
                                    ),
                                  _Trace(
                                    data: widget.data,
                                    opened: all
                                        ? Set.of(List.generate(size, (i) => i))
                                        : widget.opened,
                                    from: start,
                                    until: end,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (busy) const LinearProgressIndicator(minHeight: 2),
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: Row(
                      children: [
                        Expanded(
                          child: Builder(
                            builder: (b) => OutlinedButton(
                              onPressed: busy ? null : () => _export(false, b),
                              child: const Text('分享'),
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Builder(
                            builder: (b) => FilledButton(
                              onPressed: busy ? null : () => _export(true, b),
                              child: Text(chunk > 0 ? '保存本段' : '保存长截图'),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
    );
  }
}
