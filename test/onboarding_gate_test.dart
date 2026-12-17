import 'package:carb_tracker/main.dart';
import 'package:carb_tracker/screens/onboarding_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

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
    'fresh install shows disclaimer first',
    (tester) async {
      SharedPreferences.setMockInitialValues(
        <String, Object>{},
      );
      await tester.pumpWidget(const CarbTrackerApp());
      await tester.pumpAndSettle();

      // Disclaimer dialog appears first.
      expect(
        find.byType(AlertDialog),
        findsOneWidget,
      );
      expect(
        find.text('Before You Start'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'after disclaimer, onboarding shows',
    (tester) async {
      SharedPreferences.setMockInitialValues(
        <String, Object>{},
      );
      await tester.pumpWidget(const CarbTrackerApp());
      await tester.pumpAndSettle();

      // Tap I Agree on the disclaimer.
      await tester.tap(find.text('I Agree'));
      await tester.pumpAndSettle();

      // Onboarding screen appears.
      expect(
        find.byType(OnboardingScreen),
        findsOneWidget,
      );
      expect(
        find.text('Welcome to CarpeCarb'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'existing user with disclaimerAccepted skips '
    'both disclaimer and onboarding',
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
      expect(
        find.byType(OnboardingScreen),
        findsNothing,
      );
    },
  );

  testWidgets(
    'user with onboardingComplete skips both',
    (tester) async {
      SharedPreferences.setMockInitialValues(
        <String, Object>{
          'onboarding_complete': true,
          'disclaimer_accepted': true,
        },
      );
      await tester.pumpWidget(const CarbTrackerApp());
      await tester.pumpAndSettle();

      expect(
        find.byType(AlertDialog),
        findsNothing,
      );
      expect(
        find.byType(OnboardingScreen),
        findsNothing,
      );
    },
  );
}
