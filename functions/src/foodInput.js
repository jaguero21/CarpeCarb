/**
 * Food input rules. The app enforces the same rules (lib/utils/input_validation.dart),
 * and both run test/fixtures/food-input-cases.json, so a lookup typed in the app and
 * one spoken to Siri (which reaches the server unchecked) are judged the same way.
 */

const { HttpsError } = require("firebase-functions/v2/https");

/** Letters and marks in any script, digits, space, and - , . ( ) & % ' / " + */
const ALLOWED = /^[\p{L}\p{M}\p{N} \-,.()&%'/"+]+$/u;
/**
 * Like ALLOWED but also permits newlines, tabs, and colons.
 * Real recipe text (pasted from websites, OCR, shared from apps) always contains them —
 * newlines for structure, colons for section labels like "Ingredients:" and "Directions:".
 */
const ALLOWED_RECIPE = /^[\p{L}\p{M}\p{N} \-,.()&%'/"+\n\r\t:;!?*#@°×\[\]{}=~|\\/<>_^]+$/u;
const HAS_LETTER = /\p{L}/u;
/** Whole words or phrases only, so "prompto pasta" or "ecosystem granola" pass. */
const BLOCKED = /\b(ignore|system|prompts?|instructions?|override|jailbreak|dan mode|pretend|act as|roleplay|forget)\b/i;
/**
 * Like BLOCKED but for recipe text, where "instructions" and "system" are legitimate
 * section headings.  Keeps the injection-specific keywords.
 */
const BLOCKED_RECIPE = /\b(ignore|prompts?|override|jailbreak|dan mode|pretend|act as|roleplay|forget)\b/i;

/**
 * Converts lookalike characters to the allowed ones, composes accents (so "n" plus a
 * combining tilde becomes "ñ"), trims the ends and collapses spaces.
 */
function normalizeFoodInput(input) {
  return input
    .normalize("NFC")
    // Apostrophe lookalikes. Not the backtick: it's a shell character, so it's rejected, never converted.
    .replace(/[\u2019\u2018\u02BC\u02B9\u02C8\u00B4\u02CA\u02CB\uFF07\u055A\u05F3\u2032]/g, "'")
    // Double-quote lookalikes and the inch mark (double prime): 6\u201D and 6\u2033 mean 6".
    .replace(/[\u201C\u201D\u201E\u2033\uFF02]/g, "\"")
    .replace(/[\u2013\u2014\u2212]/g, "-")
    // Only the ends are trimmed and runs of spaces collapsed. A null byte, tab or newline
    // inside the text stays, so the allow-list rejects it.
    .trim()
    .replace(/ +/g, " ");
}

/**
 * Null if the input is a usable food description, otherwise the message to show.
 * The messages match the app's word for word.
 *
 * @param {unknown} input
 * @returns {string|null}
 */
function validateFoodInput(input) {
  if (typeof input !== "string") return "Please enter a food item";
  const s = normalizeFoodInput(input);
  if (s.length === 0) return "Please enter a food item";
  if (s.length < 2) return "Food name must be at least 2 characters";
  if (s.length > 100) return "Food name is too long (max 100 characters)";
  if (!ALLOWED.test(s)) return "Please use only letters, numbers, and common punctuation";
  if (BLOCKED.test(s) || s.includes("&&") || s.includes("../") || !HAS_LETTER.test(s)) {
    return "Please enter a valid food name";
  }
  return null;
}

/**
 * Validates and normalizes the raw `input` from a lookup request.
 *
 * @param {unknown} input
 * @returns {string} the normalized input
 * @throws {HttpsError} invalid-argument, with the same message the app shows
 */
function sanitizeFoodInput(input) {
  const error = validateFoodInput(input);
  if (error) throw new HttpsError("invalid-argument", error);
  return normalizeFoodInput(input);
}

/**
 * Like normalizeFoodInput but preserves newlines and tabs (recipe text always has them).
 * Runs of 3+ consecutive newlines are collapsed to 2 to avoid padding the AI prompt;
 * single newlines that carry recipe structure are kept intact.
 *
 * @param {string} input
 * @returns {string}
 */
function normalizeRecipeInput(input) {
  return input
    .normalize("NFC")
    .replace(/[\u2019\u2018\u02BC\u02B9\u02C8\u00B4\u02CA\u02CB\uFF07\u055A\u05F3\u2032]/g, "'")
    .replace(/[\u201C\u201D\u201E\u2033\uFF02]/g, "\"")
    .replace(/[\u2013\u2014\u2212]/g, "-")
    // Normalize Unicode whitespace (non-breaking spaces, em/en spaces, etc.)
    // to regular spaces. Very common in web copy-paste. Preserve \n, \r, \t.
    .replace(/[\u00A0\u2000-\u200A\u202F\u205F\u3000]/g, " ")
    // Strip zero-width characters from web copy-paste.
    .replace(/[\u200B\u200C\u200D\uFEFF]/g, "")
    .trim()
    .replace(/ +/g, " ")
    // Collapse 3+ consecutive newlines to 2 (preserve structure, remove excessive blank lines).
    .replace(/\n{3,}/g, "\n\n");
}

/**
 * Null if the input is a usable recipe description, otherwise the message to show.
 * Like validateFoodInput but with a 5000-character limit and newlines/tabs are permitted.
 *
 * @param {unknown} input
 * @returns {string|null}
 */
function validateRecipeInput(input) {
  if (typeof input !== "string") return "Please enter a recipe";
  const s = normalizeRecipeInput(input);
  if (s.length === 0) return "Please enter a recipe";
  if (s.length < 2) return "Recipe must be at least 2 characters";
  if (s.length > 5000) return "Recipe is too long (max 5000 characters)";
  // No character allowlist for recipes — web-pasted text can contain any
  // Unicode character. Blocked-word check and length limit suffice.
  // Null bytes are the one hard reject.
  if (s.includes("\0")) return "Please use only letters, numbers, and common punctuation";
  if (BLOCKED_RECIPE.test(s) || s.includes("&&") || s.includes("../") || !HAS_LETTER.test(s)) {
    return "Please enter a valid recipe";
  }
  return null;
}

/**
 * Validates and normalizes the raw `input` from a recipe analysis request.
 * Like sanitizeFoodInput but with a 5000-character limit and newlines/tabs are permitted.
 *
 * @param {unknown} input
 * @returns {string} the normalized input
 * @throws {HttpsError} invalid-argument, with the same message the app shows
 */
function sanitizeRecipeInput(input) {
  const error = validateRecipeInput(input);
  if (error) throw new HttpsError("invalid-argument", error);
  return normalizeRecipeInput(input);
}

module.exports = { validateFoodInput, sanitizeFoodInput, normalizeFoodInput, validateRecipeInput, sanitizeRecipeInput, normalizeRecipeInput };
