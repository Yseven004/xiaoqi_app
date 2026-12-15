import 'dart:async';
import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import '../../pages/note_management_page.dart';
import '../../services/database_service.dart';
import '../../widgets/app_toast.dart';
import '../../widgets/login_input_focus.dart';
import '../../widgets/pi_press_theme.dart';
import 'schedule_editor.dart';
import 'schedule_controls.dart';
import 'schedule_panel.dart';
import 'schedule_art.dart';
import '../../widgets/learning_glyph.dart';
import '../../services/agent_result_pdf.dart';
import 'report_actions.dart';
import 'package:share_plus/share_plus.dart';

import 'scheduled_task.dart';
import 'scheduled_tasks.dart';

enum _Status {
  all('全部'),
  on('已开启'),
  off('已暂停');

  const _Status(this.label);
  final String label;
}

enum _Sort {
  standard('默认'),
  next('下次运行'),
  updated('最近更新'),
  name('名称');

  const _Sort(this.label);
  final String label;
}

class ScheduleFollowUp {
  const ScheduleFollowUp(this.result, this.question);
  final ScheduledResult result;
  final String question;
}

class ScheduledTasksPage extends StatefulWidget {
  const ScheduledTasksPage({super.key, required this.store});
  final ScheduledTasks store;
  @override
  State<ScheduledTasksPage> createState() => _ScheduledTasksPageState();
}

class _ScheduledTasksPageState extends State<ScheduledTasksPage>
    with WidgetsBindingObserver, LoginInputFocus {
  final search = TextEditingController();
  final focus = FocusNode();
  @override
  Iterable<(FocusNode, TextEditingController)> get loginFields => [
    (focus, search),
  ];
  _Status status = _Status.all;
  _Sort sort = _Sort.standard;
  ScheduledTasks get store => widget.store;
  @override
  void initState() {
    super.initState();
    unawaited(store.acknowledge());
  }

  @override
  void dispose() {
    search.dispose();
    focus.dispose();
    super.dispose();
  }

  List<ScheduledTask> get filtered {
    final query = search.text.trim().toLowerCase();
    final list = store.tasks
        .where(
          (t) =>
              !t.cancelled &&
              (status == _Status.all || t.enabled == (status == _Status.on)) &&
              (query.isEmpty ||
                  t.instruction.toLowerCase().contains(query) ||
                  t.rule.label.contains(query)),
        )
        .toList();
    final now = store.now;
    int next(ScheduledTask t) {
      final ts = t.rule.next(now);
      return !t.enabled || ts == 0 ? 0x7fffffffffffffff : ts;
    }

    if (sort != _Sort.standard) {
      list.sort(
        (a, b) => switch (sort) {
          _Sort.next => next(a).compareTo(next(b)),
          _Sort.name => a.title.compareTo(b.title),
          _ => b.updated.compareTo(a.updated),
        },
      );
    } else {
      list.sort(
        (a, b) => a.enabled == b.enabled
            ? b.updated.compareTo(a.updated)
            : a.enabled
            ? -1
            : 1,
      );
    }
    return list;
  }

  void _follow(ScheduleFollowUp data) {
    if (!mounted) return;
    final page = ModalRoute.of(context);
    final nav = Navigator.of(context);
    nav.popUntil((route) => route == page);
    nav.pop(data);
  }

  Future<void> _openPlan(String id) async {
    await Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => PiPressTheme(
          child: _PlanPage(id: id, store: store, onOpen: _openResult),
        ),
      ),
    );
  }

  Future<void> _openResult(ScheduledResult r) async {
    try {
      final full = await store.read(r);
      if (!mounted) return;
      await Navigator.push(
        context,
        MaterialPageRoute<void>(
          builder: (_) => PiPressTheme(
            child: _ReportPage(result: full, store: store, onFollow: _follow),
          ),
        ),
      );
    } catch (_) {
      if (mounted) AppToast.show(context, '读取报告失败，请重试');
    }
  }

  Widget _filter(BuildContext context) => ScheduleMenu<Object>(
    tooltip: '筛选和排序',
    filter: true,
    active: status != _Status.all || sort != _Sort.standard,
    items: [
      scheduleMenuTitle(context, '状态'),
      for (final v in _Status.values)
        scheduleItem(context, v, v.label, selected: status == v),
      const PopupMenuDivider(),
      scheduleMenuTitle(context, '排序方式'),
      for (final v in _Sort.values)
        scheduleItem(context, v, v.label, selected: sort == v),
    ],
    onSelected: (choice) => setState(() {
      if (choice is _Status) status = choice;
      if (choice is _Sort) sort = choice;
    }),
  );

  Future<void> _create() async {
    if (await editScheduledTask(context, store) && mounted) {
      setState(() {
        search.clear();
        status = _Status.all;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = ScheduleLayout(context);
    return PiPressTheme(
      child: Scaffold(
        backgroundColor: Colors.white,
        appBar: scheduleHeader(
          context,
          '定时任务',
          actions: [ScheduleButton('新建', _create, add: true)],
        ),
        body: _Body(
          child: ListenableBuilder(
            listenable: store,
            builder: (ctx, _) {
              final items = filtered;
              final empty = !store.tasks.any((t) => !t.cancelled);
              final pending = store.tasks.any(
                (t) => t.cancelled && store.status[t.id] != null,
              );
              final reports = store.recent;
              return Column(
                children: [
                  _SearchRow(
                    search: search,
                    focus: focus,
                    hint: '搜索任务',
                    changed: () => setState(() {}),
                    filter: _filter(ctx),
                  ),
                  if (store.storageError case final error?)
                    _Notice(error, onTap: store.tick),
                  if (pending) _Notice('联网后将撤销同步和对外操作授权', onTap: store.tick),
                  Expanded(
                    child: RefreshIndicator(
                      onRefresh: store.tick,
                      child: CustomScrollView(
                        physics: const AlwaysScrollableScrollPhysics(),
                        slivers: [
                          if (empty && store.storageError == null)
                            if (reports.isEmpty)
                              const SliverFillRemaining(
                                hasScrollBody: false,
                                child: _EmptyTasks(),
                              )
                            else
                              const SliverToBoxAdapter(
                                child: _EmptyTasks(compact: true),
                              )
                          else if (!empty) ...[
                            const SliverToBoxAdapter(child: _Section('我的任务')),
                            if (items.isEmpty)
                              SliverToBoxAdapter(
                                child: Padding(
                                  padding: EdgeInsets.symmetric(
                                    vertical: l.gap,
                                  ),
                                  child: Center(
                                    child: Text(
                                      '没有符合条件的任务',
                                      style: l.secondary,
                                    ),
                                  ),
                                ),
                              ),
                            SliverList.builder(
                              itemCount: items.length,
                              itemBuilder: (_, i) {
                                final t = items[i];
                                return _TaskRow(
                                  key: ValueKey(t.id),
                                  task: t,
                                  store: store,
                                  onTap: () => _openPlan(t.id),
                                );
                              },
                            ),
                          ],
                          if (reports.isNotEmpty) ...[
                            SliverToBoxAdapter(
                              child: _Section(
                                '最近结果',
                                trailing: TextButton(
                                  style: PiPressTheme.buttonStyle(
                                    TextButton.styleFrom(
                                      padding: EdgeInsets.zero,
                                      foregroundColor: scheduleSecondary,
                                    ),
                                  ),
                                  onPressed: () => Navigator.push(
                                    ctx,
                                    MaterialPageRoute<void>(
                                      builder: (_) => PiPressTheme(
                                        child: _ResultsPage(
                                          store: store,
                                          onOpen: _openResult,
                                        ),
                                      ),
                                    ),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        '查看全部',
                                        style: l.type(
                                          l.body,
                                          color: scheduleSecondary,
                                        ),
                                      ),
                                      const SizedBox(width: 3),
                                      LearningGlyph(
                                        Mark.right,
                                        size: l.tablet ? 18 : 14,
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                            SliverList.builder(
                              itemCount: reports.length.clamp(0, 3),
                              itemBuilder: (_, i) {
                                final r = reports[i];
                                return _ReportRow(
                                  key: ValueKey('recent-${r.taskId}-${r.due}'),
                                  result: r,
                                  now: store.now,
                                  mode: _ResultMode.recent,
                                  onTap: () => _openResult(r),
                                );
                              },
                            ),
                          ],
                          if (!empty || reports.isNotEmpty)
                            const SliverToBoxAdapter(
                              child: SizedBox(height: 24),
                            ),
                        ],
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

class _Body extends StatelessWidget {
  const _Body({required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => SafeArea(
    child: Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 980),
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: ScheduleLayout(context).gutter,
          ),
          child: child,
        ),
      ),
    ),
  );
}

class _Section extends StatelessWidget {
  const _Section(this.title, {this.trailing});
  final String title;
  final Widget? trailing;
  @override
  Widget build(BuildContext context) {
    final l = ScheduleLayout(context);
    return Padding(
      padding: EdgeInsets.only(
        top: l.tablet ? 23 : 14,
        bottom: l.tablet ? 10 : 3,
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: l.tablet ? 44 : 40),
        child: Row(
          children: [
            Expanded(child: Text(title, style: l.heading)),
            ?trailing,
          ],
        ),
      ),
    );
  }
}

class _SearchRow extends StatelessWidget {
  const _SearchRow({
    required this.search,
    required this.focus,
    required this.hint,
    required this.changed,
    required this.filter,
  });
  final TextEditingController search;
  final FocusNode focus;
  final String hint;
  final VoidCallback changed;
  final Widget filter;
  @override
  Widget build(BuildContext context) {
    final l = ScheduleLayout(context);
    return Padding(
      padding: EdgeInsets.only(top: l.tablet ? 11 : 6),
      child: Row(
        children: [
          Expanded(
            child: ScheduleSearch(
              controller: search,
              focus: focus,
              hint: hint,
              changed: changed,
            ),
          ),
          SizedBox(width: l.tablet ? 14 : 6),
          filter,
        ],
      ),
    );
  }
}

class _EmptyTasks extends StatelessWidget {
  const _EmptyTasks({this.compact = false});
  final bool compact;
  @override
  Widget build(BuildContext context) {
    final l = ScheduleLayout(context);
    return Center(
      child: Padding(
        padding: EdgeInsets.only(
          top: compact ? 30 : 16,
          bottom: compact ? 0 : MediaQuery.sizeOf(context).height * .11,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (compact)
              const SizedBox(
                height: 120,
                child: FittedBox(child: ScheduleArt.sleep()),
              )
            else
              const ScheduleArt.sleep(),
            SizedBox(
              height: compact
                  ? 16
                  : l.tablet
                  ? 38
                  : 24,
            ),
            Text(
              '还没有定时任务',
              style: l.type(compact ? l.section : l.title, bold: true),
            ),
            SizedBox(height: l.tablet ? 16 : 10),
            Text(
              '点右上角「新建」，让 π 按时帮你做事。',
              style: l.type(l.body, color: scheduleSecondary),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }
}

class _Notice extends StatelessWidget {
  const _Notice(this.text, {required this.onTap});
  final String text;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(child: Text(text, style: ScheduleLayout(context).secondary)),
      TextButton(onPressed: onTap, child: const Text('重试')),
    ],
  );
}

String _time(DateTime d) => clockText(d.hour * 60 + d.minute);
String _when(
  int timestamp,
  int now, {
  bool upcoming = false,
  bool onlyDate = false,
}) {
  final d = beijingTime(timestamp);
  final today = beijingTime(now);
  final days = DateTime.utc(
    d.year,
    d.month,
    d.day,
  ).difference(DateTime.utc(today.year, today.month, today.day)).inDays;
  final date = switch (days) {
    0 => '今天',
    1 => '明天',
    -1 => '昨天',
    > 1 && < 7 when upcoming => weekdayNames[d.weekday - 1],
    _ => '${d.year == today.year ? "" : "${d.year} 年 "}${d.month} 月 ${d.day} 日',
  };
  return onlyDate ? date : '$date ${_time(d)}';
}

String _next(ScheduledTasks store, ScheduledTask task) {
  final next = task.rule.next(store.now);
  return store.status[task.id] ??
      (next == 0
          ? '已结束'
          : !task.enabled
          ? '已暂停'
          : _when(next, store.now, upcoming: true));
}

class _TaskRow extends StatelessWidget {
  const _TaskRow({
    super.key,
    required this.task,
    required this.store,
    required this.onTap,
  });
  final ScheduledTask task;
  final ScheduledTasks store;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l = ScheduleLayout(context);
    final next = _next(store, task);
    final narrow =
        MediaQuery.sizeOf(context).width < 480 ||
        MediaQuery.textScalerOf(context).scale(l.body) > 25 ||
        next.length > 12;
    return InkWell(
      onTap: onTap,
      child: Container(
        constraints: BoxConstraints(minHeight: l.tablet ? 90 : 74),
        decoration: const BoxDecoration(
          border: Border(bottom: BorderSide(color: scheduleLine)),
        ),
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Row(
          children: [
            ScheduleArt.clock(task.rule.beijingMinute, paused: !task.enabled),
            SizedBox(width: l.tablet ? 23 : 13),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      if (store.unseenTasks.contains(task.id))
                        const SemanticsDot(),
                      Expanded(
                        child: Text(
                          task.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: l.type(
                            l.rowTitle,
                            bold: true,
                            color: task.enabled
                                ? scheduleInk
                                : scheduleSecondary,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(
                    [task.rule.label, if (narrow) next].join(' · '),
                    style: l.type(l.tablet ? 17 : 14, color: scheduleSecondary),
                  ),
                ],
              ),
            ),
            if (!narrow) ...[
              const SizedBox(width: 12),
              Text(next, style: l.type(l.body, color: scheduleSecondary)),
              SizedBox(width: l.tablet ? 22 : 8),
            ],
            _TaskMenu(task: task, store: store),
          ],
        ),
      ),
    );
  }
}

Future<void> _save(
  BuildContext context,
  ScheduledTasks store,
  ScheduledTask task,
) async {
  try {
    await store.save(task);
  } catch (_) {
    if (context.mounted) AppToast.show(context, '修改未保存，请重试');
  }
}

Future<void> _toggle(
  BuildContext context,
  ScheduledTasks store,
  ScheduledTask task,
) async {
  if (!task.enabled &&
      (task.rule.next(store.now) == 0 ||
          task.action != null ||
          task.reader != null ||
          task.materials.isNotEmpty ||
          task.generateImage)) {
    await editScheduledTask(context, store, existing: task, activate: true);
    return;
  }
  await _save(
    context,
    store,
    task.changed(enabled: !task.enabled, now: store.now),
  );
}

class _TaskMenu extends StatelessWidget {
  const _TaskMenu({
    required this.task,
    required this.store,
    this.detail = false,
  });
  final ScheduledTask task;
  final ScheduledTasks store;
  final bool detail;
  @override
  Widget build(BuildContext context) {
    final edge = ScheduleLayout(context).tablet ? 21.0 : 19.0;
    return ScheduleMenu<String>(
      tooltip: '任务操作',
      items: [
        if (!detail)
          scheduleItem(
            context,
            'edit',
            '编辑',
            icon: Icon(Icons.edit_outlined, size: edge, color: scheduleInk),
          ),
        scheduleItem(
          context,
          'toggle',
          task.enabled ? '暂停' : '恢复',
          icon: Icon(
            task.enabled
                ? Icons.pause_circle_outline
                : Icons.play_circle_outline,
            size: edge,
            color: scheduleInk,
          ),
        ),
        if (detail && task.materials.isNotEmpty)
          scheduleItem(context, 'materials', '撤销资料授权并暂停'),
        if (detail && task.reader != null)
          scheduleItem(context, 'reader', '撤销查询授权并暂停'),
        if (detail && task.action != null)
          scheduleItem(context, 'action', '撤销对外操作并暂停'),
        const PopupMenuDivider(),
        scheduleItem(
          context,
          'cancel',
          '取消定时任务',
          danger: true,
          icon: CustomPaint(
            size: Size.square(edge),
            painter: const _CancelIcon(),
          ),
        ),
      ],
      onSelected: (action) async {
        switch (action) {
          case 'edit':
            await editScheduledTask(context, store, existing: task);
          case 'toggle':
            await _toggle(context, store, task);
          case 'cancel':
            await _cancel(context, task, store, close: detail);
          case 'materials':
          case 'reader':
          case 'action':
            await _save(
              context,
              store,
              task.changed(
                enabled: false,
                now: store.now,
                revokeMaterials: action == 'materials',
                revokeReader: action == 'reader',
                revokeAction: action == 'action',
              ),
            );
        }
      },
    );
  }
}

class _CancelIcon extends CustomPainter {
  const _CancelIcon();
  @override
  void paint(Canvas c, Size size) {
    c.scale(size.width / 24);
    final line = Paint()
      ..color = scheduleRed
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 1.55;
    c.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTRB(1.5, 3.5, 22.5, 22.5),
        const Radius.circular(3),
      ),
      line,
    );
    c.drawPath(
      Path()
        ..moveTo(7, 1)
        ..lineTo(7, 6)
        ..moveTo(17, 1)
        ..lineTo(17, 6)
        ..moveTo(2, 9)
        ..lineTo(22, 9)
        ..moveTo(9.5, 13)
        ..lineTo(14.5, 18)
        ..moveTo(9.5, 18)
        ..lineTo(14.5, 13),
      line,
    );
  }

  @override
  bool shouldRepaint(_CancelIcon old) => false;
}

Future<void> _cancel(
  BuildContext context,
  ScheduledTask task,
  ScheduledTasks store, {
  bool close = false,
}) async {
  final l = ScheduleLayout(context);
  final ok = await showDialog<bool>(
    context: context,
    barrierColor: const Color(0x76000000),
    builder: (ctx) => PiPressTheme(
      child: Dialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 20),
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(l.tablet ? 24 : 21),
        ),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: l.tablet ? 414 : 352),
          child: SingleChildScrollView(
            padding: EdgeInsets.all(l.gap),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(child: Text('取消定时任务？', style: l.heading)),
                    IconButton(
                      tooltip: '关闭',
                      onPressed: () => Navigator.pop(ctx),
                      icon: LearningGlyph(Mark.close, size: l.tablet ? 19 : 15),
                    ),
                  ],
                ),
                SizedBox(height: l.tablet ? 20 : 12),
                Row(
                  children: [
                    ScheduleArt.clock(task.rule.beijingMinute),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Text(
                        task.title,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: l.type(l.rowTitle, bold: true),
                      ),
                    ),
                  ],
                ),
                SizedBox(height: l.tablet ? 14 : 11),
                Text(
                  task.registered ? '取消后将停止执行，并撤销此任务的授权。' : '取消后将停止执行。',
                  style: l.type(l.caption),
                ),
                SizedBox(height: l.gap),
                Wrap(
                  alignment: WrapAlignment.end,
                  spacing: 12,
                  runSpacing: 6,
                  children: [
                    ScheduleButton(
                      '返回',
                      () => Navigator.pop(ctx),
                      secondary: true,
                      plain: true,
                    ),
                    ScheduleButton(
                      '取消任务',
                      () => Navigator.pop(ctx, true),
                      danger: true,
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
  if (ok != true || !context.mounted) return;
  await _save(
    context,
    store,
    task.changed(
      enabled: false,
      cancelled: true,
      now: store.now,
      revokeAction: true,
      revokeReader: true,
      revokeMaterials: true,
    ),
  );
  if (close && context.mounted && store.byId(task.id)?.cancelled == true) {
    Navigator.pop(context);
  }
}

class _PlanPage extends StatelessWidget {
  const _PlanPage({
    required this.id,
    required this.store,
    required this.onOpen,
  });
  final String id;
  final ScheduledTasks store;
  final ValueChanged<ScheduledResult> onOpen;

  @override
  Widget build(BuildContext context) {
    final l = ScheduleLayout(context);
    return ListenableBuilder(
      listenable: store,
      builder: (ctx, _) {
        final task = store.byId(id);
        if (task == null || task.cancelled) {
          return const Scaffold(backgroundColor: Colors.white);
        }
        final short = task.title.split(RegExp(r'[。，！？\n]')).first.trim();
        final name = short.isEmpty ? task.title : short;
        return Scaffold(
          backgroundColor: Colors.white,
          appBar: scheduleHeader(
            ctx,
            '任务详情',
            actions: [
              TextButton(
                onPressed: () => editScheduledTask(ctx, store, existing: task),
                child: Text('编辑', style: l.type(l.rowTitle)),
              ),
              _TaskMenu(task: task, store: store, detail: true),
            ],
          ),
          body: _Body(
            child: ListView(
              children: [
                SizedBox(height: l.gap),
                Row(
                  children: [
                    ScheduleArt.clock(
                      task.rule.beijingMinute,
                      paused: !task.enabled,
                      large: true,
                    ),
                    SizedBox(width: l.tablet ? 21 : 13),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            name,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: l.type(l.title, bold: true),
                          ),
                          const SizedBox(height: 5),
                          Text(
                            task.rule.label,
                            style: l.type(l.body, color: scheduleSecondary),
                          ),
                        ],
                      ),
                    ),
                    Semantics(
                      label: '启用任务',
                      child: Switch.adaptive(
                        value: task.enabled,
                        activeTrackColor: scheduleBlue,
                        onChanged: (_) => _toggle(ctx, store, task),
                      ),
                    ),
                  ],
                ),
                if (task.instruction != name || name.characters.length > 14)
                  Padding(
                    padding: EdgeInsets.only(top: l.gap),
                    child: Text(
                      task.instruction,
                      style: l.type(l.tablet ? 19 : 15),
                    ),
                  ),
                SizedBox(height: l.gap),
                _DetailField('下次运行', _next(store, task)),
                if (task.generateImage) const _DetailField('生成内容', '一张图片'),
                if (task.skillName case final name?) _DetailField('技能', name),
                for (final m in task.materials)
                  _DetailField(
                    '使用资料',
                    m.name,
                    onTap: m.notebook == null
                        ? null
                        : () => Navigator.push(
                            ctx,
                            MaterialPageRoute<void>(
                              builder: (_) => NoteManagementPage(
                                initialNotebookId: m.notebook,
                              ),
                            ),
                          ),
                  ),
                if (task.reader case final reader?)
                  _DetailField('只读查询', reader.label),
                if (task.action case final action?)
                  _DetailField('对外操作', '${action.label}\n${action.details}'),
                _Section(
                  '历史结果',
                  trailing: IconButton(
                    tooltip: '搜索历史结果',
                    icon: LearningGlyph(Mark.search, size: l.tablet ? 23 : 20),
                    onPressed: () => Navigator.push(
                      ctx,
                      MaterialPageRoute<void>(
                        builder: (_) => PiPressTheme(
                          child: _ResultsPage(
                            store: store,
                            onOpen: onOpen,
                            taskId: id,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                _History(store: store, id: id, onOpen: onOpen),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _DetailField extends StatelessWidget {
  const _DetailField(this.name, this.content, {this.onTap});
  final String name, content;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) {
    final l = ScheduleLayout(context);
    return InkWell(
      onTap: onTap,
      child: Container(
        decoration: const BoxDecoration(
          border: Border(bottom: BorderSide(color: scheduleLine)),
        ),
        padding: EdgeInsets.symmetric(vertical: l.tablet ? 17 : 14),
        child: Row(
          children: [
            Text(name, style: l.strong),
            const SizedBox(width: 18),
            Expanded(
              flex: 2,
              child: Text(content, textAlign: TextAlign.end, style: l.normal),
            ),
            if (onTap != null) const LearningGlyph(Mark.right),
          ],
        ),
      ),
    );
  }
}

enum _ResultMode { recent, history, all }

class _ReportRow extends StatelessWidget {
  const _ReportRow({
    super.key,
    required this.result,
    required this.onTap,
    required this.now,
    required this.mode,
  });
  final ScheduledResult result;
  final VoidCallback onTap;
  final int now;
  final _ResultMode mode;
  @override
  Widget build(BuildContext context) {
    final l = ScheduleLayout(context);
    final r = result;
    final instant = beijingTime(r.due);
    final date = _when(r.due, now, onlyDate: true);
    final title = r.reportTitle;
    final subtitle = switch (mode) {
      _ResultMode.history => _when(r.due, now),
      _ResultMode.all => [
        if (title != r.title) r.title,
        date == '今天' || date == '昨天' ? _time(instant) : date,
      ].join(' · '),
      _ResultMode.recent => [
        date,
        if (r.excerpt.isNotEmpty) r.excerpt,
      ].join(' · '),
    };
    return InkWell(
      onTap: onTap,
      child: Container(
        constraints: BoxConstraints(minHeight: l.tablet ? 84 : 72),
        decoration: const BoxDecoration(
          border: Border(bottom: BorderSide(color: scheduleLine)),
        ),
        padding: EdgeInsets.symmetric(vertical: l.tablet ? 16 : 12),
        child: Row(
          children: [
            const ScheduleArt.report(),
            SizedBox(width: l.tablet ? 15 : 11),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: l.type(l.tablet ? 19 : 15, bold: true),
                  ),
                  const SizedBox(height: 5),
                  Text(
                    r.success ? subtitle : '执行失败 · $subtitle',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: l.secondary,
                  ),
                ],
              ),
            ),
            if (!r.read && mode != _ResultMode.recent) const SemanticsDot(),
            const SizedBox(width: 6),
            LearningGlyph(Mark.right, size: l.tablet ? 20 : 16),
          ],
        ),
      ),
    );
  }
}

class SemanticsDot extends StatelessWidget {
  const SemanticsDot({super.key});
  @override
  Widget build(BuildContext context) => Semantics(
    label: '有未读结果',
    child: Padding(
      padding: const EdgeInsets.all(6),
      child: DecoratedBox(
        decoration: const BoxDecoration(
          color: scheduleBlue,
          shape: BoxShape.circle,
        ),
        child: SizedBox.square(
          dimension: ScheduleLayout(context).tablet ? 11 : 7,
        ),
      ),
    ),
  );
}

enum _ResultFilter {
  all('全部'),
  unread('未读'),
  completed('已完成'),
  failed('执行失败');

  const _ResultFilter(this.label);
  final String label;
  bool matches(ScheduledResult r) => switch (this) {
    all => true,
    unread => !r.read,
    completed => r.success,
    failed => !r.success,
  };
}

class _ResultsPage extends StatefulWidget {
  const _ResultsPage({required this.store, required this.onOpen, this.taskId});
  final ScheduledTasks store;
  final String? taskId;
  final ValueChanged<ScheduledResult> onOpen;
  @override
  State<_ResultsPage> createState() => _ResultsPageState();
}

class _ResultsPageState extends State<_ResultsPage>
    with WidgetsBindingObserver, LoginInputFocus {
  final search = TextEditingController();
  final focus = FocusNode();
  Timer? debounce;
  String query = '';
  _ResultFilter filter = _ResultFilter.all;
  @override
  Iterable<(FocusNode, TextEditingController)> get loginFields => [
    (focus, search),
  ];
  @override
  void dispose() {
    debounce?.cancel();
    search.dispose();
    focus.dispose();
    super.dispose();
  }

  void _change() {
    debounce?.cancel();
    setState(() {});
    debounce = Timer(
      const Duration(milliseconds: 180),
      () => setState(() => query = search.text.trim()),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Colors.white,
    appBar: scheduleHeader(context, widget.taskId == null ? '全部结果' : '历史结果'),
    body: _Body(
      child: Column(
        children: [
          _SearchRow(
            search: search,
            focus: focus,
            hint: '搜索结果',
            changed: _change,
            filter: ScheduleMenu<_ResultFilter>(
              tooltip: '筛选结果',
              filter: true,
              active: filter != _ResultFilter.all,
              items: [
                for (final v in _ResultFilter.values)
                  scheduleItem(context, v, v.label, selected: v == filter),
              ],
              onSelected: (v) => setState(() => filter = v),
            ),
          ),
          Expanded(
            child: _History(
              store: widget.store,
              id: widget.taskId,
              onOpen: widget.onOpen,
              query: query,
              filter: filter,
              grouped: true,
            ),
          ),
        ],
      ),
    ),
  );
}

class _History extends StatefulWidget {
  const _History({
    required this.store,
    required this.onOpen,
    this.id,
    this.query = '',
    this.filter = _ResultFilter.all,
    this.grouped = false,
  });
  final ScheduledTasks store;
  final String? id;
  final String query;
  final _ResultFilter filter;
  final bool grouped;
  final ValueChanged<ScheduledResult> onOpen;
  @override
  State<_History> createState() => _HistoryState();
}

class _HistoryState extends State<_History> {
  late Future<List<ScheduledResult>> rows;
  Future<List<ScheduledResult>> _load() =>
      widget.store.history(widget.id, widget.query);
  void _reload() {
    final next = _load();
    setState(() {
      rows = next;
    });
  }

  @override
  void initState() {
    super.initState();
    widget.store.addListener(_reload);
    rows = _load();
  }

  @override
  void didUpdateWidget(_History oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.store != oldWidget.store) {
      oldWidget.store.removeListener(_reload);
      widget.store.addListener(_reload);
    }
    if (oldWidget.store != widget.store ||
        oldWidget.query != widget.query ||
        oldWidget.id != widget.id) {
      rows = _load();
    }
  }

  @override
  void dispose() {
    widget.store.removeListener(_reload);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<List<ScheduledResult>>(
    future: rows,
    builder: (ctx, state) {
      if (state.hasError) return _Notice('暂时无法读取报告', onTap: _reload);
      if (!state.hasData) return const SizedBox(height: 60);
      final results = state.data!.where(widget.filter.matches).toList();
      if (results.isEmpty) {
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 20),
          child: Text(
            widget.query.isNotEmpty || widget.filter != _ResultFilter.all
                ? '没有符合条件的结果'
                : '还没有执行结果',
            style: ScheduleLayout(ctx).secondary,
          ),
        );
      }
      final now = widget.store.now;
      String group(int i) =>
          switch (_when(results[i].due, now, onlyDate: true)) {
            '今天' => '今天',
            '昨天' => '昨天',
            _ => '更早',
          };
      return ListView.builder(
        primary: false,
        shrinkWrap: !widget.grouped,
        physics: widget.grouped ? null : const NeverScrollableScrollPhysics(),
        itemCount: results.length,
        itemBuilder: (_, i) {
          final r = results[i];
          final row = _ReportRow(
            result: r,
            mode: widget.grouped ? _ResultMode.all : _ResultMode.history,
            onTap: () => widget.onOpen(r),
            now: now,
          );
          if (!widget.grouped || (i > 0 && group(i) == group(i - 1))) {
            return row;
          }
          return Column(children: [_Section(group(i)), row]);
        },
      );
    },
  );
}

class _ReportPage extends StatefulWidget {
  const _ReportPage({
    required this.result,
    required this.store,
    required this.onFollow,
  });
  final ScheduledResult result;
  final ScheduledTasks store;
  final ValueChanged<ScheduleFollowUp> onFollow;
  @override
  State<_ReportPage> createState() => _ReportPageState();
}

class _ReportPageState extends State<_ReportPage>
    with WidgetsBindingObserver, LoginInputFocus {
  final input = TextEditingController();
  final focus = FocusNode();
  bool _saving = false, _asking = false;
  late ScheduledResult report = widget.result;
  String? _progress;

  Future<void> _action(String action, Rect origin) async {
    if (_saving) return;
    focus.unfocus();
    final r = report;
    setState(() => _saving = true);
    try {
      widget.store.checkActive();
      String? message;
      switch (action) {
        case '复制':
          await Clipboard.setData(ClipboardData(text: r.content));
          message = '已复制';
        case '分享':
          await SharePlus.instance.share(
            ShareParams(
              text: '${r.title}\n\n${r.content}',
              sharePositionOrigin: origin,
            ),
          );
        case '保存到笔记':
          if (await saveReportNote(context, widget.store, r)) {
            message = '已保存到笔记';
          }
        case '导出 PDF':
          setState(() => _progress = '正在生成 PDF…');
          if (await saveAgentResultCardPdf(
            title: r.title,
            rows: reportPdfRows(r),
          )) {
            message = 'PDF 已保存';
          }
        case '重新生成':
          final task = widget.store.byId(r.taskId);
          if (task == null) return;
          final ok = await showDialog<bool>(
            context: context,
            barrierColor: const Color(0x73000000),
            builder: (ctx) => PiPressTheme(
              child: ScheduleSurface(
                child: SchedulePanel(
                  title: '重新生成这期报告？',
                  close: () => Navigator.pop(ctx),
                  content: Text(
                    'π 会使用当前任务设置和最近同步的资料。生成成功后，本期报告和附件会被替换。原聊天和下次运行时间不变。',
                    style: ScheduleLayout(ctx).normal,
                  ),
                  actions: [
                    ScheduleButton(
                      '取消',
                      () => Navigator.pop(ctx),
                      secondary: true,
                    ),
                    ScheduleButton('重新生成', () => Navigator.pop(ctx, true)),
                  ],
                ),
              ),
            ),
          );
          if (!mounted || ok != true) return;
          setState(() => _progress = '正在重新生成…');
          final updated = await widget.store.regenerate(r, task.revision);
          if (mounted) setState(() => report = updated);
          message = '本期报告已更新';
      }
      if (mounted && message != null) AppToast.show(context, message);
    } catch (e) {
      if (mounted) {
        AppToast.show(
          context,
          e is ScheduleException ? e.message : '$action未完成，请重试',
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _saving = false;
          _progress = null;
        });
      }
    }
  }

  Future<void> _openNotebook(int id) async {
    try {
      widget.store.checkActive();
      final book = await DatabaseService().getNotebookById(id);
      if (!mounted) return;
      widget.store.checkActive();
      if (book == null || !book.isActive) {
        AppToast.show(context, '原笔记本已移除');
        return;
      }
      await Navigator.push(
        context,
        MaterialPageRoute<void>(
          builder: (_) => NoteManagementPage(initialNotebookId: id),
        ),
      );
    } catch (_) {
      if (mounted) AppToast.show(context, '暂时无法打开原笔记本');
    }
  }

  Future<void> _export([ScheduleAttachment? attachment]) async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      final r = report;
      final bytes = attachment == null
          ? utf8.encode(r.content)
          : await widget.store.attachmentBytes(r, attachment);
      if (!mounted) return;
      widget.store.checkActive();
      final path = await FilePicker.saveFile(
        dialogTitle: '保存到本机',
        fileName: attachment?.name ?? '定时报告-${r.due}.md',
        bytes: bytes,
      );
      if (path != null && mounted) AppToast.show(context, '已保存');
    } catch (_) {
      if (mounted) AppToast.show(context, '文件未保存，请稍后重试');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _preview(ScheduleAttachment file) async {
    try {
      final bytes = await widget.store.attachmentBytes(report, file);
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (ctx) => PiPressTheme(
          child: Dialog(
            backgroundColor: Colors.white,
            surfaceTintColor: Colors.transparent,
            clipBehavior: Clip.antiAlias,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: InteractiveViewer(
                    child: Image.memory(
                      bytes,
                      semanticLabel: file.name,
                      fit: BoxFit.contain,
                      cacheWidth: 1440,
                      errorBuilder: (_, _, _) => const Padding(
                        padding: EdgeInsets.all(24),
                        child: Text('图片暂时无法预览'),
                      ),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: ScheduleButton(
                    '关闭',
                    () => Navigator.pop(ctx),
                    secondary: true,
                    plain: true,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    } catch (_) {
      if (mounted) AppToast.show(context, '图片无法打开');
    }
  }

  @override
  Iterable<(FocusNode, TextEditingController)> get loginFields => [
    (focus, input),
  ];
  @override
  void dispose() {
    input.dispose();
    focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final r = report;
    final t = widget.store.byId(r.taskId);
    final l = ScheduleLayout(context);
    final contentStyle = l.type(l.tablet ? 19 : 15).copyWith(height: 1.6);
    return Scaffold(
      backgroundColor: Colors.white,
      appBar: scheduleHeader(
        context,
        '报告详情',
        actions: [
          IconButton(
            tooltip: '复制报告',
            onPressed: _saving ? null : () => _action('复制', Rect.zero),
            icon: Icon(
              Icons.copy_outlined,
              color: scheduleInk,
              size: l.tablet ? 24 : 20,
            ),
          ),
          Builder(
            builder: (button) => ScheduleMenu<String>(
              tooltip: '报告操作',
              enabled: !_saving,
              onSelected: (v) {
                if (v == '保存为 Markdown') {
                  _export();
                  return;
                }
                final box = button.findRenderObject()! as RenderBox;
                _action(v, box.localToGlobal(Offset.zero) & box.size);
              },
              items: [
                for (final (name, icon) in [
                  ('复制', Icons.copy_outlined),
                  if (r.success) ...[
                    ('分享', Icons.ios_share_outlined),
                    ('保存到笔记', Icons.note_add_outlined),
                    ('导出 PDF', Icons.picture_as_pdf_outlined),
                    ('保存为 Markdown', Icons.file_download_outlined),
                  ],
                  if (widget.store.canRegenerate(r)) ('重新生成', Icons.refresh),
                ])
                  scheduleItem(
                    context,
                    name,
                    name,
                    icon: Icon(
                      icon,
                      size: l.tablet ? 21 : 19,
                      color: scheduleInk,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 980),
            child: Column(
              children: [
                Expanded(
                  child: ListView(
                    padding: EdgeInsets.all(l.gutter),
                    children: [
                      Text(
                        r.reportTitle,
                        style: l.type(l.tablet ? 32 : 24, bold: true),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        [
                          if (r.reportTitle != r.title) r.title,
                          _when(r.due, widget.store.now),
                          if (!r.success) '执行失败',
                        ].join(' · '),
                        style: l.type(l.body, color: scheduleSecondary),
                      ),
                      if (r.synced case final ts?)
                        Text('资料已同步至 ${stampText(ts)}', style: l.secondary),
                      Divider(height: l.tablet ? 58 : 36, color: scheduleLine),
                      MarkdownBody(
                        data: r.reportBody,
                        styleSheet:
                            MarkdownStyleSheet.fromTheme(
                              Theme.of(context),
                            ).copyWith(
                              p: contentStyle,
                              listBullet: contentStyle,
                              h1: l.type(l.title, bold: true),
                              h2: l.heading,
                              h3: l.type(l.rowTitle, bold: true),
                              blockSpacing: l.tablet ? 17 : 14,
                            ),
                        selectable: true,
                        sizedImageBuilder: (_) => const Text('外部图片未加载'),
                      ),
                      if (r.notebooks.isNotEmpty) ...[
                        const Divider(height: 36, color: scheduleLine),
                        Text('本期笔记本', style: l.heading),
                        for (final book in r.notebooks.entries)
                          ListTile(
                            contentPadding: EdgeInsets.zero,
                            leading: const Icon(Icons.menu_book_outlined),
                            title: Text(
                              book.value,
                              style: l.normal,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            trailing: const Icon(
                              Icons.chevron_right,
                              size: 18,
                              color: scheduleSecondary,
                            ),
                            onTap: () => _openNotebook(book.key),
                          ),
                      ],
                      if (r.attachments.isNotEmpty) ...[
                        const Divider(height: 36, color: scheduleLine),
                        Text('本期附件', style: l.heading),
                        for (final f in r.attachments)
                          ListTile(
                            contentPadding: EdgeInsets.zero,
                            leading: Icon(
                              f.image
                                  ? Icons.image_outlined
                                  : Icons.description_outlined,
                            ),
                            title: Text(
                              f.name,
                              style: l.normal,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            subtitle: Text(
                              '${(f.size / 1024).ceil()} KB${f.image ? ' · 轻触预览' : ''}',
                              style: l.secondary,
                            ),
                            onTap: f.image
                                ? () => _preview(f)
                                : _saving
                                ? null
                                : () => _export(f),
                            trailing: IconButton(
                              tooltip: '保存附件',
                              icon: const Icon(Icons.file_download_outlined),
                              onPressed: _saving ? null : () => _export(f),
                            ),
                          ),
                      ],
                      if (!r.success && t != null && !t.cancelled)
                        Align(
                          alignment: Alignment.centerLeft,
                          child: TextButton(
                            onPressed: () => editScheduledTask(
                              context,
                              widget.store,
                              existing: t,
                            ),
                            child: Text(
                              r.content.contains('授权') ? '重新授权' : '检查设置和授权',
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                if (_progress case final progress?)
                  Padding(
                    padding: const EdgeInsets.all(18),
                    child: Text(progress, style: l.secondary),
                  )
                else if (r.success && !_asking)
                  Padding(
                    padding: EdgeInsets.fromLTRB(l.gutter, 10, l.gutter, 16),
                    child: SizedBox(
                      width: double.infinity,
                      height: l.tablet ? 50 : 48,
                      child: FilledButton(
                        style: PiPressTheme.buttonStyle(
                          FilledButton.styleFrom(
                            backgroundColor: Colors.black,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                          0,
                        ),
                        onPressed: _saving
                            ? null
                            : () {
                                setState(() => _asking = true);
                                focus.requestFocus();
                              },
                        child: Text(
                          '继续与 π 对话',
                          style: TextStyle(
                            fontSize: l.body,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                  )
                else if (r.success)
                  Padding(
                    padding: EdgeInsets.fromLTRB(l.gutter, 10, l.gutter, 16),
                    child: TextField(
                      controller: input,
                      style: l.normal,
                      cursorColor: scheduleBlue,
                      focusNode: focus,
                      minLines: 1,
                      maxLines: 5,
                      onChanged: (_) => setState(() {}),
                      onTapOutside: (_) => focus.unfocus(),
                      decoration: InputDecoration(
                        hintText: '追问这期结果',
                        helperMaxLines: 2,
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(22),
                          borderSide: const BorderSide(color: scheduleBlue),
                        ),
                        prefixIcon: IconButton(
                          tooltip: '收起追问',
                          onPressed: () {
                            focus.unfocus();
                            setState(() => _asking = false);
                          },
                          icon: const Icon(Icons.expand_more),
                        ),
                        helperText: '发送时，π 会参考这期报告的相关摘录。',
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(22),
                        ),
                        suffixIcon: IconButton(
                          tooltip: '发送追问',
                          onPressed: _saving || input.text.trim().isEmpty
                              ? null
                              : () => widget.onFollow(
                                  ScheduleFollowUp(r, input.text.trim()),
                                ),
                          icon: const Icon(Icons.arrow_upward),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
