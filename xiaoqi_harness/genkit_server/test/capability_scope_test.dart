import 'package:pi_resources/capability_selection.dart';
import 'package:test/test.dart';
import 'package:xiaoqi_genkit_server/src/builtin_capability_skills.dart';
import 'package:xiaoqi_genkit_server/src/capability_scope.dart';

void main() {
  test(
    'mixed selections preserve two built-ins and pins without repeating a per-turn action',
    () {
      const connector = {'type': 'mcp', 'id': 'library'};
      const plugin = {
        'type': 'plugin',
        'id': 'conversation-notes',
        'version_id': 'student-v3',
      };
      const revise = {
        'type': 'action',
        'id': 'revise-skill',
        'target_id': 'my-tool',
      };
      const tools = [
        {'type': 'builtin_skill', 'id': 'conversation-notes'},
        {'type': 'builtin_skill', 'id': 'web-screenshot'},
        plugin,
        revise,
      ];
      for (final primary in [connector, plugin, revise, tools.first]) {
        final original = resolveCapabilityScope({
          'work_id': 'one',
          'capability_scope_operation': 'replace',
          ...capabilityRequestFields({
            ...primary,
            'selected_capabilities': tools,
            'selected_mcp_connections': [connector],
          }),
        }, []);
        final next = resolveCapabilityScope(
          {'work_id': 'one', 'capability_scope_operation': 'inherit'},
          [original],
        );
        for (final turn in [original, next]) {
          expect(
            selectedBuiltinCapabilities(turn['capability']),
            unorderedEquals(['conversation-notes', 'web-screenshot']),
          );
          expect(turn['selected_capabilities'], [plugin]);
          expect(turn['selected_mcp_connections'], [connector]);
          expect(turn['work_bound_capabilities'], [
            {'id': 'conversation-notes', 'version_id': 'student-v3'},
          ]);
        }
        expect(selectedAction(original['capability'], 'revise-skill'), revise);
        expect(selectedAction(next['capability'], 'revise-skill'), isNull);
        final cleared = resolveCapabilityScope(
          {'work_id': 'one', 'capability_scope_operation': 'clear'},
          [next],
        );
        expect(cleared['selected_capabilities'], isEmpty);
        expect(cleared['selected_mcp_connections'], isEmpty);
        expect(cleared['capability'], isNull);
        final other = resolveCapabilityScope(
          {'work_id': 'another', 'capability_scope_operation': 'inherit'},
          [next],
        );
        expect(other['capability'], isNull);
        expect(other['work_bound_capabilities'], isEmpty);
      }
    },
  );

  test('a new work cannot inherit another work capability', () {
    final resolved = resolveCapabilityScope(
      {
        'workflow_id': 'conversation-1',
        'work_id': 'new-work',
        'capability_scope_operation': 'inherit',
      },
      [
        {
          'workflow_id': 'conversation-1',
          'work_id': 'old-work',
          'capability_scope_schema': 2,
          'selected_capabilities': [
            {'id': 'old-skill'},
          ],
          'selected_mcp_connections': [
            {'id': 'old-mcp'},
          ],
        },
      ],
    );

    expect(resolved['selected_capabilities'], isEmpty);
    expect(resolved['selected_mcp_connections'], isEmpty);
    expect(resolved['capability'], isNull);
  });

  test('an unfinished legacy work may migrate its bound capability once', () {
    final resolved = resolveCapabilityScope(
      {
        'workflow_id': 'conversation-1',
        'work_id': 'migrated-work',
        'capability_scope_operation': 'inherit',
      },
      [
        {
          'workflow_id': 'conversation-1',
          'capability_scope_schema': 2,
          'selected_capabilities': [
            {'id': 'bound-skill'},
          ],
          'selected_mcp_connections': [],
          'capability': {'type': 'skill', 'id': 'bound-skill'},
        },
      ],
    );

    expect(resolved['selected_capabilities'], [
      {'id': 'bound-skill'},
    ]);
    expect(resolved['capability'], {'type': 'skill', 'id': 'bound-skill'});
  });

  test('automatically activated versions bind for the current work only', () {
    final first = resolveCapabilityScope({
      'workflow_id': 'conversation-1',
      'work_id': 'work-pinned',
      'capability_scope_operation': 'inherit',
      'task_active_capabilities': [
        {'id': 'skill-alias', 'parent_id': 'skill-id', 'version_id': 'v1'},
      ],
    }, const []);
    expect(first['work_bound_capabilities'], [
      {'id': 'skill-id', 'version_id': 'v1'},
    ]);
    final next = resolveCapabilityScope(
      {
        'workflow_id': 'conversation-1',
        'work_id': 'work-pinned',
        'capability_scope_operation': 'inherit',
      },
      [first],
    );
    expect(next['work_bound_capabilities'], first['work_bound_capabilities']);
    final other = resolveCapabilityScope(
      {
        'workflow_id': 'conversation-1',
        'work_id': 'new-work',
        'capability_scope_operation': 'inherit',
      },
      [first],
    );
    expect(other['work_bound_capabilities'], isEmpty);
  });

  test(
    'same-work inheritance skips another branch and keeps the nearest match',
    () {
      final resolved = resolveCapabilityScope(
        {
          'workflow_id': 'conversation-1',
          'work_id': 'work-1',
          'capability_scope_operation': 'inherit',
        },
        [
          {
            'workflow_id': 'conversation-1',
            'work_id': 'other-work',
            'capability_scope_schema': 2,
            'selected_capabilities': [
              {'id': 'other-skill'},
            ],
          },
          {
            'workflow_id': 'conversation-1',
            'work_id': 'work-1',
            'capability_scope_schema': 2,
            'selected_capabilities': [
              {'id': 'same-work-skill'},
            ],
            'selected_mcp_connections': [],
          },
        ],
      );

      expect(resolved['selected_capabilities'], [
        {'id': 'same-work-skill'},
      ]);
    },
  );

  for (final operation in ['clear', 'replace']) {
    test(
      '$operation withdraws an implicitly activated skill until reselected',
      () {
        const skill = {'id': 'skill-1', 'version_id': 'v1'};
        const work = {'workflow_id': 'chat', 'work_id': 'work'};
        final initial = resolveCapabilityScope({
          ...work,
          'task_active_capabilities': [
            {...skill, 'id': 'skill-alias', 'parent_id': 'skill-1'},
          ],
        }, []);
        final withdrawn = resolveCapabilityScope(
          {
            ...work,
            'capability_scope_operation': operation,
            if (operation == 'replace')
              'selected_capabilities': [
                {'id': 'skill-2', 'version_id': 'v2'},
              ],
          },
          [initial],
        );
        expect(withdrawn['excluded_capability_ids'], ['skill-1']);
        expect(withdrawn['work_bound_capabilities'], [
          skill,
          if (operation == 'replace') {'id': 'skill-2', 'version_id': 'v2'},
        ]);
        final continued = resolveCapabilityScope(work, [withdrawn]);
        expect(continued['excluded_capability_ids'], ['skill-1']);
        final reselected = resolveCapabilityScope(
          {
            ...work,
            'capability_scope_operation': 'replace',
            'selected_capabilities': [skill],
          },
          [continued],
        );
        expect(
          reselected['excluded_capability_ids'],
          isNot(contains('skill-1')),
        );
        expect(reselected['selected_capabilities'], [skill]);
        expect(
          resolveCapabilityScope(
            {...work, 'work_id': 'new'},
            [continued],
          )['excluded_capability_ids'],
          isEmpty,
        );
      },
    );
  }

  test(
    'ignored selections cannot introduce bindings during clear or inherit',
    () {
      for (final operation in ['clear', 'inherit']) {
        final resolved = resolveCapabilityScope({
          'work_id': 'work',
          'capability_scope_operation': operation,
          'selected_capabilities': [
            {'id': 'old-form', 'version_id': 'v0'},
          ],
        }, []);
        expect(resolved['selected_capabilities'], isEmpty);
        expect(resolved['work_bound_capabilities'], isEmpty);
      }
    },
  );
}
