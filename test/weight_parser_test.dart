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

  test('compound food names are not parsed as weights', () {
    expect(parseWeight('1 pound cake'), isNull);
    expect(parseWeight('2 pound cake'), isNull);
  });

  test('weight with "of" separator still parses', () {
    final r = parseWeight('1 pound of cake');
    expect(r, isNotNull);
    expect(r!.value, 1);
    expect(r.unit, 'pound');
    expect(r.foodText, 'cake');
  });
}
