import 'package:flutter/material.dart';
import 'package:flutter_quill/flutter_quill.dart' as quill;
import 'package:flutter_svg/flutter_svg.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';

import 'package:pi_resources/note_templates.dart' show notePalette, noteHighlights;
import 'note_editor_host.dart';
import '../features/study_notes/paper_icon.dart';
import '../features/study_notes/note_layout.dart' show noteColor;

part 'note_editor_format.dart';

enum NoteEditorInsertAction {
  image('图片', PaperIcon.picture),
  video('视频', PaperIcon.video),
  table('表格', PaperIcon.table),
  visualization('可视化', PaperIcon.visual),
  sticky('便签', PaperIcon.sticky),
  sticker('贴纸', PaperIcon.sticker),
  textbox('文本框', PaperIcon.textbox),
  formula('公式', PaperIcon.formula),
  divider('分隔线', PaperIcon.split),
  focus('重点框', PaperIcon.focus),
  audio('录音', PaperIcon.mic),
  file('文件', PaperIcon.file);

  const NoteEditorInsertAction(this.label, this.icon);
  final String label;
  final PaperIcon icon;
}

enum NoteEditorMoreAction { history, share, move, trash }

enum NotePanel {
  format,
  add,
  textColor,
  highlight;

  bool get isFormat => this != add;
  bool get isPalette => this == textColor || this == highlight;
}

double _toolInset(BuildContext context) =>
    (notePageInset(context, MediaQuery.sizeOf(context).width) - 12).clamp(2.0, 40.0);

class NoteEditorNavigation extends StatelessWidget {
  const NoteEditorNavigation({
    super.key,
    required this.placeName,
    required this.onBack,
    required this.editing,
    required this.enabled,
    required this.onMore,
    required this.onDone,
    required this.shareAnchor,
    this.date,
    this.onUndo,
    this.onRedo,
  });
  final String placeName;
  final DateTime? date;
  final bool editing, enabled;
  final Key shareAnchor;
  final VoidCallback onBack, onDone;
  final VoidCallback? onUndo, onRedo;
  final ValueChanged<NoteEditorMoreAction> onMore;

  Future<void> _more(BuildContext anchor) async {
    final value = await showNoteEditorPopover<NoteEditorMoreAction>(
      context: anchor,
      anchor: anchor,
      alignEnd: true,
      builder: (menu) => NoteEditorMenuPanel(
        width: 206,
        children: [
          for (final item in const [
            (NoteEditorMoreAction.history, '版本历史', PhosphorIconsRegular.clockCounterClockwise),
            (NoteEditorMoreAction.share, '分享 PDF', PhosphorIconsRegular.export),
            (NoteEditorMoreAction.move, '移动到笔记本', PhosphorIconsRegular.folder),
            (NoteEditorMoreAction.trash, '移入回收站', PhosphorIconsRegular.trash),
          ]) ...[
            if (item.$1 == NoteEditorMoreAction.trash) const NoteEditorMenuDivider(),
            NoteEditorMenuItem(
              label: item.$2,
              icon: item.$3,
              danger: item.$1 == NoteEditorMoreAction.trash,
              onTap: () => closeNoteEditorPopover(menu, item.$1),
            ),
          ],
        ],
      ),
    );
    if (anchor.mounted && value != null) onMore(value);
  }

  Widget _tool(String label, IconData icon, VoidCallback? tap) => NoteEditorPressable(
    label: label,
    onTap: tap == null ? null : (_) => tap(),
    child: Icon(icon, size: 23, color: tap == null ? const Color(0xffb1b2b6) : noteEditorInk),
  );

  @override
  Widget build(BuildContext context) {
    final inset = notePageInset(context, MediaQuery.sizeOf(context).width);
    final stamp = date?.toLocal();
    String pad(int n) => n.toString().padLeft(2, '0');
    return DecoratedBox(
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: noteEditorDivider)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: EdgeInsets.symmetric(horizontal: _toolInset(context)),
            child: Stack(
              alignment: Alignment.center,
              children: [
                Align(
                  alignment: Alignment.centerLeft,
                  child: _tool('返回笔记列表', PhosphorIconsRegular.arrowLeft, onBack),
                ),
                if (editing)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _tool('撤销', PhosphorIconsRegular.arrowBendUpLeft, onUndo),
                      _tool('重做', PhosphorIconsRegular.arrowBendUpRight, onRedo),
                    ],
                  ),
                Align(
                  alignment: Alignment.centerRight,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (editing)
                        _tool('完成编辑', PhosphorIconsRegular.check, enabled ? onDone : null),
                      if (enabled)
                        NoteEditorPressable(
                          key: shareAnchor,
                          label: '更多',
                          persistent: true,
                          onTap: _more,
                          child: const Icon(
                            PhosphorIconsBold.dotsThree,
                            size: 25,
                            color: noteEditorInk,
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          if (placeName.isNotEmpty)
            Padding(
              padding: EdgeInsets.fromLTRB(inset, 0, inset, 10),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  [
                    if (stamp != null)
                      '${stamp.month}月${stamp.day}日 ${pad(stamp.hour)}:${pad(stamp.minute)}',
                    placeName,
                  ].join('   |   '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 13, color: noteEditorMuted),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class NoteEditorBottomBar extends StatelessWidget {
  const NoteEditorBottomBar({
    super.key,
    required this.keyboardHeight,
    required this.panel,
    required this.onPanel,
    required this.onDraw,
    required this.onFormat,
    required this.onInsert,
    required this.onInline,
    required this.onIndent,
    required this.format,
    required this.onColor,
    required this.attributes,
    required this.title,
    required this.titleColor,
    required this.sideText,
    required this.cell,
  });
  final NotePanel? panel;
  final double keyboardHeight;
  final ValueChanged<NotePanel> onPanel;
  final VoidCallback? onDraw;
  final ValueChanged<String> onFormat;
  final ValueChanged<NoteEditorInsertAction> onInsert;
  final ValueChanged<quill.Attribute> onInline;
  final ValueChanged<bool> onIndent;
  final void Function(Color? value, bool background) onColor;
  final String? format;
  final Map<String, quill.Attribute> attributes;
  final bool title, sideText;
  final int titleColor;
  final Map<String, dynamic>? cell;

  @override
  Widget build(BuildContext context) {
    final wide = !compactNoteEditor(context);
    if (panel?.isFormat == true) {
      return _NoteFormatPanel(this, wide: wide);
    }
    Widget item(String label, Widget icon, VoidCallback? action, {bool selected = false}) =>
        SizedBox(
          width: 48,
          child: Semantics(
            button: true,
            label: label,
            selected: selected,
            enabled: action != null,
            child: InkWell(
              onTap: action,
              excludeFromSemantics: false,
              child: Center(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: selected ? noteEditorMenuHighlight : null,
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 6),
                    child: ExcludeSemantics(
                      child: Opacity(
                        opacity: action == null ? 0.36 : 1,
                        child: FittedBox(fit: BoxFit.scaleDown, child: icon),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
    return Material(
      color: Colors.white,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Divider(height: 1, color: noteEditorDivider),
          SizedBox(
            height: wide ? 54 : 49,
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: _toolInset(context)),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  if (onDraw != null)
                    item(
                      '绘图',
                      SvgPicture.asset(
                        'assets/icons/composer-draw.svg',
                        width: 26,
                        height: 26,
                        colorFilter: const ColorFilter.mode(noteEditorInk, BlendMode.srcIn),
                      ),
                      onDraw,
                    ),
                  item(
                    '清单',
                    const CustomPaint(size: Size(25, 24), painter: _ChecklistIcon()),
                    cell != null || sideText || title
                        ? null
                        : () => onFormat(format == 'check' ? 'plain' : 'check'),
                    selected: cell == null && !title && !sideText && format == 'check',
                  ),
                  item(
                    '格式',
                    const Text(
                      'Aa',
                      style: TextStyle(fontSize: 23, height: 1.1, color: noteEditorInk),
                    ),
                    () => onPanel(NotePanel.format),
                  ),
                  item(
                    '添加',
                    Icon(
                      PhosphorIconsRegular.plusCircle,
                      size: 26,
                      color: panel == NotePanel.add ? const Color(0xff076df6) : noteEditorInk,
                    ),
                    cell != null || sideText ? null : () => onPanel(NotePanel.add),
                    selected: panel == NotePanel.add,
                  ),
                ],
              ),
            ),
          ),
          if (panel == NotePanel.add)
            ConstrainedBox(
              // The outgoing IME and the incoming panel share the same strip.
              // Never briefly stack both on top of the selected line.
              constraints: BoxConstraints(
                maxHeight:
                    ((MediaQuery.sizeOf(context).height * .45).clamp(88, 260) - keyboardHeight)
                        .clamp(0, 260)
                        .toDouble(),
              ),
              child: SingleChildScrollView(child: _insert(context)),
            ),
        ],
      ),
    );
  }

  Widget _insert(BuildContext context) => DecoratedBox(
    decoration: const BoxDecoration(
      border: Border(top: BorderSide(color: noteEditorDivider)),
    ),
    child: Padding(
      padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
      child: LayoutBuilder(
        builder: (context, bounds) => Wrap(
          children: [
            for (final entry in NoteEditorInsertAction.values)
              SizedBox(
                width: bounds.maxWidth / (bounds.maxWidth >= 560 ? 6 : 4),
                child: Semantics(
                  button: true,
                  child: InkWell(
                    onTap: () => onInsert(entry),
                    borderRadius: BorderRadius.circular(12),
                    highlightColor: const Color(0xffe6f0ff),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          entry.icon.icon(size: 25),
                          const SizedBox(height: 7),
                          Text(
                            entry.label,
                            style: const TextStyle(
                              fontSize: 14,
                              height: 1.35,
                              color: noteEditorInk,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    ),
  );
}

class _ChecklistIcon extends CustomPainter {
  const _ChecklistIcon({this.color = noteEditorInk, this.background = Colors.white});
  final Color color;
  final Color background;
  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 25, size.height / 24);
    final p = Paint()
      ..color = color
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 1.7;
    canvas.drawCircle(const Offset(5.3, 5.8), 4.65, p);
    p
      ..color = background
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.3;
    canvas.drawPath(
      Path()
        ..moveTo(3.2, 5.9)
        ..lineTo(4.8, 7.5)
        ..lineTo(7.5, 4.2),
      p,
    );
    p
      ..color = color
      ..strokeWidth = 1.7;
    canvas.drawCircle(const Offset(5.3, 18.1), 3.95, p);
    for (final y in [5.8, 18.1]) {
      canvas.drawLine(Offset(14, y), Offset(24, y), p);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_ChecklistIcon old) => old.color != color || old.background != background;
}
