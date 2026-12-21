import 'dart:convert';

import 'note_graph.dart';
import 'note_canvas.dart';
import 'note_templates.dart';

const noteFigureKinds = ['lily', 'quadratic', 'cycle', 'flow', 'branches'];
const noteFormats = [
  'bold',
  'italic',
  'underline',
  'strike',
  'color',
  'background',
  'header',
  'list',
  'align',
  'indent',
  'link',
  'font',
  'size',
  'code',
];

/// Independent controls over the visible frame only. No source URLs, paths,
/// binary data or serialized editor operations are accepted as layout input.
const noteMediaFields = [
  'media_index',
  'alignment',
  'width',
  'automatic',
  'crop_top',
  'crop_bottom',
];

bool usesNotePen(Map input) =>
    const {'draw', 'edit_stroke'}.contains(input['action']) ||
    input['strokes'] != null ||
    (input['blocks'] is List &&
        (input['blocks'] as List).whereType<Map>().any((b) => b['circle'] != null));

int checkNoteMediaEdit(Map input) {
  final index = input['media_index'];
  if (index is! int || index < 0) throw const FormatException('请先读取笔记，以 media_index 指定媒体');
  final align = input['alignment'];
  if (align != null && !const ['left', 'center', 'right'].contains(align)) {
    throw const FormatException('对齐方式仅支持 left、center、right');
  }
  final width = input['width'];
  final automatic = input['automatic'];
  if ((automatic != null && (automatic != true || width != null)) ||
      (width != null && (width is! num || !width.isFinite || width < 96 || width > 2048))) {
    throw const FormatException('设置宽度 96 到 2048 或设 automatic=true 恢复自动缩放');
  }
  final top = input['crop_top'], bottom = input['crop_bottom'];
  if (top != null || bottom != null) {
    if (top is! num ||
        bottom is! num ||
        !top.isFinite ||
        !bottom.isFinite ||
        top < 0 ||
        bottom < 0 ||
        top + bottom >= 1) {
      throw const FormatException('请同时提供上、下裁剪比例，合计小于 1。都为 0 可还原。');
    }
  }
  if (align == null && width == null && automatic == null && top == null)
    throw const FormatException('请指定要调整的媒体样式');
  return index;
}

/// Only join an isolated word inside a generated definition. A poem, source
/// quotation, hard-wrapped excerpt or a code sample belongs to its author.
List<dynamic> prepareStudyDraft(List<dynamic> blocks, String source) {
  if (RegExp(r'原样|逐字|保留换行|按原文|照抄|摘录|代码').hasMatch(source)) {
    return blocks;
  }
  final definition = RegExp(r'([是指]|意为|意即)\r?\n([\u3400-\u9fff]{1,12})\r?\n(的意思|一词|这个词)');
  return blocks.map((item) {
    if (item is! Map || item['kind'] != 'paragraph') return item;
    final text = item['text'];
    if (text is! String ||
        !text.contains('\n') ||
        text.length > 8000 ||
        text.contains('```') ||
        source.contains(text))
      return item;
    final revised = text.replaceAllMapped(
      definition,
      (match) => source.contains(match[0]!) ? match[0]! : '${match[1]}${match[2]}${match[3]}',
    );
    if (text == revised ||
        (item['mark'] is String && !revised.contains(item['mark'] as String)))
      return item;
    return {...item, 'text': revised};
  }).toList();
}

/// Shape check on both sides of the device interrupt. Never accepts raw Delta,
/// file paths, embedded HTML or serialized drawing objects from a model.
List<NoteSection> checkedSections(
  Object? raw, {
  NoteTemplate? template,
  bool fromAuthor = false,
  String source = '',
}) {
  if (raw is! List || raw.isEmpty || raw.length > 100 || jsonEncode(raw).length > 48000) {
    throw const FormatException('请提供 1 至 100 个可编辑段落，一次不超过 48000 字符');
  }
  final sections = <NoteSection>[];
  for (final item in raw) {
    if (item is! Map ||
        !noteBlockKinds.contains(item['kind']) && !noteElementKinds.contains(item['kind'])) {
      throw const FormatException('段落类型不支持，请使用工具定义中的 kind');
    }
    final b = NoteSection.from(item);
    final kind = b['kind'];
    final text = b['text'];
    bool validText(dynamic s, int max) =>
        s is String && s.trim().isNotEmpty && s.length <= max;
    if (noteElementKinds.contains(kind)) {
      checkElementFields(b);
    } else if (kind == 'table' || kind == 'cues') {
      if (b.containsKey('columns')) {
        final header = b.remove('columns');
        final data = b['rows'];
        if (kind != 'table' ||
            header is! List ||
            header.length < 2 ||
            header.length > 12 ||
            header.any((s) => !validText(s, 80)) ||
            data is! List ||
            data.isEmpty) {
          throw const FormatException('table 的 columns 只写列名，rows 写数据行。cues 不加列名');
        }
        if (jsonEncode(header) == jsonEncode(data.first)) {
          throw const FormatException('表头只放 columns，不可在 rows 里重复');
        }
        b['rows'] = [header, ...data];
      } else if (kind == 'table' && fromAuthor) {
        throw const FormatException('table 必须另列 columns 表头（列名数组），rows 仅放数据。请保留所有数据行。');
      }
      final rows = b['rows'];
      if (rows is! List ||
          rows.isEmpty ||
          rows.length > 50 ||
          rows.first is! List ||
          (rows.first as List).length < 2 ||
          (rows.first as List).length > 12 ||
          (kind == 'cues' && (rows.first as List).length != 2) ||
          rows.any(
            (row) =>
                row is! List ||
                row.length != (rows.first as List).length ||
                row.any((s) => s is! String || s.length > 2000) ||
                (kind == 'cues' && row.any((s) => !validText(s, 2000))),
          )) {
        throw const FormatException('表格 rows 各行列数要相同，cues 每行需提供一个问题和对应的要点');
      }
      if (fromAuthor &&
          kind == 'cues' &&
          template == NoteTemplate.cornell &&
          rows.any((row) => !RegExp(r'[?？]').hasMatch(row.first as String))) {
        throw const FormatException('康奈尔左栏每行都要是可以遮住右栏独立回答的问句，请用问号结束，右栏保留对应的完整答案。');
      }
    } else if (kind == 'figure') {
      final shape = b['figure'];
      if (!noteFigureKinds.contains(shape)) {
        throw const FormatException('图形请使用 lily、quadratic、cycle、flow 或 branches');
      }
      if (b.containsKey('center') || (shape == 'branches' && fromAuthor)) {
        final center = b.remove('center');
        final leaves = b['labels'];
        if (shape != 'branches' ||
            !validText(center, 24) ||
            leaves is! List ||
            leaves.length < 2 ||
            leaves.length > 7 ||
            leaves.contains(center) ||
            leaves.toSet().length != leaves.length) {
          throw const FormatException('分类图请单列共同主题 center，labels 仅写 2 至 7 个并列项，不把其中一项当主题或重复主题');
        }
        b['labels'] = [center, ...leaves];
      }
      if (shape == 'quadratic') {
        final abc = b['coefficients'];
        if (abc is! List ||
            abc.length != 3 ||
            abc.any((n) => n is! num || !n.isFinite || n.abs() > 10000) ||
            (abc.first as num).abs() < .001) {
          throw const FormatException('二次函数需要 [a,b,c] 三个合理的系数，a 不能为零');
        }
        if (text is String) verifyGraphCaption(abc.cast<num>(), text);
      } else if (shape == 'lily') {
        // Anatomical anchors have fixed identities. A generated list of
        // arbitrary order would put a correct label on the wrong organ.
        b['labels'] = ['花被片', '花药', '花丝', '柱头', '花柱', '子房', '胚珠'];
      } else {
        final names = b['labels'];
        if (names is! List ||
            names.length < 2 ||
            names.length > 8 ||
            names.any((n) => !validText(n, 32))) {
          throw const FormatException('图解需提供 2 至 8 个节点短语 labels，每项不超过 32 字');
        }
      }
      final routes = b['routes'];
      if (routes != null &&
          (!const {'cycle', 'flow'}.contains(shape) ||
              routes is! List ||
              routes.length < 2 ||
              routes.length > 3 ||
              routes.any((s) => !validText(s, 18)))) {
        throw const FormatException('只有循环或流程图支持分支，请给出 2 到 3 条并行路线，每条不超过18字');
      }
      if (b['circle'] != null &&
          (b['labels'] is! List ||
              ![
                ...(b['labels'] as List),
                ...(routes as List? ?? const []),
              ].contains(b['circle']))) {
        throw const FormatException('只能圈出图中有可靠坐标的标签，其他图片请用户指出位置');
      }
      if (text != null && !validText(text, 160)) {
        throw const FormatException('请使用简短图注');
      }
    } else {
      if (!validText(text, 8000)) throw const FormatException('文字段落缺少 text 或超过 8000 字');
      if (b['mark'] != null &&
          (!validText(b['mark'], 300) || !(text as String).contains(b['mark'] as String))) {
        throw const FormatException('mark 必须是同一段 text 里逐字出现的重点短语');
      }
    }
    if (b['color'] != null && !notePalette.containsKey(b['color'])) {
      throw const FormatException('请从调色板选颜色');
    }
    sections.add(b);
  }
  bool has(String kind) => sections.any((b) => b['kind'] == kind);
  switch (template) {
    case NoteTemplate.cornell:
      if (!has('cues') || sections.last['kind'] != 'summary') {
        throw const FormatException('请用 cues 的每一行配对自测问题与答案，最后用 summary 总结。分组、图解和局部对照表可以保留。');
      }
      if (fromAuthor) {
        final answers = sections
            .where((b) => b['kind'] == 'cues')
            .expand((b) => b['rows'] as List)
            .map((r) => r[1] as String)
            .join()
            .length;
        // Keep requested source passages, poems, examples and graphs intact.
        // Count authored narrative and comparison cells, including cases where
        // a full lecture was put into several small tables before the cues.
        int explanation(NoteSection b) {
          if (b['kind'] == 'table') {
            return (b['rows'] as List).map((r) => (r as List).join()).join().length;
          }
          if (!const {'paragraph', 'bullet', 'step'}.contains(b['kind'])) return 0;
          final text = b['text'] as String;
          return source.contains(text) ? 0 : text.length;
        }

        final prose = sections.map(explanation).fold(0, (a, b) => a + b);
        final intro = sections.takeWhile((b) => b['kind'] != 'cues');
        final chapters = intro.where((b) => b['kind'] == 'heading').length;
        if ((chapters > 1 && intro.any((b) => explanation(b) > 0)) ||
            (prose > 120 && prose > answers * 1.25)) {
          throw const FormatException(
            '康奈尔右栏才是正文。请把第一节及后续各节的讲解直接放入 cues 的右栏，左栏逐行写自测题。删掉重复讲义，保留用户原文、补充图解及末尾 summary。',
          );
        }
      }
    case NoteTemplate.review:
      if (!has('wrong') || !has('correct') || !has('step')) {
        throw const FormatException('错题复盘需要 wrong 误答、step 推导与 correct 订正');
      }
    case NoteTemplate.grammar:
      if (!has('example') || !has('table') || !has('wrong') || !has('correct')) {
        throw const FormatException('语法精讲要有 example、table 对照和 wrong / correct 正误辨析');
      }
    case NoteTemplate.diagram:
      if (!has('figure') || !has('heading')) {
        throw const FormatException('手绘图解需要 figure 主图和 heading 小节');
      }
    case null:
      break;
  }
  return sections;
}

/// Keep free layouts flexible. If a solution actually contrasts a wrong answer
/// and worked steps, a reader must be able to locate the corrected result too.
void checkStudyRequests(String source, List<NoteSection> blocks) {
  if (source.length > 6000 || RegExp(r'不要|不用|无需|省略|不必|不需要|别画|不画|无须').hasMatch(source)) return;
  // Limit this to a direct request for yellow highlights on key phrases.
  // A different highlight colour or a table-only page may need a later edit.
  final wantsYellow = RegExp(
    r'(?:重点|关键词|考点|关键句)(?:内容|部分|词语)?(?:用|要|请|都|全部|加上|使用)?(?:标黄|黄色(?:高亮|底色|荧光笔))|(?:黄色高亮|标黄)(?:重点|关键词|考点|关键句)',
  );
  if (wantsYellow.hasMatch(source) &&
      !RegExp(r'不标黄|别标黄|仅在表格|只在表格|暂不|不加|原样|引用原文').hasMatch(source)) {
    final textBlocks = blocks.where(
      (b) => !const {'table', 'cues', 'figure'}.contains(b['kind']),
    );
    if (textBlocks.isNotEmpty && !textBlocks.any((b) => b['mark'] != null)) {
      throw const FormatException(
        '尚未保存。用户要求标黄重点，请在这次 create 的正文块中用 mark 精确标出相应短语，并保留其他内容、标题色和图中标注。',
      );
    }
  }
  if (RegExp(r'错题|误答|改错|订正|纠错').hasMatch(source) &&
      !RegExp(r'原文|摘录|只记|保留原样|暂不|不写|省去').hasMatch(source) &&
      blocks.any((b) => b['kind'] == 'wrong') &&
      blocks.any((b) => b['kind'] == 'step') &&
      !blocks.any((b) => b['kind'] == 'correct')) {
    throw const FormatException('已经列了误答和演算，请把最终正确结果独立标为 correct，方便对照。沿用原来的排版，避免重复。');
  }
  final wrong = blocks.indexWhere((b) => b['kind'] == 'wrong');
  if (wrong >= 0 &&
      blocks.any((b) => b['kind'] == 'step') &&
      RegExp(r'题目是|数学|求解|错题|误答|代入|验算|配方|解方程').hasMatch(source) &&
      RegExp(r'[0-9＝=²]').hasMatch(source) &&
      !RegExp(r'摘录|原文|只记|原样|先写错|误答在前|错答在前|先列错|先说错').hasMatch(source) &&
      !blocks
          .take(wrong)
          .any((b) => const {'example', 'paragraph', 'table', 'bullet'}.contains(b['kind']))) {
    throw const FormatException('在错答前用 example 交代原题的已知条件和求解目标。不要从错答或订正直接起笔，保留现有推导和图。');
  }
  final explicitLoop = RegExp(r'循环图|闭环图|(?:画|图)[^。！？\n]{0,18}(?:闭合回路|回到起点的箭头|形成闭环)');
  final figures = blocks.where((b) => b['kind'] == 'figure');
  if (figures.any((b) => b['figure'] == 'quadratic') &&
      blocks.any((b) => b['kind'] == 'wrong') &&
      RegExp(r'逐行|分步|推导|配方|逐步|解题过程').hasMatch(source) &&
      !blocks.any((b) => b['kind'] == 'step')) {
    throw const FormatException('题目要求给出演算过程。请用独立的 step 逐行写出等式，保留已知误答和订正，勿猜测做题人未写出的计算。');
  }
  if (explicitLoop.hasMatch(source) && !figures.any((b) => b['figure'] == 'cycle')) {
    throw const FormatException(
      '题目明确需要闭合循环图。请用 figure=cycle 表示回到起点的箭头，分支写入 routes，不要重复起点。保留其余内容。',
    );
  }
}

/// A short attribution in a historical comparison is easy to lose when the
/// author turns a sentence into column headings. Ask the author to reconcile
/// source vs draft once, before the device sees a mutation. Never generate
/// replacement text here or require these words in unrelated summaries.
List<String> missingStudyAttributions(String source, String title, List<NoteSection> blocks) {
  if (source.length > 6000 ||
      RegExp(r'省略|忽略|不(?:要|用|含|写|提|需要)|无需|去掉|只(?:选|摘|保留|写)|删除|匿名|隐去').hasMatch(source))
    return const [];
  final text = '$title\n${jsonEncode(blocks)}';
  final result = <String>{};
  final historical = RegExp(
    r'(春秋|战国|西汉|东汉|东晋|西晋|三国|南北朝|北魏|隋唐|五代|北宋|南宋|明清|清末|[秦汉晋隋唐宋元明清][朝代末初])'
    r'(?:时期|的|著名|科学家|数学家|文学家|发明家|诗人|画家|学者|大臣|工匠|史学家)*'
    r'([\u3400-\u9fff]{2,3}?)(?=的|发明|改进|编写|撰写|提出|著有|创作|主持|编著|发现|所著|所作|《)',
  );
  for (final m in historical.allMatches(source)) {
    final person = m[2]!;
    if (person.endsWith('时期') || person.endsWith('历史')) continue;
    if (!text.contains(m[1]!) || !text.contains(person)) result.add(m[0]!);
  }
  final authors = RegExp(
    r'(?:作者|诗人|作家|词人|编者)(?:[为是：:]|是我国)*\s*'
    r'((?:西汉|东汉|西晋|东晋|北宋|南宋|[秦汉晋隋唐宋元明清][朝代末初]?)?)(?:时期|的|著名|诗人|词人|作家)*\s*'
    r'([\u3400-\u9fff]{2,4})(?=[\s。！？，、,：；《]|$)',
  );
  for (final m in authors.allMatches(source)) {
    final dynasty = m[1]!, person = m[2]!;
    if (dynasty.isEmpty && !RegExp('[是为：:]').hasMatch(m[0]!)) continue;
    final period = dynasty.replaceFirst(RegExp(r'[朝代]$'), '');
    if (!text.contains(person) || !text.contains(period)) {
      result.add('${dynasty}${person}');
    }
  }
  return result.take(4).toList();
}

/// Negation of material (e.g. "不要添加背景") must not cancel an
/// explicit save. A draft-only request always overrides a prior grant.
bool noteDraftOnly(String text) => RegExp(
  r'(?:(?:别|不要|不用|无需|不需要|不必|不许|禁止|先不|不)(?:直接|自动|真的|实际|再|帮我)?(?:保存|存入|写入|落库|写进|记下|记录|记入|记到|新建笔记|创建笔记|改动笔记|操作笔记|修改笔记|记笔记|做笔记))|(?:只|仅)(?:要|需|想|给我|做|生成|提供|先|在|发在|用|看){0,4}(?:一份|个|笔记)?(?:草稿|预览|聊天|示范|示例)|仅供(?:查看|展示)|只给我看|别记了|别写了',
).hasMatch(text);

const noteComposeGuide = '''
用户明确要生成学习笔记时，调用 manage_notes 一次 create，用 title 加 blocks 写成能在设备重开的笔记。保存到默认位置时省略 notebook_id，不填 0 或猜数字，不必列目录。缺少工具、写入失败时诚实告知，禁止用脚本、临时文件或聊天表格冒充。把格式、重点、表格和图解随内容一同提交，设备直接画出 figure、标注和 circle，无需用脚本画图或另存图片。收到 saved 回执后本次新建即完成，不重复读写或再改稿。用户还有明确的分享要求时，再按回执中的笔记编号使用应用操作里的分享笔记 PDF，等待本人确认。用户取消分享时保留笔记，不重试。否则直接告知存到哪里。不要把同一标题再放进正文。只需要聊天草稿时不调用。
未指定模板时根据材料自由设计排版，不强套风格。先对照题目列出要解答的事项。逐一保全专名、时间、人物及其贡献、地点关系、数值、原例、限制和反例。文史题名、朝代和作者紧邻原文；比较技术时第一条交代来源与时代。关键事件按实际先后区分产生、成熟和发生作用的阶段，不为串联叙述凭空增添条件。
提交前检查表格短语、图中箭头、正文和结论是否相符。对概括性结论先找一个可能的反例。限定对象、人称与语境，讲侧重点时不排除其他可能。表格里的短语也要准确，不能把语气强弱换成无依据的次数、概率或百分比。只描述过去不说明后来是否仍在继续。区分“没有说明”和“说明没有”。例句独立放一行或加引号，保留句内标点，避免英文句号后紧接中文标点。
内容短就简明写清，长题按知识关系分组，重要的图靠近讲解。未指定题名时，用 6 到 12 字概括一个知识点，不拼接冒号副标题，算式、题干和错因都写入正文。成句解释用完整的 paragraph，不要为突出词义把句子截成几行，用 mark 行内强调。原诗、引文和题给代码保留分行。同级小标题同样式。标题偏深色，错题用红色区分错误、绿色标正确。一个知识点讲清一次，删去重复说明、课外延伸、空泛总结和自加小测。不要自报模板名和排版步骤。
有错例时只订正给出的错误，不另造错例。错因要能教会学生自查，直接指出两者差异和判据，例如将误答代入，说明哪条条件不满足。题目只给答案时，省略对做题过程的猜测以及“无法判断当时……”之类的说明。数学错题先用 example 写原题条件和所求，让遮住答案的学生能独立做题。原题不抄误答。之后用 wrong 保留误答，推导每一步独立写入 step，correct 写最终订正并附验算。涉及负号和括号，写出含括号的完整等式，复算每项符号、系数和补偿量。展开顶点式并代入检查三个作图系数、顶点、单位和图注。
每个 block 用 kind。heading 小标题、paragraph 正文、step 有序步骤、bullet 要点、check 清单、example 例句或原题、wrong 错误、correct 订正、summary 结论都使用纯文本 text。要求标黄时在创建时就填 mark，只选这段 text 中逐字出现的一小段重点，会直接标黄。其余段落可省略。不要 Markdown 标记、LaTeX 命令或重复步骤编号，公式用易读的 Unicode。title_color 指定标题颜色。
针对手机阅读，table 必须把表头单独写成 columns 字符串数组，只放两三个列名。rows 是二维字符串数组，只放实际数据行，不写表头。短语对齐，长解释放表外。仅在自测或康奈尔场景用 cues，使用 rows，每行恰好 [以问号结尾的独立自测问题,对应答案]，不加表头。figure 为可编辑局部图解，text 填短图注，明确要求循环图或闭环时必须用 cycle（flow 没有回到起点的箭头），节点尽量不超过六字，长说明放图外。百合花结构用 figure=lily，内置花被片/花药/花丝/柱头/花柱/子房/胚珠，用户要求红圈时 circle 填部位。二次函数 y=ax²+bx+c 用 figure=quadratic，coefficients=[a,b,c]，自动定位顶点。分类图 branches 单独填写 center（所有分支的共同主题），labels 只列 2 至 7 个同级分支。flow 有向过程、cycle 循环的 labels 则按顺序提供 2 至 8 个准确的简短节点，一条箭头表示前一步导致下一步。不可将并列的多个原因连成流程，避免简写致使动作主客体混乱。若过程有几条并行路线，仅把分流前的共同步骤放在 labels，另用 routes 列出 2 至 3 条简明分支，每条内部可用 →，不要串接并行节点。cycle 自动从各分支汇合回到起点。不要用示范图代替其他事物。
局部改已有笔记先 read 后用 revision。同一篇笔记多处格式调整一次 format 交齐，使用 read 返回的 note_id 和 revision。改标题颜色直接填 title_color，可同时用 old_text 指定唯一正文片段和 attributes（例如 {"background":"yellow"} 标黄，{"color":"green"} 改字色），多处改正文则把若干 {old_text,attributes} 放到 ranges。改表格整格时附上 table_index、row_index、column_index（从零起，含表头），old_text 按 read 逐字填写整格原文。可改字色、高亮、粗斜体、下划线、删除线与对齐。不要对同一旧版本并行修改。draw 仅使用有依据的 figure_index 与 circle 或明确的 points 纸面坐标。不要猜照片位置。从用户已提供的附件或本轮可见的成品中取标识，另用 attach 插入图片、视频或可视化。调整已插入媒体时先 read，再用 layout_media 带上 revision、media_index，可设 alignment、width（逻辑像素，视频保留插入尺寸）或 automatic=true 恢复自适应，裁剪按原图比例同时指定 crop_top、crop_bottom。不要猜媒体序号。危险操作等待设备确认，回执 status=saved 才可说保存成功。
''';
