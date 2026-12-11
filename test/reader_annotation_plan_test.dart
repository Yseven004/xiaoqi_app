import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xiaoqi_app/widgets/reader_annotation_plan.dart';

void main() {
  testWidgets('the reader previews, revises and explicitly accepts the plan', (
    tester,
  ) async {
    final inputs = <String?>[];
    String? saved;
    var previews = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              child: const Text('选段'),
              onPressed: () async {
                saved = await showModalBottomSheet<String>(
                  context: context,
                  builder: (_) => ReaderAnnotationPreview(
                    title: '批注',
                    quote: '当前原文',
                    append: false,
                    generate: (previous, _) async {
                      inputs.add(previous);
                      return previous == null ? '第一条批注' : '按反馈调整的批注';
                    },
                    onPlan: () => previews++,
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('选段'));
    await tester.pumpAndSettle();
    expect(find.text('第一条批注'), findsOneWidget);
    expect(saved, isNull);
    await tester.tap(find.text('换个角度'));
    await tester.pumpAndSettle();
    expect(inputs, [null, '第一条批注']);
    expect(previews, 2);
    expect(saved, isNull);
    await tester.tap(find.text('保存批注'));
    await tester.pumpAndSettle();
    expect(saved, '按反馈调整的批注');
  });

  testWidgets(
    'leaving a pending preview cancels generation without a saved plan',
    (tester) async {
      var cancelled = false;
      final pending = Completer<String>();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ReaderAnnotationPreview(
              title: '批注',
              quote: '当前原文',
              append: false,
              generate: (_, token) {
                token.onCancel(() => cancelled = true);
                return pending.future;
              },
              onPlan: () => fail('a cancelled preview cannot apply a plan'),
            ),
          ),
        ),
      );
      expect(find.text('保存批注'), findsNothing);
      await tester.pumpWidget(const SizedBox());
      expect(cancelled, isTrue);
      pending.complete('过期批注');
      await tester.pump();
    },
  );
}
