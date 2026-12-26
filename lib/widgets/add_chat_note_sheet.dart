import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show MissingPluginException;

import '../features/capabilities/presentation/official_tool_scope.dart';
import 'learning_glyph.dart';
import 'learning_controls.dart';
import '../features/capabilities/data/capability_cloud_sync.dart';
import '../models/note.dart';
import '../models/note_editor_document.dart';
import '../models/notebook.dart';
import '../services/database_service.dart';
import '../services/learning_space_store.dart';
import '../services/note_list_preferences.dart';
import '../utils/date_formatter.dart';
import 'app_toast.dart';
import 'book_editor_dialog.dart';
import 'companion_annotation_sheet.dart';
import 'learning_art.dart';
import 'media_outline.dart';
import 'note_recycle_dialog.dart';
import 'note_write_feedback.dart';
import 'notebook_cover.dart';
import 'notebook_editor_overlay.dart';

import '../services/note_editor_backend.dart' show editorResourceFile;

part 'notebook_manager.dart';

const _heading = TextStyle(
  fontWeight: FontWeight.w700,
  fontSize: 16,
  color: Color(0xff191919),
);
const _muted = TextStyle(color: Color(0xff666666), fontSize: 12);
const _summary = TextStyle(color: Color(0xff262626), fontSize: 12);

// Use the same row for both directions. The checkmark and caption describe
// the current sort, while the menu result is the order after the tap.
List<PopupMenuEntry<NoteListOrder>> _sortChoices(
  NoteListOrder order, {
  required bool notebooks,
}) => [
  learningMenuChoice(
    value: NoteListOrder.updated,
    checked: order == NoteListOrder.updated,
    child: Text(NoteListOrder.updated.label),
  ),
  learningMenuChoice(
    value: order.nextCreation,
    checked: order.byCreation,
    child: Semantics(
      hint: '点按切换为${order.nextCreation.direction}',
      child: Wrap(
        spacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(NoteListOrder.newest.label),
          if (order.byCreation) Text(order.direction, style: _muted),
        ],
      ),
    ),
  ),
  learningMenuChoice(
    value: NoteListOrder.name,
    checked: order == NoteListOrder.name,
    child: Text(
      notebooks ? NoteListOrder.name.notebookLabel : NoteListOrder.name.label,
    ),
  ),
];

Widget _sortGlyph(
  NoteListOrder order, {
  required bool notebooks,
  double? size,
}) => Transform.flip(
  flipY: order == NoteListOrder.oldest,
  child: LearningGlyph(
    notebooks && !order.byCreation ? Mark.order : Mark.sort,
    size: size,
  ),
);

/// The notes browser returns the notebook id after editing. The standalone
/// excerpt picker completes without reporting a browsing destination.
class AddChatNoteSheet<T> extends StatefulWidget {
  const AddChatNoteSheet({
    super.key,
    this.taskId,
    this.bookId,
    this.bookName = '',
    this.initialNotebookId,
    this.onPreferencesLoaded,
    required this.onOpenNote,
    required this.onNoteActions,
    required this.onCreateNote,
    this.active = true,
    this.choosingTarget = false,
    this.expanded = false,
    this.scrollController,
    this.reloadToken = 0,
    this.onToggleExpanded,
    this.onClose,
    this.onHeaderDragStart,
    this.onHeaderDragUpdate,
    this.onHeaderDragEnd,
  });
  final int? taskId, bookId, initialNotebookId;
  final ValueChanged<NoteListPreferences>? onPreferencesLoaded;
  final String bookName;
  final bool active, expanded, choosingTarget;
  final int reloadToken;
  final ScrollController? scrollController;
  final VoidCallback? onClose, onToggleExpanded;
  final GestureDragStartCallback? onHeaderDragStart;
  final GestureDragUpdateCallback? onHeaderDragUpdate;
  final GestureDragEndCallback? onHeaderDragEnd;
  final Future<T> Function(Note) onOpenNote;
  final Future<void> Function(Note, VoidCallback) onNoteActions;
  final Future<T> Function({int? notebookId, int? taskId, int? bookId})
  onCreateNote;
  @override
  State<AddChatNoteSheet<T>> createState() => _SheetState<T>();
}

class _SheetState<T> extends State<AddChatNoteSheet<T>>
    with WidgetsBindingObserver, BookEditorInputFocus {
  final db = DatabaseService();
  final search = TextEditingController();
  final focus = FocusNode();
  @override
  Iterable<(FocusNode, TextEditingController)> get editorInputs => [
    (focus, search),
  ];
  final selected = <int>{};
  List<Notebook> books = [];
  List<Note> notes = [];
  Map<int, ({String path, bool video})> previews = {};
  LearningTask? task;
  NoteListPreferences? preferences;
  late int? requested = widget.initialNotebookId;
  int? filter;
  bool get unavailable => (requested ?? 0) > 0 && filter == null;
  bool searching = false,
      loading = true,
      error = false,
      busy = false,
      selecting = false;
  int generation = 0;
  NoteListOrder order = NoteListOrder.updated;
  NoteListOrder bookOrder = NoteListOrder.updated;
  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(AddChatNoteSheet<T> old) {
    super.didUpdateWidget(old);
    if (old.reloadToken != widget.reloadToken) _load();
  }

  @override
  void dispose() {
    focus.dispose();
    search.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final ticket = ++generation;
    try {
      LearningTask? current;
      if (widget.taskId != null || widget.bookId != null) {
        final store = await LearningSpaceStore.open();
        current = (await store.tasks())
            .where(
              (t) => widget.taskId != null
                  ? t.id == widget.taskId
                  : t.bookId == widget.bookId,
            )
            .firstOrNull;
        if (current == null && widget.taskId != null) throw StateError('任务已移除');
      }
      if (loading && !widget.choosingTarget) {
        try {
          final prefs = await NoteListPreferences.load(
            taskId: current?.id,
            bookId: widget.bookId,
          );
          if (!mounted || ticket != generation) return;
          preferences = prefs;
          requested ??= prefs?.notebook;
          order = prefs?.notes ?? order;
          bookOrder = prefs?.books ?? bookOrder;
        } on MissingPluginException {
          // The panel remains usable on platforms without local preferences.
        }
      }
      final loaded = await (
        db.queryNotebooks(taskId: current?.id),
        db.queryAllNotes(taskId: current?.id),
      ).wait;
      if (!mounted || ticket != generation) return;
      final images = await db.notePreviewMedia(
        loaded.$2.where((n) => n.photoPath.isEmpty).map((n) => n.id!),
      );
      if (!mounted || ticket != generation) return;
      final initial = widget.initialNotebookId;
      final firstLoad = loading;
      if (loading && initial != null && loaded.$1.any((b) => b.id == initial)) {
        unawaited(_remember(preferences?.select(initial)));
      }
      setState(() {
        task = current;
        books = loaded.$1;
        bookOrder.sortNotebooks(books);
        notes = widget.choosingTarget
            ? loaded.$2.where(acceptsChatExcerpt).toList()
            : loaded.$2;
        previews = images;
        filter = books.any((b) => b.id == requested) ? requested : null;
        if (widget.choosingTarget) requested = filter;
        if (selecting) selected.retainAll(visible.map((n) => n.id!));
        loading = error = false;
      });
      final prefs = preferences;
      if (firstLoad && prefs != null) widget.onPreferencesLoaded?.call(prefs);
    } catch (_) {
      if (mounted && ticket == generation) setState(() => error = true);
    }
  }

  Future<void> _perform(Future<void> Function() action) async {
    if (busy) return;
    setState(() => busy = true);
    focus.unfocus();
    try {
      await action();
    } catch (_) {
      if (mounted) AppToast.show(context, '操作未完成，请重试');
    } finally {
      if (mounted) await _load();
      if (mounted) setState(() => busy = false);
    }
  }

  void _clear() {
    setState(() {
      search.clear();
      searching = false;
      focus.unfocus();
    });
  }

  Future<void> _remember(Future<bool>? change) async {
    if (change == null) return;
    try {
      if (await change) return;
    } catch (_) {
      // Keep the current view even when the preference could not be saved.
    }
    if (mounted) AppToast.show(context, '本次选择仅在当前页面生效');
  }

  void _select(int? id, {bool scroll = true}) {
    setState(() {
      requested = id ?? 0;
      filter = id;
      selected.clear();
      selecting = false;
    });
    unawaited(_remember(preferences?.select(id)));
    if (scroll && widget.scrollController?.hasClients == true) {
      widget.scrollController!.jumpTo(0);
    }
  }

  Future<void> _manager() => _perform(_openManager);

  void _onNotebookSaved(Notebook book) {
    if (!mounted ||
        widget.choosingTarget ||
        !book.isActive ||
        book.id == null ||
        (task != null && book.taskId != task!.id)) {
      return;
    }
    _select(book.id);
  }

  Future<void> _openManager({int? select}) async {
    final revision = CapabilityCloudSync.instance.emailSessionRevision.value;
    final id = await Navigator.of(context).push<int>(
      MaterialPageRoute(
        builder: (_) => guardPrivateAnnotationContent(
          revision,
          _NotebookManager(
            task: task,
            select: select,
            initialOrder: bookOrder,
            onSaved: _onNotebookSaved,
            onSort: (next) {
              if (!mounted) return;
              bookOrder = next;
              unawaited(_remember(preferences?.sort(next, notebooks: true)));
            },
          ),
        ),
      ),
    );
    if (mounted &&
        revision == CapabilityCloudSync.instance.emailSessionRevision.value &&
        id != null) {
      _select(id);
    }
  }

  Future<void> _open(Note note) => _perform(() async {
    // The editor route might never return if the app is closed while writing.
    final id = note.notebookId;
    if (!widget.choosingTarget && id != null && id != filter) {
      await _remember(preferences?.select(id));
      if (!mounted) return;
    }
    await _afterEditor(await widget.onOpenNote(note));
  });

  Future<void> _afterEditor(T result) async {
    if (!mounted ||
        widget.choosingTarget ||
        result is! int ||
        result == filter) {
      return;
    }
    // A move inside the editor can take the note outside this task.
    if (task != null && !books.any((book) => book.id == result)) {
      final saved = await db.getNotebookById(result);
      if (!mounted || saved?.taskId != task?.id || saved?.isActive != true) {
        return;
      }
    }
    _select(result, scroll: false);
  }

  Future<void> _create() => _perform(() async {
    final currentBooks = widget.choosingTarget
        ? books
        : await db.queryNotebooks(taskId: task?.id);
    if (!mounted) return;
    int? id = requested == 0 ? null : requested;
    if (!widget.choosingTarget &&
        (requested ?? 0) > 0 &&
        !currentBooks.any((b) => b.id == requested)) {
      if (currentBooks.isEmpty) {
        final created = await showNotebookEditor(
          context: context,
          taskId: task?.id,
        );
        if (!mounted || created == null || created.taskId != task?.id) return;
        id = created.id;
      } else {
        bookOrder.sortNotebooks(currentBooks);
        id = await _chooseBook(context, currentBooks, '原笔记本不可用，请重新选择');
      }
      if (!mounted || id == null) return;
      _select(id);
    } else if (task != null && id == null && currentBooks.isNotEmpty) {
      final last = await db.lastTaskNotebook(task!.id);
      if (!mounted) return;
      id = currentBooks.length == 1
          ? currentBooks.single.id
          : currentBooks.any((b) => b.id == last)
          ? last
          : requested == 0 && !widget.choosingTarget
          ? _taskDefault(currentBooks)
          : await _chooseBook(context, currentBooks, '保存到笔记本');
      if (id == null || !mounted) return;
    } else if (id == null &&
        requested == 0 &&
        !widget.choosingTarget &&
        task == null &&
        widget.bookId == null) {
      // If a legacy database has no default yet, the first save creates it.
      id = currentBooks.where((book) => book.isDefault).firstOrNull?.id;
    }
    final saved = await widget.onCreateNote(
      notebookId: id,
      taskId: task?.id,
      bookId: task == null && id == null ? widget.bookId : null,
    );
    await _afterEditor(saved);
  });

  // Same fallback as _ensureTaskBook when there is no last task write.
  int? _taskDefault(List<Notebook> available) => available.reduce((a, b) {
    final newer = a.updatedAt.compareTo(b.updatedAt);
    return newer > 0 || (newer == 0 && a.id! > b.id!) ? a : b;
  }).id;
  void _endSelection() {
    selected.clear();
    selecting = false;
  }

  Future<void> _recycle() async {
    if (busy) return;
    final results = visible.map((n) => n.id!).toSet();
    final ids = selected.intersection(results);
    if (ids.isEmpty) return;
    final scope = ids.length != results.length
        ? '选中的'
        : search.text.trim().isNotEmpty
        ? '搜索到的'
        : '当前列表中的';
    if (!await confirmNoteRecycle(
          context,
          target: '$scope ${ids.length} 条笔记',
        ) ||
        !mounted) {
      return;
    }
    var recycled = false;
    await _perform(() async {
      await db.softDeleteNotes(ids);
      recycled = true;
    });
    if (mounted && recycled) setState(_endSelection);
  }

  Future<void> _move() => _perform(() async {
    final ids = selected.toSet();
    final targets = await db.queryNotebooks();
    if (!mounted) return;
    final target = await _chooseBook(context, targets, '移动到笔记本');
    if (!mounted || target == null) return;
    await db.moveNotes(ids, target);
    if (mounted) setState(_endSelection);
  });
  Future<void> _bookMenu(Notebook b) => _perform(() async {
    final action = await _bookOptions(context, b);
    if (!mounted || action == null) return;
    if (action == '选择') {
      await _openManager(select: b.id);
    } else {
      await _bookAction(context, action, [b], onSaved: _onNotebookSaved);
    }
  });
  Future<void> _act(Note n) async {
    var select = false;
    await _perform(() => widget.onNoteActions(n, () => select = true));
    if (mounted && select && !error && visible.any((item) => item.id == n.id)) {
      setState(() {
        selecting = true;
        selected.add(n.id!);
      });
    }
  }

  List<Note> get visible {
    final term = search.text.trim().toLowerCase();
    final items = notes
        .where(
          (n) =>
              (filter == null || filter == n.notebookId) &&
              (term.isEmpty ||
                  '${n.title} ${n.content} ${n.bookName}'
                      .toLowerCase()
                      .contains(term)),
        )
        .toList();
    order.sortNotes(items);
    return items;
  }

  @override
  Widget build(BuildContext context) =>
      LearningTheme(child: Builder(builder: _panel));
  bool get _tablet => isLearningTablet(context);
  TextStyle get _sectionTitle =>
      _tablet ? _heading.copyWith(fontSize: 19) : _heading;
  Widget _panel(BuildContext context) {
    final items = visible;
    final shelf = widget.expanded && books.isNotEmpty;
    return PopScope<void>(
      canPop:
          !widget.active ||
          (!selecting &&
              !searching &&
              (!widget.expanded || widget.onToggleExpanded == null)),
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (selecting) {
          if (!busy) setState(_endSelection);
        } else if (searching) {
          _clear();
        } else {
          widget.onToggleExpanded?.call();
        }
      },
      child: SafeArea(
        top: false,
        child: Column(
          children: [
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onVerticalDragStart: widget.onHeaderDragStart,
              onVerticalDragUpdate: widget.onHeaderDragUpdate,
              onVerticalDragEnd: widget.onHeaderDragEnd,
              child: Column(
                children: [
                  if (widget.onToggleExpanded != null)
                    Center(
                      child: Container(
                        width: _tablet ? 92 : 54,
                        height: 4,
                        margin: const EdgeInsets.only(top: 10, bottom: 3),
                        decoration: BoxDecoration(
                          color: const Color(0xffd6d6d6),
                          borderRadius: BorderRadius.circular(3),
                        ),
                      ),
                    ),
                  if (selecting)
                    AbsorbPointer(
                      absorbing: busy,
                      child: _selectionBar(
                        selected,
                        error ? <int>{} : items.map((n) => n.id!).toSet(),
                        setState,
                        () => setState(_endSelection),
                        [
                          TextButton(
                            onPressed:
                                !OfficialToolScope.allows(
                                      context,
                                      noteEditorId,
                                    ) ||
                                    error ||
                                    selected.isEmpty
                                ? null
                                : _move,
                            child: const Text('移动'),
                          ),
                        ],
                        onRecycle: _recycle,
                      ),
                    )
                  else
                    _header(),
                ],
              ),
            ),
            Expanded(
              child: Stack(
                children: [
                  if (error)
                    Center(
                      child: TextButton(
                        onPressed: _load,
                        child: const Text('笔记加载失败，点此重试'),
                      ),
                    )
                  else if (!loading)
                    LearningInset(
                      child: CustomScrollView(
                        controller: widget.scrollController,
                        slivers: [
                          if (!selecting)
                            SliverToBoxAdapter(
                              child: Column(
                                children: [
                                  Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 18,
                                    ),
                                    child: Row(
                                      children: [
                                        if (shelf &&
                                            filter == null &&
                                            !unavailable)
                                          Expanded(
                                            child: Text(
                                              '笔记本',
                                              style: _sectionTitle,
                                            ),
                                          )
                                        else
                                          Expanded(child: _filter()),
                                        if (!shelf &&
                                            !widget.choosingTarget &&
                                            notes.isNotEmpty)
                                          _sortMenu(),
                                        if (!widget.choosingTarget &&
                                            OfficialToolScope.allows(
                                              context,
                                              noteEditorId,
                                            ))
                                          TextButton(
                                            style: TextButton.styleFrom(
                                              padding: EdgeInsets.zero,
                                              minimumSize: _tablet
                                                  ? const Size(48, 48)
                                                  : const Size(0, 38),
                                              tapTargetSize:
                                                  MaterialTapTargetSize
                                                      .shrinkWrap,
                                            ),
                                            onPressed: _manager,
                                            child: Row(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                if (!shelf)
                                                  const LearningGlyph(
                                                    Mark.notebook,
                                                  ),
                                                Text(
                                                  shelf ? '全部' : ' 笔记本',
                                                  style: TextStyle(
                                                    fontSize: _tablet ? 16 : 13,
                                                  ),
                                                ),
                                                if (shelf) ...[
                                                  const SizedBox(width: 4),
                                                  LearningGlyph(
                                                    Mark.right,
                                                    size: _tablet ? 14 : 10,
                                                  ),
                                                ],
                                              ],
                                            ),
                                          ),
                                      ],
                                    ),
                                  ),
                                  if (shelf) ...[
                                    SizedBox(height: _tablet ? 12 : 2),
                                    Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 18,
                                      ),
                                      child: _rail(context),
                                    ),
                                    if (_tablet) const SizedBox(height: 16),
                                  ],
                                  if (shelf && notes.isNotEmpty)
                                    // Center the 22 dp glyph on the row menu (10 gutter + 1 padding + 17 / 2).
                                    Padding(
                                      padding: EdgeInsets.only(
                                        left: 18,
                                        right: _tablet ? 8.5 : 18,
                                      ),
                                      child: Row(
                                        children: [
                                          Expanded(
                                            child: Text(
                                              order.label,
                                              style: _sectionTitle,
                                            ),
                                          ),
                                          _sortMenu(),
                                        ],
                                      ),
                                    ),
                                  const Divider(
                                    indent: 18,
                                    endIndent: 18,
                                    height: .5,
                                    thickness: .5,
                                    color: Color(0xffe9e9e9),
                                  ),
                                ],
                              ),
                            ),
                          if (items.isEmpty)
                            SliverFillRemaining(
                              hasScrollBody: false,
                              child: _empty(shelf),
                            )
                          else
                            SliverPadding(
                              padding: const EdgeInsets.fromLTRB(18, 0, 10, 94),
                              sliver: SliverList.builder(
                                itemCount: items.length,
                                itemBuilder: (_, i) => _row(items[i]),
                              ),
                            ),
                        ],
                      ),
                    ),
                  if (OfficialToolScope.allows(context, noteEditorId) &&
                      !selecting &&
                      !loading &&
                      !error &&
                      !busy &&
                      !searching)
                    Positioned(
                      bottom: _tablet ? 32 : 18,
                      right: 18 + learningInset(context),
                      child: SizedBox.square(
                        dimension: _tablet ? 52 : 48,
                        child: FloatingActionButton(
                          heroTag: null,
                          tooltip: widget.choosingTarget ? '新建笔记并记入' : '写笔记',
                          onPressed: _create,
                          backgroundColor: const Color(0xff202020),
                          foregroundColor: Colors.white,
                          shape: const CircleBorder(),
                          elevation: 0,
                          highlightElevation: 0,
                          hoverElevation: 0,
                          focusElevation: 0,
                          splashColor: Colors.transparent,
                          child: const LearningGlyph(
                            Mark.write,
                            color: Colors.white,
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
    );
  }

  Widget _header() => Padding(
    padding: EdgeInsets.symmetric(
      horizontal: _tablet ? 2 + learningInset(context) : 6,
      vertical: _tablet ? 9 : 0,
    ),
    child: Row(
      children: [
        if (searching) ...[
          const SizedBox(width: 12),
          Expanded(
            child: LearningSearch(
              controller: search,
              focusNode: focus,
              hint: '搜索笔记',
              onChanged: (_) => setState(() {}),
            ),
          ),
          IconButton(
            onPressed: _clear,
            tooltip: '关闭搜索',
            icon: const LearningGlyph(Mark.close),
          ),
        ] else ...[
          LearningBack(onPressed: widget.onClose),
          Text(
            widget.choosingTarget ? '记入笔记' : '笔记',
            style: TextStyle(
              fontSize: _tablet ? 21 : 18,
              fontWeight: FontWeight.bold,
            ),
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(left: 8),
              child: Text(
                task == null ? '' : '# ${task!.title}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: _tablet ? _muted.copyWith(fontSize: 16) : _muted,
              ),
            ),
          ),
          if (!widget.choosingTarget)
            NoteExcerptUndoButton(task: widget.taskId, onUndone: _load),
          IconButton(
            tooltip: '搜索笔记',
            onPressed: () {
              setState(() => searching = true);
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted && searching) focus.requestFocus();
              });
            },
            icon: LearningGlyph(Mark.search, size: _tablet ? 19 : 16),
          ),
          if (widget.onToggleExpanded != null)
            IconButton(
              tooltip: widget.expanded ? '收起' : '展开',
              onPressed: widget.onToggleExpanded,
              icon: const LearningGlyph(Mark.expand),
            ),
        ],
      ],
    ),
  );
  Widget _sortMenu() => PopupMenuButton<NoteListOrder>(
    tooltip: '笔记排序',
    constraints: learningMenuBounds,
    padding: EdgeInsets.zero,
    onSelected: (next) {
      setState(() => order = next);
      unawaited(_remember(preferences?.sort(next, notebooks: false)));
    },
    itemBuilder: (_) => _sortChoices(order, notebooks: false),
    child: SizedBox.square(
      dimension: 48,
      child: Align(
        alignment: widget.expanded ? Alignment.centerRight : Alignment.center,
        child: Semantics(
          value: order.byCreation ? '创建时间，${order.direction}' : order.label,
          child: _sortGlyph(order, notebooks: false, size: _tablet ? 22 : null),
        ),
      ),
    ),
  );

  Widget _filter() {
    final title = unavailable
        ? '重新选择笔记本'
        : books.where((b) => b.id == filter).firstOrNull?.name ?? '全部笔记';
    return PopupMenuButton<int>(
      enabled: books.isNotEmpty,
      constraints: learningMenuBounds,
      position: PopupMenuPosition.under,
      onSelected: (i) => _select(i == 0 ? null : i),
      itemBuilder: (_) => [
        learningMenuChoice(
          value: 0,
          checked: filter == null && !unavailable,
          child: const Text('全部笔记'),
        ),
        for (final book in books)
          learningMenuChoice(
            value: book.id,
            checked: filter == book.id,
            child: Text(book.name),
          ),
      ],
      child: Row(
        children: [
          Flexible(
            child: Text(
              title,
              style: _sectionTitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (books.isNotEmpty)
            const Padding(
              padding: EdgeInsets.only(left: 6),
              child: LearningGlyph(Mark.down),
            ),
        ],
      ),
    );
  }

  Widget _rail(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final width = _tablet
        ? (size.shortestSide * (size.width > size.height ? .165 : .22)).clamp(
            120.0,
            196.0,
          )
        : 89.0;
    return SizedBox(
      height:
          width * 1.43 +
          MediaQuery.textScalerOf(context).scale(_tablet ? 16 : 14) * 1.6 +
          (_tablet ? 16 : 5),
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: books.length,
        separatorBuilder: (_, _) => SizedBox(width: _tablet ? 16 : 9),
        itemBuilder: (_, i) {
          final b = books[i], active = b.id == filter;
          return Semantics(
            button: true,
            selected: active,
            label: b.name,
            onTap: () => _select(active ? null : b.id),
            onLongPress: OfficialToolScope.allows(context, noteEditorId)
                ? () => _bookMenu(b)
                : null,
            excludeSemantics: true,
            child: InkWell(
              onTap: () => _select(active ? null : b.id),
              onLongPress: OfficialToolScope.allows(context, noteEditorId)
                  ? () => _bookMenu(b)
                  : null,
              child: SizedBox(
                width: width,
                child: Column(
                  children: [
                    SizedBox(
                      width: width,
                      height: width * 1.42,
                      child: NotebookCover(notebook: b, showTitle: false),
                    ),
                    Container(
                      padding: EdgeInsets.only(top: _tablet ? 6 : 0, bottom: 5),
                      decoration: BoxDecoration(
                        border: Border(
                          bottom: BorderSide(
                            width: 2,
                            color: active ? Colors.black : Colors.transparent,
                          ),
                        ),
                      ),
                      child: Text(
                        b.name,
                        style: TextStyle(
                          fontSize: _tablet ? 16 : 13,
                          fontWeight: active
                              ? FontWeight.bold
                              : FontWeight.w500,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _empty(bool shelf) {
    final large = widget.expanded && !shelf;
    return Center(
      child: Padding(
        padding: EdgeInsets.only(top: 10, bottom: large ? 66 : 38),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (search.text.trim().isNotEmpty) ...[
              const Text('没有找到笔记'),
              TextButton(onPressed: _clear, child: const Text('清除搜索')),
            ] else ...[
              SizedBox.square(
                dimension: large
                    ? (_tablet ? 320 : 181)
                    : shelf
                    ? (_tablet ? 200 : 124)
                    : (_tablet ? 190 : 109),
                child: ArtTile.empty(2),
              ),
              const SizedBox(height: 10),
              Text(
                '还没有笔记',
                style: _tablet
                    ? _heading.copyWith(fontSize: large ? 24 : 21)
                    : large
                    ? _heading
                    : const TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: 17,
                      ),
              ),
              if (large)
                Padding(
                  padding: EdgeInsets.only(top: 8),
                  child: Text(
                    '用右下角的铅笔，写下第一篇笔记',
                    style: _tablet ? _muted.copyWith(fontSize: 18) : _muted,
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _preview(File? file) {
    const radius = BorderRadius.all(Radius.circular(6));
    return SizedBox(
      width: _tablet ? 172 : 88,
      height: _tablet ? 112 : 59,
      child: DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: const BoxDecoration(
          borderRadius: radius,
          border: mediaOutline,
        ),
        child: ClipRRect(
          borderRadius: radius,
          child: file == null
              ? const ColoredBox(
                  color: Color(0xfff4f5f6),
                  child: Center(
                    child: Icon(
                      Icons.play_circle_outline,
                      semanticLabel: '视频',
                      color: Color(0xff51565e),
                    ),
                  ),
                )
              : Image.file(
                  file,
                  cacheWidth: _tablet ? 344 : 240,
                  fit: BoxFit.cover,
                  errorBuilder: (_, _, _) => const Center(
                    child: Icon(
                      Icons.broken_image_outlined,
                      semanticLabel: '图片无法显示',
                    ),
                  ),
                ),
        ),
      ),
    );
  }

  Widget _row(Note n) {
    final text = noteListText(n);
    final b = books.where((b) => b.id == n.notebookId).firstOrNull;
    final date = DateTime.tryParse(
      order.byCreation ? n.createdAt : n.updatedAt,
    );
    final time = date == null ? '' : DateFormatter.formatRelativeTime(date);
    void toggle() {
      if (busy) return;
      setState(() {
        if (!selected.add(n.id!)) selected.remove(n.id);
      });
    }

    return Column(
      children: [
        InkWell(
          onTap: selecting ? toggle : () => _open(n),
          onLongPress:
              widget.choosingTarget ||
                  !OfficialToolScope.allows(context, noteEditorId)
              ? null
              : selecting
              ? toggle
              : () => _act(n),
          child: Padding(
            padding: EdgeInsets.symmetric(vertical: _tablet ? 16 : 8),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                if (selecting)
                  Checkbox(
                    value: selected.contains(n.id),
                    onChanged: (_) => toggle(),
                  ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        text.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: _tablet ? 18 : 16,
                        ),
                      ),
                      if (text.preview.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Text(
                            text.preview,
                            style: _tablet
                                ? _summary.copyWith(fontSize: 16)
                                : _summary,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      SizedBox(height: _tablet ? 8 : 4),
                      Row(
                        children: [
                          if (n.isPinned)
                            const Icon(Icons.push_pin_outlined, size: 15)
                          else
                            LearningGlyph(
                              Mark.book,
                              color: const [
                                Color(0xffc65720),
                                Color(0xff233856),
                                Color(0xff53643b),
                                Color(0xff346993),
                                Color(0xff974d59),
                                Color(0xff827051),
                              ][(b?.coverIndex ?? 0).abs() % 6],
                            ),
                          const SizedBox(width: 5),
                          if (!_tablet)
                            Expanded(
                              child: Text(
                                [if (b != null) b.name, time].join(' · '),
                                style: const TextStyle(
                                  fontSize: 11,
                                  color: Color(0xff333333),
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            )
                          else
                            Flexible(
                              child: DefaultTextStyle.merge(
                                style: const TextStyle(
                                  fontSize: 14,
                                  color: Color(0xff616161),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    if (b != null)
                                      Flexible(
                                        child: Text(
                                          '${b.name} ·',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                    Text(b == null ? time : ' $time'),
                                  ],
                                ),
                              ),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
                if (!selecting && n.photoPath.isNotEmpty)
                  _preview(File(n.photoPath))
                else if (!selecting && previews[n.id]?.video == true)
                  _preview(null)
                else if (!selecting && previews.containsKey(n.id))
                  FutureBuilder(
                    future: editorResourceFile(previews[n.id]!.path),
                    builder: (_, snapshot) => snapshot.data == null
                        ? const SizedBox.shrink()
                        : _preview(snapshot.data!),
                  ),
                if (!selecting &&
                    !widget.choosingTarget &&
                    OfficialToolScope.allows(context, noteEditorId))
                  IconButton(
                    tooltip: '笔记操作',
                    alignment: Alignment.centerRight,
                    padding: const EdgeInsets.only(right: 1),
                    style: IconButton.styleFrom(
                      minimumSize: _tablet
                          ? const Size(52, 48)
                          : const Size(36, 44),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    onPressed: () => _act(n),
                    icon: LearningGlyph(Mark.more, size: _tablet ? 17 : 15),
                  ),
              ],
            ),
          ),
        ),
        const Divider(height: .5, thickness: .5, color: Color(0xffe9e9e9)),
      ],
    );
  }
}
