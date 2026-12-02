import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xiaoqi_app/features/capabilities/data/capability_cloud_sync.dart';
import 'package:xiaoqi_app/models/book_recognition.dart';
import 'package:xiaoqi_app/services/book_library_service.dart';
import 'package:xiaoqi_app/widgets/book_source_import.dart';

void main() {
  for (final (name, size, topRight, scale) in [
    ('tablet header', const Size(800, 1280), true, 1.0),
    ('phone empty state', const Size(320, 720), false, 1.0),
    ('large-text phone empty state', const Size(320, 630), false, 1.6),
  ]) {
    testWidgets('book source menu opens below the $name import button', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      final library = _Library();
      await tester.binding.setSurfaceSize(size);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
          home: Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(20),
              child: Align(
                alignment: topRight
                    ? Alignment.topRight
                    : const Alignment(0, .15),
                child: Builder(
                  builder: (anchor) => FilledButton(
                    onPressed: () => showExistingBookSourceImport(
                      anchor,
                      bookId: 4,
                      library: library,
                      anchorContext: anchor,
                    ),
                    child: const Text('导入资料'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final button = find.byWidgetPredicate((widget) => widget is FilledButton);
      final anchor = tester.getRect(button);
      await tester.tap(button);
      await tester.pumpAndSettle();

      final pointer = find.byWidgetPredicate((widget) {
        if (widget is! SvgPicture) return false;
        final loader = widget.bytesLoader;
        return loader is SvgAssetLoader &&
            loader.assetName == 'assets/images/book_import_menu_pointer.svg';
      });
      final card = find.ancestor(
        of: find.text('支持 PDF、EPUB'),
        matching: find.byWidgetPredicate(
          (widget) => widget is Material && widget.elevation == 12,
        ),
      );
      final menu = tester.getRect(card);
      expect(tester.getRect(pointer).top, closeTo(anchor.bottom, .01));
      expect(tester.getRect(pointer).center.dx, closeTo(anchor.center.dx, .01));
      expect(menu.top, closeTo(anchor.bottom + 14, .01));
      expect(menu.left, greaterThanOrEqualTo(16));
      expect(menu.right, lessThanOrEqualTo(size.width - 16));
      if (topRight) expect(menu.right, closeTo(anchor.right, .01));
      expect(find.text('本机导入'), findsOneWidget);
      expect(find.text('微信导入'), findsOneWidget);
      expect(find.text('网上找书'), findsOneWidget);
      expect(find.text('扫描/输入 ISBN'), findsNothing);
      expect(find.byTooltip('关闭'), findsNothing);
      if (scale > 1) {
        final online = find.text('网上找书').hitTestable();
        if (!online.tryEvaluate()) {
          final scrollView = find.descendant(
            of: card,
            matching: find.byType(SingleChildScrollView),
          );
          await tester.drag(scrollView, const Offset(0, -320));
          await tester.pumpAndSettle();
        }
        expect(online, findsOneWidget);
        expect(tester.getRect(card), menu);
        await tester.tap(online);
        await tester.pumpAndSettle();
        expect(find.text('想找哪本书？'), findsOneWidget);
        expect(find.byTooltip('发送'), findsOneWidget);
        expect(pointer, findsNothing);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.text('想找哪本书？'), findsNothing);
        expect(tester.takeException(), isNull);
        return;
      }

      await tester.tapAt(Offset(size.width / 2, 12));
      await tester.pumpAndSettle();
      expect(pointer, findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  for (final wechat in [false, true]) {
    testWidgets(
      'account switch dismisses only the ${wechat ? 'WeChat guide' : 'existing-book chooser'}',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        void account(String email) =>
            FlutterSecureStorage.setMockInitialValues({
              'xiaoqi.capabilities.device_token.v1': 'test-token',
              'xiaoqi.auth.method.v1': 'email',
              'xiaoqi.auth.email.v1': email,
            });
        account('first@example.test');
        addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));
        final navigator = GlobalKey<NavigatorState>();
        final library = _Library();
        var dismissed = false;
        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: navigator,
            home: Scaffold(
              body: Builder(
                builder: (context) => FilledButton(
                  onPressed: () async {
                    await showExistingBookSourceImport(
                      context,
                      bookId: 4,
                      library: library,
                    );
                    dismissed = true;
                  },
                  child: const Text('给这本书导入资料'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('给这本书导入资料'));
        await tester.pumpAndSettle();
        if (wechat) {
          await tester.tap(find.text('微信导入'));
          await tester.pumpAndSettle();
        }
        final oldDialog = find.text(
          wechat ? '选择已保存文件' : '本机导入',
          skipOffstage: false,
        );
        expect(oldDialog, findsOneWidget);
        final unrelated = MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: Text('独立登录页')),
        );
        unawaited(navigator.currentState!.push(unrelated));
        await tester.pumpAndSettle();

        account('second@example.test');
        final revision =
            CapabilityCloudSync.instance.emailSessionRevision
                as ValueNotifier<int>;
        revision.value++;
        await tester.pumpAndSettle();
        expect(oldDialog, findsNothing);
        expect(unrelated.isCurrent, isTrue);
        expect(find.text('独立登录页'), findsOneWidget);
        expect(dismissed, isTrue);
        expect(tester.takeException(), isNull);
      },
    );
  }
}

class _Library extends BookLibraryService {
  @override
  Future<BookRecord?> getBook(int id) async =>
      BookRecord(id: id, title: '测试读本');

  @override
  Future<bool> hasBookBody(int bookId) async => false;
}
