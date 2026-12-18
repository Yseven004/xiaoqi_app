import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:xiaoqi_app/services/agent_result_pdf_document.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/cupertino.dart' show CupertinoPicker;
import 'package:xiaoqi_app/features/scheduled_tasks/schedule_panel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:xiaoqi_app/features/ai_study_annotation/data/ai_conversation_history.dart';
import 'package:xiaoqi_app/features/scheduled_tasks/schedule_editor.dart';
import 'package:xiaoqi_app/features/scheduled_tasks/report_actions.dart';
import 'package:xiaoqi_app/features/scheduled_tasks/schedule_art.dart';
import 'package:xiaoqi_app/features/scheduled_tasks/schedule_page.dart';
import 'package:xiaoqi_app/features/scheduled_tasks/scheduled_task.dart';
import 'package:xiaoqi_app/features/scheduled_tasks/scheduled_tasks.dart';
import 'package:xiaoqi_app/models/book_library_item.dart';
import 'package:xiaoqi_app/models/notebook.dart';
import 'package:xiaoqi_app/features/scheduled_tasks/schedule_materials.dart';
import 'package:xiaoqi_app/models/book_library_query.dart';
import 'package:xiaoqi_app/services/book_library_service.dart';
import 'package:xiaoqi_app/widgets/reading_space_sidebar.dart';
import 'package:xiaoqi_app/widgets/learning_controls.dart';
import 'package:xiaoqi_app/widgets/learning_glyph.dart';
import 'package:xiaoqi_app/widgets/pi_pixel_scene.dart';
import 'package:xiaoqi_app/widgets/learning_art.dart';
import 'package:xiaoqi_app/widgets/pi_page.dart';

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

void _expectQuiet(Finder control) {
  final target = find
      .ancestor(
        of: control,
        matching: find.byWidgetPredicate((widget) => widget is InkResponse),
      )
      .evaluate()
      .first;
  final ink = target.widget as InkResponse;
  final theme = Theme.of(target);
  expect(
    ink.splashFactory ?? theme.splashFactory,
    NoSplash.splashFactory,
    reason: '$control',
  );
  expect(
    ink.overlayColor?.resolve({WidgetState.pressed}) ??
        ink.highlightColor ??
        theme.highlightColor,
    Colors.transparent,
    reason: '$control',
  );
}

const daily = ScheduleRule(
  repeat: ScheduleRepeat.daily,
  minute: 540,
  zone: 480,
  day: '2026-12-14',
);
DateTime day(int d, [int hour = 1]) => DateTime.utc(2026, 12, d, hour);
int ms(int d, [int hour = 1]) => day(d, hour).millisecondsSinceEpoch;
ScheduledTask task({
  List<ScheduleMaterial> materials = const [],
  bool image = false,
  String title = '阅读摘要',
  String? id,
}) => ScheduledTask(
  id: id ?? ScheduledTask.newId(),
  instruction: title,
  generateImage: image,
  rule: daily,
  revision: 1,
  updated: ms(14, 0),
  enabled: true,
  reasoning: 'high',
  materials: materials,
);

Finder get _recent => find
    .byWidgetPredicate(
      (w) =>
          w.key is ValueKey<String> &&
          (w.key! as ValueKey<String>).value.startsWith('recent-'),
    )
    .first;
Future<void> _waitFor(WidgetTester tester, Finder target) async {
  await tester.pumpAndSettle();
  for (var i = 0; i < 120 && target.evaluate().isEmpty; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 16));
  }
  await tester.pumpAndSettle();
  expect(target, findsWidgets);
}

class _TextPicker extends FilePickerPlatform {
  int opens = 0;
  PlatformFile? next;

  @override
  Future<PlatformFile?> pickFile({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    int compressionQuality = 0,
    AndroidOptions androidOptions = const AndroidOptions(),
    DarwinOptions darwinOptions = const DarwinOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async {
    opens++;
    return next;
  }
}

final class _TextFile extends PlatformFile {
  _TextFile(this.name, this.content);
  @override
  final String name;
  final String content;
  @override
  Stream<Uint8List> readAsByteStream() => Stream.value(utf8.encode(content));
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  test('确认卡识别用户示例和具体时间，普通提问不劫持', () {
    final draft = ScheduleDraft.parse(
      '每周日晚上八点，帮我整理这周的读书笔记',
      DateTime(2026, 12, 14),
    )!;
    expect(draft.rule.repeat, ScheduleRepeat.weekly);
    expect(draft.rule.weekday, 7);
    expect(draft.rule.minute, 1200);
    expect(draft.text, '帮我整理这周的读书笔记');
    expect(ScheduleDraft.parse('工作日 8:15 提醒我写作', day(14))!.rule.minute, 495);
    expect(ScheduleDraft.parse('每天九点半帮我做总结', day(14))!.rule.minute, 570);
    expect(ScheduleDraft.parse('每天八点跑步健康吗？', day(14)), isNull);
    expect(ScheduleDraft.parse('明天 25:00 生成报告', day(14)), isNull);
  });

  test('时区跨天、每周和仅一次边界', () {
    expect(daily.latest(ms(14)), ms(14));
    expect(daily.latest(ms(14, 0)), ms(13));
    expect(daily.next(ms(14)), ms(15));
    final weekday = ScheduleRule.fromMap({
      ...daily.toMap(),
      'repeat': 'weekdays',
    });
    expect(weekday.latest(ms(14, 0)), ms(11));
    expect(weekday.next(ms(11)), ms(14));
    final once = ScheduleRule.fromMap({...daily.toMap(), 'repeat': 'once'});
    expect(once.latest(ms(15)), ms(14));
    expect(once.latest(ms(13)), 0);
    expect(once.next(ms(14)), 0);
    final monday = ScheduleRule.fromMap({...daily.toMap(), 'repeat': 'weekly'});
    expect(monday.next(ms(14)), ms(21));
    expect(monday.latest(ms(14, 0)), ms(7));
  });

  test('定时草稿固定北京时间，跨天时今天和明天按北京时间判断', () {
    final now = DateTime.utc(2026, 12, 14, 16, 2);
    final tomorrow = ScheduleDraft.parse('明天早上九点，提醒我喝水', now)!.rule;
    expect(tomorrow.zone, 480);
    expect(tomorrow.label, '2026-12-16 09:00');
    expect(tomorrow.next(now.millisecondsSinceEpoch), ms(16));
    expect(ScheduleDraft.parse('每天早上九点，帮我读书', now)!.rule.label, '每天 09:00');
    expect(stampText(now.millisecondsSinceEpoch), '2026-12-15 00:02');
  });

  test('旧任务显示与实际时刻一致，换日不改变任务规则', () {
    ScheduleRule rule(ScheduleRepeat repeat, int minute, int zone) =>
        ScheduleRule(
          repeat: repeat,
          minute: minute,
          zone: zone,
          weekday: 1,
          day: '2026-12-14',
        );
    final recording = rule(ScheduleRepeat.daily, 600, 465);
    expect(recording.label, '每天 10:15');
    expect(recording.beijingMinute, 615);
    expect(recording.toMap()['zone'], 465);
    final monday = rule(ScheduleRepeat.weekly, 0, 540);
    expect(monday.label, '每周日 23:00');
    expect(rule(ScheduleRepeat.once, 0, 540).label, '2026-12-13 23:00');
    expect(rule(ScheduleRepeat.weekdays, 1439, 420).label, '周二至周六 00:59');
    expect(stampText(monday.next(ms(13, 0))), '2026-12-13 23:00');
  });

  testWidgets('编辑旧任务只改说明保持原先触发时刻，关闭生图无用设置', (tester) async {
    final t = task();
    final old = ScheduledTask.decode(
      jsonEncode({
        ...t.toMap(),
        'rule': {...t.rule.toMap(), 'minute': 600, 'zone': 465},
      }),
    );
    final s = (await tester.runAsync(() async {
      final s = ScheduledTasks(
        db: await databaseFactoryFfi.openDatabase(
          inMemoryDatabasePath,
          options: OpenDatabaseOptions(singleInstance: false),
        ),
        automatic: false,
        clock: () => day(14, 0),
        request: (_, _) async => {},
        checkActive: () {},
      );
      await s.initialize();
      await s.save(old);
      return s;
    }))!;
    await tester.pumpWidget(MaterialApp(home: ScheduledTasksPage(store: s)));
    await tester.pumpAndSettle();
    expect(find.text('每天 10:15 · 今天执行'), findsOneWidget);
    expect(tester.widget<ScheduleArt>(find.byType(ScheduleArt)).minute, 615);
    Future<void> tap(Finder item) async {
      await tester.ensureVisible(item);
      await tester.tap(item);
      await tester.pumpAndSettle();
    }

    await tap(find.byTooltip('任务操作'));
    await tap(find.text('编辑'));
    expect(find.text('10:15'), findsOneWidget);
    await tap(find.text('高级设置'));
    expect(find.text('时区'), findsNothing);
    expect(find.textContaining('UTC'), findsNothing);
    await tap(find.text('完成'));
    await tap(find.text('生成内容'));
    await tap(find.text('一张图片'));
    expect(find.text('高级设置'), findsNothing);
    await tap(find.text('生成内容'));
    await tap(find.text('文字报告'));
    await tester.enterText(find.byType(TextField).last, '新说明');
    await tester.pumpAndSettle();
    await tap(find.text('保存'));
    await _waitFor(
      tester,
      find.descendant(
        of: find.byKey(ValueKey(old.id)),
        matching: find.text('新说明'),
      ),
    );
    expect(s.tasks.single.rule.toMap(), old.rule.toMap());
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() async {
      await s.db.close();
      s.dispose();
    });
  });

  group('账号本机任务', () {
    late Directory dir;
    late ScheduledTasks store;
    late DateTime now;
    late ScheduleRequest request;
    late List<String> calls;
    bool active = true;
    Future<ScheduledTasks> open(String account) async {
      final db = await databaseFactoryFfi.openDatabase(
        p.join(dir.path, '$account.db'),
      );
      final s = ScheduledTasks(
        db: db,
        automatic: false,
        clock: () => now,
        checkActive: () {
          if (!active) throw StateError('已退出');
        },
        request: (op, b) {
          calls.add(op);
          return request(op, b);
        },
      );
      await s.initialize();
      return s;
    }

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('pi-schedule-');
      active = true;
      calls = [];
      now = day(14, 0);
      request = (op, b) async => {'content': '本机报告', 'synced': ms(13)};
      store = await open('one');
    });
    tearDown(() async {
      await store.db.close();
      store.dispose();
      await dir.delete(recursive: true);
    });

    test('报告标题、摘要和全文检索按任务隔离，取消并重开后历史可查', () async {
      final a = task(), b = task(title: '另一个任务');
      final content = '## **阅读报告**\n\n- 第一行\n${'字' * 280}末段关键词';
      request = (_, _) async => {'content': content};
      await store.save(a);
      await store.save(b);
      now = day(15);
      await store.tick();
      final r = store.recent.first;
      expect(r.reportTitle, '阅读报告');
      expect(r.excerpt, contains('第一行'));
      expect(r.excerpt, isNot(contains('阅读报告')));
      expect(r.preview.length, 240);
      expect(r.content, isEmpty);
      expect((await store.history(null, '关键词')), hasLength(2));
      expect((await store.history(a.id, '另一个')), isEmpty);
      expect((await store.history(null, '_%')), isEmpty);
      await store.save(
        a.changed(enabled: false, cancelled: true, now: store.now),
      );
      await store.db.close();
      store.dispose();
      store = await open('one');
      expect(store.byId(a.id)!.cancelled, isTrue);
      final report = (await store.history(a.id, '末段关键词')).single;
      expect((await store.read(report)).content, content);
    });

    test('重新生成只更新本期，失败保留正文，后续调度不重复', () async {
      final job = task();
      await store.save(job);
      now = day(15);
      await store.tick();
      expect(store.unseenTasks, contains(job.id));
      final first = await store.read(store.recent.single);
      expect(store.unseenTasks, isEmpty);
      await store.attachConversation(first, 'old');
      request = (_, _) async => throw const SocketException('offline');
      await expectLater(
        store.regenerate(first, job.revision),
        throwsA(isA<SocketException>()),
      );
      expect((await store.read(first)).content, '本机报告');
      request = (_, _) async => {'content': '# 新版\n\n- 要点一\n- 要点二'};
      final result = await store.regenerate(first, job.revision);
      expect(result.conversation, 'old');
      expect(store.linkedReport('old')?.reportTitle, '新版');
      expect(
        (await store.excerptsForConversation('old', '要点')).join(),
        contains('要点二'),
      );
      await expectLater(
        store.deleteResult(first),
        throwsA(isA<ScheduleException>()),
      );
      expect(result.content, contains('新版'));
      expect(reportPdfRows(result).last.cells.single.single.text, '• 要点二');
      await store.tick();
      expect(calls.length, 3);
      expect((await store.history()).length, 1);
      now = day(16);
      await store.tick();
      expect((await store.history()).length, 2);
      expect(calls.length, 4);
    });

    test('删除一期清理附件、来源和本机引用，回滚和重开均保留其他期次与调度', () async {
      final plan = task();
      await store.save(plan);
      now = day(15);
      await store.tick();
      final old = await store.read(store.recent.single);
      await store.attachConversation(old, 'thread');
      final r = await store.read(old);
      store.keepQuestion(r, '还没发送');
      now = day(16);
      await store.tick();
      final args = [r.taskId, r.due];
      await store.db.rawInsert(
        "INSERT INTO report_notebooks VALUES (?,?,1,'原笔记本')",
        args,
      );
      await store.db.rawInsert(
        "INSERT INTO report_files VALUES (?,?,0,0,'text/plain',1,'hash',X'01')",
        args,
      );
      await store.db.execute(
        "CREATE TRIGGER fail_delete BEFORE DELETE ON report_files BEGIN SELECT RAISE(ABORT,'rollback'); END",
      );
      await expectLater(
        store.deleteResult(r),
        throwsA(isA<DatabaseException>()),
      );
      expect(await store.history(), hasLength(2));
      expect(store.linkedReport('thread'), isNotNull);
      await store.db.execute('DROP TRIGGER fail_delete');
      active = false;
      await expectLater(store.deleteResult(r), throwsStateError);
      active = true;
      await store.deleteResult(r);
      expect(await store.db.query('report_files'), isEmpty);
      expect(await store.db.query('report_notebooks'), isEmpty);
      expect(store.linkedReport('thread'), isNull);
      expect(store.questionDraft(r), isEmpty);
      expect(await store.excerptsForConversation('thread', '摘要'), isEmpty);
      expect(store.recent.single.due, ms(16));
      expect(store.unseenTasks, contains(plan.id));
      await store.db.close();
      store.dispose();
      store = await open('one');
      expect((await store.history()).single.due, ms(16));
      final latest = await store.read(store.recent.single);
      await store.deleteResult(latest);
      await store.tick();
      expect(store.recent, isEmpty);
      expect(store.tasks.single.enabled, isTrue);
      expect(calls, hasLength(2));
      now = day(17);
      await store.tick();
      expect(store.recent.single.due, ms(17));
    });

    test('重新生成期间删除本期，不允许迟到结果复活', () async {
      final plan = task();
      await store.save(plan);
      now = day(15);
      await store.tick();
      final r = await store.read(store.recent.single);
      final started = Completer<void>();
      final finish = Completer<Map<String, dynamic>>();
      request = (op, input) {
        started.complete();
        return finish.future;
      };
      final inFlight = store.regenerate(r, plan.revision);
      await started.future;
      await store.deleteResult(r);
      finish.complete({'content': '晚到的内容'});
      await expectLater(inFlight, throwsA(isA<ScheduleException>()));
      expect(await store.history(), isEmpty);
      expect(store.tasks.single.enabled, isTrue);
    });

    test('重新生成期间取消任务，拒绝迟到响应和重复请求', () async {
      final job = task();
      await store.save(job);
      now = day(15);
      await store.tick();
      final first = await store.read(store.recent.single);
      final waiting = Completer<Map<String, dynamic>>();
      final started = Completer<void>();
      request = (_, _) {
        started.complete();
        return waiting.future;
      };
      final pending = store.regenerate(first, job.revision);
      await started.future;
      await expectLater(
        store.regenerate(first, job.revision),
        throwsA(isA<ScheduleException>()),
      );
      await store.save(
        job.changed(enabled: false, cancelled: true, now: store.now),
      );
      waiting.complete({'content': '不得写入'});
      await expectLater(pending, throwsA(isA<ScheduleException>()));
      expect((await store.read(first)).content, '本机报告');
      expect(store.canRegenerate(first), isFalse);
    });

    test('离线多期只补最新，一期一次，阅读状态与侧栏提醒分别持久化', () async {
      final job = task();
      await store.save(job);
      expect(calls, isEmpty);
      request = (op, b) async => throw const SocketException('offline');
      now = day(16);
      await store.tick();
      expect(store.recent, isEmpty);
      request = (op, b) async => {'content': '仅第 ${b['due']} 期'};
      now = day(19);
      await Future.wait([store.tick(), store.tick()]);
      await store.tick();
      expect(calls, ['run', 'run']);
      expect(store.recent.single.due, ms(19));
      expect(store.unread.value, isTrue);
      await store.acknowledge();
      expect(store.unread.value, isFalse);
      expect(store.recent.single.read, isFalse);
      final r = await store.read(store.recent.single);
      expect(r.content, '仅第 ${ms(19)} 期');
      expect(store.recent.single.read, isTrue);
      await store.attachConversation(r, 'linked');
      final other = await open('two');
      expect(other.recent, isEmpty);
      expect(await other.excerptsForConversation('linked', '报告'), isEmpty);
      await other.db.close();
      other.dispose();
      await store.db.close();
      store.dispose();
      store = await open('one');
      await store.tick();
      expect(calls, ['run', 'run']);
      expect((await store.history(job.id)).single.conversation, 'linked');
      expect(
        (await store.excerptsForConversation('linked', '报告')).join(),
        contains('仅第'),
      );
      active = false;
      await expectLater(store.read(r), throwsStateError);
    });

    test('首次同步未完成等待，完成后才执行，撤权优先重试', () async {
      final job = task(
        materials: [const ScheduleMaterial(name: '摘要.md', text: '文稿')],
      );
      await store.save(job);
      now = day(14);
      request = (op, b) async {
        if (op == 'sync') throw const SocketException('offline');
        return {};
      };
      await store.tick();
      expect(calls, ['save', 'sync']);
      expect(store.recent, isEmpty);
      request = (op, b) async => {'synced': ms(13), 'content': '完成'};
      await store.tick();
      expect(calls, ['save', 'sync', 'sync', 'run']);
      expect(store.recent.single.synced, ms(13));
      await store.save(
        job.changed(enabled: false, now: store.now, revokeMaterials: true),
      );
      request = (op, b) async => throw const SocketException('offline');
      await store.tick();
      expect(store.status[job.id], contains('待联网'));
      now = day(16);
      request = (op, b) async => {'ok': true};
      await store.tick();
      expect(calls.last, 'revoke');
      expect((await store.history(job.id)).length, 1);
      expect(store.byId(job.id)!.materials, isEmpty);
    });

    test('明确选择图片才登记，错过多期只生成最新一张，暂停立即排队撤权', () async {
      final job = task(image: true, title: '小猫看海');
      final bodies = <Map>[];
      request = (op, b) async {
        bodies.add(b);
        return {'content': '已生成'};
      };
      await store.save(job);
      await store.tick();
      expect(calls, ['save']);
      expect(bodies.single['generate_image'], true);
      now = day(17);
      await store.tick();
      await store.tick();
      expect(calls, ['save', 'run']);
      expect(bodies.last['due'], ms(17));
      expect(bodies.last['generate_image'], true);
      await store.save(
        store.byId(job.id)!.changed(enabled: false, now: store.now),
      );
      await store.tick();
      expect(calls.last, 'revoke');
      expect(bodies.last.containsKey('instruction'), false);
    });

    test('需授权但未获批准的任务只留本地失败记录，不调用生成', () async {
      final job = task(image: true);
      await store.save(job);
      request = (_, _) async => throw const ScheduleException('请重新授权');
      now = day(14);
      await store.tick();
      await store.tick();
      expect(store.unread.value, isTrue);
      expect(store.recent.single.success, isFalse);
      expect(calls, everyElement('save'));
      expect((await store.read(store.recent.single)).content, '请重新授权');
    });

    test('大文件不放入任务行，分块跨字符边界仍能正确恢复，撤销后删除本机副本', () async {
      final body = '笔记🗓️' * 180000;
      final job = task(
        materials: [ScheduleMaterial(name: '长文.txt', text: body)],
      );
      await store.save(job);
      expect(store.byId(job.id)!.materials.single.text, isNull);
      expect(
        (await store.db.query('plan_files', columns: ['part'])).length,
        greaterThan(2),
      );
      String? sent;
      request = (op, b) async {
        if (op == 'sync') sent = b['materials'].single;
        return {'synced': ms(13)};
      };
      await store.tick();
      expect(sent == body, isTrue);
      await store.save(
        store
            .byId(job.id)!
            .changed(enabled: false, now: store.now, revokeMaterials: true),
      );
      expect(await store.db.query('plan_files'), isEmpty);
    });

    test('修改计划后迟到的响应被丢弃，失败使用同一个蓝点', () async {
      final start = Completer<void>();
      final finish = Completer<Map<String, dynamic>>();
      request = (op, b) {
        start.complete();
        return finish.future;
      };
      final job = task();
      await store.save(job);
      now = day(14);
      final turn = store.tick();
      await start.future;
      final paused = job.changed(enabled: false, now: store.now);
      await store.save(paused);
      finish.complete({'content': '旧报告'});
      await turn;
      expect(store.recent, isEmpty);
      now = day(15);
      await store.tick();
      expect(calls.length, 1);
      await store.save(paused.changed(enabled: true, now: store.now));
      await store.tick();
      expect(calls.length, 1);
      now = day(16);
      request = (op, b) async => throw const ScheduleException('授权已过期');
      await store.tick();
      expect(store.recent.single.success, isFalse);
      expect(store.unread.value, isTrue);
      expect((await store.read(store.recent.single)).content, '授权已过期');
      expect(store.unread.value, isFalse);
    });

    test('首次追问只提供本段聊天的短摘录', () async {
      request = (op, b) async => {'content': '🗓️\n${"片段" * 400}木星'};
      await store.save(task());
      now = day(14);
      await store.tick();
      final r = await store.read(store.recent.single);
      expect(await store.excerptsForConversation('other', '木星'), isEmpty);
      await store.attachConversation(r, 'linked');
      final parts = await store.excerptsForConversation('linked', '木星');
      expect(parts.length, lessThanOrEqualTo(3));
      expect(parts.every((s) => s.length <= 160 && !s.contains('\n')), isTrue);
      expect(parts.join(), contains('木星'));
    });

    test('附件随本期一起分块归档，导出前校验完整性，不混入追问和授权请求', () async {
      final bytes = utf8.encode('仅保存在本机' * 22000);
      final file = {
        'media_type': 'image/png',
        'name': '../../wrong.exe',
        'size': bytes.length,
        'data': base64Encode(bytes),
        'sha256': sha256.convert(bytes).toString(),
      };
      final outgoing = <Map>[];
      request = (op, b) async {
        outgoing.add(b);
        return {
          'content': '本期内容',
          'artifacts': [file],
        };
      };
      await store.save(task());
      now = day(14);
      await store.tick();
      expect(store.recent.single.attachments, isEmpty);
      expect(
        (await store.db.query('report_files', columns: ['part'])).length,
        greaterThan(1),
      );
      await store.db.close();
      store.dispose();
      store = await open('one');
      final r = await store.read(store.recent.single);
      final image = r.attachments.single;
      expect(image.image, isTrue);
      expect(image.name, '任务附件-1.png');
      expect(image.hash, file['sha256']);
      final stale = ScheduleAttachment(
        image.index,
        image.mime,
        image.size,
        hash: 'stale',
      );
      await expectLater(
        store.attachmentBytes(r, stale),
        throwsA(isA<ScheduleException>()),
      );
      expect(
        sha256.convert(await store.attachmentBytes(r, image)).toString(),
        file['sha256'],
      );
      await store.attachConversation(r, 'chat');
      expect(
        (await store.excerptsForConversation('chat', '图片')).join(),
        isNot(contains('仅保存在本机')),
      );
      await store.db.delete('report_files', where: 'part=1');
      await expectLater(
        store.attachmentBytes(r, image),
        throwsA(isA<ScheduleException>()),
      );
      now = day(15);
      file['size'] = 9000000;
      await store.tick();
      final failed = await store.read(store.recent.first);
      expect(failed.success, isFalse);
      expect(failed.content, contains('8 MB'));
      expect(failed.attachments, isEmpty);
      expect(jsonEncode(outgoing), isNot(contains('artifacts')));
      active = false;
      await expectLater(store.attachmentBytes(r, image), throwsStateError);
    });
  });

  testWidgets('像素场景播放动作，开启减少动态效果时恢复并停留在首帧', (tester) async {
    Future<void> show(bool reduced) => tester.pumpWidget(
      MediaQuery(
        data: MediaQueryData(disableAnimations: reduced),
        child: const PiPixelScene(PiScene.setClock),
      ),
    );
    CustomPainter pose() =>
        tester.widget<CustomPaint>(find.byType(CustomPaint)).painter!;
    await show(false);
    final first = pose();
    const delay = Duration(milliseconds: 1500);
    await tester.pump(delay);
    expect(pose().shouldRepaint(first), isTrue);
    await show(true);
    expect(pose().shouldRepaint(first), isFalse);
    await tester.pump(delay);
    expect(pose().shouldRepaint(first), isFalse);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('首次读取静态占位、失败重试以及减少动画的空状态', (tester) async {
    final first = Completer<ScheduledTasks?>();
    final retry = Completer<ScheduledTasks?>();
    var calls = 0;
    final store = (await tester.runAsync(() async {
      final s = ScheduledTasks(
        db: await databaseFactoryFfi.openDatabase(
          inMemoryDatabasePath,
          options: OpenDatabaseOptions(singleInstance: false),
        ),
        checkActive: () {},
        automatic: false,
        request: (_, _) async => {},
      );
      await s.initialize();
      return s;
    }))!;
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: ScheduleEntry(
            load: () => calls++ == 0 ? first.future : retry.future,
            onFollow: (_, _) async {},
          ),
        ),
      ),
    );
    expect(find.byType(PiListSkeleton), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    first.completeError(StateError('读取失败'));
    await tester.pumpAndSettle();
    expect(find.text('暂时无法读取定时任务'), findsOneWidget);
    expect(
      tester.widget<PiPixelScene>(find.byType(PiPixelScene)).scene,
      PiScene.reconnect,
    );
    await tester.tap(find.text('重新读取'));
    await tester.pump();
    expect(find.byType(PiListSkeleton), findsOneWidget);
    retry.complete(store);
    await tester.pumpAndSettle();
    expect(calls, 2);
    expect(find.text('新建定时任务'), findsOneWidget);
    expect(
      tester.widget<ArtTile>(find.byType(ArtTile)).asset,
      'scheduled_empty',
    );
    expect(find.text('比如，每周日自动整理读书笔记'), findsOneWidget);
    expect(find.byType(PiPixelScene), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() async {
      await store.db.close();
      store.dispose();
    });
  });

  testWidgets('从全部结果返回后不再弹出迟到的详情，删除失败记录保留任务', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    var now = day(14, 0);
    final store = (await tester.runAsync(() async {
      final s = ScheduledTasks(
        db: await databaseFactoryFfi.openDatabase(
          inMemoryDatabasePath,
          options: OpenDatabaseOptions(singleInstance: false),
        ),
        automatic: false,
        clock: () => now,
        request: (_, _) async => throw const ScheduleException('生成失败'),
        checkActive: () {},
      );
      await s.initialize();
      await s.save(task());
      now = day(15);
      await s.tick();
      return s;
    }))!;
    addTearDown(store.dispose);
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: const TextScaler.linear(1.35)),
          child: child!,
        ),
        home: ScheduledTasksPage(store: store),
      ),
    );
    await tester.tap(find.text('查看全部'));
    await _waitFor(tester, find.text('今天'));
    expect(store.recent.single.read, isFalse);
    await tester.tap(find.byType(PiListRow).first);
    await tester.pageBack();
    for (var i = 0; i < 100 && !store.recent.single.read; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    await tester.pumpAndSettle();
    expect(store.recent.single.read, isTrue);
    expect(find.text('执行记录'), findsNothing);
    await tester.tap(_recent);
    await _waitFor(tester, find.text('执行记录'));
    expect(find.byType(TextField), findsNothing);
    expect(find.text('复制失败原因'), findsOneWidget);
    expect(
      tester.widget<PiPixelScene>(find.byType(PiPixelScene)).scene,
      PiScene.paperJam,
    );
    await tester.tap(find.byTooltip('删除本次记录'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除'));
    await _waitFor(tester, find.text('我的任务'));
    expect(store.recent, isEmpty);
    expect(store.tasks.single.enabled, isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('侧栏定时任务入口无按压灰底，同组旧入口不受影响', (tester) async {
    var opens = 0;
    final unread = ValueNotifier(true);
    addTearDown(unread.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(splashFactory: InkSplash.splashFactory),
        home: ReadingSpaceSidebar(
          onNewConversation: () {},
          onOpenBook: (_) {},
          onOpenConversation: (_) {},
          onOpenLibrary: () {},
          onOpenExtensionMarket: () {},
          onOpenSchedules: () => opens++,
          unreadSchedules: unread,
          bookLibraryService: _Library(),
          historyService: _History(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    _expectQuiet(find.text('定时任务'));
    expect(
      Theme.of(tester.element(find.text('市场'))).splashFactory,
      InkSplash.splashFactory,
    );
    expect(find.bySemanticsLabel(RegExp('有新结果')), findsOneWidget);
    await tester.tap(find.text('定时任务'));
    await tester.pumpAndSettle();
    expect(opens, 1);
  });

  testWidgets('详情页、取消确认及本机报告的独立路由保留无按压效果', (tester) async {
    final store = await tester.runAsync(() async {
      var now = day(14, 0);
      final s = ScheduledTasks(
        db: await databaseFactoryFfi.openDatabase(inMemoryDatabasePath),
        automatic: false,
        clock: () => now,
        request: (_, _) async => {'content': '生成了摘录'},
        checkActive: () {},
      );
      await s.initialize();
      await s.save(task());
      now = day(15);
      await s.tick();
      return s;
    });
    await tester.pumpWidget(
      MaterialApp(home: ScheduledTasksPage(store: store!)),
    );
    await tester.pumpAndSettle();
    _expectQuiet(find.text('阅读摘要').first);
    await tester.tap(find.text('阅读摘要').first);
    await tester.pumpAndSettle();
    _expectQuiet(find.text('编辑'));
    await tester.tap(find.byTooltip('任务操作'));
    await tester.pumpAndSettle();
    _expectQuiet(find.text('取消定时任务'));
    await tester.tap(find.text('取消定时任务'));
    await tester.pumpAndSettle();
    _expectQuiet(find.text('取消任务'));
    await tester.tap(find.text('返回'));
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(_recent);
    final actions = find.byTooltip('报告操作');
    await _waitFor(tester, actions);
    _expectQuiet(
      find.byWidgetPredicate((w) => w is LearningGlyph && w.mark == Mark.more),
    );
    await tester.tap(actions);
    await tester.pumpAndSettle();
    expect(find.text('复制'), findsNothing);
    for (final (label, mark) in [
      ('分享', Mark.share),
      ('保存到笔记', Mark.note),
      ('导出 PDF', Mark.file),
      ('导出 Markdown', Mark.code),
      ('重新生成', Mark.regenerate),
      ('删除本期报告', Mark.trash),
    ]) {
      final item = find.widgetWithText(PopupMenuItem<String>, label);
      final glyph = find.descendant(
        of: item,
        matching: find.byType(LearningGlyph),
      );
      expect(tester.widget<LearningGlyph>(glyph).mark, mark);
      _expectQuiet(glyph);
    }
    await tester.tapAt(const Offset(2, 2));
    await tester.pumpAndSettle();
    expect(find.text('继续与 π 对话'), findsNothing);
    expect(find.text('收起追问'), findsNothing);
    expect(find.textContaining('发送时，π'), findsNothing);
    expect(
      tester.widget<TextField>(find.byType(TextField)).focusNode!.hasFocus,
      isFalse,
    );
    await tester.pumpAndSettle();
    expect(find.text('追问这期结果'), findsOneWidget);
    expect(store.recent.single.conversation, isNull);
    expect(store.tasks.single.cancelled, isFalse);
    await tester.tap(actions);
    await tester.pumpAndSettle();
    await tester.tap(find.text('导出 Markdown'));
    await tester.pumpAndSettle();
    expect(find.text('生成了摘录'), findsOneWidget);
    expect(find.text('确认保存'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('追问这期结果'), findsOneWidget);
    expect(find.textContaining('已保存'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() async {
      await store.db.close();
      store.dispose();
    });
  });

  for (final (device, size) in [
    ('tablet', const Size(768, 1024)),
    ('phone', const Size(390, 844)),
  ]) {
    testWidgets('$device 定时任务首页、编辑弹窗和空状态', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      var now = day(14, 0);
      final s = await tester.runAsync(() async {
        final store = ScheduledTasks(
          db: await databaseFactoryFfi.openDatabase(
            inMemoryDatabasePath,
            options: OpenDatabaseOptions(singleInstance: false),
          ),
          automatic: false,
          clock: () => now,
          request: (_, input) async => {
            'content': switch (input['instruction']) {
              '每日阅读简报' =>
                '## 今日阅读简报 · AI 与写作的三点启发\n\n梳理了今天读过的 3 篇文章，提炼出三个值得回顾的观点。',
              '整理学习笔记' => '## 整理学习笔记 · 如何有效复习\n\n把学过的概念写成问题，隔天试着回答。',
              _ =>
                '## 本周值得回顾的三个观点\n\n1. 读完一章，先合上书，试着用自己的话复述。\n2. 给每个新概念配一个熟悉的例子。\n3. 一周后再看笔记，标出仍然讲不清的地方。',
            },
          },
          checkActive: () {},
        );
        await store.initialize();
        return store;
      });
      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute<ScheduleFollowUp>(
                  builder: (_) => ScheduledTasksPage(store: s!),
                ),
              ),
              child: const Text('进入'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('进入'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<ArtTile>(find.byType(ArtTile)).asset,
        'scheduled_empty',
      );
      expect(find.text('比如，每周日自动整理读书笔记'), findsOneWidget);
      expect(find.byType(PiPixelScene), findsNothing);
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        for (final (name, minute) in [
          ('每日阅读简报', 540),
          ('整理学习笔记', 1110),
          ('本周读书回顾', 1200),
        ]) {
          final t = task(title: name);
          await s!.save(
            ScheduledTask.decode(
              jsonEncode({
                ...t.toMap(),
                'rule': {...t.rule.toMap(), 'minute': minute},
              }),
            ),
          );
        }
        final paused = task(title: '读书会提醒');
        await s!.save(
          ScheduledTask.decode(
            jsonEncode({...paused.toMap(), 'enabled': false}),
          ),
        );
        now = day(15, 13);
        await s.tick();
      });
      await tester.pumpAndSettle();
      final phone = device == 'phone';
      final header = tester.widget<AppBar>(find.byType(AppBar));
      expect(header.toolbarHeight, phone ? 54 : 64);
      expect((header.title! as Text).style!.fontSize, phone ? 18 : 21);
      expect(
        find.byType(LearningSearch),
        phone ? findsOneWidget : findsNothing,
      );
      expect(
        find.byType(LearningAction),
        phone ? findsOneWidget : findsNothing,
      );
      if (phone) {
        expect(tester.getTopLeft(find.text('定时任务')).dx, 48);
        final button = find.byType(LearningAction);
        expect(tester.getSize(button).height, greaterThanOrEqualTo(48));
        expect(
          tester
              .getSize(
                find.descendant(of: button, matching: find.byType(Container)),
              )
              .height,
          26,
        );
        expect(tester.widget<Text>(find.text('新建')).style!.fontSize, 12);
      }
      await tester.tap(find.byTooltip('筛选和排序'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      final cardScale = find
          .ancestor(
            of: find.text('排序方式'),
            matching: find.byType(ScaleTransition),
          )
          .first;
      final scale = tester.widget<ScaleTransition>(cardScale).scale.value;
      expect(scale, greaterThan(.92));
      expect(scale, lessThan(1));
      final menuMaterial = find
          .ancestor(of: find.text('排序方式'), matching: find.byType(Material))
          .first;
      final atStart = tester.getSize(menuMaterial);
      await tester.pumpAndSettle();
      expect(tester.getSize(menuMaterial), atStart);
      expect(atStart.width, closeTo(size.width == 768 ? 249.6 : 184, .1));
      expect(
        tester.getTopRight(menuMaterial).dx,
        closeTo(tester.getTopRight(find.byTooltip('筛选和排序')).dx, .1),
      );
      expect(
        tester
            .getSize(find.widgetWithText(PopupMenuItem<Object>, '已开启'))
            .height,
        greaterThanOrEqualTo(48),
      );
      await tester.tapAt(const Offset(2, 2));
      await tester.pumpAndSettle();
      await tester.tap(find.text('每日阅读简报').first);
      await _waitFor(
        tester,
        find.byWidgetPredicate((w) => w is ScheduleArt && w.kind == 1),
      );
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('查看全部'));
      await tester.tap(find.text('查看全部'));
      await _waitFor(tester, find.text('今天'));
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.text('新建'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byType(TextField).last,
        '每天整理昨天的阅读笔记，列出三个值得回顾的观点。',
      );
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      await tester.tap(find.text('重复'));
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(2, 2));
      await tester.pumpAndSettle();
      await tester.tap(find.text('时间'));
      await tester.pumpAndSettle();
      expect(find.byType(ScheduleTimeWheel), findsOneWidget);
      await tester.tap(find.text('时间'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('生成内容'));
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(2, 2));
      await tester.pumpAndSettle();
      final layer = find.byType(BackdropFilter);
      final glass = tester.element(layer);
      final mainHeight = tester.getSize(layer).height;
      await tester.tap(find.text('高级设置'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 75));
      expect(tester.element(layer), same(glass));
      final middleHeight = tester.getSize(layer).height;
      await tester.pumpAndSettle();
      expect(tester.element(layer), same(glass));
      expect(middleHeight, lessThan(mainHeight));
      expect(middleHeight, greaterThan(tester.getSize(layer).height));
      expect(find.text('时区'), findsNothing);
      await tester.tap(find.text('思考强度'));
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(2, 2));
      await tester.pumpAndSettle();
      await tester.tap(find.text('完成'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('任务操作').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('取消定时任务'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<Dialog>(find.byType(Dialog)).backgroundColor,
        Colors.white,
      );
      await tester.tap(find.text('返回'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(_recent);
      await tester.tap(_recent);
      await _waitFor(tester, find.byTooltip('报告操作'));
      await tester.tap(find.byTooltip('报告操作'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('重新生成'));
      await tester.pumpAndSettle();
      _expectQuiet(find.text('取消'));
      expect(find.text('重新生成这期报告？'), findsOneWidget);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(find.text('继续与 π 对话'), findsNothing);
      expect(find.text('收起追问'), findsNothing);
      expect(find.textContaining('发送时，π'), findsNothing);
      expect(
        tester.widget<TextField>(find.byType(TextField)).focusNode!.hasFocus,
        isFalse,
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '能给第二个观点举个例子吗？');
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox());
      final books = [
        for (final name in ['阅读笔记', '读书摘录', '学习笔记', '读书会'])
          Notebook(
            id: name.hashCode,
            name: name,
            coverIndex: ['阅读笔记', '读书摘录', '学习笔记', '读书会'].indexOf(name),
            createdAt: '',
            updatedAt: '',
          ),
      ];
      List<ScheduleMaterial>? committed;
      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          home: Scaffold(
            backgroundColor: const Color(0xff888888),
            body: ScheduleSurface(
              child: ScheduleMaterials(
                selected: const [],
                loadNotebooks: () async => books,
                checkActive: () {},
                back: () {},
                close: () {},
                commit: (m) => committed = m,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('阅读笔记'));
      await tester.pumpAndSettle();
      final bounds = tester.getRect(find.byType(BackdropFilter));
      final platform = FilePickerPlatform.instance;
      final picker = _TextPicker();
      FilePickerPlatform.instance = picker;
      addTearDown(() => FilePickerPlatform.instance = platform);
      await tester.tap(find.text('文本文件'));
      await tester.pumpAndSettle();
      expect(tester.getRect(find.byType(BackdropFilter)), bounds);
      expect(find.byType(TextField), findsNothing);
      final target = find.widgetWithText(OutlinedButton, '选择文件');
      expect(tester.getSize(target).height, greaterThan(220));
      await tester.tapAt(tester.getTopLeft(target) + const Offset(26, 26));
      await tester.pumpAndSettle();
      expect(picker.opens, 1);
      expect(find.text('选择文件'), findsOneWidget);
      expect(committed, isNull);
      picker.next = _TextFile('本周读书摘录.md', '本周摘录');
      await tester.tap(find.text('选择文件'));
      await tester.pumpAndSettle();
      expect(find.text('搜索文本文件'), findsOneWidget);
      expect(find.text('本周读书摘录.md'), findsOneWidget);
      expect(tester.getRect(find.byType(BackdropFilter)), bounds);
      await tester.enterText(find.byType(TextField), '未命中');
      await tester.pumpAndSettle();
      expect(find.text('没有找到相关资料'), findsOneWidget);
      expect(find.text('选择文件'), findsNothing);
      picker.next = _TextFile('阅读计划.txt', '阅读计划');
      await tester.tap(find.byTooltip('继续添加文件'));
      await tester.pumpAndSettle();
      expect(find.text('阅读计划.txt'), findsOneWidget);
      expect(find.text('本周读书摘录.md'), findsOneWidget);
      expect(tester.getRect(find.byType(BackdropFilter)), bounds);
      expect(
        tester.widget<TextField>(find.byType(TextField)).focusNode!.hasFocus,
        isFalse,
      );
      await tester.tap(find.text('阅读计划.txt'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('本周读书摘录.md'));
      await tester.pumpAndSettle();
      expect(find.text('选择文件'), findsOneWidget);
      expect(find.byType(TextField), findsNothing);
      await tester.tap(find.text('笔记本'));
      await tester.pumpAndSettle();
      expect(tester.getRect(find.byType(BackdropFilter)), bounds);
      expect(committed, isNull);
      await tester.enterText(find.byType(TextField), '会');
      await tester.pumpAndSettle();
      expect(find.text('阅读笔记'), findsNothing);
      await tester.tap(find.text('读书会'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('允许同步'));
      expect(committed!.map((m) => m.name), ['阅读笔记', '读书会']);
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(() async {
        await s!.db.close();
        s.dispose();
      });
    });
  }
  testWidgets('窄屏文件选择支持空文件重试、快速切换和确认前保留草稿', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final platform = FilePickerPlatform.instance;
    final picker = _TextPicker();
    FilePickerPlatform.instance = picker;
    addTearDown(() => FilePickerPlatform.instance = platform);
    List<ScheduleMaterial>? committed;
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: MediaQueryData.fromView(
            tester.view,
          ).copyWith(textScaler: TextScaler.linear(1.3)),
          child: Scaffold(
            body: ScheduleSurface(
              child: ScheduleMaterials(
                selected: const [],
                loadNotebooks: () async => [],
                checkActive: () {},
                back: () {},
                close: () {},
                commit: (items) => committed = items,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    for (final tab in ['文本文件', '笔记本', '文本文件']) {
      await tester.tap(find.text(tab));
      await tester.pump(const Duration(milliseconds: 32));
    }
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsNothing);
    expect(find.text('完成'), findsOneWidget);
    picker.next = _TextFile('空白.txt', ' ');
    await tester.tap(find.text('选择文件'));
    await tester.pumpAndSettle();
    expect(find.text('文件中没有可读取的文字'), findsOneWidget);
    picker.next = _TextFile('笔记.md', '阅读记录');
    await tester.tap(find.text('选择文件'));
    await tester.pumpAndSettle();
    expect(find.text('文件中没有可读取的文字'), findsNothing);
    await tester.tap(find.byTooltip('继续添加文件'));
    await tester.pumpAndSettle();
    expect(find.text('这份资料已添加'), findsOneWidget);
    expect(find.text('笔记.md'), findsOneWidget);
    expect(committed, isNull);
    await tester.tap(find.text('允许同步'));
    expect(committed!.single.text, '阅读记录');
  });
  for (final hasReports in [false, true]) {
    testWidgets('取消最后一个任务只在无历史时显示台历，保留报告 $hasReports', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      var now = day(14, 0);
      final s = (await tester.runAsync(() async {
        final s = ScheduledTasks(
          db: await databaseFactoryFfi.openDatabase(
            inMemoryDatabasePath,
            options: OpenDatabaseOptions(singleInstance: false),
          ),
          automatic: false,
          clock: () => now,
          request: (_, _) async => {'content': '## 独立的报告标题\n\n昨天的文字'},
          checkActive: () {},
        );
        await s.initialize();
        await s.save(task());
        if (hasReports) {
          now = day(15);
          await s.tick();
        }
        return s;
      }))!;
      Future<void> open() async {
        await tester.pumpWidget(
          MaterialApp(home: ScheduledTasksPage(store: s)),
        );
        await tester.pumpAndSettle();
      }

      await open();
      if (hasReports) {
        await tester.tap(find.text('阅读摘要').first);
        await _waitFor(tester, find.text('历史结果'));
        expect(find.byType(Switch), findsOneWidget);
      }
      await tester.tap(find.byTooltip('任务操作'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('取消定时任务'));
      await tester.pumpAndSettle();
      expect(find.textContaining('报告仍保存'), findsNothing);
      await tester.tap(find.text('取消任务'));
      await _waitFor(tester, find.text(hasReports ? '最近结果' : '创建第一个定时任务'));
      expect(s.tasks.single.cancelled, isTrue);
      await tester.pumpWidget(const SizedBox());
      await open();
      expect(
        find.byType(LearningCreationEmpty),
        hasReports ? findsNothing : findsOneWidget,
      );
      expect(find.text('新建'), hasReports ? findsOneWidget : findsNothing);
      expect(find.byType(PiPageSearch), findsNothing);
      expect(find.byTooltip('筛选和排序'), findsNothing);
      expect(find.text('我的任务'), findsNothing);
      expect(find.textContaining('已取消'), findsNothing);
      expect(find.textContaining('报告只保存'), findsNothing);
      expect(find.text('阅读摘要'), findsNothing);
      expect(find.text('最近结果'), hasReports ? findsOneWidget : findsNothing);
      if (hasReports) {
        await tester.tap(find.text('独立的报告标题'));
        await _waitFor(tester, find.text('报告详情'));
        expect(find.textContaining('昨天的文字', findRichText: true), findsWidgets);
        await tester.tap(find.byTooltip('报告操作'));
        await tester.pumpAndSettle();
        expect(find.text('导出 PDF'), findsOneWidget);
        expect(find.text('重新生成'), findsNothing);
      }
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(() async {
        await s.db.close();
        s.dispose();
      });
    });
  }

  testWidgets('创建任务时选工具可重试，确认范围后才保存对外授权', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    var tries = 0;
    final s = (await tester.runAsync(() async {
      final s = ScheduledTasks(
        db: await databaseFactoryFfi.openDatabase(
          inMemoryDatabasePath,
          options: OpenDatabaseOptions(singleInstance: false),
        ),
        automatic: false,
        request: (op, _) async {
          expect(op, 'options');
          if (++tries == 1) throw const ScheduleException('暂时无法读取可用的操作');
          return {
            'actions': [
              {
                'name': '发消息',
                'label': '飞书 · 发送消息',
                'connection': 'test',
                'tool': 'send',
                'binding': 'v1',
                'schema': {
                  'properties': {
                    'to': {'title': '收件人', 'type': 'string'},
                    'text': {'title': '消息', 'type': 'string'},
                  },
                  'required': ['to', 'text'],
                },
                'generated': ['text'],
              },
            ],
          };
        },
        checkActive: () {},
      );
      await s.initialize();
      return s;
    }))!;
    await tester.pumpWidget(MaterialApp(home: ScheduledTasksPage(store: s)));
    Future<void> tap(String label) async {
      await tester.ensureVisible(find.text(label));
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }

    await tap('新建定时任务');
    await tester.enterText(find.byType(TextField).last, '发送今日读书简报');
    await tester.pump();
    await tap('高级设置');
    await tap('对外操作');
    expect(find.text('暂时无法读取可用的操作'), findsOneWidget);
    await tap('重试');
    await tap('飞书 · 发送消息');
    await tap('确认范围');
    expect(find.text('请填写收件人'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, '收件人'), '读书会');
    await tap('使用本期报告');
    await tap('确认范围');
    await tap('完成');
    await tap('确认授权');
    expect(find.text('允许 π 自动发送报告？'), findsOneWidget);
    expect(find.text('读书会'), findsOneWidget);
    expect(find.text('本期报告'), findsOneWidget);
    expect(s.tasks, isEmpty);
    await tap('取消');
    expect(s.tasks, isEmpty);
    await tap('确认授权');
    await tap('允许自动发送');
    await _waitFor(tester, find.text('我的任务'));
    expect(s.tasks.single.action!.arguments, {'to': '读书会', 'text': '{{报告}}'});
    expect(tries, 2);
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() async {
      await s.db.close();
      s.dispose();
    });
  });

  testWidgets('报告正文和中文表格可生成 PDF', (tester) async {
    const result = ScheduledResult(
      taskId: 't',
      title: '每日阅读',
      due: 1234567890,
      content: '## 总结\n\n|书名|作者|\n|---|---|\n|呐喊|鲁迅|',
      success: true,
      read: true,
    );
    final rows = reportPdfRows(result);
    expect(rows.last.cells.last.single.text, '鲁迅');
    final font = await rootBundle.load('assets/fonts/LXGWWenKai-Regular.ttf');
    final bytes = await tester.runAsync(
      () =>
          buildAgentResultCardPdf(title: result.title, rows: rows, font: font),
    );
    expect(ascii.decode(bytes!.take(5).toList()), '%PDF-');
  });

  testWidgets('筛选区分无匹配和无任务，开关切换可保存，窄屏键盘退焦后仍能操作', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetViewInsets);
    final s = (await tester.runAsync(() async {
      final s = ScheduledTasks(
        db: await databaseFactoryFfi.openDatabase(
          inMemoryDatabasePath,
          options: OpenDatabaseOptions(singleInstance: false),
        ),
        automatic: false,
        request: (_, _) async => {},
        checkActive: () {},
      );
      await s.initialize();
      await s.save(task(title: '每天整理阅读笔记，列出三个最值得回顾的观点。'));
      return s;
    }))!;
    await tester.pumpWidget(
      MaterialApp(
        builder: (ctx, child) => MediaQuery(
          data: MediaQuery.of(
            ctx,
          ).copyWith(textScaler: const TextScaler.linear(1.2)),
          child: child!,
        ),
        home: ScheduledTasksPage(store: s),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '别的任务');
    await tester.pumpAndSettle();
    expect(find.text('没有符合条件的任务'), findsOneWidget);
    expect(find.text('创建第一个定时任务'), findsNothing);
    expect(find.text('我的任务'), findsNothing);
    expect(find.byType(PiPixelScene), findsNothing);
    expect(find.text('清除搜索'), findsOneWidget);
    await tester.tap(find.byTooltip('清除搜索'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(s.tasks.single.title));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(Switch));
    await _waitFor(tester, find.text('已暂停'));
    expect(s.tasks.single.enabled, isFalse);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(tester.widget<ScheduleArt>(find.byType(ScheduleArt)).paused, isTrue);
    await tester.tap(find.text('新建'));
    await tester.pumpAndSettle();
    final input = find.byType(TextField).last;
    await tester.tap(input);
    await tester.pump();
    tester.view.viewInsets = const FakeViewPadding(bottom: 284);
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(input).focusNode!.hasFocus, isTrue);
    tester.view.resetViewInsets();
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(input).focusNode!.hasFocus, isFalse);
    await tester.enterText(input, '另一条任务');
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('高级设置'));
    await tester.tap(find.text('高级设置'));
    await tester.pumpAndSettle();
    expect(find.text('思考强度'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('另一条任务'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(s.tasks, hasLength(1));
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() async {
      await s.db.close();
      s.dispose();
    });
  });

  testWidgets('首页与历史页共用筛选图标尺寸，手机收紧任务间距和详情开关并保留触控范围', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final store = (await tester.runAsync(() async {
      final s = ScheduledTasks(
        db: await databaseFactoryFfi.openDatabase(
          inMemoryDatabasePath,
          options: OpenDatabaseOptions(singleInstance: false),
        ),
        clock: () => day(14, 8),
        automatic: false,
        request: (_, _) async => {},
        checkActive: () {},
      );
      await s.initialize();
      await s.save(task());
      return s;
    }))!;
    addTearDown(() async {
      await store.db.close();
      store.dispose();
    });
    await tester.pumpWidget(
      MaterialApp(home: ScheduledTasksPage(store: store)),
    );
    await _waitFor(tester, find.text('我的任务'));
    final icon = find.byWidgetPredicate(
      (w) => w is LearningGlyph && w.mark == Mark.sortDescending,
    );
    for (final width in [800.0, 360.0]) {
      tester.view.physicalSize = Size(width, 1100);
      await tester.pumpAndSettle();
      final phone = width < 600;
      expect(tester.widget<LearningGlyph>(icon).size, phone ? 20 : 26);
      final filter = tester.getRect(find.byTooltip('筛选和排序'));
      expect(filter.size, const Size.square(48));
      final heading = tester.getCenter(find.text('我的任务'));
      expect(heading.dy - filter.bottom, closeTo(phone ? 28 : 40, 1));
    }
    await tester.tap(find.text('阅读摘要').first);
    await _waitFor(tester, find.text('历史结果'));
    final control = find.byType(Switch);
    for (final width in [360.0, 800.0]) {
      tester.view.physicalSize = Size(width, 1100);
      await tester.pumpAndSettle();
      final box = tester.renderObject<RenderBox>(control);
      final screenWidth =
          (box.localToGlobal(Offset(box.size.width, 0)) -
                  box.localToGlobal(Offset.zero))
              .dx;
      expect(
        screenWidth / box.size.width,
        closeTo(width < 600 ? .77 : 1, .001),
      );
      expect(box.size.height, greaterThanOrEqualTo(48));
    }
    await tester.tap(find.byTooltip('搜索历史结果'));
    await tester.pumpAndSettle();
    await _waitFor(tester, find.text('还没有执行结果'));
    for (final width in [800.0, 360.0]) {
      tester.view.physicalSize = Size(width, 1100);
      await tester.pumpAndSettle();
      expect(tester.widget<LearningGlyph>(icon).size, width < 600 ? 20 : 26);
    }
    await tester.tap(find.byTooltip('筛选结果'));
    await tester.pumpAndSettle();
    expect(find.byWidgetPredicate((w) => w is PopupMenuItem), findsWidgets);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('手机窄屏空状态可打开创建弹窗和取消，不创建记录', (tester) async {
    tester.view.physicalSize = const Size(360, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final store = await tester.runAsync(() async {
      final db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
      final s = ScheduledTasks(
        db: db,
        automatic: false,
        request: (_, _) async => {},
        checkActive: () {},
      );
      await s.initialize();
      return s;
    });
    await tester.pumpWidget(
      MaterialApp(home: ScheduledTasksPage(store: store!)),
    );
    await tester.pumpAndSettle();
    expect(find.byType(LearningCreationEmpty), findsOneWidget);
    expect(tester.getSize(find.byType(ArtTile)).width, 263);
    expect(find.text('创建第一个定时任务'), findsOneWidget);
    expect(find.byTooltip('筛选和排序'), findsNothing);
    _expectQuiet(find.text('新建定时任务'));
    await tester.tap(find.text('新建定时任务'));
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: find.byType(Dialog), matching: find.text('新建定时任务')),
      findsOneWidget,
    );
    expect(find.text('创建'), findsOneWidget);
    expect(find.text('通知'), findsNothing);
    _expectQuiet(find.text('取消'));
    _expectQuiet(find.text('高级设置'));
    _expectQuiet(find.text('重复'));
    await tester.tap(find.text('重复'));
    await tester.pumpAndSettle();
    _expectQuiet(find.text('仅一次'));
    await tester.tap(find.text('仅一次'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('日期'));
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsOneWidget);
    final date = DatePickerTheme.of(
      tester.element(find.byType(CalendarDatePicker)),
    );
    expect(
      date.dayOverlayColor?.resolve({WidgetState.pressed}),
      Colors.transparent,
    );
    expect(
      date.yearOverlayColor?.resolve({WidgetState.pressed}),
      Colors.transparent,
    );
    await tester.tap(find.text('日期'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('时间'));
    await tester.pumpAndSettle();
    expect(find.byType(TimePickerDialog), findsNothing);
    expect(find.byType(CupertinoPicker), findsNWidgets(2));
    expect(find.byType(Dialog), findsOneWidget);
    await tester.drag(find.byType(CupertinoPicker).first, const Offset(0, -44));
    await tester.pumpAndSettle();
    expect(find.text('09:00'), findsNothing);
    await tester.tap(find.text('时间'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, '整理摘要');
    await tester.pump();
    _expectQuiet(find.text('创建'));
    await tester.tap(find.text('高级设置'));
    await tester.pumpAndSettle();
    expect(find.text('思考强度'), findsOneWidget);
    expect(find.text('重复'), findsNothing);
    await tester.tap(find.text('完成'));
    await tester.pumpAndSettle();
    expect(find.text('整理摘要'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(store.tasks, isEmpty);
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() async {
      await store.db.close();
      store.dispose();
    });
  });
}
