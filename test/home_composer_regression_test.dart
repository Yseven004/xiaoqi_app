import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:gpt_markdown/gpt_markdown.dart' show GptMarkdown;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:xiaoqi_app/models/agent_material_evidence.dart';
import 'package:xiaoqi_app/models/note.dart';
import 'package:xiaoqi_app/widgets/agent_material_navigation.dart';
import 'package:xiaoqi_app/models/book_recognition.dart';
import 'package:xiaoqi_app/models/chat_annotation.dart';
import 'package:xiaoqi_app/models/home_chat_attachment.dart';
import 'package:xiaoqi_app/widgets/chat_annotation_controls.dart';
import 'package:xiaoqi_app/widgets/home_composer_attachment_tray.dart';
import 'package:xiaoqi_app/widgets/home_chat_attachment_controls.dart';
import 'package:xiaoqi_app/widgets/home_chat_model_selector.dart';
import 'package:xiaoqi_app/widgets/media_outline.dart';
import 'package:xiaoqi_app/pages/home_page.dart';
import 'package:xiaoqi_app/widgets/chat_message_scroll_view.dart';
import 'package:xiaoqi_app/pages/extension_market_page.dart';
import 'package:xiaoqi_app/features/ai_study_annotation/data/ai_conversation_history.dart';
import 'package:xiaoqi_app/widgets/reading_companion_composer.dart';
import 'package:xiaoqi_app/services/database_service.dart';
import 'package:xiaoqi_app/services/learning_space_store.dart';
import 'package:xiaoqi_app/services/book_library_service.dart';
import 'package:xiaoqi_app/widgets/learning_task_dialog.dart';
import 'package:xiaoqi_app/widgets/reading_space_sidebar.dart';
import 'package:xiaoqi_app/features/capabilities/presentation/capability_tag_text_controller.dart';
import 'package:xiaoqi_app/widgets/composer_action_capsule.dart';

const _canvas = ValueKey('image-border-regression');

class _LongHistory extends AiConversationHistoryService {
  _LongHistory(this.records);
  final List<AiConversationRecord> records;

  @override
  Future<List<AiConversationRecord>> list({
    int? bookId,
    String bookName = '',
    bool allBooks = false,
    bool? companionMode,
    String query = '',
  }) async => records;
}

Future<File> _whiteImage(Directory root) async {
  final recorder = ui.PictureRecorder();
  Canvas(recorder).drawColor(Colors.white, BlendMode.src);
  final picture = recorder.endRecording();
  final image = await picture.toImage(124, 104);
  final png = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  picture.dispose();
  return File('${root.path}/white.png').writeAsBytes(png!.buffer.asUint8List());
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 16)),
    );
    await tester.pump(const Duration(milliseconds: 80));
  }
  expect(tester.takeException(), isNull);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  final service = DatabaseService();
  late Database db;
  late Directory root;
  const provider = MethodChannel('plugins.flutter.io/path_provider');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    root = await Directory.systemTemp.createTemp('pi-menu-regression-');
    messenger.setMockMethodCallHandler(provider, (_) async => root.path);
    messenger.setMockMethodCallHandler(
      const MethodChannel('com.llfbandit.app_links/events'),
      (_) async => null,
    );
    db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    service.useDatabaseForTesting(db);
    await service.createForTesting(db);
    final store = await LearningSpaceStore.open();
    for (final title in ['植物观察', '写作练习', '航天动态', '每周复盘']) {
      await store.createTask(
        title,
        description: title == '每周复盘' ? '  整理进展和下周计划  ' : '',
      );
    }
    final id = await store.saveKnowledgeBase(
      title: '表达与写作',
      description: '写作方法与优秀范文',
    );
    await store.importMaterial(
      id,
      'fixture',
      const LearningMaterial(
        id: 0,
        kind: 'link',
        title: '如何写好摘要',
        location: 'https://example.test/summary',
      ),
    );
    final book = await service.createNotebook(
      name: '工作手记',
      description: '日常周报与项目复盘',
    );
    await service.insertNote(
      Note(
        type: 'text',
        notebookId: book,
        title: '周报怎么开头',
        content: '先写结论',
        createdAt: '2026-12-13',
        updatedAt: '2026-12-13',
      ),
    );
  });
  tearDown(() async {
    service.useDatabaseForTesting(null);
    await db.close();
    messenger.setMockMethodCallHandler(provider, null);
    messenger.setMockMethodCallHandler(
      const MethodChannel('com.llfbandit.app_links/events'),
      null,
    );
    await root.delete(recursive: true);
  });

  testWidgets('侧栏开库失败不显示 SQL，重试后恢复原有任务', (tester) async {
    await tester.runAsync(() => db.execute(
      'ALTER TABLE learning_tasks RENAME TO offline_tasks',
    ));
    await tester.pumpWidget(
      MaterialApp(
        home: ReadingSpaceSidebar(
          onNewConversation: () {},
          onOpenBook: (_) {},
          onOpenConversation: (_) {},
          onOpenLibrary: () {},
          onOpenExtensionMarket: () {},
          onCreateLearningTask: () {},
        ),
      ),
    );
    await _settle(tester);
    expect(find.textContaining('侧栏内容暂时无法加载'), findsOneWidget);
    expect(find.textContaining('DatabaseException'), findsNothing);
    expect(find.textContaining('learning_tasks'), findsNothing);
    await tester.runAsync(() => db.execute(
      'ALTER TABLE offline_tasks RENAME TO learning_tasks',
    ));
    await tester.tap(find.text('重试'));
    await _settle(tester);
    expect(find.textContaining('侧栏内容暂时无法加载'), findsNothing);
    expect(find.text('每周复盘'), findsOneWidget);
  });

  testWidgets('重开会话只显示题干，补答不回显为用户追问或协议，草稿仍可恢复', (tester) async {
    await tester.binding.setSurfaceSize(const Size(600, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final history = AiConversationHistoryService.instance;
    final now = DateTime.now();
    const response = 'π 问「你需要什么？」\n我的回答是「具体步骤」';
    final group = {
      'inline_id': 'panel-01',
      'parent_id': 'prompt',
      'task_id': 'task',
      'questions': [
        {
          'id': 'first',
          'question': '你要简短还是详细？',
          'options': ['展开才能看见选项', '详细'],
          'option_details': ['展开才能看见说明', '具体细节'],
        },
      ],
      'draft': {
        'first': {'custom_text': '保存的自定义输入'},
      },
    };
    await tester.runAsync(() async {
      await history.save(
        AiConversationRecord(
          id: 'qa-reg',
          title: '测试面板重开',
          createdAt: now,
          updatedAt: now,
          messages: [
            AiConversationMessage(
              id: 'prompt',
              text: '说说你的计划',
              isUser: true,
              createdAt: now,
            ),
            AiConversationMessage(
              id: 'initial',
              text: '我可以按你的需要调整',
              isUser: false,
              createdAt: now,
              agentTaskId: 'task',
              agentClarification: {
                'task_id': 'task',
                'submissions': [group],
              },
              agentProcessDetails: const [
                {
                  'step_id': 'follow_up:1',
                  'kind': 'follow_up',
                  'intent_mode': 'question_answer',
                  'offset': 0,
                  'text': '面板提交的选择',
                },
                {
                  'step_id': 'follow_up:2',
                  'kind': 'follow_up',
                  'offset': 0,
                  'text': '手动输入的普通追问',
                },
              ],
            ),
            AiConversationMessage(
              id: 'panel',
              text: response,
              isUser: true,
              isQuestionAnswer: true,
              createdAt: now,
            ),
            AiConversationMessage(
              id: 'final',
              text:
                  '已经调整。\n```json\n{"surfaceUpdate":{"surfaceId":"leaked_ui"}}\n```\n第二部分。',
              isUser: false,
              createdAt: now,
            ),
          ],
        ),
      );
    });
    Future<void> open() async {
      await tester.pumpWidget(const MaterialApp(home: HomePage()));
      await _settle(tester);
      await tester.tap(find.bySemanticsLabel('打开侧边栏').first);
      await _settle(tester);
      await tester.tap(find.text('测试面板重开').first);
      await _settle(tester);
    }

    await open();
    expect(find.byTooltip('收起问题'), findsNothing);
    expect(find.text('你要简短还是详细？'), findsOneWidget);
    expect(find.text('回答问题'), findsOneWidget);
    expect(find.text('展开才能看见选项'), findsNothing);
    expect(find.text('展开才能看见说明'), findsNothing);
    expect(find.text('手动输入的普通追问'), findsOneWidget);
    for (final value in ['面板提交的选择', '我的回答是', 'leaked_ui']) {
      expect(find.textContaining(value, findRichText: true), findsNothing);
    }
    expect(find.textContaining('第二部分', findRichText: true), findsWidgets);
    await tester.tap(find.text('回答问题'));
    await _settle(tester);
    expect(find.text('展开才能看见选项'), findsOneWidget);
    expect(find.text('保存的自定义输入'), findsOneWidget);
    await tester.tap(find.byTooltip('收起问题'));
    await _settle(tester);
    await tester.pumpWidget(const SizedBox.shrink());
    await _settle(tester);
    await open();
    expect(find.byTooltip('收起问题'), findsNothing);
    expect(find.text('回答问题'), findsOneWidget);
    await tester.tap(find.text('回答问题'));
    await _settle(tester);
    expect(find.text('保存的自定义输入'), findsOneWidget);
    await tester.tap(find.byTooltip('收起问题'));
    await _settle(tester);
    await tester.pumpWidget(const SizedBox.shrink());
    await _settle(tester);
  });

  testWidgets('切回长会话的首个可见画面就是离开前的位置，不闪过列表底部', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(420, 960);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final history = AiConversationHistoryService.instance;
    await tester.runAsync(() async {
      final now = DateTime.now();
      for (final title in ['长会话', '短会话']) {
        await history.save(
          AiConversationRecord(
            id: title,
            title: title,
            createdAt: now,
            updatedAt: now,
            messages: [
              for (var i = 0; i < (title == '长会话' ? 18 : 1); i++) ...[
                AiConversationMessage(
                  id: '$title-q$i',
                  text: '$title 话题 $i',
                  isUser: true,
                  createdAt: now,
                ),
                AiConversationMessage(
                  id: '$title-a$i',
                  text: List.generate(
                    3 + i % 4,
                    (j) => '第 $i 题的第 $j 段。',
                  ).join('\n\n'),
                  isUser: false,
                  createdAt: now,
                ),
              ],
            ],
          ),
        );
      }
    });
    await tester.pumpWidget(const MaterialApp(home: HomePage()));
    await _settle(tester);
    final canvas = find.byType(ChatMessageScrollView);
    double offset() =>
        tester.widget<ChatMessageScrollView>(canvas).controller!.offset;
    Future<void> choose(String title) async {
      await tester.tap(find.bySemanticsLabel('打开侧边栏').first);
      await _settle(tester);
      await tester.ensureVisible(find.text(title).first);
      await _settle(tester);
      await tester.tap(find.text(title).first);
    }

    await choose('长会话');
    await _settle(tester);
    expect(offset(), 0);
    for (var n = 0; n < 4; n++) {
      await tester.timedDrag(
        canvas,
        const Offset(0, 470),
        const Duration(milliseconds: 550),
      );
      await _settle(tester);
    }
    await _settle(tester);
    final at = offset();
    expect(at, greaterThan(1300));
    await choose('短会话');
    await _settle(tester);
    expect(offset(), 0);
    Future<void> verifyReturn() async {
      final previous = canvas.evaluate().firstOrNull;
      await choose('长会话');
      final observed = <double>[];
      for (var n = 0; n < 26; n++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(const Duration(milliseconds: 30));
        if (canvas.evaluate().length == 1 &&
            tester.element(canvas) != previous &&
            canvas.hitTestable().evaluate().isNotEmpty) {
          observed.add(offset());
        }
      }
      expect(observed, isNotEmpty);
      expect(observed, everyElement(closeTo(at, 1)));
      expect(tester.takeException(), isNull);
    }

    await verifyReturn();
    // Recreate the home state. The persisted bookmark has no pixel hint.
    await tester.pumpWidget(const SizedBox.shrink());
    await _settle(tester);
    await tester.pumpWidget(const MaterialApp(home: HomePage()));
    await _settle(tester);
    await verifyReturn();
    final jump = find.bySemanticsLabel('跳到回复底部');
    for (final (width, diameter, arrow) in [
      (420.0, 38.0, 18.0),
      (800.0, 40.0, 20.0),
    ]) {
      tester.view.physicalSize = Size(width, 960);
      await _settle(tester);
      expect(tester.getSize(jump), const Size.square(46));
      final messageArea = tester.getRect(
        find.ancestor(of: jump, matching: find.byType(Stack)).first,
      );
      expect(messageArea.right - tester.getRect(jump).right, closeTo(10, .1));
      expect(messageArea.bottom - tester.getRect(jump).bottom, closeTo(12, .1));
      expect(
        tester.getSize(
          find.descendant(of: jump, matching: find.byType(CustomPaint)).first,
        ),
        Size.square(diameter),
      );
      expect(
        tester.getSize(
          find.descendant(of: jump, matching: find.byType(SvgPicture)),
        ),
        Size.square(arrow),
      );
    }
    // A tap outside the visible circle still uses the original hit target.
    await tester.tapAt(tester.getRect(jump).centerRight - const Offset(1, 0));
    await _settle(tester);
    expect(offset(), 0);
    expect(jump, findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    await _settle(tester);
    await tester.runAsync(() => history.delete({'长会话', '短会话'}));
  });

  testWidgets('七种主题任务插画在不同位置保持一致', (tester) async {
    const titles = ['每周复盘', '航天动态', '写作练习', '植物观察', '科学实验', '地理', '期末考试'];
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        home: Scaffold(
          body: Center(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final title in titles)
                  Padding(
                    padding: const EdgeInsets.all(8),
                    child: ReadingTaskCover.topic(
                      LearningTask(1, title, null, null),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    await _settle(tester);
    final icons = tester.widgetList<SvgPicture>(find.byType(SvgPicture));
    expect(icons.map((svg) => (svg.bytesLoader as SvgAssetLoader).assetName), [
      for (var i = 0; i < 7; i++) 'assets/icons/composer-task-$i.svg',
    ]);
  });

  test('旧任务表首次写入简介时升级，原有任务保留且简介为空', () async {
    await db.execute('ALTER TABLE learning_tasks DROP COLUMN description');
    final store = await LearningSpaceStore.open();
    await store.createTask('空简介');
    expect((await store.tasks()).every((t) => t.description.isEmpty), isTrue);
    await store.createTask('新任务', description: '  保存练习  ');
    await store.createTask('第二次', description: '学习计划');
    final topics = await store.tasks();
    expect(topics, hasLength(7));
    expect(topics.where((t) => t.description.isEmpty), hasLength(5));
    expect(topics.singleWhere((t) => t.title == '新任务').description, '保存练习');
  });

  testWidgets('新建主题填写简介，切页保留，取消不写入，提交后重新读取', (tester) async {
    final store = (await tester.runAsync(LearningSpaceStore.open))!;
    final library = BookLibraryService();
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showLearningTaskDialog(context, store, library),
              child: const Text('打开'),
            ),
          ),
        ),
      ),
    );
    for (final submit in [false, true]) {
      await tester.tap(find.text('打开'));
      await _settle(tester);
      await tester.enterText(find.byType(TextField).first, '科学实验');
      await tester.enterText(find.byType(TextField).last, '记录实验材料和结果');
      await tester.tap(find.text('阅读任务'));
      await _settle(tester);
      expect(find.text('简介（选填）'), findsNothing);
      await tester.tap(find.text('主题任务'));
      await _settle(tester);
      expect(find.text('记录实验材料和结果'), findsOneWidget);
      await tester.tap(find.text(submit ? '创建' : '取消'));
      await _settle(tester);
      final saved = (await tester.runAsync(store.tasks))!;
      expect(saved.length, submit ? 5 : 4);
      if (submit) {
        expect(
          saved.singleWhere((t) => t.title == '科学实验').description,
          '记录实验材料和结果',
        );
      }
    }
  });

  for (final width in [360.0, 800.0]) {
    testWidgets('学习空间 ${width}dp 顶栏、输入、弹窗和侧栏采用对应尺寸', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width, width == 360 ? 804 : 1280);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(const MaterialApp(home: HomePage()));
      await _settle(tester);
      final phone = width == 360;
      final triggers = find.byType(ComposerActionCapsule);
      expect(triggers.hitTestable(), findsNWidgets(3));
      expect(tester.getSize(triggers.first).height, 48);
      expect(
        tester.widget<Text>(find.text('学习空间').first).style?.fontSize,
        phone ? 17.1 : 19,
      );
      await tester.tap(find.text('学习空间').first);
      await _settle(tester);
      expect(
        tester.widget<Text>(find.text('创作空间')).style?.fontSize,
        closeTo(phone ? 15.2 : 19, .01),
      );
      final menu = find
          .ancestor(
            of: find.text('创作空间'),
            matching: find.byType(SingleChildScrollView),
          )
          .first;
      expect(tester.getSize(menu).width, phone ? 212 : 264);
      expect(tester.getCenter(menu).dx, closeTo(width / 2, .1));
      await tester.tapAt(Offset(width / 2, 390));
      await _settle(tester);
      final brain = find.byType(HomeChatReasoningSelector);
      expect(tester.getSize(brain), const Size.square(48));
      final input = find
          .ancestor(of: brain, matching: find.byType(Container))
          .first;
      expect(tester.getSize(input).height, closeTo(phone ? 102 : 113.4, .1));
      expect(tester.getSize(input).width, width - 40);
      await tester.tap(brain);
      await _settle(tester);
      final panel = tester.getRect(find.byType(HomeChatReasoningMenu));
      expect(panel.width, phone ? 240 : 320);
      if (phone) {
        expect(panel.height, closeTo(75, .1));
        expect(panel.center.dx, width / 2);
        expect(triggers.hitTestable(), findsNothing);
      }
      await tester.tapAt(const Offset(20, 300));
      await _settle(tester);
      expect(triggers.hitTestable(), findsNWidgets(3));
      await tester.tap(find.bySemanticsLabel('打开侧边栏').first);
      await _settle(tester);
      expect(
        tester
            .getSize(find.byKey(const ValueKey('reading-space-account-bar')))
            .height,
        phone ? 56 : 66,
      );
      expect(
        tester.widget<Text>(find.text('新建会话').first).style?.fontSize,
        phone ? 16 : 18,
      );
      final first = tester.getCenter(find.text("新建会话").first);
      final next = tester.getCenter(find.text("市场").first);
      expect(next.dy - first.dy, phone ? 40 : 50);
      await tester.pumpWidget(const SizedBox.shrink());
      await _settle(tester);
    });
  }

  testWidgets('带图草稿的注释贴齐缩略图底边，键盘弹出时工具栏完整可用', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 740);
    addTearDown(tester.view.resetViewInsets);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.runAsync(() async {
      final now = DateTime.now();
      await AiConversationHistoryService.instance.save(
        AiConversationRecord(
          id: 'photo-draft',
          title: '检查注释草稿',
          createdAt: now,
          updatedAt: now,
          messages: [
            AiConversationMessage(text: '测试消息', isUser: true, createdAt: now),
          ],
        ),
      );
      final file = await _whiteImage(root);
      final photo = HomeChatAttachment(
        id: 'photo',
        name: 'white.png',
        path: file.path,
        mimeType: 'image/png',
        byteLength: file.lengthSync(),
        source: 'image',
        imageAnnotations: const [
          ChatAnnotation(id: 'pin', attachmentId: 'photo', comment: '这里'),
        ],
      );
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        'home-chat-draft-attachments:photo-draft',
        jsonEncode([photo.toJson()]),
      );
    });
    await tester.pumpWidget(const MaterialApp(home: HomePage()));
    await _settle(tester);
    await tester.tap(find.bySemanticsLabel('打开侧边栏').first);
    await _settle(tester);
    await tester.tap(find.text('检查注释草稿').first);
    await _settle(tester);
    final image = find.descendant(
      of: find.byType(HomeComposerAttachmentTray),
      matching: find.byType(Image),
    );
    final chip = find.byType(ChatAnnotationTray);
    for (final size in [const Size(800, 1080), const Size(360, 740)]) {
      tester.view.physicalSize = size;
      await _settle(tester);
      expect(find.text('1 条注释'), findsOneWidget);
      expect(
        tester.getTopLeft(chip).dx,
        greaterThan(tester.getTopRight(image).dx),
      );
      expect(
        tester.getBottomLeft(chip).dy,
        closeTo(tester.getBottomLeft(image).dy, .1),
      );
    }
    final field = find.byWidgetPredicate(
      (w) => w is TextField && w.controller is CapabilityTagTextController,
    );
    await tester.enterText(field, '一\n二\n三\n四\n五');
    tester.view.viewInsets = const FakeViewPadding(bottom: 350);
    await _settle(tester);
    final tools = find.byType(ComposerActionCapsule);
    expect(tools.hitTestable(), findsNWidgets(3));
    expect(tester.getTopLeft(tools.first).dy, greaterThanOrEqualTo(44));
    expect(
      tester.getBottomLeft(tools.first).dy,
      lessThanOrEqualTo(tester.getTopLeft(image).dy),
    );
    await tester.pumpWidget(const SizedBox.shrink());
    await _settle(tester);
  });

  for (final companion in [false, true]) {
    testWidgets('侧栏长历史只构建视口附近的会话 companion=$companion', (tester) async {
      final now = DateTime.now();
      final history = _LongHistory(
        List.generate(160, (index) {
          final date = now.subtract(Duration(minutes: index));
          return AiConversationRecord(
            id: 'history-$index',
            title: '记录 $index',
            createdAt: date,
            updatedAt: date,
            readingCompanion: companion,
            messages: [
              AiConversationMessage(text: '问题', isUser: true, createdAt: date),
            ],
          );
        }),
      );
      final seen = <String>{};
      await tester.pumpWidget(
        MaterialApp(
          home: ReadingSpaceSidebar(
            historyService: history,
            companionMode: companion,
            onNewConversation: () {},
            onOpenBook: (_) {},
            onOpenConversation: (_) {},
            onOpenLibrary: () {},
            onOpenExtensionMarket: () {},
            onCreateLearningTask: () {},
            statusForConversation: (record) {
              seen.add(record.id);
              return null;
            },
          ),
        ),
      );
      await _settle(tester);
      expect(seen.length, lessThan(40));
      final scroll = tester
          .state<ScrollableState>(
            find
                .descendant(
                  of: find.byType(ListView).first,
                  matching: find.byType(Scrollable),
                )
                .first,
          )
          .position;
      for (var i = 0; i < 4 && find.text('记录 159').evaluate().isEmpty; i++) {
        scroll.jumpTo(scroll.maxScrollExtent);
        await tester.pump();
      }
      expect(find.text('记录 159'), findsOneWidget);
    });
  }

  testWidgets('长对话打开侧栏不重建回答和选区', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final now = DateTime.now();
    final longText = List.generate(
      50,
      (i) =>
          '### 原理 $i\n\n先列出最基本的事实，再从事实出发推导解决办法。\n\n1. **写清目标**\n2. 算出下限\n3. 重新设计',
    ).join('\n\n');
    await tester.runAsync(
      () => AiConversationHistoryService.instance.save(
        AiConversationRecord(
          id: 'sidebar-long',
          title: '长对话测试',
          createdAt: now,
          updatedAt: now,
          messages: [
            for (var i = 0; i < 40; ++i) ...[
              AiConversationMessage(
                text: '问题 $i',
                isUser: true,
                createdAt: now,
              ),
              AiConversationMessage(
                text: i == 39 ? longText : '回答 $i',
                isUser: false,
                createdAt: now,
              ),
            ],
          ],
        ),
      ),
    );
    await tester.pumpWidget(const MaterialApp(home: HomePage()));
    await _settle(tester);
    final open = find.bySemanticsLabel('打开侧边栏').hitTestable().first;
    await tester.tap(open);
    await _settle(tester);
    await tester.ensureVisible(find.text('长对话测试').first);
    await tester.tap(find.text('长对话测试').first);
    await _settle(tester);
    await _settle(tester);
    expect(find.byType(GptMarkdown), findsWidgets);
    var rebuilds = 0;
    final old = debugOnRebuildDirtyWidget;
    debugOnRebuildDirtyWidget = (element, rebuilt) {
      if (element.widget is GptMarkdown || element.widget is SelectionArea) {
        rebuilds++;
      }
    };
    try {
      final center = tester.getCenter(open);
      await tester.tapAt(center);
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 55));
      }
      await _settle(tester);
      expect(find.byType(ReadingSpaceSidebar), findsOneWidget);
      expect(rebuilds, 0);
    } finally {
      debugOnRebuildDirtyWidget = old;
    }
    await tester.pumpWidget(const SizedBox.shrink());
    await _settle(tester);
  });

  testWidgets('主界面顶栏按宽度放置新建会话，保留标题和伴读入口', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 804);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.runAsync(() async {
      final now = DateTime.now();
      await AiConversationHistoryService.instance.save(
        AiConversationRecord(
          id: 'toolbar-spacing',
          title: '检查顶栏',
          createdAt: now,
          updatedAt: now,
          messages: [
            AiConversationMessage(text: '测试消息', isUser: true, createdAt: now),
            AiConversationMessage(
              text: '示例回答',
              isUser: false,
              createdAt: now,
              agentProcessSummary: '已完成',
              agentProcessStatus: 'completed',
              agentProcessDurationMs: 4000,
            ),
          ],
        ),
      );
    });
    await tester.pumpWidget(const MaterialApp(home: HomePage()));
    await _settle(tester);
    final create = find.byTooltip('新建会话');
    expect(create, findsNothing);
    await tester.tap(find.bySemanticsLabel('打开侧边栏').first);
    await _settle(tester);
    await tester.ensureVisible(find.text('检查顶栏').first);
    await _settle(tester);
    await tester.tap(find.text('检查顶栏').first);
    await _settle(tester);
    for (final w in [360.0, 320.0, 390.0, 412.0, 800.0]) {
      tester.view.physicalSize = Size(w, 804);
      await _settle(tester);
      final title = find.text('学习空间').hitTestable().first;
      final notes = find.bySemanticsLabel('笔记').hitTestable().first;
      final read = find.byTooltip('超级阅读插件').hitTestable().first;
      expect(
        tester.getTopRight(title).dx,
        lessThanOrEqualTo(tester.getTopLeft(read).dx),
      );
      expect(
        tester.getTopRight(read).dx,
        lessThanOrEqualTo(tester.getTopLeft(notes).dx),
      );
      if (w < 412) {
        final sidebar = find.bySemanticsLabel('打开侧边栏').hitTestable().first;
        expect(
          tester.getCenter(create).dx,
          greaterThan(tester.getCenter(sidebar).dx),
        );
        expect(
          tester.getTopRight(create).dx,
          lessThanOrEqualTo(tester.getTopLeft(title).dx),
        );
      } else {
        expect(
          tester.getTopRight(notes).dx,
          lessThanOrEqualTo(tester.getTopLeft(create).dx),
        );
      }
      expect(
        tester.getCenter(notes).dy,
        closeTo(tester.getCenter(create).dy, .1),
      );
      final copy = find
          .descendant(
            of: find.byTooltip('复制'),
            matching: find.byType(SvgPicture),
          )
          .first;
      final retry = find
          .descendant(
            of: find.byTooltip('重新生成回复'),
            matching: find.byType(SvgPicture),
          )
          .first;
      final status = find.text('用时 4 秒');
      final text = find.text('示例回答', findRichText: true).last;
      expect(
        tester.getTopLeft(copy).dx,
        closeTo(tester.getTopLeft(text).dx, .5),
      );
      expect(
        tester.getTopLeft(status).dx,
        closeTo(tester.getTopLeft(copy).dx, .5),
      );
      expect(
        tester.getTopRight(retry).dx,
        closeTo(w - tester.getTopLeft(copy).dx, .5),
      );
      expect(tester.getSize(copy).width, w < 600 ? 16 : 18);
      expect(tester.getSize(retry), tester.getSize(copy));
      if (w == 360 || w == 800) {
        final more = find.byTooltip('更多回复操作');
        expect(more.hitTestable(), findsOneWidget);
        final style = tester
            .widget<IconButton>(
              find.byWidgetPredicate(
                (w) => w is IconButton && w.tooltip == '更多回复操作',
              ),
            )
            .style!;
        const pressed = {WidgetState.pressed};
        expect(style.overlayColor?.resolve(pressed), Colors.transparent);
        expect(style.elevation?.resolve(pressed), 0);
        expect(style.splashFactory, NoSplash.splashFactory);
        expect(find.byTooltip('赞'), findsNothing);
        await tester.tap(more);
        await _settle(tester);
        final first = tester.getCenter(find.byTooltip('赞'));
        final card = find
            .ancestor(
              of: find.byTooltip('赞'),
              matching: find.byWidgetPredicate(
                (w) => w is Material && w.shape is RoundedRectangleBorder,
              ),
            )
            .first;
        expect(tester.widget<Material>(card).color, Colors.white);
        expect(
          tester.getSize(card),
          w == 360 ? const Size(208, 48) : const Size(232, 52),
        );
        var rightEdge = 0.0;
        for (final action in ['赞', '踩', '分享', '删除']) {
          final button = find.byTooltip(action).hitTestable();
          expect(button, findsOneWidget);
          expect(
            find.descendant(of: button, matching: find.byType(SvgPicture)),
            findsOneWidget,
          );
          expect(find.text(action), findsNothing);
          expect(tester.getCenter(button).dy, closeTo(first.dy, .1));
          final rect = tester.getRect(button);
          expect(rect.left, greaterThanOrEqualTo(rightEdge));
          expect(rect.right, lessThanOrEqualTo(w));
          rightEdge = rect.right;
        }
        if (w == 360) {
          await tester.tap(find.byTooltip('赞'));
          await _settle(tester);
          expect(find.text('谢谢你的鼓励'), findsOneWidget);
          await tester.tap(find.byTooltip('关闭').hitTestable().last);
        } else {
          await tester.tapAt(const Offset(8, 8));
        }
        await _settle(tester);
        expect(find.byTooltip('赞'), findsNothing);
      }
      final titleBox = tester.renderObject<RenderParagraph>(title);
      expect(titleBox.didExceedMaxLines, isFalse);
    }
    await tester.tap(create);
    await _settle(tester);
    expect(create, findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    await _settle(tester);
  });

  testWidgets('手机菜单完整显示两组任务，工具名称说明并排且保留原文搜索', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 804);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.runAsync(() async {
      final store = await LearningSpaceStore.open();
      final tasks = await store.tasks();
      await store.removeTasks(
        tasks.where((t) => t.title != '每周复盘').map((t) => t.id),
      );
      final id = await BookLibraryService().saveBook(
        const BookRecord(title: '地理图册', coverType: 'template'),
      );
      await store.setReadingTask(id);
    });
    await tester.pumpWidget(const MaterialApp(home: HomePage()));
    await _settle(tester);
    await tester.tap(find.text('学习任务'));
    await _settle(tester);
    final panel = find.byKey(const ValueKey('home-composer-capability-panel'));
    final cover = find.descendant(
      of: panel,
      matching: find.byWidgetPredicate(
        (w) => w is ReadingTaskCover && w.item != null,
      ),
    );
    expect(tester.getSize(cover), const Size(23, 30));
    final topic = tester.getRect(find.text('每周复盘'));
    final summary = tester.getRect(find.text('整理进展和下周计划'));
    expect(summary.left - topic.right, closeTo(7, .1));
    expect(topic.center.dy, closeTo(summary.center.dy, .1));
    expect(tester.widget<Text>(find.text('每周复盘')).style?.fontSize, 13);
    final action = find.widgetWithText(TextButton, '新建学习任务');
    expect(tester.getSize(action).height, 48);
    expect(
      tester.getBottomLeft(cover).dy,
      lessThan(tester.getTopLeft(action).dy),
    );
    expect(tester.widget<Text>(find.text('直接聊天')).style?.fontSize, 13.5);
    expect(tester.getSize(panel).height, closeTo(250, 1));
    final handle = find.byKey(const ValueKey('composer-menu-handle'));
    final sidebar = find.bySemanticsLabel('打开侧边栏').hitTestable().first;
    final headerBottom = tester.getBottomLeft(sidebar).dy;
    final taskBounds = tester.getRect(panel);
    await tester.drag(handle, const Offset(0, -900));
    await _settle(tester);
    expect(tester.getRect(panel).top, closeTo(headerBottom + 8, .01));
    expect(tester.getRect(panel).bottom, taskBounds.bottom);
    await tester.drag(handle, const Offset(0, 900));
    await _settle(tester);
    expect(tester.getRect(panel), taskBounds);
    await tester.tap(find.text('直接聊天'));
    await _settle(tester);

    await tester.tap(find.text('工具'));
    await _settle(tester);
    for (final (title, detail) in [
      ('创建工具', '按需创建技能、插件或 MCP 工具'),
      ('创建可视化', '把复杂的文字转成直观的图解'),
      ('超级笔记', '把对话整理成笔记，存入笔记本'),
    ]) {
      final a = tester.getRect(find.text(title));
      final b = tester.getRect(find.text(detail));
      expect(tester.widget<Text>(find.text(title)).style?.fontSize, 13);
      expect(b.left - a.right, closeTo(7, .1));
      expect(a.center.dy, closeTo(b.center.dy, .1));
      expect(
        b.bottom,
        lessThan(tester.getTopLeft(find.widgetWithText(TextButton, '添加工具')).dy),
      );
    }
    await tester.tap(find.byTooltip('搜索工具'));
    await _settle(tester);
    await tester.enterText(
      find.descendant(
        of: find.byKey(const ValueKey('composer-menu-search')),
        matching: find.byType(TextField),
      ),
      '能重复使用',
    );
    await _settle(tester);
    expect(find.text('创建工具'), findsOneWidget);
    expect(find.text('超级笔记'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    await _settle(tester);
  });

  testWidgets('伴读侧栏在手机跟随学习空间，平板保留原尺寸', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 804);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.runAsync(() async {
      final id = await BookLibraryService().saveBook(
        const BookRecord(title: '地理图册', coverType: 'template'),
      );
      final now = DateTime.now();
      await AiConversationHistoryService.instance.save(
        AiConversationRecord(
          id: 'sidebar-reading',
          bookId: id,
          bookName: '地理图册',
          readingCompanion: true,
          title: '地理问题',
          createdAt: now,
          updatedAt: now,
          messages: [
            AiConversationMessage(text: '山脉', isUser: true, createdAt: now),
          ],
        ),
      );
    });
    var exits = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: ReadingSpaceSidebar(
          companionMode: true,
          onExitCompanion: () => exits++,
          onNewConversation: () {},
          onOpenBook: (_) {},
          onOpenConversation: (_) {},
          onOpenLibrary: () {},
          onOpenExtensionMarket: () {},
        ),
      ),
    );
    for (final phone in [true, false]) {
      if (!phone) tester.view.physicalSize = const Size(800, 1280);
      await _settle(tester);
      final exit = find.text('退出伴读');
      final title = find.text('伴读');
      expect(
        tester.widget<Icon>(find.byIcon(Icons.logout_rounded)).size,
        phone ? 19 : 21,
      );
      expect(
        DefaultTextStyle.of(tester.element(exit)).style.fontSize,
        phone ? 15 : 16,
      );
      expect(tester.getCenter(exit).dy, closeTo(tester.getCenter(title).dy, 1));
      expect(
        tester.getTopLeft(exit).dx - tester.getTopRight(title).dx,
        inInclusiveRange(0, 48),
      );
      await tester.tap(exit);
      expect(exits, phone ? 1 : 2);
      expect(
        tester.widget<Text>(find.text('伴读')).style?.fontSize,
        phone ? 24 : 30,
      );
      expect(
        tester.getCenter(find.text('市场')).dy -
            tester.getCenter(find.text('新建会话')).dy,
        phone ? 40 : 50,
      );
      expect(
        tester.widget<Text>(find.text('地理图册').last).style?.fontSize,
        phone ? 15 : 16,
      );
      expect(
        tester
            .getSize(find.byKey(const ValueKey('reading-space-account-bar')))
            .height,
        phone ? 56 : 66,
      );
    }
    await tester.pumpWidget(const SizedBox.shrink());
    await _settle(tester);
  });

  testWidgets('主界面三菜单各自覆盖工具栏，搜索、展开和追加标签保留草稿', (tester) async {
    await tester.runAsync(() async {
      final id = await BookLibraryService().saveBook(
        const BookRecord(title: '地理图册', coverType: 'template'),
      );
      await (await LearningSpaceStore.open()).setReadingTask(id);
    });
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 1280);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: ThemeData(
          scaffoldBackgroundColor: Colors.white,
          fontFamily: 'NotoSansCJKSC',
        ),
        home: const HomePage(),
      ),
    );
    await _settle(tester);
    final triggers = find.byType(ComposerActionCapsule);
    expect(triggers.hitTestable(), findsNWidgets(3));
    tester.view.physicalSize = const Size(360, 740);
    await _settle(tester);
    expect(triggers.hitTestable(), findsNWidgets(3));
    await tester.tap(find.text('工具'));
    await _settle(tester);
    await tester.tap(find.byTooltip('关闭菜单'));
    tester.view.physicalSize = const Size(800, 1280);
    await _settle(tester);
    final panel = find.byKey(const ValueKey('home-composer-capability-panel'));
    final field = find.byWidgetPredicate(
      (w) => w is TextField && w.controller is CapabilityTagTextController,
    );
    await tester.enterText(field, '请参考');
    for (final (label, expected) in [
      ('学习任务', '每周复盘'),
      ('工具', '创建工具'),
      ('资料', '表达与写作'),
    ]) {
      await tester.tap(find.text(label));
      await _settle(tester);
      expect(panel, findsOneWidget);
      expect(triggers.hitTestable(), findsNothing);
      expect(tester.getTopLeft(panel).dy, greaterThanOrEqualTo(640));
      final sidebar = find.bySemanticsLabel('打开侧边栏').hitTestable().first;
      final barBottom = tester.getBottomLeft(sidebar).dy;
      final bounds = tester.getRect(panel);
      final handle = find.byKey(const ValueKey('composer-menu-handle'));
      await tester.drag(handle, const Offset(0, -1500));
      await _settle(tester);
      expect(tester.getRect(panel).top, closeTo(barBottom + 8, .01));
      expect(tester.getRect(panel).bottom, bounds.bottom);
      await tester.drag(handle, const Offset(0, 1500));
      await _settle(tester);
      expect(tester.getRect(panel), bounds);
      expect(find.text(expected), findsOneWidget);
      if (label == '学习任务') {
        expect(find.text('整理进展和下周计划'), findsOneWidget);
      }
      if (label == '工具') {
        for (final summary in [
          '说说你想做的事，让 π 帮你创建能重复使用的技能、插件或 MCP 工具',
          '把难以用文字表达的想法画给 AI 看',
          '把复杂的文字变成直观的图解，帮你轻松理解',
        ]) {
          expect(find.text(summary), findsOneWidget);
        }
      }
      if (label != '资料') {
        await tester.tap(find.byTooltip('关闭菜单'));
        await _settle(tester);
      }
    }
    await tester.tap(find.byTooltip('展开表达与写作'));
    await _settle(tester);
    expect(find.byTooltip('收起表达与写作'), findsOneWidget);
    await tester.tap(find.text('如何写好摘要'));
    await _settle(tester);
    expect(panel, findsNothing);
    await tester.tap(find.text('资料'));
    await _settle(tester);
    await tester.tap(find.text('工作手记'));
    await _settle(tester);
    final controller =
        tester.widget<TextField>(field).controller!
            as CapabilityTagTextController;
    expect(controller.messageText, '请参考');
    expect(
      CapabilityTagTextController.sources(
        controller.messageMetadata(),
      ).map((s) => s['source_kind']),
      ['material', 'notebook'],
    );
    await tester.tap(find.text('资料'));
    await _settle(tester);
    await tester.tap(find.byTooltip('搜索资料'));
    await _settle(tester);
    final search = find.byKey(const ValueKey('composer-menu-search'));
    await tester.enterText(
      find.descendant(of: search, matching: find.byType(TextField)),
      '周报怎么',
    );
    await _settle(tester);
    await tester.tap(find.text('周报怎么开头'));
    await _settle(tester);
    expect(
      CapabilityTagTextController.sources(controller.messageMetadata()),
      hasLength(3),
    );
    expect(panel, findsNothing);
    await tester.tap(find.text('学习任务'));
    await _settle(tester);
    await tester.tap(find.text('每周复盘'));
    await _settle(tester);
    final chosenCover = find.descendant(
      of: triggers,
      matching: find.byType(ReadingTaskCover),
    );
    expect(tester.widget<ReadingTaskCover>(chosenCover).topic?.title, '每周复盘');
    expect(find.text('每周复盘'), findsWidgets);
    expect(panel, findsNothing);
    await tester.tap(
      find.descendant(of: triggers, matching: find.text('每周复盘')),
    );
    await _settle(tester);
    expect(find.text('直接聊天'), findsOneWidget);
    await tester.tap(find.text('直接聊天'));
    await _settle(tester);
    expect(find.text('学习任务'), findsOneWidget);
    expect(chosenCover, findsNothing);
    await tester.tap(find.text('学习任务'));
    await _settle(tester);
    final readingRow = find.descendant(
      of: panel,
      matching: find.byWidgetPredicate(
        (w) => w is ReadingTaskCover && w.item?.book.title == '地理图册',
      ),
    );
    await tester.ensureVisible(readingRow);
    await _settle(tester);
    await tester.tap(readingRow);
    await _settle(tester);
    expect(
      tester.widget<ReadingTaskCover>(chosenCover).item?.book.title,
      '地理图册',
    );
    final longDraft = List.filled(12, '测试长草稿').join('\n');
    await tester.enterText(field, longDraft);
    await _settle(tester);
    await tester.tap(find.byTooltip('展开输入框'));
    await _settle(tester);
    expect(triggers.hitTestable(), findsNothing);
    await tester.tap(find.text('收起'));
    await _settle(tester);
    expect(triggers.hitTestable(), findsNWidgets(3));
    expect(controller.messageText, longDraft);
    await tester.pumpWidget(const SizedBox.shrink());
    await _settle(tester);
  });

  Future<void> returnMarketRequest(
    WidgetTester tester,
    ExtensionChatRequest request,
  ) async {
    await tester.tap(find.bySemanticsLabel('打开侧边栏').first);
    await _settle(tester);
    await tester.tap(find.text('市场'));
    await _settle(tester);
    final market = tester.element(find.byType(ExtensionMarketPage));
    Navigator.of(market).pop(request);
    await _settle(tester);
  }

  testWidgets('市场阅读示例没有当前书时先打开知识库，取消保留草稿', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: HomePage()));
    await _settle(tester);
    final field = find.byWidgetPredicate(
      (w) => w is TextField && w.controller is CapabilityTagTextController,
    );
    await tester.enterText(field, '原来的问题');
    await returnMarketRequest(
      tester,
      const ExtensionChatRequest(
        {},
        nativeAction: ExtensionNativeAction.readingExample,
        prompt: '结合上下文解释这段话。',
      ),
    );
    expect(find.text('先选知识库'), findsOneWidget);
    await tester.tap(find.text('表达与写作'));
    await _settle(tester);
    expect(find.text('选择一本书'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await _settle(tester);
    await tester.binding.handlePopRoute();
    await _settle(tester);
    final controller =
        tester.widget<TextField>(field).controller!
            as CapabilityTagTextController;
    expect(controller.messageText, '原来的问题');
    await tester.pumpWidget(const SizedBox.shrink());
    await _settle(tester);
  });

  testWidgets('从市场创建工具新开聊天，原会话的草稿与工具标签保留', (tester) async {
    await tester.binding.setSurfaceSize(const Size(800, 1280));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final now = DateTime(2026, 12, 13);
    await tester.runAsync(
      () => AiConversationHistoryService.instance.save(
        AiConversationRecord(
          id: 'previous-chat',
          title: '原聊天',
          createdAt: now,
          updatedAt: now,
          messages: [
            AiConversationMessage(text: '旧问题', isUser: true, createdAt: now),
          ],
        ),
      ),
    );
    await tester.pumpWidget(const MaterialApp(home: HomePage()));
    await _settle(tester);
    Future<void> openPrevious() async {
      await tester.tap(find.bySemanticsLabel('打开侧边栏').first);
      await _settle(tester);
      await tester.ensureVisible(find.text('原聊天'));
      await _settle(tester);
      await tester.tap(find.text('原聊天'));
      await _settle(tester);
    }

    await openPrevious();
    final field = find.byWidgetPredicate(
      (w) => w is TextField && w.controller is CapabilityTagTextController,
    );
    await tester.enterText(field, '原来的问题');
    final controller =
        tester.widget<TextField>(field).controller!
            as CapabilityTagTextController;
    controller.insertCapability({
      'type': 'builtin_skill',
      'id': 'note-visualize',
      'name': '创建可视化',
    });
    await _settle(tester);
    final metadata = controller.messageMetadata();
    expect(metadata, isNotNull);
    await returnMarketRequest(
      tester,
      const ExtensionChatRequest({
        'type': 'builtin_skill',
        'id': 'create-skill',
        'name': '创建工具',
      }, startNewChat: true),
    );
    expect(find.text('旧问题'), findsNothing);
    expect(controller.messageText, isEmpty);
    expect(controller.messageMetadata()?['id'], 'create-skill');
    await openPrevious();
    expect(controller.messageText, '原来的问题');
    expect(controller.messageMetadata(), metadata);
    await tester.pumpWidget(const SizedBox.shrink());
    await _settle(tester);
  });

  testWidgets('两个侧栏共用阅读任务对话，伴读可打开主界面历史且不混入独立会话', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 1280);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final history = AiConversationHistoryService.instance;
    await tester.runAsync(() async {
      final book = await BookLibraryService().saveBook(
        const BookRecord(title: '共享测试书'),
      );
      final file = await File(
        '${root.path}/source.html',
      ).writeAsString('<p>正文</p>');
      final source = await db.insert('book_sources', {
        'book_id': book,
        'format': 'html',
        'is_primary': 1,
        'file_path': file.path,
        'status': 'ready',
        'display_name': 'source.html',
        'content_hash': 'test',
        'created_at': '2026-12-13',
        'updated_at': '2026-12-13',
      });
      final store = await LearningSpaceStore.open();
      await store.setReadingTask(book);
      final task = (await store.tasks()).singleWhere((t) => t.bookId == book);
      final now = DateTime(2026, 12, 13);
      final photo = File('assets/images/book_cover_healing.png').absolute;
      for (final name in ['主界面记录', '伴读记录', '未关联记录']) {
        final reading = name == '伴读记录';
        await history.save(
          AiConversationRecord(
            id: name,
            title: name,
            bookId: book,
            bookName: '共享测试书',
            learningTaskId: name == '未关联记录' ? null : task.id,
            readingCompanion: reading,
            usesDedicatedCompanion: reading,
            companionSourceId: reading ? source : null,
            createdAt: now,
            updatedAt: now,
            messages: [
              AiConversationMessage(
                text: '来自${name}的问题',
                attachments: [
                  HomeChatAttachment(
                    id: 'illustration',
                    name: '示例图.png',
                    path: photo.path,
                    mimeType: 'image/png',
                    byteLength: photo.lengthSync(),
                    source: 'image',
                  ),
                ],
                isUser: true,
                createdAt: now,
              ),
              AiConversationMessage(
                text: '来自${name}的回答',
                isUser: false,
                createdAt: now,
                agentProcessSummary: '已完成阅读',
              ),
            ],
          ),
        );
      }
    });
    await tester.pumpWidget(const MaterialApp(home: HomePage()));
    await _settle(tester);
    await tester.tap(find.bySemanticsLabel('打开侧边栏').first);
    await _settle(tester);
    final caret = find.bySemanticsLabel('展开共享测试书');
    await tester.ensureVisible(caret);
    await _settle(tester);
    await tester.tap(caret);
    await _settle(tester);
    expect(find.text('主界面记录'), findsOneWidget);
    await tester.ensureVisible(find.text('伴读记录'));
    await _settle(tester);
    await tester.tap(find.text('伴读记录'));
    await _settle(tester);
    await _settle(tester);
    expect(find.text('来自伴读记录的问题'), findsOneWidget);
    expect(find.byType(HomeChatMessageAttachments), findsOneWidget);
    expect(find.text('示例图.png'), findsNothing);
    final field = find.descendant(
      of: find.byType(ReadingCompanionComposer),
      matching: find.byType(TextField),
    );
    await tester.enterText(field, '这条草稿留在伴读');
    await _settle(tester);
    await tester.tap(find.byTooltip('打开侧边栏').hitTestable());
    await _settle(tester);
    expect(find.text('未关联记录'), findsNothing);
    expect(find.text('伴读记录'), findsOneWidget);
    await tester.tap(find.text('主界面记录'));
    await _settle(tester);
    await _settle(tester);
    expect(find.text('来自主界面记录的问题'), findsOneWidget);
    expect(find.text('这条草稿留在伴读'), findsNothing);
    expect(find.byType(HomeChatMessageAttachments), findsOneWidget);
    expect(find.text('来自伴读记录的问题'), findsNothing);
    expect(find.byType(ReadingCompanionComposer), findsOneWidget);
    await tester.tap(find.byTooltip('添加内容'));
    await _settle(tester);
    await tester.tap(find.text('资料').hitTestable());
    await _settle(tester);
    expect(find.text('工作手记'), findsOneWidget);
    await tester.tap(find.text('工作手记'));
    await _settle(tester);
    expect(find.byType(CapabilityInlineTag), findsOneWidget);
    await tester.tap(find.byTooltip('打开侧边栏').hitTestable());
    await _settle(tester);
    await tester.tap(find.text('伴读记录'));
    await _settle(tester);
    await _settle(tester);
    expect(find.text('这条草稿留在伴读'), findsOneWidget);
    expect(find.byType(CapabilityInlineTag), findsNothing);
    await tester.tap(find.byTooltip('打开侧边栏').hitTestable());
    await _settle(tester);
    await tester.tap(find.text('退出伴读').hitTestable());
    await _settle(tester);
    await _settle(tester);
    expect(find.byType(ReadingCompanionComposer), findsNothing);
    expect(find.text('学习空间').hitTestable(), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await _settle(tester);
    await tester.runAsync(() => history.delete({'主界面记录', '伴读记录', '未关联记录'}));
  });

  testWidgets('书籍出处只打开已校验的阅读器版本，保留页码或章节', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: Scaffold()));
    final context = tester.element(find.byType(Scaffold));
    for (final format in ['pdf', 'epub']) {
      final file = File.fromUri(root.uri.resolve('source.$format'));
      final bytes = [1, 2, 3, format.length];
      final hash = sha256.convert(bytes).toString();
      final book = await tester.runAsync(() async {
        final id = await BookLibraryService().saveBook(
          BookRecord(title: '引用 $format'),
        );
        await file.writeAsBytes(bytes);
        await db.insert('book_sources', {
          'book_id': id,
          'format': format,
          'is_primary': 1,
          'file_path': file.path,
          'status': 'ready',
          'display_name': 'source.$format',
          'content_hash': hash,
          'created_at': '2026-12-18',
          'updated_at': '2026-12-18',
        });
        return id;
      });
      final evidence = AgentMaterialEvidence(
        id: 'ref',
        materialId: 'book',
        title: '引用',
        version: hash,
        page: format == 'pdf' ? 33 : null,
        chapterId: format == 'epub' ? 'chapter-2' : null,
      );
      final record = AiConversationRecord.empty(bookId: book!);
      final opened = <(int, int?, String?)>[];
      Future<void> open() async {
        await tester.runAsync(
          () => openAgentMaterialEvidence(
            context,
            evidence,
            record,
            openLibrarySource: (source, citation) async {
              opened.add((source.bookId, citation?.page, citation?.chapterId));
            },
          ),
        );
      }

      await open();
      expect(opened, [(book, evidence.page, evidence.chapterId)]);
      expect(Navigator.of(context).canPop(), isFalse);
      await tester.runAsync(() => file.writeAsBytes([9, 9, 9]));
      await open();
      expect(opened, hasLength(1));
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });

  test('单本查询与任务列表都能取到 PDF 和 EPUB 的封面来源', () async {
    final library = BookLibraryService();
    for (final ext in ['pdf', 'epub']) {
      final id = await library.saveBook(BookRecord(title: '阅读任务 $ext'));
      final path = '/fixture/book.$ext';
      await db.insert('book_sources', {
        'book_id': id,
        'format': ext,
        'is_primary': 1,
        'file_path': path,
        'display_name': 'book.$ext',
        'content_hash': ext,
        'created_at': '2026-12-13',
        'updated_at': '2026-12-13',
      });
      final list = await library.listBooks();
      expect(list.singleWhere((b) => b.book.id == id).coverSourcePath, path);
      expect((await library.getBookLibraryItem(id))?.coverSourcePath, path);
    }
  });

  testWidgets('白底缩略图的描边实际绘制在图片上层，原图保持白色', (tester) async {
    final file = (await tester.runAsync(() => _whiteImage(root)))!;
    tester.view.physicalSize = const Size(460, 170);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        home: Scaffold(
          backgroundColor: Colors.white,
          body: RepaintBoundary(
            key: _canvas,
            child: ColoredBox(
              color: Colors.white,
              child: Center(
                child: HomeChatMessageAttachments(
                  attachments: [
                    for (var i = 0; i < 3; i++)
                      HomeChatAttachment(
                        id: 'shot-$i',
                        name: 'shot-$i.png',
                        path: file.path,
                        mimeType: 'image/png',
                        byteLength: file.lengthSync(),
                        source: 'image',
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await _settle(tester);
    final frames = find.byType(OutlinedMedia);
    expect(frames, findsNWidgets(3));
    final origins = [
      for (var i = 0; i < 3; i++) tester.getTopLeft(frames.at(i)),
    ];
    final render = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(_canvas),
    );
    await tester.runAsync(() async {
      final image = await render.toImage();
      final bytes = (await image.toByteData())!;
      for (final origin in origins) {
        final offset =
            ((origin.dy.toInt() + 52) * image.width + origin.dx.toInt()) * 4;
        expect(bytes.getUint32(offset), 0xA0A9B2FF);
        expect(bytes.getUint32(offset + 4), 0xFFFFFFFF);
      }
      image.dispose();
    });
  });
}
