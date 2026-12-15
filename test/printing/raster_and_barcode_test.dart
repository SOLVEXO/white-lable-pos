// P1.7 — barcode encoders + the raster renderer (the dots that print are the dots the preview shows).

import 'package:flutter_test/flutter_test.dart';
import 'package:solvexo_pos/app/printing/models/label_job.dart';
import 'package:solvexo_pos/app/printing/raster/barcode_encoder.dart';
import 'package:solvexo_pos/app/printing/raster/label_rasterizer.dart';
import 'package:flutter/painting.dart' show TextAlign;

String _bits(List<bool> m) => m.map((b) => b ? '1' : '0').join();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('EAN-13', () {
    test('check digit (GS1)', () {
      expect(BarcodeEncoder.checkDigit('400638133393'), 1);
      expect(BarcodeEncoder.checkDigit('200000000001'), 5);
      expect(BarcodeEncoder.isValidEan13('4006381333931'), isTrue);
      expect(BarcodeEncoder.isValidEan13('4006381333932'), isFalse);
      expect(BarcodeEncoder.isValidEan13('400638133393'), isFalse);
    });
    test('95 modules with guards; known pattern for 4006381333931', () {
      final m = BarcodeEncoder.ean13('4006381333931');
      expect(m.length, 95);
      final s = _bits(m);
      expect(s.startsWith('101'), isTrue);
      expect(s.substring(45, 50), '01010');
      expect(s.endsWith('101'), isTrue);
      // first digit 4 → parity LGLLGG; left digits 0,0,6,3,8,1 → L0 G0 L6 L3 G8 G1
      expect(s.substring(3, 3 + 7 * 6), '0001101' '0100111' '0101111' '0111101' '0001001' '0110011');
    });
    test('a wrong check digit is refused (never an unscannable label)', () => expect(() => BarcodeEncoder.ean13('4006381333932'), throwsArgumentError));
  });

  group('Code 128', () {
    test('every pattern is 11 modules (stop 13) and the encoding is self-consistent', () {
      final a = BarcodeEncoder.code128('A');
      expect(a.length, 11 * 3 + 13); // start, A, check, stop
      expect(_bits(a).startsWith('11010010000'), isTrue); // start B
      expect(_bits(a).endsWith('1100011101011'), isTrue); // stop
    });
    test('long digit strings use set C (half the symbols)', () {
      expect(BarcodeEncoder.code128('123456').length, 11 * (1 + 3 + 1) + 13);
      expect(BarcodeEncoder.code128('12345').length, greaterThan(BarcodeEncoder.code128('123456').length - 1));
    });
    test('text outside printable ASCII is refused', () {
      expect(() => BarcodeEncoder.code128('چائے'), throwsArgumentError);
      expect(() => BarcodeEncoder.code128(''), throwsArgumentError);
    });
  });

  group('rasterizer (real dart:ui)', () {
    testWidgets('label: exact dot size, black bars where the barcode is, white elsewhere', (t) async {
      await t.runAsync(() async {
        const job = LabelJob(widthMm: 40, heightMm: 30, elements: [LabelBarcode(16, 16, '2000000000015', type: LabelBarcodeType.ean13, heightDots: 60, moduleDots: 2, humanReadable: false)]);
        final bmp = await PrintRasterizer.label(job, dpi: 203);
        expect(bmp.width, 320); // 40 mm @ 203 dpi = 319.7 → 320 (multiple of 8)
        expect(bmp.height, 240);
        // inside the left guard bar (module 0 is a bar) → black; far outside the barcode → white
        expect(bmp.dot(16, 40), isTrue);
        expect(bmp.dot(16 + 2, 40), isFalse); // module 1 is a space
        expect(bmp.dot(4, 4), isFalse);
        expect(bmp.dot(300, 200), isFalse);
      });
    });
    testWidgets('text produces dots; Urdu text produces dots too (shaped by the platform, not "?")', (t) async {
      await t.runAsync(() async {
        for (final txt in ['Tea 250g', 'چائے ٹیسٹ']) {
          final bmp = await PrintRasterizer.lines([RasterLine(txt, size: 28)], widthDots: 384);
          expect(bmp.width, 384);
          expect(bmp.bits.any((b) => b != 0), isTrue, reason: txt);
        }
      });
    });
    testWidgets('lines: width is fixed, height follows the content, a QR is centred', (t) async {
      await t.runAsync(() async {
        final one = await PrintRasterizer.lines([const RasterLine('a', size: 24, align: TextAlign.center)], widthDots: 384);
        final three = await PrintRasterizer.lines([for (var i = 0; i < 3; i++) const RasterLine('a', size: 24)], widthDots: 384);
        expect(three.height, closeTo(one.height * 3, 3));
        final qr = await PrintRasterizer.lines([const RasterLine.qr('https://example.com/r/1')], widthDots: 384);
        expect(qr.height, greaterThan(100)); // modules × 5 dots
        var left = 0, right = 0;
        for (var y = 0; y < qr.height; y++) {
          for (var x = 0; x < 192; x++) {
            if (qr.dot(x, y)) left++;
            if (qr.dot(192 + x, y)) right++;
          }
        }
        expect((left - right).abs(), lessThan((left + right) * 0.2));
      });
    });
    testWidgets('a bad EAN-13 value never renders a wrong barcode (throws)', (t) async {
      await t.runAsync(() async {
        const job = LabelJob(widthMm: 40, heightMm: 30, elements: [LabelBarcode(0, 0, '2000000000014', type: LabelBarcodeType.ean13)]);
        await expectLater(PrintRasterizer.label(job, dpi: 203), throwsArgumentError);
      });
    });
  });
}
