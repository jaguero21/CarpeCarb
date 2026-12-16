import 'package:carb_tracker/models/serving_info.dart';
import 'package:carb_tracker/services/recipe_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // ---------------------------------------------------------------------------
  // A well-formed server response (callable wrapper puts payload under 'result')
  // ---------------------------------------------------------------------------
  const Map<String, dynamic> _wellFormed = {
    'result': {
      'name': 'Turkey Chili',
      'totalYield': {'amount': 6, 'unit': 'servings', 'gramsPerServing': 350.0},
      'perServing': {
        'carbs': 32.5,
        'protein': 28.0,
        'fat': 12.3,
        'fiber': 8.1,
        'calories': 350.0,
      },
      'ingredients': [
        {
          'name': 'Ground turkey',
          'carbs': 0.0,
          'protein': 22.0,
          'fat': 8.0,
          'fiber': 0.0,
          'calories': 165.0,
        },
        {
          'name': 'Kidney beans',
          'carbs': 20.0,
          'protein': 7.6,
          'fat': 0.5,
          'fiber': 6.4,
          'calories': 112.0,
        },
      ],
      'citations': ['https://example.com/nutrition'],
      'quota': {'premium': false, 'used': 2, 'limit': 5, 'dayKey': '2026-12-07'},
    },
  };

  group('RecipeYield.fromJson', () {
    test('parses all fields including gramsPerServing', () {
      final y = RecipeYield.fromJson(
          {'amount': 6, 'unit': 'servings', 'gramsPerServing': 350.0});
      expect(y.amount, 6.0);
      expect(y.unit, 'servings');
      expect(y.gramsPerServing, 350.0);
    });

    test('parses without gramsPerServing', () {
      final y = RecipeYield.fromJson({'amount': 4, 'unit': 'cups'});
      expect(y.amount, 4.0);
      expect(y.unit, 'cups');
      expect(y.gramsPerServing, isNull);
    });

    test('defaults missing amount to 1 and missing unit to servings', () {
      final y = RecipeYield.fromJson({'unit': 'servings'});
      expect(y.amount, 1.0);
      expect(y.unit, 'servings');

      final y2 = RecipeYield.fromJson({'amount': 4});
      expect(y2.amount, 4.0);
      expect(y2.unit, 'servings');
    });

    test('throws on non-map input', () {
      expect(
        () => RecipeYield.fromJson('bad'),
        throwsA(isA<Exception>()),
      );
    });

    test('copyWith updates gramsPerServing', () {
      const y = RecipeYield(
        amount: 8,
        unit: 'servings',
        gramsPerServing: 200,
      );
      final scaled = y.copyWith(
        amount: 4,
        gramsPerServing: 400,
      );
      expect(scaled.gramsPerServing, 400);
      expect(scaled.amount, 4);
      expect(scaled.unit, 'servings');
    });
  });

  group('RecipeIngredient.fromJson', () {
    test('parses all fields', () {
      final i = RecipeIngredient.fromJson({
        'name': 'Oats',
        'carbs': 27.0,
        'protein': 5.0,
        'fat': 3.0,
        'fiber': 4.0,
        'calories': 150.0,
      });
      expect(i.name, 'Oats');
      expect(i.carbs, 27.0);
      expect(i.protein, 5.0);
    });

    test('parses with optional fields absent', () {
      final i = RecipeIngredient.fromJson({'name': 'Salt', 'carbs': 0.0});
      expect(i.name, 'Salt');
      expect(i.carbs, 0.0);
      expect(i.protein, isNull);
    });
  });

  group('RecipeResult.fromJson', () {
    test('parses a well-formed server response', () {
      final r = RecipeResult.fromJson(_wellFormed);
      expect(r.name, 'Turkey Chili');
      expect(r.totalYield.amount, 6.0);
      expect(r.totalYield.unit, 'servings');
      expect(r.totalYield.gramsPerServing, 350.0);
      expect(r.perServing.carbs, 32.5);
      expect(r.perServing.protein, 28.0);
      expect(r.perServing.fat, 12.3);
      expect(r.perServing.fiber, 8.1);
      expect(r.perServing.calories, 350.0);
      expect(r.ingredients.length, 2);
      expect(r.ingredients[0].name, 'Ground turkey');
      expect(r.citations, ['https://example.com/nutrition']);
      expect(r.quota, isNotNull);
      expect(r.quota!.premium, isFalse);
      expect(r.quota!.used, 2);
    });

    test('parses when payload is under data key', () {
      final wrapped = {'data': _wellFormed['result']};
      final r = RecipeResult.fromJson(wrapped);
      expect(r.name, 'Turkey Chili');
    });

    test('throws when perServing.carbs is missing', () {
      final bad = {
        'result': {
          'name': 'Bad Recipe',
          'totalYield': {'amount': 2, 'unit': 'servings'},
          'perServing': {'protein': 10.0}, // carbs missing
          'ingredients': [],
          'citations': [],
        }
      };
      expect(() => RecipeResult.fromJson(bad), throwsA(isA<Exception>()));
    });

    test('throws on non-map input', () {
      expect(() => RecipeResult.fromJson(null), throwsA(isA<Exception>()));
      expect(() => RecipeResult.fromJson('bad'), throwsA(isA<Exception>()));
    });

    test('throws when result key is absent', () {
      expect(
        () => RecipeResult.fromJson({'other': 'value'}),
        throwsA(isA<Exception>()),
      );
    });
  });

  group('RecipeResult.toFoodItem', () {
    late RecipeResult result;
    late DateTime fixed;

    setUp(() {
      result = RecipeResult.fromJson(_wellFormed);
      fixed = DateTime(2026, 12, 7, 12, 0);
    });

    test('serving source is recipe', () {
      final item = result.toFoodItem(now: fixed);
      expect(item.serving, isNotNull);
      expect(item.serving!.source, 'recipe');
      expect(item.serving!.isRecipe, isTrue);
    });

    test('gramsPerServing is set from totalYield', () {
      final item = result.toFoodItem(now: fixed);
      expect(item.serving!.gramsPerServing, 350.0);
    });

    test('nutrients match perServing', () {
      final item = result.toFoodItem(now: fixed);
      expect(item.carbs, 32.5);
      expect(item.protein, 28.0);
      expect(item.fat, 12.3);
      expect(item.fiber, 8.1);
      expect(item.calories, 350.0);
    });

    test('details string contains recipe name, yield and ingredient count', () {
      final item = result.toFoodItem(now: fixed);
      expect(item.details, contains('Turkey Chili'));
      expect(item.details, contains('6'));
      expect(item.details, contains('servings'));
      expect(item.details, contains('2 ingredients'));
    });

    test('details matches exact format', () {
      final item = result.toFoodItem(now: fixed);
      expect(item.details,
          'Recipe analysis: Turkey Chili. 6.0 servings. Per serving based on 2 ingredients.');
    });

    test('citations are carried through', () {
      final item = result.toFoodItem(now: fixed);
      expect(item.citations, ['https://example.com/nutrition']);
    });

    test('name matches recipe name', () {
      final item = result.toFoodItem(now: fixed);
      expect(item.name, 'Turkey Chili');
    });

    test('serving base nutrients match perServing', () {
      final item = result.toFoodItem(now: fixed);
      final base = item.serving!.base!;
      expect(base.carbs, 32.5);
      expect(base.protein, 28.0);
    });

    test('gramsPerServing is null when totalYield has no gramsPerServing', () {
      final noGrams = {
        'result': {
          'name': 'Simple Salad',
          'totalYield': {'amount': 2, 'unit': 'bowls'},
          'perServing': {'carbs': 5.0, 'protein': 1.0, 'fat': 0.5, 'calories': 30.0},
          'ingredients': [
            {'name': 'Lettuce', 'carbs': 2.0},
          ],
          'citations': [],
        }
      };
      final r = RecipeResult.fromJson(noGrams);
      final item = r.toFoodItem(now: fixed);
      // gramsPerServing should be null (not 0) when the server doesn't return it.
      expect(item.serving!.gramsPerServing, isNull);
    });

    test('serving.nutrients() returns perServing for count=1', () {
      final item = result.toFoodItem(now: fixed);
      final n = item.serving!.nutrients();
      expect(n.carbs, 32.5);
      expect(n.protein, 28.0);
    });
  });
}
