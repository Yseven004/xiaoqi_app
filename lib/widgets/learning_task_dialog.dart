import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../features/capabilities/presentation/official_tool_scope.dart';

import '../config/book_flow_theme.dart';
import '../features/capabilities/data/capability_cloud_sync.dart';
import '../features/capabilities/presentation/market_ui.dart';
import '../models/book_library_item.dart';
import '../services/book_library_service.dart';
import '../services/learning_space_store.dart';
import 'app_toast.dart';
import 'book_add_flow.dart';
import 'book_cover.dart';
import 'book_editor_dialog.dart';
import 'book_pdf_import_sheet.dart';
import 'book_source_import.dart';

Future<LearningTask?> showLearningTaskDialog(
  BuildContext context,
  LearningSpaceStore store,
  BookLibraryService library,
) => showBookEditorDialog<LearningTask>(
  context: context,
  barrierColor: const Color(0x66000000),
  builder: (_) => _LearningTaskDialog(store: store, library: library),
);

enum _TaskPage { editor, existingBooks, addBook }

typedef _ExistingBooks = ({List<BookLibraryItem> available, bool hasBooks});

class _LearningTaskDialog extends StatefulWidget {
  const _LearningTaskDialog({required this.store, required this.library});

  final LearningSpaceStore store;
  final BookLibraryService library;

  @override
  State<_LearningTaskDialog> createState() => _LearningTaskDialogState();
}

class _LearningTaskDialogState extends State<_LearningTaskDialog>
    with WidgetsBindingObserver, BookEditorInputFocus {
  final _name = TextEditingController();
  final _nameFocus = FocusNode();
  final _description = TextEditingController();
  final _descriptionFocus = FocusNode();
  final _search = TextEditingController();
  final _searchFocus = FocusNode();
  final _routes = BookEditorRoutes();
  final _account = CapabilityCloudSync.instance.emailSessionRevision;
  late final int _revision;
  Future<_ExistingBooks>? _books;
  _TaskPage _page = _TaskPage.editor;
  bool _selectedReading = false;
  bool get _reading =>
      _selectedReading && OfficialToolScope.canUse(context, readingPluginId);
  bool _busy = false;
  bool _choosingReplacement = false;
  String? _error;
  String _query = '';
  ({int id, String title})? _book;
  ({BookAddAction action, PlatformFile file})? _draft;

  bool get _inScope => _account.value == _revision;
  String? get _selectedName => _draft?.file.name ?? _book?.title;

  @override
  Iterable<(FocusNode, TextEditingController)> get editorInputs => [
    (_nameFocus, _name),
    (_descriptionFocus, _description),
    (_searchFocus, _search),
  ];

  @override
  void initState() {
    super.initState();
    _revision = _account.value;
    _account.addListener(_closeOnAccountChange);
  }

  void _closeOnAccountChange() {
    if (!mounted || _account.value == _revision) return;
    final route = ModalRoute.of(context);
    final navigator = route?.navigator;
    scheduleMicrotask(() {
      _routes.close();
      if (route?.isActive == true && navigator?.mounted == true) {
        navigator!.removeRoute(route!);
      }
    });
  }

  @override
  void dispose() {
    _account.removeListener(_closeOnAccountChange);
    _nameFocus.dispose();
    _name.dispose();
    _descriptionFocus.dispose();
    _description.dispose();
    _searchFocus.dispose();
    _search.dispose();
    super.dispose();
  }

  void _showPage(_TaskPage page) {
    if (_busy) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _page = page;
      _error = null;
      if (page == _TaskPage.editor) _choosingReplacement = false;
      if (page == _TaskPage.existingBooks) {
        _query = '';
        _search.clear();
        _books = _listBooks();
      }
    });
  }

  void _close() {
    if (_busy) return;
    if (_page != _TaskPage.editor) {
      _showPage(_TaskPage.editor);
    } else {
      FocusManager.instance.primaryFocus?.unfocus();
      Navigator.of(context).pop();
    }
  }

  Future<_ExistingBooks> _listBooks() async {
    final tasks = await widget.store.tasks();
    final books = await widget.library.listBooks();
    await widget.store.checkAccount();
    final readingBookIds = tasks
        .map((task) => task.bookId)
        .whereType<int>()
        .toSet();
    return (
      available: books.where((item) {
        final id = item.book.id;
        return id != null && !readingBookIds.contains(id);
      }).toList(),
      hasBooks: books.isNotEmpty,
    );
  }

  Future<void> _chooseSource(BookAddAction? action) async {
    if (!mounted || _busy || !_inScope) return;
    if (action == null) {
      _showPage(_TaskPage.editor);
      return;
    }
    setState(() => _busy = true);
    try {
      await widget.store.checkAccount();
      if (!mounted || !_inScope) return;
      if (action == BookAddAction.importPdf ||
          action == BookAddAction.importFromWechat) {
        final file = action == BookAddAction.importPdf
            ? await pickLocalBookFile(context)
            : await _routes.show(context, () => pickWechatBookSource(context));
        if (!mounted || !_inScope || file == null) return;
        setState(() {
          _book = null;
          _draft = (action: action, file: file);
          _page = _TaskPage.editor;
          _choosingReplacement = false;
        });
      } else {
        final id = await runBookAddFlow(
          context,
          widget.library,
          action,
          scopeIsCurrent: () => mounted && _inScope,
          presentRoute: _routes.show,
        );
        if (!mounted || !_inScope || id == null) return;
        final item = await widget.library.getBookLibraryItem(id);
        if (!mounted || !_inScope || item == null) return;
        _selectBook(item);
      }
    } catch (_) {
      if (mounted && _inScope) AppToast.show(context, '无法添加书籍，请重试');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _selectBook(BookLibraryItem item) {
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _draft = null;
      _book = (id: item.book.id!, title: item.book.title);
      _page = _TaskPage.editor;
      _choosingReplacement = false;
      _error = null;
    });
  }

  Future<void> _submit() async {
    if (!mounted || _busy || !_inScope || (_reading && !_readingReady)) return;
    FocusManager.instance.primaryFocus?.unfocus();
    final title = _name.text.trim();
    if (!_reading && title.isEmpty) {
      setState(() => _error = '请输入名称');
      return;
    }
    setState(() {
      _error = null;
      _busy = true;
    });
    try {
      await widget.store.checkAccount();
      if (!mounted || !_inScope) return;
      final LearningTask task;
      if (_reading) {
        if (_draft case final draft?) {
          final id = await runBookAddFlow(
            context,
            widget.library,
            draft.action,
            selectedFile: draft.file,
            scopeIsCurrent: () => mounted && _inScope,
            presentRoute: _routes.show,
          );
          if (!mounted || !_inScope || id == null) return;
          // Retain a committed book if task creation fails and is retried.
          _book = (id: id, title: draft.file.name);
          _draft = null;
        }
        final id = _book!.id;
        await widget.store.setReadingTask(id);
        task = (await widget.store.tasks()).firstWhere(
          (item) => item.bookId == id,
        );
      } else {
        task = await widget.store.createTask(
          title,
          description: _description.text,
        );
      }
      if (mounted && _inScope) Navigator.of(context).pop(task);
    } catch (_) {
      if (mounted && _inScope) setState(() => _error = '创建任务失败，请重试');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope<LearningTask>(
    canPop: !_busy && _page == _TaskPage.editor,
    onPopInvokedWithResult: (popped, _) {
      if (!popped && !_busy && _page != _TaskPage.editor) _close();
    },
    child: MarketInputFocusScope(
      child: switch (OfficialToolScope.allows(context, readingPluginId)
          ? _page
          : _TaskPage.editor) {
        _TaskPage.editor => _editor(context),
        _TaskPage.existingBooks => _bookPicker(),
        _TaskPage.addBook => Center(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: SizedBox(
              width: 320,
              child: BookAddSourceCard(onSelected: _chooseSource),
            ),
          ),
        ),
      },
    ),
  );

  Widget _editor(BuildContext context) => BookEditorDialog(
    width: 360,
    title: '新建学习任务',
    onClose: _busy ? null : _close,
    footer: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const SizedBox(height: 12),
        const Divider(height: 1, color: marketLine),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            marketDialogButton(
              '取消',
              _busy ? null : _close,
              outlined: false,
              height: 40,
              fontSize: 14,
              padding: const EdgeInsets.only(right: 18),
            ),
            ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 78),
              child: marketDialogButton(
                _busy ? '创建中…' : '创建',
                _busy || (_reading && !_readingReady) ? null : _submit,
                primary: true,
                height: 40,
                fontSize: 14,
              ),
            ),
          ],
        ),
      ],
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 8),
        if (OfficialToolScope.allows(context, readingPluginId))
          marketSegmentedSwitch(
            context,
            labels: const ['主题任务', '阅读任务'],
            selectedIndex: _reading ? 1 : 0,
            width: 324,
            height: 38,
            onSelected: _busy
                ? null
                : (index) {
                    FocusManager.instance.primaryFocus?.unfocus();
                    setState(() {
                      _selectedReading = index == 1;
                      _error = null;
                    });
                  },
          ),
        SizedBox(height: _reading ? 8 : 12),
        if (_reading)
          _readingFields()
        else ...[
          const Text('名称', style: BookFlowTheme.body),
          const SizedBox(height: 4),
          TextField(
            controller: _name,
            focusNode: _nameFocus,
            enabled: !_busy,
            textInputAction: TextInputAction.next,
            style: BookFlowTheme.body,
            decoration: bookEditorInput(
              hint: '输入名称',
              focusedOutline: marketInk,
              radius: 8,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
            ),
          ),
          const SizedBox(height: 12),
          const Text('简介（选填）', style: BookFlowTheme.body),
          const SizedBox(height: 4),
          TextField(
            controller: _description,
            focusNode: _descriptionFocus,
            enabled: !_busy,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _submit(),
            style: BookFlowTheme.body,
            decoration: bookEditorInput(
              hint: '简单写下你想学什么',
              focusedOutline: marketInk,
              radius: 8,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
            ),
          ),
        ],
        if (_error case final error?) ...[
          const SizedBox(height: 6),
          Text(error, style: const TextStyle(color: BookFlowTheme.danger)),
        ],
      ],
    ),
  );

  bool get _readingReady => _selectedName != null && !_choosingReplacement;

  Widget _readingFields() {
    final name = _selectedName;
    if (!_choosingReplacement && name != null) {
      return Material(
        color: marketSoft,
        borderRadius: BorderRadius.circular(8),
        child: ListTile(
          minTileHeight: 48,
          contentPadding: const EdgeInsets.symmetric(horizontal: 12),
          leading: bookEditorIcon(
            _draft != null ? 'file-text' : 'book',
            size: 26,
          ),
          title: Text(
            name,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: _readingRowText,
          ),
          trailing: marketDialogButton(
            '更换',
            _busy
                ? null
                : () => setState(() {
                    _choosingReplacement = true;
                    _error = null;
                  }),
            outlined: false,
            height: 40,
            fontSize: 14,
            padding: const EdgeInsets.only(left: 16),
          ),
        ),
      );
    }
    return Material(
      color: Colors.transparent,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _sourceRow('book', '选择已有书籍', _TaskPage.existingBooks),
          const Divider(
            height: 1,
            indent: _sourceInset + _sourceIconSize + _sourceLabelGap,
            endIndent: _sourceInset,
            color: marketLine,
          ),
          _sourceRow(
            'file-text',
            '导入书籍文件',
            _TaskPage.addBook,
            contentOffset: const Offset(0, 3),
          ),
        ],
      ),
    );
  }

  Widget _sourceRow(
    String icon,
    String label,
    _TaskPage page, {
    Offset contentOffset = Offset.zero,
  }) {
    Widget positionContent(Widget child) => contentOffset == Offset.zero
        ? child
        : Transform.translate(offset: contentOffset, child: child);
    return ListTile(
      minTileHeight: 48,
      contentPadding: const EdgeInsets.symmetric(horizontal: _sourceInset),
      leading: positionContent(bookEditorIcon(icon, size: _sourceIconSize)),
      minLeadingWidth: _sourceIconSize,
      horizontalTitleGap: _sourceLabelGap,
      titleAlignment: ListTileTitleAlignment.center,
      visualDensity: VisualDensity.standard,
      title: positionContent(Text(label, style: _readingRowText)),
      trailing: positionContent(bookEditorIcon('caret-right', size: 16)),
      onTap: _busy ? null : () => _showPage(page),
    );
  }

  static const _sourceInset = 8.0;
  static const _sourceIconSize = 22.0;
  static const _sourceLabelGap = 8.0;

  static final _readingRowText = BookFlowTheme.body.copyWith(
    color: marketInk,
    fontSize: 16,
    fontWeight: FontWeight.w500,
  );

  Widget _bookPicker() => BookEditorDialog(
    width: 360,
    title: '选择已有书籍',
    onClose: _close,
    child: FutureBuilder<_ExistingBooks>(
      future: _books,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return marketDialogButton(
            '加载失败，重试',
            () => setState(() => _books = _listBooks()),
          );
        }
        final data = snapshot.data;
        if (data == null) {
          return const SizedBox(height: 96);
        }
        if (data.available.isEmpty) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 8,
                  vertical: 12,
                ),
                child: Text(
                  data.hasBooks ? '已有书籍均已创建阅读任务' : '暂无可选书籍',
                  style: BookFlowTheme.body,
                ),
              ),
              _sourceRow('file-text', '导入书籍文件', _TaskPage.addBook),
            ],
          );
        }
        final books = data.available
            .where((item) => item.book.title.toLowerCase().contains(_query))
            .toList();
        final media = MediaQuery.of(context);
        final listHeight =
            (media.size.height -
                    media.viewInsets.bottom -
                    media.padding.vertical -
                    168)
                .clamp(80.0, 290.0);
        return Material(
          color: Colors.transparent,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: _search,
                focusNode: _searchFocus,
                style: BookFlowTheme.body.copyWith(color: marketInk),
                decoration:
                    bookEditorInput(
                      hint: '搜索书名',
                      radius: 8,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 12,
                      ),
                    ).copyWith(
                      prefixIcon: Center(
                        child: bookEditorIcon('search', size: 18),
                      ),
                      prefixIconConstraints: const BoxConstraints.tightFor(
                        width: 40,
                        height: 40,
                      ),
                    ),
                onChanged: (value) =>
                    setState(() => _query = value.trim().toLowerCase()),
              ),
              const SizedBox(height: 8),
              if (books.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 8, vertical: 16),
                  child: Text('没有匹配的书籍', style: BookFlowTheme.body),
                )
              else
                ConstrainedBox(
                  constraints: BoxConstraints(maxHeight: listHeight),
                  child: ListView.separated(
                    primary: false,
                    shrinkWrap: true,
                    padding: EdgeInsets.zero,
                    itemCount: books.length,
                    separatorBuilder: (_, _) =>
                        const Divider(height: 1, color: marketLine),
                    itemBuilder: (context, index) {
                      final item = books[index];
                      return ListTile(
                        minTileHeight: 56,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 8,
                        ),
                        leading: SizedBox(
                          width: 28,
                          height: 38,
                          child: ExcludeSemantics(
                            child: BookCover(book: item.book, borderRadius: 3),
                          ),
                        ),
                        title: Text(
                          item.book.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: _readingRowText,
                        ),
                        trailing: bookEditorIcon('caret-right', size: 16),
                        onTap: () => _selectBook(item),
                      );
                    },
                  ),
                ),
            ],
          ),
        );
      },
    ),
  );
}
