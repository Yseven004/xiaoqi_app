import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:xiaoqi_app/features/capabilities/data/capability_cloud_sync.dart';
import 'package:xiaoqi_app/pages/agent_usage_page.dart';
import 'package:xiaoqi_app/widgets/chat_share_image.dart';

const _stamp = 1797818898000;

class _Cloud extends CapabilityCloudSync {
  _Cloud()
    : super.forTesting(
        MockClient((_) => throw StateError('unexpected network')),
      );
  final active = ValueNotifier<int>(0);
  final history = <Map<String, String>>[];
  @override
  ValueNotifier<int> get emailSessionRevision => active;
  @override
  Future<bool> get hasLocalEmailSession async => true;
  @override
  Future<Map<String, dynamic>> personalUsage(Map<String, String> q) async {
    history.add(q);
    const item = {
      'title': '调整第 2 张图',
      'state': 'partially_completed',
      'outcome': '仅部分完成',
      'key': '123456789abcdefg',
      'account': '我的',
      'flags': ['partial'],
      'at': _stamp,
      'count': 4,
      'tools': {'manage_notes': 4},
      'tool_count': 4,
      'errors': 1,
      'anomaly': true,
      'why': 'revision',
      'reason': '第 3 轮同时生成了两条改图请求。第一张保存后，第二张还用旧版本，设备拒绝了这次修改。',
      'where': '第 4 次调用 · 调整第 2 张图',
      'advice': '先读取最新版本，再处理第 2 张图。',
    };
    const old = '2026-12-21T14:02:11.063', fresh = '2026-12-21T14:08:23.136';
    Map req(int n) => {
      'tool': 'manage_notes',
      'ref': 'C0$n',
      'action': 'layout_media',
      'input': {
        'note_id': 128,
        'media_index': n - 3,
        'width': 320,
        'revision': old,
      },
    };
    final steps = [
      {'kind': 'start', 'attempt': 1, 'materials': 0, 'selections': 1},
      {'kind': 'skill'},
      for (final i in [1, 2]) ...[
        {
          'kind': 'model',
          'round': i,
          'requests': [
            {
              'tool': 'manage_notes',
              'action': i == 1 ? 'search' : 'read',
              'input': i == 1 ? {'query': '光合作用'} : {'note_id': 128},
            },
          ],
          'ms': 140,
          'messages': i,
          'tools': 4,
        },
        {
          'kind': 'device',
          'tool': 'manage_notes',
          'number': i,
          'action': i == 1 ? 'search' : 'read',
          'input': i == 1 ? {'query': '光合作用'} : {'note_id': 128},
          'ms': 84,
          'output': i == 1
              ? {
                  'notes': [
                    {'title': '光合作用', 'id': 128},
                  ],
                }
              : {
                  'note': {
                    'id': 128,
                    'revision': old,
                    'elements': [
                      for (int j = 0; j < 2; j++)
                        {'kind': 'image', 'width': 480},
                    ],
                  },
                },
        },
      ],
      {
        'kind': 'model',
        'round': 3,
        'requests': [req(3), req(4)],
        'ms': 1500,
        'messages': 5,
        'tools': 4,
      },
      {
        'kind': 'device',
        ...req(3),
        'number': 3,
        'round': 3,
        'output': {
          'status': 'saved',
          'note': {'revision': fresh},
        },
        'ms': 346,
      },
      {
        'kind': 'device',
        ...req(4),
        'number': 4,
        'round': 3,
        'fault': 'revision',
        'previous': fresh,
        'prior_call': 3,
        'early': true,
        'ms': 38,
        'output': {'ok': false, 'error': '笔记刚有更新，请重新查看后操作'},
      },
      {'kind': 'resume', 'expected': 2, 'received': 2},
      {
        'kind': 'model',
        'round': 4,
        'finish': 'stop',
        'replies': [
          {'tool': 'manage_notes'},
          {'tool': 'manage_notes', 'fault': 'revision'},
        ],
      },
    ];
    if (q.containsKey('detail')) {
      return {
        'v': 3,
        'detail': item,
        'cross': false,
        'question': '请把《光合作用》这篇笔记里的两张图都调到 320 像素宽。',
        'steps': [
          for (final (i, e) in steps.indexed) {...e, 'at': _stamp + 1000 * i},
        ],
        'as_of': _stamp + 12000,
        'reply': '第 1 张已保存。第 2 张未修改。',
      };
    }
    return {
      'v': 3,
      'tasks': 2,
      'items': q['status'] == 'failed' ? [] : [item],
      'matched': q['status'] == 'failed' ? 0 : 1,
      'accounts': {'u': '用户 017'},
      'options': {'x': '经济学'},
      'states': {'succeeded': 1, 'partially_completed': 1},
      'totals': {'count': 5},
      'missing': 0,
      'counts': {'failed': 0, 'anomaly': 1},
      'analysis': {
        'tasks': 2,
        'from': _stamp - 100000,
        'until': _stamp + 50000,
        'at': _stamp,
        'failed': 0,
        'anomaly': 1,
        'groups': [
          {
            'operation': '修改图片',
            'count': 1,
            'total': 2,
            'failed': 0,
            'partial': 1,
            'recovered': 0,
            'degraded': 0,
            'delivery': 0,
            'baseline': 0,
            'group': 'revision',
            'reason': item['reason'],
            'advice': item['advice'],
          },
        ],
      },
    };
  }
}

void main() {
  Future<_Cloud> setup(
    WidgetTester t, {
    double width = 390,
    double scale = 1,
  }) async {
    final c = _Cloud();
    addTearDown(c.active.dispose);
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = Size(width, 850);
    addTearDown(t.view.reset);
    final font = Platform.environment['PI_TEST_FONT'];
    if (font != null) {
      await t.runAsync(() async {
        final bytes = await File(font).readAsBytes();
        for (final family in ['PiFixture', 'monospace']) {
          await (FontLoader(
            family,
          )..addFont(Future.value(ByteData.sublistView(bytes)))).load();
        }
        for (final entry in {
          'PhosphorRegular': 'Phosphor',
          'PhosphorBold': 'Phosphor-Bold',
        }.entries) {
          await (FontLoader(
                'packages/phosphoricons_flutter/${entry.key}',
              )..addFont(
                rootBundle.load(
                  'packages/phosphoricons_flutter/lib/fonts/${entry.value}.ttf',
                ),
              ))
              .load();
        }
      });
    }
    await t.pumpWidget(
      MaterialApp(
        theme: ThemeData(fontFamily: font == null ? null : 'PiFixture'),
        builder: (ctx, child) => MediaQuery(
          data: MediaQuery.of(
            ctx,
          ).copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: AgentUsagePage(cloud: c),
      ),
    );
    await t.pumpAndSettle();
    return c;
  }

  Future<void> tap(WidgetTester t, Finder f) async {
    await t.ensureVisible(f.first);
    await t.pumpAndSettle();
    await t.tap(f.first);
    await t.pumpAndSettle();
  }

  testWidgets(
    'success scope + inline details, full-height preview, revocation',
    (t) async {
      final c = await setup(t);
      await tap(t, find.text('失败'));
      expect(c.history.last['status'], 'failed');
      await tap(t, find.text('异常'));
      expect(c.history.last['status'], 'anomaly');
      await tap(t, find.text('调整第 2 张图'));
      expect(find.text('完整运行轨迹'), findsOneWidget);
      expect(find.textContaining('笔记刚有更新'), findsWidgets);
      expect(find.textContaining('第 1 张已保存。'), findsOneWidget);
      await tap(t, find.textContaining('第 4 次调用　'));
      expect(find.textContaining('"ok": false'), findsOneWidget);
      await tap(t, find.text('全部展开'));
      expect(find.text('模型发出的请求'), findsNWidgets(4));
      await tap(t, find.text('全部收起'));
      await tap(t, find.byTooltip('导出长截图'));
      expect(find.text('长截图预览'), findsOneWidget);
      expect(find.textContaining('"ok": false'), findsOneWidget);
      final ctx = t.element(find.byType(ChatShareImage));
      expect(ctx.size!.height, greaterThan(2500));
      final target = Platform.environment['PI_USAGE_PREVIEW'];
      if (target != null) {
        await t.runAsync(() async {
          final bytes = await ChatShareImage.capture(ctx);
          expect(ByteData.sublistView(bytes).getUint32(20), greaterThan(4096));
          await File(target).writeAsBytes(bytes);
        });
      }
      c.active.value++;
      await t.pumpAndSettle();
      expect(find.textContaining('光合作用'), findsNothing);
      await t.pageBack();
      await t.pumpAndSettle();
      expect(find.textContaining('账号已切换'), findsOneWidget);
    },
  );
  testWidgets('narrow summary and group navigation preserve query', (t) async {
    final c = await setup(t, width: 340, scale: 1.25);
    await tap(t, find.text('失败与异常总结'));
    await tap(t, find.textContaining('查看相关任务'));
    expect(c.history.last['group'], 'revision');
    await tap(t, find.text('调整第 2 张图'));
    await tap(t, find.text('全部展开'));
    expect(t.takeException(), isNull);
    await t.pageBack();
    await t.pumpAndSettle();
    expect(find.text('相关任务'), findsOneWidget);
  });
}
