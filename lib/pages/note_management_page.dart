import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../features/capabilities/data/capability_cloud_sync.dart';
import '../models/note.dart';
import '../models/note_editor_document.dart';
import '../models/note_editor_result.dart';
import '../models/notebook.dart';
import '../services/database_service.dart';
import '../services/note_list_preferences.dart';
import '../widgets/add_chat_note_sheet.dart';
import '../widgets/learning_controls.dart';
import '../widgets/app_toast.dart';
import '../widgets/companion_annotation_sheet.dart';
import '../widgets/note_recycle_dialog.dart';
import 'ai_note_detail_page.dart';
import 'note_editor_page.dart';
import 'photo_note_detail_page.dart';
import 'text_note_detail_page.dart';

/// Shared note panel for home and reading companion.
class NoteManagementPage extends StatefulWidget {
  const NoteManagementPage({
    super.key,
    this.initialBookId,
    this.taskId,
    this.initialBookName = '',
    this.initialNotebookId,
    this.asPanel = false,
    this.active = true,
    this.onClose,
  });

  final int? initialBookId, taskId;
  final String initialBookName;
  final int? initialNotebookId;
  final bool asPanel;
  final bool active;
  final VoidCallback? onClose;

  @override
  State<NoteManagementPage> createState() => _NoteManagementPageState();
}

class _NoteManagementPageState extends State<NoteManagementPage> {
  final _db = DatabaseService();
  final _sheetController = DraggableScrollableController();
  final _accountRevision = CapabilityCloudSync.instance.emailSessionRevision;

  int _reloadToken = 0;
  NoteListPreferences? _browserPreferences;
  bool _expanded = false;
  double _compactSize = 0.6;
  double _availableHeight = 1;
  double _headerDragStartSize = 0.6;

  @override
  void initState() {
    super.initState();
    _accountRevision.addListener(_reloadForAccount);
  }

  @override
  void didUpdateWidget(covariant NoteManagementPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.taskId != oldWidget.taskId ||
        widget.initialBookId != oldWidget.initialBookId) {
      _browserPreferences = null;
    }
    if (widget.active && !oldWidget.active) {
      _reloadToken++;
    }
  }

  @override
  void dispose() {
    _accountRevision.removeListener(_reloadForAccount);
    _sheetController.dispose();
    super.dispose();
  }

  void _reloadForAccount() {
    setState(() {
      _browserPreferences = null;
      _reloadToken++;
    });
  }

  void _reload() {
    if (mounted) setState(() => _reloadToken++);
  }

  void _setExpanded(bool expanded) {
    if (!_sheetController.isAttached) return;
    final target = expanded ? 1.0 : _compactSize;
    if (MediaQuery.disableAnimationsOf(context)) {
      _sheetController.jumpTo(target);
    } else {
      unawaited(
        _sheetController.animateTo(
          target,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeInOutCubic,
        ),
      );
    }
  }

  void _beginHeaderDrag(DragStartDetails details) {
    if (_sheetController.isAttached) {
      _headerDragStartSize = _sheetController.size;
    }
  }

  void _dragHeader(DragUpdateDetails details) {
    if (!_sheetController.isAttached) return;
    final next =
        _sheetController.size - (details.primaryDelta ?? 0) / _availableHeight;
    _sheetController.jumpTo(next.clamp(_compactSize, 1.0).toDouble());
  }

  void _endHeaderDrag(DragEndDetails details) {
    if (!_sheetController.isAttached) return;
    final velocity = details.primaryVelocity ?? 0;
    if (velocity > 350 &&
        _headerDragStartSize <= _compactSize + 0.01 &&
        _sheetController.size <= _compactSize + 0.01) {
      Navigator.of(context).maybePop();
      return;
    }
    final distance =
        (_sheetController.size - _headerDragStartSize) * _availableHeight;
    _setExpanded(
      velocity.abs() > 350
          ? velocity < 0
          : distance.abs() >= 48
          ? distance > 0
          : _sheetController.size >= (_compactSize + 1) / 2,
    );
  }

  Future<int?> _openNote(Note note) async {
    final id = note.id;
    if (id == null) return null;
    final revision = _accountRevision.value;
    FocusManager.instance.primaryFocus?.unfocus();
    try {
      final current = await _db.getNoteById(id);
      if (!mounted || revision != _accountRevision.value) return null;
      if (current == null || current.isDeleted != 0) {
        _reload();
        return null;
      }
      if (canOpenNoteEditor(current)) {
        final result = await Navigator.of(context, rootNavigator: true)
            .push<NoteEditorResult>(
              MaterialPageRoute(
                builder: (_) => guardPrivateAnnotationContent(
                  revision,
                  NoteEditorPage(
                    noteId: current.id,
                    browserPreferences: _browserPreferences,
                  ),
                ),
              ),
            );
        if (!mounted || revision != _accountRevision.value) return null;
        return result?.note?.notebookId ?? current.notebookId;
      }
      final detail = switch (current.type) {
        'photo' => PhotoNoteDetailPage(note: current),
        'annotated_note' when current.photoPath.isNotEmpty =>
          PhotoNoteDetailPage(note: current),
        'ai_generated' => AiNoteDetailPage(note: current),
        _ => TextNoteDetailPage(note: current),
      };
      await Navigator.of(context, rootNavigator: true).push<void>(
        MaterialPageRoute(
          builder: (_) => guardPrivateAnnotationContent(revision, detail),
        ),
      );
      return mounted && revision == _accountRevision.value
          ? current.notebookId
          : null;
    } catch (_) {
      if (mounted) AppToast.show(context, '笔记暂时无法打开，请重试');
      return null;
    }
  }

  Future<int?> _createNote({int? notebookId, int? taskId, int? bookId}) async {
    final revision = _accountRevision.value;
    FocusManager.instance.primaryFocus?.unfocus();
    try {
      final result = await Navigator.of(context, rootNavigator: true)
          .push<NoteEditorResult>(
            MaterialPageRoute(
              builder: (_) => guardPrivateAnnotationContent(
                revision,
                NoteEditorPage(
                  browserPreferences: _browserPreferences,
                  notebookId: notebookId,
                  taskId: taskId,
                  bookId: bookId,
                  bookName: widget.initialBookName,
                ),
              ),
            ),
          );
      return mounted && revision == _accountRevision.value
          ? result?.note?.notebookId
          : null;
    } catch (_) {
      if (mounted) AppToast.show(context, '编辑器暂时无法打开，请重试');
      return null;
    }
  }

  Future<void> _noteActions(Note note, VoidCallback select) async {
    final revision = _accountRevision.value;
    final action = await showLearningSheet<String>(
      context: context,
      builder: (sheetContext) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            ListTile(
              title: Text(
                noteListText(note).title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                ),
              ),
              trailing: const CloseButton(),
            ),
            const Divider(height: 1, thickness: .5, indent: 20, endIndent: 20),
            for (final item in [
              ('select', '选择'),
              ('pin', note.isPinned ? '取消置顶' : '置顶'),
              ('move', '移动到其他笔记本'),
              ('delete', '移入回收站'),
            ])
              ListTile(
                title: Text(
                  item.$2,
                  style: item.$1 == 'delete'
                      ? TextStyle(color: Colors.red.shade800)
                      : null,
                ),
                onTap: () => Navigator.pop(sheetContext, item.$1),
              ),
          ],
        ),
      ),
    );
    if (!mounted ||
        action == null ||
        note.id == null ||
        revision != _accountRevision.value) {
      return;
    }
    try {
      switch (action) {
        case 'select':
          select();
          return;
        case 'pin':
          await _db.setNotePinned(note.id!, !note.isPinned);
          break;
        case 'move':
          final updatedNotebooks = await _db.queryNotebooks();
          if (!mounted) return;
          final target = await showLearningSheet<Notebook>(
            context: context,
            builder: (sheetContext) => SafeArea(
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final notebook in updatedNotebooks)
                    ListTile(
                      title: Text(notebook.name),
                      selected: notebook.id == note.notebookId,
                      onTap: () => Navigator.pop(sheetContext, notebook),
                    ),
                ],
              ),
            ),
          );
          if (target?.id != null && revision == _accountRevision.value) {
            await _db.moveNoteToNotebook(note.id!, target!.id!);
          }
          break;
        case 'delete':
          if (await confirmNoteRecycle(context)) {
            await _db.softDelete(note.id!);
          }
          break;
      }
    } catch (_) {
      if (mounted) AppToast.show(context, '操作失败，请重试');
    }
  }

  Widget _surface(ScrollController? scrollController) {
    return ClipRRect(
      borderRadius: BorderRadius.vertical(
        top: Radius.circular(widget.asPanel && !_expanded ? 28 : 0),
      ),
      child: Material(
        color: Colors.white,
        child: AddChatNoteSheet(
          key: ValueKey((
            _accountRevision.value,
            widget.taskId,
            widget.initialBookId,
            widget.initialNotebookId,
          )),
          taskId: widget.taskId,
          initialNotebookId: widget.initialNotebookId,
          bookId: widget.initialBookId,
          bookName: widget.initialBookName,
          active: widget.active,
          expanded: !widget.asPanel || _expanded,
          scrollController: scrollController,
          reloadToken: _reloadToken,
          onPreferencesLoaded: (prefs) => _browserPreferences = prefs,
          onToggleExpanded: widget.asPanel
              ? () => _setExpanded(!_expanded)
              : null,
          onClose:
              widget.onClose ??
              (widget.asPanel ? () => Navigator.maybePop(context) : null),
          onHeaderDragUpdate: widget.asPanel ? _dragHeader : null,
          onHeaderDragStart: widget.asPanel ? _beginHeaderDrag : null,
          onHeaderDragEnd: widget.asPanel ? _endHeaderDrag : null,
          onOpenNote: _openNote,
          onNoteActions: _noteActions,
          onCreateNote: _createNote,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      bottom: false,
      child: LayoutBuilder(
        builder: (context, constraints) {
          if (!widget.asPanel) return _surface(null);
          final media = MediaQuery.of(context);
          _availableHeight = math.max(1.0, constraints.maxHeight);
          _compactSize = media.size.height < 520 ? .88 : .62;
          return NotificationListener<DraggableScrollableNotification>(
            onNotification: (notification) {
              if (notification.depth != 0) return false;
              final expanded = notification.extent >= (_compactSize + 1) / 2;
              if (_expanded != expanded) {
                setState(() => _expanded = expanded);
              }
              return false;
            },
            child: Align(
              alignment: Alignment.bottomCenter,
              child: DraggableScrollableSheet(
                controller: _sheetController,
                initialChildSize: _compactSize,
                minChildSize: _compactSize,
                maxChildSize: 1,
                expand: false,
                snap: true,
                snapAnimationDuration: MediaQuery.disableAnimationsOf(context)
                    ? const Duration(milliseconds: 1)
                    : const Duration(milliseconds: 220),
                shouldCloseOnMinExtent: false,
                builder: (context, scrollController) =>
                    _surface(scrollController),
              ),
            ),
          );
        },
      ),
    );
  }
}
