import 'dart:convert';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pi_resources/app_actions.dart';
import 'package:pi_resources/builtin_catalog.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:xiaoqi_app/config/release.dart';
import 'package:xiaoqi_app/features/app_actions/app_action_service.dart';
import 'package:xiaoqi_app/features/ai_study_annotation/data/ai_conversation_history.dart';
import 'package:xiaoqi_app/features/capabilities/data/capability_cloud_sync.dart';
import 'package:xiaoqi_app/services/account_storage.dart';
import 'package:xiaoqi_app/services/agent_memory_schema.dart';
import 'package:xiaoqi_app/services/book_library_service.dart';
import 'package:xiaoqi_app/services/database_service.dart';
import 'package:xiaoqi_app/services/pi_profile_store.dart';
import 'package:xiaoqi_app/services/product_messages.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  final id = 'c' * 32;
  late Database db;
  late AppActionService service;
  late bool accepted, permitted;
  late List<String> requests, confirmations;
  var number = 0;
  final exercised = <AppAction>{};
  if (const bool.fromEnvironment('PI_CHECK_ACTION_COVERAGE')) {
    // Only for an unfiltered run of both device suites.
    tearDownAll(() {
      final expected = AppAction.values.where(
        (a) =>
            (a.area == AppArea.extensions ||
            (a.area == AppArea.preferences &&
                a != AppAction.settings &&
                a != AppAction.modelLevel)),
      );
      expect(exercised, unorderedEquals(expected));
    });
  }
  Future<Map<String, dynamic>> run(AppAction action, [Map args = const {}]) async {
    final result = await service.execute(
      AppCommand.parse({'area': action.area.name, 'action': action.name, 'args': args}),
      operationId: 'account/${++number}',
    );
    exercised.add(action);
    return result;
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    AccountStorage.select(id);
    FlutterSecureStorage.setMockInitialValues({
      'xiaoqi.auth.beta.session.v1': jsonEncode({
        'access_token': 'account-fixture-0000000000000000',
        'account_id': id,
        'expires_at': DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600,
        'role': 'tester',
      }),
      'xiaoqi.auth.method.v1': 'email',
      'xiaoqi.auth.email.v1': 'fixture@example.test',
      'xiaoqi.capabilities.device_token.v1': 'fixture-only',
    });
    db = await databaseFactoryFfiNoIsolate.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(singleInstance: false),
    );
    DatabaseService().useDatabaseForTesting(db);
    await DatabaseService().createForTesting(db);
    await ensureAgentMemoryTables(db);
    requests = [];
    confirmations = [];
    accepted = false;
    permitted = true;
    var enabled = true;
    var visible = false;
    var profile = const PiProfile(nickname: '原昵称', revision: 7);
    final client = MockClient((req) async {
      http.Response ok(Map data) => http.Response.bytes(utf8.encode(jsonEncode(data)), 200);
      final path = req.url.path;
      if (req.method == 'PUT') requests.add(path);
      switch (path) {
        case '/health':
          return ok({'release_id': releaseId, 'api_contract_version': apiContractVersion});
        case '/v1/account/profile':
          if (req.method == 'PUT') {
            final body = jsonDecode(req.body);
            expect(body['revision'], profile.revision);
            profile = PiProfile(nickname: body['nickname'], revision: profile.revision + 1);
          }
          return ok(profile.toJson());
        case '/v1/builtin-skill-settings':
          if (req.method == 'PUT') {
            final change = jsonDecode(req.body);
            if (change['menu_item'] == 'builtin:$findSkillsId') {
              visible = change['visible'];
            } else if (change['id'] == findSkillsId) {
              enabled = change['enabled'];
            } else {
              fail('Unregistered tool mutation');
            }
          }
          return ok({
            'settings': {findSkillsId: enabled},
            'menu_overrides': [if (visible) 'builtin:$findSkillsId'],
          });
        default:
          fail('Unexpected request $path');
      }
    });
    final cloud = CapabilityCloudSync.forTesting(client);
    final messages = ProductMessages(
      source: Uri.parse('https://fixture.invalid/messages'),
      client: () => MockClient(
        (_) async => http.Response.bytes(
          utf8.encode(
            jsonEncode({
              'messages': [
                {
                  'id': 'update',
                  'title': '新功能',
                  'body': '产品消息正文',
                  'published_at': '2026-12-15T03:00:00Z',
                },
              ],
            }),
          ),
          200,
        ),
      ),
    );
    await messages.selectAccount(id);
    service = AppActionService(
      active: () => true,
      enabled: (_) => permitted,
      confirm: (title, details) async {
        confirmations.add(title);
        return accepted;
      },
      present: (_, _) async => false,
      conversationId: 'fixture',
      cloud: cloud,
      books: BookLibraryService(),
      history: AiConversationHistoryService(),
      profiles: PiProfileStore.forTesting(cloud, client),
      messages: messages,
    );
    addTearDown(client.close);
  });
  tearDown(() async {
    service.profiles.dispose();
    service.messages.dispose();
    DatabaseService().useDatabaseForTesting(null);
    await db.close();
    AccountStorage.select(null);
  });
  test('本人改名需确认，保留版本，消息被主动标记才转已读', () async {
    final list = await run(AppAction.products);
    final entry = list['items'].single;
    expect(entry['unread'], true);
    expect(entry.containsKey('body'), false);
    expect((await run(AppAction.markProductRead, {'key': entry['key']}))['ok'], true);
    expect((await run(AppAction.products))['items'].single['unread'], false);
    const args = {'title': '新昵称'};
    expect((await run(AppAction.renameProfile, args))['status'], 'cancelled');
    expect(requests, isEmpty);
    accepted = true;
    expect((await run(AppAction.renameProfile, args))['ok'], true);
    expect(requests, ['/v1/account/profile']);
    expect(service.profiles.value.nickname, '新昵称');
    expect(service.profiles.value.revision, 8);
  });
  test('关闭记忆直接执行，重新授权需确认，禁用后不得读取', () async {
    expect((await run(AppAction.setMemory, {'recall': false, 'capture': false}))['ok'], true);
    expect(confirmations, isEmpty);
    expect((await run(AppAction.setMemory, {'recall': true}))['status'], 'cancelled');
    expect((await run(AppAction.memoryPreferences))['recall'], false);
    accepted = true;
    expect((await run(AppAction.setMemory, {'recall': true}))['ok'], true);
    expect((await run(AppAction.memoryPreferences))['recall'], true);
    expect((await run(AppAction.memoryPreferences))['capture'], false);
    permitted = false;
    expect((await run(AppAction.memoryPreferences))['status'], 'unavailable');
  });
  test('个人菜单的显示与工具启用独立，平台操作不可伪装成个人操作', () async {
    const show = {'key': findSkillsId, 'enabled': true};
    const stop = {'key': findSkillsId, 'enabled': false};
    final result = await run(AppAction.tools);
    expect(result['ok'], true, reason: result.toString());
    expect(result['items'].single['visible'], false);
    expect((await run(AppAction.visibleTool, show))['ok'], true);
    expect((await run(AppAction.tools))['items'].single['visible'], true);
    expect((await run(AppAction.enableTool, stop))['status'], 'cancelled');
    expect((await run(AppAction.tools))['items'].single['enabled'], true);
    accepted = true;
    expect((await run(AppAction.enableTool, stop))['ok'], true);
    expect((await run(AppAction.tools))['items'].single['enabled'], false);
    expect((await run(AppAction.visibleTool, show))['ok'], false);
    expect(
      (await run(AppAction.enableTool, {'key': 'official', 'enabled': true}))['ok'],
      false,
    );
    expect(requests, ['/v1/builtin-skill-settings', '/v1/builtin-skill-settings']);
  });
}
