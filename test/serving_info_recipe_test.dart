import 'package:carb_tracker/models/serving_info.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final base = const Nutrients(carbs: 32.5, protein: 28.0, fat: 12.3, fiber: 8.1, calories: 350);

  group('ServingInfo.recipe', () {
    test('nutrients at count 1 equal the base', () {
      final r = ServingInfo.recipe(base: base, gramsPerServing: 350);
      expect(r.nutrients(), base);
    });

    test('nutrients scale with count', () {
      final r = ServingInfo.recipe(base: base, gramsPerServing: 350, count: 2);
      expect(r.nutrients().carbs, 65.0);
      expect(r.nutrients().protein, 56.0);
    });

    test('isRecipe is true, isUsda is false', () {
      final r = ServingInfo.recipe(base: base, gramsPerServing: 350);
      expect(r.isRecipe, isTrue);
      expect(r.isUsda, isFalse);
    });

    test('gramsPerServing is stored', () {
      final r = ServingInfo.recipe(base: base, gramsPerServing: 350);
      expect(r.gramsPerServing, 350);
    });

    test('rowLabel shows serving weight', () {
      final r = ServingInfo.recipe(base: base, gramsPerServing: 350);
      expect(r.rowLabel(), '1 serving (~350 g)');
      expect(r.copyWith(count: 2).rowLabel(), '2 × 1 serving (~700 g)');
    });

    test('JSON round-trip', () {
      final r = ServingInfo.recipe(base: base, gramsPerServing: 350, count: 1.5);
      final restored = ServingInfo.fromJson(r.toJson());
      expect(restored, isNotNull);
      expect(restored!.source, 'recipe');
      expect(restored.gramsPerServing, 350);
      expect(restored.count, 1.5);
      expect(restored.nutrients().carbs, r.nutrients().carbs);
    });

    test('stepping works', () {
      final r = ServingInfo.recipe(base: base, gramsPerServing: 350);
      expect(r.increased().count, 1.5);
      expect(r.decreased().count, 0.5);
    });

    test('gramsPerServing is null when not provided', () {
      final r = ServingInfo.recipe(base: base);
      expect(r.gramsPerServing, isNull);
    });

    test('rowLabel with null gramsPerServing omits the weight', () {
      final r = ServingInfo.recipe(base: base);
      expect(r.rowLabel(), '1 serving');
      expect(r.copyWith(count: 2).rowLabel(), '2 × 1 serving');
    });

    test('JSON round-trip with null gramsPerServing', () {
      final r = ServingInfo.recipe(base: base, count: 1.5);
      final json = r.toJson();
      // gramsPerServing is not stored when null
      expect(json.containsKey('gramsPerServing'), isFalse);
      final restored = ServingInfo.fromJson(json);
      expect(restored, isNotNull);
      expect(restored!.source, 'recipe');
      expect(restored.gramsPerServing, isNull);
      expect(restored.count, 1.5);
    });
  });
}
