const test = require("node:test");
const assert = require("node:assert/strict");
const { analyzeRecipe } = require("../src/recipe");
const { isNotBilled } = require("../src/perplexity");

const noSleep = async () => {};

/** A fetch stand-in that returns the given responses in order (repeating the last) and counts calls. */
function stubFetch(...responses) {
  const stub = async () => {
    stub.calls += 1;
    return responses[Math.min(stub.calls, responses.length) - 1];
  };
  stub.calls = 0;
  return stub;
}

function recipeCompletion(content, finishReason = "stop") {
  const body = {
    choices: [{ message: { content }, finish_reason: finishReason }],
    citations: ["USDA FoodData Central"],
  };
  return { status: 200, ok: true, json: async () => body, text: async () => JSON.stringify(body) };
}

function httpError(status) {
  return { status, ok: false, json: async () => ({}), text: async () => "error" };
}

/** A 429 response carrying a retry-after header. */
function rateLimited(retryAfter) {
  return {
    status: 429, ok: false,
    headers: { get: (k) => (k.toLowerCase() === "retry-after" ? retryAfter : null) },
    json: async () => ({}),
    text: async () => "rate limited",
  };
}

const WELL_FORMED_RECIPE = JSON.stringify({
  name: "Grandma's Chili",
  totalYield: { amount: 6, unit: "servings", gramsPerServing: 350 },
  perServing: { carbs: 32.5, protein: 28.0, fat: 12.3, fiber: 8.1, calories: 350 },
  ingredients: [
    { name: "ground beef, 1 lb", carbs: 0, protein: 77.0, fat: 68.0, fiber: 0, calories: 920 },
    { name: "kidney beans, 1 can (15oz)", carbs: 115, protein: 26, fat: 2, fiber: 32, calories: 575 },
  ],
  citations: ["USDA FoodData Central"],
});

test("analyzeRecipe parses a well-formed Perplexity response correctly", async () => {
  const fetchImpl = stubFetch(recipeCompletion(WELL_FORMED_RECIPE));

  const res = await analyzeRecipe("Grandma's chili recipe", "key", { fetchImpl, sleep: noSleep });

  assert.equal(res.name, "Grandma's Chili");
  assert.deepEqual(res.totalYield, { amount: 6, unit: "servings", gramsPerServing: 350 });
  assert.deepEqual(res.perServing, { carbs: 32.5, protein: 28.0, fat: 12.3, fiber: 8.1, calories: 350 });
  assert.equal(res.ingredients.length, 2);
  assert.equal(res.ingredients[0].name, "ground beef, 1 lb");
  assert.equal(res.ingredients[0].carbs, 0);
  assert.ok(Array.isArray(res.citations));
  assert.equal(fetchImpl.calls, 1);
});

test("analyzeRecipe defaults gramsPerServing to null when missing from response", async () => {
  const noYieldInfo = JSON.stringify({
    name: "Simple Pasta",
    totalYield: { amount: 2, unit: "servings" },
    perServing: { carbs: 45, protein: 10, fat: 5, fiber: 3, calories: 265 },
    ingredients: [{ name: "pasta, 200g", carbs: 72, protein: 7, fat: 1, fiber: 2, calories: 320 }],
    citations: [],
  });

  const fetchImpl = stubFetch(recipeCompletion(noYieldInfo));
  const res = await analyzeRecipe("pasta recipe", "key", { fetchImpl, sleep: noSleep });

  assert.equal(res.totalYield.gramsPerServing, null);
  assert.equal(res.totalYield.amount, 2);
  assert.equal(fetchImpl.calls, 1);
});

test("analyzeRecipe defaults amount to 1 and unit to servings when totalYield is missing", async () => {
  const noYield = JSON.stringify({
    name: "Solo Omelette",
    totalYield: {},
    perServing: { carbs: 1, protein: 12, fat: 10, fiber: 0, calories: 140 },
    ingredients: [{ name: "eggs, 2 large", carbs: 1, protein: 12, fat: 10, fiber: 0, calories: 140 }],
    citations: [],
  });

  const fetchImpl = stubFetch(recipeCompletion(noYield));
  const res = await analyzeRecipe("omelette recipe", "key", { fetchImpl, sleep: noSleep });

  assert.equal(res.totalYield.amount, 1);
  assert.equal(res.totalYield.unit, "servings");
  assert.equal(res.totalYield.gramsPerServing, null);
});

test("analyzeRecipe throws a clear error when finish_reason is length (truncated)", async () => {
  const truncated = WELL_FORMED_RECIPE.slice(0, 100);
  const fetchImpl = stubFetch(recipeCompletion(truncated, "length"));

  await assert.rejects(
    analyzeRecipe("a long recipe", "key", { fetchImpl, sleep: noSleep }),
    (err) => {
      assert.equal(err.code, "invalid-argument");
      assert.match(err.message, /too complex/i);
      // Truncated response is billed (we got a 2xx), so NOT marked notBilled
      assert.equal(isNotBilled(err), false);
      return true;
    }
  );
  assert.equal(fetchImpl.calls, 1);
});

test("analyzeRecipe retries once after a 429 with a short retry-after", async () => {
  const fetchImpl = stubFetch(
    rateLimited("1"),
    recipeCompletion(WELL_FORMED_RECIPE)
  );

  const res = await analyzeRecipe("chili recipe", "key", { fetchImpl, sleep: noSleep });

  assert.equal(res.name, "Grandma's Chili");
  assert.equal(fetchImpl.calls, 2);
});

test("analyzeRecipe does not retry a 429 whose retry-after is over 2 seconds", async () => {
  const fetchImpl = stubFetch(rateLimited("5"));

  await assert.rejects(
    analyzeRecipe("chili recipe", "key", { fetchImpl, sleep: noSleep }),
    (err) => {
      assert.equal(err.code, "resource-exhausted");
      assert.equal(isNotBilled(err), true);
      return true;
    }
  );
  assert.equal(fetchImpl.calls, 1);
});

test("analyzeRecipe marks a notBilled 429 error correctly", async () => {
  const fetchImpl = stubFetch(rateLimited("1"), rateLimited("1"));

  await assert.rejects(
    analyzeRecipe("chili recipe", "key", { fetchImpl, sleep: noSleep }),
    (err) => {
      assert.equal(isNotBilled(err), true);
      return true;
    }
  );
});

test("billing markers: a 401 is not billed", async () => {
  const fetchImpl = stubFetch(httpError(401));

  await assert.rejects(
    analyzeRecipe("chili recipe", "key", { fetchImpl, sleep: noSleep }),
    (err) => {
      assert.equal(isNotBilled(err), true);
      return true;
    }
  );
});

test("billing markers: repeated 5xx errors are not billed", async () => {
  const fetchImpl = stubFetch(httpError(503));

  await assert.rejects(
    analyzeRecipe("chili recipe", "key", { fetchImpl, sleep: noSleep }),
    (err) => {
      assert.equal(isNotBilled(err), true);
      return true;
    }
  );
  assert.equal(fetchImpl.calls, 3);
});

test("billing markers: a billed (2xx) attempt stays billed even when later attempts hit 5xx", async () => {
  const fetchImpl = stubFetch(recipeCompletion("not json at all"), httpError(503));

  await assert.rejects(
    analyzeRecipe("chili recipe", "key", { fetchImpl, sleep: noSleep }),
    (err) => {
      assert.equal(isNotBilled(err), false);
      return true;
    }
  );
  assert.equal(fetchImpl.calls, 3);
});

test("analyzeRecipe throws when perServing.carbs is null", async () => {
  const nullCarbs = JSON.stringify({
    name: "Mystery Dish",
    totalYield: { amount: 2, unit: "servings", gramsPerServing: 200 },
    perServing: { carbs: null, protein: 10, fat: 5, fiber: 2, calories: 150 },
    ingredients: [{ name: "unknown ingredient", carbs: null, protein: 10, fat: 5, fiber: 2, calories: 150 }],
    citations: [],
  });

  const fetchImpl = stubFetch(recipeCompletion(nullCarbs));

  await assert.rejects(
    analyzeRecipe("mystery recipe", "key", { fetchImpl, sleep: noSleep }),
    (err) => {
      assert.equal(err.code, "internal");
      assert.equal(err.message, "Could not analyze recipe");
      return true;
    }
  );
  // Retries all 3 attempts
  assert.equal(fetchImpl.calls, 3);
});

test("analyzeRecipe handles markdown-fenced JSON response", async () => {
  const fenced = "```json\n" + WELL_FORMED_RECIPE + "\n```";
  const fetchImpl = stubFetch(recipeCompletion(fenced));

  const res = await analyzeRecipe("chili recipe", "key", { fetchImpl, sleep: noSleep });

  assert.equal(res.name, "Grandma's Chili");
  assert.equal(fetchImpl.calls, 1);
});

test("analyzeRecipe includes citations from the API response", async () => {
  const withCitations = {
    choices: [{
      message: { content: WELL_FORMED_RECIPE },
      finish_reason: "stop",
    }],
    citations: ["https://usda.gov/food/1234", "https://example.com/chili"],
  };
  const fetchImpl = stubFetch({
    status: 200, ok: true,
    json: async () => withCitations,
    text: async () => JSON.stringify(withCitations),
  });

  const res = await analyzeRecipe("chili recipe", "key", { fetchImpl, sleep: noSleep });

  assert.deepEqual(res.citations, ["https://usda.gov/food/1234", "https://example.com/chili"]);
});

test("analyzeRecipe filters null and non-object elements from ingredients", async () => {
  const withBadIngredients = JSON.stringify({
    name: "Test Dish",
    totalYield: { amount: 1, unit: "servings", gramsPerServing: 300 },
    perServing: { carbs: 20, protein: 15, fat: 8, fiber: 3, calories: 212 },
    ingredients: [
      null,
      "not an object",
      { name: "chicken, 1 cup", carbs: 0, protein: 35, fat: 7, fiber: 0, calories: 203 },
    ],
    citations: [],
  });

  const fetchImpl = stubFetch(recipeCompletion(withBadIngredients));
  const res = await analyzeRecipe("test recipe", "key", { fetchImpl, sleep: noSleep });

  assert.equal(res.ingredients.length, 1);
  assert.equal(res.ingredients[0].name, "chicken, 1 cup");
});

test("analyzeRecipe system prompt asks Perplexity to return a JSON object with the right fields", async () => {
  let body;
  const fetchImpl = async (_url, init) => {
    body = JSON.parse(init.body);
    return recipeCompletion(WELL_FORMED_RECIPE);
  };

  await analyzeRecipe("a recipe", "key", { fetchImpl, sleep: noSleep });

  const system = body.messages.find((m) => m.role === "system").content;
  assert.match(system, /totalYield/);
  assert.match(system, /perServing/);
  assert.match(system, /ingredients/);
  assert.match(system, /gramsPerServing/);
  assert.equal(body.max_tokens, 2048);
  assert.equal(body.temperature, 0.1);
});

test("zero yield amount does not cause divide-by-zero", async () => {
  const zeroYield = JSON.stringify({
    name: "Test Recipe",
    totalYield: { amount: 0, unit: "servings" },
    perServing: {
      carbs: null, protein: null,
      fat: null, fiber: null, calories: null,
    },
    ingredients: [
      {
        name: "flour",
        carbs: 50, protein: 10,
        fat: 2, fiber: 3, calories: 260,
      },
    ],
    citations: [],
  });
  const fetchImpl = stubFetch(recipeCompletion(zeroYield));
  const res = await analyzeRecipe(
    "test", "key", { fetchImpl, sleep: noSleep },
  );
  assert.ok(
    Number.isFinite(res.perServing.carbs),
    `expected finite carbs, got ${res.perServing.carbs}`,
  );
  // yield 0 → treated as 1, so per-serving = ingredient sum
  assert.equal(res.perServing.carbs, 50);
});
