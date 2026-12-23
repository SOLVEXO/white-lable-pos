import 'package:flutter_test/flutter_test.dart';
import 'package:solvexo_pos/app/data/scale/scale_barcode.dart';

void main() {
  const parser = ScaleBarcodeParser();
  final price = ScaleRule.defaults[0], weight = ScaleRule.defaults[1];

  test('price-embedded label: item code and price come out, check digit is verified', () {
    final code = ScaleBarcodeParser.build(price, '12345', 1250);
    expect(code.length, 13);
    final s = parser.parse(code)!;
    expect(s.itemCode, '12345');
    expect(s.priceMinor, 1250);
    expect(s.grams, isNull);
  });

  test('weight-embedded label: grams, with a weight step', () {
    final code = ScaleBarcodeParser.build(weight, '00042', 1750);
    expect(parser.parse(code)!.grams, 1750);
    const tens = ScaleRule(prefix: '23', mode: ScaleMode.weight, weightUnitGrams: 10);
    expect(const ScaleBarcodeParser(rules: [tens]).parse(ScaleBarcodeParser.build(tens, '7', 125))!.grams, 1250);
  });

  test('a bad check digit, a normal barcode, a wrong length or a letter is not a scale label', () {
    final code = ScaleBarcodeParser.build(price, '12345', 1250);
    final bad = '${code.substring(0, 12)}${(int.parse(code[12]) + 1) % 10}';
    expect(parser.parse(bad), isNull);
    expect(parser.parse('4006381333931'), isNull);
    expect(parser.parse('2012345012345'), isNull); // prefix 20 is not configured
    expect(parser.parse('21234A0125000'), isNull);
    expect(parser.parse('  '), isNull);
  });

  test('inner check digit variant is verified too', () {
    const r = ScaleRule(prefix: '22', mode: ScaleMode.weight, valueDigits: 4, innerCheck: true);
    final p = const ScaleBarcodeParser(rules: [r]);
    final code = ScaleBarcodeParser.build(r, '12345', 980);
    expect(p.parse(code)!.grams, 980);
    final tampered = '${code.substring(0, 7)}${(int.parse(code[7]) + 1) % 10}${code.substring(8, 12)}';
    expect(p.parse('$tampered${ean13Check(tampered)}'), isNull);
  });

  test('price for weight rounds to minor units', () {
    expect(priceForWeight(pricePerKgMinor: 45000, grams: 1750), 78750);
    expect(priceForWeight(pricePerKgMinor: 333, grams: 1), 0);
    expect(priceForWeight(pricePerKgMinor: 1000, grams: 505), 505);
  });

  test('scale hardware: stable reading wins; unstable / missing falls back to manual entry', () async {
    expect(await stableWeight(MockScale(const [ReadingX(500, false), ReadingX(812), ReadingX(813)])), 813);
    expect(await stableWeight(MockScale(const [ScaleReading(100, stable: false), ScaleReading(0)])), isNull);
    expect(await stableWeight(const NoScale()), isNull);
    expect(await stableWeight(MockScale(const [null])), isNull);
  });
}

class ReadingX extends ScaleReading {
  const ReadingX(super.grams, [bool stable = true]) : super(stable: stable);
}
