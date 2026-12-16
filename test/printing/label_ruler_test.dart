// The setup ruler: ONE job as wide as the whole head, a tick every 1 mm and the mm numbers, so the owner can read where the sticker sits.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:solvexo_pos/app/printing/models/label_job.dart';
import 'package:solvexo_pos/app/printing/models/printer_profile.dart';
import 'package:solvexo_pos/app/printing/printer_setup.dart';

PrinterProfile _p({double ox = -9.5}) => PrinterProfile(
      id: 'l', name: 'DT-150LP', role: PrinterRole.label, route: PrinterRoute.bluetoothClassic, address: 'AA:BB', language: PrinterLanguage.tspl, mode: PrintMode.native,
      widthMm: 50.8, heightMm: 25.4, gapMm: 2, dpi: 203, offsetXmm: ox, headWidthMm: 108,
    );

void main() {
  test('the ruler profile is the full head width, no offset, image mode; the sticker profile is untouched', () {
    final p = _p();
    final r = PrinterSetup.rulerProfile(p);
    expect((r.widthMm, r.heightMm, r.offsetXmm, r.offsetYmm, r.mode), (108.0, 25.4, 0.0, 0.0, PrintMode.raster));
    expect((p.widthMm, p.offsetXmm), (50.8, -9.5));
  });

  test('ticks: one every 1 mm across the head (0…107), longer at 5 and 10 mm; numbers every 5 mm up to 105', () {
    final j = PrinterSetup.rulerLabel(PrinterSetup.rulerProfile(_p()));
    expect((j.widthMm, j.heightMm), (108.0, 25.4));
    final top = j.elements.whereType<LabelBar>().where((b) => b.y == 0).toList();
    expect(top.length, 108); // 0…107 mm (the 108 mm tick would sit past the last dot)
    int dots(double mm) => (mm * 203 / 25.4).round();
    expect([for (final b in top.take(3)) b.x], [0, dots(1), dots(2)]);
    expect(top[10].heightDots, greaterThan(top[5].heightDots));
    expect(top[5].heightDots, greaterThan(top[1].heightDots));
    final nums = [for (final t in j.elements.whereType<LabelText>()) t.text];
    for (final n in ['0', '5', '10', '50', '105']) {
      expect(nums, contains(n));
    }
    for (final n in ['2½', '7½', '52½', '102½']) {
      expect(nums, contains(n)); // the second row, half a step later
    }
    for (final t in j.elements.whereType<LabelText>()) {
      expect(t.x >= 0, isTrue);
    }
    for (final b in j.elements.whereType<LabelBar>()) {
      expect(b.x + b.widthDots, lessThanOrEqualTo(dots(108)));
    }
  });

  test('the bytes: TSPL SIZE 108 × 25.4 mm, the same gap, REFERENCE 0,0 (no offset), one bitmap, one print', () async {
    final bytes = await PrinterSetup.encodeRuler(_p());
    final s = latin1.decode(bytes, allowInvalid: true);
    expect(s, contains('SIZE 108 mm,25.4 mm\r\nGAP 2 mm,0 mm'));
    expect(s, contains('REFERENCE 0,0'));
    expect(RegExp('BITMAP ').allMatches(s).length, 1);
    expect(s, contains('BITMAP 0,0,108,203,0,')); // 864 dots = 108 bytes per row, 203 rows
    expect(RegExp('PRINT ').allMatches(s).length, 1);
  });
}
