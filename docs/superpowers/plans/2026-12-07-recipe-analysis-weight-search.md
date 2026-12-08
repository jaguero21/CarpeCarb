# Recipe Analysis & Weight-Based Food Search — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add recipe analysis (paste/share a recipe, get per-serving nutrition) and weight-based food search (type "150g chicken", get pre-scaled results) to CarpeCarb.

**Architecture:** A new `analyzeRecipe` Cloud Function handles recipe text with its own Perplexity prompt (2048 tokens, 90s timeout). Weight-based search extends the existing `getMultipleCarbCounts` with an optional weight parameter. Both share the existing quota/billing infrastructure. On iOS, a share extension receives text/photos (with on-device OCR via Apple Vision) and writes to the App Group for passive pickup. A new `ServingInfo.recipe()` variant stores per-serving base nutrients plus `gramsPerServing`.

**Tech Stack:** Flutter/Dart, Firebase Cloud Functions (Node.js), Perplexity API (sonar-pro), Apple Vision (VNRecognizeTextRequest), Swift (share extension + method channel)

**Spec:** `docs/superpowers/specs/2026-12-07-recipe-analysis-weight-search-design.md`

## Global Constraints

- API keys server-side only; client talks to Cloud Functions, never directly to Perplexity or USDA.
- Share extension memory limit ~120 MB; OCR and text handoff only, no heavy processing.
- Recipe input validation: 5000-char limit (vs 100 for food). Same blocked-word list and character rules.
- Recipe analysis = 1 lookup against daily quota (firm, no variable cost).
- Backward compatibility: older app versions get `null` from `ServingInfo.fromJson` for `source: "recipe"` — acceptable.
- Package name: `carb_tracker`. Import prefix: `package:carb_tracker/`.
- Flutter tests: `flutter test`. Node tests: `cd functions && npm test`.
- No Co-Authored-By trailers on commits.

## Review Focus

1. **Recipe text with no yield info** ("Chili: 1 lb beef, 1 can beans, 1 can tomatoes"): the prompt must still return a reasonable default yield and `gramsPerServing`, not crash or return null. Test: Task 2 handler test with yield-free recipe.
2. **Weight with unsupported units** ("150 stones chicken"): the parser should return no weight (treat as plain food query), not error. Test: Task 4 parser test.
3. **OCR producing garbage text** (blurry photo, non-recipe image): the user sees the extracted text and can edit it; the Cloud Function validates and returns a sensible error if the text is unusable. Test: Task 2 input validation for nonsense text.
4. **Share extension receives multiple items** (e.g. user shares 3 photos at once): the extension should take only the first item and discard the rest. Test: manual device check.
5. **Recipe with extremely large ingredient list** (50+ ingredients): the 5000-char limit and 2048 max_tokens should handle it; if truncated, the function returns a parseable subset or a clear error. Test: Task 2 handler test with long input at the boundary.

---

### Task 1: `ServingInfo.recipe()` and `FoodSource.recipe`

**Files:**
- Modify: `lib/models/serving_info.dart` — add `ServingInfo.recipe()` constructor, `gramsPerServing` field, `isRecipe` getter
- Modify: `lib/models/food_source.dart` — add `FoodSource.recipe` variant, update `foodSourceOf`
- Test: `test/serving_info_recipe_test.dart`
- Test: `test/food_source_test.dart` (extend existing)

**Interfaces:**
- Consumes: existing `Nutrients`, `ServingInfo._()`, `FoodSource` enum
- Produces:
  - `ServingInfo.recipe({required Nutrients base, required double gramsPerServing, double count = 1})` — stored with `source: 'recipe'`
  - `ServingInfo.isRecipe` → `bool` (getter: `source == 'recipe'`)
  - `ServingInfo.gramsPerServing` → `double?` (non-null only for recipe)
  - `ServingInfo.nutrients()` for recipe: `base.scaled(count)` (same as web)
  - `ServingInfo.rowLabel()` for recipe: `"1 serving (~350 g)"` at count 1, `"2 × 1 serving (~700 g)"` at count 2
  - `ServingInfo.toJson()` / `fromJson()` round-trips with `source: 'recipe'`, `base`, `gramsPerServing`, `count`
  - `FoodSource.recipe` with `label: 'Recipe'`, `spoken: 'from a recipe'`
  - `foodSourceOf` returns `FoodSource.recipe` when `serving?.source == 'recipe'`

- [ ] **Step 1: Write `test/serving_info_recipe_test.dart`**

```dart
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
  });
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `cd /Volumes/APFS2/Developer/CarpeCarb && flutter test test/serving_info_recipe_test.dart`
Expected: compilation errors — `ServingInfo.recipe` doesn't exist yet.

- [ ] **Step 3: Add `gramsPerServing` field and `recipe()` constructor to `ServingInfo` in `lib/models/serving_info.dart`**

Add `this.gramsPerServing` to the private `_()` constructor's optional params. Add `factory ServingInfo.recipe({required Nutrients base, required double gramsPerServing, double count = 1})` that delegates to `_()` with `source: 'recipe'`. Add `bool get isRecipe => source == 'recipe'`. Update `nutrients()` to handle recipe same as web (`base!.scaled(count)`). Update `rowLabel()` for recipe: show `"1 serving (~${gramsPerServing!.round()} g)"` at count 1, with count prefix otherwise. Update `toJson()` to write `gramsPerServing` when non-null. Update `fromJson()` to handle `case 'recipe':` — read `base`, `gramsPerServing`, validate `count`. Update `copyWith` to carry `gramsPerServing`. Update `==` and `hashCode` to include `gramsPerServing`.

- [ ] **Step 4: Run test to verify it passes**

Run: `cd /Volumes/APFS2/Developer/CarpeCarb && flutter test test/serving_info_recipe_test.dart`
Expected: all pass.

- [ ] **Step 5: Add `FoodSource.recipe` and update `foodSourceOf`**

In `lib/models/food_source.dart`: add `recipe` to the enum with `label: 'Recipe'`, `spoken: 'from a recipe'`. In `foodSourceOf`, add `case 'recipe': return FoodSource.recipe;` after the existing `case 'web':`.

- [ ] **Step 6: Add recipe source test to `test/food_source_test.dart`**

Add a test that creates a `FoodItem` with `serving: ServingInfo.recipe(...)` and asserts `foodSourceOf` returns `FoodSource.recipe`. Add a test that the labels list now includes `'Recipe'`.

- [ ] **Step 7: Run all serving and food source tests**

Run: `cd /Volumes/APFS2/Developer/CarpeCarb && flutter test test/serving_info_test.dart test/serving_info_recipe_test.dart test/food_source_test.dart test/food_item_serving_test.dart`
Expected: all pass. Existing tests unchanged.

- [ ] **Step 8: Commit**

```
git add lib/models/serving_info.dart lib/models/food_source.dart test/serving_info_recipe_test.dart test/food_source_test.dart
git commit -m "feat: ServingInfo.recipe() variant and FoodSource.recipe"
```

---

### Task 2: `analyzeRecipe` Cloud Function

**Files:**
- Create: `functions/src/recipe.js` — recipe prompt, response parsing
- Modify: `functions/src/foodInput.js` — add `sanitizeRecipeInput`
- Modify: `functions/src/handlers.js` — add `analyzeRecipe` handler
- Modify: `functions/index.js` — export `analyzeRecipe` callable
- Test: `functions/test/recipe.test.js`
- Test: `functions/test/foodInput.test.js` (extend)
- Test: `functions/test/handlers.test.js` (extend)

**Interfaces:**
- Consumes: `createHandlers` deps (`checkRateLimit`, `getPremiumStatus`, `reserveLookup`, `releaseLookup`), `sanitizeFoodInput` pattern from `foodInput.js`, `notBilled`/`isNotBilled` from `perplexity.js`
- Produces:
  - `sanitizeRecipeInput(input: unknown) → string` — same rules as `sanitizeFoodInput` but 5000-char limit; throws `HttpsError("invalid-argument")` on failure
  - `analyzeRecipe(sanitized: string, apiKey: string, options?) → {name, totalYield: {amount, unit, gramsPerServing}, perServing: {carbs, protein, fat, fiber, calories}, ingredients: [{name, carbs, protein, fat, fiber, calories}], citations: string[]}`
  - `handlers.analyzeRecipe(request)` — auth, rate limit, quota, calls `analyzeRecipe`, returns result + quota
  - Callable `analyzeRecipe` in `index.js`: input `{recipe: string, tzOffsetMinutes: number}`, timeout 90s, secrets `[perplexityApiKey, ...APP_STORE_SECRETS]`

- [ ] **Step 1: Add `sanitizeRecipeInput` to `functions/src/foodInput.js`**

Same as `sanitizeFoodInput` but calls a new `validateRecipeInput(input)` that uses the same `ALLOWED`, `HAS_LETTER`, `BLOCKED` checks with a 5000-char limit (and 2-char minimum). Export both `validateRecipeInput` and `sanitizeRecipeInput`.

- [ ] **Step 2: Write recipe input validation tests in `functions/test/foodInput.test.js`**

Add tests: recipe input at 5000 chars passes, at 5001 fails; blocked words rejected; empty rejected; same character rules as food input. Verify `sanitizeRecipeInput` throws `HttpsError` on failure.

- [ ] **Step 3: Run foodInput tests**

Run: `cd /Volumes/APFS2/Developer/CarpeCarb/functions && npm test -- --test-name-pattern="recipe|Recipe"`
Expected: new tests pass, existing tests unchanged.

- [ ] **Step 4: Create `functions/src/recipe.js` with `analyzeRecipe(sanitized, apiKey, options?)`**

Same fetch/retry/billing pattern as `lookupFoods` in `perplexity.js`. Key differences:
- System prompt instructs Perplexity to parse a recipe, identify ingredients with quantities, determine yield (default to 1 serving if not specified, estimate `gramsPerServing`), and return the JSON shape from the spec.
- `max_tokens: 2048`, `temperature: 0.1`.
- Response parsing: extract JSON object (not array) with `name`, `totalYield`, `perServing`, `ingredients`. Validate `perServing.carbs` is a number ≥ 0 (same `parseNum` pattern). If `totalYield.gramsPerServing` is missing, default to `null` (the client handles it).
- Return `{name, totalYield, perServing, ingredients, citations}`.

- [ ] **Step 5: Write `functions/test/recipe.test.js`**

Test: a well-formed Perplexity response is parsed correctly. Test: a response with no yield info gets a default. Test: a truncated response (finish_reason: "length") throws a clear error. Test: a 429 retries once. Test: billing markers (`notBilled`) work the same as `lookupFoods`. Test: `perServing.carbs` null → throws "Could not analyze recipe".

- [ ] **Step 6: Run recipe tests**

Run: `cd /Volumes/APFS2/Developer/CarpeCarb/functions && npm test -- --test-name-pattern="recipe|analyzeRecipe"`
Expected: all pass.

- [ ] **Step 7: Add `analyzeRecipe` handler to `functions/src/handlers.js`**

Inside `createHandlers`, add `async function analyzeRecipe(request)` following the same pattern as `getMultipleCarbCounts`: auth check, rate limit (20/min), `sanitizeRecipeInput(data.recipe)`, premium check, `reserveLookup`, call `deps.analyzeRecipe(sanitized)`, release on `isNotBilled` error, return `{...result, quota}`. Add `analyzeRecipe` to `deps` typedef and to the returned object. Add `deps.analyzeRecipe` injection point.

- [ ] **Step 8: Add handler tests to `functions/test/handlers.test.js`**

Add: `analyzeRecipe` reserves quota for free users; premium skips quota; `notBilled` errors release the reservation; auth required.

- [ ] **Step 9: Run handler tests**

Run: `cd /Volumes/APFS2/Developer/CarpeCarb/functions && npm test -- --test-name-pattern="analyzeRecipe"`
Expected: all pass.

- [ ] **Step 10: Wire `analyzeRecipe` callable in `functions/index.js`**

Add `const { analyzeRecipe } = require("./src/recipe");` import. In `getHandlers()`, add `analyzeRecipe: (sanitized) => analyzeRecipe(sanitized, perplexityApiKey.value())` to the deps passed to `createHandlers`. Export `exports.analyzeRecipe = onCall({ secrets: [perplexityApiKey, ...APP_STORE_SECRETS], timeoutSeconds: 90 }, (request) => getHandlers().analyzeRecipe(request));`.

- [ ] **Step 11: Run all function tests**

Run: `cd /Volumes/APFS2/Developer/CarpeCarb/functions && npm test`
Expected: all pass.

- [ ] **Step 12: Commit**

```
git add functions/src/recipe.js functions/src/foodInput.js functions/src/handlers.js functions/index.js functions/test/recipe.test.js functions/test/foodInput.test.js functions/test/handlers.test.js
git commit -m "feat: analyzeRecipe Cloud Function with recipe-specific prompt"
```

---

### Task 3: Recipe service and input validation (Dart client)

**Files:**
- Create: `lib/services/recipe_service.dart` — Cloud Function client for `analyzeRecipe`
- Modify: `lib/utils/input_validation.dart` — add `validateRecipeInput`
- Test: `test/recipe_service_test.dart`
- Test: `test/input_validation_test.dart` (extend)

**Interfaces:**
- Consumes: `InputValidation.sanitizeForApi`, `FirebaseAuth`, `ServerQuota.fromJson`, `ServingInfo.recipe()` from Task 1, `Nutrients`, `FoodItem`, `parseCallableError` from `lookup_api.dart`
- Produces:
  - `InputValidation.validateRecipeInput(String input) → String?` — same rules, 5000-char limit
  - `RecipeResult` class: `name: String`, `totalYield: RecipeYield`, `perServing: Nutrients`, `ingredients: List<RecipeIngredient>`, `citations: List<String>`, `quota: ServerQuota?`
  - `RecipeYield` class: `amount: double`, `unit: String`, `gramsPerServing: double?`
  - `RecipeIngredient` class: `name: String`, `carbs: double`, `protein: double?`, `fat: double?`, `fiber: double?`, `calories: double?`
  - `RecipeService.analyzeRecipe(String recipeText) → Future<RecipeResult>` — validates, sanitizes, calls Cloud Function, parses response
  - `RecipeResult.toFoodItem({DateTime? now}) → FoodItem` — creates a `FoodItem` with `ServingInfo.recipe()` and details string

- [ ] **Step 1: Add `validateRecipeInput` to `lib/utils/input_validation.dart`**

Same as `validateFoodInput` but with 5000-char limit and message "Recipe is too long (max 5000 characters)". Reuse `_allowed`, `_hasLetter`, `_blocked`, `sanitizeForApi`.

- [ ] **Step 2: Add recipe validation tests to `test/input_validation_test.dart`**

Test: 5000-char recipe passes; 5001 fails with max message; blocked words rejected; empty rejected; 1 char rejected.

- [ ] **Step 3: Run input validation tests**

Run: `cd /Volumes/APFS2/Developer/CarpeCarb && flutter test test/input_validation_test.dart`
Expected: all pass.

- [ ] **Step 4: Create `lib/services/recipe_service.dart`**

`RecipeYield`, `RecipeIngredient`, `RecipeResult` data classes with `fromJson`. `RecipeService` class with `static const String _functionUrl = 'https://us-central1-carpecarb.cloudfunctions.net/analyzeRecipe'`. `analyzeRecipe(String recipeText)` method: validate via `InputValidation.validateRecipeInput`, sanitize, get Firebase ID token, POST to function URL with `{'data': {'recipe': sanitized, 'tzOffsetMinutes': ...}}`, parse response. `RecipeResult.toFoodItem()`: creates `FoodItem` with `name`, per-serving nutrients, `details: "Recipe analysis: $name. ${yield.amount} ${yield.unit}. Per serving based on ${ingredients.length} ingredients."`, `serving: ServingInfo.recipe(base: perServing, gramsPerServing: totalYield.gramsPerServing ?? 0)`, `citations`.

- [ ] **Step 5: Write `test/recipe_service_test.dart`**

Test `RecipeResult.fromJson` with a well-formed server response. Test `RecipeResult.toFoodItem()` produces a `FoodItem` with `source: 'recipe'` serving, correct details, correct nutrients. Test `RecipeYield.fromJson` with and without `gramsPerServing`. Test missing `perServing.carbs` throws.

- [ ] **Step 6: Run recipe service tests**

Run: `cd /Volumes/APFS2/Developer/CarpeCarb && flutter test test/recipe_service_test.dart`
Expected: all pass.

- [ ] **Step 7: Commit**

```
git add lib/services/recipe_service.dart lib/utils/input_validation.dart test/recipe_service_test.dart test/input_validation_test.dart
git commit -m "feat: RecipeService client and recipe input validation"
```

---

### Task 4: Weight parser and weight-aware lookup

**Files:**
- Create: `lib/utils/weight_parser.dart` — parse weight from food input
- Modify: `lib/services/lookup_api.dart` — add `weight` to request data
- Modify: `lib/services/perplexity_firebase_service.dart` — parse weight, pass to request
- Modify: `functions/src/handlers.js` — accept optional `weight` in `getMultipleCarbCounts`
- Modify: `functions/src/perplexity.js` — weight-aware prompt injection
- Modify: `functions/src/lookup.js` — thread weight through to `parseFoods`
- Test: `test/weight_parser_test.dart`
- Test: `test/lookup_api_test.dart` (extend)
- Test: `functions/test/perplexity.test.js` (extend)
- Test: `functions/test/handlers.test.js` (extend)

**Interfaces:**
- Consumes: `InputValidation.sanitizeForApi`, `lookupRequestData`, `PerplexityFirebaseService.getMultipleCarbCounts`, `handlers.getMultipleCarbCounts`, Perplexity system prompt
- Produces:
  - `ParsedWeight` class: `value: double`, `unit: String`, `foodText: String` (the input with the weight prefix removed)
  - `parseWeight(String input) → ParsedWeight?` — extracts leading weight pattern, returns null if no weight found
  - `lookupRequestData` gains optional `weight: String?` field in the returned map
  - `PerplexityFirebaseService.getMultipleCarbCounts` calls `parseWeight`, passes `weight` string to request data
  - Server `getMultipleCarbCounts` reads `data.weight`, passes to `lookupFoods` / `lookupFoodsUsda`
  - Perplexity prompt appends weight instruction when weight is present

- [ ] **Step 1: Write `test/weight_parser_test.dart`**

```dart
import 'package:carb_tracker/utils/weight_parser.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('parses grams', () {
    final r = parseWeight('150g chicken breast');
    expect(r, isNotNull);
    expect(r!.value, 150);
    expect(r.unit, 'g');
    expect(r.foodText, 'chicken breast');
  });

  test('parses "grams" spelled out', () {
    final r = parseWeight('200 grams rice');
    expect(r!.value, 200);
    expect(r.unit, 'grams');
    expect(r.foodText, 'rice');
  });

  test('parses ounces', () {
    final r = parseWeight('8 oz steak');
    expect(r!.value, 8);
    expect(r.unit, 'oz');
    expect(r.foodText, 'steak');
  });

  test('parses decimal weight', () {
    final r = parseWeight('1.5 lbs ground beef');
    expect(r!.value, 1.5);
    expect(r.unit, 'lbs');
  });

  test('no weight returns null', () {
    expect(parseWeight('chicken breast'), isNull);
    expect(parseWeight('a banana'), isNull);
  });

  test('weight not at start returns null', () {
    expect(parseWeight('chicken 150g'), isNull);
  });

  test('weightString formats for the server', () {
    final r = parseWeight('150g chicken breast');
    expect(r!.weightString, '150 g');
  });
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `cd /Volumes/APFS2/Developer/CarpeCarb && flutter test test/weight_parser_test.dart`
Expected: compilation error — file doesn't exist.

- [ ] **Step 3: Create `lib/utils/weight_parser.dart`**

`ParsedWeight` class with `value`, `unit`, `foodText`, and `String get weightString` (normalized: `"$value $normalizedUnit"`). `ParsedWeight? parseWeight(String input)` function: regex `^\s*(\d+(?:\.\d+)?)\s*(g|grams?|oz|ounces?|lbs?|pounds?|kg)\b\s*(.+)` case-insensitive. Return null on no match. `foodText` is the third capture group, trimmed.

- [ ] **Step 4: Run weight parser tests**

Run: `cd /Volumes/APFS2/Developer/CarpeCarb && flutter test test/weight_parser_test.dart`
Expected: all pass.

- [ ] **Step 5: Update `lookupRequestData` in `lib/services/lookup_api.dart`**

Add optional named parameter `String? weight`. When non-null, include `'weight': weight` in the returned map.

- [ ] **Step 6: Update `PerplexityFirebaseService.getMultipleCarbCounts`**

After sanitization, call `parseWeight(sanitizedInput)`. If result is non-null, pass `weight: result.weightString` to `lookupRequestData`. The `input` sent to the server remains the full original text (including the weight), so the AI sees the complete query.

- [ ] **Step 7: Extend `test/lookup_api_test.dart`**

Test that `lookupRequestData('150g chicken', tzOffsetMinutes: 0, weight: '150 g')` includes `'weight': '150 g'`. Test that without weight, the key is absent.

- [ ] **Step 8: Run Dart tests**

Run: `cd /Volumes/APFS2/Developer/CarpeCarb && flutter test test/weight_parser_test.dart test/lookup_api_test.dart`
Expected: all pass.

- [ ] **Step 9: Update server `getMultipleCarbCounts` in `functions/src/handlers.js`**

Read `data.weight` (optional string). If present, validate it's a string of ≤ 20 chars matching `^\d+(?:\.\d+)?\s*(?:g|grams?|oz|ounces?|lbs?|pounds?|kg)$`. Pass to `deps.lookupFoods(sanitized, weight)`.

- [ ] **Step 10: Update `lookupFoods` in `functions/src/perplexity.js`**

Accept optional `weight` parameter. When present, append to the system prompt: `"\n\nThe user specified a weight of ${weight}. Return nutrition values for exactly that weight. Note the weight in the details field."`.

- [ ] **Step 11: Thread weight through `lookupFoodsUsda` in `functions/src/lookup.js`**

Accept optional `weight` in the keys parameter. Pass it through to `parseFoods` and `web` calls so the AI prompt includes the weight context. When weight is present and the USDA path finds a match, the picked portion/count should approximate the requested weight.

- [ ] **Step 12: Add server tests**

In `functions/test/handlers.test.js`: test that `weight` is passed through to `lookupFoods`. In `functions/test/perplexity.test.js`: test that the system prompt includes the weight string when provided, and doesn't when absent.

- [ ] **Step 13: Run all server tests**

Run: `cd /Volumes/APFS2/Developer/CarpeCarb/functions && npm test`
Expected: all pass.

- [ ] **Step 14: Commit**

```
git add lib/utils/weight_parser.dart lib/services/lookup_api.dart lib/services/perplexity_firebase_service.dart functions/src/handlers.js functions/src/perplexity.js functions/src/lookup.js test/weight_parser_test.dart test/lookup_api_test.dart functions/test/handlers.test.js functions/test/perplexity.test.js
git commit -m "feat: weight-based food search (client + server)"
```

---

### Task 5: Serving picker recipe support

**Files:**
- Modify: `lib/widgets/serving_picker.dart` — recipe-specific labels and weight display
- Test: `test/serving_picker_test.dart` (extend)

**Interfaces:**
- Consumes: `ServingInfo.isRecipe`, `ServingInfo.gramsPerServing`, `formatCount` from Task 1
- Produces: `ServingPicker` renders recipe items with weight label: "servings (~350 g each)" instead of "servings of what was looked up"

- [ ] **Step 1: Add recipe picker tests to `test/serving_picker_test.dart`**

Test: a recipe `ServingInfo` renders "servings (~350 g each)" label. Test: the stepper buttons work. Test: accessibility labels include the weight.

- [ ] **Step 2: Run test to verify it fails**

Run: `cd /Volumes/APFS2/Developer/CarpeCarb && flutter test test/serving_picker_test.dart`
Expected: fails — recipe label not rendered.

- [ ] **Step 3: Update `ServingPicker` in `lib/widgets/serving_picker.dart`**

In the `!value.isUsda` branch (which covers both web and recipe), check `value.isRecipe`. If recipe and `gramsPerServing != null`, show `"servings (~${value.gramsPerServing!.round()} g each)"` instead of `"servings of what was looked up"`.

- [ ] **Step 4: Run serving picker tests**

Run: `cd /Volumes/APFS2/Developer/CarpeCarb && flutter test test/serving_picker_test.dart`
Expected: all pass.

- [ ] **Step 5: Commit**

```
git add lib/widgets/serving_picker.dart test/serving_picker_test.dart
git commit -m "feat: serving picker shows weight per serving for recipes"
```

---

### Task 6: Recipe input screen

**Files:**
- Create: `lib/screens/recipe_input_screen.dart` — paste/edit text, analyze, show results, log
- Modify: `lib/main.dart` — add Recipe button to home screen
- Test: `test/recipe_input_screen_test.dart`

**Interfaces:**
- Consumes: `RecipeService.analyzeRecipe` from Task 3, `RecipeResult.toFoodItem` from Task 3, `ServingPicker` from Task 5, `ServingInfo.recipe()` from Task 1, `InputValidation.validateRecipeInput` from Task 3, `PremiumService` for quota display, app theme/colors
- Produces:
  - `RecipeInputScreen` — a `StatefulWidget` pushed via `Navigator.push`, returns a `FoodItem?` on pop (non-null if the user logged it)
  - Three states: input (text field + Analyze button), loading (progress indicator), result (name, yield, nutrients, ingredient breakdown, serving picker, Log button)

- [ ] **Step 1: Create `lib/screens/recipe_input_screen.dart`**

`RecipeInputScreen` StatefulWidget. States: `_input`, `_loading`, `_result`. Input state: `TextField` with `maxLines: null`, `maxLength: 5000`, hintText "Paste your recipe here...". Validate on submit with `InputValidation.validateRecipeInput`. "Analyze" button calls `RecipeService().analyzeRecipe(text)`, transitions to loading. Loading: `CircularProgressIndicator` with "Analyzing recipe..." text. Result: displays `RecipeResult.name` as title, yield as subtitle ("Makes 6 servings"), per-serving macros (carbs prominent, others in macro row), collapsible ingredient list, `ServingPicker` with the recipe's `ServingInfo`, "Log" button. Log creates `FoodItem` via `RecipeResult.toFoodItem()`, adjusts with current serving picker count, pops with the food item. Error handling: catch `UserFacingException` and `DailyLimitReachedException`, show in a snackbar, return to input state.

- [ ] **Step 2: Write `test/recipe_input_screen_test.dart`**

Widget test: renders text field and Analyze button in input state. Test: Analyze button is disabled when text is empty. Test: tapping Log returns a FoodItem (mock the service).

- [ ] **Step 3: Run test**

Run: `cd /Volumes/APFS2/Developer/CarpeCarb && flutter test test/recipe_input_screen_test.dart`
Expected: all pass.

- [ ] **Step 4: Add Recipe button to home screen in `lib/main.dart`**

Near the existing food input area, add an icon button or text link ("Recipe") that pushes `RecipeInputScreen`. When it pops with a non-null `FoodItem`, add it to the food list using the same `_addFoodItem` / `_logFoodItem` path as the regular lookup.

- [ ] **Step 5: Run existing home screen tests**

Run: `cd /Volumes/APFS2/Developer/CarpeCarb && flutter test`
Expected: all pass. No existing behavior broken.

- [ ] **Step 6: Commit**

```
git add lib/screens/recipe_input_screen.dart lib/main.dart test/recipe_input_screen_test.dart
git commit -m "feat: recipe input screen with analyze, results, and logging"
```

---

### Task 7: OCR method channel (Apple Vision)

**Files:**
- Create: `ios/Runner/OcrChannel.swift` — Apple Vision OCR via method channel
- Create: `lib/services/ocr_channel.dart` — Dart side of the method channel
- Modify: `ios/Runner/AppDelegate.swift` — register `OcrChannel`
- Test: `test/ocr_channel_test.dart` (method channel mock)

**Interfaces:**
- Consumes: `FlutterMethodChannel` pattern (same as `CloudSyncChannel`, `SiriBufferChannel`), `VNRecognizeTextRequest` from Apple Vision
- Produces:
  - `OcrChannel` (Swift): registered as `"com.carpecarb/ocr"`, handles `recognizeText` method with `imagePath: String` argument, returns recognized text as `String`
  - `OcrChannel` (Dart): `static Future<String?> recognizeText(String imagePath)` — calls the method channel, returns extracted text or null on failure

- [ ] **Step 1: Create `ios/Runner/OcrChannel.swift`**

A `FlutterPlugin`-conforming class. Register method channel `"com.carpecarb/ocr"`. Handle `"recognizeText"` call: read `imagePath` from args, load image from path, create `VNRecognizeTextRequest` with `.accurate` recognition level, perform request on the image, concatenate recognized text blocks, return via `result()`. Handle errors gracefully — return `FlutterError` on failure.

- [ ] **Step 2: Create `lib/services/ocr_channel.dart`**

```dart
import 'package:flutter/services.dart';

class OcrChannel {
  static const _channel = MethodChannel('com.carpecarb/ocr');

  static Future<String?> recognizeText(String imagePath) async {
    try {
      final result = await _channel.invokeMethod<String>('recognizeText', {'imagePath': imagePath});
      return result;
    } on PlatformException {
      return null;
    }
  }
}
```

- [ ] **Step 3: Register in `ios/Runner/AppDelegate.swift`**

In `didInitializeImplicitFlutterEngine`, after the existing channel registrations, add `OcrChannel.register(with: registrar)` using the same registrar pattern.

- [ ] **Step 4: Write `test/ocr_channel_test.dart`**

Mock the method channel. Test: `recognizeText` returns the mocked string. Test: `PlatformException` returns null.

- [ ] **Step 5: Run test**

Run: `cd /Volumes/APFS2/Developer/CarpeCarb && flutter test test/ocr_channel_test.dart`
Expected: all pass.

- [ ] **Step 6: Commit**

```
git add ios/Runner/OcrChannel.swift lib/services/ocr_channel.dart ios/Runner/AppDelegate.swift test/ocr_channel_test.dart
git commit -m "feat: Apple Vision OCR method channel"
```

---

### Task 8: iOS share extension

**Files:**
- Create: `ios/CarpeCarb Share/ShareViewController.swift` — share extension entry point
- Create: `ios/CarpeCarb Share/Info.plist` — extension config
- Modify: `ios/Runner.xcodeproj` — add share extension target, link CarbShared
- Modify: `lib/main.dart` — check for shared recipe text on `didBecomeActive`
- Modify: `lib/config/storage_keys.dart` — add `sharedRecipeText` key

**Interfaces:**
- Consumes: `CarbShared` package (for `CarbDataStore.appGroupID`), `NSExtensionContext`, `VNRecognizeTextRequest`, `StorageKeys.appGroupId`
- Produces:
  - `ShareViewController` (Swift): receives `public.plain-text` or `public.image` items. For text: writes to App Group UserDefaults at `sharedRecipeText` key. For images: runs `VNRecognizeTextRequest` on-device, writes extracted text to the same key. Dismisses after writing.
  - `StorageKeys.sharedRecipeText` = `'sharedRecipeText'`
  - On `didBecomeActive` in `main.dart`: check App Group for `sharedRecipeText`, if present, read and clear it, push `RecipeInputScreen` pre-filled with the text.

- [ ] **Step 1: Add `sharedRecipeText` to `lib/config/storage_keys.dart`**

Add `static const String sharedRecipeText = 'sharedRecipeText';` in the HomeWidget / UserDefaults section.

- [ ] **Step 2: Create `ios/CarpeCarb Share/ShareViewController.swift`**

`SLComposeServiceViewController` subclass (or `UIViewController` with `NSExtensionContext`). In `didSelectPost` / item provider handling: check `hasItemConformingToTypeIdentifier` for `public.plain-text` and `public.image`. For text: load the string, write to `UserDefaults(suiteName: "group.com.carpecarb.shared")` at key `"sharedRecipeText"`. For image: load the `UIImage`, run `VNRecognizeTextRequest` with `.accurate` level, concatenate results, write to the same key. Call `extensionContext?.completeRequest(returningItems: nil)`.

- [ ] **Step 3: Create `ios/CarpeCarb Share/Info.plist`**

Configure `NSExtension` with `NSExtensionPointIdentifier: com.apple.share-services`, `NSExtensionActivationRule` accepting `public.plain-text` and `public.image` with max 1 item.

- [ ] **Step 4: Add share extension target to Xcode project**

Add a new "Share Extension" target named "CarpeCarb Share" in `Runner.xcodeproj`. Set the App Group entitlement to `group.com.carpecarb.shared`. Link `CarbShared` package. Set deployment target to match the main app.

- [ ] **Step 5: Add shared recipe text pickup to `lib/main.dart`**

In the existing `didChangeAppLifecycleState` or `didBecomeActive` handler, after the Siri import check, read `sharedRecipeText` from HomeWidget (App Group UserDefaults). If non-empty, clear the key, then push `RecipeInputScreen` with the text pre-filled. `RecipeInputScreen` accepts an optional `initialText` parameter for this.

- [ ] **Step 6: Update `RecipeInputScreen` to accept `initialText`**

Add `final String? initialText` to the constructor. If provided, pre-fill the text field and set the controller's initial value.

- [ ] **Step 7: Build the iOS project to verify compilation**

Run: `cd /Volumes/APFS2/Developer/CarpeCarb && flutter build ios --no-codesign`
Expected: compiles without errors.

- [ ] **Step 8: Commit**

```
git add ios/CarpeCarb\ Share/ lib/config/storage_keys.dart lib/main.dart lib/screens/recipe_input_screen.dart ios/Runner.xcodeproj
git commit -m "feat: share extension for recipe text and photos with OCR"
```

---

### Task 9: Source tag and full integration

**Files:**
- Modify: `lib/widgets/source_tag.dart` — handle `FoodSource.recipe` display if needed
- Test: `test/source_tag_test.dart` (extend)
- Run full test suites

**Interfaces:**
- Consumes: all prior tasks
- Produces: `FoodSource.recipe` renders as "Recipe" tag in the food card

- [ ] **Step 1: Check `source_tag.dart` for exhaustive switch**

Read `lib/widgets/source_tag.dart`. If it switches on `FoodSource` values, add the `recipe` case. The tag text is `FoodSource.recipe.label` ("Recipe") with the same styling pattern as the others.

- [ ] **Step 2: Extend `test/source_tag_test.dart`**

Test that a food with `FoodSource.recipe` renders a "Recipe" tag.

- [ ] **Step 3: Run the source tag test**

Run: `cd /Volumes/APFS2/Developer/CarpeCarb && flutter test test/source_tag_test.dart`
Expected: pass.

- [ ] **Step 4: Run full Flutter test suite**

Run: `cd /Volumes/APFS2/Developer/CarpeCarb && flutter test`
Expected: all pass.

- [ ] **Step 5: Run full Cloud Function test suite**

Run: `cd /Volumes/APFS2/Developer/CarpeCarb/functions && npm test`
Expected: all pass.

- [ ] **Step 6: Commit**

```
git add lib/widgets/source_tag.dart test/source_tag_test.dart
git commit -m "feat: Recipe source tag and full integration"
```
