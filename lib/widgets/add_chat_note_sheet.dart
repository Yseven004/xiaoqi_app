import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../models/note.dart';
import '../models/note_editor_document.dart';
import '../models/notebook.dart';
import '../services/database_service.dart';
import '../utils/date_formatter.dart';
import 'notebook_editor_overlay.dart';

const _sheetInk = Color(0xFF20242A);
const _sheetMuted = Color(0xFF9296A0);
const _sheetDivider = Color(0xFFE9EBEF);
const _sheetChip = Color(0xFFE9ECF1);

class AddChatNoteSheet extends StatefulWidget {
  const AddChatNoteSheet({
    super.key,
    required this.notebooks,
    required this.onOpenNote,
    this.bookId,
    this.bookName = '',
    this.initialNotebookId,
    this.active = true,
    this.expanded = false,
    this.scrollController,
    this.reloadToken = 0,
    this.onToggleExpanded,
    this.onClose,
    this.onOpenTrash,
    this.onNoteActions,
    this.onCreateNote,
    this.onHeaderDragStart,
    this.onHeaderDragUpdate,
    this.onHeaderDragEnd,
  });

  final List<Notebook> notebooks;
  final Future<void> Function(Note) onOpenNote;
  final int? bookId;
  final String bookName;
  final int? initialNotebookId;
  final bool active;
  final bool expanded;
  final ScrollController? scrollController;
  final int reloadToken;
  final VoidCallback? onToggleExpanded;
  final VoidCallback? onClose;
  final Future<void> Function()? onOpenTrash;
  final Future<void> Function(Note)? onNoteActions;
  final Future<void> Function({int? notebookId, int? bookId})? onCreateNote;
  final GestureDragStartCallback? onHeaderDragStart;
  final GestureDragUpdateCallback? onHeaderDragUpdate;
  final GestureDragEndCallback? onHeaderDragEnd;

  @override
  State<AddChatNoteSheet> createState() => _AddChatNoteSheetState();
}

class _AddChatNoteSheetState extends State<AddChatNoteSheet> {
  final _db = DatabaseService();
  final _searchController = TextEditingController();
  final _ownedListScrollController = ScrollController();

  ScrollController get _listScrollController =>
      widget.scrollController ?? _ownedListScrollController;

  late List<Notebook> _notebooks = List.of(widget.notebooks);
  List<Note> _notes = const [];
  int? _filteredNotebookId;
  int _loadRevision = 0;
  bool _loading = true;
  bool _failed = false;
  bool _openingNotebookEditor = false;
  bool _openingNoteAction = false;
  bool _searchOpen = false;
  bool _filterAutomaticNotebook = false;

  @override
  void initState() {
    super.initState();
    _filteredNotebookId = widget.initialNotebookId;
    if (_filteredNotebookId == null && widget.bookId != null) {
      final linked = _notebooks.where((item) => item.bookId == widget.bookId);
      if (linked.isNotEmpty) {
        _filteredNotebookId = linked.first.id;
        _filterAutomaticNotebook = linked.first.id == null;
      }
    }
    _loadNotes();
  }

  @override
  void didUpdateWidget(covariant AddChatNoteSheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    final notebooksChanged = oldWidget.notebooks != widget.notebooks;
    if (notebooksChanged) {
      _notebooks = List.of(widget.notebooks);
      if (_filterAutomaticNotebook) {
        final linked = _notebooks.where((item) => item.bookId == widget.bookId);
        if (linked.isNotEmpty && linked.first.id != null) {
          _filteredNotebookId = linked.first.id;
          _filterAutomaticNotebook = false;
        }
      }
      if (!_notebooks.any((item) => item.id == _filteredNotebookId)) {
        _filteredNotebookId = null;
      }
    }
    if (notebooksChanged || oldWidget.reloadToken != widget.reloadToken) {
      _loadNotes(showLoading: false);
    }
  }

  @override
  void dispose() {
    _searchController.dispose();
    _ownedListScrollController.dispose();
    super.dispose();
  }

  Future<void> _loadNotes({bool showLoading = true}) async {
    final revision = ++_loadRevision;
    if (showLoading) {
      setState(() {
        _loading = true;
        _failed = false;
      });
    }
    try {
      final notebooks = await _db.queryNotebooks();
      final notes = await _db.queryAllNotes(notebookId: _filteredNotebookId);
      if (!mounted || revision != _loadRevision) return;
      setState(() {
        _notebooks = [
          ..._notebooks.where(
            (item) =>
                item.id == null &&
                !notebooks.any((saved) => saved.bookId == item.bookId),
          ),
          ...notebooks,
        ];
        if (_filterAutomaticNotebook) {
          final linked = notebooks.where(
            (item) => item.bookId == widget.bookId,
          );
          if (linked.isNotEmpty) {
            _filteredNotebookId = linked.first.id;
            _filterAutomaticNotebook = false;
          }
        }
        _notes = notes;
        _loading = false;
        _failed = false;
      });
    } catch (_) {
      if (!mounted || revision != _loadRevision) return;
      setState(() {
        _failed = true;
        _loading = false;
      });
    }
  }

  Future<void> _openNotebookEditor([Notebook? notebook]) async {
    if (_openingNoteAction ||
        _openingNotebookEditor ||
        notebook?.isDefault == true) {
      return;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    _openingNotebookEditor = true;
    try {
      final result = await showNotebookEditor(
        context: context,
        notebook: notebook,
        bookId: widget.bookId,
        bookName: widget.bookName,
      );
      if (mounted && result != null) _finishNotebookEdit(result);
    } finally {
      _openingNotebookEditor = false;
    }
  }

  void _finishNotebookEdit(Notebook notebook) {
    setState(() {
      if (notebook.isDeleted) {
        _notebooks = _notebooks
            .where((item) => item.id != notebook.id)
            .toList();
        if (_filteredNotebookId == notebook.id) {
          _filteredNotebookId = null;
          _filterAutomaticNotebook = false;
        }
      } else {
        _notebooks = [
          notebook,
          ..._notebooks.where(
            (item) =>
                item.id != notebook.id &&
                !(item.id == null && item.bookId == notebook.bookId),
          ),
        ];
        _filteredNotebookId = notebook.id;
        _filterAutomaticNotebook = false;
      }
    });
    _loadNotes();
  }

  void _selectNotebook(Notebook notebook) {
    setState(() {
      _filterAutomaticNotebook = notebook.id == null;
      _filteredNotebookId = _filteredNotebookId == notebook.id
          ? null
          : notebook.id;
      if (_filteredNotebookId != null && _listScrollController.hasClients) {
        _listScrollController.jumpTo(0);
      }
    });
    _loadNotes();
  }

  Future<void> _runNoteAction(Future<void> Function() action) async {
    if (_openingNoteAction) return;
    setState(() => _openingNoteAction = true);
    try {
      await action();
    } finally {
      if (mounted) {
        setState(() => _openingNoteAction = false);
        unawaited(_loadNotes(showLoading: false));
      }
    }
  }

  void _showNoteActions(Note note) {
    final action = widget.onNoteActions;
    if (action != null) unawaited(_runNoteAction(() => action(note)));
  }

  Future<void> _openTrash() async {
    if (_openingNoteAction) return;
    setState(() => _openingNoteAction = true);
    try {
      await widget.onOpenTrash?.call();
    } finally {
      if (mounted) setState(() => _openingNoteAction = false);
    }
  }

  String _noteDate(Note note) {
    final date = DateTime.tryParse(note.updatedAt);
    return date == null ? '' : DateFormatter.formatRelativeTime(date);
  }

  List<Note> get _visibleNotes {
    if (_filterAutomaticNotebook) return const [];
    final query = _searchController.text.trim().toLowerCase();
    return _notes
        .where((note) {
          if (_filteredNotebookId != null &&
              note.notebookId != _filteredNotebookId)
            return false;
          if (query.isEmpty || note.content.toLowerCase().contains(query)) {
            return true;
          }
          final display = noteListText(note);
          return display.title.toLowerCase().contains(query) ||
              display.preview.toLowerCase().contains(query);
        })
        .toList(growable: false);
  }

  @override
  Widget build(BuildContext context) => PopScope<void>(
    canPop:
        !widget.active || widget.onToggleExpanded == null || !widget.expanded,
    onPopInvokedWithResult: (didPop, _) {
      if (didPop || !widget.active) return;
      if (widget.expanded) {
        widget.onToggleExpanded?.call();
      }
    },
    child: SafeArea(
      top: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onVerticalDragStart: widget.onHeaderDragStart,
            onVerticalDragUpdate: widget.onHeaderDragUpdate,
            onVerticalDragEnd: widget.onHeaderDragEnd,
            child: Column(
              children: [
                if (widget.onToggleExpanded != null) _buildDragHandle(),
                _buildHeader(),
              ],
            ),
          ),
          _buildNotebookRail(),
          Expanded(child: _buildNoteList()),
        ],
      ),
    ),
  );

  Widget _buildDragHandle() => SizedBox(
    height: 28,
    child: Center(
      child: Container(
        width: 72,
        height: 6,
        decoration: BoxDecoration(
          color: const Color(0xFFD0D2D6),
          borderRadius: BorderRadius.circular(8),
        ),
      ),
    ),
  );

  Widget _buildHeader() => Padding(
    padding: const EdgeInsets.fromLTRB(20, 2, 20, 12),
    child: ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 48),
      child: Row(
        children: [
          if (widget.onClose != null)
            IconButton(
              tooltip: '返回',
              onPressed: widget.onClose,
              constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
              icon: SvgPicture.asset(
                'assets/icons/extensions/market_back.svg',
                width: 24,
                height: 24,
                colorFilter: const ColorFilter.mode(_sheetInk, BlendMode.srcIn),
              ),
            ),
          Expanded(
            child: const Text(
              '笔记',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: _sheetInk,
                fontSize: 22,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          if (widget.onOpenTrash != null)
            IconButton(
              tooltip: '回收站',
              onPressed: _openingNoteAction ? null : _openTrash,
              constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
              icon: SvgPicture.asset(
                'assets/icons/chat_note_editor/trash.svg',
                width: 24,
                height: 24,
                colorFilter: const ColorFilter.mode(_sheetInk, BlendMode.srcIn),
              ),
            ),
          if (widget.onToggleExpanded != null)
            if (widget.expanded)
              TextButton(
                onPressed: widget.onToggleExpanded,
                style: TextButton.styleFrom(
                  foregroundColor: Colors.black,
                  minimumSize: const Size(56, 48),
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                ),
                child: const Text('收起'),
              )
            else
              IconButton(
                tooltip: '展开笔记面板',
                onPressed: widget.onToggleExpanded,
                constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                icon: SvgPicture.asset(
                  'assets/images/home_composer_expand.svg',
                  width: 20,
                  height: 20,
                  excludeFromSemantics: true,
                ),
              ),
        ],
      ),
    ),
  );

  Widget _buildNotebookRail() => SizedBox(
    height: 66,
    child: Row(
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 20, right: 8),
          child: Material(
            color: Colors.white,
            elevation: 1.5,
            shadowColor: const Color(0x18000000),
            borderRadius: BorderRadius.circular(16),
            child: InkWell(
              borderRadius: BorderRadius.circular(16),
              onTap: _openNotebookEditor,
              child: SizedBox(
                width: 48,
                height: 48,
                child: Tooltip(
                  message: '新增笔记本',
                  child: Center(
                    child: SvgPicture.asset(
                      'assets/images/material_dock_to_right.svg',
                      width: 24,
                      height: 24,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        Expanded(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.only(right: 20),
            child: Row(
              children: [
                for (final notebook in _notebooks)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: _notebookChip(notebook),
                  ),
              ],
            ),
          ),
        ),
      ],
    ),
  );

  Widget _notebookChip(Notebook notebook) {
    final selected = notebook.id == null
        ? _filterAutomaticNotebook
        : !_filterAutomaticNotebook && _filteredNotebookId == notebook.id;
    return Semantics(
      button: true,
      selected: selected,
      label: notebook.name,
      hint: notebook.isDefault ? '全局默认笔记本，不关联书籍' : '长按编辑笔记本',
      onLongPress: notebook.isDefault
          ? null
          : () => _openNotebookEditor(notebook),
      child: Material(
        color: selected ? _sheetChip : Colors.white,
        elevation: selected ? 2 : 1,
        shadowColor: const Color(0x18000000),
        surfaceTintColor: Colors.white,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: () => _selectNotebook(notebook),
          onLongPress: notebook.isDefault
              ? null
              : () => _openNotebookEditor(notebook),
          child: SizedBox(
            height: 48,
            child: Container(
              constraints: const BoxConstraints(minWidth: 48),
              padding: const EdgeInsets.symmetric(horizontal: 16),
              alignment: Alignment.center,
              child: Text(
                notebook.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: _sheetInk,
                  fontSize: 17,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildNoteListBody() {
    final slivers = <Widget>[];
    if (_loading) {
      slivers.add(
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(18, 14, 18, 18),
          sliver: SliverList(
            delegate: SliverChildBuilderDelegate(
              (context, index) => Container(
                height: 94,
                margin: const EdgeInsets.only(bottom: 8),
                decoration: BoxDecoration(
                  color: _sheetChip,
                  borderRadius: BorderRadius.circular(16),
                ),
              ),
              childCount: 3,
            ),
          ),
        ),
      );
    } else if (_failed) {
      slivers.add(
        SliverFillRemaining(
          hasScrollBody: false,
          child: Center(
            child: TextButton.icon(
              onPressed: _loadNotes,
              icon: const Icon(Icons.refresh),
              label: const Text('笔记加载失败，点此重试'),
            ),
          ),
        ),
      );
    } else {
      final visibleNotes = _visibleNotes;
      if (visibleNotes.isEmpty) {
        slivers.add(
          SliverFillRemaining(
            hasScrollBody: false,
            child: Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 28),
                child: Text(
                  _searchController.text.trim().isNotEmpty
                      ? '没有找到相关笔记'
                      : _filteredNotebookId == null
                      ? '还没有笔记'
                      : '这个笔记本还没有笔记',
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: _sheetMuted, fontSize: 15),
                ),
              ),
            ),
          ),
        );
      } else {
        final pinnedNotes = visibleNotes
            .where((note) => note.isPinned)
            .toList();
        final otherNotes = visibleNotes
            .where((note) => !note.isPinned)
            .toList();
        pinnedNotes.sort(
          (a, b) => (b.pinnedAt ?? '').compareTo(a.pinnedAt ?? ''),
        );

        if (pinnedNotes.isNotEmpty) {
          slivers.add(
            SliverToBoxAdapter(child: _sectionTitle('置顶', inCard: true)),
          );
          slivers.add(_noteRows(pinnedNotes, pinned: true));
        }
        if (otherNotes.isNotEmpty) {
          if (pinnedNotes.isNotEmpty) {
            slivers.add(
              const SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: 20),
                  child: Divider(height: 1, thickness: 1, color: _sheetDivider),
                ),
              ),
            );
          }
          slivers.add(_noteRows(otherNotes));
        }
        slivers.add(const SliverToBoxAdapter(child: SizedBox(height: 150)));
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(child: _sectionTitle('所有笔记')),
            Padding(
              padding: const EdgeInsets.only(right: 22),
              child: IconButton(
                tooltip: _searchOpen ? '关闭搜索' : '搜索笔记',
                onPressed: () => setState(() {
                  _searchOpen = !_searchOpen;
                  if (!_searchOpen) _searchController.clear();
                }),
                constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                icon: SvgPicture.asset(
                  _searchOpen
                      ? 'assets/icons/chat_note_editor/x.svg'
                      : 'assets/images/reading_sidebar_search.svg',
                  width: 20,
                  height: 20,
                  colorFilter: const ColorFilter.mode(
                    _sheetInk,
                    BlendMode.srcIn,
                  ),
                ),
              ),
            ),
          ],
        ),
        if (_searchOpen)
          Padding(
            padding: const EdgeInsets.fromLTRB(22, 0, 22, 12),
            child: TextField(
              controller: _searchController,
              onChanged: (_) => setState(() {}),
              textInputAction: TextInputAction.search,
              decoration: const InputDecoration(
                hintText: '搜索标题或正文',
                isDense: true,
              ),
            ),
          ),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(22, 0, 22, 24),
            child: Material(
              color: Colors.white,
              elevation: 2.5,
              shadowColor: const Color(0x1A000000),
              surfaceTintColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
                side: const BorderSide(color: Color(0xFFEFF0F3)),
              ),
              clipBehavior: Clip.antiAlias,
              child: CustomScrollView(
                controller: _listScrollController,
                slivers: slivers,
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildNoteList() => Stack(
    children: [
      _buildNoteListBody(),
      if (widget.onCreateNote != null)
        Positioned(
          right: 22,
          bottom: 28 + MediaQuery.paddingOf(context).bottom,
          child: _buildCreateButton(),
        ),
    ],
  );

  Widget _buildCreateButton() => Semantics(
    button: true,
    label: '新建笔记',
    child: Material(
      color: _sheetInk,
      elevation: 3,
      shadowColor: const Color(0x33000000),
      shape: const CircleBorder(),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: _openingNoteAction ? null : _createNote,
        child: const SizedBox(
          width: 56,
          height: 56,
          child: Icon(Icons.add, size: 26, color: Colors.white),
        ),
      ),
    ),
  );

  void _createNote() {
    final callback = widget.onCreateNote;
    if (callback == null) return;
    unawaited(
      _runNoteAction(
        () => callback(
          notebookId: _filterAutomaticNotebook ? null : _filteredNotebookId,
          bookId: _filterAutomaticNotebook ? widget.bookId : null,
        ),
      ),
    );
  }

  Widget _sectionTitle(String title, {bool inCard = false}) => Padding(
    padding: EdgeInsets.fromLTRB(inCard ? 8 : 30, 10, 22, 12),
    child: Text(
      title,
      style: const TextStyle(
        color: _sheetInk,
        fontSize: 17,
        fontWeight: FontWeight.w600,
      ),
    ),
  );

  Widget _noteRows(List<Note> notes, {bool pinned = false}) => SliverList(
    delegate: SliverChildBuilderDelegate((context, index) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (index > 0)
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 20),
              child: Divider(height: 1, thickness: 1, color: _sheetDivider),
            ),
          _noteTile(notes[index], pinned: pinned),
        ],
      );
    }, childCount: notes.length),
  );

  Widget _noteTile(Note note, {bool pinned = false}) {
    final display = noteListText(note);
    return InkWell(
      onTap: _openingNoteAction
          ? null
          : () => _runNoteAction(() => widget.onOpenNote(note)),
      onLongPress: widget.onNoteActions == null || _openingNoteAction
          ? null
          : () => _showNoteActions(note),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                if (pinned) ...[
                  const Icon(
                    Icons.push_pin_outlined,
                    size: 20,
                    color: _sheetInk,
                  ),
                  const SizedBox(width: 12),
                ],
                Expanded(
                  child: Text(
                    display.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: _sheetInk,
                      fontSize: 17,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Text(
                  _noteDate(note),
                  style: const TextStyle(color: _sheetMuted, fontSize: 12),
                ),
                if (widget.onNoteActions != null)
                  IconButton(
                    tooltip: '笔记操作',
                    onPressed: _openingNoteAction
                        ? null
                        : () => _showNoteActions(note),
                    constraints: const BoxConstraints(
                      minWidth: 48,
                      minHeight: 48,
                    ),
                    icon: SvgPicture.asset(
                      'assets/icons/chat_note_editor/dots-three-vertical.svg',
                      width: 20,
                      height: 20,
                      colorFilter: const ColorFilter.mode(
                        _sheetInk,
                        BlendMode.srcIn,
                      ),
                    ),
                  ),
              ],
            ),
            if (display.preview.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(
                display.preview,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: _sheetMuted,
                  fontSize: 14,
                  height: 1.4,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
