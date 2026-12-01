import 'dart:convert';

import 'package:a2ui_core/a2ui_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:genkit/client.dart';
import 'package:genkit/experimental_client.dart' as agent;
import 'package:xiaoqi_app/features/ai_study_annotation/data/ai_conversation_history.dart';
import 'package:xiaoqi_app/services/a2ui_genkit_bridge.dart';
import 'package:xiaoqi_app/widgets/agent_question_summary.dart';

void main() {
  test('waits for Genkit to commit the completed snapshot', () async {
    agent.AgentSnapshot<Object?> snapshot(agent.SnapshotStatus status) =>
        agent.AgentSnapshot<Object?>.forTesting(
          agent.SessionSnapshot(
            snapshotId: 'official-snapshot',
            createdAt: DateTime.utc(2026, 12, 1).toIso8601String(),
            status: status,
          ),
        );
    final completed = snapshot(agent.SnapshotStatus.completed);
    var reads = 0;
    final result = await readCompletedAgentSnapshot(() async {
      reads++;
      if (reads == 1) return null;
      if (reads == 2) return snapshot(agent.SnapshotStatus.pending);
      return completed;
    }, isCurrent: () => true);
    expect(result, same(completed));
    expect(reads, 3);

    var active = true;
    final stale = await readCompletedAgentSnapshot(() async {
      active = false;
      return completed;
    }, isCurrent: () => active);
    expect(stale, isNull);
  });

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

  test('stores a display card between prose blocks in its saved reply', () {
    final display = [
      envelopes.first,
      UpdateComponentsMessage(
        version: version,
        surfaceId: 'skill-summary',
        components: [
          {'id': 'root', 'component': 'Text', 'text': '任务清单'},
        ],
      ).toJson(),
    ];
    final parts = [
      TextPart(text: '开头'),
      DataPart(
        data: {'messages': display},
        metadata: {'mimeType': a2uiMimeType},
      ),
      TextPart(text: '结尾'),
    ];
    final answer = AiConversationMessage(
      text: '开头结尾',
      isUser: false,
      createdAt: DateTime.utc(2026, 12, 1),
      agentResultCards: agentResultCardsFromParts(parts),
    );
    final restored = AiConversationMessage.fromJson(
      jsonDecode(jsonEncode(answer.toJson())),
    );
    expect(restored.agentResultCards.single.envelopes, display);
    expect(restored.agentResultCards.single.textAfter, 2);
    final segments = splitAgentReplyAtQuestions(
      '开头结尾',
      const [],
      resultCards: restored.agentResultCards,
    );
    expect(
      segments[0],
      isA<AgentReplyText>().having((p) => p.text, 'text', '开头'),
    );
    expect(segments[1], isA<AgentReplyResult>());
    expect(
      segments[2],
      isA<AgentReplyText>().having((p) => p.text, 'text', '结尾'),
    );
    expect(restored.copyWith(text: '').hasAssistantContent, isTrue);

    expect(agentResultCardsFromParts(card.content), isEmpty);
    expect(
      agentResultCardsFromParts([
        ...parts,
        DataPart(
          data: {
            'messages': [
              DeleteSurfaceMessage(
                version: version,
                surfaceId: 'skill-summary',
              ).toJson(),
            ],
          },
          metadata: {'mimeType': a2uiMimeType},
        ),
      ]),
      isEmpty,
    );
  });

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
