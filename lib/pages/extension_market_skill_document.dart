part of 'extension_market_page.dart';

class _SkillSourcePreview extends StatefulWidget {
  const _SkillSourcePreview({this.source, this.asset});
  final String? source, asset;

  @override
  State<_SkillSourcePreview> createState() => _SkillSourcePreviewState();
}

class _SkillSourcePreviewState extends State<_SkillSourcePreview> {
  Future<String>? _source;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _load();
  }

  @override
  void didUpdateWidget(covariant _SkillSourcePreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.asset != widget.asset) _load();
  }

  void _load() {
    final asset = widget.asset;
    _source = asset == null
        ? null
        : DefaultAssetBundle.of(context).loadString(asset);
  }

  @override
  Widget build(BuildContext context) {
    final source = widget.source;
    if (source != null) return _preview(displaySkillText(source));
    if (_source == null) return const SizedBox.shrink();
    return FutureBuilder<String>(
      future: _source,
      builder: (_, snapshot) {
        if (snapshot.connectionState != ConnectionState.done)
          return _preview(null);
        if (snapshot.hasError) {
          return _preview(null, message: '原文暂时无法读取');
        }
        return _preview(snapshot.data == null ? null : displaySkillText(snapshot.data!));
      },
    );
  }

  Widget _preview(String? source, {String? message}) {
    final phone = !isLearningTablet(context);
    final lines = _documentLines(source ?? '').take(2).toList();
    return Material(
      color: _detailGroupColor,
      borderRadius: BorderRadius.circular(18),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: source == null
            ? null
            : () => _openSkillSource(context, source: source),
        child: Padding(
          padding: phone
              ? const EdgeInsets.fromLTRB(14, 10, 12, 10)
              : const EdgeInsets.fromLTRB(16, 13, 14, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'SKILL.md',
                      style: TextStyle(
                        fontSize: phone ? LearningPhone.body : 18,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  if (source != null) ...[
                    Text(
                      '查看全文',
                      style: phone
                          ? const TextStyle(fontSize: LearningPhone.caption)
                          : null,
                    ),
                    const SizedBox(width: 3),
                    marketIcon('caret-right', size: 14),
                  ],
                ],
              ),
              const SizedBox(height: 8),
              if (message != null)
                Text(message, style: const TextStyle(color: marketMuted))
              else if (source == null)
                const _SkillSourcePlaceholder()
              else
                for (final (i, line) in lines.indexed)
                  _sourceLine(
                    i + 1,
                    line,
                    wrap: false,
                    style: phone
                        ? _sourceStyle.copyWith(fontSize: LearningPhone.caption)
                        : _sourceStyle,
                  ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SkillSourcePlaceholder extends StatelessWidget {
  const _SkillSourcePlaceholder();

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      for (final width in [84.0, 128.0])
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Container(
            width: width,
            height: 8,
            decoration: BoxDecoration(
              color: const Color(0xFFDDDFE3),
              borderRadius: BorderRadius.circular(4),
            ),
          ),
        ),
    ],
  );
}

List<String> _documentLines(String source) =>
    source.split(RegExp(r'\r\n|\n|\r'));

typedef _SkillHeading = ({int line, int depth, String title});
typedef _SkillOutline = ({String? documentTitle, List<_SkillHeading> headings});

_SkillOutline _skillOutline(String source, List<String> lines) {
  final offset = _skillHeader.firstMatch(source)?.end ?? 0;
  final bodyStart = offset == 0
      ? 0
      : _documentLines(source.substring(0, offset)).length - 1;
  final body = [for (final line in lines.skip(bodyStart)) md.Line(line)];
  final positions = Map<md.Line, int>.identity();
  for (final (i, line) in body.indexed) {
    positions[line] = bodyStart + i;
  }
  final document = md.Document(
    encodeHtml: false,
    blockSyntaxes: [
      _AtxSourceHeading(positions),
      _SetextSourceHeading(positions),
    ],
  );
  final headings = <_SkillHeading>[];
  String? documentTitle;
  final headingsByLevel = RegExp(r'^h([1-6])$');
  for (final block in document.parseLineList(body).whereType<md.Element>()) {
    final depth = headingsByLevel.firstMatch(block.tag)?.group(1);
    final line = int.tryParse(block.attributes['source-line'] ?? '');
    if (depth == null || line == null) continue;
    final label = block.textContent.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (label.isEmpty) continue;
    if (depth == '1' && documentTitle == null && headings.isEmpty) {
      documentTitle = label;
    } else {
      headings.add((line: line, depth: int.parse(depth), title: label));
    }
  }
  return (documentTitle: documentTitle, headings: headings);
}

class _AtxSourceHeading extends md.HeaderSyntax {
  const _AtxSourceHeading(this.positions);
  final Map<md.Line, int> positions;

  @override
  md.Node parse(md.BlockParser parser) {
    final line = positions[parser.current];
    final node = super.parse(parser);
    if (line != null && node is md.Element) {
      node.attributes['source-line'] = '$line';
    }
    return node;
  }
}

class _SetextSourceHeading extends md.SetextHeaderSyntax {
  const _SetextSourceHeading(this.positions);
  final Map<md.Line, int> positions;

  @override
  md.Node? parse(md.BlockParser parser) {
    final line = positions[parser.linesToConsume.first];
    final node = super.parse(parser);
    if (line != null && node is md.Element) {
      node.attributes['source-line'] = '$line';
    }
    return node;
  }
}

const _sourceStyle = TextStyle(
  inherit: false,
  color: marketInk,
  fontFamily: 'monospace',
  fontSize: 13,
  height: 1.45,
);

Widget _sourceLine(
  int number,
  String line, {
  required bool wrap,
  TextStyle style = _sourceStyle,
  double gutter = 30,
  bool highlighted = false,
}) => ColoredBox(
  color: highlighted ? const Color(0xFFEAF2FE) : Colors.transparent,
  child: Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      SizedBox(
        width: gutter,
        child: ExcludeSemantics(
          child: Text(
            '$number',
            textAlign: TextAlign.end,
            style: style.copyWith(color: marketMuted),
          ),
        ),
      ),
      const SizedBox(width: 12),
      Expanded(
        child: Text(
          line.isEmpty ? ' ' : line,
          maxLines: wrap ? null : 1,
          softWrap: wrap,
          overflow: wrap ? TextOverflow.visible : TextOverflow.ellipsis,
          style: line == '---'
              ? style.copyWith(color: const Color(0xFF914B0B))
              : style,
        ),
      ),
    ],
  ),
);

Future<void> _openSkillSource(
  BuildContext context, {
  String? source,
  String? asset,
}) => Navigator.of(context).push<void>(
  _privateDetailRoute(context,
    builder: (_) => _SkillSourcePage(source: source, asset: asset),
  ),
);

class _SkillSourcePage extends StatefulWidget {
  const _SkillSourcePage({this.source, this.asset,this.title='SKILL.md'});
  final String? source, asset;
  final String title;

  @override
  State<_SkillSourcePage> createState() => _SkillSourcePageState();
}

class _SkillSourcePageState extends State<_SkillSourcePage> {
  late String? _source = _detailText(widget.source).isEmpty
      ? null
      : displaySkillText(widget.source!);
  late final _lines = _documentLines(_source!);
  late final _outline = _skillOutline(_source!, _lines);
  bool _reading = false;
  bool _failed = false;
  final _scroll = ScrollController();
  List<double> _offsets = const [];
  bool _outlineVisible = true;
  bool _showAllDepths = true;
  int? _highlightedLine;
  (double, TextScaler, TextDirection)? _lineLayout;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_source == null && !_reading && !_failed && widget.asset != null) {
      unawaited(_readAsset());
    }
  }

  Future<void> _readAsset() async {
    final asset = widget.asset;
    if (_reading || asset == null) return;
    setState(() {
      _reading = true;
      _failed = false;
    });
    String? contents;
    try {
      contents = await DefaultAssetBundle.of(context).loadString(asset);
    } catch (_) {
      // The viewer renders the same recoverable state for unreadable assets.
    }
    if (!mounted) return;
    setState(() {
      _reading = false;
      _failed = _detailText(contents).isEmpty;
      if (!_failed) _source = displaySkillText(contents!);
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _copy() async {
    try {
      await Clipboard.setData(ClipboardData(text: _source!));
      if (mounted) AppToast.show(context, '已复制全文');
    } on PlatformException {
      if (mounted) AppToast.show(context, '复制全文失败，请重试');
    }
  }

  void _jump(_SkillHeading heading) {
    if (!_scroll.hasClients || _offsets.isEmpty) return;
    final offset = _offsets[heading.line];
    _scroll.jumpTo(
      offset.clamp(0, _scroll.position.maxScrollExtent).toDouble(),
    );
    setState(() => _highlightedLine = heading.line);
  }

  Widget _outlineBody() => ListView(
    primary: false,
    padding: const EdgeInsets.fromLTRB(13, 6, 13, 12),
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(5, 8, 5, 9),
        child: Text(
          _outline.documentTitle ?? '目录',
          style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
        ),
      ),
      for (final heading in _outline.headings)
        if (heading.depth <= 3 || _showAllDepths)
          TextButton(
            onPressed: () => _jump(heading),
            style: TextButton.styleFrom(
              alignment: AlignmentDirectional.centerStart,
              padding: EdgeInsetsDirectional.fromSTEB(
                6.0 + 10 * (heading.depth - 1),
                6,
                5,
                6,
              ),
              minimumSize: const Size(0, 44),
            ),
            child: Text(heading.title),
          ),
      if (_outline.headings.any((heading) => heading.depth > 3))
        TextButton(
          onPressed: () => setState(() => _showAllDepths = !_showAllDepths),
          child: Text(_showAllDepths ? '收起深层标题' : '显示深层标题'),
        ),
    ],
  );

  Widget _document() => LayoutBuilder(
    builder: (context, bounds) {
      final scaler = MediaQuery.textScalerOf(context);
      final direction = Directionality.of(context);
      final gutter = math.max(
        24.0,
        scaler.scale(13) * (_lines.length.toString().length + 1) * .65,
      );
      final width = math.max(1.0, bounds.maxWidth - 32 - gutter - 12);
      final layout = (width, scaler, direction);
      if (_lineLayout != layout) {
        final painter = TextPainter(
          textDirection: direction,
          textScaler: scaler,
        );
        final offsets = <double>[0];
        for (final line in _lines) {
          painter.text = TextSpan(
            text: line.isEmpty ? ' ' : line,
            style: _sourceStyle,
          );
          painter.layout(maxWidth: width);
          offsets.add(offsets.last + painter.height);
        }
        painter.dispose();
        _offsets = offsets;
        _lineLayout = layout;
      }
      return SelectionArea(
        child: Scrollbar(
          controller: _scroll,
          child: ListView.builder(
            controller: _scroll,
            primary: false,
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
            itemCount: _lines.length,
            itemExtentBuilder: (i, _) => _offsets[i + 1] - _offsets[i],
            itemBuilder: (_, i) => _sourceLine(
              i + 1,
              _lines[i],
              wrap: true,
              gutter: gutter,
              highlighted: _highlightedLine == i,
            ),
          ),
        ),
      );
    },
  );

  @override
  Widget build(BuildContext context) {
    if (_source == null) {
      return Theme(
        data: marketTheme(context),
        child: Scaffold(
          backgroundColor: Colors.white,
          appBar: _detailAppBar(widget.title),
          body: SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: _reading
                  ? const _SkillSourcePlaceholder()
                  : _failed
                  ? TextButton(
                      onPressed: _readAsset,
                      child: const Text('原文暂时无法读取，重试'),
                    )
                  : const Text('此技能未提供 SKILL.md'),
            ),
          ),
        ),
      );
    }
    final hasOutline = _outline.headings.isNotEmpty;
    return Theme(
      data: marketTheme(context),
      child: Scaffold(
        backgroundColor: Colors.white,
        appBar: _detailAppBar(
          widget.title,
          topAction: IconButton(
            tooltip: '复制全文',
            onPressed: _copy,
            icon: const Icon(Icons.content_copy_outlined, size: 19),
          ),
        ),
        body: SafeArea(
          top: false,
          child: LayoutBuilder(
            builder: (context, bounds) {
              final wide = bounds.maxWidth >= 680;
              final showOutline = hasOutline && _outlineVisible;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (hasOutline)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        onPressed: () =>
                            setState(() => _outlineVisible = !_outlineVisible),
                        icon: const Icon(Icons.list, size: 18),
                        label: Text(_outlineVisible ? '收起目录' : '展开目录'),
                      ),
                    ),
                  if (showOutline && !wide)
                    SizedBox(
                      height: math.min(155, bounds.maxHeight * .3),
                      child: _outlineBody(),
                    ),
                  Expanded(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (showOutline && wide)
                          ColoredBox(
                            color: _detailGroupColor,
                            child: SizedBox(width: 207, child: _outlineBody()),
                          ),
                        Expanded(child: _document()),
                      ],
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}
