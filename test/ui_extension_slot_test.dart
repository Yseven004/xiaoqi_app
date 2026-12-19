import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xiaoqi_app/config/release.dart';
import 'package:xiaoqi_app/features/capabilities/data/capability_cloud_sync.dart';
import 'package:xiaoqi_app/features/capabilities/data/capability_models.dart';
import 'package:xiaoqi_app/features/capabilities/presentation/capability_tag_text_controller.dart';
import 'package:xiaoqi_app/features/capabilities/presentation/ui_extension_slot.dart';
import 'package:xiaoqi_app/features/capabilities/presentation/ui_extension_web_view.dart';

Map<String, dynamic> entry(
  String slot,
  String title, {
  String renderer = 'schema',
  String component = 'host.card',
  String capability = 'paper-notes',
  String version = 'v1',
  String? action,
  bool authorized = true,
}) => {
  'authorized': authorized,
  'component_version': 1,
  'capability_id': capability,
  'version_id': version,
  'extension_id': title.toLowerCase().replaceAll(' ', '-'),
  'slot': slot,
  'renderer': renderer,
  'component': component,
  'title': title,
  'action': ?action,
  if (renderer == 'web') 'web_html': '<p>panel</p>',
};

void main() {
  test('workspace bridge accepts the bound acknowledgment only', () {
    const nonce = 'frame-secret';
    const rpc = {
      'jsonrpc': '2.0',
      'method': 'ui/open-workspace',
      'id': 'read_1',
    };
    String encode(Map message, {String key = nonce}) =>
        jsonEncode({'nonce': key, 'rpc': message});
    expect(workspaceRequestId(encode(rpc), nonce), 'read_1');
    for (final message in [
      encode(rpc, key: 'other-frame'),
      encode({...rpc, 'id': null}),
      encode({...rpc, 'id': 'bad id'}),
      encode({...rpc, 'method': 'tools/call'}),
      encode({
        ...rpc,
        'params': {'url': 'https://example.org'},
      }),
      'broken json',
      'a' * 2049,
    ]) {
      expect(workspaceRequestId(message, nonce), isNull);
    }
  });

  testWidgets(
    'all seven host slots render authorized components on a phone and open only their workspace',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(320, 680));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      const slots = [
        'reader.toolbar',
        'reader.overlay',
        'reader.sidebar',
        'chat.action',
        'chat.message',
        'workspace.panel',
        'task.status',
      ];
      final rows = [
        for (final slot in slots) entry(slot, '$slot card'),
        entry(
          'reader.toolbar',
          'Annotate',
          renderer: 'native',
          component: 'reader.annotation.toolbar',
          action: 'reader.annotate',
        ),
        entry(
          'chat.action',
          'Paper workspace',
          renderer: 'native',
          component: 'host.action',
          action: 'workspace.open',
        ),
        entry(
          'workspace.panel',
          'Paper HTML',
          renderer: 'web',
          component: 'web.view',
          action: 'workspace.open',
        ),
        entry('workspace.panel', 'Other workspace', capability: 'other'),
        entry('chat.message', 'Denied card', authorized: false),
        entry('chat.message', 'Unknown renderer', renderer: 'other'),
      ];
      var authorizedCalls = 0;
      final list = rows
          .map(UiExtensionEntry.parse)
          .whereType<UiExtensionEntry>()
          .toList();
      await tester.pumpWidget(
        MaterialApp(
          builder: (_, child) => UiExtensionDirectory(
            entries: list,
            authorize: (entry) async {
              expect(entry.capabilityId, 'paper-notes');
              expect(entry.action, 'workspace.open');
              authorizedCalls++;
              return true;
            },
            child: child!,
          ),
          home: Scaffold(
            body: SingleChildScrollView(
              child: Column(
                children: [
                  for (final slot in slots)
                    UiExtensionSlot(
                      slot: slot,
                      nativeBuilder: (_, e, _) => Text('Native ${e.title}'),
                    ),
                ],
              ),
            ),
          ),
        ),
      );
      for (final slot in slots) {
        expect(find.text('$slot card'), findsOneWidget);
      }
      expect(find.text('Native Annotate'), findsOneWidget);
      expect(find.text('Denied card'), findsNothing);
      expect(find.text('Unknown renderer'), findsNothing);
      expect(find.byType(UiExtensionWebView), findsNothing);
      await tester.ensureVisible(find.text('Paper workspace'));
      await tester.tap(find.text('Paper workspace'));
      await tester.pumpAndSettle();
      expect(authorizedCalls, 1);
      expect(find.byType(UiExtensionWebView), findsOneWidget);
      expect(find.text('workspace.panel card'), findsOneWidget);
      expect(find.text('Other workspace'), findsNothing);
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.linux),
  );

  testWidgets(
    'chat action selects its installed version in the ordinary composer after consent',
    (tester) async {
      final composer = CapabilityTagTextController()..text = '处理这份材料';
      addTearDown(composer.dispose);
      final row = UiExtensionEntry.parse({
        ...entry(
          'chat.action',
          '用写作教练检查',
          capability: 'install-7',
          action: 'chat.select',
          renderer: 'native',
          component: 'host.action',
        ),
        'plugin_id': 'writing-coach',
      })!;
      var allowed = false;
      await tester.pumpWidget(
        MaterialApp(
          builder: (_, child) => UiExtensionDirectory(
            entries: [row],
            authorize: (e) async => identical(e, row) && allowed,
            child: child!,
          ),
          home: Scaffold(
            body: UiExtensionSlot(
              slot: 'chat.action',
              onSelectCapability: composer.insertCapability,
            ),
          ),
        ),
      );
      await tester.tap(find.text('用写作教练检查'));
      await tester.pump();
      expect(composer.hasExplicitCapability, isFalse);
      allowed = true;
      await tester.tap(find.text('用写作教练检查'));
      await tester.pump();
      expect(composer.hasExplicitCapability, isTrue);
      expect(composer.messageText.trim(), '处理这份材料');
      final metadata = composer.messageMetadata()!;
      expect(metadata['id'], 'install-7');
      expect(metadata['version_id'], 'v1');
      expect(metadata['type'], 'plugin');
    },
  );

  testWidgets(
    'an open panel cannot switch to another account with the same installation and version',
    (tester) async {
      final session = ValueNotifier(1);
      addTearDown(session.dispose);
      await tester.pumpWidget(
        MaterialApp(
          builder: (_, child) => ValueListenableBuilder<int>(
            valueListenable: session,
            builder: (_, account, _) => UiExtensionDirectory(
              session: account,
              entries: [
                UiExtensionEntry.parse(
                  entry('chat.action', 'Open panel', action: 'workspace.open'),
                )!,
                UiExtensionEntry.parse(
                  entry('workspace.panel', 'Account $account'),
                )!,
              ],
              authorize: (_) async => true,
              child: child!,
            ),
          ),
          home: const Scaffold(body: UiExtensionSlot(slot: 'chat.action')),
        ),
      );
      await tester.tap(find.text('Open panel'));
      await tester.pumpAndSettle();
      expect(find.text('Account 1'), findsOneWidget);
      session.value = 2;
      await tester.pumpAndSettle();
      expect(find.text('此插件面板已关闭'), findsOneWidget);
      expect(find.text('Account 1'), findsNothing);
      expect(find.text('Account 2'), findsNothing);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Open panel'));
      await tester.pumpAndSettle();
      expect(find.text('Account 2'), findsOneWidget);
    },
  );

  testWidgets(
    'version changes discard the old view and late authorization cannot open it',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({
        'xiaoqi.capabilities.device_token.v1': 'test-token',
        'xiaoqi.auth.method.v1': 'email',
        'xiaoqi.auth.email.v1': 'reader@example.com',
      });
      var version = 'v1';
      var allowed = true;
      var shown = true;
      final pending = Completer<http.Response>();
      final calls = <Map>[];
      var requests = 0;
      http.Response reply(Object body) => http.Response(
        jsonEncode(body),
        200,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
      final client = MockClient((request) async {
        switch (request.url.path) {
          case '/health':
            return reply({
              'api_contract_version': apiContractVersion,
              'ui_extensions_v1': true,
            });
          case '/v1/builtin-skill-settings':
            if (request.method == 'PUT') {
              shown = jsonDecode(request.body)['visible'] as bool;
            }
            return reply({
              'settings': {},
              'menu_overrides': [if (shown) 'cap:paper-notes'],
            });
          case '/v1/ui-extensions':
            requests++;
            return reply({
              'items': [
                entry(
                  'chat.action',
                  'Workspace $version',
                  version: version,
                  authorized: allowed,
                  action: 'workspace.open',
                ),
              ],
            });
          case '/v1/ui-extensions/authorize-action':
            calls.add(jsonDecode(request.body) as Map);
            return pending.future;
          default:
            return http.Response('', 404);
        }
      });
      addTearDown(client.close);
      final cloud = CapabilityCloudSync.forTesting(client);
      await tester.pumpWidget(
        MaterialApp(
          builder: (_, child) => UiExtensionHost(cloud: cloud, child: child!),
          home: const Scaffold(body: UiExtensionSlot(slot: 'chat.action')),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Workspace v1'), findsOneWidget);
      await cloud.setToolVisible('cap:paper-notes', false);
      await tester.pumpAndSettle();
      expect(find.text('Workspace v1'), findsNothing);
      expect(allowed, isTrue);
      await cloud.setToolVisible('cap:paper-notes', true);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Workspace v1'));
      await tester.pump();
      expect(calls.single['version_id'], 'v1');
      version = 'v2';
      allowed = false;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      final before = requests;
      (cloud.uiExtensionsRevision as ValueNotifier<int>).value++;
      await tester.pumpAndSettle();
      expect(requests, before);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      pending.complete(reply({'ok': true}));
      await tester.pumpAndSettle();
      expect(find.byType(AppBar), findsNothing);
      expect(find.text('Workspace v1'), findsNothing);
      expect(find.text('Workspace v2'), findsNothing);
      allowed = true;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(find.text('Workspace v2'), findsOneWidget);
      expect(find.text('Workspace v1'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'revoking a running workspace disposes its WebView before a new version is authorized',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({
        'xiaoqi.capabilities.device_token.v1': 'test-token',
        'xiaoqi.auth.method.v1': 'email',
        'xiaoqi.auth.email.v1': 'reader@example.com',
      });
      String version = 'v1';
      var granted = true;
      final client = MockClient((request) async {
        Object body;
        switch (request.url.path) {
          case '/health':
            body = {
              'api_contract_version': apiContractVersion,
              'ui_extensions_v1': true,
            };
          case '/v1/builtin-skill-settings':
            body = {
              'settings': {},
              'menu_overrides': ['cap:paper-notes'],
            };
          case '/v1/ui-extensions':
            body = {
              'items': [
                entry(
                  'workspace.panel',
                  'Paper panel',
                  renderer: 'web',
                  component: 'web.view',
                  action: 'workspace.open',
                  version: version,
                  authorized: granted,
                ),
              ],
            };
          case '/v1/capabilities/paper-notes/ui-grant':
            final change = jsonDecode(request.body) as Map;
            expect(change['version_id'], version);
            granted = change['authorized'] as bool;
            body = {'ok': true};
          default:
            return http.Response('', 404);
        }
        return http.Response(
          jsonEncode(body),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      });
      addTearDown(client.close);
      final cloud = CapabilityCloudSync.forTesting(client);
      CapabilityRecord record() => CapabilityRecord.fromJson({
        'id': 'paper-notes',
        'current_version_id': version,
        'local_owner_email': 'reader@example.com',
      });
      await tester.pumpWidget(
        MaterialApp(
          builder: (_, child) => UiExtensionHost(cloud: cloud, child: child!),
          home: const Scaffold(
            body: UiExtensionSlot(
              slot: 'workspace.panel',
              capabilityId: 'paper-notes',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final old = tester.element(find.byType(UiExtensionWebView));
      await cloud.setUiExtensionGrant(
        record(),
        expectedRevision: 1,
        authorized: false,
      );
      await tester.pumpAndSettle();
      expect(old.mounted, isFalse);
      expect(find.byType(UiExtensionWebView), findsNothing);
      version = 'v2';
      await cloud.setUiExtensionGrant(
        record(),
        expectedRevision: 2,
        authorized: true,
      );
      await tester.pumpAndSettle();
      expect(find.byType(UiExtensionWebView), findsOneWidget);
      expect(tester.element(find.byType(UiExtensionWebView)), isNot(same(old)));
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.linux),
  );

  testWidgets(
    'multiple chat actions leave room for the composer in a short phone viewport',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(320, 320));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final entries = [
        for (var i = 0; i < 12; i++)
          UiExtensionEntry.parse(entry('chat.action', 'Chat action $i'))!,
      ];
      await tester.pumpWidget(
        MaterialApp(
          builder: (_, child) => UiExtensionDirectory(
            entries: entries,
            authorize: (_) async => true,
            child: child!,
          ),
          home: const Scaffold(
            body: Column(
              children: [
                Expanded(child: SizedBox()),
                UiExtensionSlot(slot: 'chat.action'),
                SizedBox(height: 56, child: Text('输入消息')),
              ],
            ),
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      expect(
        tester.getBottomLeft(find.text('输入消息')).dy,
        lessThanOrEqualTo(320),
      );
    },
  );
}
