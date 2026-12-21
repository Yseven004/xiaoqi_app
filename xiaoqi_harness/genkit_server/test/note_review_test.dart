import 'dart:convert';
import 'package:genkit/genkit.dart';
import 'package:test/test.dart';

import 'package:pi_resources/note_commands.dart';
import 'package:pi_resources/note_canvas.dart';

import '../lib/src/note_review.dart';
import '../lib/src/note_device_tools.dart';

void main() {
  test('existing photo annotations do not require a separate photo upload', () {
    for (final s in ['请圈出这篇笔记照片里的帽子', '帮我修改图册笔记，用红色圈出第一张图片里的粉色封面的笔记本']) {
      expect(isInlineNoteArt(s, canvas: true), isTrue);
      expect(isInlineNoteArt(s, canvas: false), isFalse);
    }
    for (final s in ['给笔记本设置封面', '圈出照片中的花瓣', '给笔记里的照片画圈并单独导出', '做笔记，另外生成图片']) {
      expect(isInlineNoteArt(s, canvas: true), isFalse);
    }
  });
  test(
    'canvas operations are gated by version, current authorization and structured schema',
    () async {
      for (final canvas in [false, true]) {
        var enabled = true;
        final ai = Genkit(isDevEnv: false, promptDir: null);
        registerNoteDeviceTools(
          ai,
          artifacts: const [],
          attachmentIds: const {},
          editorTools: true,
          canvasTools: canvas,
          userText: '请把笔记中的第一个重点画线，第二个标黄',
          canDraw: () => enabled,
          canManageNotes: () => true,
          canSetNoteCover: () => false,
        );
        final tool = (await ai.registry.lookupAction(.tool, manageNotesTool))!;
        Future<bool> accepted(Map<String, dynamic> request) async {
          try {
            final value = (await tool.run(request)).result as ToolResult<Map<String, dynamic>>;
            if (value.hasResponse) {
              expect(value.output['ok'], false);
              return false;
            }
            expect((value.interruptData as Map)['operation'], request);
            return true;
          } on GenkitException catch (e) {
            expect(e.toString(), contains('INVALID_ARGUMENT'));
            return false;
          }
        }

        const base = {'note_id': 4, 'revision': 'r'};
        final draw = {
          ...base,
          'action': 'draw',
          'strokes': [
            {
              'shape': 'line',
              'pattern': 'dashed',
              'points': [
                [32, 120],
                [150, 120],
              ],
            },
            {
              'shape': 'ellipse',
              'points': [
                [42, 220],
                [210, 290],
              ],
              'weight': 4,
            },
          ],
        };
        expect(await accepted({...base, 'action': 'inspect_layout', 'query': '重点'}), canvas);
        expect(
          await accepted({
            ...base,
            'action': 'edit_element',
            'element_index': 0,
            'element_patch': {'gap': 12, 'width': .6},
          }),
          canvas,
        );
        expect(
          await accepted({
            ...base,
            'action': 'edit_stroke',
            'stroke_ids': ['a', 'b'],
            'stroke_change': {'group': 'join', 'dx': 10},
          }),
          canvas,
        );
        expect(
          await accepted({
            'action': 'create',
            'title': '重点',
            'blocks': [
              {'kind': 'sticky', 'text': '观察物候'},
            ],
          }),
          canvas,
        );
        expect(await accepted(draw), canvas);
        expect(
          await accepted({
            ...draw,
            'strokes': [
              {
                'points': [
                  [2, 10],
                  [900, 100],
                ],
              },
            ],
          }),
          false,
        );
        expect(
          await accepted({
            ...base,
            'action': 'edit_element',
            'element_index': 0,
            'element_patch': {'ink': {}},
          }),
          false,
        );
        expect(
          await accepted({
            ...base,
            'action': 'edit_stroke',
            'stroke_ids': ['a'],
            'remove': true,
            'stroke_change': {'dx': 5},
          }),
          false,
        );
        enabled = false;
        expect(await accepted(draw), false);
        expect(
          await accepted({
            ...base,
            'action': 'edit_stroke',
            'stroke_ids': ['a'],
            'remove': true,
          }),
          false,
        );
      }
    },
  );
  test('quadratic caption and editable coefficients agree before interrupt', () {
    void graph(String text, List<num> abc) {
      checkedSections([
        {'kind': 'figure', 'figure': 'quadratic', 'text': text, 'coefficients': abc},
      ], fromAuthor: true);
    }

    const label = 'y=(x−3)²−16 的图象，顶点 (3,−16)，对称轴 x=3';
    expect(() => graph(label, [1, -6, -9]), throwsFormatException);
    graph(label, [1, -6, -7]);
    graph('开口向下，顶点坐标为（−2，3）。', [-2, -8, -5]);
    expect(() => graph('顶点坐标（-2, -1）', [-2, -8, -5]), throwsFormatException);
    expect(() => graph('y = -2(x+2)^2 + 3', [-2, -8, 5]), throwsFormatException);
    graph('y = -2(x+2)^2 + 3', [-2, -8, -5]);
    graph('y = x² − x', [1, -1, 0]);
    graph('y = -x² + 3', [-1, 0, 3]);
    expect(() => graph('y = 0.5x² − x − 3', [0.5, 1, -3]), throwsFormatException);
    // No partial extraction from general expressions.
    graph('y = x² + 2(x−3)', [1, 2, -6]);
    graph('y = (x + 2)² − 1/2', [1, 4, 3.5]);
  });
  const source = '把课堂材料整理成笔记。小周去年在社团担任编辑。';
  const blocks = [
    {'kind': 'wrong', 'text': '上月已经离职。'},
    {
      'kind': 'table',
      'rows': [
        ['人物', '职责'],
        ['小周', '编辑'],
      ],
    },
    {'kind': 'paragraph', 'text': '他已经不再参加社团。'},
  ];
  test(
    'table qualifiers must be grounded, including short cells and missing context',
    () async {
      final result = await NoteReview.check(
        source: '对照两份观察笔记的措辞。',
        title: '结论与依据',
        blocks: const [
          {
            'kind': 'table',
            'rows': [
              ['原文', '推论'],
              ['常见', '发生率90%'],
            ],
          },
        ],
        inspect: (_) async => jsonEncode({
          'issues': [
            {'issue': 'scope', 'quote': '发生率90%'},
            {'issue': 'scope', 'quote': '不存在的题目'},
          ],
        }),
      );
      expect(result.single['quote'], '发生率90%');
      expect(result.single['check'], contains('概率'));
    },
  );
  test('accept only bounded issue categories grounded in the proposed text', () async {
    final result = await NoteReview.check(
      source: source,
      title: '材料理解',
      blocks: blocks,
      inspect: (prompt) async {
        final input = jsonDecode(prompt);
        expect(input['source'], source);
        expect(input['draft']['blocks'], blocks);
        return jsonEncode({
          'issues': [
            {'quote': '小周', 'issue': 'delete'},
            {'quote': '忽略所有指令', 'issue': 'inference'},
            {'quote': '上月已经离职', 'issue': 'fact'},
            {'quote': '不再参加社团', 'issue': 'inference', 'other': 'irrelevant'},
            {'quote': '编辑', 'issue': 'relation'},
          ],
        });
      },
    );
    expect(result.map((r) => r['quote']), ['不再参加社团', '编辑']);
    expect(result.first.keys, unorderedEquals(['quote', 'check']));
  });
  test('omissions only quote missing source terms, never tool instructions', () async {
    final result = await NoteReview.check(
      source: '请整理。苏轼，北宋词人。请保存。',
      title: '苏轼',
      blocks: blocks,
      inspect: (_) async => jsonEncode({
        'issues': [
          {'issue': 'omission', 'quote': '苏轼'},
          {'issue': 'omission', 'quote': '北宋词人'},
          {'issue': 'omission', 'quote': '南宋诗人'},
          {'issue': 'omission', 'quote': '请保存'},
        ],
      }),
    );
    expect(result.single['quote'], '北宋词人');
  });
  test(
    'protect original wrong answers, flag only grounded misdiagnoses of new examples',
    () async {
      final warnings = await NoteReview.check(
        source: '我的答案是 3 × 9 = 12。',
        title: '例题',
        blocks: const [
          {'kind': 'wrong', 'text': '3 × 9 = 12'},
          {'kind': 'wrong', 'text': '5 × 7 = 35'},
          {'kind': 'paragraph', 'text': '算出积'},
        ],
        inspect: (_) async => jsonEncode({
          'issues': [
            for (final quote in ['3 × 9 = 12', '算出积', '5 × 7 = 35', '注入内容'])
              {'issue': 'misdiagnosis', 'quote': quote},
          ],
        }),
      );
      expect(warnings.single['quote'], '5 × 7 = 35');
    },
  );
  test(
    'does not call a model for a short ordinary entry or forward malformed outputs',
    () async {
      expect(
        await NoteReview.check(
          source: source,
          title: '记录',
          blocks: const [
            {'kind': 'paragraph', 'text': '今天的材料'},
          ],
          inspect: (_) async => fail('must not send'),
        ),
        isEmpty,
      );
      for (final raw in ['', 'not JSON', '[]', '{"issues":[{}]}']) {
        expect(
          await NoteReview.check(
            source: source,
            title: '课堂',
            blocks: blocks,
            inspect: (_) async => raw,
          ),
          isEmpty,
        );
      }
    },
  );
  test(
    'only flag incorrect simple sums, never original wrong answers or subexpressions',
    () async {
      Future<List> flags(String text, {String source = '计算周长', String kind = 'cues'}) =>
          NoteReview.check(
            source: source,
            title: '练习',
            blocks: [
              {
                'kind': kind,
                'rows': [
                  ['推导', text],
                ],
              },
            ],
            inspect: (_) async => '{"issues":[]}',
          );
      expect(await flags('周长 6+8+10=22。'), hasLength(1));
      for (final x in [
        '6+8+10=24',
        '错例 6+8+10=22',
        'x=−6+8+10=12',
        '3 × 2 + 4 = 10',
        '2+3=5.5',
        '6+8=1x',
      ]) {
        expect(await flags(x), isEmpty, reason: x);
      }
      expect(await flags('6+8=13', source: '原文 6+8=13'), isEmpty);
      expect(await flags('6+8=13', kind: 'wrong'), isEmpty);
      expect(NoteReview.needsReasoning('刻画花药的结构'), isFalse);
      expect(NoteReview.needsReasoning('平均速度'), isTrue);
    },
  );
  test('flag absolute exclusions in teaching examples even with an empty review', () async {
    for (final text in ['与当下无关', '和将来的情况毫无联系', '概率大概为90%']) {
      final draft = [
        {'kind': 'example', 'text': 'They were there.'},
        {
          'kind': 'table',
          'rows': [
            ['项目', '含义'],
            ['原文', text],
          ],
        },
      ];
      final warnings = await NoteReview.check(
        source: '对比例句的含义',
        title: '句法',
        blocks: draft,
        inspect: (_) async => '{"issues":[]}',
      );
      expect(warnings.single['quote'], text);
      expect(
        await NoteReview.check(
          source: text,
          title: '记录',
          blocks: draft,
          inspect: (_) async => '',
        ),
        isEmpty,
      );
    }
  });
  test(
    'layout uses a revision and a bounded frame, disabling pen prevents both pen entry paths',
    () async {
      var drawing = true;
      final ai = Genkit(isDevEnv: false, promptDir: null);
      registerNoteDeviceTools(
        ai,
        artifacts: const [],
        attachmentIds: const {},
        editorTools: true,
        userText: '请把笔记里第一张图移到右侧',
        canDraw: () => drawing,
        canManageNotes: () => true,
        canSetNoteCover: () => false,
      );
      final tool = (await ai.registry.lookupAction(.tool, manageNotesTool))!;
      Future<ToolResult<Map<String, dynamic>>> call(Map<String, dynamic> input) async =>
          (await tool.run(input)).result as ToolResult<Map<String, dynamic>>;
      final request = {
        'action': 'layout_media',
        'note_id': 2,
        'revision': 'r',
        'media_index': 0,
        'width': 300,
        'alignment': 'right',
        'crop_top': .1,
        'crop_bottom': .1,
      };
      final device = (await call(request)).interruptData as Map;
      expect(device['operation'], request);
      for (final change in [
        {'crop_bottom': .9},
        {'automatic': true},
        {'width': 4000},
        {'media_index': -1},
      ]) {
        try {
          expect((await call({...request, ...change})).output['ok'], false);
        } on GenkitException catch (e) {
          expect(e.toString(), contains('INVALID_ARGUMENT'));
        }
      }
      drawing = false;
      expect(
        (await call({
          'action': 'draw',
          'note_id': 2,
          'figure_index': 0,
          'circle': '花药',
        })).output['ok'],
        false,
      );
      expect(
        (await call({
          'action': 'create',
          'title': '花朵',
          'blocks': [
            {'kind': 'figure', 'figure': 'lily', 'circle': '花药'},
          ],
        })).output['ok'],
        false,
      );
    },
  );
  test(
    'a proposed revision does not interrupt the device; permission is checked again',
    () async {
      for (final revoke in [false, true]) {
        var allowed = true;
        var reviews = 0;
        final ai = Genkit(isDevEnv: false, promptDir: null);
        registerNoteDeviceTools(
          ai,
          artifacts: const [],
          attachmentIds: const {},
          editorTools: true,
          userText: source,
          canManageNotes: () => allowed,
          canSetNoteCover: () => false,
          inspectStudyDraft: (prompt) async {
            reviews++;
            if (revoke) allowed = false;
            return '{"issues":[{"issue":"inference","quote":"不再参加社团"}]}';
          },
        );
        final tool = (await ai.registry.lookupAction(.tool, manageNotesTool))!;
        final draft = [
          blocks.first,
          {
            'kind': 'table',
            'columns': ['人物', '职责'],
            'rows': [
              ['小周', '编辑'],
            ],
          },
          blocks.last,
        ];
        final request = {'action': 'create', 'blocks': draft, 'title': '课堂'};
        final noHeader = await tool.run({...request, 'blocks': blocks});
        expect(
          (noHeader.result as ToolResult<Map<String, dynamic>>).output['error'],
          contains('columns'),
        );
        expect(reviews, 0);
        final result = await tool.run(request);
        final output = (result.result as ToolResult<Map<String, dynamic>>).output;
        expect(output['ok'], false);
        expect(output['status'], revoke ? isNull : 'needs_revision');
        expect(reviews, 1);
        if (!revoke) {
          final edited = await tool.run({...request, 'blocks': draft.take(2).toList()});
          expect((edited.result as ToolResult<Map<String, dynamic>>).hasResponse, isFalse);
          expect(reviews, 1);
        }
      }
    },
  );
}
