# Recipe Analysis & Weight-Based Food Search — Design

**Date:** 2026-12-07
**Status:** Draft

## Intent

CarpeCarb users track carbs for individual foods. Two gaps remain:

1. **Recipes.** A user cooks something from a recipe and wants to log a serving
   of the finished dish, not each ingredient separately. Today there's no way
   to do that — they'd have to look up each ingredient, do the math, and enter
   the total manually.

2. **Weight-based lookup.** A user weighs a food (150 g chicken breast) and
   wants the lookup to return nutrition for that specific weight. Today the
   lookup returns a generic serving, and the user adjusts after the fact with
   the serving picker.

Both features serve carb-conscious users who cook at home or weigh food — the
same audience that already uses the serving picker.

## Goals

- A user can paste a recipe (or share one from another app as text or photo),
  get a per-serving nutrition breakdown, and log it as one food item.
- A user can type a food with a weight ("150g chicken breast") and get nutrition
  pre-scaled to that weight.
- Both features produce standard `FoodItem` + `ServingInfo` objects, so every
  existing reader (day total, widget, Health, iCloud, older app versions) works
  unchanged.
- Premium with a free taste: same quota model as current lookups.

## Non-goals

- URL import (scraping recipe websites).
- Manual ingredient-by-ingredient entry in-app (the user pastes or shares the
  full recipe text).
- Recipe storage / cookbook. A recipe logs as a food item. The user can save it
  to Favorites for reuse, same as any other food.
- Meal planning or batch cooking workflows.

## Anti-goals

- Logging each ingredient as a separate food item. The recipe is one item.
- Requiring the user to specify yield or serving size before the lookup. The
  AI should infer yield from the recipe text ("serves 6", "makes 12 cookies")
  and return a default; the serving picker adjusts from there.

## Constraints

- API keys stay server-side (Cloud Function proxy). No new client-side API
  dependencies beyond Apple Vision for OCR.
- The share extension runs in a separate process with limited memory (~120 MB).
  It receives the shared content, extracts text (OCR if photo), and passes it
  to the main app. No heavy processing in the extension.
- The existing Perplexity system prompt is 1024 max_tokens. Recipe analysis
  needs more output (ingredient breakdown + totals). A separate prompt/function
  or higher token limit is needed.
- Input validation: recipe text is longer than a food name (100-char limit
  today). The recipe path needs its own validation with a higher limit.

## Approaches considered

### Approach A: Single Cloud Function, prompt branching

Add a `mode` parameter to `getMultipleCarbCounts`: `"food"` (default),
`"recipe"`, or `"food_weight"`. The Cloud Function switches the system prompt
based on mode. Recipe mode gets a different prompt and higher max_tokens.
Weight mode adds the weight to the user message.

**Tradeoff:** Simplest server change. The existing function already handles
auth, rate limiting, quota, and billing. But the function grows in complexity,
and recipe analysis may need a longer timeout (the AI has more work to do).

### Approach B: Separate Cloud Function for recipes

A new `analyzeRecipe` callable alongside `getMultipleCarbCounts`. It has its
own prompt, timeout (longer), and max_tokens. Weight-based search stays in the
existing function (small prompt change). Both share the same quota and billing
infrastructure.

**Tradeoff:** Cleaner separation. Recipe analysis can have its own timeout
(90s vs 60s) and token budget without affecting regular lookups. More code to
deploy, but the handlers/quota/billing are already factored for reuse.

### Approach C: Client-side recipe parsing + multiple lookups

The client splits the recipe into individual ingredients, looks up each one
through the existing function, and totals them. No server change.

**Tradeoff:** Unreliable parsing (ingredient text is messy), multiple API
calls per recipe (quota/cost), and the client has to do yield math. Worse
results for less effort saved.

### Chosen: Approach B — separate Cloud Function for recipes

Approach B keeps the concerns clean. Recipe analysis is a different task from
food lookup (longer input, structured multi-part output, different prompt,
longer timeout). Weight-based search is a small extension to the existing
function. The quota/billing infrastructure is already factored out in
`handlers.js`, so the new function plugs into it.

## Recipe analysis

### Input paths

Three ways to get recipe text into the app, all converging to the same
string before the API call:

1. **Paste.** User taps a "Recipe" button on the home screen (alongside the
   existing food input), pastes text, optionally edits, submits.

2. **Share sheet — text/note.** User shares text from Safari, Notes, Messages,
   etc. The iOS share extension receives the text, hands it to the main app,
   which opens the recipe input screen pre-filled.

3. **Share sheet — photo.** User shares a screenshot or photo of a recipe. The
   share extension receives the image, runs Apple Vision OCR on-device (via a
   method channel, same pattern as CloudSyncChannel and SiriBufferChannel),
   hands the extracted text to the main app. The recipe input screen shows the
   OCR result for the user to review/edit before submitting.

### iOS share extension

A new share extension target (`CarpeCarb Share`) that:

- Accepts `public.plain-text` and `public.image` UTIs.
- For images: runs `VNRecognizeTextRequest` (Apple Vision) on-device. Fast,
  private, no network needed. Handles printed text well; handwriting is
  acceptable for most recipe cards.
- Writes the extracted text to a known key in the App Group shared container
  (same App Group already used for Siri: `StorageKeys.appGroupId`), then
  dismisses. No URL scheme or active app launch.
- The main app checks for shared recipe text on `didBecomeActive`, same
  passive lifecycle hook pattern as Siri import. If text is found, it opens
  the recipe input screen pre-filled and clears the shared key.

### Recipe input screen

A new screen (`RecipeInputScreen`) pushed from the home screen:

- A large text field for pasting/editing the recipe text.
- A "Analyze" button that sends the text to the Cloud Function.
- Loading state with progress indicator (similar to `LookupProgress`).
- Result view showing:
  - Recipe name (inferred by AI)
  - Total yield (e.g. "6 servings" or "12 cookies")
  - Per-serving nutrition: carbs, protein, fat, fiber, calories
  - Ingredient breakdown (collapsed by default, expandable) showing each
    ingredient's contribution
  - Serving picker: yield fractions (1 serving, 1/2, 1/4, 2 servings) and
    weight-based (grams, with the per-serving weight shown)
- "Log" button that creates a `FoodItem` and returns to the home screen.

### Cloud Function: `analyzeRecipe`

A new callable function in `index.js`:

- **Input:** `{ recipe: string, tzOffsetMinutes: number }`
- **Auth, rate limit, quota:** same infrastructure as `getMultipleCarbCounts`
  (via `createHandlers`). Counts against the same daily quota.
- **Timeout:** 90 seconds (recipes need more reasoning).
- **Prompt:** A recipe-specific system prompt that instructs Perplexity to:
  1. Parse the recipe text into ingredients with quantities.
  2. Look up nutrition for each ingredient.
  3. Determine total yield (servings, pieces, weight).
  4. Return a structured JSON response with per-ingredient and per-serving
     totals.
- **max_tokens:** 2048 (more output needed for ingredient breakdown).
- **Response shape:**
  ```json
  {
    "name": "Grandma's Chili",
    "totalYield": { "amount": 6, "unit": "servings", "gramsPerServing": 350 },
    "perServing": {
      "carbs": 32.5, "protein": 28.0, "fat": 12.3,
      "fiber": 8.1, "calories": 350
    },
    "ingredients": [
      {
        "name": "ground beef, 1 lb",
        "carbs": 0, "protein": 77.0, "fat": 68.0,
        "fiber": 0, "calories": 920
      }
    ],
    "citations": ["..."]
  }
  ```
- **Input validation:** New `sanitizeRecipeInput` in `foodInput.js`. Same
  character rules as food input but higher length limit (5000 chars). Same
  blocked-word list.

### Data model

Recipe foods use the existing `FoodItem` + `ServingInfo` with one addition:

- **`ServingInfo`** gains a new source variant: `recipe`. Similar to `web` —
  it stores `base` nutrients (per 1 serving) and a `count` multiplier. It also
  stores `gramsPerServing` so the picker can offer weight-based portions.
- **`FoodSource`** gains a `recipe` variant: label "Recipe", spoken "from a
  recipe".
- **`FoodItem.details`** carries "Recipe analysis: [name]. [yield]. Per
  serving based on [ingredient count] ingredients." — enough for the source
  tag and details dialog.

The serving picker for recipe items shows:
- Yield fractions: count stepper (same ½ steps as today).
- Weight display: "1 serving (~350 g)" based on `gramsPerServing`.
- If the user wants a specific weight, they adjust the count to approximate
  it, same as web foods today.

### Saving and sync

A recipe food is a `FoodItem`. It saves, syncs, exports to Health, and appears
in Favorites exactly like any other food. An older app version that doesn't
know `source: "recipe"` gets `null` from `ServingInfo.fromJson` (the default
branch returns `null`). The food's carbs and macros are still correct — the
user just won't see a serving picker for it. Acceptable degradation.

## Weight-based food search

### How it works today

User types "chicken breast", the lookup returns nutrition for a standard serving
(USDA: "1 unit" or similar), and the user adjusts with the serving picker.

### Change

The existing food input field accepts weight in the query: "150g chicken
breast", "200 grams rice", "8 oz steak". The weight is passed to the Cloud
Function so Perplexity returns values scaled to that weight.

### Client changes

- **Input validation:** `sanitizeForApi` already allows digits and common
  punctuation. No change needed — "150g chicken breast" already passes
  validation.
- **Cloud Function request:** Add an optional `weight` field to the request
  data. The client parses a leading weight pattern from the input
  (`/^\s*(\d+(?:\.\d+)?)\s*(g|grams?|oz|ounces?|lbs?|pounds?|kg)\b/i`) and
  sends it separately so the server can use it in the prompt.
- **Prompt change:** When `weight` is present, the system prompt adds: "The
  user has specified a weight of [weight]. Return nutrition values for exactly
  that weight, and note the weight in the details field."
- **ServingInfo:** The returned food gets a `ServingInfo` as usual (USDA or
  web). The initial values already reflect the requested weight. The user can
  still adjust with the picker from there.

### Server changes

- `getMultipleCarbCounts` accepts an optional `weight` field in `data`.
- If present, it's appended to the sanitized input or injected into the prompt
  context. The USDA path (`lookupFoodsUsda`) passes it through to
  `parseFoods` so the AI knows the target weight when picking portions.
- No new function needed — this is a small extension to the existing lookup.

## Premium / quota

Both features count against the same daily lookup quota:

- A recipe analysis = 1 lookup (firm — no variable cost parameter needed).
- A weight-based food search = 1 lookup (same as today).
- Free tier: same daily limit (currently 4). Premium: unlimited.

## Testing

### Unit tests

- `ServingInfo.recipe()` construction and nutrient scaling.
- `FoodSource.recipe` detection from `ServingInfo.source`.
- Recipe input validation: accepts up to 5000 chars, rejects blocked words,
  handles Unicode.
- Weight parsing from input string: "150g chicken", "8 oz steak", "200 grams
  rice", plain "chicken" (no weight).
- `FoodItem` JSON round trip with recipe serving info; old JSON without it
  still loads.
- Cloud Function: `analyzeRecipe` handler returns structured response; quota
  is checked and decremented.

### Widget tests

- Recipe input screen: paste text, tap Analyze, see results, adjust serving,
  tap Log.
- Serving picker shows recipe-specific labels.
- Weight in food input: entered weight appears in request data.

### Integration / device check

- Paste a recipe, analyze, log, verify day total.
- Share a photo of a recipe from Photos, verify OCR text appears, edit, analyze.
- Share text from Notes, verify it pre-fills.
- Type "150g chicken breast", verify the returned nutrition matches ~150g.
- Verify recipe food syncs to a second device and appears correctly.
- Verify recipe food appears in Apple Health with correct carbs.

## Files touched

### New files

| File | Purpose |
|---|---|
| `lib/screens/recipe_input_screen.dart` | Recipe input, OCR preview, results, logging |
| `lib/services/recipe_service.dart` | Cloud Function client for `analyzeRecipe` |
| `lib/services/ocr_channel.dart` | Method channel for Apple Vision OCR |
| `lib/utils/weight_parser.dart` | Parse weight from food input string |
| `ios/CarpeCarb Share/ShareViewController.swift` | Share extension entry point |
| `ios/CarpeCarb Share/Info.plist` | Share extension config (UTIs, App Group) |
| `ios/Runner/OcrChannel.swift` | Apple Vision OCR method channel handler |
| `functions/src/recipe.js` | Recipe analysis prompt and response parsing |
| `test/weight_parser_test.dart` | Weight parsing unit tests |
| `test/recipe_service_test.dart` | Recipe service unit tests |
| `test/serving_info_recipe_test.dart` | Recipe serving info tests |

### Modified files

| File | Change |
|---|---|
| `lib/main.dart` | Recipe button on home screen, share import on lifecycle |
| `lib/models/serving_info.dart` | `ServingInfo.recipe()` constructor, `gramsPerServing` |
| `lib/models/food_source.dart` | `FoodSource.recipe` variant |
| `lib/widgets/serving_picker.dart` | Recipe-specific labels and weight display |
| `lib/services/perplexity_firebase_service.dart` | Pass `weight` field in lookup request |
| `lib/services/lookup_api.dart` | Parse weight from request, pass to server |
| `lib/utils/input_validation.dart` | `validateRecipeInput` with 5000-char limit |
| `functions/index.js` | Export `analyzeRecipe` callable |
| `functions/src/handlers.js` | `analyzeRecipe` handler using shared quota/billing |
| `functions/src/perplexity.js` | Weight-aware prompt variant |
| `functions/src/foodInput.js` | `sanitizeRecipeInput` |
| `ios/Runner/AppDelegate.swift` | Register `OcrChannel` method channel |
| `ios/Runner.xcodeproj` | Add share extension target |

## Out of scope

- Recipe editing after logging (use the serving picker or delete and re-analyze).
- Ingredient substitution suggestions.
- Nutritional comparison between recipes.
- Barcode/UPC scanning for packaged ingredients.
- URL-based recipe import (scraping).
- Manual ingredient-by-ingredient entry.
