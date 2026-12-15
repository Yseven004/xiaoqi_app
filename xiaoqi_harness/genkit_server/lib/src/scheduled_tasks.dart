import 'dart:async';
import 'dart:convert';

import 'package:genkit/genkit.dart';
import 'package:shelf/shelf.dart';

import 'scheduled_agent.dart';
import 'scheduled_artifacts.dart';
import 'store.dart';
import 'tool_execution.dart';

typedef ScheduleSessionActive =
    bool Function(String key, String tenant, String account);

/// Device-initiated reports have no server-side delivery queue. Only grants,
/// their explicitly synchronized inputs and external-action receipts persist.
class ScheduledTaskService {
  ScheduledTaskService(
    this.store, {
    required this.sessionActive,
    ScheduledAgent? agent,
    DateTime Function()? clock,
  }) : agent = agent ?? ScheduledAgent(store),
       clock = clock ?? DateTime.now;
  final CloudStore store;
  final ScheduledAgent agent;
  final ScheduleSessionActive sessionActive;
  final DateTime Function() clock;
  final _workers = <String, CancellationController>{};
  final _busy = <String>{};
  static const _parallelOwners = 4;
  bool _ticking = false;
  int get _now => clock().millisecondsSinceEpoch;
  static final _id = RegExp(r'^[a-f0-9]{32}$');

  Response _reply(ScheduleMap body, [int code = 200]) => Response(
    code,
    headers: {
      'content-type': 'application/json; charset=utf-8',
      'cache-control': 'no-store',
    },
    body: jsonEncode(body),
  );

  Future<Response> handle(
    Request request,
    String action, {
    required String tenant,
    required String? account,
    required String deviceKey,
  }) async {
    if (account == null || !sessionActive(deviceKey, tenant, account)) {
      return _reply({'message': '请重新登录'}, 401);
    }
    try {
      final bytes = <int>[];
      await for (final part in request.read()) {
        if (bytes.length + part.length > 8 * 1024 * 1024)
          return _reply({'message': '资料过大'}, 413);
        bytes.addAll(part);
      }
      final body = jsonDecode(utf8.decode(bytes)) as ScheduleMap;
      void check() {
        if (!sessionActive(deviceKey, tenant, account))
          throw const _Failure('登录已失效', 403);
      }

      check();
      if (action == 'options') {
        final data = await agent.options(tenant, account: account);
        check();
        return _reply(data);
      }
      final id = body['id'];
      final rev = body['revision'];
      if (id is! String || !_id.hasMatch(id) || rev is! int || rev <= 0)
        throw const FormatException();
      final owner = ToolExecution.digest([tenant, account]);
      final key = '$owner/$id';
      final grant = 'schedule/grant/$key';
      final source = 'schedule/source/$key';
      final entry = 'schedule/active/$key';
      final old = store.get(grant);
      final previous = old?.value['revision'] as int? ?? 0;
      if (action == 'save' || action == 'revoke') {
        final save = action == 'save';
        final spec = save ? _spec(body) : null;
        final digest = save ? ToolExecution.digest(spec!) : null;
        if (rev < previous ||
            (rev == previous && old?.value['digest'] != digest))
          throw const _Failure('任务设置已变更，请重新确认', 409);
        if (previous == rev) {
          if (spec != null) agent.validateSkill(tenant, account, spec);
          return _reply({'ok': true, 'effective': old!.value['effective']});
        }
        final external = spec?['action'] as ScheduleMap?;
        if (save &&
            external == null &&
            spec?['reader'] == null &&
            spec?['generate_image'] != true &&
            (spec!['sources'] as List).isEmpty)
          throw const FormatException();
        var expected = old?.revision;
        if (save && old != null && old.value['digest'] != null) {
          // Stop the old schedule before validating changed permissions.
          // A failed replacement must not keep sending to the former target.
          final suspended = store.writeTransaction(() {
            final tombstone = store.put(grant, {
              'revision': previous,
              'effective': _now,
              'digest': null,
            }, old.revision);
            store.delete(source);
            store.delete(entry);
            return tombstone;
          });
          expected = suspended.revision;
          _workers[key]?.cancel();
        }
        if (spec != null) agent.validateSkill(tenant, account, spec);
        if (external != null) await agent.validateAction(tenant, external);
        if (spec?['reader'] case final ScheduleMap reader) {
          await agent.validateReader(tenant, reader);
        }
        check();
        final effective = _now;
        store.writeTransaction(() {
          // A delayed save cannot resurrect a revoked revision.
          store.put(grant, {
            'revision': rev,
            'effective': effective,
            'digest': digest,
            if (save) 'source_count': (spec!['sources'] as List).length,
          }, expected);
          store.delete(source);
          store.delete(entry);
          if (external != null) {
            store.put(entry, {
              'spec': spec,
              'tenant': tenant,
              'account': account,
              'session': deviceKey,
              'last_due': effective,
              'events': [],
            }, null);
          }
        });
        _workers[key]?.cancel();
        return _reply({'ok': true, 'effective': effective});
      }

      void checkGrant() {
        check();
        final current = store.get(grant)?.value;
        if (current?['revision'] != rev || current?['digest'] == null) {
          throw const _Failure('资料授权已失效，请重新授权', 403);
        }
      }

      if (action == 'sync') {
        checkGrant();
        final materials = (body['materials'] as List).cast<String>().toList();
        if (materials.isEmpty || materials.length != old!.value['source_count'])
          throw const FormatException();
        final stamp = _now;
        store.put(source, {
          'materials': materials,
          'synced': stamp,
        }, store.get(source)?.revision);
        return _reply({'synced': stamp});
      }
      if (action == 'status') {
        checkGrant();
        final item = store.get(entry);
        if (item == null) throw const _Failure('任务需要重新授权', 409);
        final after = body['after'] as int;
        final events = (item.value['events'] as List)
            .where((e) => e['due'] > after)
            .toList();
        if (events.length != (item.value['events'] as List).length) {
          store.put(entry, {...item.value, 'events': events}, item.revision);
        }
        return _reply({'events': events, 'status': item.value['status']});
      }
      if (action != 'run') return _reply({'message': '未知操作'}, 404);
      final spec = _spec(body);
      if (spec['action'] != null) throw const FormatException();
      final due = body['due'] as int;
      final needsSource = (spec['sources'] as List).isNotEmpty;
      final image = spec['generate_image'] == true;
      final requiresGrant = needsSource || spec['reader'] != null || image;
      if (due <= 0 || due > _now + 60000 || _latest(spec['rule'], due) != due)
        throw const FormatException();
      if (requiresGrant) {
        checkGrant();
        if (old?.value['digest'] != ToolExecution.digest(spec))
          throw const _Failure('资料授权范围已变更', 403);
      }
      agent.validateSkill(tenant, account, spec);
      final material = needsSource ? store.get(source)?.value : null;
      if (needsSource && material == null)
        throw const _Failure('等待首次同步', 409, waiting: true);
      if (_busy.length >= _parallelOwners || !_busy.add(owner)) {
        throw const _Failure('任务正在排队', 429, waiting: true);
      }
      final artifacts = ScheduledArtifacts(store, tenant);
      late final String content;
      try {
        if (image) {
          if ((old!.value['last_image_due'] as int? ?? 0) >= due) {
            throw const _Failure('本期已申请生图，未收到图片时不会重复生成', 409);
          }
          // Claim before billing. No prompt, provider response or image is kept.
          store.put(grant, {...old.value, 'last_image_due': due}, old.revision);
        }
        content = await _generate(
          key,
          tenant,
          account,
          spec,
          material,
          due,
          artifacts,
          requiresGrant ? checkGrant : check,
        );
      } finally {
        _busy.remove(owner);
      }
      if (requiresGrant) {
        checkGrant();
      } else {
        check();
      }
      return _reply({
        'content': content,
        'synced': material?['synced'],
        if (artifacts.files.isNotEmpty) 'artifacts': artifacts.files,
      });
    } on _Failure catch (e) {
      return _reply({'message': e.message, 'waiting': e.waiting}, e.code);
    } on RevisionConflict {
      return _reply({'message': '安排已变化，请刷新后重试'}, 409);
    } on ScheduledArtifactException catch (e) {
      return _reply({'message': e.message}, 422);
    } on ScheduledSkillUnavailable catch (e) {
      return _reply({'message': e.message}, 422);
    } on ScheduledTracingEnabled {
      return _reply({'message': '为保护报告隐私，请切换到未开启追踪的服务后重试'}, 409);
    } on FormatException {
      return _reply({'message': '请检查任务时间、资料和操作范围'}, 400);
    } on TypeError {
      return _reply({'message': '任务格式无效'}, 400);
    } on Object {
      return _reply({'message': '本次无法完成，请检查工具与授权后重试'}, 502);
    }
  }

  ScheduleMap _spec(ScheduleMap body) {
    final text = (body['instruction'] as String).trim();
    final sources = (body['sources'] as List).cast<String>().toList();
    final skill = body['skill_id'] as String?;
    if (text.isEmpty ||
        text.length > 24000 ||
        sources.any((s) => s.isEmpty || s.length > 512) ||
        !const {'low', 'high', 'max'}.contains(body['reasoning']) ||
        (skill != null &&
            !RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$').hasMatch(skill))) {
      throw const FormatException();
    }
    final rule = body['rule'] as ScheduleMap;
    _latest(rule, _now);
    final raw = body['action'] as ScheduleMap?;
    final reader = body['reader'] as ScheduleMap?;
    final image = body['generate_image'] as bool? ?? false;
    if (image &&
        (text.length > 12000 ||
            raw != null ||
            reader != null ||
            skill != null ||
            sources.isNotEmpty)) {
      throw const FormatException();
    }
    return {
      'id': body['id'],
      if (image) 'generate_image': true,
      'revision': body['revision'],
      'instruction': text,
      'reasoning': body['reasoning'],
      'skill_id': skill,
      'sources': sources,
      if (reader != null)
        'reader': {
          for (final key in const ['connection', 'tool', 'binding'])
            key: reader[key] as String,
        },
      'rule': {
        for (final field in const [
          'repeat',
          'zone',
          'minute',
          'weekday',
          'day',
        ])
          field: rule[field],
      },
      'action': raw == null
          ? null
          : {
              for (final key in const [
                'label',
                'connection',
                'tool',
                'binding',
                'arguments',
              ])
                key: raw[key],
            },
    };
  }

  int _latest(ScheduleMap rule, int now) {
    final minute = rule['minute'] as int;
    final weekday = rule['weekday'] as int;
    final zone = rule['zone'] as int;
    final day = rule['day'] as String;
    final kind = rule['repeat'];
    if (minute < 0 ||
        minute >= 1440 ||
        weekday < 1 ||
        weekday > 7 ||
        zone < -720 ||
        zone > 840 ||
        !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(day) ||
        !const {'once', 'daily', 'weekdays', 'weekly'}.contains(kind))
      throw const FormatException();
    final offset = Duration(minutes: zone);
    final local = DateTime.fromMillisecondsSinceEpoch(
      now,
      isUtc: true,
    ).add(offset);
    var date = kind == 'once'
        ? DateTime.parse('${day}T00:00:00Z')
        : DateTime.utc(local.year, local.month, local.day);
    for (var i = 0; i <= 7; i++) {
      final due = date
          .add(Duration(minutes: minute))
          .subtract(offset)
          .millisecondsSinceEpoch;
      if (due <= now &&
          (kind != 'weekly' || date.weekday == weekday) &&
          (kind != 'weekdays' || date.weekday <= 5))
        return due;
      if (kind == 'once') break;
      date = date.subtract(const Duration(days: 1));
    }
    return 0;
  }

  Future<String> _generate(
    String key,
    String tenant,
    String account,
    ScheduleMap spec,
    ScheduleMap? material,
    int due,
    ScheduledArtifacts artifacts,
    void Function() check,
  ) async {
    final cancel = CancellationController();
    _workers[key] = cancel;
    final timer = Timer(const Duration(minutes: 2), cancel.cancel);
    try {
      final result = await agent
          .generate(
            tenant,
            account,
            spec,
            (material?['materials'] as List? ?? const []).cast<String>(),
            due,
            cancel.token,
            artifacts,
            check,
          )
          .timeout(const Duration(seconds: 135));
      if (artifacts.failure case final error?) throw error;
      return result;
    } catch (_) {
      if (artifacts.failure case final error?) throw error;
      rethrow;
    } finally {
      timer.cancel();
      _workers.remove(key);
    }
  }

  /// Called by the API's existing periodic worker. Never initiate a plain
  /// report from the cloud. A claimed external occurrence is never retried.
  Future<void> tick() async {
    if (_ticking) return;
    _ticking = true;
    try {
      const prefix = 'schedule/active/';
      String? after;
      while (true) {
        final rows = store.list(prefix, limit: 30, afterKey: after);
        if (rows.isEmpty) break;
        var pending = rows;
        while (pending.isNotEmpty) {
          final work = <Future<void>>[];
          final deferred = <(String, StoredDocument)>[];
          for (final (path, original) in pending) {
            final key = path.substring(prefix.length);
            final owner = key.split('/').first;
            if (_busy.length >= _parallelOwners || _busy.contains(owner)) {
              deferred.add((path, original));
              continue;
            }
            // A queued task may have been edited, revoked or acknowledged
            // while this batch awaited another account's external action.
            final doc = identical(pending, rows) ? original : store.get(path);
            if (doc == null ||
                doc.value['spec']['revision'] !=
                    original.value['spec']['revision']) {
              continue;
            }
            work.add(_advance(path, key, owner, doc));
          }
          // Device-initiated work also owns slots. Never spin waiting on it.
          if (work.isEmpty) break;
          await Future.wait(work);
          pending = deferred;
        }
        after = rows.last.$1;
        if (rows.length < 30) break;
      }
    } on Object {
      // A timer error must not bring down Agent lease renewal. Pending
      // claims are reconciled on the next scan rather than resubmitted.
    } finally {
      _ticking = false;
    }
  }

  void _receipt(
    String path,
    ScheduleMap spec,
    int due,
    bool success,
    String message,
    int? synced,
  ) {
    final doc = store.get(path);
    if (doc == null || doc.value['spec']['revision'] != spec['revision'])
      return;
    store.put(path, {
      ...doc.value,
      'claimed': null,
      'status': null,
      'events': [
        ...doc.value['events'],
        {'due': due, 'message': message, 'success': success, 'synced': synced},
      ],
    }, doc.revision);
  }

  Future<void> _advance(
    String path,
    String key,
    String owner,
    StoredDocument doc,
  ) async {
    final row = doc.value;
    final spec = row['spec'] as ScheduleMap;
    if (row['claimed'] case final int missed) {
      _receipt(path, spec, missed, false, '上次执行中断，请核对目标后再决定是否补发', null);
      return;
    }
    final due = _latest(spec['rule'], _now);
    if (due <= row['last_due']) return;
    final source = store.get('schedule/source/$key')?.value;
    if ((spec['sources'] as List).isNotEmpty && source == null) {
      if (row['status'] != '等待首次同步')
        store.put(path, {...row, 'status': '等待首次同步'}, doc.revision);
      return;
    }
    final synced = source?['synced'] as int?;
    final tenant = row['tenant'] as String;
    void check() {
      if (!sessionActive(row['session'], tenant, row['account']) ||
          store.get(path)?.value['spec']['revision'] != spec['revision']) {
        throw const _Failure('授权已过期，请重新授权', 403);
      }
    }

    store.put(path, {
      ...row,
      'last_due': due,
      'claimed': due,
      'status': '正在执行',
    }, doc.revision);
    _busy.add(owner);
    try {
      check();
      final account = row['account'] as String;
      agent.validateSkill(tenant, account, spec);
      final action = spec['action'] as ScheduleMap;
      final needsBody = (action['arguments'] as Map).containsValue('{{报告}}');
      final report = needsBody
          ? await _generate(
              key,
              tenant,
              account,
              spec,
              source,
              due,
              ScheduledArtifacts(store, tenant),
              check,
            )
          : '';
      check();
      agent.validateSkill(tenant, account, spec);
      final identity = ToolExecution.digest([key, due]);
      await agent.perform(tenant, action, identity, report, check);
      _receipt(path, spec, due, true, '已按授权完成操作', synced);
    } on _Failure catch (e) {
      _receipt(path, spec, due, false, e.message, synced);
    } on ScheduledSkillUnavailable catch (e) {
      _receipt(path, spec, due, false, e.message, synced);
    } on Object {
      _receipt(path, spec, due, false, '操作未得到确认，请先核对目标和授权，π 不会重复提交', synced);
    } finally {
      _busy.remove(owner);
    }
  }
}

class _Failure implements Exception {
  const _Failure(this.message, this.code, {this.waiting = false});
  final String message;
  final int code;
  final bool waiting;
}
