// P1.7 — driver byte snapshots per language (text + raster), fixed inputs only.

import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:solvexo_pos/app/printing/drivers/print_driver.dart';
import 'package:solvexo_pos/app/printing/models/label_job.dart';
import 'package:solvexo_pos/app/printing/models/printer_preset.dart';
import 'package:solvexo_pos/app/printing/models/printer_profile.dart';
import 'package:solvexo_pos/utils/receipt_logo.dart';

import 'golden_bytes.dart';

const _label = PrinterProfile(id: 'l', name: 'Label', role: PrinterRole.label, widthMm: 50, heightMm: 30, gapMm: 2, darkness: 8, speed: 4);

/// 16 × 3 dots: a diagonal + a full row — exercises MSB order and polarity.
final _bmp = LogoBitmap(width: 16, height: 3, bits: Uint8List.fromList([0x80, 0x01, 0x40, 0x02, 0xFF, 0xFF]));

const _job = LabelJob(widthMm: 50, heightMm: 30, copies: 2, elements: [
  LabelText(10, 8, 'Tea "Gold" 250g', heightDots: 24),
  LabelBarcode(10, 50, '2000000000015', type: LabelBarcodeType.ean13, heightDots: 60),
  LabelBarcode(10, 130, 'SKU-123', heightDots: 40),
]);

void main() {
  group('native labels', () {
    test('TSPL', () => expectGoldenBytes('tspl_native', const TsplDriver().nativeLabel(_job, _label)));
    test('ZPL', () => expectGoldenBytes('zpl_native', const ZplDriver().nativeLabel(_job, _label)));
    test('CPCL', () => expectGoldenBytes('cpcl_native', const CpclDriver().nativeLabel(_job, _label)));
    test('ESC/POS has no native labels', () {
      expect(const EscPosDriver().supportsNativeLabels, isFalse);
      expect(() => const EscPosDriver().nativeLabel(_job, _label), throwsUnsupportedError);
    });
    test('TSPL black-mark media uses BLINE, ZPL uses ^MNM', () {
      final bm = _label.copyWith(blackMark: true);
      expect(dumpBytes(const TsplDriver().nativeLabel(_job, bm)), contains('BLINE 2 mm'));
      expect(dumpBytes(const ZplDriver().nativeLabel(_job, bm)), contains('^MNM'));
    });
    test('text can never break out of a command (quotes, ^ and ~ are neutralised)', () {
      const evil = LabelJob(widthMm: 40, heightMm: 30, elements: [LabelText(0, 0, 'a"b^c~d\r\ne')]);
      expect(dumpBytes(const TsplDriver().nativeLabel(evil, _label)), contains('"a\'b^c~d  e"'));
      final zpl = dumpBytes(const ZplDriver().nativeLabel(evil, _label));
      expect(zpl, contains('^FDa"b c d  e^FS'));
    });
  });

  group('raster mode in EVERY driver', () {
    test('ESC/POS GS v 0', () => expectGoldenBytes('escpos_raster', const EscPosDriver().raster(_bmp, _label.copyWith(cutter: true))));
    test('TSPL BITMAP (inverted: 0 = black)', () => expectGoldenBytes('tspl_raster', const TsplDriver().raster(_bmp, _label)));
    test('ZPL ^GFA', () => expectGoldenBytes('zpl_raster', const ZplDriver().raster(_bmp, _label)));
    test('CPCL EG', () => expectGoldenBytes('cpcl_raster', const CpclDriver().raster(_bmp, _label)));
    test('ESC/POS tall bitmaps are sent in bands of 128 rows', () {
      final tall = LogoBitmap(width: 8, height: 300, bits: Uint8List(300));
      final bytes = const EscPosDriver().raster(tall, _label);
      var headers = 0;
      for (var i = 0; i < bytes.length - 3; i++) {
        if (bytes[i] == 0x1D && bytes[i + 1] == 0x76 && bytes[i + 2] == 0x30) headers++;
      }
      expect(headers, 3); // 128 + 128 + 44
    });
    test('copies: ESC/POS repeats the receipt, label languages set the quantity', () {
      expect(const TsplDriver().raster(_bmp, _label, copies: 3).length, greaterThan(0));
      expect(dumpBytes(const TsplDriver().raster(_bmp, _label, copies: 3)), contains('PRINT 1,3'));
      expect(dumpBytes(const ZplDriver().raster(_bmp, _label, copies: 3)), contains('^PQ3'));
      expect(dumpBytes(const CpclDriver().raster(_bmp, _label, copies: 3)), contains('! 0 200 200 3 3'));
    });
  });

  group('Invert image (a wrong polarity guess is fixed in settings, not code)', () {
    test('profile flag round-trips and defaults off', () {
      expect(_label.invertImage, isFalse);
      expect(PrinterProfile.fromJson(_label.copyWith(invertImage: true).toJson())!.invertImage, isTrue);
      expect(PrinterProfile.fromJson({'id': 'a'})!.invertImage, isFalse);
    });
    test('TSPL: default inverts bytes (0 = black); the switch sends them as-is', () {
      expect(dumpBytes(const TsplDriver().raster(_bmp, _label)), contains(r'\x7f\xfe\xbf\xfd\x00\x00'));
      expect(dumpBytes(const TsplDriver().raster(_bmp, _label.copyWith(invertImage: true))), contains(r'\x80\x01@\x02\xff\xff'));
    });
    test('ZPL / CPCL / ESC/POS: the switch flips every data byte', () {
      expect(dumpBytes(const ZplDriver().raster(_bmp, _label.copyWith(invertImage: true))), contains('^GFA,6,6,2,7FFEBFFD0000'));
      expect(dumpBytes(const CpclDriver().raster(_bmp, _label.copyWith(invertImage: true))), contains(r'\x7f\xfe\xbf\xfd\x00\x00'));
      expect(dumpBytes(const EscPosDriver().raster(_bmp, _label.copyWith(invertImage: true))), contains(r'\x7f\xfe\xbf\xfd\x00\x00'));
    });
    test('presets carry a default; toProfile copies it', () {
      expect(PrinterPresets.all.every((p) => p.invertImage == false), isTrue);
      expect(const PrinterPreset(id: 'x', name: 'X', role: PrinterRole.label, language: PrinterLanguage.tspl, widthMm: 40, invertImage: true).toProfile(id: 'i', name: 'n').invertImage, isTrue);
    });
  });

  group('encodeLabel chooses raster when it must', () {
    test('non-Latin text forces raster even in native mode', () {
      const urdu = LabelJob(widthMm: 50, heightMm: 30, elements: [LabelText(0, 0, 'چائے')]);
      expect(urdu.needsRaster, isTrue);
      expect(() => const TsplDriver().encodeLabel(urdu, _label), throwsStateError); // no bitmap supplied
      expect(dumpBytes(const TsplDriver().encodeLabel(urdu, _label, bitmap: _bmp)), contains('BITMAP'));
    });
    test('raster-mode profile uses the bitmap, native-mode profile the native commands', () {
      expect(dumpBytes(const ZplDriver().encodeLabel(_job, _label.copyWith(mode: PrintMode.raster), bitmap: _bmp)), contains('^GFA'));
      expect(dumpBytes(const ZplDriver().encodeLabel(_job, _label)), contains('^BEN'));
    });
    test('ESC/POS always rasters a label', () => expect(dumpBytes(const EscPosDriver().encodeLabel(_job, _label, bitmap: _bmp)), contains('\\x1dv0')));
  });

  group('probes and calibration', () {
    test('probes are one short slip / label each', () {
      expectGoldenBytes('probe_escpos', const EscPosDriver().probe(_label));
      expectGoldenBytes('probe_tspl', const TsplDriver().probe(_label));
      expectGoldenBytes('probe_zpl', const ZplDriver().probe(_label));
      expectGoldenBytes('probe_cpcl', const CpclDriver().probe(_label));
      for (final l in PrinterLanguage.values) {
        final s = dumpBytes(PrintDrivers.of(l).probe(_label));
        expect(s.contains('PRINT 1,1') || !s.contains('PRINT 1,'), isTrue);
        expect(s, isNot(contains('^PQ'))); // never a quantity
      }
    });
    test('calibration: TSPL GAPDETECT, ZPL ~JC, others none', () {
      expect(dumpBytes(const TsplDriver().calibrate(_label)), contains('GAPDETECT'));
      expect(dumpBytes(const TsplDriver().calibrate(_label.copyWith(blackMark: true))), contains('AUTODETECT'));
      expect(dumpBytes(const ZplDriver().calibrate(_label)), '~JC');
      expect(const CpclDriver().calibrate(_label), isEmpty);
      expect(const EscPosDriver().calibrate(_label), isEmpty);
    });
  });
}
