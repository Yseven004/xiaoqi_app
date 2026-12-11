import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:genkit/experimental_client.dart';
import 'package:genkit/genkit.dart';
import 'package:path/path.dart' as p;
import 'package:shelf/shelf_io.dart' as shelf;
import 'package:uuid/uuid.dart';
import 'package:xiaoqi_genkit_server/src/agent_runtime.dart';
import 'package:xiaoqi_genkit_server/src/api.dart';
import 'package:xiaoqi_genkit_server/src/capability_import_service.dart';
import 'package:xiaoqi_genkit_server/src/image_service.dart';
import 'package:xiaoqi_genkit_server/src/release.dart';
import 'package:xiaoqi_genkit_server/src/store.dart';
import 'package:xiaoqi_genkit_server/src/ui_extension_service.dart';

/// Runs the real reading Agent against synthetic text and a temporary account.
Future<void> main(List<String> args) async {
  if (args.length != 1)
    throw ArgumentError('Provide the reader plugin directory');
  final source = Directory(args.single);
  final package = Archive();
  await for (final file in source.list(recursive: true, followLinks: false)) {
    if (file is File) {
      package.add(
        ArchiveFile.bytes(
          p.split(p.relative(file.path, from: source.path)).join('/'),
          await file.readAsBytes(),
        ),
      );
    }
  }
  final dir = await Directory.systemTemp.createTemp(
    'reader-plugin-verification-',
  );
  final store = CloudStore(root: dir.path);
  HttpServer? server;
  XiaoqiApi? api;
  try {
    const tenant = 'reader-fixture';
    final importer = CapabilityImportService(store);
    final inspection = await importer.inspectUpload(
      tenant,
      'reader.zip',
      ZipEncoder().encode(package),
    );
    final candidate = (inspection['candidates'] as List).singleWhere(
      (e) => e['kind'] == 'plugin',
    );
    final installed = await importer.install(
      tenant,
      inspection['id'],
      candidate['id'],
    );
    final extensions = UiExtensionService(store);
    final action = extensions
        .list(tenant)
        .singleWhere((entry) => entry['slot'] == 'reader.toolbar');
    extensions.setGrant(
      tenant,
      action['capability_id'],
      action['version_id'],
      true,
      installed.revision,
    );
    final token = const Uuid().v4();
    store.put('device/${sha256.convert(utf8.encode(token))}', {
      'tenant_id': tenant,
      'device_id': 'local',
      'auth_method': 'email',
      'account_email': 'reader-fixture@invalid.local',
      'revoked_at': null,
    }, null);
    api = XiaoqiApi(
      store,
      GenkitXiaoqiAgentRuntime(store, ImageService(store)),
    );
    server = await shelf.serve(api.handler, InternetAddress.loopbackIPv4, 0);
    final agent = remoteAgent<Map<String, dynamic>>(
      url: 'http://127.0.0.1:${server.port}/v1/agent/reading-explanation',
      headers: () async => {
        'authorization': 'Bearer $token',
        'x-xiaoqi-contract': apiContractVersion,
      },
    );
    try {
      const quote = '同样长的影子，在一天中的不同时刻可能来自不同高度的物体。';
      final anchor = sha256
          .convert(utf8.encode('fixture-page-2-offset-14'))
          .toString();
      String? previous;
      for (final event in ['annotate', 'revise']) {
        final response = await agent.chat().send(
          message: Message(
            role: Role.user,
            content: [TextPart(text: '生成选段批注')],
            metadata: {
              'reading_explanation': {
                'quote': quote,
                'reader_annotation': {
                  for (final key in [
                    'capability_id',
                    'version_id',
                    'extension_id',
                  ])
                    key: action[key],
                  'anchor': anchor,
                  'event': event,
                  if (previous != null) ...{
                    'previous_note': previous,
                    'feedback': '换一个角度批注这段原文',
                  },
                },
              },
            },
          ),
        );
        response.assertValid();
        final plan = jsonDecode(response.text);
        if (plan is! Map ||
            plan['anchor'] != anchor ||
            plan['note'] is! String ||
            (plan['note'] as String).trim().isEmpty ||
            (plan['note'] as String).length > 2000) {
          throw StateError('Invalid annotation response for $event');
        }
        previous = plan['note'];
        stdout.writeln(jsonEncode({'event': event, 'plan': plan}));
      }
    } finally {
      await agent.close();
    }
  } finally {
    await server?.close(force: true);
    await api?.close();
    store.close();
    await dir.delete(recursive: true);
  }
}
