import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xiaoqi_app/pages/pi_product_messages_page.dart';
import 'package:xiaoqi_app/services/product_messages.dart';

final _uri = Uri.https('releases.example.test', '/product-messages.json');

Map<String, String> _message({
  String id = 'release-1',
  String title = '版本公告',
  String date = '2026-12-11T10:00:00+08:00',
}) => {
  'id': id,
  'title': title,
  'body': '这次更新包含已验证的改进。' * 20,
  'published_at': date,
  'type': 'update',
};

http.Response _feed(List<Object> messages) =>
    http.Response.bytes(utf8.encode(jsonEncode({'messages': messages})), 200);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('read receipts follow the account and stable message ID', () async {
    var published = [
      _message(),
      _message(id: 'older', date: '2026-12-10T00:00:00Z'),
    ];
    final feed = ProductMessages(
      source: _uri,
      client: () => MockClient((_) async => _feed(published)),
    );
    addTearDown(feed.dispose);

    await feed.selectAccount('account-a');
    await feed.refresh();
    expect(feed.messages.map((entry) => entry.id), ['release-1', 'older']);
    expect(feed.unreadCount.value, 2);
    await feed.markRead('release-1');
    expect(
      feed.unreadCount.value,
      1,
      reason: 'one other message is still unread',
    );
    await feed.markRead('older');
    expect(feed.unreadCount.value, 0);

    published = [_message(title: '更正后的版本公告')];
    await feed.refresh();
    expect(feed.messages.single.title, '更正后的版本公告');
    expect(feed.unreadCount.value, 0);
    published = [...published, _message(id: 'new-announcement')];
    await feed.refresh();
    expect(feed.unreadCount.value, 1);
    await feed.selectAccount('account-b');
    expect(feed.unreadCount.value, 2);
    await feed.selectAccount(null);
    expect(feed.unreadCount.value, 0);
    await feed.selectAccount('account-a');
    expect(feed.unreadCount.value, 1);
  });

  test(
    'keeps the last valid inbox offline and accepts official withdrawal',
    () async {
      final valid = [_message()];
      final online = ProductMessages(
        source: _uri,
        client: () => MockClient((_) async => _feed(valid)),
      );
      addTearDown(online.dispose);
      await online.selectAccount('account-a');
      await online.refresh();
      await online.markRead('release-1');

      var response = http.Response('', 503);
      final restarted = ProductMessages(
        source: _uri,
        client: () => MockClient((_) async => response),
      );
      addTearDown(restarted.dispose);
      await restarted.selectAccount('account-a');
      await restarted.refresh();
      expect(restarted.failed, isTrue);
      expect(restarted.messages.single.id, 'release-1');
      expect(restarted.unreadCount.value, 0);

      response = _feed([_message(), _message()]);
      await restarted.refresh();
      expect(restarted.failed, isTrue);
      expect(restarted.messages, hasLength(1));

      response = _feed([_message(date: '2026-02-30T00:00:00Z')]);
      await restarted.refresh();
      expect(restarted.failed, isTrue);
      expect(restarted.messages, hasLength(1));

      response = _feed([]);
      await restarted.refresh();
      expect(restarted.failed, isFalse);
      expect(restarted.messages, isEmpty);
    },
  );

  testWidgets(
    'opens update details and clears the unread count on a narrow screen',
    (tester) async {
      tester.view.physicalSize = const Size(320, 620);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final feed = ProductMessages(
        source: _uri,
        client: () => MockClient(
          (_) async => _feed([_message(title: '产品版本更新说明和已知改进' * 4)]),
        ),
      );
      addTearDown(feed.dispose);
      await feed.selectAccount('account-a');

      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(2)),
            child: child!,
          ),
          home: PiProductMessagesPage(messages: feed),
        ),
      );
      await tester.pumpAndSettle();
      final item = find.text('产品版本更新说明和已知改进' * 4);
      expect(item, findsOneWidget);
      expect(feed.unreadCount.value, 1);
      expect(tester.takeException(), isNull);

      await tester.tap(item);
      await tester.pumpAndSettle();
      expect(feed.unreadCount.value, 0);
      await tester.scrollUntilVisible(
        find.byType(SelectableText),
        180,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.byType(SelectableText), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(item, findsOneWidget);
    },
  );
}
