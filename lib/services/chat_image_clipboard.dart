import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Copies the image data, without a URL, a filename or the viewer controls.
Future<bool> copyChatImage(Uint8List bytes) async {
  if (kIsWeb ||
      bytes.isEmpty ||
      (defaultTargetPlatform != TargetPlatform.android &&
          defaultTargetPlatform != TargetPlatform.iOS)) {
    return false;
  }
  try {
    return await const MethodChannel(
          'pi/chat_image_clipboard',
        ).invokeMethod<bool>('copyImage', bytes) ??
        false;
  } on PlatformException {
    return false;
  } on MissingPluginException {
    return false;
  }
}
