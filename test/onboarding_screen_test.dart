import 'package:carb_tracker/screens/onboarding_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _harness({
  required VoidCallback onComplete,
  VoidCallback? onDecline,
  Future<bool> Function()? requestHealthKit,
}) {
  return MaterialApp(
    home: OnboardingScreen(
      onComplete: onComplete,
      onDecline: onDecline,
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
      'HealthKit page shows Enable HealthKit and Skip',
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
        expect(find.text('Skip'), findsOneWidget);
      },
    );

    testWidgets(
      'Skip on HealthKit advances to agreement page',
      (tester) async {
        await tester.pumpWidget(
          _harness(onComplete: () {}),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Next'));
        await tester.pumpAndSettle();

        await tester.tap(find.text('Skip'));
        await tester.pumpAndSettle();

        expect(
          find.text('Before You Start'),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'agreement page shows I Agree and Not Now',
      (tester) async {
        await tester.pumpWidget(
          _harness(onComplete: () {}),
        );
        await tester.pumpAndSettle();

        // Navigate to agreement page.
        await tester.tap(find.text('Next'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Skip'));
        await tester.pumpAndSettle();

        expect(
          find.text('I Agree'),
          findsOneWidget,
        );
        expect(
          find.text('Not Now'),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'I Agree calls onComplete',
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
        await tester.tap(find.text('Skip'));
        await tester.pumpAndSettle();

        await tester.tap(find.text('I Agree'));
        await tester.pumpAndSettle();
        expect(completed, isTrue);
      },
    );

    testWidgets(
      'Not Now calls onDecline',
      (tester) async {
        var declined = false;
        await tester.pumpWidget(
          _harness(
            onComplete: () {},
            onDecline: () => declined = true,
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Next'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Skip'));
        await tester.pumpAndSettle();

        await tester.tap(find.text('Not Now'));
        await tester.pumpAndSettle();
        expect(declined, isTrue);
      },
    );

    testWidgets(
      'page indicator shows 3 dots',
      (tester) async {
        await tester.pumpWidget(
          _harness(onComplete: () {}),
        );
        await tester.pumpAndSettle();

        final dots = find.byType(AnimatedContainer);
        expect(dots, findsNWidgets(3));
      },
    );
  });

  group('permissions', () {
    testWidgets(
      'Enable HealthKit calls injected function '
      'and advances to agreement',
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
        expect(
          find.text('Before You Start'),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'denied HealthKit still advances',
      (tester) async {
        await tester.pumpWidget(
          _harness(
            onComplete: () {},
            requestHealthKit: () async => false,
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Next'));
        await tester.pumpAndSettle();

        await tester.tap(
          find.text('Enable HealthKit'),
        );
        await tester.pumpAndSettle();

        expect(
          find.text('Before You Start'),
          findsOneWidget,
        );
      },
    );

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

        await tester.tap(find.text('Next'));
        await tester.pumpAndSettle();

        await tester.tap(
          find.text('Enable HealthKit'),
        );
        await tester.pumpAndSettle();

        expect(
          find.text('Before You Start'),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'Skip does not call permission function',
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

        await tester.tap(find.text('Skip'));
        await tester.pumpAndSettle();
        expect(called, isFalse);
      },
    );
  });
}
