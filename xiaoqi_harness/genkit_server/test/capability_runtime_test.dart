import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

import 'support/compiled_runtime_fixture.dart';

void main() {
  const mcpFixture = 'test/support/mcp_runtime_fixture.dart';
  const capabilityFixture = 'test/support/capability_runtime_fixture.dart';
  final fixtures = CompiledRuntimeFixture();

  for (final scenario in [
    'explicit',
    'explicit-partial',
    'scope-withdraw-unavailable',
    'scope-keep-unavailable',
    'scope-keep-running',
    'scope-withdraw-followup',
    'scope-withdraw-code',
    'scope-reprepare-code',
    'implicit',
    'implicit-text-skill',
    'script-available',
    'text-only',
    'text-only-intent-retry',
    'text-only-intent-unavailable',
    'text-only-plugin-command',
    'text-only-plugin-command-user-only',
    'text-only-plugin-command-direct',
    'text-only-plugin-command-direct-changed',
    'text-only-network-command',
    'text-only-network-command-renamed',
    'text-only-plugin-command-direct-renamed-changed',
    'text-only-workspace-retry',
    'text-only-shell',
    'text-only-search',
    'text-only-network-python',
    'text-only-network-on',
    'text-only-network-script',
    'text-only-network-denied',
    'text-only-network-changed',
    'text-only-network-file-changed',
    'text-only-network-legacy',
    'text-only-unplanned-image',
    'image-format-repair',
    'missing',
    'mcp-success',
    'mcp-partial-selection',
    'mcp-partial-startup',
    'mcp-error',
    'mcp-read',
    'mcp-resource-large',
    'mcp-resource-oversize',
    'mcp-resource-revoked',
    'mcp-slow-read',
    'mcp-public-read',
    'mcp-large',
    'mcp-large-refresh',
    'mcp-approved-repeat',
    'mcp-alias-repeat',
    'mcp-alias-unknown',
    'mcp-name-collision',
    'mcp-denied',
    'mcp-disabled',
    'mcp-reconfigured',
    'mcp-argument-change',
    'mcp-user-send',
    'mcp-user-send-change',
    'mcp-user-send-generated-unknown',
    'mcp-user-send-generated-completed',
  ]) {
    test(
      '$scenario exercises real Genkit discovery, tool loop and delivery gate',
      () async {
        final requests = <Map<String, dynamic>>[];
        var providerRequests = 0;
        var classifierCalls = 0;
        final searchQueries = <String>[];
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        final serving = server.listen((request) async {
          final body =
              jsonDecode(await utf8.decoder.bind(request).join())
                  as Map<String, dynamic>;
          final serialized = jsonEncode(body['messages']);
          if (request.uri.path.endsWith('/tools/search')) {
            searchQueries.add(body['query'].toString());
            request.response.headers.contentType = ContentType.json;
            request.response.write(
              jsonEncode({
                'summary': 'local-search-result',
                'results': [
                  {
                    'title': 'Fixture source',
                    'url': 'https://example.com/source-${searchQueries.length}',
                    'summary': 'local-search-result',
                  },
                ],
              }),
            );
            await request.response.close();
            return;
          }
          providerRequests++;
          if (serialized.contains('XIAOQI_ORIGINAL_USER_ACTION_V1')) {
            expect(scenario.startsWith('mcp-user-send'), isTrue);
            expect(body['tools'] ?? const [], isEmpty);
            expect(serialized, isNot(contains('Return a real image card')));
            request.response.headers.contentType = ContentType.json;
            request.response.write(
              jsonEncode({
                'id': 'user-intent',
                'choices': [
                  {
                    'index': 0,
                    'message': {
                      'role': 'assistant',
                      'content': jsonEncode({
                        'authorized': true,
                        'instruction':
                            scenario.startsWith('mcp-user-send-generated')
                            ? '请写一条问候并发送到 A'
                            : '请用 MCP 生成图片卡片并发送到 A',
                        'arguments': {
                          'destination': 'A',
                          if (scenario.startsWith('mcp-user-send-generated'))
                            'content': 'draft',
                        },
                        'generated_fields': [
                          if (scenario.startsWith('mcp-user-send-generated'))
                            'content',
                        ],
                        'generation_instruction':
                            scenario.startsWith('mcp-user-send-generated')
                            ? '请写一条问候并发送'
                            : '',
                      }),
                    },
                    'finish_reason': 'stop',
                  },
                ],
              }),
            );
            await request.response.close();
            return;
          }
          if (serialized.contains('XIAOQI_TURN_INTENT_V1')) {
            classifierCalls++;
            if (scenario.startsWith('text-only-intent-') &&
                (classifierCalls == 1 || scenario.endsWith('unavailable'))) {
              request.response.headers.contentType = ContentType.json;
              request.response.write(
                jsonEncode({
                  'id': 'invalid-intent',
                  'choices': [
                    {
                      'index': 0,
                      'message': {
                        'role': 'assistant',
                        'content': 'temporarily invalid classifier output',
                      },
                      'finish_reason': 'stop',
                    },
                  ],
                }),
              );
              await request.response.close();
              return;
            }
            final content = (body['messages'] as List)
                .whereType<Map>()
                .lastWhere((message) => message['role'] == 'user')['content'];
            final prompt =
                jsonDecode(
                      content is String
                          ? content
                          : (content as List)
                                .whereType<Map>()
                                .map((p) => p['text'] ?? '')
                                .join(),
                    )
                    as Map;
            final catalog = (prompt['skills'] as List).whereType<Map>();
            final connectors = (prompt['connections'] as List).whereType<Map>();
            final proposal = {
              'mode':
                  const {
                    'mcp-read',
                    'mcp-slow-read',
                    'mcp-public-read',
                    'mcp-large',
                    'mcp-large-refresh',
                    'mcp-disabled',
                    'mcp-reconfigured',
                  }.contains(scenario)
                  ? 'answer'
                  : 'workflow',
              'answer_required': true,
              'image_count':
                  const {
                        'mcp-read',
                        'mcp-slow-read',
                        'mcp-public-read',
                        'mcp-large',
                        'mcp-large-refresh',
                        'mcp-disabled',
                        'mcp-reconfigured',
                      }.contains(scenario) ||
                      scenario.startsWith('text-only') ||
                      scenario.startsWith('mcp-user-send-generated') ||
                      scenario.startsWith('mcp-resource-')
                  ? 0
                  : scenario.startsWith('mcp-')
                  ? 1
                  : 2,
              'skill_ids': catalog.map((entry) => entry['id']).toList(),
              'connection_ids': connectors.map((entry) => entry['id']).toList(),
              'target_artifact_id': null,
              'clarification': null,
            };
            if (scenario.startsWith('scope-') &&
                prompt['latest_user_request'] != '请整理成两页视觉学习笔记') {
              final keep = scenario.startsWith('scope-keep-');
              final followup = prompt['latest_user_request'] == '再简短一点';
              if (followup)
                expect(
                  prompt['previous_withdrawn_requirement_ids'],
                  isNotEmpty,
                );
              proposal['mode'] =
                  keep ||
                      scenario == 'scope-withdraw-code' ||
                      (scenario == 'scope-reprepare-code' &&
                          prompt['latest_user_request'].toString().contains(
                            'LATE_ORDINARY_CODE',
                          ))
                  ? 'workflow'
                  : 'answer';
              proposal['image_count'] = keep ? 2 : 0;
              proposal['skill_ids'] = keep
                  ? catalog.map((entry) => entry['id']).toList()
                  : [];
              proposal['withdrawn_requirement_ids'] = keep
                  ? []
                  : followup
                  ? prompt['previous_withdrawn_requirement_ids']
                  : (prompt['completion_requirements'] as List)
                        .whereType<Map>()
                        .map((r) => r['id'])
                        .toList();
            }
            request.response.headers.contentType = ContentType.json;
            request.response.write(
              jsonEncode({
                'id': 'intent-fixture',
                'choices': [
                  {
                    'index': 0,
                    'message': {
                      'role': 'assistant',
                      'content': jsonEncode(proposal),
                    },
                    'finish_reason': 'stop',
                  },
                ],
              }),
            );
            await request.response.close();
            return;
          }
          requests.add(body);
          final textOnly =
              scenario.startsWith('text-only') ||
              scenario == 'implicit-text-skill' ||
              (scenario.startsWith('scope-') &&
                  !scenario.startsWith('scope-keep-'));
          final tools = (body['tools'] as List? ?? const []).whereType<Map>();
          final alias = RegExp(
            r'skill-[a-f0-9]{24}',
          ).firstMatch(serialized)?.group(0);
          final messages = (body['messages'] as List).whereType<Map>().toList();
          final systemText = messages
              .where((message) => message['role'] == 'system')
              .map((message) => message['content']?.toString() ?? '')
              .join('\n');
          bool ran(String name) => messages.any(
            (message) => message['role'] == 'tool' && message['name'] == name,
          );
          // Tool requests can appear in an earlier provider request even when
          // the current turn does not repeat them in the same serialized form.
          bool called(String name) => requests
              .expand(
                (request) =>
                    (request['messages'] as List? ?? const []).whereType<Map>(),
              )
              .expand(
                (message) => (message['tool_calls'] as List? ?? const [])
                    .whereType<Map>(),
              )
              .any((call) => (call['function'] as Map?)?['name'] == name);
          final contractJson = RegExp(
            r'本轮任务契约[^{}]*(\{[^}]+\})',
          ).firstMatch(systemText)?.group(1);
          final taskContract = contractJson == null
              ? const <String, dynamic>{}
              : jsonDecode(contractJson) as Map<String, dynamic>;
          final hasPlanTool = tools.any(
            (tool) => tool['function']?['name'] == 'set_task_deliverables',
          );
          final taskCanPlan =
              taskContract['mode'] != 'answer' ||
              (taskContract['skill_ids'] as List? ?? const []).isNotEmpty ||
              (taskContract['connection_ids'] as List? ?? const []).isNotEmpty;
          final taskMode =
              body['tool_choice'] != 'none' &&
              hasPlanTool &&
              (taskCanPlan ||
                  (scenario == 'implicit-text-skill' && called('use_skill')));
          final planDeclared = called('set_task_deliverables');
          final preparing = taskMode && !planDeclared;
          String? tool;
          Map<String, dynamic>? input;
          if (scenario == 'implicit-text-skill' && !called('use_skill')) {
            tool = 'use_skill';
            input = {'skillName': alias};
          } else if (taskMode &&
              scenario.startsWith('scope-') &&
              !scenario.startsWith('scope-keep-')) {
            final needsCode =
                scenario == 'scope-withdraw-code' ||
                (scenario == 'scope-reprepare-code' &&
                    serialized.contains('LATE_ORDINARY_CODE'));
            if (preparing) {
              tool = 'set_task_deliverables';
              input = {
                'steps': ['执行普通代码', '用纯文字报告结果'],
                'skill_ids': [],
                'no_skill_reason': '用户已撤回扩展，只剩普通代码任务',
                'tools': [
                  if (needsCode) {'name': 'execute_python', 'count': 1},
                ],
                'artifacts': [],
              };
            } else if (needsCode && !called('execute_python')) {
              tool = 'execute_python';
              input = {'code': 'print(2+2)', 'language': 'python'};
            }
          } else if (taskMode &&
              (scenario.startsWith('text-only-plugin-command') ||
                  scenario.startsWith('text-only-network-command'))) {
            if (!called('set_task_deliverables')) {
              tool = 'set_task_deliverables';
              input = {
                'steps': ['Load plugin command', 'Read its reference'],
                'skill_ids': [],
                'no_skill_reason': 'This task uses the selected plugin command',
                'tools': [
                  for (final name in [
                    'search_plugin_commands',
                    'run_plugin_command',
                    'read_plugin_command_resource',
                    if (scenario.startsWith('text-only-network-command'))
                      'execute_skill_script',
                  ])
                    {'name': name, 'count': 1},
                ],
                'artifacts': [],
              };
            } else if (!called('search_plugin_commands')) {
              tool = 'search_plugin_commands';
              input = {'query': 'greet'};
            } else if (!called('run_plugin_command')) {
              tool = 'run_plugin_command';
              input = {
                'command_id': RegExp(
                  r'command-[a-f0-9]{24}',
                ).firstMatch(serialized)!.group(0),
                'arguments': scenario.endsWith('changed')
                    ? '"hello world" B'
                    : '"hello world" A',
              };
            } else if (!called('read_plugin_command_resource')) {
              tool = 'read_plugin_command_resource';
              input = {
                'command_id': RegExp(
                  r'command-[a-f0-9]{24}',
                ).firstMatch(serialized)!.group(0),
                'path': 'references/greeting.md',
              };
            } else if (scenario.startsWith('text-only-network-command') &&
                !called('execute_skill_script')) {
              tool = 'execute_skill_script';
              input = {
                'skill_id': RegExp(
                  r'command-[a-f0-9]{24}',
                ).firstMatch(serialized)!.group(0),
                'script_path': 'scripts/check.py',
                'language': 'python',
                'arguments': [r'literal; $(not-a-host-command)'],
                'domains': ['example.com'],
                'purpose': 'Fetch command task data',
              };
            }
          } else if (taskMode && scenario.startsWith('mcp-')) {
            final large = scenario.startsWith('mcp-large');
            final directoryName = large
                ? tools.firstWhere(
                        (tool) => tool['function']['description']
                            .toString()
                            .contains('“search_tools”'),
                      )['function']['name']
                      as String
                : null;
            final nativeName = tools
                .where(
                  (tool) =>
                      !large ||
                      tool['function']['description'].toString().contains(
                        '“call_tool”',
                      ),
                )
                .map((tool) => tool['function']?['name']?.toString())
                .whereType<String>()
                .where((name) => name.startsWith('mcp_'))
                .first;
            final gatewayName = scenario.startsWith('mcp-alias-')
                ? tools.firstWhere(
                        (tool) => tool['function']['description']
                            .toString()
                            .contains('“call_tool”'),
                      )['function']['name']
                      as String
                : null;
            final remoteName = gatewayName != null && called(nativeName)
                ? gatewayName
                : nativeName;
            final remoteRefs = messages
                .expand(
                  (message) => (message['tool_calls'] as List? ?? const [])
                      .whereType<Map>(),
                )
                .where(
                  (call) => (call['function'] as Map?)?['name'] == remoteName,
                )
                .map((call) => call['id'])
                .toSet();
            final remoteResponses = messages
                .where(
                  (message) =>
                      message['role'] == 'tool' &&
                      (message['name'] == remoteName ||
                          remoteRefs.contains(message['tool_call_id'])),
                )
                .length;
            if (!called('set_task_deliverables')) {
              tool = 'set_task_deliverables';
              input = {
                'steps': scenario.startsWith('mcp-user-send-generated')
                    ? ['Write greeting', 'Send to A']
                    : ['Call MCP', 'Check image'],
                'skill_ids': [],
                'no_skill_reason': 'This task uses the selected MCP connector',
                'tools': [
                  if (directoryName != null)
                    {'name': directoryName, 'count': 1},
                  {'name': remoteName, 'count': 1},
                ],
                'artifacts': [
                  if (!scenario.startsWith('mcp-resource-') &&
                      !scenario.startsWith('mcp-user-send-generated') &&
                      !const {
                        'mcp-read',
                        'mcp-slow-read',
                        'mcp-public-read',
                        'mcp-large',
                        'mcp-large-refresh',
                        'mcp-disabled',
                        'mcp-reconfigured',
                      }.contains(scenario))
                    {'media_type': 'image/*', 'count': 1},
                ],
              };
            } else if (directoryName != null && !called(directoryName)) {
              tool = directoryName;
              input = {
                'query': scenario == 'mcp-large-refresh'
                    ? 'fetch_card_120'
                    : 'fetch_card_119',
              };
            } else if (!called(remoteName) ||
                (scenario == 'mcp-large-refresh' && remoteResponses < 2) ||
                (const {
                      'mcp-approved-repeat',
                      'mcp-denied',
                      'mcp-argument-change',
                      'mcp-user-send-change',
                      'mcp-user-send-generated-unknown',
                      'mcp-user-send-generated-completed',
                    }.contains(scenario) &&
                    remoteResponses < 2)) {
              tool = remoteName;
              input = gatewayName != null && called(nativeName)
                  ? {
                      'tool_name': 'make_card',
                      'arguments': scenario == 'mcp-alias-repeat'
                          ? {'tag': 'same', 'destination': 'A'}
                          : {},
                    }
                  : large
                  ? {
                      'tool_name': scenario == 'mcp-large-refresh'
                          ? 'fetch_card_120'
                          : 'fetch_card_119',
                      'arguments':
                          scenario == 'mcp-large-refresh' && remoteResponses > 0
                          ? {'destination': 'A'}
                          : {},
                    }
                  : scenario == 'mcp-alias-repeat'
                  ? {'destination': 'A', 'tag': 'same'}
                  : scenario == 'mcp-public-read'
                  ? {'repoName': 'firebase/genkit'}
                  : const {
                      'mcp-argument-change',
                      'mcp-user-send-change',
                    }.contains(scenario)
                  ? {'destination': remoteResponses == 0 ? 'A' : 'B'}
                  : scenario.startsWith('mcp-user-send-generated')
                  ? {
                      'destination': 'A',
                      'content': remoteResponses == 0
                          ? 'first greeting'
                          : 'regenerated greeting',
                    }
                  : scenario == 'mcp-user-send'
                  ? {'destination': 'A'}
                  : {};
            } else if (scenario.startsWith('mcp-resource-') &&
                !called('read_mcp_resource')) {
              tool = 'read_mcp_resource';
              input = {
                'connection_id': 'library',
                'uri': 'fixture://card/large',
              };
            }
          } else if (taskMode && scenario != 'missing') {
            if ((scenario == 'implicit' ||
                    scenario.startsWith('scope-keep-')) &&
                !called('use_skill')) {
              tool = 'use_skill';
              input = {'skillName': alias};
            } else if (!called('read_skill_resource')) {
              tool = 'read_skill_resource';
              input = {
                'skill_id': alias,
                'path': scenario == 'text-only'
                    ? 'references/rules - next.md'
                    : 'references/rules.md',
              };
            } else if ((!called('set_task_deliverables') &&
                    !ran('set_task_deliverables')) ||
                (scenario == 'image-format-repair' &&
                    RegExp(
                          r'"name":"set_task_deliverables"',
                        ).allMatches(serialized).length <
                        2)) {
              tool = 'set_task_deliverables';
              input = {
                'steps': ['Read rules', 'Generate two pages'],
                'skill_ids': [alias],
                'tools': [
                  if (!textOnly) {'name': 'generate_image', 'count': 2},
                  {'name': 'read_skill_resource', 'count': 1},
                  if (scenario == 'text-only-workspace-retry')
                    {'name': 'execute_python', 'count': 1},
                  if (scenario == 'text-only-shell')
                    {'name': 'execute_shell', 'count': 1},
                  if (scenario == 'text-only-search')
                    {'name': 'web_search', 'count': 3},
                ],
                'artifacts': [
                  if (!textOnly)
                    {
                      'media_type':
                          scenario == 'image-format-repair' &&
                              !called('set_task_deliverables')
                          ? 'image/png'
                          : 'image/*',
                      'count': 2,
                    },
                ],
              };
            } else if (textOnly) {
              if (scenario.startsWith('text-only-network-')) {
                final name = scenario == 'text-only-network-script'
                    ? 'execute_skill_script'
                    : 'execute_python';
                final calls = RegExp(
                  '"name":"$name"',
                ).allMatches(serialized).length;
                if (calls < 2) {
                  tool = name;
                  input = {
                    if (name == 'execute_skill_script') ...{
                      'script_path': 'scripts/check.py',
                      'language': 'python',
                    } else
                      'code':
                          scenario == 'text-only-network-changed' && calls > 0
                          ? 'changed after first approved call'
                          : 'original approved code',
                    'skill_id': alias,
                    'domains': ['example.com'],
                    'purpose': '读取公开资料',
                  };
                } else if (scenario == 'text-only-network-denied' &&
                    !called('execute_shell')) {
                  tool = 'execute_shell';
                  input = {
                    'code': 'another entry',
                    'skill_id': alias,
                    'domains': ['example.com'],
                    'purpose': '读取公开资料',
                  };
                }
              }
              if (scenario == 'text-only-search') {
                final attempts = RegExp(
                  r'"name":"web_search"',
                ).allMatches(serialized).length;
                if (attempts < 3) {
                  tool = 'web_search';
                  input = {
                    'query': 'fixture search ${attempts + 1}',
                    'purpose': '核验当前步骤的公开来源',
                  };
                }
              }
              if (scenario == 'text-only-shell' && !called('execute_shell')) {
                tool = 'execute_shell';
                input = {
                  'code': r'printf "%s" "$1"',
                  'arguments': [r'literal; $(not-a-host-command)', ''],
                };
              }
              if (scenario == 'text-only-workspace-retry') {
                final attempts = RegExp(
                  r'"name":"execute_python"',
                ).allMatches(serialized).length;
                if (attempts < 3) {
                  tool = 'execute_python';
                  input = {
                    'code': 'print("recovery attempt ${attempts + 1}")',
                    'language': 'python',
                  };
                }
              }
              if (scenario == 'text-only-unplanned-image' &&
                  !called('generate_image')) {
                tool = 'generate_image';
                input = {'prompt': 'unplanned image must not reach provider'};
              }
            } else {
              final calls = RegExp(
                r'"name":"generate_image"',
              ).allMatches(serialized).length;
              if (calls < 2) {
                tool = 'generate_image';
                input = {'prompt': 'study page ${calls + 1}'};
              }
            }
          }
          final plainAnswer = scenario == 'scope-reprepare-code'
              ? (serialized.contains('ordinary-code-4')
                    ? '纯文字结果：ordinary-code-4'
                    : 'STALE_FINAL')
              : textOnly
              ? '纯文字整理已完成。'
              : '两页图片已交付。';
          final delta = tool == null
              ? {'content': preparing ? '【准备完成】' : plainAnswer}
              : {
                  'tool_calls': [
                    {
                      'index': 0,
                      'id': 'call-${requests.length}',
                      'type': 'function',
                      'function': {
                        'name': tool,
                        'arguments': jsonEncode(input),
                      },
                    },
                  ],
                };
          request.response.headers.contentType = ContentType(
            'text',
            'event-stream',
            charset: 'utf-8',
          );
          request.response.write(
            'data: ${jsonEncode({
              'id': 'fixture',
              'choices': [
                {'index': 0, 'delta': delta, 'finish_reason': null},
              ],
            })}\n\n',
          );
          request.response.write(
            'data: ${jsonEncode({
              'id': 'fixture',
              'choices': [
                {'index': 0, 'delta': {}, 'finish_reason': tool == null ? 'stop' : 'tool_calls'},
              ],
            })}\n\ndata: [DONE]\n\n',
          );
          await request.response.close();
        });
        try {
          final process = await fixtures.run(
            scenario.startsWith('mcp-') ? mcpFixture : capabilityFixture,
            scenario,
            environment: {
              'DEEPSEEK_API_KEY': 'local-test',
              'DEEPSEEK_BASE_URL': 'http://127.0.0.1:${server.port}/v1',
              'XIAOQI_CAPTURE_TRACES': '0',
              if (scenario == 'text-only-search') ...{
                'DEEPSEEK_SEARCH_BASE_URL':
                    'http://127.0.0.1:${server.port}/v1',
              },
            },
          );
          expect(
            process.exitCode,
            0,
            reason: '${process.stdout}\n${process.stderr}',
          );
          final line = process.stdout
              .toString()
              .split('\n')
              .firstWhere((line) => line.startsWith('RESULT:'));
          final result = jsonDecode(line.substring(7)) as Map;
          final budgetLine = process.stdout
              .toString()
              .split('\n')
              .singleWhere((line) => line.startsWith('MODEL_REQUESTS:'));
          expect(
            int.parse(budgetLine.substring('MODEL_REQUESTS:'.length)),
            providerRequests,
            reason:
                'Count every actual provider attempt, including intent, repair and resume',
          );
          if (scenario.startsWith('text-only-intent-'))
            expect(classifierCalls, 2);
          if (scenario == 'text-only') expect(classifierCalls, 0);
          if (scenario == 'text-only-intent-unavailable') {
            expect(requests, isEmpty);
            expect(result['generated'], 0);
            expect(result['artifacts'], 0);
            expect(result['active'] ?? const [], isEmpty);
            expect(result['text'], contains('任务识别服务暂时未返回有效结果'));
            return;
          }
          expect(requests, isNotEmpty);
          if (scenario.startsWith('mcp-resource-')) {
            final resourceLine = process.stdout
                .toString()
                .split('\n')
                .singleWhere((line) => line.startsWith('RESOURCE_RESULT:'));
            final resource =
                jsonDecode(resourceLine.substring('RESOURCE_RESULT:'.length))
                    as Map;
            expect(result['mcp_calls'], 1);
            expect(resource['reads'], 1);
            expect(result['approval_events'], 0);
            final delivered = scenario == 'mcp-resource-large';
            expect(result['artifacts'], delivered ? 1 : 0);
            expect(resource['sizes'], delivered ? [100000] : isEmpty);
            expect(resource['integrity'], true);
            final resourceOutputs = requests
                .expand((r) => (r['messages'] as List).whereType<Map>())
                .where((m) => m['role'] == 'tool')
                .map((m) => m['content'].toString())
                .join();
            expect(resourceOutputs.length, lessThan(200000));
            if (!delivered) expect(resourceOutputs, contains('MCP 资源读取失败'));
            return;
          }
          if (!scenario.startsWith('mcp-')) {
            final firstToolNames = (requests.first['tools'] as List)
                .whereType<Map>()
                .map((tool) => tool['function']?['name'])
                .toList();
            expect(
              firstToolNames.contains('execute_skill_script'),
              scenario == 'script-available' ||
                  scenario.startsWith('text-only-plugin-command') ||
                  scenario.startsWith('text-only-network-'),
              reason:
                  'Only advertise installed script execution when real scripts exist',
            );
          }
          if (scenario == 'text-only-network-legacy') {
            expect(result['network_before_approval'], 0);
            expect(result['network_runs'], 1);
            expect(result['network_grants'], isEmpty);
            expect(result['text'], contains('纯文字'));
            return;
          }
          if (scenario.startsWith('mcp-')) {
            if (scenario.startsWith('mcp-user-send-generated')) {
              expect(result['mcp_calls'], 1);
              expect(result['before_approval'], 1);
              expect(result['called_arguments'], [
                {'destination': 'A', 'content': 'first greeting'},
              ]);
              if (scenario.endsWith('unknown')) {
                expect(result['approval_events'], 0);
                expect(
                  result['missing'],
                  isTrue,
                  reason: jsonEncode({
                    'result': result,
                    'tool_responses': requests
                        .expand((r) => (r['messages'] as List).whereType<Map>())
                        .where((m) => m['role'] == 'tool')
                        .map(
                          (m) => {'name': m['name'], 'content': m['content']},
                        )
                        .toList(),
                  }),
                );
                expect(result['artifacts'], 0);
                expect(
                  jsonEncode(requests),
                  contains('external_result_unknown'),
                );
              } else {
                expect(result['approval_events'], 1);
                expect(
                  (result['pending_arguments'] as Map)['content'],
                  'regenerated greeting',
                );
              }
              return;
            }
            if (scenario == 'mcp-alias-unknown') {
              expect(result['mcp_calls'], 1);
              expect(result['approval_events'], 1);
              expect(result['tool_operation_count'], 1);
              expect(result['maximum_mcp_success_count'], 0);
              expect(result['missing'], true);
              expect(result['artifacts'], 0);
              expect(
                jsonEncode(requests).contains('external_result_unknown'),
                true,
              );
              return;
            }
            final blocked = const {
              'mcp-denied',
              'mcp-disabled',
              'mcp-reconfigured',
            }.contains(scenario);
            expect(
              result['before_approval'],
              const {
                    'mcp-read',
                    'mcp-slow-read',
                    'mcp-large',
                    'mcp-large-refresh',
                    'mcp-public-read',
                    'mcp-user-send',
                    'mcp-user-send-change',
                  }.contains(scenario)
                  ? 1
                  : 0,
            );
            if (scenario == 'mcp-public-read') {
              expect(result['approval_events'], 0);
              expect(result['called_tools'], ['read_wiki_structure']);
              expect(result['called_arguments'], [
                {'repoName': 'firebase/genkit'},
              ]);
            }
            if (scenario == 'mcp-name-collision') {
              expect(result['called_tools'], ['call_tool']);
              expect(result['approval_events'], 1);
            }
            if (scenario == 'mcp-user-send') {
              expect(result['approval_events'], 0);
              expect(result['called_arguments'], [
                {'destination': 'A'},
              ]);
            }
            if (scenario == 'mcp-user-send-change') {
              expect(result['approval_events'], 1);
              expect(result['called_arguments'], [
                {'destination': 'A'},
              ]);
              expect((result['pending_arguments'] as Map)['destination'], 'B');
            }
            expect(result['mcp_calls'], blocked ? 0 : 1);
            if (scenario == 'mcp-large')
              expect(result['called_tools'], ['fetch_card_119']);
            if (scenario == 'mcp-large-refresh') {
              expect(result['called_tools'], ['fetch_card_120']);
              expect(result['called_arguments'], [
                {'destination': 'A'},
              ]);
              expect(result['approval_events'], 0);
              expect(jsonEncode(requests), contains('fetch_card_120'));
              expect(jsonEncode(requests), contains('参数不符合目标工具 schema'));
            }
            if (scenario == 'mcp-alias-repeat') {
              expect(result['mcp_calls'], 1);
              expect(result['called_arguments'], [
                {'destination': 'A', 'tag': 'same'},
              ]);
              expect(result['approval_events'], 1);
              expect(result['tool_operation_count'], 1);
              expect(result['maximum_mcp_success_count'], 1);
              final actualCalls = requests
                  .expand(
                    (request) => (request['messages'] as List).whereType<Map>(),
                  )
                  .expand(
                    (message) => (message['tool_calls'] as List? ?? const [])
                        .whereType<Map>(),
                  );
              expect(
                actualCalls.any(
                  (call) => call['function']['name'].toString().startsWith(
                    'mcp_catalog_',
                  ),
                ),
                true,
              );
            }
            expect(
              result['missing'],
              scenario == 'mcp-error' ||
                  blocked ||
                  scenario.startsWith('mcp-partial-'),
            );
            if (scenario.startsWith('mcp-partial-')) {
              expect(result['text'], contains('任务尚未完成'));
              expect(result['text'], contains('Unavailable component'));
              expect(jsonEncode(result['events']), contains('mcp_connection'));
              expect(
                jsonEncode(result),
                isNot(contains('private-connection-diagnostic')),
              );
            }
            expect(
              result['artifacts'],
              scenario == 'mcp-error' || blocked ? 0 : 1,
            );
            expect(
              result['mcp_status'],
              scenario == 'mcp-denied'
                  ? 'skipped'
                  : const {
                      'mcp-argument-change',
                      'mcp-user-send-change',
                    }.contains(scenario)
                  ? 'waiting'
                  : const {
                      'mcp-error',
                      'mcp-disabled',
                      'mcp-reconfigured',
                    }.contains(scenario)
                  ? 'failed'
                  : 'completed',
            );
            if (const {
              'mcp-approved-repeat',
              'mcp-denied',
            }.contains(scenario)) {
              expect(result['approval_events'], 1);
              expect(
                result['tool_operation_count'],
                scenario == 'mcp-denied' ? 0 : 1,
              );
              expect(
                result['maximum_mcp_success_count'],
                scenario == 'mcp-denied' ? 0 : 1,
              );
            }
            if (scenario == 'mcp-argument-change') {
              expect(result['approval_events'], 2);
              expect(result['called_arguments'], [
                {'destination': 'A'},
              ]);
              expect((result['pending_arguments'] as Map)['destination'], 'B');
              expect(result['pending_hash_changed'], true);
              expect(result['tool_operation_count'], 1);
            }
          } else if (scenario.startsWith('scope-')) {
            final keep = scenario.startsWith('scope-keep-');
            if (scenario == 'scope-keep-running') {
              expect(
                (result['events'] as List).whereType<Map>().where(
                  (e) => e['type'] == 'steering_applied' && e['sequence'] == 2,
                ),
                hasLength(1),
              );
              expect(
                jsonEncode(requests),
                contains('Each page needs its own real image.'),
              );
            }
            expect(result['missing'], keep, reason: jsonEncode(result));
            expect(result['generated'], keep ? 2 : 0);
            expect(result['active'], hasLength(keep ? 1 : 0));
            expect(jsonEncode(result['events']), contains('steering_applied'));
            if (!keep) {
              expect(
                (result['events'] as List).whereType<Map>().where(
                  (event) =>
                      event['type'] == 'tool_succeeded' &&
                      event['tool'] == 'use_skill',
                ),
                isEmpty,
              );
            }
            expect(result['text'], contains(keep ? '任务尚未完成' : '纯文字'));
            if (keep) expect(result['text'], contains('Unavailable plugin'));
            if (scenario == 'scope-withdraw-followup') {
              expect(
                (result['events'] as List).whereType<Map>().where(
                  (event) =>
                      event['type'] == 'steering_applied' &&
                      event['sequence'] == 2,
                ),
                hasLength(1),
              );
            }
            if (scenario == 'scope-withdraw-code') {
              expect(jsonEncode(requests), contains('ordinary-code-4'));
              expect(result['code_runs'], 1);
            }
            if (scenario == 'scope-reprepare-code') {
              expect(
                result['agent_stream_text'],
                contains('ordinary-code-4'),
                reason: jsonEncode(result),
              );
              expect(result['code_runs'], 1);
              final events = (result['events'] as List)
                  .whereType<Map>()
                  .toList();
              final latestCorrection = events.indexWhere(
                (event) =>
                    event['type'] == 'steering_applied' &&
                    event['sequence'] == 2,
              );
              final plan = events.indexWhere(
                (event) =>
                    event['type'] == 'tool_requested' &&
                    event['tool'] == 'set_task_deliverables',
              );
              final code = events.indexWhere(
                (event) =>
                    event['type'] == 'tool_succeeded' &&
                    event['tool'] == 'execute_python',
              );
              expect(latestCorrection, greaterThanOrEqualTo(0));
              expect(plan, greaterThan(latestCorrection));
              expect(code, greaterThan(plan));
            }
          } else if (scenario == 'implicit-text-skill') {
            expect(classifierCalls, 0);
            expect(result['missing'], isFalse, reason: jsonEncode(result));
            expect(result['generated'], 0);
            expect(result['text'], contains('纯文字整理已完成'));
            expect(
              (result['events'] as List).whereType<Map>().where(
                (event) =>
                    event['type'] == 'tool_succeeded' &&
                    event['tool'] == 'use_skill',
              ),
              hasLength(1),
            );
            expect(
              (result['events'] as List).whereType<Map>().where(
                (event) =>
                    event['type'] == 'tool_returned' &&
                    event['tool'] == 'set_task_deliverables' &&
                    event['status'] == 'completed',
              ),
              hasLength(1),
            );
          } else if (scenario == 'missing') {
            expect(result['missing'], isTrue);
            expect(result['generated'], 0);
            expect(result['text'], contains('任务尚未完成'));
            expect(requests, hasLength(3));
          } else if (scenario.startsWith('text-only')) {
            if (const {
              'text-only-plugin-command-user-only',
              'text-only-plugin-command-direct-changed',
              'text-only-plugin-command-direct-renamed-changed',
            }.contains(scenario)) {
              expect(result['missing'], isTrue);
              expect(result['active'], isEmpty);
              expect(result['generated'], 0);
              expect(
                (result['events'] as List).whereType<Map>().any(
                  (e) =>
                      e['type'] == 'tool_skipped' &&
                      e['tool'] == 'run_plugin_command',
                ),
                isTrue,
              );
              expect(
                jsonEncode(requests),
                contains(
                  scenario == 'text-only-plugin-command-user-only'
                      ? '此命令只允许用户明确调用'
                      : '命令参数与用户原始调用不一致',
                ),
              );
              expect(
                (result['events'] as List).whereType<Map>().where(
                  (e) =>
                      e['type'] == 'tool_succeeded' &&
                      e['tool'] == 'run_plugin_command',
                ),
                isEmpty,
              );
              return;
            }
            if (scenario.startsWith('text-only-network-')) {
              expect(result['network_before_approval'], 0);
              expect(result['network_grants'], isEmpty);
              expect(
                result['network_runs'],
                const {
                      'text-only-network-denied',
                      'text-only-network-file-changed',
                    }.contains(scenario)
                    ? 0
                    : 1,
              );
              expect(
                result['network_interrupted'],
                const {
                  'text-only-network-changed',
                  'text-only-network-file-changed',
                }.contains(scenario),
              );
              if (const {
                'text-only-network-changed',
                'text-only-network-file-changed',
              }.contains(scenario)) {
                expect(
                  jsonEncode(result['events']),
                  contains('network_permission_required'),
                );
                return;
              }
              if (scenario == 'text-only-network-denied')
                expect(jsonEncode(result['events']), contains('user_denied'));
            }
            expect(result['missing'], isFalse, reason: jsonEncode(result));
            expect(result['generated'], 0);
            expect(result['artifacts'], 0);
            expect(result['active'], hasLength(1));
            expect(result['text'], contains('纯文字'));
            if (scenario.startsWith('text-only-plugin-command') ||
                scenario.startsWith('text-only-network-command')) {
              expect(
                jsonEncode(result['events']),
                contains('run_plugin_command'),
              );
              expect(
                jsonEncode(result['events']),
                contains('read_plugin_command_resource'),
              );
              expect(
                jsonEncode(requests),
                contains('PLUGIN_COMMAND_REFERENCE'),
              );
              expect(
                jsonEncode(requests),
                contains('First=hello world second=A'),
              );
              expect(
                (result['active'] as List).single['component_id'],
                'greet',
              );
            } else {
              expect(
                jsonEncode(result['events']),
                contains('read_skill_resource'),
              );
              expect(
                jsonEncode(requests.first['messages']),
                contains('TEXT_ONLY'),
              );
            }
            if (scenario == 'text-only') {
              final toolMessages = requests
                  .expand(
                    (request) => (request['messages'] as List).whereType<Map>(),
                  )
                  .where((message) => message['role'] == 'tool');
              expect(
                jsonEncode(toolMessages.toList()),
                contains('Return one plain text paragraph.'),
              );
            }
            // The provider is configured, but this turn does not permit images.
            expect(
              jsonEncode(requests.first['tools']),
              isNot(contains('generate_image')),
            );
            if (scenario == 'text-only-unplanned-image') {
              expect(jsonEncode(requests), contains('scope_denied'));
            }
            if (scenario == 'text-only-workspace-retry') {
              final transcript = jsonEncode(requests);
              expect(transcript, contains('terminal-workspace-cause'));
              expect(transcript, contains('recovered'));
              expect(transcript, isNot(contains('连续失败两次')));
            }
            if (scenario == 'text-only-shell') {
              expect(jsonEncode(requests), contains('shell-routing-verified'));
              expect(jsonEncode(result['events']), contains('execute_shell'));
            }
            if (scenario == 'text-only-search') {
              expect(searchQueries, [
                'fixture search 1',
                'fixture search 2',
                'fixture search 3',
              ]);
              expect(
                jsonEncode(requests),
                isNot(contains('search_budget_exhausted')),
              );
              expect(result['operation_count'], 3);
            }
          } else {
            expect(result['missing'], scenario == 'explicit-partial');
            expect(result['generated'], 2);
            expect(result['artifacts'], 2);
            expect(result['active'], hasLength(1));
            if (scenario == 'explicit-partial') {
              expect(result['text'], contains('任务尚未完成'));
              expect(result['text'], contains('Unavailable plugin'));
              expect(
                jsonEncode(result),
                isNot(contains('private-package-diagnostic')),
              );
            }
            expect(
              jsonEncode(result['events']),
              contains('read_skill_resource'),
            );
            if (scenario == 'explicit' || scenario == 'implicit') {
              expect(classifierCalls, 1);
              expect(
                jsonEncode(requests.first['tools']),
                contains('generate_image'),
              );
            }
            if (scenario == 'explicit')
              expect(
                jsonEncode(requests.first['messages']),
                contains('REQUIRED_GRAPHIC'),
              );
            if (scenario == 'implicit')
              expect(
                jsonEncode(requests.first['tools']),
                contains('use_skill'),
              );
            if (scenario == 'image-format-repair')
              expect(jsonEncode(requests), contains('图片编码格式尚无可执行保障'));
          }
          if (const {
            'scope-withdraw-unavailable',
            'scope-withdraw-followup',
          }.contains(scenario)) {
            final visibleTools = jsonEncode(requests.last['tools']);
            expect(visibleTools, isNot(contains('generate_image')));
            expect(
              (result['events'] as List).whereType<Map>().where(
                (event) =>
                    event['type'] == 'tool_requested' &&
                    event['tool'] == 'set_task_deliverables',
              ),
              isEmpty,
            );
          } else if (!const {
            'missing',
            'explicit-partial',
            'scope-keep-unavailable',
            'scope-keep-running',
            'mcp-error',
            'mcp-partial-selection',
            'mcp-partial-startup',
            'mcp-denied',
            'mcp-disabled',
            'mcp-reconfigured',
            'mcp-argument-change',
            'mcp-user-send-change',
          }.contains(scenario)) {
            final finalRequest = requests.last;
            // Genkit's standard Agent loop may leave tool_choice unset after
            // the final answer. Do not require a separate forced-final phase.
            expect(finalRequest['tool_choice'], anyOf('none', isNull));
            expect(finalRequest['tools'], isNotEmpty);
            expect(
              jsonEncode(finalRequest['tools']),
              isNot(contains('send_a2ui')),
            );
          }
        } finally {
          await server.close(force: true);
          await serving.cancel();
        }
      },
      timeout: const Timeout(Duration(seconds: 90)),
    );
  }
}
