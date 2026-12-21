import 'dart:async';
import 'dart:convert';

import 'package:genkit/genkit.dart';
import 'package:http/http.dart' show ClientException;
import 'package:uuid/uuid.dart';

import 'capability_display_names.dart';
import 'public_agent_process.dart';
import 'model_tool_protocol.dart';

/// Redacts implementation details before model text reaches the user.
///
/// This is deliberately deterministic: a prompt rule alone is not a privacy
/// boundary because retrieved pages and tool output are untrusted input.
String sanitizeAssistantText(String text) {
  var sanitized = stripModelToolProtocol(text);
  final patterns = <RegExp>[
    RegExp(r'(?:system\s+prompt|系统提示词|系统指令|内部提示词)', caseSensitive: false),
    RegExp(
      r'(?:api[_ -]?key|access[_ -]?key|secret|token|密码|凭据)',
      caseSensitive: false,
    ),
    RegExp(r'(?:环境变量|服务端配置|服务器配置|内部配置|内部参数)', caseSensitive: false),
    RegExp(
      r'(?:/opt/xiaoqi|/workspace|XIAOQI_[A-Z0-9_]+|DEEPSEEK_[A-Z0-9_]+)',
      caseSensitive: false,
    ),
    RegExp(r'(?:MCP\s*连接器内部|工具内部调用|内部事件|文件路径)', caseSensitive: false),
  ];
  for (final pattern in patterns) {
    sanitized = sanitized.replaceAll(pattern, '受保护的内部信息');
  }
  // This function is called once per streamed chunk. Never trim or collapse
  // whitespace here: doing so removes Markdown newlines and can join words
  // that were split across adjacent chunks.
  return sanitized;
}

// Only a single acknowledged device write can be followed by a model-only
// transport retry. Never retry a tool request, approval or an ambiguous batch.
String? _acknowledgedNoteWrite(List<Message> messages) {
  if(messages.length<3||messages.last.role!=Role.tool)return null;
  final previous=messages[messages.length-2];
  if(previous.role!=Role.model||messages.last.content.length!=1)return null;
  final calls=previous.content.where((part)=>part.isToolRequest).toList();
  if(calls.length!=1)return null;
  final call=calls.single.toolRequestPart!.toolRequest;
  if(call.name!='manage_notes'||call.ref==null||call.ref!.isEmpty)return null;
  final action=call.input;
  if(action is! Map||!const {'append','create','format','draw'}.contains(action['action']))return null;
  final response=messages.last.content.single.toJson()['toolResponse'];
  if(response is! Map||response['name']!=call.name||response['ref']!=call.ref)return null;
  final saved=response['output'];
  if(saved is! Map||saved['status']!='saved'||saved['note'] is! Map||saved['note']['id'] is! int)return null;
  return action['action'] as String;
}

/// Projects public prose and tool events without changing private model history.
class AgentPresentationMiddleware extends GenerateMiddleware {
  AgentPresentationMiddleware({
    required this.preparing,
    required this.onEvent,
    this.allowToolCalls = true,
    this.displayNames = const CapabilityDisplayNames.empty(),
    this.toolProtocolFallback,
    this.repairNoteArguments=false,
  });

  final bool preparing;
  final void Function(Map<String, Object?> event) onEvent;
  final bool allowToolCalls;
  final bool repairNoteArguments;
  final CapabilityDisplayNames displayNames;
  // Book search reads its durable result to recover from malformed model I/O.
  final String Function()? toolProtocolFallback;
  bool _repairedToolProtocol = false;

  @override
  Future<ModelResponse> model(
    ModelRequest request,
    ActionFnArg<ModelResponseChunk, ModelRequest, void> context,
    Future<ModelResponse> Function(
      ModelRequest request,
      ActionFnArg<ModelResponseChunk, ModelRequest, void> context,
    )
    next,
  ) async {
    onEvent({'type': 'thinking_started'});
    final modelStopwatch = Stopwatch()..start();
    // genkit_openai 1.0.2 reports index 0 for text on every model step.
    // This public correlation id never enters model input or recovery state.
    final publicMessageId = const Uuid().v4();
    int? firstTokenMs;
    final published = StringBuffer();
    var streamedAction=false;
    String? acknowledgedAction;
    final guardToolProtocol = toolProtocolFallback != null;
    final declaredTools =
        request.tools?.map((tool) => tool.name).toSet() ?? const <String>{};
    final noteTurn=repairNoteArguments&&declaredTools.contains('manage_notes');
    // A rejected teaching draft has not crossed the device boundary. That
    // server-side check is the sole tool response safe to retry past. Any
    // actual device receipt, mixed outcome, missing ref or unknown tool blocks
    // regeneration even if a later draft was rejected.
    final hadReceipt=noteTurn&&request.messages.reversed
        .takeWhile((m)=>m.role!=Role.user)
        .where((m)=>m.role==Role.tool)
        .any((m)=>m.content.isEmpty||m.content.any((part){
          final reply=part.toJson()['toolResponse'];
          if(reply is! Map||reply['name']!='manage_notes'||
              reply['ref'] is! String||(reply['ref'] as String).isEmpty)return true;
          final output=reply['output'];
          return output is! Map||output['ok']!=false||output['status']!='needs_revision';
        }));
    final canCallTools =
        allowToolCalls && request.toolChoice != ToolChoice.none;
    late ModelToolProtocolBuffer textBuffer;
    late CapabilityNameBuffer nameBuffer;
    final wrapped = context.copyWith(
      sendChunk: (chunk) {
        final forwarded = <Part>[];
        for (final part in chunk.content) {
          if (context.cancel?.isCancelled == true) return;
          if (part.isReasoning) continue;
          // A tool must not escape a retried model step before the complete
          // message has been checked against the acknowledged operation.
          if(acknowledgedAction!=null && part.isToolRequest)continue;
          if(noteTurn && part.isToolRequest && !declaredTools.contains(part.toolRequestPart?.toolRequest.name))continue;
          if (part.isToolRequest) streamedAction=true;
          if (part.isToolRequest && (!allowToolCalls || guardToolProtocol)) {
            continue;
          }
          if (part.isText) {
            final visible = nameBuffer.add(textBuffer.add(part.text ?? ''));
            if (preparing || guardToolProtocol) continue;
            final text = sanitizeAssistantText(visible);
            if (text.isEmpty) continue;
            firstTokenMs ??= modelStopwatch.elapsedMilliseconds;
            published.write(text);
            forwarded.add(TextPart(text: text));
          } else {
            forwarded.add(part);
          }
        }
        if (forwarded.isEmpty || context.cancel?.isCancelled == true) return;
        context.sendChunk(
          ModelResponseChunk(
            role: chunk.role,
            index: chunk.index,
            content: forwarded,
            custom: {...?chunk.custom, 'public_message_id': publicMessageId},
          ),
        );
      },
    );
    void publishText(String text, Role? role) {
      if (preparing || text.isEmpty || context.cancel?.isCancelled == true) {
        return;
      }
      final visible = sanitizeAssistantText(text);
      firstTokenMs ??= modelStopwatch.elapsedMilliseconds;
      published.write(visible);
      context.sendChunk(
        ModelResponseChunk(
          role: role,
          custom: {'public_message_id': publicMessageId},
          content: [TextPart(text: visible)],
        ),
      );
    }

    var modelRequest = request;
    late ModelResponse response;
    for (var attempt = 0; attempt < 2; attempt++) {
      textBuffer = ModelToolProtocolBuffer();
      nameBuffer = displayNames.buffer();
      try {
        response = await next(modelRequest, wrapped);
      } on GenkitException catch (error) {
        // The streaming adapter wraps a broken HTTP response in GenkitException.
        // Retry just the model continuation with the same receipt in its
        // original SDK messages. Never reopen an interrupt or repeat a write.
        if(attempt==0 && noteTurn && !streamedAction && published.isEmpty &&
            context.cancel?.isCancelled!=true && error.cause is ClientException &&
            error.message.startsWith('Error in streaming:')) {
          if(hadReceipt) {
            acknowledgedAction=_acknowledgedNoteWrite(request.messages);
            if(acknowledgedAction==null)rethrow;
          }
          continue;
        }
        // genkit_openai decodes function.arguments before dispatch. A
        // malformed JSON object is recoverable only while this model step
        // has emitted neither a public answer nor an actionable request.
        final cause=error.cause;
        if(attempt!=0 || !repairNoteArguments || !canCallTools || hadReceipt ||
            !declaredTools.contains('manage_notes') || streamedAction ||
            published.isNotEmpty || context.cancel?.isCancelled==true ||
            cause is! FormatException || !error.message.startsWith('OpenAI API error: FormatException:') ||
            cause.source is! String || !(cause.source as String).trimLeft().startsWith('{')) {
          rethrow;
        }
        // Preserve SDK messages verbatim, never echo failed arguments.
        modelRequest=ModelRequest.fromJson({
          ...request.toJson(),
          'messages':[
            ...request.messages.map((m)=>m.toJson()),
            Message(role:Role.system,content:[TextPart(
              text:'上一步参数未能解析，尚未调用工具。请用本轮声明的原生工具重新提交合法 JSON，字符串中的双引号和换行须转义。'
            )]).toJson(),
          ],
        });
        continue;
      }
      final tail = nameBuffer.add(textBuffer.finish()) + nameBuffer.finish();
      final rawText =
          response.message?.content
              .where((part) => part.isText)
              .map((part) => part.text ?? '')
              .join() ??
          '';
      final toolNames = (response.message?.content ?? const <Part>[])
          .map((part) => part.toolRequestPart?.toolRequest.name)
          .nonNulls
          .toList();
      if(acknowledgedAction!=null && response.message?.content.any((part){
        final call=part.toolRequestPart?.toolRequest;
        final args=call?.input;
        return call?.name=='manage_notes' && (args is! Map||args['action']==acknowledgedAction||
          const {'create','append'}.contains(args['action']));
      })==true) {
        throw const FormatException('笔记已保存。为避免重复写入，请打开笔记核对。');
      }
      final unexpectedCall =
          toolNames.isNotEmpty &&
          (!allowToolCalls ||
              (noteTurn && toolNames.any((n)=>!declaredTools.contains(n))) ||
              (guardToolProtocol &&
                  (!canCallTools ||
                      toolNames.length > 1 ||
                      !declaredTools.contains(toolNames.first))));
      if (textBuffer.sawProtocol ||
          containsModelToolProtocol(rawText) ||
          unexpectedCall) {
        if (attempt == 0 &&
            !(noteTurn&&unexpectedCall&&(hadReceipt||streamedAction)) &&
            published.isEmpty &&
            (!guardToolProtocol ||
                (canCallTools &&
                    declaredTools.isNotEmpty &&
                    !_repairedToolProtocol)) &&
            context.cancel?.isCancelled != true) {
          // No tool has executed at the model boundary. Retry the format,
          // never a billable tool request or an already published answer.
          if (guardToolProtocol) _repairedToolProtocol = true;
          final retryTools = canCallTools && declaredTools.isNotEmpty;
          modelRequest = ModelRequest.fromJson({
            ...request.toJson(),
            'messages': [
              ...request.messages.map((message) => message.toJson()),
              Message(
                role: Role.system,
                content: [
                  TextPart(
                    text:
                        '上一响应未遵守 API 输出格式。禁止把内部工具协议写入正文。'
                        '${retryTools ? "需要工具时仅使用本请求声明的原生 tool_calls；否则直接回答。" : "本阶段禁止工具调用和追问卡片，只输出自然语言 Markdown 最终回答，不再规划任务。"}'
                        '${guardToolProtocol && retryTools ? "每次只能请求一个已声明工具。author 等字段是参数名，不是工具名。" : ""}',
                  ),
                ],
              ).toJson(),
            ],
          });
          continue;
        }
        context.cancel?.throwIfCancelled();
        final fallback = toolProtocolFallback?.call();
        if (fallback != null) {
          final message = Message(
            role: Role.model,
            content: [TextPart(text: fallback)],
          );
          response = ModelResponse.fromJson({
            ...response.toJson(),
            'message': message.toJson(),
            'finishReason': FinishReason.stop.value,
          });
          publishText(fallback, Role.model);
          break;
        }
        throw const FormatException('模型返回了无效的响应格式，请重试。');
      }
      final text = guardToolProtocol || (published.isEmpty && tail.isEmpty)
          ? displayNames.render(rawText)
          : tail;
      publishText(text, response.message?.role);
      break;
    }
    if (published.isNotEmpty && context.cancel?.isCancelled != true) {
      // Tool calls can follow real paragraphs, tables or code. Never retract
      // that text just because a tool was called in the same native message.
      if (response.message?.metadata?['pi_public_progress'] == true) {
        onEvent({
          'type': 'public_commentary',
          'text': published.toString(),
          'public_message_id': publicMessageId,
        });
      } else if (response.message?.content.any((part) => part.isToolRequest) ==
              true ||
          response.finishReason == FinishReason.stop ||
          response.finishReason == FinishReason.length) {
        onEvent({
          'type': 'answer_started',
          'model_first_token_ms': firstTokenMs,
        });
      }
    }
    return response;
  }

  @override
  Future<ToolResult> tool(
    ToolRequestPart request,
    ActionFnArg<void, dynamic, void> context,
    Future<ToolResult> Function(
      ToolRequestPart request,
      ActionFnArg<void, dynamic, void> context,
    )
    next,
  ) => runZoned(() async {
    final tool = request.toolRequest.name.split('/').last;
    // The skill loader can satisfy this request from the current context.
    // Its own events represent verified reads and errors.
    if (tool == 'use_skill') return next(request, context);
    onEvent({
      'type': 'tool_requested',
      'tool': tool,
      'source': 'model_tool',
      if (request.toolRequest.ref != null) 'tool_ref': request.toolRequest.ref,
    });
    try {
      final result = await next(request, context);
      var status = result.hasInterrupt ? 'waiting' : 'completed';
      if (result.hasResponse) {
        Object? output = result.output;
        if (output is String) {
          try {
            output = jsonDecode(output);
          } on FormatException {
            // Plain text is a valid tool result.
          }
        }
        if (output is Map) {
          final resultStatus = output['status']?.toString() ?? '';
          if (output['isError'] == true ||
              output['ok'] == false ||
              output['error'] != null ||
              const {
                'error',
                'failed',
                'blocked',
                'invalid_query',
                'script_error',
                'invalid_input',
                'unavailable',
              }.contains(resultStatus))
            status = 'failed';
          if (status != 'failed') {
            status = switch (resultStatus) {
              'budget_exhausted' ||
              'declined' ||
              'not_executed' ||
              'skipped' => 'skipped',
              'cancelled' || 'stopped' => 'stopped',
              'awaiting_network_permission' || 'waiting_for_user' => 'waiting',
              'unknown' ||
              'incomplete' ||
              'partially_completed' => 'incomplete',
              _ => status,
            };
          }
        }
      }
      onEvent({
        'type': 'tool_returned',
        'tool': tool,
        'status': status,
        if (request.toolRequest.ref != null)
          'tool_ref': request.toolRequest.ref,
      });
      return result;
    } on Object {
      onEvent({
        'type': context.cancel?.isCancelled == true
            ? 'tool_cancelled'
            : 'tool_failed',
        'tool': tool,
        if (request.toolRequest.ref != null)
          'tool_ref': request.toolRequest.ref,
      });
      rethrow;
    }
  }, zoneValues: {publicProcessInvocation: Object()});
}
