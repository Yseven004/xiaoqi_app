import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../features/study_notes/note_element.dart';
import 'package:flutter_quill/flutter_quill.dart' as quill;
import 'package:flutter_quill/quill_delta.dart' show Delta;
// Quill 11.5.1 clones text around inline embeds without the parent line.
// Its span builder runs on TextLine, which the public barrel does not export.
// ignore: implementation_imports
import 'package:flutter_quill/src/editor/widgets/text/text_line.dart' show TextLine;
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';

import '../features/study_notes/note_figure.dart';
import '../features/study_notes/note_paper.dart';
import '../features/study_notes/note_ink.dart';
import '../features/study_notes/note_print.dart';
import 'package:pi_resources/note_templates.dart';
import '../services/note_editor_block_ops.dart';
import 'note_editor_blocks.dart';
import 'note_editor_grid.dart';
import 'note_editor_host.dart';
import 'note_editor_selection.dart';

const _mediaLeadGap = 9.0;

double _noteFontSize(double size, NotePaper paper, bool wide) =>
    paper.handwriting ? size + (wide ? 3 : 1) : size;

const _bodyCaretSlop = 8.0;

/// Insets around rendered prose rather than around the whole paragraph box.
/// The same check distinguishes a text tap from canvas chrome or block gaps.
bool noteHitsBodyText(
  quill.RenderEditor render,
  quill.Document document,
  Offset globalPosition,
) {
  if (!render.attached || !render.hasSize) return false;
  final hit = render.getPositionForOffset(globalPosition);
  final position = TextPosition(
    offset: hit.offset.clamp(0, document.length - 1),
    affinity: hit.affinity,
  );
  final line = document.querySegmentLeafNode(position.offset).line;
  if (line == null || noteIsPageBlockLine(line)) {
    return false;
  }
  final caret = render.getLocalRectForCaret(position);
  if (line.length == 1) {
    // A deliberate empty line remains editable at its insertion point.
    return caret.inflate(12).contains(render.globalToLocal(globalPosition));
  }
  var glyphBounds = caret;
  final first = line.documentOffset;
  final last = first + line.length - 1;
  for (final neighbor in [position.offset - 1, position.offset + 1]) {
    if (neighbor < first || neighbor > last) continue;
    final edge = render.getLocalRectForCaret(TextPosition(offset: neighbor));
    if (_sameTextRow(caret, edge)) {
      glyphBounds = glyphBounds.expandToInclude(edge);
    }
  }
  return _bodyTapBounds(
    glyphBounds,
  ).contains(render.globalToLocal(globalPosition));
}

bool _sameTextRow(Rect caret, Rect edge) =>
    (edge.center.dy - caret.center.dy).abs() < caret.height * .55;

Rect _bodyTapBounds(Rect rect) => Rect.fromLTRB(
  rect.left - _bodyCaretSlop,
  rect.top - 2,
  rect.right + _bodyCaretSlop,
  rect.bottom + 2,
);

class NoteEditorController extends quill.QuillController {
  NoteEditorController({
    required super.document,
    required super.selection,
    this.allowReplacement,
  });

  final bool Function(int, int, Object?)? allowReplacement;
  bool selectionWithoutIme = false;
  NoteSelectionDrag? _longPressDrag;

  void _extendLongPress(
    quill.QuillRawEditorState editor,
    LongPressMoveUpdateDetails details,
  ) {
    final render = editor.renderEditor;
    if (_longPressDrag == null) {
      final from = details.globalPosition - details.offsetFromOrigin;
      final anchor = render.globalToLocal(from);
      _longPressDrag = NoteSelectionDrag(editor, from, (target) {
        render.selectWordsInRange(
          render.localToGlobal(anchor),
          target,
          SelectionChangedCause.longPress,
        );
      });
    }
    _longPressDrag!.update(details.globalPosition);
  }

  void _stopLongPress() {
    _longPressDrag?.stop();
    _longPressDrag = null;
  }

  @override
  void dispose() {
    _stopLongPress();
    super.dispose();
  }

  // These choices belong to this editor, not to the character at the caret.
  // Style.put retains an explicit null, so clearing wins over adjacent ink.
  quill.Style _typingColors = const quill.Style();

  void chooseColor(quill.Attribute<String?> attribute) {
    _typingColors = _typingColors.put(attribute);
    if (selection.isCollapsed) {
      notifyListeners();
    } else {
      formatSelection(attribute);
    }
  }

  @override
  quill.Style getSelectionStyle() {
    final style = super.getSelectionStyle();
    return selection.isCollapsed ? style.mergeAll(_typingColors) : style;
  }

  bool removeQuoteAtStart() {
    if (readOnly || !selection.isCollapsed || !selection.isValid) return false;
    final offset = selection.extentOffset;
    final line = document.querySegmentLeafNode(offset).line;
    if (line == null || line.documentOffset != offset ||
        !line.style.attributes.containsKey(quill.Attribute.blockQuote.key)) {
      return false;
    }
    formatNoteParagraphs(this, 'plain');
    return true;
  }

  @override
  void replaceText(
    int index,
    int len,
    Object? data,
    TextSelection? textSelection, {
    bool ignoreFocus = false,
    bool shouldNotifyListeners = true,
  }) {
    // Software keyboards can send the newline deletion without a key event.
    if (data == '' && len == 1 && selection.extentOffset == index + 1 &&
        removeQuoteAtStart()) {
      return;
    }
    // An insertion at a media edge can be redirected to another paragraph.
    // Apply colour only in the replacement that actually inserts the text.
    if (allowReplacement?.call(index, len, data) == false) return;
    final typing =
        _typingColors.isNotEmpty &&
        data is String &&
        data.isNotEmpty &&
        data != '\n';
    super.replaceText(
      index,
      len,
      data,
      textSelection,
      ignoreFocus: ignoreFocus,
      shouldNotifyListeners: !typing && shouldNotifyListeners,
    );
    if (!typing) return;

    _applyTypingColors(index, data);
    if (shouldNotifyListeners) {
      ignoreFocusOnTextChange = ignoreFocus;
      notifyListeners();
      ignoreFocusOnTextChange = false;
    }
  }

  // Quill's one-shot toggledStyle skips some IME replacements. Apply only
  // the chosen attributes to inserted characters, never to line endings.
  void _applyTypingColors(int index, String text) {
    final inherited = document.collectStyle(index, text.length).attributes;
    final colors = _typingColors.toJson()!;
    // collectStyle reports common attributes only. In a mixed range a
    // missing key does not guarantee that every character is uncoloured.
    if (colors.entries.every(
      (color) => inherited[color.key]?.value == color.value &&
          (color.value != null || text.length == 1),
    )) {
      return;
    }
    final change = Delta();
    var cursor = 0;
    for (final run in RegExp(r'[^\n]+').allMatches(text)) {
      change
        ..retain(index + run.start - cursor)
        ..retain(run.end - run.start, colors);
      cursor = index + run.end;
    }
    if (change.isNotEmpty) document.compose(change, quill.ChangeSource.local);
  }

  @override
  void updateSelection(TextSelection textSelection, quill.ChangeSource source) {
    // Quill 11.5 clears pending inline attributes even when the keyboard just
    // echoes the same caret. Preserve them across that echo, not a real move.
    final pending = toggledStyle;
    final sameCaret = source == quill.ChangeSource.local &&
        selection.isCollapsed &&
        textSelection.isCollapsed &&
        selection.extentOffset == textSelection.extentOffset;
    super.updateSelection(textSelection, source);
    if (sameCaret && pending.isNotEmpty) toggledStyle = pending;
  }

  // Quill clears its one-shot flag on the first request, but a selection
  // change and a subsequent handle drag can each request the keyboard again.
  @override
  bool get skipRequestKeyboard =>
      selectionWithoutIme || super.skipRequestKeyboard;
}

class NoteEditorCanvas extends StatelessWidget {
  const NoteEditorCanvas({
    super.key,
    this.editorKey,
    this.paper = const NotePaper(),
    this.anchors,
    this.pageOverlay,
    this.printRoot,
    this.minimumPaperHeight=0,
    this.drawing=false,
    required this.controller,
    required this.focusNode,
    required this.pageScrollController,
    required this.host,
    required this.titleController,
    required this.titleFocusNode,
    this.titleHistory,
    this.readOnly = false,
    this.richReadOnly = false,
    this.readOnlyText = '',
    this.onLaunchUrl,
    this.contextMenuBuilder,
    this.onContentTap,
    this.onBodyTap,
    this.onBlank,
    this.onTrailingBlankDown,
    this.onTrailingBlank,
    this.onLeadingBody,
  });

  final GlobalKey<quill.QuillEditorState>? editorKey;
  final NotePaper paper;
  final NoteFigureAnchors? anchors;
  final Widget? pageOverlay;
  final GlobalKey? printRoot;
  final double minimumPaperHeight;
  final bool drawing;
  final quill.QuillController controller;
  final FocusNode focusNode;
  final ScrollController pageScrollController;
  final NoteEditorBlockHost host;
  final TextEditingController titleController;
  final FocusNode titleFocusNode;
  final UndoHistoryController? titleHistory;
  final bool readOnly;
  final bool richReadOnly;
  final String readOnlyText;
  final ValueChanged<String>? onLaunchUrl;
  final quill.QuillEditorContextMenuBuilder? contextMenuBuilder;
  final bool Function(Offset globalPosition)? onContentTap;
  final VoidCallback? onBodyTap;
  final VoidCallback? onBlank;
  final VoidCallback? onTrailingBlankDown;
  final VoidCallback? onTrailingBlank;
  final VoidCallback? onLeadingBody;

  @override
  Widget build(BuildContext context) => TextSelectionTheme(
    data: TextSelectionTheme.of(context).copyWith(
      cursorColor: noteEditorSelection,
      selectionColor: noteEditorSelection.withValues(alpha: .22),
      selectionHandleColor: noteEditorSelection,
    ),
    child: LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final wide = width >= 600;
        final inset = notePageInset(context, width);
        final gutter = noteEditorGutter(context);
        final editorInset = inset - gutter;
        final mediaCaret = host.mediaCaret;
        final textStyles = quill.DefaultStyles.getInstance(context);
        quill.QuillRawEditorState? rawEditor() {
          final state = editorKey?.currentState?.editableTextKey.currentState;
          return state is quill.QuillRawEditorState ? state : null;
        }

        void stopSelection(PointerEvent _) {
          final body = controller;
          if (body is NoteEditorController) body._stopLongPress();
        }

        Widget editor({required bool showCursor}) => Listener(
          onPointerUp: stopSelection,
          onPointerCancel: stopSelection,
          child: quill.QuillEditor.basic(
            key: editorKey,
            controller: controller,
            focusNode: focusNode,
            scrollController: pageScrollController,
            config: noteEditorConfig(
              host,
              onLaunchUrl: onLaunchUrl,
              wide: wide,
              paper: paper,
              anchors: anchors,
              margin: gutter,
              defaults: textStyles,
              // Quill's default caret reveal tracks the start of a range and
              // would scroll back while the other handle drags past the edge.
              showCursor: showCursor && !readOnly && controller.selection.isCollapsed,
              contextMenuBuilder: contextMenuBuilder,
              gestureContext: context,
              gestureController: controller,
              selectionFocus: focusNode,
              renderForSelection: () => rawEditor()?.renderEditor,
              editorForSelection: rawEditor,
              onHandleDragCancel: () {
                final drag = editorKey?.currentState?.dragOffsetNotifier;
                if (drag != null) drag.value = null;
              },
              onTapUp: (details, _) {
                if (onContentTap?.call(details.globalPosition) ?? false) {
                  return true;
                }
                final x = details.localPosition.dx;
                final marginTap = x < gutter || x > width - 2 * editorInset - gutter;
                if (marginTap || focusNode.hasFocus || titleFocusNode.hasFocus ||
                    View.of(context).viewInsets.bottom > 0) {
                  final render = rawEditor()?.renderEditor;
                  if (render != null && !noteHitsBodyText(
                    render,
                    controller.document,
                    details.globalPosition,
                  )) {
                    onBlank?.call();
                    return true;
                  }
                }
                final bodyController = controller;
                if (bodyController is NoteEditorController) {
                  bodyController.selectionWithoutIme = false;
                }
                bodyController.skipRequestKeyboard = false;
                onBodyTap?.call();
                return false;
              },
            ),
          ),
        );
        final article=Column(mainAxisSize:MainAxisSize.min,children:[
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onBlank,
              child: _heading(wide, inset, compactNoteEditor(context)),
            ),
            Stack(
                children: [
                  Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: readOnly && !richReadOnly ? inset : editorInset,
                    ),
                    child: readOnly && !richReadOnly
                        ? SelectableText(
                            readOnlyText,
                            style: const TextStyle(fontSize: noteBodySize),
                          )
                        : _bodyLead(
                            context,
                            child: mediaCaret == null
                                ? editor(showCursor: true)
                                : ValueListenableBuilder<NoteMediaCaret?>(
                                    valueListenable: mediaCaret,
                                    builder: (_, caret, _) =>
                                        editor(showCursor: caret == null),
                                  ),
                          ),
                  ),
                  for (final left in [true, false])
                    Positioned(
                      left: left ? 0 : null,
                      right: left ? null : 0,
                      top: 0,
                      bottom: 0,
                      width: readOnly && !richReadOnly ? inset : editorInset,
                      child: _blank(onBlank),
                    ),
                ],
              ),
            IgnorePointer(ignoring:drawing,child:SizedBox(height:105,width:constraints.maxWidth)),
          ]);
        return CustomScrollView(
          controller:pageScrollController,
          keyboardDismissBehavior:ScrollViewKeyboardDismissBehavior.manual,
          physics:drawing?const NeverScrollableScrollPhysics():null,
          slivers:[
            SliverToBoxAdapter(
              child:KeyedSubtree(key:printRoot,child:NotePrintBoundary(
                key:const ValueKey('note-paper'),
                child:ColoredBox(color:Colors.white,child:ConstrainedBox(
                constraints:BoxConstraints(minHeight:minimumPaperHeight>constraints.maxHeight
                    ?minimumPaperHeight:constraints.maxHeight),
                child:Stack(children:[
                  Positioned.fill(child:Row(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
                    SizedBox(width:inset,child:_blank(onBlank)),
                    Expanded(child:Listener(onPointerDown:(_)=>onTrailingBlankDown?.call(),
                      child:_blank(onTrailingBlank??onBlank))),
                    SizedBox(width:inset,child:_blank(onBlank)),
                  ])),
                  Positioned.fill(child:IgnorePointer(child:CustomPaint(
                    painter:StudyPaperLines(paper.template),
                  ))),
                  article,
                  if(pageOverlay!=null) Positioned.fill(child:pageOverlay!),
                ]),
              )))),
            ),
          ],
        );
      },
    ),
  );

  Widget _blank(VoidCallback? action) => GestureDetector(
    behavior: HitTestBehavior.opaque,
    excludeFromSemantics: true,
    onTap: action,
    child: const SizedBox(height: 105, width: double.infinity),
  );

  Widget _bodyLead(BuildContext context, {required Widget child}) =>
      ListenableBuilder(
        listenable: controller,
        child: child,
        builder: (context, editor) {
          final document = controller.document;
          if (paper.handwriting && !document.isEmpty()) return editor!;
          final legacyBlockFirst =
              onLeadingBody != null && noteStartsWithPageBlock(document);
          final firstLine = document.querySegmentLeafNode(0).line;
          final emptyBodyLead =
              firstLine != null &&
              firstLine.length == 1 &&
              firstLine.style.isEmpty &&
              noteIsPageBlockLine(firstLine.nextLine);
          final lineHeight =
              MediaQuery.textScalerOf(context).scale(noteBodySize) * 1.55;
          final bodyRow = Padding(
            padding: EdgeInsets.symmetric(
              horizontal: noteEditorGutter(context),
            ),
            child: SizedBox(
              height: lineHeight,
              child: const Align(
                alignment: AlignmentDirectional.topStart,
                child: Text(
                  '正文',
                  style: TextStyle(
                    color: noteEditorMuted,
                    fontFamily: 'NotoSansCJKSC',
                    fontSize: noteBodySize,
                    height: 1.55,
                  ),
                ),
              ),
            ),
          );
          return Stack(
            children: [
              Padding(
                padding: EdgeInsets.only(
                  top: legacyBlockFirst ? lineHeight + _mediaLeadGap : 0,
                ),
                child: editor,
              ),
              if (legacyBlockFirst || emptyBodyLead)
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  child: legacyBlockFirst
                      ? GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: onLeadingBody,
                          child: bodyRow,
                        )
                      : IgnorePointer(child: bodyRow),
                ),
            ],
          );
        },
      );

  Widget _heading(bool wide, double inset, bool compact) => Padding(
    padding: EdgeInsets.fromLTRB(
      inset,
      compact
          ? 12
          : wide
          ? 24
          : 16,
      inset,
      compact ? 9 : 12,
    ),
    child: LayoutBuilder(builder: (context, limits) => ValueListenableBuilder<TextEditingValue>(
      valueListenable: titleController,
      builder: (context,value,_) {
        final normalSize=compact?30.0:38.0;
        var size=normalSize;
        // Match the field's typography and leave caret space. Fit short titles
        // without shrinking longer headings or negating accessibility scaling.
        if(paper.handwriting && value.text.isNotEmpty && value.text.length<64 &&
            !value.text.contains('\n') && limits.hasBoundedWidth) {
          final measure=TextPainter(
            text:TextSpan(text:value.text,style:TextStyle(
              fontFamily:'MaShanZheng',fontFamilyFallback:const ['LXGWWenKai','NotoSansCJKSC'],fontSize:normalSize,fontWeight:FontWeight.w500,letterSpacing:0)),
            textDirection:TextDirection.ltr,
          )..layout();
          final ratio=(limits.maxWidth-10)/measure.width;
          if (ratio >= .70 && ratio < 1) {
            // Wrap rather than shrinking the title below its first heading.
            final minimum = _noteFontSize(noteHeadingOneSize, paper, wide);
            size = (normalSize * ratio).clamp(minimum, normalSize).toDouble();
          }
          measure.dispose();
        }
        return TextField(
      controller: titleController,
      undoController: titleHistory,
      focusNode: titleFocusNode,
      textAlign:paper.handwriting?TextAlign.center:TextAlign.start,
      readOnly: readOnly,
      selectionControls: noteEditorSelectionHandles,
      onTapOutside: (_) => titleFocusNode.unfocus(),
      contextMenuBuilder: (context, editor) =>
          noteEditorFieldMenu(context, editor, keepBelowPageChrome: true),
      maxLines: null,
      style: TextStyle(
        fontFamily:paper.handwriting?'MaShanZheng':'NotoSansCJKSC',
        fontFamilyFallback:const ['LXGWWenKai','NotoSansCJKSC'],
        fontSize: paper.handwriting ? size : noteTitleSize,
        letterSpacing:paper.handwriting?0:null,
        fontWeight: paper.handwriting? FontWeight.w500:FontWeight.w700,
        color:Color(paper.titleColor),
        decoration:paper.template==NoteTemplate.diagram?TextDecoration.underline:null,
        decorationColor:Color(paper.titleColor),
        decorationThickness:1.1,
        backgroundColor:paper.template==NoteTemplate.cornell?const Color(0xfffff0a4):null,
        height: 1.4,
      ),
      decoration: InputDecoration(
        hintText: '标题',
        hintStyle: TextStyle(
          fontSize: paper.handwriting ? size : noteTitleSize,
          color: noteEditorMuted,
        ),
        isDense: true,
        contentPadding: EdgeInsets.zero,
        border: InputBorder.none,
      ),
    );
      },
    )),
  );
}

quill.QuillEditorConfig noteEditorConfig(
  NoteEditorBlockHost host, {
  ValueChanged<String>? onLaunchUrl,
  bool wide = false,
  NotePaper paper = const NotePaper(),
  NoteFigureAnchors? anchors,
  bool showCursor = true,
  double margin = 0,
  quill.DefaultStyles? defaults,
  quill.QuillEditorContextMenuBuilder? contextMenuBuilder,
  BuildContext? gestureContext,
  quill.QuillController? gestureController,
  FocusNode? selectionFocus,
  quill.RenderEditor? Function()? renderForSelection,
  quill.QuillRawEditorState? Function()? editorForSelection,
  VoidCallback? onHandleDragCancel,
  bool Function(TapUpDetails, TextPosition Function(Offset))? onTapUp,
}) {
  quill.DefaultTextBlockStyle style(
    double size,
    FontWeight weight, {
    double? inset,
  }) => quill.DefaultTextBlockStyle(
    TextStyle(
      color: noteEditorInk,
      fontFamily: paper.handwriting?'LXGWWenKai':'NotoSansCJKSC',
      fontSize: _noteFontSize(size, paper, wide),
      height: paper.handwriting ? 1.5 : size > noteBodySize ? 1.35 : 1.55,
      fontWeight: weight,
    ),
    quill.HorizontalSpacing(inset ?? margin, inset ?? margin),
    quill.VerticalSpacing.zero,
    quill.VerticalSpacing.zero,
    null,
  );
  final paragraph = style(noteBodySize, FontWeight.w400);
  bool isEmbedded(Offset position, {bool includeLinks = true}) =>
      gestureContext != null &&
      noteEditorOwnsEmbeddedTap(
        gestureContext,
        position,
        ownsAdditionalTarget: includeLinks
            ? (target) =>
                  target is TextSpan && target.recognizer is _NoteLinkRecognizer
            : null,
      );
  return quill.QuillEditorConfig(
    scrollable: false,
    expands: false,
    padding: EdgeInsets.zero,
    autoFocus: false,
    showCursor: showCursor,
    paintCursorAboveText: true,
    onKeyPressed: (event, _) {
      if (event.logicalKey == LogicalKeyboardKey.backspace &&
          (event is KeyDownEvent || event is KeyRepeatEvent) &&
          gestureController is NoteEditorController &&
          gestureController.removeQuoteAtStart()) {
        return KeyEventResult.handled;
      }
      return null;
    },
    placeholder: '正文',
    onTapOutside: (_, focus) => focus.unfocus(),
    onTapDown: gestureController == null
        ? null
        : (details, _) {
            // Quill selects words on double-tap down before its onTapUp
            // hook. Suppress both the controller listener and the direct
            // keyboard request during that embedded tap.
            final embedded = isEmbedded(details.globalPosition);
            gestureController.skipRequestKeyboard = embedded;
            if (embedded && !gestureController.ignoreFocusOnTextChange) {
              gestureController.ignoreFocusOnTextChange = true;
              scheduleMicrotask(() {
                gestureController.ignoreFocusOnTextChange = false;
              });
            }
            return false;
          },
    onTapUp: (details, positionForOffset) =>
        isEmbedded(details.globalPosition) ||
        (onTapUp?.call(details, positionForOffset) ?? false),
    // Some Android keyboards / touch drivers keep sending move events while
    // the finger is stationary. A hit on the trailing half of a CJK glyph
    // otherwise replaces the word selected below with an empty selection.
    onSingleLongTapMoveUpdate: selectionFocus == null
        ? null
        : (details, _) {
            if (details.offsetFromOrigin.distance < kTouchSlop &&
                (gestureController is! NoteEditorController ||
                    gestureController._longPressDrag == null)) {
              return true;
            }
            final editor = editorForSelection?.call();
            if (gestureController is! NoteEditorController ||
                editor == null || !editor.mounted) {
              return false;
            }
            gestureController._extendLongPress(editor, details);
            return true;
          },
    onSingleLongTapStart: selectionFocus == null
        ? null
        : (details, positionForOffset) {
            if (isEmbedded(details.globalPosition, includeLinks: false)) {
              return true;
            }
            if (gestureController is NoteEditorController) {
              gestureController.selectionWithoutIme = gestureContext == null ||
                  View.of(gestureContext).viewInsets.bottom == 0;
            }
            // The handles require focus. Consume the focus token here so
            // Quill can display them without opening a platform input session.
            if (!selectionFocus.hasFocus) {
              selectionFocus.requestFocus();
              selectionFocus.consumeKeyboardToken();
            }
            final render = renderForSelection?.call();
            if (render != null && gestureController != null) {
              final position = positionForOffset(details.globalPosition);

              final line = gestureController.document
                  .querySegmentLeafNode(position.offset)
                  .line;
              if (line != null &&
                  line.length > 1 &&
                  !noteIsPageBlockLine(line)) {
                final start = line.documentOffset;
                final end = line.documentOffset + line.length - 1;
                // The trailing half of a glyph can land on the next caret
                // with upstream affinity, including between two CJK words.
                final wordAtHit = render.selectWordAtPosition(position);
                if (!wordAtHit.isCollapsed && wordAtHit.end <= end) {
                  // Quill defaults to a collapsed caret on Cupertino. The
                  // note editor uses the same word menu on both platforms.
                  gestureController.updateSelection(
                    wordAtHit,
                    quill.ChangeSource.local,
                  );
                  return true;
                }
                if (position.offset > start && wordAtHit.isCollapsed) {
                  final before = TextPosition(offset: position.offset - 1);
                  final edge = render.getLocalRectForCaret(position);
                  final previous = render.getLocalRectForCaret(before);
                  final location = render.globalToLocal(details.globalPosition);
                  final inside =
                      _sameTextRow(edge, previous) &&
                      _bodyTapBounds(
                        edge.expandToInclude(previous),
                      ).contains(location);
                  final lastGlyph =
                      position.offset == end &&
                      _bodyTapBounds(edge).contains(location);
                  if (inside || lastGlyph) {
                    final word = render.selectWordAtPosition(before);

                    if (!word.isCollapsed) {
                      gestureController.updateSelection(
                        word,
                        quill.ChangeSource.local,
                      );
                      return true;
                    }
                  }
                }
              }
            }
            return false;
          },
    contextMenuBuilder: contextMenuBuilder,
    textSelectionControls: contextMenuBuilder == null
        ? null
        : NoteEditorSelectionHandles(
            onPointerCancel: onHandleDragCancel,
            editorForDrag: editorForSelection,
            anchorLift: wide ? 5 : 0,
          ),
    onLaunchUrl: onLaunchUrl,
    customRecognizerBuilder: onLaunchUrl == null
        ? null
        : (attribute, _) {
            final url = attribute.value;
            if (attribute.key != quill.Attribute.link.key || url is! String) {
              return null;
            }
            return _NoteLinkRecognizer()
              ..onTap = () {
                final leaveInput = host.onLeaveInput;
                if (leaveInput != null) {
                  leaveInput();
                } else {
                  FocusManager.instance.primaryFocus?.unfocus();
                }
                onLaunchUrl(url);
              };
          },
    customLeadingBlockBuilder: (_, config) =>
        _noteListMarker(config, host.onLeaveInput),
    textSpanBuilder: (context, node, offset, text, style, recognizer) {
      // Inline colour and highlighting override Quill's block style. Dim
      // the rendered span only so unchecking restores the original ink.
      final line = node.parent ?? switch (context.widget) {
        TextLine(:final line) => line,
        _ => null,
      };
      if (line?.style.attributes[quill.Attribute.list.key] ==
          quill.Attribute.checked) {
        style = (style ?? const TextStyle()).copyWith(
          color: noteEditorMuted,
          backgroundColor: style?.backgroundColor == null
              ? null
              : noteEditorBlockFill,
          decoration: TextDecoration.combine([
            ?style?.decoration,
            TextDecoration.lineThrough,
          ]),
          decorationColor: noteEditorMuted,
        );
      }
      return quill.defaultSpanBuilder(context, node, offset, text, style, recognizer);
    },
    customStyles: quill.DefaultStyles(
      paragraph: paragraph,
      h1: style(noteHeadingOneSize, FontWeight.w700),
      h2: style(noteHeadingTwoSize, FontWeight.w600),
      h3: style(noteHeadingThreeSize, FontWeight.w600),
      link: const TextStyle(color: noteEditorSelection),
      align: style(noteBodySize, FontWeight.w400, inset: 0),
      quote: paragraph.copyWith(
        style: paragraph.style.copyWith(
          color: noteEditorMuted,
          fontSize: _noteFontSize(noteQuoteSize, paper, wide),
          height: 1.35,
        ),
        decoration: const BoxDecoration(
          border: Border(
            left: BorderSide(width: _quoteBarWidth, color: Color(0xFFC9CDD3)),
          ),
        ),
      ),
      code: defaults?.code?.copyWith(
        horizontalSpacing: quill.HorizontalSpacing(margin, margin),
      ),
      indent: paragraph,
      lists: quill.DefaultListBlockStyle(
        paragraph.style,
        paragraph.horizontalSpacing,
        paragraph.verticalSpacing,
        quill.VerticalSpacing.zero,
        null,
        defaults?.lists?.checkboxUIBuilder,
        indentWidthBuilder: _noteBlockIndent,
      ),
      leading: paragraph,
      placeHolder: paragraph.copyWith(
        style: const TextStyle(
          color: noteEditorMuted,
          fontFamily: 'NotoSansCJKSC',
          fontSize: noteBodySize,
        ),
      ),
    ),
    embedBuilders: [
      NotePlaceholderEmbedBuilder(host: host),
      NoteAttachmentEmbedBuilder(host: host),
      NoteAttachmentEmbedBuilder(host: host, inlineLabel: true),
      NoteInteractiveEmbedBuilder(host: host),
      NoteMediaLinkEmbedBuilder(host: host),
      NoteEditorLinkEmbedBuilder(host: host),
      NoteEditorGridEmbedBuilder(host: host),
      NoteFigureBuilder(host,paper,anchors),
      NoteElementBuilder(host),
      NoteLegacyImageEmbedBuilder(host: host),
      const NoteDividerEmbedBuilder(),
      const NoteFormulaEmbedBuilder(),
      NoteLegacyVisualizationEmbedBuilder(host),
    ],
    unknownEmbedBuilder: const NoteUnknownEmbedBuilder(),
  );
}

class _NoteLinkRecognizer extends TapGestureRecognizer {}

const _quoteBarWidth = 1.5;
const _quoteTextGap = 6.0;
const _noteCheckboxSize = 13.0;
const _noteCheckboxGap = 8.0;

double _noteMarkerColumnWidth(BuildContext context) =>
    MediaQuery.textScalerOf(context).scale(_noteCheckboxSize) +
    _noteCheckboxGap;

quill.HorizontalSpacing _noteBlockIndent(
  quill.Block block,
  BuildContext context,
  int count,
  quill.LeadingBlockNumberPointWidth markerWidth,
) {
  final attrs = block.style.attributes;
  final depth = attrs[quill.Attribute.indent.key]?.value as int? ?? 0;
  // Quill also uses the list indent builder for quotes. Replace only the
  // default one-em gap and keep each user-added level at the body size.
  if (attrs.containsKey(quill.Attribute.blockQuote.key)) {
    final styles = quill.QuillStyles.getStyles(context, false)!;
    final em = styles.paragraph?.style.fontSize ?? noteBodySize;
    return quill.HorizontalSpacing(_quoteBarWidth + _quoteTextGap + depth * em, 0);
  }
  final standard = quill.TextBlockUtils.defaultIndentWidthBuilder(
    block,
    context,
    count,
    markerWidth,
  );
  final list = attrs[quill.Attribute.list.key];
  if (list == null) return standard;
  final width = MediaQuery.sizeOf(context).width;
  final columnWidth = _noteMarkerColumnWidth(context);
  final available = (width - 2 * notePageInset(context, width) - 48).clamp(
    columnWidth,
    double.infinity,
  );
  final indent =
      columnWidth +
      MediaQuery.textScalerOf(context).scale(noteBodySize * depth);
  return quill.HorizontalSpacing(
    indent.clamp(columnWidth, available),
    standard.right,
  );
}

Widget? _noteListMarker(
  quill.LeadingConfig config,
  VoidCallback? onLeaveInput,
) {
  final attribute = config.attribute;
  final ordered = attribute == quill.Attribute.ol;
  final unordered = attribute == quill.Attribute.ul;
  final checklist =
      attribute == quill.Attribute.checked ||
      attribute == quill.Attribute.unchecked;
  if (!ordered && !unordered && !checklist) {
    return null;
  }
  return Builder(
    builder: (context) {
      final width = _noteMarkerColumnWidth(context);
      Widget column(Widget child) => Align(
        alignment: AlignmentDirectional.topEnd,
        child: SizedBox(width: width, child: child),
      );
      if (!checklist) {
        return column(
          Padding(
            padding: const EdgeInsetsDirectional.only(end: 2),
            child: Align(
              alignment: AlignmentDirectional.topStart,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: AlignmentDirectional.topStart,
                child: Text(
                  ordered ? '${config.getIndexNumberByIndent}.' : '•',
                  style: config.style,
                  maxLines: 1,
                  softWrap: false,
                ),
              ),
            ),
          ),
        );
      }
      final squareSize = width - _noteCheckboxGap;
      final lineHeight = MediaQuery.textScalerOf(context).scale(noteBodySize);
      final checked = config.value;
      final enabled = config.enabled == true;
      final stroke = checked ? noteEditorSelection : noteEditorInk;
      return column(
        NoteEditorEmbeddedTapRegion(
          child: SizedBox(
            // Center the marker on the first visual line of a wrapped item.
            height: lineHeight * 1.55,
            child: Semantics(
              checked: checked,
              enabled: enabled,
              child: InkWell(
                onTap: enabled
                    ? () {
                        config.onCheckboxTap(!checked);
                        onLeaveInput?.call();
                      }
                    : null,
                splashFactory: NoSplash.splashFactory,
                highlightColor: Colors.transparent,
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: SizedBox.square(
                    dimension: squareSize,
                    child: DecoratedBox(
                      key: const ValueKey('note-checklist-square'),
                      decoration: BoxDecoration(
                        color: checked
                            ? noteEditorSelection
                            : Colors.transparent,
                        border: Border.all(color: stroke, width: 1.3),
                        borderRadius: BorderRadius.circular(2),
                      ),
                      child: checked
                          ? Icon(
                              PhosphorIconsBold.check,
                              size: squareSize - 2,
                              color: Colors.white,
                            )
                          : null,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    },
  );
}
