import 'package:flutter/services.dart';

class ShareChannel {
  static const _channel = MethodChannel('com.carpecarb/share');

  /// Opens the iOS share sheet with the given text.
  static Future<void> share(String text) async {
    try {
      await _channel.invokeMethod<void>('share', {'text': text});
    } on PlatformException {
      // Silently ignore — the user can try again.
    }
  }
}
