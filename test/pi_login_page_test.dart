import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xiaoqi_app/pages/pi_login_page.dart';

const _inviteKey = ValueKey('pi-login-invite');
const _emailKey = ValueKey('pi-login-email');
const _termsKey = ValueKey('pi-login-terms');
const _termsError = '请先阅读并同意《用户协议》和《隐私政策》';

Future<void> _open(
  WidgetTester tester, {
  Size size = const Size(390, 844),
  double scale = 1,
  bool reduced = true,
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
      home: KeyedSubtree(
        key: UniqueKey(),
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

Future<void> _acceptTerms(WidgetTester tester) async {
  final checkbox = find.byKey(_termsKey);
  await tester.ensureVisible(checkbox);
  await tester.pump();
  await tester.tap(checkbox);
  await tester.pumpAndSettle();
}

Future<void> _openInvite(WidgetTester tester) async {
  await _acceptTerms(tester);
  await tester.ensureVisible(find.byKey(_inviteKey));
  await tester.pump();
  await tester.tap(find.byKey(_inviteKey));
  await tester.pumpAndSettle();
  expect(find.text('开通内测'), findsOneWidget);
}

void main() {
  testWidgets('邀请码主入口、邮箱次级入口和协议行；未勾选不打开表单', (tester) async {
    var emails = 0;
    await _open(
      tester,
      email: () async {
        emails++;
      },
    );
    final primary = find.widgetWithText(FilledButton, '输入邀请码');
    final emailEntry = find.widgetWithText(TextButton, '用邮箱登录');
    expect(primary, findsOneWidget);
    expect(emailEntry, findsOneWidget);
    expect(find.byType(Icon), findsNothing);
    expect(find.byType(TextField), findsNothing);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.byType(Image), findsOneWidget);
    expect(
      (tester.widget<Image>(find.byType(Image)).image as AssetImage).assetName,
      'assets/login/pi_login_world.webp',
    );
    expect(tester.getCenter(primary).dx, closeTo(195, 1));
    expect(tester.getCenter(emailEntry).dx, closeTo(195, 1));
    expect(
      tester.getCenter(primary).dy,
      lessThan(tester.getCenter(emailEntry).dy),
    );
    // Phone controls keep the established size; only tablet controls changed.
    expect(tester.getSize(primary).width, closeTo(320, .5));
    expect(tester.getSize(primary).height, closeTo(52, .5));
    expect(tester.getSize(primary).height, greaterThanOrEqualTo(48));
    expect(tester.getSize(emailEntry).height, greaterThanOrEqualTo(48));
    expect(tester.getSize(find.byKey(_termsKey)).height, greaterThanOrEqualTo(48));
    final checkboxRect = tester.getRect(find.byKey(_termsKey));
    final termsTextRect = tester.getRect(find.text('我已阅读并同意'));
    expect(
      termsTextRect.left - (checkboxRect.center.dx + 7.5),
      closeTo(7, .6),
      reason: 'The visible circle and agreement text keep the design 7 dp gap.',
    );
    final linkStyle = DefaultTextStyle.of(
      tester.element(find.text('《用户协议》')),
    ).style;
    expect(linkStyle.decoration, isNot(TextDecoration.underline));
    expect(linkStyle.fontWeight, FontWeight.w600);
    expect(linkStyle.color, const Color(0xFF24211D));
    expect(tester.testTextInput.isVisible, isFalse);

    final primaryRect = tester.getRect(primary);
    final emailRect = tester.getRect(emailEntry);
    await tester.tap(find.byKey(_inviteKey));
    await tester.pumpAndSettle();
    expect(find.text(_termsError), findsOneWidget);
    expect(find.text('开通内测'), findsNothing);
    expect(find.byType(TextField), findsNothing);
    expect(emails, 0);
    expect(tester.testTextInput.isVisible, isFalse);
    // The validation slot is reserved, so showing the message must not push
    // the primary action or the email entry upward.
    expect(tester.getRect(primary), primaryRect);
    expect(tester.getRect(emailEntry), emailRect);
    final errorRect = tester.getRect(find.text(_termsError));
    expect(
      errorRect.top - termsTextRect.bottom,
      inInclusiveRange(2, 9),
      reason: 'The agreement hint stays attached to the sentence above it.',
    );
    expect(
      tester.widget<Text>(find.text(_termsError)).style?.fontSize,
      tester.widget<Text>(find.text('我已阅读并同意')).style?.fontSize,
      reason: 'Agreement copy and its hint use the same type size.',
    );
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));

    await _acceptTerms(tester);
    expect(find.text(_termsError), findsNothing);
    expect(tester.getRect(primary), primaryRect);
    expect(tester.getRect(emailEntry), emailRect);
    await tester.tap(find.byKey(_emailKey));
    await tester.pumpAndSettle();
    expect(emails, 1);

    await tester.tap(find.byKey(_inviteKey));
    await tester.pumpAndSettle();
    expect(find.text('开通内测'), findsOneWidget);
    expect(find.text('邀请码'), findsOneWidget);
    expect(find.byType(TextField), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsNothing);
    expect(tester.testTextInput.isVisible, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('登录页是静态插画：减少动态与普通模式都没有持续动画', (tester) async {
    await _open(tester, reduced: false);
    await tester.pumpAndSettle();
    expect(find.byType(Image), findsOneWidget);
    expect(tester.binding.hasScheduledFrame, isFalse);
    await tester.pump(const Duration(milliseconds: 600));
    expect(tester.binding.hasScheduledFrame, isFalse);
    expect(find.byType(CircularProgressIndicator), findsNothing);
  });

  testWidgets('平板竖屏与横屏使用各自整屏画布，并收小平板按钮', (tester) async {
    for (final spec in [
      (
        size: const Size(800, 1280),
        asset: 'assets/login/pi_login_tablet_world.webp',
        width: 448.0,
        height: 60.0,
        landscape: false,
      ),
      (
        size: const Size(1200, 1920),
        asset: 'assets/login/pi_login_tablet_world.webp',
        width: 448 * 1.35,
        height: 60 * 1.35,
        landscape: false,
      ),
      (
        size: const Size(1280, 800),
        asset: 'assets/login/pi_login_landscape_world.webp',
        width: 448.0,
        height: 60.0,
        landscape: true,
      ),
      (
        size: const Size(1728, 1080),
        asset: 'assets/login/pi_login_landscape_world.webp',
        width: 448 * 1.35,
        height: 60 * 1.35,
        landscape: true,
      ),
    ]) {
      await _open(tester, size: spec.size);
      final primary = find.widgetWithText(FilledButton, '输入邀请码');
      final image = find.byType(Image);
      expect(image, findsOneWidget);
      expect(
        (tester.widget<Image>(image).image as AssetImage).assetName,
        spec.asset,
      );
      expect(tester.getCenter(primary).dx, closeTo(spec.size.width / 2, 1));
      expect(tester.getCenter(image).dx, closeTo(spec.size.width / 2, 1));
      expect(tester.getSize(image), spec.size);
      expect(tester.getSize(primary).width, closeTo(spec.width, .6));
      expect(tester.getSize(primary).height, closeTo(spec.height, .6));
      expect(find.byType(TextField), findsNothing);
      expect(find.text('用邮箱登录'), findsOneWidget);
      expect(find.byKey(_termsKey), findsOneWidget);
      expect(find.text(_termsError), findsNothing);
      expect(tester.takeException(), isNull);

      await _acceptTerms(tester);
      await tester.ensureVisible(find.byKey(_inviteKey));
      await tester.pump();
      await tester.tap(find.byKey(_inviteKey));
      await tester.pumpAndSettle();
      expect(find.text('开通内测'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
    }
  });

  testWidgets('窄屏、大字、横屏、平板的表单可取消，返回不弹键盘', (tester) async {
    for (final size in [
      const Size(390, 844),
      const Size(320, 568),
      const Size(568, 320),
      const Size(800, 1280),
      const Size(1280, 800),
    ]) {
      await _open(tester, size: size, scale: 2.1);
      await _acceptTerms(tester);
      final primary = find.byKey(_inviteKey);
      await tester.ensureVisible(primary);
      await tester.pump();
      await tester.tap(primary);
      await tester.pumpAndSettle();
      expect(find.text('开通内测'), findsOneWidget);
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
    await _open(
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
    await _openInvite(tester);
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
}
