import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';

import '../models/book_library_item.dart';
import '../services/book_library_service.dart';
import '../services/learning_space_store.dart';
import 'app_toast.dart';
import 'learning_task_actions.dart';

const _taskMenuChromeHeight = 172.0;
const _taskMenuMinHeight = _taskMenuChromeHeight + 52.0;
const _taskBookRowHeight = 52.0;
const _taskMenuMaxWidth = 256.0;
const _taskTriggerMaxWidth = 352.0;

List<BookLibraryItem> _filterBooksByQuery(
  List<BookLibraryItem> books,
  String rawQuery,
) {
  final query = rawQuery.trim().toLowerCase();
  if (query.isEmpty) return books;
  return books
      .where((item) {
        final book = item.book;
        return book.title.toLowerCase().contains(query) ||
            book.authorLabel.toLowerCase().contains(query);
      })
      .toList(growable: false);
}

class ReadingTaskSwitcher extends StatefulWidget {
  const ReadingTaskSwitcher({
    super.key,
    required this.library,
    required this.composerFocusNode,
    required this.onSearchFocusChanged,
    required this.onStartIndependent,
    this.selectedTask,
    required this.onSelectTask,
    required this.onCreateTask,
    required this.onTasksRemoved,
  });

  final BookLibraryService library;
  final FocusNode composerFocusNode;
  final ValueChanged<bool> onSearchFocusChanged;
  final VoidCallback onStartIndependent;
  final LearningTask? selectedTask;
  final ValueChanged<LearningTask> onSelectTask;
  final Future<bool> Function() onCreateTask;
  final ValueChanged<Set<int>> onTasksRemoved;

  @override
  State<ReadingTaskSwitcher> createState() => _ReadingTaskSwitcherState();
}

class _ReadingTaskSwitcherState extends State<ReadingTaskSwitcher>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  final _anchorLink = LayerLink();
  final _searchController = TextEditingController();
  final _searchFocusNode = FocusNode();
  final _searchFieldKey = GlobalKey();
  late final AnimationController _searchTransitionController;
  Rect? _searchOriginRect;
  final _taskMenu = OverlayPortalController();
  LocalHistoryEntry? _taskMenuHistory;
  List<BookLibraryItem> _readingBooks = const [];
  Map<int, LearningTask> _readingTasks = const {};
  LearningSpaceStore? _store;
  int _loadGeneration = 0;
  bool _loading = false;
  bool _searchTransitionStarted = false;
  bool _searchKeyboardWasVisible = false;
  String? _loadError;
  String _query = '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _searchTransitionController = AnimationController(
      vsync: this,
      value: 1,
      duration: const Duration(milliseconds: 240),
    );
    _searchFocusNode.addListener(_onSearchFocusChanged);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _searchFocusNode.removeListener(_onSearchFocusChanged);
    final history = _taskMenuHistory;
    _taskMenuHistory = null;
    history?.remove();
    _searchTransitionController.dispose();
    _searchFocusNode.dispose();
    _searchController.dispose();
    super.dispose();
  }

  @override
  void didChangeMetrics() {
    if (!_taskMenu.isShowing) return;
    if (_searchFocusNode.hasFocus &&
        _currentKeyboardInset > 0 &&
        !_searchTransitionStarted) {
      _searchTransitionStarted = true;
      _searchTransitionController.forward(from: 0);
    }
    setState(() {});
  }

  double get _currentKeyboardInset {
    final views = WidgetsBinding.instance.platformDispatcher.views;
    if (views.isEmpty) return 0;
    final view = views.first;
    return view.viewInsets.bottom / view.devicePixelRatio;
  }

  List<BookLibraryItem> get _filteredBooks {
    if (_query.trim().isEmpty) return _readingBooks;
    return _filterBooksByQuery(_readingBooks, _query);
  }

  List<LearningTask> _topics = const [];
  List<LearningTask> get _filteredTopics => _topics
      .where(
        (task) =>
            task.title.toLowerCase().contains(_query.trim().toLowerCase()),
      )
      .toList();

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
        _loadError = '暂时无法读取书籍';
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
    _searchFocusNode.unfocus();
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
    if (!mounted || !_taskMenu.isShowing || remove != true) return;
    try {
      if (!await confirmTaskRemoval(context, store, [task])) return;
      if (!mounted) return;
      widget.onTasksRemoved({task.id});
      if (_taskMenu.isShowing) await _loadReadingBooks();
    } catch (_) {
      if (mounted) AppToast.show(context, '删除任务失败，请重试');
    }
  }

  void _toggleTaskMenu() {
    if (_taskMenu.isShowing) {
      _closeTaskMenu();
      return;
    }
    widget.composerFocusNode.unfocus();
    _searchOriginRect = null;
    _searchKeyboardWasVisible = false;
    _searchTransitionStarted = false;
    _query = '';
    _searchController.clear();
    _searchTransitionController.value = 1;
    _taskMenu.show();
    if (ModalRoute.of(context) case final route?) {
      final history = LocalHistoryEntry(
        impliesAppBarDismissal: false,
        onRemove: () {
          if (_taskMenuHistory == null) return;
          _taskMenuHistory = null;
          _closeTaskMenu();
        },
      );
      _taskMenuHistory = history;
      route.addLocalHistoryEntry(history);
    }
    unawaited(_loadReadingBooks());
  }

  void _closeTaskMenu() {
    if (!_taskMenu.isShowing) return;
    _taskMenu.hide();
    _taskMenuHistory?.remove();
    if (_searchFocusNode.hasFocus) _searchFocusNode.unfocus();
    _searchKeyboardWasVisible = false;
    _searchTransitionStarted = false;
    if (mounted) setState(() {});
  }

  void _onSearchFocusChanged() {
    if (_searchFocusNode.hasFocus) {
      _searchTransitionStarted = false;
      final renderObject = _searchFieldKey.currentContext?.findRenderObject();
      if (renderObject is RenderBox && renderObject.hasSize) {
        final globalOrigin = renderObject.localToGlobal(Offset.zero);
        final overlayObject = Overlay.of(
          context,
          rootOverlay: true,
        ).context.findRenderObject();
        final localOrigin = overlayObject is RenderBox
            ? overlayObject.globalToLocal(globalOrigin)
            : globalOrigin;
        _searchOriginRect = localOrigin & renderObject.size;
      }
      widget.onSearchFocusChanged(true);
      if (_currentKeyboardInset > 0) {
        _searchTransitionStarted = true;
        _searchTransitionController.forward(from: 0);
      }
    } else {
      _searchTransitionStarted = false;
      widget.onSearchFocusChanged(false);
    }
    if (_taskMenu.isShowing) setState(() {});
  }

  Rect _floatingSearchRect(Size size, double keyboardInset) {
    final width = math.max(1.0, size.width - 24).toDouble();
    final fallback = Rect.fromLTWH(
      12,
      size.height - keyboardInset - 58,
      width,
      46,
    );
    final origin = _searchOriginRect ?? fallback;
    final target = Rect.fromLTWH(
      12,
      math.max(8.0, size.height - keyboardInset - 58),
      width,
      46,
    );
    return Rect.lerp(origin, target, _searchTransitionController.value)!;
  }

  Widget _buildTaskOverlay(BuildContext overlayContext) {
    final media = MediaQuery.of(overlayContext);
    final size = media.size;
    final keyboardInset = _currentKeyboardInset;
    final width = math
        .max(1.0, math.min(_taskMenuMaxWidth, size.width - 24))
        .toDouble();
    final maxHeight = math
        .max(_taskMenuMinHeight, math.min(430.0, size.height * .58))
        .toDouble();
    final books = _filteredBooks;
    final topics = _filteredTopics;
    final headingCount = (books.isEmpty ? 0 : 1) + (topics.isEmpty ? 0 : 1);
    final bookListHeight = math.max(
      _taskBookRowHeight,
      28.0 * headingCount + (books.length + topics.length) * _taskBookRowHeight,
    );
    final listHeight = math
        .min(bookListHeight, maxHeight - _taskMenuChromeHeight)
        .toDouble();
    final height = _taskMenuChromeHeight + listHeight;
    final searchIsFloating = _searchFocusNode.hasFocus && keyboardInset > 0;
    if (searchIsFloating) _searchKeyboardWasVisible = true;
    if (_searchFocusNode.hasFocus &&
        _searchKeyboardWasVisible &&
        keyboardInset == 0) {
      _searchKeyboardWasVisible = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _searchFocusNode.hasFocus && _query.isEmpty) {
          _searchFocusNode.unfocus();
        }
      });
    }
    final searchQuery = _query.trim();
    final hasSearchQuery = searchQuery.isNotEmpty;
    final searchResultsHeight = hasSearchQuery
        ? math
              .min(
                300.0,
                math.min(
                  bookListHeight + 20,
                  math.max(0.0, size.height - keyboardInset - 72),
                ),
              )
              .toDouble()
        : 0.0;
    return Material(
      type: MaterialType.transparency,
      child: Stack(
        children: [
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: _closeTaskMenu,
              child: const SizedBox.expand(),
            ),
          ),
          if (searchIsFloating) ...[
            if (hasSearchQuery && searchResultsHeight > 0)
              Positioned(
                left: 12,
                right: 12,
                bottom: keyboardInset + 64,
                height: searchResultsHeight,
                child: _GlassPanel(
                  radius: 18,
                  padding: const EdgeInsets.all(10),
                  fillColor: const Color(0xD9FFFFFF),
                  child: _buildTaskBookList(books),
                ),
              ),
            Positioned.fromRect(
              rect: _floatingSearchRect(size, keyboardInset),
              child: _SearchField(
                key: _searchFieldKey,
                controller: _searchController,
                focusNode: _searchFocusNode,
                hintText: '搜索学习任务',
                height: 46,
                expanded: true,
                onChanged: (value) => setState(() => _query = value),
              ),
            ),
          ] else
            CompositedTransformFollower(
              link: _anchorLink,
              showWhenUnlinked: false,
              targetAnchor: Alignment.topLeft,
              followerAnchor: Alignment.bottomLeft,
              offset: const Offset(0, -1),
              child: Material(
                type: MaterialType.transparency,
                child: SizedBox(
                  width: width,
                  height: height,
                  child: _buildTaskMenu(overlayContext, books, listHeight),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildTaskMenu(
    BuildContext context,
    List<BookLibraryItem> books,
    double listHeight,
  ) {
    return _GlassPanel(
      radius: 18,
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
      child: Column(
        children: [
          _SearchField(
            key: _searchFieldKey,
            controller: _searchController,
            focusNode: _searchFocusNode,
            hintText: '搜索学习任务',
            onChanged: (value) => setState(() => _query = value),
          ),
          const SizedBox(height: 8),
          SizedBox(height: listHeight, child: _buildTaskBookList(books)),
          const Padding(
            padding: EdgeInsets.only(top: 7),
            child: Divider(height: 1, color: Color(0x557D858F)),
          ),
          _TaskActionRow(
            icon: 'assets/images/reading_task_plus.svg',
            label: '新建学习任务',
            onTap: () async {
              _closeTaskMenu();
              if (await widget.onCreateTask() &&
                  mounted &&
                  !_taskMenu.isShowing) {
                _toggleTaskMenu();
              }
            },
          ),
          _TaskActionRow(
            icon: 'assets/icons/extension_market/detail/chat-dots.svg',
            label: '直接聊天',
            onTap: () {
              _closeTaskMenu();
              widget.onStartIndependent();
            },
          ),
        ],
      ),
    );
  }

  Widget _buildTaskBookList(List<BookLibraryItem> books) {
    if (_loading) {
      return const Center(
        child: Text(
          '正在读取学习任务…',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(color: _mutedInk, fontSize: 13),
        ),
      );
    }
    if (_loadError != null) {
      return Center(
        child: TextButton(
          onPressed: () => unawaited(_loadReadingBooks()),
          child: Text(
            _loadError!,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      );
    }
    if (books.isNotEmpty || _filteredTopics.isNotEmpty) {
      return Material(
        type: MaterialType.transparency,
        child: ListView(
          padding: EdgeInsets.zero,
          children: [
            if (_filteredTopics.isNotEmpty) ...[
              const Padding(
                padding: EdgeInsets.fromLTRB(8, 3, 8, 4),
                child: Text('主题任务', style: TextStyle(color: _mutedInk)),
              ),
              for (final task in _filteredTopics)
                _TaskMenuRow(
                  title: task.title,
                  hint: '在当前对话中使用此任务',
                  selected: task.id == widget.selectedTask?.id,
                  onLongPress: (anchor) => _showRemoveMenu(anchor, task),
                  onTap: () {
                    _closeTaskMenu();
                    widget.onSelectTask(task);
                  },
                ),
            ],
            if (books.isNotEmpty) ...[
              const Padding(
                padding: EdgeInsets.fromLTRB(8, 3, 8, 4),
                child: Text('阅读任务', style: TextStyle(color: _mutedInk)),
              ),
              for (final item in books)
                if (_readingTasks[item.book.id] case final task?)
                  _TaskMenuRow(
                    title: item.book.title,
                    hint: '在主界面聊这本书',
                    selected: task.id == widget.selectedTask?.id,
                    onLongPress: (anchor) => _showRemoveMenu(anchor, task),
                    onTap: () {
                      _closeTaskMenu();
                      widget.onSelectTask(task);
                    },
                  ),
            ],
          ],
        ),
      );
    }
    return Center(
      child: Text(
        _query.trim().isEmpty ? '还没有学习任务' : '没有找到学习任务',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(color: _mutedInk, fontSize: 13),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final expanded = _taskMenu.isShowing;
    final title = widget.selectedTask?.title ?? '学习任务';
    final maxWidth = math
        .max(
          1.0,
          math.min(_taskTriggerMaxWidth, MediaQuery.sizeOf(context).width - 24),
        )
        .toDouble();
    final trigger = CompositedTransformTarget(
      link: _anchorLink,
      child: Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Align(
          alignment: Alignment.centerLeft,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: maxWidth),
            child: Semantics(
              button: true,
              expanded: expanded,
              label: '$title，切换学习任务',
              child: Material(
                type: MaterialType.transparency,
                child: InkWell(
                  borderRadius: BorderRadius.circular(13),
                  radius: 16,
                  splashColor: const Color(0x12252932),
                  highlightColor: Colors.transparent,
                  onTap: _toggleTaskMenu,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 7),
                    child: _GlassPanel(
                      radius: 13,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 11,
                        vertical: 8,
                      ),
                      child: AnimatedOpacity(
                        opacity: expanded ? .55 : 1,
                        duration: const Duration(milliseconds: 180),
                        curve: Curves.easeInOut,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            SvgPicture.asset(
                              'assets/images/reading_task_book.svg',
                              width: 18,
                              height: 18,
                            ),
                            const SizedBox(width: 7),
                            Flexible(
                              child: Text(
                                title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: _ink,
                                  fontSize: 13,
                                  height: 1.1,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ),
                            const SizedBox(width: 5),
                            AnimatedRotation(
                              turns: expanded ? .5 : 0,
                              duration: const Duration(milliseconds: 180),
                              curve: Curves.easeInOut,
                              child: Icon(
                                PhosphorIconsRegular.caretDown,
                                size: 14,
                                color: _mutedInk,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    return OverlayPortal(
      controller: _taskMenu,
      overlayChildBuilder: (context) => ListenableBuilder(
        listenable: _searchTransitionController,
        builder: (context, _) => _buildTaskOverlay(context),
      ),
      child: trigger,
    );
  }
}

class _TaskMenuRow extends StatelessWidget {
  const _TaskMenuRow({
    required this.title,
    required this.hint,
    required this.onTap,
    required this.onLongPress,
    this.selected = false,
  });

  static const _radius = BorderRadius.all(Radius.circular(10));

  final String title;
  final String hint;
  final VoidCallback onTap;
  final ValueChanged<BuildContext> onLongPress;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final tile = ListTile(
      dense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 8),
      shape: const RoundedRectangleBorder(borderRadius: _radius),
      textColor: _ink,
      selectedColor: _ink,
      selectedTileColor: Colors.transparent,
      title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
      selected: selected,
      onTap: onTap,
      onLongPress: () => onLongPress(context),
    );
    return Semantics(
      button: true,
      hint: hint,
      child: selected
          ? Ink(
              decoration: const BoxDecoration(
                borderRadius: _radius,
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Color(0xFFD3D3D3),
                    Color(0xFFE7E7E7),
                    Color(0xFFF0F0F0),
                  ],
                  stops: [0, .09, .22],
                ),
              ),
              child: tile,
            )
          : tile,
    );
  }
}

class _TaskActionRow extends StatelessWidget {
  const _TaskActionRow({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final String icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: label,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: BorderRadius.circular(9),
          onTap: onTap,
          child: SizedBox(
            height: 48,
            child: Row(
              children: [
                const SizedBox(width: 5),
                SvgPicture.asset(icon, width: 20, height: 20),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: _ink,
                      fontSize: 14,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SearchField extends StatelessWidget {
  const _SearchField({
    super.key,
    required this.controller,
    required this.hintText,
    required this.onChanged,
    this.focusNode,
    this.height = 38,
    this.expanded = false,
  });

  final TextEditingController controller;
  final String hintText;
  final ValueChanged<String> onChanged;
  final FocusNode? focusNode;
  final double height;
  final bool expanded;

  @override
  Widget build(BuildContext context) {
    final radius = expanded ? 15.0 : 11.0;
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        boxShadow: expanded
            ? const [
                BoxShadow(
                  color: Color(0x16000000),
                  blurRadius: 16,
                  offset: Offset(0, 4),
                ),
              ]
            : null,
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(radius),
        child: BackdropFilter(
          filter: ImageFilter.blur(
            sigmaX: expanded ? 14 : 0,
            sigmaY: expanded ? 14 : 0,
          ),
          child: Container(
            height: height,
            padding: EdgeInsets.symmetric(horizontal: expanded ? 13 : 10),
            decoration: BoxDecoration(
              color: expanded
                  ? const Color(0xD9FFFFFF)
                  : const Color(0x60E9EDF1),
              borderRadius: BorderRadius.circular(radius),
              border: expanded
                  ? Border.all(color: const Color(0xDFFFFFFF))
                  : null,
            ),
            child: Row(
              children: [
                SvgPicture.asset(
                  'assets/images/reading_sidebar_search.svg',
                  width: 16,
                  height: 16,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: TextField(
                    controller: controller,
                    focusNode: focusNode,
                    onChanged: onChanged,
                    style: TextStyle(color: _ink, fontSize: 14, height: 1.2),
                    decoration: InputDecoration(
                      hintText: hintText,
                      hintStyle: TextStyle(
                        color: _mutedInk,
                        fontSize: 14,
                        height: 1.2,
                      ),
                      isCollapsed: true,
                      border: InputBorder.none,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _GlassPanel extends StatelessWidget {
  const _GlassPanel({
    required this.child,
    required this.radius,
    this.padding = EdgeInsets.zero,
    this.fillColor = const Color(0xEFFFFFFF),
  });

  final Widget child;
  final double radius;
  final EdgeInsetsGeometry padding;
  final Color fillColor;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        boxShadow: const [
          BoxShadow(
            color: Color(0x1B17212B),
            blurRadius: 22,
            offset: Offset(0, 8),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(radius),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 14, sigmaY: 14),
          child: Container(
            padding: padding,
            decoration: BoxDecoration(
              color: fillColor,
              borderRadius: BorderRadius.circular(radius),
              border: Border.all(color: const Color(0xDFFFFFFF)),
            ),
            child: child,
          ),
        ),
      ),
    );
  }
}

const _ink = Color(0xFF252932);
const _mutedInk = Color(0xFF737A84);
