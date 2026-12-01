import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../config/agent_surface_theme.dart';
import '../models/agent_result_card.dart';

sealed class AgentReplySegment {
  const AgentReplySegment();
}

final class AgentReplyText extends AgentReplySegment {
  const AgentReplyText(this.text);

  final String text;
}

final class AgentReplyQuestion extends AgentReplySegment {
  const AgentReplyQuestion(this.value);

  final Map<String, Object?> value;
}

final class AgentReplyResult extends AgentReplySegment {
  const AgentReplyResult(this.card);

  final AgentResultCardData card;
}

/// Places accepted answers and result cards at their positions in the reply.
List<AgentReplySegment> splitAgentReplyAtQuestions(
  String text,
  Iterable<Map<String, Object?>> submissions, {
  List<AgentResultCardData> resultCards = const [],
}) {
  final segments = <AgentReplySegment>[];
  final seen = <(String, String)>{};
  final orderedCards = resultCards.indexed.toList()
    ..sort((a, b) {
      final byOffset = b.$2.textAfter.compareTo(a.$2.textAfter);
      return byOffset == 0 ? a.$1.compareTo(b.$1) : byOffset;
    });
  var cardIndex = 0;
  var cursor = 0;
  void addTextAndCardsThrough(int end) {
    while (cardIndex < orderedCards.length) {
      final card = orderedCards[cardIndex].$2;
      final offset = (text.length - card.textAfter)
          .clamp(cursor, text.length)
          .toInt();
      if (offset > end) break;
      if (offset > cursor) {
        segments.add(AgentReplyText(text.substring(cursor, offset)));
      }
      segments.add(AgentReplyResult(card));
      cursor = offset;
      cardIndex++;
    }
    if (end > cursor) segments.add(AgentReplyText(text.substring(cursor, end)));
    cursor = end;
  }

  for (final submission in submissions) {
    final task = submission['task_id'];
    final ref = submission['interrupt_ref'];
    if (task is String && task.isNotEmpty && ref is String && ref.isNotEmpty) {
      if (!seen.add((task, ref))) continue;
    }
    final offset = _questionOffset(text, submission, cursor);
    addTextAndCardsThrough(offset);
    segments.add(AgentReplyQuestion(submission));
  }
  addTextAndCardsThrough(text.length);
  return segments;
}

int _questionOffset(String text, Map<String, Object?> submission, int cursor) {
  final offset = submission['offset'];
  var target = offset is int
      ? offset.clamp(cursor, text.length).toInt()
      : cursor;
  final tail = submission['prefix_tail'];
  if (tail is String &&
      tail.isNotEmpty &&
      (target < tail.length || !text.startsWith(tail, target - tail.length))) {
    // The final response may have changed the text preceding the interruption.
    // Only an exact suffix identifies that location in the revised response.
    var best = cursor;
    var distance = text.length + 1;
    var match = text.indexOf(
      tail,
      cursor > tail.length ? cursor - tail.length : 0,
    );
    while (match >= 0) {
      final end = match + tail.length;
      final delta = (end - target).abs();
      if (delta < distance) {
        best = end;
        distance = delta;
      }
      if (end >= target) break;
      match = text.indexOf(tail, match + 1);
    }
    target = best;
  }
  // A stale offset must not split a UTF-16 surrogate pair.
  if (target > cursor && target < text.length) {
    final unit = text.codeUnitAt(target);
    final previous = text.codeUnitAt(target - 1);
    if (unit >= 0xDC00 &&
        unit <= 0xDFFF &&
        previous >= 0xD800 &&
        previous <= 0xDBFF) {
      return target - 1;
    }
  }
  return target;
}

class AgentQuestionSummary extends StatefulWidget {
  const AgentQuestionSummary({super.key, required this.value});

  final Map<String, Object?> value;

  @override
  State<AgentQuestionSummary> createState() => _AgentQuestionSummaryState();
}

class _AgentQuestionSummaryState extends State<AgentQuestionSummary> {
  int _page = 0;

  @override
  Widget build(BuildContext context) {
    final rawQuestions = widget.value['questions'];
    if (rawQuestions is! List) return const SizedBox.shrink();
    final questions = rawQuestions
        .whereType<Map>()
        .where(
          (q) =>
              q['question'] is String &&
              (q['question'] as String).trim().isNotEmpty,
        )
        .toList();
    if (questions.isEmpty) return const SizedBox.shrink();
    final page = _page.clamp(0, questions.length - 1);
    final question = questions[page];
    final answers = widget.value['answers'] ?? widget.value['draft'];
    final answer = _answerText(answers is Map ? answers[question['id']] : null);
    final theme = agentSurfaceTheme(context);
    final colors = theme.colorScheme;
    final pair = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          question['question'] as String,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: colors.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 4),
        Text.rich(
          TextSpan(
            children: [
              TextSpan(
                text: '你的回答　',
                style: TextStyle(color: colors.onSurfaceVariant),
              ),
              TextSpan(text: answer),
            ],
          ),
          style: theme.textTheme.bodyMedium?.copyWith(color: colors.onSurface),
        ),
      ],
    );
    final pager = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _pageButton(-1, page, questions.length, theme),
        Semantics(
          liveRegion: true,
          label: '第 ${page + 1} 题，共 ${questions.length} 题',
          excludeSemantics: true,
          child: Text(
            '${page + 1} / ${questions.length}',
            style: theme.textTheme.labelMedium,
          ),
        ),
        _pageButton(1, page, questions.length, theme),
      ],
    );
    return Theme(
      data: theme,
      child: Container(
        width: double.infinity,
        margin: const EdgeInsets.symmetric(vertical: 6),
        padding: const EdgeInsetsDirectional.fromSTEB(14, 8, 6, 8),
        decoration: BoxDecoration(
          color: colors.surfaceContainerLow,
          borderRadius: BorderRadius.circular(10),
        ),
        child: LayoutBuilder(
          builder: (context, constraints) {
            if (questions.length == 1) return pair;
            if (constraints.maxWidth /
                    MediaQuery.textScalerOf(context).scale(1) <
                260) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  pair,
                  Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: pager,
                  ),
                ],
              );
            }
            return Row(
              children: [
                Expanded(child: pair),
                pager,
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _pageButton(int direction, int page, int count, ThemeData theme) {
    final next = page + direction;
    final enabled = next >= 0 && next < count;
    return IconButton(
      tooltip: direction < 0 ? '上一题' : '下一题',
      onPressed: enabled ? () => setState(() => _page = next) : null,
      icon: RotatedBox(
        quarterTurns: direction < 0 ? 2 : 0,
        child: SvgPicture.asset(
          'assets/icons/extension_market/detail/caret-right.svg',
          width: 16,
          height: 16,
          colorFilter: ColorFilter.mode(
            enabled ? theme.colorScheme.onSurface : theme.disabledColor,
            BlendMode.srcIn,
          ),
        ),
      ),
    );
  }

  String _answerText(Object? answer) {
    if (answer is String && answer.trim().isNotEmpty) return answer;
    if (answer is! Map) return '未回答';
    final options = answer['selected_options'];
    final custom = answer['custom_text'];
    final lines = [
      if (options is List)
        options
            .whereType<String>()
            .where((text) => text.trim().isNotEmpty)
            .join('、'),
      if (custom is String && custom.trim().isNotEmpty) custom,
    ]..removeWhere((line) => line.isEmpty);
    return lines.isEmpty ? '未回答' : lines.join('\n');
  }
}
