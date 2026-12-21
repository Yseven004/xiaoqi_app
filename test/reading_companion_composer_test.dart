import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xiaoqi_app/features/ai_study_annotation/data/ai_conversation_history.dart';
import 'package:xiaoqi_app/features/capabilities/data/capability_models.dart';
import 'package:xiaoqi_app/features/capabilities/data/capability_store.dart';
import 'package:xiaoqi_app/features/capabilities/presentation/capability_tag_text_controller.dart';
import 'package:xiaoqi_app/services/book_library_service.dart';
import 'package:xiaoqi_app/features/ai_study_annotation/domain/chat_message_presentation.dart';
import 'package:xiaoqi_app/features/ai_study_annotation/domain/ai_chat_process.dart';
import 'package:xiaoqi_app/services/home_chat_model_preferences.dart';
import 'package:xiaoqi_app/widgets/home_chat_model_selector.dart';
import 'package:xiaoqi_app/models/agent_material_evidence.dart';
import 'package:xiaoqi_app/models/reading_companion_evidence.dart';
import 'package:xiaoqi_app/widgets/reading_companion_sources.dart';
import 'package:xiaoqi_app/widgets/reading_companion.dart';
import 'package:xiaoqi_app/widgets/reading_companion_composer.dart';

void main() {
  test('书内出处按版本和页码去重，其他资料同页码不影响原文定位', () {
    final evidence = ReadingCompanionEvidence.fromJson({
      'source_version': 'a' * 64,
      'page': 12,
      'presentation': 'a2ui',
    })!;
    AgentMaterialEvidence material(String version) => AgentMaterialEvidence(
      id: 'excerpt',
      materialId: 'book',
      title: '书籍',
      version: version,
      page: 12,
    );
    const reply = '参考[第 12 页](pi-source:excerpt)';
    final repeated = companionReplyCitations(
      reply,
      [material('a' * 64)],
      [evidence],
    );
    expect(repeated.markdown, reply);
    expect(repeated.readingTargets, isEmpty);
    final mixed = companionReplyCitations(
      reply,
      [material('b' * 64)],
      [evidence, evidence],
    );
    expect(mixed.readingTargets.values.single, same(evidence));
    expect(mixed.markdown, startsWith(reply));
    expect(mixed.markdown, contains(mixed.readingTargets.keys.single));
    expect(mixed.materials.length, 2);
    final alone = companionReplyCitations('', const [], [evidence]);
    expect(alone.markdown, startsWith('出处 '));
  });

  testWidgets('open companion menu refreshes only the signed-in account', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 1280);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    const owner = 'reader@example.com';
    const importedIcon = 'assets/icons/extension_market/catalog/notes.png';
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({
      'xiaoqi.capabilities.device_token.v1': 'test-token',
      'xiaoqi.auth.method.v1': 'email',
      'xiaoqi.auth.email.v1': owner,
    });
    addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));
    addTearDown(() => SharedPreferences.setMockInitialValues({}));
    final store = CapabilityStore.instance;
    Future<CapabilityRecord> save(String id, String title, String email) =>
        store.commitDraft(
          CapabilityDraft(
            id: id,
            name: id,
            description: 'Read',
            content: 'Instructions',
            updatedAt: DateTime(2026),
            cloudOwnerEmail: email,
            presentation: {'title': title, 'icon_asset': importedIcon},
          ),
        );
    final ready = await save('ready', '我的已同步技能', owner);
    final pending = await save('pending', '我的新技能', owner);
    final other = await save('other', '其他账号技能', 'other@example.com');
    await store.applyRemote(ready.copyWith(cloudRevision: 1));
    await store.applyRemote(other.copyWith(cloudRevision: 1));
    // Imported skills are opt-in. Visibility must not bypass ownership or sync.
    await store.cacheMenuOverrides(owner, {
      for (final record in [ready, pending, other]) 'cap:${record.id}',
    });

    final controller = TextEditingController();
    final focus = FocusNode();
    addTearDown(controller.dispose);
    addTearDown(focus.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          appBar: AppBar(toolbarHeight: 76),
          body: ReadingCompanionComposer(
            controller: controller,
            focusNode: focus,
            reasoningSelection: HomeChatModelSelection.initial,
            onReasoningChanged: (_) {},
            onSend: () {},
            onStop: () {},
            onAddAttachment: (_) {},
            onDrawingSelected: () {},
            onCapabilitySelected: (_) {},
            onOpenMarket: () {},
            onSaveReviewDraft: (_) async {},
            onReviseReviewDraft: (_) async {},
            onDismissReviewDraft: () {},
            onDeleteReviewDraft: (_) async {},
            signedIn: true,
          ),
        ),
      ),
    );
    expect(find.text('工具'), findsNothing);
    expect(find.text('资料'), findsNothing);
    await tester.tap(find.byTooltip('添加内容'));
    await tester.pumpAndSettle();
    expect(find.text('资料'), findsOneWidget);
    await tester.tap(find.text('工具'));
    await tester.pumpAndSettle();
    expect(find.text('快捷操作'), findsOneWidget);
    final handle = find.byKey(const ValueKey('composer-menu-handle'));
    final panel = find.byKey(const ValueKey('home-composer-capability-panel'));
    final before = tester.getRect(panel);
    await tester.drag(handle, const Offset(0, -1500));
    await tester.pumpAndSettle();
    expect(tester.getRect(panel).top, 76 + 8);
    expect(tester.getRect(panel).bottom, before.bottom);
    expect(find.text('我的已同步技能'), findsOneWidget);
    expect(find.image(const AssetImage(importedIcon)), findsOneWidget);
    expect(find.text('我的新技能'), findsNothing);
    expect(find.text('其他账号技能'), findsNothing);

    await store.applyCapabilitySyncResult(
      pending,
      synced: pending.copyWith(cloudRevision: 1),
    );
    await tester.pumpAndSettle();
    expect(find.text('我的新技能'), findsOneWidget);
    expect(tester.widget<Text>(find.text('我的新技能')).style?.fontSize, 15.5);
    expect(tester.getSize(find.byKey(const ValueKey('pending'))).height, 48);
    tester.view.physicalSize = const Size(360, 804);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('我的新技能'),
      80,
      scrollable: find.descendant(
        of: find.byKey(const ValueKey('home-composer-capability-panel')),
        matching: find.byWidgetPredicate(
          (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(find.text('我的新技能')).style?.fontSize, 13);
    expect(tester.getSize(find.byKey(const ValueKey('pending'))).height, 40);
    expect(
      tester.getSize(find.image(const AssetImage(importedIcon)).first),
      const Size.square(24),
    );
    expect(
      tester.getTopLeft(find.text('Read').first).dx,
      greaterThan(tester.getTopLeft(find.text('我的新技能')).dx),
    );
    expect(tester.widget<Text>(find.text('添加工具')).style?.fontSize, 13.5);
    await tester.tap(find.byTooltip('返回上一级'));
    await tester.pumpAndSettle();
    expect(find.text('资料'), findsOneWidget);
    expect(find.text('其他账号技能'), findsNothing);
    await tester.tap(find.text('资料'));
    await tester.pumpAndSettle();
    expect(handle, findsOneWidget);
    final source = tester.getRect(panel);
    await tester.drag(handle, const Offset(0, -900));
    await tester.pumpAndSettle();
    expect(tester.getRect(panel).top, 76 + 8);
    expect(tester.getRect(panel).bottom, source.bottom);
    await tester.tap(find.byTooltip('返回上一级'));
    await tester.pumpAndSettle();
    expect(find.text('工具'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('an explicitly selected capability can be sent without text', (
    tester,
  ) async {
    final controller = CapabilityTagTextController();
    final focusNode = FocusNode();
    final sendingEnabled = ValueNotifier(true);
    addTearDown(controller.dispose);
    addTearDown(focusNode.dispose);
    addTearDown(sendingEnabled.dispose);
    var sends = 0;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ValueListenableBuilder<bool>(
            valueListenable: sendingEnabled,
            builder: (context, enabled, _) => ReadingCompanionComposer(
              controller: controller,
              focusNode: focusNode,
              reasoningSelection: HomeChatModelSelection.initial,
              onReasoningChanged: (_) {},
              onSend: () => sends++,
              onStop: () {},
              onAddAttachment: (_) {},
              onDrawingSelected: () {},
              onCapabilitySelected: controller.insertCapability,
              onOpenMarket: () {},
              onSaveReviewDraft: (_) async {},
              onReviseReviewDraft: (_) async {},
              onDismissReviewDraft: () {},
              onDeleteReviewDraft: (_) async {},
              signedIn: true,
              sendingEnabled: enabled,
            ),
          ),
        ),
      ),
    );

    final sendButton = find.byWidgetPredicate(
      (widget) => widget is IconButton && widget.tooltip == '发送',
    );
    bool canSend() => tester.widget<IconButton>(sendButton).onPressed != null;

    expect(canSend(), isFalse);
    const action = {
      'type': 'builtin_skill',
      'id': 'conversation-notes',
      'name': '超级笔记',
    };
    controller.setMessage('', action, isExplicit: false);
    await tester.pump();
    expect(canSend(), isFalse);

    controller.clearCapabilities();
    controller.insertCapability(action);
    await tester.pumpAndSettle();
    expect(find.text('图文笔记模板'), findsOneWidget);
    await tester.tap(find.text('手绘图解'));
    await tester.pumpAndSettle();
    expect(find.text('图文笔记模板'), findsNothing);
    expect(controller.noteTemplate?.name, 'diagram');
    expect(controller.messageText, isEmpty);
    expect(canSend(), isTrue);
    await tester.tap(sendButton);
    expect(sends, 1);

    sendingEnabled.value = false;
    await tester.pump();
    expect(canSend(), isFalse);

    sendingEnabled.value = true;
    controller.clearCapabilities();
    await tester.pump();
    expect(canSend(), isFalse);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final width in [360.0, 800.0]) {
    testWidgets('伴读输入框原位展开，收键盘保留草稿，暗色文件可见 $width', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width, 804);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetViewInsets);
      final controller = TextEditingController();
      final focusNode = FocusNode();
      addTearDown(controller.dispose);
      addTearDown(focusNode.dispose);
      var selection = HomeChatModelSelection.initial;

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: Scaffold(
            resizeToAvoidBottomInset: false,
            body: StatefulBuilder(
              builder: (context, setState) => ReadingCompanionComposer(
                controller: controller,
                focusNode: focusNode,
                reasoningSelection: selection,
                onReasoningChanged: (value) =>
                    setState(() => selection = selection.withReasoning(value)),
                onVoiceLongPressStart: () {},
                onVoiceLongPressEnd: () {},
                onSend: () {},
                onStop: () {},
                onAddAttachment: (_) {},
                onDrawingSelected: () {},
                onCapabilitySelected: (_) {},
                onOpenMarket: () {},
                onSaveReviewDraft: (_) async {},
                onReviseReviewDraft: (_) async {},
                onDismissReviewDraft: () {},
                onDeleteReviewDraft: (_) async {},
                signedIn: true,
              ),
            ),
          ),
        ),
      );

      final input = find.byType(TextField);
      final add = find.byTooltip('添加内容');
      final editable = tester.state<EditableTextState>(
        find.byType(EditableText),
      );
      double gap() => tester.getCenter(add).dy - tester.getCenter(input).dy;
      expect(gap().abs(), lessThan(2));
      await tester.tap(input);
      await tester.pumpAndSettle();
      expect(focusNode.hasFocus, isTrue);
      expect(gap(), greaterThan(32));
      tester.view.viewInsets = const FakeViewPadding(bottom: 280);
      await tester.pumpAndSettle();
      await tester.enterText(input, '翻到下一章');
      final caret = controller.selection;
      tester.view.resetViewInsets();
      await tester.pumpAndSettle();
      expect(gap().abs(), lessThan(2));
      expect(focusNode.hasFocus, isTrue);
      expect(controller.text, '翻到下一章');
      expect(controller.selection, caret);
      expect(
        tester.state<EditableTextState>(find.byType(EditableText)),
        same(editable),
      );

      await tester.tap(input);
      await tester.pumpAndSettle();
      expect(gap(), greaterThan(32));
      tester.view.viewInsets = const FakeViewPadding(bottom: 280);
      await tester.enterText(input, '');
      await tester.pumpAndSettle();
      tester.view.resetViewInsets();
      await tester.pumpAndSettle();
      expect(focusNode.hasFocus, isFalse);
      expect(gap().abs(), lessThan(2));
      await tester.tap(input);
      await tester.pumpAndSettle();
      await tester.tap(add);
      await tester.pumpAndSettle();
      expect(focusNode.hasFocus, isFalse);
      expect(find.text('文件'), findsOneWidget);
      final file = find.byIcon(PhosphorIconsRegular.paperclip);
      expect(file, findsOneWidget);
      expect(
        IconTheme.of(tester.element(file)).color!.computeLuminance(),
        greaterThan(.45),
      );
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('companion changes reasoning without changing model or draft', (
    tester,
  ) async {
    final controller = TextEditingController();
    final focusNode = FocusNode();
    addTearDown(controller.dispose);
    addTearDown(focusNode.dispose);
    var selection = HomeChatModelSelection.initial;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => ReadingCompanionComposer(
              controller: controller,
              focusNode: focusNode,
              reasoningSelection: selection,
              onReasoningChanged: (value) =>
                  setState(() => selection = selection.withReasoning(value)),
              onSend: () {},
              onStop: () {},
              onAddAttachment: (_) {},
              onDrawingSelected: () {},
              onCapabilitySelected: (_) {},
              onOpenMarket: () {},
              onSaveReviewDraft: (_) async {},
              onReviseReviewDraft: (_) async {},
              onDismissReviewDraft: () {},
              onDeleteReviewDraft: (_) async {},
              signedIn: true,
            ),
          ),
        ),
      ),
    );

    await tester.enterText(find.byType(TextField), '继续读');
    await tester.tap(find.byTooltip('思考强度 高'));
    await tester.pumpAndSettle();
    expect(focusNode.hasFocus, isFalse);
    expect(controller.text, '继续读');
    expect(find.byType(HomeChatReasoningMenu), findsOneWidget);
    final menu = find.byType(HomeChatReasoningMenu);
    expect(tester.getSize(menu).width, 320);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 804);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpAndSettle();
    expect(tester.getSize(menu), const Size(240, 75));
    expect(tester.getCenter(menu).dx, 180);
    expect(find.text('模型'), findsNothing);
    expect(find.text('中'), findsNothing);

    await tester.tap(find.text('最高'));
    await tester.pumpAndSettle();
    expect(selection.modelId, 'deepseek-flash');
    expect(selection.reasoningLevel, HomeChatReasoningLevel.max);
    expect(find.byTooltip('思考强度 最高'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('companion bubbles show only explicitly sent capability tags', (
    tester,
  ) async {
    final companion = GlobalKey<ReadingCompanionState>();
    final now = DateTime(2026);
    const selectedSkill = {
      'type': 'skill',
      'id': 'reading-outline',
      'name': 'outline',
      'display_name': '章节提纲',
      'composer_text_offset': 0,
    };
    const legacyAction = {
      'type': 'action',
      'id': 'create-skill',
      'name': '创建技能',
    };
    final conversation = AiConversationRecord(
      id: 'companion-capability-tags',
      title: '伴读问答',
      createdAt: now,
      updatedAt: now,
      messages: [
        AiConversationMessage(
          text: '',
          displayText: '',
          isUser: true,
          createdAt: now,
          capabilityMetadata: selectedSkill,
          capabilityTagOrigin: 'explicit',
        ),
        AiConversationMessage(
          text: '继续上一问',
          isUser: true,
          createdAt: now,
          capabilityMetadata: selectedSkill,
          capabilityTagOrigin: 'inherited',
        ),
        AiConversationMessage(
          text: '用旧版入口',
          isUser: true,
          createdAt: now,
          capabilityMetadata: legacyAction,
        ),
        AiConversationMessage(
          text: '继续旧版任务',
          isUser: true,
          createdAt: now,
          capabilityMetadata: legacyAction,
        ),
      ],
    );

    await tester.pumpWidget(
      MaterialApp(
        home: ReadingCompanion(
          key: companion,
          bookId: null,
          library: BookLibraryService(),
          discussionBuilder: (_, _, _) => Column(
            children: [
              for (final message in conversation.messages)
                Builder(
                  builder: (_) {
                    final item = presentChatMessage(conversation, message);
                    return CapabilityMessageText(
                      message: item.text,
                      metadata: item.capability,
                      textStyle: const TextStyle(),
                    );
                  },
                ),
            ],
          ),
          onPassageOpened: (_) {},
        ),
      ),
    );
    companion.currentState!.openHistoryChat();
    await tester.pumpAndSettle();

    expect(find.byType(CapabilityInlineTag), findsNWidgets(2));
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is CapabilityInlineTag &&
            widget.data['display_name'] == '章节提纲',
      ),
      findsOneWidget,
    );
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is Text &&
            widget.textSpan?.toPlainText(includePlaceholders: false) == '创建工具',
      ),
      findsOneWidget,
    );
    expect(find.bySemanticsLabel(RegExp('创建工具，插件')), findsOneWidget);
    expect(find.text('继续上一问'), findsOneWidget);
    expect(find.text('继续旧版任务'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('阅读模式切换器在手机和平板均按整栏居中，不受左右按钮数量影响', (tester) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    for (final width in [320.0, 360.0, 800.0]) {
      tester.view.physicalSize = Size(width, 1000);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ReadingCompanionToolbar(
              formats: const SizedBox(
                width: 124,
                height: 44,
                child: Center(child: Text('PDF / 电子书')),
              ),
              leading: const [SizedBox.square(dimension: 48)],
              trailing: const [
                SizedBox.square(dimension: 48),
                SizedBox.square(dimension: 48),
              ],
            ),
          ),
        ),
      );
      expect(
        tester.getCenter(find.text('PDF / 电子书')).dx,
        closeTo(width / 2, .1),
      );
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('伴读问答保留历史定位，笔记在侧栏左侧，返回原文关闭问答', (tester) async {
    final key = GlobalKey<ReadingCompanionState>();
    var notes = 0;
    var sidebar = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: ReadingCompanion(
          key: key,
          bookId: null,
          library: BookLibraryService(),
          onPassageOpened: (_) {},
          onOpenNotes: () => notes++,
          onOpenSidebar: () => sidebar++,
          discussionBuilder: (_, messageId, _) => Text(messageId ?? '未定位'),
        ),
      ),
    );
    key.currentState!.openHistoryChat(messageId: 'target');
    await tester.pumpAndSettle();
    expect(find.text('target'), findsOneWidget);
    final note = find.byTooltip('笔记');
    final history = find.byTooltip('打开侧边栏');
    expect(tester.getCenter(note).dx, lessThan(tester.getCenter(history).dx));
    await tester.tap(note);
    await tester.tap(history);
    expect((notes, sidebar), (1, 1));
    await tester.tap(find.text('原文'));
    await tester.pumpAndSettle();
    expect(find.text('target'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('阅读示例沿用问答选段，仅填入可编辑的问题', (tester) async {
    final key = GlobalKey<ReadingCompanionState>();
    final draft = TextEditingController();
    addTearDown(draft.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: ReadingCompanion(
          key: key,
          bookId: null,
          library: BookLibraryService(),
          savedPassageExcerpt: '原文选段内容',
          onPassageOpened: (_) => fail('不应重新选择已有原文'),
          onExampleDraft: (prompt) => draft.text = prompt,
          discussionBuilder: (_, _, _) => TextField(controller: draft),
        ),
      ),
    );
    key.currentState!.openHistoryChat();
    await tester.pumpAndSettle();
    key.currentState!.useReadingExample('这一段如何理解？');
    await tester.pumpAndSettle();
    expect(find.text('这一段如何理解？'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('companion-discussion-quote')),
      findsOneWidget,
    );
    await tester.enterText(find.byType(TextField), '请举个生活里的例子。');
    expect(draft.text, '请举个生活里的例子。');
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('没有选段时阅读示例回到原文，取消后不影响普通问答', (tester) async {
    final key = GlobalKey<ReadingCompanionState>();
    await tester.pumpWidget(
      MaterialApp(
        home: ReadingCompanion(
          key: key,
          bookId: null,
          library: BookLibraryService(),
          onPassageOpened: (_) => fail('没有选段'),
          onExampleDraft: (_) => fail('未选原文时不能写入草稿'),
          discussionBuilder: (_, _, _) => const Text('已有草稿'),
        ),
      ),
    );
    key.currentState!.openHistoryChat();
    await tester.pumpAndSettle();
    key.currentState!.useReadingExample('解释这段。');
    await tester.pumpAndSettle();
    expect(find.text('已有草稿'), findsNothing);
    expect(find.text('长按选择原文，再点「提问」'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(find.text('长按选择原文，再点「提问」'), findsNothing);
    key.currentState!.openHistoryChat();
    await tester.pumpAndSettle();
    expect(find.text('已有草稿'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  test('继续回答去掉已显示的重叠文字，纯文件回复可以写入历史', () {
    expect(
      mergeChatAssistantContinuation('读到第三章', '第三章，接着是第四章。'),
      '读到第三章，接着是第四章。',
    );
    final answer = AiConversationMessage(
      text: '',
      isUser: false,
      createdAt: DateTime(2026),
      outputArtifacts: const [
        {'id': 'chart', 'task_id': 'test', 'name': 'chart.png'},
      ],
    );
    expect(answer.hasAssistantContent, isTrue);
  });

  testWidgets(
    'home uses the companion menu and exposes only three reasoning levels',
    (tester) async {
      var selection = HomeChatModelSelection.initial;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) => Align(
                alignment: Alignment.bottomRight,
                child: SizedBox.square(
                  dimension: 48,
                  child: HomeChatReasoningSelector(
                    selection: selection,
                    onChanged: (value) => setState(() => selection = value),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.byType(HomeChatReasoningSelector));
      await tester.pumpAndSettle();
      expect(find.byType(HomeChatReasoningMenu), findsOneWidget);
      expect(find.text('思考强度'), findsOneWidget);
      expect(find.text('模型'), findsNothing);
      expect(find.textContaining('DeepSeek'), findsNothing);
      expect(find.textContaining('MiMo'), findsNothing);

      for (final level in HomeChatReasoningLevel.values) {
        final option = find.text(level.label);
        expect(option, findsOneWidget);
        await tester.tap(option);
        await tester.pumpAndSettle();
        expect(selection.reasoningLevel, level);
        expect(selection.modelId, 'deepseek-flash');
      }

      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      expect(find.byType(HomeChatReasoningMenu), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
