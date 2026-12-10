import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart'
    show FlutterSecureStorage;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xiaoqi_app/config/release.dart';
import 'package:xiaoqi_app/features/capabilities/data/capability_cloud_sync.dart';
import 'package:xiaoqi_app/features/capabilities/data/capability_models.dart';
import 'package:xiaoqi_app/features/capabilities/data/capability_store.dart';
import 'package:xiaoqi_app/pages/extension_market_page.dart';

final class _ArchiveSelection extends PlatformFile {
  @override
  String get name => 'reading-tools.zip';

  @override
  Future<int> length() async => 128;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _ArchivePicker extends FilePickerPlatform {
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
  }) async => _ArchiveSelection();
}

CapabilityDraft example({
  bool plugin = false,
  bool dependency = false,
}) => CapabilityDraft(
  id: plugin ? 'import-plugin' : 'import-skill',
  kind: plugin ? CapabilityKind.plugin : CapabilityKind.skill,
  name: 'reader',
  description: '读取资料并整理重点',
  content: plugin
      ? '{"name":"reader"}'
      : '---\nname: reader\ndescription: 读取资料\n---\n解释材料',
  presentation: const {'title': '阅读助手'},
  importSource: {
    'type': plugin ? 'archive' : 'document',
    'bytes': plugin ? 131072 : 774,
  },
  files: dependency
      ? {
          '.mcp.json': base64Encode(
            utf8.encode(
              '{"mcpServers":{"reading":{"url":"https://mcp.example.com/reading"}}}',
            ),
          ),
        }
      : const {},
  updatedAt: DateTime.utc(2026, 10, 24),
  cloudOwnerEmail: 'owner@example.com',
);

CapabilityCloudSync cloud({
  bool authFailure = false,
}) => CapabilityCloudSync.forTesting(
  MockClient((request) async {
    if (request.url.path.endsWith('/health'))
      return http.Response(
        jsonEncode({
          'release_id': releaseId,
          'api_contract_version': apiContractVersion,
        }),
        200,
      );
    if (request.url.path.endsWith('/import-policy'))
      return http.Response(
        jsonEncode({
          'upload_extensions': ['md', 'zip', 'tgz', 'tar.gz'],
          'max_archive_bytes': 2097152,
          'max_files': 128,
          'max_file_bytes': 2097152,
          'max_expanded_bytes': 10485760,
        }),
        200,
      );
    if (request.url.path.endsWith('/mcp/connections'))
      return http.Response('{"connections":[]}', 200);
    if (request.url.path.endsWith('/mcp/connection-tests'))
      return authFailure
          ? http.Response('{"error":"401 unauthorized"}', 403)
          : http.Response.bytes(
              utf8.encode(
                '{"tool_count":2,"tools":[{"name":"search_books","description":"搜索书目"},{"name":"read_notes","description":"读取笔记"}]}',
              ),
              200,
            );
    throw StateError('Unexpected ${request.method} ${request.url.path}');
  }),
);

Future<void> settle(WidgetTester tester) async {
  await tester.pump();
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 30)),
  );
  await tester.pumpAndSettle();
}

Future<void> open(
  WidgetTester tester, {
  CapabilityDraft? draft,
  CapabilityKind kind = CapabilityKind.skill,
  bool authFailure = false,
  Size size = const Size(834, 1251),
}) async {
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData(fontFamily: 'NotoSansCJKSC'),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(disableAnimations: true),
        child: RepaintBoundary(key: const ValueKey('capture'), child: child!),
      ),
      home: Builder(
        builder: (context) => Scaffold(
          backgroundColor: const Color(0xFFBBBBBB),
          body: TextButton(
            onPressed: () => showExtensionCreation(
              context,
              draft: draft,
              kind: kind,
              cloud: cloud(authFailure: authFailure),
            ),
            child: const Text('打开'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('打开'));
  await settle(tester);
}

Future<void> capture(WidgetTester tester, String state) async {
  if (!const bool.fromEnvironment('CAPTURE_CREATION')) return;
  final render = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(const ValueKey('capture')),
  );
  await tester.runAsync(() async {
    final image = await render.toImage(pixelRatio: 1);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    final directory = Directory('.codex-artifacts/market-authoring-2026-12-10')
      ..createSync(recursive: true);
    await File(
      '${directory.path}/$state.png',
    ).writeAsBytes(data!.buffer.asUint8List());
    image.dispose();
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    final loader = FontLoader('NotoSansCJKSC')
      ..addFont(rootBundle.load('assets/fonts/NotoSansCJKsc-Regular.otf'));
    await loader.load();
    final fallback = FontLoader('Ahem')
      ..addFont(rootBundle.load('assets/fonts/NotoSansCJKsc-Regular.otf'));
    await fallback.load();
    final icons = FontLoader('MaterialIcons')
      ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
    await icons.load();
  });
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    CapabilityStore.instance.clearSkillPreviews();
    FlutterSecureStorage.setMockInitialValues({
      'xiaoqi.capabilities.device_token.v1': 'test-token',
      'xiaoqi.auth.method.v1': 'email',
      'xiaoqi.auth.email.v1': 'owner@example.com',
    });
  });

  test(
    'skill preview excludes plugins and sync preserves local source identity',
    () async {
      final store = CapabilityStore.instance;
      final skill = example(),
          plugin = example(plugin: true).copyWith(creationMode: 'mcp');
      await store.saveAuthoringDraft(skill);
      await store.saveAuthoringDraft(plugin);
      expect(
        (await store.skillPreviews(
          accountEmail: 'owner@example.com',
        )).map((d) => d.id),
        [skill.id],
      );
      expect(
        await store.skillPreview(plugin.id, accountEmail: 'owner@example.com'),
        isNull,
      );
      final remote = CapabilityDraft.fromJson(
        plugin.toJson(includeLocalMetadata: false),
      ).copyWith(cloudOwnerEmail: plugin.cloudOwnerEmail, cloudRevision: 2);
      final merged = await store.applySyncedAuthoringDraft(plugin, remote);
      expect(merged.creationMode, 'mcp');
      expect(merged.importSource, plugin.importSource);
      expect(
        plugin.toJson(includeLocalMetadata: false).containsKey('creation_mode'),
        isFalse,
      );
      await expectLater(
        store.applySyncedAuthoringDraft(skill, remote),
        throwsStateError,
      );
      expect((await store.authoringDrafts('owner@example.com')).length, 2);
    },
  );

  testWidgets('draft info and source survive preview and tab switches', (
    tester,
  ) async {
    final draft = example().copyWith(
      presentation: const {
        'title': '阅读助手',
        'display_developer': '阅读作者',
        'display_version': '1.2.3',
        'display_source': '本地文件',
        'project_url': 'https://example.com',
        'examples': ['读取笔记'],
        'introduction': '原来的说明\n\n原段落',
      },
    );
    await open(tester, draft: draft);
    expect(find.text('新建技能'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('market-authoring-document-SKILL.md')),
      findsOneWidget,
    );
    await tester.tap(find.text('资料'));
    await settle(tester);
    final developer = find.byKey(const ValueKey('market-authoring-开发者'));
    expect(tester.widget<TextField>(developer).controller!.text, '阅读作者');
    await tester.enterText(developer, '新署名');
    await tester.tap(find.text('使用示例'));
    await settle(tester);
    final firstExample = find.byKey(const ValueKey('market-authoring-示例 1'));
    expect(tester.widget<TextField>(firstExample).controller!.text, '读取笔记');
    await tester.enterText(firstExample, '整理今天的阅读材料');
    final introduction = find.byKey(const ValueKey('market-authoring-详细介绍'));
    expect(
      tester.widget<TextField>(introduction).controller!.text,
      '原来的说明\n\n原段落',
    );
    expect(
      tester.getTopLeft(introduction).dy,
      greaterThan(
        tester
            .getBottomLeft(find.byKey(const ValueKey('market-authoring-示例 3')))
            .dy,
      ),
    );
    const details = '说明第一段\n\n说明第二段';
    await tester.enterText(introduction, details);
    await capture(tester, 'skill-examples');
    await tester.tap(find.text('预览'));
    await settle(tester);
    expect(find.text('技能预览'), findsOneWidget);
    expect(find.text('整理今天的阅读材料'), findsOneWidget);
    expect(find.text(details), findsOneWidget);
    await tester.tap(find.text('返回编辑'));
    await settle(tester);
    expect(
      tester.widget<TextField>(firstExample).controller!.text,
      '整理今天的阅读材料',
    );
    expect(tester.widget<TextField>(introduction).controller!.text, details);
    await tester.tap(find.text('资料'));
    await settle(tester);
    expect(tester.widget<TextField>(developer).controller!.text, '新署名');
    await tester.tap(find.text('保存草稿'));
    await settle(tester);
    final persisted = await tester.runAsync(
      () => CapabilityStore.instance.authoringDrafts('owner@example.com'),
    );
    expect(
      persisted!
          .singleWhere((record) => record.id == draft.id)
          .presentation['introduction'],
      details,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('new MCP discovers tools without discarding the plugin edit', (
    tester,
  ) async {
    await open(tester, draft: example(plugin: true));
    expect(find.text('新建插件'), findsOneWidget);
    await capture(tester, 'import-plugin');
    final name = find.byKey(const ValueKey('market-authoring-名称'));
    await tester.enterText(name, '未保存的插件名称');
    await tester.tap(find.text('连接 MCP'));
    await settle(tester);

    expect(find.text('新建 MCP'), findsOneWidget);
    await tester.enterText(name, '资料查询');
    await tester.enterText(
      find.byKey(const ValueKey('market-authoring-服务器地址')),
      'https://mcp.example.com/reading',
    );
    await tester.tap(find.text('测试连接'));
    await settle(tester);
    expect(find.text('连接成功'), findsOneWidget);
    expect(find.text('发现 2 个工具'), findsOneWidget);
    expect(find.text('search_books'), findsOneWidget);
    expect(
      tester.getRect(find.text('测试连接')).left,
      lessThan(tester.getRect(find.text('保存')).left),
    );
    await capture(tester, 'mcp-test-success');
    await tester.tap(find.text('使用示例'));
    await settle(tester);
    const details = '连接说明第一段。\n\n连接说明第二段。';
    final introduction = find.byKey(const ValueKey('market-authoring-详细介绍'));
    await tester.enterText(introduction, details);
    await tester.tap(find.text('预览'));
    await settle(tester);
    expect(find.text('MCP 预览'), findsOneWidget);
    expect(find.text('read_notes'), findsOneWidget);
    expect(find.text(details), findsOneWidget);
    await tester.tap(find.text('返回编辑'));
    await settle(tester);
    expect(tester.widget<TextField>(introduction).controller!.text, details);
    await tester.tap(find.byTooltip('返回'));
    await settle(tester);
    expect(tester.widget<TextField>(name).controller!.text, '未保存的插件名称');
    expect(tester.takeException(), isNull);
  });

  testWidgets('MCP test failure keeps the same configured form', (
    tester,
  ) async {
    await open(tester, kind: CapabilityKind.plugin, authFailure: true);
    await tester.tap(find.text('连接 MCP'));
    await settle(tester);
    await tester.enterText(
      find.byKey(const ValueKey('market-authoring-名称')),
      '资料查询',
    );
    final address = find.byKey(const ValueKey('market-authoring-服务器地址'));
    await tester.enterText(address, 'https://mcp.example.com/reading');
    await tester.tap(find.text('测试连接'));
    await settle(tester);
    expect(find.textContaining('测试连接失败'), findsOneWidget);
    expect(find.text('连接成功'), findsNothing);
    expect(
      tester.widget<TextField>(address).controller!.text,
      'https://mcp.example.com/reading',
    );
  });

  testWidgets('testing unchanged saved MCP refreshes discovery in place', (
    tester,
  ) async {
    final checked = <String>[];
    final service = CapabilityCloudSync.forTesting(
      MockClient((request) async {
        final path = request.url.path;
        checked.add(path);
        if (path == '/health') {
          return http.Response(
            jsonEncode({
              'release_id': releaseId,
              'api_contract_version': apiContractVersion,
            }),
            200,
          );
        }
        if (path.endsWith('/mcp/connections/library/test')) {
          return http.Response(
            '{"tool_count":1,"tools":[{"name":"search_books"}]}',
            200,
          );
        }
        return http.Response('{"error":"unexpected"}', 500);
      }),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showMarketMcpConnection(
                context,
                cloud: service,
                connection: const McpConnectionRecord(
                  id: 'library',
                  name: '资料库',
                  url: 'https://mcp.example.com/library',
                  hasBearerToken: true,
                  toolCount: 1,
                ),
              ),
              child: const Text('打开已保存连接'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开已保存连接'));
    await settle(tester);
    expect(find.text('search_books'), findsNothing);
    await tester.tap(find.text('测试连接'));
    await settle(tester);
    expect(find.text('search_books'), findsOneWidget);
    expect(
      checked.where((path) => path.endsWith('/mcp/connection-tests')),
      isEmpty,
    );
  });

  testWidgets('fixed SVG assets render at 64 pixels', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: RepaintBoundary(
            key: const ValueKey('capture'),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final asset in [
                  'assets/icons/capabilities/mcp_connector.svg',
                  'assets/icons/extension_market/detail/archive.svg',
                  'assets/icons/extension_market/detail/connection-success.svg',
                ])
                  Padding(
                    padding: const EdgeInsets.all(8),
                    child: SvgPicture.asset(asset, width: 64, height: 64),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await capture(tester, 'asset-previews-64');
    expect(tester.takeException(), isNull);
  });

  testWidgets('phone form has no overflow and retains fixed switches', (
    tester,
  ) async {
    await open(tester, kind: CapabilityKind.plugin, size: const Size(390, 844));
    expect(find.text('新建插件'), findsOneWidget);
    expect(find.text('上传插件文件'), findsOneWidget);
    expect(find.text('读取内容'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await capture(tester, 'plugin-phone');
    await tester.tap(find.text('连接 MCP'));
    await settle(tester);
    expect(
      find.byKey(const ValueKey('market-authoring-服务器地址')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('GitHub field stays editable after choosing an archive', (
    tester,
  ) async {
    final originalPicker = FilePickerPlatform.instance;
    FilePickerPlatform.instance = _ArchivePicker();
    addTearDown(() => FilePickerPlatform.instance = originalPicker);
    await open(tester, kind: CapabilityKind.plugin);
    final github = find.byKey(const ValueKey('market-authoring-GitHub 链接'));
    expect(github, findsOneWidget);
    await tester.tap(find.text('上传插件文件'));
    await settle(tester);
    expect(find.text('reading-tools.zip'), findsOneWidget);
    expect(tester.widget<TextField>(github).enabled, isTrue);
    await tester.enterText(github, 'https://github.com/example/reading-tools');
    await settle(tester);
    expect(find.text('将读取 GitHub 链接'), findsOneWidget);
    expect(find.text('reading-tools.zip'), findsOneWidget);
    await capture(tester, 'plugin-file-and-github');
    await tester.tap(find.byTooltip('移除文件'));
    await settle(tester);
    expect(
      tester.widget<TextField>(github).controller?.text,
      'https://github.com/example/reading-tools',
    );
    expect(find.text('读取内容'), findsOneWidget);
    await capture(tester, 'plugin-github-url');
  });
}
