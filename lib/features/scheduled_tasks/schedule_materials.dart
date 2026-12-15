import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import '../../models/notebook.dart';
import '../../services/database_service.dart';
import '../../widgets/login_input_focus.dart';
import '../../widgets/notebook_cover.dart';
import '../../widgets/pi_press_theme.dart';
import 'schedule_art.dart';
import 'schedule_controls.dart';
import 'schedule_panel.dart';
import 'scheduled_task.dart';
import 'scheduled_tasks.dart';

/// A temporary selection. Leaving this step without confirming discards it.
class ScheduleMaterials extends StatefulWidget {
  const ScheduleMaterials({
    super.key,
    required this.selected,
    required this.back,
    required this.close,
    required this.commit,
    required this.checkActive,
    this.loadNotebooks,
  });
  final List<ScheduleMaterial> selected;
  final VoidCallback back, close, checkActive;
  final ValueChanged<List<ScheduleMaterial>> commit;
  final Future<List<Notebook>> Function()? loadNotebooks;
  @override
  State<ScheduleMaterials> createState() => _MaterialsState();
}

class _MaterialsState extends State<ScheduleMaterials>
    with WidgetsBindingObserver, LoginInputFocus {
  late final _selection = [...widget.selected];
  final _focus = FocusNode();
  final _query = TextEditingController();
  bool _files = false, _reading = false, _loading = true;
  List<Notebook> _books = [];
  String? _fileError;
  bool _failed = false;
  @override
  Iterable<(FocusNode, TextEditingController)> get loginFields => [
    (_focus, _query),
  ];
  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _focus.dispose();
    _query.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      widget.checkActive();
      final all =
          await (widget.loadNotebooks?.call() ??
              DatabaseService().queryNotebooks());
      if (!mounted) return;
      widget.checkActive();
      setState(() {
        _books = all.where((b) => b.id != null && b.isActive).toList();
        _loading = false;
        _failed = false;
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _loading = false;
          _failed = true;
        });
      }
    }
  }

  Future<void> _pickFile() async {
    if (_reading) return;
    _focus.unfocus();
    setState(() {
      _fileError = null;
      _reading = true;
    });
    try {
      widget.checkActive();
      final file = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: ['txt', 'md', 'csv', 'json'],
      );
      if (file == null || !mounted) return;
      final bytes = <int>[];
      await for (final chunk in file.readAsByteStream()) {
        if (!mounted) return;
        if (bytes.length + chunk.length > 6 * 1024 * 1024) {
          throw const ScheduleException('文件过大，请选择较小的文本文件');
        }
        bytes.addAll(chunk);
      }
      if (!mounted) return;
      widget.checkActive();
      final text = utf8.decode(bytes);
      if (text.trim().isEmpty) throw const ScheduleException('文件中没有可读取的文字');
      if (_selection.any((m) => m.notebook == null && m.name == file.name)) {
        throw const ScheduleException('这份资料已添加');
      }
      setState(() {
        _selection.add(ScheduleMaterial(name: file.name, text: text));
        if (_files) _query.clear();
      });
    } catch (e) {
      if (mounted) {
        setState(
          () => _fileError = e is ScheduleException
              ? e.message
              : '无法读取文件，请选择 UTF-8 文本文件',
        );
      }
    } finally {
      if (mounted) setState(() => _reading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = ScheduleLayout(context);
    final query = _query.text.trim().toLowerCase();
    final emptyFiles = _files && !_hasFiles;
    final byId = {for (final b in _books) b.id!: b};
    final entries = <ScheduleMaterial>[
      if (!_files)
        for (final b in _books) ScheduleMaterial(name: b.name, notebook: b.id),
      for (final m in _selection)
        if (_files
            ? m.notebook == null
            : m.notebook != null && !byId.containsKey(m.notebook))
          m,
    ].where((m) => m.name.toLowerCase().contains(query)).toList();
    final motion = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 150);
    final listHeight = l.tablet ? 215.0 : 180.0;
    Widget tab(bool file, String label) => Expanded(
      child: Semantics(
        selected: _files == file,
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () {
            _focus.unfocus();
            if (file == _files) return;
            setState(() {
              _files = file;
              _query.clear();
            });
          },
          child: AnimatedContainer(
            duration: motion,
            curve: Curves.easeOutCubic,
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(vertical: 10),
            decoration: BoxDecoration(
              color: _files == file ? Colors.white : Colors.transparent,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text(label, style: _files == file ? l.strong : l.normal),
          ),
        ),
      ),
    );
    return SchedulePanel(
      title: '使用资料',
      back: widget.back,
      close: widget.close,
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              color: const Color(0x19000000),
              borderRadius: BorderRadius.circular(15),
            ),
            child: Row(children: [tab(false, '笔记本'), tab(true, '文本文件')]),
          ),
          SizedBox(height: l.gap * .7),
          // Reserve the same shelf while loading, searching and changing tabs.
          AnimatedSwitcher(
            duration: motion,
            layoutBuilder: ScheduleSurface.transitionLayers,
            child: emptyFiles
                ? _ChooseFile(
                    height: listHeight + 12 + kMinInteractiveDimension,
                    pick: _reading ? null : _pickFile,
                    error: _fileError,
                  )
                : Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      ConstrainedBox(
                        constraints: const BoxConstraints(
                          minHeight: kMinInteractiveDimension,
                        ),
                        child: _search(l),
                      ),
                      const SizedBox(height: 12),
                      AnimatedSwitcher(
                        duration: motion,
                        layoutBuilder: ScheduleSurface.transitionLayers,
                        child: KeyedSubtree(
                          key: ValueKey(_files),
                          child: _list(l, entries, byId, listHeight, query),
                        ),
                      ),
                    ],
                  ),
          ),
          SizedBox(height: l.gap * .75),
          Text('仅同步选中的资料，供此任务使用。', style: l.secondary),
        ],
      ),
      actions: [
        ScheduleButton('取消', widget.back, secondary: true),
        ScheduleButton(
          _selection.isEmpty ? '完成' : '允许同步',
          _reading ? null : () => widget.commit(_selection),
        ),
      ],
    );
  }

  bool get _hasFiles => _selection.any((m) => m.notebook == null);

  Widget _search(ScheduleLayout l) => Row(
    children: [
      Expanded(
        child: ScheduleSearch(
          controller: _query,
          focus: _focus,
          hint: _files ? '搜索文本文件' : '搜索笔记本',
          changed: () => setState(() {}),
          filled: false,
        ),
      ),
      if (_files) ...[
        const SizedBox(width: 8),
        IconButton(
          tooltip: '继续添加文件',
          onPressed: _reading ? null : _pickFile,
          icon: Icon(Icons.add_rounded, size: l.tablet ? 26 : 23),
          color: scheduleInk,
          style: IconButton.styleFrom(
            backgroundColor: const Color(0x90ffffff),
            side: const BorderSide(color: Colors.white),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(l.tablet ? 13 : 11),
            ),
            minimumSize: Size.square(l.tablet ? 48 : 44),
          ),
        ),
      ],
    ],
  );

  Widget _list(
    ScheduleLayout l,
    List<ScheduleMaterial> entries,
    Map<int, Notebook> byId,
    double listHeight,
    String query,
  ) => SizedBox(
    height: listHeight,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (_files && (_reading || _fileError != null))
          Text(
            _reading ? '正在读取…' : _fileError!,
            style: _reading
                ? l.secondary
                : l.type(l.caption, color: scheduleRed),
          ),
        if (!_files && _failed)
          TextButton(
            onPressed: _load,
            child: Text('无法读取笔记本，点此重试', style: l.normal),
          ),
        if (entries.isNotEmpty)
          Flexible(
            child: Container(
              decoration: BoxDecoration(
                border: Border.all(color: Colors.white, width: 1.5),
                color: const Color(0x65ffffff),
                borderRadius: BorderRadius.circular(14),
              ),
              child: ListView.separated(
                primary: false,
                shrinkWrap: true,
                padding: EdgeInsets.zero,
                itemCount: entries.length,
                separatorBuilder: (_, _) => const Divider(
                  height: 1,
                  color: Colors.white,
                  indent: 14,
                  endIndent: 14,
                ),
                itemBuilder: (_, i) =>
                    _entry(l, entries[i], byId[entries[i].notebook]),
              ),
            ),
          )
        else if (!_files && _loading)
          const SizedBox(height: 88)
        else if (_files || !_failed)
          Flexible(
            child: SingleChildScrollView(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 26),
                child: Text(
                  query.isNotEmpty ? '没有找到相关资料' : '还没有笔记本',
                  textAlign: TextAlign.center,
                  style: l.secondary,
                ),
              ),
            ),
          ),
      ],
    ),
  );

  Widget _entry(ScheduleLayout l, ScheduleMaterial m, Notebook? book) {
    bool matches(ScheduleMaterial s) =>
        m.notebook == null ? s == m : s.notebook == m.notebook;
    final selected = _selection.any(matches);

    return Semantics(
      checked: selected,
      child: InkWell(
        onTap: () {
          _focus.unfocus();
          setState(() {
            if (selected) {
              _selection.removeWhere(matches);
              if (_files) {
                _fileError = null;
                if (!_hasFiles) {
                  _query.clear();
                }
              }
            } else {
              _selection.add(m);
            }
          });
        },
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: l.gap,
            vertical: l.tablet ? 9 : 7,
          ),
          child: Row(
            children: [
              SizedBox(
                width: l.tablet ? 32 : 27,
                height: l.tablet ? 43 : 36,
                child: book == null
                    ? const Icon(Icons.description_outlined)
                    : NotebookCover(notebook: book, showTitle: false),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Text(
                  m.name,
                  style: l.normal,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 8),
              Icon(
                selected ? Icons.check_circle : Icons.circle_outlined,
                size: l.tablet ? 23 : 20,
                color: selected ? scheduleBlue : const Color(0xff888a90),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ChooseFile extends StatelessWidget {
  const _ChooseFile({required this.height, required this.pick, this.error});
  final double height;
  final VoidCallback? pick;
  final String? error;

  @override
  Widget build(BuildContext context) {
    final l = ScheduleLayout(context);
    return Stack(
      children: [
        Positioned.fill(
          child: IgnorePointer(
            child: SvgPicture.asset(
              'assets/icons/extension_market/detail/upload-border.svg',
              fit: BoxFit.fill,
              excludeFromSemantics: true,
              colorFilter: const ColorFilter.mode(
                Color(0xffa2a8b1),
                BlendMode.srcIn,
              ),
            ),
          ),
        ),
        OutlinedButton(
          onPressed: pick,
          style: PiPressTheme.buttonStyle(
            OutlinedButton.styleFrom(
              side: BorderSide.none,
              padding: const EdgeInsets.all(14),
              backgroundColor: const Color(0x57ffffff),
              minimumSize: Size(double.infinity, height),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(15),
              ),
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const ScheduleArt.addFile(),
              SizedBox(height: l.tablet ? 14 : 10),
              Text(
                pick == null ? '正在读取…' : '选择文件',
                style: l.type(l.rowTitle, bold: true),
              ),
              const SizedBox(height: 6),
              Text(
                '支持 TXT、Markdown、CSV 和 JSON',
                style: l.secondary,
                textAlign: TextAlign.center,
              ),
              if (error != null) ...[
                const SizedBox(height: 8),
                Text(
                  error!,
                  style: l.type(l.caption, color: scheduleRed),
                  textAlign: TextAlign.center,
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}
