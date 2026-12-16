import 'attachment_runtime_fixture.dart' as attachment;
import 'book_search_agent_fixture.dart' as bookSearch;
import 'capability_runtime_fixture.dart' as capability;
import 'mcp_runtime_fixture.dart' as mcp;
import 'plugin_agent_runtime_fixture.dart' as plugin;
import 'stream_runtime_fixture.dart' as stream;

Future<void> main(List<String> args) async {
  if (args.isEmpty) throw ArgumentError('Expected the fixture path');
  final scenario = args.skip(1).toList();
  if (args.first != 'test/support/book_search_agent_fixture.dart' &&
      scenario.length != 1) {
    throw ArgumentError('Expected a single scenario');
  }
  switch (args[0]) {
    case 'test/support/stream_runtime_fixture.dart':
      await stream.main(scenario);
    case 'test/support/attachment_runtime_fixture.dart':
      await attachment.main(scenario);
    case 'test/support/book_search_agent_fixture.dart':
      await bookSearch.main(scenario);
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
