import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xiaoqi_app/pages/pi_login_page.dart';

void main() {
  Future<void> open(
    WidgetTester tester, {
    Size size = const Size(390, 844),
    double scale = 1,
    bool reduced = true,
    GlobalKey? imageKey,
    Future<void> Function(String)? redeem,
    Future<void> Function()? email,
    VoidCallback? success,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            disableAnimations: reduced,
            textScaler: TextScaler.linear(scale),
          ),
          child: child!,
        ),
        home: RepaintBoundary(
          key: imageKey,
          child: PiLoginPage(
            redeemInvite: redeem ?? (_) async {},
            openEmailRecovery: email ?? () async {},
            onAuthenticated: success ?? () {},
          ),
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets('两种入口即时可用，保持居中、可读屏，减少动态时停止绘制', (tester) async {
    var email = 0;
    await open(
      tester,
      email: () async {
        email++;
      },
    );
    final primary = find.widgetWithText(TextButton, '输入邀请码');
    final secondary = find.widgetWithText(TextButton, '用邮箱登录');
    expect(find.byType(TextButton), findsNWidgets(2));
    expect(find.byType(Icon), findsNothing);
    expect(find.byType(TextField), findsNothing);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.bySemanticsLabel('π'), findsOneWidget);
    expect(tester.getCenter(primary).dx, closeTo(195, 1));
    expect(tester.getCenter(secondary).dx, closeTo(195, 1));
    expect(
      tester.getCenter(primary).dy,
      lessThan(tester.getCenter(secondary).dy),
    );
    expect(tester.getSize(primary).height, greaterThanOrEqualTo(48));
    expect(tester.getSize(secondary).height, greaterThanOrEqualTo(48));
    expect(tester.testTextInput.isVisible, isFalse);
    await tester.tap(secondary);
    await tester.pumpAndSettle();
    expect(email, 1);
    expect(tester.binding.hasScheduledFrame, isFalse);
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
  });

  testWidgets('窄屏、大字、横屏、平板的表单可取消，返回不弹键盘', (tester) async {
    for (final size in [
      const Size(320, 568),
      const Size(568, 320),
      const Size(800, 1280),
    ]) {
      await open(tester, size: size, scale: 2.1);
      final primary = find.text('输入邀请码');
      await tester.ensureVisible(primary);
      await tester.tap(primary);
      await tester.pumpAndSettle();
      expect(tester.testTextInput.isVisible, isFalse);
      await tester.ensureVisible(find.text('取消'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsNothing);
      expect(tester.testTextInput.isVisible, isFalse);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('邀请码失焦、空值、失败重试和忙碌期间防重复提交', (tester) async {
    final received = <String>[];
    final pending = Completer<void>();
    var entered = 0;
    await open(
      tester,
      redeem: (value) async {
        received.add(value);
        if (received.length == 1) throw TimeoutException('slow');
        await pending.future;
      },
      success: () {
        entered++;
      },
    );
    await tester.tap(find.text('输入邀请码'));
    await tester.pumpAndSettle();
    final input = find.byType(TextField);
    final node = tester.widget<TextField>(input).focusNode!;
    await tester.tap(input);
    await tester.pump();
    tester.view.viewInsets = const FakeViewPadding(bottom: 260);
    await tester.pump();
    expect(node.hasFocus, isTrue);
    tester.view.resetViewInsets();
    await tester.pumpAndSettle();
    expect(node.hasFocus, isFalse);
    await tester.tap(find.text('进入 π'));
    await tester.pumpAndSettle();
    expect(find.text('请输入邀请码'), findsOneWidget);
    await tester.enterText(input, ' TEST-INVITE ');
    tester.view.viewInsets = const FakeViewPadding(bottom: 260);
    await tester.pump();
    tester.view.resetViewInsets();
    await tester.pump();
    expect(node.hasFocus, isTrue);
    await tester.tap(find.text('开通内测'));
    await tester.pump();
    expect(node.hasFocus, isFalse);
    expect(tester.widget<TextField>(input).controller!.text, ' TEST-INVITE ');
    await tester.tap(input);
    await tester.pump();
    await tester.tap(find.text('进入 π'));
    await tester.pumpAndSettle();
    expect(node.hasFocus, isFalse);
    expect(find.text('连接超时，请重试'), findsOneWidget);
    await tester.tap(find.text('进入 π'));
    await tester.pump();
    expect(find.text('正在开通…'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(input, findsOneWidget);
    expect(entered, 0);
    pending.complete();
    await tester.pumpAndSettle();
    expect(received, ['TEST-INVITE', 'TEST-INVITE']);
    expect(entered, 1);
    expect(input, findsNothing);
  });

  testWidgets('Flutter 实时云雾正常加载，轻点后局部消散、手势取消后复原，休眠不推进', (tester) async {
    final key = GlobalKey();
    await open(tester, reduced: false, imageKey: key);
    // Decoding through the engine happens outside the simulated test clock.
    for (int i = 0; i < 100 && tester.any(find.byType(Image)); i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 30)),
      );
      await tester.pump();
    }
    expect(
      find.byType(Image),
      findsNothing,
      reason: 'The static poster should hand off to the live shader.',
    );
    final boundary =
        key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    Future<Uint8List> pixels() async => (await tester.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: .5);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      image.dispose();
      return bytes!.buffer.asUint8List();
    }))!;
    await tester.pump(const Duration(milliseconds: 50));
    final drag = await tester.startGesture(
      const Offset(52, 275),
      kind: ui.PointerDeviceKind.mouse,
    );
    await tester.pump(const Duration(milliseconds: 120));
    await drag.moveTo(const Offset(140, 260));
    await drag.cancel();
    await tester.tapAt(const Offset(92, 276));
    await tester.pump(const Duration(milliseconds: 460));
    final after = await pixels();
    await tester.pump(const Duration(seconds: 20));
    final recovered = await pixels();
    // Compare the same phase of the cloud cycle with and without the impulse.
    int sum(Uint8List bytes) {
      var red = 0;
      for (int y = 127; y < 146; y++) {
        for (int x = 38; x < 59; x++) {
          red += bytes[(y * 195 + x) * 4];
        }
      }
      return red;
    }

    expect(sum(recovered) - sum(after), greaterThan(399 * 6));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump(const Duration(seconds: 7));
    expect(await pixels(), orderedEquals(recovered));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    await tester.pump(const Duration(seconds: 6));
    final light = await pixels();
    expect(
      light[4 * (54 * 195 + 23)],
      greaterThan(recovered[4 * (54 * 195 + 23)]),
    );
    await tester.tap(find.text('输入邀请码'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 310));
    expect(find.byType(TextField), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 310));
    await tester.pump(const Duration(milliseconds: 220));
    expect(find.byType(TextField), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(tester.takeException(), isNull);
  });
}
