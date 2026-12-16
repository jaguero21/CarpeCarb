import 'package:carb_tracker/screens/onboarding_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Widget _harness({required VoidCallback onComplete}) {
  return MaterialApp(
    home: OnboardingScreen(onComplete: onComplete),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(
      <String, Object>{},
    );
  });

  group('page navigation', () {
    testWidgets(
      'initial state shows Welcome page with Next',
      (tester) async {
        await tester.pumpWidget(
          _harness(onComplete: () {}),
        );
        await tester.pumpAndSettle();

        expect(
          find.text('Welcome to CarpeCarb'),
          findsOneWidget,
        );
        expect(find.text('Next'), findsOneWidget);
      },
    );

    testWidgets(
      'tapping Next advances to page 2',
      (tester) async {
        await tester.pumpWidget(
          _harness(onComplete: () {}),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Next'));
        await tester.pumpAndSettle();

        expect(
          find.text('AI-Powered Lookup'),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'page 2 shows I Agree button, not Next',
      (tester) async {
        await tester.pumpWidget(
          _harness(onComplete: () {}),
        );
        await tester.pumpAndSettle();

        // Advance to page 2.
        await tester.tap(find.text('Next'));
        await tester.pumpAndSettle();

        expect(find.text('I Agree'), findsOneWidget);
        expect(find.text('Next'), findsNothing);
      },
    );

    testWidgets(
      'tapping I Agree sets disclaimerAccepted and '
      'advances to page 3',
      (tester) async {
        await tester.pumpWidget(
          _harness(onComplete: () {}),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Next'));
        await tester.pumpAndSettle();

        await tester.tap(find.text('I Agree'));
        await tester.pumpAndSettle();

        expect(
          find.text('Apple Health'),
          findsOneWidget,
        );
        final prefs =
            await SharedPreferences.getInstance();
        expect(
          prefs.getBool('disclaimer_accepted'),
          isTrue,
        );
      },
    );

    testWidgets(
      'pages 3-5 show Skip button that advances',
      (tester) async {
        await tester.pumpWidget(
          _harness(onComplete: () {}),
        );
        await tester.pumpAndSettle();

        // Page 1 → 2.
        await tester.tap(find.text('Next'));
        await tester.pumpAndSettle();
        // Page 2 → 3 (I Agree).
        await tester.tap(find.text('I Agree'));
        await tester.pumpAndSettle();
        expect(
          find.text('Apple Health'),
          findsOneWidget,
        );

        // Page 3 → 4 (Skip).
        await tester.tap(find.text('Skip'));
        await tester.pumpAndSettle();
        expect(
          find.text('Recipe Scanner'),
          findsOneWidget,
        );

        // Page 4 → 5 (Skip).
        await tester.tap(find.text('Skip'));
        await tester.pumpAndSettle();
        expect(find.text('Siri'), findsOneWidget);

        // Page 5 → 6 (Skip).
        await tester.tap(find.text('Skip'));
        await tester.pumpAndSettle();
        expect(
          find.text('Stay on Track'),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'page 6 shows Get Started that calls onComplete',
      (tester) async {
        var completed = false;
        await tester.pumpWidget(
          _harness(onComplete: () => completed = true),
        );
        await tester.pumpAndSettle();

        // Navigate to page 6.
        await tester.tap(find.text('Next'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('I Agree'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Skip'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Skip'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Skip'));
        await tester.pumpAndSettle();

        expect(
          find.text('Get Started'),
          findsOneWidget,
        );
        await tester.tap(find.text('Get Started'));
        await tester.pumpAndSettle();
        expect(completed, isTrue);
      },
    );

    testWidgets(
      'page indicator shows 6 dots',
      (tester) async {
        await tester.pumpWidget(
          _harness(onComplete: () {}),
        );
        await tester.pumpAndSettle();

        // 6 dot indicators.
        final dots = find.byType(AnimatedContainer);
        expect(dots, findsNWidgets(6));
      },
    );
  });
}
