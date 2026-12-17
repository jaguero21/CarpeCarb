import 'package:carb_tracker/screens/onboarding_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _harness({
  required VoidCallback onComplete,
  Future<bool> Function()? requestHealthKit,
}) {
  return MaterialApp(
    home: OnboardingScreen(
      onComplete: onComplete,
      requestHealthKit: requestHealthKit,
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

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
      'tapping Next advances to HealthKit page',
      (tester) async {
        await tester.pumpWidget(
          _harness(onComplete: () {}),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Next'));
        await tester.pumpAndSettle();

        expect(
          find.text('Apple Health'),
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

        await tester.tap(find.text('Next'));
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
      'page indicator shows 2 dots',
      (tester) async {
        await tester.pumpWidget(
          _harness(onComplete: () {}),
        );
        await tester.pumpAndSettle();

        final dots = find.byType(AnimatedContainer);
        expect(dots, findsNWidgets(2));
      },
    );
  });

  group('permissions', () {
    testWidgets(
      'HealthKit page shows Enable HealthKit button',
      (tester) async {
        await tester.pumpWidget(
          _harness(onComplete: () {}),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Next'));
        await tester.pumpAndSettle();

        expect(
          find.text('Enable HealthKit'),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'Enable HealthKit calls injected function',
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

        await tester.tap(find.text('Next'));
        await tester.pumpAndSettle();

        await tester.tap(
          find.text('Enable HealthKit'),
        );
        await tester.pumpAndSettle();

        expect(called, isTrue);
      },
    );

    testWidgets(
      'denied HealthKit still allows Get Started',
      (tester) async {
        var completed = false;
        await tester.pumpWidget(
          _harness(
            onComplete: () => completed = true,
            requestHealthKit: () async => false,
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Next'));
        await tester.pumpAndSettle();

        // Get Started is still visible.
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
      'throwing permission function does not crash',
      (tester) async {
        await tester.pumpWidget(
          _harness(
            onComplete: () {},
            requestHealthKit: () async =>
                throw Exception('denied'),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Next'));
        await tester.pumpAndSettle();

        await tester.tap(
          find.text('Enable HealthKit'),
        );
        await tester.pumpAndSettle();

        // Still on the HealthKit page — no crash.
        expect(
          find.text('Apple Health'),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'double-tap on permission button does not '
      'cause issues',
      (tester) async {
        await tester.pumpWidget(
          _harness(
            onComplete: () {},
            requestHealthKit: () async {
              await Future<void>.delayed(
                const Duration(milliseconds: 100),
              );
              return true;
            },
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Next'));
        await tester.pumpAndSettle();

        // Tap twice quickly.
        await tester.tap(
          find.text('Enable HealthKit'),
        );
        await tester.tap(
          find.text('Enable HealthKit'),
        );
        await tester.pumpAndSettle();

        // Should still be on HealthKit page (last
        // page, no advance).
        expect(
          find.text('Apple Health'),
          findsOneWidget,
        );
      },
    );
  });
}
