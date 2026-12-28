/// Quantities: whole units print as "3"; a weighed item prints as "0.750 kg". Sums keep 3 decimals so 0.3 + 0.4 is 0.7 kg, not 0.7000000000000001.
library;

/// Adds two quantities exactly to 3 decimals (kg precision).
num addQty(num a, num b) => (((a + b) * 1000).round()) / 1000;

/// `unit` is `'kg'` for a weighed item (the server stamps it); null = whole units. A fractional quantity with no unit prints without trailing zeros.
String formatQty(num q, {String? unit}) {
  if (unit == 'kg') return '${q.toStringAsFixed(3)} kg';
  if (q == q.roundToDouble()) return '${q.round()}';
  return q
      .toStringAsFixed(3)
      .replaceFirst(RegExp(r'0+$'), '')
      .replaceFirst(RegExp(r'\.$'), '');
}

/// Parses a JSON quantity: num or numeric string; null when absent. Never throws, never truncates.
num? parseQty(dynamic v) =>
    v is num ? v : (v is String ? num.tryParse(v) : null);
