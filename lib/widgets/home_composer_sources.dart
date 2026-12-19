import 'dart:async';

import 'package:flutter/material.dart';

import '../features/capabilities/presentation/official_tool_scope.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';

import '../models/notebook.dart';
import '../pages/learning_material_library_page.dart' show showNewKnowledgeBase;
import '../services/database_service.dart';
import '../services/learning_space_store.dart';
import 'app_toast.dart';
import 'home_composer_menu.dart';
import 'learning_art.dart';
import 'notebook_cover.dart';
import 'notebook_editor_overlay.dart';

class HomeComposerSources extends StatefulWidget {
  const HomeComposerSources({
    required this.host,
    required this.recent,
    required this.onSelected,
    required this.remember,
    required this.reopen,
    super.key,
  });
  final ComposerMenuHost host;
  final List<String> recent;
  final ValueChanged<Map<String, Object?>> onSelected;
  final ValueChanged<String> remember;
  final VoidCallback reopen;

  @override
  State<HomeComposerSources> createState() => _HomeComposerSourcesState();
}

class _HomeComposerSourcesState extends State<HomeComposerSources> {
  LearningSpaceStore? _store;
  List<KnowledgeBase> _bases = const [];
  List<Notebook> _books = const [];
  String? _expanded;
  Map<String, List<ComposerMenuItem>>? _contents;
  bool _error = false, _indexing = false, _indexError = false;
  bool _searchRequested = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    if (_error) setState(() => _error = false);
    try {
      final store = await LearningSpaceStore.open();
      final bases = await store.knowledgeBases();
      final books = await DatabaseService().queryNotebooks();
      await store.checkAccount();
      if (!mounted) return;
      setState(() {
        _store = store;
        _bases = bases;
        _books = books
            .where((book) => !book.isDefault || book.noteCount > 0)
            .toList();
      });
      if (_searchRequested) unawaited(_index());
    } catch (_) {
      if (mounted) setState(() => _error = true);
    }
  }

  Future<void> _index() async {
    final store = _store;
    if (store == null || _indexing || _contents != null) return;
    setState(() {
      _indexing = true;
      _indexError = false;
    });
    try {
      final directory = <String, List<ComposerMenuItem>>{};
      final bases = {for (final b in _bases) b.id: b};
      final books = {for (final b in _books) b.id: b};
      for (final m in await store.materialDirectory()) {
        final parent = bases[m.base];
        if (parent == null) continue;
        final (icon, color) = switch (m.kind) {
          'book' => (PhosphorIconsRegular.bookOpen, const Color(0xff3268c4)),
          'link' => (PhosphorIconsRegular.link, const Color(0xff188866)),
          _ when m.title.toLowerCase().endsWith('.pdf') => (
            PhosphorIconsRegular.filePdf,
            const Color(0xffc64142),
          ),
          _ => (PhosphorIconsRegular.fileText, const Color(0xff607f9f)),
        };
        (directory['base:${m.base}'] ??= []).add(
          _child(
            'material',
            m.id,
            parent.id,
            m.title,
            parent.title,
            icon,
            color,
          ),
        );
      }
      for (final n in await DatabaseService().noteDirectory()) {
        final parent = books[n.notebook];
        if (parent == null) continue;
        (directory['notebook:${n.notebook}'] ??= []).add(
          _child(
            'note',
            n.id,
            n.notebook,
            n.title,
            parent.name,
            PhosphorIconsRegular.fileText,
            const Color(0xff607f9f),
          ),
        );
      }
      await store.checkAccount();
      if (mounted) setState(() => _contents = directory);
    } catch (_) {
      if (mounted) setState(() => _indexError = true);
    } finally {
      if (mounted) setState(() => _indexing = false);
    }
  }

  Future<void> _insert(String kind, int id, String title, [int? parent]) async {
    try {
      await _store!.checkAccount();
    } catch (_) {
      if (mounted) widget.host.close();
      return;
    }
    if (!mounted) return;
    final owner = kind == 'note'
        ? 'notebook'
        : kind == 'material'
        ? 'base'
        : kind;
    widget.remember('$owner:${parent ?? id}');
    widget.host.close();
    widget.onSelected({
      'type': 'source',
      'source_kind': kind,
      'source_id': id,
      'id': '$kind:$id',
      'name': title,
      'scope': _store!.scope,
      'parent_id': ?parent,
    });
  }

  ComposerMenuItem _child(
    String kind,
    int id,
    int parent,
    String title,
    String owner,
    IconData icon,
    Color color,
  ) => ComposerMenuItem(
    id: '$kind:$parent:$id',
    title: title,
    contextLabel: owner,
    art: Icon(icon, color: color, size: 20),
    select: () => _insert(kind, id, title, parent),
  );

  ComposerMenuItem _parent(
    String kind,
    int id,
    String title,
    String detail,
    Widget art,
  ) {
    final key = '$kind:$id';
    final open = _expanded == key;
    final items = _contents?[key] ?? const <ComposerMenuItem>[];
    return ComposerMenuItem(
      id: key,
      title: title,
      detail: detail,
      art: art,
      select: () => _insert(kind, id, title),
      expand: () {
        setState(() => _expanded = open ? null : key);
        if (!open) unawaited(_index());
      },
      children: open ? items : null,
      status: !open || items.isNotEmpty
          ? null
          : _indexError
          ? TextButton(onPressed: _index, child: const Text('读取失败，点击重试'))
          : Padding(
              padding: const EdgeInsets.fromLTRB(68, 4, 4, 12),
              child: Text(
                _indexing
                    ? '正在读取…'
                    : kind == 'base'
                    ? '暂无资料'
                    : '暂无笔记',
                style: TextStyle(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ),
    );
  }

  Future<void> _create(bool base) async {
    final store = _store!;
    final reopen = widget.reopen;
    final navigator = Navigator.of(context);
    final owner = navigator.overlay!.context;
    widget.host.close();
    try {
      await store.checkAccount();
      if (!owner.mounted) return;
      if (base) {
        await showNewKnowledgeBase(owner, store);
      } else {
        await showNotebookEditor(context: owner);
      }
      await store.checkAccount();
      if (owner.mounted) reopen();
    } catch (_) {
      if (owner.mounted) AppToast.show(owner, '暂时无法新建，请重试');
    }
  }

  @override
  Widget build(BuildContext context) {
    final empty = _store != null && _books.isEmpty && _bases.isEmpty;
    List<ComposerMenuItem> children(String key) => [
      for (final entry
          in _contents?.entries ??
              const <MapEntry<String, List<ComposerMenuItem>>>[])
        if (entry.key.startsWith(key)) ...entry.value,
    ];
    return ComposerMenuPanel(
      host: widget.host,
      title: '资料',
      onSearch: () {
        _searchRequested = true;
        unawaited(_index());
      },
      groups: [
        ComposerMenuGroup(
          '知识库',
          frequentMenuItems([
            for (final b in _bases)
              _parent(
                'base',
                b.id,
                b.title,
                b.description.trim().isEmpty
                    ? '${b.materialCount} 份资料'
                    : b.description,
                SizedBox(
                  width: 40,
                  height: 26,
                  child: BoundCover(b.art, path: b.coverPath, compact: true),
                ),
              ),
          ], widget.recent),
        ),
        ComposerMenuGroup(
          '笔记本',
          frequentMenuItems([
            for (final b in _books)
              _parent(
                'notebook',
                b.id!,
                b.name,
                b.description.trim().isEmpty
                    ? '${b.noteCount} 篇笔记'
                    : b.description,
                SizedBox(
                  width: 29,
                  height: 36,
                  child: NotebookCover(notebook: b, showTitle: false),
                ),
              ),
          ], widget.recent),
        ),
      ],
      searchGroups: [
        ComposerMenuGroup('库内资料', children('base:'), parent: '知识库'),
        ComposerMenuGroup('笔记', children('notebook:'), parent: '笔记本'),
      ],
      status: [
        if (_error)
          TextButton(onPressed: _load, child: const Text('资料读取失败，点击重试'))
        else if (_store == null)
          const SizedBox(height: 84),
        if (_expanded == null && _indexError)
          TextButton(onPressed: _index, child: const Text('目录读取失败，点击重试')),
      ],
      footer: empty
          ? [
              ComposerMenuAction(
                '新建知识库',
                PhosphorIconsRegular.plus,
                () => _create(true),
              ),
              if (OfficialToolScope.allows(context, noteEditorId))
                ComposerMenuAction(
                  '新建笔记本',
                  PhosphorIconsRegular.plus,
                  () => _create(false),
                ),
            ]
          : const [],
    );
  }
}
