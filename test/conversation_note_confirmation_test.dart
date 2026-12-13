import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xiaoqi_app/widgets/conversation_note_confirmation.dart';

void main() {
  testWidgets('the A2UI dialog returns the edited note destination', (
    tester,
  ) async {
    Map<String, Object?>? answer;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              answer = await confirmConversationNote(
                context,
                heading: '新建笔记',
                detail: '',
                title: '采购',
                initialNotebook: 'task',
                notebooks: const {'task': '采购任务（将新建）', '1': '默认笔记本'},
              );
            },
            child: const Text('打开'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    expect(find.text('采购任务（将新建）'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '采购成本');
    await tester.tap(find.text('采购任务（将新建）'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('默认笔记本').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('确认'));
    await tester.pumpAndSettle();
    expect(answer, {
      'approved': true,
      'title': '采购成本',
      'notebook': '1',
      'picked': true,
    });
  });
}
