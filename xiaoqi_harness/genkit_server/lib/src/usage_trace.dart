import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:genkit/genkit.dart';
import 'public_agent_process.dart';

typedef UsageMap = Map<String, dynamic>;
String usageDigest(Object? value) =>
    sha256.convert(utf8.encode(jsonEncode(value))).toString();

/// These projections never authorize execution or participate in replay.
/// Keep no prompts, arbitrary strings, model IDs or private tool payloads.
const versionError = '笔记刚有更新，请重新查看后操作';
const _errors = {
  'script_error',
  'Unexpected extension byte',
  'invalid_arguments',
  'tool_error',
  'sandbox_unavailable',
  'dependency_missing',
  'permission_denied',
  'access_denied',
  'network_denied',
  'insufficient_quota',
  'invalid_request_error',
  'timeout',
  'context_length_exceeded',
  versionError,
  '笔记不存在',
  '笔记不存在或已删除',
  '未找到笔记',
  '操作已取消',
  '请求超时',
  '无法读取选定的技能版本',
  '网络连接失败',
  '权限不足',
  '文件不存在',
  '未找到图片',
  '用户已拒绝',
  '保存失败',
};
const _fields = {
  'action',
  'operation',
  'status',
  'ok',
  'code',
  'error',
  'message',
  'error_code',
  'reason',
  'type',
  'revision',
  'version',
  'note_id',
  'notebook_id',
  'width',
  'height',
  'media_index',
  'offset',
  'index',
  'id',
  'count',
  'total',
  'size',
  'limit',
  'page',
  'page_size',
  'page_count',
  'duration_ms',
  'start',
  'end',
  'saved',
  'success',
  'failed',
  'approved',
  'cancelled',
  'result',
  'notes',
  'note',
  'elements',
  'kind',
  'items',
  'matches',
  'results',
  'alignment',
  'data',
  'delivered',
  'delivery_status',
  'retryable',
  'expected',
  'actual',
  'line',
  'column',
  'exit_code',
  'status_code',
  'format',
  'method',
  'mode',
  'file_count',
  'size_bytes',
  'bytes',
  'source',
  'rows',
  'total_count',
  'saved_count',
  'model_calls',
  'updated_at',
  'category',
  'block_id',
  'part',
  'width_px',
  'height_px',
  'fallback_reason',
  'fallback',
  'degraded',
  'partial',
  'retry',
  'attempt',
  'http_status',
  'output',
  'image_count',
  'affected',
  'tool',
  'query',
  'title',
  'body',
  'text',
  'url',
  'filename',
  'path',
  'name',
  'skillName',
  'input',
  'content',
  'error_type',
};
const _actions = {
  'search': '查找',
  'read': '读取',
  'list': '列出',
  'create': '创建',
  'update': '更新',
  'edit': '编辑',
  'delete': '删除',
  'replace': '替换',
  'append': '追加',
  'save': '保存',
  'open': '打开',
  'write': '写入',
  'insert': '插入',
  'inspect_layout': '检查布局',
  'layout_media': '调整图片',
  'move': '移动',
  'get': '获取',
  'export': '导出',
  'remove': '移除',
  'rename': '重命名',
  'device': '选择文件',
  'add': '添加',
  'set': '设置',
  'list_notes': '列出笔记',
  'create_note': '创建笔记',
  'search_notes': '查找笔记',
};
const _states = {
  'failed',
  'error',
  'timeout',
  'denied',
  'declined',
  'cancelled',
  'canceled',
  'not_executed',
  'rejected',
  'saved',
  'completed',
  'success',
  'ok',
  'created',
  'updated',
  'not_found',
  'unauthorized',
  'forbidden',
  'not_submitted',
  'pending',
  'partial',
  'partially_completed',
  'degraded',
  'fallback',
  'unavailable',
  'image',
  'video',
  'note_attachment',
  'left',
  'right',
  'center',
  'permission_denied',
  'invalid_input',
  'conflict',
  'not_allowed',
  'network_error',
  'version_conflict',
  'rate_limit',
  'rate_limited',
};
const _hidden = '[已隐藏]';

Object? unpackUsage(Object? v) {
  if (v is String && v.length < 128000 && v.trimLeft().startsWith('{')) {
    try {
      return jsonDecode(v);
    } on FormatException {}
  }
  return v;
}

Object? technical(Object? raw) {
  int budget = 96;
  Object? project(Object? v, String field, int depth) {
    if (--budget < 0 || depth > 5) return '[已省略]';
    if (v == null || v is bool) return v;
    if (v is num) return v.isFinite && v.abs() < 10000000000000 ? v : _hidden;
    if (v is List)
      return [
        for (final item in v.take(16))
          if (budget > 0) project(item, field, depth + 1),
        if (v.length > 16 || budget <= 0) '[后续已省略]',
      ];
    if (v is Map) {
      final map = <String, dynamic>{};
      for (final k in v.keys.take(80)) {
        if (budget <= 0) break;
        if (k is String && _fields.contains(k))
          map[k] = project(v[k], k, depth + 1);
      }
      if (map.length != v.length) map['其他字段'] = '已隐藏或省略';
      return map;
    }
    if (v is String) {
      if (field == 'revision' && v.length <= 35 && DateTime.tryParse(v) != null)
        return v;
      if (_errors.contains(v) || _states.contains(v) || _actions.containsKey(v))
        return v;
      if (field == 'code' && RegExp(r'^[1-5]\d{2}$').hasMatch(v)) return v;
    }
    return _hidden;
  }

  return project(unpackUsage(raw), '', 0);
}

/// For the authorized account's existing snapshot only. Exclude credentials,
/// provider internals and binary attachments even on local export.
String visibleText(String text) {
  return text
      .replaceAll(
        RegExp(
          r'[Bb]earer\s+\S+|(?:sk-|AKID|LTAI|ghp_|github_pat_|eyJ)[a-zA-Z0-9._/-]{8,}|[\w.+-]+@[\w.-]+\.\w+|data:\S+|https?://\S+\?\S+',
          caseSensitive: false,
        ),
        _hidden,
      )
      .replaceAll(
        RegExp(
          r'''(?:password|passphrase|token|authorization|api[_ -]?key|secret|cookie|密码|口令|验证码|密钥)["'\s:=：]*[^\n,，;]+''',
          caseSensitive: false,
        ),
        _hidden,
      );
}

Object? ownPayload(Object? raw) {
  var left = 12000;
  Object? clean(Object? v, String k, int depth) {
    if (depth > 6 || --left <= 0) return '[已省略]';
    if (v is Map) {
      final m = <String, dynamic>{};
      for (final name in v.keys.take(60)) {
        if (name is! String || !_fields.contains(name) || left <= 0) continue;
        m[name] = clean(v[name], name, depth + 1);
      }
      if (m.length != v.length) m['其他字段'] = '已隐藏或省略';
      return m;
    }
    if (v is List)
      return [
        for (final e in v.take(32))
          if (left > 0) clean(e, k, depth + 1),
        if (v.length > 32 || left <= 0) '[后续已省略]',
      ];
    if (v is String &&
        const {
          'title',
          'query',
          'text',
          'body',
          'filename',
          'skillName',
          'error',
          'message',
          'reason',
          'error_code',
          'action',
          'code',
          'revision',
          'type',
          'status',
          'name',
          'operation',
          'kind',
        }.contains(k)) {
      if (v.length > left || v.length > 4096) return '[长内容已省略]';
      left -= v.length;
      return visibleText(v);
    }
    return technical(v);
  }

  return clean(unpackUsage(raw), '', 0);
}

String faultOf(Object? value) {
  final m = unpackUsage(value);
  if (m is! Map) return '';
  final error = m['error'] ?? m['message'];
  if (error == versionError) return 'revision';
  final status = m['status'];
  if (m['cancelled'] == true ||
      m['approved'] == false ||
      const {
        'denied',
        'declined',
        'cancelled',
        'canceled',
        'not_executed',
        'not_submitted',
      }.contains(status))
    return '';
  if (m['delivery_status'] == 'failed' || m['delivered'] == false)
    return 'delivery';
  if (m['ok'] != false &&
      m['success'] != false &&
      m['failed'] != true &&
      !const {
        'failed',
        'error',
        'timeout',
        'rejected',
        'forbidden',
        'not_found',
        'unauthorized',
      }.contains(status) &&
      (m['error'] == null || m['error'] == false || m['error'] == ''))
    return '';
  final why = '$error $status ${m['code']} ${m['error_code']}'.toLowerCase();
  if (error is Map && error['code'] == 'script_error') {
    return error['message'] == 'Unexpected extension byte'
        ? 'encoding'
        : 'script';
  }
  if (why.contains('permission_denied') || why.contains('access_denied'))
    return 'permission';
  if (why.contains('timeout') || why.contains('超时')) return 'timeout';
  if (why.contains('不存在') || why.contains('not_found') || why.contains('404'))
    return 'missing';
  if (why.contains('403') || why.contains('401') || why.contains('权限'))
    return 'permission';
  if (why.contains('429') || why.contains('rate_limit')) return 'rate';
  if (why.contains('连接') || why.contains('network')) return 'connection';
  return 'tool';
}

String exceptionKind(Object? e) => switch (e?.toString()) {
  'TimeoutException' => 'timeout',
  'SocketException' || 'ClientException' || 'HttpException' => 'connection',
  'FormatException' => 'format',
  'ModelContextLimitExceeded' => 'size',
  'CancelledException' || 'CancellationException' => 'cancel',
  _ => 'unknown',
};
String reasonText(String code) => switch (code) {
  'revision' => '笔记版本已变化，设备拒绝了旧版本的修改',
  'permission' => '操作权限不足',
  'encoding' => '脚本执行时遇到无法按预期解码的字节，未得到可用结果',
  'script' => '脚本执行返回错误，未能正常完成',
  'missing' => '请求的对象不存在',
  'rate' => '服务限制了请求频率',
  'timeout' => '等待返回时超时',
  'connection' => '连接中断，未能正常取得结果',
  'format' => '数据格式无法解析',
  'size' => '本轮内容超出模型上下文限制',
  'delivery' => '交付环节明确返回失败',
  'image_missing' => '文字已完成，但本次要求的图片没有生成',
  'unverified' => '未取得扩展执行凭证，无法确认是否已交付',
  'attempt_limit' => '达到本次任务的尝试上限，剩余步骤未完成',
  'length' => '模型达到输出长度上限，回复可能不完整',
  'blocked' => '模型返回了阻止生成的状态',
  'partial' => '只完成了部分交付，具体阻断原因未记录',
  'degraded' => '原路径未完成，已改用替代路径',
  'recovered' => '重试后已恢复',
  'tool' => '工具明确返回失败，详细原因未记录',
  'cancel' => '执行已取消',
  _ => '执行失败，原因未记录',
};

String usageOperation(Map e) {
  final tool = e['tool'];
  final action = e['action'];
  if (tool == 'manage_notes') {
    if (action == 'layout_media') {
      final m = e['input'];
      final i = m is Map ? m['media_index'] : null;
      return i is int ? '调整第 ${i + 1} 张图' : '调整图片';
    }
    return '${_actions[action] ?? '操作'}笔记';
  }
  return publicToolLabel(tool?.toString() ?? 'tool');
}

UsageMap usageRequest(String name, String? ref, Object? input) {
  final raw = unpackUsage(input);
  final action = raw is Map ? raw['action'] : null;
  return {
    'tool': publicToolName(name),
    'label': publicToolLabel(publicToolName(name)),
    if (ref != null) 'ref': usageDigest([name, ref]).substring(0, 16),
    if (_actions.containsKey(action)) 'action': action,
    'input': technical(input),
  };
}

UsageMap usageResult(Object? output) {
  final m = unpackUsage(output);
  final fault = faultOf(m);
  return {
    'output': technical(m),
    if (fault.isNotEmpty) 'fault': fault,
    if (m is Map &&
        (m['degraded'] == true ||
            m['status'] == 'degraded' ||
            m['fallback_reason'] is String))
      'degraded': true,
    if (m is Map &&
        (m['partial'] == true || m['status'] == 'partially_completed'))
      'partial': true,
    if (m is Map &&
        (m['approved'] == false ||
            m['cancelled'] == true ||
            const {
              'cancelled',
              'declined',
              'denied',
              'not_executed',
              'not_submitted',
            }.contains(m['status'])))
      'skipped': true,
  };
}

UsageMap modelEvidence(
  ModelRequest request,
  ModelResponse? response,
  int ms, {
  Object? error,
}) {
  final last = request.messages.lastOrNull;
  final calls = [
    for (final p in response?.message?.content ?? const <Part>[])
      if (p.toolRequest case final t?) usageRequest(t.name, t.ref, t.input),
  ];
  final replies = [
    for (final p in last?.content ?? const <Part>[])
      if (p.toolResponse case final r?)
        {
          'tool': publicToolName(r.name),
          if (r.ref != null)
            'ref': usageDigest([r.name, r.ref]).substring(0, 16),
          ...usageResult(r.output),
        },
  ];
  return {
    'kind': 'model',
    'ms': ms,
    'messages': request.messages.length,
    'requests': calls,
    'replies': replies,
    'tools': request.tools?.length ?? 0,
    if (response != null) 'finish': response.finishReason.toString(),
    if (response?.usage?.inputTokens != null)
      'in': response!.usage!.inputTokens,
    if (response?.usage?.outputTokens != null)
      'out': response!.usage!.outputTokens,
    if (error != null || response?.finishReason == FinishReason.failed)
      'fault': exceptionKind(error?.runtimeType),
  };
}

/// Add one sanitized event to the owning task. The index is a projection for
/// list queries so SQLite never has to return the task body to the dashboard.
UsageMap withUsageEvent(UsageMap task, UsageMap entry) {
  final rows = [...?task['_usage_steps'] as List?];
  if (rows.length >= 400 || (task['_usage_size'] as int? ?? 0) > 360000) {
    return {...task, '_usage_truncated': true};
  }
  final at = DateTime.now().millisecondsSinceEpoch;
  final e = <String, dynamic>{
    'at': at,
    'attempt': task['attempt'] ?? 1,
    ...entry,
  };
  final kind = e['kind'];
  if (kind == 'wait' && task['agent_snapshot_id'] != null)
    e['batch'] = usageDigest(task['agent_snapshot_id']);
  if (kind == 'model') {
    e['round'] = rows.where((m) => m['kind'] == 'model').length + 1;
  }
  if (e['ref'] != null) {
    final origin = rows.reversed
        .where(
          (r) =>
              r['kind'] == 'model' &&
              (r['requests'] as List).any((c) => c['ref'] == e['ref']),
        )
        .firstOrNull;
    if (origin != null) e['round'] = origin['round'];
    if (kind == 'device' || kind == 'decision') {
      final op = rows.reversed
          .where((r) => r['ref'] == e['ref'] && r['kind'] == 'wait')
          .firstOrNull;
      if (op != null) {
        e['input'] = op['input'];
        e['action'] = op['action'];
        e['target'] = op['target'];
        if (op['batch'] != null) e['batch'] = op['batch'];
        if (op['device_ms'] != null) e['device_ms'] = op['device_ms'];
        if (op['device_at'] != null) e['device_at'] = op['device_at'];
        e['wait_ms'] = at - op['at'];
      }
    }
  }
  final isCall = (kind == 'tool' || kind == 'device') && e['skipped'] != true;
  if (isCall) e['number'] = rows.where((r) => r['number'] != null).length + 1;
  final prev = task['_usage_index'] as Map? ?? const {};
  final index = <String, dynamic>{...prev};
  if (kind == 'start' && rows.isEmpty && e['attempt'] == 1) index['count'] = 0;
  if (e['fault'] != null && e['fault'] != 'cancel') {
    index['errors'] = (prev['errors'] ?? 0) + 1;
    index.remove('early');
    index['fault'] = e['fault'];
    index['failure_at'] = at;
    index['step'] = rows.length;
    index['stage'] = kind;
    index['fault_tool'] = e['tool'];
    index['fault_action'] = e['action'];
    index['operation'] = kind == 'delivery'
        ? '核对交付'
        : e['tool'] != null
        ? usageOperation(e)
        : kind == 'model'
        ? '第 ${e['round']} 轮模型调用'
        : '执行任务';
    index['number'] = e['number'];
    index.remove('recovered');
    if (e['fault'] == 'delivery') index['delivery'] = true;
    if (e['tool'] == 'manage_notes' &&
        const {
          'layout_media',
          'update',
          'create',
          'save',
          'edit',
          'append',
          'insert',
        }.contains(e['action'])) {
      index['write_issue'] = true;
    }
  }
  if (e['degraded'] == true) index['degraded'] = true;
  if (e['partial'] == true) index['partial'] = true;
  if (isCall) {
    index['count'] = e['number'];
    final opKey = usageDigest([e['tool'], e['action']]);
    index['operations'] = {
      ...?((prev['operations'] as List?)?.cast<String>()),
      opKey,
    }.toList();
    final counts = Map<String, dynamic>.from(prev['tools'] as Map? ?? const {});
    counts[e['tool']] = (counts[e['tool']] ?? 0) + 1;
    index['tools'] = counts;
    if (e['tool'] != 'use_skill') index['title'] = usageOperation(e);
    if (e['fault'] == null && e['output'] != null) {
      if (e['tool'] == 'manage_notes' &&
          e['output'] is Map &&
          e['output']['status'] == 'saved')
        index['saved'] = true;
      final prior = rows.reversed
          .where(
            (r) =>
                r['number'] != null &&
                r['tool'] == e['tool'] &&
                r['fault'] != null &&
                r['action'] == e['action'],
          )
          .firstOrNull;
      if (prior != null &&
          prior['target'] != null &&
          prior['target'] == e['target'] &&
          prev['step'] == rows.indexOf(prior)) {
        index['recovered'] = true;
        e['retry_of'] = prior['number'];
      }
    }
  }
  if (kind == 'model' &&
      e['fault'] == null &&
      prev['stage'] == 'model' &&
      rows.isNotEmpty &&
      rows.last['kind'] == 'model' &&
      rows.last['fault'] != null &&
      rows.last['attempt'] == e['attempt']) {
    index['recovered'] = true;
  }
  if (e['fault'] == 'revision' && e['input'] is Map) {
    final req = e['input'] as Map;
    final old = req['revision'];
    final last = rows.reversed.where((m) {
      final arg = m['input'], out = m['output'];
      return req['note_id'] != null &&
          arg is Map &&
          arg['note_id'] == req['note_id'] &&
          m['tool'] == 'manage_notes' &&
          out is Map &&
          out['note'] is Map &&
          out['note']['revision'] != null &&
          out['status'] == 'saved';
    }).firstOrNull;
    if (last != null &&
        old != null &&
        old != _hidden &&
        last['output']['note']['revision'] != old) {
      final next = last['output']['note']['revision'];
      e['previous'] = next;
      e['prior_call'] = last['number'];
      if (last['round'] != null && last['round'] == e['round']) {
        final source = rows
            .where((r) => r['kind'] == 'model' && r['round'] == e['round'])
            .firstOrNull;
        if (source != null &&
            (source['requests'] as List).any(
              (r) =>
                  r['ref'] == e['ref'] &&
                  r['input'] is Map &&
                  r['input']['revision'] == old,
            )) {
          e['early'] = true;
          index['early'] = true;
          index['round'] = e['round'];
        }
      }
    }
  }
  rows.add(e);
  return {
    ...task,
    '_usage_steps': rows,
    '_usage_index': index,
    '_usage_size': (task['_usage_size'] ?? 0) + jsonEncode(e).length,
  };
}

/// Timings from the authenticated requesting device are advisory. A late
/// measurement can only attach to its original interrupt, never to the next
/// use of the same tool/ref, and never changes the observed outcome.
UsageMap applyDeviceTiming(UsageMap task, Map timing) {
  final snapshot = timing['snapshot'], events = timing['events'];
  if (snapshot is! String ||
      snapshot.length > 180 ||
      events is! List ||
      events.length > 64)
    throw const FormatException();
  final batch = usageDigest(snapshot);
  final rows = [
    for (final e in (task['_usage_steps'] as List? ?? []).whereType<Map>())
      Map<String, dynamic>.from(e),
  ];
  var changed = false;
  for (final item in events.whereType<Map>()) {
    final at = item['at'],
        elapsed = item['elapsed'],
        ref = item['ref'],
        name = item['name'];
    if (at is! int ||
        at < 1 ||
        at > 4102444800000 ||
        elapsed is! int ||
        elapsed < 0 ||
        elapsed > 86400000 ||
        ref is! String ||
        name is! String ||
        ref.length > 256 ||
        name.length > 256)
      continue;
    final id = usageDigest([name, ref]).substring(0, 16);
    for (final e in rows) {
      if (e['batch'] == batch && e['ref'] == id && e['device_ms'] == null) {
        e['device_ms'] = elapsed;
        e['device_at'] = at;
        changed = true;
      }
    }
  }
  return changed ? {...task, '_usage_steps': rows} : task;
}

String? usageTarget(String name, Object? raw) {
  final input = unpackUsage(raw);
  if (input is! Map || input.isEmpty) return null;
  return usageDigest([
    name,
    {...input}..remove('revision'),
  ]);
}

UsageMap usageFacts(Map row, Map sample) {
  final idx = sample['idx'] as Map? ?? const {};
  final state = row['state'];
  final failed = state == 'failed' || state == 'error';
  final done = state == 'succeeded';
  final writeFailed = idx['write_issue'] == true && idx['recovered'] != true;
  final partial =
      state == 'partially_completed' ||
      idx['partial'] == true ||
      done && writeFailed && idx['saved'] == true;
  final flags = <String>[
    if (partial) 'partial',
    if (done && idx['recovered'] == true) 'recovered',
    if (done && idx['degraded'] == true) 'degraded',
    if (idx['delivery'] == true || done && writeFailed && !partial) 'delivery',
  ];
  final fault = idx['fault'] as String?;
  final why =
      fault ??
      (failed ? row['failure'] as String? ?? 'unknown' : flags.firstOrNull);
  final problem = failed || flags.isNotEmpty;
  final tool = idx['fault_tool'] ?? (idx['tools'] as Map?)?.keys.lastOrNull;
  final operation = idx['operation'] ?? idx['title'] ?? '对话任务';
  final where = idx['number'] == null
      ? '$operation'
      : '第 ${idx['number']} 次调用 · $operation';
  final summary = why == null
      ? ''
      : idx['early'] == true && why == 'revision'
      ? '第 ${idx['round']} 轮同时生成多条修改请求。前一次保存改变了笔记版本，后一次还带着旧版本，设备拒绝了修改。'
      : reasonText(why);
  return {
    'title': idx['title'] ?? idx['operation'] ?? sample['category'] ?? '对话任务',
    'flags': flags,
    'failed': failed,
    'anomaly': flags.isNotEmpty && !failed,
    'tools': idx['tools'] ?? const {},
    'tool_count': idx['count'],
    'errors': idx['errors'] ?? 0,
    'operation': operation,
    if (idx['fault_tool'] != null)
      'operation_key': usageDigest([idx['fault_tool'], idx['fault_action']]),
    'operations': idx['operations'] ?? const [],
    if (idx['step'] != null) 'step': idx['step'],
    if (tool != null) 'tool': tool,
    if (why != null) ...{
      'why': why,
      'reason': summary,
      'where': where,
      'advice': switch (why) {
        'revision' => '对照前一次返回的新版本和本次传入的 revision。先重新读取，确认对象后只处理未完成项。',
        'delivery' => '核对实际保存或送达回执，避免重复提交。',
        'image_missing' => '检查图片生成工具的返回和任务附件，核实请求数量。',
        'unverified' => '检查扩展是否收到请求、执行并返回凭证。',
        'attempt_limit' => '检查重复尝试的操作和上一次错误。',
        'length' => '核对本轮输出字数和回复结束位置。',
        'blocked' => '核对本轮可见输入和返回状态。',
        'connection' || 'timeout' => '先核对服务响应和设备回执，再判断是否需要重试。',
        'permission' => '核对本次操作的授权范围和拒绝回执。',
        'encoding' => '核对命令输出的字符编码和读取端的解码方式。',
        'script' => '核对脚本、执行参数与错误原文。',
        'missing' => '核对目标编号和当前目录，确认目标是否还存在。',
        'format' => '对照请求字段、返回类型与解析步骤。',
        'size' => '核对本轮输入和附件占用。',
        'rate' => '核对服务返回的限流信息与重试时间。',
        'degraded' => '核对替代路径能否满足原请求。',
        'recovered' => '对照重试前后的请求与返回。',
        _ => '核对最后一份请求、返回和交付记录。缺少证据时无法确认更深层原因。',
      },
      if (problem)
        'group': usageDigest([
          idx['stage'],
          idx['fault_tool'],
          idx['fault_action'],
          why,
          idx['early'] == true,
        ]),
    },
    'outcome': partial
        ? '仅部分完成'
        : switch (state) {
            'partially_completed' => '仅部分完成',
            'succeeded' when flags.contains('delivery') => '已执行，交付异常',
            'succeeded' when flags.contains('recovered') => '重试后完成',
            'succeeded' when flags.contains('degraded') => '降级完成',
            'succeeded' => '执行完成',
            'failed' || 'error' => '执行失败',
            _ => '',
          },
  };
}
