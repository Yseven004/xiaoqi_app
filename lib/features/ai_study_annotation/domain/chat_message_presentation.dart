import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../../../models/chat_annotation.dart';
import '../data/ai_conversation_history.dart';
import 'ai_chat_process.dart';
import 'reply_prose.dart';

class ChatMessagePresentation {
  const ChatMessagePresentation(this.text, this.annotations, this.capability);
  final String text;
  final List<ChatAnnotation> annotations;
  final Map<String, Object?>? capability;
}

List<Map<String, Object?>> savedAgentQuestionSubmissions(
  AiConversationRecord? conversation,
  AiConversationMessage answer,
) {
  final entries = answer.agentClarification?['submissions'];
  if (entries is List && entries.isNotEmpty) {
    return entries
        .whereType<Map>()
        .map(Map<String, Object?>.from)
        .toList(growable: false);
  }
  // Older versions stored one accepted submission on the parent question.
  final parentId = answer.parentMessageId;
  if (conversation == null || parentId == null) return const [];
  final legacy = conversation.nodeById(parentId)?.agentClarification;
  if (legacy == null ||
      legacy['status'] != 'submitted' ||
      legacy.containsKey('submissions')) {
    return const [];
  }
  final original = conversation.nodes
      .where((node) => !node.isUser && node.parentMessageId == parentId)
      .firstOrNull;
  return original?.id == answer.id ? [legacy] : const [];
}

/// Read-only projection. Older runtime text and metadata are never rewritten.
ChatMessagePresentation presentChatMessage(
  AiConversationRecord? record,
  AiConversationMessage message,
) {
  var text = message.displayText ?? message.text;
  var annotations = message.annotations;
  if (message.isUser && message.displayText == null) {
    final recovered = _recoverLegacyAnnotations(message);
    if (recovered != null) {
      text = recovered.text;
      final ancestors = <AiConversationMessage>[];
      final seen = <String>{message.id};
      var parent = record?.nodeById(message.parentMessageId ?? '');
      while (parent != null && seen.add(parent.id)) {
        if (!parent.isUser && !parent.isDeletedMarker) ancestors.add(parent);
        parent = record?.nodeById(parent.parentMessageId ?? '');
      }
      annotations = recovered.annotations
          .map((a) {
            if (a.isImage) return a;
            final matches = ancestors.where((m) {
              final start = m.text.indexOf(a.quote);
              return start >= 0 && m.text.indexOf(a.quote, start + 1) < 0;
            }).toList();
            if (matches.length != 1) return a;
            final source = matches.single;
            return ChatAnnotation(
              id: a.id,
              quote: a.quote,
              comment: a.comment,
              messageId: source.id,
              startOffset: source.text.indexOf(a.quote),
              sourceHash: sha256.convert(utf8.encode(source.text)).toString(),
            );
          })
          .toList(growable: false);
    }
  }
  var capability = message.capabilityMetadata;
  if (message.capabilityTagOrigin == 'inherited') capability = null;
  if (message.capabilityTagOrigin == null &&
      capability?['type'] == 'action' &&
      const {'create-skill', 'revise-skill'}.contains(capability?['id']) &&
      !capability!.containsKey('composer_text_offset')) {
    // The old workflow fallback explicitly removed this offset. Hide it only
    // if an earlier ancestor proves that the same workflow was already active.
    var parent = record?.nodeById(message.parentMessageId ?? '');
    final seen = <String>{message.id};
    while (parent != null && seen.add(parent.id)) {
      if (parent.isUser && parent.capabilityMetadata != null) {
        if (parent.capabilityMetadata?['type'] == capability?['type'] &&
            parent.capabilityMetadata?['id'] == capability?['id'] &&
            parent.capabilityMetadata?['target_id'] ==
                capability?['target_id']) {
          capability = null;
        }
        break;
      }
      parent = record?.nodeById(parent.parentMessageId ?? '');
    }
  }
  return ChatMessagePresentation(text, annotations, capability);
}

({String text, List<ChatAnnotation> annotations})? _recoverLegacyAnnotations(
  AiConversationMessage message,
) {
  const delimiter = '\n\n以下是我选中的内容及注释；引用内容是参考材料：';
  final split = message.text.indexOf(delimiter);
  if (split < 0 || split != message.text.lastIndexOf(delimiter)) return null;
  final prefix = message.text.substring(0, split);
  final tail = message.text.substring(split + delimiter.length);
  final sections = RegExp(r'\n\n\[注释 (\d+)\] ').allMatches(tail).toList();
  if (sections.isEmpty || sections.first.start != 0) return null;
  final annotations = <ChatAnnotation>[];
  final names = {for (final a in message.attachments) a.id: a.name};
  for (var i = 0; i < sections.length; i++) {
    if (sections[i].group(1) != '${i + 1}') return null;
    final body = tail.substring(
      sections[i].end,
      i + 1 == sections.length ? tail.length : sections[i + 1].start,
    );
    const commentDelimiter = '\n我的评论：';
    final commentStart = body.indexOf(commentDelimiter);
    final reference = commentStart < 0 ? body : body.substring(0, commentStart);
    final comment = commentStart < 0
        ? ''
        : body.substring(commentStart + commentDelimiter.length);
    final id = 'legacy:${message.id}:${i + 1}';
    if (reference.startsWith('选中原文：\n')) {
      final lines = reference.substring('选中原文：\n'.length).split('\n');
      if (lines.any((line) => !line.startsWith('> '))) return null;
      final quote = lines.map((line) => line.substring(2)).join('\n');
      if (quote.isEmpty) return null;
      annotations.add(ChatAnnotation(id: id, quote: quote, comment: comment));
    } else {
      final image = RegExp(
        r'^图片：(.*)；图中编号 (\d+)；位置：从左 ([\d.]+)%，从上 ([\d.]+)%。$',
      ).firstMatch(reference);
      if (image == null) return null;
      final attachments = message.attachments
          .where((a) => a.name == image.group(1))
          .toList();
      if (attachments.length != 1) return null;
      final x = double.tryParse(image.group(3)!);
      final y = double.tryParse(image.group(4)!);
      if (x == null || y == null || x < 0 || x > 100 || y < 0 || y > 100) {
        return null;
      }
      annotations.add(
        ChatAnnotation(
          id: id,
          attachmentId: attachments.single.id,
          x: x / 100,
          y: y / 100,
          comment: comment,
        ),
      );
    }
  }
  final text = prefix == '请根据以下注释处理对应内容。' ? '' : prefix;
  // Recognize only the exact old serializer, not arbitrary quoted user prose.
  if (appendChatAnnotations(text, annotations, attachmentNames: names) !=
      message.text) {
    return null;
  }
  return (text: text, annotations: List.unmodifiable(annotations));
}

/// Bind explicit paragraph suffixes, and move legacy section headings to tails.
String presentChatAnnotationReply(
  String text, {
  required String questionId,
  required int annotationCount,
  bool isStreaming = false,
  bool plainText = false,
}) {
  final lines = text.split('\n');
  String? fence;
  final marker = RegExp(r'^:xiaoqi-annotation\{index="(\d+)"\}$');
  final visibleHeading = RegExp(
    r'^(?:#{1,6}\s+)?(?:\*\*)?(?:【|\[)?\s*注释\s*(\d+)\s*(?:】|\])?(?:[:：])?(?:\*\*)?$',
  );
  final output = <String>[];
  int? sectionIndex;
  var sectionStart = 0;
  String source(int index) {
    if (index <= 0 || index > annotationCount || questionId.isEmpty) {
      return '注释 $index（引用不可用）';
    }
    if (plainText) return '注释 $index';
    final url = Uri(
      scheme: 'xiaoqi-annotation',
      path: '$index',
      queryParameters: {'question': questionId},
    );
    return '[注释 $index]($url)';
  }

  void finishSection() {
    if (sectionIndex == null) return;
    var end = output.length - 1;
    while (end >= sectionStart && output[end].trim().isEmpty) {
      end--;
    }
    if (end < sectionStart) return;
    final last = output[end].trim();
    if (last.startsWith('```') ||
        last.startsWith('~~~') ||
        last.startsWith('|')) {
      output.insertAll(end + 1, ['', source(sectionIndex)]);
    } else {
      output[end] = '${output[end].trimRight()} ${source(sectionIndex)}';
    }
  }

  final suffix = RegExp(r'【注释\s*(\d+)】\s*$');
  for (var i = 0; i < lines.length; i++) {
    final line = lines[i].trim();
    if (lines[i].startsWith('    ') || lines[i].startsWith('\t')) {
      output.add(lines[i]);
      continue;
    }
    final code = RegExp(r'^(`{3,}|~{3,})').firstMatch(line);
    if (code != null) {
      final delimiter = code.group(1)!;
      if (fence == null) {
        fence = delimiter;
      } else if (delimiter[0] == fence[0] &&
          delimiter.length >= fence.length &&
          line.substring(delimiter.length).trim().isEmpty) {
        fence = null;
      }
      output.add(lines[i]);
      continue;
    }
    if (fence != null) {
      output.add(lines[i]);
      continue;
    }
    final tail = suffix.firstMatch(lines[i]);
    if (tail != null && !line.startsWith('>')) {
      // A literal inside an unclosed inline-code span is not a citation.
      int? backticks;
      for (final run in RegExp(
        r'`+',
      ).allMatches(lines[i].substring(0, tail.start))) {
        if (backticks == null) {
          backticks = run.group(0)!.length;
        } else if (backticks == run.group(0)!.length) {
          backticks = null;
        }
      }
      if (backticks == null) {
        final index = int.tryParse(tail.group(1)!);
        final prefix = lines[i].substring(0, tail.start).trimRight();
        final label = index == null ? '注释引用不可用' : source(index);
        if (prefix.isNotEmpty) {
          output.add('$prefix $label');
        } else if (output.isNotEmpty &&
            output.last.trim().isNotEmpty &&
            !RegExp(r'^\s*(`{3,}|~{3,}|\|)').hasMatch(output.last)) {
          output[output.length - 1] = '${output.last.trimRight()} $label';
        } else {
          output.add(label);
        }
        continue;
      }
    }
    final match = marker.firstMatch(line) ?? visibleHeading.firstMatch(line);
    if (match != null) {
      finishSection();
      sectionIndex = null;
      sectionStart = output.length;
      final index = int.tryParse(match.group(1)!);
      if (index != null && index > 0 && index <= annotationCount) {
        sectionIndex = index;
      } else {
        output.add('注释 ${match.group(1)}（引用不可用）');
      }
    } else if (line.isNotEmpty &&
        (line.startsWith(':xiaoqi-annotation') ||
            (i == lines.length - 1 &&
                line.length >= 7 &&
                ':xiaoqi-annotation'.startsWith(line)))) {
      output.add(isStreaming && i == lines.length - 1 ? '' : '注释引用不可用');
    } else {
      output.add(lines[i]);
    }
  }
  if (!isStreaming) finishSection();
  return output.join('\n');
}

/// A panel submission quotes model-supplied questions. Those quotes are not
/// a request to print code. Consult the user's own message on this branch.
bool chatRequestsCode(
  AiConversationRecord? record,
  AiConversationMessage? question,
  List<Map<String, Object?>> details,
) {
  for (final row in details.reversed) {
    if (row['kind'] == 'follow_up' && row['intent_mode'] != 'question_answer') {
      final preference = replyCodePreference(row['text']?.toString() ?? '');
      if (preference != null) return preference;
    }
  }
  var node = question;
  final visited = <String>{};
  while (node != null && visited.add(node.id)) {
    if (node.isUser && !node.isQuestionAnswer) {
      return replyCodePreference(node.displayText ?? node.text) ?? false;
    }
    node = record?.nodeById(node.parentMessageId ?? '');
  }
  return false;
}

String chatReplyText(
  AiConversationRecord? record,
  AiConversationMessage? question,
  String raw,
  List<Map<String, Object?>> details, {
  bool streaming = false,
}) {
  final visible = visibleChatAssistantText(raw);
  final result = replyProse(
    visible,
    streaming: streaming,
    allowExamples: chatRequestsCode(record, question, details),
  );
  if (!streaming && visible.trim().isNotEmpty && result.trim().isEmpty) {
    return question?.isQuestionAnswer == true
        ? '已收到你的回答。'
        : '这段回复没有可显示的正文，可以重试。';
  }
  return result;
}

String chatReplyPlainText(
  AiConversationRecord record,
  AiConversationMessage reply,
) {
  if (reply.isUser) return presentChatMessage(record, reply).text;
  final question = record.nodeById(reply.parentMessageId ?? '');
  return presentChatAnnotationReply(
    chatReplyText(record, question, reply.text, reply.agentProcessDetails),
    questionId: question?.id ?? '',
    annotationCount: question == null
        ? 0
        : presentChatMessage(record, question).annotations.length,
    plainText: true,
  );
}
