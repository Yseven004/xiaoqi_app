import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xiaoqi_app/features/capabilities/data/capability_models.dart';
import 'package:xiaoqi_app/features/capabilities/presentation/market_skill_editor.dart';

void main() {
  testWidgets('keeps an overlong imported intro until the author shortens it', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    final longIntro = List.filled(25, '字').join();
    await tester.pumpWidget(
      MaterialApp(
        home: MarketSkillEditor(
          draft: CapabilityDraft(
            id: 'summary-validation',
            name: 'reading',
            description: '技能运行说明',
            content: '---\nname: reading\ndescription: 技能运行说明\n---\n# 阅读辅助',
            presentation: {'title': '阅读辅助', 'short_description': longIntro},
            updatedAt: DateTime(2026, 12, 10),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final input = find.byKey(const ValueKey('market-authoring-简介'));
    final save = find.ancestor(
      of: find.text('保存草稿'),
      matching: find.byType(TextButton),
    );
    expect(tester.widget<TextField>(input).controller!.text, longIntro);
    expect(find.text('25/24'), findsOneWidget);
    expect(tester.widget<TextButton>(save).onPressed, isNull);
    await tester.enterText(input, '整理本周的读书笔记。');
    await tester.pumpAndSettle();
    expect(find.text('10/24'), findsOneWidget);
    expect(tester.widget<TextButton>(save).onPressed, isNotNull);
    expect(tester.takeException(), isNull);
  });
}
