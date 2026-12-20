import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:test/test.dart';
import 'package:xiaoqi_genkit_server/src/skill_market.dart';

import 'support/agent_capability_chat_api_fixture.dart' as fixture;

String messageText(Object? content) => switch (content) {
  String() => content,
  List() => content.whereType<Map>().map((part) => part['text'] ?? '').join(),
  _ => '',
};

Map<String, dynamic> responseJson(Object? value) {
  for (var attempt = 0; value is String && attempt < 3; attempt++) {
    value = jsonDecode(value);
  }
  if (value is! Map)
    throw FormatException('Expected tool result object: $value');
  return Map<String, dynamic>.from(value);
}

void main() {
  checkChatFixture(notesOnly: false);
  checkChatFixture(notesOnly: true);
  checkChatFixture(notesOnly: false, filesOnly: true);
  checkChatFixture(notesOnly: false, memory: true);
  checkChatFixture(notesOnly: false, compression: true);
}

void checkChatFixture({
  required bool notesOnly,
  bool filesOnly = false,
  bool memory = false,
  bool compression = false,
}) {
  final name = compression
      ? 'context compression runs only via authenticated shortcut and branches'
      : memory
      ? 'memory skill discovers, interrupts, resumes with private context'
      : filesOnly
      ? 'file lookup resumes the same agent and reads the checked historical version'
      : notesOnly
      ? 'built-in notes replace the old official plugin and reach the device interrupt'
      : 'real remote Agent installs, resumes, isolates and privately creates';
  test(name, () async {
    final localModel = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final fixtureErrors = <String>[];
    final seenSkillReads = <String>[];
    var mcpRead = false;
    var mcpChoicesCalls = 0;
    var confirmations = 0;
    var marketSearches = 0;
    var reachedNativeNotes = false;
    var summaries = 0;
    const createPlanRef = 'create-skill-plan';
    const createFileRef = 'create-skill-file';
    const saveSkillRef = 'save-private-skill';
    const manageRef = 'manage-private';
    final serving = localModel.listen((request) async {
      try {
        final body = jsonDecode(await utf8.decoder.bind(request).join()) as Map;
        final messages = (body['messages'] as List).whereType<Map>().toList();
        final system = messages
            .where((message) => message['role'] == 'system')
            .map((message) => messageText(message['content']))
            .join('\n');
        final userText = messageText(
          messages.lastWhere(
            (message) => message['role'] == 'user',
            orElse: () => const {},
          )['content'],
        );
        if (userText == fixture.connect) {
          for (final (index, message) in messages.indexed) {
            final calls = message['tool_calls'];
            if (message['role'] != 'assistant' || calls is! List) continue;
            final expected = calls.whereType<Map>().map((call) => call['id']);
            final responses = messages
                .skip(index + 1)
                .takeWhile((part) => part['role'] == 'tool')
                .map((part) => part['tool_call_id']);
            fixture.expectThat(
              expected.join(',') == responses.join(','),
              'provider received unpaired MCP tool requests after resume',
              {'expected': expected.toList(), 'responses': responses.toList()},
            );
          }
        }
        String? tool;
        String? ref;
        Object? input;
        var output = 'fixture complete';
        Map<String, dynamic>? result(String callRef) {
          final message = messages
              .where(
                (message) =>
                    message['role'] == 'tool' &&
                    message['tool_call_id'] == callRef,
              )
              .lastOrNull;
          return message == null ? null : responseJson(message['content']);
        }

        if (system.contains('XIAOQI_TURN_INTENT_V1')) {
          final intent = responseJson(userText);
          final illustrate =
              intent['latest_user_request'] == fixture.combinedImageChat;
          if (illustrate) {
            fixture.expectThat(
              intent['current_ui_action'] == null,
              'the requested picture must come from the text alone',
              intent['current_ui_action'],
            );
          }
          output = jsonEncode({
            'mode': illustrate ? 'workflow' : 'answer',
            'answer_required': true,
            'image_count': illustrate ? 1 : 0,
            'skill_ids': [
              if (illustrate)
                for (final skill in (intent['skills'] as List).whereType<Map>())
                  if (skill['user_preferred'] == true) skill['id'],
            ],
            'connection_ids': [if (illustrate) fixture.selectedConnection],
            'target_artifact_id': null,
            'clarification': null,
          });
        } else if (system.contains('XIAOQI_ORIGINAL_USER_ACTION_V1')) {
          confirmations++;
          final intent = responseJson(userText);
          final known = intent['user_request'];
          final target = switch (known) {
            fixture.explicit || fixture.update => '沉浸复习技能',
            fixture.foreign || fixture.uninstall => '私人重点速记',
            fixture.create => null,
            _ => throw StateError('unexpected classifier request: $intent'),
          };
          output = jsonEncode({
            'authorized': known != fixture.update,
            'instruction': known,
            'arguments': {if (target != null) 'target': target},
            'generated_fields': [],
            'generation_instruction': '',
          });
        } else if (userText == fixture.filesChat) {
          final files = result('find-file');
          final read = result('read-file');
          if (files == null) {
            ref = 'find-file';
            tool = 'list_task_files';
            input = {'scope': 'library', 'query': '沉浸伴读'};
          } else if (read == null) {
            final entry = ((files['files'] as List).single as Map);
            ref = 'read-file';
            tool = 'read_task_material';
            input = {'material_id': entry['material_id'], 'mode': 'overview'};
          } else {
            fixture.expectThat(
              read['data']?['text'] == '{"width":320,"height":180}',
              'missing verified artifact body',
              read,
            );
            output = '画布为 320×180';
          }
        } else if (compression) {
          final prompt = jsonEncode(messages);
          if (system.contains('XIAOQI_CONTEXT_SUMMARY_V1')) {
            summaries++;
            fixture.expectThat(
              prompt.contains('ORIGINAL_421') &&
                  !prompt.contains('请压缩当前对话并继续') &&
                  !prompt.contains('load-421') &&
                  (body['tools'] as List? ?? const []).isEmpty,
              'summary contains live instructions or is allowed to invoke tools',
            );
            output = 'SUMMARY_421 保留头像。';
          } else if (userText == '先记下本轮的设计进度') {
            output = 'ORIGINAL_421 ${'这是早期的设计资料。' * 80}确认保留头像。';
          } else if (userText == '继续当前分支' || userText == '继续压缩前的分支') {
            final current = userText == '继续当前分支';
            fixture.expectThat(
              prompt.contains('SUMMARY_421') == current &&
                  prompt.contains('ORIGINAL_421') != current,
              'unexpected effective branch history',
            );
            output = current ? '摘要可用' : '原文可用';
          } else {
            fixture.expectThat(
              !system.contains('context-compression') &&
                  !jsonEncode(body['tools']).contains('compress_context'),
              'manual compression must not be offered to the model',
            );
            output = '请使用快捷操作';
          }
        } else if (memory) {
          final loaded = messages
              .where(
                (m) =>
                    m['role'] == 'tool' && m['tool_call_id'] == 'load-memory',
              )
              .firstOrNull;
          final recalled = result('recall-1');
          final writing = userText.contains('请记住');
          final deleting = userText.contains('请忘掉');
          if (result('write-1') case final receipt?) {
            fixture.expectThat(
              receipt['status'] == 'saved',
              'missing write result',
            );
            output = '已收到保存回执。';
          } else if (result('erase-1') case final receipt?) {
            fixture.expectThat(
              receipt['status'] == 'cancelled',
              'missing cancellation',
            );
            output = '取消删除。';
          } else if (recalled != null) {
            fixture.expectThat(
              userText.contains('PRIVATE_DEMO_318') &&
                  !jsonEncode(recalled).contains('PRIVATE_DEMO_318') &&
                  recalled['status'] == 'matched',
              'context was not isolated',
            );
            if (deleting) {
              tool = 'forget_memory';
              ref = 'erase-1';
              input = {'ref': 'r1', 'revision': 1};
            } else {
              output = '术语解释完成。';
            }
          } else if (loaded != null) {
            fixture.expectThat(
              messageText(loaded['content']).contains('recall_memory'),
              'missing skill body',
            );
            if (writing) {
              tool = 'update_memory';
              ref = 'write-1';
              input = {'action': 'add', 'quote': '我喜欢简短回答', 'scope': 'account'};
            } else {
              tool = 'recall_memory';
              ref = 'recall-1';
              input = {'query': '术语偏好'};
            }
          } else {
            fixture.expectThat(
              system.contains('memory-management') &&
                  (writing || system.contains('有匹配记忆')) &&
                  !userText.contains('PRIVATE_DEMO_318'),
              'missing hint or initial disclosure',
            );
            tool = 'use_skill';
            ref = 'load-memory';
            input = {'skillName': 'memory-management'};
          }
        } else if (userText == fixture.combinedChat ||
            userText == fixture.combinedImageChat) {
          final tools = (body['tools'] as List? ?? const [])
              .whereType<Map>()
              .map((entry) => entry['function'])
              .whereType<Map>();
          final preloads = system.split('当前已载入技能：').last;
          fixture.expectThat(
            preloads.contains('"id":"conversation-notes"') &&
                preloads.contains('"id":"web-screenshot"') &&
                preloads.contains('VERIFIED-PRIVATE-SKILL') &&
                tools.any((t) => t['name'] == 'manage_notes') &&
                tools.any((t) => t['name'] == 'browser_action') &&
                tools.any(
                  (t) =>
                      t['name'].toString().startsWith('mcp_') &&
                      t['description'].toString().contains('要用的工作区'),
                ),
            'all selected scopes must survive the original turn and device resume',
            tools.map((t) => t['name']).toList(),
          );
          if (result('combined-lookup') == null) {
            tool = 'manage_notes';
            ref = 'combined-lookup';
            input = {'action': 'search', 'query': '复习'};
          } else if (userText == fixture.combinedImageChat) {
            final image = result('combined-image-result');
            if (image == null) {
              fixture.expectThat(
                tools.any((t) => t['name'] == 'generate_image') &&
                    jsonEncode(result('combined-lookup')).contains('叶绿体'),
                'the text request and notes should both survive resume',
                tools.map((t) => t['name']).toList(),
              );
              tool = 'generate_image';
              ref = 'combined-image-result';
              input = {'prompt': '光合作用插画，叶绿体利用光能'};
            } else {
              fixture.expectThat(image['ok'] == true, 'image response', image);
              output = '叶绿体能利用光能。';
            }
          } else {
            output = '没有找到相关笔记。';
          }
        } else if (userText == fixture.notesChat) {
          const loadRef = 'load-conversation-notes';
          const writeRef = 'create-conversation-note';
          final saved = result(writeRef);
          final loaded = messages
              .where(
                (message) =>
                    message['role'] == 'tool' &&
                    message['tool_call_id'] == loadRef,
              )
              .lastOrNull;
          if (saved != null) {
            fixture.expectThat(
              saved['status'] == 'saved' &&
                  (saved['note'] as Map?)?['id'] == 42 &&
                  result('second-note')?['status'] == 'skipped' &&
                  messages
                          .where(
                            (m) => const {
                              writeRef,
                              'second-note',
                            }.contains(m['tool_call_id']),
                          )
                          .length ==
                      2,
              'each native note must have one distinct device receipt',
              saved,
            );
            reachedNativeNotes = true;
            output = '已保存采购运费。';
          } else if (loaded != null) {
            fixture.expectThat(
              messageText(loaded['content']).contains('manage_notes') &&
                  !messageText(
                    loaded['content'],
                  ).contains(fixture.notesSkillMarker),
              'ordinary chat did not load the built-in notes skill',
              loaded['content'],
            );
            tool = 'manage_notes';
            ref = writeRef;
            input = {'action': 'create', 'title': '采购运费', 'body': '单独估算运费。'};
          } else {
            fixture.expectThat(
              system.contains('conversation-notes') &&
                  !system.contains(fixture.notesSkillDescription),
              'ordinary chat should discover only the built-in notes skill',
              system
                  .split('\n')
                  .where((line) => line.contains('skill-'))
                  .toList(),
            );
            tool = 'use_skill';
            ref = loadRef;
            input = {'skillName': 'conversation-notes'};
          }
        } else if (userText == fixture.update) {
          final checked = result('check-update');
          final updated = result('apply-update');
          if (checked == null) {
            tool = 'manage_personal_capability';
            ref = 'check-update';
            input = {
              'action': 'check_update',
              'id':
                  'market-${SkillMarket.publicationId('publisher', 'explicit-cap')}',
            };
          } else if (updated == null) {
            fixture.expectThat(
              checked['update_available'] == true,
              'update did not discover the new version from the installed source',
              checked,
            );
            final current = checked['installed'] as Map;
            final candidate = checked['candidate'] as Map;
            tool = 'manage_personal_capability';
            ref = 'apply-update';
            input = {
              'action': 'update',
              'id': current['id'],
              'expected_revision': current['revision'],
              'publication_id': candidate['publication_id'],
              'publication_revision': candidate['publication_revision'],
            };
          } else {
            fixture.expectThat(
              updated['status'] == 'updated' &&
                  (updated['record'] as Map)['version_id'] == 'v2',
              'update did not return the installed v2 version',
              updated,
            );
            output = '已更新至 v2。';
          }
        } else if (userText == fixture.foreign ||
            userText == fixture.uninstall) {
          final managed = result(manageRef);
          final removing = userText == fixture.uninstall;
          if (managed == null) {
            tool = 'manage_personal_capability';
            ref = manageRef;
            input = {
              'action': removing ? 'uninstall' : 'disable',
              'id': 'private-cap',
              'expected_revision': removing ? 2 : 1,
            };
          } else {
            output = switch (managed['status']) {
              'uninstalled' => '已卸载。',
              'disabled' => '已停用。',
              _ => '本人列表未找到。',
            };
          }
        } else if (userText == fixture.connect) {
          final candidates = result('mcp-choices');
          final connected = result('mcp-picked');
          final plan = result('mcp-work-plan');
          final read = result('mcp-read');
          if (candidates == null) {
            mcpChoicesCalls++;
            tool = 'connect_capability_mcp';
            ref = 'mcp-choices';
            input = {'url': fixture.mcpUrl};
          } else if (connected == null) {
            fixture.expectThat(
              candidates['status'] == 'select_connection' &&
                  (candidates['connections'] as List)
                      .whereType<Map>()
                      .map((entry) => entry['id'])
                      .toSet()
                      .containsAll({
                        fixture.otherConnection,
                        fixture.selectedConnection,
                      }),
              'same-endpoint fixture must return two distinct connection choices',
              candidates,
            );
            tool = 'connect_capability_mcp';
            ref = 'mcp-picked';
            input = {'connection_id': fixture.selectedConnection};
          } else {
            fixture.expectThat(
              connected['status'] == 'ready' &&
                  (connected['connection'] as Map)['id'] ==
                      fixture.selectedConnection,
              'resumed connection result must match the exact host selection',
              connected,
            );
            final registered = (body['tools'] as List? ?? const [])
                .whereType<Map>()
                .map((row) => row['function'])
                .whereType<Map>()
                .where((candidate) {
                  final name = candidate['name'].toString();
                  final description = candidate['description'].toString();
                  return name.startsWith('mcp_') &&
                      description.contains('要用的工作区') &&
                      description.contains('fetch_card');
                })
                .singleOrNull;
            fixture.expectThat(
              registered != null,
              'resumed tool was not registered for the selected MCP',
            );
            final alias = registered!['name'] as String;
            if (plan == null) {
              tool = 'set_task_deliverables';
              ref = 'mcp-work-plan';
              input = {
                'steps': ['读取已选择工作区的笔记', '汇报实际读取结果'],
                'skill_ids': [],
                'no_skill_reason': '读取需要所选工作区的 MCP 工具。',
                'tools': [
                  {'name': alias, 'count': 1},
                ],
                'artifacts': [],
              };
            } else if (read == null) {
              fixture.expectThat(plan['ok'] == true, 'MCP plan rejected', plan);
              tool = alias;
              ref = 'mcp-read';
              input = {'destination': 'the-authorized-workspace-note'};
            } else {
              fixture.expectThat(
                read['status'] == 'completed' &&
                    jsonEncode(read).contains(fixture.mcpReadMarker),
                'actual MCP tool result missing',
                read,
              );
              mcpRead = true;
              output = fixture.mcpReadMarker;
            }
          }
        } else if (userText == fixture.create) {
          final plan = result(createPlanRef);
          final written = result(createFileRef);
          if (plan == null) {
            tool = 'set_task_deliverables';
            ref = createPlanRef;
            input = {
              'steps': ['编写规范', '保存到个人技能'],
              'skill_ids': [],
              'no_skill_reason': '创建的是新技能，使用宿主内置的创建能力。',
              'tools': [
                {'name': 'write_task_text_file', 'count': 1},
                {'name': 'save_private_skill', 'count': 1},
              ],
              'artifacts': [],
            };
          } else if (written == null) {
            fixture.expectThat(
              plan['ok'] == true,
              'creator plan rejected',
              plan,
            );
            tool = 'write_task_text_file';
            ref = createFileRef;
            input = {'path': 'SKILL.md', 'text': fixture.skillText};
          } else if (result(saveSkillRef) == null) {
            fixture.expectThat(
              written['ok'] == true,
              'writing skill file failed',
              written,
            );
            final artifact = (written['data'] as Map)['artifact'] as Map;
            tool = 'save_private_skill';
            ref = saveSkillRef;
            input = {
              'display_name': fixture.makerTitle,
              'description': '生成带易错点的考前笔记。',
              'prompt_example': '请帮我整理考前笔记。',
              'files': {'SKILL.md': artifact['id']},
            };
          } else {
            fixture.expectThat(
              result(saveSkillRef)?['status'] == 'enabled',
              'save tool did not deliver enabled receipt',
              result(saveSkillRef),
            );
            output = '已加入我的技能。';
          }
        } else {
          final caseName = switch (userText) {
            fixture.explicit => 'explicit',
            fixture.recommended => 'recommended',
            fixture.denied => 'denied',
            _ => throw StateError('unexpected task text: $userText'),
          };
          final searchRef = '$caseName-search';
          final installRef = '$caseName-install';
          final skillRef = '$caseName-use';
          final planRef = '$caseName-plan';
          final publication = SkillMarket.publicationId(
            'publisher',
            '$caseName-cap',
          );
          final found = result(searchRef);
          final installed = result(installRef);
          if (caseName != 'explicit' && found == null) {
            tool = 'search_capability_market';
            ref = searchRef;
            input = {'query': '复习', 'kind': 'skill'};
            marketSearches++;
          } else if (installed == null) {
            if (found != null) {
              fixture.expectThat(
                (found['candidates'] as List).any(
                  (entry) => (entry as Map)['publication_id'] == publication,
                ),
                'market search omitted fixture item',
                found,
              );
            }
            tool = 'manage_personal_capability';
            ref = installRef;
            input = {
              'action': 'install',
              'publication_id': publication,
              'publication_revision': 1,
            };
          } else if (installed['status'] == 'declined') {
            output = '用户拒绝，未安装。';
          } else {
            fixture.expectThat(
              installed['status'] == 'installed',
              'installation failed',
              installed,
            );
            final record = installed['record'] as Map;
            final component = "${record['id']}/${record['version_id']}/legacy";
            final alias =
                'skill-${sha256.convert(utf8.encode(component)).toString().substring(0, 24)}';
            final loaded = messages
                .where(
                  (message) =>
                      message['role'] == 'tool' &&
                      message['tool_call_id'] == skillRef,
                )
                .lastOrNull;
            if (loaded == null) {
              fixture.expectThat(
                system.contains(alias),
                'rebuilt Agent did not expose matching installed version',
                alias,
              );
              tool = 'use_skill';
              ref = skillRef;
              input = {'skillName': alias};
            } else {
              fixture.expectThat(
                messageText(
                  loaded['content'],
                ).contains('VERIFIED-PRIVATE-SKILL'),
                'resumed use_skill did not read persisted package bytes',
                loaded['content'],
              );
              final plan = result(planRef);
              if (plan == null) {
                tool = 'set_task_deliverables';
                ref = planRef;
                input = {
                  'steps': ['读取已经安装的复习规范', '按技能整理复习材料'],
                  'skill_ids': [alias],
                  'tools': [],
                  'artifacts': [],
                };
              } else {
                fixture.expectThat(
                  plan['ok'] == true,
                  'resumed plan was refused',
                  plan,
                );
                seenSkillReads.add(caseName);
                output = '原任务已使用 VERIFIED-PRIVATE-SKILL。';
              }
            }
          }
        }
        if (tool != null) {
          final tools = (body['tools'] as List? ?? const []).whereType<Map>();
          fixture.expectThat(
            tools.any((item) => (item['function'] as Map?)?['name'] == tool),
            'capability tool $tool not exposed for request',
            tools.map((e) => (e['function'] as Map?)?['name']).toList(),
          );
        }
        final assistant = tool == null
            ? {'role': 'assistant', 'content': output}
            : {
                'role': 'assistant',
                'tool_calls': [
                  {
                    'index': 0,
                    'id': ref,
                    'type': 'function',
                    'function': {'name': tool, 'arguments': jsonEncode(input)},
                  },
                  if (ref == 'create-conversation-note')
                    {
                      'index': 1,
                      'id': 'second-note',
                      'type': 'function',
                      'function': {
                        'name': 'manage_notes',
                        'arguments': jsonEncode({
                          'action': 'create',
                          'title': '运费备忘',
                          'body': '待确认。',
                        }),
                      },
                    },
                ],
              };
        final finish = tool == null ? 'stop' : 'tool_calls';
        if (body['stream'] == true) {
          request.response.headers.contentType = ContentType(
            'text',
            'event-stream',
            charset: 'utf-8',
          );
          for (final delta in [assistant, const <String, Object?>{}]) {
            request.response.write(
              'data: ${jsonEncode({
                'id': 'fixture',
                'choices': [
                  {'index': 0, 'delta': delta, 'finish_reason': delta.isEmpty ? finish : null},
                ],
              })}\n\n',
            );
          }
          request.response.write('data: [DONE]\n\n');
        } else {
          request.response.headers.contentType = ContentType.json;
          request.response.write(
            jsonEncode({
              'id': 'fixture',
              'choices': [
                {'index': 0, 'message': assistant, 'finish_reason': finish},
              ],
            }),
          );
        }
      } on Object catch (error, stack) {
        fixtureErrors.add('$error\n$stack');
        request.response.statusCode = HttpStatus.internalServerError;
      } finally {
        await request.response.close();
      }
    });
    try {
      final base = 'http://127.0.0.1:${localModel.port}/v1';
      final process = await Process.run(
        Platform.resolvedExecutable,
        [
          '--disable-dart-dev',
          '--packages=.dart_tool/package_config.json',
          'test/support/agent_capability_chat_api_fixture.dart',
          if (memory) '--memory',
          if (compression) '--compression',
          if (notesOnly) '--notes-only',
          if (filesOnly) '--files-only',
        ],
        environment: {
          'DEEPSEEK_API_KEY': 'chat-fixture',
          'DEEPSEEK_BASE_URL': base,
          'DEEPSEEK_SEARCH_BASE_URL': base,
          'XIAOQI_CAPTURE_TRACES': '0',
        },
        stdoutEncoding: utf8,
        stderrEncoding: utf8,
      );
      expect(
        fixtureErrors,
        isEmpty,
        reason: '${process.stdout}\n${process.stderr}',
      );
      expect(
        process.exitCode,
        0,
        reason: '${process.stdout}\n${process.stderr}',
      );
      expect(process.stdout, contains('CHAT_CAPABILITY_OK'));
      if (compression) {
        expect(summaries, 1);
        return;
      }
      if (filesOnly || memory) return;
      if (notesOnly) {
        expect(reachedNativeNotes, isTrue);
        return;
      }
      expect(seenSkillReads, ['explicit', 'recommended']);
      expect(marketSearches, 2);
      expect(mcpChoicesCalls, 1);
      expect(mcpRead, isTrue);
      expect(confirmations, greaterThanOrEqualTo(4));
    } finally {
      await localModel.close(force: true);
      await serving.cancel();
    }
  }, timeout: Timeout(Duration(minutes: 5)));
}
