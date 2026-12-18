import 'dart:async';
import 'package:flutter/material.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import '../models/book_library_item.dart';
import '../services/book_library_service.dart';
import '../services/learning_space_store.dart';
import 'app_toast.dart';
import 'home_composer_menu.dart';
import 'learning_task_actions.dart';
import 'reading_space_sidebar.dart';

class ReadingTaskSwitcher extends StatefulWidget {
  const ReadingTaskSwitcher({
    super.key,
    required this.host,
    required this.library,
    required this.onStartIndependent,
    this.selectedTask,
    required this.onSelectTask,
    required this.onCreateTask,
    required this.onTasksRemoved,
  });
  final ComposerMenuHost host;
  final BookLibraryService library;
  final VoidCallback onStartIndependent;
  final LearningTask? selectedTask;
  final ValueChanged<LearningTask> onSelectTask;
  final VoidCallback onCreateTask;
  final ValueChanged<Set<int>> onTasksRemoved;
  @override
  State<ReadingTaskSwitcher> createState() => _ReadingTaskSwitcherState();
}

class _ReadingTaskSwitcherState extends State<ReadingTaskSwitcher> {
  List<BookLibraryItem> _readingBooks = const [];
  Map<int, LearningTask> _readingTasks = const {};
  List<LearningTask> _topics = const [];
  LearningSpaceStore? _store;
  int _loadGeneration = 0;
  bool _loading = false;
  String? _loadError;
  @override
  void initState() {
    super.initState();
    unawaited(_loadReadingBooks());
  }

  Future<void> _loadReadingBooks() async {
    final generation = ++_loadGeneration;
    if (mounted) {
      setState(() {
        _loading = true;
        _loadError = null;
      });
    }
    try {
      final store = await LearningSpaceStore.open();
      final books = await widget.library.listBooks();
      final tasks = await store.tasks();
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _store = store;
        _topics = tasks.where((task) => task.bookId == null).toList();
        _readingTasks = {for (final task in tasks) ?task.bookId: task};
        _readingBooks = orderedReadingTaskBooks(books, tasks);
        _loading = false;
        _loadError = null;
      });
    } catch (_) {
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _loading = false;
        _loadError = '暂时无法读取学习任务，点击重试';
      });
    }
  }

  Future<void> _showRemoveMenu(BuildContext anchor, LearningTask task) async {
    final store = _store;
    if (store == null) return;
    final overlay =
        Navigator.of(anchor).overlay!.context.findRenderObject() as RenderBox;
    final row = anchor.findRenderObject()! as RenderBox;
    final origin = row.localToGlobal(Offset.zero, ancestor: overlay);
    final position = RelativeRect.fromSize(
      Rect.fromLTWH(
        origin.dx + row.size.width / 2,
        origin.dy + row.size.height,
        0,
        0,
      ),
      overlay.size,
    );
    FocusScope.of(anchor).unfocus();
    final remove = await showMenu<bool>(
      context: anchor,
      requestFocus: false,
      position: position,
      color: Colors.white,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      menuPadding: const EdgeInsets.symmetric(vertical: 4),
      items: const [
        PopupMenuItem(
          value: true,
          child: Text('删除任务', style: TextStyle(color: learningTaskDeleteColor)),
        ),
      ],
    );
    if (!mounted || remove != true) return;
    try {
      if (!await confirmTaskRemoval(context, store, [task])) return;
      if (!mounted) return;
      widget.onTasksRemoved({task.id});
      if (mounted) await _loadReadingBooks();
    } catch (_) {
      if (mounted) AppToast.show(context, '删除任务失败，请重试');
    }
  }

  ComposerMenuItem _task(LearningTask task, {BookLibraryItem? book}) {
    final title = book?.book.title ?? task.title;
    final compact = widget.host.compact;
    return ComposerMenuItem(
      id: 'task-${task.id}',
      title: title,
      detail: book == null ? task.description : '',
      keywords: book?.book.authorLabel ?? '',
      art: book == null
          ? SizedBox.square(
              dimension: compact ? 24 : 30,
              child: ReadingTaskCover.topic(task),
            )
          : SizedBox(
              width: compact ? 23 : 26,
              height: compact ? 30 : 34,
              child: ReadingTaskCover.book(book),
            ),
      selected: widget.selectedTask?.id == task.id,
      longPress: (anchor) => _showRemoveMenu(anchor, task),
      select: () {
        widget.host.close();
        widget.onSelectTask(task);
      },
    );
  }

  @override
  Widget build(BuildContext context) => ComposerMenuPanel(
    host: widget.host,
    title: '学习任务',
    emptyArt: 'read',
    groups: [
      ComposerMenuGroup('主题任务', [for (final task in _topics) _task(task)]),
      ComposerMenuGroup('阅读任务', [
        for (final book in _readingBooks)
          if (_readingTasks[book.book.id] case final task?)
            _task(task, book: book),
      ]),
    ],
    status: [
      if (_loading)
        const SizedBox(height: 72)
      else if (_loadError != null)
        TextButton(onPressed: _loadReadingBooks, child: Text(_loadError!)),
    ],
    footer: [
      ComposerMenuAction(
        '新建学习任务',
        PhosphorIconsRegular.plus,
        widget.onCreateTask,
        compact: widget.host.compact,
      ),
      ComposerMenuAction('直接聊天', PhosphorIconsRegular.chat, () {
        widget.host.close();
        widget.onStartIndependent();
      }, compact: widget.host.compact),
    ],
  );
}
