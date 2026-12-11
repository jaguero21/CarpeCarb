import 'package:carb_tracker/models/serving_info.dart';
import 'package:carb_tracker/services/recipe_service.dart';
import 'package:carb_tracker/utils/recipe_formatter.dart';
import 'package:flutter_test/flutter_test.dart';

RecipeResult _makeResult({
  String name = 'Turkey Chili',
  double amount = 6,
  String unit = 'servings',
  double carbs = 32.5,
  double? protein = 28.0,
  double? fat = 12.3,
  double? fiber = 8.1,
  double? calories = 350.0,
}) =>
    RecipeResult(
      name: name,
      totalYield: RecipeYield(amount: amount, unit: unit),
      perServing: Nutrients(
        carbs: carbs,
        protein: protein,
        fat: fat,
        fiber: fiber,
        calories: calories,
      ),
      ingredients: const [],
      citations: const [],
      quota: null,
    );

void main() {
  const recipeText = '1 lb ground turkey\n1 can kidney beans\n1 can diced tomatoes';

  group('RecipeFormatter', () {
    test('formatRecipeAndNutrition includes name, recipe text, macros, yield, and attribution', () {
      final result = _makeResult();
      final output = RecipeFormatter.formatRecipeAndNutrition(recipeText, result);

      expect(output, contains('Turkey Chili'));
      expect(output, contains(recipeText));
      expect(output, contains('---'));
      expect(output, contains('Carbs: 32.5g'));
      expect(output, contains('Protein: 28.0g'));
      expect(output, contains('Fat: 12.3g'));
      expect(output, contains('Fiber: 8.1g'));
      expect(output, contains('Calories: 350'));
      expect(output, contains('Makes 6 servings'));
      expect(output, contains('Analyzed by CarpeCarb'));
    });

    test('formatNutritionOnly omits recipe text', () {
      final result = _makeResult();
      final output = RecipeFormatter.formatNutritionOnly(result);

      expect(output, contains('Turkey Chili'));
      expect(output, contains('Carbs: 32.5g'));
      expect(output, contains('Makes 6 servings'));
      expect(output, isNot(contains(recipeText)));
    });

    test('formatRecipeOnly omits nutrition section', () {
      final result = _makeResult();
      final output = RecipeFormatter.formatRecipeOnly(recipeText, result);

      expect(output, contains('Turkey Chili'));
      expect(output, contains(recipeText));
      expect(output, isNot(contains('Carbs:')));
      expect(output, isNot(contains('Analyzed by CarpeCarb')));
    });

    test('nil optional nutrients are omitted, not shown as null', () {
      final result = _makeResult(
        protein: null,
        fat: null,
        fiber: null,
        calories: null,
      );
      final output = RecipeFormatter.formatRecipeAndNutrition(recipeText, result);

      expect(output, contains('Carbs: 32.5g'));
      expect(output, isNot(contains('Protein')));
      expect(output, isNot(contains('Fat')));
      expect(output, isNot(contains('Fiber')));
      expect(output, isNot(contains('Calories')));
      expect(output, isNot(contains('null')));
    });

    test('yield with integer amount omits decimal', () {
      final result = _makeResult(amount: 4);
      final output = RecipeFormatter.formatRecipeAndNutrition(recipeText, result);

      expect(output, contains('Makes 4 servings'));
      expect(output, isNot(contains('4.0')));
    });

    test('yield with fractional amount keeps decimal', () {
      final result = _makeResult(amount: 2.5);
      final output = RecipeFormatter.formatRecipeAndNutrition(recipeText, result);

      expect(output, contains('Makes 2.5 servings'));
    });
  });
}
