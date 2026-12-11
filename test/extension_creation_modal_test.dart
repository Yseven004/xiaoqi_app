import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xiaoqi_app/features/capabilities/data/capability_cloud_sync.dart';
import 'package:xiaoqi_app/features/capabilities/data/capability_models.dart';
import 'package:xiaoqi_app/features/capabilities/data/capability_store.dart';
import 'package:xiaoqi_app/features/capabilities/presentation/market_skill_editor.dart';

void main() {
  testWidgets('saves an overlong imported intro but blocks publication', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    final cloud = CapabilityCloudSync.forTesting(
      MockClient((_) => throw StateError('This draft should stay local')),
    )..useBetaSessions();
    final store = CapabilityStore.instance;
    final longIntro = List.filled(25, '字').join();
    const shortIntro = '整理本周的读书笔记。';
    await tester.pumpWidget(
      MaterialApp(
        home: MarketSkillEditor(
          cloud: cloud,
          openPreview: (_, _) async => true,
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
    final save = find.text('保存草稿');
    expect(tester.widget<TextField>(input).controller!.text, longIntro);
    expect(find.text('25/24'), findsOneWidget);
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(
      (await store.authoringDrafts(
        null,
      )).single.presentation['short_description'],
      longIntro,
    );

    await tester.tap(find.text('预览'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('确认发布'));
    await tester.pumpAndSettle();
    final formScroll = find
        .descendant(
          of: find.byType(ListView).first,
          matching: find.byType(Scrollable),
        )
        .first;
    final publishError = find.text('请将简介精简到 24 字以内。');
    await tester.scrollUntilVisible(publishError, 160, scrollable: formScroll);
    expect(publishError, findsOneWidget);
    await tester.scrollUntilVisible(input, -160, scrollable: formScroll);
    expect(tester.widget<TextField>(input).controller!.text, longIntro);

    await tester.enterText(input, shortIntro);
    await tester.pumpAndSettle();
    expect(find.text('10/24'), findsOneWidget);
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(
      (await store.authoringDrafts(
        null,
      )).single.presentation['short_description'],
      shortIntro,
    );
    expect(tester.takeException(), isNull);
  });
}
