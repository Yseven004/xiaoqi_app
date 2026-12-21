import 'package:flutter/material.dart';

import '../data/capability_models.dart';
import 'market_ui.dart';
import 'skill_presentation.dart';

enum MarketAuthoringTab { information, content, examples }

const marketSummaryLimit = 24;
const _marketIntroductionLimit = 20000;
String normalizeMarketSummary(String value) =>
    value.trim().replaceAll(RegExp(r'\s+'), ' ');

String marketRecordIntro(CapabilityRecord record) => marketIntro(
  record.description.trim().isEmpty
      ? record.presentation['introduction']?.toString() ?? ''
      : record.description,
  shortDescription: record.presentation['short_description'],
  curatedId: record.source['curated_capability_id'],
);

const mcpMarketDescriptions = {
  'github-repositories-readonly': '查看项目文件和提交记录，读懂最近的代码改动。',
};

String marketMcpIntro(
  McpConnectionRecord? connection,
  McpCatalogEntry? catalog,
) => marketIntro(
  mcpMarketDescriptions[catalog?.id ?? connection?.catalogId] ??
      catalog?.description ??
      '',
  shortDescription: connection?.presentation['short_description'],
);

// Generated packages can reuse their tool instructions as the public
// description. Read only the task here. Never write this back to SKILL.md.
typedef MarketTaskCopy = ({
  String summary,
  String introduction,
  String? skillName,
  String? skillPurpose,
});

final _invocation = RegExp(
  r'^当(?:用户)?(?:想要|想|希望|需要)?(.{1,120}?)时(?:调用|使用|触发)(?:此工具|该工具|此技能|该技能)?[：:，,。.\s]*',
);
final _parameters = RegExp(
  r'(?:^|[。；;，,\n])\s*(?:(?:输入参数|输出参数|参数说明|返回值)\s*[:：]|'
  r'(?:输入|输出|返回|参数)(?:\s*[:：])?\s*`?[a-z_]\w+(?=\s*(?:列表|数组|对象|字段|参数|[（(、,，:：`]|$))|'
  r'(?:[Ii]nputs?|[Oo]utputs?|[Rr]eturns?|[Pp]arameters?)\s*:)',
);
final _exercise = RegExp(
  r'^为?每([条段个句])([\u4e00-\u9fff]{1,8}?)生成一道(?:补全)?(填空|选择|判断|问答)题',
);

MarketTaskCopy? marketTaskCopy(String source) {
  final text = source.trim();
  final trigger = _invocation.firstMatch(text);
  final action = text.substring(trigger?.end ?? 0);
  final fields = _parameters.firstMatch(action);
  if (trigger == null && fields == null) return null;
  final end = fields?.start ?? action.length;
  final task = action
      .substring(0, action.startsWith('。', end) ? end + 1 : end)
      .trim();
  final intent = trigger?[1]?.trim();
  final purpose = intent ?? task;
  // Only describe the exercise and answer order if the author specified both.
  final exercise = _exercise.firstMatch(task);
  if (exercise != null &&
      RegExp(r'(?:^|[，。；、\s])答案(?:单独|统一|集中)?(?:放|列)在最后').hasMatch(task)) {
    final unit = exercise[1]!;
    final material = exercise[2]!;
    final type = exercise[3]!;
    return (
      summary: '把$material变成$type题，答案放在最后',
      introduction: '粘贴几$unit$material，每$unit生成一道$type题。先自己作答，再对照最后的答案复习。',
      skillName: '$material$type练习',
      skillPurpose: '每$unit$material出一道题，答案集中列在最后',
    );
  }
  return (
    summary: purpose,
    introduction: task.isEmpty ? purpose : task,
    skillName: null,
    skillPurpose: null,
  );
}

String marketIntro(
  String source, {
  Object? curatedId,
  Object? shortDescription,
}) {
  final supplied = normalizeMarketSummary(
    shortDescription is String ? shortDescription : '',
  );
  if (supplied.isNotEmpty && supplied.characters.length <= marketSummaryLimit) {
    return supplied;
  }
  if (curatedId == superNotesId) return superNotesIntro;
  final text = normalizeMarketSummary(
    marketTaskCopy(source)?.summary ?? source,
  );
  if (text.isEmpty) return '暂未提供简介';
  if (text.characters.length <= marketSummaryLimit) return text;
  final end = RegExp(r'[。！？；，]|[.!?,;](?=\s|$)').firstMatch(text)?.start;
  if (end != null && end > 0) {
    final firstPhrase = text.substring(0, end).trimRight();
    if (firstPhrase.characters.length < marketSummaryLimit) {
      return '$firstPhrase。';
    }
  }
  return '${text.characters.take(marketSummaryLimit - 1)}…';
}

const _inputFill = Color(0xFFEDF0F3);
const _inputLine = Color(0xFFD8DFE8);
const _sectionInk = Color(0xFF0E0E10);
const _secondaryInk = Color(0xFF505967);

class MarketAuthoringFields {
  final summary = TextEditingController();
  final introduction = TextEditingController();
  final developer = TextEditingController();
  final version = TextEditingController();
  final source = TextEditingController();
  final website = TextEditingController();
  final examples = List.generate(3, (_) => TextEditingController());

  Iterable<TextEditingController> get controllers => [
    summary,
    developer,
    version,
    source,
    website,
    ...examples,
    introduction,
  ];

  void restore(
    Map<String, dynamic> data, {
    String description = '',
    String initialDeveloper = '',
    String initialVersion = '',
    String initialSource = '',
    String initialWebsite = '',
  }) {
    summary.text = normalizeMarketSummary(
      data['short_description']?.toString() ?? description,
    );
    introduction.text = data['introduction']?.toString() ?? '';
    developer.text = data['display_developer']?.toString() ?? initialDeveloper;
    version.text = data['display_version']?.toString() ?? initialVersion;
    source.text = data['display_source']?.toString() ?? initialSource;
    website.text = data['project_url']?.toString() ?? initialWebsite;
    final prompts = data['examples'];
    for (var i = 0; i < examples.length; i++) {
      examples[i].text = prompts is List && i < prompts.length
          ? prompts[i].toString()
          : '';
    }
  }

  int get summaryLength =>
      normalizeMarketSummary(summary.text).characters.length;

  String? get introductionError =>
      introduction.text.length > _marketIntroductionLimit
      ? '详细介绍最多 20,000 个字符'
      : null;

  String? get informationError {
    if (developer.text.trim().length > 128) return '开发者最多 128 个字符。';
    if (version.text.trim().length > 128) return '版本最多 128 个字符。';
    if (source.text.trim().length > 1024) return '导入来源最多 1,024 个字符。';
    if (website.text.trim().length > 2048 || !validWebsite) {
      return '项目网站请填写 2,048 个字符以内的有效网页链接。';
    }
    return null;
  }

  String? get examplesError {
    for (var i = 0; i < examples.length; i++) {
      if (examples[i].text.trim().length > 500) {
        return '示例 ${i + 1} 最多 500 个字符。';
      }
    }
    return introductionError;
  }

  Map<String, dynamic> get presentation => {
    'short_description': normalizeMarketSummary(summary.text),
    'introduction': introduction.text,
    'display_developer': developer.text.trim(),
    'display_version': version.text.trim(),
    'display_source': source.text.trim(),
    'project_url': website.text.trim(),
    'examples': [
      for (final example in examples)
        if (example.text.trim().isNotEmpty) example.text.trim(),
    ],
  };

  bool get validWebsite {
    if (website.text.trim().isEmpty) return true;
    final uri = Uri.tryParse(website.text.trim());
    return uri != null &&
        const {'http', 'https'}.contains(uri.scheme) &&
        uri.host.isNotEmpty &&
        uri.userInfo.isEmpty;
  }

  void dispose() {
    for (final controller in controllers) {
      controller.dispose();
    }
  }
}

class MarketAuthoringFrame extends StatelessWidget {
  const MarketAuthoringFrame({
    required this.title,
    required this.back,
    required this.tab,
    required this.changeTab,
    required this.name,
    required this.fields,
    required this.kindLabel,
    required this.defaultIcon,
    required this.icon,
    this.catalogId,
    required this.content,
    required this.actions,
    this.changeIcon,
    this.onNameChanged,
    this.topAction,
    this.contentLabel = '内容',
    this.editable = true,
    this.feedback,
    this.drawer,
    this.scaffoldKey,
    super.key,
  });

  final String title, kindLabel, defaultIcon, contentLabel;
  final VoidCallback? back, changeIcon;
  final ValueChanged<String>? onNameChanged;
  final MarketAuthoringTab tab;
  final ValueChanged<MarketAuthoringTab> changeTab;
  final TextEditingController name;
  final MarketAuthoringFields fields;
  final Map<String, dynamic> icon;
  final String? catalogId;
  final Widget content, actions;
  final Widget? topAction, feedback, drawer;
  final GlobalKey<ScaffoldState>? scaffoldKey;
  final bool editable;

  @override
  Widget build(BuildContext context) => MarketInputFocusScope(
    child: Theme(
      data: marketTheme(context),
      child: Scaffold(
        key: scaffoldKey,
        backgroundColor: Colors.white,
        drawer: drawer,
        appBar: AppBar(
          backgroundColor: Colors.white,
          foregroundColor: _sectionInk,
          surfaceTintColor: Colors.transparent,
          scrolledUnderElevation: 0,
          centerTitle: true,
          title: Text(
            title,
            style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
          ),
          leading: IconButton(
            tooltip: '返回',
            onPressed: back,
            icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 19),
          ),
          actions: [
            if (topAction != null)
              Padding(
                padding: const EdgeInsets.only(right: 16),
                child: topAction!,
              ),
          ],
          bottom: const PreferredSize(
            preferredSize: Size.fromHeight(1),
            child: Divider(
              height: 1,
              color: _inputLine,
              indent: 16,
              endIndent: 16,
            ),
          ),
        ),
        body: SafeArea(
          top: false,
          bottom: false,
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 900),
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Column(
                        children: [
                          SkillPresentationIcon(
                            icon,
                            catalogId: catalogId,
                            size: 78,
                            defaultAsset: defaultIcon,
                          ),
                          if (changeIcon != null)
                            TextButton(
                              onPressed: editable ? changeIcon : null,
                              style: TextButton.styleFrom(
                                foregroundColor: _sectionInk,
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                minimumSize: const Size(78, 40),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 4,
                                ),
                              ),
                              child: const Text('更换图标'),
                            ),
                        ],
                      ),
                      const SizedBox(width: 18),
                      Expanded(
                        child: Column(
                          children: [
                            marketAuthoringField(
                              '名称',
                              name,
                              hint: '输入$kindLabel名称',
                              enabled: editable,
                              onChanged: onNameChanged,
                            ),
                            const SizedBox(height: 10),
                            ValueListenableBuilder(
                              valueListenable: fields.summary,
                              builder: (context, _, _) => marketAuthoringField(
                                '简介',
                                fields.summary,
                                hint: '一句话介绍用途',
                                enabled: editable,
                                count: fields.summaryLength,
                                readOnly: !editable,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 22),
                  _AuthoringTabs(
                    tab: tab,
                    contentLabel: contentLabel,
                    onChange: (value) {
                      FocusManager.instance.primaryFocus?.unfocus();
                      changeTab(value);
                    },
                  ),
                  const SizedBox(height: 19),
                  Offstage(
                    offstage: tab != MarketAuthoringTab.information,
                    child: _InformationFields(
                      fields: fields,
                      editable: editable,
                    ),
                  ),
                  Offstage(
                    offstage: tab != MarketAuthoringTab.content,
                    child: content,
                  ),
                  Offstage(
                    offstage: tab != MarketAuthoringTab.examples,
                    child: _ExampleFields(fields: fields, editable: editable),
                  ),
                  if (feedback != null) feedback!,
                ],
              ),
            ),
          ),
        ),
        bottomNavigationBar: MediaQuery.viewInsetsOf(context).bottom > 0
            ? null
            : SafeArea(
                top: false,
                child: Align(
                  alignment: Alignment.center,
                  heightFactor: 1,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 900),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: DecoratedBox(
                        decoration: const BoxDecoration(
                          border: Border(top: BorderSide(color: _inputLine)),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          child: SizedBox(
                            width: double.infinity,
                            child: actions,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
      ),
    ),
  );
}

class _AuthoringTabs extends StatelessWidget {
  const _AuthoringTabs({
    required this.tab,
    required this.contentLabel,
    required this.onChange,
  });

  final MarketAuthoringTab tab;
  final String contentLabel;
  final ValueChanged<MarketAuthoringTab> onChange;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: const BoxDecoration(
      border: Border(bottom: BorderSide(color: _inputLine)),
    ),
    child: Row(
      children: [
        for (final item in MarketAuthoringTab.values)
          Expanded(
            child: Semantics(
              selected: tab == item,
              child: InkWell(
                onTap: () => onChange(item),
                child: SizedBox(
                  height: 48,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      Center(
                        child: Text(
                          switch (item) {
                            MarketAuthoringTab.information => '资料',
                            MarketAuthoringTab.content => contentLabel,
                            MarketAuthoringTab.examples => '使用示例',
                          },
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: tab == item
                                ? FontWeight.w700
                                : FontWeight.w400,
                            color: tab == item ? _sectionInk : _secondaryInk,
                          ),
                        ),
                      ),
                      if (tab == item)
                        const Align(
                          alignment: Alignment.bottomCenter,
                          child: FractionallySizedBox(
                            widthFactor: .74,
                            child: SizedBox(
                              height: 3,
                              child: ColoredBox(color: _sectionInk),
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
  );
}

class _InformationFields extends StatelessWidget {
  const _InformationFields({required this.fields, required this.editable});

  final MarketAuthoringFields fields;
  final bool editable;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const Text('来源信息', style: marketAuthoringSection),
      const SizedBox(height: 10),
      for (final pair in [
        ('开发者', fields.developer),
        ('版本', fields.version),
        ('导入来源', fields.source),
      ])
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Row(
            children: [
              SizedBox(
                width: 90,
                child: Text(
                  pair.$1,
                  style: const TextStyle(color: _secondaryInk),
                ),
              ),
              Expanded(
                child: marketAuthoringField(
                  pair.$1,
                  pair.$2,
                  hideLabel: true,
                  enabled: editable,
                ),
              ),
            ],
          ),
        ),
      const SizedBox(height: 16),
      ValueListenableBuilder(
        valueListenable: fields.website,
        builder: (context, _, _) => marketAuthoringField(
          '项目网站',
          fields.website,
          hint: 'https://',
          keyboardType: TextInputType.url,
          enabled: editable,
          error: fields.validWebsite ? null : '请输入有效的网页链接',
        ),
      ),
      const SizedBox(height: 6),
      const Text('显示在详情页的「信息」中', style: TextStyle(color: _secondaryInk)),
    ],
  );
}

class _ExampleFields extends StatelessWidget {
  const _ExampleFields({required this.fields, required this.editable});

  final MarketAuthoringFields fields;
  final bool editable;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const Text('按此顺序显示在详情页', style: TextStyle(color: _secondaryInk)),
      const SizedBox(height: 13),
      for (var i = 0; i < fields.examples.length; i++) ...[
        marketAuthoringField(
          '示例 ${i + 1}',
          fields.examples[i],
          enabled: editable,
          maxLines: 2,
        ),
        const SizedBox(height: 12),
      ],
      const SizedBox(height: 4),
      ValueListenableBuilder(
        valueListenable: fields.introduction,
        builder: (context, _, _) => marketAuthoringField(
          '详细介绍',
          fields.introduction,
          hint: '介绍用途、适用场景或使用方式',
          error: fields.introductionError,
          enabled: editable,
          keyboardType: TextInputType.multiline,
          minLines: 4,
          maxLines: 10,
        ),
      ),
    ],
  );
}

const marketAuthoringSection = TextStyle(
  fontSize: 16,
  fontWeight: FontWeight.w700,
  color: _sectionInk,
);

Widget marketAuthoringField(
  String label,
  TextEditingController controller, {
  String? hint,
  String? error,
  TextInputType? keyboardType,
  int? count,
  int minLines = 1,
  int maxLines = 1,
  bool enabled = true,
  bool hideLabel = false,
  bool readOnly = false,
  bool obscure = false,
  ValueChanged<String>? onChanged,
}) {
  OutlineInputBorder border(Color color) => OutlineInputBorder(
    borderRadius: BorderRadius.circular(8),
    borderSide: BorderSide(color: color),
  );
  return Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      if (!hideLabel) ...[
        Text(
          label,
          style: const TextStyle(
            fontWeight: FontWeight.w600,
            color: _sectionInk,
          ),
        ),
        const SizedBox(height: 5),
      ],
      Semantics(
        label: label,
        child: TextField(
          key: ValueKey('market-authoring-$label'),
          controller: controller,
          enabled: enabled,
          readOnly: readOnly,
          obscureText: obscure,
          enableSuggestions: !obscure,
          autocorrect: !obscure,
          minLines: minLines,
          maxLines: maxLines,
          keyboardType: keyboardType,
          onChanged: onChanged,
          decoration: InputDecoration(
            hintText: hint,
            errorText: error,
            hintStyle: const TextStyle(color: _secondaryInk),
            isDense: true,
            filled: true,
            fillColor: _inputFill,
            border: border(_inputLine),
            enabledBorder: border(_inputLine),
            focusedBorder: border(_secondaryInk),
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 12,
              vertical: 11,
            ),
            suffixIconConstraints: count == null
                ? null
                : const BoxConstraints(minHeight: 42, minWidth: 48),
            suffixIcon: count == null
                ? null
                : Center(
                    widthFactor: 1,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      child: Text(
                        '$count/$marketSummaryLimit',
                        style: TextStyle(
                          color: count > marketSummaryLimit
                              ? Colors.red.shade800
                              : _secondaryInk,
                        ),
                      ),
                    ),
                  ),
          ),
        ),
      ),
      if (count != null && count > marketSummaryLimit)
        const Padding(
          padding: EdgeInsets.only(top: 4),
          child: Text(
            '请将简介精简到 24 字以内',
            style: TextStyle(color: Color(0xFFB3261E), fontSize: 12),
          ),
        ),
    ],
  );
}

Widget marketAuthoringButton(
  String text,
  VoidCallback? onPressed, {
  bool primary = false,
}) => marketDialogButton(
  text,
  onPressed,
  primary: primary,
  primaryColor: Colors.black,
  fontSize: 16,
  height: 44,
);

Widget marketAuthoringActions(Widget left, Widget right) => Row(
  children: [
    Expanded(child: left),
    const SizedBox(width: 12),
    Expanded(child: right),
  ],
);

class MarketDocumentEditor extends StatefulWidget {
  const MarketDocumentEditor({
    required this.controller,
    required this.enabled,
    super.key,
  });

  final TextEditingController controller;
  final bool enabled;

  @override
  State<MarketDocumentEditor> createState() => _MarketDocumentEditorState();
}

class _MarketDocumentEditorState extends State<MarketDocumentEditor> {
  final _scroll = ScrollController();
  static const _style = TextStyle(
    fontFamily: 'monospace',
    fontSize: 14,
    height: 1.65,
  );
  static const _gutterWidth = 46.0;
  static const _padding = 14.0;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: const Color(0xFFF8F9FA),
      border: Border.all(color: _inputLine),
      borderRadius: BorderRadius.circular(10),
    ),
    child: LayoutBuilder(
      builder: (context, constraints) => Stack(
        children: [
          Positioned(
            top: 1,
            bottom: 1,
            left: 1,
            width: _gutterWidth,
            child: ClipRRect(
              borderRadius: const BorderRadius.horizontal(
                left: Radius.circular(9),
              ),
              child: ExcludeSemantics(
                child: CustomPaint(
                  painter: _DocumentGutterPainter(
                    controller: widget.controller,
                    scroll: _scroll,
                    contentWidth:
                        (constraints.maxWidth - _gutterWidth - _padding * 2)
                            .clamp(1, double.infinity)
                            .toDouble(),
                    direction: Directionality.of(context),
                    scaler: MediaQuery.textScalerOf(context),
                  ),
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(left: _gutterWidth),
            child: TextField(
              controller: widget.controller,
              scrollController: _scroll,
              enabled: widget.enabled,
              autocorrect: false,
              enableSuggestions: false,
              minLines: 13,
              maxLines: 22,
              style: _style,
              decoration: const InputDecoration(
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                contentPadding: EdgeInsets.all(_padding),
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

class _DocumentGutterPainter extends CustomPainter {
  _DocumentGutterPainter({
    required this.controller,
    required this.scroll,
    required this.contentWidth,
    required this.direction,
    required this.scaler,
  }) : super(repaint: Listenable.merge([controller, scroll]));

  final TextEditingController controller;
  final ScrollController scroll;
  final double contentWidth;
  final TextDirection direction;
  final TextScaler scaler;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = const Color(0xFFF0F2F4),
    );
    canvas.drawLine(
      Offset(size.width - 1, 0),
      Offset(size.width - 1, size.height),
      Paint()..color = _inputLine,
    );
    final offset = scroll.hasClients ? scroll.offset : 0;
    final doc = TextPainter(
      text: TextSpan(
        text: controller.text.isEmpty ? ' ' : controller.text,
        style: _MarketDocumentEditorState._style,
      ),
      textDirection: direction,
      textScaler: scaler,
    )..layout(maxWidth: contentWidth);
    final number = TextPainter(
      textDirection: TextDirection.ltr,
      textScaler: scaler,
    );
    var index = 1;
    var newLine = true;
    for (final metric in doc.computeLineMetrics()) {
      final top =
          metric.baseline -
          metric.ascent +
          _MarketDocumentEditorState._padding -
          offset;
      if (top > size.height) break;
      if (newLine) {
        if (top + metric.height >= 0) {
          number.text = TextSpan(
            text: index.toString(),
            style: _MarketDocumentEditorState._style.copyWith(
              color: _secondaryInk,
            ),
          );
          number.layout(maxWidth: size.width - 6);
          number.paint(canvas, Offset(size.width - number.width - 8, top));
        }
        index++;
      }
      newLine = metric.hardBreak;
    }
    number.dispose();
    doc.dispose();
  }

  @override
  bool shouldRepaint(_DocumentGutterPainter oldDelegate) =>
      controller != oldDelegate.controller ||
      scroll != oldDelegate.scroll ||
      contentWidth != oldDelegate.contentWidth ||
      direction != oldDelegate.direction ||
      scaler != oldDelegate.scaler;
}
