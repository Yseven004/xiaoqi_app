import 'package:a2ui_core/a2ui_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:genkit/client.dart';
import 'package:xiaoqi_app/services/a2ui_genkit_bridge.dart';

void main() {
  const originalTurn = {
    'task_id': 'original-task',
    'user_message_id': 'original-question',
    'workflow_id': 'original-chat',
    'materials': ['meeting-notes'],
  };
  final user = Message(
    role: Role.user,
    content: [TextPart(text: '把会议记录整理成决议和待办')],
    metadata: {'xiaoqi_agent_turn': originalTurn},
  );
  final version = A2uiProtocolVersion.v0_9.jsonValue;
  final envelopes = [
    CreateSurfaceMessage(
      version: version,
      surfaceId: 'skill-summary',
      catalogId: 'original-catalog',
    ).toJson(),
    UpdateComponentsMessage(
      version: version,
      surfaceId: 'skill-summary',
      components: [
        {'id': 'root', 'component': 'Button', 'child': 'label'},
        {'id': 'label', 'component': 'Text', 'text': '确认创建'},
      ],
    ).toJson(),
  ];
  final card = Message(
    role: Role.model,
    content: [
      DataPart(
        data: {'messages': envelopes},
        metadata: {'mimeType': a2uiMimeType},
      ),
    ],
  );

  test('restores the original card and turn binding for the same task', () {
    final pending = pendingA2uiFromSnapshot([user, card], 'original-task');
    expect(pending?.turn, originalTurn);
    expect(pending?.envelopes, envelopes);
    expect(pendingA2uiFromSnapshot([user, card], 'different-task'), isNull);
  });

  test('keeps an answered card out of the next step', () {
    final reply = Message(
      role: Role.model,
      content: [TextPart(text: '草稿已生成')],
    );
    expect(
      pendingA2uiFromSnapshot([user, card, user, reply], 'original-task'),
      isNull,
    );
  });

  test('restores earlier creation only for a reused surface', () {
    final other = CreateSurfaceMessage(
      version: version,
      surfaceId: 'already-answered',
      catalogId: 'original-catalog',
    ).toJson();
    Message surfaceStep(List<Map<String, dynamic>> messages) => Message(
      role: Role.model,
      content: [
        DataPart(
          data: {'messages': messages},
          metadata: {'mimeType': a2uiMimeType},
        ),
      ],
    );
    final action = a2uiActionToMessage(
      A2uiRendererAction(
        name: 'choose_direction',
        surfaceId: 'skill-summary',
        sourceComponentId: 'root',
        timestamp: DateTime.utc(2026, 11, 29),
        context: const {},
      ),
    );
    final pending = pendingA2uiFromSnapshot([
      Message(role: Role.user, content: user.content),
      surfaceStep([other, envelopes.first]),
      Message(
        role: Role.user,
        content: action.message.content,
        metadata: user.metadata,
      ),
      surfaceStep([envelopes.last]),
    ], 'original-task');
    expect(pending?.envelopes, envelopes);
  });

  test('lets the original Genkit tool interrupt own the next step', () {
    final interrupted = Message(
      role: Role.model,
      content: [
        ToolRequestPart(
          toolRequest: ToolRequest(name: 'ask_user', ref: 'same-question'),
          metadata: {
            'interrupt': {'type': 'user_questions'},
          },
        ),
      ],
    );
    expect(
      pendingA2uiFromSnapshot([user, card, interrupted], 'original-task'),
      isNull,
    );
  });

  test(
    'only accepts a response after the matching question in the snapshot',
    () {
      const ref = 'question-1';
      final request = Message(
        role: Role.model,
        content: [
          ToolRequestPart(
            toolRequest: ToolRequest(name: 'ask_user', ref: ref),
          ),
        ],
      );
      final answer = {
        'format': {
          'selected_options': ['列表'],
          'custom_text': '保留日期',
        },
      };
      final result = Message(
        role: Role.tool,
        content: [
          ToolResponsePart(
            toolResponse: ToolResponse(
              name: 'ask_user',
              ref: ref,
              output: {'answers': answer},
            ),
          ),
        ],
      );
      expect(answeredAgentQuestionFromSnapshot([user, request], ref), isNull);
      expect(
        answeredAgentQuestionFromSnapshot([user, request, result], ref),
        answer,
      );
      expect(
        answeredAgentQuestionFromSnapshot([
          user,
          request,
          result,
          request,
        ], ref),
        isNull,
      );
    },
  );
}
