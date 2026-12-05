import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_quill/flutter_quill.dart' as quill;
import 'package:flutter_quill/quill_delta.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';

import 'note_editor_controls.dart';
import 'message_selection_action_card.dart';

const _axisHandleTarget = 48.0;
const _axisHandleGap = 6.0;

/// Inserts a table after the current paragraph, preserving any selected text.
void insertNoteEditorTable(quill.QuillController controller) {
  insertNoteEditorBlock(
    controller,
    NoteEditorTableEmbedBuilder.embed(
      List.generate(3, (_) => List.filled(3, '')),
    ),
  );
}

void insertNoteEditorBlock(
  quill.QuillController controller,
  quill.BlockEmbed block,
) {
  if (controller.readOnly) return;

  final document = controller.document;
  final offset = controller.selection.extentOffset.clamp(
    0,
    document.length - 1,
  );
  final paragraph = document.querySegmentLeafNode(offset).line!;
  final paragraphEnd = paragraph.documentOffset + paragraph.length - 1;
  final append = paragraphEnd == document.length - 1;
  final emptyParagraph = paragraph.length == 1;
  final insertion = append || emptyParagraph ? paragraphEnd : paragraphEnd + 1;
  final delta = Delta()..retain(insertion);
  if (append && !emptyParagraph) {
    delta.insert('\n', paragraph.style.toJson());
  }
  delta
    ..insert(block.toJson())
    ..insert('\n');

  final wasIgnoringFocus = controller.ignoreFocusOnTextChange;
  controller.ignoreFocusOnTextChange = true;
  try {
    controller.compose(delta, controller.selection, quill.ChangeSource.local);
    controller.updateSelection(
      TextSelection.collapsed(
        offset: math.min(
          insertion + (append && !emptyParagraph ? 3 : 2),
          document.length - 1,
        ),
      ),
      quill.ChangeSource.local,
    );
  } finally {
    controller.ignoreFocusOnTextChange = wasIgnoringFocus;
  }
}

class NoteEditorTableEmbedBuilder extends quill.EmbedBuilder {
  const NoteEditorTableEmbedBuilder({
    required this.surface,
    required this.ink,
    required this.divider,
    this.onEnterEditing,
    this.showHandles = true,
  });

  final Color surface;
  final Color ink;
  final Color divider;
  final VoidCallback? onEnterEditing;
  final bool showHandles;

  static const type = 'pi_note_table';

  static EdgeInsets gridInsets(double width) => const EdgeInsets.only(
    left: _axisHandleTarget,
    top: _axisHandleTarget,
    bottom: 8,
  );

  static quill.BlockEmbed embed(List<List<String>> rows) =>
      quill.BlockEmbed(type, jsonEncode(rows));

  @override
  String get key => type;

  @override
  Widget build(BuildContext context, quill.EmbedContext embedContext) {
    try {
      final data = embedContext.node.value.data;
      final rows = (jsonDecode(data as String) as List)
          .map((row) => List<String>.from(row as List))
          .toList();
      if (rows.isEmpty ||
          rows.first.isEmpty ||
          rows.any((row) => row.length != rows.first.length)) {
        throw const FormatException('Expected rectangular rows');
      }
      if (embedContext.inline) {
        return Text('表格', style: embedContext.textStyle);
      }
      return _NoteEditorTable(
        embedContext: embedContext,
        rows: rows,
        surface: surface,
        ink: ink,
        divider: divider,
        onEnterEditing: onEnterEditing,
        showHandles: showHandles,
      );
    } on FormatException {
      return Text('表格内容无法显示', style: TextStyle(color: ink));
    } on TypeError {
      return Text('表格内容无法显示', style: TextStyle(color: ink));
    }
  }
}

enum _TableAxis { row, column }

class _NoteEditorTable extends StatefulWidget {
  const _NoteEditorTable({
    required this.embedContext,
    required this.rows,
    required this.surface,
    required this.ink,
    required this.divider,
    required this.onEnterEditing,
    required this.showHandles,
  });

  final quill.EmbedContext embedContext;
  final List<List<String>> rows;
  final Color surface;
  final Color ink;
  final Color divider;
  final VoidCallback? onEnterEditing;
  final bool showHandles;

  @override
  State<_NoteEditorTable> createState() => _NoteEditorTableState();
}

class _NoteEditorTableState extends State<_NoteEditorTable>
    with WidgetsBindingObserver {
  late List<List<String>> _rows = widget.rows;
  late quill.Embed _node = widget.embedContext.node;
  ({int row, int column})? _activeCell;
  ({_TableAxis axis, int index})? _activeMenu;
  final _rowHandleAnchor = GlobalKey();
  final _columnHandleAnchor = GlobalKey();
  FocusNode? _cellFocus;
  var _keyboardInset = 0.0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _keyboardInset = _currentKeyboardInset;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant _NoteEditorTable oldWidget) {
    super.didUpdateWidget(oldWidget);
    _node = widget.embedContext.node;
    _rows = widget.rows;
    final cell = _activeCell;
    if (widget.embedContext.readOnly ||
        (oldWidget.showHandles && !widget.showHandles) ||
        (cell != null &&
            (cell.row >= _rows.length || cell.column >= _rows.first.length))) {
      _activeCell = null;
      _activeMenu = null;
      _cellFocus = null;
    }
  }

  double get _currentKeyboardInset {
    final view = View.of(context);
    return view.viewInsets.bottom;
  }

  @override
  void didChangeMetrics() {
    final nextInset = _currentKeyboardInset;
    final cell = _activeCell;
    if (_keyboardInset > 0 &&
        nextInset == 0 &&
        cell != null &&
        _rows[cell.row][cell.column].isEmpty) {
      _cellFocus?.unfocus();
    }
    _keyboardInset = nextInset;
  }

  void _commit(List<List<String>> rows) {
    final controller = widget.embedContext.controller;
    final offset = _node.documentOffset;
    if (widget.embedContext.readOnly ||
        _node.parent == null ||
        !identical(controller.queryNode(offset), _node)) {
      return;
    }
    final delta = Delta()
      ..retain(offset)
      ..insert(NoteEditorTableEmbedBuilder.embed(rows).toJson())
      ..delete(1);
    final wasIgnoringFocus = controller.ignoreFocusOnTextChange;
    controller.ignoreFocusOnTextChange = true;
    try {
      controller.compose(delta, controller.selection, quill.ChangeSource.local);
    } finally {
      controller.ignoreFocusOnTextChange = wasIgnoringFocus;
    }
    _node = controller.queryNode(offset) as quill.Embed;
    setState(() => _rows = rows);
  }

  void _changeCell(int row, int column, String value) {
    if (_rows[row][column] == value) return;
    final updated = [
      for (final values in _rows) [...values],
    ];
    updated[row][column] = value;
    _commit(updated);
  }

  void _leaveTable() {
    if (_activeCell == null || _activeMenu != null) return;
    _cellFocus?.unfocus();
    setState(() => _activeCell = null);
  }

  Future<void> _openMenu(
    BuildContext anchor,
    _TableAxis axis,
    int index,
  ) async {
    if (_activeMenu != null) return;
    final isRow = axis == _TableAxis.row;
    final axisSize = isRow ? _rows.length : _rows.first.length;
    _cellFocus?.unfocus();
    setState(() => _activeMenu = (axis: axis, index: index));

    final menuAction = await showNoteEditorTableMenu(
      anchor,
      row: isRow,
      canDelete: axisSize > 1,
    );
    if (!mounted || _activeMenu != (axis: axis, index: index)) return;
    setState(() => _activeMenu = null);
    if (menuAction == null) return;

    final currentSize = isRow ? _rows.length : _rows.first.length;
    final deleting = menuAction == NoteEditorAxisAction.delete;
    if (currentSize <= index || (deleting && currentSize == 1)) return;
    final updated = [
      for (final row in _rows) [...row],
    ];
    final insertion =
        index + (menuAction == NoteEditorAxisAction.insertAfter ? 1 : 0);
    if (isRow) {
      if (deleting) {
        updated.removeAt(index);
      } else {
        updated.insert(insertion, List.filled(updated.first.length, ''));
      }
    } else {
      for (final row in updated) {
        if (deleting) {
          row.removeAt(index);
        } else {
          row.insert(insertion, '');
        }
      }
    }
    _commit(updated);
    setState(() => _activeCell = null);
  }

  Widget _handle(_TableAxis axis, int index) {
    final isRow = axis == _TableAxis.row;
    final anchorKey = isRow ? _rowHandleAnchor : _columnHandleAnchor;
    return SizedBox.square(
      dimension: _axisHandleTarget,
      child: IconButton(
        tooltip: isRow ? '行操作' : '列操作',
        style: const ButtonStyle(
          padding: WidgetStatePropertyAll(EdgeInsets.zero),
          splashFactory: NoSplash.splashFactory,
          overlayColor: WidgetStatePropertyAll(Colors.transparent),
        ),
        onPressed: () {
          final anchor = anchorKey.currentContext;
          if (anchor != null) _openMenu(anchor, axis, index);
        },
        icon: SizedBox.square(
          dimension: _axisHandleTarget,
          child: Padding(
            padding: EdgeInsets.only(
              right: isRow ? _axisHandleGap : 0,
              bottom: isRow ? 0 : _axisHandleGap,
            ),
            child: Align(
              alignment: isRow ? Alignment.centerRight : Alignment.bottomCenter,
              child: Container(
                key: anchorKey,
                width: isRow ? 24 : 32,
                height: isRow ? 32 : 24,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: Color.alphaBlend(
                    widget.ink.withValues(alpha: 0.085),
                    widget.surface,
                  ),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(
                  isRow
                      ? PhosphorIcons.dotsThreeVerticalBold
                      : PhosphorIcons.dotsThreeBold,
                  size: 20,
                  color: widget.ink,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _cell(int row, int column) {
    final readOnly = widget.embedContext.readOnly;
    final text = _rows[row][column];
    final wide = MediaQuery.sizeOf(context).width >= 600;
    final style = TextStyle(
      color: widget.ink,
      fontSize: wide ? 18.5 : 14,
      height: 1.4,
    );
    final menu = _activeMenu;
    final cellSelected =
        !readOnly &&
        widget.showHandles &&
        menu == null &&
        _activeCell == (row: row, column: column);
    final rowSelected = menu?.axis == _TableAxis.row && menu?.index == row;
    final columnSelected =
        menu?.axis == _TableAxis.column && menu?.index == column;
    final firstColumn = column == 0;
    final lastColumn = column == _rows.first.length - 1;
    final normalEdge = BorderSide(color: widget.divider);
    final selectedEdge = BorderSide(color: widget.ink.withValues(alpha: 0.65));

    return Container(
      alignment: AlignmentDirectional.centerStart,
      constraints: BoxConstraints(minHeight: readOnly && !wide ? 36 : 48),
      foregroundDecoration: BoxDecoration(
        border: Border(
          top: cellSelected || rowSelected || (columnSelected && row == 0)
              ? selectedEdge
              : row == 0
              ? normalEdge
              : BorderSide.none,
          bottom:
              cellSelected ||
                  rowSelected ||
                  (columnSelected && row == _rows.length - 1)
              ? selectedEdge
              : normalEdge,
          left: cellSelected || columnSelected || (rowSelected && firstColumn)
              ? selectedEdge
              : firstColumn
              ? normalEdge
              : BorderSide.none,
          right: cellSelected || columnSelected || (rowSelected && lastColumn)
              ? selectedEdge
              : normalEdge,
        ),
      ),
      color: Color.alphaBlend(
        widget.ink.withValues(
          alpha: row == 0 || rowSelected || columnSelected ? 0.075 : 0,
        ),
        widget.surface,
      ),
      child: readOnly
          ? Padding(
              padding: EdgeInsets.symmetric(
                horizontal: wide ? 14 : 10,
                vertical: 7,
              ),
              child: Text(text, style: style),
            )
          : _NoteTableCellInput(
              value: text,
              label: '第 ${row + 1} 行第 ${column + 1} 列',
              groupId: this,
              style: style,
              onChanged: (value) => _changeCell(row, column, value),
              onActivate: (focus) {
                _cellFocus = focus;
                final selected = (row: row, column: column);
                if (_activeCell != selected) {
                  setState(() => _activeCell = selected);
                  widget.onEnterEditing?.call();
                }
              },
            ),
    );
  }

  int _columnFlex(int column) =>
      _rows.first.length == 2 ? (column == 0 ? 38 : 62) : 1;

  @override
  Widget build(BuildContext context) {
    final cell = widget.embedContext.readOnly || !widget.showHandles
        ? null
        : _activeCell;
    final menu = _activeMenu;
    final rowCount = _rows.length;
    final columnCount = _rows.first.length;
    final keyboardScale = MediaQuery.textScalerOf(context).scale(14) / 14;
    final insets = NoteEditorTableEmbedBuilder.gridInsets(
      MediaQuery.sizeOf(context).width,
    );
    return Semantics(
      container: true,
      label: '表格',
      explicitChildNodes: true,
      child: TextFieldTapRegion(
        groupId: this,
        onTapOutside: (_) => _leaveTable(),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final tableWidth = math.max(
              columnCount * 76 * keyboardScale + insets.horizontal,
              constraints.hasBoundedWidth ? constraints.maxWidth : 0.0,
            );
            return SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: SizedBox(
                width: tableWidth,
                child: Stack(
                  children: [
                    Padding(
                      padding: EdgeInsets.only(
                        top: insets.top,
                        bottom: insets.bottom,
                      ),
                      child: Column(
                        key: const ValueKey('note_table_grid'),
                        children: [
                          for (var row = 0; row < rowCount; row++)
                            Stack(
                              children: [
                                Padding(
                                  padding: EdgeInsets.only(left: insets.left),
                                  child: IntrinsicHeight(
                                    child: Row(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.stretch,
                                      children: [
                                        for (
                                          var column = 0;
                                          column < columnCount;
                                          column++
                                        )
                                          Expanded(
                                            flex: _columnFlex(column),
                                            child: _cell(row, column),
                                          ),
                                      ],
                                    ),
                                  ),
                                ),
                                if (row == cell?.row &&
                                    menu?.axis != _TableAxis.column)
                                  Positioned(
                                    left: 0,
                                    top: 0,
                                    bottom: 0,
                                    child: Center(
                                      child: _handle(_TableAxis.row, row),
                                    ),
                                  ),
                              ],
                            ),
                        ],
                      ),
                    ),
                    if (cell != null && menu?.axis != _TableAxis.row)
                      Positioned(
                        top: 0,
                        left: insets.left,
                        right: 0,
                        child: Row(
                          children: [
                            for (var column = 0; column < columnCount; column++)
                              Expanded(
                                flex: _columnFlex(column),
                                child: column == cell.column
                                    ? Center(
                                        child: _handle(
                                          _TableAxis.column,
                                          column,
                                        ),
                                      )
                                    : const SizedBox.shrink(),
                              ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _NoteTableCellInput extends StatefulWidget {
  const _NoteTableCellInput({
    required this.value,
    required this.label,
    required this.groupId,
    required this.style,
    required this.onChanged,
    required this.onActivate,
  });

  final String value;
  final String label;
  final Object groupId;
  final TextStyle style;
  final ValueChanged<String> onChanged;
  final ValueChanged<FocusNode> onActivate;

  @override
  State<_NoteTableCellInput> createState() => _NoteTableCellInputState();
}

class _NoteTableCellInputState extends State<_NoteTableCellInput> {
  late final _controller = TextEditingController(text: widget.value);
  final _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    _focus.addListener(_focusChanged);
  }

  @override
  void didUpdateWidget(covariant _NoteTableCellInput oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_controller.text != widget.value) {
      _controller.value = TextEditingValue(
        text: widget.value,
        selection: TextSelection.collapsed(offset: widget.value.length),
      );
    }
  }

  void _focusChanged() {
    if (_focus.hasFocus) widget.onActivate(_focus);
  }

  @override
  void dispose() {
    _focus.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: widget.label,
      child: TextField(
        controller: _controller,
        focusNode: _focus,
        groupId: widget.groupId,
        minLines: 1,
        maxLines: null,
        style: widget.style,
        onChanged: widget.onChanged,
        onTap: () => widget.onActivate(_focus),
        decoration: InputDecoration(
          isDense: true,
          contentPadding: EdgeInsets.symmetric(
            horizontal: MediaQuery.sizeOf(context).width >= 600 ? 14 : 10,
            vertical: MediaQuery.sizeOf(context).width >= 600 ? 10 : 13,
          ),
          border: InputBorder.none,
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.zero,
            borderSide: BorderSide(color: widget.style.color!),
          ),
        ),
        contextMenuBuilder: (context, editor) => messageTextFieldSelectionMenu(
          context,
          editor,
          dark: Theme.of(this.context).brightness == Brightness.dark,
        ),
      ),
    );
  }
}
