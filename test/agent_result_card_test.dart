import 'package:a2ui_flutter/a2ui_flutter.dart';
import 'package:a2ui_flutter/v0_9/basic_catalog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xiaoqi_app/widgets/agent_result_card.dart';

void main() {
  testWidgets('saved result uses one title and keeps content when expanded', (
    tester,
  ) async {
    final base = basicCatalog();
    final catalog = CatalogImplementation(
      id: base.id,
      components: agentResultComponents(base).toList(),
      functions: base.functions.values.toList(),
      definitions: base.definitions,
      schemaId: base.schemaId,
      themeSchema: base.themeSchema,
      protocolVersion: base.protocolVersion,
    );
    final envelopes = <Map<String, dynamic>>[
      {
        'version': 'v0.9',
        'createSurface': {'surfaceId': 'comparison', 'catalogId': catalog.id},
      },
      {
        'version': 'v0.9',
        'updateComponents': {
          'surfaceId': 'comparison',
          'components': [
            {
              'id': 'root',
              'component': 'Column',
              'children': ['title', 'row'],
            },
            {
              'id': 'title',
              'component': 'Text',
              'variant': 'h1',
              'text': '阅读方法对比',
            },
            {
              'id': 'row',
              'component': 'Row',
              'children': ['label', 'value'],
            },
            {'id': 'label', 'component': 'Text', 'text': '精读'},
            {'id': 'value', 'component': 'Text', 'text': '理解论证和证据'},
          ],
        },
      },
    ];
    final showCard = ValueNotifier(true);
    addTearDown(showCard.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ValueListenableBuilder(
            valueListenable: showCard,
            builder: (context, value, _) => value
                ? SavedAgentResultCard(
                    envelopes: envelopes,
                    catalog: catalog,
                    surfaceId: 'comparison',
                  )
                : const SizedBox.shrink(),
          ),
        ),
      ),
    );
    expect(find.text('阅读方法对比'), findsOneWidget);
    expect(find.text('理解论证和证据'), findsOneWidget);
    expect(find.byTooltip('下载卡片'), findsOneWidget);

    await tester.tap(find.byTooltip('放大预览'));
    await tester.pumpAndSettle();
    showCard.value = false;
    await tester.pumpAndSettle();
    expect(find.text('卡片预览'), findsOneWidget);
    expect(find.text('阅读方法对比'), findsOneWidget);
    expect(find.text('理解论证和证据'), findsOneWidget);
    expect(find.byTooltip('下载卡片'), findsOneWidget);

    await tester.tap(find.text('返回对话'));
    await tester.pumpAndSettle();
    expect(find.text('卡片预览'), findsNothing);
  });
}
