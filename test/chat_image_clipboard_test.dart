import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xiaoqi_app/services/chat_image_clipboard.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const channel = MethodChannel('pi/chat_image_clipboard');
  final bytes = Uint8List.fromList([137, 80, 78, 71]);
  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
    debugDefaultTargetPlatformOverride = null;
  });

  test(
    'Android and iOS send original image bytes on an explicit copy',
    () async {
      var count = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        count++;
        expect(call.method, 'copyImage');
        expect(call.arguments, orderedEquals(bytes));
        return true;
      });
      for (final target in [TargetPlatform.android, TargetPlatform.iOS]) {
        debugDefaultTargetPlatformOverride = target;
        expect(await copyChatImage(bytes), isTrue);
        expect(await copyChatImage(Uint8List(0)), isFalse);
      }
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      expect(await copyChatImage(bytes), isFalse);
      expect(count, 2);
    },
  );

  test('unsupported and failed transfers do not report success', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    expect(await copyChatImage(bytes), isFalse);
    messenger.setMockMethodCallHandler(
      channel,
      (call) async => throw PlatformException(code: 'unavailable'),
    );
    expect(await copyChatImage(bytes), isFalse);
    messenger.setMockMethodCallHandler(channel, (call) async => false);
    expect(await copyChatImage(bytes), isFalse);
  });
}
