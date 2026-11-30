import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xiaoqi_app/features/capabilities/data/capability_models.dart';
import 'package:xiaoqi_app/features/capabilities/presentation/capability_inline_label.dart';
import 'package:xiaoqi_app/features/capabilities/presentation/capability_tag_text_controller.dart';
import 'package:xiaoqi_app/features/capabilities/presentation/created_skill_reply.dart';

void main() {
  test('submitted labels preserve display names and mixed composer order', () {
    final controller = CapabilityTagTextController()..text = '  原话🙂\n ';
    addTearDown(controller.dispose);
    controller.insertCapability({
      'id': 'documents',
      'type': 'mcp',
      'name': 'internal-id',
      'display_name': '项目文档',
    });
    controller.insertCapability({
      'id': 'meeting',
      'type': 'skill',
      'name': 'meeting',
      'display_name': '站会整理',
    });

    expect(controller.messageText, '  原话🙂\n ');
    expect(
      CapabilityTagTextController.submittedLabels(
        controller.messageText,
        controller.messageMetadata(),
      ),
      ['项目文档', '站会整理'],
    );
  });

  test('old local capability records retain their enabled default', () {
    final record = CapabilityRecord.fromJson({
      'id': 'existing',
      'kind': 'skill',
      'name': '已有技能',
      'description': '保留',
      'current_version_id': 'v1',
      'versions': [
        {
          'id': 'v1',
          'content': 'original',
          'files': {'references/note.md': 'saved'},
        },
      ],
    });
    final restored = CapabilityRecord.fromJson(
      record.copyWith(showInMenu: false).toJson(),
    );
    expect(restored.origin, 'local');
    expect(restored.enabled, isTrue);
    expect(restored.currentVersion!.content, 'original');
    expect(restored.currentVersion!.files['references/note.md'], 'saved');
  });

  test(
    'server installation provenance and component checks survive cache updates',
    () {
      final record = CapabilityRecord.fromJson({
        'id': 'imported',
        'kind': 'plugin',
        'origin': 'github',
        'enabled': false,
        'source': {'commit': 'fixed-sha'},
        'compatibility': {
          'status': 'partial',
          'warnings': ['MCP 暂不支持'],
        },
        'cloud_revision': 7,
      });
      final restored = CapabilityRecord.fromJson(
        record.copyWith(showInMenu: false).toJson(),
      );
      expect(restored.origin, 'github');
      expect(restored.enabled, isFalse);
      expect(restored.source, record.source);
      expect(restored.compatibility, record.compatibility);
      expect(restored.cloudRevision, 7);
    },
  );

  Map<String, Object?> selection(String id, {String type = 'skill'}) => {
    'id': id,
    'type': type,
    'name': id,
    'version_id': 'version-$id',
  };

  test(
    'new drafts drop official retired tags but retain private selections',
    () {
      final publication = sha256.convert(
        utf8.encode('_official-curated/book-to-skill'),
      );
      final retired = selection('market-$publication');
      final privateCopy = selection('book-to-skill');
      final controller = CapabilityTagTextController();
      addTearDown(controller.dispose);
      controller.setMessage('请整理材料', {
        ...retired,
        'selected_capabilities': [retired, privateCopy],
      });
      expect(controller.messageText, '请整理材料');
      expect(controller.messageMetadata()?['id'], privateCopy['id']);
      expect(controller.messageMetadata()?['selected_capabilities'], isNull);
      controller.insertCapability(retired);
      expect(controller.messageMetadata()?['id'], privateCopy['id']);
      expect(
        CapabilityTagTextController.availableMetadata('', retired),
        isNull,
      );
    },
  );

  const created = {
    'task_id': 'creation-task',
    'id': 'exam-skill',
    'version_id': 'v1',
    'display_name': '考前笔记',
    'description': '从讲义中提取考点、易错点和自测题。',
    'prompt_example': '把这份讲义整理成考前笔记。',
    'artifact_ids': ['package-file'],
    'status': 'enabled',
  };

  test('a saved skill receipt is task-bound and hides only package files', () {
    expect(CreatedSkillReceipt.fromPayload(created, taskId: 'other'), isNull);
    expect(
      CreatedSkillReceipt.fromPayload({...created, 'status': 'draft'}),
      isNull,
    );
    final receipt = CreatedSkillReceipt.fromPayload(
      created,
      taskId: 'creation-task',
    )!;
    expect(receipt.toMessageMetadata()['created_skill'], created);
    expect(
      CreatedSkillReceipt.fromTaskArtifactMetadata([
        {'task_id': 'other', 'created_skill': created},
        {'task_id': 'creation-task', 'created_skill': created},
      ], taskId: 'creation-task')?.id,
      receipt.id,
    );
    expect(
      CreatedSkillReceipt.fromTaskArtifactMetadata([
        {'task_id': 'other', 'created_skill': created},
      ], taskId: 'creation-task'),
      isNull,
    );
    expect(
      receipt.visibleArtifacts([
        {'id': 'package-file'},
        {'id': 'user-file'},
      ]),
      [
        {'id': 'user-file'},
      ],
    );
  });

  testWidgets('created skill label is clickable in the ordinary reply', (
    tester,
  ) async {
    final receipt = CreatedSkillReceipt.fromPayload(created)!;
    var taps = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CreatedSkillReply(receipt: receipt, onUse: () => taps++),
        ),
      ),
    );
    expect(find.byType(Card), findsNothing);
    await tester.tap(find.byType(InstalledCapabilityInlineLabel));
    expect(taps, 1);
  });

  test('skill examples preserve selected draft text and earlier tags', () {
    final controller = CapabilityTagTextController()..text = '原草稿';
    addTearDown(controller.dispose);
    controller.insertCapability(selection('reader'));
    controller.selection = const TextSelection(baseOffset: 1, extentOffset: 3);
    const prompt = '把这份讲义整理成考前笔记。';
    expect(
      controller.appendCapabilityExample(selection('exam'), prompt),
      isTrue,
    );
    expect(controller.messageText, '原草稿\n\n $prompt');
    expect(controller.messageMetadata()!['selected_capabilities'], [
      selection('reader'),
      selection('exam'),
    ]);
    expect(
      controller.appendCapabilityExample(selection('exam'), prompt),
      isTrue,
    );
    expect(controller.messageText, '原草稿\n\n $prompt');
  });

  test('skill and plugin selections retain their pinned versions', () {
    final controller = CapabilityTagTextController()..text = '请处理材料';
    addTearDown(controller.dispose);
    controller.insertCapability(selection('reader'));
    controller.insertCapability(selection('writer', type: 'plugin'));
    final metadata = controller.messageMetadata()!;
    expect(metadata['selected_capabilities'], [
      selection('reader'),
      selection('writer', type: 'plugin'),
    ]);
    expect(controller.messageText, '请处理材料');
    final restored = CapabilityTagTextController();
    addTearDown(restored.dispose);
    restored.setMessage(controller.messageText, metadata);
    expect(restored.messageMetadata(), metadata);
    restored.clearCapabilities();
    expect(restored.messageMetadata(), isNull);
    expect(restored.messageText, '请处理材料');
  });

  test(
    'sent capability can be cleared while a failed message remains editable',
    () {
      final controller = CapabilityTagTextController()..text = '请用技能处理材料';
      addTearDown(controller.dispose);
      controller.insertCapability(selection('reader'));

      final sentText = controller.messageText;
      controller.setMessage(sentText, null, isExplicit: false);

      expect(controller.messageText, sentText);
      expect(controller.messageMetadata(), isNull);
      expect(controller.hasExplicitCapability, isFalse);
    },
  );

  test('MCP connectors coexist with version-pinned skills in one message', () {
    final controller = CapabilityTagTextController()..text = '整理我的资料';
    addTearDown(controller.dispose);
    final reader = selection('reader');
    final github = {'id': 'github', 'type': 'mcp', 'name': 'GitHub'};

    controller.insertCapability(reader);
    controller.insertCapability(github);
    final metadata = controller.messageMetadata()!;

    expect(metadata['selected_capabilities'], [reader]);
    expect(metadata['selected_mcp_connections'], [github]);
    expect(controller.messageText, '整理我的资料');

    final restored = CapabilityTagTextController();
    addTearDown(restored.dispose);
    restored.setMessage(controller.messageText, metadata);
    expect(restored.messageMetadata(), metadata);
  });

  test('reselection updates a version without duplicating it', () {
    final controller = CapabilityTagTextController();
    addTearDown(controller.dispose);
    controller.insertCapability(selection('reader'));
    controller.insertCapability(selection('writer', type: 'plugin'));
    controller.insertCapability({...selection('reader'), 'version_id': 'new'});
    final selections =
        controller.messageMetadata()!['selected_capabilities'] as List;
    expect(selections, hasLength(2));
    expect(selections.last['version_id'], 'new');
    controller.insertCapability({'type': 'action', 'id': 'create-image'});
    expect(controller.messageMetadata()!['selected_capabilities'], isNull);
  });

  test('independent inline positions survive trim, edit and history', () {
    final controller = CapabilityTagTextController()..text = '  用，和。  ';
    addTearDown(controller.dispose);
    controller.selection = const TextSelection.collapsed(offset: 3);
    controller.insertCapability({
      ...selection('book-to-skill'),
      'display_name': '精读批注',
    });
    controller.selection = const TextSelection.collapsed(offset: 6);
    controller.insertCapability({
      ...selection('maps', type: 'plugin'),
      'display_name': '思维导图',
    });
    const marker = CapabilityTagTextController.objectMarker;
    expect(controller.text, '  用${marker}，和${marker}。  ');
    final metadata = controller.messageMetadata()!;
    CapabilityTagTextController.normalizeMessageOffsets(
      metadata,
      controller.messageText,
      '用，和。',
    );
    final agentData = CapabilityTagTextController.executionMetadata(metadata);
    expect(agentData.containsKey('composer_tag_positions'), isFalse);
    expect(agentData['selected_capabilities'], [
      selection('book-to-skill'),
      selection('maps', type: 'plugin'),
    ]);
    controller.setMessage('用，和。', metadata);
    expect(controller.text, '用${marker}，和${marker}。');
    expect(controller.messageMetadata(), metadata);
  });

  test('deleting the first adjacent tag keeps the second selection', () {
    final controller = CapabilityTagTextController();
    addTearDown(controller.dispose);
    controller.insertCapability(selection('first'));
    controller.insertCapability(selection('second'));
    controller.selection = const TextSelection.collapsed(offset: 1);
    controller.value = const TextEditingValue(
      text: CapabilityTagTextController.objectMarker,
      selection: TextSelection.collapsed(offset: 0),
    );
    expect(controller.messageMetadata()?['id'], 'second');
  });

  test('legacy grouped selections reopen together at their saved offset', () {
    final controller = CapabilityTagTextController();
    addTearDown(controller.dispose);
    controller.setMessage('使用', {
      ...selection('writer'),
      'composer_text_offset': 1,
      'selected_capabilities': [selection('reader'), selection('writer')],
    });
    const marker = CapabilityTagTextController.objectMarker;
    expect(controller.text, '使${marker}${marker}用');
    expect(controller.messageMetadata()?['selected_capabilities'], [
      selection('reader'),
      selection('writer'),
    ]);
  });

  testWidgets(
    'composer and sent bubble render distinct names at their body font size',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final controller = CapabilityTagTextController()..text = '处理材料';
      addTearDown(controller.dispose);
      controller.insertCapability({
        ...selection('reader'),
        'display_name': '精读批注',
      });
      controller.insertCapability({
        ...selection('map', type: 'plugin'),
        'display_name': '思维导图',
      });
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                TextField(
                  controller: controller,
                  style: const TextStyle(fontSize: 19),
                ),
                CapabilityMessageText(
                  message: controller.messageText,
                  metadata: controller.messageMetadata(),
                  textStyle: const TextStyle(fontSize: 16),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pump();
      List<TextStyle> labels(String name) => tester
          .widgetList<Text>(
            find.byWidgetPredicate(
              (widget) =>
                  widget is Text &&
                  widget.textSpan?.toPlainText(includePlaceholders: false) ==
                      name,
            ),
          )
          .map((text) => text.style!)
          .toList();
      final skills = labels('精读批注'), plugins = labels('思维导图');
      expect(skills.map((s) => s.fontSize), [19, 16]);
      expect(plugins.map((s) => s.fontSize), [19, 16]);
      expect(skills[0].color, skills[1].color);
      expect(plugins[0].color, plugins[1].color);
      expect(skills[0].color, isNot(plugins[0].color));
    },
  );

  testWidgets('creation actions use colored text-sized inline labels', (
    tester,
  ) async {
    final controller = CapabilityTagTextController()..text = '处理材料';
    addTearDown(controller.dispose);
    for (final (id, name, color) in [
      ('create-skill', '创建技能', const Color(0xFF57338A)),
      ('create-image', '创建图像', const Color(0xFF19498D)),
    ]) {
      controller.clearCapabilities();
      controller.insertCapability({'type': 'action', 'id': id, 'name': name});
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                TextField(
                  controller: controller,
                  style: const TextStyle(fontSize: 19),
                ),
                CapabilityMessageText(
                  message: controller.messageText,
                  metadata: controller.messageMetadata(),
                  textStyle: const TextStyle(fontSize: 16),
                ),
              ],
            ),
          ),
        ),
      );
      expect(
        tester
            .widgetList<CapabilityInlineLabel>(
              find.byWidgetPredicate(
                (widget) =>
                    widget is CapabilityInlineLabel && widget.name == name,
              ),
            )
            .map((label) => (label.style.fontSize, label.color)),
        [(19, color), (16, color)],
      );
      expect(controller.messageMetadata()?['id'], id);
    }
  });

  testWidgets('the new skill draft label still opens the review', (
    tester,
  ) async {
    var reviewOpened = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CapabilityInlineTag(
            data: const {
              'type': 'draft',
              'draft_id': 'draft-example',
              'name': '阅读技能',
            },
            textStyle: const TextStyle(fontSize: 16),
            onTap: () => reviewOpened = true,
          ),
        ),
      ),
    );
    await tester.tap(find.byType(CapabilityInlineLabel));
    expect(reviewOpened, isTrue);
  });

  test('selection cap matches server limit and snapshot retains selection', () {
    final controller = CapabilityTagTextController();
    addTearDown(controller.dispose);
    for (var i = 0; i < 17; i++) {
      controller.insertCapability(selection('skill-$i'));
    }
    expect(
      controller.messageMetadata()!['selected_capabilities'],
      hasLength(16),
    );
    final snapshot = controller.snapshot();
    controller.clearCapabilities();
    controller.restore(snapshot);
    expect(
      controller.messageMetadata()!['selected_capabilities'],
      hasLength(16),
    );
  });
}
