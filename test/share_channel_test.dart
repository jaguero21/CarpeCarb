import 'package:carb_tracker/services/share_channel.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('com.carpecarb/share');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
  });

  group('ShareChannel.share', () {
    test('invokes the share method on the channel with text', () async {
      String? receivedText;
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'share');
        receivedText = (call.arguments as Map)['text'] as String;
        return null;
      });

      await ShareChannel.share('Hello from CarpeCarb');

      expect(receivedText, 'Hello from CarpeCarb');
    });

    test('does not throw on PlatformException', () async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        throw PlatformException(code: 'SHARE_ERROR', message: 'Failed');
      });

      // Should complete without throwing.
      await ShareChannel.share('test');
    });
  });
}
