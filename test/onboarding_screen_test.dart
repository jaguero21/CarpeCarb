import 'package:carb_tracker/screens/onboarding_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Widget _harness({
  required VoidCallback onComplete,
  Future<bool> Function()? requestHealthKit,
  Future<bool> Function()? requestCamera,
  Future<bool> Function()? requestNotifications,
}) {
  return MaterialApp(
    home: OnboardingScreen(
      onComplete: onComplete,
      requestHealthKit: requestHealthKit,
      requestCamera: requestCamera,
      requestNotifications: requestNotifications,
    ),
  );
}

/// Navigate from page 1 past the disclaimer to the
/// given 0-indexed page.
Future<void> _goToPage(
  WidgetTester tester,
  int page,
) async {
  if (page >= 1) {
    await tester.tap(find.text('Next'));
    await tester.pumpAndSettle();
  }
  if (page >= 2) {
    await tester.tap(find.text('I Agree'));
    await tester.pumpAndSettle();
  }
  for (var i = 3; i <= page; i++) {
    await tester.tap(find.text('Skip'));
    await tester.pumpAndSettle();
  }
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

        await _goToPage(tester, 2);
        expect(
          find.text('Apple Health'),
          findsOneWidget,
        );

        await tester.tap(find.text('Skip'));
        await tester.pumpAndSettle();
        expect(
          find.text('Recipe Scanner'),
          findsOneWidget,
        );

        await tester.tap(find.text('Skip'));
        await tester.pumpAndSettle();
        expect(find.text('Siri'), findsOneWidget);

        await tester.tap(find.text('Skip'));
        await tester.pumpAndSettle();
        expect(
          find.text('Stay on Track'),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'last page shows Get Started that calls '
      'onComplete',
      (tester) async {
        var completed = false;
        await tester.pumpWidget(
          _harness(
            onComplete: () => completed = true,
          ),
        );
        await tester.pumpAndSettle();
        await _goToPage(tester, 5);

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

        final dots = find.byType(AnimatedContainer);
        expect(dots, findsNWidgets(6));
      },
    );
  });

  // Review Focus #2: disclaimer page cannot be
  // skipped — no Next or Skip button on page 2.
  testWidgets(
    'page 2 has no Next or Skip button to bypass '
    'I Agree',
    (tester) async {
      await tester.pumpWidget(
        _harness(onComplete: () {}),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Next'));
      await tester.pumpAndSettle();

      // On the disclaimer page now.
      expect(
        find.text('AI-Powered Lookup'),
        findsOneWidget,
      );
      expect(find.text('I Agree'), findsOneWidget);
      expect(find.text('Next'), findsNothing);
      expect(find.text('Skip'), findsNothing);
    },
  );

  group('permissions', () {
    testWidgets(
      'Enable HealthKit calls injected function '
      'and advances',
      (tester) async {
        var called = false;
        await tester.pumpWidget(
          _harness(
            onComplete: () {},
            requestHealthKit: () async {
              called = true;
              return true;
            },
          ),
        );
        await tester.pumpAndSettle();
        await _goToPage(tester, 2);

        await tester.tap(
          find.text('Enable HealthKit'),
        );
        await tester.pumpAndSettle();

        expect(called, isTrue);
        expect(
          find.text('Recipe Scanner'),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'Enable Camera calls injected function '
      'and advances',
      (tester) async {
        var called = false;
        await tester.pumpWidget(
          _harness(
            onComplete: () {},
            requestCamera: () async {
              called = true;
              return true;
            },
          ),
        );
        await tester.pumpAndSettle();
        await _goToPage(tester, 3);

        await tester.tap(find.text('Enable Camera'));
        await tester.pumpAndSettle();

        expect(called, isTrue);
        expect(find.text('Siri'), findsOneWidget);
      },
    );

    testWidgets(
      'Enable Siri advances without a permission call',
      (tester) async {
        await tester.pumpWidget(
          _harness(onComplete: () {}),
        );
        await tester.pumpAndSettle();
        await _goToPage(tester, 4);

        await tester.tap(find.text('Enable Siri'));
        await tester.pumpAndSettle();

        expect(
          find.text('Stay on Track'),
          findsOneWidget,
        );
      },
    );

    // Review Focus #3: permission denial still
    // advances to the next page.
    testWidgets(
      'denied HealthKit permission still advances',
      (tester) async {
        await tester.pumpWidget(
          _harness(
            onComplete: () {},
            requestHealthKit: () async => false,
          ),
        );
        await tester.pumpAndSettle();
        await _goToPage(tester, 2);

        await tester.tap(
          find.text('Enable HealthKit'),
        );
        await tester.pumpAndSettle();

        expect(
          find.text('Recipe Scanner'),
          findsOneWidget,
        );
      },
    );

    // Review Focus #3: permission that throws still
    // advances.
    testWidgets(
      'throwing permission function still advances',
      (tester) async {
        await tester.pumpWidget(
          _harness(
            onComplete: () {},
            requestHealthKit: () async =>
                throw Exception('denied'),
          ),
        );
        await tester.pumpAndSettle();
        await _goToPage(tester, 2);

        await tester.tap(
          find.text('Enable HealthKit'),
        );
        await tester.pumpAndSettle();

        expect(
          find.text('Recipe Scanner'),
          findsOneWidget,
        );
      },
    );

    // Review Focus #4: non-iOS platform — all
    // permission functions return false, all pages
    // are still navigable.
    testWidgets(
      'all permissions denied still completes '
      'onboarding',
      (tester) async {
        var completed = false;
        await tester.pumpWidget(
          _harness(
            onComplete: () => completed = true,
            requestHealthKit: () async => false,
            requestCamera: () async => false,
            requestNotifications: () async => false,
          ),
        );
        await tester.pumpAndSettle();

        // Page 1 → 2.
        await tester.tap(find.text('Next'));
        await tester.pumpAndSettle();

        // Page 2 → 3 (I Agree).
        await tester.tap(find.text('I Agree'));
        await tester.pumpAndSettle();

        // Page 3: tap Enable HealthKit (denied).
        await tester.tap(
          find.text('Enable HealthKit'),
        );
        await tester.pumpAndSettle();

        // Page 4: tap Enable Camera (denied).
        await tester.tap(
          find.text('Enable Camera'),
        );
        await tester.pumpAndSettle();

        // Page 5: tap Enable Siri (no-op).
        await tester.tap(find.text('Enable Siri'));
        await tester.pumpAndSettle();

        // Page 6: Get Started.
        expect(
          find.text('Stay on Track'),
          findsOneWidget,
        );
        await tester.tap(find.text('Get Started'));
        await tester.pumpAndSettle();
        expect(completed, isTrue);
      },
    );

    // Fix: notifications button must appear on the
    // last page alongside Get Started.
    testWidgets(
      'last page shows Enable Notifications button',
      (tester) async {
        var notifCalled = false;
        await tester.pumpWidget(
          _harness(
            onComplete: () {},
            requestNotifications: () async {
              notifCalled = true;
              return true;
            },
          ),
        );
        await tester.pumpAndSettle();
        await _goToPage(tester, 5);

        expect(
          find.text('Enable Notifications'),
          findsOneWidget,
        );
        expect(
          find.text('Get Started'),
          findsOneWidget,
        );

        await tester.tap(
          find.text('Enable Notifications'),
        );
        await tester.pumpAndSettle();
        expect(notifCalled, isTrue);
        // Should still be on last page after
        // tapping notifications (not advance past).
        expect(
          find.text('Stay on Track'),
          findsOneWidget,
        );
      },
    );

    // Fix: double-tap on permission button must not
    // skip a page.
    testWidgets(
      'double-tap on permission button does not '
      'skip a page',
      (tester) async {
        await tester.pumpWidget(
          _harness(
            onComplete: () {},
            requestHealthKit: () async {
              // Simulate a slow permission dialog.
              await Future<void>.delayed(
                const Duration(milliseconds: 100),
              );
              return true;
            },
          ),
        );
        await tester.pumpAndSettle();
        await _goToPage(tester, 2);

        // Tap twice quickly.
        await tester.tap(
          find.text('Enable HealthKit'),
        );
        await tester.tap(
          find.text('Enable HealthKit'),
        );
        await tester.pumpAndSettle();

        // Should land on page 4 (Recipe Scanner),
        // not skip to page 5 (Siri).
        expect(
          find.text('Recipe Scanner'),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'Skip does not call permission functions',
      (tester) async {
        var healthCalled = false;
        var cameraCalled = false;
        await tester.pumpWidget(
          _harness(
            onComplete: () {},
            requestHealthKit: () async {
              healthCalled = true;
              return true;
            },
            requestCamera: () async {
              cameraCalled = true;
              return true;
            },
          ),
        );
        await tester.pumpAndSettle();
        await _goToPage(tester, 2);

        // Skip HealthKit page.
        await tester.tap(find.text('Skip'));
        await tester.pumpAndSettle();
        expect(healthCalled, isFalse);

        // Skip Camera page.
        await tester.tap(find.text('Skip'));
        await tester.pumpAndSettle();
        expect(cameraCalled, isFalse);
      },
    );
  });
}
