import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xiaoqi_app/config/release.dart';
import 'package:xiaoqi_app/features/capabilities/data/capability_cloud_sync.dart';
import 'package:xiaoqi_app/features/capabilities/data/capability_models.dart';
import 'package:xiaoqi_app/features/capabilities/data/note_visualization_selection.dart';
import 'package:xiaoqi_app/features/capabilities/presentation/capability_inline_label.dart';
import 'package:xiaoqi_app/features/capabilities/presentation/capability_tag_text_controller.dart';
import 'package:xiaoqi_app/features/capabilities/presentation/composer_quick_action.dart';
import 'package:xiaoqi_app/features/capabilities/presentation/created_skill_reply.dart';
import 'package:xiaoqi_app/features/capabilities/presentation/skill_presentation.dart';

void main() {
  test('浏览器操作保留原身份，隐藏快捷入口不影响内置能力', () {
    const key = 'builtin:$browserOperationId';
    expect(toolMenuVisible(key, {}), isFalse);
    expect(toolMenuVisible(key, {key}), isTrue);
    expect(officialToolEnabled({}, browserOperationId), isTrue);
    final sent = CapabilityTagTextController.executionMetadata({
      'type': 'builtin_skill',
      'id': 'web-screenshot',
      'name': '网页截图',
    });
    expect(sent['id'], browserOperationId);
    expect(sent['name'], '浏览器操作');
  });

  test('聊天标签和执行请求使用同一能力目录，保留独立安装的身份', () {
    for (final entry in builtinAgentCatalog.entries) {
      final label = {'type': 'builtin_skill', 'id': entry.key, 'name': '旧名'};
      expect(CapabilityTagTextController.submittedLabels('', label), [
        entry.value.name,
      ]);
      final sent = CapabilityTagTextController.executionMetadata(label);
      expect(sent['name'], entry.value.name);
      expect(sent['id'], entry.key);
    }
    for (final quick in [
      ComposerQuickAction.createSkill,
      ComposerQuickAction.visualize,
      ComposerQuickAction.superNotes,
    ]) {
      expect(quick.label, builtinAgentCatalog[quick.id]?.name);
    }
    final detail = {
      'type': 'builtin_skill',
      'id': notesDetailId,
      'name': notesDetailName,
    };
    expect(
      CapabilityTagTextController.executionMetadata(detail)['id'],
      superNotesId,
    );
    final personal = {
      ...detail,
      'type': 'plugin',
      'display_name': '私人笔记',
      'version_id': 'v3',
    };
    expect(CapabilityTagTextController.submittedLabels('', personal), ['私人笔记']);
    expect(CapabilityTagTextController.executionMetadata(personal), {
      ...detail,
      'type': 'plugin',
      'version_id': 'v3',
    });
  });

  testWidgets(
    'built-in visualization supersedes old installed packages and keeps its artwork',
    (tester) async {
      FlutterSecureStorage.setMockInitialValues({
        'xiaoqi.capabilities.device_token.v1': 'fixture-token',
        'xiaoqi.auth.method.v1': 'email',
        'xiaoqi.auth.email.v1': 'reader@example.test',
      });
      final installed = {
        'id': 'installed-notes',
        'kind': 'plugin',
        'name': '笔记插件',
        'sync_state': 'synced',
        'local_owner_email': 'reader@example.test',
        'origin': 'market',
        'source': {'curated_capability_id': 'conversation-notes'},
        'current_version_id': 'v3',
        'versions': [
          {
            'id': 'v3',
            'components': [
              {
                'id': 'notes-child',
                'root': 'skills/conversation-notes',
                'type': 'skill',
              },
              {
                'id': 'visual-child',
                'root': 'skills/note-visualize',
                'type': 'skill',
              },
            ],
          },
        ],
      };
      SharedPreferences.setMockInitialValues({
        'xiaoqi_capabilities_v1': jsonEncode([
          {
            ...installed,
            'id': 'another-account',
            'local_owner_email': 'other@example.test',
          },
          {...installed, 'id': 'disabled', 'enabled': false},
          installed,
        ]),
      });
      final settings = <String, bool>{
        'conversation-notes': true,
        noteVisualizationSkillId: true,
      };
      final client = MockClient((request) async {
        if (request.url.path == '/health') {
          return http.Response(
            jsonEncode({
              'release_id': releaseId,
              'api_contract_version': apiContractVersion,
            }),
            200,
          );
        }
        expect(request.method, 'GET');
        expect(request.url.path, '/v1/builtin-skill-settings');
        return http.Response(jsonEncode({'settings': settings}), 200);
      });
      addTearDown(client.close);
      final cloud = CapabilityCloudSync.forTesting(client);
      final selection = await noteVisualizationSelection(cloud: cloud);
      settings['conversation-notes'] = false;
      await expectLater(
        noteVisualizationSelection(cloud: cloud),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains('超级笔记'),
          ),
        ),
      );
      settings['conversation-notes'] = true;
      settings[noteVisualizationSkillId] = false;
      await expectLater(
        noteVisualizationSelection(cloud: cloud),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains('创建可视化'),
          ),
        ),
      );
      settings.clear();
      await expectLater(
        noteVisualizationSelection(cloud: cloud),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains('暂不支持'),
          ),
        ),
      );
      expect(selection, {
        'type': 'builtin_skill',
        'id': 'note-visualize',
        'name': '创建可视化',
      });
      final controller = CapabilityTagTextController()
        ..insertCapability(selection);
      addTearDown(controller.dispose);
      final execution = CapabilityTagTextController.executionMetadata(
        controller.messageMetadata()!,
      );
      expect(execution['id'], 'note-visualize');
      expect(execution.containsKey('version_id'), isFalse);
      expect(execution.containsKey('component_id'), isFalse);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CapabilityMessageText(
              message: '',
              metadata: controller.messageMetadata(),
              textStyle: const TextStyle(),
            ),
          ),
        ),
      );
      final skill = tester.widget<CapabilityInlineLabel>(
        find.byType(CapabilityInlineLabel),
      );
      expect((skill.name, skill.role), ('创建可视化', '技能'));
      final art = tester.widget<SvgPicture>(find.byType(SvgPicture));
      final path = (art.bytesLoader as SvgAssetLoader).assetName;
      expect(path, marketCatalogIconPath(noteVisualizationSkillId));
      expect(path, 'assets/icons/composer-visual.svg');
    },
  );

  testWidgets(
    'a historical tool call keeps its event name when the installed version is missing',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: InstalledCapabilityInlineLabel(
              selection: {
                'type': 'skill',
                'id': 'gone-package',
                'version_id': 'v1',
                'component_id': 'child',
                'name': '已归档技能',
              },
              toolName: '读取文件',
              style: TextStyle(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final label = tester.widget<CapabilityInlineLabel>(
        find.byType(CapabilityInlineLabel),
      );
      expect(label.name, '已归档技能 · 读取文件');
    },
  );

  testWidgets('legacy and current creator references share the Chinese label', (
    tester,
  ) async {
    for (final type in ['action', 'builtin_skill']) {
      final old = {'id': 'create-skill', 'type': type, 'name': 'Create Skill'};
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CapabilityMessageText(
              message: '',
              metadata: old,
              textStyle: const TextStyle(),
            ),
          ),
        ),
      );
      final label = tester.widget<CapabilityInlineLabel>(
        find.byType(CapabilityInlineLabel),
      );
      expect((label.name, label.role), ('创建工具', '插件'));
      expect(
        find.byWidgetPredicate((widget) {
          if (widget is! SvgPicture) return false;
          final loader = widget.bytesLoader;
          return loader is SvgAssetLoader &&
              loader.assetName == marketCatalogIconPath('create-skill');
        }),
        findsOneWidget,
      );
      expect(CapabilityTagTextController.submittedLabels('', old), ['创建工具']);
    }
  });

  testWidgets('personal record IDs cannot claim built-in artwork', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: InstalledCapabilityInlineLabel(
            selection: {
              'type': 'plugin',
              'id': 'reading-companion',
              'name': '我的插件',
            },
            style: TextStyle(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.power_rounded), findsOneWidget);
    expect(
      find.image(AssetImage(marketCatalogIconPath('reading-companion')!)),
      findsNothing,
    );
  });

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

  test('多选保留每个工具的身份，资料不当作工具，专用操作只执行一轮', () {
    const builtins = [
      {'id': superNotesId, 'type': 'builtin_skill', 'name': '超级笔记'},
      {'id': browserOperationId, 'type': 'builtin_skill', 'name': '浏览器操作'},
    ];
    const mcp = {'id': 'library', 'type': 'mcp', 'name': '图书馆'};
    const source = {'id': 'book', 'type': 'source', 'name': '课程资料'};
    const revise = {
      'id': 'revise-skill',
      'type': 'action',
      'name': '修改技能',
      'target_id': 'mine',
    };
    final installed = [
      selection('reader'),
      selection(superNotesId, type: 'plugin'),
    ];
    final items = [...builtins, ...installed, mcp, source, revise];
    for (final order in [
      items,
      items.reversed.toList(),
      [...items.skip(1), items.first],
    ]) {
      final controller = CapabilityTagTextController()
        ..text = '查好教材后做笔记，再画一张示意图';
      addTearDown(controller.dispose);
      for (final item in order) {
        expect(controller.insertCapability(item), isTrue);
      }
      final text = controller.messageText;
      final data = controller.messageMetadata()!;
      expect(
        CapabilityTagTextController.submittedLabels(text, data),
        order.map((m) => m['name']),
      );
      final snapshot = controller.snapshot();
      final restored = CapabilityTagTextController()..setMessage(text, data);
      addTearDown(restored.dispose);
      expect(restored.messageMetadata(), data);
      final sent = CapabilityTagTextController.executionMetadata(data);
      final wire = capabilityRequestFields(sent);
      expect(wire['selected_capabilities'], unorderedEquals(installed));
      expect(wire['selected_mcp_connections'], [mcp]);
      expect(
        selectedTools(sent).map(selectedBuiltinId).whereType<String>(),
        unorderedEquals([superNotesId, browserOperationId]),
      );
      expect(selectedSkillWorkflow(sent)?['target_id'], 'mine');
      expect(jsonEncode(wire), isNot(contains('课程资料')));
      expect(
        composerCapabilityScope(data, explicit: true, whenUnselected: 'clear'),
        'replace',
      );
      final next = followUpSelection(sent);
      expect(selectedAction(next, 'revise-skill'), isNull);
      expect(
        selectedTools(next).map((m) => m['id']),
        unorderedEquals([
          superNotesId,
          browserOperationId,
          'reader',
          superNotesId,
          'library',
        ]),
      );
      controller.clearSentMessage(keepSources: true);
      expect(controller.messageMetadata()?['type'], 'source');
      controller.restore(snapshot);
      expect(controller.messageMetadata(), data);
      controller.clearSentMessage(keepSources: false);
      expect(controller.text, isEmpty);
      expect(controller.messageMetadata(), isNull);
    }
  });

  test('重复选择同一个内置技能只移动自己的标签，逐项删除不影响其他工具', () {
    final controller = CapabilityTagTextController();
    addTearDown(controller.dispose);
    for (final id in [
      superNotesId,
      browserOperationId,
      noteVisualizationSkillId,
      notesDetailId,
    ]) {
      controller.insertCapability({
        'id': id,
        'type': 'builtin_skill',
        'name': '旧名',
      });
    }
    List<String> labels() => CapabilityTagTextController.submittedLabels(
      controller.messageText,
      controller.messageMetadata(),
    ).toList();
    expect(labels(), ['浏览器操作', '创建可视化', '超级笔记']);
    controller.value = TextEditingValue(
      text: controller.text.replaceRange(1, 2, ''),
      selection: const TextSelection.collapsed(offset: 1),
    );
    expect(labels(), ['浏览器操作', '超级笔记']);
    expect(controller.messageText, isEmpty);
  });

  test(
    'sibling skills keep separate identities and a whole-plugin selection replaces them',
    () {
      final controller = CapabilityTagTextController();
      addTearDown(controller.dispose);
      final parent = selection('notes', type: 'plugin');
      final reader = {...parent, 'component_id': 'reader'};
      final visual = {...parent, 'component_id': 'diagram'};
      controller.insertCapability(reader);
      controller.insertCapability(visual);
      expect(controller.messageMetadata()?['selected_capabilities'], [
        reader,
        visual,
      ]);
      controller.insertCapability(parent);
      expect(controller.messageMetadata()?['component_id'], isNull);
      expect(controller.messageMetadata()?['selected_capabilities'], isNull);
      controller.insertCapability(visual);
      expect(controller.messageMetadata()?['component_id'], 'diagram');
      expect(controller.messageMetadata()?['selected_capabilities'], isNull);
    },
  );

  for (final slug in retiredOfficialPackageIds) {
    test('旧安装、历史草稿不能恢复已退役的官方包 $slug，同名私人作品保留', () {
      final publication = sha256
          .convert(utf8.encode('_official-curated/$slug'))
          .toString();
      for (final fields in [
        {'id': 'market-$publication'},
        {'publication_id': publication},
        {'curated_capability_id': slug},
        {
          'source': {'curated_capability_id': slug},
        },
        {
          'source': {'publication_id': publication},
        },
      ]) {
        final raw = {'name': slug, ...fields};
        expect(
          CapabilityRecord.fromJson({...raw, 'origin': 'market'}).isRetired,
          isTrue,
        );
        expect(
          CapabilityRecord.fromJson({...raw, 'origin': 'local'}).isRetired,
          isFalse,
        );
      }
      final tag = selection('market-$publication', type: 'plugin');
      expect(CapabilityTagTextController.availableMetadata('', tag), isNull);
      expect(
        CapabilityTagTextController.availableMetadata('', selection(slug)),
        isNotNull,
      );
    });
  }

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

  test('technical examples never enter the receipt or a new draft', () {
    final receipt = CreatedSkillReceipt.fromPayload({
      ...created,
      'prompt_example': 'run_tool({"item_id": 1})',
    })!;
    expect(receipt.messageText, isNot(contains('run_tool')));
    expect(receipt.editableExample, isEmpty);
    final controller = CapabilityTagTextController()..text = '保留这句';
    addTearDown(controller.dispose);
    final tag = selection('reader');
    expect(
      controller.appendCapabilityExample(tag, receipt.editableExample),
      isTrue,
    );
    expect(
      controller.appendCapabilityExample(tag, receipt.editableExample),
      isTrue,
    );
    expect(controller.messageText.trim(), '保留这句');
    expect(controller.text, '保留这句${CapabilityTagTextController.objectMarker}');
  });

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

  test('技能和插件回执用可直接发送的示例，隐藏技术描述', () {
    for (final entry in {'enabled': '技能', 'plugin_enabled': '插件'}.entries) {
      final receipt = CreatedSkillReceipt.fromPayload({
        ...created,
        'description': 'excerpts, answers',
        'status': entry.key,
      })!;
      expect(receipt.messageText, contains('市场 → ${entry.value} → 我的'));
      expect(receipt.messageText, isNot(contains('excerpts')));
      expect(receipt.messageText, contains(created['prompt_example']));
    }
    expect(
      CreatedSkillReceipt.fromPayload({
        ...created,
        'status': 'saved_disabled',
      })!.messageText,
      contains('还没启用'),
    );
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
      expect(skills[0].color, plugins[0].color);
      expect(skills[0].color!.b, greaterThan(skills[0].color!.r));
    },
  );

  testWidgets('creation actions use colored text-sized inline labels', (
    tester,
  ) async {
    final controller = CapabilityTagTextController()..text = '处理材料';
    addTearDown(controller.dispose);
    const id = createSkillId;
    const name = createSkillDisplayName;
    final sample = await tester.runAsync(() => catalogIconTint(id));
    expect(sample, isNotNull);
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
    final color = readableCapabilityInk(
      sample,
      Theme.of(
        tester.element(find.byType(CapabilityInlineLabel).first),
      ).scaffoldBackgroundColor,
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
  });

  testWidgets(
    'drawing labels reuse their orange artwork tint on light and dark surfaces',
    (tester) async {
      const action = ComposerQuickAction.drawing;
      final sample = await tester.runAsync(() async {
        final pending = catalogIconTint('drawing-board');
        expect(identical(pending, catalogIconTint('drawing-board')), isTrue);
        return await pending;
      });
      expect(sample, isNotNull);
      for (final surface in [Colors.white, Colors.black]) {
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(scaffoldBackgroundColor: surface),
            home: Scaffold(
              body: action.withLabelInk(
                (ink) => Text(action.label, style: TextStyle(color: ink)),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final ink = tester.widget<Text>(find.text(action.label)).style!.color!;
        expect(ink, readableCapabilityInk(sample, surface));
        expect(HSLColor.fromColor(ink).hue, inInclusiveRange(5, 55));
        final luminance = ink.computeLuminance();
        expect(
          surface == Colors.white
              ? 1.05 / (luminance + .05)
              : (luminance + .05) / .05,
          greaterThanOrEqualTo(4.5),
        );
      }
    },
  );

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
