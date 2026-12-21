import 'dart:convert';
import 'dart:ui';

import 'package:flutter_quill/flutter_quill.dart' as quill;

import 'package:xiaoqi_app/features/study_notes/note_figure.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pi_resources/note_templates.dart';
import 'package:pi_resources/note_commands.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:xiaoqi_app/features/study_notes/note_layout.dart';
import 'package:xiaoqi_app/features/study_notes/note_paper.dart';
import 'package:xiaoqi_app/services/database_service.dart';
import 'package:xiaoqi_app/services/note_editor_backend.dart';
import 'package:xiaoqi_app/widgets/conversation_note_action.dart';

void main() {
  test('Cornell keeps self-test pairs in multiple groups with supporting diagrams', () {
    final draft = [
      {
        'kind': 'cues',
        'rows': [
          ['起点在哪里？', '水面。'],
        ],
      },
      {
        'kind': 'figure',
        'figure': 'flow',
        'labels': ['蒸发', '凝结', '降水'],
      },
      {
        'kind': 'cues',
        'rows': [
          ['转化成什么？', '水蒸气。'],
          ['动力是什么？', '太阳辐射。'],
        ],
      },
      {'kind': 'summary', 'text': '同一份水可以在不同状态之间转化。'},
    ];
    final accepted = checkedSections(draft, template: NoteTemplate.cornell, fromAuthor: true);
    final layout = layoutNote({'note_template': 'cornell', 'blocks': accepted});
    expect(layout.ops.where((o) => o['insert'] is Map), hasLength(3));
    expect(
      () => checkedSections(
        [
          {'kind': 'paragraph', 'text': '把整份讲义重复三十遍。' * 30},
          ...draft,
        ],
        template: NoteTemplate.cornell,
        fromAuthor: true,
      ),
      throwsFormatException,
    );
    expect(
      () => checkedSections(
        draft.take(3).toList(),
        template: NoteTemplate.cornell,
        fromAuthor: true,
      ),
      throwsFormatException,
    );
    expect(
      () => checkedSections(
        [
          {
            'kind': 'cues',
            'rows': [
              ['标题', '描述'],
            ],
          },
          draft.last,
        ],
        template: NoteTemplate.cornell,
        fromAuthor: true,
      ),
      throwsFormatException,
    );
  });
  test('author definition repairs preserve poem lines, code, quotes and excerpts', () {
    const poem = '远近高低各不同。\n不识庐山真面目，';
    const text = '“缘”是\n因为\n的意思。';
    final draft = [
      {'kind': 'paragraph', 'text': poem},
      {'kind': 'paragraph', 'text': text, 'mark': '因为'},
    ];
    final updated = prepareStudyDraft(draft, '解释缘的含义');
    expect(updated.last['text'], '“缘”是因为的意思。');
    expect(updated.first['text'], poem);
    expect(updated.last['mark'], '因为');
    expect(prepareStudyDraft(draft, '逐字摘录'), draft);
    expect(prepareStudyDraft(draft, text), draft);
    expect(prepareStudyDraft(draft, '这是代码'), draft);
    expect(draft.last['text'], text);
  });
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  final db = DatabaseService();
  final store = ConversationNotesService();
  late Database fixture;
  late String scope;
  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({
      'xiaoqi.auth.method.v1': 'email',
      'xiaoqi.capabilities.device_token.v1': 'fixture-only',
      'xiaoqi.auth.email.v1': 'genkit-annotation-fixture@invalid.local',
    });
    scope = (await DatabaseService.currentPrivateNoteScope())!;
    fixture = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    db.useDatabaseForTesting(fixture);
    await db.createForTesting(fixture);
  });
  tearDown(() async {
    db.useDatabaseForTesting(null);
    await fixture.close();
  });
  Future<Map<String, dynamic>> execute(
    Map<String, dynamic> operation, {
    String chat = 'chat',
    bool explicit = true,
  }) => store.run(
    operation,
    conversationId: chat,
    expectedAccountScope: scope,
    explicitRequest: explicit,
  );
  test('separate a common topic from its peers and expose graph geometry when reopening', () {
    const labels = ['一', '二', '三'];
    const block = {'kind': 'figure', 'figure': 'branches', 'labels': labels};
    expect(() => checkedSections([block], fromAuthor: true), throwsFormatException);
    expect(
      () => checkedSections([
        {...block, 'center': '三'},
      ], fromAuthor: true),
      throwsFormatException,
    );
    final validated = checkedSections([
      {...block, 'center': '主题'},
    ], fromAuthor: true).single;
    expect(validated['labels'], ['主题', ...labels]);
    final result = layoutNote({
      'title': '函数图解',
      'blocks': [
        {
          'kind': 'figure',
          'figure': 'quadratic',
          'coefficients': [1, -6, -7],
        },
        {'kind': 'heading', 'text': '函数图解'},
        {'kind': 'paragraph', 'text': '正文中的函数图解保留。'},
      ],
    });
    final summary = noteSummaryText(result.ops);
    expect(summary, contains('顶点 (3, −16)'));
    expect(summary, contains('对称轴 x = 3'));
    expect(summary, contains('交点 (−1, 0)、(7, 0)'));
    String alternative(List<num> abc) =>
        figureDescription({'figure': 'quadratic', 'coefficients': abc});
    expect(alternative([2, -4, 4]), contains('无交点'));
    expect(alternative([1, -4, 4]), endsWith('交点 (2, 0)'));
    expect(alternative([1, 0, -2]), endsWith('交点 约(−1.414, 0)、约(1.414, 0)'));
    expect('函数图解'.allMatches(summary), hasLength(1));
  });
  test('a calculation starts with enough information to try the problem again', () {
    const question = '请整理一道数学错题，4 本书，每本 2 元。求总价。';
    final attempt = checkedSections([
      {'kind': 'heading', 'text': '错误分析'},
      {'kind': 'wrong', 'text': '6 元'},
      {'kind': 'step', 'text': '2×4=8'},
      {'kind': 'correct', 'text': '8 元'},
    ]);
    expect(() => checkStudyRequests(question, attempt), throwsFormatException);
    checkStudyRequests(question, [
      {'kind': 'example', 'text': '4 本书，每本 2 元。求总价。'},
      ...attempt,
    ]);
    checkStudyRequests('只记误答和验算', attempt);
    checkStudyRequests('一组语法改错', attempt);
  });
  test('a study term gets a whole word before sharing extra space', () {
    final page = layoutNote({
      'blocks': [
        {
          'kind': 'table',
          'rows': [
            ['名词', '可数性', '常见用法'],
            ['advice', '不可数', 'a piece of advice, give advice, ask for advice'],
            ['suggestion', '可数', 'make a suggestion, make suggestions'],
          ],
        },
      ],
    });
    final encoded = (page.ops.first['insert'] as Map)['pi_note_table'] as String;
    final table = NoteEditorTable.decode(jsonDecode(encoded));
    expect(table.columnWidths.reduce((a, b) => a + b), closeTo(3, 1e-6));
    expect(table.columnWidths.first * 100, greaterThan(90));
    expect(table.columnWidths.last, greaterThan(table.columnWidths.first));
  });
  test('request for yellow highlights cannot be deferred to repeated format calls', () {
    final raw = {'kind': 'paragraph', 'text': '本句有关键词。'};
    final plain = checkedSections([raw], fromAuthor: true);
    for (final phrase in ['重点标黄', '用黄色高亮关键词', '考点用黄色荧光笔']) {
      expect(() => checkStudyRequests(phrase, plain), throwsFormatException);
      checkStudyRequests(
        phrase,
        checkedSections([
          {...raw, 'mark': '关键词'},
        ]),
      );
    }
    for (final phrase in ['重点标蓝', '别标黄关键词', '不要重点标黄', '随便排版']) {
      checkStudyRequests(phrase, plain);
    }
    final table = NoteEditorTable(
      [
        ['标题'],
        ['重要短语'],
      ],
      [1],
    ).toInsert();
    expect(
      () => applyNoteFormat([table], '重要', {'background': 'yellow'}),
      throwsA(
        isA<FormatException>().having(
          (e) => e.message,
          'address hint',
          contains('table_index=0'),
        ),
      ),
    );
  });
  test('correction contrasts the result when the author shows both error and steps', () {
    const steps = [
      {'kind': 'wrong'},
      {'kind': 'step'},
    ];
    expect(() => checkStudyRequests('整理这道错题并验算', steps), throwsFormatException);
    checkStudyRequests('整理这道错题并验算', [
      ...steps,
      {'kind': 'correct'},
    ]);
    checkStudyRequests('先摘录这道错题', steps);
    checkStudyRequests('这道错题不要写出答案', steps);
    checkStudyRequests('整理方法和常见问题', steps);
    checkStudyRequests('整理这道错题', const [
      {'kind': 'table'},
    ]);
  });
  test('an explicit closed diagram has a return arrow, mentions alone do not force one', () {
    const flow = [
      {'kind': 'figure', 'figure': 'flow'},
    ];
    const loop = [
      {'kind': 'figure', 'figure': 'cycle'},
    ];
    expect(() => checkStudyRequests('请画分流与汇合的闭环图', flow), throwsFormatException);
    checkStudyRequests('这一章讲循环，列出第一步到第二步', flow);
    checkStudyRequests('讲清循环图的构成，无需再画图', flow);
    checkStudyRequests('想要一张循环图', loop);
  });

  test('attribution check only flags missing source facts and respects omission requests', () {
    const source = '请对照元代郭守敬主持的工程与明代徐霞客的地理考察。';
    expect(missingStudyAttributions(source, '对照', const []), ['元代郭守敬', '明代徐霞客']);
    expect(missingStudyAttributions('省略人名。$source', '对照', const []), isEmpty);
    expect(
      missingStudyAttributions(source, '元代与明代', const [
        {'text': '郭守敬与徐霞客'},
      ]),
      isEmpty,
    );
    expect(missingStudyAttributions('请整理动词过去式', '英语', const []), isEmpty);
    expect(missingStudyAttributions('作者为宋代苏轼。', '作品', const []), ['宋代苏轼']);
    expect(
      missingStudyAttributions('作者是唐代王之涣。', '唐诗', const [
        {'text': '王之涣《登鹳雀楼》'},
      ]),
      isEmpty,
    );
    expect(missingStudyAttributions('作者的观点是什么？', '作品', const []), isEmpty);
  });

  test('each quadratic includes the vertex, real roots and origin on phone and tablet', () {
    for (final w in [285.0, 354.0, 520.0]) {
      for (final abc in [
        [1, -6, -7],
        [1, -4, 3],
        [-2, -8, -5],
        [1, 0, 1],
        [1, 0, 0],
        [-1, 2, 0],
        [.5, 2, -22],
        [2, -4, 4],
        [-2, 4, -4],
        [1, -8, 20],
      ]) {
        final plot = QuadraticPlot(abc, Size(w, w / 1.83));
        final origin = plot.project(0, 0);
        final label = plot.labelBounds.inflate(1);
        expect(plot.area.contains(origin), true);
        expect(label.topLeft.dx, greaterThanOrEqualTo(0));
        expect(label.right, lessThanOrEqualTo(w));
        expect(label.top, greaterThanOrEqualTo(0));
        expect(label.bottom, lessThanOrEqualTo(w / 1.83));
        expect(
          label.contains(Offset(label.center.dx, origin.dy)),
          false,
          reason: 'x axis $abc $w',
        );
        expect(
          label.contains(Offset(origin.dx, label.center.dy)),
          false,
          reason: 'y axis $abc $w',
        );
        expect(plot.area.contains(plot.project(plot.x, plot.y)), true);
        for (final root in plot.roots) {
          expect(plot.area.contains(plot.project(root, 0)), true);
          expect(abc.first * root * root + abc[1] * root + abc[2], closeTo(0, 1e-8));
        }
        if (abc[1] == -6) expect(plot.roots, [-1.0, 7.0]);
      }
    }
  });

  test('every node and fork is inside the editable diagram without collisions', () {
    for (final type in ['cycle', 'flow', 'branches']) {
      for (int n = 2; n <= 8; n++) {
        for (final fork in [false, true]) {
          if (fork && type == 'branches') continue;
          for (final long in [true, false]) {
            final data = {
              'figure': type,
              'labels': List.generate(n, (i) => long ? '从这里开始的第 $i 个步骤' : '步 $i'),
              if (fork) 'routes': ['通道甲', '通道乙', '通道丙'],
            };
            for (final w in [265.0, 354.0, 620.0]) {
              final size = Size(w, w / diagramAspect(data));
              final cells = diagramNodes(data, size);
              expect(cells.length, n + (fork ? 3 : 0));
              if (type == 'branches') {
                final segments = diagramBranches(cells).toList();
                expect(
                  segments.map((e) => e.$2),
                  containsAll(cells.skip(1).map((r) => r.centerLeft)),
                );
                expect(segments.first.$1, cells.first.centerRight);
                for (final (p, q) in segments) {
                  expect(p.dx == q.dx || p.dy == q.dy, isTrue);
                  for (final r in cells) {
                    expect(Rect.fromPoints(p, q).inflate(.1).overlaps(r.deflate(.2)), isFalse);
                  }
                }
              }
              for (final (i, cell) in cells.indexed) {
                expect((Offset.zero & size).contains(cell.topLeft), true);
                expect((Offset.zero & size).contains(cell.bottomRight), true);
                expect(
                  cells.skip(i + 1).where((c) => cell.inflate(2).overlaps(c)),
                  isEmpty,
                  reason: '$data',
                );
              }
              if (fork) expect(figureTarget(data, size, '通道乙'), cells[n + 1].inflate(3));
            }
          }
        }
      }
    }
  });
  test('editing a figure preserves its anchors and independent pen marks', () {
    final base = layoutNote({
      'blocks': [
        {
          'kind': 'figure',
          'figure': 'cycle',
          'labels': ['起点', '终点'],
          'circle': '起点',
        },
      ],
    });
    final edit = updateNoteElement(base.ops, base.paper, {
      'action': 'edit_figure',
      'figure_index': 0,
      'blocks': [
        {
          'kind': 'figure',
          'figure': 'cycle',
          'labels': ['起点', '中间', '终点'],
          'routes': ['甲', '乙'],
          'circle': '甲',
        },
      ],
    });
    final figure = noteEmbed(edit.ops.first['insert'] as Map).value;
    expect(edit.paper.marks.map((m) => m['blockId']).toSet(), {figure['blockId']});
    expect(edit.paper.marks.map((m) => m['circle']), ['起点', '甲']);
    expect(figure['routes'], ['甲', '乙']);
  });
  for (final t in NoteTemplate.values) {
    test('select ${t.label}, reopen real Quill and manually edit', () async {
      final operation = {
        'action': 'create',
        'note_template': t.name,
        'blocks': noteExamples[t],
        'title': t.title,
        'operation_id': 'op',
      };
      final result = await execute(operation);
      final id = result['note']['id'] as int;
      final session = await NoteEditorSession.openEditor(noteId: id);
      expect(NotePaper.decode(session.note.paperJson).template, t);
      final reopened = quill.Document.fromJson(session.delta);
      expect(reopened.toPlainText().trim(), isNotEmpty);
      expect((await execute(operation))['replayed'], true);
      expect((await fixture.query('notes')), hasLength(1));
      final paper = NotePaper.decode(session.note.paperJson).titleInk(0xff000000);
      await session.saveDraft(
        editSeq: 1,
        title: session.note.title,
        delta: reopened.toDelta().toJson(),
        paperJson: paper.encode(),
      );
      final later = await NoteEditorSession.openEditor(noteId: id);
      expect(NotePaper.decode(later.note.paperJson).titleColor, 0xff000000);
      expect(later.note.title, t.title);
      expect(
        (await fixture.query('note_body_versions')).single['paper_json'],
        isNot(paper.encode()),
      );
      reopened.close();
    });
  }
  test('column labels and data stay separate, wrong and right readable in monochrome', () {
    const header = ['词', '释义'];
    const rows = [
      ['can', '能够'],
      ['may', '可能'],
    ];
    final source = {'kind': 'table', 'columns': header, 'rows': rows};
    final laid = layoutNote({
      'blocks': [
        source,
        {'kind': 'wrong', 'text': 'She may is ready.'},
        {'kind': 'correct', 'text': 'She may be ready.'},
        {'kind': 'step', 'text': '单独说明'},
      ],
    });
    final table = NoteEditorTable.decode(noteEmbed(laid.ops.first['insert'] as Map).value);
    expect(table.rows, [header, ...rows]);
    expect(source['rows'], rows);
    expect(noteSummaryText(laid.ops), contains('误　She may is ready.'));
    expect(noteSummaryText(laid.ops), contains('正　She may be ready.'));
    expect(laid.ops.where((o) => o['attributes']?['list'] == 'ordered'), isEmpty);
    for (final invalid in [
      {
        ...source,
        'columns': ['词'],
      },
      {
        ...source,
        'rows': [header, ...rows],
      },
      {...source, 'columns': null},
      {...source, 'kind': 'cues'},
    ]) {
      expect(() => checkedSections([invalid]), throwsFormatException);
    }
  });
  test(
    'cell styles target an exact table, row and column and survive reopen atomically',
    () async {
      final start = await execute({
        'action': 'create',
        'operation_id': 'table',
        'title': '速查',
        'blocks': [
          {
            'kind': 'table',
            'columns': ['术语', '定义'],
            'rows': [
              ['雾', '水滴'],
              ['云', '水滴'],
            ],
          },
          {'kind': 'paragraph', 'text': '水滴'},
        ],
      });
      final id = start['note']['id'] as int;
      final req = {
        'action': 'format',
        'operation_id': 'key',
        'note_id': id,
        'revision': start['note']['revision'],
      };
      final target = {
        'table_index': 0,
        'row_index': 2,
        'column_index': 1,
        'old_text': '水滴',
        'attributes': {
          'color': 'red',
          'bold': true,
          'background': 'yellow',
          'align': 'center',
        },
      };
      for (final invalid in [
        {'column_index': 0},
        {'row_index': -1},
        {'table_index': 1},
        {'row_index': null},
        {
          'attributes': {'bold': 'yes'},
        },
        {'old_text': '水'},
        {
          'attributes': {'align': 'justify'},
        },
      ]) {
        await expectLater(
          execute({
            ...req,
            'ranges': [
              target,
              {...target, ...invalid},
            ],
          }),
          throwsFormatException,
        );
      }
      final original = await NoteEditorSession.openEditor(noteId: id);
      expect(original.note.updatedAt, req['revision']);
      await execute({
        ...req,
        'ranges': [
          target,
          {
            'old_text': '水滴',
            'attributes': {'underline': true},
          },
        ],
      });
      final edited = await NoteEditorSession.openEditor(noteId: id);
      final table = NoteEditorTable.decode(
        noteEmbed(edited.delta.first['insert'] as Map).value,
      );
      expect(table.formats, {
        (row: 2, column: 1): {
          'color': inkHex(notePalette['red']!),
          'bold': true,
          'background': inkHex(notePalette['yellow']!),
          'align': 'center',
        },
      });
      expect(edited.delta.any((op) => op['attributes']?['underline'] == true), true);
      expect(edited.note.content, original.note.content);
      final green = formatNoteCell(
        table.formats,
        (row: 2, column: 1),
        {'background': 'green'},
      );
      expect(green.values.single['background'], inkHex(noteHighlights['green']!));
      expect(green.values.single['background'], isNot(inkHex(notePalette['green']!)));
      final clear = formatNoteCell(table.formats, (row: 2, column: 1), {'color': 'none'});
      expect(clear.values.single.containsKey('color'), false);
      expect(table.formats.values.single.containsKey('color'), true);
    },
  );
  test(
    'a heading colour and multiple exact ranges share one revision, failure is atomic',
    () async {
      final saved = await execute({
        'action': 'create',
        'operation_id': 'start',
        'title': '河流',
        'blocks': [
          {'kind': 'paragraph', 'text': '自西向东。由高到低。'},
        ],
      });
      final id = saved['note']['id'] as int;
      final title = await execute({
        'action': 'format',
        'operation_id': 'ink',
        'note_id': id,
        'revision': saved['note']['revision'],
        'target': 'title',
        'color': 'blue',
      });
      final read = (await execute({'action': 'read', 'note_id': id}))['note'];
      expect(read['title_color'], inkHex(notePalette['blue']!));
      final req = {
        'action': 'format',
        'operation_id': 'two',
        'title_color': 'green',
        'note_id': id,
        'revision': title['note']['revision'],
      };
      final first = {
        'old_text': '自西向东',
        'attributes': {'background': 'yellow'},
      };
      await expectLater(
        execute({
          ...req,
          'ranges': [
            first,
            {
              'old_text': '遗漏的短语',
              'attributes': {'bold': true},
            },
          ],
        }),
        throwsFormatException,
      );
      final untouched = await NoteEditorSession.openEditor(noteId: id);
      expect(untouched.note.updatedAt, req['revision']);
      expect(NotePaper.decode(untouched.note.paperJson).titleColor, notePalette['blue']);
      expect(untouched.delta.any((op) => op['attributes']?['background'] != null), false);
      await execute({
        ...req,
        'ranges': [
          first,
          {
            'old_text': '由高到低',
            'attributes': {'bold': true},
          },
        ],
      });
      final after = await NoteEditorSession.openEditor(noteId: id);
      expect(
        after.delta.any(
          (op) =>
              op['insert'] == '自西向东' &&
              op['attributes']['background'] == inkHex(notePalette['yellow']!),
        ),
        true,
      );
      expect(
        after.delta.any((op) => op['insert'] == '由高到低' && op['attributes']['bold'] == true),
        true,
      );
      expect(NotePaper.decode(after.note.paperJson).titleColor, notePalette['green']);
      expect(after.note.content, untouched.note.content);
    },
  );
  test(
    'manual image, video and table edits survive permissioned device layout changes',
    () async {
      final start = await execute({
        'action': 'create',
        'operation_id': 'initial',
        'title': '地表',
        'blocks': [
          {'kind': 'heading', 'text': '地表观察'},
        ],
      });
      final id = start['note']['id'] as int;
      const image = 'https://test.invalid/img?private=should-not-return';
      final video = mediaLinkBlock(
        'video',
        Uri.parse('https://test.invalid/vid?private=should-not-return'),
      );
      final doc = await NoteEditorSession.openEditor(noteId: id);
      await doc.saveDraft(
        editSeq: 1,
        title: '课后地表观察',
        delta: [
          ...doc.delta,
          withNoteMediaFields(
            {
              'insert': {'image': image},
            },
            {
              'blockId': 'a',
              'mediaCropBottom': .2,
              'layout': {'text': '侧栏记录', 'width': 211, 'aspect': 1.23},
            },
          ),
          {'insert': '\n'},
          video,
          {'insert': '\n'},
          NoteEditorTable(
            [
              ['项目', '原文'],
              ['描述', '地表'],
            ],
            [.6, 1.4],
          ).toInsert(),
          {'insert': '\n'},
        ],
      );
      final read = (await execute({'action': 'read', 'note_id': id}))['note'] as Map;
      expect(read['title'], '课后地表观察');
      expect(read.toString(), isNot(contains('should-not-return')));
      final elements = read['elements'] as List;
      expect(elements[0]['media_index'], 0);
      expect(elements[0]['crop_bottom'], .2);
      expect(elements[0]['width'], 211);
      expect(elements[1]['media_index'], 1);
      expect(elements[1]['kind'], 'video');
      expect(elements[2]['table_index'], 0);
      final request = {
        'action': 'layout_media',
        'operation_id': 'resize',
        'note_id': id,
        'revision': read['revision'],
        'media_index': 0,
        'alignment': 'center',
        'width': 219,
      };
      await expectLater(execute({...request, 'media_index': 1}), throwsFormatException);
      await expectLater(execute({...request, 'revision': null}), throwsFormatException);
      await expectLater(
        execute({...request, 'revision': start['note']['revision']}),
        throwsStateError,
      );
      final edited = (await execute(request))['note'];
      expect((await execute(request))['replayed'], true);
      final next = await NoteEditorSession.openEditor(noteId: id);
      final data = noteEmbed(
        next.delta.firstWhere((op) => op['insert'] is Map)['insert'] as Map,
      ).value;
      expect(data['source'], image);
      expect(data['mediaAlignment'], 'center');
      expect(data['blockId'], 'a');
      expect(data['mediaCropBottom'], .2);
      expect(data['layout'], {
        'text': '侧栏记录',
        'width': 219,
        'aspect': 1.23,
        'automaticSize': false,
      });
      expect(
        next.delta.singleWhere(
          (op) =>
              op['insert'] is Map && (op['insert'] as Map).containsKey('pi_note_media_link'),
        ),
        equals(video),
      );
      final table = updateNoteElement(next.delta, const NotePaper(), {
        'action': 'edit_table',
        'table_index': 0,
        'blocks': [
          {
            'kind': 'table',
            'columns': ['项目', '原文'],
            'rows': [
              ['描述', '丘陵'],
            ],
          },
        ],
      });
      final tableData = noteEmbed(
        table.ops.lastWhere((op) => op['insert'] is Map)['insert'] as Map,
      ).value;
      expect(tableData['rows'][1], ['描述', '丘陵']);
      expect(tableData['columnWidths'], [.6, 1.4]);
      await execute({
        ...request,
        'operation_id': 'restore',
        'revision': edited['revision'],
        'width': null,
        'automatic': true,
        'crop_top': 0,
        'crop_bottom': 0,
      });
      final restored = (await execute({'action': 'read', 'note_id': id}))['note'] as Map;
      expect(restored['elements'][0]['automatic'], true);
      expect(restored['elements'][0]['crop_bottom'], 0);
      expect(requestsNoteEdit('把笔记的插图居中'), true);
    },
  );
  test('media projection is bounded and a pending annotation cannot lose its target', () {
    final op = withNoteMediaFields(
      {
        'insert': {'pi_note_interactive': '{}'},
      },
      {
        'relativePath': 'secret',
        'title': '示范',
        'layout': {'text': '合法内容'},
      },
    );
    final elements = describeNoteElements(List.filled(300, op));
    expect(elements, hasLength(101));
    expect(elements.last, {'truncated': true});
    expect(elements.first['kind'], 'visualization');
    expect(elements.toString(), isNot(contains('secret')));
    final updated = updateNoteElement(
      [op],
      const NotePaper(),
      {
        'action': 'layout_media',
        'media_index': 0,
        'crop_top': .1,
        'crop_bottom': .3,
        'alignment': 'right',
      },
    );
    final data = noteEmbed(updated.ops.first['insert'] as Map).value;
    expect(data['mediaCropTop'], .1);
    expect(data['mediaCropBottom'], .3);
    expect(data['relativePath'], 'secret');
    final base = layoutNote({
      'blocks': [
        {
          'kind': 'figure',
          'figure': 'flow',
          'labels': ['甲', '乙'],
          'circle': '甲',
        },
      ],
    });
    expect(
      () => updateNoteElement(base.ops, base.paper, {
        'action': 'edit_figure',
        'figure_index': 0,
        'blocks': [
          {
            'kind': 'figure',
            'figure': 'flow',
            'labels': ['丙', '丁'],
          },
        ],
      }),
      throwsFormatException,
    );
  });
  test('free layout, revision conflict, exact highlight and dangerous replacement', () async {
    final r = await execute({
      'action': 'create',
      'operation_id': 'one',
      'title': '能量',
      'blocks': [
        {'kind': 'heading', 'text': '动能定理'},
        {'kind': 'paragraph', 'text': '看合力做功。'},
      ],
    });
    final note = r['note'] as Map;
    final request = {
      'action': 'format',
      'operation_id': 'two',
      'note_id': note['id'],
      'revision': note['revision'],
      'old_text': '合力',
      'attributes': {'background': 'yellow'},
    };
    final result = await execute(request);
    final session = await NoteEditorSession.openEditor(noteId: note['id']);
    expect(NotePaper.decode(session.note.paperJson).template, isNull);
    expect(
      session.delta.any(
        (op) => op['insert'] == '合力' && op['attributes']['background'] != null,
      ),
      true,
    );
    await expectLater(execute({...request, 'operation_id': 'another'}), throwsStateError);
    await expectLater(
      execute({
        'action': 'replace',
        'operation_id': 'replace',
        'note_id': note['id'],
        'revision': result['note']['revision'],
        'old_text': '合力',
        'new_text': '摩擦力',
      }),
      throwsA(isA<ConversationNoteConfirmationRequired>()),
    );
    expect(requestsNoteEdit('请帮我做成一篇笔记'), true);
    expect(requestsNoteEdit('请做成图文笔记并保存，不要添加讲义以外的信息。'), true);
    for (final prompt in ['只要草稿，帮我整理一篇笔记', '如何做笔记？', '暂时不用帮我写笔记', '只在聊天里做笔记', '请生成笔记但先不保存']) {
      expect(requestsNoteEdit(prompt), false, reason: prompt);
    }
    expect(requestsNoteEdit('不要保存，只在聊天里整理笔记'), false);
  });
  test('never substitute a template for a malformed response', () async {
    await expectLater(
      execute({
        'action': 'create',
        'operation_id': 'one',
        'title': '试题',
        'note_template': 'cornell',
        'blocks': [
          {'kind': 'paragraph', 'text': '单行'},
        ],
      }),
      throwsFormatException,
    );
    expect(await fixture.query('notes'), isEmpty);
    expect(
      () => applyNoteFormat(
        [
          {'insert': '重复，重复。\n'},
        ],
        '重复',
        {'bold': true},
      ),
      throwsFormatException,
    );
  });
}
