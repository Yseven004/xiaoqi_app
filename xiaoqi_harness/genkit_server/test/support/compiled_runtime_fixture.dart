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
  }) async {
    final executable = Platform.environment['XIAOQI_TEST_FIXTURE_EXECUTABLE'];
    // Windows can deny fixture subprocesses writes to the user's Temp folder.
    // Keep these test files in the checkout's disposable cache instead.
    final scratch = Platform.isWindows
        ? await Directory('.dart_tool').createTemp('runtime-fixture-')
        : null;
    try {
      return await Process.run(
        executable ?? Platform.resolvedExecutable,
        [
          if (executable == null) ...[
            '--disable-dart-dev',
            '--packages=.dart_tool/package_config.json',
          ],
          source,
          ...arguments,
        ],
        environment: {
          if (scratch != null) ...{
            'TEMP': scratch.absolute.path,
            'TMP': scratch.absolute.path,
          },
          ...environment,
        },
        stdoutEncoding: utf8,
        stderrEncoding: utf8,
      );
    } finally {
      await scratch?.delete(recursive: true);
    }
  }
}
