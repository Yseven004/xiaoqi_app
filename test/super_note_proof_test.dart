import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_quill/flutter_quill.dart' as quill;
import 'package:flutter_test/flutter_test.dart';
import 'package:pi_resources/note_templates.dart';
import 'package:xiaoqi_app/features/study_notes/note_proof.dart';
import 'package:xiaoqi_app/features/study_notes/note_proof_review.dart';
import 'package:xiaoqi_app/widgets/note_editor_canvas.dart';
import 'super_note_render_test.dart' show phone, tablet, loadFonts, lab;

Widget proofHost() => MaterialApp(
  theme: ThemeData(fontFamily: 'NotoSansCJKSC'),
  locale: const Locale('zh'),
  supportedLocales: const [Locale('zh')],
  localizationsDelegates: const [
    quill.FlutterQuillLocalizations.delegate,
    GlobalMaterialLocalizations.delegate,
    GlobalWidgetsLocalizations.delegate,
    GlobalCupertinoLocalizations.delegate,
  ],
  home: const Scaffold(body: Text('不得包含在截图中的私人聊天')),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadFonts);

  test('only valid image-local boxes are projected onto the paper', () {
    const geometry = {
      'media_region': [80, 1100, 680, 1500],
    };
    const valid = {
      'status': 'located',
      'box': [250, 100, 500, 800],
    };
    expect(locateNotePart(geometry, valid)['box'], [230, 1140, 380, 1420]);
    for (final bad in [
      [],
      [0, 0, 10],
      [0, null, 500, 1000],
      [0, 0, 1001, 500],
      [22, 300, 21, 350],
      [60, 60, 61, 61],
    ]) {
      expect(locateNotePart(geometry, {...valid, 'box': bad})['status'], 'uncertain');
    }
    expect(
      locateNotePart({
        'media_region': [0, 0],
      }, valid)['status'],
      'uncertain',
    );
    expect(locateNotePart(geometry, {...valid, 'status': 'uncertain'})['status'], 'uncertain');
  });

  Map<String, dynamic> cornell() => {
    'title': '第一次工业革命',
    'note_template': 'cornell',
    'blocks': noteExamples[NoteTemplate.cornell]!,
  };

  test('repair only a reported narrow column in the visible strip', () {
    final request = cornell();
    const geometry = {
      'paper_width': 1000,
      'paper_height': 2800,
      'preview_bottom': 1000,
      'regions': {
        'cell/0/0/0': [0, 100, 310, 230],
        'cell/0/0/1': [310, 100, 1000, 230],
      },
    };
    Map<int, List<double>> repair(List box, {String kind = 'broken_column'}) =>
        repairStudyColumns(request, geometry, {
          'status': 'needs_revision',
          'issues': [
            {'kind': kind, 'box': box},
          ],
        });
    final revised = repair([50, 120, 250, 210]);
    expect(revised.keys, [0]);
    expect(revised[0]!.first, greaterThan(.62));
    expect(revised[0]!.reduce((a, b) => a + b), closeTo(2, .0001));
    expect(repair([400, 120, 700, 210]), isEmpty);
    expect(repair([50, 120, 250, 210], kind: 'overlap'), isEmpty);
    expect(repair([50, 120, 'bad', 210]), isEmpty);
    expect(request.containsKey('_column_widths'), isFalse);
  });

  testWidgets('do not claim full review without a template or accept a stale check', (
    t,
  ) async {
    await t.pumpWidget(proofHost());
    await t.pumpAndSettle();
    final context = t.element(find.byType(Scaffold));
    bool active = true;
    Future<Map<String, dynamic>> check(NoteReviewer reviewer) => checkStudyLayout(
      context,
      cornell(),
      reviewer,
      current: () => active,
      frame: () => t.pump(const Duration(milliseconds: 16)),
    );
    final incomplete = await t.runAsync(() => check((_, _) async => {'status': 'checked'}));
    expect(incomplete?['status'], 'partial');
    expect(incomplete?['template_compared'], false);
    final stale = await t.runAsync(() async {
      try {
        await check((_, _) async {
          active = false;
          return {'status': 'checked', 'template_compared': true};
        });
        return false;
      } on StateError catch (error) {
        return error.message == '操作已取消';
      }
    });
    expect(active, isFalse);
    expect(stale, isTrue);
    await t.pumpAndSettle();
    expect(find.byType(NoteEditorCanvas), findsNothing);
    expect(t.takeException(), isNull);
  });

  for (final size in [phone, tablet]) {
    testWidgets('render proof and actual paper anchors in current viewport $size', (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = size;
      addTearDown(() {
        t.view.resetPhysicalSize();
        t.view.resetDevicePixelRatio();
      });
      await t.pumpWidget(proofHost());
      await t.pumpAndSettle();
      final context = t.element(find.byType(Scaffold));
      final note = draftNote({
        'title': '花的结构与传粉',
        'note_template': 'diagram',
        'title_color': 'green',
        'blocks': [
          for (final block in noteExamples[NoteTemplate.diagram]!)
            {...block, if (block['figure'] == 'lily') 'circle': '花药'},
          {
            'kind': 'table',
            'columns': ['结构', '功能'],
            'rows': [
              ['柱头', '接收花粉'],
            ],
          },
          {'kind': 'paragraph', 'text': '先观察花药，再对比花药和柱头。'},
        ],
      });
      final proof = await t.runAsync(
        () => measureNote(
          context,
          note,
          image: true,
          phrase: '花药',
          frame: () async {
            await t.pump(const Duration(milliseconds: 16));
          },
        ),
      );
      if (proof == null) fail('${t.takeException()}');
      expect((proof.layout['matches'] as List).length, greaterThanOrEqualTo(2));
      final strokes = proof.layout['strokes'] as List;
      expect(strokes, hasLength(1));
      expect(strokes.first['shape'], 'ellipse');
      final regions = proof.layout['regions'] as Map;
      expect(regions['figure/0/花药'], isNotNull);
      expect(regions.keys.where((k) => k.startsWith('cell/')), hasLength(4));
      expect(proof.png!.length, greaterThan(35000));
      const output = String.fromEnvironment('PI_NOTE_UI');
      if (output != '') {
        final file = File('$lab/$output/proof-${size.width.round()}.png');
        file.parent.createSync(recursive: true);
        file.writeAsBytesSync(proof.png!);
        final wrong = draftNote({
          'title': '花的结构与传粉',
          'note_template': 'diagram',
          'title_color': 'green',
          'blocks': [
            for (final block in noteExamples[NoteTemplate.diagram]!)
              {...block, if (block['figure'] == 'lily') 'circle': '子房'},
            {
              'kind': 'table',
              'columns': ['结构', '功能'],
              'rows': [
                ['柱头', '接收花粉'],
              ],
            },
            {'kind': 'paragraph', 'text': '先观察花药，再对比花药和柱头。'},
          ],
        });
        if (!context.mounted) fail('context lost');
        final seed = await t.runAsync(
          () => measureNote(
            context,
            wrong,
            image: true,
            frame: () async {
              await t.pump(const Duration(milliseconds: 16));
            },
          ),
        );
        File('$lab/$output/fault-${size.width.round()}.png').writeAsBytesSync(seed!.png!);
      }
      await t.pumpAndSettle();
      expect(find.byType(NoteEditorCanvas), findsNothing);
      expect(t.takeException(), isNull);
    });
  }
}
