// Run after the Flutter proof test with PI_NOTE_UI. Only synthetic fixtures.
import 'dart:io';
import 'dart:convert';

import 'package:genkit/genkit.dart' show CancellationController;
import 'package:pi_resources/note_templates.dart';
import 'package:xiaoqi_genkit_server/src/agent_runtime.dart';
import 'package:xiaoqi_genkit_server/src/image_service.dart';
import 'package:xiaoqi_genkit_server/src/note_visual_review.dart';
import 'package:xiaoqi_genkit_server/src/store.dart';

Future<void> main(List<String> args) async {
  if (args.length != 1 || !RegExp(r'^[a-zA-Z0-9_-]{1,64}$').hasMatch(args.single)) {
    throw ArgumentError('Use the run ID of the synthetic Flutter proof test');
  }
  final directory = await Directory.systemTemp.createTemp('pi-notes-vision-');
  final store = CloudStore(root: directory.path);
  final runtime = GenkitXiaoqiAgentRuntime(store, ImageService(store));
  const tenant = 'genkit-devtools';
  Future<void> check(String name) async {
    final bytes = await File(
      '../../build/super_notes_lab/${args.single}/$name.png',
    ).readAsBytes();
    NoteVisualReview.validatePage(bytes);
    final cancel = CancellationController();
    final timer = Stopwatch()..start();
    store.put('task/$tenant/$name', {'status': 'waiting_for_user'}, null);
    final value = await runtime
        .inspectNotePage(
          tenantId: tenant,
          taskId: name,
          png: base64Encode(bytes),
          circle: '花药',
          template: NoteTemplate.diagram,
          cancellation: cancel.token,
        )
        .timeout(
          const Duration(seconds: 35),
          onTimeout: () {
            cancel.cancel('timed out');
            return NoteVisualReview.unavailable;
          },
        );
    final correct = name.startsWith('fault')
        ? value['status'] == 'needs_revision' && value['ringed'] == '子房'
        : value['status'] == 'checked' && value['ringed'] == '花药';
    final passed = correct && value['template_compared'] == true;
    if (!passed) exitCode = 1;
    stdout.writeln(
      jsonEncode({
        'test': name,
        'elapsed_ms': timer.elapsedMilliseconds,
        'passed': passed,
        'requests': store.get('task/$tenant/$name')?.value['model_request_runs'],
        ...value,
      }),
    );
  }

  try {
    for (final size in [390, 800]) {
      await Future.wait([check('proof-$size'), check('fault-$size')]);
    }
  } finally {
    store.close();
    await directory.delete(recursive: true);
  }
}
