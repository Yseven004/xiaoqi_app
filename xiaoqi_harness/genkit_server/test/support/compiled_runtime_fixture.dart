import 'dart:convert';
import 'dart:io';

/// CI can compile the fixture loader once with its native dependencies.
/// Each scenario still runs in a fresh OS process with the same inputs.
class CompiledRuntimeFixture {
  Future<ProcessResult> run(
    String source,
    String scenario, {
    required Map<String, String> environment,
  }) => runWithArguments(source, [scenario], environment: environment);

  Future<ProcessResult> runWithArguments(
    String source,
    List<String> arguments, {
    required Map<String, String> environment,
  }) {
    final executable = Platform.environment['XIAOQI_TEST_FIXTURE_EXECUTABLE'];
    return Process.run(
      executable ?? Platform.resolvedExecutable,
      [
        if (executable == null) ...[
          '--disable-dart-dev',
          '--packages=.dart_tool/package_config.json',
        ],
        source,
        ...arguments,
      ],
      environment: environment,
      stdoutEncoding: utf8,
      stderrEncoding: utf8,
    );
  }
}
