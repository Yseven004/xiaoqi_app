import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../features/capabilities/data/capability_cloud_sync.dart';
import '../services/local_knowledge_service.dart';
import '../widgets/login_input_focus.dart';
import 'book_sources_page.dart';
import 'note_editor_page.dart';

class LocalKnowledgeSearchPage extends StatefulWidget {
  const LocalKnowledgeSearchPage({super.key, this.service});
  final LocalKnowledgeService? service;
  @override
  State<LocalKnowledgeSearchPage> createState() =>
      _LocalKnowledgeSearchPageState();
}

class _LocalKnowledgeSearchPageState extends State<LocalKnowledgeSearchPage>
    with WidgetsBindingObserver, LoginInputFocus {
  final _query = TextEditingController();
  final _focus = FocusNode();
  @override
  Iterable<(FocusNode, TextEditingController)> get loginFields => [
    (_focus, _query),
  ];
  LocalKnowledgeService? _service;
  List<KnowledgeHit> _hits = [];
  String _status = '';
  int _generation = 0;
  final _session = CapabilityCloudSync.instance.emailSessionRevision;

  @override
  void initState() {
    super.initState();
    _session.addListener(_accountChanged);
  }

  void _accountChanged() {
    _generation++;
    _query.clear();
    _focus.unfocus();
    setState(() {
      _hits = [];
      _service = null;
      _status = '';
    });
  }

  Future<void> _search() async {
    _focus.unfocus();
    final generation = ++_generation;
    final query = _query.text.trim();
    setState(() {
      _hits = [];
      _status = query.isEmpty ? '' : '正在本机检索…';
    });
    if (query.isEmpty) return;
    bool cancelled() => !mounted || generation != _generation;
    try {
      final service = widget.service ?? await LocalKnowledgeService.open();
      final results = await service.search(query, cancelled: cancelled);
      if (cancelled()) return;
      setState(() {
        _service = service;
        _hits = results.hits;
        _status = [
          if (_hits.isEmpty) '没有找到足够相关的原文。',
          if (results.unavailable > 0)
            '${results.unavailable} 个来源缺少可提取的文字或暂时无法读取。',
        ].join(' ');
      });
    } on Object {
      if (!cancelled()) setState(() => _status = '本机检索未完成，请确认当前账号后重试。');
    }
  }

  Future<void> _open(KnowledgeHit hit, {bool fullSource = false}) async {
    _focus.unfocus();
    final revision = _session.value;
    try {
      final source = await _service!.resolve(hit);
      if (!mounted || revision != _session.value) return;
      if (source == null) throw StateError('source changed');
      final Widget page;
      if (source.noteId != null && fullSource) {
        page = NoteEditorPage(noteId: source.noteId);
      } else if (source.format == 'pdf') {
        page = PdfSourceReaderPage(
          path: source.filePath!,
          title: source.title,
          initialPage: hit.page ?? 1,
        );
      } else if (source.format == 'epub' && fullSource) {
        page = EpubSourceReaderPage.attachment(
          path: source.filePath!,
          title: source.title,
          chapterId: hit.chapter,
        );
      } else {
        final text = await _service!.originalSection(hit);
        if (!mounted || revision != _session.value) return;
        if (text == null) throw StateError('source changed');
        page = _OriginalSection(
          hit: hit,
          text: text,
          openSource: source.noteId != null || source.format == 'epub'
              ? () => _open(hit, fullSource: true)
              : null,
        );
      }
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => ValueListenableBuilder<int>(
            valueListenable: _session,
            builder: (context, current, _) => current == revision
                ? page
                : Scaffold(
                    appBar: AppBar(),
                    body: const Center(child: Text('账号已切换，请重新检索。')),
                  ),
          ),
        ),
      );
    } on Object {
      if (mounted) {
        setState(() {
          _hits = [];
          _status = '来源已更改或暂时不可读取，请重新检索。';
        });
      }
    }
  }

  @override
  void dispose() {
    _generation++;
    _session.removeListener(_accountChanged);
    _focus.dispose();
    _query.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('知识检索')),
    body: SafeArea(
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onTap: _focus.unfocus,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: TextField(
                controller: _query,
                focusNode: _focus,
                textInputAction: TextInputAction.search,
                onTapOutside: (_) => _focus.unfocus(),
                onSubmitted: (_) => _search(),
                decoration: InputDecoration(
                  labelText: '搜索本机书籍、文档和笔记',
                  suffixIcon: IconButton(
                    icon: const Icon(Icons.search),
                    tooltip: '检索',
                    onPressed: _search,
                  ),
                ),
              ),
            ),
            if (_status.isNotEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 8,
                ),
                child: Semantics(liveRegion: true, child: Text(_status)),
              ),
            Expanded(
              child: ListView.builder(
                itemCount: _hits.length,
                itemBuilder: (_, index) {
                  final hit = _hits[index];
                  return ListTile(
                    title: Text(hit.source.title),
                    isThreeLine: true,
                    subtitle: Text(
                      '${hit.label} · 第 ${hit.start + 1} 字\n${hit.excerpt.trim()}',
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                    ),
                    onTap: () => _open(hit),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class _OriginalSection extends StatefulWidget {
  const _OriginalSection({
    required this.hit,
    required this.text,
    this.openSource,
  });
  final KnowledgeHit hit;
  final String text;
  final VoidCallback? openSource;
  @override
  State<_OriginalSection> createState() => _OriginalSectionState();
}

class _OriginalSectionState extends State<_OriginalSection> {
  bool _expanded = false;
  @override
  Widget build(BuildContext context) {
    final hit = widget.hit, text = widget.text, openSource = widget.openSource;
    final from = _expanded ? 0 : math.max(0, hit.start - 240);
    final end = hit.start + hit.excerpt.length;
    final to = _expanded ? text.length : math.min(end + 1800, text.length);
    return Scaffold(
      appBar: AppBar(
        title: Text(hit.source.title),
        actions: [
          if (openSource != null)
            IconButton(
              tooltip: '打开完整原文',
              onPressed: openSource,
              icon: const Icon(Icons.open_in_new),
            ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Text(hit.label, style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 12),
          SelectableText.rich(
            TextSpan(
              children: [
                TextSpan(text: text.substring(from, hit.start)),
                TextSpan(
                  text: hit.excerpt,
                  style: TextStyle(
                    backgroundColor: Theme.of(
                      context,
                    ).colorScheme.secondaryContainer,
                  ),
                ),
                TextSpan(text: text.substring(end, to)),
              ],
            ),
          ),
          if (from > 0 || to < text.length)
            TextButton(
              onPressed: () => setState(() => _expanded = true),
              child: const Text('显示本节全文'),
            ),
        ],
      ),
    );
  }
}
