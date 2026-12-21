import 'dart:convert';
import 'dart:math' as math;
import 'package:crypto/crypto.dart';
import 'package:genkit/genkit.dart';
import 'agent_usage.dart';
import 'usage_trace.dart';
import 'store.dart';

String? usageSource(Object? v) =>
    v is String && RegExp(r'^[a-f0-9]{32}$').hasMatch(v) ? v : null;

class UsageDenied implements Exception {
  const UsageDenied();
}

class UsageDashboard {
  UsageDashboard(
    this.store, {
    required this.tenant,
    required this.account,
    required this.device,
    required this.deviceKey,
    required this.owner,
  });
  final CloudStore store;
  final String tenant, device, deviceKey;
  final String? account;
  final bool owner;
  String get directoryKey => 'usage-directory/$tenant/$account';
  Map directory() =>
      account == null ? {} : store.get(directoryKey)?.value ?? {};
  Map<String, String>? legacyDirectory() {
    final data = directory();
    if (data.isEmpty) return null;
    final active = Map<String, String>.from(data['active'] ?? {});
    for (final ent in (data['aliases'] as Map? ?? {}).entries) {
      if (active[ent.value] case final String title) active[ent.key] = title;
    }
    return active;
  }

  /// Only accept local membership for this authenticated account. Never use
  /// another device's absence as a deletion, or accept a tombstone reversal.
  void sync(Map body) {
    final source = usageSource(body['source']);
    if (source == null ||
        account == null ||
        body['active'] is! Map ||
        body['removed'] is! List)
      throw const FormatException();
    final prev = store.get(directoryKey);
    final names = Map<String, String>.from(prev?.value['active'] ?? {});
    final removed = <String>{
      ...?(prev?.value['removed'] as List?)?.cast<String>(),
    };
    final aliases = Map<String, String>.from(prev?.value['aliases'] ?? {});
    String localKey(Object? id, String key) {
      final n = int.tryParse(id.toString());
      if (n == null || n <= 0) throw const FormatException();
      return usageDigest([key, n]);
    }

    for (final id in body['removed']) {
      final key = localKey(id, source);
      removed.add(key);
      names.remove(key);
      aliases[localKey(id, device)] = key;
    }
    for (final ent in (body['active'] as Map).entries) {
      final title = ent.value;
      if (title is! String || title.isEmpty || title.length > 150)
        throw const FormatException();
      final key = localKey(ent.key, source);
      aliases[localKey(ent.key, device)] = key;
      if (!removed.contains(key)) names[key] = visibleText(title);
    }
    for (final alias in aliases.entries) {
      if (removed.contains(alias.value)) removed.add(alias.key);
    }
    final next = {
      'active': names,
      'removed': removed.toList(),
      'aliases': aliases,
    };
    if (jsonEncode(prev?.value) != jsonEncode(next)) {
      store.put(directoryKey, next, prev?.revision);
    }
  }

  bool _active(String id) {
    final record = store.get('auth-beta/account/$id')?.value;
    return record != null &&
        record['revoked_at'] == null &&
        record['account_id'] == id &&
        const {'owner', 'tester'}.contains(record['role']);
  }

  Iterable<String> _members() sync* {
    if (!owner) return;
    String? after;
    while (true) {
      final page = store.list(
        'auth-beta/account/',
        afterKey: after,
        limit: 200,
      );
      for (final item in page) {
        final member = usageSource(item.$2.value['account_id']);
        if (member != null &&
            item.$1 == 'auth-beta/account/$member' &&
            _active(member))
          yield member;
      }
      if (page.length < 200) break;
      after = page.last.$1;
    }
  }

  String _code(String member) =>
      usageDigest(['usage', member]).substring(0, 16);
  String _alias(String code) => '用户 ${code.substring(0, 8).toUpperCase()}';

  Future<UsageMap> query(Map<String, String> q, int now) async {
    final scope = q['scope'] ?? 'me';
    final cross = scope != 'me';
    if (cross && (!owner || q.containsKey('learning')))
      throw const UsageDenied();
    final members = {for (final id in _members()) _code(id): id};
    if (cross && scope != 'all' && !members.containsKey(scope))
      throw const UsageDenied();
    final directoryData = cross ? <String, dynamic>{} : directory();
    final names = Map<String, String>.from(directoryData['active'] ?? {});
    final aliases = directoryData['aliases'] as Map? ?? const {};
    final removed = (directoryData['removed'] as List? ?? []).toSet();
    final samples = <UsageMap>[];
    final detail = q['detail'];
    final targets = scope == 'all'
        ? members.values
        : [cross ? members[scope]! : tenant];
    final detailOwners = <String, String>{};
    if (cross) {
      // No email, private title or raw account identifier in audit logs.
      print(
        jsonEncode({
          'event': 'usage_diagnostic_access',
          'actor': _code(tenant),
          'scope': scope,
          'at': now,
          'action': q['export'] == '1'
              ? 'export'
              : detail != null
              ? 'read'
              : 'list',
        }),
      );
    }
    for (final target in targets) {
      final identity = cross
          ? sha256.convert(utf8.encode(target)).toString()
          : account;
      for (final sample in store.diagnosticRecords(
        target,
        identity,
        cross ? null : device,
      )) {
        final raw = sample['learning_key'];
        final key = aliases[raw] ?? raw;
        final ref = usageDigest([target, identity, sample['task_id']]);
        detailOwners[ref] = target;
        samples.add({
          ...sample,
          'key': ref,
          'account': cross ? _alias(_code(target)) : '我的',
          'learning_key': cross ? null : key,
          'removed': removed.contains(key),
        });
      }
    }
    if (detail != null) {
      final target = detailOwners[detail];
      if (target == null) throw const UsageDenied();
      final requested = samples.singleWhere((s) => s['key'] == detail);
      final row =
          (usageSummary(
                        [requested],
                        {},
                        now,
                        diagnostics: true,
                        directory: names,
                      )['items']
                      as List)
                  .single
              as Map;
      final task = store.get('task/$target/${requested['task_id']}')?.value;
      if (task == null || task['tenant_id'] != target)
        throw const UsageDenied();
      final result = await _detail(row, task, cross);
      if (cross && !_active(target)) throw const UsageDenied();
      final t = row['tool'];
      if (t != null && row['why'] != null) {
        final peers = samples.where(
          (s) =>
              s['key'] != detail &&
              s['status'] == 'completed' &&
              s['idx']?['errors'] == null &&
              s['idx']?['tools']?[t] != null &&
              s['idx']?['degraded'] != true &&
              s['idx']?['partial'] != true &&
              s['idx']?['delivery'] != true,
        );
        for (final other in peers.take(50)) {
          final peer = store
              .get("task/${detailOwners[other['key']]}/${other['task_id']}")
              ?.value;
          if (peer == null) continue;
          final steps = (peer['_usage_steps'] as List? ?? []).whereType<Map>();
          final failure = (task['_usage_steps'] as List? ?? [])
              .whereType<Map>()
              .where((e) => e['fault'] != null && e['tool'] == t)
              .lastOrNull;
          if (failure == null) break;
          final match = steps
              .where(
                (e) =>
                    e['number'] != null &&
                    e['tool'] == t &&
                    e['action'] == failure['action'] &&
                    e['kind'] == failure['kind'] &&
                    e['output'] != null,
              )
              .lastOrNull;
          if (match == null) continue;
          result['comparison'] = {
            'key': other['key'],
            'account': other['account'],
            'operation': usageOperation(match),
            'at': match['at'],
            'number': match['number'],
            'input': match['input'],
            'output': match['output'],
            'ms': match['ms'],
          };
          break;
        }
      }
      return result;
    }
    final learning = q['learning'];
    final reset =
        learning != null && learning != 'none' && !names.containsKey(learning);
    final filters = {...q}..remove('cursor');
    if (reset) filters.remove('learning');
    return {
      ...diagnosticSummary(
        samples,
        filters,
        now,
        names,
        cursor: q['cursor'],
        owner: owner,
      ),
      if (reset) 'reset_learning': true,
      if (owner)
        'accounts': {for (final code in members.keys) code: _alias(code)},
    };
  }

  Future<UsageMap> _detail(Map row, UsageMap task, bool cross) async {
    final steps = [
      for (final e
          in (task['_usage_steps'] as List? ?? const []).whereType<Map>())
        Map<String, dynamic>.from(e)
          ..remove('target')
          ..remove('batch'),
    ];
    String? question, answer;
    for (final entry
        in (task['steering_instructions'] as List? ?? const [])
            .whereType<Map>()) {
      final ts = entry['created_at'];
      if (ts is! int) continue;
      final position = steps.indexWhere((e) => (e['at'] ?? 0) > ts * 1000);
      steps.insert(position < 0 ? steps.length : position, {
        'kind': 'steering',
        'at': ts * 1000,
        if (!cross && entry['content'] is String)
          'text': visibleText(entry['content']),
        'applied': entry['status'] == 'applied',
      });
    }
    final pending = task['pending_question'];
    if (pending is String && task['status'] == 'waiting_for_user') {
      steps.add({
        'kind': 'question',
        'at': (task['updated_at'] ?? 0) * 1000,
        if (!cross) 'text': visibleText(pending),
      });
    }
    final snapshotId = task['agent_snapshot_id'];
    if (!cross && snapshotId is String) {
      try {
        final snap = await CloudSessionStore(store).getSnapshot(
          snapshotId: snapshotId,
          context: {
            'tenant_id': tenant,
            '_annotation_account': account,
            'device_id': device,
            '_authenticated_device_key': deviceKey,
            if (task['_recovery_reading'] == true) '_reading_discussion': true,
          },
        );
        if (snap != null && snap.sessionId == task['agent_session_id']) {
          final messages = snap.state?.messages ?? const <Message>[];
          final user = messages.lastIndexWhere((m) {
            final meta = m.metadata?['xiaoqi_agent_turn'];
            return m.role == Role.user &&
                meta is Map &&
                meta['task_id'] == task['task_id'];
          });
          if (user >= 0) {
            final m = messages[user];
            final config = m.metadata!['xiaoqi_agent_turn'] as Map;
            final original = config['current_turn_text'];
            question = visibleText(
              original is String && original.isNotEmpty
                  ? original
                  : m.content.map((p) => p.text).nonNulls.join(),
            );
            final current = messages
                .skip(user + 1)
                .takeWhile((m) => m.role != Role.user);
            final inputs = <String, List<Object?>>{},
                outputs = <String, List<Object?>>{};
            for (final msg in current) {
              if (msg.role == Role.model &&
                  !msg.content.any((p) => p.isToolRequest)) {
                final text = msg.content.map((p) => p.text).nonNulls.join();
                if (text.trim().isNotEmpty) answer = visibleText(text);
              }
              for (final p in msg.content) {
                if (msg.role == Role.model)
                  if (p.toolRequest case final t?) {
                    if (t.ref != null)
                      (inputs[usageDigest([t.name, t.ref]).substring(0, 16)] ??=
                              [])
                          .add(t.input);
                  }
                if (msg.role == Role.tool)
                  if (p.toolResponse case final r?) {
                    if (r.ref != null)
                      (outputs[usageDigest([
                                r.name,
                                r.ref,
                              ]).substring(0, 16)] ??=
                              [])
                          .add(r.output);
                  }
              }
            }
            // Never guess when the provider reused a ref. Details are a
            // read-only join with this exact task's own message parts.
            for (final e in steps) {
              final ref = e['ref'];
              if (ref != null &&
                  inputs[ref]?.length == 1 &&
                  outputs[ref]?.length == 1 &&
                  e['number'] != null) {
                final r = outputs[ref]!.single;
                if (jsonEncode(technical(r)) == jsonEncode(e['output']))
                  e['output'] = ownPayload(r);
                final arg = inputs[ref]!.single;
                if (jsonEncode(technical(arg)) == jsonEncode(e['input']))
                  e['input'] = ownPayload(arg);
              }
              if (e['kind'] == 'model') {
                for (final res in (e['replies'] as List).whereType<Map>()) {
                  final raw = outputs[res['ref']]?.singleOrNull;
                  if (raw != null &&
                      jsonEncode(technical(raw)) == jsonEncode(res['output']))
                    res['output'] = ownPayload(raw);
                }
                for (final req in (e['requests'] as List).whereType<Map>()) {
                  final raw = inputs[req['ref']]?.singleOrNull;
                  if (raw != null &&
                      jsonEncode(technical(raw)) == jsonEncode(req['input']))
                    req['input'] = ownPayload(raw);
                }
              }
            }
          }
        }
      } on Object {
        // Some historical snapshots were already pruned. Keep verified steps.
      }
    }
    final ended = const {
      'completed',
      'succeeded',
      'partially_completed',
    }.contains(task['status']);
    if (!cross &&
        ended &&
        task['result'] is String &&
        task['delivery_removed_at'] == null &&
        (task['delivery_expires_at'] == null ||
            task['delivery_expires_at'] * 1000 >
                DateTime.now().millisecondsSinceEpoch)) {
      answer = visibleText(task['result']);
    }
    if (!ended) answer = null;
    if (!cross && question == null) {
      final replay = store
          .get("agent-replay/$tenant/${task['task_id']}")
          ?.value;
      final msg = replay?['input']?['message'];
      if (replay?['snapshot'] == snapshotId &&
          msg is Map &&
          msg['metadata'] is Map) {
        final info = msg['metadata']['xiaoqi_agent_turn'];
        if (info is Map &&
            info['task_id'] == task['task_id'] &&
            info['current_turn_text'] is String) {
          question = visibleText(info['current_turn_text']);
        }
      }
    }
    if (steps.isEmpty) {
      for (final call
          in (task['observability']?['calls'] as List? ?? [])
              .whereType<Map>()) {
        steps.add({
          'kind': 'model',
          'at': call['at'],
          'round': steps.length + 1,
          'in': call['input'],
          'out': call['output'],
          'legacy': true,
        });
      }
    }
    final index = task['_usage_index'] as Map?;
    if (row['failed'] == true && index?['step'] == null) {
      steps.add({
        'kind': 'failure',
        'at': (task['updated_at'] ?? 0) * 1000,
        'fault': row['why'],
      });
    }
    return {
      'v': 3,
      'detail': row,
      'cross': cross,
      'steps': steps,
      'question': question,
      'reply': answer,
      'artifacts': (task['artifacts'] as List?)?.length,
      'truncated': task['_usage_truncated'] == true,
      'missing': task['_usage_steps'] == null,
      'expired': task['delivery_removed_at'] != null,
      'periods': [
        for (final p
            in (task['observability']?['periods'] as List? ?? [])
                .whereType<Map>())
          {'start': p['start'], 'end': p['end'], 'state': p['state']},
      ],
      'as_of': DateTime.now().millisecondsSinceEpoch,
    };
  }
}

bool statusMatch(Map item, String status) => switch (status) {
  'all' => true,
  'failed' => item['failed'] == true,
  'anomaly' => item['anomaly'] == true,
  'wait' =>
    item['state'].toString().startsWith('waiting') ||
        item['state'] == 'awaiting_network_permission',
  'stopped' => const {
    'aborted',
    'cancelled',
    'canceled',
  }.contains(item['state']),
  'paused' => const {'paused', 'pausing'}.contains(item['state']),
  _ => item['state'] == status || (item['flags'] as List).contains(status),
};

UsageMap diagnosticSummary(
  List<UsageMap> samples,
  Map<String, String> filters,
  int now,
  Map<String, String> names, {
  String? cursor,
  bool owner = false,
}) {
  UsageMap summary(Map<String, String> q) =>
      usageSummary(samples, q, now, diagnostics: true, directory: names);
  final base = summary(filters);
  final items = (base['items'] as List).cast<UsageMap>();
  const day = 86400000;
  final end = math.min(
    int.tryParse(filters['until'] ?? '') ?? now + 1,
    now + 1,
  );
  final start =
      int.tryParse(filters['from'] ?? '') ?? math.max(0, end - 7 * day);
  if (start < 0 || end < 0) throw const FormatException();
  List<UsageMap> interval(int from, int until) {
    if (from >= until) return [];
    return (summary({...filters, 'from': '$from', 'until': '$until'})['items']
            as List)
        .cast<UsageMap>();
  }

  final current = filters.containsKey('from') ? items : interval(start, end);
  final old = interval(math.max(0, start - (end - start)), start);
  final issues = <String, List<UsageMap>>{};
  for (final item in current) {
    if (item['group'] case final String g) (issues[g] ??= []).add(item);
  }
  int count(Iterable<Map> data, String key) =>
      data.where((r) => statusMatch(r, key)).length;
  UsageMap counts(List<UsageMap> data) => {
    for (final key in [
      'failed',
      'anomaly',
      'recovered',
      'partial',
      'degraded',
      'delivery',
      'succeeded',
    ])
      key: count(data, key),
  };
  final groups = <UsageMap>[];
  for (final pair in issues.entries) {
    final first = pair.value.first;
    final t = first['tool'];
    final op = first['operation_key'];
    bool same(Map e) =>
        e['group'] == pair.key ||
        (op != null
            ? (e['operations'] as List).contains(op)
            : t == null
            ? e['tool'] == null
            : (e['tools'] as Map).containsKey(t));
    final total = current.where(same).length;
    final previous = old.where((e) => e['group'] == pair.key).length;
    final baseline = old.where(same).length;
    final difference = pair.value.length * baseline - previous * total;
    groups.add({
      'group': pair.key,
      'operation': first['operation'],
      'reason': first['reason'],
      'advice': first['advice'],
      'tool': t,
      'count': pair.value.length,
      'total': total,
      'previous': previous,
      'baseline': baseline,
      'trend': baseline == 0
          ? '暂无可比数据'
          : previous == 0
          ? '本期新增'
          : difference > 0
          ? '占比上升'
          : difference < 0
          ? '占比下降'
          : '占比持平',
      if (owner) 'people': pair.value.map((e) => e['account']).toSet().length,
      ...counts(pair.value),
    });
  }
  groups.sort((a, b) => (b['count'] as int).compareTo(a['count']));
  final status = filters['status'] ?? 'all', group = filters['group'];
  final rows = (group == null ? items : current)
      .where(
        (e) => statusMatch(e, status) && (group == null || e['group'] == group),
      )
      .toList();
  String token(Map row) => usageDigest([filters, row['key']]);
  final offset = cursor == null
      ? 0
      : rows.indexWhere((r) => token(r) == cursor) + 1;
  if (cursor != null && offset == 0) throw const FormatException();
  final page = rows.skip(offset).take(20).toList();
  return {
    ...base,
    'v': 3,
    'items': page,
    'matched': rows.length,
    'counts': counts(items),
    'analysis': {
      'from': start,
      'until': end,
      'at': now,
      'tasks': current.length,
      'groups': groups,
      ...counts(current),
    },
    if (offset + page.length < rows.length) 'next': token(page.last),
  };
}
