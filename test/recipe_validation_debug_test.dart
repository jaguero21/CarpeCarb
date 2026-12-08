import 'dart:convert';

import 'package:carb_tracker/services/recipe_service.dart';
import 'package:carb_tracker/utils/input_validation.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('real recipe from user', () {
    const recipe = '''Classic Stovetop Creamed Corn
* Prep Time: 5 minutes
* Cook Time: 15 minutes
* Total Time: 20 minutes
* Servings: 8 servings
* Difficulty: Easy [1]

Ingredients
* 2 tablespoons salted butter
* \u00bc cup yellow onion, finely diced
* 2 tablespoons all-purpose flour
* \u00bd teaspoon sea salt
* \u00bd teaspoon white pepper (or black pepper)
* 1 cup heavy cream
* 1 cup whole milk
* 2 teaspoons granulated sugar
* 28 ounces frozen whole kernel corn (or about 5 cups fresh)
* \u00bd cup Parmesan cheese, grated
* Fresh thyme, for garnish (optional) [1]

Instructions
1. Saut\u00e9 the aromatics: Melt the butter in a 12-inch skillet over medium heat. Add the diced onions and cook, stirring occasionally, until translucent (about 3 to 4 minutes). [1]
2. Make the roux: Stir in the flour, salt, and pepper, cooking for 1 minute to remove the raw flour taste. [1]
3. Build the cream base: Slowly whisk in the heavy cream, whole milk, and sugar until smooth. [1]
4. Simmer the corn: Add the corn kernels and bring to a gentle simmer over medium heat. Cook, stirring regularly so the dairy does not scorch on the bottom, until the sauce begins to thicken (about 8 to 10 minutes). [1]
5. Blend for texture: Scoop 1 cup of the corn mixture into a blender (or use an immersion blender directly in the pan) and pulse until smooth. Stir the puree back into the skillet. [1]
6. Finish and serve: Remove from heat, stir in the grated Parmesan cheese until melted, adjust seasoning to taste, and garnish with fresh thyme. [1]

Pro Tips & Variations
* Using fresh corn: If using fresh corn on the cob, stand the shucked cob upright in a large bowl, slice off the kernels, and then run the back of your knife down the cob to scrape out the sweet "corn milk" to add straight into the pan.
* Steakhouse richness: Stir in 2 to 4 ounces of cubed cream cheese at the end for an extra-thick, velvety texture.
* Flavor boosters: Fold in crispy crumbled bacon, diced jalape\u00f1os, or a pinch of cayenne pepper right before serving. [1, 2, 3, 4, 5]''';

    final error = InputValidation.validateRecipeInput(recipe);
    if (error != null) {
      // Find the offending character
      final normalized = InputValidation.sanitizeRecipeForApi(recipe);
      for (int i = 0; i < normalized.length; i++) {
        final c = normalized[i];
        final code = c.codeUnitAt(0);
        final singleCharTest = RegExp(
          r"""^[\p{L}\p{M}\p{N} \-,.()&%'/"+\n\r\t:;!?*#@°×\[\]{}=~|\\/<>_^]$""",
          unicode: true,
        );
        if (!singleCharTest.hasMatch(c)) {
          print('REJECTED char at $i: "${c}" (U+${code.toRadixString(16).padLeft(4, '0')})');
        }
      }
    }
    expect(error, isNull, reason: 'Recipe should pass validation, got: $error');
  });

  test('recipe with non-breaking spaces from web paste', () {
    // U+00A0 non-breaking space between "5" and "minutes"
    const recipe = 'Prep Time: 5\u00A0minutes\n* 2 tablespoons butter';
    final error = InputValidation.validateRecipeInput(recipe);
    expect(error, isNull, reason: 'Non-breaking spaces should be normalized');
  });

  test('recipe with zero-width characters from web paste', () {
    const recipe = '1 cup flour\u200B\n2 eggs\u200D\n3 cups milk\uFEFF';
    final error = InputValidation.validateRecipeInput(recipe);
    expect(error, isNull, reason: 'Zero-width chars should be stripped');
  });

  test('RecipeResult.fromJson parses real Cloud Function response', () {
    const responseBody = '{"result":{"name":"Classic Stovetop Creamed Corn","totalYield":{"amount":8,"unit":"servings","gramsPerServing":148},"perServing":{"carbs":33.1,"protein":7.6,"fat":15.8,"fiber":2.7,"calories":299},"ingredients":[{"name":"salted butter, 2 tablespoons","carbs":0,"protein":0.2,"fat":23,"fiber":0,"calories":204},{"name":"yellow onion, diced, 1/2 cup","carbs":7,"protein":1.5,"fat":0.1,"fiber":1.5,"calories":32}],"citations":["USDA FoodData Central"],"quota":{"premium":false,"used":1,"limit":4,"dayKey":"2026-12-08"}}}';
    final decoded = jsonDecode(responseBody);
    final result = RecipeResult.fromJson(decoded);
    expect(result.name, 'Classic Stovetop Creamed Corn');
    expect(result.perServing.carbs, 33.1);
    expect(result.totalYield.amount, 8);
    expect(result.ingredients.length, 2);
  });
}
