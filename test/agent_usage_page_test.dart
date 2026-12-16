import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:xiaoqi_app/features/capabilities/data/capability_cloud_sync.dart';
import 'package:xiaoqi_app/pages/agent_usage_page.dart';

class _Cloud extends CapabilityCloudSync {
  _Cloud()
    : super.forTesting(MockClient((_) => throw StateError('unexpected http')));
  Map<String, String>? last;
  final active = ValueNotifier<int>(0);
  final slow = Completer<Map<String, dynamic>>();
  @override
  ValueNotifier<int> get emailSessionRevision => active;
  @override
  Future<bool> get hasLocalEmailSession async => true;
  @override
  Future<Map<String, dynamic>> personalUsage(
    Map<String, String> filters,
  ) async {
    last = filters;
    return active.value == 0 ? slow.future : fixture('经济学');
  }

  Map<String, dynamic> fixture(String title) => {
    'v': 2,
    'tasks': 1,
    'last_model_id': '机密型号',
    'context': {'model': '机密提供商'},
    'options': {'x': title},
    'states': {'succeeded': 1},
    'totals': {'count': 3, 'input': 15, 'input_samples': 2},
    'missing': 0,
    'items': [
      {
        'title': title,
        'at': 1,
        'count': 3,
        'state': 'succeeded',
        'last_model_id': '机密型号',
      },
    ],
  };
}

void main() {
  testWidgets(
    'account changes discard pending results and model-free details stay private',
    (tester) async {
      final cloud = _Cloud();
      addTearDown(cloud.active.dispose);
      await tester.pumpWidget(MaterialApp(home: AgentUsagePage(cloud: cloud)));
      await tester.pump();
      cloud.active.value = 1;
      await tester.pumpAndSettle();
      cloud.slow.complete(cloud.fixture('旧账号任务'));
      await tester.pumpAndSettle();
      expect(find.text('旧账号任务'), findsNothing);
      expect(find.textContaining('部分上报'), findsOneWidget);
      await tester.tap(find.text('经济学'));
      await tester.pumpAndSettle();
      expect(find.textContaining('机密'), findsNothing);
      expect(find.bySemanticsLabel(RegExp('机密')), findsNothing);
      expect(find.textContaining('调用次数'), findsWidgets);
      cloud.active.value++;
      await tester.pumpAndSettle();
      expect(find.text('经济学'), findsNothing);
      expect(find.textContaining('账号已切换'), findsOneWidget);
    },
  );
  testWidgets(
    'time and learning filters combine, clear and open the local report',
    (tester) async {
      final cloud = _Cloud()..active.value = 1;
      addTearDown(cloud.active.dispose);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 760);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(MaterialApp(home: AgentUsagePage(cloud: cloud)));
      await tester.pumpAndSettle();
      Future<void> tap(String text) async {
        await tester.tap(find.text(text));
        await tester.pumpAndSettle();
      }

      await tap('全部时间');
      await tap('近 7 天');
      expect(cloud.last!.keys, containsAll(['from', 'until']));
      await tap('全部学习任务');
      await tap('未关联学习任务');
      expect(cloud.last!['learning'], 'none');
      expect(cloud.last!.keys, containsAll(['from', 'until']));
      await tap('清除筛选');
      expect(cloud.last, isEmpty);
      await tester.ensureVisible(find.text('打开本机评测报告'));
      await tester.pumpAndSettle();
      await tap('打开本机评测报告');
      expect(find.text('选择文件'), findsOneWidget);
      expect(find.textContaining('机密'), findsNothing);
    },
  );
}
