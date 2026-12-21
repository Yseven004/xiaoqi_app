part of 'app_action_service.dart';

extension _ScheduleActions on _Operation {
  Future<_Prepared> plans() async {
    final store = service.schedules ?? _missing('此账号暂不能使用定时任务。');
    switch (action) {
      case AppAction.listPlans:
        return list(
          store.tasks
              .where((t) => !t.cancelled)
              .map(
                (t) => <String, dynamic>{
                  'key': t.id,
                  'title': t.title,
                  'enabled': t.enabled,
                  'beijingTime': t.rule.label,
                  'requiresPersonalSetup': _hasGrants(t),
                },
              ),
        );
      case AppAction.reports:
        return list(
          (await store.history(args['key'])).map(
            (r) => <String, dynamic>{
              'key': r.taskId,
              'due': r.due,
              'title': r.reportTitle,
              'success': r.success,
            },
          ),
        );
      case AppAction.readReport:
      case AppAction.deleteReport:
        final report =
            (await store.history(key)).where((r) => r.due == args['due']).firstOrNull ??
            _missing();
        ensureActive();
        // The history entry is a partial preview. The transactional delete
        // must receive exactly the version the user reviewed.
        final full = await store.read(report, markSeen: false);
        if (action == AppAction.deleteReport) {
          return change(
            '删除「${full.reportTitle}」这期报告和其中的 ${full.attachments.length} 份附件，无法撤销。',
            () => store.deleteResult(full),
            revision: [
              full.due,
              full.success,
              full.synced,
              sha256.convert(utf8.encode(full.content)).toString(),
              for (final file in full.attachments) file.hash,
            ],
          );
        }
        return pageText(full.reportBody);
      case AppAction.createPlan:
      case AppAction.editPlan:
      case AppAction.enablePlan:
      case AppAction.cancelPlan:
        final old = action == AppAction.createPlan ? null : store.byId(key) ?? _missing();
        if (old?.cancelled == true) _missing('此任务已经取消。');
        final now = store.now;
        if (action == AppAction.cancelPlan) {
          return change(
            '取消「${old!.title}」并撤销资料和外部操作授权，保留往期报告。',
            () => store.save(
              old.changed(
                enabled: false,
                cancelled: true,
                now: store.now,
                revokeAction: true,
                revokeReader: true,
                revokeMaterials: true,
              ),
            ),
            revision: old.revision,
          );
        }
        if (action == AppAction.enablePlan && !enabled) {
          return change(
            '暂停「${old!.title}」',
            () => store.save(old.changed(enabled: false, now: store.now)),
            revision: old.revision,
          );
        }
        if (old != null && _hasGrants(old)) _missing('该计划含有资料、技能或外部操作，请在定时任务页面本人核对授权。');
        if (action == AppAction.enablePlan) {
          if (old!.rule.next(now) == 0) _invalid();
          return change(
            '从北京时间 ${old.rule.label} 起再次自动执行「${old.title}」。',
            () => store.save(old.changed(enabled: true, now: store.now)),
            revision: old.revision,
            confirm: true,
          );
        }
        if (old != null && args.length == 1) _invalid();
        final rule = _scheduleRule(old?.rule, now);
        if (rule.next(now) == 0) _invalid();
        final instruction = (args['instruction'] as String? ?? old?.instruction ?? _invalid())
            .trim();
        final settings = HomeChatModelPreferences.instance;
        await settings.load();
        final reasoning =
            old?.reasoning ?? settings.defaultSelection.value.reasoningLevel.name;
        return _Prepared.write(
          '北京时间 ${rule.label}\n$instruction\n${old?.enabled == false ? '当前已暂停，保存后仍暂停。' : '将在约定时间自动执行并使用模型额度。'}',
          () async {
            final next = ScheduledTask(
              id: old?.id ?? ScheduledTask.newId(),
              instruction: instruction,
              rule: rule,
              revision: (old?.revision ?? 0) + 1,
              updated: store.now,
              enabled: old?.enabled ?? true,
              reasoning: reasoning,
            );
            await store.save(next);
            return {'key': next.id, 'time': rule.label, 'enabled': next.enabled};
          },
          revision: [old?.revision, reasoning],
        );
      default:
        _invalid();
    }
  }

  bool _hasGrants(ScheduledTask task) =>
      task.materials.isNotEmpty ||
      task.reader != null ||
      task.action != null ||
      task.skillId != null ||
      task.generateImage;

  ScheduleRule _scheduleRule(ScheduleRule? previous, int now) {
    if (previous != null &&
        !args.keys.any(const {'time', 'repeat', 'date', 'weekday'}.contains)) {
      return previous;
    }
    final raw = args['repeat'] ?? previous?.repeat.name;
    final repeat = ScheduleRepeat.values.where((r) => r.name == raw).firstOrNull ?? _invalid();
    final time = args['time'] as String?;
    if (time != null && !RegExp(r'^([01]\d|2[0-3]):[0-5]\d$').hasMatch(time)) _invalid();
    if (args['date'] != null && repeat != ScheduleRepeat.once ||
        args['weekday'] != null && repeat != ScheduleRepeat.weekly) {
      _invalid();
    }
    if (repeat == ScheduleRepeat.weekly &&
        args['weekday'] == null &&
        previous?.repeat != repeat) {
      _invalid();
    }
    if (repeat == ScheduleRepeat.once && args['date'] == null && previous?.repeat != repeat) {
      _invalid();
    }
    final minute = time == null
        ? previous?.beijingMinute ?? _invalid()
        : int.parse(time.substring(0, 2)) * 60 + int.parse(time.substring(3));
    return ScheduleRule.fromMap({
      'repeat': repeat.name,
      'minute': minute,
      'zone': beijingOffset,
      'day': args['date'] ?? previous?.beijingDay ?? dayText(beijingTime(now)),
      'weekday': args['weekday'] ?? previous?.beijingWeekday ?? 1,
    });
  }
}
