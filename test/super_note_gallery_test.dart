import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pi_resources/note_templates.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xiaoqi_app/features/capabilities/data/capability_models.dart';
import 'package:xiaoqi_app/features/capabilities/presentation/skills_plugins_composer_controls.dart';
import 'package:xiaoqi_app/features/capabilities/presentation/capability_tag_text_controller.dart';
import 'super_note_render_test.dart' as render;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    await render.loadFonts();
  });
  for (final size in [render.phone, render.tablet]) {
    testWidgets('inline picker preserves draft and selects on tap $size', (tester) async {
      final controller = CapabilityTagTextController()..text = '整理课堂要点';
      const group = ValueKey('test-editor');
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      final focus = FocusNode();
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(fontFamily: 'NotoSansCJKSC'),
          debugShowCheckedModeBanner: false,
          builder: (_, child) => RepaintBoundary(key: render.pageKey, child: child),
          home: Scaffold(
            backgroundColor: Colors.white,
            body: Padding(
              padding: const EdgeInsets.all(14),
              child: Align(
                alignment: Alignment.bottomCenter,
                child: SkillsPluginsComposerControls(
                  isReadingSpace: true,
                  isSignedIn: false,
                  tagController: controller,
                  onOpenMenu: focus.unfocus,
                  onOpenMarket: () {},
                  onCapabilitySelected: controller.insertCapability,
                  onDrawingSelected: () {},
                  onSaveReviewDraft: (_) async {},
                  onReviseReviewDraft: (_) async {},
                  onDismissReviewDraft: () {},
                  onDeleteReviewDraft: (_) async {},
                  editorTapRegionGroup: group,
                  composer: SizedBox(
                    height: 92,
                    child: TextField(
                      focusNode: focus,
                      controller: controller,
                      groupId: group,
                      maxLines: 3,
                      decoration: InputDecoration(
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(20)),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      controller.selection = const TextSelection(baseOffset: 0, extentOffset: 2);
      controller.insertCapability(superNotesSelection());
      await tester.pumpAndSettle();
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 120)));
      await tester.pumpAndSettle();
      expect(find.text('图文笔记模板'), findsOneWidget);
      expect(find.byTooltip('搜索图文笔记模板'), findsNothing);
      expect(controller.noteTemplate, isNull);
      expect(controller.messageText, '整理课堂要点');
      final card = find.byKey(const ValueKey('home-composer-capability-panel'));
      final key = find.byKey(const ValueKey('template-diagram'));
      final right = tester.getRect(card).right;
      final initial = tester.getSize(key);
      final last = size == render.phone ? 'cornell' : 'review';
      final next = size == render.phone ? 'review' : 'grammar';
      expect(
        tester.getRect(find.byKey(ValueKey('template-$last'))).right,
        lessThanOrEqualTo(right),
      );
      final nextCard = tester.getRect(find.byKey(ValueKey('template-$next')));
      expect(nextCard.left, lessThan(right));
      expect(nextCard.right, greaterThan(right));
      if (render.capture) {
        await render.writePng(
          tester,
          render.pageKey,
          File('${render.lab}/${render.run}/gallery-${size.width.toInt()}.png'),
        );
      }
      await tester.drag(
        find.byKey(const ValueKey('composer-menu-handle')),
        const Offset(0, -126),
      );
      await tester.pumpAndSettle();
      expect(tester.getSize(key).width, greaterThan(initial.width + 30));
      expect(controller.noteTemplate, isNull);
      await tester.drag(find.byKey(const ValueKey('note-templates')), const Offset(-960, 0));
      await tester.pumpAndSettle();
      await tester.tap(find.text('语法精讲'));
      await tester.pumpAndSettle();
      expect(controller.noteTemplate, NoteTemplate.grammar);
      expect(controller.messageText, '整理课堂要点');
      expect(find.byKey(const ValueKey('note-templates')), findsNothing);
      final data = controller.messageMetadata()!;
      expect(CapabilityTagTextController.executionMetadata(data)['note_template'], 'grammar');
      expect(find.bySemanticsLabel(RegExp('超级笔记 · 语法精讲')), findsWidgets);
      await tester.tap(find.byType(CapabilityInlineTag));
      await tester.pumpAndSettle();
      expect(find.text('图文笔记模板'), findsOneWidget);
      await tester.tap(find.text('语法精讲'));
      await tester.pumpAndSettle();
      expect(controller.noteTemplate, isNull);
      expect(controller.hasNoteTag, isTrue);
      await render.unmount(tester);
      focus.dispose();
      controller.dispose();
    });
  }
}
