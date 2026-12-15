/// Pure barcode → modules (true = bar). Used to draw barcodes into raster labels; the native languages use their own barcode commands.
class BarcodeEncoder {
  BarcodeEncoder._();

  static const _l = ['0001101', '0011001', '0010011', '0111101', '0100011', '0110001', '0101111', '0111011', '0110111', '0001011'];
  static const _g = ['0100111', '0110011', '0011011', '0100001', '0011101', '0111001', '0000101', '0010001', '0001001', '0010111'];
  static const _r = ['1110010', '1100110', '1101100', '1000010', '1011100', '1001110', '1010000', '1000100', '1001000', '1110100'];
  static const _parity = ['LLLLLL', 'LLGLGG', 'LLGGLG', 'LLGGGL', 'LGLLGG', 'LGGLLG', 'LGGGLL', 'LGLGLG', 'LGLGGL', 'LGGLGL'];

  /// GS1 check digit for the first 12 (EAN-13) / 7 (EAN-8) / 11 (UPC-A) digits.
  static int checkDigit(String body) {
    var sum = 0;
    for (var i = 0; i < body.length; i++) {
      final d = body.codeUnitAt(body.length - 1 - i) - 48;
      sum += i.isEven ? d * 3 : d;
    }
    return (10 - sum % 10) % 10;
  }

  static bool isValidEan13(String s) => RegExp(r'^\d{13}$').hasMatch(s) && checkDigit(s.substring(0, 12)) == s.codeUnitAt(12) - 48;

  /// 95 modules. Throws [ArgumentError] unless [digits] is 13 digits with a correct check digit.
  static List<bool> ean13(String digits) {
    if (!isValidEan13(digits)) throw ArgumentError('Not a valid EAN-13: $digits');
    final d = digits.split('').map(int.parse).toList();
    final p = _parity[d[0]];
    final b = StringBuffer('101');
    for (var i = 0; i < 6; i++) {
      b.write(p[i] == 'L' ? _l[d[i + 1]] : _g[d[i + 1]]);
    }
    b.write('01010');
    for (var i = 7; i < 13; i++) {
      b.write(_r[d[i]]);
    }
    b.write('101');
    return [for (final c in b.toString().split('')) c == '1'];
  }

  // Code 128 patterns (bar/space widths), index = value 0..106.
  static const _c128 = [
    '212222', '222122', '222221', '121223', '121322', '131222', '122213', '122312', '132212', '221213', '221312', '231212', '112232', '122132', '122231',
    '113222', '123122', '123221', '223211', '221132', '221231', '213212', '223112', '312131', '311222', '321122', '321221', '312212', '322112', '322211',
    '212123', '212321', '232121', '111323', '131123', '131321', '112313', '132113', '132311', '211313', '231113', '231311', '112133', '112331', '132131',
    '113123', '113321', '133121', '313121', '211331', '231131', '213113', '213311', '213131', '311123', '311321', '331121', '312113', '312311', '332111',
    '314111', '221411', '431111', '111224', '111422', '121124', '121421', '141122', '141221', '112214', '112412', '122114', '122411', '142112', '142211',
    '241211', '221114', '413111', '241112', '134111', '111242', '121142', '121241', '114212', '124112', '124211', '411212', '421112', '421211', '212141',
    '214121', '412121', '111143', '111341', '131141', '114113', '114311', '411113', '411311', '113141', '114131', '311141', '411131', '211412', '211214',
    '211232', '2331112',
  ];

  /// Code 128 (set B for text, set C for long all-digit strings unless [forceSetB] — the native ESC/POS receipt barcode is always set B). Printable ASCII only; throws [ArgumentError] otherwise.
  static List<bool> code128(String text, {bool forceSetB = false}) {
    if (text.isEmpty || text.codeUnits.any((c) => c < 32 || c > 126)) throw ArgumentError('Code 128 text must be printable ASCII.');
    final values = <int>[];
    final allDigits = !forceSetB && RegExp(r'^\d+$').hasMatch(text) && text.length >= 4 && text.length.isEven;
    if (allDigits) {
      values.add(105);
      for (var i = 0; i < text.length; i += 2) {
        values.add(int.parse(text.substring(i, i + 2)));
      }
    } else {
      values.add(104);
      for (final c in text.codeUnits) {
        values.add(c - 32);
      }
    }
    var sum = values.first;
    for (var i = 1; i < values.length; i++) {
      sum += values[i] * i;
    }
    values
      ..add(sum % 103)
      ..add(106);
    final out = <bool>[];
    for (final v in values) {
      var bar = true;
      for (final w in _c128[v].split('')) {
        for (var k = 0; k < int.parse(w); k++) {
          out.add(bar);
        }
        bar = !bar;
      }
    }
    return out;
  }
}
