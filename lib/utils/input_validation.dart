/// Food input rules for CarpeCarb.
///
/// The server enforces the same rules (functions/src/foodInput.js), and both
/// run the shared cases in functions/test/fixtures/food-input-cases.json, so
/// a lookup typed in the app and one spoken to Siri are judged the same way.
library;

class InputValidation {
  /// Letters and marks in any script, digits, space, and the punctuation food
  /// names use: - , . ( ) & % ' / " +
  static final RegExp _allowed =
      RegExp(r"""^[\p{L}\p{M}\p{N} \-,.()&%'/"+]+$""", unicode: true);

  /// Like [_allowed] but also permits newlines, tabs, and colons. Recipe text
  /// (pasted from websites, OCR output, shared from apps) always contains them:
  /// newlines for structure, colons for section labels like "Ingredients:".
  static final RegExp _allowedRecipe =
      RegExp(r"""^[\p{L}\p{M}\p{N} \-,.()&%'/"+\n\r\t:;!?*#@°×\[\]{}=~|\\/<>_^]+$""", unicode: true);

  static final RegExp _hasLetter = RegExp(r'\p{L}', unicode: true);

  /// Whole words or phrases only, so "prompto pasta" or "ecosystem granola"
  /// aren't caught by a word they merely contain.
  static final RegExp _blocked = RegExp(
    r"\b(ignore|system|prompts?|instructions?|override|jailbreak|dan mode|"
    r"pretend|act as|roleplay|forget)\b",
    caseSensitive: false,
  );

  /// Like [_blocked] but for recipe text, where "instructions" and "system"
  /// are legitimate section headings.  Keeps the injection-specific keywords.
  static final RegExp _blockedRecipe = RegExp(
    r"\b(ignore|prompts?|override|jailbreak|dan mode|pretend|act as|roleplay|forget)\b",
    caseSensitive: false,
  );

  /// Returns null if [input] is a usable recipe text, or the message to show
  /// if it isn't. Same rules as [validateFoodInput] but with a 5000-char limit
  /// and newlines/tabs are permitted (real recipe text always contains them).
  static String? validateRecipeInput(String input) {
    final normalized = sanitizeRecipeForApi(input);

    if (normalized.isEmpty) return 'Please enter a recipe';
    if (normalized.length < 2) {
      return 'Recipe must be at least 2 characters';
    }
    if (normalized.length > 5000) {
      return 'Recipe is too long (max 5000 characters)';
    }
    // No character allowlist for recipes — web-pasted text can contain any
    // Unicode character (bullets, arrows, emoji, smart quotes, etc.). The
    // blocked-word check and length limit are sufficient for prompt safety.
    // Null bytes are the one hard reject — they break C-string APIs.
    if (normalized.contains('\x00')) {
      return 'Please use only letters, numbers, and common punctuation';
    }
    if (_blockedRecipe.hasMatch(normalized) ||
        normalized.contains('&&') ||
        normalized.contains('../') ||
        !_hasLetter.hasMatch(normalized)) {
      return 'Please enter a valid recipe';
    }
    return null;
  }

  /// Returns null if [input] is a usable food description, or the message to
  /// show if it isn't.
  static String? validateFoodInput(String input) {
    final normalized = sanitizeForApi(input);

    if (normalized.isEmpty) return 'Please enter a food item';
    if (normalized.length < 2) {
      return 'Food name must be at least 2 characters';
    }
    if (normalized.length > 100) {
      return 'Food name is too long (max 100 characters)';
    }
    if (!_allowed.hasMatch(normalized)) {
      return 'Please use only letters, numbers, and common punctuation';
    }
    if (_blocked.hasMatch(normalized) ||
        normalized.contains('&&') ||
        normalized.contains('../') ||
        !_hasLetter.hasMatch(normalized)) {
      return 'Please enter a valid food name';
    }
    return null;
  }

  /// Converts lookalike characters to the ones the rules allow, trims the
  /// ends and collapses spaces. Applied before validation and before sending
  /// to the server.
  static String sanitizeForApi(String input) {
    return input
        // Apostrophe lookalikes, including the iPhone's curly apostrophe. Not the
        // backtick: it's a shell character, so it's rejected, never converted.
        .replaceAll(RegExp('[\u2019\u2018\u02BC\u02B9\u02C8\u00B4\u02CA\u02CB\uFF07\u055A\u05F3\u2032]'), "'")
        // Double-quote lookalikes and the inch mark (double prime): 6\u201D and 6\u2033 mean 6".
        .replaceAll(RegExp('[\u201C\u201D\u201E\u2033\uFF02]'), '"')
        // Dash lookalikes.
        .replaceAll(RegExp('[\u2013\u2014\u2212]'), '-')
        // Only the ends are trimmed and runs of spaces collapsed. A null byte,
        // tab or newline inside the text stays, so the allow-list rejects it.
        .trim()
        .replaceAll(RegExp(' +'), ' ');
  }

  /// Like [sanitizeForApi] but preserves newlines and tabs (recipe text always
  /// has them). Runs of blank lines (3+ consecutive newlines) are collapsed to
  /// two newlines to avoid wasteful padding in the AI prompt; single newlines
  /// that carry recipe structure are kept intact.
  static String sanitizeRecipeForApi(String input) {
    return input
        .replaceAll(RegExp('[\u2019\u2018\u02BC\u02B9\u02C8\u00B4\u02CA\u02CB\uFF07\u055A\u05F3\u2032]'), "'")
        .replaceAll(RegExp('[\u201C\u201D\u201E\u2033\uFF02]'), '"')
        .replaceAll(RegExp('[\u2013\u2014\u2212]'), '-')
        // Normalize all Unicode whitespace (non-breaking spaces, em/en spaces,
        // thin spaces, etc.) to regular spaces. These are invisible but very
        // common when pasting from websites. Preserve \n, \r, \t.
        .replaceAll(RegExp('[\u00A0\u2000-\u200A\u202F\u205F\u3000]'), ' ')
        // Strip zero-width characters that sneak in from web copy-paste.
        .replaceAll(RegExp('[\u200B\u200C\u200D\uFEFF]'), '')
        .trim()
        .replaceAll(RegExp(' +'), ' ')
        // Collapse 3+ consecutive newlines to 2 (preserve structure, remove
        // excessive blank lines).
        .replaceAll(RegExp(r'\n{3,}'), '\n\n');
  }
}
