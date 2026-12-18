import 'package:flutter/material.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';

import 'note_editor_host.dart';

enum NoteEditorInsertAction { visualization, video, audio, file, table }

enum NoteEditorMoreAction { share, move, trash }

class NoteEditorNavigation extends StatelessWidget {
  const NoteEditorNavigation({
    super.key,
    required this.placeName,
    required this.onBack,
  });
  final String placeName;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: const BoxDecoration(
      border: Border(bottom: BorderSide(color: Color(0xFFEBECEE))),
    ),
    child: Padding(
      padding: EdgeInsets.symmetric(
        horizontal: notePageInset(context, MediaQuery.sizeOf(context).width),
        vertical: 3,
      ).copyWith(left: compactNoteEditor(context) ? 6 : null),
      child: Row(
        children: [
          NoteEditorPressable(
            label: '返回笔记列表',
            onTap: (_) => onBack(),
            child: Icon(
              PhosphorIconsBold.arrowLeft,
              size: compactNoteEditor(context) ? 21 : 25,
              color: noteEditorInk,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                if (placeName.isNotEmpty)
                  const Icon(
                    PhosphorIconsRegular.notebook,
                    size: 17,
                    color: noteEditorMuted,
                  ),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    placeName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: noteEditorInk,
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}

class NoteEditorTopBar extends StatelessWidget {
  const NoteEditorTopBar({
    super.key,
    required this.onFormat,
    required this.onImage,
    required this.onInsert,
    required this.onMore,
    required this.onHistory,
    required this.onLeaveInput,
    this.onOpenInsertMenu,
    required this.activeFormat,
    this.busy = false,
    this.enabled = true,
    this.shareAnchor,
    this.sideText = false,
  });

  final ValueChanged<String> onFormat;
  final VoidCallback onImage;
  final ValueChanged<NoteEditorInsertAction> onInsert;
  final ValueChanged<NoteEditorMoreAction> onMore;
  final Future<void> Function(BuildContext anchor) onHistory;
  final VoidCallback onLeaveInput;
  final VoidCallback? onOpenInsertMenu;
  final String? activeFormat;
  final bool busy;
  final bool enabled;
  final Key? shareAnchor;
  final bool sideText;

  Widget _button(
    BuildContext context,
    String label,
    IconData icon,
    Future<void> Function(BuildContext anchor) perform, {
    bool popup = false,
    Key? key,
    bool insert = false,
    VoidCallback? beforeAction,
  }) => NoteEditorPressable(
    key: key,
    label: label,
    targetSize: compactNoteEditor(context) ? 42 : 48,
    persistent: popup,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
    onTap: !enabled || (sideText && insert)
        ? null
        : (anchor) {
            (beforeAction ?? onLeaveInput)();
            return perform(anchor);
          },
    child: Icon(
      icon,
      size: compactNoteEditor(context) ? 19 : 22,
      color: sideText && insert ? noteEditorMuted : noteEditorInk,
    ),
  );

  @override
  Widget build(BuildContext context) => SizedBox(
    width: double.infinity,
    child: Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 8,
      runSpacing: 6,
      children: [
        _ToolGroup(
          children: [
            _button(
              context,
              '文字格式',
              PhosphorIconsRegular.textT,
              _showFormatMenu,
              popup: true,
            ),
            _button(
              context,
              '插入图片',
              PhosphorIconsRegular.imageSquare,
              (_) async => onImage(),
              insert: true,
            ),
            _button(
              context,
              '插入表格',
              PhosphorIconsRegular.gridFour,
              (_) async => onInsert(NoteEditorInsertAction.table),
              insert: true,
            ),
            _button(
              context,
              '插入',
              PhosphorIconsRegular.plus,
              _showInsertMenu,
              popup: true,
              insert: true,
              beforeAction: onOpenInsertMenu,
            ),
          ],
        ),
        _ToolGroup(
          children: [
            _button(
              context,
              '版本历史',
              PhosphorIconsRegular.clockCounterClockwise,
              onHistory,
              popup: true,
            ),
            _button(
              context,
              '更多操作',
              PhosphorIconsRegular.dotsThree,
              _showMoreMenu,
              popup: true,
              key: shareAnchor,
            ),
          ],
        ),
      ],
    ),
  );

  Future<void> _showFormatMenu(BuildContext anchor) async {
    final value = await showNoteEditorPopover<String>(
      context: anchor,
      anchor: anchor,
      builder: (menuContext) => NoteEditorMenuPanel(
        width: 208,
        children: [
          for (final item in const [
            ('h1', '一级标题', PhosphorIconsRegular.textHOne),
            ('h2', '二级标题', PhosphorIconsRegular.textHTwo),
            ('h3', '三级标题', PhosphorIconsRegular.textHThree),
            ('plain', '正文', PhosphorIconsRegular.textAlignLeft),
            ('ul', '无序列表', PhosphorIconsRegular.listBullets),
            ('ol', '有序列表', PhosphorIconsRegular.listNumbers),
            ('check', '任务清单', PhosphorIconsRegular.checkSquare),
          ])
            if (!sideText ||
                const {'h1', 'h2', 'h3', 'plain'}.contains(item.$1))
              NoteEditorMenuItem(
                label: item.$2,
                icon: item.$3,
                selected: (activeFormat ?? 'plain') == item.$1,
                onTap: () => closeNoteEditorPopover(menuContext, item.$1),
              ),
        ],
      ),
    );
    if (anchor.mounted && value != null) onFormat(value);
  }

  Future<void> _showInsertMenu(BuildContext anchor) async {
    final value = await showNoteEditorPopover<NoteEditorInsertAction>(
      context: anchor,
      anchor: anchor,
      builder: (menuContext) => NoteEditorMenuPanel(
        width: 180,
        children: [
          for (final item in const [
            (
              NoteEditorInsertAction.visualization,
              '可视化',
              PhosphorIconsRegular.squaresFour,
            ),
            (
              NoteEditorInsertAction.video,
              '视频',
              PhosphorIconsRegular.videoCamera,
            ),
            (
              NoteEditorInsertAction.audio,
              '音频',
              PhosphorIconsRegular.musicNote,
            ),
            (NoteEditorInsertAction.file, '文件', PhosphorIconsRegular.file),
          ])
            NoteEditorMenuItem(
              label: item.$2,
              icon: item.$3,
              onTap: () => closeNoteEditorPopover(menuContext, item.$1),
            ),
        ],
      ),
    );
    if (!anchor.mounted || value == null) return;
    if (value != NoteEditorInsertAction.audio &&
        value != NoteEditorInsertAction.file) {
      onLeaveInput();
    }
    onInsert(value);
  }

  Future<void> _showMoreMenu(BuildContext anchor) async {
    final value = await showNoteEditorPopover<NoteEditorMoreAction>(
      context: anchor,
      anchor: anchor,
      alignEnd: true,
      builder: (menuContext) => NoteEditorMenuPanel(
        width: 204,
        children: [
          NoteEditorMenuItem(
            label: '分享 PDF',
            icon: PhosphorIconsRegular.export,
            enabled: !busy,
            onTap: () =>
                closeNoteEditorPopover(menuContext, NoteEditorMoreAction.share),
          ),
          NoteEditorMenuItem(
            label: '移动到笔记本',
            icon: PhosphorIconsRegular.folder,
            enabled: !busy,
            onTap: () =>
                closeNoteEditorPopover(menuContext, NoteEditorMoreAction.move),
          ),
          const NoteEditorMenuDivider(),
          NoteEditorMenuItem(
            label: '移入回收站',
            icon: PhosphorIconsRegular.trash,
            enabled: !busy,
            danger: true,
            onTap: () =>
                closeNoteEditorPopover(menuContext, NoteEditorMoreAction.trash),
          ),
        ],
      ),
    );
    if (anchor.mounted && value != null) onMore(value);
  }
}

class _ToolGroup extends StatelessWidget {
  const _ToolGroup({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      gradient: const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [Colors.white, Color(0xFFFAFAFB)],
      ),
      borderRadius: BorderRadius.circular(10),
      border: Border.all(color: noteEditorDivider, width: .8),
      boxShadow: const [
        BoxShadow(
          color: Color(0x100B1020),
          blurRadius: 8,
          offset: Offset(0, 2),
        ),
      ],
    ),
    child: Row(mainAxisSize: MainAxisSize.min, children: children),
  );
}
