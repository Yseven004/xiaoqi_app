import 'capability_runtime_fixture.dart' as capability;
import 'mcp_runtime_fixture.dart' as mcp;
import 'plugin_agent_runtime_fixture.dart' as plugin;

Future<void> main(List<String> args) async {
  if (args.length != 2)
    throw ArgumentError('Expected the fixture and scenario');
  final scenario = [args[1]];
  switch (args[0]) {
    case 'test/support/capability_runtime_fixture.dart':
      await capability.main(scenario);
    case 'test/support/mcp_runtime_fixture.dart':
      await mcp.main(scenario);
    case 'test/support/plugin_agent_runtime_fixture.dart':
      await plugin.main(scenario);
    default:
      throw ArgumentError('Unknown runtime fixture: ${args[0]}');
  }
}
