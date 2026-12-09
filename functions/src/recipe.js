const { HttpsError } = require("firebase-functions/v2/https");
const { notBilled, isNotBilled, retryWaitMs } = require("./perplexity");

/**
 * Parses a numeric value from the API response.
 * Returns the value if it is a finite non-negative number, null otherwise.
 *
 * @param {unknown} val
 * @returns {number|null}
 */
function parseNum(val) {
  if (typeof val === "string") {
    const m = val.match(/^\s*(-?\d+(?:\.\d+)?)\s*(?:g|gram|grams)?\s*$/i);
    val = m ? parseFloat(m[1]) : null;
  }
  return Number.isFinite(val) && val >= 0 ? val : null;
}

/**
 * Analyzes a recipe via Perplexity AI and returns structured per-serving nutrition.
 *
 * Same fetch/retry/billing pattern as lookupFoods in perplexity.js.
 *
 * @param {string} sanitized - output of sanitizeRecipeInput
 * @param {string} apiKey - Perplexity API key
 * @param {{fetchImpl?: typeof fetch, sleep?: (ms: number) => Promise<void>}} [options] - injectable for tests
 * @returns {Promise<{name: string, totalYield: {amount: number, unit: string, gramsPerServing: number|null}, perServing: {carbs: number|null, protein: number|null, fat: number|null, fiber: number|null, calories: number|null}, ingredients: Array<{name: string, carbs: number|null, protein: number|null, fat: number|null, fiber: number|null, calories: number|null}>, citations: string[]}>}
 */
async function analyzeRecipe(sanitized, apiKey, { fetchImpl = fetch, sleep = (ms) => new Promise((r) => setTimeout(r, ms)) } = {}) {
  console.log(`Analyzing recipe of ${sanitized.length} chars`);

  const maxAttempts = 3;
  let billed = false;
  let retried429 = false;
  const unbilled = (err) => (billed ? err : notBilled(err));

  for (let attempt = 1; attempt <= maxAttempts; attempt++) {
    try {
      const response = await fetchImpl(
        "https://api.perplexity.ai/chat/completions",
        {
          method: "POST",
          headers: {
            Authorization: `Bearer ${apiKey}`,
            "Content-Type": "application/json",
          },
          body: JSON.stringify({
            model: "sonar-pro",
            messages: [
              {
                role: "system",
                content:
                  "You are a precise nutrition assistant. The user will provide a recipe (ingredients with quantities and instructions). " +
                  "Parse the recipe carefully to identify all ingredients with their amounts. " +
                  "Determine the total yield (how many servings the recipe makes). " +
                  "If the recipe does not state a yield, default to 1 serving. " +
                  "Estimate the grams per serving based on the total weight of ingredients divided by number of servings; " +
                  "if you cannot estimate it reliably, use null for gramsPerServing. " +
                  "Look up nutrition data for each ingredient using the given quantity. " +
                  "Sum all ingredient nutrition to get the total recipe nutrition, then divide by the number of servings. " +
                  "Assume the United States and US ingredients/portions unless otherwise specified. " +
                  "Respond with ONLY a valid JSON object — no markdown, no code fences, no extra text. " +
                  'The object must have: "name" (string, a short descriptive name for the recipe), ' +
                  '"totalYield" (object with "amount" (number, how many servings), "unit" (string, e.g. "servings"), ' +
                  '"gramsPerServing" (number, estimated grams per serving, or null if not estimable)), ' +
                  '"perServing" (object with "carbs", "protein", "fat", "fiber", "calories" — all numbers in grams/kcal per serving), ' +
                  '"ingredients" (array of objects, each with "name" (string, ingredient name and amount), ' +
                  '"carbs", "protein", "fat", "fiber", "calories" — all numbers for the full ingredient quantity as given), ' +
                  '"citations" (array of strings, your sources). ' +
                  "All numeric fields must be plain numbers — no units, no strings. " +
                  "IMPORTANT: You MUST provide numeric values for carbs, protein, fat, fiber, and calories for every ingredient AND for perServing. " +
                  "Common foods like rice, sugar, milk, flour, beans, pasta, bread, and fruit have well-established USDA values — never return null for these. " +
                  "Use null ONLY for negligible-quantity garnishes (a pinch of salt, a sprig of herbs) where the nutritional contribution is essentially zero. " +
                  "Never invent numbers: people use these values to dose insulin. A wrong number is worse than none. " +
                  'Example: {"name":"Grandma\'s Chili","totalYield":{"amount":6,"unit":"servings","gramsPerServing":350},' +
                  '"perServing":{"carbs":32.5,"protein":28.0,"fat":12.3,"fiber":8.1,"calories":350},' +
                  '"ingredients":[{"name":"ground beef, 1 lb","carbs":0,"protein":77.0,"fat":68.0,"fiber":0,"calories":920}],' +
                  '"citations":["USDA FoodData Central"]}',
              },
              {
                role: "user",
                content: sanitized,
              },
            ],
            max_tokens: 2048,
            temperature: 0.1,
          }),
        }
      );

      if (response.status === 401) {
        console.error("Perplexity API auth failed (401)");
        throw unbilled(new HttpsError("internal", "API authentication failed"));
      }
      if (response.status === 429) {
        console.error("Perplexity API rate limited (429)");
        const wait = retried429 ? null : retryWaitMs(response);
        if (wait !== null) {
          retried429 = true;
          await sleep(wait);
          continue;
        }
        throw unbilled(new HttpsError(
          "resource-exhausted",
          "Rate limit exceeded. Try again later."
        ));
      }
      if (response.status >= 500) {
        console.error(`Perplexity API server error (${response.status}), attempt ${attempt}/${maxAttempts}`);
        if (attempt < maxAttempts) {
          await sleep(attempt * 1000);
          continue;
        }
        throw unbilled(new HttpsError("internal", "Server error. Try again later."));
      }
      if (!response.ok) {
        const errorBody = await response.text();
        console.error(`Perplexity API error (${response.status}), ${errorBody.length} chars`);
        throw unbilled(new HttpsError(
          "internal",
          `API request failed (${response.status})`
        ));
      }
      billed = true;

      const result = await response.json();

      if (!result.choices || !result.choices[0]) {
        console.error(`Invalid API response structure, top-level keys: ${Object.keys(result || {}).join(",")}`);
        if (attempt < maxAttempts) {
          await sleep(attempt * 1000);
          continue;
        }
        throw new HttpsError("internal", "Invalid API response");
      }

      const rawContent = result.choices[0].message?.content;
      if (typeof rawContent !== "string") {
        console.error(`Invalid API response structure, top-level keys: ${Object.keys(result || {}).join(",")}`);
        if (attempt < maxAttempts) {
          await sleep(attempt * 1000);
          continue;
        }
        throw new HttpsError("internal", "Invalid API response");
      }

      const truncated = result.choices[0].finish_reason === "length";
      if (truncated) {
        console.error(`Response truncated at max_tokens for recipe of ${sanitized.length} chars`);
        throw new HttpsError(
          "invalid-argument",
          "Recipe is too complex to analyze. Try a simpler recipe or fewer ingredients."
        );
      }

      let content = rawContent.trim();
      const citations = result.citations || [];

      console.log(`Response: ${content.length} chars, finish_reason=${result.choices[0].finish_reason}`);

      // Strip markdown code fences if present
      content = content.replace(/^```(?:json)?\s*/i, "").replace(/\s*```$/i, "").trim();

      // Parse JSON object from response
      const objectMatch = content.match(/\{[\s\S]*\}/);
      if (!objectMatch) {
        console.error(`Could not find JSON object (attempt ${attempt}/${maxAttempts}) in ${content.length} chars`);
        if (attempt < maxAttempts) {
          await sleep(attempt * 1000);
          continue;
        }
        throw new HttpsError("internal", "Could not analyze recipe");
      }

      let parsed;
      try {
        parsed = JSON.parse(objectMatch[0]);
      } catch (parseErr) {
        console.error(`JSON parse error (attempt ${attempt}/${maxAttempts}): ${parseErr.name}, ${objectMatch[0].length} chars`);
        if (attempt < maxAttempts) {
          await sleep(attempt * 1000);
          continue;
        }
        throw new HttpsError("internal", "Could not analyze recipe");
      }

      const totalYield = parsed.totalYield || {};
      const yieldAmount = parseNum(totalYield.amount) ?? 1;
      const gramsPerServing = parseNum(totalYield.gramsPerServing);

      const ingredients = Array.isArray(parsed.ingredients)
        ? parsed.ingredients
            .filter((ing) => ing !== null && typeof ing === "object")
            .map((ing) => ({
              name: String(ing.name || "Unknown"),
              carbs: parseNum(ing.carbs),
              protein: parseNum(ing.protein),
              fat: parseNum(ing.fat),
              fiber: parseNum(ing.fiber),
              calories: parseNum(ing.calories),
            }))
        : [];

      // Prefer the AI's perServing values; fall back to summing ingredients
      // and dividing by yield when the AI returns nulls.
      const perServing = parsed.perServing || {};
      let carbsVal = parseNum(perServing.carbs);
      let proteinVal = parseNum(perServing.protein);
      let fatVal = parseNum(perServing.fat);
      let fiberVal = parseNum(perServing.fiber);
      let caloriesVal = parseNum(perServing.calories);

      if (carbsVal === null && ingredients.length > 0) {
        const sum = (field) => {
          let total = 0;
          let any = false;
          for (const ing of ingredients) {
            if (ing[field] !== null) { total += ing[field]; any = true; }
          }
          return any ? total : null;
        };
        const divide = (total) => total !== null ? Math.round((total / yieldAmount) * 10) / 10 : null;
        carbsVal = divide(sum("carbs"));
        if (proteinVal === null) proteinVal = divide(sum("protein"));
        if (fatVal === null) fatVal = divide(sum("fat"));
        if (fiberVal === null) fiberVal = divide(sum("fiber"));
        if (caloriesVal === null) caloriesVal = divide(sum("calories"));
        if (carbsVal !== null) {
          console.log(`perServing computed from ${ingredients.length} ingredient(s) / ${yieldAmount} serving(s)`);
        }
      }

      if (carbsVal === null) {
        console.error(`Could not parse perServing.carbs from recipe response (attempt ${attempt}/${maxAttempts}), perServing=${JSON.stringify(perServing)}, parsed keys=${Object.keys(parsed).join(",")}`);
        if (attempt < maxAttempts) {
          await sleep(attempt * 1000);
          continue;
        }
        throw new HttpsError("internal", "Could not analyze recipe");
      }

      console.log(`Recipe analyzed: ${ingredients.length} ingredient(s), ${yieldAmount} serving(s)`);

      return {
        name: String(parsed.name || "Recipe"),
        totalYield: {
          amount: yieldAmount,
          unit: String(totalYield.unit || "servings"),
          gramsPerServing: gramsPerServing !== null ? gramsPerServing : null,
        },
        perServing: {
          carbs: carbsVal,
          protein: proteinVal,
          fat: fatVal,
          fiber: fiberVal,
          calories: caloriesVal,
        },
        ingredients,
        citations,
      };
    } catch (error) {
      if (error instanceof HttpsError) throw error;

      console.error(`Attempt ${attempt}/${maxAttempts} failed:`, error.message);

      if (attempt < maxAttempts) {
        await sleep(attempt * 1000);
        continue;
      }

      throw unbilled(new HttpsError("internal", error.message));
    }
  }
}

module.exports = { analyzeRecipe, isNotBilled };
