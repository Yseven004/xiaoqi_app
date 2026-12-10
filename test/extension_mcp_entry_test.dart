import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xiaoqi_app/features/capabilities/data/capability_models.dart';
import 'package:xiaoqi_app/features/capabilities/presentation/market_skill_editor.dart';
import 'package:xiaoqi_app/features/capabilities/presentation/skill_presentation.dart';
import 'package:xiaoqi_app/pages/extension_market_page.dart';

CapabilityDraft _plugin({bool withMcp = false}) => CapabilityDraft(
  id: 'mcp-entry-test',
  kind: CapabilityKind.plugin,
  name: 'reader',
  description: '读取资料',
  content: '{"name":"reader"}',
  files: withMcp
      ? {
          '.mcp.json': base64Encode(
            utf8.encode(
              '{"mcpServers":{"reading":{"url":"https://mcp.example.com"}}}',
            ),
          ),
        }
      : const {},
  updatedAt: DateTime.utc(2026, 10, 24),
);

void main() {
  testWidgets('personal MCP keeps its saved artwork in settings and preview', (
    tester,
  ) async {
    final bytes = Uint8List.sublistView(
      await rootBundle.load(marketCatalogIconPath('notes')!),
    );
    final connection = McpConnectionRecord(
      id: 'personal-library',
      name: '资料库',
      url: 'https://example.org/mcp',
      hasBearerToken: false,
      presentation: {
        'icon_data': 'data:image/png;base64,${base64Encode(bytes)}',
      },
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () =>
                showMarketMcpConnection(context, connection: connection),
            child: const Text('打开连接'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开连接'));
    await tester.pumpAndSettle();
    final image = find.byWidgetPredicate(
      (w) => w is Image && w.image is MemoryImage,
    );
    void expectSavedImage() {
      final provider = tester.widget<Image>(image).image as MemoryImage;
      expect(provider.bytes, orderedEquals(bytes));
    }

    expectSavedImage();
    await tester.tap(find.text('预览'));
    await tester.pumpAndSettle();
    expect(find.text('MCP 预览'), findsOneWidget);
    expectSavedImage();
  });

  testWidgets(
    'MCP service entry is only inserted after a declaration is detected',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(home: MarketSkillEditor(draft: _plugin())),
      );
      await tester.pumpAndSettle();
      expect(find.text('包含的 MCP'), findsNothing);

      await tester.pumpWidget(
        MaterialApp(
          home: MarketSkillEditor(
            key: const ValueKey('with-mcp'),
            draft: _plugin(withMcp: true),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('包含的 MCP'), findsOneWidget);
    },
  );
}
