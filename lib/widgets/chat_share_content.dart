import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:gpt_markdown/gpt_markdown.dart';

import '../features/ai_study_annotation/data/chat_share.dart';
import 'reply_markdown_theme.dart';

/// Both selection and image export use the same read-only transcript. Never
/// resolve chat attachments, tool URLs or remote images from a shared answer.
class ChatShareContent extends StatelessWidget {
  const ChatShareContent({super.key, required this.round});
  final ChatShareRound round;

  @override
  Widget build(BuildContext context) {
    final light = Theme.of(context).brightness == Brightness.light
        ? Theme.of(context)
        : ThemeData.light();
    return Theme(
      data: replyMarkdownTheme(light),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (round.question.isNotEmpty)
            Align(
              alignment: Alignment.centerRight,
              child: LayoutBuilder(
                builder: (context, constraints) => Container(
                  constraints: BoxConstraints(
                    maxWidth: constraints.maxWidth * .88,
                  ),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xfff5f5f5),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    round.question,
                    style: const TextStyle(
                      fontSize: 16,
                      height: 1.45,
                      color: Color(0xff191919),
                    ),
                  ),
                ),
              ),
            ),
          if (round.question.isNotEmpty && round.answer.isNotEmpty)
            const SizedBox(height: 14),
          if (round.answer.isNotEmpty)
            GptMarkdown(
              round.answer,
              orderedListBuilder: replyOrderedListItem,
              unOrderedListBuilder: replyUnorderedListItem,
              animation: GptMarkdownAnimation.none,
              blockAnimation: GptMarkdownBlockAnimation.none,
              style: replyBodyStyle(
                context,
              ).copyWith(color: const Color(0xff151515)),
              styleSheet: replyMarkdownStyle,
              imageBuilder: (_, _, _, _) => const Text('〔图片〕'),
              codeBuilder: (_, _, code, _) => Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                color: const Color(0xfff5f5f5),
                child: Text(
                  code,
                  style: const TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 13,
                    color: Color(0xff252525),
                  ),
                ),
              ),
              tableBuilder: _table,
            ),
          if (round.sources.isNotEmpty) ...[
            const SizedBox(height: 14),
            const Text(
              '网页来源',
              style: TextStyle(color: Color(0xff686868), fontSize: 13),
            ),
            for (final (index, source) in round.sources.indexed)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  '${index + 1}. ${source.title} · ${Uri.parse(source.url).host}',
                  style: const TextStyle(
                    color: Color(0xff656565),
                    fontSize: 13,
                  ),
                ),
              ),
          ],
        ],
      ),
    );
  }

  // A horizontal viewport is unsuitable for an image. Wide tables continue
  // below, with the first column repeated for context.
  Widget _table(
    BuildContext context,
    List<CustomTableRow> rows,
    TextStyle style,
    GptMarkdownConfig config,
  ) {
    if (rows.isEmpty || rows.first.fields.isEmpty) {
      return const SizedBox.shrink();
    }
    return LayoutBuilder(
      builder: (context, box) {
        final columns = rows.first.fields.length;
        final capacity = math.max(2, (box.maxWidth / 72).floor());
        final groups = <List<int>>[];
        for (var start = 0; start < columns;) {
          final end = math.min(
            columns,
            start + capacity - (start == 0 ? 0 : 1),
          );
          groups.add([if (start > 0) 0, for (var j = start; j < end; j++) j]);
          start = end;
        }
        return Column(
          children: [
            for (final group in groups)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Table(
                  children: [
                    for (final (i, row) in rows.indexed)
                      TableRow(
                        decoration: BoxDecoration(
                          border: Border(
                            bottom: BorderSide(
                              color: i == 0
                                  ? const Color(0xffd9d9d9)
                                  : const Color(0xffe9e9e9),
                              width: .8,
                            ),
                          ),
                        ),
                        children: [
                          for (final j in group)
                            Padding(
                              padding: const EdgeInsets.only(
                                top: 5,
                                bottom: 5,
                                right: 6,
                              ),
                              child: Text(
                                j < row.fields.length ? row.fields[j].data : '',
                                style: style.copyWith(
                                  fontSize: 15,
                                  height: 1.5,
                                  fontWeight: i == 0
                                      ? FontWeight.w600
                                      : FontWeight.w400,
                                ),
                              ),
                            ),
                        ],
                      ),
                  ],
                ),
              ),
          ],
        );
      },
    );
  }
}
