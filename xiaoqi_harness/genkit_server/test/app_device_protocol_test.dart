import 'package:genkit/genkit.dart';
import 'package:pi_resources/app_actions.dart';
import 'package:pi_resources/builtin_catalog.dart';
import 'package:pi_resources/tool_interrupts.dart';
import 'package:test/test.dart';

void main() {
  const args = {'enabled': true, 'id': 1};
  const pin = {'area': 'tasks', 'action': 'pinTask', 'args': args};
  ToolRequestPart part({
    Map operation = pin,
    String name = appActionTool,
    int version = appActionsVersion,
  }) => ToolRequestPart(
    toolRequest: ToolRequest(name: name, ref: 'example', input: pin),
    metadata: {
      'interrupt': {'type': appActionInterrupt, 'operation': operation, 'version': version},
    },
  );
  test('app commands use original typed identity, protocol and matching official reply', () {
    final p = part(
      operation: {
        ...pin,
        'args': {'id': 1, 'enabled': true},
      },
    );
    expect(pendingToolRequests([p]), [p]);
    for (final other in [
      part(name: 'manage_notes'),
      part(version: 0),
      part(
        operation: {
          ...pin,
          'args': {...args, 'id': 2},
        },
      ),
      part(
        operation: {
          ...pin,
          'args': {...args, 'enabled': 'true'},
        },
      ),
      part(
        operation: {
          ...pin,
          'args': {...args, 'force': true},
        },
      ),
      part(operation: {...pin, 'area': 'notes'}),
    ]) {
      expect(() => pendingToolRequests([other]), throwsA(isA<ToolBatchException>()));
    }
    ToolResponsePart reply(String ref, String name) => ToolResponsePart(
      toolResponse: ToolResponse(name: name, ref: ref, output: {'status': 'cancelled'}),
    );
    checkToolReply(p, reply('example', appActionTool));
    expect(
      () => checkToolReply(p, reply('other', appActionTool)),
      throwsA(isA<ToolBatchException>()),
    );
    expect(
      () => checkToolReply(p, reply('example', 'manage_notes')),
      throwsA(isA<ToolBatchException>()),
    );
    expect(() => checkToolReply(p, p), throwsA(isA<ToolBatchException>()));
  });
  test('disabled owner removes both commands and page discovery', () {
    bool enabled(String id) => id != noteEditorId && id != drawingBoardId;
    final source = AppAction.openPage.describe(enabled: enabled)['pages'] as List;
    expect(source.where((p) => p.startsWith('drawing') || p.startsWith('editNote')), isEmpty);
    for (final raw in [
      {
        'area': 'screens',
        'action': 'openPage',
        'args': {'page': 'editNote', 'id': 1},
      },
      {
        'area': 'notes',
        'action': 'trashNote',
        'args': {'id': 1},
      },
    ]) {
      expect(AppCommand.parse(raw).available(enabled), false);
    }
  });
  test('only registered signatures may reach the device', () {
    for (final raw in [
      {...pin, 'action': 'executeScript'},
      {...pin, 'scope': 'other'},
      {
        ...pin,
        'args': {'id': 0, 'enabled': false},
      },
      {
        ...pin,
        'args': {'id': 1},
      },
      {
        'area': 'screens',
        'action': 'openPage',
        'args': {'page': 'editNote'},
      },
      {
        'area': 'screens',
        'action': 'openPage',
        'args': {'page': 'profile', 'id': 1},
      },
      {
        'area': 'screens',
        'action': 'openPage',
        'args': {'page': 'https://example.com/'},
      },
    ]) {
      expect(() => AppCommand.parse(raw), throwsFormatException);
    }
    for (final a in AppAction.values) {
      expect(a.usage, isNotEmpty);
      expect(a.title, isNotEmpty);
      expect(a.requiredKeys.toSet().intersection(a.optionalKeys.toSet()), isEmpty);
      expect(a.describe()['action'], a.name);
    }
  });
}
