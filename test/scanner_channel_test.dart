import 'package:carb_tracker/services/scanner_channel.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('com.carpecarb/scanner');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
  });

  group('ScannerChannel.scanDocument', () {
    test('returns the scanned text string from the channel', () async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'scanDocument');
        return '1 cup flour\n2 eggs\n3 tbsp sugar';
      });

      final result = await ScannerChannel.scanDocument();

      expect(result, '1 cup flour\n2 eggs\n3 tbsp sugar');
    });

    test('throws ScannerException when the channel throws a PlatformException', () async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        throw PlatformException(code: 'SCANNER_ERROR', message: 'Camera failed');
      });

      expect(
        () => ScannerChannel.scanDocument(),
        throwsA(isA<ScannerException>().having(
          (e) => e.message,
          'message',
          'Camera failed',
        )),
      );
    });

    test('returns null when the channel returns null (user cancelled)', () async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        return null;
      });

      final result = await ScannerChannel.scanDocument();

      expect(result, isNull);
    });
  });
}
