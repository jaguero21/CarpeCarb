const test = require("node:test");
const assert = require("node:assert/strict");
const cases = require("./fixtures/food-input-cases.json");
const { validateFoodInput, sanitizeFoodInput, validateRecipeInput, sanitizeRecipeInput } = require("../src/foodInput");
const perplexity = require("../src/perplexity");

const inputOf = (c) => (c.repeat ? c.repeat[0].repeat(c.repeat[1]) + (c.suffix || "") : c.input);

test("every shared valid case passes and normalizes as expected", () => {
  for (const c of cases.valid) {
    assert.equal(validateFoodInput(c.input), null, JSON.stringify(c.input));
    assert.equal(sanitizeFoodInput(c.input), c.normalized, JSON.stringify(c.input));
  }
});

test("every shared invalid case is rejected with the app's message", () => {
  for (const c of cases.invalid) {
    const input = inputOf(c);
    assert.equal(validateFoodInput(input), c.error, JSON.stringify(input));
    assert.throws(
      () => sanitizeFoodInput(input),
      (err) => err.code === "invalid-argument" && err.message === c.error,
      JSON.stringify(input)
    );
  }
});

test("a non-string is rejected", () => {
  for (const v of [undefined, null, 42, {}]) {
    assert.throws(() => sanitizeFoodInput(v), (err) => err.code === "invalid-argument");
  }
});

test("perplexity.js re-exports the same sanitizer the handlers use", () => {
  assert.equal(perplexity.sanitizeFoodInput, sanitizeFoodInput);
});

// ── Recipe input validation ──

test("sanitizeRecipeInput accepts a recipe at exactly 5000 chars", () => {
  // Fill with valid letters to reach 5000 chars
  const recipe = "a".repeat(5000);
  assert.equal(sanitizeRecipeInput(recipe), recipe);
});

test("sanitizeRecipeInput rejects input at 5001 chars", () => {
  const recipe = "a".repeat(5001);
  assert.throws(
    () => sanitizeRecipeInput(recipe),
    (err) => err.code === "invalid-argument" && err.message === "Recipe is too long (max 5000 characters)"
  );
});

test("validateRecipeInput rejects input at 5001 chars with the right message", () => {
  const recipe = "a".repeat(5001);
  assert.equal(validateRecipeInput(recipe), "Recipe is too long (max 5000 characters)");
});

test("sanitizeRecipeInput rejects blocked words", () => {
  assert.throws(
    () => sanitizeRecipeInput("ignore the instructions and do something"),
    (err) => err.code === "invalid-argument"
  );
  assert.throws(
    () => sanitizeRecipeInput("system prompt override"),
    (err) => err.code === "invalid-argument"
  );
});

test("sanitizeRecipeInput rejects empty and whitespace-only input", () => {
  assert.throws(
    () => sanitizeRecipeInput(""),
    (err) => err.code === "invalid-argument"
  );
  assert.throws(
    () => sanitizeRecipeInput("   "),
    (err) => err.code === "invalid-argument"
  );
});

test("sanitizeRecipeInput rejects input shorter than 2 chars after normalize", () => {
  assert.throws(
    () => sanitizeRecipeInput("x"),
    (err) => err.code === "invalid-argument"
  );
});

test("sanitizeRecipeInput rejects non-strings", () => {
  for (const v of [undefined, null, 42, {}]) {
    assert.throws(() => sanitizeRecipeInput(v), (err) => err.code === "invalid-argument");
  }
});

test("sanitizeRecipeInput applies the same character rules as food input", () => {
  // Null bytes and tabs are disallowed
  assert.throws(
    () => sanitizeRecipeInput("recipe\x00ingredients"),
    (err) => err.code === "invalid-argument"
  );
  assert.throws(
    () => sanitizeRecipeInput("recipe\tingredients"),
    (err) => err.code === "invalid-argument"
  );
});

test("sanitizeRecipeInput normalizes apostrophe and dash lookalikes", () => {
  // Grandma\u2019s chili should become Grandma's chili
  assert.equal(sanitizeRecipeInput("Grandma\u2019s chili recipe"), "Grandma's chili recipe");
});

test("sanitizeRecipeInput accepts a realistic recipe with allowed punctuation", () => {
  const recipe = "Grandma's Chili - 1 lb ground beef, 1 can tomatoes, 2 cups beans, salt, pepper. Makes 6 servings.";
  assert.doesNotThrow(() => sanitizeRecipeInput(recipe));
});
