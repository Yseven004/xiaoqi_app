import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xiaoqi_app/pages/extension_market_page.dart';
import 'package:xiaoqi_app/services/offline_speech_plugin.dart';

void main() {
  testWidgets(
    'installed speech plugin can be enabled and closed inline in All',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});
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

      await tester.binding.setSurfaceSize(const Size(340, 720));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.runAsync(OfflineSpeechPlugin.instance.load);
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(1.35)),
            child: child!,
          ),
          home: const ExtensionMarketPage(),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('全部'), findsOneWidget);
      expect(find.text(OfflineSpeechPlugin.title), findsOneWidget);
      expect(find.text('启用'), findsOneWidget);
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
      await tester.tap(find.text('启用'));
      await tester.pumpAndSettle();
      expect(OfflineSpeechPlugin.instance.enabled, isTrue);
      expect(find.text('关闭'), findsOneWidget);
      await tester.tap(find.text('关闭'));
      await tester.pumpAndSettle();
      expect(OfflineSpeechPlugin.instance.enabled, isFalse);
      expect(OfflineSpeechPlugin.instance.installed, isTrue);
      expect(find.byType(ExtensionMarketPage), findsOneWidget);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );
}
