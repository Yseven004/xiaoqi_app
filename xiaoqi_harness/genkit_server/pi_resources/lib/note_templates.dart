/// The editor and the skill share one set of examples. Examples are never
/// substituted for a missing model response.
enum NoteTemplate {
  diagram(
    '手绘图解',
    '花的结构与传粉',
    'green',
    '让带标注的主图处在前部，围绕实际部位、机制或时间顺序组织说明。引线标到实物。循环过程应选闭合的 cycle，分支用 branches。图外用 step、paragraph 讲明关系，重点用 mark。',
  ),
  cornell(
    '康奈尔笔记',
    '第一次工业革命',
    'ochre',
    '第一组知识点就用 cues 双栏。将各主题直接写成 rows，每行左栏用可独立自测的问句（以问号结尾），右栏是完整讲解。不要先写正文各章节再附自测题。可拆成多组 cues，原诗、图、时间轴、公式或小对照表可穿插在相关问答旁。末尾 summary 用一句话提炼联系。',
  ),
  review(
    '错题复盘',
    '二次函数的顶点',
    'blue',
    '原题 example、原误答 wrong，指出错在何处和判定依据，用 step 分行订正、correct 给正确结果。作图时标清关键量和单位，函数图标顶点与对称轴。最后一步代回原式验算。每行尽量只放一个式子。',
  ),
  grammar(
    '语法精讲',
    '定语从句',
    'violet',
    '原始例句 example 紧邻讲解，mark 标出语法点。比较用法用两三列的 table，列名单列 columns，只在表中放短例句片段，完整例句放表外。紧邻给出 wrong 错误原句、correct 正确句并解释原因。',
  );

  const NoteTemplate(this.label, this.title, this.accent, this.guide);
  final String label, title, accent, guide;
  static const version = 1;
  static NoteTemplate? parse(Object? id) => values.where((t) => t.name == id).firstOrNull;

  String get examplePath => 'examples/$name-v$version';
  String get previewAsset =>
      'xiaoqi_harness/genkit_server/pi_resources/note_examples/$name-v$version.png';
  String get tag => '超级笔记 · $label';
}

/// A subject matching a demonstration does not select that template.
NoteTemplate? requestedNoteTemplate(Object? id, String prompt) {
  final selected = NoteTemplate.parse(id);
  if (selected != null) return selected;
  if (RegExp(r'不用模板|不套模板|不指定模板|不要套|自由排版').hasMatch(prompt)) return null;
  return NoteTemplate.values
      .where((t) => prompt.contains(t.label) && !prompt.contains('不要' + t.label))
      .firstOrNull;
}

const noteEditorProtocol = 1;
const notePalette = <String, int>{
  'ink': 0xff252726,
  'green': 0xff185636,
  'ochre': 0xff794c16,
  'blue': 0xff194790,
  'violet': 0xff65388d,
  'red': 0xffae312e,
  'teal': 0xff056865,
  'orange': 0xffae4c14,
  'yellow': 0xffffed92,
};
// Named background colours should keep black text legible. Both manual
// editing and the device operation use this palette. Explicit RGB is retained.
const noteHighlights = <String, int>{
  'yellow': 0xffffed92,
  'green': 0xffd6f2be,
  'blue': 0xffc4e4ff,
  'violet': 0xffe5d3ff,
  'red': 0xffffd0ce,
  'ink': 0xffe6e8eb,
  'ochre': 0xfff1e4cb,
  'teal': 0xffc4eee9,
  'orange': 0xffffddbe,
};
const noteBlockKinds = [
  'heading',
  'paragraph',
  'step',
  'bullet',
  'check',
  'example',
  'wrong',
  'correct',
  'summary',
  'table',
  'cues',
  'figure',
];

typedef NoteSection = Map<String, dynamic>;

/// A figure is one illustration, never the whole page.
const noteExamples = <NoteTemplate, List<NoteSection>>{
  NoteTemplate.diagram: [
    {'kind': 'heading', 'text': '一、花的基本结构'},
    {
      'kind': 'figure',
      'figure': 'lily',
      'text': '百合花纵剖图',
      'labels': ['花被片', '花药', '花丝', '柱头', '花柱', '子房', '胚珠'],
    },
    {'kind': 'paragraph', 'text': '雄蕊的花药产生花粉，花丝支撑花药。雌蕊由柱头、花柱和子房组成。', 'mark': '花药产生花粉'},
    {'kind': 'heading', 'text': '二、传粉与受精'},
    {'kind': 'step', 'text': '花粉从花药落到柱头上，这个过程叫传粉。', 'mark': '落到柱头'},
    {'kind': 'step', 'text': '花粉萌发，花粉管沿花柱向下生长，进入胚珠。', 'mark': '花粉管'},
    {'kind': 'step', 'text': '精子与卵细胞结合形成受精卵。', 'mark': '受精卵'},
    {'kind': 'summary', 'text': '传粉是花粉的传递，受精是生殖细胞的结合。'},
  ],
  NoteTemplate.cornell: [
    {
      'kind': 'cues',
      'rows': [
        ['何时何地？', '18 世纪 60 年代，英国率先开始工业革命。'],
        ['为什么是英国？', '海外市场扩大，手工生产难以满足需求。资本积累和技术条件使机器生产成为可能。'],
        ['从哪儿开始？', '棉纺织业。珍妮纺纱机提高纺纱效率，推动后续机械化。'],
        ['动力有何变化？', '瓦特改良蒸汽机。工厂逐步摆脱水力条件限制，向交通便利的地区集中。'],
        ['怎样改变交通？', '蒸汽动力用于轮船和火车，加快原料和商品的运输。'],
        ['带来哪些影响？', '机器大生产推动工厂制与城市化。工人面临长工时，工业污染也随之加剧。'],
      ],
    },
    {'kind': 'summary', 'text': '市场需求推动机械化，蒸汽动力扩大了机器的应用，改变了生产和生活方式。'},
  ],
  NoteTemplate.review: [
    {'kind': 'example', 'text': '例题　求 y = x² − 4x + 3 的顶点。'},
    {'kind': 'wrong', 'text': '误答　顶点为（−2，−1）。'},
    {'kind': 'paragraph', 'text': '错在横坐标　顶点处平方项等于零。代入 −2，平方项却是 16。', 'mark': '平方项等于零'},
    {'kind': 'heading', 'text': '配方订正'},
    {'kind': 'step', 'text': 'y = x² − 4x + 4 − 4 + 3'},
    {'kind': 'step', 'text': '   = (x − 2)² − 1'},
    {'kind': 'correct', 'text': 'x − 2 = 0 时，顶点为（2，−1）。'},
    {
      'kind': 'figure',
      'figure': 'quadratic',
      'text': '顶点与对称轴',
      'coefficients': [1, -4, 3],
    },
    {'kind': 'summary', 'text': '验算　代入 x = 2，得 4 − 8 + 3 = −1。'},
  ],
  NoteTemplate.grammar: [
    {'kind': 'heading', 'text': '一、先找先行词'},
    {
      'kind': 'example',
      'text': 'The girl who won the race is Amy.',
      'mark': 'who won the race',
    },
    {'kind': 'paragraph', 'text': '从句修饰 the girl。who 代替先行词，在从句里作主语，不能省略。'},
    {'kind': 'heading', 'text': '二、关系词怎么选'},
    {
      'kind': 'table',
      'columns': ['关系词', '指代与作用', '例句片段'],
      'rows': [
        ['who', '人，作主语', 'a boy who runs'],
        ['which', '物，作宾语', 'a book which I like'],
        ['whose', '所属关系', 'a girl whose hair is red'],
      ],
    },
    {'kind': 'heading', 'text': '三、避开重复指代'},
    {'kind': 'wrong', 'text': 'This is the book that I bought it.'},
    {'kind': 'correct', 'text': 'This is the book that I bought.'},
    {'kind': 'summary', 'text': 'that 已经在从句中作 bought 的宾语，去掉多余的 it。'},
  ],
};
