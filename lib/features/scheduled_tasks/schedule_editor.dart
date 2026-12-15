import 'dart:convert';
import 'package:flutter/material.dart';
import '../../widgets/learning_glyph.dart';
import 'schedule_controls.dart';
import 'schedule_materials.dart';
import 'schedule_panel.dart';
import '../../services/home_chat_model_preferences.dart';
import '../../widgets/login_input_focus.dart';
import '../../widgets/pi_press_theme.dart';
import 'scheduled_task.dart';
import 'scheduled_tasks.dart';

/// A local shortcut for explicit scheduling statements. No classification
/// request is added to ordinary chat. Unclear wording stays in the composer.
class ScheduleDraft {
  const ScheduleDraft(this.text, this.rule);
  final String text;
  final ScheduleRule rule;

  static ScheduleDraft? parse(String input, DateTime instant) {
    final now = beijingTime(instant.millisecondsSinceEpoch);
    final raw = input.trim();
    final explicit = RegExp(
      r'^(?:请|帮我|请帮我)?(?:新建|创建|设置|安排|添加)(?:一个|个)?定时任务[，、：:\s]*',
    );
    final request = raw.replaceFirst(explicit, '');
    final prefix = RegExp(
      r'^(?:请|帮我|请帮我)?(?:在)?(每天|每日|每个工作日|工作日|每(?:周|星期)[一二三四五六日天]|今天|明天)(?:的)?\s*(凌晨|早上|上午|中午|下午|晚上)?\s*([零〇一二两三四五六七八九十\d]{1,3})[点时:：](半|[零〇一二两三四五六七八九十\d]{1,3}分?)?[，、,\s]*',
    );
    final match = prefix.firstMatch(request);
    if (match == null && !explicit.hasMatch(raw)) return null;
    final text = match == null ? request : request.substring(match.end).trim();
    if (!explicit.hasMatch(raw) &&
        (text.isEmpty ||
            !RegExp(
              r'^(?:请|帮|给我|为我|提醒|整理|总结|生成|发送|汇总|检查|复习|推送|写一|列出|告诉我)',
            ).hasMatch(text))) {
      return null;
    }
    int? parseNumber(String? value) {
      if (value == null) return null;
      final s = value
          .replaceAll('分', '')
          .replaceAll('两', '二')
          .replaceAll('〇', '零');
      final n = int.tryParse(s);
      if (n != null) return n;
      if (s == '半') return 30;
      const digits = '零一二三四五六七八九';
      if (s.length == 1 && digits.contains(s)) return digits.indexOf(s);
      final parts = s.split('十');
      if (parts.length == 2 &&
          parts.every((p) => p.length <= 1 && digits.contains(p))) {
        return (parts.first.isEmpty ? 1 : digits.indexOf(parts.first)) * 10 +
            (parts.last.isEmpty ? 0 : digits.indexOf(parts.last));
      }
      return null;
    }

    var hour = match == null ? 9 : parseNumber(match[3]);
    final minute = match?[4] == null ? 0 : parseNumber(match?[4]);
    if (hour == null || minute == null || hour > 23 || minute > 59) return null;
    if (const {'下午', '晚上', '中午'}.contains(match?[2]) && hour < 12) hour += 12;
    if (match?[2] == '凌晨' && hour == 12) hour = 0;
    final period = match?[1] ?? '每天';
    final weekday =
        '一二三四五六日'.indexOf(
          period.replaceAll('天', '日').substring(period.length - 1),
        ) +
        1;
    final daily = period == '每天' || period == '每日';
    return ScheduleDraft(
      text,
      ScheduleRule(
        repeat: daily
            ? ScheduleRepeat.daily
            : period.endsWith('工作日')
            ? ScheduleRepeat.weekdays
            : period.startsWith('每')
            ? ScheduleRepeat.weekly
            : ScheduleRepeat.once,
        minute: hour * 60 + minute,
        zone: beijingOffset,
        weekday: weekday == 0 ? now.weekday : weekday,
        day: dayText(period == '明天' ? now.add(const Duration(days: 1)) : now),
      ),
    );
  }
}

Future<bool> editScheduledTask(
  BuildContext context,
  ScheduledTasks store, {
  ScheduledTask? existing,
  ScheduleDraft? draft,
  bool activate = false,
}) async {
  FocusManager.instance.primaryFocus?.unfocus();
  return await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        barrierColor: const Color(0x73000000),
        builder: (_) => PiPressTheme(
          child: _Editor(
            store: store,
            existing: existing,
            draft: draft,
            activate: activate,
          ),
        ),
      ) ??
      false;
}

enum _Step {
  main,
  materials,
  advanced,
  skills,
  readers,
  actions,
  parameters,
  confirm,
}

enum _Inline { time, date }

class _Editor extends StatefulWidget {
  const _Editor({
    required this.store,
    this.existing,
    this.draft,
    required this.activate,
  });
  final bool activate;
  final ScheduledTasks store;
  final ScheduledTask? existing;
  final ScheduleDraft? draft;
  @override
  State<_Editor> createState() => _EditorState();
}

class _EditorState extends State<_Editor>
    with WidgetsBindingObserver, LoginInputFocus {
  final _focus = FocusNode();
  late final _instruction = TextEditingController(
    text: widget.existing?.instruction ?? widget.draft?.text ?? '',
  );
  late final _initial = widget.existing?.rule ?? widget.draft?.rule;
  late ScheduleRepeat _repeat = _initial?.repeat ?? ScheduleRepeat.daily;
  late int _minute = _initial?.beijingMinute ?? 540;
  late final _today = beijingTime(widget.store.now);
  late int _weekday = _initial?.beijingWeekday ?? _today.weekday;
  late String _day = _initial?.beijingDay ?? dayText(_today);
  late final _materials = [...?widget.existing?.materials];
  late bool _image = widget.existing?.generateImage ?? false;
  late String _reasoning =
      widget.existing?.reasoning ??
      HomeChatModelPreferences
          .instance
          .defaultSelection
          .value
          .reasoningLevel
          .name;
  late ScheduleAction? _action = widget.existing?.action;
  late ScheduleAction? _reader = widget.existing?.reader;
  late String? _skill = widget.existing?.skillId,
      _skillName = widget.existing?.skillName;
  bool _saving = false;
  _Step _step = _Step.main;
  _Inline? _expanded;
  Map? _option;
  Map<String, String> _argumentLabels = {};
  String? _error;
  @override
  Iterable<(FocusNode, TextEditingController)> get loginFields => [
    (_focus, _instruction),
  ];

  @override
  void dispose() {
    _focus.dispose();
    _instruction.dispose();
    super.dispose();
  }

  ScheduleRule get rule {
    final previous = _initial;
    if (previous != null &&
        previous.repeat == _repeat &&
        previous.beijingMinute == _minute &&
        previous.beijingWeekday == _weekday &&
        previous.beijingDay == _day) {
      return previous;
    }
    return ScheduleRule(
      repeat: _repeat,
      minute: _minute,
      zone: beijingOffset,
      weekday: _weekday,
      day: _day,
    );
  }

  void _go(_Step step) {
    if (_saving) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _step = step;
      _expanded = null;
      _error = null;
    });
  }

  void _back() {
    if (_saving) return;
    if (_step == _Step.main && _expanded != null) {
      setState(() => _expanded = null);
      return;
    }
    _go(switch (_step) {
      _Step.parameters => _Step.actions,
      _Step.skills || _Step.readers || _Step.actions => _Step.advanced,
      _ => _Step.main,
    });
  }

  void _close() {
    if (!_saving) Navigator.pop(context, false);
  }

  bool get _enabled => widget.activate || (widget.existing?.enabled ?? true);

  Future<void> _save({bool confirmed = false}) async {
    if (_saving || _instruction.text.trim().isEmpty) return;
    _focus.unfocus();
    final now = widget.store.now;
    if (rule.next(now) == 0) {
      setState(() => _error = '请选择未来的时间');
      return;
    }
    if (_image && _instruction.text.trim().length > 12000) {
      setState(() => _error = '请将图片描述缩短至 12000 字以内');
      return;
    }
    if (_action != null &&
        !_action!.arguments.containsValue('{{报告}}') &&
        (_materials.isNotEmpty || _reader != null || _skill != null)) {
      setState(() => _error = '这项操作使用固定内容。请移除资料、查询和技能，或为操作选择「使用本期报告」。');
      return;
    }
    if (_action != null && _enabled && !confirmed) {
      _go(_Step.confirm);
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    final old = widget.existing;
    try {
      await widget.store.save(
        ScheduledTask(
          id: old?.id ?? ScheduledTask.newId(),
          instruction: _instruction.text.trim(),
          revision: (old?.revision ?? 0) + 1,
          enabled: _enabled,
          updated: now,
          rule: rule,
          materials: _materials,
          reasoning: _reasoning,
          generateImage: _image,
          action: _action,
          reader: _reader,
          skillId: _skill,
          skillName: _skillName,
        ),
      );
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = e is ScheduleException ? e.message : '未能保存任务，请重试';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = ScheduleLayout(context);
    return PopScope<bool>(
      canPop: !_saving && _step == _Step.main && _expanded == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back();
      },
      child: AbsorbPointer(
        absorbing: _saving,
        child: ScheduleSurface(
          child: KeyedSubtree(
            key: ValueKey(_step),
            child: switch (_step) {
              _Step.main => _main(l),
              _Step.materials => ScheduleMaterials(
                selected: _materials,
                back: _back,
                close: _back,
                checkActive: widget.store.checkActive,
                commit: (selection) {
                  _materials
                    ..clear()
                    ..addAll(selection);
                  _back();
                },
              ),
              _Step.advanced => _advanced(l),
              _Step.skills || _Step.readers || _Step.actions => _ToolList(
                kind: _step,
                store: widget.store,
                back: _back,
                pick: _selectTool,
              ),
              _Step.parameters => _ActionForm(
                option: _option!,
                back: _back,
                apply: (action, labels) {
                  _action = action;
                  _argumentLabels = labels;
                  _go(_Step.advanced);
                },
              ),
              _Step.confirm => _confirm(l),
            },
          ),
        ),
      ),
    );
  }

  void _selectTool(Map option) {
    switch (_step) {
      case _Step.skills:
        _skill = option['id'];
        _skillName = option['name'];
      case _Step.readers:
        _reader = ScheduleAction.fromMap(option);
      case _Step.actions:
        _option = option;
        _go(_Step.parameters);
        return;
      default:
        return;
    }
    _go(_Step.advanced);
  }

  Widget _main(ScheduleLayout l) {
    final verb = widget.existing == null ? '创建' : '保存';
    final timeOpen = _expanded == _Inline.time;
    final dateOpen = _expanded == _Inline.date;
    final needsConsent = _enabled && (_reader != null || _materials.isNotEmpty);
    final today = beijingTime(widget.store.now);
    final minDate = DateTime(today.year, today.month, today.day);
    final initialDate = DateTime.parse(_day);
    final lastDate = DateTime(today.year + 30, 12, 31);
    final content = [
      ScheduleField(
        '生成内容',
        _image ? '一张图片' : '文字报告',
        tap: (anchor) async {
          final image = await scheduleDropdown(
            anchor,
            {false: '文字报告', true: '一张图片'},
            _image,
            icon: (v) => v
                ? LearningGlyph(Mark.image, size: l.body + 4)
                : Icon(
                    Icons.description_outlined,
                    size: l.body + 5,
                    color: scheduleInk,
                  ),
          );
          if (!mounted || image == null) return;
          if (image &&
              (_materials.isNotEmpty ||
                  _reader != null ||
                  _action != null ||
                  _skill != null)) {
            setState(() => _error = '定时生图只使用你的描述，请先移除资料、技能和其他操作');
            return;
          }
          setState(() {
            _image = image;
            _error = null;
          });
        },
      ),
      if (!_image)
        ScheduleField(
          '使用资料',
          _materials.isEmpty ? '选择' : _materials.map((m) => m.name).join('、'),
          tap: (_) => _go(_Step.materials),
        ),
    ];
    final outline = OutlineInputBorder(
      borderRadius: BorderRadius.circular(16),
      borderSide: const BorderSide(color: Colors.white, width: 1.6),
    );
    return SchedulePanel(
      title: widget.existing == null ? '新建定时任务' : '编辑定时任务',
      close: _saving ? null : _close,
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            controller: _instruction,
            focusNode: _focus,
            style: l.normal,
            minLines: 3,
            maxLines: 6,
            onChanged: (_) => setState(() => _error = null),
            onTapOutside: (_) => _focus.unfocus(),
            onTap: () {
              if (_expanded != null) setState(() => _expanded = null);
            },
            decoration: InputDecoration(
              hintText: '想让 π 定时做什么？',
              hintStyle: l.type(l.body, color: scheduleSecondary),
              enabledBorder: outline,
              border: outline,
              focusedBorder: outline.copyWith(
                borderSide: const BorderSide(
                  color: Color(0xff97b9e9),
                  width: 1.6,
                ),
              ),
              filled: true,
              fillColor: const Color(0x59ffffff),
              contentPadding: EdgeInsets.symmetric(
                horizontal: l.tablet ? 16 : 12,
                vertical: l.tablet ? 14 : 11,
              ),
            ),
          ),
          SizedBox(height: l.gap),
          ScheduleGroup([
            ScheduleField(
              '重复',
              rule.repeatLabel,
              tap: (anchor) async {
                final v = await scheduleDropdown(anchor, {
                  for (final r in ScheduleRepeat.values) r: r.title,
                }, _repeat);
                if (v != null && mounted) {
                  setState(() {
                    _repeat = v;
                    _expanded = null;
                    _error = null;
                  });
                }
              },
            ),
            if (_repeat == ScheduleRepeat.weekly)
              ScheduleField(
                '星期',
                weekdayNames[_weekday - 1],
                tap: (anchor) async {
                  final v = await scheduleDropdown(anchor, {
                    for (var i = 1; i <= 7; i++) i: weekdayNames[i - 1],
                  }, _weekday);
                  if (v != null && mounted) setState(() => _weekday = v);
                },
              ),
            if (_repeat == ScheduleRepeat.once)
              Column(
                children: [
                  ScheduleField(
                    '日期',
                    _day,
                    expanded: dateOpen,
                    tap: (_) => setState(
                      () => _expanded = dateOpen ? null : _Inline.date,
                    ),
                  ),
                  if (dateOpen)
                    CalendarDatePicker(
                      initialDate: initialDate.isBefore(minDate)
                          ? minDate
                          : initialDate.isAfter(lastDate)
                          ? lastDate
                          : initialDate,
                      firstDate: minDate,
                      lastDate: lastDate,
                      onDateChanged: (d) => setState(() {
                        _day = dayText(d);
                        _expanded = null;
                        _error = null;
                      }),
                    ),
                ],
              ),
            Column(
              children: [
                ScheduleField(
                  '时间',
                  clockText(_minute),
                  expanded: timeOpen,
                  tap: (_) => setState(
                    () => _expanded = timeOpen ? null : _Inline.time,
                  ),
                ),
                if (timeOpen)
                  ScheduleTimeWheel(
                    minute: _minute,
                    onChanged: (v) => setState(() {
                      _minute = v;
                      _error = null;
                    }),
                  ),
              ],
            ),
            if (_expanded == null) ...content,
          ]),
          if (_expanded != null) ...[
            SizedBox(height: l.gap * .7),
            ScheduleGroup(content),
          ],
          if (!_image) ...[
            SizedBox(height: l.gap),
            ScheduleGroup([
              ScheduleField(
                '高级设置',
                '',
                forward: true,
                tap: (_) => _go(_Step.advanced),
              ),
            ]),
          ],
          if (_reader case final reader?)
            _notice(l, '每次运行允许 π 向「${reader.label}」发送查询所需的参数。'),
          if (_action != null) _notice(l, '对外操作  ${_action!.label}'),
          if (_error != null) _notice(l, _error!, error: true),
        ],
      ),
      actions: [
        ScheduleButton('取消', _saving ? null : _close, secondary: true),
        ScheduleButton(
          _saving
              ? '正在保存'
              : _action != null && _enabled
              ? '确认授权'
              : needsConsent
              ? '授权并$verb'
              : verb,
          _saving || _instruction.text.trim().isEmpty ? null : () => _save(),
        ),
      ],
    );
  }

  Widget _advanced(ScheduleLayout l) {
    final levels = {
      for (final v in HomeChatReasoningLevel.values) v.name: v.label,
    };
    return SchedulePanel(
      title: '高级设置',
      back: _back,
      close: _back,
      compact: true,
      content: Column(
        children: [
          ScheduleGroup([
            ScheduleField(
              '思考强度',
              levels[_reasoning] ?? '默认',
              tap: (anchor) async {
                final v = await scheduleDropdown(anchor, levels, _reasoning);
                if (v != null && mounted) setState(() => _reasoning = v);
              },
            ),
          ]),
          SizedBox(height: l.gap),
          ScheduleGroup([
            ScheduleField(
              '技能',
              _skillName ?? '选择',
              forward: true,
              tap: (_) => _go(_Step.skills),
              remove: _skill == null
                  ? null
                  : () => setState(() {
                      _skill = null;
                      _skillName = null;
                    }),
            ),
            ScheduleField(
              '只读查询',
              _reader?.label ?? '不查询',
              forward: true,
              tap: (_) => _go(_Step.readers),
              remove: _reader == null
                  ? null
                  : () => setState(() => _reader = null),
            ),
            ScheduleField(
              '对外操作',
              _action?.label ?? '不执行',
              forward: true,
              tap: (_) => _go(_Step.actions),
              remove: _action == null
                  ? null
                  : () => setState(() => _action = null),
            ),
          ]),
        ],
      ),
      actions: [ScheduleButton('完成', _back)],
    );
  }

  Widget _confirm(ScheduleLayout l) {
    final a = _action!;
    final send =
        a.arguments.containsValue('{{报告}}') &&
        RegExp('发送|send', caseSensitive: false).hasMatch(a.label);
    return SchedulePanel(
      title: '对外操作',
      back: _back,
      close: _back,
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(send ? '允许 π 自动发送报告？' : '允许 π 自动执行此操作？', style: l.heading),
          SizedBox(height: l.gap),
          ScheduleGroup([
            ScheduleField('操作', a.label),
            for (final e in a.arguments.entries)
              ScheduleField(
                _argumentLabels[e.key] ?? e.key,
                e.value == '{{报告}}' ? '本期报告' : e.value.toString(),
              ),
            ScheduleField('执行时间', rule.label),
          ]),
          _notice(l, '授权后，每次执行前不再询问。可随时撤销。'),
          if (_error != null) _notice(l, _error!, error: true),
        ],
      ),
      actions: [
        ScheduleButton('取消', _back, secondary: true),
        ScheduleButton(
          _saving
              ? '正在保存'
              : send
              ? '允许自动发送'
              : '允许自动执行',
          _saving ? null : () => _save(confirmed: true),
        ),
      ],
    );
  }
}

Widget _notice(ScheduleLayout l, String message, {bool error = false}) =>
    Padding(
      padding: EdgeInsets.only(top: l.gap * .65),
      child: Text(
        message,
        style: error ? l.type(l.caption, color: scheduleRed) : l.secondary,
      ),
    );

class _ToolList extends StatefulWidget {
  const _ToolList({
    required this.kind,
    required this.store,
    required this.back,
    required this.pick,
  });
  final _Step kind;
  final ScheduledTasks store;
  final VoidCallback back;
  final ValueChanged<Map> pick;
  @override
  State<_ToolList> createState() => _ToolListState();
}

class _ToolListState extends State<_ToolList> {
  late Future<List<Map>> _options = _load();
  Future<List<Map>> _load() async {
    widget.store.checkActive();
    final key = widget.kind.name;
    final options = await widget.store.request('options', {});
    if (!mounted) return [];
    widget.store.checkActive();
    return (options[key] as List).whereType<Map>().toList();
  }

  @override
  Widget build(BuildContext context) {
    final l = ScheduleLayout(context);
    final (title, empty) = switch (widget.kind) {
      _Step.actions => ('选择操作', '没有支持提前授权的操作，请先连接可用的插件。'),
      _Step.readers => ('选择只读查询', '请先连接支持只读查询的插件。'),
      _ => ('选择技能', '没有启用可供定时任务使用的技能'),
    };
    return SchedulePanel(
      title: title,
      back: widget.back,
      close: widget.back,
      content: FutureBuilder<List<Map>>(
        future: _options,
        builder: (_, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const SizedBox(height: 90);
          }
          if (snapshot.hasError) {
            final cause = snapshot.error;
            return Column(
              children: [
                Text(
                  cause is ScheduleException ? cause.message : '工具列表读取失败，请重试',
                  style: l.normal,
                ),
                TextButton(
                  onPressed: () {
                    final next = _load();
                    setState(() {
                      _options = next;
                    });
                  },
                  child: Text('重试', style: l.strong),
                ),
              ],
            );
          }
          final items = snapshot.requireData;
          if (items.isEmpty) return Text(empty, style: l.normal);
          return ScheduleGroup([
            for (final item in items)
              InkWell(
                onTap: () => widget.pick(item),
                child: Padding(
                  padding: EdgeInsets.all(l.gap * .8),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          item['label'] ?? item['name'],
                          style: l.normal,
                        ),
                      ),
                      const SizedBox(width: 8),
                      const LearningGlyph(Mark.right),
                    ],
                  ),
                ),
              ),
          ]);
        },
      ),
      actions: [ScheduleButton('取消', widget.back, secondary: true)],
    );
  }
}

class _ActionForm extends StatefulWidget {
  const _ActionForm({
    required this.option,
    required this.back,
    required this.apply,
  });
  final Map option;
  final VoidCallback back;
  final void Function(ScheduleAction, Map<String, String>) apply;
  @override
  State<_ActionForm> createState() => _ActionFormState();
}

class _ActionFormState extends State<_ActionForm>
    with WidgetsBindingObserver, LoginInputFocus {
  late final props = Map<String, Map>.from(
    widget.option['schema']['properties'],
  );
  late final fields = {
    for (final key in props.keys) key: (FocusNode(), TextEditingController()),
  };
  String? error;
  @override
  Iterable<(FocusNode, TextEditingController)> get loginFields => fields.values;
  @override
  void dispose() {
    for (final (f, c) in fields.values) {
      f.dispose();
      c.dispose();
    }
    super.dispose();
  }

  String _label(String key) => props[key]?['title'] ?? key;

  void confirm() {
    final args = <String, dynamic>{};
    for (final e in fields.entries) {
      final s = e.value.$2.text.trim();
      if (s.isEmpty) {
        if ((widget.option['schema']['required'] as List? ?? []).contains(
          e.key,
        )) {
          setState(() => error = '请填写${_label(e.key)}');
          return;
        }
        continue;
      }
      try {
        args[e.key] = props[e.key]?['type'] == 'string' ? s : jsonDecode(s);
      } on FormatException {
        setState(() => error = '请检查${_label(e.key)}的格式');
        return;
      }
    }

    widget.apply(
      ScheduleAction.fromMap({...widget.option, 'arguments': args}),
      {for (final key in args.keys) key: _label(key)},
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = ScheduleLayout(context);
    return SchedulePanel(
      title: '对外操作',
      back: widget.back,
      close: widget.back,
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(widget.option['label'], style: l.strong),
          for (final e in fields.entries) ...[
            SizedBox(height: l.gap),
            TextField(
              focusNode: e.value.$1,
              controller: e.value.$2,
              onTapOutside: (_) => e.value.$1.unfocus(),
              style: l.normal,
              decoration: InputDecoration(
                labelText: _label(e.key),
                helperText: props[e.key]?['description'],
                helperMaxLines: 3,
                filled: true,
                fillColor: const Color(0x89ffffff),
                enabledBorder: OutlineInputBorder(
                  borderSide: const BorderSide(color: Colors.white),
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
            if ((widget.option['generated'] as List? ?? const []).contains(
              e.key,
            ))
              TextButton(
                onPressed: () => e.value.$2.text = '{{报告}}',
                child: Text('使用本期报告', style: l.strong),
              ),
          ],
          if (error != null) _notice(l, error!, error: true),
        ],
      ),
      actions: [
        ScheduleButton('取消', widget.back, secondary: true),
        ScheduleButton('确认范围', confirm),
      ],
    );
  }
}
