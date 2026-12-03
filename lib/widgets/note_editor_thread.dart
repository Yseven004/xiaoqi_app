import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';

import 'note_editor_controls.dart';

typedef NoteEditorAppliedReplacement = ({
  String beforeDocument,
  String afterDocument,
  String originalQuote,
  TextSelection originalRange,
});

class NoteEditorExchange {
  NoteEditorExchange(this.question, this.parentSnapshotId);

  final String question;
  final String? parentSnapshotId;
  String answer = '';
  String? replacement;
  String? replacementSourceQuote;
  String? error;
  NoteEditorAppliedReplacement? appliedReplacement;
  bool get applied => appliedReplacement != null;
  IconData? reaction;
}

class NoteEditorThread {
  NoteEditorThread(this.quote);

  String quote;
  final exchanges = <NoteEditorExchange>[];
  bool busy = false;

  NoteEditorExchange? get latestApplied =>
      exchanges.where((exchange) => exchange.applied).lastOrNull;
}

class NoteEditorThreadCard extends StatelessWidget {
  const NoteEditorThreadCard({
    super.key,
    required this.thread,
    required this.controller,
    required this.focusNode,
    required this.onSend,
    required this.onVoice,
    required this.onCollapse,
    required this.onReplace,
    required this.onRetry,
    required this.onReaction,
    required this.onDelete,
    required this.onEdit,
    required this.recording,
  });

  final NoteEditorThread thread;
  final TextEditingController controller;
  final FocusNode focusNode;
  final ValueChanged<String> onSend;
  final VoidCallback onVoice;
  final VoidCallback onCollapse;
  final ValueChanged<NoteEditorExchange> onReplace;
  final VoidCallback onRetry;
  final void Function(NoteEditorExchange, IconData) onReaction;
  final ValueChanged<NoteEditorExchange> onDelete;
  final ValueChanged<NoteEditorExchange> onEdit;
  final bool recording;

  @override
  Widget build(BuildContext context) {
    if (thread.exchanges.isEmpty) {
      return NoteEditorPromptBar(
        controller: controller,
        focusNode: focusNode,
        hint: '向 π 提问',
        mention: '@π',
        onSubmit: onSend,
        onVoice: onVoice,
        recording: recording,
      );
    }
    final colors = Theme.of(context).colorScheme;
    final wide = MediaQuery.sizeOf(context).width >= 600;
    final latestApplied = thread.latestApplied;
    final text = TextStyle(
      color: colors.onSurface,
      fontSize: wide ? 17 : 14,
      height: 1.5,
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: colors.outlineVariant),
        boxShadow: [
          BoxShadow(
            blurRadius: 12,
            offset: const Offset(0, 4),
            color: colors.shadow.withValues(alpha: .08),
          ),
        ],
      ),
      child: Padding(
        padding: EdgeInsets.all(wide ? 16 : 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final entry in thread.exchanges) ...[
              _ThreadRow(
                avatar: '你',
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            '你',
                            style: text.copyWith(fontWeight: FontWeight.w600),
                          ),
                        ),
                        if (entry.reaction case final reaction?)
                          Icon(reaction, size: 18),
                        if (identical(entry, thread.exchanges.last)) ...[
                          PopupMenuButton<IconData>(
                            tooltip: '添加回应',
                            icon: const Icon(PhosphorIcons.smiley, size: 19),
                            onSelected: (icon) => onReaction(entry, icon),
                            itemBuilder: (_) => const [
                              PopupMenuItem(
                                value: PhosphorIcons.thumbsUp,
                                child: Text('赞'),
                              ),
                              PopupMenuItem(
                                value: PhosphorIcons.heart,
                                child: Text('喜欢'),
                              ),
                              PopupMenuItem(
                                value: PhosphorIcons.smiley,
                                child: Text('微笑'),
                              ),
                              PopupMenuItem(
                                value: PhosphorIcons.handWaving,
                                child: Text('挥手'),
                              ),
                            ],
                          ),
                          PopupMenuButton<_ThreadAction>(
                            tooltip: '消息操作',
                            icon: const Icon(PhosphorIcons.dotsThree, size: 21),
                            onSelected: (action) {
                              switch (action) {
                                case _ThreadAction.copy:
                                  Clipboard.setData(
                                    ClipboardData(text: entry.question),
                                  );
                                case _ThreadAction.edit:
                                  onEdit(entry);
                                case _ThreadAction.delete:
                                  onDelete(entry);
                                case _ThreadAction.collapse:
                                  onCollapse();
                              }
                            },
                            itemBuilder: (_) => [
                              const PopupMenuItem(
                                value: _ThreadAction.copy,
                                child: Text('复制内容'),
                              ),
                              PopupMenuItem(
                                value: _ThreadAction.edit,
                                enabled: !thread.busy,
                                child: const Text('编辑'),
                              ),
                              PopupMenuItem(
                                value: _ThreadAction.delete,
                                enabled: !thread.busy,
                                child: const Text('删除'),
                              ),
                              const PopupMenuDivider(),
                              const PopupMenuItem(
                                value: _ThreadAction.collapse,
                                child: Text('收起对话'),
                              ),
                            ],
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text.rich(
                      TextSpan(
                        style: text,
                        children: [
                          const TextSpan(
                            text: '@π ',
                            style: TextStyle(fontWeight: FontWeight.w600),
                          ),
                          TextSpan(text: entry.question),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              _ThreadRow(
                avatar: 'π',
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (entry.error != null) ...[
                      Text(entry.error!, style: text),
                      if (identical(entry, thread.exchanges.last))
                        Align(
                          alignment: Alignment.centerLeft,
                          child: TextButton(
                            onPressed: thread.busy ? null : onRetry,
                            child: const Text('重试'),
                          ),
                        ),
                    ] else if (entry.answer.isNotEmpty)
                      Text(entry.answer, style: text)
                    else if (entry.replacement == null)
                      Semantics(
                        liveRegion: true,
                        child: Text(
                          '处理中…',
                          style: text.copyWith(color: colors.onSurfaceVariant),
                        ),
                      ),
                    if (entry.replacement case final replacement?) ...[
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              '建议修改为',
                              style: text.copyWith(
                                color: colors.onSurfaceVariant,
                              ),
                            ),
                          ),
                          if (entry.applied)
                            Text(
                              '已采用',
                              style: text.copyWith(
                                color: colors.onSurfaceVariant,
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 7),
                      DecoratedBox(
                        decoration: BoxDecoration(
                          color: colors.surfaceContainerLow,
                          border: Border.all(color: colors.outlineVariant),
                          borderRadius: BorderRadius.circular(9),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.all(10),
                          child: Text(replacement, style: text),
                        ),
                      ),
                      const SizedBox(height: 8),
                      if (identical(entry, latestApplied))
                        OutlinedButton(
                          onPressed: thread.busy
                              ? null
                              : () => onReplace(entry),
                          child: const Text('撤回'),
                        )
                      else if (!entry.applied &&
                          identical(entry, thread.exchanges.last))
                        FilledButton(
                          onPressed: thread.busy
                              ? null
                              : () => onReplace(entry),
                          child: const Text('采用修改'),
                        ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 14),
            ],
            _ThreadRow(
              avatar: '你',
              child: NoteEditorPromptBar(
                controller: controller,
                focusNode: focusNode,
                hint: '回复…',
                onSubmit: onSend,
                busy: thread.busy,
                onVoice: onVoice,
                recording: recording,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

enum _ThreadAction { copy, edit, delete, collapse }

class _ThreadRow extends StatelessWidget {
  const _ThreadRow({required this.avatar, required this.child});
  final String avatar;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final user = avatar == '你';
    final wide = MediaQuery.sizeOf(context).width >= 600;
    final avatarSize = wide ? 33.0 : 26.0;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 5, right: 10),
          child: ExcludeSemantics(
            child: Container(
              alignment: Alignment.center,
              height: avatarSize,
              width: avatarSize,
              decoration: BoxDecoration(
                color: user ? colors.onSurfaceVariant : colors.surface,
                shape: BoxShape.circle,
                border: Border.all(color: colors.outlineVariant),
              ),
              child: Text(
                avatar,
                style: TextStyle(
                  color: user ? colors.surface : colors.onSurfaceVariant,
                  fontSize: 12,
                ),
              ),
            ),
          ),
        ),
        Expanded(child: child),
      ],
    );
  }
}
