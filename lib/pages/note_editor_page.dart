import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/gestures.dart'
    show
        PointerDeviceKind,
        kDoubleTapSlop,
        kDoubleTapTimeout,
        kLongPressTimeout,
        kTouchSlop;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_quill/flutter_quill.dart' as quill;
import 'package:flutter_quill/quill_delta.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:audioplayers/audioplayers.dart';
import 'package:file_picker/file_picker.dart';
import 'package:image_picker/image_picker.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../config/agent_surface_theme.dart';
import '../config/notebook_theme.dart';
import '../features/capabilities/data/capability_cloud_sync.dart';
import '../models/note.dart';
import '../models/note_attachment.dart';
import '../models/chat_note_capture.dart';
import '../models/note_editor_result.dart';
import '../models/notebook.dart';
import '../services/database_service.dart';
import '../services/learning_notes_service.dart';
import '../services/note_actions.dart';
import '../services/note_editor_ai.dart';
import '../services/speech_recognition_service.dart';
import '../widgets/app_toast.dart';
import '../widgets/companion_note_origin.dart';
import '../widgets/message_selection_action_card.dart';
import '../widgets/notebook_cover.dart';
import '../widgets/note_editor_controls.dart';
import '../widgets/note_editor_history.dart';
import '../widgets/note_editor_table.dart';
import '../widgets/note_editor_thread.dart';
import '../widgets/note_editor_visualization.dart';

class NoteEditorPage extends StatefulWidget {
  const NoteEditorPage({
    super.key,
    required this.notebookId,
    this.existingNote,
    this.bookId,
    this.bookName = '',
    this.autoNotebookBookId,
    this.chatSource,
  });

  final int? notebookId;
  final int? autoNotebookBookId;
  final Note? existingNote;
  final int? bookId;
  final String bookName;
  final ChatNoteSourceRecord? chatSource;

  /// The shared note editor is always presented with the confirmed compact
  /// header and toolbar. The former standalone editor variant was retired.
  final bool isBottomSheet = true;

  @override
  State<NoteEditorPage> createState() => _NoteEditorPageState();
}

enum _SaveState { pending, saved, saving, failed }

class _NoteEditorPageState extends State<NoteEditorPage>
    with WidgetsBindingObserver {
  final _db = DatabaseService();
  final _picker = ImagePicker();
  final _speechService = SpeechRecognitionService.instance;
  final _inlineAudioPlayer = AudioPlayer();
  final _titleController = TextEditingController();
  final _titleFocus = FocusNode();
  final _editorFocus = FocusNode();
  final GlobalKey<quill.EditorState> _quillEditorKey =
      GlobalKey<quill.EditorState>();
  final _editorScroll = ScrollController();
  final _pageScroll = ScrollController();
  final _composer = TextEditingController();
  final _insertComposer = TextEditingController();
  final _composerFocus = FocusNode();
  bool _editing = false;
  bool _inputFocusedOnCanvasDown = false;
  int? _armedBlockOffset;
  TextSelection? _longPressWord;
  final _inlineAttachmentPathsSeen = <String>{};
  NoteEditorPanelKind? _insertPanel;
  NoteEditorPanelKind? _lastInsertKind;
  bool _panelPrompt = false;
  bool _panelBusy = false;
  bool _dictatingPrompt = false;
  int? _panelOffset;
  TextSelection? _threadRange;
  NoteEditorThread? _thread;
  bool _threadOpen = false;
  NoteEditingAgent? _noteAgent;
  List<NoteBodyVersion>? _historyVersions;
  String? _historyError;
  bool _historyLoading = false;
  bool _historyRestoring = false;
  int _historyRequest = 0;
  final _emailSessionRevision =
      CapabilityCloudSync.instance.emailSessionRevision;
  late final int _initialAccountRevision = _emailSessionRevision.value;
  bool _privateNoteUnavailable = false;

  late quill.QuillController _quillController;
  late int? _notebookId;
  Notebook? _selectedNotebook;
  String _notebookBookTitle = '';
  Note? _note;
  String? _learningNotesBaseline;
  List<Notebook> _notebooks = const [];
  Timer? _saveTimer;
  Future<Note?>? _pendingSave;
  Timer? _chatSourcePromptTimer;
  Timer? _chatSourceDoubleTapTimer;
  StreamSubscription<PlayerState>? _inlineAudioStateSubscription;
  StreamSubscription<Duration>? _inlineAudioPositionSubscription;
  StreamSubscription<Duration>? _inlineAudioDurationSubscription;
  String _lastSavedSignature = '';
  String _lastObservedSignature = '';
  String _initialBodySignature = '';
  String _sourcePhotoPath = '';
  String _sourceType = 'text_note';
  List<NoteAttachment> _attachments = const [];
  final List<NoteAttachment> _pendingAttachments = [];
  TextSelection? _mediaInsertionSelection;
  String? _activeInlineAudioPath;
  PlayerState _inlineAudioState = PlayerState.stopped;
  Duration _inlineAudioPosition = Duration.zero;
  Duration _inlineAudioDuration = Duration.zero;
  ChatNoteSourceRecord? _pendingChatSource;
  _SaveState _saveState = _SaveState.saved;
  bool get _nightMode =>
      MediaQuery.platformBrightnessOf(context) == Brightness.dark;
  bool _allowPop = false;
  bool _finishInProgress = false;
  bool _didChange = false;
  double _lastKeyboardInset = 0;
  bool _initialChatSourcePromptPending = false;
  bool _allowDoubleTapChatSourcePrompt = false;
  bool _chatSourcePromptRequested = false;
  bool _chatSourcePromptShowing = false;
  bool _chatSourceDoubleTapPending = false;
  bool _chatSourcePromptWaitingForKeyboard = false;
  int? _chatSourcePromptInsertionOffset;
  int? _activeEditorPointer;
  Duration? _activeEditorPointerDownAt;
  Offset? _activeEditorPointerDownPosition;
  Duration? _lastEditorTapUpAt;
  Offset? _lastEditorTapPosition;
  TextSelection? _lastObservedEditorSelection;

  int? get _bookId {
    if (_note != null) return _note!.bookId;
    if (_selectedNotebook != null) return _selectedNotebook!.bookId;
    return widget.autoNotebookBookId ?? widget.bookId;
  }

  String get _bookName => _bookId == null
      ? ''
      : _note?.bookName ??
            (_notebookBookTitle.isNotEmpty
                ? _notebookBookTitle
                : widget.bookName);

  Color get _background => widget.isBottomSheet && !_nightMode
      ? Colors.white
      : _nightMode
      ? NotebookTheme.nightBackground
      : NotebookTheme.lightBackground;
  Color get _surface => widget.isBottomSheet && !_nightMode
      ? Colors.white
      : _nightMode
      ? NotebookTheme.nightSurface
      : NotebookTheme.lightSurface;
  Color get _ink => widget.isBottomSheet && !_nightMode
      ? const Color(0xFF202124)
      : _nightMode
      ? NotebookTheme.nightInk
      : NotebookTheme.lightInk;
  Color get _muted => widget.isBottomSheet && !_nightMode
      ? const Color(0xFF555B62)
      : _nightMode
      ? NotebookTheme.nightMuted
      : NotebookTheme.lightMuted;
  Color get _divider => widget.isBottomSheet && !_nightMode
      ? const Color(0xFFE6E8EB)
      : _nightMode
      ? NotebookTheme.nightDivider
      : NotebookTheme.lightDivider;
  Color get _accent => widget.isBottomSheet && !_nightMode
      ? const Color(0xFF202124)
      : _nightMode
      ? NotebookTheme.nightAccent
      : NotebookTheme.accent;

  @override
  void initState() {
    super.initState();
    _emailSessionRevision.addListener(_handleEditorAccountChange);
    if (widget.existingNote?.privateAccountScope.isNotEmpty == true) {
      _privateNoteUnavailable = true;
      final revision = _initialAccountRevision;
      unawaited(_checkPrivateNoteAccess(revision));
    }
    WidgetsBinding.instance.addObserver(this);
    _lastKeyboardInset = _currentKeyboardInset;
    _note = widget.existingNote;
    _learningNotesBaseline = _note?.updatedAt;
    LearningNotesService.instance.beginEditing(_note?.id);
    _notebookId = widget.existingNote?.notebookId ?? widget.notebookId;
    _sourcePhotoPath = widget.existingNote?.sourcePhotoPath.isNotEmpty == true
        ? widget.existingNote!.sourcePhotoPath
        : widget.existingNote?.photoPath ?? '';
    _sourceType = widget.existingNote?.sourceType ?? 'text_note';
    _titleController.text = widget.existingNote?.title ?? '';
    _pendingChatSource = widget.chatSource;
    _initialChatSourcePromptPending =
        widget.isBottomSheet &&
        (widget.chatSource?.sourceText.trim().isNotEmpty ?? false);
    final initialDocument = _initialDocument(widget.existingNote);
    _quillController = quill.QuillController(
      document: initialDocument,
      selection: const TextSelection.collapsed(offset: 0),
      onSelectionChanged: _onEditorSelectionChanged,
      onReplaceText: _beforeEditorReplaceText,
    );
    _inlineAttachmentPathsSeen.addAll(_inlineAttachmentPaths());
    _lastObservedEditorSelection = _quillController.selection;
    _initialBodySignature = jsonEncode(
      _quillController.document.toDelta().toJson(),
    );
    _lastSavedSignature = _signature();
    _lastObservedSignature = _lastSavedSignature;
    _titleController.addListener(_onContentChanged);
    _quillController.addListener(_onContentChanged);
    _inlineAudioStateSubscription = _inlineAudioPlayer.onPlayerStateChanged
        .listen((playerState) {
          if (!mounted) return;
          setState(() {
            _inlineAudioState = playerState;
            if (playerState == PlayerState.completed) {
              _activeInlineAudioPath = null;
              _inlineAudioPosition = Duration.zero;
            }
          });
        });
    _inlineAudioPositionSubscription = _inlineAudioPlayer.onPositionChanged
        .listen((position) {
          if (mounted) setState(() => _inlineAudioPosition = position);
        });
    _inlineAudioDurationSubscription = _inlineAudioPlayer.onDurationChanged
        .listen((duration) {
          if (mounted) setState(() => _inlineAudioDuration = duration);
        });
    _titleFocus.addListener(_onChatInputFocusChanged);
    _editorFocus.addListener(_onChatInputFocusChanged);
    _loadNotebookContext();
    unawaited(_loadNoteAttachments());
    if (_note == null || widget.chatSource != null) {
      _saveState = _SaveState.pending;
    }
  }

  Future<void> _checkPrivateNoteAccess(int revision) async {
    final scope = await DatabaseService.currentPrivateNoteScope();
    if (!mounted || revision != _emailSessionRevision.value) return;
    if (scope != widget.existingNote?.privateAccountScope) {
      _closePrivateNoteOnSessionChange();
      return;
    }
    setState(() => _privateNoteUnavailable = false);
  }

  void _closePrivateNoteOnSessionChange() {
    if (!mounted) return;
    _saveTimer?.cancel();
    setState(() => _privateNoteUnavailable = true);
    unawaited(_inlineAudioPlayer.stop());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final route = ModalRoute.of(context);
      if (route?.isActive == true) Navigator.of(context).removeRoute(route!);
    });
  }

  void _handleEditorAccountChange() {
    if (!mounted) return;
    _noteAgent?.dispose();
    _noteAgent = null;
    _composer.clear();
    _insertComposer.clear();
    setState(() {
      _thread = null;
      _threadRange = null;
      _panelBusy = false;
      _historyRequest++;
      _historyVersions = null;
      _historyLoading = false;
    });
    _dismissCanvasPanel();
    if (widget.existingNote?.privateAccountScope.isNotEmpty == true) {
      _closePrivateNoteOnSessionChange();
    }
  }

  void _onEditorSelectionChanged(TextSelection selection) {
    if (selection != _lastObservedEditorSelection &&
        (_caretEmbed(selection) != null ||
            _caretEmbed(_lastObservedEditorSelection) != null)) {
      setState(() {});
    }
    final block = _armedBlockOffset;
    if (block != null && !_isBlockSelection(selection, block)) {
      _armedBlockOffset = null;
    }
    if (!widget.isBottomSheet || selection.isCollapsed) return;
    _quillController.skipRequestKeyboard = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _quillController.selection != selection) return;
      _quillController.skipRequestKeyboard = false;
      if (!_editorFocus.hasFocus) return;
      final editor = _quillEditorKey.currentState;
      if (_armedBlockOffset != null) {
        editor?.hideToolbar(false);
        editor?.selectionOverlay?.setHandlesVisible(false);
        editor?.selectionOverlay?.hideHandles();
      } else if (_longPressWord == null) {
        editor?.showToolbar();
      }
    });
  }

  static bool _isBlockSelection(TextSelection selection, int offset) =>
      selection.start == offset && selection.end == offset + 1;

  Object? _editorUnit(Delta delta, int offset) {
    if (offset < 0) return null;
    final unit = delta.slice(offset, offset + 1);
    return unit.isEmpty ? null : unit.first.data;
  }

  bool _beforeEditorReplaceText(int index, int length, Object? data) {
    if (length == 0 || data != '' || !_editorFocus.hasFocus) return true;
    final controller = _quillController;
    final selection = controller.selection;
    if (!selection.isValid) return true;
    final delta = controller.document.toDelta();
    final target = _editorUnit(delta, index);
    if (_isBlockSelection(selection, index) &&
        target is Map &&
        (length == 1 ||
            (length == 2 && _editorUnit(delta, index + 1) == '\n'))) {
      _deleteEmbeddedBlock(index, delta);
      return false;
    }
    if (!selection.isCollapsed || length != 1) return true;
    var offset = index;
    if (target == '\n') {
      if (index == selection.extentOffset - 1) {
        offset = index - 1;
      } else if (index == selection.extentOffset) {
        offset = index + 1;
      }
    }
    if (_editorUnit(delta, offset) is! Map) return true;
    _armedBlockOffset = offset;
    _withoutEditorKeyboardRequest(() {
      controller.updateSelection(
        TextSelection(baseOffset: offset, extentOffset: offset + 1),
        quill.ChangeSource.local,
      );
    });
    return false;
  }

  void _deleteEmbeddedBlock(int index, Delta delta) {
    final controller = _quillController;
    _armedBlockOffset = null;
    final ownsLine =
        (index == 0 || _editorUnit(delta, index - 1) == '\n') &&
        _editorUnit(delta, index + 1) == '\n';
    final deleteLength = ownsLine && index + 1 < controller.document.length - 1
        ? 2
        : 1;
    _withoutEditorKeyboardRequest(() {
      controller.compose(
        Delta()
          ..retain(index)
          ..delete(deleteLength),
        controller.selection,
        quill.ChangeSource.local,
      );
      controller.updateSelection(
        TextSelection.collapsed(offset: index),
        quill.ChangeSource.local,
      );
    });
  }

  void _withoutEditorKeyboardRequest(VoidCallback change) {
    final controller = _quillController;
    final ignoring = controller.ignoreFocusOnTextChange;
    controller.ignoreFocusOnTextChange = true;
    try {
      change();
    } finally {
      controller.ignoreFocusOnTextChange = ignoring;
    }
  }

  TextSelection? _wordAt(Offset globalPosition) {
    final render = _quillEditorKey.currentState?.renderEditor;
    if (render == null) return null;
    final position = render.getPositionForOffset(globalPosition);
    final line = _quillController.document
        .querySegmentLeafNode(position.offset)
        .line;
    if (line == null) return null;
    final text = line.toPlainText();
    final local = position.offset - line.documentOffset;
    final word = render.getWordBoundary(position);
    final start = word.start - line.documentOffset;
    final end = word.end - line.documentOffset;
    if (start >= 0 && end > start && end <= text.length) {
      final value = text.substring(start, end);
      if (value.trim().isNotEmpty && !value.contains('\uFFFC')) {
        return TextSelection(baseOffset: word.start, extentOffset: word.end);
      }
    }
    var offset = 0;
    TextSelection? previous;
    for (final character in text.characters) {
      final next = offset + character.length;
      if (character != '\uFFFC' && character.trim().isNotEmpty) {
        final range = TextSelection(
          baseOffset: line.documentOffset + offset,
          extentOffset: line.documentOffset + next,
        );
        if (local < next) return range;
        previous = range;
      }
      offset = next;
    }
    return previous;
  }

  bool _beginBodyLongPress(LongPressStartDetails details) {
    final word = _wordAt(details.globalPosition);
    if (word == null) return true;
    _dismissChatSourcePromptForOtherAction();
    _longPressWord = word;
    if (!_editorFocus.hasFocus) {
      _editorFocus.requestFocus();
      _editorFocus.consumeKeyboardToken();
    }
    _updateLongPressSelection(word);
    return true;
  }

  bool _extendBodyLongPress(LongPressMoveUpdateDetails details) {
    final start = _longPressWord;
    if (start == null) return true;
    if (details.offsetFromOrigin.distance <= kTouchSlop) {
      _updateLongPressSelection(start);
      return true;
    }
    final word = _wordAt(details.globalPosition);
    if (word == null) return true;
    final backward = word.start < start.start;
    _updateLongPressSelection(
      TextSelection(
        baseOffset: backward ? start.end : start.start,
        extentOffset: backward ? word.start : max(start.end, word.end),
      ),
    );
    return true;
  }

  void _updateLongPressSelection(TextSelection selection) {
    if (_quillController.selection == selection) return;
    _withoutEditorKeyboardRequest(() {
      _quillController.updateSelection(selection, quill.ChangeSource.local);
    });
  }

  bool _finishBodyLongPress() {
    if (_longPressWord == null) return true;
    _longPressWord = null;
    _quillController.onSelectionCompleted?.call();
    final binding = WidgetsBinding.instance;
    binding.addPostFrameCallback((_) {
      if (!mounted ||
          !_editorFocus.hasFocus ||
          _quillController.selection.isCollapsed) {
        return;
      }
      _quillEditorKey.currentState?.showToolbar();
    });
    binding.ensureVisualUpdate();
    return true;
  }

  Future<void> _loadNoteAttachments() async {
    final noteId = _note?.id;
    if (noteId == null) return;
    try {
      final attachments = await _db.queryNoteAttachments(noteId);
      if (!mounted) return;
      setState(() => _attachments = attachments);
      if (!_didChange && _pendingSave == null) {
        _lastSavedSignature = _signature();
        _lastObservedSignature = _lastSavedSignature;
      }
    } catch (_) {
      if (mounted) AppToast.show(context, '附件读取失败，请重新打开笔记');
    }
  }

  @override
  void didChangeMetrics() {
    if (!mounted) return;
    final keyboardInset = _currentKeyboardInset;
    final keyboardWasVisible = _lastKeyboardInset > 0;
    _lastKeyboardInset = keyboardInset;
    if (keyboardInset > 0) {
      _showChatNoteToolbarIfNeeded();
    }
    if (keyboardWasVisible && keyboardInset <= 0) {
      if (_composerFocus.hasFocus && _activeComposer.text.isEmpty) {
        _composerFocus.unfocus();
      }
      if (_titleFocus.hasFocus && _titleController.text.isEmpty) {
        _titleFocus.unfocus();
      }
      if (_editorFocus.hasFocus && !_hasBodyContent()) {
        _editorFocus.unfocus();
      }
    }
  }

  double get _currentKeyboardInset {
    final views = WidgetsBinding.instance.platformDispatcher.views;
    if (views.isEmpty) return 0;
    final view = views.first;
    return view.viewInsets.bottom / view.devicePixelRatio;
  }

  quill.Document _initialDocument(Note? note) {
    final delta = note?.contentDelta.trim() ?? '';
    late quill.Document document;
    if (delta.isNotEmpty) {
      try {
        final decoded = jsonDecode(delta);
        if (decoded is List<dynamic>) {
          document = quill.Document.fromJson(decoded);
        } else {
          document = _plainTextDocument(note?.content ?? '');
        }
      } catch (_) {
        // 兼容旧版本纯文本笔记。
        document = _plainTextDocument(note?.content ?? '');
      }
    } else {
      document = _plainTextDocument(note?.content ?? '');
    }
    return document;
  }

  void _onChatInputFocusChanged() {
    if (!mounted) return;
    if (_armedBlockOffset case final offset? when !_editorFocus.hasFocus) {
      _armedBlockOffset = null;
      _withoutEditorKeyboardRequest(() {
        _quillController.updateSelection(
          TextSelection.collapsed(offset: offset),
          quill.ChangeSource.local,
        );
      });
    }
    setState(() {
      if (_titleFocus.hasFocus || _editorFocus.hasFocus) _editing = true;
    });
    if (_editorFocus.hasFocus) {
      _showChatNoteToolbarIfNeeded();
    } else if (_chatSourcePromptShowing ||
        _chatSourcePromptRequested ||
        _chatSourcePromptWaitingForKeyboard) {
      _dismissChatSourcePromptForOtherAction();
    }
  }

  bool get _hasChatSourceText =>
      widget.chatSource?.sourceText.trim().isNotEmpty ?? false;

  bool get _canShowChatSourceActions =>
      widget.isBottomSheet &&
      _editorFocus.hasFocus &&
      MediaQuery.viewInsetsOf(context).bottom > 0 &&
      _hasChatSourceText;

  void _showChatNoteToolbarIfNeeded() {
    if ((!_initialChatSourcePromptPending &&
            !_chatSourcePromptWaitingForKeyboard) ||
        !_editorFocus.hasFocus ||
        _currentKeyboardInset <= 0 ||
        !_hasChatSourceText) {
      return;
    }
    _chatSourcePromptTimer?.cancel();
    // Wait until the IME inset stops changing so the caret toolbar is built
    // against the final keyboard layout.
    _chatSourcePromptTimer = Timer(const Duration(milliseconds: 180), () {
      if (!mounted ||
          (!_initialChatSourcePromptPending &&
              !_chatSourcePromptWaitingForKeyboard) ||
          !_editorFocus.hasFocus ||
          _currentKeyboardInset <= 0) {
        return;
      }
      if (!_canShowChatSourceActions) {
        _showChatNoteToolbarIfNeeded();
        return;
      }
      if (_activeEditorPointer != null) {
        _showChatNoteToolbarIfNeeded();
        return;
      }

      final editorState = _quillEditorKey.currentState;
      if (editorState == null) {
        _showChatNoteToolbarIfNeeded();
        return;
      }
      if (_initialChatSourcePromptPending &&
          editorState.selectionOverlay?.toolbar != null) {
        // A native selection menu already owns the editor overlay.
        _initialChatSourcePromptPending = false;
        _allowDoubleTapChatSourcePrompt = true;
        return;
      }

      _initialChatSourcePromptPending = false;
      if (_chatSourcePromptWaitingForKeyboard) {
        final overlay = editorState.selectionOverlay;
        if (overlay?.toolbar != null) overlay!.hideToolbar();
      } else {
        _chatSourcePromptInsertionOffset =
            _quillController.selection.extentOffset;
      }
      _chatSourcePromptWaitingForKeyboard = false;
      _chatSourcePromptRequested = true;
      _lastEditorTapUpAt = null;
      _lastEditorTapPosition = null;
      if (!editorState.showToolbar()) {
        _chatSourcePromptRequested = false;
        _allowDoubleTapChatSourcePrompt = true;
      }
    });
  }

  Widget _buildChatNoteContextMenu(
    BuildContext context,
    quill.QuillRawEditorState editorState,
  ) {
    final selection = _quillController.selection;
    if (selection.isValid && !selection.isCollapsed) {
      if (_armedBlockOffset != null) return const SizedBox.shrink();
      return _buildSelectionToolbar(editorState, selection);
    }
    if (_chatSourceDoubleTapPending || _chatSourcePromptWaitingForKeyboard) {
      return const SizedBox.shrink();
    }
    if (!_canShowChatSourceActions || !_chatSourcePromptRequested) {
      return const SizedBox.shrink();
    }

    final insertionOffset =
        _chatSourcePromptInsertionOffset ??
        _quillController.selection.extentOffset;
    final caretRect = editorState.renderEditor.getLocalRectForCaret(
      TextPosition(offset: insertionOffset),
    );
    final caretGlobalTop = editorState.renderEditor.localToGlobal(
      caretRect.topLeft,
    );
    final caretGlobalBottom = editorState.renderEditor.localToGlobal(
      caretRect.bottomLeft,
    );
    _chatSourcePromptShowing = true;
    return TextSelectionToolbar(
      anchorAbove: caretGlobalTop,
      anchorBelow: caretGlobalBottom,
      toolbarBuilder: (context, child) => child,
      children: [
        MessageSelectionActionCard(
          primaryLabel: '插入笔记',
          primaryAsset: 'assets/images/home_reply_note.svg',
          onPrimaryAction: () {
            editorState.hideToolbar();
            _chatSourcePromptShowing = false;
            _chatSourcePromptRequested = false;
            _chatSourceDoubleTapPending = false;
            _chatSourcePromptWaitingForKeyboard = false;
            _allowDoubleTapChatSourcePrompt = false;
            _initialChatSourcePromptPending = false;
            final offset =
                (_chatSourcePromptInsertionOffset ??
                        _quillController.selection.extentOffset)
                    .clamp(0, _quillController.document.length - 1);
            _quillController.updateSelection(
              TextSelection.collapsed(offset: offset),
              quill.ChangeSource.local,
            );
            _insertChatSource();
          },
        ),
      ],
    );
  }

  Widget _buildSelectionToolbar(
    quill.QuillRawEditorState editorState,
    TextSelection selection,
  ) {
    final render = editorState.renderEditor;
    final first = render.getLocalRectForCaret(
      TextPosition(offset: selection.start),
    );
    final last = render.getLocalRectForCaret(
      TextPosition(offset: selection.end),
    );
    final start = render.localToGlobal(first.topLeft);
    final end = render.localToGlobal(last.bottomRight);
    final centerX = (start.dx + end.dx) / 2;
    final style = _quillController.getSelectionStyle();
    NoteEditorAction format(
      IconData icon,
      String label,
      quill.Attribute<dynamic> attribute,
    ) {
      return NoteEditorAction(
        icon: icon,
        label: label,
        showLabel: false,
        onPressed: () {
          _toggleAttribute(attribute);
          editorState.hideToolbar();
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && !_quillController.selection.isCollapsed) {
              editorState.showToolbar();
            }
          });
        },
      );
    }

    return TextSelectionToolbar(
      anchorAbove: Offset(
        centerX,
        start.dy + (MediaQuery.sizeOf(context).width >= 600 ? 11 : -4),
      ),
      anchorBelow: Offset(centerX, end.dy + 4),
      toolbarBuilder: (_, child) => child,
      children: [
        TextFieldTapRegion(
          child: Theme(
            data: noteEditorInteractionTheme(
              agentSurfaceTheme(
                context,
                brightness: _nightMode ? Brightness.dark : Brightness.light,
              ),
            ),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: min(520, MediaQuery.sizeOf(context).width - 16),
              ),
              child: MessageSelectionActionSurface(
                dark: _nightMode,
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (MediaQuery.sizeOf(context).width < 510)
                        NoteEditorAction(
                          label: '问 π',
                          onPressed: () => _openThread(selection),
                        ),
                      format(PhosphorIcons.textB, '加粗', quill.Attribute.bold),
                      format(
                        PhosphorIcons.textItalic,
                        '斜体',
                        quill.Attribute.italic,
                      ),
                      format(
                        PhosphorIcons.textUnderline,
                        '下划线',
                        quill.Attribute.underline,
                      ),
                      format(
                        PhosphorIcons.textStrikethrough,
                        '删除线',
                        quill.Attribute.strikeThrough,
                      ),
                      format(
                        PhosphorIcons.code,
                        '行内代码',
                        quill.Attribute.inlineCode,
                      ),
                      NoteEditorAction(
                        icon: PhosphorIcons.linkSimple,
                        label: '添加链接',
                        showLabel: false,
                        onPressed: () =>
                            unawaited(_editSelectionLink(selection)),
                      ),
                      NoteEditorAction(
                        icon: PhosphorIcons.copy,
                        label: '复制',
                        showLabel: false,
                        onPressed: () async {
                          final plain = _quillController.document
                              .toDelta()
                              .slice(selection.start, selection.end)
                              .toJson()
                              .map((entry) => entry['insert'])
                              .whereType<String>()
                              .join();
                          await Clipboard.setData(ClipboardData(text: plain));
                          if (mounted) {
                            editorState.hideToolbar();
                            AppToast.show(context, '已复制');
                          }
                        },
                      ),
                      NoteEditorAction(
                        label: switch (style.attributes['header']?.value) {
                          1 => '标题 1',
                          2 => '标题 2',
                          3 => '标题 3',
                          _ => '正文',
                        },
                        showCaret: true,
                        onShowMenu: (anchor) =>
                            _showSelectionBlockMenu(anchor, selection),
                      ),
                      if (MediaQuery.sizeOf(context).width >= 510)
                        NoteEditorAction(
                          label: '问 π',
                          onPressed: () => _openThread(selection),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Future<void> _showSelectionBlockMenu(
    BuildContext anchor,
    TextSelection selection,
  ) async {
    final style = _quillController.getSelectionStyle().attributes;
    final active = switch (style['header']?.value) {
      1 => 1,
      2 => 2,
      3 => 3,
      _ => switch (style['list']?.value) {
        'bullet' => 4,
        'ordered' => 5,
        _ => style.containsKey(quill.Attribute.blockQuote.key) ? 6 : 0,
      },
    };
    final value = await showNoteEditorBlockMenu(anchor, active: active);
    if (!mounted ||
        value == null ||
        selection.end >= _quillController.document.length) {
      return;
    }
    _withoutEditorKeyboardRequest(() {
      if (_quillController.selection != selection) {
        _quillController.updateSelection(selection, quill.ChangeSource.local);
      }
      _applyBlock(switch (value) {
        1 => quill.Attribute.h1,
        2 => quill.Attribute.h2,
        3 => quill.Attribute.h3,
        4 => quill.Attribute.ul,
        5 => quill.Attribute.ol,
        6 => quill.Attribute.blockQuote,
        _ => null,
      });
    });
  }

  Future<void> _editSelectionLink(TextSelection range) async {
    final controller = TextEditingController(
      text:
          _quillController.getSelectionStyle().attributes['link']?.value
              as String?,
    );
    try {
      final link = await showDialog<String>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('添加链接'),
          content: TextField(
            controller: controller,
            keyboardType: TextInputType.url,
            decoration: const InputDecoration(labelText: '链接地址'),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('取消'),
            ),
            TextButton(
              onPressed: () =>
                  Navigator.pop(dialogContext, controller.text.trim()),
              child: const Text('完成'),
            ),
          ],
        ),
      );
      if (!mounted || link == null) return;
      final uri = Uri.tryParse(link);
      if (link.isNotEmpty &&
          (uri == null ||
              uri.host.isEmpty ||
              !['http', 'https'].contains(uri.scheme) ||
              uri.userInfo.isNotEmpty)) {
        AppToast.show(context, '请输入有效的 HTTP 或 HTTPS 链接');
        return;
      }
      _quillController.formatText(
        range.start,
        range.end - range.start,
        quill.LinkAttribute(link.isEmpty ? null : link),
      );
    } finally {
      controller.dispose();
    }
  }

  void _closeChatSourcePrompt() {
    _chatSourcePromptTimer?.cancel();
    _chatSourceDoubleTapTimer?.cancel();
    final ownsToolbar =
        _chatSourcePromptRequested ||
        _chatSourcePromptShowing ||
        _chatSourceDoubleTapPending ||
        _chatSourcePromptWaitingForKeyboard;
    if (ownsToolbar) {
      final overlay = _quillEditorKey.currentState?.selectionOverlay;
      if (overlay?.toolbar != null) overlay!.hideToolbar();
    }
    _chatSourcePromptRequested = false;
    _chatSourceDoubleTapPending = false;
    _chatSourcePromptWaitingForKeyboard = false;
    _chatSourcePromptShowing = false;
  }

  void _dismissChatSourcePromptForOtherAction({bool preserveTap = false}) {
    if (!_hasChatSourceText) return;
    final initialOpportunityPassed =
        _initialChatSourcePromptPending &&
        _editorFocus.hasFocus &&
        _currentKeyboardInset > 0;
    final promptWasVisible =
        _chatSourcePromptRequested ||
        _chatSourcePromptShowing ||
        _chatSourcePromptWaitingForKeyboard;
    if (initialOpportunityPassed || promptWasVisible) {
      _initialChatSourcePromptPending = false;
      _allowDoubleTapChatSourcePrompt = true;
    }
    _closeChatSourcePrompt();
    if (!preserveTap) {
      _lastEditorTapUpAt = null;
      _lastEditorTapPosition = null;
    }
  }

  void _handleChatNoteEditorPointerDown(PointerDownEvent event) {
    if (!widget.isBottomSheet || !_hasChatSourceText) return;
    if (event.kind != PointerDeviceKind.touch &&
        event.kind != PointerDeviceKind.stylus) {
      _dismissChatSourcePromptForOtherAction();
      return;
    }

    _dismissChatSourcePromptForOtherAction(preserveTap: true);
    final elapsed = _lastEditorTapUpAt == null
        ? null
        : event.timeStamp - _lastEditorTapUpAt!;
    final isDoubleTap =
        _allowDoubleTapChatSourcePrompt &&
        elapsed != null &&
        elapsed > Duration.zero &&
        elapsed <= kDoubleTapTimeout &&
        _lastEditorTapPosition != null &&
        (event.position - _lastEditorTapPosition!).distance <= kDoubleTapSlop;

    _lastEditorTapUpAt = null;
    _lastEditorTapPosition = null;
    _activeEditorPointer = event.pointer;
    _activeEditorPointerDownAt = event.timeStamp;
    _activeEditorPointerDownPosition = event.position;
    if (!isDoubleTap) {
      _chatSourcePromptRequested = false;
      _chatSourcePromptWaitingForKeyboard = false;
      return;
    }

    final renderEditor = _quillEditorKey.currentState?.renderEditor;
    if (renderEditor == null) return;
    final textPosition = renderEditor.getPositionForOffset(event.position);
    _chatSourcePromptInsertionOffset = textPosition.offset.clamp(
      0,
      _quillController.document.length - 1,
    );
    _chatSourceDoubleTapPending = true;
    _chatSourcePromptRequested = false;
    _chatSourcePromptWaitingForKeyboard = false;
    _chatSourceDoubleTapTimer?.cancel();
    _chatSourceDoubleTapTimer = Timer(kLongPressTimeout, () {
      if (_activeEditorPointer != event.pointer ||
          !_chatSourceDoubleTapPending) {
        return;
      }
      _chatSourceDoubleTapPending = false;
      final overlay = _quillEditorKey.currentState?.selectionOverlay;
      if (overlay?.toolbar != null) overlay!.hideToolbar();
    });
  }

  void _handleChatNoteEditorPointerMove(PointerMoveEvent event) {
    if (_activeEditorPointer != event.pointer ||
        !_chatSourceDoubleTapPending ||
        _activeEditorPointerDownPosition == null) {
      return;
    }
    if ((event.position - _activeEditorPointerDownPosition!).distance >
        kTouchSlop) {
      _chatSourceDoubleTapTimer?.cancel();
      _chatSourceDoubleTapPending = false;
      final overlay = _quillEditorKey.currentState?.selectionOverlay;
      if (overlay?.toolbar != null) overlay!.hideToolbar();
    }
  }

  void _handleChatNoteEditorPointerUp(PointerUpEvent event) {
    if (_activeEditorPointer != event.pointer) return;
    final downAt = _activeEditorPointerDownAt;
    final downPosition = _activeEditorPointerDownPosition;
    final heldFor = downAt == null
        ? kLongPressTimeout
        : event.timeStamp - downAt;
    final stayedNearStart =
        downPosition != null &&
        (event.position - downPosition).distance <= kTouchSlop;
    final shouldShowDoubleTapPrompt =
        _chatSourceDoubleTapPending &&
        heldFor < kLongPressTimeout &&
        stayedNearStart;

    _activeEditorPointer = null;
    _activeEditorPointerDownAt = null;
    _activeEditorPointerDownPosition = null;
    _chatSourceDoubleTapTimer?.cancel();
    if (shouldShowDoubleTapPrompt) {
      _chatSourceDoubleTapPending = false;
      final overlay = _quillEditorKey.currentState?.selectionOverlay;
      if (overlay?.toolbar != null) overlay!.hideToolbar();
      _chatSourcePromptRequested = true;
      if (!_canShowChatSourceActions) {
        _chatSourcePromptRequested = false;
        _chatSourcePromptWaitingForKeyboard = true;
        _showChatNoteToolbarIfNeeded();
      } else {
        // Let Quill finish this pointer sequence before replacing its menu.
        Timer.run(() {
          if (!mounted || !_chatSourcePromptRequested) return;
          if (!_canShowChatSourceActions) {
            _chatSourcePromptRequested = false;
            _chatSourcePromptWaitingForKeyboard = true;
            _showChatNoteToolbarIfNeeded();
            return;
          }
          final editorState = _quillEditorKey.currentState;
          if (editorState == null) {
            _chatSourcePromptRequested = false;
            _chatSourcePromptWaitingForKeyboard = true;
            _showChatNoteToolbarIfNeeded();
          } else if (editorState.selectionOverlay?.toolbar == null &&
              !editorState.showToolbar()) {
            _chatSourcePromptRequested = false;
            _chatSourcePromptWaitingForKeyboard = true;
            _showChatNoteToolbarIfNeeded();
          }
        });
      }
      return;
    }

    if (_chatSourceDoubleTapPending || heldFor >= kLongPressTimeout) {
      if (_chatSourceDoubleTapPending) {
        final overlay = _quillEditorKey.currentState?.selectionOverlay;
        if (overlay?.toolbar != null) overlay!.hideToolbar();
      }
      _chatSourceDoubleTapPending = false;
      _lastEditorTapUpAt = null;
      _lastEditorTapPosition = null;
      if (heldFor >= kLongPressTimeout) {
        _dismissChatSourcePromptForOtherAction();
      }
    } else if (heldFor < kLongPressTimeout && stayedNearStart) {
      _lastEditorTapUpAt = event.timeStamp;
      _lastEditorTapPosition = event.position;
    }
    if (_initialChatSourcePromptPending) _showChatNoteToolbarIfNeeded();
  }

  void _handleChatNoteEditorPointerCancel(PointerCancelEvent event) {
    if (_activeEditorPointer != event.pointer) return;
    if (_chatSourceDoubleTapPending) {
      final overlay = _quillEditorKey.currentState?.selectionOverlay;
      if (overlay?.toolbar != null) overlay!.hideToolbar();
    }
    _activeEditorPointer = null;
    _activeEditorPointerDownAt = null;
    _activeEditorPointerDownPosition = null;
    _chatSourceDoubleTapTimer?.cancel();
    _chatSourceDoubleTapPending = false;
    _chatSourcePromptRequested = false;
    _chatSourcePromptWaitingForKeyboard = false;
    _lastEditorTapUpAt = null;
    _lastEditorTapPosition = null;
  }

  void _unfocusEditorInputs() {
    _dismissChatSourcePromptForOtherAction();
    _titleFocus.unfocus();
    _editorFocus.unfocus();
    FocusScope.of(context).unfocus();
  }

  void _hideKeyboardForBack() {
    if (_composerFocus.hasFocus) {
      SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
      if (_activeComposer.text.isEmpty) _composerFocus.unfocus();
      return;
    }
    if (_editorFocus.hasFocus && !_quillController.selection.isCollapsed) {
      SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
      return;
    }
    _unfocusEditorInputs();
  }

  void _handleEditorSurfaceTap() {
    if (_threadOpen || _insertPanel != null) {
      _dismissCanvasPanel();
      return;
    }

    final hadFocus =
        _inputFocusedOnCanvasDown ||
        _editorFocus.hasFocus ||
        _titleFocus.hasFocus;
    if (hadFocus) {
      _unfocusEditorInputs();
      return;
    }
    final endOffset = _quillController.document.length - 1;
    _quillController.updateSelection(
      TextSelection.collapsed(offset: endOffset),
      quill.ChangeSource.local,
    );
    _editorFocus.requestFocus();
  }

  Future<void> _runChatEditorTool(Future<void> Function() action) async {
    if (!mounted) return;
    _unfocusEditorInputs();
    _composerFocus.unfocus();
    await action();
  }

  void _invokeChatEditorTool(Future<void> Function() action) {
    unawaited(_runChatEditorTool(action));
  }

  quill.Document _plainTextDocument(String text) {
    return quill.Document.fromJson([
      {
        'insert': text.isEmpty
            ? '\n'
            : text.endsWith('\n')
            ? text
            : '$text\n',
      },
    ]);
  }

  Future<void> _loadNotebookContext() async {
    try {
      final notebookId = _notebookId;
      final notebooks = await _db.queryNotebooks();
      final selected = notebooks.where((item) => item.id == notebookId);
      final bookId = selected.isNotEmpty
          ? selected.first.bookId
          : widget.autoNotebookBookId;
      String title = '';
      if (bookId != null) {
        final db = await _db.database;
        final books = await db.query(
          'books',
          columns: ['title'],
          where: 'id = ?',
          whereArgs: [bookId],
          limit: 1,
        );
        if (books.isNotEmpty) title = books.first['title'] as String? ?? '';
      }
      if (!mounted) return;
      if (_notebookId != notebookId) return;
      setState(() {
        _notebooks = notebooks;
        if (selected.isNotEmpty) _selectedNotebook = selected.first;
        _notebookBookTitle = title;
      });
    } catch (error) {
      if (mounted) AppToast.show(context, '笔记本信息加载失败');
    }
  }

  void _onContentChanged() {
    if (!mounted) return;
    final selection = _quillController.selection;
    final selectionChanged = selection != _lastObservedEditorSelection;
    _lastObservedEditorSelection = selection;
    final signature = _signature();
    final guideActive =
        _chatSourcePromptRequested ||
        _chatSourcePromptShowing ||
        _chatSourcePromptWaitingForKeyboard;
    if (selectionChanged && _editorFocus.hasFocus && guideActive) {
      _dismissChatSourcePromptForOtherAction();
    }
    if (signature == _lastObservedSignature) {
      return;
    }
    _lastObservedSignature = signature;
    _inlineAttachmentPathsSeen.addAll(_inlineAttachmentPaths());
    if (_editorFocus.hasFocus &&
        _currentKeyboardInset > 0 &&
        (_initialChatSourcePromptPending ||
            _chatSourcePromptShowing ||
            _chatSourcePromptWaitingForKeyboard)) {
      _dismissChatSourcePromptForOtherAction();
    }
    if (signature == _lastSavedSignature) return;
    _didChange = true;
    _saveTimer?.cancel();
    setState(() => _saveState = _SaveState.saving);
    if (!_historyRestoring) {
      _saveTimer = Timer(const Duration(milliseconds: 620), _save);
    }
  }

  String _plainText() {
    final value = _quillController.document.toPlainText().replaceAll(
      '\uFFFC',
      '',
    );
    return value.endsWith('\n') ? value.substring(0, value.length - 1) : value;
  }

  bool _hasBodyContent() {
    if (_plainText().trim().isNotEmpty) return true;
    return _quillController.document.toDelta().toJson().any((operation) {
      return operation['insert'] is! String;
    });
  }

  bool get _isEmptyChatNote {
    if (!widget.isBottomSheet ||
        _titleController.text.trim().isNotEmpty ||
        _sourcePhotoPath.trim().isNotEmpty ||
        _nonInlineAttachments.isNotEmpty ||
        _hasBodyContent()) {
      return false;
    }

    final note = _note;
    if (note == null) return true;
    if (note.type != 'text' ||
        note.photoPath.trim().isNotEmpty ||
        note.originalPhotoPath.trim().isNotEmpty ||
        note.pdfPath.trim().isNotEmpty ||
        (note.annotationsJson?.trim().isNotEmpty ?? false)) {
      return false;
    }

    final currentBodySignature = jsonEncode(
      _quillController.document.toDelta().toJson(),
    );
    return note.content.trim().isEmpty ||
        currentBodySignature != _initialBodySignature;
  }

  String _signature() {
    return jsonEncode({
      'title': _titleController.text.trim(),
      'delta': _quillController.document.toDelta().toJson(),
      'notebook': _notebookId,
      'source': _sourceType,
      'photo': _sourcePhotoPath,
      'book': _bookId,
      'attachments': [
        ..._attachments.map((item) => item.relativePath),
        ..._pendingAttachments.map((item) => item.relativePath),
      ],
    });
  }

  Future<Note?> _save({bool force = false}) {
    final pending = _pendingSave;
    if (pending != null) return pending;
    final save = _saveOnce(force: force);
    _pendingSave = save;
    return save.whenComplete(() {
      if (identical(_pendingSave, save)) _pendingSave = null;
    });
  }

  Future<Note?> _saveOnce({required bool force}) async {
    _saveTimer?.cancel();
    final title = _titleController.text.trim();
    final content = _plainText().trim();
    final delta = _quillController.document.toDelta().toJson();
    final signature = jsonEncode({
      'title': title,
      'delta': delta,
      'notebook': _notebookId,
      'source': _sourceType,
      'photo': _sourcePhotoPath,
      'book': _bookId,
      'attachments': [
        ..._attachments.map((item) => item.relativePath),
        ..._pendingAttachments.map((item) => item.relativePath),
      ],
    });
    if (!force && signature == _lastSavedSignature) {
      if (mounted && _saveState != _SaveState.saved) {
        setState(() => _saveState = _SaveState.saved);
      }
      return _note;
    }
    if (_note == null &&
        title.isEmpty &&
        content.isEmpty &&
        _sourcePhotoPath.isEmpty &&
        _nonInlineAttachments.isEmpty &&
        !_hasBodyContent()) {
      if (mounted) setState(() => _saveState = _SaveState.saved);
      _lastSavedSignature = signature;
      return null;
    }

    if (mounted) setState(() => _saveState = _SaveState.saving);
    final now = DateTime.now().toIso8601String();
    final safeTitle = title.length > 40 ? title.substring(0, 40) : title;
    final value =
        (_note ??
                Note(
                  notebookId: _notebookId,
                  bookId: _bookId,
                  bookName: _bookName,
                  type: 'text',
                  createdAt: now,
                  updatedAt: now,
                ))
            .copyWith(
              notebookId: _notebookId,
              bookId: _bookId,
              bookName: _bookName,
              title: safeTitle,
              content: content,
              contentDelta: jsonEncode(delta),
              sourceType: _sourceType,
              sourcePhotoPath: _sourcePhotoPath,
              updatedAt: now,
            );
    try {
      final attachmentsToSave = List<NoteAttachment>.of(_pendingAttachments);
      final inlinePathsToMark = {
        for (final item in _attachments)
          if (!item.isInline &&
              _inlineAttachmentPathsSeen.contains(item.relativePath))
            item.relativePath,
      };
      final result = await _db.saveNoteEditorSnapshot(
        value,
        source: _pendingChatSource,
        newAttachments: attachmentsToSave,
        inlineAttachmentPaths: inlinePathsToMark,
        autoNotebookBookId: widget.autoNotebookBookId,
        supplementalBookId:
            _pendingChatSource != null && widget.existingNote != null
            ? widget.bookId
            : null,
        supplementalBookName: widget.bookName,
        learningNotesBaseline: _learningNotesBaseline,
      );
      _note = result.$1;
      _notebookId = _note!.notebookId;
      unawaited(_loadNotebookContext());
      _pendingChatSource = null;
      if (inlinePathsToMark.isNotEmpty) {
        _attachments = [
          for (final item in _attachments)
            inlinePathsToMark.contains(item.relativePath)
                ? item.copyWith(isInline: true)
                : item,
        ];
      }
      if (attachmentsToSave.isNotEmpty) {
        final savedPaths = attachmentsToSave
            .map((item) => item.relativePath)
            .toSet();
        _pendingAttachments.removeWhere(
          (item) => savedPaths.contains(item.relativePath),
        );
        _attachments = [..._attachments, ...result.$2]
          ..sort((first, second) => first.position.compareTo(second.position));
      }
      final changedWhileSaving = _signature() != signature;
      if (!changedWhileSaving) {
        if (_note!.contentDelta != jsonEncode(delta)) {
          final selection = _quillController.selection;
          _quillController.document = _initialDocument(_note);
          _quillController.updateSelection(
            TextSelection.collapsed(
              offset: selection.extentOffset.clamp(
                0,
                _quillController.document.length - 1,
              ),
            ),
            quill.ChangeSource.remote,
          );
        }
        _learningNotesBaseline = _note!.updatedAt;
      }
      _lastSavedSignature = changedWhileSaving ? signature : _signature();
      if (mounted) {
        setState(
          () => _saveState = changedWhileSaving
              ? _SaveState.saving
              : _SaveState.saved,
        );
      }
      if (changedWhileSaving && !_historyRestoring) {
        _saveTimer?.cancel();
        _saveTimer = Timer(const Duration(milliseconds: 80), _save);
      }
      return _note;
    } catch (error) {
      if (mounted) {
        setState(() => _saveState = _SaveState.failed);
        AppToast.show(context, '自动保存失败，请检查存储空间后重试');
      }
      return null;
    }
  }

  Future<bool> _flushEditorChanges() async {
    _saveTimer?.cancel();
    while (_pendingSave != null || _signature() != _lastSavedSignature) {
      await (_pendingSave ?? _save(force: true));
      if (!mounted || _saveState == _SaveState.failed) return false;
    }
    return mounted;
  }

  Future<void> _finish() async {
    if (_finishInProgress || _historyRestoring || !mounted) return;
    _finishInProgress = true;
    _unfocusEditorInputs();
    if (!await _flushEditorChanges() || !mounted) {
      _finishInProgress = false;
      return;
    }
    final saved = _note;
    if (_isEmptyChatNote) {
      final noteId = saved?.id;
      if (noteId != null) {
        try {
          await _db.softDelete(noteId);
        } catch (_) {
          if (!mounted) return;
          _finishInProgress = false;
          setState(() => _saveState = _SaveState.failed);
          AppToast.show(context, '删除空白笔记失败，请重试');
          return;
        }
      }
      if (!mounted) return;
      setState(() => _allowPop = true);
      Navigator.of(context).pop(const NoteEditorResult.unchanged());
      return;
    }
    setState(() => _allowPop = true);
    final result = saved == null || !_didChange
        ? const NoteEditorResult.unchanged()
        : NoteEditorResult.saved(saved);
    Navigator.of(context).pop(result);
  }

  void _toggleAttribute(quill.Attribute<dynamic> attribute) {
    final active = _quillController.getSelectionStyle().attributes.containsKey(
      attribute.key,
    );
    _quillController.formatSelection(
      active ? quill.Attribute.clone(attribute, null) : attribute,
    );
  }

  void _applyBlock(quill.Attribute<dynamic>? attribute) {
    if (attribute == null) {
      for (final item in <quill.Attribute<dynamic>>[
        quill.Attribute.header,
        quill.Attribute.blockQuote,
        quill.Attribute.list,
      ]) {
        _quillController.formatSelection(quill.Attribute.clone(item, null));
      }
    } else {
      _quillController.formatSelection(attribute);
    }
  }

  void _insertText(String text) {
    final selection = _quillController.selection;
    final start = selection.start.clamp(
      0,
      _quillController.document.length - 1,
    );
    final length = selection.isValid ? selection.end - selection.start : 0;
    _quillController.replaceText(
      start,
      length,
      text,
      TextSelection.collapsed(offset: start + text.length),
    );
  }

  void _insertChatSource() {
    final text = widget.chatSource?.sourceText;
    if (text == null || text.trim().isEmpty) return;
    _insertText(text);
    _editorFocus.requestFocus();
  }

  TextSelection _captureMediaInsertionSelection() {
    final maximum = max(0, _quillController.document.length - 1);
    final offset = _quillController.selection.extentOffset.clamp(0, maximum);
    return TextSelection.collapsed(offset: offset);
  }

  Future<void> _pickImageAttachments({required bool camera}) async {
    try {
      final images = camera
          ? <XFile?>[await _picker.pickImage(source: ImageSource.camera)]
          : await _picker.pickMultiImage();
      for (final image in images.whereType<XFile>()) {
        final attachment = await _persistAttachment(
          name: p.basename(image.name.isEmpty ? image.path : image.name),
          bytes: image.openRead(),
          mimeType: image.mimeType,
        );
        if (!mounted) {
          await _deleteStoredAttachment(attachment.relativePath);
          return;
        }
        setState(() => _pendingAttachments.add(attachment));
        _insertAttachmentEmbed(attachment);
        _onContentChanged();
      }
    } catch (_) {
      if (mounted) AppToast.show(context, camera ? '照片添加失败' : '图片添加失败');
    }
  }

  Future<void> _pickFileAttachments({FileType type = FileType.any}) async {
    try {
      final files = await FilePicker.pickFiles(type: type);
      if (files.isEmpty) return;
      for (final picked in files) {
        final stream = picked.readAsByteStream();
        final attachment = await _persistAttachment(
          name: picked.name,
          bytes: stream,
          mimeType: _mimeTypeForName(picked.name),
        );
        if (!mounted) {
          await _deleteStoredAttachment(attachment.relativePath);
          return;
        }
        setState(() => _pendingAttachments.add(attachment));
        _insertAttachmentEmbed(attachment);
        _onContentChanged();
      }
    } catch (_) {
      if (mounted) AppToast.show(context, '文件添加失败，请重试');
    }
  }

  Future<NoteAttachment> _persistAttachment({
    required String name,
    required Stream<List<int>> bytes,
    String? mimeType,
    bool isInline = true,
  }) async {
    final documents = await getApplicationDocumentsDirectory();
    final directory = Directory(p.join(documents.path, 'note_attachments'));
    await directory.create(recursive: true);
    final extension = p
        .extension(name)
        .replaceAll(RegExp(r'[^.a-zA-Z0-9]'), '');
    final uniqueName =
        'attachment_${DateTime.now().microsecondsSinceEpoch}_'
        '${Random.secure().nextInt(1 << 32).toRadixString(16)}$extension';
    final relativePath = p.join('note_attachments', uniqueName);
    final target = File(p.join(documents.path, relativePath));
    final sink = target.openWrite();
    try {
      await sink.addStream(bytes);
      await sink.flush();
      await sink.close();
    } catch (_) {
      try {
        await sink.close();
      } catch (_) {}
      try {
        if (await target.exists()) await target.delete();
      } catch (_) {}
      rethrow;
    }
    final mime = mimeType ?? _mimeTypeForName(name);
    return NoteAttachment(
      name: name.isEmpty ? '附件' : name,
      relativePath: relativePath,
      kind: _attachmentKind(mime, extension),
      mimeType: mime,
      isInline: isInline,
      position:
          [..._attachments, ..._pendingAttachments].fold<int>(
            -1,
            (largest, item) =>
                largest > item.position ? largest : item.position,
          ) +
          1,
      createdAt: DateTime.now().toIso8601String(),
    );
  }

  List<NoteAttachment> get _nonInlineAttachments {
    return [..._attachments, ..._pendingAttachments]
        .where(
          (attachment) =>
              !attachment.isInline &&
              !_inlineAttachmentPathsSeen.contains(attachment.relativePath),
        )
        .toList(growable: false);
  }

  void _insertAttachmentEmbed(NoteAttachment attachment) {
    _inlineAttachmentPathsSeen.add(attachment.relativePath);
    final data = <String, Object?>{
      'relativePath': attachment.relativePath,
      'name': attachment.name,
      'kind': attachment.kind,
      'mimeType': attachment.mimeType,
    };
    _insertCanvasBlock(
      quill.BlockEmbed.custom(
        quill.CustomBlockEmbed('note_attachment', jsonEncode(data)),
      ),
    );
  }

  Set<String> _inlineAttachmentPaths([Iterable<dynamic>? operations]) {
    final paths = <String>{};
    final delta = operations ?? _quillController.document.toDelta().toJson();
    for (final operation in delta.whereType<Map>()) {
      final insert = operation['insert'];
      if (insert is! Map || insert['custom'] is! String) continue;
      try {
        final custom = quill.CustomBlockEmbed.fromJsonString(
          insert['custom'] as String,
        );
        if (custom.type != 'note_attachment' || custom.data is! String) {
          continue;
        }
        final payload = jsonDecode(custom.data as String);
        if (payload is Map && payload['relativePath'] is String) {
          paths.add(payload['relativePath'] as String);
        }
      } catch (_) {
        // Unknown custom embeds remain untouched for forward compatibility.
      }
    }
    return paths;
  }

  void _removeInlineAttachmentEmbed(String relativePath) {
    final offsets = <int>[];
    var offset = 0;
    for (final operation in _quillController.document.toDelta().toJson()) {
      final insert = operation['insert'];
      if (insert is String) {
        offset += insert.length;
        continue;
      }
      if (insert is Map && insert['custom'] is String) {
        try {
          final custom = quill.CustomBlockEmbed.fromJsonString(
            insert['custom'] as String,
          );
          final payload = custom.data is String
              ? jsonDecode(custom.data as String)
              : null;
          if (custom.type == 'note_attachment' &&
              payload is Map &&
              payload['relativePath'] == relativePath) {
            offsets.add(offset);
          }
        } catch (_) {}
      }
      offset++;
    }
    for (final index in offsets.reversed) {
      _deleteEmbeddedBlock(index, _quillController.document.toDelta());
    }
  }

  String? _mimeTypeForName(String name) {
    return switch (p.extension(name).toLowerCase()) {
      '.jpg' || '.jpeg' => 'image/jpeg',
      '.png' => 'image/png',
      '.gif' => 'image/gif',
      '.webp' => 'image/webp',
      '.heic' => 'image/heic',
      '.pdf' => 'application/pdf',
      '.doc' => 'application/msword',
      '.docx' =>
        'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
      '.txt' => 'text/plain',
      '.mp3' => 'audio/mpeg',
      '.m4a' => 'audio/mp4',
      '.wav' => 'audio/wav',
      '.mp4' => 'video/mp4',
      '.mov' => 'video/quicktime',
      _ => null,
    };
  }

  String _attachmentKind(String? mime, String extension) {
    if (mime?.startsWith('image/') ?? false) return 'image';
    if (mime?.startsWith('audio/') ?? false) return 'audio';
    if (mime?.startsWith('video/') ?? false) return 'video';
    if (mime == 'application/pdf' || extension.toLowerCase() == '.pdf') {
      return 'pdf';
    }
    return 'file';
  }

  Future<String> _attachmentAbsolutePath(
    String relativePath, {
    bool requireAccount = true,
  }) async {
    final scope = _note?.privateAccountScope ?? '';
    if (requireAccount &&
        scope.isNotEmpty &&
        scope != await DatabaseService.currentPrivateNoteScope()) {
      throw StateError('笔记附件在当前账号不可用');
    }
    final documents = await getApplicationDocumentsDirectory();
    final root = p.normalize(documents.path);
    final target = p.normalize(p.join(root, relativePath));
    final fromRoot = p.relative(target, from: root);
    if (p.isAbsolute(fromRoot) ||
        fromRoot == '..' ||
        fromRoot.startsWith('..${p.separator}')) {
      throw StateError('附件路径无效');
    }
    return target;
  }

  Future<void> _deleteStoredAttachment(
    String relativePath, {
    bool requireAccount = true,
  }) async {
    try {
      final file = File(
        await _attachmentAbsolutePath(
          relativePath,
          requireAccount: requireAccount,
        ),
      );
      if (await file.exists()) await file.delete();
    } catch (_) {
      // A failed cleanup leaves the database record intact when applicable.
    }
  }

  Future<void> _removeAttachment(NoteAttachment attachment) async {
    try {
      final isPending = _pendingAttachments.any(
        (item) => item.relativePath == attachment.relativePath,
      );
      if (isPending && _pendingSave != null) {
        if (mounted) AppToast.show(context, '附件保存中，请稍后移除');
        return;
      }
      if (isPending) {
        setState(() {
          _pendingAttachments.removeWhere(
            (item) => item.relativePath == attachment.relativePath,
          );
        });
      } else if (attachment.id != null) {
        final removed = await _db.deleteNoteAttachment(attachment.id!);
        if (!removed) throw StateError('附件记录不存在');
        if (mounted) {
          setState(() {
            _attachments = _attachments
                .where((item) => item.id != attachment.id)
                .toList(growable: false);
          });
        }
      }
      _removeInlineAttachmentEmbed(attachment.relativePath);
      await _deleteStoredAttachment(attachment.relativePath);
      if (mounted) _onContentChanged();
    } catch (_) {
      if (mounted) AppToast.show(context, '附件移除失败，请重试');
    }
  }

  Future<void> _openAttachment(NoteAttachment attachment) async {
    await _openAttachmentPath(attachment.relativePath);
  }

  Future<void> _openInlineAttachment(String relativePath) async {
    await _openAttachmentPath(relativePath);
  }

  bool _isInlineAudioPlaying(String relativePath) =>
      _activeInlineAudioPath == relativePath &&
      _inlineAudioState == PlayerState.playing;

  Duration _inlineAudioPositionFor(String relativePath) =>
      _activeInlineAudioPath == relativePath
      ? _inlineAudioPosition
      : Duration.zero;

  Duration _inlineAudioDurationFor(String relativePath) =>
      _activeInlineAudioPath == relativePath
      ? _inlineAudioDuration
      : Duration.zero;

  Future<void> _toggleInlineAudio(String relativePath) async {
    try {
      final path = await _attachmentAbsolutePath(relativePath);
      if (!await File(path).exists()) {
        if (mounted) AppToast.show(context, '录音文件已不存在');
        return;
      }
      if (_activeInlineAudioPath == relativePath &&
          _inlineAudioState == PlayerState.playing) {
        await _inlineAudioPlayer.pause();
        return;
      }
      if (_activeInlineAudioPath == relativePath &&
          _inlineAudioState == PlayerState.paused) {
        await _inlineAudioPlayer.resume();
        return;
      }
      await _inlineAudioPlayer.stop();
      if (!mounted) return;
      setState(() {
        _activeInlineAudioPath = relativePath;
        _inlineAudioPosition = Duration.zero;
        _inlineAudioDuration = Duration.zero;
      });
      await _inlineAudioPlayer.play(DeviceFileSource(path));
    } catch (_) {
      if (mounted) AppToast.show(context, '录音播放失败，请重试');
    }
  }

  Future<void> _openAttachmentPath(String relativePath) async {
    try {
      final path = await _attachmentAbsolutePath(relativePath);
      if (!await File(path).exists()) {
        if (mounted) AppToast.show(context, '文件已不存在');
        return;
      }
      if (Platform.isAndroid || Platform.isIOS) {
        final result = await OpenFilex.open(path);
        if (result.type != ResultType.done && mounted) {
          AppToast.show(
            context,
            result.message == 'done' ? '没有可打开此文件的应用' : result.message,
          );
        }
      } else if (Platform.isWindows) {
        await Process.run('explorer.exe', [path]);
      } else if (Platform.isMacOS) {
        await Process.run('open', [path]);
      } else if (Platform.isLinux) {
        await Process.run('xdg-open', [path]);
      } else if (mounted) {
        AppToast.show(context, '此设备暂不支持打开附件');
      }
    } catch (_) {
      if (mounted) AppToast.show(context, '文件打开失败');
    }
  }

  Future<void> _removeInlineAttachment(String relativePath) async {
    NoteAttachment? attachment;
    for (final item in [..._attachments, ..._pendingAttachments]) {
      if (item.relativePath == relativePath) {
        attachment = item;
        break;
      }
    }
    if (attachment != null) {
      await _removeAttachment(attachment);
      return;
    }
    _removeInlineAttachmentEmbed(relativePath);
    _onContentChanged();
  }

  Future<void> _selectNotebook() async {
    if (_notebooks.isEmpty) return;
    final currentId = _notebookId;
    final selected = await showModalBottomSheet<Notebook>(
      context: context,
      useSafeArea: true,
      backgroundColor: _surface,
      builder: (sheetContext) => Padding(
        padding: const EdgeInsets.fromLTRB(8, 8, 8, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _SheetHeader(
              title: '保存到笔记本',
              color: _ink,
              onClose: () => Navigator.pop(sheetContext),
            ),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                children: _notebooks
                    .map(
                      (item) => ListTile(
                        minTileHeight: 56,
                        leading: SizedBox(
                          width: 34,
                          height: 44,
                          child: NotebookCover(
                            notebook: item,
                            showTitle: false,
                          ),
                        ),
                        title: Text(item.name, style: TextStyle(color: _ink)),
                        subtitle: Text(
                          item.isDefault
                              ? '全局默认 · 不关联书籍'
                              : item.bookId == null
                              ? '不关联书籍'
                              : '关联书籍笔记本',
                          style: TextStyle(color: _muted),
                        ),
                        trailing: item.id == currentId
                            ? Icon(Icons.check, color: _accent)
                            : null,
                        onTap: () => Navigator.pop(sheetContext, item),
                      ),
                    )
                    .toList(),
              ),
            ),
          ],
        ),
      ),
    );
    if (!mounted) return;
    if (selected == null || selected.id == currentId) return;
    if (_note?.id == null) {
      setState(() {
        _notebookId = selected.id!;
        _selectedNotebook = selected;
      });
      await _loadNotebookContext();
      if (!mounted) return;
      _onContentChanged();
      AppToast.show(context, '将保存到“${selected.name}”');
      return;
    }
    final saved = await _save(force: true);
    if (saved?.id == null) return;
    try {
      final moved = await _db.moveNoteToNotebook(saved!.id!, selected.id!);
      _notebookId = selected.id!;
      _selectedNotebook = selected;
      _note = moved;
      if (!mounted) return;
      await _loadNotebookContext();
      if (!mounted) return;
      _lastSavedSignature = _signature();
      AppToast.show(context, '已移动到“${selected.name}”');
    } catch (_) {
      if (mounted) AppToast.show(context, '移动失败，请重试');
    }
  }

  Future<void> _duplicate() async {
    if (!await _flushEditorChanges() || !mounted) return;
    final saved = _note;
    final sourceNoteId = saved?.id;
    if (saved == null || sourceNoteId == null) return;
    final now = DateTime.now().toIso8601String();
    final copiedAttachments = <NoteAttachment>[];
    final copiedPaths = <String, String>{};
    try {
      final activePaths = _inlineAttachmentPaths(
        _initialDocument(saved).toDelta().toJson(),
      );
      final sourceAttachments = (await _db.queryNoteAttachments(sourceNoteId))
          .where(
            (item) => !item.isInline || activePaths.contains(item.relativePath),
          )
          .toList();
      final availablePaths = {
        for (final attachment in sourceAttachments) attachment.relativePath,
      };
      if (!availablePaths.containsAll(activePaths)) {
        throw StateError('所选版本的附件已变化');
      }
      for (var index = 0; index < sourceAttachments.length; index++) {
        final source = sourceAttachments[index];
        final sourceFile = File(
          await _attachmentAbsolutePath(source.relativePath),
        );
        if (!await sourceFile.exists()) {
          throw StateError('附件文件已不存在：${source.name}');
        }
        final attachmentCopy = await _persistAttachment(
          name: source.name,
          bytes: sourceFile.openRead(),
          mimeType: source.mimeType,
          isInline:
              source.isInline || activePaths.contains(source.relativePath),
        );
        copiedAttachments.add(attachmentCopy.copyWith(position: index));
        copiedPaths[source.relativePath] = attachmentCopy.relativePath;
      }
      final copy = saved.copyWith(
        id: null,
        title: '${saved.title} 副本',
        contentDelta: _deltaWithCopiedAttachmentPaths(
          saved.contentDelta,
          copiedPaths,
        ),
        createdAt: now,
        updatedAt: now,
      );
      final map = copy.toMap()..remove('id');
      final id = await _db.insertNoteWithCopiedChatSources(
        Note.fromMap(map),
        sourceNoteId: sourceNoteId,
        copiedAttachments: copiedAttachments,
      );
      if (mounted) AppToast.show(context, '已创建副本 #$id');
    } catch (_) {
      for (final attachment in copiedAttachments) {
        await _deleteStoredAttachment(
          attachment.relativePath,
          requireAccount: false,
        );
      }
      if (mounted) AppToast.show(context, '复制笔记失败，请重试');
    }
  }

  String _deltaWithCopiedAttachmentPaths(
    String encodedDelta,
    Map<String, String> copiedPaths,
  ) {
    if (copiedPaths.isEmpty || encodedDelta.trim().isEmpty) {
      return encodedDelta;
    }
    try {
      final decoded = jsonDecode(encodedDelta);
      if (decoded is! List) return encodedDelta;
      final rewritten = decoded.map((operation) {
        if (operation is! Map) return operation;
        final insert = operation['insert'];
        if (insert is! Map || insert['custom'] is! String) return operation;
        try {
          final custom = quill.CustomBlockEmbed.fromJsonString(
            insert['custom'] as String,
          );
          if (custom.type != 'note_attachment' || custom.data is! String) {
            return operation;
          }
          final payload = jsonDecode(custom.data as String);
          if (payload is! Map) return operation;
          final oldPath = payload['relativePath'];
          final newPath = copiedPaths[oldPath];
          if (newPath == null) return operation;
          final nextPayload = Map<String, dynamic>.from(payload)
            ..['relativePath'] = newPath;
          final nextCustom = quill.CustomBlockEmbed(
            'note_attachment',
            jsonEncode(nextPayload),
          ).toJsonString();
          return {
            ...Map<String, dynamic>.from(operation),
            'insert': {
              ...Map<String, dynamic>.from(insert),
              'custom': nextCustom,
            },
          };
        } catch (_) {
          return operation;
        }
      }).toList();
      return jsonEncode(rewritten);
    } catch (_) {
      return encodedDelta;
    }
  }

  Future<void> _delete() async {
    final note = _note;
    if (note?.id == null) {
      setState(() => _allowPop = true);
      if (mounted) {
        Navigator.pop(context, const NoteEditorResult.unchanged());
      }
      return;
    }
    final confirmed = await showNoteEditorRecycleConfirmation(context);
    if (!confirmed || !mounted) return;
    await _db.softDelete(note!.id!);
    if (!mounted) return;
    setState(() => _allowPop = true);
    Navigator.pop(context, NoteEditorResult.deleted(note));
  }

  String get _saveLabel => switch (_saveState) {
    _SaveState.pending => '待保存',
    _SaveState.saved => widget.isBottomSheet ? '已保存' : '已自动保存',
    _SaveState.saving => '正在保存…',
    _SaveState.failed => '保存失败，点此重试',
  };

  @override
  void dispose() {
    _emailSessionRevision.removeListener(_handleEditorAccountChange);
    LearningNotesService.instance.endEditing(_note?.id);
    WidgetsBinding.instance.removeObserver(this);
    _saveTimer?.cancel();
    _chatSourcePromptTimer?.cancel();
    _chatSourceDoubleTapTimer?.cancel();
    _inlineAudioStateSubscription?.cancel();
    _inlineAudioPositionSubscription?.cancel();
    _inlineAudioDurationSubscription?.cancel();
    unawaited(_inlineAudioPlayer.dispose());
    final pendingSave = _pendingSave;
    unawaited(() async {
      if (pendingSave != null) {
        try {
          await pendingSave;
        } catch (_) {
          // Files still staged after an unsuccessful save can be discarded.
        }
      }
      for (final attachment in _pendingAttachments.toList()) {
        await _deleteStoredAttachment(
          attachment.relativePath,
          requireAccount: false,
        );
      }
    }());
    _titleController
      ..removeListener(_onContentChanged)
      ..dispose();
    _titleFocus.removeListener(_onChatInputFocusChanged);
    _titleFocus.dispose();
    _quillController
      ..removeListener(_onContentChanged)
      ..dispose();
    _editorFocus.removeListener(_onChatInputFocusChanged);
    _editorFocus.dispose();
    _editorScroll.dispose();
    _pageScroll.dispose();
    unawaited(_speechService.cancelSession(_composer));
    _composer.dispose();
    _insertComposer.dispose();
    _composerFocus.dispose();
    _noteAgent?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_privateNoteUnavailable) return const SizedBox.shrink();
    return PopScope<NoteEditorResult>(
      canPop: _allowPop,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop || _historyRestoring) return;
        if (_historyVersions != null) {
          _closeHistory();
        } else if (_currentKeyboardInset > 0) {
          _hideKeyboardForBack();
        } else if (_threadOpen || _insertPanel != null) {
          _dismissCanvasPanel();
        } else if (_editing) {
          final caret = _quillController.selection.extentOffset.clamp(
            0,
            _quillController.document.length - 1,
          );
          _quillController.updateSelection(
            TextSelection.collapsed(offset: caret),
            quill.ChangeSource.local,
          );
          _unfocusEditorInputs();
          setState(() => _editing = false);
        } else {
          unawaited(_finish());
        }
      },
      child: Theme(
        data: noteEditorInteractionTheme(
          agentSurfaceTheme(
            context,
            brightness: _nightMode ? Brightness.dark : Brightness.light,
          ),
        ),
        child: Scaffold(
          backgroundColor: _background,
          body: SafeArea(
            child: Column(
              children: [
                _buildEditorHeader(),
                Expanded(
                  child: Stack(
                    children: [
                      Positioned.fill(
                        child: ExcludeFocus(
                          excluding: _historyRestoring,
                          child: IgnorePointer(
                            ignoring: _historyRestoring,
                            child: _buildEditorCanvas(),
                          ),
                        ),
                      ),
                      if (_historyVersions != null)
                        Positioned.fill(
                          top: 56,
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: _closeHistory,
                          ),
                        ),
                      if (_historyVersions case final versions?)
                        Positioned.fill(
                          top: 56,
                          child: NoteEditorHistory(
                            current: _note!,
                            versions: versions,
                            loading: _historyLoading,
                            restoring: _historyRestoring,
                            error: _historyError,
                            onClose: _closeHistory,
                            onPreview: (version) => _db.previewNoteBodyVersion(
                              _note!.id!,
                              version.id,
                            ),
                            onRestore: _restoreHistory,
                            previewBuilder: (context, note) => LayoutBuilder(
                              builder: (context, constraints) =>
                                  _NoteDocumentPreview(
                                    delta: _initialDocument(
                                      note,
                                    ).toDelta().toJson(),
                                    config: _canvasEditorConfig(
                                      constraints.maxWidth,
                                      projection: true,
                                    ),
                                  ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildEditorHeader() {
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: _divider, width: .75)),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 53),
          child: Row(
            children: [
              Semantics(
                button: true,
                enabled: !_historyRestoring,
                label: '返回笔记列表',
                child: InkWell(
                  onTap: _historyRestoring ? null : _finish,
                  child: ExcludeSemantics(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Row(
                        children: [
                          _ChatNoteIcon('note-pencil', size: 19, color: _ink),
                          const SizedBox(width: 7),
                          Text(
                            '笔记',
                            style: TextStyle(
                              color: _ink,
                              fontSize: 17,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              const Spacer(),
              if (_saveState == _SaveState.failed)
                TextButton(
                  onPressed: _historyRestoring
                      ? null
                      : () => _save(force: true),
                  child: Text(
                    _saveLabel,
                    style: TextStyle(color: NotebookTheme.danger),
                  ),
                )
              else if (_editing)
                Text(_saveLabel, style: TextStyle(color: _ink, fontSize: 16)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildEditorCanvas() {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = min(constraints.maxWidth, 840.0);
        final wide = width >= 600;
        final gutter = (width * .064).clamp(20.0, 52.0);
        final toolInset = (width * .033).clamp(12.0, 26.0);
        return Center(
          child: SizedBox(
            width: width,
            child: Listener(
              onPointerDown: (_) {
                _inputFocusedOnCanvasDown =
                    _editorFocus.hasFocus ||
                    _titleFocus.hasFocus ||
                    _composerFocus.hasFocus;
              },
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: _handleEditorSurfaceTap,
                child: ListView(
                  controller: _pageScroll,
                  padding: const EdgeInsets.only(bottom: 32),
                  children: [
                    if (_editing)
                      Padding(
                        padding: EdgeInsets.fromLTRB(
                          toolInset,
                          6,
                          toolInset,
                          0,
                        ),
                        child: NoteEditorControls(
                          onImage: () =>
                              _showCanvasPanel(NoteEditorPanelKind.image),
                          onTable: _insertTable,
                          onInsert: (value) => _showCanvasPanel(switch (value) {
                            NoteEditorInsert.visualization =>
                              NoteEditorPanelKind.visualization,
                            NoteEditorInsert.video => NoteEditorPanelKind.video,
                            NoteEditorInsert.audio => NoteEditorPanelKind.audio,
                            NoteEditorInsert.file => NoteEditorPanelKind.file,
                          }),
                          onHistory: _openHistory,
                          onMenu: _runNoteMenuAction,
                          onShare: () => _invokeChatEditorTool(_shareNote),
                        ),
                      ),
                    Padding(
                      key: const ValueKey('note_canvas_content'),
                      padding: EdgeInsets.fromLTRB(
                        gutter,
                        wide ? (_editing ? 46 : 72) : (_editing ? 26 : 34),
                        gutter,
                        12,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if ((_note?.privateAccountScope.isNotEmpty ??
                                  false) &&
                              _note?.id != null)
                            CompanionNoteOrigin(noteId: _note!.id!),
                          TextField(
                            key: const Key('note_title_field'),
                            controller: _titleController,
                            focusNode: _titleFocus,
                            contextMenuBuilder: (context, state) =>
                                messageTextFieldSelectionMenu(
                                  context,
                                  state,
                                  dark: _nightMode,
                                ),
                            onTapOutside: (_) => _titleFocus.unfocus(),
                            onTap: () {
                              if (_threadOpen || _insertPanel != null) {
                                _dismissCanvasPanel();
                              }
                            },
                            maxLines: null,
                            cursorHeight:
                                MediaQuery.textScalerOf(
                                  context,
                                ).scale(wide ? 36 : 26) *
                                1.10,
                            textCapitalization: TextCapitalization.sentences,
                            style: TextStyle(
                              color: _ink,
                              fontSize: wide ? 36 : 26,
                              height: 1.25,
                              fontWeight: FontWeight.w700,
                            ),
                            decoration: InputDecoration.collapsed(
                              hintText: '请输入标题',
                              hintStyle: TextStyle(
                                color: _muted,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          if (_sourcePhotoPath.isNotEmpty) ...[
                            const SizedBox(height: 16),
                            _SourceCard(
                              path: _sourcePhotoPath,
                              color: _surface,
                              ink: _ink,
                              muted: _muted,
                              accent: _accent,
                              onRemove: !_editing
                                  ? null
                                  : () {
                                      setState(() {
                                        _sourcePhotoPath = '';
                                        if (_sourceType == 'photo_analysis' ||
                                            _sourceType == 'image_attachment') {
                                          _sourceType = 'text_note';
                                        }
                                      });
                                      _onContentChanged();
                                    },
                            ),
                          ],
                          for (final attachment in _nonInlineAttachments) ...[
                            const SizedBox(height: 8),
                            _NoteAttachmentTile(
                              attachment: attachment,
                              pending: attachment.id == null,
                              ink: _ink,
                              muted: _muted,
                              onTap: () => _openAttachment(attachment),
                              onRemove: !_editing
                                  ? null
                                  : () => unawaited(
                                      _removeAttachment(attachment),
                                    ),
                            ),
                          ],
                          SizedBox(height: wide ? 36 : 18),
                          if (_threadOpen || _insertPanel != null)
                            _buildPanelDocument(width)
                          else
                            _buildLiveEditor(width),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  quill.QuillEditorConfig _canvasEditorConfig(
    double width, {
    bool projection = false,
  }) {
    final wide = width >= 600;
    final bodySize = wide ? 23.0 : 16.0;
    final caretEmbed = projection
        ? null
        : _caretEmbed(_quillController.selection);
    final caretInsets = _embedCaretInsets(caretEmbed, width);
    const lineHeight = 1.30;
    quill.DefaultTextBlockStyle style(
      double size,
      FontWeight weight,
      double after, {
      double before = 0,
    }) {
      final spacing =
          MediaQuery.textScalerOf(context).scale(size) * (1.5 - lineHeight) / 2;
      return quill.DefaultTextBlockStyle(
        TextStyle(
          color: _ink,
          fontSize: size,
          height: lineHeight,
          fontWeight: weight,
        ),
        const quill.HorizontalSpacing(0, 0),
        quill.VerticalSpacing(before + spacing, after + spacing),
        const quill.VerticalSpacing(0, 0),
        null,
      );
    }

    return quill.QuillEditorConfig(
      editorKey: projection ? null : _quillEditorKey,
      contextMenuBuilder: projection
          ? (_, _) => const SizedBox.shrink()
          : _buildChatNoteContextMenu,
      onTapOutside: (_, focus) => focus.unfocus(),
      onTapUp: projection
          ? null
          : (_, _) {
              if (!_editing) setState(() => _editing = true);
              return false;
            },
      onSingleLongTapStart: projection
          ? null
          : (details, _) => _beginBodyLongPress(details),
      onSingleLongTapMoveUpdate: projection
          ? null
          : (details, _) => _extendBodyLongPress(details),
      onSingleLongTapEnd: projection ? null : (_, _) => _finishBodyLongPress(),
      scrollable: false,
      expands: false,
      showCursor:
          !projection && _editorFocus.hasFocus && caretInsets.vertical == 0,
      paintCursorAboveText: caretEmbed != null ? true : null,
      padding: EdgeInsets.zero,
      placeholder: projection ? null : '开始记录…',
      textCapitalization: TextCapitalization.sentences,
      customStyles: quill.DefaultStyles(
        paragraph: style(bodySize, FontWeight.w400, wide ? 30 : 16),
        h1: style(
          wide ? 28 : 23,
          FontWeight.w700,
          wide ? 14 : 10,
          before: wide ? 14 : 0,
        ),
        h2: style(
          wide ? 25 : 20,
          FontWeight.w700,
          wide ? 12 : 8,
          before: wide ? 14 : 0,
        ),
        h3: style(wide ? 23 : 18, FontWeight.w700, wide ? 12 : 8),
        placeHolder: style(bodySize, FontWeight.normal, 0).copyWith(
          style: TextStyle(
            color: _muted,
            fontSize: bodySize,
            height: lineHeight,
          ),
        ),
      ),
      embedBuilders: [
        _NoteAttachmentEmbedBuilder(
          resolvePath: _attachmentAbsolutePath,
          onOpen: _openInlineAttachment,
          onAudioTap: _toggleInlineAudio,
          isAudioPlaying: _isInlineAudioPlaying,
          audioPosition: _inlineAudioPositionFor,
          audioDuration: _inlineAudioDurationFor,
          onRemove: !_editing || projection ? null : _removeInlineAttachment,
          ink: _ink,
          muted: _muted,
        ),
        NoteEditorTableEmbedBuilder(
          surface: _surface,
          ink: _ink,
          divider: _divider,
          onEnterEditing: projection
              ? null
              : () {
                  if (!_editing) setState(() => _editing = true);
                },
        ),
        const _NoteMediaLinkEmbedBuilder(),
        const NoteVisualizationEmbedBuilder(),
      ],
      unknownEmbedBuilder: _UnknownNoteEmbedBuilder(),
    );
  }

  Widget _buildPanelDocument(double width) {
    final delta = _quillController.document.toDelta();
    final length = _quillController.document.length;
    final offset = (_panelOffset ?? length).clamp(0, length);
    final before = delta.slice(0, offset).toJson();
    final after = delta.slice(offset, length).toJson();
    final thread = _threadOpen ? _thread : null;
    final range = thread == null ? null : _threadRange;
    final config = _canvasEditorConfig(width, projection: true);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (before.isNotEmpty)
          _NoteDocumentPreview(
            key: const ValueKey('before_note_panel'),
            delta: before,
            config: config,
            highlight: range,
            highlightColor: _nightMode ? '#FF46474A' : '#FFE2E4E7',
            onTap: _dismissCanvasPanel,
          ),
        if (thread != null)
          Align(
            alignment: Alignment.centerRight,
            child: SizedBox(
              width: width < 540
                  ? null
                  : thread.exchanges.isEmpty
                  ? (width * .52).clamp(300, 460.0)
                  : (width * .70).clamp(0, 580.0),
              child: NoteEditorThreadCard(
                thread: thread,
                controller: _composer,
                focusNode: _composerFocus,
                recording: _dictatingPrompt,
                onSend: _sendThreadMessage,
                onVoice: () => unawaited(_togglePromptDictation()),
                onCollapse: _dismissCanvasPanel,
                onRetry: _retryThreadMessage,
                onReplace: _applyThreadReplacement,
                onReaction: (exchange, icon) => setState(() {
                  exchange.reaction = exchange.reaction == icon ? null : icon;
                }),
                onEdit: (exchange) =>
                    _removeThreadEntry(exchange, restoreDraft: true),
                onDelete: _removeThreadEntry,
              ),
            ),
          )
        else
          _buildInsertPanel(),
        if (after.isNotEmpty &&
            !(after.length == 1 && after.first['insert'] == '\n'))
          Padding(
            padding: const EdgeInsets.only(top: 24),
            child: _NoteDocumentPreview(
              key: const ValueKey('after_note_panel'),
              delta: after,
              config: config,
              onTap: _dismissCanvasPanel,
            ),
          ),
      ],
    );
  }

  Widget _buildInsertPanel() {
    final kind = _insertPanel!;
    final generates =
        kind == NoteEditorPanelKind.image ||
        kind == NoteEditorPanelKind.visualization;
    final links =
        kind == NoteEditorPanelKind.video || kind == NoteEditorPanelKind.audio;
    return NoteEditorInsertPanel(
      kind: kind,
      onAdd: !_panelPrompt && kind != NoteEditorPanelKind.visualization
          ? () => unawaited(_pickCanvasAttachment(kind))
          : null,
      onGenerate: !_panelPrompt && generates ? _openPanelPrompt : null,
      onLink: !_panelPrompt && links ? _openPanelPrompt : null,
      status: _panelBusy ? '正在生成…' : null,
      prompt: _panelPrompt
          ? NoteEditorPromptBar(
              controller: _insertComposer,
              focusNode: _composerFocus,
              hint: switch (kind) {
                NoteEditorPanelKind.image => '描述你想生成的图片',
                NoteEditorPanelKind.visualization => '描述你想创建的可视化',
                _ => '粘贴或输入链接',
              },
              leading: links ? PhosphorIcons.linkSimple : null,
              busy: _panelBusy,
              onSubmit: (value) => unawaited(_submitPanel(kind, value)),
            )
          : null,
    );
  }

  int _paragraphEnd(int offset) {
    final text = _quillController.document.toPlainText();
    final index = text.indexOf('\n', offset.clamp(0, text.length));
    return index < 0 ? _quillController.document.length : index + 1;
  }

  void _showCanvasPanel(NoteEditorPanelKind kind) {
    if (_panelBusy) return;
    final selection = _captureMediaInsertionSelection();
    if (_threadOpen) _dismissCanvasPanel();
    _unfocusEditorInputs();
    if (kind != _lastInsertKind) _insertComposer.clear();
    _lastInsertKind = kind;
    setState(() {
      _threadOpen = false;
      _panelPrompt = kind == NoteEditorPanelKind.visualization;
      _panelOffset = _paragraphEnd(selection.extentOffset);
      _mediaInsertionSelection = TextSelection.collapsed(
        offset: _panelOffset!.clamp(0, _quillController.document.length - 1),
      );
      _insertPanel = kind;
    });
  }

  void _openPanelPrompt() {
    setState(() => _panelPrompt = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _panelPrompt) _composerFocus.requestFocus();
    });
  }

  TextEditingController get _activeComposer =>
      _threadOpen ? _composer : _insertComposer;

  void _dismissCanvasPanel() {
    _composerFocus.unfocus();
    if (_dictatingPrompt) {
      unawaited(_speechService.cancelSession(_composer));
      _dictatingPrompt = false;
    }
    setState(() {
      _threadOpen = false;
      if (!_panelBusy) {
        _insertPanel = null;
        _panelPrompt = false;
        _panelOffset = null;
        _mediaInsertionSelection = null;
      }
    });
  }

  void _insertTable() {
    if (_panelBusy) return;
    _dismissCanvasPanel();
    _unfocusEditorInputs();
    insertNoteEditorTable(_quillController);
  }

  Future<void> _pickCanvasAttachment(NoteEditorPanelKind kind) async {
    final selection = _mediaInsertionSelection;
    if (kind == NoteEditorPanelKind.image) {
      await _pickImageAttachments(camera: false);
    } else {
      await _pickFileAttachments(
        type: switch (kind) {
          NoteEditorPanelKind.video => FileType.video,
          NoteEditorPanelKind.audio => FileType.audio,
          _ => FileType.any,
        },
      );
    }
    if (mounted && _mediaInsertionSelection != selection) _dismissCanvasPanel();
  }

  Future<void> _submitPanel(NoteEditorPanelKind kind, String value) async {
    if (_panelBusy) return;
    if (kind == NoteEditorPanelKind.audio ||
        kind == NoteEditorPanelKind.video) {
      final uri = Uri.tryParse(value.trim());
      if (uri == null ||
          !['http', 'https'].contains(uri.scheme) ||
          uri.host.isEmpty ||
          uri.userInfo.isNotEmpty) {
        AppToast.show(context, '请输入有效的 HTTP 或 HTTPS 链接');
        return;
      }
      _insertCanvasEmbed(
        _NoteMediaLinkEmbedBuilder.type,
        jsonEncode({'kind': kind.name, 'url': uri.toString()}),
      );
      _insertComposer.clear();
      _dismissCanvasPanel();
      return;
    }
    final account = _emailSessionRevision.value;
    setState(() => _panelBusy = true);
    var success = false;
    try {
      if (kind == NoteEditorPanelKind.visualization) {
        final result = await generateNoteVisualization(
          request: value,
          source: noteVisualizationSource(
            jsonEncode(_quillController.document.toDelta().toJson()),
            _plainText(),
          ),
          isCurrent: () => mounted && account == _emailSessionRevision.value,
        );
        if (!mounted || account != _emailSessionRevision.value) return;
        _insertCanvasEmbed(NoteVisualizationEmbedBuilder.embedKey, result);
      } else if (kind == NoteEditorPanelKind.image) {
        final asset = await generateNoteImage(
          request: value,
          isCurrent: () => mounted && account == _emailSessionRevision.value,
        );
        if (!mounted || account != _emailSessionRevision.value) return;
        final attachment = await _persistAttachment(
          name: asset.name,
          bytes: Stream.value(asset.bytes),
          mimeType: asset.mimeType,
        );
        if (!mounted || account != _emailSessionRevision.value) {
          await _deleteStoredAttachment(
            attachment.relativePath,
            requireAccount: false,
          );
          return;
        }
        _pendingAttachments.add(attachment);
        _insertAttachmentEmbed(attachment);
        _onContentChanged();
      }
      success = true;
    } catch (error) {
      if (mounted && account == _emailSessionRevision.value) {
        AppToast.show(context, noteEditorAiError(error, '生成失败，请重试'));
      }
    } finally {
      if (mounted && account == _emailSessionRevision.value) {
        setState(() => _panelBusy = false);
        if (success) {
          _insertComposer.clear();
          _dismissCanvasPanel();
        }
      }
    }
  }

  void _insertCanvasEmbed(String kind, String value) {
    _insertCanvasBlock(quill.BlockEmbed(kind, value));
  }

  void _insertCanvasBlock(quill.BlockEmbed block) {
    final document = _quillController.document;
    final end = document.length - 1;
    final requested = (_mediaInsertionSelection?.extentOffset ?? end).clamp(
      0,
      end,
    );
    final text = document.toPlainText();
    final isLineStart = requested == 0 || text[requested - 1] == '\n';
    final index = isLineStart
        ? requested
        : _paragraphEnd(requested).clamp(0, end);
    final appendLine = index == end && !isLineStart;
    final delta = Delta()..retain(index);
    if (appendLine) {
      final line = document.querySegmentLeafNode(index).line;
      delta.insert('\n', line?.style.toJson());
    }
    delta
      ..insert(block.toJson())
      ..insert('\n');
    final wasIgnoringFocus = _quillController.ignoreFocusOnTextChange;
    _quillController.ignoreFocusOnTextChange = true;
    try {
      _quillController.compose(
        delta,
        _quillController.selection,
        quill.ChangeSource.local,
      );
      final next = TextSelection.collapsed(
        offset: index + (appendLine ? 3 : 2),
      );
      _quillController.updateSelection(next, quill.ChangeSource.local);
      _mediaInsertionSelection = next;
    } finally {
      _quillController.ignoreFocusOnTextChange = wasIgnoringFocus;
    }
  }

  void _openThread(TextSelection range) {
    final values = _quillController.document
        .toDelta()
        .slice(range.start, range.end)
        .toJson();
    if (values.any((entry) => entry['insert'] is! String)) {
      AppToast.show(context, '请选择一段正文');
      return;
    }
    final quote = values.map((entry) => entry['insert'] as String).join();
    if (quote.trim().isEmpty) return;
    _quillEditorKey.currentState?.hideToolbar();
    _unfocusEditorInputs();
    final canReopen = _threadRange == range && _thread?.quote == quote;
    if (!canReopen && _thread?.busy == true) {
      AppToast.show(context, '上一段对话仍在处理中');
      return;
    }
    if (!canReopen) {
      _noteAgent?.dispose();
      _noteAgent = null;
      _composer.clear();
    }
    setState(() {
      _insertPanel = null;
      _thread = canReopen ? _thread : NoteEditorThread(quote);
      _threadRange = range;
      _threadOpen = true;
      _panelOffset = _paragraphEnd(range.end - 1);
    });
    if (_thread!.exchanges.isEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _threadOpen) _composerFocus.requestFocus();
      });
    }
  }

  void _sendThreadMessage(String message) {
    final thread = _thread;
    if (thread == null || thread.busy) return;
    _composer.clear();
    final exchange = NoteEditorExchange(message, _noteAgent?.snapshotId);
    thread.exchanges.add(exchange);
    unawaited(_runThreadExchange(thread, exchange));
  }

  void _retryThreadMessage() {
    final thread = _thread;
    final exchange = thread?.exchanges.lastOrNull;
    if (thread == null || exchange == null || thread.busy) return;
    _noteAgent?.branchFrom(exchange.parentSnapshotId);
    unawaited(_runThreadExchange(thread, exchange));
  }

  void _removeThreadEntry(
    NoteEditorExchange exchange, {
    bool restoreDraft = false,
  }) {
    final thread = _thread;
    if (thread == null ||
        thread.busy ||
        thread.exchanges.lastOrNull != exchange) {
      return;
    }
    _noteAgent?.branchFrom(exchange.parentSnapshotId);
    setState(() => thread.exchanges.removeLast());
    if (restoreDraft) {
      _composer.text = exchange.question;
      _composer.selection = TextSelection.collapsed(
        offset: exchange.question.length,
      );
      _composerFocus.requestFocus();
    }
  }

  Future<void> _runThreadExchange(
    NoteEditorThread thread,
    NoteEditorExchange exchange,
  ) async {
    final revision = _emailSessionRevision.value;
    final quote = thread.quote;
    setState(() {
      thread.busy = true;
      exchange.error = null;
    });
    final api = _noteAgent ??= NoteEditingAgent();
    try {
      final result = await api.send(
        question: exchange.question,
        quote: quote,
        isCurrent: () => mounted && revision == _emailSessionRevision.value,
      );
      if (!mounted || revision != _emailSessionRevision.value) return;
      setState(() {
        exchange.answer = result.answer;
        exchange.replacement = result.replacement;
        exchange.replacementSourceQuote = quote;
      });
    } catch (error) {
      if (mounted && revision == _emailSessionRevision.value) {
        setState(() => exchange.error = noteEditorAiError(error, '没有收到回复，请重试'));
      }
    } finally {
      if (mounted) setState(() => thread.busy = false);
    }
  }

  void _applyThreadReplacement(NoteEditorExchange exchange) {
    final thread = _thread;
    final range = _threadRange;
    final replacement = exchange.replacement;
    if (thread == null || thread.busy || range == null || replacement == null) {
      return;
    }
    final applied = exchange.appliedReplacement;
    if (applied != null
        ? !identical(exchange, thread.latestApplied)
        : !identical(exchange, thread.exchanges.lastOrNull)) {
      return;
    }
    _composerFocus.unfocus();
    final current = _quillController.document.toDelta();
    final currentDocument = jsonEncode(current.toJson());
    if (applied != null) {
      if (currentDocument != applied.afterDocument) {
        AppToast.show(context, '正文已变化，可从历史版本恢复');
        return;
      }
      _quillController.document = quill.Document.fromJson(
        jsonDecode(applied.beforeDocument) as List,
      );
      _threadRange = applied.originalRange;
      thread.quote = applied.originalQuote;
      exchange.appliedReplacement = null;
    } else {
      final actual = current.slice(range.start, range.end).toJson();
      if (exchange.replacementSourceQuote != thread.quote ||
          actual.any((entry) => entry['insert'] is! String) ||
          actual.map((entry) => entry['insert']).join() != thread.quote) {
        AppToast.show(context, '原文已经改变，请重新选中文字');
        return;
      }
      final wasSkippingKeyboard = _quillController.skipRequestKeyboard;
      _quillController.skipRequestKeyboard = true;
      try {
        _quillController.replaceText(
          range.start,
          range.end - range.start,
          replacement,
          TextSelection.collapsed(offset: range.start + replacement.length),
        );
      } finally {
        _quillController.skipRequestKeyboard = wasSkippingKeyboard;
      }
      exchange.appliedReplacement = (
        beforeDocument: currentDocument,
        afterDocument: jsonEncode(_quillController.document.toDelta().toJson()),
        originalQuote: thread.quote,
        originalRange: range,
      );
      _threadRange = TextSelection(
        baseOffset: range.start,
        extentOffset: range.start + replacement.length,
      );
      thread.quote = replacement;
    }
    _onContentChanged();
    setState(() {
      _panelOffset = _paragraphEnd(_threadRange!.end - 1);
    });
  }

  Future<void> _togglePromptDictation() async {
    if (_dictatingPrompt) {
      try {
        final text = await _speechService.stopAndRecognize(_composer);
        if (mounted && _threadOpen && text.trim().isNotEmpty) {
          final value = _composer.text;
          _composer.text = value.isEmpty ? text : '$value $text';
          _composer.selection = TextSelection.collapsed(
            offset: _composer.text.length,
          );
        }
      } catch (_) {
        if (mounted) AppToast.show(context, '语音识别失败，请重试');
      } finally {
        _speechService.releaseSession(_composer);
        if (mounted) setState(() => _dictatingPrompt = false);
      }
      return;
    }
    _composerFocus.unfocus();
    if (!_speechService.acquireSession(_composer)) return;
    try {
      await _speechService.initialize(owner: _composer);
      if (!mounted || !_threadOpen) {
        await _speechService.cancelSession(_composer);
        return;
      }
      await _speechService.startRecording(owner: _composer);
      if (mounted && _threadOpen && _speechService.ownsSession(_composer)) {
        setState(() => _dictatingPrompt = true);
      } else {
        await _speechService.cancelSession(_composer);
      }
    } catch (_) {
      await _speechService.cancelSession(_composer);
      if (mounted) AppToast.show(context, '无法开启录音，请检查麦克风权限');
    }
  }

  Future<void> _shareNote() async {
    final note = await _save(force: true);
    if (note != null && mounted) await NoteActions.share(context, note);
  }

  void _openHistory() {
    if (_panelBusy || _finishInProgress || _historyRestoring) return;
    final request = ++_historyRequest;
    _dismissCanvasPanel();
    _invokeChatEditorTool(() async {
      if (!await _flushEditorChanges() ||
          !mounted ||
          request != _historyRequest ||
          _finishInProgress) {
        return;
      }
      final noteId = _note?.id;
      if (noteId == null) {
        AppToast.show(context, '笔记保存后可查看历史版本');
        return;
      }
      setState(() {
        _historyVersions = [];
        _historyLoading = true;
        _historyError = null;
      });
      try {
        final versions = await _db.queryNoteBodyVersions(noteId);
        if (mounted && request == _historyRequest) {
          setState(() => _historyVersions = versions);
        }
      } catch (_) {
        if (mounted && request == _historyRequest) {
          setState(() => _historyError = '历史版本读取失败');
        }
      } finally {
        if (mounted && request == _historyRequest) {
          setState(() => _historyLoading = false);
        }
      }
    });
  }

  void _closeHistory() {
    if (_historyRestoring) return;
    setState(() {
      _historyRequest++;
      _historyVersions = null;
      _historyLoading = false;
      _historyError = null;
    });
  }

  Future<void> _restoreHistory(NoteBodyVersion version) async {
    if (_historyRestoring || _finishInProgress || _historyVersions == null) {
      return;
    }
    final revision = _emailSessionRevision.value;
    setState(() => _historyRestoring = true);
    _unfocusEditorInputs();
    try {
      if (!await _flushEditorChanges()) throw StateError('当前笔记保存失败');
      if (!mounted || revision != _emailSessionRevision.value) return;
      final note = _note!;
      final signature = _signature();
      final restored = await _db.restoreNoteBodyVersion(
        note.id!,
        version.id,
        currentUpdatedAt: note.updatedAt,
      );
      if (!mounted || revision != _emailSessionRevision.value) return;
      final draftChanged = _signature() != signature;
      _note = restored;
      _learningNotesBaseline = restored.updatedAt;
      if (!draftChanged) {
        _titleController.removeListener(_onContentChanged);
        _quillController.removeListener(_onContentChanged);
        _titleController.text = restored.title;
        _quillController.document = _initialDocument(restored);
        _inlineAttachmentPathsSeen.addAll(_inlineAttachmentPaths());
        _quillController.updateSelection(
          const TextSelection.collapsed(offset: 0),
          quill.ChangeSource.remote,
        );
        _titleController.addListener(_onContentChanged);
        _quillController.addListener(_onContentChanged);
        _lastObservedSignature = _lastSavedSignature = _signature();
      }
      setState(() {
        _saveState = draftChanged ? _SaveState.saving : _SaveState.saved;
        _didChange = true;
        _historyVersions = null;
        _thread = null;
        _threadRange = null;
      });
      _noteAgent?.dispose();
      _noteAgent = null;
      AppToast.show(context, draftChanged ? '已保留恢复期间的新修改' : '已恢复此版本');
    } finally {
      if (mounted) {
        setState(() => _historyRestoring = false);
        if (revision == _emailSessionRevision.value &&
            _saveState != _SaveState.failed &&
            _signature() != _lastSavedSignature) {
          _saveTimer?.cancel();
          _saveTimer = Timer(const Duration(milliseconds: 80), _save);
        }
      }
    }
  }

  void _runNoteMenuAction(NoteEditorMenu action) {
    _invokeChatEditorTool(() async {
      switch (action) {
        case NoteEditorMenu.move:
          await _selectNotebook();
        case NoteEditorMenu.exportMarkdown:
          final note = await _save(force: true);
          if (note != null && mounted) {
            await NoteActions.exportMarkdown(context, note);
          }
        case NoteEditorMenu.duplicate:
          await _duplicate();
        case NoteEditorMenu.delete:
          await _delete();
      }
    });
  }

  quill.Embed? _caretEmbed(TextSelection? selection) {
    if (selection == null ||
        !selection.isValid ||
        !selection.isCollapsed ||
        selection.extentOffset >= _quillController.document.length) {
      return null;
    }
    final line = _quillController.document
        .querySegmentLeafNode(selection.extentOffset)
        .line;
    if (line == null || line.children.length != 1) return null;
    final child = line.children.first;
    return child is quill.Embed ? child : null;
  }

  EdgeInsets _embedCaretInsets(quill.Embed? embed, double width) {
    switch (embed?.value.type) {
      case null:
        return EdgeInsets.zero;
      case NoteEditorTableEmbedBuilder.type:
        return NoteEditorTableEmbedBuilder.gridInsets(width);
      case NoteVisualizationEmbedBuilder.embedKey:
        return NoteVisualizationEmbedBuilder.cardInsets;
      case _NoteMediaLinkEmbedBuilder.type:
        return _NoteMediaLinkEmbedBuilder.cardInsets;
      case quill.BlockEmbed.customType:
        try {
          final custom = quill.CustomBlockEmbed.fromJsonString(
            embed!.value.data as String,
          );
          if (custom.type == _NoteAttachmentEmbedBuilder.type) {
            final data = jsonDecode(custom.data as String);
            return data is Map && data['kind'] != 'image'
                ? _NoteAttachmentEmbedBuilder.cardInsets
                : EdgeInsets.zero;
          }
        } catch (_) {
          return EdgeInsets.zero;
        }
    }
    return _UnknownNoteEmbedBuilder.cardInsets;
  }

  Widget _buildLiveEditor(double width) {
    final selection = _quillController.selection;
    final insets = _embedCaretInsets(_caretEmbed(selection), width);
    return Listener(
      onPointerDown: _handleChatNoteEditorPointerDown,
      onPointerMove: _handleChatNoteEditorPointerMove,
      onPointerUp: _handleChatNoteEditorPointerUp,
      onPointerCancel: (event) {
        _longPressWord = null;
        _handleChatNoteEditorPointerCancel(event);
      },
      child: CustomPaint(
        key: const ValueKey('note_body_caret'),
        foregroundPainter: _editorFocus.hasFocus && insets.vertical > 0
            ? _NoteEmbedCaretPainter(
                _quillEditorKey,
                selection.extent,
                insets,
                _ink,
              )
            : null,
        child: quill.QuillEditor.basic(
          key: const Key('note_body_editor'),
          controller: _quillController,
          focusNode: _editorFocus,
          scrollController: _editorScroll,
          config: _canvasEditorConfig(width),
        ),
      ),
    );
  }
}

class _NoteEmbedCaretPainter extends CustomPainter {
  const _NoteEmbedCaretPainter(
    this.editorKey,
    this.position,
    this.insets,
    this.color,
  );

  final GlobalKey<quill.EditorState> editorKey;
  final TextPosition position;
  final EdgeInsets insets;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    // The live editor has zero padding. Its caret rect includes the space
    // around the embed, which is excluded from the visible item height.
    final render = editorKey.currentState?.renderEditor;
    if (render == null || !render.attached || !render.hasSize) return;
    final bounds = render.getLocalRectForCaret(position);
    if (bounds.height <= insets.vertical) return;
    canvas.drawRect(
      Rect.fromLTRB(
        bounds.left,
        bounds.top + insets.top,
        bounds.right,
        bounds.bottom - insets.bottom,
      ),
      Paint()..color = color,
    );
  }

  @override
  bool shouldRepaint(covariant _NoteEmbedCaretPainter oldDelegate) =>
      position != oldDelegate.position ||
      insets != oldDelegate.insets ||
      color != oldDelegate.color;
}

class _NoteDocumentPreview extends StatefulWidget {
  const _NoteDocumentPreview({
    super.key,
    required this.delta,
    required this.config,
    this.highlight,
    this.highlightColor,
    this.onTap,
  });

  final List<Map<String, dynamic>> delta;
  final quill.QuillEditorConfig config;
  final TextSelection? highlight;
  final String? highlightColor;
  final VoidCallback? onTap;

  @override
  State<_NoteDocumentPreview> createState() => _NoteDocumentPreviewState();
}

class _NoteDocumentPreviewState extends State<_NoteDocumentPreview> {
  final _focus = FocusNode(canRequestFocus: false, skipTraversal: true);
  final _scroll = ScrollController();
  late final _controller = quill.QuillController(
    document: _document(),
    selection: const TextSelection.collapsed(offset: 0),
    readOnly: true,
  );

  quill.Document _document() {
    final document = quill.Document.fromJson(widget.delta);
    final highlight = widget.highlight;
    if (highlight != null &&
        highlight.start >= 0 &&
        highlight.end < document.length &&
        !highlight.isCollapsed) {
      document.format(
        highlight.start,
        highlight.end - highlight.start,
        quill.BackgroundAttribute(widget.highlightColor),
      );
    }
    return document;
  }

  @override
  void didUpdateWidget(covariant _NoteDocumentPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.highlight != widget.highlight ||
        oldWidget.highlightColor != widget.highlightColor ||
        jsonEncode(oldWidget.delta) != jsonEncode(widget.delta)) {
      _controller.document = _document();
    }
  }

  @override
  Widget build(BuildContext context) => quill.QuillEditor.basic(
    controller: _controller,
    focusNode: _focus,
    scrollController: _scroll,
    config: widget.config.copyWith(
      enableInteractiveSelection: false,
      onTapUp: widget.onTap == null
          ? null
          : (_, _) {
              widget.onTap!();
              return true;
            },
    ),
  );

  @override
  void dispose() {
    _controller.dispose();
    _focus.dispose();
    _scroll.dispose();
    super.dispose();
  }
}

class _NoteMediaLinkEmbedBuilder extends quill.EmbedBuilder {
  const _NoteMediaLinkEmbedBuilder();

  static const type = 'pi_note_media_link';
  static const cardInsets = EdgeInsets.symmetric(vertical: 8);

  @override
  String get key => type;

  @override
  Widget build(BuildContext context, quill.EmbedContext embedContext) {
    final Object? data;
    try {
      data = jsonDecode(embedContext.node.value.data as String);
    } catch (_) {
      return const Text('媒体链接不可用');
    }
    if (data is! Map) return const Text('媒体链接不可用');
    final uri = Uri.tryParse(data['url']?.toString() ?? '');
    if (uri == null ||
        !['https', 'http'].contains(uri.scheme) ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty) {
      return const Text('媒体链接不可用');
    }
    final isAudio = data['kind'] == 'audio';
    return Padding(
      padding: cardInsets,
      child: OutlinedButton.icon(
        icon: Icon(
          isAudio ? PhosphorIcons.musicNotes : PhosphorIcons.videoCamera,
          size: 18,
        ),
        label: Text('${isAudio ? '音频' : '视频'} · ${uri.host}'),
        onPressed: () async {
          try {
            if (await launchUrl(uri, mode: LaunchMode.externalApplication)) {
              return;
            }
          } catch (_) {
            // A device may have no app registered to open web links.
          }
          if (context.mounted) AppToast.show(context, '无法打开媒体链接');
        },
      ),
    );
  }
}

class _UnknownNoteEmbedBuilder extends quill.EmbedBuilder {
  static const cardInsets = EdgeInsets.symmetric(vertical: 8);

  @override
  String get key => 'unsupported_note_embed';

  @override
  Widget build(BuildContext context, quill.EmbedContext embedContext) {
    return const Padding(padding: cardInsets, child: Text('此内容暂不支持预览'));
  }
}

class _NoteAttachmentEmbedBuilder extends quill.EmbedBuilder {
  const _NoteAttachmentEmbedBuilder({
    required this.resolvePath,
    required this.onOpen,
    required this.onAudioTap,
    required this.isAudioPlaying,
    required this.audioPosition,
    required this.audioDuration,
    required this.onRemove,
    required this.ink,
    required this.muted,
  });

  static const type = 'note_attachment';
  static const cardInsets = EdgeInsets.symmetric(vertical: 5);

  final Future<String> Function(String relativePath) resolvePath;
  final Future<void> Function(String relativePath) onOpen;
  final Future<void> Function(String relativePath) onAudioTap;
  final bool Function(String relativePath) isAudioPlaying;
  final Duration Function(String relativePath) audioPosition;
  final Duration Function(String relativePath) audioDuration;
  final Future<void> Function(String relativePath)? onRemove;
  final Color ink;
  final Color muted;

  @override
  String get key => type;

  @override
  Widget build(BuildContext context, quill.EmbedContext embedContext) {
    try {
      final decoded = jsonDecode(embedContext.node.value.data as String);
      if (decoded is! Map) return const SizedBox.shrink();
      final payload = Map<String, dynamic>.from(decoded);
      final relativePath = payload['relativePath'] as String? ?? '';
      if (relativePath.isEmpty) return const SizedBox.shrink();
      final name = payload['name'] as String? ?? '附件';
      final kind = payload['kind'] as String? ?? 'file';
      if (kind == 'image') {
        return FutureBuilder<String>(
          future: resolvePath(relativePath),
          builder: (context, snapshot) {
            final maximumWidth = min(
              560.0,
              max(180.0, MediaQuery.sizeOf(context).width - 40),
            );
            if (!snapshot.hasData) {
              return Container(
                width: maximumWidth,
                height: 150,
                decoration: BoxDecoration(
                  color: const Color(0xFFF3F4F5),
                  borderRadius: BorderRadius.circular(12),
                ),
              );
            }
            return GestureDetector(
              onTap: () => unawaited(onOpen(relativePath)),
              child: Stack(
                alignment: Alignment.topRight,
                children: [
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: maximumWidth,
                      maxHeight: 420,
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: Image.file(
                        File(snapshot.data!),
                        fit: BoxFit.contain,
                        errorBuilder: (context, error, stackTrace) => Container(
                          width: maximumWidth,
                          height: 150,
                          alignment: Alignment.center,
                          color: const Color(0xFFF3F4F5),
                          child: Text(
                            '图片无法显示 · 点击打开',
                            style: TextStyle(color: muted),
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (onRemove != null)
                    Padding(
                      padding: const EdgeInsets.all(6),
                      child: Material(
                        color: Colors.white.withValues(alpha: 0.92),
                        shape: const CircleBorder(),
                        child: IconButton(
                          tooltip: '移除图片',
                          visualDensity: VisualDensity.compact,
                          onPressed: () => unawaited(onRemove!(relativePath)),
                          icon: Icon(Icons.close, size: 18, color: muted),
                        ),
                      ),
                    ),
                ],
              ),
            );
          },
        );
      }

      final isAudio = kind == 'audio';
      final playing = isAudioPlaying(relativePath);
      final position = audioPosition(relativePath);
      final actualDuration = audioDuration(relativePath);
      final recordedDuration = payload['durationSeconds'] is int
          ? Duration(seconds: payload['durationSeconds'] as int)
          : Duration.zero;
      final totalDuration = actualDuration > Duration.zero
          ? actualDuration
          : recordedDuration;
      String clock(Duration value) =>
          '${value.inMinutes.toString().padLeft(2, '0')}:'
          '${(value.inSeconds % 60).toString().padLeft(2, '0')}';
      final durationLabel = isAudio
          ? totalDuration > Duration.zero
                ? '${clock(position)} / ${clock(totalDuration)}'
                : '点击播放'
          : '文件 · 点击打开';
      return Container(
        margin: cardInsets,
        decoration: BoxDecoration(
          color: const Color(0xFFFAFAFB),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: const Color(0xFFE5E6E8)),
        ),
        child: InkWell(
          onTap: () => unawaited(
            isAudio ? onAudioTap(relativePath) : onOpen(relativePath),
          ),
          borderRadius: BorderRadius.circular(14),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
            child: Row(
              children: [
                Icon(
                  isAudio
                      ? playing
                            ? Icons.pause_circle_filled_rounded
                            : Icons.play_circle_fill_rounded
                      : Icons.insert_drive_file_outlined,
                  color: muted,
                  size: 26,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: ink,
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        durationLabel,
                        style: TextStyle(color: muted, fontSize: 12),
                      ),
                      if (isAudio && totalDuration > Duration.zero) ...[
                        const SizedBox(height: 5),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(2),
                          child: LinearProgressIndicator(
                            minHeight: 3,
                            value:
                                (position.inMilliseconds /
                                        totalDuration.inMilliseconds)
                                    .clamp(0.0, 1.0)
                                    .toDouble(),
                            backgroundColor: const Color(0xFFE6E8EB),
                            color: const Color(0xFF555B63),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                if (onRemove != null)
                  IconButton(
                    tooltip: '移除附件',
                    onPressed: () => unawaited(onRemove!(relativePath)),
                    constraints: const BoxConstraints.tightFor(
                      width: 44,
                      height: 44,
                    ),
                    icon: Icon(Icons.close, color: muted, size: 20),
                  ),
              ],
            ),
          ),
        ),
      );
    } catch (_) {
      return const SizedBox.shrink();
    }
  }
}

class _NoteAttachmentTile extends StatelessWidget {
  const _NoteAttachmentTile({
    required this.attachment,
    required this.pending,
    required this.ink,
    required this.muted,
    required this.onTap,
    required this.onRemove,
  });

  final NoteAttachment attachment;
  final bool pending;
  final Color ink;
  final Color muted;
  final VoidCallback onTap;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
          decoration: BoxDecoration(
            color: colors.surfaceContainerLow,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: colors.outlineVariant),
          ),
          child: Row(
            children: [
              SvgPicture.asset(
                'assets/icons/note_format/attach_file.svg',
                width: 22,
                height: 22,
                colorFilter: ColorFilter.mode(muted, BlendMode.srcIn),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      attachment.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: ink,
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      pending ? '待保存 · 点击打开' : '点击打开',
                      style: TextStyle(color: muted, fontSize: 12),
                    ),
                  ],
                ),
              ),
              if (onRemove != null)
                IconButton(
                  tooltip: '移除附件',
                  onPressed: onRemove,
                  constraints: const BoxConstraints.tightFor(
                    width: 44,
                    height: 44,
                  ),
                  icon: SvgPicture.asset(
                    'assets/icons/note_format/close.svg',
                    width: 20,
                    height: 20,
                    colorFilter: ColorFilter.mode(muted, BlendMode.srcIn),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SheetHeader extends StatelessWidget {
  const _SheetHeader({
    required this.title,
    required this.color,
    required this.onClose,
  });

  final String title;
  final Color color;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Text(
            title,
            style: TextStyle(
              color: color,
              fontSize: 22,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        IconButton(
          tooltip: '关闭',
          onPressed: onClose,
          icon: const Icon(Icons.close),
        ),
      ],
    );
  }
}

class _ChatNoteIcon extends StatelessWidget {
  const _ChatNoteIcon(this.name, {required this.color, this.size = 24});

  final String name;
  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) {
    return SvgPicture.asset(
      'assets/icons/chat_note_editor/$name.svg',
      width: size,
      height: size,
      colorFilter: ColorFilter.mode(color, BlendMode.srcIn),
    );
  }
}

class _SourceCard extends StatelessWidget {
  const _SourceCard({
    required this.path,
    required this.color,
    required this.ink,
    required this.muted,
    required this.accent,
    required this.onRemove,
  });

  final String path;
  final Color color;
  final Color ink;
  final Color muted;
  final Color accent;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final file = File(path);
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: accent.withValues(alpha: 0.2)),
      ),
      child: Row(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(9),
            child: SizedBox(
              width: 58,
              height: 58,
              child: file.existsSync()
                  ? Image.file(file, fit: BoxFit.cover)
                  : Icon(Icons.broken_image_outlined, color: muted),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '图片来源',
                  style: TextStyle(color: ink, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 4),
                Text(
                  p.basename(path),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: muted, fontSize: 12),
                ),
              ],
            ),
          ),
          if (onRemove != null)
            IconButton(
              tooltip: '移除图片来源',
              onPressed: onRemove,
              icon: const Icon(Icons.close),
            ),
        ],
      ),
    );
  }
}
