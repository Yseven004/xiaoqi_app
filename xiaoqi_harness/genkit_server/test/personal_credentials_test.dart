import 'dart:convert';
import 'dart:io';

import 'package:genkit/genkit.dart';
import 'package:test/test.dart';
import 'package:xiaoqi_genkit_server/src/capability_review.dart';
import 'package:xiaoqi_genkit_server/src/personal_api.dart';
import 'package:xiaoqi_genkit_server/src/personal_tool_service.dart';
import 'package:xiaoqi_genkit_server/src/store.dart';
import 'package:xiaoqi_genkit_server/src/tool_execution.dart';
import 'package:xiaoqi_genkit_server/src/turn_contract.dart';

const _access = 'local-fake/opaque+value=';
const _api = {
  'url': 'https://club.example/excerpts',
  'method': 'POST',
  'auth': 'oauth',
};
const _quotes = {
  'quotes': [
    '《秘密花园》The Secret Garden',
    '这段书摘讨论 password、token、令牌和密码的区别。',
    '章节 https://example.com/notes?chapter=1',
    '今天完成了 3 篇读书笔记。',
  ],
};

void main() {
  final rejected = throwsA(
    isA<FormatException>().having(
      (e) => e.source,
      'does not embed the submitted data',
      isNull,
    ),
  );
  test(
    'active credential detection scans keys, values and escaped nested JSON',
    () {
      for (final sample in [
        _access,
        r'local\u002dfake\/opaque+value=',
        'local-fake%2Fopaque%2Bvalue%3D',
        'local-\u200bfake/opaque+value=',
        jsonEncode({'value': r'local-fake/opaque\u002bvalue='}),
      ]) {
        for (final only in [false, true]) {
          for (final value in [
            {sample: 'name'},
            {
              'data': [
                {'title': sample},
              ],
            },
          ]) {
            expect(
              () => CapabilityReview.checkCredentials(
                value,
                bearerToken: _access,
                onlyCurrentToken: only,
              ),
              rejected,
            );
          }
        }
      }
      const example = {'text': 'password=multiple-words'};
      CapabilityReview.checkCredentials(example, onlyCurrentToken: true);
      CapabilityReview.checkCredentials(
        example,
        bearerToken: _access,
        onlyCurrentToken: true,
      );
      expect(() => CapabilityReview.checkCredentials(example), rejected);
    },
  );

  test('ordinary excerpts survive the strict preview and response checks', () {
    final request = PersonalApi.parse(_api).prepare(_quotes);
    expect(jsonDecode(request.body), _quotes);
    expect(
      PersonalRequest.decodeResponse(request.body, bearerToken: _access),
      _quotes,
    );
    expect(PersonalRequest.decodeResponse('', bearerToken: _access), isNull);
  });

  test(
    'reject sensitive requests, responses and credential echoes before use',
    () async {
      final api = PersonalApi.parse(_api);
      for (final text in [
        'AKIA' + 'X' * 16,
        'AIza' + 'w' * 35,
        'eyJabcdefgh.abcdefgh.abcdefghijkl',
        'https://account:example@example.com/',
        r'{"access\u005ftoken":"not-an-actual-token"}',
        'access%5ftoken%3Dexample-secret',
      ]) {
        final payload = {
          'quotes': [text],
        };
        expect(() => api.prepare(payload), rejected);
        expect(
          () => PersonalRequest.decodeResponse(jsonEncode(payload)),
          rejected,
        );
      }
      for (final raw in [
        'invalid non-JSON private response',
        jsonEncode({'status': _access}),
        r'{"ok":"local-fake\/opaque\u002bvalue=","ok":"safe"}',
        jsonEncode({'data': Uri.encodeComponent(_access)}),
      ]) {
        expect(
          () => PersonalRequest.decodeResponse(raw, bearerToken: _access),
          rejected,
        );
      }
      final request = api.prepare({'text': _access});
      await HttpOverrides.runZoned(() async {
        await expectLater(
          PersonalRequest.send(
            request,
            _access,
            CancellationController().token,
            () {},
          ),
          rejected,
        );
      }, createHttpClient: (_) => fail('must reject before opening transport'));
    },
  );

  test(
    'inputs and expected results are checked before the offline worker and preview journal',
    () async {
      final root = Directory.systemTemp.createTempSync('pi-credential-');
      final store = CloudStore(root: root.path);
      addTearDown(() {
        store.close();
        root.deleteSync(recursive: true);
      });
      var calls = 0;
      final service = PersonalToolService(store, 'alice', 'task', (
        _,
        data,
      ) async {
        calls++;
        return data;
      }, () {});
      const create = {
        'action': 'create',
        'name': '摘录',
        'description': '整理书摘',
        'key': 'quotes',
        'source': 'def run(data):\n    return data',
        'input': _quotes,
        'expected': _quotes,
      };
      const sensitive = {
        'quotes': ['https://alice:example@example.com'],
      };
      for (final network in [false, true]) {
        for (final field in ['input', 'expected']) {
          await expectLater(
            service.apply({
              ...create,
              if (network) 'api': _api,
              field: sensitive,
            }, save: false),
            rejected,
          );
        }
      }
      expect(calls, 0);
      expect(store.list('private-tool/alice/'), isEmpty);
      final created = await service.apply({
        ...create,
        'api': _api,
      }, save: false);
      expect(calls, 1);
      store.put('task/alice/task', {'status': 'running'}, null);
      final owner = ToolExecution(
        store,
        'alice',
        'task',
        TurnContract(mode: 'revise', imageLimit: 0),
        requestIdentity: 'quotes',
      )..bind();
      final run = {'action': 'run', 'id': created['id'], 'input': sensitive};
      await expectLater(service.prepareApi(run, owner), rejected);
      expect(calls, 1);
      expect(store.get('task/alice/task')!.value['scope_operations'], isNull);
    },
  );
}
