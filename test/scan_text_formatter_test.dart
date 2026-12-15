import 'package:carb_tracker/utils/scan_text_formatter.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('ScanTextFormatter.format', () {
    test('normalizes unicode fractions', () {
      expect(
        ScanTextFormatter.format('1½ cups flour'),
        '11/2 cups flour',
      );
      expect(
        ScanTextFormatter.format('¾ cup sugar'),
        '3/4 cup sugar',
      );
    });

    test('collapses whitespace within lines', () {
      expect(
        ScanTextFormatter.format('1   cup    flour'),
        '1 cup flour',
      );
    });

    test('removes blank lines', () {
      expect(
        ScanTextFormatter.format('1 cup flour\n\n\n2 eggs'),
        '1 cup flour\n2 eggs',
      );
    });

    test('trims each line', () {
      expect(
        ScanTextFormatter.format('  1 cup flour  \n  2 eggs  '),
        '1 cup flour\n2 eggs',
      );
    });

    test('fixes "top." to "tsp"', () {
      expect(
        ScanTextFormatter.format('1 top. salt'),
        '1 tsp salt',
      );
      expect(
        ScanTextFormatter.format('2 top cinnamon'),
        '2 tsp cinnamon',
      );
    });

    test('fixes "tbps" and "tblsp" to "tbsp"', () {
      expect(
        ScanTextFormatter.format('1 tbps butter'),
        '1 tbsp butter',
      );
      expect(
        ScanTextFormatter.format('2 tblsp oil'),
        '2 tbsp oil',
      );
    });

    test('fixes "0z" (zero) to "oz"', () {
      expect(
        ScanTextFormatter.format('8 0z cream cheese'),
        '8 oz cream cheese',
      );
    });

    test('normalizes "c." to "cup"', () {
      expect(
        ScanTextFormatter.format('1 c. flour'),
        '1 cup flour',
      );
    });

    test('handles combined issues', () {
      final raw = '  1½ c. flour  \n\n'
          '  2  top.  salt  \n'
          '  8 0z  cream cheese  ';
      expect(
        ScanTextFormatter.format(raw),
        '11/2 cup flour\n'
            '2 tsp salt\n'
            '8 oz cream cheese',
      );
    });

    test('returns empty string for blank input', () {
      expect(ScanTextFormatter.format(''), '');
      expect(ScanTextFormatter.format('   \n\n   '), '');
    });

    test('does not rewrite "top" in prose', () {
      expect(
        ScanTextFormatter.format('Top with cheese'),
        'Top with cheese',
      );
      expect(
        ScanTextFormatter.format('top round steak'),
        'top round steak',
      );
    });
  });
}
