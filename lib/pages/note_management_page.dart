import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../features/capabilities/data/capability_cloud_sync.dart';
import '../models/note.dart';
import '../models/note_editor_document.dart';
import '../models/note_editor_result.dart';
import '../models/notebook.dart';
import '../services/database_service.dart';
import '../widgets/add_chat_note_sheet.dart';
import '../widgets/learning_controls.dart';
import '../widgets/app_toast.dart';
import '../widgets/companion_annotation_sheet.dart';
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

  Future<void> _openNote(Note note) async {
    final id = note.id;
    if (id == null) return;
    final revision = _accountRevision.value;
    FocusManager.instance.primaryFocus?.unfocus();
    try {
      final current = await _db.getNoteById(id);
      if (!mounted || revision != _accountRevision.value) return;
      if (current == null || current.isDeleted != 0) {
        _reload();
        return;
      }
      if (canOpenNoteEditor(current)) {
        final result = await Navigator.of(context, rootNavigator: true)
            .push<NoteEditorResult>(
              MaterialPageRoute(
                builder: (_) => guardPrivateAnnotationContent(
                  revision,
                  NoteEditorPage(noteId: current.id),
                ),
              ),
            );
        if (result?.changed == true) _reload();
        return;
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
      _reload();
    } catch (_) {
      if (mounted) AppToast.show(context, '笔记暂时无法打开，请重试');
    }
  }

  Future<void> _createNote({int? notebookId, int? taskId, int? bookId}) async {
    final revision = _accountRevision.value;
    FocusManager.instance.primaryFocus?.unfocus();
    try {
      final result = await Navigator.of(context, rootNavigator: true)
          .push<NoteEditorResult>(
            MaterialPageRoute(
              builder: (_) => guardPrivateAnnotationContent(
                revision,
                NoteEditorPage(
                  notebookId: notebookId,
                  taskId: taskId,
                  bookId: bookId,
                  bookName: widget.initialBookName,
                ),
              ),
            ),
          );
      if (result?.changed == true) _reload();
    } catch (_) {
      if (mounted) AppToast.show(context, '编辑器暂时无法打开，请重试');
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
              ('edit', '编辑'),
              ('pin', note.isPinned ? '取消置顶' : '置顶'),
              ('move', '移动到其他笔记本'),
              ('sources', '来源与引用'),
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
        case 'edit':
          await _openNote(note);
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
        case 'sources':
          await _showSources(note);
          break;
        case 'delete':
          final confirmed = await showLearningDialog<bool>(
            context: context,
            builder: (dialogContext) => AlertDialog(
              title: const Text('移入回收站？'),
              content: const Text('笔记会保留 30 天。'),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext, false),
                  child: const Text('取消'),
                ),
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext, true),
                  child: const Text('移入回收站'),
                ),
              ],
            ),
          );
          if (confirmed == true && revision == _accountRevision.value) {
            await _db.softDelete(note.id!);
          }
          break;
      }
    } catch (_) {
      if (mounted) AppToast.show(context, '操作失败，请重试');
    }
  }

  Future<void> _showSources(Note note) async {
    final revision = _accountRevision.value;
    final notes = await _db.queryAllNotes();
    if (!mounted || revision != _accountRevision.value) return;
    await showLearningSheet<void>(
      context: context,
      isScrollControlled: true,

      builder: (sheetContext) => guardPrivateAnnotationContent(
        revision,
        SizedBox(
          height: MediaQuery.sizeOf(sheetContext).height * 0.85,
          child: StatefulBuilder(
            builder: (context, refresh) => _NoteDetail(
              key: ValueKey(_reloadToken),
              note: note,
              database: _db,
              onAddRelation: () async {
                await _addRelation(note, notes);
                if (sheetContext.mounted) refresh(() => _reloadToken++);
              },
              onRemoveRelation: (target) async {
                try {
                  await _db.removeNoteRelation(
                    noteId: note.id!,
                    relatedNoteId: target.id!,
                  );
                  if (sheetContext.mounted) refresh(() => _reloadToken++);
                } catch (_) {
                  if (context.mounted) AppToast.show(context, '移除引用失败，请重试');
                }
              },
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _addRelation(Note note, List<Note> notes) async {
    final revision = _accountRevision.value;
    final candidates = notes.where((item) => item.id != note.id).toList();
    if (candidates.isEmpty) {
      AppToast.show(context, '暂无可引用的其他笔记');
      return;
    }
    final target = await showLearningSheet<Note>(
      context: context,
      builder: (sheetContext) => guardPrivateAnnotationContent(
        revision,
        ListView(
          shrinkWrap: true,
          children: [
            for (final item in candidates)
              ListTile(
                title: Text(
                  noteListText(item).title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                onTap: () => Navigator.pop(sheetContext, item),
              ),
          ],
        ),
      ),
    );
    if (target?.id == null || revision != _accountRevision.value) return;
    try {
      await _db.addNoteRelation(noteId: note.id!, relatedNoteId: target!.id!);
    } catch (_) {
      if (mounted) AppToast.show(context, '添加引用失败，请重试');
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
          )),
          taskId: widget.taskId,
          initialNotebookId: widget.initialNotebookId,
          bookId: widget.initialBookId,
          bookName: widget.initialBookName,
          active: widget.active,
          expanded: !widget.asPanel || _expanded,
          scrollController: scrollController,
          reloadToken: _reloadToken,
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

class _NoteDetail extends StatelessWidget {
  const _NoteDetail({
    super.key,
    required this.note,
    required this.database,
    required this.onAddRelation,
    required this.onRemoveRelation,
  });

  final Note note;
  final DatabaseService database;
  final VoidCallback onAddRelation;
  final ValueChanged<Note> onRemoveRelation;

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(24, 24, 24, 96),
      children: [
        Text(
          note.title.trim().isEmpty ? '未命名笔记' : note.title,
          style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 12),
        Text(
          note.content.trim().isEmpty ? '暂无正文' : note.content.trim(),
          style: const TextStyle(
            fontSize: 16,
            height: 1.7,
            color: Color(0xFF333333),
          ),
        ),
        const SizedBox(height: 28),
        _DetailSection(
          title: '主要来源',
          child: Text(
            note.bookName.trim().isEmpty
                ? '无来源'
                : '${note.bookName}${note.bookPage.trim().isEmpty ? '' : ' · 第 ${note.bookPage} 页'}',
            style: const TextStyle(fontSize: 14),
          ),
        ),
        _DetailSection(
          title: '引用书籍',
          child: FutureBuilder<List<Map<String, Object?>>>(
            future: database.queryNoteBookReferences(note.id ?? -1),
            builder: (context, snapshot) {
              final rows = snapshot.data ?? const <Map<String, Object?>>[];
              if (rows.isEmpty) return const Text('暂无引用书籍');
              return Wrap(
                spacing: 8,
                runSpacing: 8,
                children: rows
                    .map(
                      (row) => Chip(
                        label: Text(row['book_name'] as String? ?? '未知书籍'),
                      ),
                    )
                    .toList(),
              );
            },
          ),
        ),
        _DetailSection(
          title: '引用笔记',
          trailing: TextButton.icon(
            onPressed: onAddRelation,
            icon: const Icon(Icons.add, size: 17),
            label: const Text('添加'),
          ),
          child: FutureBuilder<List<Note>>(
            future: database.queryLinkedNotes(note.id ?? -1),
            builder: (context, snapshot) {
              final notes = snapshot.data ?? const <Note>[];
              if (notes.isEmpty) return const Text('暂无引用笔记');
              return Column(
                children: notes
                    .map(
                      (item) => ListTile(
                        contentPadding: EdgeInsets.zero,
                        dense: true,
                        title: Text(
                          noteListText(item).title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: item.isDeleted == 1
                            ? const Text('笔记已删除')
                            : null,
                        trailing: IconButton(
                          tooltip: '移除引用',
                          onPressed: () => onRemoveRelation(item),
                          icon: const Icon(Icons.close, size: 18),
                        ),
                      ),
                    )
                    .toList(),
              );
            },
          ),
        ),
        _DetailSection(
          title: '反向链接',
          child: FutureBuilder<List<Note>>(
            future: database.queryBacklinks(note.id ?? -1),
            builder: (context, snapshot) {
              final notes = snapshot.data ?? const <Note>[];
              if (notes.isEmpty) return const Text('暂无反向链接');
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: notes
                    .map(
                      (item) => Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Text(
                          item.isDeleted == 1
                              ? '笔记已删除'
                              : noteListText(item).title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    )
                    .toList(),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _DetailSection extends StatelessWidget {
  const _DetailSection({
    required this.title,
    required this.child,
    this.trailing,
  });

  final String title;
  final Widget child;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(
                    fontSize: 13,
                    color: Color(0xFF777777),
                  ),
                ),
              ),
              ?trailing,
            ],
          ),
          const SizedBox(height: 8),
          child,
        ],
      ),
    );
  }
}
