import 'package:flutter/material.dart';
import 'package:flutter_quill/flutter_quill.dart' as quill;
import 'package:flutter_svg/flutter_svg.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';

import 'package:pi_resources/note_templates.dart' show notePalette, noteHighlights;
import 'note_editor_host.dart';
import '../features/study_notes/paper_icon.dart';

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

enum NotePanel { format, add }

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
  final Map<String, dynamic>? cell;

  @override
  Widget build(BuildContext context) {
    final wide = !compactNoteEditor(context);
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
                    selected: panel == NotePanel.format,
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
          if (panel != null)
            ConstrainedBox(
              // The outgoing IME and the incoming panel share the same strip.
              // Never briefly stack both on top of the selected line.
              constraints: BoxConstraints(
                maxHeight:
                    ((MediaQuery.sizeOf(context).height * .45).clamp(88, 260) - keyboardHeight)
                        .clamp(0, 260)
                        .toDouble(),
              ),
              child: SingleChildScrollView(
                child: panel == NotePanel.add ? _insert(context) : _format(context),
              ),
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

  Widget _format(BuildContext context) {
    Widget row(List<Widget> items) => SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(mainAxisSize: MainAxisSize.min, children: items),
    );
    Widget tool(String label, Widget child, VoidCallback tap, {bool selected = false}) =>
        Semantics(
          selected: selected,
          child: Tooltip(
            message: label,
            child: Material(
              color: selected ? noteEditorMenuHighlight : Colors.transparent,
              borderRadius: BorderRadius.circular(8),
              child: InkWell(
                onTap: tap,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
                  child: Center(child: child),
                ),
              ),
            ),
          ),
        );
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (!title) ...[
            if (cell == null)
              row([
                for (final p in const [
                  ('h1', '一级标题', 'H1'),
                  ('h2', '二级标题', 'H2'),
                  ('h3', '三级标题', 'H3'),
                  ('plain', '正文', '正文'),
                  ('quote', '引用', '引用'),
                ])
                  if (!sideText || p.$1 != 'quote')
                    tool(
                      p.$2,
                      Text(p.$3, style: const TextStyle(fontSize: 16, color: noteEditorInk)),
                      () => onFormat(p.$1),
                      selected: (format ?? 'plain') == p.$1,
                    ),
                if (!sideText) ...[
                  tool(
                    '无序列表',
                    const Icon(PhosphorIconsRegular.listBullets),
                    () => onFormat(format == 'ul' ? 'plain' : 'ul'),
                    selected: format == 'ul',
                  ),
                  tool(
                    '有序列表',
                    const Icon(PhosphorIconsRegular.listNumbers),
                    () => onFormat(format == 'ol' ? 'plain' : 'ol'),
                    selected: format == 'ol',
                  ),
                ],
              ]),
            if (!sideText) ...[
              row([
                for (final m in const [
                  ('粗体', PhosphorIconsRegular.textB, quill.Attribute.bold),
                  ('斜体', PhosphorIconsRegular.textItalic, quill.Attribute.italic),
                  ('下划线', PhosphorIconsRegular.textUnderline, quill.Attribute.underline),
                  (
                    '删除线',
                    PhosphorIconsRegular.textStrikethrough,
                    quill.Attribute.strikeThrough,
                  ),
                  ('行内代码', PhosphorIconsRegular.code, quill.Attribute.inlineCode),
                  ('左对齐', PhosphorIconsRegular.textAlignLeft, quill.Attribute.leftAlignment),
                  (
                    '居中',
                    PhosphorIconsRegular.textAlignCenter,
                    quill.Attribute.centerAlignment,
                  ),
                  ('右对齐', PhosphorIconsRegular.textAlignRight, quill.Attribute.rightAlignment),
                ])
                  if (cell == null || m.$3 != quill.Attribute.inlineCode)
                    tool(
                      m.$1,
                      Icon(m.$2, size: 20, color: noteEditorInk),
                      () => onInline(m.$3),
                      selected: cell != null
                          ? cell![m.$3.key] == (m.$3.value ?? 'left')
                          : attributes[m.$3.key]?.value == m.$3.value,
                    ),
              ]),
            ],
          ],
          if (!sideText)
            for (final highlight in [false, if (!title) true])
              row([
                SizedBox(
                  width: 46,
                  child: Text(
                    highlight
                        ? '高亮'
                        : title
                        ? '标题'
                        : '文字',
                    style: const TextStyle(fontSize: 13, color: noteEditorMuted),
                  ),
                ),
                tool(
                  '清除颜色',
                  const Icon(PhosphorIconsRegular.prohibit, size: 19),
                  () => onColor(null, highlight),
                ),
                for (final (index, key) in [
                  highlight ? 'yellow' : 'ink',
                  'green',
                  'blue',
                  'violet',
                  'red',
                ].indexed)
                  tool(
                    (highlight
                            ? '高亮'
                            : title
                            ? '标题'
                            : '文字') +
                        (highlight
                            ? const ['黄', '绿', '蓝', '紫', '红']
                            : const ['黑', '绿', '蓝', '紫', '红'])[index],
                    DecoratedBox(
                      decoration: BoxDecoration(
                        color: Color((highlight ? noteHighlights : notePalette)[key]!),
                        shape: BoxShape.circle,
                        border: Border.all(color: Colors.black12),
                      ),
                      child: const SizedBox.square(dimension: 22),
                    ),
                    () => onColor(
                      Color((highlight ? noteHighlights : notePalette)[key]!),
                      highlight,
                    ),
                  ),
                if (cell == null && !title && !highlight)
                  tool(
                    '减少缩进',
                    const Icon(PhosphorIconsRegular.textOutdent, size: 20),
                    () => onIndent(false),
                  ),
                if (cell == null && !title && highlight)
                  tool(
                    '增加缩进',
                    const Icon(PhosphorIconsRegular.textIndent, size: 20),
                    () => onIndent(true),
                  ),
              ]),
        ],
      ),
    );
  }
}

class _ChecklistIcon extends CustomPainter {
  const _ChecklistIcon();
  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = noteEditorInk
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 1.7;
    canvas.drawCircle(const Offset(5.3, 5.8), 4.65, p);
    p
      ..color = Colors.white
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
      ..color = noteEditorInk
      ..strokeWidth = 1.7;
    canvas.drawCircle(const Offset(5.3, 18.1), 3.95, p);
    for (final y in [5.8, 18.1]) {
      canvas.drawLine(Offset(14, y), Offset(24, y), p);
    }
  }

  @override
  bool shouldRepaint(_ChecklistIcon old) => false;
}
