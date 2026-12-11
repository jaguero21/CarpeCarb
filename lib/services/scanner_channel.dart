import 'package:flutter/services.dart';

/// Thrown when the native document scanner reports an error.
class ScannerException implements Exception {
  const ScannerException(this.message);
  final String message;

  @override
  String toString() => 'ScannerException: $message';
}

class ScannerChannel {
  static const _channel = MethodChannel('com.carpecarb/scanner');

  /// Opens the iOS document scanner camera.
  /// Returns OCR'd text from all scanned pages, or null if the user
  /// cancelled.
  /// Throws [ScannerException] on scanner errors.
  static Future<String?> scanDocument() async {
    try {
      final result = await _channel.invokeMethod<String>('scanDocument');
      return result;
    } on PlatformException catch (e) {
      throw ScannerException(e.message ?? 'Scanner error');
    }
  }
}
