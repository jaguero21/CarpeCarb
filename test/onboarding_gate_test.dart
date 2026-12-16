import 'package:carb_tracker/main.dart';
import 'package:carb_tracker/screens/onboarding_screen.dart';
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
    'fresh install shows onboarding screen',
    (tester) async {
      SharedPreferences.setMockInitialValues(
        <String, Object>{},
      );
      await tester.pumpWidget(const CarbTrackerApp());
      await tester.pumpAndSettle();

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
    'onboarding',
    (tester) async {
      SharedPreferences.setMockInitialValues(
        <String, Object>{
          'disclaimer_accepted': true,
        },
      );
      await tester.pumpWidget(const CarbTrackerApp());
      await tester.pumpAndSettle();

      expect(
        find.byType(OnboardingScreen),
        findsNothing,
      );
    },
  );

  testWidgets(
    'user with onboardingComplete skips onboarding',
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
        find.byType(OnboardingScreen),
        findsNothing,
      );
    },
  );

  // Review Focus #5: interrupted onboarding.
  // If only disclaimerAccepted is set (user agreed
  // on page 2 but killed app before finishing),
  // the gate treats this as an existing user and
  // skips onboarding for backward compatibility.
  testWidgets(
    'interrupted onboarding with only '
    'disclaimerAccepted skips onboarding',
    (tester) async {
      SharedPreferences.setMockInitialValues(
        <String, Object>{
          'disclaimer_accepted': true,
        },
      );
      await tester.pumpWidget(const CarbTrackerApp());
      await tester.pumpAndSettle();

      expect(
        find.byType(OnboardingScreen),
        findsNothing,
      );
    },
  );
}
