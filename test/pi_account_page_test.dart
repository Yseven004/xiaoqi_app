import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:xiaoqi_app/config/release.dart';
import 'package:xiaoqi_app/features/capabilities/data/capability_cloud_sync.dart';
import 'package:xiaoqi_app/pages/pi_account_page.dart';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xiaoqi_app/features/ai_study_annotation/data/ai_conversation_history.dart';
import 'package:xiaoqi_app/models/book_library_item.dart';
import 'package:xiaoqi_app/models/book_library_query.dart';
import 'package:xiaoqi_app/pages/pi_settings_page.dart';
import 'package:xiaoqi_app/services/account_storage.dart';
import 'package:xiaoqi_app/services/book_library_service.dart';
import 'package:xiaoqi_app/services/pi_profile_store.dart';
import 'package:xiaoqi_app/widgets/pi_profile_avatar.dart';
import 'package:xiaoqi_app/widgets/pi_settings_ui.dart';
import 'package:xiaoqi_app/widgets/reading_space_sidebar.dart';

class _Library extends Fake implements BookLibraryService {
  @override
  Future<List<BookLibraryItem>> listBooks({
    BookLibraryQuery query = const BookLibraryQuery(),
  }) async => [];
}

class _History extends Fake implements AiConversationHistoryService {
  @override
  Future<List<AiConversationRecord>> list({
    int? bookId,
    String bookName = '',
    bool allBooks = false,
    bool? companionMode,
    String query = '',
  }) async => [];
}

void main() {
  setUp(() {
    AccountStorage.select(null);
    PiProfileStore.instance.value = const PiProfile();
    FlutterSecureStorage.setMockInitialValues({});
  });

  testWidgets(
    'unbound account retries the check, verifies a QQ address and opens bound details',
    (tester) async {
      const account = '1234567890abcdef1234567890abcdef';
      const token = 'synthetic-session-for-account-test';
      const email = 'pi-test@qq.com';
      FlutterSecureStorage.setMockInitialValues({
        'xiaoqi.auth.beta.session.v1': jsonEncode({
          'access_token': token,
          'account_id': account,
          'expires_at': DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600,
          'role': 'tester',
        }),
      });
      var checks = 0;
      var verified = false;
      final client = MockClient((req) async {
        if (req.url.path == '/health') {
          return http.Response(
            jsonEncode({
              'api_contract_version': apiContractVersion,
              'release_id': releaseId,
            }),
            200,
          );
        }
        expect(req.headers['authorization'], 'Bearer $token');
        if (req.url.path == '/v1/auth/me') {
          checks++;
          if (checks == 1) return http.Response('{}', 503);
          return http.Response(
            jsonEncode({
              'authenticated': true,
              'account_id': account,
              'email': verified ? email : null,
            }),
            200,
          );
        }
        final data = jsonDecode(req.body);
        expect(data['email'], email);
        if (req.url.path == '/v1/auth/beta/email/start') {
          return http.Response('{}', 202);
        }
        expect(req.url.path, '/v1/auth/beta/email/verify');
        expect(data['code'], '123456');
        verified = true;
        return http.Response(
          jsonEncode({'email': email, 'account_id': account}),
          200,
        );
      });
      addTearDown(client.close);
      final cloud = CapabilityCloudSync.forTesting(client)..useBetaSessions();
      await tester.pumpWidget(MaterialApp(home: PiAccountPage(cloud: cloud)));
      await tester.pumpAndSettle();
      Future<void> tap(String label) async {
        final target = find.text(label);
        await tester.ensureVisible(target);
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      expect(find.text('绑定邮箱'), findsNothing);
      await tap('重试');
      expect(find.text('绑定邮箱'), findsOneWidget);
      await tap('找回邮箱');
      await tester.enterText(find.byType(TextField).first, email);
      await tap('获取验证码');
      await tester.enterText(find.byType(TextField).last, '123456');
      await tap('验证并绑定');
      expect(verified, isTrue);
      expect(await cloud.signedInEmail, email);
      expect(find.text(email), findsOneWidget);
      await tap('已绑定');
      expect(find.text('已绑定找回邮箱'), findsOneWidget);
      await tap('重新检查');
      expect(checks, 3);
      expect(find.text('已绑定'), findsOneWidget);
    },
  );

  testWidgets(
    'sidebar profile and bell are separate targets with live unread count',
    (tester) async {
      var profileTaps = 0, bellTaps = 0;
      final unread = ValueNotifier(3);
      addTearDown(unread.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: ReadingSpaceSidebar(
            onNewConversation: () {},
            onOpenBook: (_) {},
            onOpenConversation: (_) {},
            onOpenLibrary: () {},
            onOpenExtensionMarket: () {},
            onOpenAccount: () => profileTaps++,
            onOpenProductMessages: () => bellTaps++,
            unreadProductMessageCount: unread,
            bookLibraryService: _Library(),
            historyService: _History(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byTooltip('设置'), findsNothing);
      final avatar = find.byType(PiProfileAvatar);
      final bell = find.byTooltip('产品消息，3 条未读');
      expect(tester.getCenter(avatar).dx, lessThan(tester.getCenter(bell).dx));
      await tester.tap(bell);
      expect(bellTaps, 1);
      expect(profileTaps, 0);
      unread.value = 0;
      await tester.pumpAndSettle();
      expect(find.byTooltip('产品消息'), findsOneWidget);
      await tester.tap(avatar);
      expect(profileTaps, 1);
    },
  );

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

    await tester.tap(find.text('账号管理'));
    await tester.pumpAndSettle();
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

    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text(original), findsOneWidget);
    expect(PiProfileStore.instance.value.nickname, original);

    await tester.tap(find.text('编辑资料'));
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('账号管理'), findsOneWidget);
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
      settingsGround,
    );
    expect(find.text('重新读取个人资料'), findsNothing);
    final avatar = find.byType(PiProfileAvatar);
    _expectAvatarOutline(tester);
    expect(tester.getSize(avatar), const Size.square(44));
    final avatarImage = tester.widget<Image>(
      find.descendant(of: avatar, matching: find.byType(Image)),
    );
    expect(
      (avatarImage.image as AssetImage).assetName,
      'assets/images/pi_default_avatar.webp',
    );
    expect(find.text('使用统计'), findsOneWidget);
    expect(find.text('找回邮箱'), findsNothing);
    final emailBounds = tester.getRect(
      find.widgetWithText(SettingsRow, '记忆系统'),
    );
    expect(emailBounds.center.dx, 400);
    expect(emailBounds.width, greaterThan(650));
    expect(emailBounds.left, greaterThanOrEqualTo(16));
    final account = tester.getRect(find.widgetWithText(SettingsRow, '账号管理'));
    expect(account.right, emailBounds.right);
    expect(account.height, greaterThanOrEqualTo(48));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'backup subpages require an explicit selection and signing out can be cancelled',
    (tester) async {
      var exits = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: PiSettingsPage(
            onSignOut: () => exits++,
            onRestoreQueued: () => exits++,
          ),
        ),
      );
      await tester.pumpAndSettle();
      Future<void> tap(String label) async {
        await tester.ensureVisible(find.text(label));
        await tester.pumpAndSettle();
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
      }

      await tap('数据管理');
      await tap('导出备份');
      expect(find.text('选择保存位置'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tap('从备份恢复');
      expect(find.widgetWithText(FilledButton, '选择备份文件'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tap('退出登录');
      expect(find.text('退出'), findsOneWidget);
      await tap('取消');
      expect(find.text('设置'), findsOneWidget);
      expect(exits, 0);
    },
  );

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
      expect(
        find.text('工具管理'),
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
      PiSettingsPage(onSignOut: () {}, onRestoreQueued: () {});
}
