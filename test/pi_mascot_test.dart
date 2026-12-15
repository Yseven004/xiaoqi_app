import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xiaoqi_app/services/pi_profile_store.dart';
import 'package:xiaoqi_app/widgets/pi_activity.dart';
import 'package:xiaoqi_app/widgets/pi_greeting.dart';
import 'package:xiaoqi_app/widgets/pi_mascot.dart';

class _ObservedBundle extends CachingAssetBundle {
  final requests = <String>[];

  @override
  Future<ByteData> load(String key) {
    requests.add(key);
    return rootBundle.load(key);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'all approved animations decode with the canvas used for alignment',
    () async {
      expect(PiPose.values, hasLength(27));
      for (final pose in PiPose.values) {
        final bytes = await rootBundle.load(pose.asset);
        final codec = await ui.instantiateImageCodec(
          Uint8List.sublistView(bytes),
        );
        expect(codec.frameCount, greaterThan(1), reason: pose.name);
        var elapsed = Duration.zero;
        for (var i = 0; i < codec.frameCount; i++) {
          final frame = await codec.getNextFrame();
          expect(frame.image.width, pose == PiPose.cloud ? 768 : 384);
          expect(frame.image.height, pose == PiPose.cloud ? 432 : 384);
          expect(frame.duration, greaterThan(Duration.zero));
          elapsed += frame.duration;
          frame.image.dispose();
        }
        codec.dispose();
        if (pose == PiPose.cloud) expect(elapsed.inMilliseconds, 7600);
        if (pose == PiPose.found) expect(elapsed.inMilliseconds, 2080);
        if (pose == PiPose.box) expect(elapsed.inMilliseconds, 5600);
      }
    },
  );

  test('local salutations cover every boundary', () {
    for (final (hour, expected) in [
      (0, '夜深了'),
      (4, '夜深了'),
      (5, '早上好'),
      (10, '早上好'),
      (11, '中午好'),
      (13, '中午好'),
      (14, '下午好'),
      (17, '下午好'),
      (18, '晚上好'),
      (22, '晚上好'),
      (23, '夜深了'),
    ]) {
      expect(piSalutation(hour), expected);
    }
  });

  testWidgets('greeting refreshes on time, rename and resume', (tester) async {
    var time = DateTime(2026, 12, 12, 10, 59, 59);
    final profile = ValueNotifier(const PiProfile(nickname: 'LuCky'));
    addTearDown(profile.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: SizedBox(
            width: 280,
            child: PiGreeting(profile: profile, now: () => time),
          ),
        ),
      ),
    );
    expect(find.text('早上好，LuCky'), findsOneWidget);
    final greeting = tester.widget<Text>(find.text('早上好，LuCky'));
    final span = greeting.textSpan! as TextSpan;
    expect(span.style?.fontFamily, 'NotoSerifCJKSC');
    expect(span.children!.single.style?.fontFamily, 'Tinos');
    expect(span.children!.single.style?.fontStyle, FontStyle.italic);
    time = time.add(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('中午好，LuCky'), findsOneWidget);
    profile.value = const PiProfile(nickname: '阿月');
    await tester.pump();
    expect(find.text('中午好，阿月'), findsOneWidget);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    time = time.add(const Duration(hours: 9));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(find.text('晚上好，阿月'), findsOneWidget);
    profile.value = const PiProfile();
    await tester.pump();
    expect(find.text('晚上好，π 用户'), findsOneWidget);
    profile.value = const PiProfile(nickname: '小林LuCky🌙');
    await tester.pump();
    final mixed = tester.widget<Text>(find.text('晚上好，小林LuCky🌙'));
    final runs = (mixed.textSpan! as TextSpan).children!;
    expect(runs.map((run) => run.toPlainText()), ['小林', 'LuCky', '🌙']);
    expect(runs.map((run) => run.style?.fontStyle), [
      null,
      FontStyle.italic,
      null,
    ]);
    final longName = '爱读书' * 8;
    profile.value = PiProfile(nickname: longName);
    await tester.pump();
    final title = find.text('晚上好，$longName');
    expect(tester.getRect(title).width, lessThanOrEqualTo(281));
    expect(tester.getRect(title).height, greaterThan(30));
    await tester.pumpWidget(const SizedBox());
  });

  PiActivity progress(
    String tool, {
    String status = 'thinking',
    String step = 'running',
    int? count,
    bool generating = true,
  }) => PiActivity.fromProgress(
    generating: generating,
    status: status,
    phase: 'thinking',
    events: [
      {'step_id': 's1', 'tool': tool, 'status': step, 'source_count': count},
    ],
  );

  test('work follows live tools and requires actual search results', () {
    for (final (tool, pose) in [
      ('web_search', PiPose.inspect),
      ('execute_python', PiPose.code),
      ('read_task_material', PiPose.read),
      ('generate_image', PiPose.create),
      ('task_plan', PiPose.organize),
      ('write_task_text_file', PiPose.type),
    ]) {
      expect(progress(tool).pose, pose);
      expect(progress(tool, status: 'completed').pose, isNull);
    }
    expect(progress('web_search', step: 'completed', count: 3).foundStep, 's1');
    for (final result in [
      progress('web_search', count: 2),
      progress('web_search', step: 'completed', count: 0),
      progress('web_search', step: 'completed'),
      progress('web_search', step: 'failed', count: 3),
      progress('web_search', step: 'completed', count: 3, generating: false),
      progress('web_fetch', step: 'completed', count: 3),
    ]) {
      expect(result.foundStep, isNull);
    }
    for (final status in [
      'failed',
      'stopped',
      'cancelled',
      'waiting',
      'blocked',
    ]) {
      final result = progress(
        'web_search',
        step: 'completed',
        count: 3,
        status: status,
      );
      expect(result.foundStep, isNull);
      expect(result.pose, isNull);
    }
  });

  testWidgets('single response, no replay, and reduced-motion reset', (
    tester,
  ) async {
    final bundle = _ObservedBundle();
    Future<void> show(PiActivity value, {bool enabled = true}) =>
        tester.pumpWidget(
          MaterialApp(
            home: MediaQuery(
              data: const MediaQueryData(disableAnimations: true),
              child: DefaultAssetBundle(
                bundle: bundle,
                child: TickerMode(
                  enabled: enabled,
                  child: Center(child: PiMascot(activity: value)),
                ),
              ),
            ),
          ),
        );
    final search = progress('web_search');
    final hit = progress('web_search', step: 'completed', count: 1);
    await show(search);
    expect(bundle.requests.last, PiPose.inspect.asset);
    await show(hit);
    expect(bundle.requests.last, PiPose.found.stillAsset);
    await tester.pump(const Duration(seconds: 2));
    await show(hit);
    expect(
      bundle.requests.where((k) => k == PiPose.found.stillAsset),
      hasLength(1),
    );
    expect(bundle.requests.last, PiPose.think.asset);
    await show(const PiActivity(pose: PiPose.think, foundStep: 's2'));
    expect(bundle.requests.last, PiPose.found.stillAsset);
    await show(progress('web_search', status: 'stopped', generating: false));
    expect(bundle.requests.last, PiPose.idle.asset);
    await show(progress('execute_python'));
    await tester.tap(find.byType(PiMascot));
    await tester.pump();
    expect(bundle.requests.last, PiPose.wink.asset);
    await tester.pump(const Duration(seconds: 2));
    expect(bundle.requests.last, PiPose.code.asset);
    await show(const PiActivity());
    expect(bundle.requests.last, PiPose.idle.asset);
    final length = bundle.requests.length;
    await show(search, enabled: false);
    expect(bundle.requests, hasLength(length));
    await tester.pumpWidget(const SizedBox());
    await show(hit);
    expect(bundle.requests.last, isNot(PiPose.found.stillAsset));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('home cloud holds the same footprint and leaves no timers', (
    tester,
  ) async {
    final bundle = _ObservedBundle();
    await tester.pumpWidget(
      MaterialApp(
        home: DefaultAssetBundle(
          bundle: bundle,
          child: const Center(child: PiMascot(homeWidth: 108)),
        ),
      ),
    );
    final pi = find.byType(PiMascot);
    final rect = tester.getRect(pi);
    await tester.longPress(pi);
    await tester.pump();
    expect(bundle.requests.last, PiPose.cloud.asset);
    expect(tester.getRect(pi), rect);
    await tester.tap(pi);
    await tester.pump();
    expect(bundle.requests.last, isNot(PiPose.cloud.asset));
    expect(bundle.requests, isNot(contains(PiPose.found.asset)));
    await tester.pumpWidget(const SizedBox());
  });
}
