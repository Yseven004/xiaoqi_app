part of 'learning_material_library_page.dart';

typedef _ArtChoice = ({LibraryArt art, String? path});

Future<_ArtChoice?> _adjustArtwork(
  BuildContext context,
  LibraryArt original,
  String? source, {
  bool banner = false,
}) {
  final tablet = isLearningTablet(context);
  var art = original;
  var path = source;
  var choosing = false;
  return showDialog<_ArtChoice>(
    context: context,
    requestFocus: false,
    barrierColor: const Color(0x53000000),
    builder: (dialog) => StatefulBuilder(
      builder: (context, update) {
        void change(int index, String? file) => update(() {
          if (path != file || art.index != index) art = LibraryArt(index);
          path = file;
          choosing = false;
        });
        return LearningTheme(
          child: Dialog(
            backgroundColor: Colors.white,
            surfaceTintColor: Colors.transparent,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
            ),
            insetPadding: EdgeInsets.symmetric(
              horizontal: banner ? 20 : 35,
              vertical: 18,
            ),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: tablet ? (banner ? 700 : 570) : (banner ? 460 : 380),
              ),
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 6),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            banner ? '调整横幅' : '调整封面',
                            style: TextStyle(
                              fontSize: tablet ? 22 : 18,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        IconButton(
                          tooltip: '关闭',
                          onPressed: () => Navigator.pop(dialog),
                          icon: const LearningGlyph(Mark.close),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Stack(
                      children: [
                        CoverViewport(
                          art: art,
                          banner: banner,
                          path: path,
                          onChange: (f) =>
                              update(() => art = art.framed(f, banner)),
                        ),
                        const Positioned.fill(
                          child: IgnorePointer(
                            child: CustomPaint(painter: _CropLines()),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Text(
                      '拖动取景，双指缩放',
                      style: TextStyle(
                        fontSize: tablet ? 15 : 11,
                        color: BookFlowTheme.inkSecondary,
                      ),
                    ),
                    const SizedBox(height: 7),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        if (!banner)
                          Flexible(
                            child: TextButton.icon(
                              style: TextButton.styleFrom(
                                padding: EdgeInsets.zero,
                              ),
                              onPressed: () =>
                                  update(() => choosing = !choosing),
                              icon: const LearningGlyph(Mark.image),
                              label: Text(
                                '更换图片',
                                style: TextStyle(fontSize: tablet ? 16 : 13),
                              ),
                            ),
                          ),
                        TextButton.icon(
                          style: TextButton.styleFrom(padding: EdgeInsets.zero),
                          onPressed: () => update(
                            () => art = art.framed(const Framing(), banner),
                          ),
                          icon: const LearningGlyph(Mark.reset),
                          label: Text(
                            '重置',
                            style: TextStyle(fontSize: tablet ? 16 : 12),
                          ),
                        ),
                        _InkAction(
                          '完成',
                          () => Navigator.pop(dialog, (art: art, path: path)),
                        ),
                      ],
                    ),
                    if (choosing) ...[
                      const Divider(),
                      ListTile(
                        leading: const Icon(Icons.add_photo_alternate_outlined),
                        title: const Text('从相册选择'),
                        onTap: () async {
                          try {
                            final file = await FilePicker.pickFile(
                              type: FileType.image,
                            );
                            if (file == null || !context.mounted) return;
                            final selected = file.xFile.path;
                            if (selected.isEmpty) throw const FormatException();
                            final buffer =
                                await ui.ImmutableBuffer.fromFilePath(selected);
                            try {
                              final descriptor =
                                  await ui.ImageDescriptor.encoded(buffer);
                              descriptor.dispose();
                            } finally {
                              buffer.dispose();
                            }
                            if (context.mounted) change(art.index, selected);
                          } catch (_) {
                            if (context.mounted) {
                              AppToast.show(context, '无法读取图片，请检查相册权限或重新选择');
                            }
                          }
                        },
                      ),
                      const Align(
                        alignment: Alignment.centerLeft,
                        child: Text('官方封面', style: _materialTitle),
                      ),
                      const SizedBox(height: 10),
                      GridView.count(
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        crossAxisCount: 3,
                        crossAxisSpacing: 12,
                        mainAxisSpacing: 16,
                        childAspectRatio: 1.34,
                        children: [
                          for (var i = 0; i < 6; i++)
                            Semantics(
                              label: LibraryArt.names[i],
                              selected: path == null && art.index == i,
                              button: true,
                              child: GestureDetector(
                                onTap: () => change(i, null),
                                child: BoundCover(LibraryArt(i)),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 8),
                    ],
                  ],
                ),
              ),
            ),
          ),
        );
      },
    ),
  );
}

Future<int?> _editCategory(
  BuildContext context,
  LearningSpaceStore store, {
  int? id,
  String? name,
}) async {
  int? saved;
  await showBookCategoryNameDialog(
    context,
    initialValue: name,
    onCreate: (value) async {
      saved = await store.saveCategory(value, id: id);
    },
  );
  return saved;
}

class _CategoryManager extends StatefulWidget {
  const _CategoryManager(this.store, this.initial, this.bases);
  final List<KnowledgeBase> bases;
  final LearningSpaceStore store;
  final Map<int, String> initial;
  @override
  State<_CategoryManager> createState() => _CategoryManagerState();
}

class _CategoryManagerState extends State<_CategoryManager> {
  late var items = widget.initial;
  bool deleting = false;
  final byCategory = <int, List<KnowledgeBase>>{};
  @override
  void initState() {
    super.initState();
    for (final base in widget.bases) {
      if (base.categoryId case final int id) {
        (byCategory[id] ??= []).add(base);
      }
    }
  }

  Future<void> _change({int? id, bool remove = false}) async {
    if (deleting) return;
    try {
      if (remove && id != null) {
        final yes = await showLearningDialog<bool>(
          context: context,
          builder: (c) => AlertDialog(
            title: const Text('删除分类？'),
            content: const Text('分类内的知识库将移到「未分类」，资料全部保留。'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(c),
                child: const Text('取消'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(c, true),
                child: const Text('删除'),
              ),
            ],
          ),
        );
        if (yes != true || !mounted) return;
        setState(() => deleting = true);
        await widget.store.deleteCategory(id);
      } else {
        await _editCategory(context, widget.store, id: id, name: items[id]);
      }
      final next = await widget.store.categories();
      if (mounted) setState(() => items = next);
    } catch (_) {
      if (mounted) AppToast.show(context, '分类更新失败，请重试');
    } finally {
      if (mounted && deleting) setState(() => deleting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final tablet = isLearningTablet(context);
    final entries = items.entries.toList(growable: false);
    return PopScope(
      canPop: !deleting,
      child: Dialog(
        elevation: 0,
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
        child: SizedBox(
          width: 476,
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              tablet ? 26 : 16,
              3,
              tablet ? 26 : 16,
              10,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _categoryHeader(tablet),
                const Divider(height: 1, color: Color(0xffe4e4e4)),
                if (items.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 28),
                    child: Text(
                      '还没有分类',
                      style: TextStyle(color: Color(0xff696969)),
                    ),
                  )
                else
                  Flexible(
                    child: ListView.separated(
                      shrinkWrap: true,
                      itemCount: items.length,
                      separatorBuilder: (_, _) => const Divider(
                        indent: 92,
                        height: 1,
                        color: Color(0xffe4e4e4),
                      ),
                      itemBuilder: (_, i) {
                        final entry = entries[i];
                        final bases =
                            byCategory[entry.key] ?? const <KnowledgeBase>[];
                        return _categoryRow(entry, bases);
                      },
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _covers(List<KnowledgeBase> bases) {
    // Keep the two most recent covers on the outer edges of the fan.
    final layers = [
      if (bases.length > 1) (bases.length > 2 ? 2 : 1, bases[1]),
      if (bases.length > 2) (1, bases[2]),
      if (bases.isNotEmpty) (0, bases.first),
    ];
    return SizedBox(
      width: 80,
      height: 64,
      child: ExcludeSemantics(
        child: Stack(
          clipBehavior: Clip.none,
          alignment: Alignment.centerLeft,
          children: [
            if (bases.isEmpty)
              Container(
                width: 64,
                height: 48,
                margin: const EdgeInsets.only(left: 5),
                decoration: BoxDecoration(
                  color: const Color(0xfff3f2ef),
                  borderRadius: BorderRadius.circular(7),
                ),
                child: const Center(
                  child: LearningGlyph(Mark.tag, color: Color(0xff888888)),
                ),
              ),
            for (final (j, base) in layers)
              Positioned(
                left: 5 + j * 3.5,
                top: 10 - j * 3,
                width: 64,
                child: Transform.rotate(
                  angle: -.08 * j,
                  child: BoundCover(base.art, path: base.coverPath),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _categoryRow(
    MapEntry<int, String> entry,
    List<KnowledgeBase> bases,
  ) => ConstrainedBox(
    constraints: const BoxConstraints(minHeight: 86),
    child: Row(
      children: [
        _covers(bases),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                entry.value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w600,
                  color: Color(0xff191919),
                ),
              ),
              const SizedBox(height: 4),
              Text(
                '${bases.length} 个知识库',
                style: const TextStyle(fontSize: 14, color: Color(0xff696969)),
              ),
            ],
          ),
        ),
        PopupMenuButton<String>(
          enabled: !deleting,
          tooltip: '管理${entry.value}',
          constraints: learningMenuBounds,
          onSelected: (action) =>
              _change(id: entry.key, remove: action == 'delete'),
          itemBuilder: (_) => const [
            PopupMenuItem(value: 'rename', child: Text('重命名')),
            PopupMenuItem(
              value: 'delete',
              child: Text('删除分类', style: TextStyle(color: Color(0xffb42318))),
            ),
          ],
          child: const SizedBox.square(
            dimension: 48,
            child: Align(
              alignment: Alignment.centerRight,
              child: LearningGlyph(
                Mark.more,
                size: 20,
                color: Color(0xff191919),
              ),
            ),
          ),
        ),
      ],
    ),
  );

  Widget _categoryHeader(bool tablet) => ConstrainedBox(
    constraints: const BoxConstraints(minHeight: 68),
    child: Row(
      children: [
        Expanded(
          child: Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Text(
              '管理分类',
              style: TextStyle(
                fontSize: tablet ? 21 : 18,
                fontWeight: FontWeight.bold,
                color: const Color(0xff191919),
              ),
            ),
          ),
        ),
        TextButton(
          onPressed: deleting ? null : () => _change(),
          style: TextButton.styleFrom(
            backgroundColor: const Color(0xff191919),
            foregroundColor: Colors.white,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            minimumSize: const Size(84, 34),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(8),
            ),
          ),
          child: const Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              LearningGlyph(Mark.plus, size: 15, color: Colors.white),
              SizedBox(width: 7),
              Text(
                '新建',
                style: TextStyle(
                  fontSize: 16,
                  letterSpacing: 0,
                  height: 1.3,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
        SizedBox(
          width: 40,
          child: IconButton(
            padding: EdgeInsets.zero,
            alignment: Alignment.centerRight,
            tooltip: '关闭',
            onPressed: deleting ? null : () => Navigator.pop(context),
            icon: const LearningGlyph(
              Mark.close,
              size: 18,
              color: Color(0xff191919),
            ),
          ),
        ),
      ],
    ),
  );
}

class _CropLines extends CustomPainter {
  const _CropLines();
  @override
  void paint(Canvas canvas, Size size) {
    final stroke = Paint()
      ..color = Colors.white60
      ..strokeWidth = .7;
    for (int i = 1; i < 3; i++) {
      final x = size.width * i / 3, y = size.height * i / 3;
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), stroke);
      canvas.drawLine(Offset(0, y), Offset(size.width, y), stroke);
    }
  }

  @override
  bool shouldRepaint(_CropLines oldDelegate) => false;
}

class _InkAction extends StatelessWidget {
  const _InkAction(
    this.text,
    this.onPressed, {
    this.plus = false,
    this.large = false,
  });
  final String text;
  final VoidCallback? onPressed;
  final bool plus, large;
  @override
  Widget build(BuildContext context) {
    final tablet = isLearningTablet(context);
    return TextButton(
      style: TextButton.styleFrom(
        padding: EdgeInsets.zero,
        minimumSize: const Size(0, 46),
      ),
      onPressed: onPressed,
      child: Container(
        constraints: BoxConstraints(
          minWidth: tablet ? 78 : 0,
          minHeight: tablet ? (large ? 48 : 40) : (large ? 36 : 26),
        ),
        padding: EdgeInsets.symmetric(
          horizontal: large
              ? 22
              : plus
              ? 12
              : 14,
          vertical: 4,
        ),
        decoration: BoxDecoration(
          color: onPressed == null ? Colors.black38 : const Color(0xff252525),
          borderRadius: BorderRadius.circular(tablet ? 10 : (large ? 7 : 5)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (plus) ...[
              LearningGlyph(
                Mark.plus,
                size: tablet ? (large ? 16 : 14) : (large ? 13 : 10),
                color: Colors.white,
              ),
              SizedBox(width: large ? 9 : 6),
            ],
            Text(
              text,
              style: TextStyle(
                fontSize: tablet ? (large ? 18 : 16) : (large ? 14 : 12),
                color: Colors.white,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LibraryEmpty extends StatelessWidget {
  const _LibraryEmpty(
    this.create, {
    this.materials = false,
    this.availableHeight,
  });
  final VoidCallback? create;
  final bool materials;
  final double? availableHeight;
  @override
  Widget build(BuildContext context) {
    final tablet = isLearningTablet(context);
    // Use the actual space left after the banner and title, including
    // wrapped descriptions. Keep room for the label and the action.
    final height = availableHeight ?? MediaQuery.sizeOf(context).height;
    final materialArt = (height - 148).clamp(80.0, 218.0);
    final artWidth = tablet
        ? (materials ? materialArt : (height * .42).clamp(230.0, 490.0))
        : (materials ? 140.0 : 263.0);
    final content = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          width: artWidth,
          height: artWidth * (materials ? 246 / 252 : 418 / 472),
          child: ArtTile(
            'library_illustrations',
            materials
                ? const Rect.fromLTWH(106, 0, 252, 246)
                : const Rect.fromLTWH(358, 0, 472, 418),
            fit: BoxFit.contain,
          ),
        ),
        const SizedBox(height: 12),
        if (materials)
          Text(
            '还没有资料',
            style: TextStyle(
              color: BookFlowTheme.inkSecondary,
              fontSize: tablet ? 20 : 15,
            ),
          )
        else ...[
          Text(
            '创建第一个知识库',
            style: TextStyle(
              color: BookFlowTheme.ink,
              fontWeight: FontWeight.bold,
              fontSize: tablet ? 21 : 23,
            ),
          ),
          const SizedBox(height: 5),
          Text(
            '按主题收好书籍、文件和链接',
            style: TextStyle(
              color: BookFlowTheme.inkSecondary,
              fontSize: tablet ? 18 : 14,
            ),
          ),
        ],
        SizedBox(height: materials ? 18 : 23),
        _InkAction(
          materials ? '添加资料' : '新建知识库',
          create,
          plus: true,
          large: true,
        ),
      ],
    );
    if (materials) {
      return Padding(
        padding: EdgeInsets.only(
          top: tablet
              ? ((height - materialArt - 116) * .34).clamp(12.0, 190.0)
              : 57,
        ),
        child: content,
      );
    }
    return Center(
      child: SingleChildScrollView(
        child: Padding(
          padding: const EdgeInsets.only(bottom: 42),
          child: content,
        ),
      ),
    );
  }
}

Future<int?> _pickMaterialSource(BuildContext context) => showDialog<int>(
  context: context,
  requestFocus: false,
  barrierColor: const Color(0x53000000),
  builder: (c) {
    final tablet = isLearningTablet(c);
    const labels = ['添加书籍', '本地文件', '微信文件', '网页/视频链接', '关联已有资料'];
    return LearningTheme(
      child: Dialog(
        alignment: MediaQuery.sizeOf(c).width >= 600
            ? Alignment.center
            : const Alignment(0, .56),
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.white,
        insetPadding: const EdgeInsets.symmetric(horizontal: 36, vertical: 18),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: tablet ? 500 : 350),
          child: SingleChildScrollView(
            child: Padding(
              padding: tablet
                  ? const EdgeInsets.fromLTRB(26, 10, 18, 18)
                  : const EdgeInsets.fromLTRB(21, 2, 11, 12),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          '添加资料',
                          style: TextStyle(
                            fontSize: tablet ? 21 : 18,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                      IconButton(
                        onPressed: () => Navigator.pop(c),
                        tooltip: '关闭',
                        icon: const LearningGlyph(Mark.close),
                      ),
                    ],
                  ),
                  for (var i = 0; i < labels.length; i++) ...[
                    InkWell(
                      onTap: () => Navigator.pop(c, i),
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          minHeight: tablet ? 78 : 53.5,
                        ),
                        child: Row(
                          children: [
                            SizedBox(
                              width: tablet ? 76 : 51,
                              height: tablet ? 65 : 44,
                              child: ArtTile(
                                'library_illustrations',
                                Rect.fromLTWH(0, i * 92.0, 106, 92),
                                fit: BoxFit.contain,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                labels[i],
                                style: TextStyle(
                                  fontWeight: FontWeight.w600,
                                  fontSize: tablet ? 19 : 14,
                                ),
                              ),
                            ),
                            LearningGlyph(Mark.right, size: tablet ? 15 : 12),
                            const SizedBox(width: 9),
                          ],
                        ),
                      ),
                    ),
                    if (i < 4)
                      Divider(
                        indent: tablet ? 88 : 63,
                        endIndent: 10,
                        height: .5,
                        thickness: .5,
                        color: _libraryDivider,
                      ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  },
);
