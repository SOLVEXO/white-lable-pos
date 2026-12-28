/// L7 — weighing-scale barcodes (price- or weight-embedded EAN-13) and the scale hardware interface.
///
/// Layout (default, configurable per store): `PP IIIII VVVVV C` — 2-digit prefix (21 = price, 22 = weight, 23 spare), 5-digit item code, 5-digit
/// value, EAN check digit. Variants: [ScaleRule.innerCheck] adds a check digit after the item code (`PP IIIII c VVVV C`). Prefixes 21/22/23 are
/// reserved for scales: the in-store barcode generator never produces them (server, `generateInStoreEan13`).
/// The item code is matched against the product's own barcode/SKU "scale code" (the first `PP IIIII` + zeros form, or `plu`).
library;

enum ScaleMode { price, weight }

class ScaleRule {
  const ScaleRule({required this.prefix, required this.mode, this.itemDigits = 5, this.valueDigits = 5, this.innerCheck = false, this.weightUnitGrams = 1, this.priceDecimals = 2});

  /// two digits, normally 21 / 22 / 23
  final String prefix;
  final ScaleMode mode;
  final int itemDigits, valueDigits;
  final bool innerCheck;

  /// weight: grams per value unit (1 = value is grams; 10 = value is in 10 g steps)
  final int weightUnitGrams;

  /// price: the value is in 10^-priceDecimals of the currency unit (2 → minor units of a 2-decimal currency)
  final int priceDecimals;

  int get length => 2 + itemDigits + (innerCheck ? 1 : 0) + valueDigits + 1;

  static const defaults = [ScaleRule(prefix: '21', mode: ScaleMode.price), ScaleRule(prefix: '22', mode: ScaleMode.weight)];

  factory ScaleRule.fromJson(Map<String, dynamic> j) => ScaleRule(
        prefix: '${j['prefix']}',
        mode: j['mode'] == 'price' ? ScaleMode.price : ScaleMode.weight,
        itemDigits: (j['itemDigits'] as num?)?.toInt() ?? 5,
        valueDigits: (j['valueDigits'] as num?)?.toInt() ?? 5,
        innerCheck: j['innerCheck'] == true,
        weightUnitGrams: (j['weightUnitGrams'] as num?)?.toInt() ?? 1,
        priceDecimals: (j['priceDecimals'] as num?)?.toInt() ?? 2,
      );
}

/// What a scale label says. Exactly one of [priceMinor] / [grams] is set, by the rule's mode.
class ScaleScan {
  const ScaleScan({required this.itemCode, required this.rule, this.priceMinor, this.grams});
  final String itemCode;
  final ScaleRule rule;
  final int? priceMinor, grams;
}

/// EAN-13 check digit of the first 12 digits.
int ean13Check(String first12) {
  var sum = 0;
  for (var i = 0; i < 12; i++) {
    sum += int.parse(first12[i]) * (i.isEven ? 1 : 3);
  }
  return (10 - sum % 10) % 10;
}

bool isValidEan13(String code) => RegExp(r'^\d{13}$').hasMatch(code) && ean13Check(code.substring(0, 12)) == int.parse(code[12]);

class ScaleBarcodeParser {
  const ScaleBarcodeParser({this.rules = ScaleRule.defaults});
  final List<ScaleRule> rules;

  /// null = not a scale label (so the normal barcode lookup carries on). A scale label with a bad check digit is also null: never guess a price.
  ScaleScan? parse(String raw) {
    final code = raw.trim();
    if (!RegExp(r'^\d{13}$').hasMatch(code) || !isValidEan13(code)) return null;
    for (final r in rules) {
      if (!code.startsWith(r.prefix) || code.length != r.length) continue;
      var i = 2;
      final item = code.substring(i, i += r.itemDigits);
      if (r.innerCheck) {
        final chk = int.parse(code[i++]);
        if (_check(item) != chk) return null;
      }
      final value = int.parse(code.substring(i, i + r.valueDigits));
      return r.mode == ScaleMode.price ? ScaleScan(itemCode: item, rule: r, priceMinor: value) : ScaleScan(itemCode: item, rule: r, grams: value * r.weightUnitGrams);
    }
    return null;
  }

  /// weighted mod-10 check over the item code (3,1,3,1…), the usual in-label check
  static int _check(String s) {
    var sum = 0;
    for (var i = 0; i < s.length; i++) {
      sum += int.parse(s[i]) * (i.isEven ? 3 : 1);
    }
    return (10 - sum % 10) % 10;
  }

  /// The product-side "scale code" of an item: the label with a zero value (what a product's own barcode holds so the till can match it).
  static String scaleCode(ScaleRule r, String itemCode) => build(r, itemCode, 0);

  /// Builds a label (tests, printing a scale-style label): the inverse of [parse].
  static String build(ScaleRule r, String itemCode, int value) {
    final body = StringBuffer(r.prefix)..write(itemCode.padLeft(r.itemDigits, '0'));
    if (r.innerCheck) body.write(_check(itemCode.padLeft(r.itemDigits, '0')));
    body.write(value.toString().padLeft(r.valueDigits, '0'));
    final b = body.toString();
    return '$b${ean13Check(b)}';
  }
}

/// Line total for a weighed item: unit price per kilogram × grams, rounded to minor units (half up).
int priceForWeight({required int pricePerKgMinor, required int grams}) => ((pricePerKgMinor * grams) / 1000).round();

/// A reading from a scale. [stable] false = still settling (do not sell).
class ScaleReading {
  const ScaleReading(this.grams, {this.stable = true});
  final int grams;
  final bool stable;
}

/// Scale hardware: the till asks for the current weight. Real devices (serial / USB / Bluetooth, Sunmi built-in scales) plug in behind this;
/// none is bundled (no vendor SDK approved). Without one, the cashier types the weight by hand.
abstract class ScaleHardware {
  bool get available;
  Future<ScaleReading?> read({Duration timeout = const Duration(seconds: 2)});
}

/// No scale connected: manual weight entry is used.
class NoScale implements ScaleHardware {
  const NoScale();
  @override
  bool get available => false;
  @override
  Future<ScaleReading?> read({Duration timeout = const Duration(seconds: 2)}) async => null;
}

/// A scripted scale for tests and demos.
class MockScale implements ScaleHardware {
  MockScale(this._readings);
  final List<ScaleReading?> _readings;
  int _i = 0;
  @override
  bool get available => true;
  @override
  Future<ScaleReading?> read({Duration timeout = const Duration(seconds: 2)}) async => _i < _readings.length ? _readings[_i++] : null;
}

/// Reads until the weight is stable (two stable readings in a row within [toleranceGrams]) or [attempts] run out. Null = no stable weight.
Future<int?> stableWeight(ScaleHardware scale, {int attempts = 6, int toleranceGrams = 2}) async {
  if (!scale.available) return null;
  int? last;
  for (var i = 0; i < attempts; i++) {
    final r = await scale.read();
    if (r == null) return null;
    if (r.stable && r.grams > 0) {
      if (last != null && (r.grams - last).abs() <= toleranceGrams) return r.grams;
      last = r.grams;
    } else {
      last = null;
    }
  }
  return null;
}

/// The scale adapter the till uses. None is bundled, so it is [NoScale] until a vendor adapter sets [current] (the Weight sheet's
/// "Read from scale" button enables itself when `current.available`).
class ScaleHardwareHolder {
  ScaleHardwareHolder._();
  static ScaleHardware current = const NoScale();
}
