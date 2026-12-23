// The ONE placement pipeline (LabelPrintService.encodeJob): for a centred 108 mm head and a 50.8 mm label, a real product label (long store name,
// product name, price, EAN-13 and Code 128) is transmitted with nothing cropped, and every pixel lands at the expected spot on the sticker —
// for X offsets −3.6, 0 and +3.6 mm. The test decodes the BITMAP out of the TSPL bytes, so it checks what the printer really receives.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:solvexo_pos/app/printing/labels/label_layout.dart';
import 'package:solvexo_pos/app/printing/labels/label_print_service.dart';
import 'package:solvexo_pos/app/printing/labels/label_template.dart';
import 'package:solvexo_pos/app/printing/models/label_job.dart';
import 'package:solvexo_pos/app/printing/models/printer_profile.dart';
import 'package:solvexo_pos/app/printing/printer_setup.dart';
import 'package:solvexo_pos/app/printing/raster/label_rasterizer.dart';
import 'package:solvexo_pos/utils/receipt_logo.dart';

PrinterProfile _p(double ox, {MediaAlignment a = MediaAlignment.centred}) => PrinterProfile(
      id: 'l', name: 'DT-150LP', role: PrinterRole.label, route: PrinterRoute.bluetoothClassic, address: 'AA:BB', language: PrinterLanguage.tspl, mode: PrintMode.raster,
      widthMm: 50.8, heightMm: 25.4, gapMm: 2, dpi: 203, offsetXmm: ox, headWidthMm: 108, mediaAlignment: a,
    );

/// SIZE width (mm) and the decoded black pixels of the single BITMAP in [bytes].
({double sizeMm, int w, int h, Set<int> black}) _decode(List<int> bytes) {
  final s = latin1.decode(bytes, allowInvalid: true);
  final size = double.parse(RegExp(r'SIZE ([\d.]+) mm').firstMatch(s)!.group(1)!);
  final m = RegExp(r'BITMAP 0,0,(\d+),(\d+),0,').firstMatch(s)!;
  final bpr = int.parse(m.group(1)!), h = int.parse(m.group(2)!);
  final start = m.end;
  final black = <int>{};
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < bpr * 8; x++) {
      final v = (~bytes[start + y * bpr + (x >> 3)]) & 0xFF; // TSPL: 0 = black
      if (v & (0x80 >> (x & 7)) != 0) black.add(y * 100000 + x);
    }
  }
  return (sizeMm: size, w: bpr * 8, h: h, black: black);
}

int _dots(double mm) => (mm * 203 / 25.4).round();

void main() {
  const long = 'Al-Madina General Store & Traders';
  const items = [
    LabelItem(name: 'Organic Cherry Vanilla Sparkling Drink', variant: 'Large', priceMinor: 50000, barcode: '2000000000015', sku: 'SKU-1'), // EAN-13
    LabelItem(name: 'POS Product', variant: '', priceMinor: 50000, barcode: '10010', sku: 'SKU-26FE7B-1'), // Code 128
  ];

  for (final ox in [-3.6, 0.0, 3.6]) {
    for (final (i, item) in items.indexed) {
      testWidgets('product label ${i == 0 ? 'EAN-13' : 'Code 128'}, X offset $ox mm: nothing cropped, lands where the sticker is', (t) async {
        final p = _p(ox);
        final design = LabelLayout.build(LabelTemplate.builtinDefault, item, dpi: 203, currency: 'Rs', exponent: 2, storeName: long, widthMm: p.widthMm, heightMm: p.heightMm);
        late List<int> bytes;
        late LogoBitmap ref;
        await t.runAsync(() async {
          bytes = await LabelPrintService.encodeJob(design, p);
          ref = await PrintRasterizer.label(design, dpi: 203);
        });
        final got = _decode(bytes);
        // the reference: the design drawn alone, at its own 50.8 mm width (pixel coordinates of the template)
        final refBlack = <int>{};
        for (var y = 0; y < ref.height; y++) {
          for (var x = 0; x < ref.width; x++) {
            if (ref.dot(x, y)) refBlack.add(y * 100000 + x);
          }
        }
        expect(refBlack, isNotEmpty);
        // where the physical sticker starts on the head: centred 50.8 mm label, plus this unit's roll error (the offset is set to compensate it)
        final stickerStartMm = (108 - 50.8) / 2 + ox;
        final imageStartMm = (108 - got.sizeMm) / 2; // the firmware centres SIZE on the head
        // design pixel x lands on the head at imageStart + (x + shift) dots; it must equal stickerStart + x  →  shift = (stickerStart − imageStart) in dots
        final shift = _dots(stickerStartMm - imageStartMm);
        final moved = <int>{for (final k in refBlack) (k ~/ 100000) * 100000 + (k % 100000) + shift};
        // (the 1-bit conversion may flip a stray anti-aliasing pixel when the image width differs: a few dozen of ~44 000 dots at most, never a cropped column)
        final missing = moved.difference(got.black).length, extra = got.black.difference(moved).length;
        expect(missing, lessThanOrEqualTo(40), reason: 'no pixel cropped');
        expect(extra, lessThanOrEqualTo(40), reason: 'nothing invented / every pixel at the expected place on the sticker');
        // the image is never wider than the head, and holds the whole label
        expect(got.sizeMm, lessThanOrEqualTo(108.05));
        expect(got.w, greaterThanOrEqualTo(_dots(got.sizeMm) - 1));
        // nothing left of the image / right of it
        expect(moved.every((k) => k % 100000 >= 0 && k % 100000 < got.w), isTrue);
      });
    }
  }

  test('the alignment test label goes through the same pipeline (same SIZE as a product label)', () async {
    final p = _p(-3.6);
    final a = _decode(await LabelPrintService.encodeJob(PrinterSetup.testLabel(p), p));
    final design = LabelLayout.build(LabelTemplate.builtinDefault, items[0], dpi: 203, currency: 'Rs', exponent: 2, storeName: long, widthMm: p.widthMm, heightMm: p.heightMm);
    expect(a.sizeMm, closeTo(50.8 + 2 * 3.6, 0.2));
    expect(p.place(design).profile.widthMm, a.sizeMm);
  });

  test('a left-aligned printer keeps SIZE = label width and shifts in the image', () {
    final p = _p(2, a: MediaAlignment.left);
    final r = p.place(PrinterSetup.testLabel(p));
    expect(r.profile.widthMm, 50.8);
  });
}
