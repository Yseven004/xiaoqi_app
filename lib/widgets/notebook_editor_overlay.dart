import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import '../features/capabilities/data/capability_cloud_sync.dart';
import '../models/notebook.dart';
import '../models/book_recognition.dart';
import '../services/book_library_service.dart';
import '../services/database_service.dart';
import '../services/learning_space_store.dart';
import 'book_editor_dialog.dart';
import 'learning_glyph.dart';
import 'learning_controls.dart';
import 'book_cover.dart';
import 'companion_annotation_sheet.dart';
import 'notebook_cover.dart';

Future<Notebook?> showNotebookEditor({
  required BuildContext context,
  Notebook? notebook,
  int? taskId,
}) {
  final revision = CapabilityCloudSync.instance.emailSessionRevision.value;
  return showBookEditorDialog<Notebook>(
    context: context,
    barrierColor: const Color(0x52000000),
    builder: (_) => guardPrivateAnnotationContent(
      revision,
      LearningTheme(child: _NotebookEditor(notebook, taskId, revision)),
    ),
  );
}

class _NotebookEditor extends StatefulWidget {
  const _NotebookEditor(this.book, this.initial, this.revision);
  final Notebook? book;
  final int? initial;
  final int revision;
  @override
  State<_NotebookEditor> createState() => _EditorState();
}

class _EditorState extends State<_NotebookEditor>
    with WidgetsBindingObserver, BookEditorInputFocus {
  late final name = TextEditingController(text: widget.book?.name);
  final focus = FocusNode();
  late int? task = widget.book == null ? widget.initial : widget.book!.taskId;
  late int index = (widget.book?.coverIndex ?? 0).abs() % 6;
  bool busy = false;
  bool preset = false;
  Uint8List? photo;
  String? error;
  late final tasks = LearningSpaceStore.open().then((store) => store.tasks());
  @override
  Iterable<(FocusNode, TextEditingController)> get editorInputs => [
    (focus, name),
  ];
  @override
  void dispose() {
    focus.dispose();
    name.dispose();
    super.dispose();
  }

  Future<void> _pick() async {
    focus.unfocus();
    if (busy) return;
    setState(() => busy = true);
    try {
      final file = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        maxWidth: 1200,
        maxHeight: 1800,
        imageQuality: 90,
        requestFullMetadata: false,
      );
      if (file == null || !mounted) return;
      if (await file.length() > 16 * 1024 * 1024) throw const FormatException();
      final bytes = await file.readAsBytes();
      if (mounted) {
        setState(() {
          photo = bytes;
          preset = false;
          error = null;
        });
      }
    } catch (_) {
      if (mounted) setState(() => error = '无法读取图片，请检查相册权限或重新选择');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _save() async {
    focus.unfocus();
    if (busy) return;
    if (name.text.trim().isEmpty) {
      setState(() => error = '请输入笔记本名称');
      return;
    }
    setState(() => busy = true);
    try {
      final saved = await DatabaseService().saveTaskNotebook(
        id: widget.book?.id,
        name: name.text,
        taskId: task,
        preset: preset || widget.book == null ? index : null,
        image: photo,
      );
      if (mounted) {
        setState(() => busy = false);
        Navigator.pop(context, saved);
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          busy = false;
          error = '未能保存，请检查关联任务后重试';
        });
      }
    }
  }

  Future<void> _choose(List<LearningTask> items) async {
    focus.unfocus();
    final id = await Navigator.of(context).push<int>(
      MaterialPageRoute(
        builder: (_) => guardPrivateAnnotationContent(
          widget.revision,
          LearningTheme(child: _TaskChoice(items, task)),
        ),
      ),
    );
    if (mounted && id != null) setState(() => task = id == 0 ? null : id);
  }

  Notebook _sample(int i) => Notebook(
    name: piCoverNames[i],
    createdAt: '',
    updatedAt: '',
    coverIndex: i,
  );
  @override
  Widget build(BuildContext context) {
    final preview = widget.book == null || preset
        ? _sample(index)
        : widget.book!;
    final media = MediaQuery.of(context);
    final available =
        media.size.height - media.viewInsets.vertical - media.padding.vertical;
    final tablet = isLearningTablet(context);
    final compact = available < (tablet ? 700 : 570);
    final roomy = tablet && available >= 920;
    final side = roomy ? 28.0 : 17.0;
    final previewHeight = compact
        ? 76.0
        : (tablet ? (available * .22).clamp(162.0, 280.0) : 140.0);
    return PopScope(
      canPop: !busy,
      child: BookEditorDialog(
        pinTitle: true,
        titleSize: roomy ? 21 : 20,
        width: roomy
            ? (media.size.shortestSide * .8).clamp(480.0, 680.0)
            : tablet
            ? (compact ? 460 : 550)
            : 320,
        padding: EdgeInsets.fromLTRB(
          side,
          roomy ? 18 : (compact ? 4 : 8),
          side,
          roomy ? 26 : (compact ? 10 : 18),
        ),
        alignment: tablet || compact
            ? Alignment.center
            : const Alignment(0, .28),
        title: widget.book == null ? '新建笔记本' : '编辑笔记本',
        onClose: busy ? null : () => Navigator.pop(context),
        footer: FilledButton(
          style: FilledButton.styleFrom(
            minimumSize: Size.fromHeight(roomy ? 58 : (tablet ? 50 : 38)),
            backgroundColor: const Color(0xff202020),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(9),
            ),
          ),
          onPressed: busy ? null : _save,
          child: Text(
            '保存',
            style: TextStyle(
              fontSize: tablet ? 16 : 14,
              fontWeight: FontWeight.bold,
            ),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Semantics(
                label: '更换笔记本封面',
                button: true,
                onTap: busy ? null : _pick,
                excludeSemantics: true,
                child: InkWell(
                  onTap: busy ? null : _pick,
                  child: Column(
                    children: [
                      if (available >= (tablet ? 520 : 460))
                        SizedBox(
                          width: previewHeight / 1.42,
                          height: previewHeight,
                          child: NotebookCover(
                            notebook: preview,
                            previewImage: photo == null
                                ? null
                                : MemoryImage(photo!),
                            showTitle: false,
                          ),
                        ),
                      Padding(
                        padding: EdgeInsets.symmetric(
                          vertical: roomy ? 20 : 10,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            LearningGlyph(Mark.image),
                            SizedBox(width: 6),
                            Text(
                              '更换封面',
                              style: TextStyle(fontSize: tablet ? 16 : 13),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            LayoutBuilder(
              builder: (_, box) => Row(
                children: [
                  for (int i = 0; i < piCoverNames.length; i++)
                    Expanded(
                      child: Semantics(
                        button: true,
                        label: '${piCoverNames[i]} π',
                        selected:
                            preview.coverPath.isEmpty &&
                            photo == null &&
                            index == i,
                        child: InkWell(
                          onTap: busy
                              ? null
                              : () {
                                  focus.unfocus();
                                  setState(() {
                                    index = i;
                                    photo = null;
                                    preset = true;
                                  });
                                },
                          child: Container(
                            height: box.maxWidth / 6 * 1.36,
                            margin: EdgeInsets.symmetric(
                              horizontal: tablet ? 3 : 1,
                            ),
                            decoration: BoxDecoration(
                              border: Border.all(
                                color:
                                    preview.coverPath.isEmpty &&
                                        photo == null &&
                                        index == i
                                    ? Colors.black
                                    : Colors.transparent,
                                width: 1.5,
                              ),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                NotebookCover(
                                  notebook: _sample(i),
                                  showTitle: false,
                                ),
                                if (preview.coverPath.isEmpty &&
                                    photo == null &&
                                    index == i)
                                  const Positioned(
                                    right: 2,
                                    bottom: 5,
                                    child: CircleAvatar(
                                      backgroundColor: Colors.white,
                                      radius: 8,
                                      child: LearningGlyph(
                                        Mark.check,
                                        color: Colors.black,
                                        size: 10,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            SizedBox(height: tablet && !compact ? 20 : 14),
            TextField(
              style: TextStyle(
                fontWeight: FontWeight.w600,
                fontSize: tablet ? 18 : 15,
              ),
              controller: name,
              scrollPadding: const EdgeInsets.only(bottom: 68),
              focusNode: focus,
              enabled: !busy,
              onTapOutside: (_) => focus.unfocus(),
              maxLength: 100,
              decoration: InputDecoration(
                isDense: compact,
                labelText: '笔记本名称',
                labelStyle: TextStyle(
                  fontSize: tablet ? 18 : 15,
                  fontWeight: FontWeight.normal,
                  color: Colors.black54,
                ),
                enabledBorder: const UnderlineInputBorder(
                  borderSide: BorderSide(color: Color(0xffe2e2e2)),
                ),
                hintText: '输入笔记本名称',
                counterText: '',
                errorText: error,
              ),
            ),
            FutureBuilder(
              future: tasks,
              builder: (_, snap) {
                final items = snap.data ?? const <LearningTask>[];
                final title = items
                    .where((t) => t.id == task)
                    .firstOrNull
                    ?.title;
                return ListTile(
                  enabled: !busy && snap.hasData,
                  contentPadding: EdgeInsets.zero,
                  title: Row(
                    children: [
                      const LearningGlyph(Mark.task),
                      const SizedBox(width: 8),
                      Text(
                        '关联任务',
                        style: TextStyle(
                          fontWeight: FontWeight.w600,
                          fontSize: tablet ? 16 : 13,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          snap.hasError
                              ? '加载失败'
                              : title ?? (task == null ? '不关联任务' : '关联任务不可用'),
                          textAlign: TextAlign.right,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: tablet ? 16 : 13,
                            color: Colors.black87,
                          ),
                        ),
                      ),
                    ],
                  ),
                  trailing: const LearningGlyph(Mark.right, size: 11),
                  onTap: () => _choose(items),
                );
              },
            ),
            SizedBox(height: roomy ? 38 : (compact ? 0 : 14)),
          ],
        ),
      ),
    );
  }
}

class _TaskChoice extends StatefulWidget {
  const _TaskChoice(this.items, this.initial);
  final List<LearningTask> items;
  final int? initial;
  @override
  State<_TaskChoice> createState() => _TaskChoiceState();
}

class _TaskChoiceState extends State<_TaskChoice>
    with WidgetsBindingObserver, BookEditorInputFocus {
  bool get _tablet => isLearningTablet(context);
  late int selected = widget.initial ?? 0;
  final query = TextEditingController();
  final focus = FocusNode();
  final books = BookLibraryService();
  final records = <int, Future<BookRecord?>>{};
  @override
  Iterable<(FocusNode, TextEditingController)> get editorInputs => [
    (focus, query),
  ];
  @override
  void dispose() {
    focus.dispose();
    query.dispose();
    super.dispose();
  }

  Widget _tile(int id, String title, Widget icon, [String? detail]) => Column(
    children: [
      InkWell(
        onTap: () {
          focus.unfocus();
          setState(() => selected = id);
        },
        child: Padding(
          padding: EdgeInsets.symmetric(
            vertical: _tablet
                ? (detail == null ? 21 : 12)
                : (detail == null ? 14 : 8),
          ),
          child: Row(
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: icon,
              ),
              const SizedBox(width: 7),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        fontSize: _tablet ? 18 : 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (detail != null && detail.isNotEmpty)
                      Text(
                        detail,
                        style: TextStyle(
                          fontSize: _tablet ? 16 : 13,
                          color: Colors.black54,
                        ),
                      ),
                  ],
                ),
              ),
              if (selected == id)
                const CircleAvatar(
                  radius: 10,
                  backgroundColor: Colors.black,
                  child: LearningGlyph(Mark.check, color: Colors.white),
                ),
              const SizedBox(width: 3),
            ],
          ),
        ),
      ),
      const Divider(height: .5, thickness: .5, color: Color(0xffe8e8e8)),
    ],
  );
  @override
  Widget build(BuildContext context) {
    final items = widget.items
        .where(
          (t) =>
              t.title.toLowerCase().contains(query.text.trim().toLowerCase()),
        )
        .toList();
    return Scaffold(
      backgroundColor: Colors.white,
      appBar: AppBar(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        leading: const LearningBack(),
        titleSpacing: 0,
        leadingWidth: 50 + learningInset(context) * 2,
        actionsPadding: EdgeInsets.only(right: learningInset(context)),
        toolbarHeight: _tablet ? 76 : 56,
        title: Text(
          '关联任务',
          style: TextStyle(
            fontWeight: FontWeight.bold,
            fontSize: _tablet ? 21 : 18,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, selected),
            child: Text('完成', style: TextStyle(fontSize: _tablet ? 18 : null)),
          ),
        ],
      ),
      body: SafeArea(
        child: LearningInset(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(19, 12, 19, 20),
            children: [
              LearningSearch(
                controller: query,
                focusNode: focus,
                hint: '搜索任务名称',
                onChanged: (_) => setState(() {}),
              ),
              _tile(
                0,
                '不关联任务',
                LearningGlyph(Mark.link, size: _tablet ? 23 : null),
              ),
              for (final reading in [false, true])
                if (items.any((t) => (t.bookId != null) == reading)) ...[
                  const SizedBox(height: 3),
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Text(
                      reading ? '阅读任务' : '主题任务',
                      style: TextStyle(
                        fontSize: _tablet ? 19 : 17,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  for (final t in items.where(
                    (t) => (t.bookId != null) == reading,
                  ))
                    if (!reading)
                      _tile(
                        t.id,
                        t.title,
                        LearningGlyph(Mark.tag, size: _tablet ? 23 : null),
                      )
                    else
                      FutureBuilder(
                        future: records.putIfAbsent(
                          t.bookId!,
                          () => books.getBook(t.bookId!),
                        ),
                        builder: (_, snap) {
                          final book = snap.data;
                          return _tile(
                            t.id,
                            t.title,
                            book == null
                                ? const LearningGlyph(Mark.book)
                                : SizedBox(
                                    width: _tablet ? 78 : 58,
                                    height: _tablet ? 104 : 74,
                                    child: BookCover(
                                      book: book,
                                      borderRadius: 3,
                                    ),
                                  ),
                            book?.authors.join('、'),
                          );
                        },
                      ),
                ],
              if (items.isEmpty)
                Center(child: Text(query.text.isEmpty ? '还没有学习任务' : '没有找到任务')),
            ],
          ),
        ),
      ),
    );
  }
}
