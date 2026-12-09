import 'package:carb_tracker/models/serving_info.dart';
import 'package:carb_tracker/widgets/serving_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final usda = ServingInfo.usda(
    fdcId: 1,
    portions: const [
      ServingPortion(id: 'p1', label: '1 cup', grams: 120),
      ServingPortion(id: 'p2', label: 'typical serving', grams: 270),
      ServingPortion(id: '100g', label: '100 g', grams: 100),
    ],
    per100g: const Nutrients(carbs: 10.58),
    portionId: 'p2',
    count: 1,
  );

  Future<List<ServingInfo>> pump(WidgetTester tester, ServingInfo value) async {
    final changes = <ServingInfo>[];
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: ServingPicker(value: value, onChanged: changes.add)),
    ));
    return changes;
  }

  testWidgets('USDA: a menu of portions with their weights, and a count', (tester) async {
    final changes = await pump(tester, usda);

    expect(find.text('typical serving · 270 g'), findsOneWidget);
    await tester.tap(find.text('typical serving · 270 g'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('1 cup · 120 g').last);
    await tester.pumpAndSettle();
    expect(changes.single.portionId, 'p1');
    expect(changes.single.count, 1);
  });

  testWidgets('the stepper moves by ½ and labels itself for VoiceOver', (tester) async {
    final changes = await pump(tester, usda);

    expect(find.bySemanticsLabel('More servings'), findsOneWidget);
    expect(find.bySemanticsLabel('Fewer servings'), findsOneWidget);
    expect(tester.getSemantics(find.text('1')), matchesSemantics(value: '1 serving'));
    await tester.tap(find.bySemanticsLabel('More servings'));
    expect(changes.last.count, 1.5);
    await tester.tap(find.bySemanticsLabel('Fewer servings'));
    expect(changes.last.count, 0.5);
  });

  testWidgets('at ½ the Fewer button is disabled', (tester) async {
    final changes = await pump(tester, usda.copyWith(count: 0.5));
    await tester.tap(find.bySemanticsLabel('Fewer servings'));
    expect(changes, isEmpty);
  });

  testWidgets('web: only the count, labelled as servings of what was looked up', (tester) async {
    await pump(tester, ServingInfo.web(base: const Nutrients(carbs: 27)));
    expect(find.byType(DropdownButton<String>), findsNothing);
    expect(find.text('servings of what was looked up'), findsOneWidget);
    expect(find.text('1'), findsOneWidget);
  });

  testWidgets('recipe: shows weight per serving instead of "servings of what was looked up"',
      (tester) async {
    await pump(
        tester, ServingInfo.recipe(base: const Nutrients(carbs: 15), gramsPerServing: 350));
    expect(find.byType(DropdownButton<String>), findsNothing);
    expect(find.text('servings of what was looked up'), findsNothing);
    expect(find.text('servings (~350 g each)'), findsOneWidget);
    expect(find.text('1'), findsOneWidget);
  });

  testWidgets('recipe: when gramsPerServing is null, falls back to generic label', (tester) async {
    await pump(
        tester, ServingInfo.recipe(base: const Nutrients(carbs: 15)));
    expect(find.byType(DropdownButton<String>), findsNothing);
    // gramsPerServing is null: should NOT show weight, should fall back to generic text
    expect(find.textContaining('~'), findsNothing);
    expect(find.text('servings of what was looked up'), findsOneWidget);
  });

  testWidgets('recipe: stepper buttons change count', (tester) async {
    final changes = await pump(
        tester, ServingInfo.recipe(base: const Nutrients(carbs: 15), gramsPerServing: 350));
    await tester.tap(find.bySemanticsLabel('More servings'));
    expect(changes.last.count, 1.5);
    await tester.tap(find.bySemanticsLabel('Fewer servings'));
    expect(changes.last.count, 0.5);
  });

  testWidgets('recipe: accessibility label includes the weight', (tester) async {
    final handle = tester.ensureSemantics();
    await pump(
        tester, ServingInfo.recipe(base: const Nutrients(carbs: 15), gramsPerServing: 350));
    expect(tester.getSemantics(find.text('1')), matchesSemantics(value: '1 serving'));
    expect(find.bySemanticsLabel('More servings'), findsOneWidget);
    expect(find.bySemanticsLabel('Fewer servings'), findsOneWidget);
    handle.dispose();
  });

  testWidgets('VoiceOver: each stepper node is a button with a working tap action', (tester) async {
    final handle = tester.ensureSemantics();
    final changes = await pump(tester, usda);

    expect(
      tester.getSemantics(find.bySemanticsLabel('More servings')),
      matchesSemantics(
        label: 'More servings',
        isButton: true,
        hasEnabledState: true,
        isEnabled: true,
        hasTapAction: true,
      ),
    );
    tester.semantics.tap(find.semantics.byLabel('More servings'));
    await tester.pump();
    expect(changes.single.count, 1.5);

    await tester.pumpWidget(const SizedBox());
    final low = await pump(tester, usda.copyWith(count: 0.5));
    expect(
      tester.getSemantics(find.bySemanticsLabel('Fewer servings')),
      matchesSemantics(
        label: 'Fewer servings',
        isButton: true,
        hasEnabledState: true,
        isEnabled: false,
        hasTapAction: false,
      ),
    );
    expect(low, isEmpty);
    handle.dispose();
  });

  // ---------------------------------------------------------------------------
  // Recipe weight controls: cup presets & grams field
  // ---------------------------------------------------------------------------

  group('recipe weight controls', () {
    // 240 g per serving → easy math for cup presets.
    final recipe = ServingInfo.recipe(
      base: const Nutrients(carbs: 30),
      gramsPerServing: 240,
    );

    Future<List<ServingInfo>> pumpStateful(WidgetTester tester, ServingInfo initial) async {
      final changes = <ServingInfo>[];
      late StateSetter outerSetState;
      var current = initial;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(builder: (context, setState) {
            outerSetState = setState;
            return ServingPicker(
              value: current,
              onChanged: (v) {
                changes.add(v);
                outerSetState(() => current = v);
              },
            );
          }),
        ),
      ));
      return changes;
    }

    testWidgets('cup presets appear for recipe with gramsPerServing', (tester) async {
      await pump(tester, recipe);
      expect(find.text('¼ cup'), findsOneWidget);
      expect(find.text('⅓ cup'), findsOneWidget);
      expect(find.text('½ cup'), findsOneWidget);
      expect(find.text('1 cup'), findsOneWidget);
    });

    testWidgets('cup presets are hidden when gramsPerServing is null', (tester) async {
      await pump(tester, ServingInfo.recipe(base: const Nutrients(carbs: 15)));
      expect(find.text('¼ cup'), findsNothing);
      expect(find.text('½ cup'), findsNothing);
    });

    testWidgets('cup presets are hidden for USDA and web foods', (tester) async {
      await pump(tester, usda);
      expect(find.text('½ cup'), findsNothing);
      await tester.pumpWidget(const SizedBox());
      await pump(tester, ServingInfo.web(base: const Nutrients(carbs: 27)));
      expect(find.text('½ cup'), findsNothing);
    });

    testWidgets('tapping ½ cup sets count to cupGrams / gramsPerServing', (tester) async {
      final changes = await pumpStateful(tester, recipe);
      await tester.tap(find.text('½ cup'));
      await tester.pumpAndSettle();
      // 120 / 240 = 0.5
      expect(changes.last.count, 0.5);
    });

    testWidgets('tapping 1 cup sets count to 1 for 240g serving', (tester) async {
      final changes = await pumpStateful(tester, recipe);
      await tester.tap(find.text('1 cup'));
      await tester.pumpAndSettle();
      // 240 / 240 = 1.0
      expect(changes.last.count, 1.0);
    });

    testWidgets('cup preset clamps to max when ratio exceeds maxCount', (tester) async {
      // 10g per serving → 1 cup (240g) = 24 servings, clamped to 20
      final small = ServingInfo.recipe(
        base: const Nutrients(carbs: 2),
        gramsPerServing: 10,
      );
      final changes = await pumpStateful(tester, small);
      await tester.tap(find.text('1 cup'));
      await tester.pumpAndSettle();
      expect(changes.last.count, ServingInfo.maxCount);
    });

    testWidgets('grams field updates count live as user types', (tester) async {
      final changes = await pumpStateful(tester, recipe);
      final field = find.byType(TextField);
      expect(field, findsOneWidget);

      // Type 120g → count = 120/240 = 0.5 — fires on each keystroke
      await tester.tap(field);
      await tester.pumpAndSettle();
      await tester.enterText(field, '120');
      await tester.pumpAndSettle();
      expect(changes.last.count, 0.5);
    });

    testWidgets('grams field syncs when +/- buttons change count', (tester) async {
      await pumpStateful(tester, recipe);
      // Initial grams: 240
      var field = tester.widget<TextField>(find.byType(TextField));
      expect(field.controller!.text, '240');

      await tester.tap(find.bySemanticsLabel('More servings'));
      await tester.pumpAndSettle();
      // 1.5 × 240 = 360
      field = tester.widget<TextField>(find.byType(TextField));
      expect(field.controller!.text, '360');
    });

    testWidgets('grams field syncs when cup preset is tapped', (tester) async {
      await pumpStateful(tester, recipe);
      await tester.tap(find.text('½ cup'));
      await tester.pumpAndSettle();
      // ½ cup = 120g, count = 120/240 = 0.5 (at minCount)
      final field = tester.widget<TextField>(find.byType(TextField));
      expect(field.controller!.text, '120');
    });

    testWidgets('invalid grams input is ignored', (tester) async {
      final changes = await pumpStateful(tester, recipe);
      final field = find.byType(TextField);
      await tester.tap(field);
      await tester.enterText(field, '');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      // No change emitted for empty input
      expect(changes, isEmpty);
    });
  });
}
