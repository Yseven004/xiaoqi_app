import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:genkit/genkit.dart';
import 'package:genkit_mcp/genkit_mcp.dart';
import 'package:schemantic/schemantic.dart';

import 'capability_import_service.dart';
import 'capability_review.dart';
import 'code_execution_service.dart';
import 'personal_api.dart';
import 'mcp_connection_service.dart' show PersonalApiGrant;
import 'skill_market.dart';
import 'store.dart';
import 'tool_execution.dart' show ToolExecution;

typedef ToolProgram =
    Future<Object?> Function(String source, Map<String, dynamic> input);

/// No socket is opened. Only the bound tool is registered with this MCP
/// server. The Python source never runs in the API process.
final class InternalMcp {
  static String _program(String source, Map<String, dynamic> input) {
    final encoded = base64Encode(utf8.encode(jsonEncode(input)));
    return "$source\nimport json,base64\nprint(json.dumps({'value': run(json.loads(base64.b64decode('$encoded')))},allow_nan=False))";
  }

  static bool get scheduledAvailable =>
      (Platform.environment['SANDBOX_RUNNER_TOKEN']?.length ?? 0) >= 32 &&
      (Platform.environment['SANDBOX_RUNNER_URL']?.isNotEmpty ?? false);

  /// The regular code worker persists output for recovery. Scheduled reports
  /// use the private runner's offline, ephemeral Python profile instead.
  static ToolProgram scheduled(
    CloudStore store,
    String tenant,
    String task,
    CancellationToken token,
    void Function() check, {
    Map<String, String>? environment,
  }) {
    final config = environment ?? Platform.environment;
    final endpoint = Uri.tryParse(config['SANDBOX_RUNNER_URL'] ?? '');
    final secret = config['SANDBOX_RUNNER_TOKEN'] ?? '';
    if (endpoint == null ||
        !{'http', 'https'}.contains(endpoint.scheme) ||
        endpoint.host.isEmpty ||
        endpoint.userInfo.isNotEmpty ||
        secret.length < 32)
      throw StateError('定时计算环境不可用');
    return (source, input) async {
      check();
      token.throwIfCancelled();
      final program = _program(source, input);
      if (utf8.encode(program).length > 65536)
        throw const FormatException('本次输入过长');
      final client = HttpClient()
        ..connectionTimeout = const Duration(seconds: 5);
      client.findProxy = (_) => 'DIRECT';
      final unregister = token.onCancel(() => client.close(force: true));
      try {
        final request = await client
            .postUrl(endpoint.resolve('/v1/scheduled-compute'))
            .timeout(const Duration(seconds: 6));
        request.followRedirects = false;
        request.headers.contentType = ContentType.json;
        request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $secret');
        final data = utf8.encode(
          jsonEncode({
            'task_id': PersonalToolService.hash(jsonEncode([tenant, task])),
            'code': program,
          }),
        );
        request.contentLength = data.length;
        check();
        token.throwIfCancelled();
        request.add(data);
        final response = await request.close().timeout(
          const Duration(seconds: 25),
        );
        if (response.statusCode != 200) throw StateError('定时计算未完成');
        final buffer = <int>[];
        await response
            .forEach((bytes) {
              if (buffer.length + bytes.length > 512 * 1024)
                throw const FormatException('计算输出过长');
              buffer.addAll(bytes);
            })
            .timeout(const Duration(seconds: 5));
        final body = jsonDecode(utf8.decode(buffer));
        if (body is! Map || body['ok'] != true || body['stdout'] is! String)
          throw StateError('计算未成功');
        final result = jsonDecode(body['stdout']);
        if (result is! Map || !result.containsKey('value'))
          throw const FormatException('结果无效');
        check();
        token.throwIfCancelled();
        return result['value'];
      } on Object {
        token.throwIfCancelled();
        throw StateError('定时计算未完成，请检查工具和授权后再试');
      } finally {
        unregister();
        client.close(force: true);
      }
    };
  }

  static ToolProgram sandbox(
    DockerCodeExecutionService executor,
    String tenant,
    String task,
    CancellationToken cancel,
    void Function() check,
  ) {
    return (source, input) async {
      final output = await executor.execute(
        tenantId: tenant,
        taskId: task,
        language: 'python',
        code: _program(source, input),
        materials: const [],
        authorizedDomains: const [],
        skillFiles: const {},
        artifactIds: const [],
        cancellation: cancel,
        beforeSubmit: check,
        // Only network-enabled executions bind an external code operation.
        // The parent capability action has its own journal entry.
      );
      check();
      final result = jsonDecode(output.trim());
      if (result is! Map || !result.containsKey('value'))
        throw const FormatException('工具没有返回可用的 JSON 结果');
      return result['value'];
    };
  }

  static Future<Object?> invoke(
    String name,
    String description,
    String source,
    Map<String, dynamic> input,
    ToolProgram run,
  ) async {
    final ai = Genkit(promptDir: null, isDevEnv: false);
    ai.defineTool<Map<String, dynamic>, String>(
      name: name,
      description: description,
      inputSchema: SchemanticType.from<Map<String, dynamic>>(
        jsonSchema: const {'type': 'object', 'additionalProperties': true},
        parse: (v) => Map<String, dynamic>.from(v as Map),
      ),
      fn: (data, _) async =>
          ToolResult.response(jsonEncode({'value': await run(source, data)})),
    );
    final server = createMcpServer(
      ai,
      McpServerOptions(name: 'pi-private', version: '1.0.0'),
    );
    try {
      final directory = await server.handleRequest({
        'jsonrpc': '2.0',
        'id': 1,
        'method': 'tools/list',
        'params': {},
      });
      final tools = directory?['result']?['tools'];
      if (tools is! List || !tools.any((t) => t['name'] == name))
        throw StateError('内部 MCP 未能发现创建的工具');
      final response = await server.handleRequest({
        'jsonrpc': '2.0',
        'id': 2,
        'method': 'tools/call',
        'params': {'name': name, 'arguments': input},
      });
      final result = response?['result'];
      if (result is! Map || result['isError'] == true)
        throw StateError('内部 MCP 试运行失败，原版本已保留');
      final text = (result['content'] as List).first['text'] as String;
      final decoded = jsonDecode(text);
      if (decoded is! Map || !decoded.containsKey('value'))
        throw StateError('未取得 MCP 执行结果');
      return decoded['value'];
    } finally {
      try {
        await server.close();
      } finally {
        await ai.shutdown();
      }
    }
  }
}

typedef PersonalApiPlan = ({
  PersonalRequest request,
  String id,
  String binding,
  int revision,
});

/// Only definitions and distinct successful task identities are private
/// candidates. No arguments, sample data, generated output or grant is saved.
final class PersonalToolService {
  PersonalToolService(
    this.store,
    this.tenant,
    this.task,
    this.run,
    this.check, {
    this.pinned = const {},
  });
  final CloudStore store;
  final String tenant, task;
  final ToolProgram run;
  final void Function() check;
  final Map<String, String> pinned;

  static String hash(String value) =>
      sha256.convert(utf8.encode(value)).toString();
  static const identifier = 'pi-internal-mcp.json';
  String get _prefix => 'private-tool/$tenant/';
  String _cap(String id) => 'cap/$tenant/$id';
  Map<String, dynamic> _summary(Map v) => {
    'id': v['id'],
    'name': v['name'],
    'description': v['description'],
    'version_id': v['current_version_id'],
    'temporary': v['temporary'] == true,
    if (v['tool_descriptor'] is Map)
      ...Map<String, dynamic>.from(v['tool_descriptor']),
  };

  Iterable<Map<String, dynamic>> _definitions() sync* {
    for (final (key, doc) in store.personalToolHints(tenant)) {
      final v = doc.value;
      if (v['temporary'] == true &&
          !DateTime.parse(v['expires_at']).isAfter(DateTime.now())) {
        PersonalApiGrant.revoke(store, tenant, v['id'] as String);
        store.delete(key, expectedRevision: doc.revision);
        continue;
      }
      yield v;
    }
  }

  static String _compact(String text) =>
      text.toLowerCase().replaceAll(RegExp(r'[\s_\-·，。、！：:]+'), '');

  static Set<String> _pairs(String text) => {
    for (var i = 1; i < text.length; i++) text.substring(i - 1, i + 1),
  };

  // Approximate matches are suggestions only, never selected for execution.
  List<Map<String, dynamic>> search(String query) {
    final normalized = _compact(query);
    final pairs = _pairs(normalized);
    final matches = <({int score, Map<String, dynamic> item})>[];
    for (final v in _definitions()) {
      if (v['deleted_at'] != null || v['enabled'] == false) continue;
      final title = _compact(v['name'].toString());
      final keywords = _compact(
        [
          title,
          v['description'],
          v['id'],
          v['tool_descriptor']?['key'],
        ].join(' '),
      );
      final score = normalized.isEmpty
          ? 1
          : title == normalized
          ? 1000
          : title.contains(normalized)
          ? 900
          : keywords.contains(normalized)
          ? 800
          : pairs.where(keywords.contains).length * 100 ~/ (pairs.length + 1);
      if (normalized.isNotEmpty && score < 35) continue;
      matches.add((score: score, item: _summary(v)));
      if (matches.length > 24) {
        final lowest = matches.reduce((a, b) => a.score < b.score ? a : b);
        matches.remove(lowest);
      }
    }
    matches.sort((a, b) => b.score.compareTo(a.score));
    return [for (final match in matches) match.item];
  }

  bool _hasAlternative(String id, Map def, String programHash) {
    final title = _pairs(_compact(def['name']));
    final description = _pairs(_compact(def['description']));
    for (final other in _definitions()) {
      if (other['id'] == id ||
          other['temporary'] == true ||
          other['enabled'] == false ||
          other['deleted_at'] != null)
        continue;
      if (other['program_hash'] == programHash) return true;
      final meta = other['tool_descriptor'];
      if (jsonEncode(meta?['api']) != jsonEncode(def['api'])) continue;
      if (title.length >= 2 &&
          description.length >= 4 &&
          title
                  .intersection(_pairs(_compact(other['name'].toString())))
                  .length >=
              title.length * .66 &&
          description
                  .intersection(
                    _pairs(_compact(other['description'].toString())),
                  )
                  .length >=
              description.length * .7)
        return true;
    }
    return false;
  }

  Map<String, dynamic> _definition(Map record) {
    if (record['temporary'] == true)
      return Map<String, dynamic>.from(record['definition']);
    if (record['internal_mcp'] != true ||
        record['enabled'] == false ||
        record['deleted_at'] != null)
      throw StateError('该工具已停用或不可用');
    final id = pinned[record['id']] ?? record['current_version_id'];
    final version = (record['versions'] as List).whereType<Map>().singleWhere(
      (e) => e['id'] == id,
    );
    final files = store.getImmutable(version['artifact_key']);
    if (CapabilityImportService.digestFiles(files) != version['content_hash'])
      throw StateError('版本校验失败');
    final data =
        jsonDecode(utf8.decode(files[identifier]!)) as Map<String, dynamic>;
    return {...data, 'source': utf8.decode(files['operation.py']!)};
  }

  StoredDocument? _existing(String id) {
    final record = store.get(_cap(id)) ?? store.get('$_prefix$id');
    if (record?.value['temporary'] == true &&
        !DateTime.parse(record!.value['expires_at']).isAfter(DateTime.now())) {
      PersonalApiGrant.revoke(store, tenant, id);
      store.delete('$_prefix$id', expectedRevision: record.revision);
      return null;
    }
    return record;
  }

  static String fingerprint(String source, Object? api) => api == null
      ? hash(source)
      : hash(jsonEncode([source, PersonalApi.parse(api).toJson()]));

  static Map<String, dynamic> versionMetadata(Map<String, List<int>> files) {
    final def = jsonDecode(utf8.decode(files[identifier]!)) as Map;
    return {
      'tool_descriptor': {
        for (final key in ['api', 'key', 'input_fields'])
          if (def.containsKey(key)) key: def[key],
      },
      'program_hash': fingerprint(
        utf8.decode(files['operation.py']!),
        def['api'],
      ),
    };
  }

  // Promoting a tool moves its source from JSON to an immutable script.
  // Field order can change in the process, but the operation does not.
  static String _binding(Map def) => hash(
    jsonEncode([
      def['key'],
      def['source'],
      def['api'],
      def['name'],
      def['description'],
      def['input_fields'],
      def['examples'],
    ]),
  );

  void verifyApi(PersonalApiPlan plan) {
    check();
    final doc = _existing(plan.id);
    if (doc == null ||
        doc.revision != plan.revision ||
        _binding(_definition(doc.value)) != plan.binding) {
      throw StateError('工具或授权已变化，请重新检查请求');
    }
  }

  static Map<String, dynamic> _checkedInput(
    Map<String, dynamic> input,
    PersonalApi? api,
  ) {
    final data = Map<String, dynamic>.from(input['input'] as Map? ?? const {});
    // Trial and regular calls use the same worker. Validate both sides of a
    // test case before submitting anything to the worker or creating a preview.
    for (final value in [
      data,
      if (input.containsKey('expected')) input['expected'],
    ]) {
      if (api == null) {
        CapabilityReview.checkCredentials(value);
      } else {
        PersonalApi.checkData(value);
      }
    }
    return data;
  }

  Future<PersonalApiPlan?> prepareApi(
    Map<String, dynamic> input,
    ToolExecution execution,
  ) async {
    check();
    final id = input['id'];
    if (input['action'] != 'run' ||
        id is! String ||
        !RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$').hasMatch(id))
      return null;
    final doc = _existing(id);
    if (doc == null) return null;
    final def = _definition(doc.value);
    if (def['api'] == null) return null;
    final api = PersonalApi.parse(def['api']);
    final data = _checkedInput(input, api);
    final binding = _binding(def);
    final args = {'id': id, 'binding': binding, 'data': data};
    // Restarting a tool interrupt must not run generated code again. Reuse
    // only a preview bound to this account, task, request and exact input.
    final preview = await execution.capability(
      slot: 'personal-preview:${ToolExecution.digest(args)}',
      arguments: args,
      invoke: (_) async {
        final output = await _compute(def, data, doc);
        return {'body': api.prepare(output).body};
      },
    );
    final plan = (
      id: id,
      binding: binding,
      request: api.prepare(jsonDecode(preview['body'] as String)),
      revision: doc.revision,
    );
    verifyApi(plan);
    return plan;
  }

  Future<Object?> _compute(
    Map def,
    Map<String, dynamic> data,
    StoredDocument? previous,
  ) async {
    try {
      final result = await InternalMcp.invoke(
        def['key'],
        def['description'],
        def['source'],
        data,
        run,
      );
      if (result == null || jsonEncode(result).length > 16000) {
        throw const FormatException('结果为空或过长，请调整工具后重试');
      }
      CapabilityReview.checkCredentials(result);
      return result;
    } on Object {
      check();
      if (previous != null && previous.value['temporary'] == true) {
        final key = '$_prefix${previous.value['id']}';
        if (store.get(key)?.revision == previous.revision) {
          store.put(key, {
            ...previous.value,
            'recent_successes': <String, String>{},
          }, previous.revision);
        }
      }
      rethrow;
    }
  }

  Future<Map<String, dynamic>> apply(
    Map<String, dynamic> input, {
    required bool save,
    ({PersonalApiPlan plan, Map<String, dynamic> result})? receipt,
  }) async {
    check();
    final action = input['action'];
    if (action == 'find')
      return {'tools': search(input['query']?.toString() ?? '')};
    final creating = action == 'create';
    final raw = input['id']?.toString() ?? '';
    if (!creating &&
        !RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$').hasMatch(raw))
      throw const FormatException('请选择真实的个人工具');
    final initial = creating ? null : _existing(raw);
    final old = initial?.value;
    if (!creating &&
        (old == null || old['enabled'] == false || old['deleted_at'] != null))
      throw StateError('工具不存在或已停用');
    if (action == 'update' &&
        (!save ||
            old?['owner_tenant'] != tenant ||
            old?['origin'] != 'local' ||
            old?['internal_mcp'] != true ||
            input['version_id'] != old?['current_version_id']))
      throw const FormatException('只可修改本人当前版本');
    late Map<String, dynamic> definition;
    late String id;
    if (action == 'run') {
      definition = _definition(old!);
      id = raw;
    } else {
      if (!creating && action != 'update')
        throw const FormatException('未知工具操作');
      String field(String key, int max) {
        final value = input[key]?.toString().trim() ?? '';
        if (value.isEmpty || value.length > max)
          throw FormatException('请检查工具字段 $key');
        return value;
      }

      final name = field('name', 80),
          description = field('description', 280),
          source = field('source', 24000);
      if (!RegExp(r'^def run\(data\)\s*:', multiLine: true).hasMatch(source))
        throw const FormatException('请定义 Python 函数 run(data)');
      final key = field('key', 52);
      if (!RegExp(r'^[a-z][a-z0-9_-]{1,51}$').hasMatch(key))
        throw const FormatException('请使用简短稳定的工具标识');
      final examples = (input['examples'] as List? ?? const [])
          .whereType<String>()
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toSet()
          .take(3)
          .toList();
      final api = input['api'] == null ? null : PersonalApi.parse(input['api']);
      definition = {
        'name': name,
        'key': key,
        'description': description,
        'source': source,
        'examples': examples,
      };
      final risk = CapabilityReview.check(
        {'operation.py': utf8.encode(source)},
        display: definition,
        strict: true,
      );
      if (api != null) definition['api'] = api.toJson();
      final fields =
          (input['input'] as Map? ?? const {}).keys
              .whereType<String>()
              .where((e) => RegExp(r'^[a-zA-Z][a-zA-Z0-9_]{0,39}$').hasMatch(e))
              .take(20)
              .toList()
            ..sort();
      if (fields.isNotEmpty) definition['input_fields'] = fields;
      if (risk.any((r) => !r.startsWith('包含脚本')))
        throw const FormatException('请去掉个人资料、外部地址或不安全指令后再创建');
      id = creating ? 'pi-tool-${hash(key).substring(0, 24)}' : raw;
      if (creating) {
        final program = fingerprint(source, definition['api']);
        for (final v in _definitions()) {
          if (v['id'] == id ||
              v['program_hash'] == program ||
              _compact(v['name'].toString()) == _compact(name)) {
            if (v['deleted_at'] != null || v['enabled'] == false)
              throw StateError('同类工具已停用或移除，不能自动重建');
            return {'status': 'reuse', 'tool': _summary(v)};
          }
        }
      }
    }
    final api = definition['api'] == null
        ? null
        : PersonalApi.parse(definition['api']);
    final data = _checkedInput(input, api);
    final Object? value;
    if (action == 'run' && api != null) {
      if (receipt == null ||
          receipt.plan.id != id ||
          receipt.result['ok'] != true) {
        throw StateError('联网工具需要预览确认和真实回执');
      }
      verifyApi(receipt.plan);
      PersonalApi.checkData(receipt.result['response']);
      value = receipt.result;
    } else {
      value = await _compute(
        definition,
        data,
        action == 'run' ? initial : null,
      );
      api?.prepare(value);
    }
    if (action != 'run') {
      if (!input.containsKey('expected') ||
          jsonEncode(input['expected']) != jsonEncode(value))
        throw StateError('试运行与预期不符，未更新工具');
    }
    check();
    final current = _existing(id);
    if (current?.revision != initial?.revision ||
        current?.value['current_version_id'] != old?['current_version_id']) {
      final pinnedId = pinned[id];
      if (action != 'run' ||
          pinnedId == null ||
          current == null ||
          old == null ||
          current.value['enabled'] == false ||
          current.value['deleted_at'] != null ||
          current.value['internal_mcp'] != true ||
          current.value['origin'] != old['origin'] ||
          current.value['created_at'] != old['created_at']) {
        throw const RevisionConflict('tool');
      }
      final original = (old['versions'] as List).whereType<Map>().singleWhere(
        (v) => v['id'] == pinnedId,
      );
      final retained = (current.value['versions'] as List).whereType<Map>().any(
        (v) =>
            v['id'] == pinnedId &&
            v['artifact_key'] == original['artifact_key'] &&
            v['content_hash'] == original['content_hash'],
      );
      if (!retained) throw const RevisionConflict('tool');
    }
    if (action == 'run' && old!['temporary'] != true) {
      return {
        'status': 'completed',
        'id': id,
        'version_id': pinned[id] ?? old['current_version_id'],
        'value': value,
      };
    }
    final instant = DateTime.now().toUtc();
    final cutoff = instant.subtract(const Duration(days: 30));
    // Old uses included the dry run and lacked dates. Keep the definition
    // and count only successful real tasks in the rolling window.
    final recent = <String, String>{
      for (final entry
          in (old?['recent_successes'] as Map? ?? const {}).entries)
        if (DateTime.tryParse(entry.value.toString())?.isAfter(cutoff) == true)
          entry.key: entry.value,
      if (action == 'run') hash(task): instant.toIso8601String(),
    };
    final programHash = fingerprint(definition['source'], definition['api']);
    final descriptor = {
      for (final field in ['api', 'key', 'input_fields'])
        if (definition.containsKey(field)) field: definition[field],
    };
    final permanent =
        save ||
        (recent.length >= 3 && !_hasAlternative(id, definition, programHash));
    final usageValue = api != null && action != 'run'
        ? {'preview': value, 'sent': false}
        : value;
    if (!permanent) {
      store.put('$_prefix$id', {
        'id': id,
        'name': definition['name'],
        'description': definition['description'],
        'definition': definition,
        'temporary': true,
        'tool_descriptor': descriptor,
        'recent_successes': Map.fromEntries(
          recent.entries.toList().reversed.take(6).toList().reversed,
        ),
        'program_hash': programHash,
        'expires_at': DateTime.now()
            .toUtc()
            .add(const Duration(days: 30))
            .toIso8601String(),
      }, initial?.revision);
      return {
        'status': 'temporary',
        'id': id,
        'value': usageValue,
        'message': '仅本次试用，尚未加入我的插件。',
      };
    }
    final previous = old?['temporary'] == true ? null : initial;
    final now = DateTime.now().toUtc().toIso8601String();
    final title = definition['name'], description = definition['description'];
    final files = <String, List<int>>{
      '.claude-plugin/plugin.json': utf8.encode(
        jsonEncode({'name': definition['key'], 'description': description}),
      ),
      'skills/operation/SKILL.md': utf8.encode(
        '---\nname: operation\ndescription: ${jsonEncode(description)}\n---\n使用 personal_tool 的 find 按名称查找 ${jsonEncode(title)}，再以返回的真实 id 调用 run。输入只能来自当前用户授权。',
      ),
      identifier: utf8.encode(jsonEncode({...definition}..remove('source'))),
      'operation.py': utf8.encode(definition['source']),
    };
    CapabilityReview.check(files);
    final candidate = CapabilityImportService.discover(
      files,
      '',
    ).singleWhere((c) => c['kind'] == 'plugin' && c['root'] == '');
    if (candidate['status'] != 'supported') throw StateError('插件兼容性检查失败');
    final digest = CapabilityImportService.digestFiles(files);
    final versionId = 'v-${digest.substring(0, 24)}';
    final path =
        'tenants/$tenant/capabilities/$id/versions/$versionId-$digest.zip';
    final versions = [
      ...(previous?.value['versions'] as List? ?? const []).whereType<Map>(),
    ];
    final display = normalizeSkillPresentation({
      'title': title,
      'introduction': description,
      'examples': definition['examples'],
      'icon_asset': 'plugs',
      'icon_data': (previous?.value['presentation'] as Map?)?['icon_data'],
    });
    if (!versions.any((v) => v['id'] == versionId)) {
      store.putImmutable(path, files);
      versions.add({
        'id': versionId,
        'number': versions.length + 1,
        'artifact_key': path,
        'content_hash': digest,
        'created_at': now,
        'ui_manifest_checked': true,
        'components': candidate['components'],
        'parent_version_id': previous?.value['current_version_id'],
        'tool_display': display,
        'tool_descriptor': descriptor,
      });
    }
    store.writeTransaction(() {
      check();
      store.put(_cap(id), {
        ...?previous?.value,
        'schema_version': 2,
        'id': id,
        'name': title,
        'description': description,
        'owner_tenant': tenant,
        'kind': 'plugin',
        'origin': 'local',
        'internal_mcp': true,
        'tool_descriptor': descriptor,
        'program_hash': programHash,
        'versions': versions,
        'current_version_id': versionId,
        'presentation': display,
        'compatibility': candidate,
        'enabled': true,
        'show_in_menu': previous?.value['show_in_menu'] ?? true,
        'created_at': previous?.value['created_at'] ?? now,
        'updated_at': now,
      }, previous?.revision);
      if (action == 'update') PersonalApiGrant.revoke(store, tenant, id);
      if (old?['temporary'] == true)
        store.delete('$_prefix$id', expectedRevision: initial!.revision);
    });
    return {
      'status': action == 'update'
          ? 'updated'
          : save
          ? 'created'
          : 'promoted',
      'id': id,
      'version_id': versionId,
      'display_name': title,
      'kind': 'personal_plugin',
      'location': '市场 → 插件 → 我的',
      'usage': '下次把材料发来，说「用$title处理」。',
      if (previous != null)
        'previous_version_id': previous.value['current_version_id'],
      'value': usageValue,
      if (previous == null)
        'task_binding': {
          'id': id,
          'version_id': versionId,
          'type': 'plugin',
          'name': title,
        },
    };
  }
}
