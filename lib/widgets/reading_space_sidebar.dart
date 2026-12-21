import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';

import '../features/capabilities/presentation/official_tool_scope.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:path/path.dart' as p;
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';

import '../features/ai_study_annotation/data/ai_conversation_history.dart';
import '../config/colors.dart';
import '../models/book_library_item.dart';
import '../models/book_recognition.dart';
import '../services/book_library_service.dart';
import '../services/learning_space_store.dart';
import '../services/conversation_sidebar_status.dart';
import '../services/pi_profile_store.dart';
import 'app_toast.dart';
import 'book_cover.dart';
import 'book_file_cover_image.dart';
import 'book_source_import.dart';
import 'learning_controls.dart' show isLearningTablet;
import 'learning_task_actions.dart';
import 'login_input_focus.dart';
import 'pi_press_theme.dart';
import 'pi_profile_avatar.dart';

export '../services/conversation_sidebar_status.dart'
    show SidebarConversationStatus;

enum _ConversationAction { rename, select, delete }

enum _LearningTaskAction { manageMaterial, pin, delete }

DateTime _historyDate(AiConversationRecord record) =>
    record.isReadingCompanion ? record.companionLastUsedAt : record.updatedAt;

int _compareHistory(AiConversationRecord a, AiConversationRecord b) {
  final recent = _historyDate(b).compareTo(_historyDate(a));
  if (recent != 0) return recent;
  final created = b.createdAt.compareTo(a.createdAt);
  return created != 0 ? created : a.id.compareTo(b.id);
}

String? _singleLineExcerpt(AiConversationRecord record) =>
    record.companionPassageExcerpt?.replaceAll(RegExp(r'\s+'), ' ').trim();

/// Shows learning tasks on the homepage and book history inside companion.
class ReadingSpaceSidebar extends StatefulWidget {
  static const background = Color(0xFFF8F7F5);

  const ReadingSpaceSidebar({
    super.key,
    required this.onNewConversation,
    this.onDismiss,
    required this.onOpenBook,
    required this.onOpenConversation,
    this.onOpenConversationMatch,
    required this.onOpenLibrary,
    required this.onOpenExtensionMarket,
    this.onOpenSchedules,
    this.unreadSchedules,
    this.onOpenAccount,
    this.onOpenProductMessages,
    this.accountProfile,
    this.unreadProductMessageCount,
    this.onConversationChanged,
    this.onBeforeConversationDeleted,
    this.onConversationDeleted,
    this.bookLibraryService,
    this.historyService,
    this.activeConversationId,
    this.statusForConversation,
    this.statusChanges,
    this.onStatusRecordsChanged,
    this.companionMode = false,
    this.onExitCompanion,
    this.initiallyExpandedHistoryBookId,
    this.currentBookId,
    this.currentBookTitle = '',
    this.onCreateLearningTask,
    this.onOpenTaskKnowledge,
    this.onTasksRemoved,
  });

  final VoidCallback onNewConversation;
  final VoidCallback? onDismiss;
  final ValueChanged<BookLibraryItem> onOpenBook;
  final ValueChanged<AiConversationRecord> onOpenConversation;
  final void Function(AiConversationRecord record, String? messageId)?
  onOpenConversationMatch;
  final VoidCallback onOpenLibrary;
  final VoidCallback onOpenExtensionMarket;
  final VoidCallback? onOpenSchedules;
  final ValueListenable<bool>? unreadSchedules;
  final VoidCallback? onOpenAccount;
  final VoidCallback? onOpenProductMessages;
  final ValueListenable<PiProfile>? accountProfile;
  final ValueListenable<int>? unreadProductMessageCount;
  final ValueChanged<AiConversationRecord>? onConversationChanged;
  final Future<void> Function(AiConversationRecord)?
  onBeforeConversationDeleted;
  final ValueChanged<AiConversationRecord>? onConversationDeleted;
  final BookLibraryService? bookLibraryService;
  final AiConversationHistoryService? historyService;
  final String? activeConversationId;
  final SidebarConversationStatus? Function(AiConversationRecord)?
  statusForConversation;
  final Listenable? statusChanges;
  final void Function(Iterable<AiConversationRecord>)? onStatusRecordsChanged;
  final bool companionMode;
  final VoidCallback? onExitCompanion;
  final int? initiallyExpandedHistoryBookId;
  final int? currentBookId;
  final String currentBookTitle;
  final VoidCallback? onCreateLearningTask;
  final ValueChanged<LearningTask>? onOpenTaskKnowledge;
  final ValueChanged<Set<int>>? onTasksRemoved;

  @override
  ReadingSpaceSidebarState createState() => ReadingSpaceSidebarState();
}

bool _useDenseRows(BuildContext context) =>
    !MediaQuery.accessibleNavigationOf(context) &&
    MediaQuery.textScalerOf(context).scale(16) <= 18;

class ReadingSpaceSidebarState extends State<ReadingSpaceSidebar> {
  static const _ink = Color(0xFF131312);
  static const _mutedInk = Color(0xFF686B6A);
  static const _line = Color(0xFFE9EBEE);
  static const _selected = Color(0xFFF1F3F5);
  bool get _phone => !isLearningTablet(context);
  bool get _dense => _phone && _useDenseRows(context);
  double get _accountBarHeight => _phone ? 56.0 : 66.0;
  static const _taskControlSize = 48.0;
  static const _taskFooterHeight = 38.0;
  static final _accountPressOverlay = WidgetStateProperty.resolveWith<Color?>(
    (states) =>
        states.contains(WidgetState.pressed) ? Colors.transparent : null,
  );
  static final _accountActionStyle = ButtonStyle(
    fixedSize: const WidgetStatePropertyAll(Size.square(48)),
    visualDensity: VisualDensity.standard,
    splashFactory: NoSplash.splashFactory,
    overlayColor: _accountPressOverlay,
  );
  static final _dialogShape = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(18),
    side: const BorderSide(color: Color(0xFFE6E8EB)),
  );

  late final BookLibraryService _library =
      widget.bookLibraryService ?? BookLibraryService();
  late final AiConversationHistoryService _history =
      widget.historyService ?? AiConversationHistoryService.instance;

  List<BookLibraryItem> _books = const [];
  Map<int, String> _bookNamesById = const {};
  Map<int, List<AiConversationRecord>> _bookConversations = const {};
  List<AiConversationRecord> _independentConversations = const [];
  List<AiConversationRecord> _learningSearchRecords = const [];
  List<LearningTask> _learningTasks = const [];
  Set<int> _removedTaskIds = const {};
  LearningSpaceStore? _taskStore;
  final _expandedTasks = <int>{};
  final _taskScrollController = ScrollController();
  final _selectedTaskIds = <int>{};
  bool _selectingTasks = false;
  bool _taskActionPending = false;
  bool get _scopedTasks => widget.onCreateLearningTask != null;
  bool get _learningMode =>
      !widget.companionMode && widget.onCreateLearningTask != null;
  bool _selectionMode = false;
  int? _selectionBookId;
  int? _selectionTaskId;
  String _selectionTitle = '';
  final Set<String> _selectedConversationIds = {};
  final GlobalKey _sidebarKey = GlobalKey();
  int? _expandedBookId;
  bool _conversationsExpanded = false;
  String? _infoTitle;
  bool _loading = true;
  String? _error;
  int _loadGeneration = 0;

  @override
  void initState() {
    super.initState();
    _expandedBookId = widget.initiallyExpandedHistoryBookId;
    _conversationsExpanded = _expandedBookId != null;
    unawaited(_load());
  }

  @override
  void dispose() {
    _taskScrollController.dispose();
    super.dispose();
  }

  Future<void> _load({bool showLoading = true}) async {
    final generation = ++_loadGeneration;
    if (mounted && showLoading) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final store = _scopedTasks ? await LearningSpaceStore.open() : null;
      final (allBooks, history, directory) = await (
        _library.listBooks(),
        _history.list(
          allBooks: true,
          companionMode: _scopedTasks ? null : widget.companionMode,
        ),
        store?.taskDirectory() ??
            Future.value((
              tasks: const <LearningTask>[],
              removedIds: const <int>{},
            )),
      ).wait;
      await store?.checkAccount();
      if (!mounted || generation != _loadGeneration) return;
      final tasks = directory.tasks;
      final taskIds = tasks.map((task) => task.id).toSet();
      final removedIds = directory.removedIds;
      final taskBooks = {for (final task in tasks) task.id: task.bookId};
      final records = <AiConversationRecord>[
        for (final record in history)
          if (!widget.companionMode ||
              record.isReadingCompanion ||
              (record.bookId != null &&
                  taskBooks[record.learningTaskId] == record.bookId))
            if (!_scopedTasks ||
                record.learningTaskId == null ||
                taskIds.contains(record.learningTaskId) ||
                removedIds.contains(record.learningTaskId))
              record,
      ];
      final byId = <int, List<AiConversationRecord>>{};
      final bookIds = {for (final item in allBooks) ?item.book.id};
      final byTitle = <String, int>{
        for (final item in allBooks)
          if (item.book.id != null && item.book.title.trim().isNotEmpty)
            item.book.title.trim(): item.book.id!,
      };
      final independent = <AiConversationRecord>[];
      for (final record in records) {
        if (_learningMode) {
          if (!record.isReadingCompanion &&
              (record.learningTaskId == null ||
                  removedIds.contains(record.learningTaskId))) {
            independent.add(record);
          }
          continue;
        }
        final id = record.bookId ?? byTitle[record.bookName.trim()];
        if (id == null || !bookIds.contains(id)) {
          independent.add(record);
          continue;
        }
        (byId[id] ??= <AiConversationRecord>[]).add(record);
      }
      for (final conversations in byId.values) {
        conversations.sort(_compareHistory);
      }
      independent.sort(_compareHistory);
      setState(() {
        _books = _learningMode
            ? orderedReadingTaskBooks(allBooks, tasks)
            : allBooks.where((item) => byId.containsKey(item.book.id)).toList();
        _taskStore = store;
        _learningTasks = tasks;
        _removedTaskIds = removedIds;
        _selectedTaskIds.retainAll(taskIds);
        _expandedTasks.retainAll(taskIds);
        _learningSearchRecords = _learningMode ? records : const [];
        _bookNamesById = {
          for (final item in allBooks)
            if (item.book.id != null && item.book.title.trim().isNotEmpty)
              item.book.id!: item.book.title.trim(),
        };
        _bookConversations = byId;
        _independentConversations = independent;
        _loading = false;
      });
      widget.onStatusRecordsChanged?.call(
        _learningMode ? _learningSearchRecords : records,
      );
    } catch (_) {
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _loading = false;
        _error = '侧栏内容暂时无法加载，请重试';
      });
    }
  }

  void _showInfo(String title) => setState(() => _infoTitle = title);

  List<AiConversationRecord> get _allConversations {
    if (_learningMode) return _learningSearchRecords;
    final byId = <String, AiConversationRecord>{};
    for (final conversations in _bookConversations.values) {
      for (final record in conversations) {
        byId[record.id] = record;
      }
    }
    for (final record in _independentConversations) {
      byId[record.id] = record;
    }
    return byId.values.toList(growable: false);
  }

  int? _activeTaskId(AiConversationRecord record) =>
      _removedTaskIds.contains(record.learningTaskId)
      ? null
      : record.learningTaskId;

  String _searchBookName(AiConversationRecord record) {
    final taskId = _activeTaskId(record);
    if (_learningMode && !record.isReadingCompanion && taskId != null) {
      return _learningTasks
              .where((task) => task.id == taskId)
              .firstOrNull
              ?.title ??
          '';
    }
    final persistedName = record.bookName.trim();
    if (persistedName.isNotEmpty) return persistedName;
    return _bookNamesById[record.bookId]?.trim() ?? '';
  }

  void _openSearch() {
    showGeneralDialog<void>(
      context: context,
      barrierDismissible: false,
      barrierLabel: _learningMode ? '搜索学习空间' : '搜索伴读历史',
      barrierColor: Colors.white,
      transitionDuration: Duration.zero,
      pageBuilder: (searchContext, animation, secondaryAnimation) {
        return _ReadingSpaceSearchPage(
          records: _allConversations,
          bookNameForRecord: _searchBookName,
          onOpenConversation: (record, messageId) {
            Navigator.of(searchContext).pop();
            final callback = widget.onOpenConversationMatch;
            if (callback != null) {
              callback(record, messageId);
            } else {
              widget.onOpenConversation(record);
            }
          },
        );
      },
    );
  }

  void _toggleBook(BookLibraryItem item) {
    final id = item.book.id;
    if (id == null) return;
    setState(() {
      _expandedBookId = _expandedBookId == id ? null : id;
      _conversationsExpanded = false;
    });
  }

  RelativeRect _menuPosition(
    BuildContext anchorContext, {
    required double menuHeight,
    double? menuWidth,
  }) {
    final anchor = anchorContext.findRenderObject()! as RenderBox;
    final overlay =
        Overlay.of(anchorContext).context.findRenderObject()! as RenderBox;
    final sidebar =
        _sidebarKey.currentContext!.findRenderObject()! as RenderBox;
    final anchorRect = Rect.fromPoints(
      anchor.localToGlobal(Offset.zero, ancestor: overlay),
      anchor.localToGlobal(
        anchor.size.bottomRight(Offset.zero),
        ancestor: overlay,
      ),
    );
    final sidebarRect = Rect.fromPoints(
      sidebar.localToGlobal(Offset.zero, ancestor: overlay),
      sidebar.localToGlobal(
        sidebar.size.bottomRight(Offset.zero),
        ancestor: overlay,
      ),
    );
    final width = menuWidth ?? 210.0;
    final left = anchorRect.left
        .clamp(sidebarRect.left + 8, sidebarRect.right - width - 8)
        .toDouble();
    final safeTop = sidebarRect.top + 8;
    final safeBottom = sidebarRect.bottom - 8;
    final below = anchorRect.bottom + 4;
    final top = below + menuHeight <= safeBottom
        ? below
        : (anchorRect.top - menuHeight - 4)
              .clamp(safeTop, safeBottom - menuHeight)
              .toDouble();
    return RelativeRect.fromRect(
      Rect.fromLTWH(left, top, menuWidth ?? 0, 0),
      Offset.zero & overlay.size,
    );
  }

  void _showActionError(String message) {
    if (!mounted) return;
    AppToast.show(context, message);
  }

  void _enterSelection(
    AiConversationRecord record, {
    required int? bookId,
    required String groupTitle,
  }) {
    if (_taskActionPending) return;
    setState(() {
      _selectingTasks = false;
      _selectedTaskIds.clear();
      _selectionMode = true;
      _selectionBookId = bookId;
      _selectionTaskId = _learningMode ? _activeTaskId(record) : null;
      _selectionTitle = groupTitle;
      _selectedConversationIds
        ..clear()
        ..add(record.id);
    });
  }

  void _exitSelection() {
    setState(() {
      _selectionMode = false;
      _selectionBookId = null;
      _selectionTaskId = null;
      _selectionTitle = '';
      _selectedConversationIds.clear();
    });
  }

  List<AiConversationRecord> get _selectionRecords => _selectionTaskId != null
      ? _learningSearchRecords
            .where((record) => record.learningTaskId == _selectionTaskId)
            .toList()
      : _selectionBookId == null
      ? _independentConversations
      : _bookConversations[_selectionBookId] ?? const [];

  void _toggleSelection(AiConversationRecord record) {
    setState(() {
      if (!_selectedConversationIds.add(record.id)) {
        _selectedConversationIds.remove(record.id);
      }
    });
  }

  void _toggleSelectAll() {
    final records = _selectionRecords;
    final allSelected =
        records.isNotEmpty &&
        records.every((record) => _selectedConversationIds.contains(record.id));
    setState(() {
      if (allSelected) {
        _selectedConversationIds.clear();
      } else {
        _selectedConversationIds
          ..clear()
          ..addAll(records.map((record) => record.id));
      }
    });
  }

  Future<void> _showConversationMenu(
    BuildContext anchorContext,
    AiConversationRecord record, {
    required int? bookId,
    required String groupTitle,
  }) async {
    final action = await showMenu<_ConversationAction>(
      context: anchorContext,
      position: _menuPosition(
        anchorContext,
        menuHeight: bookId == null ? 204 : 252,
      ),
      color: Colors.white,
      surfaceTintColor: Colors.transparent,
      elevation: 10,
      constraints: const BoxConstraints(maxWidth: 210),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(11),
        side: const BorderSide(color: Color(0xFFE7E9EC)),
      ),
      menuPadding: const EdgeInsets.symmetric(vertical: 4),
      items: [
        _menuItem(
          _ConversationAction.rename,
          PhosphorIconsRegular.pencilSimple,
          '重命名',
        ),
        _menuItem(
          _ConversationAction.select,
          PhosphorIconsRegular.checkCircle,
          '多选',
        ),
        _menuItem(
          _ConversationAction.delete,
          PhosphorIconsRegular.trash,
          '删除',
          destructive: true,
        ),
      ],
    );
    if (!mounted) return;
    switch (action) {
      case _ConversationAction.rename:
        await _renameConversation(record);
        break;
      case _ConversationAction.select:
        _enterSelection(record, bookId: bookId, groupTitle: groupTitle);
        break;
      case _ConversationAction.delete:
        await _deleteConversations([record]);
        break;
      case null:
        break;
    }
  }

  PopupMenuItem<_ConversationAction> _menuItem(
    _ConversationAction action,
    IconData icon,
    String label, {
    bool destructive = false,
  }) => PopupMenuItem(
    value: action,
    height: 48,
    padding: const EdgeInsets.symmetric(horizontal: 12),
    child: _MenuLabel(
      icon: icon,
      label: label,
      color: destructive ? const Color(0xFFB94A45) : _ink,
      showDivider: !destructive,
    ),
  );

  Future<void> _renameConversation(AiConversationRecord record) async {
    var dialogTitle = record.displayTitle;
    final title = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        shape: _dialogShape,
        title: const Text('重命名会话'),
        content: TextFormField(
          initialValue: record.displayTitle,
          autofocus: true,
          maxLength: 60,
          decoration: InputDecoration(
            labelText: '会话名称',
            labelStyle: const TextStyle(color: _mutedInk),
            counterStyle: const TextStyle(color: _mutedInk),
            enabledBorder: const UnderlineInputBorder(
              borderSide: BorderSide(color: _line),
            ),
            focusedBorder: const UnderlineInputBorder(
              borderSide: BorderSide(color: _ink, width: 1.5),
            ),
          ),
          onChanged: (value) => dialogTitle = value,
          onFieldSubmitted: (value) => Navigator.pop(dialogContext, value),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('取消'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: _ink,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(dialogContext, dialogTitle),
            child: const Text('确定'),
          ),
        ],
      ),
    );
    final normalized = title?.trim() ?? '';
    if (!mounted || normalized.isEmpty) return;
    try {
      await _history.rename(record.id, normalized);
      widget.onConversationChanged?.call(
        await _history.get(record.id) ?? record,
      );
      await _load();
    } catch (error) {
      _showActionError('重命名失败：$error');
    }
  }

  Future<void> _deleteConversations(
    Iterable<AiConversationRecord> conversations,
  ) async {
    final selected = conversations.toList(growable: false);
    if (selected.isEmpty) return;
    final ids = selected.map((record) => record.id).toSet();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        shape: _dialogShape,
        title: Text('删除 ${ids.length} 个会话？'),
        content: const Text('删除后无法恢复。书籍和笔记不会受影响。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('取消'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFFB94A45),
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    try {
      for (final record in selected) {
        await widget.onBeforeConversationDeleted?.call(record);
      }
      await _history.delete(ids);
      if (!mounted) return;
      for (final record in selected) {
        widget.onConversationDeleted?.call(record);
      }
      if (_selectionMode) _exitSelection();
      await _load();
    } catch (error) {
      _showActionError('删除失败：$error');
    }
  }

  bool get hasInnerPage =>
      _infoTitle != null || _selectionMode || _selectingTasks;

  void exitInnerPage() {
    if (_infoTitle != null) {
      setState(() => _infoTitle = null);
    } else if (_selectingTasks) {
      _exitTaskSelection();
    } else if (_selectionMode) {
      _exitSelection();
    }
  }

  @override
  Widget build(BuildContext context) {
    final infoTitle = _infoTitle;
    final child = infoTitle != null
        ? _buildInfoView(infoTitle)
        : Column(
            children: [
              _buildHeader(),
              Expanded(child: _buildBody()),
            ],
          );
    return PopScope<void>(
      canPop: widget.onDismiss == null && !hasInnerPage,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (hasInnerPage) {
          exitInnerPage();
        } else {
          widget.onDismiss?.call();
        }
      },
      child: Listener(
        behavior: HitTestBehavior.opaque,
        child: Material(
          key: _sidebarKey,
          color: ReadingSpaceSidebar.background,
          child: SafeArea(
            right: false,
            bottom: infoTitle != null,
            child: child,
          ),
        ),
      ),
    );
  }

  Widget _buildSelectionHeader() {
    final allSelected =
        _selectionRecords.isNotEmpty &&
        _selectionRecords.every(
          (record) => _selectedConversationIds.contains(record.id),
        );
    final selectedCount = _selectedConversationIds.length;
    return SizedBox(
      height: 62,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10),
        child: Row(
          children: [
            TextButton.icon(
              onPressed: _toggleSelectAll,
              icon: Icon(
                allSelected
                    ? PhosphorIconsFill.checkSquare
                    : PhosphorIconsRegular.square,
                size: 19,
              ),
              label: const Text('全选'),
              style: TextButton.styleFrom(foregroundColor: _ink),
            ),
            Expanded(
              child: Center(
                child: Text(
                  '$_selectionTitle · 已选 ($selectedCount)',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: _ink,
                    fontSize: 15,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ),
            TextButton(
              onPressed: _exitSelection,
              style: TextButton.styleFrom(foregroundColor: _ink),
              child: const Text('取消'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHeader() {
    return SizedBox(
      height: _phone ? 52 : 72,
      child: Padding(
        padding: _phone
            ? const EdgeInsets.fromLTRB(20, 3, 10, 1)
            : const EdgeInsets.fromLTRB(20, 10, 10, 6),
        child: Row(
          children: [
            Expanded(
              child: Row(
                children: [
                  Flexible(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text(
                        _learningMode ? '学习空间' : '伴读',
                        maxLines: 1,
                        style: TextStyle(
                          color: _ink,
                          fontFamily: 'NotoSerifCJKSC',
                          fontSize: _phone ? 24 : 30,
                          fontWeight: FontWeight.w600,
                          letterSpacing: .6,
                        ),
                      ),
                    ),
                  ),
                  if (!_learningMode && widget.onExitCompanion != null)
                    TextButton.icon(
                      onPressed: widget.onExitCompanion,
                      style: TextButton.styleFrom(
                        foregroundColor: const Color(0xFF595C61),
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        textStyle: TextStyle(
                          fontFamily: 'NotoSansCJKSC',
                          fontSize: _phone ? 15 : 16,
                        ),
                      ),
                      icon: Icon(Icons.logout_rounded, size: _phone ? 19 : 21),
                      label: const Text('退出伴读'),
                    ),
                ],
              ),
            ),
            Semantics(
              button: true,
              label: _learningMode ? '搜索学习空间' : '搜索伴读历史',
              child: InkResponse(
                onTap: _openSearch,
                radius: 24,
                child: SizedBox(
                  width: 48,
                  height: 48,
                  child: Center(
                    child: SvgPicture.asset(
                      'assets/images/reading_sidebar_search.svg',
                      width: _phone ? 22 : 26,
                      height: _phone ? 22 : 26,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBody() {
    return LayoutBuilder(
      builder: (context, constraints) {
        final inset = (constraints.maxWidth * .05).clamp(12.0, 20.0);
        final bottom = math.max(18.0, MediaQuery.paddingOf(context).bottom);
        final clearance = _accountBarHeight + bottom;
        return Stack(
          fit: StackFit.expand,
          children: [
            _buildHistoryList(constraints.maxHeight - clearance, clearance),
            Positioned(
              left: inset,
              right: inset,
              bottom: bottom,
              child: _buildAccountBar(),
            ),
          ],
        );
      },
    );
  }

  Widget _buildQuickActions() {
    return Column(
      children: [
        _QuickAction(
          phone: _phone,
          label: '新建会话',
          icon: SvgPicture.asset(
            'assets/images/home_new_conversation_icon.svg',
          ),
          onTap: widget.onNewConversation,
        ),
        _QuickAction(
          phone: _phone,
          label: '市场',
          icon: Icon(
            PhosphorIconsRegular.puzzlePiece,
            size: _phone ? 20 : 24,
            color: _ink,
          ),
          onTap: widget.onOpenExtensionMarket,
        ),
        if (widget.onOpenSchedules case final open?)
          PiPressTheme(
            child: _QuickAction(
              phone: _phone,
              label: '定时任务',
              icon: Icon(
                PhosphorIconsRegular.clock,
                size: _phone ? 20 : 24,
                color: _ink,
              ),
              onTap: open,
              trailing: widget.unreadSchedules == null
                  ? null
                  : ValueListenableBuilder<bool>(
                      valueListenable: widget.unreadSchedules!,
                      builder: (_, unread, _) => !unread
                          ? const SizedBox.shrink()
                          : Semantics(
                              label: '有新结果',
                              child: const DecoratedBox(
                                decoration: BoxDecoration(
                                  color: Color(0xff287dff),
                                  shape: BoxShape.circle,
                                ),
                                child: SizedBox.square(dimension: 7),
                              ),
                            ),
                    ),
            ),
          ),
        _QuickAction(
          phone: _phone,
          label: '知识库',
          icon: Icon(
            PhosphorIconsRegular.folderOpen,
            size: _phone ? 20 : 24,
            color: _ink,
          ),
          onTap: widget.onOpenLibrary,
        ),
        _QuickAction(
          phone: _phone,
          label: '社区',
          icon: Icon(
            PhosphorIconsRegular.users,
            size: _phone ? 20 : 24,
            color: _ink,
          ),
          onTap: () => _showInfo('社区'),
        ),
        if (!_phone) const SizedBox(height: 6),
      ],
    );
  }

  Widget _buildLearningTasks(double availableHeight) {
    final taskAreaHeight = (availableHeight * .36).clamp(0.0, 360.0);
    final listHeight = _selectingTasks
        ? (taskAreaHeight - _taskFooterHeight).clamp(0.0, 360.0)
        : taskAreaHeight;
    final topics = _learningTasks.where((task) => task.bookId == null);
    final reading = {for (final task in _learningTasks) ?task.bookId: task};
    return _buildSection(
      title: '学习任务',
      headerHeight: _dense && !_selectingTasks ? 40 : _taskControlSize,
      // Give short windows more room for the first independent conversation.
      bottomPadding: _selectingTasks
          ? 0
          : (availableHeight - 620).clamp(0.0, _phone ? 4.0 : 14.0),
      trailing: _selectingTasks
          ? TextButton(
              onPressed: _taskActionPending ? null : _exitTaskSelection,
              style: _taskTextButtonStyle(_ink, height: _taskControlSize),
              child: const Text('取消'),
            )
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _taskIconButton(
                  tooltip: '多选学习任务',
                  onPressed: topics.isEmpty && _books.isEmpty
                      ? null
                      : _enterTaskSelection,
                  color: _mutedInk,
                  icon: PhosphorIconsBold.dotsThree,
                  isMenu: true,
                ),
                _taskIconButton(
                  tooltip: '新建学习任务',
                  color: _mutedInk,
                  icon: PhosphorIconsRegular.plus,
                  onPressed: widget.onCreateLearningTask,
                ),
              ],
            ),
      children: [
        ConstrainedBox(
          constraints: BoxConstraints(maxHeight: listHeight),
          // Ink in the rows paints on this surface, within the task viewport.
          child: Material(
            type: MaterialType.transparency,
            clipBehavior: Clip.hardEdge,
            child: ScrollConfiguration(
              behavior: ScrollConfiguration.of(
                context,
              ).copyWith(scrollbars: false),
              child: Scrollbar(
                controller: _taskScrollController,
                thickness: 3,
                radius: const Radius.circular(3),
                child: ListView(
                  key: const ValueKey('sidebar-learning-tasks'),
                  controller: _taskScrollController,
                  primary: false,
                  shrinkWrap: true,
                  padding: EdgeInsets.zero,
                  children: [
                    if (topics.isNotEmpty) ...[
                      _taskGroupLabel('主题任务'),
                      for (final task in topics) _buildExpandableTask(task),
                    ],
                    if (_books.isNotEmpty) ...[
                      if (topics.isNotEmpty) SizedBox(height: _phone ? 2 : 5),
                      _taskGroupLabel('阅读任务'),
                      for (final item in _books)
                        _buildExpandableTask(
                          reading[item.book.id]!,
                          item: item,
                        ),
                    ],
                    if (topics.isEmpty && _books.isEmpty)
                      _EmptyRow(
                        text: '还没有学习任务',
                        icon: PhosphorIconsRegular.calendarBlank,
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
        if (_selectingTasks) _buildTaskSelectionActions(),
      ],
    );
  }

  Widget _taskGroupLabel(String title) => Padding(
    padding: EdgeInsets.symmetric(horizontal: 9, vertical: _phone ? 1 : 2),
    child: Text(
      title,
      style: TextStyle(color: _mutedInk, fontSize: _phone ? 12 : 14),
    ),
  );

  Widget _taskIconButton({
    required String tooltip,
    required IconData icon,
    required Color color,
    required VoidCallback? onPressed,
    bool isMenu = false,
  }) => SizedBox.square(
    dimension: _taskControlSize,
    child: IconButton(
      tooltip: tooltip,
      padding: EdgeInsets.zero,
      color: color,
      icon: Icon(icon, size: _phone ? 20 : null),
      style: isMenu
          ? ButtonStyle(
              splashFactory: NoSplash.splashFactory,
              overlayColor: WidgetStateProperty.resolveWith(
                (states) => states.contains(WidgetState.pressed)
                    ? Colors.transparent
                    : null,
              ),
            )
          : null,
      onPressed: onPressed,
    ),
  );

  ButtonStyle _taskTextButtonStyle(
    Color color, {
    double height = _taskFooterHeight,
  }) => TextButton.styleFrom(
    foregroundColor: color,
    minimumSize: Size(_taskControlSize, height),
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    visualDensity: VisualDensity.standard,
  );

  void _enterTaskSelection() {
    if (_selectionMode) _exitSelection();
    setState(() => _selectingTasks = true);
  }

  void _exitTaskSelection() {
    if (_taskActionPending) return;
    setState(() {
      _selectingTasks = false;
      _selectedTaskIds.clear();
    });
  }

  Widget _buildTaskSelectionActions() {
    final selected = _learningTasks
        .where((task) => _selectedTaskIds.contains(task.id))
        .toList();
    final enabled = selected.isNotEmpty && !_taskActionPending;
    return Material(
      key: const ValueKey('sidebar-task-selection-actions'),
      color: ReadingSpaceSidebar.background,
      child: DecoratedBox(
        decoration: const BoxDecoration(
          border: Border(top: BorderSide(color: _line)),
        ),
        child: Row(
          children: [
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(left: 9),
                child: Text(
                  '已选 ${selected.length} 项',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: _mutedInk),
                ),
              ),
            ),
            TextButton(
              style: _taskTextButtonStyle(_ink),
              onPressed: enabled ? () => _editTasks(selected, pin: true) : null,
              child: const Text('置顶'),
            ),
            TextButton(
              style: _taskTextButtonStyle(learningTaskDeleteColor),
              onPressed: enabled ? () => _editTasks(selected) : null,
              child: const Text('删除'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildExpandableTask(LearningTask task, {BookLibraryItem? item}) {
    final expanded = _expandedTasks.contains(task.id);
    void toggle() => setState(() {
      if (!_expandedTasks.add(task.id)) _expandedTasks.remove(task.id);
    });
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildLearningTaskRow(
          task,
          item: item,
          expanded: expanded,
          onToggle: toggle,
        ),
        if (expanded && !_selectingTasks)
          Padding(
            padding: const EdgeInsets.only(left: 30),
            child: Column(children: _buildTaskConversations(task)),
          ),
      ],
    );
  }

  Widget _buildLearningTaskRow(
    LearningTask task, {
    BookLibraryItem? item,
    required bool expanded,
    required VoidCallback onToggle,
  }) {
    final selected = _selectedTaskIds.contains(task.id);
    void toggleSelection() {
      if (_taskActionPending) return;
      setState(() {
        if (!_selectedTaskIds.add(task.id)) _selectedTaskIds.remove(task.id);
      });
    }

    final title = item == null ? task.title : _bookTitle(item.book);
    return _SidebarTaskRow(
      phone: _phone,
      key: ValueKey(task.id),
      title: title,
      cover: item == null
          ? ReadingTaskCover.topic(task)
          : ReadingTaskCover.book(item),
      pinned: task.isPinned,
      expanded: expanded,
      showCaret: !_selectingTasks,
      caretWidth: _taskControlSize,
      onOpen: _selectingTasks
          ? toggleSelection
          : item == null
          ? onToggle
          : () => widget.onOpenBook(item),
      onToggle: _selectingTasks ? null : onToggle,
      selected: _selectingTasks ? selected : null,
      action: _selectingTasks
          ? SizedBox.square(
              dimension: _taskControlSize,
              child: Checkbox(
                value: selected,
                activeColor: _ink,
                semanticLabel: '选择$title',
                onChanged: _taskActionPending ? null : (_) => toggleSelection(),
              ),
            )
          : Builder(
              builder: (anchor) => _taskIconButton(
                tooltip: '$title的操作',
                icon: PhosphorIconsBold.dotsThree,
                color: _ink,
                isMenu: true,
                onPressed: _taskActionPending
                    ? null
                    : () => _showLearningTaskMenu(anchor, task, item),
              ),
            ),
    );
  }

  Future<void> _showLearningTaskMenu(
    BuildContext anchor,
    LearningTask task,
    BookLibraryItem? book,
  ) async {
    final store = _taskStore;
    if (store == null) return;
    final bookId = book?.book.id;
    String? materialAction;
    try {
      if (!await store.ownsTask(task.id) || !anchor.mounted) return;
      if (bookId == null && widget.onOpenTaskKnowledge != null) {
        materialAction = task.knowledgeBaseId == null ? '关联知识库' : '切换知识库';
      } else if (bookId != null &&
          OfficialToolScope.canUse(anchor, readingPluginId) &&
          !await _library.hasBookBody(bookId)) {
        materialAction = '导入书籍';
      }
      await store.checkAccount();
    } catch (_) {
      _showActionError('暂时无法读取任务，请重试');
      return;
    }
    if (!mounted || !anchor.mounted || ModalRoute.isCurrentOf(anchor) != true) {
      return;
    }
    const width = 144.0;
    const itemHeight = 48.0;
    const menuPadding = EdgeInsets.symmetric(vertical: 4);
    final items = [
      if (materialAction != null)
        PopupMenuItem(
          value: _LearningTaskAction.manageMaterial,
          height: itemHeight,
          child: Text(materialAction, style: const TextStyle(color: _ink)),
        ),
      PopupMenuItem(
        value: _LearningTaskAction.pin,
        height: itemHeight,
        child: Text(
          task.isPinned ? '取消置顶' : '置顶',
          style: const TextStyle(color: _ink),
        ),
      ),
      const PopupMenuItem(
        value: _LearningTaskAction.delete,
        height: itemHeight,
        child: Text('删除', style: TextStyle(color: learningTaskDeleteColor)),
      ),
    ];
    RelativeRect position() => _menuPosition(
      anchor,
      menuWidth: width,
      menuHeight: items.length * itemHeight + menuPadding.vertical,
    );
    var lastPosition = position();
    final action = await showMenu<_LearningTaskAction>(
      context: anchor,
      requestFocus: false,
      positionBuilder: (_, _) =>
          anchor.mounted ? (lastPosition = position()) : lastPosition,
      constraints: const BoxConstraints.tightFor(width: width),
      color: Colors.white,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: _line),
      ),
      menuPadding: menuPadding,
      items: items,
    );
    if (!mounted || action == null || _taskStore != store) return;
    switch (action) {
      case _LearningTaskAction.manageMaterial:
        try {
          if (!await store.ownsTask(task.id) || !mounted) return;
          if (bookId == null) {
            widget.onOpenTaskKnowledge?.call(task);
          } else {
            await showExistingBookSourceImport(
              context,
              library: _library,
              bookId: bookId,
              bookTitle: book!.book.title,
            );
          }
        } catch (_) {
          _showActionError('暂时无法打开任务资料，请重试');
        }
      case _LearningTaskAction.pin:
        await _editTasks([task], pin: !task.isPinned);
      case _LearningTaskAction.delete:
        await _editTasks([task]);
    }
  }

  Future<void> _editTasks(List<LearningTask> tasks, {bool? pin}) async {
    final store = _taskStore;
    if (store == null || _taskActionPending) return;
    setState(() => _taskActionPending = true);
    try {
      await store.checkAccount();
      if (!mounted) return;
      final ids = tasks.map((task) => task.id).toSet();
      if (pin != null) {
        await store.setTasksPinned(ids, pin);
      } else {
        if (!await confirmTaskRemoval(context, store, tasks)) return;
        if (mounted) widget.onTasksRemoved?.call(ids);
      }
      if (!mounted) return;
      await _load(showLoading: false);
      if (!mounted) return;
      setState(() {
        _selectingTasks = false;
        _selectedTaskIds.clear();
      });
    } catch (_) {
      _showActionError('任务操作失败，请重试');
    } finally {
      if (mounted) setState(() => _taskActionPending = false);
    }
  }

  List<Widget> _buildTaskConversations(LearningTask task) {
    final records = _learningSearchRecords
        .where(
          (record) =>
              record.learningTaskId == task.id &&
              (task.bookId == null || record.bookId == task.bookId),
        )
        .toList();
    if (records.isEmpty) return [const _ChildTextRow(text: '暂无对话记录')];
    final selecting = _isSelectingConversationGroup(null, taskId: task.id);
    return [
      if (selecting) _buildSelectionHeader(),
      for (final record in records)
        _buildConversationRow(
          record,
          bookId: null,
          groupTitle: task.title,
          compact: true,
        ),
      if (selecting) _buildConversationSelectionActions(records),
    ];
  }

  // Keep rows in the outer viewport. A Column containing an entire history
  // mounts all its labels, status listeners and covers during the slide.
  Widget _buildHistoryList(double availableHeight, double clearance) {
    final padding = EdgeInsets.fromLTRB(11, 0, 11, clearance + 12);
    final actions = _buildQuickActions();
    if (_loading || _error != null) {
      return ListView(
        primary: false,
        padding: padding,
        children: [
          actions,
          _loading ? _buildLoadingSkeleton() : _buildErrorState(),
        ],
      );
    }
    final bookId = _learningMode ? null : widget.currentBookId;
    final bookName = (_bookNamesById[bookId] ?? widget.currentBookTitle)
        .trim()
        .replaceFirst(RegExp(r'^《'), '')
        .replaceFirst(RegExp(r'》$'), '');
    final title = bookId == null
        ? '独立会话'
        : bookName.isEmpty
        ? '当前书籍'
        : '《$bookName》';
    final records = bookId == null
        ? _independentConversations
        : _bookConversations[bookId] ?? const <AiConversationRecord>[];
    final selecting = _isSelectingConversationGroup(bookId);
    final reserveMarker =
        !_selectionMode &&
        records.any((record) => record.id == widget.activeConversationId);
    final leading = <Widget>[
      actions,
      if (_learningMode)
        _buildLearningTasks(availableHeight)
      else ...[
        _buildSection(
          title: '伴读历史',
          headerHeight: _phone ? 30 : 44,
          bottomPadding: 0,
          children: const [],
        ),
        if (_books.isEmpty)
          _EmptyRow(text: '暂无伴读记录', icon: PhosphorIconsRegular.bookOpen),
        for (final item in _books)
          Builder(builder: (_) => _buildBookGroup(item)),
        const SizedBox(height: 5),
      ],
      _buildSection(
        title: title,
        headerHeight: _phone ? 30 : 44,
        topGap: _learningMode || _phone ? 0 : 13,
        bottomPadding: 0,
        children: const [],
      ),
      if (selecting) _buildSelectionHeader(),
      if (records.isEmpty) const _ChildTextRow(text: '暂无对话记录'),
    ];
    return ListView.builder(
      primary: false,
      padding: padding.add(const EdgeInsets.only(bottom: 5)),
      itemCount: leading.length + records.length + (selecting ? 1 : 0),
      itemBuilder: (_, index) {
        if (index < leading.length) return leading[index];
        final row = index - leading.length;
        if (row == records.length) {
          return _buildConversationSelectionActions(records);
        }
        return _datedRow(
          records,
          row,
          bookId,
          title,
          reserveMarker: reserveMarker,
        );
      },
    );
  }

  bool _isSelectingConversationGroup(int? bookId, {int? taskId}) =>
      _selectionMode &&
      _selectionBookId == bookId &&
      _selectionTaskId == (_learningMode ? taskId : null);

  Widget _buildConversationSelectionActions(
    List<AiConversationRecord> records,
  ) {
    final selected = records
        .where((record) => _selectedConversationIds.contains(record.id))
        .toList(growable: false);
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 6, 8, 8),
      child: SizedBox(
        height: 50,
        child: DecoratedBox(
          decoration: const BoxDecoration(
            border: Border(top: BorderSide(color: _line)),
          ),
          child: TextButton.icon(
            onPressed: selected.isEmpty
                ? null
                : () => _deleteConversations(selected),
            icon: Icon(PhosphorIconsRegular.trash, size: 19),
            label: const Text('删除'),
            style: TextButton.styleFrom(
              foregroundColor: const Color(0xFFB94A45),
              disabledForegroundColor: const Color(0xFFB7BBC1),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSection({
    required String title,
    required List<Widget> children,
    Widget? trailing,
    double topGap = 0,
    double headerHeight = 44,
    double bottomPadding = 5,
  }) {
    return Padding(
      padding: EdgeInsets.only(
        top: (_phone ? 4 : 9) + topGap,
        bottom: bottomPadding,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: headerHeight,
            child: Row(
              children: [
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(left: 9),
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: _mutedInk,
                        fontFamily: 'NotoSansCJKSC',
                        fontSize: _phone ? 14 : 16,
                        letterSpacing: .5,
                      ),
                    ),
                  ),
                ),
                ?trailing,
              ],
            ),
          ),
          ...children,
        ],
      ),
    );
  }

  Widget _buildBookGroup(BookLibraryItem item) {
    final bookId = item.book.id;
    final expanded = bookId != null && _expandedBookId == bookId;
    return Padding(
      padding: EdgeInsets.only(bottom: _phone ? 0 : 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _SidebarTaskRow(
            phone: _phone,
            caretWidth: _phone ? _taskControlSize : 36,
            title: _bookTitle(item.book),
            cover: ReadingTaskCover.book(item),
            expanded: expanded,
            onOpen: () => widget.onOpenBook(item),
            onToggle: () => _toggleBook(item),
          ),
          if (expanded)
            Padding(
              padding: const EdgeInsets.only(left: 30),
              child: Column(
                children: [
                  _BranchRow(
                    label: '对话记录',
                    icon: PhosphorIconsRegular.chatCircle,
                    expanded: _conversationsExpanded,
                    onTap: () => setState(() {
                      _conversationsExpanded = !_conversationsExpanded;
                    }),
                  ),
                  if (_conversationsExpanded &&
                      _isSelectingConversationGroup(bookId))
                    _buildSelectionHeader(),
                  if (_conversationsExpanded) _buildConversationChildren(item),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildConversationChildren(BookLibraryItem item) {
    final conversations = _bookConversations[item.book.id] ?? const [];
    final reserveMarker =
        !_selectionMode &&
        conversations.any((record) => record.id == widget.activeConversationId);
    return _ChildList(
      children: [
        if (conversations.isEmpty)
          const _ChildTextRow(text: '暂无对话记录')
        else
          for (var i = 0; i < conversations.length; i++)
            _datedRow(
              conversations,
              i,
              item.book.id,
              item.book.title,
              compact: true,
              reserveMarker: reserveMarker,
            ),
        if (_isSelectingConversationGroup(item.book.id))
          _buildConversationSelectionActions(_selectionRecords),
      ],
    );
  }

  Widget _datedRow(
    List<AiConversationRecord> source,
    int index,
    int? bookId,
    String groupTitle, {
    required bool reserveMarker,
    bool compact = false,
  }) {
    final record = source[index];
    final date = _conversationDateLabel(_historyDate(record));
    final row = _buildConversationRow(
      record,
      bookId: bookId,
      groupTitle: groupTitle,
      reserveMarker: reserveMarker,
      compact: compact,
    );
    if (index > 0 &&
        date == _conversationDateLabel(_historyDate(source[index - 1]))) {
      return row;
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(9, _phone ? 2 : 5, 8, 1),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 22),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                date,
                style: const TextStyle(
                  color: _mutedInk,
                  fontFamily: 'NotoSansCJKSC',
                  fontSize: 12,
                ),
              ),
            ),
          ),
        ),
        row,
      ],
    );
  }

  String _conversationDateLabel(DateTime dateTime) {
    if (dateTime.millisecondsSinceEpoch == 0) return '日期未知';
    final date = dateTime.toLocal();
    return '${date.year}年${date.month}月${date.day}日';
  }

  Widget _buildConversationRow(
    AiConversationRecord record, {
    required int? bookId,
    required String groupTitle,
    bool compact = false,
    bool reserveMarker = false,
  }) {
    final selecting = _isSelectingConversationGroup(
      bookId,
      taskId: _activeTaskId(record),
    );
    final selected = _selectedConversationIds.contains(record.id);
    final active = !_selectionMode && record.id == widget.activeConversationId;
    final excerpt = _singleLineExcerpt(record);
    final fontSize = selecting || compact
        ? 14.0
        : _phone
        ? 15.0
        : 16.0;
    return Builder(
      builder: (anchorContext) => Semantics(
        button: true,
        selected: selecting
            ? selected
            : active
            ? true
            : null,
        hint: selecting ? '点击切换选择状态' : '长按打开会话管理菜单',
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: selecting
              ? () => _toggleSelection(record)
              : _selectionMode
              ? null
              : () => widget.onOpenConversation(record),
          onLongPress: _selectionMode
              ? null
              : () => _showConversationMenu(
                  anchorContext,
                  record,
                  bookId: bookId,
                  groupTitle: groupTitle,
                ),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: _dense && !selecting ? 40 : 48,
            ),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: selecting && selected ? _selected : Colors.transparent,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: compact ? 0 : 10,
                  vertical: 6,
                ),
                child: Row(
                  children: [
                    if (selecting)
                      SizedBox(
                        width: 38,
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: _SidebarCheck(selected: selected),
                        ),
                      )
                    else if (active || reserveMarker)
                      Padding(
                        padding: EdgeInsets.only(
                          right: 12,
                          bottom: excerpt == null
                              ? 0
                              : 2 +
                                    MediaQuery.textScalerOf(context).scale(13) *
                                        1.35,
                        ),
                        child: active
                            ? const DecoratedBox(
                                key: ValueKey('sidebar-active-dot'),
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: _ink,
                                ),
                                child: SizedBox.square(dimension: 6),
                              )
                            : const SizedBox.square(dimension: 6),
                      ),
                    Expanded(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  record.displayTitle,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: _ink,
                                    fontFamily: 'NotoSansCJKSC',
                                    fontSize: fontSize,
                                    height: 1.35,
                                    fontWeight: active
                                        ? FontWeight.w600
                                        : FontWeight.w400,
                                  ),
                                ),
                              ),
                              _buildConversationStatus(record),
                            ],
                          ),
                          if (excerpt != null) ...[
                            const SizedBox(height: 2),
                            Text(
                              excerpt,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: _mutedInk,
                                fontFamily: 'NotoSansCJKSC',
                                fontSize: 13,
                                height: 1.35,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildConversationStatus(AiConversationRecord record) {
    final statusFor = widget.statusForConversation;
    if (statusFor == null) return const SizedBox.shrink();

    Widget buildLabel() {
      final status = statusFor(record);
      if (status == null) return const SizedBox.shrink();
      final (label, color) = switch (status) {
        SidebarConversationStatus.running => ('进行中', const Color(0xFF245FA6)),
        SidebarConversationStatus.pausing => ('正在暂停', const Color(0xFF8B6433)),
        SidebarConversationStatus.waitingForAnswer => (
          '待回答',
          const Color(0xFF755700),
        ),
        SidebarConversationStatus.waitingForConfirmation => (
          '待确认',
          const Color(0xFF60656C),
        ),
        SidebarConversationStatus.paused => ('已暂停', const Color(0xFFB03A36)),
        SidebarConversationStatus.completed => ('已完成', const Color(0xFF247344)),
      };
      final text = Text(
        label,
        maxLines: 1,
        style: TextStyle(
          color: color,
          fontFamily: 'NotoSansCJKSC',
          fontSize: 12,
          fontWeight: FontWeight.w500,
          height: 1.4,
        ),
      );
      return Padding(
        padding: const EdgeInsets.only(left: 8),
        child: status == SidebarConversationStatus.waitingForAnswer
            ? DecoratedBox(
                decoration: const ShapeDecoration(
                  color: Color(0x66FFE28A),
                  shape: StadiumBorder(),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 2,
                  ),
                  child: text,
                ),
              )
            : text,
      );
    }

    final changes = widget.statusChanges;
    if (changes == null) return buildLabel();
    return ListenableBuilder(
      listenable: changes,
      builder: (_, _) => buildLabel(),
    );
  }

  Widget _buildLoadingSkeleton() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(9, 18, 9, 0),
      child: Column(
        children: [
          for (var index = 0; index < 4; index++)
            Padding(
              padding: const EdgeInsets.only(bottom: 14),
              child: Row(
                children: [
                  Container(
                    width: 36,
                    height: 46,
                    decoration: BoxDecoration(
                      color: const Color(0xFFF0F1F2),
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Container(
                      height: 15,
                      decoration: BoxDecoration(
                        color: const Color(0xFFF0F1F2),
                        borderRadius: BorderRadius.circular(7),
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildErrorState() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 28, 20, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            _error!,
            style: const TextStyle(color: _mutedInk, fontSize: 14, height: 1.5),
          ),
          const SizedBox(height: 10),
          TextButton.icon(
            onPressed: _load,
            icon: Icon(PhosphorIconsRegular.arrowClockwise, size: 17),
            label: const Text('重试'),
          ),
        ],
      ),
    );
  }

  Widget _buildInfoView(String title) {
    final description = switch (title) {
      '社区' => '社区入口已保留。社区动态、发帖、评论和互动功能将在后续版本开放。',
      _ => '$title 功能正在筹备中。',
    };
    return ListView(
      padding: EdgeInsets.zero,
      children: [
        SizedBox(
          height: 62,
          child: Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () => setState(() => _infoTitle = null),
              icon: Icon(PhosphorIconsRegular.arrowLeft, size: 19),
              label: const Text('返回'),
              style: TextButton.styleFrom(
                foregroundColor: _ink,
                padding: const EdgeInsets.symmetric(horizontal: 14),
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 30, 20, 0),
          child: Text(
            title,
            style: const TextStyle(
              color: _ink,
              fontFamily: 'NotoSansCJKSC',
              fontSize: 23,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
          child: Text(
            description,
            style: const TextStyle(color: _mutedInk, fontSize: 15, height: 1.7),
          ),
        ),
      ],
    );
  }

  Widget _buildAccountBar() {
    final profile = widget.accountProfile;
    final unreadCount = widget.unreadProductMessageCount;
    return SizedBox(
      key: const ValueKey('reading-space-account-bar'),
      height: _accountBarHeight,
      child: DecoratedBox(
        decoration: const ShapeDecoration(
          color: Colors.white,
          shape: StadiumBorder(side: BorderSide(color: Color(0xFFE1E0DE))),
          shadows: [
            BoxShadow(
              color: Color(0x16000000),
              blurRadius: 14,
              offset: Offset(0, 3),
            ),
          ],
        ),
        child: Material(
          type: MaterialType.transparency,
          child: Padding(
            padding: const EdgeInsets.only(left: 12, right: 2),
            child: Row(
              children: [
                Expanded(
                  child: profile == null
                      ? _buildProfileButton()
                      : ValueListenableBuilder<PiProfile>(
                          valueListenable: profile,
                          builder: (_, value, _) => _buildProfileButton(value),
                        ),
                ),
                if (unreadCount == null)
                  _buildProductMessagesButton(0)
                else
                  ValueListenableBuilder<int>(
                    valueListenable: unreadCount,
                    builder: (_, count, _) =>
                        _buildProductMessagesButton(count),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildProfileButton([PiProfile profile = const PiProfile()]) {
    return Semantics(
      button: true,
      label: '账号与设置',
      child: InkWell(
        borderRadius: BorderRadius.circular(9),
        splashFactory: NoSplash.splashFactory,
        highlightColor: Colors.transparent,
        overlayColor: _accountPressOverlay,
        onTap: widget.onOpenAccount,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: LayoutBuilder(
            builder: (_, constraints) => Row(
              children: [
                if (constraints.maxWidth >= 64) ...[
                  PiProfileAvatar(profile: profile, size: _phone ? 36 : 43),
                  const SizedBox(width: 10),
                ],
                Expanded(
                  child: Text(
                    profile.displayName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: _ink,
                      fontFamily: 'NotoSansCJKSC',
                      fontSize: _phone ? 16 : 18,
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

  Widget _buildProductMessagesButton(int unreadCount) => IconButton(
    tooltip: unreadCount > 0 ? '产品消息，$unreadCount 条未读' : '产品消息',
    style: _accountActionStyle,
    onPressed: widget.onOpenProductMessages,
    icon: Badge(
      isLabelVisible: unreadCount > 0,
      alignment: Alignment.topRight,
      offset: const Offset(-5, -6),
      padding: const EdgeInsets.symmetric(horizontal: 4),
      backgroundColor: AppColors.productMessageUnread,
      textColor: Colors.white,
      textStyle: const TextStyle(fontSize: 10, fontWeight: FontWeight.w600),
      label: ExcludeSemantics(
        child: MediaQuery.withClampedTextScaling(
          maxScaleFactor: 1.25,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 24, maxHeight: 16),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text('$unreadCount', maxLines: 1),
            ),
          ),
        ),
      ),
      child: Icon(
        PhosphorIconsRegular.bell,
        color: _ink,
        size: _phone ? 20 : null,
      ),
    ),
  );
}

class _ReadingSpaceSearchHit {
  const _ReadingSpaceSearchHit({
    required this.record,
    required this.snippet,
    required this.messageId,
  });

  final AiConversationRecord record;
  final String snippet;
  final String? messageId;
}

class _ReadingSpaceSearchGroup {
  const _ReadingSpaceSearchGroup({
    required this.key,
    required this.label,
    required this.isIndependent,
    required this.hits,
  });

  final String key;
  final String label;
  final bool isIndependent;
  final List<_ReadingSpaceSearchHit> hits;

  DateTime get latestActivity => _historyDate(hits.first.record);
}

class _ReadingSpaceSearchPage extends StatefulWidget {
  const _ReadingSpaceSearchPage({
    required this.records,
    required this.bookNameForRecord,
    required this.onOpenConversation,
  });

  final List<AiConversationRecord> records;
  final String Function(AiConversationRecord) bookNameForRecord;
  final void Function(AiConversationRecord record, String? messageId)
  onOpenConversation;

  @override
  State<_ReadingSpaceSearchPage> createState() =>
      _ReadingSpaceSearchPageState();
}

class _ReadingSpaceSearchPageState extends State<_ReadingSpaceSearchPage>
    with WidgetsBindingObserver, LoginInputFocus<_ReadingSpaceSearchPage> {
  static const _ink = Color(0xFF252932);
  static const _mutedInk = Color(0xFF737A84);
  static const _line = Color(0xFFE9EBEE);
  static const _highlight = Color(0xFFE7EAED);

  late final TextEditingController _queryController;
  late final FocusNode _queryFocusNode;
  String _query = '';
  String? _selectedGroupKey;

  @override
  Iterable<(FocusNode, TextEditingController)> get loginFields => [
    (_queryFocusNode, _queryController),
  ];

  @override
  void initState() {
    super.initState();
    _queryController = TextEditingController();
    _queryFocusNode = FocusNode();
  }

  @override
  void dispose() {
    _queryController.dispose();
    _queryFocusNode.dispose();
    super.dispose();
  }

  List<_ReadingSpaceSearchGroup> _groupsForQuery(String query) {
    final normalized = query.trim().toLowerCase();
    if (normalized.isEmpty) return const [];

    final grouped = <String, List<_ReadingSpaceSearchHit>>{};
    final labels = <String, String>{};
    final independentKeys = <String>{};
    for (final record in widget.records) {
      final bookName = widget.bookNameForRecord(record).trim();
      final matchesBookName =
          bookName.isNotEmpty && bookName.toLowerCase().contains(normalized);
      if (!record.matches(query) &&
          !matchesBookName &&
          !(_singleLineExcerpt(record)?.toLowerCase().contains(normalized) ??
              false)) {
        continue;
      }

      AiConversationMessage? message;
      for (final candidate in record.messages) {
        if (!candidate.isDeletedMarker &&
            candidate.text.toLowerCase().contains(normalized)) {
          message = candidate;
          break;
        }
      }
      final snippet = message == null
          ? ''
          : _snippetFor(message.text, normalized);
      final groupKey = bookName.isEmpty ? '__independent__' : bookName;
      labels[groupKey] = bookName.isEmpty ? '独立会话' : bookName;
      if (bookName.isEmpty) independentKeys.add(groupKey);
      (grouped[groupKey] ??= <_ReadingSpaceSearchHit>[]).add(
        _ReadingSpaceSearchHit(
          record: record,
          snippet: snippet,
          messageId: message?.id,
        ),
      );
    }

    final groups = grouped.entries.map((entry) {
      final hits = [...entry.value]
        ..sort((a, b) => _compareHistory(a.record, b.record));
      return _ReadingSpaceSearchGroup(
        key: entry.key,
        label: labels[entry.key] ?? entry.key,
        isIndependent: independentKeys.contains(entry.key),
        hits: hits,
      );
    }).toList();
    groups.sort((a, b) {
      if (a.isIndependent != b.isIndependent) {
        return a.isIndependent ? 1 : -1;
      }
      final updated = b.latestActivity.compareTo(a.latestActivity);
      return updated != 0 ? updated : a.label.compareTo(b.label);
    });
    return groups;
  }

  static String _snippetFor(String text, String normalized) {
    final lower = text.toLowerCase();
    final index = lower.indexOf(normalized);
    if (index < 0) return '';
    final start = index > 20 ? index - 20 : 0;
    final end = (index + normalized.length + 36).clamp(0, text.length).toInt();
    return '${start > 0 ? '…' : ''}${text.substring(start, end)}'
        '${end < text.length ? '…' : ''}';
  }

  void _setQuery(String value) {
    setState(() {
      _query = value;
      if (_query.trim().isEmpty) _selectedGroupKey = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final groups = _groupsForQuery(_query);
    final selectedGroup = groups
        .where((group) => group.key == _selectedGroupKey)
        .firstOrNull;
    final activeGroup = selectedGroup ?? (groups.isEmpty ? null : groups.first);
    final showNoResults = _query.trim().isNotEmpty && groups.isEmpty;

    return Material(
      color: Colors.white,
      child: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Container(
                      height: 48,
                      decoration: BoxDecoration(
                        color: const Color(0xFFF3F4F5),
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Row(
                        children: [
                          const SizedBox(width: 14),
                          SvgPicture.asset(
                            'assets/images/reading_sidebar_search.svg',
                            width: 28,
                            height: 28,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: TextField(
                              controller: _queryController,
                              focusNode: _queryFocusNode,
                              autofocus: false,
                              onChanged: _setQuery,
                              onTapOutside: (_) => _queryFocusNode.unfocus(),
                              textInputAction: TextInputAction.search,
                              style: const TextStyle(
                                color: _ink,
                                fontSize: 20,
                                height: 1.1,
                              ),
                              decoration: const InputDecoration(
                                hintText: '搜索会话',
                                hintStyle: TextStyle(
                                  color: Color(0xFF646A73),
                                  fontSize: 18,
                                ),
                                border: InputBorder.none,
                                isCollapsed: true,
                              ),
                            ),
                          ),
                          if (_query.isNotEmpty)
                            IconButton(
                              tooltip: '清除搜索词',
                              onPressed: () {
                                _queryController.clear();
                                _setQuery('');
                                _queryFocusNode.unfocus();
                              },
                              icon: const DecoratedBox(
                                decoration: BoxDecoration(
                                  color: Color(0xFFB7BCC2),
                                  shape: BoxShape.circle,
                                ),
                                child: SizedBox(
                                  width: 25,
                                  height: 25,
                                  child: Icon(
                                    PhosphorIconsRegular.x,
                                    color: Colors.white,
                                    size: 17,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    style: TextButton.styleFrom(
                      foregroundColor: _ink,
                      minimumSize: const Size(54, 48),
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                    ),
                    child: const Text('取消', style: TextStyle(fontSize: 18)),
                  ),
                ],
              ),
            ),
            if (_query.trim().isNotEmpty && groups.isNotEmpty)
              SizedBox(
                height: 48,
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Row(
                    children: [
                      for (final group in groups) ...[
                        _buildGroupTab(group, activeGroup?.key == group.key),
                        const SizedBox(width: 8),
                      ],
                    ],
                  ),
                ),
              ),
            const Divider(height: 1, color: _line),
            Expanded(
              child: _query.trim().isEmpty
                  ? const SizedBox.expand()
                  : showNoResults
                  ? _buildNoResults()
                  : ListView.separated(
                      padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
                      itemCount: activeGroup?.hits.length ?? 0,
                      separatorBuilder: (_, _) =>
                          const Divider(height: 1, color: _line),
                      itemBuilder: (context, index) =>
                          _buildHitRow(activeGroup!.hits[index]),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildGroupTab(_ReadingSpaceSearchGroup group, bool selected) {
    final label = group.isIndependent ? group.label : '《${group.label}》';
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => setState(() => _selectedGroupKey = group.key),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: selected ? _ink : const Color(0xFFF3F4F5),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
            child: Text(
              label,
              style: TextStyle(
                color: selected ? Colors.white : _ink,
                fontSize: 15,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHitRow(_ReadingSpaceSearchHit hit) {
    final title = hit.record.displayTitle;
    final excerpt = _singleLineExcerpt(hit.record);
    final updatedAt = _historyDate(hit.record).toLocal();
    final date = updatedAt.millisecondsSinceEpoch == 0
        ? '日期未知'
        : '${updatedAt.month}/${updatedAt.day}';
    return Semantics(
      button: true,
      label: title,
      child: InkWell(
        onTap: () => widget.onOpenConversation(hit.record, hit.messageId),
        borderRadius: BorderRadius.circular(10),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _highlightedText(
                title,
                _query,
                style: const TextStyle(
                  color: _ink,
                  fontSize: 17,
                  fontWeight: FontWeight.w600,
                  height: 1.35,
                ),
              ),
              if (excerpt != null) ...[
                const SizedBox(height: 4),
                _highlightedText(
                  excerpt,
                  _query,
                  maxLines: 1,
                  style: const TextStyle(
                    color: _mutedInk,
                    fontSize: 13,
                    height: 1.35,
                  ),
                ),
              ],
              if (hit.snippet.isNotEmpty) ...[
                const SizedBox(height: 4),
                _highlightedText(
                  hit.snippet,
                  _query,
                  style: const TextStyle(
                    color: _mutedInk,
                    fontSize: 15,
                    height: 1.45,
                  ),
                  maxLines: 2,
                ),
              ],
              const SizedBox(height: 6),
              Text(
                date,
                style: const TextStyle(color: Color(0xFF9EA4AB), fontSize: 13),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildNoResults() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.only(bottom: 80),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SvgPicture.asset(
              'assets/icons/capabilities/help_outline.svg',
              width: 72,
              height: 72,
              colorFilter: const ColorFilter.mode(
                Color(0xFFA6ABB2),
                BlendMode.srcIn,
              ),
            ),
            const SizedBox(height: 20),
            const Text(
              '无搜索结果',
              style: TextStyle(color: _mutedInk, fontSize: 20, height: 1.3),
            ),
          ],
        ),
      ),
    );
  }

  static Widget _highlightedText(
    String text,
    String query, {
    required TextStyle style,
    int? maxLines,
  }) {
    final normalized = query.trim().toLowerCase();
    if (normalized.isEmpty) return Text(text, style: style, maxLines: maxLines);
    final lower = text.toLowerCase();
    final spans = <TextSpan>[];
    var cursor = 0;
    while (cursor < text.length) {
      final index = lower.indexOf(normalized, cursor);
      if (index < 0) {
        spans.add(TextSpan(text: text.substring(cursor)));
        break;
      }
      if (index > cursor) {
        spans.add(TextSpan(text: text.substring(cursor, index)));
      }
      final end = (index + normalized.length).clamp(0, text.length).toInt();
      spans.add(
        TextSpan(
          text: text.substring(index, end),
          style: style.copyWith(backgroundColor: _highlight),
        ),
      );
      cursor = end;
    }
    return Text.rich(
      TextSpan(style: style, children: spans),
      maxLines: maxLines,
      overflow: maxLines == null ? TextOverflow.clip : TextOverflow.ellipsis,
    );
  }
}

class _MenuLabel extends StatelessWidget {
  const _MenuLabel({
    required this.icon,
    required this.label,
    this.color = const Color(0xFF252932),
    this.showDivider = false,
  });

  final IconData icon;
  final String label;
  final Color color;
  final bool showDivider;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 164,
      height: 48,
      decoration: BoxDecoration(
        border: showDivider
            ? const Border(bottom: BorderSide(color: Color(0xFFE9EBEE)))
            : null,
      ),
      padding: EdgeInsets.only(bottom: showDivider ? 1 : 0),
      child: Row(
        children: [
          Icon(icon, size: 18, color: color),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              label,
              style: TextStyle(
                color: color,
                fontFamily: 'NotoSansCJKSC',
                fontSize: 14,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _QuickAction extends StatelessWidget {
  final bool phone;
  const _QuickAction({
    required this.phone,
    required this.label,
    required this.icon,
    required this.onTap,
    this.trailing,
  });

  final String label;
  final Widget icon;
  final VoidCallback onTap;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: label,
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: SizedBox(
          height: phone ? (_useDenseRows(context) ? 40 : 48) : 50,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 9),
            child: Row(
              children: [
                SizedBox.square(dimension: phone ? 20 : 24, child: icon),
                SizedBox(width: phone ? 12 : 17),
                Expanded(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: ReadingSpaceSidebarState._ink,
                      fontFamily: 'NotoSansCJKSC',
                      fontSize: phone ? 16 : 18,
                      height: 1.3,
                    ),
                  ),
                ),
                ?trailing,
              ],
            ),
          ),
        ),
      ),
    );
  }
}

String _bookTitle(BookRecord book) =>
    book.title.trim().isEmpty ? '未命名书籍' : book.title;

class _SidebarTaskRow extends StatelessWidget {
  final bool phone;
  const _SidebarTaskRow({
    this.phone = false,
    super.key,
    required this.title,
    required this.cover,
    required this.onOpen,
    this.onToggle,
    this.expanded = false,
    this.action,
    this.showCaret = true,
    this.caretWidth = 36,
    this.pinned = false,
    this.selected,
  });

  final String title;
  final Widget cover;
  final bool expanded;
  final VoidCallback onOpen;
  final VoidCallback? onToggle;
  final Widget? action;
  final bool showCaret;
  final double caretWidth;
  final bool pinned;
  final bool? selected;

  @override
  Widget build(BuildContext context) {
    final toggle = onToggle;
    final caret = SizedBox(
      width: caretWidth,
      height: 48,
      child: Icon(
        expanded
            ? PhosphorIconsRegular.caretDown
            : PhosphorIconsRegular.caretRight,
        size: 17,
        color: const Color(0xFF737A84),
      ),
    );
    return Ink(
      decoration: selected == true
          ? BoxDecoration(
              color: ReadingSpaceSidebarState._selected,
              borderRadius: BorderRadius.circular(10),
            )
          : null,
      height: phone
          ? (_useDenseRows(context) && selected == null ? 44 : 48)
          : 54,
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              button: true,
              label: title,
              selected: selected,
              hint: pinned ? '已置顶' : null,
              child: InkWell(
                borderRadius: BorderRadius.circular(10),
                onTap: onOpen,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 3,
                  ),
                  child: Row(
                    children: [
                      if (phone)
                        SizedBox(
                          width: 30,
                          height: 38,
                          child: FittedBox(child: cover),
                        )
                      else
                        cover,
                      SizedBox(width: phone ? 8 : 10),
                      Expanded(
                        child: Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: ReadingSpaceSidebarState._ink,
                            fontFamily: 'NotoSansCJKSC',
                            fontSize: phone ? 15 : 16,
                            height: 1.35,
                          ),
                        ),
                      ),
                      if (pinned) ...[
                        const SizedBox(width: 6),
                        Icon(
                          PhosphorIconsRegular.pushPin,
                          color: ReadingSpaceSidebarState._mutedInk,
                          size: 14,
                        ),
                      ],
                      if (showCaret && toggle == null) caret,
                    ],
                  ),
                ),
              ),
            ),
          ),
          ?action,
          if (showCaret && toggle != null)
            Semantics(
              button: true,
              expanded: expanded,
              label: expanded ? '折叠$title' : '展开$title',
              child: InkResponse(onTap: toggle, radius: 22, child: caret),
            ),
        ],
      ),
    );
  }
}

class _SidebarCheck extends StatelessWidget {
  const _SidebarCheck({required this.selected});

  final bool selected;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 20,
      height: 20,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: selected ? ReadingSpaceSidebarState._ink : Colors.white,
        borderRadius: BorderRadius.circular(4),
        border: Border.all(
          color: selected
              ? ReadingSpaceSidebarState._ink
              : const Color(0xFFB8BDC4),
          width: 1.3,
        ),
      ),
      child: selected
          ? Icon(PhosphorIconsBold.check, size: 14, color: Colors.white)
          : null,
    );
  }
}

class _BranchRow extends StatelessWidget {
  const _BranchRow({
    required this.label,
    required this.icon,
    required this.expanded,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final bool expanded;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      expanded: expanded,
      label: label,
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: onTap,
        child: SizedBox(
          height: 44,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Row(
              children: [
                Icon(icon, size: 18, color: const Color(0xFF69717B)),
                const SizedBox(width: 9),
                Expanded(
                  child: Text(
                    label,
                    style: const TextStyle(
                      color: Color(0xFF555B65),
                      fontFamily: 'NotoSansCJKSC',
                      fontSize: 15,
                    ),
                  ),
                ),
                Icon(
                  expanded
                      ? PhosphorIconsRegular.caretDown
                      : PhosphorIconsRegular.caretRight,
                  size: 16,
                  color: const Color(0xFF737A84),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ChildList extends StatelessWidget {
  const _ChildList({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(left: 23, bottom: 6),
      padding: const EdgeInsets.fromLTRB(16, 2, 0, 6),
      decoration: const BoxDecoration(
        border: Border(left: BorderSide(color: Color(0xFFE1E4E8))),
      ),
      child: Column(children: children),
    );
  }
}

class _ChildTextRow extends StatelessWidget {
  const _ChildTextRow({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 40,
      child: Padding(
        padding: const EdgeInsets.only(right: 10),
        child: Align(
          alignment: Alignment.centerLeft,
          child: Text(
            text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: Color(0xFF30343B),
              fontFamily: 'NotoSansCJKSC',
              fontSize: 13,
              height: 1.35,
            ),
          ),
        ),
      ),
    );
  }
}

class _EmptyRow extends StatelessWidget {
  const _EmptyRow({required this.text, required this.icon});

  final String text;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 42,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10),
        child: Row(
          children: [
            Icon(icon, size: 18, color: const Color(0xFF9AA0A8)),
            const SizedBox(width: 12),
            Text(
              text,
              style: const TextStyle(color: Color(0xFF7A8089), fontSize: 13),
            ),
          ],
        ),
      ),
    );
  }
}

class ReadingTaskCover extends StatelessWidget {
  const ReadingTaskCover.book(BookLibraryItem this.item, {super.key})
    : topic = null;
  const ReadingTaskCover.topic(LearningTask this.topic, {super.key})
    : item = null;

  final BookLibraryItem? item;
  final LearningTask? topic;

  static final _themes = [
    RegExp('复盘|计划|清单|周报'),
    RegExp('太空|火箭|航天|宇宙'),
    RegExp('写|读|笔记'),
    RegExp('植物|自然|树|观察'),
    RegExp('实验|物理|化学|生物|科学'),
    RegExp('地理|地球|旅行|世界|历史'),
    RegExp('考试|备考|复习|目标|练习'),
  ];

  @override
  Widget build(BuildContext context) {
    if (topic case final task?) {
      final match = _themes.indexWhere(
        (pattern) => pattern.hasMatch(task.title),
      );
      final index = match < 0 ? task.id % _themes.length : match;
      return SvgPicture.asset(
        'assets/icons/composer-task-$index.svg',
        width: 36,
        height: 36,
        excludeFromSemantics: true,
      );
    }
    final pixels = (36 * MediaQuery.devicePixelRatioOf(context)).ceil();
    return ExcludeSemantics(
      child: ClipRRect(
        borderRadius: BorderRadius.circular(3),
        child: SizedBox(
          width: 36,
          height: 46,
          child: _bookCover(item!, pixels),
        ),
      ),
    );
  }

  Widget _bookCover(BookLibraryItem item, int pixels) {
    final book = item.book;
    if (book.coverType == 'template') {
      return BookCover(book: book, borderRadius: 3, builtInSpineShading: false);
    }
    const missing = ColoredBox(
      color: Color(0xFFEAE9E5),
      child: Icon(
        PhosphorIconsRegular.bookOpen,
        size: 22,
        color: ReadingSpaceSidebarState._mutedInk,
      ),
    );
    Widget showWhenReady(
      BuildContext context,
      Widget image,
      int? frame,
      bool sync,
    ) => frame == null ? missing : image;

    Widget fromDocument() {
      final path = item.coverSourcePath;
      if (path == null) return missing;
      final ext = p.extension(path).toLowerCase();
      if (ext != '.pdf' && ext != '.epub') return missing;
      return Image(
        image: bookFileCoverImage(path, ext.substring(1)),
        fit: BoxFit.contain,
        frameBuilder: showWhenReady,
        errorBuilder: (_, _, _) => missing,
      );
    }

    Widget fromCatalogue() {
      final url = book.coverUrl.trim();
      if (url.isEmpty || book.coverType == 'uploaded') return fromDocument();
      return Image.network(
        url,
        fit: BoxFit.contain,
        frameBuilder: showWhenReady,
        cacheWidth: pixels,
        errorBuilder: (_, _, _) => fromDocument(),
      );
    }

    final local = book.coverPath.trim();
    if (local.isEmpty) return fromCatalogue();
    return Image.file(
      File(local),
      fit: BoxFit.contain,
      frameBuilder: showWhenReady,
      cacheWidth: pixels,
      errorBuilder: (_, _, _) => fromCatalogue(),
    );
  }
}
