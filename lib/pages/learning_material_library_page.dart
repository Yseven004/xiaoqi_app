import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path/path.dart' as p;
import 'package:url_launcher/url_launcher.dart';

import '../config/book_flow_theme.dart';
import '../features/capabilities/data/capability_cloud_sync.dart';
import '../features/capabilities/presentation/ui_extension_slot.dart';
import '../models/book_library_query.dart';
import '../services/book_library_service.dart';
import '../services/book_learning_preferences.dart';
import '../services/book_source_metadata.dart';
import '../services/database_service.dart';
import '../services/learning_space_store.dart';
import '../services/learning_material_preparation.dart';
import '../services/web_article_source_service.dart';
import '../widgets/app_toast.dart';
import '../widgets/book_add_flow.dart';
import '../widgets/book_editor_dialog.dart';
import '../widgets/book_cover.dart';
import '../widgets/book_learning_bottom_bar.dart';
import '../widgets/book_library_view_menu.dart';
import '../widgets/book_pdf_import_sheet.dart';
import '../widgets/book_source_import.dart';
import '../widgets/learning_text_preview.dart';
import '../services/account_backup.dart';
import 'book_sources_page.dart';
import 'discover_empty_page.dart';
import 'note_management_page.dart';

Future<T?> _showEditor<T>(
  BuildContext context, {
  required String title,
  required String action,
  Future<T> Function(String, String, String?)? save,
  Future<LearningMaterial> Function(String)? preview,
  Future<T> Function(LearningMaterial)? savePreview,
  KnowledgeBase? base,
  bool knowledge = false,
  bool url = false,
  BookEditorRoutes? routes,
}) {
  Future<T?> open() => showBookEditorDialog<T>(
    context: context,
    barrierColor: base == null ? const Color(0x66000000) : bookEditorBarrier,
    builder: (_) => _LearningEditor<T>(
      title: title,
      action: action,
      save: save,
      preview: preview,
      savePreview: savePreview,
      base: base,
      knowledge: knowledge,
      url: url,
    ),
  );
  return routes == null ? open() : routes.show(context, open);
}

class _LearningEditor<T> extends StatefulWidget {
  const _LearningEditor({
    required this.title,
    required this.action,
    required this.save,
    this.preview,
    this.savePreview,
    required this.knowledge,
    required this.url,
    this.base,
  });

  final String title;
  final String action;
  final Future<T> Function(String, String, String?)? save;
  final Future<LearningMaterial> Function(String)? preview;
  final Future<T> Function(LearningMaterial)? savePreview;
  final KnowledgeBase? base;
  final bool knowledge;
  final bool url;

  @override
  State<_LearningEditor<T>> createState() => _LearningEditorState<T>();
}

class _LearningEditorState<T> extends State<_LearningEditor<T>>
    with WidgetsBindingObserver, BookEditorInputFocus {
  late final _name = TextEditingController(text: widget.base?.title);
  late final _description = TextEditingController(
    text: widget.base?.description,
  );
  final _nameFocus = FocusNode();
  final _descriptionFocus = FocusNode();
  String? _cover;
  LearningMaterial? _preview;
  int _previewRevision = 0;
  bool _previewing = false;
  bool _saving = false;
  String? _error;

  @override
  Iterable<(FocusNode, TextEditingController)> get editorInputs => [
    (_nameFocus, _name),
    (_descriptionFocus, _description),
  ];

  @override
  void dispose() {
    _name.dispose();
    _description.dispose();
    _nameFocus.dispose();
    _descriptionFocus.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving || _previewing) return;
    FocusManager.instance.primaryFocus?.unfocus();
    final name = _name.text.trim();
    if (name.isEmpty) {
      setState(() => _error = widget.url ? '请输入链接' : '请输入名称');
      return;
    }
    final candidate = _preview;
    if (widget.preview != null && candidate == null) {
      await _loadPreview(name);
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    final route = ModalRoute.of<T>(context);
    try {
      final result = candidate == null
          ? await widget.save!(name, _description.text, _cover)
          : await widget.savePreview!(candidate);
      if (!mounted) return;
      setState(() => _saving = false);
      final navigator = route?.navigator;
      if (route == null || navigator == null || !route.isActive) return;
      if (route.isCurrent) {
        navigator.pop(result);
      } else {
        navigator.removeRoute(route, result);
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = error is FormatException ? error.message : '操作失败，请重试';
        });
      }
    }
  }

  Future<void> _loadPreview(String url) async {
    final revision = ++_previewRevision;
    setState(() {
      _previewing = true;
      _error = null;
    });
    try {
      final fetched = await widget.preview!(url);
      if (!mounted || revision != _previewRevision) return;
      setState(() {
        _preview = fetched;
        _previewing = false;
      });
    } catch (error) {
      if (!mounted || revision != _previewRevision) return;
      setState(() {
        _previewing = false;
        _error = error is FormatException ? error.message : '预览失败，请重试';
      });
    }
  }

  void _handleNameChange(String _) {
    if (!widget.url) return;
    ++_previewRevision;
    if (_preview == null && !_previewing && _error == null) return;
    setState(() {
      _preview = null;
      _previewing = false;
      _error = null;
    });
  }

  Future<void> _changeCover() async {
    FocusManager.instance.primaryFocus?.unfocus();
    try {
      final file = await FilePicker.pickFile(type: FileType.image);
      if (mounted && file != null && file.xFile.path.isNotEmpty) {
        setState(() => _cover = file.xFile.path);
      }
    } catch (_) {
      if (mounted) AppToast.show(context, '封面暂时无法打开');
    }
  }

  @override
  Widget build(BuildContext context) {
    final close = _saving
        ? null
        : () {
            ++_previewRevision;
            Navigator.of(context).pop();
          };
    final fields = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!widget.url) const _EditorLabel('名称'),
        TextField(
          key: const ValueKey('learning-editor-name'),
          controller: _name,
          focusNode: _nameFocus,
          enabled: !_saving,
          onTapOutside: (_) => _nameFocus.unfocus(),
          onChanged: _handleNameChange,
          maxLength: widget.url ? null : 100,
          keyboardType: widget.url ? TextInputType.url : TextInputType.text,
          decoration: bookEditorInput(
            hint: widget.url ? '输入网页或视频链接' : '输入名称',
            error: _error,
            radius: 8,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
          ),
          onSubmitted: widget.knowledge ? null : (_) => _save(),
          buildCounter:
              (_, {required currentLength, required isFocused, maxLength}) =>
                  null,
        ),
        if (_preview case final candidate?)
          Padding(
            padding: const EdgeInsets.only(top: 16),
            child: Row(
              children: [
                _MaterialIcon(item: candidate, width: 112, height: 62),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(candidate.title, style: _materialTitle),
                      const SizedBox(height: 4),
                      Text(
                        '${candidate.siteName ?? '网页/视频'}'
                        '${candidate.readableText == null ? ' · 仅链接' : ''}',
                        style: BookFlowTheme.body,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        if (widget.knowledge) ...[
          const SizedBox(height: 12),
          _EditorLabel(widget.base == null ? '简介（选填）' : '简介'),
          TextField(
            controller: _description,
            focusNode: _descriptionFocus,
            enabled: !_saving,
            maxLines: 3,
            maxLength: 500,
            onTapOutside: (_) => _descriptionFocus.unfocus(),
            decoration: bookEditorInput(
              radius: 8,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
            ),
            buildCounter:
                (_, {required currentLength, required isFocused, maxLength}) =>
                    null,
          ),
        ],
      ],
    );
    return PopScope(
      canPop: !_saving,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) ++_previewRevision;
      },
      child: BookEditorDialog(
        width: widget.base != null
            ? 520
            : widget.knowledge
            ? 492
            : widget.url
            ? 480
            : 360,
        title: widget.title,
        alignment: Alignment.center,
        onClose: close,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (!widget.url) const Divider(height: 20, color: _libraryDivider),
            LayoutBuilder(
              builder: (context, constraints) {
                if (widget.base == null) return fields;
                final cover = Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SizedBox(
                      width: 92,
                      child: _Cover(
                        path: _cover ?? widget.base?.coverPath,
                        empty: widget.base?.materialCount == 0,
                      ),
                    ),
                    TextButton(
                      onPressed: _saving ? null : _changeCover,
                      child: const Text('更换封面'),
                    ),
                  ],
                );
                if (constraints.maxWidth < 330)
                  return Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [cover, fields],
                  );
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    cover,
                    const SizedBox(width: 14),
                    const SizedBox(
                      height: 156,
                      child: VerticalDivider(width: 16, color: _libraryDivider),
                    ),
                    const SizedBox(width: 8),
                    Expanded(child: fields),
                  ],
                );
              },
            ),
          ],
        ),
        footer: Padding(
          padding: const EdgeInsets.only(top: 12),
          child: _EditorActions(
            showDivider: !widget.url,
            onCancel: close,
            onConfirm: _saving || _previewing ? null : _save,
            label: _saving
                ? '处理中…'
                : _previewing
                ? '读取预览…'
                : widget.preview != null && _preview == null
                ? '预览'
                : widget.action,
          ),
        ),
      ),
    );
  }
}

const _libraryDivider = Color(0xFFE9E9E9);
final _libraryMenuShape = RoundedRectangleBorder(
  borderRadius: BorderRadius.circular(10),
  side: const BorderSide(color: _libraryDivider),
);
const _materialTitle = TextStyle(
  color: BookFlowTheme.ink,
  fontSize: 15,
  fontWeight: FontWeight.w700,
);

String _fileImportLabel(PlatformFile file) {
  final extension = p.extension(file.name).replaceFirst('.', '').toUpperCase();
  final bytes = file.lengthSync();
  if (bytes == null) return extension.isEmpty ? '文件' : extension;
  final size = bytes >= 1024 * 1024
      ? '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB'
      : '${(bytes / 1024).toStringAsFixed(1)} KB';
  return extension.isEmpty ? size : '$extension · $size';
}

class _LibrarySearch extends StatelessWidget {
  const _LibrarySearch({
    required this.controller,
    required this.focusNode,
    required this.onChanged,
    required this.hint,
    this.large = false,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final ValueChanged<String> onChanged;
  final String hint;
  final bool large;

  @override
  Widget build(BuildContext context) => TextField(
    controller: controller,
    focusNode: focusNode,
    onTapOutside: (_) => focusNode.unfocus(),
    onChanged: onChanged,
    style: TextStyle(color: BookFlowTheme.ink, fontSize: large ? 19 : 14),
    decoration:
        bookEditorInput(
          hint: hint,
          radius: 14,
          outline: const Color(0xFFD8D9DB),
          padding: EdgeInsets.symmetric(
            horizontal: 10,
            vertical: large ? 10 : 12,
          ),
        ).copyWith(
          hintStyle: large
              ? const TextStyle(color: BookFlowTheme.inkSecondary, fontSize: 19)
              : null,
          prefixIcon: const Icon(
            Icons.search_rounded,
            color: BookFlowTheme.inkSecondary,
            size: 20,
          ),
          prefixIconConstraints: const BoxConstraints(
            minWidth: 42,
            minHeight: 44,
          ),
        ),
  );
}

class _KnowledgeCount extends StatelessWidget {
  const _KnowledgeCount(this.count);

  final int count;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      bookEditorIcon('file-text', size: 12),
      const SizedBox(width: 4),
      Flexible(
        child: Text('$count 份资料', maxLines: 1, style: BookFlowTheme.caption),
      ),
    ],
  );
}

class _EditorLabel extends StatelessWidget {
  const _EditorLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 5),
    child: Text(text, style: const TextStyle(color: BookFlowTheme.ink)),
  );
}

class _EditorActions extends StatelessWidget {
  const _EditorActions({
    required this.onCancel,
    required this.onConfirm,
    required this.label,
    this.showDivider = true,
  });

  final VoidCallback? onCancel;
  final VoidCallback? onConfirm;
  final String label;
  final bool showDivider;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (showDivider) const Divider(height: 12, color: _libraryDivider),
      Row(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          TextButton(
            style: TextButton.styleFrom(foregroundColor: BookFlowTheme.ink),
            onPressed: onCancel,
            child: const Text('取消'),
          ),
          const SizedBox(width: 8),
          FilledButton(
            style: bookEditorActionStyle(context, width: 76),
            onPressed: onConfirm,
            child: Text(label),
          ),
        ],
      ),
    ],
  );
}

class LearningMaterialLibraryPage extends StatefulWidget {
  const LearningMaterialLibraryPage({
    super.key,
    this.task,
    this.initialBaseId,
    required this.onReadBook,
    this.fetchLink,
  });

  final LearningTask? task;
  final int? initialBaseId;
  final Future<void> Function(BuildContext, int) onReadBook;
  final Future<LearningWebLinkResult> Function(String)? fetchLink;

  @override
  State<LearningMaterialLibraryPage> createState() =>
      _LearningMaterialLibraryPageState();
}

class _LearningMaterialLibraryPageState
    extends State<LearningMaterialLibraryPage>
    with WidgetsBindingObserver, BookEditorInputFocus {
  final _sessionRevision = CapabilityCloudSync.instance.emailSessionRevision;
  final _routes = BookEditorRoutes();
  Future<LearningSpaceStore>? _openingStore;
  String? _ownerScope;
  OverlayEntry? _scopeCover;
  bool _checkingScope = false;
  bool _scopeInvalid = false;
  bool _openingBase = false;
  final _query = TextEditingController();
  final _focus = FocusNode();
  final _bookPreferences = BookLearningPreferences();
  late Future<List<KnowledgeBase>> _data = _load();
  bool _grid = false;
  bool _viewWasChosen = false;
  bool _ascending = false;
  bool _nonempty = false;
  bool _selecting = false;
  BookLearningDestination _destination = BookLearningDestination.books;
  final _selected = <int>{};

  bool get _isGenericLibrary =>
      widget.task == null && widget.initialBaseId == null;

  Future<LearningSpaceStore> get _store {
    if (_openingStore case final current?) return current;
    late final Future<LearningSpaceStore> opening;
    opening = _openStore().onError<Object>((error, stackTrace) {
      if (identical(_openingStore, opening)) _openingStore = null;
      Error.throwWithStackTrace(error, stackTrace);
    });
    return _openingStore = opening;
  }

  Future<LearningSpaceStore> _openStore() async {
    final revision = _sessionRevision.value;
    final store = await LearningSpaceStore.open();
    if (revision != _sessionRevision.value ||
        !_canUseScope() ||
        (_ownerScope != null && _ownerScope != store.scope)) {
      throw StateError('账号已切换');
    }
    _ownerScope = store.scope;
    return store;
  }

  Future<List<KnowledgeBase>> _load() async => (await _store).knowledgeBases();

  @override
  Iterable<(FocusNode, TextEditingController)> get editorInputs => [
    (_focus, _query),
  ];

  @override
  void initState() {
    super.initState();
    _sessionRevision.addListener(_accountChanged);
    final task = widget.task;
    if (task == null) unawaited(_restoreViewMode());
    if (widget.initialBaseId case final id?) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _openBase(id, closeOnReturn: true);
      });
    }
  }

  Future<void> _restoreViewMode() async {
    try {
      final saved = await _bookPreferences.load(
        defaultViewMode: BookLibraryViewMode.learningList,
      );
      if (!mounted || _viewWasChosen) return;
      final grid = saved.viewMode == BookLibraryViewMode.grid;
      if (_grid != grid) setState(() => _grid = grid);
    } catch (_) {
      // An unavailable preference does not block the shelf.
    }
  }

  Future<void> _changeViewMode(BookLibraryViewMode mode) async {
    _viewWasChosen = true;
    final grid = mode == BookLibraryViewMode.grid;
    if (_grid != grid) setState(() => _grid = grid);
    if (widget.task != null) return;
    try {
      await _bookPreferences.saveViewMode(mode);
    } catch (_) {
      // Keep the chosen view for the current visit.
    }
  }

  @override
  void dispose() {
    _sessionRevision.removeListener(_accountChanged);
    _removeScopeCover();
    _query.dispose();
    _focus.dispose();
    super.dispose();
  }

  bool _canUseScope() => mounted && !_checkingScope && !_scopeInvalid;

  void _accountChanged() {
    if (_scopeInvalid) return;
    _checkingScope = true;
    _focus.unfocus();
    final route = ModalRoute.of(context);
    final navigator = route?.navigator;
    final overlay = navigator?.overlay;
    if (route != null &&
        navigator != null &&
        overlay != null &&
        _scopeCover == null &&
        _routes.ownsTop(route, navigator)) {
      final cover = OverlayEntry(
        builder: (_) => const Positioned.fill(
          child: BlockSemantics(
            child: AbsorbPointer(
              child: ColoredBox(color: BookFlowTheme.canvas),
            ),
          ),
        ),
      );
      overlay.insert(cover);
      _scopeCover = cover;
    }
    unawaited(_verifyAccount(_sessionRevision.value));
  }

  Future<void> _verifyAccount(int revision) async {
    final scope = await DatabaseService.currentPrivateNoteScope();
    if (!mounted || revision != _sessionRevision.value) return;
    _checkingScope = false;
    if (_ownerScope == null && _isGenericLibrary) {
      _openingStore = null;
      _reload();
    } else if (scope == null || scope != _ownerScope) {
      setState(() => _scopeInvalid = true);
      _routes.close();
      final route = ModalRoute.of(context);
      if (route != null && route.isActive && !route.isFirst) {
        route.navigator?.removeRoute(route);
      }
    }
    _removeScopeCover();
  }

  void _removeScopeCover() {
    _scopeCover?.remove();
    _scopeCover?.dispose();
    _scopeCover = null;
  }

  void _reopenForCurrentAccount() {
    _ownerScope = null;
    _openingStore = null;
    _query.clear();
    _selected.clear();
    _selecting = false;
    _ascending = false;
    _nonempty = false;
    _destination = BookLearningDestination.books;
    _scopeInvalid = false;
    _reload();
  }

  void _reload() {
    if (!_canUseScope()) return;
    final next = _load();
    setState(() {
      _data = next;
    });
  }

  Future<void> _openBase(int id, {bool closeOnReturn = false}) async {
    bool canOpen() =>
        !_checkingScope &&
        !_scopeInvalid &&
        ModalRoute.isCurrentOf(context) == true;
    if (_openingBase || !mounted || !canOpen()) return;
    _openingBase = true;
    _focus.unfocus();
    try {
      final store = await _store;
      await store.checkAccount();
      if (!mounted || !canOpen()) return;
      final task = widget.task;
      if (task != null && !closeOnReturn && task.knowledgeBaseId != id) {
        await store.associateTask(task.id, id);
      }
      if (!mounted || !canOpen()) return;
      await _routes.push<void>(
        context,
        MaterialPageRoute(
          builder: (_) => _KnowledgeDetail(
            store: store,
            id: id,
            routes: _routes,
            canUseScope: _canUseScope,
            onReadBook: widget.onReadBook,
            fetchLink: widget.fetchLink,
          ),
        ),
      );
      if (!mounted || !canOpen()) return;
      if (widget.task != null) {
        Navigator.of(context).pop();
      } else {
        _reload();
      }
    } catch (_) {
      if (mounted && canOpen()) AppToast.show(context, '知识库暂时无法打开，请重试');
    } finally {
      _openingBase = false;
    }
  }

  Future<void> _create() async {
    if (!_canUseScope()) return;
    _focus.unfocus();
    try {
      final store = await _store;
      if (!mounted || !_canUseScope()) return;
      final id = await _showEditor<int>(
        context,
        routes: _routes,
        title: '新建知识库',
        action: '创建',
        knowledge: true,
        save: (name, description, _) => store.saveKnowledgeBase(
          title: name,
          description: description,
          taskId: widget.task?.id,
        ),
      );
      if (mounted && _canUseScope() && id != null) {
        if (ModalRoute.isCurrentOf(context) == true) {
          await _openBase(id, closeOnReturn: widget.task != null);
        } else {
          _reload();
        }
      }
    } catch (_) {
      if (mounted && _canUseScope()) AppToast.show(context, '无法新建知识库，请重试');
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_scopeInvalid) {
      return Scaffold(
        backgroundColor: BookFlowTheme.canvas,
        body: Center(
          child: _isGenericLibrary
              ? TextButton(
                  onPressed: _reopenForCurrentAccount,
                  child: const Text('重新打开知识库'),
                )
              : const Text('账号已切换，请返回后重新打开知识库'),
        ),
      );
    }
    final browsing = _destination == BookLearningDestination.books;
    return PopScope(
      canPop: browsing,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !browsing) _showLibrary();
      },
      child: browsing
          ? _buildLibrary(context)
          : Scaffold(
              backgroundColor: BookFlowTheme.canvas,
              body: switch (_destination) {
                BookLearningDestination.notes => NoteManagementPage(
                  onClose: _showLibrary,
                ),
                BookLearningDestination.discover => DiscoverEmptyPage(
                  onBackToBooks: _showLibrary,
                ),
                _ => const SafeArea(child: Center(child: Text('暂无内容'))),
              },
              bottomNavigationBar: _bottomBar(),
            ),
    );
  }

  void _showLibrary() =>
      setState(() => _destination = BookLearningDestination.books);

  Widget? _bottomBar() => widget.task == null
      ? BookLearningBottomBar(
          selected: _destination,
          libraryLabel: '知识库',
          onDestinationSelected: (item) {
            _focus.unfocus();
            setState(() => _destination = item);
          },
        )
      : null;

  Widget _buildLibrary(BuildContext context) => Scaffold(
    backgroundColor: BookFlowTheme.canvas,
    bottomNavigationBar: _bottomBar(),
    appBar: AppBar(
      backgroundColor: BookFlowTheme.canvas,
      surfaceTintColor: Colors.transparent,
      foregroundColor: BookFlowTheme.ink,
      toolbarHeight: _wideLibrary(context) ? 84 : null,
      leadingWidth: _wideLibrary(context) ? 58 : _libraryGutter(context) + 42,
      leading: Padding(
        padding: EdgeInsets.only(left: _libraryGutter(context) - 8),
        child: const BackButton(),
      ),
      titleSpacing: 0,
      title: Text(
        widget.task?.knowledgeBaseId != null
            ? '切换知识库'
            : widget.task == null
            ? '知识库'
            : '关联知识库',
        style: BookFlowTheme.pageTitle.copyWith(
          fontSize: _wideLibrary(context) ? 26 : 21,
        ),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      actions: [
        Padding(
          padding: EdgeInsets.only(right: _libraryGutter(context), left: 4),
          child: FilledButton.icon(
            style: _libraryActionStyle(
              context,
              width: _wideLibrary(context) ? 172 : 92,
              height: _wideLibrary(context) ? 47 : 42,
            ),
            onPressed: _create,
            icon: const Icon(Icons.add_rounded, size: 18),
            label: const Text('新建知识库'),
          ),
        ),
      ],
    ),
    body: FutureBuilder(
      future: _data,
      builder: (context, snapshot) {
        if (snapshot.hasError) return _Retry(onRetry: _reload);
        final query = _query.text.trim().toLowerCase();
        final bases = (snapshot.data ?? const <KnowledgeBase>[])
            .where(
              (base) =>
                  (!_nonempty || base.materialCount > 0) &&
                  '${base.title} ${base.description}'.toLowerCase().contains(
                    query,
                  ),
            )
            .toList();
        if (_ascending) bases.sort((a, b) => a.title.compareTo(b.title));
        return CustomScrollView(
          slivers: [
            SliverPadding(
              padding: EdgeInsets.fromLTRB(
                _libraryGutter(context),
                8,
                _libraryGutter(context),
                8,
              ),
              sliver: SliverToBoxAdapter(child: _libraryTools()),
            ),
            if (widget.task == null)
              const SliverToBoxAdapter(
                child: UiExtensionSlot(slot: 'workspace.panel'),
              ),
            if (snapshot.hasData && bases.isEmpty)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 28),
                  child: Center(
                    child: Text(
                      query.isEmpty && !_nonempty ? '还没有知识库' : '没有找到知识库',
                      style: BookFlowTheme.body,
                    ),
                  ),
                ),
              ),
            if (bases.isNotEmpty)
              SliverPadding(
                padding: _grid
                    ? const EdgeInsets.fromLTRB(20, 8, 20, 6)
                    : EdgeInsets.symmetric(horizontal: _libraryGutter(context)),
                sliver: _grid
                    ? SliverLayoutBuilder(
                        builder: (context, size) => SliverGrid.builder(
                          gridDelegate: _shelfGridDelegate(
                            context,
                            size.crossAxisExtent,
                          ),
                          itemCount: bases.length,
                          itemBuilder: (_, index) => _gridCard(bases[index]),
                        ),
                      )
                    : SliverList.builder(
                        itemCount: bases.length,
                        itemBuilder: (_, index) => _listRow(bases[index]),
                      ),
              ),
            if (_selecting)
              SliverToBoxAdapter(
                child: TextButton(
                  onPressed: _selected.isEmpty
                      ? null
                      : () => _deleteSelection(snapshot.data ?? const []),
                  child: Text('删除 ${_selected.length} 个知识库'),
                ),
              ),
            const SliverToBoxAdapter(child: SizedBox(height: 24)),
          ],
        );
      },
    ),
  );

  Widget _libraryTools() => Row(
    children: [
      Expanded(
        child: _LibrarySearch(
          controller: _query,
          focusNode: _focus,
          hint: '搜索知识库',
          large: _wideLibrary(context),
          onChanged: (_) => setState(() {}),
        ),
      ),
      const SizedBox(width: 7),
      _outlinedTool(
        BookLibraryViewMenu(
          mode: _grid
              ? BookLibraryViewMode.grid
              : BookLibraryViewMode.learningList,
          onOpened: _focus.unfocus,
          onSelected: _changeViewMode,
        ),
      ),
      const SizedBox(width: 7),
      _outlinedTool(
        PopupMenuButton<String>(
          tooltip: '知识库操作',
          position: PopupMenuPosition.under,
          shape: _libraryMenuShape,
          color: Colors.white,
          surfaceTintColor: Colors.transparent,
          onOpened: _focus.unfocus,
          onSelected: (option) {
            setState(() {
              switch (option) {
                case 'sort':
                  _ascending = !_ascending;
                case 'filter':
                  _nonempty = !_nonempty;
                case 'select':
                  _selecting = !_selecting;
                  _selected.clear();
              }
            });
          },
          itemBuilder: (_) => [
            PopupMenuItem(
              value: 'filter',
              child: Text(_nonempty ? '显示所有知识库' : '只显示有资料的知识库'),
            ),
            PopupMenuItem(
              value: 'sort',
              child: Text(_ascending ? '按创建时间排序' : '按名称排序'),
            ),
            PopupMenuItem(
              value: 'select',
              child: Text(_selecting ? '退出多选' : '多选编辑'),
            ),
          ],
          child: const SizedBox.square(
            dimension: 48,
            child: Icon(
              Icons.more_horiz_rounded,
              color: BookFlowTheme.inkSecondary,
            ),
          ),
        ),
      ),
    ],
  );

  Widget _outlinedTool(Widget child) => SizedBox.square(
    dimension: _wideLibrary(context) ? 54 : 48,
    child: DecoratedBox(
      decoration: BoxDecoration(
        border: Border.all(color: const Color(0xFFD8D9DB)),
        borderRadius: BorderRadius.circular(10),
      ),
      child: child,
    ),
  );

  Widget _listRow(KnowledgeBase base) {
    final wide = _wideLibrary(context);
    return Column(
      children: [
        InkWell(
          onTap: () => _selecting ? _toggle(base.id) : _openBase(base.id),
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: wide ? 10 : 6,
              vertical: wide ? 17 : 10,
            ),
            child: Row(
              children: [
                SizedBox(
                  width: wide ? 101 : 58,
                  height: wide ? 111 : 64,
                  child: _Cover(
                    path: base.coverPath,
                    empty: base.materialCount == 0,
                  ),
                ),
                SizedBox(width: wide ? 22 : 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        base.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: _materialTitle.copyWith(
                          fontSize: wide ? 24 : 15,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '${base.materialCount} 份资料',
                        style: BookFlowTheme.body.copyWith(
                          fontSize: wide ? 17 : 14,
                        ),
                      ),
                    ],
                  ),
                ),
                if (_selecting)
                  Checkbox(
                    activeColor: BookFlowTheme.ink,
                    value: _selected.contains(base.id),
                    onChanged: (_) => _toggle(base.id),
                  )
                else
                  const Icon(
                    Icons.chevron_right_rounded,
                    color: BookFlowTheme.inkSecondary,
                  ),
              ],
            ),
          ),
        ),
        const Divider(height: 1, color: _libraryDivider),
      ],
    );
  }

  Widget _gridCard(KnowledgeBase base) => InkWell(
    borderRadius: BorderRadius.circular(9),
    onTap: () => _selecting ? _toggle(base.id) : _openBase(base.id),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Stack(
          children: [
            _Cover(path: base.coverPath, empty: base.materialCount == 0),
            if (_selecting)
              Positioned(
                top: 4,
                right: 4,
                child: Checkbox(
                  activeColor: BookFlowTheme.ink,
                  value: _selected.contains(base.id),
                  onChanged: (_) => _toggle(base.id),
                ),
              ),
          ],
        ),
        const SizedBox(height: 6),
        Text(
          base.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: _materialTitle,
        ),
        const SizedBox(height: 2),
        _KnowledgeCount(base.materialCount),
      ],
    ),
  );

  SliverGridDelegate _shelfGridDelegate(BuildContext context, double width) {
    final columns = width >= 660
        ? 4
        : width >= 500
        ? 3
        : 2;
    const gap = 20.0;
    final coverWidth = (width - (columns - 1) * gap) / columns;
    final textScaler = MediaQuery.textScalerOf(context);
    final caption = (textScaler.scale(15) + textScaler.scale(13)) * 1.45;
    return SliverGridDelegateWithFixedCrossAxisCount(
      crossAxisCount: columns,
      crossAxisSpacing: gap,
      mainAxisSpacing: 16,
      mainAxisExtent: coverWidth * 194 / 144 + caption + 12,
    );
  }

  void _toggle(int id) => setState(() {
    if (!_selected.add(id)) _selected.remove(id);
  });

  Future<void> _deleteSelection(List<KnowledgeBase> bases) async {
    if (!_canUseScope()) return;
    final selected = bases
        .where((base) => _selected.contains(base.id))
        .toList();
    if (selected.isEmpty ||
        !await _confirmDeletion(
          context,
          _routes,
          selected.map((base) => base.title),
        ) ||
        !_canUseScope())
      return;
    try {
      final store = await _store;
      for (final base in selected) {
        await store.deleteKnowledgeBase(base.id);
      }
      if (mounted)
        setState(() {
          _selecting = false;
          _selected.clear();
        });
    } catch (_) {
      if (mounted) AppToast.show(context, '部分知识库未能删除');
    }
    _reload();
  }
}

class _KnowledgeDetail extends StatefulWidget {
  const _KnowledgeDetail({
    required this.store,
    required this.id,
    required this.routes,
    required this.canUseScope,
    required this.onReadBook,
    required this.fetchLink,
  });
  final LearningSpaceStore store;
  final int id;
  final BookEditorRoutes routes;
  final bool Function() canUseScope;
  final Future<void> Function(BuildContext, int) onReadBook;
  final Future<LearningWebLinkResult> Function(String)? fetchLink;

  @override
  State<_KnowledgeDetail> createState() => _KnowledgeDetailState();
}

class _KnowledgeDetailState extends State<_KnowledgeDetail> {
  late Future<(KnowledgeBase?, List<LearningMaterial>)> _data = _load();
  bool _importing = false;
  bool _deleting = false;
  bool get _busy => _importing || _deleting;
  final _bookLibrary = BookLibraryService();

  final _preparation = LearningMaterialPreparation.instance;

  bool get _canUseScope => mounted && widget.canUseScope();
  BookEditorRoutes get _routes => widget.routes;

  @override
  void initState() {
    super.initState();
    _preparation.changes.addListener(_reload);
  }

  @override
  void dispose() {
    _preparation.changes.removeListener(_reload);
    super.dispose();
  }

  Future<(KnowledgeBase?, List<LearningMaterial>)> _load() async {
    final bases = await widget.store.knowledgeBases();
    final items = List.of(await widget.store.materials(baseId: widget.id))
      ..sort((a, b) => b.id.compareTo(a.id));
    for (final item in items) {
      _preparation.prepare(widget.store, item);
    }
    return (bases.where((base) => base.id == widget.id).firstOrNull, items);
  }

  void _reload() {
    if (!mounted) return;
    final next = _load();
    setState(() {
      _data = next;
    });
  }

  Future<void> _importFile(KnowledgeBase base, {required bool wechat}) async {
    if (_busy || !_canUseScope) return;
    setState(() => _importing = true);
    Future<String>? ticketWrite;
    try {
      final List<PlatformFile> files;
      if (wechat) {
        files = await _routes.show(
          context,
          () => pickKnowledgeWechatSources(
            context,
            beforeOpenWechat: () async {
              await (ticketWrite ??= widget.store.beginWechatImport(base.id));
            },
          ),
        );
      } else {
        final picked = await FilePicker.pickFile();
        if (!mounted || !_canUseScope || picked == null) return;
        final confirmed = await _routes.show(
          context,
          () => showBookEditorDialog<bool>(
            context: context,
            barrierColor: bookEditorBarrier,
            builder: (dialog) => BookEditorDialog(
              width: 370,
              title: '导入新资料',
              alignment: Alignment.center,
              onClose: () => Navigator.pop(dialog),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('添加到「${base.title}」', style: BookFlowTheme.body),
                  const SizedBox(height: 14),
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: const Color(0xFFF4F4F4),
                      borderRadius: BorderRadius.circular(9),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(9),
                      child: Row(
                        children: [
                          _MaterialIcon(
                            item: LearningMaterial(
                              id: 0,
                              kind: 'file',
                              title: picked.name,
                              location: picked.xFile.path,
                            ),
                            width: 44,
                            height: 46,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(picked.name, style: _materialTitle),
                                const SizedBox(height: 3),
                                Text(
                                  _fileImportLabel(picked),
                                  style: BookFlowTheme.caption,
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
              footer: Padding(
                padding: const EdgeInsets.only(top: 12),
                child: _EditorActions(
                  onCancel: () => Navigator.pop(dialog),
                  onConfirm: () => Navigator.pop(dialog, true),
                  label: '导入',
                ),
              ),
            ),
          ),
        );
        if (confirmed != true) return;
        files = [picked];
      }
      if (!_canUseScope || files.isEmpty) return;
      var added = 0;
      var failed = 0;
      for (final file in files) {
        try {
          if (await widget.store.importFile(
            base.id,
            File(file.xFile.path),
            file.name,
          ))
            added++;
        } catch (_) {
          failed++;
        }
      }
      if (wechat && failed < files.length) {
        try {
          await widget.store.rememberWechatReturn(
            files.map((file) => File(file.xFile.path)),
          );
        } catch (_) {
          // A share may have been released after the original was copied.
        }
      }
      if (!mounted) return;
      final duplicate = files.length - added - failed;
      final status = [
        if (added > 0) '已导入 $added 份',
        if (duplicate > 0) '已有 $duplicate 份',
        if (failed > 0) '$failed 份导入失败，请重试',
      ];
      final notice = added > 0 ? await AccountBackup.firstImportNotice() : null;
      if (!mounted || !_canUseScope) return;
      AppToast.show(context, [status.join('，'), ?notice].join('\n'));
      _reload();
    } catch (_) {
      if (mounted) AppToast.show(context, '资料导入失败，请重新选择文件');
    } finally {
      if (ticketWrite != null) {
        try {
          await widget.store.clearWechatImport(await ticketWrite);
        } catch (_) {
          // An expired pending target is discarded on the next return.
        }
      }
      if (mounted) setState(() => _importing = false);
    }
  }

  Future<void> _importLink(KnowledgeBase base) async {
    if (!_canUseScope) return;
    final added = await _showEditor<bool>(
      context,
      routes: _routes,
      title: '网页/视频链接',
      action: '导入',
      url: true,
      preview: (raw) async {
        final uri = Uri.tryParse(raw);
        if (uri == null ||
            !{'http', 'https'}.contains(uri.scheme) ||
            uri.host.isEmpty ||
            uri.userInfo.isNotEmpty ||
            raw.length > 8192) {
          throw const FormatException('请输入有效的网页或视频链接');
        }
        try {
          final fetch =
              widget.fetchLink ??
              const WebArticleSourceService().fetchLearningLink;
          final result = await fetch(raw);
          return LearningMaterial(
            id: 0,
            kind: 'link',
            title: result.title,
            location: uri.toString(),
            siteName: result.siteName ?? uri.host,
            coverUrl: result.coverUrl,
            readableText: result.readableText,
          );
        } on WebArticleSourceException {
          return LearningMaterial(
            id: 0,
            kind: 'link',
            title: uri.host,
            location: uri.toString(),
            siteName: uri.host,
          );
        }
      },
      savePreview: (candidate) => widget.store.importMaterial(
        base.id,
        widget.store.linkIdentity(Uri.parse(candidate.location)),
        candidate,
      ),
    );
    if (!mounted || added == null) return;
    final notice = added ? await AccountBackup.firstImportNotice() : null;
    if (!mounted || !_canUseScope) return;
    AppToast.show(context, [added ? '链接已导入' : '这份资料已关联', ?notice].join('\n'));
    _reload();
  }

  Future<void> _associate(
    KnowledgeBase base,
    List<LearningMaterial> materials,
  ) async {
    if (!_canUseScope) return;
    final selected = await _routes.push<Set<int>>(
      context,
      MaterialPageRoute(
        builder: (_) => _MaterialChooser(
          store: widget.store,
          base: base,
          linked: materials.map((item) => item.id).toSet(),
        ),
      ),
    );
    if (selected == null || !_canUseScope) return;
    try {
      await widget.store.associateMaterials(base.id, selected);
      _reload();
    } catch (_) {
      if (mounted) AppToast.show(context, '资料关联失败，请重试');
    }
  }

  Future<void> _edit(KnowledgeBase base) async {
    if (!_canUseScope) return;
    final saved = await _showEditor<int>(
      context,
      routes: _routes,
      title: '编辑知识库',
      action: '保存',
      knowledge: true,
      base: base,
      save: (title, description, cover) async => widget.store.saveKnowledgeBase(
        id: base.id,
        title: title,
        description: description,
        coverPath: cover == null
            ? null
            : await widget.store.keepFile(File(cover), p.basename(cover)),
      ),
    );
    if (saved != null) _reload();
  }

  Future<void> _delete(KnowledgeBase base) async {
    if (_busy || !_canUseScope) return;
    final route = ModalRoute.of(context);
    final navigator = route?.navigator;
    if (route == null || navigator == null || !route.isCurrent) return;
    setState(() => _deleting = true);
    try {
      if (!await _confirmDeletion(context, _routes, [base.title]) ||
          !_canUseScope) {
        return;
      }
      await widget.store.deleteKnowledgeBase(base.id);
      if (mounted && route.isActive) {
        if (route.isCurrent) {
          navigator.pop();
        } else {
          navigator.removeRoute(route);
        }
      }
    } catch (_) {
      if (mounted && _canUseScope) AppToast.show(context, '知识库删除失败，请重试');
    } finally {
      if (mounted) setState(() => _deleting = false);
    }
  }

  Future<void> _addBook(KnowledgeBase base) async {
    if (_busy || !_canUseScope) return;
    setState(() => _importing = true);
    int? savedBookId;
    try {
      final action = await _routes.show(
        context,
        () => showBookAddSourceSheet(context),
      );
      if (action == null || !mounted || !_canUseScope) return;
      savedBookId = await runBookAddFlow(
        context,
        _bookLibrary,
        action,
        scopeIsCurrent: () => _canUseScope,
        presentRoute: _routes.show,
      );
      if (savedBookId == null || !_canUseScope) return;
      await widget.store.associateMaterials(base.id, [-savedBookId]);
      if (mounted && _canUseScope) AppToast.show(context, '书籍已加入知识库');
      _reload();
    } catch (_) {
      if (mounted && _canUseScope) {
        AppToast.show(
          context,
          savedBookId == null ? '添加书籍失败，请重试' : '书籍已保存，未能关联到知识库。可从「关联已有资料」重试。',
        );
      }
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  Widget _addMaterials(KnowledgeBase base, List<LearningMaterial> materials) =>
      MenuAnchor(
        alignmentOffset: const Offset(0, 2),
        consumeOutsideTap: true,
        style: MenuStyle(
          backgroundColor: const WidgetStatePropertyAll(Colors.white),
          surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
          elevation: const WidgetStatePropertyAll(5),
          shape: WidgetStatePropertyAll(_libraryMenuShape),
        ),
        menuChildren: [
          MenuItemButton(
            leadingIcon: bookEditorIcon('book', size: 19),
            onPressed: () => _addBook(base),
            child: const Text('添加书籍'),
          ),
          MenuItemButton(
            leadingIcon: _menuImage('home_attachment_file'),
            onPressed: () => _importFile(base, wechat: false),
            child: const Text('本地文件'),
          ),
          MenuItemButton(
            leadingIcon: _menuImage('home_attachment_wechat'),
            onPressed: () => _importFile(base, wechat: true),
            child: const Text('微信文件'),
          ),
          MenuItemButton(
            leadingIcon: bookEditorIcon('link', size: 19),
            onPressed: () => _importLink(base),
            child: const Text('网页/视频链接'),
          ),
          MenuItemButton(
            leadingIcon: bookEditorIcon('file-text', size: 19),
            onPressed: () => _associate(base, materials),
            child: const Text('关联已有资料'),
          ),
        ],
        builder: (context, controller, _) => FilledButton.icon(
          style: _libraryActionStyle(context, width: 108, height: 42),
          onPressed: _busy
              ? null
              : () {
                  if (controller.isOpen) {
                    controller.close();
                  } else {
                    controller.open();
                  }
                },
          icon: const Icon(Icons.add_rounded, size: 18),
          label: Text(_importing ? '正在导入…' : '添加资料'),
        ),
      );

  Widget _menuImage(String asset) => SvgPicture.asset(
    'assets/images/$asset.svg',
    width: 22,
    height: 22,
    excludeFromSemantics: true,
  );

  Widget _detailIntro(KnowledgeBase base, {required bool wide}) {
    final coverWidth = wide ? 122.0 : 70.0;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: coverWidth,
          height: coverWidth * 1.15,
          child: _Cover(path: base.coverPath, empty: base.materialCount == 0),
        ),
        SizedBox(width: wide ? 21 : 13),
        Expanded(
          child: Padding(
            padding: EdgeInsets.only(top: wide ? 10 : 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Semantics(
                  header: true,
                  child: Text(
                    base.title,
                    style: BookFlowTheme.heading.copyWith(
                      fontSize: wide ? 26 : 19,
                      height: 1.24,
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  '${base.materialCount} 份资料',
                  style: BookFlowTheme.body.copyWith(fontSize: wide ? 17 : 14),
                ),
                if (base.description.isNotEmpty) ...[
                  SizedBox(height: wide ? 9 : 5),
                  Text(
                    base.description,
                    style: BookFlowTheme.body.copyWith(
                      fontSize: wide ? 18 : 14,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _materialMenu(KnowledgeBase base, LearningMaterial item) =>
      PopupMenuButton<_MaterialAction>(
        enabled: !_busy,
        tooltip: '${item.title}的操作',
        icon: const Icon(Icons.more_horiz_rounded, color: BookFlowTheme.ink),
        color: Colors.white,
        surfaceTintColor: Colors.transparent,
        shape: _libraryMenuShape,
        position: PopupMenuPosition.under,
        constraints: BoxConstraints(
          minWidth: _wideLibrary(context) ? 208 : 154,
        ),
        onSelected: (action) {
          switch (action) {
            case _MaterialAction.readingTask:
              if (item.bookId case final id?) unawaited(_setReadingTask(id));
            case _MaterialAction.retry:
              _preparation.prepare(widget.store, item, retry: true);
            case _MaterialAction.remove:
              unawaited(_unlink(base, item));
          }
        },
        itemBuilder: (_) => [
          if (item.bookId != null && !item.unavailable)
            PopupMenuItem(
              value: _MaterialAction.readingTask,
              child: _materialMenuLabel('设为阅读任务'),
            ),
          if (_retryableMaterial(item))
            PopupMenuItem(
              value: _MaterialAction.retry,
              child: _materialMenuLabel('重试正文读取'),
            ),
          if ((item.bookId != null && !item.unavailable) ||
              _retryableMaterial(item))
            const PopupMenuDivider(height: 1),
          PopupMenuItem(
            value: _MaterialAction.remove,
            child: _materialMenuLabel('从知识库移除'),
          ),
        ],
      );

  Widget _materialMenuLabel(String text) => Text(
    text,
    style: _wideLibrary(context) ? const TextStyle(fontSize: 18) : null,
  );

  Future<void> _setReadingTask(int bookId) async {
    try {
      final added = await widget.store.setReadingTask(bookId);
      if (mounted) {
        AppToast.show(context, added ? '已设为阅读任务' : '已是阅读任务');
      }
    } catch (_) {
      if (mounted) AppToast.show(context, '设置阅读任务失败，请重试');
    }
  }

  Future<void> _unlink(KnowledgeBase base, LearningMaterial item) async {
    try {
      await widget.store.unlinkMaterial(base.id, item.id);
      _reload();
    } catch (_) {
      if (mounted) AppToast.show(context, '移除资料失败，请重试');
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: _data,
    builder: (context, snapshot) {
      final base = snapshot.data?.$1;
      final materials = snapshot.data?.$2 ?? const <LearningMaterial>[];
      final width = MediaQuery.sizeOf(context).width;
      final wide = width >= 600;
      final gutter = wide
          ? ((width - 664) / 2).clamp(22.0, double.infinity).toDouble()
          : 14.0;
      return PopScope(
        canPop: !_busy,
        child: Scaffold(
          backgroundColor: BookFlowTheme.canvas,
          appBar: AppBar(
            backgroundColor: BookFlowTheme.canvas,
            surfaceTintColor: Colors.transparent,
            foregroundColor: BookFlowTheme.ink,
            toolbarHeight: wide ? 76 : null,
            leadingWidth: gutter + 42,
            leading: Padding(
              padding: EdgeInsets.only(left: gutter - 8),
              child: const BackButton(),
            ),
            titleSpacing: 0,
            title: Text(
              '知识库',
              style: BookFlowTheme.pageTitle.copyWith(fontSize: wide ? 26 : 21),
            ),
            actionsPadding: EdgeInsets.only(right: gutter - 8),
            actions: [
              if (base != null)
                PopupMenuButton<String>(
                  enabled: !_busy,
                  tooltip: '知识库操作',
                  icon: const Icon(Icons.more_horiz_rounded),
                  position: PopupMenuPosition.under,
                  color: Colors.white,
                  surfaceTintColor: Colors.transparent,
                  shape: _libraryMenuShape,
                  onSelected: (action) =>
                      action == 'edit' ? _edit(base) : _delete(base),
                  itemBuilder: (_) => const [
                    PopupMenuItem(value: 'edit', child: Text('编辑知识库')),
                    PopupMenuItem(
                      value: 'delete',
                      child: Text(
                        '删除知识库',
                        style: TextStyle(color: BookFlowTheme.danger),
                      ),
                    ),
                  ],
                ),
            ],
          ),
          body: snapshot.hasError
              ? _Retry(onRetry: _reload)
              : base == null
              ? (snapshot.hasData
                    ? const Center(child: Text('知识库已删除'))
                    : const SizedBox.expand())
              : ListView.builder(
                  padding: EdgeInsets.fromLTRB(
                    gutter,
                    wide ? 27 : 16,
                    gutter,
                    28,
                  ),
                  itemCount: materials.isEmpty ? 2 : materials.length + 1,
                  itemBuilder: (_, index) {
                    if (index == 0) {
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _detailIntro(base, wide: wide),
                          SizedBox(height: wide ? 26 : 16),
                          const Divider(height: 1, color: _libraryDivider),
                          SizedBox(height: wide ? 16 : 8),
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  '资料',
                                  style: BookFlowTheme.heading.copyWith(
                                    fontSize: wide ? 24 : 18,
                                  ),
                                ),
                              ),
                              _addMaterials(base, materials),
                            ],
                          ),
                          const SizedBox(height: 6),
                        ],
                      );
                    }
                    if (materials.isEmpty) {
                      return const Padding(
                        padding: EdgeInsets.only(top: 56, bottom: 20),
                        child: Center(
                          child: Text('还没有资料', style: BookFlowTheme.body),
                        ),
                      );
                    }
                    final item = materials[index - 1];
                    return _MaterialRow(
                      item: item,
                      onTap: _busy
                          ? null
                          : () => _openMaterial(
                              context,
                              item,
                              widget.store,
                              _routes,
                              widget.canUseScope,
                              widget.onReadBook,
                            ),
                      trailing: _materialMenu(base, item),
                    );
                  },
                ),
        ),
      );
    },
  );
}

enum _MaterialAction { readingTask, retry, remove }

bool _wideLibrary(BuildContext context) =>
    MediaQuery.sizeOf(context).width >= 600;

ButtonStyle _libraryActionStyle(
  BuildContext context, {
  required double width,
  required double height,
}) {
  final style = bookEditorActionStyle(context, width: width, height: height);
  if (!_wideLibrary(context)) return style;
  return style.copyWith(
    textStyle: WidgetStatePropertyAll(
      Theme.of(context).textTheme.labelLarge?.copyWith(
        fontSize: 18,
        fontWeight: FontWeight.w500,
      ),
    ),
  );
}

double _libraryGutter(BuildContext context) => _wideLibrary(context) ? 23 : 14;

bool _retryableMaterial(LearningMaterial item) =>
    item.preparationError != null && item.preparationError != '此格式暂不支持正文检索';

class _MaterialChooser extends StatefulWidget {
  const _MaterialChooser({
    required this.store,
    required this.base,
    required this.linked,
  });
  final LearningSpaceStore store;
  final KnowledgeBase base;
  final Set<int> linked;

  @override
  State<_MaterialChooser> createState() => _MaterialChooserState();
}

class _MaterialChooserState extends State<_MaterialChooser>
    with WidgetsBindingObserver, BookEditorInputFocus {
  late Future<List<LearningMaterial>> _data = widget.store.materials();
  final _query = TextEditingController();
  final _focus = FocusNode();
  final _selected = <int>{};

  @override
  Iterable<(FocusNode, TextEditingController)> get editorInputs => [
    (_focus, _query),
  ];

  @override
  void dispose() {
    _query.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: BookFlowTheme.canvas,
    appBar: AppBar(
      backgroundColor: BookFlowTheme.canvas,
      surfaceTintColor: Colors.transparent,
      foregroundColor: BookFlowTheme.ink,
      titleSpacing: 0,
      toolbarHeight: math.max(
        64,
        MediaQuery.textScalerOf(context).scale(18) * 1.35 +
            MediaQuery.textScalerOf(context).scale(14) * 1.55 +
            12,
      ),
      title: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('关联已有资料', style: BookFlowTheme.heading),
          Text(
            widget.base.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: BookFlowTheme.body,
          ),
        ],
      ),
    ),
    body: FutureBuilder(
      future: _data,
      builder: (context, snapshot) {
        if (snapshot.hasError)
          return _Retry(
            onRetry: () {
              final next = widget.store.materials();
              setState(() {
                _data = next;
              });
            },
          );
        final term = _query.text.trim().toLowerCase();
        final items = snapshot.data
            ?.where((item) => item.title.toLowerCase().contains(term))
            .toList();
        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            _LibrarySearch(
              controller: _query,
              focusNode: _focus,
              onChanged: (_) => setState(() {}),
              hint: '搜索已保存的资料',
            ),
            const SizedBox(height: 12),
            if (items?.isEmpty == true) const ListTile(title: Text('没有找到资料')),
            for (final item in items ?? const <LearningMaterial>[])
              _MaterialRow(
                item: item,
                compact: true,
                onTap: widget.linked.contains(item.id)
                    ? null
                    : () => _select(item.id),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (widget.linked.contains(item.id))
                      const Text('已关联', style: BookFlowTheme.body),
                    Checkbox(
                      value:
                          widget.linked.contains(item.id) ||
                          _selected.contains(item.id),
                      activeColor: BookFlowTheme.ink,
                      onChanged: widget.linked.contains(item.id)
                          ? null
                          : (_) => _select(item.id),
                    ),
                  ],
                ),
              ),
          ],
        );
      },
    ),
    bottomNavigationBar: SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: FilledButton(
          style: bookEditorActionStyle(context, height: 44),
          onPressed: _selected.isEmpty
              ? null
              : () => Navigator.of(context).pop(_selected),
          child: Text('关联 ${_selected.length} 份资料'),
        ),
      ),
    ),
  );

  void _select(int id) {
    _focus.unfocus();
    setState(() {
      if (!_selected.add(id)) _selected.remove(id);
    });
  }
}

Future<bool> _confirmDeletion(
  BuildContext context,
  BookEditorRoutes routes,
  Iterable<String> names,
) async =>
    await routes.show<bool?>(
      context,
      () => showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: const Text('删除知识库'),
          content: Text('将删除「${names.join('、')}」及其关联。资料原件、其他知识库、学习任务和会话继续保留。'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialog, true),
              child: const Text('删除知识库'),
            ),
          ],
        ),
      ),
    ) ??
    false;

Future<void> _openMaterial(
  BuildContext context,
  LearningMaterial item,
  LearningSpaceStore store,
  BookEditorRoutes routes,
  bool Function() canUseScope,
  Future<void> Function(BuildContext, int) onReadBook,
) async {
  bool canOpen() => canUseScope() && ModalRoute.isCurrentOf(context) == true;
  if (!context.mounted || !canOpen()) return;
  FocusManager.instance.primaryFocus?.unfocus();
  try {
    await store.checkAccount();
    if (!context.mounted || !canOpen()) return;
    if (item.unavailable) throw StateError('原书已删除');
    if (item.bookId case final id?) {
      await onReadBook(context, id);
    } else if (item.kind == 'link') {
      final url = Uri.parse(item.location);
      if (item.readableText case final body? when body.isNotEmpty) {
        await routes.push<void>(
          context,
          MaterialPageRoute(
            builder: (_) => LearningTextPreview(
              title: item.title,
              text: body,
              sourceUrl: url,
            ),
          ),
        );
      } else if (!await launchUrl(url, mode: LaunchMode.externalApplication)) {
        throw StateError('open');
      }
    } else {
      final uri = item.location;
      if (!await File(uri).exists()) throw StateError('open');
      await store.checkAccount();
      if (!context.mounted || !canOpen()) return;
      switch (p.extension(item.title).toLowerCase()) {
        case '.pdf':
          await routes.push<void>(
            context,
            MaterialPageRoute(
              builder: (_) => PdfSourceReaderPage(path: uri, title: item.title),
            ),
          );
        case '.epub':
          await routes.push<void>(
            context,
            MaterialPageRoute(
              builder: (_) =>
                  EpubSourceReaderPage.attachment(path: uri, title: item.title),
            ),
          );
        default:
          if ((await OpenFilex.open(uri)).type != ResultType.done) {
            throw StateError('open');
          }
      }
    }
  } catch (_) {
    if (context.mounted && canOpen()) AppToast.show(context, '暂时无法打开这份资料');
  }
}

String _materialLabel(LearningMaterial item) {
  final extension = p.extension(item.title).replaceFirst('.', '').toUpperCase();
  return [
    switch (item.kind) {
      'book' => '书籍',
      'link' => '网页',
      _ => '文件',
    },
    if (item.unavailable)
      '原书已删除'
    else if (item.kind == 'book' && item.bookAuthors.isNotEmpty)
      item.bookAuthors.join('、'),
    if (item.kind == 'file' && extension.isNotEmpty) extension,
    if (item.kind == 'link' && item.readableText == null) '仅链接',
    if (_retryableMaterial(item)) item.preparationError!,
  ].join(' · ');
}

class _MaterialRow extends StatelessWidget {
  const _MaterialRow({
    required this.item,
    required this.onTap,
    required this.trailing,
    this.compact = false,
  });
  final LearningMaterial item;
  final VoidCallback? onTap;
  final Widget trailing;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final wide = !compact && _wideLibrary(context);
    return Column(
      children: [
        InkWell(
          onTap: onTap,
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: wide ? 7 : 4,
              vertical: wide ? 16 : 10,
            ),
            child: Row(
              children: [
                _MaterialIcon(
                  item: item,
                  width: wide ? 90 : 52,
                  height: wide ? 100 : 59,
                ),
                SizedBox(width: wide ? 19 : 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        item.title,
                        style: _materialTitle.copyWith(
                          fontSize: wide ? 22 : 15,
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 3),
                      Text(
                        _materialLabel(item),
                        style: BookFlowTheme.body.copyWith(
                          fontSize: wide ? 18 : 14,
                        ),
                      ),
                    ],
                  ),
                ),
                trailing,
              ],
            ),
          ),
        ),
        const Divider(height: 1, color: _libraryDivider),
      ],
    );
  }
}

class _MaterialIcon extends StatelessWidget {
  const _MaterialIcon({required this.item, this.width = 48, this.height = 58});
  final LearningMaterial item;
  final double width;
  final double height;

  @override
  Widget build(BuildContext context) {
    final book = item.bookPreview;
    final fallback = book != null
        ? BookCover(book: book, borderRadius: 5)
        : _typeMark();
    final path = item.kind == 'file' ? item.location : item.bookFile;
    final extension = p
        .extension(item.kind == 'file' ? item.title : path ?? '')
        .toLowerCase();
    Widget child = fallback;
    if (!item.unavailable &&
        path != null &&
        path.isNotEmpty &&
        (extension == '.pdf' || extension == '.epub')) {
      child = Image(
        image: ResizeImage(
          _FileCoverImage(path, extension.substring(1)),
          width: 270,
          height: 300,
          policy: ResizeImagePolicy.fit,
        ),
        fit: BoxFit.contain,
        excludeFromSemantics: true,
        frameBuilder: (_, child, frame, _) => frame == null ? fallback : child,
        errorBuilder: (_, _, _) => fallback,
      );
    }
    return SizedBox(
      width: width,
      height: height,
      child: ClipRRect(borderRadius: BorderRadius.circular(6), child: child),
    );
  }

  Widget _typeMark() {
    if (item.kind == 'file') {
      final format = p
          .extension(item.title)
          .replaceFirst('.', '')
          .toUpperCase();
      return Stack(
        fit: StackFit.expand,
        children: [
          SvgPicture.asset(
            'assets/images/home_attachment_document.svg',
            fit: BoxFit.contain,
            colorFilter: const ColorFilter.mode(
              Color(0xFFE9E9E9),
              BlendMode.srcIn,
            ),
          ),
          if (format.isNotEmpty && format.length <= 6)
            Align(
              alignment: const Alignment(0, .22),
              child: Text(
                format,
                style: const TextStyle(
                  color: BookFlowTheme.inkSecondary,
                  fontSize: 10,
                ),
              ),
            ),
        ],
      );
    }
    return ColoredBox(
      color: const Color(0xFFF2F2F2),
      child: Center(
        child: bookEditorIcon(item.kind == 'link' ? 'link' : 'book', size: 20),
      ),
    );
  }
}

typedef _FileCoverKey = ({
  String path,
  String format,
  DateTime modified,
  int size,
});

/// Use Flutter's image cache for both the import preview and saved files.
/// A picker can reuse its temporary file name for a different document.
class _FileCoverImage extends ImageProvider<_FileCoverKey> {
  const _FileCoverImage(this.path, this.format);

  final String path;
  final String format;

  @override
  Future<_FileCoverKey> obtainKey(ImageConfiguration configuration) async {
    final stat = await File(path).stat();
    return (
      path: path,
      format: format,
      modified: stat.modified,
      size: stat.size,
    );
  }

  // A long list can contain many large EPUB archives. Open one at a time.
  static Future<void> _pending = Future.value();

  @override
  ImageStreamCompleter loadImage(
    _FileCoverKey key,
    ImageDecoderCallback decode,
  ) {
    final codec = _pending.then((_) async {
      final cover = await readBookFileCover(key.path, key.format, maxEdge: 360);
      if (cover == null) throw const FormatException('文件没有可用封面');
      return decode(await ui.ImmutableBuffer.fromUint8List(cover.bytes));
    });
    _pending = codec.then<void>((_) {}, onError: (Object _) {});
    return MultiFrameImageStreamCompleter(codec: codec, scale: 1);
  }
}

class _Cover extends StatelessWidget {
  const _Cover({this.path, this.empty = false});
  final String? path;
  final bool empty;

  @override
  Widget build(BuildContext context) => AspectRatio(
    aspectRatio: 144 / 194,
    child: ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: path == null
          ? _defaultCover()
          : Image.file(
              File(path!),
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => _defaultCover(),
            ),
    ),
  );

  Widget _defaultCover() => SvgPicture.asset(
    empty
        ? 'assets/images/learning_knowledge_cover_empty.svg'
        : 'assets/images/learning_knowledge_cover.svg',
    fit: BoxFit.cover,
  );
}

class _Retry extends StatelessWidget {
  const _Retry({required this.onRetry});
  final VoidCallback onRetry;
  @override
  Widget build(BuildContext context) => Center(
    child: TextButton(onPressed: onRetry, child: const Text('暂时无法加载，点击重试')),
  );
}
