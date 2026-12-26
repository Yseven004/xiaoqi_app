part of 'add_chat_note_sheet.dart';

Future<int?> _chooseBook(
  BuildContext context,
  List<Notebook> books,
  String heading,
) => showLearningSheet<int>(
  context: context,
  builder: (sheet) => SafeArea(
    child: ListView(
      shrinkWrap: true,
      children: [
        ListTile(
          title: Text(heading, style: _heading),
          trailing: const CloseButton(),
        ),
        for (final b in books)
          ListTile(
            leading: SizedBox(
              width: 38,
              height: 54,
              child: NotebookCover(notebook: b, showTitle: false),
            ),
            title: Text(b.name),
            onTap: () => Navigator.pop(sheet, b.id),
          ),
      ],
    ),
  ),
);

Widget _selectionBar(
  Set<int> selected,
  Set<int> available,
  StateSetter update,
  VoidCallback cancel,
  List<Widget> actions, {
  VoidCallback? onRecycle,
}) {
  final all = available.isNotEmpty && selected.containsAll(available);
  return SizedBox(
    width: double.infinity,
    child: Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            TextButton(onPressed: cancel, child: const Text('取消')),
            Text('已选 ${selected.length}'),
          ],
        ),
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (!all || onRecycle == null)
              TextButton(
                onPressed: available.isEmpty
                    ? null
                    : () => update(() {
                        if (all) {
                          selected.clear();
                        } else {
                          selected.addAll(available);
                        }
                      }),
                child: Text(all ? '取消全选' : '全选'),
              ),
            ...actions,
            if (onRecycle != null &&
                selected.isNotEmpty &&
                available.isNotEmpty)
              TextButton(
                onPressed: onRecycle,
                child: Text(
                  all ? '清空' : '移入回收站',
                  style: TextStyle(color: Colors.red.shade800),
                ),
              ),
          ],
        ),
      ],
    ),
  );
}

Future<String?> _bookOptions(BuildContext context, Notebook b) =>
    showLearningSheet<String>(
      context: context,
      builder: (sheet) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            ListTile(
              title: Text(
                b.name,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              trailing: const CloseButton(),
            ),
            const Divider(height: 1, thickness: .5, indent: 20, endIndent: 20),
            for (final action in [
              if (!b.isDefault) '选择',
              if (b.isDeleted) ...[
                '恢复',
                '彻底删除',
              ] else ...[
                if (!b.isDefault) '编辑',
                if (!b.isArchived) b.isPinned ? '取消置顶' : '置顶',
                if (!b.isDefault) ...[b.isArchived ? '取消归档' : '归档', '移入回收站'],
              ],
            ])
              ListTile(
                title: Text(
                  action,
                  style: TextStyle(
                    color: action.contains('删除') || action == '移入回收站'
                        ? Colors.red.shade800
                        : null,
                  ),
                ),
                onTap: () => Navigator.pop(sheet, action),
              ),
          ],
        ),
      ),
    );

Future<bool> _confirmBooks(
  BuildContext context,
  String action,
  String summary,
) async {
  final forever = action == '彻底删除';
  return await showLearningDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text('$action？'),
          content: Text('$summary${forever ? '。删除后无法恢复。' : '，可在回收站恢复。'}'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c),
              child: const Text('取消'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(c, true),
              child: Text(action, style: TextStyle(color: Colors.red.shade800)),
            ),
          ],
        ),
      ) ==
      true;
}

Future<void> _bookAction(
  BuildContext context,
  String action,
  List<Notebook> targets, {
  ValueChanged<Notebook>? onSaved,
}) async {
  if (targets.isEmpty) return;
  final db = DatabaseService();
  final ids = targets.map((b) => b.id!).toList();
  final revision = CapabilityCloudSync.instance.emailSessionRevision.value;
  if (action == '移入回收站' || action == '彻底删除') {
    final count = targets.fold(0, (n, b) => n + b.noteCount);
    if (!await _confirmBooks(
          context,
          action,
          '将$action ${ids.length} 本笔记本及其中 $count 篇笔记',
        ) ||
        !context.mounted ||
        revision != CapabilityCloudSync.instance.emailSessionRevision.value) {
      return;
    }
  }
  switch (action) {
    case '编辑':
      final saved = await showNotebookEditor(
        context: context,
        notebook: targets.single,
      );
      if (saved != null &&
          context.mounted &&
          revision == CapabilityCloudSync.instance.emailSessionRevision.value) {
        onSaved?.call(saved);
      }
    case '置顶':
    case '取消置顶':
      await db.setNotebooksPinned(ids, action == '置顶');
    case '归档':
    case '取消归档':
      await db.setNotebooksArchived(ids, action == '归档');
    case '移入回收站':
      await db.deleteNotebooks(ids);
    case '恢复':
      await db.restoreNotebooks(ids);
    case '彻底删除':
      await db.permanentlyDeleteNotebooks(ids);
  }
}

class _NotebookManager extends StatefulWidget {
  const _NotebookManager({
    this.task,
    this.select,
    required this.initialOrder,
    required this.onSaved,
    required this.onSort,
  });
  final LearningTask? task;
  final int? select;
  final NoteListOrder initialOrder;
  final ValueChanged<Notebook> onSaved;
  final ValueChanged<NoteListOrder> onSort;
  @override
  State<_NotebookManager> createState() => _ManagerState();
}

class _ManagerState extends State<_NotebookManager>
    with WidgetsBindingObserver, BookEditorInputFocus {
  final db = DatabaseService();
  final search = TextEditingController();
  final focus = FocusNode();
  @override
  Iterable<(FocusNode, TextEditingController)> get editorInputs => [
    (focus, search),
  ];
  int tab = 0;
  bool searching = false, busy = false;
  late bool selecting = widget.select != null;
  late final selected = <int>{?widget.select};
  late NoteListOrder order = widget.initialOrder;
  late Future<(List<Notebook>, List<Note>)> data = _load();
  Future<(List<Notebook>, List<Note>)> _load() async {
    final task = widget.task?.id;
    final status = ['active', 'archived', 'deleted'][tab];
    final books = await db.queryNotebooks(taskId: task, status: status);
    order.sortNotebooks(books);
    final notes = switch (status) {
      'archived' => await db.queryAllNotes(taskId: task, archived: true),
      'deleted' => await db.queryDeletedNotes(taskId: task),
      _ => <Note>[],
    };
    order.sortNotes(notes);
    return (books, notes);
  }

  @override
  void dispose() {
    search.dispose();
    focus.dispose();
    super.dispose();
  }

  void _reset() {
    selected.clear();
    selecting = false;
  }

  void _reload() {
    setState(() {
      _reset();
      data = _load();
    });
  }

  Future<void> _run(Future<void> Function() fn) async {
    if (busy) return;
    focus.unfocus();
    setState(() => busy = true);
    try {
      await fn();
    } catch (_) {
      if (mounted) AppToast.show(context, '操作未完成，请检查笔记本状态后重试');
    } finally {
      if (mounted) {
        busy = false;
        _reload();
      }
    }
  }

  Future<void> _options(Notebook b) async {
    final act = await _bookOptions(context, b);
    if (!mounted || act == null) return;
    if (act == '选择') {
      setState(() {
        selecting = true;
        selected.add(b.id!);
      });
      return;
    }
    await _run(() => _bookAction(context, act, [b], onSaved: widget.onSaved));
  }

  void _open(Notebook b) {
    if (selecting) {
      if (!b.isDefault) {
        setState(() {
          if (!selected.add(b.id!)) selected.remove(b.id);
        });
      }
    } else if (tab == 0) {
      Navigator.pop(context, b.id);
    } else if (tab == 1) {
      setState(() {
        searching = true;
        search.text = b.name;
      });
    } else {
      _options(b);
    }
  }

  Widget _note(Note n, List<Notebook> books) {
    final text = noteListText(n);
    final book = books.where((b) => b.id == n.notebookId).firstOrNull;
    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(text.title, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        [
          if (book != null) book.name,
          if (text.preview.isNotEmpty) text.preview,
        ].join(' · '),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      onTap: tab != 1
          ? null
          : () => showLearningDialog<void>(
              context: context,
              builder: (c) => guardPrivateAnnotationContent(
                CapabilityCloudSync.instance.emailSessionRevision.value,
                AlertDialog(
                  scrollable: true,
                  title: Text(text.title),
                  content: SelectableText(
                    [
                      if (n.bookName.isNotEmpty) '${n.bookName} ${n.bookPage}',
                      n.content,
                    ].join('\n\n'),
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(c),
                      child: const Text('关闭'),
                    ),
                  ],
                ),
              ),
            ),
      trailing: tab != 2
          ? null
          : PopupMenuButton<String>(
              constraints: learningMenuBounds,
              onSelected: (action) => _run(() async {
                final revisions =
                    CapabilityCloudSync.instance.emailSessionRevision;
                final revision = revisions.value;
                if (action == '恢复') {
                  await db.restoreNotes([n.id!]);
                } else if (await _confirmBooks(
                      context,
                      action,
                      '将彻底删除「${text.title}」',
                    ) &&
                    mounted &&
                    revision == revisions.value) {
                  await db.permanentlyDeleteNotes([n.id!]);
                }
              }),
              itemBuilder: (_) => [
                for (final a in ['恢复', '彻底删除'])
                  PopupMenuItem(
                    value: a,
                    child: Text(
                      a,
                      style: a == '彻底删除'
                          ? TextStyle(color: Colors.red.shade800)
                          : null,
                    ),
                  ),
              ],
            ),
    );
  }

  bool get _tablet => isLearningTablet(context);
  Widget _row(Notebook b) {
    final title = Text(
      b.name,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: _tablet ? 18 : 16,
        fontWeight: FontWeight.w600,
      ),
    );
    final subtitle = Text(
      '${b.isPinned ? '置顶 · ' : ''}${b.noteCount} 篇笔记',
      style: _tablet ? _muted.copyWith(fontSize: 16) : null,
    );
    final art = SizedBox(
      width: _tablet ? 72 : 42,
      height: _tablet ? 102 : 60,
      child: NotebookCover(notebook: b, showTitle: false),
    );
    return ListTile(
      contentPadding: EdgeInsets.zero,
      minVerticalPadding: _tablet ? 10 : 8,
      leading: _tablet ? null : art,
      title: _tablet
          ? Row(
              children: [
                art,
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [title, const SizedBox(height: 5), subtitle],
                  ),
                ),
              ],
            )
          : title,
      subtitle: _tablet ? null : subtitle,
      enabled: !selecting || !b.isDefault,
      onTap: () => _open(b),
      onLongPress: () => selecting ? _open(b) : _options(b),
      trailing: selecting
          ? Checkbox(
              value: selected.contains(b.id),
              onChanged: b.isDefault ? null : (_) => _open(b),
            )
          : IconButton(
              tooltip: '笔记本操作',
              icon: const LearningGlyph(Mark.more),
              onPressed: () => _options(b),
            ),
    );
  }

  @override
  Widget build(BuildContext context) =>
      LearningTheme(child: Builder(builder: _body));
  Widget _body(BuildContext context) => PopScope(
    canPop: !selecting && !busy,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop && selecting && !busy) setState(_reset);
    },
    child: Scaffold(
      backgroundColor: Colors.white,
      body: SafeArea(
        child: AbsorbPointer(
          absorbing: busy,
          child: FutureBuilder(
            future: data,
            builder: (context, snap) {
              final ready = snap.connectionState == ConnectionState.done;
              final books = ready
                  ? snap.data?.$1 ?? <Notebook>[]
                  : <Notebook>[];
              final notes = ready ? snap.data?.$2 ?? <Note>[] : <Note>[];
              final term = search.text.trim().toLowerCase();
              final matches = books
                  .where((b) => b.name.toLowerCase().contains(term))
                  .toList();
              final ids = matches.map((b) => b.id).toSet();
              final shown = notes
                  .where(
                    (n) =>
                        ids.contains(n.notebookId) ||
                        '${n.title} ${n.content} ${n.bookName}'
                            .toLowerCase()
                            .contains(term),
                  )
                  .toList();
              final options = [
                ['归档', '移入回收站'],
                ['取消归档', '移入回收站'],
                ['恢复', '彻底删除'],
              ][tab];
              return Column(
                children: [
                  if (selecting)
                    _selectionBar(
                      selected,
                      matches
                          .where((b) => !b.isDefault)
                          .map((b) => b.id!)
                          .toSet(),
                      (fn) => setState(fn),
                      () => setState(_reset),
                      [
                        for (final a in options)
                          IconButton(
                            tooltip: a,
                            color: a == '移入回收站' || a == '彻底删除'
                                ? Colors.red.shade800
                                : null,
                            onPressed: selected.isEmpty || !ready
                                ? null
                                : () => _run(
                                    () => _bookAction(
                                      context,
                                      a,
                                      matches
                                          .where((b) => selected.contains(b.id))
                                          .toList(),
                                    ),
                                  ),
                            icon: Icon(
                              a == '归档'
                                  ? Icons.archive_outlined
                                  : a == '取消归档'
                                  ? Icons.unarchive_outlined
                                  : a == '恢复'
                                  ? Icons.restore
                                  : a == '彻底删除'
                                  ? Icons.delete_forever_outlined
                                  : Icons.delete_outline,
                            ),
                          ),
                      ],
                    )
                  else ...[
                    if (_tablet) const SizedBox(height: 10),
                    LearningInset(
                      child: Row(
                        children: [
                          const LearningBack(),
                          Expanded(
                            child: Text(
                              '笔记本',
                              style: _tablet
                                  ? _heading.copyWith(fontSize: 21)
                                  : _heading,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          IconButton(
                            tooltip: searching ? '结束搜索' : '搜索',
                            icon: LearningGlyph(
                              searching ? Mark.close : Mark.search,
                              size: _tablet ? 19 : 16,
                            ),
                            onPressed: () {
                              setState(() {
                                search.clear();
                                searching = !searching;
                              });
                              if (searching) {
                                WidgetsBinding.instance.addPostFrameCallback((
                                  _,
                                ) {
                                  if (mounted && searching) {
                                    focus.requestFocus();
                                  }
                                });
                              }
                            },
                          ),
                          if (tab == 0)
                            TextButton.icon(
                              onPressed: () => _run(() async {
                                final saved = await showNotebookEditor(
                                  context: context,
                                  taskId: widget.task?.id,
                                );
                                if (mounted && saved != null) {
                                  widget.onSaved(saved);
                                }
                              }),
                              icon: const LearningGlyph(Mark.plus),
                              label: Text(
                                '新建',
                                style: TextStyle(fontSize: _tablet ? 16 : 14),
                              ),
                            ),
                        ],
                      ),
                    ),
                    if (_tablet) const SizedBox(height: 10),
                    LearningInset(
                      child: Row(
                        children: [
                          Expanded(
                            child: SingleChildScrollView(
                              scrollDirection: Axis.horizontal,
                              child: Row(
                                children: [
                                  for (int i = 0; i < 3; i++)
                                    TextButton(
                                      onPressed: () {
                                        setState(() {
                                          tab = i;
                                          search.clear();
                                          data = _load();
                                        });
                                      },
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                          vertical: 6,
                                        ),
                                        decoration: BoxDecoration(
                                          border: Border(
                                            bottom: BorderSide(
                                              color: tab == i
                                                  ? Colors.black
                                                  : Colors.transparent,
                                              width: 2,
                                            ),
                                          ),
                                        ),
                                        child: Text(
                                          ['全部', '已归档', '回收站'][i],
                                          style: TextStyle(
                                            fontSize: _tablet ? 16 : 14,
                                            color: tab == i
                                                ? Colors.black
                                                : Colors.black54,
                                            fontWeight: tab == i
                                                ? FontWeight.bold
                                                : FontWeight.normal,
                                          ),
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                          PopupMenuButton<NoteListOrder>(
                            constraints: learningMenuBounds,
                            tooltip: '排序',
                            onSelected: (v) {
                              order = v;
                              widget.onSort(v);
                              _reload();
                            },
                            itemBuilder: (_) =>
                                _sortChoices(order, notebooks: true),
                            child: Padding(
                              padding: const EdgeInsets.all(10),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  _sortGlyph(
                                    order,
                                    notebooks: true,
                                    size: _tablet ? 17 : 14,
                                  ),
                                  const SizedBox(width: 4),
                                  Text(
                                    order.notebookLabel,
                                    semanticsLabel: order.byCreation
                                        ? '创建时间，${order.direction}'
                                        : null,
                                    style: TextStyle(
                                      fontSize: _tablet ? 16 : 14,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (searching)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                        child: LearningInset(
                          child: LearningSearch(
                            controller: search,
                            focusNode: focus,
                            hint: tab == 1 ? '搜索已归档的笔记本和笔记' : '搜索笔记本',
                            onChanged: (_) => setState(() {}),
                          ),
                        ),
                      ),
                  ],
                  const Divider(
                    height: .5,
                    thickness: .5,
                    color: Color(0xffe9e9e9),
                  ),
                  Expanded(
                    child: snap.hasError
                        ? Center(
                            child: TextButton(
                              onPressed: _reload,
                              child: const Text('重新加载'),
                            ),
                          )
                        : !ready
                        ? const SizedBox.expand()
                        : matches.isEmpty && shown.isEmpty
                        ? Center(
                            child: Text(
                              term.isNotEmpty
                                  ? '没有找到结果'
                                  : ['还没有笔记本', '还没有归档内容', '回收站为空'][tab],
                              style: _muted,
                            ),
                          )
                        : LearningInset(
                            child: ListView.separated(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 18,
                              ),
                              itemCount:
                                  matches.length +
                                  (selecting ? 0 : shown.length),
                              separatorBuilder: (_, _) => const Divider(
                                height: .5,
                                thickness: .5,
                                color: Color(0xffe9e9e9),
                                indent: 56,
                              ),
                              itemBuilder: (_, i) => i < matches.length
                                  ? _row(matches[i])
                                  : _note(shown[i - matches.length], books),
                            ),
                          ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    ),
  );
}
