import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../config/agent_surface_theme.dart';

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

/// Interleaves accepted answers with their reply, preserving submission order.
List<AgentReplySegment> splitAgentReplyAtQuestions(
  String text,
  Iterable<Map<String, Object?>> submissions,
) {
  final segments = <AgentReplySegment>[];
  final seen = <(String, String)>{};
  var cursor = 0;
  for (final submission in submissions) {
    final task = submission['task_id'];
    final ref = submission['interrupt_ref'];
    if (task is String && task.isNotEmpty && ref is String && ref.isNotEmpty) {
      if (!seen.add((task, ref))) continue;
    }
    final offset = _questionOffset(text, submission, cursor);
    if (offset > cursor) {
      segments.add(AgentReplyText(text.substring(cursor, offset)));
    }
    segments.add(AgentReplyQuestion(submission));
    cursor = offset;
  }
  if (cursor < text.length) {
    segments.add(AgentReplyText(text.substring(cursor)));
  }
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
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final rawQuestions = widget.value['questions'];
    if (rawQuestions is! List) return const SizedBox.shrink();
    final questions = rawQuestions
        .whereType<Map>()
        .where(
          (question) =>
              question['question'] is String &&
              (question['question'] as String).trim().isNotEmpty,
        )
        .toList();
    if (questions.isEmpty) return const SizedBox.shrink();
    final answers = widget.value['draft'] ?? widget.value['answers'];
    final theme = agentSurfaceTheme(context);
    final colors = theme.colorScheme;
    return Theme(
      data: theme,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Material(
          color: colors.surfaceContainerLow,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: BorderSide(color: colors.outlineVariant),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Semantics(
                expanded: _expanded,
                child: ListTile(
                  minTileHeight: 48,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 14),
                  title: Text(
                    '已提交问答（${questions.length} 题）',
                    style: theme.textTheme.labelLarge,
                  ),
                  trailing: SvgPicture.asset(
                    _expanded
                        ? 'assets/icons/extension_market/detail/caret-up.svg'
                        : 'assets/icons/extension_market/detail/caret-down.svg',
                    width: 16,
                    height: 16,
                    colorFilter: ColorFilter.mode(
                      colors.onSurfaceVariant,
                      BlendMode.srcIn,
                    ),
                    excludeFromSemantics: true,
                  ),
                  onTap: () => setState(() => _expanded = !_expanded),
                ),
              ),
              if (_expanded)
                for (final question in questions) ...[
                  Divider(height: 1, color: colors.outlineVariant),
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 10,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          question['question'] as String,
                          style: theme.textTheme.titleSmall,
                        ),
                        const SizedBox(height: 4),
                        Text(
                          _answerText(
                            answers is Map ? answers[question['id']] : null,
                          ),
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
            ],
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
