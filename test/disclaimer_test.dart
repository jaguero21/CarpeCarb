import 'package:carb_tracker/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The AI-disclosure and health-disclaimer dialog is
/// shown before onboarding on first launch.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    final messenger = TestDefaultBinaryMessengerBinding
        .instance.defaultBinaryMessenger;
    for (final name in const [
      'home_widget',
      'com.carpecarb/cloudsync',
      'com.carpecarb/siribuffer',
    ]) {
      messenger.setMockMethodCallHandler(
        MethodChannel(name),
        (call) async => null,
      );
    }
  });

  testWidgets(
    'first launch shows disclaimer dialog',
    (tester) async {
      SharedPreferences.setMockInitialValues(
        <String, Object>{},
      );
      await tester.pumpWidget(const CarbTrackerApp());
      await tester.pumpAndSettle();

      expect(
        find.byType(AlertDialog),
        findsOneWidget,
      );
      expect(
        find.text('Before You Start'),
        findsOneWidget,
      );
      expect(
        find.text('I Agree'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'once agreed, disclaimer is not shown again',
    (tester) async {
      SharedPreferences.setMockInitialValues(
        <String, Object>{
          'disclaimer_accepted': true,
        },
      );
      await tester.pumpWidget(const CarbTrackerApp());
      await tester.pumpAndSettle();

      expect(
        find.byType(AlertDialog),
        findsNothing,
      );
    },
  );

  testWidgets(
    'Not Now dismisses disclaimer without setting '
    'disclaimerAccepted',
    (tester) async {
      SharedPreferences.setMockInitialValues(
        <String, Object>{},
      );
      await tester.pumpWidget(const CarbTrackerApp());
      await tester.pumpAndSettle();

      // Tap Not Now.
      await tester.tap(find.text('Not Now'));
      await tester.pumpAndSettle();

      // Dialog is gone.
      expect(
        find.byType(AlertDialog),
        findsNothing,
      );

      // disclaimerAccepted was not set.
      final prefs =
          await SharedPreferences.getInstance();
      expect(
        prefs.getBool('disclaimer_accepted'),
        isNull,
      );
    },
  );
}
