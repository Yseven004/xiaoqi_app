import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pi_resources/documents.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xiaoqi_app/pages/agent_document_page.dart';
import 'package:xiaoqi_app/widgets/reflow_document_pager.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    const base = 'xiaoqi_harness/genkit_server/pi_resources/fonts/PiDoc';
    await (FontLoader('PiDocumentSerif')
          ..addFont(rootBundle.load('$base-Regular.otf'))
          ..addFont(rootBundle.load('$base-Bold.otf')))
        .load();
    await (FontLoader('NotoSansCJKSC')
          ..addFont(rootBundle.load('assets/fonts/NotoSansCJKsc-Regular.otf')))
        .load();
    await (FontLoader(
      'MaterialIcons',
    )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
  });
  for (final width in [390, 1180]) {
    testWidgets('real document fonts, reader, navigation and share at $width', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(
        width.toDouble(),
        width == 390 ? 844 : 930,
      );
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final boundary = GlobalKey();
      await tester.pumpWidget(
        RepaintBoundary(
          key: boundary,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: ThemeData(fontFamily: 'NotoSansCJKSC'),
            home: AgentDocumentPage(
              article: documents.firstWhere((a) => a.id == 'tools'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      if (width == 390) {
        await tester.tap(find.byTooltip('暗夜模式'));
        await tester.pumpAndSettle();
      }
      expect(find.byType(ReflowDocumentPager), findsOneWidget);
      expect(find.text('π 的工具调用机制'), findsOneWidget);
      const record = bool.fromEnvironment('PI_RECORD_DOCUMENTS');
      if (record) {
        final render =
            boundary.currentContext!.findRenderObject()!
                as RenderRepaintBoundary;
        await tester.runAsync(() async {
          final img = await render.toImage();
          final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
          img.dispose();
          await Directory('.codex-artifacts/pi-docs').create(recursive: true);
          await File(
            '.codex-artifacts/pi-docs/reader-$width.png',
          ).writeAsBytes(bytes!.buffer.asUint8List());
        });
      }
      await tester.tap(find.byTooltip('分享'));
      await tester.pumpAndSettle();
      expect(find.text('分享本篇'), findsOneWidget);
      expect(find.text('分享当前章节'), findsOneWidget);
      expect(find.text('分享全部文档'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('阅读选项'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('目录'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('执行与结果回传').last);
      await tester.pumpAndSettle();
      expect(find.textContaining('图 1'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
    });
  }
}
