import 'dart:convert';
import 'dart:io';
import 'package:xiaoqi_genkit_server/src/agent_evaluation.dart';

/// One JSON object per line with independent reference and observed output.
Future<void> main(List<String> args) async {
  if (args.length != 1) {
    stderr.writeln(
      'Usage: dart run tool/evaluate_agent.dart <samples.jsonl|->',
    );
    exitCode = 64;
    return;
  }
  try {
    final input = args.single == '-' ? stdin : File(args.single).openRead();
    final rows = <Map>[];
    await for (final line
        in input.transform(utf8.decoder).transform(const LineSplitter())) {
      if (line.trim().isEmpty) continue;
      final item = jsonDecode(line);
      if (item is! Map || item['reference'] is! Map || item['output'] is! Map)
        throw const FormatException();
      rows.add(item);
    }
    stdout.writeln(jsonEncode(aggregateAgentEvaluation(rows)));
  } on Object {
    stderr.writeln(
      'Could not read labelled Agent samples. Expected JSONL with reference and output objects.',
    );
    exitCode = 65;
  }
}
