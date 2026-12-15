import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xiaoqi_app/pages/pi_account_page.dart';
import 'package:xiaoqi_app/services/account_storage.dart';
import 'package:xiaoqi_app/services/pi_profile_store.dart';
import 'package:xiaoqi_app/widgets/pi_profile_avatar.dart';

void main() {
  setUp(() {
    AccountStorage.select(null);
    PiProfileStore.instance.value = const PiProfile();
    FlutterSecureStorage.setMockInitialValues({});
  });

  testWidgets('user and edit pages fit a narrow phone at large text size', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final original = List.filled(24, '读').join();
    PiProfileStore.instance.value = PiProfile(nickname: original);
    var backgroundTaps = 0;

    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: const TextScaler.linear(2)),
          child: child!,
        ),
        home: Scaffold(
          body: Builder(
            builder: (context) => GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => backgroundTaps++,
              child: Center(
                child: TextButton(
                  onPressed: () => Navigator.of(context).push<void>(
                    MaterialPageRoute(builder: (_) => const _AccountFixture()),
                  ),
                  child: const Text('打开用户页'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开用户页'));
    await tester.pumpAndSettle();
    expect(find.text(original), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('编辑资料'));
    await tester.pumpAndSettle();
    expect(find.text('个人资料'), findsOneWidget);
    expect(find.text('豆包号'), findsNothing);
    expect(find.text('重新读取个人资料'), findsNothing);
    expect(tester.getCenter(find.byTooltip('更换头像')).dx, 160);
    _expectAvatarOutline(tester);
    final done = find.widgetWithText(TextButton, '完成');
    expect(tester.widget<TextButton>(done).onPressed, isNull);
    await tester.tapAt(const Offset(5, 200));
    expect(backgroundTaps, 0);

    final nickname = find.byType(TextField);
    expect(tester.widget<TextField>(nickname).focusNode!.hasFocus, isFalse);
    await tester.enterText(nickname, '草稿昵称');
    await tester.pump();
    expect(tester.widget<TextButton>(done).onPressed, isNotNull);
    final field = tester.widget<TextField>(nickname);
    tester.view.viewInsets = const FakeViewPadding(bottom: 280);
    await tester.pump();
    tester.view.resetViewInsets();
    await tester.pumpAndSettle();
    expect(field.focusNode!.hasFocus, isTrue);

    await tester.enterText(nickname, '');
    tester.view.viewInsets = const FakeViewPadding(bottom: 280);
    await tester.pump();
    tester.view.resetViewInsets();
    await tester.pumpAndSettle();
    expect(field.focusNode!.hasFocus, isFalse);
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(find.text(original), findsOneWidget);
    expect(PiProfileStore.instance.value.nickname, original);

    await tester.tap(find.text('编辑资料'));
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('用户'), findsOneWidget);
  });

  testWidgets('user page keeps a wide centered column on a tablet', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 1280);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(scaffoldBackgroundColor: Colors.grey),
        home: const _AccountFixture(),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      tester.widget<Scaffold>(find.byType(Scaffold)).backgroundColor,
      Colors.white,
    );
    expect(find.text('重新读取个人资料'), findsNothing);
    final avatar = find.byType(PiProfileAvatar);
    _expectAvatarOutline(tester);
    expect(tester.getSize(avatar), const Size.square(60));
    final avatarImage = tester.widget<Image>(
      find.descendant(of: avatar, matching: find.byType(Image)),
    );
    expect(
      (avatarImage.image as AssetImage).assetName,
      'assets/images/pi_default_avatar.png',
    );
    final recoveryEmail = find.widgetWithText(ListTile, '找回邮箱');
    final emailBounds = tester.getRect(recoveryEmail);
    expect(emailBounds.center.dx, 400);
    expect(emailBounds.width, greaterThan(650));
    expect(emailBounds.left, greaterThanOrEqualTo(16));
    final editButton = find.widgetWithText(OutlinedButton, '编辑资料');
    final editBounds = tester.getRect(editButton);
    expect(editBounds.right, emailBounds.right);
    expect(editBounds.height, greaterThanOrEqualTo(48));
    expect(tester.takeException(), isNull);
  });

  for (final role in ['owner', 'tester']) {
    testWidgets('invitation management visibility matches $role', (
      tester,
    ) async {
      FlutterSecureStorage.setMockInitialValues({
        'xiaoqi.auth.beta.session.v1': jsonEncode({
          'access_token': 'beta-test-token-0000000000000000',
          'account_id': '1234567890abcdef1234567890abcdef',
          'expires_at': DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600,
          'role': role,
        }),
      });
      await tester.pumpWidget(const MaterialApp(home: _AccountFixture()));
      await tester.pumpAndSettle();
      expect(
        find.text('内测邀请管理'),
        role == 'owner' ? findsOneWidget : findsNothing,
      );
      expect(
        find.text('市场作品复核'),
        role == 'owner' ? findsOneWidget : findsNothing,
      );
    });
  }
}

void _expectAvatarOutline(WidgetTester tester) {
  final frame = tester.widget<DecoratedBox>(
    find.descendant(
      of: find.byType(PiProfileAvatar),
      matching: find.byType(DecoratedBox),
    ),
  );
  final decoration = frame.decoration as BoxDecoration;
  expect(
    decoration.border,
    const Border.fromBorderSide(BorderSide(color: Color(0xFFA0A9B2))),
  );
  expect(frame.position, DecorationPosition.foreground);
}

class _AccountFixture extends StatelessWidget {
  const _AccountFixture();

  @override
  Widget build(BuildContext context) =>
      PiAccountPage(onSignOut: () {}, onRestoreQueued: () {});
}
