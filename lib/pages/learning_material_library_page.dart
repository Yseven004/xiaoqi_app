import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../features/capabilities/presentation/official_tool_scope.dart';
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
import '../services/database_service.dart';
import '../services/learning_space_store.dart';
import '../services/learning_material_preparation.dart';
import '../services/web_article_source_service.dart';
import '../widgets/app_toast.dart';
import '../widgets/book_add_flow.dart';
import '../widgets/book_editor_dialog.dart';
import '../widgets/book_cover.dart';
import '../widgets/book_file_cover_image.dart';
import '../widgets/learning_art.dart';
import '../widgets/learning_glyph.dart';
import '../widgets/learning_controls.dart';
import '../models/library_art.dart';
import '../widgets/book_pdf_import_sheet.dart';
import '../widgets/book_source_import.dart';
import '../widgets/learning_text_preview.dart';
import '../services/account_backup.dart';
import 'book_sources_page.dart';
part 'library_controls.dart';

Future<int?> showNewKnowledgeBase(
  BuildContext context,
  LearningSpaceStore store,
) => _showEditor<int>(
  context,
  title: '新建知识库',
  action: '创建',
  knowledge: true,
  store: store,
);

Future<T?> _showEditor<T>(
  BuildContext context, {
  required String title,
  required String action,
  LearningSpaceStore? store,
  int? taskId,
  int? categoryId,
  Future<LearningMaterial> Function(String)? preview,
  Future<T> Function(LearningMaterial)? savePreview,
  KnowledgeBase? base,
  bool knowledge = false,
  bool url = false,
  BookEditorRoutes? routes,
}) {
  final body = _LearningEditor<T>(
    routes: routes,
    title: title,
    action: action,
    store: store,
    taskId: taskId,
    categoryId: categoryId,
    preview: preview,
    savePreview: savePreview,
    base: base,
    knowledge: knowledge,
    url: url,
  );
  if (knowledge) {
    final route = MaterialPageRoute<T>(
      builder: (_) => LearningTheme(child: body),
    );
    return routes == null
        ? Navigator.of(context).push(route)
        : routes.push(context, route);
  }
  Future<T?> open() => showBookEditorDialog<T>(
    context: context,
    barrierColor: bookEditorBarrier,
    builder: (_) => LearningTheme(child: body),
  );
  return routes == null ? open() : routes.show(context, open);
}

class _LearningEditor<T> extends StatefulWidget {
  const _LearningEditor({
    required this.title,
    required this.action,
    this.store,
    this.taskId,
    this.categoryId,
    this.routes,
    this.preview,
    this.savePreview,
    required this.knowledge,
    required this.url,
    this.base,
  });

  final String title;
  final String action;
  final LearningSpaceStore? store;
  final BookEditorRoutes? routes;
  final int? taskId, categoryId;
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
  late String? _cover = widget.base?.coverPath;
  late LibraryArt _art = widget.base?.art ?? LibraryArt.match('');
  late int? categoryId = widget.base?.categoryId ?? widget.categoryId;
  bool chosen = false;
  late Future<Map<int, String>> categories = widget.store!.categories();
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
      final T result;
      if (candidate != null) {
        result = await widget.savePreview!(candidate);
      } else {
        final store = widget.store!;
        final file = _cover;
        final path = file == null || file == widget.base?.coverPath
            ? file
            : await store.keepFile(File(file), p.basename(file));
        result =
            (await store.saveKnowledgeBase(
                  id: widget.base?.id,
                  taskId: widget.taskId,
                  title: name,
                  description: _description.text,
                  coverPath: path,
                  art: _art,
                  categoryId: categoryId,
                  updateCategory: true,
                ))
                as T;
      }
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
    if (!widget.url) {
      if (widget.base == null && !chosen) {
        setState(() => _art = LibraryArt.match(_name.text));
      }
      return;
    }
    ++_previewRevision;
    if (_preview == null && !_previewing && _error == null) return;
    setState(() {
      _preview = null;
      _previewing = false;
      _error = null;
    });
  }

  Future<void> _changeCover({bool choosing = false}) async {
    FocusManager.instance.primaryFocus?.unfocus();
    Future<_ArtChoice?> open() =>
        _adjustArtwork(context, _art, _cover, choosing: choosing);
    final pick = await (widget.routes?.show(context, open) ?? open());
    if (mounted && pick != null) {
      setState(() {
        chosen = true;
        _art = pick.art;
        _cover = pick.path;
      });
    }
  }

  Future<void> _newCategory() async {
    FocusManager.instance.primaryFocus?.unfocus();
    Future<int?> open() => _editCategory(context, widget.store!);
    final id = await (widget.routes?.show(context, open) ?? open());
    if (mounted) {
      setState(() {
        categories = widget.store!.categories();
        if (id != null) categoryId = id;
      });
    }
  }

  Widget _categories() => FutureBuilder(
    future: categories,
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        return TextButton(
          onPressed: () =>
              setState(() => categories = widget.store!.categories()),
          child: const Text('重新加载分类'),
        );
      }
      final tablet = isLearningTablet(context);
      return Wrap(
        spacing: tablet ? 14 : 10,
        runSpacing: tablet ? 14 : 9,
        children: [
          for (final entry in <int?, String>{
            null: '未分类',
            ...?snapshot.data,
          }.entries)
            Semantics(
              button: true,
              selected: entry.key == categoryId,
              child: InkWell(
                onTap: _saving
                    ? null
                    : () => setState(() => categoryId = entry.key),
                child: Container(
                  padding: EdgeInsets.symmetric(
                    vertical: tablet ? 12 : 7,
                    horizontal: tablet ? 22 : 14,
                  ),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(5),
                    color: entry.key == categoryId
                        ? Colors.white
                        : const Color(0xfff3f3f3),
                    border: Border.all(
                      color: entry.key == categoryId
                          ? Colors.black
                          : Colors.transparent,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (entry.key == categoryId) ...[
                        const LearningGlyph(Mark.check),
                        const SizedBox(width: 5),
                      ],
                      Flexible(
                        child: Text(
                          entry.value,
                          style: TextStyle(
                            fontSize: tablet ? 16 : 14,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      );
    },
  );
  Widget _baseForm(BuildContext context) {
    final isNew = widget.base == null;
    final tablet = isLearningTablet(context);
    final inset = learningInset(context);
    final size = MediaQuery.sizeOf(context);
    final portrait = size.height >= size.width;
    Widget field(bool intro) {
      final focus = intro ? _descriptionFocus : _nameFocus;
      return TextField(
        key: intro ? null : const ValueKey('learning-editor-name'),
        controller: intro ? _description : _name,
        focusNode: focus,
        enabled: !_saving,
        onTapOutside: (_) => focus.unfocus(),
        maxLength: intro ? 500 : 100,
        maxLines: intro ? null : 1,
        style: TextStyle(
          fontWeight: intro ? FontWeight.w400 : FontWeight.w600,
          fontSize: tablet ? 16 : 14.5,
        ),
        onChanged: intro ? null : _handleNameChange,
        decoration: InputDecoration(
          counterText: '',
          isDense: true,
          hintText: intro ? '添加简介' : '输入名称',
          errorText: intro ? null : _error,
          contentPadding: const EdgeInsets.only(top: 7, bottom: 13),
          enabledBorder: const UnderlineInputBorder(
            borderSide: BorderSide(color: _libraryDivider),
          ),
        ),
      );
    }

    return PopScope(
      canPop: !_saving,
      child: Scaffold(
        backgroundColor: Colors.white,
        appBar: AppBar(
          backgroundColor: Colors.white,
          surfaceTintColor: Colors.transparent,
          leading: Padding(
            padding: EdgeInsets.only(left: tablet ? 22 : 0),
            child: const LearningBack(),
          ),
          leadingWidth: tablet ? 70 : 50,
          toolbarHeight: tablet ? 80 : LearningPhone.toolbar,
          actionsPadding: EdgeInsets.only(right: inset),
          titleSpacing: 0,
          title: Text(
            widget.title,
            style: TextStyle(
              fontSize: tablet ? 21 : LearningPhone.title,
              fontWeight: FontWeight.bold,
            ),
          ),
          actions: [
            LearningAction(
              _saving ? '保存中…' : widget.action,
              _saving ? null : _save,
            ),
            SizedBox(width: tablet ? 12 : 18),
          ],
        ),
        body: SafeArea(
          top: false,
          child: Center(
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: tablet ? 920 : 560),
              child: ListView(
                padding: EdgeInsets.fromLTRB(
                  27 + inset,
                  tablet && portrait ? 46 : 22,
                  27 + inset,
                  48,
                ),
                children: [
                  Center(
                    child: Semantics(
                      button: true,
                      label: '调整封面',
                      child: InkWell(
                        onTap: _saving ? null : _changeCover,
                        child: SizedBox(
                          width: tablet
                              ? math.min(
                                  size.shortestSide * (portrait ? .57 : .4),
                                  520,
                                )
                              : 224,
                          child: BoundCover(_art, path: _cover),
                        ),
                      ),
                    ),
                  ),
                  Center(
                    child: TextButton.icon(
                      onPressed: _saving
                          ? null
                          : () => _changeCover(choosing: true),
                      icon: const LearningGlyph(Mark.image),
                      label: Text(
                        '更换封面',
                        style: TextStyle(
                          fontSize: tablet ? 16 : 14,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ),
                  SizedBox(height: tablet && portrait ? 32 : 16),
                  const _EditorLabel('名称'),
                  field(false),
                  SizedBox(height: tablet ? 26 : 18),
                  _EditorLabel(isNew ? '简介（选填）' : '简介'),
                  field(true),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          '分类',
                          style: TextStyle(fontSize: tablet ? 16 : 14),
                        ),
                      ),
                      TextButton.icon(
                        onPressed: _saving ? null : _newCategory,
                        icon: LearningGlyph(Mark.plus, size: tablet ? 16 : 13),
                        label: Text(
                          '新建分类',
                          style: TextStyle(fontSize: tablet ? 16 : 13),
                        ),
                      ),
                    ],
                  ),
                  _categories(),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.knowledge) return _baseForm(context);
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
      ],
    );
    return PopScope(
      canPop: !_saving,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) ++_previewRevision;
      },
      child: BookEditorDialog(
        width: widget.url ? 480 : 360,
        title: widget.title,
        alignment: Alignment.center,
        onClose: close,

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
        child: fields,
      ),
    );
  }
}

const _libraryDivider = Color(0xFFE9E9E9);
const _materialTitle = TextStyle(
  color: BookFlowTheme.ink,
  fontSize: 14,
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

class _KnowledgeCount extends StatelessWidget {
  const _KnowledgeCount(this.count);

  final int count;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Flexible(
        child: Text(
          '$count 份资料',
          maxLines: 1,
          style: BookFlowTheme.caption.copyWith(
            fontSize: isLearningTablet(context) ? 15 : null,
            color: BookFlowTheme.inkSecondary,
          ),
        ),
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
    child: Text(
      text,
      style: TextStyle(
        color: BookFlowTheme.ink,
        fontSize: isLearningTablet(context) ? 16 : null,
      ),
    ),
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
          TextButton(onPressed: onCancel, child: const Text('取消')),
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
    this.selectingBook = false,
    required this.onReadBook,
    this.fetchLink,
  });

  final LearningTask? task;
  final int? initialBaseId;
  final bool selectingBook;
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
  bool _grid = true;
  bool _searching = false;
  int? _category;
  Map<int, String> _categories = {};
  bool _viewWasChosen = false;
  bool _ascending = false;
  bool _nonempty = false;
  bool _selecting = false;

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

  Future<List<KnowledgeBase>> _load() async {
    final store = await _store;
    final data = await store.knowledgeBases();
    final categories = await store.categories();
    if (_ownerScope == store.scope) {
      _categories = categories;
      if (_category != 0 && !categories.containsKey(_category)) {
        _category = null;
      }
    }
    return data;
  }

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
        defaultViewMode: BookLibraryViewMode.grid,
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
    _category = null;
    _categories = {};
    _searching = false;
    _grid = true;
    _viewWasChosen = false;
    if (widget.task == null) unawaited(_restoreViewMode());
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
            selectingBook: widget.selectingBook,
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
        store: store,
        taskId: widget.task?.id,
        categoryId: _category == 0 ? null : _category,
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
  Widget build(BuildContext context) =>
      LearningTheme(child: Builder(builder: _library));
  Widget _library(BuildContext context) {
    final tablet = isLearningTablet(context);
    final inset = learningInset(context);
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
    return FutureBuilder(
      future: _data,
      builder: (context, snapshot) {
        final all = snapshot.data ?? const <KnowledgeBase>[];
        final query = _query.text.trim().toLowerCase();
        final bases = all
            .where(
              (b) =>
                  (_category == null || (b.categoryId ?? 0) == _category) &&
                  (!_nonempty || b.materialCount > 0) &&
                  ('${b.title} ${b.description}').toLowerCase().contains(query),
            )
            .toList();
        if (_ascending) bases.sort((a, b) => a.title.compareTo(b.title));
        return Scaffold(
          backgroundColor: Colors.white,
          appBar: AppBar(
            backgroundColor: BookFlowTheme.canvas,
            surfaceTintColor: Colors.transparent,
            foregroundColor: BookFlowTheme.ink,
            toolbarHeight: tablet ? 80 : LearningPhone.toolbar,
            actionsPadding: EdgeInsets.only(right: inset),
            automaticallyImplyLeading: false,
            leadingWidth: _searching
                ? 0
                : (tablet ? 70 : LearningPhone.leading),
            leading: _searching
                ? null
                : Padding(
                    padding: EdgeInsets.only(left: tablet ? 22 : 0),
                    child: const LearningBack(),
                  ),
            titleSpacing: _searching ? 18 + inset : 0,
            title: _searching
                ? LearningSearch(
                    controller: _query,
                    focusNode: _focus,
                    onChanged: (_) => setState(() {}),
                    hint: '搜索知识库',
                  )
                : _selecting
                ? Text('已选 ${_selected.length} 项')
                : Text(
                    widget.selectingBook
                        ? '先选知识库'
                        : widget.task?.knowledgeBaseId != null
                        ? '切换知识库'
                        : widget.task == null
                        ? '知识库'
                        : '关联知识库',
                    style: BookFlowTheme.pageTitle.copyWith(
                      fontSize: tablet ? 21 : LearningPhone.title,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
            actions: [
              if (_selecting) ...[
                IconButton(
                  tooltip: '删除所选',
                  onPressed: _selected.isEmpty
                      ? null
                      : () => _deleteSelection(all),
                  icon: const Icon(Icons.delete_outline),
                ),
                TextButton(
                  onPressed: () => setState(() {
                    _selecting = false;
                    _selected.clear();
                  }),
                  child: const Text('取消'),
                ),
              ] else if (all.isNotEmpty) ...[
                IconButton(
                  tooltip: _searching ? '结束搜索' : '搜索知识库',
                  onPressed: () {
                    setState(() {
                      _searching = !_searching;
                      _query.clear();
                    });
                    if (_searching) {
                      WidgetsBinding.instance.addPostFrameCallback((_) {
                        if (mounted && _searching) _focus.requestFocus();
                      });
                    }
                  },
                  icon: LearningGlyph(_searching ? Mark.close : Mark.search),
                ),
                if (!_searching)
                  IconButton(
                    tooltip: '新建知识库',
                    onPressed: _create,
                    icon: const LearningGlyph(Mark.plus),
                  ),
                const SizedBox(width: 9),
              ],
            ],
          ),
          body: snapshot.hasError
              ? _Retry(onRetry: _reload)
              : !snapshot.hasData
              ? const SizedBox.expand()
              : all.isEmpty
              ? _LibraryEmpty(_create)
              : SafeArea(
                  top: false,
                  child: LearningInset(
                    child: CustomScrollView(
                      slivers: [
                        if (!_selecting)
                          SliverToBoxAdapter(child: _libraryTools(all)),
                        if (widget.task == null)
                          const SliverToBoxAdapter(
                            child: UiExtensionSlot(slot: 'workspace.panel'),
                          ),
                        if (bases.isEmpty)
                          SliverFillRemaining(
                            hasScrollBody: false,
                            child: Center(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Text('没有找到知识库'),
                                  TextButton(
                                    onPressed: () => setState(() {
                                      _query.clear();
                                      _nonempty = false;
                                      _category = null;
                                    }),
                                    child: const Text('清除筛选'),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        SliverPadding(
                          padding: EdgeInsets.fromLTRB(
                            21,
                            _grid ? (tablet ? 24 : 13) : (tablet ? 18 : 8),
                            21,
                            24,
                          ),
                          sliver: _grid
                              ? SliverLayoutBuilder(
                                  builder: (context, size) =>
                                      SliverGrid.builder(
                                        gridDelegate: _shelfGridDelegate(
                                          context,
                                          size.crossAxisExtent,
                                        ),
                                        itemCount: bases.length,
                                        itemBuilder: (_, i) =>
                                            _gridCard(bases[i]),
                                      ),
                                )
                              : SliverList.builder(
                                  itemCount: bases.length,
                                  itemBuilder: (_, i) => _listRow(bases[i]),
                                ),
                        ),
                      ],
                    ),
                  ),
                ),
        );
      },
    );
  }

  Widget _libraryTools(List<KnowledgeBase> all) {
    final tablet = isLearningTablet(context);
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: tablet ? 6 : 12),
      child: Row(
        children: [
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final item in <int?, String>{
                    null: '全部',
                    ..._categories,
                    0: '未分类',
                  }.entries)
                    Semantics(
                      selected: item.key == _category,
                      button: true,
                      child: InkWell(
                        onTap: () => setState(() => _category = item.key),
                        child: Container(
                          padding: EdgeInsets.symmetric(
                            vertical: tablet ? 12 : 6,
                          ),
                          margin: EdgeInsets.symmetric(
                            horizontal: tablet ? 15 : 9,
                          ),
                          decoration: BoxDecoration(
                            border: Border(
                              bottom: BorderSide(
                                width: 2,
                                color: _category == item.key
                                    ? BookFlowTheme.ink
                                    : Colors.transparent,
                              ),
                            ),
                          ),
                          child: Text(
                            item.value,
                            style: TextStyle(
                              fontSize: tablet ? 19 : 13,
                              fontWeight: _category == item.key
                                  ? FontWeight.w700
                                  : FontWeight.w400,
                              color: _category == item.key
                                  ? BookFlowTheme.ink
                                  : BookFlowTheme.inkSecondary,
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          PopupMenuButton<String>(
            tooltip: '筛选',
            constraints: BoxConstraints(
              minWidth: tablet ? 248 : 224,
              maxWidth: 300,
            ),
            color: Colors.white,

            onOpened: _focus.unfocus,
            onSelected: (option) async {
              switch (option) {
                case 'grid':
                  await _changeViewMode(BookLibraryViewMode.grid);
                case 'list':
                  await _changeViewMode(BookLibraryViewMode.learningList);
                case 'sort':
                  setState(() => _ascending = !_ascending);
                case 'filter':
                  setState(() => _nonempty = !_nonempty);
                case 'select':
                  setState(() {
                    _searching = false;
                    _selecting = true;
                    _selected.clear();
                  });
                case 'categories':
                  final store = await _store;
                  if (!mounted || !_canUseScope()) return;
                  await _routes.show(
                    context,
                    () => showLearningDialog<void>(
                      context: context,
                      builder: (_) => _CategoryManager(store, _categories, all),
                    ),
                  );
                  if (mounted) _reload();
              }
            },
            itemBuilder: (_) => [
              for (final (value, label, checked) in [
                ('grid', '封面网格', _grid),
                ('list', '紧凑列表', !_grid),
                ('filter', '只显示有资料的知识库', _nonempty),
              ]) ...[
                if (value == 'filter') const PopupMenuDivider(height: 9),
                learningMenuChoice(
                  value: value,
                  checked: checked,
                  child: Text(label),
                ),
              ],
              const PopupMenuDivider(height: 9),
              for (final (value, label, icon) in [
                (
                  'sort',
                  _ascending ? '按创建时间排序' : '按名称排序',
                  const LearningGlyph(Mark.order),
                ),
                ('categories', '管理分类', const LearningGlyph(Mark.tag, size: 17)),
                (
                  'select',
                  '多选编辑',
                  const Icon(Icons.checklist_rounded, size: 19),
                ),
              ])
                PopupMenuItem(
                  value: value,
                  child: ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: SizedBox.square(
                      dimension: 24,
                      child: Center(child: icon),
                    ),
                    title: Text(
                      label,
                      style: PopupMenuTheme.of(context).textStyle,
                    ),
                  ),
                ),
            ],
            child: SizedBox(
              height: 48,
              child: Row(
                children: [
                  LearningGlyph(Mark.filter, color: BookFlowTheme.inkSecondary),
                  SizedBox(width: 6),
                  Text(
                    '筛选',
                    style: TextStyle(
                      fontSize: tablet ? 16 : 13,
                      color: BookFlowTheme.inkSecondary,
                    ),
                  ),
                  SizedBox(width: 6),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _listRow(KnowledgeBase base) {
    final tablet = isLearningTablet(context);
    return Column(
      children: [
        InkWell(
          onTap: () => _selecting ? _toggle(base.id) : _openBase(base.id),
          child: Padding(
            padding: EdgeInsets.symmetric(vertical: tablet ? 10 : 5),
            child: Row(
              children: [
                SizedBox(
                  width: tablet ? 132 : 69,
                  height: tablet ? 82 : 43,
                  child: BoundCover(
                    base.art,
                    path: base.coverPath,
                    compact: true,
                  ),
                ),
                SizedBox(width: tablet ? 16 : 10),
                Expanded(
                  child: Text(
                    base.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: tablet
                        ? _materialTitle.copyWith(fontSize: 18, height: 1.35)
                        : _materialTitle,
                  ),
                ),
                const SizedBox(width: 4),
                Text(
                  '${base.materialCount} 份资料',
                  style: TextStyle(
                    fontSize: tablet ? 15 : 12,
                    color: BookFlowTheme.inkSecondary,
                  ),
                ),
                const SizedBox(width: 10),
                if (_selecting)
                  Checkbox(
                    value: _selected.contains(base.id),
                    onChanged: (_) => _toggle(base.id),
                  )
                else
                  LearningGlyph(
                    Mark.right,
                    size: tablet ? 17 : 12,
                    color: BookFlowTheme.inkSecondary,
                  ),
              ],
            ),
          ),
        ),
        const Divider(height: .5, thickness: .5, color: _libraryDivider),
      ],
    );
  }

  Widget _gridCard(KnowledgeBase base) {
    final tablet = isLearningTablet(context);
    return InkWell(
      borderRadius: BorderRadius.circular(9),
      onTap: () => _selecting ? _toggle(base.id) : _openBase(base.id),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Stack(
            children: [
              BoundCover(base.art, path: base.coverPath),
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
          SizedBox(height: tablet ? 10 : 6),
          Text(
            base.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: tablet
                ? _materialTitle.copyWith(fontSize: 18, height: 1.35)
                : _materialTitle,
          ),
          SizedBox(height: tablet ? 4 : 2),
          _KnowledgeCount(base.materialCount),
        ],
      ),
    );
  }

  int _shelfColumns(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    return size.shortestSide >= 600 && size.width > size.height ? 3 : 2;
  }

  SliverGridDelegate _shelfGridDelegate(BuildContext context, double width) {
    final columns = _shelfColumns(context);
    final tablet = isLearningTablet(context);
    final gap = tablet ? (columns == 3 ? 28.0 : 36.0) : 20.0;
    final coverWidth = (width - (columns - 1) * gap) / columns;
    final textScaler = MediaQuery.textScalerOf(context);
    final caption = tablet
        ? (textScaler.scale(18) + textScaler.scale(15)) * 1.45
        : (textScaler.scale(15) + textScaler.scale(13)) * 1.45;
    return SliverGridDelegateWithFixedCrossAxisCount(
      crossAxisCount: columns,
      crossAxisSpacing: gap,
      mainAxisSpacing: tablet ? 27 : 9,
      mainAxisExtent: coverWidth / 1.42 + caption + (tablet ? 16 : 10),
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
        !_canUseScope()) {
      return;
    }
    try {
      final store = await _store;
      for (final base in selected) {
        await store.deleteKnowledgeBase(base.id);
      }
      if (mounted) {
        setState(() {
          _selecting = false;
          _selected.clear();
        });
      }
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
    required this.selectingBook,
    required this.onReadBook,
    required this.fetchLink,
  });
  final LearningSpaceStore store;
  final int id;
  final BookEditorRoutes routes;
  final bool Function() canUseScope;
  final bool selectingBook;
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
            builder: (dialog) => LearningTheme(
              child: BookEditorDialog(
                width: 370,
                title: '导入新资料',
                alignment: Alignment.center,
                onClose: () => Navigator.pop(dialog),
                footer: Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: _EditorActions(
                    onCancel: () => Navigator.pop(dialog),
                    onConfirm: () => Navigator.pop(dialog, true),
                    label: '导入',
                  ),
                ),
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
          )) {
            added++;
          }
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
        builder: (_) => LearningTheme(
          child: _MaterialChooser(
            store: widget.store,
            base: base,
            linked: materials.map((item) => item.id).toSet(),
          ),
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
      store: widget.store,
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
    if (!OfficialToolScope.canUse(context, readingPluginId)) return;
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

  late String _type = widget.selectingBook ? 'book' : '';
  Future<void> _add(
    KnowledgeBase base,
    List<LearningMaterial> materials,
  ) async {
    final pick = await _routes.show<int?>(
      context,
      () => _pickMaterialSource(context),
    );
    if (!_canUseScope || pick == null || _busy) return;
    setState(() => _type = '');
    switch (pick) {
      case 0:
        await _addBook(base);
      case 1:
        await _importFile(base, wechat: false);
      case 2:
        await _importFile(base, wechat: true);
      case 3:
        await _importLink(base);
      case 4:
        await _associate(base, materials);
    }
  }

  Future<void> _adjustBanner(KnowledgeBase base) async {
    final result = await _routes.show<_ArtChoice?>(
      context,
      () => _adjustArtwork(context, base.art, base.coverPath, banner: true),
    );
    if (!_canUseScope || result == null) return;
    try {
      await widget.store.saveBanner(base, result.art.banner);
      _reload();
    } catch (_) {
      if (mounted) AppToast.show(context, '横幅保存失败，请重试');
    }
  }

  Widget _detailIntro(KnowledgeBase base, {required bool wide}) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Semantics(
        button: true,
        label: '调整横幅',
        child: GestureDetector(
          onTap: _busy ? null : () => _adjustBanner(base),
          child: BoundCover(base.art, path: base.coverPath, banner: true),
        ),
      ),
      Padding(
        padding: EdgeInsets.fromLTRB(9, wide ? 16 : 8, 8, 0),
        child: Text(
          base.title,
          style: BookFlowTheme.heading.copyWith(fontSize: 21),
        ),
      ),
      if (base.description.trim().isNotEmpty)
        Padding(
          padding: const EdgeInsets.fromLTRB(9, 4, 8, 0),
          child: Text(
            base.description,
            style: BookFlowTheme.body.copyWith(fontSize: wide ? 16 : 12),
          ),
        ),
    ],
  );
  Widget _types(List<LearningMaterial> all) => SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    child: Row(
      children: [
        for (final item in const {
          '': '全部',
          'book': '书籍',
          'file': '文件',
          'link': '链接',
        }.entries)
          Semantics(
            selected: item.key == _type,
            child: InkWell(
              onTap: () => setState(() => _type = item.key),
              child: Container(
                margin: EdgeInsets.only(
                  right: isLearningTablet(context) ? 28 : 18,
                ),
                padding: EdgeInsets.symmetric(
                  vertical: isLearningTablet(context) ? 12 : 5,
                ),
                decoration: BoxDecoration(
                  border: Border(
                    bottom: BorderSide(
                      width: 2,
                      color: _type == item.key
                          ? BookFlowTheme.ink
                          : Colors.transparent,
                    ),
                  ),
                ),
                child: Text(
                  '${item.value} ${item.key.isEmpty ? all.length : all.where((m) => m.kind == item.key).length}',
                  style: TextStyle(
                    fontSize: isLearningTablet(context) ? 19 : 13,
                    color: _type == item.key
                        ? BookFlowTheme.ink
                        : BookFlowTheme.inkSecondary,
                    fontWeight: _type == item.key
                        ? FontWeight.bold
                        : FontWeight.normal,
                  ),
                ),
              ),
            ),
          ),
      ],
    ),
  );

  Widget _materialMenu(KnowledgeBase base, LearningMaterial item) =>
      PopupMenuButton<_MaterialAction>(
        enabled: !_busy,
        tooltip: '${item.title}的操作',
        padding: EdgeInsets.zero,
        color: Colors.white,
        surfaceTintColor: Colors.transparent,
        constraints: learningMenuBounds,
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
          if (item.bookId != null &&
              !item.unavailable &&
              OfficialToolScope.allows(context, readingPluginId))
            PopupMenuItem(
              value: _MaterialAction.readingTask,
              child: Text('设为阅读任务'),
            ),
          if (_retryableMaterial(item))
            PopupMenuItem(value: _MaterialAction.retry, child: Text('重试正文读取')),
          if ((item.bookId != null &&
                  !item.unavailable &&
                  OfficialToolScope.allows(context, readingPluginId)) ||
              _retryableMaterial(item))
            const PopupMenuDivider(height: 1),
          PopupMenuItem(value: _MaterialAction.remove, child: Text('从知识库移除')),
        ],
        child: const SizedBox(
          width: 44,
          height: 48,
          child: Center(child: LearningGlyph(Mark.more)),
        ),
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
  Widget build(BuildContext context) =>
      LearningTheme(child: Builder(builder: _detail));
  Widget _detail(BuildContext context) => FutureBuilder(
    future: _data,
    builder: (context, snapshot) {
      final base = snapshot.data?.$1;
      final materials = snapshot.data?.$2 ?? const <LearningMaterial>[];
      final filtered = _type.isEmpty
          ? materials
          : materials.where((item) => item.kind == _type).toList();
      final wide = isLearningTablet(context);
      final inset = learningInset(context);
      final gutter = wide ? inset + 10 : 10.0;
      return PopScope(
        canPop: !_busy,
        child: Scaffold(
          backgroundColor: BookFlowTheme.canvas,
          appBar: AppBar(
            backgroundColor: BookFlowTheme.canvas,
            surfaceTintColor: Colors.transparent,
            foregroundColor: BookFlowTheme.ink,
            toolbarHeight: wide ? 74 : 54,
            leadingWidth: 52 + inset * 2,
            leading: const LearningBack(),
            titleSpacing: 0,
            title: widget.selectingBook
                ? const Text('选择一本书', style: BookFlowTheme.pageTitle)
                : null,
            actionsPadding: EdgeInsets.only(right: 10 + inset),
            actions: [
              if (base != null)
                PopupMenuButton<String>(
                  enabled: !_busy,
                  tooltip: '知识库操作',
                  constraints: learningMenuBounds,
                  padding: EdgeInsets.zero,
                  icon: const LearningGlyph(Mark.more),
                  color: Colors.white,
                  surfaceTintColor: Colors.transparent,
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
              : Padding(
                  padding: EdgeInsets.symmetric(horizontal: gutter),
                  child: CustomScrollView(
                    slivers: [
                      SliverToBoxAdapter(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            _detailIntro(base, wide: wide),
                            SizedBox(height: wide ? 18 : 11),
                            const Divider(
                              height: .5,
                              indent: 9,
                              endIndent: 9,
                              color: _libraryDivider,
                            ),
                            if (materials.isNotEmpty)
                              Padding(
                                padding: const EdgeInsets.only(
                                  left: 9,
                                  right: 4,
                                ),
                                child: Row(
                                  children: [
                                    Expanded(child: _types(materials)),
                                    const SizedBox(width: 5),
                                    LearningAction(
                                      _importing ? '正在导入…' : '添加资料',
                                      _busy
                                          ? null
                                          : () => _add(base, materials),
                                      plus: true,
                                    ),
                                  ],
                                ),
                              ),
                          ],
                        ),
                      ),
                      if (materials.isEmpty)
                        SliverLayoutBuilder(
                          builder: (context, constraints) => SliverToBoxAdapter(
                            child: _LibraryEmpty(
                              _busy ? null : () => _add(base, materials),
                              materials: true,
                              availableHeight:
                                  constraints.viewportMainAxisExtent -
                                  constraints.precedingScrollExtent,
                            ),
                          ),
                        )
                      else
                        SliverList.builder(
                          itemCount: filtered.isEmpty ? 1 : filtered.length,
                          itemBuilder: (_, index) {
                            if (filtered.isEmpty) {
                              return Center(
                                child: TextButton(
                                  onPressed: () => setState(() => _type = ''),
                                  child: const Text('暂无此类资料，查看全部'),
                                ),
                              );
                            }
                            final item = filtered[index];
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
                      const SliverToBoxAdapter(child: SizedBox(height: 28)),
                    ],
                  ),
                ),
        ),
      );
    },
  );
}

enum _MaterialAction { readingTask, retry, remove }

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
        if (snapshot.hasError) {
          return _Retry(
            onRetry: () {
              final next = widget.store.materials();
              setState(() {
                _data = next;
              });
            },
          );
        }
        final term = _query.text.trim().toLowerCase();
        final items = snapshot.data
            ?.where((item) => item.title.toLowerCase().contains(term))
            .toList();
        return LearningInset(
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              LearningSearch(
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
          ),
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
      () => showLearningDialog<bool>(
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
  if (item.kind == 'book' && !item.unavailable && item.bookAuthors.isNotEmpty) {
    return item.bookAuthors.join('、');
  }
  final extension = p.extension(item.title).replaceFirst('.', '').toUpperCase();
  return [
    switch (item.kind) {
      'book' => '书籍',
      'link' => '网页',
      _ => '文件',
    },
    if (item.unavailable) '原书已删除',
    if (item.kind == 'file' && extension.isNotEmpty) extension,
    if (item.kind == 'link' &&
        (item.siteName ?? Uri.tryParse(item.location)?.host ?? '').isNotEmpty)
      item.siteName ?? Uri.parse(item.location).host,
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
    final wide = !compact && isLearningTablet(context);
    return Column(
      children: [
        InkWell(
          onTap: onTap,
          child: Padding(
            padding: EdgeInsets.only(
              left: 9,
              top: wide ? 12 : 4,
              bottom: wide ? 12 : 4,
            ),
            child: Row(
              children: [
                SizedBox(
                  width: wide ? 100 : 60,
                  child: Center(
                    child: _MaterialIcon(
                      item: item,
                      width: item.kind == 'book'
                          ? (wide ? 72 : 42)
                          : (wide ? 100 : 60),
                      height: item.kind == 'book'
                          ? (wide ? 101 : 54)
                          : (wide ? 76 : 46),
                    ),
                  ),
                ),
                SizedBox(width: wide ? 16 : 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        item.title,
                        style: _materialTitle.copyWith(
                          fontSize: wide ? 18 : 14,
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 3),
                      Text(
                        _materialLabel(item),
                        style: BookFlowTheme.body.copyWith(
                          fontSize: wide ? 15 : 11.5,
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
        Divider(
          indent: wide ? 125 : 79,
          height: .5,
          thickness: .5,
          color: _libraryDivider,
        ),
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
    if (item.kind == 'link' &&
        item.coverUrl != null &&
        Uri.tryParse(item.coverUrl!)?.scheme == 'https') {
      child = Image.network(
        item.coverUrl!,
        fit: BoxFit.cover,
        cacheWidth: 270,
        excludeFromSemantics: true,
        errorBuilder: (_, _, _) => fallback,
      );
    } else if (item.kind == 'file' &&
        const {'.png', '.jpg', '.jpeg', '.webp', '.gif'}.contains(extension)) {
      child = Image.file(
        File(item.location),
        fit: BoxFit.cover,
        cacheWidth: 270,
        excludeFromSemantics: true,
        errorBuilder: (_, _, _) => fallback,
      );
    }
    if (!item.unavailable &&
        path != null &&
        path.isNotEmpty &&
        (extension == '.pdf' || extension == '.epub')) {
      child = Image(
        image: bookFileCoverImage(path, extension.substring(1)),
        fit: BoxFit.contain,
        excludeFromSemantics: true,
        frameBuilder: (_, child, frame, _) => frame == null ? fallback : child,
        errorBuilder: (_, _, _) => fallback,
      );
    }
    if (item.kind == 'book') {
      return Container(
        width: width,
        height: height,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(4),
          boxShadow: const [
            BoxShadow(
              blurRadius: 6,
              offset: Offset(0, 3),
              color: Color(0x24000000),
            ),
          ],
        ),
        child: ClipRRect(borderRadius: BorderRadius.circular(4), child: child),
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

class _Retry extends StatelessWidget {
  const _Retry({required this.onRetry});
  final VoidCallback onRetry;
  @override
  Widget build(BuildContext context) => Center(
    child: TextButton(onPressed: onRetry, child: const Text('暂时无法加载，点击重试')),
  );
}
