import 'package:carb_tracker/main.dart';
import 'package:carb_tracker/screens/onboarding_screen.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The AI-disclosure and health-disclaimer is on the
/// last page of onboarding. "I Agree" sets
/// disclaimerAccepted; "Not Now" skips it.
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
    'first launch shows onboarding with agreement',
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
    },
  );

  testWidgets(
    'once agreed, onboarding is not shown again',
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
    'Not Now dismisses onboarding without setting '
    'disclaimerAccepted',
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

      // Tap Not Now.
      await tester.tap(find.text('Not Now'));
      await tester.pumpAndSettle();

      // Onboarding is gone.
      expect(
        find.byType(OnboardingScreen),
        findsNothing,
      );

      // disclaimerAccepted was not set.
      final prefs =
          await SharedPreferences.getInstance();
      expect(
        prefs.getBool('disclaimer_accepted'),
        isNull,
      );

      // But onboardingComplete was set.
      expect(
        prefs.getBool('onboarding_complete'),
        isTrue,
      );
    },
  );
}
