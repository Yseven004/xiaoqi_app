import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xiaoqi_app/config/release.dart';
import 'package:xiaoqi_app/features/capabilities/data/capability_cloud_sync.dart';
import 'package:xiaoqi_app/features/capabilities/data/capability_models.dart';
import 'package:xiaoqi_app/features/capabilities/data/capability_store.dart';
import 'package:xiaoqi_app/features/capabilities/presentation/market_skill_editor.dart';
import 'package:xiaoqi_app/pages/extension_market_page.dart';

void main() {
  testWidgets('saves an overlong imported intro as a draft only', (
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
    final formScroll = find
        .descendant(
          of: find.byType(ListView).first,
          matching: find.byType(Scrollable),
        )
        .first;
    final saveError = find.text('请将简介精简到 24 字以内。');
    await tester.scrollUntilVisible(saveError, 160, scrollable: formScroll);
    expect(saveError, findsOneWidget);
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

  testWidgets(
    'preview saves to the personal library without public publishing',
    (tester) async {
      const owner = 'owner@example.com';
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({
        'xiaoqi.capabilities.device_token.v1': 'fixture',
        'xiaoqi.auth.method.v1': 'email',
        'xiaoqi.auth.email.v1': owner,
      });
      http.Response reply(Object value) => http.Response.bytes(
        utf8.encode(jsonEncode(value)),
        200,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
      final writes = <String>[];
      final cloud = CapabilityCloudSync.forTesting(
        MockClient((request) async {
          final path = request.url.path;
          if (path == '/health') {
            return reply({
              'api_contract_version': apiContractVersion,
              'capability_market_v2': true,
            });
          }
          writes.add(path);
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          if (path.endsWith('/drafts')) {
            return reply({
              'draft': {...body['draft'] as Map, 'cloud_revision': 1},
            });
          }
          if (path.endsWith('/capabilities/sync')) {
            return reply({
              'record': {...body['record'] as Map, 'cloud_revision': 1},
            });
          }
          return http.Response('Unexpected API call', 403);
        }),
      );
      final draft = CapabilityDraft(
        id: 'personal-preview',
        name: 'reading',
        description: '阅读摘要',
        content: '---\nname: reading\ndescription: 阅读摘要\n---\n# 阅读辅助',
        cloudOwnerEmail: owner,
        updatedAt: DateTime(2026, 12, 11),
      );
      await tester.binding.setSurfaceSize(const Size(834, 1194));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      ExtensionCreationResult? saved;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) {
              return Scaffold(
                body: TextButton(
                  onPressed: () async => saved = await showExtensionCreation(
                    context,
                    draft: draft,
                    cloud: cloud,
                  ),
                  child: const Text('打开编辑器'),
                ),
              );
            },
          ),
        ),
      );
      await tester.tap(find.text('打开编辑器'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('预览'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('保存到我的技能'));
      await tester.pumpAndSettle();
      expect(saved, ExtensionCreationResult.savedToLibrary);
      expect(writes, ['/v1/drafts', '/v1/capabilities/sync']);
      final record = await CapabilityStore.instance.findForOwner(
        draft.id,
        owner,
      );
      expect(record?.syncState, CapabilitySyncState.synced);
      expect(record?.cloudRevision, 1);
    },
  );
}
