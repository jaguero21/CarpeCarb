import 'package:flutter/services.dart';

class OcrChannel {
  static const _channel = MethodChannel('com.carpecarb/ocr');

  static Future<String?> recognizeText(String imagePath) async {
    try {
      final result = await _channel.invokeMethod<String>('recognizeText', {'imagePath': imagePath});
      return result;
    } on PlatformException {
      return null;
    }
  }
}
