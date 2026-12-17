import 'package:flutter_test/flutter_test.dart';
import 'package:xiaoqi_app/features/ai_study_annotation/data/ai_conversation_history.dart';
import 'package:xiaoqi_app/features/ai_study_annotation/domain/chat_message_presentation.dart';
import 'package:xiaoqi_app/features/ai_study_annotation/domain/reply_prose.dart';

void main() {
  const code =
      '```json\n{"beginRendering":{"surfaceId":"survey"},'
      '"surfaceUpdate":{"components":[{"id":"secret"}]}}\n```';
  const answer = '收到了。\n\n**本轮弹窗**\n\n$code\n\n以下是调整后的计划。';
  test('录屏中的问卷描述在流式输出的每个截断点都不会进入正文', () {
    for (var i = 1; i <= answer.length; i++) {
      final visible = replyProse(answer.substring(0, i), streaming: true);
      expect(visible, isNot(contains('beginR')), reason: 'offset $i');
      expect(visible, isNot(contains('secret')), reason: 'offset $i');
    }
    expect(replyProse(answer), '收到了。\n\n以下是调整后的计划。');
    expect(
      replyProse('这里是 A2UI 弹窗描述\n第 1 轮：今天\n$code\n后续').contains('第 1 轮'),
      isFalse,
    );
  });

  test('新旧控件、工具协议和无代码围栏的多个片段不影响后面的正文', () {
    for (final sample in [
      '{"surfaceUpdate":{"surfaceId":"abc","components":[]}}',
      '[{"version":"v0.9","updateComponents":{}}]',
      '{"dataModelUpdate":{"value":"a } ] b"}}',
      '<tool_call>{"name":"search"}</tool_call>',
      '<a2ui>data</a2ui>',
      '{"tool_calls":[{"function":{"arguments":{"key":1}}}]}',
      '{"name":"ask_user","arguments":{"questions":[]}}',
      '[{"name":"ask_user","arguments":{"questions":[]}}]',
      '~~~json\n{"createSurface":{}}\n~~~',
    ]) {
      for (var i = 1; i <= sample.length; i++) {
        final part = replyProse(sample.substring(0, i), streaming: true);
        expect(part, isNot(contains('ask_user')), reason: 'offset $i');
      }
      expect(replyProse('之前\n$sample\n之后'), '之前\n之后', reason: sample);
    }
  });

  test('正常代码、数据、链接及用户明确要看的协议内容保留原样', () {
    for (final example in [
      '示例\n```dart\nvoid main() {}\n```',
      '```json\n{"name":"你好","value":3}\n```',
      '<p>正文</p>',
      '[一个链接](https://example.org)',
      '数组 [1, 2] 和 {花括号}',
      '正文\n```python\nprint("surfaceUpdate")\n```',
    ]) {
      expect(replyProse(example), example);
    }
    expect(replyCodePreference('用 A2UI 问我几个问题'), isNull);
    expect(replyCodePreference('用 A2UI，别输出代码'), isFalse);
    expect(replyCodePreference('展示 A2UI 的 JSON 示例'), isTrue);
    expect(replyProse(answer, allowExamples: true), answer);
    expect(replyCodePreference('不要再给我输出代码'), isFalse);
  });

  test('面板问题中的代码字样不能冒充请求，用户指定的 JSON 在补答、复制后仍保留', () {
    final now = DateTime.now();
    AiConversationRecord thread(String text) => AiConversationRecord(
      id: 'c',
      title: 'c',
      createdAt: now,
      updatedAt: now,
      messages: [
        AiConversationMessage(
          id: 'q',
          text: text,
          isUser: true,
          createdAt: now,
        ),
        AiConversationMessage(
          id: 'a',
          text: '请回答问题',
          isUser: false,
          createdAt: now,
        ),
        AiConversationMessage(
          id: 'p',
          text: 'π 问「是否写代码」',
          isQuestionAnswer: true,
          isUser: true,
          createdAt: now,
        ),
        AiConversationMessage(
          id: 'r',
          text: answer,
          isUser: false,
          createdAt: now,
        ),
      ],
    );
    final ordinary = thread('帮我做一个计划');
    final asked = thread('给我一段 A2UI 代码');
    expect(
      chatRequestsCode(asked, asked.messages.first, [
        {'kind': 'follow_up', 'text': '现在不要代码了'},
      ]),
      isFalse,
    );
    expect(
      chatReplyPlainText(ordinary, ordinary.messages.last),
      isNot(contains('beginRendering')),
    );
    expect(
      chatReplyPlainText(asked, asked.messages.last),
      contains('beginRendering'),
    );
    expect(ordinary.messages.last.text, answer);
  });
}
