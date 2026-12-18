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
    'fresh install shows onboarding',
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
    'I Agree sets both disclaimerAccepted and '
    'onboardingComplete',
    (tester) async {
      SharedPreferences.setMockInitialValues(
        <String, Object>{},
      );
      await tester.pumpWidget(const CarbTrackerApp());
      await tester.pumpAndSettle();

      // Navigate to agreement page.
      await tester.tap(find.text('Next'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Skip'));
      await tester.pumpAndSettle();

      // Tap I Agree.
      await tester.tap(find.text('I Agree'));
      await tester.pumpAndSettle();

      expect(
        find.byType(OnboardingScreen),
        findsNothing,
      );

      final prefs =
          await SharedPreferences.getInstance();
      expect(
        prefs.getBool('disclaimer_accepted'),
        isTrue,
      );
      expect(
        prefs.getBool('onboarding_complete'),
        isTrue,
      );
    },
  );
}
