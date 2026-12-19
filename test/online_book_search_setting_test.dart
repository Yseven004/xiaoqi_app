import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';

import 'package:xiaoqi_app/features/capabilities/presentation/official_tool_scope.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:xiaoqi_app/config/release.dart';
import 'package:xiaoqi_app/features/capabilities/data/capability_cloud_sync.dart';
import 'package:xiaoqi_app/widgets/online_book_search_setting.dart';
import 'package:xiaoqi_app/widgets/xiaoqi_switch_tile.dart';

void main() {
  testWidgets(
    'book search keeps its position and clears it on account switch',
    (tester) async {
      const firstToken = 'fixture-account-a-token';
      const secondToken = 'fixture-account-b-access-token';
      FlutterSecureStorage.setMockInitialValues({
        'xiaoqi.capabilities.device_token.v1': firstToken,
        'xiaoqi.auth.method.v1': 'email',
        'xiaoqi.auth.email.v1': 'a@example.com',
      });
      final page = OfficialToolScope(
        notifier: ValueNotifier({
          ...officialToolDefaults,
          onlineBookSearchId: true,
        }),
        child: const MaterialApp(
          home: Scaffold(body: OnlineBookSearchSetting()),
        ),
      );
      final oldRead = Completer<http.Response>();
      final newRead = Completer<http.Response>();
      var firstReads = 0;
      var secondReads = 0;
      http.Response json(Object body, [int status = 200]) => http.Response(
        jsonEncode(body),
        status,
        headers: {'content-type': 'application/json'},
      );
      final client = MockClient((request) async {
        switch (request.url.path.split('/').last) {
          case 'health':
            return json({
              'release_id': releaseId,
              'api_contract_version': apiContractVersion,
            });
          case 'verify':
            return json({
              'access_token': secondToken,
              'account_id': 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb',
              'role': 'tester',
              'expires_at':
                  DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600,
              'email': 'b@example.com',
            }, 201);
          case 'me':
            expect(request.method, 'DELETE');
            return json({});
          case 'book-search-settings':
            if (request.headers['Authorization'] == 'Bearer $firstToken') {
              firstReads++;
              return firstReads == 1 ? json({'enabled': true}) : oldRead.future;
            }
            expect(request.headers['Authorization'], 'Bearer $secondToken');
            secondReads++;
            return newRead.future;
          default:
            fail('Unexpected request to ${request.url.path}');
        }
      });
      addTearDown(client.close);

      final tile = find.byType(XiaoqiSwitchTile);
      bool? value() => tester.widget<XiaoqiSwitchTile>(tile).value;
      final thumb = find.descendant(of: tile, matching: find.byType(Transform));
      double position() =>
          tester.widget<Transform>(thumb).transform.getTranslation().x;

      await http.runWithClient(() async {
        await tester.pumpWidget(page);
        await tester.pumpAndSettle();
        expect(value(), isTrue);
        expect(position(), 20.0);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpWidget(page);
        await tester.pump();
        expect(firstReads, 2);
        expect(value(), isTrue);
        expect(position(), 20.0);

        await CapabilityCloudSync.instance.signInWithEmailCode(
          email: 'b@example.com',
          code: 'test-code',
        );
        await tester.pump();
        expect(secondReads, 1);
        expect(value(), isNull);
        expect(thumb, findsNothing);

        oldRead.complete(json({'enabled': true}));
        await tester.pump();
        await tester.pump();
        expect(value(), isNull);
        expect(thumb, findsNothing);

        newRead.complete(json({'enabled': false}));
        await tester.pump();
        await tester.pump();
        expect(value(), isFalse);
        expect(position(), 0.0);
      }, () => client);
    },
  );
}
