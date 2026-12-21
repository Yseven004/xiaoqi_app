import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xiaoqi_app/config/release.dart';
import 'package:xiaoqi_app/features/capabilities/data/capability_cloud_sync.dart';
import 'package:xiaoqi_app/features/capabilities/data/capability_models.dart';
import 'package:xiaoqi_app/pages/extension_market_page.dart';
import 'package:xiaoqi_app/services/offline_speech_plugin.dart';

void main() {
  testWidgets(
    'official speech plugin shares install state with My and can be uninstalled',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({
        'xiaoqi.capabilities.device_token.v1': 'test-token',
        'xiaoqi.auth.method.v1': 'email',
        'xiaoqi.auth.email.v1': 'reader@example.test',
      });
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        const MethodChannel('com.llfbandit.app_links/events'),
        (_) async => null,
      );

      final root = Directory.systemTemp.createTempSync(
        'pi_speech_market_test_',
      );
      messenger.setMockMethodCallHandler(
        offlineSpeechChannel,
        (_) async => root.path,
      );
      addTearDown(() {
        messenger.setMockMethodCallHandler(offlineSpeechChannel, null);
        root.deleteSync(recursive: true);
      });
      final installed = Directory(
        p.join(
          root.path,
          'sherpa-onnx-streaming-zipformer-small-ctc-zh-int8-2025-04-01',
        ),
      )..createSync(recursive: true);
      for (final (name, bytes) in [
        ('model.int8.onnx', 26342340),
        ('tokens.txt', 13366),
      ]) {
        final file = File(
          p.join(installed.path, name),
        ).openSync(mode: FileMode.write);
        file.truncateSync(bytes);
        file.closeSync();
      }

      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(340, 920);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      await tester.runAsync(OfflineSpeechPlugin.instance.load);
      final cloud = MockClient((request) async {
        final body = switch (request.url.path) {
          '/health' => {
            'release_id': releaseId,
            'api_contract_version': apiContractVersion,
          },
          '/v1/mcp/catalog' => {
            'items': [
              {
                'id': 'github-repositories-readonly',
                'name': 'GitHub MCP',
                'status': 'ready',
              },
            ],
          },
          _ => {'items': []},
        };
        return http.Response(
          jsonEncode(body),
          200,
          headers: {'content-type': 'application/json'},
        );
      });
      addTearDown(cloud.close);
      final sync = CapabilityCloudSync.forTesting(cloud);
      ExtensionChatRequest? request;
      CapabilityShareLink? sharedFromEditor;
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: const TextScaler.linear(1.35),
              disableAnimations: true,
            ),
            child: child!,
          ),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  request = await Navigator.of(context)
                      .push<ExtensionChatRequest>(
                        MaterialPageRoute(
                          builder: (_) => ExtensionMarketPage(
                            initialOfficial: true,
                            canReturnToComposer: sharedFromEditor == null,
                            shareLink: sharedFromEditor,
                            cloud: sync,
                          ),
                        ),
                      );
                },
                child: const Text('打开市场'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('打开市场'));
      await tester.pumpAndSettle();

      Future<void> filterSpeech() async {
        await tester.enterText(find.byType(TextField), '离线');
        await tester.pump(const Duration(milliseconds: 350));
        await tester.pumpAndSettle();
      }

      await filterSpeech();
      final speech = find.text(OfflineSpeechPlugin.title);
      final row = find.byKey(const ValueKey(OfflineSpeechPlugin.id));
      final toggle = find.descendant(of: row, matching: find.byType(Switch));
      expect(speech, findsOneWidget);
      expect(tester.widget<Switch>(toggle).value, isFalse);
      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget is Image &&
              widget.image is AssetImage &&
              (widget.image as AssetImage).assetName ==
                  'assets/icons/extensions/sherpa_onnx.webp',
        ),
        findsOneWidget,
      );
      Future<void> tapText(String text) async {
        final finder = text == '市场' ? find.text(text).last : find.text(text);
        if (finder.hitTestable().evaluate().isEmpty) {
          await tester.ensureVisible(finder);
          await tester.pumpAndSettle();
        }
        await tester.tap(finder);
        await tester.pumpAndSettle();
      }

      await tapText('市场');
      expect(speech, findsNothing);
      await tapText('我的');
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      await tapText(OfflineSpeechPlugin.title);
      for (final name in ['引擎与组件', '离线语音识别引擎', '中文语音模型', '语音转文字']) {
        expect(find.text(name), findsOneWidget);
      }
      await tapText('去语音输入');
      expect(request?.nativeAction, ExtensionNativeAction.voiceInput);
      expect(request?.selection, isEmpty);
      expect(request?.prompt, isEmpty);
      sharedFromEditor = CapabilityShareLink.parse(
        Uri.parse(
          'xiaoqi://capability/builtin/plugin/${OfflineSpeechPlugin.id}',
        ),
      )!;
      await tapText('打开市场');
      final status = find.widgetWithText(FilledButton, '已启用');
      expect(tester.widget<FilledButton>(status).onPressed, isNull);
      expect(find.text('去语音输入'), findsNothing);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tapText('个人');
      expect(OfflineSpeechPlugin.instance.enabled, isTrue);
      expect(tester.widget<Switch>(toggle).value, isTrue);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(OfflineSpeechPlugin.instance.enabled, isFalse);
      expect(OfflineSpeechPlugin.instance.installed, isTrue);
      expect(find.byType(ExtensionMarketPage), findsOneWidget);

      await tapText('官方内置');
      await filterSpeech();
      expect(tester.widget<Switch>(toggle).value, isFalse);
      final widths = <double>[];
      for (final name in [OfflineSpeechPlugin.title, 'GitHub MCP']) {
        if (name == 'GitHub MCP') {
          await tester.tap(find.byTooltip('清除搜索'));
          await tester.pumpAndSettle();
          await tapText('市场');
        }
        await tapText(name);
        if (name == OfflineSpeechPlugin.title) {
          expect(find.text('操作示例'), findsOneWidget);
          expect(find.text('启用'), findsOneWidget);
        }
        await tester.tap(find.byTooltip('更多操作'));
        await tester.pumpAndSettle();
        final copyRow = find.ancestor(
          of: find.text('复制链接'),
          matching: find.byWidgetPredicate((widget) => widget is PopupMenuItem),
        );
        widths.add(tester.getSize(copyRow).width);
        expect(
          find.descendant(of: copyRow, matching: find.byType(SvgPicture)),
          findsOneWidget,
        );
        if (name == OfflineSpeechPlugin.title) {
          expect(find.text('卸载'), findsOneWidget);
          expect(find.byType(PopupMenuDivider), findsOneWidget);
        }
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
      }
      expect(widths, [128, 128]);

      await tapText('我的');
      await filterSpeech();
      await OfflineSpeechPlugin.instance.uninstall(voiceInUse: () => true);
      await tester.pump();
      expect(toggle, findsOneWidget);
      expect(find.text('重试'), findsNothing);

      await tapText(OfflineSpeechPlugin.title);
      await tester.tap(find.byTooltip('更多操作'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('卸载'));
      await tester.pumpAndSettle();
      final plugin = OfflineSpeechPlugin.instance;
      await tester.tap(find.text('卸载'));
      for (var retry = 0; retry < 100 && plugin.installed; retry++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump();
      }
      expect(plugin.installed, isFalse, reason: plugin.error);
      await tester.pumpAndSettle();
      expect(installed.existsSync(), isFalse);
      expect(find.text('安装'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: row, matching: find.text('安装')),
        findsOneWidget,
      );
      expect(toggle, findsNothing);
      await tapText('个人');
      expect(speech, findsNothing);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );
}
