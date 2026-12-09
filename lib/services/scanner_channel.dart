import 'package:flutter/services.dart';

class ScannerChannel {
  static const _channel = MethodChannel('com.carpecarb/scanner');

  /// Opens the iOS document scanner camera.
  /// Returns OCR'd text from all scanned pages, or null if the user cancelled
  /// or an error occurred.
  static Future<String?> scanDocument() async {
    try {
      final result = await _channel.invokeMethod<String>('scanDocument');
      return result;
    } on PlatformException {
      return null;
    }
  }
}
