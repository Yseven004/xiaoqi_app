import 'dart:io';

/// The release runner resolves Node on PATH and requires it to be executable.
/// Standalone tests may also run outside that runner on a developer machine.
final pluginTestNode =
    Platform.environment['XIAOQI_TEST_NODE'] ??
    (Platform.isWindows
        ? r'C:\Program Files\nodejs\node.exe'
        : File('/usr/local/bin/node').existsSync()
        ? '/usr/local/bin/node'
        : '/usr/bin/node');

// An explicitly configured runner must fail, never skip a required suite.
bool skipUnavailablePluginTools(List<String> paths) =>
    !Platform.environment.containsKey('XIAOQI_TEST_NODE') &&
    paths.any((path) => !File(path).existsSync());
