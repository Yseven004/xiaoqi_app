import 'package:a2ui_core/a2ui_core.dart' as a2ui;
import 'package:a2ui_flutter/a2ui_flutter.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xiaoqi_app/config/agent_surface_theme.dart';
import 'package:xiaoqi_app/features/ai_study_annotation/domain/inline_question.dart';
import 'package:xiaoqi_app/pages/home_page.dart'
    show agentQuestionCatalogForTesting, buildAgentQuestionOverlayLayout;

void expectQuietPrevious(WidgetTester tester) {
  final previous = tester.widget<TextButton>(
    find.widgetWithText(TextButton, '上一题'),
  );
  final style = previous.style!;
  expect(previous.onPressed, isNotNull);
  expect(
    style.overlayColor!.resolve({WidgetState.pressed}),
    Colors.transparent,
  );
  expect(style.elevation!.resolve({WidgetState.pressed}), 0);
  expect(style.splashFactory, NoSplash.splashFactory);
  expect(style.overlayColor!.resolve({WidgetState.focused})?.a, greaterThan(0));
}

void main() {
  for (final width in [360.0, 800.0]) {
    testWidgets('neither question arrow paints a pressed overlay at $width', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width, 804);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await _showQuestions(tester, overlay: true, inline: true);
      for (final direction in ['下一题', '上一题']) {
        final label = find.text(direction);
        final boundary = tester.renderObject<RenderRepaintBoundary>(
          find
              .ancestor(of: label, matching: find.byType(RepaintBoundary))
              .first,
        );
        Future<List<int>?> pixels() => tester.runAsync(() async {
          final image = await boundary.toImage();
          try {
            return (await image.toByteData())!.buffer.asUint8List();
          } finally {
            image.dispose();
          }
        });
        final before = await pixels();
        expect(before, isNotEmpty);
        final press = await tester.startGesture(tester.getCenter(label));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 140));
        expect(listEquals(before, await pixels()), isTrue, reason: direction);
        await press.up();
        await tester.pumpAndSettle();
        expect(
          find.text(direction == '下一题' ? '要补充什么？' : '用哪种形式？'),
          findsOneWidget,
        );
      }
    });
  }
  testWidgets(
    'ordinary A2UI questions skip one, swipe and collapse without interrupting',
    (tester) async {
      final actions = await _showQuestions(tester, overlay: true, inline: true);
      expect(find.text('上一题'), findsOneWidget);
      expect(find.text('下一题'), findsOneWidget);
      expect(find.text('推荐'), findsOneWidget);
      expect(find.text('清晰展示对比'), findsOneWidget);
      expect(find.text('暂停'), findsNothing);
      expect(
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, '发送'))
            .onPressed,
        isNull,
      );
      await tester.tap(find.text('跳过'));
      await tester.pumpAndSettle();
      expect(find.text('要补充什么？'), findsOneWidget);
      expectQuietPrevious(tester);
      expect((actions.last.context['draft'] as Map)['format'], {
        'skipped': true,
      });
      await tester.enterText(find.byType(TextField), '按天显示');
      await tester.drag(find.text('要补充什么？'), const Offset(160, 0));
      await tester.pumpAndSettle();
      expect(find.text('用哪种形式？'), findsOneWidget);
      await tester.tap(find.text('表格'));
      await tester.pumpAndSettle();
      expect(find.text('要补充什么？'), findsOneWidget);
      expect(find.text('按天显示'), findsOneWidget);
      expect(actions.every((event) => event.name == 'question_draft'), isTrue);
      await tester.tap(find.byTooltip('收起问题'));
      await tester.pumpAndSettle();
      expect(actions.last.name, 'question_collapse');
      await tester.tap(find.text('发送'));
      await tester.pumpAndSettle();
      expect(actions.last.name, 'question_submit');
      final draft = actions.last.context['draft'] as Map;
      expect(draft['format'], {
        'selected_options': ['表格'],
        'custom_text': '',
      });
      expect(draft['details'], {'custom_text': '按天显示', 'selected_options': []});
    },
  );

  testWidgets('ordinary last skip never submits earlier choices', (
    tester,
  ) async {
    final actions = await _showQuestions(tester, overlay: true, inline: true);
    await tester.tap(find.text('列表'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('跳过'));
    await tester.pumpAndSettle();
    expect(actions.every((e) => e.name == 'question_draft'), isTrue);
    expect((actions.last.context['draft'] as Map)['details'], {
      'skipped': true,
    });
    await tester.tap(find.text('跳过'));
    await tester.pumpAndSettle();
    expect(actions.last.name, 'question_collapse');
    expect(actions.any((e) => e.name == 'question_submit'), isFalse);
  });

  testWidgets('only the final question submits the original answers', (
    tester,
  ) async {
    final actions = await _showQuestions(tester);
    expect(find.text('提交并继续'), findsNothing);
    expect(find.text('下一题'), findsOneWidget);
    await tester.tap(find.text('下一题'));
    await tester.pumpAndSettle();
    final input = find.byType(TextField);
    await tester.showKeyboard(input);
    expect(tester.widget<TextField>(input).focusNode!.hasFocus, isTrue);
    await tester.tap(find.text('提交并继续'));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(input).focusNode!.hasFocus, isFalse);
    expect(find.text('请回答这道必答题'), findsOneWidget);
    expect(find.text('用哪种形式？'), findsOneWidget);
    expect(
      actions.map((event) => event.name),
      isNot(contains('question_submit')),
    );

    await tester.tap(find.text('列表'));
    await tester.pumpAndSettle();
    expect(find.text('要补充什么？'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '保留日期');
    expectQuietPrevious(tester);
    await tester.tap(find.text('上一题'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('下一题'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      '保留日期',
    );
    await tester.tap(find.text('提交并继续'));
    await tester.pumpAndSettle();
    final submitted = actions
        .where((event) => event.name == 'question_submit')
        .single;
    expect(submitted.surfaceId, 'questions');
    expect(submitted.context['answers'], {
      'format': {
        'selected_options': ['列表'],
        'custom_text': '',
      },
      'details': {'selected_options': [], 'custom_text': '保留日期'},
    });
  });

  testWidgets(
    'a paused question keeps its draft and sends continue without submitting',
    (tester) async {
      final actions = await _showQuestions(tester, paused: true);
      final input = tester.widget<TextField>(find.byType(TextField));
      expect(input.enabled, isFalse);
      expect(input.focusNode!.hasFocus, isFalse);
      expect(input.controller!.text, '保留日期');
      expect(find.text('提交并继续'), findsNothing);
      await tester.tap(find.text('继续任务'));
      await tester.pumpAndSettle();
      final continued = actions.single;
      expect(continued.name, 'question_continue_task');
      expect(continued.surfaceId, 'questions');
      expect(continued.context['current_index'], 1);
      expect(continued.context['draft'], {
        'format': {
          'selected_options': ['列表'],
          'custom_text': '',
        },
        'details': {'selected_options': [], 'custom_text': '保留日期'},
      });
    },
  );

  testWidgets('question controls keep their order and use separate actions', (
    tester,
  ) async {
    final actions = await _showQuestions(tester);
    final cancel = find.text('取消任务');
    final pause = find.text('暂停');
    expect(tester.getCenter(cancel).dy, lessThan(tester.getCenter(pause).dy));
    expect(
      tester.getCenter(cancel).dx,
      greaterThan(tester.getCenter(pause).dx),
    );
    final cancelButton = tester.widget<TextButton>(
      find.ancestor(of: cancel, matching: find.byType(TextButton)),
    );
    expect(
      cancelButton.style!.foregroundColor!.resolve({}),
      const Color(0xFFB42318),
    );
    await tester.tap(pause);
    await tester.pumpAndSettle();
    await tester.tap(cancel);
    await tester.pumpAndSettle();
    expect(actions.map((event) => event.name), [
      'question_pause',
      'question_cancel',
    ]);
  });

  testWidgets('closing a visible keyboard blurs without losing the answer', (
    tester,
  ) async {
    await _showQuestions(tester, overlay: true);
    final input = find.byType(TextField);
    final originalField = tester.widget<TextField>(input);
    final focus = originalField.focusNode!;
    final controller = originalField.controller!;
    final card = find.byType(A2uiSurface);
    final barrier = find.byKey(
      const ValueKey('agent-question-keyboard-barrier'),
    );
    final originalBottom = tester.getBottomLeft(card).dy;
    expect(barrier, findsNothing);
    expect(focus.hasFocus, isFalse);
    await tester.enterText(input, '保留日期');
    expect(focus.hasFocus, isTrue);
    addTearDown(tester.view.resetViewInsets);
    tester.view.viewInsets = const FakeViewPadding(bottom: 250);
    await tester.pumpAndSettle();
    expect(barrier, findsOneWidget);
    expect(tester.widget<TextField>(input).focusNode, same(focus));
    expect(tester.widget<TextField>(input).controller, same(controller));
    final ratio = tester.view.devicePixelRatio;
    final keyboardTop =
        (tester.view.physicalSize.height - tester.view.viewInsets.bottom) /
        ratio;
    expect(tester.getBottomLeft(card).dy, closeTo(keyboardTop - 10, .01));
    expect(focus.hasFocus, isTrue);
    tester.view.resetViewInsets();
    await tester.pumpAndSettle();
    expect(barrier, findsNothing);
    expect(tester.widget<TextField>(input).focusNode, same(focus));
    expect(tester.widget<TextField>(input).controller, same(controller));
    expect(tester.getBottomLeft(card).dy, originalBottom);
    expect(focus.hasFocus, isFalse);
    expect(controller.text, '保留日期');
  });

  testWidgets('choosing an option advances while keeping the input focused', (
    tester,
  ) async {
    final actions = await _showQuestions(tester, overlay: true);
    final input = find.byType(TextField);
    await tester.enterText(input, '也保留日期');
    addTearDown(tester.view.resetViewInsets);
    tester.view.viewInsets = const FakeViewPadding(bottom: 250);
    await tester.pumpAndSettle();
    expect(find.text('暂停').hitTestable(), findsOneWidget);
    expect(find.text('下一题').hitTestable(), findsOneWidget);
    await tester.tap(find.text('列表'));
    await tester.pumpAndSettle();
    expect(find.text('要补充什么？'), findsOneWidget);
    final textField = tester.widget<TextField>(input);
    expect(textField.focusNode!.hasFocus, isTrue);
    expect(textField.controller!.text, isEmpty);
    expect(actions.last.context['draft'], {
      'format': {
        'selected_options': ['列表'],
        'custom_text': '也保留日期',
      },
      'details': {'selected_options': [], 'custom_text': ''},
    });
  });
}

Future<List<a2ui.A2uiRendererAction>> _showQuestions(
  WidgetTester tester, {
  bool paused = false,
  bool overlay = false,
  bool inline = false,
}) async {
  final catalog = agentQuestionCatalogForTesting;
  final processor = a2ui.MessageProcessor<ComponentImplementation>(
    catalogs: [catalog],
    defaultVersion: a2ui.A2uiProtocolVersion.v0_9,
  );
  processor.processMessages([
    {
      'version': 'v0.9',
      'createSurface': {'surfaceId': 'questions', 'catalogId': catalog.id},
    },
    {
      'version': 'v0.9',
      'updateComponents': {
        'surfaceId': 'questions',
        'components': [
          {
            'id': 'root',
            'component': 'XiaoqiQuestionPanel',
            if (inline)
              'inline': InlineQuestion.receive(
                {
                  'id': 'group',
                  'questions': [
                    {
                      'id': 'format',
                      'question': '用哪种形式？',
                      'options': ['列表', '表格'],
                      'option_details': ['', '清晰展示对比'],
                      'recommended_index': 1,
                    },
                    {'id': 'details', 'question': '要补充什么？'},
                  ],
                },
                taskId: 'task',
                parentId: 'message',
                prefix: '答复',
              )!.toJson(),
            'questions': [
              {
                'id': 'format',
                'question': '用哪种形式？',
                'options': ['列表', '表格'],
                'required': true,
              },
              {
                'id': 'details',
                'question': '要补充什么？',
                'options': [],
                'required': false,
              },
            ],
            'draft': paused
                ? {
                    'format': {
                      'selected_options': ['列表'],
                      'custom_text': '',
                    },
                    'details': {'selected_options': [], 'custom_text': '保留日期'},
                  }
                : <String, dynamic>{},
            'currentIndex': paused ? 1 : 0,
            'paused': paused,
          },
        ],
      },
    },
  ]);
  final actions = <a2ui.A2uiRendererAction>[];
  final subscription = processor.model.onAction.subscribe(actions.add);
  addTearDown(() {
    subscription.unsubscribe();
    processor.dispose();
  });
  final surface = A2uiSurface(
    surface: processor.model.getSurface('questions')!,
  );
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.orange),
      ),
      home: Builder(
        builder: (windowContext) => Theme(
          data: agentSurfaceTheme(windowContext),
          child: Scaffold(
            resizeToAvoidBottomInset: !overlay,
            body: overlay
                ? LayoutBuilder(
                    builder: (context, constraints) => Stack(
                      fit: StackFit.expand,
                      children: [
                        const SizedBox.expand(),
                        buildAgentQuestionOverlayLayout(
                          keyboardInset: MediaQuery.viewInsetsOf(
                            windowContext,
                          ).bottom,
                          anchorBottom: 12,
                          bottomSafeArea: 0,
                          horizontalInset: 20,
                          availableHeight: constraints.maxHeight,
                          child: surface,
                        ),
                      ],
                    ),
                  )
                : Center(
                    child: SizedBox(
                      width: 300,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxHeight: 330),
                        child: surface,
                      ),
                    ),
                  ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  final colors = Theme.of(tester.element(find.byType(TextField))).colorScheme;
  expect(colors.primary, colors.onSurface);
  return actions;
}
