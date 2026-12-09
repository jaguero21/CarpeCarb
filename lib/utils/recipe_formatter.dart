import '../services/recipe_service.dart';

/// Formats recipe data for sharing to other apps.
class RecipeFormatter {
  RecipeFormatter._();

  /// Both the original recipe text and the nutrition breakdown.
  static String formatRecipeAndNutrition(String recipeText, RecipeResult result) {
    final buf = StringBuffer()
      ..writeln(result.name)
      ..writeln()
      ..writeln(recipeText)
      ..writeln()
      ..writeln('---')
      ..writeln(_nutritionBlock(result));
    return buf.toString().trimRight();
  }

  /// Just the recipe name and original text.
  static String formatRecipeOnly(String recipeText, RecipeResult result) {
    final buf = StringBuffer()
      ..writeln(result.name)
      ..writeln()
      ..write(recipeText);
    return buf.toString().trimRight();
  }

  /// Just the recipe name and nutrition breakdown.
  static String formatNutritionOnly(RecipeResult result) {
    final buf = StringBuffer()
      ..writeln(result.name)
      ..writeln()
      ..writeln(_nutritionBlock(result));
    return buf.toString().trimRight();
  }

  static String _nutritionBlock(RecipeResult result) {
    final n = result.perServing;
    final macros = <String>['Carbs: ${_fmt(n.carbs)}g'];
    if (n.protein != null) macros.add('Protein: ${_fmt(n.protein!)}g');
    if (n.fat != null) macros.add('Fat: ${_fmt(n.fat!)}g');
    if (n.fiber != null) macros.add('Fiber: ${_fmt(n.fiber!)}g');

    final buf = StringBuffer()
      ..writeln('Nutrition (per serving):')
      ..writeln(macros.join(' | '));
    if (n.calories != null) {
      buf.writeln('Calories: ${n.calories!.round()}');
    }
    buf
      ..writeln('Makes ${_yieldStr(result)}')
      ..writeln()
      ..write('Analyzed by CarpeCarb');
    return buf.toString();
  }

  static String _yieldStr(RecipeResult result) {
    final a = result.totalYield.amount;
    final amountStr = a == a.roundToDouble() ? a.toInt().toString() : a.toString();
    return '$amountStr ${result.totalYield.unit}';
  }

  static String _fmt(double v) => v.toStringAsFixed(1);
}
