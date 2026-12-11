import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:genkit/genkit.dart' show CancellationToken;
import 'package:shelf/shelf_io.dart' as shelf;
import 'package:uuid/uuid.dart';
import 'package:xiaoqi_genkit_server/src/agent_runtime.dart';
import 'package:xiaoqi_genkit_server/src/api.dart';
import 'package:xiaoqi_genkit_server/src/release.dart';
import 'package:xiaoqi_genkit_server/src/selected_skills.dart';
import 'package:xiaoqi_genkit_server/src/store.dart';

class NoModel implements XiaoqiAgentRuntime {
  @override
  Future<String> run({
    required String tenantId,
    required String taskId,
    required Map<String, dynamic> request,
    required void Function(String) onDelta,
    required CancellationToken cancellation,
    void Function()? onImageGenerationStarted,
  }) async => throw StateError('This fixture must not invoke a model');
}

void check(bool condition, String message) {
  if (!condition) throw StateError(message);
}

Future<void> main(List<String> args) async {
  if (args.length != 1)
    throw ArgumentError('Pass the directory containing the two plugin ZIPs');
  final output = Directory(args.single);
  final data = await Directory.systemTemp.createTemp('two-ui-plugins-');
  final store = CloudStore(root: data.path);
  const tenant = 'two-plugin-fixture';
  final session = const Uuid().v4();
  final client = HttpClient();
  HttpServer? server;
  XiaoqiApi? api;
  try {
    store.put('device/${sha256.convert(utf8.encode(session))}', {
      'tenant_id': tenant,
      'device_id': 'fixture',
      'auth_method': 'email',
      'account_email': 'fixture@invalid.local',
      'revoked_at': null,
    }, null);
    api = XiaoqiApi(store, NoModel());
    server = await shelf.serve(api.handler, InternetAddress.loopbackIPv4, 0);
    final base = Uri.parse('http://127.0.0.1:${server.port}');
    Future<Map> http(
      String method,
      String route, {
      Map? body,
      int status = 200,
    }) async {
      final request = await client.openUrl(method, base.resolve(route));
      request.headers.set('authorization', 'Bearer $session');
      request.headers.set('x-xiaoqi-contract', apiContractVersion);
      if (body != null) {
        request.headers.contentType = ContentType.json;
        request.write(jsonEncode(body));
      }
      final response = await request.close();
      final decoded = jsonDecode(await utf8.decoder.bind(response).join());
      check(
        response.statusCode == status,
        '$method $route expected $status got ${response.statusCode}: $decoded',
      );
      return decoded as Map;
    }

    Future<Map> job(String path, Map body) async {
      final started = await http('POST', path, body: body, status: 202);
      for (var i = 0; i < 150; i++) {
        final state = await http(
          'GET',
          '/v1/capabilities/import-jobs/${started['id']}',
        );
        if (state['status'] == 'completed') return state;
        check(state['status'] == 'running', 'Job failed: $state');
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      throw StateError('Import timed out');
    }

    Future<Map> install(String slug) async {
      final name = '$slug-1.0.0.zip';
      final file = File('${output.path}/$name');
      final inspected = (await job('/v1/capabilities/imports', {
        'file_name': name,
        'archive_base64': base64Encode(await file.readAsBytes()),
      }))['inspection'];
      final candidate = (inspected['candidates'] as List).single;
      check(
        candidate['kind'] == 'plugin' && candidate['status'] == 'supported',
        'Unsupported candidate: $candidate',
      );
      return (await job('/v1/capabilities/install', {
        'inspection_id': inspected['id'],
        'candidate_id': candidate['id'],
      }))['record'];
    }

    Future<List<Map>> rows() async =>
        ((await http('GET', '/v1/ui-extensions'))['items'] as List).cast<Map>();
    Future<void> grant(Map record, bool allow) async {
      final saved = await http(
        'PUT',
        '/v1/capabilities/${record['id']}/ui-grant',
        body: {
          'expected_revision': record['cloud_revision'],
          'version_id': record['current_version_id'],
          'authorized': allow,
        },
      );
      record['cloud_revision'] = saved['cloud_revision'];
    }

    Future<void> dispatch(
      Map row, {
      String? action,
      String? extensionId,
      int status = 200,
    }) async {
      await http(
        'POST',
        '/v1/ui-extensions/authorize-action',
        status: status,
        body: {
          'capability_id': row['capability_id'],
          'version_id': row['version_id'],
          'extension_id': extensionId ?? row['extension_id'],
          'action': action ?? row['action'],
        },
      );
    }

    Future<void> uninstall(Map record) async {
      await http(
        'DELETE',
        '/v1/capabilities/${record['id']}?expected_revision=${record['cloud_revision']}',
      );
    }

    final reader = await install('reader-annotations');
    final checklist = await install('task-checklist');
    final start = await rows();
    check(
      start.length == 6 &&
          start.every(
            (r) => r['authorized'] == false && !r.containsKey('web_html'),
          ),
      'Initial authorization',
    );
    Map find(List<Map> entries, String slot) =>
        entries.singleWhere((r) => r['slot'] == slot);
    final readerAction = find(start, 'reader.toolbar');
    final openAction = find(start, 'chat.action');
    check(
      start
          .where((r) => r['plugin_id'] == 'task-checklist')
          .every(
            (r) =>
                r['permissions'].length == 1 &&
                r['permissions'].single == 'workspace.panel',
          ),
      'Unexpected permissions',
    );
    final skillParents = SelectedSkills(
      store,
      tenant,
      [],
      discover: true,
    ).entries.values.map((e) => e['parent_id']).toSet();
    check(
      skillParents.length == 1 && skillParents.single == reader['id'],
      'Pure UI bundle became an agent skill',
    );
    await grant(checklist, true);
    await dispatch(readerAction, status: 403);
    await dispatch(openAction);
    final active = await rows();
    final web = find(active, 'workspace.panel'),
        card = find(active, 'task.status');
    check(
      web['renderer'] == 'web' && web['component'] == 'web.view',
      'Missing web renderer',
    );
    final html = web['web_html'] as String;
    check(
      html.contains('<details>') &&
          html.contains('<summary>') &&
          RegExp('<input type="checkbox">').allMatches(html).length == 3 &&
          html.contains(
            '<button type="button" data-pi-action="workspace.open">',
          ),
      'Missing sanitized controls',
    );
    check(
      card['renderer'] == 'schema' &&
          card['component'] == 'host.card' &&
          card['title'] == '交付前核对' &&
          card['text'].contains('结果'),
      'Wrong schema card',
    );
    await dispatch(web);
    await dispatch(web, action: 'reader.annotate', status: 403);
    await dispatch(
      web,
      extensionId: readerAction['extension_id'],
      action: 'reader.annotate',
      status: 403,
    );
    await dispatch(card, action: 'workspace.open', status: 403);
    await grant(reader, true);
    await dispatch(readerAction);
    await dispatch(web);
    await grant(checklist, false);
    await dispatch(web, status: 403);
    check(
      !find(await rows(), 'workspace.panel').containsKey('web_html'),
      'Revoked web body visible',
    );
    await dispatch(readerAction);
    await grant(checklist, true);
    await uninstall(reader);
    check(
      (await rows()).length == 3 &&
          (await rows()).every((e) => e['plugin_id'] == 'task-checklist'),
      'Reader removal affected sibling',
    );
    await dispatch(readerAction, status: 403);
    await dispatch(web);
    await uninstall(checklist);
    await dispatch(web, status: 403);
    check((await rows()).isEmpty, 'Removed UI still visible');
    print(
      jsonEncode({
        'two_zip_installs': 'pass',
        'initial_slots': start.length,
        'checklist_slots': ['chat.action', 'workspace.panel', 'task.status'],
        'checklist_requires': ['workspace.panel'],
        'agent_skill_parents': skillParents.length,
        'web': {
          'details': true,
          'checkboxes': 3,
          'button_action': 'workspace.open',
        },
        'schema': {'component': card['component'], 'title': card['title']},
        'authorized_http': 200,
        'cross_extension_or_undeclared_http': 403,
        'independent_revocation': 'pass',
        'remaining_after_reader_uninstall': 3,
        'remaining_after_both_uninstalled': 0,
      }),
    );
  } finally {
    client.close(force: true);
    await server?.close(force: true);
    await api?.close();
    store.close();
    await data.delete(recursive: true);
  }
}
