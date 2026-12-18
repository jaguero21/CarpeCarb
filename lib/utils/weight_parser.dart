/// Parses a leading weight specification from a food description.
///
/// Supported formats: "150g chicken", "200 grams rice", "8 oz steak",
/// "1.5 lbs ground beef", "500 kg something", etc.
/// Returns null when the input does not start with a recognizable weight.
class ParsedWeight {
  const ParsedWeight({
    required this.value,
    required this.unit,
    required this.foodText,
  });

  /// The numeric weight value (e.g. 150.0).
  final double value;

  /// The unit as typed by the user (e.g. "g", "grams", "oz", "lbs").
  final String unit;

  /// The remainder of the input after the weight prefix is removed.
  final String foodText;

  /// Normalized weight string for the server: `<value> <base-unit>`.
  /// Uses the canonical abbreviation so the server always gets a consistent form.
  String get weightString => '$_formattedValue $_normalizedUnit';

  /// Format value: drop the decimal point for whole numbers.
  String get _formattedValue {
    if (value == value.truncateToDouble()) {
      return value.toInt().toString();
    }
    return value.toString();
  }

  /// Canonical unit abbreviation.
  String get _normalizedUnit {
    final lower = unit.toLowerCase();
    if (lower == 'g' || lower == 'gram' || lower == 'grams') return 'g';
    if (lower == 'oz' || lower == 'ounce' || lower == 'ounces') return 'oz';
    if (lower == 'lb' || lower == 'lbs' || lower == 'pound' || lower == 'pounds') return 'lbs';
    if (lower == 'kg') return 'kg';
    return lower;
  }
}

// Matches a leading weight: optional whitespace, number (int or decimal),
// optional whitespace, unit keyword, then a word boundary.
final _weightRegex = RegExp(
  r'^\s*(\d+(?:\.\d+)?)\s*(g|grams?|oz|ounces?|lbs?|pounds?|kg)\b\s*(.+)',
  caseSensitive: false,
);

// Unit + noun combinations that are food names, not weights.
const _compoundFoods = {'pound cake', 'gram flour'};

/// Extracts a leading weight specification from [input].
///
/// Returns a [ParsedWeight] when the input begins with a weight (e.g.
/// "150g chicken breast"), or null when no weight is found or the weight
/// is not at the very start of the string.
ParsedWeight? parseWeight(String input) {
  final match = _weightRegex.firstMatch(input);
  if (match == null) return null;

  final value = double.parse(match.group(1)!);
  final unit = match.group(2)!;
  var foodText = match.group(3)!.trim();

  // Reject compound food names like "pound cake".
  final firstWord = foodText.split(RegExp(r'\s+')).first;
  final compound =
      '${unit.toLowerCase()} ${firstWord.toLowerCase()}';
  if (_compoundFoods.contains(compound)) return null;

  // Strip a leading "of " so "1 pound of cake" → "cake".
  if (foodText.startsWith(RegExp(r'of\s+', caseSensitive: false))) {
    foodText = foodText.replaceFirst(
      RegExp(r'^of\s+', caseSensitive: false),
      '',
    );
  }

  return ParsedWeight(
    value: value,
    unit: unit,
    foodText: foodText,
  );
}
