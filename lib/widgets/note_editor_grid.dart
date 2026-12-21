import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_quill/flutter_quill.dart' as quill;
import 'package:flutter_quill/quill_delta.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';

import '../features/study_notes/note_layout.dart' show formatNoteCell, noteColor;
import '../models/note_editor_document.dart';
import 'package:pi_resources/note_templates.dart';
import 'note_editor_host.dart';
import 'note_editor_selection.dart';

const _handleTarget = 44.0;
const _minimumColumnWidth = 76.0;
const _cellPadding = EdgeInsets.symmetric(horizontal: 12, vertical: 8);

/// Table block of the note editor: tap a cell to select it, then tap it again
/// to edit; the row and column handles open their menus. Data is written through
/// [NoteEditorTable], so old and new tables both reopen.
class NoteEditorGridEmbedBuilder extends quill.EmbedBuilder {
  const NoteEditorGridEmbedBuilder({required this.host});

  static const type = 'pi_note_table';

  final NoteEditorBlockHost host;

  @override
  String get key => type;

  @override
  Widget build(BuildContext context, quill.EmbedContext embedContext) {
    try {
      final raw = embedContext.node.value.data;
      final table = NoteEditorTable.decode(
        raw is String ? jsonDecode(raw) : raw,
      );
      if (embedContext.inline) {
        return Text('表格', style: embedContext.textStyle);
      }
      return _NoteGrid(embedContext: embedContext, table: table, host: host);
    } catch (_) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 8),
        child: Text('表格内容无法显示'),
      );
    }
  }
}

enum _GridAxis { row, column }

enum _GridAction {
  insertBefore,
  insertAfter,
  moveBefore,
  moveAfter,
  fit,
  delete,
}

class _NoteGrid extends StatefulWidget {
  const _NoteGrid({
    required this.embedContext,
    required this.table,
    required this.host,
  });

  final quill.EmbedContext embedContext;
  final NoteEditorTable table;
  final NoteEditorBlockHost host;

  @override
  State<_NoteGrid> createState() => _NoteGridState();
}

class _NoteGridState extends State<_NoteGrid> with WidgetsBindingObserver implements NoteGridEditing {
  late NoteCellFormats _formats=widget.table.formats;

  @override
  Map<String,dynamic>? get cellAttributes{
    final cell=_activeCell;
    if(_readOnly || cell==null || _axis!=null)return null;
    return {'bold':_cues?cell.column==0:cell.row==0,'align':'left',...?_formats[cell]};
  }

  @override
  void formatCell(String key,Object value){
    if(cellAttributes==null)return;
    _commit(formats:formatNoteCell(_formats,_activeCell!,{key:value}));
  }

  @override
  void leaveTable()=>_leaveTable();
  late List<List<String>> _rows = [
    for (final row in widget.table.rows) [...row],
  ];
  late List<double> _widths = [...widget.table.columnWidths];
  late quill.Embed _node = widget.embedContext.node;
  ({int row, int column})? _activeCell;
  ({_GridAxis axis, int index})? _axis;
  bool _menuOpen = false;
  int? _resizeColumn;
  List<double>? _dragWidths;
  double _dragDistance = 0;
  FocusNode? _cellFocus;
  TextEditingController? _cellController;
  double _keyboardInset = 0;

  bool get _readOnly => widget.host.readOnly || widget.embedContext.readOnly;

  void _reportSelection() => widget.host.onGridSelection?.call(
    this,
    !_readOnly && (_activeCell != null || _axis != null),
  );

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.host.commits.add(_flushPending);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _keyboardInset = View.of(context).viewInsets.bottom;
  }

  @override
  void dispose() {
    widget.host.commits.remove(_flushPending);
    widget.host.onGridSelection?.call(this, false);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant _NoteGrid oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.host.commits != widget.host.commits) {
      oldWidget.host.commits.remove(_flushPending);
      widget.host.commits.add(_flushPending);
    }
    _node = widget.embedContext.node;
    _rows = [
      for (final row in widget.table.rows) [...row],
    ];
    _widths = [...widget.table.columnWidths];
    _formats=widget.table.formats;
    final cell = _activeCell;
    if (_readOnly ||
        (cell != null &&
            (cell.row >= _rows.length || cell.column >= _widths.length)) ||
        (_resizeColumn != null && _resizeColumn! >= _widths.length)) {
      _activeCell = null;
      _axis = null;
      _resizeColumn = null;
      _dragWidths = null;
      _cellFocus = null;
      _cellController = null;
      oldWidget.host.onGridSelection?.call(this, false);
    }
  }

  @override
  void didChangeMetrics() {
    final next = View.of(context).viewInsets.bottom;
    final cell = _activeCell;
    if (!widget.host.formattingCell && _keyboardInset > 0 &&
        next == 0 &&
        _cellFocus?.hasFocus == true &&
        cell != null &&
        cell.row < _rows.length &&
        cell.column < _widths.length &&
        _rows[cell.row][cell.column].isEmpty &&
        _axis == null) {
      _leaveTable();
    }
    _keyboardInset = next;
  }

  /// Commits the cell that is still being typed into, and the widths.
  void _flushPending() {
    _finishResize();
    final cell = _activeCell;
    final controller = _cellController;
    if (cell == null || controller == null) return;
    if (cell.row >= _rows.length || cell.column >= _widths.length) return;
    if (_rows[cell.row][cell.column] == controller.text) return;
    _setCell(cell.row, cell.column, controller.text);
  }

  void _commit({List<List<String>>? rows, List<double>? widths, NoteCellFormats? formats}) {
    final nextRows = rows ?? _rows;
    final nextWidths = widths ?? _widths;
    final controller = widget.embedContext.controller;
    if (_readOnly || _node.parent == null) return;
    final offset = _node.documentOffset;
    if (!identical(controller.queryNode(offset), _node)) return;
    final insert = NoteEditorTable(nextRows,nextWidths,
        style:widget.table.style,accent:widget.table.accent,formats:formats??_formats).toInsert()['insert'];
    final delta = Delta()
      ..retain(offset)
      ..insert(insert)
      ..delete(1);
    final wasIgnoring = controller.ignoreFocusOnTextChange;
    controller.ignoreFocusOnTextChange = true;
    try {
      controller.compose(delta, controller.selection, quill.ChangeSource.local);
    } finally {
      controller.ignoreFocusOnTextChange = wasIgnoring;
    }
    final refreshed = controller.queryNode(offset);
    setState(() {
      _rows = nextRows;
      _widths = nextWidths;
      if(formats!=null)_formats=formats;
      if (refreshed is quill.Embed) _node = refreshed;
    });
  }

  void _setCell(int row, int column, String value) {
    if (_rows[row][column] == value) return;
    final updated = [
      for (final values in _rows) [...values],
    ];
    updated[row][column] = value;
    _commit(rows: updated);
  }

  void _fitColumn(int column, double widthUnit) {
    final textScaler = MediaQuery.textScalerOf(context);
    final direction = Directionality.of(context);
    var pixels = _minimumWidth;
    for (var row = 0; row < _rows.length; row++) {
      final painter = TextPainter(
        text: TextSpan(text: _rows[row][column], style: _cellStyle(row,column)),
        textDirection: direction,
        textScaler: textScaler,
      )..layout();
      pixels = math.max(
        pixels,
        painter.maxIntrinsicWidth + _padding.horizontal,
      );
      painter.dispose();
    }
    final updated = [..._widths];
    updated[column] = math.min(4.0, pixels / widthUnit);
    setState(() {
      _resizeColumn = column;
      _axis = (axis: _GridAxis.column, index: column);
    });
    _reportSelection();
    _commit(widths: updated);
  }

  double _columnPixels(double widthUnit, double weight) =>
      math.max(_minimumWidth, widthUnit * math.min(weight, 4.0));

  void _dragResize(int column, bool left, double widthUnit, double delta) {
    _dragDistance += delta;
    final widths = [..._widths];
    final oldWidth = _columnPixels(widthUnit, widths[column]);
    var newWidth = (oldWidth + (left ? -_dragDistance : _dragDistance)).clamp(
      _minimumWidth,
      widthUnit * 4.0,
    );
    if (left && column > 0) {
      final previousWidth = _columnPixels(widthUnit, widths[column - 1]);
      final total = previousWidth + oldWidth;
      newWidth = newWidth.clamp(
        math.max(_minimumWidth, total - widthUnit * 4.0),
        total - _minimumWidth,
      );
      widths[column - 1] = (total - newWidth) / widthUnit;
    }
    widths[column] = newWidth / widthUnit;
    setState(() => _dragWidths = widths);
  }

  void _finishResize() {
    final widths = _dragWidths;
    if (widths == null) return;
    setState(() => _dragWidths = null);
    _commit(widths: widths);
  }

  void _leaveTable() {
    if (_menuOpen || (_activeCell == null && _axis == null)) return;
    _flushPending();
    _cellFocus?.unfocus();
    setState(() {
      _activeCell = null;
      _axis = null;
      _resizeColumn = null;
      _cellFocus = null;
      _cellController = null;
    });
    _reportSelection();
  }

  void _leaveInput() {
    _cellFocus?.unfocus();
    widget.host.onLeaveInput?.call();
  }

  void _selectCell(int row, int column) {
    _flushPending();
    _leaveInput();
    setState(() {
      _activeCell = (row: row, column: column);
      _axis = null;
      _resizeColumn = null;
      _cellFocus = null;
      _cellController = null;
    });
    _reportSelection();
  }

  Future<void> _openAxisMenu(
    BuildContext anchor,
    _GridAxis axis,
    int index,
    double widthUnit,
  ) async {
    if (_menuOpen) return;
    final isRow = axis == _GridAxis.row;
    final size = isRow ? _rows.length : _widths.length;
    _flushPending();
    _leaveInput();
    setState(() {
      _menuOpen = true;
      _resizeColumn = null;
      _axis = (axis: axis, index: index);
    });
    _reportSelection();
    final action = await showNoteEditorPopover<_GridAction>(
      context: context,
      anchor: anchor,
      alignEnd: !isRow,
      builder: (menuContext) => NoteEditorMenuPanel(
        width: 264,
        children: [
          NoteEditorMenuItem(
            label: isRow ? '在上方插入 1 行' : '在左侧插入 1 列',
            icon: PhosphorIconsRegular.plus,
            onTap: () =>
                closeNoteEditorPopover(menuContext, _GridAction.insertBefore),
          ),
          NoteEditorMenuItem(
            label: isRow ? '在下方插入 1 行' : '在右侧插入 1 列',
            icon: PhosphorIconsRegular.plus,
            onTap: () =>
                closeNoteEditorPopover(menuContext, _GridAction.insertAfter),
          ),
          NoteEditorMenuItem(
            label: isRow ? '向上移动 1 行' : '向左移动 1 列',
            icon: isRow
                ? PhosphorIconsRegular.arrowUp
                : PhosphorIconsRegular.arrowLeft,
            enabled: index > 0,
            onTap: () =>
                closeNoteEditorPopover(menuContext, _GridAction.moveBefore),
          ),
          NoteEditorMenuItem(
            label: isRow ? '向下移动 1 行' : '向右移动 1 列',
            icon: isRow
                ? PhosphorIconsRegular.arrowDown
                : PhosphorIconsRegular.arrowRight,
            enabled: index < size - 1,
            onTap: () =>
                closeNoteEditorPopover(menuContext, _GridAction.moveAfter),
          ),
          if (!isRow) ...[
            const NoteEditorMenuDivider(),
            NoteEditorMenuItem(
              label: '按内容调整列宽',
              icon: PhosphorIconsRegular.arrowsHorizontal,
              onTap: () => closeNoteEditorPopover(menuContext, _GridAction.fit),
            ),
          ],
          const NoteEditorMenuDivider(),
          NoteEditorMenuItem(
            label: isRow ? '删除 1 行' : '删除 1 列',
            icon: PhosphorIconsRegular.trash,
            danger: true,
            enabled: size > 1,
            onTap: () =>
                closeNoteEditorPopover(menuContext, _GridAction.delete),
          ),
        ],
      ),
    );
    if (!mounted) return;
    final stillSelected = _axis == (axis: axis, index: index);
    setState(() {
      _menuOpen = false;
      _axis = null;
    });
    _reportSelection();
    if (!stillSelected || action == null) return;
    if (action == _GridAction.fit) {
      _fitColumn(index, widthUnit);
    } else {
      _applyAxisAction(axis, index, action);
    }
  }

  void _applyAxisAction(_GridAxis axis, int index, _GridAction action) {
    final isRow = axis == _GridAxis.row;
    final rows = [
      for (final values in _rows) [...values],
    ];
    final widths = [..._widths];
    final order=List<int?>.generate(isRow?rows.length:widths.length,(i)=>i);
    if (action == _GridAction.delete) {
      order.removeAt(index);
      if (isRow) {
        if (rows.length <= 1) return;
        rows.removeAt(index);
      } else {
        if (widths.length <= 1) return;
        widths.removeAt(index);
        for (final row in rows) {
          row.removeAt(index);
        }
      }
    } else if (action == _GridAction.insertBefore ||
        action == _GridAction.insertAfter) {
      final target = action == _GridAction.insertAfter ? index + 1 : index;
      order.insert(target,null);
      if (isRow) {
        rows.insert(target, List.filled(widths.length, ''));
      } else {
        widths.insert(target, 1);
        for (final row in rows) {
          row.insert(target, '');
        }
      }
    } else {
      final after = action == _GridAction.moveAfter;
      final target = after ? index + 1 : index - 1;
      if (target < 0 || target>=order.length) return;
      order.insert(target,order.removeAt(index));
      if (isRow) {
        if (target >= rows.length) return;
        final moved = rows.removeAt(index);
        rows.insert(target, moved);
      } else {
        if (target >= widths.length) return;
        final movedWidth = widths.removeAt(index);
        widths.insert(target, movedWidth);
        for (final row in rows) {
          final moved = row.removeAt(index);
          row.insert(target, moved);
        }
      }
    }
    setState(() {
      _activeCell = null;
      _cellFocus = null;
      _cellController = null;
    });
    _reportSelection();
    final remap = {for (final (to, from) in order.indexed) ?from: to};
    final formats=<NoteCellKey,Map<String,dynamic>>{};
    for(final entry in _formats.entries){
      final key=entry.key;
      final dest=remap[isRow?key.row:key.column];
      if(dest==null)continue;
      formats[(row:isRow?dest:key.row,column:isRow?key.column:dest)]=entry.value;
    }
    _commit(rows: rows, widths: widths,formats:formats);
  }

  Widget _handle(_GridAxis axis, int index, double widthUnit) {
    final label = axis == _GridAxis.row
        ? '第 ${index + 1} 行操作'
        : '第 ${index + 1} 列操作';
    final isRow = axis == _GridAxis.row;
    return SizedBox(
      width: isRow ? noteEditorGutter(context) : _handleTarget,
      height: isRow ? _handleTarget : noteEditorGutter(context),
      child: _GridMenuHandle(
        label: label,
        menuOpen: _menuOpen && _axis == (axis: axis, index: index),
        onTap: (anchor) => _openAxisMenu(anchor, axis, index, widthUnit),
      ),
    );
  }

  Widget _resizeHandle(int column, bool left, double widthUnit) {
    final label = '从${left ? '左' : '右'}侧调整第 ${column + 1} 列宽';
    void adjust(double direction) {
      _leaveInput();
      _dragDistance = 0;
      _dragResize(column, left, widthUnit, direction * (left ? -16 : 16));
      _finishResize();
    }

    return MouseRegion(
      cursor: SystemMouseCursors.resizeLeftRight,
      child: Semantics(
        label: label,
        onIncrease: () => adjust(1),
        onDecrease: () => adjust(-1),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onHorizontalDragStart: (_) {
            _leaveInput();
            _dragDistance = 0;
          },
          onHorizontalDragUpdate: (event) =>
              _dragResize(column, left, widthUnit, event.delta.dx),
          onHorizontalDragEnd: (_) => _finishResize(),
          onHorizontalDragCancel: () => setState(() => _dragWidths = null),
          child: const _GridHandleFace(
            icon: PhosphorIconsRegular.arrowsHorizontal,
          ),
        ),
      ),
    );
  }

  bool get _cues=>widget.table.style=='cues';
  bool get _study=>_cues || widget.table.style=='study';
  EdgeInsets get _padding=>_study ? EdgeInsets.symmetric(horizontal:compactNoteEditor(context)?6:10,vertical:6):_cellPadding;
  double get _minimumWidth=>_study && !_cues ? 60:_minimumColumnWidth;
  Color get _accent => _cues ? const Color(0xff254b69)
    :Color(notePalette[widget.table.accent]??0xff233942);
  Color? _cellColor(Object? value){
    if(value==null)return null;
    try{return Color(noteColor(value));}on FormatException{return null;}
  }

  TextStyle _cellStyle(int row,[int column=0]) {
    final format=_formats[(row:row,column:column)];
    final heading=_cues?column==0:row==0;
    final strong=format?['bold']??heading;
    return TextStyle(
      color: _cellColor(format?['color'])??(_study && heading?_accent:noteEditorInk),
      fontStyle:format?['italic']==true?FontStyle.italic:FontStyle.normal,
      decoration:TextDecoration.combine([
        if(format?['underline']==true)TextDecoration.underline,
        if(format?['strike']==true)TextDecoration.lineThrough,
      ]),
      fontSize:_study?(compactNoteEditor(context)?(_widths.length>2?14.5:16):18):15,
      fontFamily:_study?'LXGWWenKai':null,
      height:_study?1.47:1.4,
      fontWeight: strong==true ? FontWeight.w600 : FontWeight.w400,
    );
  }

  Widget _cell(int row, int column) {
    final text = _rows[row][column];
    final rowSelected = _axis == (axis: _GridAxis.row, index: row);
    final columnSelected = _axis == (axis: _GridAxis.column, index: column);
    final cellSelected =
        _axis == null &&
        _activeCell == (row: row, column: column) &&
        !_readOnly;
    final normal = BorderSide(color: _study? _accent.withValues(alpha:.23):noteEditorFrameBorder);
    const selected = BorderSide(color: noteEditorSelection, width: 2);
    final first = column == 0;
    final last = column == _widths.length - 1;
    final style = _cellStyle(row,column);
    final format=_formats[(row:row,column:column)];
    final align=switch(format?['align']){
      'center'=>TextAlign.center,'right'=>TextAlign.right,_=>TextAlign.start,
    };
    return Container(
      constraints: const BoxConstraints(minHeight: 40),
      decoration: BoxDecoration(
        border: Border(
          top: cellSelected || rowSelected || (columnSelected && row == 0)
              ? selected
              : row == 0
              ? normal
              : BorderSide.none,
          bottom:
              cellSelected ||
                  rowSelected ||
                  (columnSelected && row == _rows.length - 1)
              ? selected
              : normal,
          left: cellSelected || columnSelected || (rowSelected && first)
              ? selected
              : first
              ? normal
              : BorderSide.none,
          right: cellSelected || columnSelected || (rowSelected && last)
              ? selected
              : normal,
        ),
        color:_cellColor(format?['background'])??(_study
            ? (_cues?first:row==0) ? _accent.withValues(alpha:.082) : Colors.transparent
            : row == 0 ? const Color(0xFFEDEDF0) : Colors.white),
      ),
      child: _readOnly
          ? Padding(
              padding: _padding,
              child: Text(text, style: style,textAlign:align),
            )
          : _NoteGridCell(
              value: text,
              padding:_padding,
              label: '第 ${row + 1} 行第 ${column + 1} 列',
              groupId: this,
              style: style,
              selected: cellSelected,
              textAlign:align,
              onSelect: () => _selectCell(row, column),
              onChanged: (value) => _setCell(row, column, value),
              onActivate: (focus, controller) {
                final selected = (row: row, column: column);
                if (_activeCell != selected) _flushPending();
                _cellFocus = focus;
                _cellController = controller;
                if (_activeCell != selected || _axis != null) {
                  setState(() {
                    _activeCell = selected;
                    _axis = null;
                    _resizeColumn = null;
                  });
                  _reportSelection();
                }
              },
            ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cell = _readOnly ? null : _activeCell;
    final axis = _readOnly ? null : _axis;
    final columns = _widths.length;
    final columnHandle = switch (axis?.axis) {
      _GridAxis.column => axis?.index,
      _GridAxis.row => null,
      null => cell?.column,
    };
    final rowHandle = switch (axis?.axis) {
      _GridAxis.row => axis?.index,
      _GridAxis.column => null,
      null => cell?.row,
    };
    final resizeColumn = _readOnly ? null : _resizeColumn;
    final gutter = noteEditorGutter(context);
    final table = Semantics(
      container: true,
      label: '表格',
      explicitChildNodes: true,
      child: TextFieldTapRegion(
        groupId: this,
        onTapOutside: (_) => _leaveTable(),
        child: Padding(
          padding: EdgeInsets.only(bottom: noteBlockBottom(context)),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final available = constraints.hasBoundedWidth
                  ? constraints.maxWidth - gutter * 2
                  : 0.0;
              final widthUnit = math.max(
                _minimumWidth,
                available / columns,
              );
              final sizes = [
                for (final width in _dragWidths ?? _widths)
                  _columnPixels(widthUnit, width),
              ];
              // A minimum width for a short column must not push the last
              // words off-screen when the whole table can still fit.
              if (_study && _dragWidths==null &&
                  (_widths.reduce((a,b)=>a+b)-columns).abs()<.0001 &&
                  available>=_minimumWidth*columns) {
                final excess=sizes.reduce((a,b)=>a+b)-available;
                if(excess>0){
                  final slack=available+excess-_minimumWidth*columns;
                  for(var i=0;i<sizes.length;i++){
                    sizes[i]-=excess*(sizes[i]-_minimumWidth)/slack;
                  }
                }
              }
              final starts = <double>[gutter];
              for (final width in sizes) {
                starts.add(starts.last + width);
              }
              return SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: SizedBox(
                  width: starts.last + gutter,
                  child: Stack(
                    children: [
                      Padding(
                        padding: EdgeInsets.only(top: gutter),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            for (var row = 0; row < _rows.length; row++)
                              Stack(
                                children: [
                                  Padding(
                                    padding: EdgeInsets.symmetric(
                                      horizontal: gutter,
                                    ),
                                    child: IntrinsicHeight(
                                      child: Row(
                                        textDirection: TextDirection.ltr,
                                        crossAxisAlignment:
                                            CrossAxisAlignment.stretch,
                                        children: [
                                          for (
                                            var column = 0;
                                            column < columns;
                                            column++
                                          )
                                            SizedBox(
                                              key:widget.host.measure?.call('cell/${widget.embedContext.node.documentOffset}/$row/$column'),
                                              width: sizes[column],
                                              child: _cell(row, column),
                                            ),
                                        ],
                                      ),
                                    ),
                                  ),
                                  if (row == rowHandle)
                                    Positioned(
                                      left: 0,
                                      top: 0,
                                      bottom: 0,
                                      child: Center(
                                        child: _handle(
                                          _GridAxis.row,
                                          row,
                                          widthUnit,
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                          ],
                        ),
                      ),
                      if (columnHandle != null)
                        Positioned(
                          top: 0,
                          left:
                              starts[columnHandle] +
                              sizes[columnHandle] / 2 -
                              _handleTarget / 2,
                          child: _handle(
                            _GridAxis.column,
                            columnHandle,
                            widthUnit,
                          ),
                        ),
                      if (resizeColumn != null)
                        for (final left in [true, false])
                          Positioned(
                            left:
                                starts[resizeColumn + (left ? 0 : 1)] -
                                _handleTarget / 2,
                            top: gutter,
                            bottom: 0,
                            child: Center(
                              child: _resizeHandle(
                                resizeColumn,
                                left,
                                widthUnit,
                              ),
                            ),
                          ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
    if (_readOnly) return table;
    // The grid and its gutters own taps so Quill doesn't treat a table
    // interaction like a tap to place a body caret and start the IME.
    return NoteEditorEmbeddedTapRegion(
      isolateFocus: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        onTap: () {
          _leaveTable();
          _leaveInput();
        },
        child: table,
      ),
    );
  }
}

class _GridMenuHandle extends StatefulWidget {
  const _GridMenuHandle({
    required this.label,
    required this.menuOpen,
    required this.onTap,
  });

  final String label;
  final bool menuOpen;
  final ValueChanged<BuildContext> onTap;

  @override
  State<_GridMenuHandle> createState() => _GridMenuHandleState();
}

class _GridMenuHandleState extends State<_GridMenuHandle> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: widget.label,
    child: Material(
      type: MaterialType.transparency,
      child: InkWell(
        splashFactory: NoSplash.splashFactory,
        highlightColor: Colors.transparent,
        onHighlightChanged: (value) {
          if (mounted) setState(() => _pressed = value);
        },
        onTap: () => widget.onTap(context),
        child: _GridHandleFace(
          icon: PhosphorIconsRegular.plus,
          shadow: widget.menuOpen || _pressed,
        ),
      ),
    ),
  );
}

class _GridHandleFace extends StatelessWidget {
  const _GridHandleFace({required this.icon, this.shadow = false});

  final IconData icon;
  final bool shadow;

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: _handleTarget,
    child: Center(
      child: Container(
        width: 22,
        height: 22,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: noteEditorBlockFill,
          borderRadius: BorderRadius.circular(5),
          border: Border.all(color: noteEditorDivider),
          boxShadow: shadow
              ? const [
                  BoxShadow(
                    color: Color(0x26000000),
                    blurRadius: 6,
                    offset: Offset(0, 2),
                  ),
                ]
              : null,
        ),
        child: Icon(icon, size: 13, color: noteEditorMuted),
      ),
    ),
  );
}

class _NoteGridCell extends StatefulWidget {
  const _NoteGridCell({
    required this.value,
    required this.padding,
    required this.label,
    required this.groupId,
    required this.style,
    required this.textAlign,
    required this.selected,
    required this.onSelect,
    required this.onChanged,
    required this.onActivate,
  });

  final String value;
  final EdgeInsets padding;
  final String label;
  final Object groupId;
  final TextStyle style;
  final TextAlign textAlign;
  final bool selected;
  final VoidCallback onSelect;
  final ValueChanged<String> onChanged;
  final void Function(FocusNode, TextEditingController) onActivate;

  @override
  State<_NoteGridCell> createState() => _NoteGridCellState();
}

class _NoteGridCellState extends State<_NoteGridCell> {
  late final _selectionHandles = NoteEditorSelectionHandles(
    groupId: widget.groupId,
  );
  late final TextEditingController _controller = TextEditingController(
    text: widget.value,
  );
  final _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    _focus.addListener(_focusChanged);
  }

  @override
  void didUpdateWidget(covariant _NoteGridCell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_controller.text != widget.value) {
      _controller.value = TextEditingValue(
        text: widget.value,
        selection: TextSelection.collapsed(offset: widget.value.length),
      );
    }
  }

  void _focusChanged() {
    if (_focus.hasFocus) widget.onActivate(_focus, _controller);
  }

  @override
  void dispose() {
    _focus.removeListener(_focusChanged);
    _focus.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Semantics(
    label: widget.label,
    child: Stack(
      fit: StackFit.passthrough,
      children: [
        TextField(
          controller: _controller,
          focusNode: _focus,
          groupId: widget.groupId,
          onTapOutside: (_) => _focus.unfocus(),
          minLines: 1,
          maxLines: null,
          style: widget.style,
          textAlign:widget.textAlign,
          onChanged: widget.onChanged,
          onTap: () => widget.onActivate(_focus, _controller),
          selectionControls: _selectionHandles,
          contextMenuBuilder: noteEditorFieldMenu,
          decoration: InputDecoration(
            isDense: true,
            contentPadding: widget.padding,
            border: InputBorder.none,
          ),
        ),
        if (!widget.selected)
          // Leave the field mounted for keyboard traversal and screen-reader
          // editing. Only the first pointer tap is used for cell selection.
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              excludeFromSemantics: true,
              onTap: widget.onSelect,
              onLongPress: widget.onSelect,
            ),
          ),
      ],
    ),
  );
}
