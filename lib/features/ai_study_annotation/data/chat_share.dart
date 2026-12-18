import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../../../services/account_preferences.dart';
import '../../capabilities/data/capability_cloud_sync.dart';
import '../../capabilities/presentation/capability_tag_text_controller.dart';
import '../domain/ai_chat_web_source.dart';
import '../domain/chat_message_presentation.dart';
import 'ai_conversation_history.dart';

class ChatShareRound {
  const ChatShareRound({
    required this.messageId,
    required this.question,
    required this.answer,
    this.sources = const [],
  });

  final String messageId;
  final String question;
  final String answer;
  final List<AiChatWebSource> sources;

  Map<String, Object?> toJson() => {
    'question': question,
    'answer': answer,
    'sources': [
      for (final source in sources) {'title': source.title, 'url': source.url},
    ],
  };

  static String _questionText(
    AiConversationRecord record,
    AiConversationMessage question,
  ) {
    if (question.isQuestionAnswer) return '补充回答';
    final visible = presentChatMessage(record, question);
    final text = visible.text.trim();
    if (text.isNotEmpty) return text;

    // A user can send a tool chip without typing. Use only visible labels,
    // never the underlying model input, document names or annotation content.
    final tools = CapabilityTagTextController.toolsOnly(
      visible.text,
      visible.capability,
    );
    final labels = CapabilityTagTextController.submittedLabels(
      visible.text,
      tools,
    ).join('、');
    if (labels.isNotEmpty) return labels;
    if (visible.annotations.isNotEmpty) {
      return '${visible.annotations.length} 条注释';
    }
    final attachments = question.attachments.where(
      (a) => !a.isAnnotationExplanation,
    );
    if (attachments.isNotEmpty) {
      return attachments.every((a) => a.isImage) ? '图片' : '附件';
    }
    if (CapabilityTagTextController.sources(visible.capability).isNotEmpty) {
      return '资料';
    }
    return '';
  }

  /// Only the visible path. Never traverse sibling versions or serialize the
  /// message itself (attachments, tool traces and account metadata are private).
  static List<ChatShareRound> fromConversation(AiConversationRecord record) {
    final rounds = <ChatShareRound>[];
    for (final answer in record.messages) {
      if (answer.isUser ||
          answer.isIncomplete ||
          answer.isDeletedMarker ||
          answer.agentTaskPending) {
        continue;
      }
      final question = record.nodeById(answer.parentMessageId ?? '');
      if (question == null || !question.isUser || question.isDeletedMarker) {
        continue;
      }
      final prompt = _questionText(record, question);
      final reply = chatReplyPlainText(record, answer).trim();
      if (prompt.isEmpty || reply.isEmpty) continue;
      rounds.add(
        ChatShareRound(
          messageId: answer.id,
          question: prompt,
          answer: reply,
          sources: answer.agentWebSources
              .where((source) {
                final uri = Uri.tryParse(source.url);
                return uri != null &&
                    (uri.isScheme('https') || uri.isScheme('http')) &&
                    uri.host.isNotEmpty &&
                    uri.userInfo.isEmpty;
              })
              .toList(growable: false),
        ),
      );
    }
    return rounds;
  }
}

/// One instance per share screen. The server is authoritative for revocation.
/// The account-scoped cache is only used to match the same set of replies.
class ChatShareLinks {
  ChatShareLinks(this.conversationId);

  final String conversationId;
  final _cloud = CapabilityCloudSync.instance;
  final int _revision = CapabilityCloudSync.instance.emailSessionRevision.value;

  void _checkAccount() {
    if (_revision != _cloud.emailSessionRevision.value) {
      throw StateError('账号已切换');
    }
  }

  // Continuing an answer keeps its ID, but a published link is a snapshot.
  // Hash only the ordered, public payload. Never store the transcript as a key.
  static String cacheKey(String conversationId, List<ChatShareRound> rounds) {
    final snapshot = jsonEncode([conversationId, rounds]);
    return 'chat-share.v2.${sha256.convert(utf8.encode(snapshot))}';
  }

  Future<String> publish(List<ChatShareRound> rounds) async {
    _checkAccount();
    final key = cacheKey(conversationId, rounds);
    final prefs = await SharedPreferences.getInstance();
    _checkAccount();
    final previous = prefs.getString('$key.id');
    if (previous != null) {
      // Check for revocation only when reusing an existing selection.
      final items = await _cloud.listChatShares();
      _checkAccount();
      for (final item in items) {
        if (item['id'] != previous || item['url'] is! String) continue;
        if (item['conversation_id'] != conversationId) continue;
        return item['url'] as String;
      }
    }
    final created = await _cloud.createChatShare(
      conversationId: conversationId,
      rounds: [for (final round in rounds) round.toJson()],
    );
    _checkAccount();
    final id = created['id'] as String;
    final url = created['url'] as String;
    await prefs.setString('$key.id', id);
    _checkAccount();
    return url;
  }
}
