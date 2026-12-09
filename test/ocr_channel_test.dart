import 'package:carb_tracker/services/ocr_channel.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('com.carpecarb/ocr');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
  });

  group('OcrChannel.recognizeText', () {
    test('returns the recognized text string from the channel', () async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'recognizeText');
        expect(call.arguments, {'imagePath': '/tmp/recipe.jpg'});
        return '1 cup flour\n2 eggs\n3 tbsp sugar';
      });

      final result = await OcrChannel.recognizeText('/tmp/recipe.jpg');

      expect(result, '1 cup flour\n2 eggs\n3 tbsp sugar');
    });

    test('returns null when the channel throws a PlatformException', () async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        throw PlatformException(code: 'OCR_ERROR', message: 'Vision failed');
      });

      final result = await OcrChannel.recognizeText('/tmp/bad.jpg');

      expect(result, isNull);
    });
  });
}
