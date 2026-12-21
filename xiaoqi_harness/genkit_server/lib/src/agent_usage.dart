import 'dart:convert';
import 'dart:math';
import 'package:crypto/crypto.dart';
import 'usage_trace.dart';

/// Only task-local observations. No prompts, model names or provider errors.
Map<String, dynamic> beginUsage(
  Map previous,
  String requestId,
  int now, {
  Object? learningId,
  Object? title,
  Object? device,
}) {
  final runs = [...?(previous['periods'] as List?)];
  if (runs.isNotEmpty && runs.last['end'] == null) {
    runs.last = {
      ...runs.last as Map,
      'end': now,
      'state': 'paused',
      'incomplete': true,
    };
  }
  final linked =
      device is String &&
      device.isNotEmpty &&
      learningId is int &&
      learningId > 0;
  final key = linked
      ? sha256.convert(utf8.encode(jsonEncode([device, learningId]))).toString()
      : null;
  return {
    ...Map<String, dynamic>.from(previous),
    if (previous.isNotEmpty && runs.isEmpty) 'legacy': true,
    if (runs.isEmpty && key != null) 'learning_key': key,
    if (runs.isEmpty &&
        linked &&
        title is String &&
        title.trim().isNotEmpty &&
        title.length <= 150)
      'learning_title': title.trim(),
    'periods': [
      ...runs,
      {'id': requestId, 'start': now},
    ],
    'started_at_ms': now,
  };
}

Map<String, dynamic> finishUsage(Map metrics, String status, int now) {
  final runs = [...?(metrics['periods'] as List?)];
  if (runs.isNotEmpty && runs.last['end'] == null) {
    runs.last = {...runs.last as Map, 'end': now, 'state': status};
  }
  return {'periods': runs};
}

Map<String, dynamic> usageSummary(
  Iterable<Map> source,
  Map<String, String> query,
  int now, {
  Map<String, String>? directory,
  bool diagnostics = false,
}) {
  final start = int.tryParse(query['from'] ?? '') ?? 0;
  final until = min(int.tryParse(query['until'] ?? '') ?? now + 1, now + 1);
  final filter = query['learning'];
  final cursor = query['cursor'];
  final list = <Map<String, dynamic>>[];
  final options = <String, String>{};
  var missing = 0;
  for (final s in source) {
    final key = s['learning_key'] as String? ?? 'none';
    final title = directory == null
        ? s['learning_title'] as String?
        : directory[key];
    final name = title ?? (key == 'none' ? '未关联学习任务' : '学习任务');
    if (key != 'none' && (directory == null || title != null))
      options[key] = name;
    if (filter != null && key != filter) continue;
    final runs = (s['periods'] as List? ?? []).whereType<Map>().toList();
    final legacy = runs.isEmpty || s['legacy'] == true;
    if (legacy) missing++;
    int? recent;
    var active = 0, waiting = 0;
    var status = 'unknown';
    var incomplete = legacy;
    for (final (i, run) in runs.indexed) {
      final a = run['start'] as int, b = run['end'] as int? ?? now;
      if (a >= until) continue;
      status = b >= until ? 'running' : run['state']?.toString() ?? 'running';
      if (b > start || a >= start) {
        recent = a;
        if (run['incomplete'] == true) {
          incomplete = true;
        } else {
          active += max(0, min(until, b) - max(a, start));
        }
      }
      if (status.startsWith('waiting') || status == 'paused') {
        final next = i + 1 < runs.length ? runs[i + 1]['start'] as int : now;
        final int wait = max(0, min(until, next) - max(start, b));
        if (wait > 0) {
          waiting += wait;
          recent ??= a;
        }
      }
    }
    if (runs.isEmpty) {
      final at = s['started_at_ms'] as int? ?? s['created_ms'] as int?;
      if (start == 0 && !query.containsKey('until')) {
        recent = at ?? 0;
      } else if (diagnostics && at != null && at >= start && at < until) {
        recent = at;
        status = s['status']?.toString() ?? status;
      }
    }
    if (recent == null) continue;
    if (until > now) status = s['status']?.toString() ?? status;
    if (status == 'completed') status = 'succeeded';
    final calls = <String, Map>{};
    for (final event in (s['calls'] as List? ?? []).whereType<Map>()) {
      final at = event['at'] as int;
      if (at >= start && at < until) calls[event['id'].toString()] = event;
    }
    final includeLegacy = legacy && start == 0 && !query.containsKey('until');
    final row = <String, dynamic>{
      'key': sha256
          .convert(utf8.encode('${s['task_id']}:${s['session_id']}'))
          .toString(),
      'at': recent,
      'title': name,
      'state': status,
      'count': includeLegacy ? s['model_calls'] ?? 0 : calls.length,
      if (!incomplete) 'duration_ms': active,
      if (!incomplete) 'waiting_ms': waiting,
      if (incomplete) 'incomplete': true,
      if (status == 'failed' || status == 'error')
        'failure': switch (s['error_type']) {
          'TimeoutException' => 'timeout',
          'SocketException' ||
          'ClientException' ||
          'HttpException' => 'connection',
          'FormatException' => 'format',
          'ModelContextLimitExceeded' => 'size',
          _ => 'unknown',
        },
    };
    for (final side in ['input', 'output']) {
      final totals = calls.values.map((m) => m[side]).whereType<num>();
      if (includeLegacy) {
        row[side] = s['${side}_tokens'];
        row['${side}_samples'] = s['usage_samples'] ?? 0;
      } else if (totals.isNotEmpty) {
        row[side] = totals.reduce((a, b) => a + b);
        row['${side}_samples'] = totals.length;
      }
    }
    if (diagnostics) {
      row['key'] = s['key'];
      row['account'] = s['account'];
      if (title != null) row['learning'] = title;
      if (s['removed'] == true) row['removed'] = true;
      if (calls.isEmpty && s['model_calls'] == null) row.remove('count');
      final applicable =
          until > now ||
          runs.isEmpty ||
          runs.last['end'] != null && runs.last['end'] < until;
      if (!applicable) row.remove('failure');
      row.addAll(usageFacts(row, applicable ? s : {'category': s['category']}));
    }
    list.add(row);
  }
  list.sort((a, b) {
    final order = (b['at'] as int).compareTo(a['at']);
    return order != 0 ? order : (b['key'] as String).compareTo(a['key']);
  });
  final from = cursor == null
      ? 0
      : list.indexWhere((m) => m['key'] == cursor) + 1;
  if (cursor != null && from == 0) throw const FormatException('统计已变化，请刷新');
  final slice = diagnostics ? list : list.skip(from).take(20).toList();
  final states = <String, int>{};
  final totals = <String, num>{};
  for (final row in list) {
    states.update(row['state'], (n) => n + 1, ifAbsent: () => 1);
    for (final field in [
      'count',
      'duration_ms',
      'waiting_ms',
      'input',
      'output',
      'input_samples',
      'output_samples',
    ]) {
      if (row[field] case final num n) totals[field] = (totals[field] ?? 0) + n;
    }
  }
  return {
    'v': 2,
    'tasks': list.length,
    'states': states,
    'options': options,
    'missing': missing,
    'totals': totals,
    'items': slice,
    if (from + slice.length < list.length) 'next': slice.last['key'],
  };
}
