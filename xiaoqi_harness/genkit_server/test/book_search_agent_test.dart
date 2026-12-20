import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:xiaoqi_genkit_server/src/book_search_query.dart';
import 'package:xiaoqi_genkit_server/src/model_limits.dart';

import 'support/compiled_runtime_fixture.dart';

void main() {
  test(
    'preserves explicit format and scopes linked print identifiers to the same book',
    () {
      const linked = {
        'title': '测试作品',
        'author': '测试作者',
        'isbn': '9787508630779',
      };
      final query = BookSearchQuery.fromTool(
        {'title': '测试作品', 'language': '简体中文', 'isbn': linked['isbn']},
        userText: '找《测试作品》中文版 PDF',
        linkedBook: linked,
      );
      expect(query.format, 'pdf');
      expect(query.language, '中文');
      expect(query.isbn, isEmpty);
      expect(query.referenceIsbn, linked['isbn']);
      expect(query.author, isEmpty);
      const jobs = {'title': '乔布斯的魔力演讲', 'author': '(美) 加洛'};
      for (final author in ['(美) 加洛', '加洛', 'Carmine Gallo']) {
        expect(
          BookSearchQuery.fromTool(
            {'title': jobs['title'], 'author': author},
            userText: '帮我找《乔布斯的魔力演讲》中文版',
            linkedBook: jobs,
          ).author,
          isEmpty,
        );
      }
      expect(
        BookSearchQuery.fromTool({
          'title': '呐喊',
          'author': '鲁迅',
        }, userText: '帮我找鲁迅的《呐喊》').author,
        '鲁迅',
      );
      expect(
        BookSearchQuery.fromTool(
          {'author': '加洛'},
          userText: '找该作者的其他作品',
          linkedBook: jobs,
        ).author,
        '加洛',
      );
      for (final other in [
        {'topic': '计算机入门'},
        {'title': '另一部作品'},
        {'title': '测试作品', 'author': '同名书的另一位作者'},
        {'author': '测试作者'},
      ]) {
        expect(
          BookSearchQuery.fromTool(
            other,
            userText: '再找一本 ${other['author'] ?? ''}',
            linkedBook: linked,
          ).referenceIsbn,
          isEmpty,
        );
      }
    },
  );

  test(
    'label-only messages clarify with public context but no prior tools, permissions or device work',
    () async {
      final model = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => model.close(force: true));
      final requests = <Map>[];
      model.listen((request) async {
        requests.add(
          jsonDecode(await utf8.decoder.bind(request).join()) as Map,
        );
        request.response.headers.contentType = ContentType(
          'text',
          'event-stream',
          charset: 'utf-8',
        );
        request.response.write(
          'data: ' +
              jsonEncode({
                'id': 'tag-response',
                'choices': [
                  {
                    'index': 0,
                    'delta': {
                      'content': requests.length == 3
                          ? '已经调用 memory-management'
                          : '你想用「${['创建技能', '超级笔记', '记忆管理', '不'][requests.length - 1]}」做什么？',
                    },
                    'finish_reason': 'stop',
                  },
                ],
              }) +
              '\n\ndata: [DONE]\n\n',
        );
        await request.response.close();
        // The final selection reaches a closed port, before any model chunk.
        if (requests.length == 4) await model.close();
      });
      final result = await runFixture(model.port, args: ['tag-submissions']);
      const labels = ['创建技能', '超级笔记', '记忆管理', '不'];
      expect(requests, hasLength(labels.length));
      expect(result['format'], '你想把什么内容做成表格？');
      expect(
        (result['format_events'] as List).whereType<Map>().any(
          (e) => e['type'].toString().startsWith('tool_'),
        ),
        isFalse,
      );
      final offline = result['records'].last as Map;
      expect(offline['id'], 'find-skills');
      expect(offline['text'], contains('Find Skills'));
      expect(offline['text'], contains('做什么'));
      expect(offline['saved'], offline['text']);
      expect(offline['awaiting'], isFalse);
      for (final (i, label) in labels.indexed) {
        final messages = (requests[i]['messages'] as List).whereType<Map>();
        final dialogue = messages.where((m) => m['role'] != 'system').toList();
        expect(dialogue.map((m) => m['role']), ['user', 'assistant', 'user']);
        expect(jsonEncode(dialogue.first['content']), contains('继续查上一份资料'));
        expect(jsonEncode(dialogue[1]['content']), contains('好的'));
        expect(
          jsonEncode(messages.toList()),
          isNot(contains('PRIVATE_PRIOR_RESULT')),
        );
        final user = dialogue.last;
        final systemText = jsonEncode(
          messages.where((m) => m['role'] == 'system').toList(),
        );
        expect(systemText, isNot(contains('<skills>')));
        expect(requests[i]['tools'], anyOf(isNull, isEmpty));
        expect(user['content'], [
          {'type': 'text', 'text': label},
        ]);
        final record = result['records'][i] as Map;
        expect(record['text'], contains(label));
        expect(record['text'], isNot(contains('memory-management')));
        expect(record['saved'], record['text']);
        expect(record['awaiting'], isFalse);
        expect(
          (record['events'] as List).whereType<Map>().where(
            (e) => e['type'].toString().startsWith('tool_'),
          ),
          isEmpty,
        );
      }
    },
    timeout: Timeout(Duration(minutes: 2)),
  );

  for (final consecutiveRepeats in [false, true]) {
    test(
      consecutiveRepeats
          ? 'modal reserves an answer after two consecutive repeated queries'
          : 'modal counts repeated requests against the five action budget',
      () async {
        final model = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => model.close(force: true));
        final toolResults = <Map>[];
        var observedTools = <String>[];
        var observedSystem = '';
        var calls = 0;
        final toolChoices = <Object?>[];
        final queries = consecutiveRepeats ? [1] : [1, 2, 1, 3, 4, 2, 5];
        final expectedSearches = consecutiveRepeats ? 1 : 4;
        final expectedAnswer = consecutiveRepeats
            ? '尝试了一轮，暂未找到指定版次。找到一份替代版入口，请你确认。'
            : '五轮仍未找到符合条件的下载入口。';
        model.listen((request) async {
          final body =
              jsonDecode(await utf8.decoder.bind(request).join()) as Map;
          final messages = (body['messages'] as List).whereType<Map>();
          observedTools = [
            for (final tool in (body['tools'] as List).whereType<Map>())
              tool['function']['name'] as String,
          ];
          observedSystem = messages
              .where((m) => m['role'] == 'system')
              .map((m) => m['content'])
              .join('\n');
          final responses = messages.where(
            (message) => message['role'] == 'tool',
          );
          toolResults
            ..clear()
            ..addAll(
              responses.map((message) {
                final output = jsonDecode(message['content'] as String);
                return (output is String ? jsonDecode(output) : output) as Map;
              }),
            );
          calls++;
          final toolChoice = body['tool_choice'];
          toolChoices.add(toolChoice);
          final shouldSearch = toolChoice != 'none';
          final delta = shouldSearch
              ? {
                  'tool_calls': [
                    {
                      'index': 0,
                      'id': 'call-$calls',
                      'type': 'function',
                      'function': {
                        'name': 'find_book_material',
                        'arguments': jsonEncode({
                          'title': 'Hello 算法',
                          'topic':
                              'alias-${queries[(calls - 1) % queries.length]}',
                        }),
                      },
                    },
                  ],
                }
              : {'content': expectedAnswer};
          request.response.headers.contentType = ContentType(
            'text',
            'event-stream',
            charset: 'utf-8',
          );
          request.response.write(
            'data: ${jsonEncode({
              'id': 'book-search-fixture',
              'choices': [
                {'index': 0, 'delta': delta, 'finish_reason': shouldSearch ? 'tool_calls' : 'stop'},
              ],
            })}\n\ndata: [DONE]\n\n',
          );
          await request.response.close();
        });

        final output = await runFixture(
          model.port,
          args: consecutiveRepeats ? ['alternate'] : const [],
        );
        expect(output['text'], expectedAnswer);
        expect((output['search'] as Map)['status'], 'complete');
        expect(output['starts'], expectedSearches);
        expect(output['attempts'], expectedSearches);
        expect(output['operation_count'], expectedSearches);
        expect(output['acquisitions'], 0);
        expect(calls, consecutiveRepeats ? 4 : 6);
        expect(toolChoices.where((choice) => choice == 'none'), hasLength(1));
        expect(toolChoices.last, 'none');
        expect(
          observedTools,
          containsAll([
            'find_book_material',
            'web_search',
            'web_fetch',
            'inspect_book_source',
            'use_skill',
          ]),
        );
        expect(observedSystem, contains('你是 π'));
        expect(observedSystem, contains('找书入口上下文'));
        expect(observedSystem, isNot(contains('publicationYear 是来源注明的出版年份')));
        expect(observedSystem, isNot(contains('Rendering UI with A2UI')));
        expect(toolResults, hasLength(consecutiveRepeats ? 3 : 5));
        expect(
          toolResults.map((result) => result['attemptsUsed']),
          consecutiveRepeats ? [1, 1, 1] : [1, 2, 2, 3, 4],
        );
        expect(
          toolResults.map((result) => result['requestOutcome']),
          consecutiveRepeats
              ? ['searched', 'reused', 'reused']
              : ['searched', 'searched', 'reused', 'searched', 'searched'],
        );
        expect(toolResults.first['attemptsUsed'], 1);
        expect(toolResults.first['candidates'].single['importable'], isFalse);
        expect(toolResults.last['attemptsUsed'], expectedSearches);
        expect(toolResults.last['attemptsRemaining'], 5 - expectedSearches);
        expect(
          toolResults.last['attemptedCriteria'],
          hasLength(expectedSearches),
        );
        expect(toolResults.last['candidates'].last['importable'], isFalse);
        if (consecutiveRepeats) {
          final alternative = toolResults.last['candidates'].single as Map;
          expect(alternative['verified'], isFalse);
          expect(alternative['downloadable'], isTrue);
          expect(alternative['candidateToken'], isA<String>());
          expect(alternative['confirmationReason'], contains('1.2.0'));
        }
        expect(toolResults.last['exhausted'] == true, isFalse);
        expect(toolResults.first, containsPair('id', 'test-book-search-turn'));
        expect(toolResults.first, containsPair('status', 'complete'));
      },
      // This integration fixture starts a fresh Dart VM with the full Agent runtime.
      timeout: const Timeout(Duration(minutes: 2)),
    );
  }

  test(
    'loads the skill and follows a tool result to the verified source entry',
    () async {
      final model = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => model.close(force: true));
      var calls = 0;
      final seen = <Map>[];
      model.listen((request) async {
        final body = jsonDecode(await utf8.decoder.bind(request).join()) as Map;
        seen.add(body);
        final tools = (body['messages'] as List)
            .whereType<Map>()
            .where((row) => row['role'] == 'tool')
            .toList();
        calls++;
        final previous = tools.isEmpty
            ? null
            : jsonDecode(tools.last['content'] as String);
        final candidates = previous is Map
            ? previous['candidates'] as List?
            : null;
        final candidate = candidates?.firstOrNull;
        final sourceRef = candidate is Map ? candidate['sourceRef'] : null;
        final (tool, arguments) = switch (calls) {
          1 => ('use_skill', {'skillName': 'online-book-search'}),
          2 => ('find_book_material', {'title': 'Hello 算法'}),
          3 => (
            'inspect_book_source',
            {'title': 'Hello 算法', 'source_ref': sourceRef},
          ),
          _ => ('', <String, Object?>{}),
        };
        final delta = tool.isEmpty
            ? {'content': '已找到文件入口。'}
            : {
                'tool_calls': [
                  {
                    'index': 0,
                    'id': 'call-$calls',
                    'type': 'function',
                    'function': {
                      'name': tool,
                      'arguments': jsonEncode(arguments),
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
            'id': 'book-correction-fixture',
            'choices': [
              {'index': 0, 'delta': delta, 'finish_reason': tool.isEmpty ? 'stop' : 'tool_calls'},
            ],
          })}\n\ndata: [DONE]\n\n',
        );
        await request.response.close();
      });
      final out = await runFixture(model.port, args: ['correction']);
      expect(calls, 4);
      expect(jsonEncode(seen[1]['messages']), contains('根据实际失败决定下一步'));
      expect(
        jsonEncode(seen[2]['messages']),
        contains('no_matching_book_file_evidence'),
      );
      expect(seen[3]['tool_choice'], 'none');
      expect(
        (out['search']['candidates'] as List).last['id'],
        'checked-release',
      );
      expect(out['acquisitions'], 0);
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );

  for (final malformedAnswer in [false, true]) {
    test(
      'exact download entry finishes without acquiring a file (fallback=$malformedAnswer)',
      () async {
        final model = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => model.close(force: true));
        final requests = <Map>[];
        const answer = '已找到下载入口，点击下载并导入后会获取并核验文件。';
        model.listen((request) async {
          final body =
              jsonDecode(await utf8.decoder.bind(request).join()) as Map;
          requests.add(body);
          final first = requests.length == 1;
          final delta = first || malformedAnswer
              ? {
                  'reasoning_content': 'fixture reasoning for tool continuity',
                  'tool_calls': [
                    {
                      'index': 0,
                      'id': 'call-${requests.length}',
                      'type': 'function',
                      'function': {
                        'name': 'find_book_material',
                        'arguments': jsonEncode({'title': 'Hello 算法'}),
                      },
                    },
                  ],
                }
              : {'content': answer};
          request.response.headers.contentType = ContentType(
            'text',
            'event-stream',
            charset: 'utf-8',
          );
          request.response.write(
            'data: ${jsonEncode({
              'id': 'book-search-fixture',
              'choices': [
                {'index': 0, 'delta': delta, 'finish_reason': first || malformedAnswer ? 'tool_calls' : 'stop'},
              ],
            })}\n\ndata: [DONE]\n\n',
          );
          await request.response.close();
        });

        final output = await runFixture(model.port, args: ['downloadable']);
        expect(requests, hasLength(2));
        for (final request in requests) {
          expect(request['model'], ModelLimits.siliconFlowBookSearchModel);
          expect(request['enable_thinking'], isTrue);
          expect(request['reasoning_effort'], 'high');
          expect(request['thinking'], isNull);
          expect(request['max_tokens'], 8192);
          expect(request['max_completion_tokens'], isNull);
        }
        final priorToolRequest = (requests.last['messages'] as List)
            .whereType<Map>()
            .firstWhere((message) => message['tool_calls'] is List);
        expect(
          priorToolRequest['reasoning_content'],
          'fixture reasoning for tool continuity',
        );
        expect(requests.last['tool_choice'], 'none');
        expect(output['starts'], 1);
        expect(output['attempts'], 1);
        expect(output['operation_count'], 1);
        expect(output['acquisitions'], 0);
        final search = output['search'] as Map;
        expect(search['attemptsRemaining'], 4);
        final candidate = (search['candidates'] as List).single as Map;
        expect(candidate['downloadable'], isTrue);
        expect(candidate['verified'], isFalse);
        expect(candidate['importable'], isFalse);
        expect(candidate['confirmationReason'], isNull);
        expect(candidate['fileSha256'], isNull);
        expect(candidate['downloadUrl'], isNull);
        if (malformedAnswer) {
          expect(output['text'], contains('获取入口'));
          expect(output['text'], contains('点击「下载并导入」后'));
          expect(output['text'], isNot(contains('已核验')));
        } else {
          expect(output['text'], answer);
        }
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );
  }

  test(
    'modal preserves an unverified alternate entry after malformed provider output',
    () async {
      final model = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => model.close(force: true));
      var calls = 0;
      final requests = <Map>[];
      model.listen((request) async {
        final body = jsonDecode(await utf8.decoder.bind(request).join()) as Map;
        requests.add(body);
        calls++;
        final isTool = calls < 4;
        final delta = isTool
            ? {
                'tool_calls': [
                  {
                    'index': 0,
                    'id': 'call-$calls',
                    'type': 'function',
                    'function': {
                      'name': calls == 2 ? 'author' : 'find_book_material',
                      'arguments': jsonEncode({
                        'title': calls == 1 ? 'Hello 算法' : 'Hello Algo',
                      }),
                    },
                  },
                ],
              }
            : {'content': '检索结束。<｜DSML｜calls>author'};
        request.response.headers.contentType = ContentType(
          'text',
          'event-stream',
          charset: 'utf-8',
        );
        request.response.write(
          'data: ${jsonEncode({
            'id': 'book-search-fixture',
            'choices': [
              {'index': 0, 'delta': delta, 'finish_reason': isTool ? 'tool_calls' : 'stop'},
            ],
          })}\n\ndata: [DONE]\n\n',
        );
        await request.response.close();
      });

      final output = await runFixture(model.port, args: ['alternate']);
      expect(calls, 4);
      expect(output['starts'], 2);
      expect(output['attempts'], 2);
      expect(output['operation_count'], 2);
      expect(output['acquisitions'], 0);
      expect(output['text'], contains('暂未找到符合条件的电子书获取入口'));
      expect(output['text'], contains('替代版的获取入口'));
      expect(output['text'], isNot(contains('已核验')));
      expect(output['text'], isNot(contains('DSML')));
      final search = output['search'] as Map;
      final alternative = (search['candidates'] as List).single as Map;
      expect(alternative['edition'], '1.3.0');
      expect(alternative['verified'], isFalse);
      expect(alternative['downloadable'], isTrue);
      expect(alternative['candidateToken'], isA<String>());
      expect(alternative['importable'], isFalse);
      expect(alternative['confirmationReason'], contains('1.2.0'));
      final retry = (requests[2]['messages'] as List).last as Map;
      expect(retry['content'], contains('author 等字段是参数名'));
      expect(
        jsonEncode(requests.last['messages']),
        isNot(contains('"name":"author"')),
      );
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test(
    'ordinary chat and reading discussion send native thinking requests',
    () async {
      final model = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => model.close(force: true));
      final requests = <Map>[];
      model.listen((request) async {
        requests.add(
          jsonDecode(await utf8.decoder.bind(request).join()) as Map,
        );
        request.response.headers.contentType = ContentType(
          'text',
          'event-stream',
          charset: 'utf-8',
        );
        request.response.write(
          'data: ${jsonEncode({
            'id': 'ordinary-fixture',
            'choices': [
              {
                'index': 0,
                'delta': {'content': '普通聊天回复。'},
                'finish_reason': 'stop',
              },
            ],
          })}\n\ndata: [DONE]\n\n',
        );
        await request.response.close();
      });
      const deepseek = 'deepseek-flash';
      const cases = [
        ('low', false, 'low'),
        ('high', false, 'high'),
        ('max', false, 'max'),
        (null, false, 'high'),
        ('max', true, 'max'),
      ];
      final output = await runFixture(
        model.port,
        args: [
          'reasoning',
          jsonEncode([
            for (final (level, reading, _) in cases)
              {
                'model_id': deepseek,
                if (level != null) 'reasoning_level': level,
                if (reading) '_reading_discussion': true,
              },
          ]),
        ],
      );
      expect(output['answers'], List.filled(cases.length, '普通聊天回复。'));
      expect(requests, hasLength(cases.length));
      for (final (index, (_, _, wireEffort)) in cases.indexed) {
        final request = requests[index];
        expect(request['model'], deepseek);
        expect(request['thinking'], {'type': 'enabled'});
        expect(request['reasoning_effort'], wireEffort);
        for (final name in [
          'find_book_material',
          'inspect_book_source',
          'online-book-search',
        ]) {
          expect(jsonEncode(request), isNot(contains(name)));
        }
        expect(request['enable_thinking'], isNull);
        expect(request['max_tokens'], 393216);
        expect(request.containsKey('max_completion_tokens'), isFalse);
      }
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );
  test(
    'reading provides inline references and uses the separate source card for an explicit request',
    () async {
      final model = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => model.close(force: true));
      final requests = <Map>[];
      model.listen((request) async {
        final body = jsonDecode(await utf8.decoder.bind(request).join()) as Map;
        if (jsonEncode(body['messages']).contains('XIAOQI_TURN_INTENT_V1')) {
          request.response.headers.contentType = ContentType.json;
          request.response.write(
            jsonEncode({
              'id': 'reading-intent-fixture',
              'choices': [
                {
                  'index': 0,
                  'message': {
                    'role': 'assistant',
                    'content': jsonEncode({
                      'mode': 'answer',
                      'image_count': 0,
                      'answer_required': true,
                      'skill_ids': [],
                      'connection_ids': [],
                      'target_artifact_id': null,
                      'clarification': null,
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
        requests.add(body);
        final call = requests.length;
        final lookup = call == 2 || call == 4 || call == 6;
        final delta = lookup
            ? {
                'reasoning_content': '需要核对书中的出处。',
                'tool_calls': [
                  {
                    'index': 0,
                    'id': 'lookup-$call',
                    'type': 'function',
                    'function': {
                      'name': 'read_task_material',
                      'arguments': jsonEncode({
                        'material_id': call == 6
                            ? 'learning-7-reading-book-reference-book'
                            : 'fixture-material',
                        if (call == 6) 'local_candidate': 1,
                        'mode': 'query',
                        'query': '花园小径',
                        'show_sources': true,
                      }),
                    },
                  },
                ],
              }
            : {
                'content': switch (call) {
                  1 => 'Garden path.',
                  3 => '小径是花园里供步行的小路。',
                  7 => '参考书讲到花园小径。',
                  _ => '',
                },
              };
        request.response.headers.contentType = ContentType(
          'text',
          'event-stream',
          charset: 'utf-8',
        );
        request.response.write(
          'data: ${jsonEncode({
            'id': 'reading-citations-fixture',
            'choices': [
              {'index': 0, 'delta': delta, 'finish_reason': lookup ? 'tool_calls' : 'stop'},
            ],
          })}\n\ndata: [DONE]\n\n',
        );
        await request.response.close();
      });

      final output = await runFixture(model.port, args: ['reading-citations']);
      expect(requests.length, 7, reason: jsonEncode(output));
      expect(
        jsonEncode(requests[5]['messages']),
        contains('本机语义候选 local_candidate 1–1'),
      );
      expect(
        jsonEncode(requests.first['tools']),
        contains('read_task_material'),
      );
      final initialMessages = jsonEncode(requests.first['messages']);
      expect(initialMessages, contains('你是 π'));
      expect(initialMessages, contains('阅读伴读'));
      expect(initialMessages, contains('pi-source:'));
      expect(initialMessages, isNot(contains('核实的出处由 A2UI 展示')));
      expect(initialMessages, isNot(contains('回答必须说明实际阅读范围')));
      expect(initialMessages, isNot(contains('沿着花园小径走到了门口')));

      final turns = (output['turns'] as List).cast<Map>();
      final direct = turns.first;
      expect(direct['text'], 'Garden path.');
      final directEvents = (direct['events'] as List).cast<Map>();
      expect(
        directEvents.where(
          (event) =>
              event['type'] == 'reading_evidence' ||
              event['type'] == 'reading_material' ||
              event['tool'] == 'read_task_material',
        ),
        isEmpty,
      );
      final checked = turns[1];
      final checkedEvents = (checked['events'] as List).cast<Map>();
      expect(checked['text'], '小径是花园里供步行的小路。');
      expect(
        checkedEvents.any((event) => event['tool'] == 'read_task_material'),
        isTrue,
      );
      expect(
        checkedEvents.any((event) => event['type'] == 'reading_evidence'),
        isFalse,
      );
      expect(
        checkedEvents.any(
          (event) =>
              event['type'] == 'material_evidence' &&
              (event['references'] as List).whereType<Map>().any(
                (r) =>
                    r['material_id'] == 'fixture-material' && r['page'] == 21,
              ),
        ),
        isTrue,
      );
      final cited = turns[2];
      expect(cited['text'], isEmpty);
      final evidence = (cited['events'] as List).cast<Map>().singleWhere(
        (event) => event['type'] == 'reading_evidence',
      );
      final reference = (evidence['references'] as List).single as Map;
      expect(reference['page'], 21);
      expect(reference['quote'], '沿着花园小径走到了门口。');
      expect(reference['source_version'], 'b' * 64);
      expect(reference['presentation'], 'a2ui');

      final knowledgeTurn = turns.last;
      expect(knowledgeTurn['text'], '参考书讲到花园小径。');
      final knowledgeEvents = (knowledgeTurn['events'] as List).cast<Map>();
      expect(
        knowledgeEvents.where((event) => event['type'] == 'reading_evidence'),
        isEmpty,
      );
      final genericCitation = knowledgeEvents.singleWhere(
        (event) => event['type'] == 'material_evidence',
      );
      final knowledgeSource =
          (genericCitation['references'] as List).single as Map;
      expect(
        knowledgeSource['material_id'],
        'learning-7-reading-book-reference-book',
      );
      expect(knowledgeSource['source_version'], 'd' * 64);
      expect(knowledgeSource['page'], 21);
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );
  test(
    'compressed follow-ups can reread evidence only on its authorized edition and branch',
    () async {
      final model = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => model.close(force: true));
      final visible = <String, bool>{};
      String? sourceId;
      var summaries = 0;
      var reads = 0;
      Map? replayResult;
      Map? reread;
      model.listen((request) async {
        final body = jsonDecode(await utf8.decoder.bind(request).join()) as Map;
        final messages = (body['messages'] as List).cast<Map>();
        final system = messages
            .where((m) => m['role'] == 'system')
            .map((m) => m['content'])
            .join('\n');
        if (system.contains('XIAOQI_CONTEXT_SUMMARY_V1')) {
          summaries++;
          request.response.headers.contentType = ContentType.json;
          request.response.write(
            jsonEncode({
              'id': 'summary',
              'choices': [
                {
                  'index': 0,
                  'message': {
                    'role': 'assistant',
                    'content': 'Earlier turns discussed a book.',
                  },
                  'finish_reason': 'stop',
                },
              ],
            }),
          );
          await request.response.close();
          return;
        }

        final latest = messages
            .lastWhere((m) => m['role'] == 'user')['content']
            .toString();
        final wire = messages.map((m) => m['content']).join('\n');
        final closingRead = messages.last['role'] == 'tool';
        final name = (body['tools'] as List? ?? const [])
            .whereType<Map>()
            .map((tool) => tool['function']['name'])
            .where((name) => name == 'read_task_material')
            .firstOrNull;
        final material = RegExp(
          r'material_id: ([^,\s)]+)',
        ).firstMatch(system)?.group(1);
        Map<String, Object?>? arguments;
        var reply = '已记录。';
        if (closingRead) {
          final json = jsonDecode(messages.last['content'] as String);
          final result = (json is String ? jsonDecode(json) : json) as Map;
          if (latest.contains('旧版引用 ID')) {
            replayResult = result;
          } else if (result['ok'] == true && result['sources'] is List) {
            reads++;
            sourceId ??= result['sources'][0]['source_id'] as String;
            if (latest.contains('请重读上一段')) reread = result;
          }
        } else if (name != null &&
            material != null &&
            latest.contains('查一下花园小径')) {
          arguments = {
            'material_id': material,
            'mode': 'query',
            'query': '花园小径',
          };
        } else if (latest.contains('讨论其他问题')) {
          reply = '一般的讨论。' + 'A' * 88000;
        } else {
          final hasEvidence = sourceId != null && wire.contains(sourceId!);
          if (latest.contains('请重读上一段')) {
            visible['follow'] = hasEvidence;
            final cited = RegExp(
              r'"source_id"\s*:\s*"([a-f0-9]{64})"',
            ).firstMatch(wire)?.group(1);
            if (cited != null && name != null && material != null) {
              arguments = {
                'material_id': material,
                'mode': 'query',
                'source_id': cited,
              };
            }
          } else if (latest.contains('另一分支')) {
            visible['sibling'] = hasEvidence;
          } else if (latest.contains('换版后')) {
            visible['edition'] = hasEvidence;
          } else if (latest.contains('撤销资料后')) {
            visible['revoked'] = hasEvidence;
          } else if (latest.contains('旧版引用 ID') &&
              name != null &&
              material != null) {
            final oldId = RegExp(
              r'旧版引用 ID ([a-f0-9]{64})',
            ).firstMatch(latest)!.group(1);
            arguments = {
              'material_id': material,
              'mode': 'query',
              'source_id': oldId,
            };
          }
        }
        final delta = arguments == null
            ? {'content': reply}
            : {
                'reasoning_content': '核实读本中对应的位置。',
                'tool_calls': [
                  {
                    'index': 0,
                    'id': 'read-$reads',
                    'type': 'function',
                    'function': {
                      'name': name,
                      'arguments': jsonEncode(arguments),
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
            'id': 'long-discussion',
            'choices': [
              {'index': 0, 'delta': delta, 'finish_reason': arguments == null ? 'stop' : 'tool_calls'},
            ],
          })}\n\ndata: [DONE]\n\n',
        );
        await request.response.close();
      });

      final records = await runFixture(model.port, args: ['evidence-recall']);
      final original = (records['lookup'] as List).single as Map;
      expect(original['id'], sourceId);
      expect(original['source_version'], 'b' * 64);
      expect(original['page'], 21);
      expect(summaries, greaterThan(0));
      expect(visible, {
        'follow': true,
        'sibling': false,
        'edition': false,
        'revoked': false,
      });
      expect(reads, 2);
      expect(records['follow'], [original]);
      expect(reread?['source_version'], original['source_version']);
      expect(
        (reread?['sources'] as List?)?.single,
        containsPair('source_id', sourceId),
      );
      expect(replayResult?['ok'], isFalse);
      expect(jsonEncode(replayResult), isNot(contains('沿着花园小径走到了门口')));
    },
    timeout: const Timeout(Duration(minutes: 4)),
  );
  test(
    'legacy full-file receipts survive a follow-up only on the selected authorized branch',
    () async {
      final model = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => model.close(force: true));
      final inputs = <String, String>{};
      Map? returned;
      var notedPassage = false;
      model.listen((request) async {
        final body = jsonDecode(await utf8.decoder.bind(request).join()) as Map;
        final messages = (body['messages'] as List).cast<Map>();
        final system = messages
            .where((m) => m['role'] == 'system')
            .map((m) => m['content'])
            .join('\n');
        final latest = messages
            .lastWhere((m) => m['role'] == 'user')['content']
            .toString();
        var delta = <String, dynamic>{'content': '已记录。'};
        if (latest.contains('用户全文分析要求')) {
          notedPassage = latest.contains('潮汐记录显示清晨五点涨潮');
        } else if (messages.last['role'] == 'tool') {
          final result = jsonDecode(messages.last['content'] as String);
          returned = (result is String ? jsonDecode(result) : result) as Map;
        } else if (latest.contains('回读刚才')) {
          inputs['follow'] = system;
          final source = RegExp(
            r'"source_id"\s*:\s*"([a-f0-9]{64})"',
          ).firstMatch(system)?.group(1);
          final material = RegExp(
            r'"material_id"\s*:\s*"([^"]+)"',
          ).firstMatch(system)?.group(1);
          final read = (body['tools'] as List? ?? const [])
              .whereType<Map>()
              .map((tool) => tool['function']['name'])
              .where((name) => name == 'read_task_material')
              .firstOrNull;
          if (source != null && material != null && read != null) {
            delta = {
              'reasoning_content': '回读文档。',
              'tool_calls': [
                {
                  'index': 0,
                  'id': 'recall',
                  'type': 'function',
                  'function': {
                    'name': read,
                    'arguments': jsonEncode({
                      'source_id': source,
                      'material_id': material,
                    }),
                  },
                },
              ],
            };
          }
        } else if (latest.contains('另一个分支')) {
          inputs['sibling'] = system;
        } else if (latest.contains('当前工作范围')) {
          inputs['excluded'] = system;
        } else if (latest.contains('附件过期后')) {
          inputs['expired'] = system;
        }
        final streaming = body['stream'] == true;
        final response = jsonEncode({
          'id': 'full-file',
          'choices': [
            {
              'index': 0,
              if (streaming)
                'delta': delta
              else
                'message': {'role': 'assistant', ...delta},
              'finish_reason': delta.containsKey('tool_calls')
                  ? 'tool_calls'
                  : 'stop',
            },
          ],
        });
        request.response.headers.contentType = streaming
            ? ContentType('text', 'event-stream', charset: 'utf-8')
            : ContentType.json;
        request.response.write(
          streaming ? 'data: $response\n\ndata: [DONE]\n\n' : response,
        );
        await request.response.close();
      });

      final records = await runFixture(model.port, args: ['full-file-recall']);
      final receipt = (records['full'] as List).single as Map;
      final source = receipt['id'] as String;
      expect(notedPassage, isTrue);
      expect(records['snapshot_receipt'], [receipt]);
      expect(receipt['source_version'], records['version']);
      final legacyMessages = jsonEncode(records['snapshot_messages']);
      expect(
        legacyMessages,
        isNot(contains('xiaoqi_material_source_snapshot')),
      );
      expect(legacyMessages, isNot(contains('read_task_material')));
      expect(legacyMessages, isNot(contains(source)));
      expect(inputs['excluded'], isNotNull);
      expect(inputs['excluded'], isNot(contains(source)));
      expect(records['middle'], isEmpty);
      expect(inputs['follow'], contains(source));
      expect(inputs['sibling'], isNotNull);
      expect(inputs['sibling'], isNot(contains(source)));
      expect(inputs['expired'], isNotNull);
      expect(inputs['expired'], isNot(contains(source)));
      expect(records['follow'], [receipt]);
      expect(returned?['text'], contains('潮汐记录显示清晨五点涨潮'));
      expect(returned?['source_version'], records['version']);
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );
  test(
    'missing SiliconFlow key never falls back to the main chat provider',
    () async {
      final result = await CompiledRuntimeFixture().runWithArguments(
        'test/support/book_search_agent_fixture.dart',
        const [],
        environment: {
          'SILICONFLOW_API_KEY': '',
          'DEEPSEEK_API_KEY': 'fixture-only',
          'DEEPSEEK_BASE_URL': 'http://127.0.0.1:1/v1',
          'XIAOQI_CAPTURE_TRACES': '0',
        },
      );
      expect(result.exitCode, isNot(0));
      expect(result.stderr.toString(), contains('服务器未配置 SILICONFLOW_API_KEY'));
      expect(result.stdout.toString(), isNot(contains('RESULT:')));
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );
}

Future<Map> runFixture(int port, {List<String> args = const []}) async {
  final result = await CompiledRuntimeFixture().runWithArguments(
    'test/support/book_search_agent_fixture.dart',
    args,
    environment: {
      'DEEPSEEK_API_KEY': 'fixture-only',
      'DEEPSEEK_BASE_URL': 'http://127.0.0.1:$port/v1',
      'SILICONFLOW_API_KEY': 'fixture-only',
      'SILICONFLOW_BASE_URL': 'http://127.0.0.1:$port/v1',
      'XIAOQI_CAPTURE_TRACES': '0',
    },
  );
  expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
  final line = result.stdout
      .toString()
      .split('\n')
      .firstWhere((line) => line.startsWith('RESULT:'));
  return jsonDecode(line.substring('RESULT:'.length)) as Map;
}
