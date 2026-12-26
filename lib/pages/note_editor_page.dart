import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart' show CustomSemanticsAction;

import '../features/capabilities/presentation/official_tool_scope.dart';
import 'package:flutter/services.dart';
import 'package:flutter_quill/flutter_quill.dart' as quill;
import 'package:flutter_quill/quill_delta.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path/path.dart' as p;
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../features/capabilities/data/capability_cloud_sync.dart';
import '../models/note.dart';
import '../features/study_notes/note_ink.dart';
import '../features/study_notes/note_document_view.dart';
import '../features/study_notes/note_recording.dart';
import '../features/study_notes/note_print.dart';
import '../features/study_notes/note_paper.dart';
import '../features/study_notes/note_layout.dart' show inkHex;
import '../models/note_attachment.dart';
import '../models/note_editor_result.dart';
import '../services/database_service.dart';
import '../services/learning_space_store.dart';
import '../services/note_editor_backend.dart';
import '../services/note_editor_block_ops.dart';
import '../services/note_list_preferences.dart';
import '../widgets/app_toast.dart';
import '../widgets/note_editor_blocks.dart';
import '../widgets/note_editor_bar.dart';
import '../widgets/companion_annotation_sheet.dart'
    show guardPrivateAnnotationContent;
import '../widgets/note_editor_canvas.dart';
import '../widgets/note_editor_link_popup.dart';
import '../widgets/note_editor_media_layout.dart';
import '../widgets/note_editor_host.dart';
import '../widgets/note_editor_selection.dart';
import '../widgets/note_editor_history_flow.dart';
import '../widgets/note_recycle_dialog.dart';
import 'book_sources_page.dart';

enum _SaveState { saving, saved, failed }

enum _MediaPlacement { left, center, right }

typedef _MediaDropGuide = ({Rect rail, double? alignX, double? gapY});

/// Editor of one note. Opens a [NoteEditorSession], autosaves committed
/// input with an increasing edit sequence, and only leaves once the newest
/// sequence is on disk.
class NoteEditorPage extends StatefulWidget {
  const NoteEditorPage({
    super.key,
    this.noteId,
    this.notebookId,
    this.taskId,
    this.bookId,
    this.bookName = '',
    this.draftKey,
    this.browserPreferences,
    this.pdfRequest,
  });

  final int? noteId;
  final int? notebookId, taskId;
  final int? bookId;
  final String bookName;
  final String? draftKey;
  final NoteListPreferences? browserPreferences;

  /// Present the same system sheet after a single, explicit approval.
  /// null means dismissed; true means presented, never proof of delivery.
  final ({String revision, bool Function() active, ValueChanged<bool?> finish})? pdfRequest;

  @override
  State<NoteEditorPage> createState() => _NoteEditorPageState();
}

class _NoteEditorPageState extends State<NoteEditorPage>
    with WidgetsBindingObserver {
  final _db = DatabaseService();
  final _commits = NoteEditorCommitRegistry();
  final _generations = ValueNotifier<Map<String, NoteGenerationView>>({});
  final _titleController = TextEditingController();
  final _titleFocus = FocusNode();
  final _editorFocus = FocusNode();
  final _pageScroll = ScrollController();
  EdgeDraggingAutoScroller? _mediaAutoScroll;
  DragTargetDetails<NoteMediaDrag>? _mediaDrag;
  final _mediaDropGuide = ValueNotifier<_MediaDropGuide?>(null);
  final _shareAnchor = GlobalKey();
  final _printRoot=GlobalKey();
  bool _handledPdfRequest=false;
  final _quillKey = GlobalKey<quill.QuillEditorState>();
  final _viewportKey = GlobalKey();
  final _selectedMedia = ValueNotifier<int?>(null);
  final _mediaCaret = ValueNotifier<NoteMediaCaret?>(null);
  final _mediaCaretKey = GlobalKey();
  final _selectedMediaFrames = <Object>{};
  final _selectedGrids = <NoteGridEditing>{};
  NoteGridEditing? get _cell=>_selectedGrids.lastOrNull;
  ({NoteMediaCaret caret, int textOffset})? _mediaEdge;

  NoteEditorSession? _session;
  NoteEditorController? _controller;
  StreamSubscription<dynamic>? _documentChanges;
  bool _loading = true;
  NoteSideEditor? _sideEditor;
  String? _loadError;
  bool _legacyReadOnly = false;
  bool _editorEnabled = true;
  bool _penEnabled=true;
  bool get _readOnly => _legacyReadOnly || !_editorEnabled;

  final _titleHistory=UndoHistoryController();
  final _titleColors=<int>[];
  final _redoColors=<int>[];
  late final _ink=NoteInkController(_markEdited);
  bool _drawing=false;
  bool _textRange=false;
  bool _titleRange=false;
  NotePanel? _panel;
  bool _panelTitle=false;
  bool _panelHadKeyboard=false;
  bool get _formatOpen => _panel?.isFormat == true;
  bool get _titleTarget=>_panel==null?_titleFocus.hasFocus:_panelTitle;
  bool get _editorActive=>!_readOnly && (_drawing || _panel!=null || _textRange ||
      _titleFocus.hasFocus || _editorFocus.hasFocus || _sideEditor!=null ||
      _selectedGrids.isNotEmpty || _selectedMedia.value!=null);

  void _resetPaper(Note note) {
    _ink.reset(NotePaper.decode(note.paperJson));
    _textRange=false;
    _titleRange=false;
    _drawing=false;
    _panel=null;
    _titleColors.clear();
    _redoColors.clear();
  }

  void _inputChanged() {
    if(mounted)setState((){});
  }

  void _dismissFloatingBar() {
    _quillKey.currentState?.editableTextKey.currentState?.hideToolbar(false);
  }

  void _togglePanel(NotePanel next) {
    if(_readOnly || _drawing)return;
    _dismissFloatingBar();
    if (next.isPalette) {
      if (_formatOpen) {
        setState(() => _panel = _panel == next ? NotePanel.format : next);
      }
      return;
    }
    if(_panel==next || (next == NotePanel.format && _formatOpen)) {
      final resume=_panelHadKeyboard;
      setState(()=>_panel=null);
      if(resume && (_titleFocus.hasFocus||_editorFocus.hasFocus||_sideEditor!=null||_cell?.cellAttributes!=null)){
        unawaited(SystemChannels.textInput.invokeMethod<void>('TextInput.show'));
      }
      return;
    }
    if(_panel==null){
      _panelTitle=_titleFocus.hasFocus;
      _panelHadKeyboard=_keyboardInset>0;
    }
    setState(()=>_panel=next);
    if(_keyboardInset==0){
      WidgetsBinding.instance.addPostFrameCallback((_)=>_revealCoveredCaret());
    }
    if(_keyboardInset>0)unawaited(SystemChannels.textInput.invokeMethod<void>('TextInput.hide'));
  }

  void _endSelection() {
    _dismissFloatingBar();
    _cell?.leaveTable();
    final controller=_controller;
    if(controller!=null && !controller.selection.isCollapsed) {
      _withoutKeyboardRequest(controller,()=>controller.updateSelection(
        TextSelection.collapsed(offset:controller.selection.extentOffset),
        quill.ChangeSource.local));
    }
    if(_titleController.selection.isValid && !_titleController.selection.isCollapsed) {
      _titleController.selection=TextSelection.collapsed(offset:_titleController.selection.end);
    }
    _unfocusInputs();
    _commits.flush();
  }

  void _drawOnPage(){
    if(_readOnly || _busy || _drawing || !OfficialToolScope.canUse(context,drawingBoardId))return;
    _endSelection();
    _ink.begin();
    setState((){_panel=null; _drawing=true;});
  }

  Future<void> _doneEditing() async {
    if(_drawing) {
      if(_ink.tools.busy)return;
      _ink.tools.commitText();
    }
    _endSelection();
    setState((){_panel=null; _drawing=false;});
    await SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
    await WidgetsBinding.instance.endOfFrame;
    if(mounted)await _submitAndFlush();
  }

  void _backFromEditor() {
    if (_panel?.isPalette == true) {
      setState(() => _panel = NotePanel.format);
    } else if(_panel!=null){
      setState(()=>_panel=null);
      _releaseEmptyInput();
    }else if(_drawing){
      unawaited(_doneEditing());
    }else{
      unawaited(_finish());
    }
  }

  void _chooseColor(Color? color,bool background){
    if(_readOnly)return;
    if (_panel?.isPalette == true) setState(() => _panel = NotePanel.format);
    final cell=_cell;
    if(cell!=null){
      cell.formatCell(background?'background':'color',color==null?'none':inkHex(color.toARGB32()));
      return;
    }
    if(_titleTarget){
      final current=_ink.paper.titleColor;
      final next=color?.toARGB32()??const NotePaper().titleColor;
      if(next==current)return;
      _titleColors.add(current);
      _redoColors.clear();
      setState(()=>_ink.paper=_ink.paper.titleInk(next));
      _markEdited();
      return;
    }
    final controller=_controller;
    if(controller==null)return;
    final value=color==null?null:inkHex(color.toARGB32());
    _withoutKeyboardRequest(controller,() {
      controller.chooseColor(
        background ? quill.BackgroundAttribute(value) : quill.ColorAttribute(value),
      );
    });
  }

  void _inlineStyle(quill.Attribute attribute) {
    final controller=_controller;
    if(_readOnly || controller==null)return;
    final cell=_cell;
    if(cell!=null){
      final key=attribute.key;
      cell.formatCell(key,key=='align'?attribute.value??'left':cell.cellAttributes?[key]!=true);
      return;
    }
    final current=controller.getSelectionStyle().attributes[attribute.key];
    _withoutKeyboardRequest(controller,()=>controller.formatSelection(
      current?.value==attribute.value?quill.Attribute.clone(attribute,null):attribute));
  }

  VoidCallback? _undoAction({required bool redo}) {
    final controller=_controller;
    if(controller==null || _readOnly || _busy)return null;
    if(_drawing) {
      final t=_ink.tools;
      return redo?t.canRedo?t.redo:null:t.canUndo?t.undo:null;
    }
    final colors=redo?_redoColors:_titleColors;
    final body=redo?controller.hasRedo:controller.hasUndo;
    if(_titleTarget || !body){
      if (colors.isNotEmpty) {
        return () {
          (redo?_titleColors:_redoColors).add(_ink.paper.titleColor);
          setState(()=>_ink.paper=_ink.paper.titleInk(colors.removeLast()));
          _markEdited();
        };
      }
      final h=_titleHistory;
      if(redo?h.value.canRedo:h.value.canUndo) return redo?h.redo:h.undo;
    }
    if(!body)return null;
    return ()=>_withoutKeyboardRequest(controller,redo?controller.redo:controller.undo);
  }

  Widget _navigation() => ListenableBuilder(
    listenable:Listenable.merge([_titleHistory,_ink.tools,_controller]),
    builder:(_,_)=>TextFieldTapRegion(
      groupId:_cell??_sideEditor?.group??EditableText,
      child:NoteEditorNavigation(
        placeName:_placeName,
        date:DateTime.tryParse(_session?.note.updatedAt??''),
        shareAnchor:_shareAnchor,onBack:_backFromEditor,
        onUndo:_undoAction(redo:false),onRedo:_undoAction(redo:true),
        onDone:_doneEditing,editing:_editorActive,
        enabled:!_loading && _loadError==null && !_busy && !_readOnly,
        onMore:(action)=>unawaited(_onMore(action)),
      ),
    ),
  );

  Widget _bottomTools(){
    final controller=_controller!;
    return TextFieldTapRegion(
      groupId:_cell??_sideEditor?.group??EditableText,
      child:NoteEditorBottomBar(
        keyboardHeight:MediaQuery.viewInsetsOf(context).bottom,
        panel:_panel,onPanel:_togglePanel,onDraw:_penEnabled?_drawOnPage:null,
        format:_sideEditor?.style??_activeFormat,sideText:_sideEditor!=null,
        cell:_cell?.cellAttributes,
        title:_titleTarget,titleColor:_ink.paper.titleColor,
        onFormat:_sideEditor?.format??_applyFormat,
        attributes:_formatOpen?controller.getSelectionStyle().attributes:const {},
        onInline:_inlineStyle,onIndent:(more)=>_withoutKeyboardRequest(
          controller,()=>controller.indentSelection(more)),
        onColor:_chooseColor,
        onInsert:(action){
          setState(()=>_panel=null);
          unawaited(_onInsert(action));
        },
      ),
    );
  }

  void _syncEditability() {
    final enabled = OfficialToolScope.allows(context, noteEditorId);
    _penEnabled=OfficialToolScope.allows(context,drawingBoardId);
    final stopDrawing=_drawing&&!_penEnabled;
    if (enabled == _editorEnabled && !stopDrawing) return;
    if ((!enabled || stopDrawing) && _controller != null) {
      if (_drawing) _ink.tools.commitText();
      _drawing=false;
      _panel=null;
      _unfocusInputs();
      _commits.flush();
      unawaited(_submitAndFlush());
    }
    _editorEnabled = enabled;
    _controller?.readOnly = _readOnly;
  }

  bool _allowPop = false;
  bool _finishing = false;
  bool _didChange = false;
  bool _suppressEdits = false;
  bool _busy = false;
  _SaveState _saveState = _SaveState.saved;
  String? _saveError;
  int _nextSeq = 1;
  int _latestSeq = 0;
  int _submittedSeq = 0;
  int? _clearedSeq;
  bool get _pendingClear => _clearedSeq == _latestSeq;
  Timer? _saveTimer;
  String _placeName = '';
  String _lastTitle = '';
  String? _activeFormat;
  double _keyboardInset = 0;
  bool _wasEditingAtBlankTap = false;
  bool _wasBlockActiveAtTap = false;
  int _bodyInputRequest = 0;

  NoteEditorBlockHost _blockHost(bool readOnly) => NoteEditorBlockHost(
    readOnly: readOnly,
    commits: _commits,
    showMediaTools: !readOnly,
    onSideFocus: readOnly
        ? null
        : (side) {
            if (mounted) setState(() => _sideEditor = side);
          },
    onStepMedia: readOnly ? null : _stepMedia,
    onMediaCaret: readOnly ? null : _placeMediaCaret,
    onInlineCaret: readOnly
        ? null
        : (position) =>
              _focusBodyAt(position.offset, affinity: position.affinity),
    onMediaFrameSelection: readOnly
        ? null
        : (frame, selected) {
            if (selected) {
              _selectedMediaFrames.add(frame);
            } else {
              _selectedMediaFrames.remove(frame);
            }
          },
    formattingCell:_formatOpen&&_cell!=null,
    onGridSelection: readOnly
        ? null
        : (grid, selected) {
            if (selected) {
              _selectedGrids.add(grid);
            } else if(!_selectedGrids.remove(grid)){
              return;
            }
            scheduleMicrotask(_inputChanged);
          },
    onLeaveInput: readOnly ? null : _unfocusInputs,
    generations: _generations,
    selectedMedia: readOnly ? null : _selectedMedia,
    mediaCaret: readOnly ? null : _mediaCaret,
    mediaCaretKey: readOnly ? null : _mediaCaretKey,
    onGenerate: _generate,
    onPickAttachment: _pickAttachment,
    onSubmitLink: _submitLink,
    onCancelGeneration: _cancelGeneration,
    onOpenAttachment: _openAttachment,
    onRemoveBlock: _removeBlock,
    resolveAttachment: (path) async =>
        _session?.readAttachment(path) ?? Future<File?>.value(),
    readVisualization: (path) async {
      try {
        return await _session?.readVisualization(path);
      } catch (_) {
        return null;
      }
    },
  );

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _titleFocus.addListener(_inputChanged);
    _titleController.addListener(_onTitleChanged);
    _editorFocus.addListener(_onBodyFocusChanged);
    unawaited(_load(noteId: widget.noteId, draftKey: widget.draftKey));
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _keyboardInset = View.of(context).viewInsets.bottom;
    _syncEditability();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _saveTimer?.cancel();
    _documentChanges?.cancel();
    _titleController.removeListener(_onTitleChanged);
    _titleController.dispose();
    _titleFocus.removeListener(_inputChanged);
    _titleFocus.dispose();
    _titleHistory.dispose();
    _ink.dispose();
    _editorFocus.removeListener(_onBodyFocusChanged);
    _editorFocus.dispose();
    _mediaAutoScroll?.stopAutoScroll();
    _mediaDropGuide.dispose();
    _pageScroll.dispose();
    _generations.dispose();
    _selectedMedia.dispose();
    _mediaCaret.dispose();
    final controller = _controller;
    _controller = null;
    controller?.dispose();
    super.dispose();
  }

  void _releaseEmptyInput() {
    final focus = FocusManager.instance.primaryFocus;
    final context = focus?.context;
    if (context?.findAncestorStateOfType<_NoteEditorPageState>() == this) {
      final input = context?.findAncestorStateOfType<EditableTextState>();
      if (input != null && input.widget.controller.text.isEmpty) focus?.unfocus();
    }
    if (_titleController.text.isEmpty) _titleFocus.unfocus();
    if (_controller?.document.toPlainText().trim().isEmpty == true) _editorFocus.unfocus();
  }

  @override
  void didChangeMetrics() {
    final next = View.of(context).viewInsets.bottom;
    if (_keyboardInset > 0 && next == 0) {
      if (_panel != null) {
        WidgetsBinding.instance.addPostFrameCallback((_)=>_revealCoveredCaret());
      }
      // Aa temporarily replaces the IME, even on the very first empty line.
      if (!_formatOpen) _releaseEmptyInput();
    } else if (next > _keyboardInset && _editorFocus.hasPrimaryFocus) {
      // Measure after Scaffold has applied the new keyboard inset.
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _revealCoveredCaret(),
      );
    }
    _keyboardInset = next;
  }

  void _revealCoveredCaret() {
    if (!mounted ||
        (_keyboardInset == 0 && _panel == null && !_textRange) ||
        !_editorFocus.hasPrimaryFocus ||
        !_pageScroll.hasClients) {
      return;
    }
    final selection = _controller?.selection;
    final editor =
        _quillKey.currentState?.editableTextKey.currentState?.renderEditor;
    final viewport = _viewportKey.currentContext?.findRenderObject();
    if (selection == null ||
        !selection.isValid ||
        editor == null ||
        !editor.attached ||
        !editor.hasSize ||
        viewport is! RenderBox ||
        !viewport.hasSize) {
      return;
    }
    final media = _mediaCaretKey.currentContext?.findRenderObject();
    final globalCaret = selection.isCollapsed && media is RenderBox && media.attached && media.hasSize
        ? media.localToGlobal(media.size.bottomLeft(Offset.zero))
        : editor.localToGlobal(
            editor.getLocalRectForCaret(selection.extent).bottomLeft,
          );
    final caret = viewport.globalToLocal(globalCaret);
    // Reserve room for the visible handles and their touch targets. A panel
    // replaces the keyboard even when the gesture began with no IME.
    final excess = caret.dy + (selection.isCollapsed ? 8 : 36) - viewport.size.height;
    if (excess <= .5) return;
    final scroll = _pageScroll.position;
    final target = (scroll.pixels + excess).clamp(
      scroll.minScrollExtent,
      scroll.maxScrollExtent,
    );
    if (target > scroll.pixels + .5) scroll.jumpTo(target);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if ((state == AppLifecycleState.inactive ||
            state == AppLifecycleState.paused) &&
        _session != null &&
        !_readOnly &&
        !_finishing) {
      unawaited(_submitAndFlush());
    }
  }

  // ---------------------------------------------------------------- loading

  Future<void> _load({int? noteId, String? draftKey}) async {
    setState(() {
      _loading = true;
      _loadError = null;
    });
    try {
      final session = noteId == null
          ? await NoteEditorSession.openEditor(
              notebookId: widget.notebookId,
              taskId: widget.taskId,
              bookId: widget.bookId,
              draftKey: draftKey ?? widget.draftKey,
            )
          : await NoteEditorSession.openEditor(noteId: noteId);
      if (!mounted) return;
      _session = session;
      _clearedSeq = null;
      _resetPaper(session.note);
      _legacyReadOnly = session.readOnly;
      _nextSeq = session.ackSeq + 1;
      _latestSeq = 0;
      _submittedSeq = 0;
      _saveError = null;
      _saveState = _SaveState.saved;
      _suppressEdits = true;
      _titleController.text = session.note.title;
      _suppressEdits = false;
      _attachDocument(
        _legacyReadOnly ? quill.Document() : noteDocumentFromOps(session.delta),
      );
      await _loadPlaceName(session);
      if (!mounted || !identical(session, _session)) return;
      setState(() => _loading = false);
      final request=widget.pdfRequest;
      if(request!=null&&!_handledPdfRequest){
        _handledPdfRequest=true;
        WidgetsBinding.instance.addPostFrameCallback((_)async{
          if(!mounted||!request.active()||session.note.updatedAt!=request.revision||
              _readOnly||_busy||ModalRoute.of(context)?.isCurrent!=true){
            request.finish(false);
            return;
          }
          request.finish(await _share(approved:request.active,revision:request.revision));
        });
      }
      unawaited(_resumeGenerations());
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadError = '笔记无法打开，请重试';
      });
      if(!_handledPdfRequest){
        _handledPdfRequest=true;
        widget.pdfRequest?.finish(false);
      }
    }
  }

  void _attachDocument(quill.Document document) {
    _documentChanges?.cancel();
    final previous = _controller;
    final controller = NoteEditorController(
      document: document,
      selection: const TextSelection.collapsed(offset: 0),
      allowReplacement: _allowReplacement,
    );
    controller.readOnly = _readOnly;
    _controller = controller;
    controller.addListener(_onSelectionChanged);
    _documentChanges = document.changes
        .where((c) => c.source == quill.ChangeSource.local)
        .listen(_onDocumentChanged);
    if (previous != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => previous.dispose());
    }
  }

  void _adoptOps(List<NoteOp> ops) {
    final controller = _controller;
    if (controller == null) return;
    final selection = controller.selection;
    _suppressEdits = true;
    try {
      final document = noteDocumentFromOps(ops);
      _documentChanges?.cancel();
      _withoutKeyboardRequest(controller, () {
        controller.document = document;
        controller.updateSelection(
          selection.copyWith(
            baseOffset: selection.baseOffset.clamp(0, document.length - 1),
            extentOffset: selection.extentOffset.clamp(0, document.length - 1),
          ),
          quill.ChangeSource.remote,
        );
      });
      _documentChanges = document.changes
          .where((c) => c.source == quill.ChangeSource.local)
          .listen(_onDocumentChanged);
    } finally {
      _suppressEdits = false;
    }
  }

  Future<void> _loadPlaceName(NoteEditorSession session) async {
    final note = session.note;
    final account = CapabilityCloudSync.instance.emailSessionRevision;
    final revision = account.value;
    bool current() => mounted && identical(_session, session) &&
        revision == account.value && note.notebookId == session.note.notebookId;
    var name = '';
    try {
      if (note.notebookId == null && widget.taskId != null) {
        final store = await LearningSpaceStore.open();
        name =
            (await store.tasks())
                .where((t) => t.id == widget.taskId)
                .firstOrNull
                ?.title ??
            '';
      }
      if (note.notebookId case final int id) {
        final notebook = await _db.getNotebookById(id);
        if (!current()) return;
        if (notebook != null && notebook.isActive) {
          name = notebook.name;
          // Persist on actual entry, first save and move. An app may be
          // closed without popping the route. PDF-only routes are passive.
          if (note.id != null && widget.pdfRequest == null) {
            final prefs = widget.browserPreferences ??
                await NoteListPreferences.load(
                  taskId: widget.taskId ?? notebook.taskId,
                  bookId: widget.bookId,
                );
            if (current() && prefs != null &&
                (prefs.taskId == null || prefs.taskId == notebook.taskId) &&
                prefs.notebook != id) {
              await prefs.select(id);
            }
          }
        }
      }
    } catch (_) {
      // Local preferences must never prevent opening or saving a note.
    }
    if (!current()) return;
    if (name.isEmpty) name = note.bookName.trim();
    if (name.isEmpty) name = widget.bookName.trim();
    _placeName = name.isEmpty ? '默认笔记本' : name;
  }

  void _onTitleChanged() {
    final range=!_titleController.selection.isCollapsed;
    if(range!=_titleRange&&!_suppressEdits&&mounted)setState(()=>_titleRange=range);
    final text = _titleController.text;
    if (text == _lastTitle) return;
    _lastTitle = text;
    if (_suppressEdits || _session == null || _readOnly) return;
    _markEdited();
  }

  void _onDocumentChanged(quill.DocChange change) {
    if (_suppressEdits || _session == null || _readOnly) return;
    _session?.recordDocumentChange(change.before, change.change);
    _markEdited();
  }

  void _onSelectionChanged() {
    final controller = _controller;
    if (controller == null) return;
    final selected = _selectedMedia.value;
    final edge = _mediaEdge;
    if (edge != null &&
        (!controller.selection.isCollapsed ||
            controller.selection.extentOffset != edge.textOffset)) {
      _mediaEdge = null;
    }
    if (selected != null &&
        controller.selection !=
            TextSelection(baseOffset: selected, extentOffset: selected + 1)) {
      _selectedMedia.value = null;
    }
    _updateMediaCaret();
    final next = _computeActiveFormat(controller);
    final textRange=!controller.selection.isCollapsed && _selectedMedia.value==null;
    if ((next != _activeFormat || _textRange!=textRange || _formatOpen) && mounted) {
      if ((textRange && !_textRange) || _formatOpen) {
        WidgetsBinding.instance.addPostFrameCallback((_)=>_revealCoveredCaret());
      }
      setState(() { _activeFormat = next; _textRange=textRange; });
    }
  }

  void _onBodyFocusChanged() {
    _inputChanged();
    if (!_editorFocus.hasPrimaryFocus) _mediaEdge = null;
    _updateMediaCaret();
  }

  void _clearMediaEdge() {
    _bodyInputRequest++;
    if (_mediaEdge == null) return;
    _mediaEdge = null;
    _updateMediaCaret();
  }

  void _updateMediaCaret() {
    final controller = _controller;
    final selection = controller?.selection;
    if (controller == null ||
        !_editorFocus.hasPrimaryFocus ||
        selection == null ||
        !selection.isCollapsed) {
      _mediaCaret.value = null;
      return;
    }
    final edge = _mediaEdge;
    if (edge != null && _isMediaAt(controller, edge.caret.offset)) {
      _mediaCaret.value = edge.caret;
    } else {
      _mediaCaret.value = _mediaEdgeAt(controller, selection.extentOffset);
    }
  }

  bool _isMediaAt(quill.QuillController controller, int offset) {
    if (offset < 0 || offset >= controller.document.length) return false;
    final node = controller.queryNode(offset);
    return node is quill.Embed &&
        node.documentOffset == offset &&
        node.parent is quill.Line &&
        node.parent!.length == 2 &&
        noteIsFullWidthMedia({'insert': node.value.toJson()});
  }

  NoteMediaCaret? _mediaEdgeAt(quill.QuillController controller, int offset) {
    if (_isMediaAt(controller, offset)) return (offset: offset, atStart: true);
    if (_isMediaAt(controller, offset - 1)) {
      return (offset: offset - 1, atStart: false);
    }
    return null;
  }

  String? _computeActiveFormat(quill.QuillController controller) =>
      noteParagraphFormat(controller);

  void _markEdited() {
    _didChange = true;
    _latestSeq = _nextSeq++;
    _saveTimer?.cancel();
    _saveTimer = Timer(
      const Duration(milliseconds: 600),
      () => unawaited(_submit()),
    );
    if (mounted && _saveState != _SaveState.saving) {
      setState(() => _saveState = _SaveState.saving);
    }
  }

  // ------------------------------------------------------------------ saving

  Future<bool>? _saving;
  Future<bool> _submit() =>
      _saving ??= _savePending().whenComplete(() => _saving = null);

  Future<bool> _savePending() async {
    final session = _session;
    final controller = _controller;
    if (session == null || controller == null) return false;
    if (_legacyReadOnly) return true;
    _saveTimer?.cancel();
    while (mounted &&
        identical(_session, session) &&
        !_pendingClear &&
        _latestSeq > _submittedSeq) {
      final seq = _latestSeq;
      final ops = noteOpsForSave(controller.document);
      try {
        if (ops == null) throw const FormatException('正文格式无法保存，请检查后重试');
        final title = _titleController.text;
        final paperJson=await _ink.save();
        if (!mounted || !identical(_session, session)) return false;
        if(seq!=_latestSeq)continue;
        // A pause between select-all/delete and typing must not replace the
        // recoverable document with a blank version. Commit only on exit.
        final note = session.note;
        if (note.id != null &&
            !noteHasVisibleText(title) &&
            !noteHasBody(ops) &&
            !NotePaper.decode(paperJson).hasInk &&
            // Inline files can belong to older versions. Live embeds have
            // already been checked by noteHasBody, including image-only notes.
            session.attachments.every((attachment) => attachment.isInline) &&
            note.photoPath.isEmpty &&
            note.sourcePhotoPath.isEmpty &&
            note.originalPhotoPath.isEmpty &&
            note.pdfPath.isEmpty &&
            note.capturePageId == null &&
            (note.annotationsJson ?? '').isEmpty) {
          _clearedSeq = seq;
          _saveError = null;
          break;
        }
        final receipt = await session.saveDraft(
          paperJson:paperJson,
          editSeq: seq,
          title: title,
          delta: ops,
        );
        if (!mounted || !identical(_session, session)) return false;
        final submitted = Delta.fromJson(
          ops.map(noteProjectInlineAttachment).toList(),
        );
        final saved = Delta.fromJson(
          noteOperations(
            receipt.note.contentDelta,
            receipt.note.content,
          ).map(noteProjectInlineAttachment).toList(),
        );
        if (receipt.note.id != null && submitted != saved) {
          // Preserve input made during the write when the store merged a generated block or learning entry.
          final local = controller.document.toDelta();
          final change = submitted.diff(saved);
          final rebased = saved.compose(
            change.transform(submitted.diff(local), true),
          );
          final correction = local.diff(rebased);
          if (correction.isNotEmpty) {
            _withoutKeyboardRequest(
              controller,
              () => controller.compose(
                correction,
                controller.selection,
                quill.ChangeSource.remote,
              ),
            );
          }
        }
        _submittedSeq = receipt.ackSeq;
        _saveError = null;
        if (receipt.note.id != null &&
            (note.id == null || receipt.note.notebookId != note.notebookId)) {
          await _loadPlaceName(session);
        }
      } catch (error) {
        if (mounted && identical(_session, session)) {
          setState(() {
            _saveState = _SaveState.failed;
            _saveError = _describe(error);
          });
        }
        return false;
      }
    }
    if (mounted && identical(_session, session)) {
      setState(() => _saveState = _SaveState.saved);
    }
    return true;
  }

  Future<bool> _submitAndFlush() async {
    final session = _session;
    if (session == null) return false;
    try {
      do {
        _commits.flush();
        if (!await _submit() || !mounted || !identical(_session, session)) {
          return false;
        }
        await session.flush(
          throughSeq: _submittedSeq,
          clearedDraft: _pendingClear,
        );
      } while (mounted && !_pendingClear && _latestSeq > _submittedSeq);
      return mounted;
    } catch (error) {
      if (mounted) {
        setState(() {
          _saveState = _SaveState.failed;
          _saveError = _describe(error);
        });
      }
      return false;
    }
  }

  Future<void> _retry() async {
    if (_pendingClear) return _finish();
    await _submitAndFlush();
  }

  void _unfocusInputs() {
    _clearMediaEdge();
    _selectedMedia.value = null;
    _titleFocus.unfocus();
    _editorFocus.unfocus();
    FocusManager.instance.primaryFocus?.unfocus();
  }

  void _focusBodyAt(
    int offset, {
    NoteMediaCaret? mediaEdge,
    bool waitForLayout = false,
    bool openKeyboard = true,
    TextAffinity affinity = TextAffinity.downstream,
  }) {
    final controller = _controller;
    if (controller == null || _readOnly) return;
    final request = ++_bodyInputRequest;
    final priorFocus = FocusManager.instance.primaryFocus;
    _selectedMedia.value = null;
    final editor = _quillKey.currentState?.editableTextKey.currentState;
    editor?.hideToolbar();
    final position = offset.clamp(0, controller.document.length - 1);
    final selection = TextSelection.collapsed(
      offset: position,
      affinity: affinity,
    );
    _mediaEdge = mediaEdge == null
        ? null
        : (caret: mediaEdge, textOffset: position);
    _withoutKeyboardRequest(controller, () {
      controller.updateSelection(selection, quill.ChangeSource.local);
    });
    void focusBody() {
      if (!mounted ||
          request != _bodyInputRequest ||
          !identical(controller, _controller) ||
          controller.selection != selection) {
        return;
      }
      final focus = FocusManager.instance.primaryFocus;
      if (waitForLayout &&
          focus != priorFocus &&
          focus != _editorFocus &&
          focus is! FocusScopeNode) {
        return;
      }
      if (!openKeyboard) {
        controller.selectionWithoutIme = true;
        if (!_editorFocus.hasFocus) {
          _editorFocus.requestFocus();
          _editorFocus.consumeKeyboardToken();
        }
        return;
      }
      // A non-input command can leave Quill's one-shot suppression armed.
      controller.selectionWithoutIme = false;
      controller.skipRequestKeyboard = false;
      final readyEditor = _quillKey.currentState?.editableTextKey.currentState;
      if (readyEditor == null) {
        _editorFocus.requestFocus();
      } else {
        readyEditor.requestKeyboard();
      }
      if (_keyboardInset > 0) {
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => _revealCoveredCaret(),
        );
      }
    }

    if (waitForLayout) {
      // Opening Quill's input connection asks for the current caret rect.
      // A newly inserted paragraph has no render box until this frame ends.
      WidgetsBinding.instance.addPostFrameCallback((_) => focusBody());
    } else {
      focusBody();
    }
  }

  void _placeMediaCaret(int embedOffset, bool atStart) {
    final controller = _controller;
    if (controller == null || _readOnly) return;
    final edge = (offset: embedOffset, atStart: atStart);
    final landing = _mediaTextPosition(controller, edge);
    if (landing != null) {
      _focusBodyAt(
        landing.textOffset,
        mediaEdge: landing.caret,
        waitForLayout: landing.insertedParagraph,
      );
    }
  }

  ({int textOffset, NoteMediaCaret caret, bool insertedParagraph})?
  _mediaTextPosition(quill.QuillController controller, NoteMediaCaret edge) {
    final document = controller.document;
    final (offset: embedOffset, :atStart) = edge;
    final line = document.querySegmentLeafNode(embedOffset).line;
    if (line == null || !_isMediaAt(controller, embedOffset)) return null;

    // The tall caret belongs to the media edge visually. Its text input
    // belongs to the neighboring paragraph so Quill keeps the embed alone
    // on its line, even during the first IME composing run.
    var caretOffset = embedOffset;
    var textOffset = atStart ? embedOffset - 1 : embedOffset + line.length;
    final adjacent = atStart
        ? embedOffset == 0
              ? null
              : document.querySegmentLeafNode(textOffset).line
        : line.nextLine;
    final insertedParagraph = adjacent == null || noteIsPageBlockLine(adjacent);
    if (insertedParagraph) {
      final edit = Delta();
      if (atStart) {
        textOffset = embedOffset;
        caretOffset++;
        edit
          ..retain(textOffset)
          ..insert('\n');
      } else if (adjacent == null) {
        // Keep the terminal newline in range. Give the original media
        // styling to the new separator and leave a plain final paragraph.
        final attributes = line.style.toJson();
        edit
          ..retain(textOffset - 1)
          ..insert('\n', attributes);
        if (attributes != null) {
          edit.retain(1, {for (final key in attributes.keys) key: null});
        }
      } else {
        edit
          ..retain(textOffset)
          ..insert('\n');
      }
      _withoutKeyboardRequest(controller, () {
        controller.compose(
          edit,
          controller.selection,
          quill.ChangeSource.local,
        );
      });
    }
    return (
      textOffset: textOffset,
      caret: (offset: caretOffset, atStart: atStart),
      insertedParagraph: insertedParagraph,
    );
  }

  void _openLeadingBody() {
    final controller = _controller;
    if (controller == null || _readOnly) return;
    final insertedParagraph = noteStartsWithPageBlock(controller.document);
    if (insertedParagraph) {
      _withoutKeyboardRequest(controller, () {
        controller.compose(
          Delta()..insert('\n'),
          const TextSelection.collapsed(offset: 0),
          quill.ChangeSource.local,
        );
      });
    }
    _focusBodyAt(0, waitForLayout: insertedParagraph);
  }

  void _withoutKeyboardRequest(
    quill.QuillController controller,
    VoidCallback mutate,
  ) {
    final wasIgnoring = controller.ignoreFocusOnTextChange;
    controller.ignoreFocusOnTextChange = true;
    try {
      mutate();
    } finally {
      controller.ignoreFocusOnTextChange = wasIgnoring;
    }
    // This Quill path skips the raw editor's rebuild as well as its automatic
    // keyboard request. Rebuild the view so actions work before it has focus.
    if (mounted) setState(() {});
  }

  Future<void> _finish() async {
    if (_finishing || !mounted) return;
    _finishing = true;
    try {
      if (_session == null || _loadError != null) {
        await _session?.discardUnsubmitted();
        if (mounted) {
          Navigator.of(context).pop(const NoteEditorResult.unchanged());
        }
        return;
      }
      _unfocusInputs();
      // The platform finishes the composing text of a Chinese input method
      // when the keyboard closes, so the last keystroke reaches the document
      // before the newest sequence is flushed.
      await SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
      _commits.flush();
      await WidgetsBinding.instance.endOfFrame;
      await Future<void>.delayed(const Duration(milliseconds: 24));
      if (!mounted) return;
      if (!await _submitAndFlush()) {
        _finishing = false;
        return;
      }
      final session = _session;
      if (session == null) {
        _finishing = false;
        return;
      }
      final note = session.note;
      final cleared = _pendingClear && !_readOnly;
      if (cleared) await session.recycleClearedDraft();
      await session.close();
      if (!mounted) return;
      _allowPop = true;
      final result = switch (note.id) {
        null => const NoteEditorResult.unchanged(),
        _ when cleared => NoteEditorResult.deleted(note),
        _ when _didChange => NoteEditorResult.saved(note),
        _ => const NoteEditorResult.unchanged(),
      };
      Navigator.of(context).pop(result);
    } catch (error) {
      _finishing = false;
      if (mounted) {
        setState(() {
          _saveState = _SaveState.failed;
          _saveError = _describe(error);
        });
      }
    }
  }

  Future<void> _reload() async {
    final session = _session;
    final id = session?.note.id;
    if (session == null || id == null) {
      AppToast.show(context, '草稿尚未保存，无法重新载入');
      return;
    }
    try {
      await session.discardUnsubmitted();
    } catch (_) {}
    _session = null;
    await _load(noteId: id);
  }

  Future<void> _saveAsCopy() async {
    final session = _session;
    final controller = _controller;
    if (session == null || controller == null) return;
    final ops = noteOpsForSave(controller.document);
    if (ops == null) return;
    final title = _titleController.text;
    setState(() => _busy = true);
    try {
      final copy = await session.saveAsCopy(title: title, delta: ops,paperJson:await _ink.save());
      try {
        await session.discardUnsubmitted();
      } catch (_) {}
      if (!mounted) return;
      _session = copy;
      _clearedSeq = null;
      _nextSeq = copy.ackSeq + 1;
      _latestSeq = 0;
      _submittedSeq = 0;
      _saveError = null;
      _saveState = _SaveState.saved;
      _didChange = true;
      _suppressEdits = true;
      _titleController.text = copy.note.title;
      _suppressEdits = false;
      _adoptOps(copy.delta);
      AppToast.show(context, '已另存为副本');
    } catch (error) {
      if (mounted) AppToast.show(context, _describe(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // ----------------------------------------------------------------- blocks

  String _newBlockId() => CapabilityCloudSync.newTaskId();

  void _insertBlock(NoteOp block) {
    final controller = _controller;
    if (controller == null || _readOnly) return;
    if (noteIsFullWidthMedia(block)) {
      block = withNoteMediaFields(block, {'mediaAlignment': 'center'});
    }
    final document = controller.document;
    final offset = controller.selection.extentOffset.clamp(
      0,
      document.length - 1,
    );
    final line = document.querySegmentLeafNode(offset).line;
    if (line == null) return;
    final lineEnd = line.documentOffset + line.length - 1;
    final append = lineEnd == document.length - 1;
    final empty = line.length == 1;
    final keepBodyLine = line.documentOffset == 0 && noteUsesPageGutter(block);
    final splitLastLine = append && (!empty || keepBodyLine);
    final insertion = append || (empty && !keepBodyLine)
        ? lineEnd
        : lineEnd + 1;
    final delta = Delta()..retain(insertion);
    if (splitLastLine) delta.insert('\n', line.style.toJson());
    delta
      ..insert(block['insert'])
      ..insert(
        '\n',
        noteUsesPageGutter(block) ? const {'align': 'left'} : null,
      );
    _withoutKeyboardRequest(controller, () {
      controller.compose(delta, controller.selection, quill.ChangeSource.local);
      controller.updateSelection(
        TextSelection.collapsed(
          offset: (insertion + (splitLastLine ? 3 : 2)).clamp(
            0,
            controller.document.length - 1,
          ),
        ),
        quill.ChangeSource.local,
      );
    });
    _markEdited();
    _revealInsertion(
      controller,
      insertion + (splitLastLine ? 1 : 0),
      block: true,
    );
  }

  bool _allowReplacement(int index, int length, Object? value) {
    final controller = _controller;
    if (controller == null) return true;
    if (length == 0 && value is String && value.isNotEmpty) {
      // Hardware arrows can reach the embed's raw position without an edge
      // tap. Send that insertion to the same adjacent paragraph.
      final edge = _mediaEdgeAt(controller, index);
      final target = edge == null ? null : _mediaTextPosition(controller, edge);
      if (target == null) return true;
      final end = target.textOffset + value.length;
      controller.replaceText(
        target.textOffset,
        0,
        value,
        TextSelection.collapsed(offset: end),
      );
      return false;
    }
    if (value != '' || length != 1) return true;
    final selection = controller.selection;
    int? mediaOffset;
    final ops = noteOpsFromDocument(controller.document);
    var position = 0;
    for (final op in ops) {
      if (position > index) break;
      if (noteIsFullWidthMedia(op) &&
          (position == index || position + 1 == index)) {
        mediaOffset = position;
      }
      position += noteOpLength(op);
    }
    if (mediaOffset == null) return true;
    if (_selectedMedia.value == mediaOffset &&
        selection ==
            TextSelection(
              baseOffset: mediaOffset,
              extentOffset: mediaOffset + 1,
            )) {
      _deleteMedia(controller, mediaOffset, removeLine: true);
      _selectedMedia.value = null;
      return false;
    }
    if (!selection.isCollapsed || selection.extentOffset != index + 1) {
      return true;
    }
    _selectedMedia.value = mediaOffset;
    controller.updateSelection(
      TextSelection(baseOffset: mediaOffset, extentOffset: mediaOffset + 1),
      quill.ChangeSource.local,
    );
    return false;
  }

  int? _insertInline(
    NoteOp block,
    int offset, {
    bool continueAtInsertion = true,
  }) {
    final controller = _controller;
    if (controller == null || _readOnly) return null;
    final position = offset.clamp(0, controller.document.length - 1);
    final edge = _mediaEdgeAt(controller, position);
    final insertion = edge == null
        ? position
        : _mediaTextPosition(controller, edge)?.textOffset ?? position;
    final after = TextSelection.collapsed(
      offset: insertion + 1,
      affinity: TextAffinity.upstream,
    );
    _withoutKeyboardRequest(controller, () {
      controller.compose(
        Delta()
          ..retain(insertion)
          ..insert(noteProjectInlineAttachment(block)['insert']),
        controller.selection,
        quill.ChangeSource.local,
      );
      if (continueAtInsertion) {
        controller.updateSelection(after, quill.ChangeSource.local);
      }
    });
    if (continueAtInsertion) {
      _revealInsertion(controller, insertion, block: false);
    }
    return insertion + 1;
  }

  void _revealInsertion(
    NoteEditorController controller,
    int offset, {
    required bool block,
  }) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || controller != _controller || !_pageScroll.hasClients) {
        return;
      }
      final render =
          _quillKey.currentState?.editableTextKey.currentState?.renderEditor;
      final viewport = _viewportKey.currentContext?.findRenderObject();
      if (render == null ||
          !render.attached ||
          !render.hasSize ||
          viewport is! RenderBox ||
          !viewport.hasSize ||
          offset >= controller.document.length) {
        return;
      }
      final position = TextPosition(offset: offset);
      final child = block ? _renderedBlockLine(render, position) : render;
      final bounds = block
          ? Offset.zero & child.size
          : render.getLocalRectForCaret(position);
      final top = viewport
          .globalToLocal(child.localToGlobal(bounds.topLeft))
          .dy;
      final bottom = viewport
          .globalToLocal(child.localToGlobal(bounds.bottomLeft))
          .dy;
      const margin = 8.0;
      final furthestVisible = viewport.size.height - margin;
      var adjustment = 0.0;
      if (top < 0 || bottom - top > furthestVisible - margin) {
        if (top < 0 || top > margin) adjustment = top - margin;
      } else if (bottom > furthestVisible) {
        adjustment = bottom - furthestVisible;
      }
      final scroll = _pageScroll.position;
      final target = (scroll.pixels + adjustment).clamp(
        scroll.minScrollExtent,
        scroll.maxScrollExtent,
      );
      if ((target - scroll.pixels).abs() > .5) scroll.jumpTo(target);
    });
  }

  RenderBox _renderedBlockLine(quill.RenderEditor render, TextPosition at) {
    final child = render.childAtPosition(at);
    if (child is quill.RenderEditableContainerBox) {
      // Quill groups adjacent lines with the same block attributes.
      final group = child as quill.RenderEditableContainerBox;
      return group.childAtPosition(child.globalToLocalPosition(at));
    }
    return child;
  }

  ({
    quill.Line line,
    int target,
    _MediaPlacement? placement,
    _MediaDropGuide guide,
  })?
  _mediaDropAt(DragTargetDetails<NoteMediaDrag> details) {
    final controller = _controller;
    final render =
        _quillKey.currentState?.editableTextKey.currentState?.renderEditor;
    final viewport = _viewportKey.currentContext?.findRenderObject();
    final source = details.data.offset();
    final drop = details.data.pointerAt(details.offset);
    if (_readOnly ||
        controller == null ||
        source == null ||
        source < 0 ||
        source >= controller.document.length - 1 ||
        render == null ||
        !render.attached ||
        !render.hasSize ||
        viewport is! RenderBox ||
        !viewport.hasSize ||
        !(Offset.zero & viewport.size).contains(viewport.globalToLocal(drop))) {
      return null;
    }
    final doc = controller.document;
    final original = doc.querySegmentLeafNode(source).line;
    if (original == null ||
        original.documentOffset != source ||
        original.length != 2 ||
        !noteIsFullWidthMedia({'insert': original.toDelta().first.data})) {
      return null;
    }

    final gutter = noteEditorGutter(context);
    final railLeft = viewport
        .globalToLocal(render.localToGlobal(Offset(gutter, 0)))
        .dx;
    final railRight = viewport
        .globalToLocal(
          render.localToGlobal(Offset(render.size.width - gutter, 0)),
        )
        .dx;
    final railTop = viewport
        .globalToLocal(render.localToGlobal(Offset.zero))
        .dy;
    final rail = Rect.fromLTRB(
      railLeft,
      railTop.clamp(0.0, viewport.size.height),
      railRight,
      viewport.size.height,
    );
    if (rail.width <= 0) return null;
    final width = details.data.frameWidth.clamp(0.0, rail.width);
    final frameCenter = viewport
        .globalToLocal(details.data.frameCenterAt(details.offset))
        .dx;
    final centerToEdge = (rail.width - width) / 2;
    final alignment = <_MediaPlacement, double>{
      _MediaPlacement.center: rail.center.dx,
      if (centerToEdge > 1) ...{
        _MediaPlacement.left: rail.left + width / 2,
        _MediaPlacement.right: rail.right - width / 2,
      },
    };
    final nearest = alignment.entries.reduce(
      (best, entry) =>
          (entry.value - frameCenter).abs() < (best.value - frameCenter).abs()
          ? entry
          : best,
    );
    final guideX = (nearest.value - frameCenter).abs() <= 20
        ? switch (nearest.key) {
            _MediaPlacement.left => rail.left,
            _MediaPlacement.center => rail.center.dx,
            _MediaPlacement.right => rail.right,
          }
        : null;

    final localDrop = render.globalToLocal(drop);
    late final int target;
    late final double gap;
    if (localDrop.dy >= render.size.height) {
      target = doc.length;
      gap = render.size.height;
    } else {
      final over = render
          .getPositionForOffset(
            render.localToGlobal(Offset(render.size.width / 2, localDrop.dy)),
          )
          .offset
          .clamp(0, doc.length - 1);
      final line = doc.querySegmentLeafNode(over).line;
      if (line == null) return null;
      final start = line.documentOffset;
      final child = _renderedBlockLine(render, TextPosition(offset: start));
      final top = render.globalToLocal(child.localToGlobal(Offset.zero)).dy;
      final bottom = top + child.size.height;
      final after =
          localDrop.dy > (top + bottom) / 2 ||
          (start == 0 && !noteStartsWithPageBlock(doc));
      target = after ? start + line.length : start;
      gap = after ? bottom : top;
    }
    final atSource = target >= source && target <= source + original.length;
    final gapY = viewport
        .globalToLocal(render.localToGlobal(Offset(0, gap)))
        .dy;
    return (
      line: original,
      target: target,
      placement: centerToEdge > 1 ? nearest.key : null,
      guide: (rail: rail, alignX: guideX, gapY: atSource ? null : gapY),
    );
  }

  void _trackMediaDrag(DragTargetDetails<NoteMediaDrag> details) {
    _mediaDrag = details;
    _mediaDropGuide.value = _mediaDropAt(details)?.guide;
    if (!_pageScroll.hasClients) return;
    final scrollable = _pageScroll.position.context;
    if (scrollable is! ScrollableState) return;
    if (_mediaAutoScroll?.scrollable != scrollable) {
      _mediaAutoScroll?.stopAutoScroll();
      _mediaAutoScroll = EdgeDraggingAutoScroller(
        scrollable,
        velocityScalar: 12,
        onScrollViewScrolled: () {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted) return;
            if (_mediaDrag case final details?) {
              _mediaDropGuide.value = _mediaDropAt(details)?.guide;
            }
          });
        },
      );
    }
    final height = scrollable.position.viewportDimension.clamp(0.0, 72.0);
    if (height == 0) return;
    _mediaAutoScroll!.startAutoScrollIfNecessary(
      Rect.fromCenter(
        center: details.data.pointerAt(details.offset),
        width: 1,
        height: height,
      ),
    );
  }

  void _clearMediaDrag() {
    _mediaAutoScroll?.stopAutoScroll();
    _mediaDrag = null;
    _mediaDropGuide.value = null;
  }

  void _acceptMediaDrag(DragTargetDetails<NoteMediaDrag> details) {
    final drop = _mediaDropAt(details);
    _clearMediaDrag();
    final controller = _controller;
    if (drop == null || controller == null) return;
    _moveMediaLine(
      controller,
      drop.line,
      drop.target,
      placement: drop.placement,
    );
  }

  void _stepMedia(int source, bool down) {
    final controller = _controller;
    if (_readOnly || controller == null) return;
    final doc = controller.document;
    final line = doc.querySegmentLeafNode(source).line;
    if (line == null || line.documentOffset != source || line.length != 2) {
      return;
    }
    final at = down ? source + line.length : source - 1;
    if (at < 0 || at >= doc.length) return;
    final neighbor = doc.querySegmentLeafNode(at).line;
    if (neighbor == null) return;
    _moveMediaLine(
      controller,
      line,
      neighbor.documentOffset + (down ? neighbor.length : 0),
    );
  }

  void _moveMediaLine(
    quill.QuillController controller,
    quill.Line original,
    int target, {
    _MediaPlacement? placement,
  }) {
    final source = original.documentOffset;
    if (target == 0 && !noteStartsWithPageBlock(controller.document)) {
      target = controller.document.querySegmentLeafNode(0).line!.length;
    }
    final moved = [...original.toDelta().operations];
    final originalOp = {'insert': moved.first.data};
    final oldPlacement = noteOpPayload(originalOp)?['mediaAlignment'] ?? 'left';
    final alignmentChanged =
        placement != null && placement.name != oldPlacement;
    if (alignmentChanged) {
      final updated = withNoteMediaFields(originalOp, {
        'mediaAlignment': placement.name,
      });
      moved[0] = Operation.insert(updated['insert'], moved.first.attributes);
    }
    final change = Delta();
    if (target >= source && target <= source + original.length) {
      if (alignmentChanged) {
        change
          ..retain(source)
          ..push(moved.first)
          ..delete(1);
        _withoutKeyboardRequest(
          controller,
          () => controller.compose(
            change,
            controller.selection,
            quill.ChangeSource.local,
          ),
        );
      }
      return;
    }
    final end = controller.document.length - 1;
    if (target == end + 1) {
      // Quill inserts at or before its final newline. Keep all intervening
      // text as retains so annotations are carried through the move.
      final newline = controller.document
          .toDelta()
          .slice(end)
          .operations
          .single;
      change
        ..retain(source)
        ..delete(original.length)
        ..retain(end - source - original.length)
        ..insert('\n', newline.attributes)
        ..push(moved.first)
        ..retain(
          1,
          Delta.diffAttributes(newline.attributes, moved.last.attributes),
        );
    } else if (target < source) {
      change.retain(target);
      for (final op in moved) {
        change.push(op);
      }
      change
        ..retain(source - target)
        ..delete(original.length);
    } else {
      change
        ..retain(source)
        ..delete(original.length)
        ..retain(target - source - original.length);
      for (final op in moved) {
        change.push(op);
      }
    }
    final offset = target < source ? target : target - original.length;
    final selection = TextSelection.collapsed(offset: offset);
    _withoutKeyboardRequest(controller, () {
      controller.compose(change, selection, quill.ChangeSource.local);
      controller.updateSelection(selection, quill.ChangeSource.local);
    });
  }

  bool _replaceBlock(String blockId, NoteOp replacement) {
    final controller = _controller;
    if (controller == null || _readOnly) return false;
    final ops = noteOpsFromDocument(controller.document);
    final offset = noteBlockOffset(ops, blockId);
    if (offset == null) return false;
    if (controller.queryNode(offset) is! quill.Embed) return false;
    final delta = Delta()
      ..retain(offset)
      ..insert(
        inheritNoteMediaLayout(
          ops[noteBlockIndex(ops, blockId)],
          replacement,
        )['insert'],
      )
      ..delete(1);
    _withoutKeyboardRequest(
      controller,
      () => controller.compose(
        delta,
        controller.selection,
        quill.ChangeSource.local,
      ),
    );
    _markEdited();
    return true;
  }

  void _deleteMedia(
    quill.QuillController controller,
    int offset, {
    required bool removeLine,
  }) {
    final node = controller.queryNode(offset);
    if (node is! quill.Embed) return;
    final data = noteEmbed(node.value.toJson()).value;
    final layout = data is Map ? data['layout'] : null;
    final text = layout is Map && layout['text'] is String
        ? layout['text'] as String
        : '';
    final line = controller.document.querySegmentLeafNode(offset).line;
    final standalone =
        line != null && line.documentOffset == offset && line.length == 2;
    final takeNewline =
        removeLine &&
        standalone &&
        text.isEmpty &&
        offset + 2 < controller.document.length;
    final delta = Delta()..retain(offset);
    final heading = layout is Map
        ? switch (layout['textStyle']) {
            'h1' => 1,
            'h2' => 2,
            _ => null,
          }
        : null;
    if (text.isNotEmpty) {
      final lines = text.split('\n');
      for (final (index, value) in lines.indexed) {
        if (index > 0) {
          delta.insert('\n', heading == null ? null : {'header': heading});
        }
        if (value.isNotEmpty) delta.insert(value);
      }
    }
    delta.delete(takeNewline ? 2 : 1);
    if (standalone && text.isNotEmpty) {
      delta.retain(1, {'align': null, 'header': heading});
    }
    controller.compose(
      delta,
      TextSelection.collapsed(offset: offset),
      quill.ChangeSource.local,
    );
  }

  Future<void> _removeBlock(String blockId) async {
    final controller = _controller;
    if (controller == null || _readOnly) return;
    final offset = noteBlockOffset(
      noteOpsFromDocument(controller.document),
      blockId,
    );
    if (offset == null) return;
    _withoutKeyboardRequest(
      controller,
      () => _deleteMedia(controller, offset, removeLine: false),
    );
    _markEdited();
  }

  void _applyFormat(String value) {
    final controller = _controller;
    if (controller == null || _readOnly) return;
    _withoutKeyboardRequest(
      controller,
      () => formatNoteParagraphs(controller, value),
    );
  }

  Future<void> _onInsert(NoteEditorInsertAction action) async {
    if (_readOnly || _controller == null || _busy) return;
    switch (action) {
      case NoteEditorInsertAction.image:
        _insertBlock(notePlaceholderOp('image',blockId:_newBlockId()));
      case NoteEditorInsertAction.visualization:
        _insertBlock(generationBlock(_newBlockId(), 0));
      case NoteEditorInsertAction.video:
        _insertBlock(notePlaceholderOp('video', blockId: _newBlockId()));
      case NoteEditorInsertAction.audio:
        await _pickInline('audio',record:true);
      case NoteEditorInsertAction.file:
        await _pickInline('file');
      case NoteEditorInsertAction.table:
        _insertBlock(
          NoteEditorTable(List.generate(3, (_) => List.filled(3, '')), const [
            1,
            1,
            1,
          ]).toInsert(),
        );
    }
  }

  Future<void> _pickInline(String kind,{bool record=false}) async {
    final session = _session;
    final controller = _controller;
    if (session == null || controller == null || _busy) return;
    final account = CapabilityCloudSync.instance.emailSessionRevision;
    final revision = account.value;
    final selection = controller.selection;
    final document = controller.document;
    var insertion = selection.extentOffset;
    final edits = document.changes.listen((edit) {
      insertion = edit.change.transformPosition(insertion, force: false);
    });
    final hadBodyFocus = _editorFocus.hasPrimaryFocus;
    final hadKeyboard = hadBodyFocus && _keyboardInset > 0;
    final request = _bodyInputRequest;
    bool current() =>
        mounted &&
        identical(session, _session) &&
        identical(controller, _controller) &&
        revision == account.value;
    bool canRestore() =>
        current() &&
        request == _bodyInputRequest &&
        (ModalRoute.of(context)?.isCurrent ?? true);
    var inserted = false;
    File? temporaryRecording;
    setState(() => _busy = true);
    try {
      String? path;
      String name;
      if(record){
        final recording=await recordNoteAudio(context);
        if(!current()||recording==null){
          if(recording!=null)temporaryRecording=recording.file;
          return;
        }
        if(recording.file!=null){
          temporaryRecording=recording.file;
          path=temporaryRecording!.path;
          name=recording.name;
        }else{
          final picked=await FilePicker.pickFile(type:FileType.audio);
          path=picked?.path;
          name=picked?.name??'音频';
        }
      }else{
        final picked=await FilePicker.pickFile(type:FileType.any);
        path=picked?.path;
        name=picked?.name??'文件';
        if(const {'.mp3','.m4a','.wav'}.contains(p.extension(name).toLowerCase()))kind='audio';
      }
      if (path == null || !current()) return;
      final attachment = await session.importAttachment(
        File(path),
        name: name,
        kind: kind,
        mimeType: _mimeFor(name),
      );
      if (!current()) return;
      final live = controller.document;
      if (!identical(document, live)) {
        insertion = document
            .toDelta()
            .diff(live.toDelta())
            .transformPosition(insertion, force: false);
      }
      final continueAtInsertion =
          canRestore() && controller.selection == selection;
      final offset = _insertInline(
        attachmentBlock(attachment),
        insertion,
        continueAtInsertion: continueAtInsertion,
      );
      inserted = offset != null;
      if (offset != null && continueAtInsertion) {
        _focusBodyAt(
          offset,
          waitForLayout: true,
          openKeyboard: hadKeyboard,
          affinity: TextAffinity.upstream,
        );
      }
    } catch (error) {
      if (mounted) AppToast.show(context, _describe(error));
    } finally {
      unawaited(edits.cancel());
      if(temporaryRecording!=null)await discardNoteRecording(temporaryRecording);
      if (mounted) setState(() => _busy = false);
      if (!inserted &&
          hadBodyFocus &&
          canRestore() &&
          controller.selection == selection &&
          selection.isCollapsed &&
          (!_editorFocus.hasPrimaryFocus ||
              (hadKeyboard && _keyboardInset == 0))) {
        _focusBodyAt(
          selection.extentOffset,
          mediaEdge: _mediaEdge?.caret,
          waitForLayout: true,
          openKeyboard: hadKeyboard,
          affinity: selection.affinity,
        );
      }
    }
  }

  Future<void> _insertLink(
    TextSelection selection,
    quill.QuillRawEditorState editor,
  ) async {
    final controller = _controller;
    if (controller == null || _readOnly || !selection.isValid) return;
    String? selectedText() => noteSelectionQuote(
      noteOpsFromDocument(controller.document),
      selection.start,
      selection.end,
    );
    final text = selectedText();
    if (!selection.isCollapsed && (text == null || text.contains('\uFFFC'))) {
      AppToast.show(context, '选中正文文字后可以添加链接');
      return;
    }

    final render = editor.renderEditor;
    final start = render.getLocalRectForCaret(
      selection.start == selection.baseOffset
          ? selection.base
          : selection.extent,
    );
    final end = render.getLocalRectForCaret(
      selection.end == selection.extentOffset
          ? selection.extent
          : selection.base,
    );
    final local = (start.top - end.top).abs() < 1
        ? start.expandToInclude(end)
        : end;
    final overlay = Navigator.of(context).overlay?.context.findRenderObject();
    final anchor = Rect.fromPoints(
      render.localToGlobal(local.topLeft, ancestor: overlay),
      render.localToGlobal(local.bottomRight, ancestor: overlay),
    );
    final previous = controller
        .getSelectionStyle()
        .attributes[quill.Attribute.link.key]
        ?.value;
    final account = CapabilityCloudSync.instance.emailSessionRevision;
    final revision = account.value;
    editor.hideToolbar();
    _unfocusInputs();
    final uri = await showNoteEditorLinkInput(
      context: context,
      anchor: anchor,
      initial: previous is String ? previous : '',
      guard: (child) => guardPrivateAnnotationContent(revision, child),
    );
    if (!mounted ||
        !identical(controller, _controller) ||
        account.value != revision ||
        uri == null ||
        selectedText() != text) {
      return;
    }
    _unfocusInputs();
    if (selection.isCollapsed) {
      _insertInline(noteEditorLinkBlock(uri.host, uri), selection.start);
    } else {
      _withoutKeyboardRequest(
        controller,
        () => controller.formatText(
          selection.start,
          selection.end - selection.start,
          quill.LinkAttribute(uri.toString()),
        ),
      );
    }
  }

  // ------------------------------------------------------------- attachments

  Future<void> _pickAttachment(
    String blockId,
    String kind, {
    required bool fromMaterial,
  }) async {
    final session = _session;
    if (session == null || _busy) return;
    _commits.captureMedia(blockId);
    final account = CapabilityCloudSync.instance.emailSessionRevision;
    final revision = account.value;
    setState(() => _busy = true);
    try {
      NoteAttachment? attachment;
      if (fromMaterial) {
        final material = await _chooseMaterial();
        if (material == null || !mounted || revision != account.value) return;
        attachment = await session.importMaterial(
          material.id,
          kind: kind,
          mimeType: _mimeFor(material.title),
        );
      } else {
        final picked = await FilePicker.pickFile(
          type: switch (kind) {
            'image' => FileType.image,
            'video' => FileType.video,
            'audio' => FileType.audio,
            _ => FileType.any,
          },
        );
        if (picked?.path == null || !mounted || revision != account.value) {
          return;
        }
        attachment = await session.importAttachment(
          File(picked!.path!),
          name: picked.name,
          kind: kind,
          mimeType: _mimeFor(picked.name),
        );
      }
      if (!mounted || revision != account.value) return;
      _replaceBlock(blockId, attachmentBlock(attachment, blockId: blockId));
    } catch (error) {
      if (mounted) AppToast.show(context, _describe(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<LearningMaterial?> _chooseMaterial() async {
    final account = CapabilityCloudSync.instance.emailSessionRevision;
    final revision = account.value;
    final store = await LearningSpaceStore.open();
    final materials = await store.materials();
    final images = materials
        .where(
          (material) =>
              material.kind == 'file' &&
              !material.unavailable &&
              _isImageName(material.title),
        )
        .toList();
    if (!mounted || revision != account.value) return null;
    if (images.isEmpty) {
      AppToast.show(context, '资料空间里没有可用图片');
      return null;
    }
    return showModalBottomSheet<LearningMaterial>(
      context: context,
      useSafeArea: true,
      backgroundColor: Colors.white,
      builder: (sheetContext) => guardPrivateAnnotationContent(
        revision,
        SafeArea(
          child: ListView(
            shrinkWrap: true,
            children: [
              for (final material in images)
                ListTile(
                  leading: const Icon(
                    PhosphorIconsRegular.imageSquare,
                    size: 20,
                  ),
                  title: Text(material.title),
                  onTap: () => Navigator.pop(sheetContext, material),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _submitLink(String blockId, String kind, String url) async {
    _commits.captureMedia(blockId);
    final uri = Uri.tryParse(url.trim());
    if (uri == null) {
      AppToast.show(context, '链接格式无效');
      return;
    }
    try {
      final op = mediaLinkBlock(kind, uri);
      if (!_replaceBlock(blockId, op)) {
        AppToast.show(context, '目标块已不存在');
      }
    } on FormatException {
      if (mounted) AppToast.show(context, '仅支持 http 或 https 链接');
    }
  }

  Future<void> _openAttachment(String value) async {
    final uri = Uri.tryParse(value);
    if (uri != null && const {'http', 'https'}.contains(uri.scheme)) {
      if (uri.host.isEmpty || uri.userInfo.isNotEmpty) {
        AppToast.show(context, '无法打开链接');
        return;
      }
      try {
        if (await launchUrl(uri, mode: LaunchMode.externalApplication)) return;
      } catch (_) {}
      if (mounted) AppToast.show(context, '无法打开链接');
      return;
    }
    final session = _session;
    if (session == null) return;
    final account = CapabilityCloudSync.instance.emailSessionRevision;
    final revision = account.value;
    try {
      final file = await session.readAttachment(value);
      if (!mounted ||
          !identical(session, _session) ||
          revision != account.value) {
        return;
      }
      if (file == null) {
        AppToast.show(context, '附件缺失');
        return;
      }
      final attachment = session.attachments
          .where((item) => item.relativePath == value)
          .firstOrNull;
      final title = attachment?.name ?? p.basename(file.path);
      final extension = p.extension(title).toLowerCase();
      if (extension == '.pdf' || extension == '.docx') {
        final bytes = await file.readAsBytes();
        if (!mounted ||
            !identical(session, _session) ||
            revision != account.value) {
          return;
        }
        _unfocusInputs();
        await Navigator.of(context).push<void>(
          MaterialPageRoute(
            builder: (_) => guardPrivateAnnotationContent(
              revision,
              extension == '.pdf'
                  ? PdfSourceReaderPage.attachment(
                      bytes: bytes,
                      sourceName: value,
                      title: title,
                    )
                  : DocxAttachmentReaderPage(bytes: bytes, title: title),
            ),
          ),
        );
      } else {
        final result = await OpenFilex.open(file.path);
        if (result.type != ResultType.done && mounted) {
          AppToast.show(context, '无法打开附件');
        }
      }
    } catch (error) {
      if (mounted) AppToast.show(context, _describe(error));
    }
  }

  // ------------------------------------------------------------- generation

  void _setGeneration(String blockId, NoteGenerationView view) {
    if (mounted) _generations.value = {..._generations.value, blockId: view};
  }

  String _selectionForGeneration() {
    final controller = _controller;
    if (controller == null) return '';
    final selection = controller.selection;
    if (selection.isCollapsed) return '';
    final ops = noteOpsFromDocument(controller.document);
    return noteSelectionQuote(ops, selection.start, selection.end) ?? '';
  }

  Future<void> _generate(String blockId, String kind, String prompt) async {
    final session = _session;
    final controller = _controller;
    if (session == null || controller == null || _busy) return;
    if (prompt.trim().isEmpty) return;
    _commits.captureMedia(blockId);
    final ops = noteOpsFromDocument(controller.document);
    final index = noteBlockIndex(ops, blockId);
    if (index < 0) {
      AppToast.show(context, '目标块已不存在');
      return;
    }
    final payload = noteOpPayload(ops[index]);
    final revision = noteOpBlockRevision(ops[index]) ?? 0;
    final needsRewrite =
        noteOpKey(ops[index]) != 'pi_note_interactive' ||
        payload?['prompt'] != prompt ||
        (payload?['kind'] ?? 'visualization') != kind;
    if (needsRewrite &&
        !_replaceBlock(
          blockId,
          generationBlock(
            blockId,
            revision,
            kind: kind,
            prompt: prompt,
            relativePath: payload?['relativePath'] as String?,
            title: payload?['title'] as String?,
            summary: payload?['summary'] as String?,
          ),
        )) {
      return;
    }
    final selection = _selectionForGeneration();
    if (!await _submitAndFlush()) return;
    final noteId = session.note.id;
    if (noteId == null) {
      if (mounted) AppToast.show(context, '请先保存笔记再生成');
      return;
    }
    setState(() => _busy = true);
    try {
      final operationId = await NoteGenerationService.instance.startGeneration(
        noteId,
        blockId: blockId,
        blockRevision: revision,
        prompt: prompt,
        kind: kind,
        selection: selection,
      );
      if (!mounted) return;
      _setGeneration(
        blockId,
        NoteGenerationView(
          phase: NoteGenerationPhase.running,
          operationId: operationId,
        ),
      );
      unawaited(_observe(noteId, blockId, operationId));
    } catch (error) {
      if (!mounted) return;
      final message = _describeGeneration(error);
      _setGeneration(
        blockId,
        NoteGenerationView(phase: NoteGenerationPhase.failed, message: message),
      );
      AppToast.show(context, message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _observe(int noteId, String blockId, String operationId) async {
    try {
      final note = await NoteGenerationService.instance.observeGeneration(
        noteId,
        operationId,
      );
      final session = _session;
      if (!mounted ||
          session == null ||
          session.note.id != noteId ||
          _generations.value[blockId]?.operationId != operationId) {
        return;
      }
      if (!await _submitAndFlush() ||
          !identical(_session, session) ||
          _generations.value[blockId]?.operationId != operationId) {
        return;
      }
      // Keep the cleared editor and its original revision. A result written
      // in the meantime must trigger the conflict check on exit.
      if (_pendingClear) {
        _setGeneration(blockId, const NoteGenerationView());
        return;
      }
      if (session.baseRevision.compareTo(note.updatedAt) < 0) {
        session.acceptDocument(note);
      }
      _didChange = true;
      _adoptOps(session.delta);
      _setGeneration(blockId, const NoteGenerationView());
    } catch (error) {
      if (!mounted ||
          _session?.note.id != noteId ||
          _generations.value[blockId]?.operationId != operationId) {
        return;
      }
      _setGeneration(
        blockId,
        NoteGenerationView(
          phase: NoteGenerationPhase.failed,
          message: _describeGeneration(error),
        ),
      );
    }
  }

  Future<void> _cancelGeneration(String blockId) async {
    final session = _session;
    final state = _generations.value[blockId];
    final operationId = state?.operationId;
    final noteId = session?.note.id;
    if (session == null || operationId == null || noteId == null) return;
    try {
      await NoteGenerationService.instance.cancelGeneration(
        noteId,
        operationId,
      );
      if (!mounted) return;
      _setGeneration(
        blockId,
        const NoteGenerationView(phase: NoteGenerationPhase.cancelled),
      );
    } catch (error) {
      if (mounted) AppToast.show(context, _describeGeneration(error));
    }
  }

  Future<void> _resumeGenerations() async {
    final session = _session;
    final noteId = session?.note.id;
    if (session == null || noteId == null) return;
    try {
      final operations = await NoteGenerationService.instance.operations(
        noteId,
      );
      if (!mounted || !identical(session, _session)) return;
      for (final operation in operations) {
        if (operation['status'] != 'running') continue;
        final blockId = operation['block_id'] as String? ?? '';
        final operationId = operation['operation_id'] as String? ?? '';
        if (blockId.isEmpty || operationId.isEmpty) continue;
        _setGeneration(
          blockId,
          NoteGenerationView(
            phase: NoteGenerationPhase.running,
            operationId: operationId,
          ),
        );
        unawaited(_observe(noteId, blockId, operationId));
      }
    } catch (_) {
      // The note stays editable; the block keeps its prompt for a retry.
    }
  }

  // ---------------------------------------------------------------- history

  Future<void> _openHistory(BuildContext anchor) async {
    final session = _session;
    final account = CapabilityCloudSync.instance.emailSessionRevision;
    final revision = account.value;
    if (session == null ||
        !await _submitAndFlush() ||
        !mounted ||
        !anchor.mounted ||
        revision != account.value) {
      return;
    }
    final id = session.note.id;
    await showNoteEditorHistory(
      anchor: anchor,
      guard: (child) => guardPrivateAnnotationContent(revision, child),
      currentUpdatedAt: session.note.updatedAt,
      load: () => id == null
          ? Future.value(const <NoteBodyVersion>[])
          : _db.queryNoteBodyVersions(id),
      preview: (version) => _db.previewNoteBodyVersion(id!, version.id),
      buildPreview: (note) =>
          NoteDocumentView(note: note, host: _blockHost(true)),
      restore: (version) => _restoreVersion(version.id),
    );
  }

  Future<bool> _restoreVersion(int versionId) async {
    final session = _session;
    if (session == null ||
        session.note.id == null ||
        !await _submitAndFlush()) {
      return false;
    }
    try {
      final restored = await session.restoreVersion(
        versionId,
        throughSeq: _submittedSeq,
      );
      if (!mounted) return false;
      _latestSeq = _submittedSeq;
      _clearedSeq = null;
      _didChange = true;
      _suppressEdits = true;
      _resetPaper(restored);
      _titleController.text = restored.title;
      _suppressEdits = false;
      _adoptOps(session.delta);

      setState(() {});
      return true;
    } catch (error) {
      if (mounted) AppToast.show(context, _describe(error));
      return false;
    }
  }

  // ------------------------------------------------------------------ share

  Future<bool?> _share({bool Function()? approved,String? revision}) async {
    final session = _session;
    if (session == null || _busy) return false;
    if (!await _submitAndFlush()) return false;
    final note = session.note;
    if (!mounted || (revision!=null && note.updatedAt!=revision) ||
        approved?.call() == false) {
      return false;
    }
    if (note.id == null || _pendingClear) {
      AppToast.show(context, '空白笔记无法分享');
      return false;
    }
    setState(() => _busy = true);
    try {
      final seq=_latestSeq;
      final size=MediaQuery.sizeOf(context);
      await WidgetsBinding.instance.endOfFrame;
      if(!mounted)return false;
      final surface=_printRoot.currentContext?.findRenderObject();
      bool stable()=>mounted&&approved?.call()!=false&&seq==_latestSeq&&identical(_session,session)&&
          session.note.updatedAt==note.updatedAt&&MediaQuery.sizeOf(context)==size;
      final pdf = await exportNotePdf(note.id!, revision:note.updatedAt,
        printed:surface is NotePrintSurface&&!_legacyReadOnly?(ratio)=>surface.pages(
          heightPerWidth:ratio,figures:_ink.anchors.bounds(surface),current:stable):null);
      try {
        if (!mounted||!stable()||ModalRoute.of(context)?.isCurrent!=true) return false;
        final anchor =
            (_shareAnchor.currentContext??context).findRenderObject() as RenderBox?;
        final result=await SharePlus.instance.share(
          ShareParams(
            sharePositionOrigin:
                anchor != null && anchor.attached && anchor.hasSize
                ? anchor.localToGlobal(Offset.zero) & anchor.size
                : null,
            files: [
              XFile(pdf.file.path, mimeType: pdf.mimeType, name: pdf.name),
            ],
            subject: note.title.trim().isEmpty ? '未命名笔记' : note.title.trim(),
          ),
        );
        return result.status==ShareResultStatus.dismissed?null:true;
      } finally {
        final directory = pdf.file.parent;
        if (await directory.exists()) {
          await directory.delete(recursive: true);
        }
      }
    } catch (error) {
      if (mounted) AppToast.show(context, _describe(error));
      return false;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _trash() async {
    final session = _session;
    if (session == null || _busy || _finishing) return;
    _unfocusInputs();
    if (!await _submitAndFlush() || !mounted) return;
    final note = session.note;
    if (note.id == null) {
      AppToast.show(context, '空白笔记未保存，无需移入回收站');
      return;
    }
    if (!await confirmNoteRecycle(context) || !mounted || _finishing) return;
    _finishing = true;
    try {
      await _db.softDelete(note.id!);
      await session.discardUnsubmitted();
      if (!mounted) return;
      _allowPop = true;
      Navigator.of(context).pop(NoteEditorResult.deleted(note));
    } catch (error) {
      _finishing = false;
      if (mounted) AppToast.show(context, _describe(error));
    }
  }

  Future<void> _move() async {
    final session = _session;
    final account = CapabilityCloudSync.instance.emailSessionRevision;
    final revision = account.value;
    if (session == null || !await _submitAndFlush() || !mounted) return;
    final id = session.note.id;
    if (_pendingClear || (id == null && widget.taskId == null)) {
      AppToast.show(context, '保存笔记后才能移动');
      return;
    }
    try {
      final notebooks = await _db.queryNotebooks(
        taskId: id == null ? widget.taskId : null,
      );
      if (mounted && notebooks.isEmpty) {
        AppToast.show(context, '首次保存时会创建同名笔记本');
        return;
      }
      if (!mounted ||
          !identical(session, _session) ||
          revision != account.value) {
        return;
      }
      final target = await showModalBottomSheet<int>(
        context: context,
        useSafeArea: true,
        builder: (sheet) => guardPrivateAnnotationContent(
          revision,
          SafeArea(
            child: ListView(
              shrinkWrap: true,
              children: [
                for (final notebook in notebooks)
                  if (notebook.id != null)
                    ListTile(
                      title: Text(notebook.name),
                      selected: notebook.id == session.note.notebookId,
                      onTap: () => Navigator.pop(sheet, notebook.id),
                    ),
              ],
            ),
          ),
        ),
      );
      if (target == null ||
          target == session.note.notebookId ||
          !mounted ||
          !identical(session, _session) ||
          revision != account.value ||
          !await _submitAndFlush()) {
        return;
      }
      final savedId = session.note.id;
      if (savedId == null) {
        session.note = session.note.copyWith(notebookId: target);
      } else {
        final moved = await _db.moveNoteToNotebook(
          savedId,
          target,
          writingTaskId: widget.taskId,
        );
        if (!mounted || !identical(session, _session)) return;
        session.acceptDocument(moved);
      }
      await _loadPlaceName(session);
      if (!mounted) return;
      setState(() => _didChange = true);
    } catch (error) {
      if (mounted) AppToast.show(context, _describe(error));
    }
  }

  Future<void> _onMore(NoteEditorMoreAction action) async {
    if (_editorActive)await _doneEditing();
    if (!mounted||_drawing||_busy)return;
    switch (action) {
      case NoteEditorMoreAction.history:
        await _openHistory(_shareAnchor.currentContext??context);
      case NoteEditorMoreAction.share:
        await _share();
      case NoteEditorMoreAction.move:
        await _move();
      case NoteEditorMoreAction.trash:
        await _trash();
    }
  }

  void _onLaunchUrl(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null) return;
    if (uri.scheme == 'note') {
      final id = int.tryParse(uri.host.isEmpty ? uri.path : uri.host);
      if (id != null) unawaited(_openLinkedNote(id));
      return;
    }
    unawaited(_openAttachment(url));
  }

  Future<void> _openLinkedNote(int id) async {
    try {
      if (!await _submitAndFlush()) return;
      final revision = CapabilityCloudSync.instance.emailSessionRevision.value;
      final note = await _db.getNoteById(id);
      if (!mounted ||
          revision != CapabilityCloudSync.instance.emailSessionRevision.value) {
        return;
      }
      if (note == null || !canOpenNoteEditor(note)) {
        AppToast.show(context, '该笔记使用专用详情页');
        return;
      }
      await Navigator.of(context).push<NoteEditorResult>(
        MaterialPageRoute(
          builder: (_) => guardPrivateAnnotationContent(
            revision,
            NoteEditorPage(
              noteId: id,
              browserPreferences: widget.browserPreferences,
            ),
          ),
        ),
      );
    } catch (error) {
      if (mounted) AppToast.show(context, _describe(error));
    }
  }

  // ---------------------------------------------------------------- helpers

  bool _isImageName(String name) => const {
    '.png',
    '.jpg',
    '.jpeg',
    '.webp',
    '.gif',
  }.contains(p.extension(name).toLowerCase());

  String? _mimeFor(String name) => switch (p.extension(name).toLowerCase()) {
    '.png' => 'image/png',
    '.jpg' || '.jpeg' => 'image/jpeg',
    '.webp' => 'image/webp',
    '.gif' => 'image/gif',
    '.mp4' => 'video/mp4',
    '.mov' => 'video/quicktime',
    '.webm' => 'video/webm',
    '.mp3' => 'audio/mpeg',
    '.m4a' => 'audio/mp4',
    '.wav' => 'audio/wav',
    '.pdf' => 'application/pdf',
    '.txt' => 'text/plain',
    '.md' => 'text/markdown',
    _ => null,
  };

  String _describe(Object error) {
    if (error is StateError) {
      final message = error.message;
      if (message.contains('已被修改')) {
        return _pendingClear
            ? '笔记已被其他会话修改，请重新载入'
            : '笔记已被其他会话修改，请重新载入或另存';
      }
      if (message.contains('账号')) return '账号已切换，请重新打开笔记';
      if (message.contains('序号')) return '保存序号已过期，请重试';
      return message;
    }
    if (error is FormatException) return error.message;
    if (error is FileSystemException) return '本机存储写入失败，请检查空间后重试';
    return '操作失败，请重试';
  }

  String _describeGeneration(Object error) {
    if (error is StateError) {
      final message = error.message;
      if (message.contains('技能') || message.contains('笔记插件')) {
        return '请在「我的」的「官方内置」中检查创建可视化是否已启用';
      }
      if (message.contains('会话')) return '当前没有可用的生成服务会话';
      if (message.contains('账号')) return '账号已切换，请重新生成';
      return message;
    }
    if (error is FormatException) return '生成结果无法解析，请重试';
    if (error is TimeoutException) return '生成超时，请重试';
    return '生成失败，请检查网络后重试';
  }

  // ------------------------------------------------------------------- build

  Widget _errorBar() {
    final message = _saveError;
    if (message == null) return const SizedBox.shrink();
    final conflict = message.contains('其他会话');
    return Container(
      width: double.infinity,
      color: const Color(0xFFF4F4F4),
      padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
      child: Row(
        children: [
          Expanded(
            child: Text(
              message,
              style: const TextStyle(fontSize: 13, color: noteEditorInk),
            ),
          ),
          Flexible(
            child: Wrap(
              alignment: WrapAlignment.end,
              children: [
                NoteEditorTextButton(label: '重试', onPressed: _retry),
                if (conflict) ...[
                  NoteEditorTextButton(label: '重新载入', onPressed: _reload),
                  if (!_pendingClear)
                    NoteEditorTextButton(label: '另存', onPressed: _saveAsCopy),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  void _blankTap() {
    if(_panel!=null)setState(()=>_panel=null);
    _endSelection();
  }

  void _canvasPointerDown(PointerDownEvent _) {
    if(_panel!=null)setState(()=>_panel=null);
    final focus = FocusManager.instance.primaryFocus;
    final focusContext = focus?.context;
    final embeddedInput =
        focus != _titleFocus &&
        focusContext?.findAncestorStateOfType<_NoteEditorPageState>() == this &&
        focusContext?.findAncestorStateOfType<EditableTextState>() != null;
    _wasBlockActiveAtTap =
        embeddedInput ||
        _selectedGrids.isNotEmpty ||
        _selectedMediaFrames.isNotEmpty ||
        _selectedMedia.value != null;
    _wasEditingAtBlankTap =
        _keyboardInset > 0 ||
        _wasBlockActiveAtTap ||
        _editorFocus.hasFocus ||
        _titleFocus.hasFocus;
  }

  bool _contentTap(Offset globalPosition) {
    if (!_wasBlockActiveAtTap) return false;
    final controller = _controller;
    final render =
        _quillKey.currentState?.editableTextKey.currentState?.renderEditor;
    if (controller == null || render == null || !render.attached) return false;
    if (noteHitsBodyText(render, controller.document, globalPosition)) {
      return false;
    }
    _blankTap();
    return true;
  }

  void _trailingBlankTap() {
    final controller = _controller;
    if (_wasEditingAtBlankTap || controller == null || _readOnly) {
      _blankTap();
    } else {
      _focusBodyAt(controller.document.length - 1);
    }
  }

  Widget _selectionMenu(
    BuildContext context,
    quill.QuillRawEditorState editor,
  ) {
    final controller = _controller!;
    return NoteEditorSelectionMenu(
      editor: editor,
      controller: controller,
      onCopy: () => editor.copySelection(SelectionChangedCause.toolbar),
      onLink: (selection) {
        unawaited(_insertLink(selection, editor));
      },
    );
  }

  Widget _body() {
    final controller = _controller;
    final session = _session;
    if (controller == null || session == null) return const SizedBox.shrink();
    final canvas = NoteEditorCanvas(
      titleHistory:_titleHistory,printRoot:_printRoot,
      paper:_ink.displayPaper,anchors:_ink.anchors,drawing:_drawing,
      minimumPaperHeight:_ink.minHeight(MediaQuery.sizeOf(context).width),
      pageOverlay:_ink.overlay(drawing:_drawing,onResolved:(){if(mounted)setState((){});}),
      editorKey: _quillKey,
      controller: controller,
      focusNode: _editorFocus,
      pageScrollController: _pageScroll,
      host: _blockHost(_readOnly),
      titleController: _titleController,
      titleFocusNode: _titleFocus,
      readOnly: _readOnly,
      richReadOnly: !_legacyReadOnly && !_editorEnabled,
      readOnlyText: _session?.note.content ?? '',
      onLaunchUrl: _onLaunchUrl,
      contextMenuBuilder: _readOnly ? null : _selectionMenu,
      onContentTap: _contentTap,
      onBodyTap: _clearMediaEdge,
      onBlank: _blankTap,
      onTrailingBlank: _trailingBlankTap,
      onLeadingBody: _openLeadingBody,
    );
    return _readOnly
        ? canvas
        : DragTarget<NoteMediaDrag>(
            key: _viewportKey,
            hitTestBehavior: HitTestBehavior.opaque,
            onMove: _trackMediaDrag,
            onLeave: (_) => _clearMediaDrag(),
            onAcceptWithDetails: _acceptMediaDrag,
            builder: (_, _, _) => Stack(
              fit: StackFit.expand,
              children: [
                Listener(onPointerDown: _canvasPointerDown, child: canvas),
                Positioned.fill(
                  child: IgnorePointer(
                    child: ValueListenableBuilder<_MediaDropGuide?>(
                      valueListenable: _mediaDropGuide,
                      builder: (_, guide, _) {
                        if (guide == null) return const SizedBox.shrink();
                        final (rail: rail, alignX: alignX, gapY: gapY) =
                            guide;
                        return Stack(
                          children: [
                            if (alignX != null)
                              Positioned(
                                left: alignX,
                                top: rail.top,
                                bottom: 0,
                                width: 1,
                                child: ColoredBox(
                                  key: const ValueKey(
                                    'media-alignment-guide',
                                  ),
                                  color: noteEditorSelection.withValues(
                                    alpha: .28,
                                  ),
                                ),
                              ),
                            if (gapY != null)
                              Positioned(
                                left: rail.left,
                                top: gapY,
                                width: rail.width,
                                height: 2,
                                child: const ColoredBox(
                                  key: ValueKey('media-insertion-guide'),
                                  color: noteEditorSelection,
                                ),
                              ),
                          ],
                        );
                      },
                    ),
                  ),
                ),
              ],
            ),
          );
  }

  Widget _accessibleEditor(Widget child) {
    final available = !_readOnly && !_busy && !_loading && _controller != null;
    // Keep the same actions available with a hardware keyboard and no IME.
    // Avoid Quill's own single-modifier formatting and caret shortcuts.
    final actions = <(LogicalKeyboardKey, String, VoidCallback)>[
      if (available && !_drawing) ...[
        if(_penEnabled)(LogicalKeyboardKey.digit1, '在笔记上绘图', _drawOnPage),
        if (_sideEditor == null && _cell==null && !_titleTarget)
          (LogicalKeyboardKey.digit2, '切换清单',
              () => _applyFormat(_activeFormat == 'check' ? 'plain' : 'check')),
        (LogicalKeyboardKey.digit3, '编辑格式', () => _togglePanel(NotePanel.format)),
        if (_sideEditor == null && _cell==null)
          (LogicalKeyboardKey.digit4, '添加内容', () => _togglePanel(NotePanel.add)),
      ],
      if (available && _editorActive)
        (LogicalKeyboardKey.enter, '完成编辑', () => unawaited(_doneEditing())),
    ];
    return CallbackShortcuts(
      bindings: {
        for (final item in actions)
          for (final mac in [false,true])
            SingleActivator(item.$1,control:!mac,meta:mac,alt:true,includeRepeats:false):item.$3,
      },
      child: Semantics(
        explicitChildNodes:true,
        customSemanticsActions:{
          for(final item in actions)CustomSemanticsAction(label:item.$2):item.$3,
        },
        child:child,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return PopScope<NoteEditorResult>(
      canPop: _allowPop,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        _backFromEditor();
      },
      child: _accessibleEditor(Scaffold(
        backgroundColor: Colors.white,
        body: SafeArea(
          child: Column(
            children: [
              _navigation(),
              if (!_editorEnabled && _session != null)
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton.icon(
                    key: _shareAnchor,
                    onPressed: _busy ? null : _share,
                    icon: const Icon(Icons.ios_share, size: 18),
                    label: const Text('导出 PDF'),
                  ),
                ),
              _errorBar(),
              Expanded(
                child: _loading
                    ? const _NoteEditorPlaceholder()
                    : _loadError != null
                    ? Center(
                        child: NoteEditorTextButton(
                          label: _loadError!,
                          onPressed: () => unawaited(
                            _load(
                              noteId: widget.noteId,
                              draftKey: widget.draftKey,
                            ),
                          ),
                        ),
                      )
                    : Stack(fit:StackFit.expand,children:[
                        AbsorbPointer(absorbing:_busy,child:_body()),
                        if(_drawing)_ink.tools.paperControls(),
                      ]),
              ),
              if(!_readOnly && !_drawing && _controller!=null && !_loading &&
                 (_panel!=null || _textRange || (_titleRange&&_titleFocus.hasFocus) || (_editorActive &&
                    MediaQuery.viewInsetsOf(context).bottom>0)))
                _bottomTools(),
            ],
          ),
        ),
      )),
    );
  }
}

/// Static skeleton shown while the session opens; no animation, no focus.
class _NoteEditorPlaceholder extends StatelessWidget {
  const _NoteEditorPlaceholder();

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(24, 12, 24, 24),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(width: 220, height: 30, color: const Color(0xFFF2F2F2)),
        const SizedBox(height: 12),
        Container(width: 140, height: 14, color: const Color(0xFFF2F2F2)),
        const SizedBox(height: 28),
        for (final width in const [double.infinity, double.infinity, 220.0])
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Container(
              width: width,
              height: 14,
              color: const Color(0xFFF2F2F2),
            ),
          ),
      ],
    ),
  );
}
