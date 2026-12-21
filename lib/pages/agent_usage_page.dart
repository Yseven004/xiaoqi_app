import 'dart:async';
import 'package:flutter/material.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';

import '../features/capabilities/data/capability_cloud_sync.dart';
import '../widgets/pi_page.dart';
import '../widgets/pi_settings_ui.dart';
import '../services/learning_space_store.dart';
import 'agent_evaluation_report.dart';
import 'agent_usage_detail.dart';

class AgentUsagePage extends StatelessWidget {
  const AgentUsagePage({super.key, this.cloud});
  final CapabilityCloudSync? cloud;
  @override
  Widget build(BuildContext context) {
    final service = cloud ?? CapabilityCloudSync.instance;
    return Scaffold(
      backgroundColor: settingsGround,
      appBar: settingsBar(context, '使用统计'),
      body: ValueListenableBuilder<int>(
        valueListenable: service.emailSessionRevision,
        builder: (_, revision, _) => _Usage(service, key: ValueKey(revision)),
      ),
    );
  }
}

class _Usage extends StatefulWidget {
  const _Usage(this.cloud, {this.initial, super.key});
  final CapabilityCloudSync cloud;
  final Map<String, String>? initial;
  @override
  State<_Usage> createState() => _UsageState();
}

class _UsageState extends State<_Usage> with WidgetsBindingObserver {
  String status = 'all', scope = 'me';
  bool extended = false;
  Map<String, String> accounts = {};
  String? group;
  Timer? timer;
  bool get grouped => group != null;
  static const statuses = {
    'all': '全部',
    'failed': '失败',
    'anomaly': '异常',
    'succeeded': '已完成',
    'partial': '部分完成',
    'recovered': '重试后恢复',
    'degraded': '降级完成',
    'delivery': '交付异常',
    'running': '运行中',
    'wait': '等待回应',
    'paused': '已暂停',
    'stopped': '已停止',
  };
  void _changed() {
    if (!mounted) return;
    options = {};
    _fetch();
  }

  @override
  void dispose() {
    timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    LearningSpaceStore.directoryRevision.removeListener(_changed);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState value) {
    if (value == AppLifecycleState.resumed && extended && mounted) {
      _fetch(refresh: true);
    }
  }

  int request = 0;
  String? learning, error;
  DateTimeRange? dates;
  Map? summary;
  bool loading = false;
  List<Map> rows = [];
  Map<String, String> options = {};
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    LearningSpaceStore.directoryRevision.addListener(_changed);
    final q = widget.initial;
    if (q != null) {
      scope = q['scope'] ?? 'me';
      learning = q['learning'];
      group = q['group'];
      dates = DateTimeRange(
        start: DateTime.fromMillisecondsSinceEpoch(int.parse(q['from']!)),
        end: DateTime.fromMillisecondsSinceEpoch(int.parse(q['until']!) - 1),
      );
      period = 'custom';
    }
    timer = Timer.periodic(const Duration(minutes: 1), (_) {
      if (mounted &&
          extended &&
          !loading &&
          !grouped &&
          ModalRoute.of(context)?.isCurrent == true) {
        _fetch(refresh: true);
      }
    });
    _fetch();
  }

  String number(Object? value) =>
      value?.toString().replaceAllMapped(
        RegExp(r'(\d)(?=(\d{3})+$)'),
        (m) => '${m[1]},',
      ) ??
      '未上报';
  String date(DateTime d) =>
      '${d.year}.${d.month.toString().padLeft(2, "0")}.${d.day.toString().padLeft(2, "0")}';
  String time(int ms) {
    if (ms <= 0) return '时间未上报';
    final d = DateTime.fromMillisecondsSinceEpoch(ms);
    final now = DateTime.now();
    final stamp = DateUtils.isSameDay(now, d)
        ? '今天'
        : DateUtils.isSameDay(DateTime(now.year, now.month, now.day - 1), d)
        ? '昨天'
        : date(d);
    return '$stamp  ${d.hour.toString().padLeft(2, "0")}:${d.minute.toString().padLeft(2, "0")}';
  }

  String duration(Object? value) {
    if (value is! num) return '未上报';
    if (value < 100) return '$value 毫秒';
    return value >= 60000
        ? '${value ~/ 60000} 分 ${value ~/ 1000 % 60} 秒'
        : '${(value / 1000).toStringAsFixed(1)} 秒';
  }

  String usage(Map m, String side) {
    if (m[side] == null) return '未上报';
    return '${number(m[side])}${(m['${side}_samples'] ?? 0) < (m['count'] ?? 0) ? ' · 部分上报' : ''}';
  }

  String state(Object? code) => switch (code) {
    'succeeded' || 'completed' => '已完成',
    'partially_completed' => '部分完成',
    'failed' || 'error' => '执行失败',
    'running' || 'queued' => '运行中',
    'awaiting_network_permission' => '等待授权',
    'paused' || 'pausing' => '已暂停',
    'waiting_for_input' ||
    'waiting_for_approval' ||
    'waiting_for_user' => '等待回应',
    'cancelled' || 'canceled' || 'aborted' => '已停止',
    _ => '其他',
  };
  Map<String, String> _scopeFilters() => {
    if (scope != 'me') 'scope': scope,
    'learning': ?learning,
  };
  Future<void> _fetch({bool more = false, bool refresh = false}) async {
    final id = ++request;
    final end = dates?.end;
    final filters = <String, String>{
      ..._scopeFilters(),
      if (status != 'all') 'status': status,
      'group': ?group,
      if (end != null) 'from': dates!.start.millisecondsSinceEpoch.toString(),
      if (end != null)
        'until':
            (grouped
                    ? int.parse(widget.initial!['until']!)
                    : DateTime(
                        end.year,
                        end.month,
                        end.day + 1,
                      ).millisecondsSinceEpoch)
                .toString(),
      if (more) 'cursor': summary!['next'],
    };
    setState(() {
      error = null;
      loading = true;
      if (!more && !refresh) {
        summary = null;
        rows = [];
      }
    });
    try {
      final cloud = widget.cloud;
      final signed = await cloud.hasLocalEmailSession;
      if (!mounted || request != id) return;
      final v = signed ? await cloud.personalUsage(filters) : null;
      if (!mounted || id != request) return;
      setState(() {
        loading = false;
        if (v == null || (v['v'] != 2 && v['v'] != 3)) {
          summary = null;
          rows = [];
          options = {};
          accounts = {};
          error = v == null ? '请先登录 π' : '当前服务暂不支持使用统计';
          return;
        }
        extended = v['v'] == 3;
        if (v['reset_learning'] == true) learning = null;
        options = Map<String, String>.from(v['options']);
        accounts = Map<String, String>.from(v['accounts'] ?? {});
        if (refresh && rows.length > 20 && scope == 'me') {
          summary = {...v, 'next': summary?['next']};
          final fresh = (v['items'] as List).whereType<Map>();
          rows = [
            ...fresh,
            ...rows.where((r) => !fresh.any((e) => e['key'] == r['key'])),
          ];
        } else {
          summary = v;
          if (!more) rows = [];
          rows.addAll((v['items'] as List).whereType<Map>());
        }
      });
    } catch (e) {
      if (mounted && id == request) {
        setState(() {
          loading = false;
          if (scope != 'me' ||
              e is CapabilityCloudResponseError &&
                  [401, 403].contains(e.status)) {
            summary = null;
            rows = [];
            options = {};
            accounts = {};
            scope = 'me';
            learning = null;
          }
          error = '暂时无法读取使用统计';
        });
      }
    }
  }

  Future<void> _chooseDate() async {
    final now = DateTime.now();
    final range = await showDateRangePicker(
      context: context,
      initialDateRange: dates,
      firstDate: DateTime(2020),
      lastDate: now,
    );
    if (mounted && range != null) {
      period = 'custom';
      dates = range;
      _fetch();
    }
  }

  String period = 'all';
  static const periods = {
    'all': '全部时间',
    '1': '今天',
    '7': '近 7 天',
    '30': '近 30 天',
    'custom': '自定义日期',
  };
  void _setPeriod(String key) {
    if (key == 'custom') {
      _chooseDate();
      return;
    }
    final today = DateUtils.dateOnly(DateTime.now());
    final days = int.tryParse(key);
    dates = days == null
        ? null
        : DateTimeRange(
            start: DateTime(today.year, today.month, today.day - days + 1),
            end: today,
          );
    period = key;
    _fetch();
  }

  Widget _filter(
    String tooltip,
    IconData icon,
    Map<String, String> choices,
    String key,
    ValueChanged<String> select, {
    String? label,
  }) => Builder(
    builder: (button) => Tooltip(
      message: tooltip,
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: () async {
          final picked = await showPiMenuCard<String>(
            button,
            width: 240,
            alignLeft: true,
            builder: (ctx) => Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final e in choices.entries)
                  piMenuItem(ctx, e.key, e.value, selected: e.key == key),
              ],
            ),
          );
          if (mounted && picked != null) select(picked);
        },
        child: Container(
          constraints: const BoxConstraints(minHeight: 48),
          padding: const EdgeInsets.symmetric(horizontal: 5),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 19, color: piPageInk),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  label ?? choices[key] ?? '学习任务',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 15, color: piPageInk),
                ),
              ),
              const SizedBox(width: 5),
              const Icon(
                PhosphorIconsRegular.caretDown,
                size: 14,
                color: settingsMuted,
              ),
            ],
          ),
        ),
      ),
    ),
  );
  String failure(Object? value) => switch (value) {
    'timeout' => '等待响应超时，可回到原对话重试。',
    'connection' => '连接中断，请检查网络后重试。',
    'format' => '返回内容无法读取，请稍后重试。',
    'size' => '本次内容过长，请精简资料后重试。',
    _ => '任务未能完成，请回到原对话查看具体提示。',
  };

  void _details(Map row, String? task) {
    if (extended) {
      Navigator.push<void>(
        context,
        MaterialPageRoute(
          settings: const RouteSettings(name: '/pi/settings/usage/detail'),
          builder: (_) => AgentUsageDetail(
            cloud: widget.cloud,
            scope: scope,
            taskKey: row['key'],
            locate: grouped,
          ),
        ),
      );
      return;
    }
    final session = widget.cloud.emailSessionRevision;
    final revision = session.value;
    final status = state(row['state']);
    Navigator.push<void>(
      context,
      MaterialPageRoute(
        settings: const RouteSettings(name: '/pi/settings/usage/detail'),
        builder: (page) => Scaffold(
          backgroundColor: settingsGround,
          appBar: settingsBar(page, '任务详情'),
          body: ValueListenableBuilder<int>(
            valueListenable: session,
            builder: (_, current, child) => current == revision
                ? child!
                : const Center(child: Text('账号已切换，请返回查看。')),
            child: SettingsBody(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        row['title'],
                        style: const TextStyle(
                          color: piPageInk,
                          fontSize: 20,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        '${time(row['at'])}    ·    $status',
                        style: const TextStyle(color: settingsMuted),
                      ),
                    ],
                  ),
                ),
                SettingsGroup(
                  title: '任务信息',
                  children: [
                    if (task != null) SettingsValue('学习任务', task),
                    SettingsValue('运行耗时', duration(row['duration_ms'])),
                    SettingsValue('等待时间', duration(row['waiting_ms'])),
                  ],
                ),
                SettingsGroup(
                  title: '调用与用量',
                  children: [
                    SettingsValue('调用次数', number(row['count'])),
                    SettingsValue('输入 Token', usage(row, 'input')),
                    SettingsValue('输出 Token', usage(row, 'output')),
                  ],
                ),
                if (row['incomplete'] == true) const Text('部分历史时段未上报'),
                if (status == '执行失败')
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          '失败原因',
                          style: TextStyle(color: settingsMuted, fontSize: 13),
                        ),
                        const SizedBox(height: 10),
                        Text(failure(row['failure'])),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _overview(Map m) {
    final totals = m['totals'] as Map;
    final fields = {
      '任务数': number(m['tasks']),
      '调用次数': number(totals['count'] ?? 0),
      '输入 Token': usage(totals, 'input'),
      '输出 Token': usage(totals, 'output'),
      '运行耗时': duration(totals['duration_ms']),
      '等待时间': duration(totals['waiting_ms']),
    };
    final groups = <String, int>{};
    for (final e in (m['states'] as Map).entries) {
      final status = state(e.key);
      if (e.value > 0) {
        groups[status] = (groups[status] ?? 0) + (e.value as int);
      }
    }
    const colors = {
      '已完成': Color(0xff31353d),
      '已停止': Color(0xffacb3be),
      '执行失败': Color(0xffcb5549),
      '部分完成': Color(0xff738aa0),
      '运行中': Color(0xff426b99),
      '等待回应': Color(0xffac8959),
      '已暂停': Color(0xff787786),
      '其他': Color(0xff949698),
    };
    final statuses = colors.keys.where(groups.containsKey).toList();
    return SettingsGroup(
      title: '使用概览',
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              LayoutBuilder(
                builder: (context, box) {
                  final scale = MediaQuery.textScalerOf(context).scale(16) / 16;
                  final columns = box.maxWidth >= 510 * scale
                      ? 3
                      : box.maxWidth >= 222 * scale
                      ? 2
                      : 1;
                  return Wrap(
                    spacing: 12,
                    runSpacing: 19,
                    children: [
                      for (final e in fields.entries)
                        SizedBox(
                          width: (box.maxWidth - 12 * (columns - 1)) / columns,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                e.key,
                                style: const TextStyle(
                                  fontSize: 13,
                                  color: settingsMuted,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                e.value,
                                style: TextStyle(
                                  fontSize:
                                      e.value.length > 10 ||
                                          e.value.contains("上报")
                                      ? 15
                                      : 21,
                                  color: piPageInk,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  );
                },
              ),
              if (statuses.isNotEmpty) ...[
                const SizedBox(height: 21),
                ExcludeSemantics(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(3),
                    child: Row(
                      spacing: 2,
                      children: [
                        for (final entry in statuses)
                          Expanded(
                            flex: groups[entry]!,
                            child: Container(height: 6, color: colors[entry]),
                          ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 13,
                  runSpacing: 6,
                  children: [
                    for (final entry in statuses)
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          CircleAvatar(
                            radius: 3,
                            backgroundColor: colors[entry],
                          ),
                          const SizedBox(width: 5),
                          Text(
                            '$entry  ${number(groups[entry])}',
                            style: const TextStyle(
                              fontSize: 12,
                              color: settingsMuted,
                            ),
                          ),
                        ],
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _openPage(String name, Widget body) {
    final directory = LearningSpaceStore.directoryRevision.value;
    final session = widget.cloud.emailSessionRevision;
    final revision = session.value;
    return ValueListenableBuilder<int>(
      valueListenable: session,
      builder: (context, current, _) => Scaffold(
        backgroundColor: settingsGround,
        appBar: settingsBar(context, name),
        body: current != revision
            ? const Center(child: Text('账号已切换，请返回查看。'))
            : ValueListenableBuilder<int>(
                valueListenable: LearningSpaceStore.directoryRevision,
                builder: (_, value, _) => value == directory
                    ? body
                    : const Center(child: Text('学习目录已变化，请返回查看。')),
              ),
      ),
    );
  }

  Widget _analysis(Map m) {
    final a = m['analysis'] as Map;
    final groups = (a['groups'] as List).whereType<Map>();
    final span = dates == null
        ? '近 7 天'
        : '${date(dates!.start)} – ${date(dates!.end)}';
    final headline = a['tasks'] == 0
        ? '这段时间没有任务'
        : groups.isEmpty
        ? '没有发现失败或异常'
        : '${a['failed']} 项失败 · ${a['anomaly']} 项异常';
    final overview = groups.isEmpty
        ? headline
        : '$headline\n最多发生在「${groups.first['operation']}」· ${groups.first['count']} 项';
    final cloud = widget.cloud;
    final filters = _scopeFilters();
    void openReport() {
      final revision = cloud.emailSessionRevision.value;
      final name = accounts[scope] ?? (scope == 'all' ? '全部账号' : '我的');
      final selected = learning == null ? null : options[learning] ?? '未关联学习任务';
      final page = _openPage(
        '失败与异常总结',
        SettingsBody(
          children: [
            SettingsGroup(
              children: [
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text([name, ?selected, span].join(' · ')),
                      const SizedBox(height: 8),
                      Text(
                        headline,
                        style: const TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        '共 ${a['tasks']} 项任务 · ${time(a['at'])} 更新',
                        style: const TextStyle(color: settingsMuted),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            for (final g in groups)
              SettingsGroup(
                children: [
                  InkWell(
                    onTap: () {
                      if (!mounted ||
                          revision != cloud.emailSessionRevision.value) {
                        return;
                      }
                      final tasks = _openPage(
                        '相关任务',
                        _Usage(
                          cloud,
                          initial: {
                            ...filters,
                            'from': '${a['from']}',
                            'until': '${a['until']}',
                            'group': g['group'],
                          },
                        ),
                      );
                      Navigator.push<void>(
                        context,
                        MaterialPageRoute(builder: (_) => tasks),
                      );
                    },
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            "${g['operation']} · ${g['count']} 项",
                            style: const TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            g['reason'],
                            style: const TextStyle(height: 1.5),
                          ),
                          const SizedBox(height: 10),
                          Text(
                            [
                              '失败 ${g['failed']}',
                              '部分完成 ${g['partial']}',
                              '已恢复 ${g['recovered']}',
                              '降级 ${g['degraded']}',
                              '交付异常 ${g['delivery']}',
                              if (g['people'] != null) '影响 ${g['people']} 人',
                            ].join(' · '),
                            style: const TextStyle(
                              fontSize: 13,
                              color: settingsMuted,
                              height: 1.6,
                            ),
                          ),
                          Text(
                            '同类任务 ${g['count']}/${g['total']} · ${g['baseline'] == 0 ? '暂无可比数据' : '上期 ${g['previous']}/${g['baseline']} · ${g['trend'] ?? ''}'}${g['total'] < 5 ? ' · 样本较少' : ''}',
                            style: const TextStyle(
                              fontSize: 13,
                              color: settingsMuted,
                            ),
                          ),
                          const SizedBox(height: 10),
                          Text(
                            g['advice'],
                            style: const TextStyle(height: 1.45),
                          ),
                          const SizedBox(height: 12),
                          const Text(
                            '查看相关任务  ›',
                            style: TextStyle(fontWeight: FontWeight.w600),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
          ],
        ),
      );
      Navigator.push<void>(context, MaterialPageRoute(builder: (_) => page));
    }

    return SettingsGroup(
      title: '自动总结 · $span',
      children: [
        SettingsRow(title: '失败与异常总结', detail: overview, onTap: openReport),
      ],
    );
  }

  Widget _diagnosticHeader(Map m) {
    final counts = m['counts'] as Map;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsGroup(
          title: '使用概览',
          children: [
            Row(
              children: [
                for (final k in ['all', 'failed', 'anomaly'])
                  Expanded(
                    child: InkWell(
                      onTap: () => _filterState(k),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          vertical: 16,
                          horizontal: 4,
                        ),
                        child: Column(
                          children: [
                            Text(
                              {
                                'all': '全部任务',
                                'failed': '执行失败',
                                'anomaly': '运行异常',
                              }[k]!,
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                fontSize: 13,
                                color: settingsMuted,
                              ),
                            ),
                            Text(
                              number(k == 'all' ? m['tasks'] : counts[k]),
                              style: TextStyle(
                                fontSize: 25,
                                fontWeight: FontWeight.w600,
                                color: k == 'failed' && counts[k] > 0
                                    ? const Color(0xffc3202b)
                                    : piPageInk,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            ExpansionTile(
              title: const Text('用量与耗时', style: TextStyle(fontSize: 15)),
              shape: const Border(),
              children: [_overview(m)],
            ),
          ],
        ),
        _analysis(m),
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            for (final k in ['all', 'failed', 'anomaly', 'succeeded'])
              TextButton(
                style: TextButton.styleFrom(
                  minimumSize: const Size(48, 48),
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  foregroundColor: status == k ? Colors.white : piPageInk,
                  backgroundColor: status == k ? piPageInk : null,
                ),
                onPressed: () => _filterState(k),
                child: Text(statuses[k]!),
              ),
            _filter(
              '更多状态',
              PhosphorIconsRegular.funnel,
              statuses,
              status,
              _filterState,
              label: statuses.keys.take(4).contains(status)
                  ? '更多'
                  : statuses[status],
            ),
          ],
        ),
        if (['succeeded', 'anomaly'].contains(status))
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 6),
            child: Text(
              '重试后恢复、降级完成也计入已完成。',
              style: TextStyle(color: settingsMuted, fontSize: 13),
            ),
          ),
        const SizedBox(height: 12),
      ],
    );
  }

  void _filterState(String key) {
    status = key;
    _fetch();
  }

  Widget _item(Map r) {
    final problem = r['failed'] == true || r['anomaly'] == true;
    final headline = r['reason'] ?? r['outcome'];
    final statusLabels = (r['flags'] as List).map((k) => statuses[k]).nonNulls;
    return InkWell(
      key: ValueKey(r['key']),
      onTap: () => _details(r, null),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 13),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    r['title'],
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    statusLabels.isEmpty || r['failed'] == true
                        ? state(r['state'])
                        : statusLabels.join(' · '),
                    style: TextStyle(
                      fontSize: 13,
                      color: r['failed'] == true
                          ? const Color(0xffc3202b)
                          : settingsMuted,
                    ),
                  ),
                ),
                const Icon(Icons.chevron_right, size: 17, color: settingsMuted),
              ],
            ),
            if (headline != null && headline != '')
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  headline,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 14,
                    height: 1.4,
                    color: problem && r['failed'] == true
                        ? const Color(0xffc3202b)
                        : piPageInk,
                  ),
                ),
              ),
            const SizedBox(height: 5),
            Text(
              [
                if (scope != 'me') r['account'],
                time(r['at']),
                if (r['learning'] != null) r['learning'],
                if (r['tool_count'] != null) '工具 ${r['tool_count']} 次',
              ].join(' · '),
              style: const TextStyle(fontSize: 12.5, color: settingsMuted),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final m = summary;
    final tasks = {'none': '未关联学习任务', ...options};
    final labels = <String, String>{'all': '全部学习任务'};
    final totals = <String, int>{}, seen = <String, int>{};
    for (final name in tasks.values) {
      totals[name] = (totals[name] ?? 0) + 1;
    }
    for (final entry in tasks.entries) {
      final v = entry.value;
      final index = seen[v] = (seen[v] ?? 0) + 1;
      labels[entry.key] = totals[v] == 1 ? v : '$v · $index';
    }
    final filtered =
        dates != null || learning != null || scope != 'me' || status != 'all';
    return SettingsBody(
      children: [
        if (!grouped)
          Wrap(
            spacing: 7,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (accounts.isNotEmpty)
                _filter(
                  '选择账号',
                  PhosphorIconsRegular.users,
                  {'me': '我的', 'all': '全部账号', ...accounts},
                  scope,
                  (key) {
                    scope = key;
                    learning = null;
                    options = {};
                    _fetch();
                  },
                ),
              _filter(
                '选择时间',
                PhosphorIconsRegular.calendarBlank,
                periods,
                period,
                _setPeriod,
                label: period == 'custom' && dates != null
                    ? '${date(dates!.start)} – ${date(dates!.end)}'
                    : null,
              ),
              if (scope == 'me')
                _filter(
                  '选择学习任务',
                  PhosphorIconsRegular.bookOpen,
                  labels,
                  learning ?? 'all',
                  (value) {
                    learning = value == 'all' ? null : value;
                    _fetch();
                  },
                ),
              if (filtered)
                TextButton(
                  onPressed: () {
                    learning = null;
                    scope = 'me';
                    status = 'all';
                    _setPeriod('all');
                  },
                  child: const Text('清除筛选'),
                ),
            ],
          ),
        const SizedBox(height: 10),
        if (m != null && m['missing'] > 0)
          Padding(
            padding: const EdgeInsets.only(bottom: 14),
            child: Text('${m['missing']} 项历史记录缺少分时数据，时间筛选仅统计已记录的时段。'),
          ),
        if (m?['directory_missing'] == true)
          const Text('暂未读到当前学习目录，已隐藏未核实的名称。'),
        if (m != null && (m['tasks'] > 0 || extended)) ...[
          if (grouped)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(
                '${date(dates!.start)} – ${date(dates!.end)} · ${accounts[scope] ?? (scope == 'all' ? '全部账号' : '我的')}',
              ),
            )
          else if (extended)
            _diagnosticHeader(m)
          else ...[
            const Text('当前服务仅提供历史用量，暂不支持完整轨迹。'),
            _overview(m),
          ],
          SettingsGroup(
            title: '任务明细',
            trailing: Text(
              '共 ${number(m['matched'] ?? m['tasks'])} 项',
              style: const TextStyle(fontSize: 13, color: settingsMuted),
            ),
            children: [
              if (rows.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(22),
                  child: Text(m['tasks'] == 0 ? '当前范围还没有任务' : '当前范围没有符合条件的任务'),
                ),
              for (final r in rows)
                if (extended)
                  _item(r)
                else
                  SettingsRow(
                    key: ValueKey(r['key'] ?? r),
                    title: r['title'],
                    detail: time(r['at']),
                    value: state(r['state']),
                    onTap: () => _details(r, labels[learning]),
                  ),
              if (m['next'] != null && error == null)
                TextButton(
                  onPressed: loading ? null : () => _fetch(more: true),
                  child: Text(loading ? '正在读取…' : '加载更多'),
                ),
            ],
          ),
        ],
        if ((m != null && m['tasks'] == 0 && !extended) ||
            error != null ||
            m == null && loading)
          SettingsGroup(
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(
                  vertical: 55,
                  horizontal: 18,
                ),
                child: Column(
                  children: [
                    const Icon(
                      PhosphorIconsRegular.chartBar,
                      size: 35,
                      color: settingsMuted,
                    ),
                    const SizedBox(height: 18),
                    Semantics(
                      liveRegion: true,
                      child: Text(
                        error ??
                            (loading
                                ? '正在读取…'
                                : filtered
                                ? '没有符合条件的任务'
                                : '还没有使用记录'),
                        style: const TextStyle(fontSize: 16, color: piPageInk),
                      ),
                    ),
                    if (error != null) ...[
                      const SizedBox(height: 10),
                      const Text(
                        '稍后可以重新读取，或查看本机评测报告。',
                        style: TextStyle(fontSize: 13, color: settingsMuted),
                      ),
                      const SizedBox(height: 16),
                      OutlinedButton(
                        onPressed: () => _fetch(),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: piPageInk,
                        ),
                        child: const Text('重新读取'),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        const AgentEvaluationReportTile(),
      ],
    );
  }
}
