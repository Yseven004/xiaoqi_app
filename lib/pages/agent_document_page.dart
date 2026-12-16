import 'dart:async';
import 'package:flutter/material.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import '../widgets/pi_page.dart';
import 'package:flutter/services.dart';
import 'package:pi_resources/documents.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';
import '../config/api_config.dart';
import '../features/capabilities/presentation/capability_inline_label.dart';
import '../models/reader_pagination.dart';
import '../models/xiaoqi_document.dart';
import '../services/account_preferences.dart';
import '../widgets/login_input_focus.dart';
import '../widgets/reflow_document_pager.dart';

part 'agent_document_figures.dart';

class AgentDocumentPage extends StatefulWidget {
  const AgentDocumentPage({super.key, required this.article});
  final Article article;
  @override
  State<AgentDocumentPage> createState() => _DocumentState();
}

class _DocumentState extends State<AgentDocumentPage> {
  Article get article => widget.article;
  String get source => 'docs.$edition.${article.id}';
  final controls = ReflowPageControls();
  late final document = _buildDocument();
  late final preferences = SharedPreferences.getInstance();
  bool dark = false, paged = false, ready = false;
  double zoom = 1;
  FlowReaderAnchor? anchor, requested;
  ReaderPaginationProgress? progress;
  int revision = 0;
  Timer? pending;
  Color get ink => dark ? const Color(0xfff0f2f5) : const Color(0xff191c22);
  Color get paper => dark ? const Color(0xff181b20) : Colors.white;
  Color get link => dark ? const Color(0xff90baff) : const Color(0xff1b59b7);
  String get current => anchor?.blockId?.split('/').first ?? 'abstract';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final p = await preferences;
      if (!mounted) return;
      dark = p.getBool('docs.night') ?? false;
      paged = p.getBool('docs.paged') ?? false;
      zoom = (p.getDouble('docs.zoom') ?? 1).clamp(.85, 1.4);
      final position = readerAnchorFromJson(p.getString(source));
      if (position is FlowReaderAnchor &&
          position.sourceId == source &&
          document.chapters.first.blocks.any((b) => b.id == position.blockId)) {
        requested = anchor = position;
      }
    } catch (_) {
      /* Reading is also available without local preferences. */
    }
    if (mounted) setState(() => ready = true);
  }

  Future<void> _persist() async {
    final pos = anchor;
    try {
      final p = await preferences;
      if (pos != null) await p.setString(source, readerAnchorJson(pos));
      if (p.getBool('docs.night') != dark) await p.setBool('docs.night', dark);
      if (p.getBool('docs.paged') != paged) {
        await p.setBool('docs.paged', paged);
      }
      if (p.getDouble('docs.zoom') != zoom) {
        await p.setDouble('docs.zoom', zoom);
      }
    } catch (_) {}
  }

  @override
  void dispose() {
    pending?.cancel();
    if (ready) unawaited(_persist());
    super.dispose();
  }

  void _position(FlowReaderAnchor p) {
    if (!mounted || p == anchor) return;
    final was = current;
    anchor = p;
    if (was != current) setState(() {});
    pending?.cancel();
    pending = Timer(const Duration(milliseconds: 350), _persist);
  }

  void _goto(String id) => setState(() {
    requested = anchor = FlowReaderAnchor(
      sourceId: source,
      chapterId: article.id,
      blockId: id,
    );
    revision++;
  });
  XiaoqiDocument _buildDocument() {
    final blocks = <XiaoqiDocumentBlock>[];
    void block(
      String id,
      String text, [
      String kind = 'paragraph',
      int level = 0,
    ]) => blocks.add(
      XiaoqiDocumentBlock(
        id: id,
        kind: kind,
        text: text,
        level: level,
        attributes: kind == 'image' ? {'aspectRatio': '1.7'} : const {},
      ),
    );
    block('abstract', article.heading, 'heading', 1);
    block('abstract/intro', '摘要　${article.abstract}');
    int n = 0, fig = 0;
    for (final s in article.sections) {
      block(s.id, '${++n}   ${s.title}', 'heading', 2);
      for (final (i, p) in s.paragraphs.indexed) {
        block('${s.id}/p$i', p);
      }
      if (s.cite != null) block('${s.id}/ref', s.cite!.name, 'reader-action');
      if (s.figure != null) {
        block('${s.id}/diagram', s.figure!.caption, 'image');
        block(
          '${s.id}/caption',
          '图 ${++fig}　${s.figure!.caption} · 点按查看步骤',
          'caption',
        );
      }
      if (s.practice != null) {
        block('${s.id}/practice', '练习与模板', 'reader-action');
      }
    }
    block(
      '${article.sections.last.id}/sources',
      '实现依据　${article.sources}。',
      'caption',
    );
    return XiaoqiDocument(
      format: 'pi-document',
      title: article.title,
      author: 'π',
      language: 'zh-CN',
      chapters: [
        XiaoqiDocumentChapter(
          id: article.id,
          title: article.heading,
          href: article.path(),
          html: '',
          plainText: blocks.map((b) => b.text).join('\n'),
          order: 0,
          blocks: blocks,
        ),
      ],
    );
  }

  TextStyle _style(TextStyle original) {
    final size = switch (original.fontSize) {
      21 => 31.0,
      18 => 22.0,
      14 => 13.0,
      _ => 18.0,
    };
    return original.copyWith(
      fontFamily: 'PiDocumentSerif',
      fontSize: size * zoom,
      color: size == 13 ? ink.withValues(alpha: .72) : ink,
      height: size > 20 ? 1.42 : 1.85,
    );
  }

  Widget _block(
    BuildContext context,
    ReaderBlockSlice slice,
    ValueChanged<bool> select,
  ) {
    final b = slice.block;
    final id = b.id.split('/').first;
    if (b.kind == 'reader-action' || b.kind == 'image') {
      final s = article.sections.firstWhere((s) => s.id == id);
      if (b.kind == 'image') {
        return Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: _DiagramView(s.figure!, ink, link),
        );
      }
      if (b.id.endsWith('/practice')) {
        return Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton.icon(
            icon: const Icon(Icons.code),
            label: Text(b.text),
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute<void>(
                builder: (ctx) => Theme(
                  data: Theme.of(context),
                  child: _Practice(s.practice!),
                ),
              ),
            ),
          ),
        );
      }
      final cite = s.cite!;
      return SizedBox(
        height: 48,
        child: Row(
          children: [
            Text('参阅  ', style: TextStyle(color: ink.withValues(alpha: .68))),
            CapabilityInlineLabel(
              name: cite.name,
              role: '外部网页',
              style: const TextStyle(fontSize: 16),
              color: link,
              inTextSpan: false,
              iconBuilder: (size) =>
                  Icon(Icons.language, size: size, color: link),
              onTap: () => _open(cite),
            ),
          ],
        ),
      );
    }
    final h = b.kind == 'heading', caption = b.kind == 'caption';
    final style = _style(
      TextStyle(
        fontSize: h
            ? (b.level == 1 ? 21 : 18)
            : caption
            ? 14
            : 17,
        fontWeight: h ? FontWeight.bold : FontWeight.normal,
      ),
    );
    final intro =
        b.id == 'abstract/intro' &&
        !slice.continuation &&
        slice.text.startsWith('摘要　');
    return Semantics(
      header: h,
      child: Padding(
        padding: EdgeInsets.only(
          top: h && !slice.continuation ? 10 : 0,
          bottom: h ? (slice.continuation ? 6 : 10) : 12,
        ),
        child: Text.rich(
          TextSpan(
            children: [
              if (intro)
                const TextSpan(
                  text: '摘要　',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
              TextSpan(text: intro ? slice.text.substring(3) : slice.text),
            ],
          ),
          style: style,
          textAlign: caption && !b.id.endsWith('/sources')
              ? TextAlign.center
              : TextAlign.start,
        ),
      ),
    );
  }

  Future<void> _open(Citation c) async {
    try {
      if (await launchUrl(
        Uri.parse(c.url),
        mode: LaunchMode.externalApplication,
      )) {
        return;
      }
    } catch (_) {}
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text('无法打开网页，请检查网络'),
          action: SnackBarAction(label: '重试', onPressed: () => _open(c)),
        ),
      );
    }
  }

  Future<void> _share(BuildContext ctx) async {
    final paths = {
      '分享本篇': article.path(),
      '分享当前章节': article.path(current),
      '分享全部文档': '/docs/',
    };
    const icons = [
      PhosphorIconsRegular.fileText,
      PhosphorIconsRegular.listBullets,
      PhosphorIconsRegular.books,
    ];
    final selected = await showPiMenuCard<(String, bool)>(
      ctx,
      width: 246,
      builder: (menu) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final (i, e) in paths.entries.indexed)
            Row(
              children: [
                Expanded(
                  child: _line(
                    icons[i],
                    e.key,
                    () => Navigator.pop(menu, (e.value, false)),
                  ),
                ),
                IconButton(
                  tooltip: '复制${e.key.substring(2)}链接',
                  icon: Icon(PhosphorIconsRegular.copy, size: 21, color: ink),
                  onPressed: () => Navigator.pop(menu, (e.value, true)),
                ),
                const SizedBox(width: 5),
              ],
            ),
        ],
      ),
    );
    if (selected == null || !ctx.mounted) return;
    final base = Uri.parse(ApiConfig.capabilitiesBaseUrl);
    final url = '${base.origin}${selected.$1}';
    try {
      if (!selected.$2) {
        final box = ctx.findRenderObject()! as RenderBox;
        await SharePlus.instance.share(
          ShareParams(
            text: url,
            sharePositionOrigin: box.localToGlobal(Offset.zero) & box.size,
          ),
        );
        return;
      }
      await Clipboard.setData(ClipboardData(text: url));
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('链接已复制')));
      }
    } catch (_) {
      if (ctx.mounted) {
        await showDialog<void>(
          context: ctx,
          builder: (_) => AlertDialog(
            title: const Text('请手动复制链接'),
            content: SelectableText(url),
          ),
        );
      }
    }
  }

  Widget _line(
    IconData icon,
    String name,
    VoidCallback onTap, {
    bool checked = false,
  }) => InkWell(
    onTap: onTap,
    child: Container(
      constraints: const BoxConstraints(minHeight: 49),
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 9),
      child: Row(
        children: [
          Icon(icon, size: 21, color: ink),
          const SizedBox(width: 14),
          Expanded(
            child: Text(name, style: TextStyle(fontSize: 16, color: ink)),
          ),
          if (checked) Icon(PhosphorIconsRegular.check, size: 19, color: ink),
        ],
      ),
    ),
  );

  Future<void> _options(BuildContext button) async {
    final choice = await showPiMenuCard<int>(
      button,
      width: 216,
      builder: (menu) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _line(
            PhosphorIconsRegular.listBullets,
            '目录',
            () => Navigator.pop(menu, 0),
          ),
          _line(
            PhosphorIconsRegular.bookOpen,
            '左右翻页',
            () => Navigator.pop(menu, 1),
            checked: paged,
          ),
          _line(
            PhosphorIconsRegular.scroll,
            '连续滚动',
            () => Navigator.pop(menu, 2),
            checked: !paged,
          ),
          StatefulBuilder(
            builder: (context, update) {
              final size = (18 * zoom).round();
              Widget step(int delta) => IconButton(
                tooltip: delta > 0 ? '放大字号' : '缩小字号',
                icon: Icon(
                  delta > 0
                      ? PhosphorIconsRegular.plus
                      : PhosphorIconsRegular.minus,
                  size: 18,
                ),
                color: ink,
                onPressed: size + delta < 15 || size + delta > 25
                    ? null
                    : () {
                        if (!mounted) return;
                        setState(() {
                          requested = anchor;
                          revision++;
                          zoom = ((size + delta) / 18).clamp(.85, 1.4);
                        });
                        update(() {});
                      },
              );
              return Padding(
                padding: const EdgeInsets.only(left: 18, right: 6),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        '字号',
                        style: TextStyle(fontSize: 16, color: ink),
                      ),
                    ),
                    step(-1),
                    Text('$size', style: TextStyle(color: ink)),
                    step(1),
                  ],
                ),
              );
            },
          ),
        ],
      ),
    );
    if (!mounted || choice == null || !button.mounted) return;
    if (choice == 0) {
      final id = await showPiMenuCard<String>(
        button,
        width: 276,
        builder: (menu) => Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (id, name) in _sections)
              InkWell(
                onTap: () => Navigator.pop(menu, id),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 18,
                    vertical: 13,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          name,
                          style: TextStyle(fontSize: 16, color: ink),
                        ),
                      ),
                      if (current == id)
                        Icon(PhosphorIconsRegular.check, color: ink, size: 19),
                    ],
                  ),
                ),
              ),
          ],
        ),
      );
      if (mounted && id != null) _goto(id);
    } else if (paged != (choice == 1)) {
      setState(() {
        requested = anchor;
        revision++;
        paged = choice == 1;
        progress = null;
      });
    }
  }

  List<(String, String)> get _sections => [
    ('abstract', '摘要'),
    for (final s in article.sections) (s.id, s.title),
  ];

  Widget _toc() => ListView(
    padding: const EdgeInsets.symmetric(vertical: 24),
    children: [
      for (final (id, name) in _sections)
        InkWell(
          onTap: () => _goto(id),
          child: Container(
            padding: const EdgeInsets.fromLTRB(16, 12, 10, 12),
            decoration: BoxDecoration(
              border: Border(
                left: BorderSide(
                  color: id == current ? ink : ink.withValues(alpha: .12),
                  width: 2,
                ),
              ),
            ),
            child: Text(
              name,
              style: TextStyle(
                color: id == current ? ink : ink.withValues(alpha: .63),
                fontWeight: id == current ? FontWeight.w600 : null,
              ),
            ),
          ),
        ),
    ],
  );
  @override
  Widget build(BuildContext context) {
    final base = Theme.of(context);
    final theme = base.copyWith(
      colorScheme: ColorScheme.fromSeed(
        seedColor: link,
        brightness: dark ? Brightness.dark : Brightness.light,
        surface: paper,
      ),
      scaffoldBackgroundColor: paper,
      textTheme: base.textTheme.apply(bodyColor: ink, displayColor: ink),
      iconTheme: IconThemeData(color: ink),
    );
    final p = progress;
    return Theme(
      data: theme,
      child: Builder(
        builder: (ctx) => Scaffold(
          backgroundColor: paper,
          appBar: AppBar(
            backgroundColor: paper,
            surfaceTintColor: Colors.transparent,
            foregroundColor: ink,
            systemOverlayStyle: dark
                ? SystemUiOverlayStyle.light
                : SystemUiOverlayStyle.dark,
            elevation: 0,
            scrolledUnderElevation: 0,
            centerTitle: false,
            toolbarHeight: PiPageLayout(ctx).tablet ? 64 : 58,
            leading: IconButton(
              tooltip: MaterialLocalizations.of(ctx).backButtonTooltip,
              icon: const Icon(PhosphorIconsRegular.arrowLeft, size: 25),
              onPressed: () => Navigator.maybePop(ctx),
            ),
            titleSpacing: 0,
            title: Text(
              'Agent 系统组件',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: PiPageLayout(ctx).tablet ? 21 : 18,
                fontWeight: FontWeight.w600,
                color: ink,
              ),
            ),
            actions: [
              IconButton(
                tooltip: '暗夜模式',
                isSelected: dark,
                onPressed: () => setState(() => dark = !dark),
                icon: Icon(
                  dark ? PhosphorIconsRegular.sun : PhosphorIconsRegular.moon,
                  size: 24,
                  color: ink,
                ),
              ),
              Builder(
                builder: (button) => IconButton(
                  tooltip: '分享',
                  onPressed: () => _share(button),
                  icon: Icon(PhosphorIconsRegular.export, size: 24, color: ink),
                ),
              ),
              Builder(
                builder: (button) => IconButton(
                  tooltip: '阅读选项',
                  onPressed: () => _options(button),
                  icon: Icon(
                    PhosphorIconsRegular.dotsThree,
                    size: 26,
                    color: ink,
                  ),
                ),
              ),
              const SizedBox(width: 7),
            ],
          ),
          body: SafeArea(
            top: false,
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1060),
                child: LayoutBuilder(
                  builder: (ctx, bounds) {
                    final wide = bounds.maxWidth >= 880;
                    return Row(
                      children: [
                        Expanded(
                          child: Column(
                            children: [
                              Expanded(
                                child: !ready
                                    ? const SizedBox()
                                    : ReflowDocumentPager(
                                        controls: controls,
                                        document: document,
                                        sourceId: source,
                                        initialChapterId: article.id,
                                        initialAnchor: requested,
                                        navigationRevision: revision,
                                        mode: paged
                                            ? ReaderPaginationMode.horizontal
                                            : ReaderPaginationMode.vertical,
                                        verticalPadding: EdgeInsets.symmetric(
                                          horizontal: wide ? 44 : 20,
                                          vertical: wide ? 32 : 18,
                                        ),
                                        verticalBackground: paper,
                                        textStyleBuilder: _style,
                                        blockBuilder: _block,
                                        onAnchorChanged: _position,
                                        onProgressChanged: (v) {
                                          if (mounted &&
                                              (progress?.currentScreenPage !=
                                                      v.currentScreenPage ||
                                                  progress?.screenPageCount !=
                                                      v.screenPageCount)) {
                                            setState(() => progress = v);
                                          }
                                        },
                                      ),
                              ),
                              if (paged && p != null && p.screenPageCount > 1)
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    IconButton(
                                      tooltip: '上一页',
                                      onPressed: p.currentScreenPage <= 1
                                          ? null
                                          : () => controls.goTo(
                                              p.currentScreenPage - 1,
                                            ),
                                      icon: const Icon(
                                        PhosphorIconsRegular.caretLeft,
                                        size: 21,
                                      ),
                                    ),
                                    Text(
                                      '${p.currentScreenPage} / ${p.screenPageCount}',
                                      style: TextStyle(color: ink),
                                    ),
                                    IconButton(
                                      tooltip: '下一页',
                                      onPressed:
                                          p.currentScreenPage >=
                                              p.screenPageCount
                                          ? null
                                          : () => controls.goTo(
                                              p.currentScreenPage + 1,
                                            ),
                                      icon: const Icon(
                                        PhosphorIconsRegular.caretRight,
                                        size: 21,
                                      ),
                                    ),
                                  ],
                                ),
                            ],
                          ),
                        ),
                        if (wide) SizedBox(width: 222, child: _toc()),
                      ],
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
