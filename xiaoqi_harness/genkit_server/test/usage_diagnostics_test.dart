import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:test/test.dart';
import 'package:xiaoqi_genkit_server/src/agent_usage.dart';
import 'package:xiaoqi_genkit_server/src/usage_dashboard.dart';
import 'package:xiaoqi_genkit_server/src/usage_trace.dart';
import 'package:xiaoqi_genkit_server/src/store.dart';

const a = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
    b = 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';
String acct(String id) => sha256.convert(utf8.encode(id)).toString();
UsageMap fixture(int i, String status, {String source = a}) {
  final sample = beginUsage(
    {},
    'r',
    100 + i,
    learningId: 7,
    title: '旧名称',
    device: source,
  );
  return {
    ...sample,
    ...finishUsage(sample, status, 600 + i),
    'task_id': 'k$i',
    'key': 'k$i',
    'status': status,
    'account': '我的',
  };
}

void main() {
  test(
    'device timings are attached to the matching snapshot even on late arrival',
    () {
      UsageMap t = {'agent_snapshot_id': 'batch-a'};
      final op = usageRequest('manage_notes', 'same', {'action': 'read'});
      t = withUsageEvent(t, {'kind': 'wait', ...op});
      t = withUsageEvent(t, {
        'kind': 'device',
        ...op,
        'output': {'ok': true},
      });
      t = withUsageEvent(
        {...t, 'agent_snapshot_id': 'batch-b'},
        {'kind': 'wait', ...op},
      );
      t = applyDeviceTiming(t, {
        'snapshot': 'batch-a',
        'events': [
          {'ref': 'same', 'name': 'manage_notes', 'at': 1000, 'elapsed': 38},
        ],
      });
      expect(t['_usage_steps'][1]['device_ms'], 38);
      expect(t['_usage_steps'][2]['device_ms'], isNull);
      expect(t['_usage_index']['count'], 1);
    },
  );
  late CloudStore db;
  late Directory dir;
  UsageDashboard dashboard(String id, {bool owner = false}) => UsageDashboard(
    db,
    tenant: id,
    account: acct(id),
    device: 'phone',
    deviceKey: 'test',
    owner: owner,
  );
  setUp(() {
    dir = Directory.systemTemp.createTempSync('usage-diag');
    db = CloudStore(root: dir.path);
    for (final id in [a, b])
      db.put('auth-beta/account/$id', {
        'account_id': id,
        'role': id == a ? 'owner' : 'tester',
      }, null);
  });
  tearDown(() {
    db.close();
    dir.deleteSync(recursive: true);
  });
  void task(String id, int i, {bool legacy = false, UsageMap? extra}) {
    db.put('task/$id/k$i', {
      'tenant_id': id,
      '_request_account': acct(id),
      'task_id': 'k$i',
      'status': 'completed',
      'created_at': 1,
      'result': '私密正文',
      'device_id': 'phone',
      'agent_session_id': 's$i',
      if (!legacy) 'observability': fixture(i, 'completed'),
      ...?extra,
    }, null);
  }

  test(
    '207 tasks and 27 failures, deduplicated anomalies and pre-pagination filters',
    () {
      final list = [
        for (var i = 0; i < 207; i++)
          fixture(
            i,
            i < 27
                ? 'failed'
                : i == 28
                ? 'partially_completed'
                : 'completed',
          ),
      ];
      list[29]['idx'] = {'degraded': true};
      list[30]['idx'] = {'delivery': true};
      list[31]['idx'] = {'recovered': true, 'degraded': true};
      final page = diagnosticSummary(list, {'status': 'failed'}, 1000, {});
      expect(page['tasks'], 207);
      expect(page['matched'], 27);
      expect(page['counts']['anomaly'], 4);
      expect(page['analysis']['failed'], 27);
      expect(page['items'], hasLength(20));
      final next = diagnosticSummary(
        list,
        {'status': 'failed'},
        1000,
        {},
        cursor: page['next'],
      );
      expect(next['items'], hasLength(7));
      expect(
        () => diagnosticSummary(
          list,
          {'status': 'succeeded'},
          1000,
          {},
          cursor: page['next'],
        ),
        throwsFormatException,
      );
      final g = page['analysis']['groups'][0];
      expect(
        diagnosticSummary(list, {'group': g['group']}, 1000, {})['matched'],
        27,
      );
      expect(
        diagnosticSummary(list, {'status': 'anomaly'}, 1000, {})['matched'],
        4,
      );
      expect(
        diagnosticSummary(list, {'status': 'recovered'}, 1000, {})['matched'],
        1,
      );
    },
  );
  test(
    'directory tombstones survive older reports; identity and usage remain separate',
    () async {
      task(a, 1);
      task(a, 2, extra: {'observability': fixture(2, 'completed', source: b)});
      final board = dashboard(a);
      Map batch(String id) => {
        'source': id,
        'active': {'7': '同名'},
        'removed': [],
      };
      expect((await board.query({}, 1000))['options'], isEmpty);
      board.sync(batch(a));
      board.sync(batch(b));
      final x = await board.query({}, 1000);
      expect(x['options'], hasLength(2));
      board.sync({
        'source': a,
        'active': {},
        'removed': [7],
      });
      board.sync(batch(a));
      final y = await board.query({
        'learning': usageDigest([a, 7]),
      }, 1000);
      expect(y['options'], hasLength(1));
      expect(y['tasks'], 2);
      expect(y['reset_learning'], true);
      expect(jsonEncode(y), isNot(contains('旧名称')));
    },
  );
  test(
    'scope checks include detail/export and unobserved historical tasks',
    () async {
      task(a, 1);
      task(b, 1);
      task(b, 2, legacy: true);
      task(b, 3, extra: {'annotation_account': 'wrong'});
      final me = dashboard(a), admin = dashboard(a, owner: true);
      final all = await admin.query({'scope': 'all'}, 2000);
      expect(all['tasks'], 3);
      expect(all['options'], isEmpty);
      expect((await me.query({}, 2000))['tasks'], 1);
      final ref = (all['items'] as List).singleWhere(
        (m) =>
            m['account'].toString().endsWith(
              usageDigest(['usage', b]).substring(0, 8).toUpperCase(),
            ) &&
            m['incomplete'] == true,
      )['key'];
      await expectLater(
        me.query({'scope': 'all'}, 2000),
        throwsA(isA<UsageDenied>()),
      );
      await expectLater(
        me.query({'detail': ref}, 2000),
        throwsA(isA<UsageDenied>()),
      );
      final trace = await admin.query({
        'detail': ref,
        'scope': 'all',
        'export': '1',
      }, 2000);
      expect(trace['missing'], true);
      expect(trace['reply'], isNull);
      expect(jsonEncode(trace), isNot(contains('私密')));
      db.put('auth-beta/account/$b', {
        'account_id': b,
        'role': 'tester',
        'revoked_at': 1,
      }, 1);
      await expectLater(
        admin.query({'detail': ref, 'scope': 'all'}, 2000),
        throwsA(isA<UsageDenied>()),
      );
    },
  );
  test(
    'two receipts, stale version paired to exact model round and failed device request',
    () async {
      const old = '2026-12-21T14:02:11.063', fresh = '2026-12-21T14:08:23.136';
      UsageMap v = {'attempt': 1};
      void event(UsageMap e) {
        v = withUsageEvent(v, e);
      }

      void round(List req) =>
          event({'kind': 'model', 'requests': req, 'replies': []});
      UsageMap request(int i) => usageRequest('manage_notes', 'c$i', {
        'note_id': 128,
        'action': i == 1
            ? 'search'
            : i == 2
            ? 'read'
            : 'layout_media',
        'media_index': i - 3,
        'revision': old,
        'width': 320,
        'body': '私密正文',
      });
      void issue(int i) => event({'kind': 'wait', ...request(i)});
      void finish(int i, Map out) => event({
        'kind': 'device',
        ...usageRequest('manage_notes', 'c$i', null),
        ...usageResult(out),
      });
      for (int i = 1; i <= 2; i++) {
        round([request(i)]);
        issue(i);
        finish(i, {'ok': true});
      }
      round([request(3), request(4)]);
      issue(3);
      issue(4);
      finish(3, {
        'status': 'saved',
        'note': {'revision': fresh},
      });
      expect(v['_usage_index']['errors'], isNull);
      finish(4, {'ok': false, 'error': versionError});
      expect(v['_usage_steps'].last['previous'], fresh);
      expect(v['_usage_steps'].last['round'], 3);
      expect(v['_usage_steps'].last['number'], 4);
      expect(v['_usage_index']['early'], true);
      task(b, 2, extra: v);
      final board = dashboard(a, owner: true);
      final list = await board.query({
        'scope': 'all',
        'status': 'partial',
      }, 2000);
      final item = list['items'].single;
      expect(item['tool_count'], 4);
      expect(item['why'], 'revision');
      expect(item['reason'], contains('第 3 轮'));
      final detail = await board.query({
        'scope': 'all',
        'detail': item['key'],
      }, 2000);
      expect(jsonEncode(detail), isNot(contains('私密正文')));
      expect(detail['steps'].last['output']['error'], versionError);
    },
  );
  test(
    'retry correlates target; errors and secret-bearing fields stay isolated',
    () {
      final arg = {
        'action': 'search',
        'query': 'private keyword',
        'cookie': 'private session',
      };
      UsageMap v = {};
      void call(Map input, Map result) {
        v = withUsageEvent(v, {
          'kind': 'tool',
          ...usageRequest('web_search', 't', input),
          'target': usageTarget('web_search', input),
          ...usageResult(result),
        });
      }

      call(arg, {
        'ok': false,
        'error': {
          'code': 'script_error',
          'message': 'Unexpected extension byte',
        },
      });
      expect(v['_usage_index']['fault'], 'encoding');
      call({'query': 'different'}, {'ok': true});
      expect(v['_usage_index']['recovered'], isNull);
      call(arg, {'ok': true});
      expect(v['_usage_index']['recovered'], true);
      expect(jsonEncode(v), isNot(contains('private')));
      expect(
        visibleText('Bearer abcd1234 password=hide-me'),
        isNot(contains('hide-me')),
      );
      expect(faultOf({'status': 'cancelled'}), isEmpty);
      expect(faultOf({}), isEmpty);
    },
  );
}
