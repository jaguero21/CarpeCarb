/// Cleans up raw OCR text from recipe scans before the user
/// reviews it in the text field.
class ScanTextFormatter {
  ScanTextFormatter._();

  /// Cleans raw OCR output for recipe editing.
  static String format(String raw) {
    var text = raw;

    // Normalize unicode fractions to ASCII.
    text = _normalizeFractions(text);

    // Collapse runs of whitespace within lines.
    text = text.replaceAll(RegExp(r'[^\S\n]+'), ' ');

    // Trim each line and drop blank lines.
    final lines = text
        .split('\n')
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList();

    // Fix common OCR measurement misreads.
    final cleaned = lines.map(_fixMeasurements).toList();

    return cleaned.join('\n');
  }

  /// Replaces unicode fraction characters with ASCII
  /// equivalents so the AI and user see consistent text.
  static String _normalizeFractions(String text) {
    const fractions = {
      '½': '1/2',
      '⅓': '1/3',
      '⅔': '2/3',
      '¼': '1/4',
      '¾': '3/4',
      '⅕': '1/5',
      '⅖': '2/5',
      '⅗': '3/5',
      '⅘': '4/5',
      '⅙': '1/6',
      '⅚': '5/6',
      '⅛': '1/8',
      '⅜': '3/8',
      '⅝': '5/8',
      '⅞': '7/8',
    };
    var result = text;
    for (final entry in fractions.entries) {
      result = result.replaceAll(entry.key, entry.value);
    }
    return result;
  }

  // Patterns for common OCR misreads of measurements.
  // Each entry: (pattern, replacement).
  static final _measurementFixes = [
    // "top." or "top" misread for "tsp" — only after a digit
    (RegExp(r'(?<=\d\s?)top\.?(?=\s|$)', caseSensitive: false), 'tsp'),
    // "tbps" or "tblsp" for "tbsp"
    (RegExp(r'\btbps\b|\btblsp\b', caseSensitive: false), 'tbsp'),
    // "0z" (zero instead of O) for "oz"
    (RegExp(r'\b0z\b'), 'oz'),
    // "c." as cup abbreviation — normalize to "cup"
    (RegExp(r'\bc\.\B'), 'cup'),
  ];

  static String _fixMeasurements(String line) {
    var result = line;
    for (final (pattern, replacement) in _measurementFixes) {
      result = result.replaceAll(pattern, replacement);
    }
    return result;
  }
}
