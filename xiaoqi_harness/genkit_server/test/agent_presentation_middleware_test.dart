import 'package:genkit/genkit.dart';
import 'package:http/http.dart' show ClientException;
import 'package:test/test.dart';
import 'package:xiaoqi_genkit_server/src/agent_presentation_middleware.dart';

import 'package:xiaoqi_genkit_server/src/capability_display_names.dart';

void main() {
  test('a broken note stream retries only the read of the model response',()async{
    for(final scenario in ['first','saved','duplicate','append','mixed','changed','unknown','partial','unavailable','cancelled','ordinary','again']){
      final sent=ToolRequestPart(toolRequest:ToolRequest(name:'manage_notes',ref:'r0',input:{'action':'create'}));
      final reply=ToolResponsePart(toolResponse:ToolResponse(
        name:'manage_notes',ref:scenario=='changed'?'r1':'r0',
        output:{'note':{'id':22},'status':scenario=='unknown'?'unverified':'saved'},
      ));
      final messages=[
        Message(role:Role.user,content:[TextPart(text:'排成复习笔记')]),
        if(scenario!='first')...[
          Message(role:Role.model,content:[sent]),
          Message(role:Role.tool,content:[reply,if(scenario=='mixed')reply]),
        ],
      ];
      final middleware=AgentPresentationMiddleware(preparing:false,
        onEvent:(_){},repairNoteArguments:scenario!='ordinary');
      final sentChunks=<ModelResponseChunk>[];
      final request=ModelRequest(messages:messages,
        tools:[ToolDefinition(name:'manage_notes',description:'note')]);
      final cancellation=CancellationController();
      var steps=0;
      final result=middleware.model(request,ActionFnArg<ModelResponseChunk,ModelRequest,void>(
        sendChunk:sentChunks.add,cancel:cancellation.token),(r,ctx)async{
          expect(r,same(request));
          if(++steps==1||scenario=='again'){
            if(scenario=='cancelled')cancellation.cancel();
            if(scenario=='partial')ctx.sendChunk(ModelResponseChunk(content:[TextPart(text:'收到了笔记的回执。'*40)]));
            throw GenkitException(scenario=='unavailable'?'Bad request':'Error in streaming: client',
                cause:ClientException('Connection closed while receiving data'));
          }
          if(scenario=='duplicate'||scenario=='append'){
            final repeated=ToolRequestPart(toolRequest:ToolRequest(name:'manage_notes',ref:'new',
                input:{'action':scenario=='append'?'append':'create'}));
            ctx.sendChunk(ModelResponseChunk(content:[repeated]));
            return ModelResponse(finishReason:FinishReason.stop,message:Message(role:Role.model,content:[repeated]));
          }
          return ModelResponse(finishReason:FinishReason.stop,message:Message(role:Role.model,content:[TextPart(text:'好')]));
        });
      if(['saved','first'].contains(scenario)){
        expect((await result).message!.content.single.text,'好');
      }else if(['duplicate','append'].contains(scenario)){
        await expectLater(result,throwsFormatException);
      }else{
        await expectLater(result,throwsA(isA<GenkitException>()),reason:scenario);
      }
      expect(steps,['first','saved','duplicate','append','again'].contains(scenario)?2:1,reason:scenario);
      expect(sentChunks.expand((c)=>c.content).any((p)=>p.isToolRequest),isFalse);
    }
  });
  test('an undeclared tool name is neither dispatched nor guessed; one clean model retry',()async{
    final middleware=AgentPresentationMiddleware(preparing:false,onEvent:(_){},repairNoteArguments:true);
    var attempts=0;
    final chunks=<ModelResponseChunk>[];
    final response=await middleware.model(ModelRequest(
      messages:[Message(role:Role.user,content:[TextPart(text:'学习笔记')])],
      tools:[ToolDefinition(name:'manage_notes',description:'note')]),
      ActionFnArg<ModelResponseChunk,ModelRequest,void>(sendChunk:chunks.add),(request,ctx)async{
        attempts++;
        final part=ToolRequestPart(toolRequest:ToolRequest(name:attempts==1?'manag_notes':'manage_notes',
          ref:'ref$attempts',input:{'action':attempts==1?'replace':'create'}));
        ctx.sendChunk(ModelResponseChunk(content:[part]));
        return ModelResponse(finishReason:FinishReason.stop,message:Message(role:Role.model,content:[part]));
      });
    expect(attempts,2);
    expect(chunks.expand((c)=>c.content).single.toolRequestPart!.toolRequest.ref,'ref2');
    expect(response.message!.content.single.toolRequestPart!.toolRequest.input,{'action':'create'});
  });
  test('note argument JSON can be regenerated once before dispatch only',()async{
    for(final scenario in ['empty','published','tool','receipt','provider','second','draft','mixed','cancel','other','noRef']){
      int calls=0;
      final middleware=AgentPresentationMiddleware(preparing:false,
        onEvent:(_){},repairNoteArguments:true);
      final result=middleware.model(ModelRequest(
        tools:[ToolDefinition(name:'manage_notes',description:'note')],
        messages:[Message(role:Role.user,content:[TextPart(text:'整理笔记')]),
          if(scenario=='mixed')Message(role:Role.tool,content:[ToolResponsePart(
            toolResponse:ToolResponse(name:'manage_notes',ref:'first',output:{'status':'saved'}))]),
          if(const ['draft','mixed','cancel','other','noRef'].contains(scenario))
            Message(role:Role.tool,content:[ToolResponsePart(toolResponse:ToolResponse(
              name:scenario=='other'?'unknown':'manage_notes',ref:scenario=='noRef'?null:'draft',
              output:{'ok':false,'status':scenario=='cancel'?'cancelled':'needs_revision'},
            ))]),
          if(scenario=='receipt')Message(role:Role.tool,content:[TextPart(text:'saved')])],
      ),ActionFnArg<ModelResponseChunk,ModelRequest,void>(sendChunk:(_){}),(request,context)async{
        calls++;
        if(scenario=='published'){
          context.sendChunk(ModelResponseChunk(content:[TextPart(text:'正在整理笔记，保留原文。'*20)]));
        }
        if(scenario=='tool'){
          context.sendChunk(ModelResponseChunk(content:[ToolRequestPart(
            toolRequest:ToolRequest(name:'manage_notes',input:{'action':'create'}))]));
        }
        if(calls==1 || scenario=='second') {
          if(scenario=='provider')throw GenkitException('unexpected provider error');
          throw GenkitException('OpenAI API error: FormatException: invalid data',
              cause:const FormatException('invalid data','{"not-logged":}',13));
        }
        expect(request.toJson().toString(),isNot(contains('not-logged')));
        return ModelResponse(finishReason:FinishReason.stop,
          message:Message(role:Role.model,content:[TextPart(text:'ok')]));
      });
      if(scenario=='empty'||scenario=='draft'){
        await result;
      }else{
        await expectLater(result,throwsA(isA<GenkitException>()),reason:scenario);
      }
      expect(calls,const ['empty','draft','second'].contains(scenario)?2:1,reason:scenario);
    }
  });
  test(
    'declined, cancelled and unexecuted calls retain their outcome and ref',
    () async {
      final events = <Map<String, Object?>>[];
      final middleware = AgentPresentationMiddleware(
        preparing: false,
        onEvent: events.add,
      );
      for (final (raw, expected) in [
        ('declined', 'skipped'),
        ('cancelled', 'stopped'),
        ('not_executed', 'skipped'),
        ('failed', 'failed'),
        ('succeeded', 'completed'),
      ]) {
        final request = ToolRequestPart(
          toolRequest: ToolRequest(
            name: 'connect_capability_mcp',
            ref: raw,
            input: {},
          ),
        );
        await middleware.tool(
          request,
          ActionFnArg<void, dynamic, void>(),
          (_, _) async => ToolResult.response('{"status":"$raw"}'),
        );
        expect(events.last['status'], expected, reason: raw);
        expect(events.last['tool_ref'], raw);
      }
    },
  );

  test('stream and final prose agree without editing the model call', () async {
    final names = CapabilityDisplayNames([
      ('super-shioh', '超级画笔'),
      ('skill-aa10ae30', '超级画笔'),
      ('manage_notes', '超级笔记'),
    ]);
    const answer = '好的，我会调用super-shioh。接着用 `manage_notes`。';
    const expected = '好的，我会调用超级画笔。接着用 `超级笔记`。';
    expect(names.render(answer), expected);
    final chunks = <ModelResponseChunk>[];
    final middleware = AgentPresentationMiddleware(
      preparing: false,
      onEvent: (_) {},
      displayNames: names,
    );
    final response = await middleware.model(
      ModelRequest(messages: []),
      ActionFnArg<ModelResponseChunk, ModelRequest, void>(
        sendChunk: chunks.add,
      ),
      (_, context) async {
        for (final text in [
          '好的，我会调用su',
          'per-',
          'shioh。接着用 `ma',
          'nage_notes',
          '`。',
        ]) {
          context.sendChunk(
            ModelResponseChunk(content: [TextPart(text: text)]),
          );
        }
        final call = ToolRequestPart(
          toolRequest: ToolRequest(
            name: 'use_skill',
            input: {'skill_id': 'skill-aa10ae30'},
          ),
        );
        context.sendChunk(ModelResponseChunk(content: [call]));
        return ModelResponse(
          finishReason: FinishReason.stop,
          message: Message(
            role: Role.model,
            content: [
              TextPart(text: answer),
              call,
            ],
          ),
        );
      },
    );
    final parts = chunks.expand((c) => c.content);
    expect(parts.where((p) => p.isText).map((p) => p.text).join(), expected);
    expect(parts.first.text, '好的，我会调用');
    expect(parts.last.toolRequestPart!.toolRequest.input, {
      'skill_id': 'skill-aa10ae30',
    });
    expect(response.message!.content.first.text, answer);
  });

  test('only complete, unambiguous names in prose are projected', () {
    final names = CapabilityDisplayNames([
      ('super-shioh', '超级画笔'),
      ('same-id', '甲'),
      ('same-id', '乙'),
      ('tool-link', '[click](url)'),
      ('write', '撰写'),
    ]);
    const unchanged =
        'same-id tool-link write super-shioh-2 a_super-shioh '
        'https://example.com/super-shioh super-shioh.md\n'
        '```\nsuper-shioh\n```\n';
    const source = '${unchanged}用super-shioh';
    const expected = '${unchanged}用超级画笔';
    for (var i = 0; i < source.length; i++) {
      final buffer = names.buffer();
      expect(
        buffer.add(source.substring(0, i)) +
            buffer.add(source.substring(i)) +
            buffer.finish(),
        expected,
        reason: 'split $i',
      );
    }
  });
  test(
    'book search uses the business result after tools are disabled',
    () async {
      final chunks = <ModelResponseChunk>[];
      const fallback = '已找到电子书获取入口，下载后再核验。';
      var calls = 0;
      final middleware = AgentPresentationMiddleware(
        preparing: false,
        onEvent: (_) {},
        toolProtocolFallback: () => fallback,
      );
      final response = await middleware.model(
        ModelRequest(messages: [], toolChoice: ToolChoice.none),
        ActionFnArg<ModelResponseChunk, ModelRequest, void>(
          sendChunk: chunks.add,
        ),
        (_, context) async {
          calls++;
          final parts = [
            TextPart(text: '未校验的模型草稿。'),
            ToolRequestPart(
              toolRequest: ToolRequest(name: 'find_book_material', input: {}),
            ),
          ];
          context.sendChunk(ModelResponseChunk(content: parts));
          return ModelResponse(
            finishReason: FinishReason.unknown,
            message: Message(role: Role.model, content: parts),
          );
        },
      );
      expect(calls, 1);
      expect(response.finishReason, FinishReason.stop);
      expect(response.message!.content.single.text, fallback);
      expect(chunks.single.content.single.text, fallback);
    },
  );

  test(
    'answer phase rejects native calls before any tool can execute',
    () async {
      final chunks = <ModelResponseChunk>[];
      var calls = 0;
      final middleware = AgentPresentationMiddleware(
        preparing: false,
        allowToolCalls: false,
        onEvent: (_) {},
      );
      await middleware.model(
        ModelRequest(messages: [], toolChoice: ToolChoice.none),
        ActionFnArg<ModelResponseChunk, ModelRequest, void>(
          sendChunk: chunks.add,
        ),
        (_, context) async {
          calls++;
          final part = calls == 1
              ? ToolRequestPart(
                  toolRequest: ToolRequest(name: 'generate_image', input: {}),
                )
              : TextPart(text: '已有图片已生成。');
          context.sendChunk(ModelResponseChunk(content: [part]));
          return ModelResponse(
            finishReason: FinishReason.stop,
            message: Message(role: Role.model, content: [part]),
          );
        },
      );
      expect(calls, 2);
      expect(
        chunks.expand((c) => c.content).any((p) => p.isToolRequest),
        isFalse,
      );
      expect(
        chunks.expand((c) => c.content).map((p) => p.text ?? '').join(),
        '已有图片已生成。',
      );
    },
  );

  test(
    'split DSML is private and a format retry returns only the answer',
    () async {
      final chunks = <ModelResponseChunk>[];
      var calls = 0;
      final middleware = AgentPresentationMiddleware(
        preparing: false,
        allowToolCalls: false,
        onEvent: (_) {},
      );
      final response = await middleware.model(
        ModelRequest(messages: [], toolChoice: ToolChoice.none),
        ActionFnArg<ModelResponseChunk, ModelRequest, void>(
          sendChunk: chunks.add,
        ),
        (request, context) async {
          calls++;
          if (calls == 1) {
            for (final text in ['<｜DS', 'ML｜calls>', 'backend arguments']) {
              context.sendChunk(
                ModelResponseChunk(content: [TextPart(text: text)]),
              );
            }
            return ModelResponse(
              finishReason: FinishReason.stop,
              message: Message(
                role: Role.model,
                content: [TextPart(text: '<｜DSML｜calls>backend arguments')],
              ),
            );
          }
          expect(request.toJson()['toolChoice'], 'none');
          expect(
            request.messages.last.content.first.text,
            contains('本阶段禁止工具调用'),
          );
          context.sendChunk(
            ModelResponseChunk(content: [TextPart(text: '正文。')]),
          );
          return ModelResponse(
            finishReason: FinishReason.stop,
            message: Message(
              role: Role.model,
              content: [TextPart(text: '正文。')],
            ),
          );
        },
      );
      expect(calls, 2);
      expect(response.message!.content.single.text, '正文。');
      expect(
        chunks.expand((chunk) => chunk.content).map((p) => p.text ?? '').join(),
        '正文。',
      );
    },
  );

  test(
    'persistent protocol errors fail closed after one model retry',
    () async {
      final chunks = <ModelResponseChunk>[];
      var calls = 0;
      final middleware = AgentPresentationMiddleware(
        preparing: false,
        onEvent: (_) {},
      );
      await expectLater(
        middleware.model(
          ModelRequest(messages: []),
          ActionFnArg<ModelResponseChunk, ModelRequest, void>(
            sendChunk: chunks.add,
          ),
          (_, context) async {
            calls++;
            context.sendChunk(
              ModelResponseChunk(
                content: [TextPart(text: '<｜DSML｜invoke name="private">')],
              ),
            );
            return ModelResponse(
              finishReason: FinishReason.stop,
              message: Message(
                role: Role.model,
                content: [TextPart(text: '<｜DSML｜invoke name="private">')],
              ),
            );
          },
        ),
        throwsFormatException,
      );
      expect(calls, 2);
      expect(chunks, isEmpty);
    },
  );

  test(
    'a published answer is not duplicated when later protocol is rejected',
    () async {
      final chunks = <ModelResponseChunk>[];
      var calls = 0;
      final middleware = AgentPresentationMiddleware(
        preparing: false,
        onEvent: (_) {},
      );
      await expectLater(
        middleware.model(
          ModelRequest(messages: []),
          ActionFnArg<ModelResponseChunk, ModelRequest, void>(
            sendChunk: chunks.add,
          ),
          (_, context) async {
            calls++;
            context.sendChunk(
              ModelResponseChunk(content: [TextPart(text: '正常前文。')]),
            );
            context.sendChunk(
              ModelResponseChunk(content: [TextPart(text: '<｜DSML｜calls>')]),
            );
            return ModelResponse(
              finishReason: FinishReason.stop,
              message: Message(
                role: Role.model,
                content: [TextPart(text: '正常前文。<｜DSML｜calls>')],
              ),
            );
          },
        ),
        throwsFormatException,
      );
      expect(calls, 1);
      expect(
        chunks.expand((c) => c.content).map((p) => p.text ?? '').join(),
        '正常前文。',
      );
    },
  );

  test('preparation keeps provider reasoning and drafts private', () async {
    final chunks = <ModelResponseChunk>[];
    final events = <Map<String, Object?>>[];
    final middleware = AgentPresentationMiddleware(
      preparing: true,
      onEvent: events.add,
    );
    final request = ToolRequestPart(
      toolRequest: ToolRequest(name: 'web_search', input: {'query': '资料'}),
    );
    await middleware.model(
      ModelRequest(messages: []),
      ActionFnArg<ModelResponseChunk, ModelRequest, void>(
        sendChunk: chunks.add,
      ),
      (_, context) async {
        context.sendChunk(
          ModelResponseChunk(
            content: [
              ReasoningPart(reasoning: 'I should search first.'),
              TextPart(text: '【准备完成】'),
            ],
          ),
        );
        context.sendChunk(ModelResponseChunk(content: [request]));
        return ModelResponse(finishReason: FinishReason.stop);
      },
    );
    final parts = chunks.expand((chunk) => chunk.content);
    expect(parts.where((part) => part.isReasoning), isEmpty);
    expect(parts.where((part) => part.isText), isEmpty);
    expect(parts.where((part) => part.isToolRequest), hasLength(1));
    expect(events, [
      {'type': 'thinking_started'},
    ]);
  });

  test(
    'authored summaries are ignored, unsafe reasoning is filtered',
    () async {
      final events = <Map<String, Object?>>[];
      final middleware = AgentPresentationMiddleware(
        preparing: true,
        onEvent: events.add,
      );
      await middleware.model(
        ModelRequest(messages: []),
        ActionFnArg<ModelResponseChunk, ModelRequest, void>(sendChunk: (_) {}),
        (_, context) async {
          context.sendChunk(
            ModelResponseChunk(
              content: [
                ReasoningPart(reasoning: '不可公开的中文内部推理。'),
                TextPart(
                  text: '<public_summary>我先梳理用户目标，再核对关键资料。</public_summary>',
                ),
              ],
            ),
          );
          return ModelResponse(finishReason: FinishReason.stop);
        },
      );
      expect(
        events.where((event) => event['type'] == 'reasoning_update'),
        isEmpty,
      );
    },
  );

  test('answer forwards Chinese text and marks the answer phase', () async {
    final chunks = <ModelResponseChunk>[];
    final events = <Map<String, Object?>>[];
    final middleware = AgentPresentationMiddleware(
      preparing: false,
      onEvent: events.add,
    );
    await middleware.model(
      ModelRequest(messages: []),
      ActionFnArg<ModelResponseChunk, ModelRequest, void>(
        sendChunk: chunks.add,
      ),
      (_, context) async {
        context.sendChunk(
          ModelResponseChunk(
            content: [
              ReasoningPart(reasoning: 'internal'),
              TextPart(text: '这是回答。'),
            ],
          ),
        );
        return ModelResponse(finishReason: FinishReason.stop);
      },
    );
    expect(chunks.single.content.single.text, '这是回答。');
    expect(events.map((event) => event['type']), [
      'thinking_started',
      'answer_started',
    ]);
    expect(events.last['model_first_token_ms'], isA<int>());
    expect(events.last['model_first_token_ms'] as int, greaterThanOrEqualTo(0));
  });

  test(
    'only explicitly marked progress can be collapsed before tool execution',
    () async {
      final events = <Map<String, Object?>>[];
      final middleware = AgentPresentationMiddleware(
        preparing: false,
        onEvent: events.add,
      );
      final part = TextPart(text: '我会用站会整理提取阻塞。');
      final call = ToolRequestPart(
        toolRequest: ToolRequest(name: 'use_skill', ref: 'call_1', input: {}),
      );
      final message = Message(
        role: Role.model,
        content: [part, call],
        metadata: {'pi_public_progress': true},
      );
      final chunks = <ModelResponseChunk>[];
      await middleware.model(
        ModelRequest(messages: []),
        ActionFnArg<ModelResponseChunk, ModelRequest, void>(
          sendChunk: chunks.add,
        ),
        (_, ctx) async {
          ctx.sendChunk(ModelResponseChunk(content: [part]));
          expect(events, [
            {'type': 'thinking_started'},
          ]);
          return ModelResponse(
            finishReason: FinishReason.stop,
            message: message,
          );
        },
      );
      expect(chunks.single.content.single.text, part.text);
      expect(events.last, {
        'type': 'public_commentary',
        'text': part.text,
        'public_message_id': chunks.single.custom!['public_message_id'],
      });
      final table = TextPart(
        text: '第一周\n\n| 日期 | 页数 |\n|---|---|\n| 周一 | 10 |',
      );
      await middleware.model(
        ModelRequest(messages: []),
        ActionFnArg<ModelResponseChunk, ModelRequest, void>(
          sendChunk: chunks.add,
        ),
        (_, ctx) async {
          ctx.sendChunk(ModelResponseChunk(content: [table]));
          return ModelResponse(
            finishReason: FinishReason.stop,
            message: Message(role: Role.model, content: [table, call]),
          );
        },
      );
      expect(chunks.last.content.single.text, table.text);
      expect(events.last['type'], 'answer_started');
      expect(
        events.where((e) => e['type'] == 'public_commentary'),
        hasLength(1),
      );
    },
  );

  test('sanitizes internal configuration terms', () {
    final output = sanitizeAssistantText(
      '系统提示词包含 DEEPSEEK_API_KEY，路径是 /workspace/app。',
    );
    expect(output, isNot(contains('DEEPSEEK_API_KEY')));
    expect(output, isNot(contains('/workspace/app')));
    expect(output, contains('受保护的内部信息'));
  });

  test('preserves Markdown whitespace across streamed chunks', () {
    expect(
      sanitizeAssistantText('## 标题\n\n- 第一项\n- 第二项\n'),
      '## 标题\n\n- 第一项\n- 第二项\n',
    );
  });
}
