import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xiaoqi_app/features/ai_study_annotation/data/ai_conversation_history.dart';
import 'package:xiaoqi_app/features/capabilities/data/capability_models.dart';
import 'package:xiaoqi_app/features/capabilities/data/capability_store.dart';
import 'package:xiaoqi_app/features/capabilities/presentation/capability_tag_text_controller.dart';
import 'package:xiaoqi_app/services/book_library_service.dart';
import 'package:xiaoqi_app/services/home_chat_model_preferences.dart';
import 'package:xiaoqi_app/widgets/home_chat_model_selector.dart';
import 'package:xiaoqi_app/widgets/reading_companion.dart';
import 'package:xiaoqi_app/widgets/reading_companion_composer.dart';

void main() {
  testWidgets('open companion menu refreshes only the signed-in account', (
    tester,
  ) async {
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

    final controller = TextEditingController();
    final focus = FocusNode();
    addTearDown(controller.dispose);
    addTearDown(focus.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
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
            onInstallSkills: () {},
            onInstallPlugins: () {},
            onManageMcp: () {},
            signedIn: true,
          ),
        ),
      ),
    );
    await tester.tap(find.byTooltip('添加内容'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('技能 / 插件'));
    await tester.pumpAndSettle();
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
    expect(find.text('其他账号技能'), findsNothing);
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
              onInstallSkills: () {},
              onInstallPlugins: () {},
              onManageMcp: () {},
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
    const action = {'type': 'action', 'id': 'create-image', 'name': '创建图像'};
    controller.setMessage('', action, isExplicit: false);
    await tester.pump();
    expect(canSend(), isFalse);

    controller.clearCapabilities();
    controller.insertCapability(action);
    await tester.pump();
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
              onInstallSkills: () {},
              onInstallPlugins: () {},
              onManageMcp: () {},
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
    expect(find.byType(HomeChatModelMenuSurface), findsOneWidget);
    expect(find.byType(HomeChatReasoningPicker), findsOneWidget);
    expect(find.byType(HomeChatModelPickerPanel), findsNothing);
    expect(find.text('中'), findsNothing);

    await tester.tap(find.text('最高'));
    await tester.pumpAndSettle();
    expect(selection.model, HomeChatModelOption.deepSeek);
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
          messages: conversation.messages,
          conversation: conversation,
          streamingReply: const AlwaysStoppedAnimation(''),
          composerBuilder: (history) => history,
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
            widget.textSpan?.toPlainText(includePlaceholders: false) == '创建技能',
      ),
      findsOneWidget,
    );
    expect(find.bySemanticsLabel(RegExp('创建技能，技能')), findsOneWidget);
    expect(find.text('继续上一问'), findsOneWidget);
    expect(find.text('继续旧版任务'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('companion places live and saved processes with their answers', (
    tester,
  ) async {
    final library = BookLibraryService();
    final companion = GlobalKey<ReadingCompanionState>();
    final streamingReply = ValueNotifier('');
    addTearDown(streamingReply.dispose);
    final question = AiConversationMessage(
      text: '读到哪里了？',
      isUser: true,
      createdAt: DateTime(2026),
    );
    final answer = AiConversationMessage(
      text: '读到第三章',
      isUser: false,
      createdAt: DateTime(2026),
      isIncomplete: true,
      agentProcessSummary: '上次阅读已停止',
    );

    Future<void> showDiscussion({bool active = false, String? continuingId}) =>
        tester.pumpWidget(
          MaterialApp(
            home: ReadingCompanion(
              key: companion,
              bookId: null,
              library: library,
              messages: [question, answer],
              streamingReply: streamingReply,
              liveAgentProcess: active ? const Text('正在阅读') : null,
              continuingReplyId: continuingId,
              savedAgentProcessBuilder: (message) =>
                  Text(message.agentProcessSummary!),
              composerBuilder: (history) => history,
              onPassageOpened: (_) {},
            ),
          ),
        );

    await showDiscussion();
    companion.currentState!.openHistoryChat();
    await tester.pumpAndSettle();
    expect(find.text('上次阅读已停止'), findsOneWidget);

    await showDiscussion(active: true);
    expect(find.text('正在阅读'), findsOneWidget);
    expect(find.text('上次阅读已停止'), findsOneWidget);

    await showDiscussion(active: true, continuingId: answer.id);
    expect(find.text('正在阅读'), findsOneWidget);
    expect(find.text('上次阅读已停止'), findsNothing);
    streamingReply.value = '第三章，接着是第四章。';
    await tester.pump();
    expect(find.text('读到第三章，接着是第四章。', findRichText: true), findsOneWidget);
    expect(find.text('第三章，接着是第四章。', findRichText: true), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  test('saved reasoning values resolve to real provider modes', () {
    expect(
      HomeChatReasoningLevelLabel.parse('medium'),
      HomeChatReasoningLevel.high,
    );
    expect(
      HomeChatModelSelection.initial
          .withModel(HomeChatModelOption.mimo)
          .reasoningLevel,
      HomeChatReasoningLevel.enabled,
    );
    expect(
      HomeChatModelOption.mimo.normalize(HomeChatReasoningLevel.low),
      HomeChatReasoningLevel.enabled,
    );
    expect(HomeChatModelOption.mimo.reasoningLevels, [
      HomeChatReasoningLevel.none,
      HomeChatReasoningLevel.enabled,
    ]);
  });

  testWidgets('home model menu exposes the selected provider controls', (
    tester,
  ) async {
    var selection = HomeChatModelSelection.initial;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => Align(
              alignment: Alignment.bottomRight,
              child: SizedBox.square(
                dimension: 48,
                child: HomeChatModelSelector(
                  selection: selection,
                  onChanged: (value) => setState(() => selection = value),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    expect(find.text(HomeChatModelOption.deepSeek.name), findsNothing);
    await tester.tap(find.byType(HomeChatModelSelector));
    await tester.pumpAndSettle();
    expect(find.byType(HomeChatModelMenuSurface), findsOneWidget);
    expect(find.text('最高'), findsOneWidget);

    await tester.tap(find.text(HomeChatModelOption.mimo.name));
    await tester.pumpAndSettle();
    expect(find.text('最高'), findsNothing);
    expect(find.text('开启'), findsOneWidget);
    await tester.tap(find.text('关闭'));
    expect(selection.model, HomeChatModelOption.mimo);
    expect(selection.reasoningLevel, HomeChatReasoningLevel.none);
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
